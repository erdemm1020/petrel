// Petrel : la vue web d'un onglet. Elle ajoute « Inspecter l'élément » au menu contextuel.
#pragma once

#import "petrel.h"

@interface PWebView : WKWebView
@property(nonatomic, copy) void (^onInspect)(NSPoint point);  // point en coordonnées de la vue
@end
