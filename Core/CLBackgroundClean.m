
//
//  CLBackgroundClean.m
//  Cleaner v2.4 — the default clean, runnable without any UI.
//
//  Same work as the Cleaner page's clean button, minus the UI: a
//  targets-only scan (v2.8 — no tree measurement; the purge needs
//  targets, not sizes), then validate + purge each app's Library/Caches
//  + tmp, then the enabled custom rules. Crash logs are NOT included
//  (the intent's contract is apps' caches + tmp + custom rules).
//
//  Safety is the same as the UI clean: every item is re-validated
//  (CLCacheValidateItem) immediately before its targets are purged, and a
//  failed validation skips that app instead of deleting anything. A
//  cancelled or timed-out run leaves the remaining files in place; the
//  next run matches them again, so re-runs are idempotent (a second run
//  right after a full one frees 0 bytes with no errors). The purge itself
//  is per-file unlinkat, so there is no half-deleted file state.
//

#import "CLBackgroundClean.h"
#import "CLCache.h"
#import "CLCustomClean.h"
#import "CLGrant.h"
#import "CLScan.h"
#import "CLWhitelist.h"

// --- Intent-run diagnostics (v2.6). ---
// The last intent run, in the App Group (shared with the guide page).
// Falls back to our own Caches when the group is unavailable (the app
// cannot clean without the group anyway, so this is only a safety net).
static NSString *cl_intent_last_run_path(void)
{
    NSString *dir = nil;
    NSString *group = cl_app_group();
    if (group.length) {
        NSURL *root = [NSFileManager.defaultManager containerURLForSecurityApplicationGroupIdentifier:group];
        dir = root.path;
    }
    if (!dir.length) {
        dir = NSSearchPathForDirectoriesInDomains(NSCachesDirectory, NSUserDomainMask, YES).firstObject;
    }
    return dir.length ? [dir stringByAppendingPathComponent:@"cl-intent-last-run.plist"] : nil;
}

void cl_intent_record_run(NSDictionary *info)
{
    NSString *path = cl_intent_last_run_path();
    if (!path) return;
    NSMutableDictionary *record = [NSMutableDictionary new];
    for (NSString *key in @[@"freed", @"customFreed", @"appsCleaned", @"appsRemaining",
                            @"appsTotal", @"failed", @"partial", @"timedOut",
                            @"duration", @"headless"]) {
        id value = info[key];
        if (value) record[key] = value;
    }
    if (info[@"error"]) record[@"error"] = info[@"error"];
    record[@"date"] = info[@"date"] ?: [NSDate date];
    NSDictionary *previous = [NSDictionary dictionaryWithContentsOfFile:path];
    record[@"runCount"] = @([previous[@"runCount"] unsignedIntegerValue] + 1);
    [record writeToFile:path atomically:YES];
}

NSDictionary *cl_intent_last_run(void)
{
    NSString *path = cl_intent_last_run_path();
    NSDictionary *d = path ? [NSDictionary dictionaryWithContentsOfFile:path] : nil;
    return [d isKindOfClass:NSDictionary.class] ? d : nil;
}

NSDictionary *CLBackgroundCleanRun(NSTimeInterval budgetSeconds)
{
    CFAbsoluteTime started = CFAbsoluteTimeGetCurrent();
    NSTimeInterval (^elapsed)(void) = ^{ return CFAbsoluteTimeGetCurrent() - started; };

    // --- Targets-only scan (v2.8): no tree measurement. The purge needs
    // targets, not sizes, and counts the freed bytes itself — the old
    // full scan walked every changed cache tree first (measure) and the
    // purge then walked it again to delete, so the shortcut deleted
    // nothing until all measuring was done. Container enumeration (shared
    // 10-minute cache / LaunchServices database) plus one grant + safety
    // walk + stat per container is all the scan does now; crash logs are
    // not part of this contract and are not measured either.
    CLCacheScanner *scanner = [CLCacheScanner new];
    dispatch_semaphore_t scanSem = dispatch_semaphore_create(0);
    __block NSArray<CLCacheItem *> *items = nil;
    __block BOOL scanLimited = NO;
    __block BOOL scanCancelled = NO;
    __block NSUInteger totalApps = 0;
    [scanner startTargetsOnlyWithProgress:nil completion:^(NSArray<CLCacheItem *> *scanItems, BOOL limited,
                                                NSString *__unused note, BOOL cancelled, NSUInteger apps) {
        items = scanItems;
        scanLimited = limited;
        scanCancelled = cancelled;
        totalApps = apps;
        dispatch_semaphore_signal(scanSem);
    }];
    // The scanner calls its completion on a background queue, so waiting
    // here (off the main thread — the Swift side guarantees that) cannot
    // deadlock. A targets-only scan is normally quick (enumeration plus
    // one grant per container, no tree walks); the old full scan was a
    // few seconds with a warm measurement cache and much longer cold.
    dispatch_semaphore_wait(scanSem, DISPATCH_TIME_FOREVER);
    if (scanCancelled || !items) {
        return @{ @"freed": @0, @"customFreed": @0, @"failed": @0, @"customFailed": @0,
                  @"appsCleaned": @0, @"appsSkipped": @0, @"appsRemaining": @(totalApps),
                  @"appsTotal": @(totalApps), @"partial": @YES, @"timedOut": @NO,
                  @"customSkipped": @YES, @"scanLimited": @(scanLimited),
                  @"duration": @(elapsed()), @"error": @"扫描被取消或失败，未清理任何应用。" };
    }

    // --- Purge every app's Caches + tmp (and Crash Logs) in parallel, within the budget.
    CLScanCancellation *cancellation = [CLScanCancellation new];
    __block BOOL timedOut = NO;
    NSTimeInterval remainingBudget = MAX(1.0, budgetSeconds - elapsed());
    dispatch_source_t budgetTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0,
                                                           dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0));
    dispatch_source_set_timer(budgetTimer,
                              dispatch_time(DISPATCH_TIME_NOW, (int64_t)(remainingBudget * NSEC_PER_SEC)),
                              DISPATCH_TIME_FOREVER,
                              (uint64_t)(0.1 * NSEC_PER_SEC));
    dispatch_source_set_event_handler(budgetTimer, ^{
        timedOut = YES;
        [cancellation cancel];
    });
    dispatch_resume(budgetTimer);

    __block unsigned long long freed = 0;
    __block NSUInteger appsCleaned = 0;
    __block NSUInteger appsSkipped = 0;
    __block NSUInteger failed = 0;
    __block NSUInteger appsRemaining = 0;
    __block NSUInteger protectedSkipped = 0;
    __block NSUInteger nextIndex = 0;
    NSLock *stateLock = [NSLock new];
    CLWhitelist *whitelist = [CLWhitelist shared];
    NSUInteger itemCount = items.count;

    dispatch_apply(4, dispatch_get_global_queue(QOS_CLASS_USER_INITIATED, 0), ^(size_t __unused worker) {
        while (YES) {
            [stateLock lock];
            if (nextIndex >= itemCount) {
                [stateLock unlock];
                return;
            }
            CLCacheItem *item = items[nextIndex++];
            [stateLock unlock];

            if (!item.crashLogs && !item.containerPath.length) continue;

            BOOL whitelisted = !item.crashLogs && [whitelist isWhitelisted:item.bundleID];
            if (whitelisted) {
                [stateLock lock];
                appsSkipped++;
                [stateLock unlock];
                cl_log(@"background clean: skipping whitelisted app %@", item.name);
                continue;
            }
            if (cancellation.isCancelled || elapsed() >= budgetSeconds) {
                timedOut = YES;
                [cancellation cancel];
                [stateLock lock];
                appsRemaining++;
                [stateLock unlock];
                continue;
            }
            NSString *reason = nil;
            if (item.limited || (!item.crashLogs && !CLCacheValidateItem(item, &reason))) {
                [stateLock lock];
                appsSkipped++;
                [stateLock unlock];
                cl_log(@"background clean: skipping %@ (%@)", item.name, reason ?: @"受限");
                continue;
            }

            BOOL itemOk = YES;
            unsigned long long itemFreed = 0;
            NSUInteger itemProtected = 0;
            for (CLCacheTargetRecord *record in item.targetRecords) {
                if (cancellation.isCancelled || elapsed() >= budgetSeconds) {
                    timedOut = YES;
                    [cancellation cancel];
                    break;
                }
                BOOL purged = item.containerPath.length
                    ? cl_purge_safe_target(record.path, item.containerPath, whitelisted, &itemFreed, &itemProtected, cancellation)
                    : cl_purge_contents_cancellable(record.path, &itemFreed, cancellation);
                if (!purged) {
                    if (cancellation.isCancelled) break;
                    itemOk = NO;
                }
            }
            if (cancellation.isCancelled && timedOut) {
                [stateLock lock];
                freed += itemFreed;
                protectedSkipped += itemProtected;
                appsRemaining++;
                [stateLock unlock];
                continue;
            }
            [stateLock lock];
            freed += itemFreed;
            protectedSkipped += itemProtected;
            if (!item.crashLogs) {
                if (itemOk) appsCleaned++;
                else failed++;
            } else if (!itemOk) {
                failed++;
            }
            [stateLock unlock];
            cl_log(@"background clean: %@ freed %llu bytes", item.name, itemFreed);
        }
    });
    dispatch_source_cancel(budgetTimer);

    // --- Enabled custom rules, only if time remains.
    unsigned long long customFreed = 0;
    NSUInteger customFailed = 0;
    BOOL customSkipped = NO;
    if (elapsed() < budgetSeconds) {
        dispatch_semaphore_t customSem = dispatch_semaphore_create(0);
        __block NSDictionary *customResult = nil;
        cl_custom_clean_run(items, nil, ^(NSDictionary *result) {
            customResult = result;
            dispatch_semaphore_signal(customSem);
        });
        dispatch_semaphore_wait(customSem, DISPATCH_TIME_FOREVER);
        customFreed = [customResult[@"freed"] unsignedLongLongValue];
        customFailed = [customResult[@"failed"] unsignedIntegerValue];
    } else {
        customSkipped = YES;
        timedOut = YES;
    }

    BOOL partial = timedOut || scanLimited || failed > 0 || customFailed > 0;
    return @{ @"freed": @(freed), @"customFreed": @(customFreed),
              @"failed": @(failed), @"customFailed": @(customFailed),
              @"appsCleaned": @(appsCleaned), @"appsSkipped": @(appsSkipped),
              @"appsRemaining": @(appsRemaining), @"appsTotal": @(totalApps),
              @"protectedSkipped": @(protectedSkipped),
              @"partial": @(partial), @"timedOut": @(timedOut),
              @"customSkipped": @(customSkipped), @"scanLimited": @(scanLimited),
              @"duration": @(elapsed()) };
}
