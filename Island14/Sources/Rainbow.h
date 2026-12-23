// SPDX-License-Identifier: MIT
//
// A rainbow ring running round a pill: a turning conic gradient, seen through
// the pill's outline with a soft glow about it. Only layers and functions, so
// the tweak and its page in Settings, which the tweak is loaded into as well,
// can each have their own copy.
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

static const CGFloat IBRainbowLine = 2;            // the ring's width
static const CGFloat IBRainbowGlow = 6;            // and its glow's
static const CFTimeInterval IBRainbowRound = 2.4; // seconds the colors take to go round

// The demo: the island swells this many times, the ring running all along.
static const CFTimeInterval IBDemoLength = 4.5;
static const int IBDemoSwells = 3;
static inline CFTimeInterval IBDemoSwellAt(int swell) {
    return 0.4 + swell * 1.2;
}

static inline CALayer *IBRainbowLayer(void) {
    CAGradientLayer *colors = [CAGradientLayer layer];
    colors.type = kCAGradientLayerConic;
    colors.startPoint = CGPointMake(0.5, 0.5);
    colors.endPoint = CGPointMake(0.5, 0);
    NSMutableArray *hues = [NSMutableArray array];
    for (int i = 0; i <= 6; i++) { // the last is the first again, so it loops
        [hues addObject:(id)[UIColor colorWithHue:(i % 6) / 6.0 saturation:0.9 brightness:1 alpha:1].CGColor];
    }
    colors.colors = hues;

    CALayer *mask = [CALayer layer];
    for (int i = 0; i < 2; i++) { // the glow, then the line
        CAShapeLayer *stroke = [CAShapeLayer layer];
        stroke.fillColor = NULL;
        stroke.strokeColor = [UIColor colorWithWhite:0 alpha:i == 0 ? 0.3 : 1].CGColor;
        stroke.lineWidth = i == 0 ? IBRainbowGlow : IBRainbowLine;
        [mask addSublayer:stroke];
    }

    CALayer *ring = [CALayer layer];
    [ring addSublayer:colors];
    ring.mask = mask;
    return ring;
}

// Puts ring, a sublayer, about a pill at frame with corners of radius, without
// animating, and sets its colors going if they are not.
static inline void IBRainbowPlace(CALayer *ring, CGRect frame, CGFloat radius) {
    CGRect around = CGRectInset(frame, -IBRainbowGlow, -IBRainbowGlow);
    // The line runs just inside the pill's edge.
    CGRect inside = CGRectInset(CGRectMake(IBRainbowGlow, IBRainbowGlow, frame.size.width, frame.size.height),
                                0.75, 0.75);
    CGFloat most = MIN(inside.size.width, inside.size.height) / 2;
    UIBezierPath *outline = [UIBezierPath bezierPathWithRoundedRect:inside
                                                       cornerRadius:MAX(MIN(radius - 0.75, most), 0)];
    CGFloat side = hypot(around.size.width, around.size.height);
    CALayer *colors = ring.sublayers.firstObject;

    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ring.frame = around;
    ring.mask.frame = ring.bounds;
    for (CALayer *stroke in ring.mask.sublayers) {
        stroke.frame = ring.mask.bounds;
        ((CAShapeLayer *)stroke).path = outline.CGPath;
    }
    colors.bounds = CGRectMake(0, 0, side, side);
    colors.position = CGPointMake(CGRectGetMidX(ring.bounds), CGRectGetMidY(ring.bounds));
    [CATransaction commit];

    if ([colors animationForKey:@"round"] == nil) {
        CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        turn.toValue = @(2 * M_PI);
        turn.duration = IBRainbowRound;
        turn.repeatCount = HUGE_VALF;
        turn.removedOnCompletion = NO;
        [colors addAnimation:turn forKey:@"round"];
    }
}
