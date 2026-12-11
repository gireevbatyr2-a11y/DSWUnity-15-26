# HANDOFF — BlackSword ESP render + SpringBoard overlay crash (2026-12-11)

> Read this top-to-bottom before touching anything. It is the full story of the
> session that ended at HEAD `6aab370` (fix100) on branch
> `fix/panic-20261209-resetcounter`, the exact blocker we hit, and concrete next
> steps. Companion docs: `AGENTS.md`, `HISTORY.md`, `docs/BUGJOURNAL.md`,
> `docs/RESOURCES.md`. All append-only.

Device under test: **iPhone13,2 (iPhone 12, A14), iOS 16.6 (20G75)**, TrollStore
install, DarkSword data-only kernel exploit (no PAC/PPL bypass).

---

## 0. TL;DR / current state

- **Silent aim works** again (restored to the `fix68` engine: dir `0x40`,
  start `0x4C`, 64-round fire burst). This is the known-good silent.
- **Aimbot is fully removed** (per user): no steering, no auto-fire, no HID
  entitlements, no menu/settings rows. FOV now belongs to Silent.
- **ESP renderer rewritten** to a single lightweight `drawRect:` view
  (`ESPDrawView` inside `Cofi/ESP/ESPDrawOverlay.m`) — one CoreGraphics pass,
  no per-player CAShapeLayer×4 + UILabel×2. Big lag gone; old visual design
  preserved.
- **Fl0rk child HUD process removed** (`fix96/97`): `hud_spawn_process()` is a
  no-op, `main.m` has no `-hud` entry, `Cofi/ESP/Fl0rkHUD/` deleted.
- **BLOCKER**: mid-match **SpringBoard respring** — `SpringBoard-*.ips` =
  `EXC_BAD_ACCESS / SIGBUS` at **`0x401`**, faulting thread `thread_start → ?+0x401`.
  Root cause identified (see §3): **`0x401` is the RemoteCall return sentinel;
  the exception was not caught when the SB trojan thread returned to LR=0x401,
  so it executed 0x401 → SIGBUS.** The overlay host on <17 uses RemoteCall into
  SpringBoard, so this is the crash source.

The next agent's job: **make the RemoteCall SB-hosted overlay stable on 16.6**
(user wants NO child process), OR (fallback) revive a *lightweight* child HUD
(TrollSpeed/Fl0rk architecture) using the new `drawRect` renderer.

---

## 1. What we did this session (fix87 → fix100), in order

| fix | what | outcome |
|----|------|---------|
| fix87 | aimbot=HID snap, silent distance/CPU tweak | — |
| fix88 | silent = donor BrutalSilent (write on real fire flag) | silent weak |
| fix89 | restore aimbot (HID when available, memory otherwise) + silent diag | — |
| fix90 | HID entitlements + HID-only + silent alt-pair | HID device never created on 16.6 |
| fix91 | silent dump pair (start 0x4C / dir 0x34) | still weak |
| fix92 | remove aimbot + HID entitlements; FOV→silent | aimbot row still showed (wrong menu file) |
| fix93 | actually remove Aimbot from `ESPMenuOverlay.m`; FOV follows silent; silent writes both slots | — |
| fix94 | purge Aimbot from Settings + Aim Speed everywhere; silent start fallback | — |
| **fix95** | **restore WORKING silent = fix68** (`git checkout c557af6 -- SilentAimDonor.mm`): dir `0x40`, start `0x4C`, 64-round fire burst | **silent works again** |
| fix96 | drop pre-17 `hud_spawn_process()`; delete `Cofi/ESP/Fl0rkHUD/` | big lag gone |
| fix97 | eradicate child: spawn no-op, no `-hud` entry, no stale child log | child gone |
| fix98 | lightweight `ESPDrawView` drawRect renderer (replaces layers) | smooth-ish |
| fix99 | restore ORIGINAL ESP design inside drawRect (corner boxes, 75px hp bar, name bg, triangle, traceline via `unity_math_info_layout`) | design back |
| fix100 | cut drawRect allocation churn (hoist style/attr dicts out of loop) | less CPU/mem |

Lesson we paid for: **we broke a working silent (fix68) chasing lag that was
actually the ESP renderer, not silent.** `fix68` = `c557af6` = "the perfect one"
(see `git log`). Do not regress it again.

---

## 2. Silent aim — current known-good (do not touch unless proven)

File: `Cofi/Core/SilentAimDonor.mm` (= `c557af6` / fix68, 631 lines).

- Writes `HitInfoRayDirection` (**0x40**) from `HitInfoStartPosition` (**0x4C**)
  on the aim-info object at `Player + 0xE50` (alt `0xE58`), with a **64-round
  burst** inside the fire window (`FireWindowEstimate` + `g_firingUntilMs`).
- Dump truth (Player TypeDef 31767, iOS): `Player+0xE50` and `+0xE58` are two
  `CGKJLKPMGDJ` "LastAimingInfoFromWeapon" pooled objects; inside: `0x28` pos,
  `0x34` unit dir, `0x40` dir (used), `0x4C` start (used). `Player+0xE60 =
  LastAimingInfoFromWeaponAdjusted`.
- The 64-round burst is REQUIRED — the game samples the ray at an unpredictable
  fire tick. Cutting the burst (we tried 8, then 1) is why silent regressed.

---

## 3. THE BLOCKER — SpringBoard SIGBUS at 0x401 (RemoteCall)

Crash artefacts: `SpringBoard-2026-12-11-195538.ips` (bug_type 309) +
`JetsamEvent-2026-12-11-195531.ips` (bug_type 298).

SpringBoard exception:
```
exception = EXC_BAD_ACCESS, signal SIGBUS
codes = 0x...101, 0x...401   subtype = UNKNOWN_0x101 at 0x401
faultingThread 8:  frame0 = ? +0x401   frame1 = libsystem_pthread thread_start
```

**`0x401` is the RemoteCall return sentinel, not a random bad pointer.** From the
public DarkSword RemoteCall analysis (shindan.io, see §6): the trojan thread's
LR is set to `0x401`; the payload runs; when the payload `ret`s to `LR=0x401` an
exception is generated and the controller catches it, reads the return value, and
restores the previous thread state. Quote: *"the new exception is caught (which
means the thread reached LR (0x401))"*.

So the crash means: **the SB trojan thread returned to `0x401` but the exception
was NOT caught in time / not delivered, so the thread actually executed at
`0x401` → SIGBUS → SpringBoard dies → respring.** This is a RemoteCall
exception-delivery race / PAC issue on **20G75**, not a wrong struct offset.

Where the RemoteCall into SpringBoard happens for the overlay:
- `Cofi/ESP/ESPDrawOverlay.m` — `esp_draw_overlay_host_inprocess()` /
  `esp_draw_overlay_initialize_in_session()` register the window via
  `SBSAccessibilityWindowHostingController` using
  `do_remote_call_stable(200, "objc_msgSend", ...)` into SpringBoard.
- `Cofi/TaskRop/RemoteCall.m` (2644 lines) — the RemoteCall / TaskRop engine
  (exception ports, dummy thread, trojan mem, PAC-signed thread state).

Supporting evidence it's RemoteCall (not memory/jetsam):
- JetsamEvent: memory was tight (FreeFire ~950MB `largestProcess`, free ~56MB,
  CPU up to 123%) but the *respring* is a SIGBUS in SpringBoard, not a jetsam
  kill of SpringBoard.
- The faulting frame is a pthread started via `thread_start` whose entry is the
  `0x401` sentinel — exactly the RemoteCall trojan-thread signature.

### What to check / fix in RemoteCall (next agent)
1. **Exception-port setup & timing on 20G75**: ensure the SB trojan thread's
   exception port is installed and the controller is blocked in `mach_msg`
   BEFORE the thread resumes to `0x401`. A missed/racing catch ⇒ SIGBUS.
   Look at `g_RC_firstExceptionTimeoutMS`, `stableExceptionTimeoutFloorMS`,
   `firstExceptionPort`/`secondExceptionPort`, dummy-thread transplant in
   `RemoteCall.m`.
2. **PAC on the LR=0x401 sentinel**: DarkSword signs PC and LR per-thread
   (`#signState`, `ptrauth_blend_discriminator`, string discriminators "pc"/"lr",
   `__DARWIN_ARM_THREAD_STATE64_FLAGS_KERNEL_SIGNED_PC`). On arm64e the
   `0x401` LR must be signed/handled exactly like upstream, or the kernel
   faults before the exception fires. See `AntonioCiolino/DarkSword-Analysis`
   and `OwenALL/DarkSwordIOS` (§6).
3. **`arm_saved_state64` base**: profile uses `off_arm_saved_state64_pc = 0x100`,
   `lr = 0xf0`. Verify against the real 20G75 kernelcache (tools/kcverify) — but
   note the 20G75 `thread.machine` offsets already match the verified checklist
   (`upcb 0xb0 / contextdata 0xa8 / jop_pid 0x160 / rop_pid 0x158`,
   `t_tro 0x370 / kstackptr 0xf0 / ctid 0x418`), so the bug is more likely
   exception-delivery/PAC than these numbers.

---

## 4. Render — current architecture (fix98-100)

`Cofi/ESP/ESPDrawOverlay.m` now contains `ESPDrawView : UIView` with a single
`drawRect:` that renders the whole `ESPDrawPacket` in one CoreGraphics pass
(donor approach: `ffesp.mm` / `Overlay.m` use `drawRect:` + CADisplayLink).
Driven by `setNeedsDisplay` on each `esp_draw_overlay_update_packet`.

- Draws: corner-bracket boxes (`esp_corner_box_path`), traceline
  (`unity_math_line_end_offset`), info triangle, 75px horizontal health bar
  (green/orange/red), name with dark bg (`layout.nameBackground`), distance —
  all positioned via `unity_math_info_layout`, plus FOV circle, aim line, counter.
- Old per-player `CAShapeLayer`×4 + `UILabel`×2 and their `apply_*` functions are
  still in the file but **no longer drive rendering** (dead code — safe to
  delete later). `gDrawView` is the live path.
- `esd.mm` builds the packet (`showFov = aim.showFov`, no longer gated by
  `aim.active`). `isFovVisible` keys off `gSilentAim`.
- Smoothness is now bound by the ESP tick rate (`renew.espRateTick`). If more
  smoothness is needed, add a `CADisplayLink`@60 that calls `setNeedsDisplay`
  (like the donors) instead of only per-packet.

---

## 5. Why the child was removed, and the real trade-off

- The Fl0rk child HUD (`TrollSpeed`-derived) was heavy → lag. We deleted it
  (`fix96/97`). Big lag gone.
- BUT: **TrollSpeed/Fl0rk is the PROVEN external-overlay architecture.** Per
  `Lessica/TrollSpeed` README: *"Spawn with root privileges is required.
  Otherwise, the HUD process will be killed by SpringBoard when unlocking
  device. A HUD app with entitlements from `assistivetouchd` to display and
  persist global windows."* Fl0rk's `External_ESP_Free_Fire` is built on it.
- Without the child, on iOS <17 the overlay over FreeFire requires either
  (a) RemoteCall SB hosting (currently crashing at 0x401), or (b) a child HUD
  process. There is **no known stable "no-child, in-process, over-game" overlay
  on iOS 16** in the public sources we found — the norm is the child (TrollSpeed).
- So the pragmatic path if RemoteCall can't be stabilized quickly: **revive a
  LIGHTWEIGHT child** (TrollSpeed/Fl0rk skeleton + assistivetouchd entitlements)
  but render with the new `ESPDrawView` drawRect (light) instead of the heavy
  Fl0rk renderer. That gives over-game overlay + no lag + no SB RemoteCall crash.

---

## 6. Donors / references found this session (add to docs/RESOURCES.md)

- `Lessica/TrollSpeed` — https://github.com/Lessica/TrollSpeed — child HUD
  process, root spawn, `assistivetouchd` entitlements, persist global windows.
  THE reference for the stable external-overlay architecture.
- `Fl0rk/External_ESP_Free_Fire` —
  https://github.com/Fl0rk/External_ESP_Free_Fire — external ESP on TrollSpeed
  HUD (the stack we ported then removed). Known issues: HUD stays in background,
  CPU/GPU overhead.
- `shindan.io` — https://shindan.io/blog/darksword-remotecall-analysis-of-the-thread-manipulation-primitive
  — **DarkSword RemoteCall analysis; documents the `0x401` LR sentinel** and the
  exception-port trojan-thread mechanism. PRIMARY reference for the crash.
- `AntonioCiolino/DarkSword-Analysis` (mirror `EasyAntiCheatSoftware/DarkSword-Analysis`)
  — https://github.com/AntonioCiolino/DarkSword-Analysis — PAC-signed thread
  state (`#signState`, blend discriminators, KERNEL_SIGNED_PC flag), EXC_GUARD
  hijacking, cross-process RemoteCall into SpringBoard.
- `OwenALL/DarkSwordIOS` — https://github.com/OwenALL/DarkSwordIOS — JOP thread
  spawn, EXC_GUARD thread hijacking, cross-process RemoteCall stage diagram.
- `0ff-set/Freefire-iOS-ESP-Source`, `34306/ESP_FreeFire` — jailbreak-tweak FF ESP
  (in-game injection, Core Graphics drawRect ESP) — useful only for the drawRect
  rendering approach, not the external transport.
- `kvyy01391-sudo/new-darksword-` (`esp-payload/ffesp.mm` = `drawRect:` +
  CADisplayLink) and `Tranduc1124/Minhduchehe` (`esp/Overlay.m` = `drawRect:` +
  CADisplayLink@60) — the render approach we adopted in fix98.

---

## 7. File map for the next agent

- `Cofi/kexploit/offsets.m` — per-band offset tables. **20G75 T8101 block ~line
  570**: `t_tro 0x370, upcb 0xb0, contextdata 0xa8, ctid 0x418, kstackptr 0xf0,
  mutex 0x3a0, ast 0x340, guard 0x318, task_threads_next 0x360, jop_pid 0x160,
  rop_pid 0x158, task_extmod 0x438`. `off_arm_saved_state64_pc 0x100`, `lr 0xf0`.
  HARD RULE: one `;`-terminated assignment per line (a `//` can swallow it).
- `Cofi/TaskRop/RemoteCall.m` — RemoteCall/TaskRop engine (exception ports,
  dummy thread, trojan mem, PAC-signed state). **This is where the 0x401 crash
  lives.**
- `Cofi/ESP/ESPDrawOverlay.m` — `ESPDrawView` drawRect renderer + overlay host
  (`esp_draw_overlay_host_inprocess`, `do_remote_call_stable` into SpringBoard).
- `Cofi/Core/SilentAimDonor.mm` — silent engine (fix68, do not regress).
- `Cofi/Core/AimAssistEngine.mm` — target selection + FOV (aimbot removed).
- `Cofi/ESP/ESPMenuOverlay.m`, `ESPMenuLocal.m`, `SettingsViewController.m` —
  menus/settings (Aimbot + Aim Speed removed).
- `Cofi/drawing_view/esp.mm` — builds `ESPDrawPacket`, publishes FOV/aim.
- `Cofi/Core/GameOffsets.h`, `Cofi/ESP/ESPDrawData.h` — offsets + packet struct.
- `tools/kcverify/` — kernelcache verification pipeline (heavy downloads run on
  the user's machine, not the sandbox). `offsets_checklist.md` has the verified
  20G75 thread.machine values.

---

## 8. Build / CI

- CI: `.github/workflows/build.yml` → macOS runner, builds `libxpf.dylib`,
  builds `BlackSword` scheme, packages IPA. GitHub hosted runners frequently
  fail with *"job was not acquired"* (capacity) — just re-dispatch.
- Good IPA ~2.3 MB. Latest: `releases/BlackSword-2026-12-11-fix100-allocCut.ipa`
  (HEAD `6aab370`).
- Branch: `fix/panic-20261209-resetcounter`. Do not push to main / open PR
  unless the user asks.

---

## 9. Recommended next actions (in priority order)

1. **Stabilize RemoteCall on 20G75** (user's chosen path, no child):
   - Ensure the SB trojan-thread exception port is installed and the controller
     is parked in `mach_msg` before resume; the thread must never actually run at
     `0x401`. Add logging around the catch to confirm the exception fires.
   - Verify PAC signing of the `0x401` LR sentinel per `#signState`
     (DarkSword-Analysis). On arm64e an unsigned/short-signed LR can fault before
     the exception is delivered.
   - Cross-check with `tools/kcverify` against the real 20G75 kernelcache.
2. **If RemoteCall can't be stabilized fast**: revive a lightweight child HUD
   (TrollSpeed/Fl0rk + `assistivetouchd` entitlements) that renders with the new
   `ESPDrawView` drawRect (light). Stable over-game overlay, no SB crash, no lag.
3. Clean up dead code in `ESPDrawOverlay.m` (old `apply_*`/slot functions) once
   the render path is settled.
4. Keep silent at fix68. Do not touch the burst.

— end of handoff —

---

## 10. NEXT FEATURE — "Matrix skeleton" (detailed behind-wall body/pose), spec

Goal (user): a richer, "matrix"-style skeleton than the current 21-bone UMA one —
more joints (full body: spine chain, upper/lower arms, forearms, hands, thighs,
shins, feet), so enemy pose/movement is visible behind walls. Must render in the
SAME single `ESPDrawView drawRect:` pass (no layers → no lag) and be an ADDITIVE
toggle (do not change the existing UMA skeleton design).

### Current data path (what exists)
- `Cofi/Core/UMASkeleton.h` — `namespace UMAExternal { kUmaBoneCount = 21;
  hashes[21] = { Head, Neck, Spine, Hips, L/RHand, L/RFoot, ... } }`; resolves
  each bone via the skeleton's `boneHashDataBackup`
  (`GameOffsets::UmaBoneListOffset = 0x20`, `UmaBoneNameHashOffset = 0x10`,
  `UmaBoneTransformOffset = 0x18`).
- Bone hashes live in `Cofi/Core/GameOffsets.h` (`UmaBoneHeadHash = -2111735698`,
  `UmaBoneNeckHash = 96688289`, `UmaBoneSpineHash`, `UmaBoneHipsHash`,
  `UmaBoneLeftHandHash`, `UmaBoneRightHandHash`, ...).
- `Cofi/drawing_view/ESPDataCollector.mm` reads the bone block
  (SpineBone `0x970`..HipsBone) + resolves `kUmaBoneCount` world positions into
  `world[]`/`valid[]` (batch mask read around line 794-805).
- `Cofi/ESP/ESPDrawData.h` — `ESPPlayerDrawEntry.umaBones[21]` +
  `umaBoneValid[21]` + `hasBones`.
- `Cofi/drawing_view/esp.mm` fills `entry->umaBones[b]` / `hasBones`.
- Renderer: `ESPDrawView drawRect:` in `Cofi/ESP/ESPDrawOverlay.m` draws the
  current 20-edge bone graph.

### Dump (source of truth for more bones)
- Branch `origin/dump/ob55-20261207`: `dump/ob55/dump.cs` (~82 MB IL2CPP dump),
  `dump/ob55/script.json.gz`, `dump/ob55/stringliteral.json`. A working copy also
  sits at `/tmp/ob55/dump.cs` in the dev sandbox.
- Use it to find the full UMA skeleton bone-name set (search `UMAExternal`,
  `UMASkeleton`, `boneNameHash`, `SpineBone`, `HipsBone`, and the bone-name
  strings) and confirm the hash values for the extra joints. The hash values are
  the SAME int32 the game stores in `BoneData.boneNameHash`; only add a bone
  whose hash you can verify (a wrong hash = garbage joint).
- `DarkLQ` (dungleioshax-droid/DarkLQ): no usable bone-name→hash table found
  (obfuscated / base64 noise); not a source for hashes.

### Implementation steps
1. **Extend bone hashes** — add the new `UmaBone*Hash` constants to
   `GameOffsets.h` (one per joint) verified from the dump.
2. **Extend UMASkeleton.h** — bump `kUmaBoneCount` and add the new hashes to the
   `hashes[]` array IN THE SAME ORDER as the render edge graph expects.
3. **Extend the packet** — enlarge `umaBones[]`/`umaBoneValid[]` in
   `ESPDrawData.h` (`ESPPlayerDrawEntry`) to the new count; update the magic/ABI
   note.
4. **Extend the collector** — `ESPDataCollector.mm` batch mask read + resolve
   loop must cover the new count (keep the fix26 detached-bone sanity check).
5. **Extend the renderer** — add the new bone edges to the `edges[][2]` graph in
   `ESPDrawView drawRect:` (`ESPDrawOverlay.m`). Keep it ONE path stroke per
   player. Optionally draw joint dots + a short motion vector (position delta)
   for the "matrix" look, gated by a new `showMatrixSkeleton` toggle.
6. **Toggle + menu** — add `renew.matrixSkeleton` to `SettingsViewController.m`,
   `ESPMenuOverlay.m`, `ESPMenuLocal.m`; thread it into `ESPDrawPacket`
   (`showBones` already exists — add a separate field so the UMA design is
   unchanged unless the matrix toggle is on).
7. **Verify** — build, then on device confirm joints track the model with no
   lag (single drawRect). Keep `ESP_MAX_DRAW_PLAYERS` and the per-frame
   allocation discipline from fix100.

Do NOT regress: silent (fix68), the existing UMA skeleton look, or the single
`drawRect` render path.

— end of matrix-skeleton spec —

---

## 11. BETTER bone method found in the dump — full UMASkeleton.BoneData graph

The user rejected the "21 fixed-hash" approach (matrix just recoloured it). The
dump gives a strictly better source: **`UMASkeleton.BoneData` carries its
PARENT hash**, so we can read the ENTIRE bone list and rebuild the true
parent→child hierarchy — every bone, not 21.

From `dump/ob55/dump.cs` (branch `dump/ob55-20261207`):

```
UMASkeleton (TypeDef 1161)
  boneHashDataBackup : List<UMASkeleton.BoneData>   // 0x20  (== UmaBoneListOffset)
  boneHashDataLookup : Dictionary<int,BoneData>      // 0x28

UMASkeleton.BoneData (TypeDef 1160)
  boneNameHash        : int        // 0x10  (== UmaBoneNameHashOffset)
  parentBoneNameHash  : int        // 0x14  <-- NEW: hierarchy link
  boneTransform       : Transform  // 0x18  (== UmaBoneTransformOffset)
  umaTransform        : UMATransform // 0x20
  rotation            : Quaternion // 0x28
  position            : Vector3    // 0x38  (bind/local, not world)
  scale               : Vector3    // 0x44
  accessedFrame       : int        // 0x50
```

`Transform` (TypeDef 41000): `position`/`localPosition`/`parent` are native
getters; world position is computed by the existing UMASkeleton world-pos helper
(the same one that fills `resolved.transforms[]` today).

### New collection method (replaces the fixed-hash match)
1. Walk the `boneHashDataBackup` list (count = `UmaListSizeOffset`, items =
   `UmaListItemsOffset`), for EVERY entry read `boneNameHash (0x10)`,
   `parentBoneNameHash (0x14)`, `boneTransform (0x18)`.
2. Compute each transform's world position (reuse `UMASkeleton` world-pos code).
3. Build a node table `hash -> index`; set each node's parent index by looking up
   its `parentBoneNameHash`. Drop nodes whose parent isn't in the set (or the
   root). This yields the real skeleton graph.
4. Cap at N (e.g. 64) bones for the packet.

### Packet + render change
- `ESPPlayerDrawEntry`: add `CGPoint fullBones[64]; uint8_t fullBoneValid[64];
  int16_t fullBoneParent[64]; uint8_t fullBoneCount;` (or a compact variant).
- `ESPDataCollector.mm`: fill them from the walk above (replace the 21-hash loop;
  keep the existing 21 as the UMA toggle).
- `ESPDrawView drawRect:`: for each bone with `valid && parent>=0 && valid[parent]`
  draw a line `fullBones[parent] -> fullBones[i]`. That's the complete body with
  fingers/toes/spine detail — no fixed edge table.

This is a multi-file change (collector + packet + esp.mm + drawRect). Do it as a
dedicated step; do NOT regress the UMA (21) toggle or the matrix toggle — keep
all three selectable.

### Other structures seen (less useful)
- `SkinnedMeshRenderer.bones` is a native PROPERTY (`get_bones`) — needs a remote
  getter call, not a plain offset read. Skip unless remote-call is stable.
- `PetsPawn.m_Bones Dictionary<string,Transform>` (0x50) — pets only.

— end of better-bone method —

## 12. OpenBrMods skeleton port (separate toggle) — method + iOS mapping

Donors: https://github.com/LegiteriumZ/OpenBrMods (Windows/DX11 external) and
https://github.com/LegiteriumZ/FreeFire-SDK (header-per-class dump).

OpenBrMods method (`EspLines/Offsets.hpp` + `Math/TMatrix.hpp`):
- Bone world positions read at FIXED node offsets, then `GetNodePosition()`:
  Head 0x49C, Root/RootBone 0x4B0, Hip 0x4A0, Spine/Neck 0x4A4, Groin 0x4AC,
  LeftAnkle 0x4B8, RightAnkle 0x4BC, LeftFoot 0x4C0, RightFoot 0x4C4,
  LeftShoulder 0x4D0, RightShoulder 0x4D4, LeftHand 0x4C8, RightHand 0x498,
  LeftElbow 0x4E4, RightElbow 0x4E0, LeftWrist 0x4DC, RightWrist 0x4D8.
- `GetNodePosition(node)`: read u64 @ node+0x8 -> transform; `GetPosition(t)` =
  t.position + rotation*scale matrix -> world.
- 12-bone ESP set (`Player.h`): Head, Neck, L/R Shoulder, L/R Elbow, L/R Wrist,
  Hip, L/R Ankle, Root. `SkeletonDrawer` = ImGui lines + head circle.

iOS / our build (`FreeFire-SDK/COW.GamePlay/Player.h`): bones are GETTER
METHODS, not fixed fields — `get_HeadBoneTransform`, `get_SpineBoneTransform`,
`get_ShoulderBoneTransform`, `get_RightLegBoneTransform`, `get_HipsBoneTransform`,
`get_BipBoneTransform`, `GetHeadTF`, `GetHipTF`, `GetLeftAnkleTF`,
`GetRightAnkleTF` (RVA ~0x6F2Axxx / 0x6FAExxx). So a faithful port needs a
REMOTE CALL to invoke the getter -> Transform, then `getPositionExt(transform)`.

Plan (new toggle "OpenBR Skeleton", separate from UMA):
1. Settings toggle `renew.openbrSkeleton` (default off).
2. Collector, when on: per pawn remote-call GetHeadTF/GetHipTF/GetLeftAnkleTF/
   GetRightAnkleTF + get_*BoneTransform (shoulders/elbows/wrists) -> Transform
   ptrs -> getPositionExt -> world points.
3. Packet: 12 points + donor edge table; draw in drawRect (single pass).
Blocker: depends on the RemoteCall PAC path being stable (the 2026-12-11 chain
log shows `[pac] pc=0x401` loops — the user is adapting remote call). Until
then the toggle stays off.
Alternative without remote call: find the backing FIELDS of those getters in
the dump and read them directly via kernel rw (needs field-offset derivation).

— end of OpenBrMods port spec —

## 13. UnderCam ("underkill") + ban/detect findings (2026-12-11)

**UnderCam** (OpenBrMods `Exploits/Camera/UnderCam.cpp`) — the "underkill"
function:
```
cam = Read(localPlayer + Offsets::FollowCamera);          // camera object
default = Read(cam + 0x48);                                // Phase1CameraEulerAnglesY
Write(cam + 0x48, 2.0f);                                   // ON  (look under)
Write(cam + 0x48, default);                                // OFF (restore)
```
It just writes the camera Euler-Y to 2.0. Portable to our iOS external IF we
have our build's `FollowCamera` offset (derive from the iOS dump; the SDK
`COW.GamePlay/Player.h` has `get_*Camera*` / `GetRuntimeMainCameraTransform`).
Needs device verification; gate behind a toggle and restore on off.

**CamRigth** (same folder): same pattern on `Offsets::RightcameraOffset`
(=sAim3) + a vision-hack offset.

**Ban / detection bypass:** OpenBrMods has NONE (grep for
ban/detect/bypass/hwid/spoof/integrity/anticheat → 0 hits). It is a PC external
with no anti-cheat layer. `FF PLAYSTORE EXTERNAL.sh` is actually an **Android
ARM ELF** (ImGui + libcurl + OpenSSL, Spanish cheat family like OpenBrMods); its
only anti-hide trick is an Android-only device-node recreate:
```
for dir in /proc/*/; do ... grep -qE '^/data/[a-z]{6}$' ...
  link == "/dev/<comm> (deleted)" -> mknod "/dev/<comm>" c <major> 0
```
i.e. re-create a deleted /dev node so a watcher can't see the process. This is
Android-specific and does NOT apply to our iOS kernel-rw external (different
detection surface). No portable ban-bypass exists in either donor.

**Orientation status (2026-12-11 22:04 run):** the log shows
`[ESP] tick=... packet=FAIL count=0` — the ESP is not drawing ANY packet that
run (0 players), so orientation can't be judged from it. fix105 changed the
<17 path to the landscape-window recipe; a verdict needs a run where ESP
actually renders (packet OK) plus the `[ESPOverlay] setup` line after a
rotation. If still misaligned, try the opposite window rotation sign (+M_PI_2
vs -M_PI_2) — the game may be landscape-left on the test device.

— end of UnderCam / detection notes —
