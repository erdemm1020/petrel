// Petrel : icônes des sites pour les onglets.
//
// Les adresses d'icône viennent de la page elle-même (<link rel="icon">), sinon /favicon.ico.
// Elles sont téléchargées une fois par site, réduites à 16 pt (32 px) et gardées sur disque
// (`icons/` dans le dossier de données, 400 fichiers au plus). Jamais pour un onglet privé.
#pragma once

#import <Cocoa/Cocoa.h>
#import <WebKit/WebKit.h>

@interface PFavicons : NSObject
// L'icône connue du site de `url`, ou nil (mémoire, puis disque).
+ (NSImage *)iconForURL:(NSURL *)url;
// Cherche l'icône du site de `web` si elle n'est pas connue ; `done` est appelé quand elle arrive.
+ (void)fetchForWebView:(WKWebView *)web done:(void (^)(void))done;
@end
