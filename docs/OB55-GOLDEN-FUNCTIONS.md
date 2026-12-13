# OB55 golden functions — full IL2CPP audit (2026-12-13)

Source: `dump.cs` (82 MB, 2.17 M lines, TypeDefIndex + field offsets, method
signatures, no method bodies). Every offset below is `class + field` straight
from the dump, not guessed. Field names that survived obfuscation are quoted
verbatim; obfuscated ones are named by their role with the raw offset.

Read the feasibility column before writing code:

- **LOCAL** — the client decides; the server never sees it. Safe to ship.
- **LOCAL-PREDICT** — the client predicts, the server re-simulates. Works until
  the server disagrees, then it snaps back.
- **SERVER** — the server owns the value and replicates it down. Writing it is
  cosmetic at best and tamper-evidence at worst.

---

## 0. Reachability map (what we can already touch)

```
Player (localPawn)
├─ 0x600  HBIBDMMOOOK          ActiveUISightingWeapon   (current weapon instance)
│   ├─ 0x478 WeaponAimAssistAutoAbsorbData   (CSV row)
│   ├─ 0x4A0 WeaponGunFeelProfileData        (CSV row: spread/recoil/soft-assist)
│   ├─ 0x4B0..0x4BC 4 floats   recoil state we already zero
│   ├─ 0x548 bool              recoil enable switch we already flip
│   └─ 0x644 float             recoil accumulator we already clamp
├─ 0x690  FollowCamera         (0x78 Right, 0x7C Up, 0x80 Back, 0x84 FOV)
├─ 0x698..0x730  16 ITransformNode slots (bones: head 0x6A0, neck 0x6A8, chest 0x6B0)
├─ 0x768  PlayerAttributes     (see §2 — the richest block in the game)
└─ 0xDF0/0xDF4  LastSmartFireTime float + IsLastSmartFire bool
```

Everything in §1–§3 is reachable from those four pointers, i.e. it needs no
new resolution machinery.

---

## 1. Weapon feel — the CSV row is the lever, not the instance

`HBIBDMMOOOK + 0x4A0` → `WeaponGunFeelProfileData` (`CSVBaseData`, one object
per weapon id, shared by every copy of that weapon in the match).

| Offset | Field | Effect if patched |
|---|---|---|
| 0x50 | `hipShotSpreadCurve` (float[]) | hip-fire spread over the burst |
| 0x60 | `adsShotSpreadCurve` (float[]) | ADS spread |
| 0x58 / 0x70 | `hipSpreadRecoverCurve` / `adsSpreadRecoverCurve` | spread recovery |
| 0x68 / 0x10 | `hipRecoilPitchCurve` / `adsRecoilPitchCurve` | vertical kick |
| 0x80 / 0x40 | `hipRecoilYawCurve` / `adsRecoilYawCurve` | horizontal kick |
| 0x48 | `recoilReturnCurve` | how fast the view returns |
| 0xBC | `hipRecoilPitchMax` | hard cap of the kick |
| 0x140 | `adsSpreadLimit` | ADS spread ceiling |
| 0x18 / 0x20 | `hipSoftAssistStrengthCurve` / `hipSoftAssistRegionWeights` | **soft aim assist** |
| 0x28 / 0x30 | `adsSoftAssistStrengthCurve` / `adsSoftAssistRegionWeights` | ADS soft assist |
| 0xD4 / 0xD8 / 0xDC | `hipSoftAssistOuterAngle` / `BestAngle` / `InnerAngle` | assist cone |
| 0xCC / 0xA0 | `hipSoftAssistMaxYawPerShot` / `adsSoftAssistMaxYawPerShot` | assist pull per shot |
| 0xF4 / 0xB4 | `hipSoftAssistSustainStrength` / `adsSoftAssistSustainStrength` | hold strength |
| 0x104 / 0x100 | `softAssistTargetKeepTime` / `softAssistLostStrengthScale` | how long the assist sticks |
| 0xE8 | `softAssistSequentialSmoothingTime` | assist smoothing |

**Why this matters more than per-frame writes:** zeroing the curves once per
match gives no spread and no recoil for *that weapon* for *every* shot, with
zero CPU in the fire loop. Our current approach rewrites four floats ~500×/s.
This is strictly better for both detection (no periodic writes) and the CPU
budget rule (fix25).

**Risk:** these rows are loaded from `WeaponTable.bin`. If the game reloads the
table (map change / weapon switch re-init) the patch is lost — re-apply on
weapon pointer change, not per frame.

### Soft assist = the game's own aim assist

`adsSoftAssist*` / `hipSoftAssist*` are the magnetism the game already applies
to every player. Raising `…StrengthCurve`, `…OuterAngle` and
`…MaxYawPerShot` gives an aim that the server *expects to exist*. This is the
only aim feature in the whole dump that cannot look synthetic to a detector,
because it is the shipped mechanic.

Companion fields on `PlayerAttributes`:

| Offset | Field |
|---|---|
| 0x378 | `BuffEcaWeaponAimAssist` (SafeReference<uint>) |
| 0x390 | `BuffEcaWeaponAimAssistDecayTimeScale` |
| 0x398 | `BuffEcaWeaponAimAssistScreenRangeScale` |
| 0x3A0 | `BuffEcaWeaponAimAssistLockDecreaseTimeScale` |
| 0x3A8 | `BuffEcaWeaponAimAssistLockDecreaseTimeSightScale` |
| 0xBC | `CanAimassistOnStrop` (bool) |

`Player` also carries the assist objects directly: `m_AimAssist` @0x638 and
`m_AimAssistForIceWall` @0x640 (interface `NLIMDENAFNN`, impl `IILKFCMKIBG`,
whose tuning constants are static floats at class-static 0x0..0x7C).

---

## 2. `PlayerAttributes` (Player + 0x768) — the gold block

All plain floats/bools, **no TssSdt integrity wrapper on any of them**.

| Offset | Field | Type | Feasibility |
|---|---|---|---|
| 0x110 | `ReloadNoConsumeAmmoclip` | bool | LOCAL-PREDICT |
| 0x111 | `ShootNoReload` | bool | LOCAL-PREDICT |
| 0x118 | `BuffWeaponScatterScale` | wrapper | LOCAL |
| 0x15C | `DamageAdditionScale` | float | SERVER |
| 0x168 | `ExecuteDamageScale` | float | SERVER |
| 0x178 | `BuffWeaponDamageScale` | float | SERVER |
| 0x17C | `BuffWeaponReloadScale` | float | LOCAL-PREDICT |
| 0x180 | `BuffWeaponMoveSpeedScale` | float | LOCAL-PREDICT |
| 0x184 | `BuffWeaponAmmoClip` | int | LOCAL-PREDICT |
| 0x188 | `TalentWeaponAmmoClip` | int | LOCAL-PREDICT |
| 0x1C0 | `ShowEnermyTargetOnMap` | bool | **LOCAL** |
| 0x1C1 | `ShowEnermyTargetOnHud` | bool | **LOCAL** |
| 0x1C2 | `ShowEnemyFootStep` | bool | **LOCAL** |
| 0x1C4 | `EnemyFootStepMaxDistanceDelta` | int | **LOCAL** |
| 0x1C8 / 0x1CC | `EnemyFootStepMinDistanceDelta` / `LimitNumDelta` | int | **LOCAL** |
| 0x1E4 | `PetSkillCDReduction` | float | LOCAL-PREDICT |
| 0x1E8 | `ActiveSkillCdReduction` | float | LOCAL-PREDICT |
| 0x2AC | `Eighth_GP_InfiniteHealer` | bool | LOCAL-PREDICT |
| 0x2B8 | `IsSuperArmorEnable` | bool | SERVER |
| 0x2BC | `FallingSpeedUpScale` | float | already used |
| 0x2C0 | `RunSpeedUpScale` | float | already used |
| 0x2D4 | `CanGrenadeSplit` | bool | LOCAL-PREDICT |
| 0x2D8 | `GrenadeSplitNum` | int | LOCAL-PREDICT |
| 0x2F0 / 0x2FC | `SubGrenadeDamageScale` / `MainGrenadeDamageScale` | float | SERVER |
| 0x3C8 | `ForceSetRunAndDashSpeed` | float | LOCAL-PREDICT |
| 0xC4 | `InfiniteIceWall` | bool | LOCAL-PREDICT |
| 0xAC | `SuperArmorSkillEffecting` | bool | SERVER |

### Why `ShowEnermyTargetOn*` is the single best find

The minimap (`UIHudMinimapController`) only tracks `m_FiringEnemiesMap`
@0x140 — enemies who *shot*. `ShowEnermyTargetOnMap` is the flag the "scanner"
skills flip to reveal every enemy on the map and the HUD. It is read by the
client HUD, never sent to the server, and it is a plain bool.

Two implementation paths:
1. flip the bool on the local `PlayerAttributes` — the game draws the markers
   itself, including team colours and off-screen arrows;
2. ignore the game and draw our own radar — we already have every pawn with
   `headWorld`/`toeWorld` in `ESPPlayerData`.

Path 1 costs one write and gets the game's own UI for free.

---

## 3. Weapon runtime data

### 3a. Regular weapons

A normal match never touches `UGC*RepItem` (those carry a `UGCEntityDataStore`
at +0x10 and only exist for UGC rooms). The regular path is:

- `HBIBDMMOOOK` — the live weapon instance (0x600 on the Player);
- `HBIBDMMOOOK + 0x4A0` → `WeaponGunFeelProfileData` — the shared feel row (§1);
- `HBIBDMMOOOK + 0x268` → `IEHAIBNHEHC` — the weapon stat block, **Tss-wrapped**
  at 0x30/0x40, so hands off;
- `IOKEALMHBKN` — the CSV weapon table row (obfuscated names, needs
  `WeaponTable.bin` to map);
- `PlayerAttributes` — the buff layer (§2), which is how the game itself
  applies every damage/speed/ammo modifier to a regular weapon.

Conclusion: for regular weapons the honest levers are the feel row (§1) and
the attribute block (§2). The `UGCWeaponRepItem` table below is still useful —
it is the clearest documentation of what each stat *means* — but it only
applies in UGC rooms.

### 3b. `UGCWeaponRepItem` (UGC rooms only)

Per-weapon replicated record. Field names are intact, values are plain.

| Offset | Field | Note |
|---|---|---|
| 0x1F0 | `Damage` | SERVER |
| 0x1F4 | `Range` | LOCAL |
| 0x1F8 | `FireInterval` | SERVER (see `CheckFireIntervalForAllWeapons`) |
| 0x1FC | `AmmoClipSize` | LOCAL-PREDICT |
| 0x204 | `BiteArmor` | SERVER |
| 0x208 / 0x20C | `FullDamageDistance` / `MinDamageDistance` | SERVER |
| 0x210 | `MinDamage` | SERVER |
| 0x214 | `ScatterNum` | LOCAL |
| 0x218 | `ScatterMax` | LOCAL |
| 0x220 | `RepeatFireInterval` | SERVER |
| 0x224 | `CostAmmo` | **LOCAL** (no ammo consumed) |
| 0x22C | `Armordestroy` | SERVER |
| 0x230 | `PlayerSpeedFactor` | LOCAL-PREDICT |
| 0x234 / 0x238 | `DamageRatioBody` / `DamageRatioHead` | SERVER |
| 0x23C | `DamageLimbBody` | SERVER |
| 0x240 | `ExtraDamageRate` | SERVER |
| 0x248 | `KnockDownDamage` | SERVER |
| 0x24C | `OnceAmmo` | **pellets per shot** |
| 0x250 | `ReloadSpeed` | LOCAL-PREDICT |
| 0x254 | `AmmoInClip` | LOCAL-PREDICT |
| 0x260 / 0x264 | `ScatterSpeed` / `ScatterRecoverSpeed` | LOCAL |
| 0x268 | `PlayerSpeedFactorFiring` | LOCAL-PREDICT |
| 0x280 | `SpeedWhileAiming` | LOCAL-PREDICT |

`OnceAmmo` is the honest way to make a shotgun hit harder: it is the pellet
count the client resolves per trigger pull. `DamageRatioHead` is the headshot
multiplier the client applies before it hands the hit to the server — a good
test target to find out how much the server re-validates.

`SightAimAssist*` lives on `UGCAttachmentRepItem` (0x12C bool, 0x130
`SnapRange`, 0x134 `DistFalloff`, 0x138 `Distpriority`, 0x13C/0x140/0x144
`Distprio Min/Max/Coef`): per-scope magnetism, same story as soft assist.

---

## 3c. `GameVarDef` — the global tunable block (new, high value)

`GameVarDef` is a single class of `static` fields holding 500+ global match
constants. A `static readonly` field is a compile-time constraint, not memory
protection: the value lives in the class static block and is writable.

| Offset | Field | Why it matters |
|---|---|---|
| 0x390 / 0x394 / 0x398 / 0x39C | `HitDamageRatioHead` / `Body` / `Limb` / `Vehicle` | global headshot ratio |
| 0x3A0 | `HitDamageRatioSniperExtension` | sniper head multiplier |
| 0x29F0..0x29FC | `MaxUGCSpeedUpScale`, `MaxRunSpeedUpScale`, `MaxDashSpeedUpScale`, `MaxWeaponAndSkillRunSpeedUpScale` | **the cap on our speed feature** — 1.7 works because the cap allows it |
| 0xEC..0x108 | `RunSpeed`, `DashSpeedScale`, `CrouchSpeed`, `CreepSpeed`, `StropSpeed`, `CatapultSpeed` | base locomotion |
| 0x3080..0x30A0 | `ShootRangeUpperLimit`, `LowerLimit`, `Squat…`, `Lie…`, `HandIceWallAimLimit*` | aim-assist range clamps |
| 0x3229 / 0x322A | `CheckFireIntervalForAllWeapons` / `ForSniper` | client-side fire-rate validation |
| 0x32B0 | `TakeDamageStartFireIntervalCheck` | client-side damage cadence check |
| 0x1050 | `NoHeadshotTimeAfterPoseSwitch` | why a pose swap eats the headshot |
| 0x1148 / 0x114C | `AimRotationSensitivityMin` / `Max` | rotation clamps |
| 0x126E / 0x126F | `PVPFireShakeEnable` / `PVEFireShakeEnable` | screen shake on fire |
| 0x2E9C..0x2EA8 | `DebugWeaponAimAssistMaxScore` / `MinScore` / `DampCoefficient` / `DampYSensitivity` | assist tuning |
| 0xC73 | `ShowEnemyFireHint` | enemy fire indicator |
| 0x3176 | `IgnoreEnemyInAimingAdjust` | |
| 0x1911 | `EnableAimAssistChange` | |
| 0x3474 | `WeaponRecoilBarFullValue` | recoil UI/recoil scale |
| 0x2A1F | `IsMarkShowOnHead` | head markers |

**How to reach it from an external.** The block address is not in any object we
already hold, so it needs a signature scan: the layout is fixed, so a candidate
is the address where, at the exact relative offsets, the known default pattern
appears (e.g. `HitDamageRatioHead` > `HitDamageRatioBody` > `HitDamageRatioLimb`,
`RunSpeed` > `CrouchSpeed` > `CreepSpeed`, `MaxRunSpeedUpScale` ==
`MaxDashSpeedUpScale`). Six floats at fixed relative offsets is a strong
signature; false positives are filtered by requiring two disjoint groups to
match at once. Cache the resolved address per match.

**Payoff:** one write per match instead of a per-frame loop, and features that
are impossible per-object become possible (`MaxRunSpeedUpScale`,
`PVPFireShakeEnable`, `CheckFireIntervalForAllWeapons`).

---

## 4. Camera — `FollowCamera` (Player + 0x690)

| Offset | Field | Effect |
|---|---|---|
| 0x78 | `RightOffset` | shoulder offset |
| 0x7C | `UpOffset` | camera height (our "high camera") |
| 0x80 | `BackOffset` | **third-person distance — see over walls** |
| 0x84 | `FOVOffset` | field of view |

`BackOffset` is the strongest of the four: pushing it out puts the camera
behind the wall the player is hugging. LOCAL, one float, no per-frame work.

---

## 5. Shot detection — replace the timestamp heuristic

```
Player + 0xDF0  float LastSmartFireTime   (we use this today)
Player + 0xDF4  bool  IsLastSmartFire     (unused)
```

`IsLastSmartFire` is the boolean the game sets on the frame the smart-fire
decision lands. A 0→1 edge on it is an exact shot event, without the
`float !=` comparison that fires on every float rewrite. Use the edge for
`gShotCounter` and keep the float as a fallback.

Also available and currently unused:

```
Player + 0x259  bool  UGCStartFiring        (used)
Player + 0x7D8  bool  PlayerIsPrepareAttack (used)
Player + 0xAB4  int   TeleportFrameCount
Player + 0xDF4  bool  IsLastSmartFire
Player + 0x3AC  uint  m_KnockDownDamagePerSec
Player + 0x560  float Speed
```

---

## 6. Hit record — `CGKJLKPMGDJ` (pooled, per shot)

This is the object behind `HitInfo`. It is created per shot from an
`ObjectPool`, which is why writing it at rest is meaningless.

| Offset | Field |
|---|---|
| 0x18 | GameObject |
| 0x20 | Collider |
| 0x28 | Vector3 (ray origin) |
| 0x34 | Vector3 (ray direction) |
| 0x40 / 0x4C | Vector3 (hit point / normal) |
| 0x58 | int |
| 0x5C | float |
| 0x74 | Vector3 |
| 0x80 | short (hit part id) |
| 0x88 | `LazyDictionary<short, HILNKKABPJD>` (per-part result) |
| 0x90 | string **hit bone name** |

The client records *which bone was hit* locally at +0x90 and the per-part
result at +0x88. The damage packet carries the ray, not the bone, so a
server-side hit is re-derived from the ray. That is the mechanism behind
"when I actually hit, the damage stays normal": our written ray is replaced by
the game's own ray on the frames where it registers a hit.

Damage event struct `HNLIMBLIANL`:

| Offset | Field |
|---|---|
| 0x10 | int (damage) |
| 0x14 | enum `EHGMCNBHNMD` (damage type) |
| 0x18 | string |
| 0x20 | bool |
| 0x28 | `BEADLMGGGGL` (attacker) |
| 0x40 | `HBIBDMMOOOK` (weapon) |
| 0x4C / 0x58 / 0x64 | Vector3 (hit pos / dir / normal) |
| 0x70 | short |
| 0x72 | bool |
| 0x74 | int |

Entry point: `TakeDamage(HNLIMBLIANL, PIAEKELILCJ, List<float>, uint)` — a
virtual on every `AttackableEntity`. There is no way to call it externally
without code execution in the game process, so this struct is analysis only.

---

## 7. Player API surface worth knowing (methods exist, bodies are stripped)

These signatures tell us which capabilities the engine already implements. For
each one, the setter writes a field we can reach; we do not need to call it.

| Method | What it implies | External equivalent |
|---|---|---|
| `SetXRay(bool, flag)` | game-side wallhack renderer used by scanner skills | flip the XRay flag it writes |
| `SetThermalView()` / `SetAllPlayerThermalView(bool)` | thermal silhouette rendering | same pattern |
| `SetStealth(bool, flag)` / `IsInStealth()` | invisibility state | clear it on enemies |
| `SetVisibleForFootball(bool)` | force model visible | |
| `SetOutlineVisible(uint, bool)` | outline pass | |
| `IsPartialVisible(uint)` / `IsOnlyFlagHidePlayer(uint)` | visibility test | better than our raycast |
| `GetMeshBounds(ref Bounds)` | **exact model bounds** | replaces our head/toe box |
| `GetChestPos(bool)`, `GetCharacterHeight()`, `GetCharacterCenterY()` | bone anchors | |
| `GetWeaponTraceStartPos()` | the true ray origin | |
| `GetTargetDirection()`, `GetVelocity()` | aim/velocity | |
| `GetCurrentFireProgressRate()`, `IsFiring()`, `IsReloading()` | fire state | |
| `IsInNoHeadShotState()` | skills that disable headshots | |
| `SetAimRotation(Quaternion, bool)` | programmatic aim | |
| `SetEAimAssitMode(EAimAssist)` | game aim assist mode | |
| `GetAimAssisYSensitivity(weapon)` / `GetAimAssistDampCoefficient(weapon)` | assist tuning | |
| `SetAimAssistIceWallParams(...)` | assist params | |
| `SetForceMoveVelocity(Vector3, uint)` / `ForceMoveByClientHit(Vector3)` | client-side impulse | fly / dash |
| `SetJumpAscentCrossOverCommand(float, Vector3, bool)` | jump control | |
| `GetSyncStatePos()` | replicated position | |
| `TeleportFrameCount` @0xAB4 | teleport counter | |

`GetMeshBounds` and `IsPartialVisible` are the two that directly improve what
we already ship: an exact ESP/legit box and a real visibility test instead of
the rendered-avatar heuristic.

---

## 8. TssSdt — the complete never-write list (34 fields)

`TssSdt*` wraps a value behind a slot with a checksum. A plain write is
tamper-evidence by construction. Full list from the dump:

| Class | Field |
|---|---|
| `RCC_CarControllerV3` | 0x258 / 0x260 / 0x268 (steer, engine torque, brake torque) |
| `RMCRealisticMotorcycleController` | 0x1A0 / 0x1A8 / 0x1B0 |
| `CAECMHDMNBD` | 0x20 / 0x28 / 0x30 / 0x38 / 0x40 (vehicle + jetpack) |
| `IEHAIBNHEHC` | 0x30 `GJJJCAONEKM`, 0x40 `LBFFGJDDKKM` (weapon stats) |
| `FDGMOLGPGDD` | 0x30, 0x48 |
| `HBIBDMMOOOK` | 0x4A8, 0x628 |
| `MountableVehicleJumpController` | 0xB0 / 0xB8 |
| `LevelProjectile.LAAJFPLNKOC` | 0x30, 0x48 |
| `Vehicle` | 0x2D8 / 0x2E0 / 0x2E8 / 0x2F0 / 0x2F8 / 0x300 / 0x308 / 0x310 |
| `VehicleJumpController` | 0x60 |
| `VehicleSkinPropertyData` | `Params` dictionary |

Note what is **not** on the list: every field in §2 and §3. `PlayerAttributes`
and `UGCWeaponRepItem` carry no integrity wrapper at all.

---

## 9. Ranked recommendations

**Ship first (LOCAL, one write, no CPU):**

1. `PlayerAttributes + 0x1C0..0x1C2` — enemy markers on map / HUD / footsteps.
2. `FollowCamera + 0x80` — `BackOffset` camera distance.
3. `WeaponGunFeelProfileData` curves — spread and recoil zeroed at the source,
   which also lets us delete the per-frame recoil writer.
4. `PlayerAttributes + 0x110/0x111` — `ReloadNoConsumeAmmoclip` / `ShootNoReload`.

**Ship next (needs a game-side decision, still local):**

4b. `GameVarDef` signature scan — `MaxRunSpeedUpScale`, `PVPFireShakeEnable`,
   `HitDamageRatioHead` become reachable with one write per match.

5. Soft-assist tuning (`hip/adsSoftAssist*` + `PlayerAttributes 0x390..0x3A8`).
6. `GetMeshBounds` for the ESP and legit box.
7. `IsPartialVisible` for the "check visible" gate.

**Measure before shipping (server-owned):**

8. `PlayerAttributes 0x15C` `DamageAdditionScale`, `0x178`
   `BuffWeaponDamageScale`, and (UGC rooms) `UGCWeaponRepItem 0x238`
   `DamageRatioHead` / `0x240` `ExtraDamageRate` / `0x24C` `OnceAmmo`.
   One controlled test each decides whether the server re-derives them.

**Do not touch:**

9. Anything in §8.

---

## 10. What this does *not* fix

The silent-aim hit problem. `TakeDamage` and the hit record are per-shot,
pooled, and re-derived server-side from the ray. No external write changes a
hit that the client already resolved. The only lever that moves the game's own
ray is `PlayerAimRotation` (0x614 / 0x628 aux) / `PlayerCurrentAimRotation`
(0x1A8C) inside the fire window — which is a visible, detectable snap, and is
the reason it was removed from the kernel path earlier.

## Gloo wall placement pipeline (OB55 dump + wire format)

| what | where |
|---|---|
| `MatchGame.m_ReplicationEntitis` | MatchGame + 0xC0 — `Dictionary<uint, ReplicationEntity>`, all replicated entities |
| `IceWall.LevelIceWall` | IceWall + 0x90 (view object) |
| `LevelIceWall.m_IceWall` | +0x138 `IceWall[]` (self-referencing — use as the type signature) |
| `LevelIceWall.GPPBIONGPHI` | +0x1E4 `Vector3` placement position |
| `LevelIceWall.PIFBCLOACIJ` | +0x1F0 `Quaternion` placement rotation ← the wall's facing |
| `LevelIceWall.PIODCCGLJND` | +0x1C8 shadow state (`FCIFKKJNAJF`: pos 0x24, rot 0x30, pos2 0x40, rot2 0x4C) |
| `LevelIceWall.Init(...)` | RVA 0x5DCFA24 — spawn entry |
| `LevelIceWall.SyncState(Vector3, Quaternion, uint)` | RVA 0x5DD51D4 — applies pos/rot from replication |
| `LevelIceWall.UpdateShadowState(FCIFKKJNAJF, uint)` | RVA 0x5DCF764 |
| `LevelIceWall.DestroyIceWall()` | RVA 0x5DD4BE0 |

Wire (donor `itsKyze/FreeFireServer`, `match-server/message/icewall.go`, FF
1.70.1 RE, class names differ per build): cmd 218 `RUDP_ADD_ICEWALL`
C->S place request, 29 bytes LE — `u32 Unique`, `i32 WallType`, `i32 x,y,z`
(m*1000), `i16 rx,ry,rz,rw` (q*100), `u8 MovePlatformID`. Server echoes the
same pos/rot in the spawn broadcast (`JJIODFAHEOG`, 40 B) and owns only the
wall id, RepID and HP. **The client is authoritative over position/rotation.**

Internal donor for the flip: `GOHANX1234/dripK` `hook_IceWallOnStart` —
`Quaternion flip = {0,1,0,0}; SetRotation(tf, flip * GetRotation(tf))`.

## Fire speed

| field | offset | note |
|---|---|---|
| `PlayerAttributes.CILIDJHLLJA` | +0x258 | fire-interval scale, `ldr s0,[x19,#0x258]` |
| `PlayerAttributes.ACDHAFOELLK` | +0x270 | second interval scale, `ldr s0,[x19,#0x270]` |
| `PlayerAttributes.FireIntervalScaleBuffECA_AccumulateWithBounds` | +0x268 | wrapper object (`AFBFPNPLNGC`) — do not write |
| `UGCWeaponRepItem.<FireInterval>` | +0x1F8 | per-weapon rep value |
| `UGCWeaponRepItem.<RepeatFireInterval>` | +0x220 | burst/auto gap |

Cross-check: `tttanh48-alt/luvdev-50m` `esp/esp/GameOffsets.mm` (1.132.1
profile: `AttrsFireIntervalScale 0x258`, `AttrsFireIntervalScaleTwo 0x270`,
`AttrsFireIntervalScaleBuffECA 0x268`, `RepFireInterval 0x1F8`).

### Correction — 0x1F0 is a transform cache, not a placement source

Binary evidence (UnityFramework, thin arm64, __TEXT vmaddr 0, so RVA == file
offset):

- `0x5DD1950  bl 0x6b49d04` (Transform.get_position) → `str s0/s1/s2, [x19,#0x1E4]`
- `0x5DD1970  bl 0x6b4a70c` (Transform.get_rotation) → `str s0..s3, [x19,#0x1F0]`
- `UpdateShadowState` (0x5DCF764) copies into `this+0x1C8` only.
- `OnFixedUpdate` (0x5DD5058) interpolates `[shadow+0x24]→[shadow+0x40]` and
  calls `set_position` (0x6b49e10); rotation is never touched.
- No `set_rotation` call exists anywhere in the LevelIceWall / IceWall method
  ranges — the transform is baked by the spawner at Instantiate.

So the wall quaternion must be written on the native Transform:
`LevelIceWall+0x58` (Entity.m_CachedTransform) → `+0x10` (m_CachedPtr).
