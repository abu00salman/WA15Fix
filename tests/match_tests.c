// Host-side unit tests for Sources/WFMatch.c (compiled with the build host's cc).
// SPDX-License-Identifier: MIT

#include "../Sources/WFMatch.h"

#include <stdio.h>
#include <string.h>

static int failures = 0;

static void expect_action(const char *ident, WFAction action, WFCategory cat) {
    WFMatchResult r = WFClassifyIdentifier(ident, strlen(ident));
    if (r.action != action || (action != WFActionNone && r.category != cat)) {
        printf("FAIL classify %-45s got action=%d cat=%d want action=%d cat=%d\n", ident, r.action, r.category, action, cat);
        failures++;
    } else {
        printf("ok   classify %-45s action=%d cat=%d\n", ident, r.action, r.category);
    }
}

static void expect_swift(const char *sym, const char *ident) {
    const char *out = NULL;
    size_t len = 0;
    int ok = WFSwiftBoolAccessor(sym, &out, &len);
    if (ident == NULL) {
        if (ok) {
            printf("FAIL swift   %-60s unexpectedly matched '%.*s'\n", sym, (int)len, out);
            failures++;
        } else {
            printf("ok   swift   %-60s rejected\n", sym);
        }
        return;
    }
    if (!ok || len != strlen(ident) || strncmp(out, ident, len) != 0) {
        printf("FAIL swift   %-60s got ok=%d '%.*s' want '%s'\n", sym, ok, ok ? (int)len : 0, ok ? out : "", ident);
        failures++;
    } else {
        printf("ok   swift   %-60s -> %s\n", sym, ident);
    }
}

static void expect_version(const char *s, int ok, long a, long b, long c) {
    long x = -1, y = -1, z = -1;
    int r = WFParseVersion(s, &x, &y, &z);
    if (r != ok || (ok && (x != a || y != b || z != c))) {
        printf("FAIL version '%s' got %d %ld.%ld.%ld\n", s, r, x, y, z);
        failures++;
    } else {
        printf("ok   version '%s'\n", s);
    }
}

int main(void) {
    // Deprecation targets -> NO
    expect_action("WAIsPlatformDeprecated", WFActionReturnNO, WFCategoryDeprecation);
    expect_action("WAShouldShowPlatformDeprecationNags", WFActionReturnNO, WFCategoryDeprecation);
    expect_action("isPlatformDeprecated", WFActionReturnNO, WFCategoryDeprecation);
    expect_action("isOSVersionDeprecated", WFActionReturnNO, WFCategoryDeprecation);
    expect_action("iOSVersionUnsupported", WFActionReturnNO, WFCategoryDeprecation);
    expect_action("isRunningUnsupportedOS", WFActionReturnNO, WFCategoryDeprecation);
    expect_action("shouldShowPlatformDeprecationBanner", WFActionReturnNO, WFCategoryDeprecation);
    // Expiry targets -> NO
    expect_action("isBuildExpired", WFActionReturnNO, WFCategoryExpiry);
    expect_action("buildIsExpired", WFActionReturnNO, WFCategoryExpiry);
    expect_action("isAppVersionExpired", WFActionReturnNO, WFCategoryExpiry);
    // Exact "supported" -> YES
    expect_action("isPlatformSupported", WFActionReturnYES, WFCategoryDeprecation);
    expect_action("isOSVersionSupported", WFActionReturnYES, WFCategoryDeprecation);
    // Must NOT match
    expect_action("isPlatformSupportedForPasskeys", WFActionNone, WFCategoryNone);
    expect_action("videosUnsupported", WFActionNone, WFCategoryNone);
    expect_action("isDeprecated", WFActionNone, WFCategoryNone);
    expect_action("isExpired", WFActionNone, WFCategoryNone);
    expect_action("setPlatformDeprecated:", WFActionNone, WFCategoryNone);
    expect_action("setIsBuildExpired", WFActionNone, WFCategoryNone);
    expect_action("isMediaExpired", WFActionNone, WFCategoryNone);
    expect_action("platformDeprecationDate", WFActionNone, WFCategoryNone);
    expect_action("isMacOSDeprecatedAPIUsed", WFActionNone, WFCategoryNone);
    expect_action("hasShownPlatformDeprecationNag", WFActionNone, WFCategoryNone);

    // Swift manglings
    expect_swift("_$s13SharedModules20PlatformDeprecationC20isPlatformDeprecatedSbvg", "isPlatformDeprecated");
    expect_swift("_$s13SharedModules20PlatformDeprecationC20isPlatformDeprecatedSbvgZ", "isPlatformDeprecated");
    expect_swift("_$s7WACore6ConfigV14isBuildExpiredSbyF", "isBuildExpired");
    expect_swift("_$s7WACore6ConfigV14isBuildExpiredSbyFZ", "isBuildExpired");
    expect_swift("_$s7WACore5Int3214isBuildExpiredSbvg", "isBuildExpired");
    // Rejections: throwing, dispatch thunk, descriptor, optional Bool, non-Swift
    expect_swift("_$s7WACore6ConfigV14isBuildExpiredSbyKF", NULL);
    expect_swift("_$s7WACore6ConfigV14isBuildExpiredSbvgTj", NULL);
    expect_swift("_$s7WACore6ConfigV14isBuildExpiredSbvgTq", NULL);
    expect_swift("_$s7WACore6ConfigV14isBuildExpiredSbSgvg", NULL);
    expect_swift("_WAIsPlatformDeprecated", NULL);
    expect_swift("_$s7WACore6ConfigV014isBuildExpiredSbvg", "isBuildExpired"); // leading zero digit is skipped, '14' still parses

    // Versions
    expect_version("15.5", 1, 15, 5, 0);
    expect_version("15.4.1", 1, 15, 4, 1);
    expect_version("16", 1, 16, 0, 0);
    expect_version("", 0, 0, 0, 0);
    expect_version("15.x", 0, 0, 0, 0);
    expect_version("15..5", 0, 0, 0, 0);
    if (WFPackVersion(15, 5, 0) != 0x000F0500u) { printf("FAIL pack\n"); failures++; } else printf("ok   pack 15.5.0\n");

    printf("\n%s: %d failure(s)\n", failures ? "FAILED" : "PASSED", failures);
    return failures ? 1 : 0;
}
