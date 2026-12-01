// WA15Fix - WFConfig.h
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#define WF_TWEAK_VERSION "1.0.0"
#define WF_TARGET_BUNDLE_ID @"net.whatsapp.WhatsApp"
#define WF_TESTED_WA_VERSION @"26.46.74"
#define WF_PREFS_DOMAIN @"com.abu00salman.wa15fix"

typedef struct {
    BOOL enabled;                  // master switch
    BOOL platformDeprecationHooks; // WAIsPlatformDeprecated & friends (C, Swift, ObjC)
    BOOL buildExpiryHooks;         // WAAppExpirationDate / isBuildExpired & friends
    BOOL swiftHooks;               // allow inline hooks on Swift Bool accessors
    BOOL objcHooks;                // allow ObjC BOOL getter hooks
    BOOL hookTrivialFunctions;     // allow inline hooks on 1-3 instruction bodies (default NO)
    BOOL osVersionSpoof;           // UIDevice / NSProcessInfo spoof (inside WhatsApp only)
    BOOL deepOSVersionSpoof;       // sysctl, _availability_version_check, SystemVersion dictionary
    BOOL diagnosticLog;            // write Library/Caches/WA15Fix/WA15Fix.log
    BOOL discoveryReport;          // write Library/Caches/WA15Fix/WA15Fix-candidates.txt
    BOOL crashLoopGuard;           // disable riskier layers after repeated early crashes
    long spoofMajor, spoofMinor, spoofPatch;
    char spoofVersion[16];         // e.g. "15.5"
    char spoofBuild[16];           // e.g. "19F77"
    char source[32];               // where the config came from (for the log only)
} WFConfig;

// Global, immutable after WFConfigLoad() returns.
extern WFConfig gWFConfig;

void WFConfigLoad(void);
