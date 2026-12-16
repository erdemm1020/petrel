// Petrel : bloqueur de publicités et de traqueurs. Les règles viennent du cœur Rust ; WebKit les
// compile (une fois, gardées sur disque) puis les applique dans son propre processus, sans script.
#pragma once

#import "petrel.h"

// Modes, tels qu'enregistrés dans le réglage `blocker.mode` (« full » par défaut).
extern NSString *const kBlockerFull;   // liste intégrée + EasyList, EasyPrivacy, Liste FR
extern NSString *const kBlockerLight;  // liste intégrée seule, rien à télécharger
extern NSString *const kBlockerOff;

@interface PBlocker : NSObject
@property(nonatomic, copy) void (^onChange)(void);  // les listes actives ont changé
@property(nonatomic, readonly, copy) NSString *mode;
@property(nonatomic, readonly, copy) NSString *status;  // phrase courte pour les réglages

- (void)start;
- (void)setMode:(NSString *)mode;
// Installe (ou retire) les listes actives selon l'adresse de la page : un site autorisé n'en reçoit aucune.
- (void)applyTo:(WKUserContentController *)controller url:(NSURL *)url;
@end
