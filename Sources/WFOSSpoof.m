// WA15Fix - WFOSSpoof.m
// SPDX-License-Identifier: MIT

#import "WFOSSpoof.h"
#import "WFLog.h"
#import "WFMatch.h"

#import <substrate.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <string.h>
#include <sys/sysctl.h>

static BOOL sActive;
static NSOperatingSystemVersion sReal, sSpoof;
static char sVersion[16], sBuild[16];
static unsigned int sSpoofPacked, sRealPacked;
static NSString *sVersionNS, *sBuildNS;

// --- hit accounting (first call of each hook is logged) ---------------------

static os_unfair_lock sHitLock = OS_UNFAIR_LOCK_INIT;
static const char *sHitSeen[32];
static int sHitCount;

void WFOSSpoofNoteHit(const char *what) {
    BOOL first = YES;
    os_unfair_lock_lock(&sHitLock);
    for (int i = 0; i < sHitCount; i++) {
        if (sHitSeen[i] == what) { first = NO; break; }
    }
    if (first && sHitCount < 32) sHitSeen[sHitCount++] = what;
    os_unfair_lock_unlock(&sHitLock);
    if (first) WFLog(@"ACTIVE: OS-version spoof used by WhatsApp via %s -> %s", what, sVersion);
}

BOOL WFOSSpoofPrepare(NSOperatingSystemVersion real, long major, long minor, long patch, const char *versionString,
                      const char *buildString) {
    sReal = real;
    sSpoof.majorVersion = major;
    sSpoof.minorVersion = minor;
    sSpoof.patchVersion = patch;
    strlcpy(sVersion, versionString ?: "15.5", sizeof(sVersion));
    strlcpy(sBuild, buildString ?: "19F77", sizeof(sBuild));
    sVersionNS = [NSString stringWithUTF8String:sVersion];
    sBuildNS = [NSString stringWithUTF8String:sBuild];
    sSpoofPacked = WFPackVersion(major, minor, patch);
    sRealPacked = WFPackVersion(real.majorVersion, real.minorVersion, real.patchVersion);
    // Only spoof upwards: a device already at/above the target is left alone.
    sActive = sSpoofPacked > sRealPacked;
    return sActive;
}

BOOL WFOSSpoofIsActive(void) { return sActive; }
NSOperatingSystemVersion WFOSSpoofVersion(void) { return sSpoof; }
NSString *WFOSSpoofVersionString(void) { return sVersionNS; }
NSString *WFOSSpoofBuildString(void) { return sBuildNS; }

BOOL WFOSSpoofIsAtLeast(NSOperatingSystemVersion v) {
    if (sSpoof.majorVersion != v.majorVersion) return sSpoof.majorVersion > v.majorVersion;
    if (sSpoof.minorVersion != v.minorVersion) return sSpoof.minorVersion > v.minorVersion;
    return sSpoof.patchVersion >= v.patchVersion;
}

// --- sysctl ------------------------------------------------------------------

static int (*orig_sysctlbyname)(const char *, void *, size_t *, void *, size_t);
static int (*orig_sysctl)(int *, u_int, void *, size_t *, void *, size_t);
static int sProductMib[CTL_MAXNAME];
static size_t sProductMibLen;

static int wf_fill_string(const char *val, void *oldp, size_t *oldlenp) {
    size_t need = strlen(val) + 1;
    if (!oldp) {
        *oldlenp = need;
        return 0;
    }
    if (*oldlenp < need) {
        *oldlenp = need;
        errno = ENOMEM;
        return -1;
    }
    memcpy(oldp, val, need);
    *oldlenp = need;
    return 0;
}

static int wf_sysctlbyname(const char *name, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (sActive && name && oldlenp && !newp) {
        if (strcmp(name, "kern.osproductversion") == 0) {
            WFOSSpoofNoteHit("sysctlbyname(kern.osproductversion)");
            return wf_fill_string(sVersion, oldp, oldlenp);
        }
        if (strcmp(name, "kern.osversion") == 0) {
            WFOSSpoofNoteHit("sysctlbyname(kern.osversion)");
            return wf_fill_string(sBuild, oldp, oldlenp);
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int wf_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    if (sActive && name && namelen == 2 && oldlenp && !newp) {
        if (name[0] == CTL_KERN && name[1] == KERN_OSVERSION) {
            WFOSSpoofNoteHit("sysctl(KERN_OSVERSION)");
            return wf_fill_string(sBuild, oldp, oldlenp);
        }
        if (sProductMibLen == 2 && name[0] == sProductMib[0] && name[1] == sProductMib[1]) {
            WFOSSpoofNoteHit("sysctl(kern.osproductversion)");
            return wf_fill_string(sVersion, oldp, oldlenp);
        }
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

// --- _availability_version_check ----------------------------------------------
// Backs Swift `#available` / ObjC `@available` (via compiler-rt's
// __isPlatformVersionAtLeast). We only add a YES for iOS requirements that lie
// between the real and the spoofed version (e.g. "iOS 15.5"), never above.

typedef struct {
    uint32_t platform;
    uint32_t version;
} wf_build_version_t;

#define WF_PLATFORM_IOS 2

static bool (*orig_availability_version_check)(uint32_t, const wf_build_version_t *);

static bool wf_availability_version_check(uint32_t count, const wf_build_version_t *versions) {
    if (orig_availability_version_check(count, versions)) return true;
    if (!sActive || !versions) return false;
    for (uint32_t i = 0; i < count; i++) {
        if (versions[i].platform == WF_PLATFORM_IOS && versions[i].version <= sSpoofPacked) {
            WFOSSpoofNoteHit("_availability_version_check (#available)");
            return true;
        }
    }
    return false;
}

// --- _CFCopySystemVersionDictionary --------------------------------------------

static CFDictionaryRef (*orig_CFCopySystemVersionDictionary)(void);

static CFDictionaryRef wf_CFCopySystemVersionDictionary(void) {
    CFDictionaryRef d = orig_CFCopySystemVersionDictionary();
    if (!sActive || !d) return d;
    CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, d);
    if (!m) return d;
    CFRelease(d);
    CFDictionarySetValue(m, CFSTR("ProductVersion"), (__bridge CFStringRef)sVersionNS);
    CFDictionarySetValue(m, CFSTR("ProductBuildVersion"), (__bridge CFStringRef)sBuildNS);
    WFOSSpoofNoteHit("_CFCopySystemVersionDictionary");
    return m;
}

void WFOSSpoofInstallDeepHooks(void) {
    if (!sActive) return;

    size_t len = CTL_MAXNAME;
    if (sysctlnametomib("kern.osproductversion", sProductMib, &len) == 0) sProductMibLen = len;

    void *p;
    if ((p = dlsym(RTLD_DEFAULT, "sysctlbyname"))) {
        MSHookFunction(p, (void *)wf_sysctlbyname, (void **)&orig_sysctlbyname);
        WFLog(@"HOOKED sysctlbyname (kern.osproductversion / kern.osversion only)");
    }
    if ((p = dlsym(RTLD_DEFAULT, "sysctl"))) {
        MSHookFunction(p, (void *)wf_sysctl, (void **)&orig_sysctl);
        WFLog(@"HOOKED sysctl (KERN_OSVERSION / kern.osproductversion MIB only)");
    }
    if ((p = dlsym(RTLD_DEFAULT, "_availability_version_check"))) {
        MSHookFunction(p, (void *)wf_availability_version_check, (void **)&orig_availability_version_check);
        WFLog(@"HOOKED _availability_version_check (iOS requirements <= %s only)", sVersion);
    } else {
        WFLog(@"_availability_version_check not available on this iOS; skipped");
    }
    if ((p = dlsym(RTLD_DEFAULT, "_CFCopySystemVersionDictionary"))) {
        MSHookFunction(p, (void *)wf_CFCopySystemVersionDictionary, (void **)&orig_CFCopySystemVersionDictionary);
        WFLog(@"HOOKED _CFCopySystemVersionDictionary");
    } else {
        WFLog(@"_CFCopySystemVersionDictionary not found; skipped");
    }
}
