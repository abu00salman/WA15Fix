// WA15Fix - WFSafety.m
// SPDX-License-Identifier: MIT

#import "WFSafety.h"
#import "WFConfig.h"
#import "WFLog.h"
#import "WFRuntime.h"

#import <UIKit/UIKit.h>
#include <mach-o/dyld.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <sys/sysctl.h>

#define WF_GUARD_FILE @"launch-guard"
#define WF_GUARD_LIMIT 3
#define WF_STABLE_SECONDS 20

// ---------------------------------------------------------------------------
// Crash-loop guard
// ---------------------------------------------------------------------------

static NSInteger sPreviousCount = -1;

static NSString *wf_guard_path(void) {
    NSString *dir = WFLogDirectory();
    return dir ? [dir stringByAppendingPathComponent:WF_GUARD_FILE] : nil;
}

BOOL WFSafetyBeginLaunch(BOOL enabled, BOOL forceSafe) {
    NSString *path = wf_guard_path();
    if (!enabled || !path) return NO;
    NSInteger count = [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] integerValue];
    if (count < 0 || count > 1000) count = 0;
    sPreviousCount = count;
    BOOL safe = forceSafe || count >= WF_GUARD_LIMIT;
    [[NSString stringWithFormat:@"%ld", (long)(count + 1)] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    if (safe) {
        WFLog(@"SAFE MODE (%s): Swift inline hooks and the deep OS-version layer are disabled for this launch. "
              @"They are re-enabled automatically after one stable launch.",
              forceSafe ? "the previous crash involved WA15Fix" : "repeated early exits");
    }
    return safe;
}

void WFSafetyScheduleStableMarker(void) {
    NSString *path = wf_guard_path();
    if (!path) return;
    // Background launches (push, refresh) are often suspended and later killed
    // by iOS; that is not a crash, so such a launch is not counted.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(2 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        UIApplication *app = [UIApplication sharedApplication];
        if (sPreviousCount >= 0 && app && app.applicationState == UIApplicationStateBackground) {
            [[NSString stringWithFormat:@"%ld", (long)sPreviousCount] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
            WFLog(@"background launch: not counted by the crash-loop guard");
        }
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(WF_STABLE_SECONDS * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        [@"0" writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
        WFLog(@"launch marked stable (%d s)", WF_STABLE_SECONDS);
    });
}

// ---------------------------------------------------------------------------
// Conflicts
// ---------------------------------------------------------------------------

typedef struct {
    const char *needle; // lower-case substring of the dylib file name
    const char *name;
    const char *advice;
} WFKnownTweak;

static const WFKnownTweak kKnownTweaks[] = {
    {"dleasy", "DLEasy", "reported to stop WhatsApp working together with WA15Fix on iOS 15.4.1; disable it for WhatsApp"},
    {"watusi", "Watusi", "WhatsApp tweak that may hook the same version/update checks; if problems occur, disable it for WhatsApp"},
    {"appversionspoofer", "AppVersionSpoofer", "version spoofer; disable it for WhatsApp"},
    {"3dappversion", "3DAppVersionSpoofer", "version spoofer; disable it for WhatsApp"},
    {"fckzck", "FckZck", "changes WhatsApp's version checks; do not use together with WA15Fix"},
    {"blockwaupdates", "blockWAUpdates", "changes WhatsApp's update checks; do not use together with WA15Fix"},
    {"walegacy", "WALegacy", "changes WhatsApp's version checks; do not use together with WA15Fix"},
    {"axolotl", "Axolotl", "changes WhatsApp's version checks; do not use together with WA15Fix"},
    {"versionspoof", "a version spoofer", "disable it for WhatsApp"},
    {"iosversion", "an iOS-version tweak", "disable it for WhatsApp"},
    {"systemversion", "a system-version tweak", "disable it for WhatsApp"},
};

static BOOL wf_is_injected_tweak(const char *path) {
    if (!path) return NO;
    // Images inside the app bundle and Apple's system images are not tweaks.
    if (strstr(path, ".app/")) return NO;
    if (strncmp(path, "/System/", 8) == 0 || strncmp(path, "/usr/lib/", 9) == 0) return NO;
    const char *dot = strrchr(path, '.');
    return dot && strcmp(dot, ".dylib") == 0;
}

static void wf_log_conflicts(NSString *when) {
    uint32_t n = _dyld_image_count();
    NSMutableArray<NSString *> *tweaks = [NSMutableArray array];
    NSUInteger found = 0;
    for (uint32_t i = 0; i < n; i++) {
        const char *p = _dyld_get_image_name(i);
        if (!wf_is_injected_tweak(p)) continue;
        NSString *file = [[NSString stringWithUTF8String:p] lastPathComponent];
        NSString *lower = file.lowercaseString;
        if ([lower hasPrefix:@"wa15fix"]) continue;
        // Jailbreak infrastructure, not tweaks.
        if ([lower hasPrefix:@"libsubstrate"] || [lower hasPrefix:@"libellekit"] || [lower hasPrefix:@"libroothide"] ||
            [lower hasPrefix:@"systemhook"] || [lower hasPrefix:@"tweakloader"] || [lower hasPrefix:@"libinjector"] ||
            [lower hasPrefix:@"libhooker"] || [lower hasPrefix:@"libblackjack"] || [lower hasPrefix:@"libroot"]) {
            continue;
        }
        [tweaks addObject:file];
        for (size_t k = 0; k < sizeof(kKnownTweaks) / sizeof(kKnownTweaks[0]); k++) {
            if ([lower containsString:[NSString stringWithUTF8String:kKnownTweaks[k].needle]]) {
                WFLog(@"CONFLICT (%@): %s is loaded in WhatsApp (%@): %s", when, kKnownTweaks[k].name, file, kKnownTweaks[k].advice);
                found++;
                break;
            }
        }
    }
    WFLog(@"injected tweaks (%@): %@", when, tweaks.count ? [tweaks componentsJoinedByString:@", "] : @"none besides WA15Fix");
    if (!found) WFLog(@"conflict check (%@): no known conflicting tweak loaded", when);
}

void WFSafetyLogEnvironment(NSOperatingSystemVersion realOS) {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *waVersion = info[@"CFBundleShortVersionString"];
    WFLog(@"WhatsApp %@ (build %@), tested target %@%@", waVersion, info[@"CFBundleVersion"], WF_TESTED_WA_VERSION,
          [waVersion isEqualToString:WF_TESTED_WA_VERSION] ? @"" : @" -- DIFFERENT VERSION, results may differ");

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
#if defined(__arm64e__)
    const char *slice = "arm64e";
#else
    const char *slice = "arm64";
#endif
    WFLog(@"device %s, real iOS %ld.%ld.%ld, package %s, running slice %s", model, (long)realOS.majorVersion,
          (long)realOS.minorVersion, (long)realOS.patchVersion, scheme, slice);

    wf_log_conflicts(@"launch");
    // Tweaks are loaded one after another; check again once everything is in.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        wf_log_conflicts(@"+3s");
    });
}

// ---------------------------------------------------------------------------
// Hook ownership audit
// ---------------------------------------------------------------------------

typedef struct {
    Class cls;
    SEL sel;
    IMP ours;
    const char *label;
} WFTrackedHook;

#define WF_MAX_TRACKED 128
static WFTrackedHook sTracked[WF_MAX_TRACKED];
static int sTrackedCount;
static os_unfair_lock sTrackLock = OS_UNFAIR_LOCK_INIT;

void WFSafetyTrackObjCHook(Class cls, SEL sel, IMP ours, const char *label) {
    os_unfair_lock_lock(&sTrackLock);
    if (sTrackedCount < WF_MAX_TRACKED) sTracked[sTrackedCount++] = (WFTrackedHook){cls, sel, ours, label};
    os_unfair_lock_unlock(&sTrackLock);
}

static void wf_audit(NSString *when) {
    os_unfair_lock_lock(&sTrackLock);
    int n = sTrackedCount;
    WFTrackedHook copy[WF_MAX_TRACKED];
    memcpy(copy, sTracked, sizeof(WFTrackedHook) * (size_t)n);
    os_unfair_lock_unlock(&sTrackLock);

    int replaced = 0;
    for (int i = 0; i < n; i++) {
        Method m = class_getInstanceMethod(copy[i].cls, copy[i].sel);
        IMP now = m ? method_getImplementation(m) : NULL;
        if (now == copy[i].ours) continue;
        replaced++;
        const char *owner = now ? WFImageNameForAddress((const void *)now) : NULL;
        WFLog(@"CONFLICT (%@): %s%s was hooked again by %s after WA15Fix. If WhatsApp misbehaves, disable that tweak for WhatsApp.",
              when, copy[i].label ?: sel_getName(copy[i].sel), "", owner ?: "unknown code");
    }
    WFLog(@"hook audit (%@): %d of %d Objective-C hooks still owned by WA15Fix", when, n - replaced, n);
}

void WFSafetyScheduleHookAudit(void) {
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        wf_audit(@"+3s");
    });
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(15 * NSEC_PER_SEC)), dispatch_get_main_queue(), ^{
        wf_audit(@"+15s");
    });
}
