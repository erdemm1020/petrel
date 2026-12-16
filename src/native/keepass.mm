// Petrel : les mots de passe de KeePassXC.
//
// Rien n'est injecté dans les pages tant qu'on n'a rien demandé. Les scripts s'exécutent dans un
// monde isolé, sur le document principal, et ne remplissent que l'origine pour laquelle
// KeePassXC a répondu.
#import "keepass.h"

#import "browser.h"

using namespace petrel;

// Ce que la page dit d'elle-même ; `page` est son adresse sans requête ni ancre.
static NSString *const kContext = @R"JS(
  return /^https?:$/.test(location.protocol)
    ? {origin: location.origin, url: location.href, page: location.origin + location.pathname,
       host: location.hostname, plain: location.protocol === "http:"}
    : null;
)JS";

// Les champs visibles et modifiables : on ne remplit ni ne lit un champ caché.
static NSString *const kInputs = @R"JS(
  if (location.origin !== origin) return "moved";
  const usable = e => {
    const box = e.getBoundingClientRect();
    return !e.disabled && !e.readOnly && box.width > 0 && box.height > 0 &&
      getComputedStyle(e).visibility !== "hidden";
  };
  const inputs = [...document.querySelectorAll("input")].filter(usable);
  const texty = e => ["text", "email", "tel"].includes(e.type);
  const passwords = inputs.filter(e => e.type === "password");
  const before = field => {
    const scope = field.form ? inputs.filter(e => e.form === field.form) : inputs;
    return scope.slice(0, scope.indexOf(field)).reverse().filter(texty);
  };
)JS";

static NSString *const kFill = @R"JS(
  const active = document.activeElement;
  const target = passwords.find(p => active && p.form && p.form === active.form) || passwords[0];
  // Sans champ de mot de passe : connexion en deux écrans, on ne remplit que l'identifiant.
  const user = target ? before(target)[0] : inputs.filter(texty).find(e =>
    e.type === "email" || /user|login|mail|identifiant/i.test(`${e.name} ${e.id} ${e.autocomplete}`));
  const put = (field, value) => {
    field.focus();
    field.value = value;
    field.dispatchEvent(new Event("input", {bubbles: true}));
    field.dispatchEvent(new Event("change", {bubbles: true}));
  };
  if (user && login) put(user, login);
  if (target) put(target, password);
  return target ? "filled" : user ? "login" : "none";
)JS";

// Ce que l'utilisateur a saisi. Au changement de mot de passe, le dernier champ est le nouveau.
static NSString *const kRead = @R"JS(
  const target = passwords.filter(p => p.value).pop();
  if (!target) return null;
  const user = before(target).find(e => e.value);
  return {login: user ? user.value : "", password: target.value};
)JS";

@implementation PKeePass {
  __weak PBrowser *_browser;
  dispatch_queue_t _queue;  // une demande à la fois auprès de KeePassXC
  NSInteger _serial;
  BOOL _busy;
}

static NSURL *Application() {
  static NSURL *url =
      [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"org.keepassxc.keepassxc"];
  return url;
}

+ (BOOL)available {
  return Application() != nil || petrel_keepass_socket() != 0;
}

+ (NSImage *)icon {
  if (!Application()) return nil;
  NSImage *icon = [NSWorkspace.sharedWorkspace iconForFile:Application().path];
  icon.size = NSMakeSize(17, 17);
  return icon;
}

- (instancetype)initWithBrowser:(PBrowser *)browser {
  if ((self = [super init])) {
    _browser = browser;
    _queue = dispatch_queue_create("petrel.keepass", DISPATCH_QUEUE_SERIAL);
  }
  return self;
}

- (void)say:(NSString *)text symbol:(NSString *)symbol action:(void (^)(void))action {
#ifdef PETREL_DEBUG
  fprintf(stderr, "kpxc: %s\n", text.UTF8String);
#endif
  [_browser toast:text symbol:symbol top:NO action:action];
}

- (void)run:(NSString *)script
         in:(WKWebView *)web
  arguments:(NSDictionary *)arguments
       then:(void (^)(id value))then {
  [web callAsyncJavaScript:script
                 arguments:arguments
                   inFrame:nil
            inContentWorld:WKContentWorld.defaultClientWorld
         completionHandler:^(id value, NSError *error) {
           then(error ? nil : value);
         }];
}

// Lit l'origine et l'adresse de la page, puis continue.
- (void)page:(WKWebView *)web then:(void (^)(NSDictionary *page))then {
  if (!web || _busy) return;
  __weak PKeePass *weakSelf = self;
  [self run:kContext
         in:web
  arguments:@{}
       then:^(id value) {
         if ([value isKindOfClass:NSDictionary.class]) {
           then(value);
         } else {
           [weakSelf say:@"Pas de mot de passe sur cette page" symbol:@"key" action:nil];
         }
       }];
}

// Interroge KeePassXC hors du fil principal : il peut attendre une réponse de sa fenêtre.
- (void)ask:(char * (^)(void))request then:(void (^)(NSDictionary *reply))then {
  if (_busy) return;
  _busy = YES;
  NSInteger serial = ++_serial;
  dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(1.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
    if (self->_busy && self->_serial == serial) {
      [self say:@"KeePassXC attend ta réponse" symbol:@"hourglass" action:nil];
    }
  });
  dispatch_async(_queue, ^{
    NSString *json = Own(request());
    NSDictionary *reply = [NSJSONSerialization JSONObjectWithData:[json dataUsingEncoding:NSUTF8StringEncoding]
                                                          options:0
                                                            error:nil];
    dispatch_async(dispatch_get_main_queue(), ^{
      self->_busy = NO;
      NSString *error = reply ? reply[@"error"] : @"Réponse de KeePassXC illisible";
      if (error) {
        [self say:error symbol:@"exclamationmark.triangle" action:nil];
      } else {
        then(reply);
      }
    });
  });
}

#pragma mark - Remplir

- (void)fill:(WKWebView *)web {
  [self page:web then:^(NSDictionary *page) {
    NSString *host = page[@"host"];
    BOOL local = [@[ @"localhost", @"127.0.0.1", @"[::1]" ] containsObject:host];
    if ([page[@"plain"] boolValue] && !local) {
      NSAlert *alert = [[NSAlert alloc] init];
      alert.messageText = @"Cette page n’est pas chiffrée";
      alert.informativeText = [NSString
          stringWithFormat:@"Le mot de passe envoyé à %@ pourrait être lu en chemin (http).", host];
      [alert addButtonWithTitle:@"Remplir quand même"];
      [alert addButtonWithTitle:@"Annuler"];
      if (RunAlert(alert) != NSAlertFirstButtonReturn) return;
    }
    NSString *url = page[@"url"];
    [self ask:^{
      return petrel_keepass_logins(url.UTF8String);
    }
         then:^(NSDictionary *reply) {
           [self offer:reply[@"entries"] web:web page:page];
         }];
  }];
}

- (void)offer:(NSArray<NSDictionary *> *)entries web:(WKWebView *)web page:(NSDictionary *)page {
  NSString *origin = page[@"origin"];
  if (entries.count == 0) {
    __weak PKeePass *weakSelf = self;
    __weak WKWebView *weakWeb = web;
    [self say:[NSString stringWithFormat:@"Aucun identifiant pour %@ · cliquer pour enregistrer la saisie",
                                         page[@"host"]]
         symbol:@"key"
         action:^{
           [weakSelf save:weakWeb];
         }];
  } else if (entries.count == 1) {
    [self put:entries.firstObject into:web origin:origin];
  } else {
    NSMenu *menu = [[NSMenu alloc] initWithTitle:@""];
    for (NSDictionary *entry in entries) {
      NSString *title = [NSString stringWithFormat:@"%@ — %@", entry[@"login"], entry[@"name"]];
      NSMenuItem *item = [menu addItemWithTitle:title action:@selector(picked:) keyEquivalent:@""];
      item.target = self;
      item.representedObject = @{@"entry" : entry, @"web" : web, @"origin" : origin};
    }
#ifdef PETREL_DEBUG
    if (Headless()) {  // tests : PETREL_ANSWER désigne l'identifiant à choisir
      NSString *answer = NSProcessInfo.processInfo.environment[@"PETREL_ANSWER"];
      for (NSMenuItem *item in menu.itemArray) {
        fprintf(stderr, "kpxc: choix %s\n", item.title.UTF8String);
        if ([item.representedObject[@"entry"][@"login"] isEqual:answer]) [self picked:item];
      }
      return;
    }
#endif
    CGFloat top = web.isFlipped ? 8 : NSHeight(web.bounds) - 8;
    [menu popUpMenuPositioningItem:nil atLocation:NSMakePoint(NSWidth(web.bounds) - 300, top) inView:web];
  }
}

- (void)picked:(NSMenuItem *)item {
  NSDictionary *choice = item.representedObject;
  [self put:choice[@"entry"] into:choice[@"web"] origin:choice[@"origin"]];
}

- (void)put:(NSDictionary *)entry into:(WKWebView *)web origin:(NSString *)origin {
  __weak PKeePass *weakSelf = self;
  [self run:[kInputs stringByAppendingString:kFill]
         in:web
  arguments:@{@"origin" : origin, @"login" : entry[@"login"], @"password" : entry[@"password"]}
       then:^(id value) {
         NSDictionary<NSString *, NSString *> *problems = @{
           @"moved" : @"La page a changé : rien n’est rempli",
           @"none" : @"Aucun champ de connexion visible ici",
           @"login" : @"Identifiant rempli · reclique KeePassXC à l’écran du mot de passe",
         };
         NSString *problem = [value isKindOfClass:NSString.class] ? problems[value] : nil;
         if (problem) [weakSelf say:problem symbol:@"key" action:nil];
#ifdef PETREL_DEBUG
         fprintf(stderr, "kpxc: remplissage %s\n", [NSString stringWithFormat:@"%@", value].UTF8String);
#endif
       }];
}

#pragma mark - Enregistrer

- (void)save:(WKWebView *)web {
  [self page:web then:^(NSDictionary *page) {
    [self run:[kInputs stringByAppendingString:kRead]
           in:web
    arguments:@{@"origin" : page[@"origin"]}
         then:^(id value) {
           if (![value isKindOfClass:NSDictionary.class]) {
             [self say:@"Saisis d’abord identifiant et mot de passe dans la page" symbol:@"key" action:nil];
             return;
           }
           [self keep:value page:page];
         }];
  }];
}

- (void)keep:(NSDictionary *)typed page:(NSDictionary *)page {
  NSString *login = typed[@"login"], *password = typed[@"password"], *url = page[@"page"];
  NSAlert *alert = [[NSAlert alloc] init];
  alert.messageText = @"Enregistrer dans KeePassXC ?";
  alert.informativeText = login.length ? [NSString stringWithFormat:@"%@ sur %@", login, page[@"host"]]
                                       : [NSString stringWithFormat:@"Mot de passe pour %@", page[@"host"]];
  [alert addButtonWithTitle:@"Enregistrer"];
  [alert addButtonWithTitle:@"Annuler"];
  if (RunAlert(alert) != NSAlertFirstButtonReturn) return;
  [self ask:^{
    return petrel_keepass_save(url.UTF8String, login.UTF8String, password.UTF8String);
  }
       then:^(NSDictionary *reply) {
         BOOL updated = [reply[@"saved"] isEqual:@"updated"];
         [self say:updated ? @"Mis à jour dans KeePassXC" : @"Ajouté dans KeePassXC"
             symbol:@"checkmark.circle"
             action:nil];
       }];
}

@end
