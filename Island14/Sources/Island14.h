// SPDX-License-Identifier: MIT
// What Tweak.m and Island.m share.
#import <Foundation/Foundation.h>
#import <objc/runtime.h>
#import <os/log.h>

os_log_t IBLog(void);

// Overrides a method in cls itself; does nothing if cls has none.
void IBHook(Class cls, SEL selector, IMP replacement, IMP *original);

#pragma mark Island.m, the island of our own

// Every process calls this first.
void IBStartIsland(void);

// Whether the island is ours: a notched iPhone without VisibleIsland.
BOOL IBOwnsIsland(void);

// Adds a line to the report testers can send, which only SpringBoard with our
// island keeps.
void IBReport(NSString *format, ...) NS_FORMAT_FUNCTION(1, 2);
