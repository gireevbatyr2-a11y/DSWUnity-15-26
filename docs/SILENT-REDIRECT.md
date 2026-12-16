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

## Donor cross-check: `dtnhan205/proxymenu` (ESPLogic.SilentAim)

Their silent aim is IL-woven into `Player.get_LastAimingInfoFromWeapon`
(0x562453c = `ldr x0,[x19,#0xE50]`, the getter of `Player.FDMIEDDNCEC`), so it
rewrites the record **at read time** — the one moment an external writer cannot
reach. The record they fill, derived independently from the same 1.132.1 dump
by type signature, matches our `CGKJLKPMGDJ` layout exactly:

| offset | type | donor meaning | our constant |
|---|---|---|---|
| 0x18 | GameObject | target object | `HitInfoGameObject` |
| 0x20 | Collider | target collider | `HitInfoCollider` |
| 0x28 | Vector3 | hit position | `HitInfoHitPoint` |
| 0x34 | Vector3 | trace position / normal | `HitInfoHitNormal` |
| 0x40 | Vector3 | direction | `HitInfoRayDirection` |
| 0x4C | Vector3 | origin (`Player.AimStartPostion`) | `HitInfoStartPosition` |
| 0x64 | enum `LKOOALMKJND` | **hit type: 0=Default 1=Head 2=Body** | `HitInfoHitType` |
| 0x70/0x71 | bool | flags cleared | — |
| 0x80 | short | zeroed | — |

Two things we did not have:

1. **`+0x64` is the hit type** and the donor sets it to **1 (Head)** — the
   engine never writes it in the aim path (no native store in `UpdateAiming`,
   `IPBGFJNGLOH` or the shot action), so one write per shot sticks. `fix179b`
   writes it from our own aim mode (head → 1, body → 2) during the pin.
2. They set position, direction **and** origin together, so the packet stays
   geometrically consistent. Our pin achieves the same consistency the other
   way round: the engine's own raycast runs along the pinned `0x614`, so it
   fills position/direction/origin itself and we only add the hit type.

Their approach cannot be replicated externally (a getter hook needs IL weaving
or a code patch); the pin + hit-type write is the external equivalent.
