#ifndef BanBypass_h
#define BanBypass_h

#include <stdint.h>
#include <stdbool.h>

#ifdef __cplusplus
extern "C" {
#endif

// Blacklist / shadow-pool bypass surface for the external (kernel-rw) tool.
//
// Three independent layers, each switchable from NSUserDefaults so they can be
// A/B tested one at a time:
//   1. Process identity mask    (kernel: p_comm + p_name + p_flag on our own proc)
//   2. Device identity rotation (in-process device_id string, "{uuid}|Apple")
//   3. Sentinel: reads back what the GAME can actually see (the same
//      sysctl(KERN_PROC_ALL) the anti-cheat uses) and logs it, so a mask is
//      never "believed", only measured.
//
// Layer 1 resolves the p_comm offset at runtime and proves it with a sentinel
// write + sysctl read-back: the offset is measured on the running kernel, not
// taken from a band table. (The first device run wrote p_name, which sysctl
// never reports — hence "comm=BlackSword" in that log.)
//
// Layer 2 enumerates the game's own vm_map and scans only its mapped regions
// instead of sweeping the whole user address space (that sweep needed ~11 h per
// pass and never reached the string). If the walk fails the linear fallback is
// still used, and the log says which path ran.
//
// Nothing here takes a task port or touches the game's extmod counters. Layer 1
// and 3 are kernel/userland reads+writes of our own proc. Layer 2 is the only
// remote write and it goes through RemoteWriteDomain::Feature, so it fails
// closed like every other feature.

void BanBypassSyncPreferences(void);
void BanBypassTick(void);
void BanBypassReset(void);

// Drops the cached region list and walks the game's vm_map again. Called
// automatically when the device layer is enabled; call it manually after the
// game finishes loading a match if the heap grew a lot.
void BanBypassRebuildRegions(void);

// True while a layer needs the Feature write domain armed (device rotation).
bool BanBypassWantsWrite(void);

// Human-readable one-shot report of the current layer state (also logged).
void BanBypassLogStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* BanBypass_h */
