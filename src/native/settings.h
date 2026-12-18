// Petrel : la liste des réglages simples (un choix, un texte ou un bouton), page par page.
#pragma once

#import <Foundation/Foundation.h>

@interface PSetting : NSObject
@property(nonatomic, readonly, copy) NSString *key, *title, *hint;
@property(nonatomic, readonly) NSArray<NSString *> *labels;  // choix proposés (nil : texte ou bouton)
@property(nonatomic, readonly) NSArray<NSString *> *values;  // ce qui est écrit ; le premier est celui d'origine
@property(nonatomic, readonly, copy) NSString *button;       // titre du bouton, nil sinon
@end

namespace petrel {

NSArray<PSetting *> *SettingsFor(NSString *page);  // « tabs », « search », « web », « privacy », « general »
NSArray<NSString *> *AllSettingKeys();             // pour revenir aux réglages d'origine

}  // namespace petrel
