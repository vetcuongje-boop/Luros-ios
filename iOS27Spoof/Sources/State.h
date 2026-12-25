// Shared state for the iOS27Spoof tweak and its Settings pane.
#import <Foundation/Foundation.h>

extern NSString *const ISReloadNotification;

typedef struct {
    BOOL enabled;
    BOOL excludeSystem;
    BOOL thirdParty;
    char version[32];
    char kernel[32];
    char build[32];
} ISConfig;

ISConfig ISLoadConfig(void);
void ISSaveConfig(BOOL enabled, BOOL excludeSystem, BOOL thirdParty, NSString *version,
                  NSString *kernel, NSString *build);
BOOL ISProcessAllowed(void);
BOOL ISThirdPartyAllowed(void);
BOOL ISAppStoreProcess(void);
BOOL ISInstallDaemon(void);
BOOL ISAppWhitelisted(NSString *bundleID);
void ISSetAppWhitelisted(NSString *bundleID, BOOL on);
NSArray<NSString *> *ISWhitelistedApps(void);
void ISLog(NSString *fmt, ...);
NSString *ISReadLog(void);
void ISClearLog(void);
NSString *ISRunningVersion(void);
void ISMarkVersion(void);
