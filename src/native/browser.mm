#import "browser.h"

#import "websettings.h"

#import "blocker.h"
#import "favicon.h"
#import "downloads.h"
#import "find.h"
#import "inspector.h"
#import "quick.h"
#import "keepass.h"
#import "installer.h"
#import "update.h"
#import "webview.h"
#import "layouts.h"
#import "overlay.h"
#import "palette.h"
#import "windows.h"
#import "memory.h"

using namespace petrel;

namespace {

NSString *const kDefaultTheme = @"aube";
NSString *const kDefaultLayout = @"classic";

bool IsWebScheme(NSString *scheme) {
  static NSSet<NSString *> *const kSchemes =
      [NSSet setWithObjects:@"http", @"https", @"about", @"file", @"blob", @"data", @"javascript", nil];
  return [kSchemes containsObject:scheme];
}

bool IsHTTP(NSURL *url) {
  NSString *scheme = url.scheme.lowercaseString;
  return [scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"];
}

NSString *HTMLEscape(NSString *text) {
  NSString *out = [text stringByReplacingOccurrencesOfString:@"&" withString:@"&amp;"];
  out = [out stringByReplacingOccurrencesOfString:@"<" withString:@"&lt;"];
  out = [out stringByReplacingOccurrencesOfString:@">" withString:@"&gt;"];
  return [out stringByReplacingOccurrencesOfString:@"\"" withString:@"&quot;"];
}

NSString *Hex(NSColor *color) {
  NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: color;
  return [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(rgb.redComponent * 255),
                                    (int)lround(rgb.greenComponent * 255), (int)lround(rgb.blueComponent * 255)];
}

NSString *const kErrorPage =
    @"<!doctype html><meta charset=utf-8><meta name=viewport content='width=device-width'><title>Erreur</title>"
     "<style>:root{color-scheme:{{SCHEME}}}"
     "body{background:{{BG}};color:{{FG}};font:15px -apple-system,system-ui,sans-serif;max-width:34em;"
     "margin:18vh auto;padding:0 1.5em}"
     "h1{font-weight:300;font-size:1.7em}code{word-break:break-all;color:{{DIM}}}"
     "a{color:{{ACCENT}};text-decoration:none;font-weight:600}</style>"
     "<h1>Impossible d’ouvrir la page</h1><p><code>{{URL}}</code></p><p>{{MESSAGE}}</p>{{RETRY}}";

// `window.print()` n'ouvre rien dans une WKWebView : la page demande, Petrel imprime.
WKUserScript *PrintScript() {
  return [[WKUserScript alloc]
        initWithSource:@"window.print = () => window.webkit.messageHandlers.petrelPrint.postMessage('');"
         injectionTime:WKUserScriptInjectionTimeAtDocumentStart
      forMainFrameOnly:YES];
}

}  // namespace

// Vue racine : prévient le navigateur quand sa taille change.
@interface PRootView : PFlippedView
@property(nonatomic, copy) void (^onResize)(void);
@end

@implementation PRootView
- (void)setFrameSize:(NSSize)size {
  [super setFrameSize:size];
  if (_onResize) _onResize();
}
@end

@implementation PBrowser {
  NSWindow *_window;
  PRootView *_root;
  PGradientView *_background;
  PPassthroughView *_chromeHost;
  PFlippedView *_webCard;
  PToast *_toast;
  PFindBar *_find;
  id _monitor;        // clics et touches de cette fenêtre
  id _screenObserver;

  NSMutableArray<PTab *> *_tabs;
  PTab *_selected;
  NSMutableArray<NSURL *> *_closed;

  PLayout *_layout;
  NSString *_layoutIdentifier;
  PTheme *_theme;
  PTab *_lastPublic;                       // dernier onglet non privé choisi (pour la session)

  PPalette *_palette;
  POverlay *_overlay;
  __weak PTab *_childOf, *_lastChild;  // pour ranger à la suite les onglets ouverts depuis le même
  NSTimer *_sweepTimer;
  PDownloadsPanel *_downloadsPanel;
  PInspector *_inspector;
  CGFloat _inspectorHeight;  // 0 : la proportion par défaut
  CGFloat _inspectorWidth;   // ancré à droite, même règle
  PQuickSettings *_quick;
  PKeePass *_keepass;
  NSDate *_lastPagePrint;
}

#pragma mark - Accesseurs

- (NSWindow *)window { return _window; }
- (NSView *)root { return _root; }
- (NSArray<PTab *> *)tabs { return _tabs; }
- (PTab *)selected { return _selected; }
- (PTheme *)theme { return _theme; }
- (NSString *)layoutIdentifier { return _layoutIdentifier; }

#pragma mark - Démarrage

// `lines` : les onglets à rouvrir (aucune : une page d'accueil). `beside` : la fenêtre à côté de laquelle se poser.
- (void)openWithSession:(NSArray<NSString *> *)lines
                 active:(NSInteger)active
                 launch:(int)launch
                  first:(BOOL)first
                 beside:(NSWindow *)beside {
  ReloadStyle();
  _tabs = [NSMutableArray array];
  _closed = [NSMutableArray array];
  _theme = [PTheme themeWithIdentifier:Setting(@"theme") ?: kDefaultTheme];
  _layoutIdentifier = kDefaultLayout;
  NSString *savedLayout = Setting(@"layout");
  for (NSDictionary *entry in PLayout.catalog) {
    if ([entry[@"id"] isEqualToString:savedLayout]) _layoutIdentifier = savedLayout;
  }

  [self buildWindow];
  if (first) {
    if (!Headless()) _window.frameAutosaveName = @"PetrelMainWindow";  // la taille retenue est la sienne
  } else if (beside) {  // même taille, un peu décalée : on voit les deux
    [_window setFrame:NSOffsetRect(beside.frame, 26, -26) display:NO];
  }
  [self restoreSession:lines active:active launch:launch];

  _layout = [PLayout layoutWithIdentifier:_layoutIdentifier browser:self];
  [_layout installIn:_chromeHost];
  [self applyThemeEverywhere];
  [self relayoutAnimated:NO];

  _palette = [[PPalette alloc] initWithBrowser:self];
  [self presentWindow];
  [self focusPage];

  __weak PBrowser *weakSelf = self;
  _sweepTimer = [NSTimer scheduledTimerWithTimeInterval:60 repeats:YES block:^(NSTimer *timer) {
    [weakSelf sweepInactiveTabs];
    petrel_history_flush();  // sans effet s'il n'y a rien de nouveau
  }];

  if (!first) return;  // annonces et tutoriel : une seule fois
  if (launch >= 1) {
    BOOL looping = launch >= 2;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.7 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [weakSelf toast:looping ? @"Petrel s’est arrêté plusieurs fois : tes onglets sont là, sans rechargement"
                              : @"Petrel s’est arrêté brutalement : ta session est restaurée"
               symbol:@"arrow.counterclockwise"
                  top:NO
               action:nil];
    });
  }
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4.0 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [weakSelf autoCheckForUpdates];
  });

  if (![Setting(@"onboarded") isEqualToString:@"1"]) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.4 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [weakSelf showTutorial:nil];
    });
  }
}

- (void)presentWindow {
  if (!Headless()) [_window makeKeyAndOrderFront:nil];  // fantôme : la fenêtre existe mais n'est jamais affichée
}

- (void)buildWindow {
  _window = [[NSWindow alloc]
      initWithContentRect:NSMakeRect(0, 0, 1280, 820)
                styleMask:NSWindowStyleMaskTitled | NSWindowStyleMaskClosable | NSWindowStyleMaskMiniaturizable |
                          NSWindowStyleMaskResizable | NSWindowStyleMaskFullSizeContentView
                  backing:NSBackingStoreBuffered
                    defer:NO];
  _window.releasedWhenClosed = NO;
  _window.titlebarAppearsTransparent = YES;
  _window.titleVisibility = NSWindowTitleHidden;
  // AppKit ne déplace jamais la fenêtre : il le ferait aussi depuis le titre ou l'icône d'un onglet.
  // Nous le demandons nous-mêmes, sur les seules parties vides (filterEvent:).
  _window.movable = NO;
  _window.delegate = self;
  [_window center];
  // Une fenêtre fixe pour AppKit n'est pas ramenée quand son écran disparaît.
  __weak NSWindow *weakWindow = _window;
  _screenObserver = [NSNotificationCenter.defaultCenter addObserverForName:NSApplicationDidChangeScreenParametersNotification
                                                  object:nil
                                                   queue:NSOperationQueue.mainQueue
                                              usingBlock:^(NSNotification *note) {
    if (!weakWindow.screen) [weakWindow center];
  }];
  __weak PBrowser *weakTitle = self;
  _monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskLeftMouseDown | NSEventMaskKeyDown
                                        handler:^NSEvent *(NSEvent *event) {
    return [weakTitle filterEvent:event];
  }];

  _root = [[PRootView alloc] initWithFrame:NSMakeRect(0, 0, 1280, 820)];
  _root.wantsLayer = YES;
  _window.contentView = _root;

  _background = [[PGradientView alloc] initWithFrame:_root.bounds];
  _webCard = [[PFlippedView alloc] initWithFrame:_root.bounds];
  _webCard.wantsLayer = YES;
  _webCard.layer.masksToBounds = YES;
  _chromeHost = [[PPassthroughView alloc] initWithFrame:_root.bounds];
  _toast = [[PToast alloc] init];
  _find = [[PFindBar alloc] initWithFrame:NSMakeRect(0, 0, PFindBar.preferredSize.width, PFindBar.preferredSize.height)];
  __weak PBrowser *weakFind = self;
  _find.onSearch = ^(NSString *query, BOOL backwards, BOOL fresh) { [weakFind searchPage:query backwards:backwards fresh:fresh]; };
  _find.onClose = ^{ [weakFind closeFind]; };
  _downloadsPanel = [[PDownloadsPanel alloc] initWithCenter:PWindows.shared.downloads];
  _downloadsPanel.onClose = ^{ [weakFind toggleDownloads:nil]; };
  for (NSView *view in @[ _background, _webCard, _chromeHost ]) [_root addSubview:view];
  _inspector = [[PInspector alloc] init];
  _inspector.onClose = ^{ [weakFind closeInspector]; };
  _inspector.onResize = ^(CGFloat delta, BOOL done) { [weakFind resizeInspector:delta done:done]; };
  _inspector.onLayout = ^{ [weakFind relayoutAnimated:YES]; };
  _inspector.onOpen = ^(NSURL *url) { [weakFind openTab:url select:YES]; };
  _inspectorHeight = Setting(@"inspector.height").doubleValue;
  _inspectorWidth = Setting(@"inspector.width").doubleValue;

  __weak PBrowser *weakSelf = self;
  _root.onResize = ^{ [weakSelf relayoutAnimated:NO]; };
}

#pragma mark - Session

- (void)restoreSession:(NSArray<NSString *> *)lines active:(NSInteger)active launch:(int)launch {
  for (NSString *line in lines) {
    if (line.length == 0) continue;
    // adresse \t titre [\t pin]
    NSArray<NSString *> *fields = [line componentsSeparatedByString:@"\t"];
    NSString *address = fields[0];
    NSString *title = fields.count > 1 ? fields[1] : @"";
    NSURL *url = address.length ? [NSURL URLWithString:address] : nil;
    if (address.length && !(url && IsWebScheme(url.scheme.lowercaseString))) continue;
    PTab *restored = [[PTab alloc] initWithURL:url title:title];
    restored.delegate = self;
    restored.pinned = fields.count > 2 && [fields[2] isEqualToString:@"pin"];
    [_tabs addObject:restored];
  }
  if (_tabs.count == 0) {
    PTab *fresh = [[PTab alloc] initWithURL:nil title:nil];
    fresh.delegate = self;
    [_tabs addObject:fresh];
  }
  _selected = _tabs[(NSUInteger)MAX(0, MIN(active, (NSInteger)_tabs.count - 1))];
  if (launch >= 2) {
    // Plusieurs plantages de suite : les onglets restent là, endormis, mais aucune page ne se charge
    // d'elle-même. Un onglet vide prend la main.
    PTab *fresh = [[PTab alloc] initWithURL:nil title:nil];
    fresh.delegate = self;
    [_tabs addObject:fresh];
    _selected = fresh;
  }
  _lastPublic = _selected;
  [self mount:_selected animatedFrom:nil];
}

- (NSArray<NSString *> *)sessionLines:(NSUInteger *)active {
  NSMutableArray<NSString *> *lines = [NSMutableArray array];
  NSUInteger index = 0, position = 0;
  for (PTab *tab in _tabs) {
    if (tab.isPrivate) continue;  // les onglets privés ne laissent aucune trace
    if (tab == (_selected.isPrivate ? _lastPublic : _selected)) index = position;
    position++;
    NSString *address = tab.showsStartPage ? @"" : (tab.url.absoluteString ?: @"");
    NSString *title = [[tab.title ?: @"" stringByReplacingOccurrencesOfString:@"\t" withString:@" "]
        stringByReplacingOccurrencesOfString:@"\n"
                                  withString:@" "];
    [lines addObject:[NSString stringWithFormat:@"%@\t%@%@", address, title, tab.pinned ? @"\tpin" : @""]];
  }
  *active = index;
  return lines;
}

- (void)scheduleSave {
  [PWindows.shared scheduleSave];
}

#pragma mark - Fenêtre

- (void)newWindow:(id)sender {
  [PWindows.shared openWindow];
}

- (void)closeWindow:(id)sender {
  [_window close];
}

- (void)windowDidBecomeKey:(NSNotification *)note {
  PWindows.shared.current = self;
}

- (void)windowWillClose:(NSNotification *)note {
  [PWindows.shared windowClosed:self];
}

// La fenêtre ne reviendra pas : rien ne doit continuer à jouer ni la garder en mémoire.
- (void)tearDown {
  [_sweepTimer invalidate];
  if (_monitor) [NSEvent removeMonitor:_monitor];
  if (_screenObserver) [NSNotificationCenter.defaultCenter removeObserver:_screenObserver];
  [_quick dismiss];
  [_palette dismiss];
  [_overlay dismissAnimated:NO];
  [_inspector close];
  for (PTab *tab in _tabs) [tab discard];
  [_webCard.subviews makeObjectsPerformSelector:@selector(removeFromSuperview)];
  [_layout uninstall];
  _window.delegate = nil;
}

- (NSArray<NSURL *> *)reopenableURLs {
  NSMutableArray<NSURL *> *urls = [_closed mutableCopy];
  for (PTab *tab in _tabs) {
    if (tab.url && !tab.showsStartPage && !tab.isPrivate) [urls addObject:tab.url];
  }
  return urls;
}

- (void)adoptClosed:(NSArray<NSURL *> *)urls {
  [_closed addObjectsFromArray:urls];
  while (_closed.count > 20) [_closed removeObjectAtIndex:0];
}

- (BOOL)hasPrivateTab {
  for (PTab *tab in _tabs) {
    if (tab.isPrivate) return YES;
  }
  return NO;
}

#ifdef PETREL_DEBUG
- (void)dealloc {
  fputs("fenetre liberee\n", stderr);
}
#endif

#pragma mark - Vues web

- (WKWebView *)makeWebWithConfiguration:(WKWebViewConfiguration *)configuration {
  // Un gestionnaire de contenu par vue : le bloqueur se règle page par page.
  WKUserContentController *content = [[WKUserContentController alloc] init];
  [content addUserScript:PrintScript()];
  // Pas `self` : ce relais est retenu fortement, et garderait en mémoire une fenêtre fermée.
  [content addScriptMessageHandler:PWindows.shared name:@"petrelPrint"];
  configuration.userContentController = content;
  ApplyConfigurationSettings(configuration);
  PWebView *web = [[PWebView alloc] initWithFrame:_webCard.bounds configuration:configuration];
  __weak PBrowser *weakSelf = self;
  __weak PWebView *weakWeb = web;
  web.onInspect = ^(NSPoint point) { [weakSelf inspectWeb:weakWeb at:point]; };
  web.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
  web.navigationDelegate = self;
  web.UIDelegate = self;
  ApplyWebSettings(web);
  return web;
}

- (void)loadStartPage:(PTab *)tab {
  tab.showsStartPage = YES;
  tab.failedURL = nil;
  if ([tab.internalPage isEqualToString:@"history"]) {
    [self loadHistoryPage:tab query:tab.internalQuery ?: @""];
    return;
  }
  if (!tab.isPrivate && [Setting(@"newtab.page") isEqualToString:@"blank"]) {  // « Nouvel onglet montre : rien »
    [tab.web loadHTMLString:@"<!doctype html><meta name=color-scheme content='light dark'>" baseURL:nil];
    return;
  }
  [tab.web loadHTMLString:[_theme startPageHTMLPrivate:tab.isPrivate] baseURL:nil];
}

- (WKWebViewConfiguration *)configurationFor:(PTab *)tab {
  return tab.isPrivate ? PWindows.shared.privateConfig : PWindows.shared.config;
}

// Crée la vue web d'un onglet endormi. `load` : lui faire charger sa dernière page.
- (void)wake:(PTab *)tab load:(BOOL)load {
  if (tab.web) return;
  id state = tab.savedState;
  [tab attachWeb:[self makeWebWithConfiguration:[self configurationFor:tab]]];
  [PWindows.shared.blocker applyTo:tab.web.configuration.userContentController url:tab.url];
  if (!load) return;
  if (tab.showsStartPage) {
    [self loadStartPage:tab];
  } else if (state) {
    tab.web.interactionState = state;
  } else if (tab.url) {
    [tab.web loadRequest:[NSURLRequest requestWithURL:tab.url]];
  } else {
    [self loadStartPage:tab];
  }
}

- (void)mount:(PTab *)tab animatedFrom:(PTab *)old {
  [self wake:tab load:YES];
  WKWebView *incoming = tab.web;
  incoming.frame = _webCard.bounds;
  BOOL fade = old.web != nil && old.web != incoming;
  incoming.alphaValue = fade ? 0 : 1;
  [_webCard addSubview:incoming];
  [_inspector follow:incoming];
  if (!fade) {
    [self pruneWebViews];
    return;
  }
  Animate(0.22, ^{ incoming.animator.alphaValue = 1; }, ^{ [self pruneWebViews]; });
}

- (void)pruneWebViews {
  for (NSView *view in [_webCard.subviews copy]) {
    if (view != _selected.web) [view removeFromSuperview];
  }
  _selected.web.alphaValue = 1;
}

- (void)sweepInactiveTabs {
  NSInteger minutes = [(Setting(@"discard.minutes") ?: @"5") integerValue];
  if (minutes <= 0) return;
  NSDate *limit = [NSDate dateWithTimeIntervalSinceNow:-minutes * 60.0];
  for (PTab *tab in [_tabs copy]) {
    if ([tab.lastActive compare:limit] == NSOrderedDescending) continue;
    [self discardIfQuiet:tab done:nil];
  }
}

- (void)discardIfQuiet:(PTab *)tab done:(void (^)(BOOL slept))done {
  if (tab == _selected || !tab.web || tab.loading || tab.web.cameraCaptureState != WKMediaCaptureStateNone ||
      tab.web.microphoneCaptureState != WKMediaCaptureStateNone) {
    if (done) done(NO);
    return;
  }
  __weak PBrowser *weakSelf = self;
  [tab.web requestMediaPlaybackStateWithCompletionHandler:^(WKMediaPlaybackState state) {
    BOOL sleep = state != WKMediaPlaybackStatePlaying && tab != weakSelf.selected;
    if (sleep) [tab discard];
    if (done) done(sleep);
  }];
}

- (void)sleepOtherTabs:(id)sender {
  __weak PBrowser *weakSelf = self;
  [PWindows.shared sleepOthers:^(NSUInteger count, uint64_t freed) {
    NSString *text = @"Aucun onglet à endormir";
    if (count) {
      text = count == 1 ? @"1 onglet endormi" : [NSString stringWithFormat:@"%lu onglets endormis", (unsigned long)count];
      if (freed) text = [text stringByAppendingFormat:@" · environ %@ libérés", MemoryLabel(freed)];
    }
    [weakSelf toast:text symbol:@"moon.zzz" top:NO action:nil];
    [weakSelf memoryChanged];
  }];
}

- (PTab *)tabForWebView:(WKWebView *)web {
  for (PTab *tab in _tabs) {
    if (tab.web == web) return tab;
  }
  return nil;
}

#pragma mark - Onglets

- (PTab *)openTab:(NSURL *)url select:(BOOL)select {
  return [self openTab:url private:NO select:select];
}

- (PTab *)openTab:(NSURL *)url private:(BOOL)priv select:(BOOL)select {
  PTab *tab = [[PTab alloc] initWithURL:url title:nil];
  tab.isPrivate = priv;
  tab.delegate = self;
  NSUInteger at = _tabs.count;
  if ([Setting(@"tabs.position") isEqualToString:@"next"] && _selected && [_tabs containsObject:_selected]) {
    // Après l'onglet regardé, et après ceux qu'il a déjà ouverts : leur ordre est gardé.
    PTab *after = _childOf == _selected && _lastChild && [_tabs containsObject:_lastChild] ? _lastChild : _selected;
    at = MAX([_tabs indexOfObject:after] + 1, [self pinnedCount]);
    _childOf = _selected;
    _lastChild = tab;
  }
  [_tabs insertObject:tab atIndex:at];
  [_layout tabsChanged:YES];
  [self relayoutAnimated:YES];
  if (select) [self selectTab:tab];
  [self scheduleSave];
  return tab;
}

// Un lien ouvert à côté : l'onglet charge tout de suite, et reste privé si la page l'était.
- (void)openLink:(NSURLRequest *)request from:(WKWebView *)web select:(BOOL)select {
  PTab *tab = [self openTab:request.URL private:[self tabForWebView:web].isPrivate select:NO];
  [self wake:tab load:NO];
  [tab.web loadRequest:request];  // la requête d'origine : le site reçoit son « Referer »
  if (select) [self selectTab:tab];
}

- (void)selectTab:(PTab *)tab {
  if (!tab || ![_tabs containsObject:tab]) return;
  if (tab == _selected) {
    [self focusPage];
    return;
  }
  [self closeFind];
  _childOf = nil;  // on a changé d'onglet : la suite reprend juste après celui qu'on regarde
  PTab *old = _selected;
  old.lastActive = NSDate.date;
  tab.lastActive = NSDate.date;
  _selected = tab;
  if (!tab.isPrivate) _lastPublic = tab;
  [self mount:tab animatedFrom:old];
  [_layout selectionChanged];
  _window.title = tab.displayTitle;
  [self scheduleSave];
  [self focusPage];
}

- (void)closeTab:(PTab *)tab {
  NSUInteger index = [_tabs indexOfObject:tab];
  if (index == NSNotFound) return;
  if (tab.url && !tab.showsStartPage && !tab.isPrivate) {  // un onglet privé ne se rouvre pas
    [_closed addObject:tab.url];
    if (_closed.count > 20) [_closed removeObjectAtIndex:0];
  }
  BOOL wasSelected = (tab == _selected);
  [_tabs removeObjectAtIndex:index];
  [tab discard];
  if (tab == _lastPublic) _lastPublic = nil;
  if (tab.isPrivate) [PWindows.shared dropPrivateIfUnused];
  if (_tabs.count == 0) {  // dernier onglet : on ferme la fenêtre ; si c'était la seule, la session repart à neuf
    if ([Setting(@"tabs.lastClose") isEqualToString:@"keep"]) {  // ou un onglet neuf le remplace
      _selected = nil;
      [self newTab:nil];
    } else {
      [_window close];
    }
    return;
  }
  [_layout tabsChanged:YES];
  if (wasSelected) {
    _selected = nil;
    [self selectTab:_tabs[MIN(index, _tabs.count - 1)]];
  }
  [self relayoutAnimated:YES];
  [self scheduleSave];
}

- (void)openURLs:(NSArray<NSURL *> *)urls {
  for (NSURL *url in urls) {
    if (IsWebScheme(url.scheme.lowercaseString)) [self openTab:url select:YES];
  }
  [self presentWindow];
}

- (void)newTab:(id)sender {
  NSURL *home = [Setting(@"newtab.page") isEqualToString:@"home"] ? HomeURL() : nil;
  [self openTab:home select:YES];
}

- (void)goHome:(id)sender {
  NSURL *home = HomeURL();
  if (home) {
    [self navigateInput:home.absoluteString];
  } else {
    [self toast:@"Choisis ta page d’accueil : Réglages > Onglets" symbol:@"house" top:NO action:nil];
  }
}

// Un réglage vient de changer : les vues ouvertes suivent sans attendre.
- (void)settingChanged:(NSString *)key {
  BOOL startPage = !key.length || [key hasPrefix:@"search."] || [key hasPrefix:@"newtab."];
  for (PTab *tab in _tabs) {
    if (!tab.web) continue;
    ApplyWebSettings(tab.web);
    if (startPage && tab.showsStartPage && !tab.internalPage) [self loadStartPage:tab];
  }
  if (!key.length || [key hasPrefix:@"inspector."]) [_inspector reloadDockSetting];
  [self refreshFavorites];
}

- (void)newPrivateTab:(id)sender {
  [self openTab:nil private:YES select:YES];
}

- (void)closeCurrentTab:(id)sender {
  if (_overlay.superview) return;
  if (_selected.pinned) {
    [self putAsidePinned:_selected];
  } else if (_selected) {
    [self closeTab:_selected];
  }
}

// ⌘W sur un onglet épinglé ne le perd pas : il s'endort et un autre onglet prend la main.
- (void)putAsidePinned:(PTab *)tab {
  PTab *next = nil;
  for (PTab *other in _tabs) {
    if (!other.pinned) {
      next = other;
      break;
    }
  }
  if (next) {
    [self selectTab:next];
  } else {
    [self openTab:nil select:YES];
  }
  [tab discard];
}

- (NSUInteger)pinnedCount {
  NSUInteger count = 0;
  for (PTab *tab in _tabs) count += tab.pinned;
  return count;
}

// Épingler place l'onglet à la fin des épinglés ; détacher le remet juste après eux.
- (void)togglePin:(PTab *)tab {
  if (!tab || tab.isPrivate || ![_tabs containsObject:tab]) return;
  [_tabs removeObject:tab];
  tab.pinned = !tab.pinned;
  [_tabs insertObject:tab atIndex:[self pinnedCount]];
  [_layout tabsChanged:YES];
  [_layout tabUpdated:tab];
  [self relayoutAnimated:YES];
  [self scheduleSave];
}

- (void)togglePinCurrent:(id)sender { [self togglePin:_selected]; }

- (void)reopenClosedTab:(id)sender {
  NSURL *url = _closed.lastObject;
  if (!url) return;
  [_closed removeLastObject];
  [self openTab:url select:YES];
}

- (void)stepTab:(NSInteger)delta {
  if (_tabs.count < 2) return;
  NSInteger index = (NSInteger)[_tabs indexOfObject:_selected];
  NSInteger count = (NSInteger)_tabs.count;
  [self selectTab:_tabs[(NSUInteger)((index + delta + count) % count)]];
}

- (void)nextTab:(id)sender { [self stepTab:1]; }
- (void)previousTab:(id)sender { [self stepTab:-1]; }

- (void)selectTabByNumber:(NSMenuItem *)sender {
  NSInteger number = sender.tag;
  if (number < 1 || _tabs.count == 0) return;
  NSUInteger index = number == 9 ? _tabs.count - 1 : MIN((NSUInteger)number - 1, _tabs.count - 1);
  [self selectTab:_tabs[index]];
}

#pragma mark - PTabListHost

- (NSArray<PTab *> *)tabsForList { return _tabs; }
- (PTab *)selectedTabForList { return _selected; }
- (void)tabList:(id)list selectTab:(PTab *)tab { [self selectTab:tab]; }
- (void)tabList:(id)list closeTab:(PTab *)tab {
  if (!tab.pinned) [self closeTab:tab];  // le clic molette ne ferme pas un épinglé
}
- (void)tabList:(id)list togglePin:(PTab *)tab { [self togglePin:tab]; }

- (void)tabList:(id)list moveTab:(PTab *)tab toIndex:(NSUInteger)index {
  NSUInteger from = [_tabs indexOfObject:tab];
  if (from == NSNotFound || index >= _tabs.count || from == index) return;
  if (tab.pinned != (index < [self pinnedCount])) return;
  [_tabs removeObjectAtIndex:from];
  [_tabs insertObject:tab atIndex:index];
  [_layout tabsChanged:YES];
  [self scheduleSave];
}

- (void)tabList:(id)list closeOthers:(PTab *)keep {
  for (PTab *tab in [_tabs copy]) {
    if (tab != keep && !tab.pinned) [self closeTab:tab];
  }
  [self selectTab:keep];
}

#pragma mark - PTabDelegate

- (void)tabDidChange:(PTab *)tab {
  [_layout tabUpdated:tab];
  if (tab == _selected) _window.title = tab.displayTitle;
  [self scheduleSave];
}

#pragma mark - Navigation

- (void)navigateInput:(NSString *)text {
  NSURL *url = Resolve(text);
  if (!url || !_selected) {
    Beep();
    return;
  }
  [self wake:_selected load:NO];
  _selected.failedURL = nil;
  [_selected.web loadRequest:[NSURLRequest requestWithURL:url]];
  [self mount:_selected animatedFrom:nil];
  [self focusPage];
}

- (void)focusPage {
  PTab *tab = _selected;
  dispatch_async(dispatch_get_main_queue(), ^{
    if (tab.web && tab == self->_selected) [self->_window makeFirstResponder:tab.web];
  });
}

- (void)goBack:(id)sender { [_selected.web goBack]; }
- (void)goForward:(id)sender { [_selected.web goForward]; }

- (void)reloadPage:(id)sender {
  PTab *tab = _selected;
  if (!tab) return;
  if (tab.failedURL && [tab.web.URL isEqual:tab.failedURL]) {
    NSURL *url = tab.failedURL;
    tab.failedURL = nil;
    [tab.web loadRequest:[NSURLRequest requestWithURL:url]];
  } else if (tab.showsStartPage) {
    [self loadStartPage:tab];
  } else {
    [tab.web reload];
  }
}

- (void)reloadOrStop:(id)sender {
  if (_selected.loading) {
    [_selected.web stopLoading];
  } else {
    [self reloadPage:sender];
  }
}

- (void)focusAddress:(id)sender { [_layout focusAddress]; }

#pragma mark - Mises à jour

// Résultat d'une vérification. `silent` : ne rien dire sauf s'il y a du nouveau.
- (void)finishUpdateCheck:(NSString *)json silent:(BOOL)silent {
  NSString *verdict = json ? Own(petrel_update_check(json.UTF8String)) : nil;
  NSArray<NSString *> *parts = [verdict componentsSeparatedByString:@"\t"];
  NSString *version = Own(petrel_version());
  if (!verdict) {
    if (!silent) [self toast:@"Vérification impossible : pas de réponse de GitHub" symbol:@"wifi.slash" top:NO action:nil];
    return;
  }
  SetSetting(@"update.checked", [NSString stringWithFormat:@"%ld", (long)NSDate.date.timeIntervalSince1970]);
  if ([parts[0] isEqualToString:@"available"] && parts.count == 3) {
    SetSetting(@"update.available", [NSString stringWithFormat:@"%@\t%@", parts[1], parts[2]]);
    NSURL *page = [NSURL URLWithString:parts[2]];
    NSString *latest = parts[1];
    __weak PBrowser *weakSelf = self;
    [self toast:[NSString stringWithFormat:@"Petrel %@ est disponible (tu as la %@)", latest, version]
         symbol:@"arrow.down.app"
            top:NO
         action:^{ if (page) [weakSelf offerUpdate:latest page:page]; }];
  } else if ([parts[0] isEqualToString:@"current"]) {
    SetSetting(@"update.available", @"");
    if (!silent) {
      [self toast:[NSString stringWithFormat:@"Petrel est à jour (version %@)", version] symbol:@"checkmark.circle" top:NO action:nil];
    }
  } else if (!silent) {
    [self toast:@"Réponse de GitHub illisible" symbol:@"exclamationmark.triangle" top:NO action:nil];
  }
}

// Menu « Rechercher des mises à jour… » : s'il y en a une déjà connue, la propose.
- (void)checkForUpdates:(id)sender {
  NSArray<NSString *> *known = PKnownUpdate();
  NSURL *page = known ? [NSURL URLWithString:known[1]] : nil;
  if (page) {
    [self offerUpdate:known[0] page:page];
    return;
  }
  [self toast:@"Recherche de mises à jour…" symbol:@"arrow.triangle.2.circlepath" top:NO action:nil];
  __weak PBrowser *weakSelf = self;
  PFetchLatestRelease(^(NSString *json) { [weakSelf finishUpdateCheck:json silent:NO]; });
}

- (void)offerUpdate:(NSString *)version page:(NSURL *)page {
  if (PWindows.shared.installing) return;
  if (!PCanInstallUpdate()) {
    [self openTab:page select:YES];
    return;
  }
  NSMutableString *detail = [NSMutableString
      stringWithString:@"Petrel télécharge la version, vérifie sa signature, se remplace puis se relance. "
                        "Tes onglets reviennent."];
  if (PWindows.shared.downloads.activeCount) [detail appendString:@"\n\nLes téléchargements en cours seront interrompus."];
  for (PBrowser *browser in PWindows.shared.all) {
    if (!browser.hasPrivateTab) continue;
    [detail appendString:@"\n\nLes onglets privés seront fermés."];
    break;
  }
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Installer Petrel %@ ?", version];
  alert.informativeText = detail;
  [alert addButtonWithTitle:@"Installer et relancer"];
  [alert addButtonWithTitle:@"Voir les nouveautés"];
  [alert addButtonWithTitle:@"Annuler"];
  NSModalResponse answer = RunAlert(alert);
  if (answer == NSAlertSecondButtonReturn) [self openTab:page select:YES];
  if (answer == NSAlertFirstButtonReturn) [self installUpdate:version page:page];
}

- (void)installUpdate:(NSString *)version page:(NSURL *)page {
  PWindows.shared.installing = YES;
  [self toast:[NSString stringWithFormat:@"Téléchargement de Petrel %@…", version]
       symbol:@"arrow.down.circle"
          top:NO
       action:nil];
  __weak PBrowser *weakSelf = self;
  PInstallUpdate(version, ^(NSString *error) {
    PBrowser *self = weakSelf;
    if (!self) return;
    PWindows.shared.installing = NO;
#ifdef PETREL_DEBUG
    fprintf(stderr, "maj: %s\n", error ? error.UTF8String : "installée");
#endif
    if (error) {
      [self toast:[NSString stringWithFormat:@"Mise à jour impossible : %@", error]
           symbol:@"exclamationmark.triangle"
              top:NO
           action:^{ [weakSelf openTab:page select:YES]; }];
      return;
    }
    SetSetting(@"update.available", @"");
    if (Headless()) return;  // en test invisible, rien ne doit se rouvrir
    PRelaunchAfterExit();
    PWindows.shared.relaunching = YES;
    [NSApp terminate:nil];
  });
}

// Au démarrage : au plus une fois par jour, et seulement si le réglage est actif.
- (void)autoCheckForUpdates {
  BOOL on = ![Setting(@"update.auto") isEqualToString:@"0"];
  NSString *last = Setting(@"update.checked");
  if (!petrel_update_due(last.length ? last.longLongValue : -1, on ? 1 : 0)) return;
  __weak PBrowser *weakSelf = self;
  PFetchLatestRelease(^(NSString *json) { [weakSelf finishUpdateCheck:json silent:YES]; });
}

#pragma mark - Historique

// L'historique s'ouvre dans un onglet à lui (un onglet vide est réutilisé).
- (void)showHistory:(id)sender {
  PTab *tab = _selected;
  BOOL reusable = tab && tab.showsStartPage && !tab.url && !tab.isPrivate && !tab.internalPage;
  if (!reusable) tab = [self openTab:nil private:NO select:NO];
  tab.internalPage = @"history";
  tab.internalQuery = @"";
  if (tab.web) {
    [self loadHistoryPage:tab query:@""];
  }
  [self selectTab:tab];
  [_layout tabUpdated:tab];
}

- (void)loadHistoryPage:(PTab *)tab query:(NSString *)query {
  tab.showsStartPage = YES;
  tab.internalPage = @"history";
  tab.internalQuery = query;
  tab.failedURL = nil;
  [tab.web loadHTMLString:[_theme historyHTMLQuery:query] baseURL:nil];
}

// Liens `petrel://history…` de la page d'historique : recherche, retrait d'une page ou d'un site.
// Seule la page d'historique elle-même (document local, pas une page web) a ce droit.
- (void)handleHistoryURL:(NSURL *)url from:(WKFrameInfo *)source in:(WKWebView *)web {
  PTab *tab = [self tabForWebView:web];
  NSURL *origin = source.request.URL;
  // Notre page est un document chargé depuis du texte (about:blank), jamais une page http(s) ni un fichier.
  BOOL local = source.isMainFrame && (!origin || [origin.scheme.lowercaseString isEqualToString:@"about"]);
  if (!tab || !local || ![tab.internalPage isEqualToString:@"history"]) return;

  NSString *action = url.path.length > 1 ? [url.path substringFromIndex:1] : @"";
  NSString *query = tab.internalQuery ?: @"";
  for (NSURLQueryItem *item in [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].queryItems) {
    NSString *value = item.value ?: @"";
    if ([item.name isEqualToString:@"q"] && action.length == 0) {
      query = [value stringByReplacingOccurrencesOfString:@"+" withString:@" "];
    } else if ([item.name isEqualToString:@"u"] && [action isEqualToString:@"delete"]) {
      petrel_history_remove(value.UTF8String);
    } else if ([item.name isEqualToString:@"h"] && [action isEqualToString:@"site"]) {
      petrel_history_remove_host(value.UTF8String);
    }
  }
  if ([action isEqualToString:@"clear"]) [self clearHistory:nil];
  [self loadHistoryPage:tab query:query];
}

#pragma mark - Favoris

- (void)toggleFavorite:(id)sender {
  PTab *tab = _selected;
  NSString *url = tab.url.absoluteString;
  if (!tab || tab.showsStartPage || !url.length) return;
  if (tab.isPrivate) {  // un favori s'écrit sur le disque : pas en navigation privée
    [self toast:@"Pas de favoris en navigation privée" symbol:@"eye.slash" top:NO action:nil];
    return;
  }
  int result = petrel_bookmark_toggle(url.UTF8String, tab.displayTitle.UTF8String);
  if (result == 1) {
    __weak PBrowser *weakSelf = self;
    NSString *title = tab.displayTitle;
    [self toast:@"Ajouté aux favoris · cliquer pour renommer"
         symbol:@"star.fill"
            top:NO
         action:^{ [weakSelf renameFavorite:url title:title]; }];
  } else if (result == 0) {
    [self toast:@"Retiré des favoris" symbol:@"star" top:NO action:nil];
  } else {
    [self toast:@"Impossible d’ajouter cette page" symbol:@"exclamationmark.triangle" top:NO action:nil];
  }
  [self favoritesDidChange];
}

- (void)renameFavorite:(NSString *)url title:(NSString *)title {
  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 280, 24)];
  field.stringValue = title ?: @"";
  field.placeholderString = Display(url);
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = @"Renommer le favori";
  alert.informativeText = url;
  alert.accessoryView = field;
  [alert addButtonWithTitle:@"Renommer"];
  [alert addButtonWithTitle:@"Annuler"];
  alert.window.initialFirstResponder = field;
#ifdef PETREL_DEBUG
  NSString *answer = NSProcessInfo.processInfo.environment[@"PETREL_ANSWER"];  // tests : la saisie
  if (answer) field.stringValue = answer;
#endif
  if (RunAlert(alert) != NSAlertFirstButtonReturn) return;
  petrel_bookmark_rename(url.UTF8String, field.stringValue.UTF8String);
  [self favoritesDidChange];
}

- (void)openFavorite:(NSString *)url newTab:(BOOL)newTab {
  NSURL *target = [NSURL URLWithString:url];
  if (!target) return;
  if (newTab || !_selected) {
    [self openTab:target select:YES];
  } else {
    [self navigateInput:url];
  }
}

- (void)removeFavorite:(NSString *)url {
  petrel_bookmark_remove(url.UTF8String);
  [self favoritesDidChange];
}

- (void)favoritesIconsChanged {
  [PWindows.shared each:^(PBrowser *browser) { [browser refreshFavoriteIcons]; }];
}

- (void)refreshFavoriteIcons {
  [_layout favoritesChanged];
}

- (void)favoritesDidChange {
  [PWindows.shared each:^(PBrowser *browser) { [browser refreshFavorites]; }];
}

- (void)refreshFavorites {
  [_layout favoritesChanged];
  [self relayoutAnimated:YES];
  if (_selected) [_layout tabUpdated:_selected];  // l'étoile de la barre d'adresse
}

#pragma mark - Bloqueur

- (void)blockerDidChange {
  for (PTab *tab in _tabs) {
    if (tab.web) [PWindows.shared.blocker applyTo:tab.web.configuration.userContentController url:tab.url];
  }
  [_overlay blockerChanged];
  if (_selected) [_layout tabUpdated:_selected];  // le bouclier de la barre d'adresse
}

- (NSString *)blockerStatus { return PWindows.shared.blocker.status; }
- (NSString *)blockerMode { return PWindows.shared.blocker.mode; }
- (void)setBlockerMode:(NSString *)mode { [PWindows.shared.blocker setMode:mode]; }

// Désactive ou réactive le bloqueur sur le site affiché, puis recharge la page.
- (void)toggleBlockerHere:(id)sender {
  PTab *tab = _selected;
  if (!tab || tab.showsStartPage || !IsHTTP(tab.url)) return;
  if ([self.blockerMode isEqualToString:kBlockerOff]) {
    [self toast:@"Le bloqueur est désactivé dans les réglages" symbol:@"shield.slash" top:NO action:nil];
    return;
  }
  int off = petrel_blocker_toggle_site(tab.url.absoluteString.UTF8String);
  if (off < 0) return;
  [self toast:[NSString stringWithFormat:off ? @"Bloqueur désactivé sur %@" : @"Bloqueur réactivé sur %@", tab.host]
       symbol:off ? @"shield.slash" : @"shield.lefthalf.filled"
          top:NO
       action:nil];
  [PWindows.shared each:^(PBrowser *browser) { [browser blockerDidChange]; }];
  [tab.web reload];
}

#pragma mark - Réglages rapides

// Ce que la fenêtre voit avant ses vues. Rend nil quand l'événement est consommé.
- (NSEvent *)filterEvent:(NSEvent *)event {
  if (event.window != _window) return event;
  if (event.type == NSEventTypeKeyDown) {
    if (!_quick.showing || event.keyCode != 53) return event;  // Échap ferme le panneau
    [_quick dismiss];
    return nil;
  }
  if (_quick.showing) {  // un clic ailleurs le ferme ; la roue s'en charge elle-même
    NSView *hit = [_window.contentView.superview hitTest:event.locationInWindow];
    if (![hit isDescendantOf:_quick] && hit != _quick.anchor) [_quick dismiss];
  }
  if (event.type != NSEventTypeLeftMouseDown || ![self emptySpot:event.locationInWindow]) return event;
  // Consommé : AppKit ne doit pas agrandir la fenêtre une seconde fois.
  if (event.clickCount == 2) return [self doubleClickedBar:event] ? nil : event;
  [self dragWindow:event];
  return nil;
}

- (void)toggleQuickSettings:(id)sender {
  if (_quick.showing) {
    [_quick dismiss];
    return;
  }
  if (!_quick) _quick = [[PQuickSettings alloc] initWithBrowser:self];
  [_quick showIn:_root anchor:[sender isKindOfClass:NSView.class] ? sender : nil];
}

#pragma mark - Attraper la fenêtre, double-clic sur la barre

// Le décor seul : les fonds, le châssis et la barre de titre. Jamais un bouton, un onglet, un favori,
// l'adresse, la page ou un panneau, ni le bord qui sert à redimensionner.
- (BOOL)emptySpot:(NSPoint)point {
  static const CGFloat kResizeEdge = 8;
  NSView *frame = _window.contentView.superview;
  if ((_window.styleMask & NSWindowStyleMaskFullScreen) ||
      !NSPointInRect(point, NSInsetRect(frame.bounds, kResizeEdge, kResizeEdge))) {
    return NO;
  }
  NSView *hit = [frame hitTest:point];
  if (hit && hit == _overlay) {
    // Le voile du tutoriel se tire partout ; celui des réglages par le haut seulement, ailleurs un clic les ferme.
    return _overlay.onboarding || NSHeight(frame.bounds) - point.y <= S(40);
  }
  if ([hit isDescendantOf:_root] && hit != _root && ![hit isDescendantOf:_background] &&
      ![hit isDescendantOf:_chromeHost]) {
    return NO;
  }
  for (NSView *view = hit; view && view != frame; view = view.superview) {
    if ([view isKindOfClass:NSButton.class]) return NO;
    if (view != _root && [view isDescendantOf:_root] && !view.mouseDownCanMoveWindow) return NO;
  }
  return YES;
}

- (void)dragWindow:(NSEvent *)event {
#ifdef PETREL_DEBUG
  if (Headless()) {  // tests : rien à déplacer à l'écran
    fputs("glisse la fenetre\n", stderr);
    return;
  }
#endif
  [_window performWindowDragWithEvent:event];
}

// Un double-clic sur une partie vide du haut de la fenêtre fait ce qu'il fait dans les autres
// applications : agrandir (ou réduire, selon Réglages Système > Bureau et Dock).
- (BOOL)doubleClickedBar:(NSEvent *)event {
  static const CGFloat kBarHeight = 90;  // onglets et barre d'adresse
  if (NSHeight(_window.contentView.superview.bounds) - event.locationInWindow.y > S(kBarHeight)) return NO;
  NSString *choice = [NSUserDefaults.standardUserDefaults stringForKey:@"AppleActionOnDoubleClick"];
  if ([choice isEqualToString:@"Minimize"]) {
    [_window miniaturize:nil];
  } else if (![choice isEqualToString:@"None"]) {
    [_window zoom:nil];
  }
  return YES;
}

#pragma mark - Inspecteur

- (void)openInspector {
  if (!_selected.web) return;
  [self closeFind];
  if (!_inspector.open) [_root addSubview:_inspector.view positioned:NSWindowAbove relativeTo:_chromeHost];
  [_inspector openFor:_selected.web theme:_theme];
  [self relayoutAnimated:NO];
}

- (void)closeInspector {
  if (!_inspector.open) return;
  [_inspector close];
  [self relayoutAnimated:NO];
  [self focusPage];
}

- (void)toggleInspector:(id)sender {
  if (_inspector.open) {
    [self closeInspector];
  } else {
    [self openInspector];
  }
}

// La barre d'outils de l'inspecteur se glisse ; la taille choisie est gardée.
- (void)resizeInspector:(CGFloat)delta done:(BOOL)done {
  if (!_inspector.open) return;
  BOOL right = NSHeight(_inspector.view.frame) > NSWidth(_inspector.view.frame) && _inspector.wantsRight;
  CGFloat *chosen = right ? &_inspectorWidth : &_inspectorHeight;
  *chosen = (right ? NSWidth(_inspector.view.frame) : NSHeight(_inspector.view.frame)) - delta;
  [self relayoutAnimated:NO];
  *chosen = right ? NSWidth(_inspector.view.frame) : NSHeight(_inspector.view.frame);  // bornée à la place disponible
  if (done) SetSetting(right ? @"inspector.width" : @"inspector.height", [NSString stringWithFormat:@"%.0f", *chosen]);
}

// L'inspecteur prend le bas ou la droite de la page ; en petite fenêtre, la page garde sa part.
- (NSRect)placeInspector:(NSRect)web {
  BOOL right = _inspector.wantsRight && web.size.width >= 640;
  if (right) {
    CGFloat wanted = _inspectorWidth > 0 ? _inspectorWidth : round(web.size.width * 0.42);
    CGFloat width = MAX(320, MIN(wanted, web.size.width - 320));
    _inspector.view.frame = NSMakeRect(NSMaxX(web) - width, NSMinY(web), width, web.size.height);
    web.size.width -= width + 8;
  } else {
    CGFloat wanted = _inspectorHeight > 0 ? _inspectorHeight : round(web.size.height * 0.45);
    CGFloat floor = MIN(200, round(web.size.height * 0.6));
    CGFloat height = MAX(floor, MIN(wanted, web.size.height - 208));
    _inspector.view.frame = NSMakeRect(NSMinX(web), NSMaxY(web) - height, web.size.width, height);
    web.size.height -= height + 8;
  }
  [_inspector placedRight:right];
  NSSize device = _inspector.deviceSize;  // « Outils » : la page aux dimensions d'un appareil, au milieu
  if (device.width > 0 && device.height > 0) {
    CGFloat width = MIN(device.width, web.size.width), height = MIN(device.height, web.size.height);
    web = NSMakeRect(NSMinX(web) + round((web.size.width - width) / 2),
                     NSMinY(web) + round((web.size.height - height) / 2), width, height);
  }
  return web;
}

// Clic droit « Inspecter l'élément » : le point arrive dans le repère de la vue web.
- (void)inspectWeb:(WKWebView *)web at:(NSPoint)point {
  if (web != _selected.web) return;
  if (!web.flipped) point.y = web.bounds.size.height - point.y;
  [self openInspector];
  [_inspector inspectAt:point];
}

#pragma mark - Impression

- (void)printPage:(id)sender {
  PTab *tab = _selected;
  if (!tab.web || (tab.showsStartPage && !tab.internalPage)) {
    Beep();
    return;
  }
  if (_window.attachedSheet) return;
  NSPrintInfo *info = [NSPrintInfo.sharedPrintInfo copy];
  info.horizontalPagination = NSPrintingPaginationModeFit;
  info.verticallyCentered = NO;
#ifdef PETREL_DEBUG
  if (Headless()) {  // pas de boîte d'impression : un PDF, à l'emplacement donné
    const char *path = getenv("PETREL_PRINT_PDF");
    if (!path) return;
    info.jobDisposition = NSPrintSaveJob;
    info.dictionary[NSPrintJobSavingURL] = [NSURL fileURLWithPath:@(path)];
  }
#endif
  NSPrintOperation *operation = [tab.web printOperationWithPrintInfo:info];
  operation.jobTitle = tab.displayTitle;
  operation.view.frame = tab.web.bounds;  // sans cela, la feuille sort blanche
  if (Headless()) {
    operation.showsPrintPanel = NO;
    operation.showsProgressPanel = NO;
  }
  [operation runOperationModalForWindow:_window delegate:nil didRunSelector:NULL contextInfo:nil];
}

- (void)printRequestedBy:(WKWebView *)web {
  if (web != _selected.web) return;
  // Une page ne peut pas enchaîner les boîtes d'impression.
  if (_lastPagePrint && -_lastPagePrint.timeIntervalSinceNow < 5) return;
  _lastPagePrint = NSDate.date;
  [self printPage:nil];
}

#pragma mark - Recherche dans la page

- (void)findInPage:(id)sender {
  if (!_selected || _selected.showsStartPage) {
    Beep();
    return;
  }
  [_find applyTheme:_theme];
  [_find presentInView:_root];
  [self relayoutAnimated:NO];
}

- (void)findNext:(id)sender { [self stepFind:NO]; }
- (void)findPrevious:(id)sender { [self stepFind:YES]; }

- (void)stepFind:(BOOL)backwards {
  if (!_find.showing) {
    [self findInPage:nil];
    return;
  }
  [self searchPage:_find.query backwards:backwards fresh:NO];
}

- (void)searchPage:(NSString *)query backwards:(BOOL)backwards fresh:(BOOL)fresh {
  WKWebView *web = _selected.web;
  if (!web) return;
  if (query.length == 0) {
    [_find setNotFound:NO];
    [web evaluateJavaScript:@"getSelection().removeAllRanges()" completionHandler:nil];
    return;
  }
  WKFindConfiguration *configuration = [[WKFindConfiguration alloc] init];
  configuration.backwards = backwards;
  configuration.caseSensitive = NO;
  configuration.wraps = YES;
  __weak PFindBar *bar = _find;
  [web findString:query withConfiguration:configuration completionHandler:^(WKFindResult *result) {
    [bar setNotFound:!result.matchFound];
  }];
}

- (void)closeFind {
  if (!_find.showing) return;
  [_find dismiss];
  [_selected.web evaluateJavaScript:@"getSelection().removeAllRanges()" completionHandler:nil];
  [self focusPage];
}
- (void)zoomIn:(id)sender { [self stepZoom:1]; }
- (void)zoomOut:(id)sender { [self stepZoom:-1]; }
- (void)zoomReset:(id)sender { [self stepZoom:0]; }

// La taille d'une page : celle choisie pour son site, sinon celle de toutes les pages.
- (void)applyZoom:(PTab *)tab url:(NSURL *)url {
  if (!tab.web) return;
  NSInteger percent = tab.isPrivate && tab.zoom ? tab.zoom : petrel_zoom_for(url.absoluteString.UTF8String ?: "");
  CGFloat zoom = percent / 100.0;
  if (fabs(tab.web.pageZoom - zoom) > 0.001) tab.web.pageZoom = zoom;
}

- (void)applyZoomEverywhere {
  [PWindows.shared each:^(PBrowser *browser) { [browser applyZoomHere]; }];
}

- (void)applyZoomHere {
  for (PTab *tab in _tabs) [self applyZoom:tab url:tab.web.URL];
  if (_selected) [_layout tabUpdated:_selected];
}

// direction : +1, -1, ou 0 pour revenir à la taille de toutes les pages.
- (void)stepZoom:(int)direction {
  PTab *tab = _selected;
  if (!tab.web) return;
  int current = (int)lround(tab.web.pageZoom * 100);
  int next = direction ? petrel_zoom_next(current, direction) : petrel_zoom_default();
  BOOL remembered = !tab.isPrivate && petrel_zoom_remember(tab.web.URL.absoluteString.UTF8String ?: "", next);
  if (remembered) {
    [self applyZoomEverywhere];  // les autres onglets du même site suivent
  } else {
    if (tab.isPrivate) tab.zoom = direction ? next : 0;
    tab.web.pageZoom = next / 100.0;
    [_layout tabUpdated:tab];
  }
  [self toast:[NSString stringWithFormat:@"Zoom %d %%", next] symbol:@"plus.magnifyingglass" top:NO action:nil];
}

- (void)stepDefaultZoom:(int)direction {
  petrel_zoom_set_default(petrel_zoom_next(petrel_zoom_default(), direction));
  [self applyZoomEverywhere];
  [_quick reload];
}

- (NSInteger)zoomBadge {
  if (!_selected.web) return 0;
  NSInteger percent = lround(_selected.web.pageZoom * 100);
  return percent == petrel_zoom_default() ? 0 : percent;
}

- (void)copyAddress:(id)sender {
  NSString *address = PublicAddress(_selected.url.absoluteString ?: @"");
  if (SettingOn(@"links.clean")) address = Own(petrel_clean_link(address.UTF8String));
  if (!address.length || [address isEqualToString:@"about:blank"]) {
    Beep();
    return;
  }
  // Les essais sans écran ont leur presse-papiers : celui de la personne reste intact.
  NSPasteboard *board = Headless() ? [NSPasteboard pasteboardWithName:@"org.petrel.essai"] : NSPasteboard.generalPasteboard;
  [board clearContents];
  [board setString:address forType:NSPasteboardTypeString];
  [self toast:@"Adresse copiée" symbol:@"doc.on.doc" top:NO action:nil];
}

#pragma mark - Apparence

- (void)relayoutAnimated:(BOOL)animated {
  if (!_layout) return;
  NSRect bounds = _root.bounds;
  Animate(animated ? 0.42 : 0, ^{
    self->_background.frame = bounds;
    self->_chromeHost.frame = bounds;
    NSRect web = [self->_layout layoutInBounds:bounds];
    if (self->_inspector.open) web = [self placeInspector:web];
    self->_webCard.frame = web;
    self->_webCard.layer.cornerRadius = self->_layout.webRadius;
    self->_webCard.layer.borderWidth = self->_layout.webRadius > 0 ? 1 : 0;
    [self->_webCard layoutSubtreeIfNeeded];
    NSSize size = PFindBar.preferredSize;
    self->_find.frame = NSMakeRect(NSMaxX(web) - size.width - 16, NSMinY(web) + 12, size.width, size.height);
    CGFloat panelWidth = PDownloadsPanel.width;
    CGFloat panelTop = NSMinY(web) + 12 + (self->_find.showing ? size.height + 8 : 0);
    self->_downloadsPanel.frame =
        NSMakeRect(NSMaxX(web) - panelWidth - 16, panelTop, panelWidth, self->_downloadsPanel.preferredHeight);
  });
}

- (void)applyThemeEverywhere {
  _window.appearance = _theme.appearance;
  [_background setTop:_theme.bgTop bottom:_theme.bgBottom];
  _webCard.layer.borderColor = _theme.line.CGColor;
  [_layout applyTheme:_theme];
  [_toast applyTheme:_theme];
  [_find applyTheme:_theme];
  [_downloadsPanel applyTheme:_theme];
  if (_quick.showing) [_quick reload];
  if (_inspector.open) [_inspector applyTheme:_theme];
  [_palette applyTheme:_theme];
  [_overlay themeChanged];
  _root.layer.backgroundColor = _theme.bgBottom.CGColor;
}

- (NSImageView *)snapshotOfView:(NSView *)view {
  NSBitmapImageRep *rep = [view bitmapImageRepForCachingDisplayInRect:view.bounds];
  [view cacheDisplayInRect:view.bounds toBitmapImageRep:rep];
  NSImage *image = [[NSImage alloc] initWithSize:view.bounds.size];
  [image addRepresentation:rep];
  NSImageView *overlay = [NSImageView imageViewWithImage:image];
  overlay.frame = view.frame;
  return overlay;
}

- (void)setTheme:(PTheme *)theme animated:(BOOL)animated {
  if (!theme) return;
  SetSetting(@"theme", theme.identifier);
  [PWindows.shared each:^(PBrowser *browser) { [browser adoptTheme:theme animated:animated]; }];
}

- (void)adoptTheme:(PTheme *)theme animated:(BOOL)animated {
  if (theme == _theme) return;
  NSImageView *old = animated ? [self snapshotOfView:_chromeHost] : nil;
  if (old) [_root addSubview:old positioned:NSWindowAbove relativeTo:_chromeHost];

  _theme = theme;
  [self applyThemeEverywhere];
  for (PTab *tab in _tabs) {
    if (tab.web && tab.showsStartPage) [self loadStartPage:tab];
  }
  if (old) Animate(0.5, ^{ old.animator.alphaValue = 0; }, ^{ [old removeFromSuperview]; });
}

- (void)setLayoutIdentifier:(NSString *)identifier animated:(BOOL)animated {
  BOOL known = NO;
  for (NSDictionary *entry in PLayout.catalog) known |= [entry[@"id"] isEqualToString:identifier];
  if (!known) return;
  SetSetting(@"layout", identifier);
  [PWindows.shared each:^(PBrowser *browser) { [browser adoptLayout:identifier animated:animated]; }];
}

- (void)adoptLayout:(NSString *)identifier animated:(BOOL)animated {
  if ([identifier isEqualToString:_layoutIdentifier] && _layout) return;

  PLayout *old = _layout;
  NSView *oldContainer = old.container;
  _layoutIdentifier = [identifier copy];
  _layout = [PLayout layoutWithIdentifier:identifier browser:self];
  [_layout installIn:_chromeHost];
  NSView *container = _layout.container;
  if (animated && old) {
    container.alphaValue = 0;
    [self relayoutAnimated:YES];
    Animate(0.42, ^{
      container.alphaValue = 1;
      oldContainer.alphaValue = 0;
    }, ^{ [old uninstall]; });
  } else {
    [old uninstall];
    [self relayoutAnimated:NO];
  }
  [_overlay layoutChanged];
}

// Un réglage d'apparence a changé : on relit les coefficients et on reconstruit le châssis en fondu.
- (void)setStyle:(NSString *)kind choice:(NSString *)choice {
  if (kind.length) SetSetting([@"ui." stringByAppendingString:kind], choice);
  ReloadStyle();
  [PWindows.shared each:^(PBrowser *browser) { [browser rebuildChrome]; }];
}

- (void)rebuildChrome {
  PLayout *old = _layout;
  NSView *oldContainer = old.container;
  _layout = [PLayout layoutWithIdentifier:_layoutIdentifier browser:self];
  [_layout installIn:_chromeHost];
  NSView *container = _layout.container;
  container.alphaValue = 0;
  [self relayoutAnimated:YES];
  Animate(0.3, ^{
    container.alphaValue = 1;
    oldContainer.alphaValue = 0;
  }, ^{ [old uninstall]; });
  for (PTab *tab in _tabs) {
    if (tab.web && tab.showsStartPage) [self loadStartPage:tab];
  }
  [_overlay styleChanged];
}

- (void)chooseLayout:(NSMenuItem *)sender {
  [self setLayoutIdentifier:sender.representedObject animated:YES];
}

- (void)chooseTheme:(NSMenuItem *)sender {
  [self setTheme:[PTheme themeWithIdentifier:sender.representedObject] animated:YES];
}

- (void)toggleSidebar:(id)sender { [_layout toggleSidebar]; }

#pragma mark - Mots de passe

- (PKeePass *)keepass {
  if (!_keepass) _keepass = [[PKeePass alloc] initWithBrowser:self];
  return _keepass;
}

- (void)fillPassword:(id)sender {
  if (!_selected.showsStartPage) [self.keepass fill:_selected.web];
}

- (void)savePassword:(id)sender {
  if (!_selected.showsStartPage) [self.keepass save:_selected.web];
}

- (void)toast:(NSString *)text symbol:(NSString *)symbol top:(BOOL)top action:(void (^)(void))action {
  [_toast applyTheme:_theme];
  [_toast presentText:text symbol:symbol inView:_root top:top action:action];
}

#pragma mark - Palette, réglages, tutoriel

- (void)showPalette:(id)sender {
  if (_palette.presented) {
    [_palette dismiss];
    return;
  }
  [_overlay dismissAnimated:NO];
  [_palette presentInView:_root];
}

- (void)presentOverlay:(POverlayMode)mode {
  [_palette dismiss];
  [_overlay dismissAnimated:NO];
  _overlay = [[POverlay alloc] initWithBrowser:self mode:mode];
  [_overlay presentInView:_root];
}

- (void)showSettings:(id)sender { [self presentOverlay:POverlayModeSettings]; }
- (void)memoryChanged { [_overlay memoryChanged]; }
- (void)showTutorial:(id)sender { [self presentOverlay:POverlayModeOnboarding]; }

- (void)clearHistory:(id)sender {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = @"Effacer l’historique ?";
  alert.informativeText = @"Toutes les pages visitées seront oubliées. Les onglets ouverts restent en place.";
  [alert addButtonWithTitle:@"Effacer"];
  [alert addButtonWithTitle:@"Annuler"];
  if (RunAlert(alert) != NSAlertFirstButtonReturn) return;
  petrel_history_clear();
  [self toast:@"Historique effacé" symbol:@"trash" top:NO action:nil];
}

- (void)makeDefaultBrowser:(id)sender {
  NSURL *app = NSBundle.mainBundle.bundleURL;
  __weak PBrowser *weakSelf = self;
  for (NSString *scheme in @[ @"http", @"https" ]) {
    [NSWorkspace.sharedWorkspace setDefaultApplicationAtURL:app
                                       toOpenURLsWithScheme:scheme
                                          completionHandler:^(NSError *error) {
      if (![scheme isEqualToString:@"https"]) return;
      dispatch_async(dispatch_get_main_queue(), ^{
        if (error) {
          [weakSelf toast:@"Impossible de définir le navigateur par défaut" symbol:@"exclamationmark.triangle" top:NO action:nil];
        } else {
          [weakSelf toast:@"Petrel est ton navigateur par défaut" symbol:@"checkmark.circle" top:NO action:nil];
        }
      });
    }];
  }
}

#pragma mark - Menus

- (BOOL)validateMenuItem:(NSMenuItem *)item {
  SEL action = item.action;
  if (action == @selector(goBack:)) return _selected.canGoBack;
  if (action == @selector(goForward:)) return _selected.canGoForward;
  if (action == @selector(togglePinCurrent:)) {
    item.title = _selected.pinned ? @"Détacher l’onglet" : @"Épingler l’onglet";
    return _selected && !_selected.isPrivate;
  }
  if (action == @selector(printPage:)) return _selected.web && (!_selected.showsStartPage || _selected.internalPage);
  if (action == @selector(toggleBlockerHere:)) {
    BOOL page = _selected && !_selected.showsStartPage && IsHTTP(_selected.url) && ![self.blockerMode isEqualToString:kBlockerOff];
    BOOL off = page && petrel_blocker_site_allowed(_selected.url.absoluteString.UTF8String);
    item.state = page && !off ? NSControlStateValueOn : NSControlStateValueOff;
    return page;
  }
  if (action == @selector(fillPassword:) || action == @selector(savePassword:)) {
    return _selected.web && !_selected.showsStartPage && IsHTTP(_selected.url);
  }
  if (action == @selector(reopenClosedTab:)) return _closed.count > 0;
  if (action == @selector(checkForUpdates:)) {
    NSArray<NSString *> *known = PKnownUpdate();
    item.title = known ? [NSString stringWithFormat:@"Mise à jour disponible : %@…", known[0]]
                                  : @"Rechercher des mises à jour…";
    return YES;
  }
  if (action == @selector(toggleSidebar:)) return [_layoutIdentifier isEqualToString:@"sidebar"];
  if (action == @selector(chooseLayout:)) {
    item.state = [item.representedObject isEqual:_layoutIdentifier] ? NSControlStateValueOn : NSControlStateValueOff;
  } else if (action == @selector(chooseTheme:)) {
    item.state = [item.representedObject isEqual:_theme.identifier] ? NSControlStateValueOn : NSControlStateValueOff;
  }
  return YES;
}

#pragma mark - WKNavigationDelegate

static NSURLRequest *WithoutTrackers(NSURLRequest *request) {
  NSString *address = request.URL.absoluteString;
  NSString *clean = address ? Own(petrel_clean_link(address.UTF8String)) : nil;
  NSURL *url = clean && ![clean isEqualToString:address] ? [NSURL URLWithString:clean] : nil;
  if (!url) return request;
  NSMutableURLRequest *other = [request mutableCopy];
  other.URL = url;
  return other;
}

- (void)webView:(WKWebView *)web
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                        preferences:(WKWebpagePreferences *)preferences
                    decisionHandler:(void (^)(WKNavigationActionPolicy, WKWebpagePreferences *))handler {
  ApplyPageSettings(preferences);
  if ([_inspector blocksScripts:web]) preferences.allowsContentJavaScript = NO;
  [self webView:web
      decidePolicyForNavigationAction:action
                      decisionHandler:^(WKNavigationActionPolicy policy) { handler(policy, preferences); }];
}

- (void)webView:(WKWebView *)web
    decidePolicyForNavigationAction:(WKNavigationAction *)action
                    decisionHandler:(void (^)(WKNavigationActionPolicy))handler {
  NSURL *url = action.request.URL;
  NSString *scheme = url.scheme.lowercaseString;
  if ([scheme isEqualToString:@"petrel"]) {  // formulaire de l'accueil, page d'historique
    handler(WKNavigationActionPolicyCancel);
    if ([url.host isEqualToString:@"history"]) {
      [self handleHistoryURL:url from:action.sourceFrame in:web];
    } else {
      [self handleStartForm:url in:web];
    }
    return;
  }
  if (action.shouldPerformDownload) {
    handler(WKNavigationActionPolicyDownload);
    return;
  }
  NSURLRequest *request = action.request;
  BOOL clicked = action.navigationType == WKNavigationTypeLinkActivated && IsWebScheme(scheme);
  if (clicked && SettingOn(@"links.clean")) request = WithoutTrackers(request);
  // ⌘+clic sur un lien : nouvel onglet sans quitter la page. ⇧ inverse le réglage « devant / derrière ».
  if (clicked && (action.modifierFlags & NSEventModifierFlagCommand)) {
    handler(WKNavigationActionPolicyCancel);
    BOOL front = [Setting(@"tabs.front") isEqualToString:@"1"];
    [self openLink:request from:web select:front != ((action.modifierFlags & NSEventModifierFlagShift) != 0)];
    return;
  }
  // Un lien nettoyé se recharge sans ses traceurs, dans la même page ou un nouvel onglet.
  if (request != action.request && (!action.targetFrame || action.targetFrame.isMainFrame)) {
    handler(WKNavigationActionPolicyCancel);
    if (action.targetFrame) {
      [web loadRequest:request];
    } else {
      [self openLink:request from:web select:YES];
    }
    return;
  }
  if (!url || IsWebScheme(scheme)) {
    if (action.targetFrame.isMainFrame) [PWindows.shared.blocker applyTo:web.configuration.userContentController url:url];
    handler(WKNavigationActionPolicyAllow);
    return;
  }
  // mailto:, tel:, applications tierces… : seulement sur clic de l'utilisateur.
  if (action.navigationType == WKNavigationTypeLinkActivated) [NSWorkspace.sharedWorkspace openURL:url];
  handler(WKNavigationActionPolicyCancel);
}

- (void)handleStartForm:(NSURL *)url in:(WKWebView *)web {
  NSString *query = [NSURLComponents componentsWithURL:url resolvingAgainstBaseURL:NO].percentEncodedQuery;
  for (NSString *pair in [query componentsSeparatedByString:@"&"]) {
    if (![pair hasPrefix:@"q="]) continue;
    NSString *value = [[[pair substringFromIndex:2] stringByReplacingOccurrencesOfString:@"+" withString:@" "]
        stringByRemovingPercentEncoding];
    NSURL *target = value.length ? Resolve(value) : nil;
    if (IsHTTP(target)) [web loadRequest:[NSURLRequest requestWithURL:target]];  // jamais file: depuis une page
    return;
  }
}

- (void)webView:(WKWebView *)web
    decidePolicyForNavigationResponse:(WKNavigationResponse *)response
                      decisionHandler:(void (^)(WKNavigationResponsePolicy))handler {
  handler(response.canShowMIMEType ? WKNavigationResponsePolicyAllow : WKNavigationResponsePolicyDownload);
}

// Le processus de la page s'est arrêté : on recharge une fois, pas en boucle.
- (void)webViewWebContentProcessDidTerminate:(WKWebView *)web {
  PTab *tab = [self tabForWebView:web];
  if (!tab) return;
  NSDate *last = tab.lastProcessCrash;
  tab.lastProcessCrash = NSDate.date;
  if (last && -last.timeIntervalSinceNow < 15) {
    [self toast:@"La page s’est arrêtée de nouveau" symbol:@"exclamationmark.triangle" top:NO action:nil];
    return;
  }
  [self toast:@"La page s’est arrêtée : rechargement" symbol:@"arrow.clockwise" top:NO action:nil];
  if (tab.showsStartPage) {
    [self loadStartPage:tab];
  } else {
    [web reload];
  }
}

- (void)webView:(WKWebView *)web didCommitNavigation:(WKNavigation *)navigation {
  [_inspector pageDidCommit:web];
  PTab *tab = [self tabForWebView:web];
  [self applyZoom:tab url:web.URL];
  if (tab.failedURL && ![web.URL isEqual:tab.failedURL]) tab.failedURL = nil;
}

- (void)webView:(WKWebView *)web didFinishNavigation:(WKNavigation *)navigation {
  [_inspector pageDidLoad:web];
  PTab *tab = [self tabForWebView:web];
  if (!tab || tab.failedURL) return;  // la page d'erreur n'est pas une page visitée
  if (tab.isPrivate) return;  // ni historique ni icône pour un onglet privé
  NSString *url = web.URL.absoluteString;
  if (url.length) HistoryVisit(url, web.title ?: @"");
  __weak PBrowser *weakSelf = self;
  [PFavicons fetchForWebView:web done:^{
    PBrowser *strongSelf = weakSelf;
    [strongSelf tabDidChange:tab];
    [strongSelf favoritesIconsChanged];
  }];
}

- (void)webView:(WKWebView *)web didFailProvisionalNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  [self showError:error in:web];
}

- (void)webView:(WKWebView *)web didFailNavigation:(WKNavigation *)navigation withError:(NSError *)error {
  [self showError:error in:web];
}

- (void)showError:(NSError *)error in:(WKWebView *)web {
  BOOL cancelled = [error.domain isEqualToString:NSURLErrorDomain] && error.code == NSURLErrorCancelled;
  // WebKitErrorFrameLoadInterruptedByPolicyChange : remplacé par une autre navigation.
  BOOL interrupted = [error.domain isEqualToString:@"WebKitErrorDomain"] && error.code == 102;
  PTab *tab = [self tabForWebView:web];
  if (cancelled || interrupted || !tab) return;

  NSString *failing = error.userInfo[NSURLErrorFailingURLStringErrorKey];
  NSURL *url = failing ? [NSURL URLWithString:failing] : nil;
  BOOL retryable = IsHTTP(url);
  NSString *retry = retryable ? [NSString stringWithFormat:@"<p><a href=\"%@\">Réessayer</a></p>", HTMLEscape(failing)] : @"";

  NSString *html = kErrorPage;
  NSDictionary<NSString *, NSString *> *values = @{
    @"{{SCHEME}}" : _theme.dark ? @"dark" : @"light",
    @"{{BG}}" : Hex(_theme.bgTop),
    @"{{FG}}" : Hex(_theme.text),
    @"{{DIM}}" : Hex(_theme.dim),
    @"{{ACCENT}}" : Hex(_theme.accent),
    @"{{URL}}" : HTMLEscape(failing ?: @""),
    @"{{MESSAGE}}" : HTMLEscape(error.localizedDescription),
    @"{{RETRY}}" : retry,
  };
  for (NSString *key in values) html = [html stringByReplacingOccurrencesOfString:key withString:values[key]];

  tab.failedURL = retryable ? url : nil;
  [web loadHTMLString:html baseURL:tab.failedURL];
}

- (void)webView:(WKWebView *)web
    didReceiveAuthenticationChallenge:(NSURLAuthenticationChallenge *)challenge
                    completionHandler:(void (^)(NSURLSessionAuthChallengeDisposition, NSURLCredential *))handler {
  NSString *method = challenge.protectionSpace.authenticationMethod;
  BOOL password = [method isEqualToString:NSURLAuthenticationMethodHTTPBasic] ||
                  [method isEqualToString:NSURLAuthenticationMethodHTTPDigest] ||
                  [method isEqualToString:NSURLAuthenticationMethodNTLM];
  if (!password) {  // certificats, etc. : comportement du système (les sites douteux sont refusés)
    handler(NSURLSessionAuthChallengePerformDefaultHandling, nil);
    return;
  }
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = [NSString stringWithFormat:@"Connexion à %@", challenge.protectionSpace.host];
  alert.informativeText = challenge.protectionSpace.realm.length ? challenge.protectionSpace.realm : @"Identifiants requis";
  NSTextField *user = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 30, 260, 24)];
  user.placeholderString = @"Identifiant";
  NSSecureTextField *secret = [[NSSecureTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
  secret.placeholderString = @"Mot de passe";
  NSView *box = [[NSView alloc] initWithFrame:NSMakeRect(0, 0, 260, 56)];
  [box addSubview:user];
  [box addSubview:secret];
  alert.accessoryView = box;
  [alert addButtonWithTitle:@"Se connecter"];
  [alert addButtonWithTitle:@"Annuler"];
  if (RunAlert(alert) == NSAlertFirstButtonReturn) {
    handler(NSURLSessionAuthChallengeUseCredential,
            [NSURLCredential credentialWithUser:user.stringValue
                                       password:secret.stringValue
                                    persistence:NSURLCredentialPersistenceForSession]);
  } else {
    handler(NSURLSessionAuthChallengeCancelAuthenticationChallenge, nil);
  }
}

#pragma mark - Téléchargements

- (void)webView:(WKWebView *)web navigationAction:(WKNavigationAction *)action didBecomeDownload:(WKDownload *)download {
  download.delegate = PWindows.shared;
  [self downloadStartedIn:web download:download];
}

- (void)webView:(WKWebView *)web navigationResponse:(WKNavigationResponse *)response didBecomeDownload:(WKDownload *)download {
  download.delegate = PWindows.shared;
  [self downloadStartedIn:web download:download];
}

// Un onglet dont le premier chargement est un fichier n'a jamais montré de page : on le remet à
// l'accueil, sinon la session restaurée relancerait le téléchargement.
- (void)downloadStartedIn:(WKWebView *)web download:(WKDownload *)download {
  PTab *tab = [self tabForWebView:web];
  NSURL *source = download.originalRequest.URL;
  if (!tab || !source || ![tab.url isEqual:source] || web.canGoBack) return;
  tab.url = nil;
  tab.title = nil;
  [self loadStartPage:tab];
  [_layout tabUpdated:tab];
  [self scheduleSave];
}

#pragma mark - Panneau des téléchargements

- (void)showDownloads {
  [_downloadsPanel applyTheme:_theme];
  [_downloadsPanel presentInView:_root];
  [self relayoutAnimated:NO];
}

- (BOOL)downloadsShowing {
  return _downloadsPanel.showing;
}

- (void)toggleDownloads:(id)sender {
  if (_downloadsPanel.showing) {
    [_downloadsPanel dismiss];
  } else {
    [self showDownloads];
  }
}

- (void)downloadsChanged {
  [_downloadsPanel reload];
  if (_downloadsPanel.showing) [self relayoutAnimated:NO];
}

#pragma mark - WKUIDelegate

// Une cible _blank ou window.open ouvre un onglet. On rend la vue demandée par WebKit
// (avec sa configuration) : les fenêtres de connexion qui parlent à leur opener fonctionnent.
- (WKWebView *)webView:(WKWebView *)web
    createWebViewWithConfiguration:(WKWebViewConfiguration *)configuration
               forNavigationAction:(WKNavigationAction *)action
                    windowFeatures:(WKWindowFeatures *)features {
  PTab *tab = [[PTab alloc] initWithURL:nil title:nil];
  tab.showsStartPage = NO;
  tab.isPrivate = [self tabForWebView:web].isPrivate;
  tab.delegate = self;
  WKWebView *popup = [self makeWebWithConfiguration:configuration];
  [tab attachWeb:popup];
  NSUInteger opener = [_tabs indexOfObject:[self tabForWebView:web] ?: _selected];
  [_tabs insertObject:tab atIndex:opener == NSNotFound ? _tabs.count : MAX(opener + 1, [self pinnedCount])];
  [_layout tabsChanged:YES];
  [self relayoutAnimated:YES];
  [self selectTab:tab];
  return popup;
}

- (void)webViewDidClose:(WKWebView *)web {
  PTab *tab = [self tabForWebView:web];
  if (tab) [self closeTab:tab];
}

- (void)webView:(WKWebView *)web
    runJavaScriptAlertPanelWithMessage:(NSString *)message
                      initiatedByFrame:(WKFrameInfo *)frame
                     completionHandler:(void (^)(void))handler {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = frame.request.URL.host ?: @"Petrel";
  alert.informativeText = message;
  RunAlert(alert);
  handler();
}

- (void)webView:(WKWebView *)web
    runJavaScriptConfirmPanelWithMessage:(NSString *)message
                        initiatedByFrame:(WKFrameInfo *)frame
                       completionHandler:(void (^)(BOOL))handler {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = frame.request.URL.host ?: @"Petrel";
  alert.informativeText = message;
  [alert addButtonWithTitle:@"OK"];
  [alert addButtonWithTitle:@"Annuler"];
  handler(RunAlert(alert) == NSAlertFirstButtonReturn);
}

- (void)webView:(WKWebView *)web
    runJavaScriptTextInputPanelWithPrompt:(NSString *)prompt
                              defaultText:(NSString *)defaultText
                         initiatedByFrame:(WKFrameInfo *)frame
                        completionHandler:(void (^)(NSString *))handler {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = frame.request.URL.host ?: @"Petrel";
  alert.informativeText = prompt;
  NSTextField *field = [[NSTextField alloc] initWithFrame:NSMakeRect(0, 0, 260, 24)];
  field.stringValue = defaultText ?: @"";
  alert.accessoryView = field;
  [alert addButtonWithTitle:@"OK"];
  [alert addButtonWithTitle:@"Annuler"];
  handler(RunAlert(alert) == NSAlertFirstButtonReturn ? field.stringValue : nil);
}

- (void)webView:(WKWebView *)web
    runOpenPanelWithParameters:(WKOpenPanelParameters *)parameters
              initiatedByFrame:(WKFrameInfo *)frame
             completionHandler:(void (^)(NSArray<NSURL *> *))handler {
  if (Headless()) {
    handler(nil);
    return;
  }
  NSOpenPanel *panel = [NSOpenPanel openPanel];
  panel.allowsMultipleSelection = parameters.allowsMultipleSelection;
  panel.canChooseDirectories = parameters.allowsDirectories;
  [panel beginSheetModalForWindow:_window completionHandler:^(NSModalResponse result) {
    handler(result == NSModalResponseOK ? panel.URLs : nil);
  }];
}

#pragma mark - Automatisation (builds de débogage)

#ifdef PETREL_DEBUG
// PETREL_SCRIPT="2=layout:zen;4=theme:minuit;6=palette:rust" : commandes datées (secondes).
static void CollectViews(NSView *root, NSString *className, NSMutableArray<NSView *> *out) {
  if ([NSStringFromClass(root.class) isEqualToString:className]) [out addObject:root];
  for (NSView *child in root.subviews) CollectViews(child, className, out);
}

// Envoie de vrais événements souris (appuyer, glisser, relâcher) aux vues, sans passer par l'écran.
- (void)debugDrag:(NSString *)spec {
  NSArray<NSString *> *parts = [spec componentsSeparatedByString:@":"];
  NSArray<NSString *> *range = [parts.lastObject componentsSeparatedByString:@">"];
  if (parts.count != 2 || range.count != 2) return;
  NSUInteger from = (NSUInteger)range[0].integerValue, to = (NSUInteger)range[1].integerValue;
  NSMutableArray<NSView *> *views = [NSMutableArray array];
  if ([parts[0] isEqualToString:@"tab"]) {
    CollectViews(_chromeHost, @"PTabItemView", views);
    NSMutableArray<NSView *> *ordered = [NSMutableArray array];
    for (PTab *tab in _tabs) {
      for (NSView *view in views) {
        if ([[view valueForKey:@"tab"] isEqual:tab]) [ordered addObject:view];
      }
    }
    views = ordered;
  } else {
    CollectViews(_chromeHost, @"PFavoriteChip", views);
    [views sortUsingComparator:^NSComparisonResult(NSView *a, NSView *b) {
      if (fabs(a.frame.origin.y - b.frame.origin.y) > 1) return a.frame.origin.y < b.frame.origin.y ? NSOrderedAscending : NSOrderedDescending;
      return a.frame.origin.x < b.frame.origin.x ? NSOrderedAscending : NSOrderedDescending;
    }];
  }
  if (from >= views.count || to >= views.count) return;
  NSView *source = views[from], *target = views[to];
  NSPoint start = [source convertPoint:NSMakePoint(NSMidX(source.bounds), NSMidY(source.bounds)) toView:nil];
  NSPoint end = [target convertPoint:NSMakePoint(NSMidX(target.bounds), NSMidY(target.bounds)) toView:nil];
  NSInteger window = _window.windowNumber;
  NSEvent * (^make)(NSEventType, NSPoint) = ^NSEvent *(NSEventType type, NSPoint p) {
    return [NSEvent mouseEventWithType:type location:p modifierFlags:0 timestamp:NSProcessInfo.processInfo.systemUptime
                          windowNumber:window context:nil eventNumber:0 clickCount:1 pressure:1];
  };
  [source mouseDown:make(NSEventTypeLeftMouseDown, start)];
  for (int step = 1; step <= 6; step++) {
    CGFloat t = step / 6.0;
    NSPoint p = NSMakePoint(start.x + (end.x - start.x) * t + (step == 1 ? 6 : 0), start.y + (end.y - start.y) * t);
    [source mouseDragged:make(NSEventTypeLeftMouseDragged, p)];
  }
  [source mouseUp:make(NSEventTypeLeftMouseUp, end)];
}

// Capture de la fenêtre sans passer par l'écran : chaque vue web rend son image, qu'on pose un instant
// par-dessus elle, puis toute la vue racine est dessinée dans un fichier PNG.
- (void)debugSnapshot:(NSString *)path {
  NSMutableArray<NSView *> *webs = [NSMutableArray array];
  CollectViews(_root, @"WKWebView", webs);
  CollectViews(_root, @"PWebView", webs);
  [self debugSnapshot:path webs:webs images:[NSMutableArray array]];
}

- (void)debugSnapshot:(NSString *)path webs:(NSArray<NSView *> *)webs images:(NSMutableArray<NSImageView *> *)images {
  if (images.count < webs.count) {
    WKWebView *web = (WKWebView *)webs[images.count];
    [web takeSnapshotWithConfiguration:nil completionHandler:^(NSImage *image, NSError *error) {
      NSImageView *still = [[NSImageView alloc] initWithFrame:web.frame];
      still.imageScaling = NSImageScaleAxesIndependently;
      still.image = image;
      if (error) fprintf(stderr, "snap: %s\n", error.localizedDescription.UTF8String);
      [images addObject:still];
      [self debugSnapshot:path webs:webs images:images];
    }];
    return;
  }
  for (NSUInteger i = 0; i < webs.count; i++) {
    [webs[i].superview addSubview:images[i] positioned:NSWindowAbove relativeTo:webs[i]];
  }
  [_root layoutSubtreeIfNeeded];
  NSBitmapImageRep *rep = [_root bitmapImageRepForCachingDisplayInRect:_root.bounds];
  [_root cacheDisplayInRect:_root.bounds toBitmapImageRep:rep];
  [[rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}] writeToFile:path atomically:YES];
  for (NSImageView *still in images) [still removeFromSuperview];
  fprintf(stderr, "snap: %s\n", path.UTF8String);
}

- (void)debugGrip:(NSString *)label at:(NSPoint)point {
  fprintf(stderr, "prise %s\n", label.UTF8String);
  [self filterEvent:[NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:_window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1]];
}

- (void)debugGrips {
  fprintf(stderr, "fenetre movable=%d parFond=%d\n", _window.movable, _window.movableByWindowBackground);
  NSMutableArray<NSView *> *views = [NSMutableArray array];
  CollectViews(_chromeHost, @"PTabItemView", views);
  CollectViews(_chromeHost, @"PFavoriteChip", views);
  for (NSView *view in views) {
    NSString *kind = NSStringFromClass(view.class);
    CGFloat middle = NSMidY(view.bounds);
    [self debugGrip:[kind stringByAppendingString:@" début"] at:[view convertPoint:NSMakePoint(16, middle) toView:nil]];
    [self debugGrip:[kind stringByAppendingString:@" texte"]
                 at:[view convertPoint:NSMakePoint(NSMidX(view.bounds), middle) toView:nil]];
  }
  CGFloat height = NSHeight(_window.frame);
  [self debugGrip:@"vide en haut" at:NSMakePoint(900, height - 18)];
  [self debugGrip:@"bord gauche" at:NSMakePoint(2, height - 18)];
  [self debugGrip:@"page" at:NSMakePoint(600, height / 2)];
}

- (void)runDebugScript:(NSString *)script {
  for (NSString *entry in [script componentsSeparatedByString:@";"]) {
    NSRange eq = [entry rangeOfString:@"="];
    if (eq.location == NSNotFound) continue;
    NSTimeInterval delay = [[entry substringToIndex:eq.location] doubleValue];
    NSString *command = [entry substringFromIndex:NSMaxRange(eq)];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      [PWindows.shared.current runDebugCommand:command];
    });
  }
}

- (void)runDebugCommand:(NSString *)command {
  NSRange colon = [command rangeOfString:@":"];
  NSString *name = colon.location == NSNotFound ? command : [command substringToIndex:colon.location];
  NSString *arg = colon.location == NSNotFound ? @"" : [command substringFromIndex:NSMaxRange(colon)];
  if ([name isEqualToString:@"snap"]) {  // snap:/chemin.png
    [self debugSnapshot:arg];
  } else if ([name isEqualToString:@"layout"]) {
    [self setLayoutIdentifier:arg animated:YES];
  } else if ([name isEqualToString:@"theme"]) {
    [self setTheme:[PTheme themeWithIdentifier:arg] animated:YES];
  } else if ([name isEqualToString:@"newtab"]) {
    [self openTab:arg.length ? Resolve(arg) : nil select:YES];
  } else if ([name isEqualToString:@"style"]) {  // style:corners=beaucoup
    NSArray<NSString *> *pair = [arg componentsSeparatedByString:@"="];
    if (pair.count == 2) [self setStyle:pair[0] choice:pair[1]];
  } else if ([name isEqualToString:@"page"]) {  // page:N : page des réglages
    [_overlay goToStep:arg.integerValue];
  } else if ([name isEqualToString:@"privtab"]) {
    [self openTab:arg.length ? Resolve(arg) : nil private:YES select:YES];
  } else if ([name isEqualToString:@"bgtab"]) {
    [self openTab:Resolve(arg) select:NO];
  } else if ([name isEqualToString:@"select"]) {
    NSInteger index = arg.integerValue;
    if (index >= 0 && index < (NSInteger)_tabs.count) [self selectTab:_tabs[(NSUInteger)index]];
  } else if ([name isEqualToString:@"close"]) {
    [self closeCurrentTab:nil];
  } else if ([name isEqualToString:@"palette"]) {
    [self showPalette:nil];
    if (arg.length) [_palette setQuery:arg];
  } else if ([name isEqualToString:@"settings"]) {
    [self showSettings:nil];
  } else if ([name isEqualToString:@"tutorial"]) {
    [self showTutorial:nil];
  } else if ([name isEqualToString:@"step"]) {
    [_overlay goToStep:arg.integerValue];
  } else if ([name isEqualToString:@"sidebar"]) {
    [self toggleSidebar:nil];
  } else if ([name isEqualToString:@"go"]) {
    [self navigateInput:arg];
  } else if ([name isEqualToString:@"toast"]) {
    [self toast:arg symbol:@"arrow.down.circle" top:NO action:nil];
  } else if ([name isEqualToString:@"discard"]) {
    for (PTab *tab in [_tabs copy]) {
      if (tab != _selected) [tab discard];
    }
  } else if ([name isEqualToString:@"memoire"]) {
    for (PBrowser *browser in PWindows.shared.all) {
      for (PTab *tab in browser.tabs) {
        fprintf(stderr, "memoire %s%s = %s\n", tab == browser.selected ? "*" : "", tab.displayTitle.UTF8String,
                MemoryState(tab).UTF8String);
      }
    }
  } else if ([name isEqualToString:@"survol"]) {  // survol : la bulle de chaque onglet quand on passe dessus
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    CollectViews(_chromeHost, @"PTabItemView", views);
    NSEvent *event = [NSEvent enterExitEventWithType:NSEventTypeMouseEntered location:NSZeroPoint modifierFlags:0
                                           timestamp:NSProcessInfo.processInfo.systemUptime
                                        windowNumber:_window.windowNumber context:nil eventNumber:0 trackingNumber:0
                                            userData:nil];
    for (NSView *view in views) {
      [view mouseEntered:event];
      fprintf(stderr, "bulle [%s]\n", view.toolTip.UTF8String);
      [view mouseExited:event];
    }
  } else if ([name isEqualToString:@"endormir"]) {
    [self sleepOtherTabs:nil];
  } else if ([name isEqualToString:@"bouton"]) {  // bouton:Titre — dans les réglages ouverts
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    CollectViews(_overlay, @"PPillButton", views);
    for (NSView *view in views) {
      if (![((NSButton *)view).title isEqualToString:arg]) continue;
      [(NSButton *)view performClick:nil];
      fprintf(stderr, "bouton [%s] cliqué\n", arg.UTF8String);
      break;
    }
  } else if ([name isEqualToString:@"textes"]) {  // les libellés des réglages ouverts
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    CollectViews(_overlay, @"NSTextField", views);
    for (NSView *view in views) fprintf(stderr, "texte [%s]\n", ((NSTextField *)view).stringValue.UTF8String);
  } else if ([name isEqualToString:@"vers"]) {  // vers:N : comme un clic sur la N-ième fenêtre
    NSArray<PBrowser *> *all = PWindows.shared.all;
    if ((NSUInteger)arg.integerValue < all.count) PWindows.shared.current = all[(NSUInteger)arg.integerValue];
  } else if ([name isEqualToString:@"fenetres"]) {
    NSMutableString *out = [NSMutableString string];
    for (PBrowser *browser in PWindows.shared.all) {
      [out appendFormat:@"fenetre%@ theme=%@ disposition=%@ cadre=%@ :", browser == PWindows.shared.current ? @"*" : @"",
                        browser.theme.identifier, browser.layoutIdentifier, NSStringFromRect(browser.window.frame)];
      for (PTab *tab in browser.tabs) {
        [out appendFormat:@" %@%@", tab == browser.selected ? @"*" : @"",
                          tab.url.path.lastPathComponent ?: (tab.isPrivate ? @"(privé)" : @"(accueil)")];
      }
      [out appendString:@"\n"];
    }
    fputs(out.UTF8String, stderr);
  } else if ([name isEqualToString:@"dump"]) {
    NSMutableString *out = [NSMutableString stringWithString:@"-- onglets\n"];
    for (PTab *tab in _tabs) {
      [out appendFormat:@"%@ dormant=%d prive=%d title=%@ url=%@\n", tab == _selected ? @"*" : @" ", tab.dormant,
                        tab.isPrivate, tab.displayTitle, tab.url.absoluteString ?: @"(accueil)"];
    }
    fputs(out.UTF8String, stderr);
  } else if ([name isEqualToString:@"type"]) {  // type:texte : saisie dans la barre d'adresse
    [self focusAddress:nil];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
      id responder = self->_window.firstResponder;
      if ([responder isKindOfClass:NSTextView.class]) {
        [(NSTextView *)responder insertText:arg replacementRange:NSMakeRange(NSNotFound, 0)];
      }
    });
  } else if ([name isEqualToString:@"key"]) {  // key:down | key:up | key:enter | key:esc
    id responder = _window.firstResponder;
    SEL sel = [arg isEqualToString:@"down"] ? @selector(moveDown:)
              : [arg isEqualToString:@"up"] ? @selector(moveUp:)
              : [arg isEqualToString:@"enter"] ? @selector(insertNewline:)
                                               : @selector(cancelOperation:);
    if ([responder isKindOfClass:NSTextView.class]) [(NSTextView *)responder doCommandBySelector:sel];
  } else if ([name isEqualToString:@"choisir"] || [name isEqualToString:@"champ"]) {
    // choisir:clé=N — comme un clic sur le N-ième choix ; champ:clé — donne la main à ce champ
    NSArray<NSString *> *pair = [arg componentsSeparatedByString:@"="];
    NSMutableArray<NSView *> *views = [NSMutableArray array];
    for (NSString *kind in @[ @"NSSegmentedControl", @"NSPopUpButton", @"NSTextField", @"PPillButton" ]) {
      CollectViews(_overlay, kind, views);
    }
    for (NSView *view in views) {
      if (![view.identifier isEqualToString:pair.firstObject]) continue;
      NSControl *control = (NSControl *)view;
      if ([name isEqualToString:@"champ"]) {
        [_window makeFirstResponder:control];
      } else if ([control isKindOfClass:NSClassFromString(@"PPillButton")]) {
        [(NSButton *)control performClick:nil];
      } else {
        NSInteger index = pair.lastObject.integerValue;
        if ([control isKindOfClass:NSPopUpButton.class]) {
          [(NSPopUpButton *)control selectItemAtIndex:index];
        } else {
          ((NSSegmentedControl *)control).selectedSegment = index;
        }
        [control sendAction:control.action to:control.target];
      }
      fprintf(stderr, "%s [%s]\n", name.UTF8String, pair.firstObject.UTF8String);
      break;
    }
  } else if ([name isEqualToString:@"saisie"]) {  // saisie:texte — dans le champ qui a la main
    id responder = _window.firstResponder;
    if ([responder isKindOfClass:NSTextView.class]) {
      [(NSTextView *)responder insertText:arg replacementRange:NSMakeRange(NSNotFound, 0)];
    }
  } else if ([name isEqualToString:@"find"]) {  // find:texte
    [self findInPage:nil];
    [_find setQuery:arg];
  } else if ([name isEqualToString:@"drag"]) {  // drag:tab:0>2 ou drag:fav:0>2
    [self debugDrag:arg];
  } else if ([name isEqualToString:@"history"]) {
    [self showHistory:nil];
  } else if ([name isEqualToString:@"hist"]) {  // hist:requête (sur l'onglet courant)
    [self loadHistoryPage:_selected query:arg];
  } else if ([name isEqualToString:@"js"]) {  // js:code (dans la page courante)
    [_selected.web evaluateJavaScript:arg completionHandler:nil];
  } else if ([name isEqualToString:@"dlcancel"]) {  // dlcancel:N (N-ième de la liste)
    NSUInteger i = (NSUInteger)arg.integerValue;
    PDownloadCenter *center = PWindows.shared.downloads;
    if (i < center.items.count) [center cancel:center.items[i]];
  } else if ([name isEqualToString:@"downloads"]) {
    [self toggleDownloads:nil];
  } else if ([name isEqualToString:@"inspect"]) {
    [self toggleInspector:nil];
  } else if ([name isEqualToString:@"inspjs"]) {
    [_inspector runInInterface:arg];
  } else if ([name isEqualToString:@"inspat"]) {  // inspat:x,y
    NSArray<NSString *> *xy = [arg componentsSeparatedByString:@","];
    if (xy.count == 2) {
      [self openInspector];
      [_inspector inspectAt:NSMakePoint(xy[0].doubleValue, xy[1].doubleValue)];
    }
  } else if ([name isEqualToString:@"inspfile"]) {  // inspfile:scenario.js, joué dans l'inspecteur
    [_inspector runInInterface:[NSString stringWithContentsOfFile:arg encoding:NSUTF8StringEncoding error:nil]];
  } else if ([name isEqualToString:@"pin"]) {
    [self togglePinCurrent:nil];
  } else if ([name isEqualToString:@"print"]) {
    [self printPage:nil];
  } else if ([name isEqualToString:@"shield"]) {
    [self toggleBlockerHere:nil];
  } else if ([name isEqualToString:@"blocker"]) {  // blocker:off | light | full
    [self setBlockerMode:arg];
  } else if ([name isEqualToString:@"eval"]) {  // eval:code : écrit le résultat sur la sortie d'erreur
    [_selected.web evaluateJavaScript:arg completionHandler:^(id value, NSError *error) {
      fprintf(stderr, "eval: %s\n", [NSString stringWithFormat:@"%@", error ? error.localizedDescription : value].UTF8String);
    }];
  } else if ([name isEqualToString:@"webcrash"]) {
    [self webViewWebContentProcessDidTerminate:_selected.web];
  } else if ([name isEqualToString:@"update"]) {
    [self checkForUpdates:nil];
  } else if ([name isEqualToString:@"fill"]) {
    [self fillPassword:nil];
  } else if ([name isEqualToString:@"savepw"]) {
    [self savePassword:nil];
  } else if ([name isEqualToString:@"fav"]) {
    [self toggleFavorite:nil];
  } else if ([name isEqualToString:@"quit"]) {
    [NSApp terminate:nil];
  } else if ([name hasSuffix:@"click"]) {  // click, dblclick, webclick, cmdclick, cmdshiftclick : x,y depuis le haut à gauche
    NSArray<NSString *> *xy = [arg componentsSeparatedByString:@","];
    if (xy.count != 2) return;
    NSPoint point = NSMakePoint(xy[0].doubleValue, NSHeight(_window.frame) - xy[1].doubleValue);
    NSInteger clicks = [name isEqualToString:@"dblclick"] ? 2 : 1;
    NSEventModifierFlags keys = 0;
    if ([name hasPrefix:@"cmd"]) keys |= NSEventModifierFlagCommand;
    if ([name containsString:@"shift"]) keys |= NSEventModifierFlagShift;
    for (NSNumber *number in @[ @(NSEventTypeLeftMouseDown), @(NSEventTypeLeftMouseUp) ]) {
      NSEventType type = (NSEventType)number.unsignedIntegerValue;
      NSEvent *event = [NSEvent mouseEventWithType:type location:point modifierFlags:keys
                                         timestamp:NSProcessInfo.processInfo.systemUptime
                                      windowNumber:_window.windowNumber context:nil eventNumber:0
                                        clickCount:clicks pressure:1];
      if (![name hasPrefix:@"web"] && ![name hasPrefix:@"cmd"]) {
        [NSApp postEvent:event atStart:NO];
      } else if (type == NSEventTypeLeftMouseDown) {  // la fenêtre cachée ne relaie pas jusqu'à la page
        [_selected.web mouseDown:event];
      } else {
        [_selected.web mouseUp:event];
      }
    }
  } else if ([name isEqualToString:@"panel"]) {
    fprintf(stderr, "panneau=%d\n", _quick.showing);
  } else if ([name isEqualToString:@"zoom"]) {  // zoom:1, zoom:-1, zoom:0
    [self stepZoom:arg.intValue];
  } else if ([name isEqualToString:@"zoomlevel"]) {
    fprintf(stderr, "zoom=%ld badge=%ld\n", lround(_selected.web.pageZoom * 100), self.zoomBadge);
  } else if ([name isEqualToString:@"rename"]) {  // rename:adresse (la saisie vient de PETREL_ANSWER)
    [self renameFavorite:arg title:@""];
  } else if ([name isEqualToString:@"press"]) {  // press:x,y : appuie sur le bouton à cet endroit
    NSArray<NSString *> *xy = [arg componentsSeparatedByString:@","];
    if (xy.count != 2) return;
    NSView *view = [_window.contentView.superview
        hitTest:NSMakePoint(xy[0].doubleValue, NSHeight(_window.frame) - xy[1].doubleValue)];
    if ([view isKindOfClass:NSButton.class]) [(NSButton *)view performClick:nil];
    fprintf(stderr, "appui=%s panneau=%d\n", view.className.UTF8String, _quick.showing);
  } else if ([name isEqualToString:@"touche"]) {  // touche:x,y — le chemin d'un vrai clic : filtre, puis vue visée
    NSArray<NSString *> *xy = [arg componentsSeparatedByString:@","];
    if (xy.count != 2) return;
    NSPoint point = NSMakePoint(xy[0].doubleValue, NSHeight(_window.frame) - xy[1].doubleValue);
    NSEvent *event = [NSEvent mouseEventWithType:NSEventTypeLeftMouseDown location:point modifierFlags:0
                                       timestamp:NSProcessInfo.processInfo.systemUptime
                                    windowNumber:_window.windowNumber context:nil eventNumber:0 clickCount:1 pressure:1];
    NSView *hit = [_window.contentView.superview hitTest:point];
    BOOL passed = [self filterEvent:event] != nil;
    if (passed) [hit mouseDown:event];
    fprintf(stderr, "touche=%s passe=%d\n", hit.className.UTF8String, passed);
  } else if ([name isEqualToString:@"prises"]) {  // qui déplacerait la fenêtre si on l'attrapait là ?
    [self debugGrips];
  } else if ([name isEqualToString:@"prise"]) {  // prise:x,y depuis le haut à gauche
    NSArray<NSString *> *xy = [arg componentsSeparatedByString:@","];
    if (xy.count == 2) {
      [self debugGrip:arg at:NSMakePoint(xy[0].doubleValue, NSHeight(_window.frame) - xy[1].doubleValue)];
    }
  } else if ([name isEqualToString:@"winsize"]) {
    fprintf(stderr, "taille=%.0fx%.0f mini=%.0fx%.0f\n", NSWidth(_window.frame), NSHeight(_window.frame),
            _window.minSize.width, _window.minSize.height);
  } else if ([name isEqualToString:@"adresse"]) {  // ⌘L
    [self focusAddress:nil];
  } else if ([name isEqualToString:@"barre"]) {  // ce que montre la barre d'adresse, et ce qui ressort
    NSMutableArray<NSView *> *bars = [NSMutableArray array];
    CollectViews(_chromeHost, @"PAddressBar", bars);
    NSTextField *field = [bars.firstObject valueForKey:@"field"];
    NSAttributedString *shown = field.attributedStringValue;
    NSMutableString *strong = [NSMutableString string];
    [shown enumerateAttribute:NSForegroundColorAttributeName inRange:NSMakeRange(0, shown.length) options:0
                   usingBlock:^(id color, NSRange range, BOOL *stop) {
      if ([color isEqual:self->_theme.text]) [strong appendString:[shown.string substringWithRange:range]];
    }];
    fprintf(stderr, "barre=[%s] fort=[%s]\n", field.stringValue.UTF8String, strong.UTF8String);
  } else if ([name isEqualToString:@"carte"]) {  // la carte des réglages ou du tutoriel
    NSView *card = [_overlay valueForKey:@"card"];
    fprintf(stderr, "carte=%.0fx%.0f à %.0f,%.0f ouverte=%d fenetre=%.0fx%.0f\n", NSWidth(card.frame), NSHeight(card.frame),
            NSMinX(card.frame), NSMinY(card.frame), _overlay.superview != nil, NSWidth(_root.bounds),
            NSHeight(_root.bounds));
  } else if ([name isEqualToString:@"rapide"]) {  // le panneau de la roue
    if (!_quick.showing) [self toggleQuickSettings:nil];
    NSView *body = [_quick valueForKey:@"body"];
    fprintf(stderr, "rapide=%.0fx%.0f tient=%d contenu=%.0f à %.0f\n", NSWidth(_quick.frame), NSHeight(_quick.frame),
            NSContainsRect(_root.bounds, _quick.frame), NSHeight(body.frame), NSMinY(body.frame));
  } else if ([name isEqualToString:@"molette"]) {  // molette:x,y,dx,dy — sur la vue à cet endroit
    NSArray<NSString *> *v = [arg componentsSeparatedByString:@","];
    if (v.count != 4) return;
    NSView *hit = [_window.contentView.superview
        hitTest:NSMakePoint(v[0].doubleValue, NSHeight(_window.frame) - v[1].doubleValue)];
    CGEventRef wheel = CGEventCreateScrollWheelEvent(NULL, kCGScrollEventUnitPixel, 2, v[3].intValue, v[2].intValue);
    [hit scrollWheel:[NSEvent eventWithCGEvent:wheel]];
    CFRelease(wheel);
  } else if ([name isEqualToString:@"raccourci"]) {  // raccourci:CODE,cmd,shift — une vraie frappe, via les menus
    NSArray<NSString *> *parts = [arg componentsSeparatedByString:@","];
    CGEventFlags flags = 0;
    if ([parts containsObject:@"cmd"]) flags |= kCGEventFlagMaskCommand;
    if ([parts containsObject:@"shift"]) flags |= kCGEventFlagMaskShift;
    if ([parts containsObject:@"alt"]) flags |= kCGEventFlagMaskAlternate;
    // Fabriqué, jamais posté : seul Petrel le voit. La disposition du clavier donne les caractères.
    CGEventRef key = CGEventCreateKeyboardEvent(NULL, (CGKeyCode)parts.firstObject.intValue, true);
    CGEventSetFlags(key, flags);
    NSEvent *event = [NSEvent eventWithCGEvent:key];
    CFRelease(key);
    fprintf(stderr, "raccourci %s car=%s sans=%s pris=%d\n", arg.UTF8String, event.characters.UTF8String,
            event.charactersIgnoringModifiers.UTF8String, [NSApp.mainMenu performKeyEquivalent:event]);
  } else if ([name isEqualToString:@"presse"]) {  // le presse-papiers d'essai
    NSString *text = [[NSPasteboard pasteboardWithName:@"org.petrel.essai"] stringForType:NSPasteboardTypeString];
    fprintf(stderr, "presse=[%s]\n", text.UTF8String ?: "");
  } else if ([name isEqualToString:@"tient"]) {  // la palette ouverte tient-elle dans la fenêtre ?
    NSView *panel = [_palette valueForKey:@"panel"];
    fprintf(stderr, "palette %.0fx%.0f à %.0f,%.0f tient=%d\n", NSWidth(panel.frame), NSHeight(panel.frame),
            NSMinX(panel.frame), NSMinY(panel.frame), NSContainsRect(_root.bounds, panel.frame));
  } else if ([name isEqualToString:@"taille"]) {  // taille:l,h
    NSArray<NSString *> *size = [arg componentsSeparatedByString:@","];
    if (size.count == 2) {
      NSRect frame = _window.frame;
      frame.size = NSMakeSize(size[0].doubleValue, size[1].doubleValue);
      [_window setFrame:frame display:YES];
    }
  } else if ([name isEqualToString:@"window"]) {
    fprintf(stderr, "window=%ld\n", (long)_window.windowNumber);
  }
}
#endif

@end
