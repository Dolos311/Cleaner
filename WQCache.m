//
//  WQCache.m
//  Cleaner — Safe-mode Quick Clean
//  GPL-3.0-or-later.
//

#import "WQCache.h"
#import "WQDir.h"
#import "WQUI.h"
#import "WQAccess.h"
#import "WQLaunchServices.h"
#import "WQCacheSafety.h"
#import "CLCleanRules.h"
#import "CLAccessProvider.h"

#import <errno.h>
#import <sys/stat.h>

static NSString *const kCrashLogsPath =
    @"/private/var/containers/Shared/SystemGroup/systemgroup.com.apple.osanalytics/Library/Logs/CrashReporter";

@interface WQCacheTargetRecord : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *relativePath;
@property (nonatomic) BOOL existed;
@property (nonatomic) BOOL identityKnown;
@property (nonatomic) dev_t device;
@property (nonatomic) ino_t inode;
@property (nonatomic) mode_t mode;
@end
@implementation WQCacheTargetRecord
@end

@interface WQCacheItem : NSObject
@property (nonatomic, copy) NSString *name;
@property (nonatomic, copy, nullable) NSString *bundleID;
@property (nonatomic, copy) NSArray<NSString *> *targets;
@property (nonatomic) unsigned long long cacheBytes;
@property (nonatomic) unsigned long long tempBytes;
@property (nonatomic) unsigned long long protectedBytes;
@property (nonatomic) NSUInteger safeFileCount;
@property (nonatomic) NSUInteger protectedFileCount;
@property (nonatomic) BOOL limited;
@property (nonatomic) BOOL crashLogs;
@property (nonatomic) BOOL whitelisted;
@property (nonatomic, copy, nullable) NSString *containerPath;
@property (nonatomic) BOOL containerIdentityKnown;
@property (nonatomic) dev_t containerDevice;
@property (nonatomic) ino_t containerInode;
@property (nonatomic) mode_t containerMode;
@property (nonatomic, copy) NSArray<WQCacheTargetRecord *> *targetRecords;
@property (nonatomic, strong, nullable) CLCleanScanPreview *preview;
@property (nonatomic) BOOL selected;
@property (nonatomic, readonly) unsigned long long bytes;
@end

@implementation WQCacheItem
- (unsigned long long)bytes { return self.cacheBytes + self.tempBytes; }
@end

#pragma mark - Pre-clean Preview Controller

@interface CLCachePreviewViewController : UITableViewController
- (instancetype)initWithItem:(WQCacheItem *)item whitelistChanged:(void (^)(void))onWhitelistChanged;
@end

@implementation CLCachePreviewViewController {
    WQCacheItem *_item;
    void (^_onWhitelistChanged)(void);
}

- (instancetype)initWithItem:(WQCacheItem *)item whitelistChanged:(void (^)(void))onWhitelistChanged
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _item = item;
        _onWhitelistChanged = [onWhitelistChanged copy];
        self.title = [NSString stringWithFormat:@"%@ · 清理预览", item.name];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    if (_item.bundleID.length && !_item.crashLogs) {
        [self updateTrustButton];
    }
}

- (void)updateTrustButton
{
    BOOL trusted = cl_whitelist_contains(_item.bundleID);
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc]
        initWithTitle:trusted ? @"移出白名单" : @"加入白名单"
                style:UIBarButtonItemStylePlain
               target:self action:@selector(toggleTrust)];
}

- (void)toggleTrust
{
    if (!_item.bundleID.length) return;
    BOOL next = !cl_whitelist_contains(_item.bundleID);
    cl_whitelist_set_trusted(_item.bundleID, next);
    _item.whitelisted = next;
    [self updateTrustButton];
    if (_onWhitelistChanged) _onWhitelistChanged();
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 3; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return 1;
    if (section == 1) return MAX((NSInteger)1, (NSInteger)_item.preview.safeEntries.count);
    return MAX((NSInteger)1, (NSInteger)_item.preview.protectedEntries.count);
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) return @"安全模式摘要";
    if (section == 1) {
        return [NSString stringWithFormat:@"可安全清理（%lu 项 · %@）",
                (unsigned long)_item.safeFileCount, wq_size_text(_item.bytes)];
    }
    return [NSString stringWithFormat:@"已受保护数据（%lu 项 · %@）",
            (unsigned long)_item.protectedFileCount, wq_size_text(_item.protectedBytes)];
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"p"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"p"];
    UIListContentConfiguration *c = cell.defaultContentConfiguration;
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    if (indexPath.section == 0) {
        c.text = _item.whitelisted ? @"信任白名单应用（默认保护）" : @"Safe 模式已启用";
        c.secondaryText = _item.crashLogs
            ? @"仅清理系统崩溃日志目录中的文件。"
            : @"仅删除确认安全的缓存与临时文件；聊天记录、数据库、账号配置及未知文件默认受保护。";
        c.secondaryTextProperties.numberOfLines = 0;
        c.image = [UIImage systemImageNamed:_item.whitelisted ? @"shield.checkered" : @"checkmark.shield.fill"];
        cell.contentConfiguration = c;
        return cell;
    }
    if (indexPath.section == 1) {
        if (!_item.preview.safeEntries.count) {
            c.text = _item.crashLogs ? @"崩溃日志目录" : @"无可安全清理条目";
            c.secondaryText = _item.crashLogs ? wq_size_text(_item.bytes) : @"当前未发现可确认安全的缓存项";
            c.image = [UIImage systemImageNamed:@"info.circle"];
            cell.contentConfiguration = c;
            return cell;
        }
        CLCleanEntry *e = _item.preview.safeEntries[(NSUInteger)indexPath.row];
        c.text = e.relativePath;
        c.secondaryText = [NSString stringWithFormat:@"%@ · %lu 个文件 · %@",
                           e.reason, (unsigned long)e.fileCount, wq_size_text(e.bytes)];
        c.image = [UIImage systemImageNamed:e.isDirectory ? @"folder.fill" : @"doc"];
        cell.contentConfiguration = c;
        return cell;
    }
    if (!_item.preview.protectedEntries.count) {
        c.text = @"未在 Caches/tmp 中检测到需额外拦截的敏感文件";
        c.secondaryText = @"Documents、Preferences 等目录已自动隔离保护";
        c.image = [UIImage systemImageNamed:@"lock.shield"];
        cell.contentConfiguration = c;
        return cell;
    }
    CLCleanEntry *e = _item.preview.protectedEntries[(NSUInteger)indexPath.row];
    c.text = e.relativePath;
    c.secondaryText = [NSString stringWithFormat:@"%@ · %@", e.reason, wq_size_text(e.bytes)];
    c.image = [UIImage systemImageNamed:@"lock.fill"];
    cell.contentConfiguration = c;
    return cell;
}

@end

#pragma mark - Safety Helpers

static WQCacheTargetRecord *WQCacheTargetRecordForPath(NSString *path, NSString *relativePath)
{
    WQCacheTargetRecord *record = [WQCacheTargetRecord new];
    record.path = path;
    record.relativePath = relativePath;
    struct stat st = {0};
    if (wq_stat(path, &st)) {
        record.existed = YES;
        record.identityKnown = YES;
        record.device = st.st_dev;
        record.inode = st.st_ino;
        record.mode = st.st_mode & S_IFMT;
    }
    return record;
}

static void WQCacheCaptureContainerIdentity(WQCacheItem *item)
{
    struct stat st = {0};
    if (item.containerPath.length && wq_stat(item.containerPath, &st) && S_ISDIR(st.st_mode)) {
        item.containerIdentityKnown = YES;
        item.containerDevice = st.st_dev;
        item.containerInode = st.st_ino;
        item.containerMode = st.st_mode & S_IFMT;
    }
}

static BOOL WQCacheRecordIdentityMatches(WQCacheTargetRecord *record, NSString **reason)
{
    struct stat st = {0};
    BOOL exists = wq_stat(record.path, &st);
    if (!record.existed) {
        if (!exists) return YES;
        if (reason) *reason = [NSString stringWithFormat:@"%@ 在扫描后新出现", record.path.lastPathComponent];
        return NO;
    }
    if (!exists || !record.identityKnown ||
        st.st_dev != record.device || st.st_ino != record.inode ||
        (st.st_mode & S_IFMT) != record.mode) {
        if (reason) *reason = [NSString stringWithFormat:@"%@ 在扫描后发生变更", record.path.lastPathComponent];
        return NO;
    }
    return YES;
}

static BOOL WQCacheCrashPathIsSafe(NSString *path)
{
    NSString *expected = [kCrashLogsPath stringByStandardizingPath];
    return [[path stringByStandardizingPath] isEqualToString:expected] &&
           WQCacheSafetyHasNoSymlinkAncestry(path, YES) &&
           [WQCacheSafetyCanonicalPath(path) isEqualToString:expected];
}

static BOOL WQCacheValidateItem(WQCacheItem *item, NSString **reason)
{
    if (item.limited) {
        if (reason) *reason = @"扫描访问受限";
        return NO;
    }
    if (item.crashLogs) {
        if (item.targetRecords.count != 1 || !WQCacheCrashPathIsSafe(item.targets.firstObject)) {
            if (reason) *reason = @"崩溃日志路径校验失败";
            return NO;
        }
        return WQCacheRecordIdentityMatches(item.targetRecords.firstObject, reason);
    }
    if (!item.containerIdentityKnown || !WQCacheSafetyHasNoSymlinkAncestry(item.containerPath, NO)) {
        if (reason) *reason = @"应用容器身份或路径祖先不可信";
        return NO;
    }
    struct stat container = {0};
    if (!wq_stat(item.containerPath, &container) ||
        !S_ISDIR(container.st_mode) || container.st_dev != item.containerDevice ||
        container.st_ino != item.containerInode || (container.st_mode & S_IFMT) != item.containerMode) {
        if (reason) *reason = [NSString stringWithFormat:@"%@ 容器在扫描后发生变更", item.name];
        return NO;
    }
    NSString *label = wq_container_label(item.containerPath);
    if (!item.bundleID.length || ![label isEqualToString:item.bundleID]) {
        if (reason) *reason = [NSString stringWithFormat:@"%@ 容器标识不匹配", item.name];
        return NO;
    }
    for (WQCacheTargetRecord *record in item.targetRecords) {
        if (!WQCacheSafetyTargetMatchesContainer(record.path, item.containerPath, record.relativePath)) {
            if (reason) *reason = [NSString stringWithFormat:@"%@ 存在不安全路径或符号链接", record.relativePath];
            return NO;
        }
        if (!WQCacheRecordIdentityMatches(record, reason)) return NO;
    }
    return YES;
}

#pragma mark - Cells

@interface WQCleanerCell : UITableViewCell
@property (nonatomic, strong) UIImageView *checkView, *iconView;
@property (nonatomic, strong) UILabel *nameLabel, *detailLabel, *sizeLabel;
@property (nonatomic, strong) UIButton *previewButton;
@property (nonatomic, copy, nullable) void (^onPreviewTap)(void);
@end

@implementation WQCleanerCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        _checkView = [UIImageView new];
        _checkView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView = [UIImageView new];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.layer.cornerRadius = 8;
        _iconView.layer.cornerCurve = kCACornerCurveContinuous;
        _iconView.clipsToBounds = YES;
        _nameLabel = [UILabel new];
        _nameLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _detailLabel = [UILabel new];
        _detailLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _detailLabel.textColor = UIColor.secondaryLabelColor;
        _detailLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _sizeLabel = [UILabel new];
        _sizeLabel.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightSemibold];
        _sizeLabel.textAlignment = NSTextAlignmentRight;
        _previewButton = [UIButton buttonWithType:UIButtonTypeSystem];
        [_previewButton setImage:[UIImage systemImageNamed:@"info.circle"] forState:UIControlStateNormal];
        _previewButton.tintColor = UIColor.secondaryLabelColor;
        [_previewButton addTarget:self action:@selector(previewTapped) forControlEvents:UIControlEventTouchUpInside];

        for (UIView *v in @[_checkView, _iconView, _nameLabel, _detailLabel, _sizeLabel, _previewButton]) {
            v.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:v];
        }
        [_sizeLabel setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_sizeLabel setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_previewButton setContentCompressionResistancePriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];
        [_previewButton setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

        UILayoutGuide *m = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_checkView.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
            [_checkView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_checkView.widthAnchor constraintEqualToConstant:24],
            [_checkView.heightAnchor constraintEqualToConstant:24],
            [_iconView.leadingAnchor constraintEqualToAnchor:_checkView.trailingAnchor constant:12],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:36],
            [_iconView.heightAnchor constraintEqualToConstant:36],
            [_previewButton.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [_previewButton.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_previewButton.widthAnchor constraintEqualToConstant:28],
            [_previewButton.heightAnchor constraintEqualToConstant:28],
            [_sizeLabel.trailingAnchor constraintEqualToAnchor:_previewButton.leadingAnchor constant:-6],
            [_sizeLabel.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_sizeLabel.widthAnchor constraintGreaterThanOrEqualToConstant:68],
            [_nameLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12],
            [_nameLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_sizeLabel.leadingAnchor constant:-8],
            [_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:10],
            [_detailLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
            [_detailLabel.trailingAnchor constraintLessThanOrEqualToAnchor:_sizeLabel.leadingAnchor constant:-8],
            [_detailLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:2],
            [_detailLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-10],
        ]];
    }
    return self;
}

- (void)previewTapped
{
    if (_onPreviewTap) _onPreviewTap();
}

@end

@interface WQSummaryCell : UITableViewCell
@property (nonatomic, strong) UILabel *captionLabel, *totalLabel, *statusLabel;
@property (nonatomic, strong) UIProgressView *bar;
@property (nonatomic, strong) UIActivityIndicatorView *spinner;
@end

@implementation WQSummaryCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _captionLabel = [UILabel new];
        _captionLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleSubheadline];
        _captionLabel.textColor = UIColor.secondaryLabelColor;
        _totalLabel = [UILabel new];
        _totalLabel.font = [[UIFontMetrics metricsForTextStyle:UIFontTextStyleLargeTitle]
                            scaledFontForFont:[UIFont systemFontOfSize:34 weight:UIFontWeightBold]];
        _totalLabel.adjustsFontForContentSizeCategory = YES;
        _bar = [[UIProgressView alloc] initWithProgressViewStyle:UIProgressViewStyleDefault];
        _bar.progressTintColor = UIColor.systemBlueColor;
        _statusLabel = [UILabel new];
        _statusLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _statusLabel.textColor = UIColor.secondaryLabelColor;
        _statusLabel.numberOfLines = 0;
        _spinner = [[UIActivityIndicatorView alloc] initWithActivityIndicatorStyle:UIActivityIndicatorViewStyleMedium];
        _spinner.hidesWhenStopped = YES;
        UIStackView *captionRow = [[UIStackView alloc] initWithArrangedSubviews:@[_captionLabel, _spinner]];
        captionRow.spacing = 8;
        captionRow.alignment = UIStackViewAlignmentCenter;
        UIStackView *stack = [[UIStackView alloc] initWithArrangedSubviews:@[captionRow, _totalLabel, _bar, _statusLabel]];
        stack.axis = UILayoutConstraintAxisVertical;
        stack.spacing = 6;
        [stack setCustomSpacing:10 afterView:_totalLabel];
        stack.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:stack];
        UILayoutGuide *m = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [stack.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
            [stack.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [stack.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:14],
            [stack.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-14],
        ]];
    }
    return self;
}

@end

#pragma mark - Quick Clean Controller

@implementation WQCacheCleanerViewController {
    NSArray<WQCacheItem *> *_items;
    NSArray<WQCacheItem *> *_visibleItems;
    NSString *_query;
    NSString *_status;
    NSString *_result;
    BOOL _scanning, _cleaning, _scanLimited, _cleanRequiresRescan;
    float _cleanProgress;
    WQScanCancellation *_scanCancellation;
    WQScanCancellation *_cleanCancellation;
    NSUInteger _scanGeneration;
    NSTimeInterval _lastScanFinished;
    NSTimeInterval _lastStatusUIUpdate;
}

- (instancetype)init { return [super initWithStyle:UITableViewStyleInsetGrouped]; }

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"快捷清理";
    self.tableView.tableHeaderView = wq_device_header(self.view.bounds.size.width);
    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"搜索应用名称或包名";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(userRefresh) forControlEvents:UIControlEventValueChanged];
    [self scan];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    // Refresh whitelist flags when returning from Settings or Preview.
    for (WQCacheItem *it in _items) {
        if (!it.crashLogs && it.bundleID.length) {
            BOOL trusted = cl_whitelist_contains(it.bundleID);
            if (trusted != it.whitelisted) {
                it.whitelisted = trusted;
                if (trusted) it.selected = NO;
            }
        }
    }
    [self.tableView reloadData];
    [self updateButtons];

    if (_scanning && _scanCancellation.isCancelled) {
        [self scan];
        return;
    }
    if (!_scanning && !_cleaning && _lastScanFinished > 0 &&
        NSDate.date.timeIntervalSinceReferenceDate - _lastScanFinished > 90.0) {
        [self scan];
    }
}

- (void)dealloc
{
    [_scanCancellation cancel];
    [_cleanCancellation cancel];
}

- (NSArray<WQCacheItem *> *)visibleItems
{
    return _visibleItems ?: @[];
}

- (void)rebuildVisibleItems
{
    if (!_query.length) {
        _visibleItems = _items;
        return;
    }
    _visibleItems = [_items filteredArrayUsingPredicate:[NSPredicate predicateWithBlock:^BOOL(WQCacheItem *it, NSDictionary *__unused b) {
        return [it.name localizedCaseInsensitiveContainsString:self->_query] ||
               (it.bundleID && [it.bundleID localizedCaseInsensitiveContainsString:self->_query]);
    }]];
}

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
    _query = [searchController.searchBar.text stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    [self rebuildVisibleItems];
    [self.tableView reloadData];
    [self updateButtons];
}

- (void)setStatusThrottled:(NSString *)status force:(BOOL)force
{
    NSTimeInterval now = CFAbsoluteTimeGetCurrent();
    if (!force && now - _lastStatusUIUpdate < 0.15) return;
    _lastStatusUIUpdate = now;
    _status = status;
    [self.tableView reloadSections:[NSIndexSet indexSetWithIndex:0] withRowAnimation:UITableViewRowAnimationNone];
}

- (NSArray<UIBarButtonItem *> *)withSettingsItem:(NSArray<UIBarButtonItem *> *)items
{
    for (UIBarButtonItem *existing in self.navigationItem.rightBarButtonItems) {
        if (existing.tag == 0x53455454) {
            return [@[existing] arrayByAddingObjectsFromArray:items];
        }
    }
    return items;
}

- (void)updateButtons
{
    if (_scanning) {
        UIBarButtonItem *stop = [[UIBarButtonItem alloc] initWithTitle:@"停止扫描" style:UIBarButtonItemStylePlain
                                                                 target:self action:@selector(stopScan)];
        self.navigationItem.rightBarButtonItems = [self withSettingsItem:@[stop]];
        return;
    }
    if (_cleaning) {
        UIBarButtonItem *stop = [[UIBarButtonItem alloc] initWithTitle:@"停止" style:UIBarButtonItemStylePlain
                                                                 target:self action:@selector(stopClean)];
        self.navigationItem.rightBarButtonItems = [self withSettingsItem:@[stop]];
        return;
    }
    NSUInteger n = 0;
    unsigned long long selBytes = 0;
    for (WQCacheItem *it in _items) {
        if (it.selected) {
            n++;
            selBytes += it.bytes;
        }
    }
    NSString *cleanTitle = selBytes > 0 ? [NSString stringWithFormat:@"清理（%@）", wq_size_text(selBytes)] : @"清理";
    UIBarButtonItem *clean = [[UIBarButtonItem alloc] initWithTitle:cleanTitle style:wq_primary_button_style()
                                                             target:self action:@selector(confirmClean)];
    clean.enabled = n > 0 && !_cleanRequiresRescan;
    NSArray *visible = self.visibleItems;
    BOOL allVisible = visible.count > 0;
    for (WQCacheItem *it in visible) {
        if (!it.limited && !it.whitelisted && !it.selected) { allVisible = NO; break; }
    }
    __weak typeof(self) weakSelf = self;
    UIAction *all = [UIAction actionWithTitle:@"全选安全项" image:[UIImage systemImageNamed:@"checkmark.circle"]
                                   identifier:nil handler:^(UIAction *__unused a) {
        [weakSelf selectWhere:^BOOL(WQCacheItem *it) { return !it.whitelisted; }];
    }];
    UIAction *none = [UIAction actionWithTitle:@"全不选" image:[UIImage systemImageNamed:@"circle"]
                                    identifier:nil handler:^(UIAction *__unused a) {
        [weakSelf selectWhere:^BOOL(WQCacheItem *__unused it) { return NO; }];
    }];
    UIAction *large = [UIAction actionWithTitle:@"只选大缓存（50 MB+）" image:[UIImage systemImageNamed:@"arrow.up.circle"]
                                      identifier:nil handler:^(UIAction *__unused a) {
        [weakSelf selectWhere:^BOOL(WQCacheItem *it) { return !it.whitelisted && it.bytes >= 50ull * 1000 * 1000; }];
    }];
    all.state = allVisible ? UIMenuElementStateOn : UIMenuElementStateOff;
    UIBarButtonItem *select = [[UIBarButtonItem alloc] initWithTitle:@"选择"
                                                                menu:[UIMenu menuWithChildren:@[all, none, large]]];
    select.enabled = visible.count > 0;
    self.navigationItem.rightBarButtonItems = [self withSettingsItem:@[clean, select]];
}

- (void)stopScan
{
    [_scanCancellation cancel];
    _scanning = NO;
    _status = @"扫描已取消";
    [self.refreshControl endRefreshing];
    [self.tableView reloadData];
    [self updateButtons];
}

- (void)userRefresh
{
    wq_enumerate_invalidate();
    wq_display_names_reset_miss();
    [self scan];
}

- (void)scan
{
    [_scanCancellation cancel];
    WQScanCancellation *cancellation = [WQScanCancellation new];
    _scanCancellation = cancellation;
    NSUInteger generation = ++_scanGeneration;
    _scanning = YES;
    _scanLimited = NO;
    _cleanRequiresRescan = NO;
    _result = nil;
    [self updateButtons];
    [self setStatusThrottled:@"正在查找应用容器…" force:YES];

    dispatch_async(wq_io(), ^{
        CLAccessCapabilityReport *accessReport = cl_access_probe(NO);
        if (!accessReport.worseQueryAvailable && !accessReport.hotd0gPayloadIntegrated) {
            dispatch_async(dispatch_get_main_queue(), ^{
                if (generation != self->_scanGeneration || cancellation.isCancelled) return;
                self->_items = @[];
                [self rebuildVisibleItems];
                self->_scanning = NO;
                self->_scanLimited = YES;
                self->_status = @"当前未检测到 App Group 权限，处于标准沙盒模式，无法扫描其他应用缓存。请使用支持保留 App Group 的工具签名后重试。";
                [self.refreshControl endRefreshing];
                [self.tableView reloadData];
                [self updateButtons];
            });
            return;
        }

        NSMutableArray<WQCacheItem *> *items = [NSMutableArray new];
        BOOL scanLimited = NO;
        NSUInteger failedEnumerations = 0;
        NSUInteger limitedContainers = 0;

        NSArray *roots = @[@"/private/var/mobile/Containers/Data/Application",
                           @"/private/var/mobile/Containers/Data/PluginKitPlugin"];
        for (NSString *root in roots) {
            if (cancellation.isCancelled) return;
            NSString *kind = [root.lastPathComponent isEqualToString:@"Application"] ? @"应用" : @"扩展";
            NSArray *containers = wq_enumerate(root, 0, cancellation, ^(int64_t done, int64_t total, NSUInteger __unused f) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (generation != self->_scanGeneration || cancellation.isCancelled) return;
                    long long pct = total > 0 ? (long long)(done * 100 / total) : 0;
                    [self setStatusThrottled:[NSString stringWithFormat:@"正在枚举%@… %lld%%", kind, pct] force:NO];
                });
            });
            if (!containers) {
                if (cancellation.isCancelled) return;
                scanLimited = YES;
                failedEnumerations++;
                wq_log(@"cache scan: %@ container enumeration failed", kind);
                continue;
            }
            if (!cancellation.isCancelled && !wq_display_names_loaded()) {
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (generation != self->_scanGeneration || cancellation.isCancelled) return;
                    [self setStatusThrottled:@"正在读取应用名称…" force:YES];
                });
                wq_load_display_names();
            }

            NSUInteger idx = 0;
            for (NSString *c in containers) {
                if (cancellation.isCancelled) return;
                idx++;
                if (idx == 1 || idx % 8 == 0 || idx == containers.count) {
                    NSUInteger cur = idx, totalC = containers.count;
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (generation != self->_scanGeneration || cancellation.isCancelled) return;
                        [self setStatusThrottled:[NSString stringWithFormat:@"Safe 模式分析%@ %lu/%lu…",
                                                  kind, (unsigned long)cur, (unsigned long)totalC] force:NO];
                    });
                }

                BOOL safeContainer = WQCacheSafetyHasNoSymlinkAncestry(c, NO);
                BOOL granted = safeContainer && wq_grant(c);
                if (!granted || !safeContainer) {
                    scanLimited = YES;
                    limitedContainers++;
                    continue;
                }

                NSString *bid = wq_container_label(c);
                BOOL trusted = cl_whitelist_contains(bid);
                CLCleanScanPreview *preview = cl_scan_safe_preview(c, trusted, cancellation);
                if (cancellation.isCancelled) return;
                if (!preview) {
                    scanLimited = YES;
                    continue;
                }
                if (preview.limited) scanLimited = YES;

                unsigned long long totalSafe = preview.safeCacheBytes + preview.safeTempBytes;
                if (!preview.limited && totalSafe < 64 * 1024 && preview.protectedFileCount == 0) continue;

                NSString *caches = [c stringByAppendingPathComponent:@"Library/Caches"];
                NSString *tmp = [c stringByAppendingPathComponent:@"tmp"];

                WQCacheItem *item = [WQCacheItem new];
                item.bundleID = bid;
                if (bid) (void)wq_app_icon(bid);
                item.name = wq_display_name(bid) ?: bid ?: c.lastPathComponent;
                item.targets = @[caches, tmp];
                item.cacheBytes = preview.safeCacheBytes;
                item.tempBytes = preview.safeTempBytes;
                item.protectedBytes = preview.protectedBytes;
                item.safeFileCount = preview.safeFileCount;
                item.protectedFileCount = preview.protectedFileCount;
                item.limited = preview.limited;
                item.whitelisted = trusted;
                item.preview = preview;
                item.containerPath = c;
                item.targetRecords = @[
                    WQCacheTargetRecordForPath(caches, @"Library/Caches"),
                    WQCacheTargetRecordForPath(tmp, @"tmp"),
                ];
                WQCacheCaptureContainerIdentity(item);
                if (!bid.length || !item.containerIdentityKnown) {
                    item.limited = YES;
                    scanLimited = YES;
                }
                item.selected = !item.limited && !item.whitelisted && item.bytes > 0;
                [items addObject:item];
            }
        }

        if (cancellation.isCancelled) return;
        unsigned long long crash = 0;
        BOOL crashReachable = wq_system_areas_reachable();
        BOOL safeCrashPath = crashReachable && WQCacheCrashPathIsSafe(kCrashLogsPath);
        if (safeCrashPath) {
            WQMeasureResult mr = wq_measure_tree(kCrashLogsPath, cancellation, &crash);
            if (mr == WQMeasureResultCancelled) return;
            if (mr == WQMeasureResultKnown && crash > 0) {
                WQCacheItem *logs = [WQCacheItem new];
                logs.name = @"系统崩溃日志";
                logs.targets = @[kCrashLogsPath];
                logs.cacheBytes = crash;
                logs.safeFileCount = 1;
                logs.crashLogs = YES;
                logs.targetRecords = @[WQCacheTargetRecordForPath(kCrashLogsPath, nil)];
                logs.selected = YES;
                [items addObject:logs];
            }
        }

        [items sortUsingComparator:^NSComparisonResult(WQCacheItem *a, WQCacheItem *b) {
            if (a.whitelisted != b.whitelisted) return a.whitelisted ? NSOrderedDescending : NSOrderedAscending;
            return a.bytes > b.bytes ? NSOrderedAscending : (a.bytes < b.bytes ? NSOrderedDescending : NSOrderedSame);
        }];

        NSString *note = nil;
        if (scanLimited && (failedEnumerations || limitedContainers)) {
            note = [NSString stringWithFormat:@"部分目录访问受限（%lu 个枚举失败，%lu 个容器受限），已自动保护受限项。",
                    (unsigned long)failedEnumerations, (unsigned long)limitedContainers];
        } else if (!items.count) {
            note = @"未发现需要清理的安全缓存。";
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            if (generation != self->_scanGeneration || cancellation.isCancelled) return;
            self->_items = items;
            [self rebuildVisibleItems];
            self->_scanning = NO;
            self->_scanLimited = scanLimited;
            self->_status = note;
            self->_lastScanFinished = NSDate.date.timeIntervalSinceReferenceDate;
            [self.refreshControl endRefreshing];
            [self.tableView reloadData];
            [self updateButtons];
        });
    });
}

#pragma mark - Table

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 2; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return section == 0 ? 1 : (NSInteger)self.visibleItems.count;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0 || !_items.count) return nil;
    NSUInteger appCount = 0;
    for (WQCacheItem *it in _items) {
        if (!it.crashLogs) appCount++;
    }
    NSUInteger shown = self.visibleItems.count;
    return _query.length ? [NSString stringWithFormat:@"筛选结果 %lu / %lu", (unsigned long)shown, (unsigned long)_items.count]
                         : [NSString stringWithFormat:@"已扫描 %lu 个应用（Safe 模式）", (unsigned long)appCount];
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 0 || !_items.count) return nil;
    return @"Safe 模式仅清理可确认安全的缓存与临时文件，聊天记录、数据库、账号配置及未知文件均默认保护。点击右侧信息图标可查看清理前预览。";
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (indexPath.section == 0) {
        WQSummaryCell *cell = [tableView dequeueReusableCellWithIdentifier:@"summary"]
            ?: [[WQSummaryCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"summary"];
        unsigned long long total = 0, selected = 0;
        NSUInteger n = 0, totalFiles = 0;
        for (WQCacheItem *it in _items) {
            total += it.bytes;
            if (it.selected) {
                selected += it.bytes;
                totalFiles += it.safeFileCount;
                n++;
            }
        }
        BOOL busy = _scanning || _cleaning;
        cell.captionLabel.text = _cleaning ? @"Safe 模式清理中" : (_scanning ? @"Safe 模式扫描中" : @"可安全释放空间");
        if (busy) [cell.spinner startAnimating]; else [cell.spinner stopAnimating];
        cell.totalLabel.text = (_scanning && !_items.count) ? @"–" : wq_size_text(total);
        if (_cleaning) {
            cell.bar.progress = _cleanProgress;
        } else {
            cell.bar.progress = total ? (float)((double)selected / (double)total) : 0;
        }
        cell.bar.hidden = _scanning && !_items.count;
        cell.statusLabel.text = _status ?: _result
            ?: [NSString stringWithFormat:@"已选 %lu 项（约 %lu 个文件），共 %@",
                (unsigned long)n, (unsigned long)totalFiles, wq_size_text(selected)];
        return cell;
    }

    WQCleanerCell *cell = [tableView dequeueReusableCellWithIdentifier:@"item"]
        ?: [[WQCleanerCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:@"item"];
    WQCacheItem *item = self.visibleItems[(NSUInteger)indexPath.row];
    cell.nameLabel.text = item.whitelisted ? [item.name stringByAppendingString:@" · 已信任"] : item.name;
    if (item.crashLogs) {
        cell.detailLabel.text = @"系统崩溃日志 · 可清理";
    } else {
        NSMutableArray<NSString *> *parts = [NSMutableArray new];
        [parts addObject:[NSString stringWithFormat:@"缓存 %@ · 临时 %@",
                          wq_size_text(item.cacheBytes), wq_size_text(item.tempBytes)]];
        if (item.safeFileCount > 0) [parts addObject:[NSString stringWithFormat:@"%lu 文件", (unsigned long)item.safeFileCount]];
        if (item.protectedFileCount > 0) [parts addObject:[NSString stringWithFormat:@"已保护 %lu 项", (unsigned long)item.protectedFileCount]];
        if (item.limited) [parts addObject:@"访问受限"];
        cell.detailLabel.text = [parts componentsJoinedByString:@" · "];
    }
    cell.sizeLabel.text = wq_size_text(item.bytes);
    cell.iconView.image = wq_app_icon(item.bundleID)
        ?: [UIImage systemImageNamed:item.bundleID ? @"app.dashed" : @"exclamationmark.triangle"];
    cell.iconView.tintColor = UIColor.secondaryLabelColor;
    cell.checkView.image = [UIImage systemImageNamed:item.selected ? @"checkmark.circle.fill" : @"circle"];
    cell.checkView.tintColor = item.selected ? UIColor.systemBlueColor : UIColor.tertiaryLabelColor;

    __weak typeof(self) weakSelf = self;
    cell.onPreviewTap = ^{
        [weakSelf openPreviewForItem:item];
    };
    return cell;
}

- (void)openPreviewForItem:(WQCacheItem *)item
{
    __weak typeof(self) weakSelf = self;
    CLCachePreviewViewController *vc = [[CLCachePreviewViewController alloc] initWithItem:item whitelistChanged:^{
        [weakSelf.tableView reloadData];
        [weakSelf updateButtons];
    }];
    [self.navigationController pushViewController:vc animated:YES];
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section == 0 || _scanning || _cleaning) return;
    WQCacheItem *item = self.visibleItems[(NSUInteger)indexPath.row];
    if (item.limited) {
        wq_alert(self, @"访问受限", @"该容器权限或身份信息不完整，为防止误删已默认跳过。请关闭目标应用后下拉刷新重试。");
        return;
    }
    if (item.bytes == 0) {
        [self openPreviewForItem:item];
        return;
    }
    item.selected = !item.selected;
    [tableView reloadRowsAtIndexPaths:@[indexPath, [NSIndexPath indexPathForRow:0 inSection:0]]
                     withRowAnimation:UITableViewRowAnimationNone];
    [self updateButtons];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
    contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath point:(CGPoint)point
{
    if (indexPath.section == 0 || _scanning || _cleaning) return nil;
    WQCacheItem *item = self.visibleItems[(NSUInteger)indexPath.row];
    __weak typeof(self) weakSelf = self;
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil
                                                    actionProvider:^UIMenu *(NSArray<UIMenuElement *> *__unused suggested) {
        NSMutableArray *actions = [NSMutableArray new];
        [actions addObject:[UIAction actionWithTitle:@"清理前预览" image:[UIImage systemImageNamed:@"eye"]
                                          identifier:nil handler:^(UIAction *__unused a) {
            [weakSelf openPreviewForItem:item];
        }]];
        if (item.bundleID.length && !item.crashLogs) {
            BOOL trusted = cl_whitelist_contains(item.bundleID);
            [actions addObject:[UIAction actionWithTitle:trusted ? @"移出信任白名单" : @"加入信任白名单"
                                                   image:[UIImage systemImageNamed:trusted ? @"shield.slash" : @"shield.checkered"]
                                              identifier:nil handler:^(UIAction *__unused a) {
                cl_whitelist_set_trusted(item.bundleID, !trusted);
                item.whitelisted = !trusted;
                if (item.whitelisted) item.selected = NO;
                [weakSelf.tableView reloadData];
                [weakSelf updateButtons];
            }]];
        }
        if (item.containerPath.length) {
            [actions addObject:[UIAction actionWithTitle:@"在文件管理中打开" image:[UIImage systemImageNamed:@"folder"]
                                              identifier:nil handler:^(UIAction *__unused a) {
                [weakSelf.navigationController pushViewController:[[WQDirViewController alloc] initWithPath:item.containerPath title:item.name] animated:YES];
            }]];
        }
        return [UIMenu menuWithTitle:item.name children:actions];
    }];
}

#pragma mark - Actions

- (void)selectWhere:(BOOL (^)(WQCacheItem *item))rule
{
    for (WQCacheItem *it in self.visibleItems) {
        it.selected = !it.limited && it.bytes > 0 && rule(it);
    }
    [self.tableView reloadData];
    [self updateButtons];
}

- (void)stopClean
{
    [_cleanCancellation cancel];
    [self setStatusThrottled:@"正在等待当前项安全完成并停止…" force:YES];
}

- (void)confirmClean
{
    NSMutableArray<WQCacheItem *> *selected = [NSMutableArray new];
    unsigned long long selBytes = 0;
    NSUInteger selFiles = 0;
    for (WQCacheItem *item in _items) {
        if (!item.selected) continue;
        [selected addObject:item];
        selBytes += item.bytes;
        selFiles += item.safeFileCount;
    }
    if (!selected.count) return;
    NSString *msg = [NSString stringWithFormat:@"即将以 Safe 模式清理 %lu 个项目（约 %lu 个文件，预计释放 %@）。\n\n仅删除确认安全的缓存/临时文件，聊天记录、数据库与账号配置受保护。请先关闭正在运行的应用。",
                     (unsigned long)selected.count, (unsigned long)selFiles, wq_size_text(selBytes)];
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"确认快捷清理？" message:msg
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"开始清理" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *__unused a) {
        [self clean];
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)clean
{
    NSArray<WQCacheItem *> *selected = [_items filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"selected == YES"]];
    if (!selected.count) return;
    WQScanCancellation *cancellation = [WQScanCancellation new];
    _cleanCancellation = cancellation;
    _cleaning = YES;
    _cleanProgress = 0.0f;
    [self updateButtons];
    [self setStatusThrottled:@"正在校验目标安全性…" force:YES];

    dispatch_async(wq_io(), ^{
        unsigned long long freed = 0;
        NSUInteger deletedFiles = 0;
        NSMutableArray<NSString *> *failures = [NSMutableArray new];
        BOOL cancelled = NO;

        NSUInteger idx = 0;
        for (WQCacheItem *item in selected) {
            if (cancellation.isCancelled) { cancelled = YES; break; }
            idx++;
            float progress = (float)idx / (float)selected.count;
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_cleanProgress = progress;
                WQSummaryCell *sumCell = (WQSummaryCell *)[self.tableView cellForRowAtIndexPath:[NSIndexPath indexPathForRow:0 inSection:0]];
                if ([sumCell isKindOfClass:WQSummaryCell.class]) {
                    [sumCell.bar setProgress:progress animated:YES];
                }
                [self setStatusThrottled:[NSString stringWithFormat:@"正在清理 (%lu/%lu)：%@",
                                          (unsigned long)idx, (unsigned long)selected.count, item.name] force:YES];
            });

            NSString *reason = nil;
            if (!WQCacheValidateItem(item, &reason)) {
                NSString *err = [NSString stringWithFormat:@"%@：%@", item.name, reason ?: @"安全校验未通过"];
                [failures addObject:err];
                cl_history_record(@"快捷清理", item.name, NO, 0, err);
                continue;
            }

            if (item.crashLogs) {
                unsigned long long itemFreed = 0;
                BOOL ok = wq_purge_contents_cancellable(kCrashLogsPath, &itemFreed, cancellation);
                freed += itemFreed;
                if (ok) deletedFiles++;
                else if (!cancellation.isCancelled) [failures addObject:@"系统崩溃日志：部分日志未能移除"];
                cl_history_record(@"快捷清理", item.name, ok, itemFreed, ok ? nil : @"部分日志未能移除");
                continue;
            }

            unsigned long long itemFreed = 0;
            NSUInteger itemDeleted = 0;
            NSArray<NSString *> *itemFailures = nil;
            BOOL ok = cl_clean_safe_entries(item.containerPath, item.preview.safeEntries ?: @[], cancellation,
                                            &itemFreed, &itemDeleted, &itemFailures);
            freed += itemFreed;
            deletedFiles += itemDeleted;
            if (itemFailures.count) [failures addObjectsFromArray:itemFailures];
            cl_history_record(@"快捷清理", item.name, ok, itemFreed,
                              itemFailures.count ? [itemFailures componentsJoinedByString:@"；"] : nil);
            if (cancellation.isCancelled) { cancelled = YES; break; }
        }

        dispatch_async(dispatch_get_main_queue(), ^{
            self->_cleaning = NO;
            self->_cleanCancellation = nil;
            self->_cleanProgress = 1.0f;
            UINotificationFeedbackGenerator *haptic = [UINotificationFeedbackGenerator new];
            if (cancelled) {
                [haptic notificationOccurred:UINotificationFeedbackTypeWarning];
                self->_result = [NSString stringWithFormat:@"已停止清理，已释放 %@（%lu 个文件）。",
                                 wq_size_text(freed), (unsigned long)deletedFiles];
            } else if (failures.count) {
                [haptic notificationOccurred:UINotificationFeedbackTypeWarning];
                self->_result = [NSString stringWithFormat:@"已释放 %@（%lu 个文件），%lu 项失败或受保护（详情见日志/历史）。",
                                 wq_size_text(freed), (unsigned long)deletedFiles, (unsigned long)failures.count];
            } else {
                [haptic notificationOccurred:UINotificationFeedbackTypeSuccess];
                self->_result = [NSString stringWithFormat:@"清理完成，共释放 %@（%lu 个文件）。",
                                 wq_size_text(freed), (unsigned long)deletedFiles];
            }
            [self scan];
        });
    });
}

@end
