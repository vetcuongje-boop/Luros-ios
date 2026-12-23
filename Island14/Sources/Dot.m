// SPDX-License-Identifier: MIT
//
// The microphone and camera dots of the iPhone 14 Dynamic Island, drawn inside
// the island at their measured positions rather than below the notch:
//   - camera (green):  0.403 of the bare island's width to the left of centre
//   - mic     (orange): 0.144 of the bare island's width to the right of centre
// both at the island's vertical middle, 8 pt across, scaled with the island.
// Those are the exact coordinates of the sensor dots in the reference video.
#import "Extras.h"
#import "Keys.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

static BOOL IBSensorActive = NO; // camera or mic
static BOOL IBSensorMic = NO;
static NSUInteger IBSensorNews = 0; // for the report
static BOOL IBStarted = NO;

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
static UIView *IBCameraDot;
static UIView *IBMicDot;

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
    return IBSensorActive && IBCameraDot == nil && IBMicDot == nil;
}

// Pops in from small, as the iPhone 14's indicator does.
static void IBShowDot(UIView *dot, BOOL show) {
    if (dot.hidden == !show) {
        return;
    }
    dot.hidden = !show;
    if (show) {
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

// The sensor dots sit inside the island: green on the left for the camera,
// orange on the right for the microphone, both on the island's middle line.
void IBUpdateDot(void) {
    if (!IBStarted) {
        return;
    }
    BOOL camera = IBSensorActive && !IBSensorMic;
    BOOL mic = IBSensorActive && IBSensorMic;
    if (!camera && !mic) {
        [IBCameraDot removeFromSuperview];
        [IBMicDot removeFromSuperview];
        IBCameraDot = nil;
        IBMicDot = nil;
        IBWindow.hidden = YES;
        return;
    }
    if (!IBMakeWindow()) {
        return;
    }
    if (IBCameraDot == nil) {
        IBCameraDot = [[UIView alloc] initWithFrame:CGRectZero];
        IBCameraDot.backgroundColor = UIColor.systemGreenColor;
        IBCameraDot.hidden = YES;
        [IBWindow.rootViewController.view addSubview:IBCameraDot];
    }
    if (IBMicDot == nil) {
        IBMicDot = [[UIView alloc] initWithFrame:CGRectZero];
        IBMicDot.backgroundColor = UIColor.systemOrangeColor;
        IBMicDot.hidden = YES;
        [IBWindow.rootViewController.view addSubview:IBMicDot];
    }
    IBWindow.windowLevel = IBApertureLevel() + 1;
    CGPoint shift = IBIslandShift();
    CGFloat scale = IBIslandScale();
    CGFloat bare = IBIslandBareWidth() * scale;
    CGFloat diameter = 8 * scale;
    CGFloat centerX = UIScreen.mainScreen.bounds.size.width / 2 + shift.x;
    CGFloat centerY = IBStockTop + shift.y + IBStockHeight * scale / 2;
    IBCameraDot.frame = CGRectMake(centerX - bare * 0.403 - diameter / 2,
                                   centerY - diameter / 2, diameter, diameter);
    IBCameraDot.layer.cornerRadius = diameter / 2;
    IBMicDot.frame = CGRectMake(centerX + bare * 0.144 - diameter / 2,
                                centerY - diameter / 2, diameter, diameter);
    IBMicDot.layer.cornerRadius = diameter / 2;
    IBShowDot(IBCameraDot, camera);
    IBShowDot(IBMicDot, mic);
    IBWindow.hidden = NO;
}

#pragma mark - Camera and mic

static uintptr_t (*IBOriginalIndicatorVisible)(id self, SEL _cmd, BOOL visible);
static uintptr_t IBIndicatorVisible(id self, SEL _cmd, BOOL visible) {
    uintptr_t result = IBOriginalIndicatorVisible(self, _cmd, visible);
    IBSensorActive = visible;
    IBSensorNews += visible;
    IBUpdateDot();
    IBStateChanged(nil, visible ? (IBSensorMic ? @"mic" : @"camera") : @"sensor tắt");
    IBCheckHidden();
    return result;
}

static uintptr_t (*IBOriginalIndicatorType)(UIViewController *self, SEL _cmd, NSUInteger type);
static uintptr_t IBIndicatorType(UIViewController *self, SEL _cmd, NSUInteger type) {
    uintptr_t result = IBOriginalIndicatorType(self, _cmd, type);
    IBSensorMic = type != 0; // 0 is the camera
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
