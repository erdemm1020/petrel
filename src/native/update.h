// Petrel : vérification des mises à jour (requête réseau ; la comparaison des versions est en Rust).
#pragma once

#import <Foundation/Foundation.h>

// Demande la dernière publication à GitHub. `done` reçoit le JSON, ou nil si la requête a échoué ;
// toujours appelé sur le thread principal.
void PFetchLatestRelease(void (^done)(NSString *json));
