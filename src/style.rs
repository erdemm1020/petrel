//! Réglages d'apparence : arrondis, densité, animations, taille du texte.
//!
//! Chaque réglage est une liste de choix nommés, chacun avec un coefficient. La coque native
//! multiplie ses valeurs de base par ce coefficient ; elle n'a aucune table de son côté.

pub struct Choice {
    pub id: &'static str,
    pub label: &'static str,
    pub scale: f64,
}

pub struct Kind {
    pub id: &'static str,
    pub title: &'static str,
    pub hint: &'static str,
    pub default: &'static str,
    pub choices: &'static [Choice],
}

const fn c(id: &'static str, label: &'static str, scale: f64) -> Choice {
    Choice { id, label, scale }
}

pub const KINDS: &[Kind] = &[
    Kind {
        id: "corners",
        title: "Arrondis",
        hint: "Boutons, onglets, barre d’adresse, cartes.",
        default: "moyen",
        choices: &[
            c("carre", "Carré", 0.0),
            c("peu", "Peu", 0.5),
            c("moyen", "Moyen", 1.0),
            c("beaucoup", "Beaucoup", 1.7),
        ],
    },
    Kind {
        id: "density",
        title: "Densité",
        hint: "Hauteur des barres, des onglets et des marges.",
        default: "normale",
        choices: &[
            c("compacte", "Compacte", 0.86),
            c("normale", "Normale", 1.0),
            c("aeree", "Aérée", 1.16),
        ],
    },
    Kind {
        id: "motion",
        title: "Animations",
        hint: "Durée des transitions (le réglage du Mac prime).",
        default: "normales",
        choices: &[
            c("aucune", "Aucune", 0.0),
            c("sobres", "Sobres", 0.6),
            c("normales", "Normales", 1.0),
            c("amples", "Amples", 1.7),
        ],
    },
    Kind {
        id: "text",
        title: "Texte",
        hint: "Taille du texte des onglets et de la barre d’adresse.",
        default: "normal",
        choices: &[
            c("petit", "Petit", 0.92),
            c("normal", "Normal", 1.0),
            c("grand", "Grand", 1.12),
        ],
    },
];

pub fn kind(id: &str) -> Option<&'static Kind> {
    KINDS.iter().find(|k| k.id == id)
}

/// Clé du réglage dans le magasin.
pub fn setting_key(kind: &Kind) -> String {
    format!("ui.{}", kind.id)
}

/// Le choix retenu : la valeur enregistrée si elle existe, sinon le défaut.
pub fn current(kind: &'static Kind, stored: Option<&str>) -> &'static Choice {
    let wanted = stored.unwrap_or(kind.default);
    let by_id = |id: &str| kind.choices.iter().find(|c| c.id == id);
    by_id(wanted)
        .or_else(|| by_id(kind.default))
        .unwrap_or(&kind.choices[0])
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn every_kind_has_a_default_that_changes_nothing() {
        for kind in KINDS {
            let default = current(kind, None);
            assert_eq!(default.id, kind.default, "{}", kind.id);
            assert_eq!(default.scale, 1.0, "{}", kind.id);
        }
    }

    #[test]
    fn choices_are_ordered_and_ids_are_unique() {
        for kind in KINDS {
            let scales: Vec<f64> = kind.choices.iter().map(|c| c.scale).collect();
            assert!(scales.windows(2).all(|w| w[0] < w[1]), "{}", kind.id);
            let mut ids: Vec<_> = kind.choices.iter().map(|c| c.id).collect();
            ids.sort_unstable();
            ids.dedup();
            assert_eq!(ids.len(), kind.choices.len(), "{}", kind.id);
            assert!(kind.id.bytes().all(|b| b.is_ascii_lowercase()));
        }
    }

    #[test]
    fn unknown_stored_value_falls_back_to_the_default() {
        let corners = kind("corners").unwrap();
        assert_eq!(current(corners, Some("énorme")).id, "moyen");
        assert_eq!(current(corners, Some("")).id, "moyen");
        assert_eq!(current(corners, Some("peu")).scale, 0.5);
        assert_eq!(current(corners, Some("carre")).scale, 0.0);
    }

    #[test]
    fn unknown_kind_is_none() {
        assert!(kind("couleur").is_none());
        assert_eq!(setting_key(kind("motion").unwrap()), "ui.motion");
    }

    #[test]
    fn density_and_text_never_collapse_the_interface() {
        for id in ["density", "text"] {
            assert!(kind(id).unwrap().choices.iter().all(|c| c.scale >= 0.8));
        }
    }
}
