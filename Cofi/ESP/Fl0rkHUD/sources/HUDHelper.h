//
//  HUDHelper.h
//  TrollSpeed
//

#import <Foundation/Foundation.h>

// Donor makefile passed these as -D CFLAGS; define them here for xcodebuild.
#ifndef NOTIFY_DESTROY_HUD
#define NOTIFY_DESTROY_HUD "dev.metaware.external.hud.destroy"
#endif
#ifndef PID_PATH
#define PID_PATH @"/var/mobile/Library/Caches/dev.metaware.external.pid"
#endif

BOOL IsHUDEnabled(void);
void SetHUDEnabled(BOOL isEnabled);
