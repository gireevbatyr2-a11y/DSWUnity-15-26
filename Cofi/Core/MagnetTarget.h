//
//  MagnetTarget.h
//  BlackSword — "Magnet / Underkill" replacement with REAL damage
//
//  What this is: the OpenBrMods "Magnet" (PullEnemy) and "Underkill" (UnderCam)
//  both write CLIENT-ONLY state (enemy Transform / camera euler). The server
//  never sees those writes, so post-patch they can only produce local
//  "fake" damage: the client draws numbers, the server drops the hit.
//
//  The only shot surface the server actually reads is the aim-info object
//  (CGKJLKPMGDJ) that Player holds at 0xE50/0xE58/0x16C0/0x1840/0x1BA0.
//  This module locks that object onto any target, at any angle, and writes:
//      0x28 start   (mirror)      0x34 dir  (engine copy)
//      0x40 ray     (used)        0x4C impact/start (used)
//      0x5C scatter -> 0.0        0x64 hit zone -> Head(1) / Body(2)
//  and (optionally) rotates your own AimRotation to match, so the visible aim
//  and the declared ray agree — a mismatch is the #1 reason hits get dropped.
//
//  Range gate: server-side damage falloff is driven by the weapon's own
//  range curves (WeaponRange 0x1F4 / WeaponFullDamageDistance 0x208). A hit
//  declared past WeaponFullDamageDistance comes back as ~0 damage, which is
//  what people misread as "fake damage". The gate refuses those shots instead
//  of feeding you a lie.
//

#ifndef MagnetTarget_h
#define MagnetTarget_h

#include <stdint.h>

#ifdef __cplusplus
extern "C" {
#endif

// Master switch. Disarms -> restores the hit-zone field it touched.
void MagnetTargetSetEnabled(int enabled);
int  MagnetTargetIsEnabled(void);

// Rotate Player.AimRotation (+Aux) toward the target while writing the ray.
// Default ON: keeps view and shot consistent (survives the plausibility check
// that the game applies to RayDirection between shots).
void MagnetTargetSetSyncAim(int enabled);
int  MagnetTargetIsSyncAim(void);

// Refuse shots beyond the weapon's full-damage distance.
void MagnetTargetSetRangeGate(int enabled);
int  MagnetTargetIsRangeGate(void);

// Call once per ESP/feature tick, right next to SilentAimDonorRun().
//   localPawn   — your own Player*
//   targetPawn  — chosen enemy Player*  (0 = nothing locked)
//   posMode     — 0 head / 1 neck / 2 chest (same as gPrefs.aimPos)
//   firing      — Player.UGCStartFiring != 0
//   weaponRange / weaponFullDamageDistance — floats read from the weapon rep
//                  item (0x1F4 / 0x208); pass <= 0 to disable the gate.
void MagnetTargetTick(uint64_t localPawn,
                      uint64_t targetPawn,
                      int posMode,
                      int firing,
                      float weaponRange,
                      float weaponFullDamageDistance);

// Cancel everything, restore state. Called on match change / toggle off.
void MagnetTargetReset(void);

#ifdef __cplusplus
}
#endif

#endif /* MagnetTarget_h */
