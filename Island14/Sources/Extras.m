// SPDX-License-Identifier: MIT
//
// What Settings changes about the island, in SpringBoard: its place, size and
// look, when it hides, the banners, and the Face ID lock that the island's
// subtype makes iOS load from a file this phone may lack. And what it takes
// away: iOS's liquid effect, and the cover that lands below the island.
//
// Everything here hooks only methods that are there with the types expected,
// and after two SpringBoard launches in a row that did not last, none of it is
// installed until Settings turns it back on.
#import "Extras.h"
#import "Keys.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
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

CGPoint IBIslandShift(void) {
    if (IBOff) {
        return CGPointZero;
    }
    return CGPointMake(IBClamped(kIBOffsetX, -60, 60),
                       IBShiftDown(IBSettingBool(kIBBelowNotch), IBClamped(kIBOffsetY, -20, 60)));
}

BOOL IBIsDuo(void) {
    return !IBIsLandscape() && IBSettingBool(kIBDuo);
}

BOOL IBCustomized(void) {
    CGPoint shift = IBIslandShift();
    return IBIsDuo() || shift.x != 0 || shift.y != 0 || IBScaleSetting() != 1 || IBIslandColor() != nil ||
           IBIslandOpacity() < 1;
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

BOOL IBMethodFits(Class cls, SEL selector, const char *types) {
    Method method = cls != Nil ? class_getInstanceMethod(cls, selector) : NULL;
    return method != NULL && IBTypesMatch(method, types);
}

BOOL IBTryHook(const char *className, const char *selectorName, const char *types, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    SEL selector = sel_registerName(selectorName);
    BOOL fits = IBMethodFits(cls, selector, types);
    if (fits) {
        IBHook(cls, selector, replacement, original);
    }
    Method method = cls != Nil ? class_getInstanceMethod(cls, selector) : NULL;
    [IBHookReport appendFormat:@"%@ %s %s: %@\n", fits ? @"✓" : @"✗", className, selectorName,
                              fits ? @"ok" : method != NULL ? @(method_getTypeEncoding(method)) : @"không có"];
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

static NSHashTable<UIWindow *> *IBApertureWindows; // those with the island's shapes
static NSHashTable<UIView *> *IBCurtains;          // iOS's black covers over the sensors
static BOOL IBHidden = NO;

CATransform3D IBBaseTransform(CALayer *layer) {
    CGFloat scale = IBScaleSetting();
    CGRect bounds = layer.bounds;
    CGFloat anchorX = CGRectGetMinX(bounds) + layer.anchorPoint.x * CGRectGetWidth(bounds);
    CGFloat anchorY = CGRectGetMinY(bounds) + layer.anchorPoint.y * CGRectGetHeight(bounds);
    if (IBIsDuo()) {
        // The island standing up at the screen's right edge, as on iPhone Duo:
        // turned a quarter turn about the left-center of its widest shape, so
        // that end is the top of the standing pill, the shape's growth down
        // becomes growth to the left from the right edge, and its widening
        // lengthens the pill downward. What it shows reads turned, top to
        // bottom. The sideways and downward offsets still nudge it; the
        // below-notch move does not apply here.
        CGFloat widest = IBStockWidth * IBWidthScale();
        CGFloat tallest = IBStockHeight;
        for (UIView *container in IBIslandContainers()) {
            CGSize size = container.bounds.size;
            if (container.window == nil || container.window.layer != layer || size.width < 20 ||
                size.height < 20 || size.height > 400 || !IBShows(container)) {
                continue;
            }
            if (size.width > widest) {
                widest = size.width;
                tallest = size.height;
            }
        }
        CGPoint pivot = CGPointMake(CGRectGetMidX(bounds) - widest / 2, IBStockTop + tallest / 2);
        // Where the pill's top end should land, first on the screen: its right
        // side IBDuoRight from the screen's right edge, its top IBDuoTop down.
        // iOS itself scales this window where the display is zoomed (0.949 on
        // an XS Max), about the window's center, so the layer target follows
        // that scale back; unzoomed, it is where the window's bounds put it.
        CGFloat offX = IBClamped(kIBOffsetX, -60, 60), offY = IBClamped(kIBOffsetY, -20, 60);
        CGFloat screenW = UIScreen.mainScreen.bounds.size.width;
        // The window's own zoom: iOS's at first, the display's ratio once iOS
        // has zoomed it (0.949 on an XS Max). The window is the layer's
        // delegate; the tracked windows are the fallback.
        CGFloat zoom = UIScreen.mainScreen.nativeScale > 0
                           ? UIScreen.mainScreen.scale / UIScreen.mainScreen.nativeScale
                           : 1;
        if (!(zoom > 0.01)) {
            zoom = 1;
        }
        UIWindow *owner = nil;
        if ([layer.delegate isKindOfClass:UIWindow.class]) {
            owner = layer.delegate;
        }
        if (owner == nil) {
            for (UIWindow *window in IBApertureWindows.allObjects) {
                if (window.layer == layer) {
                    owner = window;
                    break;
                }
            }
        }
        CGPoint center = CGPointMake(anchorX, anchorY);
        if (owner != nil) {
            center = owner.center;
            if (fabs(owner.transform.b) < 0.001 && owner.transform.a > 0.01) {
                zoom = owner.transform.a;
            }
        }
        // Slimmer along its thickness than along its length, as Duo's capsule is.
        CGFloat along = scale, across2 = scale * IBDuoSlim;
        CGFloat halfThick = across2 * tallest / 2;
        CGPoint target = CGPointMake(anchorX + (screenW - IBDuoRight + offX - center.x) / zoom - halfThick,
                                     anchorY + (IBDuoTop + offY - center.y) / zoom + halfThick);
        // A quarter turn clockwise sends (x, y) to (-y, x); built straight, so
        // the squeeze is on the thickness whichever way concatenation orders
        // it. As with the scale below, a sublayerTransform works about the
        // anchor point, so the move puts the pivot, turned, on the target.
        CATransform3D turn = CATransform3DIdentity;
        turn.m11 = 0;
        turn.m22 = 0;
        turn.m12 = along;
        turn.m21 = -across2;
        turn.m41 = target.x - anchorX - across2 * (anchorY - pivot.y);
        turn.m42 = target.y - anchorY + along * (anchorX - pivot.x);
        return turn;
    }
    CGPoint shift = IBIslandShift();
    if (IBOff || IBLandscape || (scale == 1 && shift.x == 0 && shift.y == 0)) {
        return CATransform3DIdentity;
    }
    // Scaled about the island's top and middle, then moved. A sublayerTransform
    // scales about the anchor point, so move it back.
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

// Whether iOS draws the island's windows smaller than the rest, as it does where
// the display is zoomed, as with this subtype on an XS Max.
static BOOL IBZoomed(UIScreen *screen) {
    return fabs(screen.nativeScale - screen.scale) > 0.001;
}

static void IBCurtain(UIView *curtain) {
    // A second cover sits in a window of its own above everything, one that
    // takes no touches and holds none of the island's shapes. Where the display
    // is zoomed it lands lower than the island, as a black blob below it, and
    // there are no sensors under a notch phone's island to cover. The window
    // also shows iOS's camera and mic dot, so only the cover goes.
    UIWindow *window = curtain.window;
    BOOL above = window != nil && ![IBApertureWindows containsObject:window] &&
                 (!window.userInteractionEnabled || IBApertureWindows.count > 0);
    IBSetMasked(curtain, !IBOff && (IBHidden || IBCustomized() || (above && IBZoomed(window.screen))));
}

static void IBPlaceWindow(UIWindow *window);

// While Duo is on, keep putting the turn back twice a second: iOS rewrites
// the window's sublayerTransform as the island opens, and an idle island
// lays out nothing that would follow the window's own zoom appearing.
static void IBPlaceDuoSoon(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(0.5 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        if (IBIsDuo()) {
            for (UIWindow *window in IBApertureWindows.allObjects) {
                IBPlaceWindow(window);
            }
        }
        IBPlaceDuoSoon();
    });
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

// Whether iOS counts anything, an activity or its mic and camera dot, as showing
// in the island: unknown until it first says.
static NSInteger IBSystemContent = -1;

static BOOL IBWantsHidden(void) {
    if (IBOff || IBDemoRunning() || IBIslandPressed() || IBDotNeedsIsland()) {
        return NO;
    }
    if (IBLandscape && IBSettingBool(kIBHideLandscape)) {
        return YES;
    }
    // The ring kept round the empty island keeps it shown.
    if (IBSettingBool(kIBRainbow) && IBSettingBool(kIBRingIdle)) {
        return NO;
    }
    // Standing as Duo's island does, the pill stays up while empty too.
    if (IBIsDuo()) {
        return NO;
    }
    // Both ways of telling must agree that it shows something.
    return IBSettingBool(kIBHideIdle) && (IBSystemContent == 0 || !IBIslandHasContent());
}

BOOL IBIslandIsHidden(void) {
    return IBHidden;
}

// The window's layer, and all that its controller shows.
static void IBMaskWindow(UIWindow *window, BOOL masked) {
    IBSetMasked(window, masked);
    if (window.rootViewController.viewIfLoaded != nil) {
        IBSetMasked(window.rootViewController.view, masked);
    }
}

static void IBSetHiddenIsland(BOOL hidden) {
    IBHidden = hidden;
    for (UIWindow *window in IBApertureWindows.allObjects) {
        IBMaskWindow(window, hidden);
    }
    for (UIView *curtain in IBCurtains.allObjects) {
        IBCurtain(curtain);
    }
    IBUpdateIslandSoon();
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

UIView *IBIslandContent(UIView *container) {
    return IBIvarView(container, "_scalingContentView") ?: IBIvarView(container, "_rotatingContentView");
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
    if (custom || [objc_getAssociatedObject(container, &IBPaintedKey) boolValue]) {
        // The island's black: a fill, over a layer that makes it black to the
        // display's brightest.
        UIView *fill = IBIvarView(container, "_blobEnablingBlackFillView");
        UIView *gain = IBIvarView(container, "_gainMapView");
        fill.backgroundColor = color ?: UIColor.blackColor;
        fill.alpha = opacity;
        gain.alpha = custom && !fill.hidden ? 0 : opacity;
        objc_setAssociatedObject(container, &IBPaintedKey, @(custom), OBJC_ASSOCIATION_RETAIN_NONATOMIC);
    }
    BOOL bare = IBSettingBool(kIBNoOutline);
    NSNumber *asked = objc_getAssociatedObject(container, &IBKeyLineKey);
    if (IBOriginalKeyLineMode != NULL && asked != nil) {
        IBOriginalKeyLineMode(container, sel_registerName("setKeyLineMode:"), bare ? 0 : asked.integerValue);
    }
    if (bare) {
        IBIvarView(container, "_darkBkgKeyLineView").alpha = 0;
        IBIvarView(container, "_lightBkgKeyLineView").alpha = 0;
    }
}

// Should the liquid effect be added some other way than the methods hooked for
// it: its filters, a blur and then a threshold, are on the view the island's
// black is moved into.
static void IBRemoveGoo(UIView *container) {
    UIView *parent = IBIvarView(container, "_backgroundGroupingView").superview;
    NSArray *filters = parent.layer.filters;
    if (filters.count < 2) {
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
            IBMaskWindow(window, IBHidden);
        }
        if (!IBIslandPressed()) {
            IBPlaceWindow(window);
        }
        if (added) {
            for (UIView *curtain in IBCurtains.allObjects) {
                IBCurtain(curtain);
            }
            IBUpdateDot();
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
// shows as black blobs, such as when an app playing video is swiped away, so it
// stays off.
static NSUInteger IBGooAsked = 0; // for the report
static void (*IBOriginalSetBlob)(id self, SEL _cmd, BOOL enabled);
static void IBSetBlob(id self, SEL _cmd, BOOL enabled) {
    IBGooAsked += enabled;
    IBOriginalSetBlob(self, _cmd, NO);
}

static void (*IBOriginalAddBlob)(id self, SEL _cmd);
static void IBAddBlob(id self, SEL _cmd) {
}

static void (*IBOriginalContainsContent)(id self, SEL _cmd, id controller, BOOL contains);
static void IBContainsContent(id self, SEL _cmd, id controller, BOOL contains) {
    IBOriginalContainsContent(self, _cmd, controller, contains);
    IBSystemContent = contains;
    IBCheckHidden();
    IBRainbowSoon();
}

static void (*IBOriginalCurtainLayout)(UIView *self, SEL _cmd);
static void IBCurtainLayout(UIView *self, SEL _cmd) {
    IBOriginalCurtainLayout(self, _cmd);
    [IBCurtains addObject:self];
    IBCurtain(self);
    IBCheckHidden(); // idle at startup, nothing else might ask
    IBRainbowSoon();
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

#pragma mark - The charging island

// iOS sizes the charging island's right side by the kind of screen and gives a
// notch phone's none, so the percentage ends up under the island. Give it room
// for the percentage and the 42 pt battery beside it.
static double (*IBOriginalPowerWidth)(id self, SEL _cmd);
static double IBPowerWidth(id self, SEL _cmd) {
    double width = IBOriginalPowerWidth(self, _cmd);
    if (width > 0) {
        return width;
    }
    UIFont *font = [UIFont systemFontOfSize:17 weight:UIFontWeightSemibold];
    SEL preferred = NSSelectorFromString(@"sbui_systemAperturePreferredFontForTextStyle:");
    if (IBMethodFits(object_getClass(UIFont.class), preferred, "@:q")) {
        font = ((UIFont * (*)(id, SEL, NSInteger))objc_msgSend)(UIFont.class, preferred, 5) ?: font;
    }
    return ceil([@"100%" sizeWithAttributes:@{NSFontAttributeName : font}].width) + 2 + 42;
}

#pragma mark - iPhone X's gestures on an iPhone 8

// The island's subtype takes an iPhone 8 back to its home button. One that was
// on iPhone X's gestures, subtype 2436, before keeps them: BSPlatform looks for
// that in MobileGestalt's cache, which now says 2556.
static BOOL IBHadGestures(void) {
    return !IBHasNotch() &&
           [[NSDictionary dictionaryWithContentsOfFile:IB_BACKUP_PATH][IBOriginalKey] integerValue] == 2436;
}

static NSInteger (*IBOriginalHomeButton)(id self, SEL _cmd);
static NSInteger IBHomeButton(id self, SEL _cmd) {
    return 2; // none
}

void IBKeepGestures(void) {
    IBTryHook("BSPlatform", "homeButtonType", "q", (IMP)IBHomeButton, (IMP *)&IBOriginalHomeButton);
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
    IBUpdateDot();
    IBRainbowSoon();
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
    [report appendFormat:@"Kiểu Duo (island dọc ở mép phải): %@%@\n", IBSettingBool(kIBDuo) ? @"bật" : @"tắt",
                         IBIsDuo() ? @"" : @" (đang không chạy: cầm ngang, hoặc tính năng mới đã tắt)"];
    [report appendString:IBHookReport ?: @""];
    [report appendFormat:@"Khoá Face ID: %@\n", IBLockFile ?: @"chưa thấy"];
    [report appendFormat:@"Island %@ (muốn ẩn: %@), iOS thấy có nội dung: %@, theo kích thước: %@\n",
                         IBHidden ? @"đang ẩn" : @"đang hiện", IBWantsHidden() ? @"có" : @"không",
                         IBSystemContent < 0 ? @"chưa rõ" : IBSystemContent ? @"có" : @"không",
                         IBIslandHasContent() ? @"có" : @"không"];
    for (UIView *container in IBIslandContainers()) {
        CGRect on = [container convertRect:container.bounds toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
        [report appendFormat:@"  khối %@ %@ alpha %.2f%@ trong %p\n", NSStringFromCGRect(on),
                             NSStringFromCGSize(container.bounds.size), container.alpha,
                             container.hidden ? @" ẩn" : @"", container.window];
    }
    NSMutableSet<UIWindow *> *windows = [NSMutableSet setWithArray:IBApertureWindows.allObjects];
    for (UIView *curtain in IBCurtains.allObjects) {
        if (curtain.window != nil) {
            [windows addObject:curtain.window];
        }
    }
    for (UIWindow *window in windows) {
        CATransform3D sub = window.layer.sublayerTransform;
        [report appendFormat:@"  cửa sổ %p %@ scale %.3f bounds %@ tâm %@%@%@ sub %.2f/%.2f/%.2f/%.2f\n", window,
                             [IBApertureWindows containsObject:window] ? @"island" : @"che",
                             window.transform.a, NSStringFromCGSize(window.bounds.size),
                             NSStringFromCGPoint(window.center), window.layer.mask != nil ? @", đã ẩn" : @"",
                             window.userInteractionEnabled ? @"" : @", không chạm",
                             sub.m11, sub.m12, sub.m21, sub.m22];
    }
    for (UIView *curtain in IBCurtains.allObjects) {
        CGRect on = [curtain convertRect:curtain.bounds toCoordinateSpace:UIScreen.mainScreen.coordinateSpace];
        [report appendFormat:@"  màn che %@ trong %p%@\n", NSStringFromCGRect(on), curtain.window,
                             curtain.layer.mask != nil ? @", đã che" : @""];
    }
    [report appendFormat:@"Màn hình: scale %.3f, nativeScale %.3f; màn che: %lu, banner: %lu, iOS muốn hiệu ứng lỏng: %lu lần\n",
                         UIScreen.mainScreen.scale, UIScreen.mainScreen.nativeScale,
                         (unsigned long)IBCurtains.allObjects.count, (unsigned long)IBBanners.allObjects.count,
                         (unsigned long)IBGooAsked];
    IBReportDot(report);
    IBReportDemo(report);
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
        uint64_t demo = IBDemoRing;
        notify_get_state(t, &demo);
        IBShowDemo((IBDemo)demo);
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
    IBTryHook("SBSystemApertureController", "systemApertureViewController:containsAnyContent:", "v:@B",
              (IMP)IBContainsContent, (IMP *)&IBOriginalContainsContent);
    IBTryHook("SBBannerWindow", "setHidden:", "v:B", (IMP)IBBannerHidden, (IMP *)&IBOriginalBannerHidden);
    IBTryHook("SBBannerWindow", "layoutSubviews", "v", (IMP)IBBannerLayout, (IMP *)&IBOriginalBannerLayout);
    IBTryHook("SBUIProudLockIconView", "fileNameForCurrentDevice", "@", (IMP)IBLockName, (IMP *)&IBOriginalLockName);
    IBTryHook("SBPowerAlertElement", "_trailingViewWidth", "d", (IMP)IBPowerWidth, (IMP *)&IBOriginalPowerWidth);
    BOOL gestures = IBHadGestures();
    if (gestures) {
        IBKeepGestures();
    }
    static int gesturesToken; // held, so the state outlives this
    notify_register_check(IB_GESTURES_NOTIFICATION, &gesturesToken);
    notify_set_state(gesturesToken, gestures);
    IBHookDot();
    IBHookDemo();
    // SpringBoard's app is not there yet while tweaks load.
    dispatch_async(dispatch_get_main_queue(), ^{
        IBWatchOrientation();
        IBStartDot();
        IBCheckHidden();
        IBRainbowSoon();
        IBPlaceDuoSoon();
    });
}
