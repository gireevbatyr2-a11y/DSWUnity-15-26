# App offset audit against the 1.132.1 dump

Every constant below was checked against the dump's field table for the exact
class. `✓` = name and type match the intent; `✗` = mismatch (fixed or flagged).

## MatchGame (COW)

| app constant | offset | dump field | |
|---|---|---|---|
| MatchGameMatch | 0x90 | `JMAGGLCNGIG m_Match` | ✓ |
| MatchGameGRIDataPool | 0xD0 | `IGRIDataPool m_GRIDataPool` | ✓ |
| MatchGameCameraControllerManager | 0xD8 | `CameraControllerManager m_CameraControllerManager` | ✓ |

## Match (JMAGGLCNGIG)

| app constant | offset | dump field | |
|---|---|---|---|
| MatchLocalPlayer | 0xD8 | `Player MHJCLOPOBAA` | ✓ |
| MatchShortIdToPlayers | 0x148 | `Dictionary<byte, Player> DKCLHINMMFO` | ✓ (key is **byte**, not uint) |

## Player

| app constant | offset | dump field | |
|---|---|---|---|
| PlayerIsDead | 0x7C | `AttackableEntity.CGJLEBOGBNP` (`get_IsDead`) | ✓ |
| PlayerIsPrepareAttack | 0x848 | `get_IsPrepareAttack` 0x563711c | ✗ was 0x7D8 → fixed (fix178) |
| PlayerLastStartFireTime | 0x37C | `<FMLLJBLHEIJ>k__BackingField` float | ✓ |
| PlayerMainCameraTransform | 0x3E8 | `Transform MainCameraTransform` | ✓ |
| PlayerId | 0x408 | `BEADLMGGGGL MHGFKKALMDK` | ✓ |
| PlayerNickName | 0x490 | `GetPlayerNickName` | ✓ |
| PlayerOriginalNickName | 0x498 | `ReplaceSamoInfo` | ✓ |
| PlayerIsClientBot | 0x4A0 | read by `ApplyBeCarriedOutfit`/`KFCJFPPIPIO` | ✓ |
| PlayerAvatarInitialized | 0x4C0 | `bool JIAEBIHIKMI` | ✓ |
| PlayerIsInVehicle | 0x4F8 | `OnGetOffVehicle`/`OnGetOutCannon` | ✓ |
| PlayerAimRotation | 0x614 | `GetAimRotation`/`SetAimRotation` | ✓ |
| PlayerAimRotationAux | 0x628 | `Quaternion <GKOPDDOCJMC>k__BackingField` | ✓ |
| PlayerHeadNode | 0x6A0 | head node | ✓ |
| PlayerNeckNode | 0x6A8 | `GetHipTF` | ✗ mislabel (hip), kept |
| PlayerChestNode | 0x6B0 | `GetChestPos` | ✓ |
| PlayerAvatarManager | 0x770 | `AvatarManager GGJOLDEEIEN` | ✓ |
| PlayerModelVisibilityState | 0xAD0 | `BitArrayBoolean NBIIBJBALJD` (`IsVisible` → `Get(0)`) | ✓ |
| PlayerIsReallyDead | 0xA6C | `get_IsReallyDead` | ✓ (new) |
| PlayerIsKnockedDownBleed | 0x1258 | `bool IsKnockedDownBleed` | ✓ |
| PlayerBeingRescuredState | 0x1CA2 | `byte BBMCPEHJGCM` | ✓ |
| PlayerPhysXData | 0x1D48 | `Player.GFLBFKKDAMK GBJCJJNPPEC` | ✓ |
| PlayerCurrentAimRotation | 0x1A8C | `Quaternion m_CurrentAimRotation` | ✓ |
| PlayerLastSmartFireTime | 0xDF0 | `float LastSmartFireTime` | ✓ |
| PlayerLastBulletTrackEffectTime | 0xE84 | `float LastPlayBulletTrackEffectTime` | ✓ |
| PlayerLastFireBtnDownTime | 0x183C | `float LastFireBtnDownTime` | ✓ |
| PlayerAuxAimResetTime | 0xE38 | `float m_AuxAimResetTime` | ✓ |
| PlayerMinAngleX | 0xE3C | `float m_MinAngleX` | ✓ |
| PlayerMaxAngleX | 0xE40 | `float m_MaxAngleX` | ✓ |
| PlayerIsInZeppelin | 0x2EC | `bool isInZeppelin` | ✓ |

## HBIBDMMOOOK (weapon)

| app constant | offset | dump field | |
|---|---|---|---|
| WeaponFireComponent | 0x80 | `DGHJEPHMGPO <BDKDBILOMDE>k__BackingField` | ✓ |
| WeaponGunFeelProfile | 0x4A0 | `WeaponGunFeelProfileData AFLGAPPILEH` | ✓ |
| WeaponRecoilTssSdtAccum | 0x4A8 | `TssSdtSmallFloat IGOGDOBHJNE` | ✓ |
| WeaponRecoilState | 0x4B0 | `float FIJGDNJGHLL` (+0x4B4/8/C follow) | ✓ |
| WeaponSkinData | 0x518 | `WeaponSkinData AACBEDHIPMG` | ✓ |
| WeaponNoRecoilFlag | 0x548 | `bool NBLAHOMKIBK` | ✓ |
| WeaponRecoilTssSdt | 0x628 | `TssSdtSmallFloat KJBCPFKJCGF` | ✓ |
| WeaponFPPRecoilAccum | 0x644 | `float GKANJJMBGLH` | ✓ |

## Summary

* Two defects found: `PlayerIsPrepareAttack` (0x7D8 → 0x848, fix178) and the
  `PlayerNeckNode`/`PlayerHipNode` duplicate (0x6A8 is the hip).
* Everything else the app reads on Player/MatchGame/Match/weapon matches the
  dump exactly, including the four `m_AuxAimResetTime`/`m_MinAngleX`/
  `m_MaxAngleX` "aim enhancement" fields, which are real named fields rather
  than donor guesses.
