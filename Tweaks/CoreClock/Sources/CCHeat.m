// SPDX-License-Identifier: MIT
#import "CCHeat.h"

#import "CCIOKit.h"
#import "CCPower.h"

static double BatteryTemperature(void) {
    if (!CCLoadIOKit()) return -100;
    CCObject battery = IOKit.matchingService(MACH_PORT_NULL, IOKit.matching("AppleSmartBattery"));
    if (!battery) return -100;
    id value = CFBridgingRelease(IOKit.property(battery, CFSTR("Temperature"), kCFAllocatorDefault, 0));
    IOKit.release(battery);
    return [value isKindOfClass:NSNumber.class] ? [value doubleValue] / 100 : -100;
}

static int ThermalPressure(void) {
    // kOSThermalNotificationPressureLevelName
    int token = CCPowerToken("com.apple.system.thermalpressurelevel");
    uint64_t level = 0;
    if (token == NOTIFY_TOKEN_INVALID || notify_get_state(token, &level) != NOTIFY_STATUS_OK) return -1;
    return (int)MIN(level, 100ull);
}

bool CCReadTooHot(bool already) {
    return CCTooHot(already, BatteryTemperature(), ThermalPressure());
}
