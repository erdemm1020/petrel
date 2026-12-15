// Petrel : palette de commandes (⌘K). Onglets, adresses, thèmes, dispositions, réglages.
#pragma once

#import "browser.h"

@interface PPalette : PFlippedView <NSTextFieldDelegate>
@property(nonatomic, readonly) BOOL presented;
- (instancetype)initWithBrowser:(PBrowser *)browser;
- (void)presentInView:(NSView *)root;
- (void)dismiss;
- (void)setQuery:(NSString *)query;
- (void)applyTheme:(PTheme *)theme;
@end
