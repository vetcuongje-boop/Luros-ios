// SPDX-License-Identifier: MIT
//
// Island14: gives a notched iPhone (iOS 16 to 18) a Dynamic Island that behaves
// more like a real one. The island itself is iOS's own, turned on the way
// VisibleIsland does it: by the package, with island14-gestalt (Gestalt.m).
// VisibleIsland may also be installed, to move or recolour the island.
//
//  - The island is as small as the iPhone 18 Pro's: the region iOS takes the
//    camera and sensors to be is narrowed, and everything compact hugs it.
//  - Pressing the island stretches it, with a tap of haptics, and the status
//    bar items pop: bigger for a moment, then back. Letting go springs it back.
//  - Pulling the pressed island left, right or down stretches it after the
//    finger, and the items lean with it: the side pulled toward goes the whole
//    way and softens, the other follows a third and stays sharp; pulled down,
//    both spread and soften.
//  - While the island shows an activity, the items step aside a little, more
//    once a second one splits it, bumped and softened on the way.
//  - The items keep clear of the island however it is drawn: showing an
//    activity or an alert, such as ring/silent, pressed or pulled, along with
//    what iOS stretches of it under a finger. They move out of its way, squeeze
//    together and only then give way. While it is open they slide off the screen
//    and blur away.
//  - While Control Center is up they stay as they were, so that it can morph the
//    status bar as it does on its own, and its copy of the bar matches theirs.
//  - Recording the screen shows in the island alone: the status bar's red
//    pill is gone, as on a real island. Opening the island no longer pauses
//    the recording, and the island goes once the video is saved.
//
// SpringBoard watches the island and publishes its level, place, press and pull
// as the state of a Darwin notification. Every app, SpringBoard included,
// animates its own status bars from that: _UIStatusBar in apps, and
// STUIStatusBar in SpringBoard since iOS 17. Only the Objective-C runtime is
// used, so nothing links Substrate.
//
// What Settings changes about the island is in Extras.m, the rainbow ring and
// its demo in Rainbow.m, and the camera and mic dot in Dot.m.
#import "Extras.h"
#import "Keys.h"
#import "Recorders.h"
#import <UIKit/UIKit.h>
#import <QuartzCore/QuartzCore.h>
#import <dlfcn.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>
#import <os/log.h>
#import <sys/utsname.h>

@interface _UIStatusBar : UIView
@property (nonatomic, retain) UIView *foregroundView;
@property (nonatomic) long long mode; // 1 for Control Center's expanded bar
@end

@interface SBControlCenterController : NSObject
+ (instancetype)sharedInstanceIfExists;
+ (instancetype)sharedInstance;
- (UIViewController *)viewController;
- (BOOL)isPresentedOrDismissing;
- (BOOL)isPresented;
- (BOOL)isVisible;
@end

// Of Control Center's view controller: 0 while it is away.
@interface UIViewController (IBControlCenter)
- (unsigned long long)presentationState;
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

os_log_t IBLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("com.vetcuongje.island14", "tweak");
    });
    return log;
}

void IBHook(Class cls, SEL selector, IMP replacement, IMP *original) {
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
// island is split in two, one while it is pressed, how far a finger has pulled
// it across (7 bits) and down (5 bits), in half points, then the closed
// island's left, right, top and bottom edges on screen, as it is drawn, in
// points, 11 bits each, and flags for icons that are not to dodge it, or not to
// blur away under it.
static const uint64_t IBLevelMask = 3;
static const uint64_t IBSplitFlag = 1 << 2;
static const uint64_t IBPressedFlag = 1 << 3;
static const unsigned IBPullXShift = 4, IBPullYShift = 11;
static const unsigned IBLeftShift = 16, IBRightShift = 27, IBTopShift = 38, IBBottomShift = 49;
static const uint64_t IBStayFlag = 1ULL << 60;
static const uint64_t IBSharpFlag = 1ULL << 61;

static uint64_t IBPackPull(CGFloat x, CGFloat y) {
    long across = lround(MIN(MAX(x, -31.5), 31.5) * 2), down = lround(MIN(MAX(y, 0), 15.5) * 2);
    return (uint64_t)(across & 0x7F) << IBPullXShift | (uint64_t)(down & 0x1F) << IBPullYShift;
}

static CGFloat IBUnpackPullX(uint64_t state) {
    long across = (state >> IBPullXShift) & 0x7F;
    return (across < 64 ? across : across - 128) / 2.0;
}

static CGFloat IBUnpackPullY(uint64_t state) {
    return ((state >> IBPullYShift) & 0x1F) / 2.0;
}

static uint64_t IBPackEdge(CGFloat edge, unsigned shift) {
    return (uint64_t)MIN(MAX(edge, 0), 0x7FF) << shift;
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
    CGFloat left = (state >> IBLeftShift) & 0x7FF, right = (state >> IBRightShift) & 0x7FF;
    CGFloat top = (state >> IBTopShift) & 0x7FF, bottom = (state >> IBBottomShift) & 0x7FF;
    return right > left ? CGRectMake(left, top, right - left, bottom - top) : CGRectZero;
}

// Tune the look here.
static const CGFloat IBPushOne = 4;        // points both sides step aside for an activity
static const CGFloat IBPushSplit = 7;      // and while a second one splits the island
static const CGFloat IBKick = 4;           // further for a moment as it appears
static const CGFloat IBSplitKick = 8;      // and as it splits, clear of the circle popping out
static const CGFloat IBPast = 4;           // while open, how far past the screen's sides they go
static const CGFloat IBMostPullX = 18;     // the island gives at most this much to a pull
static const CGFloat IBMostPullY = 9;
static const CGFloat IBPullFollow = 0.35;  // share of a sideways pull the far side follows
static const CGFloat IBPullSpread = 0.7;   // share of a pull down both sides give way by
static const CGFloat IBPullBlur = 2.5;     // how soft the icons get, pulled all the way
static const CGFloat IBPullEdge = 5;       // pulled, or to keep clear, items go this close to the sides
static const CGFloat IBPopScale = 1.18;    // how big they pop as the island is pressed
static const CGFloat IBPopKick = 2;        // and how far out
static const CGFloat IBWidestHalf = 210;   // the closed island never reaches further from the middle
static const CGFloat IBGap = 8;            // kept between the island and an icon
static const CGFloat IBCover = 0;          // an icon still covered by more than this gives way,
static const CGFloat IBBlurCover = 0;      // or this, when those under the island blur away
static const CGFloat IBLeftInset = 8;     // icons come no closer to the screen's sides,
static const CGFloat IBRightInset = 8;    // which leaves the battery the same room as the clock needs
static const CGFloat IBWidestItem = 120;   // anything wider is a backdrop, not an icon
static const CGFloat IBSqueeze = 0.4;      // share of a gap between icons to give up,
static const CGFloat IBPullSqueeze = 0.6;  // and more while pulled, so that none has to go
static const CGFloat IBGoneScale = 0.5;    // an icon with no room shrinks to this
static const CGFloat IBGoneBlur = 8;
static const NSTimeInterval IBGoneDuration = 0.22;
static const NSTimeInterval IBBackDuration = 0.38;
static const CGFloat IBMoveStiffness = 300;
static const CGFloat IBMoveDamping = 23;   // lower bounces more
static const CGFloat IBFollowStiffness = 700; // after a finger
static const CGFloat IBFollowDamping = 50;
static const CGFloat IBBackStiffness = 320;   // springing back once let go
static const CGFloat IBBackDamping = 18;
static const CGFloat IBMotionBlur = 3.5;     // how soft an icon gets on the move,
static const CGFloat IBMotionScale = 0.90; // how small
static const CGFloat IBMotionFade = 0.22;  // and how much of it fades
static const NSTimeInterval IBMotionDuration = 0.45;
static const CGFloat IBMotionLeast = 1.5;  // shorter moves, as on a press, stay sharp
static const CGFloat IBBlurRadius = 10;    // of the whole bar, while open
static const NSTimeInterval IBDuration = 0.4;
static const NSTimeInterval IBPlaceTime = 0.03; // for UIKit to place new items

static NSString *const IBFilterName = @"island14";
static NSString *const IBRadiusPath = @"filters.island14.inputRadius";
static const char IBHiddenKey;

static BOOL IBInSpringBoard = NO;
static NSHashTable<UIView *> *IBStatusBars;
static int IBListenToken = NOTIFY_TOKEN_INVALID;
static IBLevel IBCurrent = IBLevelIdle;
static BOOL IBSplit = NO;
static BOOL IBPressed = NO;
static BOOL IBStay = NO, IBSharp = NO;   // icons not to dodge, or not to blur away
static CGFloat IBPullX = 0, IBPullY = 0; // how far the island is pulled
static CGRect IBIsland; // on screen; empty if unknown

static void IBReadState(void) {
    uint64_t state = IBLevelIdle;
    if (IBListenToken == NOTIFY_TOKEN_INVALID || notify_get_state(IBListenToken, &state) != NOTIFY_STATUS_OK) {
        state = IBLevelIdle;
    }
    IBCurrent = state & IBLevelMask;
    IBSplit = (state & IBSplitFlag) != 0;
    IBPressed = (state & IBPressedFlag) != 0;
    IBStay = (state & IBStayFlag) != 0;
    IBSharp = (state & IBSharpFlag) != 0;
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
static const char IBPullBlurKey;
static NSString *const IBPullBlurAnimation = @"island14.pull.blur";

typedef NS_ENUM(NSInteger, IBStyle) {
    IBSettling,  // laid out anew
    IBBumping,   // pushed as an activity appears
    IBSplitting, // pushed as a second one splits the island
    IBFollowing, // after a finger pulling the island
    IBReleasing, // springing back once let go
};

// A filtered layer renders offscreen, so drop ours once nothing blurs it.
static void IBDropFilter(CALayer *layer) {
    if (IBRadius(layer) == 0 && [layer animationForKey:IBBlurAnimation] == nil &&
        [layer animationForKey:IBSoftBlurAnimation] == nil && [layer animationForKey:IBPullBlurAnimation] == nil) {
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
// arrives; let go of a pull, it blurs on from how soft it was. Asked to stay
// sharp, it only shrinks and dims.
static void IBSoften(UIView *view, BOOL sharp, CGFloat from) {
    CALayer *layer = view.layer;
    if ([objc_getAssociatedObject(view, &IBGoneKey) boolValue] || (!sharp && !IBAddFilter(layer))) {
        return;
    }
    NSNumber *scale = [layer valueForKeyPath:@"transform.scale"];
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        IBDropFilter(layer);
    }];
    if (!sharp) {
        IBPulse(layer, IBSoftBlurAnimation, IBRadiusPath, @[@(from), @(MAX(IBMotionBlur, from)), @(IBRadius(layer))], NO);
    }
    IBPulse(layer, IBSoftScaleAnimation, @"transform.scale",
            @[scale, @(scale.doubleValue * IBMotionScale), scale], NO);
    IBPulse(layer, IBSoftFadeAnimation, @"opacity", @[@0, @(-IBMotionFade), @0], YES);
    [CATransaction commit];
}

// How soft a finger's pull makes the icons of a side: the one pulled toward
// softens, the other only as the pull is mostly downward.
static CGFloat IBPullRadius(BOOL onLeft) {
    CGFloat across = fabs(IBPullX) / IBMostPullX, down = IBPullY / IBMostPullY;
    BOOL toward = onLeft ? IBPullX <= 0 : IBPullX >= 0;
    return (toward ? MAX(across, down) : MAX(down - 2 * across, 0)) * IBPullBlur;
}

// Softens an icon that much. It follows the finger in steps as small as its
// own, so without animating, and sharpens once let go.
static void IBSetPullBlur(UIView *view, CGFloat radius, BOOL animated) {
    CGFloat last = [objc_getAssociatedObject(view, &IBPullBlurKey) doubleValue];
    CALayer *layer = view.layer;
    if (radius == last || !IBAddFilter(layer)) {
        return;
    }
    objc_setAssociatedObject(view, &IBPullBlurKey, @(radius), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    id shown = [(layer.presentationLayer ?: layer) valueForKeyPath:IBRadiusPath];
    [layer removeAnimationForKey:IBPullBlurAnimation];
    [layer setValue:@(radius) forKeyPath:IBRadiusPath];
    if (radius > 0) {
        [layer removeAnimationForKey:IBSoftBlurAnimation]; // would show over it
        return;
    }
    if (animated) {
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            IBDropFilter(layer);
        }];
        IBTween(layer, IBPullBlurAnimation, IBRadiusPath, shown, @0, IBDuration, NO);
        [CATransaction commit];
    } else {
        IBDropFilter(layer);
    }
}

static BOOL IBLetGo = NO; // of a pull, as the bars spring back

// Keeps a view offset sideways from wherever UIKit lays it out, with a constant
// additive animation, and gets it there with springs that add the difference on
// top. Nothing reads where the layer is now, so no relayout can fling it. blur
// is how soft a pull had it.
static void IBMove(UIView *view, CGFloat offset, BOOL animated, IBStyle style, CGFloat blur) {
    CALayer *layer = view.layer;
    NSNumber *last = objc_getAssociatedObject(view, &IBOffsetKey);
    // A view UIKit has only just added goes straight to its place.
    animated = animated && last != nil;
    BOOL held = [layer animationForKey:IBOffsetAnimation] != nil;
    CGFloat old = held ? last.doubleValue : 0;
    // Springs on their way are dropped only for a new place to go straight to:
    // they add up to it, so keeping them keeps the motion unbroken.
    if (!animated && offset != old) {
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
        BOOL bumped = style == IBBumping || style == IBSplitting;
        BOOL far = bumped || fabs(offset - last.doubleValue) > IBMotionLeast;
        if (far && style != IBFollowing && IBCurrent != IBLevelOpen) {
            // The side a pull leaves sharp stays so, also as it springs back.
            BOOL pulled = style == IBReleasing ? IBLetGo : IBPullX != 0 || IBPullY != 0;
            IBSoften(view, pulled && blur == 0 && IBRadius(layer) == 0, blur);
        }
        if (style == IBBumping) {
            IBPulse(layer, IBKickAnimation, @"position.x", @[@0, @(copysign(IBKick, offset - old)), @0], YES);
        }
    }
    // The circle pops out past its place, so clear it by kicking outwards, even
    // should the icon stay where it is.
    if (animated && style == IBSplitting && offset != 0) {
        IBPulse(layer, IBKickAnimation, @"position.x", @[@0, @(copysign(IBSplitKick, offset)), @0], YES);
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
        CGFloat radius = IBRadius(layer);
        [CATransaction begin];
        [CATransaction setCompletionBlock:^{
            IBDropFilter(layer);
        }];
        IBTween(layer, IBBlurAnimation, IBRadiusPath, @(gone ? radius : IBGoneBlur), @(gone ? IBGoneBlur : radius),
                duration, NO);
        [CATransaction commit];
    }
}

// Moves, softens and hides every view under the bar as asked, so that none stays
// out of place once no longer asked. Nothing is brought back or hidden if gone
// is nil.
static void IBApply(UIView *view, NSMapTable<UIView *, NSNumber *> *offsets, NSMapTable<UIView *, NSNumber *> *blurs,
                    NSSet<UIView *> *gone, BOOL animated, IBStyle style) {
    for (UIView *subview in view.subviews) {
        CGFloat was = [objc_getAssociatedObject(subview, &IBPullBlurKey) doubleValue];
        // While pressed the blur just follows; before IBMove, whose own blur is
        // to show over this one.
        IBSetPullBlur(subview, [[blurs objectForKey:subview] doubleValue], animated && !IBPressed);
        IBMove(subview, [[offsets objectForKey:subview] doubleValue], animated, style, was);
        if (gone != nil) {
            IBSetGone(subview, [gone containsObject:subview], animated);
        }
        IBApply(subview, offsets, blurs, gone, animated, style);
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

// How far under the island an icon may stay.
static CGFloat IBMostCover(void) {
    return IBSharp ? IBCover : IBBlurCover;
}

// The signal, Wi-Fi and small indicators may give way; the battery stays.
static BOOL IBMayGo(UIView *icon) {
    NSString *name = NSStringFromClass(icon.class);
    return [name containsString:@"Signal"] || [name containsString:@"StringView"] || [name containsString:@"ImageView"];
}

// How much of the gap between an icon and the next one in can be squeezed out.
static CGFloat IBSpare(UIView *outer, UIView *inner, UIView *statusBar) {
    CGFloat gap = CGRectGetMinX(IBFrameIn(outer, statusBar)) - CGRectGetMaxX(IBFrameIn(inner, statusBar));
    return MAX(gap, 0) * (IBPullX != 0 || IBPullY != 0 ? IBPullSqueeze : IBSqueeze);
}

// How far a side moves out from the middle: a little for an activity, a bit more
// once a second one splits the island, as a pull leans it (in, if negative), and
// at least as far as it needs so as not to meet the island.
static CGFloat IBStepAside(CGFloat need, CGFloat lean) {
    CGFloat push = IBCurrent == IBLevelCompact ? (IBSplit ? IBPushSplit : IBPushOne) : 0;
    return MAX(need, push + lean);
}

// The clock, left of the middle, only moves over.
static void IBLayOutLeft(NSArray<UIView *> *icons, UIView *statusBar, CGRect island, CGFloat lean, CGFloat side,
                         NSMapTable<UIView *, NSNumber *> *offsets, NSMutableSet<UIView *> *gone) {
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
    CGFloat need = inner == -CGFLOAT_MAX ? -CGFLOAT_MAX : inner + IBGap - CGRectGetMinX(island);
    CGFloat shift = IBStepAside(need, lean);
    // Each stops short of the side on its own, so that one already there, such
    // as the way back to the last app, does not hold the clock still. When the
    // island reaches far over, the clock slides right up to the screen edge so
    // it is never covered, just as on the 14 Pro.
    for (UIView *icon in icons) {
        CGRect frame = IBFrameIn(icon, statusBar);
        CGFloat from = CGRectGetMinX(frame) - side;
        CGFloat needHere = MAX(need, CGRectGetMaxX(frame) + IBGap - CGRectGetMinX(island));
        CGFloat least = needHere > from - IBLeftInset ? IBPullEdge : IBLeftInset;
        CGFloat moved = MIN(MAX(shift, needHere), MAX(from - least, 0));
        [offsets setObject:@(-moved) forKey:icon];
        if (IBSameRow(island, frame) && CGRectGetMaxX(frame) - moved > CGRectGetMinX(island) + IBMostCover()) {
            [gone addObject:icon];
        }
    }
}

// The icons right of the middle step aside, squeeze their gaps, and only then
// do the signal and Wi-Fi give way, as on the 14 Pro. Even the battery does if
// the island would still cover it, as a wide alert can.
static void IBLayOutRight(NSArray<UIView *> *icons, UIView *statusBar, CGRect island, CGFloat lean, CGFloat side,
                          NSMapTable<UIView *, NSNumber *> *offsets, NSMutableSet<UIView *> *gone) {
    if (icons.count == 0) {
        return;
    }
    // From the screen's side inwards.
    NSArray<UIView *> *sorted = [icons sortedArrayUsingComparator:^NSComparisonResult(UIView *a, UIView *b) {
        return [@(CGRectGetMaxX(IBFrameIn(b, statusBar))) compare:@(CGRectGetMaxX(IBFrameIn(a, statusBar)))];
    }];
    CGFloat edge = CGRectGetMaxX(IBFrameIn(sorted.firstObject, statusBar));
    // To keep clear of the island they go closer to the side than usual.
    CGFloat tight = MAX(side - IBPullEdge - edge, 0);
    CGFloat room = IBPullX != 0 || IBPullY != 0 ? tight : MAX(side - IBRightInset - edge, 0);
    NSMutableArray<UIView *> *row = [NSMutableArray array];
    for (UIView *icon in sorted) {
        if (IBSameRow(island, IBFrameIn(icon, statusBar))) {
            [row addObject:icon];
        }
    }

    // As many as fit, giving up from the innermost.
    NSUInteger count = row.count;
    CGFloat need = -CGFLOAT_MAX, squeeze = 0;
    while (count > 0) {
        squeeze = 0;
        for (NSUInteger i = 1; i < count; i++) {
            squeeze += IBSpare(row[i - 1], row[i], statusBar);
        }
        need = CGRectGetMaxX(island) + IBGap - CGRectGetMinX(IBFrameIn(row[count - 1], statusBar));
        BOOL covered = need > tight + squeeze + IBMostCover();
        if (need <= tight + squeeze || (!covered && (count == 1 || !IBMayGo(row[count - 1])))) {
            break;
        }
        [gone addObject:row[--count]];
        need = -CGFLOAT_MAX;
        squeeze = 0;
    }
    CGFloat shift = MIN(IBStepAside(need, lean), MAX(room, tight));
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

// Control Center lays its expanded bar out below the island, its own way.
static BOOL IBIsExpandedBar(UIView *statusBar) {
    return [statusBar respondsToSelector:@selector(mode)] && ((_UIStatusBar *)statusBar).mode == 1;
}

// Control Center morphs a copy of the status bar's right end into its header: a
// bar of its own, narrower than the screen and starting part of the way along.
static BOOL IBIsControlCenterCopy(UIView *statusBar) {
    for (UIView *view = statusBar.superview; view != nil; view = view.superview) {
        if ([NSStringFromClass(view.class) hasPrefix:@"CCUIStatusBar"]) {
            return YES;
        }
    }
    return NO;
}

// Where the bar's left side is on screen, however it is zoomed or slid for now.
// Ordinary bars span the screen. Control Center's copy is lined up by its
// battery, which it draws just where theirs is.
static CGFloat IBOrigin(UIView *statusBar, NSArray<UIView *> *icons, CGFloat screen) {
    static CGFloat batteryEnd = 0; // on an ordinary bar
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    for (UIView *icon in icons) {
        if ([NSStringFromClass(icon.class) containsString:@"Battery"]) {
            CGFloat end = CGRectGetMaxX(IBFrameIn(icon, statusBar));
            if (IBIsControlCenterCopy(statusBar)) {
                if (batteryEnd > 0) {
                    return batteryEnd - end;
                }
            } else if (statusBar.window != nil && width < 500 && fabs(width - screen) < 1) {
                batteryEnd = end;
            }
            break;
        }
    }
    return (screen - width) / 2;
}

// Those still under the island, offsets and all, blur away.
static void IBHideCovered(NSArray<UIView *> *icons, UIView *statusBar, CGRect island,
                          NSMapTable<UIView *, NSNumber *> *offsets, NSMutableSet<UIView *> *gone) {
    for (UIView *icon in icons) {
        CGRect frame = CGRectOffset(IBFrameIn(icon, statusBar), [[offsets objectForKey:icon] doubleValue], 0);
        if (!CGRectIsEmpty(island) && IBSameRow(island, frame) &&
            CGRectGetMaxX(frame) > CGRectGetMinX(island) + IBMostCover() &&
            CGRectGetMinX(frame) < CGRectGetMaxX(island) - IBMostCover()) {
            [gone addObject:icon];
        }
    }
}

// Aside as far as the closed island and a finger ask, off the screen while it
// is open, and back where UIKit put them otherwise. Asked not to dodge, they
// stay where they are.
static void IBSpread(UIView *statusBar, BOOL animated, IBStyle style) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    if (content == nil || width <= 0 || IBIsExpandedBar(statusBar)) {
        return;
    }
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    IBCollectIcons(content, icons);
    CGFloat screen = statusBar.window != nil ? CGRectGetWidth(statusBar.window.screen.bounds) : width;
    CGFloat origin = IBOrigin(statusBar, icons, screen);
    CGFloat leftSide = -origin, rightSide = screen - origin; // of the screen, in the bar
    NSMutableArray<UIView *> *left = [NSMutableArray array];
    NSMutableArray<UIView *> *right = [NSMutableArray array];
    for (UIView *icon in icons) {
        [(CGRectGetMidX(IBFrameIn(icon, statusBar)) + origin < screen / 2 ? left : right) addObject:icon];
    }
    NSMapTable<UIView *, NSNumber *> *blurs = [NSMapTable strongToStrongObjectsMapTable];
    CGFloat leftBlur = IBStay ? 0 : IBPullRadius(YES), rightBlur = IBStay ? 0 : IBPullRadius(NO);
    for (UIView *icon in left) {
        [blurs setObject:@(leftBlur) forKey:icon];
    }
    for (UIView *icon in right) {
        [blurs setObject:@(rightBlur) forKey:icon];
    }

    NSMapTable<UIView *, NSNumber *> *offsets = [NSMapTable strongToStrongObjectsMapTable];
    NSMutableSet<UIView *> *gone = [NSMutableSet set];
    if (IBCurrent == IBLevelOpen) {
        // As it opens over the bar, each side slides off its edge of the screen
        // together, as beside a real island. Not in landscape.
        if (screen < 500 && !IBStay) {
            CGFloat leftOut = 0, rightOut = 0;
            for (UIView *icon in left) {
                leftOut = MAX(leftOut, CGRectGetMaxX(IBFrameIn(icon, statusBar)) - leftSide);
            }
            for (UIView *icon in right) {
                rightOut = MAX(rightOut, rightSide - CGRectGetMinX(IBFrameIn(icon, statusBar)));
            }
            for (UIView *icon in left) {
                [offsets setObject:@(-leftOut - IBPast) forKey:icon];
            }
            for (UIView *icon in right) {
                [offsets setObject:@(rightOut + IBPast) forKey:icon];
            }
        }
        gone = nil; // hidden ones stay hidden as the bar fades
    } else if ((IBCurrent == IBLevelCompact || IBPressed) && screen < 500) { // not in landscape
        CGRect island = CGRectZero;
        if (statusBar.window != nil && !CGRectIsEmpty(IBIsland)) {
            // Placed by the screen's middle and top, so that a bar being zoomed
            // or slid, as apps switch or into Control Center, is not misjudged.
            CGFloat minX = MAX(CGRectGetMinX(IBIsland), 0);
            CGFloat maxX = MIN(CGRectGetMaxX(IBIsland), screen);
            if (maxX > minX) {
                island = CGRectMake(minX - origin, CGRectGetMinY(IBIsland), maxX - minX, CGRectGetHeight(IBIsland));
            }
        }
        if (!IBStay) {
            // A pull leans each side out from the middle, or in if negative.
            CGFloat spread = IBPullY * IBPullSpread;
            CGFloat leanLeft = spread - (IBPullX < 0 ? IBPullX : IBPullX * IBPullFollow);
            CGFloat leanRight = spread + (IBPullX > 0 ? IBPullX : IBPullX * IBPullFollow);
            IBLayOutLeft(left, statusBar, island, leanLeft, leftSide, offsets, gone);
            IBLayOutRight(right, statusBar, island, leanRight, rightSide, offsets, gone);
        }
        if (!IBSharp) {
            IBHideCovered(icons, statusBar, island, offsets, gone);
        }
    }
    IBApply(content, offsets, blurs, gone, animated, style);
}

// Bars on screen animate, also while apps are being switched; those in the
// background just move.
static BOOL IBMayAnimate(UIView *statusBar) {
    return statusBar.window != nil &&
        (IBInSpringBoard || UIApplication.sharedApplication.applicationState != UIApplicationStateBackground);
}

// Items come and go with the data, so lay out again once UIKit has placed them.
// Its layout is never forced: that would cut short the animations it has in
// hand, such as Control Center's morph of the status bar.
static void IBSpreadSoon(UIView *statusBar, BOOL animated) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IBPlaceTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        IBSpread(statusBar, animated && IBMayAnimate(statusBar), IBSettling);
    });
}

// Puts every bar the way the island now is.
// While iOS springs the island open, closed or split, follow its drawn shape
// every frame so the clock, signal, Wi-Fi and battery never lag behind it and
// get covered. Called from the container hooks and left running briefly after
// the last change.
static void IBFollowStep(CADisplayLink *link);
static CGRect IBIslandPlace(BOOL *split, CGFloat *widest);
static CADisplayLink *IBDodgeLink;
static CFTimeInterval IBFollowingUntil = 0;

@interface IBDodgeFollower : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation IBDodgeFollower
- (void)step:(CADisplayLink *)link {
    IBFollowStep(link);
}
@end

static void IBFollowStep(CADisplayLink *link) {
    if (CACurrentMediaTime() > IBFollowingUntil) {
        [link invalidate];
        IBDodgeLink = nil;
        return;
    }
    BOOL split = NO;
    IBIsland = IBIslandPlace(&split, NULL);
    IBSplit = split;
    for (UIView *bar in IBStatusBars.allObjects) {
        if (IBMayAnimate(bar)) {
            IBSpread(bar, YES, IBFollowing);
        }
    }
}

static void IBFollowDodge(void) {
    if (IBNewFeaturesOff() || !IBSettingBool(kIBStateAnim)) {
        return;
    }
    IBFollowingUntil = CACurrentMediaTime() + 0.7;
    if (IBDodgeLink != nil) {
        return;
    }
    static IBDodgeFollower *follower;
    follower = follower ?: [[IBDodgeFollower alloc] init];
    IBDodgeLink = [CADisplayLink displayLinkWithTarget:follower selector:@selector(step:)];
    [IBDodgeLink addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

static void IBArrange(BOOL mayAnimate) {
    IBLevel level = IBCurrent;
    BOOL split = IBSplit, pressed = IBPressed, pulled = IBPullX != 0 || IBPullY != 0;
    IBReadState();
    IBStyle style = IBSettling;
    if (IBCurrent != IBLevelOpen && IBPressed) {
        style = IBFollowing;
    } else if (IBCurrent != IBLevelOpen && pressed) {
        style = IBReleasing;
        IBLetGo = pulled;
    } else if (IBCurrent == IBLevelCompact && IBSplit && !split) {
        style = IBSplitting;
    } else if (IBCurrent == IBLevelCompact && level == IBLevelIdle) {
        style = IBBumping;
    }
    for (UIView *bar in IBStatusBars.allObjects) {
        BOOL animated = mayAnimate && IBMayAnimate(bar);
        IBSetHidden(bar, IBCurrent == IBLevelOpen && !IBIsExpandedBar(bar), animated);
        IBSpread(bar, animated, style);
    }
}

// As the island is pressed the items pop, bigger for a moment and nudged out,
// then settle back.
static void IBPop(UIView *statusBar) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    if (content == nil || width >= 500 || IBIsHidden(content) || IBIsExpandedBar(statusBar)) {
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

// Control Center lays its status bar out as it brings in its copies: place their
// icons again each time, so the morph starts where the status bar left off.
static void IBSpreadWithin(UIView *view) {
    for (UIView *subview in view.subviews) {
        if ([IBStatusBars containsObject:subview]) {
            IBSpread(subview, NO, IBSettling);
        } else {
            IBSpreadWithin(subview);
        }
    }
}

static void IBHookControlCenterBar(Class cls) {
    if (cls == Nil) {
        return;
    }
    SEL layout = @selector(layoutSubviews);
    IMP original = IBImplementation(cls, layout);
    IBHook(cls, layout, imp_implementationWithBlock(^(UIView *view) {
        ((void (*)(UIView *, SEL))original)(view, layout);
        IBSpreadWithin(view);
    }), NULL);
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
            IBSetHidden(bar, IBCurrent == IBLevelOpen && !IBIsExpandedBar(bar), NO);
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
    // Its items are first placed as it is laid out. Control Center's copies,
    // the clock's made anew each time, need their offsets before they show.
    SEL layout = @selector(layoutSubviews);
    IMP originalLayout = IBImplementation(cls, layout);
    IBHook(cls, layout, imp_implementationWithBlock(^(UIView *bar) {
        ((void (*)(UIView *, SEL))originalLayout)(bar, layout);
        if (IBInSpringBoard && bar.window != nil &&
            ([NSStringFromClass(bar.window.class) containsString:@"ControlCenter"] || IBIsControlCenterCopy(bar))) {
            IBSpread(bar, NO, IBSettling);
        }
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
static const CGFloat IBOpenMinWidth = 320;
static const CGFloat IBExpandedMinWidth = 230;
static const CGFloat IBExpandedMinHeight = 60;
static const CGFloat IBMaxHeight = 400; // taller is a full-screen container
static const CGFloat IBClosedMaxHeight = 75;
static const CGFloat IBClosedMaxWidth = 420; // wider is not the island's shape
static const NSTimeInterval IBSettleTime = 0.25;
static const CGFloat IBGrowth = 2;              // growing by more is followed at once
static const NSTimeInterval IBLongestHold = 20; // for Control Center

#pragma mark A smaller island, as on the iPhone 18 Pro

// iOS draws the bare island over the region it takes the camera and sensors to
// be, and everything compact wraps around that. The iPhone 18 Pro's region is
// narrower than the 14 Pro's, about four fifths of it by estimate: the default in
// Settings.
static CGFloat IBBareWidth = 125; // of the island, as iOS lays it out

static CGSize (*IBOriginalSensorRegionSize)(id self, SEL _cmd);

static CGSize IBSensorRegionSize(id self, SEL _cmd) {
    CGSize size = IBOriginalSensorRegionSize(self, _cmd);
    size.width = round(size.width * IBWidthScale());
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
static uint64_t IBPulled = 0;     // how far a finger has pulled the island, packed
static uint64_t IBPressState = 0; // while pressed: the flag, pull and drawn place
static BOOL IBStretched = NO;     // drawn bigger for a press
static NSUInteger IBLooks = 0;
static BOOL IBUpdatePending = NO;
static CFTimeInterval IBHeldSince = 0, IBHeldSeen = 0; // this visit of Control Center
static BOOL IBWaiting = NO;                            // to look again once it has gone

static void IBSend(void) {
    uint64_t state = IBPressState != 0 ? (IBSettled & (IBLevelMask | IBSplitFlag | IBStayFlag | IBSharpFlag)) | IBPressState
                                       : IBSettled;
    if (state == IBSent) {
        return;
    }
    IBSent = state;
    notify_set_state(IBPublishToken, state);
    notify_post(IBNotification);
    if (IBPressState == 0) {
        CGRect island = IBUnpackIsland(state);
        os_log(IBLog(), "island level = %llu, split = %d, x = %.0f to %.0f", state & IBLevelMask,
               (state & IBSplitFlag) != 0, CGRectGetMinX(island), CGRectGetMaxX(island));
    }
}

// Whether Control Center is on screen, or on its way there or back.
static BOOL IBControlCenterIsUp(void) {
    Class cls = objc_getClass("SBControlCenterController");
    SBControlCenterController *center = nil;
    if ([cls respondsToSelector:@selector(sharedInstanceIfExists)]) {
        center = [cls sharedInstanceIfExists];
    } else if ([cls respondsToSelector:@selector(sharedInstance)]) {
        center = [cls sharedInstance];
    }
    if ([center respondsToSelector:@selector(isVisible)] && ![center isVisible]) {
        return NO;
    }
    UIViewController *controller = [center respondsToSelector:@selector(viewController)] ? [center viewController] : nil;
    if ([controller respondsToSelector:@selector(presentationState)]) {
        return [controller presentationState] != 0;
    }
    if ([center respondsToSelector:@selector(isPresentedOrDismissing)]) {
        return [center isPresentedOrDismissing];
    }
    return [center respondsToSelector:@selector(isPresented)] && [center isPresented];
}

// Control Center draws the island bare and morphs the status bar into its own,
// so while it is up the bars stay as they were.
static BOOL IBHeld(void) {
    if (!IBControlCenterIsUp()) {
        return NO;
    }
    // While held it is looked at again and again, so a gap means a new visit.
    CFTimeInterval now = CACurrentMediaTime();
    if (now - IBHeldSeen > 1) {
        IBHeldSince = now;
    }
    IBHeldSeen = now;
    return now - IBHeldSince < IBLongestHold;
}

static void IBSettle(uint64_t state) {
    // Not while the bars are faded out for an open island: they come back.
    if ((IBSettled & IBLevelMask) != IBLevelOpen && IBHeld()) {
        if (!IBWaiting) {
            IBWaiting = YES;
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IBSettleTime * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
                IBWaiting = NO;
                IBSettle(IBSeen);
            });
        }
        return;
    }
    IBSettled = state;
    IBSend();
}

// Whether the closed island now reaches further out than the bars were told.
static BOOL IBGrew(uint64_t state, uint64_t settled) {
    CGRect now = IBUnpackIsland(state), then = IBUnpackIsland(settled);
    return !CGRectIsEmpty(now) && (CGRectGetMinX(now) < CGRectGetMinX(then) - IBGrowth ||
                                   CGRectGetMaxX(now) > CGRectGetMaxX(then) + IBGrowth);
}

// Apps are told at once when the island starts showing something, grows,
// splits or opens, so the items move with it. Anything else only once it has
// stayed put, so that swiping it or its morphing does not shake them.
static void IBIslandIs(uint64_t state) {
    if (state == IBSeen) {
        return;
    }
    IBSeen = state;
    NSUInteger change = ++IBChanges;
    uint64_t level = state & IBLevelMask, settled = IBSettled & IBLevelMask;
    BOOL wider = (state & ~IBSettled & IBSplitFlag) != 0 || (level == IBLevelCompact && IBGrew(state, IBSettled));
    if (level > settled || (level == settled && wider)) {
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

// Our width/scale/offset transform, applied to the island's rect on screen.
static CGRect IBScalePlace(CGRect rect) {
    CGFloat scale = IBIslandScale();
    CGPoint shift = IBIslandShift();
    if (IBNewFeaturesOff() || IBIsLandscape() || (scale == 1 && shift.x == 0 && shift.y == 0)) {
        return rect;
    }
    CGFloat w = CGRectGetWidth(rect) * scale, h = CGRectGetHeight(rect) * scale;
    return CGRectMake(CGRectGetMidX(rect) - w / 2 + shift.x, CGRectGetMinY(rect) + shift.y, w, h);
}

// Where the island is really drawn on screen, with every part of it (including
// the circle splitting off and wide states such as charging, silent or music),
// and *split tells of two side by side parts. iOS moves the black fill into
// views behind the container, so container.bounds is not the shape you see:
// IBIslandBodyRect finds the black body itself, and IBScalePlace adds our own
// size and position settings to it.
static CGRect IBIslandPlace(BOOL *split, CGFloat *widest) {
    CGRect place = CGRectNull;
    NSMutableArray<NSValue *> *parts = [NSMutableArray array];
    *split = NO;
    for (UIView *container in IBContainers.allObjects) {
        CGSize size = container.bounds.size;
        if (container.window == nil || size.width < 20 || size.height < 20 ||
            size.height > IBMaxHeight || !IBIsShown(container)) {
            continue;
        }
        id<UICoordinateSpace> screen = container.window.screen.coordinateSpace;
        CGRect part = IBScalePlace([container convertRect:IBIslandBodyRect(container)
                                          toCoordinateSpace:screen]);
        for (NSValue *other in parts) {
            // Side by side, not one over the other as while they morph.
            CGRect there = other.CGRectValue;
            if (CGRectGetMinX(part) > CGRectGetMaxX(there) || CGRectGetMinX(there) > CGRectGetMaxX(part)) {
                *split = YES;
            }
        }
        [parts addObject:[NSValue valueWithCGRect:part]];
        place = CGRectUnion(place, part);
        if (widest != NULL) {
            *widest = MAX(*widest, CGRectGetWidth(part));
        }
    }
    return CGRectIsNull(place) ? CGRectZero : place;
}

NSArray<UIView *> *IBIslandContainers(void) {
    return IBContainers.allObjects;
}

CGFloat IBIslandBareWidth(void) {
    return IBBareWidth;
}

BOOL IBIslandHasContent(void) {
    for (UIView *container in IBContainers.allObjects) {
        if (IBContainerLevel(container) != IBLevelIdle) {
            return YES;
        }
    }
    return NO;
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
static CGRect IBPressedRect; // all of the island, in its window's layer
static CGFloat IBPressedMain; // the width of its widest part
static CGRect IBPressPlace;  // all of it on screen, the press's stretch aside
static CFTimeInterval IBPressBegan;
static NSUInteger IBPressCount;
static UITouch *IBTouch; // the finger pressing the island
static NSTimeInterval IBTouchTime;
static CGPoint IBTouchStart;

// What the island window draws right now.
static CATransform3D IBShownTransform(CALayer *layer) {
    return ((CALayer *)layer.presentationLayer ?: layer).sublayerTransform;
}

static void IBSpring(CALayer *layer, CATransform3D from, CATransform3D transform, CGFloat damping) {
    CASpringAnimation *spring = [CASpringAnimation animationWithKeyPath:@"sublayerTransform"];
    spring.fromValue = [NSValue valueWithCATransform3D:from];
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
    CGFloat sx = 1 + MIN(IBStretchWidth / IBPressedMain, 0.1) + wider / width;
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

// The island's parts as they are right now, the press's stretch aside: dragged,
// iOS stretches them itself, and grows the circle beside it too.
static CGRect IBPartsNow(void) {
    CALayer *layer = IBPressedWindow.layer;
    CATransform3D stretch = layer.sublayerTransform;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    layer.sublayerTransform = CATransform3DIdentity;
    BOOL split = NO;
    CGRect place = IBIslandPlace(&split, NULL);
    layer.sublayerTransform = stretch;
    [CATransaction commit];
    return place;
}

// Tells the bars where the pressed island is drawn, so they keep clear of it.
static void IBSendPress(CATransform3D transform) {
    UIWindow *window = IBPressedWindow;
    CGRect now = IBPartsNow();
    if (!CGRectIsEmpty(now)) {
        IBPressPlace = now;
    }
    CALayer *layer = window.layer;
    CGRect bounds = layer.bounds;
    CGFloat anchorX = CGRectGetMinX(bounds) + layer.anchorPoint.x * CGRectGetWidth(bounds);
    CGFloat anchorY = CGRectGetMinY(bounds) + layer.anchorPoint.y * CGRectGetHeight(bounds);
    id<UICoordinateSpace> screen = window.screen.coordinateSpace;
    CGRect rect = [window convertRect:IBPressPlace fromCoordinateSpace:screen];
    rect = CGRectOffset(rect, -anchorX, -anchorY);
    rect = CGRectApplyAffineTransform(rect, CATransform3DGetAffineTransform(transform));
    rect = CGRectOffset(rect, anchorX, anchorY);
    IBPressState = IBPressedFlag | IBPulled | IBPackIsland([window convertRect:rect toCoordinateSpace:screen]);
    IBSend();
}

static void IBRelease(void);

// Held, the island is looked at frame by frame, and the bars told of any change.
static void IBFollowPress(NSUInteger press) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(NSEC_PER_SEC / 60)), dispatch_get_main_queue(), ^{
        if (press == IBPressCount && IBPressedWindow != nil) {
            IBSendPress(IBPressedWindow.layer.sublayerTransform);
            IBFollowPress(press);
        }
    });
}

// Should a lift go unseen, the island is not left stretched.
static void IBWatchPress(NSUInteger press) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (press != IBPressCount || IBPressedWindow == nil) {
            return;
        }
        if (IBTouch == nil || IBTouch.phase == UITouchPhaseEnded || IBTouch.phase == UITouchPhaseCancelled) {
            IBTouch = nil;
            IBRelease();
        } else {
            IBWatchPress(press);
        }
    });
}

static void IBPress(UIView *island) {
    static UIImpactFeedbackGenerator *haptic;
    if (haptic == nil) {
        haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
    }
    if (IBSettingBool(kIBHaptic)) {
        [haptic impactOccurred];
    }
    if (!IBSettingBool(kIBBounce)) {
        return;
    }
    notify_post(IBPopNotification); // the status bar items pop

    // Stretch the whole island window around the island, so that everything
    // drawing it, fill and content alike, moves together.
    UIWindow *window = island.window;
    CALayer *layer = window.layer;
    CATransform3D shown = IBShownTransform(layer);
    CATransform3D base = IBBaseTransform(layer);
    layer.sublayerTransform = CATransform3DIdentity; // to measure the island at rest
    CGRect pressed = [island.layer convertRect:island.layer.bounds toLayer:layer];
    id<UICoordinateSpace> screen = window.screen.coordinateSpace;
    CGRect there = [window convertRect:pressed toCoordinateSpace:screen];
    BOOL split = NO;
    IBPressedMain = CGRectGetWidth(pressed);
    CGRect place = IBIslandPlace(&split, &IBPressedMain);
    IBPressPlace = CGRectIsEmpty(place) ? there : CGRectUnion(place, there);
    // Across, all of it swells as one about its middle, by as much as its widest
    // part would, however small the part pressed.
    CGRect whole = CGRectMake(CGRectGetMinX(IBPressPlace), CGRectGetMinY(there), CGRectGetWidth(IBPressPlace),
                              CGRectGetHeight(there));
    IBPressedRect = [window convertRect:whole fromCoordinateSpace:screen];
    IBPressedWindow = window;
    IBPressBegan = CACurrentMediaTime();
    IBPressCount++;
    IBStretched = YES;
    IBPulled = 0;
    CATransform3D transform = CATransform3DConcat(IBIslandTransform(layer, IBPressedRect, 0, 0), base);
    IBSendPress(transform);
    // Swell afresh every time: from rest if a swell still shows.
    IBSpring(layer, shown.m11 < (base.m11 + transform.m11) / 2 ? shown : base, transform, IBPressDamping);
    IBWatchPress(IBPressCount);
    IBFollowPress(IBPressCount);
}

// For the demo: presses the closed island as a tap would, no finger to lift.
void IBDemoSwell(void) {
    if (IBTouch != nil || IBPressedWindow != nil) {
        return;
    }
    UIView *chosen = nil;
    for (UIView *container in IBContainers.allObjects) {
        CGSize size = container.bounds.size;
        if (container.window != IBIslandWindow() || size.width < 20 || size.height < 20 ||
            size.height > IBClosedMaxHeight || IBIsOpenSize(size)) {
            continue;
        }
        if (chosen == nil || (IBIsShown(container) && !IBIsShown(chosen))) {
            chosen = container;
        }
    }
    if (chosen == nil || !IBIsShown(chosen)) { // while empty, the curtain draws it
        chosen = IBIslandCurtain() ?: chosen;
    }
    if (chosen != nil) {
        IBPress(chosen); // IBWatchPress lets go of it
    }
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
    CATransform3D transform = CATransform3DConcat(
        IBIslandTransform(layer, IBPressedRect, IBUnpackPullX(pull), IBUnpackPullY(pull)), IBBaseTransform(layer));
    CABasicAnimation *follow = [CABasicAnimation animationWithKeyPath:@"sublayerTransform"];
    follow.fromValue = [NSValue valueWithCATransform3D:IBShownTransform(layer)];
    follow.toValue = [NSValue valueWithCATransform3D:transform];
    follow.duration = IBPullDuration;
    follow.timingFunction = [CAMediaTimingFunction functionWithName:kCAMediaTimingFunctionEaseOut];
    [layer addAnimation:follow forKey:@"island14.press"];
    layer.sublayerTransform = transform;
    IBSendPress(transform);
}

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
            IBSpring(window.layer, IBShownTransform(window.layer), IBBaseTransform(window.layer), IBReleaseDamping);
            IBStretched = NO;
            IBPulled = 0;
            IBPressState = 0;
            IBSend();
            IBUpdateIslandSoon();
        }
    });
}

// The island window's touches are watched as they reach it, in sendEvent:, which
// no gesture recognizer can hold back, so every press is seen, and its end.
static void IBSawTouches(UIWindow *window, UIEvent *event) {
    for (UITouch *touch in [event touchesForWindow:window]) {
        if (touch.phase == UITouchPhaseBegan) {
            BOOL second = IBTouch != nil && IBTouch != touch && [event.allTouches containsObject:IBTouch];
            if (second || (touch == IBTouch && touch.timestamp == IBTouchTime)) {
                continue;
            }
            CGPoint point = [touch locationInView:window];
            UIView *island = IBIslandAt(window, point);
            if (island != nil) {
                IBTouch = touch;
                IBTouchTime = touch.timestamp;
                IBTouchStart = point;
                IBPress(island);
            }
        } else if (touch == IBTouch) {
            if (touch.phase == UITouchPhaseMoved) { // dragging the pressed island pulls it
                CGPoint point = [touch locationInView:window];
                IBPull(point.x - IBTouchStart.x, point.y - IBTouchStart.y);
            } else if (touch.phase == UITouchPhaseEnded || touch.phase == UITouchPhaseCancelled) {
                IBTouch = nil;
                IBRelease();
            }
        }
    }
}

static void IBWatchTouches(UIWindow *window) {
    static NSMutableSet *watched;
    if (watched == nil) {
        watched = [NSMutableSet set];
    }
    Class cls = window.class;
    // Only the island's own window: the bounce stretches all that it draws.
    if (![NSStringFromClass(cls) containsString:@"SystemAperture"] || [watched containsObject:cls]) {
        return;
    }
    [watched addObject:cls];
    SEL send = @selector(sendEvent:);
    IMP original = IBImplementation(cls, send);
    IBHook(cls, send, imp_implementationWithBlock(^(UIWindow *aperture, UIEvent *event) {
        if (event.type == UIEventTypeTouches) {
            IBSawTouches(aperture, event);
        }
        ((void (*)(UIWindow *, SEL, UIEvent *))original)(aperture, send, event);
    }), NULL);
    os_log(IBLog(), "watching touches on %{public}@", cls);
}

static UIView *(*IBOriginalWindowHitTest)(UIWindow *self, SEL _cmd, CGPoint point, UIEvent *event);

// The empty island takes its own touches, as the real one does, rather than
// letting them through to the app under it.
static UIView *IBWindowHitTest(UIWindow *self, SEL _cmd, CGPoint point, UIEvent *event) {
    // Hidden, it is not there to touch.
    if (IBIslandIsHidden()) {
        return nil;
    }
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
    uint64_t place = IBSeen & ~(IBLevelMask | IBStayFlag | IBSharpFlag);
    if (!IBStretched) {
        BOOL split = NO;
        place = IBPackIsland(IBIslandPlace(&split, NULL));
        place |= split ? IBSplitFlag : 0;
    }
    IBCheckHidden();
    IBRainbowSoon(); // shapes may have come or gone
    // Icons not to dodge still blur away under it, unless that is off too.
    uint64_t flags = (IBSettingBool(kIBIcons) ? 0 : IBStayFlag) |
                     (IBSettingBool(kIBBlur) && !IBNewFeaturesOff() ? 0 : IBSharpFlag);
    BOOL elsewhere = IBIslandIsHidden() || IBSettingBool(kIBBelowNotch);
    uint64_t told = elsewhere                             ? IBLevelIdle
                    : flags == (IBStayFlag | IBSharpFlag) ? IBLevelIdle | flags
                                                          : level | place | flags;
    IBIslandIs(told);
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
void IBUpdateIslandSoon(void) {
    if (IBUpdatePending) {
        return;
    }
    IBUpdatePending = YES;
    dispatch_async(dispatch_get_main_queue(), ^{
        IBUpdatePending = NO;
        IBUpdateIsland();
    });
}

BOOL IBIslandPressed(void) {
    return IBStretched;
}

void IBRepublish(void) {
    IBSent = UINT64_MAX;
    IBSend();
    IBUpdateIslandSoon();
}

#pragma mark The island's content coming into focus

static const CGFloat IBFocusBlur = 10;
static const NSTimeInterval IBFocusDuration = 0.38;
static const CGFloat IBFocusChange = 6;  // a shape changing by less is the same
static NSString *const IBFocusAnimation = @"island14.focus";
static NSString *const IBFocusScaleAnimation = @"island14.focusScale";
static NSString *const IBFocusFadeAnimation = @"island14.focusFade";
static const char IBFocusSizeKey;
static void IBFocusContent(UIView *container, BOOL changed);
static CFTimeInterval IBFocusAt = 0;
static CFTimeInterval IBStateAnimAt = 0;
static NSString *IBLastState = nil;

// Every real iOS island state goes here: charging, silent, mic, screen
// recording saved, Siri, and now playing / Live Activities (YouTube, Spotify)
// when an app is swiped away into the island. Content comes into focus and the
// status icons follow the island's real shape, with no vibration on dodge.
void IBStateChanged(UIView *container, NSString *reason) {
    if (IBNewFeaturesOff() || !IBSettingBool(kIBStateAnim)) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    if (now - IBStateAnimAt < 0.12) {
        return;
    }
    IBStateAnimAt = now;
    if (reason != nil) {
        IBLastState = reason;
    }
    if (container == nil) {
        container = IBContainers.allObjects.firstObject;
    }
    if (container != nil) {
        IBFocusContent(container, YES);
    }
    IBUpdateIslandSoon();
    IBFollowDodge();
}

// As the island takes another shape, or other content, what it shows comes into
// focus, as on the 14 Pro. The blur is over iOS's own fading and scaling.
static void IBFocusContent(UIView *container, BOOL changed) {
    CFTimeInterval now = CACurrentMediaTime();
    if (now - IBFocusAt < 0.15) {
        return;
    }
    IBFocusAt = now;
    CGSize size = container.bounds.size;
    NSValue *last = objc_getAssociatedObject(container, &IBFocusSizeKey);
    if (!changed && last != nil && fabs(size.width - last.CGSizeValue.width) < IBFocusChange &&
        fabs(size.height - last.CGSizeValue.height) < IBFocusChange) {
        return;
    }
    objc_setAssociatedObject(container, &IBFocusSizeKey, [NSValue valueWithCGSize:size],
                             OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    // Not the bare island, nor a full screen.
    BOOL content = size.width >= IBBareWidth + 8 || size.height >= 30;
    if (container.window == nil || !content || size.height > IBMaxHeight || !IBSettingBool(kIBBlur) ||
        IBNewFeaturesOff()) {
        return;
    }
    CALayer *layer = IBIslandContent(container).layer;
    if (layer == nil || !IBAddFilter(layer)) {
        return;
    }
    [CATransaction begin];
    [CATransaction setCompletionBlock:^{
        if ([layer animationForKey:IBFocusAnimation] == nil) {
            IBRemoveFilter(layer);
        }
    }];
    IBTween(layer, IBFocusAnimation, IBRadiusPath, @(IBFocusBlur), @0, IBFocusDuration, NO);
    IBTween(layer, IBFocusFadeAnimation, @"opacity", @0.5, @1, 0.26, NO);
    CGFloat base = [[layer valueForKeyPath:@"transform.scale"] doubleValue];
    if (base < 0.01) {
        base = 1;
    }
    CASpringAnimation *pop = [CASpringAnimation animationWithKeyPath:@"transform.scale"];
    pop.fromValue = @(base * 0.92);
    pop.toValue = @(base);
    pop.stiffness = 280;
    pop.damping = 18;
    pop.duration = pop.settlingDuration;
    [layer addAnimation:pop forKey:IBFocusScaleAnimation];
    [CATransaction commit];
}

// iOS hands a shape its content, which may come with no change of size.
static void (*IBOriginalSetElement)(UIView *self, SEL _cmd, id controller);
static void IBSetElement(UIView *self, SEL _cmd, id controller) {
    SEL get = NSSelectorFromString(@"elementViewController");
    id before = [self respondsToSelector:get] ? ((id (*)(id, SEL))objc_msgSend)(self, get) : nil;
    IBOriginalSetElement(self, _cmd, controller);
    if (controller != nil && controller != before) {
        IBFocusContent(self, YES);
    }
    if (controller != before) {
        IBStateChanged(self, @"đổi hoạt động");
    }
}

#pragma mark Following the containers

// A shape can still be fading in as it is first looked at, so look once more.
static void IBLookAgainSoon(void) {
    static BOOL waiting;
    if (!waiting) {
        waiting = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.6 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            waiting = NO;
            IBUpdateIsland();
        });
    }
}

static void IBSawContainer(UIView *container) {
    // Only containers in a window count, which also means never taking a weak
    // reference to one that is deallocating.
    if (container.window != nil) {
        [IBContainers addObject:container];
        IBWatchTouches(container.window);
        IBContainerAppeared(container);
        IBFocusContent(container, NO);
    }
    IBUpdateIslandSoon();
    IBFollowDodge();
    IBLookAgainSoon();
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
    IBFollowDodge();
    IBStateChanged(self, @"đổi dạng island");
}

static void IBContainerSetFrame(UIView *self, SEL _cmd, CGRect frame) {
    IBOriginalContainerSetFrame(self, _cmd, frame);
    IBSawContainer(self);
    IBStateChanged(self, @"đổi dạng island");
}

static void IBContainerDidMoveToWindow(UIView *self, SEL _cmd) {
    IBOriginalContainerDidMoveToWindow(self, _cmd);
    IBSawContainer(self);
}

// A shape may be faded or shown with no layout, and what is beside the island
// has to follow that too.
static void (*IBOriginalContainerSetAlpha)(UIView *self, SEL _cmd, CGFloat alpha);
static void IBContainerSetAlpha(UIView *self, SEL _cmd, CGFloat alpha) {
    IBOriginalContainerSetAlpha(self, _cmd, alpha);
    IBUpdateIslandSoon();
}

static void (*IBOriginalContainerSetHidden)(UIView *self, SEL _cmd, BOOL hidden);
static void IBContainerSetHidden(UIView *self, SEL _cmd, BOOL hidden) {
    IBOriginalContainerSetHidden(self, _cmd, hidden);
    IBUpdateIslandSoon();
}

// The corners can change with no layout to follow, so the rings take them on
// here too.
static void (*IBOriginalContainerSetRadius)(UIView *self, SEL _cmd, CGFloat radius);
static void IBContainerSetRadius(UIView *self, SEL _cmd, CGFloat radius) {
    IBOriginalContainerSetRadius(self, _cmd, radius);
    if (self.window != nil) {
        IBRainbowRefresh();
    }
}

// YouTube, Spotify and other apps hand their now playing / Live Activity to
// the island while its size may stay the same; animating on the element's own
// appearance and state means those transitions animate too.
static void (*IBOriginalElementAppear)(id self, SEL _cmd, BOOL animated);
static void IBElementAppear(id self, SEL _cmd, BOOL animated) {
    IBOriginalElementAppear(self, _cmd, animated);
    IBStateChanged(nil, @"hoạt động mới");
}

static void (*IBOriginalElementSet)(id self, SEL _cmd, id element);
static void IBElementSet(id self, SEL _cmd, id element) {
    IBOriginalElementSet(self, _cmd, element);
    if (element != nil) {
        IBStateChanged(nil, @"cập nhật hoạt động");
    }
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
    IBHook(container, @selector(setAlpha:), (IMP)IBContainerSetAlpha, (IMP *)&IBOriginalContainerSetAlpha);
    IBHook(container, @selector(setHidden:), (IMP)IBContainerSetHidden, (IMP *)&IBOriginalContainerSetHidden);
    IBTryHook("SBSystemApertureContainerView", "setIDCornerRadius:", "v:d", (IMP)IBContainerSetRadius,
              (IMP *)&IBOriginalContainerSetRadius);
    IBTryHook("SBSystemApertureContainerView", "setElementViewController:", "v:@", (IMP)IBSetElement,
              (IMP *)&IBOriginalSetElement);
    IBTryHook("SBSystemApertureElementViewController", "viewDidAppear:", "v:B", (IMP)IBElementAppear,
              (IMP *)&IBOriginalElementAppear);
    IBTryHook("SBSystemApertureElementViewController", "setElement:", "v:@", (IMP)IBElementSet,
              (IMP *)&IBOriginalElementSet);
    IBHook(objc_getClass("SBSystemApertureWindow"), @selector(hitTest:withEvent:), (IMP)IBWindowHitTest,
           (IMP *)&IBOriginalWindowHitTest);
}

#pragma mark - The recording island, in ReplayKitAngel

// ReplayKitAngel draws the screen recording's island. Opening it pauses the
// recording, and the island can stay behind after the video is saved.
@interface RPSessionProxy : NSObject
- (NSString *)currentSessionID; // nil once the island's activity has ended
- (void)finish;                 // ends it
@end

static NSString *IBRecordingSession(void) {
    RPSessionProxy *proxy = [[objc_getClass("RPSessionProxy") alloc] init];
    return [proxy currentSessionID];
}

// Ends a stopped recording's island after a while, unless iOS has ended it
// by then or a new recording has taken its place.
static void IBEndRecording(NSString *session, NSTimeInterval delay) {
    if (session.length == 0) {
        return;
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(delay * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if ([session isEqualToString:IBRecordingSession()]) {
            os_log(IBLog(), "ending the island left behind by a recording");
            [(RPSessionProxy *)[[objc_getClass("RPSessionProxy") alloc] init] finish];
        }
    });
}

// What the report says of ReplayKitAngel, which tells it by notify state.
typedef NS_OPTIONS(uint64_t, IBAngel) {
    IBAngelLoaded = 1 << 0,
    IBAngelManager = 1 << 1,
    IBAngelPause = 1 << 2,
    IBAngelResume = 1 << 3,
    IBAngelSaved = 1 << 4,
    IBAngelStopped = 1 << 5,
    IBAngelStop = 1 << 6,
};

static void IBTellSpringBoard(uint64_t angel) {
    static int token = NOTIFY_TOKEN_INVALID; // kept registered, to keep the state
    if (token != NOTIFY_TOKEN_INVALID || notify_register_check(IB_ANGEL_NOTIFICATION, &token) == NOTIFY_STATUS_OK) {
        notify_set_state(token, angel);
    }
}

static void IBHookRecording(void) {
    uint64_t found = IBAngelLoaded;
    Class angel = objc_getClass("RPAngelConnectionManager");
    if (angel == Nil) {
        os_log_error(IBLog(), "no RPAngelConnectionManager on this iOS");
        IBTellSpringBoard(found);
        return;
    }
    found |= IBAngelManager;
    NSDictionary *selectors = @{
        @"pauseCurrentSystemSession" : @(IBAngelPause),
        @"resumeCurrentSystemSession" : @(IBAngelResume),
        @"showSavedToPhotosBannerWithPhotosURL:identifier:sessionID:completionHandler:" : @(IBAngelSaved),
        @"stopRecordingCalled" : @(IBAngelStopped),
        @"stopCurrentSession" : @(IBAngelStop),
    };
    for (NSString *name in selectors) {
        if ([angel instancesRespondToSelector:NSSelectorFromString(name)]) {
            found |= [selectors[name] unsignedLongLongValue];
        }
    }
    IBTellSpringBoard(found);

    // Keep recording while the island is open, so it goes into the video.
    static BOOL kept; // a pause was kept from happening
    SEL pause = NSSelectorFromString(@"pauseCurrentSystemSession");
    IBHook(angel, pause, imp_implementationWithBlock(^(id manager) {
        os_log(IBLog(), "kept the recording running");
        kept = YES;
    }), NULL);
    SEL resume = NSSelectorFromString(@"resumeCurrentSystemSession");
    static IMP originalResume;
    IBHook(angel, resume, imp_implementationWithBlock(^(id manager) {
        if (kept) {
            kept = NO;
            return;
        }
        ((void (*)(id, SEL))originalResume)(manager, resume);
    }), &originalResume);

    // Saved: the island has nothing left to show.
    SEL saved = NSSelectorFromString(@"showSavedToPhotosBannerWithPhotosURL:identifier:sessionID:completionHandler:");
    static IMP originalSaved;
    IBHook(angel, saved, imp_implementationWithBlock(^(id manager, id url, id identifier, NSString *session, id done) {
        ((void (*)(id, SEL, id, id, id, id))originalSaved)(manager, saved, url, identifier, session, done);
        IBEndRecording(session, 10);
        IBStateChanged(nil, @"đã lưu");
    }), &originalSaved);
    // In case it is never told the video is saved, however it was stopped.
    SEL stop = NSSelectorFromString(@"stopCurrentSession");
    static IMP originalStop;
    IBHook(angel, stop, imp_implementationWithBlock(^(id manager) {
        NSString *session = IBRecordingSession();
        ((void (*)(id, SEL))originalStop)(manager, stop);
        IBEndRecording(session, 30);
    }), &originalStop);
    SEL stopped = NSSelectorFromString(@"stopRecordingCalled");
    static IMP originalStopped;
    IBHook(angel, stopped, imp_implementationWithBlock(^(id manager) {
        NSString *session = IBRecordingSession();
        ((void (*)(id, SEL))originalStopped)(manager, stopped);
        IBEndRecording(session, 30);
    }), &originalStopped);
}

#pragma mark - The recorders, in SpringBoard

static NSMutableString *IBRestarted; // for the report

static void IBRestartRecorders(void) {
    IBRestarted = [NSMutableString string];
    IBEndRecorders(^(const char *name, int pid, int error) {
        [IBRestarted appendFormat:@"%s %d%@; ", name, pid,
                                  error == 0 ? @"" : [NSString stringWithFormat:@" lỗi %d", error]];
    });
}

static NSString *IBAngelReport(void) {
    int token = NOTIFY_TOKEN_INVALID;
    uint64_t found = 0;
    if (notify_register_check(IB_ANGEL_NOTIFICATION, &token) == NOTIFY_STATUS_OK) {
        notify_get_state(token, &found);
        notify_cancel(token);
    }
    return found == 0 ? @"chưa chạy" : [NSString stringWithFormat:@"%#llx (đủ là 0x7f)", found];
}

#pragma mark - The report testers send

// The phone, and whether iOS takes it for one with an island, in a file that
// Filza can open.
static void IBWriteReport(void) {
    struct utsname name;
    uname(&name);
    long (*subtype)(void) = (long (*)(void))dlsym(RTLD_DEFAULT, "SBFEffectiveArtworkSubtype");
    NSMutableString *report = [NSMutableString stringWithFormat:@"Island14 %@, %s, iOS %@\n"
                                                  @"ArtworkDeviceSubType: %ld (2556: island đang bật)\n",
                                                  @IB_VERSION, name.machine,
                                                  NSProcessInfo.processInfo.operatingSystemVersionString,
                                                  subtype != NULL ? subtype() : 0];
    IBReportExtras(report);
    [report appendFormat:@"Hoạt ảnh trạng thái thật: %@, gần nhất: %@\n",
                         IBSettingBool(kIBStateAnim) ? @"bật" : @"tắt", IBLastState ?: @"chưa có"];
    [report appendFormat:@"ReplayKitAngel: %@; khởi động lại lúc mở: %@\n", IBAngelReport(),
                         IBRestarted.length > 0 ? IBRestarted : @"không có gì đang chạy"];
    [report writeToFile:@"/var/mobile/Documents/Island14.txt" atomically:YES encoding:NSUTF8StringEncoding error:NULL];
}

#pragma mark - Constructor

__attribute__((constructor)) static void IBInitialize(void) {
    @autoreleasepool {
        // App extensions have no status bar.
        if ([NSBundle.mainBundle.bundlePath hasSuffix:@".appex"]) {
            return;
        }
        if ([NSProcessInfo.processInfo.processName isEqualToString:@"ReplayKitAngel"]) {
            IBHookRecording();
        }
        Class statusBar = objc_getClass("_UIStatusBar");
        if (statusBar == Nil) {
            return;
        }
        IBStatusBars = [NSHashTable weakObjectsHashTable];
        IBInSpringBoard = [NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"];
        if (!IBInSpringBoard) {
            // Apps lay out as SpringBoard does.
            int gestures;
            uint64_t kept = 0;
            if (notify_register_check(IB_GESTURES_NOTIFICATION, &gestures) == NOTIFY_STATUS_OK) {
                notify_get_state(gestures, &kept);
                notify_cancel(gestures);
            }
            if (kept) {
                IBKeepGestures();
            }
        }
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
            dlopen("/System/Library/PrivateFrameworks/ControlCenterUI.framework/ControlCenterUI", RTLD_LAZY);
            IBHookControlCenterBar(objc_getClass("CCUIStatusBar"));
            IBStartExtras();
            IBWatchIsland();
            // Held so ReplayKitAngel's state outlives it, for the report.
            static int angelToken;
            notify_register_check(IB_ANGEL_NOTIFICATION, &angelToken);
            dispatch_async(dispatch_get_main_queue(), ^{
                IBRestartRecorders();
            });
            dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 5 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
                IBWriteReport();
            });
            // Settings asks for it again when copying it.
            static int reportToken;
            notify_register_dispatch(IB_REPORT_NOTIFICATION, &reportToken, dispatch_get_main_queue(), ^(int token) {
                IBWriteReport();
            });
        }
    }
}
