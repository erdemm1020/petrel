// Petrel : tutoriel de démarrage et réglages (même carte, mêmes sélecteurs).
#pragma once

#import "browser.h"

typedef NS_ENUM(NSInteger, POverlayMode) {
  POverlayModeOnboarding,
  POverlayModeSettings,
};

@interface POverlay : PFlippedView
@property(nonatomic, readonly) BOOL onboarding;   // tutoriel, et non réglages
- (instancetype)initWithBrowser:(PBrowser *)browser mode:(POverlayMode)mode;
- (void)presentInView:(NSView *)root;
- (void)dismissAnimated:(BOOL)animated;
- (void)themeChanged;
- (void)layoutChanged;
- (void)blockerChanged;
- (void)memoryChanged;  // un onglet vient de s'endormir : la page « Mémoire » se relit
- (void)styleChanged;
- (void)goToStep:(NSInteger)step;  // pour les captures et les tests
@end
