// SPDX-License-Identifier: MIT
//
// iOS has no call that sets a clock: the kernel raises it for a core that has
// work. So this gives every core work, one empty loop each, at a priority below
// that of apps: the scheduler takes the core away from it as soon as a game
// wants to run there.
#import "CCForce.h"

#import <Foundation/Foundation.h>
#import <pthread.h>
#import <stdatomic.h>

#import "CCHeat.h"
#import "CCPower.h"

static _Atomic(unsigned) Run;  // the loops of any other run end

static void Loop(unsigned run) {
    while (atomic_load_explicit(&Run, memory_order_relaxed) == run) {
        unsigned long count = 1000000;  // under a millisecond
        // One instruction after the other: high clock, little else at work.
        __asm__ volatile("1: subs %0, %0, #1\n b.ne 1b" : "+r"(count) : : "cc");
    }
}

static void Start(void) {
    unsigned run = atomic_fetch_add(&Run, 1) + 1;
    NSUInteger cores = NSProcessInfo.processInfo.activeProcessorCount;
    for (NSUInteger i = 0; i < cores; i++) {
        NSThread *thread = [[NSThread alloc] initWithBlock:^{
            Loop(run);
        }];
        thread.name = @"CoreClock force";
        thread.qualityOfService = NSQualityOfServiceUtility;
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
                                                                              QOS_CLASS_USER_INITIATED, 0));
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
