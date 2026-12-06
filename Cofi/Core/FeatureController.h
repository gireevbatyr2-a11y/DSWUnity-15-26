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
void FeatureReset(void);

#endif /* FeatureController_h */
