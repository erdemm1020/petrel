// Petrel : vérification des mises à jour (requête réseau ; la comparaison des versions est en Rust).
#pragma once

#import <Foundation/Foundation.h>

// Demande la dernière publication à GitHub. `done` reçoit le JSON, ou nil si la requête a échoué ;
// toujours appelé sur le thread principal.
void PFetchLatestRelease(void (^done)(NSString *json));

// La mise à jour déjà trouvée (version, adresse de sa page), ou nil si aucune n'est plus récente
// que ce programme : un réglage laissé par une version antérieure ne compte pas.
NSArray<NSString *> *PKnownUpdate(void);
