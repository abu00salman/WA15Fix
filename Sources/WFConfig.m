// WA15Fix - WFConfig.m
// Reads optional settings. The tweak works with built-in defaults when the
// settings file is missing or unreadable (e.g. blocked by the app sandbox).
//
// SPDX-License-Identifier: MIT

#import "WFConfig.h"
#import "WFLog.h"
#import "WFMatch.h"

#include <roothide.h>

WFConfig gWFConfig;

static BOOL wf_bool(NSDictionary *d, NSString *key, BOOL def) {
    id v = d[key];
    if ([v isKindOfClass:[NSNumber class]]) return [v boolValue];
    return def;
}

static void wf_copy_string(char *dst, size_t cap, NSString *s) {
    if (![s isKindOfClass:[NSString class]]) return;
    const char *c = s.UTF8String;
    if (!c || !*c || strlen(c) >= cap) return;
    strlcpy(dst, c, cap);
}

static BOOL wf_is_safe_build_string(const char *s) {
    if (!s || !*s) return NO;
    for (const char *p = s; *p; p++) {
        if (!((*p >= '0' && *p <= '9') || (*p >= 'A' && *p <= 'Z') || (*p >= 'a' && *p <= 'z'))) return NO;
    }
    return YES;
}

void WFConfigLoad(void) {
    WFConfig c;
    memset(&c, 0, sizeof(c));
    c.enabled = YES;
    c.platformDeprecationHooks = YES;
    c.buildExpiryHooks = YES;
    c.swiftHooks = YES;
    c.objcHooks = YES;
    c.osVersionSpoof = YES;
    c.deepOSVersionSpoof = YES;
    c.diagnosticLog = YES;
    c.discoveryReport = YES;
    c.crashLoopGuard = YES;
    // WhatsApp's minimum from 30 Nov 2026 is iOS 15.5 (WhatsApp Help Center).
    // iOS 15.5 build for iPhone 13 Pro (and all iOS 15.5 devices) is 19F77.
    strlcpy(c.spoofVersion, "15.5", sizeof(c.spoofVersion));
    strlcpy(c.spoofBuild, "19F77", sizeof(c.spoofBuild));
    strlcpy(c.source, "built-in defaults", sizeof(c.source));

    NSDictionary *d = nil;
    @try {
        // jbroot() maps a jailbreak-root-relative path to the real (randomised)
        // RootHide location. No /var/jb or other hard-coded jailbreak path.
        NSString *path = jbroot(@"/var/mobile/Library/Preferences/com.abu00salman.wa15fix.plist");
        d = [NSDictionary dictionaryWithContentsOfFile:path];
        if ([d isKindOfClass:[NSDictionary class]]) {
            strlcpy(c.source, "settings plist", sizeof(c.source));
        } else {
            d = nil;
        }
    } @catch (__unused NSException *e) {
        d = nil;
    }

    if (d) {
        c.enabled = wf_bool(d, @"Enabled", c.enabled);
        c.platformDeprecationHooks = wf_bool(d, @"PlatformDeprecationHooks", c.platformDeprecationHooks);
        c.buildExpiryHooks = wf_bool(d, @"BuildExpiryHooks", c.buildExpiryHooks);
        c.swiftHooks = wf_bool(d, @"SwiftHooks", c.swiftHooks);
        c.objcHooks = wf_bool(d, @"ObjCHooks", c.objcHooks);
        c.hookTrivialFunctions = wf_bool(d, @"HookTrivialFunctions", c.hookTrivialFunctions);
        c.osVersionSpoof = wf_bool(d, @"OSVersionSpoof", c.osVersionSpoof);
        c.deepOSVersionSpoof = wf_bool(d, @"DeepOSVersionSpoof", c.deepOSVersionSpoof);
        c.diagnosticLog = wf_bool(d, @"DiagnosticLog", c.diagnosticLog);
        c.discoveryReport = wf_bool(d, @"DiscoveryReport", c.discoveryReport);
        c.crashLoopGuard = wf_bool(d, @"CrashLoopGuard", c.crashLoopGuard);

        char v[16] = {0};
        char b[16] = {0};
        wf_copy_string(v, sizeof(v), d[@"SpoofedOSVersion"]);
        wf_copy_string(b, sizeof(b), d[@"SpoofedOSBuild"]);
        long M = 0, m = 0, p = 0;
        if (v[0] && WFParseVersion(v, &M, &m, &p) && M >= 15 && M <= 30) {
            strlcpy(c.spoofVersion, v, sizeof(c.spoofVersion));
        }
        if (b[0] && wf_is_safe_build_string(b)) {
            strlcpy(c.spoofBuild, b, sizeof(c.spoofBuild));
        }
    }

    if (!WFParseVersion(c.spoofVersion, &c.spoofMajor, &c.spoofMinor, &c.spoofPatch)) {
        strlcpy(c.spoofVersion, "15.5", sizeof(c.spoofVersion));
        c.spoofMajor = 15; c.spoofMinor = 5; c.spoofPatch = 0;
    }
    if (!c.osVersionSpoof) c.deepOSVersionSpoof = NO;

    gWFConfig = c;
}
