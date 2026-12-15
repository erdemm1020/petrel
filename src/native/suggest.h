// Petrel : liste de suggestions sous la barre d'adresse (pages déjà visitées).
#pragma once

#import "theme.h"
#import "widgets.h"

@interface PSuggestions : PFlippedView
// Appelé quand l'utilisateur clique une ligne.
@property(nonatomic, copy) void (^onPick)(NSString *url);
@property(nonatomic, readonly) BOOL visible;
// Montre les pages qui correspondent à `query`, ancrées à `anchor` ; masque s'il n'y en a aucune.
- (void)updateForQuery:(NSString *)query anchor:(NSView *)anchor theme:(PTheme *)theme;
- (void)hide;
// Déplace la sélection (+1 bas, -1 haut). -1 revient à « rien ». Rend NO si la liste est cachée.
- (BOOL)moveSelection:(NSInteger)delta;
// Adresse de la ligne choisie, ou nil.
- (NSString *)selectedURL;
@end
