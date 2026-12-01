// WA15Fix - Tweak.x
// Experimental WhatsApp-only compatibility tweak for iOS 15.4.x devices after
// WhatsApp raised its minimum to iOS 15.5 (30 Nov 2026).
//
// Layers (each can be switched off in the settings plist):
//   A. WhatsApp-internal deprecation / build-expiry checks  -> "not deprecated"
//   B. OS version as seen by WhatsApp (UIDevice, NSProcessInfo)  -> 15.5
//   C. Deep OS version (sysctl, #available, SystemVersion dictionary) -> 15.5
// Everything runs only inside net.whatsapp.WhatsApp. No files outside
// WhatsApp's Library/Caches/WA15Fix/ folder are written; no WhatsApp data,
// databases, keychain items, credentials or crypto are read or changed.
//
// SPDX-License-Identifier: MIT

#import <UIKit/UIKit.h>

#import "Sources/WFConfig.h"
#import "Sources/WFImageHooks.h"
#import "Sources/WFLog.h"
#import "Sources/WFOSSpoof.h"
#import "Sources/WFSafety.h"

// ---------------------------------------------------------------------------
// Layer B: Foundation / UIKit OS version, WhatsApp process only.
// ---------------------------------------------------------------------------

%group WFOSVersion

%hook UIDevice
- (NSString *)systemVersion {
    NSString *real = %orig;
    if (!WFOSSpoofIsActive()) return real;
    WFOSSpoofNoteHit("-[UIDevice systemVersion]");
    return WFOSSpoofVersionString();
}
%end

%hook NSProcessInfo
- (NSOperatingSystemVersion)operatingSystemVersion {
    if (!WFOSSpoofIsActive()) return %orig;
    WFOSSpoofNoteHit("-[NSProcessInfo operatingSystemVersion]");
    return WFOSSpoofVersion();
}

- (NSString *)operatingSystemVersionString {
    if (!WFOSSpoofIsActive()) return %orig;
    WFOSSpoofNoteHit("-[NSProcessInfo operatingSystemVersionString]");
    return [NSString stringWithFormat:@"Version %@ (Build %@)", WFOSSpoofVersionString(), WFOSSpoofBuildString()];
}

- (BOOL)isOperatingSystemAtLeastVersion:(NSOperatingSystemVersion)version {
    BOOL real = %orig;
    if (real || !WFOSSpoofIsActive()) return real;
    BOOL spoofed = WFOSSpoofIsAtLeast(version);
    if (spoofed) WFOSSpoofNoteHit("-[NSProcessInfo isOperatingSystemAtLeastVersion:]");
    return spoofed;
}
%end

%end

// ---------------------------------------------------------------------------
// Layer C (ObjC part): direct reads of SystemVersion.plist. Only class factory
// methods are hooked (init-family methods are avoided on purpose under ARC).
// ---------------------------------------------------------------------------

static id WFPatchSystemVersionDictionary(Class cls, id path, id result) {
    NSString *p = [path isKindOfClass:[NSURL class]] ? [(NSURL *)path path] : path;
    if (![p isKindOfClass:[NSString class]] || ![p hasSuffix:@"/SystemVersion.plist"]) return result;
    if (![result isKindOfClass:[NSDictionary class]] || !WFOSSpoofIsActive()) return result;
    NSMutableDictionary *m = [result mutableCopy];
    m[@"ProductVersion"] = WFOSSpoofVersionString();
    m[@"ProductBuildVersion"] = WFOSSpoofBuildString();
    WFOSSpoofNoteHit("SystemVersion.plist read");
    // Keep the mutability the caller asked for (+[NSMutableDictionary ...]).
    return [cls isSubclassOfClass:[NSMutableDictionary class]] ? m : [m copy];
}

%group WFSystemVersionPlist

%hook NSDictionary
+ (id)dictionaryWithContentsOfFile:(NSString *)path {
    return WFPatchSystemVersionDictionary(self, path, %orig);
}
+ (id)dictionaryWithContentsOfURL:(NSURL *)url {
    return WFPatchSystemVersionDictionary(self, url, %orig);
}
%end

%end

// ---------------------------------------------------------------------------

%ctor {
    @autoreleasepool {
        // Defence in depth: the filter plist already restricts injection.
        NSString *bundleID = [[NSBundle mainBundle] bundleIdentifier];
        if (![bundleID isEqualToString:WF_TARGET_BUNDLE_ID]) return;

        WFConfigLoad();
        WFLogStart(gWFConfig.diagnosticLog);
        WFLog(@"WA15Fix %s injected into %@ (pid %d); settings: %s", WF_TWEAK_VERSION, bundleID, getpid(), gWFConfig.source);

        if (!gWFConfig.enabled) {
            WFLog(@"Enabled = NO in settings; no hooks installed");
            return;
        }

        // Real version must be read before any OS hook is installed.
        NSOperatingSystemVersion realOS = [[NSProcessInfo processInfo] operatingSystemVersion];
        WFSafetyLogEnvironment(realOS);
        BOOL safeMode = WFSafetyBeginLaunch(gWFConfig.crashLoopGuard);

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
                                           gWFConfig.spoofVersion, gWFConfig.spoofBuild);
            if (needed) {
                %init(WFOSVersion);
                WFLog(@"OS version layer: WhatsApp will see iOS %s (build %s) instead of %ld.%ld.%ld", gWFConfig.spoofVersion,
                      gWFConfig.spoofBuild, (long)realOS.majorVersion, (long)realOS.minorVersion, (long)realOS.patchVersion);
                if (gWFConfig.deepOSVersionSpoof && !safeMode) {
                    %init(WFSystemVersionPlist);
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
        WFLog(@"initialisation complete%s", safeMode ? " (SAFE MODE)" : "");
    }
}
