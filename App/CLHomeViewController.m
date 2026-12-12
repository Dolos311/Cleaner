//
//  CLHomeViewController.m
//  Cleaner v2 — Home, 1:1 replica of KernelSU v3.2.5 (Miuix) home.
//  Layout (reference screenshot docs/kernelsu-old-home-reference.jpg and
//  HomeMiuix.kt StatusCard in the local KernelSU clone): light-grey
//  background, huge bold title, light-green status card left (#DFFAE4,
//  title 22pt semibold + mode 15pt + version 15pt) + two white mini cards
//  right, one white info card, standard UITabBarController (iOS 26 native
//  Liquid Glass, owned by CLTabBarController since v2.1). The check is
//  Icons.Rounded.CheckCircleOutline: a HOLLOW thick ring + thick check,
//  #36D167, 110pt, anchored at the green card's bottom-right corner
//  offset (+27 right / +31 down).
//  THE KEY POINT (v2.4, user 2026-11-10 20:00, verified against the KSU
//  source + a zoomed crop of the original): the icon is NOT a complete
//  circle. It sits INSIDE the Card, offset so 27dp of its width and 31dp
//  of its height stick out past the card's right and bottom edges — and
//  the Card CLIPS its content, so the ring is cut clean at the card's
//  right and bottom edges: only ~3/4 of the arc + the check are drawn.
//  Our v2.0–v2.3 CLCheckBadgeView did the opposite: a complete ring with
//  clipsToBounds = NO, dangling outside the card — which is why it always
//  looked floating and fake. The fix is the KSU way: clipsToBounds = YES
//  on the status card, badge keeps 110pt / +27 / +31, the card cuts it.
//  Because the badge is clipped, it can never touch the white cards —
//  so the +90pt extra green-card height (v2.3) is gone: the green card
//  is exactly as tall as the right column (KSU's Row uses
//  height(IntrinsicSize.Min); measured on the reference: green 543x578,
//  right column 549x574, ratio ~1.007 ≈ 1:1, widths ~50/50). The tall
//  empty green slab the user complained about ("这里长出来这么多") is
//  gone at the root. The test file encodes this layout math.
//  (Design history, 2026-11-10: the 19:17 full-width rectangle and the
//  19:20 white-card variants were both rejected by the user; the final
//  direction, 19:28, is this 1:1 KSU home.)
//  No emoji anywhere; SF Symbols only.
//

#import "CLHomeViewController.h"
#import "CLCache.h"
#import "CLGrant.h"
#import "CLSettingsViewController.h"
#import "CLLogViewController.h"
#import "CLUI.h"
#import <sys/sysctl.h>

// Check badge, drawn (v2.3): KernelSU's Icons.Rounded.CheckCircleOutline —
// a HOLLOW thick ring + thick check, both #36D167, on the card's green.
// Not a filled circle (the user rejected the white-card variant's solid
// badge) and not an SF Symbol (checkmark.circle is a thin ring).
@interface CLCheckBadgeView : UIView
@end

@implementation CLCheckBadgeView

- (instancetype)init
{
    self = [super init];
    if (self) self.backgroundColor = UIColor.clearColor;
    return self;
}

- (void)drawRect:(CGRect)rect
{
    CGFloat s = MIN(rect.size.width, rect.size.height);
    UIColor *green = [UIColor colorWithRed:0x36 / 255.0 green:0xD1 / 255.0 blue:0x67 / 255.0 alpha:1];
    CGFloat w = s * 0.11;  // ~12pt stroke, like the Rounded outline icon
    [green setStroke];
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectInset(CGRectMake(0, 0, s, s), w / 2, w / 2)];
    ring.lineWidth = w;
    [ring stroke];
    UIBezierPath *check = [UIBezierPath new];
    [check moveToPoint:CGPointMake(s * 0.28, s * 0.53)];
    [check addLineToPoint:CGPointMake(s * 0.44, s * 0.69)];
    [check addLineToPoint:CGPointMake(s * 0.74, s * 0.34)];
    check.lineWidth = w;
    check.lineCapStyle = kCGLineCapRound;
    check.lineJoinStyle = kCGLineJoinRound;
    [check stroke];
}

@end

static NSString *cl_device_model(void)
{
    size_t size = 0;
    sysctlbyname("hw.machine", NULL, &size, NULL, 0);
    if (size == 0) return @"iPhone";
    char *machine = malloc(size);
    sysctlbyname("hw.machine", machine, &size, NULL, 0);
    NSString *identifier = [NSString stringWithUTF8String:machine];
    free(machine);
    // iPhone 17 family (iPhone18,x), verified against Apple's device codes
    // (Lirum Labs / theiphonewiki, 2026-11-10). v2.0–v2.2 had 18,1/18,2/18,3
    // swapped (18,1→"iPhone 17", 18,2→"iPhone 17 Pro", 18,3→"iPhone 17 Pro
    // Max"), so the info card showed the wrong model on the user's phone
    // (it reports iPhone18,3 = iPhone 17, not Pro Max). Anything else falls
    // back to the raw id.
    NSDictionary *known = @{
        @"iPhone18,1": @"iPhone 17 Pro",
        @"iPhone18,2": @"iPhone 17 Pro Max",
        @"iPhone18,3": @"iPhone 17",
        @"iPhone18,4": @"iPhone Air",
        @"iPhone18,5": @"iPhone 17e",
    };
    return known[identifier] ?: identifier ?: @"iPhone";
}

static BOOL cl_system_supported(void)
{
    NSArray<NSString *> *parts = [UIDevice.currentDevice.systemVersion componentsSeparatedByString:@"."];
    NSInteger major = parts.count > 0 ? parts[0].integerValue : 0;
    NSInteger minor = parts.count > 1 ? parts[1].integerValue : 0;
    NSInteger patch = parts.count > 2 ? parts[2].integerValue : 0;
    if (major == 26) return minor < 7 || (minor == 7 && patch <= 2);
    if (major == 27) return minor <= 3;
    return NO;
}

// Home status: four user-visible states. Checking is transient — the grant
// probe runs once per launch on a background queue.
typedef NS_ENUM(NSInteger, CLHomeState) {
    CLHomeStateChecking,
    CLHomeStateAuthorized,
    CLHomeStateRestricted,
    CLHomeStateUnauthorized,
    CLHomeStatePatched,
    CLHomeStateUnsupported,
};

@interface CLHomeViewController ()
@property (nonatomic, strong) UIScrollView *scrollView;
@property (nonatomic, strong) UIView *warningCard;
@property (nonatomic, strong) UILabel *warningLabel;
@property (nonatomic, strong) UIView *statusCard;
@property (nonatomic, strong) UILabel *statusTitleLabel;
@property (nonatomic, strong) UILabel *statusModeLabel;
@property (nonatomic, strong) UILabel *statusVersionLabel;
// The 110pt hollow green check (authorized state only, overflowing the
// card's bottom-right corner) and the SF Symbol icon for the other states
// (88pt, inside the card). Only one is visible at a time.
@property (nonatomic, strong) CLCheckBadgeView *checkBadgeView;
@property (nonatomic, strong) UIImageView *statusIconView;
@property (nonatomic, strong) UILabel *appCountLabel;
@property (nonatomic, strong) UILabel *reclaimableLabel;
@property (nonatomic, strong) UILabel *groupStatusValueLabel;
@property (nonatomic, strong) UILabel *sandboxBackendValueLabel;
@property (nonatomic, strong) CLCacheScanner *scanner;
@property (nonatomic) BOOL didStartScan;
@property (nonatomic) CLHomeState state;
@property (nonatomic) BOOL probeStarted;
@property (nonatomic) BOOL probeDone;
@property (nonatomic) BOOL probeRestricted;
@end

@implementation CLHomeViewController

- (void)openLogs
{
    CLLogViewController *logs = [CLLogViewController new];
    logs.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:logs animated:YES];
}

- (void)openSettings
{
    CLSettingsViewController *settings = [CLSettingsViewController new];
    settings.hidesBottomBarWhenPushed = YES;
    [self.navigationController pushViewController:settings animated:YES];
}

- (UIBarButtonItem *)combinedRightBarItem
{
    UIButton *logBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [logBtn setImage:[UIImage systemImageNamed:@"doc.text"] forState:UIControlStateNormal];
    logBtn.accessibilityLabel = @"日志";
    [logBtn addTarget:self action:@selector(openLogs) forControlEvents:UIControlEventTouchUpInside];
    logBtn.translatesAutoresizingMaskIntoConstraints = NO;

    UIView *sep = [UIView new];
    sep.backgroundColor = [UIColor.separatorColor colorWithAlphaComponent:0.45];
    sep.translatesAutoresizingMaskIntoConstraints = NO;

    UIButton *setBtn = [UIButton buttonWithType:UIButtonTypeSystem];
    [setBtn setImage:[UIImage systemImageNamed:@"gearshape"] forState:UIControlStateNormal];
    setBtn.accessibilityLabel = @"设置";
    [setBtn addTarget:self action:@selector(openSettings) forControlEvents:UIControlEventTouchUpInside];
    setBtn.translatesAutoresizingMaskIntoConstraints = NO;

    UIStackView *pill = [[UIStackView alloc] initWithArrangedSubviews:@[logBtn, sep, setBtn]];
    pill.axis = UILayoutConstraintAxisHorizontal;
    pill.alignment = UIStackViewAlignmentCenter;
    pill.spacing = 2;
    pill.layoutMargins = UIEdgeInsetsMake(0, 4, 0, 4);
    pill.layoutMarginsRelativeArrangement = YES;
    pill.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [logBtn.widthAnchor constraintEqualToConstant:34],
        [logBtn.heightAnchor constraintEqualToConstant:34],
        [sep.widthAnchor constraintEqualToConstant:1],
        [sep.heightAnchor constraintEqualToConstant:16],
        [setBtn.widthAnchor constraintEqualToConstant:34],
        [setBtn.heightAnchor constraintEqualToConstant:34],
    ]];
    return [[UIBarButtonItem alloc] initWithCustomView:pill];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;
    self.navigationItem.rightBarButtonItem = [self combinedRightBarItem];
    [self buildUI];
    [self refreshFromStore];
    [[NSNotificationCenter defaultCenter] addObserver:self selector:@selector(refreshFromStore)
                                                 name:CLCacheStoreDidUpdateNotification object:nil];
}

- (void)dealloc
{
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (!self.didStartScan) {
        self.didStartScan = YES;
        [self ensureScan];
    }
    [self refreshStatus];
}

#pragma mark - Data

- (void)ensureScan
{
    CLCacheStore *store = [CLCacheStore shared];
    if (store.lastScanFinished > 0 || store.scanning) return;
    if (!self.scanner) self.scanner = [CLCacheScanner new];
    store.scanning = YES;
    [self.scanner startWithProgress:nil completion:^(NSArray<CLCacheItem *> *items, BOOL limited, NSString *__unused note, BOOL cancelled, NSUInteger totalApps) {
        if (cancelled) {
            // The Home scan was superseded (e.g. the Cleaner page started
            // its own). Do not touch the store; the other scan owns it now.
            [CLCacheStore shared].scanning = NO;
            return;
        }
        [[CLCacheStore shared] updateWithItems:items limited:limited totalApps:totalApps];
    }];
}

- (void)refreshFromStore
{
    // The store posts its notification off the main thread (scan completion).
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self refreshFromStore]; });
        return;
    }
    CLCacheStore *store = [CLCacheStore shared];
    // totalAppCount (v2.4), NOT appCount: appCount drops apps under 64 KB,
    // so after a clean it fell to 0 — the v2.3 bug. totalAppCount is the
    // count of DISTINCT APPS actually measured (Application containers
    // only — v2.3 counted every container including ~1100 PluginKitPlugin
    // extensions and showed 1226), independent of cache size.
    NSString *nextApps = store.lastScanFinished > 0
        ? [NSString stringWithFormat:@"%lu", (unsigned long)store.totalAppCount] : @"–";
    NSString *nextBytes = store.lastScanFinished > 0
        ? cl_size_text(store.totalBytes) : @"–";
    if (![self.appCountLabel.text isEqualToString:nextApps]) {
        [UIView transitionWithView:self.appCountLabel duration:0.22
                           options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            self.appCountLabel.text = nextApps;
        } completion:nil];
    }
    if (![self.reclaimableLabel.text isEqualToString:nextBytes]) {
        [UIView transitionWithView:self.reclaimableLabel duration:0.22
                           options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            self.reclaimableLabel.text = nextBytes;
        } completion:nil];
    }
    [self.scrollView.refreshControl endRefreshing];
}

// The grant probe: verify worse_query sandbox grant.
// extension? Ask for one on our own container (always grantable when the
// mechanism works). Runs once per launch, off the main thread.
- (void)runGrantProbe
{
    if (self.probeStarted) return;
    self.probeStarted = YES;
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^{
        BOOL ok = cl_grant([NSHomeDirectory() stringByResolvingSymlinksInPath]);
        dispatch_async(dispatch_get_main_queue(), ^{
            self.probeRestricted = !ok;
            self.probeDone = YES;
            [self refreshStatus];
        });
    });
}

- (UIColor *)cardColorLight:(uint32_t)light dark:(uint32_t)dark
{
    return [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        uint32_t rgb = traits.userInterfaceStyle == UIUserInterfaceStyleDark ? dark : light;
        return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                               green:((rgb >> 8) & 0xFF) / 255.0
                                blue:(rgb & 0xFF) / 255.0 alpha:1];
    }];
}

- (void)refreshStatus
{
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"2.0";
    BOOL supported = cl_system_supported();
    BOOL hasGroup = cl_app_group() != nil;
    CLHomeState previousState = self.state;
    if (!supported) {
        self.state = CLHomeStateUnsupported;
    } else if (!hasGroup) {
        self.state = CLHomeStateUnauthorized;
    } else if (cl_worse_query_patched()) {
        self.state = CLHomeStatePatched;
    } else if (!self.probeDone) {
        self.state = CLHomeStateChecking;
        [self runGrantProbe];
    } else {
        self.state = self.probeRestricted ? CLHomeStateRestricted : CLHomeStateAuthorized;
    }

    // Authorized: KSU's light-green card (#DFFAE4), black texts, hollow
    // green check badge overflowing the corner. The other states keep v2's
    // amber/red/grey cards with a plain SF Symbol icon inside the card
    // (no overflow).
    switch (self.state) {
        case CLHomeStateAuthorized:
            self.statusCard.backgroundColor = [self cardColorLight:0xDFFAE4 dark:0x1A3825];
            self.statusTitleLabel.text = @"已授权";
            self.statusTitleLabel.textColor = UIColor.labelColor;
            self.statusModeLabel.text = @"worse_query 沙盒模式";
            self.statusModeLabel.textColor = UIColor.labelColor;
            self.statusVersionLabel.textColor = UIColor.labelColor;
            self.checkBadgeView.hidden = NO;
            self.statusIconView.hidden = YES;
            self.warningCard.hidden = YES;
            break;
        case CLHomeStateRestricted:
            self.statusCard.backgroundColor = [self cardColorLight:0xFFF3D6 dark:0x3A2E12];
            self.statusTitleLabel.text = @"受限";
            self.statusTitleLabel.textColor = UIColor.labelColor;
            self.statusModeLabel.text = @"沙盒授权不完整";
            self.statusModeLabel.textColor = UIColor.labelColor;
            self.statusVersionLabel.textColor = UIColor.labelColor;
            self.checkBadgeView.hidden = YES;
            self.statusIconView.hidden = NO;
            self.statusIconView.image = [UIImage systemImageNamed:@"exclamationmark.triangle.fill"];
            self.statusIconView.tintColor = UIColor.systemOrangeColor;
            self.warningCard.backgroundColor = [self cardColorLight:0xFFF3D6 dark:0x3A2E12];
            self.warningLabel.text = @"沙盒授权探针失败，扫描和清理可能受限。请检查 App Group 或查看日志。";
            self.warningCard.hidden = NO;
            break;
        case CLHomeStateUnauthorized:
            self.statusCard.backgroundColor = [self cardColorLight:0xF9DEDC dark:0x5C1A1A];
            self.statusTitleLabel.text = @"未授权";
            self.statusTitleLabel.textColor = UIColor.labelColor;
            self.statusModeLabel.text = @"未获得 App Group";
            self.statusModeLabel.textColor = UIColor.labelColor;
            self.statusVersionLabel.textColor = UIColor.labelColor;
            self.checkBadgeView.hidden = YES;
            self.statusIconView.hidden = NO;
            self.statusIconView.image = [UIImage systemImageNamed:@"exclamationmark.triangle.fill"];
            self.statusIconView.tintColor = UIColor.systemRedColor;
            self.warningCard.backgroundColor = [self cardColorLight:0xF9DEDC dark:0x5C1A1A];
            self.warningLabel.text = @"未获得 App Group 权限，请用保留 App Group 的方式重新签名安装。";
            self.warningCard.hidden = NO;
            break;
        case CLHomeStatePatched:
            self.statusCard.backgroundColor = [self cardColorLight:0xF9DEDC dark:0x5C1A1A];
            self.statusTitleLabel.text = @"已修补";
            self.statusTitleLabel.textColor = UIColor.labelColor;
            self.statusModeLabel.text = @"系统已修补漏洞";
            self.statusModeLabel.textColor = UIColor.labelColor;
            self.statusVersionLabel.textColor = UIColor.labelColor;
            self.checkBadgeView.hidden = YES;
            self.statusIconView.hidden = NO;
            self.statusIconView.image = [UIImage systemImageNamed:@"xmark.octagon.fill"];
            self.statusIconView.tintColor = UIColor.systemRedColor;
            self.warningCard.backgroundColor = [self cardColorLight:0xF9DEDC dark:0x5C1A1A];
            self.warningLabel.text = @"当前系统构建已修补 worse_query（iOS 27.3 beta 2 起）。";
            self.warningCard.hidden = NO;
            break;
        case CLHomeStateUnsupported:
            self.statusCard.backgroundColor = [self cardColorLight:0xF9DEDC dark:0x5C1A1A];
            self.statusTitleLabel.text = @"不支持";
            self.statusTitleLabel.textColor = UIColor.labelColor;
            self.statusModeLabel.text = @"当前系统不受支持";
            self.statusModeLabel.textColor = UIColor.labelColor;
            self.statusVersionLabel.textColor = UIColor.labelColor;
            self.checkBadgeView.hidden = YES;
            self.statusIconView.hidden = NO;
            self.statusIconView.image = [UIImage systemImageNamed:@"xmark.octagon.fill"];
            self.statusIconView.tintColor = UIColor.systemRedColor;
            self.warningCard.backgroundColor = [self cardColorLight:0xF9DEDC dark:0x5C1A1A];
            self.warningLabel.text = @"当前系统版本不在支持范围内（iOS 26.0–26.7.2 / 27.0–27.3 beta 1）。";
            self.warningCard.hidden = NO;
            break;
        case CLHomeStateChecking:
            self.statusCard.backgroundColor = UIColor.systemGray5Color;
            self.statusTitleLabel.text = @"正在检查…";
            self.statusTitleLabel.textColor = UIColor.labelColor;
            self.statusModeLabel.text = @"正在确认沙盒授权…";
            self.statusModeLabel.textColor = UIColor.labelColor;
            self.statusVersionLabel.textColor = UIColor.labelColor;
            self.checkBadgeView.hidden = YES;
            self.statusIconView.hidden = NO;
            self.statusIconView.image = [UIImage systemImageNamed:@"hourglass"];
            self.statusIconView.tintColor = UIColor.secondaryLabelColor;
            self.warningCard.hidden = YES;
            break;
    }
    self.statusVersionLabel.text = [NSString stringWithFormat:@"版本：%@", version];
    self.groupStatusValueLabel.text = !hasGroup ? @"未授权"
        : (self.state == CLHomeStateChecking ? @"检查中…"
        : (self.state == CLHomeStateRestricted ? @"受限"
        : (self.state == CLHomeStatePatched ? @"已修补" : @"正常")));
    if (self.sandboxBackendValueLabel) {
        self.sandboxBackendValueLabel.text = self.state == CLHomeStatePatched ? @"已修补" : @"worse_query";
    }
    // v2.6: the status card fades in on a state change (system animation
    // only) instead of snapping to the new colour/text — but only when
    // the view is actually on screen (no fade on the first load, when
    // there is no window yet to fade in).
    if (previousState != self.state && self.view.window) {
        self.statusCard.alpha = 0;
        [UIView animateWithDuration:0.3 animations:^{ self.statusCard.alpha = 1; }];
    }
}

#pragma mark - Actions

// Pull-to-refresh rescan (the v2.0/v2.1 power button did this and nothing
// else, so it was deleted in v2.2). Same work as the old power menu: forget
// the shared scan + name database, re-run the grant probe, rescan.
- (void)userRefresh
{
    [[CLCacheStore shared] invalidateScan];
    self.didStartScan = NO;
    self.probeStarted = NO;
    self.probeDone = NO;
    self.probeRestricted = NO;
    [self refreshStatus];
    [self ensureScan];
    // The spinner stays until the scan reports back: refreshFromStore ends
    // it when the store updates (ending it here would hide it the moment
    // the scan starts).
}

- (void)statusCardTapped
{
    [UIView animateWithDuration:0.10 animations:^{
        self.statusCard.transform = CGAffineTransformMakeScale(0.97, 0.97);
    } completion:^(BOOL __unused finished) {
        [UIView animateWithDuration:0.22 delay:0 usingSpringWithDamping:0.68 initialSpringVelocity:0.4
                            options:0 animations:^{
            self.statusCard.transform = CGAffineTransformIdentity;
        } completion:nil];
    }];
    switch (self.state) {
        case CLHomeStateAuthorized:
        case CLHomeStateRestricted:
            // Restricted may still partly work; the Cleaner page shows what
            // actually fails. Authorized goes straight in.
            if (self.goToClean) self.goToClean();
            break;
        case CLHomeStateChecking:
            // Probe in flight; ignore the tap until the state is known.
            break;
        case CLHomeStateUnauthorized:
        case CLHomeStatePatched:
        case CLHomeStateUnsupported: {
            NSString *title = self.state == CLHomeStateUnauthorized
                ? @"未获得 App Group 权限"
                : (self.state == CLHomeStatePatched ? @"系统已修补漏洞" : @"当前系统不受支持");
            NSString *message = self.state == CLHomeStateUnauthorized
                ? @"Cleaner 需要 App Group 授权才能访问其它应用的容器。仍可前往清理页查看，但扫描可能受限。"
                : (self.state == CLHomeStatePatched
                    ? @"当前系统构建已修补 worse_query（iOS 27.3 beta 2 起）。仍可前往清理页查看，但扫描可能受限。"
                    : @"当前系统版本不在支持范围内（iOS 26.0–26.7.2 / 27.0–27.3 beta 1）。仍可前往清理页查看，但扫描可能受限。");
            UIAlertController *alert = [UIAlertController alertControllerWithTitle:title message:message
                                                                    preferredStyle:UIAlertControllerStyleAlert];
            [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
            __weak typeof(self) weakSelf = self;
            [alert addAction:[UIAlertAction actionWithTitle:@"去清理" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
                if (weakSelf.goToClean) weakSelf.goToClean();
            }]];
            [self presentViewController:alert animated:YES completion:nil];
            break;
        }
    }
}

#pragma mark - UI

- (UILabel *)makeLabel:(NSString *)text font:(UIFont *)font color:(UIColor *)color
{
    UILabel *label = [UILabel new];
    label.text = text;
    label.font = font;
    label.textColor = color;
    return label;
}

- (UIView *)makeMiniCardWithTitle:(NSString *)title valueLabel:(UILabel *)valueLabel
{
    UIView *card = [UIView new];
    card.backgroundColor = UIColor.systemBackgroundColor;
    card.layer.cornerRadius = 28;
    UILabel *titleLabel = [self makeLabel:title font:[UIFont systemFontOfSize:16 weight:UIFontWeightRegular]
                                    color:UIColor.secondaryLabelColor];
    valueLabel.font = [UIFont systemFontOfSize:36 weight:UIFontWeightBold];
    valueLabel.textColor = UIColor.labelColor;
    valueLabel.adjustsFontSizeToFitWidth = YES;
    valueLabel.minimumScaleFactor = 0.6;
    UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[titleLabel, valueLabel]];
    stack.axis = UILayoutConstraintAxisVertical;
    stack.spacing = 2;
    stack.translatesAutoresizingMaskIntoConstraints = NO;
    [card addSubview:stack];
    [NSLayoutConstraint activateConstraints:@[
        [stack.leadingAnchor constraintEqualToAnchor:card.leadingAnchor constant:16],
        [stack.trailingAnchor constraintEqualToAnchor:card.trailingAnchor constant:-16],
        [stack.topAnchor constraintEqualToAnchor:card.topAnchor constant:14],
        [stack.bottomAnchor constraintEqualToAnchor:card.bottomAnchor constant:-14],
    ]];
    return card;
}

- (UIView *)makeInfoRowWithIcon:(NSString *)icon title:(NSString *)title valueLabel:(UILabel *)valueLabel
{
    UIImageView *iconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:icon]];
    iconView.tintColor = UIColor.labelColor;
    iconView.contentMode = UIViewContentModeScaleAspectFit;
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    [NSLayoutConstraint activateConstraints:@[
        [iconView.widthAnchor constraintEqualToConstant:24],
        [iconView.heightAnchor constraintEqualToConstant:24],
    ]];
    UILabel *titleLabel = [self makeLabel:title font:[UIFont systemFontOfSize:17 weight:UIFontWeightSemibold]
                                    color:UIColor.labelColor];
    valueLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightRegular];
    valueLabel.textColor = UIColor.secondaryLabelColor;
    valueLabel.numberOfLines = 0;
    UIStackView *texts = [[UIStackView alloc] initWithArrangedSubviews:@[titleLabel, valueLabel]];
    texts.axis = UILayoutConstraintAxisVertical;
    texts.spacing = 2;
    UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:@[iconView, texts]];
    row.axis = UILayoutConstraintAxisHorizontal;
    row.spacing = 12;
    row.alignment = UIStackViewAlignmentCenter;
    return row;
}

- (void)buildUI
{
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    scroll.showsVerticalScrollIndicator = NO;
    [self.view addSubview:scroll];
    self.scrollView = scroll;
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.bottomAnchor],
    ]];
    // Pull-to-refresh rescan (replaces the deleted power button, v2.2).
    UIRefreshControl *refresh = [UIRefreshControl new];
    [refresh addTarget:self action:@selector(userRefresh) forControlEvents:UIControlEventValueChanged];
    scroll.refreshControl = refresh;

    // Home metrics (v2.2): 16pt side margins, 13pt gaps between cards.
    UIStackView *content = [UIStackView new];
    content.axis = UILayoutConstraintAxisVertical;
    content.spacing = 13;
    content.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:content];
    [NSLayoutConstraint activateConstraints:@[
        [content.leadingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.leadingAnchor constant:16],
        [content.trailingAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.trailingAnchor constant:-16],
        [content.topAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.topAnchor constant:12],
        // v2.1: the system tab bar owns the bottom safe area now (the -110
        // was padding for the deleted floating capsule bar). 20pt of
        // breathing room is all the content needs; the last row scrolls
        // fully above the glass tab bar.
        [content.bottomAnchor constraintEqualToAnchor:scroll.contentLayoutGuide.bottomAnchor constant:-20],
        [content.widthAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.widthAnchor constant:-32],
    ]];

    // Huge bold title, left aligned (v2.2: the power button row is gone).
    UILabel *title = [self makeLabel:@"Cleaner" font:[UIFont systemFontOfSize:40 weight:UIFontWeightBold]
                               color:UIColor.labelColor];
    [content addArrangedSubview:title];
    [content setCustomSpacing:13 afterView:title];

    // Warning card: only when something is wrong.
    UIView *warning = [UIView new];
    warning.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *traits) {
        return traits.userInterfaceStyle == UIUserInterfaceStyleDark
            ? [UIColor colorWithRed:0x5C / 255.0 green:0x1A / 255.0 blue:0x1A / 255.0 alpha:1]
            : [UIColor colorWithRed:0xF9 / 255.0 green:0xDE / 255.0 blue:0xDC / 255.0 alpha:1];
    }];
    warning.layer.cornerRadius = 28;
    warning.hidden = YES;
    self.warningCard = warning;
    self.warningLabel = [self makeLabel:@"" font:[UIFont systemFontOfSize:15 weight:UIFontWeightRegular]
                                  color:UIColor.labelColor];
    self.warningLabel.numberOfLines = 0;
    self.warningLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [warning addSubview:self.warningLabel];
    [NSLayoutConstraint activateConstraints:@[
        [self.warningLabel.leadingAnchor constraintEqualToAnchor:warning.leadingAnchor constant:16],
        [self.warningLabel.trailingAnchor constraintEqualToAnchor:warning.trailingAnchor constant:-16],
        [self.warningLabel.topAnchor constraintEqualToAnchor:warning.topAnchor constant:12],
        [self.warningLabel.bottomAnchor constraintEqualToAnchor:warning.bottomAnchor constant:-12],
    ]];
    [content addArrangedSubview:warning];

    // Status row: green card left, two white mini cards right.
    UIView *status = [UIView new];
    status.layer.cornerRadius = 28;
    // v2.4: the card CLIPS its content (KSU's Card does the same) — the
    // 110pt check badge is offset +27/+31 past the bottom-right corner,
    // and the card cuts the ring at its right and bottom edges, leaving
    // ~3/4 of the arc + the check (HomeMiuix.kt). clipsToBounds = NO
    // (v2.0–v2.3) drew a complete ring dangling outside the card, which
    // is why it always looked floating and fake.
    status.clipsToBounds = YES;
    self.statusCard = status;
    self.statusTitleLabel = [self makeLabel:@"已授权" font:[UIFont systemFontOfSize:22 weight:UIFontWeightSemibold]
                                      color:UIColor.labelColor];
    // Mode line: 15pt, at most 2 lines. The text is short on purpose —
    // the old "<App Group> [沙盒模式]" broke mid-word ("[沙 / 盒模式]") on
    // a real device (v2.5): 15pt + 2 lines does not stop a mid-word break
    // when the line is one word too long, so the copy itself must fit.
    self.statusModeLabel = [self makeLabel:@"沙盒模式" font:[UIFont systemFontOfSize:15 weight:UIFontWeightMedium]
                                     color:UIColor.labelColor];
    self.statusModeLabel.numberOfLines = 2;
    self.statusVersionLabel = [self makeLabel:[NSString stringWithFormat:@"版本：%@", NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"2.0"] font:[UIFont systemFontOfSize:15 weight:UIFontWeightRegular]
                                        color:UIColor.labelColor];
    UIStackView *statusTexts = [[UIStackView alloc] initWithArrangedSubviews:@[
        self.statusTitleLabel, self.statusModeLabel, self.statusVersionLabel]];
    statusTexts.axis = UILayoutConstraintAxisVertical;
    statusTexts.spacing = 1;
    statusTexts.translatesAutoresizingMaskIntoConstraints = NO;
    [status addSubview:statusTexts];
    [NSLayoutConstraint activateConstraints:@[
        [statusTexts.leadingAnchor constraintEqualToAnchor:status.leadingAnchor constant:16],
        [statusTexts.trailingAnchor constraintEqualToAnchor:status.trailingAnchor constant:-16],
        [statusTexts.topAnchor constraintEqualToAnchor:status.topAnchor constant:14],
    ]];
    // Check badge, v2.4: KSU's CheckCircleOutline — hollow #36D167 ring +
    // thick check, 110pt, anchored at the green card's bottom-right corner
    // offset (+27 right / +31 down, HomeMiuix.kt). The badge frame sticks
    // out past the card on the right and bottom — and the card CLIPS it
    // (clipsToBounds = YES above), so the ring is cut at the card's right
    // and bottom edges: ~3/4 of the arc + the check, exactly like KSU.
    // Because the badge is clipped, it can never reach the white cards,
    // so the green card needs no extra height (see the equal-height
    // constraint below) and the row needs no extra gap below it.
    self.checkBadgeView = [CLCheckBadgeView new];
    self.checkBadgeView.translatesAutoresizingMaskIntoConstraints = NO;
    [status addSubview:self.checkBadgeView];
    [NSLayoutConstraint activateConstraints:@[
        [self.checkBadgeView.widthAnchor constraintEqualToConstant:110],
        [self.checkBadgeView.heightAnchor constraintEqualToConstant:110],
        [self.checkBadgeView.trailingAnchor constraintEqualToAnchor:status.trailingAnchor constant:27],
        [self.checkBadgeView.bottomAnchor constraintEqualToAnchor:status.bottomAnchor constant:31],
    ]];
    // The other states' icon: 88pt, fully INSIDE the card (no overflow).
    self.statusIconView = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:@"checkmark.circle"]];
    self.statusIconView.contentMode = UIViewContentModeScaleAspectFit;
    self.statusIconView.translatesAutoresizingMaskIntoConstraints = NO;
    [status addSubview:self.statusIconView];
    [NSLayoutConstraint activateConstraints:@[
        [self.statusIconView.widthAnchor constraintEqualToConstant:88],
        [self.statusIconView.heightAnchor constraintEqualToConstant:88],
        [self.statusIconView.trailingAnchor constraintEqualToAnchor:status.trailingAnchor constant:-12],
        [self.statusIconView.bottomAnchor constraintEqualToAnchor:status.bottomAnchor constant:-12],
    ]];
    [status bringSubviewToFront:self.checkBadgeView];
    [status addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(statusCardTapped)]];

    self.appCountLabel = [UILabel new];
    self.reclaimableLabel = [UILabel new];
    UIView *appsCard = [self makeMiniCardWithTitle:@"应用" valueLabel:self.appCountLabel];
    UIView *cleanCard = [self makeMiniCardWithTitle:@"可清理" valueLabel:self.reclaimableLabel];
    UIStackView *rightColumn = [[UIStackView alloc] initWithArrangedSubviews:@[appsCard, cleanCard]];
    rightColumn.axis = UILayoutConstraintAxisVertical;
    rightColumn.spacing = 13;
    rightColumn.distribution = UIStackViewDistributionFillEqually;

    UIStackView *statusRow = [[UIStackView alloc] initWithArrangedSubviews:@[status, rightColumn]];
    statusRow.axis = UILayoutConstraintAxisHorizontal;
    statusRow.spacing = 13;
    // Top alignment, not Fill: the right column must NOT be stretched —
    // the row's height comes from the taller of the two, and with the
    // equal-height constraint below that is the right column itself.
    statusRow.alignment = UIStackViewAlignmentTop;
    [NSLayoutConstraint activateConstraints:@[
        // Measured on the KSU reference (1206x2680): green card 543px
        // wide, right column 549px, gap ~36px — green is ~0.48 of the row
        // width, i.e. a ~50/50 split.
        [status.widthAnchor constraintEqualToAnchor:statusRow.widthAnchor multiplier:0.48],
        // v2.4: the green card is EXACTLY as tall as the right column
        // (KSU's Row height(IntrinsicSize.Min); measured 578px vs 574px,
        // ratio ~1.007 ≈ 1:1). The v2.3 "+90" made a tall empty slab
        // ("这里长出来这么多"); it is gone, and it is gone for good —
        // the badge is clipped by the card, so no extra height is ever
        // needed to clear the white cards. No minimum height either: a
        // 212pt floor would re-introduce a slab whenever the right column
        // is shorter than 212pt.
        [status.heightAnchor constraintEqualToAnchor:rightColumn.heightAnchor],
    ]];
    [content addArrangedSubview:statusRow];
    [statusRow bringSubviewToFront:status];
    // 13pt gap below the row, like every other gap: the badge is clipped
    // at the card's bottom edge, so nothing overflows below the row.
    [content setCustomSpacing:13 afterView:statusRow];

    // Info card: one white rounded card, icon + bold title + grey value.
    UIView *info = [UIView new];
    info.backgroundColor = UIColor.systemBackgroundColor;
    info.layer.cornerRadius = 28;
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"2.0";
    NSString *build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"1";
    self.groupStatusValueLabel = [UILabel new];
    self.sandboxBackendValueLabel = [self makeLabel:@"worse_query"
                                               font:[UIFont systemFontOfSize:15]
                                              color:UIColor.secondaryLabelColor];
    NSArray<UIView *> *rows = @[
        [self makeInfoRowWithIcon:@"tag.fill" title:@"Cleaner 版本"
                       valueLabel:[self makeLabel:[NSString stringWithFormat:@"v%@ (%@)", version, build]
                                             font:[UIFont systemFontOfSize:15] color:UIColor.secondaryLabelColor]],
        [self makeInfoRowWithIcon:@"cpu" title:@"系统版本"
                       valueLabel:[self makeLabel:[@"iOS " stringByAppendingString:UIDevice.currentDevice.systemVersion]
                                             font:[UIFont systemFontOfSize:15] color:UIColor.secondaryLabelColor]],
        [self makeInfoRowWithIcon:@"iphone" title:@"设备型号"
                       valueLabel:[self makeLabel:cl_device_model()
                                             font:[UIFont systemFontOfSize:15] color:UIColor.secondaryLabelColor]],
        [self makeInfoRowWithIcon:@"shield.fill" title:@"沙盒技术"
                       valueLabel:self.sandboxBackendValueLabel],
        [self makeInfoRowWithIcon:@"lock.shield.fill" title:@"App Group 状态"
                       valueLabel:self.groupStatusValueLabel],
        [self makeInfoRowWithIcon:@"checkmark.shield.fill" title:@"支持范围"
                       valueLabel:[self makeLabel:@"iOS 26.0–26.7.2 / 27.0–27.3b1"
                                             font:[UIFont systemFontOfSize:15] color:UIColor.secondaryLabelColor]],
    ];
    UIStackView *infoStack = [[UIStackView alloc] initWithArrangedSubviews:rows];
    infoStack.axis = UILayoutConstraintAxisVertical;
    infoStack.spacing = 24;
    infoStack.translatesAutoresizingMaskIntoConstraints = NO;
    [info addSubview:infoStack];
    [NSLayoutConstraint activateConstraints:@[
        [infoStack.leadingAnchor constraintEqualToAnchor:info.leadingAnchor constant:16],
        [infoStack.trailingAnchor constraintEqualToAnchor:info.trailingAnchor constant:-16],
        [infoStack.topAnchor constraintEqualToAnchor:info.topAnchor constant:16],
        [infoStack.bottomAnchor constraintEqualToAnchor:info.bottomAnchor constant:-16],
    ]];
    [content addArrangedSubview:info];

    [self refreshStatus];
}

@end
