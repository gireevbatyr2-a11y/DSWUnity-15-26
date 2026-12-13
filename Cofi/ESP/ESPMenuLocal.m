//
//  ESPMenuLocal.m
//  BlackSword
//
//  fix18: on iOS 15/16 the SpringBoard-hosted menu is too dangerous —
//  building it needs dozens of EXC_GUARD hijack cycles (each one swaps a
//  live SpringBoard kernel stack), which corrupted SpringBoard locks and
//  watchdog-killed it when a call deadlocked (15:49 + 15:56 runs). This is
//  a fully local UIKit implementation inside BlackSword's own window: zero kernel
//  involvement, zero remote calls, same renew.* keys as the settings UI.
//  On iOS 17+ the original SpringBoard-hosted menu (device-proven) is kept.
//

#import "ESPMenuLocal.h"
#import <UIKit/UIKit.h>
#import "../LogTextView.h"
#import "../kexploit/xpaci.h"
#import "../Core/FeatureController.h"

static ESPMenuOverlayState gESPMenuLocalState = ESPMenuOverlayStateIdle;
static UIWindow *gESPMenuLocalWindow = nil;
static UIView *gESPMenuLocalPanel = nil;
static UIScrollView *gESPMenuLocalScroll = nil;
static UIButton *gESPMenuLocalTrigger = nil;
static CGRect gESPMenuLocalTriggerRect = {0};
static CGRect gESPMenuLocalPanelRect = {0};

static UIColor *esp_menu_local_accent(void) {
    return [UIColor colorWithRed:0.025 green:0.714 blue:0.831 alpha:1.0];
}

static void esp_menu_local_store(NSString *key, float value) {
    [[NSUserDefaults standardUserDefaults] setFloat:value forKey:key];
    dispatch_async(dispatch_get_main_queue(), ^{
        [[NSNotificationCenter defaultCenter]
            postNotificationName:@"SettingsStateDidChange" object:nil];
    });
}

static float esp_menu_local_load(NSString *key, float def) {
    NSUserDefaults *d = [NSUserDefaults standardUserDefaults];
    if ([d objectForKey:key] == nil) return def;
    return [d floatForKey:key];
}

// Touches outside the trigger/panel must fall through to the app (and, when
// the window is hosted over SpringBoard, to the game). A transparent UIView
// still hit-tests as itself, which is what blocked every touch in fix23b.
@interface ESPMenuPassthroughView : UIView
@end
@implementation ESPMenuPassthroughView
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *hit = [super hitTest:point withEvent:event];
    return hit == self ? nil : hit;
}
@end

// Donor HUDMainWindow private overrides: a normal UIWindow is confined to the
// app; these flags let SpringBoard host it above other applications.
@interface ESPMenuHUDWindow : UIWindow
@end
@implementation ESPMenuHUDWindow
+ (BOOL)_isSystemWindow { return YES; }
- (BOOL)_isWindowServerHostingManaged { return NO; }
- (BOOL)_isSecure { return YES; }
- (BOOL)_shouldCreateContextAsSecure { return YES; }
@end

@interface ESPMenuLocalTargetProxy : NSObject
@end
@implementation ESPMenuLocalTargetProxy
+ (instancetype)sharedProxy {
    static ESPMenuLocalTargetProxy *proxy;
    static dispatch_once_t once;
    dispatch_once(&once, ^{ proxy = [ESPMenuLocalTargetProxy new]; });
    return proxy;
}
@end

static void esp_menu_local_build_rows(void) {
    UIScrollView *scroll = gESPMenuLocalScroll;
    if (!scroll) return;

    NSArray<NSArray *> *defs = @[
        @[@"renew.drawLine",        @"ESP Lines",       @"toggle"],
        @[@"renew.drawBox",         @"ESP Box",         @"toggle"],
        @[@"renew.drawHealth",      @"ESP Health",      @"toggle"],
        @[@"renew.drawName",        @"ESP Names",       @"toggle"],
        @[@"renew.drawDistance",    @"ESP Distance",    @"toggle"],
        @[@"renew.drawPlayerCount", @"Player Count",    @"toggle"],
        @[@"renew.showBones",       @"UMA Skeleton",    @"toggle"],
        @[@"renew.showFov",         @"Show FOV",        @"toggle"],
        @[@"renew.aimLine",         @"Aim Line",        @"toggle"],
        @[@"renew.aimFov",          @"Aim FOV",         @"slider", @5,   @500],
        @[@"renew.aimPos",          @"Aim Position",    @"slider", @0,   @3],
        @[@"renew.aimTrigger",      @"Aim Trigger",     @"slider", @0,   @3],
        @[@"renew.aimIgnoreBot",    @"Ignore Bots",     @"toggle"],
        @[@"renew.aimIgnoreKnock",  @"Ignore Knocked",  @"toggle"],
        @[@"renew.aimCheckVisible", @"Check Visible",   @"toggle"],
        @[@"renew.espRateTick",     @"ESP Rate",        @"slider", @1,   @60],
        @[@"renew.noRecoil",        @"No Recoil",       @"toggle"],
        @[@"renew.recoilControl",   @"Recoil",          @"slider", @0,   @100],
        @[@"renew.silentAim",       @"Silent Aim",      @"toggle"],
        @[@"renew.silentLegit",     @"Silent Legit",    @"toggle"],
        @[@"renew.headshotPercent", @"Headshot %",      @"slider", @0,   @100],
        @[@"renew.backJump",        @"Back Jump",       @"toggle"],
        @[@"renew.telaParada",      @"Tela Parada",     @"toggle"],
        @[@"renew.speed",           @"Speed",           @"toggle"],
        @[@"renew.speedLite",       @"Speed Lite",      @"toggle"],
        @[@"renew.speedLiteLevel",  @"Speed Lite Lvl",  @"slider", @0,   @10],
        @[@"renew.speedTimer",      @"Speed Timer",     @"toggle"],
        @[@"renew.highCamera",      @"High Camera",     @"toggle"],
        @[@"renew.highCameraLevel", @"Camera Height",   @"slider", @1,   @100],
        @[@"renew.noRecoil2",       @"No Recoil 2",     @"toggle"],
        @[@"renew.attrNoAmmo",      @"No Ammo Use",     @"toggle"],
        @[@"renew.attrNoReload",    @"No Reload",       @"toggle"],
        @[@"renew.attrWeaponSpeed", @"Wpn Speed",       @"toggle"],
        @[@"renew.attrBigMag",      @"Big Mag",         @"toggle"],
        @[@"renew.attrIceWall",     @"Inf Gloo",        @"toggle"],
        @[@"renew.attrDamage",      @"Damage +",        @"toggle"],
        @[@"renew.attrSkillCD",     @"Skill CD",        @"toggle"],
        @[@"renew.attrFootstep",    @"Footsteps",       @"toggle"],
        @[@"renew.attrHudTarget",   @"HUD Marker",      @"toggle"],
        @[@"renew.camBack",         @"Cam Dist +3",     @"toggle"],
        @[@"renew.invertGloo",      @"Invert Gloo",     @"toggle"],
    ];

    CGFloat width = scroll.bounds.size.width;
    CGFloat y = 12;
    const CGFloat rowH = 54;

    for (NSArray *def in defs) {
        NSString *key = def[0], *label = def[1], *kind = def[2];
        UIView *row = [[UIView alloc] initWithFrame:CGRectMake(14, y, width - 28, 46)];
        row.backgroundColor = [UIColor colorWithWhite:1.0 alpha:0.07];
        row.layer.cornerRadius = 9;
        row.autoresizingMask = UIViewAutoresizingFlexibleWidth;
        [scroll addSubview:row];

        UILabel *lbl = [UILabel new];
        lbl.text = label;
        lbl.font = [UIFont systemFontOfSize:14];
        lbl.textColor = [UIColor colorWithWhite:0.92 alpha:1.0];
        lbl.frame = CGRectMake(12, 0, 150, 46);
        [row addSubview:lbl];

        if ([kind isEqualToString:@"toggle"]) {
            UISwitch *sw = [UISwitch new];
            sw.onTintColor = esp_menu_local_accent();
            sw.on = ([[NSUserDefaults standardUserDefaults] floatForKey:key] != 0);
            sw.frame = CGRectMake(CGRectGetMaxX(row.bounds) - 64, 7, 51, 31);
            sw.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            sw.accessibilityIdentifier = key;
            [sw addTarget:[ESPMenuLocalTargetProxy sharedProxy]
                   action:@selector(switchChanged:)
         forControlEvents:UIControlEventValueChanged];
            [row addSubview:sw];
        }
        else if ([kind isEqualToString:@"slider"]) {
            float lo = [def[3] floatValue], hi = [def[4] floatValue];
            float cur = esp_menu_local_load(key, lo);
            UISlider *slider = [UISlider new];
            slider.minimumValue = lo;
            slider.maximumValue = hi;
            slider.value = cur;
            slider.tintColor = esp_menu_local_accent();
            slider.frame = CGRectMake(166, 8, width - 166 - 28 - 74, 30);
            slider.autoresizingMask = UIViewAutoresizingFlexibleWidth;
            slider.accessibilityIdentifier = key;
            [slider addTarget:[ESPMenuLocalTargetProxy sharedProxy]
                       action:@selector(sliderChanged:)
             forControlEvents:UIControlEventValueChanged];
            [row addSubview:slider];

            UILabel *val = [UILabel new];
            val.font = [UIFont monospacedDigitSystemFontOfSize:12 weight:UIFontWeightMedium];
            val.textColor = [UIColor colorWithWhite:0.72 alpha:1.0];
            val.textAlignment = NSTextAlignmentRight;
            val.frame = CGRectMake(CGRectGetMaxX(row.bounds) - 64, 0, 52, 46);
            val.autoresizingMask = UIViewAutoresizingFlexibleLeftMargin;
            val.text = [NSString stringWithFormat:@"%.0f", cur];
            val.accessibilityIdentifier = [key stringByAppendingString:@"__val"];
            [row addSubview:val];
        }
        y += rowH;
    }
    scroll.contentSize = CGSizeMake(width, y + 14);
}

static void esp_menu_local_toggle_panel(void) {
    if (!gESPMenuLocalPanel || !gESPMenuLocalWindow) return;
    BOOL show = gESPMenuLocalPanel.hidden;
    UIWindow *window = gESPMenuLocalWindow;
    UIView *rootView = window.rootViewController.view;
    if (show) {
        window.frame = gESPMenuLocalPanelRect;
        rootView.frame = window.bounds;
        gESPMenuLocalPanel.frame = rootView.bounds;
        gESPMenuLocalTrigger.hidden = YES;
    } else {
        window.frame = gESPMenuLocalTriggerRect;
        rootView.frame = window.bounds;
        gESPMenuLocalTrigger.frame = rootView.bounds;
        gESPMenuLocalTrigger.hidden = NO;
    }
    [UIView transitionWithView:window duration:0.18
        options:UIViewAnimationOptionTransitionCrossDissolve animations:^{
            gESPMenuLocalPanel.hidden = !show;
        } completion:nil];
}

static void esp_menu_local_build_window(void) {
    Class hudClass = [ESPMenuHUDWindow class];
    UIWindow *window = hudClass
        ? [[hudClass alloc] initWithFrame:[UIScreen mainScreen].bounds]
        : [[UIWindow alloc] initWithFrame:[UIScreen mainScreen].bounds];
    // Scene-based apps (this app has SceneDelegate) ignore a manually created
    // UIWindow unless it is attached to the active UIWindowScene. Without this
    // the window is built and logged as "visible" but never reaches the screen.
    if (@available(iOS 13.0, *)) {
        for (UIScene *scene in UIApplication.sharedApplication.connectedScenes) {
            if ([scene isKindOfClass:[UIWindowScene class]] &&
                scene.activationState == UISceneActivationStateForegroundActive) {
                window.windowScene = (UIWindowScene *)scene;
                break;
            }
        }
    }
    window.windowLevel = 10000010.0;
    window.backgroundColor = UIColor.clearColor;
    window.hidden = NO;

    UIViewController *root = [UIViewController new];
    root.view = [ESPMenuPassthroughView new];
    root.view.backgroundColor = UIColor.clearColor;
    window.rootViewController = root;

    UIButton *trigger = [UIButton buttonWithType:UIButtonTypeCustom];
    trigger.backgroundColor = [esp_menu_local_accent() colorWithAlphaComponent:0.92];
    trigger.layer.cornerRadius = 24;
    trigger.titleLabel.font = [UIFont boldSystemFontOfSize:22];
    [trigger setTitle:@"⊕" forState:UIControlStateNormal];
    CGRect screen = [UIScreen mainScreen].bounds;
    gESPMenuLocalTriggerRect = CGRectMake(screen.size.width - 72,
                                          screen.size.height * 0.42, 48, 48);
    trigger.frame = CGRectMake(0, 0, 48, 48);
    [root.view addSubview:trigger];
    gESPMenuLocalTrigger = trigger;

    UIView *panel = [UIView new];
    panel.backgroundColor = [UIColor colorWithWhite:0.07 alpha:0.99];
    panel.layer.cornerRadius = 16;
    panel.layer.borderColor = [esp_menu_local_accent() CGColor];
    panel.layer.borderWidth = 1;
    panel.hidden = YES;
    CGFloat panelW = screen.size.width - 32;
    CGFloat panelH = screen.size.height * 0.62;
    gESPMenuLocalPanelRect = CGRectMake(16, (screen.size.height - panelH) / 2,
                                        panelW, panelH);
    panel.frame = CGRectMake(0, 0, panelW, panelH);
    [root.view addSubview:panel];
    gESPMenuLocalPanel = panel;

    // The window is only as large as the visible control. A full-screen
    // transparent window (even with a passthrough root view) still owns every
    // touch at the window-server level on a system window, which is what kept
    // the whole app frozen after the menu was opened.
    window.frame = gESPMenuLocalTriggerRect;
    root.view.frame = window.bounds;
    trigger.frame = root.view.bounds;

    UILabel *title = [UILabel new];
    title.text = @"BlackSword ESP";
    title.font = [UIFont boldSystemFontOfSize:18];
    title.textColor = esp_menu_local_accent();
    title.frame = CGRectMake(18, 12, panelW - 90, 32);
    [panel addSubview:title];

    UIButton *close = [UIButton buttonWithType:UIButtonTypeSystem];
    [close setTitle:@"✕" forState:UIControlStateNormal];
    close.tintColor = UIColor.whiteColor;
    close.titleLabel.font = [UIFont boldSystemFontOfSize:18];
    close.frame = CGRectMake(panelW - 56, 6, 44, 40);
    [close addTarget:[ESPMenuLocalTargetProxy sharedProxy]
              action:@selector(triggerTapped)
    forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:close];

    UIScrollView *scroll = [UIScrollView new];
    scroll.backgroundColor = UIColor.clearColor;
    scroll.alwaysBounceVertical = YES;
    scroll.frame = CGRectMake(0, 50, panelW, panelH - 50);
    scroll.autoresizingMask = UIViewAutoresizingFlexibleHeight | UIViewAutoresizingFlexibleWidth;
    [panel addSubview:scroll];
    gESPMenuLocalScroll = scroll;

    gESPMenuLocalWindow = window;
}

#pragma mark - Target proxy actions (class declared near the top)

@implementation ESPMenuLocalTargetProxy (Actions)

- (void)triggerTapped {
    esp_menu_local_toggle_panel();
}

- (void)switchChanged:(UISwitch *)sw {
    esp_menu_local_store(sw.accessibilityIdentifier, sw.on ? 1.0 : 0.0);
    if (sw.on && [sw.accessibilityIdentifier isEqualToString:@"renew.invertGloo"]) {
        FeatureArmGlooFlip();
    }
}

- (void)sliderChanged:(UISlider *)slider {
    NSString *key = slider.accessibilityIdentifier;
    log_user("[MENU] slider %s = %.1f\n", key.UTF8String, slider.value);
    esp_menu_local_store(key, slider.value);
    for (UIView *sib in slider.superview.subviews) {
        if ([sib isKindOfClass:[UILabel class]] &&
            [sib.accessibilityIdentifier isEqualToString:[key stringByAppendingString:@"__val"]]) {
            ((UILabel *)sib).text = [NSString stringWithFormat:@"%.0f", slider.value];
        }
    }
}

- (void)triggerDragged:(UIPanGestureRecognizer *)pan {
    static CGRect startRect = {0};
    UIWindow *window = gESPMenuLocalWindow;
    if (!window) return;
    if (pan.state == UIGestureRecognizerStateBegan) {
        startRect = window.frame;
    } else if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint t = [pan translationInView:nil];
        CGRect screen = [UIScreen mainScreen].bounds;
        CGFloat x = startRect.origin.x + t.x;
        CGFloat y = startRect.origin.y + t.y;
        x = MAX(0, MIN(screen.size.width - startRect.size.width, x));
        y = MAX(0, MIN(screen.size.height - startRect.size.height, y));
        window.frame = CGRectMake(x, y, startRect.size.width, startRect.size.height);
        gESPMenuLocalTriggerRect = window.frame;
    }
}
@end

#pragma mark - Public API

BOOL esp_menu_local_should_use(void) {
    return gBlackSwordIOSBelow17;
}

BOOL esp_menu_local_active(void) {
    return gESPMenuLocalState == ESPMenuOverlayStateRunning && gESPMenuLocalWindow != nil;
}

ESPMenuOverlayState esp_menu_local_state(void) {
    return gESPMenuLocalState;
}

int esp_menu_local_initialize(void) {
    if (![NSThread isMainThread]) {
        // fix20/BUG-027: UIKit (UIWindow/makeKeyAndVisible) must run on the
        // main thread. The menu button handler dispatches onto a background
        // QoS queue (correct for the 17+ SB-hosted path), so hop to main
        // synchronously here — the caller's return code stays accurate.
        __block int ret = -1;
        log_user("[ESPMenuLocal] not on main thread — hopping to main queue\n");
        dispatch_sync(dispatch_get_main_queue(), ^{
            ret = esp_menu_local_initialize();
        });
        return ret;
    }
    if (gESPMenuLocalState == ESPMenuOverlayStateRunning) {
        log_user("[ESPMenuLocal] already running\n");
        return 0;
    }
    if (gESPMenuLocalState == ESPMenuOverlayStateInitializing) {
        log_user("[ESPMenuLocal] init already in progress\n");
        return -1;
    }
    log_user("[ESPMenuLocal] initializing (local window mode, no kernel involvement)\n");

    gESPMenuLocalState = ESPMenuOverlayStateInitializing;

    @try {
        esp_menu_local_build_window();
        log_user("[ESPMenuLocal] window built\n");
        esp_menu_local_build_rows();
        log_user("[ESPMenuLocal] rows built\n");

        ESPMenuLocalTargetProxy *proxy = [ESPMenuLocalTargetProxy sharedProxy];
        [gESPMenuLocalTrigger addTarget:proxy
                                 action:@selector(triggerTapped)
                       forControlEvents:UIControlEventTouchUpInside];
        UIPanGestureRecognizer *pan =
            [[UIPanGestureRecognizer alloc] initWithTarget:proxy
                                                    action:@selector(triggerDragged:)];
        pan.cancelsTouchesInView = NO;
        [gESPMenuLocalTrigger addGestureRecognizer:pan];

        [gESPMenuLocalWindow makeKeyAndVisible];

        // Donor recipe: register the window context with SpringBoard's
        // accessibility hosting service so it draws (and receives touches)
        // above the game, not only inside BlackSword.
        BOOL hosted = NO;
        @try {
            Class hostingClass = NSClassFromString(@"SBSAccessibilityWindowHostingController");
            if (hostingClass) {
                id controller = [[hostingClass alloc] init];
                SEL contextSel = NSSelectorFromString(@"_contextId");
                SEL registerSel = NSSelectorFromString(@"registerWindowWithContextID:atLevel:");
                if ([gESPMenuLocalWindow respondsToSelector:contextSel] &&
                    [controller respondsToSelector:registerSel]) {
                    NSMethodSignature *contextSig =
                        [gESPMenuLocalWindow methodSignatureForSelector:contextSel];
                    NSInvocation *contextInv =
                        [NSInvocation invocationWithMethodSignature:contextSig];
                    [contextInv setTarget:gESPMenuLocalWindow];
                    [contextInv setSelector:contextSel];
                    [contextInv invoke];
                    unsigned int contextId = 0;
                    [contextInv getReturnValue:&contextId];

                    double level = gESPMenuLocalWindow.windowLevel;
                    NSMethodSignature *regSig =
                        [NSMethodSignature signatureWithObjCTypes:"v@:Id"];
                    NSInvocation *regInv =
                        [NSInvocation invocationWithMethodSignature:regSig];
                    [regInv setTarget:controller];
                    [regInv setSelector:registerSel];
                    [regInv setArgument:&contextId atIndex:2];
                    [regInv setArgument:&level atIndex:3];
                    [regInv invoke];
                    hosted = YES;
                    log_user("[ESPMenuLocal] SBSAccessibility hosting registered context=%u level=%.0f\n",
                             contextId, level);
                }
            }
        } @catch (NSException *ex) {
            log_user("[ESPMenuLocal] SBSAccessibility hosting failed: %s\n",
                     ex.reason.UTF8String ?: "?");
        }

        gESPMenuLocalState = ESPMenuOverlayStateRunning;
        log_user("[ESPMenuLocal] running — trigger + panel visible (hosted=%s)\n",
                 hosted ? "yes" : "no");
        return 0;
    } @catch (NSException *ex) {
        log_user("[ESPMenuLocal] init EXCEPTION: %s (callStack: %s)\n",
                 ex.reason.UTF8String ?: "?",
                 ex.callStackSymbols ? [[ex.callStackSymbols componentsJoinedByString:@" | "] UTF8String] : "?");
        esp_menu_local_stop();
        return -1;
    }
}

void esp_menu_local_show_panel(void) {
    if (![NSThread isMainThread]) {
        dispatch_sync(dispatch_get_main_queue(), ^{ esp_menu_local_show_panel(); });
        return;
    }
    if (gESPMenuLocalState != ESPMenuOverlayStateRunning || !gESPMenuLocalPanel)
        return;
    gESPMenuLocalPanel.hidden = NO;
    log_user("[ESPMenuLocal] show panel: window=%p hidden=%d level=%.0f scene=%p panel=%p hidden=%d frame=(%.0f,%.0f,%.0f,%.0f)\n",
             gESPMenuLocalWindow,
             gESPMenuLocalWindow.hidden ? 1 : 0,
             gESPMenuLocalWindow.windowLevel,
             gESPMenuLocalWindow.windowScene,
             gESPMenuLocalPanel,
             gESPMenuLocalPanel.hidden ? 1 : 0,
             gESPMenuLocalPanel.frame.origin.x, gESPMenuLocalPanel.frame.origin.y,
             gESPMenuLocalPanel.frame.size.width, gESPMenuLocalPanel.frame.size.height);
}

void esp_menu_local_stop(void) {
    if (![NSThread isMainThread]) {
        // fix20: UIKit teardown must also run on main (same reason as init).
        dispatch_sync(dispatch_get_main_queue(), ^{ esp_menu_local_stop(); });
        return;
    }
    log_user("[ESPMenuLocal] stop (state=%d)\n", gESPMenuLocalState);
    if (gESPMenuLocalWindow) {
        gESPMenuLocalWindow.hidden = YES;
        [gESPMenuLocalWindow resignKeyWindow];
    }
    gESPMenuLocalWindow = nil;
    gESPMenuLocalPanel = nil;
    gESPMenuLocalScroll = nil;
    gESPMenuLocalTrigger = nil;
    gESPMenuLocalState = ESPMenuOverlayStateIdle;
}

void esp_menu_local_set_value(NSString *key, float value) {
    if (!gESPMenuLocalScroll) return;
    for (UIView *row in gESPMenuLocalScroll.subviews) {
        for (UIView *sub in row.subviews) {
            if ([sub isKindOfClass:[UISwitch class]] &&
                [sub.accessibilityIdentifier isEqualToString:key]) {
                [(UISwitch *)sub setOn:(value != 0) animated:YES];
                return;
            }
            if ([sub isKindOfClass:[UISlider class]] &&
                [sub.accessibilityIdentifier isEqualToString:key]) {
                [(UISlider *)sub setValue:value animated:YES];
                for (UIView *sib in row.subviews) {
                    if ([sib isKindOfClass:[UILabel class]] &&
                        [sib.accessibilityIdentifier isEqualToString:[key stringByAppendingString:@"__val"]]) {
                        ((UILabel *)sib).text = [NSString stringWithFormat:@"%.0f", value];
                    }
                }
                return;
            }
        }
    }
}
