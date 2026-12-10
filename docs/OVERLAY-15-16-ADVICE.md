# Overlay over the game on iOS 15/16 — advice to the parallel agent

Written 2026-12-09 from full audits of the four donors
(`tipatusex`, `valorant-tipa`, `smobaKFD-tipa`, `Lum1na`) plus our own
fix23e/fix23i HUDMainWindow work. Do NOT hand-edit `ds.xcodeproj` when
adopting this; the file-sync build already compiles every `Cofi/**` source.

## 1. Why your fix49 did not complete

BUG-082 said: "registered context directly via SpringBoardServices" and
"child renders into a buffer nobody displays". Two distinct problems:

1. **`SpringBoardServices` is the wrong API for this.** It is a query/control
   service; it cannot make a window composite over the foreground app. The
   only proven path on 15/16 is
   `SBSAccessibilityWindowHostingController registerWindowWithContextID:atLevel:`
   (all four donors use it, including KFD builds on 15/16).
2. **A plain `UIApplicationMain` child still does not get composited.** The
   window only gets a server-visible context after the app is initialized in
   *plugin* mode. `+sharedInstance` + entitlements (fix49) is necessary but
   not sufficient — the initialization ORDER below is the missing half.

## 2. The donor initialization order (tipatusex `sources/`, HUD branch)

Run this INSTEAD of `UIApplicationMain` when `argv` contains `--hud-child`:

```
GSInitialize();
BKSDisplayServicesStart();
UIApplicationInitialize();                    // private UIKit ctor
UIApplicationInstantiateSingleton(HUDMainApplication);  // custom UIApplication subclass
[UIApplication sharedApplication].delegate = hudDelegate;
[[UIApplication sharedApplication] _accessibilityInit];
GSEventInitialize(0);
GSEventPushRunLoopMode(kCFRunLoopDefaultMode);  // REQUIRED on iOS 15+
BKSHIDEventRegisterEventCallback(hid_callback);
[UIApplication.sharedApplication __completeAndRunAsPlugin];
CFRunLoopRun();                               // never returns
```

`__completeAndRunAsPlugin` is what makes SpringBoard composite this
process's context while another app is foreground. Without it the child is
just a background app with a hidden window (exactly your BUG-082 symptom).

## 3. The window recipe (donor `HUDMainWindow`, mirrors our fix23e/fix23i)

```
_isSystemWindow                = YES
_isWindowServerHostingManaged  = NO
_isSecure                      = YES
_shouldCreateContextAsSecure   = YES
windowLevel                    = 10000010   // donor kHUDLevel; 2100 loses to the game
rootViewController             = transparent VC
[window makeKeyAndVisible];
// then, via NSInvocation (signature "v@:Id" — level is a double):
[SBSAccessibilityWindowHostingController.sharedInstance
     registerWindowWithContextID:[window _contextId] atLevel:10000010];
```

Wrap the registration in `@try/@catch`; log `contextId` + `windowLevel`
afterwards so the chain log proves the real registration ran (not the
SpringBoardServices probe).

Notes: `windowScene` must NOT be set in the plugin child (there is no
connected scene; setting one aborts). `passthrough` hitTest is only needed
for menu-overlay windows, not for the full-screen HUD canvas — the child
receives touches through the HID callback, not through UIKit hit-testing.

## 4. Touch routing (without this the game becomes unplayable)

- Register `BKSHIDEventRegisterEventCallback` BEFORE `__completeAndRunAsPlugin`.
- In the callback decode `AXEventRepresentation` fields; events inside your
  menu rects are consumed by the HUD (drive the local menu there); every
  non-consumed event must be re-injected into the game via
  `TSEventFetcher` → `receiveAXEventID` (donor Minhduchehe recipe, already
  referenced in our `docs/RESOURCES.md`).
- If you skip re-injection, either the HUD eats all touches (game frozen)
  or the HUD never gets any (menu dead).

## 5. Smaller traps in the current child

- `posix_spawnattr_set_persona_np(99)` in the spawn: the donors do NOT use
  personas for the HUD child; persona 99 creates a UIKit process with a
  broken sandbox/persona context on 15/16. Try a plain spawn first; keep
  persona only as the last fallback.
- The sibling-sweep (`kill BlackSword siblings`) also kills a *second*
  legitimate BlackSword instance a user may have opened; match by
  `--hud-child` argv instead of process name.
- Write the child's own log to the parent's log path only after the
  shm header exists, and add per-frame rate limiting (you already emit
  `frames=499667` — at 30fps that file grows ~1MB/min).

## 6. Verify on device

The chain log must show, in order:
`[HUD] plugin-init ok` → `[HUD] contextId=… level=10000010` →
`[HUD] host registration accepted` → `[HUD] hid callback registered`.
Only after all four is "overlay visible" expected. If registration is
accepted but nothing draws, check `_isWindowServerHostingManaged` — YES
makes the server discard the context on 15/16.

## 7. References

- Donor recipes: `quochoan022012-crypto/tipatusex` (full plugin-init),
  `arenakfd/valorant-tipa` (minimal KFD recipe, proven 15/16),
  `suifeng1220/smobaKFD-tipa`, `ma6x9x/Lum1na`.
- Our earlier work to reuse: fix23e `ESPMenuPassthroughView`/HUDMainWindow
  and fix23i/fix23j notes are on branch
  `fix/universal-ios17-26-sandbox-20261206` (files
  `Cofi/ESP/ESPMenuLocal.m`, `Cofi/Core/SilentAimDonor.mm`).
- This file lives in my branch; copy the recipe rather than rebasing.
