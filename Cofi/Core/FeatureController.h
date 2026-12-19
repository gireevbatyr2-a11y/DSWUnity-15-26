#ifndef FeatureController_h
#define FeatureController_h

#include <stdint.h>
#include <stdbool.h>

// Frame-level exploit toggles ported from the OB55 donor build. Every write
// goes through RemoteWriteDomain::Feature (kernel R/W provider), never through
// a task port or task_for_pid.
void FeatureSyncPreferences(void);
void FeatureTick(uint64_t localPawn, uint64_t targetPawn);
bool FeatureSilentAimEnabled(void);
// True when any feature needs a selected enemy this frame (silent aim, silent
// legit, aim magnet). Target selection must run even when silent aim is off.
bool FeatureTargetSelectionEnabled(void);
// Monotonic shot counter. The burst lock uses a gap in this counter to tell a
// released trigger from a held one: PlayerUGCStartFiring stays set for the
// whole weapon session, so it cannot be used as a "trigger held" signal.
uint64_t FeatureShotCounter(void);
void FeatureReset(void);

#endif /* FeatureController_h */
