#import "inspector_data.h"

#import <Security/Security.h>

#import "memory.h"
#import "petrel.h"

using namespace petrel;

namespace {

NSString *Text(id value) { return [value isKindOfClass:NSString.class] ? value : nil; }

// Un cookie de « .exemple.com » vaut pour tous ses sous-domaines.
bool Belongs(NSHTTPCookie *cookie, NSString *host) {
  NSString *domain = cookie.domain;
  if ([domain hasPrefix:@"."]) domain = [domain substringFromIndex:1];
  return [host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]];
}

NSDictionary *Describe(NSHTTPCookie *cookie) {
  return @{
    @"name" : cookie.name, @"value" : cookie.value, @"domain" : cookie.domain, @"path" : cookie.path,
    @"expires" : @(cookie.expiresDate.timeIntervalSince1970), @"secure" : @(cookie.secure),
    @"httpOnly" : @(cookie.HTTPOnly), @"sameSite" : cookie.sameSitePolicy ?: @"",
  };
}

NSHTTPCookie *Build(NSDictionary *spec, NSString *host) {
  NSString *name = Text(spec[@"name"]);
  if (!name.length || !host.length) return nil;
  NSMutableDictionary *properties = [NSMutableDictionary dictionary];
  properties[NSHTTPCookieName] = name;
  properties[NSHTTPCookieValue] = Text(spec[@"value"]) ?: @"";
  properties[NSHTTPCookieDomain] = Text(spec[@"domain"]) ?: host;
  properties[NSHTTPCookiePath] = Text(spec[@"path"]) ?: @"/";
  NSNumber *expires = spec[@"expires"];
  if ([expires isKindOfClass:NSNumber.class] && expires.doubleValue > 0) {
    properties[NSHTTPCookieExpires] = [NSDate dateWithTimeIntervalSince1970:expires.doubleValue];
  }
  if ([spec[@"secure"] isEqual:@YES]) properties[NSHTTPCookieSecure] = @"TRUE";
  if ([spec[@"httpOnly"] isEqual:@YES]) properties[@"HttpOnly"] = @"TRUE";
  if (Text(spec[@"sameSite"]).length) properties[NSHTTPCookieSameSitePolicy] = spec[@"sameSite"];
  return [NSHTTPCookie cookieWithProperties:properties];
}

// Le nom du fichier écrit dans Téléchargements, ou nil.
NSString *Save(NSString *name, NSData *data) {
  NSString *clean = [[name.lastPathComponent componentsSeparatedByString:@":"] componentsJoinedByString:@"-"];
  if (!clean.length || [clean hasPrefix:@"."]) clean = [@"petrel" stringByAppendingString:clean ?: @""];
  if (clean.length > 100) clean = [clean substringFromIndex:clean.length - 100];
  NSURL *file = FreeDownloadURL(clean);
  return data && [data writeToURL:file options:NSDataWritingAtomic error:nil] ? file.lastPathComponent : nil;
}

NSData *PNG(NSImage *image) {
  CGImageRef pixels = [image CGImageForProposedRect:NULL context:nil hints:nil];
  if (!pixels) return nil;
  return [[[NSBitmapImageRep alloc] initWithCGImage:pixels] representationUsingType:NSBitmapImageFileTypePNG
                                                                        properties:@{}];
}

// Le nom et la fin de validité de chaque certificat de la chaîne.
NSArray<NSString *> *Certificates(SecTrustRef trust) {
  NSMutableArray<NSString *> *lines = [NSMutableArray array];
  if (!trust) return lines;
  NSArray *chain = CFBridgingRelease(SecTrustCopyCertificateChain(trust));
  NSDateFormatter *format = [[NSDateFormatter alloc] init];
  format.dateStyle = NSDateFormatterLongStyle;
  for (id item in chain) {
    SecCertificateRef certificate = (__bridge SecCertificateRef)item;
    NSString *name = CFBridgingRelease(SecCertificateCopySubjectSummary(certificate));
    NSArray *keys = @[ (__bridge NSString *)kSecOIDX509V1ValidityNotAfter ];
    NSDictionary *values =
        CFBridgingRelease(SecCertificateCopyValues(certificate, (__bridge CFArrayRef)keys, NULL));
    NSNumber *until = values[keys[0]][(__bridge NSString *)kSecPropertyKeyValue];
    NSString *date = until ? [format stringFromDate:[NSDate dateWithTimeIntervalSinceReferenceDate:until.doubleValue]] : nil;
    [lines addObject:date ? [NSString stringWithFormat:@"%@ (valable jusqu’au %@)", name, date] : name ?: @"?"];
  }
  return lines;
}

void Shoot(WKWebView *web, NSString *kind, id rect, void (^reply)(id)) {
  NSString *stamp = [NSString stringWithFormat:@"%@ %.0f", web.URL.host ?: @"page", NSDate.date.timeIntervalSince1970];
  if ([kind isEqualToString:@"page"]) {
    [web createPDFWithConfiguration:nil
                  completionHandler:^(NSData *data, NSError *error) {
      reply(Save([stamp stringByAppendingString:@".pdf"], data));
    }];
    return;
  }
  WKSnapshotConfiguration *configuration = [[WKSnapshotConfiguration alloc] init];
  if ([kind isEqualToString:@"element"] && [rect isKindOfClass:NSDictionary.class]) {
    CGFloat scale = web.pageZoom * web.magnification;
    NSRect wanted = NSMakeRect([rect[@"x"] doubleValue] * scale, [rect[@"y"] doubleValue] * scale,
                               [rect[@"width"] doubleValue] * scale, [rect[@"height"] doubleValue] * scale);
    wanted = NSIntersectionRect(wanted, web.bounds);
    if (NSIsEmptyRect(wanted)) {
      reply(nil);
      return;
    }
    configuration.rect = wanted;
  }
  [web takeSnapshotWithConfiguration:configuration
                   completionHandler:^(NSImage *image, NSError *error) {
    reply(Save([stamp stringByAppendingString:@".png"], image ? PNG(image) : nil));
  }];
}

// Un fichier source que la page n'a pas le droit de lire (autre site) : session à part, sans cookies.
void FetchText(NSURL *url, void (^reply)(id)) {
  if (![@[ @"http", @"https" ] containsObject:url.scheme.lowercaseString ?: @""]) {
    reply(nil);
    return;
  }
  NSURLSession *session =
      [NSURLSession sessionWithConfiguration:NSURLSessionConfiguration.ephemeralSessionConfiguration];
  [[session dataTaskWithURL:url
          completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    NSData *part = data.length > 2000000 ? [data subdataWithRange:NSMakeRange(0, 2000000)] : data;
    NSString *text = part ? [[NSString alloc] initWithData:part encoding:NSUTF8StringEncoding] : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ reply(text); });
  }] resume];
  [session finishTasksAndInvalidate];
}

}  // namespace

namespace petrel {

void RunInspectorData(WKWebView *web, NSString *command, NSDictionary *body, void (^reply)(id value)) {
  if (!web) {
    reply(nil);
    return;
  }
  NSString *host = web.URL.host;
  WKWebsiteDataStore *store = web.configuration.websiteDataStore;
  WKHTTPCookieStore *jar = store.httpCookieStore;

  if ([command isEqualToString:@"cookies"]) {
    [jar getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
      NSMutableArray *list = [NSMutableArray array];
      for (NSHTTPCookie *cookie in cookies) {
        if (host && Belongs(cookie, host)) [list addObject:Describe(cookie)];
      }
      [list sortUsingDescriptors:@[ [NSSortDescriptor sortDescriptorWithKey:@"name" ascending:YES] ]];
      reply(list);
    }];
  } else if ([command isEqualToString:@"cookieSet"] && [body[@"cookie"] isKindOfClass:NSDictionary.class]) {
    NSHTTPCookie *cookie = Build(body[@"cookie"], host);
    if (cookie) {
      [jar setCookie:cookie completionHandler:^{ reply(@YES); }];
    } else {
      reply(nil);
    }
  } else if ([command isEqualToString:@"cookieDelete"] && [body[@"cookie"] isKindOfClass:NSDictionary.class]) {
    NSDictionary *spec = body[@"cookie"];
    [jar getAllCookies:^(NSArray<NSHTTPCookie *> *cookies) {
      for (NSHTTPCookie *cookie in cookies) {
        if (![cookie.name isEqual:spec[@"name"]] || ![cookie.domain isEqual:spec[@"domain"]] ||
            ![cookie.path isEqual:spec[@"path"]]) {
          continue;
        }
        [jar deleteCookie:cookie completionHandler:^{ reply(@YES); }];
        return;
      }
      reply(nil);
    }];
  } else if ([command isEqualToString:@"clearSite"]) {
    NSSet *types = WKWebsiteDataStore.allWebsiteDataTypes;
    [store fetchDataRecordsOfTypes:types completionHandler:^(NSArray<WKWebsiteDataRecord *> *records) {
      NSMutableArray *mine = [NSMutableArray array];
      for (WKWebsiteDataRecord *record in records) {  // le nom est le domaine principal
        NSString *domain = record.displayName;
        if (host && ([host isEqualToString:domain] || [host hasSuffix:[@"." stringByAppendingString:domain]])) {
          [mine addObject:record];
        }
      }
      [store removeDataOfTypes:types forDataRecords:mine completionHandler:^{ reply(@YES); }];
    }];
  } else if ([command isEqualToString:@"shot"]) {
    Shoot(web, Text(body[@"kind"]), body[@"rect"], reply);
  } else if ([command isEqualToString:@"pickColor"]) {
    if (Headless()) {
      reply(nil);
      return;
    }
    [[[NSColorSampler alloc] init] showSamplerWithSelectionHandler:^(NSColor *picked) {
      NSColor *color = [picked colorUsingColorSpace:NSColorSpace.sRGBColorSpace];
      reply(color ? [NSString stringWithFormat:@"#%02x%02x%02x", (int)lround(color.redComponent * 255),
                                               (int)lround(color.greenComponent * 255),
                                               (int)lround(color.blueComponent * 255)]
                  : nil);
    }];
  } else if ([command isEqualToString:@"save"] && Text(body[@"name"]) && Text(body[@"text"])) {
    reply(Save(body[@"name"], [body[@"text"] dataUsingEncoding:NSUTF8StringEncoding]));
  } else if ([command isEqualToString:@"fetch"] && Text(body[@"url"])) {
    FetchText([NSURL URLWithString:body[@"url"]], reply);
  } else if ([command isEqualToString:@"page"]) {
    reply(@{@"memory" : MemoryLabel(MemoryOfTab(web)), @"certificate" : Certificates(web.serverTrust)});
  } else {
    reply(nil);
  }
}

}  // namespace petrel
