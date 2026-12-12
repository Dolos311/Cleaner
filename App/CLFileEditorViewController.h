//
//  CLFileEditorViewController.h
//  Cleaner 1.0 — File preview (image / text) & writable text editor.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CLFileEditorViewController : UIViewController
@property (nonatomic, copy) NSString *filePath;
@property (nonatomic, copy, nullable) void (^onSaved)(void);
- (instancetype)initWithFilePath:(NSString *)filePath;
@end

NS_ASSUME_NONNULL_END
