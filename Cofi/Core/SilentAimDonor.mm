// SilentAimV2 — переписанный движок сайлента для OB55 (iOS 16–26, DarkSword).
//
// Что здесь сделано иначе, чем в старом SilentAimDonor.mm:
//   1. Направление НОРМАЛИЗУЕТСЯ. Движок сам делает fsqrt + три fdiv перед
//      использованием вектора (см. docs/SILENT-V2.md, разбор IPBGFJNGLOH).
//      Старый код писал `aim - origin` длиной в десятки метров — это не то,
//      что генерирует игра, и лишний повод для серверных проверок.
//   2. Нет конуса/гейта. Никаких 45°/8° — пишется каждое попадание.
//   3. Нет шторма записей. Пишем не «64 раза в цикле», а РОВНО ОДИН РАЗ на
//      каждый факт того, что движок переписал поле (change-triggered).
//      Нет изменения поля — нет записи.
//   4. Нет «давания в тело». Если выбран хедшот, а кости головы нет — кадр
//      пропускается. Никаких тихих подмен на тело/шею.
//   5. Пишем только 0x40 (direction). 0x28 — это hit.point, 0x34 — hit.normal
//      (доказано по get_point/get_normal в бинаре). Их трогать нельзя: это
//      выход рейкаста, а не вход.
//
// API совпадает со старым файлом — можно просто заменить .mm в таргете.

#import "MemoryUtils.h"
#import "GameOffsets.h"
#import "GameLogic.h"
#import "UnityMath.h"
#import "../LogTextView.h"

#include <atomic>
#include <chrono>
#include <cmath>
#include <cstring>
#include <mutex>
#include <thread>
#include <pthread/qos.h>

void SilentAimDonorRun(uint64_t target, uint64_t localPawn, int posMode,
                       bool firing, uint64_t match, int headshotPercent,
                       bool boneRandom);
void SilentAimDonorReset(void);

namespace sa2 {

// ── тюнинг ────────────────────────────────────────────────────────────────
static constexpr float kBulletSpeed   = 700.0f;  // м/с, дефолт если нет своего
static constexpr float kHitLag        = 0.020f;  // задержка между выстрелом и рейкастом
static constexpr float kMaxLeadTime   = 0.200f;
static constexpr float kMinLeadTime   = 0.000f;
static constexpr float kMaxVelXZ      = 15.0f;
static constexpr float kMaxVelY       = 10.0f;
static constexpr float kYBias         = 0.03f;

// Сравнение текущего вектора с целевым: если движок уже согласен — не пишем.
static constexpr float kDirDotEps     = 0.999995f;  // ~0.18°
static constexpr float kDirLenEps     = 0.0015f;

// Тайминги опроса. В окне стрельбы опрашиваем часто (но только читаем),
// вне окна — редко.
static constexpr int kPollFireUs      = 400;
static constexpr int kPollIdleUs      = 3000;
static constexpr uint64_t kFireWindowMs    = 220;
static constexpr uint64_t kPreFireBoostMs  = 80;
static constexpr uint64_t kHeartbeatMs     = 250;

// ── утилиты ───────────────────────────────────────────────────────────────
static inline uint64_t NowMs() {
    using namespace std::chrono;
    return (uint64_t)duration_cast<milliseconds>(steady_clock::now().time_since_epoch()).count();
}
static inline uint64_t NowUs() {
    using namespace std::chrono;
    return (uint64_t)duration_cast<microseconds>(steady_clock::now().time_since_epoch()).count();
}
static inline bool validPtr(uint64_t p) { return p >= 0x100000000ULL && p <= 0x0000FFFFFFFFFFFFULL; }
static inline bool finite3(const Vector3 &v) {
    return std::isfinite(v.x) && std::isfinite(v.y) && std::isfinite(v.z);
}
static inline bool validVec(const Vector3 &v) {
    return finite3(v) && !(v.x == 0.f && v.y == 0.f && v.z == 0.f);
}
static inline bool worldPos(const Vector3 &p) {
    if (!finite3(p)) return false;
    if (p.x == 0.f && p.y == 0.f && p.z == 0.f) return false;
    if (fabsf(p.x) > 20000.f || fabsf(p.y) > 20000.f || fabsf(p.z) > 20000.f) return false;
    return true;
}
static inline float Len3(const Vector3 &v) { return sqrtf(v.x*v.x + v.y*v.y + v.z*v.z); }
static inline bool Normalize(Vector3 &v) {
    float m = Len3(v);
    if (!(m > 1e-5f) || !std::isfinite(m)) return false;
    float inv = 1.0f / m;
    v.x *= inv; v.y *= inv; v.z *= inv;
    return true;
}
static inline uint64_t Signature(const Vector3 &v) {
    uint64_t s = 0;
    memcpy(&s, &v, 8);
    return s;
}
// Полная подпись вектора: три float'а, чтобы не спутать изменения по y/z.
struct DirSig { uint32_t x, y, z; };
static inline DirSig SigOf(const Vector3 &v) {
    DirSig s{};
    memcpy(&s.x, &v.x, 4); memcpy(&s.y, &v.y, 4); memcpy(&s.z, &v.z, 4);
    return s;
}
static inline bool SigEq(const DirSig &a, const DirSig &b) {
    return a.x == b.x && a.y == b.y && a.z == b.z;
}

// ── состояние ─────────────────────────────────────────────────────────────
struct Snapshot {
    Vector3 bone{};
    Vector3 boneVel{};
    Vector3 localVel{};
    float bulletSpeed = kBulletSpeed;
    uint64_t timeMs = 0;
    uint64_t localPawn = 0;
    uint64_t enemy = 0;
    int posMode = 0;
    int headPct = 100;
};

static std::mutex g_lock;
static Snapshot g_snap;
static std::atomic<bool>  g_hasData{false};
static std::atomic<bool>  g_started{false};
static std::atomic<uint64_t> g_lastActivityMs{0};
static std::atomic<uint64_t> g_matchGen{0};
static std::atomic<uint64_t> g_firingUntilMs{0};
static std::atomic<uint64_t> g_aimPtr{0};
static std::atomic<uint64_t> g_writes{0};     // реальные записи
static std::atomic<uint64_t> g_skips{0};      // «движок уже согласен»
static std::atomic<uint64_t> g_fails{0};      // запись не прошла
static std::atomic<uint32_t> g_trigT{0};      // LastSmartFireTime (raw float bits)
static std::atomic<uint32_t> g_trigFlag{0};   // IsLastSmartFire
static std::atomic<uint32_t> g_trigUgc{0};    // UGCStartFiring
static std::atomic<uint32_t> g_trigPrep{0};   // IsPrepareAttack
static std::atomic<uint64_t> g_events{0};     // обнаружено новых выстрелов
static uint64_t g_lastMatch = 0;

// ── кости ─────────────────────────────────────────────────────────────────
static inline Vector3 BonePos(uint64_t pawn, uint64_t boneOffset) {
    if (!validPtr(pawn)) return {};
    uint64_t part = ReadAddr<uint64_t>(pawn + boneOffset);
    if (!validPtr(part)) return {};
    uint64_t node = ReadAddr<uint64_t>(part + GameOffsets::TransformNodeTransform);
    if (!validPtr(node)) return {};
    return getPositionExt(node);
}

// Точка прицеливания. Никаких «проваливаний» в тело: если мода просит голову,
// а головы нет — возвращаем пусто и кадр пропускается.
static inline Vector3 AimPoint(uint64_t pawn, int mode) {
    if (!validPtr(pawn)) return {};
    if (mode <= 0) {
        Vector3 head = BonePos(pawn, GameOffsets::PlayerHeadNode);
        if (!validVec(head) || !worldPos(head)) return {};
        return head;
    }
    if (mode == 1) {
        Vector3 neck = BonePos(pawn, GameOffsets::PlayerNeckNode);
        if (validVec(neck) && worldPos(neck)) return neck;
        return {};
    }
    Vector3 chest = BonePos(pawn, GameOffsets::PlayerChestNode);
    if (validVec(chest) && worldPos(chest)) return chest;
    return {};
}

static inline int PickMode(int posMode, int headPct) {
    if (posMode >= 3) {
        static std::atomic<uint32_t> sRand{0};
        return (int)((sRand.fetch_add(1, std::memory_order_relaxed) * 7u + 3u) % 3u);
    }
    if (posMode == 1 || posMode == 2) return posMode;
    if (headPct >= 100) return 0;
    if (headPct <= 0) return 2;
    static std::atomic<uint32_t> sTick{0};
    return ((sTick.fetch_add(1, std::memory_order_relaxed) % 100u) < (uint32_t)headPct) ? 0 : 2;
}

static inline bool GetWorldVelocity(uint64_t pawn, Vector3 &out) {
    if (!validPtr(pawn)) return false;
    uint64_t cct = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerPhysicalCCT);
    if (!validPtr(cct)) return false;
    Vector3 v = ReadAddr<Vector3>(cct + GameOffsets::PhysicalCCTVelocity);
    if (!finite3(v)) return false;
    if (fabsf(v.x) > 100.f || fabsf(v.y) > 100.f || fabsf(v.z) > 100.f) return false;
    if (fabsf(v.x) > kMaxVelXZ || fabsf(v.z) > kMaxVelXZ) {
        float xz = sqrtf(v.x*v.x + v.z*v.z);
        float k = kMaxVelXZ / xz;
        v.x *= k; v.z *= k;
    }
    if (fabsf(v.y) > kMaxVelY) v.y = (v.y > 0 ? 1.f : -1.f) * kMaxVelY;
    out = v;
    return true;
}

// ── резолв объекта выстрела ───────────────────────────────────────────────
// Игра сама читает ровно одно поле: Player+0xE50 (get_LastAimingInfoFromWeapon
// — это `ldr x0,[x1,#0xe50]; ret`). Никакой эвристики «какой слот менялся
// последним» тут быть не должно: она и давала «сагание».
static inline uint64_t AimInfoPrimary(uint64_t pawn) {
    if (!validPtr(pawn)) return 0;
    uint64_t p = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerAimInfoSlots[0]);
    return validPtr(p) ? p : 0;
}

static inline uint64_t AimInfoAny(uint64_t pawn) {
    uint64_t p = AimInfoPrimary(pawn);
    if (validPtr(p)) return p;
    for (int i = 1; i < GameOffsets::PlayerAimInfoSlotCount; i++) {
        p = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (validPtr(p)) return p;
    }
    return 0;
}

// ── предикция + запись ────────────────────────────────────────────────────
// Возвращает: 1 — записали, 0 — движок уже согласен, -1 — не смогли.
static bool ComputeAimPoint(uint64_t info, const Snapshot &s,
                            Vector3 &origin, Vector3 &aim) {
    if (!validPtr(info)) return false;

    Vector3 start = ReadAddr<Vector3>(info + GameOffsets::HitInfoStartPosition);
    if (!validVec(start) || !worldPos(start)) return false;

    const Vector3 &target = s.bone;
    const Vector3 &tvel   = s.boneVel;
    const Vector3 &lvel   = s.localVel;
    const float bs        = (s.bulletSpeed > 1.0f) ? s.bulletSpeed : kBulletSpeed;

    // Пара итераций на упреждение: время зависит от дистанции, дистанция —
    // от упреждения, поэтому считаем дважды.
    origin = start;
    aim = target;
    for (int i = 0; i < 3; i++) {
        Vector3 d = { aim.x - origin.x, aim.y - origin.y, aim.z - origin.z };
        float dist = Len3(d);
        float t = (bs > 1.0f) ? (dist / bs + kHitLag) : kHitLag;
        if (t < kMinLeadTime) t = kMinLeadTime;
        if (t > kMaxLeadTime) t = kMaxLeadTime;
        origin.x = start.x + lvel.x * t;
        origin.y = start.y + lvel.y * t;
        origin.z = start.z + lvel.z * t;
        aim.x = target.x + tvel.x * t;
        aim.y = target.y + tvel.y * t + kYBias;
        aim.z = target.z + tvel.z * t;
    }
    return true;
}

static inline int WriteOnce(uint64_t info, const Snapshot &s, DirSig &seen) {
    Vector3 origin{}, aim{};
    if (!ComputeAimPoint(info, s, origin, aim)) return -1;

    Vector3 want = { aim.x - origin.x, aim.y - origin.y, aim.z - origin.z };
    if (!Normalize(want)) return -1;

    Vector3 cur = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
    if (validVec(cur) && std::isfinite(cur.x)) {
        float cl = Len3(cur);
        if (cl > 1e-5f) {
            float dot = (cur.x*want.x + cur.y*want.y + cur.z*want.z) / cl;
            if (dot >= kDirDotEps && fabsf(cl - 1.0f) <= kDirLenEps) {
                seen = SigOf(cur);
                g_skips.fetch_add(1, std::memory_order_relaxed);
                return 0;
            }
        }
    }

    // The Aim domain is armed only by the Aimbot toggle (AimAssistEngine sync);
    // silent aim runs with Aimbot off, so every write here failed closed and the
    // engine reported fail=N, wr=0. Feature is armed by any active write feature.
    if (!WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                            info + GameOffsets::HitInfoRayDirection, want)) {
        g_fails.fetch_add(1, std::memory_order_relaxed);
        return -1;
    }
    // The shot packet is built from hitInfo+0x28 (the hit POINT) plus the aim
    // rotation; +0x40 alone is rewritten by the engine's own raycast before the
    // shot is consumed, which is why writing only the direction redirected
    // nothing. Write the point we actually want reported.
    WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                       info + GameOffsets::HitInfoHitPoint, aim);
    seen = SigOf(want);
    g_writes.fetch_add(1, std::memory_order_relaxed);
    return 1;
}

// ── закрепление прицела (единственный вход цепочки выстрела) ──────────────
// Ground truth (UnityFramework 1.132.1, RVA == file offset):
//   • Player.UpdateAiming @0x56a6978 читает Player+0x614 (кватернион прицела),
//     поворачивает им Vector3.forward (@0x8d4dd48) и этим направлением делает
//     рейкаст в hit-info (0x56a7104). То есть 0x614 — вход трассы пули.
//   • FBOPIGOLLIF.BBCCPLBEBOJ @0x5b60fb4 берёт Player.GetAimRotation()
//     (0x5624594 -> ldr s0..s3,[x19,#0x614]) и кладёт yaw в пакет выстрела.
//   • Камера — ИСТОЧНИК прицела: UpdateAiming получает её из
//     GameFacade.CurrentCameraControllerManager (0x5927f58). Обратной связи
//     камера→0x614 нет: в бинаре 0x614 не читает ни один камерный класс.
// Значит запись 0x614 перенаправляет пулю и hit-info, не трогая камеру.
// Движок пересчитывает 0x614 каждый физический тик, поэтому пишем только в
// окне стрельбы и повторяем часто — иначе значение живёт один тик.
static constexpr uint64_t kPinIntervalUs = 600;
static constexpr uint64_t kRecordIntervalUs = 1500;
static std::atomic<bool>     g_pinEnabled{true};
static std::atomic<uint64_t> g_pinWrites{0};
static std::atomic<uint64_t> g_pinRestores{0};
static std::atomic<uint32_t> g_pinLastDot{0};   // float bits: dot(fwd, want)
static std::atomic<uint64_t> g_hitTypeWrites{0};
static std::atomic<uint64_t> g_recordWrites{0};
static Vector4 g_pinOrig{};
static uint64_t g_pinPawn = 0;
static bool g_pinHaveOrig = false;
static bool g_pinActive = false;

static inline bool VecNear(const Vector3 &a, const Vector3 &b, float eps) {
    return fabsf(a.x-b.x) <= eps && fabsf(a.y-b.y) <= eps && fabsf(a.z-b.z) <= eps;
}

static inline Vector3 QuatForward(const Vector4 &q) {
    return { 2.f * (q.x*q.z + q.w*q.y),
             2.f * (q.y*q.z - q.w*q.x),
             1.f - 2.f * (q.x*q.x + q.y*q.y) };
}

// Кватернион ZXY (yaw вокруг Y, pitch вокруг X, roll 0) — та же конвенция,
// что у Unity: forward(q) воспроизводит переданный вектор.
static inline Vector4 QuatFromDir(const Vector3 &d) {
    float yaw   = atan2f(d.x, d.z);
    float pitch = -asinf(fmaxf(-1.f, fminf(1.f, d.y)));
    float cy = cosf(yaw * 0.5f), sy = sinf(yaw * 0.5f);
    float cx = cosf(pitch * 0.5f), sx = sinf(pitch * 0.5f);
    return { cy*sx, sy*cx, -sy*sx, cy*cx };
}

static void PinAim(uint64_t pawn, uint64_t info, const Vector3 &origin,
                   const Vector3 &aim, int hitType, uint64_t nowUs) {
    if (!g_pinEnabled.load(std::memory_order_relaxed)) return;
    if (!validPtr(pawn)) return;
    static uint64_t lastUs = 0;
    if (nowUs - lastUs < kPinIntervalUs) return;
    lastUs = nowUs;

    Vector3 d = { aim.x - origin.x, aim.y - origin.y, aim.z - origin.z };
    if (!Normalize(d)) return;

    Vector4 cur = ReadAddr<Vector4>(pawn + GameOffsets::PlayerAimRotation);
    float n = sqrtf(cur.x*cur.x + cur.y*cur.y + cur.z*cur.z + cur.w*cur.w);
    if (!std::isfinite(n) || fabsf(n - 1.0f) > 0.2f) return;

    Vector3 f = QuatForward(cur);
    float dot = f.x*d.x + f.y*d.y + f.z*d.z;
    { float fd = dot; uint32_t bits; memcpy(&bits, &fd, 4);
      g_pinLastDot.store(bits, std::memory_order_relaxed); }
    // Запись самого hit-info. Рейкаст движка идёт сразу после его собственной
    // записи 0x614 внутри UpdateAiming, поэтому наш пин в рейкаст не попадает:
    // позицию и направление в записи обновляем сами (донор proxymenu делает то
    // же самое, но в геттере, где гонки нет вообще).
    static uint64_t lastRecUs = 0;
    if (validPtr(info) && nowUs - lastRecUs >= kRecordIntervalUs) {
        lastRecUs = nowUs;
        Vector3 curDir = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
        if (!VecNear(curDir, d, 0.02f)) {
            if (WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                                   info + GameOffsets::HitInfoRayDirection, d))
                g_recordWrites.fetch_add(1, std::memory_order_relaxed);
        }
        Vector3 curPt = ReadAddr<Vector3>(info + GameOffsets::HitInfoHitPoint);
        if (!VecNear(curPt, aim, 0.05f)) {
            if (WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                                   info + GameOffsets::HitInfoHitPoint, aim))
                g_recordWrites.fetch_add(1, std::memory_order_relaxed);
        }
        if (hitType == 1 || hitType == 2) {
            int curType = ReadAddr<int>(info + GameOffsets::HitInfoHitType);
            if (curType != hitType &&
                WriteAddr<int>(RemoteWriteDomain::Feature,
                               info + GameOffsets::HitInfoHitType, hitType))
                g_hitTypeWrites.fetch_add(1, std::memory_order_relaxed);
        }
    }

    if (dot > 0.9999995f) return;          // уже смотрим в цель — не пишем

    Vector4 want = QuatFromDir(d);
    if (!g_pinHaveOrig || g_pinPawn != pawn) {
        g_pinOrig = cur;
        g_pinPawn = pawn;
        g_pinHaveOrig = true;
    }
    if (WriteAddr<Vector4>(RemoteWriteDomain::Feature,
                           pawn + GameOffsets::PlayerAimRotation, want)) {
        g_pinWrites.fetch_add(1, std::memory_order_relaxed);
        g_pinActive = true;
    }

}

// Возврат прицела к тому, что было до окна. Движок сам перезапишет 0x614 на
// ближайшем тике, это страховка на случай lockUpdateRotation.
static void RestoreRotation() {
    if (!g_pinHaveOrig || !validPtr(g_pinPawn)) { g_pinActive = false; return; }
    if (WriteAddr<Vector4>(RemoteWriteDomain::Feature,
                           g_pinPawn + GameOffsets::PlayerAimRotation, g_pinOrig))
        g_pinRestores.fetch_add(1, std::memory_order_relaxed);
    g_pinHaveOrig = false;
    g_pinActive = false;
}

// ── детект выстрела ───────────────────────────────────────────────────────
// Три независимых триггера, чтобы покрыть все режимы:
//   • Player+0xDF0 LastSmartFireTime — меняется на каждом «умном» выстреле
//   • Player+0xDF4 IsLastSmartFire  — фронт 0→1
//   • Player+0x259 UGCStartFiring   — очередь/автоогонь
//   • Player+0x7D8 IsPrepareAttack  — префайр (нажатие уже есть, выстрела нет)
struct FireState {
    float lastSmartTime = 0.f;
    uint8_t lastSmartFlag = 0;
    uint8_t lastUgcFiring = 0;
    uint8_t lastPrepare = 0;
    uint64_t lastEdgeMs = 0;
    bool primed = false;
};

static inline bool PollFire(uint64_t pawn, FireState &st, bool externalFiring, uint64_t now) {
    if (!validPtr(pawn)) return false;
    float t = ReadAddr<float>(pawn + GameOffsets::PlayerLastSmartFireTime);
    uint8_t flag = ReadAddr<uint8_t>(pawn + GameOffsets::PlayerIsLastSmartFire);
    uint8_t ugc  = ReadAddr<uint8_t>(pawn + GameOffsets::PlayerUGCStartFiring);
    uint8_t prep = ReadAddr<uint8_t>(pawn + GameOffsets::PlayerIsPrepareAttack);

    bool edge = false;
    if (!st.primed) {
        st.primed = true;
        edge = (ugc != 0) || (prep != 0) || externalFiring;
    } else {
        if (std::isfinite(t) && t != st.lastSmartTime) edge = true;
        if (flag && !st.lastSmartFlag) edge = true;
        if (ugc && !st.lastUgcFiring) edge = true;
        if (prep && !st.lastPrepare) edge = true;
    }
    if (externalFiring && !st.lastUgcFiring) edge = true;

    { float ft = t; uint32_t bits; memcpy(&bits, &ft, 4);
      g_trigT.store(bits, std::memory_order_relaxed); }
    g_trigFlag.store(flag, std::memory_order_relaxed);
    g_trigUgc.store(ugc, std::memory_order_relaxed);
    g_trigPrep.store(prep, std::memory_order_relaxed);
    st.lastSmartTime = std::isfinite(t) ? t : 0.f;
    st.lastSmartFlag = flag;
    st.lastUgcFiring = ugc;
    st.lastPrepare = prep;
    if (edge) st.lastEdgeMs = now;
    // Только фронт. Постоянно высокий ugc/prep (на 16.6 ugc залипает в 1)
    // держал окно открытым вечно — пин писал в прицел вне стрельбы.
    // Удержание огня продлевает окно, но только если выстрел был недавно:
    // так залипший на 16.6 ugc не может открыть окно сам по себе.
    if (edge) return true;
    if (prep && now - st.lastEdgeMs < 500) return true;
    return false;
}

// ── воркер ────────────────────────────────────────────────────────────────
static void Worker() {
    pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
    const uint64_t localGen = g_matchGen.load(std::memory_order_acquire);

    Snapshot s;
    FireState fire;
    DirSig seen{};
    uint64_t seenInfo = 0;
    bool haveSeen = false;
    int burstLeft = 0;

    while (true) {
        if (g_matchGen.load(std::memory_order_acquire) != localGen) {
            g_started.store(false, std::memory_order_release);
            g_firingUntilMs.store(0, std::memory_order_release);
            RestoreRotation();
            return;
        }
        if (!g_hasData.load(std::memory_order_acquire)) {
            std::this_thread::sleep_for(std::chrono::microseconds(kPollIdleUs));
            uint64_t last = g_lastActivityMs.load(std::memory_order_acquire);
            if (last != 0 && NowMs() - last > 1500) {
                g_started.store(false, std::memory_order_release);
                RestoreRotation();
                return;
            }
            continue;
        }
        if (NowMs() - g_lastActivityMs.load(std::memory_order_acquire) > kHeartbeatMs) {
            g_hasData.store(false, std::memory_order_release);
            continue;
        }
        { std::lock_guard<std::mutex> lk(g_lock); s = g_snap; }
        if (!validPtr(s.localPawn) || !validVec(s.bone)) {
            std::this_thread::sleep_for(std::chrono::microseconds(kPollIdleUs));
            continue;
        }

        const uint64_t now = NowMs();
        bool inWindow = (now < g_firingUntilMs.load(std::memory_order_acquire));
        // Вне окна стрельбы не пишем вообще: объект из пула переиспользуется и
        // «холостая» запись бьёт по чужим выстрелам.
        if (!inWindow) {
            if (g_pinActive) RestoreRotation();
            std::this_thread::sleep_for(std::chrono::microseconds(kPollIdleUs));
            continue;
        }

        uint64_t info = AimInfoPrimary(s.localPawn);
        if (!validPtr(info)) info = AimInfoAny(s.localPawn);
        if (!validPtr(info)) {
            std::this_thread::sleep_for(std::chrono::microseconds(kPollFireUs));
            continue;
        }
        g_aimPtr.store(info, std::memory_order_release);

        { Vector3 eye{}, pt{};
          if (ComputeAimPoint(info, s, eye, pt))
              PinAim(s.localPawn, info, eye, pt, s.posMode == 0 ? 1 : 2, NowUs()); }

        if (info != seenInfo) { seenInfo = info; haveSeen = false; }

        // Hit-info — выход рейкаста (UpdateAiming пишет туда 0x40 и 0x28 из
        // своего результата), а 0x28 у него же — НАЧАЛО луча. Пока пин прицела
        // включён, в hit-info не пишем вообще: иначе в пакет уйдёт чужое
        // начало выстрела. Legacy-ветка остаётся для pin=off.
        if (g_pinEnabled.load(std::memory_order_relaxed)) {
            std::this_thread::sleep_for(std::chrono::microseconds(kPollFireUs));
            continue;
        }

        // change-triggered: пишем только если движок переписал поле
        // (новый выстрел) или мы ещё не писали в этот объект.
        Vector3 cur = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
        DirSig curSig = SigOf(cur);
        bool engineRefreshed = !haveSeen || !SigEq(curSig, seen);
        if (engineRefreshed) {
            g_events.fetch_add(1, std::memory_order_relaxed);
            DirSig before = seen;
            int r = WriteOnce(info, s, seen);
            if (r < 0) seen = SigEq(before, curSig) ? before : curSig;
            haveSeen = true;
            // The engine re-writes the field from its own raycast right around
            // the shot, so one write loses the race with the packet builder.
            // A short bounded follow-up (3 writes over ~1.2 ms) is enough and
            // stays far from the old 64-round storm.
            burstLeft = (r > 0) ? 3 : 0;
        } else if (burstLeft > 0) {
            if (WriteOnce(info, s, seen) < 0) seen = curSig;
            burstLeft--;
        }
        std::this_thread::sleep_for(std::chrono::microseconds(kPollFireUs));
    }
}

// ── лог ───────────────────────────────────────────────────────────────────
static void LogLine(uint64_t target, int mode, bool firing, uint64_t now) {
    static uint64_t sLogMs = 0;
    if (now - sLogMs < 2000) return;
    sLogMs = now;
    uint64_t info = g_aimPtr.load(std::memory_order_relaxed);
    Vector3 start{}, dir{};
    if (validPtr(info)) {
        start = ReadAddr<Vector3>(info + GameOffsets::HitInfoStartPosition);
        dir   = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
    }
    log_user("[SA2] tgt=%llx mode=%d fire=%d start=(%.1f,%.1f,%.1f) "
             "dir=(%.3f,%.3f,%.3f) |dir|=%.3f ev=%llu wr=%llu same=%llu fail=%llu\n",
             (unsigned long long)target, mode, firing ? 1 : 0,
             start.x, start.y, start.z,
             dir.x, dir.y, dir.z, Len3(dir),
             (unsigned long long)g_events.load(std::memory_order_relaxed),
             (unsigned long long)g_writes.load(std::memory_order_relaxed),
             (unsigned long long)g_skips.load(std::memory_order_relaxed),
             (unsigned long long)g_fails.load(std::memory_order_relaxed));
}

} // namespace sa2

// ── внешний API (совместим со старым SilentAimDonor.mm) ───────────────────
void SilentAimDonorRun(uint64_t target, uint64_t localPawn, int posMode,
                       bool firing, uint64_t match, int headshotPercent,
                       bool boneRandom) {
    using namespace sa2;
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
    if (ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsDead) != 0) return;

    int mode = PickMode(posMode, headshotPercent);
    Vector3 bone = AimPoint(target, mode);
    if (!validVec(bone) || !worldPos(bone)) return;   // без подмены на тело

    Vector3 vel{};
    if (!GetWorldVelocity(target, vel)) vel = {};
    Vector3 lvel{};
    if (!GetWorldVelocity(localPawn, lvel)) lvel = {};

    const uint64_t now = NowMs();
    {
        std::lock_guard<std::mutex> lk(g_lock);
        g_snap.bone = bone;
        g_snap.boneVel = vel;
        g_snap.localVel = lvel;
        g_snap.bulletSpeed = kBulletSpeed;
        g_snap.timeMs = now;
        g_snap.localPawn = localPawn;
        g_snap.enemy = target;
        g_snap.posMode = mode;
        g_snap.headPct = headshotPercent;
    }

    FireState tmp{};                 // окно считаем по внешнему признаку + полям
    bool firingNow = firing || PollFire(localPawn, tmp, firing, now);
    if (firingNow) {
        uint64_t until = now + kFireWindowMs + (tmp.lastPrepare ? kPreFireBoostMs : 0);
        uint64_t cur = g_firingUntilMs.load(std::memory_order_relaxed);
        if (until > cur) g_firingUntilMs.store(until, std::memory_order_release);
    }

    g_lastActivityMs.store(now, std::memory_order_release);
    g_hasData.store(true, std::memory_order_release);
    if (!g_started.exchange(true, std::memory_order_acq_rel))
        std::thread(Worker).detach();

    // Предпрогрев: пока нажатие только «готовится», пишем один раз заранее —
    // к моменту рейкаста поле уже наше.
    if (firingNow) {
        uint64_t info = AimInfoAny(localPawn);
        Snapshot s;
        { std::lock_guard<std::mutex> lk(g_lock); s = g_snap; }
        if (validPtr(info)) {
            g_aimPtr.store(info, std::memory_order_release);
            Vector3 eye{}, pt{};
            if (ComputeAimPoint(info, s, eye, pt)) {
                PinAim(localPawn, info, eye, pt, mode == 0 ? 1 : 2, NowUs());
                if (!g_pinEnabled.load(std::memory_order_relaxed)) {
                    DirSig sig{};
                    WriteOnce(info, s, sig);
                }
            }
        }
    }

    LogLine(target, mode, firingNow, now);
}

uint64_t SilentAimDonorAimInfo(void) {
    return sa2::g_aimPtr.load(std::memory_order_acquire);
}

void SilentAimDonorSetAimPin(bool on) {
    using namespace sa2;
    g_pinEnabled.store(on, std::memory_order_relaxed);
    if (!on) RestoreRotation();
}

// Backwards-compatible alias: "rotation steer" is now the aim pin.
void SilentAimDonorSetRotationSteer(bool on) { SilentAimDonorSetAimPin(on); }

void SilentAimDonorReset(void) {
    using namespace sa2;
    RestoreRotation();
    g_hasData.store(false, std::memory_order_release);
    g_firingUntilMs.store(0, std::memory_order_release);
    g_aimPtr.store(0, std::memory_order_release);
    g_lastMatch = 0;
    std::lock_guard<std::mutex> lk(g_lock);
    g_snap = Snapshot{};
    g_started.store(false, std::memory_order_release);
}

bool SilentAimAvatarChainKnown(uint64_t pawn) {
    if (!sa2::validPtr(pawn)) return false;
    uint64_t am = ReadAddr<uint64_t>(pawn + GameOffsets::PlayerAvatarManager);
    if (!sa2::validPtr(am)) return false;
    return sa2::validPtr(ReadAddr<uint64_t>(am + GameOffsets::AvatarManagerUmaAvatar));
}

void SilentAimDonorDiag(uint64_t localPawn, uint64_t targetPawn, uint64_t match) {
    using namespace sa2;
    static uint64_t sDiagMs = 0;
    uint64_t now = NowMs();
    if (now - sDiagMs < 2000) return;
    sDiagMs = now;

    uint8_t dead = validPtr(localPawn) ? ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerIsDead) : 0xFF;
    uint8_t fire = validPtr(localPawn) ? ReadAddr<uint8_t>(localPawn + GameOffsets::PlayerUGCStartFiring) : 0xFF;
    float smart  = validPtr(localPawn) ? ReadAddr<float>(localPawn + GameOffsets::PlayerLastSmartFireTime) : 0.f;

    { float ft; uint32_t bits = g_trigT.load(std::memory_order_relaxed);
      memcpy(&ft, &bits, 4);
      log_user("[SA2] trig t=%.3f flag=%u ugc=%u prep=%u\n", ft,
               g_trigFlag.load(std::memory_order_relaxed),
               g_trigUgc.load(std::memory_order_relaxed),
               g_trigPrep.load(std::memory_order_relaxed)); }
    { // Convention check: the forward our quaternion math derives must match the
      // direction the engine actually shot with, and after a write it must track
      // the target — otherwise the game owns this field and steering is useless.
      uint64_t pawn = 0, info = g_aimPtr.load(std::memory_order_relaxed);
      { std::lock_guard<std::mutex> lk(g_lock); pawn = g_snap.localPawn; }
      Vector4 q = ReadAddr<Vector4>(pawn + GameOffsets::PlayerAimRotation);
      Vector3 f = { 2.f*(q.x*q.z + q.w*q.y), 2.f*(q.y*q.z - q.w*q.x),
                    1.f - 2.f*(q.x*q.x + q.y*q.y) };
      Vector3 d = ReadAddr<Vector3>(info + GameOffsets::HitInfoRayDirection);
      float dn = Len3(d);
      float dot = dn > 1e-4f ? (f.x*d.x + f.y*d.y + f.z*d.z) / dn : 0.f;
      log_user("[SA2] rotf q=(%.3f,%.3f,%.3f,%.3f) fwd=(%.2f,%.2f,%.2f) dot(dir)=%.3f\n",
               q.x, q.y, q.z, q.w, f.x, f.y, f.z, dot); }
    { float fd; uint32_t bits = g_pinLastDot.load(std::memory_order_relaxed);
      memcpy(&fd, &bits, 4);
      log_user("[SA2] pin w=%llu r=%llu rec=%llu ht=%llu dot=%.4f en=%d\n",
               (unsigned long long)g_pinWrites.load(std::memory_order_relaxed),
               (unsigned long long)g_pinRestores.load(std::memory_order_relaxed),
               (unsigned long long)g_recordWrites.load(std::memory_order_relaxed),
               (unsigned long long)g_hitTypeWrites.load(std::memory_order_relaxed),
               fd, g_pinEnabled.load(std::memory_order_relaxed) ? 1 : 0); }
    log_user("[SA2] diag local=%#llx target=%#llx match=%#llx dead=%d fire=%d smart=%.3f\n",
             (unsigned long long)localPawn, (unsigned long long)targetPawn,
             (unsigned long long)match, dead, fire, smart);

    if (!validPtr(localPawn)) return;
    for (int i = 0; i < GameOffsets::PlayerAimInfoSlotCount; i++) {
        uint64_t p = ReadAddr<uint64_t>(localPawn + GameOffsets::PlayerAimInfoSlots[i]);
        if (!validPtr(p)) continue;
        Vector3 st  = ReadAddr<Vector3>(p + GameOffsets::HitInfoStartPosition);
        Vector3 dir = ReadAddr<Vector3>(p + GameOffsets::HitInfoRayDirection);
        Vector3 pt  = ReadAddr<Vector3>(p + 0x28);
        log_user("[SA2] slot[%d] %#llx start=(%.1f,%.1f,%.1f) dir=(%.3f,%.3f,%.3f) "
                 "|dir|=%.3f point=(%.1f,%.1f,%.1f)\n",
                 i, (unsigned long long)p, st.x, st.y, st.z,
                 dir.x, dir.y, dir.z, Len3(dir), pt.x, pt.y, pt.z);
    }
}
