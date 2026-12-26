// SPDX-License-Identifier: MIT
//
// What the tweak draws itself, in a window just above the island's: the
// flashlight in the island, low battery where iOS does not show it there, and
// the camera and mic dot moved below the notch. iOS's own dot stays where it
// is; this only shows it again where the notch does not cover it.
#import "Extras.h"
#import "Keys.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static const CGFloat IBPillEar = 44;     // of the flashlight pill, past the notch
static const CGFloat IBPanelHeight = 118; // of the open flashlight
static const CGFloat IBBatteryHeight = 148;
static const CGFloat IBDragFull = 150; // points of a drag from off to full

typedef NS_ENUM(NSInteger, IBPanel) { IBPanelNone, IBPanelFlashlight, IBPanelBattery };

static IBPanel IBOpen = IBPanelNone;
static BOOL IBTorchOn = NO;
static CGFloat IBTorchLevel = 0; // 0 to 1
static BOOL IBSensorActive = NO; // camera or mic
static BOOL IBSensorMic = NO;
static NSUInteger IBTorchNews = 0, IBSensorNews = 0, IBBatteryNews = 0; // for the report
static BOOL IBNativeTorch = NO; // iOS 17 and later show the flashlight in the island

static void IBTouchFeedback(void) {
    if (!IBSettingBool(kIBHaptic)) {
        return;
    }
    static UIImpactFeedbackGenerator *haptic;
    if (haptic == nil) {
        haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }
    [haptic impactOccurred];
}

#pragma mark - A white ring about a dot

@interface IBRingView : UIView
@end

@implementation IBRingView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        self.layer.borderColor = UIColor.whiteColor.CGColor;
        self.layer.borderWidth = 1.25;
        self.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    self.layer.cornerRadius = self.bounds.size.width / 2;
}

@end

#pragma mark - The flashlight controller

static id IBTorchController(void) {
    Class cls = objc_getClass("SBUIFlashlightController");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    return [cls respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(cls, shared) : nil;
}

static CGFloat IBTorchRead(NSUInteger level) {
    id controller = IBTorchController();
    SEL intensity = NSSelectorFromString(@"intensity");
    float value = 0;
    if ([controller respondsToSelector:intensity]) {
        value = ((float (*)(id, SEL))objc_msgSend)(controller, intensity);
    }
    return value > 0 ? MIN(value, 1) : MIN(level / 4.0, 1);
}

static void IBTorchSet(CGFloat level) {
    id controller = IBTorchController();
    SEL direct = NSSelectorFromString(@"_setFlashlightLevel:");
    SEL steps = NSSelectorFromString(@"setLevel:");
    if ([controller respondsToSelector:direct]) {
        ((void (*)(id, SEL, float))objc_msgSend)(controller, direct, (float)level);
    } else if ([controller respondsToSelector:steps]) {
        ((void (*)(id, SEL, NSUInteger))objc_msgSend)(controller, steps, (NSUInteger)ceil(level * 4));
    }
}

static void IBTorchOff(void) {
    id controller = IBTorchController();
    SEL off = NSSelectorFromString(@"turnFlashlightOffForReason:");
    if ([controller respondsToSelector:off]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, off, @"com.vetcuongje.island14");
    } else {
        IBTorchSet(0);
    }
}

#pragma mark - Views

static UILabel *IBLabel(UIView *into, CGRect frame, UIFont *font, UIColor *color) {
    UILabel *label = [[UILabel alloc] initWithFrame:frame];
    label.font = font;
    label.textColor = color;
    label.adjustsFontSizeToFitWidth = YES;
    [into addSubview:label];
    return label;
}

static UIImageView *IBSymbol(UIView *into, NSString *name, CGFloat size, UIColor *color) {
    UIImageSymbolConfiguration *configuration = [UIImageSymbolConfiguration configurationWithPointSize:size
                                                                                                weight:UIImageSymbolWeightSemibold];
    UIImageView *view = [[UIImageView alloc] initWithImage:[UIImage systemImageNamed:name
                                                                   withConfiguration:configuration]];
    view.tintColor = color;
    view.contentMode = UIViewContentModeCenter;
    [into addSubview:view];
    return view;
}

static void IBFill(UIView *view) {
    view.backgroundColor = IBIslandColor() ?: UIColor.blackColor;
    view.layer.cornerCurve = kCACornerCurveContinuous;
    view.clipsToBounds = YES;
}

// The closed flashlight: an icon and its brightness beside the notch, or a
// circle beside an island that shows something else.
@interface IBPillView : UIView
@property (nonatomic) UIImageView *icon;
@property (nonatomic) UILabel *percent;
@end

@implementation IBPillView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        _icon = IBSymbol(self, @"flashlight.on.fill", 16, UIColor.systemYellowColor);
        _percent = IBLabel(self, CGRectZero, [UIFont monospacedDigitSystemFontOfSize:14 weight:UIFontWeightSemibold],
                           UIColor.whiteColor);
        _percent.textAlignment = NSTextAlignmentCenter;
    }
    return self;
}

- (void)layoutSubviews {
    [super layoutSubviews];
    CGFloat width = self.bounds.size.width, height = self.bounds.size.height;
    BOOL round = width < height + 4;
    self.icon.frame = round ? self.bounds : CGRectMake(4, 0, IBPillEar, height);
    self.percent.frame = CGRectMake(width - IBPillEar - 2, 0, IBPillEar, height);
    self.percent.alpha = round ? 0 : 1;
    self.layer.cornerRadius = height / 2;
}

@end

// The open flashlight: its beam, brightness under a finger, and off.
// The flashlight panel as iOS 18 shows it in the island (the experience
// Flashlight18 by ba31k brings to older phones): a glowing lamp, its level,
// and a slider at the right.
@interface IBTorchPanel : UIView
@property (nonatomic) UILabel *percent;
@property (nonatomic) CAShapeLayer *lamp;
@property (nonatomic) CAGradientLayer *beam;
@property (nonatomic) CGFloat level;
@end

@implementation IBTorchPanel {
    CGRect _track; // the slider's, in the panel
    CGFloat _startLevel;
    NSInteger _step;
    CFTimeInterval _sent;
}

- (instancetype)initWithFrame:(CGRect)frame lampY:(CGFloat)lampY {
    if ((self = [super initWithFrame:frame])) {
        CGFloat width = frame.size.width, middle = width / 2;
        IBLabel(self, CGRectMake(104, 30, 110, 20), [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold],
                [UIColor colorWithWhite:1 alpha:0.75]).text = @"Đèn pin";
        _percent = IBLabel(self, CGRectMake(104, 50, 110, 40),
                           [UIFont monospacedDigitSystemFontOfSize:34 weight:UIFontWeightBold], UIColor.whiteColor);

        UIButton *off = [UIButton buttonWithType:UIButtonTypeSystem];
        off.frame = CGRectMake(width - 78, frame.size.height / 2 - 27, 54, 54);
        off.backgroundColor = [UIColor colorWithWhite:1 alpha:0.16];
        off.layer.cornerRadius = 27;
        off.tintColor = UIColor.whiteColor;
        [off setImage:[UIImage systemImageNamed:@"power"
                              withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:20
                                                                                                weight:UIImageSymbolWeightBold]]
             forState:UIControlStateNormal];
        [off addTarget:self action:@selector(turnOff) forControlEvents:UIControlEventTouchUpInside];
        [self addSubview:off];

        // The glow about the lamp, as bright as the level; at the right, the
        // slider: a capsule track, filled from the bottom to the level.
        _beam = [CAGradientLayer layer];
        _beam.type = kCAGradientLayerRadial;
        _beam.frame = CGRectMake(2, frame.size.height / 2 - 56, 112, 112);
        _beam.colors = @[ (id)[UIColor colorWithRed:1 green:0.92 blue:0.62 alpha:0.95].CGColor,
                          (id)[UIColor colorWithRed:1 green:0.92 blue:0.62 alpha:0].CGColor ];
        _beam.startPoint = CGPointMake(0.5, 0.5);
        _beam.endPoint = CGPointMake(1, 1);
        [self.layer addSublayer:_beam];

        UIImage *glyph = [UIImage systemImageNamed:@"flashlight.on.fill"
                                  withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:34
                                                                                                   weight:UIImageSymbolWeightSemibold]]
                             ?: [UIImage systemImageNamed:@"bolt.fill"
                                          withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:34
                                                                                                           weight:UIImageSymbolWeightSemibold]];
        UIImageView *icon = [[UIImageView alloc] initWithImage:glyph];
        icon.frame = CGRectMake(38, frame.size.height / 2 - 20, 40, 40);
        icon.tintColor = [UIColor colorWithRed:1 green:0.97 blue:0.85 alpha:1];
        icon.contentMode = UIViewContentModeCenter;
        [self addSubview:icon];

        _track = CGRectMake(width - 168, 21, 30, frame.size.height - 42);
        CAShapeLayer *track = [CAShapeLayer layer];
        track.path = [UIBezierPath bezierPathWithRoundedRect:_track cornerRadius:_track.size.width / 2].CGPath;
        track.fillColor = [UIColor colorWithWhite:1 alpha:0.16].CGColor;
        [self.layer addSublayer:track];

        _lamp = [CAShapeLayer layer];
        [self.layer addSublayer:_lamp];

        UILabel *hint = IBLabel(self, CGRectMake(104, frame.size.height - 24, 180, 16),
                                [UIFont systemFontOfSize:11 weight:UIFontWeightMedium],
                                [UIColor colorWithWhite:1 alpha:0.45]);
        hint.text = @"Vuốt thanh trượt để chỉnh sáng";

        [self addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    }
    return self;
}

- (void)setLevel:(CGFloat)level {
    _level = level;
    self.percent.text = [NSString stringWithFormat:@"%ld%%", lround(level * 100)];
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    self.beam.opacity = 0.2 + 0.8 * level;
    CGFloat inset = 3;
    CGFloat height = MAX((_track.size.height - 2 * inset) * level, 0);
    CGRect fillRect = CGRectMake(_track.origin.x + inset, CGRectGetMaxY(_track) - inset - height,
                                 _track.size.width - 2 * inset, height);
    self.lamp.path = [UIBezierPath bezierPathWithRoundedRect:fillRect
                                                cornerRadius:MIN((_track.size.width - 2 * inset) / 2, height / 2)].CGPath;
    self.lamp.fillColor = [UIColor colorWithRed:1 green:0.9 blue:0.55 alpha:0.45 + 0.55 * level].CGColor;
    [CATransaction commit];
}

- (void)turnOff {
    IBTouchFeedback();
    IBTorchOff();
}

- (void)drag:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        _startLevel = self.level;
        _step = lround(self.level * 10);
    }
    CGFloat level = MIN(MAX(_startLevel - [pan translationInView:self].y / IBDragFull, 0.05), 1);
    self.level = level;
    IBTorchLevel = level;
    if (lround(level * 10) != _step) {
        _step = lround(level * 10);
        IBTouchFeedback();
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _sent > 0.03 || pan.state == UIGestureRecognizerStateEnded) {
        _sent = now;
        IBTorchSet(level);
    }
    IBUpdateOverlays();
}

@end

#pragma mark - The window

@interface IBOverlayController : UIViewController <UIGestureRecognizerDelegate>
@end

@interface IBOverlayWindow : UIWindow
@end

static IBOverlayWindow *IBWindow;
static IBPillView *IBPill;
static UIView *IBPanelView;
static UIView *IBDot;
static BOOL IBBeside = NO; // the pill is a circle beside the island
static NSUInteger IBPanelChanges = 0;
static id IBBatteryItem;

static void IBClosePanel(void);

@implementation IBOverlayController

- (void)viewDidLoad {
    [super viewDidLoad];
    self.view.backgroundColor = UIColor.clearColor;
    UITapGestureRecognizer *outside = [[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(outside)];
    outside.delegate = self;
    [self.view addGestureRecognizer:outside];
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture shouldReceiveTouch:(UITouch *)touch {
    return touch.view == self.view;
}

- (void)outside {
    IBClosePanel();
}

- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskPortrait;
}

- (BOOL)shouldAutorotate {
    return NO;
}

- (BOOL)_canShowWhileLocked {
    return YES;
}

@end

@implementation IBOverlayWindow

// Touches pass through everywhere but the pill and the panel, unless a panel is
// open: then a tap outside it closes it.
- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    UIView *view = [super hitTest:point withEvent:event];
    for (UIView *within = view; within != nil; within = within.superview) {
        if (within == IBPill || within == IBPanelView) {
            return view;
        }
    }
    return IBOpen != IBPanelNone ? self.rootViewController.view : nil;
}

- (BOOL)canBecomeKeyWindow {
    return NO;
}

- (BOOL)_isSecure {
    return YES;
}

@end

static BOOL IBMakeWindow(void) {
    if (IBWindow != nil) {
        return YES;
    }
    UIWindowScene *scene = IBIslandScene();
    if (scene == nil) {
        return NO;
    }
    IBWindow = [[IBOverlayWindow alloc] initWithWindowScene:scene];
    IBWindow.frame = UIScreen.mainScreen.bounds;
    IBWindow.backgroundColor = UIColor.clearColor;
    IBWindow.rootViewController = [[IBOverlayController alloc] init];
    IBWindow.hidden = YES;
    return YES;
}

static UIView *IBRoot(void) {
    return IBWindow.rootViewController.view;
}

#pragma mark - Places

static CGPoint IBCenterTop(void) {
    CGPoint shift = IBIslandShift();
    return CGPointMake(UIScreen.mainScreen.bounds.size.width / 2 + shift.x, IBStockTop + shift.y);
}

static CGRect IBPillFrame(BOOL beside) {
    CGPoint top = IBCenterTop();
    if (beside) {
        CGRect island = IBIslandShownRect();
        if (CGRectIsEmpty(island)) {
            island = CGRectMake(top.x - 60, top.y, 120, IBStockHeight);
        }
        CGFloat size = IBStockHeight, x = CGRectGetMaxX(island) + 8;
        if (x + size > UIScreen.mainScreen.bounds.size.width - 4) {
            x = CGRectGetMinX(island) - 8 - size;
        }
        return CGRectMake(x, CGRectGetMidY(island) - size / 2, size, size);
    }
    CGFloat width = IBNotchSize().width + 2 * IBPillEar;
    return CGRectMake(top.x - width / 2, top.y, width, IBStockHeight);
}

static CGRect IBBareFrame(void) {
    CGPoint top = IBCenterTop();
    CGFloat width = IBIslandBareWidth();
    return CGRectMake(top.x - width / 2, top.y, width, IBStockHeight);
}

// Open, it is nearly as wide as the screen, so it stays in the middle of it.
static CGRect IBPanelFrame(CGFloat height) {
    CGFloat width = UIScreen.mainScreen.bounds.size.width - 2 * IBStockTop;
    return CGRectMake(IBStockTop, IBCenterTop().y, width, height);
}

static void IBSpringAnimate(void (^animations)(void), void (^completion)(BOOL)) {
    [UIView animateWithDuration:0.45
                          delay:0
         usingSpringWithDamping:0.78
          initialSpringVelocity:0
                        options:UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionBeginFromCurrentState
                     animations:animations
                     completion:completion];
}

#pragma mark - Showing and hiding

// Off the screen once nothing is left to show.
static void IBHideWindowIfEmpty(void) {
    if (IBPill == nil && IBPanelView == nil && IBDot == nil) {
        IBWindow.hidden = YES;
    }
}

static void IBRemove(UIView *view, CGRect into, BOOL animated) {
    if (!animated) {
        [view removeFromSuperview];
        return;
    }
    view.userInteractionEnabled = NO;
    IBSpringAnimate(^{
        view.frame = into;
        view.alpha = 0;
        [view layoutIfNeeded];
    }, ^(BOOL done) {
        [view removeFromSuperview];
        IBHideWindowIfEmpty();
    });
}

static void IBClosePanel(void) {
    if (IBOpen == IBPanelNone) {
        return;
    }
    IBOpen = IBPanelNone;
    IBBatteryItem = nil;
    UIView *panel = IBPanelView;
    IBPanelView = nil;
    IBRemove(panel, IBTorchOn ? IBPillFrame(IBIslandHasContent()) : IBBareFrame(), YES);
    IBUpdateOverlays();
}

static void IBCloseLater(NSTimeInterval wait) {
    NSUInteger change = ++IBPanelChanges;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (change == IBPanelChanges) {
            IBClosePanel();
        }
    });
}

static void IBShowPanel(UIView *panel, IBPanel which, CGRect from) {
    CGRect frame = panel.frame;
    IBOpen = which;
    IBPanelView = panel;
    IBFill(panel);
    panel.layer.cornerRadius = 44;
    panel.frame = from;
    panel.alpha = 0.4;
    [IBRoot() addSubview:panel];
    if (IBDot != nil) {
        [IBRoot() bringSubviewToFront:IBDot];
    }
    IBWindow.hidden = NO;
    IBSpringAnimate(^{
        panel.frame = frame;
        panel.alpha = 1;
    }, nil);
    IBUpdateOverlays();
}

@interface IBActions : NSObject
@end

static IBActions *IBTarget;

@implementation IBActions

- (void)openTorch {
    if (IBOpen != IBPanelNone || !IBTorchOn) {
        return;
    }
    IBTouchFeedback();
    CGRect frame = IBPanelFrame(IBPanelHeight);
    CGFloat lampY = MAX(IBNotchSize().height - frame.origin.y + 10, 16);
    IBTorchPanel *panel = [[IBTorchPanel alloc] initWithFrame:frame lampY:lampY];
    panel.level = IBTorchLevel;
    CGRect from = IBPill != nil ? IBPill.frame : IBBareFrame();
    IBRemove(IBPill, from, NO);
    IBPill = nil;
    IBShowPanel(panel, IBPanelFlashlight, from);
    IBCloseLater(6);
}

- (void)hold:(UILongPressGestureRecognizer *)press {
    if (press.state == UIGestureRecognizerStateBegan) {
        [self openTorch];
    }
}

- (void)lowPower {
    IBTouchFeedback();
    id item = IBBatteryItem;
    SEL enable = NSSelectorFromString(@"_enableLowPowerMode");
    if ([item respondsToSelector:enable]) {
        ((void (*)(id, SEL))objc_msgSend)(item, enable);
    } else {
        Class cls = objc_getClass("_PMLowPowerMode");
        SEL shared = NSSelectorFromString(@"sharedInstance");
        SEL set = NSSelectorFromString(@"setPowerMode:fromSource:");
        id mode = [cls respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(cls, shared) : nil;
        if ([mode respondsToSelector:set]) {
            ((void (*)(id, SEL, NSInteger, id))objc_msgSend)(mode, set, 1, @"SpringBoard");
        }
    }
    IBClosePanel();
}

@end

static void IBUpdatePill(BOOL show) {
    if (!show) {
        if (IBPill != nil) {
            IBRemove(IBPill, IBBareFrame(), YES);
            IBPill = nil;
        }
        return;
    }
    BOOL beside = IBIslandHasContent();
    CGRect frame = IBPillFrame(beside);
    if (IBPill == nil) {
        IBPill = [[IBPillView alloc] initWithFrame:beside ? CGRectInset(frame, 12, 12) : IBBareFrame()];
        IBFill(IBPill);
        [IBPill addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:IBTarget
                                                                             action:@selector(openTorch)]];
        [IBPill addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:IBTarget
                                                                                   action:@selector(hold:)]];
        IBPill.alpha = 0;
        [IBRoot() insertSubview:IBPill atIndex:0];
        [IBPill layoutIfNeeded];
    }
    IBBeside = beside;
    IBPill.backgroundColor = IBIslandColor() ?: UIColor.blackColor;
    IBPill.percent.text = [NSString stringWithFormat:@"%ld%%", lround(IBTorchLevel * 100)];
    IBWindow.hidden = NO;
    if (!CGRectEqualToRect(IBPill.frame, frame) || IBPill.alpha < 1) {
        IBPillView *pill = IBPill;
        IBSpringAnimate(^{
            pill.frame = frame;
            pill.alpha = 1;
            [pill layoutIfNeeded];
        }, nil);
    }
}

// The mic or camera dot, just below the notch in the island.
static void IBUpdateDot(BOOL show) {
    if (!show) {
        [IBDot removeFromSuperview];
        IBDot = nil;
        IBHideWindowIfEmpty();
        return;
    }
    BOOL fresh = IBDot == nil;
    if (fresh) {
        IBDot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 7, 7)];
        IBDot.userInteractionEnabled = NO;
        IBDot.layer.cornerRadius = 3.5;
        IBRingView *ring = [[IBRingView alloc] initWithFrame:CGRectInset(IBDot.bounds, -2.75, -2.75)];
        [IBDot addSubview:ring];
        [IBRoot() addSubview:IBDot];
    }
    CGPoint top = IBCenterTop();
    IBDot.center = CGPointMake(top.x + 31, MAX(top.y + IBStockHeight / 2, IBNotchSize().height + 8));
    IBDot.backgroundColor = IBSensorMic ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
    IBDot.subviews.firstObject.hidden = !IBSensorMic;
    [IBRoot() bringSubviewToFront:IBDot];
    IBWindow.hidden = NO;
    if (fresh) {
        UIView *dot = IBDot;
        dot.transform = CGAffineTransformMakeScale(0.2, 0.2);
        IBSpringAnimate(^{
            dot.transform = CGAffineTransformIdentity;
        }, nil);
    }
}

static BOOL IBDotWanted(void) {
    return IBSensorActive && !IBIsLandscape();
}

BOOL IBDotNeedsIsland(void) {
    return IBSensorActive && IBDot == nil;
}

void IBUpdateOverlays(void) {
    static BOOL updating;
    if (updating || IBTarget == nil) {
        return;
    }
    BOOL torch = IBTorchOn && !IBNativeTorch && !IBIsLandscape();
    BOOL wanted = torch || IBOpen != IBPanelNone || IBDotWanted();
    if (!wanted && IBWindow == nil) {
        return;
    }
    if (!IBMakeWindow()) {
        return;
    }
    updating = YES;
    IBWindow.windowLevel = IBApertureLevel() + 1;
    if ((IBOpen == IBPanelFlashlight && !torch) || (IBOpen == IBPanelBattery && IBIsLandscape())) {
        IBClosePanel();
    }
    if (IBOpen == IBPanelFlashlight) {
        ((IBTorchPanel *)IBPanelView).level = IBTorchLevel;
        IBCloseLater(6);
    }
    IBUpdatePill(torch && IBOpen == IBPanelNone);
    IBUpdateDot(IBDotWanted());
    updating = NO;
    IBUpdateIslandSoon();
}

// The island has changed: the pill may have to step aside, or come back.
void IBOverlaysFollowIsland(void) {
    if (IBPill == nil) {
        return;
    }
    BOOL beside = IBIslandHasContent();
    if (beside != IBBeside || !CGRectEqualToRect(IBPill.frame, IBPillFrame(beside))) {
        IBUpdateOverlays();
    }
}

CGRect IBOverlayRect(NSInteger *level, BOOL *split) {
    if (IBOpen != IBPanelNone && IBPanelView != nil) {
        *level = 2;
        return IBPanelFrame(IBOpen == IBPanelFlashlight ? IBPanelHeight : IBBatteryHeight);
    }
    if (IBPill != nil) {
        *level = 1;
        *split = IBBeside;
        CGRect pill = IBPillFrame(IBBeside);
        return IBBeside ? CGRectUnion(pill, IBIslandShownRect()) : pill;
    }
    return CGRectNull;
}

#pragma mark - Hearing from the flashlight

@interface IBTorchObserver : NSObject
@end

@implementation IBTorchObserver

- (void)flashlightLevelDidChange:(NSUInteger)level {
    dispatch_async(dispatch_get_main_queue(), ^{
        IBTorchNews++;
        BOOL on = level > 0;
        // A change under a finger in the open panel is the panel's own.
        if (on && !(IBOpen == IBPanelFlashlight && IBTorchOn)) {
            IBTorchLevel = IBTorchRead(level);
        }
        IBTorchOn = on;
        IBUpdateOverlays();
    });
}

- (void)flashlightAvailabilityDidChange:(BOOL)available {
}

- (void)flashlightOverheatedDidChange:(BOOL)overheated {
}

// Whatever else the controller tells its observers.
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *signature = [super methodSignatureForSelector:selector];
    if (signature == nil && [NSStringFromSelector(selector) hasPrefix:@"flashlight"]) {
        signature = [NSMethodSignature signatureWithObjCTypes:"v@:Q"];
    }
    return signature;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
}

@end

// iOS makes one of these when it shows the flashlight itself; then this does not.
static void (*IBOriginalTorchDelegate)(id self, SEL _cmd, id delegate);
static void IBTorchDelegate(id self, SEL _cmd, id delegate) {
    IBNativeTorch = YES;
    IBOriginalTorchDelegate(self, _cmd, delegate);
}

static void (*IBOriginalDynamicTorchDelegate)(id self, SEL _cmd, id delegate);
static void IBDynamicTorchDelegate(id self, SEL _cmd, id delegate) {
    IBNativeTorch = YES;
    IBOriginalDynamicTorchDelegate(self, _cmd, delegate);
}

#pragma mark - Camera and mic

static uintptr_t (*IBOriginalIndicatorVisible)(id self, SEL _cmd, BOOL visible);
static uintptr_t IBIndicatorVisible(id self, SEL _cmd, BOOL visible) {
    uintptr_t result = IBOriginalIndicatorVisible(self, _cmd, visible);
    IBSensorActive = visible;
    IBSensorNews += visible;
    IBUpdateOverlays();
    IBCheckHidden();
    return result;
}

static uintptr_t (*IBOriginalIndicatorType)(UIViewController *self, SEL _cmd, NSUInteger type);
static uintptr_t IBIndicatorType(UIViewController *self, SEL _cmd, NSUInteger type) {
    uintptr_t result = IBOriginalIndicatorType(self, _cmd, type);
    IBSensorMic = type != 0; // 0 is the camera
    SEL selector = NSSelectorFromString(@"indicatorView");
    UIView *dot = [self respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(self, selector) : nil;
    if ([dot isKindOfClass:UIView.class]) {
        static const char IBRingKey;
        IBRingView *ring = objc_getAssociatedObject(dot, &IBRingKey);
        BOOL wanted = IBSensorMic;
        if (ring == nil && wanted) {
            ring = [[IBRingView alloc] initWithFrame:CGRectInset(dot.bounds, -2, -2)];
            objc_setAssociatedObject(dot, &IBRingKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [dot addSubview:ring];
        }
        ring.hidden = !wanted;
    }
    IBUpdateOverlays();
    return result;
}

#pragma mark - Low battery

static BOOL IBIsLocked(void) {
    Class cls = objc_getClass("SBLockScreenManager");
    SEL shared = NSSelectorFromString(@"sharedInstance");
    SEL locked = NSSelectorFromString(@"isUILocked");
    id manager = [cls respondsToSelector:shared] ? ((id (*)(id, SEL))objc_msgSend)(cls, shared) : nil;
    return [manager respondsToSelector:locked] && ((BOOL (*)(id, SEL))objc_msgSend)(manager, locked);
}

static void IBShowBattery(id item) {
    UIDevice *device = UIDevice.currentDevice;
    device.batteryMonitoringEnabled = YES;
    float level = device.batteryLevel;
    NSInteger percent = level > 0 ? lroundf(level * 100) : 20;

    IBClosePanel();
    IBBatteryItem = item;
    CGRect frame = IBPanelFrame(IBBatteryHeight);
    UIView *panel = [[UIView alloc] initWithFrame:frame];
    CGFloat width = frame.size.width;
    UIImageView *icon = IBSymbol(panel, @"battery.25", 24, UIColor.systemRedColor);
    icon.frame = CGRectMake(22, 42, 40, 40);
    IBLabel(panel, CGRectMake(72, 40, 140, 22), [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold],
            UIColor.whiteColor).text = @"Pin yếu";
    IBLabel(panel, CGRectMake(72, 62, 160, 20), [UIFont systemFontOfSize:13 weight:UIFontWeightRegular],
            [UIColor colorWithWhite:1 alpha:0.6]).text = [NSString stringWithFormat:@"Còn %ld%% pin", (long)percent];
    UILabel *big = IBLabel(panel, CGRectMake(width - 124, 40, 100, 42),
                           [UIFont monospacedDigitSystemFontOfSize:30 weight:UIFontWeightBold], UIColor.systemRedColor);
    big.textAlignment = NSTextAlignmentRight;
    big.text = [NSString stringWithFormat:@"%ld%%", (long)percent];
    UIButton *button = [UIButton buttonWithType:UIButtonTypeSystem];
    button.frame = CGRectMake(18, frame.size.height - 52, width - 36, 38);
    button.backgroundColor = [UIColor colorWithWhite:1 alpha:0.14];
    button.layer.cornerRadius = 19;
    button.titleLabel.font = [UIFont systemFontOfSize:15 weight:UIFontWeightSemibold];
    [button setTitle:@"Bật Chế độ nguồn điện thấp" forState:UIControlStateNormal];
    [button setTitleColor:UIColor.systemYellowColor forState:UIControlStateNormal];
    [button addTarget:IBTarget action:@selector(lowPower) forControlEvents:UIControlEventTouchUpInside];
    [panel addSubview:button];
    if (IBPill != nil) {
        IBRemove(IBPill, IBPill.frame, NO);
        IBPill = nil;
    }
    IBShowPanel(panel, IBPanelBattery, IBBareFrame());
    IBTouchFeedback();
    IBCloseLater(10);
}

// iOS shows low battery in the island itself where it can; elsewhere this takes
// the place of its alert, but only when it can be seen.
static BOOL IBMayShowBattery(id item) {
    Class alert = objc_getClass("SBLowPowerAlertItem");
    return alert != Nil && [item isKindOfClass:alert] && IBTarget != nil &&
        ![item respondsToSelector:NSSelectorFromString(@"_createSystemApertureElement")] && !IBIsLocked() &&
        !IBIsLandscape() && IBMakeWindow();
}

static void (*IBOriginalActivateAlert)(id self, SEL _cmd, id item);
static void IBActivateAlert(id self, SEL _cmd, id item) {
    Class low = objc_getClass("SBLowPowerAlertItem");
    IBBatteryNews += low != Nil && [item isKindOfClass:low];
    if (IBMayShowBattery(item)) {
        IBShowBattery(item);
        return;
    }
    IBOriginalActivateAlert(self, _cmd, item);
}

#pragma mark - Starting

void IBHookOverlays(void) {
    if (objc_getClass("SBFlashlightActivityElement") != Nil) { // not on iOS 16
        IBTryHook("SBFlashlightActivityElement", "setDelegate:", "v:@", (IMP)IBTorchDelegate,
                  (IMP *)&IBOriginalTorchDelegate);
    }
    if (objc_getClass("SBDynamicFlashlightActivityElement") != Nil) {
        IBTryHook("SBDynamicFlashlightActivityElement", "setDelegate:", "v:@", (IMP)IBDynamicTorchDelegate,
                  (IMP *)&IBOriginalDynamicTorchDelegate);
    }
    IBTryHook("SBRecordingIndicatorManager", "setIndicatorVisible:", "*:B", (IMP)IBIndicatorVisible,
              (IMP *)&IBOriginalIndicatorVisible);
    IBTryHook("SBRecordingIndicatorViewController", "updateIndicatorType:", "*:q", (IMP)IBIndicatorType,
              (IMP *)&IBOriginalIndicatorType);
    IBTryHook("SBAlertItemsController", "activateAlertItem:", "v:@", (IMP)IBActivateAlert,
              (IMP *)&IBOriginalActivateAlert);
}

void IBStartOverlays(void) {
    static IBTorchObserver *observer;
    IBTarget = [[IBActions alloc] init];
    observer = [[IBTorchObserver alloc] init];
    id controller = IBTorchController();
    SEL add = NSSelectorFromString(@"addObserver:");
    if ([controller respondsToSelector:add]) {
        ((void (*)(id, SEL, id))objc_msgSend)(controller, add, observer);
    }
}

void IBReportOverlays(NSMutableString *report) {
    id controller = IBTorchController();
    [report appendFormat:@"Đèn pin: %@, %@\n", controller != nil ? @"có bộ điều khiển" : @"không thấy bộ điều khiển",
                         IBNativeTorch ? @"iOS tự hiện trên island"
                         : [controller respondsToSelector:NSSelectorFromString(@"_setFlashlightLevel:")]
                             ? @"chỉnh liên tục"
                             : @"chỉnh 4 mức"];
    Class alert = objc_getClass("SBLowPowerAlertItem");
    BOOL native = [alert instancesRespondToSelector:NSSelectorFromString(@"_createSystemApertureElement")];
    [report appendFormat:@"Pin yếu: %@\n", native ? @"iOS tự hiện trên island" : @"tweak vẽ"];
    [report appendFormat:@"Đã nghe: đèn pin %lu lần (đang %@, %ld%%), mic/camera %lu lần, pin yếu %lu lần\n",
                         (unsigned long)IBTorchNews, IBTorchOn ? @"bật" : @"tắt", lround(IBTorchLevel * 100),
                         (unsigned long)IBSensorNews, (unsigned long)IBBatteryNews];
}
