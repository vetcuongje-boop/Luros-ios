// SPDX-License-Identifier: MIT
//
// IslandBlur: a companion to VisibleIsland on notched iPhones, iOS 16.
//
// VisibleIsland shows the Dynamic Island, but the status bar never reacts to
// it. This blurs and fades the clock, signal, Wi-Fi and battery while the
// island is expanded, as on an iPhone 14 Pro, and brings them back after.
//
// SpringBoard watches the island's containers and publishes "expanded or not"
// as the state of a Darwin notification. Every app, SpringBoard included,
// blurs its own status bars from that state.
//
// Load it into com.apple.springboard and com.apple.UIKit.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <os/log.h>
#import <substrate.h>

static const char *const IBNotification = "com.vetcuongje.islandblur.expanded";

// The resting island is about 126 x 37 pt, and compact ones stay 37 pt tall.
// An expanded one is wide and tall enough to cover the status bar; the upper
// height keeps a full-screen container from counting.
static const CGFloat IBExpandedMinWidth = 250;
static const CGFloat IBExpandedMinHeight = 50;
static const CGFloat IBExpandedMaxHeight = 400;

// Tune the look here.
static const CGFloat IBBlurRadius = 10;
static const NSTimeInterval IBDuration = 0.3;

static NSString *const IBFilterName = @"islandBlur";
static NSString *const IBRadiusPath = @"filters.islandBlur.inputRadius";
static const char IBBlurredKey;

@interface _UIStatusBar : UIView
@property (nonatomic, retain) UIView *foregroundView;
@end

@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@property (copy) NSString *name;
@end

static os_log_t TweakLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create(LUROS_PACKAGE_ID, "tweak");
    });
    return log;
}

#pragma mark - Status bars, in every process

static NSHashTable<UIView *> *IBStatusBars;
static int IBListenToken = NOTIFY_TOKEN_INVALID;

static BOOL IBIslandExpanded(void) {
    uint64_t state = 0;
    return IBListenToken != NOTIFY_TOKEN_INVALID && notify_get_state(IBListenToken, &state) == NOTIFY_STATUS_OK && state == 1;
}

static void IBRemoveFilter(CALayer *layer) {
    NSMutableArray *filters = [NSMutableArray array];
    for (CAFilter *filter in layer.filters) {
        if (![filter.name isEqualToString:IBFilterName]) {
            [filters addObject:filter];
        }
    }
    layer.filters = filters.count > 0 ? filters : nil;
}

static void IBSetBlurred(UIView *statusBar, BOOL blurred, BOOL animated) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    if (content == nil || [objc_getAssociatedObject(content, &IBBlurredKey) boolValue] == blurred) {
        return;
    }
    objc_setAssociatedObject(content, &IBBlurredKey, @(blurred), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CALayer *layer = content.layer;
    BOOL hasFilter = [[layer.filters valueForKey:@"name"] containsObject:IBFilterName];
    if (blurred && !hasFilter) {
        CAFilter *filter = [objc_getClass("CAFilter") filterWithType:@"gaussianBlur"];
        if (filter != nil) {
            filter.name = IBFilterName;
            [filter setValue:@0 forKey:@"inputRadius"];
            layer.filters = [layer.filters ?: @[] arrayByAddingObject:filter];
            hasFilter = YES;
        }
    }
    if (hasFilter) {
        NSNumber *radius = @(blurred ? IBBlurRadius : 0);
        if (animated) {
            CABasicAnimation *blur = [CABasicAnimation animationWithKeyPath:IBRadiusPath];
            blur.fromValue = [(layer.presentationLayer ?: layer) valueForKeyPath:IBRadiusPath];
            blur.toValue = radius;
            blur.duration = IBDuration;
            blur.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
            [layer addAnimation:blur forKey:IBFilterName];
        }
        [layer setValue:radius forKeyPath:IBRadiusPath];
    }

    void (^fade)(void) = ^{
        content.alpha = blurred ? 0 : 1;
    };
    // Drop the filter once the bar is sharp again: a filtered layer renders
    // offscreen, even at radius 0.
    void (^cleanUp)(BOOL) = ^(BOOL finished) {
        if (![objc_getAssociatedObject(content, &IBBlurredKey) boolValue]) {
            IBRemoveFilter(content.layer);
        }
    };
    if (animated) {
        [UIView animateWithDuration:IBDuration
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction | UIViewAnimationOptionCurveEaseInOut
                         animations:fade
                         completion:cleanUp];
    } else {
        fade();
        cleanUp(YES);
    }
}

static void (*IBOriginalDidMoveToWindow)(UIView *self, SEL _cmd);

static void IBDidMoveToWindow(UIView *self, SEL _cmd) {
    IBOriginalDidMoveToWindow(self, _cmd);
    if (self.window != nil) {
        [IBStatusBars addObject:self];
        IBSetBlurred(self, IBIslandExpanded(), NO);
    }
}

#pragma mark - The island, in SpringBoard

static NSHashTable<UIView *> *IBContainers;
static int IBPublishToken = NOTIFY_TOKEN_INVALID;
static BOOL IBPublished = NO;
static BOOL IBPolling = NO;

static BOOL IBAnyContainerExpanded(void) {
    for (UIView *container in IBContainers.allObjects) {
        CGSize size = container.bounds.size;
        if (container.window != nil && !container.hidden && container.alpha > 0.01 &&
            size.width >= IBExpandedMinWidth && size.height >= IBExpandedMinHeight && size.height <= IBExpandedMaxHeight) {
            return YES;
        }
    }
    return NO;
}

static void IBUpdateIsland(void) {
    BOOL expanded = IBAnyContainerExpanded();
    if (expanded != IBPublished) {
        IBPublished = expanded;
        notify_set_state(IBPublishToken, expanded ? 1 : 0);
        notify_post(IBNotification);
        os_log(TweakLog(), "IslandBlur: island expanded = %d", expanded);
    }
    // A container can leave without another resize (removed or faded out),
    // so while expanded, look again shortly.
    if (expanded && !IBPolling) {
        IBPolling = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.25 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            IBPolling = NO;
            IBUpdateIsland();
        });
    }
}

static void IBSawContainer(UIView *container) {
    // Only containers in a window count, which also means never taking a weak
    // reference to one that is deallocating.
    if (container.window != nil) {
        [IBContainers addObject:container];
    }
    IBUpdateIsland();
}

static void (*IBOriginalLayoutSubviews)(UIView *self, SEL _cmd);
static void (*IBOriginalSetBounds)(UIView *self, SEL _cmd, CGRect bounds);
static void (*IBOriginalSetFrame)(UIView *self, SEL _cmd, CGRect frame);

static void IBLayoutSubviews(UIView *self, SEL _cmd) {
    IBOriginalLayoutSubviews(self, _cmd);
    IBSawContainer(self);
}

static void IBSetBounds(UIView *self, SEL _cmd, CGRect bounds) {
    IBOriginalSetBounds(self, _cmd, bounds);
    IBSawContainer(self);
}

static void IBSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    IBOriginalSetFrame(self, _cmd, frame);
    IBSawContainer(self);
}

#pragma mark - Constructor

__attribute__((constructor)) static void TweakInitialize(void) {
    // Luros's confirm_loaded looks for this exact marker and build id.
    os_log(TweakLog(), "LurosLoaded %{public}s in %{public}s", LUROS_BUILD_ID, getprogname());

    @autoreleasepool {
        // App extensions have no status bar.
        if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) {
            return;
        }
        Class statusBar = objc_getClass("_UIStatusBar");
        if (statusBar == Nil) {
            return;
        }
        IBStatusBars = [NSHashTable weakObjectsHashTable];
        notify_register_dispatch(IBNotification, &IBListenToken, dispatch_get_main_queue(), ^(int token) {
            BOOL expanded = IBIslandExpanded();
            for (UIView *bar in IBStatusBars.allObjects) {
                IBSetBlurred(bar, expanded, bar.window != nil);
            }
        });
        MSHookMessageEx(statusBar, @selector(didMoveToWindow), (IMP)IBDidMoveToWindow, (IMP *)&IBOriginalDidMoveToWindow);

        if (![NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            return;
        }
        Class container = objc_getClass("SBSystemApertureContainerView");
        if (container == Nil) {
            os_log_error(TweakLog(), "IslandBlur: no SBSystemApertureContainerView on this iOS");
            return;
        }
        IBContainers = [NSHashTable weakObjectsHashTable];
        // Clear a state left over from before a respring.
        notify_register_check(IBNotification, &IBPublishToken);
        notify_set_state(IBPublishToken, 0);
        notify_post(IBNotification);
        MSHookMessageEx(container, @selector(layoutSubviews), (IMP)IBLayoutSubviews, (IMP *)&IBOriginalLayoutSubviews);
        MSHookMessageEx(container, @selector(setBounds:), (IMP)IBSetBounds, (IMP *)&IBOriginalSetBounds);
        MSHookMessageEx(container, @selector(setFrame:), (IMP)IBSetFrame, (IMP *)&IBOriginalSetFrame);
    }
}
