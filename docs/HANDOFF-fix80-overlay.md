# HANDOFF — fix80 Fl0rk HUD port: overlay still invisible (READ THIS FIRST)

Date: 2026-12-11. Branch: `fix/panic-20261209-resetcounter`. Build: 48663130123 (SUCCESS).
Device: iPhone13,2 / iPhone 12, iOS 16.6 (20G75). Engine: DarkSword external kernel-rw.

## TL;DR for the next agent

We ported the whole Fl0rk (TrollSpeed) HUD stack into `Cofi/ESP/Fl0rkHUD/` (verbatim
`HUDMainApplication` + `HUDMainApplicationDelegate` + `Fl0rkHUDWindow` + `TSEventFetcher`
+ `HUDHelper` + KIF; `ESP_View` now reads OUR shared `ESPDrawPacket`). It COMPILES and
LINKS and the `-hud` child boots to `stage=4`. **But nothing is visible over Free Fire.**
The user reports "нету рисовки никакой" (no drawing at all).

This doc is the evidence + the exact places to look. Do NOT re-do the port; it is done.
Debug *why the child's window is not composited* and *why the ESP_View draws nothing*.

## Evidence from `chain-20261211-014928.log` (16.6 run)

```
[ESPOverlay] SpringBoard channel unavailable — running local overlay only
[ESPOverlay] window via initWithFrame (fallback)
[ESPOverlay] setup interface=1 device=5 angle=-1.571 screen=(390x844) window=(390x844) canvas=(844x390) uiview=1
[HUD] spawn same-user rc=0 pid=1733
[HUD] child stage=4 host=0 cid=640606606 draw=603287 cnt=0 sub=579 hid=0 a=100 w=390 h=844
[HUD] child stage=4 host=0 cid=640606606 draw=257664 cnt=0 sub=579 hid=0 a=100 w=390 h=844
...
[HUD] child stage=4 ... cnt=1 sub=579 ...      (later cnt=1/2/3, so the packet HAS players)
```

### What these lines ACTUALLY mean (important — do not be fooled)
- `[ESPOverlay] window via initWithFrame (fallback)` and `screen/window=(390x844)`,
  `canvas=(844x390)` are the **MAIN BlackSword process local overlay**
  (`esp_draw_overlay_initialize_in_session`), which is a PORTRAIT 390x844 window with a
  landscape 844x390 canvas. It is only visible when BlackSword is foreground; it does NOT
  composite over the game. It is NOT the Fl0rk child.
- `cid=640606606`, `draw=...`, `sub=579`, `w=390 h=844` in the shared region are ALSO
  written by the MAIN process (`hud_shared_publish_draw` / `hud_shared_set_host` are called
  from `esp_draw_overlay_host_inprocess` in the MAIN process). So these numbers tell us
  NOTHING about the child's Fl0rk window. `w=390 h=844` is the main window, not the child's.
- `stage=4` is written by `hud_process_main` right after `__completeAndRunAsPlugin`
  (`hud_shared_child_stage(4,0)`). `stage=5` used to be written by the removed
  `BlackSwordHUDDelegate.didFinishLaunching`; it no longer exists, so `stage` never reaches 5.
  `stage=4` therefore only proves the child reached `__completeAndRunAsPlugin` — NOT that
  `HUDMainApplicationDelegate.didFinishLaunching` ran, and NOT that the window was created.

### The child's own log is MISSING
`hud_spawn_process()` passes `BLACKSWORD_HUD_LOG=<chain log path>` and `hud_process_main`
calls `log_session_begin_path(lp)`, but there is **no** `[HUD] process start (fl0rk stack)`,
no `[HUD] HUDMainApplication found`, no `__completeAndRunAsPlugin done` from the child in the
chain log. So either `log_session_begin_path` failed for the child or `log_user` writes
elsewhere. **Fix child logging first** — otherwise you are debugging blind.

## Most likely root causes (in priority order)

1. **`HUDMainApplicationDelegate.didFinishLaunching` may not be invoked.**
   `__completeAndRunAsPlugin` completes launch; if it does not call
   `application:didFinishLaunchingWithOptions:` in this `-hud` context (no scene), the window
   is never created. Add a `log_user` at the top of `didFinishLaunching` and at the
   `registerWindowWithContextID:atLevel:` call to confirm.

2. **Window orientation is portrait, game is landscape.**
   `HUDMainApplicationDelegate.currentInterfaceOrientation` falls back to
   `statusBarOrientation`/`UIDevice.orientation` when `connectedScenes` is empty (which it is
   in a `-hud` plugin). If it returns portrait, the Fl0rk window is 390x844 over an 844x390
   game → boxes land off-screen. Force landscape when the device/game is landscape.

3. **SBS hosting did not take effect.**
   `registerWindowWithContextID:atLevel:` at level 10000010 must succeed. If the window has
   no valid `_contextId` or the level is wrong, it is not composited over SpringBoard/FrontBoard.

4. **`ESP_View` draws nothing** even if the window is fine.
   `ESP_View.update_data` reads `esp_draw_overlay_child_packet()`; that returns the shared
   `ESPDrawPacket` only if `gHUDPkt` is attached AND `magic==HUDPKT_MAGIC`. The child calls
   `hud_shared_attach()` in `hud_process_main`, so it should be attached — but confirm
   `esp_draw_overlay_child_packet()` is non-NULL inside the child and that `pkt->count>0`
   with `valid` boxes. Also the shared path `/var/mobile/.blacksword_hudpkt` must be writable
   by the main process and readable by the child.

5. **The main process is ALSO running its own local overlay** (the 390x844 portrait window).
   With the Fl0rk child, the main process should only publish the packet + spawn the child;
   the duplicate local overlay is redundant and may confuse diagnostics. Consider disabling
   `esp_draw_overlay_initialize_in_session`'s window creation on pre-17 once the child path
   is proven.

## Process leak (separate, also visible in this run)
`JetsamEvent-2026-12-11-014723.ips` shows 6 `BlackSword` processes (pids 770/821/885/1016/
1389/1518). Each `-hud` child never exits, so repeated runs accumulate children. The Fl0rk
`HUDMainApplication` has a `NOTIFY_DESTROY_HUD` handler + `SBSpringBoardDidLaunchNotification`
kill, but nothing in our app posts `NOTIFY_DESTROY_HUD`. Add a teardown: on overlay stop /
app background, `notify_post("dev.metaware.external.hud.destroy")` and/or kill `gHUDChildPid`.

## What is already done (do not redo)
- Full Fl0rk files under `Cofi/ESP/Fl0rkHUD/` (HUDApp, HUDMainApplication,
  HUDMainApplicationDelegate, Fl0rkHUDWindow, TSEventFetcher, HUDHelper, KIF, esp.mm/esp.h).
- `hud_process_main` runs the donor `-hud` init; `BlackSwordHUDApp`/`BlackSwordHUDDelegate`
  removed. `esp_draw_overlay_child_packet()` added.
- `-framework IOKit` linked; `NOTIFY_DESTROY_HUD`/`PID_PATH` defined in `HUDHelper.h`;
  `ROOT_PATH_NS(PID_PATH)` → `PID_PATH`.
- `_HUDEventCallback` is currently a **no-op** (`bsw_hud_hid_cb` in ESPDrawOverlay.m) because
  the donor symbol did not link. Touch re-injection (TSEventFetcher AX path) is therefore OFF —
  if the child window eats touches, wire the real callback next.

## Concrete next steps
1. Make the child log visible (`log_session_begin_path` / `log_user` in the child), rebuild,
   capture a fresh chain log. Confirm `didFinishLaunching` runs and whether the hosting call
   executes.
2. Force landscape window geometry in `HUDMainApplicationDelegate.didFinishLaunching`
   (use `[[UIScreen mainScreen] bounds]` swapped when the game is landscape; the main process
   already computes `angle=-1.571`, `canvas=(844x390)`).
3. Verify `esp_draw_overlay_child_packet()` is non-NULL + `count>0` in the child (add a
   `log_user` in `ESP_View.update_data` throttled to 1/sec).
4. Add HUD teardown (`NOTIFY_DESTROY_HUD` post + kill child) to stop the process leak.
5. Then the backlog: cnt=0/stage=4 (player packet to child), Network Diagnostics button
   removal, 60 Hz stability.

## Update 2026-12-11 (fix82) — child HANGS at stage=3, not 4

Fresh run (chain-20261211-093241.log) shows `[HUD] child stage=3` for the entire
run — the child never reaches stage=4. So `__completeAndRunAsPlugin` (and the
Fl0rk `didFinishLaunching`) never completes. It hangs in one of: delegate alloc,
`setDelegate:`, `_accessibilityInit`, `NSRunLoop currentRunLoop`,
`BKSHIDEventRegisterEventCallback`, `GSEventInitialize`, `GSEventPushRunLoopMode`,
or `__completeAndRunAsPlugin` itself. fix82 adds stage markers 31..36 + a child
log at `<Documents>/fl0rk-child.log`. Next run: read the last `stage=3X` from the
parent chain log to name the blocking call.

## On "get offsets from public firmware like lara"
YES — that path already exists and is documented in `tools/kcverify/README.md`:
`kcverify.sh --device iPhone13,2 --version 16.6 --build 20G75` downloads the IPSW
(blacktop/ipsw), extracts the kernelcache, symbolicates it, and
`verify_checklist.py` + `offsets_checklist.md` drive per-build offset
confirmation — the same kernelcache-verified method lara/FFKRW uses. BUT: offsets
are NOT the current blocker. The exploit already resolves kernel base, allproc,
proc_task, vm_map and the provider transport is `kernel-rw` (see the chain log).
The failure is purely the **over-game UI window not being composited** (a
SpringBoard/UIKit hosting problem), which kernelcache offsets cannot fix.
