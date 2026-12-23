// SPDX-License-Identifier: MIT
//
// Recreates the Dynamic Island animations of the reference "hi" video on the
// real island, driven by IBFrames: the measured position and size of every
// shape across the video at 30 fps. Both Settings' demos and real iOS events
// (ringer, mic, recording saved, Siri, music, translate, Do Not Disturb) play
// these measured frames, so the island morphs, overshoots, settles, splits and
// blurs its content in the very same way as the video.
//
// A transparent window just above the island's draws the island's black shape,
// the scene's content and the measured companion circle / orange mic dot, and
// publishes the island's level and edges through Island14's own state
// notification so every status bar icon (clock, signal, Wi-Fi, battery) dodges
// the island frame by frame and is never covered by it.
#import "Extras.h"
#import "Keys.h"
#import "ShowDraw.h"
#import "Rainbow.h"
#import "ShowFrames.h"
#import "Showcase.h"
#import <QuartzCore/QuartzCore.h>
#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - The measured video

static IBMeasuredFrame IBFrameAt(CFTimeInterval videoTime) {
    size_t count = 0;
    const IBMeasuredFrame *frames = IBVideoFrames(&count);
    if (count == 0) {
        return (IBMeasuredFrame){0};
    }
    if (videoTime <= frames[0].t) {
        return frames[0];
    }
    for (size_t i = 1; i < count; i++) {
        if (videoTime <= frames[i].t) {
            const IBMeasuredFrame *a = &frames[i - 1], *b = &frames[i];
            CGFloat p = (videoTime - a->t) / MAX(b->t - a->t, 0.0001);
            IBMeasuredFrame f = *a;
#define MIX(field) f.field = a->field + (b->field - a->field) * p
            MIX(x0); MIX(y0); MIX(x1); MIX(y1);
            MIX(cx0); MIX(cy0); MIX(cx1); MIX(cy1);
            MIX(ox); MIX(oy);
#undef MIX
            f.content = p < 0.5 ? a->content : b->content;
            f.banner = p < 0.5 ? a->banner : b->banner;
            return f;
        }
    }
    return frames[count - 1];
}

// Where each scene sits inside the 47-second video, and where a still-running
// real activity holds while its compact shape stays on screen.
static const struct {
    IBShow show;
    float from, to, hold;
} IBShowWindows[] = {
    { IBShowRing,        0.00,  2.60,  0.00 },
    { IBShowSilent,      2.55,  5.60,  0.00 },
    { IBShowDND,         5.60,  9.40,  0.00 },
    { IBShowVoiceMemo,   9.40, 15.00, 13.50 },
    { IBShowSaved,      15.00, 20.80, 17.50 },
    { IBShowSiri,       20.80, 28.20, 24.80 },
    { IBShowMusic,      28.20, 33.60, 32.40 },
    { IBShowTranslate,  33.60, 45.35, 44.20 },
    { (IBShow)99,       45.30, 47.00,  0.00 }, // the video's own final collapse
};

static BOOL IBWindowFor(IBShow show, float *from, float *to, float *hold) {
    for (size_t i = 0; i < sizeof(IBShowWindows) / sizeof(IBShowWindows[0]); i++) {
        if (IBShowWindows[i].show == show) {
            *from = IBShowWindows[i].from;
            *to = IBShowWindows[i].to;
            *hold = IBShowWindows[i].hold;
            return YES;
        }
    }
    return NO;
}

static IBShowCompanion IBCompanionKind(IBShowContent content) {
    if (content == IBShowContentSavedCompact) {
        return IBShowCompanionWhite;
    }
    return (content == IBShowContentMemoCompact || content == IBShowContentSiriCompact ||
            content == IBShowContentMusicCompact) ? IBShowCompanionRed : IBShowCompanionNone;
}

#pragma mark - Canvas and content views

@interface IBShowCanvas : UIView
@property (nonatomic, strong) CALayer *pillRing;
@property (nonatomic, strong) CALayer *companionRing;
@property (nonatomic) BOOL rainbow;
@property (nonatomic) CGRect pill;
@property (nonatomic) CGRect companion;
@property (nonatomic) BOOL hasCompanion;
@property (nonatomic) IBShowCompanion companionKind;
@property (nonatomic) BOOL orangeDot;
@property (nonatomic) CGPoint orangePoint;
@property (nonatomic) BOOL dndBanner;
@property (nonatomic) CGFloat scale;
@end

@implementation IBShowCanvas

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.pillRing = [CALayer layer];
        self.companionRing = [CALayer layer];
        [self.layer addSublayer:self.pillRing];
        [self.layer addSublayer:self.companionRing];
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    UIColor *fill = [IBIslandColor() ?: UIColor.blackColor colorWithAlphaComponent:IBIslandOpacity()];
    CGContextRef context = UIGraphicsGetCurrentContext();
    IBShowDrawShape(context, self.pill, self.companion, self.companionKind,
                    self.hasCompanion, self.dndBanner, self.scale, fill);
    if (self.orangeDot) {
        IBShowDrawOrange(context, self.orangePoint, self.scale);
    }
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
    if (context != NULL) {
        IBShowDrawContent(context, self.bounds, self.content, self.time, self.scale);
    }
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
static CFTimeInterval IBSceneBegan = 0;
static uint64_t IBPublishedState = UINT64_MAX;
static BOOL IBHolding = NO;          // keep the active state until iOS clears the event
static IBShow IBLastPlayed = 0;
static CFTimeInterval IBLastPlayedAt = 0;
static NSString *IBLastScene = nil;
static NSString *IBLastEvent = nil;
static IBShowContent IBShownContent = IBShowContentNone, IBPrevContent = IBShowContentNone;
static CFTimeInterval IBContentChangedAt = -10;
static BOOL IBLastWide = NO;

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

static void IBPublishState(uint64_t level, BOOL split, CGRect island) {
    uint64_t state = (uint64_t)level;
    if (split) {
        state |= 1 << 2; // IBSplitFlag
    }
    state |= (uint64_t)MIN(MAX(round(CGRectGetMinX(island)), 0), 0x7FF) << 16;
    state |= (uint64_t)MIN(MAX(round(CGRectGetMaxX(island)), 0), 0x7FF) << 27;
    state |= (uint64_t)MIN(MAX(round(CGRectGetMinY(island)), 0), 0x7FF) << 38;
    state |= (uint64_t)MIN(MAX(round(CGRectGetMaxY(island)), 0), 0x7FF) << 49;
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
    IBShownContent = IBPrevContent = IBShowContentNone;
    IBLastWide = NO;
    IBWindow.hidden = YES;
    IBCanvas.pillRing.hidden = YES;
    IBCanvas.companionRing.hidden = YES;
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
    CFTimeInterval elapsed = now - IBSceneBegan;
    CFTimeInterval videoTime = elapsed;
    if (IBPlaying != IBShowSequence) {
        float from = 0, to = 5.2, hold = 0;
        if (!IBWindowFor(IBPlaying, &from, &to, &hold)) {
            IBStopShow(YES);
            return;
        }
        videoTime = elapsed + from;
        if (videoTime >= to) {
            if (IBHolding && hold > from) {
                videoTime = hold; // still running: stay on its measured compact shape
            } else {
                IBStopShow(YES);
                return;
            }
        }
    } else if (videoTime >= 47.0) {
        IBStopShow(YES);
        return;
    }

    IBMeasuredFrame f = IBFrameAt(videoTime);
    f.content = IBVideoContentAt((float)videoTime); // exact scene content of this video frame
    CGRect base = IBBaseIsland();
    CGFloat W = base.size.width, H = base.size.height;
    CGFloat midX = CGRectGetMidX(base), top = CGRectGetMinY(base);
    CGFloat scale = W / IBStockWidth; // content keeps the video's proportions

    CGRect pill = CGRectMake(midX + f.x0 * W, top + f.y0 * H,
                             (f.x1 - f.x0) * W, (f.y1 - f.y0) * H);
    BOOL hasCompanion = f.cx1 > f.cx0;
    CGRect companion = hasCompanion
        ? CGRectMake(midX + f.cx0 * W, top + f.cy0 * H, (f.cx1 - f.cx0) * W, (f.cy1 - f.cy0) * H)
        : CGRectZero;
    BOOL orangeDot = f.ox >= 0;
    CGPoint orangePoint = CGPointMake(midX + f.ox * W, top + f.oy * H);

    IBCanvas.pill = pill;
    IBCanvas.companion = companion;
    IBCanvas.hasCompanion = hasCompanion;
    IBCanvas.companionKind = IBCompanionKind(f.content);
    IBCanvas.orangeDot = orangeDot;
    IBCanvas.orangePoint = orangePoint;
    IBCanvas.dndBanner = f.banner != 0;
    IBCanvas.scale = scale;
    // Keep the user's rainbow border around the measured island too, since
    // iOS's own island is masked away while these frames are playing.
    BOOL rainbow = IBSettingBool(kIBRainbow) && !IBNewFeaturesOff();
    IBCanvas.rainbow = rainbow;
    if (rainbow) {
        NSArray *colors = IBRainbowColors(IBSetting(kIBRingStyle), IBSetting(kIBRingColor));
        CAGradientLayer *turning = (CAGradientLayer *)IBCanvas.pillRing.sublayers.firstObject;
        if (![turning.colors isEqualToArray:colors]) {
            [IBCanvas.pillRing removeFromSuperlayer];
            [IBCanvas.companionRing removeFromSuperlayer];
            IBCanvas.pillRing = IBRainbowLayer(colors);
            IBCanvas.companionRing = IBRainbowLayer(colors);
            [IBCanvas.layer addSublayer:IBCanvas.pillRing];
            [IBCanvas.layer addSublayer:IBCanvas.companionRing];
        }
        IBRainbowPlace(IBCanvas.pillRing, pill, pill.size.height / 2);
        IBCanvas.pillRing.hidden = NO;
        if (hasCompanion) {
            IBRainbowPlace(IBCanvas.companionRing, companion, companion.size.height / 2);
            IBCanvas.companionRing.hidden = NO;
        } else {
            IBCanvas.companionRing.hidden = YES;
        }
    } else {
        IBCanvas.pillRing.hidden = YES;
        IBCanvas.companionRing.hidden = YES;
    }
    [IBCanvas setNeedsDisplay];

    // Content comes into focus as the shape changes: blur out the old, then
    // blur in the new, as the video does on every transition.
    if (f.content != IBShownContent) {
        IBPrevContent = IBShownContent;
        IBShownContent = f.content;
        IBContentChangedAt = now;
    }
    CFTimeInterval since = now - IBContentChangedAt;
    const NSTimeInterval focus = IBSettingBool(kIBBlur) ? 0.36 : 0.12;
    CGFloat fade = MIN(1, since / focus);
    CGFloat blurOutEnd = 0.35;
    IBShowContent showA = IBShowContentNone, showB = f.content;
    CGFloat alphaA = 0, alphaB = 1, blurA = 0, blurB = 0;
    BOOL cross = IBPrevContent != IBShowContentNone && fade < 1;
    if (cross && fade < blurOutEnd) {
        showA = IBPrevContent;
        alphaA = 1 - fade / blurOutEnd;
        blurA = (fade / blurOutEnd) * 12;
        alphaB = 0;
        blurB = 10;
    } else {
        alphaB = cross ? (fade - blurOutEnd) / (1 - blurOutEnd) : fade;
        blurB = (1 - alphaB) * (IBSettingBool(kIBBlur) ? 12 : 0);
    }
    if (showA != IBShowContentNone && alphaA > 0.01) {
        IBContentA.frame = pill;
        IBContentA.content = showA;
        IBContentA.time = videoTime;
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
        IBContentB.time = videoTime;
        IBContentB.scale = scale;
        IBContentB.alpha = alphaB;
        IBSetBlur(IBContentB, blurB * scale);
        [IBContentB setNeedsDisplay];
    } else {
        IBContentB.alpha = 0;
        IBSetBlur(IBContentB, 0);
    }

    // Tell the status bars exactly what we are drawing right now, so the clock,
    // signal, Wi-Fi and battery dodge it instead of being covered by it.
    // The status bar's icons are laid out by SpringBoard around the stock
    // island; pass the shape we are drawing so they dodge it frame by frame,
    // never moving back into the island's space while it is wider than stock.
    BOOL wide = pill.size.width > W * 1.28 || pill.size.height > H * 1.45;
    uint64_t level = wide ? 2
                       : (f.content == IBShowContentIdleDot || f.content == IBShowContentNone)
                             ? 0 : 1;
    // Publish the whole shape we are drawing, including the bare island and
    // its companion, so the clock, signal, Wi-Fi and battery dodge its exact
    // edges every single frame and are never covered by it.
    CGRect area = CGRectUnion(pill, base);
    if (hasCompanion) {
        area = CGRectUnion(area, companion);
    }
    IBPublishState(level, hasCompanion, area);

    if (wide != IBLastWide) {
        IBLastWide = wide;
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
    IBVisible = YES;
    IBHolding = NO;
    IBPublishedState = UINT64_MAX;
    IBShownContent = IBPrevContent = IBShowContentNone;
    IBContentChangedAt = -10;
    IBLastWide = NO;
    IBLastPlayed = show;
    IBLastPlayedAt = CACurrentMediaTime();
    IBSceneBegan = IBLastPlayedAt;
    IBWindow.windowLevel = IBStatusBarLevel() - 1;
    IBWindow.hidden = NO;
    IBSetHiddenIsland(YES); // iOS's island is masked; ours draws in its place
    [IBTicker invalidate];
    static IBShowFollower *follower;
    follower = follower ?: [[IBShowFollower alloc] init];
    IBTicker = [CADisplayLink displayLinkWithTarget:follower selector:@selector(step:)];
    [IBTicker addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    static const struct { IBShow show; const char *name; } names[] = {
        { IBShowRing, "Ring / Silent" }, { IBShowSilent, "Silent" }, { IBShowDND, "DND" },
        { IBShowVoiceMemo, "Ghi âm" }, { IBShowSaved, "Đã lưu" }, { IBShowSiri, "Siri" },
        { IBShowMusic, "Nhạc" }, { IBShowTranslate, "Dịch" }, { IBShowSequence, "Toàn bộ" },
    };
    IBLastScene = @"khác";
    for (size_t i = 0; i < sizeof(names) / sizeof(names[0]); i++) {
        if (names[i].show == show) {
            IBLastScene = @(names[i].name);
        }
    }
    IBStep(IBTicker);
}

BOOL IBShowcaseRunning(void) {
    return IBVisible;
}

void IBHookShowcase(void) {
}

void IBStartShowcase(void) {
    // The showcase window is made on demand, when a scene or event needs it.
}

#pragma mark - Real iOS events

static BOOL IBCanMirror(void) {
    return !IBNewFeaturesOff() && IBSettingBool(kIBMirror);
}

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
        IBPlayShow((IBShow)99); // the video's own measured collapse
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

void IBReportShowcase(NSMutableString *report) {
    [report appendFormat:@"Hoạt ảnh video: %@, đang chạy: %@, giữ theo sự kiện: %@\n",
                         IBLastScene ?: @"chưa bấm", IBVisible ? @"có" : @"không",
                         IBHolding ? @"có" : @"không"];
    if (IBLastEvent != nil) {
        [report appendFormat:@"Sự kiện thật gần nhất: %@\n", IBLastEvent];
    }
}
