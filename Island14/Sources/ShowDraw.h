// SPDX-License-Identifier: MIT
//
// What the island holds at a moment of one of the reference video's scenes,
// and the shared drawing of its icons, text and waveforms.
#import <CoreGraphics/CoreGraphics.h>
#import <Foundation/Foundation.h>

@class UIColor;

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
    IBShowContentMusicCompact,      // compact: small album art
    IBShowContentTranslateListening,// "English Listening" / "Vietnamese Đang nghe"
    IBShowContentTranslateSwapped,  // "Vietnamese Listening" / "English Đang nghe"
    IBShowContentTranslateText,     // translated text + play/pause
};

// Draws one scene's content inside rect (the island's black shape, in points).
// scale is the island's width / IBStockWidth, so Settings' smaller preview can
// use the very same drawing. time drives the waveforms and the play/pause icon.
void IBShowDrawContent(CGContextRef context, CGRect rect, IBShowContent content, CFTimeInterval time, CGFloat scale);

// The dot inside a split companion circle, the small orange mic dot, and the
// Do Not Disturb card that slides down with the island.
typedef NS_ENUM(NSInteger, IBShowCompanion) {
    IBShowCompanionNone = 0,
    IBShowCompanionRed,
    IBShowCompanionGreen,
    IBShowCompanionBlue,
    IBShowCompanionWhite,
};

void IBShowDrawShape(CGContextRef context, CGRect pill, CGRect companion,
                     IBShowCompanion companionKind, BOOL hasCompanion,
                     BOOL dndBanner, CGFloat scale, UIColor *fill);

void IBShowDrawOrange(CGContextRef context, CGPoint point, CGFloat scale);
