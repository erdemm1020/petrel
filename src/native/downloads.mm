#import "downloads.h"

#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

#import "petrel.h"

using namespace petrel;

#pragma mark - Modèle

@implementation PDownloadItem

- (double)fraction {
  if (_state == PDownloadDone) return 1;
  return _total > 0 ? MAX(0, MIN(1, (double)_received / (double)_total)) : -1;
}

- (BOOL)fileExists {
  return _file && [NSFileManager.defaultManager fileExistsAtPath:_file.path];
}

@end

@implementation PDownloadCenter {
  NSMutableArray<PDownloadItem *> *_items;
  NSMapTable<WKDownload *, PDownloadItem *> *_live;
  NSMutableSet<PDownloadItem *> *_userCancelled;
  NSTimer *_timer;
}

- (instancetype)init {
  if ((self = [super init])) {
    _items = [NSMutableArray array];
    _live = [NSMapTable strongToStrongObjectsMapTable];
    _userCancelled = [NSMutableSet set];
  }
  return self;
}

- (NSArray<PDownloadItem *> *)items {
  return _items;
}

- (NSUInteger)activeCount {
  NSUInteger n = 0;
  for (PDownloadItem *item in _items) n += item.state == PDownloadActive;
  return n;
}

- (void)changed {
  if (_onChange) _onChange();
}

// Lignes `date \t taille \t chemin \t adresse` : ce qui reste des sessions précédentes.
- (void)loadSaved {
  NSString *raw = Own(petrel_download_list());
  for (NSString *line in [raw componentsSeparatedByString:@"\n"]) {
    NSArray<NSString *> *cols = [line componentsSeparatedByString:@"\t"];
    if (cols.count < 3 || cols[2].length == 0) continue;
    PDownloadItem *item = [[PDownloadItem alloc] init];
    item.file = [NSURL fileURLWithPath:cols[2]];
    item.name = item.file.lastPathComponent;
    item.origin = cols.count > 3 ? cols[3] : @"";
    item.total = item.received = cols[1].longLongValue;
    item.state = PDownloadDone;
    [_items addObject:item];
  }
}

- (void)begin:(WKDownload *)download file:(NSURL *)file origin:(NSString *)origin isPrivate:(BOOL)priv {
  PDownloadItem *item = [[PDownloadItem alloc] init];
  item.file = file;
  item.name = file.lastPathComponent;
  item.origin = origin ?: @"";
  item.isPrivate = priv;
  item.total = -1;
  item.state = PDownloadActive;
  [_items insertObject:item atIndex:0];
  [_live setObject:item forKey:download];
  [self startTimer];
  [self changed];
}

- (void)startTimer {
  if (_timer) return;
  __weak PDownloadCenter *weakSelf = self;
  _timer = [NSTimer scheduledTimerWithTimeInterval:0.25 repeats:YES block:^(NSTimer *timer) {
    [weakSelf poll];
  }];
}

- (void)poll {
  for (WKDownload *download in [_live.keyEnumerator allObjects]) {
    PDownloadItem *item = [_live objectForKey:download];
    NSProgress *progress = download.progress;
    item.received = progress.completedUnitCount;
    item.total = progress.totalUnitCount > 0 ? progress.totalUnitCount : -1;
  }
  if (_live.count == 0) {
    [_timer invalidate];
    _timer = nil;
  }
  [self changed];
}

- (PDownloadItem *)finish:(WKDownload *)download {
  PDownloadItem *item = [_live objectForKey:download];
  if (!item) return nil;
  [_live removeObjectForKey:download];
  item.state = PDownloadDone;
  NSNumber *size = nil;
  [item.file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
  item.received = item.total = size ? size.longLongValue : MAX(item.received, 0);
  if (!item.isPrivate) petrel_download_add(item.file.path.UTF8String, item.origin.UTF8String, (unsigned long long)MAX(item.total, 0));
  [self changed];
  return item;
}

- (PDownloadItem *)fail:(WKDownload *)download {
  PDownloadItem *item = [_live objectForKey:download];
  if (!item) return nil;
  [_live removeObjectForKey:download];
  item.state = [_userCancelled containsObject:item] ? PDownloadCancelled : PDownloadFailed;
  [_userCancelled removeObject:item];
  if (item.file) [NSFileManager.defaultManager removeItemAtURL:item.file error:nil];  // le morceau reçu
  [self changed];
  return item;
}

- (void)cancel:(PDownloadItem *)item {
  for (WKDownload *download in [_live.keyEnumerator allObjects]) {
    if ([_live objectForKey:download] != item) continue;
    [_userCancelled addObject:item];
    __weak PDownloadCenter *weakSelf = self;
    // WebKit ne rappelle pas toujours `didFailWithError` après une annulation voulue : on conclut ici.
    [download cancel:^(NSData *resume) {
      dispatch_async(dispatch_get_main_queue(), ^{ [weakSelf fail:download]; });
    }];
  }
}

// Retire de la liste. Un transfert en cours est d'abord annulé ; le fichier fini n'est jamais touché.
- (void)remove:(PDownloadItem *)item {
  if (item.state == PDownloadActive) [self cancel:item];
  [_items removeObject:item];
  if (!item.isPrivate && item.file) petrel_download_remove(item.file.path.UTF8String);
  [self changed];
}

- (void)clearFinished {
  for (PDownloadItem *item in [_items copy]) {
    if (item.state != PDownloadActive) [_items removeObject:item];
  }
  petrel_download_clear();
  [self changed];
}

@end

#pragma mark - Ligne

namespace {

NSString *Bytes(int64_t n) {
  return [NSByteCountFormatter stringFromByteCount:n countStyle:NSByteCountFormatterCountStyleFile];
}

NSImage *IconFor(PDownloadItem *item) {
  NSImage *icon = item.fileExists ? [NSWorkspace.sharedWorkspace iconForFile:item.file.path] : nil;
  if (!icon) {
    UTType *type = [UTType typeWithFilenameExtension:item.file.pathExtension] ?: UTTypeData;
    icon = [NSWorkspace.sharedWorkspace iconForContentType:type];
  }
  return icon;
}

}  // namespace

@interface PDownloadRow : PFlippedView
@property(nonatomic, strong) PDownloadItem *item;
@property(nonatomic, weak) PDownloadCenter *center;
- (instancetype)initWithItem:(PDownloadItem *)item center:(PDownloadCenter *)center;
- (void)update;
- (void)applyTheme:(PTheme *)theme;
@end

@implementation PDownloadRow {
  NSImageView *_icon;
  NSTextField *_name, *_status;
  NSView *_track, *_fill;
  PIconButton *_action;
  PTheme *_theme;
  BOOL _hover;
  NSTrackingArea *_area;
}

- (instancetype)initWithItem:(PDownloadItem *)item center:(PDownloadCenter *)center {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 100, S(54))])) {
    _item = item;
    _center = center;
    self.wantsLayer = YES;
    _icon = [[NSImageView alloc] init];
    _name = [NSTextField labelWithString:@""];
    _name.font = [NSFont systemFontOfSize:T(13) weight:NSFontWeightMedium];
    _name.lineBreakMode = NSLineBreakByTruncatingMiddle;
    _status = [NSTextField labelWithString:@""];
    _status.font = [NSFont systemFontOfSize:T(11.5)];
    _status.lineBreakMode = NSLineBreakByTruncatingTail;
    _track = [[PFlippedView alloc] init];
    _track.wantsLayer = YES;
    _fill = [[PFlippedView alloc] init];
    _fill.wantsLayer = YES;
    [_track addSubview:_fill];
    _action = [PIconButton symbol:@"xmark.circle" tip:@"" target:self action:@selector(actionClicked:)];
    for (NSView *view in @[ _icon, _name, _status, _track, _action ]) [self addSubview:view];
    [self update];
  }
  return self;
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  _name.textColor = theme.text;
  _status.textColor = theme.dim;
  _track.layer.backgroundColor = [theme.text colorWithAlphaComponent:0.12].CGColor;
  _fill.layer.backgroundColor = theme.accent.CGColor;
  [_action applyTheme:theme];
  [self refreshHover];
}

- (void)refreshHover {
  self.layer.backgroundColor = (_hover ? _theme.surface : NSColor.clearColor).CGColor;
}

- (void)update {
  PDownloadItem *item = _item;
  _name.stringValue = item.name ?: @"";
  _icon.image = IconFor(item);
  NSString *status;
  switch (item.state) {
    case PDownloadActive:
      status = item.total > 0
                   ? [NSString stringWithFormat:@"%@ sur %@ · %d %%", Bytes(item.received), Bytes(item.total),
                                                (int)round(item.fraction * 100)]
                   : [NSString stringWithFormat:@"%@ · taille inconnue", Bytes(MAX(item.received, 0))];
      break;
    case PDownloadDone: status = item.fileExists ? [@"Terminé · " stringByAppendingString:Bytes(item.total)]
                                                 : @"Fichier déplacé ou supprimé";
      break;
    case PDownloadFailed: status = @"Échec du téléchargement"; break;
    case PDownloadCancelled: status = @"Annulé"; break;
  }
  _status.stringValue = status;
  BOOL active = item.state == PDownloadActive;
  _track.hidden = !active;
  if (active) {
    [_action setSymbol:@"xmark.circle" tip:@"Annuler le téléchargement"];
  } else if (item.state == PDownloadDone && item.fileExists) {
    [_action setSymbol:@"magnifyingglass.circle" tip:@"Afficher dans le Finder"];
  } else {
    [_action setSymbol:@"xmark" tip:@"Retirer de la liste"];
  }
  [self setNeedsLayout:YES];
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  self.layer.cornerRadius = MIN(R(10), b.size.height / 2);
  CGFloat icon = S(30);
  _icon.frame = NSMakeRect(10, (b.size.height - icon) / 2, icon, icon);
  CGFloat left = 10 + icon + 10, right = b.size.width - 42;
  BOOL active = _item.state == PDownloadActive;
  CGFloat top = active ? (b.size.height - 36) / 2 - 2 : (b.size.height - 34) / 2;
  _name.frame = NSMakeRect(left, top, MAX(right - left, 20), 18);
  _status.frame = NSMakeRect(left, top + 18, MAX(right - left, 20), 16);
  _track.frame = NSMakeRect(left, top + 38, MAX(right - left, 20), 4);
  _track.layer.cornerRadius = 2;
  double fraction = _item.fraction;
  _fill.frame = NSMakeRect(0, 0, fraction < 0 ? _track.frame.size.width * 0.3 : _track.frame.size.width * fraction, 4);
  _fill.layer.cornerRadius = 2;
  _action.frame = NSMakeRect(b.size.width - 36, (b.size.height - 28) / 2, 28, 28);
}

- (void)actionClicked:(id)sender {
  if (_item.state == PDownloadActive) {
    [_center cancel:_item];
  } else if (_item.state == PDownloadDone && _item.fileExists) {
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ _item.file ]];
  } else {
    [_center remove:_item];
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
  [self refreshHover];
}
- (void)mouseExited:(NSEvent *)event {
  _hover = NO;
  [self refreshHover];
}
- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

- (void)mouseDown:(NSEvent *)event {
  if (event.clickCount >= 1 && _item.state == PDownloadDone && _item.fileExists) {
    [NSWorkspace.sharedWorkspace openURL:_item.file];
  }
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
  NSMenu *menu = [[NSMenu alloc] init];
  if (_item.state == PDownloadDone && _item.fileExists) {
    [menu addItemWithTitle:@"Ouvrir" action:@selector(openFile:) keyEquivalent:@""].target = self;
    [menu addItemWithTitle:@"Afficher dans le Finder" action:@selector(actionClicked:) keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
  }
  [menu addItemWithTitle:@"Retirer de la liste" action:@selector(removeItem:) keyEquivalent:@""].target = self;
  return menu;
}

- (void)openFile:(id)sender {
  [NSWorkspace.sharedWorkspace openURL:_item.file];
}
- (void)removeItem:(id)sender {
  [_center remove:_item];
}

@end

#pragma mark - Panneau

@implementation PDownloadsPanel {
  PDownloadCenter *_center;
  NSTextField *_title, *_empty;
  NSButton *_clear;
  PIconButton *_close;
  NSScrollView *_scroll;
  PFlippedView *_doc;
  NSArray<PDownloadRow *> *_rows;
  PTheme *_theme;
  BOOL _showing;
}

+ (CGFloat)width {
  return 400;
}

- (instancetype)initWithCenter:(PDownloadCenter *)center {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 400, 120)])) {
    _center = center;
    _rows = @[];
    self.wantsLayer = YES;
    self.layer.borderWidth = 1;
    self.layer.shadowOpacity = 0.28;
    self.layer.shadowRadius = 14;
    self.layer.shadowOffset = CGSizeMake(0, -4);
    self.hidden = YES;

    _title = [NSTextField labelWithString:@"Téléchargements"];
    _title.font = [NSFont systemFontOfSize:T(13.5) weight:NSFontWeightSemibold];
    _clear = [NSButton buttonWithTitle:@"Effacer la liste" target:self action:@selector(clearClicked:)];
    _clear.bordered = NO;
    _clear.font = [NSFont systemFontOfSize:T(12)];
    _close = [PIconButton symbol:@"xmark" tip:@"Fermer" target:self action:@selector(closeClicked:)];
    _empty = [NSTextField labelWithString:@"Aucun téléchargement."];
    _empty.font = [NSFont systemFontOfSize:T(12.5)];
    _empty.alignment = NSTextAlignmentCenter;
    _doc = [[PFlippedView alloc] init];
    _scroll = [[NSScrollView alloc] initWithFrame:NSZeroRect];
    _scroll.drawsBackground = NO;
    _scroll.automaticallyAdjustsContentInsets = NO;
    _scroll.contentInsets = NSEdgeInsetsZero;
    _scroll.borderType = NSNoBorder;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.autohidesScrollers = YES;
    _scroll.hasVerticalScroller = YES;
    _scroll.documentView = _doc;
    for (NSView *view in @[ _title, _clear, _close, _empty, _scroll ]) [self addSubview:view];
  }
  return self;
}

- (BOOL)showing {
  return _showing;
}

- (CGFloat)rowHeight {
  return S(54);
}

- (CGFloat)preferredHeight {
  NSUInteger n = _center.items.count;
  CGFloat list = n == 0 ? 56 : MIN(n, 6u) * [self rowHeight] + 8;
  return 46 + list;
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  self.layer.backgroundColor = theme.active.CGColor;
  self.layer.borderColor = theme.line.CGColor;
  _title.textColor = theme.text;
  _empty.textColor = theme.dim;
  _clear.contentTintColor = theme.accent;
  _clear.attributedTitle = [[NSAttributedString alloc]
      initWithString:@"Effacer la liste"
          attributes:@{NSForegroundColorAttributeName : theme.accent, NSFontAttributeName : _clear.font}];
  [_close applyTheme:theme];
  for (PDownloadRow *row in _rows) [row applyTheme:theme];
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  self.layer.cornerRadius = R(16);
  _title.frame = NSMakeRect(16, 13, 200, 20);
  _close.frame = NSMakeRect(b.size.width - 38, 9, 28, 28);
  [_clear sizeToFit];
  _clear.frame = NSMakeRect(b.size.width - 38 - _clear.frame.size.width - 6, 12, _clear.frame.size.width, 22);
  _scroll.frame = NSMakeRect(6, 44, b.size.width - 12, b.size.height - 50);
  _empty.frame = NSMakeRect(0, 62, b.size.width, 20);
  CGFloat y = 0, h = [self rowHeight], w = _scroll.frame.size.width;
  for (PDownloadRow *row in _rows) {
    row.frame = NSMakeRect(0, y, w, h);
    y += h;
  }
  _doc.frame = NSMakeRect(0, 0, w, MAX(y, 1));
}

// Reconstruit les lignes si la liste a changé, sinon rafraîchit seulement les textes et barres.
- (void)reload {
  NSArray<PDownloadItem *> *items = _center.items;
  BOOL same = items.count == _rows.count;
  for (NSUInteger i = 0; same && i < items.count; i++) same = _rows[i].item == items[i];
  if (same) {
    for (PDownloadRow *row in _rows) [row update];
  } else {
    for (PDownloadRow *row in _rows) [row removeFromSuperview];
    NSMutableArray<PDownloadRow *> *rows = [NSMutableArray array];
    for (PDownloadItem *item in items) {
      PDownloadRow *row = [[PDownloadRow alloc] initWithItem:item center:_center];
      if (_theme) [row applyTheme:_theme];
      [_doc addSubview:row];
      [rows addObject:row];
    }
    _rows = rows;
  }
  _empty.hidden = items.count > 0;
  _clear.hidden = items.count == 0;
  [self setNeedsLayout:YES];
}

- (void)presentInView:(NSView *)root {
  if (self.superview != root) [root addSubview:self positioned:NSWindowAbove relativeTo:nil];
  [self reload];
  if (_showing) return;
  _showing = YES;
  self.hidden = NO;
  self.alphaValue = 0;
  Animate(0.2, ^{ self.animator.alphaValue = 1; });
}

- (void)dismiss {
  if (!_showing) return;
  _showing = NO;
  Animate(0.14, ^{ self.animator.alphaValue = 0; }, ^{
    if (!self->_showing) self.hidden = YES;
  });
}

- (void)clearClicked:(id)sender {
  [_center clearFinished];
}
- (void)closeClicked:(id)sender {
  if (_onClose) _onClose();
}
- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

@end
