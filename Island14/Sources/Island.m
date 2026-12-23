// SPDX-License-Identifier: MIT
//
// Island14's own Dynamic Island, for notched iPhones on iOS 16 to 18 where
// VisibleIsland is not installed. It is turned on in memory only: without the
// tweak the phone is stock again.
//
//  - iOS asks SBFEffectiveArtworkSubtype what kind of screen it has. In
//    SpringBoard the answer is an iPhone 14 Pro's, so it sets the island up as
//    there. Where the answer reaches apps and the Home Screen, or decides about
//    Face ID, the padlock, the privacy dot or the proximity sensor, the real
//    one is kept.
//  - Apple's apps and replayd, such as those showing timers, calls or screen
//    recording, are told there is an island (SBSIsSystemApertureAvailable).
//
// Tweak.m lays the island out over the notch. C functions are hooked with the
// loader's MSHookFunction, ElleKit's on these jailbreaks. Compiled with
// IB_DAEMON, this file alone is the dylib for replayd.
#import "Island14.h"

#import <CoreGraphics/CoreGraphics.h>
#import <dlfcn.h>
#import <ptrauth.h>
#import <sys/utsname.h>

os_log_t IBLog(void) {
    static os_log_t log;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        log = os_log_create("com.vetcuongje.island14", "tweak");
    });
    return log;
}

void IBHook(Class cls, SEL selector, IMP replacement, IMP *original) {
    Method method = class_getInstanceMethod(cls, selector);
    if (method == NULL) {
        return;
    }
    if (original != NULL) {
        *original = method_getImplementation(method);
    }
    // Override in cls itself, never in the superclass it may inherit from.
    if (!class_addMethod(cls, selector, replacement, method_getTypeEncoding(method))) {
        method_setImplementation(class_getInstanceMethod(cls, selector), replacement);
    }
}

static BOOL IBOwned = NO;

BOOL IBOwnsIsland(void) {
    return IBOwned;
}

#pragma mark - The report

static NSString *const IBReportPath = @"/var/mobile/Documents/Island14.txt";
static NSMutableString *IBReportText; // nil where no report is kept

void IBReport(NSString *format, ...) {
    va_list arguments;
    va_start(arguments, format);
    NSString *line = [[NSString alloc] initWithFormat:format arguments:arguments];
    va_end(arguments);
    os_log(IBLog(), "%{public}@", line);
    @synchronized (IBReportPath) {
        [IBReportText appendFormat:@"%@\n", line];
        [IBReportText writeToFile:IBReportPath atomically:YES encoding:NSUTF8StringEncoding error:NULL];
    }
}

static NSString *IBModel(void) {
    struct utsname name;
    return uname(&name) == 0 ? @(name.machine) : @"";
}

#pragma mark - Which phones

// The notched iPhones that iOS 16 to 18 run on.
static BOOL IBIsNotched(void) {
    static const char *const models[] = {
        "iPhone10,3", "iPhone10,6",                             // X
        "iPhone11,2", "iPhone11,4", "iPhone11,6", "iPhone11,8", // XS, XS Max, XR
        "iPhone12,1", "iPhone12,3", "iPhone12,5",               // 11 to 11 Pro Max
        "iPhone13,1", "iPhone13,2", "iPhone13,3", "iPhone13,4", // 12 mini to 12 Pro Max
        "iPhone14,2", "iPhone14,3", "iPhone14,4", "iPhone14,5", // 13 mini to 13 Pro Max
        "iPhone14,7", "iPhone14,8", "iPhone17,5",               // 14, 14 Plus, 16e
    };
    NSString *model = IBModel();
    for (size_t i = 0; i < sizeof(models) / sizeof(models[0]); i++) {
        if ([model isEqualToString:@(models[i])]) {
            return YES;
        }
    }
    return NO;
}

// VisibleIsland, installed next to us, turns on and places its own island.
static BOOL IBHasVisibleIsland(void) {
    Dl_info info;
    const void *here = ptrauth_strip((const void *)IBHasVisibleIsland, ptrauth_key_function_pointer);
    if (dladdr(here, &info) == 0 || info.dli_fname == NULL) {
        return NO;
    }
    NSString *directory = [@(info.dli_fname) stringByDeletingLastPathComponent];
    NSString *visible = [directory stringByAppendingPathComponent:@"VisibleIsland.dylib"];
    return [NSFileManager.defaultManager fileExistsAtPath:visible];
}

#pragma mark - Hooking C functions

typedef void (*IBHookFunctionType)(void *symbol, void *replacement, void **original);

static IBHookFunctionType IBFindHookFunction(void) {
    void *function = dlsym(RTLD_DEFAULT, "MSHookFunction");
    // ElleKit's, beside TweakInject, in case nothing has loaded it yet.
    static const char *const libraries[] = {"@loader_path/../libellekit.dylib", "@loader_path/../libsubstrate.dylib"};
    for (int i = 0; function == NULL && i < 2; i++) {
        void *library = dlopen(libraries[i], RTLD_LAZY);
        if (library != NULL) {
            function = dlsym(library, "MSHookFunction");
        }
    }
    return (IBHookFunctionType)function;
}

// Replaces a C function for good: the original is not called again.
static BOOL IBReplaceFunction(const char *name, void *replacement) {
    IBHookFunctionType hook = IBFindHookFunction();
    void *symbol = dlsym(RTLD_DEFAULT, name);
    if (hook == NULL || symbol == NULL) {
        IBReport(@"cannot hook %s: %s", name, symbol == NULL ? "no such function" : "no MSHookFunction");
        return NO;
    }
    hook(symbol, replacement, NULL);
    return YES;
}

#pragma mark - The screen's kind, in SpringBoard

static _Thread_local unsigned IBReal; // above 0 where iOS is to see the real screen
static long IBRealSubtype;
static uintptr_t IBLockSetup; // the padlock's setup, a C function told apart by its caller

static BOOL IBIsIslandSubtype(long subtype) {
    return subtype == 2556 || subtype == 2622 || subtype == 2796 || subtype == 2868;
}

static long IBSubtype(void) {
    uintptr_t caller = (uintptr_t)__builtin_return_address(0);
    if (IBReal > 0 || (IBLockSetup != 0 && caller > IBLockSetup && caller < IBLockSetup + 0x100)) {
        return IBRealSubtype;
    }
    return 2556; // iPhone 14 Pro
}

// Runs one method with iOS seeing the real screen. Object, BOOL and integer
// arguments and results all travel in registers, which this passes on as they
// are.
#define IB_REAL(name)                                                        \
    static void *(*IBOriginal##name)(void *, SEL, void *, void *);           \
    static void *IB##name(void *self, SEL _cmd, void *first, void *second) { \
        IBReal++;                                                            \
        void *result = IBOriginal##name(self, _cmd, first, second);          \
        IBReal--;                                                            \
        return result;                                                       \
    }

IB_REAL(DefaultContext)
IB_REAL(ContextFor)
IB_REAL(MainThreadFreeContext)
IB_REAL(DotManager)
IB_REAL(DotInit)
IB_REAL(DotInitWithScene)
IB_REAL(DotSpringsInContainer)
IB_REAL(DotSprings)
IB_REAL(DotFastFades)
IB_REAL(DotProminent)
IB_REAL(DotVisibility)
IB_REAL(LockElementSupported)
IB_REAL(LockFile)
IB_REAL(LockFileContent)
IB_REAL(ExternalLock)
IB_REAL(TransientLock)
IB_REAL(PasscodeView)
IB_REAL(AmbientPasscodeView)
IB_REAL(Flashlight)
IB_REAL(CoverSheetPull)
IB_REAL(CoverSheetTransition)
IB_REAL(SnapshotScaling)
IB_REAL(ProximityPolicy)
IB_REAL(ProximitySettings)

// Those with floating point or struct arguments or results need their types.
static void (*IBOriginalDotSize)(void *, SEL, double, double);
static void IBDotSize(void *self, SEL _cmd, double size, double alpha) {
    IBReal++;
    IBOriginalDotSize(self, _cmd, size, alpha);
    IBReal--;
}

static double (*IBOriginalPasscodeOffset)(void *, SEL, CGRect, double, double);
static double IBPasscodeOffset(void *self, SEL _cmd, CGRect frame, double top, double bottom) {
    IBReal++;
    double offset = IBOriginalPasscodeOffset(self, _cmd, frame, top, bottom);
    IBReal--;
    return offset;
}

static void *(*IBOriginalTeachableMoments)(void *, SEL, CGRect);
static void *IBTeachableMoments(void *self, SEL _cmd, CGRect frame) {
    IBReal++;
    void *view = IBOriginalTeachableMoments(self, _cmd, frame);
    IBReal--;
    return view;
}

// A "+" before the selector means a class method. Which of them there are
// varies with the iOS version.
static void IBKeepReal(const char *className, const char *method, IMP replacement, IMP *original) {
    Class cls = objc_getClass(className);
    if (method[0] == '+') {
        cls = cls != Nil ? object_getClass(cls) : Nil;
        method++;
    }
    IBHook(cls, sel_registerName(method), replacement, original);
    if (*original == NULL) {
        IBReport(@"no %s %s", className, method);
    }
}

#define IB_KEEP(className, method, name) IBKeepReal(className, method, (IMP)IB##name, (IMP *)&IBOriginal##name)

static void IBKeepRealWhereItCounts(void) {
    // Loaded only later otherwise; absent before iOS 17.
    dlopen("/System/Library/PrivateFrameworks/AmbientUI.framework/AmbientUI", RTLD_LAZY);

    // What apps are told of the screen, which the Home Screen's layout follows.
    IB_KEEP("UISDisplayContext", "+sb_embeddedDisplayDefaultContext", DefaultContext);
    IB_KEEP("UISDisplayContext", "+sb_defaultContextForDisplayConfiguration:", ContextFor);
    IB_KEEP("UISDisplayContext", "+sb_mainThreadFree_embeddedDisplayDefaultContext", MainThreadFreeContext);
    // The camera and microphone dot, which in the island would be under the notch.
    IB_KEEP("SBRecordingIndicatorManager", "initWithWindowScene:", DotManager);
    IB_KEEP("SBRecordingIndicatorViewController", "initForLocation:", DotInit);
    IB_KEEP("SBRecordingIndicatorViewController", "initForLocation:windowScene:", DotInitWithScene);
    IB_KEEP("SBRecordingIndicatorViewController", "_usesSpringAnimationsWithContainerView", DotSpringsInContainer);
    IB_KEEP("SBRecordingIndicatorViewController", "_usesSpringAnimations", DotSprings);
    IB_KEEP("SBRecordingIndicatorViewController", "_screenTypeForcesFastFadeAnimations", DotFastFades);
    IB_KEEP("SBRecordingIndicatorViewController", "_hasProminentIdleState", DotProminent);
    IB_KEEP("SBRecordingIndicatorViewController", "updateIndicatorVisibility:", DotVisibility);
    IB_KEEP("SBRecordingIndicatorViewController", "_updateIndicatorViewSize:alpha:", DotSize);
    // Face ID and the padlock stay as on a notched phone: the island's ones
    // need images that phones like this may not come with.
    IB_KEEP("SBLockElementViewProvider", "+deviceSupportsElement", LockElementSupported);
    IB_KEEP("SBUIProudLockIconView", "fileNameForCurrentDevice", LockFile);
    IB_KEEP("SBUIProudLockIconContentView", "_fileNameForCurrentDevice", LockFileContent);
    IB_KEEP("SBUIPasscodeLockViewBase", "_accountingForExternallyShownProudLock", ExternalLock);
    IB_KEEP("SBUIPasscodeLockViewWithKeypad",
            "_offsetForCenteringTitleAndEntryFieldFrame:withTopYvalue:bottomYvalue:", PasscodeOffset);
    IB_KEEP("SBPasscodeEntryTransientOverlayViewController", "viewDidLoad", PasscodeView);
    IB_KEEP("AMUIInlineAuthenticationViewController", "viewDidLoad", AmbientPasscodeView);
    IB_KEEP("SBAmbientPresentationController", "_displayTransientLockElementIfNecessaryForKeyBagState:",
            TransientLock);
    // The island's flashlight adjusts a beam which these phones cannot.
    IB_KEEP("SBUIFlashlightController", "deviceSupportsDynamicFlashlightInterface", Flashlight);
    // The Lock Screen and App Switcher as on a notched phone.
    IB_KEEP("SBCoverSheetPrimarySlidingViewController", "customGestureRecognizerForGrabberTongue:", CoverSheetPull);
    IB_KEEP("CSInterstitialTransitionSource", "prepareForPresentation", CoverSheetTransition);
    IB_KEEP("CSTeachableMomentsContainerView", "initWithFrame:", TeachableMoments);
    IB_KEEP("SBAppSwitcherReusableSnapshotView", "_doNonUniformScalingForApplication:", SnapshotScaling);
    // The proximity sensor is in the notch, so it keeps the notch phone's rules.
    IB_KEEP("SBProximityBacklightPolicyFactory",
            "+createNewProximityBacklightPolicyWithBacklightController:sensorModeController:", ProximityPolicy);
    IB_KEEP("SBProximitySettings", "setDefaultValues", ProximitySettings);
}

// These remember what they are told the first time, so ask them before faking.
static void IBAskFirst(const char *name) {
    BOOL (*function)(void) = (BOOL (*)(void))dlsym(RTLD_DEFAULT, name);
    if (function != NULL) {
        function();
    }
}

static void *(*IBOriginalControllerInit)(void *, SEL, void *);
static void *IBControllerInit(void *self, SEL _cmd, void *scene) {
    void *controller = IBOriginalControllerInit(self, _cmd, scene);
    IBReport(@"island controller %s", controller != NULL ? "created" : "NOT created");
    return controller;
}

static void IBGateSpringBoard(void) {
    IBHook(objc_getClass("SBSystemApertureController"), sel_registerName("initWithWindowScene:"),
           (IMP)IBControllerInit, (IMP *)&IBOriginalControllerInit);
    long (*subtype)(void) = (long (*)(void))dlsym(RTLD_DEFAULT, "SBFEffectiveArtworkSubtype");
    if (subtype == NULL) {
        IBReport(@"no SBFEffectiveArtworkSubtype: no island");
        return;
    }
    IBAskFirst("_SBF_Private_IsN84OrSimilarDevice");
    IBAskFirst("_SBF_Private_IsN84ZoomedOrSimilarDevice");
    IBRealSubtype = subtype();
    IBReport(@"screen subtype %ld", IBRealSubtype);
    if (IBIsIslandSubtype(IBRealSubtype)) {
        IBReport(@"iOS has the island on already (MobileGestalt), left as it is");
        return;
    }
    IBKeepRealWhereItCounts();
    void *lockSetup = dlsym(RTLD_DEFAULT, "SBUIProudLockContainerViewControllerConfigurationDefault");
    IBLockSetup = (uintptr_t)ptrauth_strip(lockSetup, ptrauth_key_function_pointer);
    if (IBReplaceFunction("SBFEffectiveArtworkSubtype", (void *)IBSubtype)) {
        IBReport(@"island turned on");
    }
}

#pragma mark - Every process

static BOOL IBIslandAvailable(void) {
    return YES;
}

void IBStartIsland(void) {
    if (!IBIsNotched() || IBHasVisibleIsland()) {
        return;
    }
    IBOwned = YES;
    NSString *bundleID = NSBundle.mainBundle.bundleIdentifier;
    NSString *path = NSBundle.mainBundle.executablePath;
#ifndef IB_DAEMON
    // Only Apple's apps: others have no use for it, and some look for hooks in
    // system functions.
    if (![NSBundle.mainBundle.bundlePath hasSuffix:@".app"]) {
        return;
    }
#endif
    if (!([bundleID hasPrefix:@"com.apple."] || [path hasPrefix:@"/System/"] || [path hasPrefix:@"/usr/"])) {
        return;
    }
    if ([bundleID isEqualToString:@"com.apple.springboard"]) {
        IBReportText = [NSMutableString string];
        IBReport(@"Island14 %@, %@, iOS %@", @IB_VERSION, IBModel(),
                 NSProcessInfo.processInfo.operatingSystemVersionString);
        IBGateSpringBoard();
    }
    if (dlsym(RTLD_DEFAULT, "SBSIsSystemApertureAvailable") != NULL) {
        IBReplaceFunction("SBSIsSystemApertureAvailable", (void *)IBIslandAvailable);
    }
}

#ifdef IB_DAEMON
__attribute__((constructor)) static void IBInitializeDaemon(void) {
    @autoreleasepool {
        IBStartIsland();
    }
}
#endif
