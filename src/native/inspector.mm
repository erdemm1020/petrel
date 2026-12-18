#import "inspector.h"

#import "websettings.h"

#import "inspector_data.h"
#import "widgets.h"

using namespace petrel;

namespace {

NSString *const kConsoleHandler = @"petrelConsole";  // monde de la page
NSString *const kPickHandler = @"petrelPick";        // monde isolé : la page ne peut pas l'appeler

WKContentWorld *AgentWorld() {
  return [WKContentWorld worldWithName:@"petrel-inspector"];
}

}  // namespace

@implementation PInspector {
  PFlippedView *_box;
  WKWebView *_panel;
  __weak WKWebView *_target;
  BOOL _right;        // le panneau est réellement à droite
  BOOL _blockScripts;
  PTheme *_theme;
  BOOL _ready;       // l'interface est chargée
  NSArray *_pending;  // chemin à révéler dès qu'elle l'est
  NSHashTable<WKUserContentController *> *_scripted;  // gestionnaires qui ont déjà le script de console
}

- (instancetype)init {
  if ((self = [super init])) {
    _box = [[PFlippedView alloc] init];
    _box.wantsLayer = YES;
    _box.layer.masksToBounds = YES;
    _box.layer.borderWidth = 1;
    _scripted = [NSHashTable weakObjectsHashTable];
    _wantsRight = [Setting(@"inspector.dock") isEqualToString:@"right"];
  }
  return self;
}

- (NSView *)view { return _box; }
- (BOOL)blocksScripts:(WKWebView *)web { return _blockScripts && web == _target; }

- (void)placedRight:(BOOL)right {
  if (right == _right) return;
  _right = right;
  [self tellDock];
}

- (void)reloadDockSetting {
  _wantsRight = [Setting(@"inspector.dock") isEqualToString:@"right"];
  if (_onLayout) _onLayout();
}

- (void)tellDock {
  if (_ready) [self call:@"petrel.docked(side)" arguments:@{@"side" : _right ? @"right" : @"bottom"}];
}

// Ce que « Outils » a changé sur la page ne survit pas à l'inspecteur.
- (void)resetEmulation {
  if (_target) ApplyWebSettings(_target);  // identité et couleurs des réglages
  _target.mediaType = nil;
  _blockScripts = NO;
  if (!NSEqualSizes(_deviceSize, NSZeroSize)) {
    _deviceSize = NSZeroSize;
    if (_onLayout) _onLayout();
  }
}

- (void)emulate:(NSDictionary *)state {
  auto text = [state](NSString *key) -> NSString * {
    NSString *value = state[key];
    return [value isKindOfClass:NSString.class] && value.length ? value : nil;
  };
  auto length = [state](NSString *key) -> CGFloat {
    NSNumber *value = state[key];
    return [value isKindOfClass:NSNumber.class] ? MAX(0, MIN(value.doubleValue, 4000)) : 0;
  };
  ApplyWebSettings(_target);
  if (text(@"agent")) _target.customUserAgent = text(@"agent");
  NSString *scheme = text(@"scheme");
  if (scheme) {
    _target.appearance = [NSAppearance appearanceNamed:[scheme isEqualToString:@"dark"] ? NSAppearanceNameDarkAqua
                                                                                        : NSAppearanceNameAqua];
  }
  _target.mediaType = text(@"media");
  _blockScripts = [state[@"blockScripts"] isEqual:@YES];
  _deviceSize = NSMakeSize(length(@"width"), length(@"height"));
  if (_onLayout) _onLayout();
}
- (BOOL)open { return _panel != nil; }

- (void)openFor:(WKWebView *)target theme:(PTheme *)theme {
  _theme = theme;
  if (!_panel) {
    WKWebViewConfiguration *configuration = [[WKWebViewConfiguration alloc] init];
    configuration.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
    [configuration.userContentController addScriptMessageHandler:self name:@"petrel"];
    _panel = [[WKWebView alloc] initWithFrame:_box.bounds configuration:configuration];
    _panel.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _panel.navigationDelegate = self;
    [_box addSubview:_panel];
    [self applyTheme:theme];
  }
  [self follow:target];
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  _box.layer.borderColor = theme.line.CGColor;
  _box.layer.cornerRadius = R(10);
  _ready = NO;
  [_panel loadHTMLString:[theme inspectorHTML] baseURL:nil];
}

- (void)close {
  [self detach];
  _target = nil;
  [_panel.configuration.userContentController removeScriptMessageHandlerForName:@"petrel"];
  [_panel removeFromSuperview];
  _panel = nil;
  _pending = nil;
  _ready = NO;
  [_box removeFromSuperview];
}

#pragma mark - Page inspectée

- (void)attach {
  WKUserContentController *content = _target.configuration.userContentController;
  if (!content) return;
  [content removeScriptMessageHandlerForName:kConsoleHandler contentWorld:WKContentWorld.pageWorld];
  [content removeScriptMessageHandlerForName:kPickHandler contentWorld:AgentWorld()];
  [content addScriptMessageHandler:self contentWorld:WKContentWorld.pageWorld name:kConsoleHandler];
  [content addScriptMessageHandler:self contentWorld:AgentWorld() name:kPickHandler];
  NSString *hook = Own(petrel_inspector_console());
  if (![_scripted containsObject:content]) {  // pour les prochaines pages de cet onglet
    [content addUserScript:[[WKUserScript alloc] initWithSource:hook
                                                  injectionTime:WKUserScriptInjectionTimeAtDocumentStart
                                               forMainFrameOnly:YES]];
    [_scripted addObject:content];
  }
  [_target evaluateJavaScript:hook completionHandler:nil];  // et pour la page déjà là
}

- (void)detach {
  WKUserContentController *content = _target.configuration.userContentController;
  [self agent:@"pick" argument:@NO done:nil];
  [self agent:@"cleanup" argument:nil done:nil];
  [self resetEmulation];
  [_target evaluateJavaScript:@"window.__petrelQuiet = true" completionHandler:nil];  // plus rien à lire
  [content removeScriptMessageHandlerForName:kConsoleHandler contentWorld:WKContentWorld.pageWorld];
  [content removeScriptMessageHandlerForName:kPickHandler contentWorld:AgentWorld()];
}

- (void)follow:(WKWebView *)target {
  if (!self.open || target == _target) return;
  if (_target) [self detach];
  _target = target;
  [self attach];
  if (_ready) [self call:@"petrel.reset()" arguments:@{}];
}

- (void)pageDidCommit:(WKWebView *)web {
  if (self.open && web == _target && _ready) [self call:@"petrel.committed()" arguments:@{}];
}

- (void)pageDidLoad:(WKWebView *)web {
  if (self.open && web == _target && _ready) [self call:@"petrel.navigated()" arguments:@{}];
}

- (void)inspectAt:(NSPoint)point {
  CGFloat scale = _target.pageZoom * _target.magnification;
  if (scale <= 0) return;
  NSDictionary *where = @{@"x" : @(point.x / scale), @"y" : @(point.y / scale)};
  __weak PInspector *weakSelf = self;
  [self agent:@"at" argument:where done:^(id chain) {
    PInspector *self = weakSelf;
    if (!self || ![chain isKindOfClass:NSArray.class]) return;
    if (self->_ready) {
      [self call:@"petrel.reveal(chain)" arguments:@{@"chain" : chain}];
    } else {
      self->_pending = chain;
    }
  }];
}

// Exécute une fonction de l'agent. Les valeurs passent en arguments, jamais collées dans le code.
- (void)agent:(NSString *)function argument:(id)argument done:(void (^)(id))done {
  if (!_target) {
    if (done) done(nil);
    return;
  }
  NSString *body = [Own(petrel_inspector_agent())
      stringByAppendingString:@"\nreturn globalThis.__petrelInspector[fn](arg) ?? null;"];
  [_target callAsyncJavaScript:body
                     arguments:@{@"fn" : function, @"arg" : argument ?: NSNull.null}
                       inFrame:nil
                inContentWorld:AgentWorld()
             completionHandler:^(id result, NSError *error) {
    if (done) done(error ? nil : result);
  }];
}

- (void)evaluate:(NSString *)source done:(void (^)(id))done {
  [_target callAsyncJavaScript:Own(petrel_inspector_eval())
                     arguments:@{@"src" : source}
                       inFrame:nil
                inContentWorld:WKContentWorld.pageWorld
             completionHandler:^(id result, NSError *error) {
    done(error ? @{@"ok" : @NO, @"text" : error.localizedDescription} : result);
  }];
}

#pragma mark - Interface

- (void)call:(NSString *)script arguments:(NSDictionary *)arguments {
  [_panel callAsyncJavaScript:script
                    arguments:arguments
                      inFrame:nil
               inContentWorld:WKContentWorld.pageWorld
            completionHandler:nil];
}

- (void)reply:(NSNumber *)request value:(id)value {
  [self call:@"petrel.reply(req, value)" arguments:@{@"req" : request, @"value" : value ?: NSNull.null}];
}

- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
  _ready = YES;
  [self tellDock];
  if (_pending) [self call:@"setTimeout(() => petrel.reveal(chain), 250)" arguments:@{@"chain" : _pending}];
  _pending = nil;
}

// L'interface ne navigue jamais ailleurs que sur son propre document.
- (void)webView:(WKWebView *)web
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                    decisionHandler:(void (^)(WKNavigationActionPolicy))handler {
  BOOL own = [action.request.URL.scheme isEqualToString:@"about"];
  handler(own ? WKNavigationActionPolicyAllow : WKNavigationActionPolicyCancel);
}

- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
  if (!message.frameInfo.isMainFrame) return;
  if ([message.name isEqualToString:kPickHandler]) {
    if (message.webView == _target && [message.body isKindOfClass:NSArray.class]) {
      [self call:@"petrel.picked(chain)" arguments:@{@"chain" : message.body}];
    }
    return;
  }
  NSDictionary *body = [message.body isKindOfClass:NSDictionary.class] ? message.body : nil;
  if ([message.name isEqualToString:kConsoleHandler]) {
    NSString *level = body[@"level"], *text = body[@"text"];
    if (message.webView == _target && [level isKindOfClass:NSString.class] && [text isKindOfClass:NSString.class]) {
      [self call:@"petrel.console(level, text)" arguments:@{@"level" : level, @"text" : text}];
    }
    return;
  }
  if (message.webView != _panel) return;  // les commandes ne viennent que de notre interface
  NSString *command = body[@"cmd"];
  NSNumber *request = body[@"req"];
  __weak PInspector *weakSelf = self;
  if ([command isEqualToString:@"agent"]) {
    NSString *function = body[@"fn"];
    id argument = body[@"arg"];
    [self agent:function argument:argument done:^(id result) { [weakSelf reply:request value:result]; }];
  } else if ([command isEqualToString:@"eval"] && [body[@"src"] isKindOfClass:NSString.class]) {
    NSString *source = body[@"src"];
    void (^run)(id) = ^(id marked) {
      [weakSelf evaluate:source done:^(id result) { [weakSelf reply:request value:result]; }];
    };
    if ([body[@"sel"] isKindOfClass:NSNumber.class]) {  // l'élément choisi devient $0
      [self agent:@"mark" argument:body[@"sel"] done:run];
    } else {
      run(nil);
    }
  } else if ([command isEqualToString:@"copy"] && [body[@"text"] isKindOfClass:NSString.class]) {
    [self copyText:body[@"text"]];
  } else if ([command isEqualToString:@"resize"] && [body[@"delta"] isKindOfClass:NSNumber.class]) {
    if (_onResize) _onResize([body[@"delta"] doubleValue], NO);
  } else if ([command isEqualToString:@"resized"]) {
    if (_onResize) _onResize(0, YES);
  } else if ([command isEqualToString:@"reload"]) {
    if ([body[@"hard"] isEqual:@YES]) {
      [_target reloadFromOrigin];
    } else {
      [_target reload];
    }
  } else if ([command isEqualToString:@"close"]) {
    if (_onClose) _onClose();
  } else if ([command isEqualToString:@"emulate"] && [body[@"state"] isKindOfClass:NSDictionary.class]) {
    [self emulate:body[@"state"]];
  } else if ([command isEqualToString:@"dock"]) {
    _wantsRight = [body[@"side"] isEqual:@"right"];
    SetSetting(@"inspector.dock", _wantsRight ? @"right" : @"bottom");
    if (_onLayout) _onLayout();
  } else if ([command isEqualToString:@"open"] && [body[@"url"] isKindOfClass:NSString.class]) {
    NSURL *url = [NSURL URLWithString:body[@"url"]];
    if (url && [@[ @"http", @"https" ] containsObject:url.scheme.lowercaseString ?: @""] && _onOpen) _onOpen(url);
  } else if (request) {
    RunInspectorData(_target, command ?: @"", body, ^(id value) { [weakSelf reply:request value:value]; });
  }
}

- (void)copyText:(NSString *)text {
#ifdef PETREL_DEBUG
  if (Headless()) {  // tests : le presse-papiers de l'utilisateur n'est pas touché
    fprintf(stderr, "insp-copie: %s\n", text.UTF8String);
    return;
  }
#endif
  [NSPasteboard.generalPasteboard clearContents];
  [NSPasteboard.generalPasteboard setString:text forType:NSPasteboardTypeString];
}

#ifdef PETREL_DEBUG
- (void)runInInterface:(NSString *)script {
  [_panel evaluateJavaScript:script completionHandler:^(id value, NSError *error) {
    fprintf(stderr, "insp: %s\n", [NSString stringWithFormat:@"%@", error ? error.localizedDescription : value].UTF8String);
  }];
}
#endif

@end
