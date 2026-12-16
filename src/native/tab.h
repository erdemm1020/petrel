#pragma once

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

@class PTab;

@protocol PTabDelegate <NSObject>
- (void)tabDidChange:(PTab *)tab;
@end

// Un onglet. Sans vue web (« endormi »), il ne coûte que quelques octets :
// c'est ainsi que Petrel garde une mémoire minuscule avec beaucoup d'onglets.
@interface PTab : NSObject
@property(nonatomic, weak) id<PTabDelegate> delegate;
@property(nonatomic, readonly) WKWebView *web;  // nil quand l'onglet dort
@property(nonatomic, copy) NSURL *url;          // dernière adresse connue (nil : page d'accueil)
@property(nonatomic, copy) NSString *title;
@property(nonatomic) BOOL showsStartPage;
@property(nonatomic, copy) NSString *internalPage;   // « history » : page interne de Petrel, nil sinon
@property(nonatomic, copy) NSString *internalQuery;  // recherche en cours dans cette page
@property(nonatomic) NSInteger zoom;  // onglet privé : zoom choisi (jamais écrit), 0 sinon
@property(nonatomic) BOOL pinned;     // épinglé : en tête, compact, gardé d’un lancement à l’autre
@property(nonatomic) BOOL isPrivate;  // onglet privé : rien sur disque, magasin WebKit éphémère
@property(nonatomic, copy) NSURL *failedURL;     // adresse dont le chargement a échoué
@property(nonatomic, strong) NSDate *lastActive;
@property(nonatomic, strong) NSDate *lastProcessCrash;  // dernier arrêt du processus de la page
@property(nonatomic, readonly) id savedState;   // historique + défilement d'un onglet déchargé

@property(nonatomic, readonly) BOOL loading, canGoBack, canGoForward;
@property(nonatomic, readonly) double progress;
@property(nonatomic, readonly) BOOL dormant;

@property(nonatomic, readonly, copy) NSString *displayTitle;
@property(nonatomic, readonly, copy) NSString *host;
@property(nonatomic, readonly, copy) NSString *monogram;  // lettre du site, nil pour l'accueil
@property(nonatomic, readonly) NSColor *tint;             // couleur stable par site
@property(nonatomic, readonly) NSImage *icon;             // icône du site (16 pt), nil si inconnue ou onglet privé

- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title;
- (void)attachWeb:(WKWebView *)web;
- (void)discard;
@end
