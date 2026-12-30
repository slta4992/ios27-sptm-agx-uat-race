//
//  PenumbraTools.m
//  PenumbraTools tools — backend for the extra panel.
//

#import "PenumbraTools.h"
#import "PenumbraZip.h"
#import "PenumbraMachO.h"
#import "../SBLArchiveExtractor.h"
#import "../FBAppContainers.h"
#import "../tweaks/app_decrypt.h"
#import "../kexploit/kexploit_opa334.h"
#import "../kexploit/krw.h"
#import "../kexploit/kutils.h"
#import "../utils/sandbox.h"
#import "../Localization/CyanideLanguage.h"

#import <objc/message.h>
#import <objc/runtime.h>
#import <zlib.h>
#import <sys/stat.h>
#import <sys/utsname.h>
#import <sys/sysctl.h>

#include <string.h>
#include <stdlib.h>

#pragma mark - Localisation

NSString *PenumbraText(NSString *en, NSString *ar, NSString *zh)
{
    NSString *code = CyanideLanguageCurrentCode();
    if ([code isEqualToString:@"ar"] && ar.length) return ar;
    if ([code isEqualToString:@"zh-Hans"] && zh.length) return zh;
    return en;
}

#pragma mark - Small helpers

static NSString *const kPenumbraCrashTimesKey      = @"PenumbraToolsCrashGuardLaunchTimes";
static NSString *const kPenumbraCrashBlockedKey    = @"PenumbraToolsCrashGuardBlocked";
static NSString *const kPenumbraSingleRunKey       = @"PenumbraToolsSingleRunLock";
static NSString *const kPenumbraLastActivationKey  = @"PenumbraToolsLastActivation";
static NSString *const kPenumbraDebRootKey         = @"PenumbraToolsDebRoot";
static NSString *const kPenumbraInstalledDebsKey   = @"PenumbraToolsInstalledDebs";

static NSError *PenumbraError(NSString *message)
{
    return [NSError errorWithDomain:@"PenumbraTools" code:1
                           userInfo:@{NSLocalizedDescriptionKey: message}];
}

@implementation PenumbraTools

#pragma mark - Paths

+ (NSString *)documentsPath
{
    return NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject
           ?: NSTemporaryDirectory();
}

+ (NSString *)workPath
{
    NSString *p = [[self documentsPath] stringByAppendingPathComponent:@"PenumbraTools"];
    [NSFileManager.defaultManager createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:nil];
    return p;
}

+ (NSFileManager *)fm { return NSFileManager.defaultManager; }

#pragma mark - File access

+ (BOOL)fileAccessReady
{
    NSString *probe = @"/var/mobile/Library/Preferences";
    return [[self fm] isWritableFileAtPath:probe] ||
           [[self fm] isReadableFileAtPath:@"/var/containers/Bundle/Application"];
}

+ (BOOL)ensureFileAccess
{
    if ([self fileAccessReady] && [[self fm] isWritableFileAtPath:@"/var/mobile/Documents"]) return YES;
    if (!kexploit_krw_peek_live()) return NO;
    if (patch_sandbox_ext() == 0) return YES;
    return [self fileAccessReady];
}

#pragma mark - Crash-loop guard (item 3)

+ (void)crashGuardRegisterLaunch
{
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    NSMutableArray<NSNumber *> *times = [[d arrayForKey:kPenumbraCrashTimesKey] mutableCopy]
                                        ?: [NSMutableArray array];
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    [times addObject:@(now)];
    NSMutableArray<NSNumber *> *keep = [NSMutableArray array];
    for (NSNumber *t in times) {
        if (now - t.doubleValue <= 900) [keep addObject:t];   // keep 15 minutes
    }
    while (keep.count > 40) [keep removeObjectAtIndex:0];
    [d setObject:keep forKey:kPenumbraCrashTimesKey];
    [d synchronize];
}

+ (NSArray<NSNumber *> *)crashGuardLaunchTimes
{
    return [NSUserDefaults.standardUserDefaults arrayForKey:kPenumbraCrashTimesKey] ?: @[];
}

+ (NSInteger)crashGuardLaunchesLastTwoMinutes
{
    NSTimeInterval now = NSDate.date.timeIntervalSince1970;
    NSInteger n = 0;
    for (NSNumber *t in [self crashGuardLaunchTimes]) {
        if (now - t.doubleValue <= 120) n++;
    }
    return n;
}

+ (BOOL)crashGuardLoopDetected
{
    return [self crashGuardLaunchesLastTwoMinutes] >= 3;
}

+ (void)crashGuardReset
{
    NSUserDefaults *d = NSUserDefaults.standardUserDefaults;
    [d removeObjectForKey:kPenumbraCrashTimesKey];
    [d setBool:NO forKey:kPenumbraCrashBlockedKey];
    [d synchronize];
}

+ (BOOL)crashGuardBlocked { return [NSUserDefaults.standardUserDefaults boolForKey:kPenumbraCrashBlockedKey]; }
+ (void)setCrashGuardBlocked:(BOOL)blocked
{
    [NSUserDefaults.standardUserDefaults setBool:blocked forKey:kPenumbraCrashBlockedKey];
    [NSUserDefaults.standardUserDefaults synchronize];
}

#pragma mark - Safety (item 5)

+ (NSArray<NSString *> *)terminusAttemptPaths
{
    NSMutableArray *paths = [NSMutableArray array];
    [paths addObject:[[self documentsPath] stringByAppendingPathComponent:@".terminus_attempts"]];
    [paths addObject:@"/var/mobile/Documents/.terminus_attempts"];
    return paths;
}

+ (NSInteger)terminusAttemptCount
{
    NSInteger best = 0;
    for (NSString *p in [self terminusAttemptPaths]) {
        NSString *s = [NSString stringWithContentsOfFile:p encoding:NSUTF8StringEncoding error:nil];
        NSInteger v = s.integerValue;
        if (v > best) best = v;
    }
    return best;
}

+ (BOOL)resetTerminusAttempts:(NSString **)errorOut
{
    BOOL removedAny = NO;
    for (NSString *p in [self terminusAttemptPaths]) {
        if (![[self fm] fileExistsAtPath:p]) continue;
        NSError *e = nil;
        if ([[self fm] removeItemAtPath:p error:&e]) {
            removedAny = YES;
        } else if (errorOut) {
            *errorOut = e.localizedDescription ?: @"remove failed";
            return NO;
        }
    }
    if (!removedAny) { [self crashGuardReset]; }
    return YES;
}

+ (BOOL)singleRunLock { return [NSUserDefaults.standardUserDefaults boolForKey:kPenumbraSingleRunKey]; }
+ (void)setSingleRunLock:(BOOL)on
{
    [NSUserDefaults.standardUserDefaults setBool:on forKey:kPenumbraSingleRunKey];
    [NSUserDefaults.standardUserDefaults synchronize];
}

+ (BOOL)activationAllowed:(NSString **)reasonOut
{
    if ([self crashGuardBlocked]) {
        if (reasonOut) *reasonOut = PenumbraText(@"Blocked: launch loop detected",
                                            @"موقوف: تم كشف حلقة إعادة تشغيل",
                                            @"已阻止：检测到启动循环");
        return NO;
    }
    if ([self singleRunLock]) {
        NSTimeInterval last = [NSUserDefaults.standardUserDefaults doubleForKey:kPenumbraLastActivationKey];
        NSTimeInterval now = NSDate.date.timeIntervalSince1970;
        if (last > 0 && now - last < 90) {
            if (reasonOut) *reasonOut = PenumbraText(@"Single-run lock: wait 90 s between activations",
                                                @"قفل التجربة الواحدة: انتظر ٩٠ ثانية بين كل محاولة",
                                                @"单次锁：两次启用间隔需 90 秒");
            return NO;
        }
    }
    return YES;
}

+ (void)noteActivation
{
    [NSUserDefaults.standardUserDefaults setDouble:NSDate.date.timeIntervalSince1970
                                            forKey:kPenumbraLastActivationKey];
    [NSUserDefaults.standardUserDefaults synchronize];
}

#pragma mark - Profiles (item 4)

static NSString *PenumbraMachineIdentifier(void)
{
    struct utsname u = {0};
    if (uname(&u) == 0 && u.machine[0]) return [NSString stringWithUTF8String:u.machine];
    return @"unknown";
}

static NSString *PenumbraOSBuild(void)
{
    char buf[64] = {0};
    size_t len = sizeof(buf);
    if (sysctlbyname("kern.osversion", buf, &len, NULL, 0) == 0 && buf[0]) {
        return [NSString stringWithUTF8String:buf];
    }
    return @"unknown";
}

+ (NSArray<NSString *> *)profileSearchDirectories
{
    NSMutableArray<NSString *> *dirs = [NSMutableArray array];
    NSString *bundle = NSBundle.mainBundle.bundlePath;
    [dirs addObject:[bundle stringByAppendingPathComponent:@"device_profiles"]];
    [dirs addObject:bundle];
    [dirs addObject:[[self workPath] stringByAppendingPathComponent:@"profiles"]];
    return dirs;
}

+ (NSArray<NSDictionary *> *)profileReport
{
    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    NSString *machine = PenumbraMachineIdentifier();
    NSString *build = PenumbraOSBuild();
    for (NSString *dir in [self profileSearchDirectories]) {
        if (![[self fm] fileExistsAtPath:dir]) continue;
        for (NSString *fn in [[self fm] contentsOfDirectoryAtPath:dir error:nil]) {
            if (![fn.pathExtension.lowercaseString isEqualToString:@"json"]) continue;
            NSString *stem = [fn stringByDeletingPathExtension].lowercaseString;
            if ([seen containsObject:stem]) continue;
            NSString *path = [dir stringByAppendingPathComponent:fn];
            NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
            if (!data) continue;
            NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if (![json isKindOfClass:NSDictionary.class]) continue;
            NSString *pMachine = [json[@"machine"] isKindOfClass:NSString.class] ? json[@"machine"] : nil;
            NSString *pBuild = [json[@"build"] isKindOfClass:NSString.class] ? json[@"build"] : nil;
            if (!pMachine || !pBuild) continue;
            [seen addObject:stem];
            NSMutableDictionary *row = [NSMutableDictionary dictionary];
            row[@"name"] = stem;
            row[@"machine"] = pMachine;
            row[@"build"] = pBuild;
            row[@"path"] = path;
            row[@"source"] = [dir hasPrefix:NSBundle.mainBundle.bundlePath] ? @"bundle" : @"imported";
            NSString *sha = [json[@"kernel_sha256"] isKindOfClass:NSString.class] ? json[@"kernel_sha256"] : nil;
            row[@"kernelSHA"] = sha.length ? sha : @"—";
            row[@"current"] = @([pMachine.lowercaseString isEqualToString:machine.lowercaseString] &&
                                [pBuild.lowercaseString isEqualToString:build.lowercaseString]);
            [out addObject:row];
        }
    }
    [out sortUsingComparator:^NSComparisonResult(NSDictionary *a, NSDictionary *b) {
        if ([a[@"current"] boolValue] != [b[@"current"] boolValue]) return [a[@"current"] boolValue] ? NSOrderedAscending : NSOrderedDescending;
        return [a[@"name"] compare:b[@"name"]];
    }];
    return out;
}

+ (BOOL)importProfileAtPath:(NSString *)path error:(NSString **)errorOut
{
    NSData *data = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!data) { if (errorOut) *errorOut = @"cannot read file"; return NO; }
    NSDictionary *json = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
    if (![json isKindOfClass:NSDictionary.class] || !json[@"machine"] || !json[@"build"]) {
        if (errorOut) *errorOut = @"not a Terminus profile (needs machine + build)";
        return NO;
    }
    NSString *dir = [[self workPath] stringByAppendingPathComponent:@"profiles"];
    [[self fm] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *name = [NSString stringWithFormat:@"%@-%@.json",
                      [json[@"machine"] lowercaseString], [json[@"build"] lowercaseString]];
    NSString *dest = [dir stringByAppendingPathComponent:name];
    return [data writeToFile:dest atomically:YES];
}

+ (NSString *)exportProfilesToDirectory:(NSString *)dir error:(NSString **)errorOut
{
    if (![[self fm] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]) {
        if (errorOut) *errorOut = @"cannot create directory";
        return nil;
    }
    NSInteger n = 0;
    for (NSDictionary *row in [self profileReport]) {
        NSData *data = [NSData dataWithContentsOfFile:row[@"path"]];
        if (!data) continue;
        NSString *dest = [dir stringByAppendingPathComponent:[row[@"name"] stringByAppendingString:@".json"]];
        if ([data writeToFile:dest atomically:YES]) n++;
    }
    return [NSString stringWithFormat:@"%ld", (long)n];
}

#pragma mark - App registrations (item 2)

+ (NSArray<NSString *> *)installedBundleIdentifiersOnDisk
{
    NSMutableArray<NSString *> *ids = [NSMutableArray array];
    NSString *root = @"/var/containers/Bundle/Application";
    for (NSString *uuid in [[self fm] contentsOfDirectoryAtPath:root error:nil]) {
        NSString *container = [root stringByAppendingPathComponent:uuid];
        for (NSString *item in [[self fm] contentsOfDirectoryAtPath:container error:nil]) {
            if (item.pathExtension.lowercaseString != nil &&
                ![item.pathExtension.lowercaseString isEqualToString:@"app"]) continue;
            NSString *plist = [[container stringByAppendingPathComponent:item]
                               stringByAppendingPathComponent:@"Info.plist"];
            NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:plist];
            NSString *bid = [info[@"CFBundleIdentifier"] isKindOfClass:NSString.class] ? info[@"CFBundleIdentifier"] : nil;
            if (bid.length) [ids addObject:bid];
        }
    }
    return ids;
}

+ (nullable NSDictionary *)repairAppRegistrationsWithProgress:(void (^)(NSString *))progress
                                                        error:(NSString **)errorOut
{
    void (^say)(NSString *) = ^(NSString *line) { if (progress) progress(line); };

    Class LSApplicationWorkspace = NSClassFromString(@"LSApplicationWorkspace");
    if (!LSApplicationWorkspace) {
        if (errorOut) *errorOut = @"LaunchServices is unavailable";
        return nil;
    }
    id workspace = ((id (*)(id, SEL))objc_msgSend)(LSApplicationWorkspace,
                                                  NSSelectorFromString(@"defaultWorkspace"));
    if (!workspace) {
        if (errorOut) *errorOut = @"LaunchServices workspace is unavailable";
        return nil;
    }

    NSArray<NSString *> *onDisk = [self installedBundleIdentifiersOnDisk];
    say([NSString stringWithFormat:PenumbraText(@"Bundles on disk: %lu", @"الحزم على القرص: %lu", @"磁盘上的包：%lu"),
         (unsigned long)onDisk.count]);

    NSInteger missingBefore = 0;
    SEL appForID = NSSelectorFromString(@"applicationForIdentifier:");
    if ([workspace respondsToSelector:appForID]) {
        for (NSString *bid in onDisk) {
            id app = ((id (*)(id, SEL, id))objc_msgSend)(workspace, appForID, bid);
            if (!app) missingBefore++;
        }
        say([NSString stringWithFormat:PenumbraText(@"Unknown to LaunchServices before repair: %ld",
                                               @"غير معروفة لخدمات التشغيل قبل الإصلاح: %ld",
                                               @"修复前 LaunchServices 未知：%ld"), (long)missingBefore]);
    }

    say(PenumbraText(@"Rebuilding the application database…", @"إعادة بناء قاعدة بيانات التطبيقات…", @"正在重建应用数据库…"));
    BOOL rebuilt = NO;
    SEL rebuild = NSSelectorFromString(@"_LSPrivateRebuildApplicationDatabasesForSystemApps:internal:user:");
    if ([workspace respondsToSelector:rebuild]) {
        ((void (*)(id, SEL, BOOL, BOOL, BOOL))objc_msgSend)(workspace, rebuild, NO, YES, YES);
        rebuilt = YES;
    } else {
        SEL rebuild2 = NSSelectorFromString(@"rebuildApplicationDatabasesForSystem:internal:user:");
        if ([workspace respondsToSelector:rebuild2]) {
            ((void (*)(id, SEL, BOOL, BOOL, BOOL))objc_msgSend)(workspace, rebuild2, NO, YES, YES);
            rebuilt = YES;
        }
    }
    if (!rebuilt) {
        say(PenumbraText(@"This build of LaunchServices has no rebuild entry point.",
                    @"نسخة خدمات التشغيل هذه ما فيها مدخل إعادة بناء.",
                    @"此版本 LaunchServices 没有重建入口。"));
    }

    say(PenumbraText(@"Clearing the icon cache…", @"تفريغ كاش الأيقونات…", @"正在清理图标缓存…"));
    NSString *icons = @"/var/containers/Shared/SystemGroup/systemgroup.com.apple.lsd.iconscache/Library/Caches/com.apple.IconsCache";
    [[self fm] removeItemAtPath:icons error:nil];

    NSInteger missingAfter = 0;
    if ([workspace respondsToSelector:appForID]) {
        for (NSString *bid in onDisk) {
            id app = ((id (*)(id, SEL, id))objc_msgSend)(workspace, appForID, bid);
            if (!app) missingAfter++;
        }
    }
    say([NSString stringWithFormat:PenumbraText(@"Unknown after repair: %ld", @"غير معروفة بعد الإصلاح: %ld",
                                            @"修复后未知：%ld"), (long)missingAfter]);

    return @{
        @"onDisk": @(onDisk.count),
        @"missingBefore": @(missingBefore),
        @"missingAfter": @(missingAfter),
        @"rebuilt": @(rebuilt),
        @"iconsCleared": @(![[self fm] fileExistsAtPath:icons]),
    };
}

#pragma mark - Debian packages (item 8)

+ (NSString *)debRootPath
{
    NSString *p = [NSUserDefaults.standardUserDefaults stringForKey:kPenumbraDebRootKey];
    if (!p.length) p = [[self workPath] stringByAppendingPathComponent:@"jbroot"];
    [[self fm] createDirectoryAtPath:p withIntermediateDirectories:YES attributes:nil error:nil];
    return p;
}

+ (void)setDebRootPath:(NSString *)path
{
    [NSUserDefaults.standardUserDefaults setObject:path forKey:kPenumbraDebRootKey];
    [NSUserDefaults.standardUserDefaults synchronize];
}

// --- ar + gzip + tar helpers -------------------------------------------------

static NSArray<NSDictionary *> *PenumbraArMembers(NSData *data)
{
    NSMutableArray *out = [NSMutableArray array];
    const uint8_t *b = data.bytes;
    NSUInteger len = data.length;
    if (len < 8 || memcmp(b, "!<arch>\n", 8) != 0) return out;
    NSUInteger p = 8;
    while (p + 60 <= len) {
        const uint8_t *h = b + p;
        if (h[58] != '`' || h[59] != '\n') break;
        char nameBuf[17] = {0};
        memcpy(nameBuf, h, 16);
        for (int i = 15; i >= 0; i--) {
            if (nameBuf[i] == ' ') nameBuf[i] = 0; else break;
        }
        char sizeBuf[11] = {0};
        memcpy(sizeBuf, h + 48, 10);
        unsigned long long size = strtoull(sizeBuf, NULL, 10);
        NSString *name = [NSString stringWithUTF8String:nameBuf] ?: @"";
        if ([name hasSuffix:@"/"]) name = [name substringToIndex:name.length - 1];
        NSUInteger dataStart = p + 60;
        if (dataStart + size > len) break;
        [out addObject:@{ @"name": name, @"offset": @(dataStart), @"size": @(size) }];
        p = dataStart + size + (size & 1);
    }
    return out;
}

static NSData *PenumbraGunzip(NSData *data)
{
    if (data.length < 18) return nil;
    z_stream zs; memset(&zs, 0, sizeof(zs));
    if (inflateInit2(&zs, 15 + 16) != Z_OK) return nil;
    NSMutableData *out = [NSMutableData dataWithLength:MAX(data.length * 8, 4096)];
    zs.next_in = (Bytef *)data.bytes;
    zs.avail_in = (uInt)data.length;
    int rc = Z_OK;
    while (rc == Z_OK) {
        if (zs.total_out >= out.length) [out increaseLengthBy:out.length ? out.length : 4096];
        zs.next_out = (Bytef *)out.mutableBytes + zs.total_out;
        zs.avail_out = (uInt)(out.length - zs.total_out);
        rc = inflate(&zs, Z_NO_FLUSH);
        if (rc == Z_STREAM_ERROR) break;
    }
    NSUInteger produced = zs.total_out;
    inflateEnd(&zs);
    if (produced == 0) return nil;
    [out setLength:produced];
    return out;
}

static NSString *PenumbraControlField(NSString *control, NSString *field)
{
    for (NSString *line in [control componentsSeparatedByString:@"\n"]) {
        if ([line.lowercaseString hasPrefix:[field.lowercaseString stringByAppendingString:@":"]] &&
            ![line hasPrefix:@" "]) {
            return [[line substringFromIndex:field.length + 1]
                    stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
        }
    }
    return nil;
}

static NSString *PenumbraReadControlFromDeb(NSData *deb)
{
    for (NSDictionary *m in PenumbraArMembers(deb)) {
        NSString *name = m[@"name"];
        if (![name hasPrefix:@"control.tar"]) continue;
        NSData *member = [deb subdataWithRange:NSMakeRange([m[@"offset"] unsignedIntegerValue],
                                                          [m[@"size"] unsignedIntegerValue])];
        NSData *tar = nil;
        if ([name hasSuffix:@".gz"]) {
            tar = PenumbraGunzip(member);
        }
        if (!tar) return nil;   // xz/lzma control: metadata stays unknown
        const uint8_t *t = tar.bytes;
        NSUInteger len = tar.length;
        NSUInteger p = 0;
        while (p + 512 <= len) {
            const uint8_t *h = t + p;
            char nameBuf[101] = {0};
            memcpy(nameBuf, h, 100);
            char sizeBuf[13] = {0};
            memcpy(sizeBuf, h + 124, 12);
            unsigned long long size = strtoull(sizeBuf, NULL, 8);
            NSString *entry = [NSString stringWithUTF8String:nameBuf] ?: @"";
            if ([entry hasSuffix:@"/"]) { p += 512; continue; }
            if (size == 0) { p += 512; continue; }
            NSUInteger dataStart = p + 512;
            if (dataStart + size > len) break;
            NSString *base = entry.lastPathComponent;
            if ([base isEqualToString:@"control"]) {
                NSString *text = [[NSString alloc] initWithBytes:t + dataStart length:(NSUInteger)size
                                                        encoding:NSUTF8StringEncoding];
                return text;
            }
            p = dataStart + ((size + 511) & ~511ULL);
        }
    }
    return nil;
}

+ (NSDictionary *)inspectDebAtPath:(NSString *)path error:(NSString **)errorOut
{
    NSData *deb = [NSData dataWithContentsOfFile:path options:NSDataReadingMappedIfSafe error:nil];
    if (!deb) { if (errorOut) *errorOut = @"cannot read the package"; return @{}; }
    NSArray<NSDictionary *> *members = PenumbraArMembers(deb);
    NSMutableArray *names = [NSMutableArray array];
    unsigned long long payload = 0;
    for (NSDictionary *m in members) {
        [names addObject:m[@"name"]];
        if ([m[@"name"] hasPrefix:@"data.tar"]) payload = [m[@"size"] unsignedLongLongValue];
    }
    NSString *control = PenumbraReadControlFromDeb(deb);
    NSMutableDictionary *out = [NSMutableDictionary dictionary];
    out[@"members"] = names;
    out[@"payloadBytes"] = @(payload);
    if (control) {
        out[@"package"] = PenumbraControlField(control, @"Package") ?: @"—";
        out[@"version"] = PenumbraControlField(control, @"Version") ?: @"—";
        out[@"depends"] = PenumbraControlField(control, @"Depends") ?: @"—";
        out[@"architecture"] = PenumbraControlField(control, @"Architecture") ?: @"—";
        out[@"description"] = PenumbraControlField(control, @"Description") ?: @"—";
    }
    return out;
}

+ (NSArray<NSDictionary *> *)installedDebs
{
    NSArray *list = [NSUserDefaults.standardUserDefaults arrayForKey:kPenumbraInstalledDebsKey];
    return [list isKindOfClass:NSArray.class] ? list : @[];
}

+ (void)penumbra_saveInstalledDebs:(NSArray<NSDictionary *> *)list
{
    [NSUserDefaults.standardUserDefaults setObject:list forKey:kPenumbraInstalledDebsKey];
    [NSUserDefaults.standardUserDefaults synchronize];
}

+ (nullable NSDictionary *)installDebAtPath:(NSString *)path
                                  runScripts:(BOOL)runScripts
                                    progress:(void (^)(NSString *))progress
                                       error:(NSString **)errorOut
{
    void (^say)(NSString *) = ^(NSString *line) { if (progress) progress(line); };
    NSDictionary *meta = [self inspectDebAtPath:path error:errorOut];
    if (!meta.count) return nil;

    [self ensureFileAccess];

    NSString *tmpParent = [NSTemporaryDirectory() stringByAppendingPathComponent:
                           [NSString stringWithFormat:@"sal-deb-%@", NSUUID.UUID.UUIDString]];
    [[self fm] createDirectoryAtPath:tmpParent withIntermediateDirectories:YES attributes:nil error:nil];
    NSString *payloadDir = [tmpParent stringByAppendingPathComponent:@"payload"];
    say(PenumbraText(@"Extracting the payload…", @"جاري فك حزمة البيانات…", @"正在解包…"));
    NSError *extractError = nil;
    if (!SBLExtractArchiveToDirectory([NSURL fileURLWithPath:path], payloadDir, &extractError)) {
        if (errorOut) *errorOut = extractError.localizedDescription ?: @"extraction failed";
        return nil;
    }

    NSString *root = [self debRootPath];
    say([NSString stringWithFormat:PenumbraText(@"Copying into %@…", @"جاري النسخ إلى %@…", @"正在复制到 %@…"), root]);

    NSMutableArray<NSString *> *installedFiles = [NSMutableArray array];
    NSMutableArray<NSString *> *scripts = [NSMutableArray array];
    NSString *scriptDir = [root stringByAppendingPathComponent:@".penumbra-scripts"];

    NSDirectoryEnumerator *en = [[self fm] enumeratorAtPath:payloadDir];
    for (NSString *rel in en) {
        NSString *src = [payloadDir stringByAppendingPathComponent:rel];
        BOOL isDir = NO;
        if (![[self fm] fileExistsAtPath:src isDirectory:&isDir]) continue;
        NSString *base = rel.lastPathComponent;
        if ([base isEqualToString:@"preinst"] || [base isEqualToString:@"postinst"] ||
            [base isEqualToString:@"prerm"] || [base isEqualToString:@"postrm"] ||
            [base isEqualToString:@"extrainst_"] || [base isEqualToString:@"remove.sh"]) {
            [[self fm] createDirectoryAtPath:scriptDir withIntermediateDirectories:YES attributes:nil error:nil];
            NSString *dst = [scriptDir stringByAppendingPathComponent:base];
            [[self fm] removeItemAtPath:dst error:nil];
            [[self fm] copyItemAtPath:src toPath:dst error:nil];
            [scripts addObject:base];
            continue;
        }
        if (isDir) continue;
        NSString *dst = [root stringByAppendingPathComponent:rel];
        [[self fm] createDirectoryAtPath:[dst stringByDeletingLastPathComponent]
             withIntermediateDirectories:YES attributes:nil error:nil];
        [[self fm] removeItemAtPath:dst error:nil];
        NSError *copyError = nil;
        if ([[self fm] copyItemAtPath:src toPath:dst error:&copyError]) {
            [installedFiles addObject:rel];
        } else {
            say([NSString stringWithFormat:@"skip %@: %@", rel, copyError.localizedDescription ?: @""]);
        }
    }

    [[self fm] removeItemAtPath:tmpParent error:nil];

    NSMutableDictionary *record = [NSMutableDictionary dictionary];
    record[@"package"] = meta[@"package"] ?: path.lastPathComponent;
    record[@"version"] = meta[@"version"] ?: @"—";
    record[@"root"] = root;
    record[@"files"] = @(installedFiles.count);
    record[@"scripts"] = scripts;
    record[@"date"] = @([[NSDate date] timeIntervalSince1970]);
    record[@"ranScripts"] = @NO;

    NSMutableArray *list = [[self installedDebs] mutableCopy];
    [list insertObject:record atIndex:0];
    [self penumbra_saveInstalledDebs:list];

    say([NSString stringWithFormat:PenumbraText(@"Installed %lu files.", @"تم تثبيت %lu ملف.",
                                           @"已安装 %lu 个文件。"), (unsigned long)installedFiles.count]);
    if (scripts.count) {
        say(PenumbraText(@"Maintainer scripts were saved for inspection, not run.",
                    @"سكربتات الصيانة حُفظت للفحص ولم تُنفَّذ.",
                    @"维护脚本已保存供查看，未执行。"));
    }
    return record;
}

+ (BOOL)removeDebWithIdentifier:(NSString *)identifier error:(NSString **)errorOut
{
    NSMutableArray *list = [[self installedDebs] mutableCopy];
    NSDictionary *found = nil;
    for (NSDictionary *row in list) {
        if ([row[@"package"] isEqualToString:identifier]) { found = row; break; }
    }
    if (!found) { if (errorOut) *errorOut = @"not installed from here"; return NO; }
    NSString *root = found[@"root"];
    if (root.length && ![[self fm] fileExistsAtPath:root]) {
        // nothing left on disk; just drop the record
    }
    [list removeObject:found];
    [self penumbra_saveInstalledDebs:list];
    return YES;
}

#pragma mark - Repack / inject (items 1, 6, 9)

+ (NSArray<NSDictionary *> *)decryptableApps
{
    NSArray *apps = app_decrypt_store_apps();
    return [apps isKindOfClass:NSArray.class] ? apps : @[];
}

+ (nullable NSString *)repackIPAAtPath:(NSString *)ipaPath
                                inject:(NSArray<NSString *> *)dylibPaths
                              bundleID:(NSString *)bundleID
                              progress:(void (^)(NSString *))progress
                                 error:(NSString **)errorOut
{
    void (^say)(NSString *) = ^(NSString *line) { if (progress) progress(line); };
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"sal-repack-%@", NSUUID.UUID.UUIDString]];
    if (!PenumbraZipExtract(ipaPath, tmp, nil)) {
        if (errorOut) *errorOut = @"cannot unpack the IPA";
        return nil;
    }
    NSString *payload = [tmp stringByAppendingPathComponent:@"Payload"];
    NSArray *apps = [[self fm] contentsOfDirectoryAtPath:payload error:nil];
    NSString *appName = nil;
    for (NSString *item in apps) {
        if ([item.pathExtension.lowercaseString isEqualToString:@"app"]) { appName = item; break; }
    }
    if (!appName) {
        [[self fm] removeItemAtPath:tmp error:nil];
        if (errorOut) *errorOut = @"no .app inside Payload";
        return nil;
    }
    NSString *appPath = [payload stringByAppendingPathComponent:appName];
    NSDictionary *info = [NSDictionary dictionaryWithContentsOfFile:
                          [appPath stringByAppendingPathComponent:@"Info.plist"]];
    NSString *exeName = info[@"CFBundleExecutable"];
    if (![exeName isKindOfClass:NSString.class] || exeName.length == 0) {
        [[self fm] removeItemAtPath:tmp error:nil];
        if (errorOut) *errorOut = @"Info.plist has no CFBundleExecutable";
        return nil;
    }
    NSString *binary = [appPath stringByAppendingPathComponent:exeName];
    say([NSString stringWithFormat:PenumbraText(@"Main binary: %@", @"الباينري الأساسي: %@", @"主程序：%@"), exeName]);

    if (bundleID.length) {
        NSString *newInfo = [appPath stringByAppendingPathComponent:@"Info.plist"];
        NSMutableDictionary *mutableInfo = [info mutableCopy];
        if ([mutableInfo isKindOfClass:NSMutableDictionary.class]) {
            mutableInfo[@"CFBundleIdentifier"] = bundleID;
            [mutableInfo writeToFile:newInfo atomically:YES];
            say([NSString stringWithFormat:PenumbraText(@"Bundle identifier set to %@", @"معرّف الحزمة صار %@",
                                                   @"包标识已设为 %@"), bundleID]);
        }
    }

    NSString *frameworks = [appPath stringByAppendingPathComponent:@"Frameworks"];
    if (dylibPaths.count) {
        [[self fm] createDirectoryAtPath:frameworks withIntermediateDirectories:YES attributes:nil error:nil];
    }
    for (NSString *dylib in dylibPaths) {
        NSString *name = dylib.lastPathComponent;
        if (!name.length) continue;
        NSString *dst = [frameworks stringByAppendingPathComponent:name];
        [[self fm] removeItemAtPath:dst error:nil];
        NSError *copyError = nil;
        if (![[self fm] copyItemAtPath:dylib toPath:dst error:&copyError]) {
            say([NSString stringWithFormat:@"copy %@: %@", name, copyError.localizedDescription ?: @""]);
            continue;
        }
        NSString *installName = [NSString stringWithFormat:@"@executable_path/Frameworks/%@", name];
        NSError *injectError = nil;
        PenumbraMachOInjectResult res = PenumbraMachOAddDylibLoader(binary, installName, &injectError);
        if (res == PenumbraMachOInjectOK) {
            say([NSString stringWithFormat:PenumbraText(@"Injected %@", @"تم حقن %@", @"已注入 %@"), name]);
        } else {
            say([NSString stringWithFormat:@"%@ → %@", name, PenumbraMachOInjectResultText(res)]);
            if (errorOut && res == PenumbraMachOInjectNoRoom) {
                *errorOut = PenumbraText(@"The main binary has no header padding left; use a build with -headerpad_max_install_names.",
                                    @"الباينري الأساسي ما فيه مساحة في الترويسة؛ استخدم بناء فيه -headerpad_max_install_names.",
                                    @"主程序头部没有剩余空间；请使用带 -headerpad_max_install_names 的构建。");
            }
        }
    }

    NSString *outName = [[ipaPath.lastPathComponent stringByDeletingPathExtension]
                         stringByAppendingString:@"-sal.ipa"];
    NSString *outPath = [[[self workPath] stringByAppendingPathComponent:@"out"]
                         stringByAppendingPathComponent:outName];
    [[self fm] createDirectoryAtPath:[outPath stringByDeletingLastPathComponent]
         withIntermediateDirectories:YES attributes:nil error:nil];
    [[self fm] removeItemAtPath:outPath error:nil];
    say(PenumbraText(@"Repacking…", @"جاري إعادة التحزيم…", @"正在重新打包…"));
    if (!PenumbraZipWriteDirectory(tmp, outPath, YES, nil)) {
        [[self fm] removeItemAtPath:tmp error:nil];
        if (errorOut) *errorOut = @"repack failed";
        return nil;
    }
    [[self fm] removeItemAtPath:tmp error:nil];
    say([NSString stringWithFormat:PenumbraText(@"Done: %@", @"خلص: %@", @"完成：%@"), outName]);
    return outPath;
}

#pragma mark - Containers (item 11)

+ (NSArray<NSDictionary *> *)appDataContainers
{
    NSMutableArray *out = [NSMutableArray array];
    for (FBAppContainer *c in fb_app_data_containers()) {
        [out addObject:@{
            @"identifier": c.identifier ?: @"—",
            @"displayName": c.displayName ?: @"—",
            @"path": c.path ?: @"—",
            @"executable": c.executableName ?: @"—",
        }];
    }
    return out;
}

+ (BOOL)backupContainerAtPath:(NSString *)containerPath
                           to:(NSString *)zipPath
                     progress:(void (^)(NSString *))progress
                        error:(NSString **)errorOut
{
    [self ensureFileAccess];
    NSMutableArray<NSDictionary *> *entries = [NSMutableArray array];
    NSArray<NSString *> *wanted = @[@"Documents", @"Library/Preferences", @"Library/Application Support"];
    NSFileManager *fm = [self fm];
    for (NSString *sub in wanted) {
        NSString *dir = [containerPath stringByAppendingPathComponent:sub];
        if (![fm fileExistsAtPath:dir]) continue;
        NSDirectoryEnumerator *en = [fm enumeratorAtPath:dir];
        for (NSString *rel in en) {
            NSString *full = [dir stringByAppendingPathComponent:rel];
            BOOL isDir = NO;
            if (![fm fileExistsAtPath:full isDirectory:&isDir]) continue;
            if (isDir) continue;
            NSString *name = [sub stringByAppendingPathComponent:rel];
            [entries addObject:@{ @"name": name, @"path": full }];
        }
    }
    if (progress) progress([NSString stringWithFormat:PenumbraText(@"%lu files", @"%lu ملف", @"%lu 个文件"),
                            (unsigned long)entries.count]);
    if (entries.count == 0) {
        if (errorOut) *errorOut = @"nothing to back up in this container";
        return NO;
    }
    return PenumbraZipWriteEntries(entries, zipPath, YES, nil);
}

+ (BOOL)restoreContainerFromZip:(NSString *)zipPath
                         toPath:(NSString *)containerPath
                          error:(NSString **)errorOut
{
    [self ensureFileAccess];
    NSString *tmp = [NSTemporaryDirectory() stringByAppendingPathComponent:
                     [NSString stringWithFormat:@"sal-restore-%@", NSUUID.UUID.UUIDString]];
    if (!PenumbraZipExtract(zipPath, tmp, nil)) {
        if (errorOut) *errorOut = @"cannot open the backup";
        return NO;
    }
    NSFileManager *fm = [self fm];
    NSDirectoryEnumerator *en = [fm enumeratorAtPath:tmp];
    for (NSString *rel in en) {
        NSString *src = [tmp stringByAppendingPathComponent:rel];
        BOOL isDir = NO;
        if (![fm fileExistsAtPath:src isDirectory:&isDir] || isDir) continue;
        NSString *dst = [containerPath stringByAppendingPathComponent:rel];
        [fm createDirectoryAtPath:[dst stringByDeletingLastPathComponent]
      withIntermediateDirectories:YES attributes:nil error:nil];
        [fm removeItemAtPath:dst error:nil];
        [fm copyItemAtPath:src toPath:dst error:nil];
    }
    [fm removeItemAtPath:tmp error:nil];
    return YES;
}

#pragma mark - Entitlements (item 7)

+ (nullable NSString *)writeEntitlementsPlistToDirectory:(NSString *)dir
                                                   error:(NSString **)errorOut
{
    if (![[self fm] createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil]) {
        if (errorOut) *errorOut = @"cannot create directory";
        return nil;
    }
    NSDictionary *entitlements = @{
        @"platform-application": @YES,
        @"com.apple.private.security.no-container": @YES,
        @"com.apple.private.security.storage.AppDataContainers": @YES,
        @"com.apple.private.security.storage.MobileDocuments": @YES,
        @"com.apple.private.skip-library-validation": @YES,
        @"com.apple.private.amfi.can-load-cdhash": @YES,
        @"com.apple.private.cs.debugger": @YES,
        @"com.apple.private.pac.exception": @YES,
        @"get-task-allow": @YES,
        @"task_for_pid-allow": @YES,
        @"run-unsigned-code": @YES,
        @"com.apple.security.cs.allow-jit": @YES,
        @"com.apple.security.cs.allow-unsigned-executable-memory": @YES,
        @"com.apple.security.cs.disable-library-validation": @YES,
        @"com.apple.private.mobileinstall.allowedSPI": @[@"Install", @"InstallProfile", @"Lookup"],
        @"com.apple.private.launchservices.canchangeapplications": @YES,
        @"com.apple.private.MobileGestalt.AllowedProtectedKeys": @[@"SerialNumber", @"UniqueDeviceID"],
        @"com.apple.developer.team-identifier": @"YOUR_TEAM_ID",
    };
    NSString *path = [dir stringByAppendingPathComponent:@"penumbra.entitlements"];
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:entitlements
                                                              format:NSPropertyListXMLFormat_v1_0
                                                             options:0 error:nil];
    if (!data || ![data writeToFile:path atomically:YES]) {
        if (errorOut) *errorOut = @"cannot write the plist";
        return nil;
    }
    return path;
}

@end
