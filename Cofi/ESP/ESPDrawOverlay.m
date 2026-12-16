#import "ESPDrawOverlay.h"
#import "ESPDrawData.h"
#import "../Core/UnityMath.h"
#import "../TaskRop/RemoteCall.h"
#import "../LogTextView.h"
#import <CoreText/CoreText.h>
#import "WeaponIconFontData.h"


#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <os/lock.h>
#import <notify.h>
#include <pthread.h>

extern bool gBlackSwordIOSBelow17;

static UIFont *weapon_icon_font(void) {
    static UIFont *f = nil;
    static BOOL tried = NO;
    if (tried) return f;
    tried = YES;
    CGDataProviderRef dp = CGDataProviderCreateWithData(NULL, weapon_icon_font_ttf,
                                                        sizeof(weapon_icon_font_ttf), NULL);
    if (!dp) return nil;
    CGFontRef cg = CGFontCreateWithDataProvider(dp);
    if (!cg) { CGDataProviderRelease(dp); return nil; }
    CFErrorRef err = NULL;
    CTFontManagerRegisterGraphicsFont(cg, &err);
    CTFontRef ct = CTFontCreateWithGraphicsFont(cg, 20.0, NULL, NULL);
    if (ct) {
        CFStringRef ps = CTFontCopyPostScriptName(ct);
        if (ps) { f = [UIFont fontWithName:(__bridge NSString *)ps size:20.0]; CFRelease(ps); }
        CFRelease(ct);
    }
    CGFontRelease(cg);
    CGDataProviderRelease(dp);
    return f;
}

#pragma mark - HUDMainWindow Subclass

@interface HUDMainWindow : UIWindow
- (unsigned int)_contextId;
- (BOOL)_ignoresHitTest;
@end

@implementation HUDMainWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
- (BOOL)_ignoresHitTest { return YES; }
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    (void)point;
    (void)event;
    return nil;
}
@end

static UIBezierPath *esp_corner_box_path(CGRect box);
static CGRect esp_info_rect(UnityScreenRect rect);

#pragma mark - Lightweight drawRect ESP view (donor: ffesp.mm / Overlay.m)

// Defined with the overlay lifecycle state further down; declared here so the
// draw view can refuse to paint while the secure-mode guard is suspended.
static BOOL esp_draw_overlay_is_suspended(void);

// One UIView, one CoreGraphics pass — replaces the per-player CAShapeLayer x4 +
// UILabel x2 (hundreds of layers) that caused the render lag. Everything (box,
// traceline, UMA bones, health, name, distance, FOV, aim line, counter) is drawn
// in a single drawRect driven by setNeedsDisplay on each packet update.
@interface ESPDrawView : UIView {
@public
    ESPDrawPacket _packet;         // last applied snapshot (drawRect reads this)
    ESPDrawPacket _pendingPacket;  // newest snapshot from the data thread
    BOOL _hasPacket;
    BOOL _pendingHasData;
    uint64_t _pendingGen;
    uint64_t _appliedGen;
    CADisplayLink *_displayLink;
    pthread_mutex_t _pktMtx;
}
- (void)setPacketPtr:(const ESPDrawPacket *)p;
- (void)invalidate;
@end

@implementation ESPDrawView

- (instancetype)initWithFrame:(CGRect)frame {
    self = [super initWithFrame:frame];
    if (self) {
        pthread_mutex_init(&_pktMtx, NULL);
        _displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(displayTick:)];
        [_displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}

- (void)invalidate {
    [_displayLink invalidate];
    _displayLink = nil;
    pthread_mutex_destroy(&_pktMtx);
}

// DarkLQ scheme: the data thread only publishes a pending snapshot; a 60 Hz
// CADisplayLink swaps the latest one into the draw buffer. Decouples render
// cadence from data-collection jitter (smoother, no stutter).
- (void)setPacketPtr:(const ESPDrawPacket *)p {
    pthread_mutex_lock(&_pktMtx);
    if (p) { _pendingPacket = *p; _pendingHasData = YES; }
    else { _pendingHasData = NO; }
    _pendingGen++;
    pthread_mutex_unlock(&_pktMtx);
}

- (void)displayTick:(CADisplayLink *)link {
    (void)link;
    BOOL changed = NO;
    pthread_mutex_lock(&_pktMtx);
    if (_pendingGen != _appliedGen) {
        _packet = _pendingPacket;
        _hasPacket = _pendingHasData;
        _appliedGen = _pendingGen;
        changed = YES;
    }
    pthread_mutex_unlock(&_pktMtx);
    if (changed) [self setNeedsDisplay];
}

- (void)drawRect:(CGRect)rect {
    if (esp_draw_overlay_is_suspended()) return;
    if (!_hasPacket || _packet.magic != ESP_DRAW_MAGIC) return;
    const ESPDrawPacket *p = &_packet;
    CGFloat W = self.bounds.size.width, H = self.bounds.size.height;

    if (p->showFov && isfinite(p->fovRadius) && p->fovRadius > 0.0f) {
        [[UIColor colorWithRed:0.4 green:0.9 blue:0.75 alpha:1.0] setStroke];
        UIBezierPath *c = [UIBezierPath bezierPathWithArcCenter:CGPointMake(W*0.5, H*0.5)
                                                         radius:p->fovRadius
                                                     startAngle:0 endAngle:M_PI*2 clockwise:YES];
        c.lineWidth = 1.0; [c stroke];
    }
    if (p->aimHasTarget && isfinite(p->aimTargetPoint.x) && isfinite(p->aimTargetPoint.y)) {
        [[UIColor colorWithRed:0.4 green:0.9 blue:0.75 alpha:0.9] setStroke];
        UIBezierPath *l = [UIBezierPath bezierPath];
        [l moveToPoint:CGPointMake(W*0.5, H*0.5)];
        [l addLineToPoint:p->aimTargetPoint];
        l.lineWidth = 0.8; [l stroke];
    }

    static const uint8_t edges[][2] = {
        {0,1},{1,2},{2,3},{3,4},{1,5},{5,6},{6,7},{7,8},{1,9},{9,10},
        {10,11},{11,12},{4,13},{13,14},{14,15},{15,16},{4,17},{17,18},{18,19},{19,20},
    };
    CGPoint lineOrigin = CGPointMake(W*0.5f, 35.0f);

    // Hoisted out of the per-player loop: one style + two attribute dicts per
    // frame instead of N*2 (kills the per-frame allocation churn / jetsam risk).
    NSMutableParagraphStyle *centerPS = [NSMutableParagraphStyle new];
    centerPS.alignment = NSTextAlignmentCenter;
    NSDictionary *nameAttrs = @{ NSFontAttributeName: [UIFont boldSystemFontOfSize:11.0],
                                 NSForegroundColorAttributeName: [UIColor whiteColor],
                                 NSParagraphStyleAttributeName: centerPS };
    NSDictionary *distAttrs = @{ NSFontAttributeName: [UIFont boldSystemFontOfSize:10.0],
                                 NSForegroundColorAttributeName: [UIColor whiteColor],
                                 NSParagraphStyleAttributeName: centerPS };

    for (uint32_t i = 0; i < p->count && i < ESP_MAX_DRAW_PLAYERS; i++) {
        const ESPPlayerDrawEntry *e = &p->players[i];
        if (!e->valid || !e->isVisible) continue;
        CGRect box = e->box;
        if (box.size.width < 1.0 || box.size.height < 1.0) continue;

        UnityPlayerInfoLayout layout;
        if (!unity_math_info_layout(box.origin.x, box.origin.y, box.size.width,
                                    box.size.height, e->currentHP, e->maximumHP, &layout))
            continue;
        uint32_t info = unity_math_info_visibility(p->showHealth != 0, p->showNames != 0);

        if (p->showLines) {
            [[UIColor whiteColor] setStroke];
            UIBezierPath *ln = [UIBezierPath bezierPath];
            [ln moveToPoint:lineOrigin];
            [ln addLineToPoint:CGPointMake(CGRectGetMidX(box),
                CGRectGetMinY(box) - unity_math_line_end_offset(p->showHealth != 0, p->showNames != 0))];
            ln.lineWidth = 0.5; [ln stroke];
        }
        if (p->showBoxes) {
            [[UIColor whiteColor] setStroke];
            UIBezierPath *bp = esp_corner_box_path(box);
            bp.lineWidth = 0.5; [bp stroke];
        }
        if (e->hasBones) {
            [[UIColor whiteColor] setStroke];
            UIBezierPath *bpath = [UIBezierPath bezierPath];
            for (size_t k = 0; k < sizeof(edges)/sizeof(edges[0]); k++) {
                uint8_t a = edges[k][0], b = edges[k][1];
                if (!e->umaBoneValid[a] || !e->umaBoneValid[b]) continue;
                CGPoint pa = e->umaBones[a], pb = e->umaBones[b];
                if (!isfinite(pa.x)||!isfinite(pa.y)||!isfinite(pb.x)||!isfinite(pb.y)) continue;
                [bpath moveToPoint:pa];
                [bpath addLineToPoint:pb];
            }
            bpath.lineWidth = 0.7; [bpath stroke];
        }
        if ((info & 0x1000000) != 0) {
            [[UIColor whiteColor] setFill];
            UIBezierPath *t = [UIBezierPath bezierPath];
            [t moveToPoint:CGPointMake(layout.triangle[0].x, layout.triangle[0].y)];
            [t addLineToPoint:CGPointMake(layout.triangle[1].x, layout.triangle[1].y)];
            [t addLineToPoint:CGPointMake(layout.triangle[2].x, layout.triangle[2].y)];
            [t closePath];
            [t fill];
        }
        if ((info & 0x100) != 0) {
            CGFloat hpRatio = layout.healthFill.width / 75.0;
            CGRect bg = esp_info_rect(layout.healthFill);
            bg.size.width = 75.0;
            [[UIColor colorWithRed:0.4 green:0.0 blue:0.0 alpha:0.8] setFill];
            UIRectFill(bg);
            UIColor *hc = hpRatio > 0.5 ? [UIColor colorWithRed:0 green:0.9 blue:0.2 alpha:1]
                         : hpRatio > 0.25 ? [UIColor colorWithRed:1 green:0.7 blue:0 alpha:1]
                         : [UIColor colorWithRed:1 green:0.15 blue:0.15 alpha:1];
            [hc setFill];
            UIRectFill(esp_info_rect(layout.healthFill));
        }
        if ((info & 1) != 0) {
            [[UIColor colorWithWhite:0.0 alpha:0.5] setFill];
            UIRectFill(esp_info_rect(layout.nameBackground));
            size_t n = 0; while (n < sizeof(e->name) && e->name[n]) n++;
            if (n > 0) {
                NSString *nm = [[NSString alloc] initWithBytes:e->name length:n encoding:NSUTF8StringEncoding];
                if (nm) {
                    [nm drawInRect:esp_info_rect(layout.name) withAttributes:nameAttrs];
                }
            }
        }
        {
            size_t wn = 0; while (wn < sizeof(e->weaponName) && e->weaponName[wn]) wn++;
            NSString *wnameStr = (wn > 0) ? [[NSString alloc] initWithBytes:e->weaponName length:wn encoding:NSUTF8StringEncoding] : nil;
            if (e->weaponGlyph > 0 || wnameStr.length > 0) {
                CGRect wr = esp_info_rect(layout.weapon);
                UIFont *gf = weapon_icon_font() ?: [UIFont systemFontOfSize:11.0];
                NSDictionary *gAttrs = @{ NSFontAttributeName: gf, NSForegroundColorAttributeName: [UIColor whiteColor] };
                NSDictionary *nAttrs = @{ NSFontAttributeName: [UIFont boldSystemFontOfSize:10.0], NSForegroundColorAttributeName: [UIColor whiteColor] };
                NSString *g = (e->weaponGlyph > 0) ? [NSString stringWithFormat:@"%C", (unichar)e->weaponGlyph] : nil;
                CGFloat gw = g ? [g sizeWithAttributes:gAttrs].width : 0.0;
                CGFloat nw = wnameStr ? [wnameStr sizeWithAttributes:nAttrs].width : 0.0;
                CGFloat gap = (g && wnameStr) ? 3.0 : 0.0;
                CGFloat total = gw + gap + nw;
                CGFloat sx = wr.origin.x + (wr.size.width - total) * 0.5;
                CGFloat cy = wr.origin.y + (wr.size.height - 14.0) * 0.5;
                if (g) { [g drawAtPoint:CGPointMake(sx, cy) withAttributes:gAttrs]; sx += gw + gap; }
                if (wnameStr) { [wnameStr drawAtPoint:CGPointMake(sx, cy) withAttributes:nAttrs]; }
            }
        }
        if (p->showDistance && isfinite(e->distanceMeters) && e->distanceMeters >= 0) {
            NSString *d = [NSString stringWithFormat:@"[%dM]", (int)e->distanceMeters];
            [d drawInRect:esp_info_rect(layout.distance) withAttributes:distAttrs];
        }
    }
    if (p->showPlayerCount) {
        NSString *c = [NSString stringWithFormat:@"%u", p->count];
        NSDictionary *ca = @{ NSFontAttributeName: [UIFont boldSystemFontOfSize:24.0],
                              NSForegroundColorAttributeName: [UIColor colorWithRed:1 green:0.15 blue:0.15 alpha:1] };
        CGSize cs = [c sizeWithAttributes:ca];
        [c drawAtPoint:CGPointMake((W-cs.width)*0.5, 22.0) withAttributes:ca];
    }
}

@end

static ESPDrawView *gDrawView = nil;

#pragma mark - Player slot views

typedef struct {
    CAShapeLayer *boxLayer;
    CAShapeLayer *lineLayer;
    CAShapeLayer *boneLayer;
    CAShapeLayer *infoTriangle;
    UIView *hpBg;
    UIView *hpFill;
    UIView *nameBg;
    UILabel *nameLabel;
    UILabel *distLabel;
    BOOL allocated;
} ESPPlayerSlotView;

// Screen-fixed aim overlay layers. They live on gDrawRoot (never per-slot)
// and are driven purely by the packet's aim bundle.
static CAShapeLayer *gFovLayer = nil;
static CAShapeLayer *gAimLineLayer = nil;

#pragma mark - State

typedef struct {
    ESPDrawOverlayState drawState;
    HUDMainWindow *overlayWindow;
    UIViewController *overlayController;
    UIView *drawRoot;
    ESPPlayerSlotView playerSlots[ESP_MAX_DRAW_PLAYERS];
    UILabel *countLabel;
    double screenWidth;
    double screenHeight;
    id fbsOrientationObserver;
    id deviceOrientationObserver;
    os_unfair_lock packetLock;
    ESPDrawPacket pendingPacket;
    BOOL packetDeliveryScheduled;
    uint64_t orientationUpdateGeneration;
    CGFloat lockedLandscapeAngle;
    BOOL hasLockedLandscapeAngle;
} ESPOverlayContext;

static uint64_t gOverlayHostInst = 0;
static uint32_t gOverlayContextId = 0;

static ESPOverlayContext gOverlay = {
    .drawState = ESPDrawOverlayStateIdle,
    .screenWidth = 852.0,
    .screenHeight = 393.0,
    .packetLock = OS_UNFAIR_LOCK_INIT,
    .lockedLandscapeAngle = -M_PI_2
};

// Transitional aliases keep the existing, verified rendering code readable
// while making ownership explicit in one context object.
#define gDrawState gOverlay.drawState
#define gOverlayWindow gOverlay.overlayWindow
#define gOverlayController gOverlay.overlayController
#define gDrawRoot gOverlay.drawRoot
#define gPlayerSlots gOverlay.playerSlots
#define gCountLabel gOverlay.countLabel
#define gDrawScreenWidth gOverlay.screenWidth
#define gDrawScreenHeight gOverlay.screenHeight
#define gFBSOrientationObserver gOverlay.fbsOrientationObserver
#define gDeviceOrientationObserver gOverlay.deviceOrientationObserver
#define gPacketLock gOverlay.packetLock
#define gPendingPacket gOverlay.pendingPacket
#define gPacketDeliveryScheduled gOverlay.packetDeliveryScheduled
#define gOrientationUpdateGeneration gOverlay.orientationUpdateGeneration
#define gLockedLandscapeAngle gOverlay.lockedLandscapeAngle
#define gHasLockedLandscapeAngle gOverlay.hasLockedLandscapeAngle

static BOOL gHUDLandscapeWindow = NO;

// Donor (Fl0rk External_ESP_Free_Fire) HUDLandscapeContainerViewController:
// the hosted window's root VC must force landscape + autorotate. With a plain
// UIViewController the window is laid out portrait and never composites.
@interface BlackSwordHUDLandscapeVC : UIViewController
@end
@implementation BlackSwordHUDLandscapeVC
- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = [UIColor clearColor];
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskLandscape; }
- (BOOL)shouldAutorotate { return YES; }
- (UIInterfaceOrientation)preferredInterfaceOrientationForPresentation { return UIInterfaceOrientationLandscapeRight; }
@end

static NSInteger esp_draw_overlay_active_interface_orientation(void) {
    SEL selector = sel_registerName("activeInterfaceOrientation");
    if (!gFBSOrientationObserver || ![gFBSOrientationObserver respondsToSelector:selector]) return 0;
    return ((NSInteger (*)(id, SEL))objc_msgSend)(gFBSOrientationObserver, selector);
}

static CGFloat esp_draw_overlay_angle_for_interface_orientation(NSInteger orientation,
                                                                 CGFloat fallback) {
    // Match kf_orientAngle: 3 => +pi/2, 4 => -pi/2, 2 => pi.
    if (orientation == 3) return M_PI_2;
    if (orientation == 4) return -M_PI_2;
    if (orientation == 2) return M_PI;
    return fallback;
}

static CGFloat esp_draw_overlay_angle_for_device_orientation(UIDeviceOrientation orientation,
                                                              CGFloat fallback) {
    // Physical landscape orientation → clockwise / counter-clockwise / 180.
    if (orientation == UIDeviceOrientationLandscapeLeft) return M_PI_2;
    if (orientation == UIDeviceOrientationLandscapeRight) return -M_PI_2;
    if (orientation == UIDeviceOrientationPortraitUpsideDown) return M_PI;
    return fallback;
}

static BOOL esp_draw_overlay_device_is_flat(UIDeviceOrientation orientation) {
    return orientation == UIDeviceOrientationFaceUp
        || orientation == UIDeviceOrientationFaceDown
        || orientation == UIDeviceOrientationUnknown;
}

static UIBezierPath *esp_corner_box_path(CGRect box) {
    float cornerLen = fminf(box.size.width, box.size.height) * 0.25f;
    if (cornerLen < 4.0f) cornerLen = 4.0f;
    float x0 = box.origin.x, y0 = box.origin.y;
    float x1 = x0 + box.size.width, y1 = y0 + box.size.height;
    UIBezierPath *path = [UIBezierPath bezierPath];
    [path moveToPoint:CGPointMake(x0, y0 + cornerLen)];
    [path addLineToPoint:CGPointMake(x0, y0)];
    [path addLineToPoint:CGPointMake(x0 + cornerLen, y0)];
    [path moveToPoint:CGPointMake(x1 - cornerLen, y0)];
    [path addLineToPoint:CGPointMake(x1, y0)];
    [path addLineToPoint:CGPointMake(x1, y0 + cornerLen)];
    [path moveToPoint:CGPointMake(x1, y1 - cornerLen)];
    [path addLineToPoint:CGPointMake(x1, y1)];
    [path addLineToPoint:CGPointMake(x1 - cornerLen, y1)];
    [path moveToPoint:CGPointMake(x0 + cornerLen, y1)];
    [path addLineToPoint:CGPointMake(x0, y1)];
    [path addLineToPoint:CGPointMake(x0, y1 - cornerLen)];
    return path;
}

static void esp_draw_overlay_ensure_player_slot(NSUInteger index, UIView *parent) {
    if (index >= ESP_MAX_DRAW_PLAYERS) return;
    ESPPlayerSlotView *slot = &gPlayerSlots[index];
    if (slot->allocated) return;

    slot->lineLayer = [CAShapeLayer layer];
    slot->lineLayer.fillColor = nil;
    slot->lineLayer.strokeColor = [UIColor whiteColor].CGColor;
    slot->lineLayer.lineWidth = 0.5f;
    slot->lineLayer.actions = @{@"path": [NSNull null], @"hidden": [NSNull null]};
    slot->lineLayer.hidden = YES;
    [parent.layer addSublayer:slot->lineLayer];

    slot->boxLayer = [CAShapeLayer layer];
    slot->boxLayer.fillColor = nil;
    slot->boxLayer.strokeColor = [UIColor whiteColor].CGColor;
    slot->boxLayer.lineWidth = 0.5f;
    slot->boxLayer.actions = @{@"path": [NSNull null], @"hidden": [NSNull null]};
    slot->boxLayer.hidden = YES;
    [parent.layer addSublayer:slot->boxLayer];

    slot->boneLayer = [CAShapeLayer layer];
    slot->boneLayer.fillColor = nil;
    slot->boneLayer.strokeColor = [UIColor whiteColor].CGColor;
    slot->boneLayer.lineWidth = 0.7f;
    slot->boneLayer.actions = @{@"path": [NSNull null], @"hidden": [NSNull null]};
    slot->boneLayer.hidden = YES;
    [parent.layer addSublayer:slot->boneLayer];

    slot->infoTriangle = [CAShapeLayer layer];
    slot->infoTriangle.fillColor = [UIColor whiteColor].CGColor;
    slot->infoTriangle.actions = @{@"path": [NSNull null], @"hidden": [NSNull null]};
    slot->infoTriangle.hidden = YES;
    [parent.layer addSublayer:slot->infoTriangle];

    slot->hpBg = [[UIView alloc] initWithFrame:CGRectZero];
    slot->hpBg.backgroundColor = [UIColor colorWithRed:0.4 green:0.0 blue:0.0 alpha:0.8];
    slot->hpBg.hidden = YES;
    [parent addSubview:slot->hpBg];

    slot->hpFill = [[UIView alloc] initWithFrame:CGRectZero];
    slot->hpFill.hidden = YES;
    [parent addSubview:slot->hpFill];

    slot->nameBg = [[UIView alloc] initWithFrame:CGRectZero];
    slot->nameBg.backgroundColor = [UIColor colorWithWhite:0.0 alpha:0.5];
    slot->nameBg.hidden = YES;
    [parent addSubview:slot->nameBg];

    slot->nameLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    slot->nameLabel.font = [UIFont boldSystemFontOfSize:11.0f];
    slot->nameLabel.textColor = [UIColor whiteColor];
    slot->nameLabel.textAlignment = NSTextAlignmentCenter;
    slot->nameLabel.hidden = YES;
    [parent addSubview:slot->nameLabel];

    slot->distLabel = [[UILabel alloc] initWithFrame:CGRectZero];
    slot->distLabel.font = [UIFont boldSystemFontOfSize:10.0f];
    slot->distLabel.textColor = [UIColor whiteColor];
    slot->distLabel.textAlignment = NSTextAlignmentCenter;
    slot->distLabel.hidden = YES;
    [parent addSubview:slot->distLabel];

    slot->allocated = YES;
}

static void esp_draw_overlay_hide_player_slot(ESPPlayerSlotView *slot) {
    if (!slot || !slot->allocated) return;
    slot->boxLayer.hidden = YES;
    slot->lineLayer.hidden = YES;
    slot->boneLayer.hidden = YES;
    slot->infoTriangle.hidden = YES;
    slot->hpBg.hidden = YES;
    slot->hpFill.hidden = YES;
    slot->nameBg.hidden = YES;
    slot->nameLabel.hidden = YES;
    slot->distLabel.hidden = YES;
}

static void esp_draw_overlay_destroy_slots(void) {
    for (NSUInteger i = 0; i < ESP_MAX_DRAW_PLAYERS; i++) {
        ESPPlayerSlotView *slot = &gPlayerSlots[i];
        if (!slot->allocated) continue;
        [slot->boxLayer removeFromSuperlayer];
        [slot->lineLayer removeFromSuperlayer];
        [slot->boneLayer removeFromSuperlayer];
        [slot->infoTriangle removeFromSuperlayer];
        [slot->hpBg removeFromSuperview];
        [slot->hpFill removeFromSuperview];
        [slot->nameBg removeFromSuperview];
        [slot->nameLabel removeFromSuperview];
        [slot->distLabel removeFromSuperview];
        slot->boxLayer = nil;
        slot->lineLayer = nil;
        slot->boneLayer = nil;
        slot->infoTriangle = nil;
        slot->hpBg = nil;
        slot->hpFill = nil;
        slot->nameBg = nil;
        slot->nameLabel = nil;
        slot->distLabel = nil;
        slot->allocated = NO;
    }
    [gCountLabel removeFromSuperview];
    gCountLabel = nil;
    [gFovLayer removeFromSuperlayer];
    gFovLayer = nil;
    [gAimLineLayer removeFromSuperlayer];
    gAimLineLayer = nil;
    [gDrawView invalidate];
    gDrawView = nil;
    [gDrawRoot removeFromSuperview];
    gDrawRoot = nil;
}

static void esp_draw_overlay_update_orientation(void) {
    if (!gOverlayWindow || !gOverlayController || gDrawState != ESPDrawOverlayStateRunning) return;

    UIDeviceOrientation devOrient = [UIDevice currentDevice].orientation;
    CGFloat currentAngle = atan2(gOverlayController.view.transform.b,
                                 gOverlayController.view.transform.a);
    CGFloat angle = currentAngle;
    NSInteger interfaceOrient = esp_draw_overlay_active_interface_orientation();

    if (esp_draw_overlay_device_is_flat(devOrient)) {
        // FaceUp/Down thrash made FBS flip 3↔4 (±π/2). Keep last stable landscape.
        if (gHasLockedLandscapeAngle) {
            angle = gLockedLandscapeAngle;
        } else {
            angle = esp_draw_overlay_angle_for_interface_orientation(interfaceOrient, currentAngle);
            if (fabs(angle) < 0.01 && fabs(fabs(angle) - M_PI) > 0.01) {
                angle = -M_PI_2;
            }
            gLockedLandscapeAngle = angle;
            gHasLockedLandscapeAngle = YES;
        }
    } else if (devOrient == UIDeviceOrientationLandscapeLeft ||
               devOrient == UIDeviceOrientationLandscapeRight ||
               devOrient == UIDeviceOrientationPortraitUpsideDown) {
        // fix26: the device's physical orientation is the only trustworthy
        // source here. The interface-orientation override reads the APP's
        // FBSOrientationObserver, which freezes at the last foreground value
        // once BlackSword is backgrounded; overriding a good device angle
        // with that stale value flips the canvas 180 degrees against the
        // game (BUG-064: boxes/lines drawn displaced and stretched during
        // rotation). The game is landscape-locked, so only a physical
        // landscape reading is allowed to change the angle.
        angle = esp_draw_overlay_angle_for_device_orientation(devOrient, currentAngle);
        gLockedLandscapeAngle = angle;
        gHasLockedLandscapeAngle = YES;
    } else {
        // Portrait / portrait-upside-down: the landscape-locked game keeps
        // its interface, so keep the last landscape lock instead of trusting
        // the stale app interface orientation.
        if (!gHasLockedLandscapeAngle) {
            angle = esp_draw_overlay_angle_for_interface_orientation(interfaceOrient, currentAngle);
            if (fabs(angle) < 0.01 && fabs(fabs(angle) - M_PI) > 0.01) {
                angle = -M_PI_2;
            }
            gLockedLandscapeAngle = angle;
            gHasLockedLandscapeAngle = YES;
        } else {
            angle = gLockedLandscapeAngle;
        }
    }

    CGRect screenBounds = [UIScreen mainScreen].bounds;
    double portraitW = fmin(screenBounds.size.width, screenBounds.size.height);
    double portraitH = fmax(screenBounds.size.width, screenBounds.size.height);
    double landscapeW = portraitH;
    double landscapeH = portraitW;

    gDrawScreenWidth = landscapeW;
    gDrawScreenHeight = landscapeH;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];

    if (gHUDLandscapeWindow) {
        // Donor HUDMainApplicationDelegate: a LANDSCAPE window matching the
        // landscape game, rotated to the portrait screen. A portrait window with
        // a rotated VC view is not composited by SBSAccessibilityWindowHosting.
        double maxDim = fmax(screenBounds.size.width, screenBounds.size.height);
        double minDim = fmin(screenBounds.size.width, screenBounds.size.height);
        gOverlayWindow.transform = CGAffineTransformIdentity;
        gOverlayWindow.frame = CGRectMake(0, 0, maxDim, minDim);
        gOverlayWindow.center = CGPointMake(screenBounds.size.width * 0.5,
                                            screenBounds.size.height * 0.5);
        UIView *ov = gOverlayController.view;
        ov.bounds = CGRectMake(0, 0, maxDim, minDim);
        ov.layer.anchorPoint = CGPointMake(0.5f, 0.5f);
        ov.layer.position = CGPointMake(maxDim * 0.5f, minDim * 0.5f);
        ov.transform = CGAffineTransformIdentity;
        if (gDrawRoot) gDrawRoot.frame = ov.bounds;
        gOverlayWindow.transform = CGAffineTransformMakeRotation(-M_PI_2);
    } else {
        // iOS <17: landscape window rotated by the LIVE `angle` (fix105 hard-coded
        // -90°, so rotating the device 180° left the overlay upside-down and it
        // never followed to the other landscape side). View stays identity.
        double maxDim = landscapeW;
        double minDim = landscapeH;
        gOverlayWindow.transform = CGAffineTransformIdentity;
        gOverlayWindow.frame = CGRectMake(0, 0, maxDim, minDim);
        gOverlayWindow.center = CGPointMake(portraitW * 0.5, portraitH * 0.5);
        SEL setOrientSel = NSSelectorFromString(@"_setInterfaceOrientation:");
        if ([gOverlayWindow respondsToSelector:setOrientSel]) {
            NSMethodSignature *sig = [gOverlayWindow methodSignatureForSelector:setOrientSel];
            if (sig) {
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                [inv setSelector:setOrientSel];
                [inv setTarget:gOverlayWindow];
                NSInteger orientVal = (angle >= 0)
                    ? (NSInteger)UIInterfaceOrientationLandscapeLeft
                    : (NSInteger)UIInterfaceOrientationLandscapeRight;
                [inv setArgument:&orientVal atIndex:2];
                [inv invoke];
            }
        }
        UIView *overlayView = gOverlayController.view;
        overlayView.bounds = CGRectMake(0, 0, maxDim, minDim);
        overlayView.layer.anchorPoint = CGPointMake(0.5f, 0.5f);
        overlayView.layer.position = CGPointMake(maxDim * 0.5f, minDim * 0.5f);
        overlayView.transform = CGAffineTransformIdentity;
        if (gDrawRoot) gDrawRoot.frame = overlayView.bounds;
        gOverlayWindow.transform = CGAffineTransformMakeRotation(angle);
    }

    [CATransaction commit];
}

static void esp_draw_overlay_schedule_orientation_update(void) {
    uint64_t generation = ++gOrientationUpdateGeneration;
    // fix26: the old 1.2 s debounce left the canvas in the previous
    // orientation long enough for the projected lines to visibly stretch
    // across every rotation frame (BUG-061 device report).
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.3 * NSEC_PER_SEC)),
                   dispatch_get_main_queue(), ^{
        if (generation == gOrientationUpdateGeneration) {
            esp_draw_overlay_update_orientation();
        }
    });
}

// fix26: per-packet drift check. The device-orientation notification is
// missed whenever the app is briefly suspended, and a SpringBoard-hosted
// context may then keep the stale canvas rotation for a whole rotation
// gesture. Once per second this compares the applied canvas angle against
// the physical device orientation and re-applies it on drift.
static void esp_draw_overlay_check_orientation_drift(void) {
    // Called only from the main-thread render path, so plain statics suffice.
    static uint64_t sLastCheckMs = 0;
    uint64_t now = (uint64_t)([[NSProcessInfo processInfo]
        systemUptime] * 1000.0);
    if (now - sLastCheckMs < 1000) return;
    sLastCheckMs = now;
    UIDeviceOrientation devOrient = [UIDevice currentDevice].orientation;
    if (esp_draw_overlay_device_is_flat(devOrient)) return;
    CGFloat expected = esp_draw_overlay_angle_for_device_orientation(
        devOrient, 0.0f);
    NSInteger interfaceOrient = esp_draw_overlay_active_interface_orientation();
    CGFloat interfaceAngle = esp_draw_overlay_angle_for_interface_orientation(
        interfaceOrient, expected);
    expected = interfaceAngle;
    CGFloat applied = atan2(gOverlayController.view.transform.b,
                            gOverlayController.view.transform.a);
    CGFloat delta = fabs(applied - expected);
    if (delta > M_PI) delta = (CGFloat)fabs(delta - 2.0 * M_PI);
    if (delta < 0.05) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        esp_draw_overlay_update_orientation();
    });
}

typedef union {
    double d;
    uint64_t u;
} DoubleBits;

static uint64_t double_to_bits(double v) {
    DoubleBits db;
    db.d = v;
    return db.u;
}

#pragma mark - Public Getters

ESPDrawOverlayState esp_draw_overlay_state(void) {
    return gDrawState;
}

void esp_draw_overlay_get_screen_size(float *widthOut, float *heightOut) {
    if (widthOut) *widthOut = (float)gDrawScreenWidth;
    if (heightOut) *heightOut = (float)gDrawScreenHeight;
}

#pragma mark - Overlay Lifecycle

// Secure-mode guard. FrontBoard kills a process that draws into a non-secure
// context while the device is locked ("insecure drawing while in secure mode",
// SIGKILL with no callback). That kill is expensive: an armed PAC gadget
// thread left in SpringBoard faults at its fake return address with nobody
// listening (SpringBoard SIGBUS), and the corrupted socket filter is freed
// without parking (kernel panic). So the overlay hides the moment the device
// locks or the screen blanks, and comes back on unlock.
static BOOL gOverlaySuspended = NO;
static BOOL gOverlayLockObserversInstalled = NO;

static BOOL esp_draw_overlay_is_suspended(void) {
    return gOverlaySuspended;
}

static void esp_draw_overlay_apply_suspended(BOOL suspended) {
    if (gOverlaySuspended == suspended) return;
    gOverlaySuspended = suspended;
    if (!gOverlayWindow) return;
    if (suspended) {
        gOverlayWindow.hidden = YES;
        // Hiding alone is not enough: a window that is still attached to a
        // connected scene can be composited for one more frame, and FrontBoard
        // SIGKILLs the process for "insecure drawing while in secure mode"
        // (isUILocked:1, ProcessVisibility: Background). Detach it from the
        // scene so the render server has nothing to commit.
        gOverlayWindow.windowScene = nil;
    } else {
        if (!gOverlayWindow.windowScene) {
            for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                if ([sc isKindOfClass:[UIWindowScene class]] &&
                    sc.activationState == UISceneActivationStateForegroundActive) {
                    gOverlayWindow.windowScene = (UIWindowScene *)sc;
                    break;
                }
            }
        }
        gOverlayWindow.hidden = NO;
        [gOverlayWindow makeKeyAndVisible];
    }
    log_user("[ESPOverlay] %s (secure-mode guard)\n", suspended ? "suspended" : "resumed");
}

static void esp_draw_overlay_install_lock_observers(void) {
    if (gOverlayLockObserversInstalled) return;
    gOverlayLockObserversInstalled = YES;

    NSNotificationCenter *nc = [NSNotificationCenter defaultCenter];
    [nc addObserverForName:UIApplicationProtectedDataWillBecomeUnavailableNotification
                    object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        esp_draw_overlay_apply_suspended(YES);
    }];
    [nc addObserverForName:UIApplicationProtectedDataDidBecomeAvailableNotification
                    object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        if ([UIApplication sharedApplication].applicationState == UIApplicationStateActive) {
            esp_draw_overlay_apply_suspended(NO);
        }
    }];
    // Backgrounding is the other half of the FrontBoard kill: the app can keep
    // a non-occluded scene while suspended, and the next lock then renders it
    // under secure mode. Detach on background, reattach on foreground.
    [nc addObserverForName:UIApplicationDidEnterBackgroundNotification
                    object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        esp_draw_overlay_apply_suspended(YES);
    }];
    [nc addObserverForName:UIApplicationWillEnterForegroundNotification
                    object:nil queue:[NSOperationQueue mainQueue]
                usingBlock:^(NSNotification *note) {
        (void)note;
        if ([UIApplication sharedApplication].protectedDataAvailable) {
            esp_draw_overlay_apply_suspended(NO);
        }
    }];

    static int lockToken = 0, blankToken = 0, unlockToken = 0;
    notify_register_dispatch("com.apple.springboard.lockcomplete", &lockToken,
                             dispatch_get_main_queue(), ^(int token) {
        (void)token;
        esp_draw_overlay_apply_suspended(YES);
    });
    notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &blankToken,
                             dispatch_get_main_queue(), ^(int token) {
        uint64_t blanked = 0;
        notify_get_state(token, &blanked);
        esp_draw_overlay_apply_suspended(blanked != 0);
    });
    notify_register_dispatch("com.apple.springboard.lockstate", &unlockToken,
                             dispatch_get_main_queue(), ^(int token) {
        uint64_t locked = 1;
        notify_get_state(token, &locked);
        if (locked == 0) esp_draw_overlay_apply_suspended(NO);
    });

    if (![UIApplication sharedApplication].protectedDataAvailable) {
        gOverlaySuspended = YES;
        if (gOverlayWindow) gOverlayWindow.hidden = YES;
    }
}

int esp_draw_overlay_initialize_in_session(void) {
    if (gDrawState == ESPDrawOverlayStateRunning && gOverlayWindow)
        return 0;


    // fix8: the local HUDMainWindow renders fine on its own when BlackSword is the
    // foreground app; the SpringBoard remote channel only upgrades it to a
    // system-hosted overlay. On 15/16 the channel may be unavailable (the
    // 18.4+-era dummy-thread hijack is not proven there), which must not
    // abort the whole activation — proceed and register with SB opportunistically.
    if (!remote_call_has_local_state() || !remote_call_current_success()) {
        log_user("[ESPOverlay] SpringBoard channel unavailable — running local overlay only\n");
    }

    gDrawState = ESPDrawOverlayStateInitializing;
    esp_draw_overlay_install_lock_observers();

    CGRect screenBounds = [UIScreen mainScreen].bounds;
    double portraitW = fmin(screenBounds.size.width, screenBounds.size.height);
    double portraitH = fmax(screenBounds.size.width, screenBounds.size.height);
    double landscapeW = portraitH;
    double landscapeH = portraitW;

    gDrawScreenWidth = landscapeW;
    gDrawScreenHeight = landscapeH;

    __block unsigned int contextId = 0;

    void (^setupBlock)(void) = ^{
        if (!gOverlayWindow) {
            // HINTS §1 / PLAN A2: a plain initWithFrame: window is scene-less on
            // 16.x — registerWindowWithContextID: accepts it (ret=0) but the
            // server never composites it. Prefer the private UIScreen main-window
            // factory (Lum1na/valorant-tipa) that yields a server-attached window.
            UIScreen *hudScreen = [UIScreen mainScreen];
            SEL createMain = NSSelectorFromString(@"_createMainWindow");
            if ([hudScreen respondsToSelector:createMain]) {
                id created = ((id (*)(id, SEL))objc_msgSend)(hudScreen, createMain);
                if ([created isKindOfClass:[UIWindow class]]) {
                    gOverlayWindow = (HUDMainWindow *)created;
                    log_user("[ESPOverlay] window via _createMainWindow\n");
                }
            }
            if (!gOverlayWindow) {
                gOverlayWindow = [[HUDMainWindow alloc] initWithFrame:CGRectMake(0, 0, portraitW, portraitH)];
                log_user("[ESPOverlay] window via initWithFrame (fallback)\n");
            }
            gOverlayWindow.backgroundColor = [UIColor clearColor];
            gOverlayWindow.userInteractionEnabled = NO;
            gOverlayWindow.windowLevel = 10000010.0;
            gOverlayWindow.transform = CGAffineTransformIdentity;
            gOverlayWindow.layer.masksToBounds = NO;

            gOverlayController = [[BlackSwordHUDLandscapeVC alloc] init];
            UIView *overlayView = gOverlayController.view;
            overlayView.backgroundColor = [UIColor clearColor];
            overlayView.userInteractionEnabled = NO;
            overlayView.bounds = CGRectMake(0, 0, landscapeW, landscapeH);
            overlayView.layer.anchorPoint = CGPointMake(0.5f, 0.5f);
            overlayView.layer.position = CGPointMake(portraitW * 0.5f, portraitH * 0.5f);

            Class observerClass = objc_getClass("FBSOrientationObserver");
            if (observerClass) {
                gFBSOrientationObserver = ((id (*)(id, SEL))objc_msgSend)(
                    ((id (*)(id, SEL))objc_msgSend)(observerClass, sel_registerName("alloc")),
                    sel_registerName("init"));
                SEL setHandler = sel_registerName("setHandler:");
                if (gFBSOrientationObserver && [gFBSOrientationObserver respondsToSelector:setHandler]) {
                    void (^handler)(id) = ^(id update) {
                        (void)update;
                        dispatch_async(dispatch_get_main_queue(), ^{
                            esp_draw_overlay_schedule_orientation_update();
                        });
                    };
                    ((void (*)(id, SEL, id))objc_msgSend)(gFBSOrientationObserver, setHandler, handler);
                }
            }

            UIDeviceOrientation deviceOrient = [UIDevice currentDevice].orientation;
            NSInteger interfaceOrient = esp_draw_overlay_active_interface_orientation();
            CGFloat initialAngle = esp_draw_overlay_angle_for_device_orientation(deviceOrient, -M_PI_2);
            initialAngle = esp_draw_overlay_angle_for_interface_orientation(interfaceOrient, initialAngle);
            if (esp_draw_overlay_device_is_flat(deviceOrient)) {
                initialAngle = -M_PI_2;
            }
            gLockedLandscapeAngle = initialAngle;
            gHasLockedLandscapeAngle = YES;
            overlayView.transform = CGAffineTransformMakeRotation(initialAngle);
            gOverlayWindow.rootViewController = gOverlayController;

            // Single lightweight drawRect view (donor: ffesp.mm / Overlay.m).
            gDrawView = [[ESPDrawView alloc] initWithFrame:overlayView.bounds];
            gDrawView.backgroundColor = [UIColor clearColor];
            gDrawView.userInteractionEnabled = NO;
            gDrawView.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
            gDrawRoot = gDrawView;
            [overlayView addSubview:gDrawView];

            gCountLabel = [[UILabel alloc] initWithFrame:CGRectZero];
            gCountLabel.font = [UIFont boldSystemFontOfSize:24.0f];
            gCountLabel.textColor = [UIColor colorWithRed:1.0 green:0.15 blue:0.15 alpha:1.0];
            gCountLabel.textAlignment = NSTextAlignmentCenter;
            gCountLabel.hidden = YES;
            [gDrawRoot addSubview:gCountLabel];

            // Aim FOV circle — VIP mint styling (thin, antialiased, lowest z).
            gFovLayer = [CAShapeLayer layer];
            gFovLayer.strokeColor = [UIColor colorWithRed:0.4f green:0.9f blue:0.75f alpha:1.0f].CGColor;
            gFovLayer.fillColor = [UIColor clearColor].CGColor;
            gFovLayer.lineWidth = 1.0f;
            gFovLayer.lineJoin = kCALineJoinRound;
            gFovLayer.lineCap = kCALineCapRound;
            gFovLayer.contentsScale = UIScreen.mainScreen.scale * 2.0f;
            gFovLayer.allowsEdgeAntialiasing = YES;
            gFovLayer.zPosition = 0.0f;
            gFovLayer.hidden = YES;
            gFovLayer.actions = @{ @"path": [NSNull null], @"hidden": [NSNull null] };
            [gDrawRoot.layer addSublayer:gFovLayer];

            // Aim lock line: crosshair -> locked target (VIP mint).
            gAimLineLayer = [CAShapeLayer layer];
            gAimLineLayer.strokeColor = [UIColor colorWithRed:0.4f green:0.9f blue:0.75f alpha:0.9f].CGColor;
            gAimLineLayer.fillColor = nil;
            gAimLineLayer.lineWidth = 0.8f;
            gAimLineLayer.lineCap = kCALineCapRound;
            gAimLineLayer.contentsScale = UIScreen.mainScreen.scale;
            gAimLineLayer.allowsEdgeAntialiasing = YES;
            gAimLineLayer.zPosition = 1.0f;
            gAimLineLayer.hidden = YES;
            gAimLineLayer.actions = @{ @"path": [NSNull null], @"hidden": [NSNull null] };
            [gDrawRoot.layer addSublayer:gAimLineLayer];

            if (gHUDLandscapeWindow) {
                double maxDim = fmax(screenBounds.size.width, screenBounds.size.height);
                double minDim = fmin(screenBounds.size.width, screenBounds.size.height);
                gOverlayWindow.transform = CGAffineTransformIdentity;
                gOverlayWindow.frame = CGRectMake(0, 0, maxDim, minDim);
                gOverlayWindow.center = CGPointMake(screenBounds.size.width * 0.5,
                                                    screenBounds.size.height * 0.5);
                // Donor (Fl0rk): force the window's interface orientation to
                // landscape before rotating it, otherwise the hosted window is
                // treated as portrait and never composites over the game.
                SEL setOrientSel = NSSelectorFromString(@"_setInterfaceOrientation:");
                if ([gOverlayWindow respondsToSelector:setOrientSel]) {
                    NSMethodSignature *sig = [gOverlayWindow methodSignatureForSelector:setOrientSel];
                    if (sig) {
                        NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                        [inv setSelector:setOrientSel];
                        [inv setTarget:gOverlayWindow];
                        NSInteger orientVal = (NSInteger)UIInterfaceOrientationLandscapeRight;
                        [inv setArgument:&orientVal atIndex:2];
                        [inv invoke];
                    }
                }
                overlayView.bounds = CGRectMake(0, 0, maxDim, minDim);
                overlayView.layer.position = CGPointMake(maxDim * 0.5f, minDim * 0.5f);
                overlayView.transform = CGAffineTransformIdentity;
                if (gDrawRoot) gDrawRoot.frame = overlayView.bounds;
                gOverlayWindow.transform = CGAffineTransformMakeRotation(-M_PI_2);
            }
            if (gOverlaySuspended) {
                gOverlayWindow.hidden = YES;
            } else {
                gOverlayWindow.hidden = NO;
                // Donor HUDMainWindow recipe: the window must be made key+visible
                // (not just hidden=NO) before SBSAccessibilityWindowHostingController
                // will composite it over other apps.
                [gOverlayWindow makeKeyAndVisible];
            }

            log_user("[ESPOverlay] setup interface=%ld device=%ld angle=%.3f screen=(%.0fx%.0f) window=(%.0fx%.0f) canvas=(%.0fx%.0f) uiview=1\n",
                     (long)interfaceOrient, (long)deviceOrient, initialAngle,
                     screenBounds.size.width, screenBounds.size.height,
                     portraitW, portraitH, landscapeW, landscapeH);

            if (!gDeviceOrientationObserver) {
                [[UIDevice currentDevice] beginGeneratingDeviceOrientationNotifications];
                gDeviceOrientationObserver = [[NSNotificationCenter defaultCenter]
                    addObserverForName:UIDeviceOrientationDidChangeNotification
                                object:nil
                                 queue:[NSOperationQueue mainQueue]
                            usingBlock:^(NSNotification * _Nonnull note) {
                    (void)note;
                    esp_draw_overlay_schedule_orientation_update();
                }];
            }

            if ([gOverlayWindow respondsToSelector:@selector(_contextId)]) {
                contextId = [gOverlayWindow _contextId];
            }
        } else if (gOverlayWindow && [gOverlayWindow respondsToSelector:@selector(_contextId)]) {
            contextId = [gOverlayWindow _contextId];
        }
    };

    if ([NSThread isMainThread]) {
        setupBlock();
    } else {
        dispatch_sync(dispatch_get_main_queue(), setupBlock);
    }

    if (contextId > 0) {
        uint64_t trojan = remote_call_trojan_mem();
        if (trojan) {
            remote_writeStr(trojan, "SBSAccessibilityWindowHostingController");
            uint64_t hostCls = do_remote_call_stable(200, "objc_getClass", trojan, 0, 0, 0, 0, 0, 0, 0);

            remote_writeStr(trojan, "alloc");
            uint64_t selAlloc = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

            remote_writeStr(trojan, "init");
            uint64_t selInit = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

            uint64_t hostInst = 0;
            if (hostCls && selAlloc && selInit) {
                hostInst = do_remote_call_stable(200, "objc_msgSend", hostCls, selAlloc, 0, 0, 0, 0, 0, 0);
                if (hostInst) {
                    hostInst = do_remote_call_stable(200, "objc_msgSend", hostInst, selInit, 0, 0, 0, 0, 0, 0);
                }
            }

            log_user("[ESPOverlay] contextId=%u hostCls=0x%llx hostInst=0x%llx\n", contextId, hostCls, hostInst);
            gOverlayHostInst = hostInst;
            gOverlayContextId = contextId;
            if (hostInst) {
                remote_writeStr(trojan, "registerWindowWithContextID:atLevel:");
                uint64_t selRegister = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

                remote_writeStr(trojan, "methodSignatureForSelector:");
                uint64_t selMethodSig = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

                uint64_t sig = do_remote_call_stable(200, "objc_msgSend", hostInst, selMethodSig, selRegister, 0, 0, 0, 0, 0);

                remote_writeStr(trojan, "NSInvocation");
                uint64_t invCls = do_remote_call_stable(200, "objc_getClass", trojan, 0, 0, 0, 0, 0, 0, 0);

                remote_writeStr(trojan, "invocationWithMethodSignature:");
                uint64_t selInvWithSig = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

                uint64_t inv = 0;
                if (invCls && selInvWithSig && sig) {
                    inv = do_remote_call_stable(200, "objc_msgSend", invCls, selInvWithSig, sig, 0, 0, 0, 0, 0);
                }

                if (inv) {
                    remote_writeStr(trojan, "setTarget:");
                    uint64_t selSetTarget = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    do_remote_call_stable(200, "objc_msgSend", inv, selSetTarget, hostInst, 0, 0, 0, 0, 0);

                    remote_writeStr(trojan, "setSelector:");
                    uint64_t selSetSelector = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    do_remote_call_stable(200, "objc_msgSend", inv, selSetSelector, selRegister, 0, 0, 0, 0, 0);

                    uint32_t cid = contextId;
                    double lvl = 10000010.0;
                    uint64_t argsBuffer = trojan + 256;
                    remote_write(argsBuffer, &cid, sizeof(uint32_t));
                    remote_write(argsBuffer + 8, &lvl, sizeof(double));

                    remote_writeStr(trojan, "setArgument:atIndex:");
                    uint64_t selSetArg = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    do_remote_call_stable(200, "objc_msgSend", inv, selSetArg, argsBuffer, 2, 0, 0, 0, 0);
                    do_remote_call_stable(200, "objc_msgSend", inv, selSetArg, argsBuffer + 8, 3, 0, 0, 0, 0);

                    remote_writeStr(trojan, "invoke");
                    uint64_t selInvoke = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    do_remote_call_stable(200, "objc_msgSend", inv, selInvoke, 0, 0, 0, 0, 0, 0);

                    log_user("[ESPOverlay] Registered context %u in SpringBoard via NSInvocation\n", contextId);
                } else if (selRegister) {
                    do_remote_call_stable(200, "objc_msgSend", hostInst, selRegister,
                        (uint64_t)contextId, double_to_bits(10000010.0), 0, 0, 0, 0);
                    log_user("[ESPOverlay] Registered context %u in SpringBoard (direct)\n", contextId);
                }
            } else if (!hostCls) {
                // iOS 26+: SBSAccessibilityWindowHostingController removed.
                // Attach CALayerHost to an EXISTING SpringBoard window's layer
                // to avoid creating a new UIWindow (which crashes on iOS 26).
                log_user("[ESPOverlay] SBSAccessibility missing, trying CALayerHost fallback...\n");

                // Get SpringBoard's existing key window
                remote_writeStr(trojan, "UIApplication");
                uint64_t appCls = do_remote_call_stable(200, "objc_getClass", trojan, 0, 0, 0, 0, 0, 0, 0);
                remote_writeStr(trojan, "sharedApplication");
                uint64_t selShared = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                uint64_t sbApp = do_remote_call_stable(200, "objc_msgSend", appCls, selShared, 0, 0, 0, 0, 0, 0);

                // Get windows from scene (iOS 26 compatible)
                remote_writeStr(trojan, "connectedScenes");
                uint64_t selScenes = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                uint64_t sbScenes = do_remote_call_stable(200, "objc_msgSend", sbApp, selScenes, 0, 0, 0, 0, 0, 0);

                remote_writeStr(trojan, "objectEnumerator");
                uint64_t selObjEnum = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                uint64_t sceneEnum = do_remote_call_stable(200, "objc_msgSend", sbScenes, selObjEnum, 0, 0, 0, 0, 0, 0);

                remote_writeStr(trojan, "nextObject");
                uint64_t selNextObj = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                uint64_t windowScene = do_remote_call_stable(200, "objc_msgSend", sceneEnum, selNextObj, 0, 0, 0, 0, 0, 0);

                // Get the scene's first window (SpringBoard always has at least one)
                uint64_t sbWin = 0;
                if (windowScene) {
                    remote_writeStr(trojan, "windows");
                    uint64_t selWins = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    uint64_t sceneWins = do_remote_call_stable(200, "objc_msgSend", windowScene, selWins, 0, 0, 0, 0, 0, 0);

                    remote_writeStr(trojan, "firstObject");
                    uint64_t selFirst = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    sbWin = do_remote_call_stable(200, "objc_msgSend", sceneWins, selFirst, 0, 0, 0, 0, 0, 0);
                }

                log_user("[ESPOverlay] sbApp=0x%llx scene=0x%llx existingWin=0x%llx\n", sbApp, windowScene, sbWin);

                if (sbWin) {
                    // Get the window's root layer
                    remote_writeStr(trojan, "layer");
                    uint64_t selLayer = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                    uint64_t winLayer = do_remote_call_stable(200, "objc_msgSend", sbWin, selLayer, 0, 0, 0, 0, 0, 0);

                    // Create CALayerHost (pure CoreAnimation, no UIKit)
                    remote_writeStr(trojan, "CALayerHost");
                    uint64_t lhCls = do_remote_call_stable(200, "objc_getClass", trojan, 0, 0, 0, 0, 0, 0, 0);

                    uint64_t layerHost = 0;
                    if (lhCls) {
                        remote_writeStr(trojan, "alloc");
                        uint64_t selAl2 = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                        layerHost = do_remote_call_stable(200, "objc_msgSend", lhCls, selAl2, 0, 0, 0, 0, 0, 0);

                        remote_writeStr(trojan, "init");
                        uint64_t selIn2 = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                        layerHost = do_remote_call_stable(200, "objc_msgSend", layerHost, selIn2, 0, 0, 0, 0, 0, 0);
                    }

                    log_user("[ESPOverlay] winLayer=0x%llx lhCls=0x%llx layerHost=0x%llx\n", winLayer, lhCls, layerHost);

                    if (layerHost && winLayer) {
                        // Set contextId — uint32 goes cleanly in integer register
                        remote_writeStr(trojan, "setContextId:");
                        uint64_t selSetCtxId = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                        do_remote_call_stable(200, "objc_msgSend", layerHost, selSetCtxId, (uint64_t)contextId, 0, 0, 0, 0, 0);

                        // Set bounds via NSInvocation to pass CGRect through ABI correctly
                        remote_writeStr(trojan, "setBounds:");
                        uint64_t selSetBounds = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

                        remote_writeStr(trojan, "methodSignatureForSelector:");
                        uint64_t selMSFS = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                        uint64_t boundsSig = do_remote_call_stable(200, "objc_msgSend", layerHost, selMSFS, selSetBounds, 0, 0, 0, 0, 0);

                        remote_writeStr(trojan, "NSInvocation");
                        uint64_t invCls2 = do_remote_call_stable(200, "objc_getClass", trojan, 0, 0, 0, 0, 0, 0, 0);
                        remote_writeStr(trojan, "invocationWithMethodSignature:");
                        uint64_t selInvWSig = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);

                        uint64_t boundsInv = 0;
                        if (invCls2 && boundsSig) {
                            boundsInv = do_remote_call_stable(200, "objc_msgSend", invCls2, selInvWSig, boundsSig, 0, 0, 0, 0, 0);
                        }

                        if (boundsInv) {
                            remote_writeStr(trojan, "setTarget:");
                            uint64_t selST2 = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                            do_remote_call_stable(200, "objc_msgSend", boundsInv, selST2, layerHost, 0, 0, 0, 0, 0);

                            remote_writeStr(trojan, "setSelector:");
                            uint64_t selSS2 = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                            do_remote_call_stable(200, "objc_msgSend", boundsInv, selSS2, selSetBounds, 0, 0, 0, 0, 0);

                            uint64_t rectBuf = trojan + 256;
                            double bx = 0, by = 0, bw = portraitW, bh = portraitH;
                            remote_write(rectBuf, &bx, sizeof(double));
                            remote_write(rectBuf + 8, &by, sizeof(double));
                            remote_write(rectBuf + 16, &bw, sizeof(double));
                            remote_write(rectBuf + 24, &bh, sizeof(double));

                            remote_writeStr(trojan, "setArgument:atIndex:");
                            uint64_t selSA2 = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                            do_remote_call_stable(200, "objc_msgSend", boundsInv, selSA2, rectBuf, 2, 0, 0, 0, 0);

                            remote_writeStr(trojan, "invoke");
                            uint64_t selInv2 = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                            do_remote_call_stable(200, "objc_msgSend", boundsInv, selInv2, 0, 0, 0, 0, 0, 0);

                            log_user("[ESPOverlay] CALayerHost bounds set %.0fx%.0f\n", portraitW, portraitH);
                        }

                        // High zPosition so overlay renders on top of everything
                        remote_writeStr(trojan, "setZPosition:");
                        uint64_t selSetZ = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                        do_remote_call_stable(200, "objc_msgSend", layerHost, selSetZ, double_to_bits(100000.0), 0, 0, 0, 0, 0);

                        // Add CALayerHost to the existing window's layer
                        remote_writeStr(trojan, "addSublayer:");
                        uint64_t selAddSub = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
                        do_remote_call_stable(200, "objc_msgSend", winLayer, selAddSub, layerHost, 0, 0, 0, 0, 0);

                        log_user("[ESPOverlay] CALayerHost hosted context %u on existing SB window\n", contextId);
                    } else {
                        log_user("[ESPOverlay] CALayerHost alloc failed (lhCls=0x%llx winLayer=0x%llx)\n", lhCls, winLayer);
                    }
                } else {
                    log_user("[ESPOverlay] No existing SpringBoard window found\n");
                }
            }
        }
    } else {
        log_user("[ESPOverlay] Warning: contextId is 0, remote hosting failed\n");
    }

    gDrawState = ESPDrawOverlayStateRunning;
    return 0;
}

void esp_draw_overlay_unregister_springboard(void) {
    if (!gOverlayHostInst || !gOverlayContextId) return;
    if (!remote_call_has_local_state() || !remote_call_current_success()) {
        gOverlayHostInst = 0;
        gOverlayContextId = 0;
        return;
    }
    uint64_t trojan = remote_call_trojan_mem();
    if (trojan) {
        remote_writeStr(trojan, "unregisterWindowWithContextID:");
        uint64_t sel = do_remote_call_stable(200, "sel_registerName", trojan, 0, 0, 0, 0, 0, 0, 0);
        if (sel) {
            do_remote_call_stable(200, "objc_msgSend", gOverlayHostInst, sel,
                                  (uint64_t)gOverlayContextId, 0, 0, 0, 0, 0);
            log_user("[ESPOverlay] unregistered context %u from SpringBoard\n", gOverlayContextId);
        }
    }
    gOverlayHostInst = 0;
    gOverlayContextId = 0;
    destroy_remote_call();
}

void esp_draw_overlay_stop_in_session(void) {
    esp_draw_overlay_unregister_springboard();
    gDrawState = ESPDrawOverlayStateStopping;
    ++gOrientationUpdateGeneration;
    void (^destroyBlock)(void) = ^{
        esp_draw_overlay_destroy_slots();
        if (gOverlayWindow) {
            gOverlayWindow.hidden = YES;
            gOverlayWindow.rootViewController = nil;
            gOverlayWindow = nil;
        }
        gOverlayController = nil;
        gHasLockedLandscapeAngle = NO;
        if (gDeviceOrientationObserver) {
            [[NSNotificationCenter defaultCenter] removeObserver:gDeviceOrientationObserver];
            gDeviceOrientationObserver = nil;
        }
        if (gFBSOrientationObserver) {
            SEL setHandler = sel_registerName("setHandler:");
            if ([gFBSOrientationObserver respondsToSelector:setHandler]) {
                ((void (*)(id, SEL, id))objc_msgSend)(gFBSOrientationObserver, setHandler, nil);
            }
            gFBSOrientationObserver = nil;
        }
        os_unfair_lock_lock(&gPacketLock);
        memset(&gPendingPacket, 0, sizeof(gPendingPacket));
        gPacketDeliveryScheduled = NO;
        os_unfair_lock_unlock(&gPacketLock);
        gDrawState = ESPDrawOverlayStateIdle;
    };

    // Teardown is synchronous so no provider/remote-call cleanup can race the
    // UIKit layer destruction. All layer removal happens before this returns.
    if ([NSThread isMainThread]) destroyBlock();
    else dispatch_sync(dispatch_get_main_queue(), destroyBlock);
}

#pragma mark - UIView Rendering

static CGRect esp_info_rect(UnityScreenRect rect) {
    return CGRectMake(rect.x, rect.y, rect.width, rect.height);
}

static void esp_draw_overlay_apply_line(ESPPlayerSlotView *slot,
                                        CGRect box,
                                        CGPoint origin,
                                        BOOL enabled,
                                        BOOL showHealth,
                                        BOOL showName) {
    if (!enabled) {
        slot->lineLayer.hidden = YES;
        slot->lineLayer.path = nil;
        return;
    }
    UIBezierPath *line = [UIBezierPath bezierPath];
    [line moveToPoint:origin];
    [line addLineToPoint:CGPointMake(CGRectGetMidX(box), CGRectGetMinY(box) -
        unity_math_line_end_offset(showHealth, showName))];
    slot->lineLayer.lineWidth = 0.5f;
    slot->lineLayer.path = line.CGPath;
    slot->lineLayer.hidden = NO;
}

static void esp_draw_overlay_apply_box(ESPPlayerSlotView *slot, CGRect box, BOOL enabled) {
    if (!enabled) {
        slot->boxLayer.hidden = YES;
        slot->boxLayer.path = nil;
        return;
    }
    slot->boxLayer.lineWidth = 0.5f;
    slot->boxLayer.path = esp_corner_box_path(box).CGPath;
    slot->boxLayer.hidden = NO;
}

static void esp_draw_overlay_apply_triangle(ESPPlayerSlotView *slot,
                                            const UnityPlayerInfoLayout *layout,
                                            BOOL enabled) {
    slot->infoTriangle.hidden = !enabled;
    if (!enabled) return;
    UIBezierPath *triangle = [UIBezierPath bezierPath];
    [triangle moveToPoint:CGPointMake(layout->triangle[0].x, layout->triangle[0].y)];
    [triangle addLineToPoint:CGPointMake(layout->triangle[1].x, layout->triangle[1].y)];
    [triangle addLineToPoint:CGPointMake(layout->triangle[2].x, layout->triangle[2].y)];
    [triangle closePath];
    slot->infoTriangle.path = triangle.CGPath;
}

static BOOL esp_draw_overlay_packet_header_is_valid(const ESPDrawPacket *packet);

static void esp_draw_overlay_apply_health(ESPPlayerSlotView *slot,
                                          const UnityPlayerInfoLayout *layout,
                                          BOOL enabled) {
    if (enabled) {
        CGFloat hpRatio = layout->healthFill.width / 75.0;
        CGRect bg = esp_info_rect(layout->healthFill);
        bg.size.width = 75.0;
        slot->hpBg.frame = bg;
        slot->hpFill.frame = esp_info_rect(layout->healthFill);
        slot->hpFill.backgroundColor = hpRatio > 0.5
            ? [UIColor colorWithRed:0 green:0.9 blue:0.2 alpha:1]
            : hpRatio > 0.25 ? [UIColor colorWithRed:1 green:0.7 blue:0 alpha:1]
            : [UIColor colorWithRed:1 green:0.15 blue:0.15 alpha:1];
    }
    slot->hpBg.hidden = !enabled;
    slot->hpFill.hidden = !enabled;
}

static void esp_draw_overlay_apply_name(ESPPlayerSlotView *slot,
                                        const ESPPlayerDrawEntry *player,
                                        const UnityPlayerInfoLayout *layout,
                                        BOOL enabled) {
    if (enabled) {
        size_t length = strnlen(player->name, sizeof(player->name));
        NSString *name = [[NSString alloc] initWithBytes:player->name length:length encoding:NSUTF8StringEncoding];
        slot->nameLabel.text = name ?: @"";
        slot->nameBg.frame = esp_info_rect(layout->nameBackground);
        slot->nameLabel.frame = esp_info_rect(layout->name);
        slot->nameLabel.adjustsFontSizeToFitWidth = YES;
        slot->nameLabel.minimumScaleFactor = 0.7;
    }
    slot->nameBg.hidden = !enabled;
    slot->nameLabel.hidden = !enabled;
}

static void esp_draw_overlay_apply_bones(ESPPlayerSlotView *slot,
                                         const ESPPlayerDrawEntry *player,
                                         BOOL enabled) {
    if (!enabled || !player->hasBones) {
        slot->boneLayer.hidden = YES;
        return;
    }

    static const uint8_t edges[][2] = {
        {0, 1}, {1, 2}, {2, 3}, {3, 4},
        {1, 5}, {5, 6}, {6, 7}, {7, 8},
        {1, 9}, {9, 10}, {10, 11}, {11, 12},
        {4, 13}, {13, 14}, {14, 15}, {15, 16},
        {4, 17}, {17, 18}, {18, 19}, {19, 20},
    };

    UIBezierPath *path = [UIBezierPath bezierPath];
    for (size_t i = 0; i < sizeof(edges) / sizeof(edges[0]); i++) {
        uint8_t a = edges[i][0];
        uint8_t b = edges[i][1];
        if (!player->umaBoneValid[a] || !player->umaBoneValid[b]) continue;
        CGPoint pa = player->umaBones[a];
        CGPoint pb = player->umaBones[b];
        if (!isfinite(pa.x) || !isfinite(pa.y) ||
            !isfinite(pb.x) || !isfinite(pb.y)) {
            continue;
        }
        [path moveToPoint:pa];
        [path addLineToPoint:pb];
    }

    BOOL empty = CGPathIsEmpty(path.CGPath);
    slot->boneLayer.path = empty ? nil : path.CGPath;
    slot->boneLayer.hidden = empty;
}

static void esp_draw_overlay_apply_distance(ESPPlayerSlotView *slot,
                                            const ESPPlayerDrawEntry *player,
                                            const UnityPlayerInfoLayout *layout,
                                            BOOL enabled) {
    BOOL showDistance = enabled && isfinite(player->distanceMeters) &&
        player->distanceMeters >= 0 && player->distanceMeters < INT_MAX;
    if (showDistance) {
        slot->distLabel.text = [NSString stringWithFormat:@"[%dM]", (int)player->distanceMeters];
        slot->distLabel.frame = esp_info_rect(layout->distance);
    }
    slot->distLabel.hidden = !showDistance;
}

// Called inside the packet's main-thread CATransaction. Slot identity remains
// the packet index, and layout validation precedes every geometry update.
static BOOL esp_draw_overlay_apply_player(uint32_t index,
                                          const ESPDrawPacket *packet,
                                          CGPoint lineOrigin) {
    const ESPPlayerDrawEntry *player = &packet->players[index];
    ESPPlayerSlotView *slot = &gPlayerSlots[index];
    if (!slot->allocated) esp_draw_overlay_ensure_player_slot(index, gDrawRoot);

    UnityPlayerInfoLayout layout;
    if (!player->valid || !player->isVisible || !unity_math_info_layout(
            player->box.origin.x, player->box.origin.y, player->box.size.width, player->box.size.height,
            player->currentHP, player->maximumHP, &layout)) {
        esp_draw_overlay_hide_player_slot(slot);
        return NO;
    }

    esp_draw_overlay_apply_line(slot, player->box, lineOrigin, packet->showLines != 0,
                                packet->showHealth != 0, packet->showNames != 0);
    esp_draw_overlay_apply_box(slot, player->box, packet->showBoxes != 0);
    esp_draw_overlay_apply_bones(slot, player, YES);

    // Fixed geometry verified against reference implementations.
    uint32_t info = unity_math_info_visibility(packet->showHealth != 0, packet->showNames != 0);
    esp_draw_overlay_apply_health(slot, &layout, (info & 0x100) != 0);
    esp_draw_overlay_apply_name(slot, player, &layout, (info & 1) != 0);
    esp_draw_overlay_apply_triangle(slot, &layout, (info & 0x1000000) != 0);
    esp_draw_overlay_apply_distance(slot, player, &layout, packet->showDistance != 0);
    return YES;
}

static void esp_draw_overlay_hide_slots_from(uint32_t firstIndex) {
    for (uint32_t i = firstIndex; i < ESP_MAX_DRAW_PLAYERS; i++) {
        esp_draw_overlay_hide_player_slot(&gPlayerSlots[i]);
    }
}

static void esp_draw_overlay_apply_counter(uint32_t visible, CGFloat width, BOOL enabled) {
    if (!gCountLabel) return;
    if (gDrawState != ESPDrawOverlayStateRunning) {
        gCountLabel.hidden = YES;
        return;
    }

    if (enabled && visible > 0) {
        gCountLabel.text = [NSString stringWithFormat:@"%u", visible];
    } else {
        gCountLabel.text = @"--";
    }
    [gCountLabel sizeToFit];
    CGSize textSize = gCountLabel.bounds.size;
    gCountLabel.frame = CGRectMake((width - textSize.width) * 0.5f, 22.0f, textSize.width, textSize.height);
    gCountLabel.hidden = NO;
}

// Aim overlay: FOV circle centred on the screen plus the crosshair lock
// line. Both are packet-driven so the SpringBoard side never touches prefs.
static void esp_draw_overlay_apply_aim_overlay(const ESPDrawPacket *packet,
                                               CGFloat width,
                                               CGFloat height,
                                               BOOL validPacket) {
    if (!gFovLayer || !gAimLineLayer) return;

    BOOL showFov = validPacket && packet->showFov != 0 &&
        isfinite(packet->fovRadius) && packet->fovRadius > 0.0f;
    if (showFov) {
        CGFloat radius = (CGFloat)packet->fovRadius;
        UIBezierPath *circle = [UIBezierPath
            bezierPathWithArcCenter:CGPointMake(width * 0.5f, height * 0.5f)
                             radius:radius
                         startAngle:0.0f endAngle:M_PI * 2.0f clockwise:YES];
        gFovLayer.path = circle.CGPath;
        gFovLayer.hidden = NO;
    } else {
        gFovLayer.path = nil;
        gFovLayer.hidden = YES;
    }

    BOOL showLine = validPacket && packet->aimHasTarget != 0;
    if (showLine) {
        CGPoint target = packet->aimTargetPoint;
        if (isfinite(target.x) && isfinite(target.y)) {
            UIBezierPath *line = [UIBezierPath bezierPath];
            [line moveToPoint:CGPointMake(width * 0.5f, height * 0.5f)];
            [line addLineToPoint:target];
            gAimLineLayer.path = line.CGPath;
            gAimLineLayer.hidden = NO;
        } else {
            gAimLineLayer.path = nil;
            gAimLineLayer.hidden = YES;
        }
    } else {
        gAimLineLayer.path = nil;
        gAimLineLayer.hidden = YES;
    }
}

static BOOL esp_draw_overlay_packet_header_is_valid(const ESPDrawPacket *packet);

static void esp_draw_overlay_render_packet_internal(const ESPDrawPacket *packet) {
    if (gDrawState != ESPDrawOverlayStateRunning || !gDrawView) return;
    if (!esp_draw_overlay_packet_header_is_valid(packet)) {
        [gDrawView setPacketPtr:NULL];
        return;
    }
    [gDrawView setPacketPtr:packet];
}

static BOOL esp_draw_overlay_packet_header_is_valid(const ESPDrawPacket *packet) {
    if (!packet || packet->magic != ESP_DRAW_MAGIC) return NO;
    if (packet->count > ESP_MAX_DRAW_PLAYERS) return NO;
    return YES;
}

static void esp_draw_overlay_drain_pending_packet(void) {
    ESPDrawPacket localPacket = {0};
    os_unfair_lock_lock(&gPacketLock);
    memcpy(&localPacket, &gPendingPacket, sizeof(localPacket));
    gPacketDeliveryScheduled = NO;
    os_unfair_lock_unlock(&gPacketLock);
    esp_draw_overlay_render_packet_internal(&localPacket);
}

static void esp_draw_overlay_enqueue_packet(const ESPDrawPacket *packet) {
    os_unfair_lock_lock(&gPacketLock);
    memcpy(&gPendingPacket, packet, sizeof(gPendingPacket));
    BOOL shouldSchedule = !gPacketDeliveryScheduled;
    gPacketDeliveryScheduled = YES;
    os_unfair_lock_unlock(&gPacketLock);
    if (!shouldSchedule) return;
    dispatch_async(dispatch_get_main_queue(), ^{
        esp_draw_overlay_drain_pending_packet();
    });
}

void esp_draw_overlay_update_packet(const ESPDrawPacket *packet) {
    if (!packet) return;
    // Secure mode: no draw at all while the device is locked or the screen is
    // blanked, otherwise FrontBoard SIGKILLs the app mid-session. On pre-17 the
    // overlay lives in the app's own scene, so a backgrounded app must not
    // paint either (17+ draws through the SpringBoard-hosted context instead).
    if (gOverlaySuspended) return;
    if (gBlackSwordIOSBelow17 &&
        [UIApplication sharedApplication].applicationState != UIApplicationStateActive) {
        return;
    }

    // Invalid headers are still forwarded to clear stale slots, but malformed
    // counts are rejected before they can reach the renderer's loop.
    if (packet->magic == ESP_DRAW_MAGIC && packet->count > ESP_MAX_DRAW_PLAYERS) {
        ESPDrawPacket empty = {0};
        packet = &empty;
    }

    if ([NSThread isMainThread]) {
        esp_draw_overlay_check_orientation_drift();
        esp_draw_overlay_render_packet_internal(packet);
    } else {
        esp_draw_overlay_enqueue_packet(packet);
    }
}

void esp_draw_overlay_tick(void) {
    // Intentionally empty: packets arrive from the 15Hz worker via update_packet.
    // Kept for ABI compatibility with older callers.
}

#pragma mark - Separate root HUD process (over-game overlay)

#import <sys/mman.h>
#import <sys/stat.h>
#import <spawn.h>
#import <dlfcn.h>
#import <mach-o/dyld.h>
#import <notify.h>
#import <fcntl.h>
#import <unistd.h>
#import <limits.h>

extern char **environ;

#define HUDPKT_PATH  "/var/mobile/.blacksword_hudpkt"
#define HUDPKT_MAGIC 0x48554450u  /* "HUDP" */

typedef struct {
    uint32_t magic;
    uint32_t seq;
    volatile int child_stage;   /* -hud child bootstrap progress, written by child */
    volatile int child_errno;
    volatile int host_result;   /* return of esp_draw_overlay_host_inprocess */
    volatile uint32_t host_cid; /* window context id */
    volatile int draw_calls;    /* child packet-timer draw invocations */
    volatile int last_count;    /* last packet count drawn */
    volatile int draw_sublayers;/* gDrawRoot.layer.sublayers.count */
    volatile int win_hidden;    /* overlay window hidden flag */
    volatile int win_alpha_x100;/* overlay window alpha * 100 */
    volatile int win_w;         /* overlay window frame width */
    volatile int win_h;         /* overlay window frame height */
    ESPDrawPacket packet;
} HUDPacketRegion;

static HUDPacketRegion *gHUDPkt = NULL;

int hud_shared_publish(const ESPDrawPacket *packet) {
    if (!packet) return -1;
    if (!gHUDPkt) {
        int fd = open(HUDPKT_PATH, O_RDWR | O_CREAT, 0644);
        if (fd < 0) return -1;
        if (ftruncate(fd, (off_t)sizeof(HUDPacketRegion)) != 0) { close(fd); return -1; }
        void *m = mmap(NULL, sizeof(HUDPacketRegion), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
        close(fd);
        if (m == MAP_FAILED) return -1;
        gHUDPkt = (HUDPacketRegion *)m;
        gHUDPkt->magic = HUDPKT_MAGIC;
    }
    memcpy(&gHUDPkt->packet, packet, sizeof(*packet));
    __sync_synchronize();
    gHUDPkt->seq++;
    return 0;
}

static bool hud_shared_attach(void) {
    if (gHUDPkt) return true;
    // O_RDWR so the -hud child can publish its bootstrap stage in the header.
    int fd = open(HUDPKT_PATH, O_RDWR);
    if (fd < 0) return false;
    void *m = mmap(NULL, sizeof(HUDPacketRegion), PROT_READ | PROT_WRITE, MAP_SHARED, fd, 0);
    close(fd);
    if (m == MAP_FAILED) return false;
    gHUDPkt = (HUDPacketRegion *)m;
    return (gHUDPkt->magic == HUDPKT_MAGIC);
}

void hud_shared_child_stage(int stage, int err) {
    if (!gHUDPkt) return;
    gHUDPkt->child_errno = err;
    __sync_synchronize();
    gHUDPkt->child_stage = stage;
}

int hud_shared_read_child_stage(void) {
    if (!gHUDPkt) return 0;
    return gHUDPkt->child_stage;
}

void hud_shared_set_host(int result, uint32_t cid) {
    if (!gHUDPkt) return;
    gHUDPkt->host_cid = cid;
    __sync_synchronize();
    gHUDPkt->host_result = result;
}

int hud_shared_read_host_result(void) {
    if (!gHUDPkt) return 0;
    return gHUDPkt->host_result;
}

uint32_t hud_shared_read_host_cid(void) {
    if (!gHUDPkt) return 0;
    return gHUDPkt->host_cid;
}

void hud_shared_publish_draw(int calls, int count, int sublayers,
                             int hidden, int alphaX100, int w, int h) {
    if (!gHUDPkt) return;
    gHUDPkt->draw_calls = calls;
    gHUDPkt->last_count = count;
    gHUDPkt->draw_sublayers = sublayers;
    gHUDPkt->win_hidden = hidden;
    gHUDPkt->win_alpha_x100 = alphaX100;
    gHUDPkt->win_w = w;
    gHUDPkt->win_h = h;
}

/* Parent-side snapshot of the child draw diagnostics. */
void hud_shared_read_draw(int *calls, int *count, int *sublayers,
                          int *hidden, int *alphaX100, int *w, int *h) {
    if (!gHUDPkt) { if (calls) *calls = 0; return; }
    if (calls) *calls = gHUDPkt->draw_calls;
    if (count) *count = gHUDPkt->last_count;
    if (sublayers) *sublayers = gHUDPkt->draw_sublayers;
    if (hidden) *hidden = gHUDPkt->win_hidden;
    if (alphaX100) *alphaX100 = gHUDPkt->win_alpha_x100;
    if (w) *w = gHUDPkt->win_w;
    if (h) *h = gHUDPkt->win_h;
}

/* Child-side: pointer to the shared ESPDrawPacket (or NULL before attach). */
const ESPDrawPacket *esp_draw_overlay_child_packet(void) {
    if (!gHUDPkt) return NULL;
    if (gHUDPkt->magic != HUDPKT_MAGIC) return NULL;
    return &gHUDPkt->packet;
}

// Host the overlay window over other apps from inside the -hud process (donor
// HUDMainWindow recipe): register with SBSAccessibilityWindowHostingController
// in-process. The child runs as a SpringBoard plugin, so no remote call is
// needed — the main app's remote registration never runs here.
int esp_draw_overlay_host_inprocess(void) {
    int ret = 0;
    uint32_t cid = 0;
    HUDMainWindow *win = gOverlayWindow;
    if (!win) {
        ret = -1;
    } else if (![win respondsToSelector:@selector(_contextId)]) {
        ret = -2;
    } else {
        cid = (uint32_t)[win _contextId];
        Class hostCls = NSClassFromString(@"SBSAccessibilityWindowHostingController");
        if (!hostCls) {
            ret = -3;
        } else {
            SEL sel = NSSelectorFromString(@"registerWindowWithContextID:atLevel:");
            id host = [[hostCls alloc] init];
            if (![host respondsToSelector:sel]) {
                ret = -4;
            } else {
                // AGENTS fix23c: a manually created window must belong to a
                // connected UIWindowScene to be composited. Assign the
                // foreground-active scene before hosting.
                if (!win.windowScene) {
                    for (UIScene *sc in [UIApplication sharedApplication].connectedScenes) {
                        if ([sc isKindOfClass:[UIWindowScene class]] &&
                            sc.activationState == UISceneActivationStateForegroundActive) {
                            win.windowScene = (UIWindowScene *)sc;
                            break;
                        }
                    }
                }
                win.windowLevel = 10000010.0;
                NSMethodSignature *sig = [NSMethodSignature signatureWithObjCTypes:"v@:Id"];
                NSInvocation *inv = [NSInvocation invocationWithMethodSignature:sig];
                [inv setTarget:host];
                [inv setSelector:sel];
                [inv setArgument:&cid atIndex:2];
                double lvl = 10000010.0;
                [inv setArgument:&lvl atIndex:3];
                @try {
                    [inv invoke];
                    ret = 0;
                } @catch (NSException *e) {
                    ret = -5;
                }
            }
        }
    }
    hud_shared_set_host(ret, cid);
    log_user("[HUD] host result=%d cid=%u\n", ret, cid);
    return ret;
}

static pid_t gHUDChildPid = 0;

static int hud_try_spawn(const char *exe, const char *const *args, char **env, bool root, bool pgroup) {
    posix_spawnattr_t attr;
    posix_spawnattr_init(&attr);
    short flags = 0;
    if (root) {
        int (*set_persona)(posix_spawnattr_t *, uid_t, uint32_t) =
            (int (*)(posix_spawnattr_t *, uid_t, uint32_t))dlsym(RTLD_DEFAULT, "posix_spawnattr_set_persona_np");
        int (*set_uid)(posix_spawnattr_t *, uid_t) =
            (int (*)(posix_spawnattr_t *, uid_t))dlsym(RTLD_DEFAULT, "posix_spawnattr_set_persona_uid_np");
        int (*set_gid)(posix_spawnattr_t *, uid_t) =
            (int (*)(posix_spawnattr_t *, uid_t))dlsym(RTLD_DEFAULT, "posix_spawnattr_set_persona_gid_np");
        if (set_persona) set_persona(&attr, 99, 1 /*POSIX_SPAWN_PERSONA_FLAGS_OVERRIDE*/);
        if (set_uid) set_uid(&attr, 0);
        if (set_gid) set_gid(&attr, 0);
    }
    if (pgroup) { posix_spawnattr_setpgroup(&attr, 0); flags |= POSIX_SPAWN_SETPGROUP; }
    if (flags) posix_spawnattr_setflags(&attr, flags);
    pid_t pid = 0;
    int rc = posix_spawn(&pid, exe, NULL, &attr, (char **)args, env ? env : environ);
    posix_spawnattr_destroy(&attr);
    if (rc == 0) gHUDChildPid = pid;
    return rc;
}

void hud_spawn_process(void) {
    // Fl0rk child process removed — never spawn; single in-process overlay.
    return;
    static bool sSpawned = false;
    if (sSpawned) return;
    sSpawned = true;

    char exe[PATH_MAX];
    uint32_t sz = sizeof(exe);
    if (_NSGetExecutablePath(exe, &sz) != 0) {
        log_user("[HUD] _NSGetExecutablePath failed\n");
        return;
    }
    const char *args[] = { exe, "-hud", NULL };

    // Pass the parent's chain-log path so the -hud child (no-container, root)
    // logs into the same file instead of an invalid NSDocumentDirectory path.
    const char *lp = log_current_path();
    char logenv[PATH_MAX + 64];
    snprintf(logenv, sizeof(logenv), "BLACKSWORD_HUD_LOG=%s", (lp && *lp) ? lp : "");
    size_t en = 0;
    while (environ && environ[en]) en++;
    char **env = (char **)calloc(en + 2, sizeof(char *));
    if (env) {
        for (size_t i = 0; i < en; i++) env[i] = environ[i];
        env[en] = logenv;
        env[en + 1] = NULL;
    }

    // HINTS §5: donors do NOT use personas for the HUD child — persona 99 yields
    // a UIKit process with a broken persona context on 15/16, so the hosted
    // window is never composited. Try a plain same-user spawn FIRST; keep the
    // root/persona recipes only as fallbacks.
    int rc = hud_try_spawn(exe, args, env, false, false);
    log_user("[HUD] spawn same-user rc=%d pid=%d\n", rc, (int)gHUDChildPid);
    if (rc != 0) {
        rc = hud_try_spawn(exe, args, env, true, false);
        log_user("[HUD] spawn root/persona rc=%d pid=%d\n", rc, (int)gHUDChildPid);
    }
    if (rc != 0) {
        rc = hud_try_spawn(exe, args, env, true, true);
        log_user("[HUD] spawn root/persona/pgroup rc=%d pid=%d\n", rc, (int)gHUDChildPid);
    }
    if (env) free(env);
}

#pragma mark HUD application / delegate (runs in the -hud process)

/* Donor Fl0rk stack (ported verbatim): HUDMainApplication (event pump),
 * HUDMainApplicationDelegate (window + SBSAccessibilityWindowHostingController
 * hosting), Fl0rkHUDWindow, ESP_View (draws the shared ESPDrawPacket). This is
 * the device-proven over-game overlay path; a plain local window never
 * composites over the game on 16.x. */
extern void SetHUDEnabled(BOOL isEnabled);

/* HID callback for the -hud child. The overlay canvas is non-interactive, so a
 * no-op is enough to keep the event pump alive; touch re-injection (TSEventFetcher
 * AX path) is only needed once a touchable menu is hosted. */
static void bsw_hud_hid_cb(void *target, void *refcon, void *service, void *event) {
    (void)target; (void)refcon; (void)service; (void)event;
}

int hud_process_main(int argc, char **argv) {
    (void)argc; (void)argv;
    // Always log the child to a fixed file in the app's Documents so we are
    // never blind again (the parent's chain-log path often can't be opened by
    // the child). Fall back to the parent path if Documents is unavailable.
    NSString *docs = [[[NSFileManager defaultManager] URLsForDirectory:NSDocumentDirectory inDomains:NSUserDomainMask] firstObject].path;
    if (docs) {
        NSString *p = [docs stringByAppendingPathComponent:@"fl0rk-child.log"];
        log_session_begin_path(p.UTF8String);
    } else {
        const char *lp0 = getenv("BLACKSWORD_HUD_LOG");
        if (lp0 && *lp0) log_session_begin_path(lp0); else log_session_begin();
    }
    @autoreleasepool {
        const char *lp = getenv("BLACKSWORD_HUD_LOG");
        log_user("[Fl0rk] child start pid=%d docs=%s lp=%s\n",
                 getpid(), docs ? docs.UTF8String : "(nil)", (lp && *lp) ? lp : "(none)");
        hud_shared_attach();
        hud_shared_child_stage(1, 0);

        [UIScreen initialize];
        CFRunLoopGetCurrent();

        void (*pGSInitialize)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "GSInitialize");
        void (*pBKSDisplayServicesStart)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "BKSDisplayServicesStart");
        void (*pUIApplicationInitialize)(void) = (void (*)(void))dlsym(RTLD_DEFAULT, "UIApplicationInitialize");
        void (*pUIApplicationInstantiateSingleton)(Class) = (void (*)(Class))dlsym(RTLD_DEFAULT, "UIApplicationInstantiateSingleton");
        void (*pGSEventInitialize)(int) = (void (*)(int))dlsym(RTLD_DEFAULT, "GSEventInitialize");
        void (*pGSEventPushRunLoopMode)(CFStringRef) = (void (*)(CFStringRef))dlsym(RTLD_DEFAULT, "GSEventPushRunLoopMode");
        void (*pBKSHIDEventRegisterEventCallback)(void *) = (void (*)(void *))dlsym(RTLD_DEFAULT, "BKSHIDEventRegisterEventCallback");

        log_user("[Fl0rk] step: gs/display init\n");
        if (pGSInitialize) pGSInitialize();
        if (pBKSDisplayServicesStart) pBKSDisplayServicesStart();
        if (pUIApplicationInitialize) pUIApplicationInitialize();
        hud_shared_child_stage(2, 0);

        Class appCls = objc_getClass("HUDMainApplication");
        log_user("[Fl0rk] step: instantiate singleton (%s)\n", appCls ? "found" : "nil");
        if (pUIApplicationInstantiateSingleton && appCls) pUIApplicationInstantiateSingleton(appCls);
        hud_shared_child_stage(3, 0);

        Class delCls = objc_getClass("HUDMainApplicationDelegate");
        log_user("[Fl0rk] step: delegate alloc (%s)\n", delCls ? "found" : "nil");
        static id<UIApplicationDelegate> appDelegate = nil;
        if (delCls) appDelegate = [[delCls alloc] init];
        hud_shared_child_stage(31, 0);

        UIApplication *app = [UIApplication sharedApplication];
        if (appDelegate && [app respondsToSelector:@selector(setDelegate:)]) [app setDelegate:appDelegate];
        log_user("[Fl0rk] step: setDelegate done\n");
        hud_shared_child_stage(32, 0);

        SEL accSel = NSSelectorFromString(@"_accessibilityInit");
        if ([app respondsToSelector:accSel]) ((void (*)(id, SEL))objc_msgSend)(app, accSel);
        log_user("[Fl0rk] step: _accessibilityInit done\n");
        hud_shared_child_stage(33, 0);

        [NSRunLoop currentRunLoop];
        if (pBKSHIDEventRegisterEventCallback) pBKSHIDEventRegisterEventCallback((void *)bsw_hud_hid_cb);
        log_user("[Fl0rk] step: BKSHID register done\n");
        hud_shared_child_stage(34, 0);

        if (pGSEventInitialize) pGSEventInitialize(0);
        if (pGSEventPushRunLoopMode) pGSEventPushRunLoopMode(kCFRunLoopDefaultMode);
        log_user("[Fl0rk] step: GSEvent init done\n");
        hud_shared_child_stage(35, 0);

        SEL pluginSel = NSSelectorFromString(@"__completeAndRunAsPlugin");
        log_user("[Fl0rk] step: __completeAndRunAsPlugin ->\n");
        hud_shared_child_stage(36, 0);
        if ([app respondsToSelector:pluginSel]) ((void (*)(id, SEL))objc_msgSend)(app, pluginSel);
        log_user("[Fl0rk] step: __completeAndRunAsPlugin done, entering runloop\n");
        hud_shared_child_stage(4, 0);

        CFRunLoopRun();
    }
    return 0;
}
