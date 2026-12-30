//
//  PenumbraManager.m
//  Penumbra — iOS 27 半越狱工具
//

#import "PenumbraManager.h"
#import "../kexploit/kexploit_sal4992.h"
#import "../kexploit/terminus_bridge.h"
#import "../SettingsViewController.h"
#import <UIKit/UIKit.h>
#import <sys/sysctl.h>
#import <sys/utsname.h>

extern uint64_t g_kernel_base;
extern uint64_t g_kernel_slide;

static NSString * const kPenumbraAutoActivateKey = @"AutoRunKexploit";
// Main-thread guard: one activation attempt at a time (launch auto-activate
// and the home Activate button share this).
static BOOL sPenumbraActivating = NO;
NSNotificationName const PenumbraManagerAutoActivateDidFinishNotification = @"PenumbraManagerAutoActivateDidFinish";

@implementation PenumbraManager

+ (NSString *)machineIdentifier {
    struct utsname u = {0};
    if (uname(&u) == 0 && u.machine[0]) {
        return [NSString stringWithUTF8String:u.machine];
    }
    return @"unknown";
}

+ (NSString *)osBuild {
    char buf[64] = {0};
    size_t len = sizeof(buf);
    if (sysctlbyname("kern.osversion", buf, &len, NULL, 0) == 0 && buf[0]) {
        return [NSString stringWithUTF8String:buf];
    }
    return @"unknown";
}

+ (BOOL)isVulnerableIOS {
    return terminus_is_supported_ios27();
}

+ (NSArray<NSDictionary *> *)availableProfiles {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *bundleRoot = [[NSBundle mainBundle] bundlePath];
    // Xcode synchronized folder groups flatten bundled resources into the app
    // root, so device_profiles/*.json may land either in a subdirectory or
    // directly next to the executable. Accept both layouts.
    NSMutableArray<NSString *> *dirs = [NSMutableArray arrayWithObjects:
        [bundleRoot stringByAppendingPathComponent:@"device_profiles"],
        bundleRoot, nil];
    NSString *nested = [[NSBundle mainBundle] pathForResource:@"device_profiles" ofType:nil];
    if (nested) [dirs addObject:nested];

    NSMutableArray<NSDictionary *> *out = [NSMutableArray array];
    NSMutableSet<NSString *> *seen = [NSMutableSet set];
    for (NSString *dir in dirs) {
        for (NSString *fn in [fm contentsOfDirectoryAtPath:dir error:nil]) {
            if (![fn hasSuffix:@".json"]) continue;
            NSString *stem = [fn stringByDeletingPathExtension].lowercaseString;
            // In the flattened layout only machine-build.json profile files are
            // relevant; skip unrelated JSON such as Metadata.appintents.
            if (![stem containsString:@"-"] || [seen containsObject:stem]) continue;
            NSString *path = [dir stringByAppendingPathComponent:fn];
            NSData *data = [NSData dataWithContentsOfFile:path];
            if (!data) continue;
            NSDictionary *d = [NSJSONSerialization JSONObjectWithData:data options:0 error:nil];
            if ([d isKindOfClass:[NSDictionary class]] && d[@"machine"] && d[@"build"]) {
                [seen addObject:stem];
                [out addObject:d];
            }
        }
    }
    return out;
}

+ (nullable NSDictionary *)matchedProfile {
    NSString *machine = [self machineIdentifier].lowercaseString;
    NSString *build = [self osBuild].uppercaseString;
    for (NSDictionary *p in [self availableProfiles]) {
        NSString *pm = [p[@"machine"] lowercaseString];
        NSString *pb = [p[@"build"] uppercaseString];
        if ([pm isEqualToString:machine] && [pb isEqualToString:build]) {
            return p;
        }
    }
    return nil;
}

+ (BOOL)isActivated {
    return terminus_backend_active() || kexploit_krw_peek_live();
}

+ (NSString *)statusReport {
    NSString *ios = [UIDevice currentDevice].systemVersion ?: @"?";
    NSString *machine = [self machineIdentifier];
    NSString *build = [self osBuild];
    NSDictionary *profile = [self matchedProfile];
    BOOL active = [self isActivated];

    NSMutableString *s = [NSMutableString string];
    [s appendFormat:@"设备：%@ (%@)\n", machine, build];
    [s appendFormat:@"系统：iOS %@\n", ios];
    [s appendFormat:@"漏洞窗口：%@\n", [self isVulnerableIOS] ? @"支持 (27.0–27.2.1)" : @"不支持（27.3+ 已修复）"];
    [s appendFormat:@"精确 profile：%@\n", profile ?
        [NSString stringWithFormat:@"命中 %@ / %@", profile[@"machine"], profile[@"build"]] :
        @"未命中（该机型/build 暂不可用）"];
    [s appendFormat:@"内核 R/W：%@\n", active ? @"已激活" : @"未激活"];
    if (active) {
        [s appendFormat:@"kernel_base：0x%llx\n", (unsigned long long)g_kernel_base];
        [s appendFormat:@"kernel_slide：0x%llx\n", (unsigned long long)g_kernel_slide];
        NSString *backend = terminus_bridge_status();
        if (backend.length) [s appendFormat:@"后端：%@\n", backend];
    }
    [s appendFormat:@"自动激活：%@\n", [self autoActivate] ? @"开" : @"关"];
    [s appendString:@"\n说明：半越狱不绕过 SPTM，重启后失效，需重新激活。\n"];
    [s appendString:@"A12/A13 可配合 Momentarius 实现完整越狱；A14+ 仅限用户空间注入。\n"];
    return s;
}

+ (NSString *)kernelBaseText {
    if (![self isActivated] || g_kernel_base == 0) return @"—";
    return [NSString stringWithFormat:@"0x%llx", (unsigned long long)g_kernel_base];
}

+ (NSString *)kernelSlideText {
    if (![self isActivated] || g_kernel_slide == 0) return @"—";
    return [NSString stringWithFormat:@"0x%llx", (unsigned long long)g_kernel_slide];
}

+ (void)activateWithProgress:(void (^_Nullable)(NSString *line))progress
                  completion:(void (^)(BOOL ok, NSString *message))completion {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [self activateWithProgress:progress completion:completion];
        });
        return;
    }
    if (sPenumbraActivating) {
        if (completion) completion(NO, @"内核访问正在激活中，请稍候。");
        return;
    }
    sPenumbraActivating = YES;
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_HIGH, 0), ^{
        // Completion (and the guard reset) always lands on the main queue.
        void (^finish)(BOOL, NSString *) = ^(BOOL ok, NSString *message) {
            dispatch_async(dispatch_get_main_queue(), ^{
                sPenumbraActivating = NO;
                if (completion) completion(ok, message);
            });
        };
        if (![self isVulnerableIOS]) {
            if (progress) progress(@"[-] 系统不在 27.0–27.2.1 漏洞窗口内，终止。");
            finish(NO, @"iOS 27.3 及以上已修复 ANE 漏洞，无法激活半越狱。");
            return;
        }
        if (![self matchedProfile]) {
            if (progress) progress(@"[-] 未找到当前机型 + build 的精确 profile。");
            finish(NO, [NSString stringWithFormat:
                @"缺少 %@ / %@ 的 Terminus profile，请先补充对应 kernelcache 适配。",
                [self machineIdentifier], [self osBuild]]);
            return;
        }
        if ([self isActivated]) {
            if (progress) progress(@"[+] 内核 R/W 已处于激活状态。");
            finish(YES, [self statusReport]);
            return;
        }

        if (progress) progress(@"[*] 初始化 Terminus ANE 内核读写原语...");
        int rc = kexploit_sal4992();
        if (rc != 0) {
            if (progress) progress(@"[-] 内核链初始化失败。");
            finish(NO, @"Terminus 初始化失败，请查看日志确认 KASLR / ANE 阶段。");
            return;
        }
        if (!kexploit_krw_ready()) {
            if (progress) progress(@"[-] 内核 R/W 验证失败。");
            finish(NO, @"KRW 会话未通过校验。");
            return;
        }
        if (progress) progress(@"[+] 内核 R/W 已就绪，半越狱激活成功。");
        finish(YES, [self statusReport]);
    });
}

+ (void)deactivate {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        kexploit_terminal_cleanup();
        terminus_bridge_deinit();
    });
}

+ (void)applyInjectionWithCompletion:(void (^)(NSString *message))completion {
    dispatch_async(dispatch_get_global_queue(DISPATCH_QUEUE_PRIORITY_DEFAULT, 0), ^{
        if (![self isActivated]) {
            completion(@"[-] 请先激活内核 R/W 再应用注入。");
            return;
        }
        settings_run_actions();
        completion(@"[+] 已触发已启用的用户空间注入动作。");
    });
}

+ (BOOL)autoActivate {
    return [[NSUserDefaults standardUserDefaults] boolForKey:kPenumbraAutoActivateKey];
}

+ (void)setAutoActivate:(BOOL)enabled {
    [[NSUserDefaults standardUserDefaults] setBool:enabled forKey:kPenumbraAutoActivateKey];
    [[NSUserDefaults standardUserDefaults] synchronize];
}

@end
