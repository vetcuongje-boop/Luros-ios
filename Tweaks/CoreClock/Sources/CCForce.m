// SPDX-License-Identifier: MIT
//
// iOS has no call that sets a clock: the kernel raises it for a core that has
// work. So this gives every core work: one loop of additions each, at a low
// priority, so that apps come first.
//
// Which cores a thread gets, and how fast they run, follows from its quality of
// service. "Utility" work stays on the efficiency cores. For the performance
// cores there are two ways, and the first that brings them up is kept: the one
// that gets least in the way of a game is tried first.
#import "CCForce.h"

#import <Foundation/Foundation.h>
#import <pthread.h>
#import <stdatomic.h>
#import <unistd.h>

#import "CCHeat.h"
#import "CCPower.h"
#import "CCSampler.h"
#import "CCTimed.h"

static _Atomic(unsigned) Run;  // the loops of any other run end
static _Atomic(int) Way;       // 0: not known yet

int CCForceWay(void) {
    return atomic_load(&Way);
}

static void TakeWay(int way) {
    if (way == 1) pthread_set_qos_class_self_np(QOS_CLASS_USER_INITIATED, QOS_MIN_RELATIVE_PRIORITY);
    else pthread_set_qos_class_self_np(QOS_CLASS_USER_INTERACTIVE, QOS_MIN_RELATIVE_PRIORITY);
}

static void EfficiencyLoop(unsigned run) {
    pthread_set_qos_class_self_np(QOS_CLASS_UTILITY, 0);
    while (atomic_load_explicit(&Run, memory_order_relaxed) == run) CCTimedMHz(10000);
}

static void PerformanceLoop(unsigned run) {
    double topE = CCTopClock(CCKindE), fast = topE > 0 ? topE * 1.15 : 1800;
    int way = atomic_load(&Way) ?: 1;
    TakeWay(way);
    unsigned tries = 0, good = 0;
    uint64_t began = clock_gettime_nsec_np(CLOCK_UPTIME_RAW);
    double best = 0;
    while (atomic_load_explicit(&Run, memory_order_relaxed) == run) {
        double mhz = CCTimedMHz(10000);  // a tenth of a millisecond
        int chosen = atomic_load(&Way);
        if (chosen == 0) {
            // Only a performance core at a high clock is this fast.
            tries++;
            good += mhz > fast;
            if (clock_gettime_nsec_np(CLOCK_UPTIME_RAW) - began < NSEC_PER_SEC) continue;
            chosen = good * 2 > tries ? 1 : 2;
            atomic_store(&Way, chosen);
        }
        if (chosen != way) TakeWay(way = chosen);
        // Much slower than just before: something else wants this core, and
        // keeps the clock up by itself.
        best = MAX(mhz, best * 0.999);
        if (mhz < best / 2) usleep(5000);
    }
}

static void Start(void) {
    unsigned run = atomic_fetch_add(&Run, 1) + 1;
    int cores = (int)NSProcessInfo.processInfo.activeProcessorCount, performance = MIN(CCPerformanceCores(), cores);
    for (int i = 0; i < cores; i++) {
        NSThread *thread = [[NSThread alloc] initWithBlock:^{
            if (i < performance) PerformanceLoop(run);
            else EfficiencyLoop(run);
        }];
        thread.name = @"CoreClock force";
        [thread start];
    }
}

void CCForceCores(bool on) {
    static dispatch_queue_t queue;
    static dispatch_source_t timer;
    static bool wanted;
    if (on == wanted) return;
    wanted = on;
    if (queue == nil) {
        // Above the loops, or it could not stop them.
        queue = dispatch_queue_create("com.vetcuongje.coreclock.force",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                              QOS_CLASS_USER_INTERACTIVE, 0));
    }
    if (!on) {
        dispatch_source_cancel(timer);
        timer = nil;
        dispatch_async(queue, ^{
            atomic_fetch_add(&Run, 1);
            CCSetPowerState(CC_POWER_FORCE, CCForceOff);
        });
        return;
    }
    __block uint64_t state = CCForceOff;
    dispatch_source_t source = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, queue);
    dispatch_source_set_timer(source, DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC, NSEC_PER_SEC / 2);
    dispatch_source_set_event_handler(source, ^{
        if (dispatch_source_testcancel(source)) return;
        uint64_t next = CCReadTooHot(state == CCForceHot) ? CCForceHot : CCForceOn;
        if (next == state) return;
        state = next;
        if (next == CCForceOn) Start();
        else atomic_fetch_add(&Run, 1);
        CCSetPowerState(CC_POWER_FORCE, next);
    });
    timer = source;
    dispatch_resume(source);
}
