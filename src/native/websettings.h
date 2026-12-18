// Petrel : les réglages qui touchent les pages web, lus au même endroit par tous.
#pragma once

#import <WebKit/WebKit.h>

#import "petrel.h"

namespace petrel {

// Une option « 0 » ou « 1 » ; absente ou vide, elle garde sa valeur d'origine.
inline bool SettingOn(NSString *key) { return [Setting(key) isEqualToString:@"1"]; }
inline bool SettingOff(NSString *key) { return [Setting(key) isEqualToString:@"0"]; }
// La page d'accueil choisie, ou nil si elle n'est pas une adresse web.
NSURL *HomeURL();
// L'identité présentée aux sites (nil : celle de Petrel).
NSString *AgentSetting();
void ApplyWebSettings(WKWebView *web);                                // gestes, identité, couleurs
void ApplyConfigurationSettings(WKWebViewConfiguration *configuration);  // avant de créer une vue
void ApplyPageSettings(WKWebpagePreferences *preferences);            // à chaque navigation

}  // namespace petrel
