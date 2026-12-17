#import "layouts.h"

#import "favorites.h"

using namespace petrel;

namespace {

PIconButton *Button(PBrowser *browser, NSString *symbol, NSString *tip, SEL action) {
  return [PIconButton symbol:symbol tip:tip target:browser action:action];
}

void SyncReload(PIconButton *button, BOOL loading) {
  [button setSymbol:loading ? @"xmark" : @"arrow.clockwise" tip:loading ? @"Arrêter" : @"Recharger"];
}

NSTextField *TitleLabel() {
  NSTextField *label = [NSTextField labelWithString:@""];
  label.font = [NSFont systemFontOfSize:T(12) weight:NSFontWeightMedium];
  label.alignment = NSTextAlignmentCenter;
  label.lineBreakMode = NSLineBreakByTruncatingTail;
  return label;
}

}  // namespace

@interface PLayout ()
- (void)build;
- (void)teardown;
@end

@implementation PLayout

+ (NSArray<NSDictionary<NSString *, NSString *> *> *)catalog {
  return @[
    @{@"id" : @"classic", @"name" : @"Classique", @"blurb" : @"Onglets en haut, adresse dessous."},
    @{@"id" : @"sidebar", @"name" : @"Latéral", @"blurb" : @"Onglets à gauche, dans une barre repliable."},
    @{@"id" : @"island", @"name" : @"Îlot", @"blurb" : @"Une pilule flottante qui se cache pendant la lecture."},
    @{@"id" : @"zen", @"name" : @"Zen", @"blurb" : @"Rien à l’écran. Tout passe par ⌘K."},
  ];
}

+ (PLayout *)layoutWithIdentifier:(NSString *)identifier browser:(PBrowser *)browser {
  Class cls = NSClassFromString(@{
    @"classic" : @"PClassicLayout",
    @"sidebar" : @"PSidebarLayout",
    @"island" : @"PIslandLayout",
    @"zen" : @"PZenLayout",
  }[identifier] ?: @"PClassicLayout");
  PLayout *layout = [[cls alloc] init];
  layout.browser = browser;
  return layout;
}

- (CGFloat)webRadius {
  return R(12);
}

- (void)installIn:(NSView *)host {
  _container = [[PPassthroughView alloc] initWithFrame:host.bounds];
  [host addSubview:_container];
  [self build];
  [self applyTheme:self.browser.theme];
  [self tabsChanged:NO];
  [self selectionChanged];
}

- (void)uninstall {
  [self teardown];
  [_container removeFromSuperview];
  _container = nil;
}

- (void)build {
}
- (void)teardown {
}
- (NSRect)layoutInBounds:(NSRect)bounds {
  _container.frame = bounds;
  return bounds;
}
- (void)tabsChanged:(BOOL)animated {
}
- (void)tabUpdated:(PTab *)tab {
}
- (void)selectionChanged {
}
- (void)applyTheme:(PTheme *)theme {
}
- (void)focusAddress {
}
- (void)toggleSidebar {
}
- (void)favoritesChanged {
}

@end

#pragma mark - Classique

@interface PClassicLayout : PLayout
@end

@implementation PClassicLayout {
  PTabListView *_list;
  PIconButton *_plus, *_back, *_forward, *_reload, *_gear;
  PAddressBar *_bar;
  PFavoritesBar *_favorites;
  PFlippedView *_rule;
}

static CGFloat ClassicStrip() { return S(40); }
static CGFloat ClassicToolbar() { return S(44); }

- (CGFloat)webRadius {
  return 0;
}

- (void)build {
  __weak PBrowser *browser = self.browser;  // les blocs ne doivent pas retenir leur fenêtre
  _list = [[PTabListView alloc] initWithFrame:NSZeroRect style:PTabStyleChip];
  _list.host = browser;
  _plus = Button(browser, @"plus", @"Nouvel onglet", @selector(newTab:));
  _back = Button(browser, @"chevron.left", @"Précédent", @selector(goBack:));
  _forward = Button(browser, @"chevron.right", @"Suivant", @selector(goForward:));
  _reload = Button(browser, @"arrow.clockwise", @"Recharger", @selector(reloadOrStop:));
  _gear = Button(browser, @"gearshape", @"Réglages", @selector(toggleQuickSettings:));
  _bar = [[PAddressBar alloc] init];
  _bar.onSubmit = ^(NSString *text) { [browser navigateInput:text]; };
  _bar.onCancel = ^{ [browser focusPage]; };
  _bar.onStar = ^{ [browser toggleFavorite:nil]; };
  _bar.onShield = ^{ [browser toggleBlockerHere:nil]; };
  _bar.onZoom = ^{ [browser zoomReset:nil]; };
  _bar.onKey = ^{ [browser fillPassword:nil]; };
  _favorites = [[PFavoritesBar alloc] initWithTiles:NO];
  _favorites.onOpen = ^(NSString *url, BOOL newTab) { [browser openFavorite:url newTab:newTab]; };
  _favorites.onRemove = ^(NSString *url) { [browser removeFavorite:url]; };
  _favorites.onRename = ^(NSString *url, NSString *title) { [browser renameFavorite:url title:title]; };
  [_favorites reload];
  _rule = [[PFlippedView alloc] init];
  _rule.wantsLayer = YES;
  for (NSView *view in @[ _list, _plus, _back, _forward, _reload, _gear, _bar, _favorites, _rule ]) [self.container addSubview:view];
}

- (NSRect)layoutInBounds:(NSRect)bounds {
  [super layoutInBounds:bounds];
  CGFloat w = bounds.size.width;
  CGFloat chrome = ClassicStrip() + ClassicToolbar();

  CGFloat left = 84, rightPad = 12 + 30 + 42;
  CGFloat listWidth = MAX(MIN([_list contentLength], w - left - rightPad), 0);
  _list.frame = NSMakeRect(left, 0, listWidth, ClassicStrip());
  _plus.frame = NSMakeRect(left + listWidth + 4, (ClassicStrip() - 30) / 2, 30, 30);
  _gear.frame = NSMakeRect(w - 40, (ClassicStrip() - 30) / 2, 30, 30);

  CGFloat y = ClassicStrip() + (ClassicToolbar() - 30) / 2;
  _back.frame = NSMakeRect(12, y, 30, 30);
  _forward.frame = NSMakeRect(44, y, 30, 30);
  _reload.frame = NSMakeRect(76, y, 30, 30);
  _bar.frame = NSMakeRect(114, ClassicStrip() + (ClassicToolbar() - S(32)) / 2, MAX(w - 114 - 14, 60), S(32));
  CGFloat favorites = [_favorites heightForWidth:w - 20];
  _favorites.frame = NSMakeRect(10, chrome, w - 20, favorites);
  chrome += favorites;
  _rule.frame = NSMakeRect(0, chrome - 1, w, 1);
  return NSMakeRect(0, chrome, w, bounds.size.height - chrome);
}

- (void)syncNav {
  PTab *tab = self.browser.selected;
  _back.enabled = tab.canGoBack;
  _forward.enabled = tab.canGoForward;
  SyncReload(_reload, tab.loading);
  [_bar setURL:tab.url startPage:tab.showsStartPage];
  [_bar setProgress:tab.progress loading:tab.loading];
  [_bar setZoom:self.browser.zoomBadge];
}

- (void)tabsChanged:(BOOL)animated {
  [_list reloadAnimated:animated];
}

- (void)tabUpdated:(PTab *)tab {
  [_list refreshTab:tab];
  if (tab == self.browser.selected) [self syncNav];
}

- (void)selectionChanged {
  [_list updateSelection];
  [self syncNav];
}

- (void)applyTheme:(PTheme *)theme {
  for (PIconButton *button in @[ _plus, _back, _forward, _reload, _gear ]) [button applyTheme:theme];
  [_bar applyTheme:theme];
  [_list applyTheme:theme];
  [_favorites applyTheme:theme];
  _rule.layer.backgroundColor = theme.line.CGColor;
}

- (void)favoritesChanged {
  [_favorites reload];
}

- (void)focusAddress {
  [_bar focus];
}

@end

#pragma mark - Latéral

@interface PSidebarLayout : PLayout
@end

@implementation PSidebarLayout {
  PFlippedView *_panel;
  PTabListView *_list;
  PIconButton *_toggle, *_back, *_forward, *_reload, *_new, *_gear;
  PAddressBar *_bar;
  PFavoritesBar *_favorites;
  NSTextField *_title;
  BOOL _collapsed;
}

static CGFloat PanelWidth() { return S(256); }

- (void)build {
  __weak PBrowser *browser = self.browser;  // les blocs ne doivent pas retenir leur fenêtre
  _collapsed = [Setting(@"sidebar.collapsed") isEqualToString:@"1"];

  _panel = [[PFlippedView alloc] init];
  _list = [[PTabListView alloc] initWithFrame:NSZeroRect style:PTabStyleRow];
  _list.host = browser;
  _toggle = Button(browser, @"sidebar.left", @"Barre latérale (⌘B)", @selector(toggleSidebar:));
  _back = Button(browser, @"chevron.left", @"Précédent", @selector(goBack:));
  _forward = Button(browser, @"chevron.right", @"Suivant", @selector(goForward:));
  _reload = Button(browser, @"arrow.clockwise", @"Recharger", @selector(reloadOrStop:));
  _new = Button(browser, @"plus", @"Nouvel onglet (⌘T)", @selector(newTab:));
  _new.imagePosition = NSImageLeft;
  _new.alignment = NSTextAlignmentLeft;
  _gear = Button(browser, @"gearshape", @"Réglages", @selector(toggleQuickSettings:));
  _bar = [[PAddressBar alloc] init];
  _bar.onSubmit = ^(NSString *text) { [browser navigateInput:text]; };
  _bar.onCancel = ^{ [browser focusPage]; };
  _bar.onStar = ^{ [browser toggleFavorite:nil]; };
  _bar.onShield = ^{ [browser toggleBlockerHere:nil]; };
  _bar.onZoom = ^{ [browser zoomReset:nil]; };
  _bar.onKey = ^{ [browser fillPassword:nil]; };
  _favorites = [[PFavoritesBar alloc] initWithTiles:YES];
  _favorites.onOpen = ^(NSString *url, BOOL newTab) { [browser openFavorite:url newTab:newTab]; };
  _favorites.onRemove = ^(NSString *url) { [browser removeFavorite:url]; };
  _favorites.onRename = ^(NSString *url, NSString *title) { [browser renameFavorite:url title:title]; };
  [_favorites reload];
  _title = TitleLabel();
  _title.alignment = NSTextAlignmentLeft;

  for (NSView *view in @[ _list, _back, _forward, _reload, _bar, _favorites, _new, _gear ]) [_panel addSubview:view];
  [self.container addSubview:_panel];
  [self.container addSubview:_toggle];
}

- (NSRect)layoutInBounds:(NSRect)bounds {
  [super layoutInBounds:bounds];
  CGFloat w = bounds.size.width, h = bounds.size.height;
  _panel.frame = NSMakeRect(_collapsed ? -PanelWidth() : 0, 0, PanelWidth(), h);
  _panel.alphaValue = _collapsed ? 0 : 1;

  _back.frame = NSMakeRect(78, 5, 30, 30);
  _forward.frame = NSMakeRect(110, 5, 30, 30);
  _reload.frame = NSMakeRect(142, 5, 30, 30);
  CGFloat row = S(34), listTop = 46 + row + 10;
  _bar.frame = NSMakeRect(12, 46, PanelWidth() - 24, row);
  CGFloat favorites = [_favorites heightForWidth:PanelWidth() - 24];
  _favorites.frame = NSMakeRect(12, listTop, PanelWidth() - 24, favorites);
  if (favorites > 0) listTop += favorites + 10;
  _list.frame = NSMakeRect(8, listTop, PanelWidth() - 16, MAX(h - listTop - 54, 0));
  _new.frame = NSMakeRect(8, h - 46, PanelWidth() - 16, row);
  _gear.frame = NSMakeRect(PanelWidth() - 74, 5, 30, 30);
  _toggle.frame = _collapsed ? NSMakeRect(84, 5, 30, 30) : NSMakeRect(PanelWidth() - 42, 5, 30, 30);

  if (_collapsed) return NSMakeRect(8, 40, w - 16, h - 48);
  return NSMakeRect(PanelWidth(), 8, w - PanelWidth() - 8, h - 16);
}

- (void)toggleSidebar {
  _collapsed = !_collapsed;
  SetSetting(@"sidebar.collapsed", _collapsed ? @"1" : @"0");
  [self.browser relayoutAnimated:YES];
}

- (void)syncNav {
  PTab *tab = self.browser.selected;
  _back.enabled = tab.canGoBack;
  _forward.enabled = tab.canGoForward;
  SyncReload(_reload, tab.loading);
  [_bar setURL:tab.url startPage:tab.showsStartPage];
  [_bar setProgress:tab.progress loading:tab.loading];
  [_bar setZoom:self.browser.zoomBadge];
}

- (void)tabsChanged:(BOOL)animated {
  [_list reloadAnimated:animated];
}

- (void)tabUpdated:(PTab *)tab {
  [_list refreshTab:tab];
  if (tab == self.browser.selected) [self syncNav];
}

- (void)selectionChanged {
  [_list updateSelection];
  [self syncNav];
}

- (void)applyTheme:(PTheme *)theme {
  for (PIconButton *button in @[ _toggle, _back, _forward, _reload, _new, _gear ]) [button applyTheme:theme];
  _new.attributedTitle = [[NSAttributedString alloc]
      initWithString:@"  Nouvel onglet"
          attributes:@{
            NSForegroundColorAttributeName : theme.dim,
            NSFontAttributeName : [NSFont systemFontOfSize:T(12.5) weight:NSFontWeightMedium],
          }];
  [_bar applyTheme:theme];
  [_list applyTheme:theme];
  [_favorites applyTheme:theme];
}

- (void)favoritesChanged {
  [_favorites reload];
}

- (void)focusAddress {
  if (_collapsed) {
    [self.browser showPalette:nil];
  } else {
    [_bar focus];
  }
}

@end

#pragma mark - Îlot et Zen

@interface PIslandLayout : PLayout
- (BOOL)hasPill;
@end

@implementation PIslandLayout {
  NSTextField *_title;
  PIconButton *_gear;
  PProgressLine *_progress;
  PFlippedView *_pillShadow;
  NSVisualEffectView *_pill;
  PFlippedView *_tint;
  PFlippedView *_handle;
  PTabListView *_list;
  PIconButton *_back, *_forward, *_plus;
  PAddressBar *_bar;
  NSTimer *_idle;
  id _monitor;
  BOOL _pillVisible;
  BOOL _ready;
  NSSize _size;
}

static CGFloat Strip() { return S(36); }
static CGFloat PillHeight() { return S(46); }

- (BOOL)hasPill {
  return YES;
}

- (void)build {
  __weak PBrowser *browser = self.browser;  // les blocs ne doivent pas retenir leur fenêtre
  _title = TitleLabel();
  _progress = [[PProgressLine alloc] init];
  _gear = Button(browser, @"gearshape", @"Réglages", @selector(toggleQuickSettings:));
  [self.container addSubview:_title];
  [self.container addSubview:_progress];
  [self.container addSubview:_gear];
  if (!self.hasPill) return;

  _list = [[PTabListView alloc] initWithFrame:NSZeroRect style:PTabStyleDot];
  _list.host = browser;
  _back = Button(browser, @"chevron.left", @"Précédent", @selector(goBack:));
  _forward = Button(browser, @"chevron.right", @"Suivant", @selector(goForward:));
  _plus = Button(browser, @"plus", @"Nouvel onglet (⌘T)", @selector(newTab:));
  _bar = [[PAddressBar alloc] init];
  _bar.onSubmit = ^(NSString *text) { [browser navigateInput:text]; };
  _bar.onCancel = ^{ [browser focusPage]; };
  _bar.onStar = ^{ [browser toggleFavorite:nil]; };
  _bar.onShield = ^{ [browser toggleBlockerHere:nil]; };
  _bar.onZoom = ^{ [browser zoomReset:nil]; };
  _bar.onKey = ^{ [browser fillPassword:nil]; };

  _pillShadow = [[PFlippedView alloc] init];
  _pillShadow.wantsLayer = YES;
  _pillShadow.layer.shadowOpacity = 0.34;
  _pillShadow.layer.shadowRadius = 18;
  _pillShadow.layer.shadowOffset = CGSizeMake(0, -6);
  _pill = [[NSVisualEffectView alloc] init];
  _pill.material = NSVisualEffectMaterialHUDWindow;
  _pill.blendingMode = NSVisualEffectBlendingModeWithinWindow;
  _pill.state = NSVisualEffectStateActive;
  _pill.wantsLayer = YES;
  _pill.layer.cornerRadius = MIN(PillHeight() / 2, R(23));
  _pill.layer.masksToBounds = YES;
  _pill.layer.borderWidth = 1;
  _tint = [[PFlippedView alloc] init];
  _tint.wantsLayer = YES;
  _handle = [[PFlippedView alloc] init];
  _handle.wantsLayer = YES;
  _handle.layer.cornerRadius = 2;
  _handle.alphaValue = 0;

  for (NSView *view in @[ _tint, _back, _forward, _bar, _list, _plus ]) [_pill addSubview:view];
  [_pillShadow addSubview:_pill];
  [self.container addSubview:_handle];
  [self.container addSubview:_pillShadow];

  self.container.window.acceptsMouseMovedEvents = YES;
  __weak PIslandLayout *weakSelf = self;
  _monitor = [NSEvent addLocalMonitorForEventsMatchingMask:NSEventMaskMouseMoved
                                                   handler:^NSEvent *(NSEvent *event) {
                                                     [weakSelf mouseMoved:event];
                                                     return event;
                                                   }];
  _pillVisible = YES;
  [self scheduleHide];
}

- (void)teardown {
  [_idle invalidate];
  _idle = nil;
  if (_monitor) [NSEvent removeMonitor:_monitor];
  _monitor = nil;
}

- (NSRect)layoutInBounds:(NSRect)bounds {
  [super layoutInBounds:bounds];
  _size = bounds.size;
  CGFloat w = bounds.size.width, h = bounds.size.height;
  _title.frame = NSMakeRect(96, 9, MAX(w - 192, 0), 18);
  _gear.frame = NSMakeRect(w - 40, 3, 30, 30);
  NSRect card = NSMakeRect(8, Strip(), w - 16, h - Strip() - 8);
  _progress.frame = NSMakeRect(card.origin.x, Strip(), card.size.width, 2);
  if (self.hasPill) [self layoutPill];
  return card;
}

- (void)layoutPill {
  CGFloat w = _size.width, h = _size.height;
  CGFloat barWidth = MAX(180, MIN(320, w * 0.26));
  CGFloat dots = MIN([_list contentLength], 7 * 36);
  CGFloat width = 12 + 30 + 2 + 30 + 8 + barWidth + 10 + dots + (dots > 0 ? 6 : 0) + 30 + 12;
  width = MIN(width, w - 24);
  CGFloat x = (w - width) / 2;
  CGFloat y = _pillVisible ? h - PillHeight() - 20 : h + 8;

  _pillShadow.frame = NSMakeRect(x, y, width, PillHeight());
  _pillShadow.alphaValue = _pillVisible ? 1 : 0;
  _pill.frame = _pillShadow.bounds;
  _tint.frame = _pill.bounds;
  CGFloat mid = (PillHeight() - 30) / 2;
  _back.frame = NSMakeRect(12, mid, 30, 30);
  _forward.frame = NSMakeRect(44, mid, 30, 30);
  _bar.frame = NSMakeRect(82, (PillHeight() - S(32)) / 2, barWidth, S(32));
  _list.frame = NSMakeRect(82 + barWidth + 10, 0, dots, PillHeight());
  _plus.frame = NSMakeRect(width - 42, mid, 30, 30);
  _handle.frame = NSMakeRect(w / 2 - 24, h - 14, 48, 4);
  _handle.alphaValue = _pillVisible ? 0 : 0.5;
}

#pragma mark Pilule qui se cache

- (void)mouseMoved:(NSEvent *)event {
  if (event.window != self.container.window) return;
  NSPoint p = [self.container convertPoint:event.locationInWindow fromView:nil];
  NSRect pill = NSInsetRect(_pillShadow.frame, -12, -12);
  if (_pillVisible) {
    if (NSPointInRect(p, pill)) [self scheduleHide];
    return;
  }
  BOOL nearBottom = p.y > _size.height - 70 && fabs(p.x - _size.width / 2) < 260;
  if (nearBottom) [self setPillVisible:YES];
}

- (void)setPillVisible:(BOOL)visible {
  if (!self.hasPill) return;
  if (visible) [self scheduleHide];
  if (_pillVisible == visible) return;
  _pillVisible = visible;
  Animate(0.45, ^{ [self layoutPill]; });
}

- (void)scheduleHide {
  [_idle invalidate];
  __weak PIslandLayout *weakSelf = self;
  _idle = [NSTimer scheduledTimerWithTimeInterval:3.4 repeats:NO block:^(NSTimer *timer) {
    PIslandLayout *strongSelf = weakSelf;
    if (!strongSelf) return;
    NSWindow *window = strongSelf.container.window;
    NSPoint mouse = [strongSelf.container convertPoint:[window convertPointFromScreen:NSEvent.mouseLocation]
                                              fromView:nil];
    BOOL over = NSPointInRect(mouse, NSInsetRect(strongSelf->_pillShadow.frame, -12, -12));
    if (strongSelf->_bar.editing || over) {
      [strongSelf scheduleHide];
    } else {
      [strongSelf setPillVisible:NO];
    }
  }];
}

#pragma mark État

- (void)syncNav {
  PTab *tab = self.browser.selected;
  _title.stringValue = tab.displayTitle ?: @"";
  _back.enabled = tab.canGoBack;
  _forward.enabled = tab.canGoForward;
  [_bar setURL:tab.url startPage:tab.showsStartPage];
  [_bar setProgress:tab.progress loading:tab.loading];
  [_bar setZoom:self.browser.zoomBadge];
  [_progress setProgress:tab.progress loading:tab.loading];
}

- (void)tabsChanged:(BOOL)animated {
  [_list reloadAnimated:animated];
  [self setPillVisible:YES];
}

- (void)tabUpdated:(PTab *)tab {
  [_list refreshTab:tab];
  if (tab == self.browser.selected) [self syncNav];
}

- (void)selectionChanged {
  [_list updateSelection];
  [self syncNav];
  if (self.hasPill) {
    [self setPillVisible:YES];
  } else if (_ready) {
    NSArray<PTab *> *tabs = self.browser.tabs;
    NSUInteger index = [tabs indexOfObject:self.browser.selected];
    NSString *text = [NSString stringWithFormat:@"%lu/%lu · %@", (unsigned long)index + 1,
                                                (unsigned long)tabs.count, self.browser.selected.displayTitle];
    [self.browser toast:text symbol:nil top:YES action:nil];
  }
  _ready = YES;
}

- (void)applyTheme:(PTheme *)theme {
  _title.textColor = theme.dim;
  [_gear applyTheme:theme];
  [_progress applyTheme:theme];
  for (PIconButton *button in @[ _back ?: [NSNull null], _forward ?: [NSNull null], _plus ?: [NSNull null] ]) {
    if ([button isKindOfClass:PIconButton.class]) [button applyTheme:theme];
  }
  [_bar applyTheme:theme];
  [_list applyTheme:theme];
  _tint.layer.backgroundColor = [theme.active colorWithAlphaComponent:theme.dark ? 0.45 : 0.6].CGColor;
  _pill.layer.borderColor = theme.line.CGColor;
  _handle.layer.backgroundColor = theme.dim.CGColor;
}

- (void)focusAddress {
  if (!self.hasPill) {
    [self.browser showPalette:nil];
    return;
  }
  [self setPillVisible:YES];
  [_bar focus];
}

@end

@interface PZenLayout : PIslandLayout
@end

@implementation PZenLayout
- (BOOL)hasPill {
  return NO;
}
@end
