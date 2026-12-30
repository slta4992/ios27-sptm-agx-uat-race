//
//  SalToolsViewController.m
//  Sal4992 tools — the extra panel screen.
//

#import "SalToolsViewController.h"
#import "SalTools.h"
#import "../Penumbra/PenumbraManager.h"
#import "../tweaks/app_decrypt.h"

static NSString *const kSalRowTitle = @"title";
static NSString *const kSalRowSubtitle = @"subtitle";
static NSString *const kSalRowAction = @"action";
static NSString *const kSalRowValue = @"value";
static NSString *const kSalRowDanger = @"danger";

@interface SalToolsViewController : UITableViewController <UIDocumentPickerDelegate>
@property (nonatomic, strong) NSArray<NSDictionary *> *sections;
@property (nonatomic, strong) UIAlertController *progressAlert;
@property (nonatomic, copy) NSString *pickerMode;                  // active sub-list
@property (nonatomic, copy) NSString *pendingIPA;                  // IPA waiting for dylibs
@property (nonatomic, copy) NSString *pendingZip;                  // backup zip waiting for a target app
@property (nonatomic, strong) NSMutableArray<NSString *> *pendingDylibs;
@end

@implementation SalToolsViewController

- (instancetype)init
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        self.title = @"Sal4992";
        self.pendingDylibs = [NSMutableArray array];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.tableView.rowHeight = UITableViewAutomaticDimension;
    self.tableView.estimatedRowHeight = 60;
    self.navigationItem.leftBarButtonItem =
        [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                      target:self
                                                      action:@selector(dismissSelf)];
    [self rebuild];
}

- (void)dismissSelf { [self dismissViewControllerAnimated:YES completion:nil]; }

#pragma mark - Model

- (void)rebuild
{
    if ([self.pickerMode isEqualToString:@"decrypt"])      self.sections = [self decryptSections];
    else if ([self.pickerMode isEqualToString:@"container"]) self.sections = [self containerSectionsWithMode:@"backup"];
    else if ([self.pickerMode isEqualToString:@"restore"])   self.sections = [self containerSectionsWithMode:@"restore"];
    else if ([self.pickerMode isEqualToString:@"debs"])      self.sections = [self installedDebSections];
    else self.sections = [self mainSections];
    [self.tableView reloadData];
}

- (NSMutableDictionary *)row:(NSString *)title subtitle:(NSString *)subtitle action:(void (^)(void))action
{
    NSMutableDictionary *d = [NSMutableDictionary dictionary];
    d[kSalRowTitle] = title;
    if (subtitle.length) d[kSalRowSubtitle] = subtitle;
    if (action) d[kSalRowAction] = [action copy];
    return d;
}

- (NSArray<NSDictionary *> *)mainSections
{
    NSMutableArray *sections = [NSMutableArray array];

    // --- status
    BOOL active = [PenumbraManager isActivated];
    BOOL fs = [SalTools fileAccessReady];
    NSDictionary *profile = [PenumbraManager matchedProfile];
    NSString *statusSub = [NSString stringWithFormat:@"%@ · %@ · %@",
        [PenumbraManager machineIdentifier], [PenumbraManager osBuild],
        active ? SalText(@"kernel R/W active", @"قراءة/كتابة الكيرنل شغّالة", @"内核读写已激活")
               : SalText(@"kernel not activated", @"الكيرنل غير مفعّل", @"内核未激活")];
    NSMutableArray *statusRows = [NSMutableArray array];
    [statusRows addObject:[self row:SalText(@"Session", @"الجلسة", @"会话") subtitle:statusSub action:nil]];
    [statusRows addObject:[self row:SalText(@"Filesystem reach", @"الوصول لنظام الملفات", @"文件系统权限")
                           subtitle:fs ? SalText(@"ready", @"جاهز", @"就绪")
                                       : SalText(@"limited (activate first)", @"محدود (فعّل أولاً)", @"受限（请先激活）")
                             action:nil]];
    [statusRows addObject:[self row:SalText(@"Exact profile", @"البروفايل المطابق", @"精确配置")
                           subtitle:profile ? (profile[@"machine"] ? [NSString stringWithFormat:@"%@ · %@",
                                                                     profile[@"machine"], profile[@"build"]]
                                                                   : @"—")
                                            : SalText(@"none for this build", @"ما فيه بروفايل لهذا البناء", @"此构建无配置")
                             action:nil]];
    [sections addObject:@{@"header": SalText(@"Status", @"الحالة", @"状态"), @"rows": statusRows}];

    // --- safety
    NSMutableArray *safety = [NSMutableArray array];
    NSInteger attempts = [SalTools terminusAttemptCount];
    [safety addObject:[self row:SalText(@"Reset engine attempt counter", @"تصفير عدّاد محاولات المحرّك", @"重置引擎尝试计数")
                       subtitle:[NSString stringWithFormat:SalText(@"current: %ld", @"الحالي: %ld", @"当前：%ld"),
                                 (long)attempts]
                         action:^{ [self resetAttempts]; }]];
    BOOL lock = [SalTools singleRunLock];
    [safety addObject:[self row:SalText(@"Single-run lock (90 s)", @"قفل التجربة الواحدة (٩٠ ث)", @"单次运行锁（90 秒）")
                       subtitle:lock ? SalText(@"on — one attempt at a time", @"مفعّل — محاولة واحدة كل مرة", @"开启 — 每次仅一次尝试")
                                     : SalText(@"off", @"مغلق", @"关闭")
                         action:^{ [SalTools setSingleRunLock:!lock]; [self rebuild]; }]];
    NSInteger recent = [SalTools crashGuardLaunchesLastTwoMinutes];
    BOOL loop = [SalTools crashGuardLoopDetected];
    [safety addObject:[self row:SalText(@"Crash-loop guard", @"حارس حلقة الانهيار", @"崩溃循环防护")
                       subtitle:[NSString stringWithFormat:SalText(@"launches in 120 s: %ld%@", @"تشغيلات في ١٢٠ ث: %ld%@",
                                                                  @"120 秒内启动：%ld%@"),
                                 (long)recent,
                                 loop ? SalText(@" — auto-activate blocked", @" — التفعيل التلقائي موقوف",
                                                @" — 已阻止自动激活")
                                      : @""]
                         action:^{ [self crashGuardInfo]; }]];
    [safety addObject:[self row:SalText(@"Clear crash-loop state", @"تصفير حالة الحلقة", @"清除崩溃循环状态")
                       subtitle:SalText(@"allows auto-activate again", @"يسمح بالتفعيل التلقائي مرة ثانية", @"重新允许自动激活")
                         action:^{ [SalTools crashGuardReset]; [self rebuild]; }]];
    [sections addObject:@{@"header": SalText(@"Safety", @"السلامة", @"安全"), @"rows": safety}];

    // --- install & inject
    NSMutableArray *install = [NSMutableArray array];
    [install addObject:[self row:SalText(@"Inject a dylib into an IPA", @"حقن دايلب داخل IPA", @"向 IPA 注入 dylib")
                        subtitle:SalText(@"pick the IPA, then the libraries; output is unsigned",
                                         @"اختر الـIPA ثم المكتبات؛ الناتج غير موقّع",
                                         @"先选 IPA 再选库；输出未签名")
                          action:^{ [self pickIPA]; }]];
    [install addObject:[self row:SalText(@"Decrypt an App Store app", @"فك تشفير تطبيق من المتجر", @"解密商店应用")
                        subtitle:SalText(@"needs kernel R/W this session", @"يحتاج قراءة/كتابة الكيرنل في هذه الجلسة",
                                         @"需要本次会话的内核读写")
                          action:^{ self.pickerMode = @"decrypt"; [self rebuild]; }]];
    [install addObject:[self row:SalText(@"Install an IPA right now (no signing)", @"تثبيت IPA الآن (بدون توقيع)", @"立即安装 IPA（免签名）")
                        subtitle:SalText(@"not possible on this iOS — see why", @"غير ممكن على هذا النظام — شوف السبب",
                                         @"此系统上不可行 — 查看原因")
                          action:^{ [self explainInAppInstall]; }]];
    [install addObject:[self row:SalText(@"Session tweak injection", @"حقن تويك في الجلسة", @"会话内注入")
                        subtitle:SalText(@"blocked without a signed AMFI slot", @"موقوف بدون خانة AMFI موقّعة",
                                         @"缺少已签名 AMFI 槽位，已阻止")
                          action:^{ [self explainSessionInjection]; }]];
    [sections addObject:@{@"header": SalText(@"Install & inject", @"التثبيت والحقن", @"安装与注入"),
                          @"footer": SalText(@"Injected IPAs stay unsigned: sign them with ESign before installing.",
                                             @"الـIPA المحقون يبقى غير موقّع: وقّعه بـESign قبل التثبيت.",
                                             @"注入后的 IPA 仍未签名：安装前请用 ESign 签名。"),
                          @"rows": install}];

    // --- repair
    NSMutableArray *repair = [NSMutableArray array];
    [repair addObject:[self row:SalText(@"Fix app registrations", @"إصلاح تسجيلات التطبيقات", @"修复应用注册")
                        subtitle:SalText(@"rebuild LaunchServices + icon cache", @"إعادة بناء خدمات التشغيل وكاش الأيقونات",
                                         @"重建 LaunchServices 与图标缓存")
                          action:^{ [self repairRegistrations]; }]];
    [sections addObject:@{@"header": SalText(@"Repair", @"الإصلاح", @"修复"), @"rows": repair}];

    // --- profiles
    NSMutableArray *profiles = [NSMutableArray array];
    NSArray<NSDictionary *> *report = [SalTools profileReport];
    NSInteger matched = 0;
    for (NSDictionary *p in report) if ([p[@"current"] boolValue]) matched++;
    [profiles addObject:[self row:SalText(@"Profiles", @"البروفايلات", @"配置")
                        subtitle:[NSString stringWithFormat:SalText(@"%lu bundled · %ld match this device",
                                                                   @"%lu مدمج · %ld يطابق جهازك",
                                                                   @"%lu 个内置 · %ld 个匹配本机"),
                                  (unsigned long)report.count, (long)matched]
                          action:^{ [self showProfiles]; }]];
    [profiles addObject:[self row:SalText(@"Import a profile (JSON)", @"استيراد بروفايل (JSON)", @"导入配置（JSON）")
                        subtitle:SalText(@"adds it to the app's profiles folder", @"يضيفه لمجلد بروفايلات التطبيق",
                                         @"添加到应用的配置文件夹")
                          action:^{ [self importProfile]; }]];
    [profiles addObject:[self row:SalText(@"Export every profile", @"تصدير كل البروفايلات", @"导出全部配置")
                        subtitle:nil
                          action:^{ [self exportProfiles]; }]];
    [sections addObject:@{@"header": SalText(@"Kernel profiles", @"بروفايلات الكيرنل", @"内核配置"), @"rows": profiles}];

    // --- debian
    NSMutableArray *debs = [NSMutableArray array];
    [debs addObject:[self row:SalText(@"Install a .deb", @"تثبيت حزمة .deb", @"安装 .deb")
                    subtitle:[NSString stringWithFormat:SalText(@"into %@", @"إلى %@", @"安装到 %@"), [SalTools debRootPath]]
                      action:^{ [self pickDeb]; }]];
    [debs addObject:[self row:SalText(@"Installed packages", @"الحزم المثبّتة", @"已安装的包")
                    subtitle:[NSString stringWithFormat:SalText(@"%lu recorded", @"%lu مسجّلة", @"%lu 个记录"),
                             (unsigned long)[SalTools installedDebs].count]
                      action:^{ self.pickerMode = @"debs"; [self rebuild]; }]];
    [sections addObject:@{@"header": SalText(@"Debian packages", @"حزم دبيان", @"Debian 包"),
                          @"footer": SalText(@"Maintainer scripts are saved, never executed. Nothing goes to /var/jb unless you change the root above.",
                                             @"سكربتات الصيانة تُحفظ ولا تُنفَّذ. ما ينكتب شيء في /var/jb إلا إذا غيّرت المسار فوق.",
                                             @"维护脚本只保存、不执行；除非更改上方根目录，否则不写入 /var/jb。"),
                          @"rows": debs}];

    // --- containers
    NSMutableArray *containers = [NSMutableArray array];
    [containers addObject:[self row:SalText(@"Back up an app container", @"نسخ حاوية تطبيق", @"备份应用容器")
                          subtitle:SalText(@"Documents + preferences into a zip", @"المستندات والإعدادات داخل ملف zip",
                                           @"文稿与偏好设置打包为 zip")
                            action:^{ self.pickerMode = @"container"; [self rebuild]; }]];
    [containers addObject:[self row:SalText(@"Restore a backup", @"استعادة نسخة", @"恢复备份")
                          subtitle:SalText(@"brings a container back after a reinstall", @"يرجّع الحاوية بعد إعادة التثبيت",
                                           @"重装后恢复容器")
                            action:^{ [self pickBackupZip]; }]];
    [sections addObject:@{@"header": SalText(@"App data", @"بيانات التطبيقات", @"应用数据"), @"rows": containers}];

    // --- entitlements
    NSMutableArray *signing = [NSMutableArray array];
    [signing addObject:[self row:SalText(@"Entitlements plist for signing", @"ملف الاستحقاقات للتوقيع", @"用于签名的权限文件")
                       subtitle:SalText(@"import it in ESign before signing", @"استورده في ESign قبل التوقيع",
                                        @"签名前在 ESign 中导入")
                         action:^{ [self exportEntitlements]; }]];
    [signing addObject:[self row:SalText(@"Runtime entitlement patching", @"تعديل الاستحقاقات وقت التشغيل", @"运行时权限修改")
                       subtitle:SalText(@"refused: cs_blob offsets unverified on 27.2.1",
                                        @"مرفوض: إزاحات cs_blob غير متحقّقة على ٢٧.٢.١",
                                        @"拒绝执行：27.2.1 上 cs_blob 偏移未经验证")
                         action:^{ [self explainEntitlements]; }]];
    [sections addObject:@{@"header": SalText(@"Signing", @"التوقيع", @"签名"), @"rows": signing}];

    // --- about
    [sections addObject:@{
        @"header": SalText(@"About", @"حول", @"关于"),
        @"footer": SalText(@"Credits: opa334 (kexploit), Terminus team (ANE primitive), rooootdev (lara tools), leminlimez (Nugget), khanhduytran0 (SparseBox), CrazyMind90 (sandbox escape notes), huamidev (GestaltX).\nsal4992 — Telegram @sal4992 · project short name: SAL16.",
                           @"الشكر: opa334 (kexploit)، فريق Terminus (بدائي ANE)، roootdev (أدوات lara)، leminlimez (Nugget)، khanhduytran0 (SparseBox)، CrazyMind90 (ملاحظات كسر الساندبوكس)، huamidev (GestaltX).\nsal4992 — تيليجرام @sal4992 · الاسم المختصر للمشروع: SAL16.",
                           @"致谢：opa334（kexploit）、Terminus 团队（ANE 原语）、rooootdev（lara 工具）、leminlimez（Nugget）、khanhduytran0（SparseBox）、CrazyMind90（沙盒逃逸笔记）、huamidev（GestaltX）。\nsal4992 — Telegram @sal4992 · 项目简写：SAL16。"),
        @"rows": @[]}];
    return sections;
}

- (NSArray<NSDictionary *> *)decryptSections
{
    NSMutableArray *rows = [NSMutableArray array];
    NSArray<NSDictionary *> *apps = [SalTools decryptableApps];
    for (NSDictionary *app in apps) {
        NSString *name = app[@"name"] ?: app[@"bundleID"] ?: @"?";
        NSString *sub = [NSString stringWithFormat:@"%@ · %@", app[@"bundleID"] ?: @"—",
                         app[@"version"] ?: @"—"];
        [rows addObject:[self row:name subtitle:sub action:^{ [self decryptApp:app]; }]];
    }
    [rows addObject:[self row:SalText(@"Back", @"رجوع", @"返回") subtitle:nil action:^{
        self.pickerMode = nil; [self rebuild];
    }]];
    return @[@{@"header": SalText(@"Decrypt + repack", @"فك التشفير وإعادة التحزيم", @"解密并重新打包"),
               @"footer": apps.count ? @"" : SalText(@"No App Store apps found on this device.",
                                                     @"ما فيه تطبيقات متجر على هذا الجهاز.",
                                                     @"本机没有商店应用。"),
               @"rows": rows}];
}

- (NSArray<NSDictionary *> *)containerSectionsWithMode:(NSString *)mode
{
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *c in [SalTools appDataContainers]) {
        NSString *name = c[@"displayName"] ?: @"?";
        NSString *sub = c[@"identifier"] ?: @"—";
        [rows addObject:[self row:name subtitle:sub action:^{
            if ([mode isEqualToString:@"restore"]) [self restoreInto:c];
            else [self backupContainer:c];
        }]];
    }
    [rows addObject:[self row:SalText(@"Back", @"رجوع", @"返回") subtitle:nil action:^{
        self.pickerMode = nil; [self rebuild];
    }]];
    return @[@{@"header": SalText(@"Choose an app", @"اختر تطبيق", @"选择应用"), @"rows": rows}];
}

- (NSArray<NSDictionary *> *)installedDebSections
{
    NSMutableArray *rows = [NSMutableArray array];
    for (NSDictionary *d in [SalTools installedDebs]) {
        NSString *title = [NSString stringWithFormat:@"%@ %@", d[@"package"] ?: @"?", d[@"version"] ?: @""];
        NSString *sub = [NSString stringWithFormat:SalText(@"%lu files · %@", @"%lu ملف · %@", @"%lu 个文件 · %@"),
                         (unsigned long)[d[@"files"] unsignedIntegerValue], d[@"root"] ?: @""];
        NSString *identifier = d[@"package"];
        [rows addObject:[self row:title subtitle:sub action:^{
            NSString *err = nil;
            [SalTools removeDebWithIdentifier:identifier error:&err];
            [self rebuild];
        }]];
    }
    [rows addObject:[self row:SalText(@"Back", @"رجوع", @"返回") subtitle:nil action:^{
        self.pickerMode = nil; [self rebuild];
    }]];
    return @[@{@"header": SalText(@"Installed (tap to forget the record)", @"المثبّتة (اضغط لتحذف السجل)",
                                   @"已安装（点按可删除记录）"), @"rows": rows}];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return self.sections.count; }

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    return self.sections[section][@"header"];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    return self.sections[section][@"footer"];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return [self.sections[section][@"rows"] count];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSDictionary *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"cell"];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"cell"];
    cell.textLabel.text = row[kSalRowTitle];
    cell.detailTextLabel.text = row[kSalRowSubtitle];
    cell.detailTextLabel.numberOfLines = 2;
    cell.textLabel.numberOfLines = 2;
    BOOL hasAction = row[kSalRowAction] != nil;
    cell.selectionStyle = hasAction ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    cell.accessoryType = hasAction ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.textLabel.textColor = hasAction ? UIColor.labelColor : UIColor.secondaryLabelColor;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = self.sections[indexPath.section][@"rows"][indexPath.row];
    void (^action)(void) = row[kSalRowAction];
    if (action) action();
}

#pragma mark - Progress helpers

- (void)sal_alert:(NSString *)title message:(NSString *)message
{
    UIAlertController *a = [UIAlertController alertControllerWithTitle:title
                                                               message:message
                                                        preferredStyle:UIAlertControllerStyleAlert];
    [a addAction:[UIAlertAction actionWithTitle:SalText(@"OK", @"تم", @"好")
                                          style:UIAlertActionStyleDefault handler:nil]];
    [self presentViewController:a animated:YES completion:nil];
}

- (void)sal_progress:(NSString *)line
{
    NSLog(@"[Sal4992] %@", line);
    dispatch_async(dispatch_get_main_queue(), ^{
        self.progressAlert.message = line.length > 240 ? [line substringToIndex:240] : line;
    });
}

- (void)sal_beginProgress:(NSString *)title
{
    self.progressAlert = [UIAlertController alertControllerWithTitle:title
                                                             message:@"…"
                                                      preferredStyle:UIAlertControllerStyleAlert];
    __weak typeof(self) weakSelf = self;
    [self.progressAlert addAction:[UIAlertAction actionWithTitle:SalText(@"Hide", @"إخفاء", @"隐藏")
                                                          style:UIAlertActionStyleCancel
                                                        handler:^(UIAlertAction *a) {
        weakSelf.progressAlert = nil;
    }]];
    [self presentViewController:self.progressAlert animated:YES completion:nil];
}

- (void)sal_finish:(NSString *)title message:(NSString *)message
{
    dispatch_async(dispatch_get_main_queue(), ^{
        UIAlertController *alert = self.progressAlert;
        self.progressAlert = nil;
        __weak typeof(self) weakSelf = self;
        void (^show)(void) = ^{ [weakSelf sal_alert:title message:message]; [weakSelf.tableView reloadData]; };
        if (alert.presentingViewController) {
            [alert dismissViewControllerAnimated:YES completion:show];
        } else {
            show();
        }
    });
}

- (void)sal_run:(NSString *)title block:(NSString *) (^)(void)block
{
    [self sal_beginProgress:title];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *result = block();
        [self sal_finish:title message:result ?: @"—"];
    });
}

#pragma mark - Actions

- (void)resetAttempts
{
    NSString *error = nil;
    BOOL ok = [SalTools resetTerminusAttempts:&error];
    [self sal_alert:SalText(@"Attempt counter", @"عدّاد المحاولات", @"尝试计数")
            message:ok ? SalText(@"Cleared.", @"تم التصفير.", @"已清零。")
                       : (error ?: @"—")];
    [self rebuild];
}

- (void)crashGuardInfo
{
    [SalTools setCrashGuardBlocked:NO];
    [self sal_alert:SalText(@"Crash-loop guard", @"حارس حلقة الانهيار", @"崩溃循环防护")
            message:SalText(@"Three launches inside two minutes stop auto-activation so the app cannot die in a loop. Clearing the state lets the next launch try again.",
                            @"ثلاث تشغيلات داخل دقيقتين توقف التفعيل التلقائي عشان ما يظل التطبيق يموت في حلقة. تصفير الحالة يخلي التشغيل الجاي يجرّب.",
                            @"两分钟内启动三次会停止自动激活，避免循环崩溃。清除状态后下次启动可重试。")];
    [self rebuild];
}

- (void)repairRegistrations
{
    [self sal_beginProgress:SalText(@"App registrations", @"تسجيلات التطبيقات", @"应用注册")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSError *error = nil;
        NSDictionary *result = nil;
        @try {
            result = [SalTools repairAppRegistrationsWithProgress:^(NSString *line) {
                [self sal_progress:line];
            } error:&error];
        } @catch (NSException *e) {
            error = [NSError errorWithDomain:@"Sal4992" code:9
                                    userInfo:@{NSLocalizedDescriptionKey: e.reason ?: @"exception"}];
        }
        NSString *message;
        if (result) {
            message = [NSString stringWithFormat:
                SalText(@"Bundles on disk: %@\nUnknown before: %@\nUnknown after: %@\nDatabase rebuilt: %@\nIcon cache cleared: %@",
                        @"الحزم على القرص: %@\nغير معروفة قبل: %@\nغير معروفة بعد: %@\nقاعدة البيانات أُعيد بناؤها: %@\nكاش الأيقونات تفريّغ: %@",
                        @"磁盘上的包：%@\n修复前未知：%@\n修复后未知：%@\n数据库重建：%@\n图标缓存清理：%@"),
                result[@"onDisk"], result[@"missingBefore"], result[@"missingAfter"],
                [result[@"rebuilt"] boolValue] ? SalText(@"yes", @"نعم", @"是") : SalText(@"no", @"لا", @"否"),
                [result[@"iconsCleared"] boolValue] ? SalText(@"yes", @"نعم", @"是") : SalText(@"no", @"لا", @"否")];
        } else {
            message = error.localizedDescription ?: @"—";
        }
        [self sal_finish:SalText(@"App registrations", @"تسجيلات التطبيقات", @"应用注册") message:message];
    });
}

#pragma mark Documents

- (void)pickIPA
{
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"]
                                                              inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)pickDylibs
{
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"]
                                                              inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)pickDeb
{
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"]
                                                              inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)pickBackupZip
{
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.data"]
                                                              inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)importProfile
{
    UIDocumentPickerViewController *picker =
        [[UIDocumentPickerViewController alloc] initWithDocumentTypes:@[@"public.json"]
                                                              inMode:UIDocumentPickerModeImport];
    picker.delegate = self;
    picker.allowsMultipleSelection = NO;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    if (urls.count == 0) return;
    NSMutableArray<NSURL *> *copied = [NSMutableArray array];
    NSString *importDir = [[SalTools workPath] stringByAppendingPathComponent:@"import"];
    [[NSFileManager defaultManager] createDirectoryAtPath:importDir withIntermediateDirectories:YES attributes:nil error:nil];
    for (NSURL *url in urls) {
        [url startAccessingSecurityScopedResource];
        NSString *dest = [importDir stringByAppendingPathComponent:url.lastPathComponent];
        [[NSFileManager defaultManager] removeItemAtPath:dest error:nil];
        [[NSFileManager defaultManager] copyItemAtPath:url.path toPath:dest error:nil];
        [url stopAccessingSecurityScopedResource];
        if ([[NSFileManager defaultManager] fileExistsAtPath:dest]) [copied addObject:[NSURL fileURLWithPath:dest]];
    }
    if (copied.count == 0) return;

    NSString *first = copied.firstObject.path;
    NSString *ext = first.pathExtension.lowercaseString;

    if ([ext isEqualToString:@"json"]) {
        NSString *error = nil;
        BOOL ok = [SalTools importProfileAtPath:first error:&error];
        [self sal_alert:SalText(@"Profile import", @"استيراد البروفايل", @"导入配置")
                message:ok ? SalText(@"Imported.", @"تم الاستيراد.", @"已导入。") : (error ?: @"—")];
        [self rebuild];
        return;
    }

    if ([ext isEqualToString:@"deb"]) {
        [self installDeb:first];
        return;
    }

    if ([ext isEqualToString:@"ipa"]) {
        self.pendingIPA = first;
        [self.pendingDylibs removeAllObjects];
        UIAlertController *ask = [UIAlertController alertControllerWithTitle:SalText(@"Inject libraries?", @"تحقن مكتبات؟", @"要注入库吗？")
                                                                    message:SalText(@"Pick .dylib files next, or skip to only repack.",
                                                                                    @"اختر ملفات dylib بعدها، أو تخطَّ لإعادة التحزيم فقط.",
                                                                                    @"接下来选择 .dylib 文件，或跳过后仅重新打包。")
                                                             preferredStyle:UIAlertControllerStyleAlert];
        __weak typeof(self) weakSelf = self;
        [ask addAction:[UIAlertAction actionWithTitle:SalText(@"Pick dylibs", @"اختر دايلبات", @"选择 dylib")
                                              style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [weakSelf pickDylibs];
        }]];
        [ask addAction:[UIAlertAction actionWithTitle:SalText(@"Repack only", @"إعادة تحزيم فقط", @"仅重新打包")
                                              style:UIAlertActionStyleDefault handler:^(UIAlertAction *a) {
            [weakSelf runRepack];
        }]];
        [ask addAction:[UIAlertAction actionWithTitle:SalText(@"Cancel", @"إلغاء", @"取消")
                                              style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:ask animated:YES completion:nil];
        return;
    }

    // A zip picked for restore.
    if ([ext isEqualToString:@"zip"]) {
        self.pickerMode = @"restore";
        self.pendingZip = first;
        [self rebuild];
        [self sal_alert:SalText(@"Restore", @"استعادة", @"恢复")
                message:SalText(@"Now pick the app to restore into.",
                                @"الآن اختر التطبيق اللي تبيه يستعيد.",
                                @"现在选择要恢复到的应用。")];
        return;
    }

    if (self.pendingIPA && [ext isEqualToString:@"dylib"]) {
        for (NSURL *u in copied) [self.pendingDylibs addObject:u.path];
        [self runRepack];
    }
}

- (void)runRepack
{
    NSString *ipa = self.pendingIPA;
    NSArray<NSString *> *dylibs = [self.pendingDylibs copy];
    if (!ipa) return;
    [self sal_beginProgress:SalText(@"Repack", @"إعادة التحزيم", @"重新打包")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        NSString *out = [SalTools repackIPAAtPath:ipa
                                           inject:dylibs
                                         bundleID:nil
                                         progress:^(NSString *line) { [self sal_progress:line]; }
                                            error:&error];
        dispatch_async(dispatch_get_main_queue(), ^{
            self.pendingIPA = nil;
            [self.pendingDylibs removeAllObjects];
        });
        if (out) {
            [self sal_finish:SalText(@"Repack", @"إعادة التحزيم", @"重新打包")
                     message:[NSString stringWithFormat:SalText(@"Saved: %@", @"حُفظ: %@", @"已保存：%@"), out.lastPathComponent]];
            dispatch_async(dispatch_get_main_queue(), ^{ [self sharePath:out]; });
        } else {
            [self sal_finish:SalText(@"Repack", @"إعادة التحزيم", @"重新打包") message:error ?: @"—"];
        }
    });
}

- (void)decryptApp:(NSDictionary *)app
{
    [self sal_beginProgress:SalText(@"Decrypt", @"فك التشفير", @"解密")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        NSString *ipa = app_decrypt_make_ipa(app, NO, nil,
            ^(NSString *step, double fraction) { [self sal_progress:step]; }, &error);
        if (!ipa) {
            [self sal_finish:SalText(@"Decrypt", @"فك التشفير", @"解密") message:error ?: @"—"];
            return;
        }
        NSString *out = [SalTools repackIPAAtPath:ipa inject:@[] bundleID:nil
                                         progress:^(NSString *line) { [self sal_progress:line]; }
                                            error:&error];
        if (out) {
            [self sal_finish:SalText(@"Decrypt", @"فك التشفير", @"解密")
                     message:[NSString stringWithFormat:SalText(@"Saved: %@", @"حُفظ: %@", @"已保存：%@"), out.lastPathComponent]];
            dispatch_async(dispatch_get_main_queue(), ^{ [self sharePath:out]; });
        } else {
            [self sal_finish:SalText(@"Decrypt", @"فك التشفير", @"解密") message:error ?: (ipa ?: @"—")];
        }
    });
}

- (void)installDeb:(NSString *)path
{
    [self sal_beginProgress:SalText(@"Debian package", @"حزمة دبيان", @"Debian 包")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        NSDictionary *record = [SalTools installDebAtPath:path runScripts:NO
                                                 progress:^(NSString *line) { [self sal_progress:line]; }
                                                    error:&error];
        NSString *message;
        if (record) {
            message = [NSString stringWithFormat:SalText(@"%@ %@\n%lu files → %@",
                @"%@ %@\n%lu ملف → %@", @"%@ %@\n%lu 个文件 → %@"),
                record[@"package"], record[@"version"],
                (unsigned long)[record[@"files"] unsignedIntegerValue], record[@"root"]];
        } else {
            message = error ?: @"—";
        }
        [self sal_finish:SalText(@"Debian package", @"حزمة دبيان", @"Debian 包") message:message];
    });
}

- (void)backupContainer:(NSDictionary *)container
{
    NSString *root = container[@"path"];
    NSString *name = [NSString stringWithFormat:@"%@-%@.zip",
                      [container[@"identifier"] stringByReplacingOccurrencesOfString:@"/" withString:@"_"],
                      @"backup"];
    NSString *zip = [[[SalTools workPath] stringByAppendingPathComponent:@"backups"]
                     stringByAppendingPathComponent:name];
    [[NSFileManager defaultManager] createDirectoryAtPath:[zip stringByDeletingLastPathComponent]
                             withIntermediateDirectories:YES attributes:nil error:nil];
    [self sal_beginProgress:SalText(@"Backup", @"نسخ احتياطي", @"备份")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        BOOL ok = [SalTools backupContainerAtPath:root to:zip
                                        progress:^(NSString *line) { [self sal_progress:line]; }
                                           error:&error];
        if (ok) {
            [self sal_finish:SalText(@"Backup", @"نسخ احتياطي", @"备份")
                     message:[NSString stringWithFormat:SalText(@"Saved: %@", @"حُفظ: %@", @"已保存：%@"), name]];
            dispatch_async(dispatch_get_main_queue(), ^{ [self sharePath:zip]; });
        } else {
            [self sal_finish:SalText(@"Backup", @"نسخ احتياطي", @"备份") message:error ?: @"—"];
        }
    });
}

- (void)restoreInto:(NSDictionary *)container
{
    NSString *zip = self.pendingZip;
    NSString *root = container[@"path"];
    if (!zip) { self.pickerMode = nil; [self rebuild]; return; }
    [self sal_beginProgress:SalText(@"Restore", @"استعادة", @"恢复")];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        NSString *error = nil;
        BOOL ok = [SalTools restoreContainerFromZip:zip toPath:root error:&error];
        NSString *message = ok ? SalText(@"Restored. Reopen the app.", @"تمت الاستعادة. افتح التطبيق من جديد.",
                                         @"已恢复。请重新打开该应用。")
                               : (error ?: @"—");
        dispatch_async(dispatch_get_main_queue(), ^{
            self.pendingZip = nil;
            self.pickerMode = nil;
        });
        [self sal_finish:SalText(@"Restore", @"استعادة", @"恢复") message:message];
    });
}

- (void)showProfiles
{
    NSMutableString *text = [NSMutableString string];
    for (NSDictionary *p in [SalTools profileReport]) {
        [text appendFormat:@"%@ %@/%@%@\n", [p[@"current"] boolValue] ? @"✓" : @"·",
                           p[@"machine"], p[@"build"], [p[@"source"] isEqualToString:@"bundle"] ? @"" : @" (imported)"];
    }
    if (text.length == 0) text = [SalText(@"None bundled.", @"ما فيه شيء مدمج.", @"没有内置配置。") mutableCopy];
    [self sal_alert:SalText(@"Profiles", @"البروفايلات", @"配置") message:text];
}

- (void)exportProfiles
{
    [self sal_run:SalText(@"Export", @"تصدير", @"导出") block:^NSString *{
        NSString *dir = [[SalTools workPath] stringByAppendingPathComponent:@"profiles-export"];
        NSString *error = nil;
        NSString *count = [SalTools exportProfilesToDirectory:dir error:&error];
        if (!count) return error ?: @"—";
        dispatch_async(dispatch_get_main_queue(), ^{ [self sharePath:dir]; });
        return [NSString stringWithFormat:SalText(@"%@ profiles exported.", @"تم تصدير %@ بروفايل.", @"已导出 %@ 个配置。"), count];
    }];
}

- (void)exportEntitlements
{
    [self sal_run:SalText(@"Entitlements", @"الاستحقاقات", @"权限") block:^NSString *{
        NSString *error = nil;
        NSString *path = [SalTools writeEntitlementsPlistToDirectory:[SalTools workPath] error:&error];
        if (!path) return error ?: @"—";
        dispatch_async(dispatch_get_main_queue(), ^{ [self sharePath:path]; });
        return SalText(@"Written. Import it in ESign → entitlements, then sign.",
                       @"تم الكتابة. استورده في ESign ← الاستحقاقات ثم وقّع.",
                       @"已写入。在 ESign 的权限处导入后再签名。");
    }];
}

- (void)sharePath:(NSString *)path
{
    if (!path.length || ![[NSFileManager defaultManager] fileExistsAtPath:path]) return;
    UIActivityViewController *share =
        [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:path]]
                                          applicationActivities:nil];
    share.popoverPresentationController.sourceView = self.view;
    share.popoverPresentationController.sourceRect = self.view.bounds;
    [self presentViewController:share animated:YES completion:nil];
}

#pragma mark - Honest gates

- (void)explainInAppInstall
{
    [self sal_alert:SalText(@"Installing without a signature", @"التثبيت بدون توقيع", @"免签名安装")
            message:SalText(@"On iOS 27.2.1 an app must be inside the trust cache before it can run: the kernel checks the code pages (TXM) and installd refuses untrusted bundles. The kernel read/write this tool has does not reach that check, so an in-app installer would only pretend to work.\n\nWhat works today: inject here, then sign with ESign and install. That path is unchanged and honest.",
                            @"على ٢٧.٢.١ التطبيق لازم يكون داخل قائمة الثقة قبل ما يشتغل: الكيرنل يفحص صفحات الكود (TXM) وinstalld يرفض الحزم غير الموثوقة. القراءة/الكتابة اللي عندنا ما توصل لهذا الفحص، فأي مثبّت داخل التطبيق بيكون تمثيل مو شغل حقيقي.\n\nاللي ينفع فعلاً: احقن هنا، وبعدها وقّع بـESign وثبّت. هذا المسار شغّال وما فيه كذب.",
                            @"在 27.2.1 上，应用必须先进入信任缓存才能运行：内核校验代码页（TXM），installd 拒绝不受信任的包。本工具的内核读写触及不到这道校验，所以内置安装器只会是假装的。\n\n现实可行的做法：在这里注入，然后用 ESign 签名安装。这条路一直是通的。")];
}

- (void)explainSessionInjection
{
    [self sal_alert:SalText(@"Injecting into a running app", @"الحقن في تطبيق شغّال", @"注入到运行中的应用")
            message:SalText(@"A running app only loads an extra library when its code-signing flags allow it. Flipping those flags means writing cs_blob / p_csflags, and this build has no verified offsets for those structures on 27.2.1 — guessing them panics the phone.\n\nSo this button is off on purpose. The repack path above does the same job statically: the library is inside the bundle, which is what a signed install expects.",
                            @"التطبيق الشغّال ما يحمّل مكتبة إضافية إلا إذا أعلام التوقيع تسمح. تعديلها يعني كتابة cs_blob / p_csflags، وهذا البناء ما عنده إزاحات متحقّقة لهذي البنى على ٢٧.٢.١ — والتخمين يسبّب panic.\n\nعشان كذا الزر مقفول بقصد. مسار إعادة التحزيم فوق يسوي نفس الشغل بشكل ثابت: المكتبة تصير داخل الحزمة، وهذا اللي يتوقعه التثبيت الموقّع.",
                            @"运行中的应用只有在代码签名标志允许时才会加载额外库。修改这些标志要写 cs_blob / p_csflags，而本构建在 27.2.1 上没有这些结构的已验证偏移——猜偏移会导致手机 panic。\n\n所以这个按钮是有意关闭的。上面的重打包路径能静态完成同样的事：库就在包里，这正是签名安装所期望的。")];
}

- (void)explainEntitlements
{
    [self sal_alert:SalText(@"Runtime entitlements", @"الاستحقاقات وقت التشغيل", @"运行时权限")
            message:SalText(@"Editing your own entitlements while the app runs touches the signed blob and the AMFI slot; both offsets are unverified on 27.2.1, so it is refused rather than risk a panic.\n\nUse the plist above at signing time: that is the supported way to hand the app extra entitlements.",
                            @"تعديل استحقاقاتك والتطبيق شغّال يلمس البلوب الموقّع وخانة AMFI؛ الإزاحتان غير متحقّقتين على ٢٧.٢.١، فمرفوض بدل المخاطرة بـpanic.\n\nاستخدم الملف فوق وقت التوقيع: هذي الطريقة المدعومة لإعطاء التطبيق استحقاقات إضافية.",
                            @"运行时修改自身权限会碰到已签名 blob 与 AMFI 槽位；两者在 27.2.1 的偏移均未验证，因此拒绝执行而不是冒 panic 风险。\n\n请在上面的签名阶段使用该 plist，那是受支持的方式。")];
}

@end

UIViewController *sal_tools_make_view_controller(void)
{
    SalToolsViewController *vc = [[SalToolsViewController alloc] init];
    UINavigationController *nav = [[UINavigationController alloc] initWithRootViewController:vc];
    nav.modalPresentationStyle = UIModalPresentationFullScreen;
    return nav;
}
