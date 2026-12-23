// SPDX-License-Identifier: MIT
//
// CoreClock: a small floating panel in SpringBoard with the clock (MHz) and
// load of every CPU core and of the GPU.
//
// It hooks nothing: the dylib is loaded into SpringBoard and adds one window.
// IOKit and libIOReport are resolved at run time.
//
// Drag: move. Tap: full / one line. Long press: copy the diagnostic report,
// also written to /var/mobile/Documents/CoreClock.txt.
//
// Where the numbers come from:
//   MHz   How long each core spent in each performance state during the last
//         second (IOReport), weighted by the frequency table in the device
//         tree (pmgr). It is the average clock while the core was running;
//         a core that never ran in that second has no clock to report.
//         Without per-core states, the cluster's are used. Without either, a
//         short timed loop estimates each CPU cluster, shown with "~".
//   Load  host_processor_info for the cores, IOReport or AGX for the GPU.
#import <UIKit/UIKit.h>
#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <notify.h>
#import <os/log.h>
#import <pthread.h>
#import <sys/sysctl.h>

#define CC_PACKAGE_ID "com.vetcuongje.coreclock"
#define CC_VERSION "1.0.0"

static NSString *const CCReportPath = @"/var/mobile/Documents/CoreClock.txt";
static const double CCInterval = 1.0;

enum { CCMaxStates = 64, CCMaxCores = 16 };

static os_log_t TweakLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(CC_PACKAGE_ID, "tweak");
    });
    return log;
}

// MARK: - Arithmetic (plain C, no Apple API)
// BEGIN-CORE

typedef enum { CCKindNone = 0, CCKindE, CCKindP } CCKind;

typedef struct {
    double mhz;     // average while running; 0 idle all along; -1 not known
    double active;  // 0...1, share of the interval spent running
} CCReading;

typedef struct {
    double mhz[CCMaxStates];
    int count;
} CCTable;

// A pmgr table is pairs of little-endian uint32 (frequency, voltage), in Hz or
// kHz. Some tables hold a clock period instead; those, and anything else that
// does not read as an ascending list of frequencies, are refused whole.
static CCTable CCDecodeTable(const unsigned char *bytes, size_t length) {
    CCTable table = {.count = 0}, refused = {.count = 0};
    unsigned int raw[CCMaxStates], largest = 0;
    int count = 0;
    for (size_t at = 0; at + 8 <= length; at += 8) {
        unsigned int value = (unsigned int)bytes[at] | (unsigned int)bytes[at + 1] << 8 |
                             (unsigned int)bytes[at + 2] << 16 | (unsigned int)bytes[at + 3] << 24;
        if (value == 0) continue;  // the "off" entry a GPU table starts with
        if (count == CCMaxStates) return refused;
        raw[count++] = value;
        if (value > largest) largest = value;
    }
    double divisor;
    if (largest >= 100000000u) divisor = 1e6;
    else if (largest >= 300000u && largest <= 6000000u) divisor = 1e3;
    else return refused;
    for (int i = 0; i < count; i++) {
        double mhz = raw[i] / divisor;
        if (mhz < 50 || mhz > 6000 || (i > 0 && mhz < table.mhz[i - 1])) return refused;
        table.mhz[i] = mhz;
    }
    table.count = count;
    return table;
}

static bool CCStateIsIdle(const char *name) {
    return strncmp(name, "IDLE", 4) == 0 || strcmp(name, "OFF") == 0 || strcmp(name, "DOWN") == 0;
}

// The n-th running state is the n-th entry of the table.
static CCReading CCAverage(const long long *residency, const bool *idle, int count, const CCTable *table) {
    double all = 0, running = 0, unplaced = 0, weighted = 0;
    int entry = 0;
    for (int i = 0; i < count; i++) {
        double time = residency[i] > 0 ? (double)residency[i] : 0;
        all += time;
        if (idle[i]) continue;
        running += time;
        if (entry < table->count) weighted += time * table->mhz[entry];
        else unplaced += time;
        entry++;
    }
    if (all <= 0) return (CCReading){-1, 0};
    if (running <= 0) return (CCReading){0, 0};
    // Time in a state the table does not cover would make the average a guess.
    if (unplaced > running * 0.01) return (CCReading){-1, running / all};
    return (CCReading){weighted / (running - unplaced), running / all};
}

// ECPU0, PCPU010, EACC_CPU2, PACC0_CPU1... The CPM and DTL channels are other
// views of the same clusters.
static CCKind CCKindOfChannel(const char *name) {
    if (strstr(name, "CPM") || strstr(name, "DTL") || strstr(name, "IDLE")) return CCKindNone;
    if (strstr(name, "PCPU") || strncmp(name, "PACC", 4) == 0) return CCKindP;
    if (strstr(name, "ECPU") || strncmp(name, "EACC", 4) == 0) return CCKindE;
    return CCKindNone;
}

static int CCTrailingNumber(const char *name) {
    size_t length = strlen(name), start = length;
    while (start > 0 && name[start - 1] >= '0' && name[start - 1] <= '9') start--;
    return start == length ? -1 : atoi(name + start);
}

// Readings of several channels as one, each weighted by its running time.
static CCReading CCCombine(const CCReading *readings, int count) {
    double weighted = 0, running = 0, active = 0;
    if (count <= 0) return (CCReading){-1, 0};
    for (int i = 0; i < count; i++) {
        if (readings[i].mhz < 0) return (CCReading){-1, 0};
        weighted += readings[i].mhz * readings[i].active;
        running += readings[i].active;
        active += readings[i].active / count;
    }
    return (CCReading){running > 0 ? weighted / running : 0, active};
}
// END-CORE

// MARK: - Private API, resolved at run time

typedef mach_port_t CCObject;
typedef const struct CCSubscription *CCSubscriptionRef;

static struct {
    CCObject (*fromPath)(mach_port_t, const char *);
    CCObject (*matchingService)(mach_port_t, CFDictionaryRef CF_RELEASES_ARGUMENT);
    CFMutableDictionaryRef (*matching)(const char *);
    kern_return_t (*properties)(CCObject, CFMutableDictionaryRef *, CFAllocatorRef, uint32_t);
    CFTypeRef (*property)(CCObject, CFStringRef, CFAllocatorRef, uint32_t);
    kern_return_t (*children)(CCObject, const char *, CCObject *);
    kern_return_t (*name)(CCObject, char *);
    CCObject (*next)(CCObject);
    kern_return_t (*release)(CCObject);
} IOKit;

static struct {
    CFDictionaryRef (*channelsInGroup)(CFStringRef, CFStringRef, uint64_t, uint64_t, uint64_t);
    CCSubscriptionRef (*subscribe)(void *, CFMutableDictionaryRef, CFMutableDictionaryRef *, uint64_t, CFTypeRef);
    CFDictionaryRef (*samples)(CCSubscriptionRef, CFMutableDictionaryRef, CFTypeRef);
    CFDictionaryRef (*delta)(CFDictionaryRef, CFDictionaryRef, CFTypeRef);
    CFStringRef (*channelName)(CFDictionaryRef);
    CFStringRef (*subGroup)(CFDictionaryRef);
    int32_t (*format)(CFDictionaryRef);
    int32_t (*stateCount)(CFDictionaryRef);
    CFStringRef (*stateName)(CFDictionaryRef, int32_t);
    int64_t (*residency)(CFDictionaryRef, int32_t);
} Report;

static bool LoadIOKit(void) {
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

static bool LoadReport(void) {
    void *image = dlopen("/usr/lib/libIOReport.dylib", RTLD_NOW);
    if (image == NULL) return false;
    Report.channelsInGroup = dlsym(image, "IOReportCopyChannelsInGroup");
    Report.subscribe = dlsym(image, "IOReportCreateSubscription");
    Report.samples = dlsym(image, "IOReportCreateSamples");
    Report.delta = dlsym(image, "IOReportCreateSamplesDelta");
    Report.channelName = dlsym(image, "IOReportChannelGetChannelName");
    Report.subGroup = dlsym(image, "IOReportChannelGetSubGroup");
    Report.format = dlsym(image, "IOReportChannelGetFormat");
    Report.stateCount = dlsym(image, "IOReportStateGetCount");
    Report.stateName = dlsym(image, "IOReportStateGetNameForIndex");
    Report.residency = dlsym(image, "IOReportStateGetResidency");
    return Report.channelsInGroup && Report.subscribe && Report.samples && Report.delta && Report.channelName &&
           Report.subGroup && Report.format && Report.stateCount && Report.stateName && Report.residency;
}

// MARK: - IOReport channels

/// One performance-state channel over one interval.
@interface CCChannel : NSObject
@property(nonatomic, copy) NSString *name;
@property(nonatomic, copy) NSString *subGroup;
@property(nonatomic, copy) NSArray<NSString *> *states;
@property(nonatomic, copy) NSArray<NSNumber *> *residencies;
@end

@implementation CCChannel

- (CCReading)readingWithTable:(CCTable)table {
    long long residency[CCMaxStates];
    bool idle[CCMaxStates];
    int count = (int)MIN(self.states.count, (NSUInteger)CCMaxStates);
    for (int i = 0; i < count; i++) {
        residency[i] = self.residencies[(NSUInteger)i].longLongValue;
        idle[i] = CCStateIsIdle(self.states[(NSUInteger)i].UTF8String);
    }
    return CCAverage(residency, idle, count, &table);
}

@end

/// The state channels of one IOReport group, read as differences between two
/// samples. Nil when this device or process cannot subscribe to them. Made once
/// and kept: who owns what IOReport hands back is not documented, so it is
/// never released.
@interface CCSource : NSObject
- (instancetype)initWithGroup:(NSString *)group subGroup:(NSString *)subGroup;
/// Nil for the first call after a reset: there is nothing to compare with.
- (NSArray<CCChannel *> *)read;
- (void)reset;
@end

@implementation CCSource {
    CCSubscriptionRef _subscription;
    CFMutableDictionaryRef _channels;
    CFDictionaryRef _previous;
}

- (instancetype)initWithGroup:(NSString *)group subGroup:(NSString *)subGroup {
    self = [super init];
    if (self == nil) return nil;
    CFDictionaryRef found =
        Report.channelsInGroup((__bridge CFStringRef)group, (__bridge CFStringRef)subGroup, 0, 0, 0);
    if (found == NULL) return nil;
    CFMutableDictionaryRef wanted = CFDictionaryCreateMutableCopy(NULL, 0, found);
    CFRelease(found);
    _subscription = Report.subscribe(NULL, wanted, &_channels, 0, NULL);
    CFRelease(wanted);
    return _subscription != NULL && _channels != NULL ? self : nil;
}

- (void)reset {
    if (_previous) CFRelease(_previous);
    _previous = NULL;
}

- (NSArray<CCChannel *> *)read {
    CFDictionaryRef sample = Report.samples(_subscription, _channels, NULL);
    if (sample == NULL) return @[];
    CFDictionaryRef previous = _previous;
    _previous = sample;
    if (previous == NULL) return nil;
    CFDictionaryRef delta = Report.delta(previous, sample, NULL);
    CFRelease(previous);
    if (delta == NULL) return @[];

    NSMutableArray<CCChannel *> *result = [NSMutableArray array];
    NSArray *items = ((__bridge NSDictionary *)delta)[@"IOReportChannels"];
    for (id item in [items isKindOfClass:NSArray.class] ? items : @[]) {
        CFDictionaryRef raw = (__bridge CFDictionaryRef)item;
        if (Report.format(raw) != 2) continue;  // 2: a list of states
        CCChannel *channel = [CCChannel new];
        channel.name = (__bridge NSString *)Report.channelName(raw) ?: @"";
        channel.subGroup = (__bridge NSString *)Report.subGroup(raw) ?: @"";
        NSMutableArray *states = [NSMutableArray array], *residencies = [NSMutableArray array];
        int32_t count = Report.stateCount(raw);
        for (int32_t i = 0; i < count; i++) {
            [states addObject:(__bridge NSString *)Report.stateName(raw, i) ?: @"?"];
            [residencies addObject:@(Report.residency(raw, i))];
        }
        channel.states = states;
        channel.residencies = residencies;
        [result addObject:channel];
    }
    CFRelease(delta);
    return result;
}

@end

// MARK: - Timed estimate

// Dependent additions retire one per cycle. The best of a few short runs is
// kept: an interruption can only make one slower.
static double TimedMHz(void) {
    mach_timebase_info_data_t base;
    mach_timebase_info(&base);
    double best = -1;
    for (int run = 0; run < 4; run++) {
        uint64_t loops = 20000, value = 0;
        uint64_t start = mach_absolute_time();
        __asm__ volatile(
            "1:\n"
            "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
            "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
            "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
            "add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n add %[v], %[v], #1\n"
            "subs %[n], %[n], #1\n"
            "b.ne 1b\n"
            : [v] "+r"(value), [n] "+r"(loops)
            :
            : "cc");
        double ns = (double)(mach_absolute_time() - start) * base.numer / base.denom;
        if (ns > 0) best = MAX(best, 20000.0 * 16.0 * 1000.0 / ns);
    }
    return best;
}

// MARK: - Sampler

typedef NS_ENUM(NSInteger, CCOrigin) { CCOriginCore, CCOriginCluster, CCOriginTimed, CCOriginNone };

@interface CCCore : NSObject
@property(nonatomic) NSInteger index;
@property(nonatomic) CCKind kind;
@property(nonatomic) CCReading reading;
@property(nonatomic) CCOrigin origin;
@property(nonatomic) double load;  // 0...1, or -1
@end
@implementation CCCore
@end

@interface CCSnapshot : NSObject
@property(nonatomic, copy) NSArray<CCCore *> *cores;
@property(nonatomic) CCReading gpu;
@property(nonatomic) double gpuLoad;  // 0...1, or -1
@end
@implementation CCSnapshot
@end

/// Everything here runs on one serial queue.
@interface CCSampler : NSObject
- (void)prepare;
- (void)reset;
- (CCSnapshot *)sample;  // nil while there is nothing to compare with yet
- (NSString *)report;    // takes a second
@end

@implementation CCSampler {
    bool _hasIOKit, _hasReport;
    host_t _host;
    CCTable _tableE, _tableP, _tableGPU;
    CCSource *_coreSource, *_clusterSource, *_gpuSource;
    NSMutableDictionary<NSString *, CCSource *> *_reportSources;  // whole groups
    NSArray<NSNumber *> *_kinds;  // CCKind of each logical CPU
    NSString *_topologyOrigin;
    NSArray<NSNumber *> *_ticks;  // busy, total for each logical CPU
}

- (void)prepare {
    _host = mach_host_self();
    _hasIOKit = LoadIOKit();
    _hasReport = LoadReport();
    _kinds = [self readTopology];
    if (_hasIOKit) {
        NSDictionary<NSString *, NSData *> *tables = [self readTables];
        _tableE = [self tableIn:tables keys:@[ @"voltage-states1-sram", @"voltage-states1" ]];
        _tableP = [self tableIn:tables keys:@[ @"voltage-states5-sram", @"voltage-states5" ]];
        _tableGPU = [self tableIn:tables keys:@[ @"voltage-states9", @"voltage-states9-sram" ]];
    }
    if (_hasReport) {
        _coreSource = [[CCSource alloc] initWithGroup:@"CPU Stats" subGroup:@"CPU Core Performance States"];
        _clusterSource = [[CCSource alloc] initWithGroup:@"CPU Stats" subGroup:@"CPU Complex Performance States"];
        _gpuSource = [[CCSource alloc] initWithGroup:@"GPU Stats" subGroup:@"GPU Performance States"];
    }
}

- (void)reset {
    [_coreSource reset];
    [_clusterSource reset];
    [_gpuSource reset];
    _ticks = nil;
}

// MARK: Hardware description

static int SysctlInt(const char *name, int fallback) {
    int value = 0;
    size_t size = sizeof(value);
    return sysctlbyname(name, &value, &size, NULL, 0) == 0 ? value : fallback;
}

// The device tree says which cluster each CPU is in. Failing that: the
// efficiency cores come first, and every iPhone since the A12 has two
// performance cores.
- (NSArray<NSNumber *> *)readTopology {
    int count = MIN(MAX(SysctlInt("hw.logicalcpu_max", 6), 1), (int)CCMaxCores);
    NSMutableDictionary<NSNumber *, NSNumber *> *found = [NSMutableDictionary dictionary];
    CCObject cpus = _hasIOKit ? IOKit.fromPath(MACH_PORT_NULL, "IODeviceTree:/cpus") : 0;
    CCObject iterator = 0;
    if (cpus && IOKit.children(cpus, "IODeviceTree", &iterator) == KERN_SUCCESS) {
        for (CCObject cpu; (cpu = IOKit.next(iterator)); IOKit.release(cpu)) {
            char name[128] = "";
            IOKit.name(cpu, name);
            NSData *type = [self dataOf:cpu key:@"cluster-type"];
            NSData *identifier = [self dataOf:cpu key:@"cpu-id"];
            uint32_t index = (uint32_t)CCTrailingNumber(name);
            if (identifier.length >= sizeof(index)) [identifier getBytes:&index length:sizeof(index)];
            char letter = type.length > 0 ? *(const char *)type.bytes : 0;
            if (index < (uint32_t)count && (letter == 'E' || letter == 'P')) {
                found[@(index)] = @(letter == 'P' ? CCKindP : CCKindE);
            }
        }
        IOKit.release(iterator);
    }
    if (cpus) IOKit.release(cpus);

    bool complete = found.count == (NSUInteger)count;
    _topologyOrigin = complete ? @"device tree" : @"assumed";
    int performance = SysctlInt("hw.nperflevels", 1) >= 2 ? SysctlInt("hw.perflevel0.logicalcpu_max", 2) : 2;
    NSMutableArray *kinds = [NSMutableArray array];
    for (int i = 0; i < count; i++) {
        [kinds addObject:complete ? found[@(i)] : @(i < count - performance ? CCKindE : CCKindP)];
    }
    return kinds;
}

- (NSData *)dataOf:(CCObject)entry key:(NSString *)key {
    id value = CFBridgingRelease(IOKit.property(entry, (__bridge CFStringRef)key, NULL, 0));
    return [value isKindOfClass:NSData.class] ? value : nil;
}

- (NSDictionary<NSString *, NSData *> *)readTables {
    NSMutableDictionary *tables = [NSMutableDictionary dictionary];
    CCObject pmgr = IOKit.fromPath(MACH_PORT_NULL, "IODeviceTree:/arm-io/pmgr");
    if (!pmgr) return tables;
    CFMutableDictionaryRef properties = NULL;
    if (IOKit.properties(pmgr, &properties, NULL, 0) == KERN_SUCCESS && properties) {
        [(__bridge NSDictionary *)properties enumerateKeysAndObjectsUsingBlock:^(id key, id value, BOOL *stop) {
            (void)stop;
            if ([key isKindOfClass:NSString.class] && [key hasPrefix:@"voltage-states"] &&
                [value isKindOfClass:NSData.class]) {
                tables[key] = value;
            }
        }];
        CFRelease(properties);
    }
    IOKit.release(pmgr);
    return tables;
}

- (CCTable)tableIn:(NSDictionary<NSString *, NSData *> *)tables keys:(NSArray<NSString *> *)keys {
    for (NSString *key in keys) {
        CCTable table = CCDecodeTable(tables[key].bytes, tables[key].length);
        if (table.count > 0) return table;
    }
    return (CCTable){.count = 0};
}

// MARK: Sampling

- (NSArray<CCChannel *> *)channels:(NSArray<CCChannel *> *)channels ofKind:(CCKind)kind {
    NSPredicate *matches = [NSPredicate predicateWithBlock:^BOOL(CCChannel *channel, NSDictionary *bindings) {
        (void)bindings;
        return CCKindOfChannel(channel.name.UTF8String) == kind;
    }];
    return [[channels filteredArrayUsingPredicate:matches]
        sortedArrayUsingComparator:^NSComparisonResult(CCChannel *a, CCChannel *b) {
            return [@(CCTrailingNumber(a.name.UTF8String)) compare:@(CCTrailingNumber(b.name.UTF8String))];
        }];
}

- (CCSnapshot *)sample {
    NSArray<NSNumber *> *loads = [self readLoads];
    NSArray<CCChannel *> *coreChannels = _coreSource ? [_coreSource read] : @[];
    NSArray<CCChannel *> *clusterChannels = _clusterSource ? [_clusterSource read] : @[];
    NSArray<CCChannel *> *gpuChannels = _gpuSource ? [_gpuSource read] : @[];
    if (!loads || !coreChannels || !clusterChannels || !gpuChannels) return nil;

    NSMutableArray<CCCore *> *cores = [NSMutableArray array];
    for (NSUInteger i = 0; i < _kinds.count; i++) {
        CCCore *core = [CCCore new];
        core.index = (NSInteger)i;
        core.kind = (CCKind)_kinds[i].intValue;
        core.load = i < loads.count ? loads[i].doubleValue : -1;
        [cores addObject:core];
    }
    for (NSNumber *kind in @[ @(CCKindE), @(CCKindP) ]) {
        [self clockCores:cores
                    kind:(CCKind)kind.intValue
            coreChannels:[self channels:coreChannels ofKind:(CCKind)kind.intValue]
         clusterChannels:[self channels:clusterChannels ofKind:(CCKind)kind.intValue]];
    }

    CCSnapshot *snapshot = [CCSnapshot new];
    snapshot.cores = cores;
    CCChannel *gpu = [self gpuChannelIn:gpuChannels];
    snapshot.gpu = gpu ? [gpu readingWithTable:_tableGPU] : (CCReading){-1, 0};
    snapshot.gpuLoad = gpu ? snapshot.gpu.active : [self gpuUtilization];
    return snapshot;
}

- (void)clockCores:(NSArray<CCCore *> *)all
              kind:(CCKind)kind
      coreChannels:(NSArray<CCChannel *> *)coreChannels
   clusterChannels:(NSArray<CCChannel *> *)clusterChannels {
    NSArray<CCCore *> *cores = [all filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"kind == %d", kind]];
    if (cores.count == 0) return;
    CCTable table = kind == CCKindP ? _tableP : _tableE;

    if (coreChannels.count == cores.count) {
        bool known = true;
        for (NSUInteger i = 0; i < cores.count; i++) {
            cores[i].reading = [coreChannels[i] readingWithTable:table];
            cores[i].origin = CCOriginCore;
            known = known && cores[i].reading.mhz >= 0;
        }
        if (known) return;
    }

    CCReading readings[CCMaxCores];
    int count = 0;
    for (CCChannel *channel in clusterChannels) {
        if (count < CCMaxCores) readings[count++] = [channel readingWithTable:table];
    }
    CCReading shared = CCCombine(readings, count);
    CCOrigin origin = CCOriginCluster;
    if (shared.mhz < 0) {
        shared = (CCReading){[self timedMHzOfKind:kind], 0};
        origin = shared.mhz > 0 ? CCOriginTimed : CCOriginNone;
    }
    for (CCCore *core in cores) {
        core.reading = shared;
        core.origin = origin;
    }
}

- (CCChannel *)gpuChannelIn:(NSArray<CCChannel *> *)channels {
    for (CCChannel *channel in channels) {
        if ([channel.name isEqualToString:@"GPUPH"]) return channel;
    }
    // Another name is taken only when there is nothing to confuse it with.
    return channels.count == 1 ? channels.firstObject : nil;
}

- (double)gpuUtilization {
    if (!_hasIOKit) return -1;
    CCObject gpu = IOKit.matchingService(MACH_PORT_NULL, IOKit.matching("IOAccelerator"));
    if (!gpu) return -1;
    id statistics = CFBridgingRelease(IOKit.property(gpu, CFSTR("PerformanceStatistics"), NULL, 0));
    IOKit.release(gpu);
    if (![statistics isKindOfClass:NSDictionary.class]) return -1;
    id value = statistics[@"Device Utilization %"];
    return [value isKindOfClass:NSNumber.class] ? [value doubleValue] / 100 : -1;
}

- (NSArray<NSNumber *> *)readLoads {
    natural_t count = 0;
    processor_info_array_t info = NULL;
    mach_msg_type_number_t size = 0;
    if (host_processor_info(_host, PROCESSOR_CPU_LOAD_INFO, &count, &info, &size) != KERN_SUCCESS) return @[];
    NSMutableArray<NSNumber *> *ticks = [NSMutableArray array], *loads = [NSMutableArray array];
    for (natural_t cpu = 0; cpu < count; cpu++) {
        const uint32_t *now = (const uint32_t *)info + cpu * CPU_STATE_MAX;
        uint32_t busy = now[CPU_STATE_USER] + now[CPU_STATE_SYSTEM] + now[CPU_STATE_NICE];
        uint32_t total = busy + now[CPU_STATE_IDLE];
        [ticks addObjectsFromArray:@[ @(busy), @(total) ]];
        if (_ticks.count > cpu * 2 + 1) {
            // 32-bit counters: the subtraction is right across a wrap
            uint32_t busyDelta = busy - _ticks[cpu * 2].unsignedIntValue;
            uint32_t totalDelta = total - _ticks[cpu * 2 + 1].unsignedIntValue;
            [loads addObject:@(totalDelta > 0 ? MIN(1.0, (double)busyDelta / totalDelta) : 0.0)];
        }
    }
    vm_deallocate(mach_task_self(), (vm_address_t)info, size * sizeof(integer_t));
    bool first = _ticks == nil;
    _ticks = ticks;
    return first ? nil : loads;
}

// Background work stays on the efficiency cores; interactive work normally
// goes to the performance ones. The CPU it ran on is checked, not assumed.
- (double)timedMHzOfKind:(CCKind)kind {
    __block double mhz = -1;
    NSArray<NSNumber *> *kinds = _kinds;
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    qos_class_t qos = kind == CCKindP ? QOS_CLASS_USER_INTERACTIVE : QOS_CLASS_BACKGROUND;
    dispatch_async(dispatch_get_global_queue(qos, 0), ^{
        size_t before = SIZE_MAX, after = SIZE_MAX;
        pthread_cpu_number_np(&before);
        double timed = TimedMHz();
        pthread_cpu_number_np(&after);
        if (before < kinds.count && after < kinds.count && kinds[before].intValue == (int)kind &&
            kinds[after].intValue == (int)kind) {
            mhz = timed;
        }
        dispatch_semaphore_signal(done);
    });
    bool finished = dispatch_semaphore_wait(done, dispatch_time(DISPATCH_TIME_NOW, 300 * NSEC_PER_MSEC)) == 0;
    return finished ? mhz : -1;
}

// MARK: Diagnostic report

- (NSString *)report {
    NSMutableString *text = [NSMutableString string];
    char machine[64] = "?";
    size_t size = sizeof(machine);
    sysctlbyname("hw.machine", machine, &size, NULL, 0);
    [text appendFormat:@"CoreClock %s\n%s, %@\n", CC_VERSION, machine,
                       NSProcessInfo.processInfo.operatingSystemVersionString];
    [text appendFormat:@"IOKit %d, IOReport %d, sources: core %d, cluster %d, gpu %d\n", _hasIOKit, _hasReport,
                       _coreSource != nil, _clusterSource != nil, _gpuSource != nil];
    NSMutableString *letters = [NSMutableString string];
    for (NSNumber *kind in _kinds) [letters appendString:kind.intValue == CCKindP ? @"P" : @"E"];
    [text appendFormat:@"cores %@ (%@)\n\n[pmgr]\n", letters, _topologyOrigin];

    NSDictionary<NSString *, NSData *> *tables = _hasIOKit ? [self readTables] : @{};
    for (NSString *key in [tables.allKeys sortedArrayUsingSelector:@selector(compare:)]) {
        CCTable table = CCDecodeTable(tables[key].bytes, tables[key].length);
        [text appendFormat:@"%@:", key];
        for (int i = 0; i < table.count; i++) [text appendFormat:@" %.0f", table.mhz[i]];
        if (table.count == 0) {
            const uint8_t *bytes = tables[key].bytes;
            [text appendString:@" refused "];
            for (NSUInteger i = 0; i < MIN(tables[key].length, (NSUInteger)128); i++) {
                [text appendFormat:i % 4 == 3 ? @"%02x " : @"%02x", bytes[i]];
            }
        }
        [text appendString:@"\n"];
    }

    for (NSString *group in _hasReport ? @[ @"CPU Stats", @"GPU Stats" ] : @[]) {
        [text appendFormat:@"\n[%@]\n", group];
        if (_reportSources == nil) _reportSources = [NSMutableDictionary dictionary];
        CCSource *source = _reportSources[group] ?: [[CCSource alloc] initWithGroup:group subGroup:nil];
        if (source == nil) continue;
        _reportSources[group] = source;
        [source reset];
        [source read];
        [NSThread sleepForTimeInterval:0.5];
        for (CCChannel *channel in [source read]) {
            [text appendFormat:@"%@ / %@:", channel.subGroup, channel.name];
            [channel.states enumerateObjectsUsingBlock:^(NSString *state, NSUInteger i, BOOL *stop) {
                (void)stop;
                [text appendFormat:@" %@=%@", state, channel.residencies[i]];
            }];
            [text appendString:@"\n"];
        }
    }
    return text;
}

@end

// MARK: - Panel

// The window is only as large as the panel, so touches beside it never reach
// SpringBoard.
@interface CCWindow : UIWindow
@end
@implementation CCWindow
- (BOOL)canBecomeKeyWindow {
    return NO;
}
// UIKit's own switch for a window that also draws over the lock screen.
- (BOOL)_shouldCreateContextAsSecure {
    return YES;
}
@end

@interface CCRootController : UIViewController
@end
@implementation CCRootController
- (BOOL)shouldAutorotate {
    return NO;
}
- (UIInterfaceOrientationMask)supportedInterfaceOrientations {
    return UIInterfaceOrientationMaskPortrait;
}
@end

@interface CCPanel : NSObject
+ (instancetype)shared;
- (void)start;
@end

@implementation CCPanel {
    CCWindow *_window;
    UILabel *_label;
    CCSampler *_sampler;
    dispatch_queue_t _queue;
    dispatch_source_t _timer;
    CCSnapshot *_snapshot;
    NSUserDefaults *_defaults;
    bool _compact, _running;
    NSString *_notice;
    CGPoint _grab;
}

+ (instancetype)shared {
    static CCPanel *panel;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        panel = [self new];
    });
    return panel;
}

- (void)start {
    if (_window != nil) return;
    UIWindowScene *scene = nil;
    for (UIScene *candidate in UIApplication.sharedApplication.connectedScenes) {
        if (![candidate isKindOfClass:UIWindowScene.class]) continue;
        if (((UIWindowScene *)candidate).screen == UIScreen.mainScreen) {
            scene = (UIWindowScene *)candidate;
            break;
        }
    }
    if (scene == nil) {
        // SpringBoard has not connected its scene yet.
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC), dispatch_get_main_queue(), ^{
            [self start];
        });
        return;
    }

    _defaults = [[NSUserDefaults alloc] initWithSuiteName:@CC_PACKAGE_ID];
    _compact = [_defaults boolForKey:@"compact"];
    [self buildWindowInScene:scene];

    _sampler = [CCSampler new];
    _queue = dispatch_queue_create(CC_PACKAGE_ID ".sampler",
                                   dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL, QOS_CLASS_UTILITY, 0));
    CCSampler *sampler = _sampler;
    dispatch_async(_queue, ^{
        [sampler prepare];
        NSString *report = [sampler report];
        [report writeToFile:CCReportPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    });
    [self watchScreen];
}

- (void)buildWindowInScene:(UIWindowScene *)scene {
    _window = [[CCWindow alloc] initWithWindowScene:scene];
    _window.windowLevel = UIWindowLevelStatusBar + 1000;
    _window.backgroundColor = UIColor.clearColor;
    _window.rootViewController = [CCRootController new];

    UIView *root = _window.rootViewController.view;
    root.backgroundColor = [UIColor colorWithWhite:0 alpha:0.66];
    root.layer.cornerRadius = 9;
    root.clipsToBounds = YES;
    _label = [UILabel new];
    _label.numberOfLines = 0;
    [root addSubview:_label];

    [root addGestureRecognizer:[[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(drag:)]];
    [root addGestureRecognizer:[[UITapGestureRecognizer alloc] initWithTarget:self action:@selector(toggle)]];
    [root addGestureRecognizer:[[UILongPressGestureRecognizer alloc] initWithTarget:self action:@selector(copyReport:)]];

    NSArray<NSNumber *> *saved = [_defaults arrayForKey:@"origin"];
    CGPoint origin = saved.count == 2 ? CGPointMake(saved[0].doubleValue, saved[1].doubleValue) : CGPointMake(8, 50);
    _window.frame = CGRectMake(origin.x, origin.y, 10, 10);
    [self render];
    _window.hidden = NO;
}

// MARK: Timer: nothing is read while the screen is off

- (void)watchScreen {
    int token = 0;
    uint32_t status = notify_register_dispatch("com.apple.springboard.hasBlankedScreen", &token,
                                               dispatch_get_main_queue(), ^(int changed) {
                                                   uint64_t blanked = 0;
                                                   notify_get_state(changed, &blanked);
                                                   [self setRunning:blanked == 0];
                                               });
    uint64_t blanked = 0;
    if (status == NOTIFY_STATUS_OK) notify_get_state(token, &blanked);
    [self setRunning:blanked == 0];
}

- (void)setRunning:(bool)running {
    if (running == _running) return;
    _running = running;
    if (!running) {
        dispatch_source_cancel(_timer);
        _timer = nil;
        return;
    }
    CCSampler *sampler = _sampler;
    dispatch_async(_queue, ^{
        [sampler reset];
    });
    _timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, _queue);
    dispatch_source_set_timer(_timer, DISPATCH_TIME_NOW, (uint64_t)(CCInterval * NSEC_PER_SEC), NSEC_PER_SEC / 20);
    dispatch_source_set_event_handler(_timer, ^{
        @autoreleasepool {
            CCSnapshot *snapshot = [sampler sample];
            if (snapshot == nil) return;
            dispatch_async(dispatch_get_main_queue(), ^{
                self->_snapshot = snapshot;
                [self render];
            });
        }
    });
    dispatch_resume(_timer);
}

// MARK: Drawing

static UIColor *ColorForLoad(double load) {
    if (load >= 0.8) return UIColor.systemRedColor;
    if (load >= 0.4) return UIColor.systemYellowColor;
    return UIColor.systemGreenColor;
}

static NSString *ClockText(CCReading reading, CCOrigin origin) {
    if (reading.mhz < 0 || origin == CCOriginNone) return @"   --    ";
    if (reading.mhz == 0) return @"  nghỉ   ";
    return [NSString stringWithFormat:@"%@%4.0f MHz", origin == CCOriginTimed ? @"~" : @" ", reading.mhz];
}

- (void)append:(NSString *)text color:(UIColor *)color to:(NSMutableAttributedString *)line {
    UIFont *font = [UIFont monospacedSystemFontOfSize:11 weight:UIFontWeightSemibold];
    [line appendAttributedString:[[NSAttributedString alloc]
                                     initWithString:text
                                         attributes:@{NSFontAttributeName : font, NSForegroundColorAttributeName : color}]];
}

- (void)appendName:(NSString *)name
           reading:(CCReading)reading
            origin:(CCOrigin)origin
              load:(double)load
                to:(NSMutableAttributedString *)text {
    if (text.length > 0) [self append:@"\n" color:UIColor.whiteColor to:text];
    [self append:[name stringByPaddingToLength:4 withString:@" " startingAtIndex:0] color:UIColor.lightGrayColor to:text];
    [self append:ClockText(reading, origin) color:UIColor.whiteColor to:text];
    NSString *percent = load < 0 ? @"   --" : [NSString stringWithFormat:@" %3.0f%%", load * 100];
    [self append:percent color:load < 0 ? UIColor.lightGrayColor : ColorForLoad(load) to:text];
}

// One line for a cluster: the clock of its cores, each counted for as long as
// it ran.
- (void)appendCompactKind:(CCKind)kind name:(NSString *)name to:(NSMutableAttributedString *)text {
    CCReading readings[CCMaxCores];
    int count = 0;
    double load = 0;
    CCOrigin origin = CCOriginNone;
    for (CCCore *core in _snapshot.cores) {
        if (core.kind != kind || count == CCMaxCores) continue;
        readings[count++] = core.reading;
        load += MAX(core.load, 0);
        origin = core.origin;
    }
    if (count == 0) return;
    CCReading reading = origin == CCOriginCore ? CCCombine(readings, count) : readings[0];
    [self append:[name stringByAppendingString:@" "] color:UIColor.lightGrayColor to:text];
    NSString *clock = [ClockText(reading, origin) stringByReplacingOccurrencesOfString:@" MHz" withString:@""];
    clock = [clock stringByTrimmingCharactersInSet:NSCharacterSet.whitespaceCharacterSet];
    [self append:[clock stringByAppendingString:@"  "] color:ColorForLoad(load / count) to:text];
}

- (void)render {
    NSMutableAttributedString *text = [NSMutableAttributedString new];
    if (_notice != nil) {
        [self append:_notice color:UIColor.whiteColor to:text];
    } else if (_snapshot == nil) {
        [self append:@"CoreClock…" color:UIColor.whiteColor to:text];
    } else if (_compact) {
        [self appendCompactKind:CCKindP name:@"P" to:text];
        [self appendCompactKind:CCKindE name:@"E" to:text];
        CCReading gpu = _snapshot.gpu;
        NSString *clock = gpu.mhz < 0 ? @"--" : gpu.mhz == 0 ? @"nghỉ" : [NSString stringWithFormat:@"%.0f", gpu.mhz];
        [self append:@"GPU " color:UIColor.lightGrayColor to:text];
        [self append:clock color:ColorForLoad(_snapshot.gpuLoad) to:text];
    } else {
        for (CCCore *core in _snapshot.cores) {
            NSString *name = [NSString stringWithFormat:@"%@%ld", core.kind == CCKindP ? @"P" : @"E", (long)core.index];
            [self appendName:name reading:core.reading origin:core.origin load:core.load to:text];
        }
        [self appendName:@"GPU" reading:_snapshot.gpu origin:CCOriginCore load:_snapshot.gpuLoad to:text];
    }
    _label.attributedText = text;
    CGSize size = [_label sizeThatFits:CGSizeMake(400, 400)];
    _label.frame = CGRectMake(8, 5, ceil(size.width), ceil(size.height));
    CGRect frame = _window.frame;
    frame.size = CGSizeMake(ceil(size.width) + 16, ceil(size.height) + 10);
    _window.frame = [self clamped:frame];
}

- (CGRect)clamped:(CGRect)frame {
    CGSize screen = UIScreen.mainScreen.bounds.size;
    frame.origin.x = MAX(0, MIN(frame.origin.x, screen.width - frame.size.width));
    frame.origin.y = MAX(0, MIN(frame.origin.y, screen.height - frame.size.height));
    return frame;
}

// MARK: Gestures

- (void)drag:(UIPanGestureRecognizer *)gesture {
    // The window moves under the finger, so the distance still to go is how
    // far the finger is from where it first touched the panel.
    CGPoint touch = [gesture locationInView:_window];
    if (gesture.state == UIGestureRecognizerStateBegan) _grab = touch;
    CGRect frame = _window.frame;
    frame.origin.x += touch.x - _grab.x;
    frame.origin.y += touch.y - _grab.y;
    _window.frame = [self clamped:frame];
    if (gesture.state == UIGestureRecognizerStateEnded) {
        [_defaults setObject:@[ @(_window.frame.origin.x), @(_window.frame.origin.y) ] forKey:@"origin"];
    }
}

- (void)toggle {
    _compact = !_compact;
    [_defaults setBool:_compact forKey:@"compact"];
    [self render];
}

- (void)copyReport:(UILongPressGestureRecognizer *)gesture {
    if (gesture.state != UIGestureRecognizerStateBegan || _notice != nil) return;
    _notice = @"Đang đọc…";
    [self render];
    CCSampler *sampler = _sampler;
    dispatch_async(_queue, ^{
        NSString *report = [sampler report];
        [report writeToFile:CCReportPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
        dispatch_async(dispatch_get_main_queue(), ^{
            UIPasteboard.generalPasteboard.string = report;
            self->_notice = @"Đã copy báo cáo";
            [self render];
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 2 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                self->_notice = nil;
                [self render];
            });
        });
    });
}

@end

// MARK: - Entry

__attribute__((constructor)) static void TweakInitialize(void) {
    if (strcmp(getprogname(), "SpringBoard") != 0) return;
    os_log(TweakLog(), "loaded %{public}s", CC_VERSION);
    // The main queue runs once SpringBoard's run loop does; `start` waits for
    // its scene if that takes longer.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 3 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [CCPanel.shared start];
    });
}
