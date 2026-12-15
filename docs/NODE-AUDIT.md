# Node offset audit — app constants vs verified getters

Method: for each offset, list only accesses whose base register is `this`
(`tools/ufre/thisread.py Player <off>`), then look at the owning method name.
"Verified" means a named getter (`GetLeftToeTF`, `GetHipTF`, …) loads it.

| app constant | offset | verified by | status |
|---|---|---|---|
| PlayerHeadNode | 0x6A0 | `get_HeadCollider` 0x5634f3c, `GetHeadTF` 0x56ca948 | OK (node) |
| PlayerNeckNode | 0x6A8 | `GetHipTF` 0x56cac10 | **MISLABEL — it is the hip** |
| PlayerHipNode | 0x6A8 | `GetHipTF` 0x56cac10 | OK |
| PlayerChestNode | 0x6B0 | `GetChestPos` 0x5634a30 | OK |
| PlayerRootNode | 0x6C8 | `HIAKKLNIKFM` + 6 others | OK |
| PlayerLeftAnkleNode | 0x6D8 | `GetLeftAnkleTF` | OK |
| PlayerRightAnkleNode | 0x6E0 | `GetRightAnkleTF` | OK |
| PlayerLeftToeNode | 0x6E8 | `GetLeftToeTF` | OK |
| PlayerRightToeNode | 0x6F0 | `GetRightToeTF` | OK |
| (unused) | 0x6F8 | `get_LeftWeaponTF`, `get_WeaponSecondaryMountTF` | left weapon mount |
| PlayerLeftShoulderNode | 0x708 | `IMEBFFAKFHA` 0x56bc754, `NIPEPOPEBBD` 0x5691104 | unverified name |
| PlayerRightShoulderNode | 0x710 | same two | unverified name |
| PlayerRightHandNode | 0x718 | `get_RightHandTF` | OK |
| PlayerLeftHandNode | 0x720 | `get_LeftHandTF` | OK |
| PlayerRightForeArmNode | 0x728 | `get_RightForeArmTF` | OK |
| PlayerLeftForeArmNode | 0x730 | `get_LeftForeArmTF` | OK |
| PlayerSpineBone | 0x9E8 | `get_SpineBoneTransform` reads 0x6A0/0x6C8/0x9E8 | OK (used as spine) |
| PlayerHeadBone | 0xA00 | `get_HeadBoneTransform` | OK |
| PlayerHipsBone | 0xA08 | `get_HipsBoneTransform` | OK |

## Consequences

* `PlayerNeckNode == PlayerHipNode == 0x6A8`. Silent aim's "neck" point is the
  hip. That is a legitimate aim point, so behaviour is not broken, but the name
  is wrong and the intended neck is never used.
* The real neck is `Player+0x2178`, but it is a lazy cache written by
  `get_NeckBone` (0x57cdf54) on first call — for a remote player it stays null
  until that getter runs, so it cannot be used for silent aim.
* `0x9E8` is a *Transform* cache, not an `ITransformNode`; the ESP collector
  reads it directly (`ESPDataCollector.mm:761`), which is correct.
* Shoulder labels (0x708/0x710) come from binding order, not from a named
  getter; treat them as unverified.
