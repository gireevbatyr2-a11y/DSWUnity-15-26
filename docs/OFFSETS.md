# OB55 (1.132.1) offsets — dump-verified

Source of truth: `dump/ob55/dump.cs` (Il2CppDumper, branch `dump/ob55-20261207`)
cross-checked against the donor `95yd5qz4fb-gif/-exte@Good`
(`esp/drawing_view/offset.h`, `sources/silent.mm`).

## Aim info (silent aim write target)

`COW.GamePlay.Player`:

| offset | field | type |
|---|---|---|
| 0xE50 | `FDMIEDDNCEC` | `CGKJLKPMGDJ` — primary aim info |
| 0xE58 | `PKIOAMDCOPB` | `CGKJLKPMGDJ` — alternate aim info |
| 0xE60 | `LastAimingInfoFromWeaponAdjusted` | bool |

`CGKJLKPMGDJ`:

| offset | field | meaning |
|---|---|---|
| 0x28 | `HPCOJHGFEEG` | Vector3 |
| 0x34 | `DOJDNHCGFGK` | Vector3 |
| 0x40 | `HLDECMJFKJK` | Vector3 — ray direction |
| 0x4C | `EKPLMDDKOGB` | Vector3 — start position |
| 0x58 | `OLGEMBBDBID` | int |
| 0x5C | `CFIPDNFBKHK` | float — scatter |

Write one object per tick (primary when live). Writing both makes the engine
consume the stale one. Do not write scatter, do not normalise the direction
(donor behaviour).

## Bone nodes (`ITransformNode`, `Transform` at node+0x10)

`Player` exposes 35 `ITransformNode` fields. The humanoid block is
0x698..0x730; the rest (0x9E8..0xA18, 0x2138..0x2178) belong to other rigs.

| body part | offset |
|---|---|
| head | 0x6A0 |
| neck | 0x6A8 |
| chest | 0x6B0 |
| left shoulder | 0x6C0 |
| right shoulder | 0x6C8 |
| left ankle | 0x6D8 |
| right ankle | 0x6E0 |
| left toe | 0x6E8 |
| right toe | 0x6F0 |
| root transform (Unity `Transform`) | 0x700 |
| right hand | 0x718 |
| left hand | 0x720 |
| right elbow | 0x728 |
| left elbow | 0x730 |

Aim modes: 0 = head (hitbox centre), 1 = neck 0x6A8, 2/3 = chest 0x6B0.

## Camera

| offset | meaning |
|---|---|
| CameraControllerManager 0xD8 | MatchGame → manager |
| manager 0x20 / 0x28 | main / alternate Camera |
| Camera 0x10 | internal camera data |
| data 0x80 | view matrix |
| data 0xC0 | projection matrix |

The matrix lives in the **internal camera data**, not in the Camera object,
so the ESP scan must start at `*(camera + 0x10)`.

## Player / match

| offset | meaning |
|---|---|
| Match 0xD8 | local player |
| Player 0x259 | `UGCStartFiring` |
| Player 0x614 / 0x628 | aim rotation quaternion / aux |
| Player 0x770 | AvatarManager |
| Player 0x4A0 | IsClientBot |
