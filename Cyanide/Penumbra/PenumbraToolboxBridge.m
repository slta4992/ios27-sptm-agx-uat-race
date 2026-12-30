//
//  PenumbraToolboxBridge.m
//  Penumbra — semi-jailbreak control panel
//

#import "PenumbraToolboxBridge.h"
#import "../SettingsViewController.h"
#import "../installer/MainTabBarController.h"
#import "../PenumbraTools/PenumbraToolsViewController.h"

static __weak UIViewController *gPenumbraLegacyRoot;

@implementation PenumbraToolboxBridge

+ (nullable UIViewController *)makeToolViewControllerForIdentifier:(NSString *)identifier
{
    if ([identifier isEqualToString:@"files"]) return settings_make_file_browser();
    if ([identifier isEqualToString:@"processes"]) return settings_make_process_viewer();
    if ([identifier isEqualToString:@"cleaner"]) return settings_make_cleaner_viewer();
    if ([identifier isEqualToString:@"sysinfo"]) return settings_make_system_info_viewer();
    if ([identifier isEqualToString:@"daemons"]) return settings_make_daemons_viewer();
    if ([identifier isEqualToString:@"tools"]) return penumbra_tools_make_view_controller();
    return nil;
}

+ (void)setLegacyRootViewController:(nullable UIViewController *)controller
{
    gPenumbraLegacyRoot = controller;
}

+ (nullable UIViewController *)legacyRootViewController
{
    return gPenumbraLegacyRoot;
}

+ (void)setCloseToolboxHandler:(nullable void (^)(void))handler
    onLegacyRootViewController:(UIViewController *)controller
{
    if ([controller isKindOfClass:MainTabBarController.class]) {
        ((MainTabBarController *)controller).onCloseToolbox = handler;
    }
}

@end
