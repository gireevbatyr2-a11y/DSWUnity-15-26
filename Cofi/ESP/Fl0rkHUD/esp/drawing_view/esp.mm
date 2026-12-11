#import "esp.h"
#import "../../../../LogTextView.h"

#define sWidth  [UIScreen mainScreen].bounds.size.width
#define sHeight [UIScreen mainScreen].bounds.size.height

@interface ESP_View ()
@property (nonatomic, strong) NSMutableArray<CALayer *> *layers;
@property (nonatomic, strong) CADisplayLink *displayLink;
@property (nonatomic, strong) CADisplayLink *displayLinkDATA;
@property (nonatomic, strong) NSArray<NSValue *> *boxesData;
@end

@implementation ESP_View

- (instancetype)initWithFrame:(CGRect)frame
{
    self = [super initWithFrame:frame];
    if (self) {
        self.layers = [NSMutableArray array];
        self.backgroundColor = [UIColor clearColor];

        self.displayLink = [CADisplayLink displayLinkWithTarget:self selector:@selector(updateBoxes)];
        [self.displayLink addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];

        self.displayLinkDATA = [CADisplayLink displayLinkWithTarget:self selector:@selector(update_data)];
        [self.displayLinkDATA addToRunLoop:[NSRunLoop mainRunLoop] forMode:NSRunLoopCommonModes];
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    if (self.superview) {
        self.frame = self.superview.bounds;
    }
    [self updateBoxes];
}

- (void)setBoxes:(NSArray<NSValue *> *)boxes
{
    _boxesData = [boxes copy];
    [self updateBoxes];
}

- (void)updateBoxes {
    if (!self.window) return;
    NSUInteger count = self.boxesData.count;

    if (count == 0)
    {
        for (CALayer *layer in self.layers)
        {
            [layer removeFromSuperlayer];
        }
        [self.layers removeAllObjects];
        return;
    }

    while (self.layers.count < count)
    {
        CALayer *layer = [CALayer layer];
        layer.borderColor = [UIColor colorWithRed:1 green:0 blue:0 alpha:0.8].CGColor;
        layer.borderWidth = 2.0;
        layer.cornerRadius = 3.0;
        [self.layer addSublayer:layer];
        [self.layers addObject:layer];
    }

    for (NSUInteger i = 0; i < self.layers.count; i++)
    {
        CALayer *layer = self.layers[i];

        if (i < count)
        {
            ESPBox box;
            [self.boxesData[i] getValue:&box];
            layer.hidden = NO;

            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            layer.frame = CGRectMake(box.x, box.y, box.width, box.height);
            [CATransaction commit];

        } else {
            layer.hidden = YES;
        }
    }
}

- (void)dealloc {
    [self.displayLink invalidate];
    [self.displayLinkDATA invalidate];
    self.displayLink = nil;
    self.displayLinkDATA = nil;
    [[NSNotificationCenter defaultCenter] removeObserver:self];
}

/* Data source: the ESPDrawPacket published by the main BlackSword process into
 * the shared mmap region (ESPDrawOverlay.m hud_shared_publish). We map each
 * on-screen player box straight to an ESPBox; no game memory is read here. */
- (void)update_data
{
    const ESPDrawPacket *pkt = esp_draw_overlay_child_packet();
    static int sLogTick = 0;
    if ((sLogTick++ % 60) == 0) {
        log_user("[Fl0rk] view=%@ pkt=%p count=%u boxes=%lu\n",
                 NSStringFromCGRect(self.bounds), pkt, pkt ? pkt->count : 0,
                 (unsigned long)self.boxesData.count);
    }
    if (!pkt) return;

    uint32_t count = pkt->count;
    if (count > ESP_MAX_DRAW_PLAYERS) count = ESP_MAX_DRAW_PLAYERS;

    NSMutableArray<NSValue *> *boxesMutable = [NSMutableArray arrayWithCapacity:count];
    for (uint32_t i = 0; i < count; i++) {
        const ESPPlayerDrawEntry *p = &pkt->players[i];
        if (!p->valid) continue;
        if (p->box.size.width <= 0.0 || p->box.size.height <= 0.0) continue;

        ESPBox box;
        box.x = p->box.origin.x;
        box.y = p->box.origin.y;
        box.width = p->box.size.width;
        box.height = p->box.size.height;

        NSValue *val = [NSValue valueWithBytes:&box objCType:@encode(ESPBox)];
        [boxesMutable addObject:val];
    }

    self.boxes = boxesMutable;
    [self setNeedsDisplay];
}

@end
