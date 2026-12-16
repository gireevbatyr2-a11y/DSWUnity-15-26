#ifndef GameOffsets_h
#define GameOffsets_h

#include <cstddef>
#include <cstdint>

namespace GameOffsets {

inline constexpr char ExpectedGameVersion[] = "1.133.x (OB56)";

// ─── OB56 (game 1.133.x, dumped 2026-12-16) ───────────────────────────────
// Every offset below was re-derived from the OB56 dump + UnityFramework
// (tools/il2cppdb/getoff.py, docs/RE-UNITYFRAMEWORK.md "OB56"). The shift is
// NOT constant (+0x78 in 0x2xx-0x7xx, +0x80 at 0x848, +0xC8 at 0xE50,
// +0x1B0 at 0x183C), so never add a delta to an old value — read the accessor.
//
// Still on OB55 values because OB56 has no verified equivalent yet (all are
// read-only paths behind isValidPtr guards, so they degrade, not crash):
//   PlayerModelVisibilityState, PlayerBeingRescuredState, PlayerPhysXData,
//   PlayerCurrentHp/MaxHpA/MaxHpB, PlayerCurrentWeapon, WeaponRepItem chain,
//   WeaponNoRecoilFlag, WeaponTangentTheta.
// No recoil is live again on the dump-verified gun-feel profile path only
// (weapon+0x328 and weapon+0x320 -> +0x18/+0x20); the OB55 weapon flag and
// tangent offsets are not written any more.
inline constexpr bool WeaponRecoilChainVerified = true;

inline constexpr uint64_t GameFacadeTypeInfo = 0xBA0F5A8ULL;  // slot used by GameFacade::get_GameServerAddr
// Game build this table was derived from. GameBuild.mm compares it with the
// running install and disarms every pointer-chain writer on a mismatch.
inline constexpr const char *kOffsetsGameVersion = "1.133.0";

inline constexpr uint64_t GameVarDefTypeInfo = 0xBA155B8ULL;  // slot used by GameVarDef::GetCatapultSpeed
inline constexpr uint64_t Il2CppClassStaticFields = 0xB8ULL;

inline constexpr uint64_t GameFacadeCurrentGame = 0x0ULL;
inline constexpr uint64_t GameFacadeCurrentMatchGame = 0x8ULL;
inline constexpr uint64_t GameFacadeIsObserver = 0x15BULL;
inline constexpr uint64_t GameFacadeIsMatchStarted = 0x211ULL;

inline constexpr uint64_t BaseGameHasInited = 0x80ULL;
inline constexpr uint64_t BaseGameHasLoadingFailed = 0x81ULL;
inline constexpr uint64_t BaseGameHasFixedUpdated = 0x82ULL;
inline constexpr uint64_t BaseGameSceneLoaded = 0x83ULL;
inline constexpr uint64_t BaseGameIsPaused = 0x84ULL;
inline constexpr uint64_t BaseGameIsMatchEnd = 0x8CULL;
inline constexpr uint64_t MatchGameMatch = 0x90ULL;
inline constexpr uint64_t MatchGameGRIDataPool = 0xD0ULL;
inline constexpr uint64_t MatchGameCameraControllerManager = 0xE0ULL;
inline constexpr uint64_t CameraControllerManagerGameCamera = 0x20ULL;
inline constexpr uint64_t CameraControllerManagerAltCamera = 0x28ULL;
inline constexpr uint64_t MatchLocalPlayer = 0xD8ULL;
inline constexpr uint64_t MatchShortIdToPlayers = 0x148ULL;

inline constexpr uint64_t EntityIsRecycle = 0x28ULL;
inline constexpr uint64_t EntityCachedTransform = 0x58ULL;
inline constexpr uint64_t EntityPRIReceivedFirstTime = 0x68ULL;
inline constexpr uint64_t PlayerPRIDataPool = 0x70ULL;
inline constexpr uint64_t PlayerIsDead = 0x7CULL;
inline constexpr uint64_t PlayerUGCStartFiring = 0x2D1ULL;
// Player.get_IsPrepareAttack (0x563711c) is `ldrb w0,[x0,#0x848]`. 0x7D8 was a
// wrong donor value (that offset is the pet-hidden flag). 0x848 is the real
// prepare-attack state that opens the fire window.
inline constexpr uint64_t PlayerIsPrepareAttack = 0x8C8ULL;
// Player.get_IsReallyDead (0x563850c) reads 0xA6C; IsCameraTrackableEntityAlive
// uses the same byte, so it is the stronger liveness signal than 0x7C.
inline constexpr uint64_t PlayerIsReallyDead = 0xB04ULL;
inline constexpr uint64_t PlayerIsInZeppelin = 0x364ULL;
inline constexpr uint64_t PlayerLastStartFireTime = 0x3F4ULL;
inline constexpr uint64_t PlayerMainCameraTransform = 0x460ULL;
inline constexpr uint64_t PlayerId = 0x480ULL;
inline constexpr uint64_t PlayerNickName = 0x508ULL;
inline constexpr uint64_t PlayerOriginalNickName = 0x510ULL;
inline constexpr uint64_t PlayerIsClientBot = 0x518ULL;
inline constexpr uint64_t PlayerAvatarInitialized = 0x538ULL;
inline constexpr uint64_t PlayerIsInVehicle = 0x570ULL;
inline constexpr uint64_t PlayerAimRotation = 0x68CULL;
inline constexpr uint64_t PlayerLastBulletTrackEffectTime = 0xF4CULL;
inline constexpr uint64_t PlayerLastSmartFireTime = 0xEB0ULL;   // float
inline constexpr uint64_t PlayerLastFireBtnDownTime = 0x19ECULL; // float
// FollowCamera.HDGHBGGKHEA — the only quaternion on the camera controller.
inline constexpr uint64_t FollowCameraAimQuaternion = 0x150ULL;
// CameraControllerBase.JONOGBJJGEH (LFLGLDIPIOE) — the camera shake state.
inline constexpr uint64_t FollowCameraShakeState = 0x48ULL;
// LFLGLDIPIOE: amplitude @0x10, direction Vector2 @0x14, active @0x29.
inline constexpr uint64_t ShakeAmplitude = 0x10ULL;
inline constexpr uint64_t ShakeDirection = 0x14ULL;
inline constexpr uint64_t ShakeActive = 0x29ULL;
// HBIBDMMOOOK.NBLAHOMKIBK — weapon-level recoil enable flag. The OB55 donor
// (kgzgxkhdk-commits/silenttipa) clears it to false to kill recoil outright,
// without needing the gun-feel profile (which this mode never creates).
// OB56: LLKBKJNHFAO+0x548 is an Animator pointer, so this flag no longer
// exists here — writing a bool would corrupt the reference. Keep it gated by
// WeaponRecoilChainVerified and never touch it until a dump names the new field.
inline constexpr bool WeaponNoRecoilFlagValid = false;
inline constexpr uint64_t WeaponNoRecoilFlag = 0x548ULL;
// HBIBDMMOOOK fire component @0x80; donor tangent theta @0x18.
// OB56: weapon+0x80 is a back-reference holder with no float at +0x18, so the
// tangent-theta path is dead as well.
inline constexpr bool WeaponTangentThetaValid = false;
inline constexpr uint64_t WeaponFireComponent = 0x80ULL;
inline constexpr uint64_t WeaponTangentTheta = 0x18ULL;
// HBIBDMMOOOK: WeaponSkinData @0x518; skin hit-shake block @0x28 (NBMIIFKHHLM).
inline constexpr uint64_t WeaponSkinData = 0x3A0ULL;
inline constexpr uint64_t SkinHitShakeEnabled = 0x28ULL;
inline constexpr uint64_t SkinHitShakeDirection = 0x2CULL;
// HBIBDMMOOOK.GKANJJMBGLH — the FPP recoil accumulator written by LAAFGLCFHEH.
inline constexpr uint64_t WeaponFPPRecoilAccum = 0x644ULL;
// Vector4 recoil state: HBIBDMMOOOK.GPCDOACIGOP (0x5BF8124) reads all four as
// the current pitch/yaw recoil, CGKCJLOLNKC (0x5C08CD8) stores them in one go.
inline constexpr uint64_t WeaponRecoilState = 0x4B0ULL;
inline constexpr uint64_t WeaponRecoilTssSdt = 0x628ULL;
// HBIBDMMOOOK legacy recoil state, right after the (never created) gun-feel
// calculator: IGOGDOBHJNE TssSdt @0x4A8 plus four plain floats.
inline constexpr uint64_t WeaponRecoilTssSdtAccum = 0x4A8ULL;
inline constexpr uint64_t WeaponRecoilFloat0 = 0x4B0ULL;
inline constexpr uint64_t WeaponRecoilFloat1 = 0x4B4ULL;
inline constexpr uint64_t WeaponRecoilFloat2 = 0x4B8ULL;
inline constexpr uint64_t WeaponRecoilFloat3 = 0x4BCULL;
inline constexpr uint64_t PlayerAimRotationAux = 0x6A8ULL;
inline constexpr uint64_t PlayerModelVisibilityState = 0xB78ULL;  // Player.IsVisible -> BitArrayBoolean
inline constexpr uint64_t PlayerIsKnockedDownBleed = 0x13C8ULL;
inline constexpr uint64_t PlayerIsKnockDownBleedingFromGS = 0x13C9ULL;
inline constexpr uint64_t PlayerCurrentAimRotation = 0x1C94ULL;
// OB56 has no direct field: get_BeingRescuredState reads PRI varID 11 from
// Player+0x70. 0 makes the direct-read clause in IsPlayerKnockedDown inert.
inline constexpr uint64_t PlayerBeingRescuredState = 0x0ULL;
inline constexpr uint64_t PlayerPhysXData = 0x2178ULL;  // GetPhysXPose -> ldr x0,[x19,#0x2178]
inline constexpr uint64_t PhysXStateClassRef = 0x20ULL;
inline constexpr uint64_t PhysXGhgState = 0x10ULL;

inline constexpr uint64_t PlayerRootNode = 0x748ULL;         // ITransformNode read by Player.RootTF() (0x5634C98)
inline constexpr uint64_t PlayerHeadNode = 0x720ULL;
// 0x6A8 is the HIP node: Player.GetHipTF (0x56cac10) loads it. The name below
// predates that check and is kept so existing aim behaviour does not change;
// the verified neck node (0x2178) is a lazy cache filled by get_NeckBone and is
// null until that getter runs, so it is unusable for remote players.
inline constexpr uint64_t PlayerNeckNode = 0x728ULL;
inline constexpr uint64_t PlayerChestNode = 0x730ULL;   // Player.GetChestPos 0x5af85d4
inline constexpr uint64_t PlayerHipNode = 0x728ULL;
inline constexpr uint64_t PlayerLeftAnkleNode = 0x758ULL;
inline constexpr uint64_t PlayerRightAnkleNode = 0x760ULL;
inline constexpr uint64_t PlayerLeftToeNode = 0x768ULL;
inline constexpr uint64_t PlayerRightToeNode = 0x770ULL;
inline constexpr uint64_t PlayerLeftShoulderNode = 0x788ULL;
inline constexpr uint64_t PlayerRightShoulderNode = 0x790ULL;
inline constexpr uint64_t PlayerRightHandNode = 0x798ULL;
inline constexpr uint64_t PlayerLeftHandNode = 0x7A0ULL;
inline constexpr uint64_t PlayerRightForeArmNode = 0x7A8ULL;
inline constexpr uint64_t PlayerLeftForeArmNode = 0x7B0ULL;
inline constexpr uint64_t PlayerSpineBone = 0xA80ULL;
inline constexpr uint64_t PlayerHeadBone = 0xA98ULL;
inline constexpr uint64_t PlayerHipsBone = 0xAA0ULL;

inline constexpr uint64_t GameVarDefSensitivityBlock = 0x1268ULL;
inline constexpr uint64_t GameVarDefRotationSensitivityMax = 0x126CULL;
inline constexpr uint64_t GameVarDefAimRotationSensitivityMin = 0x1270ULL;
inline constexpr uint64_t GameVarDefAimRotationSensitivityMax = 0x1274ULL;

// ─── Aim Enhancement offsets (verified dump 55_3, mirrors reference Vip build) ───
inline constexpr uint64_t PlayerAuxAimResetTime = 0xF00ULL;   // float — 0 => immediate target switch
inline constexpr uint64_t PlayerMinAngleX = 0xF04ULL;         // float — pitch min (snap-aim window)
inline constexpr uint64_t PlayerMaxAngleX = 0xF08ULL;         // float — pitch max (snap-aim window)

// Avatar render chain (reference Vip getIsVisible): Player.AvatarManager ->
// IUmaAvatar -> private bool IsVisible. The Aim engine uses this proven
// 3-hop bool instead of the BitArray aggregate the ESP collector reads.
inline constexpr uint64_t PlayerAvatarManager = 0x7F0ULL;      // Player.m_AvatarManager
inline constexpr uint64_t AvatarManagerUmaAvatar = 0x138ULL;   // AvatarManager.m_Avatar
// OB56 dump: UmaAvatarSimple.IsVisible is 0x109. 0x101 is CountAbRefs, so the
// old value reported "not rendered" for every actor and the visible-target
// gate dropped the whole roster.
inline constexpr uint64_t UmaAvatarIsVisible = 0x109ULL;       // UmaAvatarSimple.IsVisible (bool)

// UMA skeleton chain: Player.AvatarManager -> IUmaAvatar (UMAAvatarBase) ->
// UMAData -> UMASkeleton -> boneHashDataBackup -> BoneData. Bone names are
// matched by their Unity hash so the layout is independent of asset order.
// OB56 BoneData is { boneTransform 0x10, umaTransform 0x18, accessedFrame 0x20 }
// and UMATransform.hash is 0x40, so the hash lives at BoneData+0x58.
inline constexpr uint64_t UmaDataOffsetAvatarBase = 0x28ULL;   // UMAAvatarBase: umaData
inline constexpr uint64_t UmaSkeletonOffset = 0x138ULL;        // UMAData: skeleton
inline constexpr uint64_t UmaRootBoneHashOffset = 0x18ULL;     // UMASkeleton: rootBoneHash
inline constexpr uint64_t UmaBoneListOffset = 0x20ULL;         // UMASkeleton: boneHashDataBackup
inline constexpr uint64_t UmaListItemsOffset = 0x10ULL;        // Unity List<T>: _items
inline constexpr uint64_t UmaListSizeOffset = 0x18ULL;         // Unity List<T>: _size
inline constexpr uint64_t UmaArrayItemsOffset = 0x20ULL;       // Il2CppArray: first element
inline constexpr uint64_t UmaBoneUmaTransformOffset = 0x18ULL;   // BoneData: UMATransform (class ref)
inline constexpr uint64_t UmaTransformHashOffset = 0x40ULL;      // UMATransform.hash
inline constexpr uint64_t UmaTransformParentOffset = 0x44ULL;    // UMATransform.parent
inline constexpr uint64_t UmaBoneNameHashOffset = 0x58ULL;     // flat fallback: BoneData.umaTransform(0x18) + UMATransform.hash(0x40)
inline constexpr uint64_t UmaBoneParentHashOffset = 0x5CULL;   // flat fallback: BoneData.umaTransform(0x18) + UMATransform.parent(0x44)
inline constexpr uint64_t UmaBoneTransformOffset = 0x10ULL;    // BoneData: boneTransform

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

// ─── Exploit offsets (OB55 dump, same version as the aim/game chain) ───
inline constexpr uint64_t PlayerAttributes = 0x7E8ULL;
inline constexpr uint64_t PlayerAttributesFallingSpeedUpScale = 0x2C4ULL;
inline constexpr uint64_t PlayerAttributesRunSpeedUpScale = 0x2C8ULL;

// PlayerAttributes modifier block — plain floats/bools, no TssSdt wrapper
// (docs/OB55-GOLDEN-FUNCTIONS.md §2).
inline constexpr uint64_t PlayerAttributesNoAmmoConsume   = 0x110ULL;  // bool
inline constexpr uint64_t PlayerAttributesShootNoReload   = 0x111ULL;  // bool
inline constexpr uint64_t PlayerAttributesWeaponMoveSpeed = 0x180ULL;  // float
inline constexpr uint64_t PlayerAttributesAmmoClip        = 0x184ULL;  // int
inline constexpr uint64_t PlayerAttributesIceWall         = 0xC4ULL;   // bool InfiniteIceWall
inline constexpr uint64_t PlayerAttributesPreIceWall      = 0xC5ULL;   // bool PreInfiniteIceWall
inline constexpr uint64_t PlayerAttributesAmmoFree        = 0x194ULL;  // bool <IsAmmoFree>k__BackingField
inline constexpr uint64_t PlayerAttributesDamageAddition  = 0x15CULL;  // float
inline constexpr uint64_t PlayerAttributesDamageScale     = 0x178ULL;  // float
inline constexpr uint64_t PlayerAttributesPetSkillCD      = 0x1E4ULL;  // float
inline constexpr uint64_t PlayerAttributesSkillCD         = 0x1E8ULL;  // float
inline constexpr uint64_t PlayerAttributesAimAssistDecay  = 0x398ULL;  // float
inline constexpr uint64_t PlayerAttributesAimAssistRange  = 0x3A0ULL;  // float
inline constexpr uint64_t PlayerAttributesAimAssistLock   = 0x3A8ULL;  // float
inline constexpr uint64_t PlayerAttributesMapTarget       = 0x1C0ULL;  // bool
inline constexpr uint64_t PlayerAttributesHudTarget       = 0x1C1ULL;  // bool
inline constexpr uint64_t PlayerAttributesFootstep        = 0x1C2ULL;  // bool
inline constexpr uint64_t PlayerAttributesFootstepMaxDist = 0x1C4ULL;  // int
inline constexpr uint64_t PlayerAttributesFootstepMinDist = 0x1C8ULL;  // int
inline constexpr uint64_t PlayerAttributesFootstepLimit   = 0x1CCULL;  // int
// KNODCJBPNAB : BitArrayBoolean holding the immortality-skill flags.
// PlayerAttributes.IsInvincible() reads bit 1 (mask 2) of [obj+0x10] when
// [obj+0x18] == 1, and Player.TakeDamage() returns 0 while it is set.
inline constexpr uint64_t PlayerAttributesInvincibleBits  = 0x2B8ULL;  // BitArrayBoolean*
inline constexpr uint64_t PlayerAttributesInfiniteHealer  = 0x2B4ULL;  // bool Eighth_GP_InfiniteHealer
inline constexpr uint64_t PlayerAttributesSuperArmor      = 0x2C0ULL;  // bool IsSuperArmorEnable
// Player.HPLOIMEIFNF - current HP. The neighbours at +0x5F0/+0x5F4 are the
// max-HP candidates; the lock probes them at run time and only writes when the
// value passes a sanity range.
// BuffEcaHpLossScale (OLLPOLAHFAI @ 0x148) scales incoming HP loss.
inline constexpr uint64_t PlayerAttributesHpLossScale      = 0x148ULL;
inline constexpr uint64_t PlayerCurrentHp                  = 0x5ECULL;  // uint
// ReplicationEntity.m_PRIDataPool: the replicated-property pool that owns
// CurHP (varID 0) and MaxHP (varID 1).
inline constexpr uint64_t PlayerPriDataPool                 = 0x70ULL;
// IFix.WrappersManagerImpl type info: [base+off] -> Il2CppClass,
// [class+0xB8] -> static_fields, [static_fields] -> wrapperArray.
inline constexpr uint64_t IFixWrappersManager               = 0xBA10D20ULL;  // native IFix GetPatch (0x7781e74)
// GameVarDef static floats (static_fields offsets) that clamp shooting range.
inline constexpr uint64_t GameVarDefShootRangeUpperLimit    = 0x3318ULL;
inline constexpr uint64_t GameVarDefShootRangeUpperBuildGun = 0x331CULL;
inline constexpr uint64_t GameVarDefShootRangeUpperSquat    = 0x332CULL;
inline constexpr uint64_t GameVarDefShootRangeUpperLie      = 0x3334ULL;
inline constexpr uint64_t PlayerMaxHpA                    = 0x5F0ULL;  // uint
inline constexpr uint64_t PlayerMaxHpB                    = 0x5F4ULL;  // uint

inline constexpr uint64_t FollowCameraBackOffset = 0x80ULL;

// ─── Fire speed (1.132.x, cross-checked against tttanh48-alt/luvdev-50m
// GameOffsets.mm: ARM64 ldr s0,[x19,#0x258] / [#0x270] in the fire-interval
// path; 0x268 is FireIntervalScaleBuffECA_AccumulateWithBounds) ───
// OB56: 0x258 is GrenadeThrowSpeedScale and 0x270 is the
// FireIntervalScaleBuffECA object - the old float scales are gone. Writing a
// float at 0x270 would overwrite an object reference, so the writer is gated
// until the new fire-interval path is re-derived.
inline constexpr uint64_t PlayerAttributesFireIntervalScale    = 0x258ULL;
inline constexpr uint64_t PlayerAttributesFireIntervalScaleTwo = 0x270ULL;
inline constexpr bool FireIntervalScaleVerified = false;

// ─── Gloo wall placement (OB55 dump) ───
// MatchGame.m_ReplicationEntitis (Dictionary<uint,ReplicationEntity>) holds
// every replicated entity, ice walls included. IceWall.LevelIceWall @0x90 is
// the view object; LevelIceWall.PIFBCLOACIJ @0x1F0 is the quaternion the wall
// is placed with (LevelIceWall.SyncState(pos, rot, id) applies it).
inline constexpr uint64_t MatchGameReplicationEntities = 0xC8ULL;
inline constexpr uint64_t MatchGameLocalReplicationEntities = 0xD0ULL;
inline constexpr uint64_t MatchGameLevelObjectManager = 0xB0ULL;
inline constexpr uint64_t LevelObjectMgrLists   = 0x58ULL;  // List<BaseLevelObject>
inline constexpr uint64_t LevelObjectMgrLists2  = 0x60ULL;  // List<BaseLevelObject>
inline constexpr uint64_t LevelObjectMgrSpawned = 0x40ULL;  // Dictionary<uint,BaseLevelObject>
inline constexpr uint64_t IceWallLevelIceWall   = 0x90ULL;
inline constexpr uint64_t BaseLevelObjectRotation = 0x104ULL;
inline constexpr uint64_t LevelIceWallArray     = 0x138ULL;
inline constexpr uint64_t LevelIceWallPosition  = 0x1ECULL;
inline constexpr uint64_t LevelIceWallRotation  = 0x1F8ULL;

// Frame-accurate fire edge; LastSmartFireTime (0xDF0) is the float next to it.
inline constexpr uint64_t PlayerIsLastSmartFire = 0xEB4ULL;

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

// Minhduchehe silent uses 0xDC8/0xDD0 (FF/MAX); the Good donor uses 0xE50/0xE58.
// All are probed at runtime; the first one with a live +0x4C origin wins.
inline constexpr uint64_t PlayerHitObjectInfo = 0xBB8ULL;
inline constexpr uint64_t PlayerHitObjectInfoAlt = 0xBC8ULL;
inline constexpr uint64_t PlayerLastAimInfo = 0xF18ULL;
inline constexpr uint64_t PlayerLastAimInfoAlt = 0xF20ULL;
// The OB55 dump lists nine CGKJLKPMGDJ fields on Player. Which one is live
// depends on the game mode (BR / ranked / Clash Squad), so the resolver
// probes all of them instead of assuming the 0xE50 pair.
inline constexpr uint64_t PlayerAimInfoSlots[] = {
    0xF18ULL, 0xF20ULL, 0xBB8ULL, 0xBC8ULL, 0x1848ULL,
    0x19F0ULL, 0x1E90ULL, 0x2788ULL, 0x2848ULL,
};
inline constexpr int PlayerAimInfoSlotCount =
    (int)(sizeof(PlayerAimInfoSlots) / sizeof(PlayerAimInfoSlots[0]));
inline constexpr uint64_t HitInfoRayDirection = 0x40ULL;
inline constexpr uint64_t HitInfoStartPosition = 0x4CULL;
inline constexpr uint64_t HitInfoScatter = 0x5CULL;
inline constexpr uint64_t HitInfoHitType = 0x64ULL;      // enum LKOOALMKJND: 0=Default 1=Head 2=Body
inline constexpr uint64_t HitInfoGameObject = 0x18ULL;
inline constexpr uint64_t HitInfoCollider = 0x20ULL;
// CORRECTED (verified in UnityFramework.bin, IPBGFJNGLOH @0x63977F0):
//   0x28 = RaycastHit.get_point()   -> hit POINT  (output)
//   0x34 = RaycastHit.get_normal()  -> surface NORMAL (output)
// The old note here claimed 0x28/0x34 were a second start/dir pair. They are
// not: they are the raycast RESULT. Writing a direction into them corrupts the
// reported hit. Only 0x40 (direction, input) and 0x4C (origin, input) are ours.
inline constexpr uint64_t HitInfoHitPoint  = 0x28ULL;
inline constexpr uint64_t HitInfoHitNormal = 0x34ULL;

// Weapon data chain: Player.InventoryManager(0x740) -> itemOnHand(0xA0) ->
// weapon object -> UGCWeaponRepItem(0x768). All floats/bools live on the
// rep item and are dump-verified.
inline constexpr uint64_t PlayerActiveSightingWeapon = 0x678ULL; // Player.ActiveUISightingWeapon (LLKBKJNHFAO)
// OB56: Player+0x17E8 is a Quaternion, not a weapon. The fallback read a
// rotation as a pointer; ResolveWeapon now skips straight to the inventory.
inline constexpr uint64_t PlayerCurrentWeapon = 0ULL;
inline constexpr uint64_t PlayerInventoryManager = 0x7C0ULL;
inline constexpr uint64_t InventoryItemOnHand = 0xA0ULL;
inline constexpr uint64_t WeaponRepItem = 0x608ULL;            // LLKBKJNHFAO: UGCWeaponRepItem
inline constexpr uint64_t WeaponItemID = 0x22CULL;             // int32 — UGCWeaponRepItem weapon id
inline constexpr uint64_t WeaponRange = 0x204ULL;              // float — effective range (m)
inline constexpr uint64_t WeaponFireInterval = 0x208ULL;       // float — seconds between shots
inline constexpr uint64_t WeaponRepeatFireInterval = 0x230ULL; // float — repeat-fire interval
inline constexpr uint64_t WeaponFullDamageDistance = 0x218ULL; // float — range where damage falls off
inline constexpr uint64_t WeaponIsSingleShot = 0x28CULL;       // bool  — AWM/M590 style weapons
inline constexpr uint64_t WeaponConfig = 0x98ULL;              // IOKEALMHBKN weapon config
inline constexpr uint64_t WeaponConfigId = 0x68ULL;            // int32 — config GetId (0 = AK47)
inline constexpr uint64_t WeaponConfigCategory = 0xC8ULL;      // int32 — ELNCBDCJNLC 0..36
// Recoil accumulator found by disassembling the weapon class (HBIBDMMOOOK):
// 0x644 is a plain float accumulated on every shot and decayed through the
// TssSdt-protected float at 0x628 (KJBCPFKJCGF); 0x114 is the scale the decay
// divides by. Zeroing the accumulator and the protected slot each tick is the
// iOS port of OpenBrMods' "WeaponRecoil" (their info class float at +0xC).
inline constexpr uint64_t WeaponRecoilAccumulator = 0x644ULL;  // float
inline constexpr uint64_t WeaponRecoilSlot = 0x628ULL;         // TssSdtSmallFloat*
inline constexpr uint64_t WeaponRecoilScale = 0x114ULL;        // float
inline constexpr uint64_t TssSdtSlotOffset = 0x10ULL;          // TssSdtLongSlot*
inline constexpr uint64_t TssSdtArray = 0x10ULL;               // long[]
inline constexpr uint64_t TssSdtXorKey = 0x18ULL;              // int64
inline constexpr uint64_t TssSdtIndex = 0x20ULL;               // int32

// Gun-feel profile (dump: WeaponGunFeelProfileData, TypeDefIndex 12031).
// Chain: weapon (Player.ActiveUISightingWeapon, LLKBKJNHFAO) + 0x328 -> the
// profile the engine reads on every shot, so scaling it is the no-recoil path
// that never touches the TssSdt-protected weapon stats at 0x4A8/0x628.
inline constexpr uint64_t WeaponGunFeelProfile = 0x328ULL;
// LLKBKJNHFAO+0x320 — the gun-feel runtime state (MHCJPPCFDGM). It keeps its
// own profile refs at +0x18/+0x20, which is the second reliable way in.
// OB56: 0x498 is a plain float here (the OB55 calculator offset), so the old
// value pointed at the wrong field.
inline constexpr uint64_t WeaponGunFeelRecoilState = 0x320ULL;   // MHCJPPCFDGM*
inline constexpr uint64_t GunFeelProfilePrimary = 0x18ULL;       // MHCJPPCFDGM -> profile
inline constexpr uint64_t GunFeelProfileSecondary = 0x20ULL;     // MHCJPPCFDGM -> profile
inline constexpr uint64_t GunFeelEnableRecoil = 0x214ULL;      // bool
inline constexpr uint64_t GunFeelEnableVisualRecoil = 0x215ULL;// bool
inline constexpr uint64_t GunFeelEnableLegacyCameraShake = 0x217ULL; // bool
inline constexpr uint64_t GunFeelEnableSpread = 0x21AULL;      // bool
// recoil scales / maxima (pitch and yaw, hip and ADS)
inline constexpr uint64_t GunFeelHipRecoilPitchScale = 0x1E8ULL;
inline constexpr uint64_t GunFeelHipRecoilYawScale = 0x0E4ULL;
inline constexpr uint64_t GunFeelAdsRecoilPitchScale = 0x1A8ULL;
inline constexpr uint64_t GunFeelAdsRecoilYawScale = 0x1D8ULL;
inline constexpr uint64_t GunFeelHipRecoilPitchMax = 0x0BCULL;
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
inline constexpr uint64_t ReplicationDataGroup = 0x10ULL;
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
inline constexpr uint64_t BitArrayBooleanInitialValue = 0x14ULL;
inline constexpr uint64_t BitArrayBooleanMode = 0x18ULL;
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
