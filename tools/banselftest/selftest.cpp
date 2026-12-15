// Host-side self-test for Cofi/Core/BanScanCore.hpp.
// Builds a fake 64-bit kernel address space (word map), lays out a vm_map the
// way the 16.x band describes it, and checks the walker + device_id matcher.
//
//   g++ -std=c++17 -O2 -o selftest selftest.cpp && ./selftest

#include <cstdio>
#include <cstdint>
#include <cstring>
#include <map>
#include <vector>
#include <string>

#include "../../Cofi/Core/BanScanCore.hpp"

static int gFail = 0;

#define CHECK(cond, msg, ...) do { \
    if (!(cond)) { printf("FAIL  " msg "\n", ##__VA_ARGS__); gFail++; } \
    else { printf("ok    " msg "\n", ##__VA_ARGS__); } \
} while (0)

// ---- fake kernel address space -------------------------------------------
struct FakeKernel {
    std::map<uint64_t, uint64_t> words;

    static uint64_t ReadPtr(void *ctx, uint64_t addr) {
        FakeKernel *k = (FakeKernel *)ctx;
        auto it = k->words.find(addr);
        return it == k->words.end() ? 0 : it->second;
    }
    static uint32_t Read32(void *ctx, uint64_t addr) {
        return (uint32_t)ReadPtr(ctx, addr);
    }
    // The fake kernel knows exactly which addresses exist; the real one gets
    // is_kaddr_valid(). Reads of unknown addresses are counted, never served.
    static bool Valid(void *ctx, uint64_t addr) {
        (void)ctx;
        return addr >= 0xfffffe0000000000ULL && addr <= 0xfffffffbffffffffULL;
    }
    bb::KernelOps Ops() {
        bb::KernelOps o;
        o.ctx = this;
        o.read_ptr = &FakeKernel::ReadPtr;
        o.read32 = &FakeKernel::Read32;
        o.valid = &FakeKernel::Valid;
        return o;
    }
};

static const uint64_t VM_MAP      = 0xffffffe100001000ULL;
static const uint32_t MAP_HDR     = 0x10;
static const uint32_t HDR_NEXT    = 0x8;
static const uint32_t HDR_NENTRIES= 0x20;
static const uint32_t ENT_NEXT    = 0x8;

static bb::WalkConfig Cfg() {
    bb::WalkConfig c;
    c.map_hdr_off = MAP_HDR;
    c.header_links_next = HDR_NEXT;
    c.header_nentries = HDR_NENTRIES;
    c.entry_links_next = ENT_NEXT;
    c.user_lo = 0x100000000ULL;
    c.user_hi = 0x1600000000ULL;
    c.max_entries = 4096;
    return c;
}

// layout: 0 = prev/next/start/end, 1 = next/start/end
static void BuildChain(FakeKernel &k, const std::vector<std::pair<uint64_t, uint64_t>> &ranges,
                       int layout, uint64_t base = 0xffffff0000000000ULL) {
    uint64_t hdr = VM_MAP + MAP_HDR;
    std::vector<uint64_t> entries;
    for (size_t i = 0; i < ranges.size(); i++) entries.push_back(base + i * 0x100);

    for (size_t i = 0; i < entries.size(); i++) {
        uint64_t e = entries[i];
        uint64_t next = (i + 1 < entries.size()) ? entries[i + 1] : 0;
        if (layout == 0) {          // prev@0, next@0x8, start@0x10, end@0x18
            k.words[e + 0x0] = (i == 0) ? 0 : entries[i - 1];
            k.words[e + ENT_NEXT] = next;
            k.words[e + 0x10] = ranges[i].first;
            k.words[e + 0x18] = ranges[i].second;
        } else {                    // next@0, start@0x8, end@0x10
            k.words[e + 0x0] = next;
            k.words[e + 0x8] = ranges[i].first;
            k.words[e + 0x10] = ranges[i].second;
        }
    }
    k.words[hdr + HDR_NEXT] = entries.empty() ? 0 : entries[0];
    k.words[hdr + HDR_NENTRIES] = ranges.size();
}

int main(void) {
    // ---------- 1. layout 0 is detected and walked ----------
    {
        FakeKernel k;
        std::vector<std::pair<uint64_t, uint64_t>> r = {
            { 0x100000000ULL, 0x100400000ULL },
            { 0x101000000ULL, 0x104000000ULL },
            { 0x105000000ULL, 0x105010000ULL },
            { 0x120000000ULL, 0x140000000ULL },
        };
        BuildChain(k, r, 0);
        bb::Region out[64];
        const char *lay = "none";
        bool verified = false;
        size_t n = bb::WalkVMRegions(k.Ops(), VM_MAP, Cfg(), out, 64, &lay, &verified);
        CHECK(n == 4, "layout0: region count %zu (want 4)", n);
        CHECK(verified, "layout0: marked verified (layout=%s)", lay);
        CHECK(n == 4 && out[0].start == r[0].first && out[3].end == r[3].second,
              "layout0: first/last ranges correct");
        uint64_t span = 0;
        for (size_t i = 0; i < n; i++) span += out[i].end - out[i].start;
        CHECK(span == 0x00400000ULL + 0x03000000ULL + 0x10000ULL + 0x20000000ULL,
              "layout0: total span %llu MB", (unsigned long long)(span >> 20));
    }

    // ---------- 2. layout 1 is detected too ----------
    {
        FakeKernel k;
        std::vector<std::pair<uint64_t, uint64_t>> r = {
            { 0x100000000ULL, 0x100800000ULL },
            { 0x102000000ULL, 0x103000000ULL },
            { 0x110000000ULL, 0x110100000ULL },
        };
        BuildChain(k, r, 1);
        bb::Region out[64];
        const char *lay = "none";
        bool verified = false;
        size_t n = bb::WalkVMRegions(k.Ops(), VM_MAP, Cfg(), out, 64, &lay, &verified);
        CHECK(n == 3, "layout1: region count %zu (want 3)", n);
        CHECK(verified, "layout1: verified (layout=%s)", lay);
        CHECK(strcmp(lay, "next/start/end") == 0, "layout1: correct layout name (%s)", lay);
    }

    // ---------- 3. broken chain is rejected ----------
    {
        FakeKernel k;
        std::vector<std::pair<uint64_t, uint64_t>> r = {
            { 0x100000000ULL, 0x100100000ULL },
            { 0x101000000ULL, 0x101100000ULL },
            { 0x102000000ULL, 0x102100000ULL },
        };
        BuildChain(k, r, 0);
        // kill the link from entry 1 to entry 2 (entry base = 0xffffff0000000000 + 0x100)
        k.words[0xffffff0000000000ULL + 0x100 + ENT_NEXT] = 0;
        bb::Region out[64];
        const char *lay = "none";
        bool verified = false;
        size_t n = bb::WalkVMRegions(k.Ops(), VM_MAP, Cfg(), out, 64, &lay, &verified);
        CHECK(!verified, "broken chain: not reported as verified (n=%zu)", n);
    }

    // ---------- 4. empty map ----------
    {
        FakeKernel k;
        k.words[VM_MAP + MAP_HDR + HDR_NEXT] = 0;
        bb::Region out[8];
        bool verified = true;
        size_t n = bb::WalkVMRegions(k.Ops(), VM_MAP, Cfg(), out, 8, NULL, &verified);
        CHECK(n == 0 && !verified, "empty map: zero regions, unverified");
    }

    // ---------- 5. device id, ANSI + UTF-16, generic mode ----------
    const char *uuid = "9e749e56-624b-4309-887c-86da0c295d3b";
    {
        std::vector<uint8_t> buf(4096, 0);
        // ANSI at offset 0x100
        memcpy(buf.data() + 0x100, uuid, 36);
        memcpy(buf.data() + 0x100 + 36, "|Apple", 6);
        // UTF-16 at offset 0x800
        size_t o = 0x800;
        for (int i = 0; i < 36; i++) { buf[o + i * 2] = (uint8_t)uuid[i]; }
        buf[o + 72] = '|'; buf[o + 73] = 0;
        for (int i = 0; i < 5; i++) { buf[o + 74 + i * 2] = (uint8_t)"Apple"[i]; }

        bb::DevIDHit hits[8];
        size_t n = bb::FindDeviceIDs(buf.data(), buf.size(), 0x100000000ULL, NULL, hits, 8);
        CHECK(n == 2, "generic: found %zu device ids (want 2)", n);
        bool ansiOk = false, utf16Ok = false;
        for (size_t i = 0; i < n; i++) {
            if (!hits[i].utf16 && hits[i].addr == 0x100000000ULL + 0x100) ansiOk = true;
            if (hits[i].utf16 && hits[i].addr == 0x100000000ULL + 0x800) utf16Ok = true;
        }
        CHECK(ansiOk, "generic: ANSI hit at exact address");
        CHECK(utf16Ok, "generic: UTF-16 hit at exact address");

        // specific-uuid mode
        n = bb::FindDeviceIDs(buf.data(), buf.size(), 0x100000000ULL, uuid, hits, 8);
        CHECK(n == 2, "specific: found %zu (want 2)", n);

        // wrong uuid -> nothing
        n = bb::FindDeviceIDs(buf.data(), buf.size(), 0x100000000ULL,
                              "00000000-0000-4000-8000-000000000000", hits, 8);
        CHECK(n == 0, "specific: wrong uuid finds nothing (%zu)", n);
    }

    // ---------- 6. false positives must not match ----------
    {
        std::vector<uint8_t> buf(1024, 0);
        memcpy(buf.data() + 0x40, "9e749e56-624b-4309-887c-86da0c295d3b", 36); // no |Apple after
        memcpy(buf.data() + 0x200, "not-a-uuid-at-all-not-a-uuid-at-all-xx", 38);
        memcpy(buf.data() + 0x200 + 38, "|Apple", 6);
        bb::DevIDHit hits[8];
        size_t n = bb::FindDeviceIDs(buf.data(), buf.size(), 0, NULL, hits, 8);
        CHECK(n == 0, "false positives: none matched (%zu)", n);
    }

    // ---------- 7. string at buffer start (no room for uuid) ----------
    {
        std::vector<uint8_t> buf(64, 0);
        memcpy(buf.data(), "|Apple", 6);
        bb::DevIDHit hits[4];
        size_t n = bb::FindDeviceIDs(buf.data(), buf.size(), 0, NULL, hits, 4);
        CHECK(n == 0, "boundary: no read before buffer start (%zu)", n);
    }

    // ---------- 8. a garbage link stops the walk instead of being read ----------
    {
        FakeKernel k;
        std::vector<std::pair<uint64_t, uint64_t>> r = {
            { 0x100000000ULL, 0x100400000ULL },
            { 0x101000000ULL, 0x104000000ULL },
            { 0x105000000ULL, 0x105010000ULL },
        };
        BuildChain(k, r, 0);
        // Second entry's next points outside the kernel window: the real kernel
        // would panic on that read, so the walker must refuse it.
        uint64_t second = 0xffffff0000000000ULL + 0x100;
        k.words[second + ENT_NEXT] = 0xdeadbeefcafe0000ULL;
        bb::Region out[64];
        const char *lay = "none";
        bool verified = false;
        size_t n = bb::WalkVMRegions(k.Ops(), VM_MAP, Cfg(), out, 64, &lay, &verified);
        CHECK(n == 2, "guard: walk stopped at garbage link (n=%zu, want 2)", n);
        CHECK(!verified, "guard: garbage chain is not reported as verified");
    }

    // ---------- 9. bare UUID (no "|Apple") is matched only with a needle ----------
    {
        const char *id = "9e749e56-624b-4309-887c-86da0c295d3b";
        uint8_t buf[256] = {0};
        memcpy(buf + 10, id, 36);                  // bare ANSI copy
        memcpy(buf + 80, id, 36);
        memcpy(buf + 80 + 36, "|Apple", 6);        // same id with vendor suffix

        bb::DevIDHit hits[8];
        size_t n = bb::FindDeviceIDs(buf, sizeof(buf), 0x100000000ULL, id, hits, 8);
        CHECK(n == 2, "needle: bare + |Apple both found (%zu)", n);
        CHECK(n == 2 && !hits[0].pipe, "needle: bare hit marked pipe=0");
        CHECK(n == 2 && hits[1].pipe, "needle: suffixed hit marked pipe=1");

        n = bb::FindDeviceIDs(buf, sizeof(buf), 0x100000000ULL, nullptr, hits, 8);
        CHECK(n == 1, "shape mode ignores the bare copy (%zu, want 1)", n);

        const char *other = "11111111-2222-3333-4444-555555555555";
        n = bb::FindDeviceIDs(buf, sizeof(buf), 0x100000000ULL, other, hits, 8);
        CHECK(n == 0, "needle: a different uuid matches nothing (%zu)", n);

        // UTF-16 bare copy
        uint8_t w[160] = {0};
        for (int k = 0; k < 36; k++) w[20 + k * 2] = (uint8_t)id[k];
        n = bb::FindDeviceIDs(w, sizeof(w), 0x200000000ULL, id, hits, 8);
        CHECK(n == 1 && hits[0].utf16 && !hits[0].pipe, "needle: bare UTF-16 found (%zu)", n);
    }

    printf("\n%s (%d failures)\n", gFail ? "SELFTEST_FAIL" : "SELFTEST_OK", gFail);
    return gFail ? 1 : 0;
}
