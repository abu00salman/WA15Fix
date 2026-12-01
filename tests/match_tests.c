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

    // Capability window (v1.1). Versions packed 0xMMMMmmpp.
    const unsigned R152 = WFPackVersion(15, 2, 0), R1541 = WFPackVersion(15, 4, 1);
    const unsigned V153 = WFPackVersion(15, 3, 0), V154 = WFPackVersion(15, 4, 0), V155 = WFPackVersion(15, 5, 0);
    const unsigned V156 = WFPackVersion(15, 6, 0), V16 = WFPackVersion(16, 0, 0), V150 = WFPackVersion(15, 0, 0);
    struct { unsigned real, req, floor, spoof; int caller, want; const char *what; } cap[] = {
        {R152, V150, V155, V155, 1, 1, "15.2 asks 15.0 -> real YES"},
        {R152, V153, V155, V155, 1, 0, "15.2 asks 15.3 -> NO (conservative, avoids missing APIs)"},
        {R152, V154, V155, V155, 1, 0, "15.2 asks 15.4 -> NO (conservative)"},
        {R152, V155, V155, V155, 1, 1, "15.2 asks 15.5 -> YES (WhatsApp minimum)"},
        {R152, V155, V155, V155, 0, 0, "15.2 asks 15.5 from system caller -> NO"},
        {R152, V156, V155, V155, 1, 0, "15.2 asks 15.6 -> NO"},
        {R152, V16, V155, V155, 1, 0, "15.2 asks 16.0 -> NO"},
        {R1541, V154, 0, V155, 1, 1, "15.4.1 v1.0 profile asks 15.4 -> YES (real)"},
        {R1541, V155, 0, V155, 1, 1, "15.4.1 v1.0 profile asks 15.5 -> YES (same as v1.0.0)"},
        {R1541, V156, 0, V155, 1, 0, "15.4.1 v1.0 profile asks 15.6 -> NO (same as v1.0.0)"},
        {R152, V153, 0, V155, 1, 1, "15.2 forced v1.0 profile asks 15.3 -> YES (v1.0.0 behaviour)"},
    };
    for (size_t i = 0; i < sizeof(cap) / sizeof(cap[0]); i++) {
        int got = WFCapabilityAllows(cap[i].real, cap[i].req, cap[i].floor, cap[i].spoof, cap[i].caller);
        if (got != cap[i].want) { printf("FAIL capability %s (got %d)\n", cap[i].what, got); failures++; }
        else printf("ok   capability %s\n", cap[i].what);
    }

    // Redaction
    struct { const char *in, *want; } red[] = {
        {"chat 491701234567@s.whatsapp.net failed", "chat *************************** failed"},
        {"user me.name+x@example.com", "user *********************"},
        {"-[NSObject foo:]: unrecognized selector sent to instance 0x2834a1b80", "-[NSObject foo:]: unrecognized selector sent to instance 0x2834a1b80"},
        {"phone +966512345678 x", "phone +############ x"},
        {"iOS 15.2 build 19C56 code 12345", "iOS 15.2 build 19C56 code 12345"},
    };
    for (size_t i = 0; i < sizeof(red) / sizeof(red[0]); i++) {
        char buf[256];
        snprintf(buf, sizeof(buf), "%s", red[i].in);
        WFRedactInPlace(buf);
        if (strcmp(buf, red[i].want) != 0) { printf("FAIL redact '%s' -> '%s' want '%s'\n", red[i].in, buf, red[i].want); failures++; }
        else printf("ok   redact %s\n", red[i].in);
    }

    printf("\n%s: %d failure(s)\n", failures ? "FAILED" : "PASSED", failures);
    return failures ? 1 : 0;
}
