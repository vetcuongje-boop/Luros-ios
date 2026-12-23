// SPDX-License-Identifier: MIT
//
// What the panel looks like: a list of cards, bars, icons and texts, in points
// at scale 1. Plain C, so tools/test.sh can draw it without a phone.
#pragma once
#include <math.h>
#include <stdio.h>

#include "CCMath.h"

typedef struct {
    char name[8];
    CCKind kind;
    double mhz;   // 0 idle, -1 not known
    double load;  // 0...1, -1 not known
    bool estimated;
} CCCoreRow;

enum { CCMaxTiles = 12 };
typedef struct {
    const char *icon;
    unsigned color;
    char label[32];
    char value[32];
    bool wide;  // a row of its own
} CCTile;

typedef struct {
    bool compact, cpu, coreRows, gpu, clock, load, bars, device;
    CCCoreRow cores[CCMaxCores];
    int coreCount;
    CCCoreRow efficiency, performance;  // each cluster as one
    double cpuLoad;
    CCCoreRow graphics;
    double topE, topP, topGPU;  // MHz, 0 not known
    char model[40], chip[24], system[64];
    CCTile tiles[CCMaxTiles];
    int tileCount;
} CCModel;

// `w` of a text: shrunk to fit in it, 0 for no limit.
typedef enum { CCOpCard, CCOpBar, CCOpText, CCOpIcon } CCOpKind;
typedef enum { CCLeft, CCCenter, CCRight } CCAlign;

// Text: x is the left edge, middle or right edge as `align` says, y the middle
// of the line. Icon: x, y is its middle and `size` its height.
typedef struct {
    CCOpKind kind;
    float x, y, w, h;
    float size;  // of the text or icon; the corner radius of a card or bar
    int weight;  // 0 medium, 1 semibold, 2 bold
    CCAlign align;
    unsigned color;  // RRGGBBAA
    char text[64];
} CCOp;

enum { CCMaxOps = 256 };
typedef struct {
    CCOp ops[CCMaxOps];
    int count;
    float width, height;
} CCScene;

enum {
    CCWhite = 0xFFFFFFFF,
    CCGray = 0xFFFFFF99,
    CCFaint = 0xFFFFFF6B,
    CCTrack = 0xFFFFFF26,
    CCCardColor = 0xFFFFFF14,
    CCColorE = 0x5AD8E6FF,
    CCColorP = 0xFFA657FF,
    CCColorGPU = 0xBE9BFFFF,
    CCGood = 0x4ADE80FF,
    CCWarm = 0xFACC15FF,
    CCHot = 0xFF7B72FF,
};

static unsigned CCLoadColor(double load) {
    return load >= 0.8 ? CCHot : load >= 0.5 ? CCWarm : CCGood;
}

static CCOp *CCAdd(CCScene *scene, CCOpKind kind, float x, float y, float size, unsigned color) {
    static CCOp spare;
    CCOp *op = scene->count < CCMaxOps ? &scene->ops[scene->count++] : &spare;
    *op = (CCOp){.kind = kind, .x = x, .y = y, .size = size, .color = color};
    return op;
}

static void CCBox(CCScene *scene, CCOpKind kind, float x, float y, float w, float h, float radius, unsigned color) {
    CCOp *op = CCAdd(scene, kind, x, y, radius, color);
    op->w = w;
    op->h = h;
}

static void CCText(CCScene *scene, float x, float y, float size, int weight, CCAlign align, unsigned color,
                   const char *text) {
    CCOp *op = CCAdd(scene, CCOpText, x, y, size, color);
    op->weight = weight;
    op->align = align;
    snprintf(op->text, sizeof(op->text), "%s", text);
}

static void CCIcon(CCScene *scene, float x, float y, float size, unsigned color, const char *name) {
    snprintf(CCAdd(scene, CCOpIcon, x, y, size, color)->text, sizeof(((CCOp *)0)->text), "%s", name);
}

static void CCClockText(char *out, size_t size, const CCCoreRow *row) {
    if (row->mhz < 0) snprintf(out, size, "--");
    else if (row->mhz == 0) snprintf(out, size, "nghỉ");
    else snprintf(out, size, "%s%.0f", row->estimated ? "~" : "", row->mhz);
}

static void CCLoadText(char *out, size_t size, double load) {
    if (load < 0) snprintf(out, size, "--");
    else snprintf(out, size, "%.0f%%", load * 100);
}

static void CCMeter(CCScene *scene, float x, float y, float w, float h, double load, unsigned color) {
    double part = load < 0 ? 0 : load > 1 ? 1 : load;
    CCBox(scene, CCOpBar, x, y - h / 2, w, h, h / 2, CCTrack);
    if (part > 0) CCBox(scene, CCOpBar, x, y - h / 2, (float)fmax(h, w * part), h, h / 2, color);
}

// name | bar | MHz | %. The bar takes whatever the columns that are off leave.
static void CCRow(CCScene *scene, const CCModel *model, const CCCoreRow *row, float left, float right, float y,
                  unsigned color) {
    char text[24];
    CCText(scene, left, y, 11, 2, CCLeft, color, row->name);
    float edge = right;
    if (model->load) {
        CCLoadText(text, sizeof(text), row->load);
        CCText(scene, edge, y, 11.5f, 2, CCRight, row->load < 0 ? CCGray : CCLoadColor(row->load), text);
        edge -= 38;
    }
    if (model->clock) {
        CCClockText(text, sizeof(text), row);
        bool number = row->mhz > 0;
        if (number) CCText(scene, edge, y + 0.5f, 8.5f, 1, CCRight, CCFaint, "MHz");
        CCText(scene, number ? edge - 21 : edge, y, 12, 2, CCRight, number ? CCWhite : CCFaint, text);
        edge -= 62;
    }
    if (model->bars) CCMeter(scene, left + 24, y, edge - left - 24, 5, row->load, color);
}

static float CCClusterCaption(CCScene *scene, const CCModel *model, const char *name, double top, float left,
                              float right, float y) {
    char text[32];
    CCText(scene, left, y, 9, 1, CCLeft, CCGray, name);
    if (model->clock && top > 0) {
        snprintf(text, sizeof(text), "tối đa %.0f MHz", top);
        CCText(scene, right, y, 9, 1, CCRight, CCFaint, text);
        CCIcon(scene, right - 82, y, 9, CCFaint, "speedometer");
    }
    return y + 15;
}

static void CCLayoutFull(const CCModel *model, CCScene *scene) {
    enum { Width = 236, Margin = 8, Pad = 10 };
    const float left = Margin + Pad, right = Width - Margin - Pad;
    float y = Margin;
    char text[24];
    scene->width = Width;

    if (model->device) {
        CCIcon(scene, left + 5, y + 14, 21, CCWhite, "iphone");
        CCText(scene, left + 18, y + 8, 13, 2, CCLeft, CCWhite, model->model);
        CCText(scene, left + 18, y + 23, 9.5f, 1, CCLeft, CCGray, model->system);
        CCText(scene, right, y + 8, 10.5f, 2, CCRight, CCColorE, model->chip);
        y += 36;
    }

    if (model->cpu) {
        float top = y;
        int card = scene->count;
        CCBox(scene, CCOpCard, Margin, y, Width - 2 * Margin, 0, 11, CCCardColor);
        y += 15;
        CCIcon(scene, left + 7, y, 15, CCColorE, "cpu.fill");
        CCText(scene, left + 20, y, 14, 2, CCLeft, CCWhite, "CPU");
        if (model->load) {
            CCLoadText(text, sizeof(text), model->cpuLoad);
            CCText(scene, right, y, 17, 2, CCRight, model->cpuLoad < 0 ? CCGray : CCLoadColor(model->cpuLoad), text);
        }
        y += 20;
        for (int cluster = 0; cluster < 2; cluster++) {
            CCKind kind = cluster == 0 ? CCKindP : CCKindE;
            unsigned color = kind == CCKindP ? CCColorP : CCColorE;
            y = CCClusterCaption(scene, model, kind == CCKindP ? "Nhân mạnh" : "Nhân tiết kiệm",
                                 kind == CCKindP ? model->topP : model->topE, left, right, y);
            if (!model->coreRows) {
                CCRow(scene, model, kind == CCKindP ? &model->performance : &model->efficiency, left, right, y, color);
                y += 17;
            }
            for (int i = 0; model->coreRows && i < model->coreCount; i++) {
                if (model->cores[i].kind != kind) continue;
                CCRow(scene, model, &model->cores[i], left, right, y, color);
                y += 16;
            }
            y += 3;
        }
        y -= 4;
        scene->ops[card].h = y - top;
        y += 6;
    }

    if (model->gpu) {
        float top = y;
        int card = scene->count;
        CCBox(scene, CCOpCard, Margin, y, Width - 2 * Margin, 0, 11, CCCardColor);
        y += 15;
        CCIcon(scene, left + 7, y, 15, CCColorGPU, "cube.fill");
        CCText(scene, left + 20, y, 14, 2, CCLeft, CCWhite, "GPU");
        float edge = right;
        if (model->load) {
            CCLoadText(text, sizeof(text), model->graphics.load);
            CCText(scene, edge, y, 17, 2, CCRight,
                   model->graphics.load < 0 ? CCGray : CCLoadColor(model->graphics.load), text);
            edge -= 52;
        }
        if (model->clock) {
            CCClockText(text, sizeof(text), &model->graphics);
            bool number = model->graphics.mhz > 0;
            if (number) CCText(scene, edge, y + 1, 9, 1, CCRight, CCGray, "MHz");
            CCText(scene, number ? edge - 23 : edge, y, 15, 2, CCRight, number ? CCWhite : CCFaint, text);
        }
        y += 14;
        if (model->bars) {
            y += 3;
            CCMeter(scene, left, y, right - left, 5, model->graphics.load, CCColorGPU);
            y += 9;
        }
        if (model->clock && model->topGPU > 0) {
            y = CCClusterCaption(scene, model, "Đồ hoạ", model->topGPU, left, right, y + 4) - 5;
        }
        scene->ops[card].h = y - top;
        y += 6;
    }

    const float gap = 6, half = (Width - 2 * Margin - gap) / 2, tall = 35;
    bool second = false;
    for (int i = 0; i < model->tileCount; i++) {
        const CCTile *tile = &model->tiles[i];
        bool alone = !second && (tile->wide || i == model->tileCount - 1 || tile[1].wide);
        float x = second ? Margin + half + gap : Margin;
        CCBox(scene, CCOpCard, x, y, alone ? Width - 2 * Margin : half, tall, 10, CCCardColor);
        CCIcon(scene, x + 15, y + tall / 2, 14, tile->color, tile->icon);
        CCText(scene, x + 28, y + 11, 8.5f, 1, CCLeft, CCGray, tile->label);
        CCText(scene, x + 28, y + 24, 11.5f, 2, CCLeft, CCWhite, tile->value);
        if (scene->count <= CCMaxOps) scene->ops[scene->count - 1].w = (alone ? Width - 2 * Margin : half) - 34;
        if (second || alone) y += tall + gap;
        second = !second && !alone;
    }
    if (scene->count == 0) {
        CCText(scene, Width / 2, y + 12, 11, 1, CCCenter, CCGray, "Chưa bật thông số nào");
        y += 24 + gap;
    }
    scene->height = y - gap + Margin;
}

// One line. Every number has a slot of its own width, so nothing moves when a
// digit is gained or lost.
static float CCCompactItem(CCScene *scene, const CCModel *model, const CCCoreRow *row, const char *name, float x,
                           float y, unsigned color) {
    char text[24];
    if (name[0]) {
        CCText(scene, x, y, 12, 2, CCLeft, color, name);
        x += 13;
    }
    if (model->clock) {
        CCClockText(text, sizeof(text), row);
        x += 33;
        CCText(scene, x, y, 13, 2, CCRight, row->mhz > 0 ? CCWhite : CCGray, text);
    }
    if (model->load) {
        CCLoadText(text, sizeof(text), row->load);
        x += 33;
        CCText(scene, x, y, 11, 2, CCRight, row->load < 0 ? CCGray : CCLoadColor(row->load), text);
    }
    return x + 11;
}

static void CCLayoutCompact(const CCModel *model, CCScene *scene) {
    const float y = 15;
    float x = 12;
    bool numbers = model->clock || model->load;
    if (model->cpu && numbers) {
        CCIcon(scene, x + 7, y, 14, CCColorE, "cpu.fill");
        x = CCCompactItem(scene, model, &model->performance, "P", x + 20, y, CCColorP);
        x = CCCompactItem(scene, model, &model->efficiency, "E", x, y, CCColorE);
    }
    if (model->gpu && numbers) {
        if (scene->count > 0) {
            CCBox(scene, CCOpBar, x - 3, y - 7, 1, 14, 0.5f, CCTrack);
            x += 5;
        }
        CCIcon(scene, x + 7, y, 14, CCColorGPU, "cube.fill");
        x = CCCompactItem(scene, model, &model->graphics, "", x + 16, y, CCColorGPU);
    }
    if (scene->count == 0) {
        CCIcon(scene, x + 7, y, 14, CCColorE, "cpu.fill");
        CCText(scene, x + 20, y, 12, 2, CCLeft, CCWhite, "CoreClock");
        x += 96;
    }
    scene->width = x;
    scene->height = 30;
}

static void CCLayout(const CCModel *model, CCScene *scene) {
    scene->count = 0;
    if (model->compact) CCLayoutCompact(model, scene);
    else CCLayoutFull(model, scene);
}
