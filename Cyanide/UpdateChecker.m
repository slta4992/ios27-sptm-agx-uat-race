//
//  UpdateChecker.m
//  Cyanide
//

#import "UpdateChecker.h"

@implementation UpdateChecker

+ (instancetype)shared
{
    static UpdateChecker *s;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ s = [[UpdateChecker alloc] init]; });
    return s;
}

- (void)checkForUpdatesManuallyFrom:(UIViewController *)presenter
{
    if (!presenter) return;

    UIViewController *top = presenter;
    while (top.presentedViewController) top = top.presentedViewController;
    if (!top) return;

    UIAlertController *ac = [UIAlertController
        alertControllerWithTitle:@"Updates"
                         message:@"Penumbra is pinned at version 0.0.1. Upstream Cyanide updates are "
                                 @"synced by the project, so there is nothing to check here."
                  preferredStyle:UIAlertControllerStyleAlert];
    [ac addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [top presentViewController:ac animated:YES completion:nil];
}

@end
