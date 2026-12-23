// SPDX-License-Identifier: MIT
//
// The settings, shared by the panel (SpringBoard), the Control Center module
// (SpringBoard) and the page in Settings. Whoever changes one posts
// CC_CHANGED, and the panel reads them again.
#pragma once
#import <Foundation/Foundation.h>
#import <notify.h>

#import "CCPower.h"

#define CC_PACKAGE_ID "com.vetcuongje.coreclock"
#define CC_VERSION "2.3.0"
#define CC_CHANGED CC_PACKAGE_ID ".changed"

static inline NSDictionary<NSString *, NSNumber *> *CCDefaults(void) {
    static NSDictionary *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = @{
            @"enabled" : @YES,
            @"compact" : @NO,
            @"mode" : @(CCModeNormal),
            @"saverClock" : @1400,  // MHz of the performance cores in saver mode, 600...2400
            @"saver30" : @YES,      // apps at 30 fps in saver mode
            @"gameFloor" : @1.0,  // least power in game mode, 0.5...1
            @"locked" : @NO,
            @"interval" : @1.0,     // seconds, 0.1...5
            @"scale" : @1.0,        // 0.6...1.8
            @"background" : @0.72,  // opacity, 0...1
            @"text" : @1.0,         // opacity, 0.2...1
            @"corner" : @16.0,      // points, 0...32
            @"showCPU" : @YES,
            @"showCores" : @YES,
            @"showGPU" : @YES,
            @"showClock" : @YES,
            @"showLoad" : @YES,
            @"showBars" : @YES,
            @"showDevice" : @YES,
            @"showTemperature" : @YES,
            @"showPower" : @YES,
            @"showMemory" : @YES,
            @"showBattery" : @YES,
            @"showNetwork" : @YES,
            @"showStorage" : @NO,
            @"showHealth" : @NO,
            @"showThermal" : @NO,
            @"showMode" : @YES,
        };
    });
    return defaults;
}

static inline NSNumber *CCPref(NSString *key) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, CFSTR(CC_PACKAGE_ID)));
    return [value isKindOfClass:NSNumber.class] ? value : CCDefaults()[key];
}

/// `value` nil goes back to the default.
static inline void CCSetPref(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, CFSTR(CC_PACKAGE_ID));
    CFPreferencesAppSynchronize(CFSTR(CC_PACKAGE_ID));
    notify_post(CC_CHANGED);
}

/// What the settings ask of Power.m. Of saver mode, CCGovernor.m finds the percent.
static inline CCPowerRequest CCWantedPower(void) {
    CCMode mode = (CCMode)CCPref(@"mode").intValue;
    NSNumber *part = mode == CCModeGame ? CCPref(@"gameFloor") : @1;
    return (CCPowerRequest){mode, (int)lround(part.doubleValue * 100)};
}

/// What is being done about it, in a few words (under 32 bytes: see CCTile).
static inline NSString *CCPowerText(void) {
    CCPowerRequest wanted = CCUnpackRequest(CCPackRequest(CCWantedPower()));
    CCPowerStatus status = CCUnpackStatus(CCPowerState(CC_POWER_STATUS));
    bool working = (status.flags & CCPowerReady) != 0;
    if (wanted.mode == CCModeForce) {
        // The clocks go up without Power.m; only iOS's limit when hot stays.
        uint64_t force = CCPowerState(CC_POWER_FORCE);
        if (force == CCForceHot) return @"Máy nóng, tạm ngưng";
        if (force != CCForceOn) return @"Đang áp dụng…";
        return status.flags & CCPowerLoaded ? @"Đang ép mọi nhân" : @"Đang ép, cần reboot";
    }
    if (!(status.flags & CCPowerLoaded)) return @"Cần userspace reboot";
    if (status.flags & CCPowerUnsupported) return @"iOS này không hỗ trợ";
    if (!working) return @"Đang chờ iOS…";
    if (status.mode != wanted.mode) return @"Đang áp dụng…";
    if (wanted.mode == CCModeSaver) return [NSString stringWithFormat:@"P tối đa %d MHz", CCPref(@"saverClock").intValue];
    if (wanted.mode == CCModeGame) {
        if (status.flags & CCPowerTooHot) return @"Máy nóng, tạm ngưng";
        return [NSString stringWithFormat:@"Giữ CPU từ %d%%", wanted.cpu];
    }
    return @"Sẵn sàng";
}

/// Where the result of a check is kept: first, steady P, steady E, and P and E
/// as iOS counts them, in MHz.
static inline NSString *CCCheckKey(int mode) {
    return [NSString stringWithFormat:@"check%d", mode];
}
