// SPDX-License-Identifier: MIT
//
// What Settings changes about the island, in SpringBoard: its place, size and
// look, when it hides, iOS's liquid effect, the banners, and the Face ID lock
// that the island's subtype makes iOS load from a file this phone may lack.
//
// Everything here hooks only methods that are there with the types expected,
// and after two SpringBoard launches in a row that did not last, none of it is
// installed until Settings turns it back on.
#import "Extras.h"
#import "Keys.h"
#import <QuartzCore/QuartzCore.h>
#import <notify.h>
#import <objc/message.h>
#import <objc/runtime.h>

static NSDictionary *IBSettings; // what Settings holds, defaults filled in
static BOOL IBOff = NO;          // the guard tripped
static NSMutableString *IBHookReport;

#pragma mark - Settings

static void IBLoadSettings(void) {
    NSDictionary *defaults = IBDefaults();
    NSMutableDictionary *settings = [defaults mutableCopy];
    CFPreferencesAppSynchronize(IB_DOMAIN);
    for (NSString *key in defaults) {
        id value = CFBridgingRelease(CFPreferencesCopyAppValue((__bridge CFStringRef)key, IB_DOMAIN));
        if ([value isKindOfClass:NSNumber.class] || [value isKindOfClass:NSString.class]) {
            settings[key] = value;
        }
    }
    IBSettings = settings;
}

// With the newer features off, as version 2.1 was: the defaults.
id IBSetting(NSString *key) {
    if (IBSettings == nil) {
        IBSettings = IBDefaults();
    }
    return IBOff ? IBDefaults()[key] : IBSettings[key];
}

BOOL IBSettingBool(NSString *key) {
    return [IBSetting(key) boolValue];
}

CGFloat IBSettingNumber(NSString *key) {
    return [IBSetting(key) doubleValue];
}

static CGFloat IBClamped(NSString *key, CGFloat low, CGFloat high) {
    return MIN(MAX(IBSettingNumber(key), low), high);
}

UIColor *IBIslandColor(void) {
    NSString *hex = IBSetting(kIBColor);
    if (IBOff || ![hex isKindOfClass:NSString.class] || hex.length != 7 || [hex characterAtIndex:0] != '#') {
        return nil;
    }
    unsigned rgb = 0;
    if (![[NSScanner scannerWithString:[hex substringFromIndex:1]] scanHexInt:&rgb] || rgb == 0) {
        return nil;
    }
    return [UIColor colorWithRed:((rgb >> 16) & 0xFF) / 255.0
                           green:((rgb >> 8) & 0xFF) / 255.0
                            blue:(rgb & 0xFF) / 255.0
                           alpha:1];
}

CGFloat IBWidthScale(void) {
    return IBClamped(kIBWidth, 50, 120) / 100;
}

CGFloat IBIslandOpacity(void) {
    return IBOff ? 1 : IBClamped(kIBOpacity, 10, 100) / 100;
}

static CGFloat IBScaleSetting(void) {
    return IBOff ? 1 : IBClamped(kIBScale, 70, 140) / 100;
}

CGFloat IBIslandScale(void) {
    return IBScaleSetting();
}

CGPoint IBIslandShift(void) {
    if (IBOff) {
        return CGPointZero;
    }
    return CGPointMake(IBClamped(kIBOffsetX, -60, 60),
                       IBShiftDown(IBSettingBool(kIBBelowNotch), IBClamped(kIBOffsetY, -20, 60)));
}

// Whether anything is moved or repainted, so iOS's fixed black cover over the
// sensors has to go.
BOOL IBCustomized(void) {
    CGPoint shift = IBIslandShift();
    return shift.x != 0 || shift.y != 0 || IBScaleSetting() != 1 || IBIslandColor() != nil || IBIslandOpacity() < 1;
}

#pragma mark - The guard

// Counts SpringBoard launches that did not last: two in a row, and the newer
// features stay out.
static void IBGuard(void) {
    NSDictionary *state = [NSDictionary dictionaryWithContentsOfFile:IB_GUARD_PATH];
    NSInteger pending = [state[@"pending"] integerValue];
    IBOff = [state[@"tripped"] boolValue] || pending >= 2;
    [@{@"pending" : @(pending + 1), @"tripped" : @(IBOff)} writeToFile:IB_GUARD_PATH atomically:YES];
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, 20 * NSEC_PER_SEC), dispatch_get_main_queue(), ^{
        [@{@"pending" : @0, @"tripped" : @(IBOff)} writeToFile:IB_GUARD_PATH atomically:YES];
    });
}

BOOL IBNewFeaturesOff(void) {
    return IBOff;
}

#pragma mark - Hooking with care

static BOOL IBTypeFits(char type, char wanted) {
    if (wanted == 'q') {
        return type != '\0' && strchr("qQiIlL", type) != NULL;
    }
    return type == wanted;
}

static BOOL IBTypesMatch(Method method, const char *types) {
    char type[16] = "";
    method_getReturnType(method, type, sizeof(type));
    if (types[0] != '*' && !IBTypeFits(type[0], types[0])) {
        return NO;
    }
    unsigned count = method_getNumberOfArguments(method); // with self and _cmd
    const char *arguments = types[1] == ':' ? types + 2 : "";
    if (count != strlen(arguments) + 2) {
        return NO;
    }
    for (unsigned i = 2; i < count; i++) {
        method_getArgumentType(method, i, type, sizeof(type));
        if (!IBTypeFits(type[0], arguments[i - 2])) {
            return NO;
        }
    }
    return YES;
}

BOOL IBTryHook(const char *className, const char *selectorName, const char *types, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    SEL selector = sel_registerName(selectorName);
    Method method = cls != Nil ? class_getInstanceMethod(cls, selector) : NULL;
    BOOL fits = method != NULL && IBTypesMatch(method, types);
    if (fits) {
        IBHook(cls, selector, replacement, original);
    }
    [IBHookReport appendFormat:@"%s %s %s: %s\n", fits ? "✓" : "✗", className, selectorName,
                              fits ? "ok" : method != NULL ? method_getTypeEncoding(method) : "không có"];
    return fits;
}

#pragma mark - Orientation

static BOOL IBLandscape = NO;

static void IBApplyAll(void);

static void IBReadOrientation(void) {
    id app = UIApplication.sharedApplication;
    SEL selector = NSSelectorFromString(@"activeInterfaceOrientation");
    if (![app respondsToSelector:selector]) {
        return;
    }
    BOOL landscape = UIInterfaceOrientationIsLandscape(((NSInteger (*)(id, SEL))objc_msgSend)(app, selector));
    if (landscape != IBLandscape) {
        IBLandscape = landscape;
        IBApplyAll();
    }
}

static void IBReadOrientationSoon(void) {
    dispatch_async(dispatch_get_main_queue(), ^{
        IBReadOrientation();
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, NSEC_PER_SEC / 2), dispatch_get_main_queue(), ^{
            IBReadOrientation();
        });
    });
}

BOOL IBIsLandscape(void) {
    return IBLandscape;
}

// SpringBoard tells these of its active interface orientation's changes.
@interface IBOrientationObserver : NSObject
@end

@implementation IBOrientationObserver

- (void)activeInterfaceOrientationDidChangeToOrientation:(NSInteger)orientation
                                  willAnimateWithDuration:(double)duration
                                          fromOrientation:(NSInteger)previous {
    IBReadOrientationSoon();
}

- (void)activeInterfaceOrientationWillChangeToOrientation:(NSInteger)orientation {
    IBReadOrientationSoon();
}

// Whatever else a later SpringBoard calls them.
- (NSMethodSignature *)methodSignatureForSelector:(SEL)selector {
    NSMethodSignature *signature = [super methodSignatureForSelector:selector];
    if (signature == nil && [NSStringFromSelector(selector) hasPrefix:@"activeInterfaceOrientation"]) {
        signature = [NSMethodSignature signatureWithObjCTypes:"v@:q"];
    }
    return signature;
}

- (void)forwardInvocation:(NSInvocation *)invocation {
    IBReadOrientationSoon();
}

@end

static void IBWatchOrientation(void) {
    static IBOrientationObserver *observer;
    observer = [[IBOrientationObserver alloc] init];
    id app = UIApplication.sharedApplication;
    SEL add = NSSelectorFromString(@"addActiveOrientationObserver:");
    if ([app respondsToSelector:add]) {
        ((void (*)(id, SEL, id))objc_msgSend)(app, add, observer);
    }
    [NSNotificationCenter.defaultCenter addObserverForName:UIDeviceOrientationDidChangeNotification
                                                    object:nil
                                                     queue:NSOperationQueue.mainQueue
                                                usingBlock:^(NSNotification *note) {
        IBReadOrientationSoon();
    }];
    IBReadOrientation();
}

#pragma mark - Where it is and whether it shows

static NSHashTable<UIWindow *> *IBApertureWindows;
static NSHashTable<UIView *> *IBCurtains;
static BOOL IBHidden = NO;

CATransform3D IBBaseTransform(CALayer *layer) {
    CGFloat scale = IBScaleSetting();
    CGPoint shift = IBIslandShift();
    if (IBOff || IBLandscape || (scale == 1 && shift.x == 0 && shift.y == 0)) {
        return CATransform3DIdentity;
    }
    // Scaled about the island's top and middle, then moved. A sublayerTransform
    // scales about the anchor point, so move it back.
    CGRect bounds = layer.bounds;
    CGFloat anchorX = CGRectGetMinX(bounds) + layer.anchorPoint.x * CGRectGetWidth(bounds);
    CGFloat anchorY = CGRectGetMinY(bounds) + layer.anchorPoint.y * CGRectGetHeight(bounds);
    return CATransform3DConcat(
        CATransform3DMakeScale(scale, scale, 1),
        CATransform3DMakeTranslation((scale - 1) * (anchorX - CGRectGetMidX(bounds)) + shift.x,
                                     (scale - 1) * (anchorY - IBStockTop) + shift.y, 0));
}

// Masks view away, or back, without touching its alpha, which iOS animates.
static void IBSetMasked(UIView *view, BOOL masked) {
    static const char IBMaskKey;
    CALayer *mine = objc_getAssociatedObject(view, &IBMaskKey);
    if (masked && view.layer.mask == nil) {
        mine = [CALayer layer];
        objc_setAssociatedObject(view, &IBMaskKey, mine, OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        view.layer.mask = mine;
    } else if (!masked && mine != nil && view.layer.mask == mine) {
        view.layer.mask = nil;
    }
}

static void IBCurtain(UIView *curtain) {
    IBSetMasked(curtain, !IBOff && (IBHidden || IBCustomized()));
}

static void IBPlaceWindow(UIWindow *window) {
    CALayer *layer = window.layer;
    CATransform3D base = IBBaseTransform(layer);
    if (!CATransform3DEqualToTransform(layer.sublayerTransform, base)) {
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            layer.sublayerTransform = base;
            [CATransaction commit];
        }];
    }
}

static BOOL IBWantsHidden(void) {
    if (IBOff || IBIslandPressed() || IBDotNeedsIsland()) {
        return NO;
    }
    if (IBLandscape && IBSettingBool(kIBHideLandscape)) {
        return YES;
    }
    // The ring kept round the empty island keeps it shown.
    if (IBSettingBool(kIBRainbow) && IBSettingBool(kIBRingIdle)) {
        return NO;
    }
    return IBSettingBool(kIBHideIdle) && !IBIslandHasContent();
}

BOOL IBIslandIsHidden(void) {
    return IBHidden;
}

static void IBSetHiddenIsland(BOOL hidden) {
    IBHidden = hidden;
    for (UIWindow *window in IBApertureWindows.allObjects) {
        IBSetMasked(window, hidden);
    }
    for (UIView *curtain in IBCurtains.allObjects) {
        IBCurtain(curtain);
    }
    IBUpdateIslandSoon();
    IBUpdateOverlays();
    IBRainbowSoon();
}

// Shows it at once; hides it a little later, once it has had time to shrink.
void IBCheckHidden(void) {
    static BOOL waiting;
    if (!IBWantsHidden()) {
        if (IBHidden) {
            IBSetHiddenIsland(NO);
        }
    } else if (!IBHidden && !waiting) {
        waiting = YES;
        dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.8 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
            waiting = NO;
            if (!IBHidden && IBWantsHidden()) {
                IBSetHiddenIsland(YES);
            }
        });
    }
}

#pragma mark - Its look

static UIView *IBIvarView(id object, const char *name) {
    Ivar ivar = class_getInstanceVariable(object_getClass(object), name);
    const char *type = ivar != NULL ? ivar_getTypeEncoding(ivar) : NULL;
    if (type == NULL || type[0] != '@') {
        return nil;
    }
    id value = object_getIvar(object, ivar);
    return [value isKindOfClass:UIView.class] ? value : nil;
}

static void (*IBOriginalKeyLineMode)(UIView *self, SEL _cmd, NSInteger mode);
static const char IBKeyLineKey; // the line iOS asked for last

CGFloat IBIslandRadius(UIView *container, BOOL live) {
    for (NSString *name in @[ @"_blobEnablingBlackFillView", @"_contentClippingView" ]) {
        CALayer *layer = IBIvarView(container, name.UTF8String).layer;
        CGFloat radius = ((CALayer *)((live ? layer.presentationLayer : nil) ?: layer)).cornerRadius;
        if (radius > 0) {
            return radius;
        }
    }
    return container.layer.cornerRadius;
}

BOOL IBShows(UIView *view) {
    for (; view != nil; view = view.superview) {
        if (view.hidden || view.alpha < 0.05) {
            return NO;
        }
    }
    return YES;
}

// iOS moves the gain map and the black fill out of the container into views
// behind all of them, and animates them there, so they are what to follow.
UIView *IBIslandBody(UIView *container) {
    for (NSString *name in @[ @"_gainMapView", @"_blobEnablingBlackFillView" ]) {
        UIView *body = IBIvarView(container, name.UTF8String);
        if (body != nil && body.window == container.window && IBShows(body)) {
            return body;
        }
    }
    return container;
}

CGRect IBIslandBodyRect(UIView *container) {
    UIView *body = IBIslandBody(container);
    if (body == container) {
        return container.bounds;
    }
    // The views iOS moves them into are given the container's frame, so their
    // coordinates are its own, even while the frames are on their way there.
    UIView *parent = body.superview;
    if (parent == IBIvarView(container, "_subBackgroundGroupingView") ||
        parent == IBIvarView(container, "_backgroundGroupingView")) {
        return body.frame;
    }
    return [body convertRect:body.bounds toView:container];
}

static void IBPaint(UIView *container) {
    static const char IBPaintedKey;
    UIColor *color = IBIslandColor();
    CGFloat opacity = IBIslandOpacity();
    BOOL custom = color != nil || opacity < 1;
    BOOL bare = IBSettingBool(kIBNoOutline);
    // Without animation: this runs inside iOS's own layout animations, and an
    // alpha set there starts a fresh animation toward the value on every pass,
    // so a lowered opacity flickers. The key lines fade with the island too,
    // else they stay full black about a faded one: the black border seen in
    // the island's middle.
    [UIView performWithoutAnimation:^{
        if (custom || [objc_getAssociatedObject(container, &IBPaintedKey) boolValue]) {
            // The island's black: a fill, over a layer that makes it black to
            // the display's brightest.
            UIView *fill = IBIvarView(container, "_blobEnablingBlackFillView");
            UIView *gain = IBIvarView(container, "_gainMapView");
            if (color != nil) {
                // With a colour asked for: the gain view is what draws the
                // shape at rest, over the fill, so under it the colour never
                // reaches the screen. Show the fill and drop the gain.
                fill.hidden = NO;
                fill.backgroundColor = color;
                fill.alpha = opacity;
                gain.alpha = 0;
            } else {
                fill.backgroundColor = UIColor.blackColor;
                fill.alpha = opacity;
                gain.alpha = custom && !fill.hidden ? 0 : opacity;
            }
            objc_setAssociatedObject(container, &IBPaintedKey, @(custom), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
        }
        NSNumber *asked = objc_getAssociatedObject(container, &IBKeyLineKey);
        if (IBOriginalKeyLineMode != NULL && asked != nil) {
            IBOriginalKeyLineMode(container, sel_registerName("setKeyLineMode:"), bare ? 0 : asked.integerValue);
        }
        UIView *dark = IBIvarView(container, "_darkBkgKeyLineView");
        UIView *light = IBIvarView(container, "_lightBkgKeyLineView");
        if (bare) {
            dark.alpha = 0;
            light.alpha = 0;
        } else if (custom) {
            // iOS fades these lines in and out itself; drop its fade, so a
            // line cannot flare back to full black between passes.
            [dark.layer removeAnimationForKey:@"opacity"];
            [light.layer removeAnimationForKey:@"opacity"];
            dark.alpha = opacity;
            light.alpha = opacity;
        }
    }];
}

// Should the liquid effect be added some other way than the methods hooked for
// it: its filters, a blur and then a threshold, are on the view the island's
// black is moved into.
static void IBRemoveGoo(UIView *container) {
    UIView *parent = IBIvarView(container, "_backgroundGroupingView").superview;
    NSArray *filters = parent.layer.filters;
    if (filters.count < 2 || !IBSettingBool(kIBNoGoo)) {
        return;
    }
    SEL type = NSSelectorFromString(@"type");
    for (id filter in filters) {
        if ([filter respondsToSelector:type] &&
            [((id (*)(id, SEL))objc_msgSend)(filter, type) isEqual:@"gaussianBlur"]) {
            parent.layer.filters = nil;
            return;
        }
    }
}

void IBContainerAppeared(UIView *container) {
    if (IBOff || IBApertureWindows == nil) {
        return;
    }
    IBPaint(container);
    IBRemoveGoo(container);
    UIWindow *window = container.window;
    if (window != nil && [NSStringFromClass(window.class) containsString:@"SystemAperture"]) {
        BOOL added = ![IBApertureWindows containsObject:window];
        if (added) {
            [IBApertureWindows addObject:window];
            IBSetMasked(window, IBHidden);
        }
        if (!IBIslandPressed()) {
            IBPlaceWindow(window);
        }
        if (added) {
            IBUpdateOverlays();
        }
    }
    IBCheckHidden();
    IBRainbowRefresh(); // inside iOS's animation, which the ring then follows
    IBRainbowSoon();
}

// Before any of its shapes has been seen, the window of the cover it draws the
// empty island with, which takes touches.
UIWindow *IBIslandWindow(void) {
    for (UIWindow *window in IBApertureWindows.allObjects) {
        if (window.screen == UIScreen.mainScreen) {
            return window;
        }
    }
    for (UIView *curtain in IBCurtains.allObjects) {
        UIWindow *window = curtain.window;
        if (window.userInteractionEnabled && window.screen == UIScreen.mainScreen) {
            return window;
        }
    }
    return IBApertureWindows.anyObject;
}

UIView *IBIslandCurtain(void) {
    UIWindow *island = IBIslandWindow();
    for (UIView *curtain in IBCurtains.allObjects) {
        CGSize size = curtain.bounds.size;
        if (island != nil && curtain.window == island && size.width >= 20 && size.height >= 20 && size.height <= 60) {
            return curtain;
        }
    }
    return nil;
}

CGFloat IBApertureLevel(void) {
    UIWindow *window = IBApertureWindows.anyObject;
    return window != nil ? window.windowLevel : UIWindowLevelStatusBar + 100;
}

UIWindowScene *IBIslandScene(void) {
    UIWindowScene *scene = IBApertureWindows.anyObject.windowScene;
    if (scene != nil) {
        return scene;
    }
    for (UIScene *other in UIApplication.sharedApplication.connectedScenes) {
        if ([other isKindOfClass:UIWindowScene.class] && ((UIWindowScene *)other).screen == UIScreen.mainScreen) {
            return (UIWindowScene *)other;
        }
    }
    return nil;
}

#pragma mark - iOS's methods

static void IBKeyLineMode(UIView *self, SEL _cmd, NSInteger mode) {
    objc_setAssociatedObject(self, &IBKeyLineKey, @(mode), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    IBOriginalKeyLineMode(self, _cmd, IBSettingBool(kIBNoOutline) ? 0 : mode);
}

// The liquid effect that merges and splits the island's shapes; on a notch it
// shows as black blobs, such as when an app playing video is swiped away.
static NSUInteger IBGooAsked = 0; // for the report
static void (*IBOriginalSetBlob)(id self, SEL _cmd, BOOL enabled);
static void IBSetBlob(id self, SEL _cmd, BOOL enabled) {
    IBGooAsked += enabled;
    IBOriginalSetBlob(self, _cmd, enabled && !IBSettingBool(kIBNoGoo));
}

static void (*IBOriginalAddBlob)(id self, SEL _cmd);
static void IBAddBlob(id self, SEL _cmd) {
    if (!IBSettingBool(kIBNoGoo)) {
        IBOriginalAddBlob(self, _cmd);
    }
}

static void (*IBOriginalCurtainLayout)(UIView *self, SEL _cmd);
static void IBCurtainLayout(UIView *self, SEL _cmd) {
    IBOriginalCurtainLayout(self, _cmd);
    [IBCurtains addObject:self];
    IBCurtain(self);
}

#pragma mark - Banners below the island

static NSHashTable<UIWindow *> *IBBanners;
static const char IBMovedKey;

// As VisibleIsland's banner fix: down by the notch's height and a little more.
// What the window draws is moved, so iOS's own frames for it are left alone.
static void IBPlaceBanner(UIWindow *window) {
    BOOL moved = !IBLandscape && IBSettingBool(kIBBanner);
    if (!moved && ![objc_getAssociatedObject(window, &IBMovedKey) boolValue]) {
        return;
    }
    objc_setAssociatedObject(window, &IBMovedKey, @(moved), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    CATransform3D move = CATransform3DIdentity;
    if (moved) {
        move = CATransform3DMakeTranslation(IBClamped(kIBBannerX, -60, 60),
                                            IBNotchSize().height + 7 + IBClamped(kIBBannerY, -30, 80), 0);
    }
    CALayer *layer = window.layer;
    if (!CATransform3DEqualToTransform(layer.sublayerTransform, move)) {
        [UIView performWithoutAnimation:^{
            [CATransaction begin];
            [CATransaction setDisableActions:YES];
            layer.sublayerTransform = move;
            [CATransaction commit];
        }];
    }
}

static void (*IBOriginalBannerHidden)(UIWindow *self, SEL _cmd, BOOL hidden);
static void IBBannerHidden(UIWindow *self, SEL _cmd, BOOL hidden) {
    IBOriginalBannerHidden(self, _cmd, hidden);
    [IBBanners addObject:self];
    IBPlaceBanner(self);
}

static void (*IBOriginalBannerLayout)(UIWindow *self, SEL _cmd);
static void IBBannerLayout(UIWindow *self, SEL _cmd) {
    IBOriginalBannerLayout(self, _cmd);
    [IBBanners addObject:self];
    IBPlaceBanner(self);
}

#pragma mark - The Face ID lock

// iOS picks the lock glyph's animation by the subtype, and the island's may not
// be among this phone's files; take the closest one that is.
static NSString *IBLockFile; // what became of it, for the report

static BOOL IBHasPackage(NSBundle *bundle, NSString *name) {
    return [bundle pathForResource:name ofType:@"ca"] != nil || [bundle pathForResource:name ofType:@"caar"] != nil;
}

static NSString *(*IBOriginalLockName)(id self, SEL _cmd);
static NSString *IBLockName(id self, SEL _cmd) {
    NSString *name = IBOriginalLockName(self, _cmd);
    NSBundle *bundle = [NSBundle bundleForClass:[self class]];
    if (name.length == 0 || IBHasPackage(bundle, name)) {
        IBLockFile = [NSString stringWithFormat:@"%@ (có file)", name];
        return name;
    }
    NSArray<NSString *> *paths = [[bundle pathsForResourcesOfType:@"ca" inDirectory:nil]
        arrayByAddingObjectsFromArray:[bundle pathsForResourcesOfType:@"caar" inDirectory:nil]];
    NSString *best = nil;
    NSUInteger bestLength = 0;
    for (NSString *path in paths) {
        NSString *candidate = path.lastPathComponent.stringByDeletingPathExtension;
        NSUInteger length = [candidate commonPrefixWithString:name options:0].length;
        if (length > bestLength || (length == bestLength && candidate.length < best.length)) {
            best = candidate;
            bestLength = length;
        }
    }
    BOOL found = bestLength >= 4;
    IBLockFile = [NSString stringWithFormat:@"%@ (thiếu file, dùng %@)", name, found ? best : @"không có"];
    os_log(IBLog(), "lock glyph %{public}@", IBLockFile);
    return found ? best : name;
}

#pragma mark - Applying

static void IBApplyAll(void) {
    for (UIView *container in IBIslandContainers()) {
        IBContainerAppeared(container);
        [container setNeedsLayout];
    }
    for (UIWindow *window in IBApertureWindows.allObjects) {
        if (!IBIslandPressed()) {
            IBPlaceWindow(window);
        }
    }
    for (UIView *curtain in IBCurtains.allObjects) {
        IBCurtain(curtain);
    }
    for (UIWindow *banner in IBBanners.allObjects) {
        IBPlaceBanner(banner);
    }
    IBCheckHidden();
    IBUpdateOverlays();
    IBUpdateIslandSoon();
    IBRepublish();
}

void IBReportExtras(NSMutableString *report) {
    NSMutableDictionary *changed = [NSMutableDictionary dictionary];
    for (NSString *key in IBDefaults()) {
        if (![IBSetting(key) isEqual:IBDefaults()[key]]) {
            changed[key] = IBSetting(key);
        }
    }
    [report appendFormat:@"Cài đặt đã đổi: %@\n", changed.count > 0 ? changed : @"không"];
    [report appendFormat:@"Tính năng mới tự tắt: %@\n", IBOff ? @"có" : @"không"];
    [report appendString:IBHookReport ?: @""];
    IBReportRainbow(report);
    [report appendFormat:@"Khoá Face ID: %@\n", IBLockFile ?: @"chưa thấy"];
    [report appendFormat:@"Cửa sổ island: %lu (%@), màn che: %lu, banner: %lu, iOS muốn hiệu ứng lỏng: %lu lần\n",
                         (unsigned long)IBApertureWindows.allObjects.count, IBHidden ? @"đang ẩn" : @"đang hiện",
                         (unsigned long)IBCurtains.allObjects.count, (unsigned long)IBBanners.allObjects.count,
                         (unsigned long)IBGooAsked];
    IBReportOverlays(report);
}

void IBStartExtras(void) {
    IBHookReport = [NSMutableString string];
    IBLoadSettings();
    IBGuard();
    static int token;
    notify_register_dispatch(IB_PREFS_NOTIFICATION, &token, dispatch_get_main_queue(), ^(int t) {
        IBLoadSettings();
        IBApplyAll();
    });
    static int demoToken;
    notify_register_dispatch(IB_DEMO_NOTIFICATION, &demoToken, dispatch_get_main_queue(), ^(int t) {
        IBRunDemo();
    });
    if (IBOff) {
        os_log_error(IBLog(), "the newer features are off after two short SpringBoard launches");
        return;
    }
    IBApertureWindows = [NSHashTable weakObjectsHashTable];
    IBCurtains = [NSHashTable weakObjectsHashTable];
    IBBanners = [NSHashTable weakObjectsHashTable];
    IBTryHook("SBSystemApertureContainerView", "setKeyLineMode:", "v:q", (IMP)IBKeyLineMode,
              (IMP *)&IBOriginalKeyLineMode);
    IBTryHook("SBSystemApertureViewController", "_setBlobEnabled:", "v:B", (IMP)IBSetBlob, (IMP *)&IBOriginalSetBlob);
    IBTryHook("SBSystemApertureViewController", "_addMitosisBlobEffects", "v", (IMP)IBAddBlob,
              (IMP *)&IBOriginalAddBlob);
    IBTryHook("_SBSystemApertureMagiciansCurtainView", "layoutSubviews", "v", (IMP)IBCurtainLayout,
              (IMP *)&IBOriginalCurtainLayout);
    IBTryHook("SBBannerWindow", "setHidden:", "v:B", (IMP)IBBannerHidden, (IMP *)&IBOriginalBannerHidden);
    IBTryHook("SBBannerWindow", "layoutSubviews", "v", (IMP)IBBannerLayout, (IMP *)&IBOriginalBannerLayout);
    IBTryHook("SBUIProudLockIconView", "fileNameForCurrentDevice", "@", (IMP)IBLockName, (IMP *)&IBOriginalLockName);
    IBHookOverlays();
    // SpringBoard's app is not there yet while tweaks load.
    dispatch_async(dispatch_get_main_queue(), ^{
        IBWatchOrientation();
        IBStartOverlays();
    });
}
