//
//  CLRuleEditorViewController.m
//  Cleaner 1.0 — Structured custom rule builder & editor.
//

#import "CLRuleEditorViewController.h"
#import "CLCache.h"
#import "CLCustomClean.h"
#import "CLLaunchServices.h"
#import "CLRulePickerViewController.h"
#import "CLUI.h"

typedef NS_ENUM(NSInteger, CLRuleEditorScope) {
    CLRuleEditorScopeAllApps = 0,
    CLRuleEditorScopeSingleApp = 1,
};

typedef NS_ENUM(NSInteger, CLRuleEditorKind) {
    CLRuleEditorKindExtension = 0,
    CLRuleEditorKindName = 1,
    CLRuleEditorKindDirectory = 2,
};

@implementation CLRuleEditorViewController {
    NSDictionary *_editingRule;
    CLRuleEditorScope _scope;
    CLRuleEditorKind _kind;
    NSString *_bundleID;
    NSString *_appName;
    BOOL _dirPurgeAll;
    BOOL _enabled;

    NSString *_targetText;     // extensions CSV / name substring / directory relative path
    NSString *_subfolderText;
    NSString *_ageDaysText;
    NSString *_minKBText;
    NSString *_maxKBText;

    UITextField *_targetField;
    UITextField *_subfolderField;
    UITextField *_ageField;
    UITextField *_minField;
    UITextField *_maxField;
}

- (instancetype)initWithRule:(NSDictionary *)rule
{
    self = [super initWithStyle:UITableViewStyleInsetGrouped];
    if (self) {
        _editingRule = [rule copy];
        _enabled = rule ? [rule[CLCustomRuleEnabledKey] boolValue] : YES;

        NSString *bid = rule[CLCustomRuleBundleIDKey];
        if (!bid.length || [bid isEqualToString:@"*"]) {
            _scope = CLRuleEditorScopeAllApps;
            _bundleID = @"*";
            _appName = @"全部应用";
        } else {
            _scope = CLRuleEditorScopeSingleApp;
            _bundleID = bid;
            _appName = cl_display_name(bid) ?: bid;
        }

        NSString *kindStr = rule[CLCustomRuleKindKey];
        if ([kindStr isEqualToString:@"directory"] || [kindStr isEqualToString:@"folder"]) {
            _kind = CLRuleEditorKindDirectory;
            _scope = CLRuleEditorScopeSingleApp;
            _dirPurgeAll = ![rule[CLCustomRuleScopeKey] isEqualToString:CLCustomRuleScopeFiltered];
            if ([kindStr isEqualToString:@"folder"]) _dirPurgeAll = YES;
            _targetText = rule[CLCustomRulePatternKey] ?: @"Library/Caches/";
        } else if ([kindStr isEqualToString:@"name"]) {
            _kind = CLRuleEditorKindName;
            _targetText = rule[CLCustomRulePatternKey] ?: @"";
        } else {
            _kind = CLRuleEditorKindExtension;
            _targetText = rule[CLCustomRulePatternKey] ?: @".log,.tmp";
        }

        if (_kind == CLRuleEditorKindDirectory && !_dirPurgeAll) {
            NSString *ext = rule[CLCustomRuleExtensionsKey];
            NSString *nm = rule[CLCustomRuleNameKey];
            _subfolderText = ext ?: @"";
            if (nm.length && _subfolderText.length) {
                _subfolderText = [NSString stringWithFormat:@"%@ | %@", ext, nm];
            } else if (nm.length) {
                _subfolderText = nm;
            }
        } else {
            _subfolderText = rule[CLCustomRuleSubfolderKey] ?: @"";
        }

        NSNumber *age = rule[CLCustomRuleMinAgeDaysKey];
        _ageDaysText = age ? [NSString stringWithFormat:@"%@", age] : @"";
        NSNumber *minB = rule[CLCustomRuleMinSizeKey];
        _minKBText = minB ? [NSString stringWithFormat:@"%.0f", minB.doubleValue / 1024.0] : @"";
        NSNumber *maxB = rule[CLCustomRuleMaxSizeKey];
        _maxKBText = maxB ? [NSString stringWithFormat:@"%.0f", maxB.doubleValue / 1024.0] : @"";

        self.title = rule ? @"编辑规则" : @"新建规则";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.navigationItem.rightBarButtonItem = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                              style:cl_primary_button_style()
                                                                             target:self
                                                                             action:@selector(saveTapped)];
}

- (void)syncFieldsToModel
{
    if (_targetField) _targetText = _targetField.text ?: @"";
    if (_subfolderField) _subfolderText = _subfolderField.text ?: @"";
    if (_ageField) _ageDaysText = _ageField.text ?: @"";
    if (_minField) _minKBText = _minField.text ?: @"";
    if (_maxField) _maxKBText = _maxField.text ?: @"";
}

- (NSDictionary *_Nullable)buildRuleWithError:(NSString **)errorOut
{
    [self syncFieldsToModel];
    NSString *bid = (_scope == CLRuleEditorScopeAllApps) ? @"*" : _bundleID;
    if (_scope == CLRuleEditorScopeSingleApp && (!bid.length || [bid isEqualToString:@"*"])) {
        if (errorOut) *errorOut = @"请选择一个目标应用";
        return nil;
    }

    NSNumber *minAge = _ageDaysText.length ? @(_ageDaysText.integerValue) : nil;
    if (minAge && minAge.integerValue <= 0) minAge = nil;
    NSNumber *minBytes = _minKBText.length ? @((unsigned long long)(_minKBText.doubleValue * 1024.0)) : nil;
    if (minBytes && minBytes.unsignedLongLongValue == 0) minBytes = nil;
    NSNumber *maxBytes = _maxKBText.length ? @((unsigned long long)(_maxKBText.doubleValue * 1024.0)) : nil;
    if (maxBytes && maxBytes.unsignedLongLongValue == 0) maxBytes = nil;

    NSString *target = [_targetText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
    if (!target.length) {
        if (errorOut) *errorOut = @"请填写规则目标（扩展名、文件名或目录路径）";
        return nil;
    }

    NSMutableDictionary *rule = nil;
    if (_kind == CLRuleEditorKindDirectory) {
        NSString *scope = _dirPurgeAll ? CLCustomRuleScopeAll : CLCustomRuleScopeFiltered;
        NSString *extCSV = nil;
        NSString *nameSub = nil;
        if (!_dirPurgeAll) {
            NSString *cond = [_subfolderText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
            if ([cond containsString:@"."]) extCSV = cond;
            else if (cond.length) nameSub = cond;
        }
        rule = [cl_custom_clean_make_directory_rule(bid, target, scope, extCSV, nameSub, minAge, minBytes, maxBytes) mutableCopy];
    } else {
        NSString *kind = (_kind == CLRuleEditorKindExtension) ? @"extension" : @"name";
        NSString *sub = [_subfolderText stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceAndNewlineCharacterSet];
        rule = [cl_custom_clean_make_rule_full(bid, kind, target, minAge, minBytes, maxBytes, sub.length ? sub : nil) mutableCopy];
    }

    if (_editingRule[CLCustomRuleIDKey]) {
        rule[CLCustomRuleIDKey] = _editingRule[CLCustomRuleIDKey];
    }
    rule[CLCustomRuleEnabledKey] = @(_enabled);

    NSString *reason = nil;
    if (!cl_custom_clean_validate_rule(rule, &reason)) {
        if (errorOut) *errorOut = reason ?: @"规则参数无效";
        return nil;
    }
    return rule;
}

#pragma mark - Table Structure

- (NSInteger)numberOfSectionsInTableView:(UITableView *)tableView
{
    return (_kind == CLRuleEditorKindDirectory && _dirPurgeAll) ? 3 : 4;
}

- (NSInteger)tableView:(UITableView *)tableView numberOfRowsInSection:(NSInteger)section
{
    if (section == 0) return (_scope == CLRuleEditorScopeSingleApp || _kind == CLRuleEditorKindDirectory) ? 2 : 1;
    if (section == 1) {
        if (_kind == CLRuleEditorKindDirectory) return 4; // kind, path, browse, purgeAll switch
        if (_kind == CLRuleEditorKindExtension) return 3; // kind, field, quick chips
        return 2; // kind, field
    }
    if (section == 2 && !(_kind == CLRuleEditorKindDirectory && _dirPurgeAll)) return 4;
    return 2; // enable switch + preview button
}

- (NSString *)tableView:(UITableView *)tableView titleForHeaderInSection:(NSInteger)section
{
    if (section == 0) return @"适用范围";
    if (section == 1) return @"匹配目标";
    if (section == 2 && !(_kind == CLRuleEditorKindDirectory && _dirPurgeAll)) return @"过滤条件（可选）";
    return @"状态与测试";
}

- (UITableViewCell *)makeTextFieldCellWithTitle:(NSString *)title
                                    placeholder:(NSString *)placeholder
                                           text:(NSString *)text
                                       keyboard:(UIKeyboardType)keyboard
                                       assignTo:(UITextField *__strong *)fieldOut
{
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.selectionStyle = UITableViewCellSelectionStyleNone;
    UILabel *lbl = [UILabel new];
    lbl.text = title;
    lbl.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
    lbl.translatesAutoresizingMaskIntoConstraints = NO;
    [lbl setContentHuggingPriority:UILayoutPriorityRequired forAxis:UILayoutConstraintAxisHorizontal];

    UITextField *tf = [UITextField new];
    tf.placeholder = placeholder;
    tf.text = text;
    tf.keyboardType = keyboard;
    tf.autocorrectionType = UITextAutocorrectionTypeNo;
    tf.autocapitalizationType = UITextAutocapitalizationTypeNone;
    tf.textAlignment = NSTextAlignmentRight;
    tf.clearButtonMode = UITextFieldViewModeWhileEditing;
    tf.translatesAutoresizingMaskIntoConstraints = NO;
    *fieldOut = tf;

    [cell.contentView addSubview:lbl];
    [cell.contentView addSubview:tf];
    UILayoutGuide *m = cell.contentView.layoutMarginsGuide;
    [NSLayoutConstraint activateConstraints:@[
        [lbl.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
        [lbl.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [tf.leadingAnchor constraintEqualToAnchor:lbl.trailingAnchor constant:12],
        [tf.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
        [tf.centerYAnchor constraintEqualToAnchor:cell.contentView.centerYAnchor],
        [cell.contentView.heightAnchor constraintGreaterThanOrEqualToConstant:44],
    ]];
    return cell;
}

- (UITableViewCell *)tableView:(UITableView *)tableView cellForRowAtIndexPath:(NSIndexPath *)indexPath
{
    NSInteger lastSection = [self numberOfSectionsInTableView:tableView] - 1;

    // Section 0: Scope
    if (indexPath.section == 0) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"全部应用", @"指定应用"]];
            seg.selectedSegmentIndex = (_kind == CLRuleEditorKindDirectory) ? CLRuleEditorScopeSingleApp : _scope;
            seg.enabled = (_kind != CLRuleEditorKindDirectory);
            [seg addTarget:self action:@selector(scopeChanged:) forControlEvents:UIControlEventValueChanged];
            seg.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:seg];
            UILayoutGuide *m = cell.contentView.layoutMarginsGuide;
            [NSLayoutConstraint activateConstraints:@[
                [seg.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
                [seg.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
                [seg.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],
                [seg.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
            ]];
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleValue1 reuseIdentifier:nil];
        cell.textLabel.text = @"目标应用";
        cell.detailTextLabel.text = (_bundleID.length && ![_bundleID isEqualToString:@"*"]) ? _appName : @"点击选择";
        cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
        return cell;
    }

    // Section 1: Kind & Target
    if (indexPath.section == 1) {
        if (indexPath.row == 0) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UISegmentedControl *seg = [[UISegmentedControl alloc] initWithItems:@[@"按扩展名", @"按文件名", @"按目录"]];
            seg.selectedSegmentIndex = _kind;
            [seg addTarget:self action:@selector(kindChanged:) forControlEvents:UIControlEventValueChanged];
            seg.translatesAutoresizingMaskIntoConstraints = NO;
            [cell.contentView addSubview:seg];
            UILayoutGuide *m = cell.contentView.layoutMarginsGuide;
            [NSLayoutConstraint activateConstraints:@[
                [seg.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
                [seg.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
                [seg.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],
                [seg.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
            ]];
            return cell;
        }
        if (indexPath.row == 1) {
            if (_kind == CLRuleEditorKindExtension) {
                return [self makeTextFieldCellWithTitle:@"扩展名" placeholder:@".mp4,.log,.tmp" text:_targetText
                                              keyboard:UIKeyboardTypeASCIICapable assignTo:&_targetField];
            }
            if (_kind == CLRuleEditorKindName) {
                return [self makeTextFieldCellWithTitle:@"文件名含" placeholder:@"thumb 或 cache" text:_targetText
                                              keyboard:UIKeyboardTypeDefault assignTo:&_targetField];
            }
            return [self makeTextFieldCellWithTitle:@"目录路径" placeholder:@"Library/Caches/..." text:_targetText
                                          keyboard:UIKeyboardTypeASCIICapable assignTo:&_targetField];
        }
        if (indexPath.row == 2 && _kind == CLRuleEditorKindExtension) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.selectionStyle = UITableViewCellSelectionStyleNone;
            UIStackView *row = [UIStackView new];
            row.axis = UILayoutConstraintAxisHorizontal;
            row.spacing = 8;
            row.distribution = UIStackViewDistributionFillEqually;
            row.translatesAutoresizingMaskIntoConstraints = NO;
            for (NSString *ext in @[@".log", @".tmp", @".cache", @".mp4", @".webp"]) {
                UIButton *btn = [UIButton buttonWithType:UIButtonTypeSystem];
                [btn setTitle:ext forState:UIControlStateNormal];
                btn.titleLabel.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightMedium];
                btn.backgroundColor = UIColor.secondarySystemGroupedBackgroundColor;
                btn.layer.cornerRadius = 8;
                [btn addTarget:self action:@selector(quickExtTapped:) forControlEvents:UIControlEventTouchUpInside];
                [row addArrangedSubview:btn];
            }
            [cell.contentView addSubview:row];
            UILayoutGuide *m = cell.contentView.layoutMarginsGuide;
            [NSLayoutConstraint activateConstraints:@[
                [row.leadingAnchor constraintEqualToAnchor:m.leadingAnchor],
                [row.trailingAnchor constraintEqualToAnchor:m.trailingAnchor],
                [row.topAnchor constraintEqualToAnchor:cell.contentView.topAnchor constant:8],
                [row.bottomAnchor constraintEqualToAnchor:cell.contentView.bottomAnchor constant:-8],
            ]];
            return cell;
        }
        if (indexPath.row == 2 && _kind == CLRuleEditorKindDirectory) {
            UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
            cell.textLabel.text = @"浏览容器目录…";
            cell.textLabel.textColor = UIColor.systemBlueColor;
            cell.imageView.image = [UIImage systemImageNamed:@"folder"];
            cell.accessoryType = UITableViewCellAccessoryDisclosureIndicator;
            return cell;
        }
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"清空整个目录";
        UISwitch *sw = [UISwitch new];
        sw.on = _dirPurgeAll;
        [sw addTarget:self action:@selector(dirPurgeAllChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }

    // Section 2: Optional filters
    if (indexPath.section == 2 && indexPath.section != lastSection) {
        if (indexPath.row == 0) {
            return [self makeTextFieldCellWithTitle:@"超过天数" placeholder:@"不限" text:_ageDaysText
                                          keyboard:UIKeyboardTypeNumberPad assignTo:&_ageField];
        }
        if (indexPath.row == 1) {
            return [self makeTextFieldCellWithTitle:@"最小 (KB)" placeholder:@"不限" text:_minKBText
                                          keyboard:UIKeyboardTypeNumberPad assignTo:&_minField];
        }
        if (indexPath.row == 2) {
            return [self makeTextFieldCellWithTitle:@"最大 (KB)" placeholder:@"不限" text:_maxKBText
                                          keyboard:UIKeyboardTypeNumberPad assignTo:&_maxField];
        }
        if (_kind == CLRuleEditorKindDirectory) {
            return [self makeTextFieldCellWithTitle:@"筛选条件" placeholder:@".mp4 或文件名" text:_subfolderText
                                          keyboard:UIKeyboardTypeASCIICapable assignTo:&_subfolderField];
        }
        return [self makeTextFieldCellWithTitle:@"限定子目录" placeholder:@"Library/Caches/..." text:_subfolderText
                                      keyboard:UIKeyboardTypeASCIICapable assignTo:&_subfolderField];
    }

    // Last section: Enable & Preview
    if (indexPath.row == 0) {
        UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
        cell.selectionStyle = UITableViewCellSelectionStyleNone;
        cell.textLabel.text = @"启用规则";
        UISwitch *sw = [UISwitch new];
        sw.on = _enabled;
        [sw addTarget:self action:@selector(enabledChanged:) forControlEvents:UIControlEventValueChanged];
        cell.accessoryView = sw;
        return cell;
    }
    UITableViewCell *cell = [[UITableViewCell alloc] initWithStyle:UITableViewCellStyleDefault reuseIdentifier:nil];
    cell.textLabel.text = @"预览匹配结果";
    cell.textLabel.textColor = UIColor.systemBlueColor;
    cell.imageView.image = [UIImage systemImageNamed:@"doc.text.magnifyingglass"];
    return cell;
}

- (void)tableView:(UITableView *)tableView didSelectRowAtIndexPath:(NSIndexPath *)indexPath
{
    [tableView deselectRowAtIndexPath:indexPath animated:YES];
    NSInteger lastSection = [self numberOfSectionsInTableView:tableView] - 1;
    if (indexPath.section == 0 && indexPath.row == 1) {
        [self pickApp];
        return;
    }
    if (indexPath.section == 1 && indexPath.row == 2 && _kind == CLRuleEditorKindDirectory) {
        [self openDirectoryPicker];
        return;
    }
    if (indexPath.section == lastSection && indexPath.row == 1) {
        [self previewRuleTapped];
    }
}

#pragma mark - Controls

- (void)scopeChanged:(UISegmentedControl *)seg
{
    [self syncFieldsToModel];
    _scope = seg.selectedSegmentIndex;
    if (_scope == CLRuleEditorScopeAllApps) {
        _bundleID = @"*";
        _appName = @"全部应用";
    } else if ([_bundleID isEqualToString:@"*"]) {
        _bundleID = @"";
        _appName = @"";
    }
    [self.tableView reloadData];
}

- (void)kindChanged:(UISegmentedControl *)seg
{
    [self syncFieldsToModel];
    _kind = seg.selectedSegmentIndex;
    if (_kind == CLRuleEditorKindDirectory) {
        _scope = CLRuleEditorScopeSingleApp;
        if ([_bundleID isEqualToString:@"*"]) {
            _bundleID = @"";
            _appName = @"";
        }
        if (!_targetText.length || [_targetText hasPrefix:@"."]) _targetText = @"Library/Caches/";
    } else if (_kind == CLRuleEditorKindExtension && ![_targetText hasPrefix:@"."]) {
        _targetText = @".log,.tmp";
    }
    [self.tableView reloadData];
}

- (void)dirPurgeAllChanged:(UISwitch *)sw
{
    [self syncFieldsToModel];
    _dirPurgeAll = sw.on;
    [self.tableView reloadData];
}

- (void)enabledChanged:(UISwitch *)sw { _enabled = sw.on; }

- (void)quickExtTapped:(UIButton *)btn
{
    [self syncFieldsToModel];
    NSString *ext = btn.currentTitle;
    if (!ext.length) return;
    NSMutableArray<NSString *> *parts = [[cl_custom_clean_parse_extensions(_targetText) copy] mutableCopy];
    if (![parts containsObject:ext]) [parts addObject:ext];
    _targetText = [parts componentsJoinedByString:@","];
    if (_targetField) _targetField.text = _targetText;
}

- (void)pickApp
{
    NSArray<CLCacheItem *> *scanned = [CLCacheStore shared].items;
    NSMutableArray<CLCacheItem *> *apps = [NSMutableArray new];
    for (CLCacheItem *it in scanned) {
        if (!it.crashLogs && it.bundleID.length) [apps addObject:it];
    }
    if (!apps.count) {
        NSArray<CLCacheItem *> *diskApps = cl_all_app_containers(nil, nil);
        if (diskApps.count) [apps addObjectsFromArray:diskApps];
    }
    [apps sortUsingComparator:^NSComparisonResult(CLCacheItem *a, CLCacheItem *b) {
        return [a.name localizedStandardCompare:b.name];
    }];
    if (!apps.count) {
        cl_alert(self, @"暂无可用应用列表", @"请先在快捷清理页扫描一次应用。");
        return;
    }
    UIAlertController *sheet = [UIAlertController alertControllerWithTitle:@"选择应用" message:nil preferredStyle:UIAlertControllerStyleActionSheet];
    NSUInteger limit = MIN(apps.count, (NSUInteger)25);
    for (NSUInteger i = 0; i < limit; i++) {
        CLCacheItem *it = apps[i];
        [sheet addAction:[UIAlertAction actionWithTitle:it.name style:UIAlertActionStyleDefault handler:^(UIAlertAction *__unused a) {
            self->_bundleID = it.bundleID;
            self->_appName = it.name;
            [self.tableView reloadData];
        }]];
    }
    [sheet addAction:[UIAlertAction actionWithTitle:@"取消" style:UIAlertActionStyleCancel handler:nil]];
    sheet.popoverPresentationController.sourceView = self.view;
    sheet.popoverPresentationController.sourceRect = CGRectMake(self.view.bounds.size.width / 2, 120, 1, 1);
    [self presentViewController:sheet animated:YES completion:nil];
}

- (void)openDirectoryPicker
{
    [self syncFieldsToModel];
    CLRulePickerViewController *picker = [[CLRulePickerViewController alloc] init];
    __weak typeof(self) weakSelf = self;
    picker.onSaved = ^{
        typeof(self) strongSelf = weakSelf;
        if (!strongSelf) return;
        if (strongSelf.onSaved) strongSelf.onSaved();
        [strongSelf.navigationController popToRootViewControllerAnimated:YES];
    };
    [self.navigationController pushViewController:picker animated:YES];
}

- (void)previewRuleTapped
{
    NSString *err = nil;
    NSDictionary *rule = [self buildRuleWithError:&err];
    if (!rule) {
        cl_alert(self, @"规则不完整", err);
        return;
    }
    NSArray<CLCacheItem *> *apps = [CLCacheStore shared].items;
    if (!apps.count) {
        cl_alert(self, @"暂无扫描缓存", @"请先去快捷清理页扫描一次，再预览匹配结果。");
        return;
    }
    cl_custom_clean_dry_run(apps, rule, nil, ^(NSDictionary *result) {
        dispatch_async(dispatch_get_main_queue(), ^{
            NSString *reason = result[@"reason"];
            if (reason.length) {
                cl_alert(self, @"无法预览", reason);
                return;
            }
            NSUInteger matched = [result[@"matched"] unsignedIntegerValue];
            unsigned long long bytes = [result[@"bytes"] unsignedLongLongValue];
            NSUInteger appsHit = [result[@"apps"] unsignedIntegerValue];
            NSArray *sample = result[@"sample"];
            NSMutableString *msg = [NSMutableString stringWithFormat:@"预计匹配 %lu 个文件（%@），涉及 %lu 个应用。",
                                    (unsigned long)matched, cl_size_text(bytes), (unsigned long)appsHit];
            if (sample.count) {
                NSArray *head = [sample subarrayWithRange:NSMakeRange(0, MIN(sample.count, (NSUInteger)6))];
                [msg appendFormat:@"\n\n%@", [head componentsJoinedByString:@"\n"]];
            }
            cl_alert(self, @"规则预览", msg);
        });
    });
}

- (void)saveTapped
{
    NSString *err = nil;
    NSDictionary *rule = [self buildRuleWithError:&err];
    if (!rule) {
        cl_alert(self, @"无法保存规则", err);
        return;
    }

    NSMutableArray<NSDictionary *> *rules = [cl_custom_clean_rules() mutableCopy] ?: [NSMutableArray new];
    if (_editingRule[CLCustomRuleIDKey]) {
        NSString *rid = _editingRule[CLCustomRuleIDKey];
        NSUInteger idx = [rules indexOfObjectPassingTest:^BOOL(NSDictionary *r, NSUInteger __unused i, BOOL *__unused s) {
            return [r[CLCustomRuleIDKey] isEqualToString:rid];
        }];
        if (idx != NSNotFound) rules[idx] = rule;
        else [rules addObject:rule];
    } else {
        [rules addObject:rule];
    }
    cl_custom_clean_save_rules(rules);
    if (self.onSaved) self.onSaved();
    [self.navigationController popViewControllerAnimated:YES];
}

@end
