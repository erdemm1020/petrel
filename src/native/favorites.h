// Petrel : barre de favoris sous la barre d'adresse.
//
// Deux présentations : une rangée défilante de pastilles (icône + titre), ou, dans la barre
// latérale, une grille de petites tuiles (icône seule) qui passe à la ligne.
#pragma once

#import "theme.h"
#import "widgets.h"

@interface PFavoritesBar : PFlippedView
@property(nonatomic, copy) void (^onOpen)(NSString *url, BOOL newTab);
@property(nonatomic, copy) void (^onRemove)(NSString *url);
@property(nonatomic, copy) void (^onRename)(NSString *url, NSString *title);
@property(nonatomic, readonly) NSUInteger count;
- (instancetype)initWithTiles:(BOOL)tiles;
// Relit la liste (Rust) et reconstruit les pastilles.
- (void)reload;
- (void)applyTheme:(PTheme *)theme;
// Hauteur nécessaire pour `width` ; 0 s'il n'y a aucun favori.
- (CGFloat)heightForWidth:(CGFloat)width;
@end
