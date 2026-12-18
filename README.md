<p align="center"><img src="assets/logo.png" width="128" alt="Logo de Petrel : un oiseau blanc au-dessus des vagues"></p>

# Petrel

Un navigateur macOS minimal. Cœur en Rust, coque en Objective-C++, rendu par le WebKit du système :
pas de moteur embarqué, donc une application d'environ 3 Mo (Apple Silicon et Intel) et peu de mémoire.

- **Adresse entière** dans la barre, le domaine mis en avant.
- **Plusieurs fenêtres** (⌘N), rouvertes au lancement suivant.
- **Onglets** qui s'endorment quand on ne s'en sert plus (après 5 minutes par défaut), et
  **onglets épinglés**.
- **Mémoire visible** : au survol d'un onglet, dans la palette, et dans **Réglages > Mémoire** avec un
  bouton « Endormir les autres ». Rien ne mesure en continu.
- **Bloqueur de publicités et de pisteurs**, désactivable site par site.
- **Inspecteur** intégré (⌥⌘I ou clic droit), fait maison, en bas ou à droite :
  - *Éléments* : arbre modifiable, HTML, règles CSS cochables et éditables, styles calculés, boîte,
    accessibilité et contraste, annulation, capture d'un élément ;
  - *Console* : filtre, complétion, tableaux, groupes, chronos, `$0 $_ $$ $x` ;
  - *Réseau* : fetch, XHR, WebSocket, temps détaillés, cURL, rejouer, export HAR ;
  - *Sources* : fichiers mis en forme, recherche partout ;
  - *Stockage* : cookies, localStorage, IndexedDB, caches ;
  - *Analyse* : vitesse, accessibilité, sécurité, référencement ;
  - *Outils* : écran de téléphone ou tablette, autre navigateur, sombre ou clair, impression, sans
    JavaScript, grille, règle, pipette, captures PNG et PDF.
- **Réglages** (⌘,), une quarantaine d'options, appliquées tout de suite :
  - *Onglets* : au démarrage, contenu d'un nouvel onglet, page d'accueil, place et ordre des onglets,
    dernier onglet, confirmation avant de quitter, barre des favoris ;
  - *Recherche* : Google, DuckDuckGo, Brave, Bing, Qwant, Startpage, Ecosia, Kagi ou le tien ; mots-clés
    (`yt chat`, `gh petrel`, `w rust`) et les tiens ;
  - *Web* : JavaScript, fenêtres surgissantes, lecture automatique, texte minimal, identité présentée aux
    sites, couleurs des pages, HTTPS d'abord, gestes, aperçu des liens ;
  - *Vie privée* : bloqueur, liens sans traceurs, durée de l'historique, effacements en quittant ;
  - *Général* : téléchargements (dossier, demander, montrer), côté de l'inspecteur, réglages d'origine.
- **Impression** (⌘P).
- **Réglages rapides** (roue en haut à droite) : zoom, thème, disposition, bloqueur.
- **Zoom** : une taille pour toutes les pages, et celle d'un site retenue (⌘+ / ⌘−, ⌘0 pour revenir).
- **Quatre dispositions** : Classique, Latéral, Îlot, Zen. **Huit thèmes.** Arrondis, densité, animations
  et taille du texte réglables.
- **Mots de passe** remplis depuis [KeePassXC](https://keepassxc.org), à la demande (logo KeePassXC dans la barre d'adresse, ou ⇧⌘L).
- **Navigation privée** (⌘⇧N) : rien sur le disque, ni historique, ni cookies, ni icônes.
- **Favoris** sous la barre d'adresse, renommables (clic droit), **historique** consultable, **recherche dans la page**,
  **téléchargements** avec progression, **palette de commandes** (⌘K).
- **Glisser-déposer** pour réordonner les onglets et les favoris.
- **Reprise après plantage** : la session revient, sans recharger en boucle une page fautive.
- **Mises à jour** annoncées avec leur numéro de version et installées en un clic, signature vérifiée
  (rien ne s'installe sans ton accord).

## Installer

Télécharge `Petrel-vX.Y.Z.zip` dans les [publications](https://github.com/erdemm1020/petrel/releases),
décompresse, glisse `Petrel.app` dans `Applications`. Vérifie l'empreinte avec le fichier `.sha256` si tu veux.

L'application est signée « ad hoc » et non notarisée par Apple : au premier lancement, macOS la bloque.
Ouvre-la une fois, puis va dans **Réglages Système > Confidentialité et sécurité** et clique **Ouvrir quand
même** (sur macOS 13 et 14 : clic droit sur l'application puis **Ouvrir**). Ou dans un terminal :

```sh
xattr -dr com.apple.quarantine /Applications/Petrel.app
```

Apple Silicon et Intel, macOS 13 ou plus.

## Raccourcis

| | |
|---|---|
| ⌘T · ⌘⇧N · ⌘W · ⌘⇧T | nouvel onglet · onglet privé · fermer · rouvrir |
| ⌘N · ⇧⌘W | nouvelle fenêtre · fermer la fenêtre |
| ⌘L · ⌘K · ⇧⌘C | adresse · palette de commandes · copier l'adresse |
| ⌘ + clic · ⇧⌘ + clic | ouvrir le lien dans un nouvel onglet · et y aller |
| ⇧⌘H | page d'accueil |
| ⌘F · ⌘G · ⇧⌘G | rechercher dans la page · suivant · précédent |
| ⌘D · ⌘Y · ⇧⌘J | favori · historique · téléchargements |
| ⇧⌘L | remplir le mot de passe |
| ⌘P · ⌥⌘I | imprimer · inspecteur |
| ⌘1…9 | onglet par numéro |
| ⌘⌥1…4 · ⌘B | disposition · barre latérale |
| ⌘R · ⌘[ · ⌘] | recharger · précédent · suivant |
| ⌘+ · ⌘- · ⌘0 | zoom du site · retour au zoom habituel |
| ⌘, | réglages |

## Mots de passe avec KeePassXC

Petrel ne stocke aucun mot de passe : il les demande à ton KeePassXC, sur ton Mac.

1. Dans KeePassXC : Réglages > Intégration aux navigateurs > **Activer l'intégration**.
2. Ouvre et déverrouille ta base.
3. Sur une page de connexion, clique le logo KeePassXC à droite de la barre d'adresse (ou ⇧⌘L). La première fois, KeePassXC
   demande d'autoriser la connexion : donne-lui un nom, par exemple `Petrel`.

Pour enregistrer un nouveau compte : saisis-le dans la page, puis Édition > Enregistrer dans KeePassXC
**avant** de valider le formulaire.

Rien n'est rempli sans ton clic, seuls les champs visibles de la page principale le sont, et une page en
`http` demande confirmation. Les cadres intégrés d'un autre site ne sont pas remplis. Le code à usage
unique (TOTP) et les clés d'accès ne sont pas pris en charge.

## Données et vie privée

Tout est dans `~/Library/Application Support/Petrel` : réglages, session, historique, favoris, liste des
téléchargements, icônes des sites. Rien n'est envoyé ailleurs. Avec KeePassXC, `keepass.tsv` garde la clé
publique qui identifie Petrel auprès de ta base : aucun mot de passe.

De son propre chef, Petrel ne fait que deux sortes de requêtes, et chacune se désactive :

- **Vérification des mises à jour** : la dernière publication, demandée à l'API de GitHub au plus une fois
  par jour, avec seulement `Petrel/<version>`. Réglages > Général.
- **Listes du bloqueur** : en mode « Complet » (par défaut), EasyList, EasyPrivacy et la liste française,
  téléchargées depuis `easylist.to` et `easylist-downloads.adblockplus.org`, rafraîchies après 4 jours.
  En mode « Léger », seule la liste embarquée sert et rien n'est téléchargé. Réglages > Protection.

(Les icônes des sites que tu visites sont aussi téléchargées, depuis ces sites.)

## Compiler

Il faut Rust (édition 2024) et les outils de ligne de commande Xcode.

```sh
rustup target add aarch64-apple-darwin x86_64-apple-darwin   # une fois
cargo test                              # tests du cœur Rust
cargo clippy --all-targets -- -D warnings
./scripts/mac-app.sh                    # construit target/Petrel.app (universelle)
```

Un build de débogage accepte `PETREL_SCRIPT` pour piloter l'application (voir `docs/conception.md`).

## Publier une version

1. Changer `version` dans `Cargo.toml`, valider.
2. `git tag vX.Y.Z && git push origin vX.Y.Z`.

Le workflow *Release* construit l'application, publie `Petrel-vX.Y.Z.zip` et son empreinte, et refuse une
étiquette qui ne correspond pas au `Cargo.toml`. Les installations existantes verront la nouvelle version
au prochain contrôle.

### Installation en un clic

Le workflow signe l'archive (`.zip.sig`) avec la clé privée du secret `PETREL_SIGNING_KEY`, et l'application
refuse toute archive que la clé publique `src/update-key.pub.pem` ne reconnaît pas. La clé privée n'entre
jamais dans le dépôt. Si elle est perdue, il faut en embarquer une nouvelle, et les installations existantes
se mettent à jour à la main une fois. Les versions antérieures à la 0.3.0 aussi.

## Conception

[`docs/conception.md`](docs/conception.md) : architecture, décisions, limites.

## Licence

MIT, voir [`LICENSE`](LICENSE).
