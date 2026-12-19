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
    bool fireSpeed = false;
    float fireScale = 0.45f;
    bool attrNoReload = false;
    bool attrBigMag = false;
    bool attrRadar = false;
    int  speedLiteLevel = 3;
    int  aimPos = 0;
    int  aimTrigger = 0;
    float highCameraLevel = 1.0f;
    bool  silentLegit = false;
    bool  boneRandom = false;
    int   headshotPercent = 100;
    bool  downPlayer = false;
    bool  downEnemy = false;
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

std::atomic<uint64_t> gFeatureWrites{0};

template <typename T>
inline bool FeatureWrite(uint64_t address, const T &value) {
    bool ok = WriteAddr<T>(RemoteWriteDomain::Feature, address, value);
    if (ok) gFeatureWrites.fetch_add(1, std::memory_order_relaxed);
    return ok;
}

// Same value, no write: a steady state must not look like a write storm.
template <typename T>
inline bool FeatureWriteIfChanged(uint64_t address, const T &value, float eps = 0.0f) {
    T cur = ReadAddr<T>(address);
    if (eps > 0.0f) {
        if (std::isfinite((float)cur) && fabsf((float)cur - (float)value) <= eps) return false;
    } else if (cur == value) {
        return false;
    }
    return FeatureWrite<T>(address, value);
}

bool AnyWriteFeatureEnabled(void) {
    return gPrefs.silentAim || gPrefs.backJump || gPrefs.telaParada ||
           gPrefs.speed || gPrefs.speedLite || gPrefs.speedTimer ||
           gPrefs.highCamera ||
           gPrefs.fireSpeed || gPrefs.attrNoReload ||
           gPrefs.attrBigMag || gPrefs.attrRadar ||
           gPrefs.downPlayer || gPrefs.downEnemy;
}

static bool sForceRestore = false;

// Every tick treats its preference as off while a forced restore runs, so the
// restore paths execute without the feature being re-applied afterwards.
inline bool FeatureOn(bool pref) { return pref && !sForceRestore; }

// Lobby has no match object: no feature may write there.
inline bool FeatureInMatch(void) { return isValidPtr(gEspCurrentMatch); }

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
            FeatureWriteIfChanged<float>(timer + GameOffsets::TimeServiceFixedDeltaTime,
                                         value, 0.0005f);
        }
    }
}

void TickSpeed(uint64_t localPawn) {
    if (!FeatureOn(gPrefs.speed)) {
        if (sSpeedWasActive && isValidPtr(localPawn)) {
            uint64_t attrs = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes);
            if (isValidPtr(attrs)) {
                FeatureWriteIfChanged<float>(attrs + GameOffsets::PlayerAttributesRunSpeedUpScale, sRunDefault, 0.001f);
                FeatureWriteIfChanged<float>(attrs + GameOffsets::PlayerAttributesFallingSpeedUpScale, sFallDefault, 0.001f);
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
    FeatureWriteIfChanged<float>(attrs + GameOffsets::PlayerAttributesRunSpeedUpScale, 1.7f, 0.001f);
    FeatureWriteIfChanged<float>(attrs + GameOffsets::PlayerAttributesFallingSpeedUpScale, 1.7f, 0.001f);
}

void TickSpeedTimer(void) {
    int want = !FeatureOn(true) ? 0 : (FeatureOn(gPrefs.speedTimer) ? 2 : (FeatureOn(gPrefs.speedLite) ? 1 : 0));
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
    if (!FeatureOn(gPrefs.telaParada)) {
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

    FeatureWriteIfChanged<bool>(uch + GameOffsets::UserControlLockFingerInDashArea, false);
    FeatureWriteIfChanged<bool>(uch + GameOffsets::UserControlDashByMovingJoystick, touched);
    FeatureWriteIfChanged<int>(uch + GameOffsets::UserControlFingerInDashArea, touched ? 1 : 0);
}

void TickBackJump(void) {
    bool wantBackJump = FeatureOn(gPrefs.backJump);
    // The statics outlive a match and even the app: if a previous run died with
    // Back Jump on, the flag stays false and the game keeps its own low-fall
    // behaviour changed. One unconditional restore per process.
    static bool sBackJumpInit = false;
    if (!sBackJumpInit) {
        sBackJumpInit = true;
        if (!wantBackJump) {
            if (!isValidPtr(ModuleBase)) return;
            uint64_t ti = ReadAddr<uint64_t>(ModuleBase + GameOffsets::GameVarDefTypeInfo);
            uint64_t st = isValidPtr(ti)
                ? ReadAddr<uint64_t>(ti + GameOffsets::Il2CppClassStaticFields) : 0;
            if (isValidPtr(st)) {
                FeatureWriteIfChanged<bool>(st + GameOffsets::GameVarDefEnableAccelerationOnFalling, true);
                FeatureWriteIfChanged<bool>(st + GameOffsets::GameVarDefEnableLowFallingSwapWeapon, true);
                log_user("[BACKJUMP] statics restored at launch\n");
            }
            sBackJumpWasActive = false;
            return;
        }
    }
    if (wantBackJump == sBackJumpWasActive) return;
    if (!isValidPtr(ModuleBase)) return;

    uint64_t typeInfo = ReadAddr<uint64_t>(ModuleBase + GameOffsets::GameVarDefTypeInfo);
    if (!isValidPtr(typeInfo)) return;
    uint64_t statics = ReadAddr<uint64_t>(typeInfo + GameOffsets::Il2CppClassStaticFields);
    if (!isValidPtr(statics)) return;

    FeatureWrite<bool>(statics + GameOffsets::GameVarDefEnableAccelerationOnFalling,
                       wantBackJump ? false : true);
    FeatureWrite<bool>(statics + GameOffsets::GameVarDefEnableLowFallingSwapWeapon, true);
    sBackJumpWasActive = wantBackJump;
}

void TickHighCamera(uint64_t localPawn) {
    if (!FeatureOn(gPrefs.highCamera)) {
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
    FeatureWriteIfChanged<float>(follow + GameOffsets::FollowCameraFOVOffset,
                                 gPrefs.highCameraLevel, 0.01f);
}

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
void TickSilentAim(uint64_t localPawn, uint64_t targetPawn) {
    const bool silentOwnsRay = gPrefs.silentAim || gPrefs.silentLegit;
    if (!silentOwnsRay) {
        SilentAimDonorReset();
        return;
    }
    if (!isValidPtr(localPawn)) return;
    // Shot clock for the burst lock.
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
    // The level latches at 1 for a whole weapon session on 1.135.1, so it can
    // only open the window on its rising edge. Using the level itself kept the
    // 64-write burst running for minutes at 60 Hz: heat, lag, no benefit.
    static bool sFireLevelPrev = false;
    bool fireEdge = fireLevel && !sFireLevelPrev;
    sFireLevelPrev = fireLevel;
    bool firing = shotRecent || fireEdge;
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
    bool anyToggle = FeatureOn(gPrefs.attrNoReload) || FeatureOn(gPrefs.attrBigMag) ||
                     FeatureOn(gPrefs.attrRadar);
    if (!anyToggle && !sA_NoReload.active &&
        !sA_AmmoClip.active &&
        !sA_MapTarget.active && !sA_HudTarget.active && !sA_Footstep.active &&
        !sA_FootstepMax.active && !sA_FootstepMin.active &&
        !sA_FootstepLimit.active) {
        return;
    }
    if (!isValidPtr(attrs)) return;

    AttrPatchBool(attrs, GameOffsets::PlayerAttributesShootNoReload,
                  true, &sA_NoReload, FeatureOn(gPrefs.attrNoReload));
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesAmmoClip,
                 60, &sA_AmmoClip, FeatureOn(gPrefs.attrBigMag));

    // Radar: the game's own enemy markers and footstep indicators are client
    // side talent flags - no world data has to be spoofed.
    const bool radar = FeatureOn(gPrefs.attrRadar);
    AttrPatchBool(attrs, GameOffsets::PlayerAttributesMapTarget,
                  true, &sA_MapTarget, radar);
    AttrPatchBool(attrs, GameOffsets::PlayerAttributesHudTarget,
                  true, &sA_HudTarget, radar);
    AttrPatchBool(attrs, GameOffsets::PlayerAttributesFootstep,
                  true, &sA_Footstep, radar);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesFootstepMaxDist,
                 120, &sA_FootstepMax, radar);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesFootstepMinDist,
                 0, &sA_FootstepMin, radar);
    AttrPatchInt(attrs, GameOffsets::PlayerAttributesFootstepLimit,
                 10, &sA_FootstepLimit, radar);

}

// ---------------------------------------------------------------------------
// Fire speed — per-player runtime interval + pacing probe
// ---------------------------------------------------------------------------
// Fire speed — PlayerAttributes.FireIntervalScale (+0x260).
//
// Dump-verified (OB56, 1.135.1): LLKBKJNHFAO::GNDGFBCEPLB (weapon effective
// fire interval) is
//     interval = base * Attributes.FireIntervalScale(0x260) * ScaleTwo(0x278)
//                * BuffECA(0x270) * skill(0x264/0x268)
// so the scale fields are the client's own fire-interval channel — the same one
// the game's rapid-fire buffs write. The WeaponData config row (0x134/0x140)
// is shared and server-paced, which is why the OB55 write only produced fake
// damage.
// Slider range 0.25..1.0; the game's own rapid-fire buffs use the same field.

static uint64_t sFireAttrs = 0;
static float sFireScaleOrig = 1.0f;
static bool sFireActive = false;

static void RestoreFireSpeed(void) {
    if (sFireActive && isValidPtr(sFireAttrs)) {
        FeatureWrite<float>(sFireAttrs + GameOffsets::PlayerAttributesFireIntervalScale,
                            sFireScaleOrig);
    }
    sFireAttrs = 0;
    sFireScaleOrig = 1.0f;
    sFireActive = false;
}

void TickFireSpeed(uint64_t localPawn) {
    if (!FeatureOn(gPrefs.fireSpeed)) {
        RestoreFireSpeed();
        return;
    }
    if (!isValidPtr(localPawn)) return;

    uint64_t attrs = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAttributes);
    if (!isValidPtr(attrs)) return;

    if (attrs != sFireAttrs) {
        RestoreFireSpeed();
        float s = ReadAddr<float>(attrs + GameOffsets::PlayerAttributesFireIntervalScale);
        if (!std::isfinite(s) || s <= 0.01f || s > 4.0f) return;
        sFireAttrs = attrs;
        sFireScaleOrig = s;
        sFireActive = true;
        float two = ReadAddr<float>(
            attrs + GameOffsets::PlayerAttributesFireIntervalScaleTwo);
        log_user("[FIRESPEED] attrs=%#llx scale=%.3f scaleTwo=%.3f -> %.3f\n",
                 (unsigned long long)attrs, (double)s,
                 (std::isfinite(two) ? (double)two : -1.0),
                 (double)gPrefs.fireScale);
    }

    float want = gPrefs.fireScale;
    if (!(want >= 0.25f) || want > 1.0f) want = 0.45f;
    FeatureWriteIfChanged<float>(
        attrs + GameOffsets::PlayerAttributesFireIntervalScale, want, 0.001f);
}

// ---------------------------------------------------------------------------
// Down Player / Down Enemy
//
// Port of NoryxEngine's OB55 DP/DE pair (docs/REVERSE-noryx-engine-ob55.md):
// lower a pawn by 0.9 m while the toggle is on, write the captured Y back on
// release.
//
// Two different targets, because the two pawns need different physics:
//   * self  -> the pawn's own transform (EntityCachedTransform, 0x58). This is
//     the node the CCT moves, so the write is a real position change, but the
//     CCT resolves the ground penetration and ejects the body (the jitter /
//     fall-through in BlackSword-log-20261219-112853). While Down Player is on
//     the CCT ground solving, gravity and velocity are parked, so the body
//     stays where we put it.
//   * enemy -> the root bone (PlayerRootTF 0x748 -> +0x10). Bones carry no
//     collision, so the model sinks without the solver fighting it.
// The matrix entry is TransformAccess(+0x38) -> TransformData(+0x18) +
// sizeof(TMatrix) * index; the entry starts with the position Vector4, so Y is
// entry + 4.
// ---------------------------------------------------------------------------
constexpr int kDownMaxTargets = 24;
constexpr float kDownWriteEps = 0.02f;
constexpr uint64_t kDownEnemyTickMs = 50;
constexpr uint64_t kDownFireWindowMs = 350;
constexpr float kDownOffset = 0.9f;         // Noryx downValue
constexpr float kDownRecaptureUp = 1.5f;    // game moved the pawn up (respawn)
constexpr uint64_t kDownStaleMs = 5000;     // slot may be recycled after this

struct DownTarget {
    uint64_t entry;
    uint64_t trans;
    uint64_t pawn;
    float origY;
    uint64_t lastMs;
    bool self;
};

DownTarget sDownTargets[kDownMaxTargets];
int sDownCount = 0;
uint64_t sDownEnemyLastMs = 0;
bool sDownLogged = false;
uint64_t sDownShotSeen = 0;
uint64_t sDownVerifyMs = 0;
uint64_t sDownShotMs = 0;

// CCT state parked while Down Player is active. Written back on release.
uint64_t sDownCCT = 0;
uint8_t sDownSavedGravity = 0;
uint8_t sDownSavedSolveCollisions = 0;
uint8_t sDownSavedGroundHit = 0;
bool sDownCCTParked = false;

static uint64_t DownTransformEntry(uint64_t trans, bool *ok) {
    *ok = false;
    uint64_t transObj = ReadAddr<uint64_t>(trans + GameOffsets::UnityObjectCachedPtr);
    if (!isValidPtr(transObj)) return 0;
    uint64_t matrix = ReadAddr<uint64_t>(transObj + GameOffsets::TransformAccess);
    int32_t index = ReadAddr<int32_t>(transObj + GameOffsets::TransformIndex);
    if (!isValidPtr(matrix) || index < 0 || index > 100000) return 0;
    uint64_t list = ReadAddr<uint64_t>(matrix + GameOffsets::TransformData);
    if (!isValidPtr(list)) return 0;
    *ok = true;
    return list + (uint64_t)sizeof(TMatrix) * (uint64_t)index;
}

static bool DownResolveSelfTransform(uint64_t pawn, uint64_t *outTransform) {
    uint64_t t = ReadAddr<uint64_t>(pawn + GameOffsets::EntityCachedTransform);
    if (!isValidPtr(t)) return false;
    *outTransform = t;
    return true;
}

static bool DownResolveEnemyBone(uint64_t pawn, uint64_t *outTransform) {
    uint64_t node = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerRootTF);
    if (!isValidPtr(node)) return false;
    uint64_t bone = ReadAddr<uint64_t>(node + GameOffsets::TransformNodeTransform);
    if (!isValidPtr(bone)) return false;
    *outTransform = bone;
    return true;
}

static void DownParkCCT(uint64_t pawn) {
    if (sDownCCTParked) return;
    uint64_t cct = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerPhysicalCCT);
    if (!isValidPtr(cct)) return;
    sDownSavedGravity = ReadAddr<uint8_t>(cct + GameOffsets::PhysicalCCTUseGravity);
    sDownSavedSolveCollisions = ReadAddr<uint8_t>(cct + GameOffsets::PhysicalCCTSolveCollisions);
    sDownSavedGroundHit = ReadAddr<uint8_t>(cct + GameOffsets::PhysicalCCTDetectGroundHit);
    sDownCCT = cct;
    sDownCCTParked = true;
    FeatureWrite<uint8_t>(cct + GameOffsets::PhysicalCCTUseGravity, 0);
    FeatureWrite<uint8_t>(cct + GameOffsets::PhysicalCCTSolveCollisions, 0);
    FeatureWrite<uint8_t>(cct + GameOffsets::PhysicalCCTDetectGroundHit, 0);
    log_user("[DOWN] cct parked gravity=%d solve=%d ground=%d\n",
             sDownSavedGravity, sDownSavedSolveCollisions, sDownSavedGroundHit);
}

static void DownUnparkCCT(void) {
    if (!sDownCCTParked) return;
    sDownCCTParked = false;
    if (!isValidPtr(sDownCCT)) return;
    FeatureWrite<uint8_t>(sDownCCT + GameOffsets::PhysicalCCTUseGravity, sDownSavedGravity);
    FeatureWrite<uint8_t>(sDownCCT + GameOffsets::PhysicalCCTSolveCollisions, sDownSavedSolveCollisions);
    FeatureWrite<uint8_t>(sDownCCT + GameOffsets::PhysicalCCTDetectGroundHit, sDownSavedGroundHit);
    log_user("[DOWN] cct restored\n");
}

// ForceSetPosition @0x69fc238 stores the new Vector3 at +0x164 and then calls
// transform.set_position on the CCT transform (+0x1C8), so the CCT integrates
// from this cache and rewrites the transform from it.
static void DownWriteCCT(uint64_t pawn, float wantY) {
    uint64_t cct = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerPhysicalCCT);
    if (!isValidPtr(cct)) return;
    FeatureWrite<float>(cct + GameOffsets::PhysicalCCTPosition + 4, wantY);
    FeatureWrite<float>(cct + GameOffsets::PhysicalCCTVelocity + 4, 0.0f);
}

enum class DownRestoreWhich { All, SelfOnly, EnemiesOnly };

static void DownRestore(DownRestoreWhich which) {
    int kept = 0;
    bool releasedSelf = false;
    for (int i = 0; i < sDownCount; i++) {
        const bool isSelf = sDownTargets[i].self;
        if ((which == DownRestoreWhich::SelfOnly && !isSelf) ||
            (which == DownRestoreWhich::EnemiesOnly && isSelf)) {
            sDownTargets[kept++] = sDownTargets[i];
            continue;
        }
        // A slot we have not touched for seconds belongs to a pawn that left
        // the match; its matrix may already be recycled, so drop it without
        // writing rather than restoring into someone else's transform.
        uint64_t now = SilentNowMs();
        bool fresh = sDownTargets[i].lastMs != 0 && now - sDownTargets[i].lastMs < kDownStaleMs;
        if (fresh && isValidPtr(sDownTargets[i].entry)) {
            FeatureWrite<float>(sDownTargets[i].entry + 4, sDownTargets[i].origY);
        }
        if (fresh && isSelf && isValidPtr(sDownTargets[i].pawn)) {
            DownWriteCCT(sDownTargets[i].pawn, sDownTargets[i].origY);
            releasedSelf = true;
        }
    }
    if (kept != sDownCount) {
        log_user("[DOWN] restore targets=%d\n", sDownCount - kept);
    }
    sDownCount = kept;
    if (releasedSelf) DownUnparkCCT();
}

static void DownApplyPawn(uint64_t pawn, bool self) {
    uint64_t trans = 0;
    if (self ? !DownResolveSelfTransform(pawn, &trans)
             : !DownResolveEnemyBone(pawn, &trans)) return;
    bool ok = false;
    uint64_t entry = DownTransformEntry(trans, &ok);
    if (!ok) return;
    float y = ReadAddr<float>(entry + 4);
    if (!std::isfinite(y) || fabsf(y) > 1.0e6f) return;

    if (self) DownParkCCT(pawn);

    for (int i = 0; i < sDownCount; i++) {
        if (sDownTargets[i].entry != entry) continue;
        // Only an upward jump is the game repositioning the pawn (respawn,
        // teleport). Downward drift is the solver ejecting us and must not
        // become the new baseline.
        if (y - sDownTargets[i].origY > kDownRecaptureUp) {
            sDownTargets[i].origY = y;
        }
        sDownTargets[i].lastMs = SilentNowMs();
        float want = sDownTargets[i].origY - kDownOffset;
        if (self) DownWriteCCT(pawn, want);
        if (fabsf(y - want) <= kDownWriteEps) return;
        FeatureWrite<float>(entry + 4, want);
        return;
    }
    if (sDownCount >= kDownMaxTargets) return;
    // A respawned self pawn gets a new root slot: release the old one first.
    if (self) {
        for (int i = 0; i < sDownCount; i++) {
            if (!sDownTargets[i].self || sDownTargets[i].entry == entry) continue;
            if (isValidPtr(sDownTargets[i].entry)) {
                FeatureWrite<float>(sDownTargets[i].entry + 4, sDownTargets[i].origY);
            }
            if (isValidPtr(sDownTargets[i].pawn)) {
                DownWriteCCT(sDownTargets[i].pawn, sDownTargets[i].origY);
            }
            sDownTargets[i] = sDownTargets[--sDownCount];
            break;
        }
    }
    sDownTargets[sDownCount].entry = entry;
    sDownTargets[sDownCount].trans = trans;
    sDownTargets[sDownCount].pawn = pawn;
    sDownTargets[sDownCount].origY = y;
    sDownTargets[sDownCount].lastMs = SilentNowMs();
    sDownTargets[sDownCount].self = self;
    sDownCount++;

    FeatureWrite<float>(entry + 4, y - kDownOffset);
    if (self) DownWriteCCT(pawn, y - kDownOffset);
    Vector3 world = getPositionExtUncached(trans);
    log_user("[DOWN] capture pawn=0x%llx entry=0x%llx src=%s self=%d localY=%.3f worldY=%.3f offset=%.2f\n",
             (unsigned long long)pawn, (unsigned long long)entry,
             self ? "entity" : "bone", self ? 1 : 0, (double)y, (double)world.y,
             (double)kDownOffset);
}

static bool DownLocalFiring(uint64_t localPawn) {
    if (!isValidPtr(localPawn)) return false;
    if (ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerUGCStartFiring) != 0) return true;
    uint64_t shot = gShotCounter.load(std::memory_order_relaxed);
    uint64_t now = SilentNowMs();
    if (shot != sDownShotSeen) {
        sDownShotSeen = shot;
        sDownShotMs = now;
    }
    return sDownShotMs != 0 && now - sDownShotMs < kDownFireWindowMs;
}

static void DownEnemies(uint64_t localPawn) {
    uint64_t match = gEspCurrentMatch;
    if (!isValidPtr(match)) return;
    uint64_t dict = ReadAddr<uint64_t>(match + GameOffsets::MatchShortIdToPlayers);
    if (!isValidPtr(dict)) return;
    uint64_t entries = ReadAddr<uint64_t>(dict + GameOffsets::DictionaryEntries);
    int32_t count = ReadAddr<int32_t>(dict + GameOffsets::DictionaryCount);
    if (!isValidPtr(entries) || count <= 0 || count > 64) return;
    uint64_t capacity = ReadAddr<uint64_t>(entries + GameOffsets::ArrayLength);
    if (capacity == 0 || capacity > 256) return;

    COW_GamePlay_PlayerID_o localID = ReadPlayerID(localPawn);
    const bool haveLocalID = isValidPtr(localPawn);
    for (uint64_t i = 0; i < capacity && sDownCount < kDownMaxTargets; i++) {
        BytePlayerDictionaryEntry entry = {};
        if (!_read(entries + GameOffsets::ArrayItems +
                       GameOffsets::BytePlayerEntrySize * i,
                   &entry, sizeof(entry))) continue;
        if (entry.hashCode < 0 || !isValidPtr(entry.value)) continue;
        uint64_t pawn = entry.value;
        if (pawn == localPawn) continue;
        if (ReadAddr<uint8_t>(pawn + GameOffsets::EntityIsRecycle) != 0) continue;
        if (IsPlayerKnockedDown(pawn)) continue;
        if (haveLocalID && PlayerIDIsTeamMate(localID, ReadPlayerID(pawn))) continue;
        DownApplyPawn(pawn, false);
    }
}

void TickDownPlayerEnemy(uint64_t localPawn) {
    const bool self = FeatureOn(gPrefs.downPlayer);
    const bool enemies = FeatureOn(gPrefs.downEnemy);
    static bool sDownPrevSelf = false;
    static bool sDownPrevEnemies = false;
    if (self != sDownPrevSelf || enemies != sDownPrevEnemies) {
        sDownPrevSelf = self;
        sDownPrevEnemies = enemies;
        sDownLogged = false;
    }
    if (!self && !enemies) {
        if (sDownCount > 0 || sDownCCTParked) {
            // The sync pass disarms the Feature domain as soon as the last
            // toggle drops, but the captured Y values still have to go back.
            bool wasArmed = IsRemoteWriteDomainEnabled(RemoteWriteDomain::Feature);
            SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);
            DownRestore(DownRestoreWhich::All);
            DownUnparkCCT();
            if (!wasArmed) SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
        }
        return;
    }
    if (!FeatureInMatch()) {
        DownRestore(DownRestoreWhich::All);
        DownUnparkCCT();
        return;
    }
    // Self follows the render tick; the enemy drop is donor-gated to the local
    // fire window and every non-firing tick restores it.
    if (!self) {
        DownRestore(DownRestoreWhich::SelfOnly);
        DownUnparkCCT();
    } else if (isValidPtr(localPawn)) {
        DownApplyPawn(localPawn, true);
    }
    if (enemies) {
        if (DownLocalFiring(localPawn)) {
            uint64_t now = SilentNowMs();
            if (sDownEnemyLastMs == 0 || now - sDownEnemyLastMs >= kDownEnemyTickMs) {
                sDownEnemyLastMs = now;
                DownEnemies(localPawn);
            }
        } else {
            DownRestore(DownRestoreWhich::EnemiesOnly);
        }
    } else {
        DownRestore(DownRestoreWhich::EnemiesOnly);
    }

    if (!sDownLogged) {
        sDownLogged = true;
        log_user("[DOWN] active self=%d enemies=%d targets=%d\n",
                 self ? 1 : 0, enemies ? 1 : 0, sDownCount);
    }
    uint64_t nowMs = SilentNowMs();
    if (nowMs - sDownVerifyMs >= 1000) {
        sDownVerifyMs = nowMs;
        for (int i = 0; i < sDownCount; i++) {
            if (!sDownTargets[i].self) continue;
            Vector3 w = getPositionExtUncached(sDownTargets[i].trans);
            int g = -1, sc = -1, gh = -1;
            uint64_t cct = ReadAddr<uint64_t>(sDownTargets[i].pawn + GameOffsets::PlayerPhysicalCCT);
            if (isValidPtr(cct)) {
                g = ReadAddr<uint8_t>(cct + GameOffsets::PhysicalCCTUseGravity);
                sc = ReadAddr<uint8_t>(cct + GameOffsets::PhysicalCCTSolveCollisions);
                gh = ReadAddr<uint8_t>(cct + GameOffsets::PhysicalCCTDetectGroundHit);
            }
            log_user("[DOWN] verify self worldY=%.3f base=%.3f want=%.3f g=%d sc=%d gh=%d\n",
                     (double)w.y, (double)sDownTargets[i].origY,
                     (double)(sDownTargets[i].origY - kDownOffset), g, sc, gh);
            break;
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
    gPrefs.downPlayer     = [d boolForKey:@"renew.downPlayer"];
    gPrefs.downEnemy      = [d boolForKey:@"renew.downEnemy"];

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

    {
        float fs = [d objectForKey:@"renew.fireScale"] ? [d floatForKey:@"renew.fireScale"] : 0.45f;
        if (!(fs >= 0.25f) || fs > 1.0f) fs = 0.45f;
        gPrefs.fireScale = fs;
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
    static int sLoggedHead = -1;
    static int sLoggedAimPos = -1;
    if (headPct != sLoggedHead || gPrefs.aimPos != sLoggedAimPos) {
        sLoggedHead = headPct;
        sLoggedAimPos = gPrefs.aimPos;
        log_user("[SLIDER] headshot=%d%% legit=%d aimPos=%d\n",
                 headPct, gPrefs.silentLegit ? 1 : 0, gPrefs.aimPos);
    }

    bool anyFeature = AnyWriteFeatureEnabled();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, anyFeature);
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
// A previous run that was killed mid-match leaves its writes behind: the
// weapon's scatter cache, the UGCWeaponRepItem row it is copied from, and the
// shared WeaponData fire/repeat interval all survive the app. A narrowed cone
// or a shortened interval makes the client register hits the server rejects -
// the "every bullet deals fake damage" state after re-enabling the external in
// the same match. The original values are archived per weapon id in
// NSUserDefaults the first time a sane value is seen, so any later run (even
// after a kill) can put them back.
static void HealWeaponState(uint64_t localPawn) {
    static uint64_t sLastMs = 0;
    static uint64_t sLastWeapon = 0;
    uint64_t now = SilentNowMs();
    if (now - sLastMs < 500) return;
    sLastMs = now;

    uint64_t weapon = ResolveWeapon(localPawn);
    if (!isValidPtr(weapon) || weapon == sLastWeapon) return;
    uint64_t rep = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponRepItem);
    if (!isValidPtr(rep)) return;
    sLastWeapon = weapon;

    int itemId = GameWeaponItemId(weapon);
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    NSString *kFire = [NSString stringWithFormat:@"renew.orig.fire.%d", itemId];
    NSString *kRepeat = [NSString stringWithFormat:@"renew.orig.repeat.%d", itemId];
    NSString *kScatter = [NSString stringWithFormat:@"renew.orig.scatter.%d", itemId];
    NSString *kNum = [NSString stringWithFormat:@"renew.orig.scatternum.%d", itemId];

    float repFire = ReadAddr<float>(rep + GameOffsets::WeaponFireInterval);
    float repRepeat = ReadAddr<float>(rep + GameOffsets::WeaponRepeatFireInterval);
    float repScatter = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterMax);
    float repNum = ReadAddr<float>(rep + GameOffsets::WeaponRepScatterNum);
    uint64_t wd = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponData);

    int fixed = 0;
    // Fire / repeat interval: the game shares one WeaponData row per weapon id.
    if (repFire > 0.0f && repFire < 10.0f) {
        if ([d objectForKey:kFire] == nil) [d setFloat:repFire forKey:kFire];
        float arch = [d floatForKey:kFire];
        if (arch > 0.0f && arch < 10.0f && fabsf(repFire - arch) > 1e-4f) {
            FeatureWrite<float>(rep + GameOffsets::WeaponFireInterval, arch);
            fixed |= 1;
        }
        if (isValidPtr(wd) && arch > 0.0f) {
            float cur = ReadAddr<float>(wd + GameOffsets::WeaponDataFireInterval);
            if (std::isfinite(cur) && fabsf(cur - arch) > 1e-4f) {
                FeatureWrite<float>(wd + GameOffsets::WeaponDataFireInterval, arch);
                fixed |= 2;
            }
        }
    }
    if (repRepeat > 0.0f && repRepeat < 10.0f) {
        if ([d objectForKey:kRepeat] == nil) [d setFloat:repRepeat forKey:kRepeat];
        float arch = [d floatForKey:kRepeat];
        if (arch > 0.0f && arch < 10.0f && fabsf(repRepeat - arch) > 1e-4f) {
            FeatureWrite<float>(rep + GameOffsets::WeaponRepeatFireInterval, arch);
            fixed |= 4;
            repRepeat = arch;
        }
        if (isValidPtr(wd) && arch > 0.0f) {
            float cur = ReadAddr<float>(wd + GameOffsets::WeaponDataRepeatFireInterval);
            if (std::isfinite(cur) && fabsf(cur - arch) > 1e-4f) {
                FeatureWrite<float>(wd + GameOffsets::WeaponDataRepeatFireInterval, arch);
                fixed |= 8;
            }
        }
    }
    // Cone: ScatterMax on the rep, cached on the weapon at +0x110.
    if (repScatter > 1e-3f && repScatter < 1000.0f) {
        if ([d objectForKey:kScatter] == nil) [d setFloat:repScatter forKey:kScatter];
        float arch = [d floatForKey:kScatter];
        if (arch > 1e-3f && arch < 1000.0f && fabsf(repScatter - arch) > 1e-3f) {
            FeatureWrite<float>(rep + GameOffsets::WeaponRepScatterMax, arch);
            fixed |= 16;
            repScatter = arch;
        }
    } else {
        // A zeroed rep is the leftover of the old Zero Spread builds and cannot
        // be reconstructed: the game has to be restarted once.
        static int sWarnId = -999;
        if (sWarnId != itemId) {
            sWarnId = itemId;
            log_user("[HEAL] scatter=%.5f id=%d was zeroed by an older build; "
                     "restart Free Fire once to clear it\n",
                     (double)repScatter, itemId);
        }
    }
    if (repNum > 1e-3f && repNum < 1000.0f) {
        if ([d objectForKey:kNum] == nil) [d setFloat:repNum forKey:kNum];
    }
    {
        float cur = ReadAddr<float>(weapon + GameOffsets::WeaponScatterCache);
        if (repScatter > 1e-3f && std::isfinite(cur) &&
            fabsf(cur - repScatter) > 1e-3f) {
            FeatureWrite<float>(weapon + GameOffsets::WeaponScatterCache, repScatter);
            fixed |= 32;
        }
    }
    if (fixed) {
        log_user("[HEAL] weapon=0x%llx id=%d fire=%.4f repeat=%.4f scatter=%.4f fixed=%d\n",
                 (unsigned long long)weapon, itemId, (double)repFire,
                 (double)repRepeat, (double)repScatter, fixed);
    }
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
        TickDownPlayerEnemy(0);
        SilentStop();
        return;
    }

    if (!FeatureInMatch()) {
        // Lobby / menu: the match object is gone. Run one restore pass with
        // every preference forced off, then leave the game alone.
        static uint64_t sLobbyMs = 0;
        uint64_t now = SilentNowMs();
        if (sLobbyMs == 0 || now - sLobbyMs >= 5000) {
            if (sLobbyMs != 0) log_user("[MATCH] lobby - no writes\n");
            sLobbyMs = now;
        }
        SilentStop();
        sForceRestore = true;
        SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);
        TickSpeed(localPawn);
        TickSpeedTimer();
        TickTelaParada(localPawn);
        TickBackJump();
        TickHighCamera(localPawn);
        TickAttributes(localPawn);
            TickFireSpeed(localPawn);
        TickDownPlayerEnemy(localPawn);
        SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
        sForceRestore = false;
        return;
    }
    static bool sWasInMatch = false;
    if (!sWasInMatch) {
        sWasInMatch = true;
        log_user("[MATCH] in match - writes armed\n");
    }

    static uint64_t sWriteLogMs = 0;
    static uint64_t sWriteLast = 0;
    {
        uint64_t now = SilentNowMs();
        if (now - sWriteLogMs >= 5000) {
            uint64_t total = gFeatureWrites.load(std::memory_order_relaxed);
            if (sWriteLogMs != 0 && total != sWriteLast) {
                log_user("[WRITES] %llu/s total=%llu\n",
                         (unsigned long long)((total - sWriteLast) * 1000ULL /
                                              (now - sWriteLogMs)),
                         (unsigned long long)total);
            }
            sWriteLogMs = now;
            sWriteLast = total;
        }
    }

    HealWeaponState(localPawn);
    TickSpeed(localPawn);
    TickSpeedTimer();
    TickTelaParada(localPawn);
    TickBackJump();
    TickHighCamera(localPawn);
    TickAttributes(localPawn);
    TickFireSpeed(localPawn);
    TickDownPlayerEnemy(localPawn);
    TickSilentAim(localPawn, targetPawn);
}

void FeatureReset(void) {
    gPrefs.speed = false;
    gPrefs.speedLite = false;
    gPrefs.speedTimer = false;
    gPrefs.telaParada = false;
    gPrefs.backJump = false;
    gPrefs.highCamera = false;
    gPrefs.attrRadar = false;
    gPrefs.fireSpeed = false;
    gPrefs.attrNoReload = false;
    gPrefs.attrBigMag = false;
    gPrefs.silentAim = false;
    gPrefs.downPlayer = false;
    gPrefs.downEnemy = false;
    RestoreFireSpeed();
    SilentStop();
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, true);
    TickDownPlayerEnemy(0);

    TickSpeed(0);
    TickSpeedTimer();
    TickTelaParada(0);
    TickBackJump();
    TickHighCamera(0);
    TickAttributes(0);
    SetRemoteWriteDomainEnabled(RemoteWriteDomain::Feature, false);
}
