#ifndef GameOffsets_h
#define GameOffsets_h

#include <cstddef>
#include <cstdint>

// FreeFire 1.135.1 == OB56 (previous build 1.132.1 == OB55; no 1.133 build
// exists). Every numeric offset below was checked against the OB56 dump on
// branch dump/ob56-20261216 and lands on a real field of the stated class:
// GetInventoryManager=0x7C0, ItemOnHand=0xA0,
// LLKBKJNHFAO.DLDJFMBHDPP=0x608, UGCWeaponRepItem.FireInterval=0x208,
// RepeatFireInterval=0x230, LFAHJNMAECL=0x328, enableRecoil=0x214,
// enableVisualRecoil=0x215, enableLegacyCameraShake=0x217, enableSpread=0x21A,
// LastAimingInfoFromWeapon=0xF18, LastAuxAimingInfoFromWeapon=0xF20.

namespace GameOffsets {

inline constexpr char ExpectedGameVersion[] = "1.135.1";

inline constexpr uint64_t GameFacadeTypeInfo = 0xBA0F5A8ULL;
inline constexpr uint64_t GameVarDefTypeInfo = 0xBA0F658ULL;   // COW.GameVarDef_TypeInfo
inline constexpr uint64_t Il2CppClassStaticFields = 0xB8ULL;

inline constexpr uint64_t GameFacadeCurrentGame = 0x0ULL;
inline constexpr uint64_t GameFacadeCurrentMatchGame = 0x8ULL;

inline constexpr uint64_t MatchGameMatch = 0x90ULL;
inline constexpr uint64_t MatchGameCameraControllerManager = 0xE0ULL;
inline constexpr uint64_t CameraControllerManagerGameCamera = 0x20ULL;
inline constexpr uint64_t CameraControllerManagerAltCamera = 0x28ULL;
inline constexpr uint64_t MatchLocalPlayer = 0xD8ULL;      // HGLGCJPLLHH.LNFBEPBFNDM (Player)
inline constexpr uint64_t MatchShortIdToPlayers = 0x148ULL; // HGLGCJPLLHH.MIFJEJHFJHE (Dictionary<byte,Player>)

inline constexpr uint64_t EntityIsRecycle = 0x28ULL;
inline constexpr uint64_t EntityCachedTransform = 0x58ULL;
inline constexpr uint64_t PlayerPRIDataPool = 0x70ULL;
inline constexpr uint64_t PlayerUGCStartFiring = 0x2D1ULL;
inline constexpr uint64_t PlayerIsPrepareAttack = 0x8C8ULL; // donor Good: fire-window precursor
inline constexpr uint64_t PlayerIsInZeppelin = 0x364ULL;
inline constexpr uint64_t PlayerMainCameraTransform = 0x460ULL;
inline constexpr uint64_t PlayerId = 0x480ULL;
inline constexpr uint64_t PlayerNickName = 0x508ULL;
inline constexpr uint64_t PlayerOriginalNickName = 0x510ULL;
inline constexpr uint64_t PlayerIsClientBot = 0x518ULL;
inline constexpr uint64_t PlayerAvatarInitialized = 0x538ULL;
inline constexpr uint64_t PlayerIsInVehicle = 0x570ULL;
inline constexpr uint64_t PlayerAimRotation = 0x68CULL;
inline constexpr uint64_t PlayerLastSmartFireTime = 0xEB0ULL;   // float
inline constexpr uint64_t PlayerLastFireBtnDownTime = 0x19ECULL; // float
// OB56 / 1.135.1 (dump-verified): the OB55 donor recoil knobs are dead on
// LLKBKJNHFAO - 0x548 is an Animator pointer, 0x644 does not exist, 0x628 is a
// string and 0x4B0 a uint. They are deleted, not merely gated. Recoil is killed
// through the gun-feel profile (weapon+0x328 / weapon+0x320).
inline constexpr uint64_t PlayerAimRotationAux = 0x6A8ULL;
inline constexpr uint64_t PlayerModelVisibilityState = 0xB78ULL;
inline constexpr uint64_t PlayerIsKnockedDownBleed = 0x13C8ULL;
inline constexpr uint64_t PlayerPhysXData = 0x2178ULL;
inline constexpr uint64_t PhysXStateClassRef = 0x20ULL;
inline constexpr uint64_t PhysXGhgState = 0x10ULL;

// Root node: Player.RootTF() @0x5b1a104 and Player.get_RootTransform() both
// read Player + 0x748 (ldr x19,[x19,#0x748]) and call get_transform() on the
// ITransformNode; TransformNode keeps the Transform* at +0x10. The donor
// down-player writes this bone, not the entity transform — the entity
// transform is what the CharacterController drives, so lowering it makes the
// controller push the body back up or drop it through the floor.
// (1.132.1 had it at 0x6C8; on OB56/1.135.1 that slot is a bool.)
inline constexpr uint64_t PlayerRootTF = 0x748ULL;
inline constexpr uint64_t PlayerHeadNode = 0x720ULL;
inline constexpr uint64_t PlayerNeckNode = 0x728ULL;
inline constexpr uint64_t PlayerChestNode = 0x730ULL;
inline constexpr uint64_t PlayerHipNode = 0x728ULL;
inline constexpr uint64_t PlayerLeftAnkleNode = 0x758ULL;
inline constexpr uint64_t PlayerRightAnkleNode = 0x760ULL;
inline constexpr uint64_t PlayerLeftToeNode = 0x768ULL;
inline constexpr uint64_t PlayerRightToeNode = 0x770ULL;
inline constexpr uint64_t PlayerSpineBone = 0xA80ULL;


// ─── Aim Enhancement offsets (OB56 dump-verified) ───
inline constexpr uint64_t PlayerAuxAimResetTime = 0xF00ULL;   // float — 0 => immediate target switch
inline constexpr uint64_t PlayerMinAngleX = 0xF04ULL;         // float — pitch min (snap-aim window)
inline constexpr uint64_t PlayerMaxAngleX = 0xF08ULL;         // float — pitch max (snap-aim window)

// Avatar render chain (reference Vip getIsVisible): Player.AvatarManager ->
// IUmaAvatar -> private bool IsVisible. The Aim engine uses this proven
// 3-hop bool instead of the BitArray aggregate the ESP collector reads.
inline constexpr uint64_t PlayerAvatarManager = 0x7F0ULL;      // Player.m_AvatarManager
inline constexpr uint64_t AvatarManagerUmaAvatar = 0x138ULL;   // AvatarManager.m_Avatar
inline constexpr uint64_t UmaAvatarIsVisible = 0x109ULL;       // IUmaAvatar.IsVisible (bool)

// UMA skeleton chain (OB56): Player.AvatarManager -> IUmaAvatar ->
// UMAData -> UMASkeleton -> bone list -> BoneData. Bone names are matched by
// their Unity hash so the layout is independent of the avatar asset order.
inline constexpr uint64_t UmaDataOffsetAvatarBase = 0x28ULL;   // IUmaAvatar: UMAData
inline constexpr uint64_t UmaSkeletonOffset = 0x138ULL;        // UMAData: UMASkeleton
inline constexpr uint64_t UmaBoneListOffset = 0x20ULL;         // UMASkeleton: boneHashDataBackup
inline constexpr uint64_t UmaListItemsOffset = 0x10ULL;        // Unity List<T>: _items
inline constexpr uint64_t UmaListSizeOffset = 0x18ULL;         // Unity List<T>: _size
inline constexpr uint64_t UmaArrayItemsOffset = 0x20ULL;       // Il2CppArray: first element
inline constexpr uint64_t UmaBoneTransformOffset = 0x10ULL;    // UMASkeleton.BoneData: Transform
inline constexpr uint64_t UmaBoneUmaTransformOffset = 0x18ULL; // UMASkeleton.BoneData: UMATransform
inline constexpr uint64_t UmaTransformHashOffset = 0x40ULL;    // UMATransform: hash
inline constexpr uint64_t UmaTransformParentOffset = 0x44ULL;  // UMATransform: parent hash

inline constexpr int32_t UmaBoneHeadHash = -2111735698;
inline constexpr int32_t UmaBoneNeckHash = 96688289;
inline constexpr int32_t UmaBoneHipsHash = 1529948125;
inline constexpr int32_t UmaBoneSpineHash = -1051086991;
inline constexpr int32_t UmaBoneSpine1Hash = -1541408846;
inline constexpr int32_t UmaBoneLeftClavHash = -617253997;
inline constexpr int32_t UmaBoneRightClavHash = 92030410;
inline constexpr int32_t UmaBoneLeftArmHash = 1604555488;
inline constexpr int32_t UmaBoneLeftForeArmHash = -1129867206;
inline constexpr int32_t UmaBoneLeftHandHash = 1892485702;
inline constexpr int32_t UmaBoneRightArmHash = -1391784435;
inline constexpr int32_t UmaBoneRightForeArmHash = 1507255706;
inline constexpr int32_t UmaBoneRightHandHash = -1367065569;
inline constexpr int32_t UmaBoneLeftLegUpperHash = -285661123;
inline constexpr int32_t UmaBoneLeftLegHash = -1305646021;
inline constexpr int32_t UmaBoneLeftAnkleHash = -344692431;
inline constexpr int32_t UmaBoneLeftToeHash = -1258743979;
inline constexpr int32_t UmaBoneRightLegUpperHash = 952826536;
inline constexpr int32_t UmaBoneRightLegHash = 1082519766;
inline constexpr int32_t UmaBoneRightAnkleHash = -115488425;
inline constexpr int32_t UmaBoneRightToeHash = 1179749304;

// PhysicalCCT drive state — real velocity used for bullet-drop style
// prediction. Chain: Player.PhysicalCCT -> EOGPGNIDOKF.Velocity.
inline constexpr uint64_t PlayerPhysicalCCT = 0x2E0ULL;
inline constexpr uint64_t PhysicalCCTVelocity = 0x17CULL;
// PhysicalCCT.ForceSetPosition @0x69fc238 stores the new Vector3 at +0x164 and
// then calls transform.set_position on the CCT transform (+0x1C8). The CCT
// integrates from this cached position, so a transform write alone is
// overwritten on the next movement tick — the cache has to move with it.
inline constexpr uint64_t PhysicalCCTPosition = 0x164ULL;
inline constexpr uint64_t PhysicalCCTUseGravity = 0x48ULL;
inline constexpr uint64_t PhysicalCCTSolveCollisions = 0x8DULL;
inline constexpr uint64_t PhysicalCCTDetectGroundHit = 0x94ULL;

// ─── Exploit offsets (OB56 dump) ───
inline constexpr uint64_t PlayerAttributes = 0x7E8ULL;
// Dump-verified fire-interval multipliers (PlayerAttributes):
//   get_FireIntervalScale        -> ldr s0,[x19,#0x260]
//   get_FireIntervalScaleSkill   -> ldr s0,[x19,#0x264]
//   get_FireIntervalScale...Skill-> ldr s0,[x19,#0x268]
//   get_FireIntervalScaleTwo     -> ldr s0,[x19,#0x278]
// LLKBKJNHFAO::GNDGFBCEPLB multiplies base interval by all of them.
inline constexpr uint64_t PlayerAttributesFireIntervalScale = 0x260ULL;    // float
inline constexpr uint64_t PlayerAttributesFireIntervalScaleSkill = 0x264ULL; // float
inline constexpr uint64_t PlayerAttributesFireIntervalScaleTwo = 0x278ULL;  // float
inline constexpr uint64_t PlayerAttributesFallingSpeedUpScale = 0x2C4ULL;
inline constexpr uint64_t PlayerAttributesRunSpeedUpScale = 0x2C8ULL;

// PlayerAttributes modifier block — plain floats/bools, no TssSdt wrapper.
inline constexpr uint64_t PlayerAttributesShootNoReload = 0x111ULL;  // bool
inline constexpr uint64_t PlayerAttributesAmmoClip = 0x184ULL;  // int
inline constexpr uint64_t PlayerAttributesMapTarget = 0x1C0ULL;  // bool
inline constexpr uint64_t PlayerAttributesHudTarget = 0x1C1ULL;  // bool
inline constexpr uint64_t PlayerAttributesFootstep = 0x1C2ULL;  // bool
inline constexpr uint64_t PlayerAttributesFootstepMaxDist = 0x1C4ULL;  // int
inline constexpr uint64_t PlayerAttributesFootstepMinDist = 0x1C8ULL;  // int
inline constexpr uint64_t PlayerAttributesFootstepLimit = 0x1CCULL;  // int
// IFix.ILFixDynamicMethodWrapper_TypeInfo: [base+off] -> Il2CppClass,
// [class+0xB8] -> static_fields, [static_fields] -> wrapperArray.
inline constexpr uint64_t IFixWrappersManager = 0xBA10D20ULL;


inline constexpr uint64_t PlayerUserControl = 0x548ULL;
inline constexpr uint64_t UserControlAxisData = 0x70ULL;
inline constexpr uint64_t UserControlFingerInDashArea = 0x98ULL;
inline constexpr uint64_t UserControlLockFingerInDashArea = 0x9CULL;
inline constexpr uint64_t UserControlDashByMovingJoystick = 0xA4ULL;
inline constexpr uint64_t AxisDataIsTouched = 0x4BULL;

inline constexpr uint64_t BaseGameGameTimer = 0x18ULL;
inline constexpr uint64_t BaseGameSimulationTimer = 0x20ULL;
inline constexpr uint64_t TimeServiceFixedDeltaTime = 0x2CULL;
inline constexpr float FixedDeltaOff = 0.033f;

inline constexpr uint64_t GameVarDefEnableAccelerationOnFalling = 0x2F47ULL;
inline constexpr uint64_t GameVarDefEnableLowFallingSwapWeapon = 0x32EDULL;

inline constexpr uint64_t PlayerFollowCamera = 0x710ULL;
inline constexpr uint64_t FollowCameraFOVOffset = 0x84ULL;

// Aim-info pair, dump-verified: get_LastAimingInfoFromWeapon reads [x19,#0xf18]
// and get_LastAuxAimingInfoFromWeapon reads [x19,#0xf20]. The first slot with a
// live +0x4C origin wins.
inline constexpr uint64_t PlayerLastAimInfo = 0xF18ULL;
inline constexpr uint64_t PlayerLastAimInfoAlt = 0xF20ULL;
// OB56 (1.135.1): the aim-info pair moved 0xE50/0xE58 -> 0xF18/0xF20. Only these two
// are aim info; 0xBB8/0xBC8 are the HitObjectInfo copies and must never be
// probed as aim slots (a frozen 0xBB8 killed silent aim mid-match).
inline constexpr uint64_t PlayerAimInfoSlots[] = {
    0xF18ULL,  // primary - Player.get_LastAimingInfoFromWeapon: ldr x0,[x19,#0xf18]
    0xF20ULL,  // aux     - Player.get_LastAuxAimingInfoFromWeapon: ldr x0,[x19,#0xf20]
};
inline constexpr int PlayerAimInfoSlotCount =
    (int)(sizeof(PlayerAimInfoSlots) / sizeof(PlayerAimInfoSlots[0]));
inline constexpr uint64_t HitInfoRayDirection = 0x40ULL;
inline constexpr uint64_t HitInfoStartPosition = 0x4CULL;
inline constexpr uint64_t HitInfoScatter = 0x5CULL;

// Weapon data chain (1.135.1 dump-verified): Player.InventoryManager(0x7C0) ->
// itemOnHand(0xA0) -> LLKBKJNHFAO weapon -> UGCWeaponRepItem(0x608).
inline constexpr uint64_t PlayerActiveSightingWeapon = 0x678ULL; // LLKBKJNHFAO — the one the donor patches
inline constexpr uint64_t PlayerInventoryManager = 0x7C0ULL;
// AACOHFNEAJJ (the inventory/equipment manager at Player+0x7C0) keeps its item
// entity array at +0x88 (Il2Cpp array: length +0x18, data +0x20). Each item
// (LGDPEFPFOBK) carries two trailing uint words at +0x58/+0x5C.
inline constexpr uint64_t InventoryItemArray = 0x88ULL;
inline constexpr uint64_t ItemQuantity = 0x58ULL;
inline constexpr uint64_t ItemQuantityAlt = 0x5CULL;
inline constexpr uint64_t InventoryItemOnHand = 0xA0ULL;
inline constexpr uint64_t WeaponRepItem = 0x608ULL;
// Scatter multiplier cache MJCGJDCDLOF copies from ScatterMax; the fire path
// reads this one. Only the heal path touches it (a killed run can leave a
// scaled value behind, which is what turns hits into fake damage).
inline constexpr uint64_t WeaponScatterCache = 0x110ULL;
// Player.GetActiveWeapon() -> ldr x0,[x19,#0x680]; NMOIKEFPIIJ : LLKBKJNHFAO.
// This is the instance the firing code drives — 0x678 is the UI-sighting copy
// and carries no gun-feel state on 1.135.1.
inline constexpr uint64_t PlayerActiveWeapon = 0x680ULL;
// AACOHFNEAJJ.GetItemOnHand: [inv+0x160] bool ? [inv+0xA8] : [inv+0xA0].
// 0xA8 is GBFFIIGJEEJ (: LLKBKJNHFAO), the multi-weapon holder.
inline constexpr uint64_t InventoryHolderFlag = 0x160ULL;
inline constexpr uint64_t InventoryItemOnHandHolder = 0xA8ULL;
// The weapon's own data, both binary-verified on 1.135.1:
//   LLKBKJNHFAO.DOCCDJKDEDJ() (get_WeaponData)   -> ldr x0,[x19,#0x98]
//   DJKGFKKGLKK.PHAFMDHPJKH   (+0x28)            -> CHJDJHMPOJG item data,
//     CHJDJHMPOJG.GetId() -> ldr w0,[x19,#0x44]    (the WeaponTable id our
//     glyph/name tables are keyed by), +0x10 = item name string.
// WeaponData (JLKLCBKGBAO) is the weapon config row: GetId() -> [0x4C],
// +0x10 name string, and the three RateOfFire inputs read by
// WeaponPropertyUtil.GetWeaponRateOfFire (fireType 0x138, fireInterval 0x134,
// repeatFireInterval 0x140).
inline constexpr uint64_t WeaponItemData = 0x28ULL;             // CHJDJHMPOJG
inline constexpr uint64_t WeaponData = 0x98ULL;                 // JLKLCBKGBAO
inline constexpr uint64_t ItemDataId = 0x44ULL;                 // uint
inline constexpr uint64_t ItemDataName = 0x10ULL;               // string
inline constexpr uint64_t WeaponDataId = 0x4CULL;               // uint (GetId)
inline constexpr uint64_t WeaponDataName = 0x10ULL;             // string
inline constexpr uint64_t WeaponDataFireInterval = 0x134ULL;    // float
inline constexpr uint64_t WeaponDataFireType = 0x138ULL;        // uint
inline constexpr uint64_t WeaponDataRepeatFireInterval = 0x140ULL; // float
// UGCWeaponRepItem accessors (get_WeaponItemID / get_DisplayName /
// get_SlotIcon / enableGunFeel gate that creates MHCJPPCFDGM).
inline constexpr uint64_t WeaponItemId = 0x22CULL;       // int  — WeaponTable id
inline constexpr uint64_t WeaponDisplayName = 0x2A8ULL;  // string — localized name
inline constexpr uint64_t WeaponSlotIcon = 0x2D8ULL;     // string — hud icon key
inline constexpr uint64_t GunFeelEnableGunFeel = 0x218ULL; // bool — no 0x320 when 0
inline constexpr uint64_t WeaponRange = 0x204ULL;              // float — effective range (m)
inline constexpr uint64_t WeaponFireInterval = 0x208ULL;       // float — seconds between shots
inline constexpr uint64_t WeaponRepeatFireInterval = 0x230ULL; // float — repeat-fire interval
inline constexpr uint64_t WeaponFullDamageDistance = 0x218ULL; // float — range where damage falls off
inline constexpr uint64_t WeaponIsSingleShot = 0x28CULL;       // bool  — AWM/M590 style weapons
// OB56 has no plain recoil accumulator on LLKBKJNHFAO (0x644 is unallocated,
// 0x628 is a string, 0x640 a ResourceID). The OB55 OpenBrMods accumulator port
// is gone; recoil lives only in the gun-feel profile below.

// Player-side recoil state (1.135.1, binary-verified). Player.UpdateAiming
// keeps the camera kick in a quaternion at 0x5C8..0x5D4 (identity = no kick)
// and FollowCamera.SetOffestRightAndBack reads it every frame; 0x5DC is the
// accumulated kick angle and 0x5C4 (AimCount) the burst counter. This is the
// legacy path and it exists whether or not the gun-feel system is enabled -
// GameModeSetting.EnableGunFeelSystem gates only the +0x320 calculator.
inline constexpr uint64_t PlayerRecoilOffset = 0x5C8ULL;  // Quaternion
inline constexpr uint64_t PlayerRecoilAngle = 0x5DCULL;   // float
inline constexpr uint64_t PlayerAimCount = 0x5C4ULL;      // uint
inline constexpr uint64_t PlayerCurrentAimRotation = 0x1C94ULL;  // Quaternion

// GameModeSetting (MatchGame+0x98, dump-verified). FPPRecoil* are the
// first-person recoil knobs the mode ships with; they exist in every mode,
// unlike the gun-feel profile which is only built when EnableGunFeelSystem is
// on. Zeroing the factors removes the kick at the source.
// CameraControllerBase (FollowCamera is one) keeps its gun-feel spring recoil
// state in a sub-object at +0x48 (dump: NNBIBGIFEJP). Its live state is two
// Vector2 pairs at +0x34 / +0x3C plus Vector2 accumulators at +0x58 / +0x60 /
// +0x68 and float timers at +0x44..+0x50. The old 0x38/0x48 pair straddled the
// two Vector2s (0x38 is the Y of the first, 0x3C the X of the second), which is
// why the kick never read back as a sane pair.
inline constexpr uint64_t CameraControllerSpring = 0x48ULL;
inline constexpr uint64_t CameraSpringOffset = 0x34ULL;   // Vector2, applied kick
inline constexpr uint64_t CameraSpringTarget = 0x3CULL;   // Vector2, spring target
inline constexpr uint64_t CameraSpringActive = 0x55ULL;   // bool
inline constexpr uint64_t CameraSpringActive2 = 0x54ULL;  // bool
inline constexpr uint64_t CameraSpringVel = 0x58ULL;      // Vector2
inline constexpr uint64_t CameraSpringVel2 = 0x60ULL;     // Vector2
inline constexpr uint64_t CameraSpringVel3 = 0x68ULL;     // Vector2
inline constexpr uint64_t CameraSpringTimer = 0x44ULL;    // 4 floats

// UGCWeaponRepItem scatter config (dump: <ScatterNum>k__BackingField 0x224,
// <ScatterMax> 0x228, <ScatterSpeed> 0x270, <ScatterRecoverSpeed> 0x274,
// <ScatterMove> 0x27c). These are the values the shot cone is built from.
inline constexpr uint64_t WeaponRepScatterNum = 0x224ULL;
inline constexpr uint64_t WeaponRepScatterMax = 0x228ULL;
inline constexpr uint64_t WeaponRepScatterSpeed = 0x270ULL;
inline constexpr uint64_t WeaponRepScatterRecoverSpeed = 0x274ULL;
inline constexpr uint64_t WeaponRepScatterMove = 0x27CULL;

inline constexpr uint64_t MatchGameModeSetting = 0x98ULL;
inline constexpr uint64_t ModeSettingFPPRecoil = 0xA40ULL;        // bool
inline constexpr uint64_t ModeSettingFPPRecoilYCycle = 0xA50ULL;  // float
inline constexpr uint64_t ModeSettingFPPRecoilZCycle = 0xA54ULL;  // float
inline constexpr uint64_t ModeSettingFPPRecoilYFactor = 0xA58ULL; // float
inline constexpr uint64_t ModeSettingFPPRecoilZFactor = 0xA5CULL; // float
inline constexpr uint64_t ModeSettingFPPRecoilBackX = 0xA60ULL;   // float
inline constexpr uint64_t ModeSettingFPPRecoilBackZ = 0xA64ULL;   // float
inline constexpr uint64_t ModeSettingFPPRecoilBackSpeed = 0xA68ULL; // float
// Gun-feel profile (dump: WeaponGunFeelProfileData). Chain: LLKBKJNHFAO
// (weapon) + 0x328 -> LFAHJNMAECL (WeaponGunFeelProfileData), and + 0x320 ->
// ACFKHPBIDAO (MHCJPPCFDGM) whose +0x18/+0x20 are the two live profiles. The
// engine reads every recoil/spread number from here on each shot.
inline constexpr uint64_t WeaponGunFeelProfile = 0x328ULL;
// LLKBKJNHFAO.ACFKHPBIDAO (MHCJPPCFDGM) is the gun-feel recoil calculator and
// keeps its own profile refs at +0x18/+0x20 - the reliable way in. Its per-shot
// entry bails out unless the profile's enableRecoil byte is exactly 1.
inline constexpr uint64_t WeaponGunFeelRecoilState = 0x320ULL;   // MHCJPPCFDGM* (ACFKHPBIDAO)
inline constexpr uint64_t GunFeelProfilePrimary = 0x18ULL;       // MHCJPPCFDGM -> profile
inline constexpr uint64_t GunFeelProfileSecondary = 0x20ULL;     // MHCJPPCFDGM -> profile
inline constexpr uint64_t GunFeelEnableRecoil = 0x214ULL;      // bool
inline constexpr uint64_t GunFeelEnableVisualRecoil = 0x215ULL;// bool
inline constexpr uint64_t GunFeelEnableLegacyCameraShake = 0x217ULL; // bool
inline constexpr uint64_t GunFeelEnableSpread = 0x21AULL;     // bool (the cone gate)
inline constexpr uint64_t GunFeelEnableAdsSettle = 0x21CULL;  // bool
// recoil scales / maxima (pitch and yaw, hip and ADS)
inline constexpr uint64_t GunFeelHipRecoilPitchScale = 0x1E8ULL;
inline constexpr uint64_t GunFeelHipRecoilYawScale = 0xE4ULL;
inline constexpr uint64_t GunFeelAdsRecoilPitchScale = 0x1A8ULL;
inline constexpr uint64_t GunFeelAdsRecoilYawScale = 0x1D8ULL;
inline constexpr uint64_t GunFeelHipRecoilPitchMax = 0xBCULL;
inline constexpr uint64_t GunFeelHipRecoilYawMax = 0x1B4ULL;
inline constexpr uint64_t GunFeelAdsRecoilPitchMax = 0x19CULL;
inline constexpr uint64_t GunFeelAdsRecoilYawMax = 0x1E0ULL;
// spread (start / limit / step per shot / step per second / clamp)
inline constexpr uint64_t GunFeelHipSpreadStart = 0x170ULL;
inline constexpr uint64_t GunFeelHipSpreadLimit = 0x16CULL;
inline constexpr uint64_t GunFeelHipSpreadStepPerShot = 0x168ULL;
inline constexpr uint64_t GunFeelHipSpreadStepPerSecond = 0x160ULL;
inline constexpr uint64_t GunFeelHipSpreadClampMax = 0x158ULL;
inline constexpr uint64_t GunFeelHipSpreadClampMin = 0x15CULL;
inline constexpr uint64_t GunFeelAdsSpreadStart = 0x144ULL;
inline constexpr uint64_t GunFeelAdsSpreadLimit = 0x140ULL;
inline constexpr uint64_t GunFeelAdsSpreadStepPerShot = 0x13CULL;
inline constexpr uint64_t GunFeelAdsSpreadStepPerSecond = 0x138ULL;
inline constexpr uint64_t GunFeelAdsSpreadClampMax = 0x12CULL;
inline constexpr uint64_t GunFeelAdsSpreadClampMin = 0x130ULL;

inline constexpr uint64_t DictionaryEntries = 0x18ULL;
inline constexpr uint64_t DictionaryCount = 0x20ULL;
inline constexpr uint64_t ArrayLength = 0x18ULL;
inline constexpr uint64_t ArrayItems = 0x20ULL;
inline constexpr uint64_t BytePlayerEntryValue = 0x10ULL;
inline constexpr uint64_t BytePlayerEntrySize = 0x18ULL;
inline constexpr uint64_t StringLength = 0x10ULL;
inline constexpr uint64_t StringFirstChar = 0x14ULL;
inline constexpr uint64_t ReplicationDataPoolData = 0x10ULL;
inline constexpr uint64_t ReplicationDataValue = 0x18ULL;
inline constexpr uint64_t TransformNodeTransform = 0x10ULL;

inline constexpr int PriVarScope = 12;
inline constexpr int PriVarFire = 21;
inline constexpr uint32_t ReplicationGroupUInt8 = 1U;
inline constexpr uint32_t ReplicationGroupUInt16 = 3U;
inline constexpr uint32_t ReplicationGroupUInt32 = 5U;
inline constexpr uint32_t PhysXPoseSkyDiving = 5U;
inline constexpr uint32_t PhysXPoseKnockDown = 8U;
inline constexpr uint32_t PhysXPoseParachuteFalling = 31U;

inline constexpr uint64_t UnityObjectCachedPtr = 0x10ULL;
inline constexpr uint64_t TransformAccess = 0x38ULL;
inline constexpr uint64_t TransformIndex = 0x40ULL;
inline constexpr uint64_t TransformData = 0x18ULL;
inline constexpr uint64_t TransformParents = 0x20ULL;

inline constexpr uint64_t BitArrayBooleanValue = 0x10ULL;
inline constexpr int32_t BitArrayBooleanAndTrue = 0;
inline constexpr int32_t BitArrayBooleanOrTrue = 1;

} // namespace GameOffsets

struct BytePlayerDictionaryEntry {
    int32_t hashCode;
    int32_t next;
    uint8_t key;
    uint8_t padding[7];
    uint64_t value;
};

static_assert(sizeof(BytePlayerDictionaryEntry) == GameOffsets::BytePlayerEntrySize,
              "Unexpected Dictionary<byte, Player>.Entry layout");
static_assert(offsetof(BytePlayerDictionaryEntry, value) ==
                  GameOffsets::BytePlayerEntryValue,
              "Unexpected Dictionary<byte, Player>.Entry value offset");

#endif
