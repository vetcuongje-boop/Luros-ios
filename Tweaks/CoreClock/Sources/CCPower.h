// SPDX-License-Identifier: MIT
//
// The performance mode. SpringBoard owns the settings and publishes what is
// wanted; Power.m inside thermalmonitord does it and publishes how that went.
// Both go through the 64-bit state of a notification: thermalmonitord cannot
// read our preferences.
#pragma once
#include <stdbool.h>
#include <stdint.h>

typedef enum { CCModeNormal, CCModeSaver, CCModeGame } CCMode;

// Percent of the power iOS lets the CPU and the GPU use. Saver: never more
// than this. Game: iOS may not go below this when the phone is hot.
typedef struct {
    CCMode mode;
    int cpu, gpu;
} CCPowerRequest;

enum { CCLowestPercent = 20 };  // below this the phone is hardly usable

typedef enum {
    CCPowerLoaded = 1,       // Power.m runs in thermalmonitord
    CCPowerUnsupported = 2,  // this iOS has not got what it needs
    CCPowerReady = 4,        // it has found the controller
    CCPowerTooHot = 8,       // game mode waits for the phone to cool down
    CCPowerPackage = 16,     // iOS limits CPU and GPU as one
} CCPowerFlags;

typedef struct {
    int flags;
    CCMode mode;
    int cpu, gpu;        // mW at 100 %
} CCPowerStatus;

static int CCPercent(int value) {
    return value < CCLowestPercent ? CCLowestPercent : value > 100 ? 100 : value;
}

static uint64_t CCPackRequest(CCPowerRequest r) {
    if (r.mode != CCModeSaver && r.mode != CCModeGame) return 0;
    return (uint64_t)r.mode | (uint64_t)CCPercent(r.cpu) << 8 | (uint64_t)CCPercent(r.gpu) << 16;
}

/// Anything that is not a request is normal mode.
static CCPowerRequest CCUnpackRequest(uint64_t state) {
    int mode = (int)(state & 255);
    if (state >> 24 != 0 || (mode != CCModeSaver && mode != CCModeGame)) return (CCPowerRequest){CCModeNormal, 100, 100};
    return (CCPowerRequest){(CCMode)mode, CCPercent((int)(state >> 8 & 255)), CCPercent((int)(state >> 16 & 255))};
}

static uint64_t CCPackStatus(CCPowerStatus s) {
    return (uint64_t)(s.flags & 255) | (uint64_t)(s.mode & 255) << 8 | (uint64_t)(s.cpu & 0xFFFF) << 16 |
           (uint64_t)(s.gpu & 0xFFFF) << 32;
}

static CCPowerStatus CCUnpackStatus(uint64_t state) {
    return (CCPowerStatus){(int)(state & 255), (CCMode)(state >> 8 & 255), (int)(state >> 16 & 0xFFFF),
                           (int)(state >> 32 & 0xFFFF)};
}

// What goes in the list of limits: iOS uses the lowest ceiling, or the highest
// floor where that is above it.
typedef struct {
    int cpuCeiling, gpuCeiling, cpuFloor, gpuFloor;
} CCLimits;

static CCLimits CCLimitsFor(CCPowerRequest r, bool tooHot) {
    CCLimits none = {101, 101, 0, 0};
    if (r.mode == CCModeSaver) return (CCLimits){r.cpu, r.gpu, 0, 0};
    if (r.mode == CCModeGame && !tooHot) return (CCLimits){101, 101, r.cpu, r.gpu};
    return none;
}

/// Whether game mode has to let iOS slow the phone down. `battery` in °C and
/// `pressure` as iOS counts it (0, 10 light, 20 moderate, 30 heavy...), below 0
/// when not known. It stops early for the battery, which heat wears out, and
/// starts again only when the phone is clearly cooler.
static bool CCTooHot(bool already, double battery, int pressure) {
    bool hasBattery = battery > -30 && battery < 100;
    if (!hasBattery && pressure < 0) return true;
    if (already) return (hasBattery && battery >= 42) || pressure > 10;
    return (hasBattery && battery >= 45) || pressure >= 30;
}

#ifdef __OBJC__
#import <Foundation/Foundation.h>
#import <notify.h>

#define CC_POWER_REQUEST "com.vetcuongje.coreclock.power"
#define CC_POWER_STATUS "com.vetcuongje.coreclock.power.status"
// For the report: the targets iOS works with, in mW: package, CPU, GPU.
#define CC_POWER_TARGETS "com.vetcuongje.coreclock.power.targets"

/// notifyd forgets a state once nobody has the name open: every name used here
/// stays open for good.
static inline int CCPowerToken(const char *name) {
    static NSMutableDictionary<NSString *, NSNumber *> *tokens;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        tokens = [NSMutableDictionary dictionary];
    });
    @synchronized(tokens) {
        NSNumber *known = tokens[@(name)];
        if (known != nil) return known.intValue;
        int token = NOTIFY_TOKEN_INVALID;
        if (notify_register_check(name, &token) != NOTIFY_STATUS_OK) return NOTIFY_TOKEN_INVALID;
        tokens[@(name)] = @(token);
        return token;
    }
}

static inline uint64_t CCPowerState(const char *name) {
    uint64_t state = 0;
    int token = CCPowerToken(name);
    return token != NOTIFY_TOKEN_INVALID && notify_get_state(token, &state) == NOTIFY_STATUS_OK ? state : 0;
}

/// Tells the others only when something changed.
static inline void CCSetPowerState(const char *name, uint64_t state) {
    int token = CCPowerToken(name);
    if (token == NOTIFY_TOKEN_INVALID || CCPowerState(name) == state) return;
    if (notify_set_state(token, state) == NOTIFY_STATUS_OK) notify_post(name);
}
#endif
