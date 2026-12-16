//! Bloqueur de publicités et de traqueurs : fabrique les règles que WebKit compile et applique lui-même
//! (`WKContentRuleList`). Deux sources : une petite liste intégrée, et les listes au format Adblock Plus
//! (EasyList, EasyPrivacy, Liste FR) que la coque télécharge en mode « complet ».

use std::fmt::Write;

/// WebKit refuse une liste de plus de 150 000 règles.
const MAX_RULES: usize = 145_000;
/// Sélecteurs génériques regroupés par règle : moins de règles, compilation plus rapide.
const SELECTORS_PER_RULE: usize = 40;

/// Régies et traqueurs les plus répandus : de quoi bloquer l'essentiel sans rien télécharger.
const BUILTIN: &str = "\
doubleclick.net googlesyndication.com googleadservices.com google-analytics.com googletagservices.com \
googletagmanager.com adservice.google.com 2mdn.net app-measurement.com amazon-adsystem.com adnxs.com \
adsrvr.org adform.net adroll.com advertising.com adsafeprotected.com moatads.com rubiconproject.com \
pubmatic.com openx.net casalemedia.com indexww.com criteo.com criteo.net taboola.com outbrain.com \
smartadserver.com sascdn.com teads.tv sharethrough.com triplelift.com 33across.com yieldmo.com \
media.net bidswitch.net contextweb.com gumgum.com sonobi.com lijit.com sovrn.com spotxchange.com \
smaato.net inmobi.com applovin.com unityads.unity3d.com mopub.com chartboost.com vungle.com \
popads.net popcash.net propellerads.com adcash.com exoclick.com juicyads.com trafficjunky.net \
revcontent.com mgid.com zergnet.com content-ad.net adblade.com scorecardresearch.com quantserve.com \
quantcount.com hotjar.com mouseflow.com fullstory.com crazyegg.com clarity.ms mixpanel.com \
segment.io segment.com amplitude.com heapanalytics.com newrelic.com nr-data.net chartbeat.com \
chartbeat.net parsely.com bluekai.com demdex.net omtrdc.net everesttech.net krxd.net exelator.com \
eyeota.net tapad.com agkn.com rlcdn.com mathtag.com simpli.fi serving-sys.com flashtalking.com \
sizmek.com adition.com adtech.de adtechus.com yieldlab.net weborama.fr weborama.com xiti.com \
at-internet.com ati-host.net mediametrie-estat.com estat.com effiliation.com tradedoubler.com \
zanox.com awin1.com connect.facebook.net analytics.twitter.com ads-twitter.com ads.linkedin.com \
px.ads.linkedin.com snap.licdn.com bat.bing.com mc.yandex.ru ads.yahoo.com analytics.yahoo.com \
ads.tiktok.com analytics.tiktok.com sc-static.net ct.pinterest.com branch.io appsflyer.com adjust.com";

/// Les règles d'une liste, prêtes à compiler. `json` est vide s'il n'y a aucune règle.
pub struct Rules {
    pub json: String,
    #[cfg_attr(not(test), allow(dead_code))] // vérifié par les tests
    pub count: usize,
}

struct Writer {
    out: String,
    count: usize,
}

impl Writer {
    fn new() -> Self {
        Self {
            out: String::from("["),
            count: 0,
        }
    }

    fn push(&mut self, rule: &str) {
        if self.count >= MAX_RULES {
            return;
        }
        if self.count > 0 {
            self.out.push(',');
        }
        self.out.push_str(rule);
        self.count += 1;
    }

    fn finish(mut self) -> Rules {
        if self.count == 0 {
            return Rules {
                json: String::new(),
                count: 0,
            };
        }
        self.out.push(']');
        Rules {
            json: self.out,
            count: self.count,
        }
    }
}

/// La page elle-même n'est jamais bloquée : seuls ses éléments le sont.
const KEEP_TOP_DOCUMENT: &str = r#"{"trigger":{"url-filter":".*","resource-type":["document"],"load-context":["top-frame"]},"action":{"type":"ignore-previous-rules"}}"#;

pub fn builtin() -> Rules {
    let mut writer = Writer::new();
    for domain in BUILTIN.split_ascii_whitespace() {
        let filter = format!("^[^:]+:(//)?([^/]+\\.)?{}[/:]", escape_regex(domain));
        writer.push(&format!(
            r#"{{"trigger":{{"url-filter":{},"load-type":["third-party"]}},"action":{{"type":"block"}}}}"#,
            json_string(&filter)
        ));
    }
    writer.push(KEEP_TOP_DOCUMENT);
    writer.finish()
}

fn json_string(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 2);
    out.push('"');
    for c in text.chars() {
        match c {
            '"' => out.push_str("\\\""),
            '\\' => out.push_str("\\\\"),
            c if (c as u32) < 0x20 => {
                let _ = write!(out, "\\u{:04x}", c as u32);
            }
            c => out.push(c),
        }
    }
    out.push('"');
    out
}

fn json_array<S: AsRef<str>>(items: &[S]) -> String {
    let parts: Vec<_> = items.iter().map(|i| json_string(i.as_ref())).collect();
    format!("[{}]", parts.join(","))
}

fn escape_regex(text: &str) -> String {
    let mut out = String::with_capacity(text.len() + 4);
    for c in text.chars() {
        if ".+?()[]{}|^$\\*".contains(c) {
            out.push('\\');
        }
        out.push(c);
    }
    out
}

/// Motif Adblock (`||pub.com^`, `/banniere*.gif|`) vers le sous-ensemble d'expressions de WebKit.
fn url_filter(pattern: &str) -> Option<String> {
    if !pattern.is_ascii() || pattern.contains(' ') {
        return None;
    }
    let (mut body, anchor) = if let Some(rest) = pattern.strip_prefix("||") {
        (rest, "^[^:]+:(//)?([^/]+\\.)?")
    } else if let Some(rest) = pattern.strip_prefix('|') {
        (rest, "^")
    } else {
        (pattern, "")
    };
    let end = body.ends_with('|');
    if end {
        body = &body[..body.len() - 1];
    }
    if anchor.is_empty() {
        body = body.trim_start_matches('*');
    }
    if !end {
        body = body.trim_end_matches('*');
    }

    let mut out = String::from(anchor);
    let bare_host = anchor.len() > 1 && !body.trim_end_matches('^').contains(['/', '^', '*', '?']);
    let last = body.len().saturating_sub(1);
    for (i, c) in body.char_indices() {
        match c {
            '*' => out.push_str(".*"),
            '^' if i == last && bare_host => out.push_str("[/:]"),
            '^' if i == last && !end => out.push_str("([^a-zA-Z0-9_.%-].*)?$"),
            '^' => out.push_str("[^a-zA-Z0-9_.%-]"),
            c if ".+?()[]{}|$\\".contains(c) => {
                out.push('\\');
                out.push(c);
            }
            c => out.push(c),
        }
    }
    if end {
        out.push('$');
    }
    Some(out)
}

/// Domaine utilisable dans `if-domain` : ASCII, sans joker.
fn domain_value(domain: &str) -> Option<String> {
    let ok = !domain.is_empty()
        && domain.contains('.')
        && domain
            .bytes()
            .all(|b| b.is_ascii_alphanumeric() || b == b'.' || b == b'-' || b == b'_');
    ok.then(|| format!("*{}", domain.to_ascii_lowercase()))
}

/// `if-domain` ou `unless-domain` à partir d'une liste `a.com,~b.com`. WebKit ne sait pas faire les
/// deux à la fois : ces règles-là sont abandonnées plutôt qu'élargies.
fn domain_condition(list: &str, separator: char) -> Option<String> {
    let (mut only, mut except) = (Vec::new(), Vec::new());
    let mut wanted_positive = false;
    for domain in list.split(separator).filter(|d| !d.is_empty()) {
        match domain.strip_prefix('~') {
            Some(negated) => except.push(domain_value(negated)?),
            None => {
                wanted_positive = true;
                only.extend(domain_value(domain));
            }
        }
    }
    match (only.is_empty(), except.is_empty()) {
        (true, true) if !wanted_positive => Some(String::new()),
        (false, true) => Some(format!(r#","if-domain":{}"#, json_array(&only))),
        (true, false) if !wanted_positive => {
            Some(format!(r#","unless-domain":{}"#, json_array(&except)))
        }
        _ => None,
    }
}

const ALL_TYPES: [&str; 8] = [
    "image",
    "style-sheet",
    "script",
    "font",
    "raw",
    "svg-document",
    "media",
    "popup",
];

#[derive(Default)]
struct Options {
    types: Vec<&'static str>,
    excluded: Vec<&'static str>,
    frame: bool,
    document: bool,
    load: Option<&'static str>,
    domains: String,
}

fn parse_options(text: &str) -> Option<Options> {
    let mut o = Options::default();
    for option in text.split(',') {
        let option = option.trim();
        if let Some(list) = option
            .strip_prefix("domain=")
            .or_else(|| option.strip_prefix("from="))
        {
            o.domains = domain_condition(list, '|')?;
            continue;
        }
        let (negated, name) = match option.strip_prefix('~') {
            Some(name) => (true, name),
            None => (false, option),
        };
        let kind = match name {
            "script" => "script",
            "image" => "image",
            "stylesheet" | "css" => "style-sheet",
            "font" => "font",
            "media" => "media",
            "popup" => "popup",
            "xmlhttprequest" | "xhr" | "websocket" | "ping" | "other" => "raw",
            "third-party" | "3p" => {
                o.load = Some(if negated {
                    "first-party"
                } else {
                    "third-party"
                });
                continue;
            }
            "first-party" | "1p" => {
                o.load = Some(if negated {
                    "third-party"
                } else {
                    "first-party"
                });
                continue;
            }
            "subdocument" | "frame" => {
                o.frame |= !negated;
                continue;
            }
            "document" | "doc" if !negated => {
                o.document = true;
                continue;
            }
            "important" | "match-case" | "all" if !negated => continue,
            _ => return None, // csp, redirect, removeparam… : WebKit ne sait pas
        };
        if negated {
            o.excluded.push(kind);
        } else if !o.types.contains(&kind) {
            o.types.push(kind);
        }
    }
    if !o.excluded.is_empty() && o.types.is_empty() {
        o.types = ALL_TYPES
            .into_iter()
            .filter(|t| !o.excluded.contains(t))
            .collect();
    }
    Some(o)
}

/// Sépare `motif$options` sans confondre un `$` qui fait partie de l'adresse.
fn split_options(rule: &str) -> (&str, Option<&str>) {
    match rule.rsplit_once('$') {
        Some((pattern, options))
            if !options.is_empty()
                && options
                    .bytes()
                    .all(|b| b.is_ascii_alphanumeric() || b"_,=~|.*-".contains(&b)) =>
        {
            (pattern, Some(options))
        }
        _ => (rule, None),
    }
}

fn network_rules(rule: &str, exception: bool, out: &mut Vec<String>) -> Option<()> {
    let (pattern, raw) = split_options(rule);
    if pattern.len() > 1 && pattern.starts_with('/') && pattern.ends_with('/') {
        return None; // expression régulière libre
    }
    let o = match raw {
        Some(raw) => parse_options(raw)?,
        None => Options::default(),
    };
    let action = if exception {
        "ignore-previous-rules"
    } else {
        "block"
    };
    let load = o
        .load
        .map(|l| format!(r#","load-type":["{l}"]"#))
        .unwrap_or_default();
    let emit = |filter: &str, extra: &str, domains: &str| {
        format!(
            r#"{{"trigger":{{"url-filter":{}{extra}{load}{domains}}},"action":{{"type":"{action}"}}}}"#,
            json_string(filter)
        )
    };

    if o.document {
        // `@@||site^$document` : le bloqueur se tait sur tout ce site.
        if !exception {
            return None;
        }
        let host = pattern
            .strip_prefix("||")?
            .trim_end_matches(['^', '|', '/']);
        let domains = format!(r#","if-domain":{}"#, json_array(&[domain_value(host)?]));
        out.push(emit(".*", "", &domains));
        return Some(());
    }

    let filter = if pattern.is_empty() || pattern == "*" {
        if o.domains.is_empty() {
            return None; // bloquerait tout, partout
        }
        ".*".to_owned()
    } else {
        if pattern.trim_matches(['*', '|', '^']).len() < 3 {
            return None;
        }
        url_filter(pattern)?
    };

    if !o.types.is_empty() {
        let types = format!(r#","resource-type":{}"#, json_array(&o.types));
        out.push(emit(&filter, &types, &o.domains));
    }
    if o.frame {
        let frame = r#","resource-type":["document"],"load-context":["child-frame"]"#;
        out.push(emit(&filter, frame, &o.domains));
    }
    if o.types.is_empty() && !o.frame {
        out.push(emit(&filter, "", &o.domains));
    }
    Some(())
}

/// Un sélecteur CSS que WebKit comprend : pas d'extension propre aux bloqueurs, parenthèses fermées.
fn selector_is_plain(selector: &str) -> bool {
    const EXTENSIONS: [&str; 10] = [
        ":has(",
        ":has-text(",
        ":contains(",
        ":-abp-",
        ":xpath(",
        ":matches-",
        ":upward(",
        ":remove(",
        ":style(",
        ":min-text-length(",
    ];
    if selector.is_empty()
        || selector.starts_with(['+', '^'])
        || selector.contains(['{', '}'])
        || EXTENSIONS.iter().any(|e| selector.contains(e))
    {
        return false;
    }
    let (mut depth, mut quote, mut escaped) = (Vec::new(), None, false);
    for c in selector.chars() {
        if escaped {
            escaped = false;
        } else if c == '\\' {
            escaped = true;
        } else if let Some(q) = quote {
            if c == q {
                quote = None;
            }
        } else {
            match c {
                '"' | '\'' => quote = Some(c),
                '(' => depth.push(')'),
                '[' => depth.push(']'),
                ')' | ']' if depth.pop() != Some(c) => return false,
                _ => {}
            }
        }
    }
    depth.is_empty() && quote.is_none() && !escaped
}

// Pas `.*` : WebKit range alors la règle dans une feuille universelle qu'aucune exception n'annule.
fn hide_rule(selector: &str, domains: &str) -> String {
    format!(
        r#"{{"trigger":{{"url-filter":"^https?:"{domains}}},"action":{{"type":"css-display-none","selector":{}}}}}"#,
        json_string(selector)
    )
}

/// Ce qu'on tire d'une liste. Le masquage générique vit dans une liste WebKit à part : ses exceptions
/// (`$generichide`) n'annulent que les règles de leur liste, jamais le blocage réseau.
#[derive(Clone, Copy, PartialEq, Eq, Debug)]
pub enum Part {
    /// Blocage réseau et masquage propre à certains sites.
    Main,
    /// Blocage réseau seul : repli si WebKit refuse un sélecteur.
    Network,
    /// Masquage des emplacements publicitaires sur tous les sites.
    Generic,
}

/// Options d'exception qui éteignent le masquage générique.
const HIDE_OPTIONS: [&str; 4] = ["generichide", "ghide", "elemhide", "ehide"];

/// `@@motif$generichide,…` → la règle qui éteint le masquage générique sur ces pages.
fn unhide_rules(rule: &str, out: &mut Vec<String>) -> Option<()> {
    let (pattern, raw) = split_options(rule);
    let options: Vec<&str> = raw?.split(',').collect();
    if !options.iter().any(|o| HIDE_OPTIONS.contains(o)) {
        return None;
    }
    let mut domains = String::new();
    for option in &options {
        if let Some(list) = option.strip_prefix("domain=") {
            domains = domain_condition(list, '|')?;
        }
    }
    let filter = if pattern.is_empty() || pattern == "*" {
        if domains.is_empty() {
            return None;
        }
        ".*".to_owned()
    } else {
        url_filter(pattern)?
    };
    out.push(format!(
        r#"{{"trigger":{{"url-filter":{}{domains}}},"action":{{"type":"ignore-previous-rules"}}}}"#,
        json_string(&filter)
    ));
    Some(())
}

/// Convertit une liste au format Adblock Plus.
pub fn convert(list: &str, part: Part) -> Rules {
    let mut blocks = Vec::new();
    let mut exceptions = Vec::new();
    let mut unhidden_pages = Vec::new();
    let mut generic: Vec<&str> = Vec::new();
    let mut specific = Vec::new();
    let mut unhidden: std::collections::HashSet<&str> = std::collections::HashSet::new();

    for line in list.lines().map(str::trim) {
        if line.is_empty() || line.starts_with(['!', '[']) {
            continue;
        }
        if ["#?#", "#$#", "#%#", "#@?#", "#@$#"]
            .iter()
            .any(|m| line.contains(m))
        {
            continue;
        }
        if let Some((_, selector)) = line.split_once("#@#") {
            unhidden.insert(selector);
        } else if let Some((domains, selector)) = line.split_once("##") {
            if !selector_is_plain(selector) {
                continue;
            }
            if domains.is_empty() {
                generic.push(selector);
            } else if part == Part::Main
                && let Some(condition) = domain_condition(domains, ',')
            {
                specific.push(hide_rule(selector, &condition));
            }
        } else if let Some(rule) = line.strip_prefix("@@") {
            if unhide_rules(rule, &mut unhidden_pages).is_none() {
                let _ = network_rules(rule, true, &mut exceptions);
            }
        } else if part != Part::Generic {
            let _ = network_rules(line, false, &mut blocks);
        }
    }

    let mut writer = Writer::new();
    if part == Part::Generic {
        // Un sélecteur qu'un site réclame (`#@#`) n'est masqué nulle part : mieux vaut montrer que casser.
        generic.retain(|s| !unhidden.contains(s));
        for group in generic.chunks(SELECTORS_PER_RULE) {
            writer.push(&hide_rule(&group.join(","), ""));
        }
        if writer.count > 0 {
            for rule in &unhidden_pages {
                writer.push(rule);
            }
        }
        return writer.finish();
    }
    for rule in &blocks {
        writer.push(rule);
    }
    if !blocks.is_empty() {
        writer.push(KEEP_TOP_DOCUMENT);
    }
    for rule in specific.iter().chain(&exceptions) {
        writer.push(rule);
    }
    writer.finish()
}

/// Hôte nu d'une adresse (`https://www.a.com/x` → `a.com`).
pub(crate) fn site_of(url: &str) -> Option<String> {
    if !url.starts_with("http://") && !url.starts_with("https://") {
        return None;
    }
    let host = crate::history::host_of(url).to_ascii_lowercase();
    let ok = !host.is_empty() && !host.contains(char::is_whitespace);
    ok.then_some(host)
}

/// `allow` : sites (séparés par des espaces) où le bloqueur est désactivé, sous-domaines compris.
pub fn site_allowed(allow: &str, url: &str) -> bool {
    site_of(url).is_some_and(|host| {
        allow.split_ascii_whitespace().any(|site| {
            host == site
                || host
                    .strip_suffix(site)
                    .is_some_and(|sub| sub.ends_with('.'))
        })
    })
}

/// Bascule le site d'une adresse. Rend la nouvelle liste et « le bloqueur y est-il désactivé ? ».
pub fn toggle_site(allow: &str, url: &str) -> Option<(String, bool)> {
    let host = site_of(url)?;
    let allowed = site_allowed(allow, url);
    let mut sites: Vec<&str> = allow.split_ascii_whitespace().collect();
    if allowed {
        sites.retain(|site| !site_allowed(site, url));
    } else {
        sites.push(&host);
    }
    Some((sites.join(" "), !allowed))
}

#[cfg(test)]
mod tests {
    use super::*;

    fn one(rule: &str) -> String {
        convert(rule, Part::Main).json
    }

    #[test]
    fn domain_rule_blocks_the_domain_and_its_subdomains_only() {
        assert_eq!(
            url_filter("||ads.com^").unwrap(),
            r"^[^:]+:(//)?([^/]+\.)?ads\.com[/:]"
        );
        let json = one("||ads.com^$third-party");
        assert!(json.contains(r#""load-type":["third-party"]"#), "{json}");
        assert!(json.contains(r#""type":"block""#));
        assert!(
            json.contains(r#""load-context":["top-frame"]"#),
            "la page reste"
        );
    }

    #[test]
    fn patterns_are_escaped_and_anchored() {
        assert_eq!(url_filter("/banner*.gif|").unwrap(), r"/banner.*\.gif$");
        assert_eq!(
            url_filter("|https://x.io/a?b=").unwrap(),
            r"^https://x\.io/a\?b="
        );
        assert_eq!(url_filter("*/track/*").unwrap(), "/track/");
        assert_eq!(url_filter("/ad^").unwrap(), "/ad([^a-zA-Z0-9_.%-].*)?$");
        assert!(url_filter("/pub-é/").is_none());
    }

    #[test]
    fn resource_types_and_frames() {
        let json = one("||x.com/w$script,image");
        assert!(
            json.contains(r#""resource-type":["script","image"]"#),
            "{json}"
        );
        let json = one("||x.com/w$subdocument");
        assert!(json.contains(r#""load-context":["child-frame"]"#), "{json}");
        let json = one("||x.com/w$~script");
        assert!(
            json.contains(r#""image""#) && !json.contains(r#""script""#),
            "{json}"
        );
    }

    #[test]
    fn domain_options() {
        assert!(one("/adframe.$domain=a.com|b.com").contains(r#""if-domain":["*a.com","*b.com"]"#));
        assert!(one("/adframe.$domain=~a.com").contains(r#""unless-domain":["*a.com"]"#));
        assert_eq!(one("/adframe.$domain=a.com|~s.a.com"), "");
        assert_eq!(
            one("/adframe.$domain=google.*"),
            "",
            "jamais élargie à tous les sites"
        );
    }

    #[test]
    fn dangerous_or_unknown_rules_are_dropped() {
        for rule in [
            "*$third-party",
            "a",
            "/[0-9]+banner/",
            "||x.com^$csp=script-src 'none'",
            "||x.com^$redirect=noop.js",
            "||x.com^$document",
            "a.com##+js(nobab)",
            "a.com#?#.x:has-text(Pub)",
            "##div[class=\"a\"",
            "! commentaire",
            "[Adblock Plus 2.0]",
        ] {
            assert_eq!(one(rule), "", "{rule}");
        }
    }

    #[test]
    fn exceptions_come_after_blocks() {
        let json = one("@@||cdn.com/ads.js$script\n||cdn.com^\n@@||ok.com^$document");
        let block = json.find(r#""type":"block""#).unwrap();
        let script = json.find(r"cdn\\.com/ads\\.js").unwrap();
        assert!(block < script, "{json}");
        assert!(json.contains(r#""if-domain":["*ok.com"]"#), "{json}");
    }

    #[test]
    fn cosmetic_rules_are_split_between_the_two_lists() {
        let list = "##.ad-box\n##.sponsor\nsite.fr###pub\n##.keep\nx.com#@#.keep\n||ads.com^";
        let generic = convert(list, Part::Generic).json;
        assert!(
            generic.contains(r#""selector":".ad-box,.sponsor""#),
            "{generic}"
        );
        assert!(!generic.contains(".keep"), "réclamé par un site");
        assert!(!generic.contains("ads"), "pas de blocage réseau ici");
        let main = one(list);
        assert!(main.contains(r##""selector":"#pub""##) && main.contains(r#""*site.fr""#));
        assert!(!main.contains(".ad-box"));
        assert!(
            !convert(list, Part::Network)
                .json
                .contains("css-display-none")
        );
    }

    #[test]
    fn generichide_exceptions_only_switch_off_generic_hiding() {
        let list = "##.ad\n@@||news.fr^$generichide\n@@$elemhide,domain=a.com|b.com\n||ads.com^";
        let generic = convert(list, Part::Generic).json;
        assert!(generic.contains(r"news\\.fr[/:]"), "{generic}");
        assert!(
            generic.contains(r#""if-domain":["*a.com","*b.com"]"#),
            "{generic}"
        );
        let main = one(list);
        assert!(!main.contains("ignore-previous-rules\"}},{\"trigger\":{\"url-filter\":\"news"));
        assert!(!main.contains("news"), "{main}");
        assert_eq!(convert("@@||news.fr^$generichide", Part::Generic).json, "");
    }

    #[test]
    fn builtin_list_is_well_formed() {
        let rules = builtin();
        assert!(rules.count > 100, "{}", rules.count);
        assert!(rules.json.starts_with('[') && rules.json.ends_with(']'));
        assert!(rules.json.contains(r"doubleclick\\.net[/:]"));
    }

    #[test]
    fn large_lists_stay_under_the_webkit_limit() {
        let list: String = (0..MAX_RULES + 10)
            .map(|i| format!("||a{i}.com^\n"))
            .collect();
        assert_eq!(convert(&list, Part::Main).count, MAX_RULES);
    }

    #[test]
    fn sites_can_be_allowed_and_blocked_again() {
        let (list, off) = toggle_site("", "https://www.news.fr/x").unwrap();
        assert!(off && list == "news.fr");
        assert!(site_allowed(&list, "https://m.news.fr/"));
        assert!(!site_allowed(&list, "https://fakenews.fr/"));
        let (list, off) = toggle_site(&list, "https://m.news.fr/").unwrap();
        assert!(!off && list.is_empty());
        assert!(toggle_site("", "about:blank").is_none());
    }
}
