#import "theme.h"

#import "petrel.h"

namespace {

NSString *CSS(NSColor *color) {
  NSColor *rgb = [color colorUsingColorSpace:NSColorSpace.sRGBColorSpace] ?: color;
  return [NSString stringWithFormat:@"#%02X%02X%02X", (int)lround(rgb.redComponent * 255),
                                    (int)lround(rgb.greenComponent * 255),
                                    (int)lround(rgb.blueComponent * 255)];
}

}  // namespace

@interface PTheme ()
@property(nonatomic, copy) NSString *identifier;
@property(nonatomic, copy) NSString *name;
@property(nonatomic) BOOL dark;
@property(nonatomic) NSColor *bgTop, *bgBottom, *surface, *active, *text, *dim, *accent, *line;
@end

@implementation PTheme

- (instancetype)initWithId:(NSString *)identifier
                      name:(NSString *)name
                      dark:(BOOL)dark
                       top:(uint32_t)top
                    bottom:(uint32_t)bottom
                   surface:(uint32_t)surface
                    active:(uint32_t)active
                      text:(uint32_t)text
                       dim:(uint32_t)dim
                    accent:(uint32_t)accent {
  if ((self = [super init])) {
    _identifier = identifier;
    _name = name;
    _dark = dark;
    _bgTop = PHex(top);
    _bgBottom = PHex(bottom);
    _surface = PHex(surface);
    _active = PHex(active);
    _text = PHex(text);
    _dim = PHex(dim);
    _accent = PHex(accent);
    _line = dark ? PHex(0xFFFFFF, 0.09) : PHex(0x000000, 0.09);
  }
  return self;
}

+ (NSArray<PTheme *> *)all {
  static NSArray<PTheme *> *themes;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    themes = @[
      [[PTheme alloc] initWithId:@"aube" name:@"Aube" dark:NO top:0xF8F4ED bottom:0xEEE6D9
                         surface:0xE5DCCB active:0xFFFFFF text:0x2B2620 dim:0x8A8175 accent:0xE8663D],
      [[PTheme alloc] initWithId:@"lagune" name:@"Lagune" dark:NO top:0xEBF5F8 bottom:0xD9EAF0
                         surface:0xC7DFE9 active:0xFFFFFF text:0x143140 dim:0x5C8497 accent:0x0E9FB0],
      [[PTheme alloc] initWithId:@"sakura" name:@"Sakura" dark:NO top:0xFFF2F5 bottom:0xFBE2E9
                         surface:0xF4D0DA active:0xFFFFFF text:0x3A2230 dim:0xA27A8C accent:0xE5467B],
      [[PTheme alloc] initWithId:@"dune" name:@"Dune" dark:NO top:0xF4EAD8 bottom:0xE8D7B9
                         surface:0xDAC7A3 active:0xFCF6EA text:0x3B2E1E dim:0x8C7A5E accent:0xC2562B],
      [[PTheme alloc] initWithId:@"minuit" name:@"Minuit" dark:YES top:0x0D1323 bottom:0x131C34
                         surface:0x1C2643 active:0x2A3860 text:0xE8ECFA dim:0x8190B8 accent:0x5B8CFF],
      [[PTheme alloc] initWithId:@"foret" name:@"Forêt" dark:YES top:0x0E1A15 bottom:0x132820
                         surface:0x1B3329 active:0x265040 text:0xE3F2EA dim:0x7FA896 accent:0x4ADE9A],
      [[PTheme alloc] initWithId:@"aurore" name:@"Aurore" dark:YES top:0x1B1036 bottom:0x0E2B3B
                         surface:0x2B2150 active:0x3B3070 text:0xF0EBFF dim:0x9C94C8 accent:0x7CF3D4],
      [[PTheme alloc] initWithId:@"encre" name:@"Encre" dark:YES top:0x000000 bottom:0x0C0C0C
                         surface:0x171717 active:0x262626 text:0xF2F2F2 dim:0x7C7C7C accent:0xEDEDED],
    ];
  });
  return themes;
}

+ (PTheme *)themeWithIdentifier:(NSString *)identifier {
  for (PTheme *theme in self.all) {
    if ([theme.identifier isEqualToString:identifier]) return theme;
  }
  return self.all.firstObject;
}

- (NSAppearance *)appearance {
  return [NSAppearance appearanceNamed:_dark ? NSAppearanceNameDarkAqua : NSAppearanceNameAqua];
}

- (NSColor *)onAccent {
  NSColor *rgb = [_accent colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
  CGFloat luma = 0.299 * rgb.redComponent + 0.587 * rgb.greenComponent + 0.114 * rgb.blueComponent;
  return luma > 0.6 ? PHex(0x101010) : PHex(0xFFFFFF);
}

- (NSString *)startPageHTML {
  return [self startPageHTMLPrivate:NO];
}

- (NSString *)startPageHTMLPrivate:(BOOL)priv {
  NSString *background = [NSString stringWithFormat:@"linear-gradient(%@,%@)", CSS(_bgTop), CSS(_bgBottom)];
  NSString *field = CSS(_surface);
  using petrel::Own;
  NSString *page = Own(petrel_start_page(background.UTF8String, CSS(_text).UTF8String,
                                         CSS(_dim).UTF8String, CSS(_accent).UTF8String,
                                         field.UTF8String, _dark ? 1 : 0, priv ? 1 : 0, petrel::Scales().radius));
  return page ?: @"";
}

- (NSString *)inspectorHTML {
  using petrel::Own;
  return Own(petrel_inspector_page(CSS(_bgTop).UTF8String, CSS(_text).UTF8String, CSS(_dim).UTF8String,
                                   CSS(_accent).UTF8String, CSS(_surface).UTF8String, _dark ? 1 : 0)) ?: @"";
}

- (NSString *)historyHTMLQuery:(NSString *)query {
  NSString *background = [NSString stringWithFormat:@"linear-gradient(%@,%@)", CSS(_bgTop), CSS(_bgBottom)];
  using petrel::Own;
  NSString *page = Own(petrel_history_page(background.UTF8String, CSS(_text).UTF8String, CSS(_dim).UTF8String,
                                           CSS(_accent).UTF8String, CSS(_surface).UTF8String, _dark ? 1 : 0,
                                           petrel::Scales().radius, (query ?: @"").UTF8String,
                                           (long long)NSTimeZone.localTimeZone.secondsFromGMT));
  return page ?: @"";
}

@end
