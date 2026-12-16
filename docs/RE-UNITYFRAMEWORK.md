# UnityFramework / il2cpp — reverse-engineering reference

Living document. Everything here was read out of the shipped binary
(`dump/ob55-20261207:dump/ob55/UnityFramework.bin`, 208 MB) and the matching
`dump.cs` (82 MB), not guessed. Append corrections; never rewrite a claim that
later turns out wrong — add a dated note.

## 1. Tooling in this repo

| tool | what it does |
|---|---|
| `tools/il2cppdb/build.py` | parses `dump.cs` into SQLite: 35 936 classes, 249 725 fields, 324 481 methods (all with RVAs) |
| `tools/il2cppdb/q.py` | queries it: `class Player`, `fields Player`, `field 0x614`, `rva 0x5636F80`, `find AimAssist` |
| `tools/ufre/ufre.py` | disassembles `/tmp/UF.bin`: `dis <addr> <n> [before]`, `bl <addr>` (callers), `scan <lo> <hi> <text>` |

Extracting the image (heavy, keep out of the sandbox if the disk is tight):

```
git show origin/dump/ob55-20261207:dump/ob55/UnityFramework.bin.gz > UF.bin.gz
gunzip -c UF.bin.gz > /tmp/UF.bin
```

`RVA == file offset` for this image: `__TEXT` has `vmaddr 0x0, fileoff 0x0`,
size `0xb1c8000`; `__DATA` follows at `0xb1c8000`; `__LINKEDIT` at `0xbf44000`.

## 2. IFix — every game method is wrapped

Most `Assembly-CSharp` methods start with the same prologue:

```
0x5c1dc94: mov  w0, #0x2a34          ; method id
0x5c1dc9c: movk w0, #2, lsl #16
0x5c1dca4: bl   #0x7104a58           ; IFix.WrappersManagerImpl.IsPatched(id)
0x5c1dca8: cbz  w0, <unpatched body>
0x5c1dcb8: bl   #0x7104b40           ; GetPatch(id)
0x5c1dcc8: b    <patched method>     ; tail call
```

Consequences:

* The static body is the **unpatched fallback**. When a patch exists, the real
  logic runs elsewhere (the hotfix assembly, loaded at runtime).
* `FeatureController.mm` already calls `DisableIFixPatchesOnce()` before it
  starts poking memory, so at runtime the static bodies are what executes. Any
  RE conclusion must be read with that in mind: the shipped app may behave
  differently from the dump unless the patches are disabled.
* Strings are registered lazily through `il2cpp_codegen_string_new`
  (`bl 0xa11121c`) at the top of many methods — those `adrp/add` pairs are
  string literals, not data.

## 3. Player class map (COW.GamePlay.Player)

`Player` inherits `AttackableEntity, NMICHHPBJKH, FOFLCPGGGPJ, IFFHGDAPPEB,
IReusableObjectOwner, JHJKNDNMGKL, MIJFNIMBAAD`. 2000+ fields; the ones that
matter for aim/fire:

| offset | type | name |
|---|---|---|
| 0x0600 | HBIBDMMOOOK | ActiveUISightingWeapon |
| 0x0610 | bool | NextFireActionFromAuxButton |
| **0x0614** | Quaternion | `<AKKPEKIHGAH>` — `GetAimRotation()` reads `s0..s3` here |
| 0x0628 | Quaternion | `<GKOPDDOCJMC>` — aux aim rotation (`GetAuxAimRotation`) |
| 0x0638 | NLIMDENAFNN | m_AimAssist (interface) |
| 0x0640 | PLOAJDMCLGB | m_AimAssistForIceWall |
| 0x0660 | EAimAssist | ADMMKBGOLJL (mode: AllOn=0, OffOnSighting=1, AllOff=2) |
| 0x0690 | FollowCamera | AHNCPOJPPCL |
| 0x0810 | uint | CallSetAimRotationCount |
| 0x0970 | Vector3 | FMLJAIMHDOE |
| 0x0b10 | CGKJLKPMGDJ | AEJHONDBJAD — hit-info slot 3 |
| 0x0b20 | CGKJLKPMGDJ | IACGJCEFEBD — hit-info slot 4 |
| 0x0df0 | float | LastSmartFireTime |
| 0x0df4 | bool | IsLastSmartFire |
| 0x0e34 | float | m_ControlDirectionResetTime |
| 0x0e38 | float | m_AuxAimResetTime |
| 0x0e3c / 0x0e40 | float | m_MinAngleX / m_MaxAngleX (aim-assist cone) |
| **0x0e50** | CGKJLKPMGDJ | FDMIEDDNCEC — hit-info slot 1 (`get_LastAimingInfoFromWeapon`) |
| 0x0e58 | CGKJLKPMGDJ | PKIOAMDCOPB — hit-info slot 2 (`get_LastAuxAimingInfoFromWeapon`) |
| 0x0e60 | bool | LastAimingInfoFromWeaponAdjusted |
| 0x0e84 | float | LastPlayBulletTrackEffectTime |
| 0x0f14 | bool | Is3PStopFire_WaitingChangeClipAnim |
| 0x183c | float | LastFireBtnDownTime |

Four hit-info slots exist, not two. `silent` currently touches only 0xE50/0xE58.

Key methods:

| RVA | method |
|---|---|
| 0x562453c | get_LastAimingInfoFromWeapon |
| 0x5624594 | GetAimRotation — `ldr s0..s3,[x19,#0x614]`, virtual fallback at 0x6d4bf14 |
| 0x562caac | get_LastStartFireTime |
| 0x5633bc0 | get_IsBanAimAssistState |
| 0x5633e84 | get_EAimAssit |
| 0x5633fe4 | SetEAimAssitMode |
| 0x563411c | GetAimAssistOnSighting |
| 0x5636f80 | SetAimRotation(Quaternion, bool) — no direct BL callers (virtual dispatch) |
| 0x56a55e8 | GetAuxAimRotation |
| 0x56a5f94 | get_AimStartPostion |
| **0x56a64c4** | UpdateAiming(float, float, bool) — per-frame aim raycast |
| 0x56cb8c4 | GetAimAssistDampCoefficient |
| 0x56e4b48 | GetCameraTrackableEntityAimRotation |
| 0x57022d0 | IsNeedAimAssists |
| 0x5771118 | get_AimingInfoForVEM |

## 4. Hit-info object (COW.GamePlay.CGKJLKPMGDJ)

`ObjectPoolCallbackBase` subclass, pooled via `ObjectPool<CGKJLKPMGDJ>`.

| offset | type | meaning |
|---|---|---|
| 0x18 | GameObject | collider owner |
| 0x20 | Collider | hit collider |
| 0x28 | Vector3 | **hit point** |
| 0x34 | Vector3 | hit normal |
| 0x40 | Vector3 | ray direction (written from the raycast input) |
| 0x4c | Vector3 | ray origin (shot start) |
| 0x58 | int | layer mask |
| 0x5c | float | distance |
| 0x64 | LKOOALMKJND | hit body part |
| 0x70/0x71 | bool | flags |
| 0x74 | Vector3 | secondary vector |

| RVA | method |
|---|---|
| 0x6394090 | JFAMDJDLFHJ — acquire from pool (76 callers) |
| 0x639413c | KNHLJENANKE — release |
| 0x6394408 | IAHAOJLMANO — copy |

Acquire callers include `Player.UpdateAiming` (0x56a64c4 → call at 0x56a7660,
object stored into `Player+0xE50` at 0x56a70a8), `HBIBDMMOOOK.MKNOPMMPDPO`
(0x5c1664c) and `HBIBDMMOOOK.JBHNJLDLJBH` (0x5c1dc00) — the weapon-side
raycasts — plus camera, projectile and vehicle helpers.

## 5. Packet path

`FBOPIGOLLIF.BBCCPLBEBOJ(hitInfo, out msg)` @ 0x5b60e00 starts with
`ldr s8, [x22, #0x28]!` — the packet carries the **hit point** from the passed
hit-info, not `Player+0xE50`. A second implementation exists at
`DEHPDPPLOML.BBCCPLBEBOJ` @ 0x5bb4044 (other weapon/message family).

This is why writing `+0x28` into the object at `Player+0xE50` only lands by
luck: the fire path passes its **own** freshly acquired hit-info, so the object
we mutate is usually not the one serialised.

## 6. Raycast wrappers

`IPBGFJNGLOH.LBIKIHBPLKC`:

| RVA | signature |
|---|---|
| 0x6397330 | (Vector3 origin, Vector3 dir, float maxDist, ref hitInfo, int layer, GameObject, Func<Collider,bool>) — the body: normalise (`fdiv s1,s13,s0`), `Physics.Raycast` @0x8de4fdc with origin/dir in `s0..s5`, then fill the hit-info |
| 0x639755c | overload with `uint` mask (3 callers: 0x5d17df4, 0x5ff6bc4, 0x5ff7b20) |
| 0x6397e58 | second overload (2 callers: 0x5ff5474, 0x5ff7120) |

The callers live in `CatapultLaunchLineWithHitDetection` and `GrenadeLine` — the
trajectory previews, not the bullet fire path. Bullets use the weapon-side
raycasts listed in §4.

## 7. Silent aim — what the evidence says

Device logs (fix175/176/177):

* fix175: `wr=402 fail=0` — writes land, nothing redirects.
* fix176: point write lands only occasionally (`1–2 bullets per two magazines`).
* fix177: rotation steering works mechanically — `[SA2] rotf ... dot(dir)=1.000`
  proves the quaternion convention and that the engine shoots along our
  rotation — but the crosshair visibly moves, which is exactly what silent aim
  must not do. Gated off (`SilentAimDonorSetRotationSteer`, default false).

Conclusions:

1. `hitInfo+0x40` is an **output** of the engine's raycast; writing it cannot
   change a shot.
2. `hitInfo+0x28` is what the packet carries, but the fire path uses its own
   pooled hit-info, so pre-writing `Player+0xE50` is a race we lose.
3. The aim rotation (`Player+0x614`) **is** the shot input, so steering it
   redirects every bullet — at the cost of moving the view.

## 8. Open questions

* Which hit-info does the fire path hand to `FBOPIGOLLIF.BBCCPLBEBOJ`? Trace the
  caller of 0x5b60e00 (no BL xref — virtual dispatch) through the weapon class.
* `Player+0xB10` / `+0xB20` — two more hit-info slots; who owns them?
* `Player.m_AimAssist` (0x638) and `m_MinAngleX/m_MaxAngleX` (0xE3C/0xE40): can
  the game's own aim assist be widened so the shot bends natively, with no
  camera movement? That is the clean silent path if it exists.
* `Player+0x970 FMLJAIMHDOE` (Vector3) — possible cached aim direction.

## 9. 2026-12-16 night session — added findings

* `Player` has **four** hit-info slots, not two: `+0x0E50` (FDMIEDDNCEC,
  `get_LastAimingInfoFromWeapon`), `+0x0E58` (PKIOAMDCOPB,
  `get_LastAuxAimingInfoFromWeapon`), `+0x0B10` (AEJHONDBJAD), `+0x0B20`
  (IACGJCEFEBD). `silent` writes only the first two.
* `Player.UpdateAiming` @0x56a64c4 acquires a hit-info (call 0x56a7660) and
  stores it at `Player+0xE50` (0x56a70a8) — the per-frame crosshair raycast.
* Weapon-side raycasts: `HBIBDMMOOOK.MKNOPMMPDPO` @0x5c1664c (private void) and
  `HBIBDMMOOOK.JBHNJLDLJBH` @0x5c1dc00 (protected virtual) both acquire from the
  same pool, so the shot uses its own instance.
* Packet builders: `FBOPIGOLLIF.BBCCPLBEBOJ` @0x5b60e00 (base `JNFGDECABIH`,
  which also declares `IDIKOLLGKHJ` / `FEDKLJJPBEO` / `NABPKHLEGJK` taking a
  hit-info) and `DEHPDPPLOML.BBCCPLBEBOJ` @0x5bb4044. The first instruction of
  the first one reads `[x22,#0x28]` — the packet carries the point.
* `EAimAssist` = { AllOn=0, OffOnSighting=1, AllOff=2 }, stored at
  `Player+0x660`; `SetEAimAssitMode` @0x5633fe4 and `get_EAimAssit` @0x5633e84
  are IFix-wrapped, so the real body lives in the hotfix assembly.
* `Player.m_MinAngleX` (0xE3C) / `m_MaxAngleX` (0xE40) are not read anywhere in
  the static image — either dead, or only read from patched code.

### Next experiments, in order

1. Find which slot the fire path serialises. `Player+0xB10`/`+0xB20` are the
   untested ones; a writer that fills **all four** slots with the lead-corrected
   point is a cheap next test.
2. Trace the caller of `FBOPIGOLLIF.BBCCPLBEBOJ` through its vtable (no BL xref;
   `JNFGDECABIH` subclasses). Whoever passes the hit-info decides which object
   matters.
3. Native aim assist: `Player+0x660` (`EAimAssist`) and `Player+0x638`
   (`m_AimAssist`) are the game's own assist path. If a mode/param combination
   makes the shot bend without touching the camera, that is a true silent aim —
   it is also indistinguishable from the game's own feature.

## 10. Game map — where everything lives

Generated dossiers (from `tools/il2cppdb/atlas.py`, regenerate any time):

| file | contents |
|---|---|
| `docs/ATLAS-PLAYER.md` | every Player field + method with RVA |
| `docs/ATLAS-WEAPON.md` | HBIBDMMOOOK (weapon), 798 methods |
| `docs/ATLAS-AIM.md` | aim assist implementations, target record, camera, poser |
| `docs/ATLAS-HIT.md` | hit-info, packet builders, PlayerNetwork |
| `docs/ATLAS-NET.md` | PlayerNetwork |
| `docs/ATLAS-ENTITY.md` | Avatar, AvatarManager, UMASkeleton, BoneData |
| `docs/ATLAS-ANTICHEAT.md` | EAntiHackType, AntiHackCenterDesc, TssSdt* wrappers |
| `docs/ATLAS-GAMEVARDEF.md` | `GameVarDef` — 5 649 global tunables (static, one big block) |

Scale: 35 936 types in 292 namespaces — `COW` 12 738, no-namespace (Unity
modules) 12 410, `proto` 3 927, `message` 3 590, `COW.GamePlay` 3 068,
`tcp` 725, `COW.Gameplay.UGC` 517.

| subsystem | entry points |
|---|---|
| Player | `Player` (4135 methods, 0x55fb330–0x57f7478) |
| Aim/fire | `Player.UpdateAiming` 0x56a64c4, `SetAimRotation` 0x5636f80, `GetAimRotation` 0x5624594, weapon `HBIBDMMOOOK` |
| Aim assist | `IILKFCMKIBG` (0x63b3490–0x63b62xx), `HBLIKOLAEMF` (0x63b8808+), interface `NLIMDENAFNN`, target `OGKFEMJNCGM` |
| Hit record | `CGKJLKPMGDJ` (0x6394090 acquire, 0x639413c release) |
| Damage | `Player.JGIEOGCGFEP(CGKJLKPMGDJ)` 0x56a7f5c, `PlayerNetwork.TakeDamage` 0x5a5a6e8 |
| Packets | `FBOPIGOLLIF.BBCCPLBEBOJ` 0x5b60e00, `DEHPDPPLOML.BBCCPLBEBOJ` 0x5bb4044, base `JNFGDECABIH` |
| Camera | `FollowCamera` (Player+0x690) |
| Entity/ESP | `Avatar` (Player+0xc08), `AvatarManager` (Player+0x770), `UMASkeleton`, `BoneData` |
| Anti-cheat | `EAntiHackType` {ReportConfirmed=0, Compensation=1}, `AntiHackCenterDesc`, `TssSdt*` |

## 11. Aim assist — binary-verified

`IILKFCMKIBG` is the concrete `NLIMDENAFNN` implementation. Its body
(0x63b3490–0x63b6600) reads the weapon's soft-assist data directly:

| WeaponGunFeelProfileData offset | field | loads in impl |
|---|---|---|
| +0x18 | hipSoftAssistStrengthCurve | 16 |
| +0x20 | hipSoftAssistRegionWeights | 11 |
| +0x28 | adsSoftAssistStrengthCurve | 5 |
| +0x30 | adsSoftAssistRegionWeights | 25 |

So the game's own magnetism is data-driven and reachable: the weapon feel row
is a shared object (`HBIBDMMOOOK+0x4A0`) used by every copy of that weapon.
Raising those curves/cones widens an assist the server already expects.

`IILKFCMKIBG` also holds static tunables at class-static +0x00..+0x7C
(`JMPODIHDFHC`, `BENILIIOFIP`, `NGKFAPGJFIG`, `OOBHPOPMAKP`, `AAFMMBBDKHC`,
`GIJGOGPBODP`, `FOBEIKGGMGP`, `KPPMKBBLPOO`, `PDEHGMFDGKN`, `NJJEJFMEKJB`,
`KDENEFFPABD`, `PFEBBJAOHHO`, `NOHPDDGFJCE`, `EMKOODEHFGC`, `OAFKDKNBHNI`,
`ENJNHIIMFLA`) — global coefficients applied to every player.

`HBLIKOLAEMF` (second implementation) exposes
`PMPNKCIAPBC(Quaternion cur, Quaternion wanted, HBIBDMMOOOK, out bool) -> Quaternion`
— the rotation the assist would apply. That is the function to understand if a
"no camera movement, game-side bend" is ever wanted.

## 12. Local aim pipeline — verified chain

`Player.PAJGCLAPGNF` @0x5626d0c is the local aim driver (≈4 KB). Its only
in-function callees that matter:

```
0x5626d0c PAJGCLAPGNF
  ├─ 0x56a17e0 Player.IIPHPPIPEIL(float, float, bool)      x3  ← aim assist update
  ├─ 0x5632ddc Player.GLCNOEKKFPL(Quaternion)              x4  ← writes Player+0x614
  ├─ 0x56a08d0 Player.UpdateClimbCamera
  ├─ 0x5632ddc called again after LevelCatapult / Cannon / vehicle branches
  └─ 0x56347e8 get_MyFollowCamera
```

`GLCNOEKKFPL` @0x5632ddc writes the quaternion with four `str s,[x,#0x614..]`
(0x5632e88) — it is the real setter behind `SetAimRotation` (which itself has
no direct BL callers because it is dispatched through the vtable).

`IIPHPPIPEIL` @0x56a17e0 calls through `m_AimAssist` (interface `NLIMDENAFNN`):
`ldr x8,[x26]` → `ldr x9,[x8,#0x638]` → `blr x9` — the slot number 0x638 there is
a **vtable slot**, not a Player field; do not confuse the two when scanning.

All writers of `Player+0x614` (44 `str s` sites), grouped:

| writer | role |
|---|---|
| `PAJGCLAPGNF` 0x5626d0c | local aim update (input + assist) |
| `SetAimRotation` 0x5636f80 / `GLCNOEKKFPL` 0x5632ddc | public setters |
| `PNODBGHFBOF` 0x5632dc8, `CGLJPGGHAJK` 0x56515cc, `KAGLGMFFJJC`, `PGIBCCIMHJH`, `CFDCFHNIEOE`, `JPHBBLPLDDM` | combat/camera overrides |
| `UpdateClimbCamera`, `StopParachuting`, `OnGetOffVehicle`, `OnGetOffLevelSwing`, `ReviveInitMotionState`, `OnGetInCatapult`, `OnGetInCannon`, `OnStartSkyFalling`, `OnStartPlatformJumping`, `OnCatapultLaunch`, `FaceSafeZoneCenter` | state transitions that reset the aim |
| `PlayerNetwork.InitProperties` 0x5a40bec, `BELNHGONJHD`, `CGOHJAHHLED`, `HFAEACKBEFJ`, `NPCEIONLDHA`, `JLDFEFKDHNC`, `SyncTeleportInfo` | network/remote aim |
| `PlayerCollectionTrial*`, `PlayerForceTutorial*`, `PlayerRushingPets` | bots/pets |

Consequence for silent aim: the local shot direction is `Player+0x614`, written
by `GLCNOEKKFPL` from `PAJGCLAPGNF` every frame. Any external write is either
overwritten by the next `PAJGCLAPGNF` tick (visible snap) or lands inside the
same tick by luck.

### Call-resolution caveat

`tools/ufre/ufre.py bl` resolves targets by nearest method start. Targets in the
il2cpp runtime / metadata region (≈0x6100000, 0xa100000, 0xb000000+) are **not**
game methods — the resolved name is noise. Only trust a resolution when the
target lies inside `[method.rva, next_method.rva)`.

## 13. Fire / hit flow

Weapon update is the virtual `HBIBDMMOOOK.MAMFDNEJAPF(float, float)`, overridden
by ~20 weapon subclasses (`EDKELKADDMB`, `GEJIJAMODGH`, `OKADKJALMHO`,
`HAMENLEEAAM`, `HNOJMILOFEA`, ...). `EDKELKADDMB` is the one whose hit handler
writes `Player+0xDF0 LastSmartFireTime`:

```
EDKELKADDMB.MAMFDNEJAPF 0x5b633a8
  └─ 0x5b63510 → EDKELKADDMB.BJBHFGKPJOD(CGKJLKPMGDJ) 0x5b63674
        └─ writes Player+0xDF0 (0x5b64348)
```

Hit-message construction goes through the weapon manager `GMOCOOEIFMK`:
`GMOCOOEIFMK.AKMEHOPFCJC(...)` @0x5af24b8 instantiates `FBOPIGOLLIF`
(ctor 0x5b61070 called at 0x5af305c), whose `BBCCPLBEBOJ` @0x5b60e00 serialises
the hit point (`[hitInfo+0x28]`).

On the receiving side `Player.JGIEOGCGFEP(CGKJLKPMGDJ)` @0x56a7f5c is called
from **`Player.UpdateAiming`** (0x56a7114, 0x56a77bc, 0x56a7e04) — the crosshair
raycast result is consumed in the same function that produces it.

So a shot's path is:

```
PAJGCLAPGNF (aim) → Player+0x614 → UpdateAiming raycast → CGKJLKPMGDJ
   → JGIEOGCGFEP (local resolution)  and  → MAMFDNEJAPF → BJBHFGKPJOD
   → GMOCOOEIFMK.AKMEHOPFCJC → FBOPIGOLLIF packet (+0x28 point)
```

## 14. Entity / bones (ESP)

| object | where | notes |
|---|---|---|
| `Player+0xC08` | `Avatar` | per-player avatar root |
| `Player+0x770` | `AvatarManager` | skin/model, `SetVisible` @0x58871c4 |
| `UMASkeleton` | avatar child | `boneHashDataLookup` dict at +0x28 |
| `UMASkeleton.GetBoneTransform(int)` | 0x1acb998 | hash → `UMATransform` |
| `UMASkeleton.GetBoneGameObject(int)` | 0x1acba44 | hash → GameObject |
| `UMASkeleton.SetPosition(int, Vector3)` | 0x1acbafc | write-back |

Bone hashes are the usual Unity humanoid hashes; `AddBonesRecursive`
(0x1acb3c4) shows the tree is walked from the avatar root, so head/neck/spine
can be resolved by hash without a fixed chain.

## 15. Anti-cheat surface (dump-side)

* `EAntiHackType` = { ReportConfirmed = 0, Compensation = 1 }.
* `AntiHackCenterDesc` (proto): `id`, `region`, `link` — lobby-side reporting.
* `AssistAntiHackInfo`: `FeedbackType`, `CreditReportInfo`,
  `CreditCompensationInfo` — player-facing "we caught a cheater" items.
* `AntiHackerMemCheckDesc` — memory-check descriptor.
* `TssSdt*` wrappers (`TssSdtInt`, `TssSdtFloat`, `TssSdtSmallFloat`,
  `TssSdtIntSlot`, `TssSdtFloatSlot`, `TssSdtLongSlot`) guard the integrity
  slots listed in `OB55-GOLDEN-FUNCTIONS.md` §8 — never write those.

## 16. IFix scale + slot ownership (final facts of the night)

* `bl 0x7104a58` (IFix `IsPatched`) appears **25 763** times in `__TEXT`;
  `bl 0x7104b40` (`GetPatch`) **25 384** times. Roughly every gameplay method of
  Assembly-CSharp is hotfix-wrapped. The app must keep calling
  `DisableIFixPatchesOnce()` before any field write that expects vanilla logic.
* `Player+0xE50` and `Player+0xE58` are both written by `Player.UpdateAiming`
  (0x56a64c4) — the main and aux crosshair raycasts. `Player+0xB10` /
  `Player+0xB20` are written only by `Player.ClearData` (0x563dc14),
  `Player.HIAKKLNIKFM` (0x5651a38) and the constructor — they are not per-frame
  aim records, so writing them will not affect a shot.
* Server-side flags exist and cannot be cleared locally:
  `tcp.AccountEmulatorTagInfo { emulator_tag, emulatorpool_time }`,
  `tcp.AccountHackerTagInfo { hacker_tag, hackerpool_time, ban_type }`,
  `tcp.AccountMatchBanInfo { ban_type, expire_time }`. Any anti-detection work
  must assume the server already has these fields for the account.
* Plain strings are mostly stripped from the image (IL2CPP metadata is
  compressed); `DataDome` (15) and `AppAttest` (2) still appear as literals.

## 17. How to use this for future features

1. **Look up a field**: `q.py field 0x614` → every class with that offset;
   `q.py find Aim` → names.
2. **Look up a function**: `q.py rva 0x5636F80`; then
   `ufre.py dis <rva> 60` and `ufre.py bl <rva>` for callers.
3. **Find who writes a field**: the scans in §12/§16 (stores by offset) are the
   fastest route from an offset to the code that owns it. Remember vtable slots
   share the same `[xN,#off]` syntax — verify the base register is a field, not
   an interface object.
4. **Before any write**: check the TssSdt never-write list
   (`OB55-GOLDEN-FUNCTIONS.md` §8) and the `NEVER-WRITE` map in `AGENTS.md`.

## 18. GameVarDef — the global tunable block

5 649 static fields in one class. Examples relevant to aim/fire:
`EnableStropAimAssist` 0x153, `EnableBeAimAssistWhenStropDash` 0x154,
`AssistantRaycastFPPOffsetDis` 0x88, `FollowEmoteFreeCameraInheritAimRotation`
0x1a0, `EnableFixRedAimingSpot` 0xc98, `NoHeadshotTimeAfterPoseSwitch` 0x1050,
`OneShotLimitInOneFrame` 0x113c, `BulletDropSoundDelay` 0x8f8.
Static fields live in the il2cpp class object (resolved at runtime through the
metadata), so patching them needs the class pointer, not a fixed address.

## 19. Update loop + camera + visibility (continued sweep)

`Player.PAJGCLAPGNF` (aim) is called from
`Player.UpdateKinematics_UsingPhysicalCCT(float, float)` @0x56268d8, which has no
direct BL callers — it is dispatched from the engine update tick. So the local
aim recompute happens once per physics/kinematics update, not per render frame.

`FollowCamera` (Player+0x690) is mostly offsets (`RightOffset` 0x78,
`UpOffset` 0x7c, `BackOffset` 0x80, `FOVOffset` 0x84, plus static
`C_OFFSET_*`). Camera rotation itself is not stored here; the aim rotation is
the authority (`Player+0x614`) and the camera follows it.

Visibility surface (ESP-relevant):

| RVA | method |
|---|---|
| 0x563b10c | `Player.IsVisible()` |
| 0x563b170 | `Player.IsVisibleByFlag(uint)` |
| 0x563b1dc | `Player.IsFPPVisible()` |
| 0x563b3dc | `Player.IsOnlyFlagHidePlayer(uint)` |
| 0x563c3b0 | `Player.IsStreamerVisible()` |
| 0x563c4c8 | `Player.IsPartialVisible(uint)` |
| 0x564a6c4 | `Player.SetVisible(uint, bool)` |
| 0x58871c4 | `AvatarManager.SetVisible(bool, bool)` |
| 0x67a2438 | `UGCAimAssistEntity.IsVisible()` |

New generated dossiers: `docs/ATLAS-WEAPONFEEL.md` (WeaponGunFeelProfileData —
every soft-assist/spread/recoil curve), `docs/ATLAS-ATTRS.md`
(PlayerAttributes — every buff/flag field).

## 20. Hit resolution, network prefetch, IFix internals, GameFacade

`Player.JGIEOGCGFEP(CGKJLKPMGDJ)` @0x56a7f5c is **target resolution**, not
damage: when the argument is null it falls back to `Player+0xE50`
(`0x56a8030: ldr x19,[x20,#0xe50]`), then reads `hitInfo+0x18` (the hit
GameObject) and resolves it to a Player (`0x744749c`, `GetComponent`-style).
So `UpdateAiming` raycasts, then resolves the crosshair target — the hit-info
object at `+0xE50` is a first-class input of that resolution.

`PlayerNetwork.UpdateBehavior` @0x5a551f8 acquires a hit-info at 0x5a55b24 and
then computes a position from the player transform (`[x19,#0x4d8]`, half-height
`[x9,#0x820]`, `*0.5`, add) — a network-side prefetch/verification point, not a
shot.

IFix internals (namespace `IFix`):

| class | role |
|---|---|
| `IFix.WrappersManagerImpl` | `IsPatched(int)` 0x7104a58, `GetPatch(int)` 0x7104b40, `CreateWrapper(int)` |
| `IFix.ILFixDynamicMethodWrapper` | per-method replacement holder |
| `IFix.Core.PatchManager` | `OptimizeLoad`, `readMethod`, `getMapId` — loads the hotfix IL |
| `IFix.Core.VirtualMachine`, `Code`, `Instruction`, `Value` | full IL interpreter |
| `IFix.IDMAP0..4` | method-id maps used by the wrappers |

Patches are IL bytecode interpreted at runtime, keyed by method id; that is why
`DisableIFixPatchesOnce()` makes the static bodies authoritative.

`GameFacade` static surface (class statics, resolved through metadata):
`CurrentGame` 0x0, `CurrentMatchGame` 0x8, `LocalPlayerUserID` 0x58,
`RegionID` 0x60, `m_GameServerAddr` 0x88, `m_GameServerPort` 0x90,
`GameServerMatchID` 0xa8. `GameFacade.CurrentCameraControllerManager()` is
called from the aim update (0x5927f58).

## 21. Roster, identity, health

* `BaseGame.sAllEntities` (static `Dictionary<uint, Entity>`, +0x8) and
  `sTickedEntities` (+0x0), `sAllLEntities` (+0x10) — the global entity
  registry; every Player is an `Entity` (`m_EntityInfo` 0x30,
  `m_CachedTransform` 0x58, `m_UniqueID` 0x60, `m_ProxyType` 0x64).
* `MatchGame.OnAddPlayer(Player)` 0x5aa158c / `OnDelPlayer` 0x5aa15e8 —
  the per-match roster callbacks.
* Player identity fields: `TeamModeID` 0x434, `OriginalNickName` 0x498,
  `TeamMapMark` 0x52c. Team change event `PlayerChangeTeamEvt` (static 0xf0),
  HP change event `m_PlayerHPChangeEvt` (static 0x8).
* Health getters: `Player.get_CurHP` 0x56ab6c8, `Player.get_MaxHP` 0x5612d10.
  The app already disables the IFix wrappers for these two (method ids 0x23bb /
  0x23bc in the wrappers array) before reading HP — keep that order.
* `PlayerAttributes` (Player+0x768) carries `BuffEcaHpLossScale` @0x148,
  `DamageAdditionScale` 0x15c and the rest of the buff block; the full list is
  in `docs/ATLAS-ATTRS.md`.

## 22. CORRECTION — vtable slots masquerade as field reads

A scan for `ldr x2,[x8,#0xe50]` inside the weapon range returned 6 hits and the
first draft read them as "weapon update consumes Player+0xE50". Disassembly at
0x5c41398 shows:

```
ldr x8, [x19]        ; x8 = object vtable
ldr x9, [x8, #0xe48] ; vtable slot
ldr x2, [x8, #0xe50] ; vtable slot
blr  x9              ; virtual call
```

So `[x8,#0xe50]` is a **vtable slot**, not a Player field. Conclusion: an
offset-only scan of loads cannot prove field access. Only `str`-family writes
inside a method whose `x0` is the `this` pointer (or a parameter known to be a
Player) are reliable evidence. Treat every "reads field X" claim as unproven
until the base register is traced.

That also means: nothing found so far proves the weapon update consumes
`Player+0xE50`. The only proven consumers of `+0xE50` remain
`UpdateAiming` (writer) and `JGIEOGCGFEP` (null-argument fallback reader,
0x56a8030).

## 23. Tool: field-writer scan, and the aim-target field

`tools/ufre/writers.py <offset> [--class Player]` lists every `str*` site for a
field offset and resolves it to the owning method (with the count of sites per
method). It prints the caveat in its own header: a hit proves *some* object at
that offset is written, not that it is the Player — trace the base register.

First real use, `Player+0xE68` (`LastAimingTargetFromWeapon`, type
`OGKFEMJNCGM`):

```
0x563dc14  Player.ClearData()                                sites=1
0x56a596c  Player.set_LastAimingTargetFromWeapon(OGKFEMJNCGM) sites=1
0x56a64c4  Player.UpdateAiming(...)                           sites=4
0x573eff8  Player.IsReallyInStealth()                         sites=1
0x5763984  Player.BJJGFJJJPCP(LevelTriggerFootball, bool)      sites=1
```

So `UpdateAiming` is the authority for "who is under the crosshair", and it
writes that field four times per call. Getters:
`get_LastAimingTargetFromWeapon` 0x56a5964,
`get_LastAimingInfoFromWeapon` 0x562453c (both have no direct BL callers —
they are used through properties/virtual dispatch).

Practical consequence: the game keeps its own "current aim target" object. A
silent aim that writes `+0xE50`'s point but leaves `+0xE68` pointing at the
old target creates an internal contradiction. Any future silent-aim experiment
should either write both consistently or write neither and rely on the HID path.

## 24. Shot send chain (trace complete)

```
GMOCOOEIFMK.NNBBLIAEGID(uint, uint, uint, uint, string) 0x5acb56c
  └─ GMOCOOEIFMK.CGDBNPCDKPB(uint, uint, uint, string, uint) 0x5acf8f4
       └─ GMOCOOEIFMK.AKMEHOPFCJC(IJHHJLDNMGH, bool, uint, string, ...) 0x5af24b8
            ├─ new FBOPIGOLLIF (ctor 0x5b61070 @0x5af305c)
            └─ GMOCOOEIFMK.NPGDGMFKCOJ(CDMMCIIFHGM) 0x5acfaa8   ← transport wrapper
```

`GMOCOOEIFMK` is the per-player weapon manager (static dictionaries keyed by
weapon id at +0x0/+0x8, per-player instances at +0x38/+0x40/+0x50/+0x58).
`NNBBLIAEGID` is the high-level "fire event" entry; `NPGDGMFKCOJ` is where the
serialised message leaves the weapon layer.

All of this runs inside the game process — an external writer cannot inject a
packet here without a code cave, and the server still validates the shot
against its own state. That is why the HID path (real input) and the game's own
assist data remain the only clean levers.

## 25. Aim-assist component lifecycle

`Player` fields around the assist:

| offset | type | name |
|---|---|---|
| 0x638 | `NLIMDENAFNN` | `m_AimAssist` |
| 0x640 | `PLOAJDMCLGB` | `m_AimAssistForIceWall` |
| 0x648 | bool | `<OAOKFMELHON>` (backing) |
| 0x64c | float | `LAOENCJCNBI` |
| 0x650 | bool | `DKADELEBMBB` |

Writers of `m_AimAssist` (from `tools/ufre/writers.py 0x638 --class Player`):

```
0x5631b58  Player.get_HasHelmet()          (read-only site, false positive)
0x563dc14  Player.ClearData()
0x5654094  Player.OnFireModeChanged(bool)  ← the assist object is swapped here
```

So the assist implementation is replaced when the fire mode changes (hip vs
ADS), which matches `IILKFCMKIBG` reading separate hip/ADS curve pairs from
`WeaponGunFeelProfileData`. A future feature that wants stronger magnetism
should act on the weapon feel data, not on the component pointer: the pointer
is replaced on every fire-mode change.

## 26. Aim assist — full implementation map (NLIMDENAFNN)

The interface (`internal interface NLIMDENAFNN`, COW.GamePlay, TypeDefIndex
34242) has nine slots:

| slot | signature | role |
|---|---|---|
| 0 | `bool JGEGPDDGMFC()` | has target |
| 1 | `OGKFEMJNCGM CKCKEGFBHIG()` | get target |
| 2 | `void OCCNLKGCLDI(Vector3, HBIBDMMOOOK)` | feed candidate |
| 3 | `void KAAKGONEKKH(Vector3, HBIBDMMOOOK)` | feed candidate (alt) |
| 4 | `Quaternion PMPNKCIAPBC(Quaternion cur, Quaternion wanted, HBIBDMMOOOK, out bool)` | the bend |
| 5 | `void ANMICDPLJKI()` | reset |
| 6 | `bool GIKMLNMHPKM()` | active |
| 7 | `bool LLADMDAJAKB(Vector3)` | in-cone test |
| 8 | `float MDFGEKCFFDM()` | strength |

Implementation `IILKFCMKIBG` (Player+0x638 when hip/ADS mode is active):

| RVA | method | notes |
|---|---|---|
| 0x63b3490 | `.ctor(Player)` | owner |
| 0x63b3a40 | `OCCNLKGCLDI(Vector3, weapon)` | slot 2 |
| 0x63b49e8 | `GJHMMKFHBEG(weapon, target, bool)` | score one candidate |
| 0x63b5bf8 | `PPGGKLPKHOJ(HICCICBLAIN, Vector3, weapon)` | evaluate candidate |
| 0x63b667c | `HAFPOMNLLMP(List<CGKJLKPMGDJ>)` | ingest raycast hits |
| 0x63b67a0 | `KAAKGONEKKH(Vector3, weapon)` | slot 3 |
| 0x63b6a18 | `PMPNKCIAPBC(cur, wanted, weapon, out bool)` | slot 4 — the bend |
| 0x63b71c0 | `NADFAIJOJNL(weapon)` | per-weapon tuning |
| 0x63b75f0 | `ANMICDPLJKI()` | slot 5 |
| 0x63b7c10 | `LLADMDAJAKB(Vector3)` | slot 7 |

Instance layout (readable with kernel r/w once the impl pointer is known):

| offset | field |
|---|---|
| 0x10 | `HICCICBLAIN OKAPDOOHFNM` (current candidate) |
| 0x18 | `HICCICBLAIN KMLGDDGCDDE` (best candidate) |
| 0x20 | `List<HICCICBLAIN> EEDDLJAIMCK` (all candidates) |
| 0x30 | `Player MHJCLOPOBAA` (owner) |
| 0x38 | `RingBuffer<Vector3> OALEHDMFGCK` |
| 0x40 / 0x48 / 0x50 | `List<CGKJLKPMGDJ>` (raycast hit lists) |
| 0x58 | `Func<Collider,bool> IPHOHADKBFC` (filter) |
| 0x70 | `Dictionary<BEADLMGGGGL, Player>` |

`HICCICBLAIN` (candidate): `OGKFEMJNCGM ACDFJMNGHCM` +0x18, floats
+0x20/+0x24/+0x28/+0x2c/+0x30, bool +0x34, float +0x38.

### The bend, instruction level

`PMPNKCIAPBC` ends with:

```
0x63b6d04 bl HBIBDMMOOOK.PFIFNGPJCPM()      ; max assist range
0x63b6d08 fsub s0, s13, s0                  ; maxRange - distance
0x63b6d0c fdiv s0, s0, s12                  ; / maxRange
0x63b6d10 fmov s1, #1.0
0x63b6d14 fcmp s0, s1 / fcsel / fsub        ; clamp to [0,1]
0x63b6d24 fcsel s13, s1, s2, mi             ; 0 when negative
...
0x63b70a0 bl Transform.get_position         ; target position
0x63b70d8 fsub s0, s14, s15                 ; target - origin
0x63b7148 bl MathUnity.LookRotation(forward, up)
0x63b7174 bl Quaternion.Lerp(cur, wanted, t)
```

So the game's magnetism is exactly:

```
t        = clamp01((maxRange - distance) / maxRange) * curve(distance) * regionWeight
wanted   = LookRotation(target - origin, up)
result   = Lerp(currentAim, wanted, t)
```

Consequences:

1. `t` is bounded by the weapon feel curves — raising them widens the assist
   without ever producing a teleport, because `Lerp` is applied to the current
   aim each tick.
2. The assist is a *continuous* pull, so a strong curve looks like a smooth
   drag, not a snap. That is the visual the game itself produces.
3. `LLADMDAJAKB(Vector3)` is the cone test; a target outside the cone is never
   considered regardless of the curves.

## 27. Cone test, decoded

`IILKFCMKIBG.LLADMDAJAKB(Vector3)` @0x63b7c10 is the assist's in-cone test.
Decoded from the disassembly:

* it rejects when the player is not in the right state (`Player` state call
  0x5659078 must return 8) or when `GameFacade`-side flags
  (`[x0,#0x728]`, `[x0,#0x729]`) are not 1;
* it computes a 2D direction in screen/aim space (`fadd s11,s0,-0.5` on the
  projected point — the same 0.5 centering used by `HBIBDMMOOOK+0x4e4` and
  `+0x4e8` region weights), normalizes it and the aim direction, then takes the
  dot product and clamps it to `[-1, 1]`;
* `acos(dot)` is converted to degrees with the constant **0x42652ee1 =
  57.29578f** and compared against **0x42200000 = 40.0f**;
* the first candidate whose angle is below 40 degrees wins.

So the cone is 40 degrees half-angle in this path, expressed in degrees after
`acos`. The `*OuterAngle` / `*BestAngle` / `*InnerAngle` fields from
`WeaponGunFeelProfileData` shape the strength *inside* that cone, not the cone
itself.

Also note the loop scans a list of colliders (`0x7e1fa4c` = list indexer,
`Collider.bounds` at 0x63b7ee0) and skips entries closer than a small epsilon
(3.35e-21 squared distance — effectively a zero check).

## 28. Vehicle / camera / net message dossiers

| file | classes |
|---|---|
| `docs/ATLAS-VEHICLE.md` | `Vehicle`, `LevelVehicle` (714 lines) |
| `docs/ATLAS-CAMERA.md` | `CameraControllerManager`, `FollowCamera` (258) |
| `docs/ATLAS-NETMSG.md` | `CDMMCIIFHGM` (message base), `JNFGDECABIH` (107) |

`CameraControllerManager` is the camera mode authority the aim update queries:
`IsTwoDimensionCtrlMode` 0x58e2404, `IsLookDownCtrlMode` 0x58e23a4,
`GetCurrentECameraControllerType` 0x58e2034 — all called from
`PAJGCLAPGNF` before it writes the aim rotation, which is why 2D (UGC/emote)
modes need their own handling.

## 29. GGP verify-check path (anti-cheat surface that sees the aim)

`Player.FlushGGPVerifyCheckBuf` @0x5632fe0 is the game's hook into GGP
(Garena's protection SDK):

```
0x5633074 ldrb w8,[x19,#0x624]     ; GGP verify-check pending flag
0x5633080 strb wzr,[x19,#0x624]    ; consume it
0x563309c mov  w9,#0x458c          ; global toggle inside [x0+0xb8]
0x56330a4 cmp  w8,#1               ; only when enabled
0x5633110 ldrb w8,[x19,#0x420]     ; per-player gate
0x5633148 ldr  s0,[x19,#0x614]     ; AIM QUATERNION x,y,z,w
0x563314c ldr  s1,[x19,#0x618]
0x5633150 ldr  s2,[x19,#0x61c]
0x5633154 ldr  s3,[x19,#0x620]
0x56331b0 b    0x7461ea0           ; native GGP call (quaternion, config ptr)
```

Related members on `Player`:

| offset | meaning |
|---|---|
| 0x420 | per-player GGP gate bool |
| 0x624 | "verify check pending" flag |
| 0x628..0x634 | second quaternion (getter 0x56331b8, setter 0x56331cc) |
| 0x648 | bool read by 0x56331e0 |

Also `Player.MarkGGPVerifyCheckBufPending` @0x5632f7c sets the flag, and
`UIModelLogin.ProcessffantihackGGP` @0x73659272 handles the server's
`ffantihack` GGP messages; `MHJKABKLFEB.AGGPJNIANGC` @0x35573284 is the raw
reporter with eight string arguments.

Consequence for any aim feature: the local aim quaternion is reported to GGP
whenever a verify check is pending. A rotation that jumps between frames is
exactly what that channel is built to notice. This is the concrete reason the
HID/smooth path is preferable to raw quaternion writes.

## 30. `CGKJLKPMGDJ` — the hit/aim info object

`Player+0xE50` and `+0xE58` are **references** (`CGKJLKPMGDJ`), not inline
vectors: `Player+0xE50` is `FDMIEDDNCEC`, `+0xE58` is `PKIOAMDCOPB`. Every
reader dereferences first (`ldr x19,[x20,#0xe50]` then `ldr x8,[x19,#0x18]`).

Layout (COW.GamePlay, ObjectPoolCallbackBase):

| offset | type | name |
|---|---|---|
| 0x18 | GameObject | JHAINOBIFMA |
| 0x20 | Collider | JINDNOFABKB |
| 0x28 | Vector3 | HPCOJHGFEEG |
| 0x34 | Vector3 | DOJDNHCGFGK |
| 0x40 | Vector3 | HLDECMJFKJK |
| 0x4C | Vector3 | EKPLMDDKOGB |
| 0x58 | int | OLGEMBBDBID |
| 0x5C | float | CFIPDNFBKHK |
| 0x60 | int | GABPHAKNADH |
| 0x64 | LKOOALMKJND | DKPDBLLJEAA |
| 0x68 | PhysicMaterial | DIDOKHNBBAD |
| 0x70/0x71 | bool | EFMBNPNFGHM / CEOKOILBODN |
| 0x74 | Vector3 | ONMKMEGMHOL |
| 0x80 | short | CLOLKHNMNEK |
| 0x88 | LazyDictionary | MGBCGEBLKJB |
| 0x90 | string | ANJGNHKHOKO |

The app writes the silent-aim ray at `+0x40` (direction) and `+0x4C` (origin),
a convention taken from the Minhduchehe donor and device-proven there. The dump
does not name those two fields semantically, so treat the mapping as
donor-verified rather than disassembly-verified.

`KNHLJENANKE(CGKJLKPMGDJ)` 0x639413c is a plain wrapper over the pooled copy
(0x861cd10); `OnCollected` 0x6394204 returns the object to the pool, so a
pointer cached across frames can be recycled — re-read `Player+0xE50` instead of
holding it.

## 31. `m_AuxAimResetTime` — the aim Lerp time constant

`Player.PAJGCLAPGNF` (0x5626d0c, the per-physics-tick aim update) ends its
"aim toward target" branch with:

```
ldr  s15,[x19,#0xe38]              ; Player.m_AuxAimResetTime
bl   0x5926b14                     ; GameFacade.GetRevisedValueBySystemFPS(v)
bl   0x8d4d684                     ; Quaternion.Lerp(a, b, t)
str  s0..s3,[x19,#0x628]           ; Player+0x628 <GKOPDDOCJMC> aux quaternion
```

So `0xE38` is the smoothing time constant of the engine's own aim blend, and
`0x628..0x634` is where that blend lands each tick. A value of 0 makes the
`Lerp` instant (the app's own comment already says "0 => immediate target
switch"); a large value makes the aim crawl.

This is the cleanest "snap" lever in the engine: it does not touch the primary
aim quaternion (0x614), it only shortens the time constant the game itself uses.
Pair it with whatever target the game already picked (`Player+0xE68`) and the
snap looks like the engine's own assist.

`Player.IsFiring` @0x56200f0 resolves `GetWeaponOnHand()` and then calls
`CDMMCIIFHGM.DEIPJDIGKIP` @0x5b1d7bc (a null check on the weapon component in
the native path; the real state lives behind the IFix patch). For a fire-window
signal prefer the named flags: `Player+0x848` (`get_IsPrepareAttack`) and
`Player+0x37C` (`LastStartFireTime`), both verified in `docs/OFFSET-AUDIT.md`.

`Player.IsVisible` @0x563b10c is `BitArrayBoolean.op_Implicit(Player+0xAD0)` —
i.e. visibility is bit 0 of the `BitArrayBoolean` at 0xAD0, which is what
`GameOffsets::PlayerModelVisibilityState` already reads.

## 32. `FlushGGPVerifyCheckBuf` — exactly what the verify check ships

`Player.FlushGGPVerifyCheckBuf` @0x5632fe0, native path:

```
ldrb w8,[x19,#0x624]        ; pending flag
cmp  w8,#1 ; b.ne -> return
strb wzr,[x19,#0x624]       ; consume
ldr  x0,[GameFacade TypeInfo] ; [x0+0xb8] = static fields
ldrb w8,[x8,#0x458c]        ; global enable toggle
cmp  w8,#1 ; b.ne -> return ; nothing sent when the toggle is off
ldrb w8,[x19,#0x420]        ; bit0 -> use the IFix getter path
... else:
ldr s0..s3,[x19,#0x614]     ; Player+0x614 aim quaternion
bl   0x7461ea0 (w0=1, x1=static obj, s0..s3)
```

`0x7461ea0` forwards to `0x74620d4` with `w0=0xF1` — an opcode-tagged dispatch of
the quaternion (the verify-check payload).

Consequences for any aim design:

* The payload is the **aim quaternion**, sampled at flush time.
* It is sent only when `Player+0x624` is 1, and only when the global toggle at
  `GameFacade` static `+0x458C` is 1.
* A written quaternion that does not correspond to a plausible input rotation
  is the only thing this check can see. Rate-limited steering and HID input both
  produce plausible streams; a hard snap does not.

`MarkGGPVerifyCheckBufPending` sets `Player+0x624`. The same byte is cleared by
`ClearData`, so the flag is per-life.

## OB56 (2026-12-16) — second dump, and the layout moved

Source: release `fix2` assets `default.zip` (`UnityFramework` 207 300 128 B, thin arm64,
`__TEXT` 0xb08c000 at fileoff 0 → RVA == file offset; `global-metadata.dat` 58 856 920 B,
metadata v31, 40-byte `Il2CppMethodDefinition`, see BUG-170).

Dump: `dump.cs` 82.6 MB, **43 954 classes / 261 502 fields / 335 137 methods**
(OB55: 35 936 / 249 725 / 324 481). Index: `/workspace/dumps/ob56/dump56.sqlite`
(`IL2CPPDB=... tools/il2cppdb/q.py ...`). New helper: `tools/il2cppdb/getoff.py`
follows the IFix `cbz w0, <body>` prologue and prints the displacement the real body
touches, so obfuscated fields still yield an offset.

`COW.GamePlay.Player` fields that matter, OB55 → OB56 (each one verified from the
getter/setter, never from the version number):

| field | OB55 | OB56 | evidence |
|---|---|---|---|
| aim quaternion (written by UpdateAiming) | 0x614 | **0x68C** | `UpdateAiming` @0x5b8fb34 loads `s9..s12` from 0x68c/0x690/0x694/0x698 |
| LastAimingInfoFromWeapon (record ptr) | 0xE50 | **0xF18** | `get_LastAimingInfoFromWeapon` @0x5b099c4 → `ldr x0,[x19,#0xf18]` |
| LastAuxAimingInfoFromWeapon | 0xE58 | 0xF20 | adjacent field of the same type |
| LastAimingInfoFromWeaponAdjusted | — | 0xF28 | bool right after the pair |
| IsPrepareAttack | 0x848 | **0x8C8** | `get_IsPrepareAttack` @0x5b1c57c → `ldrb w0,[x0,#0x8c8]` |
| IsReallyDead | 0xA6C | **0xB04** | `get_IsReallyDead` @0x5b1dd60 body |
| LastSmartFireTime | 0xDF0 | **0xEB0** | field name is un-obfuscated |
| LastBulletTrackEffectTime | 0xE84 | 0xF4C | `LastPlayBulletTrackEffectTime` |
| LastFireBtnDownTime | 0x183C | **0x19EC** | field name |
| UGCStartFiring | 0x259 | 0x2D1 | field name |
| IsClientBot | 0x4A0 | 0x518 | field name |
| MainCameraTransform | 0x3E8 | 0x460 | field name |
| OriginalNickName | 0x498 | 0x510 | field name |
| RootNode (RootTF) | 0x6C8 | **0x748** | `RootTF` @0x5b1a104 body |
| IsDead | 0x7C | 0x7C | `AttackableEntity::get_IsDead` @0x5de7440 → `ldrb w0,[x19,#0x7c]` |
| PRIDataPool | 0x70 | 0x70 | `get_PRIDataPool` @0x5cfa234 body |

**The shift is not a constant.** +0x78 in the 0x2xx–0x7xx region, +0x80 at 0x848,
+0x98 at 0xA6C, +0xC0 at 0xDF0, +0xC8 at 0xE50, +0x1B0 at 0x183C. Fields below ~0x250 and
the inherited `AttackableEntity` block (IsDead 0x7C) are untouched. Never derive one
offset from another — re-derive each from its own accessor.

The hit record type is now `COW.GamePlay.JNHPMNJDKEN` (OB55 `FDMIEDDNCEC`), layout
identical: 0x18 GameObject, 0x20 Collider, 0x28/0x34/0x40/0x4C Vector3, 0x58 int,
0x5C float, 0x60 int, **0x64 enum `EPKKBKAKNIP` (Default 0 / Head 1 / Body 2)**,
0x68 PhysicMaterial, 0x70/0x71 bools, 0x74 Vector3, 0x80 short.
