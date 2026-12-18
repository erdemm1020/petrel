//! Historique : les pages vues, classées par fréquence et par récence.
//!
//! Un fichier texte `history.tsv` (`dernière visite \t visites \t adresse \t titre`), réécrit
//! de façon atomique. Au plus `MAX_ENTRIES` entrées : les moins utiles partent d'abord.

use std::collections::HashMap;
use std::io;
use std::path::PathBuf;
use std::sync::{Mutex, MutexGuard, OnceLock};
use std::{fs, time::SystemTime};

use crate::store;

const MAX_ENTRIES: usize = 5000;
/// Au-delà de cette marge, on élague d'un coup plutôt qu'à chaque visite.
const SLACK: usize = 250;
/// Écriture disque tous les N changements (et à la fermeture).
const FLUSH_EVERY: u32 = 20;
const DAY: f64 = 86_400.0;

#[derive(Clone, Debug, PartialEq)]
pub struct Entry {
    pub url: String,
    pub title: String,
    pub visits: u32,
    pub last: u64,
}

pub struct History {
    path: Option<PathBuf>,
    entries: HashMap<String, Entry>,
    pending: u32,
}

pub fn now() -> u64 {
    SystemTime::now()
        .duration_since(SystemTime::UNIX_EPOCH)
        .map_or(0, |d| d.as_secs())
}

/// Seules les pages web entrent dans l'historique, sans leur ancre.
pub(crate) fn normalize(url: &str) -> Option<String> {
    let url = url.trim();
    let lower = url.get(..8).unwrap_or(url).to_ascii_lowercase();
    if !(lower.starts_with("http://") || lower.starts_with("https://")) || url.len() > 2000 {
        return None;
    }
    Some(url.split('#').next().unwrap_or(url).to_owned())
}

pub(crate) fn clean_title(title: &str) -> String {
    title
        .chars()
        .map(|c| if c.is_control() { ' ' } else { c })
        .collect::<String>()
        .trim()
        .chars()
        .take(200)
        .collect()
}

/// Adresse sans schéma ni `www.`, en minuscules : ce que l'on compare à la saisie.
fn bare(url: &str) -> String {
    let url = url.to_ascii_lowercase();
    let url = url.split_once("://").map_or(url.as_str(), |(_, rest)| rest);
    url.strip_prefix("www.").unwrap_or(url).to_owned()
}

/// Nom d'hôte de l'adresse, en minuscules et sans `www.` : ce qui désigne « un site ».
pub(crate) fn host_of(url: &str) -> String {
    let rest = url.split_once("://").map_or(url, |(_, rest)| rest);
    let authority = rest.split(['/', '?', '#']).next().unwrap_or("");
    let authority = authority.rsplit('@').next().unwrap_or(authority);
    let host = match authority.strip_prefix('[') {
        Some(v6) => v6.split(']').next().unwrap_or(v6),
        None => authority.split(':').next().unwrap_or(authority),
    }
    .to_ascii_lowercase();
    host.strip_prefix("www.").map(str::to_owned).unwrap_or(host)
}

fn matches(entry: &Entry, words: &[String]) -> bool {
    let address = bare(&entry.url);
    let title = entry.title.to_lowercase();
    words
        .iter()
        .all(|w| address.contains(w.as_str()) || title.contains(w.as_str()))
}

fn score(entry: &Entry, now: u64) -> f64 {
    let age_days = now.saturating_sub(entry.last) as f64 / DAY;
    (1.0 + f64::from(entry.visits).ln()) / (1.0 + age_days / 7.0)
}

impl History {
    pub fn new(path: Option<PathBuf>) -> Self {
        let entries = path
            .as_ref()
            .and_then(|p| fs::read_to_string(p).ok())
            .map(|text| parse(&text))
            .unwrap_or_default();
        Self {
            path,
            entries,
            pending: 0,
        }
    }

    #[cfg(test)]
    pub fn len(&self) -> usize {
        self.entries.len()
    }

    /// Note une visite. Rend `false` si l'adresse n'a pas sa place dans l'historique.
    pub fn visit(&mut self, url: &str, title: &str, now: u64) -> bool {
        let Some(url) = normalize(url) else {
            return false;
        };
        let title = clean_title(title);
        let entry = self.entries.entry(url.clone()).or_insert_with(|| Entry {
            url,
            title: String::new(),
            visits: 0,
            last: now,
        });
        entry.visits = entry.visits.saturating_add(1);
        entry.last = now;
        if !title.is_empty() {
            entry.title = title;
        }
        self.pending += 1;
        if self.entries.len() > MAX_ENTRIES + SLACK {
            self.prune(now);
        }
        if self.pending >= FLUSH_EVERY {
            let _ = self.flush();
        }
        true
    }

    fn prune(&mut self, now: u64) {
        let mut ranked: Vec<(f64, String)> = self
            .entries
            .values()
            .map(|e| (score(e, now), e.url.clone()))
            .collect();
        ranked.sort_by(|a, b| a.0.total_cmp(&b.0));
        let excess = self.entries.len().saturating_sub(MAX_ENTRIES);
        for (_, url) in ranked.into_iter().take(excess) {
            self.entries.remove(&url);
        }
    }

    /// Les meilleures entrées pour `query` : chaque mot doit figurer dans l'adresse ou le titre.
    /// Une saisie vide donne les plus utiles.
    pub fn query(&self, query: &str, limit: usize, now: u64) -> Vec<&Entry> {
        let words: Vec<String> = query.split_whitespace().map(str::to_lowercase).collect();
        let mut hits: Vec<(f64, &Entry)> = self
            .entries
            .values()
            .filter_map(|entry| {
                if !matches(entry, &words) {
                    return None;
                }
                let address = bare(&entry.url);
                // Un mot qui ouvre l'adresse (`wiki` → wikipedia.org) passe devant.
                let prefix = words.iter().any(|w| address.starts_with(w.as_str()));
                let boost = if prefix { 3.0 } else { 1.0 };
                Some((score(entry, now) * boost, entry))
            })
            .collect();
        hits.sort_by(|a, b| b.0.total_cmp(&a.0).then_with(|| a.1.url.cmp(&b.1.url)));
        hits.into_iter().take(limit).map(|(_, e)| e).collect()
    }

    /// Les pages les plus récentes qui correspondent à `query` (au plus `limit`), et le nombre
    /// total de correspondances.
    pub fn recent(&self, query: &str, limit: usize) -> (Vec<Entry>, usize) {
        let words: Vec<String> = query.split_whitespace().map(str::to_lowercase).collect();
        let mut hits: Vec<&Entry> = self
            .entries
            .values()
            .filter(|e| matches(e, &words))
            .collect();
        hits.sort_by(|a, b| b.last.cmp(&a.last).then_with(|| a.url.cmp(&b.url)));
        let total = hits.len();
        (hits.into_iter().take(limit).cloned().collect(), total)
    }

    /// Retire une page. L'effacement va tout de suite sur le disque.
    pub fn remove(&mut self, url: &str) -> bool {
        let Some(url) = normalize(url) else {
            return false;
        };
        let removed = self.entries.remove(&url).is_some();
        if removed {
            self.pending = 1;
            let _ = self.flush();
        }
        removed
    }

    /// Retire toutes les pages d'un site (`www.` ignoré). Rend le nombre de pages retirées.
    pub fn remove_host(&mut self, host: &str) -> usize {
        let host = host_of(host);
        if host.is_empty() {
            return 0;
        }
        let before = self.entries.len();
        self.entries.retain(|url, _| host_of(url) != host);
        let removed = before - self.entries.len();
        if removed > 0 {
            self.pending = 1;
            let _ = self.flush();
        }
        removed
    }

    /// Oublie les pages pas revues depuis plus de `days` jours.
    pub fn forget_older(&mut self, days: u64, now: u64) -> usize {
        let limit = now.saturating_sub(days.saturating_mul(86_400));
        let before = self.entries.len();
        self.entries.retain(|_, entry| entry.last >= limit);
        let removed = before - self.entries.len();
        if removed > 0 {
            self.pending += 1;
            let _ = self.flush();
        }
        removed
    }

    pub fn clear(&mut self) {
        self.entries.clear();
        self.pending = 1;
        let _ = self.flush();
    }

    /// Écrit sur disque s'il y a du nouveau depuis la dernière écriture.
    pub fn flush(&mut self) -> io::Result<()> {
        if self.pending == 0 {
            return Ok(());
        }
        self.pending = 0;
        let Some(path) = &self.path else {
            return Ok(());
        };
        if let Some(dir) = path.parent() {
            fs::create_dir_all(dir)?;
        }
        let mut rows: Vec<&Entry> = self.entries.values().collect();
        rows.sort_by(|a, b| a.last.cmp(&b.last).then_with(|| a.url.cmp(&b.url)));
        let text: String = rows
            .iter()
            .map(|e| format!("{}\t{}\t{}\t{}\n", e.last, e.visits, e.url, e.title))
            .collect();
        let tmp = path.with_extension("tmp");
        fs::write(&tmp, text)?;
        fs::rename(tmp, path)
    }
}

fn parse(text: &str) -> HashMap<String, Entry> {
    text.lines()
        .filter_map(|line| {
            let mut cols = line.splitn(4, '\t');
            let last = cols.next()?.parse().ok()?;
            let visits = cols.next()?.parse().ok()?;
            let url = normalize(cols.next()?)?;
            let title = clean_title(cols.next().unwrap_or(""));
            Some((
                url.clone(),
                Entry {
                    url,
                    title,
                    visits,
                    last,
                },
            ))
        })
        .collect()
}

/// Historique global, ouvert à la première utilisation.
pub fn global() -> MutexGuard<'static, History> {
    static HISTORY: OnceLock<Mutex<History>> = OnceLock::new();
    HISTORY
        .get_or_init(|| Mutex::new(History::new(Some(store::data_dir().join("history.tsv")))))
        .lock()
        .unwrap_or_else(|poisoned| poisoned.into_inner())
}

#[cfg(test)]
mod tests {
    use super::*;

    const T: u64 = 1_800_000_000;

    fn urls(h: &History, q: &str) -> Vec<String> {
        h.query(q, 10, T).iter().map(|e| e.url.clone()).collect()
    }

    #[test]
    fn old_pages_are_forgotten() {
        const DAY: u64 = 86_400;
        let mut history = History::new(None);
        history.visit("https://vieux.fr/", "", 0);
        history.visit("https://neuf.fr/", "", 40 * DAY);
        assert_eq!(history.forget_older(30, 41 * DAY), 1);
        assert_eq!(history.len(), 1);
        assert_eq!(history.forget_older(30, 41 * DAY), 0);
    }

    #[test]
    fn only_web_pages_are_kept() {
        let mut h = History::new(None);
        assert!(h.visit("https://example.com/", "Example", T));
        assert!(h.visit("HTTP://example.org", "", T));
        for bad in [
            "petrel://go?q=x",
            "file:///etc/passwd",
            "about:blank",
            "javascript:1",
            "",
        ] {
            assert!(!h.visit(bad, "x", T), "{bad}");
        }
        assert_eq!(h.len(), 2);
    }

    #[test]
    fn fragment_is_dropped_and_visits_add_up() {
        let mut h = History::new(None);
        h.visit("https://example.com/a#top", "A", T);
        h.visit("https://example.com/a#bottom", "A bis", T + 5);
        assert_eq!(h.len(), 1);
        let e = &h.query("", 5, T + 5)[0];
        assert_eq!((e.visits, e.last, e.title.as_str()), (2, T + 5, "A bis"));
    }

    #[test]
    fn empty_title_keeps_the_old_one() {
        let mut h = History::new(None);
        h.visit("https://example.com/", "Example", T);
        h.visit("https://example.com/", "", T + 1);
        assert_eq!(h.query("", 1, T)[0].title, "Example");
    }

    #[test]
    fn every_word_must_match_address_or_title() {
        let mut h = History::new(None);
        h.visit("https://www.wikipedia.org/", "Wikipédia", T);
        h.visit("https://doc.rust-lang.org/book/", "The Rust Book", T);
        assert_eq!(urls(&h, "rust book"), ["https://doc.rust-lang.org/book/"]);
        assert_eq!(urls(&h, "WIKI"), ["https://www.wikipedia.org/"]);
        assert!(urls(&h, "rust wiki").is_empty());
        assert_eq!(urls(&h, "").len(), 2);
    }

    #[test]
    fn scheme_and_www_are_not_searchable() {
        let mut h = History::new(None);
        h.visit("https://www.example.com/", "x", T);
        assert!(urls(&h, "https").is_empty());
        assert!(urls(&h, "www").is_empty());
        assert_eq!(urls(&h, "example.com").len(), 1);
    }

    #[test]
    fn frequent_and_recent_come_first() {
        let mut h = History::new(None);
        h.visit("https://old.example/", "", T - 90 * 86_400);
        for _ in 0..3 {
            h.visit("https://often.example/", "", T - 86_400);
        }
        h.visit("https://new.example/", "", T);
        let order = urls(&h, "example");
        assert_eq!(order[0], "https://often.example/");
        assert_eq!(order.last().unwrap(), "https://old.example/");
    }

    #[test]
    fn address_prefix_beats_a_mere_substring() {
        let mut h = History::new(None);
        h.visit("https://blog.example/rust-notes", "Rust notes", T);
        h.visit("https://rust-lang.org/", "", T);
        assert_eq!(urls(&h, "rust")[0], "https://rust-lang.org/");
    }

    #[test]
    fn hostile_titles_cannot_break_the_file_format() {
        let mut h = History::new(None);
        h.visit("https://example.com/", "a\tb\nc\r\nd", T);
        assert_eq!(h.query("", 1, T)[0].title, "a b c  d");
    }

    #[test]
    fn prune_drops_the_least_useful() {
        let mut h = History::new(None);
        h.visit("https://keep.example/", "", T);
        h.visit("https://keep.example/", "", T);
        for i in 0..=(MAX_ENTRIES + SLACK) {
            h.visit(&format!("https://site{i}.example/"), "", T - 400 * 86_400);
        }
        assert!(h.len() <= MAX_ENTRIES + 1);
        assert_eq!(urls(&h, "keep").len(), 1);
    }

    #[test]
    fn survives_a_round_trip_on_disk() {
        let dir = std::env::temp_dir().join(format!("petrel-history-{}", std::process::id()));
        let path = dir.join("history.tsv");
        let mut h = History::new(Some(path.clone()));
        h.visit("https://example.com/a", "Page A", T);
        h.visit("https://example.com/a", "Page A", T + 1);
        h.visit("https://example.org/", "", T + 2);
        h.flush().unwrap();
        let again = History::new(Some(path.clone()));
        assert_eq!(again.len(), 2);
        let e = &again.query("page", 1, T + 2)[0];
        assert_eq!((e.visits, e.last), (2, T + 1));
        let mut again = again;
        again.clear();
        assert_eq!(History::new(Some(path)).len(), 0);
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn corrupt_lines_are_skipped() {
        let text = "pas\tun\tnombre\nabc\n12\t3\tfile:///x\tt\n12\t3\thttps://ok.example/\tOK\n";
        let map = parse(text);
        assert_eq!(map.len(), 1);
        assert_eq!(map["https://ok.example/"].visits, 3);
    }

    #[test]
    fn flush_does_nothing_when_nothing_changed() {
        let dir = std::env::temp_dir().join(format!("petrel-clean-{}", std::process::id()));
        let path = dir.join("history.tsv");
        let mut h = History::new(Some(path.clone()));
        h.flush().unwrap();
        assert!(!path.exists(), "rien à écrire, rien d'écrit");
        h.visit("https://example.com/", "", T);
        h.flush().unwrap();
        fs::remove_file(&path).unwrap();
        h.flush().unwrap();
        assert!(!path.exists(), "déjà écrit : pas de réécriture");
        let _ = fs::remove_dir_all(dir);
    }

    #[test]
    fn host_of_ignores_scheme_port_userinfo_and_www() {
        assert_eq!(host_of("https://www.Example.com/a?b#c"), "example.com");
        assert_eq!(host_of("http://user:pw@example.com:8080/x"), "example.com");
        assert_eq!(host_of("https://[::1]:3000/"), "::1");
        assert_eq!(host_of("example.com"), "example.com");
        assert_eq!(host_of("https://sub.example.com/"), "sub.example.com");
    }

    #[test]
    fn recent_lists_newest_first_and_counts_everything() {
        let mut h = History::new(None);
        h.visit("https://a.example/", "A", 100);
        h.visit("https://b.example/", "B", 300);
        h.visit("https://c.example/page", "Charlie", 200);
        let (rows, total) = h.recent("", 2);
        assert_eq!(total, 3);
        let urls: Vec<_> = rows.iter().map(|e| e.url.as_str()).collect();
        assert_eq!(urls, ["https://b.example/", "https://c.example/page"]);
        let (rows, total) = h.recent("charl", 10);
        assert_eq!((rows.len(), total), (1, 1));
    }

    #[test]
    fn remove_takes_one_page_and_remove_host_takes_the_whole_site() {
        let mut h = History::new(None);
        h.visit("https://example.com/", "", 1);
        h.visit("https://www.example.com/deux", "", 2);
        h.visit("https://example.com.evil.test/", "", 3);
        h.visit("https://sub.example.com/", "", 4);
        assert!(h.remove("https://example.com/#ancre"));
        assert!(!h.remove("https://example.com/"));
        assert!(!h.remove("about:blank"));
        assert_eq!(
            h.remove_host("https://example.com/n-importe"),
            1,
            "www.example.com part avec le site"
        );
        assert_eq!(h.len(), 2, "un autre domaine ou un sous-domaine reste");
        assert_eq!(h.remove_host(""), 0);
    }

    #[test]
    fn removal_reaches_the_disk_at_once() {
        let dir = std::env::temp_dir().join(format!("petrel-history-rm-{}", std::process::id()));
        let path = dir.join("history.tsv");
        let mut h = History::new(Some(path.clone()));
        h.visit("https://a.example/", "A", 1);
        h.visit("https://b.example/", "B", 2);
        h.flush().unwrap();
        h.remove_host("a.example");
        let again = History::new(Some(path));
        assert_eq!(again.len(), 1);
        let _ = fs::remove_dir_all(dir);
    }
}
