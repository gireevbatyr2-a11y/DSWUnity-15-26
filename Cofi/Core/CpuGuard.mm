// CpuGuard.mm — self-monitoring against the iOS cpu_resource watchdog.
//
// The watchdog kills a process at 80% CPU (one-core basis) over a 60 s
// window (bug_type 206, BUG-060). We sample every thread's user+system
// CPU every 5 s and flip a throttle flag above the safe budget. Hot
// loops read FeatureCpuThrottled() and stretch their sleeps.

#import "CpuGuard.h"
#import "../LogTextView.h"

#include <mach/mach.h>
#include <sys/sysctl.h>
#include <unistd.h>

#include <atomic>
#include <chrono>
#include <thread>
#include <pthread/qos.h>

static std::atomic<double> g_cpuPct{0.0};
static std::atomic<bool> g_throttle{false};
static std::atomic<uint64_t> g_lastBusyMs{0};
static std::atomic<bool> g_started{false};

static uint64_t TotalThreadCpuMs(void) {
    thread_act_array_t threads = nullptr;
    mach_msg_type_number_t count = 0;
    if (task_threads(mach_task_self(), &threads, &count) != KERN_SUCCESS)
        return 0;
    uint64_t totalMs = 0;
    for (mach_msg_type_number_t i = 0; i < count; i++) {
        thread_basic_info_data_t info = {};
        mach_msg_type_number_t ic = THREAD_BASIC_INFO_COUNT;
        if (thread_info(threads[i], THREAD_BASIC_INFO,
                        (thread_info_t)&info, &ic) == KERN_SUCCESS) {
            totalMs += (uint64_t)info.user_time.seconds * 1000 +
                       info.user_time.microseconds / 1000;
            totalMs += (uint64_t)info.system_time.seconds * 1000 +
                       info.system_time.microseconds / 1000;
        }
    }
    if (threads)
        vm_deallocate(mach_task_self(), (vm_address_t)threads,
                      count * sizeof(thread_act_t));
    return totalMs;
}

static void CpuGuardThread(void) {
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
    for (;;) {
        std::this_thread::sleep_for(std::chrono::seconds(5));
        uint64_t busy = TotalThreadCpuMs();
        if (!busy) continue;
        uint64_t prev = g_lastBusyMs.exchange(busy, std::memory_order_relaxed);
        if (!prev) continue;
        // BUG-061: threads that die between samples take their accumulated
        // CPU with them, so the total can DROP. busy - prev then underflows
        // to ~2^64 and the log printed cpu=368934881474190976%. Treat a
        // regression as a baseline reset and ignore absurd samples instead
        // of tripping the throttle on them.
        if (busy < prev) continue;
        // One-core basis: 100% == one full core-second per second, matching
        // the watchdog's "80% cpu over 60 seconds" accounting (BUG-060).
        double pct = (double)(busy - prev) / 5000.0 * 100.0;
        if (pct < 0.0 || pct > 400.0) continue;
        g_cpuPct.store(pct, std::memory_order_relaxed);
        bool th = pct > 65.0;
        bool was = g_throttle.exchange(th, std::memory_order_relaxed);
        if (th != was)
            log_user("[CPUGUARD] cpu=%.0f%% throttle=%s\n", pct,
                     th ? "ON" : "OFF");
    }
}

bool FeatureCpuThrottled(void) {
    return g_throttle.load(std::memory_order_relaxed);
}

double FeatureCpuPercent(void) {
    return g_cpuPct.load(std::memory_order_relaxed);
}

__attribute__((constructor)) static void CpuGuardInit(void) {
    bool expected = false;
    if (g_started.compare_exchange_strong(expected, true))
        std::thread(CpuGuardThread).detach();
}
