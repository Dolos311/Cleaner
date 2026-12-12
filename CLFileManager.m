//
//  CLFileManager.m
//  Cleaner
//
//  File manager root, clipboard, file info inspector, and operation history UI.
//  GPL-3.0-or-later.
//

#import "CLFileManager.h"
#import "CLAccessProvider.h"
#import "WQAccess.h"
#import "WQDir.h"
#import "WQUI.h"
#import <sys/stat.h>
#import <unistd.h>

#pragma mark - Clipboard

@implementation CLFileClipboard

+ (instancetype)shared
{
    static CLFileClipboard *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        instance = [CLFileClipboard new];
        instance.paths = @[];
    });
    return instance;
}

- (void)setPaths:(NSArray<NSString *> *)paths operation:(CLClipboardOperation)operation
{
    self.paths = paths ?: @[];
    self.operation = operation;
}

- (void)clear
{
    self.paths = @[];
}

- (BOOL)hasItems
{
    return self.paths.count > 0;
}

- (NSString *)summaryText
{
    if (!self.paths.count) return @"";
    NSString *verb = self.operation == CLClipboardMove ? @"待移动" : @"已复制";
    if (self.paths.count == 1) {
        return [NSString stringWithFormat:@"%@: %@", verb, self.paths.firstObject.lastPathComponent];
    }
    return [NSString stringWithFormat:@"%@ %lu 个项目", verb, (unsigned long)self.paths.count];
}

@end

#pragma mark - File Manager Root

@interface CLFileLocation : NSObject
@property (nonatomic, copy) NSString *title;
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *symbol;
@property (nonatomic, copy) NSString *subtitle;
@property (nonatomic) BOOL reachable;
@property (nonatomic) BOOL checked;
@end

@implementation CLFileLocation
@end

@implementation CLFileManagerRootViewController {
    NSArray<CLFileLocation *> *_sandboxLocations;
    NSArray<CLFileLocation *> *_systemLocations;
    CLAccessCapabilityReport *_report;
}

- (instancetype)init
{
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"文件管理";
    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(refreshCapabilities) forControlEvents:UIControlEventValueChanged];

    NSString *home = NSHomeDirectory();
    NSString *backups = wq_backup_root();
    NSString *appBackups = wq_app_backup_root();

    CLFileLocation *(^loc)(NSString *, NSString *, NSString *, NSString *) =
        ^CLFileLocation *(NSString *title, NSString *path, NSString *symbol, NSString *sub) {
        CLFileLocation *l = [CLFileLocation new];
        l.title = title;
        l.path = path;
        l.symbol = symbol;
        l.subtitle = sub;
        return l;
    };

    _sandboxLocations = @[
        loc(@"应用沙盒 (Cleaner)", home, @"folder.badge.person.crop", @"可读可写 · 本应用私有目录"),
        loc(@"文件备份", backups, @"clock.arrow.circlepath", @"删除与覆盖前的自动备份"),
        loc(@"应用备份", appBackups, @"square.stack.3d.down.right", @"已备份的应用 Documents / Library"),
    ];

    NSMutableArray<CLFileLocation *> *sys = [NSMutableArray arrayWithArray:@[
        loc(@"应用数据容器", @"/private/var/mobile/Containers/Data/Application", @"square.grid.2x2", @"第三方及系统应用数据"),
        loc(@"应用分组 (App Group)", @"/private/var/mobile/Containers/Shared/AppGroup", @"square.stack.3d.up", @"共享容器数据"),
        loc(@"扩展插件 (PluginKit)", @"/private/var/mobile/Containers/Data/PluginKitPlugin", @"puzzlepiece.extension", @"系统扩展与小组件"),
        loc(@"系统守护进程", @"/private/var/mobile/Containers/Data/InternalDaemon", @"gearshape.2", @"InternalDaemon 容器"),
        loc(@"媒体目录 (Media)", @"/private/var/mobile/Media", @"photo.on.rectangle.angled", @"需 hotd0g 扩展权限（不含系统受限区）"),
        loc(@"用户库目录 (Library)", @"/private/var/mobile/Library", @"books.vertical", @"需 hotd0g 扩展权限（已排除 Keychain/TCC/Health）"),
    ]];
    if (wq_system_areas_reachable()) {
        [sys addObject:loc(@"系统数据容器", @"/private/var/containers/Data/System", @"cpu", @"iOS 27+ 系统容器")];
    }
    _systemLocations = sys;

    [self refreshCapabilities];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self refreshCapabilities];
}

- (void)refreshCapabilities
{
    dispatch_async(wq_io(), ^{
        [NSFileManager.defaultManager createDirectoryAtPath:wq_backup_root() withIntermediateDirectories:YES attributes:nil error:nil];
        [NSFileManager.defaultManager createDirectoryAtPath:wq_app_backup_root() withIntermediateDirectories:YES attributes:nil error:nil];
        CLAccessCapabilityReport *report = cl_access_probe(NO);
        for (CLFileLocation *l in self->_sandboxLocations) {
            struct stat st;
            l.reachable = lstat(l.path.fileSystemRepresentation, &st) == 0 && S_ISDIR(st.st_mode);
            l.checked = YES;
        }
        for (CLFileLocation *l in self->_systemLocations) {
            struct stat st;
            BOOL exists = lstat(l.path.fileSystemRepresentation, &st) == 0;
            BOOL ok = NO;
            if (exists) {
                if ([l.path containsString:@"/Containers/"]) {
                    ok = report.worseQueryProbedContainerAccess || wq_list(l.path, NULL) != nil;
                } else {
                    ok = wq_list(l.path, NULL) != nil;
                }
            }
            l.reachable = ok;
            l.checked = YES;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_report = report;
            [self.refreshControl endRefreshing];
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return 3;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return (NSInteger)_sandboxLocations.count;
    if (section == 1) return (NSInteger)_systemLocations.count;
    return 2;
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) return @"本地与备份目录";
    if (section == 1) return @"系统与容器位置";
    return @"工具与记录";
}

- (NSString *)tableView:(UITableView *)tableView titleForFooterInSection:(NSInteger)section
{
    if (section == 1 && _report) {
        return [NSString stringWithFormat:@"%@。未获系统授权的目录不会伪装为可访问。", _report.summaryText];
    }
    return nil;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"fm"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"fm"];
    UIListContentConfiguration *c = cell.defaultContentConfiguration;
    if (indexPath.section < 2) {
        NSArray<CLFileLocation *> *arr = indexPath.section == 0 ? _sandboxLocations : _systemLocations;
        CLFileLocation *loc = arr[(NSUInteger)indexPath.row];
        c.text = loc.title;
        NSString *statusTag = !loc.checked ? @"检测中…" : (loc.reachable ? @"可访问" : @"当前受限");
        c.secondaryText = [NSString stringWithFormat:@"%@ · %@", statusTag, loc.subtitle];
        c.secondaryTextProperties.color = loc.reachable ? UIColor.secondaryLabelColor : UIColor.systemOrangeColor;
        c.image = [UIImage systemImageNamed:loc.symbol];
        c.imageProperties.tintColor = loc.reachable ? UIColor.systemBlueColor : UIColor.secondaryLabelColor;
    } else if (indexPath.row == 0) {
        c.text = @"前往指定路径…";
        c.secondaryText = @"输入绝对路径直接浏览或打开文件";
        c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        c.image = [UIImage systemImageNamed:@"arrow.right.circle"];
        c.imageProperties.tintColor = UIColor.systemBlueColor;
    } else {
        c.text = @"操作历史与任务记录";
        c.secondaryText = [NSString stringWithFormat:@"共 %lu 条记录", (unsigned long)cl_history_records().count];
        c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        c.image = [UIImage systemImageNamed:@"list.bullet.rectangle"];
        c.imageProperties.tintColor = UIColor.systemBlueColor;
    }
    cell.contentConfiguration = c;
    cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (indexPath.section < 2) {
        NSArray<CLFileLocation *> *arr = indexPath.section == 0 ? _sandboxLocations : _systemLocations;
        CLFileLocation *loc = arr[(NSUInteger)indexPath.row];
        if (loc.checked && !loc.reachable) {
            wq_alert(self, @"当前环境无权限访问",
                     [NSString stringWithFormat:@"路径：%@\n\n当前权限模式（%@）无法读取该目录。Cleaner 不会伪装可访问，请在“设置 -> 访问权限诊断”查看详情。",
                      loc.path, _report.activeBackendName ?: @"沙盒模式"]);
            return;
        }
        WQDirViewController *dir = [[WQDirViewController alloc] initWithPath:loc.path title:loc.title];
        [self.navigationController pushViewController:dir animated:YES];
        return;
    }
    if (indexPath.row == 0) {
        [self promptGoToPath];
        return;
    }
    [self.navigationController pushViewController:[CLHistoryViewController new] animated:YES];
}

- (void)promptGoToPath
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"前往路径"
                                                                   message:@"输入文件夹或文件的绝对路径"
                                                            preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *f) {
        f.text = UIPasteboard.generalPasteboard.hasStrings && [UIPasteboard.generalPasteboard.string hasPrefix:@"/"]
            ? UIPasteboard.generalPasteboard.string : NSHomeDirectory();
        f.autocapitalizationType = UITextAutocapitalizationTypeNone;
        f.autocorrectionType = UITextAutocorrectionTypeNo;
        f.clearButtonMode = UITextFieldViewModeAlways;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"打开" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
        NSString *path = alert.textFields.firstObject.text.stringByStandardizingPath;
        if (![path hasPrefix:@"/"]) return;
        dispatch_async(wq_io(), ^{
            struct stat st;
            BOOL exists = wq_stat(path, &st);
            BOOL isDir = exists && S_ISDIR(st.st_mode);
            BOOL isLink = exists && S_ISLNK(st.st_mode);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (!exists) {
                    wq_alert(self, @"路径不存在或无权限", path);
                    return;
                }
                if (isLink) {
                    wq_alert(self, @"符号链接保护", @"Cleaner 不跟随符号链接直接打开目标，请手动输入实际目标路径。");
                    return;
                }
                if (!isDir) {
                    wq_alert(self, @"非目录路径", @"请在所在父目录中点按该文件打开预览或编辑器。");
                    return;
                }
                [self.navigationController pushViewController:[[WQDirViewController alloc] initWithPath:path title:nil] animated:YES];
            });
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end

#pragma mark - File Info Inspector

@implementation CLFileInfoViewController {
    NSString *_path;
    NSArray<NSArray<NSString *> *> *_rows;
    BOOL _measuringDir;
}

- (instancetype)initWithPath:(NSString *)path
{
    if ((self = [super initWithStyle:UITableViewStyleInsetGrouped])) {
        _path = [path copy];
        self.title = @"文件详情";
    }
    return self;
}

static NSString *cl_mode_string(mode_t mode)
{
    char buf[11];
    buf[0] = S_ISDIR(mode) ? 'd' : (S_ISLNK(mode) ? 'l' : (S_ISREG(mode) ? '-' : '?'));
    buf[1] = (mode & S_IRUSR) ? 'r' : '-';
    buf[2] = (mode & S_IWUSR) ? 'w' : '-';
    buf[3] = (mode & S_IXUSR) ? 'x' : '-';
    buf[4] = (mode & S_IRGRP) ? 'r' : '-';
    buf[5] = (mode & S_IWGRP) ? 'w' : '-';
    buf[6] = (mode & S_IXGRP) ? 'x' : '-';
    buf[7] = (mode & S_IROTH) ? 'r' : '-';
    buf[8] = (mode & S_IWOTH) ? 'w' : '-';
    buf[9] = (mode & S_IXOTH) ? 'x' : '-';
    buf[10] = '\0';
    return [NSString stringWithFormat:@"%s (%04o)", buf, mode & 07777];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    [self loadMetadata];
}

- (void)loadMetadata
{
    NSString *path = _path;
    dispatch_async(wq_io(), ^{
        struct stat st;
        BOOL ok = wq_stat(path, &st);
        NSMutableArray<NSArray<NSString *> *> *rows = [NSMutableArray new];
        [rows addObject:@[@"名称", path.lastPathComponent ?: path]];
        [rows addObject:@[@"路径", path]];
        if (!ok) {
            [rows addObject:@[@"状态", @"无法读取文件属性（可能已删除或无权限）"]];
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_rows = rows;
                [self.tableView reloadData];
            });
            return;
        }
        NSString *kind = S_ISDIR(st.st_mode) ? @"文件夹" : (S_ISLNK(st.st_mode) ? @"符号链接" : (S_ISREG(st.st_mode) ? @"普通文件" : @"特殊文件"));
        [rows addObject:@[@"类型", kind]];
        if (S_ISLNK(st.st_mode)) {
            char linkBuf[PATH_MAX];
            ssize_t len = readlink(path.fileSystemRepresentation, linkBuf, sizeof(linkBuf) - 1);
            if (len > 0) {
                linkBuf[len] = '\0';
                [rows addObject:@[@"链接目标", [NSString stringWithUTF8String:linkBuf] ?: @"(无效 UTF-8)"]];
            }
        }
        [rows addObject:@[@"大小", S_ISDIR(st.st_mode) ? @"正在统计目录大小…" : [NSString stringWithFormat:@"%@ (%lld 字节)", wq_size_text((unsigned long long)st.st_size), (long long)st.st_size]]];
        [rows addObject:@[@"权限", cl_mode_string(st.st_mode)]];
        [rows addObject:@[@"所有者", [NSString stringWithFormat:@"uid %u · gid %u", st.st_uid, st.st_gid]]];
        [rows addObject:@[@"Inode / 设备", [NSString stringWithFormat:@"%llu · dev %d", (unsigned long long)st.st_ino, (int)st.st_dev]]];
        NSDateFormatter *fmt = [NSDateFormatter new];
        fmt.dateStyle = NSDateFormatterMediumStyle;
        fmt.timeStyle = NSDateFormatterMediumStyle;
        [rows addObject:@[@"修改时间", [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:st.st_mtimespec.tv_sec]]]];
        [rows addObject:@[@"创建时间", [fmt stringFromDate:[NSDate dateWithTimeIntervalSince1970:st.st_birthtimespec.tv_sec]]]];

        BOOL isDir = S_ISDIR(st.st_mode);
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_rows = rows;
            [self.tableView reloadData];
            if (isDir) {
                [self measureDirectory];
            }
        });
    });
}

- (void)measureDirectory
{
    if (_measuringDir) return;
    _measuringDir = YES;
    NSString *path = _path;
    dispatch_async(wq_io(), ^{
        unsigned long long bytes = 0;
        WQMeasureResult res = wq_measure_tree(path, nil, &bytes);
        NSString *sizeText = res == WQMeasureResultLimited
            ? [NSString stringWithFormat:@"至少 %@（部分子项受限）", wq_size_text(bytes)]
            : [NSString stringWithFormat:@"%@ (%llu 字节)", wq_size_text(bytes), bytes];
        dispatch_async(dispatch_get_main_queue(), ^{
            NSMutableArray *updated = [self->_rows mutableCopy];
            for (NSUInteger i = 0; i < updated.count; i++) {
                if ([updated[i][0] isEqualToString:@"大小"]) {
                    updated[i] = @[@"大小", sizeText];
                    break;
                }
            }
            self->_rows = updated;
            [self.tableView reloadData];
        });
    });
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return (NSInteger)_rows.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"info"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:@"info"];
    NSArray<NSString *> *row = _rows[(NSUInteger)indexPath.row];
    UIListContentConfiguration *c = cell.defaultContentConfiguration;
    c.text = row[0];
    c.secondaryText = row[1];
    c.secondaryTextProperties.numberOfLines = 0;
    c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
    cell.contentConfiguration = c;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSArray<NSString *> *row = _rows[(NSUInteger)indexPath.row];
    UIPasteboard.generalPasteboard.string = row[1];
    wq_alert(self, @"已复制", row[1]);
}

@end

#pragma mark - Operation History

@implementation CLHistoryViewController {
    NSArray<CLOperationRecord *> *_records;
    NSDateFormatter *_formatter;
}

- (instancetype)init
{
    return [super initWithStyle:UITableViewStyleInsetGrouped];
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.title = @"操作历史";
    _formatter = [NSDateFormatter new];
    _formatter.dateFormat = @"MM-dd HH:mm:ss";
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"清空"
                                                                              style:UIBarButtonItemStylePlain
                                                                             target:self
                                                                             action:@selector(clearAll)];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    _records = cl_history_records();
    [self.tableView reloadData];
}

- (void)clearAll
{
    cl_history_clear();
    _records = @[];
    [self.tableView reloadData];
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    return MAX((NSInteger)_records.count, 1);
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    UITableViewCell *cell = [tableView dequeueReusableCellWithIdentifier:@"hist"]
        ?: [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:@"hist"];
    UIListContentConfiguration *c = cell.defaultContentConfiguration;
    if (!_records.count) {
        c.text = @"暂无操作记录";
        c.secondaryText = @"清理、复制、移动、压缩、删除与备份操作会记录在此处";
        c.secondaryTextProperties.color = UIColor.secondaryLabelColor;
        cell.contentConfiguration = c;
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        return cell;
    }
    CLOperationRecord *rec = _records[(NSUInteger)indexPath.row];
    c.text = [NSString stringWithFormat:@"[%@] %@", rec.category, rec.target];
    NSString *sizeStr = rec.bytes > 0 ? [NSString stringWithFormat:@" · %@", wq_size_text(rec.bytes)] : @"";
    NSString *detailStr = rec.detail.length ? [NSString stringWithFormat:@" · %@", rec.detail] : @"";
    c.secondaryText = [NSString stringWithFormat:@"%@ · %@%@%@",
                       [_formatter stringFromDate:rec.timestamp],
                       rec.success ? @"成功" : @"失败",
                       sizeStr,
                       detailStr];
    c.secondaryTextProperties.color = rec.success ? UIColor.secondaryLabelColor : UIColor.systemRedColor;
    c.image = [UIImage systemImageNamed:rec.success ? @"checkmark.circle.fill" : @"xmark.circle.fill"];
    c.imageProperties.tintColor = rec.success ? UIColor.systemGreenColor : UIColor.systemRedColor;
    cell.contentConfiguration = c;
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (!_records.count) return;
    CLOperationRecord *rec = _records[(NSUInteger)indexPath.row];
    wq_alert(self, [NSString stringWithFormat:@"%@ · %@", rec.category, rec.success ? @"成功" : @"失败"],
             [NSString stringWithFormat:@"目标：%@\n时间：%@\n影响大小：%@\n说明：%@",
              rec.target,
              [_formatter stringFromDate:rec.timestamp],
              rec.bytes > 0 ? wq_size_text(rec.bytes) : @"—",
              rec.detail ?: @"无"]);
}

@end
