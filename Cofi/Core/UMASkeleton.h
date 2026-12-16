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

// BoneData.umaTransform is a UMATransform reference on OB56, so the bone name
// hash and parent index live one hop down (UMATransform.hash 0x40 / parent
// 0x44). Older layouts keep them flat inside BoneData; the flat offset stays
// as the fallback when the reference does not read back as a valid object.
static inline int32_t ReadBoneHash(uint64_t bone) {
    uint64_t uma = ReadAddr<uint64_t>(bone + GameOffsets::UmaBoneUmaTransformOffset);
    if (ValidPtr(uma)) return ReadAddr<int32_t>(uma + GameOffsets::UmaTransformHashOffset);
    return ReadAddr<int32_t>(bone + GameOffsets::UmaBoneNameHashOffset);
}

static inline int32_t ReadBoneParentHash(uint64_t bone) {
    uint64_t uma = ReadAddr<uint64_t>(bone + GameOffsets::UmaBoneUmaTransformOffset);
    if (ValidPtr(uma)) return ReadAddr<int32_t>(uma + GameOffsets::UmaTransformParentOffset);
    return ReadAddr<int32_t>(bone + GameOffsets::UmaBoneParentHashOffset);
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

        int32_t hash = ReadBoneHash(bone);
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

// Single-bone accessor for writers (a writer needs the transform itself,
// not a world position). Shares the same cache and refresh cadence as
// ReadPositions so a respawn/skin change invalidates both together.
static inline uint64_t CachedBoneTransform(uint64_t player, int index,
                                           uint64_t frame,
                                           uint64_t refreshInterval = 30,
                                           bool force = false) {
    if (!ValidPtr(player) || index < 0 || index >= kUmaBoneCount) return 0;
    auto &entries = Cache();
    auto it = entries.find(player);
    if (force || it == entries.end() ||
        (refreshInterval && frame - it->second.resolvedFrame >= refreshInterval)) {
        BoneSet resolved{};
        if (!ResolveBoneSet(player, &resolved)) {
            if (it != entries.end()) entries.erase(it);
            return 0;
        }
        if (entries.size() > 128) entries.clear();
        resolved.resolvedFrame = frame;
        it = entries.emplace(player, resolved).first;
    }
    return it->second.transforms[(size_t)index];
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

// ---------------------------------------------------------------------------
// Full runtime skeleton graph: read EVERY BoneData in the live UMASkeleton
// (nameHash 0x10, parentBoneNameHash 0x14, transform 0x18), compute world
// positions, and resolve parent indices from parentBoneNameHash. This is the
// "better than a trimmed hash list" method — it adapts to any avatar/race and
// uses the game's own hierarchy (no hand-made edge table).
// ---------------------------------------------------------------------------
static constexpr int kFullBoneMax = 64;

struct FullBoneGraph {
    std::array<uint64_t, kFullBoneMax> transforms{};
    std::array<int32_t, kFullBoneMax> hashes{};
    std::array<int32_t, kFullBoneMax> parents{};
    int count = 0;
    uint64_t resolvedFrame = 0;
};

static inline std::unordered_map<uint64_t, FullBoneGraph>& FullCache(void) {
    static std::unordered_map<uint64_t, FullBoneGraph> values;
    return values;
}

static inline void ClearFullCache(void) { FullCache().clear(); }

static inline bool ResolveFullGraph(uint64_t player, FullBoneGraph *out) {
    if (!out || !ValidPtr(player)) return false;
    FullBoneGraph g{};
    uint64_t data = ReadUmaData(player);
    if (!ValidPtr(data)) return false;
    uint64_t skeleton = ReadAddr<uint64_t>(data + GameOffsets::UmaSkeletonOffset);
    uint64_t list = ValidPtr(skeleton)
        ? ReadAddr<uint64_t>(skeleton + GameOffsets::UmaBoneListOffset) : 0;
    if (!ValidPtr(list)) return false;
    int32_t count = ReadAddr<int32_t>(list + GameOffsets::UmaListSizeOffset);
    uint64_t items = ReadAddr<uint64_t>(list + GameOffsets::UmaListItemsOffset);
    if (!ValidPtr(items) || count <= 0 || count > 256) return false;
    int n = 0;
    for (int32_t i = 0; i < count && n < kFullBoneMax; i++) {
        uint64_t bone = ReadAddr<uint64_t>(
            items + GameOffsets::UmaArrayItemsOffset +
            (uint64_t)i * sizeof(uint64_t));
        if (!ValidPtr(bone)) continue;
        int32_t hash = ReadBoneHash(bone);
        int32_t phash = ReadBoneParentHash(bone);
        uint64_t tr = ReadAddr<uint64_t>(bone + GameOffsets::UmaBoneTransformOffset);
        if (!ValidPtr(tr)) continue;
        g.hashes[n] = hash;
        g.parents[n] = phash;
        g.transforms[n] = tr;
        n++;
    }
    g.count = n;
    if (n <= 0) return false;
    *out = g;
    return true;
}

static inline bool ReadFullSkeleton(uint64_t player,
                                    std::array<Vector3, kFullBoneMax> *out,
                                    std::array<bool, kFullBoneMax> *validOut,
                                    std::array<int16_t, kFullBoneMax> *parentOut,
                                    int *countOut,
                                    uint64_t frame = 0,
                                    uint64_t refreshInterval = 30) {
    if (!out || !validOut || !parentOut || !countOut || !ValidPtr(player)) return false;
    auto &entries = FullCache();
    auto it = entries.find(player);
    if (it == entries.end()) {
        FullBoneGraph g{};
        if (!ResolveFullGraph(player, &g)) return false;
        if (entries.size() > 128) entries.clear();
        g.resolvedFrame = frame;
        it = entries.emplace(player, g).first;
    } else if (refreshInterval &&
               frame - it->second.resolvedFrame >= refreshInterval) {
        FullBoneGraph g{};
        if (!ResolveFullGraph(player, &g)) { entries.erase(it); return false; }
        g.resolvedFrame = frame;
        it->second = g;
    }
    const FullBoneGraph &g = it->second;
    int n = g.count;
    if (n <= 0) { entries.erase(it); return false; }

    std::unordered_map<int32_t, int16_t> index;
    index.reserve((size_t)n * 2);
    for (int i = 0; i < n; i++) index[g.hashes[i]] = (int16_t)i;

    bool any = false;
    for (int i = 0; i < n; i++) {
        (*validOut)[i] = false;
        (*parentOut)[i] = -1;
        auto pit = index.find(g.parents[i]);
        if (pit != index.end()) (*parentOut)[i] = pit->second;
        uint64_t tr = g.transforms[i];
        if (!ValidPtr(tr)) continue;
        Vector3 v = getPositionExt(tr);
        if (!std::isfinite(v.x) || !std::isfinite(v.y) || !std::isfinite(v.z)) continue;
        (*out)[i] = v;
        (*validOut)[i] = true;
        any = true;
    }
    *countOut = n;
    return any;
}

} // namespace UMAExternal

#endif /* UMASkeleton_h */
