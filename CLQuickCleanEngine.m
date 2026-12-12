//
//  CLQuickCleanEngine.m
//  Cleaner
//
//  Headless Safe-mode scan and clean engine for App Shortcuts (without opening UI),
//  Home Screen quick actions, and URL schemes.
//  GPL-3.0-or-later.
//

#import "CLQuickCleanEngine.h"
#import "CLAccessProvider.h"
#import "CLCleanRules.h"
#import "WQAccess.h"
#import "WQCore.h"
#import "WQLaunchServices.h"
#import <sys/stat.h>

@implementation CLQuickCleanSummary
@end

static NSString *cl_engine_size_text(unsigned long long bytes)
{
    return [NSByteCountFormatter stringFromByteCount:(long long)bytes countStyle:NSByteCountFormatterCountStyleFile];
}

static NSArray<NSString *> *cl_engine_containers(void)
{
    static NSString *const kAppContainersRoot = @"/private/var/mobile/Containers/Data/Application";
    NSArray<NSString *> *containers = wq_enumerate(kAppContainersRoot, 0, nil, nil);
    if (!containers.count) {
        // Fallback to own sandbox container when cross-container access is unavailable.
        NSString *home = [NSHomeDirectory() stringByResolvingSymlinksInPath];
        return home.length ? @[home] : @[];
    }
    return containers;
}

CLQuickCleanSummary *cl_headless_safe_scan(void)
{
    CLQuickCleanSummary *summary = [CLQuickCleanSummary new];
    NSString *selfHome = [NSHomeDirectory() stringByResolvingSymlinksInPath];
    NSArray<NSString *> *containers = cl_engine_containers();

    for (NSString *c in containers) {
        NSString *resolved = [c stringByResolvingSymlinksInPath];
        BOOL isSelf = selfHome.length && [resolved isEqualToString:selfHome];
        if (!isSelf && !wq_grant(c)) continue;

        NSString *bid = isSelf ? NSBundle.mainBundle.bundleIdentifier : wq_container_label(c);
        BOOL whitelisted = cl_whitelist_contains(bid);
        CLCleanScanPreview *preview = cl_scan_safe_preview(c, whitelisted, nil);
        if (!preview) continue;

        summary.scannedApps++;
        summary.protectedFileCount += preview.protectedFileCount;
        if (!whitelisted) {
            summary.safeFileCount += preview.safeFileCount;
            summary.reclaimableBytes += (preview.safeCacheBytes + preview.safeTempBytes);
        }
    }

    summary.humanMessage = summary.reclaimableBytes > 0
        ? [NSString stringWithFormat:@"已扫描 %lu 个应用，发现可安全清理空间 %@（%lu 个文件，已保护 %lu 个重要项）。",
           (unsigned long)summary.scannedApps, cl_engine_size_text(summary.reclaimableBytes),
           (unsigned long)summary.safeFileCount, (unsigned long)summary.protectedFileCount]
        : [NSString stringWithFormat:@"已扫描 %lu 个应用，当前没有需要清理的安全缓存（已保护 %lu 个重要项）。",
           (unsigned long)summary.scannedApps, (unsigned long)summary.protectedFileCount];
    return summary;
}

CLQuickCleanSummary *cl_headless_safe_clean(void)
{
    CLQuickCleanSummary *summary = [CLQuickCleanSummary new];
    NSString *selfHome = [NSHomeDirectory() stringByResolvingSymlinksInPath];
    NSArray<NSString *> *containers = cl_engine_containers();

    for (NSString *c in containers) {
        NSString *resolved = [c stringByResolvingSymlinksInPath];
        BOOL isSelf = selfHome.length && [resolved isEqualToString:selfHome];
        if (!isSelf && !wq_grant(c)) continue;

        NSString *bid = isSelf ? NSBundle.mainBundle.bundleIdentifier : wq_container_label(c);
        BOOL whitelisted = cl_whitelist_contains(bid);
        CLCleanScanPreview *preview = cl_scan_safe_preview(c, whitelisted, nil);
        if (!preview) continue;

        summary.scannedApps++;
        summary.protectedFileCount += preview.protectedFileCount;

        if (whitelisted || !preview.safeEntries.count) continue;
        unsigned long long itemBytes = preview.safeCacheBytes + preview.safeTempBytes;
        if (itemBytes == 0) continue;

        summary.safeFileCount += preview.safeFileCount;
        summary.reclaimableBytes += itemBytes;

        unsigned long long freed = 0;
        NSUInteger deleted = 0;
        NSArray<NSString *> *failures = nil;
        BOOL ok = cl_clean_safe_entries(c, preview.safeEntries, nil, &freed, &deleted, &failures);
        if (deleted > 0 || freed > 0) summary.cleanedApps++;
        summary.freedBytes += freed;
        summary.deletedFileCount += deleted;
        summary.failedCount += failures.count;

        NSString *appName = bid.length ? (wq_display_name(bid) ?: bid) : c.lastPathComponent;
        cl_history_record(@"快捷指令清理", appName, ok, freed,
                          failures.count ? [failures componentsJoinedByString:@"；"] : @"后台 Safe 模式清理");
    }

    wq_log(@"shortcut clean: scanned=%lu cleaned=%lu freed=%llu deleted=%lu failed=%lu",
           (unsigned long)summary.scannedApps, (unsigned long)summary.cleanedApps,
           summary.freedBytes, (unsigned long)summary.deletedFileCount, (unsigned long)summary.failedCount);

    if (summary.freedBytes > 0) {
        summary.humanMessage = [NSString stringWithFormat:@"已完成 Safe 模式后台清理：清理 %lu 个应用共释放 %@（%lu 个文件），已保护白名单与 %lu 个重要项。",
                                (unsigned long)summary.cleanedApps,
                                cl_engine_size_text(summary.freedBytes),
                                (unsigned long)summary.deletedFileCount,
                                (unsigned long)summary.protectedFileCount];
    } else {
        summary.humanMessage = [NSString stringWithFormat:@"已完成扫描（%lu 个应用），当前无需清理，已保护白名单与 %lu 个重要项。",
                                (unsigned long)summary.scannedApps,
                                (unsigned long)summary.protectedFileCount];
    }
    return summary;
}
