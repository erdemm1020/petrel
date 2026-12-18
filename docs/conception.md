# Petrel : conception

## But
Navigateur macOS le plus léger possible, cœur Rust, coque Objective-C++. Rendu par le WebKit du
système. Moteur de recherche au choix (Google d'origine). Interface épurée, animée, thémable.

## Non-buts
Moteur de rendu maison, extensions, synchronisation, mises à jour installées sans demander.

## Approches considérées
- **WKWebView (retenue)** : WebKit du système, aucun moteur embarqué.
- Chromium/CEF : 200+ Mo. Écarté. Moteur maison (Servo, Blitz) : trop de sites cassés. Écarté.
- Chrome en HTML dans une WebView : un processus web de plus pour la barre. Écarté : tout le
  châssis est dessiné en AppKit + Core Animation.

## Architecture
Rust (`src/`) :
- `omnibox.rs` : saisie → URL (domaine, local, recherche), forme courte des adresses.
- `store.rs` : réglages et session, fichier `clé=valeur`, écriture atomique.
  Dossier : `PETREL_DATA_DIR` ou `~/Library/Application Support/Petrel`.
- `start_page.rs` : page « Nouvel onglet » (HTML/CSS pur, sans script).
- `history.rs` : pages visitées (`history.tsv`), classées par fréquence et récence (5000 max).
  Écrit à la fermeture et toutes les minutes s'il y a du nouveau ; un retrait va tout de suite sur disque.
- `history_page.rs` : page « Historique » (HTML pur, sans script), groupée par jour.
- `bookmarks.rs` : favoris (`bookmarks.tsv`, 40 au plus, pages http(s) seulement).
- `downloads.rs` : téléchargements terminés (`downloads.tsv`, 200 au plus). Ne touche jamais aux fichiers.
- `keepass.rs` : client du protocole navigateur de KeePassXC (prise Unix, boîtes NaCl), `json.rs` son JSON.
- `zoom.rs` : taille par défaut et taille retenue par site (`zoom.default`, `zoom.sites`).
- `update.rs` : compare la version installée à la dernière publication GitHub, reconstruit l'adresse de
  l'archive.
- `blocker.rs` : liste embarquée et conversion des listes au format Adblock en règles WebKit.
- `inspector.rs` + `inspector/` : interface de l'inspecteur et scripts placés dans la page (voir « Inspecteur »).
- `links.rs` : retire les traceurs de clics d'une adresse.
- `recovery.rs` : détecte un arrêt brutal (drapeau `running`, compteur `crashes`).
- `style.rs` : réglages d'apparence (arrondis, densité, animations, texte). Chaque réglage est une liste
  de choix avec un coefficient ; la coque multiplie ses valeurs de base (`R()` rayons, `S()` tailles,
  `T()` polices, `Dur()` durées). Clés `ui.corners|density|motion|text` ; valeur inconnue = défaut.
- `ffi.rs` : frontière C. Toute chaîne rendue appartient à Rust.

Objective-C++ (`src/native/`) :
- `tab` : un onglet ; sans vue web quand il dort (déchargé après N minutes, 5 par défaut).
- `memory` : la mémoire d’un onglet (celle de son processus de page), lue à la demande.
- `windows` : ce qui n'existe qu'une fois (réglages WebKit, bloqueur, téléchargements, session, cible des menus).
- `browser` : une fenêtre : onglets, navigation, thème, disposition, mises à jour.
- `layouts` : Classique, Latéral (repliable), Îlot (pilule qui se cache), Zen (palette ⌘K).
- `favorites`, `find` (⌘F), `downloads` (modèle + panneau ⇧⌘J), `update` (requête réseau).
- `keepass` (clé de la barre, scripts de remplissage), `quick` (réglages rapides sous la roue), `blocker` (listes et `WKContentRuleList`), `inspector` (panneau), `installer` (mise à jour), `webview`.
- `settings` : la liste des réglages simples (une ligne par option) ; `websettings` : ceux qui touchent les
  pages (identité, couleurs, JavaScript, HTTPS, gestes).
- `favicon` : icône de chaque site (`<link rel=icon>` ou `/favicon.ico`), réduite à 16 pt, gardée dans
  `icons/` (400 fichiers au plus). Téléchargée par une session éphémère, jamais pour un onglet privé.
- `suggest` : liste sous la barre d'adresse (s'ouvre vers le haut pour la pilule de l'Îlot).
- `widgets`, `palette`, `overlay` (tutoriel + réglages), `theme` (8 thèmes), `app` (menus).

## Décisions
- User-Agent : jeton `Version/<Safari réel> Safari/605.1.15`, sinon Google sert son HTML de base.
- Saisie avec espace, schéma inconnu (`javascript:`, `data:`) ou `nom@domaine` → recherche.
- Les pages internes passent par `petrel://` (accueil : `go` ; historique : `history/…`). La coque
  intercepte et n'accepte l'historique que du document local (origine `about:blank`, onglet marqué
  « historique ») : une page web ne peut ni effacer ni retirer des entrées.
- `window.open` et `_blank` rendent la vue demandée par WebKit : les connexions par popup marchent.
- Schémas externes (`mailto:`…) ouverts seulement sur clic de l'utilisateur.
- Changer un réglage d'apparence reconstruit le châssis en fondu ; les rayons des éléments de taille fixe
  sont plafonnés à leur demi-hauteur (CALayer ne le fait pas : sinon les boutons prennent une forme de feuille).
- Mouvement : durée nulle si « Réduire les animations » est actif.
- Les builds de débogage lisent `PETREL_SCRIPT` (`2=layout:zen;4=palette:rust`) pour piloter l'app, et
  `PETREL_UPDATE_URL`, `PETREL_UPDATE_BASE` et `PETREL_UPDATE_KEY` pour tester la mise à jour contre un
  serveur local. `PETREL_HEADLESS=1` : aucune fenêtre, pas d'icône dans le Dock (tests).

## Fenêtres
- Une fenêtre = un `PBrowser`. Onglets, panneaux et inspecteur sont à elle ; thème, disposition, style, zoom,
  favoris, bloqueur, téléchargements et navigation privée sont communs.
- Session : les onglets de chaque fenêtre, séparées par une ligne vide (`session.active` : un numéro par
  fenêtre, `session.window` : celle devant). Une session d'avant n'a pas de ligne vide : une seule fenêtre.
- En quittant, AppKit ferme les fenêtres une à une : la session est écrite avant, puis figée.
- Fermer une fenêtre parmi d'autres l'oublie ; ⇧⌘T rouvre ses onglets dans la fenêtre restante.
- Une fenêtre fermée doit quitter la mémoire : rien de ce qu'elle possède (bloc, relais WebKit) ne la retient.

## Mémoire
- Presque tout est dans les processus de page de WebKit, pas dans Petrel. Endormir un onglet est le seul
  moyen de la rendre.
- Aucune mesure en continu : lue au survol d’un onglet, à l’ouverture de la palette et de Réglages > Mémoire.
- Le processus d’une page vient d’une propriété privée de WebKit ; si elle disparaît, les tailles ne
  s’affichent plus, le reste marche.
- Restent éveillés : l’onglet regardé de chaque fenêtre, et ceux qui chargent, jouent ou filment.

## Bloqueur
- Trois modes (`blocker.mode`) : `full` (défaut, listes téléchargées + embarquée), `light` (embarquée),
  `off`. Exceptions par site dans `blocker.allow`.
- Règles compilées par `WKContentRuleListStore` (`rules/`) : c'est WebKit qui filtre, sans script.
- Les masquages génériques vont dans une liste à part : `ignore-previous-rules` n'agit que dans sa liste.
  Ils visent `^https?:` car WebKit n'applique pas les exceptions à une règle au filtre universel.

## Inspecteur
- Panneau sous la page ou à droite : une seconde WebView à magasin éphémère, avec notre HTML (CSP sans
  réseau). Rien n'existe tant qu'il est fermé.
- `inspector.rs` assemble l'interface (`ui/`, un fichier par onglet) et l'agent (`agent/`) en deux textes.
- L'agent qui lit et modifie le document tourne dans un `WKContentWorld` isolé. La recopie de la console
  (`hook.js`) tourne dans le monde de la page, seulement quand l'inspecteur est ouvert ; la page peut donc y
  écrire ce qu'elle veut, et tout est affiché comme du texte.
- L'agent n'écrit dans la page que ce qui est demandé, et garde de quoi défaire chaque changement du document.
  `$0` passe par un attribut posé le temps d'une évaluation, les deux mondes partageant le document.
- Ce que la page ne sait pas faire est natif (`inspector_data.mm`) : cookies `HttpOnly`, données du site,
  captures, pipette, fichiers dans Téléchargements, certificat, lecture d'un source d'un autre site (session
  éphémère, sans cookies).
- Écran simulé, identité, couleurs, média et blocage du JavaScript sont remis à zéro à la fermeture.
- Limites : pas de débogueur (WebKit ne l'ouvre pas aux applications) ; statut et contenu seulement pour
  `fetch` et XHR faits après l'ouverture ; les requêtes bloquées n'apparaissent pas ; les règles d'une
  feuille de style d'un autre site sont illisibles.

## Réglages
- Un réglage simple est une ligne de `settings.mm` (clé, titre, choix ou texte ou bouton) : la page se
  construit seule, et « Réglages d'origine » le connaît.
- Un réglage vide vaut « jamais choisi » : la première valeur de la liste est celle d'origine.
- Un changement s'applique aux fenêtres ouvertes (`settingChanged:`), sauf la lecture automatique, que
  WebKit fixe à la création de la vue.
- La recherche (moteur, mots-clés) et le nettoyage des liens sont en Rust, donc testés sans fenêtre.
- Effacer les cookies en quittant retarde la sortie tant que WebKit n'a pas fini, trois secondes au plus.

## Navigation
- **Onglet privé (⌘⇧N)** : `WKWebsiteDataStore.nonPersistentDataStore` partagé par les onglets privés,
  libéré avec le dernier. Hors session, historique, icônes, favoris, téléchargements enregistrés.
- **⌘ + clic sur un lien** : la navigation est annulée et rejouée dans un onglet en fin de barre, chargé
  tout de suite et privé si la page l'est. Avec ⇧, on y va. Un clic fabriqué par la page ne porte pas ⌘.
- **Barre d'adresse** : l'adresse entière (schéma, chemin, paramètres), le domaine seul en couleur pleine.
  Un `nom:motdepasse@` n'est jamais affiché. Les onglets et les favoris gardent la forme courte.
- **Trop petit pour un panneau** : la carte des réglages et le panneau rapide ne sont pas coupés, on les
  fait défiler à la molette (sans `NSScrollView` : sous macOS 26 elle voile le haut de la fenêtre).
- **Voile des réglages** : un clic à côté de la carte les ferme ; seule la bande du haut déplace la fenêtre.
- **Aucune taille minimale** : les gestionnaires de fenêtres (yabai) la réduisent librement. La palette se
  resserre, l'inspecteur laisse 40 % à la page.
- **Attraper la fenêtre** : elle est déclarée fixe (`movable = NO`), sinon macOS la déplace aussi quand on
  tire le titre ou l'icône d'un onglet, qui ne sont pas la vue de l'onglet. La coque lance elle-même le
  déplacement (`performWindowDragWithEvent:`) sur les seules parties vides.
- **Double-clic sur le haut de la fenêtre** (partie vide) : agrandit ou réduit selon le réglage de macOS,
  comme ailleurs. La barre de titre est recouverte par nos vues, donc la coque s'en charge elle-même.
- **Zoom** : appliqué à chaque page quand elle s'affiche (`pageZoom`). ⌘+ / ⌘− retiennent le site (jamais
  depuis un onglet privé) ; une pastille dans la barre le signale et ramène au défaut d'un clic.
- La barre d'adresse lit la saisie dans l'éditeur à l'appui sur Entrée : laisser le champ terminer sa saisie
  y remettait l'ancienne adresse avant la lecture.
- **Favoris** : ⌘D, étoile dans la barre d'adresse, menu, palette. Pastilles sous la barre (Classique),
  tuiles dans le panneau (Latéral). Clic ouvre ; ⌘-clic ou clic molette : nouvel onglet ; clic droit : retirer.
- **⌘F** : `WKWebView find`, barre flottante ; Entrée / ⇧Entrée, ⌘G / ⇧⌘G, Échap.
- **Glisser pour réordonner** : onglets (les quatre dispositions) et favoris. Le pointeur décide de la place,
  pas le centre de l'élément tenu (il peut être bloqué contre un bord). Un clic simple ne déplace rien.
- **Historique (⌘Y)** : page dans un onglet, recherche, retrait d'une page ou de tout un site, « Tout effacer ».
- **Téléchargements (⇧⌘J)** : panneau avec progression, annulation (le morceau reçu est supprimé), « Afficher
  dans le Finder », liste conservée entre les lancements. Un onglet ouvert pour un fichier revient à l'accueil
  (sinon la session restaurée le re-téléchargerait).
- **Reprise après plantage** : drapeau `running` posé au lancement, retiré à la fermeture normale. Présent au
  lancement suivant : session restaurée et message. Deux arrêts brutaux de suite : les onglets restent endormis,
  un onglet vide prend la main, aucune page ne se recharge d'elle-même. Si le processus d'une page s'arrête,
  elle est rechargée une fois (pas en boucle).

## Mises à jour
- Numéro de version : `Cargo.toml` (repris par l'`Info.plist`, `petrel_version()` et la page Réglages > Général).
- Au lancement, au plus une fois par 24 h (réglage `update.auto`, actif par défaut), la coque demande
  `releases/latest` à l'API GitHub (nom d'application et version seulement, session éphémère). `update.rs`
  compare numériquement (`0.10.0 > 0.9.9`, une préversion précède la version finale).
- Les adresses (page et archive) sont reconstruites depuis l'étiquette, jamais lues dans la réponse.
- Installation, sur demande seulement : archive et signature téléchargées, signature ECDSA P-256 vérifiée
  avec la clé embarquée, identifiant et version du paquet contrôlés (une ancienne archive ne passe pas pour
  une nouvelle), `codesign --verify`, puis remplacement d'un bloc et relance. Sans clé, sans paquet `.app` ou
  dans un dossier non modifiable (application lancée depuis les Téléchargements) : la page de publication.
- Menu Petrel > « Rechercher des mises à jour… » (devient « Mise à jour disponible : X… »).
- Publier : changer `version` dans `Cargo.toml`, puis étiqueter `vX.Y.Z` (le workflow de publication refuse
  une étiquette qui ne correspond pas au `Cargo.toml`).

## Mots de passe
- **Pas d'extensions** : un moteur d'extensions pour une seule fonction coûterait de la mémoire en
  permanence. Petrel parle directement à KeePassXC, qui garde les mots de passe.
- Une connexion par action, fermée ensuite ; aucun script dans les pages tant qu'on n'a rien demandé.
- Les scripts tournent dans un monde isolé, sur le document principal, et revérifient l'origine au moment
  de remplir : une page qui change pendant que KeePassXC attend ne reçoit rien.
- Le chiffrement vient de `crypto_box` (seule dépendance d'exécution), vérifié octet pour octet contre le
  vecteur de test de libsodium.

## Limites connues
- `main.rs` est vu comme un domaine (pas de liste de suffixes publics). `café.fr` part en recherche.
- Hors navigation privée, tout ce qui se charge entre dans l'historique (recherches Google comprises).
- Pas d'extensions. Mots de passe : KeePassXC seulement. Un seul thème et une seule disposition à la fois.
- Application signée « ad hoc », non notarisée.
- Seule la première fenêtre retrouve sa taille et sa place au lancement ; les autres se posent à côté.
- Un onglet ne passe pas d'une fenêtre à l'autre.
- Gestes de souris testés par événements injectés dans les vues, pas par une vraie main.

## Suite proposée
1. Plusieurs moteurs de recherche.
2. Mode lecture.
