//! Frontière C entre le cœur Rust et la coque Objective-C++ (`src/native/*.mm`).
//!
//! Toute chaîne rendue appartient à Rust : l'appelant la rend via `petrel_string_free`.

use std::borrow::Cow;
use std::ffi::{CStr, CString, c_char, c_int};
use std::ptr;

use crate::memory;
use crate::{
    blocker, bookmarks, downloads, history, history_page, inspector, json, keepass, links, omnibox,
    recovery, start_page, store, style, update, zoom,
};

/// Sites où le bloqueur est désactivé, séparés par des espaces.
const ALLOW_KEY: &str = "blocker.allow";

unsafe extern "C" {
    /// Ouvre l'application et bloque jusqu'à sa fermeture.
    fn petrel_run() -> c_int;
}

/// Lance l'interface native.
pub fn run() -> i32 {
    // SAFETY : l'appel ne prend aucun pointeur.
    unsafe { petrel_run() }
}

/// # Safety
/// `ptr` doit être NULL ou une chaîne C terminée par NUL, valide pour `'a`.
unsafe fn text<'a>(ptr: *const c_char) -> Cow<'a, str> {
    if ptr.is_null() {
        Cow::Borrowed("")
    } else {
        // SAFETY : garanti par l'appelant.
        unsafe { CStr::from_ptr(ptr) }.to_string_lossy()
    }
}

fn give(value: String) -> *mut c_char {
    CString::new(value).map_or(ptr::null_mut(), CString::into_raw)
}

fn keepass_error(error: &keepass::Error) -> String {
    format!(r#"{{"error":{}}}"#, json::quote(&error.to_string()))
}

fn keepass_logins_reply(found: Result<Vec<keepass::Login>, keepass::Error>) -> String {
    match found {
        Ok(logins) => {
            let entries: Vec<String> = logins
                .iter()
                .map(|entry| {
                    format!(
                        r#"{{"name":{},"login":{},"password":{}}}"#,
                        json::quote(&entry.name),
                        json::quote(&entry.login),
                        json::quote(&entry.password)
                    )
                })
                .collect();
            format!(r#"{{"entries":[{}]}}"#, entries.join(","))
        }
        Err(error) => keepass_error(&error),
    }
}

fn keepass_save_reply(saved: Result<keepass::Saved, keepass::Error>) -> String {
    match saved {
        Ok(keepass::Saved::Added) => r#"{"saved":"added"}"#.to_owned(),
        Ok(keepass::Saved::Updated) => r#"{"saved":"updated"}"#.to_owned(),
        Err(error) => keepass_error(&error),
    }
}

/// Clés d'association auprès des bases KeePassXC.
fn keepass_keys() -> std::path::PathBuf {
    store::data_dir().join("keepass.tsv")
}

/// KeePassXC écoute-t-il ? (La prise peut survivre à sa fermeture.)
#[unsafe(no_mangle)]
pub extern "C" fn petrel_keepass_socket() -> c_int {
    c_int::from(keepass::default_socket().exists())
}

/// Identifiants de KeePassXC pour `url`, en JSON. Bloque : jamais sur le fil principal.
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_keepass_logins(url: *const c_char) -> *mut c_char {
    let url = unsafe { text(url) };
    give(keepass_logins_reply(keepass::logins(
        &keepass::default_socket(),
        &keepass_keys(),
        &url,
    )))
}

/// Enregistre un identifiant dans KeePassXC. Bloque : jamais sur le fil principal.
///
/// # Safety
/// Les pointeurs doivent être NULL ou des chaînes C terminées par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_keepass_save(
    url: *const c_char,
    login: *const c_char,
    password: *const c_char,
) -> *mut c_char {
    let (url, login, password) = unsafe { (text(url), text(login), text(password)) };
    give(keepass_save_reply(keepass::save(
        &keepass::default_socket(),
        &keepass_keys(),
        &url,
        &login,
        &password,
    )))
}

/// Résout une saisie de la barre d'adresse en URL.
///
/// # Safety
/// `input` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_resolve(input: *const c_char) -> *mut c_char {
    let input = unsafe { text(input) };
    let (_, template) = engine();
    let store = store::global();
    let words = match store.get("search.keywords") {
        Some("0") => Vec::new(),
        _ => omnibox::keywords(store.get("search.mywords").unwrap_or("")),
    };
    give(omnibox::resolve_with(&input, &template, &words))
}

/// Le moteur de recherche choisi : son nom et son adresse.
fn engine() -> (String, String) {
    let store = store::global();
    let engine = omnibox::engine(
        store.get("search.engine").unwrap_or(""),
        store.get("search.custom").unwrap_or(""),
    );
    (engine.name.to_owned(), engine.template.to_owned())
}

/// Le nom du moteur de recherche choisi.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_search_name() -> *mut c_char {
    give(engine().0)
}

/// `url` est-elle une recherche du moteur choisi ?
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_is_search(url: *const c_char) -> c_int {
    let url = unsafe { text(url) };
    c_int::from(omnibox::is_search(&url, &engine().1))
}

/// L'adresse sans ses traceurs de clics.
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_clean_link(url: *const c_char) -> *mut c_char {
    give(links::clean(&unsafe { text(url) }))
}

/// Oublie les pages plus anciennes que le réglage « garder l'historique ».
#[unsafe(no_mangle)]
pub extern "C" fn petrel_history_prune() {
    let days = store::global()
        .get("history.keep")
        .and_then(|value| value.parse::<u64>().ok());
    if let Some(days) = days.filter(|days| *days > 0) {
        history::global().forget_older(days, history::now());
    }
}

/// Forme courte d'une adresse (`example.com`).
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_display(url: *const c_char) -> *mut c_char {
    give(omnibox::display_host(&unsafe { text(url) }))
}

/// Une quantité de mémoire à afficher (« 52 Mo », « 1,2 Go »), vide pour zéro.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_memory_label(bytes: u64) -> *mut c_char {
    give(memory::label(bytes))
}

/// Lit un réglage. Rend NULL s'il n'existe pas.
///
/// # Safety
/// `key` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_setting_get(key: *const c_char) -> *mut c_char {
    let key = unsafe { text(key) };
    store::global()
        .get(&key)
        .map_or(ptr::null_mut(), |v| give(v.to_owned()))
}

/// Écrit un réglage sur disque (au mieux : une erreur d'écriture n'interrompt pas l'app).
///
/// # Safety
/// `key` et `value` doivent être NULL ou des chaînes C terminées par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_setting_set(key: *const c_char, value: *const c_char) {
    let (key, value) = unsafe { (text(key), text(value)) };
    if let Err(error) = store::global().set(&key, &value) {
        eprintln!("petrel : réglage « {key} » non enregistré : {error}");
    }
}

/// HTML de la page « Nouvel onglet ».
///
/// # Safety
/// Chaque pointeur doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_start_page(
    background: *const c_char,
    text_color: *const c_char,
    dim: *const c_char,
    accent: *const c_char,
    field: *const c_char,
    dark: c_int,
    private: c_int,
    corner: f64,
) -> *mut c_char {
    let (background, text_color, dim, accent, field) = unsafe {
        (
            text(background),
            text(text_color),
            text(dim),
            text(accent),
            text(field),
        )
    };
    give(start_page::html(&start_page::Colors {
        background: &background,
        text: &text_color,
        dim: &dim,
        accent: &accent,
        field: &field,
        dark: dark != 0,
        private: private != 0,
        engine: &engine().0,
        corner,
    }))
}

/// Note la visite d'une page (ignorée si ce n'est pas une page web).
///
/// # Safety
/// `url` et `title` doivent être NULL ou des chaînes C terminées par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_history_visit(url: *const c_char, title: *const c_char) {
    let (url, title) = unsafe { (text(url), text(title)) };
    if store::global().get("history.keep") == Some("0") {
        return; // « ne rien garder »
    }
    history::global().visit(&url, &title, history::now());
}

/// Pages de l'historique qui correspondent à `query`, une par ligne : `adresse \t titre`.
///
/// # Safety
/// `query` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_history_query(query: *const c_char, limit: c_int) -> *mut c_char {
    let query = unsafe { text(query) };
    let limit = usize::try_from(limit).unwrap_or(0).min(50);
    let history = history::global();
    give(
        history
            .query(&query, limit, history::now())
            .iter()
            .map(|e| format!("{}\t{}\n", e.url, e.title))
            .collect(),
    )
}

/// Efface tout l'historique.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_history_clear() {
    history::global().clear();
}

/// Écrit l'historique sur disque (à la fermeture).
#[unsafe(no_mangle)]
pub extern "C" fn petrel_history_flush() {
    if let Err(error) = history::global().flush() {
        eprintln!("petrel : historique non enregistré : {error}");
    }
}

/// Dossier de données de Petrel (réglages, historique, icônes).
#[unsafe(no_mangle)]
pub extern "C" fn petrel_data_dir() -> *mut c_char {
    give(store::data_dir().to_string_lossy().into_owned())
}

/// Réglages d'apparence, une ligne par réglage : `id \t titre \t explication \t choix actuel`.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_style_kinds() -> *mut c_char {
    let store = store::global();
    give(
        style::KINDS
            .iter()
            .map(|k| {
                let stored = store.get(&style::setting_key(k));
                let now = style::current(k, stored).id;
                format!("{}\t{}\t{}\t{}\n", k.id, k.title, k.hint, now)
            })
            .collect(),
    )
}

/// Choix d'un réglage d'apparence, une ligne par choix : `id \t libellé`. NULL si inconnu.
///
/// # Safety
/// `kind` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_style_choices(kind: *const c_char) -> *mut c_char {
    let kind = unsafe { text(kind) };
    style::kind(&kind).map_or(ptr::null_mut(), |k| {
        give(
            k.choices
                .iter()
                .map(|c| format!("{}\t{}\n", c.id, c.label))
                .collect(),
        )
    })
}

/// Coefficient du choix actuel d'un réglage d'apparence (1.0 si le réglage est inconnu).
///
/// # Safety
/// `kind` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_style_scale(kind: *const c_char) -> f64 {
    let kind = unsafe { text(kind) };
    style::kind(&kind).map_or(1.0, |k| {
        let store = store::global();
        style::current(k, store.get(&style::setting_key(k))).scale
    })
}

/// Ajoute la page aux favoris ou l'en retire. 1 : ajoutée, 0 : retirée, -1 : refusée.
///
/// # Safety
/// `url` et `title` doivent être NULL ou des chaînes C terminées par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_bookmark_toggle(url: *const c_char, title: *const c_char) -> c_int {
    let (url, title) = unsafe { (text(url), text(title)) };
    match bookmarks::global().toggle(&url, &title) {
        Some(true) => 1,
        Some(false) => 0,
        None => -1,
    }
}

/// 1 si la page est dans les favoris.
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_bookmark_contains(url: *const c_char) -> c_int {
    c_int::from(bookmarks::global().contains(&unsafe { text(url) }))
}

/// Retire une page des favoris.
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_bookmark_remove(url: *const c_char) {
    bookmarks::global().remove(&unsafe { text(url) });
}

/// Les favoris, dans l'ordre, une ligne chacun : `adresse \t titre`.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_bookmark_list() -> *mut c_char {
    give(
        bookmarks::global()
            .list()
            .iter()
            .map(|b| format!("{}\t{}\n", b.url, b.title))
            .collect(),
    )
}

/// Renomme un favori.
///
/// # Safety
/// Chaque pointeur doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_bookmark_rename(url: *const c_char, title: *const c_char) -> c_int {
    let (url, title) = unsafe { (text(url), text(title)) };
    c_int::from(bookmarks::global().rename(&url, &title))
}

/// Déplace un favori à la position `index`. 1 si l'ordre a changé.
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_bookmark_move(url: *const c_char, index: c_int) -> c_int {
    let url = unsafe { text(url) };
    let index = usize::try_from(index).unwrap_or(0);
    c_int::from(bookmarks::global().move_to(&url, index))
}

/// Page « Historique » pour `query`, aux couleurs du thème. `tz_offset` : secondes d'avance du
/// fuseau local sur UTC.
///
/// # Safety
/// Chaque pointeur doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_history_page(
    background: *const c_char,
    text_color: *const c_char,
    dim: *const c_char,
    accent: *const c_char,
    field: *const c_char,
    dark: c_int,
    corner: f64,
    query: *const c_char,
    tz_offset: i64,
) -> *mut c_char {
    let (background, text_color, dim, accent, field, query) = unsafe {
        (
            text(background),
            text(text_color),
            text(dim),
            text(accent),
            text(field),
            text(query),
        )
    };
    let now = history::now();
    let (entries, total) = history::global().recent(&query, history_page::LIMIT);
    give(history_page::html(
        &start_page::Colors {
            background: &background,
            text: &text_color,
            dim: &dim,
            accent: &accent,
            field: &field,
            dark: dark != 0,
            private: false,
            engine: "",
            corner,
        },
        &entries,
        total,
        &query,
        tz_offset,
        now,
    ))
}

/// Retire une page de l'historique. 1 si elle y était.
///
/// # Safety
/// `url` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_history_remove(url: *const c_char) -> c_int {
    c_int::from(history::global().remove(&unsafe { text(url) }))
}

/// Retire de l'historique toutes les pages d'un site. Rend leur nombre.
///
/// # Safety
/// `host` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_history_remove_host(host: *const c_char) -> c_int {
    c_int::try_from(history::global().remove_host(&unsafe { text(host) })).unwrap_or(c_int::MAX)
}

/// Note un téléchargement terminé.
///
/// # Safety
/// `path` et `url` doivent être NULL ou des chaînes C terminées par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_download_add(path: *const c_char, url: *const c_char, size: u64) {
    let (path, url) = unsafe { (text(path), text(url)) };
    downloads::global().add(&path, &url, size, history::now());
}

/// Les téléchargements notés, le plus récent d'abord : `date \t taille \t chemin \t adresse`.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_download_list() -> *mut c_char {
    give(
        downloads::global()
            .list()
            .iter()
            .map(|d| format!("{}\t{}\t{}\t{}\n", d.time, d.size, d.path, d.url))
            .collect(),
    )
}

/// Retire un téléchargement de la liste (le fichier reste).
///
/// # Safety
/// `path` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_download_remove(path: *const c_char) {
    downloads::global().remove(&unsafe { text(path) });
}

/// Vide la liste des téléchargements (les fichiers restent).
#[unsafe(no_mangle)]
pub extern "C" fn petrel_download_clear() {
    downloads::global().clear();
}

/// Numéro de version de Petrel.
/// Liste intégrée du bloqueur, au format `WKContentRuleList`.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_blocker_builtin() -> *mut c_char {
    give(blocker::builtin().json)
}

/// Convertit une liste Adblock Plus ; chaîne vide s'il n'en reste aucune règle.
/// `part` : 0 blocage et masquage par site, 1 blocage seul, 2 masquage générique.
///
/// # Safety
/// `list` doit être nul ou une chaîne C valide.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_blocker_convert(list: *const c_char, part: c_int) -> *mut c_char {
    let list = unsafe { text(list) };
    let part = match part {
        1 => blocker::Part::Network,
        2 => blocker::Part::Generic,
        _ => blocker::Part::Main,
    };
    give(blocker::convert(&list, part).json)
}

/// Le bloqueur est-il désactivé sur le site de cette adresse ?
///
/// # Safety
/// `url` doit être nul ou une chaîne C valide.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_blocker_site_allowed(url: *const c_char) -> c_int {
    let url = unsafe { text(url) };
    let allow = store::global()
        .get(ALLOW_KEY)
        .unwrap_or_default()
        .to_owned();
    c_int::from(blocker::site_allowed(&allow, &url))
}

/// Bascule le site. Rend 1 (désactivé ici), 0 (actif ici) ou -1 (adresse sans site).
///
/// # Safety
/// `url` doit être nul ou une chaîne C valide.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_blocker_toggle_site(url: *const c_char) -> c_int {
    let url = unsafe { text(url) };
    let allow = store::global()
        .get(ALLOW_KEY)
        .unwrap_or_default()
        .to_owned();
    match blocker::toggle_site(&allow, &url) {
        Some((allow, off)) => {
            if let Err(error) = store::global().set(ALLOW_KEY, &allow) {
                eprintln!("petrel : réglage « {ALLOW_KEY} » non enregistré : {error}");
            }
            c_int::from(off)
        }
        None => -1,
    }
}

const ZOOM_DEFAULT_KEY: &str = "zoom.default";
const ZOOM_SITES_KEY: &str = "zoom.sites";

fn zoom_setting(key: &str) -> String {
    store::global().get(key).unwrap_or_default().to_owned()
}

fn zoom_save(key: &str, value: &str) {
    if let Err(error) = store::global().set(key, value) {
        eprintln!("petrel : réglage « {key} » non enregistré : {error}");
    }
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_zoom_default() -> c_int {
    c_int::from(zoom::parse(&zoom_setting(ZOOM_DEFAULT_KEY)))
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_zoom_set_default(percent: c_int) {
    let percent = zoom::parse(&percent.to_string());
    zoom_save(ZOOM_DEFAULT_KEY, &percent.to_string());
}

/// Cran suivant ou précédent.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_zoom_next(current: c_int, direction: c_int) -> c_int {
    c_int::from(zoom::next(u16::try_from(current).unwrap_or(100), direction))
}

/// Taille à appliquer à cette adresse, en pour cent.
///
/// # Safety
/// `url` doit être nul ou une chaîne C valide.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_zoom_for(url: *const c_char) -> c_int {
    let url = unsafe { text(url) };
    let default = zoom::parse(&zoom_setting(ZOOM_DEFAULT_KEY));
    c_int::from(zoom::for_url(default, &zoom_setting(ZOOM_SITES_KEY), &url))
}

/// Retient la taille de ce site. Rend 0 si l'adresse n'a pas de site.
///
/// # Safety
/// `url` doit être nul ou une chaîne C valide.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_zoom_remember(url: *const c_char, percent: c_int) -> c_int {
    let url = unsafe { text(url) };
    let default = zoom::parse(&zoom_setting(ZOOM_DEFAULT_KEY));
    let percent = zoom::parse(&percent.to_string());
    match zoom::remember(&zoom_setting(ZOOM_SITES_KEY), &url, percent, default) {
        Some(sites) => {
            zoom_save(ZOOM_SITES_KEY, &sites);
            1
        }
        None => 0,
    }
}

/// Interface de l'inspecteur aux couleurs du thème.
///
/// # Safety
/// Chaque pointeur doit être nul ou une chaîne C valide.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_inspector_page(
    background: *const c_char,
    text_color: *const c_char,
    dim: *const c_char,
    accent: *const c_char,
    field: *const c_char,
    dark: c_int,
) -> *mut c_char {
    let (background, text_color, dim, accent, field) = unsafe {
        (
            text(background),
            text(text_color),
            text(dim),
            text(accent),
            text(field),
        )
    };
    give(inspector::page(
        &background,
        &text_color,
        &dim,
        &accent,
        &field,
        dark != 0,
    ))
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_inspector_agent() -> *mut c_char {
    give(inspector::AGENT.to_owned())
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_inspector_console() -> *mut c_char {
    give(inspector::CONSOLE.to_owned())
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_inspector_eval() -> *mut c_char {
    give(inspector::EVAL.to_owned())
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_version() -> *mut c_char {
    give(update::CURRENT.to_owned())
}

/// Adresse de l'API qui donne la dernière publication.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_update_url() -> *mut c_char {
    give(update::LATEST_API.to_owned())
}

/// Page des publications.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_releases_url() -> *mut c_char {
    give(update::RELEASES_PAGE.to_owned())
}

/// Compare la réponse de l'API à la version installée : `available \t version \t adresse`,
/// `current` (à jour) ou `invalid`.
///
/// # Safety
/// `json` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_update_check(json: *const c_char) -> *mut c_char {
    let json = unsafe { text(json) };
    give(match update::evaluate(&json, update::CURRENT) {
        update::Outcome::Available { version, url } => format!("available\t{version}\t{url}"),
        update::Outcome::Current => "current".to_owned(),
        update::Outcome::Invalid => "invalid".to_owned(),
    })
}

/// 1 si `version` est plus récente que celle-ci.
///
/// # Safety
/// `version` doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_update_newer(version: *const c_char) -> c_int {
    let version = unsafe { text(version) };
    c_int::from(update::is_newer(&version, update::CURRENT))
}

/// Adresse de l'archive d'une version, ou NULL si elle est mal formée. `base` : autre serveur,
/// pour les tests ; NULL en temps normal.
///
/// # Safety
/// Chaque pointeur doit être NULL ou une chaîne C terminée par NUL.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_update_archive(
    version: *const c_char,
    base: *const c_char,
) -> *mut c_char {
    let (version, base) = unsafe { (text(version), text(base)) };
    let base = (!base.is_empty()).then_some(&*base);
    update::archive_url(&version, base).map_or(std::ptr::null_mut(), give)
}

#[unsafe(no_mangle)]
pub extern "C" fn petrel_update_key() -> *mut c_char {
    give(update::PUBLIC_KEY.to_owned())
}

/// Faut-il vérifier les mises à jour ? `last` : date de la dernière vérification (secondes), ou
/// un nombre négatif si elle n'a jamais eu lieu.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_update_due(last: i64, auto: c_int) -> c_int {
    c_int::from(update::due(
        history::now(),
        u64::try_from(last).ok(),
        auto != 0,
    ))
}

/// À appeler au lancement. 0 : normal ; 1 : le lancement précédent s'est arrêté brutalement ;
/// 2 : plusieurs arrêts brutaux de suite.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_launch_begin() -> c_int {
    let mut store = store::global();
    let was_running = store.get("running").is_some_and(|v| !v.is_empty());
    let crashes = store
        .get("crashes")
        .and_then(|v| v.parse().ok())
        .unwrap_or(0);
    let (launch, crashes) = recovery::classify(was_running, crashes);
    let _ = store.set("running", "1");
    let _ = store.set(
        "crashes",
        &if crashes == 0 {
            String::new()
        } else {
            crashes.to_string()
        },
    );
    launch as c_int
}

/// À appeler à la fermeture normale : le prochain lancement ne verra pas de plantage.
#[unsafe(no_mangle)]
pub extern "C" fn petrel_launch_end() {
    let mut store = store::global();
    let _ = store.set("running", "");
    let _ = store.set("crashes", "");
}

/// Libère une chaîne produite par une fonction `petrel_*` de ce module.
///
/// # Safety
/// `s` doit être NULL ou venir de ce module, et n'être libéré qu'une fois.
#[unsafe(no_mangle)]
pub unsafe extern "C" fn petrel_string_free(s: *mut c_char) {
    if !s.is_null() {
        // SAFETY : pointeur issu de `CString::into_raw` dans `give`.
        drop(unsafe { CString::from_raw(s) });
    }
}

#[cfg(test)]
mod tests {
    use super::*;

    /// Les magasins (historique, favoris, téléchargements, réglages) sont globaux au processus :
    /// les tests qui les modifient passent un par un.
    fn history_lock() -> std::sync::MutexGuard<'static, ()> {
        static LOCK: std::sync::Mutex<()> = std::sync::Mutex::new(());
        LOCK.lock().unwrap_or_else(|poisoned| poisoned.into_inner())
    }

    fn c(text: &str) -> CString {
        CString::new(text).unwrap()
    }

    /// Dossier de données commun aux tests : les magasins globaux s'ouvrent une seule fois par processus.
    fn test_dir() -> std::path::PathBuf {
        static DIR: std::sync::OnceLock<std::path::PathBuf> = std::sync::OnceLock::new();
        DIR.get_or_init(|| {
            let dir = std::env::temp_dir().join(format!("petrel-ffi-{}", std::process::id()));
            // SAFETY : posé une seule fois, avant tout accès aux magasins globaux.
            unsafe { std::env::set_var("PETREL_DATA_DIR", &dir) };
            dir
        })
        .clone()
    }

    fn take(raw: *mut c_char) -> String {
        assert!(!raw.is_null());
        let out = unsafe { CStr::from_ptr(raw) }.to_str().unwrap().to_owned();
        unsafe { petrel_string_free(raw) };
        out
    }

    #[test]
    fn resolve_round_trips_through_the_c_boundary() {
        let input = CString::new("rust lang").unwrap();
        let out = take(unsafe { petrel_resolve(input.as_ptr()) });
        assert_eq!(out, "https://www.google.com/search?q=rust+lang");
    }

    #[test]
    fn null_input_means_home() {
        assert_eq!(
            take(unsafe { petrel_resolve(ptr::null()) }),
            omnibox::HOME_URL
        );
    }

    #[test]
    fn display_goes_through_the_boundary() {
        let input = CString::new("https://www.example.com/x").unwrap();
        assert_eq!(
            take(unsafe { petrel_display(input.as_ptr()) }),
            "example.com"
        );
    }

    #[test]
    fn start_page_goes_through_the_boundary() {
        let c = |s: &str| CString::new(s).unwrap();
        let (bg, fg, dim, accent, field) =
            (c("#101010"), c("#fafafa"), c("#888"), c("#f60"), c("#222"));
        let page = take(unsafe {
            petrel_start_page(
                bg.as_ptr(),
                fg.as_ptr(),
                dim.as_ptr(),
                accent.as_ptr(),
                field.as_ptr(),
                1,
                0,
                1.0,
            )
        });
        assert!(page.contains("#101010") && page.contains("petrel://go"));
        assert!(!page.contains("Navigation privée"));
        let private = take(unsafe {
            petrel_start_page(
                bg.as_ptr(),
                fg.as_ptr(),
                dim.as_ptr(),
                accent.as_ptr(),
                field.as_ptr(),
                1,
                1,
                1.0,
            )
        });
        assert!(private.contains("Navigation privée"));
    }

    #[test]
    fn history_goes_through_the_boundary() {
        let _lock = history_lock();
        let dir = test_dir();
        assert_eq!(take(petrel_data_dir()), dir.to_string_lossy());
        let url = CString::new("https://example.com/x").unwrap();
        let title = CString::new("Titre").unwrap();
        unsafe { petrel_history_visit(url.as_ptr(), title.as_ptr()) };
        let query = CString::new("titre").unwrap();
        let out = take(unsafe { petrel_history_query(query.as_ptr(), 5) });
        assert_eq!(out, "https://example.com/x\tTitre\n");
        petrel_history_flush();
        assert!(dir.join("history.tsv").exists());
        petrel_history_clear();
        assert_eq!(take(unsafe { petrel_history_query(query.as_ptr(), 5) }), "");
    }

    #[test]
    fn style_goes_through_the_boundary() {
        let kinds = take(petrel_style_kinds());
        assert_eq!(kinds.lines().count(), style::KINDS.len());
        assert!(kinds.contains("corners\tArrondis\t"));
        let corners = CString::new("corners").unwrap();
        let choices = take(unsafe { petrel_style_choices(corners.as_ptr()) });
        assert!(choices.starts_with("carre\tCarré\n"));
        let unknown = CString::new("couleur").unwrap();
        assert!(unsafe { petrel_style_choices(unknown.as_ptr()) }.is_null());
        assert_eq!(unsafe { petrel_style_scale(unknown.as_ptr()) }, 1.0);
        assert!(unsafe { petrel_style_scale(corners.as_ptr()) } >= 0.0);
    }

    #[test]
    fn bookmarks_go_through_the_boundary() {
        let _lock = history_lock();
        let _dir = test_dir();
        let url = CString::new("https://example.com/").unwrap();
        let title = CString::new("Exemple").unwrap();
        assert_eq!(unsafe { petrel_bookmark_contains(url.as_ptr()) }, 0);
        assert_eq!(
            unsafe { petrel_bookmark_toggle(url.as_ptr(), title.as_ptr()) },
            1
        );
        assert_eq!(unsafe { petrel_bookmark_contains(url.as_ptr()) }, 1);
        assert_eq!(
            take(petrel_bookmark_list()),
            "https://example.com/\tExemple\n"
        );
        assert_eq!(
            unsafe { petrel_bookmark_toggle(url.as_ptr(), title.as_ptr()) },
            0
        );
        let bad = CString::new("about:blank").unwrap();
        assert_eq!(
            unsafe { petrel_bookmark_toggle(bad.as_ptr(), title.as_ptr()) },
            -1
        );
        assert_eq!(take(petrel_bookmark_list()), "");
        unsafe { petrel_bookmark_remove(url.as_ptr()) };
    }

    #[test]
    fn history_management_goes_through_the_boundary() {
        let _lock = history_lock();
        let _dir = test_dir();
        let (a, b) = (
            c("https://gestion.example/a"),
            c("https://www.gestion.example/b"),
        );
        let title = c("Titre");
        unsafe {
            petrel_history_visit(a.as_ptr(), title.as_ptr());
            petrel_history_visit(b.as_ptr(), title.as_ptr());
        }
        let page = |q: &str| {
            let (bg, fg, dim, accent, field, q) = (
                c("#101010"),
                c("#fafafa"),
                c("#888"),
                c("#f60"),
                c("#222"),
                c(q),
            );
            take(unsafe {
                petrel_history_page(
                    bg.as_ptr(),
                    fg.as_ptr(),
                    dim.as_ptr(),
                    accent.as_ptr(),
                    field.as_ptr(),
                    1,
                    1.0,
                    q.as_ptr(),
                    0,
                )
            })
        };
        assert!(page("gestion.example").contains("2 pages."));
        assert_eq!(unsafe { petrel_history_remove(a.as_ptr()) }, 1);
        assert_eq!(unsafe { petrel_history_remove(a.as_ptr()) }, 0);
        let host = c("gestion.example");
        assert_eq!(unsafe { petrel_history_remove_host(host.as_ptr()) }, 1);
        assert!(page("gestion.example").contains("Aucun résultat."));
    }

    #[test]
    fn bookmarks_can_be_reordered() {
        let _lock = history_lock();
        let _dir = test_dir();
        let (a, b) = (c("https://ordre-a.example/"), c("https://ordre-b.example/"));
        let t = c("t");
        unsafe {
            petrel_bookmark_toggle(a.as_ptr(), t.as_ptr());
            petrel_bookmark_toggle(b.as_ptr(), t.as_ptr());
            assert_eq!(petrel_bookmark_move(b.as_ptr(), 0), 1);
            assert_eq!(petrel_bookmark_move(b.as_ptr(), 0), 0);
            assert_eq!(
                petrel_bookmark_move(b.as_ptr(), -5),
                0,
                "un index négatif vaut 0"
            );
        }
        let list = take(petrel_bookmark_list());
        assert!(list.find("ordre-b").unwrap() < list.find("ordre-a").unwrap());
        unsafe {
            petrel_bookmark_remove(a.as_ptr());
            petrel_bookmark_remove(b.as_ptr());
        }
    }

    #[test]
    fn downloads_are_listed_newest_first_and_removed_from_the_list_only() {
        let _lock = history_lock();
        let _dir = test_dir();
        let (one, two) = (c("/tmp/petrel-ffi-un.bin"), c("/tmp/petrel-ffi-deux.bin"));
        let url = c("https://a.example/f");
        unsafe {
            petrel_download_add(one.as_ptr(), url.as_ptr(), 10);
            petrel_download_add(two.as_ptr(), url.as_ptr(), 20);
        }
        let list = take(petrel_download_list());
        assert!(list.find("deux").unwrap() < list.find("un.bin").unwrap());
        assert!(list.contains("\t20\t/tmp/petrel-ffi-deux.bin\thttps://a.example/f"));
        unsafe { petrel_download_remove(one.as_ptr()) };
        assert!(!take(petrel_download_list()).contains("un.bin"));
        petrel_download_clear();
        assert_eq!(take(petrel_download_list()), "");
    }

    #[test]
    fn update_check_reports_through_the_boundary() {
        assert_eq!(take(petrel_version()), update::CURRENT);
        let newer = c("{\"tag_name\": \"v99.0.0\"}");
        let same = c(&format!("{{\"tag_name\": \"v{}\"}}", update::CURRENT));
        let junk = c("<html>");
        unsafe {
            assert!(
                take(petrel_update_check(newer.as_ptr()))
                    .starts_with("available\t99.0.0\thttps://")
            );
            assert_eq!(take(petrel_update_check(same.as_ptr())), "current");
            assert_eq!(take(petrel_update_check(junk.as_ptr())), "invalid");
        }
        assert_eq!(petrel_update_due(-1, 1), 1);
        assert_eq!(petrel_update_due(-1, 0), 0);
        assert_eq!(
            petrel_update_due(i64::try_from(history::now()).unwrap(), 1),
            0
        );
    }

    #[test]
    fn keepass_answers_are_json_the_window_can_read() {
        let login = keepass::Login {
            name: "Fiche".into(),
            login: "a\"b".into(),
            password: "p\\q}".into(),
            uuid: "u".into(),
        };
        assert_eq!(
            keepass_logins_reply(Ok(vec![login])),
            r#"{"entries":[{"name":"Fiche","login":"a\"b","password":"p\\q}"}]}"#
        );
        assert_eq!(keepass_logins_reply(Ok(vec![])), r#"{"entries":[]}"#);
        assert_eq!(
            keepass_save_reply(Ok(keepass::Saved::Updated)),
            r#"{"saved":"updated"}"#
        );
        assert_eq!(
            keepass_save_reply(Err(keepass::Error::Locked)),
            r#"{"error":"Déverrouille KeePassXC, puis recommence"}"#
        );
    }

    #[test]
    fn launch_flag_detects_a_crash_until_a_clean_exit() {
        let _lock = history_lock();
        let _dir = test_dir();
        petrel_launch_end();
        assert_eq!(petrel_launch_begin(), 0);
        assert_eq!(petrel_launch_begin(), 1, "pas de fin propre : plantage");
        assert_eq!(petrel_launch_begin(), 2, "deux de suite");
        petrel_launch_end();
        assert_eq!(petrel_launch_begin(), 0);
        petrel_launch_end();
    }
}
