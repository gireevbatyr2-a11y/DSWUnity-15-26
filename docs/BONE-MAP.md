# Player bone map (verified from getters)

Derived by disassembling each `Player.get_*Bone*` accessor and reading the field
offset it loads. Offsets are on the `Player` object itself; every `ITransformNode`
is a wrapper whose transform is at `node + TransformNodeTransform` (the app uses
`+0x10`, see `Cofi/Core/GameLogic.mm:getTransNode`).

## Named ITransformNode fields (0x2138–0x2178)

| offset | field | getter |
|---|---|---|
| 0x2138 | LFIGLLJCDOG | `get_LegBoneLeft` 0x57cd3f4 |
| 0x2140 | HOPHAMCLGOA | `get_LegBoneRight` 0x57cd560 |
| 0x2148 | BKDOIIEJBFI | `get_ArmBoneLeft` 0x57cd6cc |
| 0x2150 | BOHFADPGJKH | `get_ArmBoneRight` 0x57cd838 |
| 0x2158 | FKHGDFCPCFE | `get_FootBoneLeft` 0x57cd9a4 |
| 0x2160 | KMMMDCDJOLD | `get_FootBoneRight` 0x57cdb10 |
| 0x2168 | FCFGLFMIBOO | `get_HandBoneLeft` 0x57cdc7c |
| 0x2170 | BDJLHMNECMA | `get_HandBoneRight` 0x57cdde8 |
| 0x2178 | DLAHJBJFMCF | `get_NeckBone` 0x57cdf54 |

## Cached bone Transforms (0x9E8–0xA18)

| offset | field | meaning | getter |
|---|---|---|---|
| 0x9E8 | NCCNDGLMCPO | bone root / weapon anchor | used by `KickFootballAnim` |
| 0x9F0 | GFCGCJHALMF | shoulder | `get_ShoulderBoneTransform` 0x5619cc0 |
| 0x9F8 | DCIAIIFBKKO | right leg | `get_RightLegBoneTransform` 0x5639de4 |
| 0xA00 | LHICEKMGJOB | **head** | `get_HeadBoneTransform` 0x563a1e0 |
| 0xA08 | EPMOHABCMOL | hips | `get_HipsBoneTransform` 0x5639f38 |
| 0xA10 | FGNPFOOCBID | "bip" (root) | `get_BipBoneTransform` 0x563a08c |
| 0xA18 | HCKGMOKBBLF | left weapon anchor | `get_BoneLeftWeapon` 0x563a334 |

`get_HeadBoneTransform` / `get_NeckBone` are lazy: they read the field, and if it
is null they resolve the bone once and write the cache back (0x563a290,
0x57ce008). Reading these fields therefore only works after the avatar has been
bound.

## Generic node set (0x698–0x730)

Bound by `Player.HIAKKLNIKFM` 0x5651a38 (≈1970 instructions, one
`GetBoneTransform(name)` call per node, stored in sequence):

| offset | field |
|---|---|
| 0x698 | EPDCPFACIPG |
| 0x6A0 | GBKFHDFCPMD |
| 0x6A8 | COBFGNOIPMF |
| 0x6B0 | FFFPCADFFGA |
| 0x6B8 | CBHHCCNKOND |
| 0x6C0 | CFMDINAGALM |
| 0x6C8 | IIPBIDIBJDK |
| 0x6D0 | EJJBPONNECG (`get_BoneRootTransform` 0x5639c90) |
| 0x6D8 | GPIBDOCMHBE |
| 0x6E0 | EMNIJJCEKDD |
| 0x6E8 | GMJLIMFHMAE |
| 0x6F0 | JMHBBGIKBNO |
| 0x6F8 | ONEIIEEJLOC |
| 0x708 | FFDPGNIKAEK |
| 0x710 | FOELKAHABCD |
| 0x718 | JLAECGNPCHC |
| 0x720 | CLCEEJMGBGE (`get_LeftHandTF` 0x5635f18) |
| 0x728 | DJAOGHBOBOJ |
| 0x730 | IMLDFGHNLBP |

`0x6A0` is the field the app calls `PlayerHeadNode`
(`Cofi/Core/GameOffsets.h`, 0x6A0) and it is device-proven for head ESP;
`get_HeadCollider` 0x5634f3c reads 0x698/0x6A0/0x6F8, and `GetHeadTF` 0x56ca948
reads 0x6A0 plus neighbours. Treat 0x6A0 as the head *node*, 0xA00 as the cached
head *Transform* — both resolve to the head, but 0xA00 requires the bone cache.

## Notes

* Unity's humanoid bone names live in `__TEXT` around file offset 183 176 000
  ("Hips", "Spine", "Chest", "Neck", "Head", "LeftShoulder"…), confirming the
  rig is a standard Unity humanoid.
* The node binding function is the single place that assigns all 19 generic
  nodes; a model swap (FPP/default) re-runs it (`SwitchToFPPModel` 0x5767e64,
  `SwitchToDefault` 0x5768e9c), which is why cached node pointers must be
  re-read after a model change.
