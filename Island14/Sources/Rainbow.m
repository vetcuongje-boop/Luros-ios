// SPDX-License-Identifier: MIT
//
// The rainbow ring about the island, and the demo Settings asks for: for a few
// seconds the island swells and runs the ring, buzzing as for a touch.
//
// The rings are drawn in the island window's view, round what draws the
// island's shapes, and follow it frame by frame while iOS animates it; what the
// tweak does to the whole window, such as a press's stretch, carries them
// along.
#import "Extras.h"
#import "Keys.h"
#import "Rainbow.h"

static const CFTimeInterval IBFollowFor = 0.3; // after the last change, then while animating

static NSMutableArray<CALayer *> *IBRings;
static CALayer *IBPill; // the empty island, where iOS's curtain does not draw it
static CADisplayLink *IBFollower;
static CFTimeInterval IBChangedAt;
static BOOL IBDemoing = NO;

BOOL IBDemoRunning(void) {
    return IBDemoing;
}

static BOOL IBRingWanted(void) {
    return !IBNewFeaturesOff() && !IBIslandIsHidden() && (IBDemoing || IBSettingBool(kIBRainbow));
}

// iOS draws the empty island with its curtain alone, which the tweak masks away
// while the island is moved or repainted; then it is drawn here instead.
static BOOL IBPillWanted(void) {
    return !IBNewFeaturesOff() && !IBIslandIsHidden() && !IBIsLandscape() && IBCustomized();
}

// Whether iOS is animating view, or anything it is in.
static BOOL IBAnimating(UIView *view) {
    for (CALayer *layer = view.layer; layer != nil && layer != view.window.layer; layer = layer.superlayer) {
        if (layer.animationKeys.count > 0) {
            return YES;
        }
    }
    return NO;
}

typedef struct {
    CGRect frame;
    CGFloat radius;
    float opacity;
} IBPart;

// Whether iOS is animating container or what draws its black.
static BOOL IBMoving(UIView *container) {
    return IBAnimating(container) || IBAnimating(IBIslandBody(container));
}

static BOOL IBAnyMoving(void) {
    for (UIView *container in IBIslandContainers()) {
        if (container.window != nil && IBMoving(container)) {
            return YES;
        }
    }
    return NO;
}

// Where container's black is in view as drawn right now, if it shows.
static BOOL IBPartOf(UIView *container, UIView *view, IBPart *part) {
    BOOL live = IBMoving(container);
    UIView *body = IBIslandBody(container);
    CALayer *layer = (live ? container.layer.presentationLayer : nil) ?: container.layer;
    CALayer *drawn = (live ? body.layer.presentationLayer : nil) ?: body.layer;
    CALayer *into = (live ? view.layer.presentationLayer : nil) ?: view.layer;
    float opacity = 1;
    for (CALayer *each = layer; each != nil && each.modelLayer != view.layer; each = each.superlayer) {
        if (each.hidden) {
            return NO;
        }
        opacity *= each.opacity;
    }
    CGSize size = drawn.bounds.size;
    if (opacity < 0.05 || size.width < 20 || size.height < 20 || size.height > 400) {
        return NO;
    }
    // Through the window's layer, whatever it does to both cancels out.
    part->frame = [into convertRect:[drawn convertRect:drawn.bounds toLayer:nil] fromLayer:nil];
    CGFloat radius = IBIslandRadius(container, live);
    radius = radius > 0 ? radius : MIN(size.height / 2, 44);
    part->radius = radius * part->frame.size.width / size.width;
    part->opacity = opacity;
    return YES;
}

static CGFloat IBArea(CGRect rect) {
    return rect.size.width * rect.size.height;
}

// The island's shapes now, without those inside others, or, *empty, the bare
// island where iOS draws none of them.
static int IBParts(UIView *view, IBPart *parts, int most, BOOL *empty) {
    IBPart all[8];
    int count = 0;
    for (UIView *container in IBIslandContainers()) {
        if (container.window == view.window && count < 8 && IBPartOf(container, view, &all[count])) {
            count++;
        }
    }
    int kept = 0;
    for (int i = 0; i < count && kept < most; i++) {
        BOOL inside = NO;
        for (int j = 0; j < count && !inside; j++) {
            if (i != j && CGRectContainsRect(CGRectInset(all[j].frame, -1.5, -1.5), all[i].frame)) {
                CGFloat more = IBArea(all[j].frame) - IBArea(all[i].frame);
                inside = more > 0 || (more == 0 && j < i);
            }
        }
        if (!inside) {
            parts[kept++] = all[i];
        }
    }
    *empty = kept == 0;
    if (kept == 0) { // empty, iOS draws it with its curtain alone
        CGFloat width = IBIslandBareWidth();
        parts[0].frame = CGRectMake(CGRectGetMidX(view.bounds) - width / 2, IBStockTop, width, IBStockHeight);
        parts[0].radius = IBStockHeight / 2;
        parts[0].opacity = 1;
        kept = 1;
    }
    return kept;
}

// The empty island at bare, under iOS's views, where its curtain would show.
static void IBPlacePill(UIView *view, const IBPart *bare) {
    UIView *curtain = bare != NULL && IBPillWanted() ? IBIslandCurtain() : nil;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    if (curtain == nil || curtain.window != view.window || !IBShows(curtain)) {
        [IBPill removeFromSuperlayer];
    } else {
        IBPill = IBPill ?: [CALayer layer];
        if (IBPill.superlayer != view.layer) {
            [view.layer insertSublayer:IBPill atIndex:0]; // under iOS's views
        }
        IBPill.frame = bare->frame;
        IBPill.cornerRadius = bare->radius;
        IBPill.cornerCurve = kCACornerCurveContinuous;
        IBPill.backgroundColor = (IBIslandColor() ?: UIColor.blackColor).CGColor;
        IBPill.opacity = IBIslandOpacity();
    }
    [CATransaction commit];
}

void IBRainbowDraw(void) {
    UIView *view = IBIslandWindow().rootViewController.view;
    IBPart parts[4];
    BOOL empty = NO;
    BOOL wanted = IBRingWanted();
    int count = view != nil && (wanted || IBPillWanted()) ? IBParts(view, parts, 4, &empty) : 0;
    IBPlacePill(view, count > 0 && empty ? &parts[0] : NULL);
    // Round the empty island, or one still showing its bare shape once all is
    // gone, only if asked to.
    BOOL idle = empty || (!IBIslandHasContent() && !IBAnyMoving());
    if (!wanted || (idle && !IBDemoing && !IBSettingBool(kIBRingIdle))) {
        count = 0;
    }
    if (count > 0 && IBRings == nil) {
        IBRings = [NSMutableArray array];
    }
    while ((int)IBRings.count < count) {
        [IBRings addObject:IBRainbowLayer()];
    }
    for (int i = 0; i < (int)IBRings.count; i++) {
        CALayer *ring = IBRings[i];
        if (i >= count) {
            [ring removeFromSuperlayer];
            continue;
        }
        [CATransaction begin];
        [CATransaction setDisableActions:YES];
        if (ring.superlayer != view.layer) {
            ring.zPosition = 1000;
            [view.layer addSublayer:ring];
        }
        ring.opacity = parts[i].opacity;
        [CATransaction commit];
        IBRainbowPlace(ring, parts[i].frame, parts[i].radius);
    }
}

@interface IBRainbowFollower : NSObject
@end

@implementation IBRainbowFollower

- (void)step:(CADisplayLink *)link {
    IBRainbowDraw();
    CFTimeInterval since = CACurrentMediaTime() - IBChangedAt;
    if (since < IBFollowFor) {
        return;
    }
    if (!IBAnyMoving() || since > 5) {
        [link invalidate];
        IBFollower = nil;
    }
}

@end

void IBRainbowSoon(void) {
    IBChangedAt = CACurrentMediaTime();
    BOOL drawn = IBRings.firstObject.superlayer != nil || IBPill.superlayer != nil;
    if (IBFollower != nil || (!IBRingWanted() && !IBPillWanted() && !drawn)) {
        return;
    }
    static IBRainbowFollower *follower;
    follower = follower ?: [[IBRainbowFollower alloc] init];
    IBFollower = [CADisplayLink displayLinkWithTarget:follower selector:@selector(step:)];
    [IBFollower addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

void IBRunDemo(void) {
    if (IBNewFeaturesOff()) {
        return;
    }
    static NSUInteger demos;
    NSUInteger demo = ++demos;
    IBDemoing = YES;
    IBCheckHidden(); // shows the island, if hidden while empty
    IBRainbowSoon();
    for (int swell = 0; swell < IBDemoSwells; swell++) {
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IBDemoSwellAt(swell) * NSEC_PER_SEC)),
                       dispatch_get_main_queue(), ^{
            if (demo == demos) {
                IBDemoSwell();
            }
        });
    }
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(IBDemoLength * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (demo == demos) {
            IBDemoing = NO;
            IBCheckHidden();
            IBRainbowSoon();
        }
    });
}
