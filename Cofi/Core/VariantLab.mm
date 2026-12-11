// Variant Lab — every ported implementation of "magnet" and "underkill" in one
// switchable module. Nothing here assumes a "correct" answer: each mode is a
// separate hypothesis about which field the server actually consumes, so the
// damage output can be compared on device, mode by mode.
//
// All offsets below are taken from dump.cs (FreeFire OB55 1.132.1 iOS, build
// dump/ob55 in the project repo), not from the Android offsets:
//   CGKJLKPMGDJ (TypeDefIndex 34207): 0x28 start, 0x34 dir, 0x40 ray,
//       0x4C origin, 0x5C scatter, 0x64 zone {Default=0, Head=1, Body=2},
//       0x74 Vector3 (ONMKMEGMHOL — semantics unverified, experimental)
//   Player: 0x614 aim rotation, 0x628 aux, 0x1A8C current aim rotation,
//       0xE3C/0xE40 pitch clamp, 0x690 FollowCamera, 0x3E8 main camera transform,
//       0x58 root transform, 0x268 PhysicalCCT (+0x17C velocity)
//   FollowCamera: 0x78 RightOffset, 0x7C UpOffset, 0x80 BackOffset, 0x84 FOV,
//       0x90 UpOffsetSurf, 0xA4 m_UpOffset, 0xB8 CameraCollisionOffsetBack
//   Match (JMAGGLCNGIG): 0x148 Dictionary<byte, Player>

#import "VariantLab.h"
#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "GameLogic.h"
#import "UnityMath.h"
#import "../LogTextView.h"

#include <atomic>
#include <cmath>
#include <cstdio>
#include <cstring>
#include <time.h>

extern uint64_t gEspCurrentMatch;

namespace {

// ---------------------------------------------------------------------------
// Dump-only offsets that GameOffsets.h does not carry yet.
// ---------------------------------------------------------------------------
constexpr uint64_t kHitInfoZone          = 0x64;  // LKOOALMKJND
constexpr uint64_t kHitInfoHitPoint      = 0x74;  // Vector3 ONMKMEGMHOL
constexpr uint64_t kFollowCamRightOffset = 0x78;
constexpr uint64_t kFollowCamUpOffset    = 0x7C;
constexpr uint64_t kFollowCamBackOffset  = 0x80;
constexpr uint64_t kFollowCamUpSurf      = 0x90;
constexpr uint64_t kFollowCamRightState  = 0xA0;
constexpr uint64_t kFollowCamUpState     = 0xA4;
constexpr uint64_t kFollowCamCollisionBack = 0xB8;
constexpr uint64_t kEntityRootTransform  = 0x58;   // EntityCachedTransform
constexpr uint64_t kTMatrixSize          = 0x30;   // pos(16) + quat(16) + scale(16)
constexpr uint64_t kPlayerHitFlyInfo     = 0x7F8;  // unused, kept for reference

constexpr int kMaxTargets = 32;
const char *kConfigPath = "/var/mobile/Documents/cofi_lab.txt";

// ---------------------------------------------------------------------------
// Config
// ---------------------------------------------------------------------------
struct LabConfig {
    int magnet = 0;
    int under = 0;
    float depth = 1.8f;     // metres below the target for "from below" modes
    float fov = 90.0f;      // under-mode 1 FOV value
    float bullet = 700.0f;  // m/s, for the predictive variant
    float pullDist = 2.5f;  // metres in front of the camera, visual pull
    float maxDist = 0.0f;   // 0 = no range limit
    bool always = false;    // write even when not firing (diagnostics)
    bool skipKnocked = true;
};

static LabConfig gCfg;
static std::atomic<int> gMagnetMode{0};
static std::atomic<int> gUnderMode{0};
static uint64_t gCfgReadMs = 0;
static uint64_t gStatMs = 0;
static uint64_t gWrites = 0;
static uint64_t gSkips = 0;
static uint64_t gModeAppliedMs = 0;
static bool sWasFiring = false;
static int gAppliedUnderMode = 0;

static const char *kMagnetNames[] = {
    "off",
    "ray->head",
    "ray->chest",
    "ray->head/all-slots",
    "ray->head+aim-align",
    "ray->head+predictive",
    "ray->head+normalized",
    "visual-pull",
    "ray-from-below",
    "dir-only",
    "chest-ray/head-zone",
    "head-ray/body-zone",
    "ray->head+hitpoint",
    "full-rewrite",
    "hitpoint-only",
};
constexpr int kMagnetMax = 14;   // highest implemented magnet mode
constexpr int kUnderMax  = 9;    // highest implemented underkill mode

static const char *kUnderNames[] = {
    "off",
    "camera-fov",
    "pitch-clamp",
    "camera-offset-down",
    "camera-collision-off",
    "aim-pitch-down",
    "ray-from-below",
    "clamp+aim-pitch",
    "camera-under+ray",
    "camera-transform-drop",
};

// ---------------------------------------------------------------------------
// Small helpers
// ---------------------------------------------------------------------------
static inline bool PtrOk(uint64_t p) {
    return p >= 0x100000000ULL && p < 0x1600000000ULL;
}

static inline bool VecOk(const Vector3 &v) {
    if (!isfinite(v.x) || !isfinite(v.y) || !isfinite(v.z)) return false;
    if (v.x == 0.0f && v.y == 0.0f && v.z == 0.0f) return false;
    return fabsf(v.x) < 20000.0f && fabsf(v.y) < 20000.0f && fabsf(v.z) < 20000.0f;
}

static inline float VecLen(const Vector3 &v) {
    return sqrtf(v.x * v.x + v.y * v.y + v.z * v.z);
}

static inline uint64_t LabNowMs(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)(ts.tv_nsec / 1000000ULL);
}

template <typename T>
static inline bool LabWrite(uint64_t addr, const T &value) {
    return WriteAddr<T>(RemoteWriteDomain::Feature, addr, value);
}

// ---------------------------------------------------------------------------
// Original-value tracking (only under-kill modes need it: camera fields are
// persistent and must be restored when the mode changes or the lab is reset).
// ---------------------------------------------------------------------------
struct SavedFloat {
    uint64_t addr;
    float orig;
    bool used;
};
struct SavedQuat {
    uint64_t addr;
    Quaternion orig;
    bool used;
};

static SavedFloat gSavedFloat[16];
static SavedQuat gSavedQuat[4];

static void LabSetFloat(uint64_t addr, float value) {
    if (!PtrOk(addr)) return;
    for (int i = 0; i < 16; i++) {
        if (gSavedFloat[i].used && gSavedFloat[i].addr == addr) {
            LabWrite<float>(addr, value);
            return;
        }
    }
    for (int i = 0; i < 16; i++) {
        if (!gSavedFloat[i].used) {
            gSavedFloat[i].addr = addr;
            gSavedFloat[i].orig = ReadAddr<float>(addr);
            gSavedFloat[i].used = true;
            LabWrite<float>(addr, value);
            return;
        }
    }
}

static void LabSetQuat(uint64_t addr, const Quaternion &value) {
    if (!PtrOk(addr)) return;
    for (int i = 0; i < 4; i++) {
        if (gSavedQuat[i].used && gSavedQuat[i].addr == addr) {
            LabWrite<Quaternion>(addr, value);
            return;
        }
    }
    for (int i = 0; i < 4; i++) {
        if (!gSavedQuat[i].used) {
            gSavedQuat[i].addr = addr;
            gSavedQuat[i].orig = ReadAddr<Quaternion>(addr);
            gSavedQuat[i].used = true;
            LabWrite<Quaternion>(addr, value);
            return;
        }
    }
}

static void LabRestoreSaved(void) {
    for (int i = 0; i < 16; i++) {
        if (!gSavedFloat[i].used) continue;
        LabWrite<float>(gSavedFloat[i].addr, gSavedFloat[i].orig);
        gSavedFloat[i].used = false;
        gSavedFloat[i].addr = 0;
    }
    for (int i = 0; i < 4; i++) {
        if (!gSavedQuat[i].used) continue;
        LabWrite<Quaternion>(gSavedQuat[i].addr, gSavedQuat[i].orig);
        gSavedQuat[i].used = false;
        gSavedQuat[i].addr = 0;
    }
}

// ---------------------------------------------------------------------------
// Config file: /var/mobile/Documents/cofi_lab.txt
//   mag=4          magnet mode
//   under=2        underkill mode
//   depth=1.8      metres below for "from below" modes
//   fov=90         camera FOV for under mode 1
//   bullet=700     bullet speed for the predictive mode
//   pull=2.5       metres in front of the camera for visual pull
//   dist=0         max range (0 = no limit)
//   always=1       write even when not firing
//   knocked=1      skip knocked-down players
// Lines are re-read every second, so modes can be switched in game.
// ---------------------------------------------------------------------------
static void LabReadConfigFile(void) {
    FILE *f = fopen(kConfigPath, "r");
    if (!f) return;
    char line[160];
    while (fgets(line, sizeof(line), f)) {
        char *hash = strchr(line, '#');
        if (hash) *hash = '\0';
        char key[32] = {0};
        float fv = 0.0f;
        if (sscanf(line, " %31[a-zA-Z_] = %f", key, &fv) != 2) continue;
        if (strcmp(key, "mag") == 0) {
            int m = (int)fv;
            if (m < 0) m = 0;
            if (m > kMagnetMax) m = kMagnetMax;
            gMagnetMode.store(m, std::memory_order_relaxed);
        } else if (strcmp(key, "under") == 0) {
            int u = (int)fv;
            if (u < 0) u = 0;
            if (u > kUnderMax) u = kUnderMax;
            gUnderMode.store(u, std::memory_order_relaxed);
        } else if (strcmp(key, "depth") == 0) {
            if (fv > 0.1f && fv < 20.0f) gCfg.depth = fv;
        } else if (strcmp(key, "fov") == 0) {
            if (fv > 1.0f && fv < 179.0f) gCfg.fov = fv;
        } else if (strcmp(key, "bullet") == 0) {
            if (fv > 50.0f && fv < 3000.0f) gCfg.bullet = fv;
        } else if (strcmp(key, "pull") == 0) {
            if (fv > 0.2f && fv < 20.0f) gCfg.pullDist = fv;
        } else if (strcmp(key, "dist") == 0) {
            if (fv >= 0.0f && fv < 5000.0f) gCfg.maxDist = fv;
        } else if (strcmp(key, "always") == 0) {
            gCfg.always = (fv != 0.0f);
        } else if (strcmp(key, "knocked") == 0) {
            gCfg.skipKnocked = (fv != 0.0f);
        }
    }
    fclose(f);
}

static void LabReloadConfig(void) {
    uint64_t now = LabNowMs();
    if (gCfgReadMs != 0 && now - gCfgReadMs < 1000) return;
    gCfgReadMs = now;
    LabReadConfigFile();
}

// ---------------------------------------------------------------------------
// Player / target access
// ---------------------------------------------------------------------------
static Vector3 LabBonePos(uint64_t pawn, uint64_t off) {
    if (!PtrOk(pawn)) return Vector3::zero();
    uint64_t part = ReadAddr<uint64_t>(pawn + off);
    if (!PtrOk(part)) return Vector3::zero();
    uint64_t node = ReadAddr<uint64_t>(part + GameOffsets::TransformNodeTransform);
    if (!PtrOk(node)) return Vector3::zero();
    return getPositionExt(node);
}

static Vector3 LabCameraPos(uint64_t localPawn) {
    if (!PtrOk(localPawn)) return Vector3::zero();
    uint64_t cam = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerMainCameraTransform);
    if (!PtrOk(cam)) return Vector3::zero();
    return getPositionExt(cam);
}

static Vector3 LabVelocity(uint64_t pawn) {
    if (!PtrOk(pawn)) return Vector3::zero();
    uint64_t cct = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerPhysicalCCT);
    if (!PtrOk(cct)) return Vector3::zero();
    Vector3 v = ReadAddr<Vector3>(cct + GameOffsets::PhysicalCCTVelocity);
    if (!isfinite(v.x) || !isfinite(v.y) || !isfinite(v.z)) return Vector3::zero();
    if (fabsf(v.x) > 30.0f || fabsf(v.y) > 30.0f || fabsf(v.z) > 30.0f) return Vector3::zero();
    return v;
}

static bool LabIsFiring(uint64_t localPawn) {
    if (!PtrOk(localPawn)) return false;
    return ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerUGCStartFiring) != 0;
}

struct LabTarget {
    uint64_t pawn;
    Vector3 head;
    Vector3 chest;
    Vector3 hips;
    Vector3 toe;
    float dist;
};

// Dictionary<byte, Player> lives at Match+0x148 (JMAGGLCNGIG); entry layout is
// the 24-byte BytePlayerDictionaryEntry from GameOffsets.h.
static int LabCollect(uint64_t localPawn, uint64_t match, const Vector3 &origin,
                      LabTarget *out, int maxOut) {
    if (!PtrOk(match) || maxOut <= 0) return 0;
    uint64_t dict = ReadAddr<uint64_t>(match + GameOffsets::MatchShortIdToPlayers);
    if (!PtrOk(dict)) return 0;
    uint64_t entries = ReadAddr<uint64_t>(dict + GameOffsets::DictionaryEntries);
    int32_t count = ReadAddr<int32_t>(dict + GameOffsets::DictionaryCount);
    if (!PtrOk(entries) || count <= 0) return 0;
    int32_t arrLen = ReadAddr<int32_t>(entries + GameOffsets::ArrayLength);
    if (arrLen > 0 && count > arrLen) count = arrLen;
    if (count > 200) count = 200;

    uint64_t items = entries + GameOffsets::ArrayItems;
    COW_GamePlay_PlayerID_o localId = ReadPlayerID(localPawn);
    int n = 0;
    for (int i = 0; i < count && n < maxOut; i++) {
        BytePlayerDictionaryEntry e = ReadAddr<BytePlayerDictionaryEntry>(
            items + (uint64_t)i * GameOffsets::BytePlayerEntrySize);
        uint64_t pawn = e.value;
        if (!PtrOk(pawn) || pawn == localPawn) continue;
        if (ReadAddr<uint8_t>(pawn + GameOffsets::PlayerIsDead) != 0) continue;
        if (gCfg.skipKnocked && IsPlayerKnockedDown(pawn)) continue;
        if (PlayerIDIsTeamMate(localId, ReadPlayerID(pawn))) continue;

        Vector3 head = LabBonePos(pawn, GameOffsets::PlayerHeadNode);
        if (!VecOk(head)) continue;
        Vector3 chest = LabBonePos(pawn, GameOffsets::PlayerChestNode);
        if (!VecOk(chest)) chest = head;
        Vector3 hips = LabBonePos(pawn, GameOffsets::PlayerHipNode);
        if (!VecOk(hips)) hips = chest;
        Vector3 toe = LabBonePos(pawn, GameOffsets::PlayerLeftToeNode);
        if (!VecOk(toe)) toe = hips;

        float dist = VecOk(origin) ? VecLen(head - origin) : 0.0f;
        if (gCfg.maxDist > 0.5f && dist > gCfg.maxDist) continue;

        out[n].pawn = pawn;
        out[n].head = head;
        out[n].chest = chest;
        out[n].hips = hips;
        out[n].toe = toe;
        out[n].dist = dist;
        n++;
    }
    return n;
}

static int LabPickTarget(uint64_t localPawn, uint64_t match, const Vector3 &origin,
                         const Vector3 &forward, LabTarget *out) {
    LabTarget list[kMaxTargets] = {};
    int n = LabCollect(localPawn, match, origin, list, kMaxTargets);
    if (n <= 0) return 0;

    int best = -1;
    float bestScore = 1e9f;
    for (int i = 0; i < n; i++) {
        float score = list[i].dist;
        if (VecOk(forward)) {
            Vector3 d = list[i].head - origin;
            float l = VecLen(d);
            if (l > 0.01f) {
                float fl = VecLen(forward);
                float c = (fl > 1e-4f) ? (d.x * forward.x + d.y * forward.y + d.z * forward.z) / (l * fl) : 1.0f;
                if (c < -1.0f) c = -1.0f;
                if (c > 1.0f) c = 1.0f;
                score = (1.0f - c) * 200.0f + list[i].dist * 0.01f;
            }
        }
        if (score < bestScore) {
            bestScore = score;
            best = i;
        }
    }
    if (best < 0) return 0;
    *out = list[best];
    return 1;
}

// ---------------------------------------------------------------------------
// Aim-info (CGKJLKPMGDJ) resolution: the objects come from a pool, so a cached
// pointer can be recycled. Probe all nine slots and keep the one whose start
// vector changed most recently.
// ---------------------------------------------------------------------------
static uint64_t LabAimInfo(uint64_t localPawn, int *outSlot) {
    constexpr int kSlots = GameOffsets::PlayerAimInfoSlotCount;
    static uint64_t sStart[kSlots];
    static uint64_t sChangeMs[kSlots];
    static int sChosen = -1;

    uint64_t now = LabNowMs();
    uint64_t info[kSlots] = {0};
    bool usable[kSlots] = {false};
    for (int i = 0; i < kSlots; i++) {
        info[i] = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!PtrOk(info[i])) continue;
        Vector3 st = ReadAddr<Vector3>(info[i] + GameOffsets::HitInfoStartPosition);
        if (!VecOk(st) || VecLen(st) <= 1.0f) continue;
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
        for (int i = 0; i < kSlots; i++) {
            if (!usable[i]) continue;
            if (chosen < 0 || sChangeMs[i] > sChangeMs[chosen]) chosen = i;
        }
    }
    if (chosen < 0) return 0;
    sChosen = chosen;
    if (outSlot) *outSlot = chosen;
    return info[chosen];
}

static Vector3 LabRayStart(uint64_t info, uint64_t localPawn) {
    Vector3 start = Vector3::zero();
    if (PtrOk(info)) start = ReadAddr<Vector3>(info + GameOffsets::HitInfoStartPosition);
    if (!VecOk(start)) start = LabCameraPos(localPawn);
    return start;
}

static Vector3 LabRayDirection(uint64_t info) {
    if (!PtrOk(info)) return Vector3::zero();
    Vector3 dir = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
    if (!VecOk(dir)) dir = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirectionAlt);
    return dir;
}

static void LabWriteZone(uint64_t info, int zone) {
    if (!PtrOk(info)) return;
    int32_t z = (zone < 0) ? 1 : zone;
    LabWrite<int32_t>(info + kHitInfoZone, z);
}

static void LabWriteScatter(uint64_t info, float scatter) {
    if (!PtrOk(info)) return;
    LabWrite<float>(info + GameOffsets::HitInfoScatter, scatter);
}

static bool LabWriteDirTo(uint64_t info, const Vector3 &dir, bool altCopy, bool normalized) {
    if (!PtrOk(info)) return false;
    Vector3 d = dir;
    if (normalized) {
        float l = VecLen(d);
        if (l < 1e-4f) return false;
        d.x /= l;
        d.y /= l;
        d.z /= l;
    }
    bool ok = LabWrite<Vector3>(info + GameOffsets::HitInfoRayDirection, d);
    if (altCopy) {
        LabWrite<Vector3>(info + GameOffsets::HitInfoRayDirectionAlt, d);
    }
    return ok;
}

// ---------------------------------------------------------------------------
// Aim rotation helper: the game derives the camera and the "aim forward" from
// Player+0x614, so writing it keeps the crosshair and the declared ray aligned.
// ---------------------------------------------------------------------------
static bool LabAlignAimRotation(uint64_t localPawn, const Vector3 &dir) {
    if (!PtrOk(localPawn)) return false;
    Vector3 f = dir;
    float l = VecLen(f);
    if (l < 1e-4f) return false;
    f.x /= l; f.y /= l; f.z /= l;
    if (fabsf(f.x) + fabsf(f.y) + fabsf(f.z) < 0.5f) return false;
    Quaternion q = Quaternion::LookRotation(f);
    LabWrite<Quaternion>(localPawn + GameOffsets::PlayerAimRotation, q);
    LabWrite<Quaternion>(localPawn + GameOffsets::PlayerAimRotationAux, q);
    return true;
}

// ---------------------------------------------------------------------------
// Visual pull (OpenBrMods PullEnemy port): writes the enemy root transform
// position straight into the TransformAccess matrix. This is the control group
// — the server knows nothing about it, so damage should stay fake.
// ---------------------------------------------------------------------------
static bool LabWriteTransformPosition(uint64_t transformObj, const Vector3 &pos) {
    if (!PtrOk(transformObj)) return false;
    uint64_t transObj = ReadAddr<uint64_t>(transformObj + GameOffsets::UnityObjectCachedPtr);
    if (!PtrOk(transObj)) return false;
    uint64_t matrix = ReadAddr<uint64_t>(transObj + GameOffsets::TransformAccess);
    int32_t index = ReadAddr<int32_t>(transObj + GameOffsets::TransformIndex);
    if (!PtrOk(matrix) || index < 0 || index > 100000) return false;
    uint64_t list = ReadAddr<uint64_t>(matrix + GameOffsets::TransformData);
    if (!PtrOk(list)) return false;
    return LabWrite<Vector3>(list + kTMatrixSize * (uint64_t)index, pos);
}

// ---------------------------------------------------------------------------
// Magnet modes
// ---------------------------------------------------------------------------
static void MagnetRayMode(uint64_t localPawn, const LabTarget &t, int mode) {
    uint64_t info = LabAimInfo(localPawn, NULL);
    if (!PtrOk(info)) { gSkips++; return; }

    Vector3 start = LabRayStart(info, localPawn);
    if (!VecOk(start)) { gSkips++; return; }

    // Bone selection per mode: 1/3/4/5/6/9/12 head, 2/10 chest, 11 head.
    Vector3 aim = (mode == 2 || mode == 10) ? t.chest : t.head;

    if (mode == 5) {
        Vector3 vel = LabVelocity(t.pawn);
        Vector3 lvel = LabVelocity(localPawn);
        Vector3 origin = start;
        Vector3 predicted = aim;
        for (int i = 0; i < 3; i++) {
            float dist = VecLen(predicted - origin);
            float flight = dist / (gCfg.bullet > 1.0f ? gCfg.bullet : 700.0f) + 0.020f;
            if (flight < 0.0f) flight = 0.0f;
            if (flight > 0.25f) flight = 0.25f;
            origin = start + lvel * flight;
            predicted = aim + vel * flight + Vector3(0.0f, 0.03f, 0.0f);
        }
        aim = predicted;
    }

    if (mode == 13) {
        // Full rewrite: start is taken from the camera right now (not from the
        // game's possibly stale hit-info), both start copies + both direction
        // copies + zone + scatter are written, aim rotation is aligned.
        // Hypothesis: the server mostly rejects rays whose start does not match
        // the shooter's camera this tick.
        Vector3 camPos = LabCameraPos(localPawn);
        if (!VecOk(camPos)) camPos = start;
        Vector3 d = t.head - camPos;
        if (!VecOk(d) || VecLen(d) < 0.05f) { gSkips++; return; }
        LabWrite<Vector3>(info + GameOffsets::HitInfoStartPositionAlt, camPos); // 0x28
        LabWrite<Vector3>(info + GameOffsets::HitInfoStartPosition, camPos);    // 0x4C
        LabWriteDirTo(info, d, true, false);
        LabWriteZone(info, 1);
        LabWriteScatter(info, 0.0f);
        LabAlignAimRotation(localPawn, d);
        gWrites++;
        return;
    }

    if (mode == 14) {
        // Hit point only: direction / start / scatter stay exactly as the game
        // wrote them. Hypothesis: damage is resolved from the hit point field,
        // not from the ray. If accuracy stays normal but damage changes, the
        // field is live; if nothing changes, it is not sent at all.
        LabWriteZone(info, 1);
        LabWrite<Vector3>(info + kHitInfoHitPoint, t.head);
        gWrites++;
        return;
    }

    Vector3 dir = aim - start;
    if (!VecOk(dir) || VecLen(dir) < 0.05f) { gSkips++; return; }

    if (mode == 10) {
        // Chest ray, but claim a head hit: if the server trusts zone we see
        // head damage; if it recomputes from the ray we see body damage.
        LabWriteDirTo(info, dir, true, false);
        LabWriteZone(info, 1);
    } else if (mode == 11) {
        LabWriteDirTo(info, dir, true, false);
        LabWriteZone(info, 2);
    } else if (mode == 9) {
        LabWriteDirTo(info, dir, true, false);   // nothing else touched
    } else if (mode == 6) {
        LabWriteDirTo(info, dir, true, true);
        LabWriteZone(info, 1);
    } else {
        LabWriteDirTo(info, dir, true, false);
        // Mode 2 is the body baseline: ray to chest AND zone Body, so the
        // damage number can be compared 1:1 against mode 1 (head/head).
        LabWriteZone(info, (mode == 2) ? 2 : 1);
        LabWriteScatter(info, 0.0f);
    }

    if (mode == 4) {
        LabAlignAimRotation(localPawn, dir);
    } else if (mode == 12) {
        LabAlignAimRotation(localPawn, dir);
        Vector3 hp = t.head + Vector3(0.0f, 0.05f, 0.0f);
        LabWrite<Vector3>(info + kHitInfoHitPoint, hp);
        LabWrite<Quaternion>(localPawn + GameOffsets::PlayerCurrentAimRotation,
                             Quaternion::LookRotation(Vector3::Normalized(dir)));
    }

    if (mode == 3) {
        // Same ray into every slot, so whichever one the weapon code samples
        // this tick already carries the correct direction.
        for (int i = 0; i < GameOffsets::PlayerAimInfoSlotCount; i++) {
            uint64_t other = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]);
            if (!PtrOk(other) || other == info) continue;
            Vector3 st = ReadAddr<Vector3>(other + GameOffsets::HitInfoStartPosition);
            if (!VecOk(st)) continue;
            Vector3 d = aim - st;
            if (!VecOk(d) || VecLen(d) < 0.05f) continue;
            LabWriteDirTo(other, d, true, false);
            LabWriteZone(other, 1);
            LabWriteScatter(other, 0.0f);
        }
    }
    gWrites++;
}

static void MagnetFromBelow(uint64_t localPawn, const LabTarget &t) {
    uint64_t info = LabAimInfo(localPawn, NULL);
    if (!PtrOk(info)) { gSkips++; return; }
    Vector3 under = t.head - Vector3(0.0f, gCfg.depth, 0.0f);
    Vector3 dir = Vector3(0.0f, gCfg.depth, 0.0f);   // straight up, unnormalized
    LabWrite<Vector3>(info + GameOffsets::HitInfoStartPosition, under);
    LabWrite<Vector3>(info + GameOffsets::HitInfoStartPositionAlt, under);
    LabWriteDirTo(info, dir, true, false);
    LabWriteZone(info, 1);
    LabWriteScatter(info, 0.0f);
    gWrites++;
}

static void MagnetVisualPull(uint64_t localPawn, const LabTarget &t) {
    uint64_t info = LabAimInfo(localPawn, NULL);
    Vector3 forward = LabRayDirection(info);
    if (!VecOk(forward)) forward = LabCameraPos(localPawn);
    Vector3 cam = LabCameraPos(localPawn);
    if (!VecOk(cam)) { gSkips++; return; }
    Vector3 f = Vector3::Normalized(forward);
    if (!VecOk(f)) { gSkips++; return; }
    Vector3 spot = cam + f * gCfg.pullDist + Vector3(0.0f, -0.15f, 0.0f);
    uint64_t root = ReadAddr<uint64_t>(t.pawn + kEntityRootTransform);
    if (!PtrOk(root)) { gSkips++; return; }
    if (LabWriteTransformPosition(root, spot)) gWrites++;
    else gSkips++;
}

static void MagnetTick(uint64_t localPawn, uint64_t targetPawn) {
    int mode = gMagnetMode.load(std::memory_order_relaxed);
    if (mode <= 0) return;

    bool firing = LabIsFiring(localPawn);
    bool firingEdge = firing && !sWasFiring;
    sWasFiring = firing;
    if (!firing && !gCfg.always && mode != 7) {
        gSkips++;
        return;
    }

    uint64_t match = gEspCurrentMatch;
    if (!PtrOk(match)) return;

    uint64_t info = LabAimInfo(localPawn, NULL);
    Vector3 origin = LabRayStart(info, localPawn);
    Vector3 forward = LabRayDirection(info);

    LabTarget t = {};
    bool has = false;
    if (PtrOk(targetPawn) && targetPawn != localPawn) {
        // Prefer the target the silent/aim pass already picked.
        Vector3 head = LabBonePos(targetPawn, GameOffsets::PlayerHeadNode);
        if (VecOk(head)) {
            t.pawn = targetPawn;
            t.head = head;
            t.chest = LabBonePos(targetPawn, GameOffsets::PlayerChestNode);
            if (!VecOk(t.chest)) t.chest = head;
            t.hips = LabBonePos(targetPawn, GameOffsets::PlayerHipNode);
            if (!VecOk(t.hips)) t.hips = t.chest;
            t.dist = VecLen(head - origin);
            has = true;
        }
    }
    if (!has && !LabPickTarget(localPawn, match, origin, forward, &t)) {
        gSkips++;
        return;
    }

    // One line per trigger pull: this is what makes the A/B comparable, you can
    // see that the write actually happened on the shot being measured.
    if (firingEdge) {
        log_user("[LAB] shot mag=%d(%s) dist=%.1fm writes=%llu skips=%llu\n",
                 mode, LabMagnetName(mode), t.dist,
                 (unsigned long long)gWrites, (unsigned long long)gSkips);
    }

    switch (mode) {
        case 1: case 2: case 3: case 4: case 5: case 6:
        case 9: case 10: case 11: case 12: case 13: case 14:
            MagnetRayMode(localPawn, t, mode);
            break;
        case 7:
            MagnetVisualPull(localPawn, t);
            break;
        case 8:
            MagnetFromBelow(localPawn, t);
            break;
        default:
            break;
    }
}

// ---------------------------------------------------------------------------
// Underkill modes
// ---------------------------------------------------------------------------
static bool LabFollowCamera(uint64_t localPawn, uint64_t *out) {
    if (!PtrOk(localPawn)) return false;
    uint64_t cam = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerFollowCamera);
    if (!PtrOk(cam)) return false;
    *out = cam;
    return true;
}

static void UnderPitchClamp(uint64_t localPawn) {
    constexpr float kRad90 = 1.55334f;   // 89 degrees
    LabSetFloat(localPawn + GameOffsets::PlayerMinAngleX, -kRad90);
    LabSetFloat(localPawn + GameOffsets::PlayerMaxAngleX, kRad90);
}

static void UnderCameraDown(uint64_t localPawn, bool collisionOff) {
    uint64_t cam = 0;
    if (!LabFollowCamera(localPawn, &cam)) return;
    float drop = -gCfg.depth * 0.6f;
    LabSetFloat(cam + kFollowCamUpOffset, drop);
    LabSetFloat(cam + kFollowCamUpState, drop);
    LabSetFloat(cam + kFollowCamUpSurf, drop);
    if (collisionOff) {
        LabSetFloat(cam + kFollowCamCollisionBack, 0.0f);
        LabSetFloat(cam + kFollowCamBackOffset, -gCfg.depth);
    }
    gWrites++;
}

// Mode 9: move the real main-camera transform down by `depth` metres. This is
// the closest thing to "camera under the model" (the FollowCamera offsets in
// modes 3/4 are pure cosmetics and are recomputed by the game every frame).
static void UnderCameraTransformDrop(uint64_t localPawn) {
    if (!PtrOk(localPawn)) return;
    uint64_t cam = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerMainCameraTransform);
    if (!PtrOk(cam)) { gSkips++; return; }
    Vector3 pos = getPositionExt(cam);
    if (!VecOk(pos)) { gSkips++; return; }
    Vector3 dropped = pos - Vector3(0.0f, gCfg.depth, 0.0f);
    if (LabWriteTransformPosition(cam, dropped)) gWrites++;
    else gSkips++;
}

static void UnderAimPitchDown(uint64_t localPawn, float degrees) {
    uint64_t info = LabAimInfo(localPawn, NULL);
    Vector3 f = LabRayDirection(info);
    if (!VecOk(f)) {
        Vector3 camPos = LabCameraPos(localPawn);
        Vector3 head = LabBonePos(localPawn, GameOffsets::PlayerHeadNode);
        f = head - camPos;
    }
    if (!VecOk(f)) return;
    Vector3 flat = Vector3(f.x, 0.0f, f.z);
    if (!VecOk(flat)) flat = Vector3(0.0f, 0.0f, 1.0f);
    flat = Vector3::Normalized(flat);
    float rad = degrees * 3.14159265f / 180.0f;
    Vector3 dir = flat * cosf(rad) + Vector3(0.0f, -1.0f, 0.0f) * sinf(rad);
    if (!VecOk(dir)) return;
    Quaternion q = Quaternion::LookRotation(Vector3::Normalized(dir));
    LabSetQuat(localPawn + GameOffsets::PlayerAimRotation, q);
    LabSetQuat(localPawn + GameOffsets::PlayerAimRotationAux, q);
    LabSetQuat(localPawn + GameOffsets::PlayerCurrentAimRotation, q);
    gWrites++;
}

static void UnderRayFromBelow(uint64_t localPawn, uint64_t targetPawn) {
    uint64_t info = LabAimInfo(localPawn, NULL);
    if (!PtrOk(info)) { gSkips++; return; }
    uint64_t match = gEspCurrentMatch;
    Vector3 origin = LabRayStart(info, localPawn);
    LabTarget t = {};
    bool has = false;
    if (PtrOk(targetPawn) && targetPawn != localPawn) {
        Vector3 head = LabBonePos(targetPawn, GameOffsets::PlayerHeadNode);
        if (VecOk(head)) { t.pawn = targetPawn; t.head = head; has = true; }
    }
    if (!has && PtrOk(match)) {
        Vector3 forward = LabRayDirection(info);
        has = LabPickTarget(localPawn, match, origin, forward, &t) != 0;
    }
    if (!has) { gSkips++; return; }

    Vector3 under = t.head - Vector3(0.0f, gCfg.depth, 0.0f);
    Vector3 dir = Vector3(0.0f, gCfg.depth, 0.0f);
    LabWrite<Vector3>(info + GameOffsets::HitInfoStartPosition, under);
    LabWrite<Vector3>(info + GameOffsets::HitInfoStartPositionAlt, under);
    LabWriteDirTo(info, dir, true, false);
    LabWriteZone(info, 1);
    LabWriteScatter(info, 0.0f);
    gWrites++;
}

static void UnderTick(uint64_t localPawn, uint64_t targetPawn) {
    int mode = gUnderMode.load(std::memory_order_relaxed);

    if (mode != gAppliedUnderMode) {
        LabRestoreSaved();
        gAppliedUnderMode = mode;
        gModeAppliedMs = LabNowMs();
        log_user("[LAB] under -> %d (%s)\n", mode,
                 (mode >= 0 && mode <= kUnderMax) ? kUnderNames[mode] : "?");
    }
    if (mode <= 0) return;

    switch (mode) {
        case 1: {
            uint64_t cam = 0;
            if (LabFollowCamera(localPawn, &cam)) {
                LabSetFloat(cam + GameOffsets::FollowCameraFOVOffset, gCfg.fov);
                gWrites++;
            }
            break;
        }
        case 2:
            UnderPitchClamp(localPawn);
            gWrites++;
            break;
        case 3:
            UnderCameraDown(localPawn, false);
            break;
        case 4:
            UnderCameraDown(localPawn, true);
            break;
        case 5:
            UnderAimPitchDown(localPawn, 70.0f);
            break;
        case 6:
            UnderRayFromBelow(localPawn, targetPawn);
            break;
        case 7:
            UnderPitchClamp(localPawn);
            UnderAimPitchDown(localPawn, 70.0f);
            break;
        case 8:
            UnderCameraDown(localPawn, true);
            UnderRayFromBelow(localPawn, targetPawn);
            break;
        case 9:
            UnderCameraTransformDrop(localPawn);
            break;
        default:
            break;
    }
}

} // namespace

// ---------------------------------------------------------------------------
// Public API
// ---------------------------------------------------------------------------
int LabMagnetMode(void) { return gMagnetMode.load(std::memory_order_relaxed); }
int LabUnderMode(void) { return gUnderMode.load(std::memory_order_relaxed); }

void LabSetMagnetMode(int mode) {
    if (mode < 0) mode = 0;
    if (mode > kMagnetMax) mode = kMagnetMax;
    gMagnetMode.store(mode, std::memory_order_relaxed);
    log_user("[LAB] magnet -> %d (%s)\n", mode, kMagnetNames[mode]);
}

void LabSetUnderMode(int mode) {
    if (mode < 0) mode = 0;
    if (mode > kUnderMax) mode = kUnderMax;
    gUnderMode.store(mode, std::memory_order_relaxed);
}

const char *LabMagnetName(int mode) {
    if (mode < 0 || mode > kMagnetMax) return "?";
    return kMagnetNames[mode];
}

const char *LabUnderName(int mode) {
    if (mode < 0 || mode > kUnderMax) return "?";
    return kUnderNames[mode];
}

bool LabAnyWriteEnabled(void) {
    return LabMagnetMode() > 0 || LabUnderMode() > 0;
}

void LabTick(uint64_t localPawn, uint64_t targetPawn) {
    LabReloadConfig();
    if (!PtrOk(localPawn)) return;

    if (!LabAnyWriteEnabled()) {
        if (gAppliedUnderMode != 0) {
            LabRestoreSaved();
            gAppliedUnderMode = 0;
        }
        return;
    }

    UnderTick(localPawn, targetPawn);
    MagnetTick(localPawn, targetPawn);

    uint64_t now = LabNowMs();
    if (gStatMs == 0 || now - gStatMs >= 5000) {
        gStatMs = now;
        log_user("[LAB] mag=%d(%s) under=%d(%s) writes=%llu skips=%llu firing=%d\n",
                 LabMagnetMode(), LabMagnetName(LabMagnetMode()),
                 LabUnderMode(), LabUnderName(LabUnderMode()),
                 (unsigned long long)gWrites, (unsigned long long)gSkips,
                 LabIsFiring(localPawn) ? 1 : 0);
    }
}

void LabReset(void) {
    LabRestoreSaved();
    gAppliedUnderMode = 0;
    gMagnetMode.store(0, std::memory_order_relaxed);
    gUnderMode.store(0, std::memory_order_relaxed);
}
