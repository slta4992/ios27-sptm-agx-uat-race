//
//  PenumbraManager.h
//  Penumbra — iOS 27 半越狱工具
//
//  半越狱 = Terminus (ANE) 内核读写 + 用户空间 tweak 注入。
//  不绕过 SPTM / PPL，不写系统分区，不安装 bootstrap；重启后失效，需重新激活。
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface PenumbraManager : NSObject

/// 设备型号，例如 iPhone19,2
+ (NSString *)machineIdentifier;

/// 系统 build，例如 24A446
+ (NSString *)osBuild;

/// 是否处于 Terminus 漏洞窗口 iOS/iPadOS 27.0 - 27.2.1
+ (BOOL)isVulnerableIOS;

/// App 内 bundled 的精确机型/build profile 列表
+ (NSArray<NSDictionary *> *)availableProfiles;

/// 与当前机型 + build 完全匹配的 profile，没有则返回 nil
+ (nullable NSDictionary *)matchedProfile;

/// 内核原语是否已激活（不触发耗时的重连检查）
+ (BOOL)isActivated;

/// 格式化状态报告，用于 UI 展示
+ (NSString *)statusReport;

/// 激活时内核基址 / slide 的十六进制文本；未激活返回 "—"
+ (NSString *)kernelBaseText;
+ (NSString *)kernelSlideText;

/// 一键激活：后台执行 Terminus 内核链并验证 KRW
+ (void)activateWithProgress:(void (^_Nullable)(NSString *line))progress
                  completion:(void (^)(BOOL ok, NSString *message))completion;

/// 关闭半越狱会话（还原内核状态）
+ (void)deactivate;

/// 应用已启用的用户空间注入动作（tweak / SpringBoard 注入）
+ (void)applyInjectionWithCompletion:(void (^)(NSString *message))completion;

/// 启动 App 时自动激活偏好
+ (BOOL)autoActivate;
+ (void)setAutoActivate:(BOOL)enabled;

/// 启动时自动激活结束时在主线程发出；userInfo 带 ok / message。
FOUNDATION_EXPORT NSNotificationName const PenumbraManagerAutoActivateDidFinishNotification;

@end

NS_ASSUME_NONNULL_END
