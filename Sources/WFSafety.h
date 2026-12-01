// WA15Fix - WFSafety.h
// Crash-loop guard and environment / conflict diagnostics.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Returns YES when the previous launches ended early several times in a row;
// the caller then disables the riskier layers for this launch.
BOOL WFSafetyBeginLaunch(BOOL enabled);

// Marks this launch as stable after it has been running for a while.
void WFSafetyScheduleStableMarker(void);

// Logs WhatsApp version, iOS version, device model and known conflicting tweaks.
void WFSafetyLogEnvironment(NSOperatingSystemVersion realOS);

#ifdef __cplusplus
}
#endif
