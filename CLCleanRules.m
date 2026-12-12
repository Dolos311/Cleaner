//
//  CLCleanRules.m
//  Cleaner
//
//  Safe-mode data classification, file-level cache inspection, and per-app
//  trust whitelist management.
//  GPL-3.0-or-later.
//

#import "CLCleanRules.h"
#import "WQAccessSafety.h"
#import "WQCacheSafety.h"
#import <dirent.h>
#import <errno.h>
#import <fcntl.h>
#import <sys/stat.h>
#import <unistd.h>

static NSString *const kCLWhitelistKey = @"CLTrustedBundleIDs_v1";

NSString *cl_category_title(CLDataSafetyCategory category)
{
    switch (category) {
        case CLDataCategorySafeCache: return @"普通缓存";
        case CLDataCategoryTempFile: return @"临时文件";
        case CLDataCategoryChatHistory: return @"聊天记录（禁止清理）";
        case CLDataCategoryDatabase: return @"数据库（禁止清理）";
        case CLDataCategoryAccountConfig: return @"账号配置（禁止清理）";
        case CLDataCategoryUserFiles: return @"用户个人文件（禁止清理）";
        case CLDataCategoryUnknown: return @"未知用途数据（默认保护）";
    }
    return @"未知用途数据（默认保护）";
}

BOOL cl_category_is_deletable(CLDataSafetyCategory category)
{
    return category == CLDataCategorySafeCache || category == CLDataCategoryTempFile;
}

static BOOL cl_name_matches_any(NSString *lower, NSArray<NSString *> *tokens)
{
    for (NSString *t in tokens) {
        if ([lower containsString:t]) return YES;
    }
    return NO;
}

static BOOL cl_has_suffix_any(NSString *lower, NSArray<NSString *> *suffixes)
{
    for (NSString *s in suffixes) {
        if ([lower hasSuffix:s]) return YES;
    }
    return NO;
}

CLDataSafetyCategory cl_classify_relative_path(NSString *relativePath, BOOL isDirectory, BOOL isSymlink, BOOL isRegular)
{
    if (!relativePath.length || isSymlink) return CLDataCategoryUnknown;
    if (!isDirectory && !isRegular) return CLDataCategoryUnknown;

    NSString *norm = [relativePath stringByStandardizingPath];
    while ([norm hasPrefix:@"/"]) norm = [norm substringFromIndex:1];
    if (!norm.length || [norm containsString:@".."]) return CLDataCategoryUnknown;

    NSString *lower = norm.lowercaseString;
    NSString *fileName = norm.lastPathComponent.lowercaseString;

    // 1. Protect any path outside Library/Caches and tmp immediately.
    BOOL inCaches = [lower isEqualToString:@"library/caches"] || [lower hasPrefix:@"library/caches/"];
    BOOL inTmp = [lower isEqualToString:@"tmp"] || [lower hasPrefix:@"tmp/"];
    if (!inCaches && !inTmp) {
        if ([lower hasPrefix:@"documents"] || [lower hasPrefix:@"library/application support"] ||
            [lower hasPrefix:@"media"] || [lower hasPrefix:@"downloads"]) {
            return CLDataCategoryUserFiles;
        }
        if ([lower hasPrefix:@"library/preferences"] || [lower hasPrefix:@"library/cookies"] ||
            [lower hasPrefix:@"library/keychains"]) {
            return CLDataCategoryAccountConfig;
        }
        return CLDataCategoryUnknown;
    }

    // 2. Even inside Library/Caches or tmp, strictly protect databases,
    // chat history, account/auth configs, and user files.
    if (cl_name_matches_any(lower, @[
        @"mm.sqlite", @"wcdb", @"enmicromsg", @"fts_", @"chatstorage",
        @"chat_history", @"chatdb", @"imessage", @"msgstore", @"tgdata",
        @"wechatprivate", @"qq.db"
    ])) {
        return CLDataCategoryChatHistory;
    }

    if (cl_has_suffix_any(fileName, @[
        @".sqlite", @".sqlite3", @".sqlite-wal", @".sqlite-shm",
        @".db", @".db-wal", @".db-shm", @".db-journal",
        @".realm", @".realm.lock", @".leveldb", @".rdb", @".mdb",
        @".storedata", @".coredata"
    ]) || cl_name_matches_any(fileName, @[@"realm", @"leveldb", @"coredata"])) {
        return CLDataCategoryDatabase;
    }

    if (cl_has_suffix_any(fileName, @[
        @".binarycookies", @".keychain", @".mobileprovision", @".p12", @".cer", @".pem"
    ]) || cl_name_matches_any(lower, @[
        @"preferences", @"keychain", @"cookies", @"auth", @"token",
        @"session", @"credential", @"account", @"login", @"oauth",
        @"userdefaults", @"user_profile", @"secret", @"wallet", @"keystore", @"mnemonic"
    ])) {
        return CLDataCategoryAccountConfig;
    }

    if (cl_name_matches_any(lower, @[
        @"/documents/", @"/user/", @"/backup/", @"/backups/", @"/favorites/", @"/downloads/"
    ])) {
        return CLDataCategoryUserFiles;
    }

    // Protect active lock / socket / plist files in tmp or unknown root files.
    if ([fileName hasSuffix:@".lock"] || [fileName hasSuffix:@".sock"] || [fileName hasPrefix:@"."]) {
        return CLDataCategoryUnknown;
    }

    if (inTmp) {
        return CLDataCategoryTempFile;
    }

    // Inside Library/Caches:
    // Known safe cache directories or regular files inside Caches that passed
    // all sensitive checks above.
    return CLDataCategorySafeCache;
}

@implementation CLCleanEntry
@end

@implementation CLCleanScanPreview
@end

static void cl_measure_subtree_stats(NSString *dirPath,
                                     NSString *containerPath,
                                     NSString *relativeRoot,
                                     BOOL whitelisted,
                                     WQScanCancellation *cancellation,
                                     NSMutableArray<CLCleanEntry *> *safeOut,
                                     NSMutableArray<CLCleanEntry *> *protectedOut,
                                     unsigned long long *safeCacheBytes,
                                     unsigned long long *safeTempBytes,
                                     unsigned long long *protectedBytes,
                                     NSUInteger *safeFiles,
                                     NSUInteger *protectedFiles,
                                     BOOL *limited)
{
    if (cancellation.isCancelled) return;
    struct stat rootSt = {0};
    if (!wq_stat(dirPath, &rootSt) || !S_ISDIR(rootSt.st_mode)) return;
    if (!WQCacheSafetyTargetMatchesContainer(dirPath, containerPath, relativeRoot)) {
        *limited = YES;
        return;
    }

    NSArray<NSString *> *children = wq_list(dirPath, NULL);
    if (!children) {
        *limited = YES;
        return;
    }

    for (NSString *name in children) {
        if (cancellation.isCancelled) return;
        NSString *childPath = [dirPath stringByAppendingPathComponent:name];
        NSString *rel = [relativeRoot stringByAppendingPathComponent:name];
        struct stat st = {0};
        if (lstat(childPath.fileSystemRepresentation, &st) != 0) {
            *limited = YES;
            continue;
        }
        BOOL isLink = S_ISLNK(st.st_mode);
        BOOL isDir = S_ISDIR(st.st_mode);
        BOOL isReg = S_ISREG(st.st_mode);

        CLDataSafetyCategory cat = cl_classify_relative_path(rel, isDir, isLink, isReg);
        // For whitelisted apps, only allow strictly confirmed SafeCache
        // (hold back TempFile in case the app stores active temp state).
        BOOL allowed = cl_category_is_deletable(cat) && !(whitelisted && cat == CLDataCategoryTempFile);

        if (isDir && !isLink && allowed) {
            // Inspect subdirectory recursively to verify no protected files lurk inside.
            __block BOOL hasProtectedDescendant = NO;
            __block unsigned long long dirBytes = 0;
            __block NSUInteger dirFiles = 0;
            __block BOOL dirLimited = NO;

            NSURL *url = [NSURL fileURLWithPath:childPath isDirectory:YES];
            NSArray<NSURLResourceKey> *keys = @[NSURLIsRegularFileKey, NSURLIsSymbolicLinkKey, NSURLIsDirectoryKey, NSURLFileSizeKey];
            NSDirectoryEnumerator<NSURL *> *enumerator = [NSFileManager.defaultManager
                enumeratorAtURL:url includingPropertiesForKeys:keys options:0
                   errorHandler:^BOOL(NSURL *__unused errURL, NSError *__unused err) {
                dirLimited = YES;
                return YES;
            }];
            if (!enumerator) {
                *limited = YES;
                continue;
            }
            NSUInteger baseLen = containerPath.stringByStandardizingPath.length;
            for (NSURL *itemURL in enumerator) {
                if (cancellation.isCancelled) return;
                NSNumber *nLink = nil, *nDir = nil, *nReg = nil, *nSize = nil;
                [itemURL getResourceValue:&nLink forKey:NSURLIsSymbolicLinkKey error:nil];
                [itemURL getResourceValue:&nDir forKey:NSURLIsDirectoryKey error:nil];
                [itemURL getResourceValue:&nReg forKey:NSURLIsRegularFileKey error:nil];
                [itemURL getResourceValue:&nSize forKey:NSURLFileSizeKey error:nil];
                NSString *itemPath = itemURL.path.stringByStandardizingPath;
                NSString *itemRel = itemPath.length > baseLen + 1
                    ? [itemPath substringFromIndex:baseLen + 1]
                    : [rel stringByAppendingPathComponent:itemURL.lastPathComponent];
                CLDataSafetyCategory subCat = cl_classify_relative_path(itemRel, nDir.boolValue, nLink.boolValue, nReg.boolValue);
                BOOL subAllowed = cl_category_is_deletable(subCat) && !(whitelisted && subCat == CLDataCategoryTempFile);
                if (!subAllowed) {
                    hasProtectedDescendant = YES;
                }
                if (nReg.boolValue && !nLink.boolValue) {
                    dirBytes += nSize.unsignedLongLongValue;
                    dirFiles++;
                }
            }
            if (dirLimited) *limited = YES;

            if (hasProtectedDescendant) {
                // Mixed folder: drill down one level instead of deleting the whole folder.
                cl_measure_subtree_stats(childPath, containerPath, rel, whitelisted, cancellation,
                                         safeOut, protectedOut, safeCacheBytes, safeTempBytes,
                                         protectedBytes, safeFiles, protectedFiles, limited);
            } else if (dirFiles > 0 || !dirLimited) {
                CLCleanEntry *entry = [CLCleanEntry new];
                entry.path = childPath;
                entry.relativePath = rel;
                entry.category = cat;
                entry.isDirectory = YES;
                entry.bytes = dirBytes;
                entry.fileCount = dirFiles;
                entry.deletable = YES;
                entry.reason = cl_category_title(cat);
                [safeOut addObject:entry];
                if (cat == CLDataCategorySafeCache) *safeCacheBytes += dirBytes;
                else *safeTempBytes += dirBytes;
                *safeFiles += dirFiles;
            }
        } else if (isDir && !isLink && !allowed) {
            unsigned long long bytes = 0;
            WQMeasureResult mr = wq_measure_tree(childPath, cancellation, &bytes);
            if (mr == WQMeasureResultLimited) *limited = YES;
            CLCleanEntry *entry = [CLCleanEntry new];
            entry.path = childPath;
            entry.relativePath = rel;
            entry.category = cat;
            entry.isDirectory = YES;
            entry.bytes = bytes;
            entry.fileCount = 1;
            entry.deletable = NO;
            entry.reason = cl_category_title(cat);
            [protectedOut addObject:entry];
            *protectedBytes += bytes;
            *protectedFiles += 1;
        } else {
            unsigned long long sz = isReg ? (unsigned long long)st.st_size : 0;
            CLCleanEntry *entry = [CLCleanEntry new];
            entry.path = childPath;
            entry.relativePath = rel;
            entry.category = cat;
            entry.isDirectory = NO;
            entry.bytes = sz;
            entry.fileCount = 1;
            entry.deletable = allowed;
            entry.reason = (whitelisted && cat == CLDataCategoryTempFile)
                ? @"信任白名单：临时文件默认保留"
                : cl_category_title(cat);
            if (allowed) {
                [safeOut addObject:entry];
                if (cat == CLDataCategorySafeCache) *safeCacheBytes += sz;
                else *safeTempBytes += sz;
                *safeFiles += 1;
            } else {
                [protectedOut addObject:entry];
                *protectedBytes += sz;
                *protectedFiles += 1;
            }
        }
    }
}

CLCleanScanPreview *cl_scan_safe_preview(NSString *containerPath,
                                         BOOL whitelisted,
                                         WQScanCancellation *cancellation)
{
    if (!containerPath.length || !WQCacheSafetyHasNoSymlinkAncestry(containerPath, NO)) return nil;
    CLCleanScanPreview *preview = [CLCleanScanPreview new];
    NSMutableArray<CLCleanEntry *> *safe = [NSMutableArray new];
    NSMutableArray<CLCleanEntry *> *prot = [NSMutableArray new];
    unsigned long long safeCache = 0, safeTemp = 0, protBytes = 0;
    NSUInteger safeCount = 0, protCount = 0;
    BOOL limited = NO;

    for (NSString *relRoot in @[@"Library/Caches", @"tmp"]) {
        if (cancellation.isCancelled) return nil;
        NSString *target = [containerPath stringByAppendingPathComponent:relRoot];
        cl_measure_subtree_stats(target, containerPath, relRoot, whitelisted, cancellation,
                                 safe, prot, &safeCache, &safeTemp, &protBytes,
                                 &safeCount, &protCount, &limited);
    }

    if (cancellation.isCancelled) return nil;
    [safe sortUsingComparator:^NSComparisonResult(CLCleanEntry *a, CLCleanEntry *b) {
        return a.bytes > b.bytes ? NSOrderedAscending : (a.bytes < b.bytes ? NSOrderedDescending : NSOrderedSame);
    }];
    [prot sortUsingComparator:^NSComparisonResult(CLCleanEntry *a, CLCleanEntry *b) {
        return a.bytes > b.bytes ? NSOrderedAscending : (a.bytes < b.bytes ? NSOrderedDescending : NSOrderedSame);
    }];

    preview.safeEntries = safe;
    preview.protectedEntries = prot;
    preview.safeCacheBytes = safeCache;
    preview.safeTempBytes = safeTemp;
    preview.protectedBytes = protBytes;
    preview.safeFileCount = safeCount;
    preview.protectedFileCount = protCount;
    preview.limited = limited;
    return preview;
}

BOOL cl_clean_safe_entries(NSString *containerPath,
                           NSArray<CLCleanEntry *> *safeEntries,
                           WQScanCancellation *cancellation,
                           unsigned long long *freedBytesOut,
                           NSUInteger *deletedCountOut,
                           NSArray<NSString *> **failedReasonsOut)
{
    if (freedBytesOut) *freedBytesOut = 0;
    if (deletedCountOut) *deletedCountOut = 0;
    if (!containerPath.length || !WQCacheSafetyHasNoSymlinkAncestry(containerPath, NO)) {
        if (failedReasonsOut) *failedReasonsOut = @[@"容器路径安全校验失败"];
        return NO;
    }

    unsigned long long freedTotal = 0;
    NSUInteger deletedTotal = 0;
    NSMutableArray<NSString *> *failures = [NSMutableArray new];

    for (CLCleanEntry *entry in safeEntries) {
        if (cancellation.isCancelled) break;
        if (!entry.deletable || !cl_category_is_deletable(entry.category)) continue;
        if (!WQCacheSafetyTargetMatchesContainer(entry.path, containerPath, entry.relativePath)) {
            [failures addObject:[NSString stringWithFormat:@"%@: 路径越界或存在符号链接", entry.relativePath]];
            continue;
        }
        struct stat st = {0};
        if (lstat(entry.path.fileSystemRepresentation, &st) != 0) {
            if (errno == ENOENT) continue;
            [failures addObject:[NSString stringWithFormat:@"%@: 无法访问 (%s)", entry.relativePath, strerror(errno)]];
            continue;
        }
        if (S_ISLNK(st.st_mode)) {
            [failures addObject:[NSString stringWithFormat:@"%@: 跳过符号链接", entry.relativePath]];
            continue;
        }
        if (S_ISDIR(st.st_mode)) {
            unsigned long long subFreed = 0;
            BOOL ok = wq_purge_contents_cancellable(entry.path, &subFreed, cancellation);
            freedTotal += subFreed;
            if (ok) {
                int parent = WQOpenDirectoryNoLinksFlags(entry.path.stringByDeletingLastPathComponent, O_SEARCH);
                if (parent >= 0) {
                    if (unlinkat(parent, entry.path.lastPathComponent.fileSystemRepresentation, AT_REMOVEDIR) == 0) {
                        deletedTotal += MAX((NSUInteger)1, entry.fileCount);
                    } else if (errno != ENOENT) {
                        [failures addObject:[NSString stringWithFormat:@"%@: 目录未能移除 (%s)", entry.relativePath, strerror(errno)]];
                    }
                    close(parent);
                }
            } else if (!cancellation.isCancelled) {
                [failures addObject:[NSString stringWithFormat:@"%@: 部分缓存文件正在使用中", entry.relativePath]];
            }
        } else if (S_ISREG(st.st_mode)) {
            int parent = WQOpenDirectoryNoLinksFlags(entry.path.stringByDeletingLastPathComponent, O_SEARCH);
            if (parent < 0 && wq_grant(entry.path.stringByDeletingLastPathComponent)) {
                parent = WQOpenDirectoryNoLinksFlags(entry.path.stringByDeletingLastPathComponent, O_SEARCH);
            }
            if (parent < 0) {
                [failures addObject:[NSString stringWithFormat:@"%@: 无法打开父目录", entry.relativePath]];
                continue;
            }
            if (unlinkat(parent, entry.path.lastPathComponent.fileSystemRepresentation, 0) == 0) {
                freedTotal += (unsigned long long)st.st_size;
                deletedTotal += 1;
            } else if (errno != ENOENT) {
                [failures addObject:[NSString stringWithFormat:@"%@: 删除失败 (%s)", entry.relativePath, strerror(errno)]];
            }
            close(parent);
        }
    }

    if (freedBytesOut) *freedBytesOut = freedTotal;
    if (deletedCountOut) *deletedCountOut = deletedTotal;
    if (failedReasonsOut && failures.count) *failedReasonsOut = [failures copy];
    return failures.count == 0 && !cancellation.isCancelled;
}

#pragma mark - App Trust Whitelist

static NSLock *cl_whitelist_lock(void)
{
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    return lock;
}

NSSet<NSString *> *cl_whitelist_bundle_ids(void)
{
    NSLock *lock = cl_whitelist_lock();
    [lock lock];
    NSArray *arr = [NSUserDefaults.standardUserDefaults stringArrayForKey:kCLWhitelistKey];
    NSSet *set = arr ? [NSSet setWithArray:arr] : [NSSet set];
    [lock unlock];
    return set;
}

BOOL cl_whitelist_contains(NSString *bundleID)
{
    if (!bundleID.length) return NO;
    return [cl_whitelist_bundle_ids() containsObject:bundleID];
}

void cl_whitelist_set_trusted(NSString *bundleID, BOOL trusted)
{
    if (!bundleID.length) return;
    NSLock *lock = cl_whitelist_lock();
    [lock lock];
    NSArray *arr = [NSUserDefaults.standardUserDefaults stringArrayForKey:kCLWhitelistKey];
    NSMutableSet<NSString *> *set = arr ? [NSMutableSet setWithArray:arr] : [NSMutableSet set];
    if (trusted) [set addObject:bundleID];
    else [set removeObject:bundleID];
    NSArray *sorted = [set.allObjects sortedArrayUsingSelector:@selector(compare:)];
    [NSUserDefaults.standardUserDefaults setObject:sorted forKey:kCLWhitelistKey];
    [lock unlock];
}

NSArray<NSString *> *cl_whitelist_sorted_bundle_ids(void)
{
    return [cl_whitelist_bundle_ids().allObjects sortedArrayUsingSelector:@selector(compare:)];
}
