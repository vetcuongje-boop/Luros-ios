// SPDX-License-Identifier: MIT
//
// "On" has iOS take a notched iPhone for a 14 Pro, so that a respring brings up
// the Dynamic Island: it sets ArtworkDeviceSubType to 2556 in MobileGestalt's
// cache, which is how VisibleIsland turns its island on. (GestaltX's
// alternate island flag for iOS 17+ is deliberately not set here: iOS 16's
// MobileGestalt does not know it and rebuilt the whole cache without it,
// subtype included, island and all.) "Off" puts back what
// was there before. Nothing is faked at run time, so without the tweak's effects
// the island is iOS's own.
#import "Cache.h"
#import "Keys.h"
#import <sys/stat.h>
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
// The alternate Dynamic Island capability, as GestaltX's preset sets it.
static NSString *const IBFlagKey = @"YlEtTtHlNesRBMal1CqRaA";
static NSString *const IBFlagPresentKey = @"FlagPresent";   // it was there before us
static NSString *const IBFlagOriginalKey = @"FlagOriginal"; // and what it held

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
static BOOL IBWriteCache(NSMutableDictionary *cache, NSPropertyListFormat format) {
    const char *path = IBCachePath.fileSystemRepresentation;
    struct stat info;
    BOOL known = stat(path, &info) == 0;
    NSData *data = [NSPropertyListSerialization dataWithPropertyList:cache format:format options:0 error:NULL];
    if (data == nil || ![data writeToFile:IBCachePath atomically:YES]) {
        return NO;
    }
    if (known) {
        chown(path, info.st_uid, info.st_gid);
        chmod(path, info.st_mode & 07777);
    }
    return YES;
}

BOOL IBHasIslandBackup(void) {
    return [NSDictionary dictionaryWithContentsOfFile:IBBackupPath] != nil;
}

BOOL IBSetIslandCache(BOOL on, NSString **message) {
    NSString *machine = IBMachine();
    long own = IBOwnSubtype(machine.UTF8String);
    if (own == 0) {
        *message = [NSString stringWithFormat:@"%@ không phải iPhone tai thỏ, giữ nguyên MobileGestalt", machine];
        return YES;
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
    NSMutableDictionary *extra = [cache isKindOfClass:[NSDictionary class]] ? cache[@"CacheExtra"] : nil;
    NSMutableDictionary *traits = [extra isKindOfClass:[NSDictionary class]] ? extra[IBTraitsKey] : nil;
    if (![traits isKindOfClass:[NSDictionary class]]) {
        *message = [NSString stringWithFormat:@"%@ trong MobileGestalt (%@)",
                    data == nil ? @"không mở được file cache" : @"không thấy ArtworkTraits", machine];
        return NO;
    }
    long current = [traits[IBSubtypeKey] integerValue];
    NSDictionary *backup = [NSDictionary dictionaryWithContentsOfFile:IBBackupPath];

    if (on) {
        if (backup == nil) {
            // An island already on, such as VisibleIsland's, is not the phone's
            // own. The flag's original state is kept with it, so "off" below
            // puts back exactly what was there, absent included.
            long original = current != 0 && !IBIsIslandSubtype(current) ? current : own;
            NSMutableDictionary *record = [@{IBOriginalKey : @(original)} mutableCopy];
            if (extra[IBFlagKey] != nil) {
                record[IBFlagPresentKey] = @YES;
                record[IBFlagOriginalKey] = extra[IBFlagKey];
            }
            [record writeToFile:IBBackupPath atomically:YES];
            backup = record;
        }
        BOOL changed = NO;
        if (!IBIsIslandSubtype(current)) {
            traits[IBSubtypeKey] = @(IBIslandSubtype);
            changed = YES;
        }
        // A leftover flag from 5.3 (which set it, see the header) goes back
        // out; it was never part of the phone's own cache unless the backup
        // recorded it there before us.
        if (extra[IBFlagKey] != nil && ![backup[IBFlagPresentKey] boolValue]) {
            [extra removeObjectForKey:IBFlagKey];
            changed = YES;
        }
        if (changed && !IBWriteCache(cache, format)) {
            *message = @"không ghi được MobileGestalt";
            return NO;
        }
        *message = changed ? [NSString stringWithFormat:@"%@ = %ld, respring để áp dụng",
                                                    IBSubtypeKey, IBIslandSubtype]
                           : [NSString stringWithFormat:@"island đã bật sẵn (%ld)", current];
        return YES;
    }

    // Without a backup, such as with VisibleIsland's island only, put back the
    // phone's own; a flag we never added is not ours to remove.
    long original = [backup[IBOriginalKey] integerValue] ?: own;
    BOOL changed = NO;
    if (current == 0 || IBIsIslandSubtype(current)) {
        traits[IBSubtypeKey] = @(original);
        changed = YES;
    }
    if (backup != nil && ![backup[IBFlagPresentKey] boolValue] && extra[IBFlagKey] != nil) {
        [extra removeObjectForKey:IBFlagKey];
        changed = YES;
    }
    if (!changed) {
        *message = [NSString stringWithFormat:@"island đang tắt sẵn (%ld)", current];
    } else if (!IBWriteCache(cache, format)) {
        *message = @"không ghi được MobileGestalt";
        return NO;
    } else {
        *message = [NSString stringWithFormat:@"%@ = %ld, respring để áp dụng", IBSubtypeKey, original];
    }
    [NSFileManager.defaultManager removeItemAtPath:IBBackupPath error:NULL];
    return YES;
}
