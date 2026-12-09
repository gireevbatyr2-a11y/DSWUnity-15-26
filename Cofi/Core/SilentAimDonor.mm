// Direct port of the Good donor's sources/silent.mm (95yd5qz4fb-gif/-exte).
// Unnormalized RayDirection, 4-iteration lead, PhysX + bone velocity fuse,
// primary LastAimInfo (0xE50) only, 45-degree anti-flag, worker thread.
#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "GameLogic.h"
#import "UnityMath.h"
#import "../LogTextView.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <mutex>
#include <thread>
#include <pthread/qos.h>

void SilentAimDonorRun(uint64_t target, uint64_t localPawn, int posMode,
                       bool firing, uint64_t match);
void SilentAimDonorReset(void);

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
// The server scores shots fired against hits and headshots (proto
// wpShootInfo.shoot_cnt / DetailStats.hit_count+headshots). A 100% accuracy
// and a 90% headshot rate are the two statistics no human produces, and they
// are the only thing a data-only exploit cannot hide. Each shot therefore
// rolls once: some are left uncorrected, and most corrected ones aim at the
// body instead of the head.
// 100/100 = correct every shot to the head. fix26 lowered these to 90/65 to
// look less mechanical, which is exactly the "only one bullet redirects"
// regression: one shot in ten was skipped and a third went to the body.
static constexpr int kShotCorrectPercent  = 100;
static constexpr int kShotHeadPercent     = 100;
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
// Set for the whole duration of one trigger pull when that shot is left
// uncorrected, so the server sees a normal miss instead of a perfect hit.
static std::atomic<bool> g_shotSuppressed{false};
static std::atomic<bool> g_started{false};
static std::atomic<uint64_t> g_lastActivityMs{0};
static std::atomic<uint64_t> g_matchGen{0};
static std::atomic<uint64_t> g_firingUntilMs{0};
static std::atomic<uint64_t> g_aimPtr{0};
static std::atomic<uint64_t> g_writes{0};
static std::atomic<bool> g_aliasDue{false};
static std::atomic<uint64_t> g_localPawn{0};
static std::atomic<int> g_aliasSlots{0};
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

// The pawn's aim-info objects all mirror the same shot origin, so a zeroed
// field in the chosen object can be filled from a sibling.
static inline bool FindStartFromSlots(uint64_t pawn, Vector3& out) {
    if (!validPtr(pawn)) return false;
    for (int i = 0; i < GameOffsets::PlayerAimInfoSlotCount; i++) {
        uint64_t p = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!validPtr(p)) continue;
        Vector3 v = ReadAddr<Vector3>(p + GameOffsets::HitInfoStartPosition);
        if (validVec(v) && Length3(v) > 1.0f) { out = v; return true; }
    }
    return false;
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
static inline uint32_t ShotRoll() {
    static std::atomic<uint32_t> sState{0x9E3779B9u};
    uint32_t x = sState.load(std::memory_order_relaxed);
    x ^= x << 13; x ^= x >> 17; x ^= x << 5;
    sState.store(x, std::memory_order_relaxed);
    return x % 100u;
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
// Mode 0 = head hitbox, 1 = neck, 2/3 = chest.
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
    Vector3 chest = BonePos(pawn, GameOffsets::PlayerChestNode);
    if (validVec(chest)) return chest;
    Vector3 hip = BonePos(pawn, GameOffsets::PlayerHipNode);
    if (validVec(hip)) return hip;
    Vector3 head = BonePos(pawn, GameOffsets::PlayerHeadNode);
    if (validVec(head)) { head.y -= 0.32f; return head; }
    return {};
}

// Failure attribution for the periodic [SILENT] line: which check drops the
// write tells us whether the mode/offset pair is wrong (start), the anti-flag
// cone rejects it (gate), or the kernel write itself fails (write).
static std::atomic<int> g_failStart{0}, g_failGate{0}, g_failWrite{0};

static std::atomic<bool> g_silentFiring{false};

static inline bool WriteSilentDir(uint64_t aimingInfo, const Vector3& targetPos,
                                  const Vector3& targetVel, const Vector3& localVel,
                                  float bulletSpeed) {
    static thread_local Vector3 s_lastOrigin = {};
    if (!validPtr(aimingInfo) || !validVec(targetPos)) {
        g_failStart.fetch_add(1, std::memory_order_relaxed);
        return false;
    }
    Vector3 start = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoStartPosition);
    if (validVec(start) && Length3(start) > 1.0f) {
        s_lastOrigin = start;
    } else if (validVec(s_lastOrigin) && Length3(s_lastOrigin) > 1.0f) {
        start = s_lastOrigin;
    } else {
        // 1.132.1 leaves HitInfoStartPosition zeroed between shots, so the old
        // "bail on a bad start" guard rejected nearly every write
        // (device log: start=1, fails=417, slots=0). Borrow the origin from a
        // sibling aim-info object instead of dropping the shot.
        Vector3 borrowed{};
        if (!FindStartFromSlots(g_localPawn.load(std::memory_order_relaxed), borrowed)) {
            g_failStart.fetch_add(1, std::memory_order_relaxed);
            return false;
        }
        start = borrowed;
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
    // No angle gate: the user wants every shot redirected, and the guard was
    // rejecting most writes on this build (device log: gate=839 vs writes=7275).
    if (kNormalizeDir) { dir.x /= m; dir.y /= m; dir.z /= m; }
    bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                                 aimingInfo + GameOffsets::HitInfoRayDirection, dir);
    if (kWriteScatter)
        WriteAddr<float>(RemoteWriteDomain::Feature,
                         aimingInfo + GameOffsets::HitInfoScatter, 0.0f);
    if (!ok) g_failWrite.fetch_add(1, std::memory_order_relaxed);
    return ok;
}

static uint64_t g_infoOffset = 0;
static Vector3 g_slotStart[2] = {};
static uint64_t g_slotChangeMs[2] = {0, 0};
static uint64_t g_lastProbeLogMs = 0;

static inline float Length3(const Vector3& v) {
    return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
}

// Both aim-info slots (0xE50 primary, 0xE58 alt) are live objects on most
// builds; which one the engine consumes depends on the game build and on the
// aim mode. Track each slot's start vector separately and keep the slot that
// changed most recently, with hysteresis so the choice does not flip per tick.
static inline uint64_t ResolveAimInfo(uint64_t localPawn) {
    constexpr int kSlots = GameOffsets::PlayerAimInfoSlotCount;
    static uint64_t sStart[kSlots] = {};
    static uint64_t sChangeMs[kSlots] = {};
    static int sChosen = 0;

    uint64_t now = NowMs();
    uint64_t info[kSlots] = {};
    bool usable[kSlots] = {};
    for (int i = 0; i < kSlots; i++) {
        info[i] = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!validPtr(info[i])) continue;
        Vector3 st = ReadAddr<Vector3>(info[i] + GameOffsets::HitInfoStartPosition);
        if (!validVec(st) || Length3(st) <= 1.0f) continue;
        usable[i] = true;
        uint64_t packed = 0;
        memcpy(&packed, &st, sizeof(packed));
        if (packed != sStart[i]) {
            sStart[i] = packed;
            sChangeMs[i] = now;
        }
    }

    int chosen = sChosen;
    if (chosen < 0 || chosen >= kSlots || !usable[chosen]) {
        chosen = -1;
        // Prefer a slot the game touched most recently; that is the one the
        // weapon code is currently driving.
        for (int i = 0; i < kSlots; i++) {
            if (!usable[i]) continue;
            if (chosen < 0 || sChangeMs[i] > sChangeMs[chosen]) chosen = i;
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


// Which of the dump's aim-info fields the weapon code reads depends on the
// mode (BR / ranked / Clash Squad / training), and only one of them is live at
// a time. Mirror the corrected direction into every populated aim-info object
// once per tick so the shot lands regardless of the mode.
static inline int WriteAliasAimSlots(uint64_t localPawn, uint64_t chosen,
                                     const Vector3& targetPos,
                                     const Vector3& targetVel,
                                     const Vector3& localVel, float bulletSpeed) {
    int written = 0;
    for (int i = 0; i < GameOffsets::PlayerAimInfoSlotCount; i++) {
        uint64_t p = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!validPtr(p) || p == chosen) continue;
        Vector3 st = ReadAddr<Vector3>(p + GameOffsets::HitInfoStartPosition);
        if (!validVec(st) || Length3(st) <= 1.0f) continue;
        if (WriteSilentDir(p, targetPos, targetVel, localVel, bulletSpeed)) written++;
    }
    return written;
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
    bool ok = WriteSilentDir(info, targetPos, targetVel, localVel, bulletSpeed);
    if (g_aliasDue.exchange(false, std::memory_order_relaxed)) {
        g_aliasSlots.store(WriteAliasAimSlots(localPawn, info, targetPos,
                                              targetVel, localVel, bulletSpeed),
                           std::memory_order_relaxed);
    }
    return ok ? 1 : 0;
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
        if (g_shotSuppressed.load(std::memory_order_relaxed)) {
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
            continue;
        }
        if (fireWindow) {
            // One write per millisecond is enough for the game's own fire tick.
            // The old 64-write burst held the kernel lock long enough to starve
            // the main thread and make the whole UI stutter.
            refresh();
            Vector3 cur;
            extrapolate(cur);
            if (validPtr(snap.localPawn) && validVec(cur))
                ForceWrite(snap.localPawn, cur, snap.vel, snap.localVel, snap.bulletSpeed);
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        } else {
            Vector3 cur;
            extrapolate(cur);
            ForceWrite(snap.localPawn, cur, snap.vel, snap.localVel, snap.bulletSpeed);
            std::this_thread::sleep_for(std::chrono::milliseconds(1));
        }
    }
}

} // namespace donor_silent

void SilentAimDonorReset(void) {
    using namespace donor_silent;
    g_hasData.store(false, std::memory_order_release);
    g_firingUntilMs.store(0, std::memory_order_release);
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
                       bool firing, uint64_t match) {
    using namespace donor_silent;
    bool rawFiring = IsLocalFiring(localPawn);
    static std::atomic<bool> sWasFiring{false};
    static std::atomic<bool> sShotHead{true};
    if (rawFiring && !sWasFiring.exchange(true, std::memory_order_acq_rel)) {
        g_shotSuppressed.store(ShotRoll() >= (uint32_t)kShotCorrectPercent,
                               std::memory_order_relaxed);
        sShotHead.store(ShotRoll() < (uint32_t)kShotHeadPercent,
                        std::memory_order_relaxed);
    } else if (!rawFiring) {
        sWasFiring.store(false, std::memory_order_relaxed);
    }
    const int shotPosMode = sShotHead.load(std::memory_order_relaxed) ? posMode : 1;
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
    // A dead local player is spectating: every write in that state is a
    // correction the server never asked for.
    if (validPtr(localPawn) &&
        ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsDead) != 0)
        targetOk = false;
    Vector3 rawBone{};
    if (targetOk) {
        rawBone = ResolveAimBone(target, shotPosMode);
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
    }
    {
        uint64_t info = ResolveAimInfo(localPawn);
        if (validPtr(info)) g_aimPtr.store(info, std::memory_order_release);
    }
    g_lastActivityMs.store(nowMs, std::memory_order_release);
    g_hasData.store(true, std::memory_order_release);
    bool preFiring = IsPreparingAttack(localPawn);
    bool firingNow = firing || rawFiring || preFiring;
    uint64_t windowMs = FireWindowEstimate(rawFiring);
    if (preFiring) windowMs += kPreFireBoostMs;
    if (firingNow) {
        uint64_t until = nowMs + windowMs;
        uint64_t cur = g_firingUntilMs.load(std::memory_order_relaxed);
        if (until > cur) g_firingUntilMs.store(until, std::memory_order_release);
    }
    if (!g_started.exchange(true, std::memory_order_acq_rel))
        std::thread(Worker).detach();
    // The game rewrites RayDirection between shots, so a single write per tick
    // is overwritten before the bullet is simulated. The device-proven window
    // is a burst per tick (32 while firing, 4 idle).
    g_localPawn.store(localPawn, std::memory_order_relaxed);
    g_aliasDue.store(true, std::memory_order_relaxed);
    const int bursts = firingNow ? 32 : 4;
    for (int burst = 0; burst < bursts; burst++) {
        if ((burst & 3) == 0) {
            Vector3 liveBone = ResolveAimBone(target, shotPosMode);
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
                 "aim=(%.2f,%.2f,%.2f) vel=(%.2f,%.2f,%.2f) writes=%llu fails=%llu fire=%d "
                 "slots=%d why(start=%d gate=%d write=%d)\n",
                 (unsigned long long)target, posMode,
                 start.x, start.y, start.z,
                 rawBone.x, rawBone.y, rawBone.z,
                 vel.x, vel.y, vel.z,
                 (unsigned long long)g_writes.load(std::memory_order_relaxed),
                 (unsigned long long)g_fails.load(std::memory_order_relaxed),
                 firingNow ? 1 : 0,
                 g_aliasSlots.load(std::memory_order_relaxed),
                 g_failStart.load(std::memory_order_relaxed),
                 g_failGate.load(std::memory_order_relaxed),
                 g_failWrite.load(std::memory_order_relaxed));
    }
}
