// iOS27Spoof - reports a raised iOS version (default 27.0) to App Store,
// installd and third-party apps on an iOS 16.3 device.
//
// Layers covered:
//   sysctlbyname / sysctl        (kern.osproductversion, kern.osrelease, kern.osversion)
//   UIDevice.systemVersion
//   NSProcessInfo version methods
//   MobileGestalt ProductVersion
//   App Store / appstored / itunesstored purchase HTTP User-Agent (AppStoreTroller)
//   Clang @available / Swift #available framework API checks (whitelisted apps only)
//   installd MinimumOSVersion + metadata compatibility checks (LowerInstall)
//
// Apple's iOS 18 frameworks are part of the sealed system volume and cannot be
// injected; #available is raised only for explicitly whitelisted third-party
// apps, never for system processes or SpringBoard.
#import "Fishhook.h"
#import "State.h"
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/dyld_images.h>
#include <stdio.h>
#import <UIKit/UIDevice.h>
#include <objc/message.h>
#include <objc/runtime.h>
#include <stdlib.h>
#include <string.h>
#include <sys/sysctl.h>

#pragma mark - Version helpers

static void ISParseVersion(const char *text, NSInteger *major, NSInteger *minor, NSInteger *patch) {
    *major = *minor = *patch = 0;
    if (!text) return;
    sscanf(text, "%ld.%ld.%ld", (long *)major, (long *)minor, (long *)patch);
}

static NSString *ISRewriteUA(NSString *ua) {
    if (ua.length == 0 || [ua rangeOfString:@"iOS/"].location == NSNotFound) return ua;
    static NSRegularExpression *re = nil;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        re = [NSRegularExpression regularExpressionWithPattern:@"iOS/[0-9]+(?:\\.[0-9]+)*"
                                                      options:0 error:nil];
    });
    // AppStoreTroller's buyProduct UA is 99.0.0 so Apple accepts the purchase;
    // disabling the tweak afterwards exposes "download last compatible version".
    NSString *replacement = ISAppStoreProcess() ? @"iOS/99.0.0"
        : [NSString stringWithFormat:@"iOS/%s", ISLoadConfig().version];
    return [re stringByReplacingMatchesInString:ua options:0
                                      range:NSMakeRange(0, ua.length)
                               withTemplate:replacement];
}

static BOOL ISIsPurchaseURL(NSURL *url) {
    NSString *s = url.absoluteString.lowercaseString;
    if (s.length == 0) return NO;
    return [s containsString:@"mzbuy.woa/wa/buyproduct"] ||
           [s containsString:@"mzfinance.woa/wa/volumestoredownloadproduct"];
}

static NSURLRequest *ISRewriteRequest(NSURLRequest *request) {
    if (!ISAppStoreProcess() || ![request isKindOfClass:[NSURLRequest class]]) return request;
    NSDictionary *headers = request.allHTTPHeaderFields;
    NSString *ua = headers[@"User-Agent"] ?: headers[@"user-agent"];
    if (![ua isKindOfClass:[NSString class]] || ![ua containsString:@"iOS/"]) return request;
    NSString *fixed = ISRewriteUA(ua);
    if ([fixed isEqualToString:ua]) return request;
    NSMutableURLRequest *copy = [request mutableCopy];
    [copy setValue:fixed forHTTPHeaderField:@"User-Agent"];
    ISLog(@"NSURLSession %@ UA -> %@ (url=%@)",
          ISIsPurchaseURL(request.URL) ? @"purchase" : @"request", fixed, request.URL);
    return copy;
}

#pragma mark - C symbol hooks

static int (*OrigSysctlByName)(const char *, void *, size_t *, void *, size_t);
static int (*OrigSysctl)(int *, u_int, void *, size_t *, void *, size_t);
static CFTypeRef (*OrigMGCopyAnswer)(CFStringRef);
typedef const struct __CFHTTPMessage *ISHTTPMessageRef;
static void (*OrigCFHTTPSetHeader)(ISHTTPMessageRef, CFStringRef, CFStringRef);

static int ISReturnString(const char *value, void *oldp, size_t *oldlenp) {
    size_t len = strlen(value) + 1;
    if (!oldlenp) return 0;
    if (!oldp) {
        *oldlenp = len;
        return 0;
    }
    size_t avail = *oldlenp;
    memcpy(oldp, value, avail < len ? avail : len);
    if (avail >= len) ((char *)oldp)[len - 1] = '\0';
    *oldlenp = len;
    return 0;
}

static int ISHookSysctlByName(const char *name, void *oldp, size_t *oldlenp,
                              void *newp, size_t newlen) {
    if (newp == NULL && name && ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        static int logged = 0;
        if (strcmp(name, "kern.osproductversion") == 0) {
            if (!logged) { logged = 1; ISLog(@"sysctlbyname kern.osproductversion -> %s", cfg.version); }
            return ISReturnString(cfg.version, oldp, oldlenp);
        }
        if (strcmp(name, "kern.osrelease") == 0)       return ISReturnString(cfg.kernel, oldp, oldlenp);
        if (strcmp(name, "kern.osversion") == 0)       return ISReturnString(cfg.build, oldp, oldlenp);
    }
    return OrigSysctlByName(name, oldp, oldlenp, newp, newlen);
}

static int ISHookSysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp,
                        void *newp, size_t newlen) {
    if (newp == NULL && name && namelen >= 2 && name[0] == CTL_KERN && ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        static int logged = 0;
        if (name[1] == KERN_OSRELEASE) {
            if (!logged) { logged = 1; ISLog(@"sysctl KERN_OSRELEASE -> %s", cfg.kernel); }
            return ISReturnString(cfg.kernel, oldp, oldlenp);
        }
        if (name[1] == KERN_OSVERSION) return ISReturnString(cfg.build, oldp, oldlenp);
    }
    return OrigSysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

static CFTypeRef ISHookMGCopyAnswer(CFStringRef question) {
    if (ISProcessAllowed() && question) {
        if (CFEqual(question, CFSTR("ProductVersion"))) {
            ISConfig cfg = ISLoadConfig();
            static int logged = 0;
            if (!logged) { logged = 1; ISLog(@"MobileGestalt ProductVersion -> %s", cfg.version); }
            return CFStringCreateWithCString(kCFAllocatorDefault, cfg.version, kCFStringEncodingUTF8);
        }
    }
    return OrigMGCopyAnswer ? OrigMGCopyAnswer(question) : NULL;
}

static void ISHookCFHTTPSetHeader(ISHTTPMessageRef msg, CFStringRef field, CFStringRef value) {
    if (ISAppStoreProcess() && field && value &&
        CFEqual(field, CFSTR("User-Agent"))) {
        NSString *rewritten = ISRewriteUA((__bridge NSString *)value);
        value = (__bridge CFStringRef)rewritten;
    }
    if (OrigCFHTTPSetHeader) OrigCFHTTPSetHeader(msg, field, value);
}

#pragma mark - Framework / API availability checks (whitelisted third-party apps)

// Clang's __isPlatformVersionAtLeast (ObjC @available) calls libSystem's
// _availability_version_check with dyld_build_version_t entries. Lowering any
// iOS entry above our configured version makes @available(iOS 18, *) pass.
typedef struct {
    uint32_t platform;
    uint32_t version;
} ISBuildVersion;
#define IS_PLATFORM_IOS 2
#define IS_MAKE_VERSION(maj, min, patch) \
    (((uint32_t)(maj & 0xffff) << 16) | ((uint32_t)(min & 0xff) << 8) | (uint32_t)(patch & 0xff))

typedef bool (*ISAvailabilityCheckIMP)(uint32_t, ISBuildVersion *);
static ISAvailabilityCheckIMP OrigAvailabilityCheck;
static BOOL gAPIAllowed = NO; // cached once in constructor: @available can be hot

static bool ISHookAvailabilityCheck(uint32_t count, ISBuildVersion *versions) {
    if (gAPIAllowed && versions) {
        ISConfig cfg = ISLoadConfig();
        long major = 0, minor = 0, patch = 0;
        ISParseVersion(cfg.version, &major, &minor, &patch);
        uint32_t cur = IS_MAKE_VERSION(major, minor, patch);
        BOOL changed = NO;
        for (uint32_t i = 0; i < count; i++) {
            if (versions[i].platform == IS_PLATFORM_IOS && versions[i].version > cur) {
                versions[i].version = cur;
                changed = YES;
            }
        }
        if (changed) {
            static int logged = 0;
            if (!logged) { logged = 1; ISLog(@"_availability_version_check -> iOS %s", cfg.version); }
        }
    }
    return OrigAvailabilityCheck ? OrigAvailabilityCheck(count, versions) : true;
}

// Swift's #available reads the OS version from libSystem's
// os_system_version_get_current_version (struct of three unsigned ints).
typedef struct {
    unsigned int major;
    unsigned int minor;
    unsigned int patch;
} ISOSVersion;
typedef int (*ISOSVersionGetIMP)(ISOSVersion *);
static ISOSVersionGetIMP OrigOSVersionGet;

static int ISHookOSVersionGet(ISOSVersion *out) {
    if (out && gAPIAllowed) {
        ISConfig cfg = ISLoadConfig();
        long major = 0, minor = 0, patch = 0;
        ISParseVersion(cfg.version, &major, &minor, &patch);
        out->major = (unsigned int)major;
        out->minor = (unsigned int)minor;
        out->patch = (unsigned int)patch;
        static int logged = 0;
        if (!logged) { logged = 1; ISLog(@"os_system_version_get_current_version -> %s", cfg.version); }
        return 0;
    }
    return OrigOSVersionGet ? OrigOSVersionGet(out) : -1;
}

#pragma mark - Objective-C hooks

static NSString *(*OrigSystemVersion)(UIDevice *, SEL);

static NSString *ISHookSystemVersion(UIDevice *self, SEL _cmd) {
    if (ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        static int logged = 0;
        if (!logged) { logged = 1; ISLog(@"UIDevice.systemVersion -> %s", cfg.version); }
        return [NSString stringWithUTF8String:cfg.version];
    }
    return OrigSystemVersion(self, _cmd);
}

static NSOperatingSystemVersion (*OrigOSVersion)(NSProcessInfo *, SEL);
static NSString *(*OrigOSVersionString)(NSProcessInfo *, SEL);
static BOOL (*OrigAtLeastVersion)(NSProcessInfo *, SEL, NSOperatingSystemVersion);

static NSOperatingSystemVersion ISHookOSVersion(NSProcessInfo *self, SEL _cmd) {
    if (ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        static int logged = 0;
        if (!logged) { logged = 1; ISLog(@"NSProcessInfo.operatingSystemVersion -> %s", cfg.version); }
        NSOperatingSystemVersion v = {0, 0, 0};
        ISParseVersion(cfg.version, &v.majorVersion, &v.minorVersion, &v.patchVersion);
        return v;
    }
    return OrigOSVersion(self, _cmd);
}

static NSString *ISHookOSVersionString(NSProcessInfo *self, SEL _cmd) {
    if (ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        return [NSString stringWithFormat:@"Version %s (Build %s)", cfg.version, cfg.build];
    }
    return OrigOSVersionString(self, _cmd);
}

static BOOL ISHookAtLeastVersion(NSProcessInfo *self, SEL _cmd, NSOperatingSystemVersion want) {
    if (ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        NSOperatingSystemVersion have = {0, 0, 0};
        ISParseVersion(cfg.version, &have.majorVersion, &have.minorVersion, &have.patchVersion);
        if (want.majorVersion != have.majorVersion) return want.majorVersion < have.majorVersion;
        if (want.minorVersion != have.minorVersion) return want.minorVersion < have.minorVersion;
        return want.patchVersion <= have.patchVersion;
    }
    return OrigAtLeastVersion(self, _cmd, want);
}

static void (*OrigSetValue)(id, SEL, id, id);
static void (*OrigAddValue)(id, SEL, id, id);
static void (*OrigAddHeaders)(id, SEL, id);

static void ISHookAddHeaders(id self, SEL _cmd, id headers) {
    if (ISAppStoreProcess() && [headers isKindOfClass:[NSDictionary class]]) {
        NSMutableDictionary *copy = [headers mutableCopy];
        NSString *ua = copy[@"User-Agent"] ?: copy[@"user-agent"];
        if ([ua isKindOfClass:[NSString class]]) {
            ISLog(@"NSURLSessionConfiguration HTTPAdditionalHeaders UA %@ -> %@", ua, ISRewriteUA(ua));
            copy[@"User-Agent"] = ISRewriteUA(ua);
            headers = copy;
        }
    }
    OrigAddHeaders(self, _cmd, headers);
}

static void ISHookSetValue(id self, SEL _cmd, id value, id field) {
    if (ISAppStoreProcess() && [field isKindOfClass:[NSString class]] &&
        [value isKindOfClass:[NSString class]] &&
        [field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame) {
        NSString *before = value;
        value = ISRewriteUA(value);
        ISLog(@"UA %@ setValue %@ -> %@ (url=%@)",
              ISIsPurchaseURL([(NSMutableURLRequest *)self URL]) ? @"purchase" : @"",
              before, value, [(NSMutableURLRequest *)self URL]);
    }
    OrigSetValue(self, _cmd, value, field);
}

static void ISHookAddValue(id self, SEL _cmd, id value, id field) {
    if (ISAppStoreProcess() && [field isKindOfClass:[NSString class]] &&
        [value isKindOfClass:[NSString class]] &&
        [field caseInsensitiveCompare:@"User-Agent"] == NSOrderedSame) {
        NSString *before = value;
        value = ISRewriteUA(value);
        ISLog(@"UA addValue %@ -> %@", before, value);
    }
    OrigAddValue(self, _cmd, value, field);
}

#pragma mark - App Store purchase / download NSURLSession hooks

typedef NSURLSessionDataTask *(*ISDataTaskIMP)(id, SEL, NSURLRequest *);
typedef NSURLSessionDownloadTask *(*ISDownloadTaskIMP)(id, SEL, NSURLRequest *);
typedef void (^ISDataCompletion)(NSData *, NSURLResponse *, NSError *);
typedef void (^ISDownloadCompletion)(NSURL *, NSURLResponse *, NSError *);
typedef NSURLSessionDataTask *(*ISDataTaskCompletionIMP)(id, SEL, NSURLRequest *, ISDataCompletion);
typedef NSURLSessionDownloadTask *(*ISDownloadTaskCompletionIMP)(id, SEL, NSURLRequest *, ISDownloadCompletion);

static ISDataTaskIMP OrigDataTask;
static ISDownloadTaskIMP OrigDownloadTask;
static ISDataTaskCompletionIMP OrigDataTaskCompletion;
static ISDownloadTaskCompletionIMP OrigDownloadTaskCompletion;

static NSURLSessionDataTask *ISHookDataTask(id self, SEL _cmd, NSURLRequest *request) {
    return OrigDataTask(self, _cmd, ISRewriteRequest(request));
}
static NSURLSessionDownloadTask *ISHookDownloadTask(id self, SEL _cmd, NSURLRequest *request) {
    return OrigDownloadTask(self, _cmd, ISRewriteRequest(request));
}
static NSURLSessionDataTask *ISHookDataTaskCompletion(id self, SEL _cmd,
                                                     NSURLRequest *request, ISDataCompletion handler) {
    return OrigDataTaskCompletion(self, _cmd, ISRewriteRequest(request), handler);
}
static NSURLSessionDownloadTask *ISHookDownloadTaskCompletion(id self, SEL _cmd,
                                                             NSURLRequest *request, ISDownloadCompletion handler) {
    return OrigDownloadTaskCompletion(self, _cmd, ISRewriteRequest(request), handler);
}

#pragma mark - installd MinimumOSVersion bypass (LowerInstall technique)

static NSString *(*OrigMinimumOSVersion)(id, SEL);

static NSString *ISHookMinimumOSVersion(id self, SEL _cmd) {
    if (ISProcessAllowed()) {
        ISConfig cfg = ISLoadConfig();
        static int logged = 0;
        if (!logged) { logged = 1; ISLog(@"MIBundle.minimumOSVersion -> %s", cfg.version); }
        return [NSString stringWithUTF8String:cfg.version];
    }
    return OrigMinimumOSVersion(self, _cmd);
}

static void ISInstallMinimumOSHook(void) {
    dlopen("/System/Library/PrivateFrameworks/InstalledContentLibrary.framework/InstalledContentLibrary",
           RTLD_LAZY | RTLD_LOCAL);
    Class bundle = NSClassFromString(@"MIBundle");
    if (!bundle) return;
    Method m = class_getInstanceMethod(bundle, @selector(minimumOSVersion));
    if (!m) return;
    OrigMinimumOSVersion = (void *)method_getImplementation(m);
    method_setImplementation(m, (IMP)ISHookMinimumOSVersion);
    ISLog(@"hooked -[MIBundle minimumOSVersion]");
}

#pragma mark - installd metadata hooks (LowerInstall selector set)

static BOOL ISReturnYes(id self, SEL _cmd, ...) {
    (void)self;
    (void)_cmd;
    return YES;
}

static void ISForceBOOL(Class cls, const char *selName) {
    if (!cls) return;
    SEL sel = sel_registerName(selName);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    const char *enc = method_getTypeEncoding(m);
    if (!enc || (enc[0] != 'B' && enc[0] != 'c' && enc[0] != 'C')) return;
    if (method_getImplementation(m) == (IMP)ISReturnYes) return;
    method_setImplementation(m, (IMP)ISReturnYes);
    ISLog(@"installd hook -[%s %s] -> YES", class_getName(cls), selName);
}

static void ISHookSupportedDevices(Class cls) {
    if (!cls) return;
    SEL sel = @selector(supportedDevices);
    Method m = class_getInstanceMethod(cls, sel);
    if (!m) return;
    NSArray *(*orig)(id, SEL) = (void *)method_getImplementation(m);
    if (!orig) return;
    method_setImplementation(m, imp_implementationWithBlock(^NSArray *(id self) {
        NSArray *base = orig(self, sel) ?: @[];
        char model[128] = {0};
        size_t len = sizeof(model) - 1;
        if (OrigSysctlByName && OrigSysctlByName("hw.model", model, &len, NULL, 0) == 0) {
            NSString *current = [NSString stringWithUTF8String:model];
            if (current.length && ![base containsObject:current]) {
                NSMutableArray *out = [base mutableCopy];
                [out addObject:current];
                return out;
            }
        }
        return base;
    }));
    ISLog(@"installd hook -[MIBundle supportedDevices]");
}

static void ISInstallInstalldMetadataHooks(void) {
    dlopen("/System/Library/PrivateFrameworks/InstalledContentLibrary.framework/InstalledContentLibrary",
           RTLD_LAZY | RTLD_LOCAL);
    dlopen("/System/Library/PrivateFrameworks/MobileInstallation.framework/MobileInstallation",
           RTLD_LAZY | RTLD_LOCAL);
    ISInstallMinimumOSHook();
    ISHookSupportedDevices(NSClassFromString(@"MIBundle"));
    static const struct { const char *cls; const char *sel; } kChecks[] = {
        {"MIDaemonConfiguration", "skipDeviceFamilyCheck"},
        {"MIDaemonConfiguration", "skipThinningCheck"},
        {"MIBundle", "isCompatibleWithDeviceFamily:"},
        {"MIBundle", "isApplicableToCurrentDeviceFamilyWithError:"},
        {"MIBundle", "isApplicableToCurrentOSVersionWithError:"},
        {"MIBundle", "isApplicableToOSVersion:error:"},
        {"MIBundle", "isApplicableToCurrentDeviceCapabilitiesWithError:"},
        {"MIBundle", "thinningMatchesCurrentDeviceWithError:"},
        {"MIBundle", "validateAppMetadataWithError:"},
        {"MIBundle", "validatePluginMetadataWithError:"},
        {"MIInstallableBundle", "_validateApplicationIdentifierForNewBundleSigningInfo:error:"},
        {"MIInstallableBundle", "_verifyBundleMetadataWithError:"},
        {"MIInstallableBundle", "_verifySubBundleMetadataWithError:"},
        {"MIInstallableBundle", "_isValidWatchKitApp:withVersion:installableSigningInfo:error:"},
        {"MIExecutableBundle", "hasOnlyAllowedWatchKitAppInfoPlistKeysForWatchKitVersion:error:"},
        {"MIPluginKitPluginBundle", "validateBundleMetadataWithError:"},
    };
    for (size_t i = 0; i < sizeof(kChecks) / sizeof(kChecks[0]); i++) {
        ISForceBOOL(NSClassFromString([NSString stringWithUTF8String:kChecks[i].cls]), kChecks[i].sel);
    }
}

#pragma mark - installd compatibility checks

typedef BOOL (*ISCompatErrIMP)(id, SEL, NSError **);
typedef BOOL (*ISCompatArgErrIMP)(id, SEL, id, NSError **);

static BOOL ISIsOSCompatSelector(NSString *name) {
    if (!([name hasPrefix:@"isApplicable"] || [name hasPrefix:@"isCompatible"])) return NO;
    NSString *lower = name.lowercaseString;
    return [lower containsString:@"osversion"] || [lower containsString:@"systemversion"] ||
           [lower containsString:@"minimumos"] || [lower containsString:@"platformversion"];
}

static NSString *ISShape(Method m) {
    const char *enc = method_getTypeEncoding(m);
    if (!enc) return @"";
    NSMutableString *out = [NSMutableString string];
    for (const char *p = enc; *p; p++) {
        if (*p < '0' || *p > '9') [out appendFormat:@"%c", *p];
    }
    return out;
}

static void ISHookInstallCompatibility(void) {
    uint32_t count = _dyld_image_count();
    for (uint32_t i = 0; i < count; i++) {
        const char *image = _dyld_get_image_name(i);
        if (!image) continue;
        if (i != 0 && !strstr(image, "/InstalledContentLibrary.framework/") &&
                      !strstr(image, "/MobileInstallation.framework/")) {
            continue;
        }
        unsigned classCount = 0;
        const char **names = objc_copyClassNamesForImage(image, &classCount);
        if (!names) continue;
        for (unsigned c = 0; c < classCount; c++) {
            Class cls = objc_getClass(names[c]);
            if (!cls) continue;
            unsigned methodCount = 0;
            Method *methods = class_copyMethodList(cls, &methodCount);
            for (unsigned j = 0; j < methodCount; j++) {
                SEL sel = method_getName(methods[j]);
                if (!ISIsOSCompatSelector(NSStringFromSelector(sel))) continue;
                NSString *shape = ISShape(methods[j]);
                BOOL oneArg = [shape isEqualToString:@"B@:^@"] || [shape isEqualToString:@"c@:^@"];
                BOOL twoArg = [shape isEqualToString:@"B@:@^@"] || [shape isEqualToString:@"c@:@^@"];
                if (!oneArg && !twoArg) continue;
                IMP orig = method_getImplementation(methods[j]);
                if (orig == (IMP)ISReturnYes) continue;
                if (oneArg) {
                    ISCompatErrIMP o = (ISCompatErrIMP)orig;
                    method_setImplementation(methods[j], imp_implementationWithBlock(^BOOL(id self, NSError **err) {
                        if (ISProcessAllowed()) {
                            if (err) *err = nil;
                            return YES;
                        }
                        return o(self, sel, err);
                    }));
                } else {
                    ISCompatArgErrIMP o = (ISCompatArgErrIMP)orig;
                    method_setImplementation(methods[j], imp_implementationWithBlock(^BOOL(id self, id arg, NSError **err) {
                        if (ISProcessAllowed()) {
                            if (err) *err = nil;
                            return YES;
                        }
                        return o(self, sel, arg, err);
                    }));
                }
            }
            free(methods);
        }
        free(names);
    }
}

#pragma mark - Constructor

static void ISInstallObjCHooks(void) {
    Class device = [UIDevice class];
    Method m = class_getInstanceMethod(device, @selector(systemVersion));
    if (m) {
        OrigSystemVersion = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookSystemVersion);
    }
    Class pi = [NSProcessInfo class];
    m = class_getInstanceMethod(pi, @selector(operatingSystemVersion));
    if (m) {
        OrigOSVersion = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookOSVersion);
    }
    m = class_getInstanceMethod(pi, @selector(operatingSystemVersionString));
    if (m) {
        OrigOSVersionString = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookOSVersionString);
    }
    m = class_getInstanceMethod(pi, @selector(isOperatingSystemAtLeastVersion:));
    if (m) {
        OrigAtLeastVersion = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookAtLeastVersion);
    }
    Class req = [NSMutableURLRequest class];
    m = class_getInstanceMethod(req, @selector(setValue:forHTTPHeaderField:));
    if (m) {
        OrigSetValue = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookSetValue);
    }
    m = class_getInstanceMethod(req, @selector(addValue:forHTTPHeaderField:));
    if (m) {
        OrigAddValue = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookAddValue);
    }
    Class conf = [NSURLSessionConfiguration class];
    m = class_getInstanceMethod(conf, @selector(setHTTPAdditionalHeaders:));
    if (m) {
        OrigAddHeaders = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookAddHeaders);
    }
    Class session = [NSURLSession class];
    m = class_getInstanceMethod(session, @selector(dataTaskWithRequest:));
    if (m) {
        OrigDataTask = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookDataTask);
    }
    m = class_getInstanceMethod(session, @selector(downloadTaskWithRequest:));
    if (m) {
        OrigDownloadTask = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookDownloadTask);
    }
    m = class_getInstanceMethod(session, @selector(dataTaskWithRequest:completionHandler:));
    if (m) {
        OrigDataTaskCompletion = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookDataTaskCompletion);
    }
    m = class_getInstanceMethod(session, @selector(downloadTaskWithRequest:completionHandler:));
    if (m) {
        OrigDownloadTaskCompletion = (void *)method_getImplementation(m);
        method_setImplementation(m, (IMP)ISHookDownloadTaskCompletion);
    }
}

static NSString *ISExecutableLogPath(void) {
    uint32_t size = 0;
    _NSGetExecutablePath(NULL, &size);
    char *buf = (char *)malloc(size + 1);
    if (!buf) return @"?";
    if (_NSGetExecutablePath(buf, &size) != 0) { free(buf); return @"?"; }
    NSString *p = [NSString stringWithUTF8String:buf];
    free(buf);
    return p ?: @"?";
}

__attribute__((constructor)) static void ISInit(void) {
    @autoreleasepool {
        CFBundleRef main = CFBundleGetMainBundle();
        CFStringRef bid = main ? CFBundleGetIdentifier(main) : NULL;
        BOOL active = ISProcessAllowed();
        ISMarkVersion();
        ISLog(@"v%s loaded bundle=%@ exe=%@ active=%d appstore=%d installd=%d whitelisted=%d", IS_VERSION,
              bid ? (__bridge NSString *)bid : @"(none)", ISExecutableLogPath(),
              active, ISAppStoreProcess(), ISInstallDaemon(),
              bid ? ISAppWhitelisted((__bridge NSString *)bid) : NO);
        // System processes, SpringBoard and disabled state: install ZERO hooks.
        if (!active) return;
        gAPIAllowed = ISThirdPartyAllowed();

        struct ISRebinding rebindings[] = {
            {"sysctlbyname", (void *)ISHookSysctlByName, (void **)&OrigSysctlByName},
            {"sysctl", (void *)ISHookSysctl, (void **)&OrigSysctl},
            {"CFHTTPMessageSetHeaderFieldValue", (void *)ISHookCFHTTPSetHeader, (void **)&OrigCFHTTPSetHeader},
            {"_availability_version_check", (void *)ISHookAvailabilityCheck, (void **)&OrigAvailabilityCheck},
            {"os_system_version_get_current_version", (void *)ISHookOSVersionGet, (void **)&OrigOSVersionGet},
        };
        ISRebindSymbols(rebindings, sizeof(rebindings) / sizeof(rebindings[0]));

        void *mg = dlopen("/System/Library/PrivateFrameworks/MobileGestalt.framework/MobileGestalt",
                          RTLD_LAZY | RTLD_LOCAL);
        if (mg) {
            void *sym = dlsym(mg, "MGCopyAnswer");
            if (sym) {
                struct ISRebinding mgRebind = {"MGCopyAnswer", (void *)ISHookMGCopyAnswer,
                                               (void **)&OrigMGCopyAnswer};
                ISRebindSymbols(&mgRebind, 1);
            }
        }
        ISInstallObjCHooks();
        if (ISInstallDaemon()) {
            ISInstallInstalldMetadataHooks();
            ISHookInstallCompatibility();
            ISLog(@"installd compatibility hooks installed");
        }
        ISLog(@"hooks installed (API availability + App Store purchase)");
    }
}
