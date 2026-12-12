//
//  CLSettings.m
//  Cleaner
//
//  Settings, access diagnostics (worse_query / hotd0g / Sandbox),
//  and Trust Whitelist management.
//  GPL-3.0-or-later.
//

#import "CLSettings.h"
#import "CLAccessProvider.h"
#import "CLCleanRules.h"
#import "CLFileManager.h"
#import "WQAppsSupport.h"
#import "WQLaunchServices.h"
#import "WQUI.h"

#pragma mark - Trust Whitelist Manager

@implementation CLWhitelistViewController {
    NSArray<NSString *> *_bundleIDs;
}

- (instancetype)init
{
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"应用信任白名单";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAdd
                                                                                           target:self
                                                                                           action:@selector(promptAdd)];
    [self reloadList];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self reloadList];
}

- (void)reloadList
{
    _bundleIDs = cl_whitelist_sorted_bundle_ids();
    [self.tableView reloadData];
}

- (void)promptAdd
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"添加信任应用"
                                                                   message:@"输入应用的 Bundle ID（例如 com.tencent.xin）。\n也可以在“应用管理”页面直接将任意应用加入白名单。"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.placeholder = @"com.example.app";
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"添加" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
        NSString *bid = [alert.textFields.firstObject.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        if (!WQAppsSupportBundleIDValid(bid)) {
            wq_alert(self, @"无效的 Bundle ID", @"请输入合法的 Bundle ID（不能包含 / 或空白）。");
            return;
        }
        cl_whitelist_set_trusted(bid, YES);
        cl_history_record(@"白名单", bid, YES, 0, @"手动加入信任白名单");
        [self reloadList];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 2;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return MAX((NSInteger)_bundleIDs.count, 1);
    return 7;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) return [NSString stringWithFormat:@"已信任应用 (%lu)", (unsigned long)_bundleIDs.count];
    return @"Safe 模式七类数据保护策略";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0) {
        return @"白名单用于保护重要应用（如微信、Telegram、银行等）的核心数据。加入白名单后：\n"
               @"1. 快捷清理默认不勾选该应用，仅允许在确认安全后清理明确的普通缓存；\n"
               @"2. 应用管理中执行“清空全部数据”前会触发额外的白名单保护确认。";
    }
    return @"Cleaner 不会仅凭应用名称、目录名或文件扩展名决定是否删除，而是结合容器层级、路径祖先语义与文件类型（符号链接默认拒绝）综合判定。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"wl"]
            ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"wl"];
        UIListContentConfiguration *c = cell.defaultContentConfiguration;
        if (!_bundleIDs.count) {
            c.text = @"暂无白名单应用";
            c.secondaryText = @"点右上角 + 添加，或在“应用管理”中点按应用设置";
            c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
            c.image = [UIImage systemImageNamed:@"shield"];
            cell.contentConfiguration = c;
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            return cell;
        }
        NSString *bid = _bundleIDs[(NSUInteger)indexPath.row];
        NSString *name = wq_display_name(bid);
        c.text = name.length ? name : bid;
        c.secondaryText = name.length ? bid : @"已信任";
        c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        c.image = wq_app_icon(bid) ?: [UIImage systemImageNamed:@"checkmark.shield.fill"];
        c.imageProperties.maximumSize = CGSizeMake(32, 32);
        cell.contentConfiguration = c;
        cell.selectionStyle = UITableViewCellSelectionStyleDefault;
        return cell;
    }

    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"rule"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"rule"];
    NSArray<NSArray<NSString *> *> *rules = @[
        @[@"普通缓存 (Library/Caches)", @"确认安全后可清理"],
        @[@"临时文件 (tmp)", @"非白名单且安全时可清理"],
        @[@"聊天记录 (Chat / Message / Media)", @"严禁清理"],
        @[@"数据库 (SQLite / Realm / LevelDB)", @"严禁清理"],
        @[@"账号配置 (Preferences / Cookies / Auth)", @"严禁清理"],
        @[@"用户个人文件 (Documents / Downloads)", @"严禁清理"],
        @[@"未知用途数据", @"默认保护（禁止删除）"],
    ];
    NSArray<NSString *> *row = rules[(NSUInteger)indexPath.row];
    UIListContentConfiguration *c = cell.defaultContentConfiguration;
    c.text = row[0];
    c.secondaryText = row[1];
    c.secondaryTextProperties.color = indexPath.row <= 1 ? UIColor.systemBlueColor : UIColor.systemGreenColor;
    cell.contentConfiguration = c;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    return cell;
}

- (BOOL)tableView:(UITableView *)tableView canEditRowAtIndexPath:(NSIndexPath *)indexPath
{
    return indexPath.section == 0 && _bundleIDs.count > 0;
}

- (void)tableView:(UITableView *)tableView commitEditingStyle:(UITableViewCellEditingStyle)editingStyle
forRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (editingStyle != UITableViewCellEditingStyleDelete || indexPath.section != 0 || !_bundleIDs.count) return;
    NSString *bid = _bundleIDs[(NSUInteger)indexPath.row];
    cl_whitelist_set_trusted(bid, NO);
    cl_history_record(@"白名单", bid, YES, 0, @"移出信任白名单");
    [self reloadList];
}

@end

#pragma mark - Settings

@implementation CLSettingsViewController {
    CLAccessCapabilityReport *_report;
}

- (instancetype)init
{
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"设置";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemDone
                                                                                           target:self
                                                                                           action:@selector(closeSettings)];
    [self refreshReport:NO];
}

- (void)closeSettings
{
    [self dismissViewControllerAnimated:YES completion:nil];
}

- (void)refreshReport:(BOOL)force
{
    dispatch_async(wq_io(), ^{
        CLAccessCapabilityReport *report = cl_access_probe(force);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_report = report;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 4;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return 3;
    if (section == 1) return 2;
    if (section == 2) return 2;
    return 3;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) return @"权限与访问适配层";
    if (section == 1) return @"安全与白名单";
    if (section == 2) return @"记录与诊断";
    return @"关于";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0 && _report) return _report.summaryText;
    if (section == 3) return @"Cleaner 1.0 · 基于 WQ Files (GPL-3.0-or-later)";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"set"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"set"];
    UIListContentConfiguration *c = cell.defaultContentConfiguration;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;

    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            c.text = @"当前访问后端";
            c.secondaryText = _report ? _report.activeBackendName : @"检测中…";
            c.image = [UIImage systemImageNamed:@"lock.shield"];
        } else if (indexPath.row == 1) {
            c.text = @"Hotd0g 漏洞研究与兼容状态";
            c.secondaryText = _report && _report.hotd0gPayloadIntegrated ? @"已集成" : @"仅诊断 / 自动降级";
            c.image = [UIImage systemImageNamed:@"cpu"];
        } else {
            c.text = @"重新检测访问权限";
            c.secondaryText = nil;
            c.image = [UIImage systemImageNamed:@"arrow.clockwise"];
            cell.accessoryType = UITableViewCellAccessoryNone;
        }
    } else if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            c.text = @"应用信任白名单";
            c.secondaryText = [NSString stringWithFormat:@"%lu 个应用", (unsigned long)cl_whitelist_bundle_ids().count];
            c.image = [UIImage systemImageNamed:@"checkmark.shield"];
        } else {
            c.text = @"快捷指令与后台清理";
            c.secondaryText = @"免打开 App 清理";
            c.image = [UIImage systemImageNamed:@"bolt.circle"];
        }
    } else if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            c.text = @"操作历史记录";
            c.secondaryText = [NSString stringWithFormat:@"%lu 条", (unsigned long)cl_history_records().count];
            c.image = [UIImage systemImageNamed:@"clock.arrow.circlepath"];
        } else {
            c.text = @"运行日志";
            c.secondaryText = nil;
            c.image = [UIImage systemImageNamed:@"doc.plaintext"];
        }
    } else {
        if (indexPath.row == 0) {
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            c.text = @"贡献者与致谢";
            c.secondaryText = @"蜂窝表盘视图";
            c.image = [UIImage systemImageNamed:@"hexagon.fill"];
        } else if (indexPath.row == 1) {
            cell.accessoryType = UITableViewCellAccessoryNone;
            NSDictionary *info = NSBundle.mainBundle.infoDictionary;
            c.text = @"版本";
            c.secondaryText = [NSString stringWithFormat:@"%@ (%@)",
                               info[@"CFBundleShortVersionString"] ?: @"1.0.0",
                               info[@"CFBundleVersion"] ?: @"1"];
            c.image = [UIImage systemImageNamed:@"info.circle"];
        } else {
            cell.accessoryType = UITableViewCellAccessoryNone;
            c.text = @"开源协议";
            c.secondaryText = @"GPL-3.0-or-later";
            c.image = [UIImage systemImageNamed:@"doc.text"];
        }
    }
    cell.contentConfiguration = c;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0) {
        if (indexPath.row == 0 || indexPath.row == 1) {
            CLAccessCapabilityReport *r = _report ?: cl_access_probe(NO);
            wq_alert(self, @"访问权限与兼容诊断", r.detailText);
        } else {
            [self refreshReport:YES];
        }
        return;
    }
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            [self.navigationController pushViewController:[CLWhitelistViewController new] animated:YES];
        } else {
            wq_alert(self, @"快捷指令免打开清理",
                     @"Cleaner 已内置 iOS AppIntents 快捷指令：\n\n"
                     @"1. 打开系统“快捷指令”App；\n"
                     @"2. 搜索“Cleaner”，添加“安全清理缓存”或“检查可清理空间”；\n"
                     @"3. 支持添加到桌面、轻点背面、操作按钮或定时自动化，无需打开 App 即可在后台按 Safe 模式安全清理。\n\n"
                     @"也支持长按桌面图标快速清理，或调用 URL Scheme：cleaner://clean");
        }
        return;
    }
    if (indexPath.section == 2) {
        if (indexPath.row == 0) {
            [self.navigationController pushViewController:[CLHistoryViewController new] animated:YES];
        } else {
            Class logCls = NSClassFromString(@"WQLogViewController");
            if (logCls) {
                [self.navigationController pushViewController:[logCls new] animated:YES];
            }
        }
        return;
    }
    if (indexPath.section == 3) {
        if (indexPath.row == 0) {
            [self.navigationController pushViewController:[CLContributorsViewController new] animated:YES];
        } else if (indexPath.row == 2) {
            wq_alert(self, @"Cleaner 1.0 · GPL-3.0-or-later",
                     @"基于 WQ Files (kolbicz) 重构升级。\n"
                     @"容器访问适配：worse_query (@forcequitOS) 与 hotd0g (lostfnm, GPL-3.0)。");
        }
    }
}

@end

#pragma mark - Honeycomb Contributors (Watch-Dial Style)

@interface CLContributorNode : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy) NSString *role;
@property (nonatomic, copy) NSString *detail;
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic, copy, nullable) NSString *url;
@property (nonatomic, strong) UIColor *tint;
@property (nonatomic) CGPoint hexOffset; // axial/pixel offset from center
@property (nonatomic) CGFloat diameter;
@end

@implementation CLContributorNode
@end

@implementation CLContributorsViewController {
    UIScrollView *_canvas;
    UIView *_honeycombContainer;
    NSMutableArray<UIButton *> *_nodeButtons;
    NSArray<CLContributorNode *> *_nodes;
    NSInteger _selectedIndex;
    UILabel *_cardName;
    UILabel *_cardRole;
    UILabel *_cardDetail;
    UIButton *_cardLinkButton;
    UIView *_detailCard;
    BOOL _animatedIn;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"贡献者与致谢";
    self.view.backgroundColor = UIColor.systemGroupedBackgroundColor;

    CLContributorNode *(^makeNode)(NSString *, NSString *, NSString *, NSString *, NSString *, UIColor *, CGPoint, CGFloat) =
        ^CLContributorNode *(NSString *name, NSString *role, NSString *detail, NSString *symbol,
                             NSString *url, UIColor *tint, CGPoint off, CGFloat d) {
        CLContributorNode *n = [CLContributorNode new];
        n.name = name;
        n.role = role;
        n.detail = detail;
        n.symbol = symbol;
        n.url = url;
        n.tint = tint;
        n.hexOffset = off;
        n.diameter = d;
        return n;
    };

    // Staggered hexagonal honeycomb coordinates (watch-dial cluster)
    CGFloat r = 108.0;
    CGFloat dx = r * 0.8660254;
    CGFloat dy = r * 0.5;
    _nodes = @[
        makeNode(@"Cleaner 1.0", @"核心重构与 Safe 引擎",
                 @"四分页原生 UIKit 架构、七类数据安全分级、应用信任白名单、快捷指令后台清理与 ZIP 文件管理。",
                 @"sparkles", nil, UIColor.systemBlueColor, CGPointMake(0, 0), 98.0),
        makeNode(@"kolbicz", @"WQ Files 原作者",
                 @"奠定了安全的 O_NOFOLLOW 文件操作、应用备份原子暂存与 active-restore 事务恢复机制。",
                 @"folder.badge.gearshape", @"https://github.com/kolbicz", UIColor.systemIndigoColor, CGPointMake(-dx, -dy), 82.0),
        makeNode(@"forcequitOS", @"worse_query 作者",
                 @"App Group 容器查询与符号链接交换访问机制，支撑跨容器数据扫描与安全清理。",
                 @"lock.open.display", @"https://github.com/forcequitOS/worse_query", UIColor.systemTealColor, CGPointMake(dx, -dy), 82.0),
        makeNode(@"lostfnm", @"hotd0g 作者 (GPL-3.0)",
                 @"VoiceShortcuts XPC 与 PhotosFileProvider / LocalStorage 路径扩展研究，增强跨区与 Media/Library 兼容性。",
                 @"bolt.shield.fill", @"https://github.com/lostfnm/hotd0g", UIColor.systemOrangeColor, CGPointMake(-dx, dy), 82.0),
        makeNode(@"GPL-3.0 社区", @"开源协作与生态",
                 @"图标规范、安全边界测试用例、iOS 26/27 兼容性反馈及全部开源贡献者。",
                 @"heart.circle.fill", nil, UIColor.systemPinkColor, CGPointMake(dx, dy), 82.0),
        makeNode(@"Shortcuts", @"AppIntents 后台清理",
                 @"支持免打开 App 在后台执行 Safe 模式缓存扫描与清理，适配 Siri、轻点背面与自动化。",
                 @"bolt.horizontal.circle.fill", nil, UIColor.systemGreenColor, CGPointMake(0, -r), 76.0),
        makeNode(@"Safe 规则", @"7 类数据保护",
                 @"严格区分普通缓存、临时文件与聊天记录、数据库、账号配置、个人文档及未知数据。",
                 @"checkmark.shield.fill", nil, UIColor.systemPurpleColor, CGPointMake(0, r), 76.0),
    ];

    _canvas = [UIScrollView new];
    _canvas.translatesAutoresizingMaskIntoConstraints = NO;
    _canvas.alwaysBounceVertical = YES;
    _canvas.alwaysBounceHorizontal = YES;
    _canvas.showsVerticalScrollIndicator = NO;
    _canvas.showsHorizontalScrollIndicator = NO;
    [self.view addSubview:_canvas];

    _honeycombContainer = [UIView new];
    _honeycombContainer.translatesAutoresizingMaskIntoConstraints = NO;
    [_canvas addSubview:_honeycombContainer];

    _detailCard = [UIView new];
    _detailCard.translatesAutoresizingMaskIntoConstraints = NO;
    _detailCard.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
    _detailCard.layer.cornerRadius = 18;
    _detailCard.layer.cornerCurve = kCACornerCurveContinuous;
    [self.view addSubview:_detailCard];

    _cardName = [UILabel new];
    _cardName.font = [UIFont preferredFontForTextStyle:UIFontTextStyleHeadline];
    _cardRole = [UILabel new];
    _cardRole.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
    _cardRole.textColor = UIColor.secondaryLabelColor;
    _cardDetail = [UILabel new];
    _cardDetail.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _cardDetail.textColor = UIColor.secondaryLabelColor;
    _cardDetail.numberOfLines = 0;

    UIButtonConfiguration *linkCfg = [UIButtonConfiguration tintedButtonConfiguration];
    linkCfg.title = @"访问项目主页";
    linkCfg.image = [UIImage systemImageNamed:@"arrow.up.right"];
    linkCfg.imagePadding = 6;
    linkCfg.cornerStyle = UIButtonConfigurationCornerStyleCapsule;
    linkCfg.buttonSize = UIButtonConfigurationSizeSmall;
    __weak typeof(self) weakSelf = self;
    _cardLinkButton = [UIButton buttonWithConfiguration:linkCfg primaryAction:[UIAction actionWithHandler:^(UIAction *__unused a) {
        [weakSelf openSelectedURL];
    }]];

    UIStackView *cardStack = [[UIStackView alloc] initWithArrangedSubviews:@[_cardName, _cardRole, _cardDetail, _cardLinkButton]];
    cardStack.axis = UILayoutConstraintAxisVertical;
    cardStack.alignment = UIStackViewAlignmentLeading;
    cardStack.spacing = 6;
    cardStack.translatesAutoresizingMaskIntoConstraints = NO;
    [_detailCard addSubview:cardStack];

    UILayoutGuide *g = self.view.safeAreaLayoutGuide;
    [NSLayoutConstraint activateConstraints:@[
        [_detailCard.leadingAnchor constraintEqualToAnchor:g.leadingAnchor constant:16],
        [_detailCard.trailingAnchor constraintEqualToAnchor:g.trailingAnchor constant:-16],
        [_detailCard.bottomAnchor constraintEqualToAnchor:g.bottomAnchor constant:-14],

        [cardStack.topAnchor constraintEqualToAnchor:_detailCard.topAnchor constant:14],
        [cardStack.bottomAnchor constraintEqualToAnchor:_detailCard.bottomAnchor constant:-14],
        [cardStack.leadingAnchor constraintEqualToAnchor:_detailCard.leadingAnchor constant:16],
        [cardStack.trailingAnchor constraintEqualToAnchor:_detailCard.trailingAnchor constant:-16],

        [_canvas.topAnchor constraintEqualToAnchor:g.topAnchor],
        [_canvas.leadingAnchor constraintEqualToAnchor:g.leadingAnchor],
        [_canvas.trailingAnchor constraintEqualToAnchor:g.trailingAnchor],
        [_canvas.bottomAnchor constraintEqualToAnchor:_detailCard.topAnchor constant:-12],

        [_honeycombContainer.topAnchor constraintEqualToAnchor:_canvas.contentLayoutGuide.topAnchor],
        [_honeycombContainer.bottomAnchor constraintEqualToAnchor:_canvas.contentLayoutGuide.bottomAnchor],
        [_honeycombContainer.leadingAnchor constraintEqualToAnchor:_canvas.contentLayoutGuide.leadingAnchor],
        [_honeycombContainer.trailingAnchor constraintEqualToAnchor:_canvas.contentLayoutGuide.trailingAnchor],
        [_honeycombContainer.widthAnchor constraintGreaterThanOrEqualToAnchor:_canvas.frameLayoutGuide.widthAnchor],
        [_honeycombContainer.heightAnchor constraintGreaterThanOrEqualToAnchor:_canvas.frameLayoutGuide.heightAnchor],
    ]];

    [self buildHoneycombNodes];
    [self selectNodeAtIndex:0 animated:NO];
}

- (void)buildHoneycombNodes
{
    _nodeButtons = [NSMutableArray new];
    for (NSUInteger i = 0; i < _nodes.count; i++) {
        CLContributorNode *node = _nodes[i];
        UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
        btn.translatesAutoresizingMaskIntoConstraints = NO;
        btn.tag = (NSInteger)i;
        btn.backgroundColor = [node.tint colorWithAlphaComponent:0.14];
        btn.layer.cornerRadius = node.diameter * 0.5;
        btn.layer.borderWidth = 1.5;
        btn.layer.borderColor = [node.tint colorWithAlphaComponent:0.4].CGColor;
        btn.transform = CGAffineTransformMakeScale(0.6, 0.6);
        btn.alpha = 0.0;

        UIImageView *icon = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:node.symbol]];
        icon.translatesAutoresizingMaskIntoConstraints = NO;
        icon.tintColor = node.tint;
        icon.contentMode = UIViewContentModeScaleAspectFit;

        UILabel *title = [UILabel new];
        title.translatesAutoresizingMaskIntoConstraints = NO;
        title.text = node.name;
        title.font = [UIFont systemFontOfSize:(node.diameter > 90 ? 12 : 10) weight:UIFontWeightSemibold];
        title.textColor = UIColor.labelColor;
        title.textAlignment = NSTextAlignmentCenter;
        title.adjustsFontSizeToFitWidth = YES;
        title.minimumScaleFactor = 0.75;

        [btn addSubview:icon];
        [btn addSubview:title];
        [btn addTarget:self action:@selector(nodeTapped:) forControlEvents:UIControlEventTouchUpInside];
        [_honeycombContainer addSubview:btn];

        [NSLayoutConstraint activateConstraints:@[
            [btn.widthAnchor constraintEqualToConstant:node.diameter],
            [btn.heightAnchor constraintEqualToConstant:node.diameter],
            [btn.centerXAnchor constraintEqualToAnchor:_honeycombContainer.centerXAnchor constant:node.hexOffset.x],
            [btn.centerYAnchor constraintEqualToAnchor:_honeycombContainer.centerYAnchor constant:node.hexOffset.y],

            [icon.centerXAnchor constraintEqualToAnchor:btn.centerXAnchor],
            [icon.centerYAnchor constraintEqualToAnchor:btn.centerYAnchor constant:-10],
            [icon.widthAnchor constraintEqualToConstant:node.diameter * 0.34],
            [icon.heightAnchor constraintEqualToConstant:node.diameter * 0.34],

            [title.topAnchor constraintEqualToAnchor:icon.bottomAnchor constant:4],
            [title.leadingAnchor constraintEqualToAnchor:btn.leadingAnchor constant:6],
            [title.trailingAnchor constraintEqualToAnchor:btn.trailingAnchor constant:-6],
        ]];
        [_nodeButtons addObject:btn];
    }
}

- (void)viewDidAppear:(BOOL)animated
{
    [super viewDidAppear:animated];
    if (_animatedIn) return;
    _animatedIn = YES;
    for (NSUInteger i = 0; i < _nodeButtons.count; i++) {
        UIButton *btn = _nodeButtons[i];
        BOOL isSelected = ((NSInteger)i == _selectedIndex);
        CGAffineTransform target = isSelected ? CGAffineTransformMakeScale(1.08, 1.08) : CGAffineTransformIdentity;
        [UIView animateWithDuration:0.52
                              delay:0.04 * (double)i
             usingSpringWithDamping:0.70
              initialSpringVelocity:0.6
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:^{
            btn.alpha = 1.0;
            btn.transform = target;
        } completion:nil];
    }
}

- (void)nodeTapped:(UIButton *)sender
{
    UIImpactFeedbackGenerator *haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    [haptic impactOccurred];
    [self selectNodeAtIndex:sender.tag animated:YES];
}

- (void)selectNodeAtIndex:(NSInteger)index animated:(BOOL)animated
{
    if (index < 0 || (NSUInteger)index >= _nodes.count) return;
    _selectedIndex = index;
    CLContributorNode *node = _nodes[(NSUInteger)index];

    void (^applySelection)(void) = ^{
        for (NSUInteger i = 0; i < self->_nodeButtons.count; i++) {
            UIButton *btn = self->_nodeButtons[i];
            CLContributorNode *n = self->_nodes[i];
            BOOL sel = ((NSInteger)i == index);
            btn.layer.borderWidth = sel ? 2.8 : 1.5;
            btn.layer.borderColor = (sel ? n.tint : [n.tint colorWithAlphaComponent:0.4]).CGColor;
            btn.backgroundColor = [n.tint colorWithAlphaComponent:(sel ? 0.24 : 0.12)];
            if (self->_animatedIn) {
                btn.transform = sel ? CGAffineTransformMakeScale(1.08, 1.08) : CGAffineTransformIdentity;
            }
        }
    };

    if (animated) {
        [UIView animateWithDuration:0.35
                              delay:0
             usingSpringWithDamping:0.68
              initialSpringVelocity:0.5
                            options:UIViewAnimationOptionAllowUserInteraction
                         animations:applySelection
                         completion:nil];
        [UIView transitionWithView:_detailCard duration:0.20 options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            self->_cardName.text = node.name;
            self->_cardRole.text = node.role;
            self->_cardDetail.text = node.detail;
            self->_cardLinkButton.hidden = (node.url.length == 0);
        } completion:nil];
    } else {
        applySelection();
        _cardName.text = node.name;
        _cardRole.text = node.role;
        _cardDetail.text = node.detail;
        _cardLinkButton.hidden = (node.url.length == 0);
    }
}

- (void)openSelectedURL
{
    if (_selectedIndex < 0 || (NSUInteger)_selectedIndex >= _nodes.count) return;
    NSString *urlStr = _nodes[(NSUInteger)_selectedIndex].url;
    if (!urlStr.length) return;
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:urlStr] options:@{} completionHandler:nil];
}

@end
