//! Page « Historique » : du HTML/CSS pur, sans script, aux couleurs du thème.
//!
//! Tout passe par des liens que la coque native intercepte (`petrel://history…`) :
//! la recherche est un formulaire GET, chaque ligne a ses liens « retirer la page » et
//! « retirer le site ». Les titres et adresses viennent du web : tout est échappé.

use crate::history::{Entry, host_of};
use crate::start_page::{Colors, css_value};

/// Nombre maximal de lignes affichées d'un coup.
pub const LIMIT: usize = 300;

const MONTHS: [&str; 12] = [
    "janvier",
    "février",
    "mars",
    "avril",
    "mai",
    "juin",
    "juillet",
    "août",
    "septembre",
    "octobre",
    "novembre",
    "décembre",
];
const WEEKDAYS: [&str; 7] = [
    "lundi", "mardi", "mercredi", "jeudi", "vendredi", "samedi", "dimanche",
];

pub(crate) fn escape(text: &str) -> String {
    let mut out = String::with_capacity(text.len());
    for c in text.chars() {
        match c {
            '&' => out.push_str("&amp;"),
            '<' => out.push_str("&lt;"),
            '>' => out.push_str("&gt;"),
            '"' => out.push_str("&quot;"),
            '\'' => out.push_str("&#39;"),
            c => out.push(c),
        }
    }
    out
}

/// Encodage pour une valeur de paramètre : tout sauf les caractères non réservés.
pub(crate) fn percent_encode(text: &str) -> String {
    let mut out = String::with_capacity(text.len() * 3 / 2);
    for b in text.bytes() {
        if b.is_ascii_alphanumeric() || matches!(b, b'-' | b'_' | b'.' | b'~') {
            out.push(b as char);
        } else {
            out.push_str(&format!("%{b:02X}"));
        }
    }
    out
}

/// Année, mois (1-12) et jour du mois d'un nombre de jours depuis le 1er janvier 1970.
pub(crate) fn civil_from_days(days: i64) -> (i64, u32, u32) {
    let z = days + 719_468;
    let era = z.div_euclid(146_097);
    let doe = z.rem_euclid(146_097);
    let yoe = (doe - doe / 1460 + doe / 36_524 - doe / 146_096) / 365;
    let doy = doe - (365 * yoe + yoe / 4 - yoe / 100);
    let mp = (5 * doy + 2) / 153;
    let day = (doy - (153 * mp + 2) / 5 + 1) as u32;
    let month = if mp < 10 { mp + 3 } else { mp - 9 } as u32;
    let year = yoe + era * 400 + i64::from(month <= 2);
    (year, month, day)
}

/// 0 = lundi. Le 1er janvier 1970 était un jeudi.
fn weekday(days: i64) -> usize {
    (days + 3).rem_euclid(7) as usize
}

fn day_label(day: i64, today: i64) -> String {
    match today - day {
        0 => "Aujourd’hui".to_owned(),
        1 => "Hier".to_owned(),
        _ => {
            let (year, month, date) = civil_from_days(day);
            let mut label = format!(
                "{} {} {}",
                WEEKDAYS[weekday(day)],
                date,
                MONTHS[month as usize - 1]
            );
            if year != civil_from_days(today).0 {
                label.push_str(&format!(" {year}"));
            }
            label
        }
    }
}

fn clock(local_secs: i64) -> String {
    let s = local_secs.rem_euclid(86_400);
    format!("{:02}:{:02}", s / 3600, s % 3600 / 60)
}

/// `tz_offset` : décalage du fuseau local par rapport à UTC, en secondes. `total` : nombre de
/// pages qui correspondent à la recherche (peut dépasser `entries`).
pub fn html(
    colors: &Colors,
    entries: &[Entry],
    total: usize,
    query: &str,
    tz_offset: i64,
    now: u64,
) -> String {
    let background = css_value(colors.background, "#ffffff");
    let text = css_value(colors.text, "#111111");
    let dim = css_value(colors.dim, "#888888");
    let accent = css_value(colors.accent, "#3478f6");
    let field = css_value(colors.field, "#eeeeee");
    let scheme = if colors.dark { "dark" } else { "light" };
    let radius = if colors.corner.is_finite() {
        (14.0 * colors.corner.clamp(0.0, 1.0)).round() as u32
    } else {
        14
    };
    let today = (now as i64 + tz_offset).div_euclid(86_400);

    let mut rows = String::new();
    let mut current_day = None;
    for entry in entries {
        let local = entry.last as i64 + tz_offset;
        let day = local.div_euclid(86_400);
        if current_day != Some(day) {
            current_day = Some(day);
            rows.push_str(&format!("<h2>{}</h2>", escape(&day_label(day, today))));
        }
        let host = host_of(&entry.url);
        let title = if entry.title.is_empty() {
            &host
        } else {
            &entry.title
        };
        rows.push_str(&format!(
            "<div class=row><a class=main href=\"{url}\" rel=noreferrer>\
<span class=t>{title}</span><span class=u>{host}</span></a>\
<span class=time>{time}</span>\
<a class=x href=\"petrel://history/site?h={host_param}\" title=\"Retirer tout ce site de l’historique\">Site</a>\
<a class=x href=\"petrel://history/delete?u={url_param}\" title=\"Retirer cette page de l’historique\">Retirer</a></div>",
            url = escape(&entry.url),
            title = escape(title),
            host = escape(&host),
            time = clock(local),
            host_param = percent_encode(&host),
            url_param = percent_encode(&entry.url),
        ));
    }

    let summary = if entries.is_empty() {
        if query.trim().is_empty() {
            "Aucune page dans l’historique.".to_owned()
        } else {
            "Aucun résultat.".to_owned()
        }
    } else if total > entries.len() {
        format!(
            "{} pages sur {total}. Affine la recherche pour voir les autres.",
            entries.len()
        )
    } else if total == 1 {
        "1 page.".to_owned()
    } else {
        format!("{total} pages.")
    };
    let clear = if total > 0 && query.trim().is_empty() {
        "<a class=clear href=\"petrel://history/clear\">Tout effacer…</a>"
    } else {
        ""
    };

    format!(
        "<!doctype html><meta charset=utf-8>\
<meta name=viewport content=\"width=device-width,initial-scale=1\"><title>Historique</title>\
<style>\
:root{{color-scheme:{scheme}}}\
html{{background:{background};min-height:100%}}\
body{{margin:0 auto;max-width:760px;padding:44px 28px 80px;color:{text};font:15px -apple-system,system-ui,sans-serif}}\
header{{display:flex;align-items:baseline;justify-content:space-between;gap:16px}}\
h1{{margin:0 0 18px;font-weight:300;font-size:34px;letter-spacing:.04em}}\
a{{color:inherit;text-decoration:none}}\
a.clear{{color:{accent};font-size:14px}}\
form{{margin:0 0 6px}}\
input{{box-sizing:border-box;width:100%;font:inherit;padding:12px 18px;border-radius:{radius}px;\
border:1.5px solid transparent;background:{field};color:{text};outline:none;transition:border-color .2s,box-shadow .2s}}\
input::placeholder{{color:{dim}}}\
input:focus{{border-color:{accent};box-shadow:0 0 0 4px color-mix(in srgb,{accent} 22%,transparent)}}\
p.sum{{margin:10px 2px 6px;color:{dim};font-size:13px}}\
h2{{margin:26px 0 6px 2px;font-size:12px;font-weight:600;letter-spacing:.08em;text-transform:uppercase;color:{dim}}}\
.row{{display:flex;align-items:center;gap:10px;padding:2px 6px 2px 0;border-radius:{radius}px;transition:background .15s}}\
.row:hover{{background:{field}}}\
.main{{flex:1;min-width:0;display:flex;flex-direction:column;padding:8px 12px}}\
.t{{white-space:nowrap;overflow:hidden;text-overflow:ellipsis}}\
.u{{color:{dim};font-size:12.5px;white-space:nowrap;overflow:hidden;text-overflow:ellipsis}}\
.time{{color:{dim};font-size:12.5px;font-variant-numeric:tabular-nums}}\
.x{{color:{dim};font-size:12.5px;padding:5px 9px;border-radius:{radius}px;opacity:0;transition:opacity .15s,color .15s,background .15s}}\
.row:hover .x{{opacity:1}}\
.x:hover{{color:{text};background:color-mix(in srgb,{text} 12%,transparent)}}\
@media (prefers-reduced-motion:reduce){{*{{transition:none!important}}}}\
</style>\
<header><h1>Historique</h1>{clear}</header>\
<form action=\"petrel://history\" method=\"get\">\
<input name=q value=\"{query}\" autofocus autocomplete=off spellcheck=false aria-label=\"Rechercher dans l’historique\" \
placeholder=\"Rechercher dans l’historique\"></form>\
<p class=sum>{summary}</p>{rows}",
        query = escape(query),
        summary = escape(&summary),
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    fn colors() -> Colors<'static> {
        Colors {
            background: "#101010",
            text: "#eeeeee",
            dim: "#999999",
            accent: "#5b8cff",
            field: "#222222",
            dark: true,
            private: false,
            engine: "",
            corner: 1.0,
        }
    }

    fn entry(url: &str, title: &str, last: u64) -> Entry {
        Entry {
            url: url.to_owned(),
            title: title.to_owned(),
            visits: 1,
            last,
        }
    }

    // Mardi 15 décembre 2026, 12:00:00 UTC.
    const NOON: u64 = 20_802 * 86_400 + 12 * 3600;

    #[test]
    fn civil_dates_are_right() {
        assert_eq!(civil_from_days(0), (1970, 1, 1));
        assert_eq!(civil_from_days(20_802), (2026, 12, 15));
        assert_eq!(civil_from_days(19_782), (2024, 2, 29), "année bissextile");
        assert_eq!(civil_from_days(-1), (1969, 12, 31));
        assert_eq!(WEEKDAYS[weekday(20_802)], "mardi");
        assert_eq!(WEEKDAYS[weekday(0)], "jeudi");
    }

    #[test]
    fn days_are_labelled_relative_to_today() {
        let today = 20_802;
        assert_eq!(day_label(today, today), "Aujourd’hui");
        assert_eq!(day_label(today - 1, today), "Hier");
        assert_eq!(day_label(today - 3, today), "samedi 12 décembre");
        assert_eq!(day_label(today - 400, today), "lundi 10 novembre 2025");
    }

    #[test]
    fn entries_are_grouped_by_local_day() {
        let entries = [
            entry("https://a.example/", "A", NOON),
            entry("https://b.example/", "B", NOON - 3600),
            entry("https://c.example/", "C", NOON - 86_400),
        ];
        let page = html(&colors(), &entries, 3, "", 0, NOON);
        assert_eq!(page.matches("<h2>").count(), 2);
        assert!(page.contains("<h2>Aujourd’hui</h2>") && page.contains("<h2>Hier</h2>"));
        assert!(page.contains("12:00") && page.contains("11:00"));
        assert!(page.contains("3 pages."));
    }

    #[test]
    fn time_zone_moves_the_day_boundary() {
        // 23:30 UTC la veille = 00:30 le lendemain à UTC+1.
        let late = 20_801 * 86_400 + 23 * 3600 + 1800;
        let page = html(
            &colors(),
            &[entry("https://a.example/", "A", late)],
            1,
            "",
            3600,
            NOON,
        );
        assert!(page.contains("<h2>Aujourd’hui</h2>") && page.contains("00:30"));
    }

    #[test]
    fn web_content_is_escaped_and_the_page_has_no_script() {
        let hostile = entry(
            "https://evil.example/\"><script>alert(1)</script>",
            "<img src=x onerror=alert(2)>",
            NOON,
        );
        let page = html(
            &colors(),
            &[hostile],
            1,
            "\"><script>alert(3)</script>",
            0,
            NOON,
        );
        assert!(!page.to_lowercase().contains("<script"));
        assert!(!page.contains("<img"));
        assert!(!page.contains("\"><script"));
    }

    #[test]
    fn delete_links_carry_the_encoded_address_and_host() {
        let page = html(
            &colors(),
            &[entry("https://www.example.com/a b?x=1&y=2", "T", NOON)],
            1,
            "",
            0,
            NOON,
        );
        assert!(page.contains(
            "petrel://history/delete?u=https%3A%2F%2Fwww.example.com%2Fa%20b%3Fx%3D1%26y%3D2"
        ));
        assert!(page.contains("petrel://history/site?h=example.com"));
    }

    #[test]
    fn summary_covers_empty_search_and_truncation() {
        assert!(html(&colors(), &[], 0, "", 0, NOON).contains("Aucune page dans l’historique."));
        assert!(html(&colors(), &[], 0, "zzz", 0, NOON).contains("Aucun résultat."));
        let one = [entry("https://a.example/", "A", NOON)];
        assert!(html(&colors(), &one, 900, "a", 0, NOON).contains("1 pages sur 900"));
        assert!(!html(&colors(), &[], 0, "", 0, NOON).contains("Tout effacer"));
        assert!(html(&colors(), &one, 1, "", 0, NOON).contains("petrel://history/clear"));
        assert!(!html(&colors(), &one, 1, "a", 0, NOON).contains("petrel://history/clear"));
    }

    #[test]
    fn percent_encoding_keeps_only_unreserved_characters() {
        assert_eq!(percent_encode("a-b_c.d~e"), "a-b_c.d~e");
        assert_eq!(percent_encode("é /?"), "%C3%A9%20%2F%3F");
    }
}
