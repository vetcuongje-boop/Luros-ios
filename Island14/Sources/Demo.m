// SPDX-License-Identifier: MIT
//
// Settings' demos. The first swells the island and runs the ring round it
// (Rainbow.m). The others have iOS show its own island for charging, the mute
// switch or the flashlight as if it had happened, without changing anything.
// iOS's classes are used only where they are there as expected; where one is
// not, the first demo runs instead.
#import "Extras.h"
#import <objc/message.h>
#import <objc/runtime.h>

static const NSTimeInterval IBShownFor = 4; // seconds, unless iOS drops it first

@protocol IBPowerElement
- (instancetype)initWithIdentifier:(id)identifier
                             style:(NSInteger)style
                 batteryPercentage:(double)percentage
               lowPowerModeEnabled:(BOOL)lowPower
                            action:(id)action;
@end

@protocol IBFlashlightElement
- (instancetype)initWithFlashlightOn:(BOOL)on;
@end

static id IBElement;   // the island holds it weakly
static id IBProvider;  // and the charging element asks it who it is
static id IBAssertion; // keeps it in the island
static NSString *IBLast; // how the last demo of iOS's went, for the report

static __weak id IBRinger; // SpringBoard's SBRingerControl
static void (*IBOriginalRingerSetup)(id self, SEL _cmd, BOOL muted);
static void IBRingerSetup(id self, SEL _cmd, BOOL muted) {
    IBRinger = self;
    IBOriginalRingerSetup(self, _cmd, muted);
}

void IBHookDemo(void) {
    IBTryHook("SBRingerControl", "completeSetupWithRingerMuted:", "v:B", (IMP)IBRingerSetup,
              (IMP *)&IBOriginalRingerSetup);
}

static void IBDismiss(void) {
    SEL invalidate = NSSelectorFromString(@"invalidateWithReason:");
    if ([IBAssertion respondsToSelector:invalidate]) {
        ((void (*)(id, SEL, id))objc_msgSend)(IBAssertion, invalidate, @"Island14 demo");
    }
    IBAssertion = nil;
}

// Puts element in iOS's island; alerts go by themselves, and it is taken out
// after IBShownFor anyway.
static BOOL IBPresent(id element) {
    UIApplication *app = UIApplication.sharedApplication;
    SEL get = NSSelectorFromString(@"systemApertureControllerForMainDisplay");
    id island = [app respondsToSelector:get] ? ((id (*)(id, SEL))objc_msgSend)(app, get) : nil;
    SEL add = NSSelectorFromString(@"registerElement:");
    if (element == nil || !IBMethodFits(object_getClass(island), add, "@:@")) {
        return NO;
    }
    IBElement = element;
    IBAssertion = ((id (*)(id, SEL, id))objc_msgSend)(island, add, element);
    static NSUInteger presented;
    NSUInteger shown = ++presented;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IBShownFor * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (shown == presented) {
            IBDismiss();
        }
    });
    return IBAssertion != nil;
}

// With the battery as it is.
static BOOL IBShowCharging(void) {
    Class element = objc_getClass("SBPowerAlertElement");
    Class provider = objc_getClass("SBChargingSystemApertureElementProvider");
    SEL init = @selector(initWithIdentifier:style:batteryPercentage:lowPowerModeEnabled:action:);
    if (provider == Nil || !IBMethodFits(element, init, "@:@qdB@")) {
        return NO;
    }
    UIDevice *device = UIDevice.currentDevice;
    device.batteryMonitoringEnabled = YES;
    float level = device.batteryLevel;
    IBProvider = [[provider alloc] init];
    return IBPresent([(id<IBPowerElement>)[element alloc]
         initWithIdentifier:IBProvider
                      style:0 // charging
          batteryPercentage:level >= 0 ? level : 0.5
        lowPowerModeEnabled:NSProcessInfo.processInfo.lowPowerModeEnabled
                     action:nil]);
}

// iOS's own silent mode island, without muting anything.
static BOOL IBShowSilent(void) {
    id ringer = IBRinger;
    if (ringer == nil) {
        @try {
            ringer = [UIApplication.sharedApplication valueForKey:@"ringerControl"];
        } @catch (NSException *exception) {
        }
    }
    SEL change = NSSelectorFromString(@"activateRingerHUDForMuteChange:");
    if (IBMethodFits(object_getClass(ringer), change, "v:B")) { // iOS 17 and 18
        ((void (*)(id, SEL, BOOL))objc_msgSend)(ringer, change, YES);
        return YES;
    }
    SEL flip = NSSelectorFromString(@"activateRingerHUDFromMuteSwitch:");
    if (IBMethodFits(object_getClass(ringer), flip, "v:q")) { // iOS 16
        ((void (*)(id, SEL, int))objc_msgSend)(ringer, flip, 0);
        return YES;
    }
    return NO;
}

// The flashlight's activity, the light itself left alone.
static BOOL IBShowFlashlight(void) {
    Class element = objc_getClass("SBFlashlightActivityElement");
    if (!IBMethodFits(element, @selector(initWithFlashlightOn:), "@:B")) {
        return NO;
    }
    return IBPresent([(id<IBFlashlightElement>)[element alloc] initWithFlashlightOn:YES]);
}

void IBShowDemo(IBDemo demo) {
    if (IBNewFeaturesOff()) {
        return;
    }
    IBDismiss();
    BOOL shown = NO;
    NSString *name = nil;
    @try {
        if (demo == IBDemoCharging) {
            name = @"sạc pin";
            shown = IBShowCharging();
        } else if (demo == IBDemoSilent) {
            name = @"gạt im lặng";
            shown = IBShowSilent();
        } else if (demo == IBDemoFlashlight) {
            name = @"đèn pin";
            shown = IBShowFlashlight();
        }
    } @catch (NSException *exception) {
        os_log_error(IBLog(), "demo %llu: %{public}@", demo, exception);
    }
    if (name != nil) {
        IBLast = [NSString stringWithFormat:@"%@ %@", name, shown ? @"được" : @"không được"];
    }
    if (!shown) {
        IBRunDemo();
    }
}

void IBReportDemo(NSMutableString *report) {
    [report appendFormat:@"Demo island của iOS gần nhất: %@\n", IBLast ?: @"chưa bấm"];
}
