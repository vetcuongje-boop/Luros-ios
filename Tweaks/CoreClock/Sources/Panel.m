// SPDX-License-Identifier: MIT
//
// CoreClock: a floating panel in SpringBoard with the clock and load of every
// CPU core and of the GPU, and what the rest of the phone is doing.
//
// It hooks nothing: the dylib is loaded into SpringBoard and adds one window.
// It also passes the performance mode on to Power.m, in thermalmonitord.
//
// Drag: move. Tap: full / one line. Long press: copy the diagnostic report,
// also written to /var/mobile/Documents/CoreClock.txt.
#import <UIKit/UIKit.h>
#import <notify.h>
#import <os/log.h>

#import "CCCheck.h"
#import "CCForce.h"
#import "CCGovernor.h"
#import "CCPrefs.h"
#import "CCSampler.h"

static NSString *const CCReportPath = @"/var/mobile/Documents/CoreClock.txt";

// MARK: - Drawing

typedef struct {
    double scale, background, text, corner;
    CGFloat pixels;  // per point
    CGSize screen;
} CCLook;

static UIColor *ColorOf(unsigned rgba, double alpha) {
    return [UIColor colorWithRed:(rgba >> 24) / 255.0
                           green:(rgba >> 16 & 255) / 255.0
                            blue:(rgba >> 8 & 255) / 255.0
                           alpha:(rgba & 255) / 255.0 * alpha];
}

static void DrawText(const CCOp *op, const CCLook *look) {
    const UIFontWeight weights[] = {UIFontWeightMedium, UIFontWeightSemibold, UIFontWeightBold};
    NSString *text = @(op->text);
    UIFont *font = [UIFont monospacedDigitSystemFontOfSize:op->size weight:weights[op->weight]];
    CGFloat width = [text sizeWithAttributes:@{NSFontAttributeName : font}].width;
    if (op->w > 0 && width > op->w) {
        font = [font fontWithSize:op->size * op->w / width];
        width = op->w;
    }
    CGFloat x = op->align == CCLeft ? op->x : op->align == CCRight ? op->x - width : op->x - width / 2;
    // `y` is the middle of the capitals.
    [text drawAtPoint:CGPointMake(x, op->y + font.capHeight / 2 - font.ascender)
        withAttributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : ColorOf(op->color, look->text)}];
}

static void DrawIcon(const CCOp *op, const CCLook *look) {
    static NSCache<NSString *, UIImage *> *images;
    if (images == nil) images = [NSCache new];
    // The size is part of the symbol: asked for as large as it ends up.
    double points = op->size * look->scale;
    NSString *key = [NSString stringWithFormat:@"%s %x %.1f", op->text, op->color, points];
    UIImage *image = [images objectForKey:key];
    if (image == nil) {
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:points weight:UIImageSymbolWeightSemibold];
        image = [[UIImage systemImageNamed:@(op->text) withConfiguration:configuration]
            imageWithTintColor:ColorOf(op->color, 1)
                 renderingMode:UIImageRenderingModeAlwaysOriginal];
        if (image == nil || image.size.height <= 0) return;
        [images setObject:image forKey:key];
    }
    CGFloat fit = MIN(op->size / image.size.height, op->size * 1.25 / image.size.width);
    CGSize size = CGSizeMake(image.size.width * fit, image.size.height * fit);
    [image drawInRect:CGRectMake(op->x - size.width / 2, op->y - size.height / 2, size.width, size.height)
            blendMode:kCGBlendModeNormal
                alpha:look->text];
}

/// Runs on the sampler's queue, so SpringBoard's main thread only swaps an image.
static UIImage *Draw(const CCScene *scene, const CCLook *wanted) {
    CCLook look = *wanted;
    // Never larger than the screen, whatever the scale.
    look.scale = MIN(look.scale, MIN(look.screen.width / scene->width, look.screen.height / scene->height));
    CGSize size = CGSizeMake(ceil(scene->width * look.scale), ceil(scene->height * look.scale));
    UIGraphicsImageRendererFormat *format = [UIGraphicsImageRendererFormat new];
    format.scale = look.pixels;
    format.opaque = NO;
    format.preferredRange = UIGraphicsImageRendererFormatRangeStandard;
    UIGraphicsImageRenderer *renderer = [[UIGraphicsImageRenderer alloc] initWithSize:size format:format];
    return [renderer imageWithActions:^(UIGraphicsImageRendererContext *renderContext) {
        CGContextRef context = renderContext.CGContext;
        CGRect bounds = CGRectMake(0, 0, size.width, size.height);
        CGFloat corner = MIN(look.corner, MIN(size.width, size.height) / 2);
        [ColorOf(0x0B0E15FF, look.background) setFill];
        [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:corner] fill];
        UIBezierPath *edge = [UIBezierPath bezierPathWithRoundedRect:CGRectInset(bounds, 0.5, 0.5)
                                                        cornerRadius:MAX(0, corner - 0.5)];
        [ColorOf(0xFFFFFF2E, look.background) setStroke];
        [edge stroke];
        // Nothing shows outside the rounded corners.
        [[UIBezierPath bezierPathWithRoundedRect:bounds cornerRadius:corner] addClip];

        CGContextScaleCTM(context, look.scale, look.scale);
        // Over a thin background the numbers need an edge of their own.
        bool shadow = look.background < 0.5;
        for (int i = 0; i < scene->count; i++) {
            const CCOp *op = &scene->ops[i];
            if (op->kind == CCOpCard || op->kind == CCOpBar) {
                double alpha = op->kind == CCOpBar ? look.text : MIN(1, look.background * 1.4);
                [ColorOf(op->color, alpha) setFill];
                [[UIBezierPath bezierPathWithRoundedRect:CGRectMake(op->x, op->y, op->w, op->h)
                                            cornerRadius:MIN(op->size, MIN(op->w, op->h) / 2)] fill];
                continue;
            }
            CGContextSaveGState(context);
            if (shadow) CGContextSetShadowWithColor(context, CGSizeZero, 3, UIColor.blackColor.CGColor);
            if (op->kind == CCOpText) DrawText(op, &look);
            else DrawIcon(op, &look);
            CGContextRestoreGState(context);
        }
    }];
}

static void NoticeScene(CCScene *scene, const char *text) {
    scene->count = 0;
    scene->width = 170;
    scene->height = 34;
    CCIcon(scene, 20, 17, 15, CCColorE, "cpu.fill");
    CCText(scene, 34, 17, 12, 2, CCLeft, CCWhite, text);
}

// MARK: - Window

// The window is only as large as the panel, so touches beside it go to whatever
// is underneath.
@interface CCWindow : UIWindow
@end
@implementation CCWindow
- (BOOL)canBecomeKeyWindow {
    return NO;
}
// UIKit's own switch for a window that also draws over the lock screen.
- (BOOL)_shouldCreateContextAsSecure {
    return YES;
}
@end

@interface CCRootController : UIViewController
@end
@implementation CCRootController
- (BOOL)shouldAutorotate {
    return NO;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskPortrait;
}
@end

// MARK: - Panel

@interface CCPanel : NSObject
+ (instancetype)shared;
- (void)start;
@end

@implementation CCPanel {
    CCWindow *_window;
    UIImageView *_view;
    dispatch_queue_t _queue;
    NSUserDefaults *_defaults;
    CGPoint _origin;  // where it was put; the window is kept on screen
    CGPoint _grab;
    bool _enabled, _locked, _blanked, _dragging;
    CCPowerRequest _power;
    double _saverClock;
    double _interval;

    // On the main queue; the timer is running when it is not nil.
    dispatch_source_t _timer;
    double _timerInterval;

    // On `_queue`.
    CCSampler *_sampler;
    NSDictionary<NSString *, NSNumber *> *_options;
    CCLook _look;
    CCModel _model;
    bool _hasModel;
    NSString *_notice;
}

+ (instancetype)shared {
    static CCPanel *panel;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        panel = [self new];
    });
    return panel;
}

- (void)start {
    if (_window != nil) return;
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (![candidate isKindOfClass:UIWindowScene.class]) continue;
        if (((UIWindowScene *)candidate).screen == UIScreen.mainScreen) {
            scene = (UIWindowScene *)candidate;
            break;
        }
    }
    if (scene == nil) {
        // SpringBoard has not connected its scene yet.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self start];
        });
        return;
    }

    _defaults = [[NSUserDefaults alloc] initWithSuiteName:@CC_PACKAGE_ID];
    // Above the loops of CCForce.m, or the numbers would come late.
    dispatch_queue_attr_t attributes =
        dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_USER_INITIATED, 0);
    _queue = dispatch_queue_create(CC_PACKAGE_ID ".sampler", attributes);
    [self buildWindowInScene:scene];
    dispatch_async(_queue, ^{
        self->_sampler = [CCSampler new];
        [self->_sampler prepare];
        NSString *report = [self->_sampler report];
        [report writeToFile:CCReportPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    });
    [self readSettings];
    int token = 0;
    notify_register_dispatch(CC_CHANGED, &token, dispatch_get_main_queue(), ^(int changed) {
        (void)changed;
        [self readSettings];
    });
    notify_register_dispatch(CC_CHECK_START, &token, dispatch_get_main_queue(), ^(int asked) {
        (void)asked;
        CCRunCheck(CCPref(@"mode").intValue);
    });
    [self watchScreen];
}

- (void)buildWindowInScene:(UIWindowScene *)scene {
    _window = [[CCWindow alloc] initWithWindowScene:scene];
    _window.windowLevel = UIWindowLevelStatusBar + 1000;
    _window.backgroundColor = UIColor.clearColor;
    _window.rootViewController = [CCRootController new];
    UIView *root = _window.rootViewController.view;
    root.backgroundColor = UIColor.clearColor;
    _view = [UIImageView new];
    [root addSubview:_view];
    [root addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [root addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggle)]];
    [root addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyReport:)]];
    _window.frame = CGRectMake(8, 50, 10, 10);
}

// MARK: Settings

static double Limited(NSNumber *value, double low, double high) {
    double number = value.doubleValue;
    return isfinite(number) ? MIN(MAX(number, low), high) : low;
}

- (void)readSettings {
    CFPreferencesAppSynchronize(CFSTR(CC_PACKAGE_ID));
    NSMutableDictionary<NSString *, NSNumber *> *options = [NSMutableDictionary dictionary];
    for (NSString *key in CCDefaults()) options[key] = CCPref(key);
    _power = CCWantedPower();
    _saverClock = Limited(options[@"saverClock"], 300, 6000);
    CCSetPowerState(CC_FPS, _power.mode == CCModeSaver && options[@"saver30"].boolValue ? 30 : 0);
    _enabled = options[@"enabled"].boolValue;
    _locked = options[@"locked"].boolValue;
    _interval = Limited(options[@"interval"], 0.1, 5);
    UIScreen *screen = UIScreen.mainScreen;
    CCLook look = {
        .scale = Limited(options[@"scale"], 0.5, 2),
        .background = Limited(options[@"background"], 0, 1),
        .text = Limited(options[@"text"], 0.1, 1),
        .corner = Limited(options[@"corner"], 0, 40),
        .pixels = screen.scale,
        .screen = CGSizeMake(MIN(screen.bounds.size.width, screen.bounds.size.height),
                             MAX(screen.bounds.size.width, screen.bounds.size.height)),
    };
    NSArray<NSNumber *> *saved = [_defaults arrayForKey:@"origin"];
    _origin = saved.count == 2 ? CGPointMake(saved[0].doubleValue, saved[1].doubleValue) : CGPointMake(8, 50);

    dispatch_async(_queue, ^{
        // What is measured changed, not only how it looks: read again from zero.
        bool measures = false;
        for (NSString *key in options) {
            if (([key hasPrefix:@"show"] || [key isEqualToString:@"compact"]) &&
                ![options[key] isEqual:self->_options[key]]) {
                measures = true;
            }
        }
        self->_options = options;
        self->_look = look;
        if (measures) {
            [self->_sampler reset];
            CCModel model;
            if ([self->_sampler sampleInto:&model options:options]) {
                self->_model = model;
                self->_hasModel = true;
            } else if (self->_hasModel) {
                // The numbers follow after one interval; the layout does not wait.
                [self keepNumbersIn:&model];
                self->_model = model;
            }
        }
        [self redraw];
    });
    [self update];
}

/// The last CPU and GPU numbers, in a model that has none yet.
- (void)keepNumbersIn:(CCModel *)model {
    CCModel old = _model;
    if (model->cpu && old.coreCount > 0) {
        memcpy(model->cores, old.cores, sizeof(old.cores));
        model->coreCount = old.coreCount;
        model->efficiency = old.efficiency;
        model->performance = old.performance;
        model->cpuLoad = old.cpuLoad;
        model->topE = old.topE;
        model->topP = old.topP;
    }
    if (model->gpu && old.graphics.name[0]) model->graphics = old.graphics;
}

// MARK: Timer: nothing is read while the screen is off or the panel hidden

- (void)watchScreen {
    int token = 0;
    uint32_t status = notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token,
                                               dispatch_get_main_queue(), ^(int changed) {
                                                   uint64_t blanked = 0;
                                                   notify_get_state(changed, &blanked);
                                                   self->_blanked = blanked != 0;
                                                   [self update];
                                               });
    uint64_t blanked = 0;
    if (status == NOTIFY_STATUS_OK) notify_get_state(token, &blanked);
    _blanked = blanked != 0;
    [self update];
}

- (void)update {
    CCForceCores(_power.mode == CCModeForce && !_blanked);
    CCGovern(_power, _saverClock, !_blanked);
    if (_window.hidden == _enabled) _window.hidden = !_enabled;
    [self place];
    bool running = _enabled && !_blanked;
    if (running && _timer != nil && _timerInterval == _interval) return;
    bool resumed = _timer == nil;
    if (_timer != nil) dispatch_source_cancel(_timer);
    _timer = nil;
    if (!running) return;

    _timerInterval = _interval;
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    uint64_t step = (uint64_t)(_interval * NSEC_PER_SEC);
    // After a pause the first reading only starts the count.
    dispatch_source_set_timer(_timer, dispatch_time(DISPATCH_TIME_NOW, resumed ? 0 : (int64_t)step), step, step / 50);
    if (resumed) {
        dispatch_async(_queue, ^{
            [self->_sampler reset];
        });
    }
    dispatch_source_set_event_handler(_timer, ^{
        @autoreleasepool {
            CCModel model;
            if (![self->_sampler sampleInto:&model options:self->_options]) return;
            self->_model = model;
            self->_hasModel = true;
            [self redraw];
        }
    });
    dispatch_resume(_timer);
}

/// On `_queue`.
- (void)redraw {
    static CCScene scene;
    if (_notice != nil) NoticeScene(&scene, _notice.UTF8String);
    else if (!_hasModel) NoticeScene(&scene, "CoreClock…");
    else CCLayout(&_model, &scene);
    UIImage *image = Draw(&scene, &_look);
    dispatch_async(dispatch_get_main_queue(), ^{
        self->_view.image = image;
        [self place];
    });
}

- (void)place {
    CGSize size = _view.image.size, screen = UIScreen.mainScreen.bounds.size;
    if (size.width <= 0) return;
    CGPoint origin = _dragging ? _window.frame.origin : _origin;
    CGRect frame = {{MAX(0, MIN(origin.x, screen.width - size.width)), MAX(0, MIN(origin.y, screen.height - size.height))},
                    size};
    if (!CGRectEqualToRect(frame, _window.frame)) _window.frame = frame;
    if (!CGSizeEqualToSize(_view.frame.size, size)) _view.frame = CGRectMake(0, 0, size.width, size.height);
}

// MARK: Gestures

- (void)drag:(UIPanGestureRecognizer *)gesture {
    if (_locked) return;
    // The window moves under the finger, so the distance still to go is how
    // far the finger is from where it first touched the panel.
    CGPoint touch = [gesture locationInView:_window];
    if (gesture.state == UIGestureRecognizerStateBegan) {
        _grab = touch;
        _dragging = true;
    }
    if (!_dragging) return;
    CGRect frame = _window.frame;
    frame.origin.x += touch.x - _grab.x;
    frame.origin.y += touch.y - _grab.y;
    _window.frame = frame;
    [self place];
    if (gesture.state >= UIGestureRecognizerStateEnded) {
        _origin = _window.frame.origin;
        _dragging = false;
        [_defaults setObject:@[ @(_origin.x), @(_origin.y) ] forKey:@"origin"];
    }
}

- (void)toggle {
    CCSetPref(@"compact", @(!CCPref(@"compact").boolValue));
}

- (void)copyReport:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan) return;
    dispatch_async(_queue, ^{
        if (self->_notice != nil) return;
        self->_notice = @"Đang đọc…";
        [self redraw];
        NSMutableString *report = [[self->_sampler report] mutableCopy];
        [report appendFormat:@"\n[check] first, P, E, P and E by iOS; way %d\n", CCForceWay()];
        for (int mode = CCModeNormal; mode <= CCModeForce; mode++) {
            NSArray *result = CFBridgingRelease(
                CFPreferencesCopyAppValue((__bridge CFStringRef)CCCheckKey(mode), CFSTR(CC_PACKAGE_ID)));
            if ([result isKindOfClass:NSArray.class]) {
                [report appendFormat:@"mode %d: %@\n", mode, [result componentsJoinedByString:@" "]];
            }
        }
        [report writeToFile:CCReportPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        self->_notice = @"Đã copy báo cáo";
        [self redraw];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIPasteboard.generalPasteboard.string = report;
        });
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), self->_queue, ^{
            self->_notice = nil;
            [self redraw];
        });
    });
}

@end

// MARK: - Entry

__attribute__((constructor)) static void TweakInitialize(void) {
    if (strcmp(getprogname(), "SpringBoard") != 0) return;
    os_log(OS_LOG_DEFAULT, "CoreClock %{public}s loaded", CC_VERSION);
    // The main queue runs once SpringBoard's run loop does; `start` waits for
    // its scene if that takes longer.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [CCPanel.shared start];
    });
}
