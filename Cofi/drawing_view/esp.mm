#import "esp.h"
#import "ESPDataCollector.h"
#import "../Core/UnityMath.h"
#import "../Core/GameOffsets.h"
#import "../Core/MemoryUtils.h"
#import "../Core/AimAssistEngine.h"
#import "../Core/FeatureController.h"
#import "../Core/GameLogic.h"
#import "../LogTextView.h"
#import "../ESP/WeaponNames.h"
#import "../ESP/WeaponGlyphs.h"

#include <cmath>

#include <cstring>

// Screen-space box stabiliser keyed by pawn address. Small pose jitter is
// filtered heavily while the position/height still respond immediately when
// the camera pans or an enemy sprints across the screen.
static const NSInteger kProjectedTrackCapacity = ESP_MAX_DRAW_PLAYERS * 2;
static const uint64_t kProjectedBoxGraceFrames = 2;

static int gEspLastRosterEnemies = 0;
uint64_t gEspCurrentMatch = 0;

int esp_last_roster_enemy_count(void) { return gEspLastRosterEnemies; }

typedef struct {
    uint64_t pawn;
    CGRect box;
    uint64_t lastFrame;
} ProjectedBoxTrack;

static ProjectedBoxTrack *FindProjectedBoxTrack(
    ProjectedBoxTrack *tracks, NSInteger capacity, uint64_t pawn,
    BOOL createIfMissing) {
    if (tracks == nullptr || capacity <= 0 || pawn == 0) return nullptr;

    ProjectedBoxTrack *empty = nullptr;
    ProjectedBoxTrack *oldest = &tracks[0];
    for (NSInteger index = 0; index < capacity; index++) {
        ProjectedBoxTrack *track = &tracks[index];
        if (track->pawn == pawn) return track;
        if (track->pawn == 0 && empty == nullptr) empty = track;
        if (track->lastFrame < oldest->lastFrame) oldest = track;
    }
    if (!createIfMissing) return nullptr;

    ProjectedBoxTrack *slot = empty != nullptr ? empty : oldest;
    *slot = {};
    slot->pawn = pawn;
    return slot;
}

static CGRect StabilizeProjectedBox(ProjectedBoxTrack *tracks,
                                    NSInteger capacity,
                                    uint64_t pawn,
                                    CGRect target,
                                    CGFloat distance,
                                    CGSize canvasSize,
                                    uint64_t frameIndex) {
    ProjectedBoxTrack *track = FindProjectedBoxTrack(tracks, capacity, pawn, YES);
    if (track == nullptr) return target;

    BOOL hasHistory = track->lastFrame > 0 &&
        frameIndex > track->lastFrame &&
        frameIndex - track->lastFrame <= kProjectedBoxGraceFrames + 1 &&
        !CGRectIsNull(track->box) && !CGRectIsInfinite(track->box) &&
        CGRectGetWidth(track->box) > 0.0f &&
        CGRectGetHeight(track->box) > 0.0f;

    CGRect result = target;
    if (hasHistory) {
        CGFloat prevCenterX = CGRectGetMidX(track->box);
        CGFloat prevBottomY = CGRectGetMaxY(track->box);
        CGFloat prevHeight = CGRectGetHeight(track->box);
        CGFloat targetCenterX = CGRectGetMidX(target);
        CGFloat targetBottomY = CGRectGetMaxY(target);
        CGFloat targetHeight = CGRectGetHeight(target);
        CGFloat positionDelta = hypot(targetCenterX - prevCenterX,
                                      targetBottomY - prevBottomY);
        CGFloat heightDelta = fabs(targetHeight - prevHeight) /
            MAX(prevHeight, 1.0f);

        BOOL discontinuity = positionDelta >
                MAX(canvasSize.width, canvasSize.height) * 0.32f ||
            heightDelta > 0.55f;
        if (!discontinuity) {
            CGFloat baseAlpha = distance < 25.0f
                ? 0.16f : (distance < 60.0f ? 0.22f : 0.30f);
            CGFloat sizeAlpha = MIN(0.82f, baseAlpha +
                MIN(heightDelta / 0.25f, 1.0f) * 0.52f);
            CGFloat centerX = targetCenterX;
            CGFloat bottomY = targetBottomY;
            if (positionDelta <= 1.0f) {
                centerX = prevCenterX;
                bottomY = prevBottomY;
            } else if (positionDelta <= 12.0f) {
                CGFloat posAlpha = 0.55f + (positionDelta / 12.0f) * 0.35f;
                centerX = prevCenterX + (targetCenterX - prevCenterX) * posAlpha;
                bottomY = prevBottomY + (targetBottomY - prevBottomY) * posAlpha;
            }
            CGFloat targetWidth = CGRectGetWidth(target);
            CGFloat prevWidth = CGRectGetWidth(track->box);
            CGFloat height = prevHeight + (targetHeight - prevHeight) * sizeAlpha;
            CGFloat width = prevWidth + (targetWidth - prevWidth) * sizeAlpha;
            result = CGRectMake(centerX - width * 0.5f,
                                bottomY - height, width, height);
        }
    }

    track->box = result;
    track->lastFrame = frameIndex;
    return result;
}

@interface ESPFrameBuilder () {
    ESPDataCollector *_collector;
    ProjectedBoxTrack _projectedBoxTracks[kProjectedTrackCapacity];
    uint64_t _projectionFrameIndex;
    uint64_t _projectedTrackMatch;
    uint64_t _projectedTrackCameraSource;
    uint64_t _projectedTrackNativeCameraSource;
    uint64_t _projectedTrackNativeOffset;
    CameraMatrixLayout _projectedTrackLayout;
    BOOL _hasProjectedTrackIdentity;
    uint32_t _sequence;
    AimAssistEngine *_aimEngine;
}
@end

// Donor silent-only target scoring: closest to the crosshair when on screen,
// most-forward when off screen. Applies the same ignore-bot / ignore-knocked /
// visibility / distance filters as the aimbot, so silent aim never picks an
// enemy the user excluded. Used only when the aim engine returned no target.
bool SilentAimAvatarChainKnown(uint64_t pawn);   // SilentAimDonor.mm
uint64_t gEspSilentRawTarget = 0;                // last raw selector result, for [SILENT] diag

static uint64_t SelectSilentTargetDonorStyle(ESPFrameSnapshot *snapshot,
                                             const float *matrix,
                                             CameraMatrixLayout layout,
                                             float screenWidth,
                                             float screenHeight,
                                             float aimFov,
                                             BOOL *outOnModel = nullptr) {
    if (outOnModel) *outOnModel = NO;
    if (!snapshot || !matrix || screenWidth < 2.0f || screenHeight < 2.0f)
        return 0;
    (void)aimFov;

    NSUserDefaults *defaults = [NSUserDefaults standardUserDefaults];
    const BOOL ignoreBot = [defaults boolForKey:@"renew.aimIgnoreBot"];
    const BOOL ignoreKnock = [defaults boolForKey:@"renew.aimIgnoreKnock"];
    const BOOL checkVisible = [defaults objectForKey:@"renew.aimCheckVisible"]
        ? [defaults boolForKey:@"renew.aimCheckVisible"] : YES;
    // Silent Legit: only correct a shot when the crosshair is already on the
    // enemy's body, so a correction never appears out of nowhere.
    const BOOL legit = [defaults boolForKey:@"renew.silentLegit"];
    const float maxDistance = 500.0f;
    const float centerX = screenWidth * 0.5f;
    const float centerY = screenHeight * 0.5f;

    const Vector3 myLoc = snapshot.localPosition;
    const Quaternion q = snapshot.viewRotation;
    const Vector3 forward = {
        2.0f * (q.x * q.z + q.w * q.y),
        2.0f * (q.y * q.z - q.w * q.x),
        1.0f - 2.0f * (q.x * q.x + q.y * q.y)
    };

    uint64_t bestPawn = 0;
    uint64_t bestOnModelPawn = 0;
    float bestScore = FLT_MAX;
    float bestOnModelDepth = FLT_MAX;
    int cand = 0, skipNoDist = 0, skipFar = 0, skipRender = 0, skipLegit = 0;
    int skipSelf = 0, skipBot = 0, skipKnock = 0, seen = 0;
    uint64_t samplePawn = 0;
    float sampleDist = 0.0f;
    int sampleBot = 0, sampleKnock = 0;
    for (ESPPlayerData *p in snapshot.players) {
        if (seen < 1) {
            samplePawn = p.pawn; sampleDist = p.distance;
            sampleBot = p.isBot ? 1 : 0; sampleKnock = p.isKnocked ? 1 : 0;
        }
        seen++;
        if (p.pawn == 0 || p.pawn == snapshot.localPlayer) { skipSelf++; continue; }
        if (ignoreBot && p.isBot) { skipBot++; continue; }
        if (ignoreKnock && p.isKnocked) { skipKnock++; continue; }
        if (!(p.distance > 0.0f)) { skipNoDist++; continue; }
        if (p.distance > maxDistance) { skipFar++; continue; }
        cand++;
        // "Check Visible" ON restricts the aim to rendered avatars; OFF means
        // aim through walls, i.e. no render gate at all. Modes that do not
        // stream squad avatars return "not rendered" for a perfectly visible
        // enemy, so an absent chain is unknown, not hidden.
        if (checkVisible && !p.isKnocked && !IsPlayerAvatarRendered(p.pawn) &&
            SilentAimAvatarChainKnown(p.pawn)) {
            skipRender++;
            continue;
        }

        Vector3 head = WorldToScreen(p.headWorld, matrix, layout,
                                     screenWidth, screenHeight);
        Vector3 toe = WorldToScreen(p.toeWorld, matrix, layout,
                                    screenWidth, screenHeight);
        BOOL boxed = head.z > 0.001f && toe.z > 0.001f;
        BOOL onModel = NO;
        if (boxed) {
            float h = fabsf(head.y - toe.y);
            if (h < 20.0f) h = 20.0f;
            // Model width is about half the head-to-toe height; the box is the
            // whole body, so a crosshair anywhere on the enemy counts, not just
            // a narrow column around the head.
            float halfW = fmaxf(12.0f, h * 0.28f);
            float top = fminf(head.y, toe.y) - h * 0.08f - 4.0f;
            float bottom = fmaxf(head.y, toe.y) + 4.0f;
            onModel = fabsf(centerX - head.x) <= halfW &&
                      centerY >= top && centerY <= bottom;
        }

        if (onModel) {
            // Crosshair is on this enemy. If several overlap, the one in front
            // is the one being aimed at - pixel distance would pick whichever
            // head happens to sit nearer the centre, which is how bullets
            // reached the enemy behind.
            float depth = p.distance > 0.0f ? p.distance : 1e6f;
            if (depth < bestOnModelDepth) {
                bestOnModelDepth = depth;
                bestOnModelPawn = p.pawn;
            }
            continue;
        }
        if (legit) { skipLegit++; continue; }

        float score;
        if (boxed) {
            const float dx = head.x - centerX;
            const float dy = head.y - centerY;
            score = dx * dx + dy * dy;
        } else {
            const Vector3 to = { p.headWorld.x - myLoc.x,
                                 p.headWorld.y - myLoc.y,
                                 p.headWorld.z - myLoc.z };
            const float len2 = to.x * to.x + to.y * to.y + to.z * to.z;
            if (len2 <= 0.01f) continue;
            const float inv = 1.0f / sqrtf(len2);
            const float dot = (to.x * forward.x + to.y * forward.y +
                               to.z * forward.z) * inv;
            score = 1e9f + (1.0f - dot);
        }

        if (score < bestScore) {
            bestScore = score;
            bestPawn = p.pawn;
        }
    }
    uint64_t result = bestOnModelPawn ? bestOnModelPawn : bestPawn;
    // A zero result with a live roster means a filter ate every candidate;
    // name the filter instead of guessing from the next log.
    static uint64_t sSelLogMs = 0;
    uint64_t nowMs = (uint64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
    if (result == 0 && nowMs - sSelLogMs >= 2000 && skipBot > 0 &&
        skipBot == seen) {
        sSelLogMs = nowMs;
        log_user("[SILENT] hint: all %d enemies are flagged bot and Ignore Bots is "
                 "ON — this mode has no non-bot targets\n", seen);
    }
    if (result == 0 && nowMs - sSelLogMs >= 2000) {
        sSelLogMs = nowMs;
        log_user("[SILENT] sel=none players=%lu local=%#llx cand=%d self=%d bot=%d "
                 "knock=%d noDist=%d far=%d render=%d legit=%d checkVis=%d "
                 "ignoreBot=%d ignoreKnock=%d p0=(%#llx d=%.1f bot=%d knock=%d)\n",
                 (unsigned long)snapshot.players.count,
                 (unsigned long long)snapshot.localPlayer, cand, skipSelf, skipBot,
                 skipKnock, skipNoDist, skipFar, skipRender, skipLegit,
                 checkVisible ? 1 : 0, ignoreBot ? 1 : 0, ignoreKnock ? 1 : 0,
                 (unsigned long long)samplePawn, sampleDist, sampleBot, sampleKnock);
    }
    if (outOnModel) *outOnModel = (bestOnModelPawn != 0);
    return result;
}

@implementation ESPFrameBuilder

- (instancetype)init {
    self = [super init];
    if (self) {
        _collector = [[ESPDataCollector alloc] init];
        _collector.collectNames = YES;
        _collector.collectSkeleton = NO;
        _collector.collectUMA = NO;
        _aimEngine = [[AimAssistEngine alloc] init];
        memset(_projectedBoxTracks, 0, sizeof(_projectedBoxTracks));
        _projectionFrameIndex = 0;
        _hasProjectedTrackIdentity = NO;
        _sequence = 0;
    }
    return self;
}

- (void)reset {
    memset(_projectedBoxTracks, 0, sizeof(_projectedBoxTracks));
    _projectionFrameIndex = 0;
    _projectedTrackMatch = 0;
    _projectedTrackCameraSource = 0;
    _projectedTrackNativeCameraSource = 0;
    _projectedTrackNativeOffset = 0;
    _hasProjectedTrackIdentity = NO;
    [_aimEngine reset];
    FeatureReset();
}


// Silent fallback: closest live enemy from a roster pass that bypassed the
// model/PVS gate. No projection required — the hit-info rewrite only needs a
// pawn and its head.
static uint64_t SelectSilentTargetRaw(ESPFrameSnapshot *snapshot) {
    if (!snapshot || snapshot.players.count == 0) return 0;
    uint64_t best = 0;
    float bestDist = FLT_MAX;
    for (ESPPlayerData *p in snapshot.players) {
        if (!isValidPtr(p.pawn) || p.pawn == snapshot.localPlayer) continue;
        if (p.currentHP <= 0 && !p.isKnocked) continue;
        Vector3 h = p.headWorld;
        if (!isfinite(h.x) || !isfinite(h.y) || !isfinite(h.z)) continue;
        if (h.x == 0.0f && h.y == 0.0f && h.z == 0.0f) continue;
        float d = p.distance;
        if (!isfinite(d) || d <= 0.0f) d = Vector3::Magnitude(h - snapshot.localPosition);
        if (d < bestDist) { bestDist = d; best = p.pawn; }
    }
    return best;
}

- (BOOL)buildDrawPacket:(ESPDrawPacket *)packet
             screenWidth:(float)screenWidth
            screenHeight:(float)screenHeight {
    if (!packet) return NO;
    memset(packet, 0, sizeof(*packet));
    packet->magic = ESP_DRAW_MAGIC;
    packet->sequence = ++_sequence;
    NSUserDefaults *espDefaults = [NSUserDefaults standardUserDefaults];
    packet->showBoxes = [espDefaults boolForKey:@"renew.drawBox"];
    packet->showLines = [espDefaults boolForKey:@"renew.drawLine"];
    packet->showHealth = [espDefaults boolForKey:@"renew.drawHealth"];
    packet->showNames = [espDefaults boolForKey:@"renew.drawName"];
    packet->showDistance = [espDefaults boolForKey:@"renew.drawDistance"];
    packet->showPlayerCount = [espDefaults boolForKey:@"renew.drawPlayerCount"];

    if (!(screenWidth > 1.0f) || !(screenHeight > 1.0f)) return NO;

    _collector.collectUMA = [[NSUserDefaults standardUserDefaults] boolForKey:@"renew.showBones"];
    CGSize overlaySize = CGSizeMake(screenWidth, screenHeight);
    ESPFrameSnapshot *snapshot = [_collector collectFrame:overlaySize];
    if (!snapshot.isValid) return NO;
    // 20G75 reports the model/PVS field as 0xFFFFFFFB for every actor, so the
    // strict gate can reject the whole roster even in a live match. Fall back
    // to the visibility-bypassed pass so ESP/aim keep a roster; the silent
    // path below reuses the same snapshot.
    // The raw-visibility fallback was removed: it doubled the collection
    // cost on every frame where the strict roster was momentarily empty and
    // that showed up as ESP stutter. The strict roster is authoritative in
    // match; the lobby does not need ESP.
    gEspLastRosterEnemies = snapshot.enemyCount;
    gEspCurrentMatch = snapshot.match;
    if (snapshot.enemyCount == 0 || snapshot.players.count == 0) {
        // Keep the FOV circle visible while in match even with no tracked
        // enemies — the aim pass needs a projection, but the circle itself
        // only depends on the preference mirror.
        [_aimEngine syncPreferences];
        packet->count = 0;
        uint64_t silentFallback = FeatureSilentAimEnabled()
            ? SelectSilentTargetRaw(snapshot) : 0;
        FeatureTick(snapshot.localPlayer, silentFallback);
        packet->showFov = [_aimEngine isFovVisible] ? 1 : 0;
        packet->fovRadius = [_aimEngine fovRadius];
        packet->aimHasTarget = 0;
        return YES;
    }

    NSInteger playerCount = MIN((NSInteger)snapshot.players.count,
                                (NSInteger)ESP_MAX_DRAW_PLAYERS);
    CameraProjectionSample samples[ESP_MAX_DRAW_PLAYERS];
    for (NSInteger i = 0; i < playerCount; i++) {
        ESPPlayerData *p = snapshot.players[i];
        samples[i] = p.projectionSample;
    }

    uint64_t altCamera = 0;
    if (isValidPtr(snapshot.cameraManager)) {
        altCamera = ReadAddr<uint64_t>(snapshot.cameraManager +
                                       GameOffsets::CameraControllerManagerAltCamera);
    }

    static CameraProjection sLastProjection = {};
    static uint64_t sLastProjectionMs = 0;
    static uint64_t sLastProjectionMatch = 0;
    CameraProjection projection = {};
    uint64_t nowProjMs = (uint64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
    const char *projFail = nullptr;
    if (!FindCameraProjection(snapshot.camera, altCamera,
                              snapshot.localPosition,
                              snapshot.viewRotation,
                              snapshot.hasViewRotation,
                              snapshot.match,
                              samples, (size_t)playerCount,
                              screenWidth, screenHeight,
                              &projection, &projFail)) {
        // Name the failing input once a second: a silent FAIL tick looks the
        // same whether the camera pointer, the local position or the overlay
        // size is the broken hop.
        static uint64_t sProjLogMs = 0;
        if (nowProjMs - sProjLogMs >= 1000) {
            sProjLogMs = nowProjMs;
            log_user("[ESP] projection fail: %s camera=%#llx alt=%#llx local=(%.2f %.2f %.2f) "
                     "screen=%.0fx%.0f samples=%zu\n",
                     projFail ? projFail : "?",
                     (unsigned long long)snapshot.camera,
                     (unsigned long long)altCamera,
                     snapshot.localPosition.x, snapshot.localPosition.y,
                     snapshot.localPosition.z, screenWidth, screenHeight,
                     (size_t)playerCount);
        }
        if (sLastProjectionMs != 0 && sLastProjectionMatch == snapshot.match &&
            nowProjMs - sLastProjectionMs < 3000) {
            projection = sLastProjection;
        } else {
            uint64_t raw = FeatureSilentAimEnabled() ? SelectSilentTargetRaw(snapshot) : 0;
            FeatureTick(snapshot.localPlayer, raw);
            return NO;
        }
    } else {
        sLastProjection = projection;
        sLastProjectionMs = nowProjMs;
        sLastProjectionMatch = snapshot.match;
    }
    if (!isfinite(projection.score) || projection.score < 0.0f) {
        uint64_t raw = FeatureSilentAimEnabled() ? SelectSilentTargetRaw(snapshot) : 0;
        FeatureTick(snapshot.localPlayer, raw);
        return NO;
    }

    BOOL identityChanged = !_hasProjectedTrackIdentity ||
        _projectedTrackCameraSource != projection.cameraSource ||
        _projectedTrackNativeCameraSource != projection.nativeCameraSource ||
        _projectedTrackNativeOffset != projection.nativeOffset ||
        _projectedTrackLayout != projection.layout;
    if (_projectedTrackMatch != snapshot.match || identityChanged) {
        memset(_projectedBoxTracks, 0, sizeof(_projectedBoxTracks));
        _projectedTrackMatch = snapshot.match;
        _projectedTrackCameraSource = projection.cameraSource;
        _projectedTrackNativeCameraSource = projection.nativeCameraSource;
        _projectedTrackNativeOffset = projection.nativeOffset;
        _projectedTrackLayout = projection.layout;
        _hasProjectedTrackIdentity = YES;
        _projectionFrameIndex = 0;
    }
    if (++_projectionFrameIndex == 0) {
        memset(_projectedBoxTracks, 0, sizeof(_projectedBoxTracks));
        _projectionFrameIndex = 1;
    }

    const float *matrix = projection.matrix;
    CameraMatrixLayout matrixLayout = projection.layout;

    // Aim pass runs while the projection is hot: the engine reuses the same
    // snapshot + calibrated matrix that the ESP entries use below, selects
    // the target inside the aim FOV, and issues the kernel-steered writes.
    [_aimEngine syncPreferences];
    AimAssistOutcome aim = [_aimEngine processSnapshot:snapshot
                                            projection:&projection
                                           screenWidth:screenWidth
                                          screenHeight:screenHeight];
    // Silent aim must not depend on the aimbot being enabled: the aim engine
    // returns targetPawn=0 when Aimbot is off. Fall back to the nearest live
    // enemy so the silent hit-info rewrite still has a target.
    // Silent aim always targets the enemy nearest to the crosshair (screen
    // center), independent of the aimbot's scored/locked selection.
    uint64_t silentTarget = 0;
    BOOL silentOnModel = NO;
    if (FeatureSilentAimEnabled()) {
        silentTarget = SelectSilentTargetDonorStyle(snapshot, matrix, matrixLayout,
                                                    screenWidth, screenHeight,
                                                    aim.fovRadius, &silentOnModel);
    } else {
        silentTarget = aim.targetPawn;
    }
    gEspSilentRawTarget = silentTarget;
    if (silentTarget != 0 && FeatureSilentAimEnabled()) {
        // Donor guard: never write a ray at a corpse, and drop a target that
        // has been unrendered for longer than the donor's 350 ms LOS grace —
        // the server rejects shots through cover and the write is wasted.
        ESPPlayerData *silentData = nil;
        for (ESPPlayerData *p in snapshot.players) {
            if (p.pawn == silentTarget) { silentData = p; break; }
        }
        if (silentData && silentData.currentHP <= 0 && !silentData.isKnocked) {
            silentTarget = 0;
        }
        static uint64_t sLosTarget = 0;
        static double sLosLastVisibleMs = 0.0;
        if (silentTarget != 0) {
            double nowMs = CFAbsoluteTimeGetCurrent() * 1000.0;
            BOOL targetLoaded = IsPlayerAvatarRendered(silentTarget) ||
                (silentData && silentData.umaBoneData.length > 0);
            if (targetLoaded) {
                sLosTarget = silentTarget;
                sLosLastVisibleMs = nowMs;
            } else if (silentTarget == sLosTarget &&
                       nowMs - sLosLastVisibleMs > 350.0) {
                silentTarget = 0;
            }
        }
    }
    // One target per trigger pull. The donor-style selector re-picks the
    // closest enemy every frame, so the instant the current target dies the
    // rest of the burst snaps onto the next one - the server reads that as a
    // mid-burst retarget ("fake damage").
    //
    // PlayerUGCStartFiring cannot mark the release: the device log shows it
    // stuck at 1 for the whole weapon session, which pinned the lock to the
    // first pawn for 20+ seconds. The burst boundary is a gap in the shot
    // counter instead - no new shot for kReleaseGapMs means the trigger is up.
    {
        constexpr uint64_t kReleaseGapMs = 700;
        constexpr uint64_t kMissingGapMs = 400;
        static uint64_t sLockPawn = 0;
        static BOOL sLockSpent = NO;
        static uint64_t sMissingSinceMs = 0;
        static uint64_t sLastShotCount = 0;
        static uint64_t sLastShotAtMs = 0;
        static uint64_t sRetargetSinceMs = 0;

        uint64_t nowMs = (uint64_t)(CFAbsoluteTimeGetCurrent() * 1000.0);
        uint64_t shots = FeatureShotCounter();
        if (shots != sLastShotCount) {
            sLastShotCount = shots;
            sLastShotAtMs = nowMs;
        }
        BOOL burstOpen = sLastShotAtMs != 0 &&
                         nowMs - sLastShotAtMs < kReleaseGapMs;

        if (!burstOpen) {
            sLockPawn = 0;
            sLockSpent = NO;
            sMissingSinceMs = 0;
            sRetargetSinceMs = 0;
        } else if (FeatureSilentAimEnabled()) {
            if (sLockPawn == 0) {
                if (silentTarget != 0) sLockPawn = silentTarget;
            } else {
                BOOL found = NO, alive = NO;
                for (ESPPlayerData *p in snapshot.players) {
                    if (p.pawn == sLockPawn) {
                        found = YES;
                        alive = (p.currentHP > 0 || p.isKnocked);
                        break;
                    }
                }
                if (found && !alive) {
                    sLockSpent = YES;
                } else if (!found) {
                    if (sMissingSinceMs == 0) sMissingSinceMs = nowMs;
                    else if (nowMs - sMissingSinceMs > kMissingGapMs) sLockSpent = YES;
                } else {
                    sMissingSinceMs = 0;
                }

                // The crosshair is what the player is aiming with. When it
                // moves onto a different enemy's body mid-burst, that enemy is
                // the shot's target — keeping the old lock meant the ray stayed
                // on a pawn the player had already left. 100 ms of dwell keeps
                // two overlapping bodies from flapping.
                if (silentTarget != 0 && silentTarget != sLockPawn && silentOnModel) {
                    if (sRetargetSinceMs == 0) sRetargetSinceMs = nowMs;
                    else if (nowMs - sRetargetSinceMs >= 100) {
                        sLockPawn = silentTarget;
                        sLockSpent = NO;
                        sMissingSinceMs = 0;
                        sRetargetSinceMs = 0;
                    }
                } else {
                    sRetargetSinceMs = 0;
                }

                // A spent lock used to zero the target for the rest of the
                // burst — with a full-auto weapon that is the whole magazine.
                // If the crosshair is on a live enemy, take it.
                if (sLockSpent && silentTarget != 0 && silentOnModel) {
                    sLockPawn = silentTarget;
                    sLockSpent = NO;
                    sMissingSinceMs = 0;
                    sRetargetSinceMs = 0;
                }
            }
            silentTarget = (sLockPawn != 0 && !sLockSpent) ? sLockPawn : 0;
        }

    }
    FeatureTick(snapshot.localPlayer, silentTarget);
    packet->showFov = aim.showFov ? 1 : 0;   // FOV follows Silent, not aimbot
    packet->fovRadius = aim.fovRadius;
    packet->aimHasTarget = (aim.hasTarget && aim.showLine) ? 1 : 0;
    packet->aimTargetPoint = aim.targetPoint;

    uint32_t drawCount = 0;
    for (NSInteger i = 0; i < playerCount && drawCount < ESP_MAX_DRAW_PLAYERS; i++) {
        ESPPlayerData *p = snapshot.players[i];
        if (p.pawn == 0 || p.isKnocked) continue;

        Vector3 w2sHead = WorldToScreen(p.headWorld, matrix, matrixLayout,
                                        screenWidth, screenHeight);
        Vector3 w2sToe = WorldToScreen(p.toeWorld, matrix, matrixLayout,
                                       screenWidth, screenHeight);
        BOOL headInFront = isfinite(w2sHead.x) && isfinite(w2sHead.y) &&
                           isfinite(w2sHead.z) && w2sHead.z > 0.01f;
        BOOL toeInFront = isfinite(w2sToe.x) && isfinite(w2sToe.y) &&
                          isfinite(w2sToe.z) && w2sToe.z > 0.01f;
        if (!headInFront || !toeInFront) continue;

        float dx = w2sToe.x - w2sHead.x;
        float dy = w2sToe.y - w2sHead.y;
        float bodySpan = hypotf(dx, dy);
        float minSpan = p.distance > 120.0f ? 1.25f
                        : (p.distance > 60.0f ? 2.0f
                                              : fmaxf(3.0f, screenHeight * 0.006f));

        float rawX = 0.0f, rawY = 0.0f, rawWidth = 0.0f, rawHeight = 0.0f;
        BOOL isUpright = (dy >= minSpan && fabsf(dx) <= fmaxf(16.0f, dy * 0.75f));

        if (isUpright) {
            rawHeight = dy;
            rawWidth = rawHeight * 0.5f;
            rawX = (w2sHead.x + w2sToe.x) * 0.5f - rawWidth * 0.5f;
            rawY = w2sHead.y;
        } else {
            // Adaptive box for aerial drops, parachuting, diving, and crawling.
            float paddingX = fmaxf(bodySpan * 0.22f, 4.0f);
            float paddingY = fmaxf(bodySpan * 0.15f, 3.0f);
            float minX = fminf(w2sHead.x, w2sToe.x) - paddingX;
            float maxX = fmaxf(w2sHead.x, w2sToe.x) + paddingX;
            float minY = fminf(w2sHead.y, w2sToe.y) - paddingY;
            float maxY = fmaxf(w2sHead.y, w2sToe.y) + paddingY;
            rawWidth = maxX - minX;
            rawHeight = maxY - minY;
            rawX = minX;
            rawY = minY;
        }

        float perspectiveScale = (bodySpan / screenHeight) * p.distance;
        BOOL geometryValid =
            isfinite(rawHeight) && isfinite(rawWidth) &&
            bodySpan >= minSpan &&
            rawWidth >= 0.6f && rawHeight >= 0.6f &&
            rawHeight <= screenHeight * 2.0f &&
            rawWidth <= screenWidth * 2.0f &&
            isfinite(perspectiveScale) && perspectiveScale >= 0.06f &&
            perspectiveScale <= 6.8f;
        if (!geometryValid) continue;

        CGRect stableBox = StabilizeProjectedBox(
            _projectedBoxTracks, kProjectedTrackCapacity, p.pawn,
            CGRectMake(rawX, rawY, rawWidth, rawHeight),
            p.distance, overlaySize, _projectionFrameIndex);

        float x = CGRectGetMinX(stableBox);
        float y = CGRectGetMinY(stableBox);
        float boxWidth = CGRectGetWidth(stableBox);
        float boxHeight = CGRectGetHeight(stableBox);

        if (x + boxWidth < -30.0f || x > screenWidth + 30.0f ||
            y + boxHeight < -30.0f || y > screenHeight + 30.0f) {
            continue;
        }

        ESPPlayerDrawEntry *entry = &packet->players[drawCount];
        entry->valid = 1;
        entry->isEnemy = 1;
        entry->isVisible = 1;
        entry->hasBones = 0;
        entry->box = CGRectMake(x, y, boxWidth, boxHeight);
        entry->headPos = CGPointMake(w2sHead.x, w2sHead.y);
        entry->leftToePos = CGPointMake(w2sToe.x, w2sToe.y);

        for (int b = 0; b < 21; b++) {
            entry->umaBones[b] = CGPointMake(NAN, NAN);
            entry->umaBoneValid[b] = 0;
        }
        if (p.umaBoneData.length == sizeof(Vector3) * 21 &&
            p.umaBoneValid.length == 21) {
            Vector3 world[21];
            uint8_t mask[21];
            memcpy(world, p.umaBoneData.bytes, sizeof(world));
            memcpy(mask, p.umaBoneValid.bytes, sizeof(mask));
            for (int b = 0; b < 21; b++) {
                if (!mask[b]) continue;
                Vector3 s = WorldToScreen(world[b], matrix, matrixLayout,
                                          screenWidth, screenHeight);
                if (!isfinite(s.x) || !isfinite(s.y) || !(s.z > 0.001f)) {
                    continue;
                }
                entry->umaBones[b] = CGPointMake(s.x, s.y);
                entry->umaBoneValid[b] = 1;
                entry->hasBones = 1;
            }
        }

        int curHp = p.currentHP;
        int maxHp = p.maxHP > 0 ? p.maxHP : 200;
        if (curHp < 0) curHp = 0;
        if (curHp > maxHp) curHp = maxHp;
        entry->currentHP = curHp;
        entry->maximumHP = maxHp;
        entry->hpPercent = maxHp > 0 ? (float)curHp / (float)maxHp : 0.0f;
        entry->distanceMeters = p.distance;

        NSString *name = p.name;
        if (name.length == 0) {
            name = [NSString stringWithFormat:@"Enemy_%ld", (long)(i + 1)];
        }
        int32_t weaponId = -1;
        int32_t weaponCat = -1;
        if (p.pawn) {
            uint64_t inv = ReadAddr<uint64_t>(p.pawn + 0x740);
            if (inv) {
                uint64_t cand[65];
                int nc = 0;
                uint64_t onhand = ReadAddr<uint64_t>(inv + 0xA0);
                uint64_t w118 = ReadAddr<uint64_t>(inv + 0x118);
                if (onhand) cand[nc++] = onhand;
                if (w118) cand[nc++] = w118;
                uint64_t arr = ReadAddr<uint64_t>(inv + 0x88); // CDMMCIIFHGM[] item array
                if (arr) {
                    int32_t len = ReadAddr<int32_t>(arr + 0x18);
                    if (len > 0 && len < 64) {
                        for (int k = 0; k < len && nc < 65; k++) {
                            uint64_t it = ReadAddr<uint64_t>(arr + 0x20 + k * 8);
                            if (it) cand[nc++] = it;
                        }
                    }
                }
                for (int c = 0; c < nc; c++) {
                    uint64_t cfg = ReadAddr<uint64_t>(cand[c] + 0x98); // weapon config IOKEALMHBKN
                    if (!cfg) continue;
                    int32_t cat = ReadAddr<int32_t>(cfg + 0xC8);       // category ELNCBDCJNLC (0..36)
                    if (cat < 0 || cat > 36) continue;
                    weaponId = ReadAddr<int32_t>(cfg + 0x68);          // weapon id = config GetId (id 0 = AK47)
                    weaponCat = cat;
                    break;
                }
            }
        }
        int wmode = (int)[[NSUserDefaults standardUserDefaults] integerForKey:@"renew.weaponDisplay"];
        entry->weaponGlyph = 0;
        entry->weaponName[0] = '\0';
        if (wmode != 0 && weaponCat >= 0) {
            if (wmode == 2 || wmode == 3) {
                // Only weapons that exist in the icon table get a picture; a
                // weapon without one shows its name alone (no class stand-in).
                entry->weaponGlyph = esp_weapon_glyph(weaponId);
            }
            if (wmode == 1 || wmode == 3) {
                const char *nm = esp_weapon_name(weaponId);
                if (nm) {
                    NSString *wn = [NSString stringWithUTF8String:nm];
                    const char *u = wn.UTF8String;
                    if (u) {
                        strncpy(entry->weaponName, u, sizeof(entry->weaponName) - 1);
                        entry->weaponName[sizeof(entry->weaponName) - 1] = '\0';
                    }
                }
            }
        }
        const char *utf8 = name.UTF8String ?: "";
        strncpy(entry->name, utf8, sizeof(entry->name) - 1);
        entry->name[sizeof(entry->name) - 1] = '\0';

        drawCount++;
    }

    packet->count = drawCount;
    return YES;
}

@end
