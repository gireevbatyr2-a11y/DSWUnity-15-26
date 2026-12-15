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
                            Region *out, size_t cap, bool *ok, size_t *total_out = nullptr) {
    *ok = false;
    if (total_out) *total_out = 0;
    if (!first || !out || cap == 0) return 0;

    uint64_t entry = first;
    uint64_t prevEnd = 0;
    size_t n = 0;
    size_t total = 0;
    bool monotonic = true;
    uint32_t steps = 0;

    while (entry && steps < cfg.max_entries) {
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
        if (n < cap) {          // keep walking past the cap: the count is evidence
            out[n].start = start;
            out[n].end = end;
            n++;
        }
        total++;
        if (next == entry) break;                          // self-referencing guard
        entry = next;
    }

    // A wrong layout almost always produces a handful of accidental ranges or
    // a wildly different entry count; require both signals to agree.
    bool countAgrees = (nentries == 0) || (total + 2 >= nentries && total <= nentries + 2);
    *ok = (total >= 3 && monotonic && countAgrees);
    if (total_out) *total_out = total;
    return n;
}

// Enumerates the regions of a task's vm_map. Returns the region count written
// to out; `layout_used` names the layout that won ("none" on failure).
inline size_t WalkVMRegions(const KernelOps &ops, uint64_t vm_map, const WalkConfig &cfg,
                            Region *out, size_t cap, const char **layout_used, bool *verified,
                            size_t *total_entries = nullptr) {
    if (layout_used) *layout_used = "none";
    if (verified) *verified = false;
    if (total_entries) *total_entries = 0;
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
        size_t total = 0;
        size_t n = WalkOneLayout(ops, first, nentries, cfg, layouts[i], out, cap, &ok, &total);
        if (ok) {
            if (total_entries) *total_entries = total;
            if (layout_used) *layout_used = layouts[i].name;
            if (verified) *verified = true;
            return n;
        }
        if (n > best) { best = n; bestLayout = i; bestOk = ok; }
    }

    if (bestLayout >= 0) {
        bool ok = false;
        size_t total = 0;
        // Re-walk so `out` holds the best partial result.
        WalkOneLayout(ops, first, nentries, cfg, layouts[bestLayout], out, cap, &ok, &total);
        if (total_entries) *total_entries = total;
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
    bool pipe;        // followed by "|Apple" (rewrite length is the same either way)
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

inline size_t HitAlready(const DevIDHit *out, size_t n, uint64_t addr, bool utf16) {
    for (size_t i = 0; i < n; i++)
        if (out[i].addr == addr && out[i].utf16 == utf16) return i + 1;
    return 0;
}

// Scans one window for device identifiers.
//
//   uuid != nullptr -> the exact 36 characters of the live id, bare or followed
//                      by "|Apple". The game keeps both forms (C# string copy,
//                      native copy with the vendor suffix), so a needle-only
//                      scan that insisted on "|Apple" would miss the bare one.
//   uuid == nullptr -> any well-formed "<uuid>|Apple" (shape mode). Bare UUIDs
//                      are NOT accepted here: without ground truth they are
//                      session ids and every other GUID in the heap.
inline size_t FindDeviceIDs(const uint8_t *buf, size_t n, uint64_t base,
                            const char *uuid, DevIDHit *out, size_t cap) {
    if (!buf || !out || cap == 0 || n < 8) return 0;
    size_t found = 0;
    const size_t uuidLen = 36;

    auto push = [&](uint64_t addr, bool utf16, bool pipe) {
        if (found >= cap || HitAlready(out, found, addr, utf16)) return;
        out[found].addr = addr;
        out[found].utf16 = utf16;
        out[found].pipe = pipe;
        found++;
    };

    // ---- ANSI: <36 chars> ('|' 'A' 'p' 'p' 'l' 'e')?
    for (size_t i = 0; i + uuidLen <= n && found < cap; i++) {
        if (uuid) {
            if (buf[i] != (uint8_t)uuid[0] || memcmp(buf + i, uuid, uuidLen) != 0) continue;
        } else {
            if (i + uuidLen + 6 > n) break;
            if (memcmp(buf + i + uuidLen, "|Apple", 6) != 0) continue;
            if (!LooksLikeUUID((const char *)(buf + i))) continue;
        }
        bool pipe = (i + uuidLen + 6 <= n) && memcmp(buf + i + uuidLen, "|Apple", 6) == 0;
        push(base + i, false, pipe);
    }

    // ---- UTF-16LE: <36 wchars> ('|' 0 'A' 0 'p' 0 'p' 0 'l' 0 'e' 0)?
    for (size_t i = 0; i + uuidLen * 2 <= n && found < cap; i++) {
        if (buf[i + 1] != 0) continue;                 // every uuid char is ASCII
        bool match = true;
        if (uuid) {
            if (buf[i] != (uint8_t)uuid[0]) continue;
            for (int k = 0; k < 36 && match; k++)
                if (buf[i + k * 2] != (uint8_t)uuid[k] || buf[i + k * 2 + 1] != 0) match = false;
        } else {
            char tmp[36];
            for (int k = 0; k < 36 && match; k++) {
                tmp[k] = (char)buf[i + k * 2];
                if (buf[i + k * 2 + 1] != 0) match = false;
            }
            if (match && !LooksLikeUUID(tmp)) match = false;
        }
        if (!match) continue;

        bool pipe = false;
        size_t p = i + uuidLen * 2;
        if (p + 12 <= n && buf[p] == '|' && buf[p + 1] == 0) {
            static const char *lit = "Apple";
            pipe = true;
            for (int k = 0; k < 5; k++)
                if (buf[p + 2 + k * 2] != (uint8_t)lit[k] || buf[p + 3 + k * 2] != 0) { pipe = false; break; }
        }
        push(base + i, true, pipe);
    }

    return found;
}

} // namespace bb

#endif /* BanScanCore_hpp */
