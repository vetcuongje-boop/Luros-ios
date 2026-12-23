// SPDX-License-Identifier: MIT
//
// The performance mode, inside thermalmonitord: the daemon that tells the
// kernel how much power the CPU and the GPU may use.
//
// Its MitigationController keeps a list of ceilings and a list of floors, in
// percent, with one place for each part of the daemon that wants a limit. This
// takes a place nobody uses and leaves the rest of the daemon as it is, so
// iOS's own limits, its overheating screen and the protection in the kernel
// keep working. Nothing can go above the clock the chip was made for.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>

#import "CCIOKit.h"
#import "CCPower.h"

// thermalmonitord's own class.
@interface MitigationController : NSObject
- (void)updateCPU;
- (void)updateGPU;
- (void)setCPUPowerCeiling:(int)percent fromDecisionSource:(int)place;
- (void)setGPUPowerCeiling:(int)percent fromDecisionSource:(int)place;
- (void)setCPUPowerFloor:(int)percent fromDecisionSource:(int)place;
- (void)setGPUPowerFloor:(int)percent fromDecisionSource:(int)place;
- (void)setCPUPowerZoneTarget:(int)percent;
- (void)setGPUPowerZoneTarget:(int)percent;
@end

enum { Places = 6 };

// All on `Queue`.
static dispatch_queue_t Queue;
static MitigationController *Controller;
static int Place;
static CCPowerStatus Status;
static CCPowerRequest Zones = {CCModeNormal, 100, 100};  // set last
static dispatch_source_t HeatTimer;
static bool HasIOKit;

// MARK: thermalmonitord's variables, by name

static void *Variable(const char *name, const char *type) {
    Ivar ivar = class_getInstanceVariable(object_getClass(Controller), name);
    if (ivar == NULL || strcmp(ivar_getTypeEncoding(ivar) ?: "", type) != 0) return NULL;
    return (char *)(__bridge void *)Controller + ivar_getOffset(ivar);
}

static int Integer(const char *name) {
    const int *value = Variable(name, "i");
    return value ? *value : 0;
}

static bool Flag(const char *name) {
    const bool *value = Variable(name, "B");
    return value && *value;
}

/// Everything this calls, with the arguments it expects.
static bool IsSupported(Class controller) {
    if (controller == Nil) return false;
    const struct {
        SEL name;
        const char *type;
    } methods[] = {
        {@selector(updateCPU), "v16@0:8"},
        {@selector(updateGPU), "v16@0:8"},
        {@selector(setCPUPowerCeiling:fromDecisionSource:), "v24@0:8i16i20"},
        {@selector(setGPUPowerCeiling:fromDecisionSource:), "v24@0:8i16i20"},
        {@selector(setCPUPowerFloor:fromDecisionSource:), "v24@0:8i16i20"},
        {@selector(setGPUPowerFloor:fromDecisionSource:), "v24@0:8i16i20"},
        {@selector(setCPUPowerZoneTarget:), "v20@0:8i16"},
        {@selector(setGPUPowerZoneTarget:), "v20@0:8i16"},
    };
    for (size_t i = 0; i < sizeof(methods) / sizeof(*methods); i++) {
        Method method = class_getInstanceMethod(controller, methods[i].name);
        if (method == NULL || strcmp(method_getTypeEncoding(method) ?: "", methods[i].type) != 0) return false;
    }
    for (const char **name = (const char *[]){"ceilingListCPU", "ceilingListSGX", "floorListCPU", "floorListGPU", NULL};
         *name; name++) {
        Ivar ivar = class_getInstanceVariable(controller, *name);
        if (ivar == NULL || strcmp(ivar_getTypeEncoding(ivar) ?: "", "[6i]") != 0) return false;
    }
    return true;
}

// MARK: What is wanted

static double BatteryTemperature(void) {
    if (!HasIOKit) return -100;
    CCObject battery = IOKit.matchingService(MACH_PORT_NULL, IOKit.matching("AppleSmartBattery"));
    if (!battery) return -100;
    id value = CFBridgingRelease(IOKit.property(battery, CFSTR("Temperature"), kCFAllocatorDefault, 0));
    IOKit.release(battery);
    return [value isKindOfClass:NSNumber.class] ? [value doubleValue] / 100 : -100;
}

static int ThermalPressure(void) {
    static int token = NOTIFY_TOKEN_INVALID;
    // kOSThermalNotificationPressureLevelName
    if (token == NOTIFY_TOKEN_INVALID &&
        notify_register_check("com.apple.system.thermalpressurelevel", &token) != NOTIFY_STATUS_OK) {
        token = NOTIFY_TOKEN_INVALID;
        return -1;
    }
    uint64_t level = 0;
    return notify_get_state(token, &level) == NOTIFY_STATUS_OK ? (int)MIN(level, 100ull) : -1;
}

static void Report(void) {
    CCSetPowerState(CC_POWER_STATUS, CCPackStatus(Status));
    if (Controller == nil) return;
    // iOS computes its targets on its own queues, a moment later.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), Queue, ^{
        CCSetPowerState(CC_POWER_TARGETS, (uint64_t)(Integer("_packagePowerZoneTarget") & 0xFFFF) |
                                              (uint64_t)(Integer("_currentCPUPowerTarget") & 0xFFFF) << 16 |
                                              (uint64_t)(Integer("_currentGPUPowerTarget") & 0xFFFF) << 32);
    });
}

static void Apply(void) {
    CCPowerRequest request = CCUnpackRequest(CCPowerState(CC_POWER_REQUEST));
    bool wasHot = (Status.flags & CCPowerTooHot) != 0, hot = false;
    if (request.mode == CCModeGame) {
        hot = CCTooHot(wasHot, BatteryTemperature(), ThermalPressure());
        if (HeatTimer == nil) {
            HeatTimer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, Queue);
            dispatch_source_set_timer(HeatTimer, dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), 5 * NSEC_PER_SEC,
                                      NSEC_PER_SEC);
            dispatch_source_set_event_handler(HeatTimer, ^{
                Apply();
            });
            dispatch_resume(HeatTimer);
        }
    } else if (HeatTimer != nil) {
        dispatch_source_cancel(HeatTimer);
        HeatTimer = nil;
    }
    Status.mode = request.mode;
    Status.flags = hot ? Status.flags | CCPowerTooHot : Status.flags & ~CCPowerTooHot;

    if (Controller != nil) {
        CCLimits limits = CCLimitsFor(request, hot);
        [Controller setCPUPowerCeiling:limits.cpuCeiling fromDecisionSource:Place];
        [Controller setGPUPowerCeiling:limits.gpuCeiling fromDecisionSource:Place];
        [Controller setCPUPowerFloor:limits.cpuFloor fromDecisionSource:Place];
        [Controller setGPUPowerFloor:limits.gpuFloor fromDecisionSource:Place];
        [Controller updateCPU];
        [Controller updateGPU];
        // Where CPU and GPU share one limit, iOS leaves the limit of each one
        // alone, and a ceiling for only one of them would do nothing.
        if (Status.flags & CCPowerPackage) {
            int cpu = MIN(limits.cpuCeiling, 100), gpu = MIN(limits.gpuCeiling, 100);
            if (cpu != Zones.cpu) [Controller setCPUPowerZoneTarget:cpu];
            if (gpu != Zones.gpu) [Controller setGPUPowerZoneTarget:gpu];
            Zones.cpu = cpu;
            Zones.gpu = gpu;
        }
    }
    Report();
}

// MARK: Finding the controller

static void Found(MitigationController *controller) {
    if (Controller != nil) return;
    Controller = controller;
    Status.cpu = Integer("_maxCPUPower");
    Status.gpu = Integer("_maxGPUPower");
    // Older chips are limited by clock level instead: not handled.
    if (!Flag("_usesPowerZoneControl") || Status.cpu < 500 || Status.gpu < 500) {
        Controller = nil;
        Status.flags |= CCPowerUnsupported;
        Report();
        return;
    }
    if (Flag("_usesPackageControl")) Status.flags |= CCPowerPackage;
    // Places are handed out from 1 up. When all are taken, 0 is still free.
    Place = Integer("listPosition") < Places ? Places - 1 : 0;
    Status.flags |= CCPowerReady;
    os_log(OS_LOG_DEFAULT, "CoreClock: controller found, place %d, CPU %d mW, GPU %d mW, package %d", Place, Status.cpu,
           Status.gpu, (Status.flags & CCPowerPackage) != 0);
    Apply();
}

static void (*UpdateCPU)(id, SEL);

/// iOS calls this every few seconds; it is only needed the first time.
static void SeenUpdateCPU(MitigationController *self, SEL name) {
    UpdateCPU(self, name);
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // By then the daemon has finished starting and all places are taken.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), Queue, ^{
            Found(self);
        });
    });
}

__attribute__((constructor)) static void PowerInitialize(void) {
    if (strcmp(getprogname(), "thermalmonitord") != 0) return;
    Queue = dispatch_queue_create("com.vetcuongje.coreclock.power", DISPATCH_QUEUE_SERIAL);
    HasIOKit = CCLoadIOKit();
    Status.flags = CCPowerLoaded;
    Class controller = objc_getClass("MitigationController");
    if (!IsSupported(controller)) {
        Status.flags |= CCPowerUnsupported;
        os_log(OS_LOG_DEFAULT, "CoreClock: this thermalmonitord is not supported");
    } else {
        Method method = class_getInstanceMethod(controller, @selector(updateCPU));
        UpdateCPU = (void (*)(id, SEL))method_getImplementation(method);
        method_setImplementation(method, (IMP)SeenUpdateCPU);
        int token = 0;
        notify_register_dispatch(CC_POWER_REQUEST, &token, Queue, ^(int changed) {
            (void)changed;
            Apply();
        });
    }
    dispatch_async(Queue, ^{
        Report();
    });
}
