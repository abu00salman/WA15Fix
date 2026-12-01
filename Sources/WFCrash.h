// WA15Fix - WFCrash.h
// Privacy-safe crash diagnostics for WhatsApp (only while WA15Fix is loaded).
//
// What a crash file contains: WA15Fix/WhatsApp/iOS versions, device model,
// profile, package scheme, the WA15Fix start-up stage, injected tweak *names*,
// the signal or exception name, a redacted exception reason and a backtrace as
// "image + offset". It contains NO register values, memory contents, messages,
// contacts, phone numbers, account identifiers or file paths from WhatsApp.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Moves a crash file left by the previous launch to crash-<time>.txt (keeps 5)
// and logs a one-line summary. Returns YES if that crash had WA15Fix frames
// (then the caller enters safe mode). Call after WFLogStart().
BOOL WFCrashCollectPrevious(void);

// Installs signal and uncaught-exception handlers (chaining to any previous ones).
void WFCrashInstall(NSOperatingSystemVersion realOS, const char *profileName);

// Current WA15Fix start-up stage, recorded in crash files. `stage` must be a
// string literal or otherwise live for the whole process lifetime.
void WFCrashSetStage(const char *stage);

#ifdef __cplusplus
}
#endif
