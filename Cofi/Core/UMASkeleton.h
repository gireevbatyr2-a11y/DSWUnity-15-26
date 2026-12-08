#ifndef UMASkeleton_h
#define UMASkeleton_h

#import "GameLogic.h"

#include <array>
#include <cmath>
#include <unordered_map>

namespace UMAExternal {

static constexpr int kUmaBoneCount = 21;

struct BoneSet {
    std::array<uint64_t, kUmaBoneCount> transforms{};
    // fix26: frame the set was resolved at. Avatar transform pointers live in
    // an ObjectPool — a skin change / respawn recycles them to other objects,
    // and a forever-cached set then draws limbs from recycled transforms.
    uint64_t resolvedFrame = 0;
};

static inline bool ValidPtr(uint64_t value) {
    return value >= 0x100000000ULL && value < 0x1600000000ULL;
}

static inline uint64_t ReadUmaData(uint64_t player) {
    if (!ValidPtr(player)) return 0;
    uint64_t avatarManager = ReadAddr<uint64_t>(
        player + GameOffsets::PlayerAvatarManager);
    if (!ValidPtr(avatarManager)) return 0;
    uint64_t avatar = ReadAddr<uint64_t>(
        avatarManager + GameOffsets::AvatarManagerUmaAvatar);
    if (!ValidPtr(avatar)) return 0;
    uint64_t data = ReadAddr<uint64_t>(
        avatar + GameOffsets::UmaDataOffsetAvatarBase);
    if (!ValidPtr(data)) return 0;
    uint64_t skeleton = ReadAddr<uint64_t>(
        data + GameOffsets::UmaSkeletonOffset);
    return ValidPtr(skeleton) ? data : 0;
}

static inline std::unordered_map<uint64_t, BoneSet>& Cache(void) {
    static std::unordered_map<uint64_t, BoneSet> values;
    return values;
}

static inline void ClearCache(void) {
    Cache().clear();
}

static inline bool ResolveBoneSet(uint64_t player, BoneSet *out) {
    if (!out || !ValidPtr(player)) return false;

    BoneSet resolved{};
    uint64_t data = ReadUmaData(player);
    if (!ValidPtr(data)) return false;

    uint64_t skeleton = ReadAddr<uint64_t>(
        data + GameOffsets::UmaSkeletonOffset);
    uint64_t list = ValidPtr(skeleton)
        ? ReadAddr<uint64_t>(skeleton + GameOffsets::UmaBoneListOffset) : 0;
    if (!ValidPtr(list)) return false;

    int32_t count = ReadAddr<int32_t>(
        list + GameOffsets::UmaListSizeOffset);
    uint64_t items = ReadAddr<uint64_t>(
        list + GameOffsets::UmaListItemsOffset);
    if (!ValidPtr(items) || count <= 0 || count > 128) return false;

    static constexpr std::array<int32_t, kUmaBoneCount> hashes = {
        GameOffsets::UmaBoneHeadHash,
        GameOffsets::UmaBoneNeckHash,
        GameOffsets::UmaBoneSpineHash,
        GameOffsets::UmaBoneSpine1Hash,
        GameOffsets::UmaBoneHipsHash,
        GameOffsets::UmaBoneLeftClavHash,
        GameOffsets::UmaBoneLeftArmHash,
        GameOffsets::UmaBoneLeftForeArmHash,
        GameOffsets::UmaBoneLeftHandHash,
        GameOffsets::UmaBoneRightClavHash,
        GameOffsets::UmaBoneRightArmHash,
        GameOffsets::UmaBoneRightForeArmHash,
        GameOffsets::UmaBoneRightHandHash,
        GameOffsets::UmaBoneLeftLegUpperHash,
        GameOffsets::UmaBoneLeftLegHash,
        GameOffsets::UmaBoneLeftAnkleHash,
        GameOffsets::UmaBoneLeftToeHash,
        GameOffsets::UmaBoneRightLegUpperHash,
        GameOffsets::UmaBoneRightLegHash,
        GameOffsets::UmaBoneRightAnkleHash,
        GameOffsets::UmaBoneRightToeHash,
    };

    for (int32_t i = 0; i < count; i++) {
        uint64_t bone = ReadAddr<uint64_t>(
            items + GameOffsets::UmaArrayItemsOffset +
            (uint64_t)i * sizeof(uint64_t));
        if (!ValidPtr(bone)) continue;

        int32_t hash = ReadAddr<int32_t>(
            bone + GameOffsets::UmaBoneNameHashOffset);
        for (size_t j = 0; j < hashes.size(); j++) {
            if (hash != hashes[j]) continue;
            uint64_t transform = ReadAddr<uint64_t>(
                bone + GameOffsets::UmaBoneTransformOffset);
            if (ValidPtr(transform)) resolved.transforms[j] = transform;
            break;
        }
    }

    bool any = false;
    for (uint64_t transform : resolved.transforms) {
        any = any || ValidPtr(transform);
    }
    if (!any) return false;

    *out = resolved;
    return true;
}

static inline bool ReadPositions(uint64_t player,
                                 std::array<Vector3, kUmaBoneCount> *out,
                                 std::array<bool, kUmaBoneCount> *validOut,
                                 uint64_t frame = 0,
                                 uint64_t refreshInterval = 30) {
    if (!out || !validOut || !ValidPtr(player)) return false;

    auto &entries = Cache();
    auto it = entries.find(player);
    if (it == entries.end()) {
        BoneSet resolved{};
        if (!ResolveBoneSet(player, &resolved)) return false;
        if (entries.size() > 128) entries.clear();
        resolved.resolvedFrame = frame;
        it = entries.emplace(player, resolved).first;
    } else if (refreshInterval &&
               frame - it->second.resolvedFrame >= refreshInterval) {
        // fix26: re-resolve on the same cadence as the collector's node
        // references (kBoneRefreshFrames). Stale transform pointers are the
        // root cause of the "only one limb draws" skeleton (BUG-063).
        BoneSet resolved{};
        if (!ResolveBoneSet(player, &resolved)) {
            entries.erase(it);
            return false;
        }
        resolved.resolvedFrame = frame;
        it->second = resolved;
    }

    bool any = false;
    for (size_t i = 0; i < it->second.transforms.size(); i++) {
        (*validOut)[i] = false;
        uint64_t transform = it->second.transforms[i];
        if (!ValidPtr(transform)) continue;

        Vector3 value = getPositionExt(transform);
        if (!std::isfinite(value.x) || !std::isfinite(value.y) ||
            !std::isfinite(value.z)) {
            continue;
        }
        (*out)[i] = value;
        (*validOut)[i] = true;
        any = true;
    }
    if (any) return true;

    entries.erase(it);
    return false;
}

} // namespace UMAExternal

#endif /* UMASkeleton_h */
