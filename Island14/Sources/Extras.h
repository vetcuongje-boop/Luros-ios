// SPDX-License-Identifier: MIT
//
// Between Tweak.m, the island's effects, and what SpringBoard adds to them:
// Extras.m for what Settings changes about the island, Rainbow.m for its ring
// and the demo, Dot.m for the camera and mic dot.
#import "Keys.h"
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
void IBPublishShowcase(uint64_t state); // status bar state while a video scene plays
BOOL IBShowcaseRunning(void); // the video scenes are drawing their own island

// Extras.m
void IBStartExtras(void); // before the island's hooks
BOOL IBNewFeaturesOff(void);
void IBKeepGestures(void); // an iPhone 8 on iPhone X's gestures stays so
// Whether anything is moved or repainted, so iOS's fixed black cover over the
// sensors has to go.
BOOL IBCustomized(void);
BOOL IBShows(UIView *view); // view and all it is in
id IBSetting(NSString *key);
BOOL IBSettingBool(NSString *key);
CGFloat IBSettingNumber(NSString *key);
UIColor *IBIslandColor(void); // nil for iOS's black
CGFloat IBIslandOpacity(void); // of that
CGPoint IBIslandShift(void);  // how far the island is moved
CGFloat IBApertureLevel(void); // the island window's
CGFloat IBStatusBarLevel(void); // the window status bar icons draw in
void IBSetHiddenIsland(BOOL hidden); // mask or reveal iOS's own island
CGFloat IBWidthScale(void);
CGFloat IBIslandScale(void);
CATransform3D IBBaseTransform(CALayer *layer); // of the island's window
BOOL IBIslandIsHidden(void);
BOOL IBIsLandscape(void);
UIWindowScene *IBIslandScene(void);
UIWindow *IBIslandWindow(void); // iOS's, once it shows one of its shapes or covers
UIView *IBIslandCurtain(void);  // iOS's cover that draws the empty island in it
CGFloat IBIslandRadius(UIView *container, BOOL live); // as drawn now if live
UIView *IBIslandBody(UIView *container); // what draws its black, or itself
CGRect IBIslandBodyRect(UIView *container); // and where, in its coordinates
UIView *IBIslandContent(UIView *container);  // what holds what it shows, if found
void IBContainerAppeared(UIView *container); // after each of its layouts
void IBCheckHidden(void);
void IBReportExtras(NSMutableString *report);

// Rainbow.m
void IBRainbowRefresh(void); // the rings of its shapes, inside iOS's animations
void IBRainbowDraw(void);    // and the empty island's, as it is now
void IBRainbowSoon(void); // and as it moves
void IBRunDemo(void);     // what Settings' demo button asks for
BOOL IBDemoRunning(void);

// Demo.m
void IBHookDemo(void); // while SpringBoard starts
void IBShowDemo(IBDemo demo);
void IBReportDemo(NSMutableString *report);

// Dot.m
void IBHookDot(void); // while SpringBoard starts
void IBStartDot(void);
void IBUpdateDot(void);
BOOL IBDotNeedsIsland(void); // only iOS shows the mic or camera dot now
void IBReportDot(NSMutableString *report);

// Whether cls has selector with return and argument types beginning as types
// says, such as "v:B" for a void method taking a BOOL. "*" is any return type,
// and "q" any integer.
BOOL IBMethodFits(Class cls, SEL selector, const char *types);
// Hooks cls's method if it fits types so, and notes in the report whether it
// did.
BOOL IBTryHook(const char *className, const char *selectorName, const char *types, IMP replacement, IMP *original);
