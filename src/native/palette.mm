#import "memory.h"
#import "palette.h"

#import "layouts.h"

using namespace petrel;

namespace {

constexpr CGFloat kPanelWidth = 620;
constexpr CGFloat kFieldHeight = 58;
constexpr CGFloat kRowHeight = 46;
constexpr NSUInteger kMaxRows = 8;

NSImage *Symbol(NSString *name, CGFloat size) {
  NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                 configurationWithPointSize:size
                                                                     weight:NSFontWeightMedium]];
}

BOOL Matches(NSString *haystack, NSString *query) {
  return [haystack rangeOfString:query options:NSCaseInsensitiveSearch | NSDiacriticInsensitiveSearch].location !=
         NSNotFound;
}

}  // namespace

@interface PPaletteItem : NSObject
@property(nonatomic, copy) NSString *title, *subtitle, *symbol;
@property(nonatomic, copy) void (^action)(void);
@end
@implementation PPaletteItem
@end

@interface PPaletteRow : PFlippedView
@property(nonatomic) BOOL selected;
@property(nonatomic, copy) void (^onHover)(void);
@property(nonatomic, copy) void (^onClick)(void);
- (void)configureWith:(PPaletteItem *)item theme:(PTheme *)theme;
@end

@implementation PPaletteRow {
  NSImageView *_icon;
  NSTextField *_title, *_subtitle;
  PFlippedView *_highlight;
  PTheme *_theme;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _highlight = [[PFlippedView alloc] init];
    _highlight.wantsLayer = YES;
    _icon = [[NSImageView alloc] init];
    _title = [NSTextField labelWithString:@""];
    _title.font = [NSFont systemFontOfSize:14 weight:NSFontWeightMedium];
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitle = [NSTextField labelWithString:@""];
    _subtitle.font = [NSFont systemFontOfSize:11.5];
    _subtitle.lineBreakMode = NSLineBreakByTruncatingMiddle;
    for (NSView *view in @[ _highlight, _icon, _title, _subtitle ]) [self addSubview:view];
    NSTrackingArea *area = [[NSTrackingArea alloc]
        initWithRect:NSZeroRect
             options:NSTrackingMouseMoved | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
               owner:self
            userInfo:nil];
    [self addTrackingArea:area];
  }
  return self;
}

- (void)configureWith:(PPaletteItem *)item theme:(PTheme *)theme {
  _theme = theme;
  _highlight.layer.cornerRadius = R(11);
  _icon.image = Symbol(item.symbol ?: @"circle", 15);
  _icon.contentTintColor = theme.accent;
  _title.stringValue = item.title;
  _title.textColor = theme.text;
  _subtitle.stringValue = item.subtitle ?: @"";
  _subtitle.textColor = theme.dim;
  _subtitle.hidden = item.subtitle.length == 0;
  [self refresh];
  [self setNeedsLayout:YES];
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  [self refresh];
}

- (void)refresh {
  _highlight.layer.backgroundColor =
      (_selected ? [_theme.accent colorWithAlphaComponent:0.16] : NSColor.clearColor).CGColor;
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  _highlight.frame = NSInsetRect(b, 8, 2);
  _icon.frame = NSMakeRect(22, (b.size.height - 22) / 2, 22, 22);
  CGFloat x = 58, width = MAX(b.size.width - x - 24, 0);
  if (_subtitle.hidden) {
    _title.frame = NSMakeRect(x, (b.size.height - 18) / 2, width, 18);
  } else {
    _title.frame = NSMakeRect(x, 6, width, 18);
    _subtitle.frame = NSMakeRect(x, 25, width, 15);
  }
}

- (void)mouseMoved:(NSEvent *)event {
  if (!_selected && _onHover) _onHover();
}

- (void)mouseDown:(NSEvent *)event {
  if (_onClick) _onClick();
}

@end

@implementation PPalette {
  __weak PBrowser *_browser;
  PTheme *_theme;
  PFlippedView *_panel;
  NSTextField *_field;
  PFlippedView *_rule;
  PFlippedView *_rows;
  NSArray<PPaletteItem *> *_items;
  NSArray<PPaletteRow *> *_rowViews;
  NSInteger _selection;
  BOOL _presented;
}

- (instancetype)initWithBrowser:(PBrowser *)browser {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _browser = browser;
    self.wantsLayer = YES;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;

    _panel = [[PFlippedView alloc] init];
    _panel.wantsLayer = YES;
    _panel.layer.borderWidth = 1;
    _panel.layer.shadowOpacity = 0.4;
    _panel.layer.shadowRadius = 30;
    _panel.layer.shadowOffset = CGSizeMake(0, -12);

    _field = [[NSTextField alloc] init];
    _field.bordered = NO;
    _field.bezeled = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [NSFont systemFontOfSize:20 weight:NSFontWeightRegular];
    _field.lineBreakMode = NSLineBreakByTruncatingTail;
    _field.usesSingleLineMode = YES;
    _field.cell.scrollable = YES;
    _field.delegate = self;

    _rule = [[PFlippedView alloc] init];
    _rule.wantsLayer = YES;
    _rows = [[PFlippedView alloc] init];
    for (NSView *view in @[ _field, _rule, _rows ]) [_panel addSubview:view];
    [self addSubview:_panel];
  }
  return self;
}

- (BOOL)presented {
  return _presented;
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  _panel.layer.cornerRadius = R(18);
  _panel.layer.backgroundColor = theme.active.CGColor;
  _panel.layer.borderColor = theme.line.CGColor;
  _field.textColor = theme.text;
  _field.placeholderAttributedString = [[NSAttributedString alloc]
      initWithString:@"Onglets, adresses, thèmes, commandes…"
          attributes:@{NSForegroundColorAttributeName : theme.dim, NSFontAttributeName : _field.font}];
  _rule.layer.backgroundColor = theme.line.CGColor;
  if (_presented) [self rebuildRows];
}

#pragma mark - Contenu

- (NSArray<PPaletteItem *> *)commands {
  __weak PBrowser *browser = _browser;  // les lignes gardent ces blocs : sans « weak », la fenêtre ne partirait pas
  NSMutableArray<PPaletteItem *> *list = [NSMutableArray array];
  void (^add)(NSString *, NSString *, NSString *, void (^)(void)) =
      ^(NSString *title, NSString *subtitle, NSString *symbol, void (^action)(void)) {
        PPaletteItem *item = [[PPaletteItem alloc] init];
        item.title = title;
        item.subtitle = subtitle;
        item.symbol = symbol;
        item.action = action;
        [list addObject:item];
      };
  add(@"Nouvel onglet", @"⌘T", @"plus", ^{ [browser newTab:nil]; });
  add(@"Nouvelle fenêtre", @"⌘N", @"macwindow.badge.plus", ^{ [browser newWindow:nil]; });
  add(@"Fermer la fenêtre", @"⇧⌘W", @"xmark.rectangle", ^{ [browser closeWindow:nil]; });
  add(@"Nouvel onglet privé", @"⌘⇧N", @"eye.slash", ^{ [browser newPrivateTab:nil]; });
  add(@"Fermer l’onglet", @"⌘W", @"xmark", ^{ [browser closeCurrentTab:nil]; });
  add(@"Épingler ou détacher l’onglet", @"Onglets", @"pin", ^{ [browser togglePinCurrent:nil]; });
  add(@"Inspecteur", @"⌥⌘I", @"wrench.and.screwdriver", ^{ [browser toggleInspector:nil]; });
  add(@"Endormir les autres onglets", @"Mémoire", @"moon.zzz", ^{ [browser sleepOtherTabs:nil]; });
  add(@"Copier l’adresse de la page", @"⇧⌘C", @"doc.on.doc", ^{ [browser copyAddress:nil]; });
  add(@"Imprimer", @"⌘P", @"printer", ^{ [browser printPage:nil]; });
  add(@"Bloquer les pubs sur ce site (oui / non)", @"Bloqueur", @"shield.lefthalf.filled", ^{ [browser toggleBlockerHere:nil]; });
  add(@"Téléchargements", @"⇧⌘J", @"arrow.down.circle", ^{ [browser toggleDownloads:nil]; });
  add(@"Historique", @"⌘Y", @"clock", ^{ [browser showHistory:nil]; });
  add(@"Ajouter ou retirer des favoris", @"⌘D", @"star", ^{ [browser toggleFavorite:nil]; });
  add(@"Rechercher dans la page", @"⌘F", @"text.magnifyingglass", ^{ [browser findInPage:nil]; });
  add(@"Rouvrir l’onglet fermé", @"⌘⇧T", @"arrow.uturn.backward", ^{ [browser reopenClosedTab:nil]; });
  add(@"Remplir le mot de passe (KeePassXC)", @"⇧⌘L", @"key", ^{ [browser fillPassword:nil]; });
  add(@"Enregistrer le mot de passe dans KeePassXC", @"KeePassXC", @"key.fill", ^{ [browser savePassword:nil]; });
  add(@"Réglages", @"⌘,", @"gearshape", ^{ [browser showSettings:nil]; });
  for (NSDictionary *layout in PLayout.catalog) {
    NSString *identifier = layout[@"id"];
    add([@"Disposition : " stringByAppendingString:layout[@"name"]], layout[@"blurb"], @"rectangle.3.group",
        ^{ [browser setLayoutIdentifier:identifier animated:YES]; });
  }
  for (PTheme *theme in PTheme.all) {
    add([@"Thème : " stringByAppendingString:theme.name], nil, @"paintpalette",
        ^{ [browser setTheme:theme animated:YES]; });
  }
  add(@"Barre latérale : afficher ou masquer", @"⌘B", @"sidebar.left", ^{ [browser toggleSidebar:nil]; });
  add(@"Effacer l’historique…", nil, @"trash", ^{ [browser clearHistory:nil]; });
  add(@"Revoir le tutoriel", nil, @"questionmark.circle", ^{ [browser showTutorial:nil]; });
  add(@"Définir Petrel comme navigateur par défaut", nil, @"checkmark.seal",
      ^{ [browser makeDefaultBrowser:nil]; });
  return list;
}

- (NSArray<PPaletteItem *> *)itemsForQuery:(NSString *)raw {
  __weak PBrowser *browser = _browser;  // les lignes gardent ces blocs : sans « weak », la fenêtre ne partirait pas
  NSString *query = [raw stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSMutableArray<PPaletteItem *> *items = [NSMutableArray array];

  if (query.length) {
    NSURL *target = Resolve(query);
    BOOL isSearch = target && petrel_is_search(target.absoluteString.UTF8String);
    PPaletteItem *go = [[PPaletteItem alloc] init];
    go.title = isSearch ? [NSString stringWithFormat:@"Rechercher « %@ » avec %@", query, Own(petrel_search_name())]
                        : [NSString stringWithFormat:@"Aller à %@", Display(target.absoluteString ?: query)];
    go.subtitle = isSearch ? nil : target.absoluteString;
    go.symbol = isSearch ? @"magnifyingglass" : @"arrow.up.right";
    go.action = ^{ [browser navigateInput:query]; };
    [items addObject:go];
  }

  for (PTab *tab in browser.tabs) {
    NSString *haystack = [NSString stringWithFormat:@"%@ %@ %@", tab.displayTitle, tab.host, tab.url.absoluteString ?: @""];
    if (query.length && !Matches(haystack, query)) continue;
    PPaletteItem *item = [[PPaletteItem alloc] init];
    item.title = tab.displayTitle;
    NSString *kind = tab == browser.selected ? @"Onglet actuel" : @"Onglet";
    NSMutableArray<NSString *> *about = [NSMutableArray arrayWithObject:kind];
    if (tab.host.length) [about addObject:tab.host];
    NSString *memory = MemoryState(tab);
    if (memory.length) [about addObject:memory];
    item.subtitle = [about componentsJoinedByString:@" · "];
    item.symbol = tab.showsStartPage ? @"sparkle" : @"square.on.square";
    PTab *captured = tab;
    item.action = ^{ [browser selectTab:captured]; };
    [items addObject:item];
  }

  NSMutableSet<NSString *> *listed = [NSMutableSet set];
  NSUInteger starred = 0;
  for (NSString *line in [Own(petrel_bookmark_list()) componentsSeparatedByString:@"\n"]) {
    NSArray<NSString *> *cols = [line componentsSeparatedByString:@"\t"];
    if (cols[0].length == 0 || starred == (query.length ? 4u : 3u)) continue;
    NSString *title = cols.count > 1 ? cols[1] : @"";
    if (query.length && !Matches([NSString stringWithFormat:@"%@ %@", title, cols[0]], query)) continue;
    PPaletteItem *item = [[PPaletteItem alloc] init];
    item.title = title.length ? title : Display(cols[0]);
    item.subtitle = [@"Favori · " stringByAppendingString:Display(cols[0])];
    item.symbol = @"star.fill";
    NSString *url = cols[0];
    item.action = ^{ [browser navigateInput:url]; };
    [items addObject:item];
    [listed addObject:url];
    starred++;
  }

  if (query.length) {
    NSMutableSet<NSString *> *open = [NSMutableSet set];
    for (PTab *tab in browser.tabs) {
      if (tab.url.absoluteString) [open addObject:tab.url.absoluteString];
    }
    NSUInteger recalled = 0;
    for (NSArray<NSString *> *hit in HistoryQuery(query, 6)) {
      if ([open containsObject:hit[0]] || [listed containsObject:hit[0]] || recalled == 3) continue;
      PPaletteItem *item = [[PPaletteItem alloc] init];
      item.title = hit[1].length ? hit[1] : Display(hit[0]);
      item.subtitle = [@"Historique · " stringByAppendingString:Display(hit[0])];
      item.symbol = @"clock.arrow.circlepath";
      NSString *url = hit[0];
      item.action = ^{ [browser navigateInput:url]; };
      [items addObject:item];
      recalled++;
    }
  }

  NSArray<PPaletteItem *> *commands = [self commands];
  NSUInteger shown = 0;
  for (PPaletteItem *command in commands) {
    if (query.length ? !Matches(command.title, query) : shown >= 3) continue;
    [items addObject:command];
    shown++;
  }
  return items.count > kMaxRows ? [items subarrayWithRange:NSMakeRange(0, kMaxRows)] : items;
}

- (void)rebuildRows {
  _items = [self itemsForQuery:_field.stringValue];
  // Petite fenêtre : seulement les lignes qui se voient, pour que les flèches ne sortent pas du panneau.
  NSUInteger fit = (NSUInteger)MAX(1, floor((NSHeight(self.bounds) - kFieldHeight - 32) / kRowHeight));
  if (_items.count > fit) _items = [_items subarrayWithRange:NSMakeRange(0, fit)];
  for (NSView *view in [_rows.subviews copy]) [view removeFromSuperview];
  NSMutableArray<PPaletteRow *> *views = [NSMutableArray array];
  CGFloat y = 0;
  for (NSUInteger i = 0; i < _items.count; i++) {
    PPaletteRow *row = [[PPaletteRow alloc] initWithFrame:NSMakeRect(0, y, self.panelWidth, kRowHeight)];
    [row configureWith:_items[i] theme:_theme];
    __weak PPalette *weakSelf = self;
    row.onHover = ^{ [weakSelf selectIndex:(NSInteger)i]; };
    row.onClick = ^{
      [weakSelf selectIndex:(NSInteger)i];
      [weakSelf activate];
    };
    [_rows addSubview:row];
    [views addObject:row];
    y += kRowHeight;
  }
  _rowViews = views;
  _selection = 0;
  if (views.count) views[0].selected = YES;

  CGFloat rowsHeight = _items.count ? y + 8 : 0;
  _rule.hidden = _items.count == 0;
  _rows.frame = NSMakeRect(0, kFieldHeight + 1, self.panelWidth, rowsHeight);
  NSRect panel = _panel.frame;
  panel.size = NSMakeSize(self.panelWidth, kFieldHeight + (rowsHeight ? 1 + rowsHeight : 0));
  _panel.frame = panel;
  self.needsLayout = YES;
}

// Jamais plus large que la fenêtre : un gestionnaire comme yabai la réduit beaucoup.
- (CGFloat)panelWidth {
  return MIN(kPanelWidth, NSWidth(self.bounds) - 16);
}

- (void)selectIndex:(NSInteger)index {
  if (_rowViews.count == 0) return;
  index = MAX(0, MIN(index, (NSInteger)_rowViews.count - 1));
  _rowViews[_selection].selected = NO;
  _selection = index;
  _rowViews[_selection].selected = YES;
}

- (void)activate {
  if (_selection < 0 || _selection >= (NSInteger)_items.count) return;
  void (^action)(void) = _items[_selection].action;
  [self dismissRestoringFocus:NO];
  if (action) action();
}

#pragma mark - Présentation

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  CGFloat width = self.panelWidth;
  NSRect panel = _panel.frame;
  panel.size.width = width;
  CGFloat top = MAX(b.size.height * 0.16, 56);
  panel.origin = NSMakePoint((b.size.width - width) / 2, MAX(8, MIN(top, b.size.height - panel.size.height - 8)));
  _panel.frame = panel;
  _field.frame = NSMakeRect(24, (kFieldHeight - 26) / 2, width - 48, 26);
  _rule.frame = NSMakeRect(16, kFieldHeight, width - 32, 1);
  [_rows setFrameSize:NSMakeSize(width, NSHeight(_rows.frame))];
  for (NSView *row in _rows.subviews) [row setFrameSize:NSMakeSize(width, kRowHeight)];
}

- (void)presentInView:(NSView *)root {
  if (_presented) return;
  _presented = YES;
  _theme = _browser.theme;
  [self applyTheme:_theme];
  self.frame = root.bounds;
  [root addSubview:self];
  _field.stringValue = @"";
  [self rebuildRows];
  [self layoutSubtreeIfNeeded];

  self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0].CGColor;
  NSRect final = _panel.frame;
  _panel.frame = NSOffsetRect(final, 0, -14);
  _panel.alphaValue = 0;
  Animate(0.32, ^{
    self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0.32].CGColor;
    self->_panel.frame = final;
    self->_panel.alphaValue = 1;
  });
  [self.window makeFirstResponder:_field];
}

- (void)dismiss {
  [self dismissRestoringFocus:YES];
}

- (void)dismissRestoringFocus:(BOOL)restore {
  if (!_presented) return;
  _presented = NO;
  Animate(0.18, ^{
    self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0].CGColor;
    self->_panel.alphaValue = 0;
  }, ^{
    if (!self->_presented) [self removeFromSuperview];
  });
  if (restore) [_browser focusPage];
}

- (void)setQuery:(NSString *)query {
  _field.stringValue = query;
  [self rebuildRows];
}

- (void)mouseDown:(NSEvent *)event {
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  if (!NSPointInRect(p, _panel.frame)) [self dismiss];
}

#pragma mark - Saisie

- (void)controlTextDidChange:(NSNotification *)note {
  [self rebuildRows];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command {
  if (command == @selector(moveDown:)) {
    [self selectIndex:_selection + 1];
  } else if (command == @selector(moveUp:)) {
    [self selectIndex:_selection - 1];
  } else if (command == @selector(insertNewline:)) {
    [self activate];
  } else if (command == @selector(cancelOperation:)) {
    [self dismiss];
  } else {
    return NO;
  }
  return YES;
}

@end
