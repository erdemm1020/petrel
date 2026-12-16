#import "update.h"

#import "petrel.h"

using namespace petrel;

void PFetchLatestRelease(void (^done)(NSString *json)) {
  NSString *address = Own(petrel_update_url());
#ifdef PETREL_DEBUG
  NSString *override = NSProcessInfo.processInfo.environment[@"PETREL_UPDATE_URL"];  // tests locaux
  if (override.length) address = override;
#endif
  NSURL *url = [NSURL URLWithString:address];
  if (!url) {
    dispatch_async(dispatch_get_main_queue(), ^{ done(nil); });
    return;
  }
  NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  config.timeoutIntervalForRequest = 10;
  config.timeoutIntervalForResource = 15;
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
  [request setValue:@"application/vnd.github+json" forHTTPHeaderField:@"Accept"];
  // Un nom d'application et une version : rien sur la personne ni sa machine.
  [request setValue:[@"Petrel/" stringByAppendingString:Own(petrel_version())] forHTTPHeaderField:@"User-Agent"];
  NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
  [[session dataTaskWithRequest:request
              completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    NSString *json = (!error && status == 200 && data.length > 0 && data.length <= 512 * 1024)
                         ? [[NSString alloc] initWithData:data encoding:NSUTF8StringEncoding]
                         : nil;
    dispatch_async(dispatch_get_main_queue(), ^{ done(json); });
    [session finishTasksAndInvalidate];
  }] resume];
}

NSArray<NSString *> *PKnownUpdate(void) {
  NSArray<NSString *> *known = [(Setting(@"update.available") ?: @"") componentsSeparatedByString:@"\t"];
  return known.count == 2 && known[1].length && petrel_update_newer(known[0].UTF8String) ? known : nil;
}
