//! Mises à jour : compare la version installée à la dernière publication GitHub.
//!
//! Petrel ne s'installe jamais sans qu'on le demande. Il dit qu'une version plus récente existe et
//! propose de l'installer. Ici, seulement la logique : les requêtes réseau, la vérification de la
//! signature et le remplacement de l'application sont faits par la coque.

use std::cmp::Ordering;

/// Version de ce programme (celle du `Cargo.toml`).
pub const CURRENT: &str = env!("CARGO_PKG_VERSION");
pub const LATEST_API: &str = "https://api.github.com/repos/erdemm1020/petrel/releases/latest";
pub const RELEASES_PAGE: &str = "https://github.com/erdemm1020/petrel/releases";

const DOWNLOADS: &str = "https://github.com/erdemm1020/petrel/releases/download";

/// Clé publique (PEM) qui signe les archives publiées. Vide : pas d'installation automatique,
/// la mise à jour se fait à la main depuis la page de publication.
pub const PUBLIC_KEY: &str = include_str!("update-key.pub.pem");

/// Entre deux vérifications automatiques.
const CHECK_EVERY: u64 = 86_400;

#[derive(Clone, Debug, PartialEq, Eq)]
pub struct Version {
    major: u64,
    minor: u64,
    patch: u64,
    /// `1.0.0-beta.1` : une préversion passe avant la version finale.
    pre: bool,
}

impl Version {
    /// `1.2.3`, `v1.2.3`, `1.2.3-beta.1`, `1.2.3+build`. Rien d'autre.
    pub fn parse(text: &str) -> Option<Self> {
        let text = text.trim();
        let text = text.strip_prefix('v').unwrap_or(text);
        let text = text.split('+').next()?;
        let (core, pre) = match text.split_once('-') {
            Some((core, pre)) => (core, !pre.is_empty()),
            None => (text, false),
        };
        let mut parts = core.split('.');
        let mut number = || -> Option<u64> {
            let part = parts.next()?;
            if part.is_empty() || part.len() > 9 || !part.bytes().all(|b| b.is_ascii_digit()) {
                return None;
            }
            part.parse().ok()
        };
        let version = Self {
            major: number()?,
            minor: number()?,
            patch: number()?,
            pre,
        };
        parts.next().is_none().then_some(version)
    }
}

impl Ord for Version {
    fn cmp(&self, other: &Self) -> Ordering {
        (self.major, self.minor, self.patch, !self.pre).cmp(&(
            other.major,
            other.minor,
            other.patch,
            !other.pre,
        ))
    }
}

impl PartialOrd for Version {
    fn partial_cmp(&self, other: &Self) -> Option<Ordering> {
        Some(self.cmp(other))
    }
}

#[derive(Debug, PartialEq, Eq)]
pub enum Outcome {
    /// Rien de plus récent.
    Current,
    Available {
        version: String,
        url: String,
    },
    /// Réponse illisible ou version inattendue.
    Invalid,
}

/// Valeur texte d'une clé JSON, sans échappement : ce qu'il faut pour un `tag_name`.
fn json_string(json: &str, key: &str) -> Option<String> {
    let needle = format!("\"{key}\"");
    let rest = json[json.find(&needle)? + needle.len()..].trim_start();
    let rest = rest.strip_prefix(':')?.trim_start().strip_prefix('"')?;
    let end = rest.find('"')?;
    let value = &rest[..end];
    (!value.contains('\\')).then(|| value.to_owned())
}

/// Lit la réponse de `releases/latest` et la compare à `current`.
///
/// L'adresse de la page est reconstruite depuis l'étiquette : on n'ouvre jamais une adresse
/// donnée par la réponse.
pub fn evaluate(json: &str, current: &str) -> Outcome {
    let Some(tag) = json_string(json, "tag_name") else {
        return Outcome::Invalid;
    };
    let tag_ok = tag.len() <= 40
        && tag
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-' | b'_' | b'+'));
    let (Some(latest), Some(installed)) = (Version::parse(&tag), Version::parse(current)) else {
        return Outcome::Invalid;
    };
    if !tag_ok {
        return Outcome::Invalid;
    }
    if latest > installed {
        Outcome::Available {
            version: tag.strip_prefix('v').unwrap_or(&tag).to_owned(),
            url: format!("{RELEASES_PAGE}/tag/{tag}"),
        }
    } else {
        Outcome::Current
    }
}

/// `version` est-elle plus récente que `current` ? Une version illisible ne l'est jamais.
pub fn is_newer(version: &str, current: &str) -> bool {
    matches!(
        (Version::parse(version), Version::parse(current)),
        (Some(version), Some(current)) if version > current
    )
}

/// Adresse de l'archive d'une version (`0.3.0`). La signature est à la même adresse, suivie de
/// `.sig`. Reconstruite ici : aucune adresse reçue du réseau n'est jamais téléchargée.
pub fn archive_url(version: &str, base: Option<&str>) -> Option<String> {
    let plain = version.len() <= 40
        && version.starts_with(|c: char| c.is_ascii_digit())
        && version
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || matches!(b, b'.' | b'-'))
        && Version::parse(version).is_some();
    let base = base.unwrap_or(DOWNLOADS);
    plain.then(|| format!("{base}/v{version}/Petrel-v{version}.zip"))
}

/// Faut-il vérifier maintenant ? `last` : dernière vérification (secondes), si elle a eu lieu.
pub fn due(now: u64, last: Option<u64>, auto: bool) -> bool {
    auto && last.is_none_or(|last| last > now || now - last >= CHECK_EVERY)
}

#[cfg(test)]
mod tests {
    use super::*;

    fn v(text: &str) -> Version {
        Version::parse(text).unwrap_or_else(|| panic!("{text}"))
    }

    fn release(tag: &str) -> String {
        format!(
            "{{\"url\":\"https://api.github.com/x\",\"html_url\":\"https://evil.example/\",\
\"tag_name\": \"{tag}\",\"name\":\"Petrel\",\"body\":\"\\\"tag_name\\\": \\\"v9.9.9\\\"\"}}"
        )
    }

    #[test]
    fn only_a_strictly_newer_version_is_newer() {
        assert!(is_newer("0.3.0", "0.2.0"));
        for not in ["0.2.0", "0.1.0", "", "abc"] {
            assert!(!is_newer(not, "0.2.0"), "{not:?}");
        }
    }

    #[test]
    fn archive_address_accepts_only_a_plain_version() {
        assert_eq!(
            archive_url("0.3.0", None).unwrap(),
            "https://github.com/erdemm1020/petrel/releases/download/v0.3.0/Petrel-v0.3.0.zip"
        );
        for bad in [
            "v0.3.0",
            "0.3.0-../..",
            "0.3.0/x",
            " 0.3.0",
            "0.3",
            "1.0.0?x",
            "",
        ] {
            assert!(archive_url(bad, None).is_none(), "{bad:?}");
        }
    }

    #[test]
    fn the_embedded_key_is_never_a_private_one() {
        assert!(PUBLIC_KEY.is_empty() || PUBLIC_KEY.starts_with("-----BEGIN PUBLIC KEY-----"));
        assert!(!PUBLIC_KEY.contains("PRIVATE"));
    }

    #[test]
    fn the_crate_version_parses() {
        assert!(Version::parse(CURRENT).is_some());
    }

    #[test]
    fn versions_compare_numerically_not_as_text() {
        assert!(v("0.10.0") > v("0.9.9"));
        assert!(v("1.0.0") > v("0.99.99"));
        assert!(v("v1.2.3") == v("1.2.3"));
        assert!(v("1.0.0-beta.1") < v("1.0.0"));
        assert!(v("1.0.1-beta") > v("1.0.0"));
        assert!(v("1.2.3+abc") == v("1.2.3"));
    }

    #[test]
    fn malformed_versions_are_rejected() {
        for bad in [
            "",
            "1",
            "1.2",
            "1.2.3.4",
            "a.b.c",
            "1..3",
            "-1.0.0",
            "1.2.3 4",
            "99999999999.0.0",
        ] {
            assert!(Version::parse(bad).is_none(), "{bad:?}");
        }
    }

    #[test]
    fn newer_release_is_reported_with_its_page() {
        assert_eq!(
            evaluate(&release("v0.3.0"), "0.2.0"),
            Outcome::Available {
                version: "0.3.0".to_owned(),
                url: format!("{RELEASES_PAGE}/tag/v0.3.0"),
            }
        );
    }

    #[test]
    fn same_or_older_release_is_not_an_update() {
        assert_eq!(evaluate(&release("v0.2.0"), "0.2.0"), Outcome::Current);
        assert_eq!(evaluate(&release("v0.1.9"), "0.2.0"), Outcome::Current);
        assert_eq!(evaluate(&release("v1.0.0-rc.1"), "1.0.0"), Outcome::Current);
    }

    #[test]
    fn the_page_is_never_taken_from_the_response() {
        let Outcome::Available { url, .. } = evaluate(&release("v0.3.0"), "0.2.0") else {
            panic!("une mise à jour était attendue");
        };
        assert!(url.starts_with(RELEASES_PAGE) && !url.contains("evil"));
    }

    #[test]
    fn a_quoted_tag_inside_the_notes_is_not_the_tag() {
        assert_eq!(evaluate(&release("v0.2.0"), "0.2.0"), Outcome::Current);
    }

    #[test]
    fn garbage_and_hostile_tags_are_invalid() {
        for json in [
            "",
            "pas du json",
            "{}",
            "{\"tag_name\": 5}",
            "{\"tag_name\": \"nightly\"}",
            "{\"tag_name\": \"v1.0.0/../../x\"}",
            "{\"tag_name\": \"v1.0.0\\u0041\"}",
        ] {
            assert_eq!(evaluate(json, "0.2.0"), Outcome::Invalid, "{json}");
        }
        assert_eq!(
            evaluate(&release("v1.0.0"), "pas une version"),
            Outcome::Invalid
        );
    }

    #[test]
    fn checks_happen_at_most_once_a_day_and_only_if_enabled() {
        let now = 1_000_000;
        assert!(due(now, None, true));
        assert!(!due(now, None, false));
        assert!(!due(now, Some(now - 3600), true));
        assert!(due(now, Some(now - CHECK_EVERY), true));
        assert!(
            due(now, Some(now + 10), true),
            "une horloge revenue en arrière ne bloque pas"
        );
    }
}
