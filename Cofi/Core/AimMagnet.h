#ifndef AimMagnet_h
#define AimMagnet_h

#include <cstdint>

// Aim Magnet — port of Anonymousyasin/ffmax-external @ 44ccf66
// ("AimMagnet (1) (1).h", UpdateAimMagnet).
//
// The donor's magnet button is not a single function: it runs together with
// the silent-aim thread, and both consume the same selected target. The magnet
// slides the enemy's root node onto the camera forward ray (keeping the depth
// the enemy already had), so the bullet that leaves the camera along its
// forward axis passes through the body even when the crosshair is elsewhere.
// The silent-aim half (HitInfo + 0x40 / + 0x4C) already lives in
// SilentAimDonor.mm, so this file is only the position half.
void AimMagnetReset(void);

// Called from FeatureTick every frame with the same local pawn and the same
// target the silent aim selected. Does nothing unless renew.aimMagnet is on,
// the local player is in the prepare-attack window and the target is alive.
void AimMagnetTick(uint64_t localPawn, uint64_t targetPawn);

#endif
