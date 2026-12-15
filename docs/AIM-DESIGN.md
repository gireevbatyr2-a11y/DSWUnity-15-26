# Aim options — what the engine actually permits

Everything below is grounded in the RE in `docs/RE-UNITYFRAMEWORK.md` §26–§29
and `docs/WEAPONFEEL-TUNING.md`. The engine gives four levers, in increasing
order of risk.

## A. HID virtual touch (current default)

Real digitizer reports via `IOHIDUserDevice`. The game sees ordinary input, the
assist applies its own `Lerp` bend, and GGP's verify-check channel sees a normal
rotation stream. No memory writes on the aim path at all.

Cost: the crosshair moves visibly (that is the point — it is a finger).

## B. Weapon feel curves (no aim writes)

`WeaponGunFeelProfileData` (one row per weapon, reachable from
`HBIBDMMOOOK+0x4A0` → `IOKEALMHBKN+0x98`):

* `hipSoftAssistStrengthCurve` 0x18 / `adsSoftAssistStrengthCurve` 0x28 are
  `float[]`; data at `array+0x20`, length at `array+0x18`.
* `*BlendRatio` 0xC8 / 0x9C, `*SustainStrength` 0xF4 / 0xB4,
  `*OuterAngle` 0xD4 / 0xA8 widen the pull.

The bend is `Lerp(current, LookRotation(target - origin), t)`; raising `t`
strengthens a pull that already exists. Nothing outside the 40° cone is
affected (`LLADMDAJAKB`).

Risk: the curve values are shared by every weapon of that id in the local
client; they are read by the weapon update each tick, so a wrong array length
would fault inside the game. Write only within `length`, and restore on toggle.

## C. Write the aim quaternion (what fix177 did)

`Player+0x614..0x620` is the aim quaternion. `PAJGCLAPGNF` writes it from
`GLCNOEKKFPL` every physics tick, and `FlushGGPVerifyCheckBuf` @0x5632fe0 ships
it to GGP whenever a verify check is pending (`Player+0x624`).

A per-tick overwrite therefore (a) fights the game's own writer and (b) is
visible to GGP as a rotation that the input stream does not explain. Rate-limit
by degrees-per-tick and prefer B/A for anything sustained.

## D. Force the heuristic target

`Player+0x638` → `IILKFCMKIBG`; `Player+0xE68 LastAimingTargetFromWeapon` holds
the game's own chosen target (a Player, via the `OGKFEMJNCGM` interface).
`UpdateAiming` writes it four times per call.

Writing `+0xE68` alone changes who the *game* thinks you aim at without moving
the camera — but `UpdateAiming` overwrites it, and the assist's own candidate
list (`+0x20 List<HICCICBLAIN>`) will disagree. Any experiment here must write
target + `HICCICBLAIN` + `PMPNKCIAPBC` inputs consistently or it creates an
internal contradiction that is worse than doing nothing.

## Decision

* Sustained aiming: **A** (HID) with **B** as an optional strength boost.
* Never: raw per-tick quaternion writes as the primary mechanism.
* `+0xE68` is a *read* source (what the game thinks you aim at), not a write
  target.

## Validation checklist for any aim change

1. `[SILENT] write ... ok=` must show writes landing (if writing at all).
2. `FlushGGPVerifyCheckBuf` must not see jumps: log `Player+0x614` before and
   after each write; the delta must stay under the input-derived rate.
3. Crosshair must stay still when the toggle is off (fix177 regression).
4. Run 60 s with the CPU guard active — no `FeatureCpuThrottled()` latch.
