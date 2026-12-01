// WA15Fix - WFRuntime.m
// SPDX-License-Identifier: MIT

#import "WFRuntime.h"

#include <dlfcn.h>
#include <string.h>
#if __has_include(<ptrauth.h>)
#include <ptrauth.h>
#endif

static uintptr_t sCacheStart, sCacheEnd;

uintptr_t WFStripPtr(const void *p) {
#if __has_feature(ptrauth_calls)
    return (uintptr_t)ptrauth_strip(p, ptrauth_key_asia);
#else
    return (uintptr_t)p;
#endif
}

void WFRuntimeInit(void) {
    static dispatch_once_t once;
    dispatch_once(&once, ^{
        // Private but exported by libdyld since iOS 13; looked up at runtime.
        const void *(*range)(size_t *) = (const void *(*)(size_t *))dlsym(RTLD_DEFAULT, "_dyld_get_shared_cache_range");
        if (range) {
            size_t len = 0;
            const void *start = range(&len);
            if (start && len) {
                sCacheStart = WFStripPtr(start);
                sCacheEnd = sCacheStart + len;
            }
        }
    });
}

BOOL WFAddressIsInSharedCache(const void *addr) {
    uintptr_t a = WFStripPtr(addr);
    if (sCacheEnd) return a >= sCacheStart && a < sCacheEnd;
    // Fallback (API unavailable): decide by the image path.
    Dl_info info;
    if (!dladdr((const void *)a, &info) || !info.dli_fname) return NO;
    return strncmp(info.dli_fname, "/System/", 8) == 0 || strncmp(info.dli_fname, "/usr/lib/", 9) == 0;
}

BOOL WFAddressIsSystem(const void *addr) {
    if (WFAddressIsInSharedCache(addr)) return YES;
    Dl_info info;
    if (!dladdr((const void *)WFStripPtr(addr), &info) || !info.dli_fname) return NO;
    return strncmp(info.dli_fname, "/System/", 8) == 0 || strncmp(info.dli_fname, "/usr/lib/", 9) == 0;
}

const char *WFImageNameForAddress(const void *addr) {
    Dl_info info;
    if (!dladdr((const void *)WFStripPtr(addr), &info) || !info.dli_fname) return NULL;
    const char *slash = strrchr(info.dli_fname, '/');
    return slash ? slash + 1 : info.dli_fname;
}

NSString *WFDescribePatchedFunction(const void *fn) {
    if (!fn) return nil;
    const uint32_t *ins = (const uint32_t *)WFStripPtr(fn);
    uint32_t i0 = ins[0];

    // b <imm26>
    if ((i0 & 0xFC000000u) == 0x14000000u) {
        int64_t imm = (int64_t)(i0 & 0x03FFFFFFu);
        if (imm & 0x02000000) imm -= 0x04000000;
        const void *dest = (const uint8_t *)ins + imm * 4;
        const char *owner = WFImageNameForAddress(dest);
        if (owner && !WFAddressIsSystem(dest)) return [NSString stringWithFormat:@"branch to %s", owner];
        return nil; // ordinary tail call into another system function
    }
    // ldr x16, #8 ; br x16 ; .quad target   (absolute inline hook)
    if (i0 == 0x58000050u && ins[1] == 0xD61F0200u) {
        const void *dest = (const void *)*(const uint64_t *)(ins + 2);
        const char *owner = WFImageNameForAddress(dest);
        return [NSString stringWithFormat:@"absolute jump to %s", owner ?: "unknown code"];
    }
    // brk #1 (ElleKit exception-based hook)
    if (i0 == 0xD4200020u) return @"breakpoint-based hook (ElleKit)";
    // adrp xN ; add xN ; br xN  (ElleKit page branch)
    if ((i0 & 0x9F000000u) == 0x90000000u && (ins[1] & 0xFF000000u) == 0x91000000u &&
        (ins[2] & 0xFFFFFC1Fu) == 0xD61F0000u) {
        return @"page-branch hook (owner unknown)";
    }
    return nil;
}
