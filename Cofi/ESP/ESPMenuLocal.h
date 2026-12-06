//
//  ESPMenuLocal.h
//  BlackSword
//
//  fix18: local (in-BlackSword) ESP menu for iOS 15/16 — see ESPMenuLocal.m.
//

#import "ESPMenuOverlay.h"

BOOL esp_menu_local_should_use(void);
BOOL esp_menu_local_active(void);
ESPMenuOverlayState esp_menu_local_state(void);
int esp_menu_local_initialize(void);
void esp_menu_local_stop(void);
void esp_menu_local_show_panel(void);
void esp_menu_local_set_value(NSString *key, float value);
