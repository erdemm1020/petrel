#import "suggest.h"

#import "petrel.h"

using namespace petrel;

namespace {
constexpr CGFloat kRowHeight = 44;
constexpr CGFloat kPadding = 6;
constexpr int kMaxRows = 5;
constexpr CGFloat kMinWidth = 380;
}  // namespace

@interface PSuggestionRow : PFlippedView
@property(nonatomic) BOOL selected;
@property(nonatomic, copy) void (^onClick)(void);
- (void)configureWithURL:(NSString *)url title:(NSString *)title theme:(PTheme *)theme;
@end

@implementation PSuggestionRow {
  NSTextField *_title, *_subtitle;
  PFlippedView *_highlight;
  PTheme *_theme;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _highlight = [[PFlippedView alloc] init];
    _highlight.wantsLayer = YES;
    _title = [NSTextField labelWithString:@""];
    _title.font = [NSFont systemFontOfSize:13 weight:NSFontWeightMedium];
    _title.lineBreakMode = NSLineBreakByTruncatingTail;
    _subtitle = [NSTextField labelWithString:@""];
    _subtitle.font = [NSFont systemFontOfSize:11];
    _subtitle.lineBreakMode = NSLineBreakByTruncatingMiddle;
    for (NSView *view in @[ _highlight, _title, _subtitle ]) [self addSubview:view];
  }
  return self;
}

- (void)configureWithURL:(NSString *)url title:(NSString *)title theme:(PTheme *)theme {
  _theme = theme;
  _highlight.layer.cornerRadius = R(10);
  NSString *host = Display(url);
  _title.stringValue = title.length ? title : host;
  _subtitle.stringValue = url;
  _title.textColor = theme.text;
  _subtitle.textColor = theme.dim;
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
  _highlight.frame = NSInsetRect(b, 4, 1);
  CGFloat width = MAX(b.size.width - 32, 0);
  _title.frame = NSMakeRect(16, 5, width, 18);
  _subtitle.frame = NSMakeRect(16, 24, width, 15);
}

- (void)mouseDown:(NSEvent *)event {
  if (_onClick) _onClick();
}

@end

@implementation PSuggestions {
  NSMutableArray<NSString *> *_urls;
  NSMutableArray<PSuggestionRow *> *_rows;
  NSInteger _selection;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.borderWidth = 1;
    self.layer.shadowOpacity = 0.28;
    self.layer.shadowRadius = 18;
    self.layer.shadowOffset = CGSizeMake(0, -6);
    self.hidden = YES;
    _urls = [NSMutableArray array];
    _rows = [NSMutableArray array];
    _selection = -1;
  }
  return self;
}

- (BOOL)visible {
  return !self.hidden;
}

- (void)updateForQuery:(NSString *)query anchor:(NSView *)anchor theme:(PTheme *)theme {
  NSView *root = anchor.window.contentView;
  NSString *trimmed = [query stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
  NSArray<NSArray<NSString *> *> *hits = trimmed.length ? HistoryQuery(trimmed, kMaxRows) : @[];
  if (!root || hits.count == 0) {
    [self hide];
    return;
  }
  if (self.superview != root) [root addSubview:self positioned:NSWindowAbove relativeTo:nil];

  for (NSView *view in [self.subviews copy]) [view removeFromSuperview];
  [_urls removeAllObjects];
  [_rows removeAllObjects];
  self.layer.cornerRadius = R(14);
  self.layer.backgroundColor = theme.active.CGColor;
  self.layer.borderColor = theme.line.CGColor;

  NSRect bar = [root convertRect:anchor.bounds fromView:anchor];
  CGFloat width = MIN(MAX(bar.size.width, kMinWidth), root.bounds.size.width - 24);
  CGFloat height = (CGFloat)hits.count * kRowHeight + 2 * kPadding;
  CGFloat x = MAX(12, MIN(NSMidX(bar) - width / 2, root.bounds.size.width - width - 12));
  // Sous la barre ; au-dessus quand il n'y a pas la place (pilule en bas de la fenêtre).
  CGFloat below = root.isFlipped ? root.bounds.size.height - NSMaxY(bar) : NSMinY(bar);
  BOOL above = below < height + 12;
  CGFloat y;
  if (root.isFlipped) {
    y = above ? NSMinY(bar) - 18 - height : NSMaxY(bar) + 6;
  } else {
    y = above ? NSMaxY(bar) + 18 : NSMinY(bar) - 6 - height;
  }
  self.frame = NSMakeRect(x, y, width, height);

  for (NSUInteger i = 0; i < hits.count; i++) {
    PSuggestionRow *row =
        [[PSuggestionRow alloc] initWithFrame:NSMakeRect(0, kPadding + (CGFloat)i * kRowHeight, width, kRowHeight)];
    [row configureWithURL:hits[i][0] title:hits[i][1] theme:theme];
    __weak PSuggestions *weakSelf = self;
    NSString *url = hits[i][0];
    row.onClick = ^{
      PSuggestions *strongSelf = weakSelf;
      if (strongSelf && strongSelf.onPick) strongSelf.onPick(url);
    };
    [self addSubview:row];
    [_rows addObject:row];
    [_urls addObject:url];
  }
  _selection = -1;
  if (self.hidden) {
    self.hidden = NO;
    self.alphaValue = 0;
    Animate(0.16, ^{ self.animator.alphaValue = 1; });
  }
}

- (void)hide {
  if (self.hidden) return;
  _selection = -1;
  [_urls removeAllObjects];
  self.hidden = YES;
}

- (BOOL)moveSelection:(NSInteger)delta {
  if (self.hidden || _rows.count == 0) return NO;
  if (_selection >= 0) _rows[(NSUInteger)_selection].selected = NO;
  _selection = MAX(-1, MIN(_selection + delta, (NSInteger)_rows.count - 1));
  if (_selection >= 0) _rows[(NSUInteger)_selection].selected = YES;
  return YES;
}

- (NSString *)selectedURL {
  if (self.hidden || _selection < 0 || _selection >= (NSInteger)_urls.count) return nil;
  return _urls[(NSUInteger)_selection];
}

@end
