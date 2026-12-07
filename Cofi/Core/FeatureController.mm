#import "FeatureController.h"
#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "GameLogic.h"
#import "UnityMath.h"
#import "../drawing_view/ESPDataCollector.h"
#import "../LogTextView.h"
extern "C" {
#import "../kexploit/krw.h"

extern "C" void cofi_extmod_log_watch(void);
}

#include <cmath>
#include <cstring>
#include <atomic>
#include <chrono>
#include <mutex>
#include <thread>

#include <pthread/qos.h>

extern uint64_t ModuleBase;

namespace {

struct FeatureState {
    bool silentAim = false;
    bool backJump = false;
    bool telaParada = false;
    bool speed = false;
    bool speedLite = false;
    bool speedTimer = false;
    bool highCamera = false;
    int  speedLiteLevel = 3;
    int  aimPos = 0;
    float highCameraLevel = 1.0f;
};

FeatureState gPrefs;
unsigned int gSyncTick = 0;

bool sSpeedWasActive = false;
float sRunDefault = 1.0f;
float sFallDefault = 1.0f;

int sTimerState = 0;

bool sTelaWasActive = false;
uint64_t sTelaPawn = 0;

bool sBackJumpWasActive = false;

bool sHighCameraWasActive = false;
uint64_t sLastFollowCamera = 0;

// ---------------------------------------------------------------------------
// Silent aim
//
// The donor (Good branch, SilentAim::RunSilentAim) does not write once per
// render frame: it runs a dedicated writer thread that refreshes the shot ray
// many times inside the game's fire window, because the game samples the ray
// on its own fire tick, which usually falls between two render frames. The
// single-write port only landed when the sampling tick happened to coincide
// with the ESP frame, so silent aim looked "off" on most weapons.
// ---------------------------------------------------------------------------
constexpr float kSilentBulletSpeed = 700.0f;
constexpr float kSilentHitLag = 0.020f;
constexpr float kSilentMaxLead = 0.200f;
constexpr float kSilentYBias = 0.03f;
constexpr float kSilentMaxBoneSpeed = 250.0f;
constexpr uint64_t kSilentTargetGraceMs = 60;
constexpr uint64_t kSilentVisibleGraceMs = 350;
constexpr uint64_t kSilentFireWindowMs = 220;
constexpr uint64_t kSilentBurstFireSleepMs = 90;
constexpr uint64_t kSilentBurstIdleSleepUs = 1000;

struct SilentSnapshot {
    Vector3 startPos;
    Vector3 rawPos;
    Vector3 targetVel;
    Vector3 localVel;
    Vector3 boneVel;
    float bulletSpeed = kSilentBulletSpeed;
    uint64_t timeMs = 0;
    int posMode = 0;
};

std::mutex gSilentLock;
SilentSnapshot gSilentSnap;
std::atomic<bool> gSilentHasData{false};
std::atomic<bool> gSilentStarted{false};
std::atomic<uint64_t> gSilentGeneration{0};
std::atomic<uint64_t> gSilentLocalPawn{0};
std::atomic<uint64_t> gSilentAimPtr{0};
std::atomic<uint64_t> gSilentFiringUntilMs{0};
std::atomic<uint64_t> gSilentLastActivityMs{0};
std::atomic<uint64_t> gSilentWrites{0};
std::atomic<uint64_t> gSilentWriteFails{0};
std::atomic<uint64_t> gSilentFireBursts{0};
uint64_t gSilentLastTargetMs = 0;
uint64_t gSilentLastVisibleMs = 0;
uint64_t gSilentLastGeneration = 0;
uint64_t gSilentLastLogMs = 0;
bool gSilentAimPtrLogged = false;

uint64_t SilentNowMs(void) {
    using namespace std::chrono;
    return (uint64_t)duration_cast<milliseconds>(
        steady_clock::now().time_since_epoch()).count();
}

Vector3 SilentAimVelocity(const SilentSnapshot &snap, Vector3 target) {
    Vector3 origin = snap.startPos;
    Vector3 aim = target;
    for (int i = 0; i < 4; i++) {
        Vector3 delta = aim - origin;
        float dist = Vector3::Magnitude(delta);
        float t = dist / (snap.bulletSpeed > 1.0f ? snap.bulletSpeed : kSilentBulletSpeed)
                + kSilentHitLag;
        if (t < 0.0f) t = 0.0f;
        if (t > kSilentMaxLead) t = kSilentMaxLead;

        origin = snap.startPos + snap.localVel * t;
        aim = target + snap.targetVel * t;
        aim.y += kSilentYBias;
    }

    // Donor writes the unnormalized ray: the engine uses the vector length
    // for the spread cone. Normalizing made silent shots miss/scatter.
    Vector3 dir = aim - origin;
    float mag = Vector3::Magnitude(dir);
    if (!(mag > 1e-4f) || !isfinite(mag)) return Vector3::zero();
    return dir;
}

// One-shot layout probe for the silent-aim object. The donor's field map
// (start +0x30, ray +0x40) was taken from a different Free Fire build; if the
// shot still misses while `cur == dir`, the real RayDirection may sit at a
// different offset. This prints 16-byte rows as both hex and floats so a
// vector field is obvious in the chain log.
static void SilentDumpHitInfo(uint64_t info, uint64_t localPawn) {
    static std::atomic<uint64_t> lastDumpMs{0};
    uint64_t now = SilentNowMs();
    uint64_t prev = lastDumpMs.load(std::memory_order_relaxed);
    if (now - prev < 2000 || !lastDumpMs.compare_exchange_strong(prev, now)) return;
    if (!isValidPtr(info)) return;

    uint8_t buf[0x100] = {};
    _read(info, buf, sizeof(buf));
    for (int off = 0; off < 0x100; off += 0x10) {
        uint32_t w[4] = {};
        float f[4] = {};
        memcpy(w, buf + off, 16);
        memcpy(f, buf + off, 16);
        printf("[HITINFO] +0x%02x: %08x %08x %08x %08x | %.2f %.2f %.2f %.2f\n",
               off, w[0], w[1], w[2], w[3], f[0], f[1], f[2], f[3]);
    }
    if (isValidPtr(localPawn)) {
        float aimQ[4] = {};
        _read(localPawn + GameOffsets::PlayerAimRotation, aimQ, sizeof(aimQ));
        printf("[HITINFO] player aimQ=(%.3f,%.3f,%.3f,%.3f)\n",
               aimQ[0], aimQ[1], aimQ[2], aimQ[3]);
    }
}

void SilentWriteDir(uint64_t aimingInfo, Vector3 dir, bool force = false) {
    if (!isValidPtr(aimingInfo)) return;
    // Donor anti-flag: never bend the shot more than 45 degrees away from
    // the player's real raycast. A magnetic ray far off the camera is the
    // pattern the server rejects, and it also means the aim info is stale.
    Vector3 current = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoRayDirection);
    float curMag = Vector3::Magnitude(current);
    float dirMag = Vector3::Magnitude(dir);
    if (!force && curMag > 1e-4f && dirMag > 1e-4f) {
        float cosA = Vector3::Dot(current, dir) / (curMag * dirMag);
        if (cosA < 0.70710678f) {
            gSilentWriteFails.fetch_add(1, std::memory_order_relaxed);
            return;
        }
    }
    // Kernel-rw only. No task port, no mach_vm_write, no task_for_pid.
    bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                                 aimingInfo + GameOffsets::HitInfoRayDirection, dir);
    const char *via = "krw";
    if (ok) {
        gSilentWrites.fetch_add(1, std::memory_order_relaxed);
    } else {
        gSilentWriteFails.fetch_add(1, std::memory_order_relaxed);
    }
    // The aim object carries a mirrored HitInfo block at +0xA0. On 20G75 the
    // second block is the one the shot consumes; the first is the visual
    // mirror. Write both, forcing the mirror past the 45-degree donor gate
    // (its pre-write direction is the player's real view, not our target).
    if (!force) {
        constexpr uint64_t kHitInfoStride = 0xA0;
        uint64_t mirror = aimingInfo + kHitInfoStride;
        Vector3 primaryStart = ReadAddr<Vector3>(
            aimingInfo + GameOffsets::HitInfoStartPosition);
        Vector3 mirrorStart = ReadAddr<Vector3>(
            mirror + GameOffsets::HitInfoStartPosition);
        if (isValidPtr(mirror) &&
            Vector3::Distance(primaryStart, mirrorStart) < 5.0f) {
            SilentWriteDir(mirror, dir, true);
        }
    }

    static std::atomic<uint64_t> lastLogMs{0};
    uint64_t nowMs = (uint64_t)(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
    uint64_t prev = lastLogMs.load(std::memory_order_relaxed);
    if (nowMs - prev >= 1000 &&
        lastLogMs.compare_exchange_strong(prev, nowMs, std::memory_order_relaxed)) {
        log_user("[SILENT] write info=0x%llx dir=(%.2f,%.2f,%.2f) cur=(%.2f,%.2f,%.2f) ok=%d via=%s\n",
                 aimingInfo, dir.x, dir.y, dir.z,
                 current.x, current.y, current.z, ok ? 1 : 0, via);
    }
}

void SilentForceWrite(Vector3 dir) {
    uint64_t aimingInfo = gSilentAimPtr.load(std::memory_order_relaxed);
    if (!isValidPtr(aimingInfo)) return;
    SilentWriteDir(aimingInfo, dir);

    uint64_t localPawn = gSilentLocalPawn.load(std::memory_order_relaxed);
    if (!isValidPtr(localPawn)) return;

    uint64_t fresh = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerLastAimInfo);
    if (!isValidPtr(fresh))
        fresh = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerLastAimInfoAlt);
    if (isValidPtr(fresh) && fresh != aimingInfo) {
        gSilentAimPtr.store(fresh, std::memory_order_relaxed);
        SilentWriteDir(fresh, dir);
    }

    // Some OB55 builds keep the shot-consuming object in the auxiliary slot.
    // Writing both slots is harmless (the donor's kWriteAltAimInfo experiment)
    // and covers the case where the primary slot is only a visual mirror.
    uint64_t alt = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerLastAimInfoAlt);
    if (isValidPtr(alt) && alt != aimingInfo && alt != fresh) {
        SilentWriteDir(alt, dir);
    }

    static std::atomic<uint64_t> lastAimQLogMs{0};
    uint64_t nowMs = (uint64_t)(std::chrono::duration_cast<std::chrono::milliseconds>(
        std::chrono::steady_clock::now().time_since_epoch()).count());
    uint64_t prev = lastAimQLogMs.load(std::memory_order_relaxed);
    if (nowMs - prev >= 1000 &&
        lastAimQLogMs.compare_exchange_strong(prev, nowMs, std::memory_order_relaxed)) {
        Quaternion aimQ = ReadAddr<Quaternion>(localPawn + GameOffsets::PlayerAimRotation);
        log_user("[SILENT] aimQ=(%.3f,%.3f,%.3f,%.3f) dir=(%.2f,%.2f,%.2f)\n",
                 aimQ.x, aimQ.y, aimQ.z, aimQ.w, dir.x, dir.y, dir.z);
    }
}

bool SilentComputeDir(uint64_t now, Vector3 *out) {
    if (!out) return false;
    SilentSnapshot snap;
    {
        std::lock_guard<std::mutex> lock(gSilentLock);
        snap = gSilentSnap;
    }
    // The game refreshes the shot start position in the aim-info object.
    // Reading it here (instead of trusting the last Tick snapshot) keeps the
    // origin correct when the player strafes between two render frames.
    uint64_t info = gSilentAimPtr.load(std::memory_order_relaxed);
    if (isValidPtr(info)) {
        Vector3 liveStart = ReadAddr<Vector3>(info + GameOffsets::HitInfoStartPosition);
        if (isfinite(liveStart.x) && isfinite(liveStart.y) && isfinite(liveStart.z) &&
            !(liveStart.x == 0.0f && liveStart.y == 0.0f && liveStart.z == 0.0f)) {
            snap.startPos = liveStart;
        }
    }

    float age = (now > snap.timeMs) ? (float)(now - snap.timeMs) / 1000.0f : 0.0f;
    if (age > 0.30f) age = 0.30f;
    Vector3 predicted = snap.rawPos + snap.boneVel * age;
    Vector3 dir = SilentAimVelocity(snap, predicted);
    if (Vector3::Magnitude(dir) <= 1e-4f) return false;
    *out = dir;
    return true;
}

void SilentWorker(void) {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    const uint64_t generation = gSilentGeneration.load(std::memory_order_relaxed);

    while (generation == gSilentGeneration.load(std::memory_order_relaxed)) {
        uint64_t now = SilentNowMs();
        uint64_t activity = gSilentLastActivityMs.load(std::memory_order_relaxed);
        if (now - activity > 1200) {
            std::this_thread::sleep_for(std::chrono::milliseconds(25));
            continue;
        }
        if (!gSilentHasData.load(std::memory_order_relaxed)) {
            std::this_thread::sleep_for(std::chrono::milliseconds(5));
            continue;
        }

        Vector3 dir;
        if (!SilentComputeDir(now, &dir)) {
            std::this_thread::sleep_for(std::chrono::microseconds(kSilentBurstIdleSleepUs));
            continue;
        }

        bool firing = now < gSilentFiringUntilMs.load(std::memory_order_relaxed);
        uint64_t limit = firing ? 64 : 4;
        for (uint64_t i = 0; i < limit; i++) {
            if (generation != gSilentGeneration.load(std::memory_order_relaxed)) break;
            // Recompute per write: a 90 ms fire burst with a stale direction
            // misses a moving target, which is exactly how "silent aim does
            // nothing" looks in game.
            Vector3 fresh;
            if (SilentComputeDir(SilentNowMs(), &fresh)) dir = fresh;
            SilentForceWrite(dir);
        }

        if (firing) {
            gSilentFireBursts.fetch_add(1, std::memory_order_relaxed);
            std::this_thread::sleep_for(std::chrono::milliseconds(kSilentBurstFireSleepMs));
        } else {
            std::this_thread::sleep_for(std::chrono::microseconds(kSilentBurstIdleSleepUs));
        }
    }

    gSilentStarted.store(false, std::memory_order_release);
}

void SilentStop(void) {
    gSilentHasData.store(false, std::memory_order_relaxed);
    gSilentGeneration.fetch_add(1, std::memory_order_relaxed);
    gSilentAimPtr.store(0, std::memory_order_relaxed);
    gSilentFiringUntilMs.store(0, std::memory_order_relaxed);
    gSilentLastTargetMs = 0;
    gSilentLastVisibleMs = 0;
    gSilentLastGeneration = 0;
}

void SilentStartIfNeeded(void) {
    bool expected = false;
    if (gSilentStarted.compare_exchange_strong(expected, true, std::memory_order_acq_rel)) {
        std::thread(SilentWorker).detach();
    }
}

template <typename T>
inline bool FeatureWrite(uint64_t address, const T &value) {
    return WriteAddr<T>(RemoteWriteDomain::Feature, address, value);
}

bool AnyWriteFeatureEnabled(void) {
    return gPrefs.silentAim || gPrefs.backJump || gPrefs.telaParada ||
           gPrefs.speed || gPrefs.speedLite || gPrefs.speedTimer ||
           gPrefs.highCamera;
}

void WriteFixedDelta(float value) {
    if (!isValidPtr(ModuleBase)) return;
    uint64_t typeInfo = ReadAddr<uint64_t>(ModuleBase + GameOffsets::GameFacadeTypeInfo);
    if (!isValidPtr(typeInfo)) return;
    uint64_t statics = ReadAddr<uint64_t>(typeInfo + GameOffsets::Il2CppClassStaticFields);
    if (!isValidPtr(statics)) return;
    uint64_t baseGame = ReadAddr<uint64_t>(statics + GameOffsets::GameFacadeCurrentGame);
    if (!isValidPtr(baseGame)) return;

    const uint64_t timers[2] = {
        GameOffsets::BaseGameGameTimer,
        GameOffsets::BaseGameSimulationTimer,
    };
    for (int i = 0; i < 2; i++) {
        uint64_t timer = ReadAddr<uint64_t>(baseGame + timers[i]);
        if (isValidPtr(timer)) {
            FeatureWrite<float>(timer + GameOffsets::TimeServiceFixedDeltaTime, value);
        }
    }
}

void TickSpeed(uint64_t localPawn) {
    if (!gPrefs.speed) {
        if (sSpeedWasActive && isValidPtr(localPawn)) {
            uint64_t attrs = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes);
            if (isValidPtr(attrs)) {
                FeatureWrite<float>(attrs + GameOffsets::PlayerAttributesRunSpeedUpScale, sRunDefault);
                FeatureWrite<float>(attrs + GameOffsets::PlayerAttributesFallingSpeedUpScale, sFallDefault);
            }
        }
        sSpeedWasActive = false;
        return;
    }
    if (!isValidPtr(localPawn)) return;

    uint64_t attrs = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes);
    if (!isValidPtr(attrs)) return;

    if (!sSpeedWasActive) {
        sRunDefault = ReadAddr<float>(attrs + GameOffsets::PlayerAttributesRunSpeedUpScale);
        sFallDefault = ReadAddr<float>(attrs + GameOffsets::PlayerAttributesFallingSpeedUpScale);
        if (!(sRunDefault > 0.0f)) sRunDefault = 1.0f;
        if (!(sFallDefault > 0.0f)) sFallDefault = 1.0f;
        sSpeedWasActive = true;
    }
    FeatureWrite<float>(attrs + GameOffsets::PlayerAttributesRunSpeedUpScale, 1.7f);
    FeatureWrite<float>(attrs + GameOffsets::PlayerAttributesFallingSpeedUpScale, 1.7f);
}

void TickSpeedTimer(void) {
    int want = gPrefs.speedTimer ? 2 : (gPrefs.speedLite ? 1 : 0);
    if (want == 0) {
        if (sTimerState != 0) {
            WriteFixedDelta(GameOffsets::FixedDeltaOff);
            sTimerState = 0;
        }
        return;
    }

    float target = 0.055f;
    if (want == 1) {
        int level = gPrefs.speedLiteLevel;
        if (level < 0) level = 0;
        if (level > 10) level = 10;
        target = GameOffsets::FixedDeltaOff +
                 ((float)level / 10.0f) * (0.055f - GameOffsets::FixedDeltaOff);
    }
    WriteFixedDelta(target);
    sTimerState = want;
}

void TickTelaParada(uint64_t localPawn) {
    if (!gPrefs.telaParada) {
        if (sTelaWasActive && isValidPtr(sTelaPawn)) {
            uint64_t uch = ReadAddr<uint64_t>(sTelaPawn + GameOffsets::PlayerUserControl);
            if (isValidPtr(uch)) {
                FeatureWrite<bool>(uch + GameOffsets::UserControlLockFingerInDashArea, false);
                FeatureWrite<bool>(uch + GameOffsets::UserControlDashByMovingJoystick, false);
                FeatureWrite<int>(uch + GameOffsets::UserControlFingerInDashArea, 0);
            }
        }
        sTelaWasActive = false;
        return;
    }
    if (!isValidPtr(localPawn)) return;

    uint64_t uch = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerUserControl);
    if (!isValidPtr(uch)) return;
    uint64_t array = ReadAddr<uint64_t>(uch + GameOffsets::UserControlAxisData);
    if (!isValidPtr(array)) return;
    uint64_t axis0 = ReadAddr<uint64_t>(array + GameOffsets::ArrayItems);
    if (!isValidPtr(axis0)) return;

    bool touched = ReadAddr<bool>(axis0 + GameOffsets::AxisDataIsTouched);
    sTelaWasActive = true;
    sTelaPawn = localPawn;

    FeatureWrite<bool>(uch + GameOffsets::UserControlLockFingerInDashArea, false);
    FeatureWrite<bool>(uch + GameOffsets::UserControlDashByMovingJoystick, touched);
    FeatureWrite<int>(uch + GameOffsets::UserControlFingerInDashArea, touched ? 1 : 0);
}

void TickBackJump(void) {
    if (gPrefs.backJump == sBackJumpWasActive) return;
    if (!isValidPtr(ModuleBase)) return;

    uint64_t typeInfo = ReadAddr<uint64_t>(ModuleBase + GameOffsets::GameVarDefTypeInfo);
    if (!isValidPtr(typeInfo)) return;
    uint64_t statics = ReadAddr<uint64_t>(typeInfo + GameOffsets::Il2CppClassStaticFields);
    if (!isValidPtr(statics)) return;

    FeatureWrite<bool>(statics + GameOffsets::GameVarDefEnableAccelerationOnFalling,
                       gPrefs.backJump ? false : true);
    FeatureWrite<bool>(statics + GameOffsets::GameVarDefEnableLowFallingSwapWeapon, true);
    sBackJumpWasActive = gPrefs.backJump;
}

void TickHighCamera(uint64_t localPawn) {
    if (!gPrefs.highCamera) {
        if (sHighCameraWasActive && isValidPtr(sLastFollowCamera)) {
            FeatureWrite<float>(sLastFollowCamera + GameOffsets::FollowCameraFOVOffset, 1.0f);
        }
        sHighCameraWasActive = false;
        sLastFollowCamera = 0;
        return;
    }
    if (!isValidPtr(localPawn)) return;

    uint64_t follow = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerFollowCamera);
    if (!isValidPtr(follow)) return;

    sLastFollowCamera = follow;
    sHighCameraWasActive = true;
    FeatureWrite<float>(follow + GameOffsets::FollowCameraFOVOffset,
                        gPrefs.highCameraLevel);
}

void TickSilentAim(uint64_t localPawn, uint64_t targetPawn) {
    if (!gPrefs.silentAim) {
        SilentStop();
        return;
    }

    const uint64_t now = SilentNowMs();
    bool targetOk = isValidPtr(localPawn) && isValidPtr(targetPawn);
    const bool knocked = targetOk && IsPlayerKnockedDown(targetPawn);
    const bool rendered = targetOk && IsPlayerAvatarRendered(targetPawn);
    if (knocked) targetOk = false;
    if (targetOk && !rendered) {
        if (gSilentLastVisibleMs == 0 ||
            now - gSilentLastVisibleMs > kSilentVisibleGraceMs) {
            targetOk = false;
        }
    } else if (targetOk) {
        gSilentLastVisibleMs = now;
    }

    if (!targetOk) {
        if (gSilentHasData.load(std::memory_order_relaxed) &&
            gSilentLastTargetMs != 0 &&
            now - gSilentLastTargetMs < kSilentTargetGraceMs) {
            gSilentLastActivityMs.store(now, std::memory_order_relaxed);
            return;
        }
        static uint64_t sSkipLogMs = 0;
        if (now - sSkipLogMs > 3000) {
            sSkipLogMs = now;
            log_user("[SILENT] skip: local=0x%llx target=0x%llx knocked=%d rendered=%d\n",
                     (unsigned long long)localPawn, (unsigned long long)targetPawn,
                     knocked ? 1 : 0, rendered ? 1 : 0);
        }
        gSilentHasData.store(false, std::memory_order_relaxed);
        gSilentLastTargetMs = 0;
        return;
    }

    gSilentLastTargetMs = now;
    gSilentLastActivityMs.store(now, std::memory_order_relaxed);

    if (gSilentLastGeneration != localPawn) {
        gSilentLastGeneration = localPawn;
        gSilentGeneration.fetch_add(1, std::memory_order_relaxed);
        gSilentHasData.store(false, std::memory_order_relaxed);
    }
    gSilentLocalPawn.store(localPawn, std::memory_order_relaxed);
    SilentStartIfNeeded();

    // Minhduchehe uses HitObjectInfo 0xDC8/0xDD0; the Good donor uses
    // 0xE50/0xE58. The game's fire ray is the one with a live +0x4C origin.
    static const uint64_t kAimInfoCandidates[] = {
        GameOffsets::PlayerHitObjectInfo,
        GameOffsets::PlayerHitObjectInfoAlt,
        GameOffsets::PlayerLastAimInfo,
        GameOffsets::PlayerLastAimInfoAlt,
    };
    uint64_t info = 0;
    uint64_t infoOff = 0;
    for (uint64_t off : kAimInfoCandidates) {
        uint64_t cand = ReadAddr<uint64_t>(localPawn + off);
        if (!isValidPtr(cand)) continue;
        Vector3 origin = ReadAddr<Vector3>(cand + GameOffsets::HitInfoStartPosition);
        bool originOk = isfinite(origin.x) && isfinite(origin.y) && isfinite(origin.z) &&
                        !(origin.x == 0.0f && origin.y == 0.0f && origin.z == 0.0f);
        if (!info) { info = cand; infoOff = off; }
        if (originOk) { info = cand; infoOff = off; break; }
    }
    if (!isValidPtr(info)) {
        static uint64_t sNoInfoLogMs = 0;
        if (now - sNoInfoLogMs > 3000) {
            sNoInfoLogMs = now;
            log_user("[SILENT] no aiming info (localPawn=0x%llx)\n",
                     (unsigned long long)localPawn);
        }
        return;
    }
    if (gSilentAimPtr.load(std::memory_order_relaxed) != info) {
        gSilentAimPtr.store(info, std::memory_order_relaxed);
        if (!gSilentAimPtrLogged) {
            gSilentAimPtrLogged = true;
            log_user("[SILENT] aiming info resolved: 0x%llx\n",
                     (unsigned long long)info);
        }
    }

    SilentDumpHitInfo(info, localPawn);

    uint64_t headTransform = getHead(targetPawn);
    Vector3 head = isValidPtr(headTransform)
        ? getPositionExt(headTransform) : Vector3::zero();
    if (!isfinite(head.x) || !isfinite(head.y) || !isfinite(head.z) ||
        (head.x == 0.0f && head.y == 0.0f && head.z == 0.0f)) {
        return;
    }

    Vector3 target = head;
    if (gPrefs.aimPos == 0) {
        uint64_t chestTransform = getBone(targetPawn, (int)GameOffsets::PlayerChestNode);
        Vector3 chest = isValidPtr(chestTransform)
            ? getPositionExt(chestTransform) : Vector3::zero();
        Vector3 axis = head - chest;
        float axisLen = Vector3::Magnitude(axis);
        if (isfinite(axisLen) && axisLen > 0.05f) {
            target = head + axis * (0.03f / axisLen);
        } else {
            target.y += 0.03f;
        }
    } else if (gPrefs.aimPos == 1) {
        uint64_t neckTransform = getBone(targetPawn, (int)GameOffsets::PlayerNeckNode);
        Vector3 neck = isValidPtr(neckTransform)
            ? getPositionExt(neckTransform) : Vector3::zero();
        target = (isfinite(neck.x) && isfinite(neck.y) && isfinite(neck.z) &&
                  !(neck.x == 0.0f && neck.y == 0.0f && neck.z == 0.0f))
            ? neck : Vector3(head.x, head.y - 0.12f, head.z);
    } else {
        uint64_t chestTransform = getBone(targetPawn, (int)GameOffsets::PlayerChestNode);
        Vector3 chest = isValidPtr(chestTransform)
            ? getPositionExt(chestTransform) : Vector3::zero();
        target = (isfinite(chest.x) && isfinite(chest.y) && isfinite(chest.z) &&
                  !(chest.x == 0.0f && chest.y == 0.0f && chest.z == 0.0f))
            ? chest : Vector3(head.x, head.y - 0.32f, head.z);
    }

    Vector3 start = ReadAddr<Vector3>(info + GameOffsets::HitInfoStartPosition);
    if (!isfinite(start.x) || !isfinite(start.y) || !isfinite(start.z)) {
        uint64_t myHead = getHead(localPawn);
        start = isValidPtr(myHead) ? getPositionExt(myHead) : Vector3::zero();
    }
    if (!isfinite(start.x) || !isfinite(start.y) || !isfinite(start.z) ||
        (start.x == 0.0f && start.y == 0.0f && start.z == 0.0f)) {
        return;
    }

    Vector3 targetVel = Vector3::zero();
    uint64_t targetCct = ReadAddr<uint64_t>(targetPawn + GameOffsets::PlayerPhysicalCCT);
    if (isValidPtr(targetCct)) {
        targetVel = ReadAddr<Vector3>(targetCct + GameOffsets::PhysicalCCTVelocity);
        if (!isfinite(targetVel.x) || !isfinite(targetVel.y) || !isfinite(targetVel.z)) {
            targetVel = Vector3::zero();
        }
    }

    Vector3 localVel = Vector3::zero();
    uint64_t localCct = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerPhysicalCCT);
    if (isValidPtr(localCct)) {
        localVel = ReadAddr<Vector3>(localCct + GameOffsets::PhysicalCCTVelocity);
        if (!isfinite(localVel.x) || !isfinite(localVel.y) || !isfinite(localVel.z)) {
            localVel = Vector3::zero();
        }
    }

    // Track the target bone's own velocity. The writer extrapolates from the
    // last snapshot, so a target that keeps moving between snapshots is still
    // aimed at its current position. A teleport (speed above the fuse) drops
    // the snapshot instead of writing a garbage direction.
    static uint64_t sBonePawn = 0;
    static uint64_t sBoneLastMs = 0;
    static Vector3 sBoneLast = Vector3::zero();
    static Vector3 sBoneVel = Vector3::zero();
    if (sBonePawn != targetPawn) {
        sBonePawn = targetPawn;
        sBoneLastMs = 0;
        sBoneLast = Vector3::zero();
        sBoneVel = Vector3::zero();
    }
    Vector3 boneVel = sBoneVel;
    if (sBoneLastMs != 0 && now > sBoneLastMs) {
        float dt = (float)(now - sBoneLastMs) / 1000.0f;
        if (dt > 0.001f && dt < 0.5f) {
            Vector3 inst = (target - sBoneLast) / dt;
            float speed = Vector3::Magnitude(inst);
            if (isfinite(speed) && speed <= kSilentMaxBoneSpeed) {
                sBoneVel = sBoneVel * 0.65f + inst * 0.35f;
                boneVel = sBoneVel;
            } else {
                sBoneVel = Vector3::zero();
                boneVel = Vector3::zero();
            }
        }
    }
    sBoneLast = target;
    sBoneLastMs = now;

    // Donor fuses PhysX and per-bone velocity 50/50; the fused vector drives
    // both sub-frame prediction and bullet lead. Using them separately
    // double-counted movement and made moving targets miss.
    Vector3 fusedVel = targetVel * 0.5f + boneVel * 0.5f;
    float fusedSpeed = Vector3::Magnitude(fusedVel);
    if (fusedSpeed > 15.0f) fusedVel = fusedVel * (15.0f / fusedSpeed);

    SilentSnapshot snap;
    snap.startPos = start;
    snap.rawPos = target;
    snap.targetVel = fusedVel;
    snap.localVel = localVel;
    snap.boneVel = fusedVel;
    snap.bulletSpeed = kSilentBulletSpeed;
    snap.timeMs = now;
    snap.posMode = gPrefs.aimPos;
    {
        std::lock_guard<std::mutex> lock(gSilentLock);
        gSilentSnap = snap;
    }
    gSilentHasData.store(true, std::memory_order_release);

    uint8_t firingNow = ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerUGCStartFiring);
    uint8_t preparing = ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsPrepareAttack);
    if (firingNow != 0 || preparing != 0)
        gSilentFiringUntilMs.store(now + kSilentFireWindowMs, std::memory_order_relaxed);
    const bool inFireWindow = now < gSilentFiringUntilMs.load(std::memory_order_relaxed);

    Vector3 dir = SilentAimVelocity(snap, target);
    float dirLen = Vector3::Magnitude(dir);
    if (dirLen > 1e-4f) {
        // Minhduchehe writes a normalized direction; the game reuses +0x40 as a
        // unit ray. Two writes per tick is enough (32 polluted non-fire paths).
        dir.x /= dirLen; dir.y /= dirLen; dir.z /= dirLen;
        int burst = inFireWindow ? 4 : 2;
        for (int i = 0; i < burst; i++) SilentWriteDir(info, dir);
    }

    if (now - gSilentLastLogMs >= 2000) {
        gSilentLastLogMs = now;
        log_user("[SILENT] target=0x%llx pos=%d start=(%.2f,%.2f,%.2f) aim=(%.2f,%.2f,%.2f) "
                 "vel=(%.2f,%.2f,%.2f) bone=(%.2f,%.2f,%.2f) writes=%llu fail=%llu "
                 "bursts=%llu fire=%d prep=%d\n",
                 (unsigned long long)targetPawn, gPrefs.aimPos,
                 start.x, start.y, start.z, target.x, target.y, target.z,
                 targetVel.x, targetVel.y, targetVel.z,
                 boneVel.x, boneVel.y, boneVel.z,
                 (unsigned long long)gSilentWrites.load(std::memory_order_relaxed),
                 (unsigned long long)gSilentWriteFails.load(std::memory_order_relaxed),
                 (unsigned long long)gSilentFireBursts.load(std::memory_order_relaxed),
                 inFireWindow ? 1 : 0, preparing != 0 ? 1 : 0);
    }
}

} // namespace

bool FeatureSilentAimEnabled(void) {
    return gPrefs.silentAim;
}

void FeatureSyncPreferences(void) {
    if (++gSyncTick < 8) return;
    gSyncTick = 0;

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    bool wasSilent = gPrefs.silentAim;
    gPrefs.silentAim   = [d boolForKey:@"renew.silentAim"];
    if (wasSilent != gPrefs.silentAim) {
        log_user("[SILENT] preference %s\n", gPrefs.silentAim ? "ON" : "OFF");
    }
    gPrefs.backJump    = [d boolForKey:@"renew.backJump"];
    gPrefs.telaParada  = [d boolForKey:@"renew.telaParada"];
    gPrefs.speed       = [d boolForKey:@"renew.speed"];
    gPrefs.speedLite   = [d boolForKey:@"renew.speedLite"];
    gPrefs.speedTimer  = [d boolForKey:@"renew.speedTimer"];
    gPrefs.highCamera  = [d boolForKey:@"renew.highCamera"];

    float level = [d floatForKey:@"renew.speedLiteLevel"];
    gPrefs.speedLiteLevel = (level >= 0.0f && level <= 10.0f) ? (int)level : 3;

    float aimPos = [d floatForKey:@"renew.aimPos"];
    gPrefs.aimPos = (aimPos >= 0.0f && aimPos <= 3.0f) ? (int)aimPos : 0;

    float cam = [d floatForKey:@"renew.highCameraLevel"];
    if (!(cam >= 1.0f)) cam = 1.0f;
    if (cam > 100.0f) cam = 100.0f;
    gPrefs.highCameraLevel = cam;

    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, AnyWriteFeatureEnabled());
}

void FeatureTick(uint64_t localPawn, uint64_t targetPawn) {
    cofi_extmod_log_watch();
    FeatureSyncPreferences();
    if (!gPrefs.silentAim &&
        (gSilentStarted.load(std::memory_order_relaxed) ||
         gSilentHasData.load(std::memory_order_relaxed))) {
        SilentStop();
    }
    if (!AnyWriteFeatureEnabled()) return;

    TickSpeed(localPawn);
    TickSpeedTimer();
    TickTelaParada(localPawn);
    TickBackJump();
    TickHighCamera(localPawn);
    TickSilentAim(localPawn, targetPawn);
}

void FeatureReset(void) {
    gPrefs.speed = false;
    gPrefs.speedLite = false;
    gPrefs.speedTimer = false;
    gPrefs.telaParada = false;
    gPrefs.backJump = false;
    gPrefs.highCamera = false;
    gPrefs.silentAim = false;
    SilentStop();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);

    TickSpeed(0);
    TickSpeedTimer();
    TickTelaParada(0);
    TickBackJump();
    TickHighCamera(0);
}
