# HANDOFF.md — Project BlackSword (iOS External ESP Overlay)

This document is a comprehensive handoff guide for **Claude** (or any subsequent AI assistant) to take over and continue working on the **BlackSword** project without requiring the user to re-explain project history, architecture, or status.

---

## 📌 1. Project Overview & Identity

- **Project Name:** BlackSword (formerly BlackSword / External-FF)
- **App Display Name:** `BlackSword`
- **Bundle Identifier:** `Ds.blacksword.Esp`
- **Target OS:** iOS / iPadOS 15.0 – 26.0.1 (arm64 / arm64e, A12–A17, M1–M3, A16 T8110 verified)
- **Primary Game Target:** Free Fire (Current Offsets: Version `1.132.1`)
- **GitHub Repository:** `gireevbatyr2-a11y/BlackSword-15-26` (working branch: `fix/universal-ios17-26-sandbox-20261206`)
- **Support / Contact Link:** intentionally blank (removed 2026-12-06; current maintainer adds their own contact later)

---

## 📁 2. Workspace File System Layout

- **`/storage/emulated/0/DarkSwordFreeFire/freefiresv/`**: The main Git repository root containing all source code, Xcode project (`ds.xcodeproj`), and GitHub Actions workflow (`.github/workflows/build.yml`).
- **`/storage/emulated/0/DarkSwordFreeFire/BlackSword-1.0.ipa`**: The latest successfully compiled and packaged unsigned IPA artifact (7.0 MB).
- **`/storage/emulated/0/DarkSwordFreeFire/DarkSwordFreeFire.zip`** & **`BlackSword_Project.zip`**: Full archive containing source code, offsets, artifacts, and dumper files.
- **`/storage/emulated/0/DarkSwordFreeFire/ffdump132/`**: Official IL2CPP dump files for Free Fire v1.132.1 (`dump.cs`, `script.json`, `il2cpp.h`).
- **`/storage/emulated/0/DarkSwordFreeFire/new.jpg`**: Source image used for generating the app icon set.
- **`/storage/emulated/0/debugdsw/`**: Device test execution logs (`no.log` for iOS 17.5.1 A13, `ok.log` for iOS 18.0 / 26.0 A16).

---

## 🏗️ 3. Architecture & Execution Pipeline

BlackSword is an external iOS overlay running completely outside the game process without repackaging or injecting dylibs into the game.

### Execution Chain:
1. **Kernel Exploit (`kexploit/kexploit_opa334.m`):** Acquires Kernel R/W via a TCP-socket race & `icmp6filter` memory overwrite.
2. **XPF Kernel Patchfinder (`kpf/patchfinder.m`):** Uses `/BlackSword/XPF/output/ios/libxpf.dylib` to dynamically find kernel symbols (`allproc`, `ptov_table`, `gPhysBase`, etc.) in <0.2s.
3. **Sandbox Escape (`utils/sandbox.m`):** Patches sandbox extensions to grant cross-process memory access.
4. **RemoteCall / SpringBoard Channel (`TaskRop/RemoteCall.m`):** Injects EXC_GUARD thread hijack into `SpringBoard` (PID ~3738) to host a passthrough overlay window (`windowLevel = 10000001`).
5. **Memory Provider (`DarkSwordMemoryProvider.m` + `Core/PhantomMemory.m`):** Reads game process memory (`UnityFramework` base address, roster, camera data) via kernel read.
6. **Camera Projection Engine (`Core/UnityMath.mm`):** Dynamically scans native C++ Camera objects (`0x480` bytes scan window) to extract perspective projection matrix and perform WorldToScreen projection.
7. **ESP Drawing Engine (`drawing_view/esp.mm` + `ESP/ESPDrawOverlay.m`):** Renders 2D Bounding Boxes, Tracelines, Health Bars, Nicknames, Distance Meters, and Enemy Counter via `CAShapeLayer`.
8. **Aim Engine (`Core/AimAssistEngine.mm`):** Runs on the same worker tick as the ESP builder, reuses the calibrated projection to pick the best target inside the aim FOV, and steers the local player's aim rotation via kernel writes (`RemoteWriteDomain::Aim`). The overlay-facing FOV circle + lock line travel inside the `ESPDrawPacket`.

---

## 🛠️ 4. Summary of Recent Fixes & Modifications Applied

0. **Universal sandbox `extension_set` slots + iOS 18.6 zone fix (fix21) — 2026-12-06:**
   - `extension_set` is **not** globally 16 buckets. iOS 18.6 uses a
     128-byte object with **9** type buckets; 15/16/18.3 builds may use 16.
   - The patcher now uses 9 as the safe baseline for the 17-26 matrix and
     probes slots 9-15 for a real `com.apple.*` class node. It only selects
     16 when the probe succeeds, so no OS-version table is needed.
   - `kwrite_zone_field` performs aligned read-modify-write 32-byte stores for
     interior fields/buckets; `kwrite_zone_element` stays for element starts
     (VM map entries may be 0x50-aligned).
   - Root cause and evidence: `docs/BUGJOURNAL.md` BUG-029.
   - CI run **47679882980** built `releases/BlackSword-2026-12-06-fix21.ipa`
     (arm64 `5EABA66B-E93E-35CA-90E4-ABAC9B6A9865` / arm64e
     `50C468C5-48F5-38D2-9337-F672BA2A1F14`); device retest pending on 18.6.2.

1. **Aim Engine (VIP Standard) Re-Added — 2026-09-20:**
   - New `BlackSword/Core/AimAssistEngine.h/.mm` — full VIP-standard aimbot port:
     FOV-window target scan (3× drawn radius), lock persistence (2 lost
     frames), PhysicalCCT velocity + weapon-profile bullet prediction,
     Slerp quaternion steering, AuxAimResetTime zeroing, ±89° pitch limits,
     single-shot snap (AWM/M590), and auto-fire via `TrySetDataUInt16`.
   - Write transport enabled: `DarkSwordMemoryProvider.writeMemory:from:size:`
     maps game pages through `vm_map_remote_page` (READ|WRITE) into a dedicated
     24-slot writable cache; `phantom_write_bytes` + `MemoryUtils._write` gate
     every write behind `RemoteWriteDomain::Aim` (armed only while Aimbot is
     on, fails closed otherwise).
   - Aim offsets added to `GameOffsets.h` (dump-verified): AuxAimResetTime
     0xE38, MinAngleX 0xE3C, MaxAngleX 0xE40, PhysicalCCT 0x268 / Velocity
     0x17C, Inventory chain 0x740→0xA0→0x768 with weapon fields 0x1F4/0x1F8/
     0x208/0x27C.
   - `ESPDrawPacket` extended (magic bumped to `0x45535033` "ESP3") with
     `showFov`, `fovRadius`, `aimHasTarget`, `aimTargetPoint`; the SpringBoard
     overlay renders the VIP-mint FOV circle (`gFovLayer`) and aim lock line
     (`gAimLineLayer`) purely from the packet.
   - Settings UI: new "Aim Engine (VIP)" section (Aimbot, FOV circle, lock
     line, FOV radius slider 5–500, Aim speed slider 100–2000, Aim position,
     Trigger mode, ignore bot/knocked, visibility check) plus a reusable
     SliderRow control. In-game ESP menu gained the same `renew.aim*` keys.
   - Deliberate deltas vs the reference build: prediction uses the LOCAL
     player's weapon profile; AimSpeed scales the Slerp factor (1000 ==
     reference constants 0.97/0.92/0.85).

2. **GitHub Actions CI/CD Fixes:**
   - Installed `ldid` via `brew install ldid` in workflow.
   - Added manual copy step `cp BlackSword/XPF/output/ios/libxpf.dylib $APP_PATH/libxpf.dylib` to prevent missing dylib launch crash.
   - Preserved git symlink `BlackSword/XPF/external/ChOma/include/choma` with mode `120000`.

3. **Game Offsets Updated to v1.132.1:**
   - `BlackSword/Core/GameOffsets.h` updated with values verified against `ffdump132`:
     - `GameFacadeTypeInfo` = `0xBB46A50ULL`
     - `GameVarDefTypeInfo` = `0xBB46AF8ULL`
     - `PlayerHeadNode` = `0x6A0ULL`
     - `PlayerAimRotation` = `0x614ULL`

4. **Complete UI Redesign (BlackSword):**
   - Redesigned app theme to Cyan (`#06B6D4`) & Deep Slate (`#0F172A`) gaming aesthetic in `UITheme.h` and `SettingsViewController.m`.
   - Removed all unneeded non-ESP functions (Aim, FOV, No Recoil, Ghost, Fast Fire, Fast Reload, Fast Medikit, Fast Run).
   - Focused strictly on pure ESP features: Tracelines, 2D Box, Health Bar, Nickname, Distance, Player Counter, Refresh Rate (1–30 Hz).
   - Support contact fields intentionally blank (contact removed 2026-12-06).

5. **App Icon Set Update:**
   - Converted `new.jpg` into all required iOS/iPadOS/macOS icon sizes in `BlackSword/Assets.xcassets/AppIcon.appiconset/`.

6. **Anti-Screen Capture Removal:**
   - Completely removed `setDisableUpdateMask:0x10` and `kSettingsHideScreenCapture` from codebase because `setDisableUpdateMask` caused `CALayer` rendering to become hidden on iOS 26.

7. **iOS 26 Camera Matrix Projection Optimization (`Core/UnityMath.mm`):**
   - Expanded camera native C++ memory scan window `kCameraScanSize` from `0x240` to `0x480` bytes to cover Unity Engine 2023/2024 matrix offsets on iOS 26.
   - Lowered calibration score threshold `kLockedScoreThreshold` from `18.0f` to `4.0f` for instant matrix locking.
   - Added instant fallback projection so ESP draws from frame 1 without delay.

8. **Enemy Counter Indicator (`ESP/ESPDrawOverlay.m`):**
   - Updated `esp_draw_overlay_apply_counter`:
     - When ESP is active (`gDrawState == ESPDrawOverlayStateRunning`), the top-center counter label **always displays `--`** as an active status indicator.
     - When in-game with valid target data, it automatically displays the real numeric enemy count (e.g. `1`, `2`, `3`...).

---

## 💡 5. Crucial Instructions for the Next Assistant (Claude)

1. **Git Symlink Protection on Android Filesystem:**
   - Android filesystems convert symlinks to plain text files. Before running `git commit`, ALWAYS execute:
     ```bash
     printf '../src' | git hash-object -w --stdin
     git update-index --add --cacheinfo 120000,5cd551cf2693e4b4f65d7954ec621454c2b20326,BlackSword/XPF/external/ChOma/include/choma
     ```
     Failure to do so will break the `ChOma` C++ header include during CI build!

2. **Automated CI/CD Workflow:**
   - Pushing to `main` branch automatically triggers `.github/workflows/build.yml` on GitHub Actions, which builds the IPA, uploads artifact zip, and creates a Release on GitHub (`gireevbatyr2-a11y/BlackSword-15-26`).

3. **Key Header Files:**
   - `BlackSword/Core/GameOffsets.h` — Offsets for Free Fire (ESP + Aim).
   - `BlackSword/Core/UnityMath.mm` — Matrix calculation & WorldToScreen.
   - `BlackSword/Core/AimAssistEngine.mm` — VIP-standard aim engine.
   - `BlackSword/ESP/ESPDrawOverlay.m` — Overlay window rendering, FOV circle, counter label.
   - `BlackSword/SettingsViewController.m` — BlackSword main dashboard & settings.

---
*Generated & Handed off on 2026-09-19.*

## 2026-12-05: iOS 15.0–16.7.x support merged (branch main)

- `offsets.m`: added 15.0–15.8 and 16.0–16.7.x offset bands (kfd/libkfd dynamic_info,
  Dopamine2 `info.c` bands, wh1te4ever ds15 for 15.0 inpcb-family). Version gate now 15.0–26.0.x.
  `off_proc_p_task` (15.0/15.1 pre-proc_ro), `off_protosw_pr_input` (base discovery <17),
  `off_task_can_transfer_memory_ownership` (Dopamine2 bands incl. jitbox adjust), smr_base 3 on 16.0–16.2.
- Base discovery: proto-walk (rw socket → so_proto → pr_input → page-scan for Mach-O header)
  when `gBlackSwordIOSBelow17`; 17+ keeps the zv_name path.
- `proc_self`/`proc_task`: allproc walk fallback on <17; direct `proc.task` read on 15.0/15.1.
- `DarkSwordMemoryProvider`: PID attach via userspace sysctl (kern.proc) with
  `proc_find_by_name` fallback (p_name unverified on 15.x); extmod zeroing one-shot
  after first write (FFKRW-style candidate search bounded by can_transfer offset).
- Deployment target lowered to 15.0; CI green (run 47502273547).
