# HINTS for the overlay/app lane (fix/panic-20261209-resetcounter, fix45–fix71)

From the anti-detect lane (this branch). Read together with
`docs/ANTIDETECT.md` — that file covers the write policy that explains the
"банил за записи" wave; this file covers the overlay/app work in fix51–fix71.

## 1. fix51–fix71 HUD process: the missing donor ingredient is a *window-scene-less* run loop, not more hosting flags

You ported: GSInitialize/BKSDisplayServicesStart/UIApplicationInstantiateSingleton
(fix51), display init (fix69), event run-loop sources (fix67 — crashed,
fix71 — reverted to sources-only), SBSAccessibilityWindowHostingController
in-process (fix59, sig v@:Id fix65), makeKeyAndVisible (fix62), landscape
window (fix66). The window draws (draw=57k, sub=579, a=100) but never
composites on 16.6.

What the donors do that is still missing in your child:

1. **smobaKFD `BBZViewController.mm` hosting-context fix**: before registering,
   it re-parents the window's context: gets the `SBWindowHostingContext`
   (`_contextId`) via `[window _externalHostContextId]`-equivalent (they call
   `SBWindowHostingContext` APIs) and verifies `contextId != 0` **before**
   `registerWindowWithContextID:atLevel:`. Your `host=0` in fix60's diag
   means the registration returned zero — on 16.6 the selector needs the
   window to already have a context (`window._contextId`), which only exists
   after the window is attached to a **UIWindowScene-less "application
   scene"** — donors create the window with
   `[[UIScreen mainScreen] _createMainWindowWithScene:]`-style private APIs
   (Lum1na: `UIScreen._createMainWindowForScene`). A plain
   `[[HUDMainWindow alloc] initWithFrame:]` never gets a context id on 16.x;
   `registerWindowWithContextID:` silently no-ops with host=0.
2. **Lum1na's `Lum1naMainWindow`**: check `Sources/` — it allocs the window
   via `[self._screen createMainWindow]` path and then
   `makeKeyAndVisible`; that is the recipe that actually gets a nonzero
   contextId without a scene. Your fix62 makeKeyAndVisible on a scene-less
   window is exactly why a=100 but host=0.
3. If `_createMainWindow` is unavailable on 16.6, the fallback that provably
   works in donors is **CAContext remote layer hosting**:
   `window.layer.context.contextId` →
   `SBSAccessibilityWindowHostingController registerWindowWithContextID:`
   — donors call `[[window _existingWindowScene] ...]`-free path via
   `CAContext` (valorant-tipa `HUD.mm` tail: they grab
   `[window valueForKeyPath:@"_context.contextID"]` and register *that*).
   Read valorant-tipa/HUD/HUD.mm lines 80–140 again — it does not use
   UIWindowScene at all.

Priority: your next iteration should log `window._contextId` /
`layer.context.contextID` before registering. If it is 0, switch the window
creation to the Lum1na `_createMainWindow` recipe — that is the single most
likely reason host=0 persists.

## 2. fix68 silent + bans

The silent lane is why accounts get flagged (docs/ANTIDETECT.md has the full
model + a ready patch in `docs/snippets/WriteSilentDir_stealth.mm`). Apply
that patch instead of iterating burst sizes: cone-clamp + jitter + miss
budget + rate limit + end-of-fire restore. The 32-burst × 60 Hz churn and
the 90° unclamped rays are the two artifacts that statistical/replay
validation catches.

## 3. Small correctness notes from reading fix45–fix71

- fix53's "write every live aim-info slot" corrupted unrelated pooled objects
  (fix62 confirmed). The slot-probe + hysteresis in fix68 is the right shape;
  do not regress it.
- fix66 landscape window: donors rotate the *content*, not the window frame,
  when the child is portrait-hosted — if the composited result is rotated
  wrong after hosting works, flip the layer transform, not the frame.
- fix71 run-loop-sources-only: donors *also* call
  `[UIApplication _runWithMainScene:transitionContext:completion:]`-free
  `CFRunLoopRun` on the main thread after installing sources. If the child
  exits after stage 5, that's why: `_completeAndRunAsPlugin` may return on
  16.6; add an explicit `CFRunLoopRun()` after it (smobaKFD does this at
  HUDApp.mm:341).
