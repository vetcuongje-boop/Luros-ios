// SPDX-License-Identifier: MIT
//
// island14-gestalt apply|on|off, run as root by the package's scripts: apply
// turns the island on unless it is switched off in Settings, off puts the
// screen back as it was before the package. Cache.m does the work.
#import "Cache.h"
#import "Keys.h"
#import "Recorders.h"
#import <stdio.h>

// Settings' switch for the island, of the user the settings belong to.
static BOOL IBWanted(void) {
    CFPropertyListRef value = CFPreferencesCopyValue((__bridge CFStringRef)kIBIsland, IB_DOMAIN, CFSTR("mobile"),
                                                     kCFPreferencesAnyHost);
    id wanted = CFBridgingRelease(value);
    return wanted == nil || [wanted boolValue];
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        const char *action = argc == 2 ? argv[1] : "";
        BOOL on = strcmp(action, "on") == 0;
        if (strcmp(action, "apply") == 0) {
            if (!IBWanted()) {
                printf("Island14: island đang tắt trong Cài đặt\n");
                return 0;
            }
            on = YES;
        } else if (!on && strcmp(action, "off") != 0) {
            fprintf(stderr, "Cách dùng: island14-gestalt apply|on|off\n");
            return 2;
        }
        // Nothing to put back if the package never turned the island on.
        if (!on && !IBHasIslandBackup()) {
            return 0;
        }
        NSString *message = nil;
        BOOL done = IBSetIslandCache(on, &message);
        fprintf(done ? stdout : stderr, "Island14: %s\n", message.UTF8String);
        if (done) {
            IBEndRecorders(NULL);
        }
        return done ? 0 : 1;
    }
}
