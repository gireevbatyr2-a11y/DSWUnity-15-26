#include "SilentAimHook.h"

#include <string.h>
#include <stdio.h>
#include <mutex>
#include <atomic>

#include "MemoryUtils.h"
#include "PhantomMemory.h"
#include "LogTextView.h"

namespace {

// RVAs inside UnityFramework (dump branch dump/ob56-20261216).
constexpr uint64_t kCallSite = 0x698021C;   // bl Player.GetAimRotation
constexpr uint32_t kCallSiteOrig = 0x97C62600u;
constexpr uint64_t kCave = 0x3A4C8Cu;       // 52 zero bytes inside __text
constexpr uint64_t kCaveData = 0x3A4CA0u;   // 16-byte aligned, cave + 0x14
constexpr uint64_t kCaveSize = 52;

// adrp x8, #0 ; add x8, x8, #0xca0 ; ldr q0, [x8] ; ret
constexpr uint32_t kStub[4] = {0x90000008u, 0x91328108u, 0x3DC00100u, 0xD65F03C0u};

std::mutex g_lock;
std::atomic<bool> g_installed{false};
uint64_t g_unityBase = 0;
uint32_t g_savedCall = 0;
uint32_t g_savedCave[13] = {0};

inline uint32_t EncodeBL(uint64_t pc, uint64_t target) {
    int64_t delta = (int64_t)(target - pc) >> 2;
    return 0x94000000u | (uint32_t)(delta & 0x03FFFFFF);
}

bool ReadWord(uint64_t addr, uint32_t *out) {
    return phantom_read_bytes(addr, out, sizeof(uint32_t));
}

bool WriteBytes(uint64_t addr, const void *src, size_t len) {
    return phantom_write_bytes(addr, src, len);
}

void FlushCode(uint64_t addr, size_t len) {
    // Only meaningful for our own address space, but it costs nothing and the
    // game's page is the same physical page on iOS (no cross-process alias).
    extern void sys_icache_invalidate(void *, size_t);
    sys_icache_invalidate((void *)addr, len);
}

} // namespace

bool SilentAimHookInstall(uint64_t unityBase) {
    std::lock_guard<std::mutex> lk(g_lock);
    if (g_installed.load()) return true;
    if (unityBase == 0) return false;

    uint64_t callAddr = unityBase + kCallSite;
    uint64_t caveAddr = unityBase + kCave;
    uint64_t dataAddr = unityBase + kCaveData;

    uint32_t cur = 0;
    if (!ReadWord(callAddr, &cur)) {
        log_user("[SILENT-HOOK] cannot read call site 0x%llx\n",
                 (unsigned long long)callAddr);
        return false;
    }
    if (cur != kCallSiteOrig) {
        log_user("[SILENT-HOOK] call site mismatch: 0x%08x != 0x%08x "
                 "(build changed, hook not installed)\n", cur, kCallSiteOrig);
        return false;
    }

    uint8_t cave[kCaveSize] = {0};
    if (!phantom_read_bytes(caveAddr, cave, sizeof(cave))) {
        log_user("[SILENT-HOOK] cannot read cave 0x%llx\n",
                 (unsigned long long)caveAddr);
        return false;
    }
    for (size_t i = 0; i < sizeof(cave); i++) {
        if (cave[i] != 0) {
            log_user("[SILENT-HOOK] cave not empty at +0x%zu, aborting\n", i);
            return false;
        }
    }
    memcpy(g_savedCave, cave, sizeof(cave));

    // 1) stub + zeroed quaternion into the code page.
    if (!WriteBytes(caveAddr, kStub, sizeof(kStub))) {
        log_user("[SILENT-HOOK] stub write failed (code page not writable)\n");
        return false;
    }
    float zero[4] = {0, 0, 0, 1};
    WriteBytes(dataAddr, zero, sizeof(zero));

    // 2) redirect the per-shot call.
    uint32_t bl = EncodeBL(callAddr, caveAddr);
    if (!WriteBytes(callAddr, &bl, sizeof(bl))) {
        log_user("[SILENT-HOOK] call patch failed (code page not writable)\n");
        WriteBytes(caveAddr, g_savedCave, sizeof(g_savedCave));
        return false;
    }
    FlushCode(callAddr, 4);
    FlushCode(caveAddr, sizeof(kStub) + 16);

    // 3) read back: a COW shadow would leave the old call in place.
    uint32_t after = 0;
    uint32_t stub0 = 0;
    ReadWord(callAddr, &after);
    ReadWord(caveAddr, &stub0);
    if (after != bl || stub0 != kStub[0]) {
        log_user("[SILENT-HOOK] read-back mismatch call=0x%08x stub=0x%08x "
                 "(write landed in a COW shadow)\n", after, stub0);
        WriteBytes(callAddr, &kCallSiteOrig, sizeof(kCallSiteOrig));
        WriteBytes(caveAddr, g_savedCave, sizeof(g_savedCave));
        return false;
    }

    g_unityBase = unityBase;
    g_savedCall = cur;
    g_installed.store(true);
    log_user("[SILENT-HOOK] installed: shot path 0x%llx -> stub 0x%llx, "
             "camera untouched\n", (unsigned long long)callAddr,
             (unsigned long long)caveAddr);
    return true;
}

void SilentAimHookUninstall(void) {
    std::lock_guard<std::mutex> lk(g_lock);
    if (!g_installed.load() || g_unityBase == 0) return;
    uint64_t callAddr = g_unityBase + kCallSite;
    uint64_t caveAddr = g_unityBase + kCave;
    WriteBytes(callAddr, &g_savedCall, sizeof(g_savedCall));
    WriteBytes(caveAddr, g_savedCave, sizeof(g_savedCave));
    FlushCode(callAddr, 4);
    FlushCode(caveAddr, sizeof(g_savedCave));
    g_installed.store(false);
    log_user("[SILENT-HOOK] uninstalled, original call restored\n");
}

bool SilentAimHookEnsureInstalled(void) {
    if (g_installed.load()) return true;
    DarkSwordMemoryProvider *provider = phantom_memory_get_provider();
    if (!provider) return false;
    uint64_t base = [provider findUnityFrameworkBase];
    if (base == 0) return false;
    return SilentAimHookInstall(base);
}

bool SilentAimHookActive(void) { return g_installed.load(); }

bool SilentAimHookSetQuaternion(float x, float y, float z, float w) {
    if (!g_installed.load() || g_unityBase == 0) return false;
    float q[4] = {x, y, z, w};
    return WriteBytes(g_unityBase + kCaveData, q, sizeof(q));
}

bool SilentAimHookVerify(void) {
    if (!g_installed.load() || g_unityBase == 0) return false;
    uint32_t call = 0, stub0 = 0;
    ReadWord(g_unityBase + kCallSite, &call);
    ReadWord(g_unityBase + kCave, &stub0);
    return call == EncodeBL(g_unityBase + kCallSite, g_unityBase + kCave) &&
           stub0 == kStub[0];
}
