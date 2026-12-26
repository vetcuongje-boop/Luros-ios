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
void IBDemoSwell(void); // presses and pulls the closed island, for the demo

// Extras.m
void IBStartExtras(void); // before the island's hooks
BOOL IBNewFeaturesOff(void);
id IBSetting(NSString *key);
BOOL IBSettingBool(NSString *key);
CGFloat IBSettingNumber(NSString *key);
UIColor *IBIslandColor(void); // nil for iOS's black
CGFloat IBIslandOpacity(void); // of that
BOOL IBCustomized(void);           // anything moved or repainted
CGPoint IBIslandShift(void);  // how far the island is moved
CGFloat IBApertureLevel(void); // the island window's
CGFloat IBWidthScale(void);
CGFloat IBIslandScale(void);
CATransform3D IBBaseTransform(CALayer *layer); // of the island's window
BOOL IBIslandIsHidden(void);
BOOL IBIsLandscape(void);
UIWindowScene *IBIslandScene(void);
void IBContainerAppeared(UIView *container); // after each of its layouts
void IBCheckHidden(void);
BOOL IBShows(UIView *view); // view and all it is in
UIWindow *IBIslandWindow(void); // iOS's, once it shows one of its shapes or covers
UIView *IBIslandCurtain(void);  // iOS's cover that draws the empty island in it
UIView *IBIslandBody(UIView *container);     // what draws its black, or itself
CGRect IBIslandBodyRect(UIView *container);  // and where, in its coordinates
CGFloat IBIslandRadius(UIView *container, BOOL live); // as drawn now if live

// Rainbow.m
void IBRainbowRefresh(void); // the rings of its shapes, inside iOS's animations
void IBRainbowDraw(void);    // and the empty island's, as it is now
void IBRainbowSoon(void);    // and as it moves
void IBRunDemo(void);        // what Settings' demo button asks for
BOOL IBDemoRunning(void);
void IBReportExtras(NSMutableString *report);
void IBReportRainbow(NSMutableString *report);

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

// StatusBar27.m
void IBHookStatusBar27(void); // in every process, next to the status bar's
void IBReportStatusBar27(NSMutableString *report);

// Hooks cls's method if its return and argument types begin as types says, such
// as "v:B" for a void method taking a BOOL, and notes in the report whether it
// did. "*" is any return type, and "q" any integer.
BOOL IBTryHook(const char *className, const char *selectorName, const char *types, IMP replacement, IMP *original);
