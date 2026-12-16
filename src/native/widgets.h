// Petrel : composants visuels réutilisables (tout est dessiné en AppKit + Core Animation).
#pragma once

#import "petrel.h"
#import "tab.h"
#import "theme.h"

// Vue dont l'axe Y descend : plus naturel pour composer une interface.
@interface PFlippedView : NSView
@end

// Vue transparente aux clics : seuls ses enfants les reçoivent.
@interface PPassthroughView : PFlippedView
@end

// Fond en dégradé ; les couleurs changent avec une transition douce.
@interface PGradientView : NSView
- (void)setTop:(NSColor *)top bottom:(NSColor *)bottom;
@end

@interface PIconButton : NSButton
+ (instancetype)symbol:(NSString *)name tip:(NSString *)tip target:(id)target action:(SEL)action;
- (void)setSymbol:(NSString *)name tip:(NSString *)tip;
- (void)applyTheme:(PTheme *)theme;
@end

// Filet de progression de chargement.
@interface PProgressLine : NSView
- (void)setProgress:(double)progress loading:(BOOL)loading;
- (void)applyTheme:(PTheme *)theme;
@end

// Barre d'adresse : compacte au repos (nom du site), complète à l'édition.
@interface PAddressBar : NSView <NSTextFieldDelegate>
@property(nonatomic, copy) void (^onSubmit)(NSString *text);
@property(nonatomic, copy) void (^onCancel)(void);
@property(nonatomic, copy) void (^onStar)(void);  // clic sur l'étoile des favoris
@property(nonatomic, copy) void (^onZoom)(void);  // clic sur la pastille de zoom
@property(nonatomic, copy) void (^onKey)(void);   // clic sur la clé des mots de passe
@property(nonatomic, copy) void (^onShield)(void);  // clic sur le bouclier du bloqueur
@property(nonatomic, readonly) BOOL editing;
- (void)setURL:(NSURL *)url startPage:(BOOL)startPage;
- (void)setProgress:(double)progress loading:(BOOL)loading;
- (void)setZoom:(NSInteger)percent;  // 0 : pas de pastille
- (void)focus;
- (void)applyTheme:(PTheme *)theme;
@end

typedef NS_ENUM(NSInteger, PTabStyle) {
  PTabStyleChip,  // onglet horizontal : pastille + titre
  PTabStyleRow,   // ligne de barre latérale
  PTabStyleDot,   // pastille seule
};

@interface PTabItemView : PFlippedView
@property(nonatomic, weak) PTab *tab;
@property(nonatomic) BOOL selected;
@property(nonatomic, copy) void (^onSelect)(PTab *);
@property(nonatomic, copy) void (^onClose)(PTab *);
@property(nonatomic, copy) void (^onCloseOthers)(PTab *);
@property(nonatomic, copy) void (^onTogglePin)(PTab *);
// Glisser pour réordonner : phase 0 début, 1 déplacement, 2 fin.
@property(nonatomic, copy) void (^onDrag)(PTab *, NSEvent *, int phase);
@property(nonatomic, readonly) NSPoint downPoint;  // où le clic a commencé (coordonnées de la fenêtre)
- (instancetype)initWithTab:(PTab *)tab style:(PTabStyle)style;
- (void)refresh;
- (void)applyTheme:(PTheme *)theme;
@end

@protocol PTabListHost <NSObject>
- (NSArray<PTab *> *)tabsForList;
- (PTab *)selectedTabForList;
- (void)tabList:(id)list selectTab:(PTab *)tab;
- (void)tabList:(id)list closeTab:(PTab *)tab;
- (void)tabList:(id)list closeOthers:(PTab *)tab;
- (void)tabList:(id)list togglePin:(PTab *)tab;
- (void)tabList:(id)list moveTab:(PTab *)tab toIndex:(NSUInteger)index;
@end

// Liste d'onglets défilante, horizontale (puces, pastilles) ou verticale (lignes).
@interface PTabListView : NSView
@property(nonatomic, weak) id<PTabListHost> host;
@property(nonatomic, readonly) PTabStyle style;
- (instancetype)initWithFrame:(NSRect)frame style:(PTabStyle)style;
- (void)reloadAnimated:(BOOL)animated;
- (void)refreshTab:(PTab *)tab;
- (void)updateSelection;
- (CGFloat)contentLength;  // largeur (horizontal) ou hauteur (vertical) naturelle
- (void)applyTheme:(PTheme *)theme;
@end

// Message bref, en pilule, avec action facultative.
@interface PToast : PFlippedView
- (void)presentText:(NSString *)text
             symbol:(NSString *)symbol
             inView:(NSView *)parent
                top:(BOOL)top
             action:(void (^)(void))action;
- (void)applyTheme:(PTheme *)theme;
@end
