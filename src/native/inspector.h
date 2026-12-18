// Petrel : l'inspecteur intégré (éléments, console, réseau), ancré en bas de la page.
#pragma once

#import "petrel.h"
#import "theme.h"

@interface PInspector : NSObject <WKScriptMessageHandler, WKNavigationDelegate>
@property(nonatomic, readonly) NSView *view;
@property(nonatomic, readonly) BOOL open;
@property(nonatomic, copy) void (^onClose)(void);
// Glissement de la barre d'outils : déplacement vertical en points, puis `done` au relâchement.
@property(nonatomic, copy) void (^onResize)(CGFloat delta, BOOL done);
@property(nonatomic, copy) void (^onLayout)(void);       // écran simulé ou bord d'ancrage changé
@property(nonatomic, copy) void (^onOpen)(NSURL *url);  // ouvrir une adresse dans un onglet
@property(nonatomic, readonly) NSSize deviceSize;       // zéro : la page prend toute la place
@property(nonatomic, readonly) BOOL wantsRight;         // ancrage demandé
- (void)reloadDockSetting;                              // le réglage « en bas / à droite » a changé
- (void)placedRight:(BOOL)right;                        // ancrage obtenu (en bas si la fenêtre est étroite)
- (BOOL)blocksScripts:(WKWebView *)web;

- (void)openFor:(WKWebView *)target theme:(PTheme *)theme;
- (void)follow:(WKWebView *)target;   // l'onglet affiché a changé
- (void)pageDidCommit:(WKWebView *)web;  // une nouvelle page remplace l'ancienne
- (void)pageDidLoad:(WKWebView *)web;    // elle a fini de charger
- (void)inspectAt:(NSPoint)point;      // point en coordonnées de la vue web inspectée
- (void)applyTheme:(PTheme *)theme;
- (void)close;
#ifdef PETREL_DEBUG
- (void)runInInterface:(NSString *)script;  // tests : agir sur l'interface de l'inspecteur
#endif
@end
