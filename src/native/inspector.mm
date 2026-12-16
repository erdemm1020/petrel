#import "inspector.h"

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
  }
  return self;
}

- (NSView *)view { return _box; }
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
  [self agent:@"unhighlight" argument:nil done:nil];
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
  static NSString *const kBody =
      @"const marked = document.querySelector('[data-petrel-0]');"
       "if (marked) { marked.removeAttribute('data-petrel-0'); globalThis.$0 = marked; }"
       "const format = v => { try { if (typeof v === 'string') return JSON.stringify(v);"
       "if (v instanceof Element) return v.outerHTML.slice(0, 2000);"
       "if (typeof v === 'function') return String(v).slice(0, 2000);"
       "if (v instanceof Error) return String(v.stack || v);"
       "if (v && typeof v === 'object') return JSON.stringify(v, null, 2) ?? String(v);"
       "return String(v); } catch (e) { return String(v); } };"
       "try { let r = (0, eval)(src); if (r && typeof r.then === 'function') r = await r;"
       "return { ok: true, text: format(r).slice(0, 20000) }; }"
       "catch (e) { return { ok: false, text: String(e) }; }";
  [_target callAsyncJavaScript:kBody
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
    [_target reload];
  } else if ([command isEqualToString:@"close"]) {
    if (_onClose) _onClose();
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
