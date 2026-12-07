#import <Foundation/Foundation.h>
#import "ESPDrawData.h"

BOOL blacks_hud_spawn(void);
void blacks_hud_publish(const ESPDrawPacket *packet);
void blacks_hud_stop(void);
void blacks_hud_log_status(void);
int  blacks_hud_child_main(int argc, char *argv[]);
