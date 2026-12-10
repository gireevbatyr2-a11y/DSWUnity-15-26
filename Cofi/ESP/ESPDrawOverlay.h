#ifndef ESPDrawOverlay_h
#define ESPDrawOverlay_h

#import <Foundation/Foundation.h>
#import <CoreGraphics/CoreGraphics.h>
#import "ESPDrawData.h"

#ifdef __cplusplus
extern "C" {
#endif

typedef NS_ENUM(NSInteger, ESPDrawOverlayState) {
    ESPDrawOverlayStateIdle = 0,
    ESPDrawOverlayStateInitializing,
    ESPDrawOverlayStateRunning,
    ESPDrawOverlayStateStopping,
};

ESPDrawOverlayState esp_draw_overlay_state(void);
int esp_draw_overlay_initialize_in_session(void);
void esp_draw_overlay_stop_in_session(void);
void esp_draw_overlay_unregister_springboard(void);
void esp_draw_overlay_update_packet(const ESPDrawPacket *packet);
/** No-op; retained for ABI. Drawing is driven by esp_draw_overlay_update_packet. */
void esp_draw_overlay_tick(void);
void esp_draw_overlay_get_screen_size(float *widthOut, float *heightOut);

/* Separate root HUD process (over-game overlay, donor architecture):
 * the main app publishes the ESPDrawPacket to a shared mmap file and spawns
 * itself with "-hud" (root/persona 99). The -hud process runs as a SpringBoard
 * plugin (HUDMainWindow) and renders the shared packet over any app. */
int  hud_shared_publish(const ESPDrawPacket *packet);
void hud_spawn_process(void);
int  hud_process_main(int argc, char **argv);
int  hud_shared_read_child_stage(void);
int  esp_draw_overlay_host_inprocess(void);
int  hud_shared_read_host_result(void);
unsigned int hud_shared_read_host_cid(void);
void hud_shared_publish_draw(int calls, int count, int sublayers, int hidden, int alphaX100, int w, int h);
void hud_shared_read_draw(int *calls, int *count, int *sublayers, int *hidden, int *alphaX100, int *w, int *h);
const ESPDrawPacket *esp_draw_overlay_child_packet(void);

#ifdef __cplusplus
}
#endif

#endif /* ESPDrawOverlay_h */
