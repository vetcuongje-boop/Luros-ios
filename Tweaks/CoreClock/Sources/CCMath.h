// SPDX-License-Identifier: MIT
//
// The arithmetic behind the readings: plain C, no Apple API, so it runs under
// tools/test.sh on any machine.
#pragma once
#include <stdbool.h>
#include <stdlib.h>
#include <string.h>

enum { CCMaxStates = 64, CCMaxCores = 16 };

typedef enum { CCKindNone = 0, CCKindE, CCKindP } CCKind;

typedef struct {
    double mhz;     // average while running; 0 idle all along; -1 not known
    double active;  // 0...1, share of the interval spent running
} CCReading;

typedef struct {
    double mhz[CCMaxStates];
    int count;
} CCTable;

// A pmgr table is pairs of little-endian uint32 (frequency, voltage), in Hz or
// kHz. Some tables hold a clock period instead; those, and anything else that
// does not read as an ascending list of frequencies, are refused whole.
static CCTable CCDecodeTable(const unsigned char *bytes, size_t length) {
    CCTable table = {.count = 0}, refused = {.count = 0};
    unsigned int raw[CCMaxStates], largest = 0;
    int count = 0;
    for (size_t at = 0; at + 8 <= length; at += 8) {
        unsigned int value = (unsigned int)bytes[at] | (unsigned int)bytes[at + 1] << 8 |
                             (unsigned int)bytes[at + 2] << 16 | (unsigned int)bytes[at + 3] << 24;
        if (value == 0) continue;  // the "off" entry a GPU table starts with
        if (count == CCMaxStates) return refused;
        raw[count++] = value;
        if (value > largest) largest = value;
    }
    double divisor;
    if (largest >= 100000000u) divisor = 1e6;
    else if (largest >= 300000u && largest <= 6000000u) divisor = 1e3;
    else return refused;
    for (int i = 0; i < count; i++) {
        double mhz = raw[i] / divisor;
        if (mhz < 50 || mhz > 6000 || (i > 0 && mhz < table.mhz[i - 1])) return refused;
        table.mhz[i] = mhz;
    }
    table.count = count;
    return table;
}

static bool CCStateIsIdle(const char *name) {
    return strncmp(name, "IDLE", 4) == 0 || strcmp(name, "OFF") == 0 || strcmp(name, "DOWN") == 0;
}

// The n-th running state is the n-th entry of the table.
static CCReading CCAverage(const long long *residency, const bool *idle, int count, const CCTable *table) {
    double all = 0, running = 0, unplaced = 0, weighted = 0;
    int entry = 0;
    for (int i = 0; i < count; i++) {
        double time = residency[i] > 0 ? (double)residency[i] : 0;
        all += time;
        if (idle[i]) continue;
        running += time;
        if (entry < table->count) weighted += time * table->mhz[entry];
        else unplaced += time;
        entry++;
    }
    if (all <= 0) return (CCReading){-1, 0};
    if (running <= 0) return (CCReading){0, 0};
    // Time in a state the table does not cover would make the average a guess.
    if (unplaced > running * 0.01) return (CCReading){-1, running / all};
    return (CCReading){weighted / (running - unplaced), running / all};
}

// ECPU0, PCPU010, EACC_CPU2, PACC0_CPU1... The CPM and DTL channels are other
// views of the same clusters.
static CCKind CCKindOfChannel(const char *name) {
    if (strstr(name, "CPM") || strstr(name, "DTL") || strstr(name, "IDLE")) return CCKindNone;
    if (strstr(name, "PCPU") || strncmp(name, "PACC", 4) == 0) return CCKindP;
    if (strstr(name, "ECPU") || strncmp(name, "EACC", 4) == 0) return CCKindE;
    return CCKindNone;
}

static int CCTrailingNumber(const char *name) {
    size_t length = strlen(name), start = length;
    while (start > 0 && name[start - 1] >= '0' && name[start - 1] <= '9') start--;
    return start == length ? -1 : atoi(name + start);
}

// Readings of several channels as one, each weighted by its running time.
static CCReading CCCombine(const CCReading *readings, int count) {
    double weighted = 0, running = 0, active = 0;
    if (count <= 0) return (CCReading){-1, 0};
    for (int i = 0; i < count; i++) {
        if (readings[i].mhz < 0) return (CCReading){-1, 0};
        weighted += readings[i].mhz * readings[i].active;
        running += readings[i].active;
        active += readings[i].active / count;
    }
    return (CCReading){running > 0 ? weighted / running : 0, active};
}
