// Petrel : recherche dans la page (⌘F). Une petite barre flottante en haut à droite de la page.
#pragma once

#import "theme.h"
#import "widgets.h"

@interface PFindBar : PFlippedView <NSTextFieldDelegate>
// `fresh` : le texte vient de changer (on cherche depuis le début) ; sinon on passe au suivant.
@property(nonatomic, copy) void (^onSearch)(NSString *query, BOOL backwards, BOOL fresh);
@property(nonatomic, copy) void (^onClose)(void);
@property(nonatomic, readonly) BOOL showing;
@property(nonatomic, readonly, copy) NSString *query;
- (void)applyTheme:(PTheme *)theme;
- (void)presentInView:(NSView *)root;  // ajoute la barre et met le curseur dedans
- (void)dismiss;
- (void)setNotFound:(BOOL)notFound;
- (void)setQuery:(NSString *)query;  // pour les tests
+ (NSSize)preferredSize;
@end
