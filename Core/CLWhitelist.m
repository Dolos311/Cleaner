//
//  CLWhitelist.m
//  Cleaner 1.0 — App trust whitelist & 7-category data safety classifier.
//

#import "CLWhitelist.h"
#import "CLGrant.h"

NSString *const CLWhitelistDidChangeNotification = @"CLWhitelistDidChangeNotification";

#ifdef CL_ACCESS_TESTING
NSString *_Nullable cl_test_whitelist_path = nil;
#endif

static BOOL CLPathContainsAnyToken(NSString *lowerPath, NSArray<NSString *> *tokens)
{
    for (NSString *t in tokens) {
        if ([lowerPath containsString:t]) return YES;
    }
    return NO;
}

static BOOL CLHasAnyExtension(NSString *lowerName, NSArray<NSString *> *exts)
{
    for (NSString *ext in exts) {
        if (lowerName.length > ext.length && [lowerName hasSuffix:ext]) return YES;
    }
    return NO;
}

CLDataSafetyClass cl_classify_data_safety(NSString *relativePath, BOOL isDirectory, BOOL appWhitelisted)
{
    (void)appWhitelisted; // Safety classification is strict regardless of whitelist status.
    if (!relativePath.length) return CLDataSafetyUnknown;

    NSString *norm = [relativePath stringByReplacingOccurrencesOfString:@"\\" withString:@"/"];
    while ([norm hasPrefix:@"/"]) norm = [norm substringFromIndex:1];
    while ([norm hasSuffix:@"/"] && norm.length > 1) norm = [norm substringToIndex:norm.length - 1];
    if (!norm.length) return CLDataSafetyUnknown;

    NSString *lower = norm.lowercaseString;
    NSString *name = norm.lastPathComponent.lowercaseString;

    // 1. Chat history (highest protection priority, even inside Caches/tmp).
    NSArray<NSString *> *chatTokens = @[
        @"mm.sqlite", @"wcdb", @"micromsg", @"chat", @"chats",
        @"message", @"messages", @"audiomessage", @"videomessage",
        @"conversation", @"conversations", @"im_data", @"imstore",
        @"msgstore", @"msg_db", @"talk", @"chatlog", @"sticker"
    ];
    if (CLPathContainsAnyToken(lower, chatTokens)) {
        return CLDataSafetyChatHistory;
    }

    // 2. Databases (protect live/structured data files everywhere).
    NSArray<NSString *> *dbExts = @[
        @".sqlite", @".sqlite3", @".sqlite-wal", @".sqlite-shm", @".sqlite-journal",
        @".db", @".db-wal", @".db-shm", @".db-journal",
        @".realm", @".realm.lock", @".realm.note", @".ldb", @".mmkv"
    ];
    if (!isDirectory && CLHasAnyExtension(name, dbExts)) {
        return CLDataSafetyDatabase;
    }
    if (CLPathContainsAnyToken(lower, @[@"/database/", @"/databases/", @"coredata", @"leveldb", @"mmkv", @"fmdb"]) ||
        [name isEqualToString:@"database"] || [name isEqualToString:@"databases"]) {
        return CLDataSafetyDatabase;
    }

    // 3. Account & auth config.
    if ([lower hasPrefix:@"library/preferences"] ||
        [lower hasPrefix:@"library/cookies"] ||
        [lower hasPrefix:@"library/keychains"] ||
        CLPathContainsAnyToken(lower, @[@"keychain", @"credential", @"auth", @"token", @"session", @"login", @"account", @"profile", @"cookie"])) {
        return CLDataSafetyAccountConfig;
    }
    if (!isDirectory && CLHasAnyExtension(name, @[@".binarycookies", @".cookies", @".keychain", @".pem", @".p12", @".mobileprovision"])) {
        return CLDataSafetyAccountConfig;
    }
    if (!isDirectory && [name hasSuffix:@".plist"] && ![lower hasPrefix:@"library/caches/com.apple.nsurlsessiond"] && ![lower hasPrefix:@"tmp/"]) {
        return CLDataSafetyAccountConfig;
    }

    // 4. User personal files (Documents, Application Support, user exports/media outside Caches/tmp).
    if ([lower hasPrefix:@"documents"] ||
        [lower hasPrefix:@"library/application support"] ||
        [lower hasPrefix:@"downloads"] ||
        [lower hasPrefix:@"userdata"]) {
        return CLDataSafetyUserPersonalFile;
    }

    // 5. Temp files (strictly inside tmp/ or Library/Caches/tmp/ and not matched above).
    if ([lower isEqualToString:@"tmp"] || [lower hasPrefix:@"tmp/"] || [lower hasPrefix:@"library/caches/tmp"]) {
        return CLDataSafetyTempFile;
    }

    // 6. Normal caches (strictly inside Library/Caches and not matched above).
    if ([lower isEqualToString:@"library/caches"] || [lower hasPrefix:@"library/caches/"]) {
        // Protect explicit user-saved assets even if an app dropped them under Caches.
        if (!isDirectory && CLHasAnyExtension(name, @[@".doc", @".docx", @".xls", @".xlsx", @".ppt", @".pptx", @".pdf", @".pages", @".numbers", @".key"])) {
            return CLDataSafetyUserPersonalFile;
        }
        return CLDataSafetyNormalCache;
    }

    // 7. Anything else is unknown and protected by default.
    return CLDataSafetyUnknown;
}

BOOL cl_data_safety_allows_clean(CLDataSafetyClass safetyClass, BOOL appWhitelisted)
{
    (void)appWhitelisted;
    return safetyClass == CLDataSafetyNormalCache || safetyClass == CLDataSafetyTempFile;
}

NSString *cl_data_safety_label(CLDataSafetyClass safetyClass)
{
    switch (safetyClass) {
        case CLDataSafetyNormalCache: return @"普通缓存";
        case CLDataSafetyTempFile: return @"临时文件";
        case CLDataSafetyChatHistory: return @"聊天记录";
        case CLDataSafetyDatabase: return @"数据库";
        case CLDataSafetyAccountConfig: return @"账号配置";
        case CLDataSafetyUserPersonalFile: return @"用户个人文件";
        case CLDataSafetyUnknown: return @"未知用途数据";
    }
}

@implementation CLWhitelist {
    NSMutableSet<NSString *> *_bundleIDs;
    NSObject *_lock;
}

+ (instancetype)shared
{
    static CLWhitelist *instance;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ instance = [CLWhitelist new]; });
    return instance;
}

- (instancetype)init
{
    self = [super init];
    if (self) {
        _lock = [NSObject new];
        _bundleIDs = [NSMutableSet new];
        [self loadFromDisk];
    }
    return self;
}

- (NSString *)storagePath
{
#ifdef CL_ACCESS_TESTING
    if (cl_test_whitelist_path.length) return cl_test_whitelist_path;
#endif
    NSString *dir = nil;
    NSString *group = cl_app_group();
    if (group.length) {
        NSURL *url = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
        dir = url.path;
    }
    if (!dir.length) {
        dir = NSSearchPathForDirectoriesInDomains(NSApplicationSupportDirectory, NSUserDomainMask, YES).firstObject
           ?: NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    }
    if (!dir.length) return nil;
    [NSFileManager.defaultManager createDirectoryAtPath:dir withIntermediateDirectories:YES attributes:nil error:nil];
    return [dir stringByAppendingPathComponent:@"cl-whitelist.plist"];
}

- (void)loadFromDisk
{
    NSString *path = [self storagePath];
    if (!path.length) return;
    NSArray *arr = [NSArray arrayWithContentsOfFile:path];
    if ([arr isKindOfClass:NSArray.class]) {
        @synchronized (_lock) {
            [_bundleIDs removeAllObjects];
            for (id entry in arr) {
                if ([entry isKindOfClass:NSString.class] && [entry length] > 0) {
                    [_bundleIDs addObject:entry];
                }
            }
        }
    }
}

- (void)saveToDiskLocked
{
    NSString *path = [self storagePath];
    if (!path.length) return;
    NSArray<NSString *> *sorted = [_bundleIDs.allObjects sortedArrayUsingSelector:@selector(compare:)];
    [sorted writeToFile:path atomically:YES];
}

- (NSSet<NSString *> *)whitelistedBundleIDs
{
    @synchronized (_lock) {
        return [_bundleIDs copy];
    }
}

- (BOOL)isWhitelisted:(NSString *)bundleID
{
    if (!bundleID.length) return NO;
    @synchronized (_lock) {
        return [_bundleIDs containsObject:bundleID];
    }
}

- (void)setWhitelisted:(BOOL)whitelisted forBundleID:(NSString *)bundleID
{
    if (!bundleID.length) return;
    BOOL changed = NO;
    @synchronized (_lock) {
        BOOL exists = [_bundleIDs containsObject:bundleID];
        if (whitelisted && !exists) {
            [_bundleIDs addObject:bundleID];
            changed = YES;
        } else if (!whitelisted && exists) {
            [_bundleIDs removeObject:bundleID];
            changed = YES;
        }
        if (changed) [self saveToDiskLocked];
    }
    if (changed) {
        dispatch_async(dispatch_get_main_queue(), ^{
            [[NSNotificationCenter defaultCenter] postNotificationName:CLWhitelistDidChangeNotification object:self];
        });
    }
}

- (void)toggleWhitelistForBundleID:(NSString *)bundleID
{
    if (!bundleID.length) return;
    [self setWhitelisted:![self isWhitelisted:bundleID] forBundleID:bundleID];
}

- (NSUInteger)whitelistedCount
{
    @synchronized (_lock) {
        return _bundleIDs.count;
    }
}

@end
