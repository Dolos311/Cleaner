//
//  CLQuickCleanEngine.h
//  Cleaner
//
//  Headless Safe-mode scan and clean engine for App Shortcuts (without opening UI),
//  Home Screen quick actions, and URL schemes.
//  GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

@interface CLQuickCleanSummary : NSObject
@property (nonatomic) NSUInteger scannedApps;
@property (nonatomic) NSUInteger cleanedApps;
@property (nonatomic) NSUInteger safeFileCount;
@property (nonatomic) NSUInteger deletedFileCount;
@property (nonatomic) NSUInteger protectedFileCount;
@property (nonatomic) NSUInteger failedCount;
@property (nonatomic) unsigned long long reclaimableBytes;
@property (nonatomic) unsigned long long freedBytes;
@property (nonatomic, copy) NSString *humanMessage;
@end

// Scans all reachable non-whitelisted app containers in Safe Mode synchronously
// (call off the main thread). Does not delete anything.
CLQuickCleanSummary *cl_headless_safe_scan(void);

// Executes Safe-mode cleaning synchronously across all reachable non-whitelisted
// app containers (call off the main thread). Respects Trust Whitelist and 7-category
// data protection rules, and records results in CLOperationHistory and WQLog.
CLQuickCleanSummary *cl_headless_safe_clean(void);

NS_ASSUME_NONNULL_END
