#import "GameLogic.h"

#include <cmath>
#include <cstdio>
#include <cstring>

#pragma mark - Function Game

static bool MatchGameHasLocalPlayer(uint64_t matchGame) {
    if (!isValidPtr(matchGame)) return false;
    uint64_t match = ReadAddr<uint64_t>(
        matchGame + GameOffsets::MatchGameMatch);
    if (!isValidPtr(match)) return false;
    return isValidPtr(ReadAddr<uint64_t>(
        match + GameOffsets::MatchLocalPlayer));
}

// GameFacade.CurrentMatchGame/CurrentGame (Free Fire 1.130.1,
// TypeDefIndex 12041). GameFacade.CurrentMatch() selects between these two
// fields at runtime; prefer the strongly typed MatchGame field at +0x8.
uint64_t getMatchGame(uint64_t moduleBase) {
    uint64_t GameFacade_TypeInfo = ReadAddr<uint64_t>(
        moduleBase + GameOffsets::GameFacadeTypeInfo);
    if (!isValidPtr(GameFacade_TypeInfo)) return 0;

    uint64_t GameFacade_Static = ReadAddr<uint64_t>(
        GameFacade_TypeInfo + GameOffsets::Il2CppClassStaticFields);
    if (!isValidPtr(GameFacade_Static)) return 0;

    uint64_t currentMatchGame = ReadAddr<uint64_t>(
        GameFacade_Static + GameOffsets::GameFacadeCurrentMatchGame);
    uint64_t currentGame = ReadAddr<uint64_t>(
        GameFacade_Static + GameOffsets::GameFacadeCurrentGame);

    // Keep the last facade candidate that actually owned a local player.
    // During BR transitions both facade fields may remain valid while only one
    // is the active MatchGame, and blindly falling back to CurrentMatchGame
    // makes the collector jump to a different Match object for a few frames.
    static uint64_t lastLiveMatchGame = 0;

    // Prefer whichever candidate owns a live local player. This mirrors the
    // mode-dependent choice made inside GameFacade.CurrentMatch().
    if (MatchGameHasLocalPlayer(currentMatchGame)) {
        lastLiveMatchGame = currentMatchGame;
        return currentMatchGame;
    }
    if (MatchGameHasLocalPlayer(currentGame)) {
        lastLiveMatchGame = currentGame;
        return currentGame;
    }
    if (isValidPtr(lastLiveMatchGame) &&
        (lastLiveMatchGame == currentMatchGame ||
         lastLiveMatchGame == currentGame)) {
        return lastLiveMatchGame;
    }
    if (isValidPtr(currentMatchGame)) return currentMatchGame;

    return currentGame;
}

// MatchGame.m_Match (TypeDefIndex 12048).
uint64_t getMatch(uint64_t matchgame) {
    return ReadAddr<uint64_t>(matchgame + GameOffsets::MatchGameMatch);
}

// MatchGame.m_CameraControllerManager -> CameraControllerManager.GameCamera.
uint64_t CameraMain(uint64_t matchgame) {
    uint64_t CameraControllerManager = ReadAddr<uint64_t>(
        matchgame + GameOffsets::MatchGameCameraControllerManager);
    return ReadAddr<uint64_t>(
        CameraControllerManager + GameOffsets::CameraControllerManagerGameCamera);
}

// Transform node accessor.
uint64_t getTransNode(uint64_t BodyPart) {
    if (!isValidPtr(BodyPart)) return 0;
    return ReadAddr<uint64_t>(
        BodyPart + GameOffsets::TransformNodeTransform);
}

// Player.HeadNode (TypeDefIndex 30887).
uint64_t getHead(uint64_t player) {
    uint64_t BodyPart = ReadAddr<uint64_t>(
        player + GameOffsets::PlayerHeadNode);
    return getTransNode(BodyPart);
}

// Player.m_RightToeNode.
uint64_t getRightToeNode(uint64_t player) {
    uint64_t BodyPart = ReadAddr<uint64_t>(
        player + GameOffsets::PlayerRightToeNode);
    return getTransNode(BodyPart);
}

// Generic bone accessor
uint64_t getBone(uint64_t player, int offset) {
    uint64_t BodyPart = ReadAddr<uint64_t>(player + offset);
    return getTransNode(BodyPart);
}

// Match.m_LocalPlayer (obfuscated class EMKJHAJNPDH, TypeDefIndex 31032).
uint64_t getLocalPlayer(uint64_t match) {
    return ReadAddr<uint64_t>(match + GameOffsets::MatchLocalPlayer);
}

COW_GamePlay_PlayerID_o ReadPlayerID(uint64_t player) {
    COW_GamePlay_PlayerID_o id = {};
    if (isValidPtr(player)) {
        id = ReadAddr<COW_GamePlay_PlayerID_o>(player + GameOffsets::PlayerId);
    }
    return id;
}

bool PlayerIDIsTeamMate(const COW_GamePlay_PlayerID_o &myPlayerID,
                        const COW_GamePlay_PlayerID_o &playerID) {
    int myTeamID = myPlayerID.m_TeamID;
    int TeamID = playerID.m_TeamID;

    // In Solo mode or unassigned team (both 0), only match if they share identity
    if (myTeamID == 0 && TeamID == 0) {
        return (myPlayerID.m_ShortID == playerID.m_ShortID) ||
               (myPlayerID.m_ID != 0 && myPlayerID.m_ID == playerID.m_ID);
    }

    return myTeamID == TeamID;
}

bool TryGetPlayerPhysXState(uint64_t player, uint32_t *outState) {
    if (outState == nullptr) return false;
    *outState = 0;
    if (!isValidPtr(player)) return false;

    uint64_t physXData = 0;
    if (!_read(static_cast<long>(
                   player + GameOffsets::PlayerPhysXData),
               &physXData, sizeof(physXData)) ||
        !isValidPtr(physXData)) {
        return false;
    }

    uint64_t poseState = 0;
    if (!_read(static_cast<long>(
                   physXData + GameOffsets::PhysXStateClassRef),
               &poseState, sizeof(poseState)) ||
        !isValidPtr(poseState)) {
        return false;
    }

    uint32_t state = 0;
    if (!_read(static_cast<long>(
                   poseState + GameOffsets::PhysXGhgState),
               &state, sizeof(state)) ||
        state >= 38) {
        return false;
    }

    *outState = state;
    return true;
}

bool IsPlayerKnockedDown(uint64_t player,
                         bool physXStateReadable,
                         uint32_t physXState) {
    if (!isValidPtr(player)) return false;

    // data.cs Player TypeDefIndex 30887. Read the two adjacent authoritative
    // bleed flags together so ESP and Aim cannot disagree for one frame.
    uint8_t knockFlags[2] = {};
    if (_read(static_cast<long>(
                  player + GameOffsets::PlayerIsKnockedDownBleed),
              knockFlags, sizeof(knockFlags)) &&
        (knockFlags[0] != 0 || knockFlags[1] != 0)) {
        return true;
    }

    // PhysX pose is an independent fallback:
    // Player.FGAHFBDAKPI @ Player+0x1B80 -> active pose object @+0x20 ->
    // EOGPGNIDOKF @+0x10, where EPHYSXPOSE_KNOCKDOWN == 8.
    return physXStateReadable &&
        physXState == GameOffsets::PhysXPoseKnockDown;
}

bool IsPlayerKnockedDown(uint64_t player) {
    uint32_t physXState = 0;
    bool physXStateReadable = TryGetPlayerPhysXState(player, &physXState);
    return IsPlayerKnockedDown(player, physXStateReadable, physXState);
}

// GCommon.BitArrayBoolean (data.cs TypeDefIndex 35092): BitArray.m_Value at
// 0x10, m_InitialValue at 0x14 and m_Mode at 0x18. Player.CNELANECFHO at
// 0xA50 is the aggregate that tracks whether the avatar model is rendered.
bool TryGetPlayerModelVisibility(uint64_t player,
                                 bool *outVisible,
                                 uint32_t *outValue,
                                 uint8_t *outInitialValue,
                                 int32_t *outMode) {
    if (outVisible == nullptr) return false;
    *outVisible = true;
    if (outValue != nullptr) *outValue = 0;
    if (outInitialValue != nullptr) *outInitialValue = 0;
    if (outMode != nullptr) *outMode = -1;
    if (!isValidPtr(player)) return false;

    uint64_t visibilityState = 0;
    if (!_read(static_cast<long>(
                   player + GameOffsets::PlayerModelVisibilityState),
               &visibilityState, sizeof(visibilityState)) ||
        !isValidPtr(visibilityState)) {
        return false;
    }

    struct VisibilityBits {
        uint32_t value;
        uint8_t initialValue;
        uint8_t padding[3];
        int32_t mode;
    } bits{};
    static_assert(sizeof(VisibilityBits) == 12,
                  "Unexpected BitArrayBoolean field layout");

    if (!_read(static_cast<long>(
                   visibilityState + GameOffsets::BitArrayBooleanValue),
               &bits, sizeof(bits)) ||
        bits.initialValue > 1) {
        return false;
    }

    if (outValue != nullptr) *outValue = bits.value;
    if (outInitialValue != nullptr) *outInitialValue = bits.initialValue;
    if (outMode != nullptr) *outMode = bits.mode;

    // BitArrayBoolean stores the boolean value of every registered flag
    // directly: true adds its bit, false removes it. AND_TRUE is true only
    // when every bit is set; OR_TRUE is true when at least one bit is set.
    // Runtime confirmation from OB54:
    //   mode=0, value=0xFFFFFDFB -> hidden (STREAMER/ZoneChange cleared)
    //   mode=0, value=0xFFFFFFFF -> visible
    if (bits.mode == GameOffsets::BitArrayBooleanAndTrue) {
        *outVisible = bits.value == UINT32_MAX;
        return true;
    }
    if (bits.mode == GameOffsets::BitArrayBooleanOrTrue) {
        *outVisible = bits.value != 0;
        return true;
    }

    // Unknown mode means the runtime layout no longer matches this dump.
    return false;
}

bool IsPlayerModelVisible(uint64_t player) {
    bool visible = true;
    if (!TryGetPlayerModelVisibility(
            player, &visible, nullptr, nullptr, nullptr)) {
        // Aim writes must fail closed when PVS cannot be verified. The
        // collector independently handles admission and visual invalidation.
        return false;
    }
    return visible;
}

// Reference Vip getIsVisible: Player.AvatarManager(0x770) ->
// IUmaAvatar(0x138) -> private bool IsVisible(0x101). Simple and proven;
// used by the aim engine so a stale/unsupported BitArray aggregate can never
// silently filter out every target.
bool IsPlayerAvatarRendered(uint64_t player) {
    if (!isValidPtr(player)) return false;

    uint64_t avatarManager = ReadAddr<uint64_t>(
        player + GameOffsets::PlayerAvatarManager);
    if (!isValidPtr(avatarManager)) return false;

    uint64_t avatar = ReadAddr<uint64_t>(
        avatarManager + GameOffsets::AvatarManagerUmaAvatar);
    if (!isValidPtr(avatar)) return false;

    return ReadAddr<bool>(avatar + GameOffsets::UmaAvatarIsVisible);
}

// Player.m_PRIDataPool -> ReplicationDataPool.m_Datas -> ReplicationData.Value.
//
// ReplicationData stores its scalar inline at +0x18, while
// ReplicationDataUnsafe stores a pointer to the scalar at the same offset.
// Every read is checked so an invalid pointer chain or a wrong PRI type cannot
// silently turn into an unrelated gameplay value.
template <typename T>
static bool TryGetReplicationScalar(uint64_t player,
                                    int varID,
                                    uint32_t expectedGroup,
                                    T *outValue) {
    static_assert(sizeof(T) <= sizeof(uint64_t),
                  "Replication scalar is too large");

    if (outValue == nullptr) return false;
    *outValue = {};

    if (!isValidPtr(player) || varID < 0) return false;

    uint64_t priDataPool = 0;
    if (!_read(static_cast<long>(
                   player + GameOffsets::PlayerPRIDataPool),
               &priDataPool, sizeof(priDataPool)) ||
        !isValidPtr(priDataPool)) {
        return false;
    }

    uint64_t dataArray = 0;
    if (!_read(static_cast<long>(
                   priDataPool + GameOffsets::ReplicationDataPoolData),
               &dataArray, sizeof(dataArray)) ||
        !isValidPtr(dataArray)) {
        return false;
    }

    uint64_t dataCount = 0;
    if (!_read(static_cast<long>(
                   dataArray + GameOffsets::ArrayLength),
               &dataCount, sizeof(dataCount))) {
        return false;
    }

    if (dataCount == 0 || dataCount > 4096 ||
        static_cast<uint64_t>(varID) >= dataCount) {
        return false;
    }

    uint64_t replicationData = 0;
    uint64_t slotAddress =
        dataArray + GameOffsets::ArrayItems +
        sizeof(uint64_t) * static_cast<uint64_t>(varID);
    if (!_read(static_cast<long>(slotAddress),
               &replicationData, sizeof(replicationData)) ||
        !isValidPtr(replicationData)) {
        return false;
    }

    // The pool entry does not expose a stable group tag across OB54/OB55
    // (the donor reads the same +0x18 value without it). A group check here
    // made every fire/scope read fail silently, which disabled trigger modes
    // 1-3. Keep the caller's expectation for documentation only.
    (void)expectedGroup;

    uint64_t rawStorage = 0;
    if (!_read(static_cast<long>(
                   replicationData + GameOffsets::ReplicationDataValue),
               &rawStorage, sizeof(rawStorage))) {
        return false;
    }

    // Unsafe pool: +0x18 is a pointer. If dereferencing fails, fall back to
    // the inline-union layout used by the regular ReplicationData pool.
    if (isValidPtr(rawStorage)) {
        T indirectValue{};
        if (_read(static_cast<long>(rawStorage),
                  &indirectValue, sizeof(indirectValue))) {
            *outValue = indirectValue;
            return true;
        }
    }

    std::memcpy(outValue, &rawStorage, sizeof(T));
    return true;
}

bool TryGetDataUInt8(uint64_t player, int varID, uint8_t *outValue) {
    return TryGetReplicationScalar<uint8_t>(
        player, varID, GameOffsets::ReplicationGroupUInt8, outValue);
}

bool TryGetDataUInt16(uint64_t player, int varID, uint16_t *outValue) {
    return TryGetReplicationScalar<uint16_t>(
        player, varID, GameOffsets::ReplicationGroupUInt16, outValue);
}

bool TryGetDataUInt32(uint64_t player, int varID, uint32_t *outValue) {
    return TryGetReplicationScalar<uint32_t>(
        player, varID, GameOffsets::ReplicationGroupUInt32, outValue);
}

// Mirror of TryGetReplicationScalar that stores instead of loads. The pool
// layout must match the read side exactly: ReplicationData stores its scalar
// inline at +0x18 unless the slot holds an unsafe-pool pointer, in which case
// the scalar lives behind the pointer. The incoming value is read-verified
// after the write so a silent failure cannot be reported as success.
bool TrySetDataUInt16(uint64_t player, int varID, uint16_t value) {
    if (!isValidPtr(player) || varID < 0) return false;

    uint64_t priDataPool = 0;
    if (!_read(static_cast<long>(
                   player + GameOffsets::PlayerPRIDataPool),
               &priDataPool, sizeof(priDataPool)) ||
        !isValidPtr(priDataPool)) {
        return false;
    }

    uint64_t dataArray = 0;
    if (!_read(static_cast<long>(
                   priDataPool + GameOffsets::ReplicationDataPoolData),
               &dataArray, sizeof(dataArray)) ||
        !isValidPtr(dataArray)) {
        return false;
    }

    uint64_t dataCount = 0;
    if (!_read(static_cast<long>(
                   dataArray + GameOffsets::ArrayLength),
               &dataCount, sizeof(dataCount))) {
        return false;
    }

    if (dataCount == 0 || dataCount > 4096 ||
        static_cast<uint64_t>(varID) >= dataCount) {
        return false;
    }

    uint64_t replicationData = 0;
    uint64_t slotAddress =
        dataArray + GameOffsets::ArrayItems +
        sizeof(uint64_t) * static_cast<uint64_t>(varID);
    if (!_read(static_cast<long>(slotAddress),
               &replicationData, sizeof(replicationData)) ||
        !isValidPtr(replicationData)) {
        return false;
    }

    // Same layout note as the read path: index the entry and use +0x18.
    uint64_t rawStorage = 0;
    if (!_read(static_cast<long>(
                   replicationData + GameOffsets::ReplicationDataValue),
               &rawStorage, sizeof(rawStorage))) {
        return false;
    }

    uint64_t targetAddress = replicationData + GameOffsets::ReplicationDataValue;
    if (isValidPtr(rawStorage)) targetAddress = rawStorage;

    if (!_write(RemoteWriteDomain::Aim, targetAddress, &value, sizeof(value))) {
        return false;
    }

    uint16_t verify = 0;
    if (_read(static_cast<long>(targetAddress), &verify, sizeof(verify)) &&
        verify == value) {
        return true;
    }
    return false;
}

#pragma mark - Weapon resolution

// Il2Cpp string: klass(0x0) monitor(0x8) length(0x10 int32) chars(0x14 UTF-16).
// Probe mode (out == nullptr or cap == 0) validates the layout only.
static bool ReadIl2CppString(uint64_t str, char *out, size_t cap) {
    if (!isValidPtr(str)) return false;
    int32_t len = ReadAddr<int32_t>(str + 0x10);
    if (len <= 0 || len > 48) return false;
    char tmp[64];
    for (int32_t i = 0; i < len; i++) {
        uint16_t ch = ReadAddr<uint16_t>(str + 0x14 + i * 2);
        if (ch < 0x20 || ch > 0x7E) return false;
        tmp[i] = (char)ch;
    }
    tmp[len] = '\0';
    if (out == nullptr || cap == 0) return true;
    snprintf(out, cap, "%s", tmp);
    return true;
}

// Every real weapon carries a WeaponData row (LLKBKJNHFAO.get_WeaponData ->
// +0x98) and an item-data object (+0x28). The UGCWeaponRepItem at +0x608 only
// exists for UGC weapons and the gun-feel calculator at +0x320 only exists
// when the game mode enables the gun-feel system, so neither can be used to
// decide "is this a weapon".
static bool WeaponDataLooksValid(uint64_t wd, int32_t *outId) {
    if (!isValidPtr(wd)) return false;
    int32_t id = ReadAddr<int32_t>(wd + GameOffsets::WeaponDataId);
    if (id <= -20000 || id >= 1100000) return false;
    float interval = ReadAddr<float>(wd + GameOffsets::WeaponDataFireInterval);
    bool intervalOk = std::isfinite(interval) && interval >= 0.0f && interval <= 20.0f;
    bool nameOk = ReadIl2CppString(
        ReadAddr<uint64_t>(wd + GameOffsets::WeaponDataName), nullptr, 0);
    if (!intervalOk && !nameOk) return false;
    if (outId) *outId = id;
    return true;
}

static bool WeaponRepLooksValid(uint64_t rep, int32_t *outId) {
    if (!isValidPtr(rep)) return false;
    int32_t id = ReadAddr<int32_t>(rep + GameOffsets::WeaponItemId);
    if (id <= -20000 || id >= 1100000) return false;
    float interval = ReadAddr<float>(rep + GameOffsets::WeaponFireInterval);
    if (!std::isfinite(interval) || interval < 0.0f || interval > 5.0f) return false;
    if (outId) *outId = id;
    return true;
}

static int WeaponCandidateScore(uint64_t weapon) {
    if (!isValidPtr(weapon)) return 0;
    int score = 0;
    if (WeaponDataLooksValid(ReadAddr<uint64_t>(weapon + GameOffsets::WeaponData),
                             nullptr))
        score += 8;
    if (isValidPtr(ReadAddr<uint64_t>(weapon + GameOffsets::WeaponItemData)))
        score += 4;
    if (WeaponRepLooksValid(ReadAddr<uint64_t>(weapon + GameOffsets::WeaponRepItem),
                            nullptr))
        score += 2;
    if (isValidPtr(ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelRecoilState)))
        score += 1;
    if (isValidPtr(ReadAddr<uint64_t>(weapon + GameOffsets::WeaponGunFeelProfile)))
        score += 1;
    return score;
}

uint64_t GameWeaponRepItem(uint64_t weapon) {
    if (!isValidPtr(weapon)) return 0;
    uint64_t rep = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponRepItem);
    return isValidPtr(rep) ? rep : 0;
}

uint64_t GameWeaponData(uint64_t weapon) {
    if (!isValidPtr(weapon)) return 0;
    uint64_t wd = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponData);
    return isValidPtr(wd) ? wd : 0;
}

int32_t GameWeaponItemId(uint64_t weapon) {
    if (!isValidPtr(weapon)) return -1;
    // CHJDJHMPOJG.GetId() reads +0x44 - the id the WeaponTable is keyed by.
    uint64_t item = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponItemData);
    if (isValidPtr(item)) {
        int32_t id = ReadAddr<int32_t>(item + GameOffsets::ItemDataId);
        if (id > -20000 && id < 1100000) return id;
    }
    int32_t id = -1;
    if (WeaponDataLooksValid(GameWeaponData(weapon), &id)) return id;
    if (WeaponRepLooksValid(GameWeaponRepItem(weapon), &id)) return id;
    return -1;
}

float GameWeaponFireInterval(uint64_t weapon) {
    uint64_t wd = GameWeaponData(weapon);
    if (!isValidPtr(wd)) return -1.0f;
    float v = ReadAddr<float>(wd + GameOffsets::WeaponDataFireInterval);
    if (!std::isfinite(v) || v < 0.0f || v > 20.0f) return -1.0f;
    return v;
}

float GameWeaponRepeatInterval(uint64_t weapon) {
    uint64_t wd = GameWeaponData(weapon);
    if (!isValidPtr(wd)) return -1.0f;
    float v = ReadAddr<float>(wd + GameOffsets::WeaponDataRepeatFireInterval);
    if (!std::isfinite(v) || v < 0.0f || v > 20.0f) return -1.0f;
    return v;
}

uint64_t GameResolveWeapon(uint64_t player, int *outSrc) {
    if (outSrc) *outSrc = 0;
    if (!isValidPtr(player)) return 0;

    uint64_t candidates[4] = {};
    int sources[4] = {1, 2, 3, 0};
    int count = 0;

    uint64_t inventory = ReadAddr<uint64_t>(
        player + GameOffsets::PlayerInventoryManager);
    if (isValidPtr(inventory)) {
        bool holder = ReadAddr<uint8_t>(
            inventory + GameOffsets::InventoryHolderFlag) != 0;
        uint64_t onHand = ReadAddr<uint64_t>(
            inventory + (holder ? GameOffsets::InventoryItemOnHandHolder
                                : GameOffsets::InventoryItemOnHand));
        if (isValidPtr(onHand)) {
            candidates[count] = onHand;
            sources[count] = 1;
            count++;
        }
    }
    uint64_t active = ReadAddr<uint64_t>(player + GameOffsets::PlayerActiveWeapon);
    if (isValidPtr(active)) {
        candidates[count] = active;
        sources[count] = 2;
        count++;
    }
    uint64_t sighting = ReadAddr<uint64_t>(
        player + GameOffsets::PlayerActiveSightingWeapon);
    if (isValidPtr(sighting)) {
        candidates[count] = sighting;
        sources[count] = 3;
        count++;
    }

    int bestScore = 0, bestIndex = -1;
    for (int i = 0; i < count; i++) {
        int score = WeaponCandidateScore(candidates[i]);
        if (score > bestScore) {
            bestScore = score;
            bestIndex = i;
        }
    }
    // Below 8 there is no readable WeaponData: the object is not a weapon.
    if (bestIndex < 0 || bestScore < 8) return 0;
    if (outSrc) *outSrc = sources[bestIndex];
    return candidates[bestIndex];
}

// The item data carries a localization key ("TXT_ITEM_UMP"), not the English
// name. Strip the key prefix and turn the remaining underscores into spaces so
// the ESP shows "UMP"; anything left that still looks like a key falls back to
// the WeaponTable name in the caller.
static void CleanWeaponName(char *s) {
    static const char *kPrefixes[] = {"TXT_ITEM_", "TXT_WEAPON_", "TXT_"};
    for (size_t i = 0; i < sizeof(kPrefixes) / sizeof(kPrefixes[0]); i++) {
        size_t n = strlen(kPrefixes[i]);
        if (strncmp(s, kPrefixes[i], n) == 0) {
            memmove(s, s + n, strlen(s + n) + 1);
            break;
        }
    }
    for (char *c = s; *c; c++) {
        if (*c == '_') *c = ' ';
    }
}

bool GameWeaponDisplayName(uint64_t weapon, char *out, size_t cap) {
    if (out == nullptr || cap == 0) return false;
    out[0] = '\0';
    if (!isValidPtr(weapon)) return false;

    char name[64] = {0};
    uint64_t item = ReadAddr<uint64_t>(weapon + GameOffsets::WeaponItemData);
    uint64_t wd = GameWeaponData(weapon);
    uint64_t rep = GameWeaponRepItem(weapon);
    bool ok = (isValidPtr(item) &&
               ReadIl2CppString(ReadAddr<uint64_t>(item + GameOffsets::ItemDataName),
                                name, sizeof(name))) ||
              (isValidPtr(wd) &&
               ReadIl2CppString(ReadAddr<uint64_t>(wd + GameOffsets::WeaponDataName),
                                name, sizeof(name))) ||
              (isValidPtr(rep) &&
               ReadIl2CppString(ReadAddr<uint64_t>(rep + GameOffsets::WeaponDisplayName),
                                name, sizeof(name)));
    if (!ok) return false;

    CleanWeaponName(name);
    if (name[0] == '\0' || strstr(name, "TXT_") != nullptr) return false;
    snprintf(out, cap, "%s", name);
    return true;
}
