#ifndef FeatureController_h
#define FeatureController_h

#include <stdint.h>
#include <stdbool.h>

// Frame-level exploit toggles ported from the OB55 donor build. Every write
// goes through RemoteWriteDomain::Feature (kernel R/W provider), never through
// a task port or task_for_pid.
void FeatureSyncPreferences(void);
void FeatureTick(uint64_t localPawn, uint64_t targetPawn);
// DownPlayer target: the ESP pass owns the snapshot and projection, so it picks
// the enemy nearest the screen centre and hands it over here.
void FeatureSetDownCandidate(uint64_t pawn);
bool FeatureSilentAimEnabled(void);
// Monotonic shot counter. The burst lock uses a gap in this counter to tell a
// released trigger from a held one: PlayerUGCStartFiring stays set for the
// whole weapon session, so it cannot be used as a "trigger held" signal.
uint64_t FeatureShotCounter(void);
void FeatureReset(void);
// Arms a 4 s window: the next fire edge inside it flips the runtime aim copy
// 180° about Y so the gloo wall is placed inverted (menu row action).

#endif /* FeatureController_h */
