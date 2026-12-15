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
//   1. Process identity mask  (kernel: p_comm + p_flag on our own proc)
//   2. Device identity rotation (in-process device_id string, "{uuid}|Apple")
//   3. Sentinel: reads back what the GAME can actually see (same sysctl the
//      game's anti-cheat uses) and logs it, so a mask is never "believed",
//      only measured.
//
// Nothing here touches the game process. Layer 1 and 3 are kernel/userland
// reads of our own proc. Layer 2 is the only remote write and it goes through
// RemoteWriteDomain::Feature, so it fails closed like every other feature.

void BanBypassSyncPreferences(void);
void BanBypassTick(void);
void BanBypassReset(void);

// True while a layer needs the Feature write domain armed (device rotation).
bool BanBypassWantsWrite(void);

// Human-readable one-shot report of the current layer state (also logged).
void BanBypassLogStatus(void);

#ifdef __cplusplus
}
#endif

#endif /* BanBypass_h */
