//! Réglages et session : un petit fichier `clé=valeur`, écrit de façon atomique.
//!
//! Aucune dépendance. Le fichier est lisible et modifiable à la main.

use std::collections::BTreeMap;
use std::io;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard, OnceLock};
use std::{env, fs};

pub struct Store {
    path: PathBuf,
    map: BTreeMap<String, String>,
}

impl Store {
    /// Ouvre le fichier ; absent ou illisible, le magasin démarre vide.
    pub fn open(path: PathBuf) -> Self {
        let map = fs::read_to_string(&path)
            .map(|text| parse(&text))
            .unwrap_or_default();
        Self { path, map }
    }

    pub fn get(&self, key: &str) -> Option<&str> {
        self.map.get(key).map(String::as_str)
    }

    /// Enregistre `value` et réécrit le fichier (sauf si rien ne change).
    pub fn set(&mut self, key: &str, value: &str) -> io::Result<()> {
        if !valid_key(key) {
            return Err(io::Error::new(io::ErrorKind::InvalidInput, "clé invalide"));
        }
        if self.map.get(key).is_some_and(|old| old == value) {
            return Ok(());
        }
        self.map.insert(key.to_owned(), value.to_owned());
        self.flush()
    }

    fn flush(&self) -> io::Result<()> {
        if let Some(dir) = self.path.parent() {
            fs::create_dir_all(dir)?;
        }
        let tmp = self.path.with_extension("tmp");
        fs::write(&tmp, render(&self.map))?;
        fs::rename(tmp, &self.path)
    }
}

fn valid_key(key: &str) -> bool {
    !key.is_empty()
        && key
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'_' | b'-'))
}

fn escape(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    for c in value.chars() {
        match c {
            '\\' => out.push_str("\\\\"),
            '\n' => out.push_str("\\n"),
            '\r' => out.push_str("\\r"),
            _ => out.push(c),
        }
    }
    out
}

fn unescape(value: &str) -> String {
    let mut out = String::with_capacity(value.len());
    let mut chars = value.chars();
    while let Some(c) = chars.next() {
        if c != '\\' {
            out.push(c);
            continue;
        }
        match chars.next() {
            Some('n') => out.push('\n'),
            Some('r') => out.push('\r'),
            Some(other) => out.push(other),
            None => out.push('\\'),
        }
    }
    out
}

fn parse(text: &str) -> BTreeMap<String, String> {
    text.lines()
        .filter_map(|line| line.split_once('='))
        .filter(|(key, _)| valid_key(key))
        .map(|(key, value)| (key.to_owned(), unescape(value)))
        .collect()
}

fn render(map: &BTreeMap<String, String>) -> String {
    map.iter()
        .map(|(key, value)| format!("{key}={}\n", escape(value)))
        .collect()
}

/// Dossier de données : `PETREL_DATA_DIR`, sinon `~/Library/Application Support/Petrel`.
pub fn data_dir() -> PathBuf {
    match env::var_os("PETREL_DATA_DIR").filter(|v| !v.is_empty()) {
        Some(dir) => PathBuf::from(dir),
        None => env::var_os("HOME")
            .map(|home| PathBuf::from(home).join("Library/Application Support/Petrel"))
            .unwrap_or_else(|| env::temp_dir().join("Petrel")),
    }
}

/// Magasin global, ouvert à la première utilisation.
pub fn global() -> MutexGuard<'static, Store> {
    static STORE: OnceLock<Mutex<Store>> = OnceLock::new();
    STORE
        .get_or_init(|| Mutex::new(Store::open(data_dir().join("settings.conf"))))
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    fn temp_path(name: &str) -> PathBuf {
        let dir = env::temp_dir().join(format!("petrel-test-{}-{name}", std::process::id()));
        let _ = fs::remove_dir_all(&dir);
        dir.join("settings.conf")
    }

    #[test]
    fn values_survive_a_reopen() {
        let path = temp_path("reopen");
        let mut store = Store::open(path.clone());
        store.set("theme", "minuit").unwrap();
        store.set("layout", "zen").unwrap();
        let again = Store::open(path.clone());
        assert_eq!(again.get("theme"), Some("minuit"));
        assert_eq!(again.get("layout"), Some("zen"));
        assert_eq!(again.get("absent"), None);
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn newlines_tabs_and_backslashes_round_trip() {
        let path = temp_path("escape");
        let value = "https://a.fr/x\tTitre\nhttps://b.fr\\c\r\nfin\\";
        let mut store = Store::open(path.clone());
        store.set("session", value).unwrap();
        assert_eq!(Store::open(path.clone()).get("session"), Some(value));
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn invalid_keys_are_refused() {
        let mut store = Store::open(temp_path("keys"));
        for key in ["", "a=b", "a b", "é", "a\nb"] {
            assert!(store.set(key, "x").is_err(), "{key:?}");
        }
    }

    #[test]
    fn corrupt_files_do_not_panic() {
        let path = temp_path("corrupt");
        fs::create_dir_all(path.parent().unwrap()).unwrap();
        fs::write(&path, b"\xff\xfe pas du texte\n===\nok=1\n").unwrap();
        // Contenu non UTF-8 : le magasin démarre vide.
        assert_eq!(Store::open(path.clone()).get("ok"), None);
        fs::write(&path, "n'importe quoi\n=vide\nbon=oui\n").unwrap();
        let store = Store::open(path.clone());
        assert_eq!(store.get("bon"), Some("oui"));
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }

    #[test]
    fn setting_the_same_value_does_not_touch_the_disk() {
        let path = temp_path("same");
        let mut store = Store::open(path.clone());
        store.set("a", "1").unwrap();
        fs::remove_file(&path).unwrap();
        store.set("a", "1").unwrap();
        assert!(!path.exists());
        let _ = fs::remove_dir_all(path.parent().unwrap());
    }
}
