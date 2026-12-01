// WA15Fix - Tweak.x
// Experimental WhatsApp-only compatibility tweak for iOS 15.x devices below
// WhatsApp's iOS 15.5 minimum (30 Nov 2026).
//
// Layers (each can be switched off in the settings plist):
//   A. WhatsApp-internal deprecation / build-expiry checks  -> "not deprecated"
//   B. OS version as seen by WhatsApp (UIDevice, NSProcessInfo)  -> 15.5
//   C. Deep OS version (sysctl, #available, SystemVersion dictionary) -> 15.5
//
// v1.1 profiles (chosen from the real iOS version unless overridden):
//   "v1.0"         iOS 15.4.x: exactly the v1.0.0 behaviour (device-verified on 15.4.1)
//   "conservative" iOS 15.0-15.3.x: version checks only answer YES for the
//                  15.5 requirement itself, and Apple system code always sees
//                  the real version. Prevents WhatsApp from using 15.3/15.4 APIs
//                  that do not exist on these versions.
//
// Everything runs only inside net.whatsapp.WhatsApp. Only WhatsApp's
// Library/Caches/WA15Fix/ folder is written; no WhatsApp data, databases,
// keychain items, credentials or crypto are read or changed.
//
// SPDX-License-Identifier: MIT

#import <UIKit/UIKit.h>

#import "Sources/WFConfig.h"
#import "Sources/WFCrash.h"
#import "Sources/WFImageHooks.h"
#import "Sources/WFLog.h"
#import "Sources/WFMatch.h"
#import "Sources/WFOSSpoof.h"
#import "Sources/WFRuntime.h"
#import "Sources/WFSafety.h"

static WFOSSpoofPolicy WFResolvePolicy(NSOperatingSystemVersion real, const char **profileOut) {
    unsigned int realPacked = WFPackVersion(real.majorVersion, real.minorVersion > 255 ? 255 : real.minorVersion,
                                            real.patchVersion > 255 ? 255 : real.patchVersion);
    WFProfileMode mode = gWFConfig.profile;
    if (mode == WFProfileAuto) {
        mode = realPacked >= WFPackVersion(15, 4, 0) ? WFProfileV10 : WFProfileConservative;
    }

    WFOSSpoofPolicy p;
    memset(&p, 0, sizeof(p));
    p.reported = gWFConfig.reportedVersionSpoof;
    if (mode == WFProfileV10) {
        p.profileName = gWFConfig.profile == WFProfileAuto ? "v1.0 (auto: iOS 15.4.x)" : "v1.0 (forced in settings)";
        p.callerScoped = gWFConfig.callerScoped == 1;
        p.floorPacked = 0;
        p.swiftStdlibHook = NO;
    } else {
        p.profileName = gWFConfig.profile == WFProfileAuto ? "conservative (auto: iOS 15.0-15.3.x)" : "conservative (forced in settings)";
        p.callerScoped = gWFConfig.callerScoped != 0;
        long M = 15, m = 5, pt = 0;
        WFParseVersion(gWFConfig.capabilityFloor, &M, &m, &pt);
        p.floorPacked = WFPackVersion(M, m, pt);
        if (p.floorPacked == 0) p.floorPacked = 1; // 0 means "v1.0 behaviour"; keep the window narrow
        p.swiftStdlibHook = YES;
    }
    if (profileOut) *profileOut = p.profileName;
    return p;
}

%ctor {
    @autoreleasepool {
        // Defence in depth: the filter plist already restricts injection.
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (![bundleID isEqualToString:WF_TARGET_BUNDLE_ID]) return;

        WFConfigLoad();
        WFLogStart(gWFConfig.diagnosticLog);
        WFRuntimeInit();
        WFLog(@"WA15Fix %s injected into %@ (pid %d); settings: %s", WF_TWEAK_VERSION, bundleID, getpid(), gWFConfig.source);

        if (!gWFConfig.enabled) {
            WFLog(@"Enabled = NO in settings; no hooks installed");
            return;
        }

        // Real version must be read before any OS hook is installed.
        NSOperatingSystemVersion realOS = [[NSProcessInfo processInfo] operatingSystemVersion];
        const char *profileName = NULL;
        WFOSSpoofPolicy policy = WFResolvePolicy(realOS, &profileName);

        BOOL crashInvolvedUs = NO;
        if (gWFConfig.crashDiagnostics) {
            crashInvolvedUs = WFCrashCollectPrevious();
            WFCrashInstall(realOS, profileName);
        }
        WFCrashSetStage("start-up: environment");
        WFSafetyLogEnvironment(realOS);
        WFLog(@"compatibility profile: %s", profileName);
        BOOL safeMode = WFSafetyBeginLaunch(gWFConfig.crashLoopGuard, crashInvolvedUs);

        // Layer A
        WFImageHookOptions options;
        options.deprecation = gWFConfig.platformDeprecationHooks;
        options.expiry = gWFConfig.buildExpiryHooks;
        options.swift = gWFConfig.swiftHooks && !safeMode;
        options.objc = gWFConfig.objcHooks;
        options.trivialBodies = gWFConfig.hookTrivialFunctions && !safeMode;
        options.discovery = gWFConfig.discoveryReport;
        WFImageHooksInstall(options);

        // Layers B + C
        if (gWFConfig.osVersionSpoof) {
            BOOL needed = WFOSSpoofPrepare(realOS, gWFConfig.spoofMajor, gWFConfig.spoofMinor, gWFConfig.spoofPatch,
                                           gWFConfig.spoofVersion, gWFConfig.spoofBuild, policy);
            if (needed) {
                WFCrashSetStage("start-up: OS-version layer (Objective-C)");
                WFOSSpoofInstallObjCHooks();
                WFLog(@"OS version layer: WhatsApp will see iOS %s (build %s) instead of %ld.%ld.%ld", gWFConfig.spoofVersion,
                      gWFConfig.spoofBuild, (long)realOS.majorVersion, (long)realOS.minorVersion, (long)realOS.patchVersion);
                if (gWFConfig.deepOSVersionSpoof && !safeMode) {
                    WFCrashSetStage("start-up: OS-version layer (deep)");
                    WFOSSpoofInstallDeepHooks();
                } else {
                    WFLog(@"deep OS version layer: off (%s)", safeMode ? "safe mode" : "settings");
                }
            } else {
                WFLog(@"OS version layer: not needed, device already reports >= %s", gWFConfig.spoofVersion);
            }
        } else {
            WFLog(@"OS version layer: off (settings)");
        }

        WFImageHooksScheduleDiscoveryReport();
        WFSafetyScheduleStableMarker();
        WFSafetyScheduleHookAudit();
        WFCrashSetStage("running (WA15Fix start-up finished)");
        WFLog(@"initialisation complete%s", safeMode ? " (SAFE MODE)" : "");
    }
}
