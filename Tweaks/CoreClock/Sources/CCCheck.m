// SPDX-License-Identifier: MIT
//
// Two measurements (CCTimed.h):
//   first   one thread that starts after a rest: how fast the phone is at the
//           moment something begins, before iOS has raised the clock
//   steady  every core busy for some seconds, the last 1.5 of them counted
// Over the steady part, iOS's own counters are read too, to compare.
#import "CCCheck.h"

#import <pthread.h>
#import <stdatomic.h>
#import <unistd.h>

#import "CCPrefs.h"
#import "CCSampler.h"
#import "CCTimed.h"

enum { Step = 10, Bins = 400 };  // MHz

typedef struct {
    unsigned counts[3][Bins];  // by CCKind; 0: both
} Histogram;

static void Count(Histogram *histogram) {
    size_t before = SIZE_MAX, after = SIZE_MAX;
    pthread_cpu_number_np(&before);
    double mhz = CCTimedMHz(1000);  // some 10 microseconds: mostly not interrupted
    pthread_cpu_number_np(&after);
    int bin = (int)(mhz / Step);
    if (mhz <= 0 || bin >= Bins) return;
    histogram->counts[0][bin]++;
    if (before == after) histogram->counts[CCKindOfCPU(before)][bin]++;
}

static double Middle(const Histogram *histogram, int kind) {
    return CCMedianBin(histogram->counts[kind], Bins) * Step;
}

static double First(void) {
    static Histogram histogram;
    memset(&histogram, 0, sizeof(histogram));
    dispatch_semaphore_t done = dispatch_semaphore_create(0);
    NSThread *thread = [[NSThread alloc] initWithBlock:^{
        pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, 0);
        usleep(700000);
        uint64_t end = clock_gettime_nsec_np(CLOCK_UPTIME_RAW) + 3 * NSEC_PER_MSEC;
        while (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) < end) Count(&histogram);
        dispatch_semaphore_signal(done);
    }];
    [thread start];
    dispatch_semaphore_wait(done, DISPATCH_TIME_FOREVER);
    return Middle(&histogram, 0);
}

static NSArray<NSNumber *> *Check(void) {
    static CCSampler *sampler;
    if (sampler == nil) {
        sampler = [CCSampler new];
        [sampler prepare];
    }
    double first = First();

    static Histogram all;
    memset(&all, 0, sizeof(all));
    static pthread_mutex_t lock = PTHREAD_MUTEX_INITIALIZER;
    static _Atomic(int) phase;  // 0 warming up, 1 counting, 2 over
    atomic_store(&phase, 0);
    dispatch_group_t group = dispatch_group_create();
    for (NSUInteger i = 0; i < NSProcessInfo.processInfo.activeProcessorCount; i++) {
        dispatch_group_enter(group);
        NSThread *thread = [[NSThread alloc] initWithBlock:^{
            // Above the loops of CCForce.m, below SpringBoard's main thread.
            pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, -5);
            Histogram *mine = calloc(1, sizeof(*mine)), *spare = calloc(1, sizeof(*spare));
            for (int now; mine && spare && (now = atomic_load(&phase)) != 2;) Count(now == 1 ? mine : spare);
            if (mine) {
                pthread_mutex_lock(&lock);
                for (int kind = 0; kind < 3; kind++) {
                    for (int bin = 0; bin < Bins; bin++) all.counts[kind][bin] += mine->counts[kind][bin];
                }
                pthread_mutex_unlock(&lock);
            }
            free(mine);
            free(spare);
            dispatch_group_leave(group);
        }];
        [thread start];
    }
    [NSThread sleepForTimeInterval:4];
    NSDictionary *options = @{@"showCPU" : @YES, @"compact" : @YES};
    CCModel model;
    [sampler reset];
    [sampler sampleInto:&model options:options];
    atomic_store(&phase, 1);
    [NSThread sleepForTimeInterval:1.5];
    bool reported = [sampler sampleInto:&model options:options];
    atomic_store(&phase, 2);
    dispatch_group_wait(group, DISPATCH_TIME_FOREVER);
    // An estimate would be the same measurement twice.
    double p = reported && !model.performance.estimated ? model.performance.mhz : 0;
    double e = reported && !model.efficiency.estimated ? model.efficiency.mhz : 0;
    return @[ @(first), @(Middle(&all, CCKindP)), @(Middle(&all, CCKindE)), @(MAX(p, 0)), @(MAX(e, 0)) ];
}

void CCRunCheck(int mode) {
    static bool running;
    if (running) return;
    running = true;
    CCSetPowerState(CC_CHECK_STATE, (uint64_t)mode + 1);
    dispatch_async(dispatch_get_global_queue(QOS_CLASS_USER_INTERACTIVE, 0), ^{
        NSArray *result = Check();
        dispatch_async(dispatch_get_main_queue(), ^{
            running = false;
            CCSetPowerState(CC_CHECK_STATE, 0);
            // Not for a mode that was changed meanwhile.
            if (CCPref(@"mode").intValue == mode) CCSetPref(CCCheckKey(mode), result);
        });
    });
}
