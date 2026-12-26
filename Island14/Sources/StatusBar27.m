// SPDX-License-Identifier: MIT
//
// The status bar the way iOS 27 draws it on a real iPhone 18 (the style
// Battle27 by PUC / TaoJB measured from real screenshots): rounded signal
// bars, rounded wifi arcs, and a borderless battery whose fill springs to
// the charge while its bolt pops in and pulses gently. Drawn here with
// paths, so it stays right at any scale and tint; the moment an item's
// state cannot be read, iOS's own icon is left alone.
#import "Extras.h"
#import "Keys.h"
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <math.h>
#import <objc/runtime.h>
#import <string.h>

static char kIB27CapKey, kIB27OverlayKey, kIB27SignalOrigKey, kIB27WifiOrigKey,
    kIB27SignalBarsKey, kIB27WifiBarsKey, kIB27PctKey, kIB27ChargingKey;

static BOOL IB27Tripped; // the crash guard read this launch: hooks stay off
static NSHashTable<UIView *> *IB27Batteries, *IB27Signals, *IB27Wifis;
static NSMutableDictionary<NSString *, UIImage *> *IB27Cache;
static NSInteger IB27CountBattery, IB27CountSignal, IB27CountWifi, IB27CountSkip;
static BOOL IB27HookedBatteryUpdate, IB27HookedSignalUpdate, IB27HookedWifiUpdate, IB27HookedDraw;
static BOOL IB27HookedSetPercent, IB27HookedSetCharging;
static NSInteger IB27CountScan;
static NSString *IB27FoundClasses;

static BOOL IB27On(void) {
    return !IB27Tripped;
}

static BOOL IB27Int(id object, NSString *key, NSInteger *value) {
    id read = nil;
    @try {
        read = [object valueForKey:key];
    } @catch (...) {
    }
    if (![read isKindOfClass:NSNumber.class]) {
        return NO;
    }
    *value = [read integerValue];
    return YES;
}

static BOOL IB27IntAny(id object, NSArray<NSString *> *keys, NSInteger *value) {
    for (NSString *key in keys) {
        if (IB27Int(object, key, value)) {
            return YES;
        }
    }
    return NO;
}

static CGFloat IB27Luminance(UIColor *color) {
    CGFloat red = 1, green = 1, blue = 1, alpha = 1;
    if ([color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        return red * 0.299 + green * 0.587 + blue * 0.114;
    }
    CGFloat white = 1;
    if ([color getWhite:&white alpha:&alpha]) {
        return white;
    }
    return 1;
}

// Black or white that reads on top of the given fill.
static UIColor *IB27ContrastOn(UIColor *background) {
    return IB27Luminance(background) > 0.55
               ? [UIColor colorWithWhite:0 alpha:0.85]
               : [UIColor colorWithWhite:1 alpha:0.95];
}

// The colour iOS paints this item with, from its foreground style when it
// can be read, then the tint the status bar applied to it.
static UIColor *IB27ForegroundColor(UIView *item) {
    id style = nil;
    @try {
        style = [item valueForKey:@"foregroundStyle"];
    } @catch (...) {
    }
    id color = nil;
    if (style != nil) {
        @try {
            color = [style valueForKey:@"foregroundColor"];
        } @catch (...) {
        }
    }
    if ([color isKindOfClass:UIColor.class]) {
        return color;
    }
    return item.tintColor ?: UIColor.whiteColor;
}

static UIImage *IB27BoltImage(void) {
    static UIImage *image;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:9 weight:UIImageSymbolWeightSemibold];
        image = [[UIImage systemImageNamed:@"bolt.fill" withConfiguration:configuration]
            imageWithRenderingMode:UIImageRenderingModeAlwaysTemplate];
    });
    return image;
}

#pragma mark - The battery

// The whole pill: fully rounded ends, no pin sticking out of it.
static CGRect IB27BodyRect(CGRect bounds) {
    CGFloat bodyHeight = bounds.size.height - 1.0;
    if (bodyHeight < 2 || bounds.size.width < 2) {
        return CGRectZero;
    }
    return CGRectMake(0, (bounds.size.height - bodyHeight) / 2, bounds.size.width, bodyHeight);
}

// How much of the pill the charge fills; the stadium clip rounds its
// left end and leaves the meeting edge straight, as iOS draws it.
static CGRect IB27FillRect(CGRect body, CGFloat shown) {
    return CGRectMake(body.origin.x, body.origin.y, body.size.width * shown / 100.0, body.size.height);
}

@interface IB27BatteryView : UIView
@property (nonatomic) CGFloat target; // the charge, %
@property (nonatomic) CGFloat shown;  // where the spring has got to
@property (nonatomic) CGFloat velocity;
@property (nonatomic) CGFloat bolt; // its spring: 0 hidden, 1 shown
@property (nonatomic) CGFloat boltVelocity;
@property (nonatomic) CGFloat pulse;
@property (nonatomic) BOOL charging, lowPower, showsPercent, seeded;
@property (nonatomic, strong) UIColor *foreground;
@property (nonatomic, strong) UILabel *label;
@property (nonatomic, strong) UIImageView *boltView;
- (void)step:(CFTimeInterval)dt now:(CFTimeInterval)now;
- (BOOL)busy;
- (void)syncSubviews;
@end

@implementation IB27BatteryView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.backgroundColor = UIColor.clearColor;
        self.opaque = NO;
        _pulse = 1;
        _label = [[UILabel alloc] initWithFrame:CGRectZero];
        _label.textAlignment = NSTextAlignmentCenter;
        _label.font = [UIFont systemFontOfSize:8 weight:UIFontWeightSemibold];
        _label.adjustsFontSizeToFitWidth = YES;
        _label.minimumScaleFactor = 0.6;
        _label.hidden = YES;
        [self addSubview:_label];
        _boltView = [[UIImageView alloc] initWithImage:IB27BoltImage()];
        _boltView.contentMode = UIViewContentModeScaleAspectFit;
        _boltView.userInteractionEnabled = NO;
        _boltView.hidden = YES;
        [self addSubview:_boltView];
    }
    return self;
}

- (UIColor *)fillColor {
    if (self.lowPower) {
        return UIColor.systemYellowColor;
    }
    if (self.charging) {
        return UIColor.systemGreenColor;
    }
    if (self.target > 0 && self.target <= 20) {
        return UIColor.systemRedColor;
    }
    return self.foreground ?: UIColor.whiteColor;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGRect body = IB27BodyRect(self.bounds);
    CGFloat fontSize = MIN(MAX(body.size.height * 0.62, 6), 11);
    if (ABS(self.label.font.pointSize - fontSize) > 0.1) {
        self.label.font = [UIFont systemFontOfSize:fontSize weight:UIFontWeightSemibold];
    }
    CGRect fill = IB27FillRect(body, self.shown);
    CGFloat textWidth = [self.label.text sizeWithAttributes:@{NSFontAttributeName : self.label.font}].width;
    CGFloat centerX = CGRectGetMidX(fill);
    centerX = MIN(MAX(centerX, textWidth / 2 + 1), MAX(body.size.width - textWidth / 2 - 1, textWidth / 2 + 1));
    self.label.frame = CGRectMake(centerX - (textWidth + 6) / 2, body.origin.y, textWidth + 6, body.size.height);
    CGFloat boltWidth = MAX(fill.size.height * 0.55, 1);
    CGFloat boltHeight = MAX(fill.size.height * 0.8, 1);
    CGFloat boltX = MIN(MAX(CGRectGetMidX(fill), boltWidth / 2 + 0.5),
                        MAX(body.size.width - boltWidth / 2 - 0.5, boltWidth / 2 + 0.5));
    self.boltView.frame = CGRectMake(boltX - boltWidth / 2, CGRectGetMidY(fill) - boltHeight / 2,
                                     boltWidth, boltHeight);
}

- (void)drawRect:(CGRect)rect {
    (void)rect;
    CGRect body = IB27BodyRect(self.bounds);
    if (body.size.width <= 0) {
        return;
    }
    UIColor *foreground = self.foreground ?: UIColor.whiteColor;
    // One pill: translucent track, solid fill clipped to the same stadium
    // so the two meet along a straight edge, as on iPhone 18.
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    [[UIBezierPath bezierPathWithRoundedRect:body cornerRadius:body.size.height / 2] addClip];
    [[foreground colorWithAlphaComponent:0.32] setFill];
    UIRectFill(body);
    if (self.shown > 0.2) {
        CGRect fill = IB27FillRect(body, self.shown);
        [[self fillColor] setFill];
        UIRectFill(fill);
    }
    CGContextRestoreGState(context);
}

- (void)syncSubviews {
    UIColor *onFill = IB27ContrastOn([self fillColor]);
    self.label.hidden = self.charging;
    self.label.text = [NSString stringWithFormat:@"%ld", (long)lround(self.shown)];
    self.label.textColor = self.shown >= 25 ? onFill : (self.foreground ?: UIColor.whiteColor);
    self.boltView.tintColor = onFill;
    CGFloat bolt = MAX(self.bolt, 0) * self.pulse;
    self.boltView.hidden = self.bolt < 0.03;
    self.boltView.transform = CGAffineTransformMakeScale(MAX(bolt, 0.001), MAX(bolt, 0.001));
    self.boltView.alpha = MIN(MAX(self.bolt, 0), 1);
}

// One spring for the charge, one for the bolt's pop; while charging the
// bolt also breathes, slowly, the way iOS keeps it alive.
- (void)step:(CFTimeInterval)dt now:(CFTimeInterval)now {
    dt = MIN(MAX(dt, 0.0), 1.0 / 30.0);
    CGFloat charge = 170 * (self.target - self.shown) - 22 * self.velocity;
    self.velocity += charge * dt;
    self.shown += self.velocity * dt;
    if (ABS(self.target - self.shown) < 0.02 && ABS(self.velocity) < 0.05) {
        self.shown = self.target;
        self.velocity = 0;
    }
    CGFloat boltTarget = self.charging ? 1 : 0;
    CGFloat bolt = 240 * (boltTarget - self.bolt) - 20 * self.boltVelocity;
    self.boltVelocity += bolt * dt;
    self.bolt += self.boltVelocity * dt;
    if (ABS(boltTarget - self.bolt) < 0.005 && ABS(self.boltVelocity) < 0.02) {
        self.bolt = boltTarget;
        self.boltVelocity = 0;
    }
    self.pulse = self.charging ? 1.0 + 0.055 * sin(now * 4.2) : 1.0;
    [self syncSubviews];
    [self setNeedsLayout];
    [self setNeedsDisplay];
}

- (BOOL)busy {
    CGFloat boltTarget = self.charging ? 1 : 0;
    return self.charging || ABS(self.target - self.shown) > 0.001 || ABS(self.velocity) > 0.001 ||
           ABS(boltTarget - self.bolt) > 0.005 || ABS(self.boltVelocity) > 0.005;
}

@end

// Runs the battery springs on a display link while any of them moves, and
// stops the moment they settle (charging keeps its pulse, so it stays on).
@interface IB27Ticker : NSObject
@property (nonatomic, strong) CADisplayLink *link;
@property (nonatomic, strong) NSHashTable<IB27BatteryView *> *views;
@property (nonatomic) CFTimeInterval last;
+ (instancetype)shared;
- (void)add:(IB27BatteryView *)view;
- (void)remove:(IB27BatteryView *)view;
- (void)tick:(CADisplayLink *)link;
@end

@implementation IB27Ticker

+ (instancetype)shared {
    static IB27Ticker *ticker;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        ticker = [IB27Ticker new];
        ticker.views = [NSHashTable weakObjectsHashTable];
    });
    return ticker;
}

- (void)add:(IB27BatteryView *)view {
    if (!NSThread.isMainThread) {
        dispatch_async(dispatch_get_main_queue(), ^{ [self add:view]; });
        return;
    }
    [self.views addObject:view];
    if (self.link == nil) {
        self.last = 0;
        self.link = [CADisplayLink displayLinkWithTarget:self selector:@selector(tick:)];
        [self.link addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    }
}

- (void)remove:(IB27BatteryView *)view {
    [self.views removeObject:view];
    if (self.views.count == 0) {
        [self.link invalidate];
        self.link = nil;
    }
}

- (void)tick:(CADisplayLink *)link {
    CFTimeInterval now = link.timestamp;
    CFTimeInterval dt = self.last > 0 ? now - self.last : 1.0 / 60.0;
    self.last = now;
    for (IB27BatteryView *view in self.views.allObjects) {
        [view step:dt now:now];
        if (![view busy]) {
            [self.views removeObject:view];
        }
    }
    if (self.views.count == 0) {
        [self.link invalidate];
        self.link = nil;
    }
}

@end

typedef struct {
    NSInteger percent;
    BOOL percentKnown, charging, lowPower, showsPercent;
    UIColor *foreground;
} IB27BatteryState;

// What the battery view knows about itself, then what UIDevice knows.
static BOOL IB27ReadBattery(UIView *item, UIView *stock, IB27BatteryState *state) {
    memset((void *)state, 0, sizeof(*state));
    state->foreground = IB27ForegroundColor(item);
    id percent = nil;
    @try {
        percent = [stock valueForKey:@"chargePercent"];
    } @catch (...) {
    }
    NSNumber *captured = objc_getAssociatedObject(stock, &kIB27PctKey);
    if ([captured isKindOfClass:NSNumber.class]) {
        double value = [captured doubleValue];
        double charge = value <= 1.0 ? value * 100 : value;
        state->percent = (NSInteger)lround(MIN(MAX(charge, 0), 100));
        state->percentKnown = YES;
    }
    if (!state->percentKnown && [percent isKindOfClass:NSNumber.class]) {
        double value = [percent doubleValue];
        double charge = value <= 1.0 ? value * 100 : value;
        state->percent = (NSInteger)lround(MIN(MAX(charge, 0), 100));
        state->percentKnown = YES;
    }
    UIDevice *device = UIDevice.currentDevice;
    switch (device.batteryState) {
        case UIDeviceBatteryStateCharging:
            state->charging = YES;
            break;
        case UIDeviceBatteryStateFull:
        case UIDeviceBatteryStateUnplugged:
            state->charging = NO;
            break;
        case UIDeviceBatteryStateUnknown: {
            NSNumber *capturedCharging = objc_getAssociatedObject(stock, &kIB27ChargingKey);
            if ([capturedCharging isKindOfClass:NSNumber.class]) {
                state->charging = capturedCharging.integerValue == 2;
            } else {
                NSInteger chargingState;
                if (IB27Int(stock, @"chargingState", &chargingState)) {
                    state->charging = chargingState == 2;
                }
            }
            break;
        }
    }
    if (!state->percentKnown && device.batteryLevel >= 0) {
        state->percent = (NSInteger)lround(device.batteryLevel * 100);
        state->percentKnown = YES;
    }
    if (!state->percentKnown) {
        NSNumber *capacity = objc_getAssociatedObject(stock, &kIB27CapKey);
        if (capacity != nil) {
            state->percent = capacity.integerValue;
            state->percentKnown = YES;
        }
    }
    if (!state->percentKnown) {
        return NO;
    }
    state->lowPower = NSProcessInfo.processInfo.isLowPowerModeEnabled;
    if (!state->lowPower) {
        NSInteger saver;
        if (IB27Int(stock, @"saverModeActive", &saver)) {
            state->lowPower = saver != 0;
        }
    }
    NSInteger shows;
    if (IB27Int(stock, @"showsPercentage", &shows) || IB27Int(stock, @"showsChargePercent", &shows)) {
        state->showsPercent = shows != 0;
    }
    return YES;
}

static UIView *IB27FindClass(UIView *view, NSString *name, NSInteger depth) {
    if (depth > 2) {
        return nil;
    }
    for (UIView *subview in view.subviews) {
        if ([NSStringFromClass(subview.class) isEqualToString:name]) {
            return subview;
        }
        UIView *found = IB27FindClass(subview, name, depth + 1);
        if (found != nil) {
            return found;
        }
    }
    return nil;
}

static void IB27RefreshBattery(UIView *item) {
    [IB27Batteries addObject:item];
    UIView *stock = IB27FindClass(item, @"_UIBatteryView", 0);
    BOOL stockIsItem = stock == nil; // the item draws its own battery here
    if (stockIsItem) {
        stock = item;
    }
    IB27BatteryView *overlay = objc_getAssociatedObject(item, &kIB27OverlayKey);
    if (!IB27On()) {
        if (overlay != nil) {
            if (!stockIsItem) {
                stock.hidden = NO;
            }
            [overlay removeFromSuperview];
            objc_setAssociatedObject(item, &kIB27OverlayKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [[IB27Ticker shared] remove:overlay];
        }
        return;
    }
    IB27BatteryState state;
    if (!IB27ReadBattery(item, stock, &state)) {
        IB27CountSkip++;
        return; // unreadable this round: iOS's battery stays
    }
    if (overlay == nil) {
        overlay = [[IB27BatteryView alloc] initWithFrame:stock.frame];
        objc_setAssociatedObject(item, &kIB27OverlayKey, overlay, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        [item addSubview:overlay];
        IB27CountBattery++;
    }
    overlay.frame = stockIsItem ? item.bounds : stock.frame;
    overlay.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    [item bringSubviewToFront:overlay];
    if (!stockIsItem) {
        stock.hidden = YES;
    }
    if (!overlay.seeded) {
        overlay.seeded = YES;
        overlay.shown = state.percent;
        overlay.bolt = state.charging ? 1 : 0;
    }
    overlay.target = state.percent;
    overlay.charging = state.charging;
    overlay.lowPower = state.lowPower;
    overlay.showsPercent = state.showsPercent;
    overlay.foreground = state.foreground;
    [overlay syncSubviews];
    [overlay setNeedsLayout];
    [overlay setNeedsDisplay];
    if ([overlay busy]) {
        [[IB27Ticker shared] add:overlay];
    }
}

#pragma mark - Signal and wifi

static void IB27CollectImages(UIView *view, NSMutableArray<UIImageView *> *images, NSInteger depth) {
    if (depth > 3) {
        return;
    }
    for (UIView *subview in view.subviews) {
        if ([subview isKindOfClass:UIImageView.class] && ((UIImageView *)subview).image != nil) {
            [images addObject:(UIImageView *)subview];
        }
        IB27CollectImages(subview, images, depth + 1);
    }
}

// The item's own icon view. For wifi, the icon sits left of the network
// type label, so the leftmost small image is the one to redraw.
static UIImageView *IB27FindIconView(UIView *item, BOOL wifi) {
    NSMutableArray<UIImageView *> *images = [NSMutableArray array];
    IB27CollectImages(item, images, 0);
    UIImageView *best = nil;
    for (UIImageView *imageView in images) {
        if (wifi) {
            CGSize size = imageView.bounds.size;
            if (size.height > 14.5 || size.width > 26 || size.width < 7) {
                continue;
            }
            if (best == nil || imageView.frame.origin.x < best.frame.origin.x) {
                best = imageView;
            }
        } else if (best == nil || imageView.bounds.size.width * imageView.bounds.size.height >
                                      best.bounds.size.width * best.bounds.size.height) {
            best = imageView;
        }
    }
    return best;
}

static NSString *IB27CacheKey(NSString *kind, NSInteger bars, UIColor *color, CGSize size, CGFloat scale) {
    CGFloat red = 1, green = 1, blue = 1, alpha = 1;
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        CGFloat white = 1;
        [color getWhite:&white alpha:&alpha];
        red = green = blue = white;
    }
    return [NSString stringWithFormat:@"%@-%ld-%.2f,%.2f,%.2f-%.1fx%.1f@%.0f", kind, (long)bars, red, green,
                                      blue, size.width, size.height, scale];
}

// iOS's legibility shade under a light glyph (the reverse on a light bar).
static void IB27Shadow(CGContextRef context, UIColor *color) {
    BOOL light = IB27Luminance(color) > 0.5;
    UIColor *shade = light ? [UIColor colorWithWhite:0 alpha:0.4] : [UIColor colorWithWhite:1 alpha:0.45];
    CGContextSetShadowWithColor(context, CGSizeMake(0, 0.6), 1.2, shade.CGColor);
}

// Four capsule bars with fully rounded tops; the ones not reached fade.
static UIImage *IB27SignalImage(NSInteger bars, UIColor *color, CGSize size, CGFloat scale) {
    NSString *key = IB27CacheKey(@"signal", bars, color, size, scale);
    UIImage *hit = IB27Cache[key];
    if (hit != nil) {
        return hit;
    }
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = scale;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef handle = context.CGContext;
        IB27Shadow(handle, color);
        CGFloat gap = size.width * 0.11;
        CGFloat width = (size.width - 3 * gap) / 4;
        CGFloat dot = width * 0.85;
        CGFloat dotGap = size.height * 0.10;
        CGFloat maxBar = size.height - dot - dotGap;
        CGFloat fractions[4] = {0.28, 0.53, 0.76, 1.0};
        for (NSInteger bar = 0; bar < 4; bar++) {
            [[color colorWithAlphaComponent:bar < bars ? 1.0 : 0.35] setFill];
            CGFloat x = bar * (width + gap);
            [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(x + (width - dot) / 2,
                                                                size.height - dot, dot, dot)] fill];
            CGFloat barHeight = MAX(maxBar * fractions[bar], width * 0.6);
            CGRect rect = CGRectMake(x, size.height - dot - dotGap - barHeight, width, barHeight);
            [[UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:width / 2] fill];
        }
    }];
    IB27Cache[key] = image;
    return image;
}

// Three arcs with rounded ends over a dot; the ones not reached fade.
static UIImage *IB27WifiImage(NSInteger bars, UIColor *color, CGSize size, CGFloat scale) {
    NSString *key = IB27CacheKey(@"wifi", bars, color, size, scale);
    UIImage *hit = IB27Cache[key];
    if (hit != nil) {
        return hit;
    }
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = scale;
    format.opaque = NO;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    UIImage *image = [renderer imageWithActions:^(UIGraphicsImageRendererContext *context) {
        CGContextRef handle = context.CGContext;
        IB27Shadow(handle, color);
        CGFloat lineWidth = MAX(1.8, size.height * 0.22);
        CGFloat dotRadius = lineWidth * 0.72;
        CGPoint dot = CGPointMake(size.width / 2, size.height - dotRadius - 0.8);
        CGFloat step = MIN(lineWidth * 1.7, (size.width / 2 - lineWidth - dotRadius - 0.6) / 2);
        step = MAX(step, lineWidth * 1.2);
        for (NSInteger arc = 0; arc < 3; arc++) {
            CGFloat radius = dotRadius + lineWidth * 0.9 + arc * step;
            UIBezierPath *path = [UIBezierPath bezierPath];
            [path addArcWithCenter:dot
                            radius:radius
                        startAngle:-M_PI * 0.80
                          endAngle:-M_PI * 0.20
                         clockwise:YES];
            path.lineWidth = lineWidth;
            path.lineCapStyle = kCGLineCapRound;
            [[color colorWithAlphaComponent:arc < bars ? 1.0 : 0.35] setStroke];
            [path stroke];
        }
        [[color colorWithAlphaComponent:bars > 0 ? 1.0 : 0.35] setFill];
        [[UIBezierPath bezierPathWithArcCenter:dot radius:dotRadius startAngle:0 endAngle:M_PI * 2 clockwise:YES]
            fill];
    }];
    IB27Cache[key] = image;
    return image;
}

// The little spring iOS gives an icon whose level just changed.
static void IB27Pop(UIImageView *imageView) {
    CASpringAnimation *scale = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
    scale.fromValue = @0.82;
    scale.toValue = @1.0;
    scale.stiffness = 340;
    scale.damping = 24;
    scale.mass = 1;
    scale.duration = scale.settlingDuration;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @0.5;
    fade.toValue = @1.0;
    fade.duration = 0.25;
    [imageView.layer addAnimation:scale forKey:@"ib27pop"];
    [imageView.layer addAnimation:fade forKey:@"ib27fade"];
}

static void IB27RefreshIcon(UIView *item, BOOL wifi) {
    [(wifi ? IB27Wifis : IB27Signals) addObject:item];
    UIImageView *imageView = IB27FindIconView(item, wifi);
    if (imageView == nil) {
        return;
    }
    char *originalKey = wifi ? &kIB27WifiOrigKey : &kIB27SignalOrigKey;
    char *barsKey = wifi ? &kIB27WifiBarsKey : &kIB27SignalBarsKey;
    BOOL on = IB27On();
    UIImage *original = objc_getAssociatedObject(item, originalKey);
    if (!on) {
        if (original != nil && imageView.image != original) {
            imageView.image = original;
        }
        objc_setAssociatedObject(item, barsKey, nil, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        return;
    }
    NSInteger bars;
    if (!IB27IntAny(item,
                    wifi ? @[ @"wifiStrengthBars", @"_wifiStrengthBars", @"wifiBars" ]
                         : @[ @"signalStrengthBars", @"_signalStrengthBars", @"numberOfSignalBars" ],
                    &bars)) {
        IB27CountSkip++;
        return;
    }
    bars = wifi ? MIN(MAX(bars, 0), 3) : MIN(MAX(bars, 0), 4);
    CGFloat scale = imageView.window.screen.scale;
    if (scale <= 0) {
        scale = UIScreen.mainScreen.scale;
    }
    if (imageView.bounds.size.width <= 0 || imageView.bounds.size.height <= 0) {
        IB27CountSkip++;
        return;
    }
    UIColor *foreground = IB27ForegroundColor(item);
    UIImage *image = wifi ? IB27WifiImage(bars, foreground, imageView.bounds.size, scale)
                          : IB27SignalImage(bars, foreground, imageView.bounds.size, scale);
    if (image == nil || imageView.image == image) {
        return;
    }
    if (original == nil) {
        objc_setAssociatedObject(item, originalKey, imageView.image, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    NSNumber *previous = objc_getAssociatedObject(item, barsKey);
    imageView.image = image;
    objc_setAssociatedObject(item, barsKey, @(bars), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (wifi) {
        IB27CountWifi++;
    } else {
        IB27CountSignal++;
    }
    if (previous != nil && previous.integerValue != bars && imageView.window != nil) {
        IB27Pop(imageView);
    }
}

#pragma mark - Hooks

// The item classes go by different spellings per bar and iOS: UIKit's in
// apps, SystemStatusUI's in SpringBoard, underscored on iOS 16. Hook every
// spelling that resolves; the scan below needs no names at all.
static NSArray<Class> *IB27ItemClasses(NSString *kind) {
    NSMutableArray<Class> *classes = [NSMutableArray array];
    for (NSString *prefix in @[ @"UIStatusBar", @"_UIStatusBar", @"STUIStatusBar", @"SBUIStatusBar" ]) {
        Class cls = objc_getClass([NSString stringWithFormat:@"%@%@ItemView", prefix, kind].UTF8String);
        if (cls != Nil && ![classes containsObject:cls]) {
            [classes addObject:cls];
        }
    }
    return classes;
}

static void IB27ScanView(UIView *view, NSInteger depth) {
    if (depth > 4) {
        return;
    }
    if (depth == 0) {
        IB27CountScan++;
    }
    NSString *name = NSStringFromClass(view.class);
    if ([name containsString:@"BatteryItem"]) {
        IB27RefreshBattery(view);
    } else if ([name containsString:@"SignalStrengthItem"]) {
        IB27RefreshIcon(view, NO);
    } else if ([name containsString:@"DataNetworkItem"]) {
        IB27RefreshIcon(view, YES);
    }
    for (UIView *subview in view.subviews) {
        IB27ScanView(subview, depth + 1);
    }
}

// iOS first, ours after: by then the item shows its current state.
static void IB27HookLayout(Class cls, void (^work)(UIView *)) {
    if (cls == Nil) {
        return;
    }
    SEL selector = @selector(layoutSubviews);
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        return;
    }
    IMP original = method_getImplementation(method);
    IBHook(cls, selector, imp_implementationWithBlock(^(UIView *view) {
               ((void (*)(UIView *, SEL))original)(view, selector);
               work(view);
           }), NULL);
}

static void (*IB27OrigBatteryUpdate)(id, SEL, id, NSInteger);
static void IB27BatteryUpdate(id self, SEL _cmd, id data, NSInteger actions) {
    IB27OrigBatteryUpdate(self, _cmd, data, actions);
    if ([self isKindOfClass:UIView.class]) {
        IB27RefreshBattery((UIView *)self);
    }
}

static void (*IB27OrigSignalUpdate)(id, SEL, id, NSInteger);
static void IB27SignalUpdate(id self, SEL _cmd, id data, NSInteger actions) {
    IB27OrigSignalUpdate(self, _cmd, data, actions);
    if ([self isKindOfClass:UIView.class]) {
        IB27RefreshIcon((UIView *)self, NO);
    }
}

static void (*IB27OrigWifiUpdate)(id, SEL, id, NSInteger);
static void IB27WifiUpdate(id self, SEL _cmd, id data, NSInteger actions) {
    IB27OrigWifiUpdate(self, _cmd, data, actions);
    if ([self isKindOfClass:UIView.class]) {
        IB27RefreshIcon((UIView *)self, YES);
    }
}

static void (*IB27OrigDrawInsides)(id, SEL, CGSize, NSInteger, NSInteger);
static void IB27DrawInsides(id self, SEL _cmd, CGSize size, NSInteger capacity, NSInteger style) {
    (void)style;
    IB27OrigDrawInsides(self, _cmd, size, capacity, style);
    if (capacity < 0 || capacity > 100 || ![self isKindOfClass:UIView.class]) {
        return;
    }
    // The classic drawing knows the charge even where the modern
    // properties cannot be read; kept as a fallback for later rounds.
    objc_setAssociatedObject(self, &kIB27CapKey, @(capacity), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    UIView *parent = [(UIView *)self superview];
    if ([parent isKindOfClass:UIView.class]) {
        IB27RefreshBattery(parent);
    }
}

// SpringBoard keeps no readable charge on the battery view and answers
// UIDevice with "unknown", so the values are taken as iOS sets them.
static void (*IB27OrigSetChargePercent)(id, SEL, id);
static void IB27SetChargePercent(id self, SEL _cmd, id percent) {
    IB27OrigSetChargePercent(self, _cmd, percent);
    if ([percent isKindOfClass:NSNumber.class] && [self isKindOfClass:UIView.class]) {
        objc_setAssociatedObject(self, &kIB27PctKey, percent, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *parent = [(UIView *)self superview];
        if ([parent isKindOfClass:UIView.class]) {
            IB27RefreshBattery(parent);
        }
    }
}

static void (*IB27OrigSetChargingState)(id, SEL, NSInteger);
static void IB27SetChargingState(id self, SEL _cmd, NSInteger chargingState) {
    IB27OrigSetChargingState(self, _cmd, chargingState);
    if ([self isKindOfClass:UIView.class]) {
        objc_setAssociatedObject(self, &kIB27ChargingKey, @(chargingState), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        UIView *parent = [(UIView *)self superview];
        if ([parent isKindOfClass:UIView.class]) {
            IB27RefreshBattery(parent);
        }
    }
}

static BOOL IB27HookUpdate(NSString *kind, IMP replacement, IMP *original) {
    BOOL hooked = NO;
    for (Class cls in IB27ItemClasses(kind)) {
        if (!hooked) {
            hooked = IBTryHook(NSStringFromClass(cls).UTF8String, "updateForNewData:actions:", "v:@q",
                               replacement, original);
        }
    }
    return hooked;
}

void IBHookStatusBar27(void) {
    @autoreleasepool {
        IB27Batteries = [NSHashTable weakObjectsHashTable];
        IB27Signals = [NSHashTable weakObjectsHashTable];
        IB27Wifis = [NSHashTable weakObjectsHashTable];
        IB27Cache = [NSMutableDictionary dictionary];
        // The guard's own bookkeeping, read here because SpringBoard reads
        // it later; two unproven launches in a row keep this off everywhere.
        NSDictionary *guard = [NSDictionary dictionaryWithContentsOfFile:IB_GUARD_PATH];
        IB27Tripped = [guard[@"tripped"] boolValue] || [guard[@"pending"] integerValue] >= 2 ||
                      IBNewFeaturesOff();
        if (IB27Tripped) {
            return;
        }
        UIDevice.currentDevice.batteryMonitoringEnabled = YES;
        // SpringBoard's own bar loads its classes separately; have them
        // here so its bar can be hooked and scanned too.
        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            dlopen("/System/Library/PrivateFrameworks/SystemStatusUI.framework/SystemStatusUI", RTLD_LAZY);
            dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_LAZY);
        }
        NSMutableArray<NSString *> *found = [NSMutableArray array];
        for (Class cls in IB27ItemClasses(@"Battery")) {
            IB27HookLayout(cls, ^(UIView *view) { IB27RefreshBattery(view); });
            [found addObject:NSStringFromClass(cls)];
        }
        for (Class cls in IB27ItemClasses(@"SignalStrength")) {
            IB27HookLayout(cls, ^(UIView *view) { IB27RefreshIcon(view, NO); });
            [found addObject:NSStringFromClass(cls)];
        }
        for (Class cls in IB27ItemClasses(@"DataNetwork")) {
            IB27HookLayout(cls, ^(UIView *view) { IB27RefreshIcon(view, YES); });
            [found addObject:NSStringFromClass(cls)];
        }
        IB27FoundClasses = found.count > 0 ? [found componentsJoinedByString:@", "] : @"không có class";
        NSMutableArray<Class> *bars = [NSMutableArray array];
        for (NSString *name in @[ @"_UIStatusBar", @"STUIStatusBar", @"CCUIStatusBar" ]) {
            Class cls = objc_getClass(name.UTF8String);
            if (cls != Nil) {
                [bars addObject:cls];
            }
        }
        for (Class cls in bars) {
            IB27HookLayout(cls, ^(UIView *view) { IB27ScanView(view, 0); });
        }
        IB27HookedBatteryUpdate = IB27HookUpdate(@"Battery", (IMP)IB27BatteryUpdate, (IMP *)&IB27OrigBatteryUpdate);
        IB27HookedSignalUpdate =
            IB27HookUpdate(@"SignalStrength", (IMP)IB27SignalUpdate, (IMP *)&IB27OrigSignalUpdate);
        IB27HookedWifiUpdate = IB27HookUpdate(@"DataNetwork", (IMP)IB27WifiUpdate, (IMP *)&IB27OrigWifiUpdate);
        IB27HookedDraw = IBTryHook("_UIBatteryView", "drawBatteryInsidesWithSize:capacity:style:", "v:{qq",
                                   (IMP)IB27DrawInsides, (IMP *)&IB27OrigDrawInsides);
        IB27HookedSetPercent = IBTryHook("_UIBatteryView", "setChargePercent:", "v:@",
                                         (IMP)IB27SetChargePercent, (IMP *)&IB27OrigSetChargePercent);
        IB27HookedSetCharging = IBTryHook("_UIBatteryView", "setChargingState:", "v:q",
                                          (IMP)IB27SetChargingState, (IMP *)&IB27OrigSetChargingState);
        // Settings changed: every known item re-reads its switch at once.
        static int token;
        notify_register_dispatch(IB_PREFS_NOTIFICATION, &token, dispatch_get_main_queue(), ^(int noteToken) {
            (void)noteToken;
            for (UIView *item in IB27Batteries.allObjects) {
                IB27RefreshBattery(item);
            }
            for (UIView *item in IB27Signals.allObjects) {
                IB27RefreshIcon(item, NO);
            }
            for (UIView *item in IB27Wifis.allObjects) {
                IB27RefreshIcon(item, YES);
            }
        });
    }
}

void IBReportStatusBar27(NSMutableString *report) {
    [report appendFormat:@"Thanh trạng thái iOS 27: guard %@, pin %ld, sóng %ld, wifi %ld, bỏ qua %ld, "
                         @"quét %ld; hooks %d/%d/%d, vẽ pin %d, gài pin %d/%d; class: %@\n",
             IB27Tripped ? @"bật (tính năng tắt)" : @"tắt", (long)IB27CountBattery, (long)IB27CountSignal,
             (long)IB27CountWifi, (long)IB27CountSkip, (long)IB27CountScan, IB27HookedBatteryUpdate,
             IB27HookedSignalUpdate, IB27HookedWifiUpdate, IB27HookedDraw, IB27HookedSetPercent, IB27HookedSetCharging,
             IB27FoundClasses ?: @"-"];
}
