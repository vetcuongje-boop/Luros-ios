// SPDX-License-Identifier: MIT
//
// Recreates the Dynamic Island animations of the reference video on the real
// island: ring / silent / Do Not Disturb, voice memo recording and save, Siri
// "Listening...", music, and live translation, with the same icons, colors,
// blurred crossfades, split companion circle and status bar dodging.
//
// A transparent window just above the island's draws the island's black shape
// and the scene's content, and publishes the island's level and edges through
// Island14's own state notification so every status bar dodges it as it morphs.
// Settings' preview calls IBShowDrawContent with the same drawing code.
#import "Extras.h"
#import "Keys.h"
#import "Showcase.h"
#import <QuartzCore/QuartzCore.h>
#import <math.h>
#import <objc/message.h>
#import <objc/runtime.h>

#pragma mark - Colors and small drawing helpers

static UIColor *IBShowRGB(CGFloat r, CGFloat g, CGFloat b) {
    return [UIColor colorWithRed:r / 255.0 green:g / 255.0 blue:b / 255.0 alpha:1];
}

static UIColor *IBShowWhite(void) { return UIColor.whiteColor; }
static UIColor *IBShowRed(void) { return IBShowRGB(255, 69, 58); }
static UIColor *IBShowDim(void) { return IBShowRGB(72, 72, 76); }
static UIColor *IBShowSecondary(void) { return IBShowRGB(174, 176, 184); }
static UIColor *IBShowTeal(void) { return IBShowRGB(94, 234, 212); }
static UIColor *IBShowGreen(void) { return IBShowRGB(48, 209, 88); }
static UIColor *IBShowOrange(void) { return IBShowRGB(255, 159, 10); }

static void IBShowFillRound(CGContextRef context, CGRect rect, CGFloat radius, UIColor *color) {
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius];
    CGContextSaveGState(context);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextAddPath(context, path.CGPath);
    CGContextFillPath(context);
    CGContextRestoreGState(context);
}

static void IBShowStrokeRound(CGContextRef context, CGRect rect, CGFloat radius, UIColor *color, CGFloat width) {
    UIBezierPath *path = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:radius];
    CGContextSaveGState(context);
    CGContextSetStrokeColorWithColor(context, color.CGColor);
    CGContextSetLineWidth(context, width);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextAddPath(context, path.CGPath);
    CGContextStrokePath(context);
    CGContextRestoreGState(context);
}

// Draws a system symbol fitted inside rect, with a simple vector fallback.
static void IBShowSymbol(NSString *name, UIColor *color, CGRect rect) {
    CGFloat pointSize = rect.size.height * 0.9;
    UIImageSymbolConfiguration *config =
        [UIImageSymbolConfiguration configurationWithPointSize:pointSize weight:UIImageSymbolWeightSemibold];
    UIImage *image = [[UIImage systemImageNamed:name withConfiguration:config]
        imageWithTintColor:color renderingMode:UIImageRenderingModeAlwaysOriginal];
    if (image != nil) {
        CGSize fit = image.size;
        CGFloat factor = MIN(rect.size.width / MAX(fit.width, 1), rect.size.height / MAX(fit.height, 1));
        fit = CGSizeMake(fit.width * factor, fit.height * factor);
        [image drawInRect:CGRectMake(CGRectGetMidX(rect) - fit.width / 2, CGRectGetMidY(rect) - fit.height / 2,
                                     fit.width, fit.height)];
        return;
    }
    // Fallback for a symbol missing on an older iOS: a filled circle or dash.
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context != NULL) {
        CGContextSetFillColorWithColor(context, color.CGColor);
        CGContextFillEllipseInRect(context, CGRectInset(rect, rect.size.width * 0.15, rect.size.height * 0.15));
    }
}

static void IBShowText(NSString *text, UIColor *color, CGFloat size, UIFontWeight weight,
                       CGFloat x, CGFloat midY, BOOL rightAligned) {
    UIFont *font = [UIFont systemFontOfSize:size weight:weight];
    NSDictionary *attributes = @{NSFontAttributeName : font, NSForegroundColorAttributeName : color};
    CGSize measured = [text sizeWithAttributes:attributes];
    CGFloat originX = rightAligned ? x - measured.width : x;
    [text drawAtPoint:CGPointMake(originX, midY - measured.height / 2) withAttributes:attributes];
}

// The small bell and muted bell: drawn as vectors so Ring / Silent match the
// video even if a symbol's weight differs between iOS versions.
static void IBShowBell(CGContextRef context, CGRect rect, BOOL muted, UIColor *color) {
    CGContextSaveGState(context);
    CGContextSetFillColorWithColor(context, color.CGColor);
    CGContextSetStrokeColorWithColor(context, color.CGColor);
    CGContextSetLineWidth(context, MAX(1, rect.size.width * 0.09));
    CGContextSetLineCap(context, kCGLineCapRound);

    // Dome and flared lip.
    CGFloat w = rect.size.width, h = rect.size.height;
    CGFloat cx = CGRectGetMidX(rect), top = CGRectGetMinY(rect), bottom = CGRectGetMaxY(rect);
    CGFloat lipY = bottom - h * 0.20;
    UIBezierPath *bell = [UIBezierPath bezierPath];
    [bell moveToPoint:CGPointMake(cx, top)];
    [bell addCurveToPoint:CGPointMake(cx + w * 0.36, top + h * 0.30)
            controlPoint1:CGPointMake(cx + w * 0.28, top)
            controlPoint2:CGPointMake(cx + w * 0.36, top + h * 0.10)];
    [bell addLineToPoint:CGPointMake(cx + w * 0.40, lipY)];
    [bell addLineToPoint:CGPointMake(cx - w * 0.40, lipY)];
    [bell addLineToPoint:CGPointMake(cx - w * 0.36, top + h * 0.30)];
    [bell addCurveToPoint:CGPointMake(cx, top)
            controlPoint1:CGPointMake(cx - w * 0.36, top + h * 0.10)
            controlPoint2:CGPointMake(cx - w * 0.28, top)];
    [bell closePath];
    CGContextAddPath(context, bell.CGPath);
    CGContextFillPath(context);

    CGContextAddEllipseInRect(context, CGRectMake(cx - w * 0.46, lipY - h * 0.045, w * 0.92, h * 0.09));
    CGContextFillPath(context);
    CGContextAddEllipseInRect(context, CGRectMake(cx - w * 0.13, bottom - h * 0.16, w * 0.26, h * 0.16));
    CGContextFillPath(context);

    if (muted) {
        // Slash, masked by a black outline as iOS draws it.
        CGPoint from = CGPointMake(rect.origin.x - w * 0.06, bottom + h * 0.06);
        CGPoint to = CGPointMake(CGRectGetMaxX(rect) + w * 0.06, top - h * 0.06);
        CGContextSetLineWidth(context, MAX(2, w * 0.18));
        CGContextSetStrokeColorWithColor(context, UIColor.blackColor.CGColor);
        CGContextMoveToPoint(context, from.x, from.y);
        CGContextAddLineToPoint(context, to.x, to.y);
        CGContextStrokePath(context);
        CGContextSetLineWidth(context, MAX(1.5, w * 0.10));
        CGContextSetStrokeColorWithColor(context, color.CGColor);
        CGContextMoveToPoint(context, from.x, from.y);
        CGContextAddLineToPoint(context, to.x, to.y);
        CGContextStrokePath(context);
    }
    CGContextRestoreGState(context);
}

// The blue Siri swirl: a blue-to-cyan disc with three white ribbons.
static void IBShowSiriIcon(CGContextRef context, CGRect rect) {
    CGContextSaveGState(context);
    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat colors[] = {0.00, 0.78, 1.00, 1, 0.11, 0.45, 1.00, 1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, colors, NULL, 2);
    CGContextAddEllipseInRect(context, rect);
    CGContextClip(context);
    CGContextDrawLinearGradient(context, gradient,
                                CGPointMake(CGRectGetMinX(rect), CGRectGetMinY(rect)),
                                CGPointMake(CGRectGetMaxX(rect), CGRectGetMaxY(rect)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);

    CGFloat cx = CGRectGetMidX(rect), cy = CGRectGetMidY(rect);
    CGFloat r = rect.size.width / 2;
    CGContextSetStrokeColorWithColor(context, UIColor.whiteColor.CGColor);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineWidth(context, r * 0.20);
    for (int i = 0; i < 2; i++) {
        CGFloat flip = i == 0 ? 1 : -1;
        CGAffineTransform t = CGAffineTransformMakeTranslation(cx, cy);
        t = CGAffineTransformScale(t, flip, flip);
        CGContextSaveGState(context);
        CGContextConcatCTM(context, t);
        CGContextBeginPath(context);
        CGContextMoveToPoint(context, -r * 0.52, -r * 0.18);
        CGContextAddCurveToPoint(context, -r * 0.10, -r * 0.72, r * 0.50, -r * 0.52, r * 0.44, -r * 0.04);
        CGContextAddCurveToPoint(context, r * 0.40, r * 0.24, r * 0.02, r * 0.30, -r * 0.12, r * 0.12);
        CGContextStrokePath(context);
        CGContextRestoreGState(context);
    }
    CGContextRestoreGState(context);
}

// The album art in the video: a dark night street with bokeh lights.
static void IBShowAlbumArt(CGRect rect, CGFloat scale) {
    CGContextRef context = UIGraphicsGetCurrentContext();
    CGContextSaveGState(context);
    UIBezierPath *clip = [UIBezierPath bezierPathWithRoundedRect:rect cornerRadius:9 * scale];
    CGContextAddPath(context, clip.CGPath);
    CGContextClip(context);

    CGColorSpaceRef space = CGColorSpaceCreateDeviceRGB();
    CGFloat stops[] = {0, 0.14, 0.24, 0.85, 0.38, 0.22, 0.58, 1};
    CGFloat locations[] = {0, 1};
    CGGradientRef gradient = CGGradientCreateWithColorComponents(space, stops, locations, 2);
    CGContextDrawLinearGradient(context, gradient,
                                CGPointMake(CGRectGetMinX(rect), CGRectGetMinY(rect)),
                                CGPointMake(CGRectGetMaxX(rect), CGRectGetMaxY(rect)), 0);
    CGGradientRelease(gradient);
    CGColorSpaceRelease(space);

    static const struct { CGFloat x, y, r; } lights[] = {
        {0.22, 0.72, 5}, {0.45, 0.65, 3}, {0.70, 0.76, 6}, {0.82, 0.58, 3},
        {0.32, 0.84, 4}, {0.62, 0.88, 3}, {0.18, 0.50, 2},
    };
    for (size_t i = 0; i < sizeof(lights) / sizeof(lights[0]); i++) {
        UIColor *light = i % 3 == 0 ? IBShowRGB(255, 210, 180)
                       : i % 3 == 1 ? IBShowRGB(190, 150, 255)
                                    : IBShowRGB(120, 200, 255);
        CGFloat cx = rect.origin.x + lights[i].x * rect.size.width;
        CGFloat cy = rect.origin.y + lights[i].y * rect.size.height;
        CGFloat r = lights[i].r * scale;
        CGContextSetFillColorWithColor(context, [light colorWithAlphaComponent:0.7].CGColor);
        CGContextFillEllipseInRect(context, CGRectMake(cx - r, cy - r, 2 * r, 2 * r));
    }
    [[UIColor colorWithWhite:0.12 alpha:0.85] setFill];
    CGRect street = CGRectMake(rect.origin.x, CGRectGetMidY(rect) + 8 * scale, rect.size.width,
                               rect.size.height / 2);
    CGContextAddRect(context, street);
    CGContextFillPath(context);
    CGContextRestoreGState(context);
}

// A row of rounded waveform bars: active bars pulse, inactive ones stay dim.
static void IBShowWave(CGContextRef context, CGFloat x, CGFloat midY, int count,
                       CGFloat spacing, CGFloat width, CGFloat maxHeight,
                       int active, UIColor *activeColor, UIColor *idleColor, CFTimeInterval time) {
    for (int i = 0; i < count; i++) {
        CGFloat phase = (CGFloat)i * 0.72 + time * 8.5;
        CGFloat energy = 0.35 + 0.65 * fabs(sin(phase) * cos(phase * 0.43 + 1.1));
        CGFloat height = i < active ? MAX(width, maxHeight * energy) : width;
        UIColor *color = i < active ? activeColor : idleColor;
        CGFloat barX = x + (CGFloat)i * spacing - width / 2;
        IBShowFillRound(context, CGRectMake(barX, midY - height / 2, width, height), width / 2, color);
    }
}

static void IBShowCheckCircle(CGContextRef context, CGRect rect, CGFloat lineWidth, UIColor *color) {
    CGContextSaveGState(context);
    CGContextSetStrokeColorWithColor(context, color.CGColor);
    CGContextSetLineWidth(context, lineWidth);
    CGContextSetLineCap(context, kCGLineCapRound);
    CGContextSetLineJoin(context, kCGLineJoinRound);
    CGContextAddEllipseInRect(context, rect);
    CGContextStrokePath(context);
    CGContextBeginPath(context);
    CGContextMoveToPoint(context, CGRectGetMinX(rect) + rect.size.width * 0.28,
                         CGRectGetMidY(rect) + rect.size.height * 0.02);
    CGContextAddLineToPoint(context, CGRectGetMinX(rect) + rect.size.width * 0.44,
                            CGRectGetMidY(rect) + rect.size.height * 0.18);
    CGContextAddLineToPoint(context, CGRectGetMinX(rect) + rect.size.width * 0.74,
                            CGRectGetMidY(rect) - rect.size.height * 0.20);
    CGContextStrokePath(context);
    CGContextRestoreGState(context);
}

static void IBShowOrangeDot(CGContextRef context, CGFloat x, CGFloat y, CGFloat scale) {
    CGFloat r = 4.2 * scale;
    IBShowFillRound(context, CGRectMake(x - r - 2 * scale, y - r - 2 * scale,
                                        2 * (r + 2 * scale), 2 * (r + 2 * scale)),
                    r + 2 * scale, UIColor.blackColor);
    IBShowFillRound(context, CGRectMake(x - r, y - r, 2 * r, 2 * r), r, IBShowOrange());
}

#pragma mark - The scene's content

void IBShowDrawContent(CGContextRef context, CGRect rect, IBShowContent content, CFTimeInterval time, CGFloat scale) {
    if (context == NULL || content == IBShowContentNone) {
        return;
    }
    CGFloat W = CGRectGetWidth(rect), H = CGRectGetHeight(rect);
    CGFloat left = CGRectGetMinX(rect), right = CGRectGetMaxX(rect);
    CGFloat top = CGRectGetMinY(rect), bottom = CGRectGetMaxY(rect);
    CGFloat midY = CGRectGetMidY(rect), midX = CGRectGetMidX(rect);

    switch (content) {
        case IBShowContentIdleDot: {
            CGFloat r = 4.4 * scale;
            CGFloat x = left + MIN(22 * scale, W * 0.16);
            IBShowFillRound(context, CGRectMake(x - r, midY - r, 2 * r, 2 * r), r, IBShowRed());
            break;
        }
        case IBShowContentRing:
        case IBShowContentSilent: {
            BOOL silent = content == IBShowContentSilent;
            UIColor *color = silent ? IBShowRed() : IBShowWhite();
            CGFloat icon = 22 * scale;
            IBShowBell(context, CGRectMake(left + 28 * scale, midY - icon / 2, icon, icon), silent, color);
            IBShowText(silent ? @"Silent" : @"Ring", color, 16 * scale, UIFontWeightSemibold,
                       right - 24 * scale, midY, YES);
            break;
        }
        case IBShowContentDND: {
            CGFloat icon = 22 * scale;
            IBShowSymbol(@"moon.fill", IBShowRGB(142, 142, 147),
                         CGRectMake(left + 28 * scale, midY - icon / 2, icon, icon));
            IBShowSymbol(@"list.bullet", IBShowWhite(),
                         CGRectMake(right - 28 * scale - icon, midY - icon / 2, icon, icon));
            break;
        }
        case IBShowContentVoiceMemo: {
            // The tiny dots along the top of the wide recording pill.
            int dots = 22;
            CGFloat spacing = 9 * scale;
            CGFloat start = left + 20 * scale;
            CFTimeInterval elapsed = time * 0.7;
            int active = MIN(dots, 10 + (int)(elapsed * 3) % 13);
            for (int i = 0; i < dots; i++) {
                CGFloat r = 2.1 * scale;
                UIColor *color = i < active ? IBShowRed() : IBShowDim();
                IBShowFillRound(context, CGRectMake(start + i * spacing - r, top + 16 * scale - r,
                                                    2 * r, 2 * r), r, color);
            }
            // The red waveform along the lower left.
            CGFloat dotH = 4.2 * scale;
            CGFloat waveY = bottom - 38 * scale;
            IBShowWave(context, start + 4 * scale, waveY, dots, spacing, dotH,
                       26 * scale, active, IBShowRed(), IBShowDim(), time);
            // Timer and the white ring around the red stop square.
            CGFloat ring = 38 * scale;
            CGRect stopRing = CGRectMake(right - 26 * scale - ring, midY - ring / 2, ring, ring);
            IBShowStrokeRound(context, stopRing, ring / 2, IBShowWhite(), 2.7 * scale);
            CGFloat square = 18 * scale;
            IBShowFillRound(context, CGRectMake(CGRectGetMidX(stopRing) - square / 2,
                                                CGRectGetMidY(stopRing) - square / 2,
                                                square, square), 5 * scale, IBShowRed());
            int seconds = (int)fmod(MAX(0, time), 60);
            NSString *timer = [NSString stringWithFormat:@"0:%02d", seconds];
            IBShowText(timer, IBShowRed(), 19 * scale, UIFontWeightSemibold,
                       CGRectGetMinX(stopRing) - 16 * scale, midY, YES);
            IBShowOrangeDot(context, midX, top + 34 * scale, scale);
            break;
        }
        case IBShowContentMemoCompact: {
            IBShowWave(context, left + 26 * scale, midY, 10, 7.5 * scale, 3.2 * scale,
                       18 * scale, 10, IBShowRed(), IBShowDim(), time);
            break;
        }
        case IBShowContentSavedWide: {
            IBShowWave(context, left + 30 * scale, midY, 14, 7.5 * scale, 3.5 * scale,
                       26 * scale, 14, IBShowWhite(), IBShowDim(), time);
            CGFloat ring = 32 * scale;
            IBShowCheckCircle(context, CGRectMake(right - 26 * scale - ring, midY - ring / 2, ring, ring),
                              2.5 * scale, IBShowWhite());
            break;
        }
        case IBShowContentSavedCompact: {
            CGFloat ring = 24 * scale;
            IBShowCheckCircle(context, CGRectMake(left + 24 * scale, midY - ring / 2, ring, ring),
                              2.2 * scale, IBShowWhite());
            break;
        }
        case IBShowContentSiri: {
            CGFloat icon = 44 * scale;
            IBShowSiriIcon(context, CGRectMake(left + 18 * scale, midY - icon / 2, icon, icon));
            CGFloat x = left + 18 * scale + icon + 16 * scale;
            IBShowText(@"Listening...", IBShowWhite(), 16 * scale, UIFontWeightSemibold, x, midY, NO);
            IBShowWave(context, right - 92 * scale, midY, 5, 7.5 * scale, 4 * scale,
                       22 * scale, 5, IBShowRGB(41, 151, 255), IBShowRGB(41, 151, 255), time);
            CGFloat close = 42 * scale;
            CGRect closeRect = CGRectMake(right - 18 * scale - close, midY - close / 2, close, close);
            IBShowFillRound(context, closeRect, close / 2, IBShowRGB(30, 46, 76));
            CGFloat arm = close * 0.22;
            CGContextSaveGState(context);
            CGContextSetStrokeColorWithColor(context, IBShowRGB(100, 181, 255).CGColor);
            CGContextSetLineWidth(context, 3 * scale);
            CGContextSetLineCap(context, kCGLineCapRound);
            CGContextMoveToPoint(context, CGRectGetMidX(closeRect) - arm, CGRectGetMidY(closeRect) - arm);
            CGContextAddLineToPoint(context, CGRectGetMidX(closeRect) + arm, CGRectGetMidY(closeRect) + arm);
            CGContextMoveToPoint(context, CGRectGetMidX(closeRect) + arm, CGRectGetMidY(closeRect) - arm);
            CGContextAddLineToPoint(context, CGRectGetMidX(closeRect) - arm, CGRectGetMidY(closeRect) + arm);
            CGContextStrokePath(context);
            CGContextRestoreGState(context);
            IBShowOrangeDot(context, midX, top + 30 * scale, scale);
            break;
        }
        case IBShowContentSiriCompact: {
            CGFloat icon = 22 * scale;
            IBShowSiriIcon(context, CGRectMake(left + 14 * scale, midY - icon / 2, icon, icon));
            break;
        }
        case IBShowContentMusic: {
            CGFloat artW = 50 * scale, artH = 56 * scale;
            CGRect art = CGRectMake(left + 18 * scale, midY - artH / 2, artW, artH);
            IBShowAlbumArt(art, scale);
            CGFloat x = CGRectGetMaxX(art) + 20 * scale;
            IBShowText(@"bye", IBShowWhite(), 18 * scale, UIFontWeightSemibold, x, midY - 11 * scale, NO);
            IBShowText(@"Atiare", IBShowSecondary(), 14 * scale, UIFontWeightRegular, x, midY + 13 * scale, NO);
            break;
        }
        case IBShowContentTranslateListening:
        case IBShowContentTranslateSwapped: {
            BOOL swapped = content == IBShowContentTranslateSwapped;
            NSString *leftLang = swapped ? @"Vietnamese" : @"English";
            NSString *rightLang = swapped ? @"English" : @"Vietnamese";
            IBShowText(leftLang, IBShowWhite(), 13 * scale, UIFontWeightSemibold,
                       left + 24 * scale, top + H * 0.24, NO);
            IBShowText(rightLang, IBShowTeal(), 13 * scale, UIFontWeightSemibold,
                       right - 24 * scale, top + H * 0.24, YES);
            IBShowText(@"Listening", IBShowWhite(), 16 * scale, UIFontWeightBold,
                       left + 26 * scale, top + H * 0.50, NO);
            IBShowText(@"Đang nghe", IBShowTeal(), 16 * scale, UIFontWeightBold,
                       right - 26 * scale, top + H * 0.50, YES);
            // The glowing teal waveform that sweeps across the bottom.
            CGFloat y = top + H * 0.82;
            CGContextSaveGState(context);
            CGContextSetShadowWithColor(context, CGSizeMake(0, 0), 12 * scale,
                                        IBShowTeal().CGColor);
            CGContextBeginPath(context);
            int samples = 44;
            for (int i = 0; i <= samples; i++) {
                CGFloat px = left + 22 * scale + (W - 44 * scale) * i / samples;
                float envelope = sinf((float)i / samples * (float)M_PI);
                float wave = sinf((float)i * 0.75 + (float)time * 9) * 6 * (float)scale * envelope;
                CGFloat py = y + wave;
                if (i == 0) {
                    CGContextMoveToPoint(context, px, py);
                } else {
                    CGContextAddLineToPoint(context, px, py);
                }
            }
            CGContextSetStrokeColorWithColor(context, IBShowTeal().CGColor);
            CGContextSetLineWidth(context, 2.4 * scale);
            CGContextStrokePath(context);
            CGContextRestoreGState(context);
            IBShowOrangeDot(context, midX, top + 18 * scale, scale);
            break;
        }
        case IBShowContentTranslateText: {
            IBShowText(@"Vietnamese", IBShowWhite(), 13 * scale, UIFontWeightSemibold,
                       left + 24 * scale, top + H * 0.16, NO);
            IBShowText(@"English", IBShowTeal(), 13 * scale, UIFontWeightSemibold,
                       right - 24 * scale, top + H * 0.16, YES);
            IBShowText(@"Bạn có thể nhắn theo dõi tôi không", IBShowWhite(), 12 * scale, UIFontWeightBold,
                       left + 24 * scale, top + H * 0.38, NO);
            CGContextSaveGState(context);
            CGContextSetFillColorWithColor(context, IBShowTeal().CGColor);
            CGContextFillRect(context, CGRectMake(left + 24 * scale, top + H * 0.56,
                                                  W - 48 * scale, 1 * scale));
            CGContextRestoreGState(context);
            IBShowText(@"English", IBShowSecondary(), 11 * scale, UIFontWeightSemibold,
                       left + 24 * scale, top + H * 0.68, NO);
            IBShowText(@"Can you follow me?", IBShowTeal(), 13 * scale, UIFontWeightBold,
                       left + 24 * scale, top + H * 0.84, NO);
            CGFloat button = 25 * scale;
            CGRect play = CGRectMake(right - 20 * scale - button, bottom - H * 0.14 - button,
                                     button, button);
            IBShowFillRound(context, play, button / 2, IBShowGreen());
            BOOL pause = (int)fmod(time, 4) < 2.5;
            CGContextSaveGState(context);
            CGContextSetFillColorWithColor(context, UIColor.whiteColor.CGColor);
            if (pause) {
                CGFloat bar = 3.5 * scale, height = 12 * scale;
                IBShowFillRound(context, CGRectMake(CGRectGetMidX(play) - 5 * scale,
                                                    CGRectGetMidY(play) - height / 2, bar, height),
                                bar / 2, UIColor.whiteColor);
                IBShowFillRound(context, CGRectMake(CGRectGetMidX(play) + 1.5 * scale,
                                                    CGRectGetMidY(play) - height / 2, bar, height),
                                bar / 2, UIColor.whiteColor);
            } else {
                UIBezierPath *triangle = [UIBezierPath bezierPath];
                [triangle moveToPoint:CGPointMake(CGRectGetMidX(play) - 3 * scale, CGRectGetMidY(play) - 6 * scale)];
                [triangle addLineToPoint:CGPointMake(CGRectGetMidX(play) + 7 * scale, CGRectGetMidY(play))];
                [triangle addLineToPoint:CGPointMake(CGRectGetMidX(play) - 3 * scale, CGRectGetMidY(play) + 6 * scale)];
                [triangle closePath];
                CGContextAddPath(context, triangle.CGPath);
                CGContextFillPath(context);
            }
            CGContextRestoreGState(context);
            break;
        }
        default:
            break;
    }
}

#pragma mark - Choreography

typedef NS_ENUM(NSInteger, IBShowShape) {
    IBShapeIdle = 0,
    IBShapeAlert,   // ring, silent, Do Not Disturb
    IBShapeWide,    // full recording, Siri, music, translate
    IBShapeCompact, // compact waveform or check
    IBShapePill,    // small compact icon
};

typedef NS_ENUM(NSInteger, IBShowCompanion) {
    IBCompanionNone = 0,
    IBCompanionRed,
    IBCompanionGreen,
    IBCompanionBlue,
};

typedef NS_ENUM(uint64_t, IBShowLevel) {
    IBShowLevelIdle = 0,
    IBShowLevelCompact = 1,
    IBShowLevelOpen = 2,
};

typedef struct {
    CFTimeInterval at;
    CFTimeInterval morph;
    IBShowShape shape;
    IBShowContent content;
    IBShowCompanion companion;
    BOOL orangeDot;
    BOOL dndBanner;
    IBShowLevel level;
} IBShowBeat;

#define IB_BEAT(at, morph, shape, content, companion, orange, dnd, level) \
    { at, morph, shape, content, companion, orange, dnd, level }

static const IBShowBeat IBShowRingBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.80, 0.42, IBShapeAlert, IBShowContentRing, IBCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(2.40, 0.28, IBShapeAlert, IBShowContentSilent, IBCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(3.60, 0.24, IBShapeAlert, IBShowContentNone, IBCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(3.95, 0.38, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowRingDuration = 5.2;

static const IBShowBeat IBShowSilentBeats[] = {
    IB_BEAT(0.00, 0.32, IBShapeAlert, IBShowContentSilent, IBCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(1.20, 0.24, IBShapeAlert, IBShowContentNone, IBCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(1.55, 0.38, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowSilentDuration = 2.8;

static const IBShowBeat IBShowDNDBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.40, IBShapeAlert, IBShowContentDND, IBCompanionNone, NO, YES, IBShowLevelCompact),
    IB_BEAT(3.30, 0.24, IBShapeAlert, IBShowContentNone, IBCompanionNone, NO, YES, IBShowLevelCompact),
    IB_BEAT(3.65, 0.40, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowDNDDuration = 4.6;

static const IBShowBeat IBShowVoiceMemoBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentVoiceMemo, IBCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(3.20, 0.40, IBShapeCompact, IBShowContentMemoCompact, IBCompanionRed, YES, NO, IBShowLevelCompact),
    IB_BEAT(5.10, 0.35, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowVoiceMemoDuration = 5.8;

static const IBShowBeat IBShowSavedBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.50, 0.38, IBShapeCompact, IBShowContentSavedCompact, IBCompanionRed, YES, NO, IBShowLevelCompact),
    IB_BEAT(1.90, 0.40, IBShapeCompact, IBShowContentSavedWide, IBCompanionNone, NO, NO, IBShowLevelCompact),
    IB_BEAT(3.15, 0.38, IBShapeCompact, IBShowContentSavedCompact, IBCompanionRed, NO, NO, IBShowLevelCompact),
    IB_BEAT(4.90, 0.35, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowSavedDuration = 5.6;

static const IBShowBeat IBShowSiriBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentSiri, IBCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(3.80, 0.40, IBShapePill, IBShowContentSiriCompact, IBCompanionRed, YES, NO, IBShowLevelCompact),
    IB_BEAT(7.80, 0.40, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowSiriDuration = 8.6;

static const IBShowBeat IBShowMusicBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentMusic, IBCompanionNone, NO, NO, IBShowLevelOpen),
    IB_BEAT(4.10, 0.24, IBShapeWide, IBShowContentNone, IBCompanionNone, NO, NO, IBShowLevelOpen),
    IB_BEAT(4.50, 0.38, IBShapePill, IBShowContentIdleDot, IBCompanionRed, NO, NO, IBShowLevelCompact),
    IB_BEAT(5.30, 0.30, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowMusicDuration = 5.8;

static const IBShowBeat IBShowTranslateBeats[] = {
    IB_BEAT(0.00, 0.00, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
    IB_BEAT(0.55, 0.45, IBShapeWide, IBShowContentTranslateListening, IBCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(3.40, 0.28, IBShapeWide, IBShowContentTranslateSwapped, IBCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(5.20, 0.38, IBShapeWide, IBShowContentTranslateText, IBCompanionNone, YES, NO, IBShowLevelOpen),
    IB_BEAT(12.40, 0.35, IBShapeIdle, IBShowContentIdleDot, IBCompanionNone, NO, NO, IBShowLevelIdle),
};
static const CFTimeInterval IBShowTranslateDuration = 13.6;

typedef struct {
    const IBShowBeat *beats;
    NSUInteger count;
    CFTimeInterval duration;
} IBShowScript;

static IBShowScript IBShowScriptFor(IBShow show) {
    switch (show) {
        case IBShowRing:
            return (IBShowScript){IBShowRingBeats, sizeof(IBShowRingBeats) / sizeof(IBShowBeat), IBShowRingDuration};
        case IBShowSilent:
            return (IBShowScript){IBShowSilentBeats, sizeof(IBShowSilentBeats) / sizeof(IBShowBeat), IBShowSilentDuration};
        case IBShowDND:
            return (IBShowScript){IBShowDNDBeats, sizeof(IBShowDNDBeats) / sizeof(IBShowBeat), IBShowDNDDuration};
        case IBShowVoiceMemo:
            return (IBShowScript){IBShowVoiceMemoBeats, sizeof(IBShowVoiceMemoBeats) / sizeof(IBShowBeat), IBShowVoiceMemoDuration};
        case IBShowSaved:
            return (IBShowScript){IBShowSavedBeats, sizeof(IBShowSavedBeats) / sizeof(IBShowBeat), IBShowSavedDuration};
        case IBShowSiri:
            return (IBShowScript){IBShowSiriBeats, sizeof(IBShowSiriBeats) / sizeof(IBShowBeat), IBShowSiriDuration};
        case IBShowMusic:
            return (IBShowScript){IBShowMusicBeats, sizeof(IBShowMusicBeats) / sizeof(IBShowBeat), IBShowMusicDuration};
        case IBShowTranslate:
            return (IBShowScript){IBShowTranslateBeats, sizeof(IBShowTranslateBeats) / sizeof(IBShowBeat), IBShowTranslateDuration};
        default:
            return (IBShowScript){IBShowRingBeats, sizeof(IBShowRingBeats) / sizeof(IBShowBeat), IBShowRingDuration};
    }
}

// The whole reference video, in order and at its own pace.
static const IBShow IBShowSequenceOrder[] = {
    IBShowRing, IBShowDND, IBShowVoiceMemo, IBShowSaved, IBShowSiri, IBShowMusic, IBShowTranslate,
};

#pragma mark - Window and view

@interface IBShowCanvas : UIView
@property (nonatomic) CGRect pill;
@property (nonatomic) CGRect companion;
@property (nonatomic) BOOL hasCompanion;
@property (nonatomic) IBShowCompanion companionKind;
@property (nonatomic) BOOL orangeDot;
@property (nonatomic) BOOL dndBanner;
@property (nonatomic) CGFloat scale;
@end

@implementation IBShowCanvas

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) {
        return;
    }
    CGFloat scale = self.scale > 0 ? self.scale : 1;
    UIColor *black = IBIslandColor() ?: UIColor.blackColor;
    CGFloat opacity = IBIslandOpacity();
    UIColor *fill = [black colorWithAlphaComponent:opacity];

    IBShowFillRound(context, self.pill, self.pill.size.height / 2, fill);
    if (self.hasCompanion) {
        IBShowFillRound(context, self.companion, self.companion.size.height / 2, fill);
        UIColor *dot = self.companionKind == IBCompanionGreen ? IBShowGreen()
                     : self.companionKind == IBCompanionBlue ? IBShowRGB(41, 151, 255)
                                                             : IBShowRed();
        CGFloat r = 4.8 * scale;
        IBShowFillRound(context, CGRectMake(CGRectGetMidX(self.companion) - r,
                                            CGRectGetMidY(self.companion) - r, 2 * r, 2 * r), r, dot);
    }
    if (self.orangeDot) {
        CGFloat x = (self.hasCompanion ? CGRectGetMaxX(self.companion) : CGRectGetMaxX(self.pill)) + 12 * scale;
        IBShowOrangeDot(context, x, CGRectGetMidY(self.pill), scale);
    }
    if (self.dndBanner) {
        // The Do Not Disturb card that slides down with the island in the video.
        CGFloat w = 270 * scale, h = 66 * scale;
        CGRect card = CGRectMake(CGRectGetMidX(self.pill) - w / 2, CGRectGetMaxY(self.pill) + 16 * scale, w, h);
        IBShowFillRound(context, card, 22 * scale, IBShowRGB(110, 118, 132));
        IBShowSymbol(@"moon.fill", UIColor.whiteColor,
                     CGRectMake(card.origin.x + 20 * scale, card.origin.y + 17 * scale, 26 * scale, 26 * scale));
        IBShowText(@"Do Not Disturb", IBShowWhite(), 16 * scale, UIFontWeightSemibold,
                   card.origin.x + 56 * scale, card.origin.y + 21 * scale, NO);
        IBShowText(@"Send notifications", IBShowRGB(220, 224, 232), 12 * scale, UIFontWeightRegular,
                   card.origin.x + 56 * scale, card.origin.y + 42 * scale, NO);
        IBShowFillRound(context, CGRectMake(CGRectGetMaxX(card) - 38 * scale,
                                            card.origin.y + card.size.height / 2 - 15 * scale,
                                            30 * scale, 30 * scale), 15 * scale,
                        IBShowRGB(150, 158, 172));
        IBShowSymbol(@"ellipsis", IBShowWhite(),
                     CGRectMake(CGRectGetMaxX(card) - 34 * scale,
                                card.origin.y + card.size.height / 2 - 9 * scale, 22 * scale, 18 * scale));
    }
}

@end

@interface IBShowContentView : UIView
@property (nonatomic) IBShowContent content;
@property (nonatomic) CFTimeInterval time;
@property (nonatomic) CGFloat scale;
@end

@implementation IBShowContentView

- (instancetype)initWithFrame:(CGRect)frame {
    if ((self = [super initWithFrame:frame])) {
        self.backgroundColor = UIColor.clearColor;
        self.userInteractionEnabled = NO;
        self.contentMode = UIViewContentModeRedraw;
    }
    return self;
}

- (void)drawRect:(CGRect)rect {
    CGContextRef context = UIGraphicsGetCurrentContext();
    if (context == NULL) {
        return;
    }
    IBShowDrawContent(context, self.bounds, self.content, self.time, self.scale);
}

@end

@interface IBShowController : UIViewController
@end

@implementation IBShowController
- (UIInterfaceOrientationMask)supportedInterfaceOrientations { return UIInterfaceOrientationMaskPortrait; }
- (BOOL)shouldAutorotate { return NO; }
- (BOOL)_canShowWhileLocked { return YES; }
@end

@interface IBShowWindow : UIWindow
@end

@implementation IBShowWindow
- (BOOL)canBecomeKeyWindow { return NO; }
- (BOOL)_isSecure { return YES; }
@end

static IBShowWindow *IBWindow;
static IBShowCanvas *IBCanvas;
static IBShowContentView *IBContentA;
static IBShowContentView *IBContentB;
static CADisplayLink *IBTicker;
static BOOL IBVisible = NO;
static IBShow IBPlaying = IBShowRing;
static NSUInteger IBPlayIndex = 0;   // which part of the sequence
static CFTimeInterval IBSceneBegan = 0;
static uint64_t IBPublishedState = UINT64_MAX;
static IBShowShape IBLastShape = IBShapeIdle;
static NSString *IBLastScene = nil;

static void IBSetBlur(UIView *view, CGFloat radius) {
    CALayer *layer = view.layer;
    if (radius < 0.3) {
        if (layer.filters.count > 0) {
            layer.filters = nil;
        }
        return;
    }
    Class filterClass = objc_getClass("CAFilter");
    id filter = [filterClass respondsToSelector:@selector(filterWithType:)]
                    ? ((id (*)(id, SEL, id))objc_msgSend)(filterClass, @selector(filterWithType:), @"gaussianBlur")
                    : nil;
    if (filter == nil) {
        return;
    }
    [filter setValue:@(radius) forKey:@"inputRadius"];
    layer.filters = @[filter];
}

static BOOL IBMakeWindow(void) {
    if (IBWindow != nil) {
        return YES;
    }
    UIWindowScene *scene = IBIslandScene();
    if (scene == nil) {
        return NO;
    }
    IBWindow = [[IBShowWindow alloc] initWithWindowScene:scene];
    IBWindow.frame = UIScreen.mainScreen.bounds;
    IBWindow.backgroundColor = UIColor.clearColor;
    IBWindow.userInteractionEnabled = NO;
    IBWindow.hidden = YES;
    IBWindow.rootViewController = [[IBShowController alloc] init];
    IBCanvas = [[IBShowCanvas alloc] initWithFrame:IBWindow.bounds];
    IBContentA = [[IBShowContentView alloc] initWithFrame:CGRectZero];
    IBContentB = [[IBShowContentView alloc] initWithFrame:CGRectZero];
    [IBCanvas addSubview:IBContentA];
    [IBCanvas addSubview:IBContentB];
    [IBWindow.rootViewController.view addSubview:IBCanvas];
    return YES;
}

// The bare island's rectangle on screen, with the user's width, scale and shift.
static CGRect IBBaseIsland(void) {
    CGFloat width = IBIslandBareWidth();
    if (width < 20) {
        width = IBStockWidth * IBWidthScale();
    }
    CGFloat scale = IBIslandScale();
    width *= scale;
    CGFloat height = IBStockHeight * scale;
    CGPoint shift = IBIslandShift();
    CGFloat centerX = CGRectGetMidX(UIScreen.mainScreen.bounds) + shift.x;
    return CGRectMake(centerX - width / 2, IBStockTop + shift.y, width, height);
}

static CGSize IBShapeSize(IBShowShape shape, CGFloat width, CGFloat height) {
    switch (shape) {
        case IBShapeAlert: return CGSizeMake(width * 1.68, height * 1.18);
        case IBShapeWide: return CGSizeMake(width * 2.22, height * 2.75);
        case IBShapeCompact: return CGSizeMake(width * 1.58, height * 1.18);
        case IBShapePill: return CGSizeMake(width * 0.98, height);
        default: return CGSizeMake(width, height);
    }
}

static CGFloat IBEase(CFTimeInterval progress, BOOL expanding) {
    CGFloat p = MIN(MAX(progress, 0), 1);
    if (expanding) {
        // Slight overshoot as the island springs open, like iOS's aperture.
        return 1 - exp(-5.5 * p) * cos(7.2 * p);
    }
    return 1 - exp(-6.0 * p) * (1 + 0.8 * p);
}

static CGFloat IBCompanionColorAlpha(IBShowCompanion kind) {
    return kind == IBCompanionNone ? 0 : 1;
}

static void IBPublishState(IBShowLevel level, BOOL split, CGRect island) {
    uint64_t state = (uint64_t)level;
    if (split) {
        state |= 1 << 2; // IBSplitFlag
    }
    state |= (uint64_t)MIN(MAX(floor(CGRectGetMinX(island)), 0), 0x7FF) << 16;
    state |= (uint64_t)MIN(MAX(ceil(CGRectGetMaxX(island)), 0), 0x7FF) << 27;
    state |= (uint64_t)MIN(MAX(floor(CGRectGetMinY(island)), 0), 0x7FF) << 38;
    state |= (uint64_t)MIN(MAX(ceil(CGRectGetMaxY(island)), 0), 0x7FF) << 49;
    if (!IBSettingBool(kIBIcons)) {
        state |= 1ULL << 60; // IBStayFlag
    }
    if (!IBSettingBool(kIBBlur) || IBNewFeaturesOff()) {
        state |= 1ULL << 61; // IBSharpFlag
    }
    if (state != IBPublishedState) {
        IBPublishedState = state;
        IBPublishShowcase(state);
    }
}

static void IBStep(CADisplayLink *link);

@interface IBShowFollower : NSObject
- (void)step:(CADisplayLink *)link;
@end

@implementation IBShowFollower
- (void)step:(CADisplayLink *)link {
    IBStep(link);
}
@end

static void IBStopShow(BOOL restore) {
    [IBTicker invalidate];
    IBTicker = nil;
    IBVisible = NO;
    IBPublishedState = UINT64_MAX;
    IBWindow.hidden = YES;
    IBSetBlur(IBContentA, 0);
    IBSetBlur(IBContentB, 0);
    IBContentA.alpha = 0;
    IBContentB.alpha = 0;
    if (restore) {
        IBCheckHidden();
        IBRepublish();
        IBUpdateIslandSoon();
    }
}

static void IBStep(CADisplayLink *link) {
    if (!IBVisible) {
        return;
    }
    CFTimeInterval elapsed = CACurrentMediaTime() - IBSceneBegan;
    IBShowScript script;
    if (IBPlaying == IBShowSequence) {
        script = IBShowScriptFor(IBShowSequenceOrder[MIN(IBPlayIndex,
                                                          sizeof(IBShowSequenceOrder) / sizeof(IBShow) - 1)]);
        if (elapsed >= script.duration) {
            IBPlayIndex++;
            if (IBPlayIndex >= sizeof(IBShowSequenceOrder) / sizeof(IBShow)) {
                IBStopShow(YES);
                return;
            }
            IBSceneBegan = CACurrentMediaTime();
            elapsed = 0;
            script = IBShowScriptFor(IBShowSequenceOrder[IBPlayIndex]);
        }
    } else {
        script = IBShowScriptFor(IBPlaying);
        if (elapsed >= script.duration) {
            IBStopShow(YES);
            return;
        }
    }

    NSUInteger index = 0;
    for (NSUInteger i = 0; i < script.count; i++) {
        if (elapsed >= script.beats[i].at) {
            index = i;
        }
    }
    IBShowBeat previous = index > 0 ? script.beats[index - 1] : script.beats[0];
    IBShowBeat current = script.beats[index];
    CFTimeInterval morph = current.morph > 0 ? current.morph : 0.001;
    CGFloat progress = index == 0 ? 1 : MIN(MAX((elapsed - current.at) / morph, 0), 1);

    CGRect base = IBBaseIsland();
    // Content is sized against the island's width (125 pt on a 14 Pro), so the
    // icons and text keep the video's proportions at any width setting.
    CGFloat scale = base.size.width / IBStockWidth;
    CGSize fromSize = IBShapeSize(index == 0 ? current.shape : previous.shape,
                                  base.size.width, base.size.height);
    CGSize toSize = IBShapeSize(current.shape, base.size.width, base.size.height);
    BOOL expanding = toSize.width * toSize.height >= fromSize.width * fromSize.height;
    CGFloat ease = IBEase(progress, expanding);
    CGFloat width = fromSize.width + (toSize.width - fromSize.width) * ease;
    CGFloat height = fromSize.height + (toSize.height - fromSize.height) * ease;
    CGFloat centerX = CGRectGetMidX(base);
    CGFloat top = CGRectGetMinY(base) - MAX(0, height - base.size.height) * 0.14;
    CGRect pill = CGRectMake(centerX - width / 2, top, width, height);

    // The separate circle pops out beside the pill when an activity splits it.
    CGFloat companionProgress = index == 0 ? IBCompanionColorAlpha(current.companion)
                                           : IBCompanionColorAlpha(current.companion) * IBEase(progress, YES);
    CGFloat companionSize = base.size.height * 1.05;
    CGRect companion = CGRectMake(CGRectGetMaxX(pill) + base.size.width * 0.08,
                                  CGRectGetMidY(pill) - companionSize / 2,
                                  companionSize, companionSize);
    BOOL hasCompanion = companionProgress > 0.05 && current.companion != IBCompanionNone;

    IBCanvas.pill = pill;
    IBCanvas.companion = companion;
    IBCanvas.hasCompanion = hasCompanion;
    IBCanvas.companionKind = current.companion;
    IBCanvas.orangeDot = current.orangeDot && progress > 0.35;
    IBCanvas.dndBanner = current.dndBanner;
    IBCanvas.scale = scale;
    [IBCanvas setNeedsDisplay];

    // Content comes into focus as the shape changes: blur out the old, then
    // blur in the new, as the reference video does on every transition.
    CGFloat blurOutEnd = 0.32;
    IBShowContent showA = IBShowContentNone, showB = current.content;
    CGFloat alphaA = 0, alphaB = 1, blurA = 0, blurB = 0;
    BOOL changing = index > 0 && previous.content != current.content;
    if (changing && progress < blurOutEnd) {
        showA = previous.content;
        alphaA = 1 - progress / blurOutEnd;
        blurA = (progress / blurOutEnd) * 12;
        alphaB = 0;
        blurB = 10;
    } else if (changing || (index == 0 && current.morph > 0)) {
        CGFloat into = changing ? (progress - blurOutEnd) / (1 - blurOutEnd) : progress;
        alphaB = MIN(MAX(into, 0), 1);
        blurB = (1 - alphaB) * 12;
    }
    if (showA != IBShowContentNone && alphaA > 0.01) {
        IBContentA.frame = pill;
        IBContentA.content = showA;
        IBContentA.time = elapsed;
        IBContentA.scale = scale;
        IBContentA.alpha = alphaA;
        IBSetBlur(IBContentA, blurA * scale);
        [IBContentA setNeedsDisplay];
    } else {
        IBContentA.alpha = 0;
        IBSetBlur(IBContentA, 0);
    }
    if (showB != IBShowContentNone && alphaB > 0.01) {
        IBContentB.frame = pill;
        IBContentB.content = showB;
        IBContentB.time = elapsed;
        IBContentB.scale = scale;
        IBContentB.alpha = alphaB;
        IBSetBlur(IBContentB, blurB * scale);
        [IBContentB setNeedsDisplay];
    } else {
        IBContentB.alpha = 0;
        IBSetBlur(IBContentB, 0);
    }

    // Tell the status bars to dodge the shape we are drawing right now.
    CGRect area = pill;
    if (hasCompanion) {
        area = CGRectUnion(area, companion);
    }
    if (IBCanvas.orangeDot) {
        area = CGRectUnion(area, CGRectMake(CGRectGetMaxX(area), CGRectGetMidY(pill) - 6 * scale,
                                            14 * scale, 12 * scale));
    }
    IBShowLevel level = current.level;
    if (index > 0 && expanding) {
        level = progress > 0.15 ? current.level : previous.level;
    } else if (index > 0 && !expanding) {
        level = progress < 0.65 ? previous.level : current.level;
    }
    IBPublishState(level, hasCompanion, area);

    // A light buzz whenever the island takes a new shape, as on a real tap.
    if (current.shape != IBLastShape && index > 0 && progress > 0.02) {
        IBLastShape = current.shape;
        if (IBSettingBool(kIBShowHaptic) && IBSettingBool(kIBHaptic)) {
            UIImpactFeedbackGenerator *haptic =
                [[UIImpactFeedbackGenerator alloc] initWithStyle:UIImpactFeedbackStyleLight];
            [haptic impactOccurred];
        }
    }
}

void IBPlayShow(IBShow show) {
    if (IBNewFeaturesOff() || !IBMakeWindow()) {
        return;
    }
    IBPlaying = show;
    IBPlayIndex = 0;
    IBVisible = YES;
    IBPublishedState = UINT64_MAX;
    IBLastShape = IBShapeIdle;
    IBSceneBegan = CACurrentMediaTime();
    IBWindow.windowLevel = IBApertureLevel() + 2;
    IBWindow.hidden = NO;
    IBCheckHidden(); // keep the real island visible behind the recreation
    [IBTicker invalidate];
    static IBShowFollower *follower;
    follower = follower ?: [[IBShowFollower alloc] init];
    IBTicker = [CADisplayLink displayLinkWithTarget:follower selector:@selector(step:)];
    [IBTicker addToRunLoop:NSRunLoop.mainRunLoop forMode:NSRunLoopCommonModes];
    IBLastScene = [NSString stringWithFormat:@"%llu", (uint64_t)show];
    IBStep(IBTicker);
}

BOOL IBShowcaseRunning(void) {
    return IBVisible;
}

void IBHookShowcase(void) {
}

void IBStartShowcase(void) {
    // The showcase window is made on demand, when Settings asks for a scene.
}

void IBReportShowcase(NSMutableString *report) {
    [report appendFormat:@"Hoạt ảnh video: %@, đang chạy: %@\n",
                         IBLastScene ?: @"chưa bấm", IBVisible ? @"có" : @"không"];
}
