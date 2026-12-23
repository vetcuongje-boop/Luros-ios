// SPDX-License-Identifier: MIT
//
// Pixel measurements from every frame of the reference "hi" video (30 fps):
// the island's black pill, its split companion circle, the orange mic dot and
// which content is showing. Coordinates are normalized to the idle island:
// x = (px - idleCenterX) / idleWidth, y = (py - idleTop) / idleHeight, so the
// measured shapes scale with the user's island width and position settings.
#import "ShowDraw.h"
#import <Foundation/Foundation.h>

typedef struct {
    float t;                       // seconds into the 47 s video
    float x0, y0, x1, y1;          // main pill
    float cx0, cy0, cx1, cy1;      // split companion circle, 0 when absent
    float ox, oy;                  // orange mic dot center, negative when absent
    IBShowContent content;
    uint8_t banner;                // 1 while the Do Not Disturb card shows
} IBMeasuredFrame;

const IBMeasuredFrame *IBVideoFrames(size_t *count);
IBShowContent IBVideoContentAt(float t);
