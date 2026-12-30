//
//  PenumbraTools.h
//  PenumbraTools tools — backend for the extra panel.
//
//  Everything here works inside the app (no shell): the kernel primitive the
//  app already has is used only for filesystem reach, and each feature says
//  honestly when it cannot run instead of guessing.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

/// Trilingual UI string (active pack first): english, arabic, chinese.
FOUNDATION_EXPORT NSString *PenumbraText(NSString *en, NSString *ar, NSString *zh);

@interface PenumbraTools : NSObject

#pragma mark - Filesystem reach

/// YES once the sandbox extension has been widened to "/" (needs an active
/// kernel primitive). Cheap to call repeatedly.
+ (BOOL)ensureFileAccess;
+ (BOOL)fileAccessReady;
+ (NSString *)documentsPath;
+ (NSString *)workPath;                 // Documents/PenumbraTools

#pragma mark - Crash-loop guard (item 3)

/// Records this launch. Call once, early.
+ (void)crashGuardRegisterLaunch;
/// YES when three or more launches happened inside the last 120 seconds.
+ (BOOL)crashGuardLoopDetected;
+ (NSInteger)crashGuardLaunchesLastTwoMinutes;
+ (NSArray<NSNumber *> *)crashGuardLaunchTimes;
+ (void)crashGuardReset;
/// Set by the guard when it blocks auto-activation; cleared by the user.
+ (BOOL)crashGuardBlocked;
+ (void)setCrashGuardBlocked:(BOOL)blocked;

#pragma mark - App registration repair (item 2)

/// Rebuilds the LaunchServices database and the icon cache, then reports how
/// many installed bundles are still unknown to LaunchServices.
+ (nullable NSDictionary *)repairAppRegistrationsWithProgress:(nullable void (^)(NSString *line))progress
                                                        error:(NSString *_Nullable *_Nullable)errorOut;

#pragma mark - Profiles (item 4)

/// Every bundled profile plus its match state for this device:
/// @{ @"name", @"machine", @"build", @"current" (device match), @"path", @"source", @"kernelSHA" }
+ (NSArray<NSDictionary *> *)profileReport;
+ (BOOL)importProfileAtPath:(NSString *)path error:(NSString *_Nullable *_Nullable)errorOut;
+ (nullable NSString *)exportProfilesToDirectory:(NSString *)dir error:(NSString *_Nullable *_Nullable)errorOut;

#pragma mark - Safety (item 5)

+ (NSInteger)terminusAttemptCount;
+ (BOOL)resetTerminusAttempts:(NSString *_Nullable *_Nullable)errorOut;
+ (BOOL)singleRunLock;
+ (void)setSingleRunLock:(BOOL)on;
/// Respects the crash guard and the single-run lock (90 s).
+ (BOOL)activationAllowed:(NSString *_Nullable *_Nullable)reasonOut;
+ (void)noteActivation;

#pragma mark - Debian packages (item 8)

+ (NSDictionary *)inspectDebAtPath:(NSString *)path error:(NSString *_Nullable *_Nullable)errorOut;
+ (nullable NSDictionary *)installDebAtPath:(NSString *)path
                                runScripts:(BOOL)runScripts
                                  progress:(nullable void (^)(NSString *line))progress
                                     error:(NSString *_Nullable *_Nullable)errorOut;
+ (NSArray<NSDictionary *> *)installedDebs;
+ (BOOL)removeDebWithIdentifier:(NSString *)identifier error:(NSString *_Nullable *_Nullable)errorOut;
+ (NSString *)debRootPath;
+ (void)setDebRootPath:(NSString *)path;

#pragma mark - Repack / inject (items 1, 6, 9)

+ (NSArray<NSDictionary *> *)decryptableApps;
+ (nullable NSString *)repackIPAAtPath:(NSString *)ipaPath
                                inject:(NSArray<NSString *> *)dylibPaths
                              bundleID:(nullable NSString *)bundleID
                              progress:(nullable void (^)(NSString *line))progress
                                 error:(NSString *_Nullable *_Nullable)errorOut;

#pragma mark - Containers (item 11)

+ (NSArray<NSDictionary *> *)appDataContainers;
+ (BOOL)backupContainerAtPath:(NSString *)containerPath
                           to:(NSString *)zipPath
                     progress:(nullable void (^)(NSString *line))progress
                        error:(NSString *_Nullable *_Nullable)errorOut;
+ (BOOL)restoreContainerFromZip:(NSString *)zipPath
                     toPath:(NSString *)containerPath
                      error:(NSString *_Nullable *_Nullable)errorOut;

#pragma mark - Entitlements (item 7)

/// Writes a ready-to-import entitlements plist for the signing tool.
+ (nullable NSString *)writeEntitlementsPlistToDirectory:(NSString *)dir
                                                   error:(NSString *_Nullable *_Nullable)errorOut;

@end

NS_ASSUME_NONNULL_END
