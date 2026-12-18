#import "favorites.h"

#import "websettings.h"

#import "favicon.h"
#import "petrel.h"

using namespace petrel;

namespace {

// FNV-1a : teinte stable pour la lettre de repli.
uint32_t StableHash(NSString *text) {
  uint32_t hash = 2166136261u;
  for (const char *p = text.UTF8String; p && *p; ++p) hash = (hash ^ (uint8_t)*p) * 16777619u;
  return hash;
}

NSString *Letter(NSString *host) {
  for (NSUInteger i = 0; i < host.length; i++) {
    unichar c = [host characterAtIndex:i];
    if ([NSCharacterSet.letterCharacterSet characterIsMember:c] ||
        [NSCharacterSet.decimalDigitCharacterSet characterIsMember:c]) {
      return [[host substringWithRange:NSMakeRange(i, 1)] uppercaseString];
    }
  }
  return @"•";
}

}  // namespace

@interface PFavoriteChip : PFlippedView
@property(nonatomic, copy) NSString *url;
@property(nonatomic, copy) void (^onOpen)(NSString *url, BOOL newTab);
@property(nonatomic, copy) void (^onRemove)(NSString *url);
@property(nonatomic, copy) void (^onRename)(NSString *url, NSString *title);
@property(nonatomic, copy) void (^onDrag)(PFavoriteChip *, NSEvent *, int phase);
@property(nonatomic, readonly) NSPoint downPoint;
- (instancetype)initWithURL:(NSString *)url title:(NSString *)title tile:(BOOL)tile;
- (CGFloat)idealWidth;
- (void)applyTheme:(PTheme *)theme;
@end

@implementation PFavoriteChip {
  NSView *_badge;
  NSImageView *_icon;
  NSTextField *_letter, *_title;
  BOOL _tile, _hover;
  PTheme *_theme;
  NSTrackingArea *_area;
  NSString *_host, *_name;
  NSPoint _downPoint;
  BOOL _dragging, _openInTab;
}

- (instancetype)initWithURL:(NSString *)url title:(NSString *)title tile:(BOOL)tile {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 100, 26)])) {
    _url = [url copy];
    _tile = tile;
    _host = Display(url);
    _name = [title copy];
    self.wantsLayer = YES;
    self.toolTip = title.length ? [NSString stringWithFormat:@"%@\n%@", title, url] : url;

    _badge = [[PFlippedView alloc] init];
    _badge.wantsLayer = YES;
    [self addSubview:_badge];
    _letter = [NSTextField labelWithString:Letter(_host)];
    _letter.font = [NSFont systemFontOfSize:9.5 weight:NSFontWeightBold];
    _letter.alignment = NSTextAlignmentCenter;
    _letter.textColor = [NSColor colorWithCalibratedWhite:0.06 alpha:0.82];
    [_badge addSubview:_letter];
    _icon = [[NSImageView alloc] init];
    _icon.imageScaling = NSImageScaleProportionallyDown;
    [_badge addSubview:_icon];

    if (!tile) {
      _title = [NSTextField labelWithString:title.length ? title : _host];
      _title.font = [NSFont systemFontOfSize:T(12) weight:NSFontWeightMedium];
      _title.lineBreakMode = NSLineBreakByTruncatingTail;
      [self addSubview:_title];
    }
    [self refreshIcon];
  }
  return self;
}

- (CGFloat)idealWidth {
  if (_tile) return S(34);
  NSSize text = [_title.stringValue sizeWithAttributes:@{NSFontAttributeName : _title.font}];
  return MIN(ceil(text.width) + 8 + S(16) + 20, 180);
}

- (void)refreshIcon {
  NSImage *icon = [PFavicons iconForURL:[NSURL URLWithString:_url]];
  _icon.image = icon;
  _icon.hidden = icon == nil;
  _letter.hidden = icon != nil;
  CGFloat hue = (StableHash(_host) % 360) / 360.0;
  _badge.layer.backgroundColor =
      (icon ? [NSColor colorWithCalibratedWhite:1 alpha:0.92]
            : [NSColor colorWithHue:hue saturation:0.55 brightness:0.86 alpha:1]).CGColor;
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  _title.textColor = theme.text;
  [self refreshIcon];
  [self refresh];
}

- (void)refresh {
  self.layer.backgroundColor = (_hover ? _theme.surface : NSColor.clearColor).CGColor;
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  self.layer.cornerRadius = MIN(R(9), b.size.height / 2);
  CGFloat badge = S(16);
  CGFloat x = _tile ? (b.size.width - badge) / 2 : 8;
  _badge.frame = NSMakeRect(x, (b.size.height - badge) / 2, badge, badge);
  _badge.layer.cornerRadius = MIN(badge / 2, R(5));
  _icon.frame = NSInsetRect(_badge.bounds, 1, 1);
  _letter.frame = NSMakeRect(0, (badge - 12) / 2, badge, 12);
  if (_title) {
    CGFloat tx = x + badge + 6;
    _title.frame = NSMakeRect(tx, (b.size.height - 16) / 2, MAX(b.size.width - tx - 8, 0), 16);
  }
}

- (void)updateTrackingAreas {
  [super updateTrackingAreas];
  if (_area) [self removeTrackingArea:_area];
  _area = [[NSTrackingArea alloc]
      initWithRect:NSZeroRect
           options:NSTrackingMouseEnteredAndExited | NSTrackingActiveInKeyWindow | NSTrackingInVisibleRect
             owner:self
          userInfo:nil];
  [self addTrackingArea:_area];
}

- (void)mouseEntered:(NSEvent *)event {
  _hover = YES;
  [self refresh];
}

- (void)mouseExited:(NSEvent *)event {
  _hover = NO;
  [self refresh];
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

- (NSPoint)downPoint {
  return _downPoint;
}

// Un clic ouvre au relâchement : un glisser ne doit pas naviguer.
- (void)mouseDown:(NSEvent *)event {
  _downPoint = event.locationInWindow;
  _dragging = NO;
  _openInTab = (event.modifierFlags & NSEventModifierFlagCommand) != 0;
}

- (void)mouseDragged:(NSEvent *)event {
  if (!_onDrag) return;
  if (!_dragging) {
    NSPoint now = event.locationInWindow;
    if (hypot(now.x - _downPoint.x, now.y - _downPoint.y) < kDragThreshold) return;
    _dragging = YES;
    _onDrag(self, event, 0);
  }
  _onDrag(self, event, 1);
}

- (void)mouseUp:(NSEvent *)event {
  if (_dragging) {
    _dragging = NO;
    if (_onDrag) _onDrag(self, event, 2);
    return;
  }
  NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
  if (NSPointInRect(p, self.bounds) && _onOpen) _onOpen(_url, _openInTab);
}

- (void)otherMouseUp:(NSEvent *)event {
  if (event.buttonNumber == 2 && _onOpen) _onOpen(_url, YES);
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
  NSMenu *menu = [[NSMenu alloc] init];
  [menu addItemWithTitle:@"Ouvrir" action:@selector(openHere:) keyEquivalent:@""].target = self;
  [menu addItemWithTitle:@"Ouvrir dans un nouvel onglet" action:@selector(openInTab:) keyEquivalent:@""].target = self;
  [menu addItem:NSMenuItem.separatorItem];
  [menu addItemWithTitle:@"Renommer…" action:@selector(renameMe:) keyEquivalent:@""].target = self;
  [menu addItemWithTitle:@"Retirer des favoris" action:@selector(removeMe:) keyEquivalent:@""].target = self;
  return menu;
}

- (void)openHere:(id)sender {
  if (_onOpen) _onOpen(_url, NO);
}
- (void)openInTab:(id)sender {
  if (_onOpen) _onOpen(_url, YES);
}
- (void)renameMe:(id)sender {
  if (_onRename) _onRename(_url, _name);
}
- (void)removeMe:(id)sender {
  if (_onRemove) _onRemove(_url);
}

@end

@implementation PFavoritesBar {
  BOOL _tiles;
  NSScrollView *_scroll;
  PFlippedView *_doc;
  NSArray<PFavoriteChip *> *_chips;
  PTheme *_theme;
  PFavoriteChip *_dragChip;
  NSPoint _dragGrab;
  NSUInteger _dragFrom, _dragIndex;
  CGFloat _dragStartMid;
}

- (instancetype)initWithTiles:(BOOL)tiles {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _tiles = tiles;
    self.wantsLayer = YES;
    _doc = [[PFlippedView alloc] init];
    if (tiles) {
      [self addSubview:_doc];
    } else {
      _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
      _scroll.drawsBackground = NO;
      _scroll.automaticallyAdjustsContentInsets = NO;
      _scroll.contentInsets = NSEdgeInsetsZero;
      _scroll.borderType = NSNoBorder;
      _scroll.scrollerStyle = NSScrollerStyleOverlay;
      _scroll.autohidesScrollers = YES;
      _scroll.hasHorizontalScroller = YES;
      _scroll.hasVerticalScroller = NO;
      _scroll.documentView = _doc;
      [self addSubview:_scroll];
    }
    _chips = @[];
  }
  return self;
}

- (NSUInteger)count {
  return _chips.count;
}

- (void)reload {
  for (PFavoriteChip *chip in _chips) [chip removeFromSuperview];
  NSMutableArray<PFavoriteChip *> *chips = [NSMutableArray array];
  NSString *raw = Own(petrel_bookmark_list());
  __weak PFavoritesBar *weakSelf = self;
  for (NSString *line in [raw componentsSeparatedByString:@"\n"]) {
    if (!line.length) continue;
    NSArray<NSString *> *cols = [line componentsSeparatedByString:@"\t"];
    PFavoriteChip *chip = [[PFavoriteChip alloc] initWithURL:cols[0] title:cols.count > 1 ? cols[1] : @"" tile:_tiles];
    chip.onOpen = ^(NSString *url, BOOL newTab) { if (weakSelf.onOpen) weakSelf.onOpen(url, newTab); };
    chip.onRemove = ^(NSString *url) { if (weakSelf.onRemove) weakSelf.onRemove(url); };
    chip.onRename = ^(NSString *url, NSString *title) { if (weakSelf.onRename) weakSelf.onRename(url, title); };
    chip.onDrag = ^(PFavoriteChip *c, NSEvent *event, int phase) { [weakSelf dragChip:c event:event phase:phase]; };
    if (_theme) [chip applyTheme:_theme];
    [_doc addSubview:chip];
    [chips addObject:chip];
  }
  _chips = chips;
  [self setNeedsLayout:YES];
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  for (PFavoriteChip *chip in _chips) [chip applyTheme:theme];
}

- (CGFloat)chipHeight {
  return _tiles ? S(34) : S(26);
}

- (CGFloat)heightForWidth:(CGFloat)width {
  self.hidden = SettingOff(@"fav.bar");
  if (self.hidden || _chips.count == 0) return 0;
  if (!_tiles) return S(34);
  NSUInteger perRow = MAX(1, (NSUInteger)floor((width + 4) / (S(34) + 4)));
  NSUInteger rows = (_chips.count + perRow - 1) / perRow;
  return rows * S(34) + (rows - 1) * 4;
}

// Case de chaque pastille, dans l'ordre donné.
- (NSArray<NSValue *> *)framesForOrder:(NSArray<PFavoriteChip *> *)order {
  NSRect b = self.bounds;
  NSMutableArray<NSValue *> *frames = [NSMutableArray arrayWithCapacity:order.count];
  if (_tiles) {
    NSUInteger perRow = MAX(1, (NSUInteger)floor((b.size.width + 4) / (S(34) + 4)));
    for (NSUInteger i = 0; i < order.count; i++) {
      [frames addObject:[NSValue valueWithRect:NSMakeRect((i % perRow) * (S(34) + 4), (i / perRow) * (S(34) + 4),
                                                           S(34), S(34))]];
    }
    return frames;
  }
  CGFloat x = 0, h = [self chipHeight], y = (b.size.height - h) / 2;
  for (PFavoriteChip *chip in order) {
    CGFloat w = [chip idealWidth];
    [frames addObject:[NSValue valueWithRect:NSMakeRect(x, y, w, h)]];
    x += w + 4;
  }
  return frames;
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  if (_tiles) {
    _doc.frame = b;
  } else {
    _scroll.frame = b;
  }
  NSArray<NSValue *> *frames = [self framesForOrder:_chips];
  CGFloat end = 0;
  for (NSUInteger i = 0; i < _chips.count; i++) {
    NSRect frame = frames[i].rectValue;
    if (_chips[i] != _dragChip) _chips[i].frame = frame;
    end = MAX(end, NSMaxX(frame));
  }
  if (!_tiles) _doc.frame = NSMakeRect(0, 0, MAX(end, b.size.width), b.size.height);
}

#pragma mark - Glisser pour réordonner

- (void)dragChip:(PFavoriteChip *)chip event:(NSEvent *)event phase:(int)phase {
  NSUInteger n = _chips.count;
  if (n < 2) return;
  if (phase == 0) {
    _dragChip = chip;
    _dragFrom = _dragIndex = [_chips indexOfObject:chip];
    NSPoint p = [_doc convertPoint:chip.downPoint fromView:nil];
    _dragGrab = NSMakePoint(p.x - chip.frame.origin.x, p.y - chip.frame.origin.y);
    _dragStartMid = p.x;
    chip.layer.zPosition = 10;
    chip.layer.shadowOpacity = 0.3;
    chip.layer.shadowRadius = 8;
    chip.layer.shadowOffset = CGSizeMake(0, -3);
    return;
  }
  if (chip != _dragChip) return;

  if (phase == 1) {
    if (!_tiles) [_doc autoscroll:event];
    NSPoint p = [_doc convertPoint:event.locationInWindow fromView:nil];
    NSRect frame = chip.frame, area = _doc.bounds;
    frame.origin.x = MAX(0, MIN(p.x - _dragGrab.x, MAX(NSWidth(area), NSMaxX(frame)) - frame.size.width));
    frame.origin.y = _tiles ? MAX(0, MIN(p.y - _dragGrab.y, NSMaxY(area) - frame.size.height)) : frame.origin.y;
    chip.frame = frame;

    NSMutableArray<PFavoriteChip *> *others = [_chips mutableCopy];
    [others removeObject:chip];
    NSUInteger target;
    if (_tiles) {
      target = MIN(NearestSlot([self framesForOrder:_chips], p), n - 1);
    } else {  // avant tous ceux dont le centre est à gauche du centre de la pastille tenue
      target = 0;
      // Le pointeur décide (la pastille tenue peut être bloquée contre un bord). À égalité, on prend la
      // place de celle qu'on touche, dans le sens du glisser.
      BOOL right = p.x >= _dragStartMid;
      for (PFavoriteChip *other in others) {
        CGFloat mid = NSMidX(other.frame);
        if (mid < p.x || (right && mid < p.x + 1)) target++;
      }
    }
    if (target == _dragIndex) return;
    _dragIndex = target;
    NSMutableArray<PFavoriteChip *> *order = [others mutableCopy];
    [order insertObject:chip atIndex:target];
    NSArray<NSValue *> *frames = [self framesForOrder:order];
    Animate(0.18, ^{
      for (NSUInteger i = 0; i < n; i++) {
        if (order[i] != chip) order[i].frame = frames[i].rectValue;
      }
    });
    _chips = order;  // l'ordre suit le glisser : le prochain calcul part de là
    return;
  }

  chip.layer.zPosition = 0;
  chip.layer.shadowOpacity = 0;
  _dragChip = nil;
  if (_dragIndex != _dragFrom) petrel_bookmark_move(chip.url.UTF8String, (int)_dragIndex);
  Animate(0.2, ^{ [self layout]; });
}

@end
