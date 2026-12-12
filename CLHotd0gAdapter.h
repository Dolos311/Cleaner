//
//  CLHotd0gAdapter.h
//  Cleaner
//
//  Isolated adapter for the hotd0g (siriactionsd / PhotosFileProvider / LocalStorage)
//  sandbox-access mechanism by Simon Münch (lostfnm), GPL-3.0-or-later.
//

#import <Foundation/Foundation.h>

NS_ASSUME_NONNULL_BEGIN

typedef struct {
    BOOL osInRange;
    BOOL frameworksLoaded;
    BOOL xpcConnected;
    BOOL carrierReady;
} CLHotd0gProbeStatus;

// Returns YES if the current iOS version is within hotd0g's documented range (15.0 - 27.3).
BOOL cl_hotd0g_os_in_range(void);

// Probes runtime framework/XPC availability off the main thread.
// Caches negative/positive connection state cleanly and never blocks indefinitely.
CLHotd0gProbeStatus cl_hotd0g_probe(BOOL forceRefresh);

// Attempts to obtain and consume a sandbox extension handle for `path` via hotd0g.
// Only permits mobile-owned paths under /private/var/mobile/{Containers,Media,Library}
// (explicitly excluding Keychain, TCC, and Health).
// Returns a valid sandbox_extension_consume handle (>= 0) on success, or -1 on failure.
int64_t cl_hotd0g_grant_path(NSString *path, NSString *_Nullable *_Nullable errorOut);

NS_ASSUME_NONNULL_END
