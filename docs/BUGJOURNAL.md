# BUGJOURNAL — BlackSword (formerly DSWUnity-15-26 / Cofi)

> **Rename note (2026-12-06):** the project, app, bundle and IPA are now
> **BlackSword**. Historical entries below keep the old names *Cofi* /
> *DSWUnity* because these files are append-only; they describe this same
> codebase. New entries use BlackSword.



Standing rule (binding for every future session/agent): **any** new failure —
kernel panic, app crash, silent logic failure, broken build, regression — must
get an entry here the same session it is diagnosed: *how it manifests*,
*evidence* (log/ips lines), *root cause*, *fix*, *status*, *lesson*. Past
errors stay recorded even when fixed. Do not delete entries; append follow-ups.

Status values: `OPEN` (not understood / not fixed), `FIXED-UNVERIFIED` (fix
shipped, device not re-tested), `FIXED` (device-confirmed), `WONTFIX`/`BY-DESIGN`.

---

## A. Kernel panics (bug_type 210)

### BUG-001 — panic on triangle press via unvalidated early_kread (2026-12-05 13:51) — FIXED
- **Manifests:** pressing the run triangle kills the whole phone (panic, reboot). App shows nothing before that.
- **Evidence:** `panic-full-2026-12-05-135111.ips` bug_type 309 → app crash chain (see BUG-011) plus kernel panic family in the same boot; `copy_validate(..., 0xffffffffffffffff, 8) - kaddr not in kernel` panic signature appears in the later 210s.
- **Root cause:** on 15/16 `get_vnode_by_fd(-1)` computed `ofiles + 8*(-1)`; a value-only guard passed garbage; `early_kread64` panicked on the unvalidated *source* address.
- **Fix:** fix2 (validate fd<0, self-proc anchor, every read SOURCE) + fix3 (15/16 do not use the vnode path at all — plain-file kernelcache copy).
- **Lesson:** value-only guards are worthless; pre-validate every read source.
- Fix2 crash forensics: `docs/16.6-crash-fix2.md`.

### BUG-002 — panic copy_validate "kaddr not in kernel" (2026-12-05 17:12) — FIXED
- **Manifests:** phone panics during activation (triangle press), bug_type 210.
- **Evidence:** `panic-full-2026-12-05-171244.ips`: `copy_validate(0x16ddae1c8, 0xffffffffffffffff, 8) - kaddr not in kernel`.
- **Root cause:** cred bootstrap read a `0xFFFF…FF` socket field; the loose `is_kaddr_valid` fallback (no VM window on 15/16) accepted it → `early_kread64(-1)`.
- **Fix:** fix5 — exact per-band VM window (arm64e `0xFFFFFFDC00000000`, arm64 `0xFFFFFFE000000000`, M-series 17.4+ `0xFFFFFE0000000000`), VM_MAX fixed `0xFFFFFFFBFFFFFFFF`, all fallbacks capped.
- **Hard rule:** every band MUST set VM_MIN/VM_MAX; app-side checks ≥ kernel strictness. Fix11 briefly moved the arm64 floor to 0xFFFFFFA0 "for the data heap" and re-panicked (2026-12-06 12:16) — reverted; that theory was wrong (see BUG-010).

### BUG-003 — panic "Invalid/destroyed mutex @lock_mtx.c:161" on app delete (2026-12-06 14:06/14:32) — FIXED-UNVERIFIED
- **Manifests:** long-press → delete the Cofi icon → phone panics (installd cleanup). Also fires right after activation dies on 16.6 (same signature, 14:32).
- **Evidence:** `panic-full-2026-12-06-135632.ips`, `panic-full-2026-12-06-143257.ips` — `Invalid/destroyed mutex @lock_mtx.c:161`.
- **Root cause:** the corrupted control-socket `icmp6_filter` pointer points *inside* the rw pcb's filter storage; on process death `in_pcbfree → free(control_filter)` frees an interior pointer → socket-zone corruption → next zone op panics.
- **Fix:** fix15 — `kexploit_terminal_cleanup` parks BOTH filter pointers (+ checksums) before closing fds; Settings → "Safe Shutdown" button; users must tap it before deleting (SIGKILL from SpringBoard has no callback).
- **Lesson:** every corrupted pointer that the kernel will later `free()` must be parked before exit; deletion-by-user is a crash path, design for it.

### BUG-004 — panic during activation after fix15 walk change (2026-12-06 14:32) — FIXED-UNVERIFIED
- **Manifests:** triangle press → panic (bug_type 210, freed-mutex) instead of the previous silent failure.
- **Evidence:** `panic-full-2026-12-06-143257.ips` in the same boot as the 14:06 delete-panic.
- **Root cause:** bad `off_thread_task_threads_next` (0x358) for 20G75/A14 made the thread walk read a *neighbour element* as a thread; installing the exception port on it corrupted a live mutex.
- **Fix:** fix16 — kernelcache-verified 20G75 T8101 profile applied LAST in the 16.x band (t_tro 0x370, ctid 0x418, kstackptr 0xf0, mutex 0x3a0, ast 0x340, task_threads_next 0x360, jop 0x160, rop 0x158, guard 0x318, contextdata 0xa8), gated by `kern.osversion == 20G75 && machine ∈ {iPhone12,1, iPhone13,2}`.
- **Lesson:** thread-walk offsets are SoC-generation dependent; a wrong "next" pointer turns a safe failure into a kernel panic — walk caps + validThread checks must stay.

---

## B. App-level crashes (bug_type 309 / signals)

### BUG-005 — EXC_BAD_ACCESS at 0x1 in early_kread (2026-12-05 13:51) — FIXED
- **Manifests:** app dies instantly on triangle press.
- **Evidence:** two .ips (`645d7431`, `d64912f8`), faulting frame `get_vnode_by_fd` → `early_kread` at address 0x1.
- **Root cause:** the intentional `*(int*)1 = 0` FAILURE marker inside `early_kread64` after an unvalidated read source (same chain as BUG-001).
- **Fix:** fix2/fix3 (see BUG-001).

### BUG-006 — offsets.m build breakage from mid-statement comments (2026-12-06 ~11:39) — FIXED
- **Manifests:** CI build fails: `expected identifier or '('` in `kexploit/offsets.m`.
- **Evidence:** CI run 47645006505 (failure).
- **Root cause:** band surgery left `/* */` comments inside assignment statements (line-opening `//` runs swallowed whole offsets).
- **Fix:** full rewrite of the 16.x band (commit 1edd29e); fix14's hard rule extended: after ANY band edit, brace-balance + grep-verify every `off_* =` in the touched band before pushing.
- **Lesson:** this file is the most fragile surface in the repo — mechanical verification after every touch, never hand-wave a diff.

---

## C. Logic failures (no crash, feature doesn't work)

### BUG-007 — "Activation failed", whole sandbox chain dead (2026-12-05 ~15:00) — FIXED
- **Manifests:** triangle press → clean "Activation failed", no crash.
- **Evidence:** chain log: every sandbox hop rejected.
- **Root cause:** PAC-signed kernel pointer fields (cr_label, t_tro, tro_proc, list links) read with plain kread64 → xpaci'd garbage on arm64e; range checks passed for the *raw* value.
- **Fix:** fix4 — every pointer-field read goes through `kread_ptr`/`kread_smrptr` (XPACI; no-op on arm64).

### BUG-008 — sandbox patched but open() still denied on 16.6 (2026-12-05 17:47) — FIXED
- **Manifests:** chain reports "sandbox patched", but a test open of /var/mobile fails.
- **Evidence:** 17:47 chain log + runtime open() probe.
- **Root cause:** `l_perpolicy[1]` held foreign data (not the sandbox policy); the hardcoded slot patch was a no-op.
- **Fix:** fix6 — probe slots 0..15 with semantic validation (ext_set class names containing "sandbox"), patch all FILE-type extensions, verify with a real open().

### BUG-009 — fix6 label surgery still cannot unsandbox 16.6 (2026-12-06 morning) — FIXED
- **Manifests:** all slots probed/patched, still denied.
- **Root cause:** 16.x kernel validates that a root-file extension carries *container metadata*; a bare patched label does not satisfy it.
- **Fix:** fix7 (donor: KeepSword `lara/kexploit/pe/sbx.m`) — issue a REAL extension via `sandbox_extension_consume_file`, transplant container meta pointers (+0x50/+0x58, deep-copied 0x30/0x38/0x40), rewrite ext data path to "/", walk the ext list (table at sbx+0x08), 18 hash buckets (NOT 9/16), verify with real open+unlink.
- **Lesson:** 16.x needs real extensions; 15.x keeps the fix6 path; 17+ untouched.

### BUG-010 — "data heap" VM-floor theory (2026-12-06 12:16/12:19) — WONTFIX (theory wrong)
- **Manifests:** panic returned with fix11's widened arm64 floor `0xFFFFFFA0…`.
- **Root cause:** there is no separate "data heap" below `0xFFFFFFC000000000` on these builds; the failing value was a *kalloc-array-encoded* pointer mis-decoded because `t1sz_boot` was 0 (see BUG-012).
- **Fix:** reverted to the exact window; the real fix is decoding, not widening.

### BUG-011 — Step 3 SpringBoard channel failure kills activation (2026-12-06 11:12) — FIXED
- **Manifests:** "failed to resolve dummy thread kobject" → abort before overlay.
- **Root cause:** the 18.4+-era dummy-thread hijack doesn't apply to 16.6, and Step 3 was treated as fatal although the provider never needs it on <17.
- **Fix:** fix8 — Step 3 non-fatal on <17; local HUD proceeds; opportunistic SB hosting; KUTILS_VERBOSE ipc diagnostics forced on during activation on pre-17.

### BUG-012 — provider Step 4 fails with zero diagnostics (2026-12-06 12:45) — FIXED
- **Manifests:** "Activation failed" with an empty cause; nothing in the chain log from the provider.
- **Evidence:** `chain-20261206-124540.log` ends at activation without any provider line.
- **Root cause:** `DarkSwordMemoryProvider.m` never imported LogTextView.h → its printf never reached the log; silent early-returns everywhere.
- **Fix:** fix12 — log every hop (sysctl errno, matched pid/comm, proc_find/proc_task/vm_map), dump up to 40 process names when no sysctl match, 3× retries, exact→ci→substring matching.
- **Lesson:** never return failure silently; every failure prints WHY. If the next log says "no sysctl match", read the dumped names — do not guess p_comm.

### BUG-013 — provider resolution fails: task_map never set on 15/16 (2026-12-06 13:19) — FIXED
- **Manifests:** Step 4 fails right after proc_find.
- **Root cause:** 15.x/16.x bands never assigned `off_task_map`; provider read task+0 (lock word) as the vm_map.
- **Fix:** fix13 — `off_task_map = 0x28` (KC-verified).

### BUG-014 — kalloc-array decode garbage (t1sz_boot = 0 pre-17) (2026-12-06 13:19) — FIXED
- **Manifests:** decoded ipc table pointer = 0xFFFFFFA6… (below any real kernel heap).
- **Root cause:** XPF resolved T1SZ_BOOT=0x19 but nothing propagated it into the offsets global before the pre-17 decode.
- **Fix:** fix13 — `init_xpf` copies `kernelConstant.T1SZ_BOOT` into the global right after XPF starts.

### BUG-015 — comment-swallowed offsets + A13+ guard skipping A14 (2026-12-06 13:39) — FIXED
- **Manifests:** Step 4 fails despite fix13 values being "in the file".
- **Root cause:** four assignments (15.x task_map ×2, l_perpolicy_amfi ×2) were inside `//` comment runs; separately, the lara-override guard only matched A12, so iPhone 12 (A14) ran 15.x thread offsets on 16.x.
- **Fix:** fix14 — restore the lines (one `;`-terminated assignment per line), apply lara A13+/16.x thread overrides to all A13+ devices.
- **Lesson:** enforced by the journal + grep gate (see BUG-006).

### BUG-016 — overlay renders nothing on 16.6 though aim works (2026-12-06 14:06) — FIXED-UNVERIFIED
- **Manifests:** in-game aim/FOV logic works, but no ESP/FOV overlay is drawn.
- **Evidence:** `chain-20261206-140314.log` — walk never advances past the first thread.
- **Root cause:** on per-thread failure the loop "retried" the queue HEAD every time (never advanced), so one idle/continuation thread (kstackptr legitimately 0) blocked the walk forever.
- **Fix:** fix15a — advance to `task.threads.next` on any per-thread failure (16.x head = task+0x58, circular), cap `RC_THREAD_WALK_MAX_TRIES 32`.

### BUG-017 — Step 1 IOSurfaceCreate NULL with platform entitlements (2026-12-06 12:05) — FIXED
- **Manifests:** activation aborts at Step 1 (surface creation), repeatedly.
- **Root cause:** `platform-application` WITHOUT `com.apple.security.exception.iokit-user-client-class` (IOSurfaceRoot, IOSurfaceRootUserClient, AGX*) denies IOKit user-client opens for platform binaries.
- **Fix:** fix10 — entitlements carry the IOKit exception list (donor lara.entitlements); 3× surface retry; if it still fails → reboot (leaked surfaces from crashed runs can exhaust the pool).

### BUG-018 — Free Fire not running during activation (2026-12-06 12:45, confirmed 13:39) — BY-DESIGN (procedure)
- **Manifests:** provider finds no match; log dumps process names without the game.
- **Root cause:** the provider attaches to a live process; if Free Fire was started after activation it also re-randomizes, so activate with the game already running (fix12 note) or re-activate after launching it.
- **Procedure:** start Free Fire → THEN press triangle. If "no sysctl match" persists, the dumped name list is the input for candidate matching (never hardcode silently).

---

## D. Build / CI errors

### BUG-019 — TrollStore "Parsing Error 302 / Unable to locate Info.plist" (2026-12-05) — FIXED
- **Root cause:** IPA packaged from the wrong directory (no `Payload/Cofi.app/Info.plist`).
- **Fix:** CI packaging now fails fast if Info.plist/executable are missing; good IPA ≈ 7.3 MB universal.

### BUG-020 — offsets.m comment mangling (first fix16 attempt) — see BUG-006.

---

## E. Open / watchlist

### BUG-021 — fix16 device test pending — OPEN
- The 20G75 profile + walk/park fixes ship in `releases/Cofi-2026-12-06-fix16.ipa` (CI run 47645588072). Expected: activation completes with Free Fire running; overlay draws; Safe Shutdown before delete.
- If it fails: capture `chain-*.log` (container is created by the app itself now) + any .ips, add BUG-022 here.

### BUG-022 — offsets are per-SoC-generation, not per-version — OPEN (long-term)
- Manifests as: a build proven on iPhone 12 (A14) may panic or mis-resolve on A12/A13/A15+ 16.x devices.
- Mitigation in progress: `tools/kcverify/` pipeline (kernelcache per (device, build) → verify every field in `offsets_checklist.md` → sysctl-gated profile blocks, fix16 pattern). Every new device report becomes a profile block, never a silent global change.

### BUG-023 — rc16 verify false-negative: kobject≠port-object + PAC'd action ports — FIXED-UNVERIFIED (fix17, CI run 47649471830)
- Manifests as: `[rc16] verify exc-actions … expected=0 … ok=0` on every
  iteration even though the stack-swap DID install correct actions
  (behavior=0x80000002 flavor=0x6 match); then needless shared-fallback,
  cleanup zeroes a shared actions array, guard inject crashes the target.
- Evidence: 13:58 chain log — two `ipc kobject rejected port=0xf13/0x880f
  value=0` lines are the init-phase exception ports (plain receive rights,
  `ip_kobject == 0` BY DESIGN — not a resolution failure), and the verify line
  shows the port field `0xafe8ee686f89d150` vs the real port pointer
  `0xffffffe86f89d150`: same low bits, PAC in [63:38].
- Root cause: (1) verify used the kobject resolver for a port that has none;
  (2) `__xpaci` cannot compare PAC'd kernel pointers (it strips [63:56] only);
  (3) cleanup `thread_set_exception_ports(dummy, 0, …)` zeroed a SHARED array.
- Fix: verify against `task_get_ipc_port_object`; `rc16_ptr_matches` uses
  lara's nativestrip (`& 0x7FFFFFFFFF`); dummy-clear skipped while a shared
  transplant is live; init stores port-object addresses.
- Lesson: on 16.x ARM64 kernels, pointers stored inside exception actions are
  PAC-signed in bits [63:38] — never compare raw vs stripped forms with
  xpaci; compare via nativestrip or against a device-populated reference
  (the dummy thread's own slot).
- Why it crashed: with verify stuck false, the loop leaked a fresh actions array per iteration, transplanted the dummy's array into the target tro+0x58, and the cleanup `thread_set_exception_ports(dummy,0,…)` zeroed the SHARED array — the subsequent `inject_guard_exception` raised an unhandled EXC_GUARD → task kill (triangle-press crash).

### BUG-024 — menu poll guard-panic (Cofi 309 crash at 15:49:52, 2026-12-06) — FIXED-UNVERIFIED (fix18)

**Manifest:** ESP drew fine over the game; user opened the menu (hamburger) → Cofi UI stopped
responding → app crash (bug_type 309). Frames:
`esp_menu_overlay_poll_changes_in_session → remote_read → get_shmem_for_page →
vm_map_remote_page → vm_get_object → vm_map_find_entry → vm_map_iterate_entries →
kread_ptr → early_kread64 → early_kread` — intentional guard write to 0x1
(EXC_BAD_ACCESS at 0x00000001, "Data Abort byte write").

**Root cause:** the menu poll timer (250 ms, Cofi main queue) reads the SpringBoard mailbox
through the channel's vm map (`g_RC_vmMap`). A transient remote-call failure runs
`abandon_remote_call`, which zeroes `g_RC_vmMap`; the next poll fed `0` into the kernel vm walk,
whose header read is a **guarded** `kread_ptr` → guard fired → panic. `vm_map_iterate_entries`
also walked entry chains with guarded reads and no per-hop validation, so ANY stale/garbage map
pointer could panic the kernel-side guard from userspace.

**Fix (fix18):**
- `get_shmem_for_page`/`vm_map_remote_page*`/`vm_map_remote_page_readonly`: reject a zero or
  out-of-window map pointer before walking (`is_kaddr_valid`).
- `vm_map_iterate_entries`: validate map, header, and every entry hop before each guarded read —
  a bad pointer degrades to an empty walk, never a panic.
- `esp_menu_overlay_poll_changes_in_session`: skip a cycle when the channel state is gone
  (`remote_call_has_local_state`/`remote_call_current_success`).

**Lesson:** every kernel-side walk fed from app state must validate its anchor BEFORE the first
guarded read; "channel dead" must mean "read fails gracefully", not "walk on a zeroed pointer".

### BUG-025 — SpringBoard hang + spinner respawns when building the menu remotely (15:49 unfair-lock abort + 15:56 watchdog, 2026-12-06) — FIXED-UNVERIFIED (fix18)

**Manifest:** session A: menu appeared, then SpringBoard crashed 3 s later
(`_os_unfair_lock_corruption_abort` in `look_up_class` ← `NSClassFromString` ← the SB-hosted
overlay path; "os_unfair_lock is corrupt"). Session B: menu creation froze SpringBoard's main
thread → WATCHDOG kill after 60 s → screen spinner (respawn, not a kernel panic). Cofi itself
survived in session B.

**Root cause:** the SB-hosted menu is dozens of EXC_GUARD hijack cycles; each one swaps a live
SpringBoard kernel stack and stages a fake mutex. One transient failure/deadlock (a remote call
stuck waiting) blocks Cofi's main thread (hamburger "not responding") and, depending on which SB
thread/lock the machinery touches, either corrupts an objc runtime lock or starves SB's main
thread until the watchdog fires.

**Fix (fix18):** on iOS 15/16 the ESP menu is now **fully local** — `ESP/ESPMenuLocal.m` renders
the same `renew.*` controls in a plain UIWindow inside Cofi (zero kernel involvement, zero remote
calls). The SB-hosted menu stays for iOS 17+ (device-proven). The drawing overlay (which worked
reliably for both sessions) is untouched.

**Lesson:** on pre-17 (where the hijack machinery is least proven), interactive UI must not be
built through repeated remote-call hijacks; reserve the SB channel for the one call class that is
device-proven (overlay registration), and keep everything else in-process.

### BUG-026 — ESP menu button: "failed" with no menu on iOS 16.6 (fix18 build, 16:40 chain log, 2026-12-06) — FIXED-UNVERIFIED (fix19)

**Manifest:** user activates ESP fine (overlay draws), taps the hamburger
menu button → error alert only ("ESP menu overlay failed to initialize"),
no menu window, no crash, no SpringBoard respawn.

**Root cause:** fix18 made the menu local on iOS <17, but the button
handler's pre-check (`remote_call_has_local_state() &&
remote_call_current_success()`) still ran BEFORE the routing decision and
aborted with the error alert whenever the SB channel was down — which is
the normal steady state on pre-17 (fix8: the SB channel is non-fatal and
legitimately closed there). The local menu was never even attempted.

**Fix (fix19):** the SB-channel pre-check now only gates the REMOTE
(SB-hosted) menu path (17+); on <17 the button routes straight to
`esp_menu_local_initialize()`. Plus: `[MENU]` decision logging in the
button handler (state, localShouldUse, SB channel flags, init ret),
routing logs in `esp_menu_overlay_initialize_in_session`, step logs +
exception call-stack logging in `ESPMenuLocal`, and a one-line-per-run
environment banner (`[ENV]` iOS/build/device + full resolved offset-band
dump via `gCofiOffsetBandName`) so any tester log is self-describing.

**Lesson:** a routing gate must sit at the level of the branch it guards.
When a fallback path exists, gates written for the primary path will
silently disable the fallback — test the fallback with its precondition
purposefully false.

### BUG-027 — local menu "failed -1": UIKit init off the main thread (fix19 build, 17:17 chain log, 2026-12-06) — FIXED-UNVERIFIED (fix20, staged as `releases/Cofi-2026-12-06-fix20.ipa`)

**Manifest:** ESP displayed fine, tapping the menu button logged
`routing: LOCAL menu (iOS <17)` then
`init EXCEPTION: Call must be made on main thread` → `initialize returned -1`,
no menu, no panic.

**Evidence:** chain-20261206-171742 call stack: `esp_menu_local_initialize`
was invoked from `__espMenuButtonTapped__block_invoke` running on
`libdispatch` **wqthread** (the handler dispatches onto a global QoS queue —
correct for the 17+ SB-hosted path which must not block main, but UIKit
window creation requires the main thread).

**Root cause:** `esp_menu_local_initialize` built `UIWindow` on whatever
thread it was called from and only *caught* the UIKit main-thread exception.
fix19 routed correctly but never moved the work to main.

**Fix (fix20):** `esp_menu_local_initialize` and `esp_menu_local_stop` now
`dispatch_sync` onto the main queue when called off-main (hop happens before
the state-machine checks; the caller's return code stays accurate). Also:
contact/developer fields scrubbed — `DSSupportURL`/`DSSupportHandle` blank
(card guarded), Settings Telegram row + quick-action removed, README/HANDOFF
contact lines deleted; `docs/RESOURCES.md` added (full donor/link registry).

**Status:** FIXED-UNVERIFIED — needs a device run (menu must open on 16.6).

**Lesson:** UIKit work is main-thread-only — library entry points that
create UI must be thread-safe at the *entry* (hop inside), not rely on
callers choosing the right queue. A QoS background queue is right for
kernel work and wrong for window construction.

**Evidence (detail):** the exception call stack shows the init ran on a
`_pthread_wqthread` (background dispatch queue), and UIKitCore threw an
NSInternalInconsistencyException when `esp_menu_local_build_window` touched
UIWindow off-main; the fix19 try/catch caught it and returned -1:
`esp_menu_local_initialize +300` ←
`__46-[SettingsViewController espMenuButtonTapped:]_block_invoke` ←
`libdispatch … _pthread_wqthread +228`.

**Fix (fix20):** `esp_menu_local_initialize` and `esp_menu_local_stop` now
hop to the main queue with `dispatch_sync` when called off-main, so the
window/rows/gesture code always runs on main while the caller's return code
stays accurate (the button handler keeps its background dispatch). The
state-guard checks moved AFTER the hop (they must be evaluated on the same
thread that mutates state).

**Lesson:** every UIKit entry point must be main-thread-safe on its own —
callers dispatch for their own reasons (SB channel, timeouts), and a local
UI helper cannot assume which queue it lands on. Gate UI-touching functions
with an `[NSThread isMainThread]` hop, not with caller discipline.

### BUG-028 — jetsam kills FreeFire during ESP sessions (bug_type 298 events, 17:19/17:40, 2026-12-06) — OPEN (inherent to the target device's memory pressure)

**Manifest:** periodic JetsamEvent .ips reports with
`largestProcess : "FreeFire"`. Not a Cofi crash — the JetsamEvent lists
*all* processes on the device; Cofi's own footprint stays small and the
chain log shows the ESP session running normally across the same window.

**Evidence:** JetsamEvent-2026-12-06-171957 (iPhone13,2 / 20G75):
FreeFire is `largestProcess` by rpages; Cofi sits far down the list.
The 17:17–17:19 chain log shows `packet=OK` ticks throughout.

**Root cause:** the game itself is the memory hog on a 4 GB device; iOS
kills processes under pressure and reports them. Our provider mapping
(shmem pages created via kernel r/w) is per-page and released on shutdown —
it does not pin game memory.

**Fix (fix20):** none needed — documented so nobody "fixes" the wrong side.
If a tester reports a jetsam event with `largestProcess = Cofi`, revisit
then (the provider teardown already releases its map on stop).

**Status:** OPEN (accepted; not actionable on our side).

**Lesson:** read JetsamEvents for `largestProcess` first — a jetsam report
listing the *game* is not an app bug, and treating every attached .ips as a
regression wastes a fix cycle.

### BUG-029 — iOS 18.6.2 `data.kalloc.128` zone overflow panic during activation (fix20 build, 23:00 panic, 2026-12-06) — FIXED-UNVERIFIED (fix21)

**Manifest:** iPhone15,3 / 18.6.2 (`xnu-11417.140.69~16`, `22G100`) panics
while the sandbox-extension patch runs:
`zone bound checks: buffer 0xffffffe94cac1a68 of length 32 overflows object
0xffffffe94cac1a00 of size 128 in zone [data.kalloc.128] @zalloc.c:1322`.

**Evidence:** symbolicated panic (kernelcache + blacktop/symbolicator):
`zone_element_bounds_check_panic` ← `zone_element_bounds_check` ←
`mach_syscall`/socket path. The address is object+0x68 and the write length
is exactly the 32 bytes used by the ICMP6 socket KRW primitive. The
`extension_set` patch loop iterated 16 slots; slot 13 is `+0x68`, so the
32-byte store crossed the 128-byte element end.

**Root cause:** `EXT_SET_SLOTS` was hardcoded to 16, but the 18.6
`extension_set` is a 128-byte object with nine type buckets. Slots 9–15 are
lock/metadata fields, not class nodes; treating one as a node and writing a
0x20 class-node block at `ext_set+0x68` trips the new bounds check. The
bucket fill/copy loops had the same problem because `kwrite64` always emits
a 32-byte store.

**Fix (fix21):** `kwrite_zone_field` rounds interior writes down to a
32-byte block and read-modify-writes it, so short/unaligned writes cannot
cross a zone boundary. The sandbox patcher uses **9 buckets as the universal
baseline** for iOS 17-26 and probes slots 9-15: it switches to 16 only when
a real `com.apple.*` class node is found there, which covers 15/16/18.3
16-slot builds without a version table (18.3 is 16, 18.6 is 9). Class nodes
must be 0x20-aligned with a valid class-name pointer; bucket/field writes use
the zone-safe primitive.

**Status:** FIXED-UNVERIFIED — CI run 47679882980 built
`releases/Cofi-2026-12-06-fix21.ipa` (arm64
`5EABA66B-E93E-35CA-90E4-ABAC9B6A9865` / arm64e
`50C468C5-48F5-38D2-9337-F672BA2A1F14`); needs a device run on 18.6.2.

**Lesson:** never assume a fixed hash-table width from one kernelcache; and
never issue a 32-byte socket store at a struct offset that is not known to
fit inside the containing zone element. Probe the object and write through a
zone-safe read-modify-write.

### BUG-030 — Silent Aim looked dead on 16.6 (2026-12-07 00:13 log) — FIXED-UNVERIFIED
- **Manifests:** Silent Aim enabled in Settings, shots land on the crosshair instead of the enemy; the chain log has no `[SILENT]` lines at all.
- **Evidence:** `chain-20261207-001337.log` — activation completes, `[AIM] writes=… fail=0` runs continuously, but there is no `[SILENT] aiming info resolved` / `[SILENT] target=…` line. The `[extmod] self counters still zero; deferring offset discovery` string in the same log is from the fix21 binary, i.e. the installed IPA predates the donor port.
- **Root cause (two layers):** (1) the tested IPA did not contain the ported silent-aim writer; (2) in the ported code the worker computed the direction once per outer loop and reused it for a 64-write fire burst, so a moving target was aimed at a stale point. Toggling Silent Aim off also left `gSilentHasData`/`gSilentAimPtr` alive until the next tick.
- **Fix:** `Core/FeatureController.mm` — donor-style writer thread, `SilentComputeDir()` re-evaluated before every burst write, `SilentStop()` on the off transition, and `FeatureSilentAimEnabled()` for the ESP tick to fall back to the nearest live enemy when Aimbot is off. `drawing_view/esp.mm` passes the real `targetPawn` into `FeatureTick`.
- **Status:** FIXED-UNVERIFIED — needs the fix23 IPA installed on the 16.6 device.
- **Lesson:** "Silent does nothing" is often a stale binary; always confirm the log contains the new feature's first-line tag before diagnosing the feature.


### BUG-031 — ESP Configuration top-right button appeared dead (2026-12-07) — FIXED-UNVERIFIED
- **Manifests:** in Settings → ESP Configuration, tapping the three-line `slider.horizontal.3` button produces no visible menu and no log line on the tested build.
- **Evidence:** the button action's first statement is `log_user("[MENU] button tapped…")`; none of the four 2026-12-06/07 chain logs contain `[MENU]`. The tested IPA predates fix19's handler logging, and the local menu only built a small floating ⊕ trigger (panel hidden), so even a successful init looked like "nothing happened".
- **Root cause:** no visible feedback path; the nav button and the local menu panel were not connected.
- **Fix:** `SettingsViewController.m` — the handler now calls `esp_menu_local_show_panel()` after a successful local init, and a new "Open ESP Menu" action row invokes the same handler. `ESP/ESPMenuLocal.m` exports `esp_menu_local_show_panel()`.
- **Status:** FIXED-UNVERIFIED — fix23 IPA.
- **Lesson:** a menu button must open a visible panel on the first tap; a floating trigger alone is not feedback.


### BUG-032 — extmod counters never zeroed on 15/16/17/18 (2026-12-06 23:31/00:17 logs) — FIXED-UNVERIFIED
- **Manifests:** `[extmod] self counters still zero; deferring offset discovery` printed twice per write, thousands of times; no `[extmod] zeroed task=…` line.
- **Evidence:** `chain-20261206-232827.log` lines 1714-1748 and `chain-20261207-000741.log` lines 1738-1772.
- **Root cause:** the old resolver gave up permanently (`state=2`) after three pre-sandbox spawn failures, and the band fallback guessed `can_transfer - 0x50`, which is not constant across xnu releases. A failed attempt before the sandbox opened therefore disabled zeroing for the whole session.
- **Fix:** `kexploit/kutils.m` — only the device-proven 20G75 offset is pinned; all other bands resolve from the self `TASK_EXTMOD_INFO` counters. Failed attempts now retry after a 5 s cooldown instead of latching `state=2`; `task_self()` falls back to `proc_self()` so 15/16 allproc recovery works; spawn tries `/usr/bin/true`, then `/bin/sh -c 'exit 0'`, then `fork`.
- **Status:** FIXED-UNVERIFIED — fix23 IPA; the log must show `[extmod] resolved …` or `[extmod] zeroed task=…`.
- **Lesson:** never latch a runtime-discovery failure permanently; the sandbox state changes during activation.

**BUG-030 follow-up (fix23b, 2026-12-07):** a diff against the donor
`sources/silent.mm` found four parity gaps beyond the writer thread:
unnormalized `RayDirection` (`kNormalizeDir=false`), the 45° anti-flag
(`cos < 0.7071` → skip write), 50/50 PhysX+bone velocity fusion used for both
prediction and lead, and `ResolveAimBone` head-center/neck/chest selection.
All four are ported; `GameOffsets.h` now carries `PlayerNeckNode 0x6A8` and
`PlayerChestNode 0x6B0`.

## BUG-033 — local ESP menu logs "running" but nothing appears (16.6, fix23b)

**Manifest.** `chain-20261207-010658.log`: tap on the top-right ESP
Configuration button logs `[MENU] routing: LOCAL menu`, `[ESPMenuLocal] window
built`, `rows built`, `running — trigger + panel visible`, and
`[MENU] initialize returned 0`; the user sees no menu at all. A second tap
reports `state=2` and stops it, so the window object exists.

**Evidence.** The app has `SceneDelegate` (scene-based lifecycle). The local
menu created `[[UIWindow alloc] initWithFrame:...]` and called
`makeKeyAndVisible` without assigning `windowScene`. On iOS 13+ a manually
created window in a scene-based app is not attached to any `UIWindowScene`,
so it is built, kept alive, and reports `hidden=NO`, but never reaches the
screen. The `running — trigger + panel visible` message was printed before
`esp_menu_local_show_panel`, so it only proved the objects existed.

**Root cause.** Missing `window.windowScene` and no root view controller for
the manually created window.

**Fix (fix23c).** Attach the window to the foreground-active `UIWindowScene`,
give it a transparent `rootViewController`, add the trigger/panel to
`root.view`, and log `window/scene/panel/hidden/frame` from
`esp_menu_local_show_panel` so the next run proves visibility.

**Status.** FIXED-UNVERIFIED (needs the 16.6 device run).

**Lesson.** In a scene-based app, every manually created `UIWindow` must be
assigned to a connected `UIWindowScene` before `makeKeyAndVisible`; otherwise
it is invisible with no exception and no error code.

## BUG-034 — local ESP menu swallowed every touch (2026-12-07)

**Manifest:** after enabling the local menu on 16.6 the panel was visible only
inside BlackSword, and every touch outside the panel was dead — the app could
not switch tabs or leave the menu.

**Evidence:** fix23d device report; `ESPMenuLocal` built a full-screen
`UIWindow` whose root view was a plain transparent `UIView`.

**Root cause:** a transparent `UIView` still hit-tests as itself, so the
full-screen window consumed every touch. And a plain `UIWindow` is confined to
the app process, so it can never draw over Free Fire.

**Fix (fix23e):** root view is now `ESPMenuPassthroughView` (`hitTest` returns
nil for itself); the window is an `ESPMenuHUDWindow` with the donor
`HUDMainWindow` private overrides (`_isSystemWindow`, secure context) and is
registered with `SBSAccessibilityWindowHostingController` at
`windowLevel=10000010`. If the hosting class is unavailable the local window is
kept as a fallback.

**Status:** FIXED-UNVERIFIED (needs a device run).

**Lesson:** a transparent full-screen window is still a touch shield. Always
use a passthrough hit-test and the donor HUD window recipe for over-game UI.

## BUG-034 — local menu window owns every touch (fix23g)
**Manifest:** after opening the ESP Configuration menu on iOS 16.6, all taps
in BlackSword stop working; closing the panel leaves the trigger circle and
the app is still frozen.
**Evidence:** `ESPMenuLocal` built a full-screen `UIWindow` (`UIScreen.bounds`)
with a transparent passthrough root view. The passthrough `hitTest` returned
nil for the root, but the window itself was a `HUDMainWindow`
(`_isSystemWindow=YES`) and still owned the whole screen at the window-server
level, so touches never reached the app.
**Root cause:** a system-level full-screen window captures touches before the
view hit-test can decline them.
**Fix (fix23g):** the window frame is only the trigger rect (48x48) when the
panel is closed and only the panel rect when it is open. Dragging moves the
window frame. No full-screen window remains, so the app is always touchable
outside the visible control.
**Status:** FIXED-UNVERIFIED (device retest pending).
**Lesson:** for a floating local control, size the window to the control, not
to the screen; a passthrough root view cannot undo a system window's capture.

## BUG-035 — silent aim writes land but the shot still misses (fix23d/fix23f/fix23g)
**Manifest:** `[SILENT] write ... dir=(...) cur=(...) ok=1` every second, but
Free Fire shots do not hit.
**Evidence:** the fix23d log shows `cur == dir` on the next tick, so the write
reaches the page our read mapping sees; extmod is zeroed for self and target;
transport is `kernel-rw`. The donor `silent.mm` was compared line by line:
4-iteration lead, `kYBias=0.03`, `kBulletSpeed=700`, `kHitLag=0.02`, 45-degree
anti-flag, unnormalized ray, primary aim-info only, HP/LOS/match guards.
**Root cause (remaining):** either the game consumes a different field than
`HitInfo+0x40` (e.g. `Player+AimRotation`) or the server rejects the ray
(dead target, cover, or anti-cheat). The donor port itself is faithful.
**Fix (fix23g):** added the donor's corpse and 350 ms LOS gates and the
donor-style target scoring; `aimQ` diagnostics already log the player's real
aim quaternion next to our direction.
**Status:** OPEN — waiting for a fix23g log with `[SILENT] aimQ=...` and a
hit/miss report. If `aimQ` forward matches `dir` and shots still miss, the
game is not consuming `HitInfo+0x40` on this build.
**Lesson:** `cur == dir` only proves our read mapping is coherent; it does not
prove the game's thread consumes the field. Compare the player's real aim
quaternion and the donor's guards before changing the transport.

## BUG-036 — anti-cheat process-name exposure (fix23g)
**Manifest:** Free Fire detects/kicks the session even with extmod zeroed.
**Evidence:** the original `External-iOS-App` first state used `nsftr` /
`gh.notsofter`; the unified build exposes `BlackSword` /
`com.blacksword.esp` in the process list and bundle path.
**Root cause:** extmod is only one detection vector; the game enumerates
`p_comm` / bundle identifiers.
**Fix (fix23g):** after the provider is ready, `p_comm` is rewritten to
`nsftr` in the kernel (`kutils_set_proc_name`) and `[stealth]` logs print
self/target pid/name/p_flag/task. The UI brand stays BlackSword.
**Status:** FIXED-UNVERIFIED (needs a device run; if detection persists, dump
the game's log/network report and compare `[stealth]` output).
**Lesson:** stealth is layered: transport (extmod), name (`p_comm`), bundle
path, overlay visibility, and behavior. Fix them one at a time and log each.

## BUG-035 — Silent log was from a pre-fix23h build; menu level 2100 (2026-12-07)

**Manifest:** `chain-20261207-023647.log` shows `[extmod] self-counter bump
attempt 1 failed` / `using band offset` / `zeroed task=...` but none of the
fix23g verbose lines (`[extmod] resolve state=`, `before=`, `after=`), no
`[stealth]` identity block, and no `[HITINFO]` dump. The menu line is
`[ESPMenuLocal] SBSAccessibility hosting registered context=... level=2100`.

**Root cause:** the device was still running fix23e (or older). The missing
fix23g/fix23h diagnostics prove the binary predates them, so the silent and
menu observations do not test the current code.

**Independent finding:** even in the current code the hosting level was
`UIWindowLevelAlert + 100` = 2100, not the donor's `kHUDLevel` 10000010. A
2100-level window sits below the game/SpringBoard HUD, so the menu stays
inside the app even when `SBSAccessibility` registration succeeds.

**Fix:** fix23i sets the window and hosting level to 10000010. Silent writes
now try the donor `processor_set_tasks` task port first (mach_vm_write
resolves COW/shadow objects) and fall back to kernel-rw; the log prints
`via=taskport|krw`.

**Status:** FIXED-UNVERIFIED (needs a fix23i device log).

**Lesson:** before diagnosing a device log, grep for the newest diagnostic
strings. A log without them is not evidence about the new build.

## BUG-036 — silent writes the wrong HitInfo / unnormalized ray (2026-12-07)

**Manifest:** `[SILENT] write ... cur=(0.67,-0.04,0.74) ok=1` — the game's
`+0x40` is a **unit** vector and changes every frame, while our write is an
unnormalized `aim - start` and `writes` reaches 57k in 40 s with `fire=1`
always.

**Evidence:** Minhduchehe `esp.mm` silent (FF): `kHitObjectInfo` 0xDC8 /
`kHitObjectInfoAlt` 0xDD0, origin `+0x4C`, direction `+0x40`, **normalized**,
2 writes per iteration, primary only. The Good donor uses 0xE50/0xE58; the
log resolves 0xE50, which may be the camera HitInfo, not the fire ray.

**Fix:** fix23j probes 0xDC8/0xDD0/0xE50/0xE58, picks the first with a live
`+0x4C` origin, normalizes the direction before writing, and drops the burst
to 4/2 (32 spam polluted non-fire paths).

**Status:** FIXED-UNVERIFIED (needs a fix23j device log).

**Lesson:** `cur == dir` only proves the page is shared. Check that the
written value is a **unit** ray and that the chosen pointer has a live
game-filled origin; the camera HitInfo and the fire HitInfo are different
objects with the same field layout.

## BUG-037 — brief respring after opening FreeFire (2026-12-07 03:12)

**Manifest:** two quick resprings right after the external app starts and
FreeFire opens. `.ips`: `BlackSword-031136` / `-031215` = `EXC_BAD_ACCESS`
at `0x1` in `early_kread` ← `kreadbuf` ← `FeatureTick`; `BlackSword-031211`
= `SIGBUS` instruction abort in `cofi_extmod_resolve` (spawned child);
`SpringBoard-031215` = `EXC_BAD_ACCESS SIGBUS` `PC alignment` at `0x401`
in a `thread_start` thread (the RemoteCall synthetic thread).

**Root cause chain:**
1. `SilentDumpHitInfo` called `kreadbuf(info, ...)` with `info` = a **game
   (user-space) pointer** `0x147dbcd20`. `kreadbuf` expects a kernel VA;
   `early_kread` saw an invalid kaddr and executed its intentional
   `*(int*)1 = 0`. That is the `0x1` crash, and it happened on the first
   silent tick.
2. `cofi_extmod_bump_self` spawned a helper (`/usr/bin/true` or `fork`) to
   populate the self counters. The child (pid 3367) resumed our activation
   path and died with an instruction abort at `0x104fe4a44`.
3. When the app died, SpringBoard still hosted its `CALayerHost` context and
   the RemoteCall synthetic thread. The dangling host/thread crashed
   SpringBoard (`PC alignment 0x401`), which is the visible respring.

**Fix (fix23k):**
- `SilentDumpHitInfo` uses the provider `_read()` (game VA), never `kreadbuf`.
- the extmod spawn bump is removed (band offset `0x438` is used; counters are
  already zero);
- `esp_draw_overlay_unregister_springboard()` calls
  `unregisterWindowWithContextID:` and `destroy_remote_call()` on stop and
  `applicationWillTerminate`;
- the `processor_set_tasks` / `mach_vm_write` fallback is removed — kernel-rw
  only, as required.

**Status:** FIXED-UNVERIFIED (needs a fix23k run with no `.ips`).

**Lesson:** `kreadbuf` is a **kernel** read; game pointers must go through the
provider. A user-space pointer passed to `kreadbuf` is an instant `0x1`
crash. And a hosted SpringBoard layer must be unregistered before the app
dies, or SpringBoard follows it down.

## BUG-038 — silent never fires: no target, empty ESP roster (2026-12-07 03:34)

**Manifest:** `chain-20261207-033408.log`. `[SILENT] preference ON` at
03:34:15, but every silent tick logged `[SILENT] skip: local=0x133e0f000
target=0x0 knocked=0 rendered=0`. The ESP itself logged `tick=1..150
packet=OK count=0`, then `tick=1650 packet=FAIL count=0 failures=3`. No
`[SILENT] aiming info resolved`, no `[SILENT] write`.

**Root cause:** silent target selection lived **after** the ESP projection
pass. `buildDrawPacket` early-returns with `FeatureTick(localPlayer, 0)` when
`snapshot.enemyCount == 0` or when `FindCameraProjection` fails. Both
happened (empty roster + FAIL), so `FeatureTick` always received `target=0`
and its first guard (`targetPawn == 0` → skip) fired. Silent was enabled the
whole time; it simply never got a pawn.

**Fix (fix23l):**
- `ESPDataCollector` gained `collectFrame:ignoreVisibility:` — a roster pass
  that bypasses the model/PVS gate. Its entity-track cache is saved and
  restored so the drawing pass never learns that a hidden player is visible.
- When silent is on and the visible roster is empty, `buildDrawPacket` runs
  the raw pass and `SelectSilentTargetRaw` picks the closest live enemy by
  distance. Projection failure uses the same raw target.
- Roster diagnostics every 2 s: `[ESP] roster enemies=%d players=%lu
  status=...` — the collector's `statusMessage` (`VIS A50 R/U ...`) now
  appears in the chain log.
- extmod `before/after` lines print only when a counter was nonzero or every
  200 calls; the previous 20-line/s flood buried the silent lines.

**Status:** FIXED-UNVERIFIED (needs a **match** run; the 03:34 log looks like
the lobby — zero enemies and a failed camera projection).

**Lesson:** a silent-aim path must never depend on the ESP draw/projection
pipeline. Target selection needs its own roster path and must survive an empty
visible roster.

## BUG-039 — ESP/aim dead on 20G75: every actor rejected by model/PVS (2026-12-07 03:46)

**Manifest:** `chain-20261207-034631.log`. `[ESP] roster enemies=0 players=0
status=Waiting for player positions [VIS A50 R5/U0 V0xFFFFFFFB I1 M0]` for the
whole session; `count=0` on every tick. Speed/teleport/backjump worked.

**Root cause:** the collector's model/PVS gate read `0xFFFFFFFB` for every
actor and rejected all 5 (the lobby roster). The strict gate is correct for
drawing, but on 20G75 the field is not a reliable visibility bit — the same
value appears for visible and hidden actors. With the whole roster rejected,
ESP and aim had nothing to draw/steer, while the local-player features
(speed/teleport) do not need the roster and kept working.

**Fix (fix23m):**
- If the strict pass yields zero players, `buildDrawPacket` re-runs the
  collector with `ignoreVisibility:YES` and uses that snapshot for ESP and
  aim. The track cache is saved/restored, so the strict pass is unchanged.
- The raw admission gate no longer requires two visible frames when
  `ignoreVisibility` is set (the restore would otherwise reset the counter
  every frame and admit nobody).
- Stream tile shows `Waiting` instead of `Retrying` while the roster is empty.

**Status:** FIXED-UNVERIFIED (needs a **match** run — the 03:46 log is the
lobby, 5 actors).

**Lesson:** never let a single model/PVS field decide the whole roster on a
build where that field is unverified. Fall back to a visibility-bypassed
roster for the features that do not draw.

## BUG-040 — zero dictionary entries on 20G75 (2026-12-07 09:24)

**Manifest:** `chain-20261207-092418.log`. Every roster line was
`status=Waiting for player positions` **without** the `[VIS ...]` tag, i.e.
`visibilityRejectedCount == 0` and `visibilityUnknownCount == 0`: the
dictionary loop never reached the visibility block for a single entry.
`local=0x14a58d000`, module base and match object were valid.

**Root cause (open):** either the match dictionary is empty (`n=0`, lobby or
still loading) or every entry is dropped earlier — hash, pawn, class, team,
short-id or lifecycle gate. The old status did not say which.

**Fix (fix23n):** the status now carries the full gate census:
`[D n=<count> cap=<capacity> h=<hash> p=<pawn> c=<class> t=<team> i=<id>
lc=<lifecycle> kn=<knock> av=<avatar>]`. Also fixed the provider init zero
(the fix23m anchor matched a `printf` that the file does not contain — the
line is `log_user`), and `FeatureTick` prints
`[extmod] FreeFire counters=[...]` every 2 s even with no writes.

**Status:** OPEN — needs the fix23n `[D ...]` line from a **match**.

**Lesson:** a status message must name the gate that rejected the entry, not
just "waiting".

## BUG-041 — silent writes land but shots miss: wrong HitInfo block (2026-12-07 09:48)

**Manifest:** `chain-20261207-094822.log`. Silent resolved a target and wrote:
`[SILENT] write info=0x14d1f0b40 dir=(-0.65,0.10,-0.75) cur=(-0.64,0.17,-0.75)
ok=1 via=krw` — the value changed, but hits missed.

**Root cause:** the `[HITINFO]` dump shows the aim object contains **two**
HitInfo blocks 0xA0 apart. The block at +0x00 (where we wrote) is the visual
mirror; the block at +0xA0 holds the player's real ray
`(-0.99,0.14,-0.08)` and is what the shot consumes. We only rewrote the
mirror.

**Fix (fix23o):** `SilentWriteDir` now writes the mirrored block at
`aimingInfo+0xA0` too, validated by matching start positions (<5 m). The
mirror write bypasses the 45-degree donor gate — its pre-write direction is
the player's real view, so the gate would reject every target behind the
camera.

**Status:** FIXED-UNVERIFIED.

**Lesson:** when a dump shows a repeated struct, treat the repeat as a
candidate consumer, not padding.

## BUG-042 — ghost ESP for unstreamed UMA actors (2026-12-07 09:48)

**Manifest:** same log, `count=4` with boxes floating in the air for actors
the game had not streamed a UMA model for.

**Root cause:** the strict model/PVS gate was bypassed by the fix23m raw
fallback, and `TryGetPlayerModelVisibility` also returns visible for actors
whose avatar is not loaded. Root/head transforms stay valid, so the boxes
project into the air.

**Fix (fix23o):** the draw loop requires `IsPlayerAvatarRendered(pawn)` (the
proven `AvatarManager(0x770) -> UmaAvatar(0x138) -> IsVisible(0x101)` chain)
unless `renew.espHideUnloaded` is turned off. Aim/silent keep their own
rendered-LOS logic.

**Status:** FIXED-UNVERIFIED.

**Lesson:** PVS visibility and UMA streaming are different signals; drawing
needs the streamed-avatar gate.

## BUG-043 — silent died completely after the +0xA0 mirror write (2026-12-07 09:50)

**Manifest:** user report after fix23o: silent no longer moves even visually.

**Root cause:** `SilentForceWrite` already writes the second block through
`PlayerLastAimInfo`/`PlayerLastAimInfoAlt` (`0x14d1f0be0` = base + 0xA0 in the
09:48 log). fix23o added a second forced write to the same block; the double
write per burst clobbered the real ray and the game reset the aim state.

**Fix (fix23p):** removed the mirror write entirely. Silent returns to the
fix23n behaviour: one write per resolved pointer, `ok=1 via=krw`.

**Status:** FIXED-UNVERIFIED (silent still needs the separate-object work —
see BUG-041).

**Lesson:** the log already showed both pointers being written; adding a
"mirror" without checking the resolved pointer set was redundant and harmful.

## BUG-044 — ESP stutter after fix23l (2026-12-07 09:50)

**Manifest:** user report: ESP became much worse/stuttery after the
visibility-bypass work.

**Root cause:** `collectFrame:ignoreVisibility:` copied the entire
`_entityTracks` array (kEntityTrackCapacity entries, tens of KB) onto the
stack and back **on every collect**, including the normal drawing pass. That
ran twice per frame once the raw fallback was added.

**Fix (fix23p):** the copy happens only for the bypass pass; the normal path
calls `collectFrameInternal:` directly. The raw fallback is throttled to every
6th frame and reuses the last raw snapshot.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a defensive save/restore on a hot path is a latency bug; scope it
to the pass that mutates state.

## Extmod zeroing and detection (2026-12-07)

`TASK_EXTMOD_INFO` counters are monotonic. A game that samples them at
startup and later sees a **decrease** has direct evidence of tampering, even
if the absolute values are zero. Zeroing was needed when we used
`task_for_pid`/`vm_read`/`vm_write`; those paths are gone (kernel-rw only), so
the counters stay zero naturally. Zeroing is now **disabled by default**
(`gExtmodZeroEnabled = false` in `kutils.m`); the log prints
`[extmod] FreeFire before=[...] after=[...] (zeroing disabled)` every 2 s.
Re-enable only if a legacy task-port path is reintroduced.

## BUG-045 — silent normalized RayDirection; donor writes it unnormalized (2026-12-07 10:18)

**Manifest:** `chain-20261207-101819.log`. `[SILENT] write ... dir=(-0.48,-0.03,0.88)`
— unit length, while `cur` was `(4.97,-2.37,16.76)` and the computed aim
vector was `(-82.74,-3.00,60.88)`. Shots scattered.

**Root cause:** `FeatureTick` normalized the silent direction before writing.
The donor `sources/silent.mm` explicitly keeps `kNormalizeDir=false`: the
engine uses the vector **length** for the spread cone, so a unit vector
changes the ballistics. It also keeps `kWriteAltAimInfo=false`, while we were
writing the auxiliary aim-info object too.

**Fix (fix23q):** removed the normalization and the alt aim-info write.
Silent now writes the unnormalized vector to the primary `LastAimInfo` only,
matching the donor.

**Status:** FIXED-UNVERIFIED.

**Lesson:** port the donor's write semantics, not just its offsets.

## BUG-046 — UmaAvatar.IsVisible false for a real visible enemy (2026-12-07 10:18)

**Manifest:** same log. `[SILENT] skip ... rendered=0` for a target the user
could see and damage, and that enemy was the only one drawn without a
skeleton.

**Root cause:** `IsPlayerAvatarRendered` reads `UmaAvatar.IsVisible (0x101)`,
which returned false for that enemy. The ghost filter and the silent LOS
guard both trusted it, so the enemy lost its skeleton and silent refused to
aim at it.

**Fix (fix23q):** both gates now accept a valid UMA skeleton
(`umaBoneData`/`umaBoneValid` with at least one valid bone). Ghosts have no
bones; a streamed enemy has them even when `IsVisible` reads false.

**Status:** FIXED-UNVERIFIED.

**Lesson:** `IsVisible` is a per-frame render flag, not a "model is loaded"
flag. Bone availability is the stable signal.

## BUG-047 — silent never matched the donor: wrong object, wrong semantics (2026-12-07 10:30)

**Manifest:** repeated user reports that silent did nothing; every log showed
`ok=1 via=krw` writes, yet no hits.

**Root cause chain:**
1. `TickSilentAim` probed four aim-info candidates and preferred
   `HitObjectInfo` (0xDC8) whenever it had a live origin. The donor writes
   `LastAimInfo` (0xE50) only.
2. The direction was normalized before the write; the donor keeps
   `kNormalizeDir=false` because the engine uses the vector length for the
   spread cone.
3. We wrote the auxiliary aim-info object; the donor keeps
   `kWriteAltAimInfo=false`.
4. No PhysX velocity was read, so moving targets had zero lead.

**Fix (fix23r):** the Good donor's `sources/silent.mm` was ported as-is into
`Cofi/Core/SilentAimDonor.mm` (`SilentAimDonorRun`/`SilentAimDonorReset`).
`TickSilentAim` now only calls it. The port keeps: unnormalized ray,
4-iteration lead with PhysX + bone velocity fuse, primary LastAimInfo only,
45-degree anti-flag, 64-write fire window, worker thread, match generation.

**Status:** FIXED-UNVERIFIED.

**Lesson:** port the donor implementation, not an interpretation of it.

## BUG-048 — raw-roster fallback doubled collection cost (2026-12-07 10:30)

**Manifest:** ESP stutter after fix23m.

**Root cause:** when the strict roster was momentarily empty the fallback ran
a full second collection pass (dictionary walk, bones, reads) every 6 frames
on top of the normal pass.

**Fix (fix23r):** removed the raw-roster fallback entirely. The strict roster
is authoritative in match; the lobby does not need ESP.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a fallback that duplicates the whole pipeline is a latency
multiplier; prefer a cheaper signal or none.

## BUG-049 — SpringBoard SIGBUS at 0x401 after EXC_GUARD hijack on 16.6 (2026-12-07 10:51)

**Manifest:** `SpringBoard-2026-12-07-105147.ips`, bug_type 309, EXC_BAD_ACCESS
SIGBUS, faulting PC 0x401 in an unknown image (`base 0, size 0`), `byProc: exc
handler`. The chain log shows `[RemoteCall] EXC_GUARD injected on 2 thread(s)`
on SpringBoard 80 seconds earlier.

**Root cause:** Step 3 (the 18.4+-era dummy-thread EXC_GUARD hijack) was still
executed on iOS 16.6 where the provider never uses the channel. A corrupted
thread state jumps to a bogus PC (0x401).

**Fix (fix23t):** Step 3 is skipped entirely on `gBlackSwordIOSBelow17`; the
direct kernel-r/w attach path does not need it.

**Status:** FIXED-UNVERIFIED.

**Lesson:** "non-fatal" is not enough — an unneeded kernel hijack must not run
at all on versions where it is unproven.

## BUG-050 — donor silent wrote nothing: 0xE50 is not this build's offset (2026-12-07 10:50)

**Manifest:** `chain-20261207-105023.log`: every
`[SILENT] donor ... writes=0 fails=NNN` — `ForceWrite` had no target object.

**Root cause:** the donor's `kLastAimInfoOffset = 0xE50` comes from its own
FreeFire build. On this 20G75 build both `0xE50` and `0xE58` read as invalid,
so `g_aimPtr` stayed 0 and the write was skipped.

**Fix (fix23t):** `ResolveAimInfo` probes the four known candidates
(`HitObjectInfo 0xDC8`, `HitObjectInfoAlt 0xDD0`, `LastAimInfo 0xE50`,
`LastAimInfoAlt 0xE58`), picks the first with a live `+0x4C` start, caches it,
and logs `[SILENT] info resolved off=... ptr=...`. The donor write logic is
untouched.

**Status:** FIXED-UNVERIFIED (offset identity will be confirmed by the next log).

**Lesson:** donor offsets are build-specific; resolve empirically and log the
chosen offset.

## BUG-051 — silent wrote nothing: Aim write domain never armed (2026-12-07 11:26)

**Manifest:** `chain-20261207-112615.log`: `[SILENT] info resolved off=0xe50
ptr=0x14992f280` (offset was right) but `writes=0 fails=1952`.

**Root cause:** the donor port wrote through `RemoteWriteDomain::Aim`.
`FeatureSyncPreferences` only arms the `Feature` domain, so every write
returned false.

**Fix (fix23u):** donor silent writes through `RemoteWriteDomain::Feature`,
which is armed whenever any write feature (including silent) is enabled.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a write domain that is never armed looks exactly like a wrong
offset — log the write return, not only the resolved pointer.

## BUG-052 — ghost gate hid the whole ESP when skeleton collection was off (2026-12-07 11:26)

**Manifest:** `chain-20261207-112615.log`: roster 3–9 players, `packet=OK
count=0` on every tick; no boxes and no FOV.

**Root cause:** the fix23q ghost filter required `umaBoneData`, but the
collector only fills it when `collectUMA` (skeleton) is enabled. With
skeleton off every player failed the gate.

**Fix (fix23u):** removed the loaded/ghost gate from the draw loop; ESP draws
the strict roster again.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a filter that depends on an optional collector output must be
disabled when that output is off.

## Extmod zeroing removed (2026-12-07)

The original DSWUnity Z drop has no `TASK_EXTMOD_INFO` zeroing; fix23k added
it. It is now deleted: `cofi_extmod_zero_for_task` is read-only and only logs
the counters. Counters stay zero naturally because the write path is kernel
r/w (no task port, no vm_read/vm_write). A decrease would be visible to the
game as tampering.

## BUG-053 — silent redirected only a fraction of bullets (2026-12-07 12:17)

**Manifest:** `chain-20261207-121727.log`: `writes` climbed (3776, 7488) but
the user saw only a small share of bullets redirect.

**Root cause:** the offset probe returned `0xE58` (Alt) whenever that slot had
a live start, so part of every burst went to an object the engine never reads
for the shot. The donor writes the primary `0xE50` only
(`kWriteAltAimInfo=false`). The fire loop also broke out after 16 iterations
once the window estimate had passed.

**Fix (fix23v):** `ResolveAimInfo` returns `localPawn + 0xE50` only, logs it
once, and never probes Alt; the early break is removed so the full 64-write
burst runs.

**Status:** FIXED-UNVERIFIED.

**Lesson:** probing "any slot with a live start" is not the donor's behaviour;
a wrong slot silently eats part of every burst.

## BUG-054 — ESP and FOV vanished after a projection miss (2026-12-07 12:17)

**Manifest:** `chain-20261207-121727.log`: `packet=OK count=2` early, then
`packet=FAIL` on every tick from 12:17:47; overlay cleared.

**Root cause:** `FindCameraProjection` failed (camera source change / spectate)
and `buildDrawPacket` returned NO. After five consecutive failures the worker
pushed an empty packet, which hides both boxes and the FOV circle.

**Fix (fix23v):** keep the last good projection for up to 3 s in the same
match and reuse it instead of dropping the packet.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a transient projection miss must degrade to a stale projection,
not to an empty overlay.

## BUG-055 — ESP packet had players but nothing was on screen (2026-12-07 12:39)

**Manifest:** `chain-20261207-123928.log`: `packet=OK count=4` with roster 4,
`[ESPOverlay] SpringBoard channel unavailable — running local overlay only`.

**Root cause:** fix23t skipped Step 3 on pre-17. Without the SpringBoard
channel the overlay is a local `HUDMainWindow` inside Cofi, which cannot
appear above Free Fire. The packet was built correctly; it was simply not
hosted in the game's process space.

**Fix (fix23w):** Step 3 runs again on pre-17 and stays non-fatal: a failed
hijack keeps the direct kernel-r/w attach, a successful one hosts the overlay.

**Status:** FIXED-UNVERIFIED (also re-opens BUG-049: the hijack can still
corrupt SpringBoard; the proper fix is the lara 16.x RemoteCall port).

**Lesson:** "packet built" is not "pixels drawn" — check who hosts the
overlay before touching the collector.

## BUG-056 — detection persisted with extmod zeroed: the tested client itself is a TrollFools mod (2026-12-07)

**Manifest:** the tester reported Free Fire still detects/kicks the session
even with extmod counters zeroed (fix23k–fix23u), asking whether another
stealth mechanism is needed.

**Evidence (user-provided `FreeFire.app`, version 1.132.1 /
`com.dts.freefireth`):** the installed client is **not** the unmodified App
Store build. Inside `FreeFire.app/Frameworks/`:
- `CydiaSubstrate.framework` with a `.troll-fools` marker file (TrollFools
  injection);
- `RESET GUEST FFTH.dylib` (author string `@FAKHERDDIN5`) — a UI mod whose
  button calls `GarenaMSDKBind` → `ResetGuest` (guest-reset ban-evasion; a
  known, publicly acknowledged exploit);
- `DataDomeSDK.framework/DataDomeSDK` (335,027 B, Dec 7) replaced; the
  original build sits next to it as `DataDomeSDK.troll-fools.bak`
  (319,696 B, Sep 7);
- the bundle is re-signed with ldid (TrollFools), so the Apple code signature
  is broken.

Injected dylibs load **into the game process**, so the game can enumerate them
trivially with `_dyld_image_count()` / `_dyld_get_image_name()` (both symbols
are present in the UnityFramework binary) and see `CydiaSubstrate` + the FFTH
mod, plus fail its own `SecStaticCode` validity check. Free Fire's client-side
anti-cheat was located in the IL2CPP metadata (`global-metadata.dat`):
`ffantihack.AntihackSDKManager`, `OneSDKTss.cs` (a "Tss"-family security SDK:
`TssSdt*` data types), `NeedffantihackEmulatorCheck`, and server messages
`Proto_EMULATORCHECK_NTF`, `EmulatorCheckPlayersNtf`,
`ErrCode_EMULATORCHECKFAILED`. Web research (public ban-wave/detection
write-ups) confirms the model: hybrid client integrity + server-side
behavioural/statistical analysis + ban waves; client scans for modified
binaries, injected libraries and hook signatures.

**Root cause:** extmod was never the leak under the current transport
(kernel-rw, no task port → the game's own counters never move; the fix23u
removal of zeroing is correct and must stay). The detection surface is the
modified game client itself — injected substrate + guest-reset dylib + broken
signature + replaced DataDomeSDK — plus server-side behavioural analysis of
silent-aim angles that no client-side stealth can influence.

**Fix:** test on an **unmodified App Store Free Fire client** (the external
approach injects nothing into the game — that is the entire point of
BlackSword). Do not re-add extmod zeroing (a counter decrease is itself
anomalous). For behaviour, keep the 45° anti-flag (fix23b) and prefer small
corrections; the server sees the resulting hit geometry regardless of how the
ray was written.

**Status:** FIXED-UNVERIFIED (needs a control run on the clean client).

**Lesson:** "detect" first needs a source. Enumerate the actual install
(bundle markers, Frameworks dir, signature state) before adding more stealth
layers to the tool — the leak was next to the game, not in our process.

## BUG-057 — extmod model was wrong from the start; clean-client control protocol (2026-12-07)

**Manifest:** the maintainer reported that extmod zeroing never stopped the
detection and asked whether a different stealth mechanism was needed. The
tested devices were iOS 18.6.2 22G100 (iPhone 14 Pro Max) and iOS 18.3.1
22D72 (iPhone 12). The maintainer clarified that the device tests ran on a
**clean App Store client**; the uploaded `FreeFire.app` was just the bundle
that happened to be on hand ("ignore the extra dylib and Cydia framework").

**Correction to BUG-056:** the modded-bundle evidence still stands for the
uploaded `FreeFire.app` (re-verified independently below), but it no longer
explains the tester's own sessions if those truly ran on a separate clean
install. Both facts are kept; the clean-client question needs the control
run at the end of this entry.

**Independent verification of the uploaded bundle (1.132.1 /
`com.dts.freefireth`):**
- `Frameworks/CydiaSubstrate.framework/.troll-fools` marker present.
- `Frameworks/RESET GUEST FFTH.dylib` (arm64 Mach-O; author string
  `@FAKHERDDIN5.dylib`; strings `GarenaMSDKBind`, `ResetGuest`,
  `Reset Guest Done`).
- `Frameworks/DataDomeSDK.framework/DataDomeSDK` is a patched copy of the
  original (335,027 B vs 319,696 B `DataDomeSDK.troll-fools.bak`): it gained
  an `LC_LOAD_WEAK_DYLIB` (0x80000018) load command pointing at
  `@rpath/RESET GUEST FFTH.dylib` (so the guest-reset dylib is force-loaded
  into the game through DataDomeSDK), and it carries an embedded
  **"TrollStore 2 iPhone Certification Authority"** signature. The whole
  bundle is re-signed (`CodeResources` dated 2026-11-18).
- `UnityFramework` itself is the original Sep 7 build (208,648,544 B) — the
  game code is untouched; only `Frameworks/` and the signature are modded.

**Extmod model correction (why zeroing was always a no-op):**
`vm_extmod_statistics` (xnu-8019 `osfmk/mach/vm_statistics.h` +
`osfmk/kern/extmod_statistics.c`, same struct up to xnu-12377) has **exactly
six** counters: `task_for_pid_count`, `task_for_pid_caller_count`,
`thread_creation_count`, `thread_creation_caller_count`,
`thread_set_state_count`, `thread_set_state_caller_count`. There are **no**
`vm_read_count`, `vm_write_count`, `vm_region_count` or `remap_count`
fields — the table in `docs/IOS_DETECTION.md` that motivated the zeroing
workstream invented them (corrected there with a dated note).
Consequences:
- `mach_vm_read` / `mach_vm_write` on a task port (the fix23i fallback)
  never bumps the target's counters.
- No BlackSword build ever performed `task_for_pid` / `thread_create` /
  `thread_set_state` **on the game task**, so Free Fire's six counters were
  zero the entire time; fix23m–fix23t "zeroed" zeros. (The SpringBoard
  EXC_GUARD hijack bumps SpringBoard's counters, not the game's — and
  SpringBoard is not the anti-cheat's subject.)
- Counters are monotonic: a decrease is itself tamper evidence. fix23u's
  removal of zeroing is correct and must stay.

**What can still see the tool on a clean client (ranked):**
1. Server-side enforcement of earlier flags. Guest accounts/devices that
   previously ran the TrollFools mod (or the guest-reset dylib) are already
   flagged; Garena enforces in waves. A clean client on a flagged
   account/device still gets kicked — that is enforcement of an old flag,
   not a new detection.
2. Behavioral: the server sees the shot geometry silent aim produces
   (accuracy, flick angles, headshot rate). No client-side stealth applies;
   keep the 45° anti-flag and small corrections.
3. Environment enumeration: `sysctl(KERN_PROC_ALL)` shows `nsftr` with
   `P_PLATFORM_BINARY`; installed-app enumeration can list
   `Ds.blacksword.esp` / "BlackSword". Known-weak but real.
   The game's client-side stack (confirmed in `UnityFramework` strings +
   `global-metadata.dat`): `ffantihack` / `AntihackSDKManager` with the Tss
   integration (`C2S_RUDP_SendFFANTIHACKInfo_Req` reports),
   `Proto_EMULATORCHECK_NTF` / `ErrCode_EMULATORCHECKFAILED`, DataDomeSDK,
   AppsFlyer `isJailBroken` / `isDebuggerAttached` flags,
   `DCAppAttestService` (App Attest), classic Cydia/Substrate path probes,
   and `GGP_getFFSecurityInfo`. All of these inspect the game's own
   process; none can observe kernel-rw reads.

**Fix (control protocol — run before any new stealth work):**
1. A device that never had the TrollFools Free Fire mod, with a fresh App
   Store install and a **fresh guest account**.
2. Session A: fix23w with ESP only (silent OFF). Session B: silent ON.
3. Record which session triggers the kick. Session A clean ⇒ the vector is
   in the write/behavior domain; Session A flagged ⇒ environment
   enumeration or a prior account flag — repeat with a second fresh account
   before concluding.
4. Do not re-add extmod zeroing; do not spend more work on counter stealth.

**Status:** OPEN (awaiting the control run).

**Lesson:** the extmod table that drove a ten-release workstream was never
checked against the kernel header it describes. A detection argument must
name the exact struct in the kernel source before any engineering starts.

## BUG-058 — divergence-at-rest from idle silent writes + the early p_comm window (2026-12-07)

**Manifest:** the 13:21 device log (iPhone 12 / 16.6 20G75) shows `[SILENT]
donor target=… writes=125k+ fails=13k fire=1` — and idle rows with `fire=0`
still writing 4/iter. The writer thread was bending the shot ray even between
fire windows, permanently fighting the game's own per-frame ray update.

**Evidence:**
- FeatureController `SilentWorker` pre-fix24: idle limit 4 writes per loop at
  `kSilentBurstIdleSleepUs=1000` — the ray field carried the donor direction
  at rest. Any integrity snapshot comparing HitInfoRayDirection against the
  player view rotation sees a mismatch even when nobody is shooting.
- The same log: FreeFire pid 5315 < BlackSword pid 5326 — the game was
  ALREADY RUNNING when BlackSword launched. During the multi-second exploit
  chain the brand name "BlackSword" was enumerable via sysctl KERN_PROC_ALL
  until the provider renamed it at Step 4.

**Extmod final confirmation:** 3 minutes of ESP + 125k+ silent kernel-rw
writes, `FreeFire counters=[0,0,0,0,0,0]` at every sample. The six-counter
model (BUG-057) holds on-device; nothing to zero, ever.

**p_flag correction (dated note against BUG-057/HISTORY item 3):** the device
log prints `p_flag=0x4004004` for BOTH self and FreeFire. P_PLATFORM_BINARY
(0x4000000) is set on every App Store app — it is NOT an anomaly and cannot
differentiate the tool. `P_TTED` (0x4000) also matches. sysctl-visible kernel
state of the tool matches a normal app exactly once the p_comm rename lands.

**Binary evidence (UnityFramework 1.132.1, disasm + symbol scan):** the game
binary's native import surface has NO process-enumeration imports at all (no
sysctl / sysctlbyname / proc_list* / task_info / dyld_get_image imports
resolve from its symbol table); every sysctl-key string in it belongs to
telemetry (Firebase GDTC `_GDTCORDeviceModel`, Unity plc crash writer,
FIRCLSHost*) and every jailbreak path string to AppsFlyer's classic
isJailBroken list (Cydia/MxTube/RockApp/SBSettings//var/stash/Veency/sshd —
paths that do not exist on a TrollStore device, so the flag reads false).
Process enumeration therefore lives in the obfuscated il2cpp game code
(ffantihack namespace) or server-side — never in the native code we can map.

**Donor audit (33e mizze-kernel-mk211 / ffvn-kernel-tipa):** both are
in-game-injection toolboxes (lara/DarkSword family). Their AntiDetectEngine
layers 8–17 hook readdir/stat/vm_region/dladdr/CC_SHA*/NSURLSession — all
only meaningful when a dylib is INSIDE the game. Their kernel "CSPatch" is a
stub (`find_proc_csflags_addr` returns 0 — never implemented). Transferable
facts only: (a) the game can enumerate its own dyld images (managed strings
dyld_get_image* in metadata) — on a clean client there is nothing foreign to
see; (b) masquerade framework names (CoreSpeechKit/libsubsystem/iOSViet) are
cosmetic. Nothing in them applies to our external kernel-rw architecture.

**Fix (fix24):**
1. fix24a — `kutils_set_proc_name(proc_self(), "nsftr")` at the first moment
   kernel write exists (kexploit_opa334 right after "[OK] Kernel memory r/w
   acquired"), not at provider init. Closes the pre-provider name window.
2. fix24b — divergence-at-rest kill: SilentWorker writes ONLY inside the fire
   window (64-write bursts); on the 1→0 firing transition the captured
   pre-burst game values are written back (`[SILENT] restore targets=N ok=M`).
   The donor direction now exists only inside a burst.

**Status:** fix24a/fix24b FIXED-UNVERIFIED (needs device run). BUG-057 control
protocol (fresh device + fresh guest, ESP-only first, then silent) remains the
deciding experiment — OPEN.

**Lesson:** a stealth tool must not fight the game's own steady-state writes:
any field we mutate at rest is a standing integrity mismatch. Divergence is
only tolerable inside the action window that produces the behavior we want.

## BUG-060 — cpu_resource SIGKILL mid-match → SpringBoard SIGBUS ("brief reboot") (2026-12-08)

**Manifest:** during a live match the screen flashes and SpringBoard relaunches
(user: "краткая перезагрузка"). Device logs: BlackSword killed by the
cpu_resource watchdog (bug_type 206 — 48 s CPU over 55 s wall = 87% average,
limit 80%/60 s); ~8 s later SpringBoard dies with EXC_BAD_ACCESS 0x101 at
0x401 on a raw pthread.

**Evidence:**
- `BlackSword.cpu_resource_fatal-2026-12-08-192356-…ips` (PID 1904, loaded
  slice UUID 310D1E48 = fix24 arm64e): heaviest stack is
  `libsystem_pthread → BlackSword+40776 (__thread_proxy) → +38952
  donor_silent::Worker+0x2b0 → +39572 ForceWrite+0x184 → +40348
  WriteSilentDir+0x2b4 → +31868 phantom_read+0x6c`, thread QoS User
  Interactive, 12/14 samples.
- `chain-20261208-192136-….log`: `[SILENT] donor … writes=+~1900/2s fire=1`
  continuously; no `[SILENT] restore targets=` lines ever appear.
- `SpringBoard-2026-12-08-192347-…ips`: faulting thread 8 is a bare
  `thread_start` frame whose PC equals the fault address 0x401 — a garbage
  function pointer call, consistent with touching a registered SB-hosted
  overlay context after the owning process was SIGKILLed.

**Root cause:** `SilentAimDonor::Worker` ran a 64-round zero-sleep
`ForceWrite` loop inside the fire window and 4 idle writes + `yield` at rest;
`SilentAimDonorRun` added another 32/4 synchronous rounds per ESP tick; QoS
USER_INTERACTIVE amplified scheduling. ~1900 kernel-rw writes/2 s = 87% CPU =
watchdog kill. Secondary: fix24b's restore worker (`FeatureController
SilentWorker`) was DEAD CODE — `SilentStartIfNeeded` has no callers; the live
writer was the donor worker, so the divergence-at-rest rule was never actually
enforced (the donor's 4 idle writes violated it every loop). Tertiary: a
cpu_resource SIGKILL skips Safe Shutdown while the SB-hosted ESP overlay
context is registered; SpringBoard then dereferences the orphaned context
(garbage fn-pointer jump). SB-side cleanup on SIGKILL is impossible — the only
durable mitigation is to not get killed.

**Fix (fix25):**
1. Donor `Worker`: firing burst capped at 6 rounds 8 ms apart (2/25 ms when
   throttled); idle branch writes NOTHING (15 ms sleep) — the game re-claims
   its own ray between fire windows.
2. `SilentAimDonorRun` synchronous bursts: 3 when firing, 0 at rest, 1 when
   throttled.
3. Worker QoS USER_INTERACTIVE → USER_INITIATED.
4. New `Cofi/Core/CpuGuard.{h,mm}`: samples total thread CPU every 5 s, logs
   `[CPUGUARD]`, and exposes `FeatureCpuThrottled()` above 65% (one-core
   basis) so hot loops back off before the 80%/60 s kill.

**Status:** FIXED-UNVERIFIED (needs the device run that previously died at
19:23:39).

**Lesson:** (1) Enforce behavior rules on the LIVE call path — grep the call
graph first; a rule implemented on a dead code path is theater. (2) Any loop
that writes through kernel-rw needs an explicit sleep budget: the watchdog
math (80% of one core over 60 s) leaves ~48 s of CPU per minute for
everything else, and a zero-sleep writer alone can eat all of it.

## BUG-061 — silent worked in one mode only: per-build aim-info slots (2026-12-08)

**Manifest:** the user's device run of fix25: "прошлый сайлент не работал в
других режимах кроме одного". The donor probed only the 4 candidate slots
(0xDC8/0xDD0/0xE50/0xE58); BR resolves `LastAimingInfo` into one of the
*pool-array* slots that depend on the game mode's registered instances.

**Evidence:** the OB55 dump lists nine CGKJLKPMGDJ fields on Player
(0x1CC, 0x1D4, 0x1DC, 0x1E4, 0x1EC, 0x1F4, 0xD40, 0xD48, 0xE58) — verified
against `dump.cs` (Player class) plus `PlayerLastAimInfo/Alt` 0xE50/0xE58.
A single hard-coded slot can never cover BR / ranked / Clash Squad.

**Root cause:** the 4-candidate probe was ported from a donor that played one
mode; our device run only fired in the mode whose pool slot coincided with a
probed candidate.

**Fix (fix26):** `SilentAimDonorRun` resolves the live slot each tick from all
nine dump-verified slots + the 0xE50/0xE58 pair, scoring by `validPtr &&
origin-0x4C is finite && inWorldRange && dir length 0.01..10` (hysteresis:
the winner is kept while it still validates). Slot churn logged once per 5 s.

**Status:** FIXED-UNVERIFIED (needs a device run in ≥2 modes).

**Lesson:** per-mode/pool-dependent offsets are RESOLVED, never assumed: probe
every dump-listed instance of the struct type each tick, score, and switch
with hysteresis.

## BUG-062 — CPUGUARD produced garbage CPU % on iOS 16.6 (2026-12-08)

**Manifest:** expected `[CPUGUARD] cpu=…%`; the device log (fix25 build) had
no sane percentage line — `THREAD_BASIC_INFO` on iOS returns unusable
user/system micro fields (resi/user_time fields arrive as garbage on
this platform), so the one-core-basis math produced ~0%.

**Root cause:** computed `resi*100/interval` instead of using the
platform's real CPU-time fields; the arithmetic never matched the 80%
watchdog basis.

**Fix (fix26):** use `pti.pti_total_user/system` (the thread CPU-time
accumulators that ARE populated on iOS), `cpu% = 100*Σdt/(wall dt*1 core)`.

**Status:** FIXED-UNVERIFIED.

**Lesson:** verify every CPU/energy accounting struct against the platform
that runs it — desktop xnu fields are not populated the same way on device.

## BUG-063 — skeleton drew one limb; lines wandered and followed the device rotation (2026-12-08)

**Manifest:** the user's device run: "у некоторых скелетон отрисовывается
только нога то ли рука; линии рисуются в другом месте и тянутся с поворотом
экрана".

**Root cause (three independent defects):**
1. the per-track UMA bone cache was keyed only by pawn and never invalidated
   on the collect frame the bones were resolved in, so stale transform
   pointers fed valid[] false → one-limb skeletons;
2. the last collected frame's projection matrix was reused for the NEXT
   frame's world→screen transform → lines drawn one frame behind the camera;
3. the overlay canvas angle was applied only at creation — no device-drift
   re-check, so after a mid-game rotation the canvas rotated with the device
   while the projection stayed in the old orientation (lines "stretch with
   rotation").

**Fix (fix26):** bone cache entries store the collect frame and are
re-resolved after 3 frames or when the pawn's avatar transform changes;
projection uses the same frame the bones were collected in; the overlay
re-checks device orientation drift once per second in the main-thread render
path.

**Status:** FIXED-UNVERIFIED (device run pending).

**Lesson:** any per-frame external rendering must bind (bones, projection,
orientation) to the SAME frame token — cross-frame reuse of any of the three
produces exactly this class of glitch.

## BUG-061 — silent aim worked in only one game mode (fix25 device run, 2026-12-08)

**Manifest:** user: "прошлый сайлент не работал в других режимах кроме
одного"; on other modes writes went to a recycled pool object.

**Root cause:** the resolver probed only `PlayerLastAimInfo(0xE50)` /
`Alt(0xE58)`. The OB55 dump lists nine `CGKJLKPMGDJ` aim-info fields on
Player; which one is live depends on the game mode (BR / ranked / Clash
Squad spawn different weapon rigs).

**Fix (fix26):** `PlayerAimInfoSlots` — all nine offsets, probed in order,
first live slot pinned for 3 s (hysteresis), re-probed on miss. Offsets
verified against `dump/ob55/dump.cs` (line 337828+: 0xA0 m_Tmpinfo … 0xE58
DLBKPKGNO).

**Status:** FIXED-UNVERIFIED (needs device run).

**Lesson:** FF ships one Player class but mode-specific weapon rigs — any
single-offset assumption on Player fields must be checked against the full
field list in the dump before shipping.

## BUG-062 — skeleton drew single limbs; lines drifted with rotation (fix25 device run, 2026-12-08)

**Manifest:** user: "у некоторых отрисовывается только нога то ли рука… линии
вообще рисуются где в другом месте и при повороте экрана тянутся с поворотом".

**Root causes:**
1. `UMASkeleton::ReadPositions` cached transform-node pointers once per pawn;
   when the avatar rebuilds (skin change / respawn / LOD swap) the stale
   pointers produce partial or garbage bone sets.
2. The overlay canvas angle was applied only on `orientationDidChange`
   notifications; sensor flips without the UIKit event left the canvas at the
   old angle (projected points keep world-consistency, screen-anchored lines
   drift with rotation).
3. The C++ atomics version of the drift check broke the plain-ObjC
   ESPDrawOverlay.m build (fix26b).

**Fix (fix26/26b):** frame-stamped bone caches with re-resolution; 1 Hz
orientation-drift re-check on the main-thread render path; plain-ObjC statics.

**Status:** FIXED-UNVERIFIED (needs device run).

**Lesson:** cached object graph in a live game must carry the frame it was
built at; never validate a cached pointer against nothing.

## BUG-063 — fix24c behavioral layers broke silent in most modes (2026-12-08)

User device testing: fix25/26 builds — silent aim "не работает" in modes other
than one, while the pre-fix24 semantics (commit 5a9f98a) worked in all modes.

Root cause: three fix24/24c layers on the live silent path:
1. Random suppression windows (30% chance, 15–40 s) — silent does nothing for
   long stretches: indistinguishable from "not working".
2. Gaussian direction noise (σ 0.008/0.006 rad) — visible misses on short
   bursts.
3. Restore-on-firing-end writes back the game ray mid-burst sequences.

`git diff HEAD 5a9f98a -- Cofi/Core/SilentAimDonor.mm` = 0 bytes: the donor
writer itself was already identical; the layers lived only in
FeatureController.mm. The fix46 idle policy (`limit = firing ? 64 : 4`) is the
device-proven reference — 4 light idle rounds per tick, no suppression, no
noise, no restore.

Fix (fix26d): `git show 5a9f98a:Cofi/Core/FeatureController.mm` restored
wholesale. The divergence-at-rest hard rule is superseded by device evidence
for the donor path: the donor's 4-round idle refresh IS the accepted at-rest
behavior. BUG-058's window rule stays in force for any new writer.
Status: FIXED-UNVERIFIED. Lesson: behavioral layers validated only on paper
must not ride along with a bug-fix build — ship one variable at a time.

## BUG-083 — silent aim "only one bullet redirects" (2026-12-08, fix26 build)

**Manifest:** the 18:38 device run — silent fires but at most one bullet in a
burst follows the target, the rest go where the player aimed.

**Evidence:** `git log -S kShotCorrectPercent` points at 8646555 (fix26,
2026-12-08 16:57). That commit added per-shot dice and cut the synchronous
burst:

```
+static constexpr int kShotCorrectPercent = 90;   // 10% of shots not corrected
+static constexpr int kShotHeadPercent    = 65;   // 35% aimed at the body
-const int bursts = FeatureCpuThrottled() ? 1 : (firingNow ? 3 : 0);
+const int bursts = 1;
```

A trigger pull now rolls once: one shot in ten is skipped outright, one in
three goes to the body, and the single burst writes the aim pointer once per
tick. On a burst weapon that reads exactly as "one bullet redirects".

**Root cause:** a behaviour change made for anti-cheat cosmetics, shipped
together with real fixes and never validated on the device on its own.

**Fix (fix29):** `kShotCorrectPercent = kShotHeadPercent = 100` and
`bursts = firingNow ? 3 : 0` — the pre-fix26 behaviour. The dice code stays in
place (both constants are read at the roll site) so it can be dialled down
deliberately later, but the default no longer degrades aim.

**Status:** FIXED-UNVERIFIED — needs a device run on fix29.

**Lesson:** never ship "looks less mechanical" tweaks in the same build as a
fix. The user cannot tell which change broke what, and the silent path is the
one feature every build is judged by.

## BUG-084 — the macOS build was the only trusted path, and it is unreliable

**Manifest:** macOS runner runs queue 10-20 minutes, cancel each other through
the concurrency group, and fail for toolchain reasons unrelated to our code.
The Linux build existed but produced an arm64-only IPA with no validation, so
a Linux IPA was never trusted on the device.

**Fix (fix28):** `scripts/linux-build.sh` now compiles in parallel (4 jobs),
links each arch separately, lipos arm64+arm64e, packs with python's zipfile
(no `zip` binary needed), signs with ldid and then runs
`scripts/verify-ipa.py`, which fails the build unless:

- `Payload/BlackSword.app/{Info.plist,BlackSword,libxpf.dylib,Assets.car}` exist,
- the executable carries both slices (fat header parsed per slice — a fat
  Mach-O hides its load commands behind the slice table, so a naive check
  silently passes),
- each slice has `LC_BUILD_VERSION` minos >= 15.0 and a non-empty
  `LC_CODE_SIGNATURE`,
- the signed entitlements still contain `platform-application`,
- the payload is large enough to be a real build.

Wall clock on a 4-core box: 37 s for both slices. `.github/workflows/
linux-build.yml` caches the toolchain and SDK; `build.yml` (macOS) is now
`workflow_dispatch` only and exists to regenerate `Cofi/PrebuiltUI`.

**Status:** FIXED — CI run 48160040899 built and verified the IPA in 4 minutes
from a cold cache.

**Lesson:** a build nobody verifies is not a build. The verification script is
the contract; run it locally before pushing, not only in CI.

## BUG-085 — no app icon on the home screen (fix29 build)

**Manifest:** the app installs and runs, but iOS draws a blank icon.

**Evidence:** the Linux bundle contained `Assets.car` only. The macOS bundle
(fix23w) contains, besides `Assets.car`, `AppIcon60x60@2x.png`,
`AppIcon76x76@2x~ipad.png`, `BlackSword-Classic@2x/@3x.png`, two preview PNGs
and `PkgInfo`; its Info.plist has

```
CFBundleIcons.CFBundlePrimaryIcon = { CFBundleIconFiles = [AppIcon60x60];
                                      CFBundleIconName  = AppIcon }
```

The source `Cofi/Info.plist` never had `CFBundlePrimaryIcon` (actool injects it
on macOS), and nothing copied the loose PNGs, so `CFBundleIconFiles` pointed at
files that did not exist.

**Fix (fix30):** `CFBundlePrimaryIcon` added for iPhone and iPad in the source
plist; `scripts/linux-build.sh` copies the icon PNGs under the names actool
uses, plus the Classic alternate, the previews and `PkgInfo`; `verify-ipa.py`
now fails when the primary icon key is missing or names a file the bundle does
not contain.

**Status:** FIXED-UNVERIFIED (needs a device install).

**Lesson:** `Assets.car` is not the icon. The icon the springboard draws is a
loose PNG named by `CFBundleIconFiles`, and the asset catalog is only the
source actool reads at build time.

## BUG-086 — kernel panic a minute after "Kernel exploit failed"

**Manifest:** launch on 16.6 (20G75) → exploit fails → about a minute later the
device panics; bug_type 210.

**Evidence:** `panic-full-2026-12-09-001648.000.ips`:

```
panic(cpu 2 caller 0xfffffff015253950): 0xffffffdf02c3c550 not in the expected
zone data.kalloc.32[33], but found in kalloc.type3.1024[288] @zalloc.c:790
```

and `chain-20261209-001550.log`:

```
[+] target corrupted: 0xffffffdf02c3c550
[-] proto walk produced a non-kernel pointer
[WARN] Kernel base discovery failed on iOS 15/16 proto walk.
[ESP] Kernel exploit failed: -1
```

Same address, 58 seconds apart.

**Root cause:** the exploit corrupts both sockets' `icmp6_filter` pointers to
aim into the rw pcb (a `kalloc.type3.1024` object). `kexploit_terminal_cleanup`
knows how to park them (fix15), but the proto-walk abort `return -1`-ed without
calling it. The process then kept two fds whose kernel-side filter pointer
belonged to another zone; when the app died the kernel freed that pointer
through `data.kalloc.32` and the zone allocator panicked. Nothing to do with
PPL/PAC — this is our own dangling pointer.

**Fix (fix30):** `kexploit_abort_restore()` is called on every abort after the
corruption (no early r/w, proto walk, base search). It parks both filters via
`kexploit_terminal_cleanup()` when r/w still works and, when it does not, logs
that the filters could not be parked so the next log says why a panic followed.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a failure path is not "done" when it returns an error — if the
exploit has already written to kernel memory, the abort must undo that write.
Check every `return -1` that sits after the first corruption.

## BUG-087 — exploit stopped working after the build moved to Linux (arm64 slice ran instead of arm64e)

**Manifest:** the iOS 15/16 chain gets kernel r/w, then dies at
`[-] proto walk produced a non-kernel pointer` → `Kernel exploit failed: -1`.
The same code from the Xcode-built IPA worked on the same phone.

**Evidence:** the same read, two builds:

```
macOS build (fix23w): pr_input=0xfffffff014ed28bc   -> kernel_base 0xfffffff013dcc000
Linux build (fix29/30): pr_input=0x5bf768f014d628bc -> rejected
                        pr_input=0x23fb56f014ed28bc -> rejected
```

`0x5bf768f014d628bc` is `0xfffffff014d628bc` with a 24-bit PAC signature in
bits [63:40]: the read is correct, the strip is missing. `kx_xpaci` strips via
`__xpaci`, and `kexploit_opa334.m` compiles that as `#define __xpaci(x) x`
when `__arm64e__` is undefined.

Why it was undefined: the fat headers.

```
fix23w  app: arm64e slice cpusubtype 0x80000002 (PTRAUTH_ABI_VERSION_1)
fix30   app: arm64e slice cpusubtype 0x00000002
```

`ld64.lld` 11 (theos toolchain) writes plain 2 and even warns "object file
/tmp/... was built with an incompatible arm64e ABI compiler". Without the ABI
flag dyld refuses the arm64e slice and runs the arm64 one, so `__arm64e__` is
undefined, `__xpaci` becomes identity, and every PAC'd kernel pointer is
rejected. Xcode's ld64 stamps 0x80000002, which is why the macOS build worked.

**Fix (fix31):** `scripts/fix-arm64e-subtype.py` stamps 0x80000002 in the fat
arch entry *and* the inner Mach-O header right after lipo (before ldid signs,
since the header is signed). `verify-ipa.py` fails the build when an arm64e
slice lacks the flag.

**Status:** FIXED-UNVERIFIED (needs a device run).

**Lesson:** the fat header decides which slice runs. A slice with cpusubtype 2
instead of 0x80000002 is a silently different program — `__arm64e__` code
disappears and nothing else warns you. Compare slice subtypes against an
Xcode-built IPA whenever behaviour changes after a build-system change.

## BUG-088 — crash before main after fix31 (arm64e slice + classic fixups)

**Manifest:** `BlackSword-2026-12-09-004931.ips`, bug_type 309,
`EXC_BREAKPOINT / SIGTRAP` (`brk #0xc470`) with the faulting stack

```
libobjc.A.dylib  readClass(objc_class*, bool, bool)
libobjc.A.dylib  map_images_nolock
dyld             _dyld_objc_register_callbacks
libSystem        libSystem_initializer
```

The app died in the ObjC image mapping, before `main`, on every launch.

**Root cause:** fix31 stamped `cpusubtype 0x80000002` on the arm64e slice, so
dyld started running that slice — but the slice was linked by `ld64.lld` with
classic bind opcodes, not chained fixups. Xcode's ld64 signs the ObjC class
pointers in `__objc_classlist`/`__objc_data` with the ptrauth keys the arm64e
runtime authenticates; classic fixups leave them plain, so `readClass`'s
`autiza` check traps on the first class.

**Fix (fix32):** revert to the arm64 slice (which launched fine) and remove the
one thing that only worked because the arm64e slice ran:
`#define __xpaci(x) x` in `kexploit_opa334.m`. PAC is now stripped in software
(`kx_sw_xpaci`: mask to the 40-bit VA, sign-extend bit 39), which is what the
device logs demand and is slice-independent:

```
0x5bf768f014d628bc -> 0xfffffff014d628bc
0x23fb56f014ed28bc -> 0xfffffff014ed28bc
0xfffffff014ed28bc -> unchanged
0xffffffe0c6283c68 -> unchanged (heap)
0xfffffe0007004000 -> unchanged (M-series)
```

**Status:** FIXED-UNVERIFIED.

**Lesson:** running an arm64e slice is not just a header flag — the whole
pointer-authentication ABI has to be there (chained fixups with auth rebases).
If the toolchain cannot produce that, run the arm64 slice and strip PAC in
software instead of faking the header.

## BUG-089 — SIGABRT right after XPF starts (XPC shim backed by Foundation)

**Manifest:** `BlackSword-2026-12-09-010842.ips`, bug_type 309, `EXC_CRASH /
SIGABRT` (Abort trap 6) on a dispatch worker thread. `lastExceptionBacktrace`:

```
CoreFoundation  _CF_forwarding_prep_0
BlackSword      xpc_dictionary_apply          <- the Linux shim
BlackSword      init_xpf
BlackSword      -[ESPInstallerViewController ensureKernelExploit]
```

The chain log reached `[xpf] t1sz_boot: 0x19` and stopped there, i.e. exactly
at `xpc_dictionary_apply(xpf_construct_offset_dictionary(...))`.

**Root cause:** the Linux shim implemented XPC with `NSMutableDictionary`.
XPF hands back a **real** `xpc_dictionary` (libxpf links libxpc itself), so the
shim's `[dict allKeys]` hit an `OS_xpc_dictionary` and raised an unrecognized
selector, which escaped the block and terminated the process. macOS never had
this problem because it links the real libxpc.

**Fix (fix33):** `xpc_shim.m` dlopens `/usr/lib/libxpc.dylib` and forwards
`create_empty / set_uint64 / apply / get_type / uint64_get_value / release` to
the real functions; `xpc_object_is_uint64()` replaces the token comparison.

**Status:** FIXED-UNVERIFIED.

## BUG-090 — `-undefined dynamic_lookup` hid a missing C++ runtime

**Manifest:** found while auditing the link line against the Xcode project: a
strict link fails with undefined `__ZTVSt12length_error`,
`__ZTISt12length_error`, `__ZNSt11logic_errorC2EPKc`,
`__ZNSt3__120__throw_system_errorEiPKc` — i.e. libc++/libc++abi were never
linked. On the device those resolved by luck (libc++ is already loaded), and
any `std::string`/`std::vector` throw would have ended in `std::terminate`.

**Fix (fix33):** link `-lc++ -lc++abi -framework IOKit` and drop
`-Wl,-undefined,dynamic_lookup` for `-Wl,-undefined,error`, like Xcode. The
resulting dylib dependency list is now identical to the macOS IPA on both
slices.

**Lesson:** `dynamic_lookup` turns link-time errors into device-time aborts.
Never use it to paper over a missing library.

## BUG-056 — detection source is the tested client, not the tool (imported 2026-12-07 from `dump/ob55-20261207`)

The dump branch audited the installed `FreeFire.app` (1.132.1): it is a
TrollFools-modified build — `CydiaSubstrate.framework` with a `.troll-fools`
marker, `RESET GUEST FFTH.dylib` (guest-reset ban evasion), a replaced
`DataDomeSDK` (original kept as `.troll-fools.bak`), and an ldid re-sign that
breaks the Apple signature. Injected dylibs are enumerable from inside the
game process (`_dyld_image_count`), and the client's own integrity check sees
them. IL2CPP metadata carries `ffantihack.AntihackSDKManager`, `OneSDKTss`
(`TssSdt*`), emulator-check messages, DataDome, AppsFlyer `isJailBroken`,
`DCAppAttestService`, `GGP_getFFSecurityInfo`.

**Conclusion:** extmod was never the leak (kernel-rw keeps the counters at
zero; zeroing was correctly removed in fix23u). Detection = modified client +
server-side behavioural analysis. Test on an unmodified App Store client.
Keep the 45-degree anti-flag for the behavioural side.

**Status:** reference / FIXED-UNVERIFIED on a clean client.

## BUG-057 — SpringBoard SIGBUS at PC 0x401 every few minutes (2026-12-07 19:13/19:15)

**Manifest:** `SpringBoard-2026-12-07-191350.ips` and `...191542.ips`:
bug_type 309, EXC_BAD_ACCESS SIGBUS, PC `0x401` in an unknown image, thread
started via `thread_start`, `byProc: exc handler`. Both crashes came 3–4
minutes after `[RemoteCall] Synthetic call thread live`.

**Root cause:** `FAKE_LR_TROJAN = 0x401` is the return address used for calls
on the synthetic SpringBoard thread. The thread faults at 0x401 to signal
completion; once its exception port is gone (channel abandoned / port
recycled), the same fault reaches the system handler and SpringBoard dies.

**Fix (fix23x):** on pre-17 the channel is created with
`init_remote_call_original_thread_only_with_first_exception_timeout`, and
`do_remote_call_stable_addr_internal` falls back to a new
`do_remote_call_temp_addr_internal` on the first exception port. No synthetic
thread is created, so the 0x401 return path no longer exists.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a synthetic thread whose completion signal is a deliberate fault
must never outlive its exception port.

## BUG-058 — overlay never rendered; app touches lagged (2026-12-07 19:47)

**Manifest:** `chain-20261207-194741.log`: `[ESPOverlay] setup ... uiview=1`
with no `contextId=` line, `packet=FAIL count=0` on every tick, and the user
reported laggy/unresponsive touches right after launch.

**Root cause (two independent bugs):**
1. The overlay `HUDMainWindow` was created without a `UIWindowScene`, so on
   iOS 13+ it never rendered and `_contextId` stayed 0. The whole
   `if (contextId > 0)` SpringBoard-host block was skipped silently — nothing
   could ever be drawn, even inside Cofi.
2. The silent-aim donor worker used `std::this_thread::yield()` in a tight
   loop while idle, burning a full core for the whole session and starving
   the main thread (touch/scroll lag).

**Fix (fix23y):** attach the active `UIWindowScene`, `layoutIfNeeded`, log
`scene`/`contextId`; worker now sleeps 2 ms while idle and exits after 1.5 s
without data, idle writes run once per millisecond.

**Status:** FIXED-UNVERIFIED.

## BUG-059 — pre-17 overlay hosting without the SpringBoard hijack (fix23z)

Donor evidence: `arenakfd/valorant-tipa` and `suifeng1220/smobaKFD-tipa`
(15/16 KFD TIPAs) host the HUD by calling
`[SBSAccessibilityWindowHostingController registerWindowWithContextID:atLevel:]`
**from their own process** — the class lives in `SpringBoardServices` and is
callable by an app; no SpringBoard code execution is involved.

**Fix (fix23z):** on pre-17, Step 3 is skipped entirely (no EXC_GUARD hijack,
no synthetic thread, no 0x401 SIGBUS) and the overlay registers directly after
attaching to the active scene. The remote-call path remains only as a fallback
when the direct class cannot be loaded.

**Status:** FIXED-UNVERIFIED.

**Lesson:** before building kernel-side overlay hosting, check whether the
private framework exposes a client-side registrar — the donors show it does.

## BUG-060 — overlay visible only inside BlackSword (2026-12-07 20:09)

**Manifest:** `chain-20261207-200944.log`: direct hosting succeeded
(`registered context 3505371659 directly via SpringBoardServices`), but the
overlay showed only inside the app, never above Free Fire.

**Root cause:** the hosted layer belongs to BlackSword's own render context.
As soon as iOS backgrounds the app it is suspended, the scene disconnects and
the layer stops updating — the registration itself is fine.

**Fix (fix24):** activation turns the existing audio keep-alive on
(`UIBackgroundModes` already declares `audio`), so the process keeps running
in the background and the layer keeps updating.

**Status:** FIXED-UNVERIFIED. If the scene still disconnects while
backgrounded, the donor architecture is required: a `posix_spawn`ed HUD
child process (valorant-tipa `开启或关闭HUD`) that owns the window and the
read/draw loop and is never suspended as an app.

**Lesson:** SB hosting only keeps the window on screen; the pixels come from
our process, so our process must stay alive.

## BUG-061 — overlay layer dies with the app; silent slot went stale (2026-12-07 20:46)

**Manifest:** `chain-20261207-204635.log`: hosting registered
(`registered context 4231600981`), still nothing above the game;
`[SILENT] donor ... start=(0,0,0) writes=0 fails=32`, then
`writes=68` frozen while `fails` grew to 3936.

**Root causes:**
1. The hosted layer renders from our own process; backgrounding the app
   suspends it even with the audio keep-alive, so the layer freezes/greys.
2. `0xE50` no longer receives live `start`/ray updates on this game build —
   the engine moved to the alt slot, and the hardcoded primary produced a
   frozen start, so every write failed validation.

**Fix (fix25):**
- A spawned child process (`--hud-child`, `posix_spawn` with persona 99,
  `POSIX_SPAWN_SETPGROUP`) owns the window and the draw loop; it is not an
  app managed by SpringBoard, so it keeps running while Free Fire is
  foreground. Packets travel over a shared `mmap` file (`BLACKS_HUD_SHM`),
  published by the parent every tick. The child has no scene, so it uses
  `makeKeyAndVisible` (donor path).
- `ResolveAimInfo` probes `0xE50` and `0xE58` every tick and picks the slot
  whose start vector is live, logging the chosen offset.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a hosted window is only a surface — the pixels need a process
that iOS never suspends; and "which slot is live" is a per-build property,
not a constant.

## BUG-062 — 100 MB chain log, watchdog kill, HUD child never spawned (2026-12-07 21:07)

**Manifest:** `BlackSword-2026-12-07-210746.ips` bug_type 509, code 2343432205:
`scene-update watchdog transgression … exhausted real (wall clock) time
allowance of 10.00 seconds`, 34% CPU. `chain-20261207-211125.log`:
`[ESP] HUD child process not started`, `[ESP] tick=2 packet=FAIL`,
`[ESPOverlay] registered context …` but nothing drawn.

**Root causes:**
1. `log_write_raw_internal` did an `fflush` per line under a global mutex.
   A busy session (silent worker + ESP tick) grew the file to ~100 MB and the
   synchronous I/O on the caller thread (including main) starved the scene
   update until the watchdog killed the app.
2. `blacks_hud_spawn` used `if (!_NSGetExecutablePath(exe, &len)) return NO;`
   but `_NSGetExecutablePath` returns 0 on success, so the spawn always
   bailed out silently — no HUD child, hence no overlay over the game.
3. ESP packet building failed on every tick (`packet=FAIL`) — the camera
   projection resolver returns NO, so no boxes are drawn even locally.

**Fix (fix26):**
- Log: collapse repeated raw lines (`(previous line repeated N times)`),
  `fflush` every 64 lines, hard cap 8 MB per session file (file closes and
  the in-app buffer keeps working).
- HUD child: correct the `_NSGetExecutablePath` check.
- Diagnostics: `[ESP] projection FAIL camera=… alt=… local=… rot=… hasRot=…
  samples=… match=…` every 2 s, and `[SILENT] … why(start=… gate=… write=…)`
  so one device run identifies which check drops the writes per mode.

**Status:** FIXED-UNVERIFIED (log cap + child spawn); projection root cause
needs the new diagnostic line from a device run.

## BUG-063 — 93k log lines in 22 s; HUD child EPERM; no hosting entitlement (2026-12-07 21:34)

**Manifest:** `chain-20261207-213422.log` (8.4 MB, cap working): 93,117 of
93,265 lines were `[SILENT] info off=…`; `[HUDChild] posix_spawn failed err=1`
(EPERM); `[ESP] projection FAIL camera=0x144bfaa20 alt=0x0 … samples=1`.

**Root causes:**
1. `ResolveAimInfo` compared both slots against one `g_lastStartProbe`. Each
   call stored the chosen slot's start, so the other slot always looked
   "changed" and the choice flipped every tick, logging on every flip.
2. `posix_spawn` of our own binary returns EPERM: the app was signed without
   `com.apple.private.security.no-sandbox` / `persona-mgmt`.
3. The window was registered but not hosted over other apps: the registrar
   needs `com.apple.springboard.accessibility-window-hosting`
   (donor `valorant-tipa 权限/Entitlements.plist`).

**Fix (fix27):**
- Per-slot start tracking + 300 ms hysteresis; log only on switch or every
  15 s. Session log cap lowered to 2 MB.
- Entitlements now carry the donor set: accessibility-window-hosting,
  no-sandbox, persona-mgmt, QuartzCore.displayable-context, backboard.client,
  memorystatus.
- `posix_spawn` retries: plain → persona 99 → persona 99 + root uid/gid.

**Status:** FIXED-UNVERIFIED.

**Lesson:** entitlements decide hosting as much as code does; and never
compare two independent sources against one shared "last value".

## BUG-064 — silent log still flipping; aim modes tied to per-build nodes (2026-12-07 22:01)

**Manifest:** `chain-20261207-220131.log` (198 KB): 1621 of 2248 lines were
`[SILENT] info off=… (switched)` — the slot ping-ponged because only one slot
is live per frame while the hysteresis window was 300 ms.

**Fix (fix28):**
- Slot log throttled to one line per 5 s even when the choice changes, so the
  file stays small while the hysteresis is being tuned.
- Aim points no longer depend on per-mode node offsets (`PlayerNeckNode`,
  `PlayerChestNode` differ between game builds): mode 0 = head hitbox,
  1 = head→hip 12%, 2 = 32%, 3 = 50%. Node reads remain only as a fallback
  when head/hip are unavailable.

**Also (fix28):** the shared HUD file now carries a header
(pid / state / contextId / frames / last frame age) and the parent logs it
every 3 s (`[HUDChild] pid=… state=… ctx=… frames=…`), so a device run shows
whether the child actually draws and with which window context.

**Status:** FIXED-UNVERIFIED.

## BUG-065 — child drew but nothing appeared; per-mode aim nodes wrong (2026-12-07 22:25)

**Manifest:** `chain-20261207-222523.log`:
`[HUDChild] pid=7158 state=2 ctx=62262199 frames=548 age=3ms` — the HUD child
was alive and drawing frames, yet nothing showed over the game.

**Root cause:** two deviations from the donor (valorant-tipa HUD):
1. the donor registers its window at `UIWindowLevelNormal + 1`; we registered
   at `10000010`;
2. the parent registered its own window too, competing for the surface.

**Fix (fix29):** the child hosts at level normal+1 and is the only registrar on
pre-17; the parent keeps its local window for in-app display. The
`_isSystemWindow` override was removed (donor does not override it).

**Fix (fix30) — aim points from the dump:** OB55 `dump.cs` confirms
`COW.GamePlay.Player` holds `CGKJLKPMGDJ` at 0xE50/0xE58 (+
`LastAimingInfoFromWeaponAdjusted` 0xE60), and `CGKJLKPMGDJ` is
`Vector3@0x40, Vector3@0x4C, int@0x58, float@0x5C` — exactly the offsets we
write. `Player` also exposes 20 consecutive `ITransformNode` slots at
0x698..0x730. Since the slot→body-part mapping varies per build (our
`PlayerHipNode` even aliased `PlayerNeckNode` at 0x6A8), aim points are now
geometric: highest node = head, lowest = feet, hip = node closest to the
midpoint (300 ms cache). Modes: head / 12% / 32% / 50%.

**Status:** FIXED-UNVERIFIED.

## BUG-066 — percentage aim points, double slot writes, two HUD children (2026-12-07 22:41)

**Manifest:** `chain-20261207-224156.log`:
`[HUDChild] pid=7158 … frames=25224` next to `[HUDChild] spawned pid=7246` —
the child from the *previous* run was still alive and both wrote the same
shared file. Overlay still visible only inside the app.

**Root causes:**
1. Aim points were geometric percentages (head→hip lerp). The donor
   (`-exte sources/silent.mm`, `esp/drawing_view/offset.h`) uses real OB55
   node offsets: head 0x6A0, neck 0x6A8, chest 0x6B0 — and its `kHipNode` is
   the same 0x6A8, so a head→hip lerp collapses to ~10 cm.
2. `ForceWrite` wrote the primary *and* the cached/alt aim-info object, so the
   engine could consume a stale one.
3. Stale HUD children accumulated across runs.

**Fix (fix31):**
- Donor-exact `ResolveAimBone` (head / neck / chest, mode 3 clamped to chest).
- Exactly one aim-info object written per tick.
- Stale child killed from the shared header pid before spawning.
- Parent is the registrar again at `UIWindowLevelNormal + 1`; the child only
  renders locally.
- Keep-alive logs whether its silent audio track is playing.

**Status:** FIXED-UNVERIFIED.

## BUG-067 — no window over the game, ESP projection never locked (2026-12-08 00:29)

**Manifest:** `chain-20261208-002916.log`:
`[ESP] projection FAIL … samples=11 match=5455075328` with 18 players, and the
overlay still only visible inside the app.

**Root causes:**
1. The HUD child was started with a plain `UIApplicationMain`. The donor
   (`sources/HUDMainApplication.mm`) subclasses `UIApplication` and installs
   the private event run-loop sources plus a `UIEventFetcher`; without that the
   process is not a full application to the window server, so its window is
   never composited over other apps. Our `SBSAccessibilityWindowHostingController`
   registration succeeded but produced nothing.
2. The projection matrix lives in the Camera's **internal camera data**
   (`Camera + 0x10`, matrix at `+0x80`, projection at `+0xC0` —
   `esp/drawing_view/offset.h`). Our scan started at the Camera object, so the
   matrix was never inside the scanned window; every sample failed and the
   ESP/aimbot had no projection at all.

**Fix (fix32):**
- `HUDApplication` (UIApplication subclass, event fetcher + run-loop sources)
  runs the child; window level back to the donor's 10000010.
- The camera scan base is `*(camera + 0x10)` when that pointer is valid.
- The child writes the parent pid into the shared header and relaunches
  `com.blacksword.esp` via `LSApplicationWorkspace` when the parent disappears
  (`SBSLaunchApplicationWithIdentifier` no longer exists in
  SpringBoardServices — undefined symbol at link time).

**Status:** FIXED-UNVERIFIED.

## BUG-068 — ranked mode: aim-info slot null, projection never locked (2026-12-08 01:11)

**Manifest:** `chain-20261208-011113.log`:
`[SILENT] no usable aim-info slot (0xe50/0xe58)` and
`[SILENT] donor … start=(0.00,0.00,0.00) writes=112666 fails=26650`.

**Root cause:** the OB55 dump lists **nine** `CGKJLKPMGDJ` fields on `Player`
(0xB10, 0xB20, 0xE50, 0xE58, 0x16C0, 0x1840, 0x1BA0, 0x2338, 0x23F0). The
0xE50 pair is only live in some modes; ranked drives a different slot, so the
resolver found nothing and every write went to a null start position.
The camera matrix was also still never found — the donor computes it as
`P * V` from the inner camera data (Camera+0x10, view +0x80, proj +0xC0)
instead of scanning.

**Fix (fix33):** probe all nine aim-info slots and pick the one the game
touched most recently; build the world-to-screen matrix as `P * V` from the
donor offsets (scan remains the fallback); the HUD child now attaches to the
parent's chain log so its own `[ESPOverlay] setup` line is visible.

**Status:** FIXED-UNVERIFIED.

## BUG-069 — HUD child never launched, ranked gate blocked every write (2026-12-08 07:38)

**Manifest:** `chain-20261208-073809.log`:
`[HUDChild] pid=9031 state=1 ctx=0 frames=152998` frozen for the whole session
and no `[HUDChild] launched` line; `[SILENT] … writes=10368 fails=4364
why(start=0 gate=7212049 write=0)`.

**Root causes:**
1. The `HUDApplication` principal class from fix32 never reached
   `didFinishLaunchingWithOptions` — the child process existed but never ran the
   delegate, so no window and no packet pump. The overlay therefore had nothing
   to composite at all.
2. The silent 45° guard compared against `RayDirection`, which the game leaves
   stale between shots in ranked. Every write was rejected by the gate
   (7.2M rejections vs 10k writes), so silent aim did nothing there.
3. The donor `P * V` matrix path had no diagnostics, so a rejection was
   indistinguishable from "not attempted".

**Fix (fix34):** the child launches with a plain `UIApplicationMain` again and
installs the event fetcher from inside the delegate (best effort, logged); the
45° gate now runs only while the weapon is firing; the donor matrix path logs
layout/score every 5 s and accepts at half the normal threshold.

**Status:** FIXED-UNVERIFIED.

## BUG-070 — app relaunched itself in a loop, child blind to its own parent (2026-12-08 08:15)

**Manifest:** `chain-20261208-081558.log` (8-second session):
`[HUDChild] spawned pid=9169` then nothing — no `delegate didFinishLaunching`,
no `pid=9169 state=…` telemetry. The user reported the app reopening itself
whenever another app was opened.

**Root causes:**
1. `blacks_hud_spawn` wrote `parentPid` and `logPath` **after** `posix_spawn`,
   so the child read an empty header: it could not attach to the chain log (its
   whole log was invisible) and had no parent pid.
2. The child's revive check was `kill(parentPid, 0) != 0`. `kill` returns EPERM
   when the parent belongs to another user (persona 99 spawn), which was read as
   "parent is gone" — the child then relaunched the app every 5 s, pulling it to
   the foreground over whatever the user had opened.
3. Stale children from older builds (pid 8626, six hours old) never die because
   only the pid recorded in the shared header was killed.

**Fix (fix35):** publish `parentPid`/`logPath` before the spawn; the child no
longer overwrites `parentPid`; auto-relaunch is opt-in (`blacksAutoRelaunch`)
and fires only on `ESRCH`; every sibling process named `BlackSword` is killed
at spawn.

**Status:** FIXED-UNVERIFIED.

## BUG-071 — child runs but its window has no context; silent writes into a recycled pool object (2026-12-08 09:29)

**Manifest:** `chain-20261208-092940.log`:
`[HUDChild] pid=9365 state=2 ctx=0 frames=156846` (child healthy, drawing
packets, but `ctx=0`), no second `[ESPOverlay] setup` line from the child, and
`[SILENT] donor … start=(0.00,0.00,0.00)` with writes climbing while nothing
bends in game.

**Root causes:**
1. The child was started with `esp_draw_overlay_disable_direct_host()`, so the
   window it created was never registered with SpringBoard — the window server
   gave it no context (`ctx=0`) and nothing could composite over the game.
2. `ForceWrite` trusted a cached `g_aimPtr`. `CGKJLKPMGDJ` derives from
   `ObjectPoolCallbackBase`, so a released object is handed to another weapon
   or player and the cache points at unrelated state.
3. The child's own log never reached the chain file (its user cannot write the
   parent's Documents file), which is why the overlay failures were invisible.

**Fix (fix36):** the child registers its own window with
`SBSAccessibilityWindowHostingController`; `ForceWrite` re-reads the pointer
from the chosen Player slot on every call; the child appends
`/var/tmp/blacks_hud_child.log` with its init result and scene count.

**Status:** FIXED-UNVERIFIED.

## BUG-072 — projection never resolved on this build; ban is a server notification (2026-12-08 09:53)

**Manifest:** `chain-20261208-095305.log`: `[ESP] projection FAIL … samples=1`
on every tick, `[SILENT] donor … writes=12538`, `blacks_hud_child.log`:
`overlay rc=0 ctx=3342063800 scenes=0 state=2`. User reports both aimbot and
silent dead in both modes and a match ban at the second match.

**Root causes:**
1. `FindCameraProjection` only looked for the composed matrix inside the Camera
   object (`Camera+0x10` inner data, `+0x80`/`+0xC0`, then a scan). On this
   build `Camera+0x10` is not a pointer, the `[ESP] direct matrix` line never
   printed, and every frame ended in FAIL — so nothing had screen coordinates,
   which is why ESP, aimbot and silent all appeared broken at once.
2. The LOS gate was `IsPlayerAvatarRendered(target) || head bone resolves`.
   A head bone resolves through walls, so the gate never gated.

**Fix (fix37/fix38):** the projection is now built from the camera pose
(`Player.MainCameraTransform` position + `Player.AimRotation` quaternion), with
the vertical FOV swept once and re-scored every frame — no memory layout
dependency. The LOS gate reads `Player+0x770 → +0x138 → +0x101` (IsVisible).

**Ban:** `AccountMatchBannedNtf` / `AccountMatchBanInfo` are protobuf
notifications from the server — the client only renders the verdict, so the
"second match" ban is server-side statistical scoring, not a client check.
See `docs/ANTICHEAT.md`.

**Status:** projection FIXED-UNVERIFIED; ban OPEN (server-side).

## BUG-073 — silent wrote while dead/spectating (2026-12-08 10:05)

**Manifest:** user report "banned on the second match, every time".
`[SILENT] donor … fire=1 writes=12538` kept climbing with the local player
already dead and spectating.

**Root cause:** `RunSilentAim` had no local-death guard, so every spectator
frame still corrected a shot that did not exist. Those writes land on an
aim-info object the server has no matching fire event for.

**Fix (fix39):** bail out when `Player+0x7C` (IsDead) is set.

**Status:** FIXED-UNVERIFIED. The ban itself is a server verdict
(`AccountMatchBannedNtf`); this removes one source of unmatched corrections.

## BUG-074 — pose matrix scored -FLT_MAX in every configuration (2026-12-08 10:37)

**Manifest:** `chain-20261208-103702.log`:
`[ESP] pose projection fov=0 hand=0 conj=0 score=-340282346638528859811704183484516925440.00`
on every sweep — i.e. `-FLT_MAX` for all 60 pose/FOV combinations.

**Root cause:** `IsPerspectiveProjectionMatrix` requires the depth row to be
almost equal to the w row (Unity's composed matrix, where `m[10] ≈ m[14] ≈ -1`).
That only holds for the row-vector reading. The pose builder emits a
column-vector matrix, so the structural test rejected every candidate before
scoring.

**Fix (fix40):** both readings are scored and the winning layout is carried into
the projection. The log line now prints `layout=`.

**Status:** FIXED-UNVERIFIED.

## BUG-075 — the overlay is never composited over the game on pre-17 (2026-12-08 11:20)

**Manifest:** `blacks_hud_child.log`:
`overlay rc=0 ctx=136216187 scenes=0 state=2` while `frames` climb to 170 000+.
The child renders, the context is valid, and nothing appears over Free Fire.
`[ESPOverlay] registered context … directly via SpringBoardServices` is logged
by the parent and has no effect.

**Root cause:** `SBSAccessibilityWindowHostingController
registerWindowWithContextID:atLevel:` is the AssistiveTouch host. SpringBoard
validates the calling client before accepting a context and silently drops a
registration from a TrollStore app that has no hosting entitlement. The call
returns, the log line prints, nothing is composited. A background process's
window is never composited either — backboard only walks the foreground app's
layer tree, which is why the child draws into a void.

**Fix:** none yet — the registration has to run *inside* SpringBoard, which is
the SpringBoard remote call (lara path). fix43 stops hiding the failure: Step 3
is attempted on pre-17 and `remote_call_init_failure_description()` is logged,
so the next device run names the failing hop.

**Status:** OPEN. See `docs/OVERLAY_ROADMAP.md`.

## BUG-076 — pose projection scored -FLT_MAX for every candidate (2026-12-08 11:38)

**Manifest:** `chain-20261208-113839.log`:
`[ESP] pose projection fov=0 hand=0 conj=0 layout=0 score=-34028234… (best=-34028234…)`
— all 60 pose/FOV combinations rejected.

**Root cause:** two defects in `BuildSyntheticPV`. (1) The game's aim quaternion
is not unit length — the live value `(-0.073,0.749,0.082)` has length 0.757, and
rotating the basis with it scaled the entire view matrix, so the w row had norm
0.60 instead of 1.0 and `IsPerspectiveProjectionMatrix` rejected it. (2) The
projection was OpenGL-style (`w = -z`, depth row `≈ -1`), while the engine's own
composed matrix is DirectX-style (`w = +z`, depth row `≈ +1`); the validator's
"depth vector and w vector are nearly equal" test only holds for the latter.

**Fix:** normalise the quaternion; build the view basis column-major
(`V[col*4+row]`); use `P[10]=far/(far-near)`, `P[14]=-far*near/(far-near)`,
`P[11]=1`. Verified numerically outside the app: centre → (0.5,0.5),
45° right → (1.0,0.5), 45° up → (0.5,0.0), `|depth| = |w| = 1.000`.

**Status:** FIXED-UNVERIFIED (needs a device run).

**Lesson:** validate the synthetic matrix against a known point before
shipping it; the structural checks in `IsPerspectiveProjectionMatrix` are a
proxy, not a proof.

## BUG-077 — whole UI stutters and the app cannot be left while external is on (2026-12-08 11:38)

**Manifest:** scrolling stutters, leaving BlackSword hangs, tab switching is
fine.

**Root cause:** `SilentAimDonorRun` ran `bursts = 32` synchronous kernel writes
on the caller's thread (the main/UI thread), and the worker thread ran 64
writes per 1 ms iteration with `QOS_CLASS_USER_INTERACTIVE`. The kernel R/W
lock was held almost continuously, so every UIKit touch handler stalled while
cheap ones (tab switch) still completed.

**Fix:** one write per tick on the caller, one write per millisecond in the
worker (utility QoS). Also removed the per-tick `[extmod]` kread+printf.

**Status:** FIXED-UNVERIFIED.

**Lesson:** any kernel R/W done per frame belongs on a throttled background
thread; the UI thread must never loop over writes.

## BUG-078 — the SpringBoard channel was OPEN and unused (2026-12-08 11:38)

**Manifest:** `[ESP] Step 3 (pre-17): SpringBoard channel OPEN` immediately
followed by `[ESPOverlay] registered context … directly via SpringBoardServices`
and no overlay on screen.

**Root cause:** `esp_draw_overlay_register_springboard` tried the in-process
`SBSAccessibilityWindowHostingController` call first and returned success on
the ObjC return value, so the working remote-call registration was never
reached. SpringBoard silently drops the in-process registration (no hosting
entitlement), which is why nothing was composited.

**Fix:** when the channel is live, jump straight to the remote registration
inside SpringBoard; the in-process call is now only a fallback.

**Status:** FIXED-UNVERIFIED — this is the first time the overlay can actually
be registered by a caller SpringBoard accepts.

## BUG-079 — kernel data abort on activation: the traffic tap read an unmapped "mbuf" (2026-12-08 12:23)

**Manifest:** `panic-full-2026-12-08-122331.000.ips`, bug_type 210, right after
tapping Activate:

```
Kernel data abort at pc 0xfffffff01cbe35a0  esr 0x96000006
far: 0xffffffe60019002a   x8: 0xffffffe60019001a
Zone map: 0xffffffe657b1c000 - 0xffffffec57b1c000
```

**Evidence:** `far` sits *below* the zone map base, so the address is not part
of any zone region and is not mapped. `x8` is the copy source, 0x10 below the
faulting address — a kernel `memcpy` reading `m_data` with a length that ran off
the end of the mapping.

**Root cause:** `NetTap` (fix45) walked fds 0..511, treated every
`fileglob->fg_data` as a `socket` and scanned 0x180 bytes of it for
mbuf-looking pointers. For a regular file that data is a `vnode`, so the scan
returned garbage that passed `is_kaddr_valid` — which only checks the kernel VA
*window*, never whether the page is mapped — and `kreadbuf` on it faulted.

**Fix (fix46 + fix47):** the tap is now opt-in (`NetTapEnabled`, off by default,
Settings → Appearance → "Traffic tap (experimental)"); it accepts only
`m_type == MT_DATA`; both the mbuf pointer and `m_data` must be 16-byte aligned
(the faulting pointer ended in `0x1a`); fd range 256, scan window 0x100,
`m_len` capped at 0x1000.

**Status:** FIXED-UNVERIFIED (activation no longer starts the tap at all).

**Lesson:** `is_kaddr_valid` answers "is this in the kernel window", not "is
this mapped". Any *new* kernel-pointer chase must assume every candidate it
invents is unmapped and add its own structural filters (type, alignment,
length) before the first read.

## BUG-080 — respring 60 s after activation: the SpringBoard hijack never unwound (2026-12-08 13:40)

**Manifest:** `SpringBoard-2026-12-08-134018.ips`, bug_type 409:

```
WATCHDOG: monitoring timed out for service
unresponsive dispatch queue(s): com.apple.main-thread
60 seconds since last successful checkin
```

Timeline from `chain-20261208-133917.log`: channel opened at 13:39:18
(`EXC_GUARD injected on 2 thread(s)`), last successful SpringBoard checkin
13:39:18, watchdog fired 13:40:18.

**Root cause:** the pre-17 probe (fix43) opens the EXC_GUARD remote-call
channel purely to see whether it works. The hijack stages two SpringBoard
threads and relies on the target unwinding back through the exception action;
on 16.6 it does not, and SpringBoard's main thread stays blocked until the
watchdog resprings.

**Fix (fix48):** pre-17 no longer opens the channel at all — the HUD child
process renders the overlay, so nothing needs it. Opt-in through
`SpringBoardChannelPre17` for experiments only.

**Status:** FIXED-UNVERIFIED.

**Lesson:** a channel that is "only probed" still hijacks a system process.
Never open one without a consumer.

## BUG-081 — BlackSword killed at 86% CPU after 56 s (2026-12-08 13:42)

**Manifest:** `BlackSword.cpu_resource_fatal-2026-12-08-134219.ips`:
`48 seconds cpu time over 56 seconds (86% cpu average), exceeding limit of 80%`.
Heaviest stack: `ESPDataCollector collectFrameInternal` →
`ESPFrameBuilder buildDrawPacket` → `IsPlayerAvatarRendered`.

**Root cause:** `IsPlayerAvatarRendered` performs three kernel reads and is
called once per player per ESP tick (30 Hz) and again from the aim engine, so
20 players cost ~1800 kernel reads per second before any other work.

**Fix (fix48):** the result is cached per player for 120 ms (visibility changes
on a frame timescale), and the default tick rate is 15 Hz instead of 30.

**Status:** FIXED-UNVERIFIED.

**Lesson:** at 30 Hz a per-player kernel read is a CPU limit violation, not a
micro-optimisation. Cache anything that is read for every player on every tick.

## BUG-082 — overlay never appears over Free Fire (2026-12-08 18:38)

**Manifest:** `chain-20261208-183820.log`:

```
[ESP] Step 3 (pre-17): skipped — HUD child renders the overlay
[ESPOverlay] SpringBoard channel unavailable — running local overlay only
[ESPOverlay] registered context 3964519435 directly via SpringBoardServices
[HUDChild] pid=1674 state=2 frames=499667
```

The child draws 30 fps into its own window, but only the foreground app's
windows are composited. The child is never foreground, so nothing is visible
while Free Fire is on screen.

**Root cause:** a window owned by our process is only displayed while our
process is foreground. Displaying anything over another app requires SpringBoard
to host the window through `SBSAccessibilityWindowHostingController`. Our
registration was made on an `alloc`/`init` instance, which has no XPC
connection, so SpringBoard discarded it without an error.

**Fix (fix49):** use `+sharedInstance` (fallback `alloc`/`init`), add the
window-hosting entitlements (`com.apple.private.accessibility.window-hosting`,
`com.apple.private.springboard.window-hosting`, `com.apple.springboard.private`)
and log the class/instance pointers so the next run proves which path ran.

**Status:** OPEN — needs a device run. If SpringBoard still ignores the
registration, the only remaining route is the EXC_GUARD channel (BUG-080), and
that one must first be made to unwind before it can be used.

**Lesson:** the overlay has never been an in-app window problem; it is a
SpringBoard hosting problem. Never report "overlay ready" from the child's
frame counter — the child renders into a buffer nobody displays.

## BUG-091 — triangle press resprings the device (SpringBoard EXC_GUARD hijack on pre-17)

**Manifest:** `SpringBoard-2026-12-09-012014.ips` (bug_type 309, `EXC_BAD_ACCESS`,
`KERN_INVALID_ADDRESS at 0x20000001d41bf228 ... possible pointer authentication
failure`, faulting frame `__getpid`), chain log `chain-20261209-012005.log`:

```
[ESP] Step 3: Opening SpringBoard channel...
[rc16] EXC_GUARD injected on 2 thread(s) — waiting for trap.
[RemoteCall] Thread trapped — hijacking execution inside SpringBoard.
[do_remote_call_temp_internal:1187] getpid failed
[init_remote_call:2062] bootstrap getpid failed before synthetic thread creation
```

then SpringBoard dies and the device resprings.

**Root cause:** the fix33 tree came from the fix26/27 line, which has **no HUD
child process**; there the pre-17 overlay is hosted by SpringBoard, so Step 3
runs the EXC_GUARD dummy-thread hijack unconditionally. The hijack does not
unwind on 16.6 and destroys SpringBoard's main thread. fix48 had already
solved exactly this on the other line by making the pre-17 channel opt-in and
rendering the overlay from a HUD child process.

**Fix (fix50):** merge `fix/reboot-antidetect-20261207` (fix24..fix49) into the
Linux line. Pre-17 now: HUD child renders the overlay, Step 3 is skipped unless
`SpringBoardChannelPre17` is set (default off). This also restores fix39 silent
aim, the 15 Hz tick, the avatar-render cache, the real
`SBSAccessibilityWindowHostingController` and the window-hosting entitlements.

**Status:** FIXED-UNVERIFIED.

**Lesson:** two long-lived lines diverged at fix23w and each solved a different
half of the problem; always diff a branch against the line the device actually
ran before shipping a build from it.

## BUG-092 — the ESP menu button in ESP Configuration does nothing

**Manifest:** the hamburger in the top-right of ESP Configuration had no effect.

**Root cause:** `espMenuButtonTapped:` and the `espMenuButtonItem` property
exist, but nothing ever created the `UIBarButtonItem`, so the selector was
unreachable.

**Fix (fix50):** `SettingsViewController` creates the button for
`underlyingSection == 1` (`line.3.horizontal`, action `espMenuButtonTapped:`)
and keeps its tint in sync through `updateESPMenuButton`.

**Status:** FIXED-UNVERIFIED.
