# DSWUnity-15-26 (Cofi) — unified DarkSword external, iOS 15.0–26.0.1

## What this is

The Cofi/DSWUnity external app (Free Fire ESP, external attach via kernel r/w)
extended to cover **iOS 15.0 – 26.0.1** with a single exploit engine
**Work chronicle, donors, and case studies:** read `HISTORY.md` for the
full history of what was done, why, which repos were used as donors (with
links), and where work stopped.
: the in-tree
DarkSword kernel exploit (`Cofi/kexploit/`), which is a data-only socket bug —
**no PAC/PPL bypasses are needed or used** on any version.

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
- **filedesc `fd_ofiles` = 0x20 on ALL iOS 15.x–16.x** (SMR `fd_files*` pointer;
  Dopamine2, device-proven 15.2–16.6.9). The 17+ value 0x28 must NEVER leak into
  the pre-17 bands — this was the iPhone 13 / 16.6 launch-crash bug (wrong base
  → garbage vnode → v_data swap to a wild kernel address).
- `get_vnode_by_fd` now validates every hop (ofiles base / fileproc / fp_glob /
  vnode) with `is_kaddr_valid` and returns 0 on garbage; `grab_kernelcache`
  aborts cleanly if the fd vnode is 0. Keep these guards.- `filedesc.fd_ofiles` is **0x20 on iOS 15/16** (SMR `fd_files*`, arrays inline;
  Dopamine2 device-proven 15.2–16.6.9) and **0x28 on 17+** (Cofi original). The
  16.6 SIGSEGV-at-0x1 crash (2026-12-05 .ips) came from using 0x28 on 16.6 —
  the vnode swap then poisoned the autorelease pool. Never unify this value.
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
## 2026-12-05 16.6 crash (iPhone 13, bug_type 309) — root cause chain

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
