//
//  CLFileManagerViewController.h
//  Cleaner 1.0 — Full iOS file manager (Filza / MT Manager inspired).
//

#import <UIKit/UIKit.h>

NS_ASSUME_NONNULL_BEGIN

@interface CLFileManagerViewController : UITableViewController <UISearchResultsUpdating, UIDocumentPickerDelegate>
- (instancetype)initWithDirectoryPath:(nullable NSString *)path;
@end

NS_ASSUME_NONNULL_END
