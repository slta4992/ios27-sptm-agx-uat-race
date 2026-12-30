//
//  PenumbraManager.m
//  Penumbra — semi-jailbreak control (iOS 27)
//

#import "PenumbraManager.h"
#import "../kexploit/kexploit_opa334.h"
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
    [s appendFormat:@"Device: %@ (%@)\n", machine, build];
    [s appendFormat:@"System: iOS %@\n", ios];
    [s appendFormat:@"Window: %@\n", [self isVulnerableIOS] ? @"supported (27.0–27.2.1)" : @"unsupported (fixed in 27.3+)"];
    [s appendFormat:@"Exact profile: %@\n", profile ?
        [NSString stringWithFormat:@"matched %@ / %@", profile[@"machine"], profile[@"build"]] :
        @"missing (no profile for this device / build)"];
    [s appendFormat:@"Kernel R/W: %@\n", active ? @"active" : @"idle"];
    if (active) {
        [s appendFormat:@"kernel_base: 0x%llx\n", (unsigned long long)g_kernel_base];
        [s appendFormat:@"kernel_slide: 0x%llx\n", (unsigned long long)g_kernel_slide];
        NSString *backend = terminus_bridge_status();
        if (backend.length) [s appendFormat:@"Backend: %@\n", backend];
    }
    [s appendFormat:@"Auto-activate: %@\n", [self autoActivate] ? @"on" : @"off"];
    [s appendString:@"\nNote: the semi-jailbreak does not bypass SPTM. It ends on reboot and must be re-armed.\n"];
    [s appendString:@"A12/A13 can reach a full jailbreak with Momentarius; A14+ is limited to user-space injection.\n"];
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
        if (completion) completion(NO, @"Kernel access is already being armed. Please wait.");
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
            if (progress) progress(@"[-] System is outside the 27.0–27.2.1 window. Stopping.");
            finish(NO, @"iOS 27.3 and later fixed the ANE bug, so the semi-jailbreak cannot be armed.");
            return;
        }
        if (![self matchedProfile]) {
            if (progress) progress(@"[-] No exact profile for this device + build.");
            finish(NO, [NSString stringWithFormat:
                @"Missing the Terminus profile for %@ / %@. Add the matching kernelcache adaptation first.",
                [self machineIdentifier], [self osBuild]]);
            return;
        }
        if ([self isActivated]) {
            if (progress) progress(@"[+] Kernel R/W is already active.");
            finish(YES, [self statusReport]);
            return;
        }

        if (progress) progress(@"[*] Initialising the Terminus ANE kernel read/write primitive…");
        int rc = kexploit_opa334();
        if (rc != 0) {
            if (progress) progress(@"[-] Kernel chain initialisation failed.");
            finish(NO, @"Terminus failed to initialise. Check the log for the KASLR / ANE stage.");
            return;
        }
        if (!kexploit_krw_ready()) {
            if (progress) progress(@"[-] Kernel R/W verification failed.");
            finish(NO, @"The KRW session did not pass verification.");
            return;
        }
        if (progress) progress(@"[+] Kernel R/W is ready. Semi-jailbreak armed.");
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
            completion(@"[-] Arm kernel R/W before applying injections.");
            return;
        }
        settings_run_actions();
        completion(@"[+] Triggered the enabled user-space injection actions.");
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
