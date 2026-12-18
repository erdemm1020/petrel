//! La mémoire telle qu'on l'affiche, avec les unités du Moniteur d'activité.

/// « 52 Mo », « 1,2 Go » ; vide quand on ne sait pas (`0`).
pub fn label(bytes: u64) -> String {
    const MO: u64 = 1024 * 1024;
    let mo = bytes.div_ceil(MO);
    match mo {
        0 => String::new(),
        1..1000 => format!("{mo} Mo"),
        _ => format!("{:.1} Go", mo as f64 / 1024.0).replace('.', ","),
    }
}

#[cfg(test)]
mod tests {
    use super::label;

    const MO: u64 = 1024 * 1024;

    #[test]
    fn labels_follow_the_size() {
        assert_eq!(label(0), "");
        assert_eq!(label(1), "1 Mo", "un processus qui existe ne pèse pas rien");
        assert_eq!(label(52 * MO), "52 Mo");
        assert_eq!(label(999 * MO), "999 Mo");
        assert_eq!(label(1000 * MO), "1,0 Go");
        assert_eq!(label(1536 * MO), "1,5 Go");
    }
}
