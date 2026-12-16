// Petrel : tutoriel de démarrage et réglages (même carte, mêmes sélecteurs).
#pragma once

#import "browser.h"

typedef NS_ENUM(NSInteger, POverlayMode) {
  POverlayModeOnboarding,
  POverlayModeSettings,
};

@interface POverlay : PFlippedView
- (instancetype)initWithBrowser:(PBrowser *)browser mode:(POverlayMode)mode;
- (void)presentInView:(NSView *)root;
- (void)dismissAnimated:(BOOL)animated;
- (void)themeChanged;
- (void)layoutChanged;
- (void)blockerChanged;
- (void)styleChanged;
- (void)goToStep:(NSInteger)step;  // pour les captures et les tests
@end
