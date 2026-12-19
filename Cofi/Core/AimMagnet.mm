#include "AimMagnet.h"

#include <cmath>
#include <cstdio>

#include <mach/mach_time.h>

#include "GameOffsets.h"
#include "UnityMath.h"
#include "MemoryUtils.h"
#include "LogTextView.h"

// Donor offsets that have no OB56 counterpart are resolved here, not in
// GameOffsets: only this module uses them.
//   donor enemy root node  0x668  -> OB56 Player.RootTF() 0x748
//   donor IsPrepareAttack  0x7D8  -> OB56 PlayerIsPrepareAttack 0x8C8
namespace {

uint64_t NowMs(void) {
    static mach_timebase_info_data_t tb = {};
    if (tb.denom == 0) mach_timebase_info(&tb);
    return (mach_absolute_time() * tb.numer / tb.denom) / 1000000ULL;
}

struct Quat { float x, y, z, w; };

Quat QuatMul(Quat a, Quat b) {
    return {
        a.w * b.x + a.x * b.w + a.y * b.z - a.z * b.y,
        a.w * b.y - a.x * b.z + a.y * b.w + a.z * b.x,
        a.w * b.z + a.x * b.y - a.y * b.x + a.z * b.w,
        a.w * b.w - a.x * b.x - a.y * b.y - a.z * b.z,
    };
}

Quat QuatConj(Quat q) { return {-q.x, -q.y, -q.z, q.w}; }

Vector3 QuatRotate(Quat q, Vector3 v) {
    const float x = q.x * 2.0f, y = q.y * 2.0f, z = q.z * 2.0f;
    const float xx = q.x * x, yy = q.y * y, zz = q.z * z;
    const float xy = q.x * y, xz = q.x * z, yz = q.y * z;
    const float wx = q.w * x, wy = q.w * y, wz = q.w * z;
    return {
        (1.0f - (yy + zz)) * v.x + (xy - wz) * v.y + (xz + wy) * v.z,
        (xy + wz) * v.x + (1.0f - (xx + zz)) * v.y + (yz - wx) * v.z,
        (xz - wy) * v.x + (yz + wx) * v.y + (1.0f - (xx + yy)) * v.z,
    };
}

struct NodeChain {
    uint64_t list = 0;
    uint64_t indices = 0;
    int32_t index = -1;
};

bool ResolveNode(uint64_t trans, NodeChain *out) {
    if (!isValidPtr(trans)) return false;
    uint64_t obj = ReadAddr<uint64_t>(trans + GameOffsets::UnityObjectCachedPtr);
    if (!isValidPtr(obj)) return false;
    uint64_t access = ReadAddr<uint64_t>(obj + GameOffsets::TransformAccess);
    int32_t index = ReadAddr<int32_t>(obj + GameOffsets::TransformIndex);
    if (!isValidPtr(access) || index < 0 || index > 100000) return false;
    uint64_t list = ReadAddr<uint64_t>(access + GameOffsets::TransformData);
    uint64_t indices = ReadAddr<uint64_t>(access + GameOffsets::TransformParents);
    if (!isValidPtr(list) || !isValidPtr(indices)) return false;
    out->list = list;
    out->indices = indices;
    out->index = index;
    return true;
}

// World transform of the node's parent chain (the node itself excluded), same
// composition order as getPositionExt in UnityMath.mm. Scale is treated as 1:
// player hierarchies are unscaled, and a scaled parent would be a game bug.
bool ParentWorld(const NodeChain &chain, Vector3 *pos, Quat *rot) {
    int32_t parent = -1;
    if (!_read(chain.indices + sizeof(int32_t) * chain.index, &parent, sizeof(parent))) {
        return false;
    }
    Vector3 t(0.0f, 0.0f, 0.0f);
    Quat r = {0.0f, 0.0f, 0.0f, 1.0f};
    for (int depth = 0; parent >= 0 && depth < 128; depth++) {
        if (parent > 100000) return false;
        TMatrix m = {};
        if (!_read(chain.list + sizeof(TMatrix) * parent, &m, sizeof(m))) return false;
        Quat local = {m.rotation.x, m.rotation.y, m.rotation.z, m.rotation.w};
        Vector3 scaled = {m.position.x, m.position.y, m.position.z};
        if (fabsf(m.scale.x - 1.0f) > 0.01f || fabsf(m.scale.y - 1.0f) > 0.01f ||
            fabsf(m.scale.z - 1.0f) > 0.01f) {
            scaled.x *= m.scale.x;
            scaled.y *= m.scale.y;
            scaled.z *= m.scale.z;
        }
        Vector3 rotated = QuatRotate(r, scaled);
        t = {t.x + rotated.x, t.y + rotated.y, t.z + rotated.z};
        r = QuatMul(r, local);

        int32_t next = -1;
        if (!_read(chain.indices + sizeof(int32_t) * parent, &next, sizeof(next))) return false;
        if (next == parent) break;
        parent = next;
    }
    *pos = t;
    *rot = r;
    return true;
}

// World position + rotation of a node (own local matrix composed with parents).
bool NodeWorld(uint64_t trans, Vector3 *pos, Quat *rot) {
    NodeChain chain;
    if (!ResolveNode(trans, &chain)) return false;
    TMatrix own = {};
    if (!_read(chain.list + sizeof(TMatrix) * chain.index, &own, sizeof(own))) return false;
    Vector3 parentPos(0.0f, 0.0f, 0.0f);
    Quat parentRot = {0.0f, 0.0f, 0.0f, 1.0f};
    if (!ParentWorld(chain, &parentPos, &parentRot)) return false;

    Vector3 local = {own.position.x * own.scale.x,
                     own.position.y * own.scale.y,
                     own.position.z * own.scale.z};
    Vector3 rotated = QuatRotate(parentRot, local);
    *pos = {parentPos.x + rotated.x, parentPos.y + rotated.y, parentPos.z + rotated.z};
    *rot = QuatMul(parentRot, Quat{own.rotation.x, own.rotation.y, own.rotation.z, own.rotation.w});
    return true;
}

// Writes `world` into the node by converting it to the node's local space, so
// the matrix entry keeps holding a local position (writing a world position
// into the entry is what the old down port got wrong).
bool SetNodeWorld(uint64_t trans, Vector3 world) {
    NodeChain chain;
    if (!ResolveNode(trans, &chain)) return false;
    TMatrix own = {};
    if (!_read(chain.list + sizeof(TMatrix) * chain.index, &own, sizeof(own))) return false;
    Vector3 parentPos(0.0f, 0.0f, 0.0f);
    Quat parentRot = {0.0f, 0.0f, 0.0f, 1.0f};
    if (!ParentWorld(chain, &parentPos, &parentRot)) return false;

    Vector3 delta = {world.x - parentPos.x, world.y - parentPos.y, world.z - parentPos.z};
    Vector3 local = QuatRotate(QuatConj(parentRot), delta);
    own.position.x = local.x;
    own.position.y = local.y;
    own.position.z = local.z;
    return WriteAddr<TMatrix>(RemoteWriteDomain::Feature,
                              chain.list + sizeof(TMatrix) * chain.index, own);
}

struct MagnetSlot {
    uint64_t pawn;
    Vector3 base;
};

constexpr int kMagnetSlots = 8;
constexpr float kMagnetCamDrop = 0.85f;
constexpr float kMagnetMaxShift = 30.0f;
constexpr uint64_t kMagnetPrefSyncMs = 500;

MagnetSlot sMagnetSlots[kMagnetSlots];
uint64_t sMagnetPrefMs = 0;
bool sMagnetOn = false;
uint64_t sMagnetLogMs = 0;

bool MagnetEnabled(void) {
    uint64_t now = NowMs();
    if (sMagnetPrefMs == 0 || now - sMagnetPrefMs >= kMagnetPrefSyncMs) {
        sMagnetPrefMs = now;
        NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
        sMagnetOn = [d boolForKey:@"renew.aimMagnet"];
    }
    return sMagnetOn;
}

MagnetSlot *MagnetSlotFor(uint64_t pawn, Vector3 base, bool *isNew) {
    for (int i = 0; i < kMagnetSlots; i++) {
        if (sMagnetSlots[i].pawn == pawn) {
            *isNew = false;
            return &sMagnetSlots[i];
        }
    }
    for (int i = 0; i < kMagnetSlots; i++) {
        if (sMagnetSlots[i].pawn == 0) {
            sMagnetSlots[i].pawn = pawn;
            sMagnetSlots[i].base = base;
            *isNew = true;
            return &sMagnetSlots[i];
        }
    }
    *isNew = false;
    return nullptr;
}

} // namespace

void AimMagnetReset(void) {
    for (int i = 0; i < kMagnetSlots; i++) sMagnetSlots[i] = {};
    sMagnetLogMs = 0;
}

void AimMagnetTick(uint64_t localPawn, uint64_t targetPawn) {
    if (!isValidPtr(localPawn) || !isValidPtr(targetPawn)) {
        AimMagnetReset();
        return;
    }
    if (!MagnetEnabled()) {
        AimMagnetReset();
        return;
    }
    // The donor gates the magnet on IsPrepareAttack; the fire window is the
    // same condition the silent-aim half uses, so both halves run together.
    if (ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsPrepareAttack) == 0) {
        AimMagnetReset();
        return;
    }

    uint64_t camTrans = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerMainCameraTransform);
    Vector3 camPos(0.0f, 0.0f, 0.0f);
    Quat camRot = {0.0f, 0.0f, 0.0f, 1.0f};
    if (!NodeWorld(camTrans, &camPos, &camRot)) return;
    camPos.y -= kMagnetCamDrop;

    Vector3 forward = QuatRotate(camRot, Vector3(0.0f, 0.0f, 1.0f));
    float flen = sqrtf(forward.x * forward.x + forward.y * forward.y + forward.z * forward.z);
    if (!(flen > 0.001f)) return;
    forward = {forward.x / flen, forward.y / flen, forward.z / flen};

    uint64_t rootNode = ReadAddr<uint64_t>(targetPawn + GameOffsets::PlayerRootNode);
    if (!isValidPtr(rootNode)) return;
    uint64_t rootTrans = ReadAddr<uint64_t>(rootNode + GameOffsets::TransformNodeTransform);
    Vector3 enemyPos(0.0f, 0.0f, 0.0f);
    Quat enemyRot = {0.0f, 0.0f, 0.0f, 1.0f};
    if (!NodeWorld(rootTrans, &enemyPos, &enemyRot)) return;

    bool isNew = false;
    MagnetSlot *slot = MagnetSlotFor(targetPawn, enemyPos, &isNew);
    if (!slot) return;

    Vector3 toEnemy = {slot->base.x - camPos.x,
                       slot->base.y - camPos.y,
                       slot->base.z - camPos.z};
    float projected = toEnemy.x * forward.x + toEnemy.y * forward.y + toEnemy.z * forward.z;
    if (!(projected > 0.5f)) return;

    Vector3 newPos = {camPos.x + forward.x * projected,
                      camPos.y + forward.y * projected,
                      camPos.z + forward.z * projected};
    if (!std::isfinite(newPos.x) || !std::isfinite(newPos.y) || !std::isfinite(newPos.z)) return;
    float shift = sqrtf((newPos.x - enemyPos.x) * (newPos.x - enemyPos.x) +
                        (newPos.y - enemyPos.y) * (newPos.y - enemyPos.y) +
                        (newPos.z - enemyPos.z) * (newPos.z - enemyPos.z));
    if (shift > kMagnetMaxShift) return;

    SetNodeWorld(rootTrans, newPos);

    uint64_t now = NowMs();
    if (now - sMagnetLogMs >= 1000) {
        sMagnetLogMs = now;
        log_user("[MAGNET] pawn=0x%llx base=(%.2f %.2f %.2f) cam=(%.2f %.2f %.2f) "
                 "shift=%.2f new=%d\n",
                 (unsigned long long)targetPawn,
                 (double)slot->base.x, (double)slot->base.y, (double)slot->base.z,
                 (double)camPos.x, (double)camPos.y, (double)camPos.z,
                 (double)shift, isNew ? 1 : 0);
    }
}
