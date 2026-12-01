// WA15Fix - WFImageHooks.h
// Finds and neutralises WhatsApp's own platform-deprecation / build-expiry
// checks. Only images inside WhatsApp.app are inspected; system libraries are
// never patched by this module.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    BOOL deprecation;    // hook OS/platform deprecation checks
    BOOL expiry;         // hook build-expiry checks
    BOOL swift;          // allow Swift accessor inline hooks
    BOOL objc;           // allow ObjC BOOL getter hooks
    BOOL trivialBodies;  // allow inline hooks on 1-3 instruction functions (off: dedup risk)
    BOOL discovery;      // collect names for the discovery report
} WFImageHookOptions;

// Must be called once from the tweak constructor.
void WFImageHooksInstall(WFImageHookOptions options);

// Writes WA15Fix-candidates.txt (names only) a few seconds after launch.
void WFImageHooksScheduleDiscoveryReport(void);

#ifdef __cplusplus
}
#endif
