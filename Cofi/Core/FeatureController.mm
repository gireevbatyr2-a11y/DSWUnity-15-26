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
    bool attrLongRange = false;
    bool attrMagnet = false;
    int  magnetMode = 1;   // 0=always 1=fire 2=scope 3=fire+scope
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
           gPrefs.attrBigMag || gPrefs.attrRadar || gPrefs.attrLongRange ||
           gPrefs.attrMagnet;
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

// Range work has two halves.
//
// 1. GameVarDef holds the client-side pitch/aim clamps that are read while the
//    fire camera is resolved (Player.IIPHPPIPEIL reads 0x3080), so they are
//    raised as well.
// 2. The real reach of a shot lives on the weapon entity (HBIBDMMOOOK). Its
//    float block has no names left in the dump, so the probe records every
//    float in a metres-plausible window (20..500) once per weapon swap, logs
//    the offset and value, and pushes those slots to 1000 m while the toggle
//    is on. A value that is not a range simply reads back as garbage and is
//    restored when the toggle goes off.
constexpr float kLongRangeMeters = 500.0f;
constexpr float kWeaponRangeTarget = 1000.0f;

struct LongRangeState {
    bool active = false;
    float original[4] = {};
    uint64_t weapon = 0;
    int slotCount = 0;
    uint64_t slotAddr[24] = {};
    float slotOriginal[24] = {};
};
LongRangeState sLongRange;

// Only the cluster where the weapon's own range lives. The wider probe
// (0x500-0x640, 0x890-0x930) also hit bullet-speed/spread fields; after two
// respawns that left the gun firing blanks (BUG-064).
static const uint64_t kWeaponScanA = 0x5A0;
static const uint64_t kWeaponScanB = 0x5B0;
static const uint64_t kWeaponScanC = 0x5A0;
static const uint64_t kWeaponScanD = 0x5A0;

static void LongRangeScanWeapon(uint64_t weapon) {
    // The previous weapon's slots must go back to their stock values before
    // the table is reused, otherwise that gun keeps 1000 in every slot it had.
    for (int i = 0; i < sLongRange.slotCount; i++) {
        FeatureWrite<float>(sLongRange.slotAddr[i], sLongRange.slotOriginal[i]);
    }
    sLongRange.slotCount = 0;
    sLongRange.weapon = weapon;
    if (!isValidPtr(weapon)) return;
    for (uint64_t off = kWeaponScanA; off < kWeaponScanB; off += 4) {
        float v = ReadAddr<float>(weapon + off);
        if (!std::isfinite(v) || v < 20.0f || v > 500.0f) continue;
        if (sLongRange.slotCount >= 24) break;
        int i = sLongRange.slotCount++;
        sLongRange.slotAddr[i] = weapon + off;
        sLongRange.slotOriginal[i] = v;
        log_user("[RANGE] weapon+0x%llx = %.3f\n",
                 (unsigned long long)off, v);
    }
    for (uint64_t off = kWeaponScanC; off < kWeaponScanD; off += 4) {
        float v = ReadAddr<float>(weapon + off);
        if (!std::isfinite(v) || v < 20.0f || v > 500.0f) continue;
        if (sLongRange.slotCount >= 24) break;
        int i = sLongRange.slotCount++;
        sLongRange.slotAddr[i] = weapon + off;
        sLongRange.slotOriginal[i] = v;
        log_user("[RANGE] weapon+0x%llx = %.3f\n",
                 (unsigned long long)off, v);
    }
    log_user("[RANGE] weapon=0x%llx candidates=%d\n",
             (unsigned long long)weapon, sLongRange.slotCount);
}

void TickLongRange(uint64_t localPawn) {
    if (!isValidPtr(ModuleBase)) return;
    uint64_t typeInfo = ReadAddr<uint64_t>(ModuleBase + GameOffsets::GameVarDefTypeInfo);
    if (!isValidPtr(typeInfo)) return;
    uint64_t statics = ReadAddr<uint64_t>(typeInfo + GameOffsets::Il2CppClassStaticFields);
    if (!isValidPtr(statics)) return;
    const uint64_t offsets[4] = {
        GameOffsets::GameVarDefShootRangeUpperLimit,
        GameOffsets::GameVarDefShootRangeUpperBuildGun,
        GameOffsets::GameVarDefShootRangeUpperSquat,
        GameOffsets::GameVarDefShootRangeUpperLie,
    };
    if (!gPrefs.attrLongRange) {
        if (!sLongRange.active) return;
        for (int i = 0; i < 4; i++) {
            FeatureWrite<float>(statics + offsets[i], sLongRange.original[i]);
        }
        for (int i = 0; i < sLongRange.slotCount; i++) {
            FeatureWrite<float>(sLongRange.slotAddr[i], sLongRange.slotOriginal[i]);
        }
        sLongRange.active = false;
        sLongRange.slotCount = 0;
        sLongRange.weapon = 0;
        return;
    }
    if (!sLongRange.active) {
        for (int i = 0; i < 4; i++) {
            sLongRange.original[i] = ReadAddr<float>(statics + offsets[i]);
        }
        sLongRange.active = true;
        log_user("[RANGE] aim limits %.1f %.1f %.1f %.1f\n",
                 sLongRange.original[0], sLongRange.original[1],
                 sLongRange.original[2], sLongRange.original[3]);
    }
    for (int i = 0; i < 4; i++) {
        if (ReadAddr<float>(statics + offsets[i]) != kLongRangeMeters) {
            FeatureWrite<float>(statics + offsets[i], kLongRangeMeters);
        }
    }
    uint64_t weapon = ResolveWeapon(localPawn);
    if (isValidPtr(weapon) && weapon != sLongRange.weapon) {
        LongRangeScanWeapon(weapon);
    }
    for (int i = 0; i < sLongRange.slotCount; i++) {
        if (ReadAddr<float>(sLongRange.slotAddr[i]) != kWeaponRangeTarget) {
            FeatureWrite<float>(sLongRange.slotAddr[i], kWeaponRangeTarget);
        }
    }
}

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
        gPrefs.attrRadar || gPrefs.attrMagnet;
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
    gPrefs.attrMagnet     = [d boolForKey:@"renew.attrMagnet"];
    gPrefs.magnetMode     = (int)[d integerForKey:@"renew.magnetMode"];
    if (gPrefs.magnetMode < 0 || gPrefs.magnetMode > 3) gPrefs.magnetMode = 1;
    gPrefs.attrLongRange  = [d boolForKey:@"renew.attrLongRange"];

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
// Magnet — port of the donor pull implementations, re-expressed for iOS arm64
// il2cpp (Unity 2022).
//
// Donors, in the order they shaped this code:
//   LegiteriumZ/OpenBrMods  example_win32_directx11/EspLines/Exploits/Others/PullEnemy.cpp
//       ApplyInstantPull(): project the target onto the fire line, clamp the
//       horizontal delta to 5 m, keep Y, write the bone, restore on release.
//   minhhai1356tq-sudo/dllexe  EspLines/Exploits/Exploit/EnemyPull360.cpp
//       Lock the target ONCE per burst, then force that locked position from a
//       dedicated thread (1 ms), restore when firing stops.
//   tchungctee/AotForms  AotForms/pull360.cs
//       Same engine generation as ours: one target, absolute position write,
//       restore on release.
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
constexpr int kMagnetHipsBone = 4;      // index in UMASkeleton's hash table
constexpr uint64_t kMagnetTickMs = 4;
constexpr uint64_t kMagnetFireGraceMs = 700;
constexpr uint64_t kMagnetResolveMs = 250;

struct MagnetXform {
    Vector3 pos{};
    Quaternion rot{};
    Vector3 scale{1.0f, 1.0f, 1.0f};
};

struct MagnetState {
    std::mutex lock;
    bool armed = false;
    uint64_t enemy = 0;
    Vector3 target{};
    // worker-owned
    uint64_t transform = 0;
    uint64_t slot = 0;
    uint64_t parents = 0;
    int32_t index = -1;
    Vector3 localOriginal{};
    Vector3 worldTarget{};
    uint64_t resolvedMs = 0;
    bool writing = false;
    uint64_t writes = 0;
    uint64_t lastLogMs = 0;
    Vector3 lastWritten{};
    uint64_t checks = 0;
    uint64_t persisted = 0;
    bool threadStarted = false;
};
MagnetState sMagnet;

static bool MagnetFinite(const Vector3 &v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z) &&
           !(v.x == 0.0f && v.y == 0.0f && v.z == 0.0f);
}

static bool MagnetReadTMatrix(uint64_t list, int32_t index, TMatrix *out) {
    if (!isValidPtr(list) || index < 0) return false;
    uint64_t addr = list + (uint64_t)sizeof(TMatrix) * (uint64_t)index;
    if (!_read(addr, out, (int)sizeof(TMatrix))) return false;
    return std::isfinite(out->position.x) && std::isfinite(out->position.y) &&
           std::isfinite(out->position.z);
}

static MagnetXform MagnetCompose(const MagnetXform &local, const MagnetXform &child) {
    MagnetXform out;
    Vector3 scaled(child.pos.x * local.scale.x,
                   child.pos.y * local.scale.y,
                   child.pos.z * local.scale.z);
    out.pos = local.pos + local.rot * scaled;
    out.rot = local.rot * child.rot;
    out.scale = Vector3(local.scale.x * child.scale.x,
                        local.scale.y * child.scale.y,
                        local.scale.z * child.scale.z);
    return out;
}

// Compose local matrices from `index` up to the scene root, giving that node's
// world transform.
static bool MagnetComposeChain(uint64_t list, uint64_t parents, int32_t index,
                               MagnetXform *out) {
    if (!isValidPtr(list) || !isValidPtr(parents) || index < 0) return false;
    MagnetXform acc;
    acc.rot = Quaternion::Identity();
    int32_t i = index;
    for (int depth = 0; i >= 0 && depth < 128; depth++) {
        TMatrix m{};
        if (!MagnetReadTMatrix(list, i, &m)) return false;
        MagnetXform local;
        local.pos = Vector3(m.position.x, m.position.y, m.position.z);
        local.rot = m.rotation;
        local.scale = Vector3(m.scale.x, m.scale.y, m.scale.z);
        acc = MagnetCompose(local, acc);
        int32_t parent = -1;
        if (!_read(parents + sizeof(int32_t) * (uint64_t)i, &parent, sizeof(parent)))
            return false;
        i = parent;
    }
    *out = acc;
    return true;
}

static bool MagnetWriteLocal(uint64_t slot, const Vector3 &local) {
    if (!isValidPtr(slot)) return false;
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);
    bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature, slot, local);
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
    return ok;
}

static void MagnetWorkerRestore(void) {
    if (sMagnet.writing && isValidPtr(sMagnet.slot)) {
        MagnetWriteLocal(sMagnet.slot, sMagnet.localOriginal);
        log_user("[MAGNET] restored enemy=0x%llx writes=%llu\n",
                 (unsigned long long)sMagnet.enemy,
                 (unsigned long long)sMagnet.writes);
    }
    sMagnet.writing = false;
    sMagnet.writes = 0;
    sMagnet.checks = 0;
    sMagnet.persisted = 0;
    sMagnet.slot = 0;
    sMagnet.index = -1;
    sMagnet.resolvedMs = 0;
}

// Bone transform -> local matrix slot.
static bool MagnetResolve(uint64_t enemy, uint64_t nowMs) {
    static uint64_t sFrame = 0;
    // Force a re-resolve: a respawn recycles avatar transforms out of the
    // ObjectPool, and a stale pointer turns every 4 ms write into corruption
    // of an unrelated object (the "no bullets after two respawns" report).
    uint64_t transform = UMAExternal::CachedBoneTransform(
        enemy, kMagnetHipsBone, ++sFrame, 0, true);
    if (!isValidPtr(transform)) return false;
    uint64_t transObj = ReadAddr<uint64_t>(transform + GameOffsets::UnityObjectCachedPtr);
    if (!isValidPtr(transObj)) return false;
    uint64_t matrix = ReadAddr<uint64_t>(transObj + GameOffsets::TransformAccess);
    int32_t index = ReadAddr<int32_t>(transObj + GameOffsets::TransformIndex);
    if (!isValidPtr(matrix) || index < 0 || index > 100000) return false;
    uint64_t list = ReadAddr<uint64_t>(matrix + GameOffsets::TransformData);
    uint64_t parents = ReadAddr<uint64_t>(matrix + GameOffsets::TransformParents);
    if (!isValidPtr(list) || !isValidPtr(parents)) return false;

    uint64_t slot = list + (uint64_t)sizeof(TMatrix) * (uint64_t)index;
    Vector3 localOriginal(ReadAddr<float>(slot), ReadAddr<float>(slot + 4),
                          ReadAddr<float>(slot + 8));
    if (!std::isfinite(localOriginal.x) || !std::isfinite(localOriginal.y) ||
        !std::isfinite(localOriginal.z))
        return false;

    if (sMagnet.index != index || sMagnet.slot != slot) {
        sMagnet.localOriginal = localOriginal;
        sMagnet.writing = false;
    }
    // Sanity: the hips must sit within a couple of metres of the entity root.
    // Anything else means the transform was recycled under us.
    uint64_t rootTransform = ReadAddr<uint64_t>(enemy + GameOffsets::EntityCachedTransform);
    if (!isValidPtr(rootTransform)) return false;
    Vector3 rootPos = getPositionExt(rootTransform);
    Vector3 bonePos = getPositionExt(transform);
    if (!MagnetFinite(rootPos) || !MagnetFinite(bonePos)) return false;
    if (Vector3::Magnitude(bonePos - rootPos) > 3.0f) {
        log_user("[MAGNET] stale bone transform=0x%llx bone=(%.1f,%.1f,%.1f) root=(%.1f,%.1f,%.1f)\n",
                 (unsigned long long)transform, bonePos.x, bonePos.y, bonePos.z,
                 rootPos.x, rootPos.y, rootPos.z);
        return false;
    }

    sMagnet.transform = transform;
    sMagnet.slot = slot;
    sMagnet.parents = parents;
    sMagnet.index = index;
    sMagnet.resolvedMs = nowMs;
    return true;
}

static void MagnetWorkerLoop(void) {
    for (;;) {
        uint64_t sleepMs = kMagnetTickMs;
        uint64_t now = SilentNowMs();
        bool armed = false;
        uint64_t enemy = 0;
        {
            std::lock_guard<std::mutex> guard(sMagnet.lock);
            armed = sMagnet.armed;
            enemy = sMagnet.enemy;
            if (armed && !sMagnet.writing) {
                sMagnet.worldTarget = sMagnet.target;
            }
        }
        if (!armed || !isValidPtr(enemy)) {
            MagnetWorkerRestore();
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
            continue;
        }
        if (FeatureCpuThrottled()) sleepMs = kMagnetTickMs * 4;

        if (!sMagnet.writing || now - sMagnet.resolvedMs >= kMagnetResolveMs) {
            if (!MagnetResolve(enemy, now)) {
                MagnetWorkerRestore();
                std::this_thread::sleep_for(std::chrono::milliseconds(10));
                continue;
            }
        }

        uint64_t listAddr = sMagnet.slot -
            (uint64_t)sizeof(TMatrix) * (uint64_t)sMagnet.index;
        int32_t parentIndex = -1;
        if (!_read(sMagnet.parents + sizeof(int32_t) * (uint64_t)sMagnet.index,
                   &parentIndex, sizeof(parentIndex))) {
            MagnetWorkerRestore();
            continue;
        }

        Vector3 localTarget = sMagnet.worldTarget;
        if (parentIndex >= 0) {
            MagnetXform parent{};
            if (!MagnetComposeChain(listAddr, sMagnet.parents, parentIndex, &parent)) {
                MagnetWorkerRestore();
                continue;
            }
            Vector3 rel = sMagnet.worldTarget - parent.pos;
            Vector3 unrot = Quaternion::Inverse(parent.rot) * rel;
            float sx = parent.scale.x != 0.0f ? parent.scale.x : 1.0f;
            float sy = parent.scale.y != 0.0f ? parent.scale.y : 1.0f;
            float sz = parent.scale.z != 0.0f ? parent.scale.z : 1.0f;
            localTarget = Vector3(unrot.x / sx, unrot.y / sy, unrot.z / sz);
        }
        if (!std::isfinite(localTarget.x) || !std::isfinite(localTarget.y) ||
            !std::isfinite(localTarget.z)) {
            MagnetWorkerRestore();
            continue;
        }

        // Did the previous write survive the frame's animation update? This is
        // the difference between "the slot is live" and "the game rewrites it
        // before the renderer reads it".
        if (sMagnet.writing) {
            Vector3 now3 = ReadAddr<Vector3>(sMagnet.slot);
            sMagnet.checks++;
            if (fabsf(now3.x - sMagnet.lastWritten.x) < 0.01f &&
                fabsf(now3.y - sMagnet.lastWritten.y) < 0.01f &&
                fabsf(now3.z - sMagnet.lastWritten.z) < 0.01f) {
                sMagnet.persisted++;
            }
        }
        if (!MagnetWriteLocal(sMagnet.slot, localTarget)) {
            std::this_thread::sleep_for(std::chrono::milliseconds(10));
            continue;
        }
        sMagnet.writing = true;
        sMagnet.writes++;
        sMagnet.lastWritten = localTarget;
        if (now - sMagnet.lastLogMs >= 1000) {
            sMagnet.lastLogMs = now;
            Vector3 back = ReadAddr<Vector3>(sMagnet.slot);
            Vector3 engine = isValidPtr(sMagnet.transform)
                ? getPositionExt(sMagnet.transform) : Vector3::zero();
            log_user("[MAGNET] engine=(%.1f,%.1f,%.1f) writes=%llu persist=%llu/%llu\n",
                     engine.x, engine.y, engine.z,
                     (unsigned long long)sMagnet.writes,
                     (unsigned long long)sMagnet.persisted,
                     (unsigned long long)sMagnet.checks);
            log_user("[MAGNET] force enemy=0x%llx target=(%.1f,%.1f,%.1f) back=(%.1f,%.1f,%.1f)\n",
                     (unsigned long long)enemy,
                     sMagnet.worldTarget.x, sMagnet.worldTarget.y, sMagnet.worldTarget.z,
                     back.x, back.y, back.z);
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(sleepMs));
    }
}

// The magnet picks its own target: the enemy nearest the screen centre, as
// published by the ESP pass (it owns the snapshot and the projection matrix).
static std::atomic<uint64_t> gMagnetCandidate{0};

void FeatureSetMagnetCandidate(uint64_t pawn) {
    gMagnetCandidate.store(pawn, std::memory_order_relaxed);
}

// ADS proxy: the follow camera's FOV shrinks while scoped. The baseline is the
// widest FOV seen in the last few seconds, so the test works for any graphics
// setting instead of hardcoding a FOV number.
static bool MagnetScoping(uint64_t localPawn, uint64_t now) {
    static float sFovMax = 0.0f;
    static uint64_t sFovMaxMs = 0;
    uint64_t cam = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerFollowCamera);
    if (!isValidPtr(cam)) return false;
    float fov = ReadAddr<float>(cam + GameOffsets::FollowCameraFOVOffset);
    if (!(fov > 1.0f) || !(fov < 179.0f)) return false;
    if (fov >= sFovMax || now - sFovMaxMs > 5000) {
        sFovMax = fov;
        sFovMaxMs = now;
    }
    return fov < sFovMax * 0.85f;
}

static bool MagnetPawnAlive(uint64_t pawn) {
    if (!isValidPtr(pawn)) return false;
    uint64_t root = ReadAddr<uint64_t>(pawn + GameOffsets::EntityCachedTransform);
    if (!isValidPtr(root)) return false;
    Vector3 p = getPositionExt(root);
    return MagnetFinite(p);
}

// Called from FeatureTick (ESP frame): publishes the burst request.
void TickMagnet(uint64_t localPawn, uint64_t targetPawn) {
    (void)targetPawn;
    static uint64_t sLocked = 0;
    static uint64_t sLastModeLogMs = 0;
    uint64_t now = SilentNowMs();

    // PlayerUGCStartFiring stays set for the whole weapon session, so it is not
    // a "trigger held" signal (same conclusion the silent burst lock reached).
    // A burst is open while shots keep landing and for kMagnetFireGraceMs after
    // the last one.
    static uint64_t sLastShotCount = 0;
    static uint64_t sLastShotMs = 0;
    uint64_t shots = FeatureShotCounter();
    if (shots != sLastShotCount) {
        sLastShotCount = shots;
        sLastShotMs = now;
    }
    bool fireWindow = sLastShotMs != 0 && now - sLastShotMs < kMagnetFireGraceMs;
    bool firing = fireWindow;
    bool scoping = isValidPtr(localPawn) && MagnetScoping(localPawn, now);

    bool want = false;
    switch (gPrefs.magnetMode) {
        case 0: want = true; break;                       // always
        case 2: want = scoping; break;                    // scope
        case 3: want = fireWindow || scoping; break;      // fire + scope
        default: want = fireWindow; break;                // fire
    }

    uint64_t candidate = gMagnetCandidate.load(std::memory_order_relaxed);
    bool armed = false;
    uint64_t enemy = 0;
    Vector3 target{};

    if (gPrefs.attrMagnet && want) {
        // A locked target is kept for the whole engagement: it changes only
        // when the trigger condition ends (release fire / leave scope / the
        // enemy dies or despawns).
        if (sLocked != 0 && !MagnetPawnAlive(sLocked)) sLocked = 0;
        if (sLocked == 0) sLocked = candidate;
        enemy = sLocked;
    } else {
        sLocked = 0;
    }

    if (enemy != 0 && isValidPtr(localPawn)) {
        uint64_t camTransform = ReadAddr<uint64_t>(
            localPawn + GameOffsets::PlayerMainCameraTransform);
        if (isValidPtr(camTransform)) {
            Vector3 cam = getPositionExt(camTransform);
            Vector3 dir{};
            uint64_t info = SilentAimDonorAimInfo();
            if (isValidPtr(info)) {
                dir = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
            }
            float len = sqrtf(dir.x * dir.x + dir.y * dir.y + dir.z * dir.z);
            if (MagnetFinite(cam) && MagnetFinite(dir) && len > 1e-4f) {
                dir = dir / len;
                uint64_t rootTransform = ReadAddr<uint64_t>(
                    enemy + GameOffsets::EntityCachedTransform);
                Vector3 enemyPos = isValidPtr(rootTransform)
                    ? getPositionExt(rootTransform) : Vector3::zero();
                if (MagnetFinite(enemyPos)) {
                    // Donor rule (minhhai EnemyPull360): the locked point is the
                    // target's own 3D distance along the fire line, lowered by
                    // PullHeightOffset. No distance clamp — the pull is full.
                    // Horizontal pull only: the aim ray points wherever the
                    // crosshair is (often at the ground), so taking its Y drags
                    // the body under the terrain. The donor keeps the target's
                    // own height for exactly this reason.
                    float dx = enemyPos.x - cam.x;
                    float dz = enemyPos.z - cam.z;
                    float distance = sqrtf(dx * dx + dz * dz);
                    if (distance > 0.5f) {
                        target = cam + dir * distance;
                        target.y = enemyPos.y;
                        armed = true;
                    }
                }
            }
        }
    }
    if (!armed) sLocked = 0;

    if (now - sLastModeLogMs >= 2000) {
        sLastModeLogMs = now;
        log_user("[MAGNET] mode=%d fire=%d scope=%d want=%d cand=0x%llx lock=0x%llx\n",
                 gPrefs.magnetMode, firing ? 1 : 0, scoping ? 1 : 0, want ? 1 : 0,
                 (unsigned long long)candidate, (unsigned long long)sLocked);
    }

    std::lock_guard<std::mutex> guard(sMagnet.lock);
    if (!sMagnet.threadStarted) {
        sMagnet.threadStarted = true;
        std::thread(MagnetWorkerLoop).detach();
    }
    sMagnet.armed = armed;
    sMagnet.enemy = enemy;
    sMagnet.target = target;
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
        TickMagnet(0, 0);
        return;
    }

    TickSpeed(localPawn);
    TickSpeedTimer();
    TickTelaParada(localPawn);
    TickBackJump();
    TickHighCamera(localPawn);
    TickNoRecoil(localPawn);
    TickAttributes(localPawn);
    TickLongRange(localPawn);
    TickFireSpeed(localPawn);
    TickGlooFlip();
    TickSilentAim(localPawn, targetPawn);
    TickMagnet(localPawn, targetPawn);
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
    gPrefs.attrMagnet = false;
    gPrefs.attrLongRange = false;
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
    TickMagnet(0, 0);
    GunFeelRestoreAll();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
}
