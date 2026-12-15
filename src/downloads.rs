//! Téléchargements terminés : de quoi les retrouver, pas de quoi les refaire.
//!
//! Fichier `downloads.tsv` (`date \t taille \t chemin \t adresse`), le plus récent d'abord, réécrit de
//! façon atomique à chaque changement. Les téléchargements en cours, eux, ne vivent que dans la coque.

use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard, OnceLock};
use std::{fs, io};

use crate::history::normalize;
use crate::store;

const MAX_ITEMS: usize = 200;

#[derive(Clone, Debug, PartialEq)]
pub struct Download {
    pub path: String,
    /// Adresse d'origine, vide si ce n'était pas une page web.
    pub url: String,
    pub size: u64,
    pub time: u64,
}

pub struct Downloads {
    file: Option<PathBuf>,
    items: Vec<Download>,
}

fn path_ok(path: &str) -> bool {
    path.starts_with('/') && path.len() <= 1024 && !path.chars().any(char::is_control)
}

impl Downloads {
    pub fn new(file: Option<PathBuf>) -> Self {
        let items = file
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .map(|text| parse(&text))
            .unwrap_or_default();
        Self { file, items }
    }

    pub fn list(&self) -> &[Download] {
        &self.items
    }

    /// Note un téléchargement fini. Un chemin déjà connu remonte en tête au lieu d'être doublé.
    pub fn add(&mut self, path: &str, url: &str, size: u64, time: u64) -> bool {
        if !path_ok(path) {
            return false;
        }
        self.items.retain(|d| d.path != path);
        self.items.insert(
            0,
            Download {
                path: path.to_owned(),
                url: normalize(url).unwrap_or_default(),
                size,
                time,
            },
        );
        self.items.truncate(MAX_ITEMS);
        self.save();
        true
    }

    /// Retire l'entrée de la liste. Le fichier, lui, n'est jamais touché.
    pub fn remove(&mut self, path: &str) -> bool {
        let before = self.items.len();
        self.items.retain(|d| d.path != path);
        let removed = self.items.len() != before;
        if removed {
            self.save();
        }
        removed
    }

    pub fn clear(&mut self) {
        if !self.items.is_empty() {
            self.items.clear();
            self.save();
        }
    }

    fn save(&self) {
        let Some(file) = &self.file else {
            return;
        };
        let text: String = self
            .items
            .iter()
            .map(|d| format!("{}\t{}\t{}\t{}\n", d.time, d.size, d.path, d.url))
            .collect();
        let result = (|| -> io::Result<()> {
            if let Some(dir) = file.parent() {
                fs::create_dir_all(dir)?;
            }
            let tmp = file.with_extension("tmp");
            fs::write(&tmp, text)?;
            fs::rename(tmp, file)
        })();
        if let Err(error) = result {
            eprintln!("petrel : liste des téléchargements non enregistrée : {error}");
        }
    }
}

fn parse(text: &str) -> Vec<Download> {
    let mut items: Vec<Download> = Vec::new();
    for line in text.lines() {
        let mut cols = line.splitn(4, '\t');
        let (Some(time), Some(size), Some(path)) = (cols.next(), cols.next(), cols.next()) else {
            continue;
        };
        let (Ok(time), Ok(size)) = (time.parse(), size.parse()) else {
            continue;
        };
        if !path_ok(path) || items.iter().any(|d| d.path == path) || items.len() >= MAX_ITEMS {
            continue;
        }
        items.push(Download {
            path: path.to_owned(),
            url: normalize(cols.next().unwrap_or("")).unwrap_or_default(),
            size,
            time,
        });
    }
    items
}

pub fn global() -> MutexGuard<'static, Downloads> {
    static DOWNLOADS: OnceLock<Mutex<Downloads>> = OnceLock::new();
    DOWNLOADS
        .get_or_init(|| {
            Mutex::new(Downloads::new(Some(
                store::data_dir().join("downloads.tsv"),
            )))
        })
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn newest_first_and_no_duplicates() {
        let mut d = Downloads::new(None);
        assert!(d.add("/Users/x/Downloads/a.zip", "https://a.example/a.zip", 10, 1));
        assert!(d.add("/Users/x/Downloads/b.zip", "", 20, 2));
        assert!(d.add("/Users/x/Downloads/a.zip", "https://a.example/a.zip", 11, 3));
        let paths: Vec<_> = d.list().iter().map(|x| x.path.as_str()).collect();
        assert_eq!(
            paths,
            ["/Users/x/Downloads/a.zip", "/Users/x/Downloads/b.zip"]
        );
        assert_eq!(d.list()[0].size, 11);
    }

    #[test]
    fn unsafe_paths_are_refused() {
        let mut d = Downloads::new(None);
        for bad in ["relatif/a.zip", "", "/a\tb", "/a\nb", "/a\u{7}b"] {
            assert!(!d.add(bad, "", 1, 1), "{bad:?}");
        }
        assert!(d.list().is_empty());
    }

    #[test]
    fn non_web_origins_are_forgotten() {
        let mut d = Downloads::new(None);
        d.add("/a.bin", "blob:https://x.example/1234", 1, 1);
        assert_eq!(d.list()[0].url, "");
    }

    #[test]
    fn the_list_is_capped() {
        let mut d = Downloads::new(None);
        for i in 0..MAX_ITEMS + 20 {
            d.add(&format!("/f{i}"), "", 1, i as u64);
        }
        assert_eq!(d.list().len(), MAX_ITEMS);
        assert_eq!(d.list()[0].path, format!("/f{}", MAX_ITEMS + 19));
    }

    #[test]
    fn remove_and_clear_only_touch_the_list() {
        let dir = std::env::temp_dir().join(format!("petrel-dl-{}", std::process::id()));
        let real = dir.join("vrai.txt");
        fs::create_dir_all(&dir).unwrap();
        fs::write(&real, "x").unwrap();
        let mut d = Downloads::new(Some(dir.join("downloads.tsv")));
        d.add(real.to_str().unwrap(), "https://a.example/", 1, 1);
        d.add("/autre", "", 1, 2);
        assert!(d.remove("/autre"));
        assert!(!d.remove("/autre"));
        let again = Downloads::new(Some(dir.join("downloads.tsv")));
        assert_eq!(again.list().len(), 1);
        d.clear();
        assert!(d.list().is_empty());
        assert!(
            real.exists(),
            "le fichier téléchargé ne doit jamais être supprimé"
        );
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn corrupt_lines_are_skipped() {
        let items = parse(
            "pas\tbon\n1\t2\t/ok\thttps://a.example/\nx\t2\t/non\n3\t4\trelatif\n1\t2\t/ok\t\n",
        );
        assert_eq!(items.len(), 1);
        assert_eq!(items[0].path, "/ok");
    }
}
