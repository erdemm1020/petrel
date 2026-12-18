// Petrel : en-tête commun de la coque native (Objective-C++).
//
// Objective-C pour Cocoa ; C++ pour l'enveloppe RAII des chaînes que Rust possède
// et les petits utilitaires d'animation.
#pragma once

#import <Cocoa/Cocoa.h>
#import <QuartzCore/QuartzCore.h>
#import <WebKit/WebKit.h>

extern "C" {
char *petrel_resolve(const char *input);
char *petrel_display(const char *url);
char *petrel_memory_label(uint64_t bytes);
char *petrel_search_name(void);
int petrel_is_search(const char *url);
char *petrel_clean_link(const char *url);
void petrel_history_prune(void);
char *petrel_setting_get(const char *key);
void petrel_setting_set(const char *key, const char *value);
char *petrel_start_page(const char *background, const char *text, const char *dim,
                        const char *accent, const char *field, int dark, int priv, double corner);
char *petrel_data_dir(void);
int petrel_bookmark_toggle(const char *url, const char *title);
int petrel_bookmark_contains(const char *url);
void petrel_bookmark_remove(const char *url);
char *petrel_bookmark_list(void);
int petrel_bookmark_move(const char *url, int index);
int petrel_bookmark_rename(const char *url, const char *title);
// Mots de passe KeePassXC (réponses en JSON ; les deux appels bloquent).
int petrel_keepass_socket(void);
char *petrel_keepass_logins(const char *url);
char *petrel_keepass_save(const char *url, const char *login, const char *password);
int petrel_zoom_default(void);
void petrel_zoom_set_default(int percent);
int petrel_zoom_next(int current, int direction);
int petrel_zoom_for(const char *url);
int petrel_zoom_remember(const char *url, int percent);
char *petrel_history_page(const char *background, const char *text, const char *dim, const char *accent,
                          const char *field, int dark, double corner, const char *query, long long tz_offset);
int petrel_history_remove(const char *url);
int petrel_history_remove_host(const char *host);
void petrel_download_add(const char *path, const char *url, unsigned long long size);
char *petrel_download_list(void);
void petrel_download_remove(const char *path);
void petrel_download_clear(void);
char *petrel_blocker_builtin(void);
char *petrel_blocker_convert(const char *list, int part);  // 0 principal, 1 réseau seul, 2 masquage générique
int petrel_blocker_site_allowed(const char *url);
int petrel_blocker_toggle_site(const char *url);
char *petrel_inspector_page(const char *background, const char *text, const char *dim, const char *accent,
                            const char *field, int dark);
char *petrel_inspector_agent(void);
char *petrel_inspector_console(void);
char *petrel_inspector_eval(void);
char *petrel_version(void);
char *petrel_update_url(void);
char *petrel_releases_url(void);
char *petrel_update_check(const char *json);
int petrel_update_newer(const char *version);
char *petrel_update_archive(const char *version, const char *base);
char *petrel_update_key(void);
int petrel_update_due(long long last, int auto_check);
int petrel_launch_begin(void);
void petrel_launch_end(void);
char *petrel_style_kinds(void);
char *petrel_style_choices(const char *kind);
double petrel_style_scale(const char *kind);
void petrel_history_visit(const char *url, const char *title);
char *petrel_history_query(const char *query, int limit);
void petrel_history_clear(void);
void petrel_history_flush(void);
void petrel_string_free(char *s);
}

namespace petrel {

// Chaîne allouée par Rust : toujours rendue à Rust, jamais à free().
class RustString {
 public:
  explicit RustString(char *raw) : raw_(raw) {}
  ~RustString() {
    if (raw_) petrel_string_free(raw_);
  }
  RustString(const RustString &) = delete;
  RustString &operator=(const RustString &) = delete;

  NSString *ns() const { return raw_ ? [NSString stringWithUTF8String:raw_] : nil; }

 private:
  char *raw_;
};

inline NSString *Own(char *raw) {
  RustString string(raw);
  return string.ns();
}

inline NSURL *Resolve(NSString *text) {
  NSString *string = Own(petrel_resolve(text.UTF8String));
  return string ? [NSURL URLWithString:string] : nil;
}

// Une place libre dans Téléchargements : « nom 2.ext » plutôt que d'écraser.
NSURL *FreeDownloadURL(NSString *name);
inline NSString *Display(NSString *url) { return Own(petrel_display(url.UTF8String)) ?: @""; }
// Mode fantôme (builds de débogage, PETREL_HEADLESS=1) : rien n'apparaît à l'écran, pas d'icône dans le
// Dock, pas de vol de focus, pas de son. Les tests tournent pendant que la machine sert à autre chose.
// L'adresse sans « nom:motdepasse@ » : ce qu'on peut montrer et copier sans livrer un secret.
inline NSString *PublicAddress(NSString *address) {
  NSURLComponents *parts = [NSURLComponents componentsWithString:address];
  if (!parts.user && !parts.password) return address;
  parts.user = nil;
  parts.password = nil;
  return parts.string ?: @"";
}

// WebKit n'ajoute pas « Version/x Safari/y » au User-Agent d'une app embarquée, et Google répond alors par
// sa page « HTML de base ». On annonce la version réelle de Safari.
inline NSString *SafariToken() {
  NSURL *safari = [NSWorkspace.sharedWorkspace URLForApplicationWithBundleIdentifier:@"com.apple.Safari"];
  NSString *version = [NSBundle bundleWithURL:safari].infoDictionary[@"CFBundleShortVersionString"];
  return [NSString stringWithFormat:@"Version/%@ Safari/605.1.15", version.length ? version : @"18.0"];
}

inline bool Headless() {
#ifdef PETREL_DEBUG
  static const bool on = getenv("PETREL_HEADLESS") != nullptr;
  return on;
#else
  return false;
#endif
}

// Toute boîte de dialogue passe par ici : en mode fantôme elle ne s'ouvre pas et la réponse est
// « Annuler » (ou « la première » avec PETREL_CONFIRM=1).
inline NSModalResponse RunAlert(NSAlert *alert) {
  if (!Headless()) return [alert runModal];
  fprintf(stderr, "alert: %s\n", alert.messageText.UTF8String);
  return getenv("PETREL_CONFIRM") ? NSAlertFirstButtonReturn : NSAlertSecondButtonReturn;
}

inline void Beep() {
  if (!Headless()) NSBeep();
}

// Un réglage vidé vaut « jamais choisi » : les valeurs d'origine reprennent.
inline NSString *Setting(NSString *key) {
  NSString *value = Own(petrel_setting_get(key.UTF8String));
  return value.length ? value : nil;
}
inline void SetSetting(NSString *key, NSString *value) {
  petrel_setting_set(key.UTF8String, value.UTF8String);
}

inline void HistoryVisit(NSString *url, NSString *title) {
  petrel_history_visit(url.UTF8String, title.UTF8String);
}

// Au plus `limit` pages qui correspondent à `query` (les plus utiles d'abord).
inline NSArray<NSArray<NSString *> *> *HistoryQuery(NSString *query, int limit) {
  NSString *raw = Own(petrel_history_query(query.UTF8String, limit));
  NSMutableArray *rows = [NSMutableArray array];
  for (NSString *line in [raw componentsSeparatedByString:@"\n"]) {
    NSArray<NSString *> *cols = [line componentsSeparatedByString:@"\t"];
    if (cols.count >= 1 && cols[0].length) {
      [rows addObject:@[cols[0], cols.count > 1 ? cols[1] : @""]];
    }
  }
  return rows;
}

// Coefficients d'apparence (arrondis, densité, texte, animations), fournis par le cœur Rust.
struct StyleScales {
  double radius = 1, space = 1, text = 1, motion = 1;
};
inline StyleScales &Scales() {
  static StyleScales scales;
  return scales;
}
inline void ReloadStyle() {
  StyleScales &s = Scales();
  s.radius = petrel_style_scale("corners");
  s.space = petrel_style_scale("density");
  s.text = petrel_style_scale("text");
  s.motion = petrel_style_scale("motion");
}
// Rayon d'angle (au demi-point près), taille de mise en page, taille de police.
inline CGFloat R(CGFloat base) { return round(base * Scales().radius * 2) / 2; }
inline CGFloat S(CGFloat base) { return round(base * Scales().space); }
inline CGFloat T(CGFloat size) { return round(size * Scales().text * 2) / 2; }

// Mouvement : durée nulle si l'utilisateur a demandé de réduire les animations.
inline CGFloat Dur(CGFloat seconds) {
  return NSWorkspace.sharedWorkspace.accessibilityDisplayShouldReduceMotion ? 0 : seconds * Scales().motion;
}

inline CAMediaTimingFunction *EaseOut() {
  return [CAMediaTimingFunction functionWithControlPoints:0.16 :1.0 :0.3 :1.0];
}

inline void Animate(CGFloat seconds, void (^changes)(void), void (^done)(void) = nullptr) {
  [NSAnimationContext
      runAnimationGroup:^(NSAnimationContext *context) {
        context.duration = Dur(seconds);
        context.allowsImplicitAnimation = YES;
        context.timingFunction = EaseOut();
        changes();
      }
      completionHandler:done];
}

// Pendant un glisser : la case dont le centre est le plus proche du pointeur.
inline NSUInteger NearestSlot(NSArray<NSValue *> *slots, NSPoint point) {
  NSUInteger best = 0;
  CGFloat bestDistance = CGFLOAT_MAX;
  for (NSUInteger i = 0; i < slots.count; i++) {
    NSRect r = slots[i].rectValue;
    CGFloat dx = NSMidX(r) - point.x, dy = NSMidY(r) - point.y;
    CGFloat distance = dx * dx + dy * dy;
    if (distance < bestDistance) {
      bestDistance = distance;
      best = i;
    }
  }
  return best;
}

// Distance de glisser avant que le clic devienne un déplacement.
constexpr CGFloat kDragThreshold = 5;

}  // namespace petrel
