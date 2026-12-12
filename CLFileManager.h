//
//  CLFileManager.h
//  Cleaner
//
//  File manager root, clipboard, file info inspector, and operation history UI.
//  GPL-3.0-or-later.
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CLFileSortField) {
    CLFileSortName = 0,
    CLFileSortSize = 1,
    CLFileSortDate = 2,
    CLFileSortType = 3,
};

typedef NS_ENUM(NSInteger, CLClipboardOperation) {
    CLClipboardCopy = 0,
    CLClipboardMove = 1,
};

@interface CLFileClipboard : NSObject
+ (instancetype)shared;
@property (nonatomic, copy) NSArray<NSString *> *paths;
@property (nonatomic) CLClipboardOperation operation;
- (void)setPaths:(NSArray<NSString *> *)paths operation:(CLClipboardOperation)operation;
- (void)clear;
- (BOOL)hasItems;
- (NSString *)summaryText;
@end

@interface CLFileManagerRootViewController : UITableViewController
@end

@interface CLFileInfoViewController : UITableViewController
- (instancetype)initWithPath:(NSString *)path;
@end

@interface CLHistoryViewController : UITableViewController
@end

NS_ASSUME_NONNULL_END
