//! Les adresses sans leurs traceurs de clics.

/// Retire de l'adresse les paramètres qui ne servent qu'à suivre le lecteur.
pub fn clean(url: &str) -> String {
    let web = url.starts_with("https://") || url.starts_with("http://");
    let (address, fragment) = url.split_at(url.find('#').unwrap_or(url.len()));
    let Some((page, query)) = address.split_once('?').filter(|_| web) else {
        return url.to_owned();
    };
    let kept: Vec<&str> = query.split('&').filter(|pair| !is_tracker(pair)).collect();
    let mark = if kept.is_empty() { "" } else { "?" };
    format!("{page}{mark}{}{fragment}", kept.join("&"))
}

fn is_tracker(pair: &str) -> bool {
    const NAMES: [&str; 9] = [
        "fbclid", "gclid", "dclid", "msclkid", "yclid", "mc_cid", "mc_eid", "igshid", "twclid",
    ];
    let name = pair.split('=').next().unwrap_or(pair);
    name.starts_with("utm_") || NAMES.contains(&name)
}

#[cfg(test)]
mod tests {
    use super::clean;

    #[test]
    fn trackers_leave_and_the_rest_stays() {
        assert_eq!(
            clean("https://a.fr/p?id=3&utm_source=x&utm_medium=y&fbclid=z#bas"),
            "https://a.fr/p?id=3#bas"
        );
        assert_eq!(clean("https://a.fr/p?gclid=1"), "https://a.fr/p");
        assert_eq!(
            clean("https://a.fr/p?q=utm_source&x"),
            "https://a.fr/p?q=utm_source&x"
        );
        assert_eq!(
            clean("https://a.fr/p#?fbclid=1"),
            "https://a.fr/p#?fbclid=1"
        );
        assert_eq!(
            clean("mailto:a@b.fr?utm_source=1"),
            "mailto:a@b.fr?utm_source=1"
        );
    }
}
