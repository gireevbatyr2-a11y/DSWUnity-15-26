# BlackSword (formerly DSWUnity-15-26 / Cofi) — unified DarkSword external, iOS 15.0–26.0.1

> **Rename note (2026-12-06):** the project, app, bundle and IPA are now
> **BlackSword**. Historical entries below keep the old names *Cofi* /
> *DSWUnity* because these files are append-only; they describe this same
> codebase. New entries use BlackSword.



## START HERE — resume protocol for any new agent (past → present → future)

Any agent picking this repo up mid-stream must do this BEFORE touching code:

1. **Read this `AGENTS.md` top-to-bottom.** It is the *current state*:
   architecture, version coverage, hard rules, CI contract, and the
   dated fix notes toward the bottom (each one is a lesson, not history).
2. **Read `HISTORY.md`** — the full work chronicle: the prehistory
   (Dopamine-roothide experiment), one section per fix (root cause, donor
   repos with links, what changed), the release table with the shipped
   IPAs' LC_UUIDs, and the "Where we stopped" section. Past + present.
3. **Read `docs/BUGJOURNAL.md`** — every failure ever hit (kernel panics,
   app crashes, silent logic bugs, build breakages), each with manifest →
   evidence → root cause → fix → status → lesson. Never repeat them;
   never delete entries.
4. **Check ground truth:** `gh run list` for the newest CI run,
   `ls releases/` for the newest IPA, and the release table's LC_UUID
   for what the user last had installed on the device.
4. **Check ground truth:** `gh run list` for the newest CI run,
   `ls releases/` for the newest IPA, and the release table's LC_UUID
   for what the user last had installed on the device.
5. **Do not re-diagnose solved bugs.** If a symptom matches a journal
   entry, start from that entry's fix state (FIXED = verified on device,
   FIXED-UNVERIFIED = merged but needs the user's device run).

**Continuing the story (the future part) — the loop every session:**

- Diagnose from the user's chain log / .ips files first; every NEW failure
  gets a `BUG-0xx` entry in `docs/BUGJOURNAL.md` the same session it is
  diagnosed (manifest → evidence → root cause → fix → status → lesson).
- Each fix = one commit `fixN: …`, a numbered `HISTORY.md` section, a
  release-table row carrying the shipped IPA's real LC_UUID (extract with
  `tools/kcverify/extract_ipa_uuids.py`), and an `AGENTS.md` note when it
  establishes a durable rule.
- Verify any new offset band/profile against a real kernelcache via
  `tools/kcverify/` before shipping it.
- **`docs/RESOURCES.md` is the donor/link registry** — every external repo,
   tool, kernel source and doc the project relies on, with one line on what
   each was used for. Add any new donor/resource there in the same commit.
- All three files are APPEND-ONLY. Never rewrite history — a wrong claim
  gets a dated correction note, not an edit.

## What this is

The Cofi/DSWUnity external app (Free Fire ESP, external attach via kernel r/w)
extended to cover **iOS 15.0 – 26.0.1** with a single exploit engine:
the in-tree
DarkSword kernel exploit (`Cofi/kexploit/`), which is a data-only socket bug —
**no PAC/PPL bypasses are needed or used** on any version.

**Work chronicle, donors, and case studies:** read `HISTORY.md` for the
full history of what was done, why, which repos were used as donors (with
links), and where work stopped.

Base: the Z-main DSWUnity drop (2026-09-19) — identical exploit code across all
Z variants (verified by md5), so this is the "most stable Cofi".

## Architecture (how offsets resolve)

- `Cofi/XPF/` — vendored opa334/XPF snapshot (the one upstream ships in
  khanhduyokzz-sys/Z @ bcac0b9: no img4lib, `xpf_start_with_kernel_path(path)`
  two-arg-era API) + ChOma. The app links a **prebuilt**
  `Cofi/XPF/output/ios/libxpf.dylib` (arm64 + arm64e universal, committed).
  CI rebuilds it every run from `Cofi/XPF/Makefile` (macOS runner).
- Kernelcache for XPF is obtained **in-tree**: `Cofi/kpf/patchfinder.m`
  `grab_kernelcache()` copies the preboot kernelcache via a vnode `v_data`
  swap with a Cryptex file (no libgrabkernel2 dependency — that dir was
  removed; never re-add it).
- `Cofi/kexploit/offsets.m` — per-band offset tables:
  - 17.0–26.0.x: original Cofi tables (device-proven),
  - 16.0–16.7.x: Lara/FFKRW band (device-proven on iPhone 12 / 16.6),
  - 15.0–15.8.x: bands sourced from Dopamine2-roothide (`mmishaal/Dopamine2-roothide`),
    SeeMirra/auto-darksword verified socket column, wh1te4ever CVE-2021-30937 15.0 tables.
- Runtime (XPF) resolution for version-independent items: kernel base/staticBase,
  `allproc`, `proc.struct_size`, `task.itk_space`, `vm_map.pmap`, `T1SZ_BOOT`.

## Version coverage

| iOS | devices | engine |
|---|---|---|
| 15.0–15.1.1 | A8+ (arm64/arm64e) | DarkSword (no proc_ro band) |
| 15.2–15.8.x | A8+ | DarkSword (proc_ro band) |
| 16.0–16.7.x | A8+ | DarkSword (Lara band) |
| 17.0–17.7.x | A9+ | DarkSword (Cofi tables) |
| 18.0–18.7.1 | A9+ | DarkSword (Cofi tables) |
| 26.0–26.0.1 | A9+ | DarkSword (Cofi tables) |

MIG-filter bypass / TaskRop machinery is gated to iOS 17.0+ (it is only needed
for 18.4+ and 15/16 attach uses the direct port path).

## Hard rules

- Never reintroduce PAC/PPL bypasses into the kernel-RW path — DarkSword is
  data-only; adding Titan/momentarius here is wrong by design.
- Preserve extmod-counter zeroing (task `vm_extmod_statistics` hygiene) — the
  calibration + zero must run around every `task_for_pid` style attach.
- **filedesc `fd_ofiles` band split (CORRECTED 2026-12-05, fix3)**: **0x20 on iOS
  15.x only**, **0x28 on iOS 16.x AND 17+**. The old "0x20 on all 15/16" rule was
  a misreading of Dopamine2 (whose base block covers 15.x; its 16.x code reads
  `proc_ro`-based paths). Authoritative 16.x evidence: kfd `dynamic_info.h`
  iPhone13,3/16.6 (`proc__p_fd__fd_ofiles = 0xF8` = p_fd 0xD0 + 0x28) and the
  kernelcache-verified A13 20G75 profile in `iOS-KernelExternal/vendor/darksword/offsets.m`.
- **proc `p_fd` = 0xD0 on 16.x** (xnu-8796 computed + kfd + A13 KC profile),
  0xD8 on 15.2+, 0xE0 on 15.0/15.1. Never unify these.
- **PAC rule (fix4, critical)**: `ucred.cr_label` is **PAC-signed on arm64e
  device kernels** — every pointer-field read in the bootstrap paths
  (`cr_label`, label per-policy slots, `t_tro`, `tro_proc`, list links) must
  go through `kread_ptr`/`kread_smrptr` (XPACI), never plain `kread64` +
  range check. XPACI is a no-op on arm64, so this is universal.
- **Pre-17 sandbox bootstrap**: `patch_sandbox_ext` prefers
  `proc_get_cred_label(proc_self())` and falls back to the **socket-cred
  bootstrap** (`kutils_cred_for_sandbox_bootstrap`): socket→`so_cred`→ucred
  (predicted offset ±0x40 scan, validated by `cr_uid == getuid()` and a valid
  label pointer). On 15/16 `proc_self` may be unavailable before XPF — the
  cred path needs neither proc_self nor allproc.
- **Pre-17 flow order**: on `gCofiIOSBelow17` the sandbox is patched BEFORE
  `init_xpf` (ESPInstallerViewController.ensureKernelExploit); after the
  escape, `grab_kernelcache` copies the kernelcache with plain file I/O
  (direct path) and only falls back to the vnode `v_data` swap. The 17+
  order (XPF first) is device-proven — do not reorder it.
- `get_vnode_by_fd` validates every hop (ofiles base / fileproc / fp_glob /
  vnode) with `is_kaddr_valid` and returns 0 on garbage; `grab_kernelcache`
  aborts cleanly if the fd vnode is 0. Keep these guards.
- Do not edit `ds.xcodeproj` by hand without keeping both targets (Cofi,
  CofiVPhone) in sync. NOTE: CI currently builds only the `Cofi` scheme;
  CofiVPhone is built locally (its resign step depends on an embedded
  provisioning setup).
- The committed `libxpf.dylib` is rebuilt from source by CI every run
  (arm64 + arm64e compiled separately from `src/xpf.c`, then lipo'd together).
  `Cofi/kexploit/kexploit_opa334.m` defines `kx_xpaci` locally (xpaci.h only
  supplies `__xpaci`/`gIsPACSupported` — do not import both wrappers again).

## CI

`.github/workflows/build.yml`: macOS runner → builds libxpf.dylib, builds the
Cofi target (arm64+arm64e, no codesign → ldid fake-sign), packages `Cofi.ipa`
with fail-fast Info.plist/executable checks; the full build log is uploaded as
an artifact even on failure. A good IPA is ~7.3 MB (app ~8.2 MB, universal
arm64+arm64e, MinOS 15.0) with `Payload/Cofi.app/Info.plist` present —
TrollStore "Parsing Error 302 / Unable to locate Info.plist" means the bundle
was packaged from the wrong directory (fixed 2026-12-05).
## 2026-12-05 16.6 crash (iPhone 12 (A14, iPhone13,2), bug_type 309) — root cause chain

Both .ips crashes (`645d7431` then `d64912f8`, EXC_BAD_ACCESS at 0x1 in
`early_kread` via `get_vnode_by_fd`) trace to the same chain:

1. iOS 15/16 have no `/private/preboot/Cryptexes/OS/...RestoreVersion.plist`.
   `open()` returned fd=-1.
2. `get_vnode_by_fd(-1)` computed `ofiles + 8*(-1)` — a valid-range kernel
   address — read garbage `fileproc` that passed a value-only guard, then
   `kread64(fileproc + 0x10)` hit an address that failed `is_kaddr_valid`
   inside `early_kread64` → intentional `*(int*)1 = 0` crash (SIGSEGV at 0x1).
3. fix2 (build B89C5552): copysrc falls back to an app-owned file;
   `get_vnode_by_fd` validates fd<0, self-proc anchor, and every read SOURCE
   address; `grab_kernelcache` aborts cleanly on bad anchors.

Lesson: value-only guards are not enough — `early_kread64` panics on the
SOURCE address when it fails `is_kaddr_valid`. Every kread in the vnode path
must have its source pre-validated.

fix3 (2026-12-05 evening) removed the 15/16 dependence on this chain
entirely: the sandbox is patched first via the socket-cred bootstrap and the
kernelcache is then copied with plain file I/O. The vnode path remains only
as a fallback for 17+ (device-proven) and for the rare case where the direct
open is still blocked.

fix4+fix5 (2026-12-05 evening): after fix3 the "activation failed" state came
from PAC-signed pointer fields (fix4 PAC-stripped every bootstrap read), and
the kernel panic (bug_type 210, copy_validate "kaddr not in kernel") came from
`is_kaddr_valid`'s loose prefix fallback accepting 0xFFFF...FF when the 15/16
bands left VM_MIN/VM_MAX unset. fix5 sets the exact kernel VA window from
xnu vm_param.h (VM_MAX fixed 0xFFFFFFFBFFFFFFFF; VM_MIN 0xFFFFFFDC00000000 for
arm64e A12+, 0xFFFFFFE000000000 for arm64 A8-A11) and caps every fallback.
**No PPL/PSC bypass is needed on 15/16** — DarkSword is data-only and never
touches PPL-protected regions; panics of this class are our own bad addresses,
not mitigations.

fix6 (2026-12-05 17:47 run): the sandbox policy's l_perpolicy slot index is
NOT fixed at [1] on 16.6 (device-proven: slot 1 held foreign data / -1).
Never hardcode l_perpolicy_sandbox. The patcher now probes slots 0..15 and
accepts only semantically-validated sandbox ext_sets (class names containing
"sandbox"), patches every FILE-type extension with a '/'-path to "/" +
read-write class, fills empty hash slots, and verifies with a real open()
before reporting success. extension_set layout is version-dependent: the
safe baseline is **9 type buckets** (18.6 is a 128-byte object), while some
15/16/18.3 builds expose **16**. The patcher probes slots 9-15 and only uses
16 when a real `com.apple.*` class node is present; never select the width
from the OS version alone. Do not install foreign pointers into a live ext_set.

fix7 (2026-12-06 morning run, donor: KeepSword `lara/kexploit/pe/sbx.m`
`ios16_sbx_escape` — the FFKRW-16 device-proven design): on iOS 16 the
sandbox escape is NOT label/ext_set surgery. Instead:
1. **Issue a REAL extension** via `sandbox_extension_consume_file` from
   libsandbox, then **transplant the container metadata pointers** from the
   /var/mobile container profile into the issued extension's ext node
   (`ext_node.meta` @ +0x50, `ext_node.meta_flags` @ +0x58, deep-copied at
   +0x30/+0x38/+0x40, extension data ptr replaced with the container's).
   A root-file ext without container meta FAILS the kernel ext validation on
   16.x — this is why fix6-style patches alone could not unsandbox 16.6.
2. **Rewrite the extension data path to "/"** and walk/patch the extension
   list itself (ext table at `sbx+0x08` walking `*ext`, NOT the sbx struct).
3. **18 hash buckets** in the 16.x ext structures (NOT 9, NOT 16).
4. Verify with a real `open("/var/mobile/.sbx16")` write+unlink before
   reporting success. On 17+ the fix6 label/ext_set path stays as-is; on 15.x
   the fix6 path remains the primary (16-only mechanics are gated by
   `SYSTEM_VERSION_LESS_THAN(@"17.0") && SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"16.0")`).
5. If the self label/ext_set resolves empty on any pre-17 version,
   `borrow_sandbox_ext` searches allproc (anchored on launchd pid 1) for a
   running app with a populated ext_set — per-field `kread_ptr` reads only.

fix8 (2026-12-06 11:12 run): the 16.6 chain reached the overlay with kernel
r/w + sandbox escaped + kernelcache copied — then died at Step 3
("failed to resolve dummy thread kobject"). Fix: Step 3 (SpringBoard
remote-call channel) is NON-FATAL on iOS <17 — the DarkSword memory provider
attaches directly via kernel r/w and never uses the channel; only the
SB-hosted overlay upgrade does. `esp_draw_overlay_initialize_in_session` now
proceeds with the local HUDMainWindow when the channel is down (window
renders while Cofi is foreground; SB hosting registers opportunistically).
The 18.4+-era dummy-thread hijack failing on 16.6 is a separate donor task:
lara/FFKRW's `kexploit/TaskRop/RemoteCall.m` (KeepSword zip, 16.x
device-proven, same EXC_GUARD + dummy-thread design, ip_kobject=0x48 etc.
confirmed identical) is the port reference. `KUTILS_VERBOSE`-gated
`[kutils] ipc … rejected` diagnostics are force-enabled on pre-17 during the
activation chain so the next log names the failing hop.

fix10 (2026-12-06 12:05 run): `platform-application` entitlements WITHOUT
`com.apple.security.exception.iokit-user-client-class` (IOSurfaceRoot,
IOSurfaceRootUserClient, AGX*) deny IOKit user-client opens for platform
binaries — `IOSurfaceCreate` (PurpleGfxMem OOB mapping) returned NULL and the
exploit aborted at Step 1. Donor: lara `Config/lara.entitlements`. The
entitlements file now carries the IOKit exception list; surface creation also
retries 3×. If it still fails after a fresh install, reboot the phone (leaked
PurpleGfxMem surfaces from crashed runs can exhaust the pool).
fix12 (2026-12-06 12:45 run): provider Step 4 failed invisibly — the provider
file did not import LogTextView.h, so none of its printf reached the chain
log. Now every resolution hop (sysctl errno, matched pid/comm, proc_find,
proc_find_by_name, proc_task, vm_map) is log_user'd, no sysctl match dumps
up to 40 process names, matching is exact→case-insensitive→substring both
ways, and the resolution retries 3×. If a future log says "no sysctl match",
read the dumped names — the game's real p_comm is right there; do not
hardcode guesses, extend the candidate list from the log.

fix13 (2026-12-06 13:19 run): two decode bugs. (1) The 15.x/16.x bands never
set `off_task_map` — provider read task+0 (lock word) as the vm_map. It is
0x28 (donor KC-verified). (2) `t1sz_boot` was 0 during the pre-17 ipc-table
decode even though XPF had just resolved T1SZ_BOOT=0x19 — nothing propagated
it. With t1sz=0 the kalloc-array decode used 1<<63 as zone mask → garbage
below the kernel floor; with t1sz=0x19, raw 0xffffffa65d7c4026 decodes to
0xFFFFFFE65D7C4000 (a normal general-kheap address — the encoded pointer's
bit-38 flip lifts it into the window). `init_xpf` now resolves
`kernelConstant.T1SZ_BOOT` into the global after XPF starts. Do NOT widen the
kernel VA floor for "data heap" — that theory was wrong; fix the decode.
fix14 (2026-12-06 13:39 run): the decode was right — 4 offset assignments in
offsets.m were comment-swallowed (15.x task_map ×2 + l_perpolicy_amfi ×2
inside `//` runs). All live again. Plus lara A13+/16.x thread overrides now
apply on iPhone 12 (A14): the old "A12 bridge" guard skipped every A13+
device, so 16.x ran 15.x thread offsets (t_tro/ctid/kstackptr/ast/machine).
Hard rule: one `;`-terminated assignment per line in offsets.m; after any
band edit grep-verify every `off_* =` in the touched band — a line-opening
`//` comment swallows everything after it.
fix15 (2026-12-06 14:03/14:06 runs): two independent device bugs decoded.
1) Overlay channel dead on 16.x: init_remote_call's thread loop reset to the
same first thread on every failure (retry_first_thread re-reads the queue
HEAD), so the walk never got past an idle/continuation thread whose
kstackptr is legitimately 0. Rule: on any per-thread failure advance to
task.threads.next (16.x head = task+0x58, circular list) — never "retry" the
same thread; walk cap now RC_THREAD_WALK_MAX_TRIES 32.
2) App-delete panic "Invalid/destroyed mutex @lock_mtx.c:161" (bug_type 210):
the control socket's corrupted icmp6_filter pointer points into the rw pcb;
on process death free() of that interior pointer corrupts the socket zone and
the next zone op panics. kexploit_terminal_cleanup must park BOTH filters
(rw + control, filter pointer + checksum) before closing fds. Deliverable:
Settings → "Safe Shutdown" (parks + exit(0)); SIGKILL from SpringBoard delete
has no callback, so users must tap Safe Shutdown before deleting.

fix16 (2026-12-06 14:32 panic): the freed-mutex panic on triangle press came
from the lara-guess `task_threads_next` (0x358) for 20G75/A14 — the walk read a
neighbour queue element as a thread. fix16 adds a kernelcache-verified 20G75
T8101 profile in the 16.x band (t_tro 0x370, ctid 0x418, kstackptr 0xf0, mutex
0x3a0, ast 0x340, task_threads_next 0x360, jop 0x160, rop 0x158, guard 0x318,
contextdata 0xa8), applied LAST, gated by
`kern.osversion == 20G75 && machine ∈ {iPhone12,1, iPhone13,2}`.

fix18 (2026-12-06 15:49/15:56 runs): menu kill-switch + vm-walk hardening. The SB-hosted ESP
menu is dozens of EXC_GUARD hijack cycles; on pre-17 it zeroed the channel vm map under the
250 ms poller (guarded kread → Cofi crash, BUG-024) and hung SpringBoard to the watchdog on
another run (BUG-025). Rule: on iOS <17 the ESP menu is fully local (`ESP/ESPMenuLocal.m` —
plain UIWindow, zero kernel/remote involvement, same renew.* keys); the SB-hosted menu stays
17+-only. And every kernel vm walk fed from app state must `is_kaddr_valid` its map pointer
BEFORE the first guarded read (`vm_map_iterate_entries`, `get_shmem_for_page`,
`vm_map_remote_page*`, provider `mapPage`) — "channel dead" must degrade to a failed read,
never to a guard panic.

**Standing rules (additions):**
- **Bug journal is mandatory**: every new failure (panic, crash, silent logic
  failure, broken build, regression) gets an entry the same session it is
  diagnosed in `docs/BUGJOURNAL.md` — how it manifests, evidence, root cause,
  fix, status (`OPEN` / `FIXED-UNVERIFIED` / `FIXED`), lesson. Never delete
  entries; append follow-ups. Release-table LC_UUIDs must come from the actual
  shipped IPA (fat-slice UUID extraction, bytes-big-endian), not from memory.
- **Per-device offsets via profiles, never silent globals**: thread/proc
  layouts differ per SoC generation (A12 vs A13 vs A14 differ by +0x8/+0x10 on
  16.x). New device evidence → a new `sysctl`-gated profile block in
  `offsets.m` (fix16 pattern), then verify with `tools/kcverify/` against the
  real kernelcache when possible.
- `tools/kcverify/` — kernelcache-driven verification pipeline (blacktop/ipsw
  download → extract → checklist → profile). Heavy downloads run on the user's
  machine, never inside the sandbox.

## 2026-12-06 15:xx rc16 verify + PAC'd action ports (fix17)

Two bugs decoded from the 13:58 chain log (see BUG-023):
- Exception ports are plain receive rights → `ip_kobject == 0`; the rc16
  verify must compare against `task_get_ipc_port_object` (the ipc_port
  pointer), never the kobject.
- On 16.6 the kernel PAC-signs ipc_port pointers stored in exception actions
  (PAC bits [63:38]; e.g. `0xafe8ee686f89d150` ↔ raw
  `0xffffffe86f89d150`). `__xpaci` cannot reconcile that pair — comparator is
  lara's nativestrip (`& 0x7FFFFFFFFF`), implemented as `rc16_ptr_matches`.
- While a shared-dummy transplant is live, never call
  `thread_set_exception_ports(dummy, 0, …)` — it zeroes the SHARED actions
  array and blanks the target's EXC_GUARD slot (unhandled EXC_GUARD → crash).
fix17 (run 47649471830): rc16 verify was a false-negative — exception
ports are plain receive rights (ip_kobject=0), so the kobject-based expected
value never matched; and 16.6 kernel PAC-signs ipc_port pointers inside
exception actions (bits [63:38]) which xpaci cannot strip. Fix: verify via
task_get_ipc_port_object + lara nativestrip (`& 0x7FFFFFFFFF`) comparator;
skip the dummy `thread_set_exception_ports(…, 0, …)` clear while the
shared-actions transplant is live (zeroing a shared array blanks the
target's EXC_GUARD slot and turns the next inject into an unhandled crash).

## 2026-12-06 23:00 iOS 18.6.2 zone overflow during sandbox patch (fix21)

BUG-029: a 16-slot sandbox `extension_set` loop wrote a 32-byte class-node
block at `ext_set+0x68`; on 18.6 the set is a 128-byte nine-bucket object, so
the write crossed the element end and panicked in
`zone_element_bounds_check`. Fix: use 9 buckets as the safe baseline for the
17-26 matrix, probe slots 9-15 for a real `com.apple.*` class node, and use 16
only when that probe succeeds (covers 15/16/18.3 16-slot builds). Class nodes
must be 0x20-aligned; interior writes use `kwrite_zone_field` (align down +
read-modify-write). Never select the width from the OS version alone: 18.3 is
16-slot while 18.6 is 9-slot. CI run 47679882980 built
`releases/Cofi-2026-12-06-fix21.ipa` (arm64 `5EABA66B-E93E-35CA-90E4-ABAC9B6A9865` /
arm64e `50C468C5-48F5-38D2-9337-F672BA2A1F14`); device run still pending.

## 2026-12-06 17:17 menu init off-main-thread (fix20)

BUG-027: the local menu "failed -1" on 16.6 — `espMenuButtonTapped`
dispatches onto a background QoS queue (right for the 17+ SB-hosted path),
and `esp_menu_local_initialize` built UIWindow/made it key+visible on that
background thread → UIKit "Call must be made on main thread" exception,
caught by the init try/catch → returned -1 with no menu.
Fix: `esp_menu_local_initialize`/`esp_menu_local_stop` hop to the main
queue via `dispatch_sync` when called off-main (return code stays accurate).
Also fix20: all duydzne / t.me contact fields are blanked (README, HANDOFF
notes, Settings row, Telegram card opens nothing while `DSSupportURL` is
empty) — the maintainer re-adds their own contact in
`ESPInstallerViewController.m` (`DSSupportURL`/`DSSupportHandle`).
`docs/RESOURCES.md` now carries the full donor/resource registry.

## 2026-12-07 fix23 notes (silent aim / menu button / extmod)

- **Silent aim is a writer thread, not a per-frame write.** The game samples
  the shot ray on its own fire tick, which falls between render frames. Keep
  `SilentWorker` refreshing `PlayerLastAimInfo + HitInfoRayDirection` inside
  the fire window and recompute the direction before every burst write. Do
  not collapse it back into `TickSilentAim`.
- **A menu button must open a visible panel.** The ESP Configuration
  top-right `slider.horizontal.3` item calls the same handler as the
  "Open ESP Menu" row; on iOS <17 the handler must call
  `esp_menu_local_show_panel()` after a successful init. A floating ⊕
  trigger with a hidden panel is not feedback.
- **extmod has no static gap from `task_can_transfer_memory_ownership`.**
  Only the device-proven 20G75 `task+0x438` is pinned. Every other band
  resolves at runtime from self `TASK_EXTMOD_INFO`; a failed pre-sandbox
  attempt must retry after a cooldown, never latch `state=2`.
- **Transport proof is in the log:** `DarkSwordMemoryProvider` prints
  `transport=kernel-rw (proc->task->vm_map; no task_for_pid/vm_read/vm_write)`.
  A repo-wide grep must stay clean of `task_for_pid` / `vm_read` / `vm_write`
  calls in the game I/O path.

fix23c/fix23d (2026-12-07): the fix23b device log showed the local ESP menu
logging `running — trigger + panel visible` while nothing appeared. The app is
scene-based (`SceneDelegate`); a manually created `UIWindow` that is never
assigned to a connected `UIWindowScene` is invisible even with
`makeKeyAndVisible` and `hidden=NO`. **Rule: every manually created window in
this app must set `window.windowScene` to the foreground-active scene (and get
a transparent root VC) before showing.** On 16.6 the local menu lives in the
BlackSword app process, so it only appears while BlackSword is foreground; it
cannot float over Free Fire (the SB-hosted menu is 17+-only by fix18).
Silent aim now reads `HitInfoStartPosition` from the live aim-info at write
time and opens the fire window on `IsPrepareAttack` too. fix23d adds a
once-per-second `[SILENT] write info=... dir=... cur=... ok=...` line: use it
to tell a failed provider write (`ok=0`) from the game overwriting the ray
(`cur` never tracks `dir`) from a fire-window/offset problem.

fix23e (2026-12-07): the local menu must never be a plain full-screen
`UIWindow` with a transparent root view — that swallows every touch (BUG-034).
`ESPMenuLocal` now uses `ESPMenuPassthroughView` (hitTest returns nil for
itself) and the donor `HUDMainWindow` recipe: private overrides
(`_isSystemWindow=YES`, `_isWindowServerHostingManaged=NO`, `_isSecure=YES`,
`_shouldCreateContextAsSecure=YES`), `windowLevel=10000010`, and
`SBSAccessibilityWindowHostingController
registerWindowWithContextID:atLevel:`. The hosting call is wrapped in
`@try/@catch` and falls back to the local window. Silent aim also writes
`PlayerLastAimInfoAlt` and logs `[SILENT] aimQ=...` once per second: the fix23d
log showed `cur == dir` (the primary slot really is written), so the remaining
question is whether the game consumes `HitInfo+0x40` or the player's
`AimRotation`.

## 2026-12-07 silent transport / HUD donors (fix23i/fix23j)

- **HitInfo probe**: Free Fire builds differ. Minhduchehe (FF) uses
  `HitObjectInfo` 0xDC8 / alt 0xDD0 with origin `+0x4C`, direction `+0x40`,
  **normalized**, 2 writes/iter, primary only. The Good donor uses
  0xE50/0xE58. `FeatureController` now probes all four and picks the first
  with a live `+0x4C` origin. Do not assume one offset covers all builds.
- **Write transport**: DarkSword `vm_map_remote_page` maps the entry's
  object; if the game's PTE uses a COW shadow, the write lands in the shadow
  and the game never sees it. fix23i adds a donor `processor_set_tasks`
  task-port fallback (`mach_vm_write`) — **not** `task_for_pid`. Log line
  `[SILENT] write ... via=taskport|krw` says which path won.
- **Menu level**: `SBSAccessibilityWindowHostingController` must be
  registered at the donor `kHUDLevel` 10000010, not `UIWindowLevelAlert+100`
  (2100). A 2100-level window stays below the game.
- **Original app modes** (`External-iOS-App`): `Kernel` = kernelcache +
  `post_kernel_exploit` (kernel r/w); `User` = `task_for_pid` +
  `vm_read_overwrite`/`vm_write` (`Memory.cpp`). We use the kernel-rw mode
  only; the task-port fallback exists solely because the kernel-rw remap can
  miss a COW shadow.
- **HUD process donor**: Minhduchehe `esp/hud/HUDApp.mm` runs a separate
  `-hud` process (`HUDMainApplication`, `BKSHIDEventRegisterEventCallback`,
  `AXEventRepresentation`, `TSEventFetcher` re-inject). That is the correct
  over-game menu architecture: the HUD owns all touches and forwards the
  non-HUD ones to the game. Our UIKit `UIWindow` menu cannot do that.
- **DarkLQ overlay donor**: commit `2e936e4f` (SpringBoard remote WKWebView +
  WebSocket server) shows the alternative: full-screen ESP webview with
  `interactive:NO`, menu webview `interactive:YES` hidden until opened, small
  FAB webview. It also removed a blocking `scrollView` call from the main
  thread and lays out the window before attaching the overlay.

## 2026-12-07 BUG-057 — extmod ground truth + the clean-client rule

`vm_extmod_statistics` has exactly six counters (`task_for_pid`,
`task_for_pid_caller`, `thread_creation`, `thread_creation_caller`,
`thread_set_state`, `thread_set_state_caller` — xnu-8019
`osfmk/mach/vm_statistics.h` + `osfmk/kern/extmod_statistics.c`). There are
no vm_read/vm_write/vm_region/remap counters; cross-task `mach_vm_read` /
`mach_vm_write` never bump them. `TASK_EXTMOD_INFO` zeroing is deleted
(fix23u) and must never return: the counters are monotonic, a decrease is
itself tamper evidence, and under the kernel-rw-only transport the game's
counters are always zero anyway. A detection argument must be checked
against the exact kernel header/struct before any stealth engineering
starts — the IOS_DETECTION.md table that drove fix23m–fix23t was wrong
(corrected 2026-12-07).

The `FreeFire.app` bundle uploaded for analysis (1.132.1) is a **TrollFools
mod**: `CydiaSubstrate.framework` + `.troll-fools` marker,
`RESET GUEST FFTH.dylib` (`@FAKHERDDIN5`, `GarenaMSDKBind`→`ResetGuest`),
and a patched `DataDomeSDK` (LC_LOAD_WEAK_DYLIB → `RESET GUEST FFTH.dylib`,
embedded "TrollStore 2 iPhone Certification Authority" signature, original
kept as `.troll-fools.bak`). It is NOT a clean-client reference. Any
detection test must use a fresh App Store install + fresh guest account on
a device that never had the TrollFools mod, ESP-only first (BUG-057 control
protocol). The game's own client-side stack (from UnityFramework +
global-metadata.dat): ffantihack/AntihackSDKManager + Tss reports over
RUDP, EMULATORCHECK proto, DataDomeSDK, AppsFlyer isJailBroken flags,
DCAppAttestService, Cydia/Substrate path probes, GGP_getFFSecurityInfo.

## 2026-12-07 fix24 — divergence-at-rest rule + early rename

- **Silent aim writes only inside the fire window.** On the firing 1→0
  transition the worker writes back the captured pre-burst game values and
  logs `[SILENT] restore targets=N ok=M`. Never reintroduce idle writes: a
  field we mutate at rest is a standing integrity mismatch against the
  player's view rotation.
- **Rename p_comm at the first moment kernel write exists**
  (kexploit_opa334, right after "[OK] Kernel memory r/w acquired"), not at
  provider init — Free Fire may already be running while the exploit chain
  spends seconds establishing r/w (device log: FF pid 5315 < BlackSword pid
  5326). The provider rename stays as the second net.
- `p_flag 0x4004004` (P_LP64|P_TTED|P_PLATFORM_BINARY) is IDENTICAL for the
  tool and Free Fire — P_PLATFORM_BINARY is normal for App Store apps and is
  not a signal. Don't engineer against it.
- Donor repos 33e/mizze-kernel-mk211 + 33e/ffvn-kernel-tipa are
  in-game-injection anti-detect layers (see docs/RESOURCES.md); nothing in
  them applies to our external kernel-rw transport. Don't port their hooks.

## 2026-12-08 fix25 — live-path rule + CPU budget

- **The live silent writer is `SilentAimDonor.mm`'s `Worker`** (started from
  `SilentAimDonorRun` via `TickSilentAim`). `FeatureController`'s
  `SilentStartIfNeeded`/`SilentWorker` machinery has no callers and is dead
  code — do not add behavior rules there without also enforcing them in the
  donor worker (BUG-060).
- **Kernel-rw write loops need an explicit sleep budget.** The cpu_resource
  watchdog kills at 80% of one core over 60 s; the donor worker's old
  64-round zero-sleep loop burned 87% and got the app SIGKILLed mid-match,
  which also respringed SpringBoard via the orphaned SB-hosted overlay
  context. Current budget: firing burst ≤6 rounds/8 ms, idle = no writes,
  sync bursts 3/0/1. `Cofi/Core/CpuGuard` (`FeatureCpuThrottled()`) raises a
  throttle flag at >65% one-core CPU — hot loops must honor it.
- **Divergence-at-rest now enforced on the live path:** the donor worker
  writes nothing outside the fire window; the game re-claims its own ray.

## 2026-12-09 fix33 — base-scan anchor must be kernel TEXT (BUG-065)

- **`is_kaddr_valid` proves "in the kernel VA window", NOT "mapped".** The
  15/16 kernel-base walk reads `g_kernel_base` through the getsockopt
  primitive, which faults (kernel panic) on an unmapped source. The
  kernelcache has boot-only segments just below `__DATA` — `__PPLDATA`,
  `__KLDDATA`, `__PRELINK_INFO` — that are unmapped at runtime, so a
  downward scan started from a `__DATA` pointer falls into them
  (device: `far=0xfffffff0175f4000` = `__KLDDATA` on 16.6/20G75).
- **Never accept a data pointer as the base-scan anchor.** The proto walk
  must yield a `__TEXT_EXEC`/`__DATA_CONST` pointer. `protosw_text_ptr()`
  enforces this via the slide-independent `|cand - proto|` gap
  (`[0x180000, 0x3000000]`): real `pr_input/pr_output/...` are megabytes
  from the `__DATA` protosw; `pr_usrreqs`/`pr_domain` are KiB from it.
  The struct-scan fallback additionally requires TWO clustered text-like
  pointers before trusting one; otherwise fail cleanly.
- **Verification tool:** the exact kernelcache can be range-extracted from
  the IPSW without downloading the whole 6.8 GB file (zip central directory
  via HTTP ranges → `kernelcache.release.iphone13` entry → IM4P → LZFSE).
  Segment layout (unslid, rel to fileset base): `__TEXT` 0, `__PRELINK_TEXT`
  0x8000, `__DATA_CONST` 0x890000, `__TEXT_EXEC` 0xd70000, `__PRELINK_INFO`
  0x32cc000, `__PPLDATA` 0x3484000, `__KLDDATA` 0x3488000, `__DATA`
  0x348c000. The 20G75 ICMPv6 protosw sits at fileset+0x3497cc0; its
  `pr_usrreqs` field at `+0x48` is the `__DATA` pointer that fix32 wrongly
  accepted.

**fix33a (universal):** the base-anchor gate is layout-relative
(`|cand-proto|` in 64 KiB..128 MiB), not 20G75-specific; the whole
socket->proto->pr_input chain and the 17+ kalloc_type_view chain are
retried; the Mach-O scan is capped at 8192 pages and re-samples magic/
filetype. Apply the same rule to every base-discovery path: the anchor must
be provably mapped, retries must cover the whole chain, and the downward
scan must be bounded.

## 2026-12-13 fix81 — weapon icon/name tables are generated, never hand-edited

`Cofi/ESP/WeaponGlyphs.h` and `Cofi/ESP/WeaponNames.h` are generated from the
game's own `WeaponTable` by `tools/weapondata/` (`extract.py` reads the
FreeFire bundle with UnityPy, `gen_headers.py` emits both headers from
`tools/weapondata/weapons.tsv`). Rules:

- **Icons are keyed by the game's hud icon name**, not by weapon id. All
  variants that share an icon (M4A1 / M4A1-I / -II, the -9th evolutions, ...)
  therefore render one silhouette. Do not add per-id glyph guesses for a
  weapon whose hud icon is already mapped.
- **A device-proven glyph always keeps its codepoint.** New ids inherit
  `hud -> glyph`; icons with no matching silhouette in `weapon_icons.ttf` get
  an explicit closest-class entry in `HUD_ALIASES` (blade, blunt, LMG, GL,
  sniper, rifle, SMG, handgun, incendiary). Never map a weapon to a glyph of a
  different class just to avoid a blank.
- **Names come from the game localization** (`WorkshopIconLibrary.IconKey` ->
  `loc_id` key order -> `loc_en`/`loc_ru` value). A shipped name that only adds
  a variant suffix (`M4A1-I`, `GROZA-X`, `Kar98K-II`) is kept; everything else
  is replaced. `KEEP_NAMES` holds the few variants the shared icon key cannot
  express (`Double-Vector`).
- `WeaponTable` binary layout (for future re-extraction): `[u64 unknown]
  [u8 ncol]` then `(u8 len, name, u16 type, [u8 csv_sep])*ncol`, then rows with
  no row header. Type low byte: 1/2 = int32, 3 = f32, 4 = bool (1 byte),
  5 = string (u8 len), 8 = int list, 10 = float list, 12 = string list (all
  lists are u8 count + elements). The leading u64 is **not** a row count
  (it reads 2574 while the file holds 732 rows); parse until EOF.

## 2026-12-13 fix82 — one icon per weapon family, throwables included

The fix81 table still let two different weapons land on one silhouette: MP40
(15) and Scorp (814, hud `Icon_HUD_EVO3`) both rendered `0xE064`, because the
generator seeded `hud -> glyph` from whichever id it saw first and then kept a
hand-written per-id entry for Scorp. A shared glyph is only correct for
variants of the same weapon.

Rules now enforced by `tools/weapondata/gen_headers.py`:

- **`tools/weapondata/families.tsv` is the only `hud -> glyph` source** (101
  weapon families for a 117-glyph font). Edit that file to change an icon;
  never add a per-id glyph by hand.
- **Two families may share a codepoint only when they are the same weapon.**
  The allowed sets live in `SHARED_GLYPHS` (Hammer variants, FO12/M1216,
  doggun/MUSP, the launcher class). The generator exits non-zero on any other
  collision, so a wrong icon cannot ship silently again.
- **Throwables have their own table**: `tools/weapondata/grenades.tsv` (49
  ids, names from the game's `GrenadeTypeSetting` CSV) gives frag / flash /
  smoke / freeze / flame / gloo-wall / landmine / EMP their own silhouettes
  and replaces the old Portuguese names (`Granada`, `Bomba Congelante`).
- **Variants still share one icon on purpose** — M4A1 / M4A1-I / -II carry the
  same hud icon in the game itself, so one silhouette is the correct display.

Real Free Fire art is not reachable from the shipped archive: the UI atlases
(`Icon_HUD_*`) live in ArchiveStorage-encrypted UnityFS bundles, and the AES
key is not a printable 16-byte window in `global-metadata.dat` (3.98M
candidates tested) nor in `UnityFramework` (0.96M). Extracting the real icons
needs that key (a memory dump of the running game); with it the font can be
rebuilt as a colour `sbix` font with one glyph per weapon instead of the
117-glyph `csgo_icons` silhouettes shipped today.

## 2026-12-13 fix83 — weapon icons come from the game's meshes

- **Icon rule: the picture must be rendered from the game's own asset.** The
  `csgo_icons` font (`tools/weaponfont/weapon_icons.ttf`) is CS:GO art and is
  never a valid weapon icon; guessing its glyphs by class produced Scorp->M249
  and M7->a gun Free Fire does not have (BUG-083).
- `tools/weapondata/gen_icon_atlas.py` renders `1P_PW_*` meshes (unencrypted
  `optionalab_weapon_*` bundles) to `tools/weaponicons/*.png`, packs
  `WeaponIconAtlas.h` (960x400, 27 tiles) and `WeaponIconIndex.h` (351 ids).
  Re-run it after touching `models.tsv`.
- `ESPDrawPacket.weaponIcon` (magic `ESP6`) carries the 1-based atlas tile;
  `ESPDrawOverlay` blits it before the weapon name. Weapons without a mesh show
  no icon — never substitute another weapon's silhouette.
- The encrypted bundles (remaining models + the 2D `Icon_HUD_*` atlases) need
  the ArchiveStorage key, which is derived at runtime: a full 16/24/32-byte
  window scan of all 1.27 GB of app payload including the UnityFramework
  binary found nothing. A memory dump of the running game is the way in.

## 2026-12-13 fix84 — icon table = OpenBrMods, no class fallback

- `Cofi/ESP/WeaponGlyphs.h` is the **OpenBrMods GunData** table (106 ids,
  `f80ca90`). Do not regenerate it from `families.tsv` (that path produced
  BUG-083's wrong pictures).
- `esp_category_glyph()` is gone: a weapon id missing from the table shows its
  name only. Never substitute a class silhouette — the user reads it as the
  wrong weapon.
- `tools/weapondata/gen_icon_atlas.py` + `tools/weaponicons/` are the real-art
  path (game `1P_PW_*` meshes) and are intentionally unused until the encrypted
  bundles can be decrypted.

## 2026-12-13 fix86 — icon rule, final

- Weapon icons are the **OpenBrMods table only** (`WeaponGlyphs.h`, 106 ids).
  Do not extend it with guessed codepoints: the `csgo_icons` font has no glyph
  names, so every "looks like an SMG" pick is unverifiable (BUG-083, fix85).
- A weapon id without an entry shows its name alone. No class fallback.
- Real art for the rest needs the game's own icons/models (encrypted bundles).

## 2026-12-13 fix87 — No Recoil / Spread

- Recoil lives in `WeaponGunFeelProfileData` (dump TypeDefIndex 11548), reached
  at `weapon+0x4A0` (chain: `Player+0x740 -> +0xA0 -> weapon`). Never write the
  TssSdt weapon stats (`IEHAIBNHEHC` 0x268, 0x4A8, 0x628).
- `renew.noRecoil` zeroes the recoil scales/maxima and clears `enableRecoil`
  (0x214) / `enableVisualRecoil` (0x215); `renew.noRecoilSpread` (0-100)
  multiplies the spread values. Originals are snapshotted per profile (6 slots)
  and restored on toggle-off / `FeatureReset` — restore needs the write domain
  momentarily armed, because turning off the last feature disarms it.
- `dump/ob55/dump.cs` is committed at `bf60cf6` only (not in the tree); pull it
  with `git show bf60cf6:dump/ob55/dump.cs > /tmp/dump.cs` before offset work.

## 2026-12-13 fix89 — gun entity offset + "never scan-and-write"

- The live gun is `Player+0x17E8` (`Player.FCKONEHNLHP`, TypeDefIndex 31767,
  type `HBIBDMMOOOK`). `Player+0x740 -> +0xA0` is a `CDMMCIIFHGM` item-on-hand
  and is NOT always the gun — treat it as a fallback and validate any weapon
  object through `+0x768` (UGCWeaponRepItem) with a plausible weapon id.
- Never write through a pointer found by heuristic scanning. fix88's
  content-validated scan matched random heap objects and corrupted them (lost
  fire button, crash on weapon switch, BUG-085). A content check may only veto
  a dump-verified pointer.

## 2026-12-13 fix90 — no recoil = weapon+0x548 (OpenBrMods), profile is dead here

- `WeaponGunFeelProfileData` at `weapon+0x4A0` is **null on this build**
  (gun-feel disabled) — scaling it does nothing. The working switch is the bool
  at `weapon+0x548` (`NoRecoilFlag` in LegiteriumZ/OpenBrMods, `public bool` in
  the OB55 dump). `weapon+0x4A8` is the TssSdt weapon-info object.
- Resolve the gun with the ESP chain (`config +0x98`, `category +0xC8`,
  `id +0x68`); `Player+0x17E8` alone and the inventory item alone are not
  reliable.
- Spread slider = multiplier on the live `HitInfo` scatter (`+0x5C`), captured
  and restored per slot.

## 2026-12-13 fix91 — iOS takes the legacy shake path; no recoil = aim freeze

- The iOS OB55 build never runs gun feel: `StartGunFeelSpringRecoil` has zero
  call sites in `UnityFramework`, `StartCameraShake` has three. `weapon+0x4A0`
  (profile) and `+0x498` (runtime) are null; `weapon+0x548` is a constant 1.
- No recoil is therefore implemented by holding the aim quaternion
  (`Player.m_CurrentAimRotation` 0x1A8C + 0x614/0x628) at its pre-burst value
  while `PlayerUGCStartFiring` (0x259) is set.
- OpenBrMods is an Android/BlueStacks menu — its offsets must never be copied
  into the iOS path without a call-site/offset check against our own binary.
- `tools/`-less call-site scanning recipe: decode `bl` (0x94000000, imm26
  sign-extended) over __TEXT; `__TEXT vmaddr = 0` in this dylib so RVA == file
  offset.

## 2026-12-14 fix153/fix154 — dump.cs is the reference, no blind probes

- **Long Range is deleted.** Its weapon scan (`+0x500..0x640`, `+0x890..0x930`,
  "any float in 20..500 → 1000") wrote bullet speed and spread, not range, and
  is the standing suspect for BUG-064 ("no bullets after two respawns").
  Do not reintroduce a probe-and-write-anything feature.
- **`docs/OB55-DUMP-MAP.md` is generated from `dump/ob55-20261207:dump/ob55/dump.cs`**
  by `tools/dumpmap/extract.py`. Every offset this app uses is cross-checked
  there. New offsets come from that file, never from a scan.
- **The game moves entities through `Transform`.** `Entity.set_Position`
  (`0x6B49E10`) resolves the transform via vtable slot `0x1e8` and writes it;
  `Player.ForceMoveByClientHit` (`0x562D798`) and `APICCTTeleport`
  (`0x562BBD0`) both tail-call the same `Transform.set_position`
  (`0x6D47D90`, `transform+0x10` object, `+0x18` index, `+0x20` access).
  A feature that writes a transform matrix directly is fighting that path.
- **Magnet writes the entity root** (`Player+0x58` = `Entity.m_CachedTransform`),
  not a bone: no avatar deformation, no stale bone pointer after a respawn.
  Target = enemy XZ + the enemy's own Y (a camera ray's Y is the ground).
  Pull speed is capped (`kMagnetMaxSpeed`), never an instant teleport.
- **Ghidra**: `tools/ghidra/Targeted.java` decompiles by il2cpp RVA on a
  no-analysis import; `.github/workflows/ghidra.yml` fetches the binary and
  `script.json` from the dump branch by itself and runs on any push to
  `tools/ghidra/**`. Full auto-analysis of the 208 MB binary exceeds a normal
  runner's budget — the post-scripts still run when the analysis timeout hits.

## 2026-12-16 fix184 — branch `ob56-rebuild` (rollback base) + 1.135.1 table

- **Base of the current line is `7706ac4`** (branch `ob56-rebuild`). The
  fix23–fix183 line is frozen on `fix/panic-20261209-resetcounter`; do not
  resurrect its build gate (`GameBuildOffsetsMatch`) or its overlay
  secure-mode self-suspend.
- **Dump for this line: branch `dump/ob56-20261216`** — FreeFire 1.135.1
  `UnityFramework` (thin arm64, RVA == file offset), `global-metadata.dat`,
  `dump.cs`, `script.json`, `il2cpp.h`, `DummyDll`, `dump56.sqlite`, and a
  README that maps every verified offset to the instruction it came from.
  `gunzip -c UnityFramework.bin.gz > /tmp/UF.bin` before running `tools/ufre`.
- **Aim info is `Player+0xF18` (primary) / `+0xF20` (aux)** — the fields
  `get_LastAimingInfoFromWeapon` / `get_LastAuxAimingInfoFromWeapon` load.
  `0xBB8/0xBC8` are `HitObjectInfo` copies: never probe them as aim slots and
  never choose a slot by "most recently changed" (BUG-179).
- **Weapon chain: `Player+0x678` (`ActiveUISightingWeapon`, LLKBKJNHFAO) or
  `Player+0x7C0` (`InventoryManager`) → `+0xA0`.** The weapon's rep item is
  `+0x608`; fire interval `rep+0x208`, repeat `rep+0x230`; gun-feel profile
  `weapon+0x328` (+ holder `+0x320` → `+0x18`/`+0x20`).
- **Type-check before writing.** On 1.135.1 `weapon+0x548` is an `Animator`
  pointer and `weapon+0x628` a string — writing the donor's bool/float there
  corrupts memory. The `*Valid` flags in `GameOffsets.h` exist for this and must
  stay `false` until a dump names a replacement.

## 2026-12-16 fix185 — OB56 audit rules (offset truth, no placeholders)

- **The dump's `fields.offset` is per declaring class, not per merged layout.**
  A class's own table mixes `static` fields (offsets inside the static block)
  with instance fields. Read a field only after confirming the *declaring*
  class: e.g. `Player+0x70` is `ReplicationEntity.m_PRIDataPool` inherited
  through `AttackableEntity → COWReplicationEntity`, while the `Player` table's
  `0x70` entry is a static event. Same trap on `Player+0x5F0/0x5F4` (bool/float
  pair, not HP).
- **Every offset gets its getter disassembled, not just the field table.**
  `get_IsReallyDead` → `![player+0xB04]`; `GetAimRotation` → `[x19,#0x68c]`;
  `UMASkeleton.GetBoneTransform` → returns `BoneData+0x10`, writes the frame to
  `BoneData+0x20`, and the bone hash lives on `BoneData+0x18` →
  `UMATransform+0x40` (parent +0x44). Field tables alone cost four bugs
  (BUG-182..185).
- **No placeholder constants.** `X = 0x0ULL` reads the Il2CppObject klass
  pointer; `X = 0x7C` on a class with `Material[]` at 0x88 reads padding. If a
  field does not exist in the dump, delete the constant and the code path —
  never leave it "gated".
- **Gates are not safety.** `WeaponNoRecoilFlagValid=false` still shipped a
  `RestoreNoRecoilFlag()` call that could write a bool into the weapon
  `Animator` at 0x548. When a knob is wrong, delete the write.
- **The header must stay closed:** every `GameOffsets::X` used in `Cofi/` is
  declared, and every declaration is used (only `ExpectedGameVersion` may be
  unused). Check it before every build with a grep-based diff of
  `inline constexpr` names against `GameOffsets::` uses.

## 2026-12-16 dump provenance — v31 stride is 40, the index is lossless

- **`Il2CppMethodDefinition` on metadata v31 is 40 bytes** (`nameIndex,
  declaringType, returnType, returnParameterToken(31+), parameterStart,
  genericContainerIndex, unknown24(31+), token, flags, iflags, slot,
  parameterCount`). Upstream 6.7.46 already has `returnParameterToken`;
  `tools/il2cppdb/v31-methoddef-40b.patch` adds `unknown24`. A 36-byte read
  silently shreds the method table (stock `dumper.zip` build: 50 ×
  `ERROR: Some errors in dumping`, `dump.cs` truncated).
- **The OB50/OB55 FF fork (`ob56/dumper.zip`) cannot dump v31** — version gate
  ≤29, wrong `CodeRegistration` (`0xb10bde8` vs `0xb10bdd8`) and an
  `Il2CppDecompiler` crash. Do not use it for OB56; use 6.7.46 + the patch.
- **Completeness test, not row-count intuition:** metadata ↔ `dump.cs` must be
  1:1 on typedefs (44 575 for OB56) and `dump.cs` ↔ sqlite must diff to zero.
  Field counts are lower than metadata by design (`const`/`static` have no
  offset). Full audit: `docs/OB56-DUMP-COMPLETENESS.md`, BUG-186.

## 2026-12-17 fix198 — spread: the cone gate, and the real camera spring

Device log `BlackSword-log-20261217-010216.txt` proved three things at once:
`[RECOIL] ... feel=0x0 profile=0x0` (the gun-feel calculator/profile are **null**
on the inventory weapon the fire code uses), `[RECOILP] fwd == ray` in every
sample (the no-recoil ray write reproduces the value the game already had), and
no `[RECOIL] scatter` line at all (`UGCWeaponRepItem` only exists on UGC
weapons).

Durable rules from this:

- **`WeaponGunFeelProfileData` has readable field names** — read them instead of
  guessing: `enableRecoil` 0x214, `enableVisualRecoil` 0x215,
  `enableLegacyCameraShake` 0x217, `enableGunFeel` 0x218, **`enableSpread`
  0x21A**, `enableAdsSettle` 0x21C, plus the whole `hipSpread*` / `adsSpread*`
  table. `enableSpread` is the cone gate: recoil off + spread on still walks the
  shot off the crosshair.
- **Never scale the spread table by a user slider.** "No recoil" means the cone
  is zero; `recoilControl/100` at the default 100 left it vanilla-width.
- **The shot direction is the camera rotation**, not the aim rotation:
  `OJEPLDGCFEF.HEFLKBBPKOD` → `CameraControllerBase.get_TargetCamera` →
  `Transform.get_forward`, fed into `NCDPPPKFHHO.MOPLNHJHDOH`. `Player+0x68C`
  is only the input aim; `Player+0x5C8` is a per-frame *copy* of the camera
  rotation written by `Player.UpdateAiming`.
- **`CameraControllerBase+0x48` (`NNBIBGIFEJP`) spring layout**: Vector2 applied
  kick @0x34, Vector2 target @0x3C, floats 0x44..0x50, flags 0x54/0x55,
  Vector2 accumulators 0x58/0x60/0x68. The old 0x38/0x48 pair straddled two
  different Vector2s (Y of one, X of the next) and could never read as a kick.
- **Log the pointer, not the write count.** `writes=5504 fails=0` was true and
  meaningless while the profile pointer was null.

## 2026-12-18 offset truth: xnu source layouts + on-device self-test (fix238/239)

- `tools/kcverify/xnu_offsets.py <xnu-src>` prints the real arm64 struct
  layouts for proc/proc_ro/task/thread/filedesc/ucred/label/vnode/socket/inpcb
  from an xnu tree, with clang only (no kernelcache, no macOS SDK, no `ipsw`).
  Trees: `xnu-8019.41.5` (15.0/15.1), `xnu-8020.140.41` (15.4-15.8),
  `xnu-8792.81.2` (16.0-16.3), `xnu-8796.141.3` (16.4-16.7).
- **Struct socket has no Apple-only delta**: computed `so_usecount` matches the
  table exactly (0x228 on 15.x, 0x22C on 16.x), so every other socket field
  from the source is exact. `so_cred` = 0x1E0 and 15.x
  `so_background_thread` = 0x298 (both were wrong: 0x1D0 / 0x284).
- **Struct proc does**: a constant +0x18 vs the public tree on all 15/16
  builds. Never take a proc field straight from the source; apply +0x18 or
  keep the donor anchor. 8792 -> 8796 shifts `p_flag`/`p_textvp`/`p_comm` by
  +0x1F8 (the 16.4 split).
- `kutils_offsets_selftest()` (fix238) runs right after "[OK] Kernel memory
  r/w acquired" and prints `[STABLE] <row> ok|FAIL <addr> <extra>` for p_pid,
  p_task, p_fd, p_ucred, cr_label, task_map, itk_space. Any wrong band entry is
  named in the device log instead of showing up as a panic.

## 2026-12-19 fix244 — struct offsets come from the firmware, never from a guess

- **`struct filedesc` is EMBEDDED in `struct proc` on iOS 16+** (`p_fd` at 0xd0
  once `CONFIG_PERSONAS` adds its 0x18). `fd_ofiles` is an *absolute* 0xd0+0x28
  = **0xf8** (kfd's `proc__p_fd__fd_ofiles`). Reading `proc+0xd0` as a pointer
  returns `fd_lock`'s word (`0x6b22000000` in the 16.6 log) — that was the
  "wrong p_fd" red herring in fix242/243. `0x579` is `p_name`, not `p_comm`
  (0x568, 17 bytes); a 32-byte rename must target `p_name`.
- **The sandbox module no longer writes kernel memory.** `kSandboxSurgeryEnabled
  = false`: ext_set surgery, container-meta transplant and hash-bucket fill all
  used guessed `sandbox.kext` offsets and on 20G75 put a proc pointer into a
  kalloc.32 bucket, which panicked in `zfree` (`proc_task[23]`). The 15/16 chain
  (kernel-rw transport, provider, ESP) needs no file access, so neither the
  escape nor XPF is on the critical path. Do not re-enable those writes without
  a kernelcache-verified layout of the extension structures.
- **`tools/kcverify/xnu_offsets.py` works without a system clang**: install the
  `ziglang` PyPI package and run `CC="python3 -m ziglang cc"
  XNU_TARGET="aarch64-ios"`. `IOS_CONFIG` there is the Apple kernel config
  (`MACH_KERNEL_PRIVATE`, `CONFIG_PERSONAS`, `CONFIG_MEMORYSTATUS`,
  `CONFIG_FREEZE`, `CONFIG_PROC_UDATA_STORAGE`, no `VM_PRESSURE_EVENTS`) and it
  reproduces the device exactly: `sizeof(proc)` 0x728 → `proc_struct_size`
  0x730 = task−proc, `p_pid` 0x60, `p_flag` 0x454, `p_textvp` 0x548,
  `task.map` 0x28. Use it before inventing any offset.
- **allproc without the kernelcache**: `kutils_allproc_head()` walks
  `p_list.le_prev` from `proc_self` back to the list head. Keep it as the
  primary fallback — XPF must stay optional on 15/16.
