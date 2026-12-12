//
//  MagnetTarget.mm
//  BlackSword — aim-info lock engine (the "real damage" magnet)
//
//  Ground truth (both dumps, iOS ob55 + Android ob55):
//    class CGKJLKPMGDJ : ObjectPoolCallbackBase        TypeDefIndex 34207
//      0x28 Vector3 start        (mirror)
//      0x34 Vector3 dir          (engine copy — the game recomputes 0x40 from it)
//      0x40 Vector3 ray          <-- what the shot is resolved from
//      0x4C Vector3 impact/start <-- what the shot originates from
//      0x58 int
//      0x5C float scatter
//      0x60 int
//      0x64 LKOOALMKJND zone  { Default=0, Head=1, Body=2 }
//
//    Player holds the live handle at 0xE50 / 0xE58 / 0x16C0 / 0x1840 / 0x1BA0
//    (pooled object — the pointer is swapped by the engine, so it is re-read
//     from the slot on every write, exactly like SilentAimDonor does).
//
//  Nothing here touches enemy Transforms or the camera: those are local-only
//  and that is precisely why the donor's magnet/undercam now returns fake
//  damage.
//

#import "MagnetTarget.h"

#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "UnityMath.h"
#import "Quaternion.h"
#import "../LogTextView.h"

#include <atomic>
#include <cmath>
#include <chrono>
#include <cstdarg>
#include <cstring>

namespace {

constexpr uint64_t kHitInfoStart      = GameOffsets::HitInfoStartPosition;      // 0x4C
constexpr uint64_t kHitInfoRay        = GameOffsets::HitInfoRayDirection;       // 0x40
constexpr uint64_t kHitInfoStartAlt   = GameOffsets::HitInfoStartPositionAlt;   // 0x28
constexpr uint64_t kHitInfoDirAlt     = GameOffsets::HitInfoRayDirectionAlt;    // 0x34
constexpr uint64_t kHitInfoScatter    = GameOffsets::HitInfoScatter;            // 0x5C
constexpr uint64_t kHitInfoZone       = 0x64ULL;   // LKOOALMKJND
constexpr int32_t  kZoneHead          = 1;
constexpr int32_t  kZoneBody          = 2;

static std::atomic<bool>     g_enabled{false};
static std::atomic<bool>     g_syncAim{false};
static std::atomic<bool>     g_rangeGate{true};

static uint64_t g_zoneAimInfo = 0;      // object whose zone we modified
static int32_t  g_zonePrevious = 0;
static bool     g_zoneSaved = false;
static uint64_t g_lastLogMs = 0;
static uint64_t g_lastTarget = 0;

static inline uint64_t NowMs() {
    using namespace std::chrono;
    return (uint64_t)duration_cast<milliseconds>(
        steady_clock::now().time_since_epoch()).count();
}

static inline bool ValidPtr(uint64_t p) {
    return p >= 0x100000000ULL && p < 0x1600000000ULL;
}

static inline bool ValidVec(const Vector3 &v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z) &&
           !(v.x == 0.0f && v.y == 0.0f && v.z == 0.0f);
}

static inline Vector3 Sub(const Vector3 &a, const Vector3 &b) {
    Vector3 r;
    r.x = a.x - b.x;
    r.y = a.y - b.y;
    r.z = a.z - b.z;
    return r;
}

static inline float Len(const Vector3 &v) {
    return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
}

static void Log(const char *fmt, ...) {
    if (NowMs() - g_lastLogMs < 4000) return;
    g_lastLogMs = NowMs();
    va_list ap;
    va_start(ap, fmt);
    char line[256];
    vsnprintf(line, sizeof(line), fmt, ap);
    va_end(ap);
    log_user("[MAGNET] %s\n", line);
}

// ── aim-info resolution ─────────────────────────────────────────────────────
// The engine's own reader is a single field read on the primary slot; the alt
// slots only cover modes where 0xE50 is null (a pooled object that was
// recycled). Prefer primary, fall back, and always re-read the pointer.
static uint64_t ResolveAimInfo(uint64_t pawn) {
    if (!ValidPtr(pawn)) return 0;

    constexpr int kSlots = GameOffsets::PlayerAimInfoSlotCount;
    uint64_t fallback = 0;

    for (int i = 0; i < kSlots; i++) {
        uint64_t info = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!ValidPtr(info)) continue;

        Vector3 start = ReadAddr<Vector3>(info + kHitInfoStart);
        if (!ValidVec(start)) {
            start = ReadAddr<Vector3>(info + kHitInfoStartAlt);
            if (!ValidVec(start)) continue;
        }
        if (Len(start) <= 1.0f) continue;

        if (i == 0) return info;     // primary slot — that is what the engine uses
        if (fallback == 0) fallback = info;
    }
    return fallback;
}

static Vector3 MuzzleStart(uint64_t info) {
    Vector3 start = ReadAddr<Vector3>(info + kHitInfoStart);
    if (ValidVec(start) && Len(start) > 1.0f) return start;
    start = ReadAddr<Vector3>(info + kHitInfoStartAlt);
    return start;
}

// Same bone layout the silent engine already uses (OB55).
static Vector3 BoneWorld(uint64_t pawn, uint64_t nodeOffset) {
    if (!ValidPtr(pawn)) return Vector3();
    uint64_t bodyPart = ReadAddr<uint64_t>(pawn + nodeOffset);
    if (!ValidPtr(bodyPart)) return Vector3();
    uint64_t node = ReadAddr<uint64_t>(bodyPart + GameOffsets::TransformNodeTransform);
    if (!ValidPtr(node)) return Vector3();
    return getPositionExt(node);
}

static Vector3 ResolveTargetPoint(uint64_t pawn, int posMode) {
    if (!ValidPtr(pawn)) return Vector3();
    if (posMode < 0) posMode = 0;

    switch (posMode) {
        case 0: {
            Vector3 head = BoneWorld(pawn, GameOffsets::PlayerHeadNode);
            if (!ValidVec(head)) return Vector3();
            // Same 3 cm centre bias the silent engine applies to the head box.
            Vector3 chest = BoneWorld(pawn, GameOffsets::PlayerChestNode);
            if (!ValidVec(chest)) { head.y += 0.03f; return head; }
            Vector3 d = Sub(head, chest);
            float m = Len(d);
            if (m < 0.05f) { head.y += 0.03f; return head; }
            const float k = 0.03f / m;
            Vector3 out;
            out.x = head.x + d.x * k;
            out.y = head.y + d.y * k;
            out.z = head.z + d.z * k;
            return out;
        }
        case 1: return BoneWorld(pawn, GameOffsets::PlayerNeckNode);
        default: return BoneWorld(pawn, GameOffsets::PlayerChestNode);
    }
}

static void SaveZone(uint64_t info) {
    if (g_zoneSaved && g_zoneAimInfo == info) return;
    int32_t zone = 0;
    if (_read(info + kHitInfoZone, &zone, sizeof(zone))) {
        g_zonePrevious = zone;
        g_zoneAimInfo = info;
        g_zoneSaved = true;
    }
}

static void RestoreZone(void) {
    if (!g_zoneSaved) return;
    if (ValidPtr(g_zoneAimInfo)) {
        WriteAddr<int32_t>(RemoteWriteDomain::Feature,
                           g_zoneAimInfo + kHitInfoZone, g_zonePrevious);
    }
    g_zoneSaved = false;
    g_zoneAimInfo = 0;
}

// ── the actual shot write ───────────────────────────────────────────────────
static bool WriteLockedShot(uint64_t pawn, uint64_t info, const Vector3 &point,
                            int posMode) {
    Vector3 start = MuzzleStart(info);
    if (!ValidVec(start)) return false;

    Vector3 dir = Sub(point, start);
    float len = Len(dir);
    if (len < 0.05f) return false;

    SaveZone(info);

    // Unnormalized, same convention as the working silent engine: the game
    // treats the vector as a delta from the start point.
    bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature, info + kHitInfoRay, dir);
    WriteAddr<Vector3>(RemoteWriteDomain::Feature, info + kHitInfoDirAlt, dir);
    WriteAddr<Vector3>(RemoteWriteDomain::Feature, info + kHitInfoStartAlt, start);
    WriteAddr<float>(RemoteWriteDomain::Feature, info + kHitInfoScatter, 0.0f);
    WriteAddr<int32_t>(RemoteWriteDomain::Feature, info + kHitInfoZone,
                       posMode == 0 ? kZoneHead : kZoneBody);

    if (g_syncAim.load(std::memory_order_relaxed)) {
        Vector3 n;
        n.x = dir.x / len;
        n.y = dir.y / len;
        n.z = dir.z / len;
        Quaternion q = Quaternion::LookRotation(n, Vector3(0.0f, 1.0f, 0.0f));
        q = Quaternion::Normalized(q);
        WriteAddr<Quaternion>(RemoteWriteDomain::Feature,
                              pawn + GameOffsets::PlayerAimRotation, q);
        WriteAddr<Quaternion>(RemoteWriteDomain::Feature,
                              pawn + GameOffsets::PlayerAimRotationAux, q);
    }
    return ok;
}

} // namespace

// ── public API ──────────────────────────────────────────────────────────────
void MagnetTargetSetEnabled(int enabled) {
    bool on = enabled != 0;
    if (g_enabled.exchange(on) == on) return;
    if (!on) RestoreZone();
    log_user("[MAGNET] %s\n", on ? "ON" : "OFF");
}

int MagnetTargetIsEnabled(void) {
    return g_enabled.load(std::memory_order_relaxed) ? 1 : 0;
}

void MagnetTargetSetSyncAim(int enabled) {
    g_syncAim.store(enabled != 0);
}

int MagnetTargetIsSyncAim(void) {
    return g_syncAim.load(std::memory_order_relaxed) ? 1 : 0;
}

void MagnetTargetSetRangeGate(int enabled) {
    g_rangeGate.store(enabled != 0);
}

int MagnetTargetIsRangeGate(void) {
    return g_rangeGate.load(std::memory_order_relaxed) ? 1 : 0;
}

void MagnetTargetTick(uint64_t localPawn,
                      uint64_t targetPawn,
                      int posMode,
                      int firing,
                      float weaponRange,
                      float weaponFullDamageDistance) {
    if (!g_enabled.load(std::memory_order_relaxed)) return;
    if (!ValidPtr(localPawn) || !ValidPtr(targetPawn)) {
        if (g_lastTarget) { g_lastTarget = 0; }
        return;
    }
    // Only inside the fire window: the engine recomputes the ray right before
    // a shot, so a write outside it is dead weight (and needless traffic).
    if (!firing) return;

    uint64_t info = ResolveAimInfo(localPawn);
    if (!info) { Log("no aim-info slot"); return; }

    Vector3 point = ResolveTargetPoint(targetPawn, posMode);
    if (!ValidVec(point)) { Log("no target point (bone unreadable)"); return; }

    Vector3 start = MuzzleStart(info);
    if (!ValidVec(start)) return;
    float dist = Len(Sub(point, start));

    // Server-side damage falloff. Past full-damage distance the hit still
    // "lands" but for ~0 — that is the fake-damage illusion. Refuse it.
    if (g_rangeGate.load(std::memory_order_relaxed)) {
        float limit = weaponFullDamageDistance;
        if (limit <= 0.0f) limit = weaponRange;
        if (limit > 0.0f && dist > limit) {
            Log("out of full-damage range: %.1fm > %.1fm", dist, limit);
            return;
        }
    }

    if (!WriteLockedShot(localPawn, info, point, posMode))
        Log("write failed (Feature domain disarmed?)");
}

void MagnetTargetReset(void) {
    RestoreZone();
    g_lastTarget = 0;
}
