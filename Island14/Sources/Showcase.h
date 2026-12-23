// SPDX-License-Identifier: MIT
//
// The Dynamic Island animations from the reference video, playable on the real
// island. Settings asks for one of them through IBDemoShow*; the sequence runs
// the whole video in order.
#import "Keys.h"
#import "ShowDraw.h"
#import <Foundation/Foundation.h>

typedef NS_ENUM(uint64_t, IBShow) {
    IBShowRing = IBDemoShowRing,
    IBShowSilent = IBDemoShowSilent,
    IBShowDND = IBDemoShowDND,
    IBShowVoiceMemo = IBDemoShowVoiceMemo,
    IBShowSaved = IBDemoShowSaved,
    IBShowSiri = IBDemoShowSiri,
    IBShowMusic = IBDemoShowMusic,
    IBShowTranslate = IBDemoShowTranslate,
    IBShowSequence = IBDemoShowSequence,
};

void IBHookShowcase(void);
void IBStartShowcase(void);
void IBPlayShow(IBShow show);
BOOL IBShowcaseRunning(void);
void IBReportShowcase(NSMutableString *report);

// Real iOS events that the recreation can take over (when kIBMirror is on).
void IBObserveElement(id controller);       // SBSystemApertureContainerView's element
void IBObserveRinger(BOOL muted);           // ringer / silent switch
void IBObserveSensor(BOOL visible, BOOL mic); // camera / mic indicator
void IBObserveSaved(void);                  // screen recording saved to Photos
