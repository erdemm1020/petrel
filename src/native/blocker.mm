#import "blocker.h"

using namespace petrel;

NSString *const kBlockerFull = @"full";
NSString *const kBlockerLight = @"light";
NSString *const kBlockerOff = @"off";

namespace {

constexpr NSTimeInterval kRefreshAfter = 4 * 24 * 3600;  // EasyList conseille quatre jours
constexpr NSUInteger kMaxListBytes = 20 * 1024 * 1024;
NSString *const kBuiltinName = @"builtin";

NSDictionary<NSString *, NSString *> *Sources() {
  return @{
    @"easylist" : @"https://easylist.to/easylist/easylist.txt",
    @"easyprivacy" : @"https://easylist.to/easylist/easyprivacy.txt",
    @"liste_fr" : @"https://easylist-downloads.adblockplus.org/liste_fr.txt",
  };
}

NSString *DataFolder(NSString *name) {
  NSString *folder = [Own(petrel_data_dir()) stringByAppendingPathComponent:name];
  [NSFileManager.defaultManager createDirectoryAtPath:folder withIntermediateDirectories:YES attributes:nil error:nil];
  return folder;
}

// Identifiant d'une liste compilée : il change quand la source ou Petrel change.
NSString *Identifier(NSString *name, NSString *stamp) {
  return [NSString stringWithFormat:@"%@-%@-%@", name, Own(petrel_version()), stamp];
}

}  // namespace

@implementation PBlocker {
  WKContentRuleListStore *_store;
  NSMutableDictionary<NSString *, WKContentRuleList *> *_compiled;  // nom → règles prêtes
  NSURLSession *_session;
  NSTimer *_timer;
  NSUInteger _generation;  // un changement de mode périme les compilations en cours
  NSUInteger _downloading;
  BOOL _downloadFailed;
}

- (instancetype)init {
  if ((self = [super init])) {
    _compiled = [NSMutableDictionary dictionary];
    NSString *saved = Setting(@"blocker.mode");
    _mode = [@[ kBlockerFull, kBlockerLight, kBlockerOff ] containsObject:saved ?: @""] ? [saved copy] : kBlockerFull;
  }
  return self;
}

- (void)start {
  _store = [WKContentRuleListStore storeWithURL:[NSURL fileURLWithPath:DataFolder(@"rules") isDirectory:YES]];
  [self load];
  __weak PBlocker *weakSelf = self;
  _timer = [NSTimer scheduledTimerWithTimeInterval:6 * 3600 repeats:YES block:^(NSTimer *timer) {
    [weakSelf refreshStaleLists];
  }];
}

- (void)setMode:(NSString *)mode {
  if (![@[ kBlockerFull, kBlockerLight, kBlockerOff ] containsObject:mode] || [mode isEqualToString:_mode]) return;
  _mode = [mode copy];
  SetSetting(@"blocker.mode", mode);
  _generation++;
  _downloadFailed = NO;
  [_compiled removeAllObjects];
  [self changed];
  [self load];
}

- (void)changed {
  if (_onChange) _onChange();
}

- (NSString *)status {
  if ([_mode isEqualToString:kBlockerOff]) return @"Désactivé.";
  if ([_mode isEqualToString:kBlockerLight]) return @"Liste intégrée, rien n’est téléchargé.";
  if (_downloading) return @"Téléchargement des listes…";
  NSUInteger ready = 0;
  for (NSString *name in Sources()) ready += _compiled[name] != nil;
  if (ready == Sources().count) return @"EasyList, EasyPrivacy et Liste FR actives.";
  return _downloadFailed ? @"Listes indisponibles : liste intégrée en attendant."
                         : @"Préparation des listes…";
}

- (void)applyTo:(WKUserContentController *)controller url:(NSURL *)url {
  [controller removeAllContentRuleLists];
  // Les pages internes (accueil, historique, erreurs) ne sont pas filtrées.
  NSString *scheme = url.scheme.lowercaseString;
  if (!([scheme isEqualToString:@"http"] || [scheme isEqualToString:@"https"])) return;
  NSString *address = url.absoluteString ?: @"";
  if (_compiled.count == 0 || petrel_blocker_site_allowed(address.UTF8String)) return;
  for (WKContentRuleList *list in _compiled.objectEnumerator) [controller addContentRuleList:list];
}

#pragma mark - Compilation

- (void)load {
  if ([_mode isEqualToString:kBlockerOff]) return;
  [self compile:kBuiltinName identifier:Identifier(kBuiltinName, @"0") source:^NSString *(BOOL fallback) {
    return Own(petrel_blocker_builtin());
  }];
  if (![_mode isEqualToString:kBlockerFull]) return;
  for (NSString *name in Sources()) [self loadList:name];
  [self refreshStaleLists];
}

- (NSString *)pathForList:(NSString *)name {
  return [DataFolder(@"lists") stringByAppendingPathComponent:[name stringByAppendingPathExtension:@"txt"]];
}

// Deux listes WebKit par source : le principal, et le masquage générique (voir `blocker.rs`).
- (void)loadList:(NSString *)name {
  NSString *path = [self pathForList:name];
  NSDate *date = [NSFileManager.defaultManager attributesOfItemAtPath:path error:nil].fileModificationDate;
  if (!date) return;
  NSString *stamp = [NSString stringWithFormat:@"%lld", (long long)date.timeIntervalSince1970];
  auto source = ^NSString *(int part) {
    NSString *text = [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
    return text ? Own(petrel_blocker_convert(text.UTF8String, part)) : nil;
  };
  [self compile:name identifier:Identifier(name, stamp) source:^NSString *(BOOL fallback) {
    return source(fallback ? 1 : 0);
  }];
  NSString *hide = [name stringByAppendingString:@"_hide"];
  [self compile:hide identifier:Identifier(hide, stamp) source:^NSString *(BOOL fallback) {
    return fallback ? nil : source(2);
  }];
}

// Reprend la version déjà compilée, sinon convertit (hors du fil principal) puis compile.
- (void)compile:(NSString *)name identifier:(NSString *)identifier source:(NSString *(^)(BOOL fallback))source {
  NSUInteger generation = _generation;
  __weak PBlocker *weakSelf = self;
  [_store lookUpContentRuleListForIdentifier:identifier completionHandler:^(WKContentRuleList *list, NSError *error) {
    PBlocker *self = weakSelf;
    if (!self || generation != self->_generation) return;
    if (list) {
      [self adopt:list name:name];
    } else {
      [self build:name identifier:identifier source:source fallback:NO generation:generation];
    }
  }];
}

- (void)build:(NSString *)name
    identifier:(NSString *)identifier
        source:(NSString *(^)(BOOL fallback))source
      fallback:(BOOL)fallback
    generation:(NSUInteger)generation {
  __weak PBlocker *weakSelf = self;
  dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
    NSString *json = source(fallback);
    dispatch_async(dispatch_get_main_queue(), ^{
      PBlocker *self = weakSelf;
      if (!self || generation != self->_generation || !json.length) return;
      [self->_store compileContentRuleListForIdentifier:identifier
                                 encodedContentRuleList:json
                                      completionHandler:^(WKContentRuleList *list, NSError *error) {
        if (generation != self->_generation) return;
        if (list) {
          [self adopt:list name:name];
          return;
        }
        NSString *reason = error.userInfo[NSHelpAnchorErrorKey] ?: error.localizedDescription;
        fprintf(stderr, "petrel : liste « %s » refusée par WebKit : %s\n", name.UTF8String, reason.UTF8String);
        // Un sélecteur de masquage inconnu de ce WebKit : on garde au moins le blocage réseau.
        if (!fallback) [self build:name identifier:identifier source:source fallback:YES generation:generation];
      }];
    });
  });
}

- (void)adopt:(WKContentRuleList *)list name:(NSString *)name {
  _compiled[name] = list;
  fprintf(stderr, "petrel : bloqueur, liste « %s » active\n", name.UTF8String);
  [self removeOutdated:name keeping:list.identifier];
  [self changed];
}

// Les anciennes versions compilées d'une liste prennent de la place pour rien.
- (void)removeOutdated:(NSString *)name keeping:(NSString *)current {
  [_store getAvailableContentRuleListIdentifiers:^(NSArray<NSString *> *identifiers) {
    for (NSString *identifier in identifiers) {
      if ([identifier hasPrefix:[name stringByAppendingString:@"-"]] && ![identifier isEqualToString:current]) {
        [self->_store removeContentRuleListForIdentifier:identifier completionHandler:^(NSError *error){}];
      }
    }
  }];
}

#pragma mark - Listes

- (void)refreshStaleLists {
  if (![_mode isEqualToString:kBlockerFull]) return;
#ifdef PETREL_DEBUG
  if (getenv("PETREL_NO_DOWNLOAD")) return;
#endif
  for (NSString *name in Sources()) {
    NSDictionary *info = [NSFileManager.defaultManager attributesOfItemAtPath:[self pathForList:name] error:nil];
    if (info && -info.fileModificationDate.timeIntervalSinceNow < kRefreshAfter) continue;
    [self download:name];
  }
}

- (void)download:(NSString *)name {
  if (!_session) {
    NSURLSessionConfiguration *configuration = NSURLSessionConfiguration.ephemeralSessionConfiguration;
    configuration.timeoutIntervalForRequest = 30;
    configuration.HTTPAdditionalHeaders =
        @{@"User-Agent" : [@"Petrel/" stringByAppendingString:Own(petrel_version())]};
    _session = [NSURLSession sessionWithConfiguration:configuration
                                             delegate:nil
                                        delegateQueue:NSOperationQueue.mainQueue];
  }
  NSString *path = [self pathForList:name];
  _downloading++;
  [[_session dataTaskWithURL:[NSURL URLWithString:Sources()[name]]
           completionHandler:^(NSData *data, NSURLResponse *response, NSError *error) {
    self->_downloading--;
    NSHTTPURLResponse *http = (NSHTTPURLResponse *)response;
    BOOL valid = !error && http.statusCode == 200 && data.length > 64 && data.length <= kMaxListBytes &&
                 strncmp((const char *)data.bytes, "[Adblock", 8) == 0;  // pas une page d'erreur
    if (valid && [data writeToFile:path atomically:YES]) {
      if ([self->_mode isEqualToString:kBlockerFull]) [self loadList:name];
    } else {
      self->_downloadFailed = YES;
    }
    [self changed];
  }] resume];
  [self changed];
}

@end
