//
//  CLWhitelist.h
//  Cleaner 1.0 — App trust whitelist & 7-category data safety classifier.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

extern NSString *const CLWhitelistDidChangeNotification;

typedef NS_ENUM(NSInteger, CLDataSafetyClass) {
    CLDataSafetyNormalCache = 0,     // 普通缓存：确认安全后允许清理
    CLDataSafetyTempFile,            // 临时文件：符合安全条件后允许清理
    CLDataSafetyChatHistory,         // 聊天记录：禁止清理
    CLDataSafetyDatabase,            // 数据库：禁止清理
    CLDataSafetyAccountConfig,       // 账号配置：禁止清理
    CLDataSafetyUserPersonalFile,    // 用户个人文件：禁止清理
    CLDataSafetyUnknown,             // 未知用途的数据：默认保护
};

// Classifies a container-relative path using path hierarchy, parent folder,
// and file signature/extension rules. Never relies on app name alone.
CLDataSafetyClass cl_classify_data_safety(NSString *relativePath, BOOL isDirectory, BOOL appWhitelisted);
BOOL cl_data_safety_allows_clean(CLDataSafetyClass safetyClass, BOOL appWhitelisted);
NSString *cl_data_safety_label(CLDataSafetyClass safetyClass);

#ifdef CL_ACCESS_TESTING
extern NSString *_Nullable cl_test_whitelist_path;
#endif

@interface CLWhitelist : NSObject
+ (instancetype)shared;
- (NSSet<NSString *> *)whitelistedBundleIDs;
- (BOOL)isWhitelisted:(nullable NSString *)bundleID;
- (void)setWhitelisted:(BOOL)whitelisted forBundleID:(NSString *)bundleID;
- (void)toggleWhitelistForBundleID:(NSString *)bundleID;
- (NSUInteger)whitelistedCount;
@end

NS_ASSUME_NONNULL_END
