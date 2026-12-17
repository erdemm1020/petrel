#import "quick.h"

#import "browser.h"
#import "layouts.h"

using namespace petrel;

namespace {
constexpr CGFloat kWidth = 312;
constexpr CGFloat kPadding = 16;
constexpr CGFloat kInner = kWidth - 2 * kPadding;
}  // namespace

@implementation PQuickSettings {
  __weak PBrowser *_browser;
  CGFloat _height;  // celle du contenu
  CGFloat _room;    // ce que la fenêtre laisse au panneau ; au-delà, il défile
  PFlippedView *_clip;  // ce qui dépasse du panneau est coupé ; son ombre, non
  PFlippedView *_body;
}

- (instancetype)initWithBrowser:(PBrowser *)browser {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, kWidth, 0)])) {
    _browser = browser;
    self.wantsLayer = YES;
    self.layer.borderWidth = 1;
    self.layer.shadowOpacity = 0.3;
    self.layer.shadowRadius = 20;
    self.layer.shadowOffset = CGSizeMake(0, -8);
    _room = CGFLOAT_MAX;
    _body = [[PFlippedView alloc] init];
    _clip = [[PFlippedView alloc] initWithFrame:self.bounds];
    _clip.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _clip.wantsLayer = YES;
    _clip.layer.masksToBounds = YES;
    [_clip addSubview:_body];
    [self addSubview:_clip];
  }
  return self;
}

- (BOOL)showing {
  return self.superview != nil;
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

// Un clic dans le vide du panneau ne traverse pas jusqu'à la page.
- (void)mouseDown:(NSEvent *)event {
}

- (void)showIn:(NSView *)root anchor:(NSView *)anchor {
  _anchor = anchor;
  _room = MAX(root.bounds.size.height - 16, 60);
  [_body setFrameOrigin:NSZeroPoint];
  [self reload];
  NSRect from = anchor ? [root convertRect:anchor.bounds fromView:anchor]
                       : NSMakeRect(root.bounds.size.width - 40, 6, 30, 30);
  CGFloat x = MAX(8, MIN(NSMaxX(from) - kWidth, root.bounds.size.width - kWidth - 8));
  CGFloat height = MIN(_height, _room);
  CGFloat y = NSMaxY(from) + 6;
  if (y + height > root.bounds.size.height - 8) y = MAX(8, NSMinY(from) - height - 6);
  self.frame = NSMakeRect(x, y, kWidth, height);
  [root addSubview:self positioned:NSWindowAbove relativeTo:nil];
}

// Fenêtre trop basse pour tout le panneau : la molette le fait défiler.
- (void)panBy:(CGFloat)delta {
  CGFloat lowest = MIN(self.frame.size.height - _height, 0);
  [_body setFrameOrigin:NSMakePoint(0, MAX(lowest, MIN(_body.frame.origin.y + delta, 0)))];
}

- (void)scrollWheel:(NSEvent *)event {
  [self panBy:event.scrollingDeltaY * (event.hasPreciseScrollingDeltas ? 1 : 16)];
}

- (void)dismiss {
  [self removeFromSuperview];
}

- (NSTextField *)label:(NSString *)text y:(CGFloat)y theme:(PTheme *)theme {
  NSTextField *label = [NSTextField labelWithString:text];
  label.font = [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold];
  label.textColor = theme.dim;
  label.frame = NSMakeRect(kPadding, y, kInner, 15);
  [_body addSubview:label];
  return label;
}

- (NSSegmentedControl *)choice:(NSArray<NSString *> *)labels
                      selected:(NSUInteger)selected
                        action:(SEL)action
                             y:(CGFloat)y
                         theme:(PTheme *)theme {
  NSSegmentedControl *control = [NSSegmentedControl segmentedControlWithLabels:labels
                                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                        target:self
                                                                        action:action];
  control.selectedSegment = selected == NSNotFound ? -1 : (NSInteger)selected;
  control.selectedSegmentBezelColor = theme.accent;
  control.font = [NSFont systemFontOfSize:11.5 weight:NSFontWeightMedium];
  CGFloat each = floor((kInner - 8) / labels.count);
  for (NSInteger i = 0; i < (NSInteger)labels.count; i++) [control setWidth:each forSegment:i];
  control.frame = NSMakeRect(kPadding, y, kInner, 26);
  [_body addSubview:control];
  return control;
}

- (void)reload {
  PBrowser *browser = _browser;
  if (!browser) return;
  PTheme *theme = browser.theme;
  _body.subviews = @[];
  self.layer.cornerRadius = R(16);
  self.layer.backgroundColor = theme.active.CGColor;
  self.layer.borderColor = theme.line.CGColor;

  CGFloat y = 14;
  [self label:@"ZOOM DE TOUTES LES PAGES" y:y theme:theme];
  y += 20;
  PIconButton *less = [PIconButton symbol:@"minus" tip:@"Réduire" target:self action:@selector(smaller:)];
  PIconButton *more = [PIconButton symbol:@"plus" tip:@"Agrandir" target:self action:@selector(larger:)];
  less.frame = NSMakeRect(kPadding, y, 30, 30);
  more.frame = NSMakeRect(kWidth - kPadding - 30, y, 30, 30);
  NSTextField *value = [NSTextField labelWithString:[NSString stringWithFormat:@"%d %%", petrel_zoom_default()]];
  value.font = [NSFont monospacedDigitSystemFontOfSize:15 weight:NSFontWeightSemibold];
  value.textColor = theme.text;
  value.alignment = NSTextAlignmentCenter;
  value.frame = NSMakeRect(kPadding + 36, y + 6, kInner - 72, 19);
  for (NSView *view in @[ less, value, more ]) [_body addSubview:view];
  [less applyTheme:theme];
  [more applyTheme:theme];
  y += 34;
  NSTextField *hint = [self label:@"⌘+ et ⌘− sur une page : retenu pour ce site seulement." y:y theme:theme];
  hint.font = [NSFont systemFontOfSize:10.5];
  y += 26;

  [self label:@"THÈME" y:y theme:theme];
  y += 20;
  NSArray<PTheme *> *themes = PTheme.all;
  CGFloat dot = 26, gap = themes.count > 1 ? (kInner - themes.count * dot) / (themes.count - 1) : 0;
  [themes enumerateObjectsUsingBlock:^(PTheme *each, NSUInteger i, BOOL *stop) {
    NSButton *swatch = [NSButton buttonWithTitle:@"" target:self action:@selector(themePicked:)];
    swatch.bordered = NO;
    swatch.wantsLayer = YES;
    swatch.identifier = each.identifier;
    swatch.toolTip = each.name;
    swatch.frame = NSMakeRect(kPadding + i * (dot + gap), y, dot, dot);
    swatch.layer.cornerRadius = dot / 2;
    swatch.layer.backgroundColor = each.bgTop.CGColor;
    swatch.layer.borderWidth = [each.identifier isEqualToString:theme.identifier] ? 3 : 7;
    swatch.layer.borderColor = each.accent.CGColor;
    [_body addSubview:swatch];
  }];
  y += dot + 14;

  [self label:@"DISPOSITION" y:y theme:theme];
  y += 20;
  NSArray<NSDictionary *> *layouts = PLayout.catalog;
  NSUInteger current = [layouts indexOfObjectPassingTest:^BOOL(NSDictionary *entry, NSUInteger i, BOOL *stop) {
    return [entry[@"id"] isEqualToString:browser.layoutIdentifier];
  }];
  [self choice:[layouts valueForKey:@"name"] selected:current action:@selector(layoutPicked:) y:y theme:theme];
  y += 38;

  [self label:@"BLOQUEUR DE PUBS" y:y theme:theme];
  y += 20;
  NSArray<NSString *> *modes = @[ @"full", @"light", @"off" ];
  [self choice:@[ @"Complet", @"Léger", @"Non" ]
      selected:[modes indexOfObject:browser.blockerMode]
        action:@selector(blockerPicked:)
             y:y
         theme:theme];
  y += 40;

  PIconButton *all = [PIconButton symbol:@"gearshape" tip:@"Tous les réglages (⌘,)" target:self action:@selector(allSettings:)];
  [all applyTheme:theme];
  all.imagePosition = NSImageLeft;
  all.imageHugsTitle = YES;
  all.attributedTitle = [[NSAttributedString alloc]
      initWithString:@"  Tous les réglages…"
          attributes:@{
            NSForegroundColorAttributeName : theme.text,
            NSFontAttributeName : [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
          }];
  all.frame = NSMakeRect(kPadding, y, kInner, 30);
  [_body addSubview:all];
  _height = y + 30 + 12;
  [_body setFrameSize:NSMakeSize(kWidth, _height)];
  [self setFrameSize:NSMakeSize(kWidth, MIN(_height, _room))];
  _clip.layer.cornerRadius = R(16);
  [self panBy:0];
}

- (void)smaller:(id)sender {
  [_browser stepDefaultZoom:-1];
}

- (void)larger:(id)sender {
  [_browser stepDefaultZoom:1];
}

- (void)themePicked:(NSButton *)sender {
  [_browser setTheme:[PTheme themeWithIdentifier:sender.identifier] animated:YES];
  [self reload];
}

- (void)layoutPicked:(NSSegmentedControl *)sender {
  NSArray<NSDictionary *> *layouts = PLayout.catalog;
  NSInteger index = sender.selectedSegment;
  if (index >= 0 && index < (NSInteger)layouts.count) {
    [_browser setLayoutIdentifier:layouts[(NSUInteger)index][@"id"] animated:YES];
  }
}

- (void)blockerPicked:(NSSegmentedControl *)sender {
  NSArray<NSString *> *modes = @[ @"full", @"light", @"off" ];
  NSInteger index = sender.selectedSegment;
  if (index >= 0 && index < (NSInteger)modes.count) [_browser setBlockerMode:modes[(NSUInteger)index]];
}

- (void)allSettings:(id)sender {
  PBrowser *browser = _browser;
  [self dismiss];
  [browser showSettings:nil];
}

@end
