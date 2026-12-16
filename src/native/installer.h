// Petrel : installation d'une mise à jour. Télécharge l'archive et sa signature, vérifie, puis
// remplace l'application. Rien n'est touché tant que tout n'est pas vérifié.
#pragma once

#import <Foundation/Foundation.h>

// NO : pas de clé publique, application hors d'un paquet .app, ou dossier non modifiable.
BOOL PCanInstallUpdate(void);

// `done` est appelé sur le thread principal ; `error` est nil quand la nouvelle version est en place.
void PInstallUpdate(NSString *version, void (^done)(NSString *error));

// Rouvre l'application dès que celle-ci sera fermée.
void PRelaunchAfterExit(void);
