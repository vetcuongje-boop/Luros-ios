// SPDX-License-Identifier: MIT
//
// Between Tweak.m, the island's effects, and what SpringBoard adds to them:
// Extras.m for what Settings changes about the island, Overlay.m for what the
// tweak draws itself.
#import <UIKit/UIKit.h>
#import <os/log.h>

// Tweak.m
os_log_t IBLog(void);
BOOL IBIslandHasContent(void);  // an activity or alert shows
CGRect IBIslandShownRect(void); // the closed island on screen
void IBHook(Class cls, SEL selector, IMP replacement, IMP *original);
NSArray<UIView *> *IBIslandContainers(void);
CGFloat IBIslandBareWidth(void);
BOOL IBIslandPressed(void);
void IBUpdateIslandSoon(void);
void IBRepublish(void); // tells the status bars again

// Extras.m
void IBStartExtras(void); // before the island's hooks
BOOL IBNewFeaturesOff(void);
BOOL IBSettingBool(NSString *key);
CGFloat IBSettingNumber(NSString *key);
UIColor *IBIslandColor(void); // nil for iOS's black
CGPoint IBIslandShift(void);  // how far the island is moved
CGFloat IBApertureLevel(void); // the island window's
CGFloat IBWidthScale(void);
CATransform3D IBBaseTransform(CALayer *layer); // of the island's window
BOOL IBIslandIsHidden(void);
BOOL IBIsLandscape(void);
UIWindowScene *IBIslandScene(void);
void IBContainerAppeared(UIView *container); // after each of its layouts
void IBCheckHidden(void);
void IBReportExtras(NSMutableString *report);

// Overlay.m
void IBHookOverlays(void); // while SpringBoard starts
void IBStartOverlays(void);
void IBUpdateOverlays(void);
void IBOverlaysFollowIsland(void);
// What it covers on screen, or CGRectNull: *level is 1 for a compact island, 2
// for an open one, and *split set for a circle beside it.
CGRect IBOverlayRect(NSInteger *level, BOOL *split);
BOOL IBDotNeedsIsland(void);           // only iOS shows the mic or camera dot now
void IBReportOverlays(NSMutableString *report);

// Hooks cls's method if its return and argument types begin as types says, such
// as "v:B" for a void method taking a BOOL, and notes in the report whether it
// did. "*" is any return type, and "q" any integer.
BOOL IBTryHook(const char *className, const char *selectorName, const char *types, IMP replacement, IMP *original);
