// WA15Fix - WFOSSpoof.h
// In-process (WhatsApp only) OS version spoof. Only ever raises the reported
// version (e.g. 15.4.1 -> 15.5); never lowers it and never touches the system.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

// Records the real version (call before any hook is installed) and decides
// whether a spoof is needed. Returns YES if spoofing is active.
BOOL WFOSSpoofPrepare(NSOperatingSystemVersion real, long major, long minor, long patch,
                      const char *versionString, const char *buildString);

BOOL WFOSSpoofIsActive(void);
NSOperatingSystemVersion WFOSSpoofVersion(void);
NSString *WFOSSpoofVersionString(void);
NSString *WFOSSpoofBuildString(void);
BOOL WFOSSpoofIsAtLeast(NSOperatingSystemVersion v);
void WFOSSpoofNoteHit(const char *what);

// sysctl / sysctlbyname (kern.osproductversion, kern.osversion),
// _availability_version_check (Swift #available / ObjC @available),
// _CFCopySystemVersionDictionary.
void WFOSSpoofInstallDeepHooks(void);

#ifdef __cplusplus
}
#endif
