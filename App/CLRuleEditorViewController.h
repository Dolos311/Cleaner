//
//  CLRuleEditorViewController.h
//  Cleaner 1.0 — Structured custom rule builder & editor.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CLRuleEditorViewController : UITableViewController
@property (nonatomic, copy, nullable) void (^onSaved)(void);
- (instancetype)initWithRule:(nullable NSDictionary *)rule;
@end

NS_ASSUME_NONNULL_END
