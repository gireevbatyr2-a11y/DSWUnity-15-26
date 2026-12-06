# BUGJOURNAL — DSWUnity-15-26 (Cofi)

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

### BUG-023 — rc16 verify always failed: exception ports have no ip_kobject — FIXED-UNVERIFIED (fix17, 2026-12-06 15:xx run)
- Manifests as: chain log on 16.6 showed `[rc16] verify exc-actions after-stack-swap ... expected=0 ... ok=0` immediately after a *successful-looking* stack tro swap (`iter 0 stack tro replace count=1`), then the shared-dummy fallback ran, then the loop kept re-swapping for all 10 iterations, and pressing the triangle afterwards crashed the app (`[-] setsockopt failed!!!` last captured line, no further output).
- Evidence: `task_get_ipc_port_kobject(task_self(), exceptionPort)` reads `ip_kobject` of a plain `mach_port_allocate`'d receive right — always 0. The verify compared the target's EXC_GUARD action port field against 0 → never ok.
- Root cause (2 parts):
  1. Wrong expected value: lara's proven code uses the port OBJECT pointer (`rc_task_get_ipc_port_object`), not the kobject. Fixed identically (`task_get_ipc_port_object`).
  2. Wrong comparator: the kernel PAC-signs ipc_port pointers stored in exception actions on 16.6 — observed port field `0xafe8ee686f89d150` vs raw port `0xffffffe86f89d150` (PAC bits occupy [63:38]; bits [37:0] identical). `__xpaci` only strips [63:56] and could never reconcile them. lara's `nativestrip` (`addr & 0x7FFFFFFFFF`, low-39 VA bits) is the device-proven comparator — `rc16_ptr_matches` now does the same. `kalloc_array_decode(0) == 0x4000000000` in the log was cosmetic (decode of a zero kobject), not the failure.
- Why it crashed the app: with verify stuck failing, the loop (a) leaked a fresh actions array per iteration, (b) transplanted the dummy's actions array into the target's `tro+0x58`, then (c) `thread_set_exception_ports(dummy, 0, …)` cleanup ZEROED that shared array — blanking the target's EXC_GUARD slot — and the subsequent `inject_guard_exception` produced an unhandled EXC_GUARD → task kill.
- Fix: truthful verify (object-based expected + dummy-slot secondary reference via nativestrip), and the dummy-port clear is skipped while a shared transplant is live (`g_rc16_shared_transplant_applied`).
- Lesson: "verify ok=0" diagnostics must distinguish a real mismatch from a resolver that can never return a match for the compared class of object. kobject != object: task/thread ports have kobjects; plain receive rights do not.

### BUG-023 — rc16 exception-actions verify could never pass; cleanup zeroed the shared actions array — FIXED-UNVERIFIED (fix17)
- Manifests as: triangle-press crash after `iter 0 stack tro replace count=1`;
  log shows `verify exc-actions ... expected=0 ok=0` despite
  `behavior=0x80000002 flavor=0x6` matching, then repeated iterations and
  `shared-actions fallback`, then `[-] setsockopt failed!!!` as the last line.
- Evidence: 2026-12-06 13:58 chain log. Two independent facts decoded from it:
  (1) `expected=0` came from `task_get_ipc_port_kobject` — plain
  mach_port_allocate'd receive rights have `ip_kobject == 0`, so the verify
  could never pass even when the install was CORRECT (lara compares the port
  OBJECT pointer). (2) the action's port field read
  `0xafe8ee686f89d150` — the kernel PAC-signs ipc_port pointers stored in
  exception actions on 16.6 (raw pointer `0xffffffe86f89d150`, PAC bits
  [63:38]); `__xpaci` strips only [63:56] and cannot match the pair; lara's
  `nativestrip` (low-39 mask) is the device-proven comparator.
- Root cause chain: verify always false → redo loop leaks a fresh actions
  array per iteration → shared-dummy fallback transplants the dummy's array
  into the target tro → cleanup `thread_set_exception_ports(dummy, 0, …)`
  zeroes the SHARED array → target's EXC_GUARD slot empty →
  `inject_guard_exception` raises an unhandled EXC_GUARD → crash.
- Fix (fix17): nativestrip comparator; expected = port object; dummy-slot
  secondary reference; skip the dummy clear while a shared transplant is live.
- Lesson: never use a kobject lookup as the reference for a port you know is
  a plain receive right; and when a verify "mysteriously" fails while
  behavior/flavor match, suspect pointer-encoding (PAC/TBI) differences
  between the two values before suspecting the data.

### BUG-023 — rc16 verify false-negative: kobject≠port-object + PAC'd action ports — FIXED-UNVERIFIED (fix17)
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
