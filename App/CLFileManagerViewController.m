//
//  CLFileManagerViewController.m
//  Cleaner 1.0 — Full iOS file manager (Filza / MT Manager inspired).
//

#import "CLFileManagerViewController.h"
#import "CLFileEditorViewController.h"
#import "CLFileOperations.h"
#import "CLUI.h"
#import <UniformTypeIdentifiers/UniformTypeIdentifiers.h>

@interface CLFileManagerCell : UITableViewCell
@property (nonatomic, strong) UIImageView *iconView;
@property (nonatomic, strong) UILabel *nameLabel;
@property (nonatomic, strong) UILabel *metaLabel;
@end

@implementation CLFileManagerCell

- (instancetype)initWithStyle:(UITableViewCellStyle)style reuseIdentifier:(NSString *)reuseIdentifier
{
    if ((self = [super initWithStyle:style reuseIdentifier:reuseIdentifier])) {
        _iconView = [UIImageView new];
        _iconView.contentMode = UIViewContentModeScaleAspectFit;
        _iconView.translatesAutoresizingMaskIntoConstraints = NO;
        _nameLabel = [UILabel new];
        _nameLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _nameLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _nameLabel.translatesAutoresizingMaskIntoConstraints = NO;
        _metaLabel = [UILabel new];
        _metaLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
        _metaLabel.textColor = UIColor.secondaryLabelColor;
        _metaLabel.lineBreakMode = NSLineBreakByTruncatingMiddle;
        _metaLabel.translatesAutoresizingMaskIntoConstraints = NO;
        [self.contentView addSubview:_iconView];
        [self.contentView addSubview:_nameLabel];
        [self.contentView addSubview:_metaLabel];
        UILayoutGuide *m = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_iconView.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
            [_iconView.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [_iconView.widthAnchor constraintEqualToConstant:28],
            [_iconView.heightAnchor constraintEqualToConstant:28],
            [_nameLabel.leadingAnchor constraintEqualToAnchor:_iconView.trailingAnchor constant:12],
            [_nameLabel.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [_nameLabel.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:9],
            [_metaLabel.leadingAnchor constraintEqualToAnchor:_nameLabel.leadingAnchor],
            [_metaLabel.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
            [_metaLabel.topAnchor constraintEqualToAnchor:_nameLabel.bottomAnchor constant:2],
            [_metaLabel.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-9],
        ]];
    }
    return self;
}

@end

// Shared clipboard state across pushed directory levels so copy/move works across folders.
static NSArray<NSString *> *gClipboardPaths = nil;
static BOOL gClipboardIsMove = NO;

@implementation CLFileManagerViewController {
    NSString *_currentPath;
    NSArray<CLFileEntry *> *_entries;
    NSString *_query;
    NSString *_errorMessage;
    CLFileSortMode _sortMode;
    BOOL _ascending;
    BOOL _loading;
    BOOL _needsDefaultRootSelection;
    UILabel *_pathHeaderLabel;
    NSDateFormatter *_dateFormatter;
}

- (instancetype)init
{
    return [self initWithDirectoryPath:nil];
}

- (NSString *)displayTitleForPath:(NSString *)path
{
    if ([path isEqualToString:@"/"]) return @"根目录";
    if ([path isEqualToString:@"/private/var/mobile/Media"]) return @"媒体目录";
    if ([path isEqualToString:@"/private/var/mobile/Containers/Data/Application"]) return @"应用容器";
    if ([path isEqualToString:@"/private/var/mobile/Containers/Shared/AppGroup"]) return @"共享容器";
    if ([path isEqualToString:@"/private/var/mobile"]) return @"Mobile 主目录";
    return path.lastPathComponent.length ? path.lastPathComponent : @"文件管理";
}

- (instancetype)initWithDirectoryPath:(NSString *)path
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _needsDefaultRootSelection = (path.length == 0);
        _currentPath = path.length ? [path copy] : @"/private/var/mobile/Media";
        _sortMode = CLFileSortName;
        _ascending = YES;
        _dateFormatter = [NSDateFormatter new];
        _dateFormatter.dateFormat = @"yyyy-MM-dd HH:mm";
        self.navigationItem.title = [self displayTitleForPath:_currentPath];
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.backButtonDisplayMode = UINavigationItemBackButtonDisplayModeMinimal;
    self.navigationItem.backBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"" style:UIBarButtonItemStylePlain target:nil action:nil];
    self.tableView.allowsMultipleSelectionDuringEditing = YES;

    UISearchController *search = [[UISearchController alloc] initWithSearchResultsController:nil];
    search.searchResultsUpdater = self;
    search.obscuresBackgroundDuringPresentation = NO;
    search.searchBar.placeholder = @"搜索当前目录";
    self.navigationItem.searchController = search;
    self.navigationItem.hidesSearchBarWhenScrolling = NO;
    self.definesPresentationContext = YES;

    self.refreshControl = [UIRefreshControl new];
    [self.refreshControl addTarget:self action:@selector(reloadDirectory) forControlEvents:UIControlEventValueChanged];

    UIView *headerBox = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 0, 34)];
    _pathHeaderLabel = [UILabel new];
    _pathHeaderLabel.font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightRegular];
    _pathHeaderLabel.textColor = UIColor.secondaryLabelColor;
    _pathHeaderLabel.lineBreakMode = NSLineBreakByTruncatingHead;
    _pathHeaderLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [headerBox addSubview:_pathHeaderLabel];
    [NSLayoutConstraint activateConstraints:@[
        [_pathHeaderLabel.leadingAnchor constraintEqualToAnchor:headerBox.leadingAnchor constant:20],
        [_pathHeaderLabel.trailingAnchor constraintEqualToAnchor:headerBox.trailingAnchor constant:-20],
        [_pathHeaderLabel.centerYAnchor constraintEqualToAnchor:headerBox.centerYAnchor],
    ]];
    self.tableView.tableHeaderView = headerBox;

    [self updateNavigationItems];
    [self reloadDirectory];
}

- (void)viewWillAppear:(BOOL)animated
{
    [super viewWillAppear:animated];
    [self updateNavigationItems];
    [self updateToolbar];
}

- (void)viewWillDisappear:(BOOL)animated
{
    [super viewWillDisappear:animated];
    UIViewController *top = self.navigationController.topViewController;
    if (![top isKindOfClass:CLFileManagerViewController.class]) {
        [self.navigationController setToolbarHidden:YES animated:animated];
    }
}

- (void)updateNavigationItems
{
    NSMutableArray<UIMenuElement *> *rootActions = [NSMutableArray new];
    for (NSDictionary<NSString *, NSString *> *root in cl_file_accessible_roots()) {
        NSString *title = root[@"title"];
        NSString *path = root[@"path"];
        NSString *icon = root[@"icon"];
        [rootActions addObject:[UIAction actionWithTitle:title
                                                   image:[UIImage systemImageNamed:icon]
                                              identifier:nil
                                                 handler:^(__kindof UIAction *__unused a) {
            [self switchToDirectory:path];
        }]];
    }

    UIAction *upAction = [UIAction actionWithTitle:@"返回上级目录"
                                             image:[UIImage systemImageNamed:@"arrow.up.to.line"]
                                        identifier:nil
                                           handler:^(__kindof UIAction *__unused a) {
        NSString *parent = self->_currentPath.stringByDeletingLastPathComponent;
        if (parent.length && ![parent isEqualToString:self->_currentPath]) {
            [self switchToDirectory:parent];
        }
    }];
    UIMenu *rootsMenu = [UIMenu menuWithTitle:@"目录导航" children:@[
        upAction,
        [UIMenu menuWithTitle:@"常用位置" image:nil identifier:nil options:UIMenuOptionsDisplayInline children:rootActions],
    ]];

    UIBarButtonItem *navBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"folder.badge.gearshape"]
                                                                menu:rootsMenu];
    if (self.navigationController.viewControllers.count == 1) {
        self.navigationItem.leftBarButtonItem = navBtn;
    }

    if (self.tableView.isEditing) {
        UIBarButtonItem *doneBtn = [[UIBarButtonItem alloc] initWithTitle:@"完成"
                                                                    style:cl_primary_button_style()
                                                                   target:self
                                                                   action:@selector(toggleMultiSelect)];
        UIBarButtonItem *selectAllBtn = [[UIBarButtonItem alloc] initWithTitle:@"全选"
                                                                         style:UIBarButtonItemStylePlain
                                                                        target:self
                                                                        action:@selector(selectAllRows)];
        self.navigationItem.rightBarButtonItems = @[doneBtn, selectAllBtn];
        return;
    }

    UIMenu *sortMenu = [UIMenu menuWithTitle:@"排序方式" children:@[
        [self sortActionWithTitle:@"按名称" mode:CLFileSortName],
        [self sortActionWithTitle:@"按大小" mode:CLFileSortSize],
        [self sortActionWithTitle:@"按修改时间" mode:CLFileSortDate],
        [self sortActionWithTitle:@"按类型" mode:CLFileSortType],
        [UIAction actionWithTitle:_ascending ? @"当前：升序（切换降序）" : @"当前：降序（切换升序）"
                            image:[UIImage systemImageNamed:@"arrow.up.arrow.down"]
                       identifier:nil
                          handler:^(__kindof UIAction *__unused a) {
            self->_ascending = !self->_ascending;
            [self updateNavigationItems];
            [self reloadDirectory];
        }],
    ]];

    UIMenu *moreMenu = [UIMenu menuWithTitle:@"" children:@[
        [UIAction actionWithTitle:@"多选操作"
                            image:[UIImage systemImageNamed:@"checkmark.circle"]
                       identifier:nil
                          handler:^(__kindof UIAction *__unused a) {
            [self toggleMultiSelect];
        }],
        [UIAction actionWithTitle:@"新建文件夹"
                            image:[UIImage systemImageNamed:@"folder.badge.plus"]
                       identifier:nil
                          handler:^(__kindof UIAction *__unused a) {
            [self promptNewFolder];
        }],
        [UIAction actionWithTitle:@"导入文件"
                            image:[UIImage systemImageNamed:@"square.and.arrow.down"]
                       identifier:nil
                          handler:^(__kindof UIAction *__unused a) {
            [self importDocument];
        }],
        sortMenu,
        [UIAction actionWithTitle:@"操作历史"
                            image:[UIImage systemImageNamed:@"clock.arrow.circlepath"]
                       identifier:nil
                          handler:^(__kindof UIAction *__unused a) {
            [self showHistory];
        }],
    ]];

    UIBarButtonItem *moreBtn = [[UIBarButtonItem alloc] initWithImage:[UIImage systemImageNamed:@"ellipsis.circle"]
                                                                 menu:moreMenu];
    self.navigationItem.rightBarButtonItems = @[moreBtn];
}

- (UIAction *)sortActionWithTitle:(NSString *)title mode:(CLFileSortMode)mode
{
    UIAction *act = [UIAction actionWithTitle:title
                                        image:nil
                                   identifier:nil
                                      handler:^(__kindof UIAction *__unused a) {
        self->_sortMode = mode;
        [self updateNavigationItems];
        [self reloadDirectory];
    }];
    act.state = (_sortMode == mode) ? UIMenuElementStateOn : UIMenuElementStateOff;
    return act;
}

- (void)switchToDirectory:(NSString *)path
{
    if (!path.length) return;
    _needsDefaultRootSelection = NO;
    _currentPath = [path copy];
    self.navigationItem.title = [self displayTitleForPath:_currentPath];
    [self reloadDirectory];
}

- (void)reloadDirectory
{
    _loading = YES;
    _pathHeaderLabel.text = _currentPath;
    NSString *path = _currentPath;
    CLFileSortMode mode = _sortMode;
    BOOL asc = _ascending;
    NSString *q = _query;
    BOOL pickDefaultRoot = _needsDefaultRootSelection && !q.length;
    dispatch_async(cl_io(), ^{
        NSString *resolvedPath = path;
        NSString *err = nil;
        NSArray<CLFileEntry *> *list = nil;
        if (pickDefaultRoot) {
            NSString *docs = NSSearchPathForDirectoriesInDomains(NSDocumentDirectory, NSUserDomainMask, YES).firstObject ?: NSHomeDirectory();
            NSArray<NSString *> *candidates = @[
                @"/private/var/mobile/Media",
                @"/private/var/mobile/Containers/Data/Application",
                @"/private/var/mobile/Containers/Shared/AppGroup",
                @"/private/var/mobile",
                docs
            ];
            NSString *firstReadablePath = nil;
            NSArray<CLFileEntry *> *firstReadableList = nil;
            for (NSString *cand in candidates) {
                NSString *candErr = nil;
                NSArray<CLFileEntry *> *candList = cl_file_list_directory(cand, mode, asc, q, &candErr);
                if (candList) {
                    if (!firstReadableList) {
                        firstReadablePath = cand;
                        firstReadableList = candList;
                    }
                    if (candList.count > 0) {
                        resolvedPath = cand;
                        list = candList;
                        err = nil;
                        break;
                    }
                } else if (!err) {
                    err = candErr;
                }
            }
            if (!list && firstReadableList) {
                resolvedPath = firstReadablePath;
                list = firstReadableList;
                err = nil;
            }
        } else {
            list = cl_file_list_directory(path, mode, asc, q, &err);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            self->_loading = NO;
            if (pickDefaultRoot) {
                self->_needsDefaultRootSelection = NO;
                self->_currentPath = [resolvedPath copy];
                self->_pathHeaderLabel.text = self->_currentPath;
                self.navigationItem.title = [self displayTitleForPath:self->_currentPath];
            }
            self->_entries = list ?: @[];
            self->_errorMessage = list ? nil : (err ?: @"当前权限不允许访问该目录");
            [self.refreshControl endRefreshing];
            [self.tableView reloadData];
            [self updateToolbar];
        });
    });
}

#pragma mark - Search

- (void)updateSearchResultsForSearchController:(UISearchController *)searchController
{
    _query = searchController.searchBar.text;
    [self reloadDirectory];
}

#pragma mark - Multi-select & Clipboard Toolbar

- (void)toggleMultiSelect
{
    BOOL next = !self.tableView.isEditing;
    [self.tableView setEditing:next animated:YES];
    [self updateNavigationItems];
    [self updateToolbar];
}

- (void)selectAllRows
{
    for (NSInteger i = 0; i < (NSInteger)_entries.count; i++) {
        [self.tableView selectRowAtIndexPath:[NSIndexPath indexPathForRow:i inSection:0]
                                    animated:NO
                              scrollPosition:UITableViewScrollPositionNone];
    }
    [self updateToolbar];
}

- (NSArray<NSString *> *)selectedPaths
{
    NSMutableArray<NSString *> *paths = [NSMutableArray new];
    for (NSIndexPath *idx in self.tableView.indexPathsForSelectedRows) {
        if (idx.row < (NSInteger)_entries.count) {
            [paths addObject:_entries[idx.row].path];
        }
    }
    return paths;
}

- (void)updateToolbar
{
    if (self.tableView.isEditing) {
        UIBarButtonItem *copyBtn = [[UIBarButtonItem alloc] initWithTitle:@"复制" style:UIBarButtonItemStylePlain target:self action:@selector(stageCopySelected)];
        UIBarButtonItem *moveBtn = [[UIBarButtonItem alloc] initWithTitle:@"移动" style:UIBarButtonItemStylePlain target:self action:@selector(stageMoveSelected)];
        UIBarButtonItem *zipBtn = [[UIBarButtonItem alloc] initWithTitle:@"压缩" style:UIBarButtonItemStylePlain target:self action:@selector(compressSelected)];
        UIBarButtonItem *shareBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction target:self action:@selector(shareSelected)];
        UIBarButtonItem *delBtn = [[UIBarButtonItem alloc] initWithTitle:@"删除" style:UIBarButtonItemStylePlain target:self action:@selector(deleteSelected)];
        delBtn.tintColor = UIColor.systemRedColor;
        UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
        [self setToolbarItems:@[copyBtn, flex, moveBtn, flex, zipBtn, flex, shareBtn, flex, delBtn] animated:YES];
        [self.navigationController setToolbarHidden:NO animated:YES];
    } else if (gClipboardPaths.count) {
        NSString *pasteTitle = [NSString stringWithFormat:@"%@到这里 (%lu)",
                                gClipboardIsMove ? @"移动" : @"复制",
                                (unsigned long)gClipboardPaths.count];
        UIBarButtonItem *pasteBtn = [[UIBarButtonItem alloc] initWithTitle:pasteTitle style:cl_primary_button_style() target:self action:@selector(pasteClipboardHere)];
        UIBarButtonItem *cancelBtn = [[UIBarButtonItem alloc] initWithTitle:@"取消" style:UIBarButtonItemStylePlain target:self action:@selector(clearClipboard)];
        UIBarButtonItem *flex = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemFlexibleSpace target:nil action:nil];
        [self setToolbarItems:@[cancelBtn, flex, pasteBtn] animated:YES];
        [self.navigationController setToolbarHidden:NO animated:YES];
    } else {
        [self.navigationController setToolbarHidden:YES animated:YES];
    }
}

- (void)stageCopySelected
{
    NSArray<NSString *> *paths = [self selectedPaths];
    if (!paths.count) return;
    gClipboardPaths = paths;
    gClipboardIsMove = NO;
    [self toggleMultiSelect];
}

- (void)stageMoveSelected
{
    NSArray<NSString *> *paths = [self selectedPaths];
    if (!paths.count) return;
    gClipboardPaths = paths;
    gClipboardIsMove = YES;
    [self toggleMultiSelect];
}

- (void)clearClipboard
{
    gClipboardPaths = nil;
    gClipboardIsMove = NO;
    [self updateToolbar];
}

- (void)pasteClipboardHere
{
    NSArray<NSString *> *srcs = gClipboardPaths;
    BOOL isMove = gClipboardIsMove;
    if (!srcs.count) return;
    NSString *dst = _currentPath;
    dispatch_async(cl_io(), ^{
        NSString *err = nil;
        BOOL ok = isMove ? cl_file_move(srcs, dst, &err) : cl_file_copy(srcs, dst, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                gClipboardPaths = nil;
                gClipboardIsMove = NO;
                [self reloadDirectory];
            } else {
                cl_alert(self, isMove ? @"移动失败" : @"复制失败", err);
                [self updateToolbar];
            }
        });
    });
}

- (void)compressSelected
{
    NSArray<NSString *> *paths = [self selectedPaths];
    if (!paths.count) return;
    NSString *baseName = paths.count == 1 ? paths.firstObject.lastPathComponent : @"Archive";
    NSString *zipPath = [_currentPath stringByAppendingPathComponent:[baseName stringByAppendingString:@".zip"]];
    dispatch_async(cl_io(), ^{
        NSString *err = nil;
        BOOL ok = cl_file_compress_zip(paths, zipPath, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            [self toggleMultiSelect];
            if (ok) {
                [self reloadDirectory];
            } else {
                cl_alert(self, @"压缩失败", err);
            }
        });
    });
}

- (void)shareSelected
{
    NSArray<NSString *> *paths = [self selectedPaths];
    if (!paths.count) return;
    NSMutableArray<NSURL *> *urls = [NSMutableArray new];
    for (NSString *p in paths) [urls addObject:[NSURL fileURLWithPath:p]];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:urls applicationActivities:nil];
    [self presentViewController:vc animated:YES completion:nil];
}

- (void)deleteSelected
{
    NSArray<NSString *> *paths = [self selectedPaths];
    if (!paths.count) return;
    UIAlertController *confirm = [UIAlertController alertControllerWithTitle:@"确认删除"
                                                                     message:[NSString stringWithFormat:@"将永久删除选中的 %lu 项，不可恢复。", (unsigned long)paths.count]
                                                              preferredStyle:UIAlertControllerStyleAlert];
    [confirm addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [confirm addAction:[UIAlertAction actionWithTitle:@"删除" style:UIAlertActionStyleDestructive handler:^(UIAlertAction *__unused a) {
        dispatch_async(cl_io(), ^{
            NSString *err = nil;
            BOOL ok = cl_file_delete(paths, &err);
            dispatch_async(dispatch_get_main_queue(), ^{
                [self toggleMultiSelect];
                [self reloadDirectory];
                if (!ok) cl_alert(self, @"部分或全部删除失败", err);
            });
        });
    }]];
    [self presentViewController:confirm animated:YES completion:nil];
}

#pragma mark - Actions

- (void)promptNewFolder
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"新建文件夹" message:nil preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.placeholder = @"文件夹名称";
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"创建" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
        NSString *name = alert.textFields.firstObject.text;
        if (!name.length) return;
        NSString *target = [self->_currentPath stringByAppendingPathComponent:name];
        dispatch_async(cl_io(), ^{
            NSString *err = nil;
            BOOL ok = cl_file_create_directory(target, &err);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ok) [self reloadDirectory];
                else cl_alert(self, @"创建失败", err);
            });
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)importDocument
{
    UIDocumentPickerViewController *picker = [[UIDocumentPickerViewController alloc] initForOpeningContentTypes:@[UTTypeItem] asCopy:YES];
    picker.delegate = self;
    picker.allowsMultipleSelection = YES;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)documentPicker:(UIDocumentPickerViewController *)controller didPickDocumentsAtURLs:(NSArray<NSURL *> *)urls
{
    (void)controller;
    NSMutableArray<NSString *> *srcs = [NSMutableArray new];
    for (NSURL *u in urls) {
        if (u.path.length) [srcs addObject:u.path];
    }
    if (!srcs.count) return;
    NSString *dst = _currentPath;
    dispatch_async(cl_io(), ^{
        NSString *err = nil;
        BOOL ok = cl_file_copy(srcs, dst, &err);
        for (NSString *s in srcs) {
            cl_file_record_history(@"导入", s, dst, ok, err);
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) [self reloadDirectory];
            else cl_alert(self, @"导入失败", err);
        });
    });
}

- (void)showHistory
{
    NSArray<CLFileHistoryEntry *> *history = cl_file_operation_history();
    NSMutableString *msg = [NSMutableString new];
    if (!history.count) {
        [msg appendString:@"暂无文件操作记录。"];
    } else {
        NSUInteger limit = MIN(history.count, (NSUInteger)25);
        for (NSUInteger i = 0; i < limit; i++) {
            CLFileHistoryEntry *h = history[i];
            [msg appendFormat:@"%@ · %@ · %@\n",
             [_dateFormatter stringFromDate:h.timestamp],
             h.action,
             h.success ? @"成功" : (h.detail ?: @"失败")];
            [msg appendFormat:@"  %@\n", h.sourcePath.lastPathComponent];
        }
    }
    cl_alert(self, @"操作历史", msg);
}

- (void)showDetailsForEntry:(CLFileEntry *)entry
{
    NSString *sizeStr = entry.isDirectory ? @"目录" : cl_size_text(entry.size);
    NSString *dateStr = entry.modifiedDate ? [_dateFormatter stringFromDate:entry.modifiedDate] : @"未知";
    NSString *msg = [NSString stringWithFormat:
                     @"路径：%@\n类型：%@\n大小：%@\n权限：%@\n所有者：%u:%u\n修改时间：%@",
                     entry.path, entry.fileTypeLabel, sizeStr,
                     entry.permissionsText ?: @"----------",
                     entry.ownerID, entry.groupID, dateStr];
    cl_alert(self, entry.name, msg);
}

- (void)promptRenameEntry:(CLFileEntry *)entry
{
    UIAlertController *alert = [UIAlertController alertControllerWithTitle:@"重命名" message:entry.name preferredStyle:UIAlertControllerStyleAlert];
    [alert addTextFieldWithConfigurationHandler:^(UITextField *tf) {
        tf.text = entry.name;
    }];
    [alert addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    [alert addAction:[UIAlertAction actionWithTitle:@"确定" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
        NSString *newName = alert.textFields.firstObject.text;
        dispatch_async(cl_io(), ^{
            NSString *err = nil;
            BOOL ok = cl_file_rename(entry.path, newName, &err);
            dispatch_async(dispatch_get_main_queue(), ^{
                if (ok) [self reloadDirectory];
                else cl_alert(self, @"重命名失败", err);
            });
        });
    }]];
    [self presentViewController:alert animated:YES completion:nil];
}

#pragma mark - Table DataSource & Delegate

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView { return 1; }

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (_errorMessage.length || !_entries.count) return 1;
    return (NSInteger)_entries.count;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (_errorMessage.length || !_entries.count) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleSubtitle reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = _loading ? @"正在读取…" : (_errorMessage.length ? @"无法访问此目录" : @"空文件夹");
        cell.detailTextLabel.text = _errorMessage.length ? _errorMessage : (_loading ? nil : @"可点击左上角目录图标切换至媒体目录或应用容器");
        cell.detailTextLabel.numberOfLines = 0;
        cell.detailTextLabel.textColor = UIColor.secondaryLabelColor;
        return cell;
    }

    static NSString *reuseID = @"CLFileManagerCell";
    CLFileManagerCell *cell = [tableView dequeueReusableCellWithIdentifier:reuseID];
    if (!cell) cell = [[CLFileManagerCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:reuseID];

    CLFileEntry *e = _entries[indexPath.row];
    cell.nameLabel.text = e.name;
    NSString *dateStr = e.modifiedDate ? [_dateFormatter stringFromDate:e.modifiedDate] : @"";
    NSString *sizeStr = e.isDirectory ? e.fileTypeLabel : [NSString stringWithFormat:@"%@ · %@", e.fileTypeLabel, cl_size_text(e.size)];
    cell.metaLabel.text = [NSString stringWithFormat:@"%@ · %@ · %@", sizeStr, e.permissionsText ?: @"", dateStr];

    if (e.isDirectory) {
        cell.iconView.image = [UIImage systemImageNamed:@"folder.fill"];
        cell.iconView.tintColor = UIColor.systemBlueColor;
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
    } else if ([e.fileTypeLabel isEqualToString:@"图片"]) {
        cell.iconView.image = [UIImage systemImageNamed:@"photo"];
        cell.iconView.tintColor = UIColor.systemPurpleColor;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else if ([e.fileTypeLabel isEqualToString:@"压缩包"]) {
        cell.iconView.image = [UIImage systemImageNamed:@"doc.zipper"];
        cell.iconView.tintColor = UIColor.systemOrangeColor;
        cell.accessoryType = UITableViewCellAccessoryNone;
    } else {
        cell.iconView.image = [UIImage systemImageNamed:@"doc.text"];
        cell.iconView.tintColor = UIColor.secondaryLabelColor;
        cell.accessoryType = UITableViewCellAccessoryNone;
    }
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    if (tableView.isEditing) return;
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    if (_errorMessage.length || !_entries.count) return;
    CLFileEntry *e = _entries[indexPath.row];

    if (e.isDirectory) {
        CLFileManagerViewController *next = [[CLFileManagerViewController alloc] initWithDirectoryPath:e.path];
        [self.navigationController pushViewController:next animated:YES];
        return;
    }

    if ([e.path.pathExtension.lowercaseString isEqualToString:@"zip"]) {
        UIAlertController *sheet = [UIAlertController alertControllerWithTitle:e.name message:@"压缩包操作" preferredStyle:UIAlertControllerStyleActionSheet];
        [sheet addAction:[UIAlertAction actionWithTitle:@"解压到当前目录" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
            NSString *targetDir = [self->_currentPath stringByAppendingPathComponent:e.name.stringByDeletingPathExtension];
            dispatch_async(cl_io(), ^{
                NSString *err = nil;
                BOOL ok = cl_file_extract_zip(e.path, targetDir, &err);
                dispatch_async(dispatch_get_main_queue(), ^{
                    if (ok) [self reloadDirectory];
                    else cl_alert(self, @"解压失败", err);
                });
            });
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"详情" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
            [self showDetailsForEntry:e];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"分享" style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
            UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:e.path]] applicationActivities:nil];
            [self presentViewController:vc animated:YES completion:nil];
        }]];
        [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
        [self presentViewController:sheet animated:YES completion:nil];
        return;
    }

    CLFileEditorViewController *editor = [[CLFileEditorViewController alloc] initWithFilePath:e.path];
    __weak typeof(self) weakSelf = self;
    editor.onSaved = ^{ [weakSelf reloadDirectory]; };
    [self.navigationController pushViewController:editor animated:YES];
}

- (UIContextMenuConfiguration *)tableView:(UITableView *)tableView
contextMenuConfigurationForRowAtIndexPath:(NSIndexPath *)indexPath
                                    point:(CGPoint)point
{
    (void)tableView;
    (void)point;
    if (_errorMessage.length || !_entries.count || indexPath.row >= (NSInteger)_entries.count) return nil;
    CLFileEntry *e = _entries[indexPath.row];
    return [UIContextMenuConfiguration configurationWithIdentifier:nil previewProvider:nil actionProvider:^UIMenu *(NSArray<UIMenuElement *> *__unused suggestedActions) {
        return [UIMenu menuWithTitle:e.name children:@[
            [UIAction actionWithTitle:@"详情" image:[UIImage systemImageNamed:@"info.circle"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                [self showDetailsForEntry:e];
            }],
            [UIAction actionWithTitle:@"复制" image:[UIImage systemImageNamed:@"doc.on.doc"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                gClipboardPaths = @[e.path];
                gClipboardIsMove = NO;
                [self updateToolbar];
            }],
            [UIAction actionWithTitle:@"移动" image:[UIImage systemImageNamed:@"folder"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                gClipboardPaths = @[e.path];
                gClipboardIsMove = YES;
                [self updateToolbar];
            }],
            [UIAction actionWithTitle:@"重命名" image:[UIImage systemImageNamed:@"pencil"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                [self promptRenameEntry:e];
            }],
            [UIAction actionWithTitle:@"压缩为 ZIP" image:[UIImage systemImageNamed:@"doc.zipper"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                NSString *zipPath = [self->_currentPath stringByAppendingPathComponent:[e.name stringByAppendingString:@".zip"]];
                dispatch_async(cl_io(), ^{
                    NSString *err = nil;
                    BOOL ok = cl_file_compress_zip(@[e.path], zipPath, &err);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        if (ok) [self reloadDirectory];
                        else cl_alert(self, @"压缩失败", err);
                    });
                });
            }],
            [UIAction actionWithTitle:@"分享" image:[UIImage systemImageNamed:@"square.and.arrow.up"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[[NSURL fileURLWithPath:e.path]] applicationActivities:nil];
                [self presentViewController:vc animated:YES completion:nil];
            }],
            [UIAction actionWithTitle:@"删除" image:[UIImage systemImageNamed:@"trash"] identifier:nil handler:^(__kindof UIAction *__unused a) {
                dispatch_async(cl_io(), ^{
                    NSString *err = nil;
                    BOOL ok = cl_file_delete(@[e.path], &err);
                    dispatch_async(dispatch_get_main_queue(), ^{
                        [self reloadDirectory];
                        if (!ok) cl_alert(self, @"删除失败", err);
                    });
                });
            }],
        ]];
    }];
}

@end
