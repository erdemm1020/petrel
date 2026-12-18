//! L'inspecteur de Petrel : son interface (HTML local, sans ressource externe) et les deux scripts
//! qu'il place dans la page inspectée.

use crate::start_page::css_value;

/// Lit le document, surligne et modifie à la demande, dans un monde JavaScript isolé de la page.
pub const AGENT: &str = concat!(
    "globalThis.__petrelInspector ||= (() => {\nconst api = {};\n",
    include_str!("inspector/agent/dom.js"),
    include_str!("inspector/agent/style.js"),
    include_str!("inspector/agent/page.js"),
    include_str!("inspector/agent/audit.js"),
    "return api;\n})();\n",
);
/// Recopie la console et les requêtes de la page, injecté tant que l'inspecteur est ouvert.
pub const CONSOLE: &str = include_str!("inspector/hook.js");
/// Le corps de la fonction qui exécute la saisie de la console.
pub const EVAL: &str = include_str!("inspector/eval.js");
const UI: &str = include_str!("inspector/ui.html");
const STYLE: &str = include_str!("inspector/ui.css");
const SCRIPT: &str = concat!(
    "(() => {\n'use strict';\n",
    include_str!("inspector/ui/core.js"),
    include_str!("inspector/ui/elements.js"),
    include_str!("inspector/ui/console.js"),
    include_str!("inspector/ui/network.js"),
    include_str!("inspector/ui/sources.js"),
    include_str!("inspector/ui/storage.js"),
    include_str!("inspector/ui/audit.js"),
    include_str!("inspector/ui/tools.js"),
    include_str!("inspector/ui/start.js"),
    "})();\n",
);

/// L'interface aux couleurs du thème.
pub fn page(
    background: &str,
    text: &str,
    dim: &str,
    accent: &str,
    field: &str,
    dark: bool,
) -> String {
    let mut html = UI.to_owned();
    for (mark, value) in [
        ("{{STYLE}}", STYLE),
        ("{{SCHEME}}", if dark { "dark" } else { "light" }),
        ("{{BG}}", css_value(background, "#ffffff")),
        ("{{FG}}", css_value(text, "#111111")),
        ("{{DIM}}", css_value(dim, "#888888")),
        ("{{ACCENT}}", css_value(accent, "#3478f6")),
        ("{{FIELD}}", css_value(field, "#eeeeee")),
        // En dernier : le code du script n'est pas relu à la recherche de marques.
        ("{{SCRIPT}}", SCRIPT),
    ] {
        html = html.replace(mark, value);
    }
    html
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn page_takes_the_theme_and_refuses_injection() {
        let html = page("#101010", "#eee", "#777", "#f00", "#222", true);
        assert!(html.contains("--bg: #101010") && html.contains("color-scheme: dark"));
        let head = html.split("<script>").next().unwrap_or_default();
        assert!(!head.contains("{{"), "aucune marque oubliée");
        let hostile = page("</style><script>x", "#eee", "#777", "#f00", "#222", false);
        assert!(!hostile.contains("<script>x"));
    }

    #[test]
    fn interface_never_parses_page_data_as_html() {
        let html = page("", "", "", "", "", false);
        assert!(!html.contains("innerHTML") && !html.contains("insertAdjacentHTML"));
        assert!(html.contains("default-src 'none'"));
        assert!(
            html.contains("window.petrel = {"),
            "le script est dans la page"
        );
    }
}
