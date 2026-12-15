// Petrel : les dispositions de l'interface (Classique, Latéral, Îlot, Zen).
#pragma once

#import "browser.h"

@interface PLayout : NSObject
@property(nonatomic, weak) PBrowser *browser;
@property(nonatomic, readonly) NSView *container;
@property(nonatomic, readonly) CGFloat webRadius;

// @{@"id", @"name", @"blurb"} pour chaque disposition.
+ (NSArray<NSDictionary<NSString *, NSString *> *> *)catalog;
+ (PLayout *)layoutWithIdentifier:(NSString *)identifier browser:(PBrowser *)browser;

- (void)installIn:(NSView *)host;
- (void)uninstall;
- (NSRect)layoutInBounds:(NSRect)bounds;  // place le châssis, rend le cadre de la page
- (void)tabsChanged:(BOOL)animated;
- (void)tabUpdated:(PTab *)tab;
- (void)selectionChanged;
- (void)applyTheme:(PTheme *)theme;
- (void)focusAddress;
- (void)toggleSidebar;
- (void)favoritesChanged;  // la liste des favoris ou leurs icônes ont changé
@end
