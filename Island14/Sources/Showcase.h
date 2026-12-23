// SPDX-License-Identifier: MIT
//
// The Dynamic Island animations from the reference video, drawn on the real
// island (and in Settings' preview) with the same icons, colors, geometry and
// blur-to-sharp timing. Settings asks for one of them through IBDemoShow*; the
// sequence runs the whole video in order.
#import "Keys.h"
#import <CoreGraphics/CoreGraphics.h>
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

// What the island holds at a moment of a scene.
typedef NS_ENUM(NSInteger, IBShowContent) {
    IBShowContentNone,              // empty black pill, while the content blurs away
    IBShowContentIdleDot,           // bare pill with the red camera dot
    IBShowContentRing,              // white bell + "Ring"
    IBShowContentSilent,            // red muted bell + "Silent"
    IBShowContentDND,               // grey moon + bullet list
    IBShowContentVoiceMemo,         // wide: red waveform, timer, stop button
    IBShowContentMemoCompact,       // compact: red waveform
    IBShowContentSavedWide,         // wide: white waveform + circled check
    IBShowContentSavedCompact,      // compact: circled check
    IBShowContentSiri,              // wide: blue swirl, "Listening...", bars, X
    IBShowContentSiriCompact,       // compact: blue swirl
    IBShowContentMusic,             // wide: album art, "bye", "Atiare"
    IBShowContentTranslateListening,// "English Listening" / "Vietnamese Đang nghe"
    IBShowContentTranslateSwapped,  // "Vietnamese Listening" / "English Đang nghe"
    IBShowContentTranslateText,     // translated text + play/pause
};

// Draws one scene's content inside rect (the island's black shape, in points).
// scale is rect.size.height / IBStockHeight, so Settings' smaller preview can
// use the very same drawing. time drives the waveforms and the play/pause icon.
void IBShowDrawContent(CGContextRef context, CGRect rect, IBShowContent content, CFTimeInterval time, CGFloat scale);

void IBHookShowcase(void);
void IBStartShowcase(void);
void IBPlayShow(IBShow show);
BOOL IBShowcaseRunning(void);
void IBReportShowcase(NSMutableString *report);
