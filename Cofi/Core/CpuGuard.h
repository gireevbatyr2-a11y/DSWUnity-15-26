// CpuGuard.h — self-monitoring against the iOS cpu_resource watchdog.
//
// The watchdog kills a process at 80% CPU (one-core basis) over a 60 s
// window (bug_type 206). CpuGuard tracks the app's total thread CPU time
// every 5 s and exposes a throttle flag when usage exceeds a safe budget,
// so hot loops (ESP ticks) can back off BEFORE the kill.

#import <Foundation/Foundation.h>
#import <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

/// True while the app's own CPU use is above the watchdog-safe budget.
/// Hot loops should stretch their sleeps while this is true.
bool FeatureCpuThrottled(void);

/// Last measured one-core-basis CPU percent (0..600 on 6 cores).
double FeatureCpuPercent(void);

#ifdef __cplusplus
}
#endif
