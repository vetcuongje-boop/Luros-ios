// SPDX-License-Identifier: MIT
//
// island14-gestalt on|off, run as root by the package's scripts.
//
// "on" has iOS take a notched iPhone for a 14 Pro, so that a respring brings up
// the Dynamic Island: it sets ArtworkDeviceSubType to 2556 in MobileGestalt's
// cache, which is how VisibleIsland turns its island on. "off" puts back what
// was there before. Nothing is faked at run time, so without the tweak's effects
// the island is iOS's own.
#import <Foundation/Foundation.h>
#import <stdio.h>
#import <sys/stat.h>
#import <sys/utsname.h>
#import <unistd.h>

static NSString *const IBCachePath =
    @"/var/containers/Shared/SystemGroup/systemgroup.com.apple.mobilegestaltcache/Library/Caches/"
    @"com.apple.MobileGestalt.plist";
// The subtype "off" puts back.
static NSString *const IBBackupPath = @"/var/mobile/Library/Preferences/com.vetcuongje.island14.gestalt.plist";
static NSString *const IBTraitsKey = @"oPeik/9e8lQWMszEjbPzng"; // ArtworkTraits
static NSString *const IBSubtypeKey = @"ArtworkDeviceSubType";
static NSString *const IBOriginalKey = @"Original";
static const long IBIslandSubtype = 2556; // iPhone 14 Pro

// The notched iPhones that iOS 16 to 18 run on, with their own subtypes; 0 for
// any other.
static long IBOwnSubtype(const char *machine) {
    static const struct {
        const char *machine;
        long subtype;
    } phones[] = {
        {"iPhone10,3", 2436}, {"iPhone10,6", 2436},                       // X
        {"iPhone11,2", 2436}, {"iPhone11,4", 2688}, {"iPhone11,6", 2688}, // XS, XS Max
        {"iPhone11,8", 1792},                                             // XR
        {"iPhone12,1", 1792}, {"iPhone12,3", 2436}, {"iPhone12,5", 2688}, // 11, 11 Pro, 11 Pro Max
        {"iPhone13,1", 2340}, {"iPhone13,2", 2532}, {"iPhone13,3", 2532}, // 12 mini, 12, 12 Pro
        {"iPhone13,4", 2778},                                             // 12 Pro Max
        {"iPhone14,4", 2340}, {"iPhone14,5", 2532}, {"iPhone14,2", 2532}, // 13 mini, 13, 13 Pro
        {"iPhone14,3", 2778},                                             // 13 Pro Max
        {"iPhone14,7", 2532}, {"iPhone14,8", 2778}, {"iPhone17,5", 2532}, // 14, 14 Plus, 16e
    };
    for (size_t i = 0; i < sizeof(phones) / sizeof(phones[0]); i++) {
        if (strcmp(machine, phones[i].machine) == 0) {
            return phones[i].subtype;
        }
    }
    return 0;
}

static BOOL IBIsIslandSubtype(long subtype) {
    return subtype == 2556 || subtype == 2622 || subtype == 2796 || subtype == 2868;
}

// Writes the cache back in its own format, owner and mode.
static BOOL IBWriteSubtype(NSMutableDictionary *cache, NSMutableDictionary *traits, long subtype,
                           NSPropertyListFormat format) {
    traits[IBSubtypeKey] = @(subtype);
    const char *path = IBCachePath.fileSystemRepresentation;
    struct stat info;
    BOOL known = stat(path, &info) == 0;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:cache format:format options:0 error:NULL];
    if (![data writeToFile:IBCachePath atomically:YES]) {
        fprintf(stderr, "Island14: không ghi được MobileGestalt\n");
        return NO;
    }
    if (known) {
        chown(path, info.st_uid, info.st_gid);
        chmod(path, info.st_mode & 07777);
    }
    printf("Island14: %s = %ld, respring để áp dụng\n", IBSubtypeKey.UTF8String, subtype);
    return YES;
}

int main(int argc, char *argv[]) {
    @autoreleasepool {
        const char *action = argc == 2 ? argv[1] : "";
        BOOL on = strcmp(action, "on") == 0;
        if (!on && strcmp(action, "off") != 0) {
            fprintf(stderr, "Cách dùng: island14-gestalt on|off\n");
            return 2;
        }
        struct utsname name;
        uname(&name);
        long own = IBOwnSubtype(name.machine);
        if (own == 0) {
            printf("Island14: %s không phải iPhone tai thỏ, giữ nguyên MobileGestalt\n", name.machine);
            return 0;
        }

        NSData *data = [NSData dataWithContentsOfFile:IBCachePath];
        NSPropertyListFormat format = NSPropertyListXMLFormat_v1_0;
        NSMutableDictionary *cache = nil;
        if (data != nil) {
            cache = [NSPropertyListSerialization propertyListWithData:data
                                                              options:NSPropertyListMutableContainersAndLeaves
                                                               format:&format
                                                                error:NULL];
        }
        NSMutableDictionary *traits = [cache isKindOfClass:[NSDictionary class]] ? cache[@"CacheExtra"][IBTraitsKey] : nil;
        if (![traits isKindOfClass:[NSDictionary class]]) {
            fprintf(stderr, "Island14: %s trong MobileGestalt (%s)\n",
                    data == nil ? "không mở được file cache" : "không thấy ArtworkTraits", name.machine);
            return 1;
        }
        long current = [traits[IBSubtypeKey] integerValue];
        NSDictionary *backup = [NSDictionary dictionaryWithContentsOfFile:IBBackupPath];

        if (on) {
            if (backup == nil) {
                // An island already on, such as VisibleIsland's, is not the
                // phone's own.
                long original = current != 0 && !IBIsIslandSubtype(current) ? current : own;
                [@{IBOriginalKey : @(original)} writeToFile:IBBackupPath atomically:YES];
            }
            if (IBIsIslandSubtype(current)) {
                printf("Island14: island đã bật sẵn (%ld)\n", current);
                return 0;
            }
            return IBWriteSubtype(cache, traits, IBIslandSubtype, format) ? 0 : 1;
        }

        if (backup == nil) {
            return 0;
        }
        long original = [backup[IBOriginalKey] integerValue] ?: own;
        // Anything else was set since "on", and is left alone.
        if ((current == 0 || IBIsIslandSubtype(current)) && !IBWriteSubtype(cache, traits, original, format)) {
            return 1;
        }
        [NSFileManager.defaultManager removeItemAtPath:IBBackupPath error:NULL];
        return 0;
    }
}
