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
                       bool boneRandom, bool triggerOk);
void SilentAimDonorReset(void);
void SilentAimDonorNoRecoilRun(uint64_t localPawn, bool firing);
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
    bool zeroSpread = false;
    bool fireSpeed = false;
    bool attrNoReload = false;
    bool attrBigMag = false;
    bool attrRadar = false;
    int  speedLiteLevel = 3;
    int  aimPos = 0;
    int  aimTrigger = 0;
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
// pointer hangs off the live weapon object at +0x328 (and the calculator at
// +0x320 keeps its own pair at +0x18/+0x20). We snapshot the numbers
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
    if (ok) {
        gSilentWrites.fetch_add(1, std::memory_order_relaxed);
    } else {
        gSilentWriteFails.fetch_add(1, std::memory_order_relaxed);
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
           gPrefs.highCamera || gPrefs.noRecoil || gPrefs.zeroSpread ||
           gPrefs.fireSpeed || gPrefs.attrNoReload ||
           gPrefs.attrBigMag || gPrefs.attrRadar;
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
    uint8_t spread;
};
constexpr int kRecoilProfileBackups = 6;
RecoilProfileBackup gRecoilBackups[kRecoilProfileBackups];
int gRecoilBackupCount = 0;

static void RestoreModeRecoil(void);

void RestoreRecoilProfiles(void) {
    RestoreModeRecoil();
    for (int i = 0; i < gRecoilBackupCount; i++) {
        const RecoilProfileBackup &backup = gRecoilBackups[i];
        if (!isValidPtr(backup.profile)) continue;
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableRecoil, backup.recoil);
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableVisualRecoil,
                              backup.visual);
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableLegacyCameraShake,
                              backup.shake);
        FeatureWrite<uint8_t>(backup.profile + GameOffsets::GunFeelEnableSpread,
                              backup.spread);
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
        backup.spread = ReadAddr<uint8_t>(profile + GameOffsets::GunFeelEnableSpread);
    }

    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableRecoil, 0);
    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableVisualRecoil, 0);
    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableLegacyCameraShake, 0);
    // enableSpread (0x21A) is the cone gate: with recoil off but spread on the
    // shot still walks away from the crosshair. This is the flag fix197 missed.
    FeatureWrite<uint8_t>(profile + GameOffsets::GunFeelEnableSpread, 0);
    return true;
}

// The engine reads every recoil/spread number from the gun-feel profile on
// each shot; the three enable bytes are only gates. Scaling the numbers by
// recoilControl/100 (0 = no recoil) is the lever that works whenever a profile
// exists - the calculator (+0x320) may be absent in modes that disable the
// gun-feel system, in which case there is nothing to scale.
static void ApplyGunFeelTuning(uint64_t profile) {
    if (!isValidPtr(profile)) return;
    GunFeelOrigin *slot = GunFeelSlotFor(profile);
    if (!slot) return;
    float scale = gPrefs.recoilControl / 100.0f;
    if (!(scale >= 0.0f)) scale = 0.0f;
    if (scale > 1.0f) scale = 1.0f;
    for (int i = 0; i < kGunFeelRecoilCount; i++) {
        FeatureWrite<float>(profile + kGunFeelRecoilOffsets[i],
                            slot->recoil[i] * scale);
    }
    // Spread is a cone, not a kick: "no recoil" has to zero it outright.
    // Scaling it by recoilControl left the default 100% shot exactly as wide
    // as vanilla (device log 2026-12-17: spread survived fix197).
    for (int i = 0; i < kGunFeelSpreadCount; i++) {
        FeatureWrite<float>(profile + kGunFeelSpreadOffsets[i], 0.0f);
    }
}

// Spread is the weapon's own scatter config, not a per-shot value: the dump
// puts <ScatterNum> @0x224, <ScatterMax> @0x228, <ScatterSpeed> @0x270,
// <ScatterRecoverSpeed> @0x274 and <ScatterMove> @0x27c on UGCWeaponRepItem.
// Zeroing them at the source survives the game's per-shot recompute, which is
// what the HitInfo ray write alone cannot do.
struct ScatterBackup {
    uint64_t rep = 0;
    float num = 0, maxv = 0, speed = 0, rec = 0, move = 0;
    bool valid = false;
};
static ScatterBackup gScatter;

static void ApplyWeaponScatter(uint64_t weapon) {
    uint64_t rep = GameWeaponRepItem(weapon);
    if (!isValidPtr(rep)) return;
    float num = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterNum);
    float maxv = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterMax);
    float speed = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterSpeed);
    float rec = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterRecoverSpeed);
    float move = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterMove);
    if (!std::isfinite(num) || !std::isfinite(maxv)) return;

    if (!gScatter.valid || gScatter.rep != rep) {
        gScatter = ScatterBackup{rep, num, maxv, speed, rec, move, true};
    }
    static uint64_t sLogMs = 0;
    uint64_t now = SilentNowMs();
    if (now - sLogMs >= 5000) {
        sLogMs = now;
        log_user("[RECOIL] scatter rep=0x%llx num=%.3f max=%.3f speed=%.3f rec=%.3f move=%.3f\n",
                 (unsigned long long)rep, (double)num, (double)maxv,
                 (double)speed, (double)rec, (double)move);
    }
    if (num != 0.0f) FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterNum, 0.0f);
    if (maxv != 0.0f) FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterMax, 0.0f);
    if (speed != 0.0f) FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterSpeed, 0.0f);
    if (rec != 0.0f) FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterRecoverSpeed, 0.0f);
    if (move != 0.0f) FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterMove, 0.0f);
}

static void RestoreWeaponScatter(void) {
    if (!gScatter.valid) return;
    if (isValidPtr(gScatter.rep)) {
        FeatureWrite<float>(gScatter.rep + GameOffsets::WeaponRepScatterNum, gScatter.num);
        FeatureWrite<float>(gScatter.rep + GameOffsets::WeaponRepScatterMax, gScatter.maxv);
        FeatureWrite<float>(gScatter.rep + GameOffsets::WeaponRepScatterSpeed, gScatter.speed);
        FeatureWrite<float>(gScatter.rep + GameOffsets::WeaponRepScatterRecoverSpeed, gScatter.rec);
        FeatureWrite<float>(gScatter.rep + GameOffsets::WeaponRepScatterMove, gScatter.move);
    }
    gScatter = ScatterBackup{};
}

// Camera kick: CameraControllerBase.StartGunFeelSpringRecoil accumulates the
// shot kick into spring+0x38 (the value the camera applies), and
// ResetGunFeelSpringRecoil zeroes +0x58/+0x60 and clears +0x55. Doing that
// reset every tick while No Recoil is on removes the visible kick without
// touching aim or the shot ray. FollowCamera (Player+0x710) derives from
// CameraControllerBase, so the same offsets apply.
// NNBIBGIFEJP (camera+0x48) is the spring the gun-feel kick is accumulated in:
// the live offset is the Vector2 at +0x34, the target at +0x3C, the velocity
// accumulators at +0x58/+0x60/+0x68 and the timers at +0x44..+0x50. Zeroing the
// whole live block every tick keeps the camera rotation at the aim rotation,
// which is what the shot actually reads (Transform.forward of TargetCamera).
static void ApplyCameraSpringRecoil(uint64_t pawn) {
    if (!isValidPtr(pawn)) return;
    uint64_t cam = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerFollowCamera);
    if (!isValidPtr(cam)) return;
    uint64_t spring = ReadAddr<uint64_t>(cam + GameOffsets::CameraControllerSpring);
    if (!isValidPtr(spring)) return;

    float offX = ReadAddr<float>(spring + GameOffsets::CameraSpringOffset);
    float offY = ReadAddr<float>(spring + GameOffsets::CameraSpringOffset + 4);
    float tgtX = ReadAddr<float>(spring + GameOffsets::CameraSpringTarget);
    float tgtY = ReadAddr<float>(spring + GameOffsets::CameraSpringTarget + 4);
    static uint64_t sLogMs = 0;
    uint64_t now = SilentNowMs();
    bool finite = std::isfinite(offX) && std::isfinite(offY) &&
                  std::isfinite(tgtX) && std::isfinite(tgtY);
    bool live = finite &&
                (fabsf(offX) > 0.0005f || fabsf(offY) > 0.0005f ||
                 fabsf(tgtX) > 0.0005f || fabsf(tgtY) > 0.0005f);
    if (now - sLogMs >= 2000) {
        sLogMs = now;
        log_user("[RECOIL] camspring=0x%llx off=(%.3f,%.3f) tgt=(%.3f,%.3f) live=%d\n",
                 (unsigned long long)spring, (double)offX, (double)offY,
                 (double)tgtX, (double)tgtY, live ? 1 : 0);
    }
    if (!finite) return;

    FeatureWrite<uint64_t>(spring + GameOffsets::CameraSpringOffset, 0);
    FeatureWrite<uint64_t>(spring + GameOffsets::CameraSpringTarget, 0);
    FeatureWrite<uint64_t>(spring + GameOffsets::CameraSpringVel, 0);
    FeatureWrite<uint64_t>(spring + GameOffsets::CameraSpringVel2, 0);
    FeatureWrite<uint64_t>(spring + GameOffsets::CameraSpringVel3, 0);
    FeatureWrite<uint8_t>(spring + GameOffsets::CameraSpringActive, 0);
    FeatureWrite<uint8_t>(spring + GameOffsets::CameraSpringActive2, 0);
}

// Anti-recoil at the source: GameModeSetting carries the mode's own recoil
// knobs (FPPRecoil*), and unlike the gun-feel profile that object exists in
// every mode. MatchGame+0x98 points at it, and MatchGame comes from
// GameFacade, which the collector already resolves. The original values are
// saved once per setting object and restored when the module is switched off.
struct ModeRecoilBackup {
    uint64_t gms;
    uint8_t enabled;
    float yCycle, zCycle, yFactor, zFactor, backX, backZ, backSpeed;
};
static ModeRecoilBackup gModeRecoil = {0};

static uint64_t ResolveModeSetting(void) {
    if (!isValidPtr(ModuleBase)) return 0;
    uint64_t matchGame = getMatchGame(ModuleBase);
    if (!isValidPtr(matchGame)) return 0;
    uint64_t gms = ReadAddr<uint64_t>(matchGame + GameOffsets::MatchGameModeSetting);
    return isValidPtr(gms) ? gms : 0;
}

static void ApplyModeRecoil(void) {
    uint64_t gms = ResolveModeSetting();
    if (!gms) return;

    if (gModeRecoil.gms != gms) {
        gModeRecoil.gms = gms;
        gModeRecoil.enabled = ReadAddr<uint8_t>(gms + GameOffsets::ModeSettingFPPRecoil);
        gModeRecoil.yCycle = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilYCycle);
        gModeRecoil.zCycle = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilZCycle);
        gModeRecoil.yFactor = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilYFactor);
        gModeRecoil.zFactor = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilZFactor);
        gModeRecoil.backX = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilBackX);
        gModeRecoil.backZ = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilBackZ);
        gModeRecoil.backSpeed = ReadAddr<float>(gms + GameOffsets::ModeSettingFPPRecoilBackSpeed);
        log_user("[RECOIL] mode gms=0x%llx fpp=%u yC=%.3f zC=%.3f yF=%.3f zF=%.3f bX=%.3f bZ=%.3f bS=%.3f\n",
                 (unsigned long long)gms, (unsigned)gModeRecoil.enabled,
                 (double)gModeRecoil.yCycle, (double)gModeRecoil.zCycle,
                 (double)gModeRecoil.yFactor, (double)gModeRecoil.zFactor,
                 (double)gModeRecoil.backX, (double)gModeRecoil.backZ,
                 (double)gModeRecoil.backSpeed);
    }

    if (gModeRecoil.enabled != 0) {
        FeatureWrite<uint8_t>(gms + GameOffsets::ModeSettingFPPRecoil, 0);
    }
    const uint64_t kFloats[] = {
        GameOffsets::ModeSettingFPPRecoilYFactor,
        GameOffsets::ModeSettingFPPRecoilZFactor,
        GameOffsets::ModeSettingFPPRecoilBackX,
        GameOffsets::ModeSettingFPPRecoilBackZ,
        GameOffsets::ModeSettingFPPRecoilBackSpeed,
    };
    for (uint64_t off : kFloats) {
        if (ReadAddr<float>(gms + off) != 0.0f) FeatureWrite<float>(gms + off, 0.0f);
    }
}

static void RestoreModeRecoil(void) {
    uint64_t gms = gModeRecoil.gms;
    if (!isValidPtr(gms)) {
        gModeRecoil.gms = 0;
        return;
    }
    FeatureWrite<uint8_t>(gms + GameOffsets::ModeSettingFPPRecoil, gModeRecoil.enabled);
    FeatureWrite<float>(gms + GameOffsets::ModeSettingFPPRecoilYFactor, gModeRecoil.yFactor);
    FeatureWrite<float>(gms + GameOffsets::ModeSettingFPPRecoilZFactor, gModeRecoil.zFactor);
    FeatureWrite<float>(gms + GameOffsets::ModeSettingFPPRecoilBackX, gModeRecoil.backX);
    FeatureWrite<float>(gms + GameOffsets::ModeSettingFPPRecoilBackZ, gModeRecoil.backZ);
    FeatureWrite<float>(gms + GameOffsets::ModeSettingFPPRecoilBackSpeed, gModeRecoil.backSpeed);
    gModeRecoil.gms = 0;
}

static void QuatForward(const float *q, float *out) {
    float x = q[0], y = q[1], z = q[2], w = q[3];
    out[0] = 2.0f * (x * z + w * y);
    out[1] = 2.0f * (y * z - w * x);
    out[2] = 1.0f - 2.0f * (x * x + y * y);
    float l = sqrtf(out[0] * out[0] + out[1] * out[1] + out[2] * out[2]);
    if (l > 1e-6f) {
        out[0] /= l;
        out[1] /= l;
        out[2] /= l;
    }
}

// Probe: prints the aim candidates once per 200 ms while firing so the log
// names the field the kick actually moves.
// Read-only spread probe. Samples the aim quaternion, the ray the game wrote
// into LastAimInfo and the weapon stat block at ~60 Hz for the first ~0.4 s of a
// burst, so the next log shows the cone angle and which stat carries it. Writes
// nothing: the camera/aim path is off limits (device bans).
static void LogSpreadProbe(uint64_t pawn, uint64_t weapon) {
    static uint64_t sBurstMs = 0;
    static uint64_t sLastMs = 0;
    static int sLines = 0;
    uint64_t now = SilentNowMs();
    if (now - sBurstMs > 800) { sBurstMs = now; sLines = 0; }
    if (sLines >= 24) return;
    if (now - sLastMs < 15) return;
    sLastMs = now;
    sLines++;

    float aq[4] = {0, 0, 0, 1}, fwd[3] = {0, 0, 0}, ray[3] = {0, 0, 0};
    _read(pawn + GameOffsets::PlayerAimRotation, aq, sizeof(aq));
    QuatForward(aq, fwd);
    uint64_t ai = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerLastAimInfo);
    if (isValidPtr(ai)) _read(ai + GameOffsets::HitInfoRayDirection, ray, sizeof(ray));
    float dot = fwd[0] * ray[0] + fwd[1] * ray[1] + fwd[2] * ray[2];
    if (dot > 1.0f) dot = 1.0f;
    if (dot < -1.0f) dot = -1.0f;
    float deg = acosf(dot) * 57.2957795f;

    char st[128];
    int n = 0;
    uint64_t wd = GameWeaponData(weapon);
    st[0] = 0;
    if (isValidPtr(wd)) {
        float v[10];
        if (_read(wd + 0x18, v, sizeof(v))) {
            for (int i = 0; i < 10 && n < (int)sizeof(st) - 10; i++)
                n += snprintf(st + n, sizeof(st) - n, " %.3f", (double)v[i]);
        }
    }
    log_user("[SPREAD] deg=%.3f fwd=(%.3f,%.3f,%.3f) ray=(%.3f,%.3f,%.3f) wd=0x%llx st=%s\n",
             (double)deg,
             (double)fwd[0], (double)fwd[1], (double)fwd[2],
             (double)ray[0], (double)ray[1], (double)ray[2],
             (unsigned long long)wd, st);
}

// Zero the shot cone. Three copies of the same data exist, all weapon config
// (never input):
//   1. weapon+0x608 (UGCWeaponRepItem): ScatterNum +0x224, ScatterMax +0x228
//   2. weapon+0x110: the scatter multiplier cache MJCGJDCDLOF writes from (1);
//      this is what the fire code reads. weapon+0x10c sits next to it but holds
//      a different value (log: 4) — zeroing it made every hit deal no damage.
//   3. weapon+0x758 -> +0xE0 (MFOFICFPHPG): base shot config, 0x3c / 0x48
// 0x228 and 0x48 both gate work when zero, so they get 1e-4 instead of 0.
static void ApplyZeroSpread(uint64_t weapon) {
    struct Backup { uint64_t weapon, rep, cfg; float maxv, repnum, f3c, f48, f4c, f5c; bool valid; };
    static Backup sB = {};

    if (!gPrefs.zeroSpread) {
        if (sB.valid) {
            if (isValidPtr(sB.weapon)) {
                FeatureWrite<float>(sB.weapon + 0x110, sB.maxv);
            }
            if (isValidPtr(sB.rep)) {
                FeatureWrite<float>(sB.rep + GameOffsets::WeaponRepScatterNum, sB.repnum);
                FeatureWrite<float>(sB.rep + GameOffsets::WeaponRepScatterMax, sB.maxv);
            }
            if (isValidPtr(sB.cfg)) {
                FeatureWrite<float>(sB.cfg + 0x3c, sB.f3c);
                FeatureWrite<float>(sB.cfg + 0x48, sB.f48);
                FeatureWrite<float>(sB.cfg + 0x4c, sB.f4c);
                FeatureWrite<float>(sB.cfg + 0x5c, sB.f5c);
            }
            log_user("[SPREAD] restored weapon=0x%llx\n", (unsigned long long)sB.weapon);
            sB.valid = false;
        }
        return;
    }
    if (!isValidPtr(weapon)) return;

    uint64_t rep = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponRepItem);
    uint64_t wd = ReadAddr<uint64_t>(weapon + 0x758);
    uint64_t cfg = isValidPtr(wd) ? ReadAddr<uint64_t>(wd + 0xE0) : 0;

    if (!sB.valid || sB.weapon != weapon) {
        sB = Backup{};
        sB.weapon = weapon;
        sB.rep = isValidPtr(rep) ? rep : 0;
        sB.cfg = isValidPtr(cfg) ? cfg : 0;
        sB.maxv = ReadAddr<float>(weapon + 0x110);
        sB.repnum = sB.rep ? ReadAddr<float>(sB.rep + GameOffsets::WeaponRepScatterNum) : 0.0f;
        if (sB.cfg) {
            sB.f3c = ReadAddr<float>(sB.cfg + 0x3c);
            sB.f48 = ReadAddr<float>(sB.cfg + 0x48);
            sB.f4c = ReadAddr<float>(sB.cfg + 0x4c);
            sB.f5c = ReadAddr<float>(sB.cfg + 0x5c);
        }
        sB.valid = true;
        log_user("[SPREAD] weapon=0x%llx rep=0x%llx cfg=0x%llx max=%.4f cfg3c=%.4f cfg48=%.4f\n",
                 (unsigned long long)weapon, (unsigned long long)sB.rep,
                 (unsigned long long)sB.cfg, (double)sB.maxv,
                 (double)sB.f3c, (double)sB.f48);
    }

    FeatureWrite<float>(weapon + 0x110, 1e-4f);
    if (isValidPtr(rep)) {
        FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterNum, 0.0f);
        FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterMax, 1e-4f);
    }
    if (isValidPtr(cfg)) {
        FeatureWrite<float>(cfg + 0x3c, 0.0f);
        FeatureWrite<float>(cfg + 0x48, 1e-4f);
        FeatureWrite<float>(cfg + 0x4c, 0.0f);
        FeatureWrite<float>(cfg + 0x5c, 0.0f);
    }
}

static void LogRecoilProbe(uint64_t pawn) {
    static uint64_t sMs = 0;
    uint64_t now = SilentNowMs();
    if (now - sMs < 1000) return;
    sMs = now;

    uint64_t cam = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerFollowCamera);
    uint64_t ai = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerLastAimInfo);
    float aq[4] = {0, 0, 0, 1}, cq[4] = {0, 0, 0, 1}, mq[4] = {0, 0, 0, 1};
    _read(pawn + GameOffsets::PlayerAimRotation, aq, sizeof(aq));
    _read(pawn + GameOffsets::PlayerRecoilOffset, cq, sizeof(cq));
    _read(pawn + GameOffsets::PlayerCurrentAimRotation, mq, sizeof(mq));
    float fwd[3] = {0, 0, 0};
    QuatForward(aq, fwd);
    float camq[4] = {0, 0, 0, 1};
    if (isValidPtr(cam)) _read(cam + 0x150, camq, sizeof(camq));
    float ray[3] = {0, 0, 0};
    if (isValidPtr(ai)) {
        _read(ai + GameOffsets::HitInfoRayDirection, ray, sizeof(ray));
    }
    log_user("[RECOILP] cam=0x%llx ai=0x%llx fwd=(%.2f,%.2f,%.2f) ray=(%.2f,%.2f,%.2f) cur=(%.2f,%.2f,%.2f,%.2f) mc=(%.2f,%.2f,%.2f,%.2f) camq=(%.2f,%.2f,%.2f,%.2f) ang=%.1f ac=%.0f\n",
             (unsigned long long)cam, (unsigned long long)ai,
             (double)fwd[0], (double)fwd[1], (double)fwd[2],
             (double)ray[0], (double)ray[1], (double)ray[2],
             (double)cq[0], (double)cq[1], (double)cq[2], (double)cq[3],
             (double)mq[0], (double)mq[1], (double)mq[2], (double)mq[3],
             (double)camq[0], (double)camq[1], (double)camq[2], (double)camq[3],
             (double)ReadAddr<float>(pawn + GameOffsets::PlayerRecoilAngle),
             (double)ReadAddr<float>(pawn + GameOffsets::PlayerAimCount));
}


// Temporary chain dump: the resolver returned 0 on 1.135.1 even though the
// offsets are dump- and binary-verified, so print every raw hop. Rate-limited
// to one line per 5 s; remove once the live chain is confirmed.
static void LogWeaponChain(uint64_t localPawn) {
    static uint64_t sMs = 0;
    uint64_t now = SilentNowMs();
    if (now - sMs < 5000) return;
    sMs = now;

    uint64_t inv = isValidPtr(localPawn)
        ? ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerInventoryManager) : 0;
    int hold = -1;
    if (isValidPtr(inv))
        hold = ReadAddr<uint8_t>(inv + GameOffsets::InventoryHolderFlag) ? 1 : 0;
    uint64_t onHand = isValidPtr(inv)
        ? ReadAddr<uint64_t>(inv + (hold == 1 ? GameOffsets::InventoryItemOnHandHolder
                                             : GameOffsets::InventoryItemOnHand)) : 0;
    uint64_t active = isValidPtr(localPawn)
        ? ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerActiveWeapon) : 0;
    uint64_t sighting = isValidPtr(localPawn)
        ? ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerActiveSightingWeapon) : 0;
    uint64_t exec = isValidPtr(localPawn)
        ? ReadAddr<uint64_t>(localPawn + 0x1970ULL) : 0;

    struct Cand { const char *tag; uint64_t w; };
    Cand cands[4] = {{"on", onHand}, {"act", active}, {"sig", sighting}, {"exe", exec}};
    char buf[640];
    int n = snprintf(buf, sizeof(buf), "[WEAPONDBG] p=0x%llx inv=0x%llx hold=%d",
                     (unsigned long long)localPawn, (unsigned long long)inv, hold);
    for (int i = 0; i < 4; i++) {
        uint64_t w = cands[i].w;
        uint64_t wd = isValidPtr(w) ? GameWeaponData(w) : 0;
        uint64_t item = isValidPtr(w)
            ? ReadAddr<uint64_t>(w + GameOffsets::WeaponItemData) : 0;
        int32_t iid = isValidPtr(item)
            ? ReadAddr<int32_t>(item + GameOffsets::ItemDataId) : -999;
        int32_t wid = isValidPtr(wd)
            ? ReadAddr<int32_t>(wd + GameOffsets::WeaponDataId) : -999;
        float iv = isValidPtr(wd)
            ? ReadAddr<float>(wd + GameOffsets::WeaponDataFireInterval) : 0.0f;
        uint64_t feel = isValidPtr(w)
            ? ReadAddr<uint64_t>(w + GameOffsets::WeaponGunFeelRecoilState) : 0;
        uint64_t prof = isValidPtr(w)
            ? ReadAddr<uint64_t>(w + GameOffsets::WeaponGunFeelProfile) : 0;
        if (n < (int)sizeof(buf))
            n += snprintf(buf + n, sizeof(buf) - n,
                          " %s=0x%llx(wd=0x%llx,iid=%d,wid=%d,iv=%.3f,feel=0x%llx,prof=0x%llx)",
                          cands[i].tag, (unsigned long long)w,
                          (unsigned long long)wd, iid, wid, (double)iv,
                          (unsigned long long)feel, (unsigned long long)prof);
    }
    log_user("%s\n", buf);
}

static uint64_t ResolveWeapon(uint64_t localPawn) {
    // 1.135.1: three weapon pointers exist and only one is driven by the
    // firing code. GameResolveWeapon ranks them by readable WeaponData
    // (weapon+0x98) and item data (+0x28); the old fixed order read
    // Player+0x678 (the UI sighting copy) and required the UGC rep item,
    // which ordinary weapons do not have, so nothing ever resolved.
    return GameResolveWeapon(localPawn, nullptr);
}

// No recoil: on OB56 the recoil comes only from the gun-feel profile stack
// (LLKBKJNHFAO+0x320 -> calculator with two live profiles, plus the weapon's
// own +0x328). The OB55 weapon-level bool at 0x548 does not exist here -
// 0x548 is the weapon Animator pointer, so writing a bool there corrupts it.
void TickNoRecoil(uint64_t localPawn) {
    static float sLastSmartFire = 0.0f;
    static float sLastFireBtn = 0.0f;
    static uint64_t sLastSpreadMs = 0;
    uint64_t now = SilentNowMs();

    // Shot detection and the spread path run for both features: Zero Spread is
    // independent of No Recoil, and the probe must be able to read the game's
    // own ray while the recoil writer is off.
    bool shotThisTick = false;
    {
        float smartFire = ReadAddr<float>(localPawn + GameOffsets::PlayerLastSmartFireTime);
        float fireBtn = ReadAddr<float>(localPawn + GameOffsets::PlayerLastFireBtnDownTime);
        bool shot = (smartFire != sLastSmartFire && smartFire > 0.0f) ||
                    (fireBtn != sLastFireBtn && fireBtn > 0.0f);
        sLastSmartFire = smartFire;
        sLastFireBtn = fireBtn;
        if (shot) {
            gShotCounter.fetch_add(1, std::memory_order_relaxed);
            shotThisTick = true;
        }
    }
    uint64_t weapon = isValidPtr(localPawn) ? ResolveWeapon(localPawn) : 0;
    ApplyZeroSpread(weapon);
    if (shotThisTick) sLastSpreadMs = now;
    if (sLastSpreadMs && now - sLastSpreadMs < 400 && isValidPtr(localPawn))
        LogSpreadProbe(localPawn, weapon);

    if (!gPrefs.noRecoil) {
        RestoreRecoilProfiles();
        RestoreWeaponScatter();
        return;
    }
    if (!isValidPtr(localPawn)) return;

    LogWeaponChain(localPawn);
    uint64_t feel = 0, profileA = 0, profileB = 0;

    // The held inventory weapon is the one the fire code uses, but on 1.135.1
    // its +0x320/+0x328 are null in normal modes (device log 2026-12-17:
    // feel=0x0 profile=0x0). The sighting weapon (Player+0x678) is the other
    // live LLKBKJNHFAO instance, so fall back to it before giving up.
    if (isValidPtr(weapon)) {
        feel = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelRecoilState);
        if (!isValidPtr(feel)) {
            uint64_t sighting = ReadAddr<uint64_t>(
                localPawn + GameOffsets::PlayerActiveSightingWeapon);
            if (isValidPtr(sighting)) {
                uint64_t sFeel = ReadAddr<uint64_t>(
                    sighting + GameOffsets::WeaponGunFeelRecoilState);
                uint64_t sProfile = ReadAddr<uint64_t>(
                    sighting + GameOffsets::WeaponGunFeelProfile);
                if (isValidPtr(sFeel) || isValidPtr(sProfile)) {
                    weapon = sighting;
                    feel = sFeel;
                }
            }
        }
        if (isValidPtr(feel)) {
            profileA = ReadAddr<uint64_t>(feel + GameOffsets::GunFeelProfilePrimary);
            profileB = ReadAddr<uint64_t>(feel + GameOffsets::GunFeelProfileSecondary);
            DisableRecoilProfile(profileA);
            DisableRecoilProfile(profileB);
        }
        uint64_t weaponProfile =
            ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelProfile);
        DisableRecoilProfile(weaponProfile);
        ApplyGunFeelTuning(profileA);
        ApplyGunFeelTuning(profileB);
        ApplyGunFeelTuning(weaponProfile);
        ApplyWeaponScatter(weapon);

        static uint64_t sRecoilLogMs = 0;
        if (now - sRecoilLogMs >= 5000) {
            sRecoilLogMs = now;
            int src = 0;
            (void)GameResolveWeapon(localPawn, &src);
            log_user("[RECOIL] src=%d weapon=0x%llx wd=0x%llx id=%d feel=0x%llx profile=0x%llx pA=0x%llx pB=0x%llx control=%.0f\n",
                     src,
                     (unsigned long long)weapon,
                     (unsigned long long)GameWeaponData(weapon),
                     GameWeaponItemId(weapon),
                     (unsigned long long)feel,
                     (unsigned long long)ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelProfile),
                     (unsigned long long)profileA, (unsigned long long)profileB,
                     (double)gPrefs.recoilControl);
        }
    }

    ApplyCameraSpringRecoil(localPawn);
    ApplyModeRecoil();
    if (shotThisTick) LogRecoilProbe(localPawn);
}

void TickSilentAim(uint64_t localPawn, uint64_t targetPawn) {
    const bool silentOwnsRay = gPrefs.silentAim || gPrefs.silentLegit;
    if (!silentOwnsRay && !gPrefs.noRecoil) {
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
            }
            sLastSmart = sm;
            sLastBtn = bt;
        }
    }
    // Firing verdict: the UGCStartFiring level (it can latch at 1 for a whole
    // weapon session on 1.135.1) OR a shot inside the last 350 ms, which the
    // shot clock above detects from LastSmartFireTime / LastFireBtnDownTime.
    bool fireLevel = ReadAddr<uint8_t>(
        localPawn + GameOffsets::PlayerUGCStartFiring) != 0;
    static uint64_t sShotSeen = 0;
    static uint64_t sShotSeenMs = 0;
    uint64_t trigNowMs = SilentNowMs();
    uint64_t shotNow = gShotCounter.load(std::memory_order_relaxed);
    if (shotNow != sShotSeen) {
        sShotSeen = shotNow;
        sShotSeenMs = trigNowMs;
    }
    bool shotRecent = sShotSeenMs != 0 && (trigNowMs - sShotSeenMs) < 350;
    bool firing = fireLevel || shotRecent;
    // renew.aimTrigger: 0 always · 1 firing · 2 scoping · 3 fire|scope.
    // The setting used to live only in AimAssistEngine, whose steering was
    // removed — so selecting a condition changed nothing. Silent aim owns the
    // shot ray now, and this is where the condition has to be enforced.
    bool scoping = false;
    {
        uint16_t scopeVal = 0;
        if (TryGetDataUInt16(localPawn, GameOffsets::PriVarScope, &scopeVal))
            scoping = scopeVal != 0;
    }
    bool triggerOk = true;
    switch (gPrefs.aimTrigger) {
        case 1: triggerOk = firing; break;
        case 2: triggerOk = scoping; break;
        case 3: triggerOk = firing || scoping; break;
        default: triggerOk = true; break;
    }
    // The condition has to be visible in the log: the previous run carried no
    // [AIM] trigger line at all, so a pref that never landed looked exactly
    // like a condition that did not work.
    {
        static uint64_t sTrigLogMs = 0;
        static int sTrigLast = -1;
        uint64_t nowMs = SilentNowMs();
        if (gPrefs.aimTrigger != sTrigLast || nowMs - sTrigLogMs >= 5000) {
            sTrigLogMs = nowMs;
            sTrigLast = gPrefs.aimTrigger;
            log_user("[SILENT] trigger=%d fire=%d scope=%d ok=%d\n",
                     gPrefs.aimTrigger, firing ? 1 : 0, scoping ? 1 : 0,
                     triggerOk ? 1 : 0);
        }
    }
    if (!silentOwnsRay) {
        SilentAimDonorNoRecoilRun(localPawn, firing);
        return;
    }
    SilentAimDonorRun(targetPawn, localPawn, gPrefs.aimPos, firing,
                      gEspCurrentMatch, gPrefs.headshotPercent,
                      gPrefs.boneRandom, triggerOk);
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

AttrPatch sA_NoReload, sA_AmmoClip;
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
    bool anyToggle = gPrefs.attrNoReload || gPrefs.attrBigMag || gPrefs.attrRadar;
    if (!anyToggle && !sA_NoReload.active &&
        !sA_AmmoClip.active &&
        !sA_MapTarget.active && !sA_HudTarget.active && !sA_Footstep.active &&
        !sA_FootstepMax.active && !sA_FootstepMin.active &&
        !sA_FootstepLimit.active) {
        return;
    }
    if (!isValidPtr(attrs)) return;

    AttrPatchBool(attrs, GameOffsets::PlayerAttributesShootNoReload,
                  true, &sA_NoReload, gPrefs.attrNoReload);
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

}

// ---------------------------------------------------------------------------
// Fire speed — the weapon's own interval fields
//
// OB56: PlayerAttributes+0x258 is GrenadeThrowSpeedScale and +0x270 is a
// JGANGHNCJEN reference (writing a float there corrupts a pointer). The shot
// loop reads UGCWeaponRepItem.FireInterval @0x208 and RepeatFireInterval
// @0x230, both plain floats - scaling those is exact and safe.
// ---------------------------------------------------------------------------
constexpr float kFireSpeedScale = 0.35f;

static uint64_t sFireWd = 0;
static float sFireOrig = 0.0f;
static float sFireOrigRepeat = 0.0f;
static bool sFireActive = false;

static void RestoreFireSpeed(void) {
    if (sFireActive && isValidPtr(sFireWd)) {
        FeatureWrite<float>(sFireWd + GameOffsets::WeaponDataFireInterval, sFireOrig);
        if (sFireOrigRepeat > 0.0f) {
            FeatureWrite<float>(sFireWd + GameOffsets::WeaponDataRepeatFireInterval,
                                sFireOrigRepeat);
        }
    }
    sFireWd = 0;
    sFireOrig = 0.0f;
    sFireOrigRepeat = 0.0f;
    sFireActive = false;
}

void TickFireSpeed(uint64_t localPawn) {
    if (!gPrefs.fireSpeed) {
        RestoreFireSpeed();
        return;
    }
    if (!isValidPtr(localPawn)) return;

    LogWeaponChain(localPawn);
    uint64_t weapon = ResolveWeapon(localPawn);
    uint64_t wd = GameWeaponData(weapon);
    if (!isValidPtr(wd)) {
        static uint64_t sNoDataLogMs = 0;
        uint64_t now = SilentNowMs();
        if (now - sNoDataLogMs >= 5000) {
            sNoDataLogMs = now;
            int src = 0;
            (void)GameResolveWeapon(localPawn, &src);
            log_user("[FIRESPEED] no weapon data (src=%d weapon=0x%llx)\n",
                     src, (unsigned long long)weapon);
        }
        RestoreFireSpeed();
        return;
    }
    if (wd != sFireWd) {
        RestoreFireSpeed();
        float f = GameWeaponFireInterval(weapon);
        if (f <= 0.0f) return;
        float r = GameWeaponRepeatInterval(weapon);
        sFireWd = wd;
        sFireOrig = f;
        sFireOrigRepeat = r > 0.0f ? r : 0.0f;
        sFireActive = true;
        log_user("[FIRESPEED] weapon=0x%llx id=%d interval=%.4f repeat=%.4f -> %.4f/%.4f\n",
                 (unsigned long long)weapon, GameWeaponItemId(weapon),
                 (double)f, (double)r,
                 (double)(f * kFireSpeedScale),
                 (double)(r * kFireSpeedScale));
    }

    float want = sFireOrig * kFireSpeedScale;
    float cur = ReadAddr<float>(wd + GameOffsets::WeaponDataFireInterval);
    if (!std::isfinite(cur) || fabsf(cur - want) > 1e-6f) {
        FeatureWrite<float>(wd + GameOffsets::WeaponDataFireInterval, want);
    }
    if (sFireOrigRepeat > 0.0f) {
        float wantR = sFireOrigRepeat * kFireSpeedScale;
        float curR = ReadAddr<float>(wd + GameOffsets::WeaponDataRepeatFireInterval);
        if (!std::isfinite(curR) || fabsf(curR - wantR) > 1e-6f) {
            FeatureWrite<float>(wd + GameOffsets::WeaponDataRepeatFireInterval, wantR);
        }
    }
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
    gPrefs.fireSpeed   = [d boolForKey:@"renew.fireSpeed"];
    gPrefs.attrNoReload   = [d boolForKey:@"renew.attrNoReload"];
    gPrefs.attrBigMag     = [d boolForKey:@"renew.attrBigMag"];
    gPrefs.attrRadar      = [d boolForKey:@"renew.attrRadar"];

    float level = [d floatForKey:@"renew.speedLiteLevel"];
    gPrefs.speedLiteLevel = (level >= 0.0f && level <= 10.0f) ? (int)level : 3;

    float aimPos = [d floatForKey:@"renew.aimPos"];
    gPrefs.aimPos = (aimPos >= 0.0f && aimPos <= 3.0f) ? (int)aimPos : 0;

    float aimTrigger = [d floatForKey:@"renew.aimTrigger"];
    gPrefs.aimTrigger = (aimTrigger >= 0.0f && aimTrigger <= 3.0f) ? (int)aimTrigger : 0;

    float cam = [d floatForKey:@"renew.highCameraLevel"];
    if (!(cam >= 1.0f)) cam = 1.0f;
    if (cam > 100.0f) cam = 100.0f;
    gPrefs.highCameraLevel = cam;

    bool wasNoRecoil = gPrefs.noRecoil;
    gPrefs.noRecoil = [d boolForKey:@"renew.noRecoil"];
    gPrefs.zeroSpread = [d boolForKey:@"renew.zeroSpread"];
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
//     klass = [ModuleBase+0xBA10D20]; arr = [[klass+0xB8]];  // OB56 RVAs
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
//     +0x2D1  UGCStartFiring             (bool)        PlayerUGCStartFiring
//     +0x460  MainCameraTransform        (Transform*)  PlayerMainCameraTransform
//     +0xF18  LastAimInfo                (HitInfo*)    PlayerLastAimInfo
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
//     +0x018  UMATransform*              (UMATransform) UmaBoneUmaTransformOffset
//     UMATransform: +0x040 hash (int32), +0x044 parent hash (int32)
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
void FeatureTick(uint64_t localPawn, uint64_t targetPawn) {
    DisableIFixPatchesOnce();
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
    TickNoRecoil(localPawn);
    TickAttributes(localPawn);
    TickFireSpeed(localPawn);
    TickSilentAim(localPawn, targetPawn);
}

void FeatureReset(void) {
    gPrefs.speed = false;
    gPrefs.speedLite = false;
    gPrefs.speedTimer = false;
    gPrefs.telaParada = false;
    gPrefs.backJump = false;
    gPrefs.highCamera = false;
    gPrefs.noRecoil = false;
    gPrefs.zeroSpread = false;
    gPrefs.attrRadar = false;
    gPrefs.fireSpeed = false;
    gPrefs.attrNoReload = false;
    gPrefs.attrBigMag = false;
    gPrefs.silentAim = false;
    GunFeelRestoreAll();
    RestoreRecoilProfiles();
    RestoreFireSpeed();
    SilentStop();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);

    TickSpeed(0);
    TickSpeedTimer();
    TickTelaParada(0);
    TickBackJump();
    TickHighCamera(0);
    TickNoRecoil(0);
    TickAttributes(0);
    GunFeelRestoreAll();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
}
