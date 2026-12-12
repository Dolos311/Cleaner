//
//  CLSettingsViewController.m
//  Cleaner
//

#import "CLSettingsViewController.h"
#import "CLLogViewController.h"
#import "CLShortcutsGuideViewController.h"
#import "CLHoneycombContributorsViewController.h"
#import "CLGrant.h"
#import "CLHotd0gAdapter.h"

@interface CLSettingsViewController ()
@property (nonatomic, strong) NSArray<NSArray<NSDictionary *> *> *sections;
@property (nonatomic, copy) NSString *backendLabel;
@end

@implementation CLSettingsViewController

- (instancetype)init
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) self.title = @"设置";
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.backendLabel = cl_active_sandbox_backend();
    [self reloadSections];

    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
    NSString *build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"1";

    UIView *header = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 120)];
    UIImageView *iconView = [[UIImageView alloc] initWithImage:[UIImage imageNamed:@"AppIcon60x60"]];
    iconView.layer.cornerRadius = 16;
    iconView.layer.cornerCurve = kCACornerCurveContinuous;
    iconView.layer.masksToBounds = YES;
    iconView.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:iconView];
    UILabel *nameLabel = [UILabel new];
    nameLabel.text = @"Cleaner";
    nameLabel.font = [UIFont systemFontOfSize:22 weight:UIFontWeightBold];
    nameLabel.textAlignment = NSTextAlignmentCenter;
    nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:nameLabel];
    UILabel *versionLabel = [UILabel new];
    versionLabel.text = [NSString stringWithFormat:@"版本 %@ (%@)", version, build];
    versionLabel.font = [UIFont systemFontOfSize:14 weight:UIFontWeightRegular];
    versionLabel.textColor = UIColor.secondaryLabelColor;
    versionLabel.textAlignment = NSTextAlignmentCenter;
    versionLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [header addSubview:versionLabel];
    [NSLayoutConstraint activateConstraints:@[
        [iconView.widthAnchor constraintEqualToConstant:64],
        [iconView.heightAnchor constraintEqualToConstant:64],
        [iconView.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [iconView.topAnchor constraintEqualToAnchor:header.topAnchor constant:8],
        [nameLabel.topAnchor constraintEqualToAnchor:iconView.bottomAnchor constant:8],
        [nameLabel.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
        [versionLabel.topAnchor constraintEqualToAnchor:nameLabel.bottomAnchor constant:2],
        [versionLabel.centerXAnchor constraintEqualToAnchor:header.centerXAnchor],
    ]];
    self.tableView.tableHeaderView = header;
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSString *backend = cl_active_sandbox_backend();
        dispatch_async(dispatch_get_main_queue(), ^{
            if (![backend isEqualToString:self.backendLabel]) {
                self.backendLabel = backend;
                [self reloadSections];
                [self.tableView reloadData];
            }
        });
    });
}

- (void)reloadSections
{
    NSString *version = NSBundle.mainBundle.infoDictionary[@"CFBundleShortVersionString"] ?: @"1.0";
    NSString *build = NSBundle.mainBundle.infoDictionary[@"CFBundleVersion"] ?: @"1";
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier ?: @"com.mahiru.cleaner";
    NSString *group = cl_app_group() ?: @"未配置";
    self.sections = @[
        @[
            @{@"title": @"Cleaner 版本", @"value": [NSString stringWithFormat:@"v%@ (%@)", version, build]},
            @{@"title": @"Bundle ID", @"value": bundleID},
            @{@"title": @"App Group", @"value": group},
            @{@"title": @"沙盒后端", @"value": self.backendLabel ?: @"worse_query"},
            @{@"title": @"hotd0g 状态", @"value": cl_hotd0g_status_summary()},
        ],
        @[
            @{@"title": @"快捷指令", @"action": @"shortcuts-guide"},
        ],
        @[
            @{@"title": @"贡献者与致谢", @"action": @"contributors"},
            @{@"title": @"日志", @"action": @"log"},
        ],
    ];
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return (NSInteger)self.sections.count;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)self.sections[section].count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) return @"关于";
    if (section == 1) return @"自动化";
    return @"更多";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 2) return @"GPL-3.0-or-later";
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    static NSString *reuseID = @"CLSettingsCell";
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:reuseID];
    NSDictionary *row = self.sections[indexPath.section][indexPath.row];
    cell.textLabel.text = row[@"title"];
    cell.detailTextLabel.text = row[@"value"];
    cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
    BOOL hasAction = row[@"action"] != nil;
    cell.accessoryType = hasAction ? UITableViewCellAccessoryDisclosureIndicator : UITableViewCellAccessoryNone;
    cell.selectionStyle = hasAction ? UITableViewCellSelectionStyleDefault : UITableViewCellSelectionStyleNone;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSDictionary *row = self.sections[indexPath.section][indexPath.row];
    NSString *action = row[@"action"];
    if ([action isEqualToString:@"log"]) {
        [self.navigationController pushViewController:[CLLogViewController new] animated:YES];
        return;
    }
    if ([action isEqualToString:@"shortcuts-guide"]) {
        [self.navigationController pushViewController:[CLShortcutsGuideViewController new] animated:YES];
        return;
    }
    if ([action isEqualToString:@"contributors"]) {
        [self.navigationController pushViewController:[CLHoneycombContributorsViewController new] animated:YES];
        return;
    }
}

@end
