// SPDX-License-Identifier: MIT
//
// The settings, shared by the panel (SpringBoard), the Control Center module
// (SpringBoard) and the page in Settings. Whoever changes one posts
// CC_CHANGED, and the panel reads them again.
#pragma once
#import <Foundation/Foundation.h>
#import <notify.h>

#define CC_PACKAGE_ID "com.vetcuongje.coreclock"
#define CC_VERSION "2.0.0"
#define CC_CHANGED CC_PACKAGE_ID ".changed"

static inline NSDictionary<NSString *, NSNumber *> *CCDefaults(void) {
    static NSDictionary *defaults;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        defaults = @{
            @"enabled" : @YES,
            @"compact" : @NO,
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
