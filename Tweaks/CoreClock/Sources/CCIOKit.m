// SPDX-License-Identifier: MIT
#import "CCIOKit.h"

CCIOKitCalls IOKit;

static bool Load(void) {
    void *image = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
    if (image == NULL) return false;
    IOKit.fromPath = dlsym(image, "IORegistryEntryFromPath");
    IOKit.matchingService = dlsym(image, "IOServiceGetMatchingService");
    IOKit.matching = dlsym(image, "IOServiceMatching");
    IOKit.properties = dlsym(image, "IORegistryEntryCreateCFProperties");
    IOKit.property = dlsym(image, "IORegistryEntryCreateCFProperty");
    IOKit.children = dlsym(image, "IORegistryEntryGetChildIterator");
    IOKit.name = dlsym(image, "IORegistryEntryGetName");
    IOKit.next = dlsym(image, "IOIteratorNext");
    IOKit.release = dlsym(image, "IOObjectRelease");
    return IOKit.fromPath && IOKit.matchingService && IOKit.matching && IOKit.properties && IOKit.property &&
           IOKit.children && IOKit.name && IOKit.next && IOKit.release;
}

bool CCLoadIOKit(void) {
    static bool loaded;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        loaded = Load();
    });
    return loaded;
}
