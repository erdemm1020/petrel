#import "tab.h"

#import "favicon.h"
#import "petrel.h"

namespace {

NSArray<NSString *> *ObservedKeys() {
  static NSArray<NSString *> *keys =
      @[ @"URL", @"title", @"canGoBack", @"canGoForward", @"loading", @"estimatedProgress" ];
  return keys;
}

// FNV-1a : teinte stable d'un lancement à l'autre (NSString.hash ne le garantit pas).
uint32_t StableHash(NSString *text) {
  uint32_t hash = 2166136261u;
  for (const char *p = text.UTF8String; p && *p; ++p) hash = (hash ^ (uint8_t)*p) * 16777619u;
  return hash;
}

bool IsBlank(NSURL *url) { return !url || [url.absoluteString isEqualToString:@"about:blank"]; }

}  // namespace

@implementation PTab {
  WKWebView *_web;
  id _savedState;
}

- (instancetype)initWithURL:(NSURL *)url title:(NSString *)title {
  if ((self = [super init])) {
    _url = url;
    _title = title.length ? [title copy] : nil;
    _showsStartPage = (url == nil);
    _lastActive = NSDate.date;
  }
  return self;
}

- (void)dealloc {
  [self stopObserving];
}

#pragma mark - Vue web

- (void)attachWeb:(WKWebView *)web {
  [self stopObserving];
  _web = web;
  _savedState = nil;
  for (NSString *key in ObservedKeys()) [_web addObserver:self forKeyPath:key options:0 context:nil];
}

- (void)stopObserving {
  if (!_web) return;
  for (NSString *key in ObservedKeys()) [_web removeObserver:self forKeyPath:key];
}

- (void)discard {
  if (!_web) return;
  _savedState = _web.interactionState;
  [self stopObserving];
  [_web stopLoading];
  [_web removeFromSuperview];
  _web = nil;
  [self.delegate tabDidChange:self];
}

- (void)observeValueForKeyPath:(NSString *)keyPath
                      ofObject:(id)object
                        change:(NSDictionary *)change
                       context:(void *)context {
  NSURL *current = _web.URL;
  if (!IsBlank(current)) {
    _url = current;
    _showsStartPage = NO;
    _internalPage = nil;
  }
  if (_web.title.length) _title = [_web.title copy];
  [self.delegate tabDidChange:self];
}

#pragma mark - État dérivé

- (BOOL)loading { return _web.loading; }
- (BOOL)canGoBack { return _web.canGoBack; }
- (BOOL)canGoForward { return _web.canGoForward; }
- (double)progress { return _web.estimatedProgress; }
- (BOOL)dormant { return _web == nil; }
- (id)savedState { return _savedState; }
- (WKWebView *)web { return _web; }

- (NSImage *)icon {
  return (_isPrivate || !_url) ? nil : [PFavicons iconForURL:_url];
}

- (NSString *)host {
  return _url ? petrel::Display(_url.absoluteString) : @"";
}

- (NSString *)displayTitle {
  if (_title.length) return _title;
  if (self.host.length) return self.host;
  return _isPrivate ? @"Navigation privée" : @"Nouvel onglet";
}

- (NSString *)monogram {
  if (_showsStartPage && !_url) return nil;
  NSString *source = self.host.length ? self.host : _title;
  for (NSUInteger i = 0; i < source.length; i++) {
    unichar c = [source characterAtIndex:i];
    if ([NSCharacterSet.letterCharacterSet characterIsMember:c] ||
        [NSCharacterSet.decimalDigitCharacterSet characterIsMember:c]) {
      return [[source substringWithRange:NSMakeRange(i, 1)] uppercaseString];
    }
  }
  return @"•";
}

- (NSColor *)tint {
  NSString *key = self.host.length ? self.host : (_title ?: @"");
  CGFloat hue = (StableHash(key) % 360) / 360.0;
  return [NSColor colorWithHue:hue saturation:0.55 brightness:0.86 alpha:1];
}

@end
