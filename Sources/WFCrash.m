// WA15Fix - WFCrash.m
// Signal handler code below only uses async-signal-safe operations
// (open/write/close, reading pre-built tables). Everything that allocates is
// prepared beforehand.
//
// SPDX-License-Identifier: MIT

#import "WFCrash.h"
#import "WFConfig.h"
#import "WFLog.h"
#import "WFMatch.h"
#import "WFRuntime.h"

#include <dlfcn.h>
#include <fcntl.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <pthread.h>
#include <signal.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/sysctl.h>
#include <sys/ucontext.h>
#include <time.h>
#include <unistd.h>

#define WF_PENDING_FILE "pending-crash.txt"
#define WF_KEEP_CRASHES 5
#define WF_MAX_IMAGES 4096
#define WF_MAX_FRAMES 40

typedef struct {
    uintptr_t start;
    uintptr_t end;
    const char *name; // last path component, owned by dyld
    uint8_t kind;     // 0 system, 1 WhatsApp, 2 WA15Fix, 3 other (tweak)
} WFImageRange;

static WFImageRange sImages[WF_MAX_IMAGES];
static _Atomic int sImageCount;
static char sPendingPath[1024];
static char sHeader[1024];
static char sTweaks[1536];
static const char *volatile sStage = "not started";
static struct sigaction sPrevious[NSIG];
static NSUncaughtExceptionHandler *sPreviousExceptionHandler;
static char sAppDir[1024];
static BOOL sInstalled;

static const int kSignals[] = {SIGSEGV, SIGBUS, SIGILL, SIGFPE, SIGABRT, SIGTRAP};

void WFCrashSetStage(const char *stage) {
    sStage = stage;
}

// ---------------------------------------------------------------------------
// Image table (built outside signal context)
// ---------------------------------------------------------------------------

static void wf_crash_add_image(const struct mach_header *mh, intptr_t slide) {
    (void)slide;
    if (!mh || mh->magic != MH_MAGIC_64) return;
    int idx = atomic_load(&sImageCount);
    if (idx >= WF_MAX_IMAGES) return;

    const struct mach_header_64 *h = (const struct mach_header_64 *)mh;
    uint64_t textSize = 0;
    const uint8_t *cmd = (const uint8_t *)(h + 1);
    for (uint32_t i = 0; i < h->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cmd;
        if (lc->cmdsize == 0) break;
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (strncmp(seg->segname, "__TEXT", 16) == 0) textSize = seg->vmsize;
        }
        cmd += lc->cmdsize;
    }
    if (!textSize) return;

    Dl_info info;
    const char *path = (dladdr(mh, &info) && info.dli_fname) ? info.dli_fname : NULL;
    const char *slash = path ? strrchr(path, '/') : NULL;
    uint8_t kind = 3;
    if (path && sAppDir[0] && strstr(path, sAppDir)) kind = 1;
    else if (path && strstr(path, "/WA15Fix.dylib")) kind = 2;
    else if (WFAddressIsInSharedCache(mh) || (path && (strncmp(path, "/System/", 8) == 0 || strncmp(path, "/usr/lib/", 9) == 0))) kind = 0;

    sImages[idx] = (WFImageRange){(uintptr_t)mh, (uintptr_t)mh + (uintptr_t)textSize, slash ? slash + 1 : (path ?: "?"), kind};
    atomic_store(&sImageCount, idx + 1);
}

static const WFImageRange *wf_find_image(uintptr_t a) {
    int n = atomic_load(&sImageCount);
    for (int i = 0; i < n; i++) {
        if (a >= sImages[i].start && a < sImages[i].end) return &sImages[i];
    }
    return NULL;
}

// ---------------------------------------------------------------------------
// Async-signal-safe writers
// ---------------------------------------------------------------------------

static void w_str(int fd, const char *s) {
    if (s) write(fd, s, strlen(s));
}

static void w_hex(int fd, uint64_t v) {
    char b[20];
    int n = 0;
    char tmp[16];
    do {
        tmp[n++] = "0123456789abcdef"[v & 0xf];
        v >>= 4;
    } while (v && n < 16);
    b[0] = '0';
    b[1] = 'x';
    for (int i = 0; i < n; i++) b[2 + i] = tmp[n - 1 - i];
    write(fd, b, (size_t)(2 + n));
}

static void w_dec(int fd, long v) {
    char tmp[24];
    int n = 0;
    BOOL neg = v < 0;
    unsigned long u = neg ? (unsigned long)(-v) : (unsigned long)v;
    do {
        tmp[n++] = (char)('0' + (u % 10));
        u /= 10;
    } while (u && n < 22);
    if (neg) tmp[n++] = '-';
    char out[24];
    for (int i = 0; i < n; i++) out[i] = tmp[n - 1 - i];
    write(fd, out, (size_t)n);
}

// Writes "Image + 0xoffset" or a NULL-ish marker; never a raw heap/stack address.
static BOOL w_addr(int fd, uintptr_t a) {
    a = WFStripPtr((const void *)a);
    if (a < 0x10000) {
        w_hex(fd, a);
        w_str(fd, " (NULL or near-NULL)");
        return NO;
    }
    const WFImageRange *img = wf_find_image(a);
    if (!img) {
        w_str(fd, "<not in a loaded image>");
        return NO;
    }
    w_str(fd, img->name);
    w_str(fd, " + ");
    w_hex(fd, a - img->start);
    if (img->kind == 2) w_str(fd, "   <-- WA15Fix");
    return img->kind == 2;
}

static const char *wf_signal_name(int sig) {
    switch (sig) {
        case SIGSEGV: return "SIGSEGV (bad memory access)";
        case SIGBUS: return "SIGBUS (bad memory access)";
        case SIGILL: return "SIGILL (illegal instruction)";
        case SIGFPE: return "SIGFPE (arithmetic)";
        case SIGABRT: return "SIGABRT (abort)";
        case SIGTRAP: return "SIGTRAP (trap / Swift runtime error)";
        default: return "signal";
    }
}

static void w_common_header(int fd) {
    w_str(fd, "\n==== WA15Fix crash report ====\n");
    w_str(fd, sHeader);
    w_str(fd, "time (unix): ");
    w_dec(fd, (long)time(NULL));
    w_str(fd, "\nWA15Fix stage: ");
    w_str(fd, sStage);
    w_str(fd, "\ninjected tweaks: ");
    w_str(fd, sTweaks[0] ? sTweaks : "none besides WA15Fix");
    w_str(fd, "\nthread: ");
    w_str(fd, pthread_main_np() ? "main" : "background");
    w_str(fd, "\n");
}

// ---------------------------------------------------------------------------
// Signal handler
// ---------------------------------------------------------------------------

static void wf_chain(int sig, siginfo_t *info, void *uc) {
    struct sigaction *prev = &sPrevious[sig];
    if ((prev->sa_flags & SA_SIGINFO) && prev->sa_sigaction) {
        prev->sa_sigaction(sig, info, uc);
        return;
    }
    if (!(prev->sa_flags & SA_SIGINFO) && prev->sa_handler != SIG_DFL && prev->sa_handler != SIG_IGN && prev->sa_handler) {
        prev->sa_handler(sig);
        return;
    }
    // Default action: restore it; returning re-executes the faulting
    // instruction (or abort() re-raises) and the system crash reporter runs.
    signal(sig, SIG_DFL);
}

static void wf_signal_handler(int sig, siginfo_t *info, void *ucv) {
    static volatile sig_atomic_t entered = 0;
    if (!entered) {
        entered = 1;
        int fd = open(sPendingPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
        if (fd >= 0) {
            BOOL ours = NO;
            w_common_header(fd);
            w_str(fd, "signal: ");
            w_str(fd, wf_signal_name(sig));
            w_str(fd, " code ");
            w_dec(fd, info ? info->si_code : 0);
            if (sig == SIGSEGV || sig == SIGBUS) {
                w_str(fd, "\nfault address: ");
                w_addr(fd, info ? (uintptr_t)info->si_addr : 0);
            }
            ucontext_t *uc = (ucontext_t *)ucv;
            if (uc && uc->uc_mcontext) {
                uintptr_t pc = (uintptr_t)__darwin_arm_thread_state64_get_pc(uc->uc_mcontext->__ss);
                uintptr_t lr = (uintptr_t)__darwin_arm_thread_state64_get_lr(uc->uc_mcontext->__ss);
                uintptr_t fp = (uintptr_t)__darwin_arm_thread_state64_get_fp(uc->uc_mcontext->__ss);
                w_str(fd, "\ncrashed at (pc): ");
                ours |= w_addr(fd, pc);
                w_str(fd, "\ncalled from (lr): ");
                ours |= w_addr(fd, lr);
                w_str(fd, "\nbacktrace:\n");

                pthread_t self = pthread_self();
                uintptr_t top = (uintptr_t)pthread_get_stackaddr_np(self);
                uintptr_t low = top - (uintptr_t)pthread_get_stacksize_np(self);
                for (int i = 0; i < WF_MAX_FRAMES && fp; i++) {
                    if (fp < low || fp + 16 > top || (fp & 0xf)) break;
                    uintptr_t next = ((uintptr_t *)fp)[0];
                    uintptr_t ret = ((uintptr_t *)fp)[1];
                    if (!ret) break;
                    w_str(fd, "  #");
                    w_dec(fd, i);
                    w_str(fd, " ");
                    ours |= w_addr(fd, ret);
                    w_str(fd, "\n");
                    if (next <= fp) break;
                    fp = next;
                }
            }
            w_str(fd, ours ? "WA15Fix frames: YES\n" : "WA15Fix frames: no\n");
            close(fd);
        }
    }
    wf_chain(sig, info, ucv);
}

// ---------------------------------------------------------------------------
// Uncaught Objective-C exceptions
// ---------------------------------------------------------------------------

static void wf_exception_handler(NSException *e) {
    int fd = open(sPendingPath, O_WRONLY | O_CREAT | O_APPEND, 0644);
    if (fd >= 0) {
        BOOL ours = NO;
        w_common_header(fd);
        w_str(fd, "uncaught exception: ");
        w_str(fd, e.name.UTF8String ?: "?");
        w_str(fd, "\nreason (redacted): ");
        char reason[512];
        strlcpy(reason, e.reason.UTF8String ?: "", sizeof(reason));
        w_str(fd, WFRedactInPlace(reason));
        w_str(fd, "\nbacktrace:\n");
        NSArray<NSNumber *> *stack = e.callStackReturnAddresses;
        NSUInteger n = MIN(stack.count, (NSUInteger)WF_MAX_FRAMES);
        for (NSUInteger i = 0; i < n; i++) {
            w_str(fd, "  #");
            w_dec(fd, (long)i);
            w_str(fd, " ");
            ours |= w_addr(fd, (uintptr_t)stack[i].unsignedLongLongValue);
            w_str(fd, "\n");
        }
        w_str(fd, ours ? "WA15Fix frames: YES\n" : "WA15Fix frames: no\n");
        close(fd);
    }
    if (sPreviousExceptionHandler) sPreviousExceptionHandler(e);
}

// ---------------------------------------------------------------------------

static void wf_refresh_tweak_list(void) {
    char buf[sizeof(sTweaks)];
    buf[0] = '\0';
    int n = atomic_load(&sImageCount);
    for (int i = 0; i < n; i++) {
        if (sImages[i].kind != 3) continue;
        const char *name = sImages[i].name;
        const char *dot = strrchr(name, '.');
        if (!dot || strcmp(dot, ".dylib") != 0) continue;
        if (strncmp(name, "lib", 3) == 0 || strncmp(name, "systemhook", 10) == 0) continue; // jailbreak infrastructure
        if (buf[0]) strlcat(buf, ", ", sizeof(buf));
        strlcat(buf, name, sizeof(buf));
    }
    memcpy(sTweaks, buf, sizeof(sTweaks)); // short race with a crash at worst prints a mixed list
}

BOOL WFCrashCollectPrevious(void) {
    NSString *dir = WFLogDirectory();
    if (!dir) return NO;
    NSFileManager *fm = [NSFileManager defaultManager];
    NSString *pending = [dir stringByAppendingPathComponent:@WF_PENDING_FILE];
    if (![fm fileExistsAtPath:pending]) return NO;

    NSString *text = [NSString stringWithContentsOfFile:pending encoding:NSUTF8StringEncoding error:nil] ?: @"";
    BOOL ours = [text containsString:@"WA15Fix frames: YES"];
    NSString *signalLine = nil;
    for (NSString *line in [text componentsSeparatedByString:@"\n"]) {
        if ([line hasPrefix:@"signal: "] || [line hasPrefix:@"uncaught exception: "]) {
            signalLine = line;
            break;
        }
    }
    NSString *archived = [NSString stringWithFormat:@"crash-%ld.txt", (long)time(NULL)];
    [fm moveItemAtPath:pending toPath:[dir stringByAppendingPathComponent:archived] error:nil];

    NSArray<NSString *> *crashes = [[[fm contentsOfDirectoryAtPath:dir error:nil]
        filteredArrayUsingPredicate:[NSPredicate predicateWithFormat:@"SELF BEGINSWITH 'crash-' AND SELF ENDSWITH '.txt'"]]
        sortedArrayUsingSelector:@selector(compare:)];
    for (NSInteger i = 0; i + WF_KEEP_CRASHES < (NSInteger)crashes.count; i++) {
        [fm removeItemAtPath:[dir stringByAppendingPathComponent:crashes[(NSUInteger)i]] error:nil];
    }
    WFLog(@"PREVIOUS LAUNCH CRASHED: %@; WA15Fix involved: %@; details saved in %@ (please attach it to a bug report)",
          signalLine ?: @"(no details)", ours ? @"YES" : @"no", archived);
    return ours;
}

void WFCrashInstall(NSOperatingSystemVersion realOS, const char *profileName) {
    if (sInstalled) return;
    NSString *dir = WFLogDirectory();
    if (!dir) {
        WFLog(@"crash diagnostics: no cache folder, not installed");
        return;
    }
    strlcpy(sPendingPath, [dir stringByAppendingPathComponent:@WF_PENDING_FILE].fileSystemRepresentation, sizeof(sPendingPath));
    NSString *bundle = [[NSBundle mainBundle] bundlePath];
    snprintf(sAppDir, sizeof(sAppDir), "%s/", bundle.lastPathComponent.fileSystemRepresentation ?: "WhatsApp.app");

    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    char model[64] = {0};
    size_t len = sizeof(model) - 1;
    if (sysctlbyname("hw.machine", model, &len, NULL, 0) != 0) strlcpy(model, "?", sizeof(model));
#if defined(THEOS_PACKAGE_SCHEME_ROOTHIDE)
    const char *scheme = "RootHide";
#elif defined(THEOS_PACKAGE_SCHEME_ROOTLESS)
    const char *scheme = "rootless";
#else
    const char *scheme = "rootful";
#endif
    snprintf(sHeader, sizeof(sHeader),
             "WA15Fix %s (%s package)\nWhatsApp %s (%s)\niOS %ld.%ld.%ld on %s\nprofile: %s\n", WF_TWEAK_VERSION, scheme,
             [info[@"CFBundleShortVersionString"] UTF8String] ?: "?", [info[@"CFBundleVersion"] UTF8String] ?: "?",
             (long)realOS.majorVersion, (long)realOS.minorVersion, (long)realOS.patchVersion, model, profileName ?: "?");

    _dyld_register_func_for_add_image(wf_crash_add_image);
    wf_refresh_tweak_list();
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        wf_refresh_tweak_list();
    });

    for (size_t i = 0; i < sizeof(kSignals) / sizeof(kSignals[0]); i++) {
        struct sigaction sa;
        memset(&sa, 0, sizeof(sa));
        sa.sa_sigaction = wf_signal_handler;
        sa.sa_flags = SA_SIGINFO;
        sigemptyset(&sa.sa_mask);
        sigaction(kSignals[i], &sa, &sPrevious[kSignals[i]]);
    }
    sPreviousExceptionHandler = NSGetUncaughtExceptionHandler();
    NSSetUncaughtExceptionHandler(wf_exception_handler);
    sInstalled = YES;
    WFLog(@"crash diagnostics installed (signals + uncaught exceptions; image+offset backtraces only, no user data)");
}
