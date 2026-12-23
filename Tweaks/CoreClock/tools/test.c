// The arithmetic, and the panel as a list of drawing operations for preview.py.
#include <assert.h>

#include "../Sources/CCLayout.h"
#include "../Sources/CCPower.h"

#define NEAR(a, b) assert(fabs((a) - (b)) < 1e-6)

static size_t Table(unsigned char *out, const unsigned *raw, int count) {
    for (int i = 0; i < count; i++) memcpy(out + 8 * i, (unsigned[]){raw[i], 700}, 8);
    return 8 * (size_t)count;
}

static void Arithmetic(void) {
    unsigned char b[1024];
    unsigned hz[] = {0, 300000000, 1200000000, 2490000000u}, khz[] = {300000, 1200000, 2490000};
    unsigned period[] = {5243, 1311, 632}, falling[] = {2490000000u, 300000000}, many[70];
    CCTable t = CCDecodeTable(b, Table(b, hz, 4));
    assert(t.count == 3);
    NEAR(t.mhz[2], 2490);
    t = CCDecodeTable(b, Table(b, khz, 3));
    assert(t.count == 3);
    NEAR(t.mhz[0], 300);
    assert(CCDecodeTable(b, Table(b, period, 3)).count == 0);
    assert(CCDecodeTable(b, Table(b, falling, 2)).count == 0);
    assert(CCDecodeTable(NULL, 0).count == 0 && CCDecodeTable(b, 7).count == 0);
    for (unsigned i = 0; i < 70; i++) many[i] = 300000000 + i;
    assert(CCDecodeTable(b, Table(b, many, 70)).count == 0);

    long long mixed[] = {500, 0, 250, 250, 0}, asleep[] = {900, 100, 0, 0, 0}, nothing[5] = {0};
    bool idle[] = {1, 1, 0, 0, 0};
    CCReading r = CCAverage(mixed, idle, 5, &t);
    NEAR(r.mhz, 750);
    NEAR(r.active, 0.5);
    assert(CCAverage(asleep, idle, 5, &t).mhz == 0 && CCAverage(nothing, idle, 5, &t).mhz == -1);
    CCTable none = {.count = 0};
    assert(CCAverage(mixed, idle, 5, &none).mhz == -1);

    assert(CCStateIsIdle("IDLE") && CCStateIsIdle("OFF") && !CCStateIsIdle("V0P6"));
    assert(CCKindOfChannel("ECPU0") == CCKindE && CCKindOfChannel("PCPU010") == CCKindP);
    assert(CCKindOfChannel("PACC0_CPU1") == CCKindP && CCKindOfChannel("PCPM") == CCKindNone);
    assert(CCTrailingNumber("PCPU010") == 10 && CCTrailingNumber("ECPU") == -1);
    CCReading three[] = {{1000, .25}, {2000, .75}, {0, 0}};
    r = CCCombine(three, 3);
    NEAR(r.mhz, 1750);
    NEAR(r.active, 1.0 / 3);
    three[2].mhz = -1;
    assert(CCCombine(three, 3).mhz == -1 && CCCombine(three, 0).mhz == -1);
}

static void Power(void) {
    CCPowerRequest r = CCUnpackRequest(CCPackRequest((CCPowerRequest){CCModeSaver, 40}));
    assert(r.mode == CCModeSaver && r.cpu == 40);
    r = CCUnpackRequest(CCPackRequest((CCPowerRequest){CCModeGame, 500}));
    assert(r.mode == CCModeGame && r.cpu == 100);
    r = CCUnpackRequest(CCPackRequest((CCPowerRequest){CCModeForce, -3}));
    assert(r.mode == CCModeForce && r.cpu == CCLowestPercent);
    assert(CCPackRequest((CCPowerRequest){CCModeNormal, 40}) == 0 && CCPackRequest((CCPowerRequest){7, 40}) == 0);
    uint64_t junk[] = {0, 4, 255, ~0ull, 1ull << 40 | 1};
    for (int i = 0; i < 5; i++) assert(CCUnpackRequest(junk[i]).mode == CCModeNormal);

    CCPowerStatus s = CCUnpackStatus(CCPackStatus((CCPowerStatus){CCPowerReady | CCPowerPackage, CCModeGame, 4369}));
    assert(s.flags == (CCPowerReady | CCPowerPackage) && s.mode == CCModeGame && s.cpu == 4369);

    CCLimits l = CCLimitsFor((CCPowerRequest){CCModeSaver, 40}, true);
    assert(l.ceiling == 40 && l.floor == 0);
    for (int mode = CCModeGame; mode <= CCModeForce; mode++) {
        l = CCLimitsFor((CCPowerRequest){(CCMode)mode, 90}, false);
        assert(l.ceiling == 101 && l.floor == 90);
        l = CCLimitsFor((CCPowerRequest){(CCMode)mode, 90}, true);
        assert(l.ceiling == 101 && l.floor == 0);
    }

    // A chip whose clock follows its power, held at every clock there is to
    // choose, with a heavy and a light task: it settles there and stays.
    for (double clock = 1000; clock <= 2400; clock += 100) {
        for (double need = 60; need <= 200; need += 70) {  // percent for the full clock
            int percent = CCFirstPercent(clock, 2496);
            double mhz = 0;
            for (int i = 0; i < 60; i++) {
                mhz = 2496 * fmin(1, pow(percent / need, 1 / 2.5));
                if (i > 40) assert(fabs(mhz - clock) < clock * 0.05 || (percent == 100 && mhz < clock) || percent == 10);
                percent = CCNextPercent(percent, mhz, 1, clock);
            }
        }
    }
    assert(CCNextPercent(40, 0, 0, 1400) == 40 && CCNextPercent(40, 700, 0.2, 1400) == 40);
    assert(CCNextPercent(40, 1500, 0.2, 1400) < 40 && CCNextPercent(10, 2400, 1, 600) == 10);
    unsigned bins[5] = {1, 0, 5, 3, 0}, none[5] = {0};
    NEAR(CCMedianBin(bins, 5), 2.5);
    NEAR(CCMedianBin(none, 5), -1);

    assert(!CCTooHot(false, 44.9, 20) && CCTooHot(false, 45, 0) && CCTooHot(false, 30, 30));
    assert(CCTooHot(true, 43, 0) && CCTooHot(true, 30, 20) && !CCTooHot(true, 41.9, 10));
    // One of the two not known: the other decides. Neither: too hot.
    assert(!CCTooHot(false, -100, 0) && CCTooHot(false, -100, 30) && !CCTooHot(false, 40, -1));
    assert(CCTooHot(false, 45, -1) && CCTooHot(false, -100, -1) && !CCTooHot(true, 40, -1));
}

static void Print(const char *name, const CCModel *model) {
    CCScene scene;
    CCLayout(model, &scene);
    assert(scene.count < CCMaxOps && scene.width > 0 && scene.height > 0);
    printf("scene\t%s\t%g\t%g\n", name, scene.width, scene.height);
    for (int i = 0; i < scene.count; i++) {
        CCOp *o = &scene.ops[i];
        printf("%d\t%g\t%g\t%g\t%g\t%g\t%d\t%d\t%08x\t%s\n", o->kind, o->x, o->y, o->w, o->h, o->size, o->weight,
               o->align, o->color, o->text);
    }
}

int main(void) {
    Arithmetic();
    Power();
    CCModel m = {.cpu = 1, .coreRows = 1, .gpu = 1, .clock = 1, .load = 1, .bars = 1, .device = 1,
                 .coreCount = 6, .cpuLoad = .53, .topE = 1587, .topP = 2490, .topGPU = 1128,
                 .model = "iPhone XS Max", .chip = "A12 Bionic", .system = "iOS 16.3 · bật 12 ngày 23 giờ",
                 .efficiency = {"E", CCKindE, 1404, .63, 0}, .performance = {"P", CCKindP, 2206, .33, 0},
                 .graphics = {"GPU", CCKindNone, 321, .31, 0}};
    double mhz[] = {1405, 1394, 1411, 1471, 2174, 0}, load[] = {.65, .64, .64, 1, .35, 0};
    for (int i = 0; i < 6; i++) {
        m.cores[i] = (CCCoreRow){.kind = i < 4 ? CCKindE : CCKindP, .mhz = mhz[i], .load = load[i]};
        snprintf(m.cores[i].name, 8, "%c%d", i < 4 ? 'E' : 'P', i);
    }
    CCTile tiles[] = {{"thermometer", 0xFF7B72FF, "Nhiệt độ chip", "100.5 °C"},
                      {"battery.100", 0x4ADE80FF, "Pin", "82% · 31.5 °C"},
                      {"bolt.fill", 0xFACC15FF, "Công suất (sạc)", "+18.25 W"},
                      {"memorychip", 0x5AD8E6FF, "RAM", "2.91 / 3.73 GB"},
                      {"arrow.down.circle.fill", 0x4ADE80FF, "Tải xuống", "118.4 MB/s"},
                      {"arrow.up.circle.fill", 0xFFA657FF, "Tải lên", "36 KB/s"},
                      {"internaldrive.fill", 0xBE9BFFFF, "Bộ nhớ trống", "123.4 / 512 GB"}};
    memcpy(m.tiles, tiles, sizeof(tiles));
    m.tileCount = 7;
    Print("full", &m);
    memmove(m.tiles + 1, m.tiles, 7 * sizeof(CCTile));
    m.tiles[0] = (CCTile){"leaf.fill", 0x4ADE80FF, "Tiết kiệm pin", "P tối đa 1400 MHz", true};
    m.tileCount = 5;
    Print("saver", &m);
    memmove(m.tiles, m.tiles + 1, 7 * sizeof(CCTile));
    m.coreRows = 0, m.tileCount = 4, m.device = 0;
    Print("clusters", &m);
    m.coreRows = 1, m.clock = 0, m.tileCount = 0;
    Print("no-clock", &m);
    m.clock = 1, m.compact = 1;
    Print("compact", &m);
    m.load = 0;
    Print("compact-clock", &m);
    m.compact = 0, m.cpu = m.gpu = 0;
    Print("nothing", &m);
    return 0;
}
