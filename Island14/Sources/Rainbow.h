// SPDX-License-Identifier: MIT
//
// A rainbow ring running round a pill: turning colors, seen through borders
// just outside the pill, a bright line and a glow fading out from it. Only
// layers and functions, so the tweak and its page in Settings, which the tweak
// is loaded into as well, can each have their own copy.
#import <QuartzCore/QuartzCore.h>
#import <UIKit/UIKit.h>

static const CFTimeInterval IBRainbowRound = 2.4; // seconds the colors take to go round

// The ring's borders, outermost first: how far out each goes and how strong it
// is. They run just outside the pill: iOS draws a black border just inside the
// island's edge over whatever is above it, which split a line there in two.
enum { IBRainbowBorders = 3 };
static const CGFloat IBRainbowWidths[IBRainbowBorders] = {8, 5, 2};
static const CGFloat IBRainbowAlphas[IBRainbowBorders] = {0.1, 0.22, 1};
static const CGFloat IBRainbowReach = 8; // the widest

// The demo: the island swells this many times, the ring running all along.
static const CFTimeInterval IBDemoLength = 4.5;
static const int IBDemoSwells = 3;
static inline CFTimeInterval IBDemoSwellAt(int swell) {
    return 0.4 + swell * 1.2;
}

static inline UIColor *IBRainbowHex(NSString *hex) {
    unsigned rgb = 0;
    if ([hex isKindOfClass:NSString.class] && hex.length == 7) {
        [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb];
    }
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1];
}

// The colors round the ring, the last the first again so that they loop: the
// rainbow, another set, or one color of the user's with two comets of it.
static inline NSArray *IBRainbowColors(NSString *style, NSString *hex) {
    NSMutableArray *colors = [NSMutableArray array];
    if ([style isEqualToString:@"custom"]) {
        UIColor *color = IBRainbowHex(hex);
        for (int i = 0; i <= 4; i++) {
            [colors addObject:(id)[color colorWithAlphaComponent:i % 2 == 0 ? 1 : 0.2].CGColor];
        }
        return colors;
    }
    NSDictionary *sets = @{
        @"neon" : @[ @"#00F5FF", @"#7A5CFF", @"#FF2BD6", @"#00F5FF" ],
        @"fire" : @[ @"#FF2D20", @"#FF8A00", @"#FFD60A", @"#FF2D20" ],
        @"ocean" : @[ @"#0A64FF", @"#40C8FF", @"#30E0B0", @"#0A64FF" ],
    };
    for (NSString *stop in ([style isKindOfClass:NSString.class] ? sets[style] : nil)) {
        [colors addObject:(id)IBRainbowHex(stop).CGColor];
    }
    if (colors.count == 0) {
        for (int i = 0; i <= 6; i++) {
            [colors addObject:(id)[UIColor colorWithHue:(i % 6) / 6.0 saturation:0.9 brightness:1 alpha:1].CGColor];
        }
    }
    return colors;
}

static inline void IBRainbowConic(CAGradientLayer *colors) {
    colors.type = kCAGradientLayerConic;
    colors.startPoint = CGPointMake(0.5, 0.5);
    colors.endPoint = CGPointMake(0.5, 0);
}

// Turns colors round for ever, if not turning already, every ring in step.
static inline void IBRainbowTurn(CALayer *colors) {
    if ([colors animationForKey:@"round"] == nil) {
        CABasicAnimation *turn = [CABasicAnimation animationWithKeyPath:@"transform.rotation.z"];
        turn.fromValue = @0;
        turn.toValue = @(2 * M_PI);
        turn.duration = IBRainbowRound;
        turn.repeatCount = HUGE_VALF;
        turn.removedOnCompletion = NO;
        turn.beginTime = 1; // long ago, so that all show the same colors at once
        [colors addAnimation:turn forKey:@"round"];
    }
}

static inline void IBRainbowBorder(CALayer *border, int which) {
    border.borderColor = [UIColor colorWithWhite:0 alpha:IBRainbowAlphas[which]].CGColor;
    border.borderWidth = IBRainbowWidths[which];
    border.cornerCurve = kCACornerCurveContinuous;
}

// The corner radius of a border out points out from pill's edge.
static inline CGFloat IBRainbowRadius(CGRect pill, CGFloat radius, CGFloat out) {
    return MAX(MIN(radius + out, MIN(pill.size.width, pill.size.height) / 2 + out), 0);
}

static inline CALayer *IBRainbowLayer(NSArray *colors) {
    CAGradientLayer *turning = [CAGradientLayer layer];
    IBRainbowConic(turning);
    turning.colors = colors;
    CALayer *mask = [CALayer layer];
    for (int i = 0; i < IBRainbowBorders; i++) {
        CALayer *border = [CALayer layer];
        IBRainbowBorder(border, i);
        [mask addSublayer:border];
    }
    CALayer *ring = [CALayer layer];
    [ring addSublayer:turning];
    ring.mask = mask;
    return ring;
}

// Puts ring, a sublayer, about a pill at pill with corners of radius, without
// animating, and sets its colors going if they are not.
static inline void IBRainbowPlace(CALayer *ring, CGRect pill, CGFloat radius) {
    CGRect around = CGRectInset(pill, -IBRainbowReach, -IBRainbowReach);
    CGFloat side = hypot(around.size.width, around.size.height);
    CALayer *turning = ring.sublayers.firstObject;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    ring.frame = around;
    ring.mask.frame = ring.bounds;
    for (int i = 0; i < IBRainbowBorders && i < (int)ring.mask.sublayers.count; i++) {
        CALayer *border = ring.mask.sublayers[i];
        CGFloat out = IBRainbowWidths[i];
        border.frame = CGRectInset(ring.mask.bounds, IBRainbowReach - out, IBRainbowReach - out);
        border.cornerRadius = IBRainbowRadius(pill, radius, out);
    }
    turning.bounds = CGRectMake(0, 0, side, side);
    turning.position = CGPointMake(CGRectGetMidX(ring.bounds), CGRectGetMidY(ring.bounds));
    [CATransaction commit];
    IBRainbowTurn(turning);
}
