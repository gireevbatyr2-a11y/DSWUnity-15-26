# Silent bullet redirect — what the engine actually does (1.132.1)

All RVAs are from `UnityFramework` of the shipping build, RVA == file offset
(`dump/ob55-20261207`). Verified by disassembly, not by name guessing.

## The chain

| step | RVA | what it proves |
|---|---|---|
| `Player.UpdateAiming(float,float,bool)` | 0x56a64c4 | per-tick aim update |
| ↳ reads `Player+0x614..0x620` | 0x56a6978 | the aim quaternion is the **input** |
| ↳ `Quaternion * Vector3.forward` | 0x8d4dd48 | turns it into the trace direction |
| ↳ `IPBGFJNGLOH.FFLLOGJDGOJ(origin,dir,dist,…)` | 0x6398768 (call at 0x56a7104) | the raycast that fills the hit-info |
| ↳ writes the direction back to hit-info `+0x40` | 0x56a713c | `+0x40` is an **output**, not an input |
| `FBOPIGOLLIF.BBCCPLBEBOJ(hit,out msg)` | 0x5b60e00 | builds the shot packet |
| ↳ `Player.GetAimRotation()` | 0x5b60fb4 → 0x5624594 | packet direction = `Player+0x614` |
| ↳ `hit+0x28` | 0x5b60f0c | packet position (the same field `UpdateAiming` uses as the ray **origin**, 0x56a7670) |
| ↳ if `|hitPoint − actionTarget| < 5 m` use the action target | 0x5b60f70..0x5b60f8c | the game's own 5 m correction |
| `PlayerNetwork.StartFiring(weapon)` | 0x5a5b868 | fire-start packet |
| ↳ reads `Player+0x614` vs `Match+0x4b0` | 0x5a5ba58 | sends an aim angular-speed metric |

## Conclusions

1. **`Player+0x614` is the only lever.** The trace direction, the hit point and
   the packet direction all derive from it. `hitInfo+0x40` is recomputed from
   the raycast, so writing it loses the race (fix176 proved that on device).
2. **The camera is upstream.** `UpdateAiming` gets its target from
   `GameFacade.CurrentCameraControllerManager` (0x5927f58) and
   `Quaternion.LookRotation`; no camera class reads `Player+0x614`
   (`GetAimRotation` callers are UI/HUD only). Writing `0x614` therefore does
   not move the view — it redirects the bullet and turns the character's aim.
3. **The engine rewrites `0x614` every physics tick**, so the value has to be
   refreshed inside the shot window, not written once.
4. **`StartFiring` measures aim speed** (degrees/second between consecutive
   fire starts, stored at `Match+0x4b0`). A large one-shot snap is visible to
   the server; a pin that keeps the aim on the target across a burst produces a
   small, monotonic metric.

## Implementation (`fix179`)

* `SilentAimDonor.mm` — `PinAim()` writes the ZXY quaternion of the
  lead-corrected target direction into `Player+0x614` at ≤600 µs cadence while
  the fire window is open, and restores the captured quaternion when it closes.
* While the pin is on, the old hit-info writes are **skipped**: `+0x40` and
  `+0x28` are raycast outputs (`UpdateAiming` writes both, 0x56a713c/0x56a7734)
  and `+0x28` doubles as the next ray's origin — writing the target point there
  puts a foreign shot origin into the packet. The legacy branch stays for
  `renew.silentPin = OFF`.
* The window opens only on **shot edges** (`LastSmartFireTime` change,
  `IsLastSmartFire`/`UGCStartFiring`/`IsPrepareAttack` rising edges). A held
  trigger extends it only if a shot happened in the last 500 ms, so the 16.6
  `UGCStartFiring` latch cannot keep it open.
* `renew.silentPin` (default ON) switches the pin; `SilentAimDonorSetAimPin`
  is the API (`SilentAimDonorSetRotationSteer` is kept as an alias).
* Diagnostics: `[SA2] pin w=<writes> r=<restores> dot=<dot(fwd,want)> en=<0|1>`
  and the existing `[SA2] rotf … dot(dir)=…` line.

## What it cannot do

* The character model turns toward the target while firing (the aim quaternion
  is the model's aim). The camera and crosshair do not move.
* The first shot of a burst can be missed: the packet may be built before the
  pin lands. Every later shot in the burst is covered.
* No wall-bang: the raycast still stops at geometry; only the direction changes.
