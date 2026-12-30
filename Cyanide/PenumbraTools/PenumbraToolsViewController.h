//
//  PenumbraToolsViewController.h
//  PenumbraTools tools — the extra panel screen.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

/// Fresh instance wrapped in its own navigation controller's root; the caller
/// presents it modally.
UIViewController *penumbra_tools_make_view_controller(void);

NS_ASSUME_NONNULL_END
