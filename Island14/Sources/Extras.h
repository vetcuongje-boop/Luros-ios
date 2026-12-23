// SPDX-License-Identifier: MIT
//
// Between Tweak.m, the island's effects, and what SpringBoard adds to them:
// Extras.m for what Settings changes about the island, Rainbow.m for its ring
// and the demo, Dot.m for the camera and mic dot.
#import <UIKit/UIKit.h>
#import <os/log.h>

// Tweak.m
os_log_t IBLog(void);
BOOL IBIslandHasContent(void); // an activity or alert shows, by its size
void IBHook(Class cls, SEL selector, IMP replacement, IMP *original);
NSArray<UIView *> *IBIslandContainers(void);
CGFloat IBIslandBareWidth(void);
BOOL IBIslandPressed(void);
void IBUpdateIslandSoon(void);
void IBRepublish(void); // tells the status bars again
void IBDemoSwell(void); // presses and pulls the closed island, for the demo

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
UIWindow *IBIslandWindow(void); // iOS's, once it shows one of its shapes or covers
UIView *IBIslandCurtain(void);  // iOS's cover that draws the empty island in it
CGFloat IBIslandRadius(UIView *container);
void IBContainerAppeared(UIView *container); // after each of its layouts
void IBCheckHidden(void);
void IBReportExtras(NSMutableString *report);

// Rainbow.m
void IBRainbowDraw(void); // the ring, about the island as it is now
void IBRainbowSoon(void); // and as it moves
void IBRunDemo(void);     // what Settings' demo button asks for
BOOL IBDemoRunning(void);

// Dot.m
void IBHookDot(void); // while SpringBoard starts
void IBStartDot(void);
void IBUpdateDot(void);
BOOL IBDotNeedsIsland(void); // only iOS shows the mic or camera dot now
void IBReportDot(NSMutableString *report);

// Hooks cls's method if its return and argument types begin as types says, such
// as "v:B" for a void method taking a BOOL, and notes in the report whether it
// did. "*" is any return type, and "q" any integer.
BOOL IBTryHook(const char *className, const char *selectorName, const char *types, IMP replacement, IMP *original);
