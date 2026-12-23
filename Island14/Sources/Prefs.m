// SPDX-License-Identifier: MIT
//
// Island14's page in Settings: a live preview of the island, and what the
// tweak reads (Keys.h). The island switch changes MobileGestalt itself, as the
// package does when installed (Cache.m).
#import "Cache.h"
#import "Keys.h"
#import "Rainbow.h"
#import "ShowDraw.h"
#import <LocalAuthentication/LocalAuthentication.h>
#import <UIKit/UIKit.h>
#import <math.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - Of Preferences.framework

typedef NS_ENUM(NSInteger, PSCellType) {
    PSGroupCell = 0,
    PSLinkCell = 1,
    PSStaticTextCell = 7,
    PSSwitchCell = 6,
    PSButtonCell = 13,
};

@interface PSSpecifier : NSObject
@property (nonatomic, retain) NSString *name;
@property (nonatomic) SEL buttonAction;
+ (instancetype)preferenceSpecifierNamed:(NSString *)name
                                  target:(id)target
                                     set:(SEL)set
                                     get:(SEL)get
                                  detail:(Class)detail
                                    cell:(PSCellType)cell
                                    edit:(Class)edit;
+ (instancetype)groupSpecifierWithName:(NSString *)name;
- (id)propertyForKey:(NSString *)key;
- (void)setProperty:(id)property forKey:(NSString *)key;
@end

@interface PSListController : UIViewController {
    NSMutableArray *_specifiers;
}
- (NSMutableArray *)specifiers;
- (void)reloadSpecifiers;
- (void)reloadSpecifier:(PSSpecifier *)specifier;
- (PSSpecifier *)specifierForID:(NSString *)identifier;
- (UITableView *)table;
@end

@interface PSTableCell : UITableViewCell
- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)identifier
                    specifier:(PSSpecifier *)specifier;
- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier;
@end

#pragma mark - Settings

static NSString *const IBChangedNotification = @"IBSettingsChanged"; // within Settings
static NSString *const IBPickRingNotification = @"IBPickRingColor";   // a color of one's own

// As this process has it, without asking cfprefsd; only Settings writes these.
static id IBValue(NSString *key) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, IB_DOMAIN));
    return value ?: IBDefaults()[key];
}

static id IBRead(NSString *key) {
    CFPreferencesAppSynchronize(IB_DOMAIN);
    return IBValue(key);
}

static void IBWrite(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, IB_DOMAIN);
    CFPreferencesAppSynchronize(IB_DOMAIN);
    notify_post(IB_PREFS_NOTIFICATION);
    [NSNotificationCenter.defaultCenter postNotificationName:IBChangedNotification object:key];
}

static UIColor *IBColorFrom(NSString *hex) {
    unsigned rgb = 0;
    if ([hex isKindOfClass:NSString.class] && hex.length == 7) {
        [[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb];
    }
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1];
}

#pragma mark - Pictures

// A row's picture, as Settings draws its own: a symbol on a rounded square.
static UIImage *IBRowIcon(NSString *symbol, UIColor *color) {
    CGSize size = CGSizeMake(29, 29);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [color setFill];
        [[UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, size} cornerRadius:6.5] fill];
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:15 weight:UIImageSymbolWeightSemibold];
        UIImage *image = [[UIImage systemImageNamed:symbol withConfiguration:configuration]
            imageWithTintColor:UIColor.whiteColor
                 renderingMode:UIImageRenderingModeAlwaysOriginal];
        CGSize fit = image.size;
        CGFloat scale = MIN(1, 21 / MAX(fit.width, fit.height));
        fit = CGSizeMake(fit.width * scale, fit.height * scale);
        [image drawInRect:CGRectMake((29 - fit.width) / 2, (29 - fit.height) / 2, fit.width, fit.height)];
    }];
}

// TikTok's note, white with its cyan and red shadows, on black.
static UIImage *IBTikTokIcon(void) {
    CGSize size = CGSizeMake(29, 29);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        [UIColor.blackColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:(CGRect){CGPointZero, size} cornerRadius:6.5] fill];
        UIImageSymbolConfiguration *configuration =
            [UIImageSymbolConfiguration configurationWithPointSize:16 weight:UIImageSymbolWeightBold];
        UIImage *note = [UIImage systemImageNamed:@"music.note" withConfiguration:configuration];
        CGRect middle = CGRectMake((29 - note.size.width) / 2, (29 - note.size.height) / 2, note.size.width,
                                   note.size.height);
        NSArray<NSArray *> *layers = @[
            @[ [UIColor colorWithRed:0.15 green:0.96 blue:0.93 alpha:1], @(-1.2) ],
            @[ [UIColor colorWithRed:1 green:0.17 blue:0.33 alpha:1], @1.2 ],
            @[ UIColor.whiteColor, @0 ],
        ];
        for (NSArray *layer in layers) {
            CGFloat by = [layer[1] doubleValue];
            [[note imageWithTintColor:layer[0] renderingMode:UIImageRenderingModeAlwaysOriginal]
                drawInRect:CGRectOffset(middle, by, by / 2)];
        }
    }];
}

static UIImage *IBSwatch(UIColor *color) {
    CGSize size = CGSizeMake(29, 29);
    return [[[UIGraphicsImageRenderer alloc] initWithSize:size] imageWithActions:^(UIGraphicsImageRendererContext *context) {
        UIBezierPath *circle = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(2, 2, 25, 25)];
        [color setFill];
        [circle fill];
        [UIColor.tertiaryLabelColor setStroke];
        circle.lineWidth = 1.5;
        [circle stroke];
    }];
}

#pragma mark - The preview

// Its height in a table width wide: the phone's top, scaled to fit.
static CGFloat IBPreviewHeight(CGFloat width) {
    return 34 + (width - 32) / UIScreen.mainScreen.bounds.size.width * 110;
}

// This phone's top, with the island as the settings draw it.
@interface IBPreview : UIView
- (void)demo;
- (void)demoShow;
@end

@implementation IBPreview {
    CALayer *_around; // the ring's, all but the notch
    CALayer *_ring;
    CADisplayLink *_demo; // while it runs
    CFTimeInterval _demoBegan;
    int _demoSwells; // felt so far
    CADisplayLink *_show; // while the video's scenes play here
    CFTimeInterval _showBegan;
}

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.contentMode = UIViewContentModeRedraw;
        _around = [CALayer layer];
        _ring = IBRainbowLayer(IBRainbowColors(IBRead(kIBRingStyle), IBRead(kIBRingColor)));
        [_around addSublayer:_ring];
        [self.layer addSublayer:_around];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(setNeedsDisplay)
                                                   name:IBChangedNotification
                                                 object:nil];
        // Core Animation drops the ring's turning while the app is away.
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(setNeedsDisplay)
                                                   name:UIApplicationWillEnterForegroundNotification
                                                 object:nil];
    }
    return self;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    if (self.window == nil) {
        [_demo invalidate];
        _demo = nil;
        [_show invalidate];
        _show = nil;
    }
    [self setNeedsDisplay];
}

// Cycles through the scenes of the reference video in the preview.
- (void)demoShow {
    [_demo invalidate];
    _demo = nil;
    [_show invalidate];
    _showBegan = CACurrentMediaTime();
    _show = [CADisplayLink displayLinkWithTarget:self selector:@selector(showStep)];
    [_show addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)showStep {
    static const IBShowContent scenes[] = {
        IBShowContentRing, IBShowContentSilent, IBShowContentDND,
        IBShowContentVoiceMemo, IBShowContentMemoCompact, IBShowContentSavedWide,
        IBShowContentSiri, IBShowContentMusic, IBShowContentTranslateListening,
        IBShowContentTranslateSwapped, IBShowContentTranslateText,
    };
    if (CACurrentMediaTime() - _showBegan >= sizeof(scenes) / sizeof(scenes[0]) * 1.8) {
        [_show invalidate];
        _show = nil;
    }
    [self setNeedsDisplay];
}

// Swells and runs the ring for a few seconds, as the island does in its demo.
- (void)demo {
    [_demo invalidate];
    _demoBegan = CACurrentMediaTime();
    _demoSwells = 0;
    _demo = [CADisplayLink displayLinkWithTarget:self selector:@selector(demoStep)];
    [_demo addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
}

- (void)demoStep {
    CFTimeInterval time = CACurrentMediaTime() - _demoBegan;
    if (time >= IBDemoLength) {
        [_demo invalidate];
        _demo = nil;
    } else if (_demoSwells < IBDemoSwells && time >= IBDemoSwellAt(_demoSwells)) {
        _demoSwells++;
        if ([IBValue(kIBHaptic) boolValue]) {
            static UIImpactFeedbackGenerator *haptic;
            haptic = haptic ?: [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleMedium];
            [haptic impactOccurred];
        }
    }
    [self setNeedsDisplay];
}

// How much bigger the island is drawn now: a quick swell that springs back.
- (CGFloat)swell {
    if (_demo == nil) {
        return 1;
    }
    CFTimeInterval time = CACurrentMediaTime() - _demoBegan;
    for (int i = 0; i < IBDemoSwells; i++) {
        CFTimeInterval into = time - IBDemoSwellAt(i);
        if (into > 0 && into < 0.9) {
            return 1 + 0.22 * exp(-4 * into) * sin(10 * into);
        }
    }
    return 1;
}

// The ring runs round island, but not over the notch, as on the phone.
- (void)placeRing:(CGRect)island notch:(CGRect)notch shown:(BOOL)shown {
    CAShapeLayer *mask = [CAShapeLayer layer];
    UIBezierPath *path = [UIBezierPath bezierPathWithRect:self.bounds];
    [path appendPath:[UIBezierPath bezierPathWithRoundedRect:notch
                                           byRoundingCorners:UIRectCornerBottomLeft | UIRectCornerBottomRight
                                                 cornerRadii:CGSizeMake(notch.size.height * 2 / 3, notch.size.height * 2 / 3)]];
    mask.path = path.CGPath;
    mask.fillRule = kCAFillRuleEvenOdd;
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    _around.frame = self.bounds;
    _around.mask = mask;
    _around.hidden = !shown;
    ((CAGradientLayer *)_ring.sublayers.firstObject).colors =
        IBRainbowColors(IBValue(kIBRingStyle), IBValue(kIBRingColor));
    [CATransaction commit];
    IBRainbowPlace(_ring, island, island.size.height / 2);
}

// Draws one of the video's scenes in the preview, using the same content code.
- (void)drawShow:(CGContextRef)context s:(CGFloat)s middle:(CGFloat)middle top:(CGFloat)top {
    static const IBShowContent scenes[] = {
        IBShowContentRing, IBShowContentSilent, IBShowContentDND,
        IBShowContentVoiceMemo, IBShowContentMemoCompact, IBShowContentSavedWide,
        IBShowContentSiri, IBShowContentMusic, IBShowContentTranslateListening,
        IBShowContentTranslateSwapped, IBShowContentTranslateText,
    };
    CFTimeInterval elapsed = CACurrentMediaTime() - _showBegan;
    NSUInteger count = sizeof(scenes) / sizeof(scenes[0]);
    NSUInteger index = (NSUInteger)(elapsed / 1.8) % count;
    IBShowContent content = scenes[index];
    CGFloat fade = MIN(1, fmod(elapsed, 1.8) / 0.18) * MIN(1, (1.8 - fmod(elapsed, 1.8)) / 0.18);
    BOOL wide = content == IBShowContentVoiceMemo || content == IBShowContentSavedWide ||
                content == IBShowContentSiri || content == IBShowContentMusic ||
                content == IBShowContentTranslateListening || content == IBShowContentTranslateSwapped ||
                content == IBShowContentTranslateText;
    BOOL compact = content == IBShowContentMemoCompact;
    CGFloat islandScale = [IBValue(kIBScale) doubleValue] / 100;
    CGFloat baseW = IBStockWidth * ([IBValue(kIBWidth) doubleValue] / 100) * islandScale;
    CGFloat w = baseW * (wide ? 2.22 : compact ? 1.58 : 1.68) * s;
    CGFloat h = IBStockHeight * islandScale * (wide ? 2.75 : 1.18) * s;
    CGFloat pillTop = top + (wide ? 3 : IBStockTop) * s;
    CGRect pill = CGRectMake(middle - w / 2, pillTop, w, h);

    CGContextSaveGState(context);
    CGContextSetAlpha(context, MAX(0.1, fade));
    UIBezierPath *shape = [UIBezierPath bezierPathWithRoundedRect:pill cornerRadius:h / 2];
    [UIColor.blackColor setFill];
    [shape fill];
    IBShowDrawContent(context, pill, content, elapsed, s * (baseW / IBStockWidth));
    if (compact) {
        CGRect circle = CGRectMake(CGRectGetMaxX(pill) + 8 * s, pill.origin.y, h, h);
        [[UIBezierPath bezierPathWithRoundedRect:circle cornerRadius:h / 2] fill];
        [UIColor.systemRedColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectInset(circle, h * 0.34, h * 0.34)] fill];
    }
    CGContextRestoreGState(context);
}

- (void)drawRect:(CGRect)rect {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGFloat screen = UIScreen.mainScreen.bounds.size.width;
    CGRect card = CGRectInset(self.bounds, 16, 0);
    card.origin.y = 12;
    card.size.height = self.bounds.size.height - 34;
    CGFloat s = card.size.width / screen; // points of the screen to the card's

    UIBezierPath *phone = [UIBezierPath bezierPathWithRoundedRect:card
                                                byRoundingCorners:UIRectCornerTopLeft | UIRectCornerTopRight
                                                      cornerRadii:CGSizeMake(40 * s, 40 * s)];
    CGContextSaveGState(context);
    [phone addClip];
    NSArray *colors = @[ (id)[UIColor colorWithRed:0.25 green:0.32 blue:0.85 alpha:1].CGColor,
                         (id)[UIColor colorWithRed:0.64 green:0.33 blue:0.83 alpha:1].CGColor,
                         (id)[UIColor colorWithRed:0.98 green:0.55 blue:0.45 alpha:1].CGColor ];
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGGradientRef gradient = CGGradientCreateWithColors(space, (CFArrayRef)colors, NULL);
    CGContextDrawLinearGradient(context, gradient, card.origin,
                                CGPointMake(CGRectGetMaxX(card), CGRectGetMaxY(card)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);

    CGFloat left = card.origin.x, top = card.origin.y, middle = CGRectGetMidX(card);
    CGSize notch = IBNotchSize();

    // The status bar beside the notch.
    NSDictionary *clock = @{NSFontAttributeName : [UIFont systemFontOfSize:17 * s weight:UIFontWeightSemibold],
                            NSForegroundColorAttributeName : UIColor.whiteColor};
    [@"9:41" drawAtPoint:CGPointMake(left + 36 * s, top + 12 * s) withAttributes:clock];
    UIImage *battery = [[UIImage systemImageNamed:@"battery.100"
                                 withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:19 * s]]
        imageWithTintColor:UIColor.whiteColor
             renderingMode:UIImageRenderingModeAlwaysOriginal];
    [battery drawAtPoint:CGPointMake(CGRectGetMaxX(card) - 36 * s - battery.size.width, top + 15 * s)];

    // The island, if on.
    BOOL belowNotch = [IBValue(kIBBelowNotch) boolValue];
    CGFloat down = IBShiftDown(belowNotch, [IBValue(kIBOffsetY) doubleValue]);
    CGFloat across = [IBValue(kIBOffsetX) doubleValue];
    CGFloat scale = [IBValue(kIBScale) doubleValue] / 100;
    CGFloat width = IBStockWidth * [IBValue(kIBWidth) doubleValue] / 100 * scale;
    CGFloat height = IBStockHeight * scale;
    CGRect island = CGRectMake(middle + (across - width / 2) * s, top + (IBStockTop + down) * s, width * s, height * s);
    CGFloat more = [self swell] - 1;
    island = CGRectInset(island, -more * island.size.width / 2, -more * island.size.height / 2);
    BOOL on = [IBValue(kIBIsland) boolValue];
    if (on) {
        UIColor *color = IBColorFrom(IBValue(kIBColor));
        UIBezierPath *pill = [UIBezierPath bezierPathWithRoundedRect:island cornerRadius:island.size.height / 2];
        [[color colorWithAlphaComponent:[IBValue(kIBOpacity) doubleValue] / 100] setFill];
        [pill fill];
        if (![IBValue(kIBNoOutline) boolValue]) {
            [[UIColor colorWithWhite:1 alpha:0.35] setStroke];
            pill.lineWidth = 1;
            [pill stroke];
        }
    }

    // The notch, over the island where they overlap, as the real one is.
    BOOL notched = IBHasNotch();
    CGRect cut = notched ? CGRectMake(middle - notch.width * s / 2, top, notch.width * s, notch.height * s) : CGRectZero;
    // The island here is empty, so the ring is on it only if kept then.
    BOOL kept = [IBValue(kIBRainbow) boolValue] && [IBValue(kIBRingIdle) boolValue];
    [self placeRing:island notch:cut shown:on && (_demo != nil || kept)];
    if (notched) {
        [UIColor.blackColor setFill];
        [[UIBezierPath bezierPathWithRoundedRect:cut
                               byRoundingCorners:UIRectCornerBottomLeft | UIRectCornerBottomRight
                                     cornerRadii:CGSizeMake(20 * s, 20 * s)] fill];
        [[UIColor colorWithRed:0.1 green:0.12 blue:0.2 alpha:1] setFill];
        [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(middle + 38 * s, top + 9 * s, 11 * s, 11 * s)] fill];
    }

    // The mic's dot, below the notch.
    CGPoint center = CGPointMake(middle + (across + 31) * s,
                                 top + MAX(IBStockTop + down + IBStockHeight / 2, notched ? notch.height + 8 : 0) * s);
    [UIColor.systemOrangeColor setFill];
    [[UIBezierPath bezierPathWithOvalInRect:CGRectMake(center.x - 3.5 * s, center.y - 3.5 * s, 7 * s, 7 * s)] fill];
    UIBezierPath *ring = [UIBezierPath bezierPathWithOvalInRect:CGRectMake(center.x - 6 * s, center.y - 6 * s,
                                                                           12 * s, 12 * s)];
    [UIColor.whiteColor setStroke];
    ring.lineWidth = 1.25 * s;
    [ring stroke];

    // The red camera dot, when asked for in the bare island.
    if (on && [IBValue(kIBIdleDot) boolValue]) {
        [UIColor.systemRedColor setFill];
        [[UIBezierPath bezierPathWithOvalInRect:
            CGRectMake(island.origin.x + island.size.width * 0.14 - 4 * s,
                       CGRectGetMidY(island) - 4 * s, 8 * s, 8 * s)] fill];
    }

    if (_show != nil) {
        [self drawShow:context s:s middle:middle top:top];
    }

    CGContextRestoreGState(context);
    [[UIColor colorWithWhite:0 alpha:0.85] setStroke];
    phone.lineWidth = 3;
    [phone stroke];

    NSMutableParagraphStyle *centered = [[NSMutableParagraphStyle alloc] init];
    centered.alignment = NSTextAlignmentCenter;
    NSString *caption = on ? @"Xem trước trên máy của bạn" : @"Island đang tắt";
    [caption drawInRect:CGRectMake(0, CGRectGetMaxY(card) + 4, self.bounds.size.width, 18)
         withAttributes:@{NSFontAttributeName : [UIFont systemFontOfSize:12],
                          NSForegroundColorAttributeName : UIColor.secondaryLabelColor,
                          NSParagraphStyleAttributeName : centered}];
}

@end

#pragma mark - A slider with its name and value

@interface IBSliderCell : PSTableCell
@end

@implementation IBSliderCell {
    UILabel *_title;
    UILabel *_value;
    UISlider *_slider;
    NSString *_key;
    NSString *_unit;
    CFTimeInterval _written;
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)identifier
                    specifier:(PSSpecifier *)specifier {
    if ((self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _title = [[UILabel alloc] init];
        _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _value = [[UILabel alloc] init];
        _value.font = [UIFont monospacedDigitSystemFontOfSize:15 weight:UIFontWeightRegular];
        _value.textColor = UIColor.secondaryLabelColor;
        _value.textAlignment = NSTextAlignmentRight;
        _slider = [[UISlider alloc] init];
        [_slider addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self
                    action:@selector(released)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        for (UIView *view in @[ _title, _value, _slider ]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:view];
        }
        UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_title.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [_title.topAnchor constraintEqualToAnchor:self.contentView.topAnchor constant:11],
            [_value.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [_value.firstBaselineAnchor constraintEqualToAnchor:_title.firstBaselineAnchor],
            [_slider.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [_slider.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [_slider.bottomAnchor constraintEqualToAnchor:self.contentView.bottomAnchor constant:-8],
        ]];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.userInteractionEnabled = YES;
    self.textLabel.text = nil;
    _key = [specifier propertyForKey:@"key"];
    _unit = [specifier propertyForKey:@"unit"];
    _title.text = [specifier propertyForKey:@"title"];
    _slider.minimumValue = [[specifier propertyForKey:@"min"] floatValue];
    _slider.maximumValue = [[specifier propertyForKey:@"max"] floatValue];
    _slider.value = [IBRead(_key) floatValue];
    [self label];
}

- (void)label {
    _value.text = [NSString stringWithFormat:@"%ld%@", lroundf(_slider.value), _unit];
}

- (void)slid {
    [self label];
    // The island follows as the slider moves, a few times a second.
    CFTimeInterval now = CACurrentMediaTime();
    if (now - _written > 0.1) {
        _written = now;
        IBWrite(_key, @(lroundf(_slider.value)));
    }
}

- (void)released {
    _slider.value = lroundf(_slider.value);
    [self label];
    IBWrite(_key, @(lroundf(_slider.value)));
}

@end

#pragma mark - The ring's colors

// A row of round swatches, one for each set of colors the ring can take, the
// last a color of the user's own.
@interface IBStyleCell : PSTableCell
@end

@implementation IBStyleCell {
    UILabel *_title;
    NSArray<UIButton *> *_swatches;
    NSArray<CAGradientLayer *> *_fills;
}

+ (NSArray<NSString *> *)styles {
    return @[ @"rainbow", @"neon", @"fire", @"ocean", @"custom" ];
}

- (instancetype)initWithStyle:(UITableViewCellStyle)style
              reuseIdentifier:(NSString *)identifier
                    specifier:(PSSpecifier *)specifier {
    if ((self = [super initWithStyle:style reuseIdentifier:identifier specifier:specifier])) {
        self.selectionStyle = UITableViewCellSelectionStyleNone;
        _title = [[UILabel alloc] init];
        _title.font = [UIFont preferredFontForTextStyle:UIFontTextStyleBody];
        _title.text = @"Màu viền";
        NSArray<NSString *> *names = @[ @"Cầu vồng", @"Neon", @"Lửa", @"Biển", @"Tự chọn" ];
        NSMutableArray<UIButton *> *swatches = [NSMutableArray array];
        NSMutableArray<CAGradientLayer *> *fills = [NSMutableArray array];
        for (NSUInteger i = 0; i < names.count; i++) {
            UIButton *swatch = [UIButton buttonWithType:UIButtonTypeCustom];
            swatch.tag = i;
            swatch.accessibilityLabel = names[i];
            swatch.layer.cornerRadius = 16;
            CAGradientLayer *fill = [CAGradientLayer layer];
            IBRainbowConic(fill);
            fill.frame = CGRectMake(4, 4, 24, 24);
            fill.cornerRadius = 12;
            fill.masksToBounds = YES;
            [swatch.layer addSublayer:fill];
            if (i == names.count - 1) {
                UIImage *picker = [UIImage systemImageNamed:@"eyedropper"
                                          withConfiguration:[UIImageSymbolConfiguration configurationWithPointSize:12
                                                                                                            weight:UIImageSymbolWeightBold]];
                UIImageView *mark = [[UIImageView alloc] initWithImage:[picker imageWithTintColor:UIColor.whiteColor
                                                                                   renderingMode:UIImageRenderingModeAlwaysOriginal]];
                mark.center = CGPointMake(16, 16);
                [swatch addSubview:mark];
            }
            [swatch addTarget:self action:@selector(picked:) forControlEvents:UIControlEventTouchUpInside];
            [swatch.widthAnchor constraintEqualToConstant:32].active = YES;
            [swatch.heightAnchor constraintEqualToConstant:32].active = YES;
            [swatches addObject:swatch];
            [fills addObject:fill];
        }
        _swatches = swatches;
        _fills = fills;
        UIStackView *row = [[UIStackView alloc] initWithArrangedSubviews:swatches];
        row.spacing = 6;
        for (UIView *view in @[ _title, row ]) {
            view.translatesAutoresizingMaskIntoConstraints = NO;
            [self.contentView addSubview:view];
        }
        UILayoutGuide *margins = self.contentView.layoutMarginsGuide;
        [NSLayoutConstraint activateConstraints:@[
            [_title.leadingAnchor constraintEqualToAnchor:margins.leadingAnchor],
            [_title.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
            [row.trailingAnchor constraintEqualToAnchor:margins.trailingAnchor],
            [row.centerYAnchor constraintEqualToAnchor:self.contentView.centerYAnchor],
        ]];
        [NSNotificationCenter.defaultCenter addObserver:self
                                               selector:@selector(showPicked)
                                                   name:IBChangedNotification
                                                 object:nil];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.userInteractionEnabled = YES;
    self.textLabel.text = nil;
    [self showPicked];
}

- (void)showPicked {
    NSString *picked = IBValue(kIBRingStyle);
    NSString *own = IBValue(kIBRingColor);
    [CATransaction begin];
    [CATransaction setDisableActions:YES];
    for (NSUInteger i = 0; i < _swatches.count; i++) {
        NSString *style = IBStyleCell.styles[i];
        _fills[i].colors = IBRainbowColors(style, own);
        BOOL chosen = [style isEqualToString:picked];
        _swatches[i].layer.borderWidth = chosen ? 2 : 0;
        _swatches[i].layer.borderColor = [UIColor.labelColor resolvedColorWithTraitCollection:self.traitCollection].CGColor;
        _swatches[i].selected = chosen;
    }
    [CATransaction commit];
}

- (void)picked:(UIButton *)swatch {
    NSString *style = IBStyleCell.styles[swatch.tag];
    IBWrite(kIBRingStyle, style);
    if ([style isEqualToString:@"custom"]) {
        [NSNotificationCenter.defaultCenter postNotificationName:IBPickRingNotification object:nil];
    }
}

@end

#pragma mark - Face ID

static BOOL IBHasFaceID(void) {
    LAContext *context = [[LAContext alloc] init];
    [context canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:NULL];
    return context.biometryType == LABiometryTypeFaceID;
}

#pragma mark - Respringing

static void IBRespring(void) {
    // A respring asked for is not a crash.
    NSDictionary *guard = [NSDictionary dictionaryWithContentsOfFile:IB_GUARD_PATH];
    if (guard != nil) {
        [@{@"pending" : @0, @"tripped" : guard[@"tripped"] ?: @NO} writeToFile:IB_GUARD_PATH atomically:YES];
    }
    Class action = NSClassFromString(@"SBSRelaunchAction");
    Class service = NSClassFromString(@"FBSSystemService");
    SEL make = NSSelectorFromString(@"actionWithReason:options:targetURL:");
    SEL shared = NSSelectorFromString(@"sharedService");
    SEL send = NSSelectorFromString(@"sendActions:withResult:");
    if (![action respondsToSelector:make] || ![service respondsToSelector:shared]) {
        return;
    }
    // Fades to black on the way.
    id relaunch = ((id (*)(id, SEL, id, NSUInteger, id))objc_msgSend)(action, make, @"Island14", 4, nil);
    id system = ((id (*)(id, SEL))objc_msgSend)(service, shared);
    ((void (*)(id, SEL, id, id))objc_msgSend)(system, send, [NSSet setWithObject:relaunch], nil);
}

#pragma mark - Demos in SpringBoard

// Which one goes in the notification's state.
static void IBAskDemo(IBDemo demo) {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) {
        notify_register_check(IB_DEMO_NOTIFICATION, &token);
    }
    notify_set_state(token, demo);
    notify_post(IB_DEMO_NOTIFICATION);
}

#pragma mark - The page

@interface IBPRootListController : PSListController <UIColorPickerViewControllerDelegate>
@end

@implementation IBPRootListController {
    NSString *_picking; // the setting the color picker is for
}

- (PSSpecifier *)group:(NSString *)name footer:(NSString *)footer {
    PSSpecifier *group = [PSSpecifier groupSpecifierWithName:name];
    if (footer != nil) {
        [group setProperty:footer forKey:@"footerText"];
    }
    return group;
}

- (PSSpecifier *)toggle:(NSString *)title key:(NSString *)key icon:(NSString *)icon color:(UIColor *)color {
    PSSpecifier *toggle = [PSSpecifier preferenceSpecifierNamed:title
                                                         target:self
                                                            set:@selector(setPreferenceValue:specifier:)
                                                            get:@selector(readPreferenceValue:)
                                                         detail:nil
                                                           cell:PSSwitchCell
                                                           edit:nil];
    [toggle setProperty:key forKey:@"key"];
    [toggle setProperty:key forKey:@"id"];
    [toggle setProperty:IBRowIcon(icon, color) forKey:@"iconImage"];
    return toggle;
}

- (PSSpecifier *)slider:(NSString *)title key:(NSString *)key from:(float)low to:(float)high unit:(NSString *)unit {
    PSSpecifier *slider = [PSSpecifier preferenceSpecifierNamed:title
                                                         target:self
                                                            set:nil
                                                            get:nil
                                                         detail:nil
                                                           cell:PSStaticTextCell
                                                           edit:nil];
    [slider setProperty:IBSliderCell.class forKey:@"cellClass"];
    // Settings turns off cells without a setter or action, which froze these.
    [slider setProperty:@YES forKey:@"enabled"];
    [slider setProperty:@84 forKey:@"height"];
    [slider setProperty:title forKey:@"title"];
    [slider setProperty:key forKey:@"key"];
    [slider setProperty:key forKey:@"id"];
    [slider setProperty:@(low) forKey:@"min"];
    [slider setProperty:@(high) forKey:@"max"];
    [slider setProperty:unit forKey:@"unit"];
    return slider;
}

- (PSSpecifier *)button:(NSString *)title action:(SEL)action icon:(UIImage *)icon {
    PSSpecifier *button = [PSSpecifier preferenceSpecifierNamed:title
                                                         target:self
                                                            set:nil
                                                            get:nil
                                                         detail:nil
                                                           cell:PSButtonCell
                                                           edit:nil];
    button.buttonAction = action;
    if (icon != nil) {
        [button setProperty:icon forKey:@"iconImage"];
    }
    return button;
}

- (NSMutableArray *)specifiers {
    if (_specifiers != nil) {
        return _specifiers;
    }
    NSMutableArray *list = [NSMutableArray array];
    UIColor *black = [UIColor colorWithWhite:0.15 alpha:1];

    if ([[NSDictionary dictionaryWithContentsOfFile:IB_GUARD_PATH][@"tripped"] boolValue]) {
        [list addObject:[self group:nil
                             footer:@"SpringBoard vừa bị văng hai lần liền nên các tính năng mới đã tự tắt. Island và "
                                    @"hiệu ứng chạm vẫn chạy. Gửi file /var/mobile/Documents/Island14.txt cho người "
                                    @"làm tweak."]];
        [list addObject:[self button:@"Bật lại tính năng mới"
                              action:@selector(rearm)
                                icon:IBRowIcon(@"exclamationmark.triangle.fill", UIColor.systemRedColor)]];
    }

    [list addObject:[self group:nil
                         footer:@"Bật/tắt island giống công tắc của VisibleIsland (sửa MobileGestalt), cần respring. "
                                @"Tắt đi thì iPhone trở lại như chưa cài."]];
    [list addObject:[self toggle:@"Dynamic Island" key:kIBIsland icon:@"capsule.fill" color:black]];

    [list addObject:[self group:@"Hình dáng"
                         footer:@"Đổi độ rộng xong nên Respring. 100% là rộng như iPhone 14 Pro, 76% là rộng "
                                @"như island của iPhone 18 Pro."]];
    [list addObject:[self slider:@"Độ rộng" key:kIBWidth from:50 to:120 unit:@"%"]];
    [list addObject:[self slider:@"Kích thước" key:kIBScale from:70 to:140 unit:@"%"]];
    [list addObject:[self slider:@"Độ mờ (độ đậm của island)" key:kIBOpacity from:10 to:100 unit:@"%"]];
    PSSpecifier *color = [self button:@"Màu island" action:@selector(pickColor)
                                 icon:IBSwatch(IBColorFrom(IBRead(kIBColor)))];
    [color setProperty:@"colorButton" forKey:@"id"];
    [list addObject:color];
    [list addObject:[self toggle:@"Bỏ viền" key:kIBNoOutline icon:@"capsule" color:UIColor.systemGrayColor]];

    [list addObject:[self group:@"Vị trí"
                         footer:@"“Xuống dưới tai thỏ” giống Fix Island Position của VisibleIsland: island hiện trọn "
                                @"bên dưới tai thỏ."]];
    [list addObject:[self toggle:@"Xuống dưới tai thỏ" key:kIBBelowNotch icon:@"arrow.down.to.line"
                           color:UIColor.systemIndigoColor]];
    [list addObject:[self slider:@"Lệch ngang" key:kIBOffsetX from:-60 to:60 unit:@" pt"]];
    [list addObject:[self slider:@"Lệch dọc" key:kIBOffsetY from:-20 to:60 unit:@" pt"]];

    [list addObject:[self group:@"Ẩn" footer:nil]];
    [list addObject:[self toggle:@"Ẩn khi không có gì" key:kIBHideIdle icon:@"eye.slash.fill"
                           color:UIColor.systemGrayColor]];
    [list addObject:[self toggle:@"Ẩn khi xoay ngang" key:kIBHideLandscape icon:@"rotate.right.fill"
                           color:UIColor.systemTealColor]];

    [list addObject:[self group:@"Viền cầu vồng"
                         footer:@"“Giữ viền khi island trống”: island trống vẫn hiện cùng viền, kể cả khi đang bật "
                                @"“Ẩn khi không có gì” (tốn pin hơn một chút). Hai nút demo cho island phồng ra và "
                                @"chạy viền vài giây, kể cả khi đang tắt viền."]];
    [list addObject:[self toggle:@"Viền cầu vồng" key:kIBRainbow icon:@"circle.dashed" color:UIColor.systemPurpleColor]];
    PSSpecifier *colors = [PSSpecifier preferenceSpecifierNamed:@"Màu viền"
                                                         target:self
                                                            set:nil
                                                            get:nil
                                                         detail:nil
                                                           cell:PSStaticTextCell
                                                           edit:nil];
    [colors setProperty:IBStyleCell.class forKey:@"cellClass"];
    [colors setProperty:@YES forKey:@"enabled"];
    [colors setProperty:@52 forKey:@"height"];
    [list addObject:colors];
    [list addObject:[self toggle:@"Giữ viền khi island trống" key:kIBRingIdle icon:@"circle"
                           color:UIColor.systemPurpleColor]];
    [list addObject:[self button:@"Demo trên hình xem trước" action:@selector(demoPreview)
                            icon:IBRowIcon(@"play.rectangle.fill", UIColor.systemIndigoColor)]];
    [list addObject:[self button:@"Demo trên island thật" action:@selector(demoIsland)
                            icon:IBRowIcon(@"sparkles", UIColor.systemOrangeColor)]];

    BOOL faceID = IBHasFaceID();
    [list addObject:[self group:@"Demo như máy thật"
                         footer:[NSString stringWithFormat:@"iOS hiện đúng island của nó như khi cắm sạc hay gạt "
                                                           @"im lặng, mà pin và chuông vẫn giữ nguyên. Cần đang bật "
                                                           @"island; iOS không cho gọi cái nào thì chạy demo viền "
                                                           @"thay.%@",
                                                           faceID ? @" Face ID là quét thật trên island, không "
                                                                    @"mở khoá hay lưu gì."
                                                                  : @""]]];
    [list addObject:[self button:@"Cắm sạc" action:@selector(demoCharging)
                            icon:IBRowIcon(@"battery.100.bolt", UIColor.systemGreenColor)]];
    [list addObject:[self button:@"Gạt im lặng" action:@selector(demoSilent)
                            icon:IBRowIcon(@"bell.slash.fill", UIColor.systemRedColor)]];
    if (faceID) {
        [list addObject:[self button:@"Face ID" action:@selector(demoFaceID)
                                icon:IBRowIcon(@"faceid", UIColor.systemGreenColor)]];
    }

    [list addObject:[self group:@"Hoạt ảnh theo video"
                         footer:@"Tái hiện từng hoạt ảnh Dynamic Island trong video mẫu: biểu tượng, màu sắc, "
                                @"phồng/thu có đàn hồi, mờ rồi hiện rõ, chấm tách đôi và icon thanh trạng thái né "
                                @"theo. “Chạy toàn bộ” phát lại trọn chuỗi theo đúng thứ tự."]];
    [list addObject:[self button:@"Xem trước trên hình mẫu" action:@selector(demoShow)
                            icon:IBRowIcon(@"film.fill", UIColor.systemPinkColor)]];
    [list addObject:[self button:@"Chạy toàn bộ (47 giây)" action:@selector(showSequence)
                            icon:IBRowIcon(@"play.circle.fill", UIColor.systemBlueColor)]];
    [list addObject:[self button:@"Đổ chuông / Im lặng" action:@selector(showRing)
                            icon:IBRowIcon(@"bell.fill", UIColor.systemRedColor)]];
    [list addObject:[self button:@"Không làm phiền" action:@selector(showDND)
                            icon:IBRowIcon(@"moon.fill", UIColor.systemIndigoColor)]];
    [list addObject:[self button:@"Ghi âm" action:@selector(showVoiceMemo)
                            icon:IBRowIcon(@"waveform.path.ecg", UIColor.systemRedColor)]];
    [list addObject:[self button:@"Đã lưu / Quay màn hình" action:@selector(showSaved)
                            icon:IBRowIcon(@"checkmark.circle.fill", UIColor.systemGreenColor)]];
    [list addObject:[self button:@"Trợ lý giọng nói" action:@selector(showSiri)
                            icon:IBRowIcon(@"mic.fill", UIColor.systemBlueColor)]];
    [list addObject:[self button:@"Nhạc đang phát" action:@selector(showMusic)
                            icon:IBRowIcon(@"music.note", UIColor.systemPurpleColor)]];
    [list addObject:[self button:@"Dịch trực tiếp" action:@selector(showTranslate)
                            icon:IBRowIcon(@"text.bubble.fill", UIColor.systemTealColor)]];
    [list addObject:[self toggle:@"Áp vào sự kiện thật" key:kIBMirror icon:@"bolt.circle.fill"
                           color:UIColor.systemOrangeColor]];
    [list addObject:[self toggle:@"Chấm đỏ khi island trống" key:kIBIdleDot icon:@"circle.fill"
                           color:UIColor.systemRedColor]];
    [list addObject:[self toggle:@"Rung khi đổi hoạt ảnh" key:kIBShowHaptic
                           icon:@"iphone.radiowaves.left.and.right" color:UIColor.systemPinkColor]];

    [list addObject:[self group:@"Hiệu ứng"
                         footer:@"“Hiệu ứng mờ”: nội dung island hiện dần từ mờ sang rõ, icon bị island che thì mờ "
                                @"rồi biến mất. Chấm mic/camera luôn được vẽ thêm bên dưới tai thỏ, mic có viền "
                                @"trắng."]];
    [list addObject:[self toggle:@"Chạm thì phồng ra" key:kIBBounce icon:@"hand.tap.fill" color:UIColor.systemBlueColor]];
    [list addObject:[self toggle:@"Rung khi chạm" key:kIBHaptic icon:@"iphone.radiowaves.left.and.right"
                           color:UIColor.systemPinkColor]];
    [list addObject:[self toggle:@"Icon né island" key:kIBIcons icon:@"arrow.left.and.right"
                           color:UIColor.systemGreenColor]];
    [list addObject:[self toggle:@"Hiệu ứng mờ" key:kIBBlur icon:@"drop.fill" color:UIColor.systemTealColor]];

    [list addObject:[self group:@"Thông báo"
                         footer:@"Đưa thông báo (banner) xuống dưới tai thỏ, giống Fix Notification Banner của "
                                @"VisibleIsland."]];
    [list addObject:[self toggle:@"Banner xuống dưới" key:kIBBanner icon:@"bell.badge.fill" color:UIColor.systemRedColor]];
    [list addObject:[self slider:@"Banner lệch ngang" key:kIBBannerX from:-60 to:60 unit:@" pt"]];
    [list addObject:[self slider:@"Banner lệch dọc" key:kIBBannerY from:-30 to:80 unit:@" pt"]];

    [list addObject:[self group:@"Tác giả" footer:nil]];
    [list addObject:[self button:@"TikTok @lvc38_" action:@selector(openTikTok) icon:IBTikTokIcon()]];

    [list addObject:[self group:nil footer:@"Island14 · làm cho iPhone tai thỏ, iOS 16–18"]];
    [list addObject:[self button:@"Respring" action:@selector(respring)
                            icon:IBRowIcon(@"arrow.clockwise", black)]];
    [list addObject:[self button:@"Đặt lại mặc định" action:@selector(reset)
                            icon:IBRowIcon(@"arrow.uturn.backward", UIColor.systemGrayColor)]];
    [list addObject:[self button:@"Chép báo cáo lỗi" action:@selector(copyReport)
                            icon:IBRowIcon(@"doc.on.doc.fill", UIColor.systemBlueColor)]];
    _specifiers = list;
    return _specifiers;
}

- (void)viewDidLoad {
    [super viewDidLoad];
    self.title = @"Island14";
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(pickRingColor)
                                               name:IBPickRingNotification
                                             object:nil];
    CGFloat width = UIScreen.mainScreen.bounds.size.width;
    IBPreview *preview = [[IBPreview alloc] initWithFrame:CGRectMake(0, 0, width, IBPreviewHeight(width))];
    preview.autoresizingMask = UIViewAutoresizingFlexibleWidth;
    self.table.tableHeaderView = preview;
}

// The table may not have had its width yet in viewDidLoad.
- (void)viewDidLayoutSubviews {
    [super viewDidLayoutSubviews];
    UIView *preview = self.table.tableHeaderView;
    CGFloat width = self.table.bounds.size.width;
    if ([preview isKindOfClass:IBPreview.class] && width > 0 &&
        fabs(preview.bounds.size.height - IBPreviewHeight(width)) > 0.5) {
        preview.frame = CGRectMake(0, 0, width, IBPreviewHeight(width));
        self.table.tableHeaderView = preview; // for the table to take the new height
    }
}

- (id)readPreferenceValue:(PSSpecifier *)specifier {
    return IBRead([specifier propertyForKey:@"key"]);
}

- (void)setPreferenceValue:(id)value specifier:(PSSpecifier *)specifier {
    NSString *key = [specifier propertyForKey:@"key"];
    if (![key isEqualToString:kIBIsland]) {
        IBWrite(key, value);
        return;
    }
    NSString *message = nil;
    BOOL done = IBSetIslandCache([value boolValue], &message);
    if (done) {
        IBWrite(key, value);
    }
    [self reloadSpecifier:specifier];
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:done ? @"Cần respring" : @"Không đổi được"
                         message:message
                  preferredStyle:UIAlertControllerStyleAlert];
    if (done) {
        [alert addAction:[UIAlertAction actionWithTitle:@"Respring"
                                                  style:UIAlertActionStyleDefault
                                                handler:^(UIAlertAction *action) {
            IBRespring();
        }]];
    }
    [alert addAction:[UIAlertAction actionWithTitle:@"Để sau" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)pickColor {
    [self pickColorFor:kIBColor title:@"Màu island (đen là mặc định)"];
}

- (void)pickRingColor {
    [self pickColorFor:kIBRingColor title:@"Màu viền"];
}

- (void)pickColorFor:(NSString *)key title:(NSString *)title {
    if (self.presentedViewController != nil) {
        return;
    }
    _picking = key;
    UIColorPickerViewController *picker = [[UIColorPickerViewController alloc] init];
    picker.title = title;
    picker.supportsAlpha = NO;
    picker.selectedColor = IBColorFrom(IBRead(key));
    picker.delegate = self;
    [self presentViewController:picker animated:YES completion:nil];
}

- (void)colorPickerViewController:(UIColorPickerViewController *)picker
                   didSelectColor:(UIColor *)color
                     continuously:(BOOL)continuously {
    CGFloat red = 0, green = 0, blue = 0, alpha = 0;
    if (continuously || ![color getRed:&red green:&green blue:&blue alpha:&alpha]) {
        return;
    }
    long r = lround(MIN(MAX(red, 0), 1) * 255), g = lround(MIN(MAX(green, 0), 1) * 255),
         b = lround(MIN(MAX(blue, 0), 1) * 255);
    NSString *hex = [NSString stringWithFormat:@"#%02lX%02lX%02lX", r, g, b];
    if ([_picking isEqualToString:kIBRingColor]) {
        IBWrite(kIBRingColor, hex);
        return;
    }
    IBWrite(kIBColor, r + g + b == 0 ? @"" : hex);
    PSSpecifier *button = [self specifierForID:@"colorButton"];
    [button setProperty:IBSwatch(IBColorFrom(IBRead(kIBColor))) forKey:@"iconImage"];
    [self reloadSpecifier:button];
}

- (void)respring {
    IBRespring();
}

// Up to the preview, which is the table's header, and plays it there.
- (void)demoPreview {
    UITableView *table = self.table;
    [table setContentOffset:CGPointMake(0, -table.adjustedContentInset.top) animated:YES];
    [(IBPreview *)table.tableHeaderView demo];
}

- (void)demoIsland {
    IBAskDemo(IBDemoRing);
}

- (void)demoShow {
    [(IBPreview *)self.table.tableHeaderView demoShow];
}

- (void)showSequence { IBAskDemo(IBDemoShowSequence); }
- (void)showRing { IBAskDemo(IBDemoShowRing); }
- (void)showDND { IBAskDemo(IBDemoShowDND); }
- (void)showVoiceMemo { IBAskDemo(IBDemoShowVoiceMemo); }
- (void)showSaved { IBAskDemo(IBDemoShowSaved); }
- (void)showSiri { IBAskDemo(IBDemoShowSiri); }
- (void)showMusic { IBAskDemo(IBDemoShowMusic); }
- (void)showTranslate { IBAskDemo(IBDemoShowTranslate); }

- (void)demoCharging {
    IBAskDemo(IBDemoCharging);
}

- (void)demoSilent {
    IBAskDemo(IBDemoSilent);
}

// The real thing: iOS scans, and shows it in the island.
- (void)demoFaceID {
    LAContext *context = [[LAContext alloc] init];
    context.localizedFallbackTitle = @""; // no passcode button
    NSError *error = nil;
    if (![context canEvaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics error:&error]) {
        [self saySorryFaceID:error];
        return;
    }
    [context evaluatePolicy:LAPolicyDeviceOwnerAuthenticationWithBiometrics
            localizedReason:@"Demo Face ID trên island, không mở khoá hay lưu gì."
                      reply:^(BOOL success, NSError *failure) {
        (void)context; // held until done
        // Not for a scan given up by hand.
        if (success || failure.code == LAErrorUserCancel || failure.code == LAErrorSystemCancel ||
            failure.code == LAErrorAppCancel || failure.code == LAErrorUserFallback) {
            return;
        }
        dispatch_async(dispatch_get_main_queue(), ^{
            [self saySorryFaceID:failure];
        });
    }];
}

- (void)saySorryFaceID:(NSError *)error {
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:@"Face ID không chạy được"
                         message:[NSString stringWithFormat:@"%@ (mã %ld)", error.localizedDescription, (long)error.code]
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

- (void)openTikTok {
    [UIApplication.sharedApplication openURL:[NSURL URLWithString:@"https://www.tiktok.com/@lvc38_"]
                                     options:@{}
                           completionHandler:nil];
}

- (void)rearm {
    [@{@"pending" : @0, @"tripped" : @NO} writeToFile:IB_GUARD_PATH atomically:YES];
    IBRespring();
}

- (void)reset {
    for (NSString *key in IBDefaults()) {
        if (![key isEqualToString:kIBIsland]) {
            CFPreferencesSetAppValue((__bridge CFStringRef)key, NULL, IB_DOMAIN);
        }
    }
    CFPreferencesAppSynchronize(IB_DOMAIN);
    notify_post(IB_PREFS_NOTIFICATION);
    [NSNotificationCenter.defaultCenter postNotificationName:IBChangedNotification object:nil];
    _specifiers = nil;
    [self reloadSpecifiers];
}

// SpringBoard writes it anew first, so it has what happened since it started.
- (void)copyReport {
    notify_post(IB_REPORT_NOTIFICATION);
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
        [self copyWrittenReport];
    });
}

- (void)copyWrittenReport {
    NSString *report = [NSString stringWithContentsOfFile:@"/var/mobile/Documents/Island14.txt"
                                                 encoding:NSUTF8StringEncoding
                                                    error:NULL];
    if (report != nil) {
        UIPasteboard.generalPasteboard.string = report;
    }
    UIAlertController *alert = [UIAlertController
        alertControllerWithTitle:report != nil ? @"Đã chép" : @"Chưa đọc được"
                         message:report != nil ? @"Dán vào tin nhắn để gửi."
                                               : @"Respring rồi đợi 10 giây, hoặc mở Filza: /var/mobile/Documents/Island14.txt"
                  preferredStyle:UIAlertControllerStyleAlert];
    [alert addAction:[UIAlertAction actionWithTitle:@"OK" style:UIAlertActionStyleCancel handler:nil]];
    [self presentViewController:alert animated:YES completion:nil];
}

@end
