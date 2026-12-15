# Petrel

Un navigateur macOS minimal. Cœur en Rust, coque en Objective-C++, rendu par le WebKit du système :
pas de moteur embarqué, donc une application de moins d'un mégaoctet et peu de mémoire.

- **Onglets** qui s'endorment quand on ne s'en sert plus (déchargés après 10 minutes par défaut).
- **Quatre dispositions** : Classique, Latéral, Îlot, Zen. **Huit thèmes.** Arrondis, densité, animations
  et taille du texte réglables.
- **Navigation privée** (⌘⇧N) : rien sur le disque, ni historique, ni cookies, ni icônes.
- **Favoris** sous la barre d'adresse, **historique** consultable, **recherche dans la page**,
  **téléchargements** avec progression, **palette de commandes** (⌘K).
- **Glisser-déposer** pour réordonner les onglets et les favoris.
- **Reprise après plantage** : la session revient, sans recharger en boucle une page fautive.
- **Mises à jour** annoncées avec leur numéro de version (rien ne s'installe sans toi).

## Installer

Télécharge `Petrel-vX.Y.Z.zip` dans les [publications](https://github.com/erdemm1020/petrel/releases),
décompresse, glisse `Petrel.app` dans `Applications`. Vérifie l'empreinte avec le fichier `.sha256` si tu veux.

L'application est signée « ad hoc » et non notarisée par Apple : au premier lancement, clic droit sur
l'application puis **Ouvrir**, ou dans un terminal :

```sh
xattr -dr com.apple.quarantine /Applications/Petrel.app
```

Apple Silicon, macOS 13 ou plus.

## Raccourcis

| | |
|---|---|
| ⌘T · ⌘⇧N · ⌘W · ⌘⇧T | nouvel onglet · onglet privé · fermer · rouvrir |
| ⌘L · ⌘K | adresse · palette de commandes |
| ⌘F · ⌘G · ⇧⌘G | rechercher dans la page · suivant · précédent |
| ⌘D · ⌘Y · ⇧⌘J | favori · historique · téléchargements |
| ⌘1…9 | onglet par numéro |
| ⌘⌥1…4 · ⌘B | disposition · barre latérale |
| ⌘R · ⌘[ · ⌘] | recharger · précédent · suivant |
| ⌘+ · ⌘- · ⌘0 | zoom |
| ⌘, | réglages |

## Données et vie privée

Tout est dans `~/Library/Application Support/Petrel` : réglages, session, historique, favoris, liste des
téléchargements, icônes des sites. Rien n'est envoyé ailleurs.

Une seule requête sort de Petrel de son propre chef : la **vérification des mises à jour**. Elle demande la
dernière publication à l'API de GitHub, au plus une fois par jour, en envoyant seulement `Petrel/<version>`.
Elle se désactive dans Réglages > Général, ou à la main dans le menu Petrel > Rechercher des mises à jour…

## Compiler

Il faut Rust (édition 2024) et les outils de ligne de commande Xcode.

```sh
cargo test                              # tests du cœur Rust
cargo clippy --all-targets -- -D warnings
./scripts/mac-app.sh                    # construit target/Petrel.app
```

Un build de débogage accepte `PETREL_SCRIPT` pour piloter l'application (voir `docs/conception.md`).

## Publier une version

1. Changer `version` dans `Cargo.toml`, valider.
2. `git tag vX.Y.Z && git push origin vX.Y.Z`.

Le workflow *Release* construit l'application, publie `Petrel-vX.Y.Z.zip` et son empreinte, et refuse une
étiquette qui ne correspond pas au `Cargo.toml`. Les installations existantes verront la nouvelle version
au prochain contrôle.

## Conception

[`docs/conception.md`](docs/conception.md) : architecture, décisions, limites.

## Licence

MIT, voir [`LICENSE`](LICENSE).
