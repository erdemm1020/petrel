// Petrel : ce que les fenêtres ont en commun (réglages WebKit, bloqueur, téléchargements, session).
#pragma once

#import <WebKit/WebKit.h>

#import "petrel.h"

@class PBrowser, PBlocker, PDownloadCenter;

// Une fenêtre = un PBrowser. Tout ce qui ne doit exister qu'une fois est ici.
@interface PWindows : NSObject <WKDownloadDelegate, WKScriptMessageHandler>
@property(class, nonatomic, readonly) PWindows *shared;
@property(nonatomic, readonly, copy) NSArray<PBrowser *> *all;
@property(nonatomic, weak) PBrowser *current;  // la dernière fenêtre utilisée : menus et liens reçus
@property(nonatomic, readonly) WKWebViewConfiguration *config;
@property(nonatomic, readonly) WKWebViewConfiguration *privateConfig;  // éphémère, commun aux onglets privés
@property(nonatomic, readonly) PBlocker *blocker;
@property(nonatomic, readonly) PDownloadCenter *downloads;
@property(nonatomic) BOOL installing;                  // une mise à jour est en cours
@property(nonatomic) BOOL relaunching;                 // Petrel redémarre après elle : rien à confirmer
- (void)settingChanged:(NSString *)key;                // applique tout de suite aux fenêtres ouvertes
- (NSApplicationTerminateReply)shouldQuit;             // confirmation et effacements demandés
@property(nonatomic, readonly) BOOL lastWindowClosed;  // il ne reste qu'à quitter

- (void)start;  // rouvre les fenêtres de la dernière session
- (void)openWindow;
- (void)windowClosed:(PBrowser *)browser;
- (void)dropPrivateIfUnused;
- (void)openURLs:(NSArray<NSURL *> *)urls;
- (void)saveSession;
- (void)quit;  // écrit la session une dernière fois
- (void)scheduleSave;
// Endort les onglets qu'on ne regarde pas ; rend leur nombre et la mémoire qu'ils prenaient.
- (void)sleepOthers:(void (^)(NSUInteger count, uint64_t freed))done;
- (void)each:(void (^)(PBrowser *browser))block;
@end

// La cible des menus : chaque commande va à la fenêtre utilisée.
@interface PMenuTarget : NSObject
@end
