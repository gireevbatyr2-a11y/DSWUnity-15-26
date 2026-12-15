#import "FeatureController.h"
#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "GameLogic.h"
#import "UnityMath.h"
#import "UMASkeleton.h"
#import "CpuGuard.h"
#import "../drawing_view/ESPDataCollector.h"
#import "../LogTextView.h"
extern "C" {
#import "../kexploit/krw.h"

}

#include <cmath>
#include <cstdio>
#include <cstring>
#include <atomic>
#include <chrono>
#include <mutex>
#include <thread>
#include <unordered_map>

#include <pthread/qos.h>


extern uint64_t ModuleBase;

void SilentAimDonorRun(uint64_t target, uint64_t localPawn, int posMode,
                       bool firing, uint64_t match, int headshotPercent,
                       bool boneRandom);
void SilentAimDonorReset(void);
uint64_t SilentAimDonorAimInfo(void);
extern uint64_t gEspCurrentMatch;

namespace {

struct FeatureState {
    bool silentAim = false;
    bool backJump = false;
    bool telaParada = false;
    bool speed = false;
    bool speedLite = false;
    bool speedTimer = false;
    bool highCamera = false;
    bool noRecoil = false;
    bool invertGloo = false;
    bool fireSpeed = false;
    bool attrNoReload = false;
    bool attrWeaponSpeed = false;
    bool attrBigMag = false;
    bool attrRadar = false;
    bool downPlayer = false;
    bool downSelf = false;
    int  speedLiteLevel = 3;
    int  aimPos = 0;
    float highCameraLevel = 1.0f;
    float recoilControl = 100.0f;
    bool  silentLegit = false;
    bool  boneRandom = false;
    int   headshotPercent = 100;
};

FeatureState gPrefs;
unsigned int gSyncTick = 0;
std::atomic<uint64_t> gShotCounter{0};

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
// Gun feel: no recoil + spread scale
//
// WeaponGunFeelProfileData is the per-weapon CSV object the engine samples on
// every shot (recoil pitch/yaw scales and the spread curve values). The profile
// pointer hangs off the live weapon object at +0x4A0. We snapshot the numbers
// the first time a profile is seen and write scaled copies while the toggle is
// on; turning it off writes the originals back.
// ---------------------------------------------------------------------------
constexpr int kGunFeelSlots = 6;
constexpr int kGunFeelSpreadCount = 12;
constexpr int kGunFeelRecoilCount = 8;
constexpr uint64_t kGunFeelReapplyMs = 400;

struct GunFeelOrigin {
    uint64_t profile = 0;
    float spread[kGunFeelSpreadCount] = {};
    float recoil[kGunFeelRecoilCount] = {};
    bool enableRecoil = true;
    bool enableVisualRecoil = true;
    bool used = false;
};

GunFeelOrigin gGunFeel[kGunFeelSlots];
int gGunFeelCursor = 0;
uint64_t gGunFeelLastProfile = 0;
uint64_t gGunFeelLastApplyMs = 0;
float gGunFeelLastScale = -1.0f;

const uint64_t kGunFeelSpreadOffsets[kGunFeelSpreadCount] = {
    GameOffsets::GunFeelHipSpreadStart,
    GameOffsets::GunFeelHipSpreadLimit,
    GameOffsets::GunFeelHipSpreadStepPerShot,
    GameOffsets::GunFeelHipSpreadStepPerSecond,
    GameOffsets::GunFeelHipSpreadClampMax,
    GameOffsets::GunFeelHipSpreadClampMin,
    GameOffsets::GunFeelAdsSpreadStart,
    GameOffsets::GunFeelAdsSpreadLimit,
    GameOffsets::GunFeelAdsSpreadStepPerShot,
    GameOffsets::GunFeelAdsSpreadStepPerSecond,
    GameOffsets::GunFeelAdsSpreadClampMax,
    GameOffsets::GunFeelAdsSpreadClampMin,
};

const uint64_t kGunFeelRecoilOffsets[kGunFeelRecoilCount] = {
    GameOffsets::GunFeelHipRecoilPitchScale,
    GameOffsets::GunFeelHipRecoilYawScale,
    GameOffsets::GunFeelAdsRecoilPitchScale,
    GameOffsets::GunFeelAdsRecoilYawScale,
    GameOffsets::GunFeelHipRecoilPitchMax,
    GameOffsets::GunFeelHipRecoilYawMax,
    GameOffsets::GunFeelAdsRecoilPitchMax,
    GameOffsets::GunFeelAdsRecoilYawMax,
};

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
           gPrefs.highCamera || gPrefs.noRecoil ||
           gPrefs.invertGloo || gPrefs.fireSpeed ||
           gPrefs.attrNoReload || gPrefs.attrWeaponSpeed ||
           gPrefs.attrBigMag || gPrefs.attrRadar ||
           gPrefs.downPlayer;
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

GunFeelOrigin *GunFeelSlotFor(uint64_t profile) {
    for (int i = 0; i < kGunFeelSlots; i++) {
        if (gGunFeel[i].used && gGunFeel[i].profile == profile) return &gGunFeel[i];
    }
    GunFeelOrigin *slot = &gGunFeel[gGunFeelCursor];
    gGunFeelCursor = (gGunFeelCursor + 1) % kGunFeelSlots;

    slot->profile = profile;
    slot->used = true;
    for (int i = 0; i < kGunFeelSpreadCount; i++) {
        slot->spread[i] = ReadAddr<float>(profile + kGunFeelSpreadOffsets[i]);
    }
    for (int i = 0; i < kGunFeelRecoilCount; i++) {
        slot->recoil[i] = ReadAddr<float>(profile + kGunFeelRecoilOffsets[i]);
    }
    slot->enableRecoil = ReadAddr<uint8_t>(profile + GameOffsets::GunFeelEnableRecoil) != 0;
    slot->enableVisualRecoil =
        ReadAddr<uint8_t>(profile + GameOffsets::GunFeelEnableVisualRecoil) != 0;
    return slot;
}

void GunFeelRestoreAll(void) {
    for (int s = 0; s < kGunFeelSlots; s++) {
        GunFeelOrigin &slot = gGunFeel[s];
        if (!slot.used) continue;
        if (isValidPtr(slot.profile)) {
            for (int i = 0; i < kGunFeelSpreadCount; i++) {
                FeatureWrite<float>(slot.profile + kGunFeelSpreadOffsets[i], slot.spread[i]);
            }
            for (int i = 0; i < kGunFeelRecoilCount; i++) {
                FeatureWrite<float>(slot.profile + kGunFeelRecoilOffsets[i], slot.recoil[i]);
            }
            FeatureWrite<uint8_t>(slot.profile + GameOffsets::GunFeelEnableRecoil,
                                  slot.enableRecoil ? 1 : 0);
            FeatureWrite<uint8_t>(slot.profile + GameOffsets::GunFeelEnableVisualRecoil,
                                  slot.enableVisualRecoil ? 1 : 0);
        }
        slot = GunFeelOrigin();
    }
    gGunFeelCursor = 0;
    gGunFeelLastProfile = 0;
    gGunFeelLastScale = -1.0f;
}

// No recoil: FF keeps two rotations on the player — the input/aim quaternion
// (PlayerAimRotation 0x614, written by the touch layer and by aim assist) and
// the runtime m_CurrentAimRotation (0x1A8C) the camera follows. Recoil is an
// offset the game adds to the runtime copy, so when the two differ by a small
// angle (a kick, not a turn) the runtime copy is snapped back to the input
// one. Freezing the input quaternion instead (fix91) locked the camera, so the
// input copy is never touched here.
static float QuatAngleDeg(const Quaternion &a, const Quaternion &b) {
    float dot = a.x * b.x + a.y * b.y + a.z * b.z + a.w * b.w;
    dot = fabsf(dot);
    if (dot > 1.0f) dot = 1.0f;
    return 2.0f * acosf(dot) * (180.0f / (float)M_PI);
}

// Gun-feel profile: WeaponGunFeelProfileData.enableRecoil (0x214) is the byte
// ABMDCDGBDGO checks before it applies any kick (0x5C724D4 bails unless it is
// exactly 1), and enableVisualRecoil (0x215) drives the gun model kick.
// enableLegacyCameraShake (0x217) is the camera shake. This is the iOS form of
// OpenBrMods' weapon-recoil write: one flag on the weapon's data object.
struct RecoilProfileBackup {
    uint64_t profile;
    uint8_t recoil;
    uint8_t visual;
    uint8_t shake;
};
constexpr int kRecoilProfileBackups = 6;
RecoilProfileBackup gRecoilBackups[kRecoilProfileBackups];
int gRecoilBackupCount = 0;

void RestoreRecoilProfiles(void) {
    for (int i = 0; i < gRecoilBackupCount; i++) {
        const RecoilProfileBackup &backup = gRecoilBackups[i];
        if (!isValidPtr(backup.profile)) continue;
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableRecoil, backup.recoil);
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableVisualRecoil,
                              backup.visual);
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableLegacyCameraShake,
                              backup.shake);
    }
    gRecoilBackupCount = 0;
}

static bool DisableRecoilProfile(uint64_t profile) {
    if (!isValidPtr(profile)) return false;
    uint8_t enable = ReadAddr<uint8_t>(profile + GameOffsets::GunFeelEnableRecoil);
    uint8_t visual = ReadAddr<uint8_t>(profile + GameOffsets::GunFeelEnableVisualRecoil);
    if (enable > 1 || visual > 1) return false;

    bool known = false;
    for (int i = 0; i < gRecoilBackupCount; i++) {
        if (gRecoilBackups[i].profile == profile) {
            known = true;
            break;
        }
    }
    if (!known && gRecoilBackupCount < kRecoilProfileBackups) {
        RecoilProfileBackup &backup = gRecoilBackups[gRecoilBackupCount++];
        backup.profile = profile;
        backup.recoil = enable;
        backup.visual = visual;
        backup.shake = ReadAddr<uint8_t>(profile + GameOffsets::GunFeelEnableLegacyCameraShake);
    }

    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableRecoil, 0);
    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableVisualRecoil, 0);
    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableLegacyCameraShake, 0);
    return true;
}

static uint64_t ResolveWeapon(uint64_t localPawn) {
    // The donor (silenttipa WeaponOnHand) patches Player.ActiveUISightingWeapon
    // at 0x600, not the 0x17E8 entity: 0x17E8's fire component carries a zero
    // tangent on this build, so writing it was a no-op.
    uint64_t weapon = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerActiveSightingWeapon);
    if (isValidPtr(weapon)) return weapon;
    weapon = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerCurrentWeapon);
    if (isValidPtr(weapon)) return weapon;
    uint64_t inventory = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerInventoryManager);
    if (!isValidPtr(inventory)) return 0;
    uint64_t item = ReadAddr<uint64_t>(inventory + GameOffsets::InventoryItemOnHand);
    return isValidPtr(item) ? item : 0;
}

// Read-only recoil probe. No writes at all, so the camera is never touched.
//
// The provider rejects a whole read when any page in it fails to map, so a
// 0x900-byte weapon read silently produced nothing before. Every region is now
// read page by page and only the pages that resolved are compared.
static constexpr uint64_t kProbePage = 0x1000;

static size_t ReadRegionPartial(uint64_t base, uint8_t *out, size_t size) {
    if (!isValidPtr(base) || !out || size == 0) return 0;
    size_t done = 0;
    while (done < size) {
        uint64_t addr = base + done;
        size_t offsetInPage = (size_t)(addr & (kProbePage - 1));
        size_t chunk = kProbePage - offsetInPage;
        if (chunk > size - done) chunk = size - done;
        if (!phantom_read_bytes(addr, out + done, chunk)) {
            memset(out + done, 0, chunk);
            break;
        }
        done += chunk;
    }
    return done;
}

struct ProbeRegion {
    uint8_t prev[0x900];
    bool valid;
    uint64_t base;
};

static ProbeRegion sWeaponProbe = {};
static ProbeRegion sPlayerProbe = {};
static ProbeRegion sCameraProbe = {};
static ProbeRegion sShakeProbe = {};
static ProbeRegion sPostProbe = {};

static void DiffRegion(const char *tag, ProbeRegion *region, uint64_t base, int size, int budget) {
    if (!isValidPtr(base)) return;
    if (region->base != base) {
        region->base = base;
        region->valid = false;
    }
    uint8_t current[0x900];
    size_t got = ReadRegionPartial(base, current, (size_t)size);
    if (got == 0) return;
    if (!region->valid) {
        memcpy(region->prev, current, (size_t)size);
        region->valid = true;
        return;
    }
    int left = budget;
    for (int off = 0; off + 4 <= size && left > 0; off += 4) {
        uint32_t before = 0, after = 0;
        memcpy(&before, region->prev + off, 4);
        memcpy(&after, current + off, 4);
        if (before == after) continue;
        float fBefore = 0.0f, fAfter = 0.0f;
        memcpy(&fBefore, &before, 4);
        memcpy(&fAfter, &after, 4);
        log_user("[RDIFF] %s +0x%03x %08x->%08x  f %.4f->%.4f\n", tag, off, before, after,
                 fBefore, fAfter);
        left--;
    }
    memcpy(region->prev, current, (size_t)size);
}

static void LogQuat(const char *tag, uint64_t base, uint64_t offset) {
    Quaternion q = ReadAddr<Quaternion>(base + offset);
    log_user("[SHOT] %s %.5f %.5f %.5f %.5f\n", tag, q.x, q.y, q.z, q.w);
}

// No recoil, ported from the OB55 donor kgzgxkhdk-commits/silenttipa.
//
// The gun-feel stack (weapon+0x498 calculator, weapon+0x4A0 profile) is never
// built in this mode because GameModeSetting.EnableGunFeelSystem is 0, so the
// profile flags cannot carry the fix. The donor clears the weapon-level bool
// HBIBDMMOOOK.NBLAHOMKIBK (0x548) instead, and scales the per-shot tangent
// theta on the fire component (weapon+0x80 -> +0x18) for the slider.
static uint64_t sFlagWeapon = 0;
static bool sFlagOriginal = false;
static uint64_t sTangentComp = 0;
static float sTangentOriginal = 0.0f;
static bool sTangentValid = false;

static void RestoreNoRecoilFlag(void) {
    if (isValidPtr(sFlagWeapon)) {
        FeatureWrite<bool>(sFlagWeapon + GameOffsets::WeaponNoRecoilFlag, sFlagOriginal);
    }
    sFlagWeapon = 0;
    sFlagOriginal = false;
    if (isValidPtr(sTangentComp) && sTangentValid) {
        FeatureWrite<float>(sTangentComp + GameOffsets::WeaponTangentTheta, sTangentOriginal);
    }
    sTangentComp = 0;
    sTangentValid = false;
    sTangentOriginal = 0.0f;
}

void TickNoRecoil(uint64_t localPawn) {
    static uint64_t sLastDiagMs = 0;
    static uint64_t sLastWeapon = 0;
    static uint64_t sDiffLastMs = 0;
    static float sLastSmartFire = 0.0f;
    static float sLastFireBtn = 0.0f;
    uint64_t now = SilentNowMs();

    if (!gPrefs.noRecoil) {
        RestoreNoRecoilFlag();
        RestoreRecoilProfiles();
        return;
    }
    if (!isValidPtr(localPawn)) return;

    uint64_t weapon = ResolveWeapon(localPawn);
    uint64_t feel = 0, profileA = 0, profileB = 0, skin = 0;
    uint64_t owner = 0;
    bool patched = false;

    if (isValidPtr(weapon)) {
        // Weapon-level switch first: it is the one the donor proved works
        // without a gun-feel profile. 0x548 only changes on weapon swap.
        if (sFlagWeapon != weapon) {
            RestoreNoRecoilFlag();
            sFlagWeapon = weapon;
            sFlagOriginal = ReadAddr<bool>(weapon + GameOffsets::WeaponNoRecoilFlag);
        }
        // The flag is a hard switch: HBIBDMMOOOK.IDPCEMAPGJB tail-calls the
        // owner's recoil apply when it is 1 (disasm 0x5C15EA4), so it can only
        // express on/off. At 100% control it is the clean full kill; below that
        // the recoil has to stay enabled or there is nothing left to scale.
        bool killAll = gPrefs.recoilControl >= 99.5f;
        bool flagNow = ReadAddr<bool>(weapon + GameOffsets::WeaponNoRecoilFlag);
        if (killAll) {
            if (flagNow) FeatureWrite<bool>(weapon + GameOffsets::WeaponNoRecoilFlag, false);
        } else if (flagNow != sFlagOriginal) {
            FeatureWrite<bool>(weapon + GameOffsets::WeaponNoRecoilFlag, sFlagOriginal);
        }
        // Slider: donor formula 0.0174825 * (1 - control/100), so control=100
        // is full no-recoil and control=0 is stock. Guard is the donor's own
        // (finite, |v| <= 1) so a subclass whose 0x18 is a bool or a pointer is
        // left alone instead of being overwritten.
        uint64_t comp = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponFireComponent);
        if (isValidPtr(comp)) {
            if (sTangentComp != comp) {
                if (isValidPtr(sTangentComp) && sTangentValid) {
                    FeatureWrite<float>(sTangentComp + GameOffsets::WeaponTangentTheta,
                                        sTangentOriginal);
                }
                sTangentComp = comp;
                float cur = ReadAddr<float>(comp + GameOffsets::WeaponTangentTheta);
                sTangentValid = std::isfinite(cur) && fabsf(cur) <= 1.0f;
                sTangentOriginal = sTangentValid ? cur : 0.0f;
                log_user("[NORECOIL] tangent comp=0x%llx raw=%.6f ok=%d\n",
                         (unsigned long long)comp, cur, sTangentValid ? 1 : 0);
            }
            if (sTangentValid) {
                float target = 0.0174825f * (1.0f - gPrefs.recoilControl / 100.0f);
                float cur = ReadAddr<float>(comp + GameOffsets::WeaponTangentTheta);
                if (std::isfinite(cur) && fabsf(cur - target) > 1e-5f) {
                    FeatureWrite<float>(comp + GameOffsets::WeaponTangentTheta, target);
                }
            }
        }
    }

    if (isValidPtr(weapon)) {
        owner = ReadAddr<uint64_t>(weapon + 0x60);
        feel = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelRecoilState);
        skin = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponSkinData);
        if (isValidPtr(feel)) {
            profileA = ReadAddr<uint64_t>(feel + GameOffsets::GunFeelProfilePrimary);
            profileB = ReadAddr<uint64_t>(feel + GameOffsets::GunFeelProfileSecondary);
            patched |= DisableRecoilProfile(profileA);
            patched |= DisableRecoilProfile(profileB);
        }
        uint64_t weaponProfile = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelProfile);
        patched |= DisableRecoilProfile(weaponProfile);
    }

    if (weapon != sLastWeapon) {
        sLastWeapon = weapon;
        if (isValidPtr(weapon)) {
            log_user("[NORECOIL] weapon=0x%llx owner=0x%llx ownerIsLocal=%d feel=0x%llx skin=0x%llx\n",
                     (unsigned long long)weapon, (unsigned long long)owner,
                     owner == localPawn ? 1 : 0, (unsigned long long)feel,
                     (unsigned long long)skin);
        }
    }

    if (now - sDiffLastMs >= 100) {
        sDiffLastMs = now;
        float smartFire = ReadAddr<float>(localPawn + GameOffsets::PlayerLastSmartFireTime);
        float fireBtn = ReadAddr<float>(localPawn + GameOffsets::PlayerLastFireBtnDownTime);
        bool shot = (smartFire != sLastSmartFire && smartFire > 0.0f) ||
                    (fireBtn != sLastFireBtn && fireBtn > 0.0f);
        sLastSmartFire = smartFire;
        sLastFireBtn = fireBtn;

        uint64_t camera = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerFollowCamera);
        uint64_t shake = isValidPtr(camera)
                             ? ReadAddr<uint64_t>(camera + GameOffsets::FollowCameraShakeState)
                             : 0;

        static uint64_t sFireLogMs = 0;
        if (now - sFireLogMs >= 1000) {
            sFireLogMs = now;
            uint64_t w = ResolveWeapon(localPawn);
            uint64_t at = isValidPtr(localPawn)
                ? ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes) : 0;
            log_user("[FIRE] dead=%d firing=%d prep=%d shots=%llu weapon=0x%llx ammo=%d\n",
                     (int)ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsDead),
                     (int)ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerUGCStartFiring),
                     (int)ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsPrepareAttack),
                     (unsigned long long)FeatureShotCounter(),
                     (unsigned long long)w,
                     isValidPtr(at) ? (int)ReadAddr<int32_t>(at + GameOffsets::PlayerAttributesAmmoClip) : -1);
        }

        if (shot) {
            gShotCounter.fetch_add(1, std::memory_order_relaxed);
            log_user("[SHOT] #%llu smart=%.3f btn=%.3f\n",
                     (unsigned long long)gShotCounter.load(std::memory_order_relaxed),
                     smartFire, fireBtn);
            LogQuat("aim0x614", localPawn, GameOffsets::PlayerAimRotation);
            LogQuat("cam0x1A8C", localPawn, GameOffsets::PlayerCurrentAimRotation);
            if (isValidPtr(camera)) {
                LogQuat("camQuat0x150", camera, GameOffsets::FollowCameraAimQuaternion);
                log_user("[SHOT] camOff back=%.4f a8=%.4f ac=%.4f\n",
                         ReadAddr<float>(camera + 0x80), ReadAddr<float>(camera + 0xA8),
                         ReadAddr<float>(camera + 0xAC));
            }
            if (isValidPtr(weapon)) {
                log_user("[SHOT] w4b0..bc %.5f %.5f %.5f %.5f tss4a8=0x%llx\n",
                         ReadAddr<float>(weapon + GameOffsets::WeaponRecoilFloat0),
                         ReadAddr<float>(weapon + GameOffsets::WeaponRecoilFloat1),
                         ReadAddr<float>(weapon + GameOffsets::WeaponRecoilFloat2),
                         ReadAddr<float>(weapon + GameOffsets::WeaponRecoilFloat3),
                         (unsigned long long)ReadAddr<uint64_t>(
                             weapon + GameOffsets::WeaponRecoilTssSdtAccum));
                log_user("[SHOT] w644=%.5f w628obj=0x%llx skin=0x%llx hitShake=%d\n",
                         ReadAddr<float>(weapon + GameOffsets::WeaponFPPRecoilAccum),
                         (unsigned long long)ReadAddr<uint64_t>(
                             weapon + GameOffsets::WeaponRecoilTssSdt),
                         (unsigned long long)skin,
                         isValidPtr(skin)
                             ? ReadAddr<uint8_t>(skin + GameOffsets::SkinHitShakeEnabled) : -1);
            }
            if (isValidPtr(shake)) {
                log_user("[SHOT] shake=0x%llx active=%d amp=%.4f dir=%.4f,%.4f\n",
                         (unsigned long long)shake,
                         ReadAddr<uint8_t>(shake + GameOffsets::ShakeActive),
                         ReadAddr<float>(shake + GameOffsets::ShakeAmplitude),
                         ReadAddr<float>(shake + GameOffsets::ShakeDirection),
                         ReadAddr<float>(shake + GameOffsets::ShakeDirection + 4));
            }
        }

        DiffRegion("wpn", &sWeaponProbe, weapon, 0x900, 4);
        DiffRegion("plr", &sPlayerProbe, localPawn + 0x1A60, 0xC0, 3);
        DiffRegion("ppu", &sPostProbe, localPawn + 0x400, 0x60, 2);
        DiffRegion("cam", &sCameraProbe, camera, 0x200, 3);
        DiffRegion("shk", &sShakeProbe, shake, 0x80, 3);
    }

    if (now - sLastDiagMs >= 1000) {
        sLastDiagMs = now;
        uint64_t camera = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerFollowCamera);
        uint64_t shake = isValidPtr(camera)
                             ? ReadAddr<uint64_t>(camera + GameOffsets::FollowCameraShakeState)
                             : 0;
        log_user("[NORECOIL] weapon=0x%llx feel=0x%llx prof=0x%llx patched=%d flag=%d ctl=%.0f "
                 "w600=0x%llx tan=%.6f rs=(%.4f,%.4f,%.4f,%.4f) head=%d recoil=%d visual=%d "
                 "w644=%.4f shake=0x%llx act=%d amp=%.4f shots=%llu\n",
                 (unsigned long long)weapon, (unsigned long long)feel,
                 isValidPtr(weapon)
                     ? (unsigned long long)ReadAddr<uint64_t>(
                           weapon + GameOffsets::WeaponGunFeelProfile) : 0ULL,
                 patched ? 1 : 0,
                 isValidPtr(weapon)
                     ? ReadAddr<bool>(weapon + GameOffsets::WeaponNoRecoilFlag) : -1,
                 gPrefs.recoilControl,
                 (unsigned long long)ReadAddr<uint64_t>(
                     localPawn + GameOffsets::PlayerActiveSightingWeapon),
                 [&]() -> float {
                     if (!isValidPtr(weapon)) return 0.0f;
                     uint64_t c = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponFireComponent);
                     return isValidPtr(c)
                                ? ReadAddr<float>(c + GameOffsets::WeaponTangentTheta) : 0.0f;
                 }(),
                 isValidPtr(weapon)
                     ? ReadAddr<float>(weapon + GameOffsets::WeaponRecoilState) : 0.0f,
                 isValidPtr(weapon)
                     ? ReadAddr<float>(weapon + GameOffsets::WeaponRecoilState + 4) : 0.0f,
                 isValidPtr(weapon)
                     ? ReadAddr<float>(weapon + GameOffsets::WeaponRecoilState + 8) : 0.0f,
                 isValidPtr(weapon)
                     ? ReadAddr<float>(weapon + GameOffsets::WeaponRecoilState + 12) : 0.0f,
                 gPrefs.headshotPercent,
                 isValidPtr(profileA)
                     ? ReadAddr<uint8_t>(profileA + GameOffsets::GunFeelEnableRecoil) : -1,
                 isValidPtr(profileA)
                     ? ReadAddr<uint8_t>(profileA + GameOffsets::GunFeelEnableVisualRecoil) : -1,
                 ReadAddr<float>(weapon + GameOffsets::WeaponFPPRecoilAccum),
                 (unsigned long long)shake,
                 isValidPtr(shake) ? ReadAddr<uint8_t>(shake + GameOffsets::ShakeActive) : -1,
                 isValidPtr(shake) ? ReadAddr<float>(shake + GameOffsets::ShakeAmplitude) : 0.0f,
                 (unsigned long long)gShotCounter.load(std::memory_order_relaxed));
    }
}

void TickSilentAim(uint64_t localPawn, uint64_t targetPawn) {
    if (!gPrefs.silentAim && !gPrefs.silentLegit) {
        SilentAimDonorReset();
        return;
    }
    if (!isValidPtr(localPawn)) return;
    // Shot clock for the burst lock. TickNoRecoil counts shots too but returns
    // early when No Recoil is off, and the lock has to work either way.
    {
        static uint64_t sPollMs = 0;
        static float sLastSmart = 0.0f, sLastBtn = 0.0f;
        uint64_t now = SilentNowMs();
        if (now - sPollMs >= 50) {
            sPollMs = now;
            float sm = ReadAddr<float>(localPawn + GameOffsets::PlayerLastSmartFireTime);
            float bt = ReadAddr<float>(localPawn + GameOffsets::PlayerLastFireBtnDownTime);
            if ((sm != sLastSmart && sm > 0.0f) || (bt != sLastBtn && bt > 0.0f)) {
                gShotCounter.fetch_add(1, std::memory_order_relaxed);
                // What the game itself holds in the ray right after the shot.
                // Equal to the written target direction means our write
                // survives the fire; a camera-flavoured direction means the
                // game rewrote it and the hit was resolved from its own ray.
                uint64_t info = SilentAimDonorAimInfo();
                if (isValidPtr(info)) {
                    Vector3 gd = ReadAddr<Vector3>(
                        info + GameOffsets::HitInfoRayDirection);
                    log_user("[SILENT-SHOT] ray=(%.3f,%.3f,%.3f) |r|=%.3f\n",
                             gd.x, gd.y, gd.z, sqrtf(gd.x * gd.x + gd.y * gd.y + gd.z * gd.z));
                }
            }
            sLastSmart = sm;
            sLastBtn = bt;
        }
    }
    bool firing = ReadAddr<uint8_t>(
        localPawn + GameOffsets::PlayerUGCStartFiring) != 0;
    SilentAimDonorRun(targetPawn, localPawn, gPrefs.aimPos, firing,
                      gEspCurrentMatch, gPrefs.headshotPercent,
                      gPrefs.boneRandom);
}

// ---------------------------------------------------------------------------
// PlayerAttributes modifier toggles
//
// Every field is a plain float/bool on Player + 0x768 (no TssSdt wrapper).
// The original value is captured on the first frame the toggle is on and
// written back when it goes off, so the game keeps its own numbers.
// ---------------------------------------------------------------------------
struct AttrPatch {
    uint64_t attrs = 0;
    float original = 0.0f;
    bool active = false;
};

static void AttrPatchFloat(uint64_t attrs, uint64_t offset, float value,
                           AttrPatch *state, bool on) {
    if (state->attrs != attrs) {
        state->attrs = attrs;
        state->active = false;
    }
    if (on) {
        if (!state->active) {
            state->original = ReadAddr<float>(attrs + offset);
            state->active = true;
        }
        float current = ReadAddr<float>(attrs + offset);
        if (!std::isfinite(current) || fabsf(current - value) > 1e-4f) {
            FeatureWrite<float>(attrs + offset, value);
        }
    } else if (state->active) {
        FeatureWrite<float>(attrs + offset, state->original);
        state->active = false;
    }
}

static void AttrPatchInt(uint64_t attrs, uint64_t offset, int value,
                         AttrPatch *state, bool on) {
    if (state->attrs != attrs) {
        state->attrs = attrs;
        state->active = false;
    }
    if (on) {
        if (!state->active) {
            state->original = (float)ReadAddr<int>(attrs + offset);
            state->active = true;
        }
        if (ReadAddr<int>(attrs + offset) != value) {
            FeatureWrite<int>(attrs + offset, value);
        }
    } else if (state->active) {
        FeatureWrite<int>(attrs + offset, (int)state->original);
        state->active = false;
    }
}

static void AttrPatchBool(uint64_t attrs, uint64_t offset, bool value,
                          AttrPatch *state, bool on) {
    if (state->attrs != attrs) {
        state->attrs = attrs;
        state->active = false;
    }
    if (on) {
        if (!state->active) {
            state->original = ReadAddr<uint8_t>(attrs + offset) ? 1.0f : 0.0f;
            state->active = true;
        }
        if ((ReadAddr<uint8_t>(attrs + offset) != 0) != value) {
            FeatureWrite<uint8_t>(attrs + offset, value ? 1 : 0);
        }
    } else if (state->active) {
        FeatureWrite<uint8_t>(attrs + offset, state->original != 0.0f ? 1 : 0);
        state->active = false;
    }
}

AttrPatch sA_NoReload, sA_WeaponSpeed, sA_AmmoClip;
AttrPatch sA_MapTarget, sA_HudTarget, sA_Footstep;
AttrPatch sA_FootstepMax, sA_FootstepMin, sA_FootstepLimit;

uint64_t sLastAttrs = 0;
uint64_t sLastAttrsMs = 0;

void TickAttributes(uint64_t localPawn) {
    uint64_t attrs = isValidPtr(localPawn)
        ? ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes)
        : 0;
    if (isValidPtr(attrs)) {
        sLastAttrs = attrs;
        sLastAttrsMs = SilentNowMs();
    } else if (sLastAttrs && SilentNowMs() - sLastAttrsMs < 2000) {
        // Reset path: restore through the last known block, but only while it
        // is certainly still alive. A match teardown frees it, and writing a
        // float into a recycled object is a zone panic.
        attrs = sLastAttrs;
    }
    bool anyToggle = gPrefs.attrNoReload ||
        gPrefs.attrWeaponSpeed || gPrefs.attrBigMag ||
        gPrefs.attrRadar || gPrefs.downPlayer;
    if (!anyToggle && !sA_NoReload.active &&
        !sA_WeaponSpeed.active && !sA_AmmoClip.active &&
        !sA_MapTarget.active && !sA_HudTarget.active && !sA_Footstep.active &&
        !sA_FootstepMax.active && !sA_FootstepMin.active &&
        !sA_FootstepLimit.active) {
        return;
    }
    if (!isValidPtr(attrs)) return;

    AttrPatchBool(attrs, GameOffsets::PlayerAttributesShootNoReload,
                  true, &sA_NoReload, gPrefs.attrNoReload);
    AttrPatchFloat(attrs, GameOffsets::PlayerAttributesWeaponMoveSpeed,
                   1.35f, &sA_WeaponSpeed, gPrefs.attrWeaponSpeed);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesAmmoClip,
                 60, &sA_AmmoClip, gPrefs.attrBigMag);

    // Radar: the game's own enemy markers and footstep indicators are client
    // side talent flags - no world data has to be spoofed.
    AttrPatchBool(attrs, GameOffsets::PlayerAttributesMapTarget,
                  true, &sA_MapTarget, gPrefs.attrRadar);
    AttrPatchBool(attrs, GameOffsets::PlayerAttributesHudTarget,
                  true, &sA_HudTarget, gPrefs.attrRadar);
    AttrPatchBool(attrs, GameOffsets::PlayerAttributesFootstep,
                  true, &sA_Footstep, gPrefs.attrRadar);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesFootstepMaxDist,
                 120, &sA_FootstepMax, gPrefs.attrRadar);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesFootstepMinDist,
                 0, &sA_FootstepMin, gPrefs.attrRadar);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesFootstepLimit,
                 10, &sA_FootstepLimit, gPrefs.attrRadar);


    static uint64_t lastProbeMs = 0;
    uint64_t now = SilentNowMs();
    if (now - lastProbeMs >= 1000) {
        lastProbeMs = now;
        log_user("[ATTR] on=%d%d%d attrs=0x%llx noReload=%d dmgAdd=%.2f dmgScale=%.2f "
                 "wms=%.2f clip=%d\n",
                 gPrefs.attrNoReload, gPrefs.attrWeaponSpeed, gPrefs.attrBigMag,
                 (unsigned long long)attrs,
                 ReadAddr<uint8_t>(attrs + GameOffsets::PlayerAttributesShootNoReload),
                 ReadAddr<float>(attrs + GameOffsets::PlayerAttributesDamageAddition),
                 ReadAddr<float>(attrs + GameOffsets::PlayerAttributesDamageScale),
                 ReadAddr<float>(attrs + GameOffsets::PlayerAttributesWeaponMoveSpeed),
                 ReadAddr<int>(attrs + GameOffsets::PlayerAttributesAmmoClip));
    }
}

// ---------------------------------------------------------------------------
// Fire speed — PlayerAttributes fire-interval scales
//
// The weapon fire path multiplies the base interval by the scales at
// PlayerAttributes+0x258 and +0x270 (ARM64 ldr s0,[x19,#0x258] in the interval
// math, cross-checked against tttanh48-alt/luvdev-50m). Lower scale = faster.
// ---------------------------------------------------------------------------
AttrPatch sA_FireScale, sA_FireScaleTwo;
constexpr float kFireSpeedScale = 0.35f;

void TickFireSpeed(uint64_t localPawn) {
    uint64_t attrs = isValidPtr(localPawn)
        ? ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes)
        : 0;
    if (isValidPtr(attrs)) {
        sLastAttrs = attrs;
        sLastAttrsMs = SilentNowMs();
    } else if (sLastAttrs && SilentNowMs() - sLastAttrsMs < 2000) {
        attrs = sLastAttrs;
    }
    if (!gPrefs.fireSpeed && !sA_FireScale.active && !sA_FireScaleTwo.active) return;
    if (!isValidPtr(attrs)) return;

    AttrPatchFloat(attrs, GameOffsets::PlayerAttributesFireIntervalScale,
                   kFireSpeedScale, &sA_FireScale, gPrefs.fireSpeed);
    AttrPatchFloat(attrs, GameOffsets::PlayerAttributesFireIntervalScaleTwo,
                   kFireSpeedScale, &sA_FireScaleTwo, gPrefs.fireSpeed);
}

// ---------------------------------------------------------------------------
// Invert gloo wall
//
// The client decides the wall's position and rotation (server only owns the
// wall id, RepID and HP), and LevelIceWall stores that quaternion at 0x1F0 —
// LevelIceWall.SyncState(Vector3 pos, Quaternion rot, uint id) is what applies
// it. Walls are reached through MatchGame.m_ReplicationEntitis: every
// ReplicationEntity, read IceWall.LevelIceWall at +0x90, then validate the
// LevelIceWall by its own IceWall[] array at +0x138 (self-referencing, 1..8
// elements) and by a unit quaternion at 0x1F0.
//
// flip * rot is the donor transform flip (GOHANX1234/dripK hook_IceWallOnStart:
// Quaternion flip = {0,1,0,0}).
// ---------------------------------------------------------------------------
constexpr int kGlooSlots = 8;

struct GlooSlot {
    uint64_t wall = 0;
    Quaternion lastRef;    // orientation we flipped from
    Quaternion lastQ;      // value we wrote
    bool hasRef = false;
    bool used = false;
};

GlooSlot gGloo[kGlooSlots];
uint64_t gGlooLastScanMs = 0;

void GlooClearSlots(void) {
    for (int i = 0; i < kGlooSlots; i++) gGloo[i] = GlooSlot();
}

GlooSlot *GlooFind(uint64_t wall) {
    for (int i = 0; i < kGlooSlots; i++) {
        if (gGloo[i].used && gGloo[i].wall == wall) return &gGloo[i];
    }
    return nullptr;
}

GlooSlot *GlooAdd(uint64_t wall) {
    for (int i = 0; i < kGlooSlots; i++) {
        if (!gGloo[i].used) {
            gGloo[i] = GlooSlot();
            gGloo[i].wall = wall;
            gGloo[i].used = true;
            return &gGloo[i];
        }
    }
    return nullptr;
}

bool GlooSeen(uint64_t wall) { return GlooFind(wall) != nullptr; }

// The wall quaternion at LevelIceWall+0x1F0 is a cache the game writes FROM
// transform.rotation (0x5DD1950 get_position / 0x5DD1970 get_rotation -> str
// into 0x1E4 / 0x1F0), so writing it does nothing. The transform itself is
// baked at spawn and OnFixedUpdate only interpolates position, so the lever is
// the native Unity Transform behind Entity.m_CachedTransform (0x58): read its
// m_CachedPtr (0x10) and find the slot that holds the world quaternion.
int FindRotOffset(uint64_t nativeTf, const Quaternion &ref, bool haveRef) {
    if (haveRef) {
        for (int off = 0; off + 16 <= 0x100; off += 4) {
            Quaternion q = ReadAddr<Quaternion>(nativeTf + off);
            float norm = Quaternion::Norm(q);
            if (!std::isfinite(norm) || fabsf(norm - 1.0f) > 1e-3f) continue;
            if (fabsf(Quaternion::Dot(q, ref)) < 0.9999f) continue;
            return off;
        }
        return -1;
    }
    // No reference: accept the layout only when exactly one unit quaternion
    // exists in the header, so an unknown layout degrades to "no effect".
    int found = 0;
    int foundOff = -1;
    for (int off = 0x20; off + 16 <= 0x120; off += 4) {
        Quaternion q = ReadAddr<Quaternion>(nativeTf + off);
        float norm = Quaternion::Norm(q);
        if (!std::isfinite(norm) || fabsf(norm - 1.0f) > 1e-3f) continue;
        found++;
        foundOff = off;
    }
    return found == 1 ? foundOff : -1;
}

bool ReadKStr(uint64_t addr, char *out, int max) {
    int i = 0;
    while (i < max - 1) {
        uint32_t chunk = ReadAddr<uint32_t>(addr + i);
        for (int k = 0; k < 4 && i < max - 1; k++) {
            char c = (char)((chunk >> (8 * k)) & 0xff);
            if (c == 0) { out[i] = 0; return i > 0; }
            if (c < 0x20 || c > 0x7e) { out[i] = 0; return i > 0; }
            out[i++] = c;
        }
    }
    out[i] = 0;
    return i > 0;
}

bool ObjectClassName(uint64_t obj, char *out, int max) {
    out[0] = 0;
    if (!isValidPtr(obj)) return false;
    uint64_t klass = ReadAddr<uint64_t>(obj);
    if (!isValidPtr(klass)) return false;
    uint64_t name = ReadAddr<uint64_t>(klass + 0x10);
    if (!isValidPtr(name)) return false;
    return ReadKStr(name, out, max);
}

// LevelIceWall.LOKPKPFEMJD (0x5DD802C) copies the wall's own fields onto the
// transform on every run:
//   0x5DD8280 ldr s2,[x19,#0x1EC] / s1,[0x1E8] / s0,[0x1E4] -> set_position
//   0x5DD82A4 ldr s3,[x19,#0x1FC] / s2,[0x1F8] / s1,[0x1F4] / s0,[x19,#0x1F0]
//   0x5DD82B8 bl  Transform.set_rotation
// The rotation is re-applied every frame from that field, and writing the field
// loses the race, so the load block itself is rewritten: the five instructions
// below replace 0x5DD82A4..0x5DD82B4 and hand set_rotation (z, w, -x, -y),
// i.e. the wall's own rotation turned 180 degrees about Y.
extern "C" __attribute__((naked)) void CofiGlooFlipSeq(void) {
    __asm__ volatile(
        "ldr  q0, [x19, #0x1f0]\n\t"
        "ext  v1.16b, v0.16b, v0.16b, #8\n\t"
        "fneg v0.4s, v1.4s\n\t"
        "mov  v0.d[0], v1.d[0]\n\t"
        "mov  x1, #0\n\t"
        "ret\n\t");
}

static void GlooRotationPatch(bool on) {
    (void)on;
}

void FlipOneWall(uint64_t wall) {
    (void)wall;
}

void ScanGlooWalls(void) {
    static uint64_t lastLogMs = 0;
    static int wallsFound = 0;
    auto funnel = [&](const char *why, uint64_t a, uint64_t b, int32_t n) {
        uint64_t now = SilentNowMs();
        if (now - lastLogMs < 1000) return;
        lastLogMs = now;
        log_user("[GLOO] %s a=0x%llx b=0x%llx n=%d walls=%d\n", why,
                 (unsigned long long)a, (unsigned long long)b, n, wallsFound);
        wallsFound = 0;
    };
    if (!isValidPtr(ModuleBase)) return funnel("no-module", 0, 0, 0);
    uint64_t typeInfo = ReadAddr<uint64_t>(ModuleBase + GameOffsets::GameFacadeTypeInfo);
    if (!isValidPtr(typeInfo)) return funnel("no-typeinfo", ModuleBase, typeInfo, 0);
    uint64_t statics = ReadAddr<uint64_t>(typeInfo + GameOffsets::Il2CppClassStaticFields);
    if (!isValidPtr(statics)) return funnel("no-statics", typeInfo, statics, 0);
    uint64_t game = ReadAddr<uint64_t>(statics + GameOffsets::GameFacadeCurrentGame);
    if (!isValidPtr(game)) return funnel("no-game", statics, game, 0);

    uint64_t dict = ReadAddr<uint64_t>(game + GameOffsets::MatchGameReplicationEntities);
    if (!isValidPtr(dict)) return funnel("no-dict", game, dict, 0);
    funnel("scan", game, dict, 0);

    int entOk = 0, iceOk = 0;
    uint64_t capTotal = 0;
    char types[200];
    int typesLen = 0;
    types[0] = 0;

    // m_ReplicationEntitis (+0xC0) holds what the server replicates;
    // m_LReplicationEntitis (+0xC8) holds the local-only ones, which is where a
    // training-mode wall lives. Both are scanned.
    const uint64_t dictOffs[2] = {GameOffsets::MatchGameReplicationEntities,
                                  GameOffsets::MatchGameLocalReplicationEntities};
    for (int d = 0; d < 2; d++) {
        uint64_t dp = ReadAddr<uint64_t>(game + dictOffs[d]);
        if (!isValidPtr(dp)) continue;
        uint64_t entries = ReadAddr<uint64_t>(dp + GameOffsets::DictionaryEntries);
        int32_t count = ReadAddr<int32_t>(dp + GameOffsets::DictionaryCount);
        if (!isValidPtr(entries) || count <= 0 || count > 4096) continue;
        uint64_t capacity = ReadAddr<uint64_t>(entries + GameOffsets::ArrayLength);
        if (capacity == 0 || capacity > 4096) continue;
        capTotal += capacity;

        for (uint64_t i = 0; i < capacity; i++) {
            uint64_t entry = entries + GameOffsets::ArrayItems +
                             GameOffsets::BytePlayerEntrySize * i;
            int32_t hash = ReadAddr<int32_t>(entry);
            if (hash < 0) continue;
            uint64_t entity = ReadAddr<uint64_t>(entry + 0x10);
            if (!isValidPtr(entity)) continue;
            entOk++;

            char cls[48];
            bool named = ObjectClassName(entity, cls, sizeof(cls));
            if (!named) cls[0] = 0;

            if (typesLen < 8) {
                typesLen++;
                char one[36];
                snprintf(one, sizeof(one), " %s", cls[0] ? cls : "?");
                strncat(types, one, sizeof(types) - strlen(types) - 1);
            }

            // The local dict holds the view object directly: the class is
            // LevelIceWall, not the IceWall entity that wraps it.
            uint64_t wall = 0;
            if (strcmp(cls, "IceWall") == 0) {
                wall = ReadAddr<uint64_t>(entity + GameOffsets::IceWallLevelIceWall);
            } else if (strcmp(cls, "LevelIceWall") == 0) {
                wall = entity;
            } else {
                continue;
            }
            if (!isValidPtr(wall)) continue;
            iceOk++;

            wallsFound++;
            FlipOneWall(wall);
        }
    }

    if (entOk > 0) {
        static uint64_t lastDumpMs = 0;
        uint64_t now = SilentNowMs();
        if (now - lastDumpMs >= 2000) {
            lastDumpMs = now;
            log_user("[GLOO] hops ent=%d ice=%d cap=%llu%s\n",
                     entOk, iceOk, (unsigned long long)capTotal, types);
        }
    }
}

void TickGlooFlip(void) {
    GlooRotationPatch(gPrefs.invertGloo);
}

} // namespace

uint64_t FeatureShotCounter(void) {
    return gShotCounter.load(std::memory_order_relaxed);
}

bool FeatureSilentAimEnabled(void) {
    return gPrefs.silentAim || gPrefs.silentLegit;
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
    gPrefs.invertGloo  = [d boolForKey:@"renew.invertGloo"];
    gPrefs.fireSpeed   = [d boolForKey:@"renew.fireSpeed"];
    gPrefs.attrNoReload   = [d boolForKey:@"renew.attrNoReload"];
    gPrefs.attrWeaponSpeed= [d boolForKey:@"renew.attrWeaponSpeed"];
    gPrefs.attrBigMag     = [d boolForKey:@"renew.attrBigMag"];
    gPrefs.attrRadar      = [d boolForKey:@"renew.attrRadar"];
    gPrefs.downPlayer    = [d boolForKey:@"renew.downPlayer"];
    gPrefs.downSelf = [d boolForKey:@"renew.downSelf"];

    float level = [d floatForKey:@"renew.speedLiteLevel"];
    gPrefs.speedLiteLevel = (level >= 0.0f && level <= 10.0f) ? (int)level : 3;

    float aimPos = [d floatForKey:@"renew.aimPos"];
    gPrefs.aimPos = (aimPos >= 0.0f && aimPos <= 3.0f) ? (int)aimPos : 0;

    float cam = [d floatForKey:@"renew.highCameraLevel"];
    if (!(cam >= 1.0f)) cam = 1.0f;
    if (cam > 100.0f) cam = 100.0f;
    gPrefs.highCameraLevel = cam;

    bool wasNoRecoil = gPrefs.noRecoil;
    gPrefs.noRecoil = [d boolForKey:@"renew.noRecoil"];
    if (wasNoRecoil != gPrefs.noRecoil) {
        log_user("[NORECOIL] preference %s\n", gPrefs.noRecoil ? "ON" : "OFF");
    }
    gPrefs.silentLegit = [d boolForKey:@"renew.silentLegit"];
    gPrefs.boneRandom = [d boolForKey:@"renew.boneRandom"];
    int headPct = 100;
    if ([d objectForKey:@"renew.headshotPercent"] != nil) {
        headPct = (int)lroundf([d floatForKey:@"renew.headshotPercent"]);
    }
    if (headPct < 0) headPct = 0;
    if (headPct > 100) headPct = 100;
    gPrefs.headshotPercent = headPct;
    float recoilControl = 100.0f;
    if ([d objectForKey:@"renew.recoilControl"] != nil) {
        recoilControl = [d floatForKey:@"renew.recoilControl"];
    }
    if (!(recoilControl >= 0.0f)) recoilControl = 0.0f;
    if (recoilControl > 100.0f) recoilControl = 100.0f;
    gPrefs.recoilControl = recoilControl;

    static float sLoggedCtl = -1.0f;
    static int sLoggedHead = -1;
    static int sLoggedAimPos = -1;
    if (fabsf(recoilControl - sLoggedCtl) > 0.01f || headPct != sLoggedHead ||
        gPrefs.aimPos != sLoggedAimPos) {
        sLoggedCtl = recoilControl;
        sLoggedHead = headPct;
        sLoggedAimPos = gPrefs.aimPos;
        log_user("[SLIDER] recoil=%.0f headshot=%d%% legit=%d aimPos=%d\n",
                 recoilControl, headPct, gPrefs.silentLegit ? 1 : 0, gPrefs.aimPos);
    }

    bool anyFeature = AnyWriteFeatureEnabled();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, anyFeature);
    if (!gPrefs.noRecoil && gGunFeelLastProfile) {
        // The last feature may have just been switched off, which disarms the
        // write domain before FeatureTick's early return: arm it for the
        // restore so the weapon keeps its original recoil values.
        SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);
        GunFeelRestoreAll();
        SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, anyFeature);
    }
}

// The build ships IFix hot patches: every Player method starts with a
// GetPatch(id) lookup and runs the patched body instead of the shipped one.
// WrappersManagerImpl.GetPatch(0x7104B40) is
//     klass = [ModuleBase+0xBB481D0]; arr = [[klass+0xB8]];
//     if ([arr+0x18] <= id) return null;  return arr[0x20+8*id];
// so zeroing the wrapperArray length turns every lookup into null and the
// original, dump-verified code runs again.
static void DisableIFixPatchesOnce(void) {
    static bool done = false;
    if (done || !isValidPtr(ModuleBase)) return;
    uint64_t klass = ReadAddr<uint64_t>(ModuleBase + GameOffsets::IFixWrappersManager);
    if (!isValidPtr(klass)) return;
    uint64_t statics = ReadAddr<uint64_t>(klass + 0xB8);
    if (!isValidPtr(statics)) return;
    uint64_t array = ReadAddr<uint64_t>(statics);
    if (!isValidPtr(array)) return;
    int32_t length = ReadAddr<int32_t>(array + 0x18);
    if (length <= 0 || length > 0x40000) return;
    uint64_t hpPatch = length > 0x23BB
        ? ReadAddr<uint64_t>(array + 0x20 + 8 * 0x23BB) : 0;
    uint64_t maxHpPatch = length > 0x23BC
        ? ReadAddr<uint64_t>(array + 0x20 + 8 * 0x23BC) : 0;
    log_user("[IFIX] wrappers=%d get_CurHP=0x%llx get_MaxHP=0x%llx\n",
             length, (unsigned long long)hpPatch,
             (unsigned long long)maxHpPatch);
    FeatureWrite<int32_t>(array + 0x18, 0);
    done = true;
    log_user("[IFIX] patched methods disabled (array=0x%llx)\n",
             (unsigned long long)array);
}

// ---------------------------------------------------------------------------
// Transform write path shared by the root-level features (DownPlayer), for iOS
// arm64 il2cpp (Unity 2022). The donor that shaped the chain walk:
//   minhhai1356tq-sudo/dllexe  EspLines/Exploits/Exploit/EnemyPull360.cpp
//       One target, absolute position write, restore on release.
//
// OFFSET MAP — every hop, with the owning class:
//
//   COW.GamePlay.Player
//     +0x058  CachedTransform            (Transform*)  EntityCachedTransform
//     +0x259  IsFiring                   (bool)        PlayerUGCStartFiring
//     +0x3E8  MainCameraTransform        (Transform*)  PlayerMainCameraTransform
//     +0xE50  LastAimInfo                (HitInfo*)    PlayerLastAimInfo
//   COW.GamePlay.HitInfo
//     +0x040  RayDirection               (Vector3)     HitInfoRayDirection
//   AvatarManager
//     +0x028  UMAData                    (UMAData*)    UmaDataOffsetAvatarBase
//   UMA.UMAData
//     +0x138  UMASkeleton                (UMASkeleton*) UmaSkeletonOffset
//   UMA.UMASkeleton
//     +0x020  boneHashDataBackup         (List<BoneData*>) UmaBoneListOffset
//   System.Collections.Generic.List<BoneData*>
//     +0x010  _items                     (Il2CppArray*) UmaListItemsOffset
//     +0x018  _size                      (int32)       UmaListSizeOffset
//   Il2CppArray<BoneData*>
//     +0x020  first element              UmaArrayItemsOffset
//   UMA.BoneData
//     +0x010  boneNameHash               (int32)       UmaBoneNameHashOffset
//     +0x014  parentBoneNameHash         (int32)       UmaBoneParentHashOffset
//     +0x018  boneTransform              (Transform*)  UmaBoneTransformOffset
//   UnityEngine.Transform (managed wrapper)
//     +0x010  m_CachedPtr -> native Transform           UnityObjectCachedPtr
//   UnityEngine.Transform (native)
//     +0x038  TransformAccess*                          TransformAccess
//     +0x040  hierarchy index            (int32)       TransformIndex
//   TransformAccess (native)
//     +0x018  m_Transforms               (TMatrix[])   TransformData
//     +0x020  m_ParentIndices            (int32[])     TransformParents
//   TMatrix (0x30 bytes, local -> parent)
//     +0x000  position (Vector4, xyz used)
//     +0x010  rotation (Quaternion)
//     +0x020  scale    (Vector4, xyz used)
//
// Bone name hashes are Unity's Animator.StringToHash values and are stable
// across builds: head -2111735698, neck 96688289, hips 1529948125.
//
// Why the donor's world-position write cannot be copied literally: their
// 32-bit build exposes the world position on the transform object
// (transformObj + 0x20 -> matrix, position at matrix + 0x60/0x80). Ours only
// has the local matrix array, and GXGetPositionExt composes the parent chain.
// So the locked WORLD position is converted back into the bone's parent space
// (rotation + translation + scale of every ancestor) and written into the
// local matrix slot. Same end state, different arithmetic.
//
// Why a dedicated thread: the animation system rewrites bone transforms every
// frame. A 14 Hz write from the ESP tick (what fix149 shipped) is overwritten
// before the frame renders — that is exactly the "enemies do not move" report.
// The donor threads run at 1-6 ms; this one runs at 8 ms and honours
// FeatureCpuThrottled().
// ---------------------------------------------------------------------------
// DownPlayer + DownLocalPlayer — port of minhhai1356tq-sudo/builld-dll
// `Cheat/DownPlayer.cpp` and `Cheat/DownLocalPlayer.cpp`.
//
// The donor resolves a bone transform and writes that transform's own matrix
// slot in LOCAL space:
//
//   bone  = Read(entity + Root)
//   nat   = Read(bone + 0x8)            -> m_CachedPtr   (our 0x10)
//   acc   = Read(nat + 0x8)             -> TransformAccess (our 0x38)
//   index = Read(acc + 0x24)            -> TransformIndex (our 0x40)
//   list  = Read(acc + 0x14/0x18)       -> TransformData (our 0x18)
//   slot  = list + index * 0x30
//
// `UMASkeleton.SetPosition` in the shipped binary does the same thing from the
// other side: it looks the bone up by hash, then calls Transform.set_localPosition
// on `*(long*)(node + 0x18)`. So the matrix slot is the channel the game itself
// uses for a bone; nothing here needs the capsule or the entity transform.
//
// Two candidates are tried in order, because a UMA root bone can legitimately
// sit at (0,0,0) and move nothing: the root-most bone, then the hips bone.
// Donor loops:
//   DownPlayer: fire -> pick nearest on-screen head -> ApplyDown; else RestoreAll
//   DownLocalPlayer: capture once, hold original - 1.0 m, recapture past 2 m
constexpr uint64_t kDownTickMs = 6;
constexpr uint64_t kSelfTickMs = 10;
constexpr uint64_t kDownFireGraceMs = 300;
constexpr float kDownDepth = 0.45f;          // donor DownOffset, fixed
constexpr float kSelfDepth = 1.0f;           // donor teleportDownDistance, fixed
constexpr float kSelfDriftLimit = 2.0f;      // donor 2.0 m recapture
constexpr uint64_t kDownBoneCacheMs = 250;

struct DownState {
    std::mutex lock;
    bool armed = false;
    bool selfArmed = false;
    bool threadStarted = false;
};
DownState sDown;

struct DownRecord {
    uint64_t transform;
    Vector3 original;
};

// Worker-owned: one record per entity, keyed by pawn.
static std::unordered_map<uint64_t, DownRecord> sDownOriginals;
static uint64_t sDownCurrent = 0;
static uint64_t sDownWrites = 0;

// The ESP pass owns the snapshot and the projection matrix, so it picks the
// candidate; DownPlayer never does its own target selection.
static std::atomic<uint64_t> gDownCandidate{0};
static std::atomic<uint64_t> gDownLocalPawn{0};

void FeatureSetDownCandidate(uint64_t pawn) {
    gDownCandidate.store(pawn, std::memory_order_relaxed);
}

static bool DownReadVec(uint64_t addr, Vector3 *out) {
    if (!isValidPtr(addr) || !_read(addr, out, (int)sizeof(Vector3))) return false;
    return std::isfinite(out->x) && std::isfinite(out->y) && std::isfinite(out->z);
}

// Donor ResolveTransformPositionAddress(): the raw 0x30-byte matrix slot.
static bool DownSlotFor(uint64_t transform, uint64_t *slotOut, const char **why) {
    *slotOut = 0;
    if (!isValidPtr(transform)) { *why = "transform"; return false; }
    uint64_t native = ReadAddr<uint64_t>(transform + GameOffsets::UnityObjectCachedPtr);
    if (!isValidPtr(native)) { *why = "cachedptr"; return false; }
    uint64_t access = ReadAddr<uint64_t>(native + GameOffsets::TransformAccess);
    int32_t index = ReadAddr<int32_t>(native + GameOffsets::TransformIndex);
    if (!isValidPtr(access) || index < 0 || index > 200000) { *why = "access"; return false; }
    uint64_t list = ReadAddr<uint64_t>(access + GameOffsets::TransformData);
    if (!isValidPtr(list)) { *why = "list"; return false; }
    *slotOut = list + (uint64_t)sizeof(TMatrix) * (uint64_t)index;
    *why = "ok";
    return true;
}

static bool DownWriteLocal(uint64_t slot, const Vector3 &value) {
    if (!isValidPtr(slot)) return false;
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);
    bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature, slot, value);
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
    return ok;
}

// Root-most bone (parent hash not present in the list) and hips, cached together.
struct DownBones {
    uint64_t root;
    uint64_t hips;
    int32_t count;
};
static uint64_t sBoneEnemy = 0;
static DownBones sBoneSet{};
static uint64_t sBoneStamp = 0;

static DownBones DownBonesFor(uint64_t enemy, uint64_t nowMs) {
    if (sBoneEnemy == enemy && nowMs - sBoneStamp < kDownBoneCacheMs) return sBoneSet;
    sBoneEnemy = enemy;
    sBoneSet = DownBones{};
    sBoneStamp = nowMs;
    if (!isValidPtr(enemy)) return sBoneSet;

    uint64_t avatarManager = ReadAddr<uint64_t>(enemy + GameOffsets::PlayerAvatarManager);
    uint64_t avatar = isValidPtr(avatarManager)
        ? ReadAddr<uint64_t>(avatarManager + GameOffsets::AvatarManagerUmaAvatar) : 0;
    uint64_t data = isValidPtr(avatar)
        ? ReadAddr<uint64_t>(avatar + GameOffsets::UmaDataOffsetAvatarBase) : 0;
    uint64_t skeleton = isValidPtr(data)
        ? ReadAddr<uint64_t>(data + GameOffsets::UmaSkeletonOffset) : 0;
    uint64_t list = isValidPtr(skeleton)
        ? ReadAddr<uint64_t>(skeleton + GameOffsets::UmaBoneListOffset) : 0;
    int32_t count = isValidPtr(list)
        ? ReadAddr<int32_t>(list + GameOffsets::UmaListSizeOffset) : 0;
    uint64_t items = isValidPtr(list)
        ? ReadAddr<uint64_t>(list + GameOffsets::UmaListItemsOffset) : 0;
    if (!isValidPtr(items) || count <= 0 || count > 512) return sBoneSet;
    sBoneSet.count = count;

    int32_t hashes[512];
    int n = 0;
    for (int32_t i = 0; i < count; i++) {
        uint64_t bone = ReadAddr<uint64_t>(
            items + GameOffsets::UmaArrayItemsOffset + (uint64_t)i * sizeof(uint64_t));
        if (!isValidPtr(bone)) continue;
        int32_t hash = ReadAddr<int32_t>(bone + GameOffsets::UmaBoneNameHashOffset);
        hashes[n++] = hash;
        if (hash == GameOffsets::UmaBoneHipsHash) {
            uint64_t tr = ReadAddr<uint64_t>(bone + GameOffsets::UmaBoneTransformOffset);
            if (isValidPtr(tr)) sBoneSet.hips = tr;
        }
    }
    // UMASkeleton.rootBoneHash is the game's own answer; the parent-hash pass
    // below is only a fallback for a skeleton that did not fill it.
    int32_t rootHash = ReadAddr<int32_t>(skeleton + GameOffsets::UmaRootBoneHashOffset);
    for (int32_t i = 0; i < count && sBoneSet.root == 0; i++) {
        uint64_t bone = ReadAddr<uint64_t>(
            items + GameOffsets::UmaArrayItemsOffset + (uint64_t)i * sizeof(uint64_t));
        if (!isValidPtr(bone)) continue;
        if (ReadAddr<int32_t>(bone + GameOffsets::UmaBoneNameHashOffset) != rootHash) continue;
        uint64_t tr = ReadAddr<uint64_t>(bone + GameOffsets::UmaBoneTransformOffset);
        if (isValidPtr(tr)) sBoneSet.root = tr;
    }
    for (int32_t i = 0; i < count && sBoneSet.root == 0; i++) {
        uint64_t bone = ReadAddr<uint64_t>(
            items + GameOffsets::UmaArrayItemsOffset + (uint64_t)i * sizeof(uint64_t));
        if (!isValidPtr(bone)) continue;
        int32_t parentHash = ReadAddr<int32_t>(bone + GameOffsets::UmaBoneParentHashOffset);
        bool parentKnown = false;
        for (int k = 0; k < n; k++) {
            if (hashes[k] == parentHash) { parentKnown = true; break; }
        }
        if (parentKnown) continue;
        uint64_t tr = ReadAddr<uint64_t>(bone + GameOffsets::UmaBoneTransformOffset);
        if (isValidPtr(tr)) sBoneSet.root = tr;
    }
    static uint64_t sBoneLogMs = 0;
    if (nowMs - sBoneLogMs > 2000) {
        sBoneLogMs = nowMs;
        log_user("[DOWN] bone n=%d rootHash=%d root=0x%llx hips=0x%llx\n", count, rootHash,
                 (unsigned long long)sBoneSet.root, (unsigned long long)sBoneSet.hips);
    }
    return sBoneSet;
}

struct DownTarget {
    uint64_t transform = 0;
    uint64_t slot = 0;
    Vector3 cur{};
    const char *why = "none";
};

// Root first, hips second. A bone parked at (0,0,0) is a container node: it is
// kept only when nothing else resolves, so the write lands on a body bone.
static bool DownResolve(uint64_t entity, uint64_t nowMs, DownTarget *out) {
    DownBones bones = DownBonesFor(entity, nowMs);
    uint64_t candidates[2] = { bones.root, bones.hips };
    DownTarget zero{};
    bool haveZero = false;
    for (int i = 0; i < 2; i++) {
        if (!isValidPtr(candidates[i])) continue;
        const char *why = "ok";
        uint64_t slot = 0;
        if (!DownSlotFor(candidates[i], &slot, &why)) { out->why = why; continue; }
        Vector3 cur{};
        if (!DownReadVec(slot, &cur)) { out->why = "read"; continue; }
        DownTarget found{};
        found.transform = candidates[i];
        found.slot = slot;
        found.cur = cur;
        found.why = i == 0 ? "root" : "hips";
        if (cur.x == 0.0f && cur.y == 0.0f && cur.z == 0.0f) {
            if (!haveZero) { zero = found; haveZero = true; }
            continue;
        }
        *out = found;
        return true;
    }
    if (haveZero) { *out = zero; return true; }
    return false;
}

// Donor ApplyDown(): record the original once, then force Y = original.Y - depth.
static bool DownApply(uint64_t entity, uint64_t nowMs) {
    static uint64_t sApplyLogMs = 0;
    DownTarget t{};
    bool ok = DownResolve(entity, nowMs, &t);
    if (nowMs - sApplyLogMs > 2000) {
        sApplyLogMs = nowMs;
        log_user("[DOWN] apply enemy=0x%llx via=%s bone=0x%llx slot=0x%llx y=%.2f\n",
                 (unsigned long long)entity, t.why,
                 (unsigned long long)t.transform, (unsigned long long)t.slot,
                 ok ? t.cur.y : 0.0f);
    }
    if (!ok) return false;

    auto it = sDownOriginals.find(entity);
    if (it == sDownOriginals.end()) {
        it = sDownOriginals.emplace(entity, DownRecord{t.transform, t.cur}).first;
    } else if (it->second.transform != t.transform) {
        it->second = DownRecord{t.transform, t.cur};
    }
    float targetY = it->second.original.y - kDownDepth;
    if (t.cur.y == targetY) return true;
    if (!DownWriteLocal(t.slot, Vector3(t.cur.x, targetY, t.cur.z))) return false;
    sDownWrites++;
    return true;
}

// Donor RestoreAllPositions(): put every recorded entity back, drop the record.
static void DownRestoreAll(void) {
    for (auto &kv : sDownOriginals) {
        uint64_t slot = 0;
        const char *why = "ok";
        if (!DownSlotFor(kv.second.transform, &slot, &why)) continue;
        Vector3 cur{};
        if (!DownReadVec(slot, &cur)) continue;
        if (cur.y == kv.second.original.y) continue;
        DownWriteLocal(slot, Vector3(cur.x, kv.second.original.y, cur.z));
    }
    if (!sDownOriginals.empty()) {
        log_user("[DOWN] restored %zu entr%s writes=%llu\n", sDownOriginals.size(),
                 sDownOriginals.size() == 1 ? "y" : "ies",
                 (unsigned long long)sDownWrites);
    }
    sDownOriginals.clear();
    sDownCurrent = 0;
    sDownWrites = 0;
}

// Donor IsLocalFiring(). Their bool lives at an offset this build does not
// share, so the equivalent is the monotonic shot counter: a shot inside
// kDownFireGraceMs means the trigger is being held.
static bool DownFiring(void) {
    static uint64_t sLastShots = 0;
    static uint64_t sLastShotMs = 0;
    uint64_t now = SilentNowMs();
    uint64_t shots = FeatureShotCounter();
    if (shots != sLastShots) {
        sLastShots = shots;
        sLastShotMs = now;
    }
    return sLastShotMs != 0 && now - sLastShotMs < kDownFireGraceMs;
}

// Donor DownLocalPlayerr: one capture, rewritten while the toggle is on.
struct SelfState {
    bool captured = false;
    uint64_t transform = 0;
    Vector3 frozen{};
};
static SelfState sSelf;

static void DownSelfTick(void) {
    static uint64_t sSelfLogMs = 0;
    uint64_t now = SilentNowMs();
    uint64_t local = gDownLocalPawn.load(std::memory_order_relaxed);
    if (!isValidPtr(local)) {
        sSelf.captured = false;
        return;
    }
    DownTarget t{};
    if (!DownResolve(local, now, &t)) {
        sSelf.captured = false;
        if (now - sSelfLogMs > 2000) {
            sSelfLogMs = now;
            log_user("[DOWN] self fail pawn=0x%llx why=%s\n",
                     (unsigned long long)local, t.why);
        }
        return;
    }
    if (!sSelf.captured || sSelf.transform != t.transform) {
        sSelf.frozen = t.cur;
        sSelf.frozen.y -= kSelfDepth;
        sSelf.transform = t.transform;
        sSelf.captured = true;
    }
    float dx = t.cur.x - sSelf.frozen.x;
    float dy = t.cur.y - sSelf.frozen.y;
    float dz = t.cur.z - sSelf.frozen.z;
    if (sqrtf(dx * dx + dy * dy + dz * dz) > kSelfDriftLimit) {
        sSelf.captured = false;
        return;
    }
    bool wrote = false;
    if (t.cur.y != sSelf.frozen.y) wrote = DownWriteLocal(t.slot, sSelf.frozen);
    if (now - sSelfLogMs > 2000) {
        sSelfLogMs = now;
        log_user("[DOWN] self via=%s bone=0x%llx slot=0x%llx cur=%.2f frozen=%.2f wrote=%d\n",
                 t.why, (unsigned long long)t.transform, (unsigned long long)t.slot,
                 t.cur.y, sSelf.frozen.y, wrote ? 1 : 0);
    }
}

static void DownWorkerLoop(void) {
    for (;;) {
        uint64_t now = SilentNowMs();
        bool armed = false, selfArmed = false;
        {
            std::lock_guard<std::mutex> guard(sDown.lock);
            armed = sDown.armed;
            selfArmed = sDown.selfArmed;
        }
        if (!selfArmed) sSelf.captured = false;
        else DownSelfTick();

        if (!armed) {
            DownRestoreAll();
            std::this_thread::sleep_for(std::chrono::milliseconds(kSelfTickMs));
            continue;
        }
        if (!DownFiring()) {
            DownRestoreAll();
            std::this_thread::sleep_for(std::chrono::milliseconds(kSelfTickMs));
            continue;
        }
        if (FeatureCpuThrottled()) {
            std::this_thread::sleep_for(std::chrono::milliseconds(kDownTickMs * 4));
            continue;
        }
        uint64_t target = gDownCandidate.load(std::memory_order_relaxed);
        if (!isValidPtr(target)) {
            DownRestoreAll();
            std::this_thread::sleep_for(std::chrono::milliseconds(kDownTickMs));
            continue;
        }
        sDownCurrent = target;
        DownApply(target, now);
        std::this_thread::sleep_for(std::chrono::milliseconds(kDownTickMs));
    }
}

// Called from FeatureTick (ESP frame): mirrors the toggles into the worker,
// which runs the donor loops on its own thread.
void TickDownPlayer(uint64_t localPawn) {
    static uint64_t sLastModeLogMs = 0;
    uint64_t now = SilentNowMs();
    if (isValidPtr(localPawn)) gDownLocalPawn.store(localPawn, std::memory_order_relaxed);
    uint64_t candidate = gDownCandidate.load(std::memory_order_relaxed);

    if (now - sLastModeLogMs >= 2000) {
        sLastModeLogMs = now;
        log_user("[DOWN] mode=%d fire=%d cand=0x%llx cur=0x%llx tracked=%zu self=%d\n",
                 gPrefs.downPlayer ? 1 : 0, DownFiring() ? 1 : 0,
                 (unsigned long long)candidate, (unsigned long long)sDownCurrent,
                 sDownOriginals.size(), gPrefs.downSelf ? 1 : 0);
    }

    std::lock_guard<std::mutex> guard(sDown.lock);
    if (!sDown.threadStarted) {
        sDown.threadStarted = true;
        std::thread(DownWorkerLoop).detach();
    }
    sDown.armed = gPrefs.downPlayer;
    sDown.selfArmed = gPrefs.downSelf;
}

void FeatureTick(uint64_t localPawn, uint64_t targetPawn) {
    DisableIFixPatchesOnce();
    FeatureSyncPreferences();
    if (!gPrefs.silentAim &&
        (gSilentStarted.load(std::memory_order_relaxed) ||
         gSilentHasData.load(std::memory_order_relaxed))) {
        SilentStop();
    }
    if (!AnyWriteFeatureEnabled()) {
        TickDownPlayer(localPawn);
        return;
    }

    TickSpeed(localPawn);
    TickSpeedTimer();
    TickTelaParada(localPawn);
    TickBackJump();
    TickHighCamera(localPawn);
    TickNoRecoil(localPawn);
    TickAttributes(localPawn);
    TickFireSpeed(localPawn);
    TickGlooFlip();
    TickSilentAim(localPawn, targetPawn);
    TickDownPlayer(localPawn);
}

void FeatureReset(void) {
    gPrefs.speed = false;
    gPrefs.speedLite = false;
    gPrefs.speedTimer = false;
    gPrefs.telaParada = false;
    gPrefs.backJump = false;
    gPrefs.highCamera = false;
    gPrefs.noRecoil = false;
    gPrefs.invertGloo = false;
    gPrefs.attrRadar = false;
    gPrefs.downPlayer = false;
    gPrefs.downSelf = false;
    gPrefs.fireSpeed = false;
    gPrefs.attrNoReload = false;
    gPrefs.attrWeaponSpeed = false;
    gPrefs.attrBigMag = false;
    gPrefs.silentAim = false;
    GunFeelRestoreAll();
    RestoreNoRecoilFlag();
    RestoreRecoilProfiles();
    SilentStop();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);

    TickSpeed(0);
    TickSpeedTimer();
    TickTelaParada(0);
    TickBackJump();
    TickHighCamera(0);
    TickNoRecoil(0);
    TickAttributes(0);
    TickDownPlayer(0);
    GunFeelRestoreAll();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
}
