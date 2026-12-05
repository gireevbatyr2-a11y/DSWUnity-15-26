# DSWUnity-15-26 (Cofi) — unified DarkSword external, iOS 15.0–26.0.1

## What this is

The Cofi/DSWUnity external app (Free Fire ESP, external attach via kernel r/w)
extended to cover **iOS 15.0 – 26.0.1** with a single exploit engine: the in-tree
DarkSword kernel exploit (`Cofi/kexploit/`), which is a data-only socket bug —
**no PAC/PPL bypasses are needed or used** on any version.

Base: the Z-main DSWUnity drop (2026-09-19) — identical exploit code across all
Z variants (verified by md5), so this is the "most stable Cofi".

## Architecture (how offsets resolve)

- `Cofi/XPF/` — vendored opa334/XPF + ChOma + img4lib. The app links a **prebuilt**
  `Cofi/XPF/output/ios/libxpf.dylib` (arm64 + arm64e, already committed).
  Rebuild it with `make -C Cofi/XPF output/ios/libxpf.dylib` (macOS) or
  `scripts/build-xpf-linux.sh` (Linux/theos).
- `Cofi/libgrabkernel2/` — AlfieCG's kernelcache downloader (header + static lib)
  used to fetch the device's kernelcache for XPF at runtime.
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
- Do not edit `ds.xcodeproj` by hand without keeping both targets (Cofi,
  CofiVPhone) in sync.
- The committed `libxpf.dylib` must be reproducible: `make -C Cofi/XPF output/ios/libxpf.dylib`
  on macOS must produce a compatible dylib. CI rebuilds it every run.

## CI

`.github/workflows/build.yml`: macOS runner → builds libxpf.dylib, builds both
targets (arm64+arm64e, no codesign), packages `Cofi.ipa`.
