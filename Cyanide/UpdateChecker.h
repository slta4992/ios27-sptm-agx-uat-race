//
//  UpdateChecker.h
//  Cyanide
//
//  Penumbra pins its version at 0.0.1 and syncs upstream Cyanide updates in
//  the project, so the app no longer checks GitHub or prompts about releases.
//  The Settings row still routes here and shows a short notice instead.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface UpdateChecker : NSObject

+ (instancetype)shared;

// User-initiated check from Settings. Shows a notice that updates are synced
// by the project; no network request is made.
- (void)checkForUpdatesManuallyFrom:(UIViewController *)presenter;

@end

NS_ASSUME_NONNULL_END
