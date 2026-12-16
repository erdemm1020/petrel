// Petrel : réglages rapides, le petit panneau sous la roue en haut à droite.
#pragma once

#import "petrel.h"
#import "theme.h"
#import "widgets.h"

@class PBrowser;

@interface PQuickSettings : PFlippedView
@property(nonatomic, readonly) BOOL showing;
@property(nonatomic, weak, readonly) NSView *anchor;  // le bouton qui l'a ouvert
- (instancetype)initWithBrowser:(PBrowser *)browser;
- (void)showIn:(NSView *)root anchor:(NSView *)anchor;
- (void)reload;  // un réglage ou le thème a changé
- (void)dismiss;
@end
