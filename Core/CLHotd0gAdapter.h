//
//  CLHotd0gAdapter.h
//  Cleaner
//
//  Isolated adapter for the hotd0g (VoiceShortcuts XPC / FileProvider)
//  sandbox-access mechanism by Simon Münch (lostfnm), GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>
#import <stdint.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    BOOL osInRange;
    BOOL frameworksLoaded;
    BOOL xpcConnected;
    BOOL carrierReady;
} CLHotd0gProbeStatus;

/// Returns YES if the current iOS version is within hotd0g's documented range (iOS 15.0 - 27.3).
BOOL cl_hotd0g_os_in_range(void);

/// Probes runtime readiness (OS range, frameworks, VoiceShortcuts XPC, carrier bookmark).
CLHotd0gProbeStatus cl_hotd0g_probe(BOOL forceRefresh);

/// Cached availability check (runs probe once if needed).
BOOL cl_hotd0g_is_available(void);

/// Short human-readable diagnostic summary for Home / Settings.
NSString *cl_hotd0g_status_summary(void);

/// Requests and consumes a sandbox extension token for `path` via hotd0g.
/// Enforces hotd0g's safe mobile-data scope (/private/var/mobile/{Containers,Media,Library}
/// excluding Keychains, TCC, and Health). Returns >= 0 handle on success, or -1 on failure.
int64_t cl_hotd0g_grant_path(NSString *path, NSString *_Nullable *_Nullable errorOut);

NS_ASSUME_NONNULL_END
