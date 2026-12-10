#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import "../../../ESPDrawData.h"

struct ESPBox {
    CGFloat x;
    CGFloat y;
    CGFloat width;
    CGFloat height;
};

@interface ESP_View : UIView

- (instancetype)initWithFrame:(CGRect)frame;
- (void)setBoxes:(NSArray<NSValue *> *)boxes;
- (void)updateBoxes;
- (void)update_data;
@end

#ifdef __cplusplus
extern "C" {
#endif
/* Child-side accessor: pointer to the shared ESPDrawPacket published by the
 * main BlackSword process, or NULL when the shared region is not attached yet.
 * Defined in ESPDrawOverlay.m. */
const ESPDrawPacket *esp_draw_overlay_child_packet(void);
#ifdef __cplusplus
}
#endif
