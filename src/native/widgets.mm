#import "memory.h"
#import "widgets.h"

#import "keepass.h"
#import "suggest.h"

using namespace petrel;

namespace {

NSImage *Symbol(NSString *name, CGFloat size, NSFontWeight weight = NSFontWeightMedium) {
  NSImage *image = [NSImage imageWithSystemSymbolName:name accessibilityDescription:nil];
  NSImageSymbolConfiguration *config =
      [NSImageSymbolConfiguration configurationWithPointSize:size weight:weight];
  return [image imageWithSymbolConfiguration:config];
}

NSTextField *Label(CGFloat size, NSFontWeight weight) {
  NSTextField *label = [NSTextField labelWithString:@""];
  label.font = [NSFont systemFontOfSize:size weight:weight];
  label.lineBreakMode = NSLineBreakByTruncatingTail;
  label.allowsDefaultTighteningForTruncation = NO;
  return label;
}

}  // namespace

#pragma mark - Vues de base

@implementation PFlippedView
- (BOOL)isFlipped {
  return YES;
}
@end

@implementation PPassthroughView
- (NSView *)hitTest:(NSPoint)point {
  NSView *hit = [super hitTest:point];
  return hit == self ? nil : hit;
}
@end

@implementation PGradientView {
  CAGradientLayer *_gradient;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    _gradient = [CAGradientLayer layer];
    _gradient.startPoint = CGPointMake(0.15, 1.0);  // haut-gauche (axe Y de la couche vers le haut)
    _gradient.endPoint = CGPointMake(0.85, 0.0);
    self.layer = _gradient;  // couche « hébergée » : les couleurs changent en fondu
    self.wantsLayer = YES;
  }
  return self;
}

- (void)setTop:(NSColor *)top bottom:(NSColor *)bottom {
  _gradient.colors = @[ (id)top.CGColor, (id)bottom.CGColor ];
}

@end

#pragma mark - Bouton d'icône

@implementation PIconButton {
  NSTrackingArea *_area;
  BOOL _hover;
  PTheme *_theme;
}

+ (instancetype)symbol:(NSString *)name tip:(NSString *)tip target:(id)target action:(SEL)action {
  PIconButton *button = [[PIconButton alloc] initWithFrame:NSMakeRect(0, 0, 30, 30)];
  button.target = target;
  button.action = action;
  [button setSymbol:name tip:tip];
  return button;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.bordered = NO;
    self.imagePosition = NSImageOnly;
    self.imageScaling = NSImageScaleNone;
    self.wantsLayer = YES;
    self.layer.cornerRadius = MIN(R(8), 15);
    [self setButtonType:NSButtonTypeMomentaryChange];
  }
  return self;
}

- (void)setSymbol:(NSString *)name tip:(NSString *)tip {
  self.image = Symbol(name, 13);
  self.toolTip = tip;
  self.accessibilityLabel = tip;
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  self.contentTintColor = theme.text;
  [self refreshBackground];
}

- (void)setEnabled:(BOOL)enabled {
  [super setEnabled:enabled];
  self.alphaValue = enabled ? 1.0 : 0.32;
}

- (void)refreshBackground {
  BOOL lit = _hover && self.isEnabled;
  self.layer.backgroundColor = (lit ? _theme.surface : NSColor.clearColor).CGColor;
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

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

@end

#pragma mark - Progression

@implementation PProgressLine {
  CALayer *_bar;
  double _shown;
  BOOL _loading;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    _bar = [CALayer layer];
    _bar.opacity = 0;
    [self.layer addSublayer:_bar];
  }
  return self;
}

- (void)applyTheme:(PTheme *)theme {
  _bar.backgroundColor = theme.accent.CGColor;
}

- (void)layout {
  [super layout];
  [CATransaction begin];
  [CATransaction setDisableActions:YES];
  _bar.frame = CGRectMake(0, 0, self.bounds.size.width * _shown, self.bounds.size.height);
  [CATransaction commit];
}

- (void)setProgress:(double)progress loading:(BOOL)loading {
  _loading = loading;
  [CATransaction begin];
  [CATransaction setAnimationDuration:Dur(loading ? 0.35 : 0.25)];
  if (loading) {
    _shown = MAX(progress, 0.08);
    _bar.opacity = 1;
  } else {
    _shown = 1;
    _bar.opacity = 0;
  }
  _bar.frame = CGRectMake(0, 0, self.bounds.size.width * _shown, self.bounds.size.height);
  [CATransaction commit];
  if (!loading) {
    __weak PProgressLine *weakSelf = self;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
                     PProgressLine *strongSelf = weakSelf;
                     if (!strongSelf || strongSelf->_loading) return;
                     strongSelf->_shown = 0;
                     [strongSelf setNeedsLayout:YES];
                   });
  }
}

@end

#pragma mark - Barre d'adresse

@interface PField : NSTextField
@property(nonatomic, copy) void (^onFocus)(void);
@end

@implementation PField
- (BOOL)becomeFirstResponder {
  self.cell.scrollable = YES;  // en saisie on fait défiler ; au repos le texte trop long finit par « … »
  BOOL accepted = [super becomeFirstResponder];
  if (accepted && self.onFocus) self.onFocus();
  return accepted;
}
@end

@implementation PAddressBar {
  PField *_field;
  PProgressLine *_progress;
  NSString *_full;
  BOOL _startPage;
  BOOL _focused;
  PTheme *_theme;
  PSuggestions *_suggest;
  PIconButton *_star;
  BOOL _starred;
  PIconButton *_shield;
  BOOL _shieldOff;
  NSButton *_zoom;
  NSInteger _zoomPercent;
  PIconButton *_key;
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.masksToBounds = YES;
    self.layer.borderWidth = 1.5;

    _suggest = [[PSuggestions alloc] init];

    _field = [[PField alloc] init];
    _field.bordered = NO;
    _field.bezeled = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [NSFont systemFontOfSize:T(13)];
    _field.alignment = NSTextAlignmentLeft;
    _field.lineBreakMode = NSLineBreakByTruncatingTail;
    _field.usesSingleLineMode = YES;
    _field.cell.scrollable = YES;
    _field.placeholderString = @"Rechercher ou saisir une adresse";
    _field.delegate = self;
    __weak PAddressBar *weakSelf = self;
    _field.onFocus = ^{
      dispatch_async(dispatch_get_main_queue(), ^{
        [weakSelf didFocus];
      });
    };
    __weak PSuggestions *weakSuggest = _suggest;
    _suggest.onPick = ^(NSString *url) {
      [weakSuggest hide];
      if (weakSelf.onSubmit) weakSelf.onSubmit(url);
    };
    [self addSubview:_field];

    _star = [PIconButton symbol:@"star" tip:@"Ajouter aux favoris (⌘D)" target:self action:@selector(starClicked:)];
    _star.hidden = YES;
    [self addSubview:_star];

    _key = [PIconButton symbol:@"key" tip:@"Remplir avec KeePassXC (⇧⌘L)" target:self action:@selector(keyClicked:)];
    _key.image = PKeePass.icon ?: _key.image;  // le logo de KeePassXC plutôt qu'une clé anonyme
    _key.hidden = YES;
    [self addSubview:_key];

    _shield = [PIconButton symbol:@"shield.lefthalf.filled" tip:@"Bloqueur actif sur ce site" target:self action:@selector(shieldClicked:)];
    _shield.hidden = YES;
    [self addSubview:_shield];

    _zoom = [NSButton buttonWithTitle:@"" target:self action:@selector(zoomClicked:)];
    _zoom.bordered = NO;
    _zoom.wantsLayer = YES;
    _zoom.toolTip = @"Revenir au zoom habituel (⌘0)";
    _zoom.hidden = YES;
    [self addSubview:_zoom];

    _progress = [[PProgressLine alloc] init];
    [self addSubview:_progress];
  }
  return self;
}

- (BOOL)editing {
  return _field.currentEditor != nil;
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  self.layer.cornerRadius = MIN(b.size.height / 2, R(17));
  CGFloat zoomWidth = _zoom.hidden ? 0 : 50;
  CGFloat starWidth = (_star.hidden ? 0 : 26) + (_shield.hidden ? 0 : 24) + (_key.hidden ? 0 : 24) + zoomWidth;
  _field.frame = NSMakeRect(16, (b.size.height - 18) / 2, MAX(b.size.width - 32 - starWidth, 10), 18);
  CGFloat starSize = MIN(24, b.size.height - 4);
  _star.frame = NSMakeRect(b.size.width - starSize - 6, (b.size.height - starSize) / 2, starSize, starSize);
  _shield.frame = NSMakeRect(NSMinX(_star.frame) - starSize - 2, _star.frame.origin.y, starSize, starSize);
  CGFloat right = !_shield.hidden ? NSMinX(_shield.frame) : !_star.hidden ? NSMinX(_star.frame) : b.size.width - 8;
  _key.frame = NSMakeRect(right - starSize - 2, _star.frame.origin.y, starSize, starSize);
  if (!_key.hidden) right = NSMinX(_key.frame);
  _zoom.frame = NSMakeRect(right - 48, (b.size.height - 20) / 2, 46, 20);
  _zoom.layer.cornerRadius = MIN(10, R(10));
  _progress.frame = NSMakeRect(0, 0, b.size.width, 2);
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  self.layer.backgroundColor = theme.surface.CGColor;
  self.layer.borderColor = [theme.accent colorWithAlphaComponent:_focused ? 0.9 : 0.0].CGColor;
  _field.textColor = theme.text;
  _field.placeholderAttributedString = [[NSAttributedString alloc]
      initWithString:_field.placeholderString ?: @""
          attributes:@{
            NSForegroundColorAttributeName : theme.dim,
            NSFontAttributeName : _field.font,
          }];
  [_progress applyTheme:theme];
  [_star applyTheme:theme];
  [_shield applyTheme:theme];
  [self refreshStar];
  [self refreshZoom];
  if (!self.editing) [self refreshText];
}

- (void)refreshStar {
  [_star setSymbol:_starred ? @"star.fill" : @"star" tip:_starred ? @"Retirer des favoris (⌘D)" : @"Ajouter aux favoris (⌘D)"];
  if (_theme) _star.contentTintColor = _starred ? _theme.accent : _theme.dim;
  [_shield setSymbol:_shieldOff ? @"shield.slash" : @"shield.lefthalf.filled"
                 tip:_shieldOff ? @"Bloqueur désactivé sur ce site" : @"Bloqueur actif sur ce site"];
  if (_theme) _shield.contentTintColor = _shieldOff ? _theme.dim : _theme.accent;
}

- (void)refreshZoom {
  _zoom.layer.backgroundColor = [_theme.accent colorWithAlphaComponent:0.18].CGColor;
  _zoom.attributedTitle = [[NSAttributedString alloc]
      initWithString:[NSString stringWithFormat:@"%ld %%", (long)_zoomPercent]
          attributes:@{
            NSForegroundColorAttributeName : _theme.text ?: NSColor.labelColor,
            NSFontAttributeName : [NSFont monospacedDigitSystemFontOfSize:10.5 weight:NSFontWeightSemibold],
          }];
}

- (void)setZoom:(NSInteger)percent {
  _zoomPercent = percent;
  BOOL hidden = percent == 0;
  if (_zoom.hidden != hidden) {
    _zoom.hidden = hidden;
    [self setNeedsLayout:YES];
  }
  [self refreshZoom];
}

- (void)zoomClicked:(id)sender {
  if (_onZoom) _onZoom();
}

- (void)keyClicked:(id)sender {
  if (_onKey) _onKey();
}

- (void)shieldClicked:(id)sender {
  if (_onShield) _onShield();
}

- (void)starClicked:(id)sender {
  if (_onStar) _onStar();
}

- (void)setURL:(NSURL *)url startPage:(BOOL)startPage {
  _full = url.absoluteString;
  _startPage = startPage;
  NSString *scheme = url.scheme.lowercaseString;
  BOOL canStar = !startPage && ([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"]);
  _starred = canStar && petrel_bookmark_contains(_full.UTF8String) != 0;
  BOOL shield = canStar && ![Setting(@"blocker.mode") isEqualToString:@"off"];
  _shieldOff = shield && petrel_blocker_site_allowed(_full.UTF8String) != 0;
  BOOL key = canStar && PKeePass.available;
  if (_star.hidden == canStar || _shield.hidden == shield || _key.hidden == key) {
    _key.hidden = !key;
    _shield.hidden = !shield;
    _star.hidden = !canStar;
    [self setNeedsLayout:YES];
  }
  [self refreshStar];
  if (!self.editing) [self refreshText];
}

- (void)setProgress:(double)progress loading:(BOOL)loading {
  [_progress setProgress:progress loading:loading];
}

// L'adresse entière : le domaine ressort, le reste est en retrait. Un « nom:motdepasse@ » n'est jamais
// montré : il afficherait un secret, ou pousserait le vrai domaine hors de la barre.
- (NSString *)visibleAddress {
  if (_startPage || !_full || [_full isEqualToString:@"about:blank"]) return @"";
  return PublicAddress(_full);
}

- (void)refreshText {
  NSString *address = self.visibleAddress;
  NSURLComponents *parts = [NSURLComponents componentsWithString:address];
  _field.toolTip = address.length ? address : nil;
  _field.lineBreakMode = NSLineBreakByTruncatingTail;
  if (!address.length || !_theme) {
    _field.stringValue = address;
    return;
  }
  NSMutableParagraphStyle *cut = [[NSMutableParagraphStyle alloc] init];
  cut.lineBreakMode = NSLineBreakByTruncatingTail;
  NSMutableAttributedString *shown = [[NSMutableAttributedString alloc]
      initWithString:address
          attributes:@{
            NSParagraphStyleAttributeName : cut,
            NSFontAttributeName : _field.font,
            NSForegroundColorAttributeName : _theme.text,
          }];
  NSRange host = parts.rangeOfHost;
  if (host.location != NSNotFound && host.length && [parts.string isEqualToString:address]) {
    NSUInteger end = NSMaxRange(parts.rangeOfPort.location != NSNotFound ? parts.rangeOfPort : host);
    [shown addAttribute:NSForegroundColorAttributeName value:_theme.dim range:NSMakeRange(0, host.location)];
    [shown addAttribute:NSForegroundColorAttributeName value:_theme.dim range:NSMakeRange(end, address.length - end)];
  }
  _field.attributedStringValue = shown;
}

- (void)focus {
  [self.window makeFirstResponder:_field];
}

- (void)setFocused:(BOOL)focused {
  _focused = focused;
  NSColor *to = [_theme.accent colorWithAlphaComponent:focused ? 0.9 : 0.0];
  CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"borderColor"];
  fade.fromValue = (id)self.layer.borderColor;
  fade.toValue = (id)to.CGColor;
  fade.duration = Dur(0.22);
  [self.layer addAnimation:fade forKey:@"border"];
  self.layer.borderColor = to.CGColor;
}

- (void)didFocus {
  _field.stringValue = self.visibleAddress;
  _field.alignment = NSTextAlignmentLeft;
  [_field selectText:nil];
  [self setFocused:YES];
}

- (void)controlTextDidChange:(NSNotification *)note {
  [_suggest updateForQuery:_field.stringValue anchor:self theme:_theme];
}

- (void)controlTextDidEndEditing:(NSNotification *)note {
  [_suggest hide];
  _field.alignment = NSTextAlignmentLeft;
  [self refreshText];
  [self setFocused:NO];
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command {
  if (command == @selector(cancelOperation:)) {
    BOOL listed = _suggest.visible;
    [_suggest hide];
    if (!listed && _onCancel) _onCancel();  // un premier Échap ferme la liste, le second quitte la barre
    return YES;
  }
  if (command == @selector(moveDown:)) return [_suggest moveSelection:1];
  if (command == @selector(moveUp:)) return [_suggest moveSelection:-1];
  // Lu ici, dans l'éditeur : laisser le champ finir sa saisie remettrait l'ancienne adresse
  // avant qu'on ait pu lire la nouvelle.
  if (command == @selector(insertNewline:)) {
    NSString *entry = _suggest.selectedURL ?: [view.string copy];
    [_suggest hide];
    if (_onSubmit) _onSubmit(entry);
    return YES;
  }
  return NO;
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

- (void)mouseDown:(NSEvent *)event {
  if (!self.editing) [self focus];
}

@end

#pragma mark - Onglet

@implementation PTabItemView {
  PTabStyle _style;
  NSView *_badge;
  NSTextField *_letter;
  NSImageView *_glyph;
  NSImageView *_icon;  // icône du site
  BOOL _showsIcon;
  NSTextField *_title;
  PIconButton *_close;
  NSImageView *_pin;  // repère des onglets épinglés dans la barre latérale
  PTheme *_theme;
  NSTrackingArea *_area;
  BOOL _hover;
  NSPoint _downPoint;
  BOOL _dragging;
}

- (instancetype)initWithTab:(PTab *)tab style:(PTabStyle)style {
  if ((self = [super initWithFrame:NSMakeRect(0, 0, 120, 30)])) {
    _tab = tab;
    _style = style;
    self.wantsLayer = YES;

    _badge = [[PFlippedView alloc] init];
    _badge.wantsLayer = YES;
    [self addSubview:_badge];

    _letter = Label(10.5, NSFontWeightBold);
    _letter.alignment = NSTextAlignmentCenter;
    _letter.textColor = PHex(0x101010, 0.82);
    [_badge addSubview:_letter];

    _glyph = [NSImageView imageViewWithImage:Symbol(@"sparkle", 10, NSFontWeightBold)];
    _glyph.contentTintColor = PHex(0xFFFFFF, 0.95);
    [_badge addSubview:_glyph];

    _icon = [[NSImageView alloc] init];
    _icon.imageScaling = NSImageScaleProportionallyDown;
    _icon.hidden = YES;
    [_badge addSubview:_icon];

    if (style != PTabStyleDot) {
      _title = Label(T(12.5), NSFontWeightMedium);
      [self addSubview:_title];
      _close = [PIconButton symbol:@"xmark" tip:@"Fermer l’onglet" target:self action:@selector(closeClicked:)];
      _close.image = Symbol(@"xmark", 9, NSFontWeightBold);
      [self addSubview:_close];
      _pin = [NSImageView imageViewWithImage:Symbol(@"pin.fill", 9, NSFontWeightBold)];
      _pin.hidden = YES;
      [self addSubview:_pin];
    }
  }
  return self;
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  self.layer.cornerRadius = MIN(_style == PTabStyleDot ? R(15) : R(9), b.size.height / 2);
  CGFloat badge = S(_style == PTabStyleDot ? 20 : 18);
  BOOL compact = _style == PTabStyleChip && _tab.pinned;  // épinglé : l'icône seule
  if (_style == PTabStyleDot || compact) {
    _badge.frame = NSMakeRect((b.size.width - badge) / 2, (b.size.height - badge) / 2, badge, badge);
  } else {
    CGFloat pad = _style == PTabStyleRow ? 10 : 9;
    _badge.frame = NSMakeRect(pad, (b.size.height - badge) / 2, badge, badge);
    CGFloat closeSize = 20;
    CGFloat closeX = b.size.width - closeSize - 5;
    _close.frame = NSMakeRect(closeX, (b.size.height - closeSize) / 2, closeSize, closeSize);
    _pin.frame = NSMakeRect(closeX + 3, (b.size.height - 14) / 2, 14, 14);
    CGFloat titleX = pad + badge + 8;
    CGFloat titleRight = (_hover || _selected) ? closeX - 2 : b.size.width - pad;
    _title.frame = NSMakeRect(titleX, (b.size.height - 16) / 2, MAX(titleRight - titleX, 0), 16);
  }
  _badge.layer.cornerRadius = MIN(badge / 2, R(_showsIcon ? 5 : badge / 2));
  _icon.frame = NSInsetRect(NSMakeRect(0, 0, badge, badge), 1.5, 1.5);
  _letter.frame = NSMakeRect(0, (badge - 13) / 2, badge, 13);
  _glyph.frame = NSMakeRect(0, 0, badge, badge);
}

- (void)setSelected:(BOOL)selected {
  _selected = selected;
  [self refresh];
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  [_close applyTheme:theme];
  [self refresh];
}

- (void)refresh {
  PTab *tab = _tab;
  if (!tab || !_theme) return;
  // Badge : œil pour un onglet privé ; sinon l'icône du site ; sinon sa lettre ; sinon l'étoile d'accueil.
  NSImage *icon = tab.icon;
  BOOL priv = tab.isPrivate;
  NSString *monogram = (priv || icon) ? nil : tab.monogram;
  BOOL showsIcon = icon != nil;
  if (showsIcon != _showsIcon) {
    _showsIcon = showsIcon;
    [self setNeedsLayout:YES];
  }
  _icon.image = icon;
  _icon.hidden = !showsIcon;
  _letter.stringValue = monogram ?: @"";
  _letter.hidden = (monogram == nil);
  _glyph.hidden = (monogram != nil || showsIcon);
  _glyph.image = Symbol(priv ? @"eye.slash" : @"sparkle", 10, NSFontWeightBold);
  NSColor *badgeColor = priv ? PHex(0x6E5BA8) : showsIcon ? PHex(0xFFFFFF, 0.92) : (monogram ? tab.tint : _theme.accent);
  _badge.layer.backgroundColor = badgeColor.CGColor;

  NSString *title = tab.displayTitle;
  self.toolTip = title;
  // La mémoire n'est lue qu'au survol : rien ne mesure en continu.
  if (_hover && ![Setting(@"memory.hover") isEqualToString:@"0"]) {
    NSString *memory = MemoryState(tab);
    if (memory.length) self.toolTip = [NSString stringWithFormat:@"%@ · %@", title, memory];
  }
  _title.stringValue = title;
  _title.textColor = _selected ? _theme.text : _theme.dim;
  _title.alphaValue = tab.dormant ? 0.62 : 1.0;

  NSColor *fill = _selected ? _theme.active : (_hover ? _theme.surface : NSColor.clearColor);
  self.layer.backgroundColor = fill.CGColor;
  self.layer.borderWidth = _selected ? 1 : 0;
  self.layer.borderColor = _theme.line.CGColor;

  BOOL pinned = tab.pinned;
  BOOL compact = pinned && _style == PTabStyleChip;
  BOOL showClose = !pinned && (_hover || _selected);
  _close.alphaValue = showClose ? 1 : 0;
  _close.hidden = !showClose;
  _title.hidden = compact;
  _pin.hidden = !(pinned && _style == PTabStyleRow);
  _pin.contentTintColor = _theme.dim;
  if (_style == PTabStyleDot && pinned) {  // parmi les pastilles, un liseré d'accent
    self.layer.borderWidth = 1;
    self.layer.borderColor = [_theme.accent colorWithAlphaComponent:0.7].CGColor;
  }
  [self setNeedsLayout:YES];

  if (tab.loading) {
    if (![_badge.layer animationForKey:@"pulse"]) {
      CABasicAnimation *pulse = [CABasicAnimation animationWithKeyPath:@"opacity"];
      pulse.fromValue = @1.0;
      pulse.toValue = @0.35;
      pulse.duration = 0.7;
      pulse.autoreverses = YES;
      pulse.repeatCount = HUGE_VALF;
      [_badge.layer addAnimation:pulse forKey:@"pulse"];
    }
  } else {
    [_badge.layer removeAnimationForKey:@"pulse"];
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

- (void)mouseDown:(NSEvent *)event {
  _downPoint = event.locationInWindow;
  _dragging = NO;
  if (_onSelect && _tab) _onSelect(_tab);
}

- (void)mouseDragged:(NSEvent *)event {
  if (!_tab || !_onDrag) return;
  if (!_dragging) {
    NSPoint now = event.locationInWindow;
    if (hypot(now.x - _downPoint.x, now.y - _downPoint.y) < kDragThreshold) return;
    _dragging = YES;
    _onDrag(_tab, event, 0);
  }
  _onDrag(_tab, event, 1);
}

- (void)mouseUp:(NSEvent *)event {
  if (!_dragging) return;
  _dragging = NO;
  if (_tab && _onDrag) _onDrag(_tab, event, 2);
}

- (void)otherMouseUp:(NSEvent *)event {
  if (event.buttonNumber == 2 && _onClose && _tab) _onClose(_tab);
}

- (void)closeClicked:(id)sender {
  if (_onClose && _tab) _onClose(_tab);
}

- (NSMenu *)menuForEvent:(NSEvent *)event {
  NSMenu *menu = [[NSMenu alloc] init];
  if (!_tab.isPrivate) {  // un onglet privé ne se garde pas
    [menu addItemWithTitle:_tab.pinned ? @"Détacher l’onglet" : @"Épingler l’onglet"
                    action:@selector(togglePinClicked:)
             keyEquivalent:@""].target = self;
    [menu addItem:NSMenuItem.separatorItem];
  }
  [menu addItemWithTitle:@"Fermer l’onglet" action:@selector(closeClicked:) keyEquivalent:@""].target = self;
  [menu addItemWithTitle:@"Fermer les autres onglets" action:@selector(closeOthersClicked:) keyEquivalent:@""].target = self;
  return menu;
}

- (void)togglePinClicked:(id)sender {
  if (_onTogglePin && _tab) _onTogglePin(_tab);
}

- (void)closeOthersClicked:(id)sender {
  if (_onCloseOthers && _tab) _onCloseOthers(_tab);
}

@end

#pragma mark - Liste d'onglets

@implementation PTabListView {
  NSScrollView *_scroll;
  PFlippedView *_doc;
  NSMapTable<PTab *, PTabItemView *> *_items;
  PTheme *_theme;
  PTabStyle _style;
  PTab *_dragTab;
  CGFloat _dragGrab;
  NSUInteger _dragFrom, _dragIndex;
}

- (instancetype)initWithFrame:(NSRect)frame style:(PTabStyle)style {
  if ((self = [super initWithFrame:frame])) {
    _style = style;
    _items = [NSMapTable strongToStrongObjectsMapTable];
    self.wantsLayer = YES;

    _doc = [[PFlippedView alloc] initWithFrame:self.bounds];
    _scroll = [[NSScrollView alloc] initWithFrame:self.bounds];
    _scroll.drawsBackground = NO;
    _scroll.automaticallyAdjustsContentInsets = NO;  // pas de retrait sous la barre de titre
    _scroll.contentInsets = NSEdgeInsetsZero;
    _scroll.borderType = NSNoBorder;
    _scroll.scrollerStyle = NSScrollerStyleOverlay;
    _scroll.autohidesScrollers = YES;
    _scroll.hasVerticalScroller = (style == PTabStyleRow);
    _scroll.hasHorizontalScroller = (style != PTabStyleRow);
    _scroll.documentView = _doc;
    [self addSubview:_scroll];
  }
  return self;
}

- (PTabStyle)style {
  return _style;
}

- (void)setFrameSize:(NSSize)size {
  [super setFrameSize:size];
  _scroll.frame = self.bounds;
  [self reloadAnimated:NO];  // les cases dépendent de la taille : on recalcule tout de suite
}

- (CGFloat)gap {
  return _style == PTabStyleRow ? 2 : (_style == PTabStyleDot ? 6 : 4);
}

// Les onglets épinglés sont toujours en tête de liste.
- (NSUInteger)pinnedCount {
  NSUInteger count = 0;
  for (PTab *tab in [_host tabsForList]) count += tab.pinned;
  return count;
}

- (CGFloat)pinnedWidth {
  return S(38);
}

- (CGFloat)contentLength {
  NSUInteger n = [_host tabsForList].count;
  if (n == 0) return 0;
  CGFloat gaps = [self gap] * (n - 1);
  NSUInteger pinned = [self pinnedCount];
  switch (_style) {
    case PTabStyleChip: return pinned * [self pinnedWidth] + (n - pinned) * 200 + gaps;
    case PTabStyleRow: return n * S(34) + gaps;
    case PTabStyleDot: return n * S(30) + gaps;
  }
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  for (PTabItemView *item in _items.objectEnumerator) [item applyTheme:theme];
}

- (PTabItemView *)makeItem:(PTab *)tab {
  PTabItemView *item = [[PTabItemView alloc] initWithTab:tab style:_style];
  __weak PTabListView *weakSelf = self;
  item.onSelect = ^(PTab *t) { [weakSelf.host tabList:weakSelf selectTab:t]; };
  item.onClose = ^(PTab *t) { [weakSelf.host tabList:weakSelf closeTab:t]; };
  item.onCloseOthers = ^(PTab *t) { [weakSelf.host tabList:weakSelf closeOthers:t]; };
  item.onTogglePin = ^(PTab *t) { [weakSelf.host tabList:weakSelf togglePin:t]; };
  item.onDrag = ^(PTab *t, NSEvent *event, int phase) { [weakSelf dragTab:t event:event phase:phase]; };
  if (_theme) [item applyTheme:_theme];
  return item;
}

- (NSRect)frameForIndex:(NSUInteger)index of:(NSUInteger)count {
  NSRect b = self.bounds;
  CGFloat gap = [self gap];
  switch (_style) {
    case PTabStyleChip: {
      CGFloat h = MIN(S(30), b.size.height);
      NSUInteger pinned = MIN([self pinnedCount], count);
      CGFloat narrow = [self pinnedWidth], start = pinned * (narrow + gap);
      if (index < pinned) return NSMakeRect(index * (narrow + gap), (b.size.height - h) / 2, narrow, h);
      NSUInteger wide = count - pinned;
      CGFloat avail = b.size.width - start - gap * (wide - 1);
      CGFloat w = MAX(56, MIN(200, wide ? avail / wide : 200));
      return NSMakeRect(start + (index - pinned) * (w + gap), (b.size.height - h) / 2, w, h);
    }
    case PTabStyleRow:
      return NSMakeRect(0, index * (S(34) + gap), b.size.width, S(34));
    case PTabStyleDot: {
      CGFloat h = MIN(S(30), b.size.height);
      return NSMakeRect(index * (S(30) + gap), (b.size.height - h) / 2, S(30), h);
    }
  }
}

- (void)reloadAnimated:(BOOL)animated {
  NSArray<PTab *> *tabs = [_host tabsForList] ?: @[];
  PTab *selected = [_host selectedTabForList];
  NSSet<PTab *> *alive = [NSSet setWithArray:tabs];
  CGFloat duration = animated ? 0.3 : 0;

  for (PTab *tab in [_items.keyEnumerator allObjects]) {
    if ([alive containsObject:tab]) continue;
    PTabItemView *gone = [_items objectForKey:tab];
    [_items removeObjectForKey:tab];
    if (animated) {
      Animate(0.2, ^{ gone.alphaValue = 0; }, ^{ [gone removeFromSuperview]; });
    } else {
      [gone removeFromSuperview];
    }
  }

  NSUInteger n = tabs.count;
  NSMutableArray<PTabItemView *> *fresh = [NSMutableArray array];
  for (NSUInteger i = 0; i < n; i++) {
    PTabItemView *item = [_items objectForKey:tabs[i]];
    if (item) continue;
    item = [self makeItem:tabs[i]];
    [_items setObject:item forKey:tabs[i]];
    [_doc addSubview:item];
    if (animated) {  // départ : un peu plus petit, transparent, qui grandit sur place
      NSRect end = [self frameForIndex:i of:n];
      item.frame = NSInsetRect(end, end.size.width * 0.18, 0);
      item.alphaValue = 0;
      [item layoutSubtreeIfNeeded];
      [fresh addObject:item];
    }
  }

  NSRect b = self.bounds;
  NSRect last = n ? [self frameForIndex:n - 1 of:n] : NSZeroRect;
  _doc.frame = NSMakeRect(0, 0, MAX(b.size.width, NSMaxX(last)), MAX(b.size.height, NSMaxY(last)));

  PTabItemView *selectedItem = nil;
  Animate(duration, ^{
    for (NSUInteger i = 0; i < n; i++) {
      PTabItemView *item = [self->_items objectForKey:tabs[i]];
      item.frame = [self frameForIndex:i of:n];
      item.alphaValue = 1;
      item.selected = (tabs[i] == selected);
      [item setNeedsLayout:YES];
      [item layoutSubtreeIfNeeded];
    }
  });
  selectedItem = selected ? [_items objectForKey:selected] : nil;
  if (selectedItem) [_doc scrollRectToVisible:NSInsetRect(selectedItem.frame, -12, 0)];
}

#pragma mark - Glisser pour réordonner

- (NSArray<NSValue *> *)slotsForCount:(NSUInteger)count {
  NSMutableArray<NSValue *> *slots = [NSMutableArray arrayWithCapacity:count];
  for (NSUInteger i = 0; i < count; i++) [slots addObject:[NSValue valueWithRect:[self frameForIndex:i of:count]]];
  return slots;
}

- (void)dragTab:(PTab *)tab event:(NSEvent *)event phase:(int)phase {
  PTabItemView *item = [_items objectForKey:tab];
  NSArray<PTab *> *tabs = [_host tabsForList];
  NSUInteger n = tabs.count;
  BOOL horizontal = _style != PTabStyleRow;
  if (!item || n < 2) return;

  if (phase == 0) {
    _dragTab = tab;
    _dragFrom = _dragIndex = [tabs indexOfObject:tab];
    if (_dragFrom == NSNotFound) {
      _dragTab = nil;
      return;
    }
    NSPoint p = [_doc convertPoint:item.downPoint fromView:nil];
    _dragGrab = horizontal ? p.x - item.frame.origin.x : p.y - item.frame.origin.y;
    item.layer.zPosition = 10;
    item.layer.shadowOpacity = 0.3;
    item.layer.shadowRadius = 8;
    item.layer.shadowOffset = CGSizeMake(0, -3);
    return;
  }
  if (tab != _dragTab) return;

  if (phase == 1) {
    [_doc autoscroll:event];  // la liste défile quand on approche du bord
    NSPoint p = [_doc convertPoint:event.locationInWindow fromView:nil];
    NSArray<NSValue *> *slots = [self slotsForCount:n];
    NSRect last = slots.lastObject.rectValue, frame = item.frame;
    if (horizontal) {
      frame.origin.x = MAX(0, MIN(p.x - _dragGrab, NSMaxX(last) - frame.size.width));
    } else {
      frame.origin.y = MAX(0, MIN(p.y - _dragGrab, NSMaxY(last) - frame.size.height));
    }
    item.frame = frame;

    // On ne quitte pas son groupe (épinglés ou non) en glissant.
    NSUInteger pinned = [self pinnedCount];
    NSUInteger target = NearestSlot(slots, p);
    target = tab.pinned ? MIN(target, pinned - 1) : MAX(target, pinned);
    if (target == _dragIndex) return;
    _dragIndex = target;
    NSMutableArray<PTab *> *order = [tabs mutableCopy];
    [order removeObject:tab];
    [order insertObject:tab atIndex:target];
    Animate(0.18, ^{
      for (NSUInteger i = 0; i < n; i++) {
        if (order[i] == tab) continue;
        [self->_items objectForKey:order[i]].frame = [slots[i] rectValue];
      }
    });
    return;
  }

  // Fin : la liste de l'hôte fait foi, puis tout glisse à sa place.
  item.layer.zPosition = 0;
  item.layer.shadowOpacity = 0;
  _dragTab = nil;
  if (_dragIndex != _dragFrom) {
    [_host tabList:self moveTab:tab toIndex:_dragIndex];
  } else {
    [self reloadAnimated:YES];
  }
}

- (void)updateSelection {
  PTab *selected = [_host selectedTabForList];
  for (PTab *tab in _items.keyEnumerator) [_items objectForKey:tab].selected = (tab == selected);
  PTabItemView *item = selected ? [_items objectForKey:selected] : nil;
  if (item) [_doc scrollRectToVisible:NSInsetRect(item.frame, -12, 0)];
}

- (void)refreshTab:(PTab *)tab {
  [[_items objectForKey:tab] refresh];
}

@end

#pragma mark - Toast

@implementation PToast {
  NSTextField *_label;
  NSImageView *_icon;
  PTheme *_theme;
  NSTimer *_timer;
  void (^_action)(void);
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.borderWidth = 1;
    self.layer.shadowOpacity = 0.28;
    self.layer.shadowRadius = 14;
    self.layer.shadowOffset = CGSizeMake(0, -4);
    _label = Label(13, NSFontWeightMedium);
    _icon = [[NSImageView alloc] init];
    [self addSubview:_label];
    [self addSubview:_icon];
  }
  return self;
}

- (void)layout {
  [super layout];
  self.layer.cornerRadius = MIN(R(18), self.bounds.size.height / 2);
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  [self setNeedsLayout:YES];
  self.layer.backgroundColor = theme.active.CGColor;
  self.layer.borderColor = theme.line.CGColor;
  _label.textColor = theme.text;
  _icon.contentTintColor = theme.accent;
}

- (void)presentText:(NSString *)text
             symbol:(NSString *)symbol
             inView:(NSView *)parent
                top:(BOOL)top
             action:(void (^)(void))action {
  [_timer invalidate];
  _action = [action copy];
  _label.stringValue = text;
  _label.preferredMaxLayoutWidth = MAX(parent.bounds.size.width - 120, 120);
  [_label sizeToFit];
  _icon.image = symbol ? Symbol(symbol, 13, NSFontWeightSemibold) : nil;
  CGFloat iconWidth = symbol ? 22 : 0;
  CGFloat width = MIN(_label.frame.size.width + 36 + iconWidth, parent.bounds.size.width - 40);
  CGFloat height = 36;
  _icon.frame = NSMakeRect(14, 9, 18, 18);
  _label.frame = NSMakeRect(18 + iconWidth, (height - 17) / 2, width - 36 - iconWidth, 17);

  CGFloat x = (parent.bounds.size.width - width) / 2;
  CGFloat y = top ? 48 : parent.bounds.size.height - height - 28;
  CGFloat shift = top ? -10 : 10;
  BOOL appearing = self.superview != parent;
  if (appearing) {
    [parent addSubview:self];
    self.frame = NSMakeRect(x, y + shift, width, height);
    self.alphaValue = 0;
  }
  Animate(0.4, ^{
    self.frame = NSMakeRect(x, y, width, height);
    self.alphaValue = 1;
  });
  _timer = [NSTimer scheduledTimerWithTimeInterval:2.8 repeats:NO block:^(NSTimer *timer) {
    [self dismiss];
  }];
}

- (void)dismiss {
  [_timer invalidate];
  _action = nil;
  Animate(0.3, ^{ self.alphaValue = 0; }, ^{
    if (self.alphaValue == 0) [self removeFromSuperview];
  });
}

- (void)mouseDown:(NSEvent *)event {
  void (^action)(void) = _action;
  [self dismiss];
  if (action) action();
}

@end
