// WA15Fix - WFMatch.h
// Pure C name classification helpers. No Objective-C, no Apple-only headers,
// so the logic can be unit-tested on the build host (see tests/).
//
// SPDX-License-Identifier: MIT

#ifndef WF_MATCH_H
#define WF_MATCH_H

#include <stddef.h>

#ifdef __cplusplus
extern "C" {
#endif

typedef enum {
    WFActionNone = 0,
    WFActionReturnNO = 1,   // "is deprecated / expired / unsupported" -> NO
    WFActionReturnYES = 2,  // "is platform supported" (exact names only) -> YES
} WFAction;

typedef enum {
    WFCategoryNone = 0,
    WFCategoryDeprecation = 1, // OS / platform deprecation checks
    WFCategoryExpiry = 2,      // app build expiry checks
} WFCategory;

typedef struct {
    WFAction action;
    WFCategory category;
} WFMatchResult;

// Classifies an identifier (an Objective-C selector without ':' or a Swift
// identifier) by splitting it into camelCase words and matching narrow word
// sequences. Returns {WFActionNone, WFCategoryNone} when it is not a target.
WFMatchResult WFClassifyIdentifier(const char *ident, size_t len);

// Cheap pre-filter used before the more expensive classification.
// Returns 1 if the (mangled or plain) name contains a token worth inspecting.
int WFNameMightBeInteresting(const char *name);

// Swift accessor detection.
// Returns 1 when `sym` is a Swift symbol whose mangling proves it is one of:
//   <ident>Sbvg   instance property getter returning Swift.Bool
//   <ident>SbvgZ  static  property getter returning Swift.Bool
//   <ident>SbyF   instance method, no parameters, returning Swift.Bool
//   <ident>SbyFZ  static  method, no parameters, returning Swift.Bool
// (non-throwing, non-async: those manglings end differently and are rejected).
// On success *identOut / *identLenOut point at the final identifier inside sym.
int WFSwiftBoolAccessor(const char *sym, const char **identOut, size_t *identLenOut);

// Parses "15", "15.5" or "15.5.1" into numbers. Returns 1 on success.
int WFParseVersion(const char *s, long *major, long *minor, long *patch);

// Packs a version like dyld does for _availability_version_check: 0xMMMMmmpp.
unsigned int WFPackVersion(long major, long minor, long patch);

#ifdef __cplusplus
}
#endif

#endif
