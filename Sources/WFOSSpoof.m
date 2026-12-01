// WA15Fix - WFOSSpoof.m
// SPDX-License-Identifier: MIT

#import "WFOSSpoof.h"
#import "WFLog.h"
#import "WFMatch.h"
#import "WFRuntime.h"
#import "WFSafety.h"

#import <substrate.h>
#include <CoreFoundation/CoreFoundation.h>
#include <dlfcn.h>
#include <errno.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <string.h>
#include <sys/sysctl.h>

static BOOL sActive;
static WFOSSpoofPolicy sPolicy;
static NSOperatingSystemVersion sReal, sSpoof;
static char sVersion[16], sBuild[16];
static unsigned int sSpoofPacked, sRealPacked;
static NSString *sVersionNS, *sBuildNS;

// --- helpers -------------------------------------------------------------------

static os_unfair_lock sHitLock = OS_UNFAIR_LOCK_INIT;
static const char *sHitSeen[48];
static int sHitCount;

static void wf_note_hit(const char *what, const char *detail) {
    BOOL first = YES;
    os_unfair_lock_lock(&sHitLock);
    for (int i = 0; i < sHitCount; i++) {
        if (sHitSeen[i] == what) { first = NO; break; }
    }
    if (first && sHitCount < 48) sHitSeen[sHitCount++] = what;
    os_unfair_lock_unlock(&sHitLock);
    if (first) WFLog(@"ACTIVE: OS-version layer used via %s%s%s", what, detail ? " " : "", detail ?: "");
}

static unsigned int wf_pack(NSOperatingSystemVersion v) {
    long minor = v.minorVersion > 255 ? 255 : (v.minorVersion < 0 ? 0 : v.minorVersion);
    long patch = v.patchVersion > 255 ? 255 : (v.patchVersion < 0 ? 0 : v.patchVersion);
    long major = v.majorVersion > 65535 ? 65535 : (v.majorVersion < 0 ? 0 : v.majorVersion);
    return WFPackVersion(major, minor, patch);
}

// Is the code that called us allowed to see the spoofed version?
static inline BOOL wf_caller_ok(const void *ra) {
    if (!sPolicy.callerScoped) return YES;
    return !WFAddressIsInSharedCache(ra);
}

static inline BOOL wf_report_for(const void *ra) {
    return sActive && sPolicy.reported && wf_caller_ok(ra);
}

static inline BOOL wf_capability(unsigned int req, const void *ra) {
    if (!sActive) return NO;
    return WFCapabilityAllows(sRealPacked, req, sPolicy.floorPacked, sSpoofPacked, wf_caller_ok(ra)) ? YES : NO;
}

BOOL WFOSSpoofPrepare(NSOperatingSystemVersion real, long major, long minor, long patch, const char *versionString,
                      const char *buildString, WFOSSpoofPolicy policy) {
    sPolicy = policy;
    sReal = real;
    sSpoof.majorVersion = major;
    sSpoof.minorVersion = minor;
    sSpoof.patchVersion = patch;
    strlcpy(sVersion, versionString ?: "15.5", sizeof(sVersion));
    strlcpy(sBuild, buildString ?: "19F77", sizeof(sBuild));
    sVersionNS = [NSString stringWithUTF8String:sVersion];
    sBuildNS = [NSString stringWithUTF8String:sBuild];
    sSpoofPacked = WFPackVersion(major, minor, patch);
    sRealPacked = wf_pack(real);
    // Only spoof upwards: a device already at/above the target is left alone.
    sActive = sSpoofPacked > sRealPacked;
    if (sActive) {
        WFLog(@"OS-version policy '%s': reported values %s%s; version checks answer YES for iOS %u.%u.%u - %s %s",
              policy.profileName, policy.reported ? "spoofed" : "NOT spoofed",
              policy.callerScoped ? " (WhatsApp/tweak callers only, Apple system code sees the real version)" : " (whole WhatsApp process, as v1.0.0)",
              policy.floorPacked ? policy.floorPacked >> 16 : 0, policy.floorPacked ? (policy.floorPacked >> 8) & 0xff : 0,
              policy.floorPacked ? policy.floorPacked & 0xff : 0, sVersion,
              policy.floorPacked ? "(narrow window: newer-API checks keep their real answer)" : "(any requirement up to the spoofed version, as v1.0.0)");
    }
    return sActive;
}

BOOL WFOSSpoofIsActive(void) { return sActive; }

// --- Objective-C hooks -----------------------------------------------------------

static IMP o_systemVersion, o_osVersion, o_osVersionString, o_atLeast, o_dictFile, o_dictURL;

static NSString *wf_systemVersion(id self, SEL _cmd) {
    const void *ra = __builtin_return_address(0);
    NSString *real = ((NSString * (*)(id, SEL)) o_systemVersion)(self, _cmd);
    if (!wf_report_for(ra)) return real;
    wf_note_hit("-[UIDevice systemVersion]", NULL);
    return sVersionNS;
}

static NSOperatingSystemVersion wf_osVersion(id self, SEL _cmd) {
    const void *ra = __builtin_return_address(0);
    if (!wf_report_for(ra)) return ((NSOperatingSystemVersion(*)(id, SEL))o_osVersion)(self, _cmd);
    wf_note_hit("-[NSProcessInfo operatingSystemVersion]", NULL);
    return sSpoof;
}

static NSString *wf_osVersionString(id self, SEL _cmd) {
    const void *ra = __builtin_return_address(0);
    if (!wf_report_for(ra)) return ((NSString * (*)(id, SEL)) o_osVersionString)(self, _cmd);
    wf_note_hit("-[NSProcessInfo operatingSystemVersionString]", NULL);
    return [NSString stringWithFormat:@"Version %@ (Build %@)", sVersionNS, sBuildNS];
}

static BOOL wf_atLeast(id self, SEL _cmd, NSOperatingSystemVersion v) {
    const void *ra = __builtin_return_address(0);
    BOOL real = ((BOOL(*)(id, SEL, NSOperatingSystemVersion))o_atLeast)(self, _cmd, v);
    if (real || !sActive) return real;
    BOOL yes = wf_capability(wf_pack(v), ra);
    if (yes) wf_note_hit("-[NSProcessInfo isOperatingSystemAtLeastVersion:]", NULL);
    return yes;
}

static id wf_patch_plist(Class cls, id path, id result, const void *ra) {
    NSString *p = [path isKindOfClass:[NSURL class]] ? [(NSURL *)path path] : path;
    if (![p isKindOfClass:[NSString class]] || ![p hasSuffix:@"/SystemVersion.plist"]) return result;
    if (![result isKindOfClass:[NSDictionary class]] || !wf_report_for(ra)) return result;
    NSMutableDictionary *m = [result mutableCopy];
    m[@"ProductVersion"] = sVersionNS;
    m[@"ProductBuildVersion"] = sBuildNS;
    wf_note_hit("SystemVersion.plist read", NULL);
    return [cls isSubclassOfClass:[NSMutableDictionary class]] ? m : [m copy];
}

static id wf_dictFile(id self, SEL _cmd, NSString *path) {
    const void *ra = __builtin_return_address(0);
    id r = ((id(*)(id, SEL, NSString *))o_dictFile)(self, _cmd, path);
    return wf_patch_plist(self, path, r, ra);
}

static id wf_dictURL(id self, SEL _cmd, NSURL *url) {
    const void *ra = __builtin_return_address(0);
    id r = ((id(*)(id, SEL, NSURL *))o_dictURL)(self, _cmd, url);
    return wf_patch_plist(self, url, r, ra);
}

typedef struct {
    const char *cls;
    const char *sel;
    BOOL classMethod;
    char retKind;          // '@' object, '{' struct, 'B' BOOL (also accepts 'c')
    NSUInteger nargs;      // including self and _cmd
    NSUInteger retLength;  // 0 = don't check
    IMP repl;
    IMP *orig;
    const char *label;
} WFObjCHookSpec;

static BOOL wf_hook_objc(const WFObjCHookSpec *s) {
    Class c = objc_getClass(s->cls);
    if (!c) {
        WFLog(@"SKIPPED %s: class %s not available on this iOS", s->label, s->cls);
        return NO;
    }
    Class target = s->classMethod ? object_getClass(c) : c;
    SEL sel = sel_registerName(s->sel);
    Method m = class_getInstanceMethod(target, sel);
    if (!m) {
        WFLog(@"SKIPPED %s: method not available on this iOS", s->label);
        return NO;
    }
    const char *enc = method_getTypeEncoding(m);
    BOOL okSig = NO;
    @try {
        NSMethodSignature *sig = enc ? [NSMethodSignature signatureWithObjCTypes:enc] : nil;
        if (sig && sig.numberOfArguments == s->nargs) {
            char r = sig.methodReturnType[0];
            okSig = (r == s->retKind) || (s->retKind == 'B' && r == 'c');
            if (okSig && s->retLength) okSig = sig.methodReturnLength == s->retLength;
        }
    } @catch (__unused NSException *e) {
        okSig = NO;
    }
    if (!okSig) {
        WFLog(@"SKIPPED %s: unexpected signature %s", s->label, enc ?: "?");
        return NO;
    }

    IMP current = method_getImplementation(m);
    if (!WFAddressIsSystem((const void *)current)) {
        const char *owner = WFImageNameForAddress((const void *)current);
        WFLog(@"WARNING: %s was already replaced by %s before WA15Fix loaded (another tweak). WA15Fix chains to it.",
              s->label, owner ?: "unknown code");
    }
    MSHookMessageEx(target, sel, s->repl, s->orig);
    if (!*s->orig) {
        WFLog(@"ERROR: hooking %s failed", s->label);
        return NO;
    }
    WFSafetyTrackObjCHook(target, sel, s->repl, s->label);
    WFLog(@"HOOKED %s", s->label);
    return YES;
}

void WFOSSpoofInstallObjCHooks(void) {
    if (!sActive) return;
    const WFObjCHookSpec specs[] = {
        {"UIDevice", "systemVersion", NO, '@', 2, 0, (IMP)wf_systemVersion, &o_systemVersion, "-[UIDevice systemVersion]"},
        {"NSProcessInfo", "operatingSystemVersion", NO, '{', 2, sizeof(NSOperatingSystemVersion), (IMP)wf_osVersion, &o_osVersion,
         "-[NSProcessInfo operatingSystemVersion]"},
        {"NSProcessInfo", "operatingSystemVersionString", NO, '@', 2, 0, (IMP)wf_osVersionString, &o_osVersionString,
         "-[NSProcessInfo operatingSystemVersionString]"},
        {"NSProcessInfo", "isOperatingSystemAtLeastVersion:", NO, 'B', 3, 0, (IMP)wf_atLeast, &o_atLeast,
         "-[NSProcessInfo isOperatingSystemAtLeastVersion:]"},
    };
    for (size_t i = 0; i < sizeof(specs) / sizeof(specs[0]); i++) {
        // Reported-value hooks are pointless when reported spoofing is off;
        // the capability hook stays.
        if (!sPolicy.reported && specs[i].repl != (IMP)wf_atLeast) continue;
        wf_hook_objc(&specs[i]);
    }
}

// --- sysctl ------------------------------------------------------------------------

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
    const void *ra = __builtin_return_address(0);
    if (name && oldlenp && !newp && wf_report_for(ra)) {
        if (strcmp(name, "kern.osproductversion") == 0) {
            wf_note_hit("sysctlbyname(kern.osproductversion)", NULL);
            return wf_fill_string(sVersion, oldp, oldlenp);
        }
        if (strcmp(name, "kern.osversion") == 0) {
            wf_note_hit("sysctlbyname(kern.osversion)", NULL);
            return wf_fill_string(sBuild, oldp, oldlenp);
        }
    }
    return orig_sysctlbyname(name, oldp, oldlenp, newp, newlen);
}

static int wf_sysctl(int *name, u_int namelen, void *oldp, size_t *oldlenp, void *newp, size_t newlen) {
    const void *ra = __builtin_return_address(0);
    if (name && namelen == 2 && oldlenp && !newp && wf_report_for(ra)) {
        if (name[0] == CTL_KERN && name[1] == KERN_OSVERSION) {
            wf_note_hit("sysctl(KERN_OSVERSION)", NULL);
            return wf_fill_string(sBuild, oldp, oldlenp);
        }
        if (sProductMibLen == 2 && name[0] == sProductMib[0] && name[1] == sProductMib[1]) {
            wf_note_hit("sysctl(kern.osproductversion)", NULL);
            return wf_fill_string(sVersion, oldp, oldlenp);
        }
    }
    return orig_sysctl(name, namelen, oldp, oldlenp, newp, newlen);
}

// --- _availability_version_check (Swift #available / ObjC @available) -------------

typedef struct {
    uint32_t platform;
    uint32_t version;
} wf_build_version_t;

#define WF_PLATFORM_IOS 2

static bool (*orig_availability_version_check)(uint32_t, const wf_build_version_t *);

static bool wf_availability_version_check(uint32_t count, const wf_build_version_t *versions) {
    const void *ra = __builtin_return_address(0);
    if (orig_availability_version_check(count, versions)) return true;
    if (!sActive || !versions) return false;
    for (uint32_t i = 0; i < count; i++) {
        if (versions[i].platform == WF_PLATFORM_IOS && wf_capability(versions[i].version, ra)) {
            wf_note_hit("_availability_version_check (#available)", NULL);
            return true;
        }
    }
    return false;
}

// --- Swift runtime: _stdlib_isOSVersionAtLeast(Word, Word, Word) -> Int1 ----------
// On iOS 15 the system Swift runtime may answer `#available` from
// -[NSProcessInfo operatingSystemVersion]. With caller-scoped spoofing that call
// comes from Apple code and gets the real version, so the Swift entry point is
// answered here with the same narrow window. Plain integer arguments: the Swift
// and C calling conventions agree for this signature.

static bool (*orig_stdlib_isOSVersionAtLeast)(intptr_t, intptr_t, intptr_t);

static bool wf_stdlib_isOSVersionAtLeast(intptr_t major, intptr_t minor, intptr_t patch) {
    const void *ra = __builtin_return_address(0);
    if (orig_stdlib_isOSVersionAtLeast(major, minor, patch)) return true;
    if (!sActive || major < 0 || minor < 0 || patch < 0) return false;
    NSOperatingSystemVersion req = {major, minor, patch};
    if (wf_capability(wf_pack(req), ra)) {
        wf_note_hit("Swift _stdlib_isOSVersionAtLeast (#available)", NULL);
        return true;
    }
    return false;
}

// --- _CFCopySystemVersionDictionary ------------------------------------------------

static CFDictionaryRef (*orig_CFCopySystemVersionDictionary)(void);

static CFDictionaryRef wf_CFCopySystemVersionDictionary(void) {
    const void *ra = __builtin_return_address(0);
    CFDictionaryRef d = orig_CFCopySystemVersionDictionary();
    if (!d || !wf_report_for(ra)) return d;
    CFMutableDictionaryRef m = CFDictionaryCreateMutableCopy(kCFAllocatorDefault, 0, d);
    if (!m) return d;
    CFRelease(d);
    CFDictionarySetValue(m, CFSTR("ProductVersion"), (__bridge CFStringRef)sVersionNS);
    CFDictionarySetValue(m, CFSTR("ProductBuildVersion"), (__bridge CFStringRef)sBuildNS);
    wf_note_hit("_CFCopySystemVersionDictionary", NULL);
    return m;
}

// --- installation -------------------------------------------------------------------

static void wf_hook_c(const char *symbol, void *repl, void **orig, const char *what) {
    void *p = dlsym(RTLD_DEFAULT, symbol);
    if (!p) {
        WFLog(@"SKIPPED %s: symbol not available on this iOS", symbol);
        return;
    }
    NSString *patched = WFDescribePatchedFunction(p);
    if (patched) {
        WFLog(@"WARNING: %s is already patched by another tweak (%@). WA15Fix chains to it.", symbol, patched);
    }
    MSHookFunction(p, repl, orig);
    if (!*orig) {
        WFLog(@"ERROR: hooking %s failed", symbol);
        return;
    }
    WFLog(@"HOOKED %s (%s)", symbol, what);
}

void WFOSSpoofInstallDeepHooks(void) {
    if (!sActive) return;

    if (sPolicy.reported) {
        size_t len = CTL_MAXNAME;
        if (sysctlnametomib("kern.osproductversion", sProductMib, &len) == 0) sProductMibLen = len;
        wf_hook_c("sysctlbyname", (void *)wf_sysctlbyname, (void **)&orig_sysctlbyname, "kern.osproductversion / kern.osversion only");
        wf_hook_c("sysctl", (void *)wf_sysctl, (void **)&orig_sysctl, "KERN_OSVERSION / kern.osproductversion MIB only");
        wf_hook_c("_CFCopySystemVersionDictionary", (void *)wf_CFCopySystemVersionDictionary,
                  (void **)&orig_CFCopySystemVersionDictionary, "ProductVersion / ProductBuildVersion");

        const WFObjCHookSpec plist[] = {
            {"NSDictionary", "dictionaryWithContentsOfFile:", YES, '@', 3, 0, (IMP)wf_dictFile, &o_dictFile,
             "+[NSDictionary dictionaryWithContentsOfFile:] (SystemVersion.plist only)"},
            {"NSDictionary", "dictionaryWithContentsOfURL:", YES, '@', 3, 0, (IMP)wf_dictURL, &o_dictURL,
             "+[NSDictionary dictionaryWithContentsOfURL:] (SystemVersion.plist only)"},
        };
        for (size_t i = 0; i < sizeof(plist) / sizeof(plist[0]); i++) wf_hook_objc(&plist[i]);
    }

    wf_hook_c("_availability_version_check", (void *)wf_availability_version_check, (void **)&orig_availability_version_check,
              "iOS requirements inside the policy window only");

    if (sPolicy.swiftStdlibHook) {
        wf_hook_c("$ss26_stdlib_isOSVersionAtLeastyBi1_Bw_BwBwtF", (void *)wf_stdlib_isOSVersionAtLeast,
                  (void **)&orig_stdlib_isOSVersionAtLeast, "Swift #available, policy window only");
    }
}
