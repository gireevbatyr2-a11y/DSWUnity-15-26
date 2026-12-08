#ifndef ESP_FRAME_BUILDER_H
#define ESP_FRAME_BUILDER_H

#import <Foundation/Foundation.h>
#import "../ESP/ESPDrawData.h"

/// Feeds the packet-based ESPDrawOverlay. Each tick this builder collects a
/// snapshot from the game, calibrates a camera projection, and fills an
/// ESPDrawPacket ready for the SpringBoard-hosted overlay to render.
@interface ESPFrameBuilder : NSObject

/// Builds one draw packet for the given canvas dimensions. Returns NO when
/// the snapshot or camera projection isn't ready yet — callers should treat a
/// NO result as "keep last packet" instead of clearing the overlay.
- (BOOL)buildDrawPacket:(ESPDrawPacket *)packet
             screenWidth:(float)screenWidth
            screenHeight:(float)screenHeight;

/// Fills a valid packet that carries only the aim FOV ring. Used while the
/// roster is unavailable so the overlay still shows something over the game.
- (void)fillOverlayOnlyPacket:(ESPDrawPacket *)packet;

/// Drops any transient state (projection lock, coalesced pose smoothing).
- (void)reset;

/// Last roster size seen by buildDrawPacket (0 while waiting for a match).
#ifdef __cplusplus
extern "C"
#endif
int esp_last_roster_enemy_count(void);

@end

#endif /* ESP_FRAME_BUILDER_H */
