#import "settings.h"

#import "petrel.h"

@interface PSetting ()
@property(nonatomic, copy) NSString *key, *title, *hint, *button;
@property(nonatomic) NSArray<NSString *> *labels, *values;
@end

@implementation PSetting
@end

namespace {

PSetting *Make(NSString *key, NSString *title, NSString *hint) {
  PSetting *setting = [[PSetting alloc] init];
  setting.key = key;
  setting.title = title;
  setting.hint = hint;
  return setting;
}
PSetting *Choice(NSString *key, NSString *title, NSString *hint, NSArray *labels, NSArray *values) {
  PSetting *setting = Make(key, title, hint);
  setting.labels = labels;
  setting.values = values;
  return setting;
}
PSetting *YesNo(NSString *key, NSString *title, NSString *hint, bool yes) {
  return Choice(key, title, hint, yes ? @[ @"Oui", @"Non" ] : @[ @"Non", @"Oui" ], yes ? @[ @"1", @"0" ] : @[ @"0", @"1" ]);
}
PSetting *Field(NSString *key, NSString *title, NSString *hint) { return Make(key, title, hint); }
PSetting *Action(NSString *key, NSString *title, NSString *hint, NSString *button) {
  PSetting *setting = Make(key, title, hint);
  setting.button = button;
  return setting;
}

}  // namespace

namespace petrel {

NSArray<PSetting *> *SettingsFor(NSString *page) {
  if ([page isEqualToString:@"tabs"]) {
    return @[
      Choice(@"startup", @"Au démarrage", @"Les onglets épinglés restent.",
             @[ @"Reprendre", @"Nouvel onglet", @"Page d’accueil" ], @[ @"restore", @"new", @"home" ]),
      Choice(@"newtab.page", @"Nouvel onglet montre", nil, @[ @"Petrel", @"Rien", @"Accueil" ],
             @[ @"start", @"blank", @"home" ]),
      Field(@"home.url", @"Page d’accueil", @"⇧⌘H y retourne."),
      Choice(@"tabs.position", @"Les nouveaux onglets arrivent", nil, @[ @"À la fin", @"Après l’actuel" ],
             @[ @"end", @"next" ]),
      Choice(@"tabs.front", @"⌘ + clic ouvre le lien", @"⇧ inverse.", @[ @"Derrière", @"Devant" ], @[ @"0", @"1" ]),
      Choice(@"tabs.lastClose", @"Fermer le dernier onglet", nil, @[ @"Ferme la fenêtre", @"Ouvre un vide" ],
             @[ @"window", @"keep" ]),
      YesNo(@"quit.confirm", @"Confirmer avant de quitter", @"S’il reste plusieurs onglets.", false),
      YesNo(@"fav.bar", @"Barre des favoris", nil, true),
    ];
  }
  if ([page isEqualToString:@"search"]) {
    return @[
      Choice(@"search.engine", @"Moteur de recherche", nil,
             @[ @"Google", @"DuckDuckGo", @"Brave", @"Bing", @"Qwant", @"Startpage", @"Ecosia", @"Kagi", @"Autre" ],
             @[ @"google", @"duckduckgo", @"brave", @"bing", @"qwant", @"startpage", @"ecosia", @"kagi", @"custom" ]),
      Field(@"search.custom", @"Autre moteur", @"Son adresse, avec %s à la place des mots cherchés."),
      YesNo(@"search.keywords", @"Mots-clés", @"« yt chat » : g ddg yt gh w maps so mdn npm crates.", true),
      Field(@"search.mywords", @"Mes mots-clés", @"mot https://site/?q=%s ; autre https://…%s"),
    ];
  }
  if ([page isEqualToString:@"web"]) {
    return @[
      YesNo(@"web.javascript", @"JavaScript", @"Sans lui, beaucoup de sites cassent.", true),
      Choice(@"web.popups", @"Fenêtres surgissantes", @"Celles qu’aucun clic n’a demandées.",
             @[ @"Bloquées", @"Autorisées" ], @[ @"0", @"1" ]),
      YesNo(@"web.autoplay", @"Lecture automatique", @"Pour les nouveaux onglets.", true),
      Choice(@"web.minFont", @"Taille de texte minimale", nil, @[ @"Aucune", @"9", @"12", @"14", @"18" ],
             @[ @"0", @"9", @"12", @"14", @"18" ]),
      Choice(@"web.agent", @"Se présenter comme", @"Pour les sites qui refusent Petrel.",
             @[ @"Petrel (Safari)", @"Chrome", @"Firefox", @"iPhone" ], @[ @"", @"chrome", @"firefox", @"iphone" ]),
      Choice(@"web.scheme", @"Couleurs des pages", nil, @[ @"Comme le thème", @"Claires", @"Sombres" ],
             @[ @"", @"light", @"dark" ]),
      YesNo(@"web.https", @"Essayer HTTPS d’abord", @"Revient à HTTP si le site ne l’a pas.", false),
      YesNo(@"web.swipe", @"Glisser à deux doigts pour revenir", nil, true),
      YesNo(@"web.pinch", @"Zoom en pinçant", nil, true),
      YesNo(@"web.preview", @"Aperçu des liens (clic appuyé)", nil, true),
    ];
  }
  if ([page isEqualToString:@"privacy"]) {
    return @[
      YesNo(@"links.clean", @"Nettoyer les liens", @"Retire utm_, fbclid, gclid… en cliquant et en copiant.", false),
      Choice(@"history.keep", @"Garder l’historique", @"Au-delà, les pages sont oubliées.",
             @[ @"Toujours", @"30 jours", @"7 jours", @"Rien" ], @[ @"", @"30", @"7", @"0" ]),
      YesNo(@"quit.history", @"Effacer l’historique en quittant", nil, false),
      YesNo(@"quit.data", @"Effacer les cookies en quittant", @"Tu seras déconnecté des sites.", false),
      Action(@"clearData", @"Cookies et stockage", @"De tous les sites.", @"Effacer…"),
      Action(@"clearCache", @"Cache", @"Les fichiers gardés pour aller plus vite.", @"Vider"),
    ];
  }
  return @[
    YesNo(@"downloads.ask", @"Demander où enregistrer", @"Pour chaque téléchargement.", false),
    Action(@"downloadsFolder", @"Dossier des téléchargements", nil, @"Choisir…"),
    YesNo(@"downloads.panel", @"Montrer le panneau au début", nil, true),
    YesNo(@"downloads.reveal", @"Montrer le fichier à la fin", @"Dans le Finder.", false),
    Choice(@"inspector.dock", @"Inspecteur", nil, @[ @"En bas", @"À droite" ], @[ @"bottom", @"right" ]),
    Action(@"reset", @"Réglages d’origine", @"Thème, disposition, favoris et historique restent.", @"Rétablir…"),
  ];
}

NSArray<NSString *> *AllSettingKeys() {
  NSMutableArray<NSString *> *keys = [NSMutableArray arrayWithObjects:@"discard.minutes", @"memory.hover",
                                                                      @"downloads.folder", nil];
  for (NSString *page in @[ @"tabs", @"search", @"web", @"privacy", @"general" ]) {
    for (PSetting *setting in SettingsFor(page)) {
      if (!setting.button) [keys addObject:setting.key];
    }
  }
  return keys;
}

}  // namespace petrel
