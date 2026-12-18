#import "windows.h"

#import "websettings.h"

#import "blocker.h"
#import "browser.h"
#import "downloads.h"
#import "memory.h"

using namespace petrel;

namespace petrel {

NSURL *FreeDownloadURL(NSString *name) {
  // Le dossier choisi dans les réglages, s'il existe encore ; sinon Téléchargements.
  NSString *chosen = Setting(@"downloads.folder");
  BOOL isFolder = NO;
  NSURL *folder = chosen && [NSFileManager.defaultManager fileExistsAtPath:chosen isDirectory:&isFolder] && isFolder
                      ? [NSURL fileURLWithPath:chosen isDirectory:YES]
                      : [NSFileManager.defaultManager URLsForDirectory:NSDownloadsDirectory
                                                             inDomains:NSUserDomainMask].firstObject;
  NSString *stem = name.stringByDeletingPathExtension, *ext = name.pathExtension;
  NSURL *file = [folder URLByAppendingPathComponent:name];
  for (int n = 2; [NSFileManager.defaultManager fileExistsAtPath:file.path]; n++) {
    NSString *numbered = ext.length ? [NSString stringWithFormat:@"%@ %d.%@", stem, n, ext]
                                    : [NSString stringWithFormat:@"%@ %d", stem, n];
    file = [folder URLByAppendingPathComponent:numbered];
  }
  return file;
}

}  // namespace petrel

@implementation PWindows {
  NSMutableArray<PBrowser *> *_all;
  WKWebViewConfiguration *_config;
  WKWebViewConfiguration *_privateConfig;
  NSTimer *_saveTimer;
  BOOL _quitting;
}

+ (PWindows *)shared {
  static PWindows *shared = [[PWindows alloc] init];
  return shared;
}

- (instancetype)init {
  if ((self = [super init])) {
    _all = [NSMutableArray array];
    _config = [self freshConfiguration];
    _blocker = [[PBlocker alloc] init];
    __weak PWindows *weakSelf = self;
    _blocker.onChange = ^{
      [weakSelf each:^(PBrowser *browser) { [browser blockerDidChange]; }];
    };
    _downloads = [[PDownloadCenter alloc] init];
    [_downloads loadSaved];
    _downloads.onChange = ^{
      [weakSelf each:^(PBrowser *browser) { [browser downloadsChanged]; }];
    };
  }
  return self;
}

- (NSArray<PBrowser *> *)all {
  return [_all copy];
}

- (void)each:(void (^)(PBrowser *browser))block {
  for (PBrowser *browser in self.all) block(browser);
}

#pragma mark - Réglages WebKit

- (WKWebViewConfiguration *)freshConfiguration {
  WKWebViewConfiguration *config = [[WKWebViewConfiguration alloc] init];
  config.applicationNameForUserAgent = SafariToken();
  config.preferences.elementFullscreenEnabled = YES;
  return config;
}

// Les onglets privés de toutes les fenêtres partagent un magasin en mémoire (cookies, caches, stockage).
- (WKWebViewConfiguration *)privateConfig {
  if (!_privateConfig) {
    _privateConfig = [self freshConfiguration];
    _privateConfig.websiteDataStore = WKWebsiteDataStore.nonPersistentDataStore;
  }
  return _privateConfig;
}

- (void)dropPrivateIfUnused {
  for (PBrowser *browser in _all) {
    if (browser.hasPrivateTab) return;
  }
  _privateConfig = nil;  // plus d'onglet privé : cookies et caches disparaissent
}

#pragma mark - Fenêtres

- (void)start {
  int launch = petrel_launch_begin();  // 1 ou 2 : le lancement précédent s'est mal terminé
  // Une ligne vide sépare les fenêtres. Une session d'avant les fenêtres n'en a aucune.
  NSMutableArray<NSString *> *saved = [NSMutableArray array];
  for (NSString *chunk in [(Setting(@"session") ?: @"") componentsSeparatedByString:@"\n\n"]) {
    if (chunk.length) [saved addObject:chunk];
  }
  if (!saved.count) [saved addObject:@""];
  NSArray<NSString *> *active = [(Setting(@"session.active") ?: @"") componentsSeparatedByString:@","];
  NSInteger front = [(Setting(@"session.window") ?: @"0") integerValue];
  petrel_history_prune();
  NSString *startup = Setting(@"startup");
  if (startup && ![startup isEqualToString:@"restore"]) {  // une seule fenêtre : les épinglés et un onglet neuf
    NSMutableArray<NSString *> *kept = [NSMutableArray array];
    for (NSString *chunk in saved) {
      for (NSString *line in [chunk componentsSeparatedByString:@"\n"]) {
        if ([line hasSuffix:@"\tpin"]) [kept addObject:line];
      }
    }
    NSString *home = [startup isEqualToString:@"home"] ? HomeURL().absoluteString : nil;
    [kept addObject:[(home ?: @"") stringByAppendingString:@"\t"]];
    saved = [NSMutableArray arrayWithObject:[kept componentsJoinedByString:@"\n"]];
    active = @[ @(kept.count - 1).stringValue ];
    front = 0;
  }
  for (NSUInteger i = 0; i < saved.count; i++) {
    PBrowser *browser = [[PBrowser alloc] init];
    PBrowser *previous = _all.lastObject;
    [_all addObject:browser];
    [browser openWithSession:[saved[i] componentsSeparatedByString:@"\n"]
                      active:i < active.count ? active[i].integerValue : 0
                      launch:launch
                       first:i == 0
                      beside:previous.window];
  }
  _current = _all[(NSUInteger)MAX(0, MIN(front, (NSInteger)_all.count - 1))];
  [_current presentWindow];
  [_blocker start];
}

- (void)openWindow {
  PBrowser *browser = [[PBrowser alloc] init];
  NSWindow *previous = _current.window;
  [_all addObject:browser];
  [browser openWithSession:@[] active:0 launch:0 first:NO beside:previous];
  _current = browser;
  [self scheduleSave];
}

- (void)windowClosed:(PBrowser *)browser {
  // En quittant, AppKit ferme les fenêtres une à une : la session est déjà écrite, avec toutes.
  if (_quitting || ![_all containsObject:browser]) return;
  if (_all.count == 1) {  // Petrel s'arrête : cette fenêtre reviendra au prochain lancement
    _lastWindowClosed = YES;
    [self saveSession];
    return;
  }
  [_all removeObject:browser];
  if (_current == browser) _current = _all.lastObject;
  [_current adoptClosed:browser.reopenableURLs];  // ⇧⌘T ramène ses onglets
  [browser tearDown];
  [self dropPrivateIfUnused];
  [self saveSession];
  // La fenêtre est en train de se fermer : son contrôleur ne disparaît qu'après.
  dispatch_async(dispatch_get_main_queue(), ^{ (void)browser; });
}

- (void)openURLs:(NSArray<NSURL *> *)urls {
  [_current openURLs:urls];
}

- (void)sleepOthers:(void (^)(NSUInteger count, uint64_t freed))done {
  dispatch_group_t group = dispatch_group_create();
  NSMutableDictionary<NSNumber *, NSNumber *> *bytes = [NSMutableDictionary dictionary];  // processus → mémoire
  NSMutableArray<NSNumber *> *released = [NSMutableArray array];
  for (PBrowser *browser in _all) {
    for (PTab *tab in browser.tabs) {
      if (tab == browser.selected || tab.dormant) continue;
      pid_t pid = ProcessOfWeb(tab.web);
      bytes[@(pid)] = @(FootprintOfProcess(pid));
      dispatch_group_enter(group);
      [browser discardIfQuiet:tab done:^(BOOL slept) {
        if (slept) [released addObject:@(pid)];
        dispatch_group_leave(group);
      }];
    }
  }
  dispatch_group_notify(group, dispatch_get_main_queue(), ^{
    // Un processus que d'autres onglets éveillés utilisent encore n'est pas libéré.
    NSMutableSet<NSNumber *> *gone = [NSMutableSet setWithArray:released];
    for (PBrowser *browser in self.all) {
      for (PTab *tab in browser.tabs) {
        if (!tab.dormant) [gone removeObject:@(ProcessOfWeb(tab.web))];
      }
    }
    uint64_t freed = 0;
    for (NSNumber *pid in gone) freed += bytes[pid].unsignedLongLongValue;
    done(released.count, freed);
  });
}

#pragma mark - Session

- (void)settingChanged:(NSString *)key {
  if ([key hasPrefix:@"history."]) petrel_history_prune();
  [self each:^(PBrowser *browser) { [browser settingChanged:key]; }];
}

- (NSApplicationTerminateReply)shouldQuit {
  NSUInteger tabs = 0;
  for (PBrowser *browser in _all) tabs += browser.tabs.count;
  if (SettingOn(@"quit.confirm") && tabs > 1 && !_relaunching && !_lastWindowClosed) {
    NSAlert *alert = [[NSAlert alloc] init];
    alert.messageText = [NSString stringWithFormat:@"Quitter Petrel avec %lu onglets ?", (unsigned long)tabs];
    [alert addButtonWithTitle:@"Quitter"];
    [alert addButtonWithTitle:@"Annuler"];
    if (RunAlert(alert) != NSAlertFirstButtonReturn) return NSTerminateCancel;
  }
  if (SettingOn(@"quit.history")) petrel_history_clear();
  if (!SettingOn(@"quit.data")) return NSTerminateNow;
  // WebKit efface en différé : on répond quand c'est fait, ou au bout de trois secondes.
  __block BOOL answered = NO;
  void (^answer)(void) = ^{
    if (answered) return;
    answered = YES;
    [NSApp replyToApplicationShouldTerminate:YES];
  };
  [WKWebsiteDataStore.defaultDataStore removeDataOfTypes:WKWebsiteDataStore.allWebsiteDataTypes
                                           modifiedSince:NSDate.distantPast
                                       completionHandler:answer];
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), answer);
  return NSTerminateLater;
}

- (void)quit {
  [self saveSession];
  _quitting = YES;
}

- (void)saveSession {
  [_saveTimer invalidate];
  _saveTimer = nil;
  if (_quitting) return;
  NSMutableArray<NSString *> *windows = [NSMutableArray array];
  NSMutableArray<NSString *> *active = [NSMutableArray array];
  NSUInteger front = 0;
  for (PBrowser *browser in _all) {
    NSUInteger index = 0;
    NSArray<NSString *> *lines = [browser sessionLines:&index];
    if (!lines.count) continue;  // rien que du privé : pas de trace
    if (browser == _current) front = windows.count;
    [windows addObject:[lines componentsJoinedByString:@"\n"]];
    [active addObject:[NSString stringWithFormat:@"%lu", (unsigned long)index]];
  }
  SetSetting(@"session", [windows componentsJoinedByString:@"\n\n"]);
  SetSetting(@"session.active", [active componentsJoinedByString:@","]);
  SetSetting(@"session.window", [NSString stringWithFormat:@"%lu", (unsigned long)front]);
}

- (void)scheduleSave {
  if (_saveTimer) return;
  __weak PWindows *weakSelf = self;
  _saveTimer = [NSTimer scheduledTimerWithTimeInterval:2.0 repeats:NO block:^(NSTimer *timer) {
    [weakSelf saveSession];
  }];
}

#pragma mark - Impression

- (void)userContentController:(WKUserContentController *)controller didReceiveScriptMessage:(WKScriptMessage *)message {
  if (![message.name isEqualToString:@"petrelPrint"]) return;
  [self each:^(PBrowser *browser) { [browser printRequestedBy:message.webView]; }];
}

#pragma mark - Téléchargements

// Ici plutôt que dans la fenêtre : un téléchargement survit à celle qui l'a lancé.
- (void)download:(WKDownload *)download
    decideDestinationUsingResponse:(NSURLResponse *)response
                 suggestedFilename:(NSString *)suggestedFilename
                 completionHandler:(void (^)(NSURL *))handler {
  NSString *name = suggestedFilename.lastPathComponent.length ? suggestedFilename.lastPathComponent : @"téléchargement";
  NSURL *destination = FreeDownloadURL(name);
  PBrowser *owner = nil;
  PTab *source = nil;
  for (PBrowser *browser in _all) {
    PTab *found = download.webView ? [browser tabForWebView:download.webView] : nil;
    if (!found) continue;
    owner = browser;
    source = found;
  }
  if (SettingOn(@"downloads.ask") && !Headless()) {
    NSSavePanel *panel = [NSSavePanel savePanel];
    panel.nameFieldStringValue = destination.lastPathComponent;
    panel.directoryURL = destination.URLByDeletingLastPathComponent;
    if ([panel runModal] != NSModalResponseOK || !panel.URL) {
      handler(nil);  // annulé
      return;
    }
    destination = panel.URL;
    // WebKit n'écrase rien : le fichier que l'on vient d'accepter de remplacer part à la corbeille.
    [NSFileManager.defaultManager trashItemAtURL:destination resultingItemURL:nil error:nil];
  }
  NSString *origin = response.URL.absoluteString ?: @"";
  [_downloads begin:download file:destination origin:origin isPrivate:source.isPrivate];
  if (!SettingOff(@"downloads.panel")) [(owner ?: _current) showDownloads];  // annonce le début et suit la progression
  handler(destination);
}

- (void)downloadDidFinish:(WKDownload *)download {
  PDownloadItem *item = [_downloads finish:download];
  if (!item) return;
  if (SettingOn(@"downloads.reveal") && !Headless()) {
    [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ item.file ]];
  }
  if (!Headless())  // fait sauter la pile Téléchargements du Dock
    [NSDistributedNotificationCenter.defaultCenter postNotificationName:@"com.apple.DownloadFileFinished"
                                                               object:item.file.path];
  if (_current.downloadsShowing) return;
  NSURL *file = item.file;
  [_current toast:[NSString stringWithFormat:@"Téléchargé : %@", file.lastPathComponent]
           symbol:@"arrow.down.circle"
              top:NO
           action:^{ [NSWorkspace.sharedWorkspace activateFileViewerSelectingURLs:@[ file ]]; }];
}

- (void)download:(WKDownload *)download didFailWithError:(NSError *)error resumeData:(NSData *)resumeData {
  PDownloadItem *item = [_downloads fail:download];
  if (item && item.state == PDownloadFailed && !_current.downloadsShowing) {
    [_current toast:@"Échec du téléchargement" symbol:@"exclamationmark.triangle" top:NO action:nil];
  }
}

@end

@implementation PMenuTarget
- (BOOL)respondsToSelector:(SEL)selector {
  return [super respondsToSelector:selector] || [PWindows.shared.current respondsToSelector:selector];
}

- (id)forwardingTargetForSelector:(SEL)selector {
  PBrowser *current = PWindows.shared.current;
  return [current respondsToSelector:selector] ? current : [super forwardingTargetForSelector:selector];
}
@end
