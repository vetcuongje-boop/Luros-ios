// SPDX-License-Identifier: MIT
//
// The settings, shared by the tweak, the settings pane and island14-gestalt.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <sys/utsname.h>

#define IB_DOMAIN CFSTR("com.vetcuongje.island14")
#define IB_PREFS_NOTIFICATION "com.vetcuongje.island14/prefs"
#define IB_DEMO_NOTIFICATION "com.vetcuongje.island14/demo"     // ask SpringBoard to run the ring demo
#define IB_REPORT_NOTIFICATION "com.vetcuongje.island14/report" // write it anew
// {"pending": launches not yet proven stable, "tripped": the newer features are
// off after a crash}
#define IB_GUARD_PATH @"/var/mobile/Library/Preferences/com.vetcuongje.island14.guard.plist"

static NSString *const kIBIsland = @"island";               // iOS's island on
static NSString *const kIBWidth = @"width";                 // of the bare island, %
static NSString *const kIBScale = @"scale";                 // of the whole island, %
static NSString *const kIBOpacity = @"opacity";             // of the island's black, %
static NSString *const kIBColor = @"color";                 // "#RRGGBB"; "" is black
static NSString *const kIBNoOutline = @"noOutline";         // no line around it
static NSString *const kIBHideIdle = @"hideIdle";           // gone while empty
static NSString *const kIBHideLandscape = @"hideLandscape"; // gone in landscape
static NSString *const kIBBelowNotch = @"belowNotch";       // moved clear of the notch
static NSString *const kIBOffsetX = @"offsetX";             // moved, in points
static NSString *const kIBOffsetY = @"offsetY";
static NSString *const kIBBounce = @"bounce";               // swells on touch
static NSString *const kIBHaptic = @"haptic";
static NSString *const kIBIcons = @"icons";                 // status bar keeps clear
static NSString *const kIBRainbow = @"rainbow";             // a rainbow ring around it
static NSString *const kIBRingIdle = @"ringIdle";           // kept, island and all, while empty
static NSString *const kIBRingStyle = @"ringStyle";         // its colors: a preset, or "custom"
static NSString *const kIBRingColor = @"ringColor";         // "#RRGGBB" for "custom"
static NSString *const kIBNoGoo = @"noGoo";                 // no liquid effect
static NSString *const kIBFlashlight = @"flashlight";       // flashlight in the island
static NSString *const kIBBattery = @"battery";             // low battery in the island
static NSString *const kIBDotVisible = @"dotVisible";       // mic/camera dot below the notch
static NSString *const kIBDotRing = @"dotRing";             // white ring around it
static NSString *const kIBBanner = @"banner";               // banners moved down
static NSString *const kIBBannerX = @"bannerX";             // and by these
static NSString *const kIBBannerY = @"bannerY";
static NSString *const kIBStatus27 = @"status27";       // iOS 27 status bar icons
static NSString *const kIBStatusSignal = @"statusSignal"; // its signal bars
static NSString *const kIBStatusWifi = @"statusWifi";     // and its wifi             // further

static inline NSDictionary<NSString *, id> *IBDefaults(void) {
    return @{
        kIBIsland : @YES, kIBWidth : @75, kIBScale : @100, kIBOpacity : @100, kIBColor : @"",
        kIBNoOutline : @NO, kIBHideIdle : @YES, kIBHideLandscape : @YES, kIBBelowNotch : @NO, kIBOffsetX : @0,
        kIBOffsetY : @0, kIBBounce : @YES, kIBHaptic : @YES, kIBIcons : @YES, kIBRainbow : @YES,
        kIBRingIdle : @YES, kIBRingStyle : @"rainbow", kIBRingColor : @"#00E5FF", kIBNoGoo : @NO,
        kIBFlashlight : @YES, kIBBattery : @YES, kIBDotVisible : @YES, kIBDotRing : @YES, kIBBanner : @YES,
        kIBBannerX : @0, kIBBannerY : @0, kIBStatus27 : @YES, kIBStatusSignal : @YES, kIBStatusWifi : @YES,
    };
}

static inline NSString *IBMachine(void) {
    struct utsname name;
    uname(&name);
    return @(name.machine);
}

// The notch's size in points, {width, height}; iPhone XS's for unknown ones.
static inline CGSize IBNotchSize(void) {
    static const struct {
        const char *machine;
        CGFloat width, height;
    } phones[] = {
        {"iPhone10,3", 209, 30}, {"iPhone10,6", 209, 30}, {"iPhone11,2", 209, 30},
        {"iPhone11,4", 209, 30}, {"iPhone11,6", 209, 30}, {"iPhone11,8", 230, 33},
        {"iPhone12,1", 230, 33}, {"iPhone12,3", 209, 30}, {"iPhone12,5", 209, 30},
        {"iPhone13,1", 226, 34}, {"iPhone13,2", 210, 32}, {"iPhone13,3", 210, 32},
        {"iPhone13,4", 210, 32}, {"iPhone14,4", 175, 37}, {"iPhone14,5", 162, 34},
        {"iPhone14,2", 162, 34}, {"iPhone14,3", 162, 34}, {"iPhone14,7", 162, 34},
        {"iPhone14,8", 162, 34}, {"iPhone17,5", 162, 34},
    };
    NSString *machine = IBMachine();
    for (size_t i = 0; i < sizeof(phones) / sizeof(phones[0]); i++) {
        if (strcmp(machine.UTF8String, phones[i].machine) == 0) {
            return CGSizeMake(phones[i].width, phones[i].height);
        }
    }
    return CGSizeMake(209, 30);
}

// Where iOS draws the 14 Pro's island: its top, height and bare width.
static const CGFloat IBStockTop = 11.33;
static const CGFloat IBStockHeight = 36.67;
static const CGFloat IBStockWidth = 125;

// How far down the settings move the island, in points.
static inline CGFloat IBShiftDown(BOOL belowNotch, CGFloat offsetY) {
    return (belowNotch ? IBNotchSize().height - IBStockTop + 4 : 0) + offsetY;
}
