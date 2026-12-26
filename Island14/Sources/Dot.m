// SPDX-License-Identifier: MIT
//
// The camera and mic dot, moved below the notch in a window just above the
// island's, with a white ring about the mic's. iOS's own dot stays where it is;
// this only shows it again where the notch does not cover it.
#import "Extras.h"
#import "Keys.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL IBSensorActive = NO; // camera or mic
static BOOL IBSensorMic = NO;
static NSUInteger IBSensorNews = 0; // for the report
static BOOL IBStarted = NO;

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

#pragma mark - The window

@interface IBDotController : UIViewController
@end

@implementation IBDotController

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

@interface IBDotWindow : UIWindow
@end

@implementation IBDotWindow

- (BOOL)canBecomeKeyWindow {
    return NO;
}

- (BOOL)_isSecure {
    return YES;
}

@end

static IBDotWindow *IBWindow;
static UIView *IBDot;

static BOOL IBMakeWindow(void) {
    if (IBWindow != nil) {
        return YES;
    }
    UIWindowScene *scene = IBIslandScene();
    if (scene == nil) {
        return NO;
    }
    IBWindow = [[IBDotWindow alloc] initWithWindowScene:scene];
    IBWindow.frame = UIScreen.mainScreen.bounds;
    IBWindow.backgroundColor = UIColor.clearColor;
    IBWindow.userInteractionEnabled = NO; // touches go through
    IBWindow.rootViewController = [[IBDotController alloc] init];
    IBWindow.hidden = YES;
    return YES;
}

BOOL IBDotNeedsIsland(void) {
    return IBSensorActive && IBDot == nil;
}

// Just below the notch, beside where the island's camera would be.
void IBUpdateDot(void) {
    if (!IBStarted) {
        return;
    }
    if (!IBSensorActive || IBIsLandscape()) {
        [IBDot removeFromSuperview];
        IBDot = nil;
        IBWindow.hidden = YES;
        return;
    }
    if (!IBMakeWindow()) {
        return;
    }
    BOOL fresh = IBDot == nil;
    if (fresh) {
        IBDot = [[UIView alloc] initWithFrame:CGRectMake(0, 0, 7, 7)];
        IBDot.layer.cornerRadius = 3.5;
        [IBDot addSubview:[[IBRingView alloc] initWithFrame:CGRectInset(IBDot.bounds, -2.75, -2.75)]];
        [IBWindow.rootViewController.view addSubview:IBDot];
    }
    IBWindow.windowLevel = IBApertureLevel() + 1;
    if (IBIsDuo()) {
        // Inside the standing island's top end: as thick as the scale setting
        // makes it, thinner by the zoom where the display is zoomed.
        CGFloat width = UIScreen.mainScreen.bounds.size.width;
        CGFloat scale = MIN(MAX(IBSettingNumber(kIBScale), 70), 140) / 100;
        CGFloat zoom = UIScreen.mainScreen.nativeScale > 0
                           ? UIScreen.mainScreen.scale / UIScreen.mainScreen.nativeScale
                           : 1;
        CGFloat half = scale * IBDuoSlim * IBStockHeight * zoom / 2;
        CGFloat offX = MIN(MAX(IBSettingNumber(kIBOffsetX), -60), 60);
        CGFloat offY = MIN(MAX(IBSettingNumber(kIBOffsetY), -20), 60);
        IBDot.center = CGPointMake(width - IBDuoRight + offX - half, IBDuoTop + offY + half);
    } else {
        CGPoint shift = IBIslandShift();
        IBDot.center = CGPointMake(UIScreen.mainScreen.bounds.size.width / 2 + shift.x + 31,
                                   MAX(IBStockTop + shift.y + IBStockHeight / 2,
                                       IBHasNotch() ? IBNotchSize().height + 8 : 0));
    }
    IBDot.backgroundColor = IBSensorMic ? UIColor.systemOrangeColor : UIColor.systemGreenColor;
    IBDot.subviews.firstObject.hidden = !IBSensorMic;
    IBWindow.hidden = NO;
    if (fresh) {
        UIView *dot = IBDot;
        dot.transform = CGAffineTransformMakeScale(0.2, 0.2);
        [UIView animateWithDuration:0.45
                              delay:0
             usingSpringWithDamping:0.78
              initialSpringVelocity:0
                            options:0
                         animations:^{ dot.transform = CGAffineTransformIdentity; }
                         completion:nil];
    }
}

#pragma mark - Camera and mic

static uintptr_t (*IBOriginalIndicatorVisible)(id self, SEL _cmd, BOOL visible);
static uintptr_t IBIndicatorVisible(id self, SEL _cmd, BOOL visible) {
    uintptr_t result = IBOriginalIndicatorVisible(self, _cmd, visible);
    IBSensorActive = visible;
    IBSensorNews += visible;
    IBUpdateDot();
    IBCheckHidden();
    return result;
}

static uintptr_t (*IBOriginalIndicatorType)(UIViewController *self, SEL _cmd, NSUInteger type);
static uintptr_t IBIndicatorType(UIViewController *self, SEL _cmd, NSUInteger type) {
    uintptr_t result = IBOriginalIndicatorType(self, _cmd, type);
    IBSensorMic = type != 0; // 0 is the camera
    // The same ring about iOS's dot, where that one shows.
    SEL selector = NSSelectorFromString(@"indicatorView");
    UIView *dot = [self respondsToSelector:selector] ? ((id (*)(id, SEL))objc_msgSend)(self, selector) : nil;
    if ([dot isKindOfClass:UIView.class]) {
        static const char IBRingKey;
        IBRingView *ring = objc_getAssociatedObject(dot, &IBRingKey);
        if (ring == nil && IBSensorMic) {
            ring = [[IBRingView alloc] initWithFrame:CGRectInset(dot.bounds, -2, -2)];
            objc_setAssociatedObject(dot, &IBRingKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [dot addSubview:ring];
        }
        ring.hidden = !IBSensorMic;
    }
    IBUpdateDot();
    return result;
}

#pragma mark - Starting

void IBHookDot(void) {
    IBTryHook("SBRecordingIndicatorManager", "setIndicatorVisible:", "*:B", (IMP)IBIndicatorVisible,
              (IMP *)&IBOriginalIndicatorVisible);
    IBTryHook("SBRecordingIndicatorViewController", "updateIndicatorType:", "*:q", (IMP)IBIndicatorType,
              (IMP *)&IBOriginalIndicatorType);
}

void IBStartDot(void) {
    IBStarted = YES;
    IBUpdateDot();
}

void IBReportDot(NSMutableString *report) {
    [report appendFormat:@"Mic/camera: nghe %lu lần, đang %@\n", (unsigned long)IBSensorNews,
                         !IBSensorActive ? @"tắt" : IBSensorMic ? @"mic" : @"camera"];
}
