// SPDX-License-Identifier: MIT
//
// Recreates the Dynamic Island animations of the reference video on the real
// island: ring / silent / Do Not Disturb, voice memo recording and save, Siri
// "Listening...", music, and live translation, with the same icons, colors,
// blurred crossfades, split companion circle and status bar dodging.
//
// A transparent window just above the island's draws the island's black shape
// and the scene's content, and publishes the island's level and edges through
// Island14's own state notification so every status bar dodges it as it morphs.
// Settings' preview calls IBShowDrawContent with the same drawing code.
#import "Extras.h"
#import "Keys.h"
#import "ShowDraw.h"
#import "Showcase.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - Choreography

typedef NS_ENUM(NSInteger, IBShowShape) {
    IBShapeIdle = 0,
    IBShapeAlert,   // ring, silent, Do Not Disturb
    IBShapeWide,    // full recording, Siri, music, translate
    IBShapeCompact, // compact waveform or check
    IBShapePill,    // small compact icon
};

typedef NS_ENUM(uint64_t, IBShowLevel) {
    IBShowLevelIdle = 0,
    IBShowLevelCompact = 1,
    IBShowLevelOpen = 2,
};

typedef struct {
    CFTimeInterval at;
    CFTimeInterval morph;
    IBShowShape shape;
    IBShowContent content;
    IBShowCompanion companion;
    BOOL orangeDot;
    BOOL dndBanner;
    IBShowLevel level;
} IBShowBeat;

#define IB_BEAT(at, morph, shape, content, companion, orange, dnd, level) \
    { at, morph, shape, content, companion, orange, dnd, level }

static const IBShowBeat IBShowRingBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.80, 0.42, IBShapeAlert, IBShowContentRing, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(2.40, 0.28, IBShapeAlert, IBShowContentSilent, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(3.60, 0.24, IBShapeAlert, IBShowContentNone, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(3.95, 0.38, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowRingDuration = 5.2;

static const IBShowBeat IBShowSilentBeats[] = {
    IB_BEAT(0.00, 0.32, IBShapeAlert, IBShowContentSilent, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(1.20, 0.24, IBShapeAlert, IBShowContentNone, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(1.55, 0.38, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowSilentDuration = 2.8;

static const IBShowBeat IBShowDNDBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.40, IBShapeAlert, IBShowContentDND, IBShowCompanionNone, NO, YES, IBShowLevelCompact),
    IB_BEAT(3.30, 0.24, IBShapeAlert, IBShowContentNone, IBShowCompanionNone, NO, YES, IBShowLevelCompact),
    IB_BEAT(3.65, 0.40, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowDNDDuration = 4.6;

static const IBShowBeat IBShowVoiceMemoBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentVoiceMemo, IBShowCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(3.20, 0.40, IBShapeCompact, IBShowContentMemoCompact, IBShowCompanionRed, YES, NO, IBShowLevelCompact),
    IB_BEAT(5.10, 0.35, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowVoiceMemoDuration = 5.8;

static const IBShowBeat IBShowSavedBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.50, 0.38, IBShapeCompact, IBShowContentSavedCompact, IBShowCompanionRed, YES, NO, IBShowLevelCompact),
    IB_BEAT(1.90, 0.40, IBShapeCompact, IBShowContentSavedWide, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(3.15, 0.38, IBShapeCompact, IBShowContentSavedCompact, IBShowCompanionRed, NO, NO, IBShowLevelCompact),
    IB_BEAT(4.90, 0.35, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowSavedDuration = 5.6;

static const IBShowBeat IBShowSiriBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentSiri, IBShowCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(3.80, 0.40, IBShapePill, IBShowContentSiriCompact, IBShowCompanionRed, YES, NO, IBShowLevelCompact),
    IB_BEAT(7.80, 0.40, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowSiriDuration = 8.6;

static const IBShowBeat IBShowMusicBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentMusic, IBShowCompanionNone, NO, NO, IBShowLevelOpen),
    IB_BEAT(2.70, 0.38, IBShapePill, IBShowContentMusicCompact, IBShowCompanionRed, NO, NO, IBShowLevelCompact),
    IB_BEAT(4.50, 0.24, IBShapePill, IBShowContentNone, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(4.90, 0.35, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowMusicDuration = 5.6;

// Short collapse played when a real iOS activity ends while we were holding it.
static const IBShowBeat IBShowCollapseBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeCompact, IBShowContentNone, IBShowCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(0.02, 0.36, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowCollapseDuration = 0.42;

static const IBShowBeat IBShowTranslateBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentTranslateListening, IBShowCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(3.40, 0.28, IBShapeWide, IBShowContentTranslateSwapped, IBShowCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(5.20, 0.38, IBShapeWide, IBShowContentTranslateText, IBShowCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(12.40, 0.35, IBShapeIdle, IBShowContentIdleDot, IBShowCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowTranslateDuration = 13.6;

typedef struct {
    const IBShowBeat *beats;
    NSUInteger count;
    CFTimeInterval duration;
} IBShowScript;

static IBShowScript IBShowScriptFor(IBShow show) {
    switch (show) {
        case IBShowRing:
            return (IBShowScript){IBShowRingBeats, sizeof(IBShowRingBeats) / sizeof(IBShowBeat), IBShowRingDuration};
        case IBShowSilent:
            return (IBShowScript){IBShowSilentBeats, sizeof(IBShowSilentBeats) / sizeof(IBShowBeat), IBShowSilentDuration};
        case IBShowDND:
            return (IBShowScript){IBShowDNDBeats, sizeof(IBShowDNDBeats) / sizeof(IBShowBeat), IBShowDNDDuration};
        case IBShowVoiceMemo:
            return (IBShowScript){IBShowVoiceMemoBeats, sizeof(IBShowVoiceMemoBeats) / sizeof(IBShowBeat), IBShowVoiceMemoDuration};
        case IBShowSaved:
            return (IBShowScript){IBShowSavedBeats, sizeof(IBShowSavedBeats) / sizeof(IBShowBeat), IBShowSavedDuration};
        case IBShowSiri:
            return (IBShowScript){IBShowSiriBeats, sizeof(IBShowSiriBeats) / sizeof(IBShowBeat), IBShowSiriDuration};
        case IBShowMusic:
            return (IBShowScript){IBShowMusicBeats, sizeof(IBShowMusicBeats) / sizeof(IBShowBeat), IBShowMusicDuration};
        case IBShowTranslate:
            return (IBShowScript){IBShowTranslateBeats, sizeof(IBShowTranslateBeats) / sizeof(IBShowBeat), IBShowTranslateDuration};
        case (IBShow)99:
            return (IBShowScript){IBShowCollapseBeats, sizeof(IBShowCollapseBeats) / sizeof(IBShowBeat), IBShowCollapseDuration};
        default:
            return (IBShowScript){IBShowRingBeats, sizeof(IBShowRingBeats) / sizeof(IBShowBeat), IBShowRingDuration};
    }
}

// The whole reference video, in order and at its own pace.
static const IBShow IBShowSequenceOrder[] = {
    IBShowRing, IBShowDND, IBShowVoiceMemo, IBShowSaved, IBShowSiri, IBShowMusic, IBShowTranslate,
};

#pragma mark - Window and view

@interface IBShowCanvas : UIView
@property (nonatomic) CGRect pill;
@property (nonatomic) CGRect companion;
@property (nonatomic) BOOL hasCompanion;
@property (nonatomic) IBShowCompanion companionKind;
@property (nonatomic) BOOL orangeDot;
@property (nonatomic) BOOL dndBanner;
@property (nonatomic) CGFloat scale;
@end

@implementation IBShowCanvas

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    UIColor *fill = [IBIslandColor() ?: UIColor.blackColor colorWithAlphaComponent:IBIslandOpacity()];
    IBShowDrawShape(UIGraphicsGetCurrentContext(), self.pill, self.companion, self.companionKind,
                    self.hasCompanion, self.orangeDot, self.dndBanner, self.scale, fill);
}

@end

@interface IBShowContentView : UIView
@property (nonatomic) IBShowContent content;
@property (nonatomic) CFTimeInterval time;
@property (nonatomic) CGFloat scale;
@end

@implementation IBShowContentView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) {
        return;
    }
    IBShowDrawContent(context, self.bounds, self.content, self.time, self.scale);
}

@end

@interface IBShowController : UIViewController
@end

@implementation IBShowController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (BOOL)shouldAutorotate { return NO; }
- (BOOL)_canShowWhileLocked { return YES; }
@end

@interface IBShowWindow : UIWindow
@end

@implementation IBShowWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)_isSecure { return YES; }
@end

static IBShowWindow *IBWindow;
static IBShowCanvas *IBCanvas;
static IBShowContentView *IBContentA;
static IBShowContentView *IBContentB;
static CADisplayLink *IBTicker;
static BOOL IBVisible = NO;
static IBShow IBPlaying = IBShowRing;
static NSUInteger IBPlayIndex = 0;   // which part of the sequence
static CFTimeInterval IBSceneBegan = 0;
static uint64_t IBPublishedState = UINT64_MAX;
static IBShowShape IBLastShape = IBShapeIdle;
static NSString *IBLastScene = nil;
static BOOL IBHolding = NO;          // keep the active state until iOS clears the event
static IBShow IBLastPlayed = 0;
static CFTimeInterval IBLastPlayedAt = 0;
static NSString *IBLastEvent = nil;

static void IBSetBlur(UIView *view, CGFloat radius) {
    CALayer *layer = view.layer;
    if (radius < 0.3) {
        if (layer.filters.count > 0) {
            layer.filters = nil;
        }
        return;
    }
    Class filterClass = objc_getClass("CAFilter");
    id filter = [filterClass respondsToSelector:@selector(filterWithType:)]
                    ? ((id (*)(id, SEL, id))objc_msgSend)(filterClass, @selector(filterWithType:), @"gaussianBlur")
                    : nil;
    if (filter == nil) {
        return;
    }
    [filter setValue:@(radius) forKey:@"inputRadius"];
    layer.filters = @[filter];
}

static BOOL IBMakeWindow(void) {
    if (IBWindow != nil) {
        return YES;
    }
    UIWindowScene *scene = IBIslandScene();
    if (scene == nil) {
        return NO;
    }
    IBWindow = [[IBShowWindow alloc] initWithWindowScene:scene];
    IBWindow.frame = UIScreen.mainScreen.bounds;
    IBWindow.backgroundColor = UIColor.clearColor;
    IBWindow.userInteractionEnabled = NO;
    IBWindow.hidden = YES;
    IBWindow.rootViewController = [[IBShowController alloc] init];
    IBCanvas = [[IBShowCanvas alloc] initWithFrame:IBWindow.bounds];
    IBContentA = [[IBShowContentView alloc] initWithFrame:CGRectZero];
    IBContentB = [[IBShowContentView alloc] initWithFrame:CGRectZero];
    [IBCanvas addSubview:IBContentA];
    [IBCanvas addSubview:IBContentB];
    [IBWindow.rootViewController.view addSubview:IBCanvas];
    return YES;
}

// The bare island's rectangle on screen, with the user's width, scale and shift.
static CGRect IBBaseIsland(void) {
    CGFloat width = IBIslandBareWidth();
    if (width < 20) {
        width = IBStockWidth * IBWidthScale();
    }
    CGFloat scale = IBIslandScale();
    width *= scale;
    CGFloat height = IBStockHeight * scale;
    CGPoint shift = IBIslandShift();
    CGFloat centerX = CGRectGetMidX(UIScreen.mainScreen.bounds) + shift.x;
    return CGRectMake(centerX - width / 2, IBStockTop + shift.y, width, height);
}

static CGSize IBShapeSize(IBShowShape shape, CGFloat width, CGFloat height) {
    switch (shape) {
        case IBShapeAlert: return CGSizeMake(width * 1.68, height * 1.18);
        case IBShapeWide: return CGSizeMake(width * 2.22, height * 2.75);
        case IBShapeCompact: return CGSizeMake(width * 1.58, height * 1.18);
        case IBShapePill: return CGSizeMake(width * 0.98, height);
        default: return CGSizeMake(width, height);
    }
}

static CGFloat IBEase(CFTimeInterval progress, BOOL expanding) {
    CGFloat p = MIN(MAX(progress, 0), 1);
    if (expanding) {
        // Slight overshoot as the island springs open, like iOS's aperture.
        return 1 - exp(-5.5 * p) * cos(7.2 * p);
    }
    return 1 - exp(-6.0 * p) * (1 + 0.8 * p);
}

static CGFloat IBShowCompanionColorAlpha(IBShowCompanion kind) {
    return kind == IBShowCompanionNone ? 0 : 1;
}

static void IBPublishState(IBShowLevel level, BOOL split, CGRect island) {
    uint64_t state = (uint64_t)level;
    if (split) {
        state |= 1 << 2; // IBSplitFlag
    }
    state |= (uint64_t)MIN(MAX(floor(CGRectGetMinX(island)), 0), 0x7FF) << 16;
    state |= (uint64_t)MIN(MAX(ceil(CGRectGetMaxX(island)), 0), 0x7FF) << 27;
    state |= (uint64_t)MIN(MAX(floor(CGRectGetMinY(island)), 0), 0x7FF) << 38;
    state |= (uint64_t)MIN(MAX(ceil(CGRectGetMaxY(island)), 0), 0x7FF) << 49;
    if (!IBSettingBool(kIBIcons)) {
        state |= 1ULL << 60; // IBStayFlag
    }
    if (!IBSettingBool(kIBBlur) || IBNewFeaturesOff()) {
        state |= 1ULL << 61; // IBSharpFlag
    }
    if (state != IBPublishedState) {
        IBPublishedState = state;
        IBPublishShowcase(state);
    }
}

static void IBStep(CADisplayLink *link);

@interface IBShowFollower : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation IBShowFollower
- (void)step:(CADisplayLink *)link {
    IBStep(link);
}
@end

static void IBStopShow(BOOL restore) {
    [IBTicker invalidate];
    IBTicker = nil;
    IBVisible = NO;
    IBHolding = NO;
    IBPublishedState = UINT64_MAX;
    IBWindow.hidden = YES;
    IBSetBlur(IBContentA, 0);
    IBSetBlur(IBContentB, 0);
    IBContentA.alpha = 0;
    IBContentB.alpha = 0;
    if (restore) {
        IBCheckHidden();
        IBRepublish();
        IBUpdateIslandSoon();
    }
}

static void IBStep(CADisplayLink *link) {
    if (!IBVisible) {
        return;
    }
    CFTimeInterval now = CACurrentMediaTime();
    CFTimeInterval clock = now - IBSceneBegan;
    CFTimeInterval elapsed = clock;
    IBShowScript script;
    if (IBPlaying == IBShowSequence) {
        script = IBShowScriptFor(IBShowSequenceOrder[MIN(IBPlayIndex,
                                                          sizeof(IBShowSequenceOrder) / sizeof(IBShow) - 1)]);
        if (elapsed >= script.duration) {
            IBPlayIndex++;
            if (IBPlayIndex >= sizeof(IBShowSequenceOrder) / sizeof(IBShow)) {
                IBStopShow(YES);
                return;
            }
            IBSceneBegan = CACurrentMediaTime();
            elapsed = 0;
            script = IBShowScriptFor(IBShowSequenceOrder[IBPlayIndex]);
        }
    } else {
        script = IBShowScriptFor(IBPlaying);
        if (elapsed >= script.duration) {
            if (IBHolding) {
                // A real activity is still going: stay on its last active beat
                // with the waveform still moving, until iOS clears it.
                CFTimeInterval holdAt = 0;
                for (NSUInteger i = 0; i < script.count; i++) {
                    if (script.beats[i].content != IBShowContentIdleDot &&
                        script.beats[i].content != IBShowContentNone) {
                        holdAt = script.beats[i].at + script.beats[i].morph + 0.001;
                    }
                }
                elapsed = holdAt;
            } else {
                IBStopShow(YES);
                return;
            }
        }
    }

    NSUInteger index = 0;
    for (NSUInteger i = 0; i < script.count; i++) {
        if (elapsed >= script.beats[i].at) {
            index = i;
        }
    }
    IBShowBeat previous = index > 0 ? script.beats[index - 1] : script.beats[0];
    IBShowBeat current = script.beats[index];
    CFTimeInterval morph = current.morph > 0 ? current.morph : 0.001;
    CGFloat progress = index == 0 ? 1 : MIN(MAX((elapsed - current.at) / morph, 0), 1);

    CGRect base = IBBaseIsland();
    // Content is sized against the island's width (125 pt on a 14 Pro), so the
    // icons and text keep the video's proportions at any width setting.
    CGFloat scale = base.size.width / IBStockWidth;
    CGSize fromSize = IBShapeSize(index == 0 ? current.shape : previous.shape,
                                  base.size.width, base.size.height);
    CGSize toSize = IBShapeSize(current.shape, base.size.width, base.size.height);
    BOOL expanding = toSize.width * toSize.height >= fromSize.width * fromSize.height;
    CGFloat ease = IBEase(progress, expanding);
    CGFloat width = fromSize.width + (toSize.width - fromSize.width) * ease;
    CGFloat height = fromSize.height + (toSize.height - fromSize.height) * ease;
    CGFloat centerX = CGRectGetMidX(base);
    CGFloat top = CGRectGetMinY(base) - MAX(0, height - base.size.height) * 0.14;
    CGRect pill = CGRectMake(centerX - width / 2, top, width, height);

    // The separate circle pops out beside the pill when an activity splits it.
    CGFloat companionProgress = index == 0 ? IBShowCompanionColorAlpha(current.companion)
                                           : IBShowCompanionColorAlpha(current.companion) * IBEase(progress, YES);
    CGFloat companionSize = base.size.height * 1.05;
    CGRect companion = CGRectMake(CGRectGetMaxX(pill) + base.size.width * 0.08,
                                  CGRectGetMidY(pill) - companionSize / 2,
                                  companionSize, companionSize);
    BOOL hasCompanion = companionProgress > 0.05 && current.companion != IBShowCompanionNone;

    IBCanvas.pill = pill;
    IBCanvas.companion = companion;
    IBCanvas.hasCompanion = hasCompanion;
    IBCanvas.companionKind = current.companion;
    IBCanvas.orangeDot = current.orangeDot && progress > 0.35;
    IBCanvas.dndBanner = current.dndBanner;
    IBCanvas.scale = scale;
    [IBCanvas setNeedsDisplay];

    // Content comes into focus as the shape changes: blur out the old, then
    // blur in the new, as the reference video does on every transition.
    CGFloat blurOutEnd = 0.32;
    IBShowContent showA = IBShowContentNone, showB = current.content;
    CGFloat alphaA = 0, alphaB = 1, blurA = 0, blurB = 0;
    BOOL changing = index > 0 && previous.content != current.content;
    if (changing && progress < blurOutEnd) {
        showA = previous.content;
        alphaA = 1 - progress / blurOutEnd;
        blurA = (progress / blurOutEnd) * 12;
        alphaB = 0;
        blurB = 10;
    } else if (changing || (index == 0 && current.morph > 0)) {
        CGFloat into = changing ? (progress - blurOutEnd) / (1 - blurOutEnd) : progress;
        alphaB = MIN(MAX(into, 0), 1);
        blurB = (1 - alphaB) * 12;
    }
    if (showA != IBShowContentNone && alphaA > 0.01) {
        IBContentA.frame = pill;
        IBContentA.content = showA;
        IBContentA.time = clock;
        IBContentA.scale = scale;
        IBContentA.alpha = alphaA;
        IBSetBlur(IBContentA, blurA * scale);
        [IBContentA setNeedsDisplay];
    } else {
        IBContentA.alpha = 0;
        IBSetBlur(IBContentA, 0);
    }
    if (showB != IBShowContentNone && alphaB > 0.01) {
        IBContentB.frame = pill;
        IBContentB.content = showB;
        IBContentB.time = clock;
        IBContentB.scale = scale;
        IBContentB.alpha = alphaB;
        IBSetBlur(IBContentB, blurB * scale);
        [IBContentB setNeedsDisplay];
    } else {
        IBContentB.alpha = 0;
        IBSetBlur(IBContentB, 0);
    }

    // Tell the status bars to dodge the shape we are drawing right now.
    CGRect area = pill;
    if (hasCompanion) {
        area = CGRectUnion(area, companion);
    }
    if (IBCanvas.orangeDot) {
        area = CGRectUnion(area, CGRectMake(CGRectGetMaxX(area), CGRectGetMidY(pill) - 6 * scale,
                                            14 * scale, 12 * scale));
    }
    IBShowLevel level = current.level;
    if (index > 0 && expanding) {
        level = progress > 0.15 ? current.level : previous.level;
    } else if (index > 0 && !expanding) {
        level = progress < 0.65 ? previous.level : current.level;
    }
    IBPublishState(level, hasCompanion, area);

    // A light buzz whenever the island takes a new shape, as on a real tap.
    if (current.shape != IBLastShape && index > 0 && progress > 0.02) {
        IBLastShape = current.shape;
        if (IBSettingBool(kIBShowHaptic) && IBSettingBool(kIBHaptic)) {
            UIImpactFeedbackGenerator *haptic =
                [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [haptic impactOccurred];
        }
    }
}

void IBPlayShow(IBShow show) {
    if (IBNewFeaturesOff() || !IBMakeWindow()) {
        return;
    }
    IBPlaying = show;
    IBPlayIndex = 0;
    IBVisible = YES;
    IBHolding = NO;
    IBLastPlayed = show;
    IBLastPlayedAt = CACurrentMediaTime();
    IBPublishedState = UINT64_MAX;
    IBLastShape = IBShapeIdle;
    IBSceneBegan = CACurrentMediaTime();
    IBWindow.windowLevel = IBApertureLevel() + 2;
    IBWindow.hidden = NO;
    IBCheckHidden(); // keep the real island visible behind the recreation
    [IBTicker invalidate];
    static IBShowFollower *follower;
    follower = follower ?: [[IBShowFollower alloc] init];
    IBTicker = [CADisplayLink displayLinkWithTarget:follower selector:@selector(step:)];
    [IBTicker addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    IBLastScene = [NSString stringWithFormat:@"%llu", (uint64_t)show];
    IBStep(IBTicker);
}

BOOL IBShowcaseRunning(void) {
    return IBVisible;
}

void IBHookShowcase(void) {
}

void IBStartShowcase(void) {
    // The showcase window is made on demand, when Settings asks for a scene.
}

void IBReportShowcase(NSMutableString *report) {
    [report appendFormat:@"Hoạt ảnh video: %@, đang chạy: %@, giữ theo sự kiện: %@\n",
                         IBLastScene ?: @"chưa bấm", IBVisible ? @"có" : @"không",
                         IBHolding ? @"có" : @"không"];
    if (IBLastEvent != nil) {
        [report appendFormat:@"Sự kiện thật gần nhất: %@\n", IBLastEvent];
    }
}

#pragma mark - Real iOS events

static BOOL IBCanMirror(void) {
    return !IBNewFeaturesOff() && IBSettingBool(kIBMirror);
}

// Plays a scene in response to a real event, without restarting the same scene
// on every layout pass while iOS is presenting it.
static void IBPlayForEvent(IBShow show, BOOL hold) {
    CFTimeInterval now = CACurrentMediaTime();
    if (IBVisible && show == IBLastPlayed && now - IBLastPlayedAt < 0.9) {
        IBHolding = IBHolding || hold;
        return;
    }
    IBPlayShow(show);
    IBHolding = hold;
}

static void IBCollapseHeld(void) {
    if (IBVisible && IBHolding) {
        IBPlayShow((IBShow)99); // short collapse, then hand back to iOS
    }
}

void IBObserveElement(id controller) {
    if (!IBCanMirror()) {
        return;
    }
    if (controller == nil) {
        IBCollapseHeld();
        return;
    }
    NSString *info = NSStringFromClass([controller class]);
    @try {
        id element = [controller valueForKey:@"element"];
        if (element != nil) {
            info = [info stringByAppendingFormat:@" %@", NSStringFromClass([element class])];
        }
        id identifier = [controller valueForKey:@"elementIdentifier"] ?: [element valueForKey:@"identifier"];
        if ([identifier isKindOfClass:NSString.class]) {
            info = [info stringByAppendingFormat:@" %@", identifier];
        }
    } @catch (NSException *exception) {
    }
    NSString *name = info.lowercaseString;
    IBShow show = 0;
    BOOL hold = NO;
    if ([name containsString:@"siri"] || [name containsString:@"assistant"] ||
        [name containsString:@"dictation"] || [name containsString:@"voicetrigger"]) {
        show = IBShowSiri; hold = YES;
    } else if ([name containsString:@"translate"]) {
        show = IBShowTranslate; hold = YES;
    } else if ([name containsString:@"voicememo"] || [name containsString:@"audiorecord"] ||
               [name containsString:@"recording"]) {
        show = IBShowVoiceMemo; hold = YES;
    } else if ([name containsString:@"music"] || [name containsString:@"nowplaying"] ||
               [name containsString:@"mediaplayback"]) {
        show = IBShowMusic; hold = YES;
    } else if ([name containsString:@"replaykit"] || [name containsString:@"screenrecord"] ||
               [name containsString:@"capture"] || [name containsString:@"saved"]) {
        show = IBShowSaved; hold = NO;
    } else if ([name containsString:@"donotdisturb"] || [name containsString:@"focusmode"]) {
        show = IBShowDND; hold = NO;
    } else if ([name containsString:@"ringer"] || [name containsString:@"mute"]) {
        show = IBShowRing; hold = NO;
    }
    if (show != 0) {
        IBLastEvent = name;
        IBPlayForEvent(show, hold);
    }
}

void IBObserveRinger(BOOL muted) {
    if (!IBCanMirror()) {
        return;
    }
    IBLastEvent = muted ? @"ringer silent" : @"ringer ring";
    IBPlayForEvent(muted ? IBShowSilent : IBShowRing, NO);
}

void IBObserveSensor(BOOL visible, BOOL mic) {
    if (!IBCanMirror()) {
        return;
    }
    if (visible && mic) {
        IBLastEvent = @"microphone";
        IBPlayForEvent(IBShowVoiceMemo, YES);
    } else if (!visible) {
        IBCollapseHeld();
    }
}

void IBObserveSaved(void) {
    if (!IBCanMirror()) {
        return;
    }
    IBLastEvent = @"recording saved";
    IBPlayForEvent(IBShowSaved, NO);
}
