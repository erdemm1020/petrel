//! Page « Nouvel onglet » : du HTML/CSS pur, sans script, aux couleurs du thème.
//!
//! Le formulaire vise `petrel://go`, que la coque native intercepte pour passer la saisie
//! dans la barre d'adresse (URL directe ou recherche Google).

pub struct Colors<'a> {
    pub background: &'a str,
    pub text: &'a str,
    pub dim: &'a str,
    pub accent: &'a str,
    pub field: &'a str,
    pub dark: bool,
    /// Onglet privé : la page l'annonce et dit ce qui n'est pas gardé.
    pub private: bool,
    /// Nom du moteur de recherche, affiché dans le champ.
    pub engine: &'a str,
    /// Coefficient d'arrondi du réglage « Arrondis » (1 = pilule).
    pub corner: f64,
}

/// N'accepte que ce qu'une couleur CSS peut contenir : le reste ne finit jamais dans le HTML.
pub(crate) fn css_value<'a>(value: &'a str, fallback: &'a str) -> &'a str {
    let ok = !value.is_empty()
        && value.len() <= 160
        && value.bytes().all(|b| {
            b.is_ascii_alphanumeric()
                || matches!(b, b'#' | b'(' | b')' | b',' | b'.' | b'%' | b' ' | b'-')
        });
    if ok { value } else { fallback }
}

/// Rayon du champ de recherche : pilule à partir du réglage « Moyen », sinon proportionnel.
pub(crate) fn field_radius(corner: f64) -> u32 {
    if !corner.is_finite() || corner >= 1.0 {
        999
    } else {
        (26.0 * corner.max(0.0)).round() as u32
    }
}

pub fn html(colors: &Colors) -> String {
    let background = css_value(colors.background, "#ffffff");
    let text = css_value(colors.text, "#111111");
    let dim = css_value(colors.dim, "#888888");
    let accent = css_value(colors.accent, "#3478f6");
    let field = css_value(colors.field, "#eeeeee");
    let radius = field_radius(colors.corner);
    let engine = colors
        .engine
        .replace('&', "&amp;")
        .replace('<', "&lt;")
        .replace('>', "&gt;")
        .replace('"', "&quot;");
    let scheme = if colors.dark { "dark" } else { "light" };
    let notice = if colors.private {
        "<p class=note><b>Navigation privée</b>Petrel ne garde rien sur ce Mac : ni historique, \
ni cookies, ni icônes. Les sites que tu visites, eux, te voient toujours.</p>"
    } else {
        ""
    };
    format!(
        "<!doctype html><meta charset=utf-8>\
<meta name=viewport content=\"width=device-width,initial-scale=1\"><title>Nouvel onglet</title>\
<style>\
:root{{color-scheme:{scheme}}}\
html,body{{height:100%;margin:0}}\
body{{background:{background};color:{text};font:16px -apple-system,system-ui,sans-serif;\
display:flex;flex-direction:column;align-items:center;justify-content:center;gap:30px}}\
h1{{margin:0;font-weight:200;font-size:clamp(34px,7vw,60px);letter-spacing:.2em;padding-left:.2em;\
animation:rise .9s cubic-bezier(.16,1,.3,1) both}}\
form{{width:min(580px,86vw);animation:rise .9s .1s cubic-bezier(.16,1,.3,1) both}}\
input{{box-sizing:border-box;width:100%;font:inherit;font-size:17px;padding:15px 24px;border-radius:{radius}px;\
border:1.5px solid transparent;background:{field};color:{text};outline:none;\
transition:border-color .25s,box-shadow .25s,transform .25s}}\
input::placeholder{{color:{dim}}}\
input:focus{{border-color:{accent};box-shadow:0 0 0 5px color-mix(in srgb,{accent} 22%,transparent);transform:scale(1.015)}}\
p.note{{margin:0;max-width:min(460px,84vw);text-align:center;font-size:14px;line-height:1.5;color:{dim};\
animation:rise .9s .2s cubic-bezier(.16,1,.3,1) both}}\
p.note b{{display:block;color:{text};font-size:15px;font-weight:600;margin-bottom:4px}}\
@keyframes rise{{from{{opacity:0;transform:translateY(16px)}}}}\
@media (prefers-reduced-motion:reduce){{*{{animation:none!important;transition:none!important}}}}\
</style>\
<h1>Petrel</h1>\
<form action=\"petrel://go\" method=\"get\">\
<input name=q autofocus autocomplete=off spellcheck=false aria-label=\"Recherche\" \
placeholder=\"Rechercher avec {engine} ou saisir une adresse\"></form>\
{notice}"
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn colors<'a>(background: &'a str) -> Colors<'a> {
        Colors {
            background,
            text: "#eeeeee",
            dim: "#999999",
            accent: "#5b8cff",
            field: "#222222",
            dark: true,
            private: false,
            engine: "Google",
            corner: 1.0,
        }
    }

    #[test]
    fn the_engine_name_is_shown_and_cannot_break_out() {
        let mut own = colors("#000000");
        own.engine = "\"><script>";
        let page = html(&own);
        assert!(!page.contains("<script"));
        assert!(page.contains("Rechercher avec &quot;&gt;&lt;script&gt; ou"));
    }

    #[test]
    fn page_uses_the_theme_and_posts_to_the_native_scheme() {
        let page = html(&colors("linear-gradient(#0e1424,#121a30)"));
        assert!(page.contains("linear-gradient(#0e1424,#121a30)"));
        assert!(page.contains("color-scheme:dark"));
        assert!(page.contains("action=\"petrel://go\""));
        assert!(page.contains("name=q"));
    }

    #[test]
    fn page_has_no_script() {
        assert!(!html(&colors("#000000")).to_lowercase().contains("<script"));
    }

    #[test]
    fn hostile_colors_fall_back_instead_of_reaching_the_html() {
        let page = html(&colors("red;}</style><script>alert(1)</script>"));
        assert!(!page.contains("alert(1)"));
        assert!(page.contains("background:#ffffff"));
    }

    #[test]
    fn private_page_says_so_and_normal_page_does_not() {
        let normal = html(&colors("#000000"));
        let mut private = colors("#000000");
        private.private = true;
        let private = html(&private);
        assert!(private.contains("Navigation privée"));
        assert!(!normal.contains("Navigation privée"));
        assert!(!private.to_lowercase().contains("<script"));
        assert!(private.contains("action=\"petrel://go\""));
    }

    #[test]
    fn field_follows_the_corner_setting() {
        assert_eq!(field_radius(1.0), 999);
        assert_eq!(field_radius(1.7), 999);
        assert_eq!(field_radius(0.5), 13);
        assert_eq!(field_radius(0.0), 0);
        assert_eq!(field_radius(f64::NAN), 999);
        assert_eq!(field_radius(-3.0), 0);
        let mut square = colors("#000000");
        square.corner = 0.0;
        assert!(html(&square).contains("border-radius:0px"));
    }
}
