# HISTORY.md — work chronicle of DSWUnity-15-26 (Cofi)

Written 2026-12-05 by the Zo agent (gireevbatyr2-a11y), per the user's
request: "leave complete documentation of what we did, the full history,
what guided us, which skills were used, what was found, and what was used
as donors — with direct links."

Read this together with:
- `AGENTS.md` — current architecture, hard rules, CI contract (the *state*)
- `HANDOFF.md` — the upstream baseline app description (kept from the
  original drop; describes the ESP/aim overlay pipeline)
- `docs/16.6-crash-fix2.md` — full root-cause case study of the 16.6 crash
- `README.md` — user-facing feature overview

---

## 1. Prehistory: the FFKRW / Dopamine-roothide experiment

Before this repo existed, the same goal was attempted on a different base:
the user's fork `gireevbatyr2-a11y/Dopamine-roothide`, branch
`kernel-rw-only` (plus plan branch `ffkrw-plan-20261203`).

Goal of that experiment: strip Dopamine-roothide down to *only* the kernel
r/w acquisition in the current boot — no jailbreak session, no reboot —
and drive an external process-attach from it.

What was learned (all of it carries over to this repo):

- The merge between `main` and the plan branch produced huge conflict sets
  in `persistence.m`, `DOJailbreaker.m`, `.gitignore` — the full jailbreak
  machinery and the kernel-rw-only path are structurally entangled. Fitting
  "current-boot kernel r/w only" into a jailbreak codebase fights the
  architecture.
- Valuable, device-proven offsets live in `Dopamine2-roothide`
  (`mmishaal/Dopamine2-roothide`), not in the 1.x fork — especially the
  iOS 15.x/16.x bands with `fd_ofiles = 0x20`.
- Conclusion (the pivot decision): use the Z-main **Cofi** drop — a
  standalone external whose exploit path is already data-only DarkSword —
  as the base, and *port* the missing version bands into it. That is this
  repo.

## 2. Genesis and base selection

User goal: one app, one exploit engine, covering iOS 15.0 – 26.0.1, doing
external attach to a process (Free Fire) via kernel r/w, with extmod
counter hygiene, and **no** PAC/PPL bypass work (the DarkSword kit is a
data-only socket bug and doesn't need them).

Base selection was done by comparing five uploaded variants of the same
project (`.zip` drops, 2026-09-19 vintage) plus the public mirror
`khanhduyokzz-sys/Z`:

- md5 of `Cofi/kexploit/offsets.m` and `kexploit_opa334.m` was compared
  across all variants — identical exploit code ⇒ any drop works as base;
  picked `Z-main` as "the most stable Cofi".
- Vendored `XPF/` + `ChOma/` were taken from the upstream repo commit
  `bcac0b9` (the snapshot that has *no* `img4lib` and the two-arg
  `xpf_start_with_kernel_path(path)` API), because the drop's XPF was
  partially stripped.

## 3. Commit-by-commit chronology

All dates 2026-12-05. Repo: `gireevbatyr2-a11y/DSWUnity-15-26`.

| commit | what and why |
|---|---|
| `342aae4` | Base import: Z-main Cofi tree + vendored XPF/ChOma + prebuilt `libxpf.dylib` (arm64+arm64e) + first CI. XPF copied from upstream `khanhduyokzz-sys/Z@bcac0b9` snapshot. |
| `3d29509` | CI: macOS runner, xcodebuild of the `Cofi` scheme, rebuild `libxpf.dylib` from `Cofi/XPF/Makefile` every run so the vendored source and binary can't drift. |
| `40b5cbd` | **15/16 support core**: new offset bands 15.0–15.1.1 / 15.2–15.8.x / 16.0–16.7.x in `offsets.m` (sourced from Dopamine2-roothide + wh1te4ever 15.0 tables); `allproc`-walk `proc_self` fallback; pre-17 kernel-base discovery via `proto_sw` walk (`gCofiIOSBelow17`); by-PID attach path in `DarkSwordMemoryProvider` (15/16 don't have the MIG-filter path); extmod-counter zeroing around every attach; deployment target lowered to 15.0. |
| `7c395ea` | Docs: support-record table for the new bands. |
| `b5200b6` | **TrollStore fix**: the CI package step packaged from the wrong directory → `Parsing Error 302 / Unable to locate Info.plist`. Added upstream XPF snapshot state, built a *universal* `libxpf.dylib` (arm64+arm64e), made packaging fail-fast (verify `Info.plist` + executable exist before zipping). |
| `d5592a0` | CI hardening: capture `xcodebuild` RC safely (`rc=$?` + `set +e` pattern), build the `CofiVPhone` target too, always upload the full build log as an artifact even on failure. |
| `d031498` | Fix: `#import <sys/user.h>` exists on macOS but not in the iOS SDK — dropped the macOS-only import. |
| `c1559b6` | Fix: import `xpaci.h` in every TU that uses `__xpaci`/`gIsPACSupported` (implicit-declaration errors on arm64e). |
| `0e98409` | Fix: local `kx_xpaci` wrapper in the exploit TU to avoid the `__xpaci` redefinition clash; VPhone resign step. |
| `0efe3d3` | Fix: moved `kx_xpaci` *after* the `__xpaci` definition it calls; cleaned externs. |
| `472dc90` | Fix: restored the `gIsPACSupported` extern that a previous cleanup had deleted (use of undeclared identifier at the kread64 site). |
| `c53abb2` | Fix: `extern "C"` guards in `LogTextView.h` — `AimAssistEngine.mm` (C++) referenced `log_user` and the linker reported undefined symbols for architecture arm64e. Also `extern "C"` guards for `GameLogic.h` / `MemoryUtils.h` / `ESPDataCollector.h`. |
| `e1facac` | Docs: AGENTS.md updated to the upstream-XPF state, in-tree kernelcache fetch, green CI. |
| `ac4adec` | Chore: ignore the local `artifacts/` dir. |
| `04af67c` | Fix batch: `xpf_start` two-arg signature revert (upstream snapshot is the two-arg API); `sys/user.h` stub for the XPF TU; xpaci externs; arch-aware extmod bounds (off_task_can_transfer_memory_ownership only applies on 17+/A12+ paths); vnode-by-fd kernel-pointer guards. |
| `798ca2e` | Docs: the `fd_ofiles 0x20 vs 0x28` hard rule; attached the release IPA. |
| `6375a08` | **fix2 — 16.6 crash root causes**: copysrc fallback when the Cryptex `RestoreVersion.plist` is absent (pre-Cryptex iOS 15.x/early 16); `get_vnode_by_fd` now validates every read *source* address (fd<0, self-proc anchor, ofiles base, fileproc, `fp_glob`, `fg_data`, vnode) and returns 0 instead of dying; 15.x band gained `fp_glob`/`fg_data`; `grab_kernelcache` aborts cleanly on bad anchors. See `docs/16.6-crash-fix2.md`. |
| `a405e13` | Docs: the 16.6 root-cause chain recorded. |

## 4. Donors — what came from where (with links)

| donor | what was taken | where it landed |
|---|---|---|
| user-uploaded Z-main drop (2026-09-19), public mirror https://github.com/khanhduyokzz-sys/Z (snapshot commit `bcac0b9`) | whole app base; XPF/ChOma snapshot; TaskRop/MIG-filter machinery | repo root, `Cofi/`, `Cofi/XPF/` |
| https://github.com/mmishaal/Dopamine2-roothide | iOS 15.x/16.x offset bands (`BaseBin/libjailbreak/src/info.c`): `fd_ofiles=0x20`, `fd_cdir`, proc_ro bands, `vm_map.flags=0x94`, launchd/extmod conventions | `Cofi/kexploit/offsets.m` 15.x/16.x bands |
| https://github.com/wh1te4ever/darksword-kexploit-fun | DarkSword socket-offset layout for 16.x–18.x/26.x (`SO_COUNT 0x254`-era values), per-version band structure | cross-check column for 16.x socket offsets |
| https://github.com/SeeMirra/darksword-kexploit-ios18 | verified 18.x socket column (`so_usecount` at `+0x254`, `kalloc`-zone notes) | cross-check for the 18.x band |
| https://github.com/wh1te4ever/xnu_1day_practice (`CVE-2021-30937` helper) | complete iOS 15.0 offset table (`xnu-8020` era): `proc.p_list` walk, `p_name`, `p_uid` — used where Dopamine2 didn't cover 15.0 | 15.0–15.1.1 band |
| https://github.com/wh1te4ever/kfund | kfd-era 15.x/16.x kernel structs (`proc_ro.pr_task=0x8`, vnode/namecache sets, extmod iterator) | 15.x/16.x bands + vnode code |
| https://github.com/wh1te4ever/x8A4 | `gXPF`-era patchfinder patterns and kernelcache-scan helpers | XPF integration conventions |
| https://github.com/gireevbatyr2-a11y/Dopamine-roothide (branches `kernel-rw-only`, `ffkrw-plan-20261203`) | persistence/recover-RW design lessons; the decision to move to a standalone external base | prehistory §1 |
| https://github.com/gireevbatyr2-a11y/iOS-KernelExternal | the user's earlier external-attach skeleton; by-PID attach shape | `DarkSwordMemoryProvider` attach flow |
| Apple open source, xnu **8796.141.3** (iOS 16.6) https://codeload.github.com/apple-oss-distributions/xnu/tar.gz/refs/tags/xnu-8796.141.3 | `offsetof` ground truth for 16.x structs (inpcb/filedesc/thread/task/vnode) used to sanity-check donor offsets | verification passes over `offsets.m` |
| workspace library `iOS-Kernel-Library/` (this machine) | exploit documentation corpus (DarkSword/ClearSword/kfd analyses) used for reasoning about the engine | reasoning source, not code |

Offsets from every donor were cross-checked against at least one other
donor or against xnu sources before landing in a band; conflicts are
resolved in favour of device-proven values (Dopamine2 for 15/16, Cofi
originals for 17+).

## 5. Skills and techniques applied

- **Offset-band surgery**: reading per-version `#ifdef`-gated tables from
  donor repos, mapping them onto Cofi's `offsets.m` band structure, and
  gating with `SYSTEM_VERSION_GREATER_OR_EQUAL` chains.
- **Static cross-verification**: md5-comparing exploit files across drops;
  `offsetof` extraction from real xnu sources (the xnu-8796 tree is
  downloaded and compiled in a scratch env with shim headers when a claim
  is contested).
- **Xcode project editing without Xcode**: editing `ds.xcodeproj`
  `project.pbxproj` by hand (deployment target, build settings, file
  membership) while keeping both targets in sync.
- **CI engineering**: macOS runners, building an arm64+arm64e universal
  dylib with lipo, ldid fake-signing, fail-fast IPA packaging, always-on
  log artifacts, downloading artifacts with `gh run download` to
  diff-check builds (LC_UUID comparison via `llvm-otool`).
- **Crash forensics**: parsing `.ips` (bug_type 309) and JetsamEvent
  reports, correlating faulting frames with source, extracting binary
  UUIDs to pin which build crashed.
- **Incremental CI debugging loop**: commit → push → watch run → download
  log artifact → fix exactly the reported error, repeat (the xpaci/extern
  saga: 5 small commits to converge).

## 6. Hard-won rules (condensed; full list in AGENTS.md)

1. `fd_ofiles` = **0x20** on 15.x/16.x (SMR), **0x28** on 17+. Never unify.
2. Never add PAC/PPL bypasses — DarkSword is data-only by design.
3. extmod counters are zeroed around every attach — preserve it.
4. Validate read *sources*, not just read *values* (`early_kread64` panics
   on invalid sources — see the 16.6 case study).
5. `kx_xpaci` lives in the exploit TU; don't import both wrappers.
6. CI builds the `Cofi` scheme; `CofiVPhone` stays a local target.

## 7. Build/release table (UUIDs pin builds to crash reports)

| build | LC_UUID | state |
|---|---|---|
| fix1 — `releases/Cofi-2026-12-05-fix1.ipa` | `4BF94B39-860E-39DC-9D0B-9936A472E977` | crashed on 16.6 (see case study) |
| fix2 — `releases/Cofi-2026-12-05-fix2.ipa` | `B89C5552-B296-318C-A92A-1749DC5CDCEF` | current; awaiting device retest |
| latest CI artifact `cofi-ipa` | rebuilt per run | green CI as of `a405e13` |

## 8. Where we stopped

- CI is green on `main` (last run at `a405e13`).
- fix2 is built and published in `releases/` but **not yet retested on the
  iPhone 13 / iOS 16.6 device** — that is the immediate next step.
- Expected device behaviour on 16.6: either successful exploit, or a clean
  abort log from `grab_kernelcache` — never SIGSEGV at `0x1`.
- Open questions parked:
  - VPhone target resign step depends on local provisioning (not CI-tested).
  - 15.0–15.1.1 band is source-derived (wh1te4ever 15.0), not yet
    device-proven — first device test should log the band it took.
  - If 15.x vnode path still misbehaves, next donor to consult for the
    fd→vnode chain is kfund's `kfd/fun/vnode.c` (already vendored in the
    library at `iOS-Kernel-Library/70-REPOS/kfd/`).

## 9. How to continue (for the next agent)

1. Read `AGENTS.md` (state + hard rules) and this file (history + donors).
2. On a new device crash: get the `.ips`, read the UUID, match against
   §7, then follow `docs/16.6-crash-fix2.md` for the triage method.
3. When adding a version band: donor order — Dopamine2-roothide first
   (device-proven), kfund second, wh1te4ever tables third, xnu sources as
   tiebreaker.
4. Keep every donor cross-check note inline as a comment next to the
   offset it justifies.
