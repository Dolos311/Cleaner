//
//  CLCache.h
//  Cleaner v2 — cache measurement, validation and purge.
//

#import <Foundation/Foundation.h>
#import "CLScan.h"

NS_ASSUME_NONNULL_BEGIN

// Crash logs live in a system group, reachable through worse_query on iOS 27 only.
extern NSString *const CLCrashLogsPath;

typedef NS_ENUM(NSInteger, CLMeasureResult) {
    CLMeasureResultMissing,
    CLMeasureResultKnown,
    CLMeasureResultLimited,
    CLMeasureResultCancelled,
};

// Total byte size of regular files below dir. A missing directory is Missing
// (size 0); an unreadable subtree makes the result Limited instead of silently
// undercounting. Grants access when the root cannot be listed.
CLMeasureResult cl_measure_tree(NSString *dir, CLScanCancellation *_Nullable cancellation,
                                unsigned long long *_Nullable bytes);

// Deletes every item *inside* dir (dir itself stays). No backup — for caches.
// Adds freed bytes to *freed. A missing dir counts as done; NO if dir cannot
// be read or listed, ancestry contains links (except canonical /var), the target
// changes, or some items could not be removed. Child links are not followed.
BOOL cl_purge_contents(NSString *dir, unsigned long long *freed);
// Cancellable variant for long cache cleans; returns NO when cancelled.
BOOL cl_purge_contents_cancellable(NSString *dir, unsigned long long *freed,
                                   CLScanCancellation *_Nullable cancellation);

// Safe-mode purge: walks targetDir inside containerPath and deletes ONLY items
// classified as NormalCache or TempFile by cl_classify_data_safety(). Protected
// items (databases, chat history, account configs, user files, unknown) are
// skipped and counted in *protectedSkipped.
BOOL cl_purge_safe_target(NSString *targetDir, NSString *containerPath, BOOL appWhitelisted,
                          unsigned long long *freed, NSUInteger *_Nullable protectedSkipped,
                          CLScanCancellation *_Nullable cancellation);

// fd-based size measurement of a tree, never following symlinks (v2.3,
// borrowed from YangJiiii/3105 — see docs/GITHUB-RESEARCH-v2.3.md). *bytes
// receives the total (0 when missing/limited); *subdirsOut, when non-NULL,
// receives the top-5 first-level subdirectories as @{@"name", @"bytes"}.
CLMeasureResult cl_measure_tree_subdirs(NSString *dir, CLScanCancellation *_Nullable cancellation,
                                        unsigned long long *bytes,
                                        NSArray<NSDictionary *> *_Nullable *_Nullable subdirsOut);

// Delete the contents of a folder inside a container (never the container
// itself, never through a symlink), for per-folder cleaning and custom
// cleaning. *freed receives the bytes removed. NO with *reason in Chinese.
BOOL cl_purge_folder_contents(NSString *path, NSString *container, unsigned long long *_Nullable freed,
                              NSString *_Nullable *_Nullable reason);

// Delete regular files matching extensions (e.g. @[@".mp4", @".log"]) or name
// substrings inside a container's Library/Caches and tmp only — the custom
// cleaning engine. Files under an excluded relative path are skipped.
// *freed receives the bytes removed; *failed the count of entries that
// could not be deleted.
BOOL cl_clean_matching_files(NSString *container, NSArray<NSString *> *_Nullable extensions,
                             NSArray<NSString *> *_Nullable nameSubstrings,
                             NSArray<NSString *> *_Nullable excludedRelativePaths,
                             unsigned long long *_Nullable freed, NSUInteger *_Nullable failed,
                             NSString *_Nullable *_Nullable reason);

// Filtered variant (v2.4): age filter (only files older than minAgeSeconds),
// size filter (minSize <= size <= maxSize, 0 = no bound), a subfolder scope
// (roots: container-relative paths under Library/Caches or tmp; nil = both),
// dry-run preview (count + sample, delete nothing) and cancellation.
// The result reports per-item accounting: freed / failed / skipped
// (pattern-matched but filtered out) / matched / matchedBytes, plus up to
// 50 matched relative paths for the preview, and up to 50 failed and
// skipped relative paths each, so no failure or skip is silent (v2.6).
// Matching rules (v2.6, exact — the preview set must equal the delete
// set): an extension matches only the file's real extension — the name
// must be LONGER than the extension (a bare ".mp4" dotfile does not
// match) and end with it, so ".mp4" never matches ".mp4.bak" or "xmp4";
// extension and name-substring matching are both case-insensitive (both
// sides lowercased). Preview and execution run the SAME walk with the
// same matcher; the only difference is dryRun (count vs unlink).
// The container identity is re-checked before every delete; if it
// changes mid-walk the walk stops.
typedef struct {
    NSTimeInterval minAgeSeconds;
    unsigned long long minSize;
    unsigned long long maxSize;
    NSArray<NSString *> *_Nullable roots;
    BOOL dryRun;
    CLScanCancellation *_Nullable cancellation;
    // v2.5: when YES, roots may be any container-relative directory, not
    // just Library/Caches or tmp. Only the custom-rule engine sets this,
    // only for a validated directory rule (the directory was picked in
    // the picker and passed cl_custom_clean_validate_rule); the fd walk
    // itself is equally safe anywhere inside the container (no-follow,
    // identity re-check before every delete). All other callers keep the
    // Caches/tmp restriction.
    BOOL rootsMayBeAnywhere;
} CLCleanMatchOptions;

typedef struct {
    unsigned long long freed;
    NSUInteger failed;
    NSUInteger skipped;
    NSUInteger matched;
    unsigned long long matchedBytes;
    NSArray<NSString *> *_Nullable samplePaths;
    // v2.6: every failed / skipped file, listed with its reason
    // ("rel/path · 删除失败", "rel/path · 太新", "rel/path · 太小/太大"),
    // capped at 50 each — a failed or skipped file is never silent.
    NSArray<NSString *> *_Nullable failedPaths;
    NSArray<NSString *> *_Nullable skippedPaths;
    BOOL limited;
} CLCleanMatchResult;

BOOL cl_clean_matching_files_filtered(NSString *container, NSArray<NSString *> *_Nullable extensions,
                                      NSArray<NSString *> *_Nullable nameSubstrings,
                                      NSArray<NSString *> *_Nullable excludedRelativePaths,
                                      const CLCleanMatchOptions *_Nullable options,
                                      CLCleanMatchResult *_Nullable resultOut,
                                      NSString *_Nullable *_Nullable reason);

// fd-relative removal shared with CLGrant's copy_contents (same-file staging).
// *freed is optional (callers cleaning a partial stage pass NULL).
BOOL cl_remove_entry(int parent, NSString *name, NSString *path, unsigned long long *_Nullable freed,
                     CLScanCancellation *_Nullable cancellation);

@interface CLCacheTargetRecord : NSObject
@property (nonatomic, copy) NSString *path;
@property (nonatomic, copy) NSString *relativePath;
@property (nonatomic) BOOL existed;
@property (nonatomic) BOOL identityKnown;
@property (nonatomic) dev_t device;
@property (nonatomic) ino_t inode;
@property (nonatomic) mode_t mode;
@end

@interface CLCacheItem : NSObject
@property (nonatomic, copy) NSString *name;        // app name or "Crash Logs"
@property (nonatomic, copy) NSString *bundleID;    // for the icon; nil for logs
@property (nonatomic, copy) NSArray<NSString *> *targets;  // dirs to purge
@property (nonatomic) unsigned long long cacheBytes;
@property (nonatomic) unsigned long long tempBytes;
// Top-5 Caches subdirectories, each @{@"name": NSString, @"bytes": NSNumber}
// (v2.3) — the directory view shows them instead of guessing a folder's size.
@property (nonatomic, copy) NSArray<NSDictionary *> *cacheSubdirs;
@property (nonatomic) BOOL cacheKnown;
@property (nonatomic) BOOL tempKnown;
@property (nonatomic) BOOL limited;
// v2.8: the sizes were NOT measured — the item was built by the
// targets-only scan (cl_cache_targets_only_item), which skips the tree
// walks. cacheBytes/tempBytes are 0 and unknown, NOT "nothing to clean".
// The item is still purgeable: validation is identity-based (container
// + target records), never size-based. The background clean uses these
// items; the UI never shows them (the clean page always shows measured
// items, or the persisted display-only list — see below).
@property (nonatomic) BOOL unmeasured;
@property (nonatomic) BOOL crashLogs;
@property (nonatomic, copy) NSString *containerPath;
@property (nonatomic) BOOL containerIdentityKnown;
@property (nonatomic) dev_t containerDevice;
@property (nonatomic) ino_t containerInode;
@property (nonatomic) mode_t containerMode;
@property (nonatomic, copy) NSArray<CLCacheTargetRecord *> *targetRecords;
@property (nonatomic) BOOL selected;
@property (nonatomic, readonly) unsigned long long bytes;
@end

typedef NS_ENUM(NSInteger, CLCacheMeasurementState) {
    CLCacheMeasurementMissing,
    CLCacheMeasurementKnown,
    CLCacheMeasurementLimited,
    CLCacheMeasurementCancelled,
};

// Re-validates a scanned item right before purging it; NO with *reason when
// the container or any target changed, or the path ancestry became unsafe.
BOOL CLCacheValidateItem(CLCacheItem *item, NSString * _Nullable * _Nullable reason);

// v2.8 fast path — targets-only scan. Builds a purgeable item for one
// container WITHOUT measuring its trees (no CLCacheMeasureDirectory*
// calls at all): grant + safety + stat + label + target records only.
// The item is marked unmeasured (sizes unknown, 0); it is limited only
// when the container cannot be granted, fails the safety check, or has
// no identity — exactly like the measured scan's limited rows, so the
// background clean counts it as skipped instead of silently dropping
// the app. Returns nil only when the scan was cancelled. Never measures:
// the regression test asserts the measurement counter stays at 0.
CLCacheItem *_Nullable cl_cache_targets_only_item(NSString *container,
                                                 CLScanCancellation *_Nullable cancellation);

// v2.8 cached first paint — the last completed scan's item list,
// persisted so the clean page can paint instantly on a cold launch
// instead of showing an empty spinner until the first measurement batch
// arrives. Display-only: the items carry no target records and can never
// be cleaned (the clean button stays hidden while the refresh scan runs;
// the refresh replaces them with fresh measured items). Saved by
// CLCacheStore.updateWithItems; entries older than 24 h (the measurement
// cache TTL) are dropped on load, and a corrupt file loads as empty.
void cl_cache_save_items(NSArray<CLCacheItem *> *items, NSUInteger totalApps);
NSArray<CLCacheItem *> *_Nullable cl_cache_load_items(NSTimeInterval *_Nullable savedAtOut);

// v2.9: batch merge for the clean page (moved from CLCleanerViewController
// so the table-update invariant is unit-testable). The merge key is the
// bundle id for apps (one row per app), the target path for the crash-logs
// row, the container path as a fallback.
// cl_cache_merge_items merges fresh measurements into the current list:
// a fresh row for the same key REPLACES the cached row in place (carrying
// the user's selection over), a genuinely new row is appended, and the
// result is sorted by bytes descending. *replacedOut (if given) gets the
// fresh rows that replaced a cached row. *movedOut (if given) is YES when
// any replaced row changed position after the re-sort — its own bytes
// changed, or a new row was inserted above it. A moved row MUST NOT be
// updated with reloadRowsAtIndexPaths (the path has to exist before AND
// after the update, at the same index); the caller must fall back to a
// plain reloadData for that batch.
NSString *CLCacheItemMergeKey(CLCacheItem *item);
NSArray<CLCacheItem *> *cl_cache_merge_items(NSArray<CLCacheItem *> *current,
                                             NSArray<CLCacheItem *> *fresh,
                                             NSSet<CLCacheItem *> *_Nullable *_Nullable replacedOut,
                                             BOOL *movedOut);

#ifdef CL_ACCESS_TESTING
// Test hook: counts tree-measurement calls (CLCacheMeasureDirectory*).
// The targets-only scan must leave it at 0.
NSUInteger cl_test_measure_call_count(void);
// Test hook: overrides the persisted-items path (the test points it at a
// temp file). Nil in production.
extern NSString *cl_test_items_cache_path;
#endif

// Every app container under Data/Application, from the filesystem —
// independent of the scan store, so the rule picker lists apps that
// were never scanned (v2.7). Lightweight items (name, bundleID,
// containerPath only — no cache measurement), one per bundle id, sorted
// by name. Runs on the caller's queue (off the main thread —
// cl_load_display_names blocks); progress is the enumerate progress.
// Nil when the enumeration fails or is cancelled.
NSArray<CLCacheItem *> *_Nullable cl_all_app_containers(
    CLScanCancellation *_Nullable cancellation,
    void (^_Nullable progress)(int64_t done, int64_t total, NSUInteger found));

// Last completed scan, shared by Home and the Cleaner page.
extern NSString *const CLCacheStoreDidUpdateNotification;

@interface CLCacheStore : NSObject
@property (nonatomic, copy, readonly) NSArray<CLCacheItem *> *items;
@property (nonatomic, readonly) unsigned long long totalBytes;
@property (nonatomic, readonly) NSUInteger appCount;
// Total DISTINCT APPS measured in the last scan (v2.5: distinct bundle
// ids of Application containers — one app can own several containers, so
// a container count is not an app count; v2.4 counted containers and
// showed 267 for 114 apps). Unlike appCount, this does not drop apps whose
// cache is under 64KB — so after a clean, when every app is ~0 bytes and
// appCount falls to 0, the home still shows the real app total (114).
// v2.3 counted every container and showed 1226. See REFACTOR-v2 §12.
@property (nonatomic, readonly) NSUInteger totalAppCount;
@property (nonatomic, readonly) BOOL limited;
@property (nonatomic, readonly) NSTimeInterval lastScanFinished;
// YES while any page is scanning (Home skips starting a second scan).
@property (nonatomic) BOOL scanning;
+ (instancetype)shared;
- (void)updateWithItems:(NSArray<CLCacheItem *> *)items limited:(BOOL)limited totalApps:(NSUInteger)totalApps;
// Forget the shared container scan + name database, and mark the store's
// last scan as stale, so the next scan is fresh.
- (void)invalidateScan;
@end

// One cache scan at a time; starting cancels the previous one. Progress and
// completion run off the main thread; the caller hops to main. Completion is
// always called, including when the scan was cancelled (cancelled=YES, items
// nil) — callers must reset their scanning state in that branch instead of
// assuming a later completion will arrive.
@interface CLCacheScanner : NSObject
// progress is optional (Home passes nil; all call sites nil-check it).
- (void)startWithProgress:(void (^_Nullable)(NSString *status))progress
               completion:(void (^)(NSArray<CLCacheItem *> *items, BOOL limited, NSString *note, BOOL cancelled, NSUInteger totalApps))completion;
// Same scan, but finished items are also delivered in batches (sorted by
// size, largest first) as soon as they are measured, so rows appear while
// the scan is still running instead of all at once at the end. itemsUpdate
// is optional (nil = behave exactly like startWithProgress:completion:).
// Batches are a preview: the final completion still delivers the complete,
// fully sorted list, which the caller treats as authoritative.
- (void)startWithProgress:(void (^_Nullable)(NSString *status))progress
              itemsUpdate:(void (^_Nullable)(NSArray<CLCacheItem *> *newItems))itemsUpdate
               completion:(void (^)(NSArray<CLCacheItem *> *items, BOOL limited, NSString *note, BOOL cancelled, NSUInteger totalApps))completion;
// v2.8 fast path — the same scan with NO tree measurement at all
// (targets-only items: grant + safety + stat + label + target records).
// The background clean uses this: the purge needs targets, not sizes,
// and the purge itself counts the freed bytes — measuring first meant
// walking every changed cache tree twice (measure, then purge) and
// deleting nothing until all measuring was done. No itemsUpdate batches
// (the caller does not display anything); the completion signature is
// the same as the measured scan.
- (void)startTargetsOnlyWithProgress:(void (^_Nullable)(NSString *status))progress
                          completion:(void (^)(NSArray<CLCacheItem *> *items, BOOL limited, NSString *note, BOOL cancelled, NSUInteger totalApps))completion;
- (void)cancel;
@end

NS_ASSUME_NONNULL_END
