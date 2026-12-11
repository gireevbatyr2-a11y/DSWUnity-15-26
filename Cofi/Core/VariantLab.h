#ifndef VariantLab_h
#define VariantLab_h

#include <stdint.h>
#include <stdbool.h>

// ---------------------------------------------------------------------------
// Variant Lab — all ported implementations of "magnet" and "underkill" in one
// switchable module, so every hypothesis can be A/B tested on device without a
// rebuild.
//
// Switch at runtime either by editing /var/mobile/Documents/cofi_lab.txt
// (see README_variant_lab.md for the key list) or by calling the setters below
// from the menu.
// ---------------------------------------------------------------------------

// Magnet (aim magnet / pull enemy) variants. 0 = off.
//  1  ray -> head bone, dir only, zone Head, scatter 0
//  2  ray -> chest bone, dir only, zone Body
//  3  ray -> head, written into ALL aim-info slots (0xB10..0x23F0)
//  4  ray -> head + aim rotation aligned (crosshair == declared ray)
//  5  ray -> head, predictive lead (velocity + bullet speed)
//  6  ray -> head, normalized direction (unit vector)
//  7  visual pull: enemy root transform position moved in front of camera
//     (OpenBrMods port, expected fake damage — kept as the control group)
//  8  ray from below: start under the target, direction straight up
//  9  dir only: no zone / scatter / start writes (minimal footprint)
// 10  chest ray + zone Head   (does the server trust the zone field?)
// 11  head ray  + zone Body   (reverse test)
// 12  ray -> head + hit point written to CGKJLKPMGDJ+0x74 (experimental)
// 13  full rewrite: start taken from the live camera + both start copies +
//     both dir copies + zone + scatter + aim rotation
// 14  hit-point only: nothing touched except zone and CGKJLKPMGDJ+0x74
int  LabMagnetMode(void);
void LabSetMagnetMode(int mode);
const char *LabMagnetName(int mode);

// Underkill (under camera / shoot from below) variants. 0 = off.
//  1  FollowCamera.FOVOffset (0x84) — visual zoom only
//  2  pitch clamp override: m_MinAngleX / m_MaxAngleX (0xE3C / 0xE40)
//  3  camera offset down: UpOffset / m_UpOffset / UpOffsetSurf (0x7C / 0xA4 / 0x90)
//  4  camera collision off: CameraCollisionOffsetBack (0xB8) + offset down
//  5  aim rotation pitched down (0x614 + 0x1A8C) — declared aim goes under
//  6  hit ray from below: start under target, dir up
//  7  pitch clamp + aim pitched down
//  8  camera under + ray from below (full combo)
//  9  main camera transform (Player+0x3E8) moved down — the only variant that
//     attacks the real camera transform instead of the cosmetic offsets
int  LabUnderMode(void);
void LabSetUnderMode(int mode);
const char *LabUnderName(int mode);

// True when the lab needs the Feature write domain armed.
bool LabAnyWriteEnabled(void);

// Runs one tick. Call from FeatureTick(localPawn, targetPawn).
void LabTick(uint64_t localPawn, uint64_t targetPawn);

// Restores every field the lab touched and clears the saved originals.
void LabReset(void);

#endif /* VariantLab_h */
