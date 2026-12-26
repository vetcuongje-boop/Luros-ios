// SPDX-License-Identifier: MIT
//
// Island14's page in Settings: a live preview of the island, and what the
// tweak reads (Keys.h). The island switch changes MobileGestalt itself, as the
// package does when installed (Cache.m).
#import "Cache.h"
#import "Keys.h"
#import "Rainbow.h"
#import <UIKit/UIKit.h>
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

static id IBRead(NSString *key) {
    CFPreferencesAppSynchronize(IB_DOMAIN);
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, IB_DOMAIN));
    return value ?: IBDefaults()[key];
}

static void IBWrite(NSString *key, id value) {
    CFPreferencesSetAppValue((__bridge CFStringRef)key, (__bridge CFPropertyListRef)value, IB_DOMAIN);
    CFPreferencesAppSynchronize(IB_DOMAIN);
    notify_post(IB_PREFS_NOTIFICATION);
    [NSNotificationCenter.defaultCenter postNotificationName:IBChangedNotification object:key];
}

static id IBValue(NSString *key) {
    id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, IB_DOMAIN));
    return value ?: IBDefaults()[key];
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

// This phone's top, with the island as the settings draw it.

#pragma mark - A slider with its name and value

@interface IBSliderCell : PSTableCell <UIGestureRecognizerDelegate>
@end

@implementation IBSliderCell {
    UILabel *_title;
    UILabel *_value;
    UISlider *_slider;
    NSString *_key;
    NSString *_unit;
    CFTimeInterval _written;
    UIPanGestureRecognizer *_pan;
    BOOL _panDecided;
    BOOL _panLive;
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
        _title.userInteractionEnabled = NO;
        _value.userInteractionEnabled = NO;
        _slider = [[UISlider alloc] init];
        _slider.thumbTintColor = UIColor.whiteColor;
        _slider.minimumTrackTintColor = UIColor.systemBlueColor;
        _slider.maximumTrackTintColor = [UIColor colorWithWhite:0.5 alpha:0.45];
        [_slider addTarget:self action:@selector(slid) forControlEvents:UIControlEventValueChanged];
        [_slider addTarget:self
                    action:@selector(released)
          forControlEvents:UIControlEventTouchUpInside | UIControlEventTouchUpOutside | UIControlEventTouchCancel];
        // A pan of our own beside the slider's tracking: when the page takes
        // the touch away to scroll, the slider stops answering and its number
        // freezes. This one keeps driving the value, sideways only.
        _pan = [[UIPanGestureRecognizer alloc] initWithTarget:self action:@selector(panned:)];
        _pan.delegate = self;
        _pan.cancelsTouchesInView = NO;
        [_slider addGestureRecognizer:_pan];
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
            [_slider.topAnchor constraintEqualToAnchor:_title.bottomAnchor constant:6],
            [_slider.heightAnchor constraintEqualToConstant:32],
        ]];
    }
    return self;
}

- (void)refreshCellContentsWithSpecifier:(PSSpecifier *)specifier {
    [super refreshCellContentsWithSpecifier:specifier];
    self.textLabel.text = nil;
    _key = [specifier propertyForKey:@"key"];
    _unit = [specifier propertyForKey:@"unit"];
    _title.text = [specifier propertyForKey:@"title"];
    _slider.minimumValue = [[specifier propertyForKey:@"min"] floatValue];
    _slider.maximumValue = [[specifier propertyForKey:@"max"] floatValue];
    // A refresh mid-drag (reuse, trait change) must not snap the thumb back.
    if (!_slider.tracking) {
        _slider.value = [IBRead(_key) floatValue];
    }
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

- (void)panned:(UIPanGestureRecognizer *)pan {
    if (pan.state == UIGestureRecognizerStateBegan) {
        _panDecided = NO;
        _panLive = NO;
    }
    if (!_panDecided && pan.state == UIGestureRecognizerStateChanged) {
        // Decided once the pull shows its direction: mostly down is the page
        // scrolling, not a slide.
        CGPoint moved = [pan translationInView:_slider];
        if (fabs(moved.x) > 6 || fabs(moved.y) > 6) {
            _panDecided = YES;
            _panLive = fabs(moved.x) >= fabs(moved.y);
        }
    }
    if (!_panLive) {
        return;
    }
    if (pan.state == UIGestureRecognizerStateChanged) {
        CGPoint point = [pan locationInView:_slider];
        CGRect track = [_slider trackRectForBounds:_slider.bounds];
        CGFloat span = track.size.width > 0 ? track.size.width : _slider.bounds.size.width;
        CGFloat at = span > 0 ? (point.x - track.origin.x) / span : 0;
        _slider.value = _slider.minimumValue +
                        MIN(MAX(at, 0), 1) * (_slider.maximumValue - _slider.minimumValue);
        [self slid];
    } else if (pan.state == UIGestureRecognizerStateEnded || pan.state == UIGestureRecognizerStateCancelled) {
        _panLive = NO;
        [self released];
    }
}

- (BOOL)gestureRecognizer:(UIGestureRecognizer *)gesture
    shouldRecognizeSimultaneouslyWithGestureRecognizer:(UIGestureRecognizer *)other {
    return gesture == _pan;
}

- (void)didMoveToWindow {
    [super didMoveToWindow];
    // With content-touch delay on, a quick pull on the thumb turns into a
    // scroll and the slider looks stuck; this cell wants the touch itself.
    for (UIView *view = self.superview; view != nil; view = view.superview) {
        if ([view isKindOfClass:UITableView.class]) {
            ((UITableView *)view).delaysContentTouches = NO;
            break;
        }
    }
}

- (UIView *)hitTest:(CGPoint)point withEvent:(UIEvent *)event {
    if (_slider != nil &&
        CGRectContainsPoint([self convertRect:_slider.frame fromView:_slider.superview], point)) {
        return _slider;
    }
    return [super hitTest:point withEvent:event];
}

@end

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

#pragma mark - The page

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

    [list addObject:[self group:@"Hình dáng" footer:@"Đổi độ rộng xong nên Respring. 100% là rộng như iPhone 14 Pro."]];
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

    [list addObject:[self group:@"Viền cầu vồng"
                         footer:@"Viền bảy màu chạy quanh island, bám theo hoạt ảnh của island. “Giữ viền khi island trống”: island trống vẫn hiện cùng viền. Nút demo cho island phồng ra và chạy viền vài giây, kể cả khi đang tắt viền."]];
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
    [list addObject:[self button:@"Demo trên island thật" action:@selector(demoRing)
                            icon:IBRowIcon(@"sparkles", UIColor.systemOrangeColor)]];

    [list addObject:[self group:@"Thông báo"
                         footer:@"Đưa thông báo (banner) xuống dưới tai thỏ, giống Fix Notification Banner của "
                                @"VisibleIsland."]];
    [list addObject:[self toggle:@"Banner xuống dưới" key:kIBBanner icon:@"bell.badge.fill" color:UIColor.systemRedColor]];
    [list addObject:[self slider:@"Banner lệch ngang" key:kIBBannerX from:-60 to:60 unit:@" pt"]];
    [list addObject:[self slider:@"Banner lệch dọc" key:kIBBannerY from:-30 to:80 unit:@" pt"]];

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
    self.navigationItem.largeTitleDisplayMode = UINavigationItemLargeTitleDisplayModeAlways;
    // The specifiers stay iOS's; the materials are the modern part. Native
    // glass is an iOS 26 API, so on iOS 16 this is a system blur behind
    // translucent rows, which reads the same way.
    UIVisualEffectView *backdrop = [[UIVisualEffectView alloc]
        initWithEffect:[UIBlurEffect effectWithStyle:UIBlurEffectStyleSystemChromeMaterial]];
    backdrop.frame = self.table.bounds;
    backdrop.autoresizingMask = UIViewAutoresizingFlexibleWidth | UIViewAutoresizingFlexibleHeight;
    self.table.backgroundView = backdrop;
    self.table.backgroundColor = UIColor.clearColor;
    [NSNotificationCenter.defaultCenter addObserver:self
                                           selector:@selector(pickRingColor)
                                               name:IBPickRingNotification
                                             object:nil];
}

- (void)tableView:(UITableView *)tableView
        willDisplayCell:(UITableViewCell *)cell
      forRowAtIndexPath:(NSIndexPath *)indexPath {
    (void)tableView;
    (void)indexPath;
    static UIColor *glassDark, *glassLight;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        glassDark = [UIColor colorWithWhite:1 alpha:0.09];
        glassLight = [UIColor colorWithWhite:1 alpha:0.62];
    });
    cell.backgroundColor = [UIColor colorWithDynamicProvider:^UIColor *(UITraitCollection *trait) {
        return trait.userInterfaceStyle == UIUserInterfaceStyleDark ? glassDark : glassLight;
    }];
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

- (void)pickRingColor {
    [self pickColorFor:kIBRingColor title:@"Màu viền"];
}

// Asks SpringBoard to swell the island and run the ring for a few seconds.
- (void)demoRing {
    static int token = NOTIFY_TOKEN_INVALID;
    if (token == NOTIFY_TOKEN_INVALID) {
        notify_register_check(IB_DEMO_NOTIFICATION, &token);
    }
    notify_set_state(token, 0);
    notify_post(IB_DEMO_NOTIFICATION);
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
