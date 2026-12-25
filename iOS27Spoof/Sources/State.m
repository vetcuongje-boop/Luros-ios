// State lives in /var/tmp so installd (a root daemon) and the mobile Settings
// pane can both read and write it without sandbox or ownership problems.
#import "State.h"
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <notify.h>
#include <stdarg.h>
#include <os/lock.h>
#include <string.h>
#include <sys/stat.h>
#include <unistd.h>

NSString *const ISReloadNotification = @"com.lvc38.ios27spoof/reload";
static const char *const kISLogPath = "/var/tmp/com.lvc38.ios27spoof.log";
static const char *const kISAppsPath = "/var/tmp/com.lvc38.ios27spoof.apps";
static const char *const kISVersionPath = "/var/tmp/com.lvc38.ios27spoof.version";
#ifndef IS_VERSION
#define IS_VERSION "dev"
#endif
static const char *const kISStatePath = "/var/tmp/com.lvc38.ios27spoof.state";
static os_unfair_lock gLock = OS_UNFAIR_LOCK_INIT;
static BOOL gSeen = NO;
static ino_t gIno = 0;
static off_t gSize = 0;
static struct timespec gMtime = {0, 0};
static ISConfig gConfig = {YES, YES, NO, "27.0", "27.0.0", "27A1"};

void ISLog(NSString *fmt, ...) {
    // Pure C: safe to call from early-process constructors.
    va_list args;
    va_start(args, fmt);
    NSString *body = [[NSString alloc] initWithFormat:fmt arguments:args];
    va_end(args);
    time_t now = time(NULL);
    struct tm tm;
    gmtime_r(&now, &tm);
    char ts[16];
    strftime(ts, sizeof(ts), "%H:%M:%S", &tm);
    char line[1024];
    int n = snprintf(line, sizeof(line), "[%s %s] %s\n", ts, getprogname(),
                     body.UTF8String ?: "(null)");
    struct stat st;
    if (stat(kISLogPath, &st) == 0 && st.st_size > 12000) {
        ISClearLog();
    }
    int fd = open(kISLogPath, O_WRONLY | O_CREAT | O_APPEND | O_NOFOLLOW, 0666);
    if (fd >= 0) {
        fchmod(fd, 0666);
        write(fd, line, (size_t)(n > 0 ? (n < (int)sizeof(line) ? n : (int)sizeof(line)) : 0));
        close(fd);
    }
}

void ISClearLog(void) {
    int fd = open(kISLogPath, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0666);
    if (fd >= 0) {
        fchmod(fd, 0666);
        close(fd);
    }
}

void ISMarkVersion(void) {
    int fd = open(kISVersionPath, O_WRONLY | O_CREAT | O_TRUNC | O_NOFOLLOW, 0666);
    if (fd >= 0) {
        fchmod(fd, 0666);
        write(fd, IS_VERSION, strlen(IS_VERSION));
        close(fd);
    }
}

NSString *ISRunningVersion(void) {
    int fd = open(kISVersionPath, O_RDONLY | O_NOFOLLOW);
    if (fd < 0) return @"(chưa nạp)";
    char buf[32] = {0};
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    return n > 0 ? [NSString stringWithUTF8String:buf] : @"(chưa nạp)";
}

static void ISCopyLine(const char *src, char *dst, size_t cap) {
    size_t n = 0;
    while (*src && *src != '\n' && n + 1 < cap) dst[n++] = *src++;
    dst[n] = '\0';
}

static int ISOpenState(int flags) {
    int fd = open(kISStatePath, flags | O_CLOEXEC | O_NOFOLLOW, 0666);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_nlink != 1) {
        close(fd);
        return -1;
    }
    return fd;
}

static void ISRefreshLocked(void) {
    struct stat st;
    if (stat(kISStatePath, &st) != 0) return;
    if (gSeen && st.st_ino == gIno && st.st_size == gSize &&
        st.st_mtimespec.tv_sec == gMtime.tv_sec &&
        st.st_mtimespec.tv_nsec == gMtime.tv_nsec) {
        return;
    }
    int fd = ISOpenState(O_RDONLY);
    if (fd < 0) return;
    char buf[512] = {0};
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return;
    const char *p[6];
    p[0] = buf;
    for (int i = 1; i < 6; i++) {
        p[i] = strchr(p[i - 1], '\n');
        p[i] = p[i] ? p[i] + 1 : "";
    }
    ISConfig cfg = gConfig;
    cfg.enabled = p[0][0] != '0';
    cfg.excludeSystem = p[1][0] != '0';
    if (p[5][0] == '\0' && p[4][0] != '\0') {
        // Legacy 5-line state (1.0-1.2): enabled, excludeSystem, version, kernel, build
        cfg.thirdParty = YES;
        ISCopyLine(p[2], cfg.version, sizeof(cfg.version));
        ISCopyLine(p[3], cfg.kernel, sizeof(cfg.kernel));
        ISCopyLine(p[4], cfg.build, sizeof(cfg.build));
    } else {
        cfg.thirdParty = p[2][0] != '0';
        ISCopyLine(p[3], cfg.version, sizeof(cfg.version));
        ISCopyLine(p[4], cfg.kernel, sizeof(cfg.kernel));
        ISCopyLine(p[5], cfg.build, sizeof(cfg.build));
    }
    if (cfg.version[0] == '\0') strcpy(cfg.version, "27.0");
    if (cfg.kernel[0] == '\0') strcpy(cfg.kernel, "27.0.0");
    if (cfg.build[0] == '\0') strcpy(cfg.build, "27A1");
    gConfig = cfg;
    gSeen = YES;
    gIno = st.st_ino;
    gSize = st.st_size;
    gMtime = st.st_mtimespec;
}

ISConfig ISLoadConfig(void) {
    os_unfair_lock_lock(&gLock);
    ISRefreshLocked();
    ISConfig cfg = gConfig;
    os_unfair_lock_unlock(&gLock);
    return cfg;
}

void ISSaveConfig(BOOL enabled, BOOL excludeSystem, BOOL thirdParty, NSString *version,
                  NSString *kernel, NSString *build) {
    const char *v = version.UTF8String ?: "27.0";
    const char *k = kernel.UTF8String ?: "27.0.0";
    const char *b = build.UTF8String ?: "27A1";
    char buf[256];
    int len = snprintf(buf, sizeof(buf), "%d\n%d\n%d\n%s\n%s\n%s\n",
                       enabled ? 1 : 0, excludeSystem ? 1 : 0, thirdParty ? 1 : 0, v, k, b);
    os_unfair_lock_lock(&gLock);
    int fd = ISOpenState(O_WRONLY | O_CREAT);
    if (fd >= 0) {
        ftruncate(fd, 0);
        fchmod(fd, 0666);
        BOOL ok = write(fd, buf, (size_t)len) == len;
        close(fd);
        (void)ok;
        gSeen = NO;
    }
    os_unfair_lock_unlock(&gLock);
    notify_post(ISReloadNotification.UTF8String);
}

NSString *ISReadLog(void) {
    FILE *f = fopen(kISLogPath, "r");
    if (!f) return @"(chưa có nhật ký)";
    fseek(f, 0, SEEK_END);
    long len = ftell(f);
    if (len < 0) { fclose(f); return @"(lỗi đọc nhật ký)"; }
    long take = len > 4000 ? 4000 : len;
    if (len > take) fseek(f, len - take, SEEK_SET);
    else fseek(f, 0, SEEK_SET);
    char *buf = (char *)malloc((size_t)take + 1);
    if (!buf) { fclose(f); return @"(hết bộ nhớ)"; }
    size_t n = fread(buf, 1, (size_t)take, f);
    buf[n] = '\0';
    fclose(f);
    NSString *out = [NSString stringWithUTF8String:buf] ?: @"(nhật ký lỗi mã hoá)";
    free(buf);
    return out;
}

static int ISOpenAppsFile(int flags) {
    int fd = open(kISAppsPath, flags | O_CLOEXEC | O_NOFOLLOW, 0666);
    if (fd < 0) return -1;
    struct stat st;
    if (fstat(fd, &st) != 0 || !S_ISREG(st.st_mode) || st.st_nlink != 1) {
        close(fd);
        return -1;
    }
    return fd;
}

NSArray<NSString *> *ISWhitelistedApps(void) {
    int fd = ISOpenAppsFile(O_RDONLY);
    if (fd < 0) return @[];
    char buf[16384] = {0};
    ssize_t n = read(fd, buf, sizeof(buf) - 1);
    close(fd);
    if (n <= 0) return @[];
    NSMutableArray *list = [NSMutableArray array];
    const char *p = buf;
    const char *end = buf + n;
    while (p < end) {
        const char *nl = memchr(p, '\n', (size_t)(end - p));
        size_t len = nl ? (size_t)(nl - p) : (size_t)(end - p);
        if (len > 0 && len < 256) {
            NSString *bid = [[NSString alloc] initWithBytes:p length:len encoding:NSUTF8StringEncoding];
            if (bid.length) [list addObject:bid];
        }
        if (!nl) break;
        p = nl + 1;
    }
    return list;
}

BOOL ISAppWhitelisted(NSString *bundleID) {
    if (bundleID.length == 0) return NO;
    for (NSString *item in ISWhitelistedApps()) {
        if ([item isEqualToString:bundleID]) return YES;
    }
    return NO;
}

void ISSetAppWhitelisted(NSString *bundleID, BOOL on) {
    if (bundleID.length == 0) return;
    NSMutableArray *list = [ISWhitelistedApps() mutableCopy];
    [list removeObject:bundleID];
    if (on) [list addObject:bundleID];
    NSString *text = [list count] ? [[list componentsJoinedByString:@"\n"] stringByAppendingString:@"\n"] : @"";
    int fd = ISOpenAppsFile(O_WRONLY | O_CREAT);
    if (fd < 0) return;
    ftruncate(fd, 0);
    fchmod(fd, 0666);
    write(fd, text.UTF8String, text.length);
    close(fd);
    notify_post(ISReloadNotification.UTF8String);
}

static NSString *ISMainBundleID(void) {
    CFBundleRef main = CFBundleGetMainBundle();
    if (!main) return @"";
    CFStringRef bid = CFBundleGetIdentifier(main);
    return bid ? (__bridge NSString *)bid : @"";
}

static NSString *ISExecutablePath(void) {
    uint32_t size = 0;
    _NSGetExecutablePath(NULL, &size);
    char *buf = (char *)malloc(size + 1);
    if (!buf) return @"";
    if (_NSGetExecutablePath(buf, &size) != 0) {
        free(buf);
        return @"";
    }
    NSString *path = [NSString stringWithUTF8String:buf];
    free(buf);
    return path ?: @"";
}

BOOL ISThirdPartyAllowed(void) {
    // Framework/API-level spoofing only goes into explicitly whitelisted
    // third-party apps, never into system daemons or SpringBoard.
    if (!ISProcessAllowed() || ISAppStoreProcess() || ISInstallDaemon()) return NO;
    NSString *bid = ISMainBundleID();
    return bid.length > 0 && ISAppWhitelisted(bid);
}

BOOL ISAppStoreProcess(void) {
    NSString *bid = ISMainBundleID();
    if ([bid isEqualToString:@"com.apple.AppStore"]) return YES;
    NSString *exe = ISExecutablePath();
    NSString *base = exe.lastPathComponent;
    return [base isEqualToString:@"AppStore"] ||
           [base isEqualToString:@"appstored"] ||
           [base isEqualToString:@"itunesstored"];
}

BOOL ISInstallDaemon(void) {
    NSString *exe = ISExecutablePath();
    return [exe.lastPathComponent isEqualToString:@"installd"];
}

BOOL ISProcessAllowed(void) {
    ISConfig cfg = ISLoadConfig();
    if (!cfg.enabled) return NO;
    // App Store and installd must always see the raised version so that
    // downloads and MinimumOSVersion checks accept newer apps.
    // App Store / appstored / installd are always spoofed so every app can be
    // downloaded at its full current version regardless of the per-app list.
    if (ISAppStoreProcess() || ISInstallDaemon()) return YES;
    NSString *bid = ISMainBundleID();
    if (bid.length == 0 || [bid hasPrefix:@"com.apple."]) return NO;
    return ISAppWhitelisted(bid);
}
