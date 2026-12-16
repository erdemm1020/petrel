#pragma once

#import <Cocoa/Cocoa.h>

static inline NSColor *PHex(uint32_t rgb, CGFloat alpha = 1.0) {
  return [NSColor colorWithSRGBRed:((rgb >> 16) & 0xFF) / 255.0
                             green:((rgb >> 8) & 0xFF) / 255.0
                              blue:(rgb & 0xFF) / 255.0
                             alpha:alpha];
}

// Une ambiance : dégradé de fond, surfaces, textes, accent.
@interface PTheme : NSObject
@property(nonatomic, readonly, copy) NSString *identifier;
@property(nonatomic, readonly, copy) NSString *name;
@property(nonatomic, readonly) BOOL dark;
@property(nonatomic, readonly) NSColor *bgTop, *bgBottom;  // fond du « châssis »
@property(nonatomic, readonly) NSColor *surface;           // champs, survol
@property(nonatomic, readonly) NSColor *active;            // onglet sélectionné
@property(nonatomic, readonly) NSColor *text, *dim;
@property(nonatomic, readonly) NSColor *accent;
@property(nonatomic, readonly) NSColor *line;              // filets discrets

+ (NSArray<PTheme *> *)all;
+ (PTheme *)themeWithIdentifier:(NSString *)identifier;  // thème par défaut si inconnu
- (NSAppearance *)appearance;
- (NSColor *)onAccent;  // texte lisible posé sur l'accent
- (NSString *)startPageHTML;
- (NSString *)historyHTMLQuery:(NSString *)query;
- (NSString *)inspectorHTML;  // page « Historique » filtrée par `query`
- (NSString *)historyHTMLQuery:(NSString *)query;
- (NSString *)startPageHTMLPrivate:(BOOL)priv;  // priv : variante « navigation privée »
@end
