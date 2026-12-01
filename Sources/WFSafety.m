// WA15Fix - WFSafety.m
// SPDX-License-Identifier: MIT

#import "WFSafety.h"
#import "WFConfig.h"
#import "WFLog.h"

#import <UIKit/UIKit.h>
#include <mach-o/dyld.h>
#include <sys/sysctl.h>

#define WF_GUARD_FILE @"launch-guard"
#define WF_GUARD_LIMIT 3
#define WF_STABLE_SECONDS 20

static NSInteger sPreviousCount = -1;

static NSString *wf_guard_path(void) {
    NSString *dir = WFLogDirectory();
    return dir ? [dir stringByAppendingPathComponent:WF_GUARD_FILE] : nil;
}

BOOL WFSafetyBeginLaunch(BOOL enabled) {
    NSString *path = wf_guard_path();
    if (!enabled || !path) return NO;
    NSInteger count = [[NSString stringWithContentsOfFile:path encoding:NSUTF8StringEncoding error:nil] integerValue];
    if (count < 0 || count > 1000) count = 0;
    sPreviousCount = count;
    BOOL safe = count >= WF_GUARD_LIMIT;
    [[NSString stringWithFormat:@"%ld", (long)(count + 1)] writeToFile:path atomically:YES encoding:NSUTF8StringEncoding error:nil];
    if (safe) {
        WFLog(@"SAFE MODE: the last %ld launches did not stay up for %d s. Swift inline hooks and the deep OS spoof are "
              @"disabled for this launch. They are re-enabled automatically after one stable launch.",
              (long)count, WF_STABLE_SECONDS);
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

static void wf_log_conflicts(NSString *when) {
    // Tweaks that also change WhatsApp's or the OS's reported version.
    static NSArray<NSString *> *known;
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        known = @[ @"appversionspoofer", @"3dappversion", @"fckzck", @"blockwaupdates", @"walegacy", @"axolotl",
                   @"versionspoof", @"iosversionspoof", @"systemversion" ];
    });
    uint32_t n = _dyld_image_count();
    NSUInteger found = 0;
    for (uint32_t i = 0; i < n; i++) {
        const char *p = _dyld_get_image_name(i);
        if (!p) continue;
        NSString *name = [[NSString stringWithUTF8String:p] lastPathComponent].lowercaseString;
        if (![name hasSuffix:@".dylib"] || [name hasPrefix:@"wa15fix"]) continue;
        for (NSString *k in known) {
            if ([name containsString:k]) {
                WFLog(@"WARNING (%@): another version-changing tweak is loaded in WhatsApp: %@. Disable it for WhatsApp to avoid conflicts.",
                      when, [[NSString stringWithUTF8String:p] lastPathComponent]);
                found++;
                break;
            }
        }
    }
    if (!found) WFLog(@"conflict check (%@): no known version-spoofing tweak loaded", when);
}

void WFSafetyLogEnvironment(NSOperatingSystemVersion realOS) {
    NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
    NSString *waVersion = info[@"CFBundleShortVersionString"];
    WFLog(@"WhatsApp %@ (build %@), tested target %@%@", waVersion, info[@"CFBundleVersion"], WF_TESTED_WA_VERSION,
          [waVersion isEqualToString:WF_TESTED_WA_VERSION] ? @"" : @" -- DIFFERENT VERSION, results may differ");

    char model[64] = {0};
    size_t len = sizeof(model) - 1;
    if (sysctlbyname("hw.machine", model, &len, NULL, 0) != 0) strlcpy(model, "?", sizeof(model));
    WFLog(@"device %s, real iOS %ld.%ld.%ld", model, (long)realOS.majorVersion, (long)realOS.minorVersion, (long)realOS.patchVersion);

    wf_log_conflicts(@"launch");
    // Tweaks are loaded one after another; check again once everything is in.
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(3 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        wf_log_conflicts(@"+3s");
    });
}
