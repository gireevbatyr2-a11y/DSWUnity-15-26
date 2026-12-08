//
//  NetTap.mm
//  BlackSword
//
//  Traffic tap for the game process, read entirely through kernel R/W.
//  No dylib is injected into the game and no hook is installed in it: the
//  socket objects are reached through proc->p_fd->fd_ofiles, and the payloads
//  are copied straight out of the mbuf chains queued on each socket.
//

#import <Foundation/Foundation.h>
#include <atomic>
#include <thread>
#include <chrono>
#include <vector>
#include <unordered_set>
#include <string>
#include <ctime>

#include "LogTextView.h"

extern "C" {
#include "krw.h"
#include "kutils.h"
#include "offsets.h"
#include "xpaci.h"
}

static std::atomic<bool> gNetTapRunning{false};
static std::atomic<bool> gNetTapStop{false};
static std::atomic<uint64_t> gNetTapProc{0};
static std::atomic<unsigned long long> gNetTapBytes{0};

static constexpr size_t kMaxSocketScan = 0x100;
static constexpr size_t kMaxMbufWalk   = 32;
static constexpr size_t kMaxMbufLen    = 0x1000;

static uint64_t TapRead64(uint64_t a) {
    return is_kaddr_valid(a) ? kread64(a) : 0;
}

static uint32_t TapRead32(uint64_t a) {
    return is_kaddr_valid(a) ? kread32(a) : 0;
}

static uint64_t TapSocketForFd(uint64_t proc, int fd) {
    uint64_t ofiles = TapRead64(proc + off_proc_p_fd + off_filedesc_fd_ofiles);
    ofiles = xpaci(ofiles);
    if (!is_kaddr_valid(ofiles)) return 0;
    uint64_t fileproc = TapRead64(ofiles + 8 * (uint64_t)fd);
    fileproc = xpaci(fileproc);
    if (!is_kaddr_valid(fileproc)) return 0;
    uint64_t glob = TapRead64(fileproc + off_fileproc_fp_glob);
    glob = xpaci(glob);
    if (!is_kaddr_valid(glob)) return 0;
    uint64_t data = TapRead64(glob + off_fileglob_fg_data);
    data = xpaci(data);
    return is_kaddr_valid(data) ? data : 0;
}

// An mbuf is recognised by its own header, not by the field it was reached
// through: m_len has to be a sane payload size and m_data has to point at
// readable kernel memory.
static bool TapLooksLikeMbuf(uint64_t p, uint32_t *outLen, uint64_t *outData) {
    if (!is_kaddr_valid(p)) return false;
    uint32_t len = TapRead32(p + 0x18);
    if (len == 0 || len > kMaxMbufLen) return false;
    // MT_DATA only: anything else means this is not a payload mbuf and the
    // m_data pointer below cannot be trusted to be mapped.
    uint16_t type = (uint16_t)(TapRead32(p + 0x1C) & 0xFFFF);
    if (type != 1) return false;
    // Alignment is the cheapest mapped-ness proxy we have: the panic that
    // killed activation came from a "valid" (in-window) but unmapped m_data at
    // 0xffffffe60019001a. Zone payloads are always at least 16-byte aligned.
    if ((p & 0xF) != 0) return false;
    uint64_t data = TapRead64(p + 0x10);
    data = xpaci(data);
    if ((data & 0xF) != 0) return false;
    if (!is_kaddr_valid(data) || !is_kaddr_valid(data + len - 1)) return false;
    *outLen = len;
    *outData = data;
    return true;
}

static void TapEmit(int fd, const uint8_t *buf, size_t len) {
    if (!len) return;
    NSString *path = @"/var/tmp/blacks_net.bin";
    FILE *f = fopen(path.fileSystemRepresentation, "ab");
    if (!f) return;
    uint64_t now = (uint64_t)(time(NULL));
    int32_t hdrFd = fd;
    uint64_t hdrTs = now;
    uint32_t hdrLen = (uint32_t)len;
    fwrite(&hdrTs, sizeof(hdrTs), 1, f);
    fwrite(&hdrFd, sizeof(hdrFd), 1, f);
    fwrite(&hdrLen, sizeof(hdrLen), 1, f);
    fwrite(buf, 1, len, f);
    fclose(f);
    gNetTapBytes.fetch_add(len, std::memory_order_relaxed);
}

static void TapThread() {
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
    std::unordered_set<uint64_t> seen;
    std::vector<uint8_t> buf(kMaxMbufLen);
    unsigned long long lastReport = 0;

    while (!gNetTapStop.load(std::memory_order_acquire)) {
        uint64_t proc = gNetTapProc.load(std::memory_order_acquire);
        if (!is_kaddr_valid(proc)) {
            std::this_thread::sleep_for(std::chrono::milliseconds(500));
            continue;
        }
        for (int fd = 0; fd < 256; fd++) {
            uint64_t sock = TapSocketForFd(proc, fd);
            if (!sock) continue;
            for (size_t off = 0; off + 8 <= kMaxSocketScan; off += 8) {
                uint64_t head = TapRead64(sock + off);
                head = xpaci(head);
                if (!is_kaddr_valid(head)) continue;
                uint64_t mb = head;
                for (size_t hop = 0; hop < kMaxMbufWalk && is_kaddr_valid(mb); hop++) {
                    uint32_t len = 0;
                    uint64_t data = 0;
                    if (!TapLooksLikeMbuf(mb, &len, &data)) break;
                    if (seen.find(data) == seen.end()) {
                        if (seen.size() > 4096) seen.clear();
                        seen.insert(data);
                        kreadbuf(data, buf.data(), len);
                        TapEmit(fd, buf.data(), len);
                    }
                    mb = xpaci(TapRead64(mb));
                }
            }
        }
        unsigned long long total = gNetTapBytes.load(std::memory_order_relaxed);
        if (total != lastReport) {
            lastReport = total;
            log_user("[nettap] captured %llu bytes\n", total);
        }
        std::this_thread::sleep_for(std::chrono::milliseconds(500));
    }
    gNetTapRunning.store(false, std::memory_order_release);
}

extern "C" bool net_tap_enabled(void) {
    return [[NSUserDefaults standardUserDefaults] boolForKey:@"NetTapEnabled"];
}

extern "C" void net_tap_start(uint64_t proc) {
    if (gNetTapRunning.exchange(true, std::memory_order_acq_rel)) {
        gNetTapProc.store(proc, std::memory_order_release);
        return;
    }
    gNetTapProc.store(proc, std::memory_order_release);
    gNetTapStop.store(false, std::memory_order_release);
    log_user("[nettap] kernel-R/W tap armed, output /var/tmp/blacks_net.bin\n");
    std::thread(TapThread).detach();
}

extern "C" void net_tap_stop(void) {
    gNetTapStop.store(true, std::memory_order_release);
}

extern "C" unsigned long long net_tap_bytes(void) {
    return gNetTapBytes.load(std::memory_order_relaxed);
}
