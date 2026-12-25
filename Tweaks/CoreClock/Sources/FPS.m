// SPDX-License-Identifier: MIT
//
// Saver mode's 30 fps, inside the apps the user installed. QuartzCore has the
// limit already (Apple's Weather uses it); this only sets it, and hooks
// nothing. While the limit is off, nothing is called.
#import <UIKit/UIKit.h>

#import "CCPower.h"

@interface CADisplay : NSObject
+ (instancetype)mainDisplay;
- (void)overrideMinimumFrameDuration:(NSInteger)frames;  // of the screen; 0: no limit
@end

static void Update(void) {
    static bool limited;
    NSInteger wanted = (NSInteger)MIN(CCPowerState(CC_FPS), 120ull);
    if (wanted == 0 && !limited) return;
    Class class = NSClassFromString(@"CADisplay");
    if (![class respondsToSelector:@selector(mainDisplay)]) return;
    CADisplay *display = [class mainDisplay];
    if (![display respondsToSelector:@selector(overrideMinimumFrameDuration:)]) return;
    @try {
        [display overrideMinimumFrameDuration:wanted ? MAX(1, UIScreen.mainScreen.maximumFramesPerSecond / wanted) : 0];
        limited = wanted != 0;
    } @catch (NSException *exception) {
        (void)exception;  // a display that cannot be changed stays as it is
    }
}

__attribute__((constructor)) static void FPSInitialize(void) {
    @autoreleasepool {
        NSString *path = NSBundle.mainBundle.bundlePath.lowercaseString;
        if (![path hasSuffix:@".app"] || ![path containsString:@"/containers/bundle/application/"]) return;
        int token = 0;
        notify_register_dispatch(CC_FPS, &token, dispatch_get_main_queue(), ^(int changed) {
            (void)changed;
            Update();
        });
        dispatch_async(dispatch_get_main_queue(), ^{
            Update();
        });
    }
}
