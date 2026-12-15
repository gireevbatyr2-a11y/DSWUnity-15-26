#import "BanBypass.h"
#import "MemoryUtils.h"
#import "CpuGuard.h"
#import "BanScanCore.hpp"
#import "../LogTextView.h"

// krw.h pulls in offsets.h (off_proc_*). kutils.h cannot go inside extern "C"
// here: TaskRop/RemoteCall.h already declares disable_excguard_kill with C++
// linkage in this TU, and re-declaring it as C is a hard error. Only the few
// kutils symbols this file uses are declared instead.
extern "C" {
#import "../kexploit/krw.h"
uint64_t proc_self(void);
uint64_t proc_task(uint64_t proc);
uint64_t proc_find_by_name(const char *name);
void kutils_set_proc_name(uint64_t proc, const char *name);
}

#include <sys/sysctl.h>
#include <sys/types.h>
#include <sys/time.h>
#include <unistd.h>
#include <ctime>

#include <algorithm>
#include <atomic>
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
//
// MAXCOMLEN is 16 on Darwin: p_comm is a 17-byte array (16 chars + NUL) and
// p_name is 33 bytes. kutils_set_proc_name() writes p_name, which is why the
// first device run logged "game sees comm=BlackSword" after a successful
// rename: sysctl(KERN_PROC_*) reports p_comm, not p_name.
// ---------------------------------------------------------------------------
static const uint32_t kPPlatformBinary = 0x04000000;
static const uint32_t kPTraced        = 0x00000800;
static const size_t   kCommLen        = 17;   // MAXCOMLEN + 1
static const size_t   kNameLen        = 33;   // 2 * MAXCOMLEN + 1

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
bool     sMaskApplied = false;
uint32_t sPCommOff = 0;            // resolved p_comm offset, 0 = unresolved
bool     sPCommVerified = false;   // offset proven with a sentinel write
uint32_t sPNameOff = 0;            // mirrored from off_proc_p_name on apply
char     sCommOriginal[kCommLen] = {0};
char     sNameOriginal[kNameLen] = {0};
bool     sHaveCommOriginal = false;
bool     sHaveNameOriginal = false;
uint32_t sFlagOriginal = 0;
bool     sHaveFlagOriginal = false;

// ---------------------------------------------------------------------------
// Layer 2 state
// ---------------------------------------------------------------------------
constexpr uint64_t kScanStart = 0x100000000ULL;
constexpr uint64_t kScanEnd   = 0x1600000000ULL;
constexpr uint64_t kWinSize   = 0x01000000ULL;   // 16 MB probe window (fallback path)
constexpr uint64_t kPageSize  = 0x1000ULL;
constexpr size_t   kChunkSize = 0x4000ULL;       // provider page = 16 KB
constexpr size_t   kOverlap   = 0x80ULL;         // keep a split "{uuid}|Apple" intact
constexpr size_t   kMaxRegions = 16384;  // 1024 cut the list at 268 MB; 4096 still stopped at 1161 MB
constexpr size_t   kMaxHits    = 32;

std::vector<bb::Region> sRegions;
size_t   sRegionIdx = 0;
uint64_t sRegionCur = 0;
uint64_t sBytesTotal = 0;
uint64_t sBytesScanned = 0;
bool     sRegionWalkDone = false;
bool     sRegionWalkVerified = false;
uint64_t sRegionsBuiltAt = 0;

uint64_t sWin = kScanStart;       // fallback linear scan
uint64_t sPage = 0;
bool     sScanDone = false;
uint64_t sPagesRead = 0;
uint64_t sHits = 0;
uint64_t sRewrites = 0;
uint64_t sLastProgressMs = 0;

std::vector<bb::DevIDHit> sFoundAddrs;   // confirmed device-id strings (addr + encoding)
std::string sSpoofUUID;              // 36 chars, no NUL
std::string sKnownUUID;              // live value read from the game's own prefs
uint64_t    sKnownUUIDTried = 0;
bool        sPrefsMissLogged = false;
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
    memcpy(sSpoofANSI, sSpoofUUID.data(), 36);
    sSpoofANSI[36] = '|';
    memset(sSpoofUTF16, 0, sizeof(sSpoofUTF16));
    for (int i = 0; i < 36; i++) sSpoofUTF16[i * 2] = sSpoofUUID[i];
    sSpoofUTF16[72] = '|';
}

void ApplySpoofUUID(const std::string &u) {
    if (u.size() != 36) return;
    sSpoofUUID = u;
    memcpy(sSpoofANSI, sSpoofUUID.data(), 36);
    sSpoofANSI[36] = '|';
    memset(sSpoofUTF16, 0, sizeof(sSpoofUTF16));
    for (int i = 0; i < 36; i++) sSpoofUTF16[i * 2] = sSpoofUUID[i];
    sSpoofUTF16[72] = '|';
}

// ---------------------------------------------------------------------------
// sysctl ground truth: what ANY process calling KERN_PROC_ALL sees about us.
// This is the same source the anti-cheat reads its process list from, so every
// claim about the mask is measured against it instead of assumed.
// ---------------------------------------------------------------------------
bool SysctlSelfProc(struct kinfo_proc *out) {
    int mib[4] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL, 0};
    size_t len = 0;
    if (sysctl(mib, 4, NULL, &len, NULL, 0) != 0 || len == 0) return false;
    struct kinfo_proc *procs = (struct kinfo_proc *)malloc(len);
    if (!procs) return false;
    bool found = false;
    if (sysctl(mib, 4, procs, &len, NULL, 0) == 0) {
        pid_t me = getpid();
        int count = (int)(len / sizeof(struct kinfo_proc));
        for (int i = 0; i < count; i++) {
            if (procs[i].kp_proc.p_pid != me) continue;
            if (out) *out = procs[i];
            found = true;
            break;
        }
    }
    free(procs);
    return found;
}

// ---------------------------------------------------------------------------
// Layer 1 — p_comm resolution and process identity mask
//
// p_comm has no fixed offset in offsets.m (only p_name does). Rather than
// hardcode a per-band guess, resolve it once against ground truth:
//   1. take our own comm exactly as sysctl reports it,
//   2. find every 8-aligned u64 slot inside our proc that holds that exact
//      NUL-terminated string,
//   3. write a sentinel into the candidate and re-read sysctl — only a real
//      p_comm makes the sysctl copy change; everything else is restored.
// The winning offset is therefore proven, not assumed, on any iOS band.
// ---------------------------------------------------------------------------
bool ProbePComm(uint64_t proc, uint32_t off, const char *seen) {
    char saved[kCommLen] = {0};
    kreadbuf(proc + off, saved, kCommLen);

    char sentinel[kCommLen] = {0};
    strncpy(sentinel, "bbsent", 7);

    kwritebuf(proc + off, sentinel, kCommLen);
    struct kinfo_proc probe;
    bool hit = SysctlSelfProc(&probe) &&
               strncmp(probe.kp_proc.p_comm, "bbsent", 6) == 0;
    kwritebuf(proc + off, saved, kCommLen);   // always restore

    if (hit) {
        sPCommVerified = true;
        log_user("[BYPASS] p_comm resolved off=0x%x sentinel=PASS comm=%s\n", off, seen);
    }
    return hit;
}

uint32_t DiscoverPCommOffset(uint64_t proc) {
    if (!is_kaddr_valid(proc)) return 0;

    char seen[32] = {0};
    struct kinfo_proc kp;
    if (SysctlSelfProc(&kp)) {
        strncpy(seen, kp.kp_proc.p_comm, 16);
    }
    if (!seen[0]) {
        const char *pn = [[[NSProcessInfo processInfo] processName] UTF8String];
        if (pn) strncpy(seen, pn, 16);
    }
    size_t slen = strlen(seen);
    if (slen < 3) {
        log_user("[BYPASS] p_comm resolve: our comm name unknown, mask disabled\n");
        return 0;
    }

    // struct proc declares `char p_comm[17]; char p_name[33];` back to back, so
    // p_comm is p_name - 17 unless the layout was rebuilt. Probe that one slot
    // first: a single write, and sysctl decides. No table lookup, no guess.
    if (off_proc_p_name >= kCommLen) {
        uint32_t structural = off_proc_p_name - (uint32_t)kCommLen;
        if (ProbePComm(proc, structural, seen)) return structural;
    }

    // Otherwise: every 8-aligned slot in the first 0x1400 bytes that holds our
    // exact NUL-terminated name, each one proven or restored.
    int cands = 0;
    for (uint32_t off = 0x40; off < 0x1400; off += 8) {
        char word[kCommLen] = {0};
        kreadbuf(proc + off, word, kCommLen);
        if (memcmp(word, seen, slen) != 0 || word[slen] != 0) continue;
        cands++;
        if (ProbePComm(proc, off, seen)) return off;
    }

    log_user("[BYPASS] p_comm resolve: %d candidate(s) for '%s', sentinel never matched "
             "(sysctl unusable?) — falling back to the struct layout\n", cands, seen);
    if (off_proc_p_name >= kCommLen) {
        uint32_t structural = off_proc_p_name - (uint32_t)kCommLen;
        log_user("[BYPASS] p_comm: unverified off=0x%x (p_name-0x11)\n", structural);
        return structural;
    }
    return 0;
}

void WriteProcField(uint64_t proc, uint32_t off, const char *name, size_t len) {
    char buf[64] = {0};
    if (len > sizeof(buf)) len = sizeof(buf);
    strncpy(buf, name, len - 1);
    kwritebuf(proc + off, buf, len);
}

void ApplyProcMask(void) {
    uint64_t proc = proc_self();
    if (!is_kaddr_valid(proc)) {
        log_user("[BYPASS] proc mask: proc_self unavailable\n");
        return;
    }

    if (!sPCommOff) sPCommOff = DiscoverPCommOffset(proc);

    // p_comm — the field the anti-cheat actually reads.
    if (sPCommOff) {
        char cur[kCommLen] = {0};
        kreadbuf(proc + sPCommOff, cur, kCommLen);
        if (!sHaveCommOriginal) {
            memcpy(sCommOriginal, cur, kCommLen);
            sHaveCommOriginal = true;
        }
        WriteProcField(proc, sPCommOff, gPrefs.comm.c_str(), kCommLen);
        char after[kCommLen] = {0};
        kreadbuf(proc + sPCommOff, after, kCommLen);
        log_user("[BYPASS] p_comm %s -> %s (off=0x%x verified=%d)\n",
                 cur, after, sPCommOff, sPCommVerified ? 1 : 0);
    } else {
        log_user("[BYPASS] p_comm: offset unresolved, mask skipped\n");
    }

    // p_name — what debug tools / ps -o comm show. Not what sysctl reports,
    // but keeping both consistent means no view of us leaks the brand.
    sPNameOff = off_proc_p_name;
    if (sPNameOff) {
        if (!sHaveNameOriginal) {
            kreadbuf(proc + sPNameOff, sNameOriginal, kNameLen);
            sHaveNameOriginal = true;
        }
        kutils_set_proc_name(proc, gPrefs.comm.c_str());
    }

    // p_flag — P_PLATFORM_BINARY / P_TRACED.
    if (off_proc_p_flag) {
        uint32_t flags = kread32(proc + off_proc_p_flag);
        if (!sHaveFlagOriginal) {
            sFlagOriginal = flags;
            sHaveFlagOriginal = true;
        }
        uint32_t masked = flags & ~kPPlatformBinary & ~kPTraced;
        if (masked != flags) kwrite32(proc + off_proc_p_flag, masked);
        log_user("[BYPASS] proc flags %#x -> %#x (platform_binary=%d traced=%d)\n",
                 flags, kread32(proc + off_proc_p_flag),
                 (kread32(proc + off_proc_p_flag) & kPPlatformBinary) ? 1 : 0,
                 (kread32(proc + off_proc_p_flag) & kPTraced) ? 1 : 0);
    }

    sMaskApplied = true;

    // Final measurement: what does the game see now?
    struct kinfo_proc kp;
    if (SysctlSelfProc(&kp)) {
        bool pass = (strncmp(kp.kp_proc.p_comm, gPrefs.comm.c_str(), 16) == 0);
        log_user("[BYPASS] game sees pid=%d comm=%s flag=%#x pcomm=%s\n",
                 (int)kp.kp_proc.p_pid, kp.kp_proc.p_comm, kp.kp_proc.p_flag,
                 pass ? "PASS" : "FAIL");
    }
}

void RestoreProcMask(void) {
    uint64_t proc = proc_self();
    if (!is_kaddr_valid(proc)) return;
    if (sPCommOff && sHaveCommOriginal) {
        kwritebuf(proc + sPCommOff, sCommOriginal, kCommLen);
        log_user("[stealth] p_comm restored to %s\n", sCommOriginal);
    }
    if (sPNameOff && sHaveNameOriginal) {
        kwritebuf(proc + sPNameOff, sNameOriginal, kNameLen);
    }
    if (off_proc_p_flag && sHaveFlagOriginal) {
        kwrite32(proc + off_proc_p_flag, sFlagOriginal);
    }
    sMaskApplied = false;
    log_user("[BYPASS] proc mask restored\n");
}

void LogSysctlSelf(void) {
    struct kinfo_proc kp;
    if (!SysctlSelfProc(&kp)) {
        log_user("[BYPASS] sysctl self-check unavailable\n");
        return;
    }
    log_user("[BYPASS] game sees pid=%d comm=%s flag=%#x\n",
             (int)kp.kp_proc.p_pid, kp.kp_proc.p_comm, kp.kp_proc.p_flag);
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
//
// Scan strategy (this is the fix for the 90 GB / 11 h problem): the game's
// vm_map is walked once, and only its mapped regions are read. If the walk
// fails the old linear sweep is still there as a fallback, but the log says so.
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
        bb::DevIDHit hit = sFoundAddrs[i];
        unsigned char buf[74] = {0};
        size_t len = hit.utf16 ? 72 : 36;
        if (!_read(hit.addr, buf, (int)len)) {
            sFoundAddrs.erase(sFoundAddrs.begin() + (long)i);
            continue;
        }
        char uuid[37] = {0};
        if (hit.utf16) {
            for (int k = 0; k < 36; k++) uuid[k] = (char)buf[k * 2];
        } else {
            memcpy(uuid, buf, 36);
        }
        if (sSpoofUUID.compare(0, 36, uuid, 36) != 0) RewriteAt(hit.addr, hit.utf16);
        i++;
    }
}

void OnHits(const bb::DevIDHit *hits, size_t n, const uint8_t *buf, uint64_t base) {
    for (size_t i = 0; i < n; i++) {
        bb::DevIDHit hit = hits[i];
        bool known = false;
        for (const bb::DevIDHit &k : sFoundAddrs)
            if (k.addr == hit.addr && k.utf16 == hit.utf16) { known = true; break; }
        if (known) continue;
        if (sFoundAddrs.size() < kMaxHits) sFoundAddrs.push_back(hit);
        sHits++;

        char uuid[37] = {0};
        size_t rel = (size_t)(hit.addr - base);
        if (hit.utf16) {
            for (int k = 0; k < 36; k++) uuid[k] = (char)buf[rel + k * 2];
        } else {
            memcpy(uuid, buf + rel, 36);
        }
        log_user("[BYPASS] device_id found @%#llx (%s%s) = %.36s\n",
                 hit.addr, hit.utf16 ? "utf16" : "ansi", hit.pipe ? "|Apple" : "",
                 uuid);
        if (!gPrefs.devLogOnly) RewriteAt(hit.addr, hit.utf16);
    }
}

// The game caches the live identity in its own PlayerPrefs plist. Reading it
// gives us the exact 36-char needle, which makes the memory scan both far more
// selective and self-verifying: we search for the value the game is using right
// now, not for any UUID-shaped string.
std::string ExtractUUID(id value) {
    // PlayerPrefs values are not typed: a non-string here would throw on
    // -length and take the app down.
    if (![value isKindOfClass:[NSString class]]) return std::string();
    NSString *v = (NSString *)value;
    if (v.length < 36) return std::string();
    const char *s = v.UTF8String;
    size_t n = strlen(s);
    for (size_t i = 0; i + 36 <= n; i++) {
        if (bb::LooksLikeUUID(s + i)) return std::string(s + i, 36);
    }
    return std::string();
}

std::string ReadDeviceIDFromPrefsDir(NSString *dir) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSArray<NSString *> *files = [fm contentsOfDirectoryAtPath:dir error:nil];
    if (!files) return std::string();
    int seen = 0;
    for (NSString *f in files) {
        if (![f.pathExtension isEqualToString:@"plist"]) continue;
        if (++seen > 300) break;
        NSString *path = [dir stringByAppendingPathComponent:f];
        NSDictionary *d = [NSDictionary dictionaryWithContentsOfFile:path];
        if (![d isKindOfClass:[NSDictionary class]]) continue;
        std::string u = ExtractUUID(d[@"IOS_DEV_ID_0"]);
        if (u.size() == 36) {
            log_user("[BYPASS] prefs: IOS_DEV_ID_0 read from %s\n", path.UTF8String);
            return u;
        }
    }
    return std::string();
}

// The bundle id is not guessed: the container metadata names it. Free Fire ships
// as com.dts.freefireth (MAX: com.dts.freefiremax), and older Garena builds use
// com.garena.*, so both spellings are matched. If the metadata is unreadable the
// search falls back to every container, then to the shared app groups.
std::string LoadPrefsDeviceID(void) {
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *root = @"/var/mobile/Containers/Data/Application";
    NSArray<NSString *> *apps = [fm contentsOfDirectoryAtPath:root error:nil];
    if (!apps) {
        log_user("[BYPASS] prefs: cannot list %s\n", root.UTF8String);
        return std::string();
    }

    for (NSString *a in apps) {
        NSString *meta = [NSString stringWithFormat:
            @"%@/%@/.com.apple.mobile_container_manager.metadata.plist", root, a];
        NSDictionary *m = [NSDictionary dictionaryWithContentsOfFile:meta];
        id ident = m[@"MCMMetadataIdentifier"];
        if (![ident isKindOfClass:[NSString class]]) continue;
        NSString *name = (NSString *)ident;
        if ([name rangeOfString:@"freefire" options:NSCaseInsensitiveSearch].location == NSNotFound &&
            [name rangeOfString:@"garena" options:NSCaseInsensitiveSearch].location == NSNotFound) {
            continue;
        }
        std::string u = ReadDeviceIDFromPrefsDir(
            [NSString stringWithFormat:@"%@/%@/Library/Preferences", root, a]);
        if (u.size() == 36) return u;
    }

    int tried = 0;
    for (NSString *a in apps) {
        if (++tried > 300) break;
        std::string u = ReadDeviceIDFromPrefsDir(
            [NSString stringWithFormat:@"%@/%@/Library/Preferences", root, a]);
        if (u.size() == 36) return u;
    }

    NSString *groups = @"/var/mobile/Containers/Shared/AppGroup";
    for (NSString *g in [fm contentsOfDirectoryAtPath:groups error:nil]) {
        std::string u = ReadDeviceIDFromPrefsDir(
            [NSString stringWithFormat:@"%@/%@/Library/Preferences", groups, g]);
        if (u.size() == 36) return u;
    }
    return std::string();
}

void MaybeLoadKnownUUID(void) {
    uint64_t now = NowMs();
    if (!sKnownUUID.empty()) return;
    if (sKnownUUIDTried && now - sKnownUUIDTried < 30000) return;
    sKnownUUIDTried = now;

    std::string u = LoadPrefsDeviceID();
    if (u.size() == 36) {
        sKnownUUID = u;
        log_user("[BYPASS] prefs device_id = %s (needle locked)\n", u.c_str());
    } else if (!sPrefsMissLogged) {
        sPrefsMissLogged = true;
        log_user("[BYPASS] prefs device_id not readable yet, scanning by '|Apple'\n");
    }
}

// ---- kernel callbacks for the region walker -------------------------------
uint64_t KCtxReadPtr(void *ctx, uint64_t addr) { (void)ctx; return kread_ptr(addr); }
uint32_t KCtxRead32(void *ctx, uint64_t addr) { (void)ctx; return kread32(addr); }
// kread_ptr/kread32 do not validate: a garbage pointer is a kernel panic, not a
// failed read. The walker asks this before every hop.
bool KCtxValid(void *ctx, uint64_t addr) { (void)ctx; return is_kaddr_valid(addr); }

static bb::Region sRawRegions[kMaxRegions];
static int sRegionGamePid = 0;
static uint64_t sLastWalkAttempt = 0;

void BuildRegionMap(void) {
    sRegions.clear();
    sRegionIdx = 0;
    sRegionCur = 0;
    sBytesTotal = 0;
    sBytesScanned = 0;
    sRegionWalkDone = true;
    sRegionWalkVerified = false;
    sRegionsBuiltAt = NowMs();

    if (!off_task_map || !off_vm_map_hdr || !off_vm_map_header_links_next) {
        log_user("[BYPASS] vm_map: offsets missing for this band, using linear fallback\n");
        return;
    }

    uint64_t gproc = proc_find_by_name("FreeFire");
    if (!is_kaddr_valid(gproc)) {
        log_user("[BYPASS] vm_map: game proc not found (not running yet)\n");
        sRegionWalkDone = false;   // retry on the next tick
        return;
    }
    sRegionGamePid = (int)kread32(gproc + (off_proc_p_pid ? off_proc_p_pid : 0x60));
    uint64_t gtask = proc_task(gproc);
    if (!is_kaddr_valid(gtask)) {
        log_user("[BYPASS] vm_map: game task unavailable\n");
        return;
    }
    uint64_t map = kread_ptr(gtask + off_task_map);
    if (!is_kaddr_valid(map)) {
        log_user("[BYPASS] vm_map: task->map invalid (%#llx)\n", map);
        return;
    }

    bb::KernelOps ops;
    ops.ctx = nullptr;
    ops.read_ptr = &KCtxReadPtr;
    ops.read32 = &KCtxRead32;
    ops.valid = &KCtxValid;

    bb::WalkConfig cfg;
    cfg.map_hdr_off = off_vm_map_hdr;
    cfg.header_links_next = off_vm_map_header_links_next;
    cfg.header_nentries = off_vm_map_header_nentries;
    cfg.entry_links_next = off_vm_map_entry_links_next;
    cfg.user_lo = kScanStart;
    cfg.user_hi = kScanEnd;
    cfg.max_entries = 16384;

    const char *layout = "none";
    size_t entries = 0;
    size_t n = bb::WalkVMRegions(ops, map, cfg, sRawRegions, kMaxRegions,
                                 &layout, &sRegionWalkVerified, &entries);
    if (n == 0) {
        log_user("[BYPASS] vm_map: walk produced no regions (map=%#llx layout=%s)\n",
                 map, layout);
        return;
    }

    uint64_t span = 0;
    for (size_t i = 0; i < n; i++) {
        uint64_t len = sRawRegions[i].end - sRawRegions[i].start;
        if (len < kPageSize) continue;
        sRegions.push_back(sRawRegions[i]);
        span += len;
    }
    // Biggest regions first: the IL2CPP heap and the managed string pool sit in
    // the large anonymous mappings, so hits show up in the first minute instead
    // of after the code pages.
    std::sort(sRegions.begin(), sRegions.end(),
              [](const bb::Region &a, const bb::Region &b) {
                  return (a.end - a.start) > (b.end - b.start);
              });
    sBytesTotal = span;

    log_user("[BYPASS] vm_map walk: pid=%d map=%#llx entries=%zu stored=%zu span=%lluMB "
             "layout=%s verified=%d truncated=%d\n",
             sRegionGamePid, map, entries, sRegions.size(),
             (unsigned long long)(span >> 20), layout, sRegionWalkVerified ? 1 : 0,
             (entries >= cfg.max_entries || entries > n) ? 1 : 0);
}

void ScanBuffer(uint64_t base, const uint8_t *buf, size_t n) {
    bb::DevIDHit hits[16];
    size_t got = bb::FindDeviceIDs(buf, n, base,
                                   sKnownUUID.size() == 36 ? sKnownUUID.c_str() : nullptr,
                                   hits, 16);
    if (got) OnHits(hits, got, buf, base);
}

void LegacyScanTick(int budgetPages) {
    int used = 0;
    static std::vector<uint8_t> page(kPageSize);
    while (used < budgetPages && !sScanDone) {
        if (sWin >= kScanEnd) {
            if (gPrefs.scanLoop) {
                sWin = kScanStart;
                sPage = 0;
                log_user("[BYPASS] linear scan pass done (%llu pages), restarting\n",
                         (unsigned long long)sPagesRead);
            } else {
                sScanDone = true;
                log_user("[BYPASS] linear scan complete: %llu pages, %llu hits\n",
                         (unsigned long long)sPagesRead, (unsigned long long)sHits);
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
        if (_read(addr, page.data(), (int)kPageSize)) {
            sPagesRead++;
            ScanBuffer(addr, page.data(), kPageSize);
        }
        sPage += kPageSize;
        used++;
        if (sPage >= kWinSize) {
            sPage = 0;
            sWin += kWinSize;
        }
    }
}

// The game can be jetsam-killed or restarted between passes. A cached region
// list then describes a freed address space: vm_get_object returns a garbage
// object and the read primitive dies on it (device run 19:10:12). One pid
// compare every two seconds keeps the scanner honest.
bool GameStillCurrent(void) {
    if (!sRegionGamePid) return true;
    uint64_t g = proc_find_by_name("FreeFire");
    int pid = 0;
    if (is_kaddr_valid(g)) {
        pid = (int)kread32(g + (off_proc_p_pid ? off_proc_p_pid : 0x60));
    }
    if (pid == sRegionGamePid) return true;

    log_user("[BYPASS] game pid %d -> %d, dropping cached regions\n",
             sRegionGamePid, pid);
    sRegions.clear();
    sRegionIdx = 0;
    sRegionCur = 0;
    sBytesTotal = 0;
    sBytesScanned = 0;
    sRegionWalkDone = false;
    sRegionGamePid = 0;
    return false;
}

void RegionScanTick(int budgetPages) {
    uint64_t now = NowMs();
    static uint64_t sLastAliveCheck = 0;
    if (now - sLastAliveCheck >= 2000) {
        sLastAliveCheck = now;
        if (!GameStillCurrent()) return;
    }
    if (!sRegionWalkDone || sRegions.empty()) {
        // No vm_map offsets on this band at all -> the old linear sweep is the
        // only option. Otherwise a failed walk is retried, never replaced by an
        // 11-hour sweep of the whole user space (that is what the first device
        // run proved useless: 89k pages of 22M, found=0).
        if (!off_vm_map_hdr || !off_task_map) {
            LegacyScanTick(budgetPages);
            return;
        }
        if (now - sLastWalkAttempt >= 10000) {
            sLastWalkAttempt = now;
            BuildRegionMap();
        }
        if (sRegions.empty()) return;
    }

    int chunks = budgetPages / 4;
    if (chunks < 1) chunks = 1;

    static std::vector<uint8_t> buf(kChunkSize + kOverlap);
    while (chunks-- > 0 && !sScanDone) {
        if (sRegionIdx >= sRegions.size()) {
            if (gPrefs.scanLoop) {
                sRegionIdx = 0;
                sRegionCur = 0;
                sBytesScanned = 0;
                log_user("[BYPASS] region pass done (%zu regions, %llu hits, %llu rew), restarting\n",
                         sRegions.size(), (unsigned long long)sHits,
                         (unsigned long long)sRewrites);
                // A needle that finds nothing all pass is stale (the game
                // re-registered its device id, or the plist value is old):
                // drop it and rescan by shape on the next pass.
                if (sHits == 0 && !sKnownUUID.empty()) {
                    log_user("[BYPASS] prefs needle hit nothing — rescanning by shape\n");
                    sKnownUUID.clear();
                    sKnownUUIDTried = NowMs();
                }
                // The game may have grown its heap since the walk.
                if (NowMs() - sRegionsBuiltAt > 60000) BuildRegionMap();
                if (sRegions.empty()) return;
            } else {
                sScanDone = true;
                log_user("[BYPASS] region scan complete: %zu regions, %llu MB read, %llu hits\n",
                         sRegions.size(), (unsigned long long)(sBytesScanned >> 20),
                         (unsigned long long)sHits);
            }
            break;
        }

        const bb::Region &r = sRegions[sRegionIdx];
        if (sRegionCur < r.start) sRegionCur = r.start;
        if (sRegionCur >= r.end) {
            sRegionIdx++;
            sRegionCur = 0;
            continue;
        }

        uint64_t left = r.end - sRegionCur;
        size_t want = (left < kChunkSize) ? (size_t)left : kChunkSize;
        size_t readLen = want + kOverlap;
        if (sRegionCur + readLen > r.end) readLen = (size_t)(r.end - sRegionCur);

        if (_read(sRegionCur, buf.data(), (int)readLen)) {
            sPagesRead += readLen / kPageSize;
            ScanBuffer(sRegionCur, buf.data(), readLen);
        }
        sRegionCur += want;
        sBytesScanned += want;
    }
}

void ScanTick(int budgetPages) {
    if (budgetPages <= 0) return;
    RegionScanTick(budgetPages);
}

// ---------------------------------------------------------------------------
// Layer 3 — sentinel / status
// ---------------------------------------------------------------------------
void LogStatus(void) {
    int pct = 0;
    if (sBytesTotal) {
        pct = (int)((sBytesScanned * 100ULL) / sBytesTotal);
        if (pct > 100) pct = 100;
    } else if (sRegionWalkDone) {
        pct = sScanDone ? 100 : 0;
    }
    log_user("[BYPASS] mask=%d comm=%s devSpoof=%d logOnly=%d uuid=%s scan=%d%% "
             "regions=%zu span=%lluMB pages=%llu found=%zu rew=%llu\n",
             sMaskApplied ? 1 : 0,
             gPrefs.comm.c_str(),
             gPrefs.devSpoof ? 1 : 0,
             gPrefs.devLogOnly ? 1 : 0,
             sSpoofUUID.empty() ? "-" : sSpoofUUID.c_str(),
             pct,
             sRegions.size(),
             (unsigned long long)(sBytesTotal >> 20),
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

void BanBypassRebuildRegions(void) {
    sRegionWalkDone = false;
    sRegionIdx = 0;
    sRegionCur = 0;
    sBytesTotal = 0;
    sBytesScanned = 0;
    sRegions.clear();
    BuildRegionMap();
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
        if (fixed.length == 36) ApplySpoofUUID(std::string(fixed.UTF8String));
        else BuildSpoofUUID(seed);

        log_user("[BYPASS] device spoof armed: %s (logOnly=%d)\n",
                 sSpoofUUID.c_str(), gPrefs.devLogOnly ? 1 : 0);
        BanBypassRebuildRegions();
    }
    gPrefs.devSpoof = wantSpoof;

    // The Feature write domain is armed once, in FeatureController, from
    // AnyWriteFeatureEnabled() — BanBypassWantsWrite() is part of that check.
    // Arming it here too would let two callers toggle the same flag.
}

// The scan is a page-by-page kernel read: a few MB per tick. Running it on the
// caller's thread put it inside the ESP frame builder (buildDrawPacket ->
// FeatureTick -> BanBypassTick), which is exactly where the "ESP stutters"
// reports come from — and a crash there also took the overlay down with it.
// FeatureTick now only schedules: prefs sync inline, the rest on its own serial
// queue, at most once every 200 ms, never two runs at once.
static std::atomic<bool> sBypassBusy{false};
static uint64_t sBypassLastMs = 0;
static dispatch_queue_t sBypassQueue = nullptr;

void BanBypassTick(void) {
    BanBypassSyncPreferences();

    if (!gPrefs.devSpoof && !gPrefs.procMask) return;

    uint64_t now = NowMs();
    if (now - sBypassLastMs < 200) return;
    sBypassLastMs = now;

    if (sBypassBusy.exchange(true)) return;
    if (!sBypassQueue) {
        sBypassQueue = dispatch_queue_create("com.blacksword.bypass",
                                             DISPATCH_QUEUE_SERIAL);
    }
    dispatch_async(sBypassQueue, ^{
        @autoreleasepool {
            if (gPrefs.devSpoof) {
                MaybeLoadKnownUUID();
                if (!sFoundAddrs.empty()) RefreshFound();
                // Under the cpu_resource watchdog the app would be the one
                // killed, not the game, so honour the throttle.
                if (!FeatureCpuThrottled()) ScanTick(gPrefs.scanBudget);
            }
            uint64_t t = NowMs();
            if (t - sLastProgressMs >= 5000) {
                sLastProgressMs = t;
                if (gPrefs.devSpoof || gPrefs.procMask) LogStatus();
            }
            sBypassBusy.store(false);
        }
    });
}

void BanBypassLogStatus(void) {
    LogStatus();
    LogSysctlSelf();
    if (sPCommOff) {
        log_user("[BYPASS] p_comm off=0x%x verified=%d\n", sPCommOff, sPCommVerified ? 1 : 0);
    }
}

void BanBypassReset(void) {
    RestoreProcMask();
    gPrefs.procMask = false;
    gPrefs.devSpoof = false;
    sFoundAddrs.clear();
    sScanDone = false;
    sWin = kScanStart;
    sPage = 0;
    sRegions.clear();
    sRegionWalkDone = false;
    sRegionIdx = 0;
    sRegionCur = 0;
    sBytesTotal = 0;
    sBytesScanned = 0;
}
