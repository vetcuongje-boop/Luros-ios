// SPDX-License-Identifier: MIT
//
// Island14: makes the Dynamic Island that VisibleIsland puts on a notched
// iPhone (iOS 16 to 18) behave more like a real one.
//
//  - The island is as small as the iPhone 18 Pro's: the region iOS takes the
//    camera and sensors to be is narrowed, and everything compact hugs it.
//  - Pressing the island stretches it, with a tap of haptics, and the status
//    bar items pop: bigger for a moment, then back. Letting go springs it back.
//  - Pulling the pressed island left, right or down stretches it after the
//    finger, and its edges push the items: the side pulled toward goes the
//    whole way, the other follows a third; pulled down, both spread and soften.
//  - While the island shows an activity, the items step aside a little, more
//    once a second one splits it, bumped and softened on the way. Only if it
//    would cover one do they move further, squeeze together and give way.
//    While it is open they slide off the screen and blur away.
//  - Recording the screen shows in the island alone: the status bar's red
//    pill is gone, as on a real island.
//
// SpringBoard watches the island and publishes its level, place and pull as the
// state of a Darwin notification. Every app, SpringBoard included, animates its
// own status bars from that: _UIStatusBar in apps, and STUIStatusBar in
// SpringBoard since iOS 17. Only the Objective-C runtime is used, so nothing
// links Substrate.
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/runtime.h>
#import <os/log.h>

@interface _UIStatusBar : UIView
@property (nonatomic, retain) UIView *foregroundView;
@end

@interface _UIStatusBarDataEntry : NSObject <NSCopying>
@property (nonatomic, getter=isEnabled) BOOL enabled;
@end

@interface _UIStatusBarDataBackgroundActivityEntry : _UIStatusBarDataEntry
@property (nonatomic) long long type;
@end

@interface _UIStatusBarData : NSObject <NSCopying>
@property (nonatomic, copy) _UIStatusBarDataBackgroundActivityEntry *backgroundActivityEntry;
@end

// The same data in SpringBoard since iOS 17, which is immutable.
@interface STStatusBarDataEntry : NSObject
+ (instancetype)disabledEntry;
@property (nonatomic, readonly, getter=isEnabled) BOOL enabled;
@end

@interface STStatusBarDataBackgroundActivityEntry : STStatusBarDataEntry
@property (nonatomic, readonly, copy) NSString *backgroundActivityIdentifier;
@end

@interface STStatusBarData : NSObject <NSMutableCopying>
@property (nonatomic, readonly) STStatusBarDataBackgroundActivityEntry *backgroundActivityEntry;
@end

@interface STMutableStatusBarData : STStatusBarData
- (void)setBackgroundActivityEntry:(STStatusBarDataBackgroundActivityEntry *)entry;
@end

// The item behind the status bar's green, blue, orange and red pills.
@interface _UIStatusBarBackgroundActivityItem : NSObject
- (NSString *)_systemImageNameForActivityType:(long long)type;
- (NSString *)_imageNameForActivityType:(long long)type;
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

#pragma mark - Status bar animations, in every process

typedef NS_ENUM(uint64_t, IBLevel) {
    IBLevelIdle,    // the bare island
    IBLevelCompact, // showing something, such as music
    IBLevelOpen,    // expanded or a wide alert, over the status bar
};

static const char *const IBNotification = "com.vetcuongje.island14.level";
static const char *const IBPopNotification = "com.vetcuongje.island14.pop"; // the island was pressed

// The notification's state is the level in its low two bits, a flag while the
// island is split in two, how far a finger has pulled it across and down, in
// half points, 6 bits each, and then the closed island's left, right, top and
// bottom edges on screen, in points, 12 bits each.
static const uint64_t IBLevelMask = 3;
static const uint64_t IBSplitFlag = 1 << 2;
static const unsigned IBPullXShift = 3, IBPullYShift = 9;
static const uint64_t IBPullMask = 0xFFF << 3; // both
static const unsigned IBLeftShift = 16, IBRightShift = 28, IBTopShift = 40, IBBottomShift = 52;

static uint64_t IBPackPull(CGFloat x, CGFloat y) {
    long across = lround(MIN(MAX(x, -15.5), 15.5) * 2), down = lround(MIN(MAX(y, 0), 31.5) * 2);
    return (uint64_t)(across & 0x3F) << IBPullXShift | (uint64_t)(down & 0x3F) << IBPullYShift;
}

static CGFloat IBUnpackPullX(uint64_t state) {
    long across = (state >> IBPullXShift) & 0x3F;
    return (across < 32 ? across : across - 64) / 2.0;
}

static CGFloat IBUnpackPullY(uint64_t state) {
    return ((state >> IBPullYShift) & 0x3F) / 2.0;
}

static uint64_t IBPackEdge(CGFloat edge, unsigned shift) {
    return (uint64_t)MIN(MAX(edge, 0), 0xFFF) << shift;
}

static uint64_t IBPackIsland(CGRect island) {
    if (CGRectIsEmpty(island)) {
        return 0;
    }
    return IBPackEdge(floor(CGRectGetMinX(island)), IBLeftShift) |
        IBPackEdge(ceil(CGRectGetMaxX(island)), IBRightShift) |
        IBPackEdge(floor(CGRectGetMinY(island)), IBTopShift) |
        IBPackEdge(ceil(CGRectGetMaxY(island)), IBBottomShift);
}

static CGRect IBUnpackIsland(uint64_t state) {
    CGFloat left = (state >> IBLeftShift) & 0xFFF, right = (state >> IBRightShift) & 0xFFF;
    CGFloat top = (state >> IBTopShift) & 0xFFF, bottom = (state >> IBBottomShift) & 0xFFF;
    return right > left ? CGRectMake(left, top, right - left, bottom - top) : CGRectZero;
}

// Tune the look here.
static const CGFloat IBPushOne = 3;        // points both sides step aside for an activity
static const CGFloat IBPushSplit = 5;      // and while a second one splits the island
static const CGFloat IBKick = 3;           // further for a moment as it appears or splits
static const CGFloat IBPast = 4;           // while open, how far past the screen's sides they go
static const CGFloat IBMostPullX = 10;     // the island gives at most this much to a pull
static const CGFloat IBMostPullY = 9;
static const CGFloat IBPullFollow = 0.35;  // share of a sideways pull the far side follows
static const CGFloat IBPullSpread = 0.7;   // share of a pull down both sides give way by
static const CGFloat IBPullBlur = 2.5;     // how soft the bar gets, pulled all the way down
static const CGFloat IBPullEdge = 4;       // pulled, items stop this short of the screen's sides
static const CGFloat IBPopScale = 1.18;    // how big they pop as the island is pressed
static const CGFloat IBPopKick = 2;        // and how far out
static const CGFloat IBWidestHalf = 110;   // the closed island never reaches further from the middle
static const CGFloat IBGap = 5;            // kept between the island and an icon
static const CGFloat IBLeftInset = 17;     // icons come no closer to the screen's sides,
static const CGFloat IBRightInset = 12;    // which leaves the battery the same room as the clock needs
static const CGFloat IBWidestItem = 120;   // anything wider is a backdrop, not an icon
static const CGFloat IBSqueeze = 0.4;      // share of a gap between icons to give up
static const CGFloat IBGoneScale = 0.5;    // an icon with no room shrinks to this
static const CGFloat IBGoneBlur = 6;
static const NSTimeInterval IBGoneDuration = 0.25;
static const NSTimeInterval IBBackDuration = 0.45;
static const CGFloat IBMoveStiffness = 220;
static const CGFloat IBMoveDamping = 22;   // lower bounces more
static const CGFloat IBFollowStiffness = 700; // after a finger
static const CGFloat IBFollowDamping = 50;
static const CGFloat IBBackStiffness = 300;   // springing back once let go
static const CGFloat IBBackDamping = 17;
static const CGFloat IBMotionBlur = 3;     // how soft an icon gets on the move,
static const CGFloat IBMotionScale = 0.94; // how small
static const CGFloat IBMotionFade = 0.15;  // and how much of it fades
static const NSTimeInterval IBMotionDuration = 0.45;
static const CGFloat IBMotionLeast = 2.5;  // shorter moves, as on a press, stay sharp
static const CGFloat IBBlurRadius = 10;    // of the whole bar, while open
static const NSTimeInterval IBDuration = 0.4;

static NSString *const IBFilterName = @"island14";
static NSString *const IBRadiusPath = @"filters.island14.inputRadius";
static const char IBHiddenKey;

static BOOL IBInSpringBoard = NO;
static NSHashTable<UIView *> *IBStatusBars;
static int IBListenToken = NOTIFY_TOKEN_INVALID;
static IBLevel IBCurrent = IBLevelIdle;
static BOOL IBSplit = NO;
static CGFloat IBPullX = 0, IBPullY = 0; // how far the island is pulled
static CGRect IBIsland; // on screen; empty if unknown

static void IBReadState(void) {
    uint64_t state = IBLevelIdle;
    if (IBListenToken == NOTIFY_TOKEN_INVALID || notify_get_state(IBListenToken, &state) != NOTIFY_STATUS_OK) {
        state = IBLevelIdle;
    }
    IBCurrent = state & IBLevelMask;
    IBSplit = (state & IBSplitFlag) != 0;
    IBPullX = IBUnpackPullX(state);
    IBPullY = IBUnpackPullY(state);
    IBIsland = IBUnpackIsland(state);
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

// How blurred a layer is by our filter.
static CGFloat IBRadius(CALayer *layer) {
    BOOL filtered = [[layer.filters valueForKey:@"name"] containsObject:IBFilterName];
    return filtered ? [[layer valueForKeyPath:IBRadiusPath] doubleValue] : 0;
}

static void IBTween(CALayer *layer, NSString *key, NSString *path, id from, id to, NSTimeInterval duration, BOOL keep) {
    CABasicAnimation *animation = [CABasicAnimation animationWithKeyPath:path];
    animation.fromValue = from;
    animation.toValue = to;
    animation.duration = duration;
    animation.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    if (keep) {
        animation.fillMode = kCAFillModeBoth;
        animation.removedOnCompletion = NO;
    }
    [layer addAnimation:animation forKey:key];
}

static void IBSetHidden(UIView *statusBar, BOOL hidden, BOOL animated) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    if (content == nil || IBIsHidden(content) == hidden) {
        return;
    }
    objc_setAssociatedObject(content, &IBHiddenKey, @(hidden), OBJC_ASSOCIATION_RETAIN_NONATOMIC);

    CALayer *layer = content.layer;
    BOOL filtered = hidden ? IBAddFilter(layer) : [[layer.filters valueForKey:@"name"] containsObject:IBFilterName];
    if (filtered) {
        NSNumber *radius = @(hidden ? IBBlurRadius : 0);
        if (animated) {
            id shown = [(layer.presentationLayer ?: layer) valueForKeyPath:IBRadiusPath];
            IBTween(layer, IBRadiusPath, IBRadiusPath, shown, radius, IBDuration, NO);
        }
        [layer setValue:radius forKeyPath:IBRadiusPath];
    }

    void (^fade)(void) = ^{
        content.alpha = hidden ? 0 : 1;
    };
    // A filtered layer renders offscreen, even at radius 0, so drop the filter
    // once sharp again.
    void (^cleanUp)(BOOL) = ^(BOOL finished) {
        if (!IBIsHidden(content) && IBRadius(content.layer) == 0) {
            IBRemoveFilter(content.layer);
        }
    };
    if (animated) {
        // Fade late on the way out, so the items are seen leaving.
        UIViewAnimationOptions curve = hidden ? UIViewAnimationOptionCurveEaseIn : UIViewAnimationOptionCurveEaseOut;
        [UIView animateWithDuration:IBDuration
                              delay:0
                            options:curve | UIViewAnimationOptionBeginFromCurrentState | UIViewAnimationOptionAllowUserInteraction
                         animations:fade
                         completion:cleanUp];
    } else {
        fade();
        cleanUp(YES);
    }
}

// Pulled down, the bar softens ahead of the island opening over it.
static void IBSoftenBar(UIView *statusBar, BOOL animated) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    if (content == nil || IBIsHidden(content)) {
        return;
    }
    CALayer *layer = content.layer;
    CGFloat radius = IBPullY / IBMostPullY * IBPullBlur;
    if (IBRadius(layer) == radius || !IBAddFilter(layer)) {
        return;
    }
    if (radius > 0) {
        // In steps as small as the finger's, so without animating.
        [layer removeAnimationForKey:IBRadiusPath];
        [layer setValue:@(radius) forKeyPath:IBRadiusPath];
    } else if (animated) {
        id shown = [(layer.presentationLayer ?: layer) valueForKeyPath:IBRadiusPath];
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            if (!IBIsHidden(content) && IBRadius(content.layer) == 0) {
                IBRemoveFilter(content.layer);
            }
        }];
        IBTween(layer, IBRadiusPath, IBRadiusPath, shown, @0, IBDuration, NO);
        [layer setValue:@0 forKeyPath:IBRadiusPath];
        [CATransaction commit];
    } else {
        IBRemoveFilter(layer);
    }
}

#pragma mark Moving the icons

static const char IBOffsetKey;
static NSString *const IBOffsetAnimation = @"island14.offset";
static NSString *const IBMovePrefix = @"island14.move.";
static const char IBGoneKey;
static NSString *const IBFadeAnimation = @"island14.fade";
static NSString *const IBShrinkAnimation = @"island14.shrink";
static NSString *const IBBlurAnimation = @"island14.blur";
static NSString *const IBSoftBlurAnimation = @"island14.soft.blur";
static NSString *const IBSoftScaleAnimation = @"island14.soft.scale";
static NSString *const IBSoftFadeAnimation = @"island14.soft.fade";
static NSString *const IBKickAnimation = @"island14.kick";
static NSString *const IBPopAnimation = @"island14.pop";
static NSString *const IBPopKickAnimation = @"island14.pop.kick";

typedef NS_ENUM(NSInteger, IBStyle) {
    IBSettling,  // laid out anew
    IBBumping,   // pushed as an activity appears or splits the island
    IBFollowing, // after a finger pulling the island
    IBReleasing, // springing back once let go
};

// A filtered layer renders offscreen, so drop ours once nothing blurs it.
static void IBDropFilter(CALayer *layer) {
    if ([layer animationForKey:IBBlurAnimation] == nil && [layer animationForKey:IBSoftBlurAnimation] == nil) {
        IBRemoveFilter(layer);
    }
}

// There and back again.
static void IBPulse(CALayer *layer, NSString *key, NSString *path, NSArray<NSNumber *> *values, BOOL additive) {
    CAKeyframeAnimation *pulse = [CAKeyframeAnimation animationWithKeyPath:path];
    pulse.values = values;
    pulse.keyTimes = @[@0, @0.35, @1];
    pulse.timingFunctions = @[[CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut],
                              [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut]];
    pulse.duration = IBMotionDuration;
    pulse.additive = additive;
    [layer addAnimation:pulse forKey:key];
}

// An icon blurs, shrinks and dims a touch as it sets off, and sharpens as it
// arrives.
static void IBSoften(UIView *view) {
    CALayer *layer = view.layer;
    if ([objc_getAssociatedObject(view, &IBGoneKey) boolValue] || !IBAddFilter(layer)) {
        return;
    }
    NSNumber *scale = [layer valueForKeyPath:@"transform.scale"];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        IBDropFilter(layer);
    }];
    IBPulse(layer, IBSoftBlurAnimation, IBRadiusPath, @[@0, @(IBMotionBlur), @0], NO);
    IBPulse(layer, IBSoftScaleAnimation, @"transform.scale",
            @[scale, @(scale.doubleValue * IBMotionScale), scale], NO);
    IBPulse(layer, IBSoftFadeAnimation, @"opacity", @[@0, @(-IBMotionFade), @0], YES);
    [CATransaction commit];
}

// Keeps a view offset sideways from wherever UIKit lays it out, with a constant
// additive animation, and gets it there with springs that add the difference on
// top. Nothing reads where the layer is now, so no relayout can fling it.
static void IBMove(UIView *view, CGFloat offset, BOOL animated, IBStyle style) {
    CALayer *layer = view.layer;
    NSNumber *last = objc_getAssociatedObject(view, &IBOffsetKey);
    // A view UIKit has only just added goes straight to its place.
    animated = animated && last != nil;
    BOOL held = [layer animationForKey:IBOffsetAnimation] != nil;
    CGFloat old = held ? last.doubleValue : 0;
    if (!animated) {
        for (NSString *key in layer.animationKeys) {
            if ([key hasPrefix:IBMovePrefix]) {
                [layer removeAnimationForKey:key];
            }
        }
    }
    if (offset == 0 && old == 0) {
        if (last == nil) {
            objc_setAssociatedObject(view, &IBOffsetKey, @0, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        return;
    }
    objc_setAssociatedObject(view, &IBOffsetKey, @(offset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Added again each time, so it stays on top of anything UIKit animates.
    if (offset != 0) {
        CABasicAnimation *hold = [CABasicAnimation animationWithKeyPath:@"position.x"];
        hold.additive = YES;
        hold.fromValue = @(offset);
        hold.toValue = @(offset);
        hold.duration = 1;
        hold.fillMode = kCAFillModeBoth;
        hold.removedOnCompletion = NO;
        [layer addAnimation:hold forKey:IBOffsetAnimation];
    } else {
        [layer removeAnimationForKey:IBOffsetAnimation];
    }
    if (animated && offset != old) {
        static NSUInteger moves;
        CASpringAnimation *move = [CASpringAnimation animationWithKeyPath:@"position.x"];
        move.additive = YES;
        move.fromValue = @(old - offset);
        move.toValue = @0;
        move.stiffness = style == IBFollowing ? IBFollowStiffness : style == IBReleasing ? IBBackStiffness : IBMoveStiffness;
        move.damping = style == IBFollowing ? IBFollowDamping : style == IBReleasing ? IBBackDamping : IBMoveDamping;
        move.duration = move.settlingDuration;
        [layer addAnimation:move forKey:[IBMovePrefix stringByAppendingFormat:@"%lu", (unsigned long)++moves]];
        // While the island is open, the whole bar is blurred already, and a
        // finger's steps are too small to blur.
        BOOL far = style == IBBumping || fabs(offset - last.doubleValue) > IBMotionLeast;
        if (far && style != IBFollowing && IBCurrent != IBLevelOpen) {
            IBSoften(view);
        }
        if (style == IBBumping) {
            IBPulse(layer, IBKickAnimation, @"position.x", @[@0, @(copysign(IBKick, offset - old)), @0], YES);
        }
    }
}

// Shrinks and blurs away an icon with no room, or brings it back, as the 14 Pro
// does. UIKit's own alpha and transform stay as they are.
static void IBSetGone(UIView *view, BOOL gone, BOOL animated) {
    CALayer *layer = view.layer;
    BOOL wasGone = [objc_getAssociatedObject(view, &IBGoneKey) boolValue] && [layer animationForKey:IBFadeAnimation] != nil;
    if (gone == wasGone) {
        return;
    }
    objc_setAssociatedObject(view, &IBGoneKey, @(gone), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!gone && !animated) {
        [layer removeAnimationForKey:IBFadeAnimation];
        [layer removeAnimationForKey:IBShrinkAnimation];
        return;
    }
    CALayer *shown = layer.presentationLayer ?: layer;
    id opacity = gone ? @0 : @(layer.opacity);
    id scale = gone ? @(IBGoneScale) : [layer valueForKeyPath:@"transform.scale"];
    NSTimeInterval duration = gone ? IBGoneDuration : IBBackDuration;
    IBTween(layer, IBFadeAnimation, @"opacity", animated ? [shown valueForKeyPath:@"opacity"] : opacity, opacity, duration, gone);
    IBTween(layer, IBShrinkAnimation, @"transform.scale", animated ? [shown valueForKeyPath:@"transform.scale"] : scale,
            scale, duration, gone);
    // Blurred only while it moves: a filtered layer renders offscreen.
    if (animated && IBAddFilter(layer)) {
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            IBDropFilter(layer);
        }];
        IBTween(layer, IBBlurAnimation, IBRadiusPath, @(gone ? 0 : IBGoneBlur), @(gone ? IBGoneBlur : 0), duration, NO);
        [CATransaction commit];
    }
}

// Moves and hides every view under the bar as asked, so that none stays out of
// place once no longer asked. Nothing is brought back or hidden if gone is nil.
static void IBApply(UIView *view, NSMapTable<UIView *, NSNumber *> *offsets, NSSet<UIView *> *gone, BOOL animated,
                    IBStyle style) {
    for (UIView *subview in view.subviews) {
        IBMove(subview, [[offsets objectForKey:subview] doubleValue], animated, style);
        if (gone != nil) {
            IBSetGone(subview, [gone containsObject:subview], animated);
        }
        IBApply(subview, offsets, gone, animated, style);
    }
}

#pragma mark Laying the icons out beside the island

// The icons and text themselves, inside their plain containers.
static void IBCollectIcons(UIView *view, NSMutableArray<UIView *> *icons) {
    for (UIView *subview in view.subviews) {
        if (subview.hidden || subview.alpha < 0.01 || CGRectIsEmpty(subview.bounds)) {
            continue;
        }
        BOOL plain = [subview isMemberOfClass:UIView.class] ||
            [NSStringFromClass(subview.class) containsString:@"Foreground"];
        if (plain && subview.subviews.count > 0) {
            IBCollectIcons(subview, icons);
        } else if (CGRectGetWidth(subview.bounds) <= IBWidestItem &&
                   (!plain || subview.layer.contents != nil || subview.layer.sublayers.count > 0)) {
            [icons addObject:subview];
        }
    }
}

// Where UIKit laid a view out, leaving our offsets aside.
static CGRect IBFrameIn(UIView *view, UIView *statusBar) {
    return [view.superview convertRect:view.frame toView:statusBar];
}

static BOOL IBSameRow(CGRect a, CGRect b) {
    return CGRectGetMinY(a) < CGRectGetMaxY(b) && CGRectGetMaxY(a) > CGRectGetMinY(b);
}

// The signal, Wi-Fi and small indicators may give way; the battery stays.
static BOOL IBMayGo(UIView *icon) {
    NSString *name = NSStringFromClass(icon.class);
    return [name containsString:@"Signal"] || [name containsString:@"StringView"] || [name containsString:@"ImageView"];
}

// How much of the gap between an icon and the next one in can be squeezed out.
static CGFloat IBSpare(UIView *outer, UIView *inner, UIView *statusBar) {
    CGFloat gap = CGRectGetMinX(IBFrameIn(outer, statusBar)) - CGRectGetMaxX(IBFrameIn(inner, statusBar));
    return MAX(gap, 0) * IBSqueeze;
}

// How far a side steps aside: a little for an activity, a bit more once a
// second one splits the island, and further if it must so as not to cover an
// icon.
static CGFloat IBStepAside(CGFloat need, CGFloat room) {
    CGFloat push = IBCurrent == IBLevelCompact ? (IBSplit ? IBPushSplit : IBPushOne) : 0;
    return MIN(MAX(need, push), MAX(room, 0));
}

// The clock, left of the middle, only moves over.
static void IBLayOutLeft(NSArray<UIView *> *icons, UIView *statusBar, CGRect island,
                         NSMapTable<UIView *, NSNumber *> *offsets) {
    if (icons.count == 0) {
        return;
    }
    CGFloat inner = -CGFLOAT_MAX;
    for (UIView *icon in icons) {
        CGRect frame = IBFrameIn(icon, statusBar);
        if (IBSameRow(island, frame)) {
            inner = MAX(inner, CGRectGetMaxX(frame));
        }
    }
    CGFloat need = CGRectIsEmpty(island) ? 0 : inner + IBGap - CGRectGetMinX(island);
    CGFloat shift = IBStepAside(need, CGFLOAT_MAX);
    // Each stops short of the side on its own, so that one already there, such
    // as the way back to the last app, does not hold the clock still.
    for (UIView *icon in icons) {
        CGFloat room = CGRectGetMinX(IBFrameIn(icon, statusBar)) - IBLeftInset;
        [offsets setObject:@(-MIN(shift, MAX(room, 0))) forKey:icon];
    }
}

// The icons right of the middle step aside, squeeze their gaps, and only then
// do the signal and Wi-Fi give way, as on the 14 Pro.
static void IBLayOutRight(NSArray<UIView *> *icons, UIView *statusBar, CGRect island,
                          NSMapTable<UIView *, NSNumber *> *offsets, NSMutableSet<UIView *> *gone) {
    if (icons.count == 0) {
        return;
    }
    // From the screen's side inwards.
    NSArray<UIView *> *sorted = [icons sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return [@(CGRectGetMaxX(IBFrameIn(b, statusBar))) compare:@(CGRectGetMaxX(IBFrameIn(a, statusBar)))];
    }];
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    CGFloat edge = CGRectGetMaxX(IBFrameIn(sorted.firstObject, statusBar));
    CGFloat room = MAX(width - IBRightInset - edge, 0);
    NSMutableArray<UIView *> *row = [NSMutableArray array];
    for (UIView *icon in sorted) {
        if (IBSameRow(island, IBFrameIn(icon, statusBar))) {
            [row addObject:icon];
        }
    }

    // As many as fit, giving up from the innermost.
    NSUInteger count = row.count;
    CGFloat need = 0, squeeze = 0;
    while (count > 0) {
        squeeze = 0;
        for (NSUInteger i = 1; i < count; i++) {
            squeeze += IBSpare(row[i - 1], row[i], statusBar);
        }
        need = CGRectGetMaxX(island) + IBGap - CGRectGetMinX(IBFrameIn(row[count - 1], statusBar));
        if (need <= room + squeeze || count == 1 || !IBMayGo(row[count - 1])) {
            break;
        }
        [gone addObject:row[--count]];
    }
    CGFloat shift = IBStepAside(need, room);
    CGFloat share = squeeze > 0 ? MIN(MAX(need - shift, 0) / squeeze, 1) : 0;

    for (UIView *icon in sorted) {
        [offsets setObject:@(shift) forKey:icon];
    }
    CGFloat extra = 0;
    for (NSUInteger i = 1; i < row.count; i++) {
        if (i < count) {
            extra += IBSpare(row[i - 1], row[i], statusBar) * share;
        }
        [offsets setObject:@(shift + extra) forKey:row[i]];
    }
}

// Pulled by a finger, the island's edges push the items: the side it is pulled
// toward goes the whole way and the other follows part of it, so the row seems
// to lean. Pulled down, both sides give way, as they will when it opens.
static void IBPullAside(NSArray<UIView *> *left, NSArray<UIView *> *right, UIView *statusBar,
                        NSMapTable<UIView *, NSNumber *> *offsets) {
    CGFloat spread = IBPullY * IBPullSpread;
    CGFloat toLeft = (IBPullX < 0 ? IBPullX : IBPullX * IBPullFollow) - spread;
    CGFloat toRight = (IBPullX > 0 ? IBPullX : IBPullX * IBPullFollow) + spread;
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    for (UIView *icon in left) {
        CGFloat offset = [[offsets objectForKey:icon] doubleValue] + toLeft;
        CGFloat least = MIN(IBPullEdge - CGRectGetMinX(IBFrameIn(icon, statusBar)), 0);
        [offsets setObject:@(MAX(offset, least)) forKey:icon];
    }
    for (UIView *icon in right) {
        CGFloat offset = [[offsets objectForKey:icon] doubleValue] + toRight;
        CGFloat most = MAX(width - IBPullEdge - CGRectGetMaxX(IBFrameIn(icon, statusBar)), 0);
        [offsets setObject:@(MIN(offset, most)) forKey:icon];
    }
}

// Aside as far as the closed island and a finger ask, off the screen while it
// is open, and back where UIKit put them otherwise.
static void IBSpread(UIView *statusBar, BOOL animated, IBStyle style) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    if (content == nil || width <= 0) {
        return;
    }
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    IBCollectIcons(content, icons);
    NSMutableArray<UIView *> *left = [NSMutableArray array];
    NSMutableArray<UIView *> *right = [NSMutableArray array];
    for (UIView *icon in icons) {
        [(CGRectGetMidX(IBFrameIn(icon, statusBar)) < width / 2 ? left : right) addObject:icon];
    }

    NSMapTable<UIView *, NSNumber *> *offsets = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableSet<UIView *> *gone = [NSMutableSet set];
    BOOL pulled = IBPullX != 0 || IBPullY != 0;
    if (IBCurrent == IBLevelOpen) {
        // As it opens over the bar, each side slides off its edge of the screen
        // together, as beside a real island. Not in landscape.
        if (width < 500) {
            CGFloat leftOut = 0, rightOut = 0;
            for (UIView *icon in left) {
                leftOut = MAX(leftOut, CGRectGetMaxX(IBFrameIn(icon, statusBar)));
            }
            for (UIView *icon in right) {
                rightOut = MAX(rightOut, width - CGRectGetMinX(IBFrameIn(icon, statusBar)));
            }
            for (UIView *icon in left) {
                [offsets setObject:@(-leftOut - IBPast) forKey:icon];
            }
            for (UIView *icon in right) {
                [offsets setObject:@(rightOut + IBPast) forKey:icon];
            }
        }
        gone = nil; // hidden ones stay hidden as the bar fades
    } else if ((IBCurrent == IBLevelCompact || pulled) && width < 500) { // not in landscape
        CGRect island = CGRectZero;
        if (IBCurrent == IBLevelCompact && statusBar.window != nil && !CGRectIsEmpty(IBIsland)) {
            // Across, measured from the middle of the screen, so that a bar
            // being zoomed or slid as apps switch is not misjudged.
            UIScreen *screen = statusBar.window.screen;
            CGFloat middle = CGRectGetMidX(screen.bounds);
            CGFloat minX = MAX(CGRectGetMinX(IBIsland), middle - IBWidestHalf);
            CGFloat maxX = MIN(CGRectGetMaxX(IBIsland), middle + IBWidestHalf);
            if (maxX > minX) {
                CGRect there = [statusBar convertRect:IBIsland fromCoordinateSpace:screen.coordinateSpace];
                island = CGRectMake(width / 2 + minX - middle, CGRectGetMinY(there), maxX - minX,
                                    CGRectGetHeight(there));
            }
        }
        IBLayOutLeft(left, statusBar, island, offsets);
        IBLayOutRight(right, statusBar, island, offsets, gone);
        if (pulled) {
            IBPullAside(left, right, statusBar, offsets);
        }
    }
    IBApply(content, offsets, gone, animated, style);
}

// Bars on screen animate, also while apps are being switched; those in the
// background just move.
static BOOL IBMayAnimate(UIView *statusBar) {
    return statusBar.window != nil &&
        (IBInSpringBoard || UIApplication.sharedApplication.applicationState != UIApplicationStateBackground);
}

// Items come and go with the data, so lay out again once they are placed.
static void IBSpreadSoon(UIView *statusBar, BOOL animated) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [statusBar layoutIfNeeded];
        IBSpread(statusBar, animated && IBMayAnimate(statusBar), IBSettling);
    });
}

// Puts every bar the way the island now is.
static void IBArrange(BOOL mayAnimate) {
    IBLevel level = IBCurrent;
    BOOL split = IBSplit, pulled = IBPullX != 0 || IBPullY != 0;
    IBReadState();
    IBStyle style = IBSettling;
    if (IBCurrent != IBLevelOpen && (IBPullX != 0 || IBPullY != 0)) {
        style = IBFollowing;
    } else if (IBCurrent != IBLevelOpen && pulled) {
        style = IBReleasing;
    } else if (IBCurrent == IBLevelCompact && (level == IBLevelIdle || (IBSplit && !split))) {
        style = IBBumping;
    }
    for (UIView *bar in IBStatusBars.allObjects) {
        BOOL animated = mayAnimate && IBMayAnimate(bar);
        IBSetHidden(bar, IBCurrent == IBLevelOpen, animated);
        IBSoftenBar(bar, animated);
        IBSpread(bar, animated, style);
    }
}

// As the island is pressed the items pop, bigger for a moment and nudged out,
// then settle back.
static void IBPop(UIView *statusBar) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    if (content == nil || width >= 500 || IBIsHidden(content)) {
        return;
    }
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    IBCollectIcons(content, icons);
    CAMediaTimingFunction *easeOut = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    CAMediaTimingFunction *easeBoth = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseInEaseOut];
    for (UIView *icon in icons) {
        CAKeyframeAnimation *pop = [CAKeyframeAnimation animationWithKeyPath:@"transform"];
        pop.values = @[[NSValue valueWithCATransform3D:CATransform3DIdentity],
                       [NSValue valueWithCATransform3D:CATransform3DMakeScale(IBPopScale, IBPopScale, 1)],
                       [NSValue valueWithCATransform3D:CATransform3DMakeScale(0.97, 0.97, 1)],
                       [NSValue valueWithCATransform3D:CATransform3DIdentity]];
        pop.keyTimes = @[@0, @0.3, @0.65, @1];
        pop.timingFunctions = @[easeOut, easeBoth, easeBoth];
        pop.duration = IBMotionDuration;
        pop.additive = YES; // on top of the item's own transform
        [icon.layer addAnimation:pop forKey:IBPopAnimation];
        CGFloat away = CGRectGetMidX(IBFrameIn(icon, statusBar)) < width / 2 ? -IBPopKick : IBPopKick;
        IBPulse(icon.layer, IBPopKickAnimation, @"position.x", @[@0, @(away), @0], YES);
    }
}

#pragma mark - No red pill while recording the screen

static BOOL IBIsScreenRecording(long long type) {
    // The item names each kind of activity's icon without needing to be set up.
    static _UIStatusBarBackgroundActivityItem *item;
    if (item == nil) {
        item = [objc_getClass("_UIStatusBarBackgroundActivityItem") alloc];
    }
    NSString *name = nil;
    if ([item respondsToSelector:@selector(_systemImageNameForActivityType:)]) {
        name = [item _systemImageNameForActivityType:type];
    }
    if (name == nil && [item respondsToSelector:@selector(_imageNameForActivityType:)]) {
        name = [item _imageNameForActivityType:type];
    }
    NSString *icon = name.lowercaseString;
    return [icon hasPrefix:@"record.circle"] || ([icon containsString:@"screen"] && [icon containsString:@"record"]);
}

// The data with screen recording switched off, so the bar keeps its plain clock
// and only the island shows it. Copies, so nothing else sharing the data is
// changed.
static id IBWithoutRecording(id data) {
    if (![data respondsToSelector:@selector(backgroundActivityEntry)]) {
        return data;
    }
    id entry = [data backgroundActivityEntry];
    Class systemEntry = objc_getClass("STStatusBarDataBackgroundActivityEntry");
    if (systemEntry != Nil && [entry isKindOfClass:systemEntry]) {
        STStatusBarDataBackgroundActivityEntry *activity = entry;
        if (!activity.enabled || ![activity.backgroundActivityIdentifier
                isEqualToString:@"com.apple.systemstatus.background-activity.ScreenReplayRecording"]) {
            return data;
        }
        STMutableStatusBarData *copy = [(STStatusBarData *)data mutableCopy];
        [copy setBackgroundActivityEntry:[systemEntry disabledEntry]];
        return copy;
    }
    _UIStatusBarDataBackgroundActivityEntry *activity = entry;
    if (!activity.enabled || !IBIsScreenRecording(activity.type)) {
        return data;
    }
    activity = [activity copy];
    activity.enabled = NO;
    _UIStatusBarData *copy = [(_UIStatusBarData *)data copy];
    copy.backgroundActivityEntry = activity;
    return copy;
}

#pragma mark - Following status bars

static IMP IBImplementation(Class cls, SEL selector) {
    Method method = class_getInstanceMethod(cls, selector);
    return method != NULL ? method_getImplementation(method) : NULL;
}

// Apps have UIKit's _UIStatusBar; SpringBoard's own bars are SystemStatusUI's
// STUIStatusBar since iOS 17. Both work the same way.
static void IBHookStatusBar(Class cls) {
    if (cls == Nil) {
        return;
    }
    SEL moved = @selector(didMoveToWindow);
    IMP originalMoved = IBImplementation(cls, moved);
    IBHook(cls, moved, imp_implementationWithBlock(^(UIView *bar) {
        ((void (*)(UIView *, SEL))originalMoved)(bar, moved);
        if (bar.window != nil) {
            [IBStatusBars addObject:bar];
            IBSetHidden(bar, IBCurrent == IBLevelOpen, NO);
            IBSpread(bar, NO, IBSettling);
            IBSpreadSoon(bar, NO);
        }
    }), NULL);
    SEL update = NSSelectorFromString(@"_updateWithData:completionHandler:");
    IMP originalUpdate = IBImplementation(cls, update);
    IBHook(cls, update, imp_implementationWithBlock(^(UIView *bar, id data, id completion) {
        ((void (*)(UIView *, SEL, id, id))originalUpdate)(bar, update, data, completion);
        IBSpreadSoon(bar, YES);
    }), NULL);
    // Every bit of data passes here before the bar shows it.
    SEL aggregated = NSSelectorFromString(@"_updateWithAggregatedData:");
    IMP originalAggregated = IBImplementation(cls, aggregated);
    IBHook(cls, aggregated, imp_implementationWithBlock(^(UIView *bar, id data) {
        ((void (*)(UIView *, SEL, id))originalAggregated)(bar, aggregated, IBWithoutRecording(data));
        IBSpreadSoon(bar, YES);
    }), NULL);
}

#pragma mark - The island, in SpringBoard

// The bare island widens to show something. Expanded, or as an alert
// (charging, silent mode), it spreads over the status bar.
static const CGFloat IBOpenMinWidth = 270;
static const CGFloat IBExpandedMinWidth = 200;
static const CGFloat IBExpandedMinHeight = 50;
static const CGFloat IBMaxHeight = 400; // taller is a full-screen container
static const CGFloat IBClosedMaxHeight = 60;
static const CGFloat IBClosedMaxWidth = 330; // wider is not the island's shape
static const NSTimeInterval IBSettleTime = 0.25;

#pragma mark A smaller island, as on the iPhone 18 Pro

// iOS draws the bare island over the region it takes the camera and sensors to
// be, and everything compact wraps around that. The iPhone 18 Pro's region is
// about three quarters as wide as the 14 Pro's.
static const CGFloat IBSensorScale = 0.75;
static CGFloat IBBareWidth = 125; // of the island, as iOS lays it out

static CGSize (*IBOriginalSensorRegionSize)(id self, SEL _cmd);

static CGSize IBSensorRegionSize(id self, SEL _cmd) {
    CGSize size = IBOriginalSensorRegionSize(self, _cmd);
    size.width = round(size.width * IBSensorScale);
    IBBareWidth = size.width;
    return size;
}

#pragma mark Publishing where it is

static NSHashTable<UIView *> *IBContainers;
static int IBPublishToken = NOTIFY_TOKEN_INVALID;
static uint64_t IBSettled = IBLevelIdle; // the level and place apps were told
static uint64_t IBSeen = IBLevelIdle;    // and those now
static uint64_t IBSent = IBLevelIdle;
static NSUInteger IBChanges = 0;
static uint64_t IBPulled = 0;  // how far a finger has pulled the island, packed
static BOOL IBStretched = NO;  // drawn bigger for a press
static NSUInteger IBLooks = 0;
static BOOL IBUpdatePending = NO;

static void IBSend(void) {
    uint64_t state = IBSettled | IBPulled;
    if (state == IBSent) {
        return;
    }
    BOOL pullOnly = ((state ^ IBSent) & ~IBPullMask) == 0;
    IBSent = state;
    notify_set_state(IBPublishToken, state);
    notify_post(IBNotification);
    if (!pullOnly) {
        CGRect island = IBUnpackIsland(state);
        os_log(IBLog(), "island level = %llu, split = %d, x = %.0f to %.0f", state & IBLevelMask,
               (state & IBSplitFlag) != 0, CGRectGetMinX(island), CGRectGetMaxX(island));
    }
}

static void IBSettle(uint64_t state) {
    IBSettled = state;
    IBSend();
}

// Apps are told at once when the island starts showing something, splits or
// opens, so the items move with it. Anything else only once it has stayed put,
// so that swiping it or its morphing does not shake them.
static void IBIslandIs(uint64_t state) {
    if (state == IBSeen) {
        return;
    }
    IBSeen = state;
    NSUInteger change = ++IBChanges;
    uint64_t level = state & IBLevelMask, settled = IBSettled & IBLevelMask;
    if (level > settled || (level == settled && (state & ~IBSettled & IBSplitFlag) != 0)) {
        IBSettle(state);
    } else if (state != IBSettled) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IBSettleTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (change == IBChanges) {
                IBSettle(IBSeen);
            }
        });
    }
}

static BOOL IBIsShown(UIView *view) {
    for (; view != nil; view = view.superview) {
        if (view.hidden || view.alpha < 0.01) {
            return NO;
        }
    }
    return YES;
}

static BOOL IBIsOpenSize(CGSize size) {
    return size.width >= IBOpenMinWidth || (size.width >= IBExpandedMinWidth && size.height >= IBExpandedMinHeight);
}

static IBLevel IBContainerLevel(UIView *container) {
    CGSize size = container.bounds.size;
    if (container.window == nil || size.height > IBMaxHeight || !IBIsShown(container)) {
        return IBLevelIdle;
    }
    if (IBIsOpenSize(size)) {
        return IBLevelOpen;
    }
    return size.width >= IBBareWidth + 20 ? IBLevelCompact : IBLevelIdle;
}

// Where the closed island is on screen, with every part of it, such as the
// circle that splits off for a second activity, which *split tells of.
static CGRect IBIslandPlace(BOOL *split) {
    CGRect place = CGRectNull;
    NSMutableArray<NSValue *> *parts = [NSMutableArray array];
    *split = NO;
    for (UIView *container in IBContainers.allObjects) {
        CGSize size = container.bounds.size;
        if (container.window == nil || size.width < 20 || size.height < 20 || size.height > IBClosedMaxHeight ||
            IBIsOpenSize(size) || !IBIsShown(container)) {
            continue;
        }
        id<UICoordinateSpace> screen = container.window.screen.coordinateSpace;
        CGRect part = [container convertRect:container.bounds toCoordinateSpace:screen];
        for (NSValue *other in parts) {
            // Side by side, not one over the other as while they morph.
            CGRect there = other.CGRectValue;
            if (CGRectGetMinX(part) > CGRectGetMaxX(there) || CGRectGetMinX(there) > CGRectGetMaxX(part)) {
                *split = YES;
            }
        }
        [parts addObject:[NSValue valueWithCGRect:part]];
        place = CGRectUnion(place, part);
    }
    return CGRectIsNull(place) || CGRectGetWidth(place) > IBClosedMaxWidth ? CGRectZero : place;
}

// The closed island at a point of its window, with room for a fingertip. The
// open island is left alone: its buttons are not the island's press.
static UIView *IBIslandAt(UIWindow *window, CGPoint point) {
    UIView *shown = nil;
    UIView *hidden = nil;
    for (UIView *container in IBContainers.allObjects) {
        CGSize size = container.bounds.size;
        if (container.window != window || size.width <= 0 || size.height <= 0 || size.height > IBMaxHeight) {
            continue;
        }
        BOOL open = IBIsOpenSize(size);
        CGRect area = open ? container.bounds : CGRectInset(container.bounds, -8, -6);
        if (!CGRectContainsPoint(area, [window convertPoint:point toView:container])) {
            continue;
        }
        if (!IBIsShown(container)) {
            hidden = open ? hidden : container;
        } else if (open) {
            return nil;
        } else {
            shown = container;
        }
    }
    return shown ?: hidden;
}

#pragma mark - The bounce on pressing the island

// Tune the feel here.
static const CGFloat IBStretchWidth = 11; // points the island grows by
static const CGFloat IBStretchHeight = 4.5;
static const CGFloat IBStiffness = 420;
static const CGFloat IBPressDamping = 22;
static const CGFloat IBReleaseDamping = 14; // lower bounces more
static const NSTimeInterval IBShortestPress = 0.12; // so a quick tap shows
static const CGFloat IBPullSlack = 3;               // moves shorter than this don't pull
static const CGFloat IBPullEase = 0.8;              // how readily the island gives to a pull
static const CGFloat IBFarEdge = 0.3;               // share of a sideways pull its far edge moves
static const CGFloat IBDownGrow = 0.6;              // share of a pull down it grows taller by
static const CGFloat IBDownWiden = 0.8;             // and wider, so what it shows keeps its shape
static const NSTimeInterval IBPullDuration = 0.08;  // to catch up with the finger

static UIWindow *IBPressedWindow;
static CGRect IBPressedRect; // the island, in its window's layer
static CFTimeInterval IBPressBegan;
static NSUInteger IBPressCount;

static void IBSpring(CALayer *layer, CATransform3D transform, CGFloat damping) {
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    CALayer *current = layer.presentationLayer ?: layer;
    spring.fromValue = [NSValue valueWithCATransform3D:current.sublayerTransform];
    spring.toValue = [NSValue valueWithCATransform3D:transform];
    spring.stiffness = IBStiffness;
    spring.damping = damping;
    spring.duration = spring.settlingDuration;
    [layer addAnimation:spring forKey:@"island14.press"];
    layer.sublayerTransform = transform;
}

// The island window drawn bigger about the island, and pulled after the finger:
// sideways, the edge pulled toward goes the whole way and the far one part of
// it; down, it grows a little, the top staying where it is.
static CATransform3D IBIslandTransform(CALayer *layer, CGRect island, CGFloat pullX, CGFloat pullY) {
    CGFloat width = CGRectGetWidth(island), height = CGRectGetHeight(island);
    CGFloat wider = fabs(pullX) * (1 - IBFarEdge) + pullY * IBDownWiden, taller = pullY * IBDownGrow;
    CGFloat sx = 1 + MIN(IBStretchWidth / width, 0.1) + wider / width;
    CGFloat sy = 1 + MIN(IBStretchHeight / height, 0.12) + taller / height;
    // A sublayerTransform scales about the anchor point; move it back so the
    // island's center stays put, then over and down with the pull.
    CGRect bounds = layer.bounds;
    CGFloat anchorX = CGRectGetMinX(bounds) + layer.anchorPoint.x * CGRectGetWidth(bounds);
    CGFloat anchorY = CGRectGetMinY(bounds) + layer.anchorPoint.y * CGRectGetHeight(bounds);
    return CATransform3DConcat(
        CATransform3DMakeScale(sx, sy, 1),
        CATransform3DMakeTranslation((sx - 1) * (anchorX - CGRectGetMidX(island)) + pullX * (1 + IBFarEdge) / 2,
                                     (sy - 1) * (anchorY - CGRectGetMidY(island)) + taller / 2, 0));
}

static void IBPress(UIView *island) {
    static UIImpactFeedbackGenerator *haptic;
    if (haptic == nil) {
        haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    }
    [haptic impactOccurred];
    notify_post(IBPopNotification); // the status bar items pop

    // Stretch the whole island window around the island, so that everything
    // drawing it, fill and content alike, moves together.
    CALayer *layer = island.window.layer;
    IBPressedRect = [island.layer convertRect:island.layer.bounds toLayer:layer];
    IBPressedWindow = island.window;
    IBPressBegan = CACurrentMediaTime();
    IBPressCount++;
    IBStretched = YES;
    IBPulled = 0;
    IBSend();
    IBSpring(layer, IBIslandTransform(layer, IBPressedRect, 0, 0), IBPressDamping);
}

// A rubber band: gives to the finger at first, then ever more reluctantly.
static CGFloat IBRubber(CGFloat distance, CGFloat most) {
    CGFloat over = MAX(fabs(distance) - IBPullSlack, 0);
    return copysign(most * (1 - 1 / (over * IBPullEase / most + 1)), distance);
}

// The pressed island follows the finger, and so do the status bars.
static void IBPull(CGFloat dx, CGFloat dy) {
    UIWindow *window = IBPressedWindow;
    if (window == nil) {
        return;
    }
    uint64_t pull = IBPackPull(IBRubber(dx, IBMostPullX), IBRubber(MAX(dy, 0), IBMostPullY));
    if (pull == IBPulled) {
        return;
    }
    IBPulled = pull;
    CALayer *layer = window.layer;
    CATransform3D transform = IBIslandTransform(layer, IBPressedRect, IBUnpackPullX(pull), IBUnpackPullY(pull));
    CABasicAnimation *follow = [CABasicAnimation animationWithKeyPath:@"sublayerTransform"];
    follow.fromValue = [NSValue valueWithCATransform3D:(layer.presentationLayer ?: layer).sublayerTransform];
    follow.toValue = [NSValue valueWithCATransform3D:transform];
    follow.duration = IBPullDuration;
    follow.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [layer addAnimation:follow forKey:@"island14.press"];
    layer.sublayerTransform = transform;
    IBSend();
}

static void IBUpdateIslandSoon(void);

static void IBRelease(void) {
    UIWindow *window = IBPressedWindow;
    if (window == nil) {
        return;
    }
    IBPressedWindow = nil;
    NSTimeInterval wait = IBPressBegan + IBShortestPress - CACurrentMediaTime();
    NSUInteger count = IBPressCount;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(MAX(wait, 0) * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        // Unless pressed again meanwhile.
        if (count == IBPressCount) {
            IBSpring(window.layer, CATransform3DIdentity, IBReleaseDamping);
            IBStretched = NO;
            IBPulled = 0;
            IBSend();
            IBUpdateIslandSoon();
        }
    });
}

// The observer watches the island window's touches without ever recognizing
// anything, so the island's own taps, long presses and swipes work as before.
// Its class is made at run time, on top of UIGestureRecognizer.
static __weak UITouch *IBTouch;
static CGPoint IBTouchStart;
static void (*IBOriginalTouchesMoved)(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event);
static void (*IBOriginalTouchesBegan)(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event);
static void (*IBOriginalTouchesEnded)(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event);
static void (*IBOriginalTouchesCancelled)(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event);
static void (*IBOriginalReset)(UIGestureRecognizer *self, SEL _cmd);

static BOOL IBNever(UIGestureRecognizer *self, SEL _cmd, UIGestureRecognizer *other) {
    return NO;
}

static void IBTouchesBegan(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    IBOriginalTouchesBegan(self, _cmd, touches, event);
    UIWindow *window = (UIWindow *)self.view;
    for (UITouch *touch in touches) {
        UIView *island = IBTouch == nil ? IBIslandAt(window, [touch locationInView:window]) : nil;
        if (island != nil) {
            IBTouch = touch;
            IBTouchStart = [touch locationInView:window];
            IBPress(island);
        }
    }
    if (IBTouch == nil) {
        self.state = UIGestureRecognizerStateFailed;
    }
}

// Dragging the pressed island pulls it.
static void IBTouchesMoved(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    IBOriginalTouchesMoved(self, _cmd, touches, event);
    UITouch *touch = IBTouch;
    if (touch != nil && [touches containsObject:touch]) {
        CGPoint point = [touch locationInView:self.view];
        IBPull(point.x - IBTouchStart.x, point.y - IBTouchStart.y);
    }
}

static void IBFinishTouches(UIGestureRecognizer *observer, NSSet<UITouch *> *touches) {
    UITouch *touch = IBTouch;
    if (touch != nil && [touches containsObject:touch]) {
        IBRelease();
        observer.state = UIGestureRecognizerStateFailed;
    }
}

static void IBTouchesEnded(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    IBOriginalTouchesEnded(self, _cmd, touches, event);
    IBFinishTouches(self, touches);
}

static void IBTouchesCancelled(UIGestureRecognizer *self, SEL _cmd, NSSet<UITouch *> *touches, UIEvent *event) {
    IBOriginalTouchesCancelled(self, _cmd, touches, event);
    IBFinishTouches(self, touches);
}

static void IBReset(UIGestureRecognizer *self, SEL _cmd) {
    IBOriginalReset(self, _cmd);
    IBTouch = nil;
    IBRelease();
}

static Class IBPressObserver(void) {
    static Class observer;
    if (observer == Nil) {
        observer = objc_allocateClassPair(UIGestureRecognizer.class, "IBPressObserver", 0);
        if (observer == Nil) {
            return Nil;
        }
        objc_registerClassPair(observer);
        IBHook(observer, @selector(canPreventGestureRecognizer:), (IMP)IBNever, NULL);
        IBHook(observer, @selector(canBePreventedByGestureRecognizer:), (IMP)IBNever, NULL);
        IBHook(observer, @selector(touchesBegan:withEvent:), (IMP)IBTouchesBegan, (IMP *)&IBOriginalTouchesBegan);
        IBHook(observer, @selector(touchesMoved:withEvent:), (IMP)IBTouchesMoved, (IMP *)&IBOriginalTouchesMoved);
        IBHook(observer, @selector(touchesEnded:withEvent:), (IMP)IBTouchesEnded, (IMP *)&IBOriginalTouchesEnded);
        IBHook(observer, @selector(touchesCancelled:withEvent:), (IMP)IBTouchesCancelled,
               (IMP *)&IBOriginalTouchesCancelled);
        IBHook(observer, @selector(reset), (IMP)IBReset, (IMP *)&IBOriginalReset);
    }
    return observer;
}

static const char IBObserverKey;

static void IBWatchTouches(UIWindow *window) {
    // Only the island's own window: the bounce stretches all that it draws.
    if (![NSStringFromClass(window.class) containsString:@"SystemAperture"] ||
        objc_getAssociatedObject(window, &IBObserverKey) != nil) {
        return;
    }
    UIGestureRecognizer *observer = [[IBPressObserver() alloc] initWithTarget:nil action:NULL];
    if (observer == nil) {
        return;
    }
    observer.cancelsTouchesInView = NO;
    observer.delaysTouchesEnded = NO;
    [window addGestureRecognizer:observer];
    objc_setAssociatedObject(window, &IBObserverKey, observer, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    os_log(IBLog(), "watching touches on %{public}@", window);
}

static UIView *(*IBOriginalWindowHitTest)(UIWindow *self, SEL _cmd, CGPoint point, UIEvent *event);

// The empty island takes its own touches, as the real one does, rather than
// letting them through to the app under it.
static UIView *IBWindowHitTest(UIWindow *self, SEL _cmd, CGPoint point, UIEvent *event) {
    UIView *view = IBOriginalWindowHitTest(self, _cmd, point, event);
    if (view == nil) {
        UIView *island = IBIslandAt(self, point);
        if (island != nil && IBIsShown(island)) {
            return island;
        }
    }
    return view;
}

#pragma mark - Following the island

static void IBUpdateIsland(void) {
    IBLevel level = IBLevelIdle;
    for (UIView *container in IBContainers.allObjects) {
        level = MAX(level, IBContainerLevel(container));
    }
    BOOL opened = level == IBLevelOpen && (IBSeen & IBLevelMask) != IBLevelOpen;
    // A press stretches the island, so its place is read only untouched.
    uint64_t place = IBSeen & ~IBLevelMask;
    if (!IBStretched) {
        BOOL split = NO;
        place = IBPackIsland(IBIslandPlace(&split));
        place |= split ? IBSplitFlag : 0;
    }
    IBIslandIs(level | place);
    // A long press opened it; don't keep the big island stretched.
    if (opened) {
        IBRelease();
    }
    // The island can fade out without another resize, so look again while it
    // shows anything, sooner while open.
    NSUInteger look = ++IBLooks;
    if (level != IBLevelIdle) {
        NSTimeInterval wait = level == IBLevelOpen ? 0.25 : 1;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(wait * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            if (look == IBLooks) {
                IBUpdateIsland();
            }
        });
    }
}

// Once per turn of the run loop, after all the island's layout.
static void IBUpdateIslandSoon(void) {
    if (IBUpdatePending) {
        return;
    }
    IBUpdatePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        IBUpdatePending = NO;
        IBUpdateIsland();
    });
}

static void IBSawContainer(UIView *container) {
    // Only containers in a window count, which also means never taking a weak
    // reference to one that is deallocating.
    if (container.window != nil) {
        [IBContainers addObject:container];
        IBWatchTouches(container.window);
    }
    IBUpdateIslandSoon();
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
    IBHook(objc_getClass("SBUISystemApertureLayoutMetrics"), NSSelectorFromString(@"sensorRegionSize"),
           (IMP)IBSensorRegionSize, (IMP *)&IBOriginalSensorRegionSize);
    IBHook(container, @selector(layoutSubviews), (IMP)IBContainerLayout, (IMP *)&IBOriginalContainerLayout);
    IBHook(container, @selector(setBounds:), (IMP)IBContainerSetBounds, (IMP *)&IBOriginalContainerSetBounds);
    IBHook(container, @selector(setFrame:), (IMP)IBContainerSetFrame, (IMP *)&IBOriginalContainerSetFrame);
    IBHook(container, @selector(didMoveToWindow), (IMP)IBContainerDidMoveToWindow,
           (IMP *)&IBOriginalContainerDidMoveToWindow);
    IBHook(objc_getClass("SBSystemApertureWindow"), @selector(hitTest:withEvent:), (IMP)IBWindowHitTest,
           (IMP *)&IBOriginalWindowHitTest);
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
        IBStatusBars = [NSHashTable weakObjectsHashTable];
        IBInSpringBoard = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
        notify_register_dispatch(IBNotification, &IBListenToken, dispatch_get_main_queue(), ^(int token) {
            IBArrange(YES);
        });
        static int popToken;
        notify_register_dispatch(IBPopNotification, &popToken, dispatch_get_main_queue(), ^(int token) {
            for (UIView *bar in IBStatusBars.allObjects) {
                if (IBMayAnimate(bar)) {
                    IBPop(bar);
                }
            }
        });
        // An app loses its animations while away, offsets included.
        for (NSNotificationName name in @[UIApplicationWillEnterForegroundNotification, UIApplicationDidBecomeActiveNotification]) {
            [NSNotificationCenter.defaultCenter addObserverForName:name
                                                            object:nil
                                                             queue:nil
                                                        usingBlock:^(NSNotification *note) {
                IBArrange(NO);
            }];
        }
        IBReadState();
        IBHookStatusBar(statusBar);

        if (IBInSpringBoard) {
            // Loaded only later otherwise; absent before iOS 17.
            dlopen("/System/Library/PrivateFrameworks/SystemStatusUI.framework/SystemStatusUI", RTLD_LAZY);
            IBHookStatusBar(objc_getClass("STUIStatusBar"));
            IBWatchIsland();
        }
    }
}
