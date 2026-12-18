// Petrel : ce que seul le côté natif peut faire pour l'inspecteur (cookies, données du site, captures,
// fichiers, certificat). Une fonction plutôt qu'une catégorie : l'éditeur de liens jetterait celle-ci.
#pragma once

#import <WebKit/WebKit.h>

namespace petrel {

// `reply` est toujours appelée, sur le fil principal, avec nil si la commande échoue.
void RunInspectorData(WKWebView *web, NSString *command, NSDictionary *body, void (^reply)(id value));

}  // namespace petrel
