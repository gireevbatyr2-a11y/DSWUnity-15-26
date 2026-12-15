#import "BanBypass.h"
#import "MemoryUtils.h"
#import "CpuGuard.h"
#import "../LogTextView.h"

// krw.h pulls in offsets.h (off_proc_*). kutils.h cannot go inside extern "C"
// here: TaskRop/RemoteCall.h already declares disable_excguard_kill with C++
// linkage in this TU, and re-declaring it as C is a hard error. Only the three
// kutils symbols this file uses are declared instead.
extern "C" {
#import "../kexploit/krw.h"
uint64_t proc_self(void);
void kutils_set_proc_name(uint64_t proc, const char *name);
}

#include <sys/sysctl.h>
#include <sys/types.h>
#include <sys/time.h>
#include <unistd.h>
#include <ctime>

#include <cstdio>
#include <cstring>
#include <cstdlib>
#include <cstdint>
#include <string>
#include <vector>

// ---------------------------------------------------------------------------
// Layer 1 constants (bsd/sys/proc.h)
//
// P_PLATFORM_BINARY is set on platform-signed / sideloaded apps and is the flag
// that makes a process stand out in a kinfo_proc dump. P_TRACED is set when a
// debugger is attached. Neither belongs on a "normal" app the game should see.
// ---------------------------------------------------------------------------
static const uint32_t kPPlatformBinary = 0x04000000;
static const uint32_t kPTraced         = 0x00000800;

namespace {

// ---------------------------------------------------------------------------
// Preferences
// ---------------------------------------------------------------------------
struct BBPrefs {
    bool procMask = false;        // layer 1: rename p_comm + clear flags
    bool devSpoof = false;        // layer 2: rotate device_id
    bool devLogOnly = false;      // layer 2: find and log, never write
    bool scanLoop = true;         // layer 2: rescan after a full pass (keychain re-read)
    int  scanBudget = 1024;       // 4 KB pages per tick
    std::string comm = "com.apple.WebKit";
};

BBPrefs gPrefs;
uint32_t gSyncTick = 0;

// ---------------------------------------------------------------------------
// Layer 1 state
// ---------------------------------------------------------------------------
bool sMaskApplied = false;
std::string sCommOriginal;
uint32_t sFlagOriginal = 0;

// ---------------------------------------------------------------------------
// Layer 2 state
// ---------------------------------------------------------------------------
constexpr uint64_t kScanStart = 0x100000000ULL;
constexpr uint64_t kScanEnd   = 0x1600000000ULL;
constexpr uint64_t kWinSize   = 0x01000000ULL;   // 16 MB probe window
constexpr uint64_t kPageSize  = 0x1000ULL;

uint64_t sWin = kScanStart;
uint64_t sPage = 0;
bool sScanDone = false;
uint64_t sPagesRead = 0;
uint64_t sHits = 0;
uint64_t sRewrites = 0;
uint64_t sLastProgressMs = 0;

std::vector<uint64_t> sFoundAddrs;   // addresses of confirmed "uuid|Apple" strings
std::string sSpoofUUID;              // 36 chars, no NUL
char sSpoofUTF16[74];                // 72 bytes UUID + '|' + NUL, UTF-16LE
char sSpoofANSI[38];                 // 36 chars + '|' + NUL

uint64_t NowMs(void) {
    struct timespec ts;
    clock_gettime(CLOCK_MONOTONIC, &ts);
    return (uint64_t)ts.tv_sec * 1000ULL + (uint64_t)ts.tv_nsec / 1000000ULL;
}

// splitmix64 — deterministic so the spoofed UUID is stable across launches
// for a given seed. A device identity that changes every launch is itself an
// anomaly, so stability matters more than randomness.
uint64_t SplitMix64(uint64_t &x) {
    uint64_t z = (x += 0x9E3779B97F4A7C15ULL);
    z = (z ^ (z >> 30)) * 0xBF58476D1CE4E5B9ULL;
    z = (z ^ (z >> 27)) * 0x94D049BB133111EBULL;
    return z ^ (z >> 31);
}

void BuildSpoofUUID(uint64_t seed) {
    uint64_t s = seed;
    uint8_t b[16];
    for (int i = 0; i < 2; i++) {
        uint64_t v = SplitMix64(s);
        for (int j = 0; j < 8; j++) b[i * 8 + j] = (uint8_t)(v >> (j * 8));
    }
    b[6] = (uint8_t)((b[6] & 0x0F) | 0x40);   // version 4
    b[8] = (uint8_t)((b[8] & 0x3F) | 0x80);   // RFC 4122 variant

    char out[37];
    snprintf(out, sizeof(out),
             "%02x%02x%02x%02x-%02x%02x-%02x%02x-%02x%02x-%02x%02x%02x%02x%02x%02x",
             b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7],
             b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]);
    sSpoofUUID.assign(out, 36);

    memset(sSpoofUTF16, 0, sizeof(sSpoofUTF16));
    for (int i = 0; i < 36; i++) sSpoofUTF16[i * 2] = sSpoofUUID[i];
    sSpoofUTF16[72] = '|';

    memset(sSpoofANSI, 0, sizeof(sSpoofANSI));
    memcpy(sSpoofANSI, sSpoofUUID.data(), 36);
    sSpoofANSI[36] = '|';
}

bool LooksLikeUUID(const char *s) {
    static const int hyphen[4] = {8, 13, 18, 23};
    for (int i = 0; i < 36; i++) {
        bool isHyphenSlot = false;
        for (int h = 0; h < 4; h++) if (i == hyphen[h]) isHyphenSlot = true;
        char c = s[i];
        if (isHyphenSlot) {
            if (c != '-') return false;
        } else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
            return false;
        }
    }
    return true;
}

// ---------------------------------------------------------------------------
// Layer 1 — process identity mask
// ---------------------------------------------------------------------------
void ApplyProcMask(void) {
    uint64_t proc = proc_self();
    if (!is_kaddr_valid(proc)) {
        log_user("[BYPASS] proc mask: proc_self unavailable\n");
        return;
    }
    if (off_proc_p_name) {
        char cur[32] = {};
        kreadbuf(proc + off_proc_p_name, cur, sizeof(cur) - 1);
        if (sCommOriginal.empty()) sCommOriginal = cur;
    }
    if (off_proc_p_flag && sFlagOriginal == 0) {
        sFlagOriginal = kread32(proc + off_proc_p_flag);
    }

    kutils_set_proc_name(proc, gPrefs.comm.c_str());

    if (off_proc_p_flag) {
        uint32_t flags = kread32(proc + off_proc_p_flag);
        uint32_t masked = flags & ~kPPlatformBinary & ~kPTraced;
        if (masked != flags) {
            kwrite32(proc + off_proc_p_flag, masked);
        }
        log_user("[BYPASS] proc flags %#x -> %#x (platform_binary=%d traced=%d)\n",
                 flags, kread32(proc + off_proc_p_flag),
                 (kread32(proc + off_proc_p_flag) & kPPlatformBinary) ? 1 : 0,
                 (kread32(proc + off_proc_p_flag) & kPTraced) ? 1 : 0);
    }
    sMaskApplied = true;
}

void RestoreProcMask(void) {
    uint64_t proc = proc_self();
    if (!is_kaddr_valid(proc)) return;
    if (off_proc_p_name && !sCommOriginal.empty()) {
        kutils_set_proc_name(proc, sCommOriginal.c_str());
    }
    if (off_proc_p_flag && sFlagOriginal) {
        kwrite32(proc + off_proc_p_flag, sFlagOriginal);
    }
    sMaskApplied = false;
    log_user("[BYPASS] proc mask restored\n");
}

// Reads back exactly what any process calling sysctl(KERN_PROC_ALL) sees about
// us — the same call the game's anti-cheat makes. This is the ground truth for
// whether layer 1 worked; no assumption is made that the kernel write "should"
// be enough.
void LogSysctlSelf(void) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0) {
        log_user("[BYPASS] sysctl self-check unavailable\n");
        return;
    }
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(len);
    if (!procs) return;
    if (sysctl(mib, 4, procs, &len, NULL, 0) != 0) {
        free(procs);
        return;
    }
    pid_t me = getpid();
    int count = (int)(len / sizeof(struct kinfo_proc));
    for (int i = 0; i < count; i++) {
        if (procs[i].kp_proc.p_pid != me) continue;
        log_user("[BYPASS] game sees pid=%d comm=%s flag=%#x\n",
                 me, procs[i].kp_proc.p_comm, procs[i].kp_proc.p_flag);
        free(procs);
        return;
    }
    log_user("[BYPASS] game sees: pid %d NOT in kinfo list\n", me);
    free(procs);
}

// ---------------------------------------------------------------------------
// Layer 2 — device identity
//
// DeviceIdentifier.Read() on iOS builds "{uuid}|Apple":
//   uuid  = Keychain item com.garena.freefire / random_uuid (cached in
//           PlayerPrefs under IOS_DEV_ID_0)
//   "Apple" = the provider
// The server keeps that string as the device key, so an account/device that is
// already in the restricted pool carries it in every login. We rotate the
// in-process copy; the Keychain itself is not touched (writing another app's
// keychain item is not possible from an external app without its access group).
// ---------------------------------------------------------------------------
void RewriteAt(uint64_t uuidAddr, bool utf16) {
    if (!BanBypassWantsWrite()) return;
    size_t len = utf16 ? 72 : 36;
    const void *src = utf16 ? (const void *)sSpoofUTF16 : (const void *)sSpoofANSI;
    if (_write(RemoteWriteDomain::Feature, uuidAddr, src, (int)len)) {
        sRewrites++;
    }
}

// Re-checks every address we already found: the game may re-read the id from
// prefs and allocate a fresh string, in which case the new copy must be hit too.
void RefreshFound() {
    for (size_t i = 0; i < sFoundAddrs.size();) {
        uint64_t addr = sFoundAddrs[i];
        unsigned char buf[74];
        if (!_read(addr, buf, (int)sizeof(buf))) {
            sFoundAddrs.erase(sFoundAddrs.begin() + (long)i);
            continue;
        }
        bool utf16 = (buf[72] == '|' && buf[73] == 0);
        bool ansi = (buf[36] == '|');
        char uuid[37] = {};
        if (utf16) {
            for (int k = 0; k < 36; k++) uuid[k] = (char)buf[k * 2];
            if (sSpoofUUID.compare(0, 36, uuid, 36) != 0) RewriteAt(addr, true);
        } else if (ansi) {
            memcpy(uuid, buf, 36);
            if (sSpoofUUID.compare(0, 36, uuid, 36) != 0) RewriteAt(addr, false);
        } else {
            sFoundAddrs.erase(sFoundAddrs.begin() + (long)i);
            continue;
        }
        i++;
    }
}

void ScanPage(uint64_t addr, const unsigned char *buf, size_t n, bool utf16) {
    const char *needle = "Apple";
    size_t nl = 5;
    for (size_t i = 0; i + nl + 1 <= n; i++) {
        bool ok = true;
        for (size_t k = 0; k < nl && ok; k++) {
            unsigned char c = utf16 ? buf[i + k * 2] : buf[i + k];
            unsigned char z = utf16 ? buf[i + k * 2 + 1] : 0;
            if (c != (unsigned char)needle[k]) ok = false;
            if (utf16 && z != 0) ok = false;
        }
        if (!ok) continue;

        // Expect "uuid|Apple": '|' immediately before the provider, uuid before.
        size_t pipeOff = utf16 ? (i - 2) : (i - 1);
        if (utf16) {
            if (i < 2 || buf[pipeOff] != '|' || buf[pipeOff + 1] != 0) continue;
        } else {
            if (i < 1 || buf[pipeOff] != '|') continue;
        }
        size_t uuidStart = utf16 ? (pipeOff - 72) : (pipeOff - 36);
        if (pipeOff < (size_t)(utf16 ? 72 : 36)) continue;
        if (uuidStart + (utf16 ? 72 : 36) > n) continue;

        char uuid[37] = {};
        if (utf16) {
            for (int k = 0; k < 36; k++) uuid[k] = (char)buf[uuidStart + k * 2];
        } else {
            memcpy(uuid, buf + uuidStart, 36);
        }
        if (!LooksLikeUUID(uuid)) continue;

        uint64_t at = addr + uuidStart;
        bool known = false;
        for (uint64_t a : sFoundAddrs) if (a == at) known = true;
        if (known) continue;

        if (sFoundAddrs.size() < 24) sFoundAddrs.push_back(at);
        sHits++;
        log_user("[BYPASS] device_id found @%#llx (%s) = %.36s%s\n",
                 at, utf16 ? "utf16" : "ansi",
                 utf16 ? uuid : (char *)uuid, "");
        if (!gPrefs.devLogOnly) RewriteAt(at, utf16);
    }
}

void ScanTick(int budgetPages) {
    if (sScanDone) return;
    int used = 0;
    unsigned char *page = (unsigned char *)malloc((size_t)kPageSize);
    if (!page) return;

    while (used < budgetPages && !sScanDone) {
        if (sWin >= kScanEnd) {
            if (gPrefs.scanLoop) {
                // The game re-reads random_uuid from the Keychain on every login
                // and layout change, which allocates a fresh string somewhere
                // else. One pass is never enough, so start over — the already
                // known copies keep being refreshed by RefreshFound().
                sWin = kScanStart;
                sPage = 0;
                log_user("[BYPASS] device scan pass done (%llu pages), restarting\n",
                         (unsigned long long)sPagesRead);
            } else {
                sScanDone = true;
                log_user("[BYPASS] device scan complete: %llu pages, %llu hits, %llu rewrites\n",
                         (unsigned long long)sPagesRead,
                         (unsigned long long)sHits,
                         (unsigned long long)sRewrites);
            }
            break;
        }
        if (sPage == 0) {
            uint32_t probe = 0;
            if (!_read(sWin, &probe, 4)) {
                sWin += kWinSize;
                continue;
            }
        }
        uint64_t addr = sWin + sPage;
        if (_read(addr, page, (int)kPageSize)) {
            sPagesRead++;
            ScanPage(addr, page, kPageSize, true);
            ScanPage(addr, page, kPageSize, false);
        }
        sPage += kPageSize;
        used++;
        if (sPage >= kWinSize) {
            sPage = 0;
            sWin += kWinSize;
        }
    }
    free(page);
}

// ---------------------------------------------------------------------------
// Layer 3 — sentinel / status
// ---------------------------------------------------------------------------
void LogStatus(void) {
    uint64_t scanned = sWin - kScanStart + sPage;
    uint64_t total = kScanEnd - kScanStart;
    int pct = sScanDone ? 100 : (int)((scanned * 100ULL) / total);
    log_user("[BYPASS] mask=%d comm=%s devSpoof=%d logOnly=%d uuid=%s scan=%d%% pages=%llu found=%zu rew=%llu\n",
             sMaskApplied ? 1 : 0,
             gPrefs.comm.c_str(),
             gPrefs.devSpoof ? 1 : 0,
             gPrefs.devLogOnly ? 1 : 0,
             sSpoofUUID.empty() ? "-" : sSpoofUUID.c_str(),
             pct,
             (unsigned long long)sPagesRead,
             sFoundAddrs.size(),
             (unsigned long long)sRewrites);
}

} // namespace

// ---------------------------------------------------------------------------
// Public
// ---------------------------------------------------------------------------
bool BanBypassWantsWrite(void) {
    return gPrefs.devSpoof && !gPrefs.devLogOnly;
}

void BanBypassSyncPreferences(void) {
    if (++gSyncTick < 16) return;
    gSyncTick = 0;

    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];

    bool wantMask = [d boolForKey:@"renew.procMask"];
    bool wantSpoof = [d boolForKey:@"renew.devSpoof"];
    gPrefs.devLogOnly = [d boolForKey:@"renew.devLogOnly"];
    gPrefs.scanLoop  = [d boolForKey:@"renew.devScanLoop"];

    NSString *comm = [d stringForKey:@"renew.procComm"];
    if (comm.length > 0) gPrefs.comm = comm.UTF8String;

    float budget = [d floatForKey:@"renew.devScanBudget"];
    if (budget >= 64.0f && budget <= 16384.0f) gPrefs.scanBudget = (int)budget;

    if (wantMask != gPrefs.procMask) {
        gPrefs.procMask = wantMask;
        if (wantMask) ApplyProcMask();
        else RestoreProcMask();
        LogSysctlSelf();
    }

    if (wantSpoof && !gPrefs.devSpoof) {
        double seedD = [d doubleForKey:@"renew.devSeed"];
        uint64_t seed = (uint64_t)seedD;
        if (seed == 0) {
            seed = ((uint64_t)time(NULL) << 32) ^ (uint64_t)getpid();
            [d setDouble:(double)seed forKey:@"renew.devSeed"];
        }
        NSString *fixed = [d stringForKey:@"renew.devUUID"];
        if (fixed.length == 36) {
            sSpoofUUID = fixed.UTF8String;
            memset(sSpoofUTF16, 0, sizeof(sSpoofUTF16));
            for (int i = 0; i < 36; i++) sSpoofUTF16[i * 2] = sSpoofUUID[i];
            sSpoofUTF16[72] = '|';
            memset(sSpoofANSI, 0, sizeof(sSpoofANSI));
            memcpy(sSpoofANSI, sSpoofUUID.data(), 36);
            sSpoofANSI[36] = '|';
        } else {
            BuildSpoofUUID(seed);
        }
        log_user("[BYPASS] device spoof armed: %s (logOnly=%d)\n",
                 sSpoofUUID.c_str(), gPrefs.devLogOnly ? 1 : 0);
    }
    gPrefs.devSpoof = wantSpoof;

    // The Feature write domain is armed once, in FeatureController, from
    // AnyWriteFeatureEnabled() — BanBypassWantsWrite() is part of that check.
    // Arming it here too would let two callers toggle the same flag.
}

void BanBypassTick(void) {
    BanBypassSyncPreferences();

    if (gPrefs.devSpoof) {
        if (!sFoundAddrs.empty()) RefreshFound();
        // The scan is a page-by-page kernel read; under the cpu_resource
        // watchdog budget it would be the app that gets killed, not the game.
        if (!FeatureCpuThrottled()) ScanTick(gPrefs.scanBudget);
    }

    uint64_t now = NowMs();
    if (now - sLastProgressMs >= 5000) {
        sLastProgressMs = now;
        if (gPrefs.devSpoof || gPrefs.procMask) LogStatus();
    }
}

void BanBypassLogStatus(void) {
    LogStatus();
    LogSysctlSelf();
}

void BanBypassReset(void) {
    RestoreProcMask();
    gPrefs.procMask = false;
    gPrefs.devSpoof = false;
    sFoundAddrs.clear();
    sScanDone = false;
    sWin = kScanStart;
    sPage = 0;
}
