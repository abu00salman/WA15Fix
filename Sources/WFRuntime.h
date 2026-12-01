// WA15Fix - WFRuntime.h
// Small runtime helpers: who owns an address, has a function already been
// patched by another tweak, pointer-auth stripping.
//
// SPDX-License-Identifier: MIT

#import <Foundation/Foundation.h>

#ifdef __cplusplus
extern "C" {
#endif

void WFRuntimeInit(void);

// Pointer with any pointer-authentication bits removed (no-op on arm64).
uintptr_t WFStripPtr(const void *p);

// YES if `addr` lies in the dyld shared cache (Apple system libraries/frameworks).
BOOL WFAddressIsInSharedCache(const void *addr);

// Last path component of the image containing `addr`, or NULL.
const char *WFImageNameForAddress(const void *addr);

// YES if the image file lives in the system (shared cache, /System, /usr/lib).
BOOL WFAddressIsSystem(const void *addr);

// If the first instructions of `fn` look like another tweak's inline hook,
// returns a short description (owner image if it can be determined); else nil.
NSString *WFDescribePatchedFunction(const void *fn);

#ifdef __cplusplus
}
#endif
