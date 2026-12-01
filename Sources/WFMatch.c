// WA15Fix - WFMatch.c
// SPDX-License-Identifier: MIT

#include "WFMatch.h"

#include <ctype.h>
#include <stdio.h>
#include <stdlib.h>
#include <string.h>

#define WF_MAX_WORDS 24
#define WF_MAX_WORD 40

typedef struct {
    int count;
    char words[WF_MAX_WORDS][WF_MAX_WORD];
} WFWords;

static void wf_push(WFWords *w, const char *s, size_t n) {
    if (n == 0 || w->count >= WF_MAX_WORDS) return;
    if (n >= WF_MAX_WORD) n = WF_MAX_WORD - 1;
    for (size_t i = 0; i < n; i++) w->words[w->count][i] = (char)tolower((unsigned char)s[i]);
    w->words[w->count][n] = '\0';
    w->count++;
}

// camelCase / PascalCase / ACRONYMWord / snake_case splitter.
static void wf_split(const char *s, size_t len, WFWords *w) {
    w->count = 0;
    size_t start = 0;
    for (size_t i = 0; i < len; i++) {
        unsigned char c = (unsigned char)s[i];
        if (!isalnum(c)) {
            wf_push(w, s + start, i - start);
            start = i + 1;
            continue;
        }
        if (i > start) {
            unsigned char p = (unsigned char)s[i - 1];
            int boundary = 0;
            if (isupper(c) && (islower(p) || isdigit(p))) boundary = 1;                       // fooBar
            else if (isupper(c) && isupper(p) && i + 1 < len && islower((unsigned char)s[i + 1])) boundary = 1; // OSVersion
            else if (isdigit(c) && !isdigit(p)) boundary = 1;
            else if (!isdigit(c) && isdigit(p)) boundary = 1;
            if (boundary) {
                wf_push(w, s + start, i - start);
                start = i;
            }
        }
    }
    wf_push(w, s + start, len - start);

    // "iOS" splits into "i" + "os": merge back into "ios". Do the same for other
    // Apple OS names so that e.g. "macOSDeprecated" is not read as "os deprecated".
    static const char *const kOSPrefixes[] = {"i", "mac", "tv", "watch", "vision"};
    for (int i = 0; i + 1 < w->count; i++) {
        if (strcmp(w->words[i + 1], "os") != 0) continue;
        for (size_t k = 0; k < sizeof(kOSPrefixes) / sizeof(kOSPrefixes[0]); k++) {
            if (strcmp(w->words[i], kOSPrefixes[k]) != 0) continue;
            char merged[WF_MAX_WORD];
            snprintf(merged, sizeof(merged), "%sos", kOSPrefixes[k]);
            strcpy(w->words[i], merged);
            for (int j = i + 1; j + 1 < w->count; j++) strcpy(w->words[j], w->words[j + 1]);
            w->count--;
            break;
        }
    }
}

// Word sequences that mean "this OS / build is blocked". Answering NO to such a
// question is always the "keep working" answer. Matched as a contiguous run of
// words anywhere in the identifier.
static const char *const kBlockedPatterns[][6] = {
    {"platform", "deprecated", NULL},
    {"platform", "is", "deprecated", NULL},
    {"deprecated", "platform", NULL},
    {"show", "platform", "deprecation", NULL},
    {"os", "deprecated", NULL},
    {"os", "version", "deprecated", NULL},
    {"os", "is", "deprecated", NULL},
    {"ios", "deprecated", NULL},
    {"ios", "version", "deprecated", NULL},
    {"deprecated", "os", NULL},
    {"os", "unsupported", NULL},
    {"os", "version", "unsupported", NULL},
    {"ios", "unsupported", NULL},
    {"ios", "version", "unsupported", NULL},
    {"unsupported", "os", NULL},
    {"unsupported", "ios", NULL},
    {"platform", "unsupported", NULL},
    {"unsupported", "platform", NULL},
    {"os", "version", "too", "old", NULL},
    {"ios", "version", "too", "old", NULL},
    {"build", "expired", NULL},
    {"build", "is", "expired", NULL},
    {"expired", "build", NULL},
    {"app", "expired", NULL},
    {"app", "version", "expired", NULL},
    {"client", "expired", NULL},
};

// Whole-identifier matches only: answering YES is riskier than answering NO
// (it could enable a feature path), so these must match exactly.
static const char *const kSupportedExact[][7] = {
    {"is", "platform", "supported", NULL},
    {"is", "current", "platform", "supported", NULL},
    {"is", "os", "supported", NULL},
    {"is", "os", "version", "supported", NULL},
    {"is", "current", "os", "supported", NULL},
    {"is", "current", "os", "version", "supported", NULL},
    {"is", "ios", "version", "supported", NULL},
    {"is", "system", "version", "supported", NULL},
};

static int wf_pattern_len(const char *const *p) {
    int n = 0;
    while (p[n]) n++;
    return n;
}

static int wf_contains_run(const WFWords *w, const char *const *p) {
    int pl = wf_pattern_len(p);
    for (int i = 0; i + pl <= w->count; i++) {
        int ok = 1;
        for (int j = 0; j < pl; j++) {
            if (strcmp(w->words[i + j], p[j]) != 0) { ok = 0; break; }
        }
        if (ok) return 1;
    }
    return 0;
}

static int wf_equals(const WFWords *w, const char *const *p) {
    int pl = wf_pattern_len(p);
    if (pl != w->count) return 0;
    for (int j = 0; j < pl; j++) if (strcmp(w->words[j], p[j]) != 0) return 0;
    return 1;
}

WFMatchResult WFClassifyIdentifier(const char *ident, size_t len) {
    WFMatchResult r = {WFActionNone, WFCategoryNone};
    if (!ident || len == 0 || len > 200) return r;
    if (memchr(ident, ':', len)) return r; // ObjC selectors with arguments are never targets

    WFWords w;
    wf_split(ident, len, &w);
    if (w.count == 0) return r;

    // Setters / mutators are never targets.
    const char *first = w.words[0];
    if (strcmp(first, "set") == 0 || strcmp(first, "mark") == 0 || strcmp(first, "update") == 0 ||
        strcmp(first, "reset") == 0 || strcmp(first, "clear") == 0) {
        return r;
    }

    for (size_t i = 0; i < sizeof(kSupportedExact) / sizeof(kSupportedExact[0]); i++) {
        if (wf_equals(&w, kSupportedExact[i])) {
            r.action = WFActionReturnYES;
            r.category = WFCategoryDeprecation;
            return r;
        }
    }
    for (size_t i = 0; i < sizeof(kBlockedPatterns) / sizeof(kBlockedPatterns[0]); i++) {
        if (wf_contains_run(&w, kBlockedPatterns[i])) {
            r.action = WFActionReturnNO;
            int expiry = 0;
            for (int j = 0; kBlockedPatterns[i][j]; j++) {
                if (strcmp(kBlockedPatterns[i][j], "expired") == 0) expiry = 1;
            }
            r.category = expiry ? WFCategoryExpiry : WFCategoryDeprecation;
            return r;
        }
    }
    return r;
}

int WFNameMightBeInteresting(const char *name) {
    if (!name) return 0;
    return strstr(name, "eprecat") != NULL || strstr(name, "xpire") != NULL ||
           strstr(name, "upported") != NULL || strstr(name, "TooOld") != NULL;
}

static int wf_is_ident_char(char c) {
    return isalnum((unsigned char)c) || c == '_';
}

static int wf_ends_with(const char *s, size_t n, const char *suf) {
    size_t m = strlen(suf);
    return n > m && memcmp(s + n - m, suf, m) == 0;
}

int WFSwiftBoolAccessor(const char *sym, const char **identOut, size_t *identLenOut) {
    if (!sym) return 0;
    const char *s = sym;
    if (s[0] == '_') s++;
    if (!(s[0] == '$' && (s[1] == 's' || s[1] == 'S'))) return 0;

    size_t n = strlen(s);
    static const char *const kSuffixes[] = {"SbvgZ", "SbyFZ", "Sbvg", "SbyF"};
    size_t p = 0;
    for (size_t i = 0; i < sizeof(kSuffixes) / sizeof(kSuffixes[0]); i++) {
        if (wf_ends_with(s, n, kSuffixes[i])) {
            p = n - strlen(kSuffixes[i]);
            break;
        }
    }
    if (p < 4) return 0;

    // Find "<decimal length><identifier>" ending exactly at p.
    for (size_t k = 1; k <= 120 && k + 1 < p; k++) {
        size_t start = p - k;
        if (!wf_is_ident_char(s[start])) break; // walked past the identifier region
        if (isdigit((unsigned char)s[start])) continue; // identifiers never start with a digit
        size_t d = start;
        unsigned long val = 0, mul = 1;
        for (int nd = 1; nd <= 3 && d >= 1 && isdigit((unsigned char)s[d - 1]); nd++) {
            d--;
            val += (unsigned long)(s[d] - '0') * mul;
            mul *= 10;
            if (s[d] != '0' && val == k) {
                if (identOut) *identOut = s + start;
                if (identLenOut) *identLenOut = k;
                return 1;
            }
        }
    }
    return 0;
}

int WFParseVersion(const char *s, long *major, long *minor, long *patch) {
    if (!s || !*s) return 0;
    long parts[3] = {0, 0, 0};
    int idx = 0;
    const char *c = s;
    while (*c && idx < 3) {
        if (!isdigit((unsigned char)*c)) return 0;
        char *end = NULL;
        long v = strtol(c, &end, 10);
        if (end == c || v < 0 || v > 255) return 0;
        parts[idx++] = v;
        c = end;
        if (*c == '.') c++;
        else if (*c) return 0;
    }
    if (*c) return 0;
    if (major) *major = parts[0];
    if (minor) *minor = parts[1];
    if (patch) *patch = parts[2];
    return idx >= 1;
}

unsigned int WFPackVersion(long major, long minor, long patch) {
    return ((unsigned int)major << 16) | (((unsigned int)minor & 0xff) << 8) | ((unsigned int)patch & 0xff);
}

int WFCapabilityAllows(unsigned int real, unsigned int req, unsigned int floor, unsigned int spoof, int callerAllowed) {
    if (real >= req) return 1;            // truly available: always YES
    if (!callerAllowed) return 0;         // system / unknown caller: real answer
    if (req > spoof) return 0;            // never claim more than the spoofed version
    return req >= floor ? 1 : 0;          // only the window [floor, spoof]
}

char *WFRedactInPlace(char *s) {
    if (!s) return s;
    size_t n = strlen(s);
    // 1) e-mail-like tokens: mask the whole token around '@' (also masks JIDs).
    for (size_t i = 0; i < n; i++) {
        if (s[i] != '@') continue;
        size_t a = i, b = i;
        while (a > 0 && (isalnum((unsigned char)s[a - 1]) || strchr("._+-", s[a - 1]))) a--;
        while (b + 1 < n && (isalnum((unsigned char)s[b + 1]) || strchr("._-", s[b + 1]))) b++;
        if (a < i && b > i) {
            for (size_t k = a; k <= b; k++) s[k] = '*';
        }
        i = b;
    }
    // 2) runs of 6+ decimal digits (not part of a 0x hex literal).
    size_t i = 0;
    while (i < n) {
        if (!isdigit((unsigned char)s[i])) { i++; continue; }
        size_t j = i;
        while (j < n && isdigit((unsigned char)s[j])) j++;
        int hex = (i >= 2 && s[i - 2] == '0' && (s[i - 1] == 'x' || s[i - 1] == 'X')) ||
                  (i >= 1 && isxdigit((unsigned char)s[i - 1]) && !isdigit((unsigned char)s[i - 1])) ||
                  (j < n && isxdigit((unsigned char)s[j]) && !isdigit((unsigned char)s[j]));
        if (!hex && j - i >= 6) {
            for (size_t k = i; k < j; k++) s[k] = '#';
        }
        i = j;
    }
    return s;
}
