#ifndef HID_VIRTUAL_TOUCH_H
#define HID_VIRTUAL_TOUCH_H

#import <Foundation/Foundation.h>

/// Virtual multi-touch digitizer built on IOHIDUserDevice (donor:
/// suifeng1220-smobaKFD-tipa/HID/LFVirtualDigitizer.mm). Reports enter the
/// OS HID pipeline exactly like a physical finger — the game cannot tell
/// them apart from a real touch, so the aim input-event correlation the
/// client anticheat relies on stays satisfied without touching game memory.
@interface HIDVirtualTouch : NSObject

+ (instancetype)shared;

/// Device creation succeeded (YES once IOHIDUserDeviceCreate returned a
/// device). Safe to call repeatedly.
- (BOOL)ensureDevice;

/// Move a contact to (x,y) in normalized screen units [0..1]. A report with
/// tipSwitch=0 ends the contact; one with tipSwitch|inRange starts it.
- (void)touchDown:(int)contactID x:(float)x y:(float)y;
- (void)touchMove:(int)contactID x:(float)x y:(float)y;
- (void)touchUp:(int)contactID x:(float)x y:(float)y;

/// Diagnostics for the settings screen ("HID snap: device=ok reports=N").
@property (nonatomic, readonly) BOOL deviceReady;
@property (nonatomic, readonly) uint64_t reportCount;
@property (nonatomic, readonly) uint64_t reportErrors;

@end

#endif /* HID_VIRTUAL_TOUCH_H */
