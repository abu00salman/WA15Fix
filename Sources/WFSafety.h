// WA15Fix - WFSafety.h
// Crash-loop guard, environment log, conflict detection and hook-ownership audit.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Returns YES when the previous launches ended early several times in a row
// (or `forceSafe` is YES); the caller then disables the riskier layers.
BOOL WFSafetyBeginLaunch(BOOL enabled, BOOL forceSafe);

// Marks this launch as stable after it has been running for a while.
void WFSafetyScheduleStableMarker(void);

// Logs WhatsApp version, iOS version, device model, injected tweaks and known
// conflicting tweaks (DLEasy, Watusi, version spoofers ...).
void WFSafetyLogEnvironment(NSOperatingSystemVersion realOS);

// Remember an Objective-C hook so we can later check whether another tweak
// replaced it (conflict audit at +3 s and +15 s).
void WFSafetyTrackObjCHook(Class cls, SEL sel, IMP ours, const char *label);
void WFSafetyScheduleHookAudit(void);

#ifdef __cplusplus
}
#endif
