# Overlay over the game on iOS 15/16 — what actually works

## Current state

| path | result |
|---|---|
| In-app window (`HUDMainWindow` in our process) | renders, but only while BlackSword is foreground |
| HUD child process (`posix_spawn` + shared packet) | runs, `ctx` valid, `frames` climb — **not composited**, because backboard only composites the foreground app's layer tree |
| Direct `SBSAccessibilityWindowHostingController registerWindowWithContextID:atLevel:` | call returns, log prints "registered", **nothing appears**: SpringBoard silently drops registration from a sideloaded app without the hosting entitlement |
| SpringBoard remote call (thread hijack + `objc_msgSend` inside SpringBoard) | works on 18.4+; **skipped on pre-17** because the TaskRop/dummy-thread machinery was never ported |

## Why the direct registration cannot work

`SBSAccessibilityWindowHostingController` is the AssistiveTouch host. SpringBoard
checks the calling client's entitlement (`com.apple.springboard.*`) before it
accepts a context id. A TrollStore-installed app has no such entitlement, so the
call succeeds at the ObjC level and is discarded in SpringBoard. There is no
client-side workaround: the registration has to happen **inside SpringBoard**.

## The only real fix: run the registration in SpringBoard

This is the "lara path" (KeepSword / FFKRW `kexploit/TaskRop/RemoteCall.m`,
16.x device-proven). Requirements to port:

1. `init_remote_call_original_thread_only` already exists in `Cofi/TaskRop/`
   and is selected on pre-17 (`ESPInstallerViewController.m` Step 3), but the
   channel currently fails before `remote_call_current_success()`.
2. The failure reason is printed by `remote_call_init_failure_description()`
   but Step 3 is **skipped** on pre-17 by the
   `"Step 3 skipped on pre-17 (direct SB hosting)"` branch — that branch must be
   removed once the port lands, otherwise the failure is never even attempted.
3. Donor mapping confirmed identical: `ip_kobject = 0x48`, EXC_GUARD dummy
   thread transplant, `thread_set_exception_ports` on the target thread.

## Order of work

1. Re-enable Step 3 on pre-17 and log `remote_call_init_failure_description()`
   for the real reason (one device run).
2. Port the missing hop the description names (most likely the exception-port
   verify on 15/16, which already has `rc16_ptr_matches`).
3. Once `remote_call_current_success()` is true, `esp_draw_overlay_register_springboard`
   takes the remote path automatically and the window becomes visible over the
   game — no other change needed.
