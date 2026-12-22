// SPDX-License-Identifier: MIT
//
// Island14: makes the Dynamic Island that VisibleIsland puts on a notched
// iPhone (iOS 16) behave more like an iPhone 14 Pro's.
//
//  - Pressing the island stretches it, with a tap of haptics, and letting go
//    springs it back.
//  - The clock and icons move apart to make room while the island is pressed
//    or busy (music, a timer), as far as its width needs, hiding what still
//    does not fit as the 14 Pro does, and leave the screen while it is open.
//  - The status bar blurs away while the island is open, and blurs briefly
//    when the island changes shape, as when leaving YouTube while it plays.
//
// SpringBoard watches the island and publishes its level and place as the state
// of a Darwin notification. Every app, SpringBoard included, animates its own
// status bars from that. Only the Objective-C runtime is used, so nothing
// links Substrate.
#import <UIKit/UIKit.h>
#import <UIKit/UIGestureRecognizerSubclass.h>
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <objc/runtime.h>
#import <os/log.h>

@interface _UIStatusBar : UIView
@property (nonatomic, retain) UIView *foregroundView;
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

// The notification's state is the level in its low byte, this flag while the
// island is touched, and then the closed island's left, right, top and bottom
// edges on screen, in points, 12 bits each.
static const uint64_t IBPressedFlag = 1 << 8;
static const unsigned IBLeftShift = 16, IBRightShift = 28, IBTopShift = 40, IBBottomShift = 52;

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
static const CGFloat IBPushBusy = 10;    // points the items make room by
static const CGFloat IBPushPressed = 18; // and while the island is pressed
static const CGFloat IBPressNudge = 6;   // at least this much more than before
static const CGFloat IBGap = 6;          // kept between the island and an icon
static const CGFloat IBEdgeMargin = 8;   // and between an icon and the screen
static const CGFloat IBSlideStiffness = 320;
static const CGFloat IBSlideDamping = 22; // lower bounces more
static const CGFloat IBBlurRadius = 10;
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
static BOOL IBPressed = NO;
static CGRect IBIsland; // on screen; empty if unknown

static void IBReadState(void) {
    uint64_t state = IBLevelIdle;
    if (IBListenToken == NOTIFY_TOKEN_INVALID || notify_get_state(IBListenToken, &state) != NOTIFY_STATUS_OK) {
        state = IBLevelIdle;
    }
    IBCurrent = state & (IBPressedFlag - 1);
    IBPressed = (state & IBPressedFlag) != 0;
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
    blur.duration = IBPulseDuration;
    fade.duration = IBPulseDuration;
    CAAnimationGroup *pulse = [CAAnimationGroup animation];
    pulse.animations = @[blur, fade];
    pulse.duration = IBPulseDuration;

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

#pragma mark Sliding the items apart

static const char IBOffsetKey;
static NSString *const IBSlideKey = @"island14.slide";

// The status bar's items: the views in its foreground, looking inside any
// container too wide to be an item.
static void IBCollectItems(UIView *view, CGFloat maxWidth, NSMutableArray<UIView *> *items) {
    for (UIView *subview in view.subviews) {
        if (CGRectGetWidth(subview.bounds) > maxWidth) {
            IBCollectItems(subview, maxWidth, items);
        } else if (!CGRectIsEmpty(subview.bounds)) {
            [items addObject:subview];
        }
    }
}

// Moves an item sideways with an additive animation, which adds to whatever
// position UIKit lays it out at and stays until slid back.
static void IBSlide(UIView *item, CGFloat offset, BOOL animated) {
    CALayer *layer = item.layer;
    BOOL sliding = [layer animationForKey:IBSlideKey] != nil;
    CGFloat current = sliding ? [objc_getAssociatedObject(item, &IBOffsetKey) doubleValue] : 0;
    if (offset == current) {
        return;
    }
    objc_setAssociatedObject(item, &IBOffsetKey, @(offset), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CGFloat from = offset;
    if (animated) {
        CALayer *shown = layer.presentationLayer;
        from = sliding && shown != nil ? shown.position.x - layer.position.x : current;
    } else if (offset == 0) {
        [layer removeAnimationForKey:IBSlideKey];
        return;
    }
    CASpringAnimation *slide = [CASpringAnimation animationWithKeyPath:@"position.x"];
    slide.additive = YES;
    slide.fromValue = @(from);
    slide.toValue = @(offset);
    slide.stiffness = IBSlideStiffness;
    slide.damping = IBSlideDamping;
    slide.duration = slide.settlingDuration;
    slide.fillMode = kCAFillModeBoth;
    slide.removedOnCompletion = offset == 0;
    [layer addAnimation:slide forKey:IBSlideKey];
}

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
        } else if (!plain || subview.layer.contents != nil || subview.layer.sublayers.count > 0) {
            [icons addObject:subview];
        }
    }
}

static const char IBFadedKey;
static NSString *const IBFadeKey = @"island14.fade";

// Fades an icon out of the island's way, or back in, leaving UIKit's own alpha.
static void IBFade(UIView *icon, BOOL faded, BOOL animated) {
    CALayer *layer = icon.layer;
    BOOL wasFaded = [objc_getAssociatedObject(icon, &IBFadedKey) boolValue] && [layer animationForKey:IBFadeKey] != nil;
    if (faded == wasFaded) {
        return;
    }
    objc_setAssociatedObject(icon, &IBFadedKey, @(faded), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    if (!faded && !animated) {
        [layer removeAnimationForKey:IBFadeKey];
        return;
    }
    float shown = (layer.presentationLayer ?: layer).opacity;
    CABasicAnimation *fade = [CABasicAnimation animationWithKeyPath:@"opacity"];
    fade.fromValue = @(faded && !animated ? 0 : shown);
    fade.toValue = @(faded ? 0 : layer.opacity);
    fade.duration = IBDuration;
    if (faded) {
        fade.fillMode = kCAFillModeBoth;
        fade.removedOnCompletion = NO;
    }
    [layer addAnimation:fade forKey:IBFadeKey];
}

// Every view under the bar, so that none stays faded once it fits again.
static void IBFadeOnly(UIView *view, NSSet<UIView *> *faded, BOOL animated) {
    for (UIView *subview in view.subviews) {
        IBFade(subview, [faded containsObject:subview], animated);
        IBFadeOnly(subview, faded, animated);
    }
}

// The signal, Wi-Fi and small indicators may give way; the battery stays.
static BOOL IBMayFade(UIView *icon) {
    NSString *name = NSStringFromClass(icon.class);
    return [name containsString:@"Signal"] || [name containsString:@"StringView"] || [name containsString:@"ImageView"];
}

static BOOL IBSameRow(CGRect a, CGRect b) {
    return CGRectGetMinY(a) < CGRectGetMaxY(b) && CGRectGetMaxY(a) > CGRectGetMinY(b);
}

// Items left of the middle move left and the rest right: clear of the island
// while it is busy, a little further while it is pressed, and off the screen
// while it is open.
static void IBSpread(UIView *statusBar, BOOL animated) {
    UIView *content = ((_UIStatusBar *)statusBar).foregroundView;
    CGFloat width = CGRectGetWidth(statusBar.bounds);
    if (content == nil || width <= 0) {
        return;
    }
    NSMutableArray<UIView *> *items = [NSMutableArray array];
    IBCollectItems(content, width / 2, items);
    if (IBCurrent == IBLevelOpen) {
        for (UIView *item in items) {
            CGRect frame = [item.superview convertRect:item.frame toView:statusBar];
            BOOL left = CGRectGetMidX(frame) < width / 2;
            IBSlide(item, left ? -CGRectGetMaxX(frame) - 8 : width - CGRectGetMinX(frame) + 8, animated);
        }
        return;
    }

    BOOL busy = IBCurrent == IBLevelCompact;
    CGRect island = CGRectZero;
    if (busy && statusBar.window != nil && !CGRectIsEmpty(IBIsland)) {
        island = [statusBar convertRect:IBIsland fromCoordinateSpace:statusBar.window.screen.coordinateSpace];
    }
    NSMutableArray<UIView *> *icons = [NSMutableArray array];
    IBCollectIcons(content, icons);
    CGRect leftIcons = CGRectNull, rightIcons = CGRectNull;
    for (UIView *icon in icons) {
        CGRect frame = [icon.superview convertRect:icon.frame toView:statusBar];
        if (CGRectGetMidX(frame) < width / 2) {
            leftIcons = CGRectUnion(leftIcons, frame);
        } else {
            rightIcons = CGRectUnion(rightIcons, frame);
        }
    }

    // Each side moves as far as the island needs, but stays on the screen.
    CGFloat leftPush = busy ? IBPushBusy : 0;
    CGFloat rightPush = leftPush;
    BOOL known = !CGRectIsEmpty(island);
    if (!CGRectIsNull(leftIcons)) {
        if (known && IBSameRow(island, leftIcons)) {
            leftPush = MAX(leftPush, CGRectGetMaxX(leftIcons) + IBGap - CGRectGetMinX(island));
        }
        leftPush = MIN(leftPush, MAX(CGRectGetMinX(leftIcons) - IBEdgeMargin, 0));
    }
    if (!CGRectIsNull(rightIcons)) {
        if (known && IBSameRow(island, rightIcons)) {
            rightPush = MAX(rightPush, CGRectGetMaxX(island) + IBGap - CGRectGetMinX(rightIcons));
        }
        rightPush = MIN(rightPush, MAX(width - IBEdgeMargin - CGRectGetMaxX(rightIcons), 0));
    }

    // As on the 14 Pro, the signal and Wi-Fi give way when there is no room.
    NSMutableSet<UIView *> *faded = [NSMutableSet set];
    if (known) {
        for (UIView *icon in icons) {
            CGRect frame = [icon.superview convertRect:icon.frame toView:statusBar];
            if (IBMayFade(icon) && CGRectGetMidX(frame) >= width / 2 && IBSameRow(island, frame) &&
                CGRectGetMinX(frame) + rightPush < CGRectGetMaxX(island) + 2) {
                [faded addObject:icon];
            }
        }
    }
    IBFadeOnly(content, faded, animated);

    if (IBPressed) {
        leftPush = MAX(IBPushPressed, leftPush + IBPressNudge);
        rightPush = MAX(IBPushPressed, rightPush + IBPressNudge);
    }
    for (UIView *item in items) {
        CGRect frame = [item.superview convertRect:item.frame toView:statusBar];
        IBSlide(item, CGRectGetMidX(frame) < width / 2 ? -leftPush : rightPush, animated);
    }
}

// Items come and go with the data, so spread again once they are laid out.
static void IBSpreadSoon(UIView *statusBar, BOOL animated) {
    dispatch_async(dispatch_get_main_queue(), ^{
        [statusBar layoutIfNeeded];
        IBSpread(statusBar, animated && statusBar.window != nil);
    });
}

static void IBIslandChanged(void) {
    IBLevel previous = IBCurrent;
    IBReadState();
    for (UIView *bar in IBStatusBars.allObjects) {
        BOOL visible = bar.window != nil;
        if (IBCurrent == IBLevelOpen) {
            IBSetHidden(bar, YES, visible);
        } else if (previous == IBLevelOpen) {
            IBSetHidden(bar, NO, visible);
        } else if (previous != IBCurrent && visible) {
            IBPulse(bar);
        }
        IBSpread(bar, visible);
    }
}

static void (*IBOriginalStatusBarDidMoveToWindow)(UIView *self, SEL _cmd);

static void IBStatusBarDidMoveToWindow(UIView *self, SEL _cmd) {
    IBOriginalStatusBarDidMoveToWindow(self, _cmd);
    if (self.window != nil) {
        [IBStatusBars addObject:self];
        IBSetHidden(self, IBCurrent == IBLevelOpen, NO);
        IBSpread(self, NO);
        IBSpreadSoon(self, NO);
    }
}

static void (*IBOriginalStatusBarUpdate)(UIView *self, SEL _cmd, id data, id completion);

static void IBStatusBarUpdate(UIView *self, SEL _cmd, id data, id completion) {
    IBOriginalStatusBarUpdate(self, _cmd, data, completion);
    IBSpreadSoon(self, YES);
}

#pragma mark - The island, in SpringBoard

// The bare island is about 126 x 37 pt and widens to show something. Expanded,
// or as an alert (charging, silent mode), it spreads over the status bar.
static const CGFloat IBCompactMinWidth = 150;
static const CGFloat IBOpenMinWidth = 270;
static const CGFloat IBExpandedMinWidth = 200;
static const CGFloat IBExpandedMinHeight = 50;
static const CGFloat IBMaxHeight = 400; // taller is a full-screen container
static const CGFloat IBClosedMaxHeight = 60;
static const CGFloat IBClosedMaxWidth = 330; // wider is not the island's shape

static NSHashTable<UIView *> *IBContainers;
static int IBPublishToken = NOTIFY_TOKEN_INVALID;
static uint64_t IBPublishedState = IBLevelIdle;
static IBLevel IBLevelNow = IBLevelIdle;
static BOOL IBPressedNow = NO;
static uint64_t IBPlaceNow = 0; // the packed edges
static NSUInteger IBLooks = 0;
static BOOL IBUpdatePending = NO;

static void IBPublish(void) {
    uint64_t state = IBLevelNow | (IBPressedNow ? IBPressedFlag : 0) | IBPlaceNow;
    if (state == IBPublishedState) {
        return;
    }
    IBPublishedState = state;
    notify_set_state(IBPublishToken, state);
    notify_post(IBNotification);
    CGRect island = IBUnpackIsland(state);
    os_log(IBLog(), "island level = %llu, pressed = %d, x = %.0f to %.0f", IBLevelNow, IBPressedNow,
           CGRectGetMinX(island), CGRectGetMaxX(island));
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
    return size.width >= IBCompactMinWidth ? IBLevelCompact : IBLevelIdle;
}

// Where the closed island is on screen, with every part of it, such as the
// circle that splits off for a second activity.
static CGRect IBIslandPlace(void) {
    CGRect place = CGRectNull;
    for (UIView *container in IBContainers.allObjects) {
        CGSize size = container.bounds.size;
        if (container.window == nil || size.width < 20 || size.height < 20 || size.height > IBClosedMaxHeight ||
            IBIsOpenSize(size) || !IBIsShown(container)) {
            continue;
        }
        id<UICoordinateSpace> screen = container.window.screen.coordinateSpace;
        place = CGRectUnion(place, [container convertRect:container.bounds toCoordinateSpace:screen]);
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

static UIWindow *IBPressedWindow;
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

static void IBPress(UIView *island) {
    static UIImpactFeedbackGenerator *haptic;
    if (haptic == nil) {
        haptic = [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
    }
    [haptic impactOccurred];

    // Stretch the whole island window around the island, so that everything
    // drawing it, fill and content alike, moves together.
    CALayer *layer = island.window.layer;
    CGRect rect = [island.layer convertRect:island.layer.bounds toLayer:layer];
    CGFloat sx = 1 + MIN(IBStretchWidth / CGRectGetWidth(rect), 0.1);
    CGFloat sy = 1 + MIN(IBStretchHeight / CGRectGetHeight(rect), 0.12);
    // A sublayerTransform scales about the anchor point; move it back so the
    // island's center stays put.
    CGRect bounds = layer.bounds;
    CGFloat anchorX = CGRectGetMinX(bounds) + layer.anchorPoint.x * CGRectGetWidth(bounds);
    CGFloat anchorY = CGRectGetMinY(bounds) + layer.anchorPoint.y * CGRectGetHeight(bounds);
    CATransform3D stretch = CATransform3DConcat(
        CATransform3DMakeScale(sx, sy, 1),
        CATransform3DMakeTranslation((sx - 1) * (anchorX - CGRectGetMidX(rect)), (sy - 1) * (anchorY - CGRectGetMidY(rect)), 0));

    IBPressedWindow = island.window;
    IBPressBegan = CACurrentMediaTime();
    IBPressCount++;
    IBSpring(layer, stretch, IBPressDamping);
    IBPressedNow = YES;
    IBPublish();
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
            IBPressedNow = NO;
            IBPublish();
            IBUpdateIslandSoon();
        }
    });
}

// The observer watches the island window's touches without ever recognizing
// anything, so the island's own taps, long presses and swipes work as before.
// Its class is made at run time, on top of UIGestureRecognizer.
static __weak UITouch *IBTouch;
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
            IBPress(island);
        }
    }
    if (IBTouch == nil) {
        self.state = UIGestureRecognizerStateFailed;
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
    BOOL opened = level == IBLevelOpen && IBLevelNow != IBLevelOpen;
    IBLevelNow = level;
    // The press stretches the island, so its place is read while untouched.
    if (!IBPressedNow) {
        IBPlaceNow = IBPackIsland(IBIslandPlace());
    }
    IBPublish();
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
        notify_register_dispatch(IBNotification, &IBListenToken, dispatch_get_main_queue(), ^(int token) {
            IBIslandChanged();
        });
        IBReadState();
        IBHook(statusBar, @selector(didMoveToWindow), (IMP)IBStatusBarDidMoveToWindow,
               (IMP *)&IBOriginalStatusBarDidMoveToWindow);
        IBHook(statusBar, NSSelectorFromString(@"_updateWithData:completionHandler:"), (IMP)IBStatusBarUpdate,
               (IMP *)&IBOriginalStatusBarUpdate);

        if ([NSBundle.mainBundle.bundleIdentifier isEqualToString:@"com.apple.springboard"]) {
            IBWatchIsland();
        }
    }
}
