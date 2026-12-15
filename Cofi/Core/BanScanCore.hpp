// BanScanCore.hpp — pure C++ core of the anti-ban scanner (no Foundation,
// no kernel deps). Kept header-only so the exact same code runs in the app
// (BanBypass.mm) and in tools/banselftest on a host compiler.
//
// Two jobs:
//   1. Walk a task's vm_map and return its mapped regions, so the device_id
//      scan never touches unmapped or kernel address space again. The chain
//      layout is *detected and verified*, not assumed: two known layouts are
//      tried and the one whose entry count matches vm_map_header.nentries and
//      whose ranges are monotonic wins.
//   2. Find "{uuid}|Apple" device identifiers inside a byte window, in both
//      encodings the game keeps (UTF-16 for C# strings, ANSI for native).

#ifndef BanScanCore_hpp
#define BanScanCore_hpp

#include <stdint.h>
#include <stddef.h>
#include <string.h>

namespace bb {

struct Region {
    uint64_t start;
    uint64_t end;
};

struct KernelOps {
    void *ctx;
    uint64_t (*read_ptr)(void *ctx, uint64_t addr);
    uint32_t (*read32)(void *ctx, uint64_t addr);
    // Every address handed to read_ptr/read32 must pass this first. A raw
    // kernel read of a garbage pointer is a panic, not a failed read.
    bool (*valid)(void *ctx, uint64_t addr);
};

struct WalkConfig {
    uint32_t map_hdr_off;         // offsetof(vm_map, hdr)
    uint32_t header_links_next;   // offsetof(vm_map_header, links.next) -> first entry
    uint32_t header_nentries;     // offsetof(vm_map_header, nentries)
    uint32_t entry_links_next;    // offsetof(vm_map_entry, links.next)
    uint64_t user_lo;             // lowest plausible userspace address
    uint64_t user_hi;             // highest plausible userspace address
    uint32_t max_entries;
};

// Entry layouts differ across XNU eras. Both are described in absolute
// offsets from the start of a vm_map_entry:
//   A: prev@0, next@cfg.entry_links_next (0x8 on 15.x-26.x), start@+0x10, end@+0x18
//   B: the pre-2018 shape: next@0, start@+0x8, end@+0x10
// The walker tries A first (what every band in offsets.m describes), then B.
struct EntryLayout {
    uint32_t next_off;
    uint32_t start_off;
    uint32_t end_off;
    const char *name;
};

// Walks one candidate layout. Returns the number of usable regions written.
// ok is false when the layout is contradicted by the data (broken chain,
// non-monotonic ranges, or a count that disagrees with nentries).
inline size_t WalkOneLayout(const KernelOps &ops, uint64_t first, uint32_t nentries,
                            const WalkConfig &cfg, const EntryLayout &lay,
                            Region *out, size_t cap, bool *ok) {
    (void)cfg;
    *ok = false;
    if (!first || !out || cap == 0) return 0;

    uint64_t entry = first;
    uint64_t prevEnd = 0;
    size_t n = 0;
    bool monotonic = true;
    uint32_t steps = 0;

    while (entry && n < cap && steps < cfg.max_entries) {
        steps++;
        if (!ops.valid(ops.ctx, entry)) break;   // garbage link: stop, never read it
        uint64_t next = ops.read_ptr(ops.ctx, entry + lay.next_off);
        uint64_t start = ops.read_ptr(ops.ctx, entry + lay.start_off);
        uint64_t end   = ops.read_ptr(ops.ctx, entry + lay.end_off);

        if (!start || !end || start >= end) break;          // chain is broken here
        if (start < cfg.user_lo || end > cfg.user_hi) {     // not a userspace range -> wrong layout
            entry = next;
            if (entry == first) break;
            continue;
        }
        if (prevEnd && start < prevEnd) monotonic = false;
        prevEnd = end;
        out[n].start = start;
        out[n].end = end;
        n++;
        if (next == entry) break;                          // self-referencing guard
        entry = next;
    }

    // A wrong layout almost always produces a handful of accidental ranges or
    // a wildly different entry count; require both signals to agree.
    bool countAgrees = (nentries == 0) || (n + 2 >= nentries && n <= nentries + 2);
    *ok = (n >= 3 && monotonic && countAgrees);
    return n;
}

// Enumerates the regions of a task's vm_map. Returns the region count written
// to out; `layout_used` names the layout that won ("none" on failure).
inline size_t WalkVMRegions(const KernelOps &ops, uint64_t vm_map, const WalkConfig &cfg,
                            Region *out, size_t cap, const char **layout_used, bool *verified) {
    if (layout_used) *layout_used = "none";
    if (verified) *verified = false;
    if (!vm_map || !out || cap == 0) return 0;

    if (!ops.valid(ops.ctx, vm_map)) return 0;
    uint64_t hdr = vm_map + cfg.map_hdr_off;
    if (!ops.valid(ops.ctx, hdr)) return 0;
    uint64_t first = ops.read_ptr(ops.ctx, hdr + cfg.header_links_next);
    uint32_t nentries = cfg.header_nentries ? ops.read32(ops.ctx, hdr + cfg.header_nentries) : 0;
    if (!first || !ops.valid(ops.ctx, first)) return 0;
    if (nentries > cfg.max_entries) nentries = 0;   // counter is not trustworthy

    size_t best = 0;
    int bestLayout = -1;
    bool bestOk = false;

    EntryLayout layouts[2] = {
        { cfg.entry_links_next, cfg.entry_links_next + 8u, cfg.entry_links_next + 16u,
          "prev/next/start/end" },
        { 0u, 8u, 16u, "next/start/end" },
    };

    for (int i = 0; i < 2; i++) {
        bool ok = false;
        size_t n = WalkOneLayout(ops, first, nentries, cfg, layouts[i], out, cap, &ok);
        if (ok) {
            if (layout_used) *layout_used = layouts[i].name;
            if (verified) *verified = true;
            return n;
        }
        if (n > best) { best = n; bestLayout = i; bestOk = ok; }
    }

    if (bestLayout >= 0) {
        bool ok = false;
        // Re-walk so `out` holds the best partial result.
        WalkOneLayout(ops, first, nentries, cfg, layouts[bestLayout], out, cap, &ok);
        if (layout_used) *layout_used = layouts[bestLayout].name;
        if (verified) *verified = bestOk;
    }
    return best;
}

// ---------------------------------------------------------------------------
// device_id matching
// ---------------------------------------------------------------------------
struct DevIDHit {
    uint64_t addr;    // address of the first uuid character
    bool utf16;
};

inline bool LooksLikeUUID(const char *s) {
    static const int hyph[4] = { 8, 13, 18, 23 };
    for (int i = 0; i < 36; i++) {
        bool slot = false;
        for (int h = 0; h < 4; h++) if (i == hyph[h]) slot = true;
        char c = s[i];
        if (slot) {
            if (c != '-') return false;
        } else if (!((c >= '0' && c <= '9') || (c >= 'a' && c <= 'f') || (c >= 'A' && c <= 'F'))) {
            return false;
        }
    }
    return true;
}

inline bool HitAlready(const DevIDHit *out, size_t n, uint64_t addr, bool utf16) {
    for (size_t i = 0; i < n; i++)
        if (out[i].addr == addr && out[i].utf16 == utf16) return true;
    return false;
}

// Scans one window for "<uuid>|Apple". When `uuid` is non-null (36 chars) only
// that identity is matched — the live value read from the game's own prefs —
// otherwise any well-formed UUID is accepted.
inline size_t FindDeviceIDs(const uint8_t *buf, size_t n, uint64_t base,
                            const char *uuid, DevIDHit *out, size_t cap) {
    if (!buf || !out || cap == 0 || n < 8) return 0;
    size_t found = 0;
    const uint8_t *p = buf;
    const uint8_t *end = buf + n;
    const size_t uuidLen = 36;

    // ---- ANSI: <36 chars> '|' 'A' 'p' 'p' 'l' 'e'
    while (found < cap && (p = (const uint8_t *)memchr(p, '|', (size_t)(end - p))) != NULL) {
        if ((size_t)(end - p) > 5 && memcmp(p + 1, "Apple", 5) == 0) {
            if ((size_t)(p - buf) >= uuidLen) {
                const uint8_t *u = p - uuidLen;
                bool ok = uuid ? (memcmp(u, uuid, uuidLen) == 0) : LooksLikeUUID((const char *)u);
                if (ok) {
                    uint64_t addr = base + (uint64_t)(u - buf);
                    if (!HitAlready(out, found, addr, false)) {
                        out[found].addr = addr;
                        out[found].utf16 = false;
                        found++;
                    }
                }
            }
        }
        p++;
    }

    // ---- UTF-16LE: <36 wchars> '|' 0 'A' 0 'p' 0 'p' 0 'l' 0 'e' 0
    for (size_t i = 0; i + 2 < n && found < cap; i++) {
        if (buf[i] != '|' || buf[i + 1] != 0) continue;
        if (i + 12 > n) break;
        bool apple = true;
        static const char *lit = "Apple";
        for (int k = 0; k < 5 && apple; k++) {
            if (buf[i + 2 + k * 2] != (uint8_t)lit[k] || buf[i + 3 + k * 2] != 0) apple = false;
        }
        if (!apple) continue;
        if (i < uuidLen * 2) continue;
        const uint8_t *u = buf + i - uuidLen * 2;
        char tmp[36];
        for (int k = 0; k < 36; k++) tmp[k] = (char)u[k * 2];
        bool ok = uuid ? (memcmp(tmp, uuid, uuidLen) == 0) : LooksLikeUUID(tmp);
        if (!ok) continue;
        uint64_t addr = base + (uint64_t)(u - buf);
        if (!HitAlready(out, found, addr, true)) {
            out[found].addr = addr;
            out[found].utf16 = true;
            found++;
        }
    }

    return found;
}

} // namespace bb

#endif /* BanScanCore_hpp */
