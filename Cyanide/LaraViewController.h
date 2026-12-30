//
//  LaraViewController.h
//  Cyanide
//
//  Settings → Lara: tools ported from lara by sal4992
//  (https://github.com/rooootdev/lara), with his permission.
//

#import <UIKit/UIKit.h>

typedef NS_ENUM(NSInteger, LaraTool) {
    LaraToolPerformanceHUD,
    LaraToolDebugOverlay,
    LaraToolUpsideDown,
    LaraToolHiddenSettings,
    LaraToolJIT,
    LaraToolAppLimit,
    LaraToolCards,
    LaraToolDecrypt,
    LaraToolSpringBoard,
    LaraToolFonts,
};

@interface LaraViewController : UITableViewController
- (instancetype)initWithTool:(LaraTool)tool;
@end
