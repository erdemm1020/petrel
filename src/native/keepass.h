// Petrel : les mots de passe de KeePassXC, seulement à la demande (clé de la barre, ⇧⌘L).
#pragma once

#import <WebKit/WebKit.h>

#import "petrel.h"

@class PBrowser;

@interface PKeePass : NSObject
- (instancetype)initWithBrowser:(PBrowser *)browser;
+ (BOOL)available;  // KeePassXC installé, ou à l'écoute
+ (NSImage *)icon;   // son logo, lu dans l'application installée ; nil si absente
- (void)fill:(WKWebView *)web;
- (void)save:(WKWebView *)web;
@end
