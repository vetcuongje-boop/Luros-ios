// SPDX-License-Identifier: MIT
//
// The rainbow ring about the island, and the demo Settings asks for: for a few
// seconds the island swells and runs the ring, buzzing as for a touch.
//
// Each of the island's shapes has its ring beside what draws its black, as
// views, so that whatever iOS animates the shape with, its springs included,
// carries the ring along frame for frame. What the tweak does to the whole
// window, such as a press's stretch, moves them too. Empty, the island is drawn
// by iOS's curtain alone, and a ring of its own goes round that.
#import "Extras.h"
#import "Keys.h"
#import "Rainbow.h"
#import <objc/runtime.h>

static const CFTimeInterval IBFollowFor = 0.3; // after the last change, then while animating
static const CGFloat IBColorsSide = 600;       // of the ring's colors, past the biggest island

static CALayer *IBBare;    // the ring round the empty island
static CALayer *IBPill;    // the empty island, where iOS's curtain does not draw it
static BOOL IBRinged = NO; // whether any shape has a ring
static CGFloat IBLastPillW, IBLastPillH;      // the last shape a ring was fitted to
static NSUInteger IBLastVisible, IBLastInside; // rings shown / held back, last refresh
static CADisplayLink *IBFollower;
static CFTimeInterval IBChangedAt;
static BOOL IBDemoing = NO;

@interface IBRainbowColorsView : UIView
@end

@implementation IBRainbowColorsView
+ (Class)layerClass {
    return CAGradientLayer.class;
}
@end

// The ring about one shape: colors, turning, seen through borders just outside it.
@interface IBRainbowRing : UIView
- (void)paint:(NSArray *)colors;
- (void)fit:(CGRect)pill radius:(CGFloat)radius;
@end

@implementation IBRainbowRing {
    IBRainbowColorsView *_colors;
    UIView *_outline;
    NSArray *_painted;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.userInteractionEnabled = NO;
        _colors = [[IBRainbowColorsView alloc] initWithFrame:CGRectMake(0, 0, IBColorsSide, IBColorsSide)];
        IBRainbowConic((CAGradientLayer *)_colors.layer);
        [self addSubview:_colors];
        _outline = [[UIView alloc] init];
        for (int i = 0; i < IBRainbowBorders; i++) {
            UIView *border = [[UIView alloc] init];
            IBRainbowBorder(border.layer, i);
            [_outline addSubview:border];
        }
        self.maskView = _outline;
    }
    return self;
}

- (void)paint:(NSArray *)colors {
    if (![colors isEqualToArray:_painted]) {
        _painted = colors;
        ((CAGradientLayer *)_colors.layer).colors = colors;
    }
    IBRainbowTurn(_colors.layer);
}

// Only what UIKit animates is set, so that inside iOS's animations it moves with
// them.
- (void)fit:(CGRect)pill radius:(CGFloat)radius {
    CGRect around = CGRectInset(pill, -IBRainbowReach, -IBRainbowReach);
    self.frame = around;
    CGRect inside = (CGRect){CGPointZero, around.size};
    _colors.center = CGPointMake(CGRectGetMidX(inside), CGRectGetMidY(inside));
    _outline.frame = inside;
    NSArray<UIView *> *borders = _outline.subviews;
    for (int i = 0; i < IBRainbowBorders && i < (int)borders.count; i++) {
        CGFloat out = IBRainbowWidths[i];
        borders[i].frame = CGRectInset(inside, IBRainbowReach - out, IBRainbowReach - out);
        borders[i].layer.cornerRadius = IBRainbowRadius(pill, radius, out);
    }
}

@end

BOOL IBDemoRunning(void) {
    return IBDemoing;
}

static BOOL IBRingWanted(void) {
    return !IBNewFeaturesOff() && (IBDemoing || IBSettingBool(kIBRainbow));
}

static NSArray *IBColorsNow(void) {
    return IBRainbowColors(IBSetting(kIBRingStyle), IBSetting(kIBRingColor));
}

// iOS draws the empty island with its curtain alone, which the tweak masks away
// while the island is moved or repainted; then it is drawn here instead.
static BOOL IBPillWanted(void) {
    return !IBNewFeaturesOff() && !IBIslandIsHidden() && !IBIsLandscape() && IBCustomized();
}

#pragma mark - The rings of the island's shapes

// Where container's black is in its window, as it is to be once iOS's
// animations of it end; null if none shows.
static CGRect IBBlack(UIView *container) {
    UIView *body = IBIslandBody(container);
    CGSize size = body.bounds.size;
    if (container.window == nil || body.window != container.window || !IBShows(body) || size.width < 20 ||
        size.height < 20 || size.height > 400) {
        return CGRectNull;
    }
    return [body convertRect:body.bounds toView:nil];
}

static CGFloat IBArea(CGRect rect) {
    return rect.size.width * rect.size.height;
}

// Fades a ring in or out: along with iOS's animation, or by itself.
static void IBShowRing(IBRainbowRing *ring, BOOL shown) {
    // At the island's own strength: full strength about a faded island, the
    // ring's edge band reads as a black border in the island's middle.
    CGFloat alpha = shown ? IBIslandOpacity() : 0;
    if (ring == nil || ring.alpha == alpha) {
        return;
    }
    if (UIView.inheritedAnimationDuration > 0) {
        ring.alpha = alpha;
    } else {
        [UIView animateWithDuration:0.25 animations:^{
            ring.alpha = alpha;
        }];
    }
}

// Gives each of the island's shapes its ring, or hides it. Called as the island
// is laid out, inside iOS's animations of it, so what it sets moves with them.
void IBRainbowRefresh(void) {
    static const char IBRingKey;
    BOOL wanted = IBRingWanted();
    if (!wanted && !IBRinged) {
        return;
    }
    NSArray<UIView *> *containers = IBIslandContainers();
    NSMutableArray<NSValue *> *blacks = [NSMutableArray arrayWithCapacity:containers.count];
    for (UIView *container in containers) {
        [blacks addObject:[NSValue valueWithCGRect:IBBlack(container)]];
    }
    // Round the shapes once any shows something, or round the bare island too
    // if asked to.
    BOOL shown = wanted && (IBDemoing || IBSettingBool(kIBRingIdle) || IBIslandHasContent());
    NSArray *colors = wanted ? IBColorsNow() : nil;
    BOOL ringed = NO;
    NSUInteger visible = 0, insideCount = 0;
    for (NSUInteger i = 0; i < containers.count; i++) {
        UIView *container = containers[i];
        IBRainbowRing *ring = objc_getAssociatedObject(container, &IBRingKey);
        if (!wanted) {
            IBShowRing(ring, NO);
            continue;
        }
        CGRect pill = IBIslandBodyRect(container);
        if (container.window == nil || pill.size.width < 20 || pill.size.height < 20 || pill.size.height > 400) {
            IBShowRing(ring, NO);
            ringed = ringed || ring != nil;
            continue;
        }
        // Not round a shape inside another, as while they morph. Only a shape
        // clearly bigger can hold this one inside it: near-equal shapes are
        // the same shape drawn twice, and at a lowered size their areas
        // differ by next to nothing, so both take the ring (stacked, they
        // still read as one).
        CGRect black = blacks[i].CGRectValue;
        BOOL inside = NO;
        for (NSUInteger j = 0; !inside && j < containers.count; j++) {
            if (j == i || CGRectIsNull(black) || CGRectIsNull(blacks[j].CGRectValue)) {
                continue;
            }
            CGRect other = blacks[j].CGRectValue;
            if (CGRectContainsRect(CGRectInset(other, -2, -2), black) &&
                IBArea(other) > IBArea(black) * 1.25) {
                inside = YES;
            }
        }
        CGFloat radius = IBIslandRadius(container, NO);
        radius = radius > 0 ? radius : MIN(pill.size.height / 2, 44);
        if (ring == nil || ring.superview != container) {
            ring = ring ?: [[IBRainbowRing alloc] initWithFrame:CGRectZero];
            objc_setAssociatedObject(container, &IBRingKey, ring, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
            [UIView performWithoutAnimation:^{
                [container addSubview:ring];
                // Where the black is drawn now, should it be on the move already.
                UIView *body = IBIslandBody(container);
                CALayer *now = body.layer.presentationLayer ?: body.layer;
                CALayer *into = container.layer.presentationLayer ?: container.layer;
                [ring fit:[now convertRect:now.bounds toLayer:into] radius:radius];
                ring.alpha = 0;
            }];
        }
        [ring paint:colors];
        [ring fit:pill radius:radius];
        BOOL showIt = shown && !inside;
        IBShowRing(ring, showIt);
        visible += showIt ? 1 : 0;
        insideCount += inside ? 1 : 0;
        IBLastPillW = pill.size.width;
        IBLastPillH = pill.size.height;
        ringed = YES;
    }
    IBLastVisible = visible;
    IBLastInside = insideCount;
    IBRinged = ringed;
}

void IBReportRainbow(NSMutableString *report) {
    [report appendFormat:@"Vòng: muốn=%d, giữ-khi-trống=%d, hiện %lu, ẩn-trong %lu, ô-cuối %.0fx%.0f, bare=%d, rộng=%.0f%%, kích-thước=%.0f%%\n",
                         IBRingWanted(), IBSettingBool(kIBRingIdle),
                         (unsigned long)IBLastVisible, (unsigned long)IBLastInside,
                         IBLastPillW, IBLastPillH, IBBare.superlayer != nil,
                         IBWidthScale() * 100, IBIslandScale() * 100];
}

#pragma mark - The empty island

// Whether iOS is animating view, or anything it is in.
static BOOL IBAnimating(UIView *view) {
    for (CALayer *layer = view.layer; layer != nil && layer != view.window.layer; layer = layer.superlayer) {
        if (layer.animationKeys.count > 0) {
            return YES;
        }
    }
    return NO;
}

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

// Whether container's black is to be seen in view as drawn right now.
static BOOL IBDrawnNow(UIView *container, UIView *view) {
    BOOL live = IBMoving(container);
    UIView *body = IBIslandBody(container);
    CALayer *layer = (live ? container.layer.presentationLayer : nil) ?: container.layer;
    CALayer *drawn = (live ? body.layer.presentationLayer : nil) ?: body.layer;
    float opacity = 1;
    for (CALayer *each = layer; each != nil && each.modelLayer != view.layer; each = each.superlayer) {
        if (each.hidden) {
            return NO;
        }
        opacity *= each.opacity;
    }
    CGSize size = drawn.bounds.size;
    return opacity >= 0.05 && size.width >= 20 && size.height >= 20 && size.height <= 400;
}

// The empty island at bare, under iOS's views, where its curtain would show.
static void IBPlacePill(UIView *view, const CGRect *bare) {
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
        IBPill.frame = *bare;
        IBPill.cornerRadius = bare->size.height / 2;
        IBPill.cornerCurve = kCACornerCurveContinuous;
        IBPill.backgroundColor = (IBIslandColor() ?: UIColor.blackColor).CGColor;
        IBPill.opacity = IBIslandOpacity();
    }
    [CATransaction commit];
}

// The ring round the empty island at bare, or none.
static void IBPlaceBare(UIView *view, const CGRect *bare) {
    if (bare == NULL) {
        [IBBare removeFromSuperlayer];
        return;
    }
    NSArray *colors = IBColorsNow();
    IBBare = IBBare ?: IBRainbowLayer(colors);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    CAGradientLayer *turning = (CAGradientLayer *)IBBare.sublayers.firstObject;
    if (![turning.colors isEqualToArray:colors]) {
        turning.colors = colors;
    }
    if (IBBare.superlayer != view.layer) {
        IBBare.zPosition = 1000;
        [view.layer addSublayer:IBBare];
    }
    IBBare.opacity = IBIslandOpacity();
    [CATransaction commit];
    IBRainbowPlace(IBBare, *bare, bare->size.height / 2);
}

void IBRainbowDraw(void) {
    IBRainbowRefresh();
    UIView *view = IBIslandWindow().rootViewController.view;
    BOOL empty = view != nil;
    for (UIView *container in IBIslandContainers()) {
        empty = empty && !(container.window == view.window && IBDrawnNow(container, view));
    }
    // Nothing showing by the containers' own sizes either: the bare island.
    empty = empty || !IBIslandHasContent();
    CGFloat width = IBIslandBareWidth();
    CGRect bare = CGRectMake(CGRectGetMidX(view.bounds) - width / 2, IBStockTop, width, IBStockHeight);
    IBPlacePill(view, empty ? &bare : NULL);
    BOOL ring = empty && IBRingWanted() && !IBIslandIsHidden() && (IBDemoing || IBSettingBool(kIBRingIdle));
    IBPlaceBare(view, ring ? &bare : NULL);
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
    BOOL drawn = IBRinged || IBBare.superlayer != nil || IBPill.superlayer != nil;
    if (IBFollower != nil || (!IBRingWanted() && !IBPillWanted() && !drawn)) {
        return;
    }
    static IBRainbowFollower *follower;
    follower = follower ?: [[IBRainbowFollower alloc] init];
    IBFollower = [CADisplayLink displayLinkWithTarget:follower selector:@selector(step:)];
    [IBFollower addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

// Fades the rings in or out as they come to be wanted or not.
static void IBFadeRings(void) {
    [UIView animateWithDuration:0.3 animations:^{
        IBRainbowRefresh();
    }];
    IBRainbowSoon();
}

void IBRunDemo(void) {
    if (IBNewFeaturesOff()) {
        return;
    }
    static NSUInteger demos;
    NSUInteger demo = ++demos;
    IBDemoing = YES;
    IBCheckHidden(); // shows the island, if hidden while empty
    IBFadeRings();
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
            IBFadeRings();
        }
    });
}
