//! Reprise après plantage : un drapeau posé au lancement et retiré à la fermeture normale.
//! S'il est encore là au lancement suivant, le précédent s'est mal terminé.

#[derive(Clone, Copy, Debug, PartialEq, Eq)]
pub enum Launch {
    /// Le lancement précédent s'est fermé normalement.
    Normal = 0,
    /// Le précédent s'est arrêté brutalement : la session est restaurée.
    Crashed = 1,
    /// Plusieurs arrêts brutaux de suite : la session est restaurée sans recharger la page
    /// qui a peut-être causé le problème.
    Looping = 2,
}

/// Classe le lancement. Rend aussi le nombre d'arrêts brutaux de suite à conserver.
pub fn classify(was_running: bool, crashes: u32) -> (Launch, u32) {
    if !was_running {
        return (Launch::Normal, 0);
    }
    let crashes = crashes.saturating_add(1);
    (
        if crashes >= 2 {
            Launch::Looping
        } else {
            Launch::Crashed
        },
        crashes,
    )
}

#[cfg(test)]
mod tests {
    use super::*;

    #[test]
    fn a_clean_exit_resets_everything() {
        assert_eq!(classify(false, 0), (Launch::Normal, 0));
        assert_eq!(classify(false, 5), (Launch::Normal, 0));
    }

    #[test]
    fn one_crash_restores_two_in_a_row_stop_reloading() {
        assert_eq!(classify(true, 0), (Launch::Crashed, 1));
        assert_eq!(classify(true, 1), (Launch::Looping, 2));
        assert_eq!(classify(true, 7), (Launch::Looping, 8));
        assert_eq!(classify(true, u32::MAX).1, u32::MAX);
    }
}
