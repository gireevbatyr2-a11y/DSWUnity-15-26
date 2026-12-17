// Direct port of the Good donor's sources/silent.mm (95yd5qz4fb-gif/-exte).
// Unnormalized RayDirection, 4-iteration lead, PhysX + bone velocity fuse,
// primary LastAimInfo (0xE50) only, 45-degree anti-flag, worker thread.
#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "GameLogic.h"
#import "UnityMath.h"
#import "../LogTextView.h"
#import "CpuGuard.h"
#import "SilentAimHook.h"

#include <atomic>
#include <cstdlib>
#include <chrono>
#include <cmath>
#include <mutex>
#include <thread>
#include <pthread/qos.h>

void SilentAimDonorRun(uint64_t target, uint64_t localPawn, int posMode,
                       bool firing, uint64_t match, int headshotPercent,
                       bool boneRandom);
void SilentAimDonorReset(void);
bool SilentAimDonorWindowOpen(void);

namespace donor_silent {

static constexpr float  kBulletSpeed  = 700.0f;
static constexpr float  kHitLag       = 0.020f;
static constexpr float  kMaxLeadTime  = 0.200f;
static constexpr float  kMinLeadTime  = 0.000f;
static constexpr float  kMaxVelXZ     = 15.0f;
static constexpr float  kMaxVelY      = 10.0f;
static constexpr float  kYBias        = 0.03f;
static constexpr float  kGravity      = 0.0f;
static constexpr uint64_t kGraceMs        = 60;
static constexpr uint64_t kFireWindowMs   = 200;
static constexpr uint64_t kPreFireBoostMs = 60;
static constexpr uint64_t kLosGraceMs     = 350;
static constexpr uint64_t kHeartbeatMs    = 200;
static constexpr int      kFireRateSamples = 8;
static constexpr float    kHeadCenterOffset = 0.03f;
static constexpr float    kFuseBoneWeight = 0.5f;
static constexpr float    kBoneVelEmaAlpha = 0.55f;
static constexpr float    kBoneVelMaxDiff = 8.0f;
static constexpr bool     kNormalizeDir  = false;
static constexpr bool     kWriteScatter  = false;
static constexpr bool     kWriteAltAimInfo = false;

static inline uint64_t NowMs() {
    using namespace std::chrono;
    return (uint64_t)duration_cast<milliseconds>(
        steady_clock::now().time_since_epoch()).count();
}
static inline bool validPtr(uint64_t p) {
    return p >= 0x100000000ULL && p <= 0x0000FFFFFFFFFFFFULL;
}
static inline bool validVec(const Vector3& v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z) &&
           !(v.x == 0.f && v.y == 0.f && v.z == 0.f);
}
static inline bool looksLikeWorldPos(const Vector3 &p) {
    if (p.x == 0.f && p.y == 0.f && p.z == 0.f) return false;
    if (isnan(p.x) || isnan(p.y) || isnan(p.z)) return false;
    if (fabsf(p.x) > 20000.f || fabsf(p.y) > 20000.f || fabsf(p.z) > 20000.f) return false;
    return true;
}
static inline float Length3(const Vector3& v) {
    return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
}

static std::mutex g_lock;
static std::atomic<bool> g_hasData{false};
static std::atomic<bool> g_started{false};
static std::atomic<uint64_t> g_lastActivityMs{0};
static std::atomic<uint64_t> g_matchGen{0};
static std::atomic<uint64_t> g_firingUntilMs{0};
// Pre-arm: while the trigger condition is satisfied and a target exists, keep
// the ray correct at a low rate. A single tap fires on the same frame the
// button goes down, so a writer that only starts on the fire edge is always one
// frame late — sustained fire hides that, taps do not.
static std::atomic<bool> g_preArm{false};
static std::atomic<uint64_t> g_aimPtr{0};
static std::atomic<uint64_t> g_writes{0};
static std::atomic<uint64_t> g_fails{0};

struct Snapshot {
    Vector3 rawPos{};
    Vector3 vel{};
    Vector3 localVel{};
    float bulletSpeed = kBulletSpeed;
    uint64_t timeMs = 0;
    uint64_t localPawn = 0;
    uint64_t enemy = 0;
    int posMode = 0;
    int headPct = 100;
};
static Snapshot g_snap;
static uint64_t g_lastMatch = 0;

struct FireRateTracker {
    uint64_t lastFrontMs = 0;
    uint64_t intervalsMs[kFireRateSamples] = {};
    int count = 0;
    int head = 0;
    bool wasOn = false;
};
static FireRateTracker g_fr;

static inline uint64_t FireWindowEstimate(bool nowFiring) {
    if (nowFiring && !g_fr.wasOn) {
        uint64_t now = NowMs();
        if (g_fr.lastFrontMs != 0) {
            uint64_t dt = now - g_fr.lastFrontMs;
            if (dt >= 20 && dt <= 1000) {
                g_fr.intervalsMs[g_fr.head] = dt;
                g_fr.head = (g_fr.head + 1) % kFireRateSamples;
                if (g_fr.count < kFireRateSamples) g_fr.count++;
            }
        }
        g_fr.lastFrontMs = now;
    }
    g_fr.wasOn = nowFiring;
    if (g_fr.count < 3) return kFireWindowMs;
    uint64_t sum = 0;
    for (int i = 0; i < g_fr.count; i++) sum += g_fr.intervalsMs[i];
    uint64_t avg = sum / (uint64_t)g_fr.count;
    uint64_t est = avg + avg / 2;
    if (est < kFireWindowMs) est = kFireWindowMs;
    return est;
}

static inline bool GetWorldVelocity(uint64_t pawn, Vector3& out) {
    if (!validPtr(pawn)) return false;
    uint64_t cct = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerPhysicalCCT);
    if (!validPtr(cct)) return false;
    Vector3 v = ReadAddr<Vector3>(cct + GameOffsets::PhysicalCCTVelocity);
    if (!std::isfinite(v.x) || !std::isfinite(v.y) || !std::isfinite(v.z)) return false;
    if (fabsf(v.x) > 100.f || fabsf(v.y) > 100.f || fabsf(v.z) > 100.f) return false;
    out = v;
    return true;
}
struct AimQuat { float x, y, z, w; };

// Restored when the writer disarms so the player's own input keeps working
// from the value the game had, not from ours.
static AimQuat g_origQuat = {0, 0, 0, 1};
static uint64_t g_origQuatPawn = 0;
static bool g_origQuatValid = false;
__attribute__((unused)) static inline void RestoreAimRotation(void) {
    if (g_origQuatValid && validPtr(g_origQuatPawn)) {
        WriteAddr<AimQuat>(RemoteWriteDomain::Feature,
                           g_origQuatPawn + GameOffsets::PlayerAimRotation, g_origQuat);
    }
    g_origQuatValid = false;
    g_origQuatPawn = 0;
}

// Unity Quaternion.LookRotation(dir, up=(0,1,0)) without the Unity types.
__attribute__((unused)) static inline AimQuat QuatLookRotation(const Vector3& dir) {
    AimQuat q = {0.0f, 0.0f, 0.0f, 1.0f};
    float len = sqrtf(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z);
    if (!(len > 1e-5f)) return q;
    float fx = dir.x / len, fy = dir.y / len, fz = dir.z / len;
    float rx = fz, ry = 0.0f, rz = -fx;              // cross(up, f)
    float rl = sqrtf(rx * rx + rz * rz);
    if (rl < 1e-4f) { rx = 1.0f; rz = 0.0f; } else { rx /= rl; rz /= rl; }
    float ux = fy * rz - fz * ry;                    // cross(f, r)
    float uy = fz * rx - fx * rz;
    float uz = fx * ry - fy * rx;
    float m00 = rx, m01 = ux, m02 = fx;
    float m10 = ry, m11 = uy, m12 = fy;
    float m20 = rz, m21 = uz, m22 = fz;
    float tr = m00 + m11 + m22;
    if (tr > 0.0f) {
        float s = sqrtf(tr + 1.0f) * 2.0f;
        q.w = 0.25f * s; q.x = (m21 - m12) / s; q.y = (m02 - m20) / s; q.z = (m10 - m01) / s;
    } else if (m00 > m11 && m00 > m22) {
        float s = sqrtf(1.0f + m00 - m11 - m22) * 2.0f;
        q.w = (m21 - m12) / s; q.x = 0.25f * s; q.y = (m01 + m10) / s; q.z = (m02 + m20) / s;
    } else if (m11 > m22) {
        float s = sqrtf(1.0f + m11 - m00 - m22) * 2.0f;
        q.w = (m02 - m20) / s; q.x = (m01 + m10) / s; q.y = 0.25f * s; q.z = (m12 + m21) / s;
    } else {
        float s = sqrtf(1.0f + m22 - m00 - m11) * 2.0f;
        q.w = (m10 - m01) / s; q.x = (m02 + m20) / s; q.y = (m12 + m21) / s; q.z = 0.25f * s;
    }
    return q;
}

static inline bool IsLocalFiring(uint64_t localPawn) {
    if (!validPtr(localPawn)) return false;
    return ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerUGCStartFiring) != 0;
}
// Server-side line-of-sight is enforced on hits, so a correction toward a
// target that is behind geometry is both useless and a detectable outlier.
static inline bool IsTargetVisible(uint64_t pawn) {
    if (!validPtr(pawn)) return false;
    uint64_t avatarManager = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerAvatarManager);
    if (!validPtr(avatarManager)) return false;
    uint64_t uma = ReadAddr<uint64_t>(avatarManager + GameOffsets::AvatarManagerUmaAvatar);
    if (!validPtr(uma)) return false;
    return ReadAddr<uint8_t>(uma + GameOffsets::UmaAvatarIsVisible) != 0;
}

static inline bool IsPreparingAttack(uint64_t localPawn) {
    if (!validPtr(localPawn)) return false;
    return ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsPrepareAttack) != 0;
}

struct BoneTracker {
    uint64_t pawn = 0;
    Vector3 lastPos{}, prevPos{}, vel{};
    double lastTime = 0.0, prevTime = 0.0;
    bool hasLast = false, hasPrev = false;
};
static BoneTracker g_boneTrack;

static inline Vector3 UpdateBoneVelocity(uint64_t pawn, const Vector3& headPos) {
    double now = CFAbsoluteTimeGetCurrent();
    if (g_boneTrack.pawn != pawn) {
        g_boneTrack = BoneTracker{};
        g_boneTrack.pawn = pawn;
        g_boneTrack.lastPos = headPos;
        g_boneTrack.lastTime = now;
        g_boneTrack.hasLast = true;
        return {};
    }
    g_boneTrack.prevPos = g_boneTrack.lastPos;
    g_boneTrack.prevTime = g_boneTrack.lastTime;
    g_boneTrack.lastPos = headPos;
    g_boneTrack.lastTime = now;
    if (!g_boneTrack.hasPrev) { g_boneTrack.hasPrev = true; return {}; }
    double dt = g_boneTrack.lastTime - g_boneTrack.prevTime;
    if (dt < 0.002 || dt > 0.100) return g_boneTrack.vel;
    Vector3 inst = {
        (float)((g_boneTrack.lastPos.x - g_boneTrack.prevPos.x) / dt),
        (float)((g_boneTrack.lastPos.y - g_boneTrack.prevPos.y) / dt),
        (float)((g_boneTrack.lastPos.z - g_boneTrack.prevPos.z) / dt)
    };
    if (!std::isfinite(inst.x) || !std::isfinite(inst.y) || !std::isfinite(inst.z))
        return g_boneTrack.vel;
    const float a = kBoneVelEmaAlpha;
    g_boneTrack.vel.x = g_boneTrack.vel.x * (1.f - a) + inst.x * a;
    g_boneTrack.vel.y = g_boneTrack.vel.y * (1.f - a) + inst.y * a;
    g_boneTrack.vel.z = g_boneTrack.vel.z * (1.f - a) + inst.z * a;
    float vXZ = sqrtf(g_boneTrack.vel.x * g_boneTrack.vel.x +
                      g_boneTrack.vel.z * g_boneTrack.vel.z);
    if (vXZ > kMaxVelXZ) {
        float inv = kMaxVelXZ / vXZ;
        g_boneTrack.vel.x *= inv;
        g_boneTrack.vel.z *= inv;
    }
    if (fabsf(g_boneTrack.vel.y) > kMaxVelY)
        g_boneTrack.vel.y = (g_boneTrack.vel.y > 0 ? 1.f : -1.f) * kMaxVelY;
    return g_boneTrack.vel;
}

static inline Vector3 FuseVelocity(const Vector3& physX, const Vector3& boneVel) {
    float bLen = Length3(boneVel);
    if (bLen < 0.3f) return physX;
    Vector3 diff = { boneVel.x - physX.x, boneVel.y - physX.y, boneVel.z - physX.z };
    if (Length3(diff) > kBoneVelMaxDiff) return physX;
    const float w = kFuseBoneWeight, iw = 1.0f - w;
    return { physX.x * iw + boneVel.x * w,
             physX.y * iw + boneVel.y * w,
             physX.z * iw + boneVel.z * w };
}

static inline Vector3 BonePos(uint64_t pawn, uint64_t boneOffset);

// Body aim point. The chest node is trusted only when it is actually below the
// head; otherwise a fixed drop under the head is used, so a headshot
// percentage can never silently collapse into "always head" because a bone
// lookup failed.
static inline Vector3 BodyPoint(uint64_t pawn, const Vector3& head) {
    Vector3 chest = BonePos(pawn, GameOffsets::PlayerChestNode);
    if (validVec(chest) && chest.y < head.y - 0.05f && chest.y > head.y - 0.90f)
        return chest;
    Vector3 b = head;
    b.y -= 0.30f;
    return b;
}

static inline Vector3 BonePos(uint64_t pawn, uint64_t boneOffset) {
    if (!validPtr(pawn)) return {};
    uint64_t bodyPart = ReadAddr<uint64_t>(pawn + boneOffset);
    if (!validPtr(bodyPart)) return {};
    uint64_t node = ReadAddr<uint64_t>(bodyPart + GameOffsets::TransformNodeTransform);
    if (!validPtr(node)) return {};
    return getPositionExt(node);
}
static inline Vector3 HeadHitboxCenter(uint64_t pawn, const Vector3& head) {
    if (kHeadCenterOffset <= 0.001f) return head;
    Vector3 chest = BonePos(pawn, GameOffsets::PlayerChestNode);
    if (!validVec(chest)) { Vector3 h = head; h.y += kHeadCenterOffset; return h; }
    Vector3 d = { head.x - chest.x, head.y - chest.y, head.z - chest.z };
    float m = Length3(d);
    if (m < 0.05f) { Vector3 h = head; h.y += kHeadCenterOffset; return h; }
    float k = kHeadCenterOffset / m;
    return { head.x + d.x * k, head.y + d.y * k, head.z + d.z * k };
}
// Bone offsets are the donor's OB55 values (sources/silent.mm +
// esp/drawing_view/offset.h): head 0x6A0, neck 0x6A8, chest 0x6B0, hip 0x6A8.
// Mode 0 = head hitbox, 1 = neck, 2 = chest/body. Mode 3 is "random"
// and is resolved to one of these by PickAimMode before it gets here.
static inline Vector3 ResolveAimBone(uint64_t pawn, int posMode) {
    if (!validPtr(pawn)) return {};
    if (posMode < 0) posMode = 0;
    if (posMode > 2) posMode = 2;
    if (posMode == 0) {
        Vector3 head = BonePos(pawn, GameOffsets::PlayerHeadNode);
        if (!validVec(head)) return {};
        return HeadHitboxCenter(pawn, head);
    }
    if (posMode == 1) {
        Vector3 neck = BonePos(pawn, GameOffsets::PlayerNeckNode);
        if (validVec(neck)) return neck;
        Vector3 chest = BonePos(pawn, GameOffsets::PlayerChestNode);
        if (validVec(chest)) return chest;
        Vector3 head = BonePos(pawn, GameOffsets::PlayerHeadNode);
        if (validVec(head)) { head.y -= 0.12f; return head; }
        return {};
    }
    Vector3 head = BonePos(pawn, GameOffsets::PlayerHeadNode);
    if (validVec(head)) return BodyPoint(pawn, head);
    return {};
}

// Bone choice per write. A shotgun resolves several pellets from the direction
// written at fire time, so this is the only lever that exists: Neck and Chest
// are used as chosen, Head splits head/body by the headshot percentage, and
// Random picks between the three.
static inline int PickAimMode(int posMode, int headPct) {
    // Aim Position = Random: every write picks head, neck or body.
    if (posMode >= 3) {
        static std::atomic<uint32_t> sRand{0};
        return (int)((sRand.fetch_add(1, std::memory_order_relaxed) * 7u + 3u) % 3u);
    }
    // An explicitly chosen body bone is authoritative. Before this, a headshot
    // percentage of 100 returned the head before the mode was ever looked at,
    // so Neck and Chest silently did nothing.
    if (posMode == 1 || posMode == 2) return posMode;
    if (headPct >= 100) return 0;
    if (headPct <= 0) return 2;
    // Aim Position = Head: the percentage is the head/body split, delivered by
    // a rolling counter so 4% really is 4 writes out of 100.
    static std::atomic<uint32_t> sTick{0};
    uint32_t t = sTick.fetch_add(1, std::memory_order_relaxed) % 100u;
    return (t < (uint32_t)headPct) ? 0 : 2;
}

// Failure attribution for the periodic [SILENT] line: which check drops the
// write tells us whether the mode/offset pair is wrong (start), the anti-flag
// cone rejects it (gate), or the kernel write itself fails (write).
static std::atomic<int> g_failStart{0}, g_failGate{0}, g_failWrite{0};

static std::atomic<bool> g_silentFiring{false};

static uint64_t g_lastOkWriteMs = 0;

static inline bool WriteSilentDir(uint64_t localPawn, uint64_t aimingInfo,
                                  const Vector3& targetPos,
                                  const Vector3& targetVel, const Vector3& localVel,
                                  float bulletSpeed) {
    static thread_local Vector3 s_lastOrigin = {};
    if (!validPtr(aimingInfo) || !validVec(targetPos)) {
        g_failStart.fetch_add(1, std::memory_order_relaxed);
        return false;
    }
    Vector3 start = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoStartPosition);
    if (!validVec(start)) {
        if (!validVec(s_lastOrigin)) {
            g_failStart.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        start = s_lastOrigin;
    } else {
        s_lastOrigin = start;
    }
    Vector3 origin = start, aim = targetPos;
    for (int i = 0; i < 4; i++) {
        Vector3 d = { aim.x - origin.x, aim.y - origin.y, aim.z - origin.z };
        float dist = Length3(d);
        float t = (bulletSpeed > 1.0f) ? (dist / bulletSpeed + kHitLag) : kHitLag;
        if (t < kMinLeadTime) t = kMinLeadTime;
        if (t > kMaxLeadTime) t = kMaxLeadTime;
        origin.x = start.x + localVel.x * t;
        origin.y = start.y + localVel.y * t;
        origin.z = start.z + localVel.z * t;
        aim.x = targetPos.x + targetVel.x * t;
        aim.y = targetPos.y + targetVel.y * t + kYBias;
        aim.z = targetPos.z + targetVel.z * t;
        if (kGravity > 0.01f) aim.y += 0.5f * kGravity * t * t;
    }
    Vector3 dir = { aim.x - origin.x, aim.y - origin.y, aim.z - origin.z };
    float m = Length3(dir);
    if (m <= 1e-4f) return false;
    // The 45-degree guard only exists to keep the shot plausible while the
    // weapon is actually firing. In ranked the game leaves RayDirection stale
    // between shots, so gating on it rejected nearly every write
    // (gate=5.6M vs writes=3.5k).
    // The cone keeps follow-up corrections plausible. It must not reject the
    // first correction of a burst: the ray is still pointing at whatever the
    // player was aiming at, so the angle is large and every opening bullet
    // stayed uncontrolled.
    if (g_silentFiring && g_lastOkWriteMs != 0 &&
        NowMs() - g_lastOkWriteMs < 250) {
        Vector3 cur = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoRayDirection);
        float cm = Length3(cur);
        if (cm > 1e-4f) {
            float cosA = (cur.x * dir.x + cur.y * dir.y + cur.z * dir.z) / (cm * m);
            if (cosA < 0.70710678f) {
                g_failGate.fetch_add(1, std::memory_order_relaxed);
                return false;
            }
        }
    }
    if (kNormalizeDir) { dir.x /= m; dir.y /= m; dir.z /= m; }

    // Shot-path hook: the engine samples Player.GetAimRotation once per shot
    // inside OJEPLDGCFEF.GLCEGCPGICB, and that call now returns our
    // quaternion. Nothing else needs writing, and the camera never moves.
    if (SilentAimHookActive()) {
        AimQuat q = QuatLookRotation(dir);
        static thread_local AimQuat sLastQ = {0, 0, 0, 1};
        if (fabsf(q.x - sLastQ.x) > 1e-6f || fabsf(q.y - sLastQ.y) > 1e-6f ||
            fabsf(q.z - sLastQ.z) > 1e-6f || fabsf(q.w - sLastQ.w) > 1e-6f) {
            if (!SilentAimHookSetQuaternion(q.x, q.y, q.z, q.w)) return false;
            sLastQ = q;
            g_lastOkWriteMs = NowMs();
            log_user("[SILENT] hook q=(%.3f,%.3f,%.3f,%.3f)\n",
                     (double)q.x, (double)q.y, (double)q.z, (double)q.w);
        }
        return true;
    }
    // Same ray as the last write: skip it. A stationary target inside the fire
    // window used to produce 64 identical writes per tick; the value is what
    // the game reads, not the number of writes.
    // The writer alternates between the primary and the aux aim-info slots, so
    // the cache is keyed per info pointer: a flip must not re-enable a write
    // that carries the same value.
    struct LastDir { uint64_t info; Vector3 dir; };
    static thread_local LastDir s_last[4] = {};
    int slot = -1, freeSlot = 0;
    for (int i = 0; i < 4; i++) {
        if (s_last[i].info == aimingInfo) { slot = i; break; }
        if (s_last[i].info == 0 && freeSlot == 0) freeSlot = i;
    }
    if (slot >= 0 &&
        fabsf(s_last[slot].dir.x - dir.x) < 1e-5f &&
        fabsf(s_last[slot].dir.y - dir.y) < 1e-5f &&
        fabsf(s_last[slot].dir.z - dir.z) < 1e-5f) {
        // Only skip when the live fields still hold our value: the engine
        // rewrites both every frame, and skipping on "we wrote this once"
        // would leave the game's own ray in place.
        Vector3 live = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoRayDirection);
        if (fabsf(live.x - dir.x) < 1e-4f &&
            fabsf(live.y - dir.y) < 1e-4f &&
            fabsf(live.z - dir.z) < 1e-4f) {
            return true;
        }
    }
    // Write the dir the engine rebuilds the ray from AND the ray itself. With
    // only 0x40 written, the engine's per-frame recompute of 0x40 from 0x34
    // overwrites our value before the shot samples it - that is the race this
    // feature used to lose. Keeping the pair identical makes the recompute a
    // no-op for our value.
    WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                       aimingInfo + GameOffsets::HitInfoDir, dir);
    bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                                 aimingInfo + GameOffsets::HitInfoRayDirection, dir);
    {
        static uint64_t sVecLogMs = 0;
        uint64_t nowVec = NowMs();
        if (nowVec - sVecLogMs >= 5000) {
            sVecLogMs = nowVec;
            Vector3 v28 = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoVec28);
            Vector3 v34 = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoDir);
            Vector3 v40 = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoRayDirection);
            Vector3 v4c = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoStartPosition);
            AimQuat qLive = ReadAddr<AimQuat>(localPawn + GameOffsets::PlayerAimRotation);
            AimQuat qWrote = QuatLookRotation(dir);
            log_user("[SILENT] vec 28=(%.2f,%.2f,%.2f) 34=(%.2f,%.2f,%.2f) "
                     "40=(%.2f,%.2f,%.2f) 4c=(%.2f,%.2f,%.2f) "
                     "q=(%.3f,%.3f,%.3f,%.3f) qw=(%.3f,%.3f,%.3f,%.3f)\n",
                     (double)v28.x, (double)v28.y, (double)v28.z,
                     (double)v34.x, (double)v34.y, (double)v34.z,
                     (double)v40.x, (double)v40.y, (double)v40.z,
                     (double)v4c.x, (double)v4c.y, (double)v4c.z,
                     (double)qLive.x, (double)qLive.y, (double)qLive.z, (double)qLive.w,
                     (double)qWrote.x, (double)qWrote.y, (double)qWrote.z, (double)qWrote.w);
        }
    }
    if (ok) {
        int target = (slot >= 0) ? slot : freeSlot;
        s_last[target].info = aimingInfo;
        s_last[target].dir = dir;
    }
    if (kWriteScatter)
        WriteAddr<float>(RemoteWriteDomain::Feature,
                         aimingInfo + GameOffsets::HitInfoScatter, 0.0f);
    if (ok) g_lastOkWriteMs = NowMs();
    else g_failWrite.fetch_add(1, std::memory_order_relaxed);
    return ok;
}

static uint64_t g_infoOffset = 0;
static Vector3 g_slotStart[2] = {};
static uint64_t g_slotChangeMs[2] = {0, 0};
static uint64_t g_lastProbeLogMs = 0;

static inline float VecLen(const Vector3& v) {
    return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
}

// 1.135.1 dump: Player.get_LastAimingInfoFromWeapon reads 0xF18 (primary) and
// get_LastAuxAimingInfoFromWeapon reads 0xF20 (aux). The engine fires from the
// primary, so it wins whenever it is usable; the aux is a fallback only. A
// "most recently touched" heuristic latched onto a frozen slot (0xBB8, the
// HitObjectInfo copy) mid-match and silent aim died - never do that again.
static inline uint64_t ResolveAimInfo(uint64_t localPawn) {
    constexpr int kSlots = GameOffsets::PlayerAimInfoSlotCount;
    static int sChosen = 0;

    uint64_t now = NowMs();
    uint64_t info[kSlots] = {};
    bool usable[kSlots] = {};
    for (int i = 0; i < kSlots; i++) {
        info[i] = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!validPtr(info[i])) continue;
        Vector3 st = ReadAddr<Vector3>(info[i] + GameOffsets::HitInfoStartPosition);
        if (!validVec(st) || VecLen(st) <= 1.0f) continue;
        usable[i] = true;
    }

    int chosen = -1;
    for (int i = 0; i < kSlots; i++) {
        if (usable[i]) {
            chosen = i;
            break;
        }
    }
    if (chosen < 0) {
        if (now - g_lastProbeLogMs > 15000) {
            g_lastProbeLogMs = now;
            log_user("[SILENT] no usable aim-info slot among %d offsets\n", kSlots);
        }
        return 0;
    }

    bool switched = (sChosen != chosen);
    sChosen = chosen;
    if (now - g_lastProbeLogMs > (switched ? 3000 : 20000)) {
        g_lastProbeLogMs = now;
        log_user("[SILENT] info off=0x%llx ptr=0x%llx slot=%d%s\n",
                 (unsigned long long)GameOffsets::PlayerAimInfoSlots[chosen],
                 (unsigned long long)info[chosen], chosen,
                 switched ? " (switched)" : "");
    }
    return info[chosen];
}


static inline int ForceWrite(uint64_t localPawn, const Vector3& targetPos,
                             const Vector3& targetVel, const Vector3& localVel,
                             float bulletSpeed) {
    if (!validPtr(localPawn) || !validVec(targetPos)) return 0;
    // The aim-info objects come from an ObjectPool, so a cached pointer can be
    // recycled for another weapon or player. Re-read the pointer from the slot
    // that was chosen last time and only fall back to a full probe when that
    // slot went away.
    static int sSlot = -1;
    uint64_t info = 0;
    if (sSlot >= 0 && sSlot < GameOffsets::PlayerAimInfoSlotCount)
        info = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[sSlot]);
    if (!validPtr(info)) {
        info = ResolveAimInfo(localPawn);
        sSlot = -1;
        for (int i = 0; i < GameOffsets::PlayerAimInfoSlotCount; i++) {
            if (ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]) == info) {
                sSlot = i;
                break;
            }
        }
    }
    if (!validPtr(info)) return 0;
    g_aimPtr.store(info, std::memory_order_release);
    return WriteSilentDir(localPawn, info, targetPos, targetVel, localVel, bulletSpeed) ? 1 : 0;
}

static void Worker() {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    const uint64_t localGen = g_matchGen.load(std::memory_order_acquire);
    while (true) {
        if (g_matchGen.load(std::memory_order_acquire) != localGen) {
            g_started.store(false, std::memory_order_release);
            g_firingUntilMs.store(0, std::memory_order_release);
            return;
        }
        if (!g_hasData.load(std::memory_order_acquire)) {
            // Never spin: an idle worker used to burn a full core and made
            // every touch in the app lag.
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
            uint64_t last = g_lastActivityMs.load(std::memory_order_acquire);
            if (last != 0 && NowMs() - last > 1500) {
                g_started.store(false, std::memory_order_release);
                return;
            }
            continue;
        }
        if (NowMs() - g_lastActivityMs.load(std::memory_order_acquire) > kHeartbeatMs) {
            g_hasData.store(false, std::memory_order_release);
            continue;
        }
        Snapshot snap;
        { std::lock_guard<std::mutex> lk(g_lock); snap = g_snap; }
        if (!validPtr(snap.localPawn) || !validVec(snap.rawPos)) {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
            continue;
        }
        auto refresh = [&]() { std::lock_guard<std::mutex> lk(g_lock); snap = g_snap; };
        auto extrapolate = [&](Vector3& out) {
            uint64_t now = NowMs();
            float dt = (now > snap.timeMs) ? (float)(now - snap.timeMs) / 1000.0f : 0.0f;
            if (dt > 0.20f) dt = 0.20f;
            out.x = snap.rawPos.x + snap.vel.x * dt;
            out.y = snap.rawPos.y + snap.vel.y * dt;
            out.z = snap.rawPos.z + snap.vel.z * dt;
        };
        const bool fireWindow = NowMs() < g_firingUntilMs.load(std::memory_order_acquire);
        // The fire flags on 1.135.1 toggle per frame, so a window built from them
        // opens and closes at random and the writer idles exactly when a bullet
        // is sampled. While a target is held the ray is refreshed on a steady
        // clock instead: 6 ms during the fire window, 8 ms while armed. Cost is
        // ~125-165 writes/s, one shot per write, no burst.
        const bool armed = g_preArm.load(std::memory_order_acquire);
        static uint64_t sBoneMs = 0;
        // Code patching is disabled: writing a file-backed __text page through
        // the shared-object transport aborts the vnode pager and the game dies
        // with SIGBUS in the same 16K page (BUG-223).
        if (false) SilentAimHookEnsureInstalled();
        if (fireWindow) {
            // fix215 behaviour (the build that redirected best): a tight rewrite
            // loop while the window is open, so the engine's own per-frame
            // recompute of the ray never survives into a shot. Bounded to 2 ms
            // per pass with a 1 ms rest, and cut short by the CPU guard, so the
            // burn stays far under the watchdog that killed the old 64-round
            // zero-sleep loop.
            uint64_t burstStart = NowMs();
            while (NowMs() < g_firingUntilMs.load(std::memory_order_acquire) &&
                   NowMs() - burstStart < 2) {
                refresh();
                if (snap.headPct < 100 && validPtr(snap.enemy) &&
                    NowMs() - sBoneMs >= 50) {
                    sBoneMs = NowMs();
                    int m = PickAimMode(snap.posMode, snap.headPct);
                    Vector3 b = ResolveAimBone(snap.enemy, m);
                    if (validVec(b) && looksLikeWorldPos(b)) {
                        std::lock_guard<std::mutex> lk(g_lock);
                        g_snap.rawPos = b;
                        snap.rawPos = b;
                    }
                }
                Vector3 cur;
                extrapolate(cur);
                if (!validPtr(snap.localPawn) || !validVec(cur)) break;
                ForceWrite(snap.localPawn, cur, snap.vel, snap.localVel, snap.bulletSpeed);
                if (FeatureCpuThrottled()) break;
            }
            std::this_thread::sleep_for(std::chrono::milliseconds(
                FeatureCpuThrottled() ? 14 : 1));
        } else if (armed) {
            refresh();
            if (snap.headPct < 100 && validPtr(snap.enemy) && NowMs() - sBoneMs >= 50) {
                sBoneMs = NowMs();
                int m = PickAimMode(snap.posMode, snap.headPct);
                Vector3 b = ResolveAimBone(snap.enemy, m);
                if (validVec(b) && looksLikeWorldPos(b)) {
                    std::lock_guard<std::mutex> lk(g_lock);
                    g_snap.rawPos = b;
                    snap.rawPos = b;
                }
            }
            Vector3 cur;
            extrapolate(cur);
            if (validPtr(snap.localPawn) && validVec(cur))
                ForceWrite(snap.localPawn, cur, snap.vel, snap.localVel, snap.bulletSpeed);
            std::this_thread::sleep_for(std::chrono::milliseconds(
                FeatureCpuThrottled() ? 14 : 8));
        } else {
            // Disarmed: no writes at all (divergence-at-rest).
            std::this_thread::sleep_for(std::chrono::milliseconds(2));
        }
    }
}

} // namespace donor_silent

bool SilentAimDonorWindowOpen(void) {
    return donor_silent::NowMs() <
           donor_silent::g_firingUntilMs.load(std::memory_order_acquire);
}

void SilentAimDonorReset(void) {
    using namespace donor_silent;
    g_hasData.store(false, std::memory_order_release);
    g_firingUntilMs.store(0, std::memory_order_release);
    g_preArm.store(false, std::memory_order_release);
    g_matchGen.fetch_add(1, std::memory_order_acq_rel);
    std::lock_guard<std::mutex> lk(g_lock);
    g_snap = Snapshot{};
    g_aimPtr.store(0, std::memory_order_release);
    g_lastMatch = 0;
    g_fr = FireRateTracker{};
    g_boneTrack = BoneTracker{};
    g_started.store(false, std::memory_order_release);
}


void SilentAimDonorRun(uint64_t target, uint64_t localPawn, int posMode,
                       bool firing, uint64_t match, int headshotPercent,
                       bool boneRandom, bool triggerOk) {
    using namespace donor_silent;
    (void)boneRandom;
    g_silentFiring.store(firing, std::memory_order_relaxed);
    if (!validPtr(match) || !validPtr(target) || !validPtr(localPawn)) {
        SilentAimDonorReset();
        return;
    }
    if (match != g_lastMatch) {
        SilentAimDonorReset();
        g_lastMatch = match;
        g_matchGen.fetch_add(1, std::memory_order_acq_rel);
        return;
    }
    bool targetOk = true;
    if (IsPlayerKnockedDown(target)) targetOk = false;
    // OB56 has no Player death byte at 0x7C (0x88 is Material[], 0x90 a
    // bool), and get_IsReallyDead reads an obfuscated bool at 0xB04 that is
    // also 0 in states that are not death. Recycle + knockdown cover the
    // spectating case without a false positive.
    Vector3 rawBone{};
    int boneMode = posMode;
    if (targetOk) {
        boneMode = PickAimMode(posMode, headshotPercent);
        rawBone = ResolveAimBone(target, boneMode);
        if (!validVec(rawBone) || !looksLikeWorldPos(rawBone)) targetOk = false;
    }
    static std::atomic<uint64_t> s_lastVisibleMs{0};
    const uint64_t nowForLos = NowMs();
    // Bone presence is not visibility: a pawn behind a wall still has a head
    // node, so that clause disabled the gate entirely.
    bool visible = IsTargetVisible(target);
    if (!visible) visible = IsPlayerAvatarRendered(target);
    if (targetOk && visible) {
        s_lastVisibleMs.store(nowForLos, std::memory_order_release);
    } else if (targetOk &&
               nowForLos - s_lastVisibleMs.load(std::memory_order_acquire) > kLosGraceMs) {
        targetOk = false;
    }
    if (!targetOk) {
        if (NowMs() - g_lastActivityMs.load(std::memory_order_acquire) > kGraceMs)
            g_hasData.store(false, std::memory_order_release);
        return;
    }
    Vector3 physVel{};
    if (!GetWorldVelocity(target, physVel)) {
        physVel = {};
    } else {
        float vXZ = sqrtf(physVel.x * physVel.x + physVel.z * physVel.z);
        if (vXZ > kMaxVelXZ) {
            float inv = kMaxVelXZ / vXZ;
            physVel.x *= inv;
            physVel.z *= inv;
        }
        if (fabsf(physVel.y) > kMaxVelY)
            physVel.y = (physVel.y > 0 ? 1.f : -1.f) * kMaxVelY;
    }
    Vector3 rawHead = BonePos(target, GameOffsets::PlayerHeadNode);
    Vector3 boneVel{};
    if (validVec(rawHead)) boneVel = UpdateBoneVelocity(target, rawHead);
    Vector3 vel = FuseVelocity(physVel, boneVel);
    Vector3 localVel{};
    if (!GetWorldVelocity(localPawn, localVel)) localVel = {};
    uint64_t nowMs = NowMs();
    {
        std::lock_guard<std::mutex> lk(g_lock);
        g_snap.rawPos = rawBone;
        g_snap.vel = vel;
        g_snap.localVel = localVel;
        g_snap.bulletSpeed = kBulletSpeed;
        g_snap.timeMs = nowMs;
        g_snap.localPawn = localPawn;
        g_snap.enemy = target;
        g_snap.posMode = posMode;
        g_snap.headPct = headshotPercent;
    }
    {
        uint64_t info = ResolveAimInfo(localPawn);
        if (validPtr(info)) g_aimPtr.store(info, std::memory_order_release);
    }
    g_lastActivityMs.store(nowMs, std::memory_order_release);
    g_hasData.store(true, std::memory_order_release);
    bool rawFiring = IsLocalFiring(localPawn);
    bool preFiring = IsPreparingAttack(localPawn);
    // PlayerUGCStartFiring latches at 1 for a whole weapon session on 1.135.1
    // (device log: fire=1 on every sample for 60 s), so its LEVEL cannot gate
    // the writer. The caller's shot clock plus a rising edge are the firing
    // verdict; the level only feeds the cadence estimator.
    static bool sRawFirePrev = false;
    bool fireEdge = rawFiring && !sRawFirePrev;
    sRawFirePrev = rawFiring;
    bool firingNow = triggerOk && (firing || fireEdge || preFiring);
    uint64_t windowMs = FireWindowEstimate(firing || rawFiring);
    if (preFiring && triggerOk) windowMs += kPreFireBoostMs;
    g_preArm.store(triggerOk && validPtr(target), std::memory_order_release);
    if (firingNow) {
        uint64_t until = nowMs + windowMs;
        uint64_t cur = g_firingUntilMs.load(std::memory_order_relaxed);
        if (until > cur) g_firingUntilMs.store(until, std::memory_order_release);
    }
    if (!g_started.exchange(true, std::memory_order_acq_rel))
        std::thread(Worker).detach();
    // The worker paces the real writes; the caller only needs to seed the value
    // so a shot that lands before the worker's next 4 ms slot still sees it.
    const int bursts = firingNow ? 8 : 0;
    for (int burst = 0; burst < bursts; burst++) {
        if ((burst & 3) == 0) {
            boneMode = PickAimMode(posMode, headshotPercent);
            Vector3 liveBone = ResolveAimBone(target, boneMode);
            if (validVec(liveBone) && looksLikeWorldPos(liveBone)) {
                Vector3 liveVel{};
                if (!GetWorldVelocity(target, liveVel)) liveVel = vel;
                Vector3 liveLocalVel{};
                if (!GetWorldVelocity(localPawn, liveLocalVel)) liveLocalVel = localVel;
                {
                    std::lock_guard<std::mutex> lk(g_lock);
                    g_snap.rawPos = liveBone;
                    g_snap.vel = liveVel;
                    g_snap.localVel = liveLocalVel;
                    g_snap.timeMs = NowMs();
                }
                rawBone = liveBone;
                vel = liveVel;
                localVel = liveLocalVel;
            }
        }
        int w = ForceWrite(localPawn, rawBone, vel, localVel, kBulletSpeed);
        g_writes.fetch_add(w, std::memory_order_relaxed);
        if (w == 0) g_fails.fetch_add(1, std::memory_order_relaxed);
    }

    static uint64_t sLogMs = 0;
    if (nowMs - sLogMs >= 2000) {
        sLogMs = nowMs;
        Vector3 start = ReadAddr<Vector3>(g_aimPtr.load(std::memory_order_relaxed) +
                                          GameOffsets::HitInfoStartPosition);
        log_user("[SILENT] donor target=0x%llx pos=%d start=(%.2f,%.2f,%.2f) "
                 "aim=(%.2f,%.2f,%.2f) vel=(%.2f,%.2f,%.2f) hpct=%d writes=%llu fails=%llu fire=%d "
                 "trig=%d why(start=%d gate=%d write=%d)\n",
                 (unsigned long long)target, boneMode,
                 start.x, start.y, start.z,
                 rawBone.x, rawBone.y, rawBone.z,
                 vel.x, vel.y, vel.z,
                 headshotPercent,
                 (unsigned long long)g_writes.load(std::memory_order_relaxed),
                 (unsigned long long)g_fails.load(std::memory_order_relaxed),
                 firingNow ? 1 : 0,
                 triggerOk ? 1 : 0,
                 g_failStart.load(std::memory_order_relaxed),
                 g_failGate.load(std::memory_order_relaxed),
                 g_failWrite.load(std::memory_order_relaxed));
    }
}
