//
//  CLAccessProvider.m
//  Cleaner
//
//  Unified permission, sandbox-access capability detection, and operation history.
//  GPL-3.0-or-later.
//

#import "CLAccessProvider.h"
#import "WQAccess.h"
#import "CLHotd0gAdapter.h"

@implementation CLAccessCapabilityReport
@end

@implementation CLOperationRecord
@end

static NSLock *cl_access_lock(void)
{
    static NSLock *lock;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ lock = [NSLock new]; });
    return lock;
}

static CLAccessCapabilityReport *gCachedReport;

void cl_access_invalidate_cache(void)
{
    NSLock *lock = cl_access_lock();
    [lock lock];
    gCachedReport = nil;
    [lock unlock];
}

NSString *cl_access_backend_title(CLAccessBackendKind kind)
{
    switch (kind) {
        case CLAccessBackendWorseQuery: return @"worse_query (App Group)";
        case CLAccessBackendHotd0g: return @"hotd0g (siriactionsd)";
        case CLAccessBackendSandbox: return @"标准沙盒模式";
    }
    return @"未知";
}



CLAccessCapabilityReport *cl_access_probe(BOOL forceRefresh)
{
    NSLock *lock = cl_access_lock();
    [lock lock];
    if (gCachedReport && !forceRefresh) {
        CLAccessCapabilityReport *cached = gCachedReport;
        [lock unlock];
        return cached;
    }
    [lock unlock];

    CLAccessCapabilityReport *report = [CLAccessCapabilityReport new];
    NSString *group = wq_app_group();
    report.appGroup = group;
    report.systemAreasReachable = wq_system_areas_reachable();
    report.worseQueryAvailable = group.length > 0;

    // Probe whether worse_query can actually obtain a token on a standard
    // container parent or own group container.
    BOOL probed = NO;
    if (report.worseQueryAvailable) {
        probed = wq_grant(@"/private/var/mobile/Containers/Data/Application") ||
                 wq_grant(NSHomeDirectory());
    }
    report.worseQueryProbedContainerAccess = probed;

    CLHotd0gProbeStatus hd = cl_hotd0g_probe(forceRefresh);
    report.hotd0gOSInRange = hd.osInRange;
    report.hotd0gRuntimeSymbolsPresent = hd.frameworksLoaded;
    report.hotd0gPayloadIntegrated = YES;

    BOOL hdReady = hd.xpcConnected && hd.carrierReady;
    if (report.worseQueryProbedContainerAccess) {
        report.activeBackend = CLAccessBackendWorseQuery;
        report.activeBackendName = cl_access_backend_title(CLAccessBackendWorseQuery);
        report.summaryText = hdReady
            ? @"worse_query + hotd0g 联合就绪（含 Media/Library）"
            : (report.systemAreasReachable ? @"worse_query 已就绪（含系统区域）" : @"worse_query 已就绪（应用/扩展/分组容器）");
    } else if (hdReady || hd.xpcConnected) {
        report.activeBackend = CLAccessBackendHotd0g;
        report.activeBackendName = cl_access_backend_title(CLAccessBackendHotd0g);
        report.summaryText = hd.carrierReady
            ? @"hotd0g (siriactionsd) 已就绪（无需 App Group）"
            : @"hotd0g XPC 已连接（PhotosFileProvider 载体未就绪，已部分降级）";
    } else if (report.worseQueryAvailable) {
        report.activeBackend = CLAccessBackendWorseQuery;
        report.activeBackendName = cl_access_backend_title(CLAccessBackendWorseQuery);
        report.summaryText = @"worse_query 已授权 App Group（当前容器访问受限）";
    } else {
        report.activeBackend = CLAccessBackendSandbox;
        report.activeBackendName = cl_access_backend_title(CLAccessBackendSandbox);
        report.summaryText = @"未检测到 App Group 且 hotd0g 不可用，已降级为标准沙盒模式";
    }

    NSMutableArray<NSString *> *lines = [NSMutableArray new];
    [lines addObject:[NSString stringWithFormat:@"当前模式：%@", report.activeBackendName]];
    [lines addObject:[NSString stringWithFormat:@"App Group：%@", group ?: @"无（签名未保留 App Group 权限）"]];
    [lines addObject:[NSString stringWithFormat:@"worse_query 探针：%@",
                      report.worseQueryAvailable
                      ? (report.worseQueryProbedContainerAccess ? @"可用" : @"已授权 App Group（容器访问受系统版本或目标限制）")
                      : @"不可用"]];
    [lines addObject:[NSString stringWithFormat:@"hotd0g (iOS 15.0–27.3 RC)：版本%@ · 框架%@ · XPC%@ · 载体%@",
                      hd.osInRange ? @"匹配" : @"不匹配",
                      hd.frameworksLoaded ? @"已加载" : @"未加载",
                      hd.xpcConnected ? @"已连接" : @"不可达",
                      hd.carrierReady ? @"就绪" : @"不可用"]];
    [lines addObject:[NSString stringWithFormat:@"系统区域（System/SystemGroup）：%@",
                      report.systemAreasReachable ? @"当前 iOS 版本可尝试访问" : @"当前 iOS 版本受限（仅 iOS 27+ 可尝试）"]];
    report.detailText = [lines componentsJoinedByString:@"\n"];

    [lock lock];
    gCachedReport = report;
    [lock unlock];
    return report;
}

#pragma mark - Operation History

static NSMutableArray<CLOperationRecord *> *gHistory;
static NSLock *gHistoryLock;
static const NSUInteger kMaxHistoryRecords = 200;

static void cl_history_init(void)
{
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        gHistory = [NSMutableArray new];
        gHistoryLock = [NSLock new];
    });
}

void cl_history_record(NSString *category, NSString *target, BOOL success,
                       unsigned long long bytes, NSString *_Nullable detail)
{
    cl_history_init();
    CLOperationRecord *rec = [CLOperationRecord new];
    rec.timestamp = [NSDate date];
    rec.category = category ?: @"操作";
    rec.target = target ?: @"";
    rec.success = success;
    rec.bytes = bytes;
    rec.detail = detail;
    [gHistoryLock lock];
    [gHistory insertObject:rec atIndex:0];
    if (gHistory.count > kMaxHistoryRecords) {
        [gHistory removeObjectsInRange:NSMakeRange(kMaxHistoryRecords, gHistory.count - kMaxHistoryRecords)];
    }
    [gHistoryLock unlock];
}

NSArray<CLOperationRecord *> *cl_history_records(void)
{
    cl_history_init();
    [gHistoryLock lock];
    NSArray<CLOperationRecord *> *copy = [gHistory copy];
    [gHistoryLock unlock];
    return copy;
}

void cl_history_clear(void)
{
    cl_history_init();
    [gHistoryLock lock];
    [gHistory removeAllObjects];
    [gHistoryLock unlock];
}
