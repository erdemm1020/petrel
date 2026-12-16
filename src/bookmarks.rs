//! Favoris : une courte liste ordonnée de pages, affichée sous la barre d'adresse.
//!
//! Fichier `bookmarks.tsv` (`adresse \t titre`), réécrit de façon atomique à chaque changement.

use std::fs;
use std::io;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard, OnceLock};

use crate::history::{clean_title, normalize};
use crate::store;

/// Au-delà, la barre ne serait plus lisible.
const MAX_BOOKMARKS: usize = 40;

#[derive(Clone, Debug, PartialEq)]
pub struct Bookmark {
    pub url: String,
    pub title: String,
}

pub struct Bookmarks {
    path: Option<PathBuf>,
    items: Vec<Bookmark>,
}

impl Bookmarks {
    pub fn new(path: Option<PathBuf>) -> Self {
        let items = path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .map(|text| parse(&text))
            .unwrap_or_default();
        Self { path, items }
    }

    pub fn list(&self) -> &[Bookmark] {
        &self.items
    }

    pub fn contains(&self, url: &str) -> bool {
        normalize(url).is_some_and(|url| self.items.iter().any(|b| b.url == url))
    }

    /// Ajoute la page. Rend `false` si ce n'est pas une page web, si elle y est déjà ou si la liste est pleine.
    pub fn add(&mut self, url: &str, title: &str) -> bool {
        let Some(url) = normalize(url) else {
            return false;
        };
        if self.items.len() >= MAX_BOOKMARKS || self.items.iter().any(|b| b.url == url) {
            return false;
        }
        self.items.push(Bookmark {
            url,
            title: clean_title(title),
        });
        self.save();
        true
    }

    pub fn remove(&mut self, url: &str) -> bool {
        let Some(url) = normalize(url) else {
            return false;
        };
        let before = self.items.len();
        self.items.retain(|b| b.url != url);
        let removed = self.items.len() != before;
        if removed {
            self.save();
        }
        removed
    }

    /// Change le nom affiché. Un nom vide fait réapparaître celui du site.
    pub fn rename(&mut self, url: &str, title: &str) -> bool {
        let Some(url) = normalize(url) else {
            return false;
        };
        let Some(item) = self.items.iter_mut().find(|b| b.url == url) else {
            return false;
        };
        item.title = clean_title(title);
        self.save();
        true
    }

    /// Place la page à la position `index` (comptée dans la liste finale). `false` si rien ne change.
    pub fn move_to(&mut self, url: &str, index: usize) -> bool {
        let Some(url) = normalize(url) else {
            return false;
        };
        let Some(from) = self.items.iter().position(|b| b.url == url) else {
            return false;
        };
        let to = index.min(self.items.len() - 1);
        if from == to {
            return false;
        }
        let item = self.items.remove(from);
        self.items.insert(to, item);
        self.save();
        true
    }

    /// Ajoute la page si elle n'y est pas, la retire sinon. `Some(true)` : ajoutée ; `Some(false)` :
    /// retirée ; `None` : refusée (pas une page web, ou liste pleine).
    pub fn toggle(&mut self, url: &str, title: &str) -> Option<bool> {
        if self.contains(url) {
            self.remove(url);
            Some(false)
        } else {
            self.add(url, title).then_some(true)
        }
    }

    fn save(&self) {
        let Some(path) = &self.path else {
            return;
        };
        let text: String = self
            .items
            .iter()
            .map(|b| format!("{}\t{}\n", b.url, b.title))
            .collect();
        let result = (|| -> io::Result<()> {
            if let Some(dir) = path.parent() {
                fs::create_dir_all(dir)?;
            }
            let tmp = path.with_extension("tmp");
            fs::write(&tmp, text)?;
            fs::rename(tmp, path)
        })();
        if let Err(error) = result {
            eprintln!("petrel : favoris non enregistrés : {error}");
        }
    }
}

fn parse(text: &str) -> Vec<Bookmark> {
    let mut items: Vec<Bookmark> = Vec::new();
    for line in text.lines() {
        let (url, title) = line.split_once('\t').unwrap_or((line, ""));
        let Some(url) = normalize(url) else {
            continue;
        };
        if items.len() < MAX_BOOKMARKS && !items.iter().any(|b| b.url == url) {
            items.push(Bookmark {
                url,
                title: clean_title(title),
            });
        }
    }
    items
}

/// Favoris globaux, ouverts à la première utilisation.
pub fn global() -> MutexGuard<'static, Bookmarks> {
    static BOOKMARKS: OnceLock<Mutex<Bookmarks>> = OnceLock::new();
    BOOKMARKS
        .get_or_init(|| {
            Mutex::new(Bookmarks::new(Some(
                store::data_dir().join("bookmarks.tsv"),
            )))
        })
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_favorite_can_be_renamed() {
        let mut marks = Bookmarks::new(None);
        marks.add("https://a.example/", "Ancien");
        assert!(marks.rename("https://a.example/", "Mon\tsite\n préféré"));
        assert!(!marks.list()[0].title.contains(['\t', '\n']));
        assert!(marks.list()[0].title.starts_with("Mon"));
        assert!(!marks.rename("https://absent.example/", "x"));
    }

    #[test]
    fn add_keeps_order_and_refuses_duplicates() {
        let mut b = Bookmarks::new(None);
        assert!(b.add("https://a.example/", "A"));
        assert!(b.add("https://b.example/", "B"));
        assert!(
            !b.add("https://a.example/#ancre", "A bis"),
            "l'ancre ne fait pas une autre page"
        );
        let urls: Vec<_> = b.list().iter().map(|x| x.url.as_str()).collect();
        assert_eq!(urls, ["https://a.example/", "https://b.example/"]);
    }

    #[test]
    fn move_to_reorders_and_clamps() {
        let mut b = Bookmarks::new(None);
        for name in ["a", "b", "c", "d"] {
            b.add(&format!("https://{name}.example/"), name);
        }
        let order = |b: &Bookmarks| -> String {
            b.list()
                .iter()
                .map(|x| x.title.as_str())
                .collect::<Vec<_>>()
                .join("")
        };
        assert!(b.move_to("https://a.example/", 2));
        assert_eq!(order(&b), "bcad");
        assert!(b.move_to("https://d.example/", 0));
        assert_eq!(order(&b), "dbca");
        assert!(
            b.move_to("https://d.example/", 99),
            "un index trop grand va en fin de liste"
        );
        assert_eq!(order(&b), "bcad");
        assert!(!b.move_to("https://b.example/", 0), "déjà à sa place");
        assert!(!b.move_to("https://inconnu.example/", 0));
        assert!(!b.move_to("about:blank", 0));
    }

    #[test]
    fn only_web_pages_are_accepted() {
        let mut b = Bookmarks::new(None);
        for bad in [
            "petrel://go",
            "file:///etc/passwd",
            "about:blank",
            "javascript:1",
            "",
        ] {
            assert!(!b.add(bad, "x"), "{bad}");
            assert!(!b.contains(bad), "{bad}");
        }
        assert!(b.list().is_empty());
    }

    #[test]
    fn toggle_adds_then_removes() {
        let mut b = Bookmarks::new(None);
        assert_eq!(b.toggle("https://a.example/", "A"), Some(true));
        assert!(b.contains("https://a.example/"));
        assert_eq!(b.toggle("https://a.example/", "A"), Some(false));
        assert!(!b.contains("https://a.example/"));
        assert_eq!(b.toggle("about:blank", "x"), None);
    }

    #[test]
    fn the_list_is_capped() {
        let mut b = Bookmarks::new(None);
        for i in 0..MAX_BOOKMARKS {
            assert!(b.add(&format!("https://site{i}.example/"), ""));
        }
        assert!(!b.add("https://one-too-many.example/", ""));
        assert_eq!(b.toggle("https://one-too-many.example/", ""), None);
        assert_eq!(b.list().len(), MAX_BOOKMARKS);
    }

    #[test]
    fn hostile_titles_cannot_break_the_file_format() {
        let mut b = Bookmarks::new(None);
        b.add("https://a.example/", "a\tb\nc");
        assert_eq!(b.list()[0].title, "a b c");
    }

    #[test]
    fn survives_a_round_trip_on_disk() {
        let dir = std::env::temp_dir().join(format!("petrel-bookmarks-{}", std::process::id()));
        let path = dir.join("bookmarks.tsv");
        let mut b = Bookmarks::new(Some(path.clone()));
        b.add("https://a.example/", "Page A");
        b.add("https://b.example/", "");
        b.add("https://c.example/", "C");
        b.remove("https://b.example/");
        let again = Bookmarks::new(Some(path));
        let rows: Vec<_> = again
            .list()
            .iter()
            .map(|x| (x.url.as_str(), x.title.as_str()))
            .collect();
        assert_eq!(
            rows,
            [
                ("https://a.example/", "Page A"),
                ("https://c.example/", "C")
            ]
        );
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn corrupt_lines_and_duplicates_are_skipped() {
        let text = "pas une adresse\nfile:///x\tt\nhttps://ok.example/\tOK\nhttps://ok.example/\tdoublon\n";
        let items = parse(text);
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].title, "OK");
    }
}
