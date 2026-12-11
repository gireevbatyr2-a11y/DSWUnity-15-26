#import "HIDVirtualTouch.h"
#include <CoreFoundation/CoreFoundation.h>
#include <IOKit/IOKitLib.h>
#include <math.h>
#include <os/log.h>

// Private HID user-client entry points (weak-linked; IOKit framework is
// already an allowed exception in our entitlements per fix10).
typedef struct __IOHIDUserDevice *IOHIDUserDeviceRef;
extern IOHIDUserDeviceRef IOHIDUserDeviceCreate(CFAllocatorRef allocator,
                                                CFDictionaryRef properties);
extern IOReturn IOHIDUserDeviceHandleReport(IOHIDUserDeviceRef device,
                                            uint8_t *report,
                                            CFIndex reportLength);

@implementation HIDVirtualTouch {
    IOHIDUserDeviceRef _device;
    BOOL _activeContacts[128];
    uint64_t _reportCount;
    uint64_t _reportErrors;
}

+ (instancetype)shared {
    static HIDVirtualTouch *inst;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        inst = [[self alloc] init];
    });
    return inst;
}

- (instancetype)init {
    if ((self = [super init])) {
        _device = NULL;
        _reportCount = 0;
        _reportErrors = 0;
    }
    return self;
}

- (BOOL)ensureDevice {
    if (_device) return YES;
    if (@available(iOS 15.0, *)) {
    } else {
        return NO;
    }

    // Report descriptor must match the 7-byte report in -sendReport:
    // Digitizer/TouchScreen -> Finger collection with tip switch, in range,
    // contact id, X/Y logical 0..32767 (donor descriptor verbatim).
    static const uint8_t descriptor[] = {
        0x05, 0x0D,                    // Usage Page (Digitizers)
        0x09, 0x04,                    // Usage (Touch Screen)
        0xA1, 0x01,                    // Collection (Application)
        0x85, 0x01,                    //   Report ID (1)
        0x09, 0x22,                    //   Usage (Finger)
        0xA1, 0x00,                    //   Collection (Physical)
        0x09, 0x42,                    //     Tip Switch
        0x09, 0x32,                    //     In Range
        0x15, 0x00, 0x25, 0x01,
        0x75, 0x01, 0x95, 0x02, 0x81, 0x02,
        0x75, 0x06, 0x95, 0x01, 0x81, 0x03,
        0x09, 0x51,                    //     Contact Identifier (0..127)
        0x25, 0x7F, 0x75, 0x08, 0x95, 0x01, 0x81, 0x02,
        0x05, 0x01,                    //     Generic Desktop
        0x09, 0x30, 0x09, 0x31,        //     X, Y
        0x16, 0x00, 0x00, 0x26, 0xFF, 0x7F,
        0x75, 0x10, 0x95, 0x02, 0x81, 0x02,
        0xC0,
        0xC0
    };
    CFDataRef desc = CFDataCreate(kCFAllocatorDefault, descriptor,
                                  sizeof(descriptor));
    if (!desc) return NO;

    int32_t usagePage = 0x0D, usage = 0x04;
    int32_t vendorID = 1452, productID = 34305;
    int32_t transducerType = 3;   // finger
    int32_t eventMask = 0x2F;
    int32_t idleTimeoutMs = 0;
    int32_t maxInput = 7, maxOutput = 0, maxFeature = 1;

    NSNumber *nUsagePage = @(usagePage), *nUsage = @(usage);
    NSNumber *nVendor = @(vendorID), *nProduct = @(productID);
    NSNumber *nTrans = @(transducerType), *nEventMask = @(eventMask);
    NSNumber *nIdle = @(idleTimeoutMs);
    NSNumber *nMaxIn = @(maxInput), *nMaxOut = @(maxOutput), *nMaxFeat = @(maxFeature);

    NSDictionary *props = @{
        @"ReportDescriptor" : [NSData dataWithData:(__bridge NSData *)desc],
        @"PrimaryUsagePage" : nUsagePage,
        @"PrimaryUsage" : nUsage,
        @"VendorID" : nVendor,
        @"ProductID" : nProduct,
        @"Built-In" : @NO,
        @"DisplayIntegrated" : @YES,
        @"DigitizerTransducerType" : nTrans,
        @"EventMask" : nEventMask,
        @"IdleTimeout" : nIdle,
        @"MaxInputReportSize" : nMaxIn,
        @"MaxOutputReportSize" : nMaxOut,
        @"MaxFeatureReportSize" : nMaxFeat,
        @"Product" : @"Touch",
        @"Manufacturer" : @"Apple",
        @"Transport" : @"",
    };

    IOHIDUserDeviceRef dev =
        IOHIDUserDeviceCreate(kCFAllocatorDefault, (__bridge CFDictionaryRef)props);
    CFRelease(desc);
    if (!dev) {
        os_log_error(OS_LOG_DEFAULT, "[HIDSnap] IOHIDUserDeviceCreate failed");
        return NO;
    }
    _device = dev;
    os_log(OS_LOG_DEFAULT, "[HIDSnap] virtual digitizer created");
    return YES;
}

- (void)sendReport:(BOOL)touching contactID:(int)contactID x:(float)x y:(float)y {
    if (!touching && !_activeContacts[contactID & 0x7F]) {
        return;  // duplicate lift already delivered
    }
    if (!_device && ![self ensureDevice]) {
        ++_reportErrors;
        return;
    }
    if (x < 0) x = 0;
    if (x > 1) x = 1;
    if (y < 0) y = 0;
    if (y > 1) y = 1;

    uint16_t xi = (uint16_t)lrintf(x * 32767.0f);
    uint16_t yi = (uint16_t)lrintf(y * 32767.0f);

    uint8_t report[7] = {0};
    report[0] = 0x01;                       // Report ID
    report[1] = touching ? 0x03 : 0x00;     // TipSwitch | InRange
    report[2] = (uint8_t)(contactID & 0x7F);
    report[3] = (uint8_t)(xi & 0xFF);
    report[4] = (uint8_t)((xi >> 8) & 0xFF);
    report[5] = (uint8_t)(yi & 0xFF);
    report[6] = (uint8_t)((yi >> 8) & 0xFF);

    IOReturn ret = IOHIDUserDeviceHandleReport(_device, report, sizeof(report));
    if (ret != kIOReturnSuccess) {
        ++_reportErrors;
        os_log_error(OS_LOG_DEFAULT, "[HIDSnap] report failed: 0x%08x", ret);
        return;
    }
    ++_reportCount;
    _activeContacts[contactID & 0x7F] = touching;
}

- (void)touchDown:(int)contactID x:(float)x y:(float)y {
    [self sendReport:YES contactID:contactID x:x y:y];
}

- (void)touchMove:(int)contactID x:(float)x y:(float)y {
    [self sendReport:YES contactID:contactID x:x y:y];
}

- (void)touchUp:(int)contactID x:(float)x y:(float)y {
    [self sendReport:NO contactID:contactID x:x y:y];
}

- (BOOL)deviceReady {
    return _device != NULL;
}

- (uint64_t)reportCount {
    return _reportCount;
}

- (uint64_t)reportErrors {
    return _reportErrors;
}

@end
