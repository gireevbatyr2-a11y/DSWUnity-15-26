// Stealth write policy for SilentAimDonor.mm — replaces the 45° reject gate.
// Apply on top of the fix68 file (restore of 21ea69f). Reference for the
// policy: docs/ANTIDETECT.md §3. Values are tuned conservatively; tighten
// kConeMaxDeg downward (6°) if bans persist with pre<10° in the logs.

// --- add next to the other k* constants in donor_silent ---
// static constexpr float    kConeMaxDeg       = 8.0f;   // never exceed this angle vs the game ray
// static constexpr float    kJitterDeg        = 0.6f;   // per-write random perturbation
// static constexpr float    kMissDeg          = 2.5f;   // deviation above which misses may happen
// static constexpr float    kMissRate         = 0.12f;  // P(skip correction) when pre > kMissDeg
// static constexpr uint64_t kMinWriteIntervalMs = 3;    // field-write rate limit
// static constexpr uint64_t kRestoreMaxAgeMs  = 2000;   // don't restore stale snapshots

// --- add state ---
// static std::atomic<uint64_t> g_lastFieldWriteMs{0};
// static std::atomic<uint64_t> g_lastShotMs{0};   // NowMs() at last accepted write
// static std::atomic<uint64_t> g_missCount{0};
// static std::atomic<uint64_t> g_restoreCount{0};
// static Vector3 g_restoreDir{};
// static bool    g_restoreValid = false;
// static bool    g_restoreArmed = false;

static inline float AngleDeg(const Vector3& a, const Vector3& b) {
    float ma = Length3(a), mb = Length3(b);
    if (ma <= 1e-4f || mb <= 1e-4f) return 0.f;
    float c = (a.x*b.x + a.y*b.y + a.z*b.z) / (ma*mb);
    if (c > 1.f) c = 1.f; else if (c < -1.f) c = -1.f;
    return acosf(c) * 57.29578f;
}

// Rotate v toward target by at most maxDeg (Rodrigues). v/target need not be
// unit; result is normalized.
static inline Vector3 ClampDirection(const Vector3& v, const Vector3& target,
                                     float maxDeg) {
    Vector3 vn = { v.x/Length3(v), v.y/Length3(v), v.z/Length3(v) };
    Vector3 tn = { target.x/Length3(target), target.y/Length3(target),
                   target.z/Length3(target) };
    float cosA = vn.x*tn.x + vn.y*tn.y + vn.z*tn.z;
    if (cosA > 1.f) cosA = 1.f; else if (cosA < -1.f) cosA = -1.f;
    float angDeg = acosf(cosA) * 57.29578f;
    if (angDeg <= maxDeg || angDeg >= 179.9f) return vn;
    // axis = normalize(cross(vn, tn)); rotate vn by (angDeg - maxDeg).
    Vector3 axis = { vn.y*tn.z - vn.z*tn.y,
                     vn.z*tn.x - vn.x*tn.z,
                     vn.x*tn.y - vn.y*tn.x };
    float al = Length3(axis);
    if (al <= 1e-6f) return tn;   // ~180° apart: no meaningful cone, take target
    axis.x/=al; axis.y/=al; axis.z/=al;
    float rad = (angDeg - maxDeg) * 0.01745329f;
    float c = cosf(rad), s = sinf(rad);
    float d = axis.x*vn.x + axis.y*vn.y + axis.z*vn.z;
    Vector3 cr = { axis.y*vn.z - axis.z*vn.y,
                   axis.z*vn.x - axis.x*vn.z,
                   axis.x*vn.y - axis.y*vn.x };
    return { vn.x*c + cr.x*s + axis.x*d,
             vn.y*c + cr.y*s + axis.y*d,
             vn.z*c + cr.z*s + axis.z*d };
}

// --- replace the gate + write block inside WriteSilentDir ---
//     Vector3 dir = { aim.x - origin.x, aim.y - origin.y, aim.z - origin.z };
//     float m = Length3(dir);
//     if (m <= 1e-4f) return false;
//     ... (pre-clamp deviation, clamp, jitter, miss budget, rate limit,
//          snapshot for restore) ...
//
//     Vector3 cur = ReadAddr<Vector3>(aimingInfo + GameOffsets::HitInfoRayDirection);
//     float cm = Length3(cur);
//     float preDeg = (cm > 1e-4f && g_silentFiring.load(std::memory_order_relaxed))
//                  ? AngleDeg(cur, dir) : 0.f;
//
//     // Miss budget: some bullets stay the game's own.
//     if (preDeg > kMissDeg) {
//         uint32_t r = (uint32_t)(arc4random() & 0xFFFF);
//         if (r < (uint32_t)(kMissRate * 65535.f)) {
//             g_missCount.fetch_add(1, std::memory_order_relaxed);
//             return false;
//         }
//     }
//
//     // Cone clamp — the written ray is never farther than kConeMaxDeg from
//     // the game's own sampled ray (rotation-consistency + replay plausibility).
//     Vector3 out = dir;
//     if (cm > 1e-4f && preDeg > kConeMaxDeg) out = ClampDirection(dir, cur, kConeMaxDeg);
//     else { float mm = Length3(out); out.x/=mm; out.y/=mm; out.z/=mm; }
//
//     // Jitter — no two identical rays.
//     if (kJitterDeg > 0.01f) {
//         float jy = ((float)(arc4random() & 0xFFFF) / 65535.f - 0.5f) * 2.f * kJitterDeg * 0.01745329f;
//         float jp = ((float)(arc4random() & 0xFFFF) / 65535.f - 0.5f) * 2.f * kJitterDeg * 0.01745329f;
//         // small rotations around world-Y and camera-right keep magnitude 1
//         float cy = cosf(jy), sy = sinf(jy);
//         Vector3 t = { out.x*cy + out.z*sy, out.y, -out.x*sy + out.z*cy };
//         float cp = cosf(jp), sp = sinf(jp);
//         Vector3 u = { t.x, t.y*cp - t.z*sp, t.y*sp + t.z*cp };
//         out = u;
//     }
//
//     // Rate limit — the game samples once per shot; faster is pure churn.
//     uint64_t now = NowMs();
//     if (now - g_lastFieldWriteMs.load(std::memory_order_relaxed) < kMinWriteIntervalMs)
//         return false;
//
//     // Snapshot once per fire burst for the end-of-fire restore.
//     if (g_silentFiring.load(std::memory_order_relaxed)) {
//         if (!g_restoreValid) {
//             g_restoreDir = cur;
//             g_restoreValid = cm > 1e-4f;
//         }
//         g_restoreArmed = true;
//     }
//
//     bool ok = WriteAddr<Vector3>(RemoteWriteDomain::Feature,
//                                  aimingInfo + GameOffsets::HitInfoRayDirection, out);
//     if (ok) {
//         g_lastFieldWriteMs.store(now, std::memory_order_relaxed);
//         g_lastShotMs.store(now, std::memory_order_relaxed);
//     }
//     return ok;

// --- restore call: invoke from SilentAimDonorRun when firingNow transitions
//     to false (once), and from SilentAimDonorReset ---
static void RestoreGameRay(uint64_t localPawn) {
    if (!g_restoreArmed) return;
    g_restoreArmed = false;
    if (!g_restoreValid) return;
    uint64_t info = ResolveAimInfo(localPawn);
    if (!validPtr(info)) return;
    // Only restore a fresh snapshot: an old ray may predate a mode switch.
    if (NowMs() - g_lastShotMs.load(std::memory_order_relaxed) > kRestoreMaxAgeMs)
        return;
    if (WriteAddr<Vector3>(RemoteWriteDomain::Feature,
                           info + GameOffsets::HitInfoRayDirection, g_restoreDir))
        g_restoreCount.fetch_add(1, std::memory_order_relaxed);
    g_restoreValid = false;
}
// In SilentAimDonorRun: keep a `static bool sWasFiring`; on firingNow==false &&
// sWasFiring==true -> RestoreGameRay(localPawn). In SilentAimDonorReset:
// g_restoreValid = g_restoreArmed = false.

// --- extend the 2s [SILENT] log with dev/pre/miss/rest counters ---
//     log_user("[SILENT] ... miss=%llu rest=%llu\n", ...,
//              g_missCount.load(...), g_restoreCount.load(...));
