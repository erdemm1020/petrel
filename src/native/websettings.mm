#import "websettings.h"

namespace petrel {

NSURL *HomeURL() {
  NSString *typed = Setting(@"home.url");
  if (!typed.length) return nil;
  NSURL *url = Resolve(typed);
  return [url.scheme.lowercaseString hasPrefix:@"http"] ? url : nil;
}

NSString *AgentSetting() {
  NSDictionary<NSString *, NSString *> *agents = @{
    @"chrome" : @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10_15_7) AppleWebKit/537.36 (KHTML, like Gecko) "
                 "Chrome/140.0.0.0 Safari/537.36",
    @"firefox" : @"Mozilla/5.0 (Macintosh; Intel Mac OS X 10.15; rv:143.0) Gecko/20100101 Firefox/143.0",
    @"iphone" : @"Mozilla/5.0 (iPhone; CPU iPhone OS 18_6 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) "
                 "Version/18.6 Mobile/15E148 Safari/604.1",
  };
  return agents[Setting(@"web.agent") ?: @""];
}

void ApplyWebSettings(WKWebView *web) {
  web.allowsBackForwardNavigationGestures = !SettingOff(@"web.swipe");
  web.allowsMagnification = !SettingOff(@"web.pinch");
  web.allowsLinkPreview = !SettingOff(@"web.preview");
  web.customUserAgent = AgentSetting();
  NSString *scheme = Setting(@"web.scheme");
  web.appearance = [scheme isEqualToString:@"dark"]    ? [NSAppearance appearanceNamed:NSAppearanceNameDarkAqua]
                   : [scheme isEqualToString:@"light"] ? [NSAppearance appearanceNamed:NSAppearanceNameAqua]
                                                       : nil;  // celles du thème
  WKPreferences *preferences = web.configuration.preferences;
  preferences.javaScriptCanOpenWindowsAutomatically = SettingOn(@"web.popups");
  preferences.minimumFontSize = Setting(@"web.minFont").doubleValue;
}

void ApplyConfigurationSettings(WKWebViewConfiguration *configuration) {
  configuration.mediaTypesRequiringUserActionForPlayback =
      SettingOff(@"web.autoplay") ? WKAudiovisualMediaTypeAll : WKAudiovisualMediaTypeNone;
}

void ApplyPageSettings(WKWebpagePreferences *preferences) {
  if (SettingOff(@"web.javascript")) preferences.allowsContentJavaScript = NO;
  // Propriété de macOS 15.2 : demandée à l'exécution. « @available » réclamerait une routine du
  // compilateur que Rust ne lie pas.
  if (SettingOn(@"web.https") && [preferences respondsToSelector:NSSelectorFromString(@"preferredHTTPSNavigationPolicy")]) {
    const NSInteger automaticFallbackToHTTP = 1;  // WKWebpagePreferencesUpgradeToHTTPSPolicy
    [preferences setValue:@(automaticFallbackToHTTP) forKey:@"preferredHTTPSNavigationPolicy"];
  }
}

}  // namespace petrel
