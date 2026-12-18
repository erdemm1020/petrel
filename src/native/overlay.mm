#import "overlay.h"

#import "settings.h"
#import "websettings.h"

#import "installer.h"
#import "memory.h"
#import "tab.h"
#import "windows.h"
#import "layouts.h"
#import "update.h"

using namespace petrel;

namespace {

constexpr NSInteger kStepCount = 5;
constexpr CGFloat kCardWidth = 800;
constexpr CGFloat kPad = 48;

NSFont *Rounded(CGFloat size, NSFontWeight weight) {
  NSFont *base = [NSFont systemFontOfSize:size weight:weight];
  NSFontDescriptor *descriptor = [base.fontDescriptor fontDescriptorWithDesign:NSFontDescriptorSystemDesignRounded];
  return descriptor ? [NSFont fontWithDescriptor:descriptor size:size] : base;
}

NSTextField *Text(NSString *string, NSFont *font, NSColor *color, NSTextAlignment alignment = NSTextAlignmentLeft) {
  NSTextField *label = [NSTextField wrappingLabelWithString:string];
  label.font = font;
  label.textColor = color;
  label.alignment = alignment;
  label.selectable = NO;
  return label;
}

NSImage *Symbol(NSString *name, CGFloat size) {
  NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  return [image imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                 configurationWithPointSize:size
                                                                     weight:NSFontWeightMedium]];
}

}  // namespace

// Une liste qui défile, et qui rend la molette à la carte quand elle est au bout.
@interface PListScroll : NSScrollView
@end

@implementation PListScroll
- (void)scrollWheel:(NSEvent *)event {
  CGFloat y = self.contentView.bounds.origin.y;
  CGFloat end = NSHeight(self.documentView.frame) - NSHeight(self.contentView.bounds);
  if ((event.scrollingDeltaY > 0 && y <= 0) || (event.scrollingDeltaY < 0 && y >= end - 0.5)) {
    [self.nextResponder scrollWheel:event];
  } else {
    [super scrollWheel:event];
  }
}
@end

#pragma mark - Bouton en pilule

@interface PPillButton : NSButton
@property(nonatomic) BOOL primary;
- (void)setTitle:(NSString *)title theme:(PTheme *)theme;
@end

@implementation PPillButton {
  NSTrackingArea *_area;
  BOOL _hover;
  PTheme *_theme;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.bordered = NO;
    self.wantsLayer = YES;
    [self setButtonType:NSButtonTypeMomentaryChange];
  }
  return self;
}

- (void)setTitle:(NSString *)title theme:(PTheme *)theme {
  _theme = theme;
  self.layer.cornerRadius = MIN(R(19), 19);  // 38 pt de haut : jamais plus que la moitié
  NSColor *color = _primary ? theme.onAccent : theme.text;
  self.attributedTitle = [[NSAttributedString alloc]
      initWithString:title
          attributes:@{
            NSForegroundColorAttributeName : color,
            NSFontAttributeName : [NSFont systemFontOfSize:14 weight:NSFontWeightSemibold],
          }];
  [self refreshBackground];
  NSSize size = self.attributedTitle.size;
  NSRect frame = self.frame;
  frame.size = NSMakeSize(ceil(size.width) + 44, 38);
  self.frame = frame;
}

- (void)refreshBackground {
  NSColor *base = _primary ? _theme.accent : _theme.surface;
  self.layer.backgroundColor = (_hover ? [base blendedColorWithFraction:0.14 ofColor:_theme.text] : base).CGColor;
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
  [self refreshBackground];
}

- (void)mouseExited:(NSEvent *)event {
  _hover = NO;
  [self refreshBackground];
}

@end

#pragma mark - Pastille de thème

@interface PSwatch : NSView
@property(nonatomic, strong) PTheme *theme;
@property(nonatomic) BOOL selected;
@property(nonatomic, strong) NSColor *labelColor;
@property(nonatomic, copy) void (^onPick)(PTheme *);
@end

@implementation PSwatch

- (BOOL)isFlipped {
  return YES;
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  [self setNeedsDisplay:YES];
}

- (void)drawRect:(NSRect)dirty {
  NSRect art = NSMakeRect(4, 4, self.bounds.size.width - 8, self.bounds.size.height - 4 - 26);
  NSBezierPath *shape = [NSBezierPath bezierPathWithRoundedRect:art xRadius:14 yRadius:14];
  [[[NSGradient alloc] initWithStartingColor:_theme.bgTop endingColor:_theme.bgBottom] drawInBezierPath:shape
                                                                                                   angle:-55];
  NSRect page = NSMakeRect(art.origin.x + 12, art.origin.y + 30, art.size.width - 24, art.size.height - 40);
  [_theme.active setFill];
  [[NSBezierPath bezierPathWithRoundedRect:page xRadius:8 yRadius:8] fill];
  [_theme.accent setFill];
  [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(art.origin.x + 14, art.origin.y + 11, 10, 10)] fill];
  [[_theme.dim colorWithAlphaComponent:0.45] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(art.origin.x + 30, art.origin.y + 13, art.size.width * 0.4, 6)
                                   xRadius:3
                                   yRadius:3] fill];
  [[_theme.dim colorWithAlphaComponent:0.35] setFill];
  [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(page.origin.x + 10, page.origin.y + 10, page.size.width * 0.55, 5)
                                   xRadius:2.5
                                   yRadius:2.5] fill];
  if (_selected) {
    NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(art, -3, -3) xRadius:17 yRadius:17];
    ring.lineWidth = 2.5;
    [_theme.accent setStroke];
    [ring stroke];
  }
  NSDictionary *attrs = @{
    NSForegroundColorAttributeName : _labelColor,
    NSFontAttributeName : [NSFont systemFontOfSize:12.5 weight:_selected ? NSFontWeightSemibold : NSFontWeightMedium],
  };
  NSSize size = [_theme.name sizeWithAttributes:attrs];
  [_theme.name drawAtPoint:NSMakePoint((self.bounds.size.width - size.width) / 2, self.bounds.size.height - 21)
            withAttributes:attrs];
}

- (void)mouseDown:(NSEvent *)event {
  if (_onPick) _onPick(_theme);
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

@end

#pragma mark - Carte de disposition

@interface PLayoutCard : NSView
@property(nonatomic, copy) NSString *layoutId, *name, *blurb;
@property(nonatomic, strong) PTheme *theme;
@property(nonatomic) BOOL selected;
@property(nonatomic, strong) NSColor *textColor, *dimColor;
@property(nonatomic, copy) void (^onPick)(NSString *);
@end

@implementation PLayoutCard

- (BOOL)isFlipped {
  return YES;
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  [self setNeedsDisplay:YES];
}

static void Fill(NSColor *color, NSRect rect, CGFloat radius) {
  [color setFill];
  [[NSBezierPath bezierPathWithRoundedRect:rect xRadius:radius yRadius:radius] fill];
}

- (void)drawRect:(NSRect)dirty {
  NSRect art = NSMakeRect(4, 4, self.bounds.size.width - 8, 104);
  NSBezierPath *frame = [NSBezierPath bezierPathWithRoundedRect:art xRadius:12 yRadius:12];
  [[[NSGradient alloc] initWithStartingColor:_theme.bgTop endingColor:_theme.bgBottom] drawInBezierPath:frame
                                                                                                  angle:-55];
  NSColor *chip = [_theme.dim colorWithAlphaComponent:0.35];
  NSColor *page = _theme.active;
  CGFloat x = art.origin.x, y = art.origin.y, w = art.size.width, h = art.size.height;
  if ([_layoutId isEqualToString:@"classic"]) {
    Fill(_theme.surface, NSMakeRect(x + 8, y + 8, 30, 8), 3);
    Fill(chip, NSMakeRect(x + 42, y + 8, 30, 8), 3);
    Fill(chip, NSMakeRect(x + 76, y + 8, 30, 8), 3);
    Fill(_theme.surface, NSMakeRect(x + 36, y + 22, w - 48, 9), 4.5);
    Fill(page, NSMakeRect(x + 6, y + 38, w - 12, h - 44), 5);
  } else if ([_layoutId isEqualToString:@"sidebar"]) {
    for (int i = 0; i < 4; i++) Fill(i == 0 ? _theme.active : chip, NSMakeRect(x + 8, y + 22 + i * 14, 32, 8), 3);
    Fill(_theme.surface, NSMakeRect(x + 8, y + 8, 32, 8), 4);
    Fill(page, NSMakeRect(x + 48, y + 6, w - 54, h - 12), 7);
  } else if ([_layoutId isEqualToString:@"island"]) {
    Fill(page, NSMakeRect(x + 6, y + 14, w - 12, h - 20), 7);
    Fill(_theme.surface, NSMakeRect(x + w / 2 - 38, y + h - 26, 76, 16), 8);
    for (int i = 0; i < 3; i++) {
      [(i == 0 ? _theme.accent : chip) setFill];
      [[NSBezierPath bezierPathWithOvalInRect:NSMakeRect(x + w / 2 + 8 + i * 9, y + h - 21, 6, 6)] fill];
    }
  } else {
    Fill(page, NSMakeRect(x + 6, y + 14, w - 12, h - 20), 7);
    Fill([_theme.surface colorWithAlphaComponent:0.96], NSMakeRect(x + w / 2 - 36, y + 26, 72, 24), 7);
    Fill([_theme.accent colorWithAlphaComponent:0.7], NSMakeRect(x + w / 2 - 28, y + 33, 40, 4), 2);
    Fill(chip, NSMakeRect(x + w / 2 - 28, y + 41, 28, 3), 1.5);
  }
  if (_selected) {
    NSBezierPath *ring = [NSBezierPath bezierPathWithRoundedRect:NSInsetRect(art, -3, -3) xRadius:15 yRadius:15];
    ring.lineWidth = 2.5;
    [_theme.accent setStroke];
    [ring stroke];
  }
  NSDictionary *nameAttrs = @{
    NSForegroundColorAttributeName : _textColor,
    NSFontAttributeName : [NSFont systemFontOfSize:13.5 weight:NSFontWeightSemibold],
  };
  [_name drawAtPoint:NSMakePoint(6, 118) withAttributes:nameAttrs];
  NSMutableParagraphStyle *wrap = [[NSMutableParagraphStyle alloc] init];
  wrap.lineBreakMode = NSLineBreakByWordWrapping;
  [_blurb drawInRect:NSMakeRect(6, 138, self.bounds.size.width - 12, 40)
      withAttributes:@{
        NSForegroundColorAttributeName : _dimColor,
        NSFontAttributeName : [NSFont systemFontOfSize:11.5],
        NSParagraphStyleAttributeName : wrap,
      }];
}

- (void)mouseDown:(NSEvent *)event {
  if (_onPick) _onPick(_layoutId);
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

@end

#pragma mark - Points d'étape

@interface PDots : NSView
@property(nonatomic) NSInteger count, index;
@property(nonatomic, strong) PTheme *theme;
@end

@implementation PDots
- (BOOL)isFlipped {
  return YES;
}
- (void)drawRect:(NSRect)dirty {
  CGFloat x = 0;
  for (NSInteger i = 0; i < _count; i++) {
    BOOL current = (i == _index);
    CGFloat width = current ? 22 : 7;
    [(current ? _theme.accent : [_theme.dim colorWithAlphaComponent:0.4]) setFill];
    [[NSBezierPath bezierPathWithRoundedRect:NSMakeRect(x, 3, width, 7) xRadius:3.5 yRadius:3.5] fill];
    x += width + 6;
  }
}
@end

#pragma mark - Superposition

@implementation POverlay {
  __weak PBrowser *_browser;
  POverlayMode _mode;
  PFlippedView *_card;
  NSPoint _pan;  // fenêtre trop petite pour la carte : de combien on l'a fait défiler
  NSView *_content;
  PPillButton *_next, *_previous, *_close;
  NSButton *_skip;
  PDots *_dots;
  NSInteger _step;
  NSMutableArray<PSwatch *> *_swatches;
  NSMutableArray<PLayoutCard *> *_cards;
  BOOL _presented;
  NSArray<PTab *> *_memoryTabs;  // les lignes de la page « Mémoire »
  NSScrollView *_list;           // la liste de la page affichée, et là où on l'avait laissée
  NSInteger _listStep;
}

- (instancetype)initWithBrowser:(PBrowser *)browser mode:(POverlayMode)mode {
  if ((self = [super initWithFrame:NSZeroRect])) {
    _browser = browser;
    _mode = mode;
    self.wantsLayer = YES;
    self.autoresizingMask = NSViewWidthSizable | NSViewHeightSizable;
    _swatches = [NSMutableArray array];
    _cards = [NSMutableArray array];
  }
  return self;
}

- (BOOL)acceptsFirstResponder {
  return YES;
}

- (BOOL)onboarding {
  return _mode == POverlayModeOnboarding;
}

// La carte suit la fenêtre tant que son contenu y tient ; en dessous, sa taille ne bouge plus et on défile.
- (CGFloat)cardHeight {
  CGFloat wanted = [self onboarding] ? 580 : 612;
  CGFloat least = [self onboarding] ? 520 : 592;
  return MAX(least, MIN(wanted, self.bounds.size.height - 32));
}

#pragma mark Cycle

- (void)presentInView:(NSView *)root {
  _presented = YES;
  self.frame = root.bounds;
  [root addSubview:self];

  _card = [[PFlippedView alloc] init];
  _card.wantsLayer = YES;
  _card.layer.cornerRadius = R(24);
  _card.layer.borderWidth = 1;
  _card.layer.shadowOpacity = 0.4;
  _card.layer.shadowRadius = 40;
  _card.layer.shadowOffset = CGSizeMake(0, -16);
  [self addSubview:_card];

  _next = [[PPillButton alloc] init];
  _next.primary = YES;
  _next.target = self;
  _next.action = @selector(next:);
  _previous = [[PPillButton alloc] init];
  _previous.target = self;
  _previous.action = @selector(previous:);
  _close = [[PPillButton alloc] init];
  _close.primary = YES;
  _close.target = self;
  _close.action = @selector(finish:);
  _skip = [NSButton buttonWithTitle:@"" target:self action:@selector(finish:)];
  _skip.bordered = NO;
  _dots = [[PDots alloc] init];
  _dots.count = kStepCount;

  if ([self onboarding]) {
    for (NSView *view in @[ _dots, _previous, _next, _skip ]) [_card addSubview:view];
  } else {
    [_card addSubview:_close];
  }
  [self applyThemeColors];
  [self layoutCard];
  [self showStep:0 animated:NO];

  NSRect final = _card.frame;
  _card.frame = NSOffsetRect(final, 0, 22);
  _card.alphaValue = 0;
  self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0].CGColor;
  Animate(0.5, ^{
    self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0.5].CGColor;
    self->_card.frame = final;
    self->_card.alphaValue = 1;
  });
  [self.window makeFirstResponder:self];
}

// Un texte en cours de frappe s'enregistre avant que son champ disparaisse.
- (void)commitTyping {
  NSResponder *responder = self.window.firstResponder;
  if ([responder isKindOfClass:NSText.class] && [(NSView *)responder isDescendantOf:self]) {
    [self.window makeFirstResponder:self];
  }
}

- (void)dismissAnimated:(BOOL)animated {
  if (!_presented) return;
  [self commitTyping];
  _presented = NO;
  Animate(animated ? 0.25 : 0, ^{
    self.layer.backgroundColor = [NSColor colorWithCalibratedWhite:0 alpha:0].CGColor;
    self->_card.alphaValue = 0;
  }, ^{
    [self removeFromSuperview];
  });
  [_browser focusPage];
}

- (void)finish:(id)sender {
  if ([self onboarding]) SetSetting(@"onboarded", @"1");
  [self dismissAnimated:YES];
}

- (void)layoutCard {
  NSRect b = self.bounds;
  CGFloat height = [self cardHeight];
  CGFloat width = MAX(620, MIN(kCardWidth, b.size.width - 32));
  // Centrée si elle tient, avec 16 points de marge ; sinon calée en haut à gauche et défilable jusqu'au bout.
  CGFloat (^place)(CGFloat, CGFloat, CGFloat) = ^CGFloat(CGFloat room, CGFloat size, CGFloat pan) {
    if (size + 32 <= room) return round((room - size) / 2);
    return MAX(room - size - 16, MIN(16, 16 + pan));
  };
  CGFloat x = place(b.size.width, width, _pan.x), y = place(b.size.height, height, _pan.y);
  _pan = NSMakePoint(x - 16, y - 16);
  _card.frame = NSMakeRect(x, y, width, height);
}

- (void)scrollWheel:(NSEvent *)event {
  CGFloat step = event.hasPreciseScrollingDeltas ? 1 : 16;
  _pan.x += event.scrollingDeltaX * step;
  _pan.y += event.scrollingDeltaY * step;
  [self layoutCard];
}

- (void)layout {
  [super layout];
  if (_card) {
    [self layoutCard];
    [self layoutChrome];
    [self showStep:_step animated:NO];
  }
}

- (void)layoutChrome {
  CGFloat w = _card.bounds.size.width, h = _card.bounds.size.height;
  if ([self onboarding]) {
    _next.frame = NSMakeRect(w - kPad - _next.frame.size.width, h - 70, _next.frame.size.width, 38);
    _previous.frame = NSMakeRect(NSMinX(_next.frame) - 10 - _previous.frame.size.width, h - 70,
                                 _previous.frame.size.width, 38);
    _dots.frame = NSMakeRect(kPad, h - 56, 140, 14);
    _skip.frame = NSMakeRect(w - 110, 20, 90, 24);
  } else {
    _close.frame = NSMakeRect(w - kPad - _close.frame.size.width, 26, _close.frame.size.width, 38);
  }
}

#pragma mark Thème

- (void)applyThemeColors {
  PTheme *theme = _browser.theme;
  _card.layer.backgroundColor = theme.bgTop.CGColor;
  _card.layer.borderColor = theme.line.CGColor;
  _dots.theme = theme;
  [_dots setNeedsDisplay:YES];
  [_next setTitle:_step == kStepCount - 1 ? @"Commencer à naviguer" : @"Continuer" theme:theme];
  _previous.primary = NO;
  [_previous setTitle:@"Retour" theme:theme];
  [_close setTitle:@"OK" theme:theme];
  _skip.attributedTitle = [[NSAttributedString alloc]
      initWithString:@"Passer"
          attributes:@{
            NSForegroundColorAttributeName : theme.dim,
            NSFontAttributeName : [NSFont systemFontOfSize:12.5 weight:NSFontWeightMedium],
          }];
  _previous.hidden = (_step == 0);
  _skip.hidden = (_step == kStepCount - 1);
  [self layoutChrome];
}

- (void)themeChanged {
  if (!_presented) return;
  [self applyThemeColors];
  [self showStep:_step animated:NO];
}

- (void)layoutChanged {
  for (PLayoutCard *card in _cards) card.selected = [card.layoutId isEqualToString:_browser.layoutIdentifier];
}

#pragma mark Étapes

- (void)next:(id)sender {
  if (_step == kStepCount - 1) {
    [self finish:sender];
  } else {
    [self showStep:_step + 1 animated:YES];
  }
}

- (void)goToStep:(NSInteger)step {
  NSInteger last = _mode == POverlayModeSettings ? 7 : kStepCount - 1;
  if (_presented) [self showStep:MAX(0, MIN(step, last)) animated:YES];
}

- (void)previous:(id)sender {
  if (_step > 0) [self showStep:_step - 1 animated:YES];
}

- (void)showStep:(NSInteger)step animated:(BOOL)animated {
  [self commitTyping];
  NSPoint offset = _list && step == _listStep ? _list.contentView.bounds.origin : NSZeroPoint;
  _list = nil;
  NSInteger direction = step >= _step ? 1 : -1;
  _step = step;
  _dots.index = step;
  [self applyThemeColors];

  NSView *old = _content;
  [_swatches removeAllObjects];
  [_cards removeAllObjects];
  CGFloat w = _card.bounds.size.width - 2 * kPad;
  CGFloat top = [self onboarding] ? 52 : 26;
  CGFloat h = _card.bounds.size.height - top - ([self onboarding] ? 96 : 30);
  NSView *content = [[PPassthroughView alloc] initWithFrame:NSMakeRect(kPad, top, w, h)];
  content.wantsLayer = YES;
  [self buildContentFor:content width:w height:h];
  [_card addSubview:content positioned:NSWindowBelow relativeTo:nil];
  _content = content;
  _listStep = step;
  [_list.documentView scrollPoint:offset];

  if (!animated) {
    [old removeFromSuperview];
    return;
  }
  CGFloat shift = 36 * direction;
  content.frame = NSOffsetRect(content.frame, shift, 0);
  content.alphaValue = 0;
  NSRect target = NSMakeRect(kPad, top, w, h);
  Animate(0.45, ^{
    content.frame = target;
    content.alphaValue = 1;
    old.frame = NSOffsetRect(old.frame, -shift, 0);
    old.alphaValue = 0;
  }, ^{
    [old removeFromSuperview];
  });
}

- (void)buildContentFor:(NSView *)content width:(CGFloat)w height:(CGFloat)h {
  PTheme *theme = _browser.theme;
  if (_mode == POverlayModeSettings) {
    [self buildSettings:content width:w height:h theme:theme];
    return;
  }
  switch (_step) {
    case 0: [self buildWelcome:content width:w height:h theme:theme]; break;
    case 1:
      [self addHeading:@"Choisis ton ambiance"
                   sub:@"Elle s’applique tout de suite. Tu pourras en changer quand tu veux."
                  into:content width:w theme:theme];
      [self addSwatchesTo:content atY:104 width:w theme:theme];
      break;
    case 2:
      [self addHeading:@"Choisis ta disposition"
                   sub:@"Quatre façons de ranger tes onglets. Essaie-les : la page derrière change en direct."
                  into:content width:w theme:theme];
      [self addCardsTo:content atY:104 width:w theme:theme];
      break;
    case 3: [self buildShortcuts:content width:w theme:theme]; break;
    default: [self buildDone:content width:w height:h theme:theme]; break;
  }
}

- (void)addHeading:(NSString *)title sub:(NSString *)sub into:(NSView *)content width:(CGFloat)w theme:(PTheme *)theme {
  NSTextField *heading = Text(title, Rounded(30, NSFontWeightSemibold), theme.text);
  heading.frame = NSMakeRect(0, 0, w, 40);
  NSTextField *subtitle = Text(sub, [NSFont systemFontOfSize:15], theme.dim);
  subtitle.frame = NSMakeRect(0, 46, w, 44);
  [content addSubview:heading];
  [content addSubview:subtitle];
}

- (void)addSwatchesTo:(NSView *)content atY:(CGFloat)y width:(CGFloat)w theme:(PTheme *)theme {
  NSArray<PTheme *> *themes = PTheme.all;
  CGFloat gap = 14, cell = (w - 3 * gap) / 4, height = 98;
  for (NSUInteger i = 0; i < themes.count; i++) {
    PSwatch *swatch = [[PSwatch alloc] initWithFrame:NSMakeRect((i % 4) * (cell + gap), y + (i / 4) * (height + 10), cell, height)];
    swatch.theme = themes[i];
    swatch.labelColor = theme.text;
    swatch.selected = [themes[i].identifier isEqualToString:theme.identifier];
    __weak POverlay *weakSelf = self;
    swatch.onPick = ^(PTheme *picked) {
      [[weakSelf browserRef] setTheme:picked animated:YES];
    };
    [content addSubview:swatch];
    [_swatches addObject:swatch];
  }
}

- (void)addCardsTo:(NSView *)content atY:(CGFloat)y width:(CGFloat)w theme:(PTheme *)theme {
  NSArray<NSDictionary<NSString *, NSString *> *> *catalog = PLayout.catalog;
  CGFloat gap = 14, cell = (w - 3 * gap) / 4;
  for (NSUInteger i = 0; i < catalog.count; i++) {
    PLayoutCard *card = [[PLayoutCard alloc] initWithFrame:NSMakeRect(i * (cell + gap), y, cell, 184)];
    card.layoutId = catalog[i][@"id"];
    card.name = catalog[i][@"name"];
    card.blurb = catalog[i][@"blurb"];
    card.theme = theme;
    card.textColor = theme.text;
    card.dimColor = theme.dim;
    card.selected = [card.layoutId isEqualToString:_browser.layoutIdentifier];
    __weak POverlay *weakSelf = self;
    card.onPick = ^(NSString *identifier) {
      [[weakSelf browserRef] setLayoutIdentifier:identifier animated:YES];
    };
    [content addSubview:card];
    [_cards addObject:card];
  }
}

- (PBrowser *)browserRef {
  return _browser;
}

- (void)buildWelcome:(NSView *)content width:(CGFloat)w height:(CGFloat)h theme:(PTheme *)theme {
  CGFloat orbSize = 320;
  CAGradientLayer *orb = [CAGradientLayer layer];
  orb.type = kCAGradientLayerRadial;
  orb.startPoint = CGPointMake(0.5, 0.5);
  orb.endPoint = CGPointMake(1.0, 1.0);
  orb.colors = @[
    (id)[theme.accent colorWithAlphaComponent:0.55].CGColor,
    (id)[theme.accent colorWithAlphaComponent:0.0].CGColor,
  ];
  orb.bounds = CGRectMake(0, 0, orbSize, orbSize);
  orb.position = CGPointMake(w / 2, h / 2 - 10);
  [content.layer addSublayer:orb];
  if (Dur(1) > 0) {
    CABasicAnimation *breathe = [CABasicAnimation animationWithKeyPath:@"transform.scale"];
    breathe.fromValue = @0.9;
    breathe.toValue = @1.12;
    breathe.duration = 3.6;
    breathe.autoreverses = YES;
    breathe.repeatCount = HUGE_VALF;
    breathe.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [orb addAnimation:breathe forKey:@"breathe"];
  }

  NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
  centered.alignment = NSTextAlignmentCenter;
  NSMutableAttributedString *mark = [[NSMutableAttributedString alloc]
      initWithString:@"Petrel"
          attributes:@{
            NSFontAttributeName : Rounded(76, NSFontWeightUltraLight),
            NSForegroundColorAttributeName : theme.text,
            NSKernAttributeName : @10,
            NSParagraphStyleAttributeName : centered,
          }];
  NSTextField *wordmark = [NSTextField labelWithAttributedString:mark];
  wordmark.alignment = NSTextAlignmentCenter;
  wordmark.frame = NSMakeRect(0, h / 2 - 76, w, 92);
  [content addSubview:wordmark];

  NSTextField *line = Text(@"Un navigateur léger, rapide, à ton image.", Rounded(19, NSFontWeightMedium), theme.text,
                           NSTextAlignmentCenter);
  line.frame = NSMakeRect(0, h / 2 + 28, w, 28);
  NSTextField *hint = Text(@"Prenons une minute pour le régler.", [NSFont systemFontOfSize:14.5], theme.dim,
                           NSTextAlignmentCenter);
  hint.frame = NSMakeRect(0, h / 2 + 62, w, 22);
  [content addSubview:line];
  [content addSubview:hint];
}

- (void)buildShortcuts:(NSView *)content width:(CGFloat)w theme:(PTheme *)theme {
  [self addHeading:@"Trois gestes suffisent"
               sub:@"Tout le reste se trouve dans la palette."
              into:content width:w theme:theme];
  NSArray<NSArray<NSString *> *> *rows = @[
    @[ @"⌘ K", @"La palette : onglets, adresses, thèmes, dispositions, commandes." ],
    @[ @"⌘ T", @"Nouvel onglet, avec la recherche déjà sélectionnée." ],
    @[ @"⌘ L", @"Saisir une adresse ou une recherche." ],
    @[ @"⌘ ⌥ 1–4", @"Changer de disposition en un instant." ],
    @[ @"⌘ 1–9", @"Aller directement à un onglet." ],
  ];
  CGFloat y = 112;
  for (NSArray<NSString *> *row in rows) {
    NSTextField *label = Text(row[0], [NSFont monospacedSystemFontOfSize:13.5 weight:NSFontWeightSemibold],
                              theme.text, NSTextAlignmentCenter);
    label.frame = NSMakeRect(0, 6, 104, 18);
    NSView *key = [[PFlippedView alloc] initWithFrame:NSMakeRect(0, y, 104, 30)];
    key.wantsLayer = YES;
    key.layer.cornerRadius = R(8);
    key.layer.backgroundColor = theme.surface.CGColor;
    [key addSubview:label];
    NSTextField *text = Text(row[1], [NSFont systemFontOfSize:15], theme.text);
    text.frame = NSMakeRect(126, y + 4, w - 126, 24);
    [content addSubview:key];
    [content addSubview:text];
    y += 48;
  }
}

- (void)buildDone:(NSView *)content width:(CGFloat)w height:(CGFloat)h theme:(PTheme *)theme {
  NSImageView *check = [NSImageView imageViewWithImage:Symbol(@"checkmark.circle.fill", 54)];
  check.contentTintColor = theme.accent;
  check.frame = NSMakeRect((w - 70) / 2, 40, 70, 70);
  NSTextField *title = Text(@"Tout est prêt", Rounded(34, NSFontWeightSemibold), theme.text, NSTextAlignmentCenter);
  title.frame = NSMakeRect(0, 126, w, 44);
  NSTextField *sub = Text(@"Les réglages restent à portée de ⌘ , et le tutoriel dans la palette.",
                          [NSFont systemFontOfSize:15], theme.dim, NSTextAlignmentCenter);
  sub.frame = NSMakeRect(0, 176, w, 24);
  PPillButton *defaultButton = [[PPillButton alloc] init];
  defaultButton.target = self;
  defaultButton.action = @selector(makeDefault:);
  [defaultButton setTitle:@"Définir Petrel comme navigateur par défaut" theme:theme];
  defaultButton.frame = NSMakeRect((w - defaultButton.frame.size.width) / 2, 232, defaultButton.frame.size.width, 38);
  for (NSView *view in @[ check, title, sub, defaultButton ]) [content addSubview:view];
}

- (void)makeDefault:(id)sender {
  [_browser makeDefaultBrowser:nil];
}

// Lignes `a \t b \t …` rendues par le cœur Rust.
static NSArray<NSArray<NSString *> *> *Rows(NSString *raw) {
  NSMutableArray *rows = [NSMutableArray array];
  for (NSString *line in [raw componentsSeparatedByString:@"\n"]) {
    if (line.length) [rows addObject:[line componentsSeparatedByString:@"\t"]];
  }
  return rows;
}

- (NSSegmentedControl *)segmented:(NSArray<NSString *> *)labels
                         selected:(NSInteger)selected
                           action:(SEL)action
                       identifier:(NSString *)identifier
                            theme:(PTheme *)theme {
  NSSegmentedControl *control = [NSSegmentedControl segmentedControlWithLabels:labels
                                                                  trackingMode:NSSegmentSwitchTrackingSelectOne
                                                                        target:self
                                                                        action:action];
  control.selectedSegment = selected;
  control.selectedSegmentBezelColor = theme.accent;
  control.identifier = identifier;
  for (NSInteger i = 0; i < (NSInteger)labels.count; i++) [control setWidth:84 forSegment:i];
  [control sizeToFit];
  return control;
}

// Une ligne de réglage : titre et explication à gauche, `control` à droite. Rend la hauteur occupée.
- (CGFloat)addRowAt:(CGFloat)y
              title:(NSString *)title
               hint:(NSString *)hint
            control:(NSView *)control
            content:(NSView *)content
              width:(CGFloat)w
              theme:(PTheme *)theme {
  const CGFloat height = 66;
  NSTextField *label = Text(title, [NSFont systemFontOfSize:15 weight:NSFontWeightSemibold], theme.text);
  label.frame = NSMakeRect(0, y + 10, MAX(w - control.frame.size.width - 24, 0), 20);
  NSTextField *sub = Text(hint, [NSFont systemFontOfSize:12.5], theme.dim);
  sub.frame = NSMakeRect(0, y + 32, MAX(w - control.frame.size.width - 24, 0), 30);
  NSRect frame = control.frame;
  frame.origin = NSMakePoint(w - frame.size.width, y + (height - frame.size.height) / 2);
  control.frame = frame;
  NSView *rule = [[PFlippedView alloc] initWithFrame:NSMakeRect(0, y + height - 1, w, 1)];
  rule.wantsLayer = YES;
  rule.layer.backgroundColor = theme.line.CGColor;
  for (NSView *view in @[ label, sub, control, rule ]) [content addSubview:view];
  return height;
}

- (void)buildSettings:(NSView *)content width:(CGFloat)w height:(CGFloat)h theme:(PTheme *)theme {
  NSTextField *heading = Text(@"Réglages", Rounded(30, NSFontWeightSemibold), theme.text);
  heading.frame = NSMakeRect(0, 0, w, 40);
  [content addSubview:heading];

  NSArray<NSString *> *names =
      @[ @"Apparence", @"Interface", @"Onglets", @"Recherche", @"Web", @"Vie privée", @"Général", @"Mémoire" ];
  NSSegmentedControl *pages = [self segmented:names
                                     selected:_step
                                       action:@selector(pageChanged:)
                                   identifier:@"page"
                                        theme:theme];
  // Huit noms : chacun la largeur de son texte, en plus petit quand la carte est étroite.
  pages.font = [NSFont systemFontOfSize:w < 680 ? 11 : 13];
  CGFloat widths[8] = {}, text = 0;
  for (NSUInteger i = 0; i < names.count; i++) {
    widths[i] = [names[i] sizeWithAttributes:@{NSFontAttributeName : pages.font}].width;
    text += widths[i];
  }
  CGFloat spare = MAX(6, floor((w - 16 - text) / (CGFloat)names.count));
  for (NSUInteger i = 0; i < names.count; i++) [pages setWidth:ceil(widths[i] + spare) forSegment:(NSInteger)i];
  [pages sizeToFit];
  pages.frame = NSMakeRect(0, 54, pages.frame.size.width, 28);
  [content addSubview:pages];

  switch (_step) {
    case 0: [self buildAppearancePage:content width:w theme:theme]; break;
    case 1: [self buildInterfacePage:content width:w theme:theme]; break;
    case 7: [self buildMemoryPage:content width:w height:h theme:theme]; break;
    default: [self buildListPage:content width:w height:h theme:theme]; break;
  }
}

// « Onglets », « Recherche », « Web », « Vie privée », « Général » : des lignes qui défilent.
- (void)buildListPage:(NSView *)content width:(CGFloat)w height:(CGFloat)h theme:(PTheme *)theme {
  NSArray<NSString *> *ids = @[ @"tabs", @"search", @"web", @"privacy", @"general" ];
  NSString *page = ids[(NSUInteger)MAX(0, MIN(_step - 2, 4))];
  PFlippedView *list = [[PFlippedView alloc] initWithFrame:NSMakeRect(0, 0, w, 0)];
  CGFloat y = 0;
  if ([page isEqualToString:@"privacy"]) y = [self addBlockerRowsAt:y content:list width:w theme:theme];
  if ([page isEqualToString:@"general"]) y = [self addUpdateRowsAt:y content:list width:w theme:theme];
  for (PSetting *setting in SettingsFor(page)) y += [self addSetting:setting at:y content:list width:w theme:theme];
  list.frame = NSMakeRect(0, 0, w, y);

  // S'il reste des lignes, on coupe au milieu de l'une d'elles : la suite se voit.
  CGFloat room = MAX(h - 96, 66);
  if (y > room) room = MAX(floor((room - 34) / 66) * 66 + 34, 66);
  CGFloat bar = [NSScroller scrollerWidthForControlSize:NSControlSizeRegular scrollerStyle:NSScrollerStyleLegacy];
  PListScroll *scroll = [[PListScroll alloc] initWithFrame:NSMakeRect(0, 96, w + bar, room)];
  scroll.drawsBackground = NO;
  scroll.hasVerticalScroller = YES;
  scroll.autohidesScrollers = YES;
  scroll.scrollerStyle = NSScrollerStyleLegacy;  // toujours visible : on voit qu’il reste des lignes
  scroll.documentView = list;
  [content addSubview:scroll];
  _list = scroll;
}

- (CGFloat)addSetting:(PSetting *)setting
                   at:(CGFloat)y
              content:(NSView *)content
                width:(CGFloat)w
                theme:(PTheme *)theme {
  NSString *current = Setting(setting.key);
  NSString *hint = setting.hint ?: @"";
  NSControl *control;
  if (setting.button) {
    PPillButton *button = [[PPillButton alloc] init];
    button.target = self;
    button.action = @selector(settingPressed:);
    button.identifier = setting.key;
    [button setTitle:setting.button theme:theme];
    control = button;
    if ([setting.key isEqualToString:@"downloadsFolder"]) {
      NSString *folder = Setting(@"downloads.folder");
      hint = folder ? folder.stringByAbbreviatingWithTildeInPath : @"Téléchargements";
    }
  } else if (setting.labels) {
    NSUInteger found = current ? [setting.values indexOfObject:current] : NSNotFound;
    NSInteger selected = found == NSNotFound ? 0 : (NSInteger)found;
    if (setting.labels.count <= 3) {
      NSSegmentedControl *choice = [self segmented:setting.labels
                                          selected:selected
                                            action:@selector(settingChosen:)
                                        identifier:setting.key
                                             theme:theme];
      CGFloat longest = 0;
      for (NSString *label in setting.labels) longest = MAX(longest, [label sizeWithAttributes:@{
                                                  NSFontAttributeName : [NSFont systemFontOfSize:13]
                                                }].width);
      for (NSInteger i = 0; i < choice.segmentCount; i++) [choice setWidth:MAX(58, longest + 20) forSegment:i];
      [choice sizeToFit];
      control = choice;
    } else {
      NSPopUpButton *menu = [[NSPopUpButton alloc] initWithFrame:NSMakeRect(0, 0, 200, 28) pullsDown:NO];
      [menu addItemsWithTitles:setting.labels];
      [menu selectItemAtIndex:selected];
      menu.identifier = setting.key;
      menu.target = self;
      menu.action = @selector(settingChosen:);
      control = menu;
    }
  } else {
    NSTextField *field = [NSTextField textFieldWithString:current ?: @""];
    field.identifier = setting.key;
    field.target = self;
    field.action = @selector(settingTyped:);
    field.cell.sendsActionOnEndEditing = YES;
    field.cell.scrollable = YES;
    field.cell.wraps = NO;
    field.frame = NSMakeRect(0, 0, MIN(300, w / 2), 24);
    control = field;
  }
  // Un champ garde un point de marge : son liseré serait rogné au bord.
  CGFloat right = [control isKindOfClass:NSTextField.class] ? w - 2 : w;
  return [self addRowAt:y title:setting.title hint:hint control:control content:content width:right theme:theme];
}

#pragma mark Réglages simples

- (void)settingChosen:(NSControl *)sender {
  NSInteger index = [sender isKindOfClass:NSPopUpButton.class] ? ((NSPopUpButton *)sender).indexOfSelectedItem
                                                              : ((NSSegmentedControl *)sender).selectedSegment;
  for (NSString *page in @[ @"tabs", @"search", @"web", @"privacy", @"general" ]) {
    for (PSetting *setting in SettingsFor(page)) {
      if (![setting.key isEqualToString:sender.identifier]) continue;
      if (index < 0 || index >= (NSInteger)setting.values.count) return;
      NSString *value = setting.values[(NSUInteger)index];
      // Une durée plus courte efface des pages : on le dit avant.
      if ([setting.key isEqualToString:@"history.keep"] && value.integerValue > 0 &&
          ![self confirm:[NSString stringWithFormat:@"Effacer les pages de plus de %@ jours ?", value] button:@"Effacer"]) {
        [self showStep:_step animated:NO];  // le choix d'avant revient
        return;
      }
      SetSetting(setting.key, value);
      [PWindows.shared settingChanged:setting.key];
      return;
    }
  }
}

- (void)settingTyped:(NSTextField *)sender {
  NSString *value = [sender.stringValue stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
  if ([value isEqualToString:Setting(sender.identifier) ?: @""]) return;
  SetSetting(sender.identifier, value);
  [PWindows.shared settingChanged:sender.identifier];
}

- (BOOL)confirm:(NSString *)question button:(NSString *)button {
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = question;
  [alert addButtonWithTitle:button];
  [alert addButtonWithTitle:@"Annuler"];
  return RunAlert(alert) == NSAlertFirstButtonReturn;
}

- (void)settingPressed:(NSButton *)sender {
  NSString *key = sender.identifier;
  __weak POverlay *weakSelf = self;
  if ([key isEqualToString:@"downloadsFolder"]) {
    if (Headless()) return;
    NSOpenPanel *panel = [NSOpenPanel openPanel];
    panel.canChooseDirectories = YES;
    panel.canChooseFiles = NO;
    panel.canCreateDirectories = YES;
    if ([panel runModal] != NSModalResponseOK || !panel.URL) return;
    SetSetting(@"downloads.folder", panel.URL.path);
    [self showStep:_step animated:NO];
  } else if ([key isEqualToString:@"reset"]) {
    if (![self confirm:@"Revenir aux réglages d’origine ?" button:@"Rétablir"]) return;
    for (NSString *each in AllSettingKeys()) SetSetting(each, @"");
    SetSetting(@"update.auto", @"");
    [PWindows.shared settingChanged:@""];
    [self showStep:_step animated:NO];
  } else {
    BOOL data = [key isEqualToString:@"clearData"];
    if (data && ![self confirm:@"Effacer les cookies et le stockage de tous les sites ?" button:@"Effacer"]) return;
    NSSet<NSString *> *caches = [NSSet setWithObjects:WKWebsiteDataTypeDiskCache, WKWebsiteDataTypeMemoryCache,
                                                      WKWebsiteDataTypeFetchCache, nil];
    NSMutableSet<NSString *> *types = [caches mutableCopy];
    if (data) {
      types = [WKWebsiteDataStore.allWebsiteDataTypes mutableCopy];
      [types minusSet:caches];
    }
    [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:types
                                             modifiedSince:NSDate.distantPast
                                         completionHandler:^{
      [[weakSelf browserRef] toast:data ? @"Cookies et stockage effacés" : @"Cache vidé" symbol:@"trash" top:NO action:nil];
    }];
  }
}

- (void)buildAppearancePage:(NSView *)content width:(CGFloat)w theme:(PTheme *)theme {
  const CGFloat base = 104;
  NSTextField *themes = Text(@"AMBIANCE", [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold], theme.dim);
  themes.frame = NSMakeRect(0, base, w, 16);
  [content addSubview:themes];
  [self addSwatchesTo:content atY:base + 22 width:w theme:theme];

  NSTextField *layouts = Text(@"DISPOSITION", [NSFont systemFontOfSize:11 weight:NSFontWeightSemibold], theme.dim);
  layouts.frame = NSMakeRect(0, base + 236, w, 16);
  [content addSubview:layouts];
  [self addCardsTo:content atY:base + 258 width:w theme:theme];
}

- (void)buildInterfacePage:(NSView *)content width:(CGFloat)w theme:(PTheme *)theme {
  CGFloat y = 100;
  for (NSArray<NSString *> *kind in Rows(Own(petrel_style_kinds()))) {
    if (kind.count < 4) continue;
    NSArray<NSArray<NSString *> *> *choices = Rows(Own(petrel_style_choices(kind[0].UTF8String)));
    NSMutableArray<NSString *> *labels = [NSMutableArray array];
    NSInteger selected = 0;
    for (NSUInteger i = 0; i < choices.count; i++) {
      [labels addObject:choices[i].count > 1 ? choices[i][1] : choices[i][0]];
      if ([choices[i][0] isEqualToString:kind[3]]) selected = (NSInteger)i;
    }
    NSSegmentedControl *control = [self segmented:labels
                                         selected:selected
                                           action:@selector(styleChosen:)
                                       identifier:kind[0]
                                            theme:theme];
    y += [self addRowAt:y title:kind[1] hint:kind[2] control:control content:content width:w theme:theme];
  }
  PPillButton *reset = [[PPillButton alloc] init];
  reset.target = self;
  reset.action = @selector(resetStyle:);
  [reset setTitle:@"Valeurs par défaut" theme:theme];
  reset.frame = NSMakeRect(0, y + 20, reset.frame.size.width, 38);
  [content addSubview:reset];
}

- (CGFloat)addBlockerRowsAt:(CGFloat)y content:(NSView *)content width:(CGFloat)w theme:(PTheme *)theme {
  NSArray<NSString *> *modes = @[ @"full", @"light", @"off" ];
  NSUInteger index = [modes indexOfObject:_browser.blockerMode];
  NSSegmentedControl *mode = [self segmented:@[ @"Complet", @"Léger", @"Non" ]
                                    selected:index == NSNotFound ? 0 : (NSInteger)index
                                      action:@selector(blockerChosen:)
                                  identifier:@"blocker"
                                       theme:theme];
  y += [self addRowAt:y title:@"Bloqueur de pubs et traqueurs" hint:_browser.blockerStatus
              control:mode content:content width:w theme:theme];

  PPillButton *clear = [[PPillButton alloc] init];
  clear.target = _browser;
  clear.action = @selector(clearHistory:);
  [clear setTitle:@"Effacer…" theme:theme];
  y += [self addRowAt:y title:@"Historique" hint:@"Les pages visitées servent aux suggestions."
              control:clear content:content width:w theme:theme];
  return y;
}

// Le bloqueur a avancé (liste prête, téléchargement) : la page affichée suit.
- (void)blockerChanged {
  if (_presented && !self.onboarding && _step == 5) [self showStep:_step animated:NO];
}

- (void)blockerChosen:(NSSegmentedControl *)sender {
  NSArray<NSString *> *modes = @[ @"full", @"light", @"off" ];
  [_browser setBlockerMode:modes[(NSUInteger)MAX(0, MIN(sender.selectedSegment, 2))]];
}

- (CGFloat)addUpdateRowsAt:(CGFloat)y content:(NSView *)content width:(CGFloat)w theme:(PTheme *)theme {
  NSArray<NSString *> *known = PKnownUpdate();
  BOOL available = known != nil;
  NSString *version = Own(petrel_version());
  NSString *versionHint = available
      ? [NSString stringWithFormat:@"Version %@. La %@ est disponible.", version, known[0]]
      : [NSString stringWithFormat:@"Version %@.", version];

  NSSegmentedControl *autoCheck = [self segmented:@[ @"Oui", @"Non" ]
                                         selected:[Setting(@"update.auto") isEqualToString:@"0"] ? 1 : 0
                                           action:@selector(autoUpdateChanged:)
                                       identifier:@"autoupdate"
                                            theme:theme];
  y += [self addRowAt:y title:@"Vérifier les mises à jour"
                 hint:@"Une fois par jour, auprès de GitHub. Rien n’est installé sans toi."
              control:autoCheck content:content width:w theme:theme];

  struct Action {
    NSString *title, *hint, *button;
    SEL selector;
    id target;
  };
  Action actions[] = {
      {@"Petrel", versionHint, available ? (PCanInstallUpdate() ? @"Installer" : @"Voir") : @"Rechercher", @selector(checkForUpdates:), _browser},
      {@"Tutoriel", @"Revoir la présentation de Petrel.", @"Revoir", @selector(showTutorial:), _browser},
      {@"Navigateur par défaut", @"Ouvre dans Petrel les liens des autres apps.", @"Définir", @selector(makeDefaultBrowser:), _browser},
  };
  for (Action &action : actions) {
    PPillButton *button = [[PPillButton alloc] init];
    button.target = action.target;
    button.action = action.selector;
    [button setTitle:action.button theme:theme];
    y += [self addRowAt:y title:action.title hint:action.hint control:button content:content width:w theme:theme];
  }
  return y;
}

// Ce que pèsent les onglets, lu à l'ouverture de la page seulement.
- (void)buildMemoryPage:(NSView *)content width:(CGFloat)w height:(CGFloat)h theme:(PTheme *)theme {
  CGFloat y = 100;
  NSArray<NSString *> *delays = @[ @"0", @"1", @"5", @"10", @"30" ];
  NSUInteger delay = [delays indexOfObject:Setting(@"discard.minutes") ?: @"5"];
  NSSegmentedControl *sleep = [self segmented:@[ @"Jamais", @"1 min", @"5 min", @"10 min", @"30 min" ]
                                     selected:delay == NSNotFound ? 2 : (NSInteger)delay
                                       action:@selector(sleepChanged:)
                                   identifier:@"sleep"
                                        theme:theme];
  for (NSInteger i = 0; i < sleep.segmentCount; i++) [sleep setWidth:62 forSegment:i];
  [sleep sizeToFit];
  y += [self addRowAt:y title:@"Endormir les onglets inactifs" hint:@"Sauf celui qu’on regarde ou qui joue."
              control:sleep content:content width:w theme:theme];

  NSSegmentedControl *hover = [self segmented:@[ @"Oui", @"Non" ]
                                     selected:[Setting(@"memory.hover") isEqualToString:@"0"] ? 1 : 0
                                       action:@selector(hoverMemoryChanged:)
                                   identifier:@"hover"
                                        theme:theme];
  y += [self addRowAt:y title:@"Mémoire au survol d’un onglet" hint:@"Aussi affichée dans la palette (⌘K)."
              control:hover content:content width:w theme:theme];

  // Les onglets de toutes les fenêtres, les plus lourds d'abord.
  NSMutableArray<PTab *> *tabs = [NSMutableArray array];
  NSMutableSet<PTab *> *watched = [NSMutableSet set];
  NSMutableDictionary<NSValue *, NSNumber *> *weight = [NSMutableDictionary dictionary];
  NSMutableDictionary<NSNumber *, NSNumber *> *processes = [NSMutableDictionary dictionary];
  for (PBrowser *browser in PWindows.shared.all) {
    if (browser.selected) [watched addObject:browser.selected];
    for (PTab *tab in browser.tabs) {
      pid_t pid = tab.dormant ? 0 : ProcessOfWeb(tab.web);
      uint64_t bytes = FootprintOfProcess(pid);
      if (pid) processes[@(pid)] = @(bytes);
      weight[[NSValue valueWithNonretainedObject:tab]] = @(bytes);
      [tabs addObject:tab];
    }
  }
  [tabs sortWithOptions:NSSortStable usingComparator:^NSComparisonResult(PTab *a, PTab *b) {
    return [weight[[NSValue valueWithNonretainedObject:b]] compare:weight[[NSValue valueWithNonretainedObject:a]]];
  }];
  uint64_t pages = 0;
  for (NSNumber *bytes in processes.allValues) pages += bytes.unsignedLongLongValue;

  PPillButton *all = [[PPillButton alloc] init];
  all.target = _browser;
  all.action = @selector(sleepOtherTabs:);
  [all setTitle:@"Endormir les autres" theme:theme];
  NSString *total = [NSString stringWithFormat:@"Petrel %@ · pages %@", MemoryLabel(FootprintOfProcess(getpid())),
                                               pages ? MemoryLabel(pages) : @"0 Mo"];
  y += [self addRowAt:y title:total hint:@"Lue à l’ouverture de cette page." control:all content:content width:w theme:theme];

  _memoryTabs = tabs;
  NSUInteger fit = (NSUInteger)MAX(0, floor((h - y - 22) / 36));
  for (NSUInteger i = 0; i < MIN(tabs.count, fit); i++) {
    PTab *tab = tabs[i];
    NSTextField *name = [NSTextField labelWithString:tab.displayTitle];
    name.font = [NSFont systemFontOfSize:13.5];
    name.textColor = tab.dormant ? theme.dim : theme.text;
    name.lineBreakMode = NSLineBreakByTruncatingTail;
    name.frame = NSMakeRect(0, y + 9, MAX(w - 210, 60), 18);
    NSTextField *state = Text(MemoryState(tab), [NSFont monospacedDigitSystemFontOfSize:13 weight:NSFontWeightMedium],
                              theme.dim, NSTextAlignmentRight);
    state.frame = NSMakeRect(w - 200, y + 9, 90, 18);
    for (NSView *view in @[ name, state ]) [content addSubview:view];
    if (!tab.dormant && ![watched containsObject:tab]) {
      PPillButton *one = [[PPillButton alloc] init];
      one.target = self;
      one.action = @selector(sleepOne:);
      one.tag = (NSInteger)i;
      [one setTitle:@"Endormir" theme:theme];
      one.frame = NSMakeRect(w - one.frame.size.width, y + 3, one.frame.size.width, 30);
      one.layer.cornerRadius = MIN(R(15), 15);
      [content addSubview:one];
    }
    y += 36;
  }
  if (tabs.count > fit) {
    NSTextField *more = Text([NSString stringWithFormat:@"et %lu autres, plus légers ou endormis", (unsigned long)(tabs.count - fit)],
                             [NSFont systemFontOfSize:12.5], theme.dim);
    more.frame = NSMakeRect(0, y + 4, w, 18);
    [content addSubview:more];
  }
}

- (void)sleepOne:(NSButton *)sender {
  if (sender.tag < 0 || sender.tag >= (NSInteger)_memoryTabs.count) return;
  PTab *tab = _memoryTabs[(NSUInteger)sender.tag];
  __weak POverlay *weakSelf = self;
  for (PBrowser *browser in PWindows.shared.all) {
    if (![browser.tabs containsObject:tab]) continue;
    [browser discardIfQuiet:tab done:^(BOOL slept) {
      if (!slept) {
        [[weakSelf browserRef] toast:@"Cet onglet joue ou charge encore" symbol:@"speaker.wave.2" top:NO action:nil];
      }
      [weakSelf memoryChanged];
    }];
  }
}

// La mémoire met un instant à revenir au système : la page se relit juste après.
- (void)memoryChanged {
  __weak POverlay *weakSelf = self;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    [weakSelf reloadMemoryPage];
  });
}

- (void)reloadMemoryPage {
  if (_presented && !self.onboarding && _step == 7) [self showStep:_step animated:NO];
}

- (void)hoverMemoryChanged:(NSSegmentedControl *)sender {
  SetSetting(@"memory.hover", sender.selectedSegment == 1 ? @"0" : @"1");
}

- (void)pageChanged:(NSSegmentedControl *)sender {
  [self showStep:sender.selectedSegment animated:YES];
}

- (void)styleChosen:(NSSegmentedControl *)sender {
  NSString *kind = sender.identifier;
  NSArray<NSArray<NSString *> *> *choices = Rows(Own(petrel_style_choices(kind.UTF8String)));
  NSInteger index = sender.selectedSegment;
  if (index >= 0 && index < (NSInteger)choices.count) [_browser setStyle:kind choice:choices[(NSUInteger)index][0]];
}

- (void)resetStyle:(id)sender {
  for (NSArray<NSString *> *kind in Rows(Own(petrel_style_kinds()))) SetSetting([@"ui." stringByAppendingString:kind[0]], @"");
  [_browser setStyle:@"" choice:@""];  // relit les coefficients et reconstruit le châssis
  [self showStep:_step animated:NO];
}

- (void)autoUpdateChanged:(NSSegmentedControl *)sender {
  SetSetting(@"update.auto", sender.selectedSegment == 1 ? @"0" : @"1");
}

- (void)sleepChanged:(NSSegmentedControl *)sender {
  NSArray<NSString *> *values = @[ @"0", @"1", @"5", @"10", @"30" ];
  SetSetting(@"discard.minutes", values[(NSUInteger)sender.selectedSegment]);
}

// Les arrondis ont changé : la carte et ses boutons suivent tout de suite.
- (void)styleChanged {
  if (!_presented) return;
  _card.layer.cornerRadius = R(24);
  for (PPillButton *button in @[ _next ?: (id)NSNull.null, _previous ?: (id)NSNull.null, _close ?: (id)NSNull.null ]) {
    if ([button isKindOfClass:PPillButton.class]) button.layer.cornerRadius = MIN(R(19), 19);
  }
}

#pragma mark Clavier et souris

- (void)keyDown:(NSEvent *)event {
  switch (event.keyCode) {
    case 36:   // Entrée
    case 124:  // →
      if ([self onboarding]) {
        [self next:nil];
      } else if (event.keyCode == 36) {
        [self finish:nil];
      }
      break;
    case 123:  // ←
      if ([self onboarding]) [self previous:nil];
      break;
    case 53:  // Échap
      [self finish:nil];
      break;
    default: [super keyDown:event];
  }
}

- (void)mouseDown:(NSEvent *)event {
  if (_mode == POverlayModeSettings) {
    NSPoint p = [self convertPoint:event.locationInWindow fromView:nil];
    if (!NSPointInRect(p, _card.frame)) [self finish:nil];
  }
}

@end
