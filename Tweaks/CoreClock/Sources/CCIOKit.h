// SPDX-License-Identifier: MIT
//
// IOKit, resolved at run time.
#pragma once
#import <Foundation/Foundation.h>
#import <dlfcn.h>
#import <mach/mach.h>

typedef mach_port_t CCObject;

typedef struct {
    CCObject (*fromPath)(mach_port_t, const char *);
    CCObject (*matchingService)(mach_port_t, CFDictionaryRef CF_RELEASES_ARGUMENT);
    CFMutableDictionaryRef (*matching)(const char *);
    kern_return_t (*properties)(CCObject, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
    CFTypeRef (*property)(CCObject, CFStringRef, CFAllocatorRef, uint32_t);
    kern_return_t (*children)(CCObject, const char *, CCObject *);
    kern_return_t (*name)(CCObject, char *);
    CCObject (*next)(CCObject);
    kern_return_t (*release)(CCObject);
} CCIOKitCalls;

extern CCIOKitCalls IOKit;

/// False when IOKit cannot be used; nothing else here may be called then.
bool CCLoadIOKit(void);
