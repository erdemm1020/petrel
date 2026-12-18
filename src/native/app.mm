// Petrel : application (menus, cycle de vie) et point d'entrée appelé par Rust.

#import "browser.h"
#import "windows.h"
#import "layouts.h"

namespace {

NSMenuItem *AddItem(NSMenu *menu, NSString *title, SEL action, NSString *key, id target = nil,
                    NSEventModifierFlags modifiers = NSEventModifierFlagCommand) {
  NSMenuItem *item = [menu addItemWithTitle:title action:action keyEquivalent:key];
  item.keyEquivalentModifierMask = key.length ? modifiers : 0;
  item.target = target;
  return item;
}

NSMenu *AddMenu(NSMenu *bar, NSString *title) {
  NSMenuItem *holder = [bar addItemWithTitle:title action:nil keyEquivalent:@""];
  NSMenu *menu = [[NSMenu alloc] initWithTitle:title];
  holder.submenu = menu;
  return menu;
}

constexpr NSEventModifierFlags kCmd = NSEventModifierFlagCommand;
constexpr NSEventModifierFlags kCmdShift = NSEventModifierFlagCommand | NSEventModifierFlagShift;
constexpr NSEventModifierFlags kCmdOpt = NSEventModifierFlagCommand | NSEventModifierFlagOption;
constexpr NSEventModifierFlags kCtrl = NSEventModifierFlagControl;
constexpr NSEventModifierFlags kCtrlShift = NSEventModifierFlagControl | NSEventModifierFlagShift;

}  // namespace

@interface PApp : NSObject <NSApplicationDelegate>
@end

@implementation PApp {
  PMenuTarget *_menus;  // les éléments de menu ne retiennent pas leur cible
  NSMutableArray<NSURL *> *_pending;
}

- (instancetype)init {
  if ((self = [super init])) {
    _menus = [[PMenuTarget alloc] init];
    _pending = [NSMutableArray array];
  }
  return self;
}

- (void)applicationDidFinishLaunching:(NSNotification *)note {
  [self buildMenus];
  [PWindows.shared start];
  if (_pending.count) [PWindows.shared openURLs:_pending];
  _pending = nil;
  if (!petrel::Headless()) [NSApp activateIgnoringOtherApps:YES];
#ifdef PETREL_DEBUG
  NSString *script = NSProcessInfo.processInfo.environment[@"PETREL_SCRIPT"];
  if (script.length) [PWindows.shared.current runDebugScript:script];
#endif
}

- (void)application:(NSApplication *)app openURLs:(NSArray<NSURL *> *)urls {
  if (_pending) {
    [_pending addObjectsFromArray:urls];
  } else {
    [PWindows.shared openURLs:urls];
  }
}

- (NSApplicationTerminateReply)applicationShouldTerminate:(NSApplication *)app {
  return [PWindows.shared shouldQuit];
}

- (void)applicationWillTerminate:(NSNotification *)note {
  [PWindows.shared quit];
  petrel_history_flush();
  petrel_launch_end();  // fermeture normale : le prochain lancement ne verra pas de plantage
}

// Une fenêtre réduite dans le Dock n'est pas « visible » : on ne quitte que si la dernière a été fermée.
- (BOOL)applicationShouldTerminateAfterLastWindowClosed:(NSApplication *)app {
  return PWindows.shared.lastWindowClosed;
}

- (BOOL)applicationSupportsSecureRestorableState:(NSApplication *)app {
  return YES;
}

- (void)buildMenus {
  id b = _menus;
  NSMenu *bar = [[NSMenu alloc] init];

  NSMenu *app = AddMenu(bar, @"Petrel");
  AddItem(app, @"À propos de Petrel", @selector(orderFrontStandardAboutPanel:), @"", NSApp);
  AddItem(app, @"Rechercher des mises à jour…", @selector(checkForUpdates:), @"", b);
  [app addItem:NSMenuItem.separatorItem];
  AddItem(app, @"Réglages…", @selector(showSettings:), @",", b);
  [app addItem:NSMenuItem.separatorItem];
  AddItem(app, @"Masquer Petrel", @selector(hide:), @"h");
  AddItem(app, @"Masquer les autres", @selector(hideOtherApplications:), @"h", nil, kCmdOpt);
  AddItem(app, @"Tout afficher", @selector(unhideAllApplications:), @"");
  [app addItem:NSMenuItem.separatorItem];
  AddItem(app, @"Quitter Petrel", @selector(terminate:), @"q");

  NSMenu *file = AddMenu(bar, @"Fichier");
  AddItem(file, @"Nouvelle fenêtre", @selector(newWindow:), @"n", b);
  AddItem(file, @"Nouvel onglet", @selector(newTab:), @"t", b);
  AddItem(file, @"Nouvel onglet privé", @selector(newPrivateTab:), @"n", b, kCmdShift);
  AddItem(file, @"Fermer l’onglet", @selector(closeCurrentTab:), @"w", b);
  AddItem(file, @"Rouvrir l’onglet fermé", @selector(reopenClosedTab:), @"t", b, kCmdShift);
  AddItem(file, @"Fermer la fenêtre", @selector(closeWindow:), @"w", b, kCmdShift);
  [file addItem:NSMenuItem.separatorItem];
  AddItem(file, @"Ouvrir l’adresse", @selector(focusAddress:), @"l", b);
  AddItem(file, @"Palette de commandes", @selector(showPalette:), @"k", b);
  [file addItem:NSMenuItem.separatorItem];
  AddItem(file, @"Imprimer…", @selector(printPage:), @"p", b);

  NSMenu *edit = AddMenu(bar, @"Édition");
  AddItem(edit, @"Annuler", NSSelectorFromString(@"undo:"), @"z");
  AddItem(edit, @"Rétablir", NSSelectorFromString(@"redo:"), @"z", nil, kCmdShift);
  [edit addItem:NSMenuItem.separatorItem];
  AddItem(edit, @"Couper", @selector(cut:), @"x");
  AddItem(edit, @"Copier", @selector(copy:), @"c");
  AddItem(edit, @"Coller", @selector(paste:), @"v");
  AddItem(edit, @"Tout sélectionner", @selector(selectAll:), @"a");
  AddItem(edit, @"Copier l’adresse de la page", @selector(copyAddress:), @"c", b, kCmdShift);
  [edit addItem:NSMenuItem.separatorItem];
  AddItem(edit, @"Remplir avec KeePassXC", @selector(fillPassword:), @"l", b, kCmdShift);
  AddItem(edit, @"Enregistrer dans KeePassXC", @selector(savePassword:), @"", b);
  [edit addItem:NSMenuItem.separatorItem];
  AddItem(edit, @"Rechercher dans la page", @selector(findInPage:), @"f", b);
  AddItem(edit, @"Résultat suivant", @selector(findNext:), @"g", b);
  AddItem(edit, @"Résultat précédent", @selector(findPrevious:), @"g", b, kCmdShift);

  NSMenu *nav = AddMenu(bar, @"Navigation");
  AddItem(nav, @"Précédent", @selector(goBack:), @"[", b);
  AddItem(nav, @"Suivant", @selector(goForward:), @"]", b);
  AddItem(nav, @"Recharger la page", @selector(reloadPage:), @"r", b);
  AddItem(nav, @"Page d’accueil", @selector(goHome:), @"h", b, kCmdShift);
  AddItem(nav, @"Historique", @selector(showHistory:), @"y", b);
  AddItem(nav, @"Téléchargements", @selector(toggleDownloads:), @"j", b, kCmdShift);
  AddItem(nav, @"Ajouter ou retirer des favoris", @selector(toggleFavorite:), @"d", b);
  AddItem(nav, @"Bloquer les pubs sur ce site", @selector(toggleBlockerHere:), @"", b);
  [nav addItem:NSMenuItem.separatorItem];
  AddItem(nav, @"Effacer l’historique…", @selector(clearHistory:), @"", b);

  NSMenu *tabs = AddMenu(bar, @"Onglets");
  AddItem(tabs, @"Onglet suivant", @selector(nextTab:), @"]", b, kCmdShift);
  AddItem(tabs, @"Onglet précédent", @selector(previousTab:), @"[", b, kCmdShift);
  AddItem(tabs, @"Onglet suivant", @selector(nextTab:), @"\t", b, kCtrl).alternate = NO;
  AddItem(tabs, @"Onglet précédent", @selector(previousTab:), @"\t", b, kCtrlShift);
  [tabs addItem:NSMenuItem.separatorItem];
  AddItem(tabs, @"Épingler l’onglet", @selector(togglePinCurrent:), @"", b);
  AddItem(tabs, @"Endormir les autres onglets", @selector(sleepOtherTabs:), @"", b);
  [tabs addItem:NSMenuItem.separatorItem];
  for (NSInteger i = 1; i <= 9; i++) {
    NSString *title = i == 9 ? @"Dernier onglet" : [NSString stringWithFormat:@"Onglet %ld", (long)i];
    AddItem(tabs, title, @selector(selectTabByNumber:), [NSString stringWithFormat:@"%ld", (long)i], b).tag = i;
  }

  NSMenu *view = AddMenu(bar, @"Présentation");
  NSMenu *layouts = [[NSMenu alloc] initWithTitle:@"Disposition"];
  NSInteger number = 1;
  for (NSDictionary<NSString *, NSString *> *layout in PLayout.catalog) {
    NSMenuItem *item = AddItem(layouts, layout[@"name"], @selector(chooseLayout:),
                               [NSString stringWithFormat:@"%ld", (long)number++], b, kCmdOpt);
    item.representedObject = layout[@"id"];
  }
  [view addItemWithTitle:@"Disposition" action:nil keyEquivalent:@""].submenu = layouts;
  NSMenu *themes = [[NSMenu alloc] initWithTitle:@"Thème"];
  for (PTheme *theme in PTheme.all) {
    AddItem(themes, theme.name, @selector(chooseTheme:), @"", b).representedObject = theme.identifier;
  }
  [view addItemWithTitle:@"Thème" action:nil keyEquivalent:@""].submenu = themes;
  [view addItem:NSMenuItem.separatorItem];
  AddItem(view, @"Barre latérale", @selector(toggleSidebar:), @"b", b);
  AddItem(view, @"Inspecteur", @selector(toggleInspector:), @"i", b, kCmdOpt);
  [view addItem:NSMenuItem.separatorItem];
  AddItem(view, @"Agrandir", @selector(zoomIn:), @"+", b);
  AddItem(view, @"Réduire", @selector(zoomOut:), @"-", b);
  AddItem(view, @"Taille réelle", @selector(zoomReset:), @"0", b);
  [view addItem:NSMenuItem.separatorItem];
  AddItem(view, @"Plein écran", @selector(toggleFullScreen:), @"f", nil, kCmd | kCtrl);

  NSMenu *window = AddMenu(bar, @"Fenêtre");
  AddItem(window, @"Placer dans le Dock", @selector(performMiniaturize:), @"m");
  AddItem(window, @"Zoom", @selector(performZoom:), @"");

  NSMenu *help = AddMenu(bar, @"Aide");
  AddItem(help, @"Revoir le tutoriel", @selector(showTutorial:), @"", b);
  AddItem(help, @"Définir Petrel comme navigateur par défaut", @selector(makeDefaultBrowser:), @"", b);

  NSApp.mainMenu = bar;
  NSApp.windowsMenu = window;
  NSApp.helpMenu = help;
}

@end

extern "C" int petrel_run(void) {
  @autoreleasepool {
    NSApplication *app = [NSApplication sharedApplication];
    NSWindow.allowsAutomaticWindowTabbing = NO;  // Petrel a déjà ses onglets
    app.activationPolicy =
        petrel::Headless() ? NSApplicationActivationPolicyProhibited : NSApplicationActivationPolicyRegular;
    PApp *delegate = [[PApp alloc] init];
    app.delegate = delegate;  // l'application ne retient pas son délégué
    [app run];
  }
  return 0;
}
