#import "find.h"

using namespace petrel;

@implementation PFindBar {
  NSImageView *_glass;
  NSTextField *_field, *_status;
  PIconButton *_previous, *_next, *_close;
  PTheme *_theme;
  BOOL _showing;
}

+ (NSSize)preferredSize {
  return NSMakeSize(360, S(40));
}

- (instancetype)initWithFrame:(NSRect)frame {
  if ((self = [super initWithFrame:frame])) {
    self.wantsLayer = YES;
    self.layer.borderWidth = 1;
    self.layer.shadowOpacity = 0.28;
    self.layer.shadowRadius = 14;
    self.layer.shadowOffset = CGSizeMake(0, -4);
    self.hidden = YES;

    NSImage *glass = [NSImage imageWithSystemSymbolName:@"magnifyingglass" accessibilityDescription:nil];
    _glass = [NSImageView imageViewWithImage:[glass imageWithSymbolConfiguration:[NSImageSymbolConfiguration
                                                                                     configurationWithPointSize:12
                                                                                                         weight:NSFontWeightMedium]]];
    _field = [[NSTextField alloc] init];
    _field.bordered = NO;
    _field.bezeled = NO;
    _field.drawsBackground = NO;
    _field.focusRingType = NSFocusRingTypeNone;
    _field.font = [NSFont systemFontOfSize:T(13.5)];
    _field.usesSingleLineMode = YES;
    _field.cell.scrollable = YES;
    _field.delegate = self;

    _status = [NSTextField labelWithString:@""];
    _status.font = [NSFont systemFontOfSize:T(11.5) weight:NSFontWeightMedium];
    _status.alignment = NSTextAlignmentRight;

    _previous = [PIconButton symbol:@"chevron.up" tip:@"Résultat précédent (⇧⌘G)" target:self action:@selector(previous:)];
    _next = [PIconButton symbol:@"chevron.down" tip:@"Résultat suivant (⌘G)" target:self action:@selector(next:)];
    _close = [PIconButton symbol:@"xmark" tip:@"Fermer (Échap)" target:self action:@selector(closeClicked:)];
    for (NSView *view in @[ _glass, _field, _status, _previous, _next, _close ]) [self addSubview:view];
  }
  return self;
}

- (BOOL)showing {
  return _showing;
}

- (NSString *)query {
  return _field.stringValue;
}

- (void)setQuery:(NSString *)query {
  _field.stringValue = query;
  [self controlTextDidChange:[NSNotification notificationWithName:NSControlTextDidChangeNotification object:_field]];
}

- (void)applyTheme:(PTheme *)theme {
  _theme = theme;
  self.layer.cornerRadius = MIN(R(14), self.bounds.size.height / 2);
  self.layer.backgroundColor = theme.active.CGColor;
  self.layer.borderColor = theme.line.CGColor;
  _glass.contentTintColor = theme.dim;
  _field.textColor = theme.text;
  _field.placeholderAttributedString = [[NSAttributedString alloc]
      initWithString:@"Rechercher dans la page"
          attributes:@{NSForegroundColorAttributeName : theme.dim, NSFontAttributeName : _field.font}];
  _status.textColor = theme.dim;
  for (PIconButton *button in @[ _previous, _next, _close ]) [button applyTheme:theme];
}

- (void)layout {
  [super layout];
  NSRect b = self.bounds;
  self.layer.cornerRadius = MIN(R(14), b.size.height / 2);
  CGFloat mid = (b.size.height - 28) / 2;
  _glass.frame = NSMakeRect(12, (b.size.height - 16) / 2, 16, 16);
  _close.frame = NSMakeRect(b.size.width - 34, mid, 28, 28);
  _next.frame = NSMakeRect(b.size.width - 62, mid, 28, 28);
  _previous.frame = NSMakeRect(b.size.width - 90, mid, 28, 28);
  _status.frame = NSMakeRect(b.size.width - 190, (b.size.height - 16) / 2, 96, 16);
  _field.frame = NSMakeRect(36, (b.size.height - 20) / 2, MAX(b.size.width - 36 - 194, 40), 20);
}

- (void)presentInView:(NSView *)root {
  if (self.superview != root) [root addSubview:self positioned:NSWindowAbove relativeTo:nil];
  if (_theme) [self applyTheme:_theme];
  if (!_showing) {
    _showing = YES;
    self.hidden = NO;
    self.alphaValue = 0;
    Animate(0.2, ^{ self.animator.alphaValue = 1; });
  }
  [self.window makeFirstResponder:_field];
  [_field selectText:nil];
}

- (void)dismiss {
  if (!_showing) return;
  _showing = NO;
  [_status setStringValue:@""];
  Animate(0.14, ^{ self.animator.alphaValue = 0; }, ^{
    if (!self->_showing) self.hidden = YES;
  });
}

- (void)setNotFound:(BOOL)notFound {
  _status.stringValue = notFound ? @"Introuvable" : @"";
  NSColor *bad = [NSColor colorWithCalibratedRed:0.86 green:0.26 blue:0.28 alpha:1];
  _field.textColor = notFound ? bad : _theme.text;
  _status.textColor = notFound ? bad : _theme.dim;
}

#pragma mark - Saisie

- (void)controlTextDidChange:(NSNotification *)note {
  if (_onSearch) _onSearch(_field.stringValue, NO, YES);
}

- (BOOL)control:(NSControl *)control textView:(NSTextView *)view doCommandBySelector:(SEL)command {
  if (command == @selector(insertNewline:)) {
    BOOL backwards = (NSApp.currentEvent.modifierFlags & NSEventModifierFlagShift) != 0;
    if (_onSearch) _onSearch(_field.stringValue, backwards, NO);
    return YES;
  }
  if (command == @selector(cancelOperation:)) {
    if (_onClose) _onClose();
    return YES;
  }
  return NO;
}

- (void)next:(id)sender {
  if (_onSearch) _onSearch(_field.stringValue, NO, NO);
}
- (void)previous:(id)sender {
  if (_onSearch) _onSearch(_field.stringValue, YES, NO);
}
- (void)closeClicked:(id)sender {
  if (_onClose) _onClose();
}

- (BOOL)mouseDownCanMoveWindow {
  return NO;
}

@end
