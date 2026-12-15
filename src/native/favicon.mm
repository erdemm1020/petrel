#import "favicon.h"

#import "petrel.h"

using namespace petrel;

namespace {

constexpr NSUInteger kMaxFiles = 400;
constexpr NSUInteger kPruneTo = 300;
constexpr NSUInteger kMaxBytes = 1 << 20;
constexpr NSInteger kPixels = 32;  // 16 pt en 2x

// Cherche l'icône déclarée par la page : la plus petite d'au moins 32 px, sinon la plus grande.
// Le SVG est ignoré (le repli /favicon.ico prend le relais).
NSString *const kFindIconScript =
    @"(function(){var best='',bs=-1;"
     "var ls=document.querySelectorAll('link[rel~=\"icon\" i],link[rel~=\"apple-touch-icon\" i],"
     "link[rel~=\"apple-touch-icon-precomposed\" i]');"
     "for(var i=0;i<ls.length;i++){var h=ls[i].href;if(!h)continue;"
     "if(/\\.svg([?#]|$)/i.test(h)||/svg/i.test(ls[i].type||''))continue;"
     "var m=/(\\d+)x\\d+/.exec(ls[i].getAttribute('sizes')||'');var n=m?parseInt(m[1],10):32;"
     "var s=n>=32?1000-n:n;if(s>bs){bs=s;best=h;}}return best;})()";

NSString *KeyForURL(NSURL *url) {
  NSString *scheme = url.scheme.lowercaseString;
  if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) return nil;
  NSString *host = url.host.lowercaseString;
  if ([host hasPrefix:@"www."]) host = [host substringFromIndex:4];
  return host.length ? host : nil;
}

// FNV-1a : nom de fichier stable.
NSString *FileNameForKey(NSString *key) {
  uint64_t hash = 14695981039346656037ull;
  for (const char *p = key.UTF8String; *p; ++p) hash = (hash ^ (uint8_t)*p) * 1099511628211ull;
  return [NSString stringWithFormat:@"%016llx.png", hash];
}

NSString *IconsDirectory() {
  static NSString *dir;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    NSString *base = Own(petrel_data_dir());
    dir = base.length ? [base stringByAppendingPathComponent:@"icons"] : nil;
  });
  return dir;
}

// Décode `data`, le réduit à 32×32 px. Rend l'image (16 pt) et son PNG ; nil si ce n'est pas une image.
NSImage *Normalize(NSData *data, NSData **png) {
  NSImage *source = [[NSImage alloc] initWithData:data];
  if (!source || source.size.width < 1 || source.size.height < 1) return nil;
  NSBitmapImageRep *rep = [[NSBitmapImageRep alloc] initWithBitmapDataPlanes:nil
                                                                  pixelsWide:kPixels
                                                                  pixelsHigh:kPixels
                                                               bitsPerSample:8
                                                             samplesPerPixel:4
                                                                    hasAlpha:YES
                                                                    isPlanar:NO
                                                              colorSpaceName:NSCalibratedRGBColorSpace
                                                                 bytesPerRow:0
                                                                bitsPerPixel:0];
  NSGraphicsContext *context = [NSGraphicsContext graphicsContextWithBitmapImageRep:rep];
  if (!context) return nil;
  [NSGraphicsContext saveGraphicsState];
  NSGraphicsContext.currentContext = context;
  context.imageInterpolation = NSImageInterpolationHigh;
  [source drawInRect:NSMakeRect(0, 0, kPixels, kPixels)
            fromRect:NSZeroRect
           operation:NSCompositingOperationSourceOver
            fraction:1.0];
  [NSGraphicsContext restoreGraphicsState];
  rep.size = NSMakeSize(16, 16);
  NSImage *image = [[NSImage alloc] initWithSize:NSMakeSize(16, 16)];
  [image addRepresentation:rep];
  if (png) *png = [rep representationUsingType:NSBitmapImageFileTypePNG properties:@{}];
  return image;
}

void PruneIcons(NSString *dir) {
  NSFileManager *files = NSFileManager.defaultManager;
  NSArray<NSURL *> *urls = [files contentsOfDirectoryAtURL:[NSURL fileURLWithPath:dir]
                                includingPropertiesForKeys:@[ NSURLContentModificationDateKey ]
                                                   options:NSDirectoryEnumerationSkipsHiddenFiles
                                                     error:nil];
  if (urls.count <= kMaxFiles) return;
  NSArray<NSURL *> *oldestFirst = [urls sortedArrayUsingComparator:^NSComparisonResult(NSURL *a, NSURL *b) {
    NSDate *da = nil, *db = nil;
    [a getResourceValue:&da forKey:NSURLContentModificationDateKey error:nil];
    [b getResourceValue:&db forKey:NSURLContentModificationDateKey error:nil];
    return [da ?: NSDate.distantPast compare:db ?: NSDate.distantPast];
  }];
  for (NSUInteger i = 0; i < oldestFirst.count - kPruneTo; i++) [files removeItemAtURL:oldestFirst[i] error:nil];
}

}  // namespace

@implementation PFavicons

+ (NSCache<NSString *, NSImage *> *)memory {
  static NSCache *cache;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    cache = [[NSCache alloc] init];
    cache.countLimit = 200;
  });
  return cache;
}

// Sites sans icône connue (disque vide ou téléchargement raté) : on ne réessaie pas à chaque page.
+ (NSMutableSet<NSString *> *)misses {
  static NSMutableSet *set;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ set = [NSMutableSet set]; });
  return set;
}

+ (NSMutableSet<NSString *> *)failed {
  static NSMutableSet *set;
  static dispatch_once_t once;
  dispatch_once(&once, ^{ set = [NSMutableSet set]; });
  return set;
}

+ (NSURLSession *)session {
  static NSURLSession *session;
  static dispatch_once_t once;
  dispatch_once(&once, ^{
    // Éphémère : aucun cookie ni cache de ces requêtes ne reste dans l'app.
    NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    config.timeoutIntervalForRequest = 6;
    config.timeoutIntervalForResource = 10;
    config.HTTPCookieAcceptPolicy = NSHTTPCookieAcceptPolicyNever;
    session = [NSURLSession sessionWithConfiguration:config];
  });
  return session;
}

+ (NSImage *)iconForURL:(NSURL *)url {
  NSString *key = KeyForURL(url);
  if (!key) return nil;
  NSImage *image = [[self memory] objectForKey:key];
  if (image) return image;
  if ([[self misses] containsObject:key]) return nil;

  NSString *dir = IconsDirectory();
  NSData *data = dir ? [NSData dataWithContentsOfFile:[dir stringByAppendingPathComponent:FileNameForKey(key)]] : nil;
  image = data ? Normalize(data, nil) : nil;
  if (image) {
    [[self memory] setObject:image forKey:key];
  } else {
    [[self misses] addObject:key];
  }
  return image;
}

+ (void)fetchForWebView:(WKWebView *)web done:(void (^)(void))done {
  NSURL *page = web.URL;
  NSString *key = KeyForURL(page);
  if (!key || [self iconForURL:page] || [[self failed] containsObject:key]) return;
  [[self failed] addObject:key];  // retiré si l'icône arrive ; évite les doublons en vol

  [web evaluateJavaScript:kFindIconScript completionHandler:^(id result, NSError *error) {
    NSURL *icon = nil;
    if ([result isKindOfClass:NSString.class] && [result length]) icon = [NSURL URLWithString:result];
    NSString *scheme = icon.scheme.lowercaseString;
    if (![scheme isEqualToString:@"http"] && ![scheme isEqualToString:@"https"]) {
      icon = [NSURL URLWithString:@"/favicon.ico" relativeToURL:page].absoluteURL;
    }
    [self download:icon key:key done:done];
  }];
}

+ (void)download:(NSURL *)url key:(NSString *)key done:(void (^)(void))done {
  if (!url) return;
  NSURLSessionDataTask *task = [[self session]
      dataTaskWithURL:url
    completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
      NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? [(NSHTTPURLResponse *)response statusCode] : 0;
      if (error || status != 200 || data.length == 0 || data.length > kMaxBytes) return;
      NSData *png = nil;
      NSImage *image = Normalize(data, &png);
      if (!image) return;
      dispatch_async(dispatch_get_main_queue(), ^{
        [[self memory] setObject:image forKey:key];
        [[self failed] removeObject:key];
        [[self misses] removeObject:key];
        NSString *dir = IconsDirectory();
        if (dir && png) {
          static BOOL pruned = NO;
          [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
          [png writeToFile:[dir stringByAppendingPathComponent:FileNameForKey(key)] atomically:YES];
          if (!pruned) {
            pruned = YES;
            PruneIcons(dir);
          }
        }
        if (done) done();
      });
    }];
  [task resume];
}

@end
