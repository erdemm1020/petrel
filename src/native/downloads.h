// Petrel : téléchargements. Le modèle suit les transferts en cours (progression, annulation) et
// reprend la liste des anciens ; le panneau les montre.
#pragma once

#import "theme.h"
#import "widgets.h"

typedef NS_ENUM(NSInteger, PDownloadState) {
  PDownloadActive,
  PDownloadDone,
  PDownloadFailed,
  PDownloadCancelled,
};

@interface PDownloadItem : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSURL *file;
@property(nonatomic, copy) NSString *origin;  // adresse d'origine, vide si inconnue
@property(nonatomic) PDownloadState state;
@property(nonatomic) int64_t received, total;  // total < 0 : taille inconnue
@property(nonatomic) BOOL isPrivate;           // téléchargé depuis un onglet privé : rien sur disque
@property(nonatomic, readonly) double fraction;  // 0…1, -1 si inconnue
@property(nonatomic, readonly) BOOL fileExists;
@end

@interface PDownloadCenter : NSObject
@property(nonatomic, readonly) NSArray<PDownloadItem *> *items;  // le plus récent d'abord
@property(nonatomic, readonly) NSUInteger activeCount;
@property(nonatomic, copy) void (^onChange)(void);
- (void)loadSaved;
- (void)begin:(WKDownload *)download file:(NSURL *)file origin:(NSString *)origin isPrivate:(BOOL)priv;
- (PDownloadItem *)finish:(WKDownload *)download;
- (PDownloadItem *)fail:(WKDownload *)download;
- (void)cancel:(PDownloadItem *)item;
- (void)remove:(PDownloadItem *)item;
- (void)clearFinished;
@end

@interface PDownloadsPanel : PFlippedView
@property(nonatomic, readonly) BOOL showing;
@property(nonatomic, readonly) CGFloat preferredHeight;
@property(nonatomic, copy) void (^onClose)(void);
- (instancetype)initWithCenter:(PDownloadCenter *)center;
- (void)applyTheme:(PTheme *)theme;
- (void)presentInView:(NSView *)root;
- (void)dismiss;
- (void)reload;  // la liste ou une progression a changé
+ (CGFloat)width;
@end
