// SPDX-License-Identifier: MIT
//
// Island14: makes a notched iPhone on iOS 16 running VisibleIsland look more
// like an iPhone 14 Pro.
//
//  - The status bar gets the 14 Pro's clock size, icon size and spacing.
//  - It blurs away while the Dynamic Island is open, and blurs briefly when
//    the island changes shape, as when leaving YouTube while it plays.
//  - The red pill shown while recording the screen is hidden.
//
// SpringBoard watches the island and publishes its level as the state of a
// Darwin notification. Every app, SpringBoard included, animates its own
// status bars from that. Only the Objective-C runtime is used, so nothing
// links Substrate.
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <objc/runtime.h>
#import <os/log.h>

@interface _UIStatusBar : UIView
@property (nonatomic, retain) UIView *foregroundView;
@end

@interface _UIStatusBarDataEntry : NSObject
@property (nonatomic, getter=isEnabled) BOOL enabled;
@end

@interface _UIStatusBarDataBackgroundActivityEntry : _UIStatusBarDataEntry
@property (nonatomic) long long type;
@end

@interface _UIStatusBarData : NSObject
@property (nonatomic, copy) _UIStatusBarDataBackgroundActivityEntry *backgroundActivityEntry;
@end

@interface _UIStatusBarBackgroundActivityItem : NSObject
- (UIColor *)_backgroundColorForActivityType:(long long)type;
- (NSString *)_systemImageNameForActivityType:(long long)type;
@end

@interface CAFilter : NSObject
+ (instancetype)filterWithType:(NSString *)type;
@property (copy) NSString *name;
@end

static os_log_t IBLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("com.vetcuongje.island14", "tweak");
    });
    return log;
}

static void IBHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        return;
    }
    if (original != NULL) {
        *original = method_getImplementation(method);
    }
    // Override in cls itself, never in the superclass it may inherit from.
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    }
}

#pragma mark - iPhone 14 Pro status bar

// The 14 Pro's metrics from UIKit: 16 pt clock and 7.33 pt spacing. Its icons
// are 1.26x; a touch less fits beside the wider notch. (Notched iPhones use
// 14 pt, about 1.08x and 6 pt.)
static const CGFloat IBClockFontSize = 16;
static const CGFloat IBIconScale = 1.2;
static const CGFloat IBItemSpacing = 7.33;

static CGFloat IBBaseFontSize(id self, SEL _cmd) {
    return IBClockFontSize;
}

static CGFloat IBNormalIconScale(id self, SEL _cmd) {
    return IBIconScale;
}

static CGFloat IBSpacing(id self, SEL _cmd) {
    return IBItemSpacing;
}

static NSDirectionalEdgeInsets (*IBOriginalEdgeInsets)(id self, SEL _cmd, CGFloat centering, BOOL trailing);

// The item regions are sized for the small icons. Widen them around the same
// center so no bigger icon is squeezed out.
static NSDirectionalEdgeInsets IBEdgeInsets(id self, SEL _cmd, CGFloat centering, BOOL trailing) {
    NSDirectionalEdgeInsets insets = IBOriginalEdgeInsets(self, _cmd, centering, trailing);
    insets.leading -= 5;
    insets.trailing -= 5;
    return insets;
}

static void IBStyleStatusBars(void) {
    const char *const providers[] = {
        "_UIStatusBarVisualProvider_Split828",       "_UIStatusBarVisualProvider_Split1080",
        "_UIStatusBarVisualProvider_Split1080_Wide", "_UIStatusBarVisualProvider_Split1125",
        "_UIStatusBarVisualProvider_Split1170",      "_UIStatusBarVisualProvider_Split1170_Wide",
        "_UIStatusBarVisualProvider_Split1242",      "_UIStatusBarVisualProvider_Split1284",
        "_UIStatusBarVisualProvider_Split1284_Wide",
    };
    for (size_t index = 0; index < sizeof(providers) / sizeof(providers[0]); index++) {
        Class provider = objc_getClass(providers[index]);
        if (provider == Nil) {
            continue;
        }
        IBHook(object_getClass(provider), @selector(baseFontSize), (IMP)IBBaseFontSize, NULL);
        IBHook(provider, @selector(normalIconScale), (IMP)IBNormalIconScale, NULL);
        IBHook(provider, @selector(itemSpacing), (IMP)IBSpacing, NULL);
    }
    IBHook(objc_getClass("_UIStatusBarVisualProvider_FixedSplit"),
           @selector(_edgeInsetsFromCenteringEdgeInset:trailing:), (IMP)IBEdgeInsets, (IMP *)&IBOriginalEdgeInsets);
}

#pragma mark - No red pill while recording the screen

static BOOL IBIsRecordingPill(_UIStatusBarBackgroundActivityItem *item, _UIStatusBarData *data) {
    _UIStatusBarDataBackgroundActivityEntry *entry = data.backgroundActivityEntry;
    if (!entry.enabled) {
        return NO;
    }
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    UIColor *color = [item _backgroundColorForActivityType:entry.type];
    if (![color getRed:&red green:&green blue:&blue alpha:&alpha] || red < 0.8 || green > 0.5 || blue > 0.5) {
        return NO;
    }
    // Other red pills (a voice memo recording) stay unless the screen is too.
    return UIScreen.mainScreen.isCaptured ||
        [[item _systemImageNameForActivityType:entry.type] containsString:@"record"];
}

static BOOL (*IBOriginalCanEnable)(id self, SEL _cmd, id displayItem, id data);

static BOOL IBCanEnable(id self, SEL _cmd, id displayItem, id data) {
    if (IBIsRecordingPill(self, data)) {
        return NO;
    }
    return IBOriginalCanEnable(self, _cmd, displayItem, data);
}

static void IBHideRecordingPill(void) {
    Class item = objc_getClass("_UIStatusBarBackgroundActivityItem");
    if ([item instancesRespondToSelector:@selector(_backgroundColorForActivityType:)] &&
        [item instancesRespondToSelector:@selector(_systemImageNameForActivityType:)]) {
        IBHook(item, @selector(canEnableDisplayItem:fromData:), (IMP)IBCanEnable, (IMP *)&IBOriginalCanEnable);
    }
}

#pragma mark - Status bar animations, in every process

typedef NS_ENUM(uint64_t, IBLevel) {
    IBLevelIdle,    // the bare island
    IBLevelCompact, // showing something, such as music
    IBLevelOpen,    // expanded or a wide alert, over the status bar
};

static const char *const IBNotification = "com.vetcuongje.island14.level";

// Tune the look here.
static const CGFloat IBBlurRadius = 10;
static const CGFloat IBHiddenScale = 1.08; // pushed away from the island
static const NSTimeInterval IBDuration = 0.35;
static const CGFloat IBPulseRadius = 6;
static const NSTimeInterval IBPulseDuration = 0.45;

static NSString *const IBFilterName = @"island14";
static NSString *const IBRadiusPath = @"filters.island14.inputRadius";
static NSString *const IBPulseKey = @"island14.pulse";
static const char IBHiddenKey;
static const char IBPulseCountKey;

static NSHashTable<UIView *> *IBStatusBars;
static int IBListenToken = NOTIFY_TOKEN_INVALID;
static IBLevel IBCurrent = IBLevelIdle;

static IBLevel IBReadLevel(void) {
    uint64_t state = IBLevelIdle;
    if (IBListenToken == NOTIFY_TOKEN_INVALID || notify_get_state(IBListenToken, &state) != NOTIFY_STATUS_OK) {
        return IBLevelIdle;
    }
    return state;
}

static BOOL IBIsHidden(UIView *content) {
    return [objc_getAssociatedObject(content, &IBHiddenKey) boolValue];
}

static BOOL IBAddFilter(CALayer *layer) {
    if ([[layer.filters valueForKey:@"name"] containsObject:IBFilterName]) {
        return YES;
    }
    CAFilter *filter = [objc_getClass("CAFilter") filterWithType:@"gaussianBlur"];
    if (filter == nil) {
        return NO;
    }
    filter.name = IBFilterName;
    [filter setValue:@0 forKey:@"inputRadius"];
    layer.filters = [layer.filters ?: @[] arrayByAddingObject:filter];
    return YES;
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

static void IBAnimate(CALayer *layer, NSString *path, id toValue) {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:path];
    animation.fromValue = [(layer.presentationLayer ?: layer) valueForKeyPath:path];
    animation.toValue = toValue;
    animation.duration = IBDuration;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    [layer addAnimation:animation forKey:path];
}

static void IBSetHidden(UIView *statusBar, BOOL hidden, BOOL animated) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    if (content == nil || IBIsHidden(content) == hidden) {
        return;
    }
    objc_setAssociatedObject(content, &IBHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CALayer *layer = content.layer;
    [layer removeAnimationForKey:IBPulseKey];
    BOOL filtered = hidden ? IBAddFilter(layer) : [[layer.filters valueForKey:@"name"] containsObject:IBFilterName];
    // sublayerTransform moves only what is drawn, so it never fights layout.
    CATransform3D scale = hidden ? CATransform3DMakeScale(IBHiddenScale, IBHiddenScale, 1) : CATransform3DIdentity;
    if (animated) {
        IBAnimate(layer, @"sublayerTransform", [NSValue valueWithCATransform3D:scale]);
    }
    layer.sublayerTransform = scale;
    if (filtered) {
        NSNumber *radius = @(hidden ? IBBlurRadius : 0);
        if (animated) {
            IBAnimate(layer, IBRadiusPath, radius);
        }
        [layer setValue:radius forKeyPath:IBRadiusPath];
    }

    void (^fade)(void) = ^{
        content.alpha = hidden ? 0 : 1;
    };
    // A filtered layer renders offscreen, even at radius 0, so drop the filter
    // once sharp again. A running pulse drops it itself.
    void (^cleanUp)(BOOL) = ^(BOOL finished) {
        if (!IBIsHidden(content) && [content.layer animationForKey:IBPulseKey] == nil) {
            IBRemoveFilter(content.layer);
        }
    };
    if (animated) {
        [UIView animateWithDuration:IBDuration
                              delay:0
                            options:UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:fade
                         completion:cleanUp];
    } else {
        fade();
        cleanUp(YES);
    }
}

// A quick blur and back, for the island changing shape.
static void IBPulse(UIView *statusBar) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    if (content == nil || IBIsHidden(content) || !IBAddFilter(content.layer)) {
        return;
    }
    CALayer *layer = content.layer;

    CAKeyframeAnimation *blur = [CAKeyframeAnimation animationWithKeyPath:IBRadiusPath];
    blur.values = @[@0, @(IBPulseRadius), @0];
    CAKeyframeAnimation *fade = [CAKeyframeAnimation animationWithKeyPath:@"opacity"];
    fade.values = @[@1, @0.45, @1];
    CAAnimationGroup *pulse = [CAAnimationGroup animation];
    pulse.animations = @[blur, fade];
    pulse.duration = IBPulseDuration;
    pulse.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];

    NSUInteger count = [objc_getAssociatedObject(content, &IBPulseCountKey) unsignedIntegerValue] + 1;
    objc_setAssociatedObject(content, &IBPulseCountKey, @(count), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        // A newer pulse or a hide keeps the filter.
        if (!IBIsHidden(content) && [objc_getAssociatedObject(content, &IBPulseCountKey) unsignedIntegerValue] == count) {
            IBRemoveFilter(layer);
        }
    }];
    [layer addAnimation:pulse forKey:IBPulseKey];
    [CATransaction commit];
}

static void IBIslandChanged(void) {
    IBLevel previous = IBCurrent;
    IBCurrent = IBReadLevel();
    for (UIView *bar in IBStatusBars.allObjects) {
        BOOL visible = bar.window != nil;
        if (IBCurrent == IBLevelOpen) {
            IBSetHidden(bar, YES, visible);
        } else if (previous == IBLevelOpen) {
            IBSetHidden(bar, NO, visible);
        } else if (previous != IBCurrent && visible) {
            IBPulse(bar);
        }
    }
}

static void (*IBOriginalStatusBarDidMoveToWindow)(UIView *self, SEL _cmd);

static void IBStatusBarDidMoveToWindow(UIView *self, SEL _cmd) {
    IBOriginalStatusBarDidMoveToWindow(self, _cmd);
    if (self.window != nil) {
        [IBStatusBars addObject:self];
        IBSetHidden(self, IBReadLevel() == IBLevelOpen, NO);
    }
}

#pragma mark - The island, in SpringBoard

// The bare island is about 126 x 37 pt and widens to show something. Expanded,
// or as an alert (charging, silent mode), it spreads over the status bar.
static const CGFloat IBCompactMinWidth = 160;
static const CGFloat IBOpenMinWidth = 270;
static const CGFloat IBExpandedMinWidth = 200;
static const CGFloat IBExpandedMinHeight = 50;
static const CGFloat IBMaxHeight = 400; // taller is a full-screen container

static NSHashTable<UIView *> *IBContainers;
static int IBPublishToken = NOTIFY_TOKEN_INVALID;
static IBLevel IBPublished = IBLevelIdle;
static BOOL IBPolling = NO;

static IBLevel IBContainerLevel(UIView *container) {
    CGSize size = container.bounds.size;
    if (container.window == nil || size.height > IBMaxHeight) {
        return IBLevelIdle;
    }
    for (UIView *view = container; view != nil; view = view.superview) {
        if (view.hidden || view.alpha < 0.01) {
            return IBLevelIdle;
        }
    }
    if (size.width >= IBOpenMinWidth || (size.width >= IBExpandedMinWidth && size.height >= IBExpandedMinHeight)) {
        return IBLevelOpen;
    }
    return size.width >= IBCompactMinWidth ? IBLevelCompact : IBLevelIdle;
}

static void IBUpdateIsland(void) {
    IBLevel level = IBLevelIdle;
    for (UIView *container in IBContainers.allObjects) {
        level = MAX(level, IBContainerLevel(container));
    }
    if (level != IBPublished) {
        IBPublished = level;
        notify_set_state(IBPublishToken, level);
        notify_post(IBNotification);
        os_log(IBLog(), "island level = %llu", level);
    }
    // An open island can fade out without another resize, so look again soon.
    if (level == IBLevelOpen && !IBPolling) {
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

static void (*IBOriginalContainerLayout)(UIView *self, SEL _cmd);
static void (*IBOriginalContainerSetBounds)(UIView *self, SEL _cmd, CGRect bounds);
static void (*IBOriginalContainerSetFrame)(UIView *self, SEL _cmd, CGRect frame);
static void (*IBOriginalContainerDidMoveToWindow)(UIView *self, SEL _cmd);

static void IBContainerLayout(UIView *self, SEL _cmd) {
    IBOriginalContainerLayout(self, _cmd);
    IBSawContainer(self);
}

static void IBContainerSetBounds(UIView *self, SEL _cmd, CGRect bounds) {
    IBOriginalContainerSetBounds(self, _cmd, bounds);
    IBSawContainer(self);
}

static void IBContainerSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    IBOriginalContainerSetFrame(self, _cmd, frame);
    IBSawContainer(self);
}

static void IBContainerDidMoveToWindow(UIView *self, SEL _cmd) {
    IBOriginalContainerDidMoveToWindow(self, _cmd);
    IBSawContainer(self);
}

static void IBWatchIsland(void) {
    Class container = objc_getClass("SBSystemApertureContainerView");
    if (container == Nil) {
        os_log_error(IBLog(), "no SBSystemApertureContainerView on this iOS");
        return;
    }
    IBContainers = [NSHashTable weakObjectsHashTable];
    // Clear a level left over from before a respring.
    notify_register_check(IBNotification, &IBPublishToken);
    notify_set_state(IBPublishToken, IBLevelIdle);
    notify_post(IBNotification);
    IBHook(container, @selector(layoutSubviews), (IMP)IBContainerLayout, (IMP *)&IBOriginalContainerLayout);
    IBHook(container, @selector(setBounds:), (IMP)IBContainerSetBounds, (IMP *)&IBOriginalContainerSetBounds);
    IBHook(container, @selector(setFrame:), (IMP)IBContainerSetFrame, (IMP *)&IBOriginalContainerSetFrame);
    IBHook(container, @selector(didMoveToWindow), (IMP)IBContainerDidMoveToWindow,
           (IMP *)&IBOriginalContainerDidMoveToWindow);
}

#pragma mark - Constructor

__attribute__((constructor)) static void IBInitialize(void) {
    @autoreleasepool {
        // App extensions have no status bar.
        if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) {
            return;
        }
        Class statusBar = objc_getClass("_UIStatusBar");
        if (statusBar == Nil) {
            return;
        }
        IBStyleStatusBars();
        IBHideRecordingPill();

        IBStatusBars = [NSHashTable weakObjectsHashTable];
        notify_register_dispatch(IBNotification, &IBListenToken, dispatch_get_main_queue(), ^(int token) {
            IBIslandChanged();
        });
        IBCurrent = IBReadLevel();
        IBHook(statusBar, @selector(didMoveToWindow), (IMP)IBStatusBarDidMoveToWindow,
               (IMP *)&IBOriginalStatusBarDidMoveToWindow);

        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            IBWatchIsland();
        }
    }
}
