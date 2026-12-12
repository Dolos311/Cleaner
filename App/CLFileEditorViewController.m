//
//  CLFileEditorViewController.m
//  Cleaner 1.0 — File preview (image / text) & writable text editor.
//

#import "CLFileEditorViewController.h"
#import "CLFileOperations.h"
#import "CLUI.h"

@implementation CLFileEditorViewController {
    UITextView *_textView;
    UIImageView *_imageView;
    UILabel *_noticeLabel;
    BOOL _writable;
    BOOL _isImage;
    BOOL _truncated;
}

- (instancetype)initWithFilePath:(NSString *)filePath
{
    self = [super init];
    if (self) {
        _filePath = [filePath copy];
        self.title = filePath.lastPathComponent ?: @"文件预览";
    }
    return self;
}

- (void)viewDidLoad
{
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.systemBackgroundColor;

    NSString *ext = _filePath.pathExtension.lowercaseString;
    _isImage = [@[@"png", @"jpg", @"jpeg", @"gif", @"webp", @"heic", @"bmp", @"tiff"] containsObject:ext];

    UIBarButtonItem *shareBtn = [[UIBarButtonItem alloc] initWithBarButtonSystemItem:UIBarButtonSystemItemAction
                                                                              target:self
                                                                              action:@selector(shareTapped)];
    if (_isImage) {
        self.navigationItem.rightBarButtonItem = shareBtn;
        [self loadImagePreview];
    } else {
        UIBarButtonItem *saveBtn = [[UIBarButtonItem alloc] initWithTitle:@"保存"
                                                                    style:cl_primary_button_style()
                                                                   target:self
                                                                   action:@selector(saveTapped)];
        saveBtn.enabled = NO;
        self.navigationItem.rightBarButtonItems = @[saveBtn, shareBtn];
        [self loadTextPreviewWithSaveButton:saveBtn];
    }
}

- (void)loadImagePreview
{
    UIScrollView *scroll = [UIScrollView new];
    scroll.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:scroll];
    _imageView = [UIImageView new];
    _imageView.contentMode = UIViewContentModeScaleAspectFit;
    _imageView.translatesAutoresizingMaskIntoConstraints = NO;
    [scroll addSubview:_imageView];
    [NSLayoutConstraint activateConstraints:@[
        [scroll.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [scroll.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [scroll.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor],
        [scroll.bottomAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.bottomAnchor],
        [_imageView.leadingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.leadingAnchor constant:16],
        [_imageView.trailingAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.trailingAnchor constant:-16],
        [_imageView.topAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.topAnchor constant:16],
        [_imageView.bottomAnchor constraintEqualToAnchor:scroll.frameLayoutGuide.bottomAnchor constant:-16],
    ]];

    dispatch_async(cl_io(), ^{
        NSData *data = [NSData dataWithContentsOfFile:self->_filePath];
        UIImage *img = data ? [UIImage imageWithData:data] : nil;
        dispatch_async(dispatch_get_main_queue(), ^{
            if (img) {
                self->_imageView.image = img;
            } else {
                cl_alert(self, @"无法预览图片", @"文件损坏或当前权限不可读取。");
            }
        });
    });
}

- (void)loadTextPreviewWithSaveButton:(UIBarButtonItem *)saveBtn
{
    _noticeLabel = [UILabel new];
    _noticeLabel.font = [UIFont preferredFontForTextStyle:UIFontTextStyleFootnote];
    _noticeLabel.textColor = UIColor.secondaryLabelColor;
    _noticeLabel.textAlignment = NSTextAlignmentCenter;
    _noticeLabel.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_noticeLabel];

    _textView = [UITextView new];
    _textView.font = [UIFont monospacedSystemFontOfSize:13 weight:UIFontWeightRegular];
    _textView.autocorrectionType = UITextAutocorrectionTypeNo;
    _textView.autocapitalizationType = UITextAutocapitalizationTypeNone;
    _textView.translatesAutoresizingMaskIntoConstraints = NO;
    [self.view addSubview:_textView];

    [NSLayoutConstraint activateConstraints:@[
        [_noticeLabel.topAnchor constraintEqualToAnchor:self.view.safeAreaLayoutGuide.topAnchor constant:6],
        [_noticeLabel.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor constant:16],
        [_noticeLabel.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor constant:-16],
        [_textView.topAnchor constraintEqualToAnchor:_noticeLabel.bottomAnchor constant:6],
        [_textView.leadingAnchor constraintEqualToAnchor:self.view.leadingAnchor],
        [_textView.trailingAnchor constraintEqualToAnchor:self.view.trailingAnchor],
        [_textView.bottomAnchor constraintEqualToAnchor:self.view.keyboardLayoutGuide.topAnchor],
    ]];

    dispatch_async(cl_io(), ^{
        CLFileEntry *entry = cl_file_stat_entry(self->_filePath, nil);
        BOOL truncated = NO;
        NSString *err = nil;
        NSString *text = cl_file_read_text(self->_filePath, 1024 * 1024, &truncated, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (!text) {
                self->_textView.editable = NO;
                self->_noticeLabel.text = err ?: @"无法以文本方式打开";
                return;
            }
            self->_truncated = truncated;
            self->_writable = entry ? (entry.writable && !truncated) : NO;
            self->_textView.text = text;
            self->_textView.editable = self->_writable;
            saveBtn.enabled = self->_writable;
            if (truncated) {
                self->_noticeLabel.text = @"文件超过 1 MB，仅显示前 1 MB（只读）";
            } else if (!self->_writable) {
                self->_noticeLabel.text = @"当前文件为只读模式";
            } else {
                self->_noticeLabel.text = @"可编辑 · 修改后点击右上角保存";
            }
        });
    });
}

- (void)saveTapped
{
    if (!_writable) return;
    NSString *content = _textView.text ?: @"";
    dispatch_async(cl_io(), ^{
        NSString *err = nil;
        BOOL ok = cl_file_write_text(self->_filePath, content, &err);
        dispatch_async(dispatch_get_main_queue(), ^{
            if (ok) {
                if (self.onSaved) self.onSaved();
                cl_alert(self, @"已保存", self->_filePath.lastPathComponent);
            } else {
                cl_alert(self, @"保存失败", err ?: @"当前权限不允许写入");
            }
        });
    });
}

- (void)shareTapped
{
    NSURL *url = [NSURL fileURLWithPath:_filePath];
    UIActivityViewController *vc = [[UIActivityViewController alloc] initWithActivityItems:@[url] applicationActivities:nil];
    vc.popoverPresentationController.barButtonItem = self.navigationItem.rightBarButtonItems.lastObject;
    [self presentViewController:vc animated:YES completion:nil];
}

@end
