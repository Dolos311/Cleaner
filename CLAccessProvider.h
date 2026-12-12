//
//  CLAccessProvider.h
//  Cleaner
//
//  Unified permission, sandbox-access capability detection, and operation history.
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef NS_ENUM(NSInteger, CLAccessBackendKind) {
    CLAccessBackendSandbox = 0,
    CLAccessBackendWorseQuery = 1,
    CLAccessBackendHotd0g = 2,
};

@interface CLAccessCapabilityReport : NSObject
@property (nonatomic) CLAccessBackendKind activeBackend;
@property (nonatomic, copy) NSString *activeBackendName;
@property (nonatomic, copy, nullable) NSString *appGroup;
@property (nonatomic) BOOL worseQueryAvailable;
@property (nonatomic) BOOL worseQueryProbedContainerAccess;
@property (nonatomic) BOOL hotd0gOSInRange;
@property (nonatomic) BOOL hotd0gRuntimeSymbolsPresent;
@property (nonatomic) BOOL hotd0gPayloadIntegrated;
@property (nonatomic) BOOL systemAreasReachable;
@property (nonatomic, copy) NSString *summaryText;
@property (nonatomic, copy) NSString *detailText;
@end

// Evaluates current sandbox access capabilities off the main thread (caches result
// until cl_access_invalidate_cache() is called).
CLAccessCapabilityReport *cl_access_probe(BOOL forceRefresh);
void cl_access_invalidate_cache(void);
NSString *cl_access_backend_title(CLAccessBackendKind kind);

// Thread-safe operation history for File Manager and Quick Clean.
@interface CLOperationRecord : NSObject
@property (nonatomic, strong) NSDate *timestamp;
@property (nonatomic, copy) NSString *category;   // e.g. "清理", "复制", "移动", "删除", "解压"
@property (nonatomic, copy) NSString *target;
@property (nonatomic) BOOL success;
@property (nonatomic) unsigned long long bytes;
@property (nonatomic, copy, nullable) NSString *detail;
@end

void cl_history_record(NSString *category, NSString *target, BOOL success,
                       unsigned long long bytes, NSString *_Nullable detail);
NSArray<CLOperationRecord *> *cl_history_records(void);
void cl_history_clear(void);

NS_ASSUME_NONNULL_END
