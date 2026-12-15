//! Barre d'adresse : transforme ce que l'utilisateur tape en URL à charger.
//!
//! Aucune dépendance, aucune allocation inutile : une seule passe sur l'entrée.

use std::net::{Ipv4Addr, Ipv6Addr};

pub const HOME_URL: &str = "https://www.google.com/";
const SEARCH_PREFIX: &str = "https://www.google.com/search?q=";

/// Schémas acceptés tels quels quand l'utilisateur les tape.
const EXPLICIT_SCHEMES: [&str; 4] = ["https://", "http://", "file://", "about:"];

/// Résout une saisie : URL directe, nom de domaine, adresse locale ou recherche.
pub fn resolve(input: &str) -> String {
    let text = input.trim();
    if text.is_empty() {
        return HOME_URL.to_owned();
    }
    if text.chars().any(char::is_whitespace) {
        return search_url(text);
    }
    if let Some(scheme) = explicit_scheme(text) {
        return if has_target(text, scheme) {
            encode_url(text)
        } else {
            search_url(text)
        };
    }
    match bare_host_scheme(text) {
        Some(scheme) => format!("{scheme}://{}", encode_url(text)),
        None => search_url(text),
    }
}

/// URL de recherche Google pour `query` (encodage `application/x-www-form-urlencoded`).
pub fn search_url(query: &str) -> String {
    let mut url = String::with_capacity(SEARCH_PREFIX.len() + query.len() * 2);
    url.push_str(SEARCH_PREFIX);
    for &byte in query.as_bytes() {
        match byte {
            b'A'..=b'Z' | b'a'..=b'z' | b'0'..=b'9' | b'-' | b'.' | b'_' | b'~' => {
                url.push(byte as char)
            }
            b' ' => url.push('+'),
            _ => push_percent(&mut url, byte),
        }
    }
    url
}

/// Forme courte d'une adresse pour les onglets et la barre : `example.com`, `localhost:3000`,
/// `page.html`. Vide pour `about:blank`.
pub fn display_host(url: &str) -> String {
    let url = url.trim();
    for scheme in ["https://", "http://"] {
        if let Some(rest) = strip_prefix_ci(url, scheme) {
            let authority = authority(rest);
            let host = authority
                .rsplit_once('@')
                .map_or(authority, |(_, host)| host);
            return host.strip_prefix("www.").unwrap_or(host).to_owned();
        }
    }
    if let Some(path) = strip_prefix_ci(url, "file://") {
        return path
            .rsplit('/')
            .find(|part| !part.is_empty())
            .unwrap_or("")
            .to_owned();
    }
    if url.eq_ignore_ascii_case("about:blank") {
        return String::new();
    }
    url.to_owned()
}

fn strip_prefix_ci<'a>(text: &'a str, prefix: &str) -> Option<&'a str> {
    text.get(..prefix.len())
        .filter(|head| head.eq_ignore_ascii_case(prefix))
        .map(|_| &text[prefix.len()..])
}

fn explicit_scheme(text: &str) -> Option<&'static str> {
    EXPLICIT_SCHEMES.into_iter().find(|scheme| {
        text.get(..scheme.len())
            .is_some_and(|head| head.eq_ignore_ascii_case(scheme))
    })
}

/// `http://` seul n'est pas une destination : il faut quelque chose après.
fn has_target(text: &str, scheme: &str) -> bool {
    let rest = &text[scheme.len()..];
    match scheme {
        "file://" | "about:" => true,
        _ => !authority(rest).is_empty(),
    }
}

/// Partie `utilisateur@hôte:port` d'une URL sans schéma.
fn authority(rest: &str) -> &str {
    let end = rest.find(['/', '?', '#']).unwrap_or(rest.len());
    &rest[..end]
}

/// Schéma à ajouter à une saisie sans schéma, ou `None` si ce n'est pas une adresse.
fn bare_host_scheme(text: &str) -> Option<&'static str> {
    let authority = authority(text);
    // `nom@domaine` ressemble à un e-mail, et c'est un vecteur d'hameçonnage.
    if authority.contains('@') {
        return None;
    }
    let host = split_port(authority)?;
    if is_local_host(host) {
        Some("http")
    } else if is_domain(host) {
        Some("https")
    } else {
        None
    }
}

/// Sépare l'hôte du port. `None` si le port est invalide (`javascript:alert(1)`).
fn split_port(authority: &str) -> Option<&str> {
    if let Some(inner) = authority.strip_prefix('[') {
        let (host, tail) = inner.split_once(']')?;
        host.parse::<Ipv6Addr>().ok()?;
        return (tail.is_empty() || valid_port(tail.strip_prefix(':')?)).then_some(authority);
    }
    match authority.rsplit_once(':') {
        Some((host, port)) => valid_port(port).then_some(host),
        None => Some(authority),
    }
}

fn valid_port(port: &str) -> bool {
    !port.is_empty() && port.len() <= 5 && port.bytes().all(|b| b.is_ascii_digit()) && {
        port.parse::<u32>().is_ok_and(|n| (1..=65535).contains(&n))
    }
}

fn is_local_host(host: &str) -> bool {
    host.starts_with('[')
        || host.parse::<Ipv4Addr>().is_ok()
        || host.eq_ignore_ascii_case("localhost")
        || host
            .len()
            .checked_sub(".localhost".len())
            .and_then(|at| host.get(at..))
            .is_some_and(|tail| tail.eq_ignore_ascii_case(".localhost"))
}

/// Nom de domaine ASCII : au moins deux étiquettes, dernière étiquette alphabétique.
///
/// Limite connue : pas de liste de suffixes publics, donc `main.rs` est un domaine.
/// Les noms internationalisés (`café.fr`) partent en recherche, pour l'instant.
fn is_domain(host: &str) -> bool {
    if host.is_empty() || host.len() > 253 {
        return false;
    }
    let mut count = 0;
    let mut last = "";
    for label in host.split('.') {
        let bytes = label.as_bytes();
        let edge_ok = bytes.first().is_some_and(|&b| b != b'-') && bytes.last() != Some(&b'-');
        if bytes.is_empty()
            || bytes.len() > 63
            || !edge_ok
            || !bytes
                .iter()
                .all(|&b| b.is_ascii_alphanumeric() || b == b'-')
        {
            return false;
        }
        count += 1;
        last = label;
    }
    let tld_ok = last.len() >= 2
        && (last.bytes().all(|b| b.is_ascii_alphabetic())
            || last
                .get(..4)
                .is_some_and(|p| p.eq_ignore_ascii_case("xn--")));
    count >= 2 && tld_ok
}

/// Encode en pourcent ce qu'une URL ne peut pas contenir, sans toucher à ce qui est déjà valide.
fn encode_url(text: &str) -> String {
    let mut url = String::with_capacity(text.len());
    for &byte in text.as_bytes() {
        match byte {
            0x00..=0x20
            | 0x7f..
            | b'"'
            | b'<'
            | b'>'
            | b'\\'
            | b'^'
            | b'`'
            | b'{'
            | b'|'
            | b'}' => push_percent(&mut url, byte),
            _ => url.push(byte as char),
        }
    }
    url
}

fn push_percent(out: &mut String, byte: u8) {
    const HEX: &[u8; 16] = b"0123456789ABCDEF";
    out.push('%');
    out.push(HEX[(byte >> 4) as usize] as char);
    out.push(HEX[(byte & 0x0f) as usize] as char);
}

#[cfg(test)]
mod tests {
    use super::*;

    fn google(q: &str) -> String {
        format!("{SEARCH_PREFIX}{q}")
    }

    #[test]
    fn empty_input_goes_home() {
        assert_eq!(resolve(""), HOME_URL);
        assert_eq!(resolve("  \t "), HOME_URL);
    }

    #[test]
    fn words_become_a_search() {
        assert_eq!(resolve("rust"), google("rust"));
        assert_eq!(resolve("  météo paris "), google("m%C3%A9t%C3%A9o+paris"));
        assert_eq!(resolve("c++ & rust?"), google("c%2B%2B+%26+rust%3F"));
    }

    #[test]
    fn domains_get_https() {
        assert_eq!(resolve("example.com"), "https://example.com");
        assert_eq!(
            resolve("Example.COM/Path?a=1#x"),
            "https://Example.COM/Path?a=1#x"
        );
        assert_eq!(
            resolve("sub.example.co.uk:8443/x"),
            "https://sub.example.co.uk:8443/x"
        );
        assert_eq!(resolve("xn--caf-dma.fr"), "https://xn--caf-dma.fr");
    }

    #[test]
    fn explicit_schemes_are_kept() {
        assert_eq!(resolve("http://example.com/a"), "http://example.com/a");
        assert_eq!(resolve("HTTPS://example.com"), "HTTPS://example.com");
        assert_eq!(
            resolve("file:///Users/me/a.html"),
            "file:///Users/me/a.html"
        );
        assert_eq!(resolve("about:blank"), "about:blank");
        assert_eq!(resolve("http://intranet/wiki"), "http://intranet/wiki");
    }

    #[test]
    fn local_addresses_get_http() {
        assert_eq!(resolve("localhost"), "http://localhost");
        assert_eq!(resolve("localhost:3000/app"), "http://localhost:3000/app");
        assert_eq!(resolve("192.168.1.1:8080"), "http://192.168.1.1:8080");
        assert_eq!(resolve("[::1]:8080/x"), "http://[::1]:8080/x");
        assert_eq!(resolve("app.localhost"), "http://app.localhost");
    }

    #[test]
    fn not_an_address_means_search() {
        for input in [
            "1.2.3",
            "3.14",
            "300.1.1.1",
            "a..b",
            "-a.com",
            "a-.com",
            "example.c",
        ] {
            assert_eq!(resolve(input), search_url(input), "{input}");
        }
    }

    #[test]
    fn dangerous_or_unsupported_schemes_are_searched() {
        for input in [
            "javascript:alert(1)",
            "data:text/html,hi",
            "mailto:a@b.fr",
            "ftp://x.org",
        ] {
            assert_eq!(resolve(input), search_url(input), "{input}");
        }
        assert_eq!(
            resolve("example.com:99999"),
            search_url("example.com:99999")
        );
        assert_eq!(resolve("example.com:0"), search_url("example.com:0"));
    }

    #[test]
    fn emails_are_searched_not_visited() {
        assert_eq!(resolve("user@example.com"), search_url("user@example.com"));
    }

    #[test]
    fn scheme_without_target_is_searched() {
        assert_eq!(resolve("http://"), search_url("http://"));
        assert_eq!(resolve("https:///x"), search_url("https:///x"));
    }

    #[test]
    fn whitespace_makes_a_search_even_with_a_scheme() {
        assert_eq!(
            resolve("https://a.com/b c"),
            search_url("https://a.com/b c")
        );
    }

    #[test]
    fn invalid_url_bytes_are_percent_encoded() {
        assert_eq!(
            resolve("example.com/é?q={a}|b"),
            "https://example.com/%C3%A9?q=%7Ba%7D%7Cb"
        );
        assert_eq!(resolve("example.com/a%20b"), "https://example.com/a%20b");
    }

    #[test]
    fn multibyte_input_never_panics() {
        // Les coupes d'octets ne tombent jamais au milieu d'un caractère.
        for input in [
            "é",
            "ééééééé",
            "日本語.jp",
            "http\u{301}://x",
            "[é]:1",
            "😀.com",
        ] {
            let _ = resolve(input);
        }
    }

    #[test]
    fn display_host_shortens_addresses() {
        assert_eq!(
            display_host("https://www.example.com/a?b=1#c"),
            "example.com"
        );
        assert_eq!(display_host("HTTP://Sub.Example.com"), "Sub.Example.com");
        assert_eq!(display_host("http://user@host:8080/x"), "host:8080");
        assert_eq!(display_host("http://localhost:3000/"), "localhost:3000");
        assert_eq!(display_host("file:///Users/me/a.html"), "a.html");
        assert_eq!(display_host("about:blank"), "");
        assert_eq!(display_host(""), "");
        assert_eq!(display_host("é://x"), "é://x");
    }

    #[test]
    fn search_url_leaves_unreserved_characters_alone() {
        assert_eq!(search_url("a-b_c.d~e"), google("a-b_c.d~e"));
    }
}
