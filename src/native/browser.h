// Petrel : le navigateur (fenêtre, onglets, navigation, thème, disposition).
#pragma once

#import "petrel.h"
#import "tab.h"
#import "theme.h"
#import "widgets.h"

@class PLayout;

@interface PBrowser : NSObject <PTabDelegate, PTabListHost, WKNavigationDelegate, WKUIDelegate,
                                NSWindowDelegate,
                                NSMenuItemValidation>
@property(nonatomic, readonly) NSWindow *window;
@property(nonatomic, readonly) NSView *root;
@property(nonatomic, readonly) NSArray<PTab *> *tabs;
@property(nonatomic, readonly) PTab *selected;
@property(nonatomic, readonly) PTheme *theme;
@property(nonatomic, readonly, copy) NSString *layoutIdentifier;

// Vie de la fenêtre, menée par PWindows.
- (void)openWithSession:(NSArray<NSString *> *)lines
                 active:(NSInteger)active
                 launch:(int)launch
                  first:(BOOL)first
                 beside:(NSWindow *)beside;
- (void)presentWindow;
- (void)tearDown;
- (NSArray<NSString *> *)sessionLines:(NSUInteger *)active;
- (NSArray<NSURL *> *)reopenableURLs;
- (void)adoptClosed:(NSArray<NSURL *> *)urls;
@property(nonatomic, readonly) BOOL hasPrivateTab;
- (void)newWindow:(id)sender;    // ⌘N
- (void)closeWindow:(id)sender;  // ⇧⌘W
// Un choix commun a changé : cette fenêtre le suit.
- (void)adoptTheme:(PTheme *)theme animated:(BOOL)animated;
- (void)adoptLayout:(NSString *)identifier animated:(BOOL)animated;
- (void)rebuildChrome;
- (void)applyZoomHere;
- (void)refreshFavorites;
- (void)refreshFavoriteIcons;
- (void)blockerDidChange;
- (void)downloadsChanged;
- (void)showDownloads;
@property(nonatomic, readonly) BOOL downloadsShowing;
- (PTab *)tabForWebView:(WKWebView *)web;
- (void)openURLs:(NSArray<NSURL *> *)urls;
// Endort un onglet qu'on ne regarde pas, sauf s'il charge, joue du son ou de la vidéo, ou filme.
- (void)discardIfQuiet:(PTab *)tab done:(void (^)(BOOL slept))done;
- (void)sleepOtherTabs:(id)sender;  // tous ceux qu'on ne regarde pas, dans toutes les fenêtres
- (void)memoryChanged;  // la page « Mémoire » des réglages se relit
- (void)printRequestedBy:(WKWebView *)web;  // la page a appelé window.print()

// Onglets.
- (PTab *)openTab:(NSURL *)url private:(BOOL)priv select:(BOOL)select;
- (PTab *)openTab:(NSURL *)url select:(BOOL)select;  // nil : page d'accueil
- (void)closeTab:(PTab *)tab;
- (void)selectTab:(PTab *)tab;

// Navigation.
- (void)navigateInput:(NSString *)text;  // URL ou recherche, via le cœur Rust
- (void)focusPage;

// Apparence.
- (void)setTheme:(PTheme *)theme animated:(BOOL)animated;
- (void)setLayoutIdentifier:(NSString *)identifier animated:(BOOL)animated;
- (void)relayoutAnimated:(BOOL)animated;
- (void)toast:(NSString *)text symbol:(NSString *)symbol top:(BOOL)top action:(void (^)(void))action;

// Actions (menus, boutons, palette).
- (void)setStyle:(NSString *)kind choice:(NSString *)choice;  // kind : corners, density, motion, text
- (void)newTab:(id)sender;
- (void)newPrivateTab:(id)sender;
- (void)closeCurrentTab:(id)sender;
- (void)reopenClosedTab:(id)sender;
- (void)nextTab:(id)sender;
- (void)previousTab:(id)sender;
- (void)selectTabByNumber:(NSMenuItem *)sender;  // tag 1…9 (9 : dernier)
- (void)goBack:(id)sender;
- (void)goForward:(id)sender;
- (void)reloadOrStop:(id)sender;
- (void)reloadPage:(id)sender;
- (void)focusAddress:(id)sender;
- (void)toggleFavorite:(id)sender;  // ajoute ou retire la page courante des favoris
- (void)openFavorite:(NSString *)url newTab:(BOOL)newTab;
- (void)removeFavorite:(NSString *)url;
- (void)checkForUpdates:(id)sender;  // vérifie, ou ouvre la page de la mise à jour déjà connue
- (void)toggleDownloads:(id)sender;  // ⌘⇧J : panneau des téléchargements
- (void)showHistory:(id)sender;  // ⌘Y : page « Historique » dans un onglet
- (void)findInPage:(id)sender;  // ⌘F
- (void)findNext:(id)sender;
- (void)findPrevious:(id)sender;
- (void)showPalette:(id)sender;
- (void)showSettings:(id)sender;
- (void)showTutorial:(id)sender;
- (void)chooseLayout:(NSMenuItem *)sender;  // representedObject : identifiant
- (void)chooseTheme:(NSMenuItem *)sender;
- (void)toggleSidebar:(id)sender;
- (void)zoomIn:(id)sender;
- (void)zoomOut:(id)sender;
- (void)zoomReset:(id)sender;
- (void)stepDefaultZoom:(int)direction;  // zoom de toutes les pages
@property(nonatomic, readonly) NSInteger zoomBadge;  // zoom de la page s'il n'est pas celui par défaut, sinon 0
- (void)toggleQuickSettings:(id)sender;  // la roue en haut à droite
- (void)fillPassword:(id)sender;  // ⇧⌘L : depuis KeePassXC
- (void)savePassword:(id)sender;  // la saisie de la page, vers KeePassXC
- (void)renameFavorite:(NSString *)url title:(NSString *)title;
- (void)makeDefaultBrowser:(id)sender;
- (void)clearHistory:(id)sender;
- (void)printPage:(id)sender;          // ⌘P
- (void)copyAddress:(id)sender;        // ⇧⌘C
- (void)toggleInspector:(id)sender;  // ⌘⌥I
- (void)togglePinCurrent:(id)sender;
- (void)settingChanged:(NSString *)key;    // "" : tous (retour aux réglages d'origine)
- (void)goHome:(id)sender;                 // ⇧⌘H
- (void)toggleBlockerHere:(id)sender;  // active ou désactive le bloqueur sur le site affiché
@property(nonatomic, readonly, copy) NSString *blockerStatus;
@property(nonatomic, readonly, copy) NSString *blockerMode;
- (void)setBlockerMode:(NSString *)mode;

#ifdef PETREL_DEBUG
- (void)runDebugCommand:(NSString *)command;
- (void)runDebugScript:(NSString *)script;  // builds de débogage seulement
#endif
@end
