// SPDX-License-Identifier: MIT
#import "CCGovernor.h"

#import "CCSampler.h"

static dispatch_queue_t Queue;
// On `Queue`.
static dispatch_source_t Timer;
static CCSampler *Sampler;
static double Clock;
static int Percent;

static void Publish(void) {
    CCSetPowerState(CC_POWER_REQUEST, CCPackRequest((CCPowerRequest){CCModeSaver, Percent}));
}

static void Measure(void) {
    CCModel model;
    if (![Sampler sampleInto:&model options:@{@"showCPU" : @YES, @"compact" : @YES}]) return;
    Percent = CCNextPercent(Percent, model.performance.mhz, model.performance.load, Clock);
    Publish();
}

static void Stop(void) {
    if (Timer != nil) dispatch_source_cancel(Timer);
    Timer = nil;
}

void CCGovern(CCPowerRequest request, double clock, bool measuring) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        Queue = dispatch_queue_create("com.vetcuongje.coreclock.governor",
                                      dispatch_queue_attr_make_with_qos_class(DISPATCH_QUEUE_SERIAL,
                                                                              QOS_CLASS_USER_INITIATED, 0));
    });
    dispatch_async(Queue, ^{
        if (request.mode != CCModeSaver) {
            Stop();
            Clock = 0;
            CCSetPowerState(CC_POWER_REQUEST, CCPackRequest(request));
            return;
        }
        if (Sampler == nil) {
            Sampler = [CCSampler new];
            [Sampler prepare];
        }
        if (clock != Clock) {
            Clock = clock;
            Percent = CCFirstPercent(clock, CCTopClock(CCKindP));
        }
        Publish();
        if (!measuring) return Stop();
        if (Timer != nil) return;
        [Sampler reset];
        Timer = dispatch_source_create(DISPATCH_SOURCE_TYPE_TIMER, 0, 0, Queue);
        dispatch_source_set_timer(Timer, DISPATCH_TIME_NOW, NSEC_PER_SEC / 2, NSEC_PER_SEC / 20);
        dispatch_source_set_event_handler(Timer, ^{
            @autoreleasepool {
                if (Timer != nil) Measure();
            }
        });
        dispatch_resume(Timer);
    });
}
