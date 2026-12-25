// SPDX-License-Identifier: MIT
#import "CCDevice.h"

#import <dlfcn.h>
#import <ifaddrs.h>
#import <mach/mach.h>
#import <net/if.h>
#import <net/if_var.h>
#import <sys/mount.h>
#import <sys/stat.h>
#import <sys/sysctl.h>
#import <time.h>

#import "CCIOKit.h"
#import "CCPrefs.h"

// Declared here, resolved at run time: not in the SDK.
typedef const void *CCHIDClient;
typedef const void *CCHIDService;
typedef const void *CCHIDEvent;

static struct {
    CCHIDClient (*create)(CFAllocatorRef);
    void (*match)(CCHIDClient, CFDictionaryRef);
    CFArrayRef (*services)(CCHIDClient);
    CFTypeRef (*property)(CCHIDService, CFStringRef);
    CCHIDEvent (*event)(CCHIDService, int64_t, int32_t, int64_t);
    double (*value)(CCHIDEvent, int32_t);
} HID;

enum { CCHIDTemperature = 15 };  // the event type; its value is field 15 << 16

static bool LoadHID(void) {
    void *image = dlopen("/System/Library/Frameworks/IOKit.framework/IOKit", RTLD_NOW);
    if (image == NULL) return false;
    HID.create = dlsym(image, "IOHIDEventSystemClientCreate");
    HID.match = dlsym(image, "IOHIDEventSystemClientSetMatching");
    HID.services = dlsym(image, "IOHIDEventSystemClientCopyServices");
    HID.property = dlsym(image, "IOHIDServiceClientCopyProperty");
    HID.event = dlsym(image, "IOHIDServiceClientCopyEvent");
    HID.value = dlsym(image, "IOHIDEventGetFloatValue");
    return HID.create && HID.match && HID.services && HID.property && HID.event && HID.value;
}

// iPhone model by hw.machine, for the chips this package runs on (arm64e).
static NSString *ModelName(NSString *machine) {
    static NSDictionary *names;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        names = @{
            @"iPhone11,2" : @"iPhone XS",       @"iPhone11,4" : @"iPhone XS Max",
            @"iPhone11,6" : @"iPhone XS Max",   @"iPhone11,8" : @"iPhone XR",
            @"iPhone12,1" : @"iPhone 11",       @"iPhone12,3" : @"iPhone 11 Pro",
            @"iPhone12,5" : @"iPhone 11 Pro Max", @"iPhone12,8" : @"iPhone SE 2",
            @"iPhone13,1" : @"iPhone 12 mini",  @"iPhone13,2" : @"iPhone 12",
            @"iPhone13,3" : @"iPhone 12 Pro",   @"iPhone13,4" : @"iPhone 12 Pro Max",
            @"iPhone14,2" : @"iPhone 13 Pro",   @"iPhone14,3" : @"iPhone 13 Pro Max",
            @"iPhone14,4" : @"iPhone 13 mini",  @"iPhone14,5" : @"iPhone 13",
            @"iPhone14,6" : @"iPhone SE 3",     @"iPhone14,7" : @"iPhone 14",
            @"iPhone14,8" : @"iPhone 14 Plus",  @"iPhone15,2" : @"iPhone 14 Pro",
            @"iPhone15,3" : @"iPhone 14 Pro Max",
        };
    });
    return names[machine] ?: machine;
}

static NSString *ChipName(NSString *machine) {
    NSDictionary *chips = @{
        @"iPhone11" : @"A12 Bionic", @"iPhone12" : @"A13 Bionic", @"iPhone13" : @"A14 Bionic",
        @"iPhone14" : @"A15 Bionic", @"iPhone15" : @"A16 Bionic",
    };
    return chips[[machine componentsSeparatedByString:@","].firstObject] ?: @"";
}

static NSString *Uptime(void) {
    struct timeval boot = {0};
    size_t size = sizeof(boot);
    if (sysctlbyname("kern.boottime", &boot, &size, NULL, 0) != 0 || boot.tv_sec == 0) return @"";
    long minutes = MAX(0, (long)(time(NULL) - boot.tv_sec) / 60);
    if (minutes < 60) return [NSString stringWithFormat:@" · bật %ld phút", minutes];
    if (minutes < 24 * 60) return [NSString stringWithFormat:@" · bật %ld giờ %ld phút", minutes / 60, minutes % 60];
    return [NSString stringWithFormat:@" · bật %ld ngày %ld giờ", minutes / 1440, minutes / 60 % 24];
}

static NSString *Speed(double bytes) {
    if (bytes < 0) return @"--";
    if (bytes >= 1e6) return [NSString stringWithFormat:@"%.1f MB/s", bytes / 1e6];
    return [NSString stringWithFormat:@"%.0f KB/s", bytes / 1e3];
}

@implementation CCDevice {
    bool _hasIOKit;
    NSString *_machine;
    CCHIDClient _client;
    NSArray *_sensors;  // temperature services
    NSArray<NSString *> *_sensorNames;
    double _readAt;                      // uptime in seconds, 0 never
    NSDictionary<NSString *, NSNumber *> *_readWith;
    CCTile _tiles[CCMaxTiles];
    int _tileCount;
    NSDictionary<NSString *, NSArray<NSNumber *> *> *_bytes;  // in, out of each interface
    double _bytesAt;
}

- (instancetype)initWithIOKit:(bool)hasIOKit {
    self = [super init];
    if (self == nil) return nil;
    _hasIOKit = hasIOKit;
    char machine[64] = "?";
    size_t size = sizeof(machine);
    sysctlbyname("hw.machine", machine, &size, NULL, 0);
    _machine = @(machine);
    [self findSensors];
    return self;
}

- (void)reset {
    _readAt = 0;
    _bytes = nil;
}

// MARK: Temperature

- (void)findSensors {
    _sensors = @[];
    _sensorNames = @[];
    if (!LoadHID()) return;
    _client = HID.create(kCFAllocatorDefault);
    if (_client == NULL) return;
    // Apple's vendor page, temperature sensor
    HID.match(_client, (__bridge CFDictionaryRef) @{@"PrimaryUsagePage" : @0xFF00, @"PrimaryUsage" : @5});
    _sensors = CFBridgingRelease(HID.services(_client)) ?: @[];
    NSMutableArray *names = [NSMutableArray array];
    for (id sensor in _sensors) {
        id name = CFBridgingRelease(HID.property((__bridge CCHIDService)sensor, CFSTR("Product")));
        [names addObject:[name isKindOfClass:NSString.class] ? name : @"?"];
    }
    _sensorNames = names;
}

/// -1 when the sensor has nothing to say.
- (double)temperatureOf:(NSUInteger)index {
    CCHIDEvent event = HID.event((__bridge CCHIDService)_sensors[index], CCHIDTemperature, 0, 0);
    if (event == NULL) return -1;
    double value = HID.value(event, CCHIDTemperature << 16);
    CFRelease(event);
    return value > 0 && value < 130 ? value : -1;
}

/// The hottest sensor on the chip. The names differ between models: the ones
/// inside the CPU and GPU are preferred to those of the die as a whole.
- (double)chipTemperature {
    for (NSArray<NSString *> *family in @[ @[ @"MTR Temp" ], @[ @"tdie", @"SOC", @"soc" ] ]) {
        double hottest = -1;
        for (NSUInteger i = 0; i < _sensors.count; i++) {
            for (NSString *part in family) {
                if ([_sensorNames[i] containsString:part]) hottest = MAX(hottest, [self temperatureOf:i]);
            }
        }
        if (hottest > 0) return hottest;
    }
    return -1;
}

// MARK: Battery

- (NSDictionary *)battery {
    if (!_hasIOKit) return @{};
    CCObject battery = IOKit.matchingService(MACH_PORT_NULL, IOKit.matching("AppleSmartBattery"));
    if (!battery) return @{};
    CFMutableDictionaryRef properties = NULL;
    kern_return_t result = IOKit.properties(battery, &properties, NULL, 0);
    IOKit.release(battery);
    NSDictionary *found = CFBridgingRelease(properties);
    return result == KERN_SUCCESS && found ? found : @{};
}

static NSNumber *Number(NSDictionary *battery, NSArray<NSString *> *keys) {
    for (NSString *key in keys) {
        if ([battery[key] isKindOfClass:NSNumber.class]) return battery[key];
    }
    return nil;
}

static NSString *BatteryText(NSDictionary *battery) {
    double now = Number(battery, @[ @"CurrentCapacity" ]).doubleValue;
    double full = Number(battery, @[ @"MaxCapacity" ]).doubleValue;
    NSNumber *temperature = Number(battery, @[ @"Temperature" ]);  // in 0.01 °C
    NSString *text = full > 0 ? [NSString stringWithFormat:@"%.0f%%", MIN(100, now / full * 100)] : @"--";
    double degrees = temperature.doubleValue / 100;
    if (temperature == nil || degrees < -30 || degrees > 100) return text;
    return [text stringByAppendingFormat:@" · %.1f °C", degrees];
}

static NSString *HealthText(NSDictionary *battery) {
    double full = Number(battery, @[ @"NominalChargeCapacity", @"AppleRawMaxCapacity" ]).doubleValue;
    double design = Number(battery, @[ @"DesignCapacity" ]).doubleValue;
    NSNumber *cycles = Number(battery, @[ @"CycleCount" ]);
    NSString *text = full > 0 && design > 0 ? [NSString stringWithFormat:@"%.0f%%", full / design * 100] : @"--";
    return cycles ? [text stringByAppendingFormat:@" · %lld lần sạc", cycles.longLongValue] : text;
}

// MARK: Memory and network

static NSString *MemoryText(void) {
    vm_statistics64_data_t vm;
    mach_msg_type_number_t count = HOST_VM_INFO64_COUNT;
    static host_t host;
    if (host == 0) host = mach_host_self();
    if (host_statistics64(host, HOST_VM_INFO64, (host_info64_t)&vm, &count) != KERN_SUCCESS) return @"--";
    double pages = (double)vm.internal_page_count - vm.purgeable_count + vm.wire_count + vm.compressor_page_count;
    double used = pages * (double)vm_kernel_page_size, gb = 1 << 30;
    return [NSString stringWithFormat:@"%.2f / %.2f GB", used / gb, NSProcessInfo.processInfo.physicalMemory / gb];
}

/// Bytes per second in and out over Wi-Fi and mobile data. A VPN's own
/// interface is left out: its traffic already goes over one of those.
- (void)readNetworkIn:(double *)in out:(double *)out at:(double)now {
    *in = *out = -1;
    struct ifaddrs *list = NULL;
    if (getifaddrs(&list) != 0) return;
    NSMutableDictionary *bytes = [NSMutableDictionary dictionary];
    double received = 0, sent = 0;
    for (struct ifaddrs *item = list; item; item = item->ifa_next) {
        if (item->ifa_addr == NULL || item->ifa_addr->sa_family != AF_LINK || item->ifa_data == NULL) continue;
        if (strncmp(item->ifa_name, "en", 2) != 0 && strncmp(item->ifa_name, "pdp_ip", 6) != 0) continue;
        const struct if_data *data = item->ifa_data;
        NSString *name = @(item->ifa_name);
        bytes[name] = @[ @(data->ifi_ibytes), @(data->ifi_obytes) ];
        NSArray<NSNumber *> *before = _bytes[name];
        if (before == nil) continue;
        // 32-bit counters: the subtraction is right across a wrap
        received += (uint32_t)(data->ifi_ibytes - before[0].unsignedIntValue);
        sent += (uint32_t)(data->ifi_obytes - before[1].unsignedIntValue);
    }
    freeifaddrs(list);
    if (_bytes != nil && now > _bytesAt) {
        *in = received / (now - _bytesAt);
        *out = sent / (now - _bytesAt);
    }
    _bytes = bytes;
    _bytesAt = now;
}

// MARK: Tiles

- (void)tile:(const char *)icon color:(unsigned)color label:(NSString *)label value:(NSString *)value {
    if (_tileCount == CCMaxTiles) return;
    CCTile *tile = &_tiles[_tileCount++];
    tile->wide = false;
    tile->icon = icon;
    tile->color = color;
    strlcpy(tile->label, label.UTF8String, sizeof(tile->label));
    strlcpy(tile->value, value.UTF8String, sizeof(tile->value));
}

- (void)readInto:(CCModel *)model options:(NSDictionary<NSString *, NSNumber *> *)options {
    if (model->device) {
        NSOperatingSystemVersion version = NSProcessInfo.processInfo.operatingSystemVersion;
        NSString *system = [NSString stringWithFormat:@"iOS %ld.%ld", (long)version.majorVersion, (long)version.minorVersion];
        if (version.patchVersion > 0) system = [system stringByAppendingFormat:@".%ld", (long)version.patchVersion];
        strlcpy(model->model, ModelName(_machine).UTF8String, sizeof(model->model));
        strlcpy(model->chip, ChipName(_machine).UTF8String, sizeof(model->chip));
        strlcpy(model->system, [system stringByAppendingString:Uptime()].UTF8String, sizeof(model->system));
    }
    double now = (double)clock_gettime_nsec_np(CLOCK_MONOTONIC_RAW) / NSEC_PER_SEC;
    if (_readAt == 0 || now - _readAt >= 0.95 || ![_readWith isEqualToDictionary:options]) {
        _readAt = now;
        _readWith = options;
        _tileCount = 0;
        [self readTiles:options at:now];
    }
    memcpy(model->tiles, _tiles, sizeof(_tiles));
    model->tileCount = _tileCount;
}

- (void)readTiles:(NSDictionary<NSString *, NSNumber *> *)options at:(double)now {
    int mode = options[@"mode"].intValue;
    if (options[@"showMode"].boolValue && mode > CCModeNormal && mode <= CCModeForce) {
        bool saver = mode == CCModeSaver, force = mode == CCModeForce;
        [self tile:saver ? "leaf.fill" : force ? "bolt.fill" : "gamecontroller.fill"
             color:saver ? CCGood : CCHot
             label:saver ? @"Tiết kiệm pin" : force ? @"Ép xung" : @"Chơi game"
             value:CCPowerText()];
        _tiles[_tileCount - 1].wide = true;
    }
    if (options[@"showTemperature"].boolValue) {
        double chip = [self chipTemperature];
        [self tile:"thermometer"
             color:chip >= 80 ? CCHot : chip >= 60 ? CCWarm : CCColorE
             label:@"Nhiệt độ chip"
             value:chip > 0 ? [NSString stringWithFormat:@"%.1f °C", chip] : @"--"];
    }
    bool showBattery = options[@"showBattery"].boolValue, showPower = options[@"showPower"].boolValue;
    bool showHealth = options[@"showHealth"].boolValue;
    NSDictionary *battery = showBattery || showPower || showHealth ? [self battery] : nil;
    if (showBattery) [self tile:"battery.100" color:CCGood label:@"Pin" value:BatteryText(battery)];
    if (showPower) {
        // Into the battery is positive. mA times mV.
        NSNumber *current = Number(battery, @[ @"InstantAmperage", @"Amperage" ]);
        NSNumber *voltage = Number(battery, @[ @"Voltage", @"AppleRawBatteryVoltage" ]);
        double watts = (double)current.longLongValue * voltage.doubleValue / 1e6;
        bool known = current != nil && voltage != nil && fabs(watts) < 100;
        [self tile:"bolt.fill"
             color:CCWarm
             label:known && watts > 0 ? @"Đang sạc vào" : @"Pin đang xả"
             value:known ? [NSString stringWithFormat:@"%.2f W", fabs(watts)] : @"--"];
    }
    if (options[@"showMemory"].boolValue) {
        [self tile:"memorychip" color:CCColorE label:@"RAM đang dùng" value:MemoryText()];
    }
    if (options[@"showNetwork"].boolValue) {
        double in, out;
        [self readNetworkIn:&in out:&out at:now];
        [self tile:"arrow.down.circle.fill" color:CCGood label:@"Tải xuống" value:Speed(in)];
        [self tile:"arrow.up.circle.fill" color:CCColorP label:@"Tải lên" value:Speed(out)];
    }
    if (options[@"showStorage"].boolValue) {
        struct statfs disk;
        bool known = statfs("/private/var", &disk) == 0;
        double block = known ? disk.f_bsize : 0;
        [self tile:"internaldrive.fill"
             color:CCColorGPU
             label:@"Bộ nhớ trống"
             value:known ? [NSString stringWithFormat:@"%.1f / %.0f GB", disk.f_bavail * block / 1e9,
                                                      disk.f_blocks * block / 1e9]
                         : @"--"];
    }
    if (showHealth) [self tile:"heart.fill" color:CCHot label:@"Sức khoẻ pin" value:HealthText(battery)];
    if (options[@"showThermal"].boolValue) {
        NSProcessInfoThermalState state = NSProcessInfo.processInfo.thermalState;
        NSArray *names = @[ @"Bình thường", @"Hơi nóng", @"Nóng, giảm tốc", @"Quá nóng" ];
        [self tile:"flame.fill"
             color:state >= NSProcessInfoThermalStateSerious ? CCHot : state > 0 ? CCWarm : CCGood
             label:@"Mức nhiệt iOS"
             value:(NSUInteger)state < names.count ? names[(NSUInteger)state] : @"--"];
    }
}

// MARK: Diagnostic report

/// Whether thermalmonitord has started since Power.m was installed.
static NSString *DaemonText(void) {
    Dl_info here;
    struct stat file;
    NSString *path = nil;
    if (dladdr((const void *)&IOKit, &here) != 0 && here.dli_fname != NULL) {
        path = [@(here.dli_fname).stringByDeletingLastPathComponent stringByAppendingPathComponent:@"CoreClockPower.dylib"];
    }
    long installed = path != nil && stat(path.fileSystemRepresentation, &file) == 0 ? file.st_ctimespec.tv_sec : 0;
    long started = 0;
    int all[] = {CTL_KERN, KERN_PROC, KERN_PROC_ALL};
    size_t size = 0;
    if (sysctl(all, 3, NULL, &size, NULL, 0) == 0 && size > 0) {
        size += 32 * sizeof(struct kinfo_proc);
        NSMutableData *data = [NSMutableData dataWithLength:size];
        if (sysctl(all, 3, data.mutableBytes, &size, NULL, 0) != 0) size = 0;
        const struct kinfo_proc *list = data.bytes;
        for (size_t i = 0; i < size / sizeof(*list); i++) {
            if (strcmp(list[i].kp_proc.p_comm, "thermalmonitord") == 0) started = list[i].kp_proc.p_starttime.tv_sec;
        }
    }
    long now = time(NULL);
    return [NSString stringWithFormat:@"minutes since: install %ld, thermalmonitord start %ld (-1: not known)\n",
                                      installed ? (now - installed) / 60 : -1, started ? (now - started) / 60 : -1];
}

- (NSString *)report {
    NSMutableString *text = [NSMutableString stringWithString:@"\n[temperature]\n"];
    for (NSUInteger i = 0; i < _sensors.count; i++) {
        [text appendFormat:@"%@: %.1f\n", _sensorNames[i], [self temperatureOf:i]];
    }
    [text appendFormat:@"%lu sensors, client %d\n\n[battery]\n", (unsigned long)_sensors.count, _client != NULL];
    // Numbers only, and none that identifies the phone.
    NSDictionary *battery = [self battery];
    for (NSString *key in @[
             @"CurrentCapacity", @"MaxCapacity", @"Temperature", @"Voltage", @"AppleRawBatteryVoltage", @"InstantAmperage",
             @"Amperage", @"NominalChargeCapacity", @"AppleRawMaxCapacity", @"DesignCapacity", @"CycleCount"
         ]) {
        NSNumber *value = Number(battery, @[ key ]);
        [text appendFormat:@"%@: %@\n", key, value ? @(value.longLongValue) : @"--"];
    }
    CCPowerStatus power = CCUnpackStatus(CCPowerState(CC_POWER_STATUS));
    uint64_t targets = CCPowerState(CC_POWER_TARGETS);
    [text appendFormat:@"\n[power]\nwanted: %llx, flags: %d, mode: %d, force: %llu\n100%%: CPU %d mW\n",
                       CCPowerState(CC_POWER_REQUEST), power.flags, power.mode, CCPowerState(CC_POWER_FORCE), power.cpu];
    [text appendFormat:@"targets: package %d, CPU %d mW\n", (int)(targets & 0xFFFF), (int)(targets >> 16 & 0xFFFF)];
    [text appendString:DaemonText()];
    return text;
}

@end
