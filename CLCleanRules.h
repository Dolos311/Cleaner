//
//  CLCleanRules.h
//  Cleaner
//
//  Safe-mode data classification, file-level cache inspection, and per-app
//  trust whitelist management.
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>
#import "WQAccess.h"

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CLDataSafetyCategory) {
    CLDataCategorySafeCache = 0,     // Confirmed safe cache (deletable in Safe Mode)
    CLDataCategoryTempFile = 1,      // Confirmed safe temporary file (deletable in Safe Mode)
    CLDataCategoryChatHistory = 2,   // Forbidden: chat logs / message stores
    CLDataCategoryDatabase = 3,      // Forbidden: SQLite / Realm / LevelDB / CoreData
    CLDataCategoryAccountConfig = 4, // Forbidden: preferences / cookies / tokens / auth
    CLDataCategoryUserFiles = 5,     // Forbidden: user documents / media / downloads
    CLDataCategoryUnknown = 6,       // Default protected: unknown or unverified data
};

NSString *cl_category_title(CLDataSafetyCategory category);
BOOL cl_category_is_deletable(CLDataSafetyCategory category);

// Classifies a single relative path (relative to app container root, e.g.
// "Library/Caches/com.foo/img.jpg" or "tmp/foo.tmp") and file mode.
// Never relies on app name or extension alone: checks container location,
// path ancestry keywords, filename patterns, and file type (symlinks/special
// files are always protected).
CLDataSafetyCategory cl_classify_relative_path(NSString *relativePath, BOOL isDirectory, BOOL isSymlink, BOOL isRegular);

@interface CLCleanEntry : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *relativePath;
@property (nonatomic) CLDataSafetyCategory category;
@property (nonatomic) BOOL isDirectory;
@property (nonatomic) unsigned long long bytes;
@property (nonatomic) NSUInteger fileCount;
@property (nonatomic) BOOL deletable;
@property (nonatomic, copy) NSString *reason;
@end

@interface CLCleanScanPreview : NSObject
@property (nonatomic, copy) NSArray<CLCleanEntry *> *safeEntries;
@property (nonatomic, copy) NSArray<CLCleanEntry *> *protectedEntries;
@property (nonatomic) unsigned long long safeCacheBytes;
@property (nonatomic) unsigned long long safeTempBytes;
@property (nonatomic) unsigned long long protectedBytes;
@property (nonatomic) NSUInteger safeFileCount;
@property (nonatomic) NSUInteger protectedFileCount;
@property (nonatomic) BOOL limited;
@end

// Scans `Library/Caches` and `tmp` inside `containerPath` in Safe Mode,
// separating confirmed-deletable entries from protected entries.
// If `whitelisted` is YES, `tmp` and non-strict entries are additionally
// held back as protected unless explicitly permitted.
CLCleanScanPreview *_Nullable cl_scan_safe_preview(NSString *containerPath,
                                                   BOOL whitelisted,
                                                   WQScanCancellation *_Nullable cancellation);

// Safely deletes only the confirmed `safeEntries` inside `containerPath`,
// re-verifying symlink ancestry and container identity before each removal.
// Returns YES if all attempted safe entries were removed (or already absent).
BOOL cl_clean_safe_entries(NSString *containerPath,
                           NSArray<CLCleanEntry *> *safeEntries,
                           WQScanCancellation *_Nullable cancellation,
                           unsigned long long *_Nullable freedBytesOut,
                           NSUInteger *_Nullable deletedCountOut,
                           NSArray<NSString *> *_Nullable *_Nullable failedReasonsOut);

#pragma mark - App Trust Whitelist

NSSet<NSString *> *cl_whitelist_bundle_ids(void);
BOOL cl_whitelist_contains(NSString *_Nullable bundleID);
void cl_whitelist_set_trusted(NSString *bundleID, BOOL trusted);
NSArray<NSString *> *cl_whitelist_sorted_bundle_ids(void);

NS_ASSUME_NONNULL_END
