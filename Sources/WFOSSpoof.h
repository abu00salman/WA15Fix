// WA15Fix - WFOSSpoof.h
// In-process (WhatsApp only) OS version layer. Only ever raises the reported
// version (e.g. 15.4.1 -> 15.5); never lowers it and never touches the system.
//
// Two kinds of answers are distinguished since v1.1:
//  * reported values  - what WhatsApp *reads* (UIDevice.systemVersion, the
//                       NSProcessInfo struct/string, sysctl, SystemVersion.plist)
//  * capability checks - "is the OS at least X?" (isOperatingSystemAtLeastVersion:,
//                       Swift #available, ObjC @available). Answering YES wrongly
//                       makes an app call APIs that do not exist -> crash.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef struct {
    const char *profileName;  // for the log
    BOOL callerScoped;        // spoof only when the caller is not Apple system code
    BOOL reported;            // spoof reported values
    unsigned int floorPacked; // capability window lower bound (0 = v1.0.0 behaviour)
    BOOL swiftStdlibHook;     // also hook Swift's _stdlib_isOSVersionAtLeast
} WFOSSpoofPolicy;

// Records the real version (call before any hook is installed) and decides
// whether a spoof is needed. Returns YES if spoofing is active.
BOOL WFOSSpoofPrepare(NSOperatingSystemVersion real, long major, long minor, long patch, const char *versionString,
                      const char *buildString, WFOSSpoofPolicy policy);

BOOL WFOSSpoofIsActive(void);

// UIDevice / NSProcessInfo hooks, each verified (class, method, signature) first.
void WFOSSpoofInstallObjCHooks(void);

// sysctl, _availability_version_check, _CFCopySystemVersionDictionary,
// +[NSDictionary dictionaryWithContentsOf...] for SystemVersion.plist, and
// (policy permitting) Swift's _stdlib_isOSVersionAtLeast.
void WFOSSpoofInstallDeepHooks(void);

#ifdef __cplusplus
}
#endif
