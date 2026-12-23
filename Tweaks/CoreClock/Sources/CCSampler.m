// SPDX-License-Identifier: MIT
//
// Reads the CPU cores and the GPU.
//
//   MHz   How long each core spent in each performance state since the last
//         reading (IOReport), weighted by the frequency table in the device
//         tree (pmgr). It is the average clock while the core was running;
//         a core that never ran has no clock to report. Without per-core
//         states, the cluster's are used. Without either, a short timed loop
//         estimates each CPU cluster, shown with "~".
//   Load  The share of that time spent in a running state, which stays exact
//         at 0.1 s. Without per-core states: host_processor_info, whose ticks
//         are 10 ms long. For the GPU: IOReport, or AGX.
#import "CCSampler.h"

#import <dlfcn.h>
#import <mach/mach.h>
#import <mach/mach_time.h>
#import <pthread.h>
#import <sys/sysctl.h>

#import "CCDevice.h"
#import "CCIOKit.h"
#import "CCPrefs.h"

typedef const struct CCSubscription *CCSubscriptionRef;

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

@implementation CCSampler {
    bool _hasIOKit, _hasReport;
    host_t _host;
    CCTable _tableE, _tableP, _tableGPU;
    CCSource *_coreSource, *_clusterSource, *_gpuSource;
    NSMutableDictionary<NSString *, CCSource *> *_reportSources;  // whole groups
    NSArray<NSNumber *> *_kinds;  // CCKind of each logical CPU
    NSString *_topologyOrigin;
    NSArray<NSNumber *> *_ticks;  // busy, total for each logical CPU
    bool _coresFellShort;         // per-core states are not enough: read the cluster's too
    CCDevice *_device;
}

- (void)prepare {
    _host = mach_host_self();
    _hasIOKit = CCLoadIOKit();
    _hasReport = LoadReport();
    _kinds = [self readTopology];
    _device = [[CCDevice alloc] initWithIOKit:_hasIOKit];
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
    [_device reset];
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
    NSMutableArray<CCChannel *> *found = [NSMutableArray array];
    for (CCChannel *channel in channels) {
        if (CCKindOfChannel(channel.name.UTF8String) == kind) [found addObject:channel];
    }
    [found sortUsingComparator:^NSComparisonResult(CCChannel *a, CCChannel *b) {
        return [@(CCTrailingNumber(a.name.UTF8String)) compare:@(CCTrailingNumber(b.name.UTF8String))];
    }];
    return found;
}

- (BOOL)sampleInto:(CCModel *)model options:(NSDictionary<NSString *, NSNumber *> *)options {
    bool (^on)(NSString *) = ^bool(NSString *key) {
        return options[key].boolValue;
    };
    *model = (CCModel){
        .compact = on(@"compact"),
        .cpu = on(@"showCPU"),
        .coreRows = on(@"showCores"),
        .gpu = on(@"showGPU"),
        .clock = on(@"showClock"),
        .load = on(@"showLoad"),
        .bars = on(@"showBars"),
        .device = on(@"showDevice"),
    };
    bool ready = true;
    if (model->cpu) ready = [self readCores:model];
    if (model->gpu) {
        NSArray<CCChannel *> *channels = _gpuSource ? [_gpuSource read] : @[];
        CCChannel *gpu = [self gpuChannelIn:channels];
        CCReading reading = gpu ? [gpu readingWithTable:_tableGPU] : (CCReading){-1, 0};
        model->graphics = (CCCoreRow){"GPU", CCKindNone, reading.mhz, gpu ? reading.active : [self gpuUtilization], false};
        model->topGPU = _tableGPU.count > 0 ? _tableGPU.mhz[_tableGPU.count - 1] : 0;
        ready = ready && channels != nil;
    }
    if (!model->compact) [_device readInto:model options:options];
    return ready;
}

- (BOOL)readCores:(CCModel *)model {
    NSArray<NSNumber *> *ticks = [self readLoads];
    NSArray<CCChannel *> *coreChannels = _coreSource ? [_coreSource read] : @[];
    NSArray<CCChannel *> *clusterChannels = _coresFellShort && _clusterSource ? [_clusterSource read] ?: @[] : @[];
    if (!ticks || !coreChannels) return NO;

    NSMutableArray<CCCore *> *cores = [NSMutableArray array];
    for (NSUInteger i = 0; i < _kinds.count; i++) {
        CCCore *core = [CCCore new];
        core.index = (NSInteger)i;
        core.kind = (CCKind)_kinds[i].intValue;
        core.load = i < ticks.count ? ticks[i].doubleValue : -1;
        [cores addObject:core];
    }
    for (NSNumber *kind in @[ @(CCKindE), @(CCKindP) ]) {
        [self clockCores:cores
                    kind:(CCKind)kind.intValue
            coreChannels:[self channels:coreChannels ofKind:(CCKind)kind.intValue]
         clusterChannels:[self channels:clusterChannels ofKind:(CCKind)kind.intValue]];
    }

    double sum = 0;
    for (CCCore *core in cores) {
        CCCoreRow *row = &model->cores[model->coreCount++];
        *row = (CCCoreRow){"", core.kind, core.reading.mhz, core.load, core.origin == CCOriginTimed};
        snprintf(row->name, sizeof(row->name), "%c%ld", core.kind == CCKindP ? 'P' : 'E', (long)core.index);
        sum += MAX(core.load, 0);
    }
    model->cpuLoad = cores.count > 0 && cores[0].load >= 0 ? sum / cores.count : -1;
    model->efficiency = [self rowForKind:CCKindE name:"E" cores:cores];
    model->performance = [self rowForKind:CCKindP name:"P" cores:cores];
    model->topE = _tableE.count > 0 ? _tableE.mhz[_tableE.count - 1] : 0;
    model->topP = _tableP.count > 0 ? _tableP.mhz[_tableP.count - 1] : 0;
    return YES;
}

/// A cluster as one line.
- (CCCoreRow)rowForKind:(CCKind)kind name:(const char *)name cores:(NSArray<CCCore *> *)cores {
    CCReading readings[CCMaxCores];
    int count = 0;
    double load = 0;
    CCOrigin origin = CCOriginNone;
    for (CCCore *core in cores) {
        if (core.kind != kind || count == CCMaxCores) continue;
        readings[count++] = core.reading;
        load = core.load < 0 || load < 0 ? -1 : load + core.load;
        origin = core.origin;
    }
    CCCoreRow row = {"", kind, -1, -1, origin == CCOriginTimed};
    snprintf(row.name, sizeof(row.name), "%s", name);
    if (count == 0) return row;
    row.mhz = (origin == CCOriginCore ? CCCombine(readings, count) : readings[0]).mhz;
    row.load = load < 0 ? -1 : load / count;
    return row;
}

- (void)clockCores:(NSArray<CCCore *> *)all
              kind:(CCKind)kind
      coreChannels:(NSArray<CCChannel *> *)coreChannels
   clusterChannels:(NSArray<CCChannel *> *)clusterChannels {
    NSMutableArray<CCCore *> *cores = [NSMutableArray array];
    for (CCCore *core in all) {
        if (core.kind == kind) [cores addObject:core];
    }
    if (cores.count == 0) return;
    CCTable table = kind == CCKindP ? _tableP : _tableE;

    if (coreChannels.count == cores.count) {
        bool known = true;
        for (NSUInteger i = 0; i < cores.count; i++) {
            cores[i].reading = [coreChannels[i] readingWithTable:table];
            cores[i].origin = CCOriginCore;
            known = known && cores[i].reading.mhz >= 0;
        }
        if (known) {
            for (CCCore *core in cores) core.load = core.reading.active;
            return;
        }
    }
    _coresFellShort = true;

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

    [text appendString:[_device report]];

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
