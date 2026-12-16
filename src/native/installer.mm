#import "installer.h"

#import <Security/Security.h>
#include <unistd.h>

#import "petrel.h"

using namespace petrel;

namespace {

constexpr unsigned long long kMaxArchive = 50 * 1024 * 1024;
constexpr unsigned long long kMaxSignature = 1024;
NSString *const kIdentifier = @"io.github.erdemm1020.petrel";

NSString *DebugSetting(NSString *name) {
#ifdef PETREL_DEBUG
  return NSProcessInfo.processInfo.environment[name];  // tests locaux
#else
  return nil;
#endif
}

NSString *PublicKeyPEM() {
  NSString *path = DebugSetting(@"PETREL_UPDATE_KEY");
  if (path.length) return [NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil];
  return Own(petrel_update_key());
}

// La clé publique P-256 d'un fichier PEM : 26 octets d'en-tête puis le point de la courbe.
SecKeyRef CopyPublicKey() CF_RETURNS_RETAINED {
  NSMutableString *encoded = [NSMutableString string];
  for (NSString *line in [PublicKeyPEM() componentsSeparatedByString:@"\n"]) {
    if (![line hasPrefix:@"-----"]) [encoded appendString:line];
  }
  NSData *der = [[NSData alloc] initWithBase64EncodedString:encoded
                                                    options:NSDataBase64DecodingIgnoreUnknownCharacters];
  if (der.length != 91) return nullptr;
  NSData *point = [der subdataWithRange:NSMakeRange(26, 65)];
  NSDictionary *attributes = @{
    (__bridge NSString *)kSecAttrKeyType : (__bridge NSString *)kSecAttrKeyTypeECSECPrimeRandom,
    (__bridge NSString *)kSecAttrKeyClass : (__bridge NSString *)kSecAttrKeyClassPublic,
    (__bridge NSString *)kSecAttrKeySizeInBits : @256,
  };
  return SecKeyCreateWithData((__bridge CFDataRef)point, (__bridge CFDictionaryRef)attributes, nullptr);
}

BOOL Signed(NSData *archive, NSData *signature) {
  SecKeyRef key = CopyPublicKey();
  if (!key) return NO;
  BOOL valid = SecKeyVerifySignature(key, kSecKeyAlgorithmECDSASignatureMessageX962SHA256,
                                     (__bridge CFDataRef)archive, (__bridge CFDataRef)signature, nullptr);
  CFRelease(key);
  return valid;
}

BOOL Run(NSString *tool, NSArray<NSString *> *arguments) {
  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:tool];
  task.arguments = arguments;
  task.standardOutput = NSFileHandle.fileHandleWithNullDevice;
  task.standardError = NSFileHandle.fileHandleWithNullDevice;
  if (![task launchAndReturnError:nil]) return NO;
  [task waitUntilExit];
  return task.terminationStatus == 0;
}

// Vérifie l'archive, la déballe dans `work` et met son application à la place de `bundle`.
NSString *Replace(NSURL *archive, NSData *signature, NSString *version, NSURL *bundle, NSURL *work) {
  NSData *data = [NSData dataWithContentsOfURL:archive options:NSDataReadingMappedIfSafe error:nil];
  if (!data || !Signed(data, signature)) return @"signature invalide";
  NSURL *folder = [work URLByAppendingPathComponent:@"contenu" isDirectory:YES];
  if (!Run(@"/usr/bin/ditto", @[ @"-x", @"-k", archive.path, folder.path ])) return @"archive illisible";
  NSURL *fresh = [folder URLByAppendingPathComponent:@"Petrel.app" isDirectory:YES];
  NSDictionary *info =
      [NSDictionary dictionaryWithContentsOfURL:[fresh URLByAppendingPathComponent:@"Contents/Info.plist"] error:nil];
  // La version signée doit être celle annoncée : une ancienne archive ne passe pas pour nouvelle.
  if (![info[@"CFBundleIdentifier"] isEqual:kIdentifier] || ![info[@"CFBundleShortVersionString"] isEqual:version] ||
      !petrel_update_newer(version.UTF8String)) {
    return @"ce n’est pas la version attendue";
  }
  if (!Run(@"/usr/bin/codesign", @[ @"--verify", @"--deep", @"--strict", fresh.path ])) return @"application abîmée";
  NSError *error = nil;
  if (![NSFileManager.defaultManager replaceItemAtURL:bundle
                                        withItemAtURL:fresh
                                       backupItemName:nil
                                              options:NSFileManagerItemReplacementUsingNewMetadataOnly
                                     resultingItemURL:nil
                                                error:&error]) {
    return @"impossible de remplacer l’application";
  }
  return nil;
}

// Télécharge dans `target` en refusant une réponse trop grosse ou en échec.
void Fetch(NSURLSession *session, NSString *address, NSURL *target, unsigned long long limit, void (^done)(BOOL)) {
  NSURL *url = [NSURL URLWithString:address];
  if (!url) return done(NO);
  NSMutableURLRequest *request = [NSMutableURLRequest requestWithURL:url];
  [request setValue:[@"Petrel/" stringByAppendingString:Own(petrel_version())] forHTTPHeaderField:@"User-Agent"];
  [[session downloadTaskWithRequest:request
                  completionHandler:^(NSURL *file, NSURLResponse *response, NSError *error) {
    NSInteger status = [response isKindOfClass:NSHTTPURLResponse.class] ? ((NSHTTPURLResponse *)response).statusCode : 0;
    NSNumber *size = nil;
    [file getResourceValue:&size forKey:NSURLFileSizeKey error:nil];
    done(!error && status == 200 && size.unsignedLongLongValue > 0 && size.unsignedLongLongValue <= limit &&
         [NSFileManager.defaultManager moveItemAtURL:file toURL:target error:nil]);
  }] resume];
}

}  // namespace

BOOL PCanInstallUpdate(void) {
  NSString *path = NSBundle.mainBundle.bundlePath;
  // Une application lancée depuis les Téléchargements est montée en lecture seule par macOS.
  if (![path.pathExtension isEqualToString:@"app"] || [path containsString:@"/AppTranslocation/"]) return NO;
  if (access(path.fileSystemRepresentation, W_OK) != 0 ||
      access(path.stringByDeletingLastPathComponent.fileSystemRepresentation, W_OK) != 0) {
    return NO;
  }
  SecKeyRef key = CopyPublicKey();
  if (!key) return NO;
  CFRelease(key);
  return YES;
}

void PInstallUpdate(NSString *version, void (^done)(NSString *error)) {
  void (^finish)(NSString *) = ^(NSString *error) {
    dispatch_async(dispatch_get_main_queue(), ^{ done(error); });
  };
  NSURL *bundle = NSBundle.mainBundle.bundleURL;
  NSString *address = Own(petrel_update_archive(version.UTF8String, DebugSetting(@"PETREL_UPDATE_BASE").UTF8String));
  // Un dossier de travail sur le même volume que l'application, pour un remplacement d'un bloc.
  NSURL *work = [NSFileManager.defaultManager URLForDirectory:NSItemReplacementDirectory
                                                     inDomain:NSUserDomainMask
                                            appropriateForURL:bundle
                                                       create:YES
                                                        error:nil];
  if (!address || !work || !PCanInstallUpdate()) return finish(@"installation impossible ici");
  NSURL *archive = [work URLByAppendingPathComponent:@"petrel.zip"];
  NSURL *signature = [work URLByAppendingPathComponent:@"petrel.sig"];
  NSURLSessionConfiguration *config = NSURLSessionConfiguration.ephemeralSessionConfiguration;
  config.timeoutIntervalForRequest = 30;
  config.timeoutIntervalForResource = 600;
  NSURLSession *session = [NSURLSession sessionWithConfiguration:config];
  void (^end)(NSString *) = ^(NSString *error) {
    [NSFileManager.defaultManager removeItemAtURL:work error:nil];
    [session finishTasksAndInvalidate];
    finish(error);
  };
  Fetch(session, [address stringByAppendingString:@".sig"], signature, kMaxSignature, ^(BOOL got) {
    if (!got) return end(@"signature introuvable");
    NSData *signatureData = [NSData dataWithContentsOfURL:signature];
    Fetch(session, address, archive, kMaxArchive, ^(BOOL whole) {
      if (!whole) return end(@"téléchargement interrompu");
      end(Replace(archive, signatureData, version, bundle, work));
    });
  });
}

void PRelaunchAfterExit(void) {
  NSTask *task = [[NSTask alloc] init];
  task.executableURL = [NSURL fileURLWithPath:@"/bin/sh"];
  // Le chemin est passé en argument : il n'est jamais interprété par le shell.
  task.arguments = @[
    @"-c", @"while kill -0 \"$0\" 2>/dev/null; do sleep 0.2; done; exec /usr/bin/open \"$1\"",
    [NSString stringWithFormat:@"%d", getpid()], NSBundle.mainBundle.bundlePath
  ];
  [task launchAndReturnError:nil];
}
