// SPDX-License-Identifier: MIT
//
// What the island holds at a moment of one of the reference video's scenes,
// and the shared drawing of its icons, text and waveforms.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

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
// scale is the island's width / IBStockWidth, so Settings' smaller preview can
// use the very same drawing. time drives the waveforms and the play/pause icon.
void IBShowDrawContent(CGContextRef context, CGRect rect, IBShowContent content, CFTimeInterval time, CGFloat scale);
