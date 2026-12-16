//! Zoom : une taille par défaut pour toutes les pages, et celle choisie pour un site, retenue.
//!
//! Réglages `zoom.default` (pourcentage) et `zoom.sites` (`hôte:pourcentage` séparés par des
//! espaces, le plus récent d'abord).

use crate::blocker::site_of;

const STEPS: [u16; 13] = [50, 67, 75, 80, 90, 100, 110, 125, 150, 175, 200, 250, 300];
const MIN: u16 = STEPS[0];
const MAX: u16 = STEPS[STEPS.len() - 1];
const MAX_SITES: usize = 300;

fn valid(text: &str) -> Option<u16> {
    text.parse().ok().filter(|p| (MIN..=MAX).contains(p))
}

/// Un pourcentage lu dans les réglages ; 100 s'il est absent ou illisible.
pub fn parse(text: &str) -> u16 {
    valid(text).unwrap_or(100)
}

/// Le cran suivant (`direction` > 0) ou précédent (< 0) à partir de `current`.
pub fn next(current: u16, direction: i32) -> u16 {
    match direction.signum() {
        1 => STEPS.into_iter().find(|&s| s > current).unwrap_or(MAX),
        -1 => STEPS
            .into_iter()
            .rev()
            .find(|&s| s < current)
            .unwrap_or(MIN),
        _ => current,
    }
}

fn entries(sites: &str) -> impl Iterator<Item = (&str, u16)> {
    sites.split_ascii_whitespace().filter_map(|entry| {
        let (host, percent) = entry.rsplit_once(':')?;
        Some((host, valid(percent)?))
    })
}

/// La taille à appliquer à cette adresse.
pub fn for_url(default: u16, sites: &str, url: &str) -> u16 {
    site_of(url)
        .and_then(|host| entries(sites).find(|(site, _)| *site == host))
        .map_or(default, |(_, percent)| percent)
}

/// La nouvelle liste après avoir mis le site à `percent`. Revenir au défaut l'oublie.
/// `None` : l'adresse n'a pas de site (page d'accueil, fichier).
pub fn remember(sites: &str, url: &str, percent: u16, default: u16) -> Option<String> {
    let host = site_of(url)?;
    let kept = (percent != default).then(|| format!("{host}:{percent}"));
    let others = entries(sites)
        .filter(|(site, _)| *site != host)
        .map(|(site, percent)| format!("{site}:{percent}"));
    let list: Vec<String> = kept.into_iter().chain(others).take(MAX_SITES).collect();
    Some(list.join(" "))
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn steps_go_up_and_down_and_stop_at_the_ends() {
        assert_eq!(next(100, 1), 110);
        assert_eq!(next(100, -1), 90);
        assert_eq!(next(105, 1), 110);
        assert_eq!(next(MAX, 1), MAX);
        assert_eq!(next(MIN, -1), MIN);
        assert_eq!(next(125, 0), 125);
    }

    #[test]
    fn unreadable_settings_mean_full_size() {
        for bad in ["", "abc", "0", "49", "301", "-5"] {
            assert_eq!(parse(bad), 100, "{bad:?}");
        }
        assert_eq!(parse("125"), 125);
    }

    #[test]
    fn a_site_keeps_its_own_size_and_others_follow_the_default() {
        let sites = remember("", "https://a.example/page", 150, 100).unwrap();
        assert_eq!(for_url(100, &sites, "http://a.example/other"), 150);
        assert_eq!(for_url(125, &sites, "https://b.example/"), 125);
        assert_eq!(for_url(125, &sites, "about:blank"), 125);
    }

    #[test]
    fn going_back_to_the_default_forgets_the_site() {
        let sites = remember("a.example:150 b.example:80", "https://a.example/", 100, 100);
        assert_eq!(sites.as_deref(), Some("b.example:80"));
    }

    #[test]
    fn pages_without_a_site_are_not_remembered() {
        assert_eq!(remember("", "about:blank", 150, 100), None);
        assert_eq!(remember("", "file:///tmp/a.html", 150, 100), None);
    }

    #[test]
    fn the_list_stays_bounded_and_keeps_the_latest() {
        let mut sites = String::new();
        for i in 0..MAX_SITES + 20 {
            sites = remember(&sites, &format!("https://s{i}.example/"), 150, 100).unwrap();
        }
        assert_eq!(sites.split_ascii_whitespace().count(), MAX_SITES);
        assert!(sites.starts_with(&format!("s{}.example:150", MAX_SITES + 19)));
    }
}
