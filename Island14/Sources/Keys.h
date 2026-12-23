// SPDX-License-Identifier: MIT
//
// The settings, shared by the tweak, the settings pane and island14-gestalt.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>
#import <sys/utsname.h>

#define IB_DOMAIN CFSTR("com.vetcuongje.island14")
#define IB_PREFS_NOTIFICATION "com.vetcuongje.island14/prefs"
#define IB_REPORT_NOTIFICATION "com.vetcuongje.island14/report" // write it anew
#define IB_DEMO_NOTIFICATION "com.vetcuongje.island14/demo"     // state: which IBDemo
#define IB_ANGEL_NOTIFICATION "com.vetcuongje.island14/angel"   // state: what ReplayKitAngel hooked
// state: 1 while SpringBoard keeps an iPhone 8 on iPhone X's gestures, for apps
#define IB_GESTURES_NOTIFICATION "com.vetcuongje.island14/gestures"
// {"pending": launches not yet proven stable, "tripped": the newer features are
// off after a crash}
#define IB_GUARD_PATH @"/var/mobile/Library/Preferences/com.vetcuongje.island14.guard.plist"

// The subtype the island's switch replaced, under IBOriginalKey, while it is on.
#define IB_BACKUP_PATH @"/var/mobile/Library/Preferences/com.vetcuongje.island14.gestalt.plist"
static NSString *const IBOriginalKey = @"Original";

// What Settings can ask SpringBoard to show.
typedef NS_ENUM(uint64_t, IBDemo) {
    IBDemoRing,       // the island swelling, with the ring
    IBDemoCharging,   // and iOS's own, without anything changing
    IBDemoSilent,
    // Recreations of the Dynamic Island animations from the reference video.
    // Kept at 10+ so they cannot collide with iOS's own demos above.
    IBDemoShowRing = 10,
    IBDemoShowSilent,
    IBDemoShowDND,
    IBDemoShowVoiceMemo,
    IBDemoShowSaved,
    IBDemoShowSiri,
    IBDemoShowMusic,
    IBDemoShowTranslate,
    IBDemoShowSequence,
};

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
static NSString *const kIBBlur = @"blur";                   // the island's content blurs as it changes
static NSString *const kIBBanner = @"banner";               // banners moved down
static NSString *const kIBBannerX = @"bannerX";             // and by these
static NSString *const kIBBannerY = @"bannerY";             // further
static NSString *const kIBIdleDot = @"idleDot";             // red camera dot in the bare island
static NSString *const kIBShowHaptic = @"showHaptic";       // buzz as a video scene changes shape
static NSString *const kIBMirror = @"mirror";               // play the recreated scenes on real iOS events

static inline NSDictionary<NSString *, id> *IBDefaults(void) {
    return @{
        kIBIsland : @YES, kIBWidth : @76, kIBScale : @100, kIBOpacity : @100, kIBColor : @"",
        kIBNoOutline : @NO, kIBHideIdle : @YES, kIBHideLandscape : @YES, kIBBelowNotch : @NO, kIBOffsetX : @0,
        kIBOffsetY : @0, kIBBounce : @YES, kIBHaptic : @YES, kIBIcons : @YES, kIBRainbow : @YES,
        kIBRingIdle : @NO, kIBRingStyle : @"rainbow", kIBRingColor : @"#00E5FF", kIBBlur : @YES,
        kIBBanner : @NO, kIBBannerX : @0, kIBBannerY : @0,
        kIBIdleDot : @NO, kIBShowHaptic : @YES, kIBMirror : @YES,
    };
}

static inline NSString *IBMachine(void) {
    struct utsname name;
    uname(&name);
    return @(name.machine);
}

// Whether the screen has a notch; the iPhone 8 and 8 Plus, which can have the
// island as well, have none.
static inline BOOL IBHasNotch(void) {
    return ![@[ @"iPhone10,1", @"iPhone10,2", @"iPhone10,4", @"iPhone10,5" ] containsObject:IBMachine()];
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
