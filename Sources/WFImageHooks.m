// WA15Fix - WFImageHooks.m
//
// Strategy (all checks happen at runtime, nothing is assumed to exist):
//   1. Walk the Mach-O symbol table of every image inside WhatsApp.app.
//      - Exact C symbols (WAIsPlatformDeprecated, ...) get dedicated replacements.
//      - Swift symbols are hooked only when the mangling *proves* the function
//        takes no arguments and returns Swift.Bool, and the final identifier
//        matches a narrow deprecation/expiry word pattern (see WFMatch.c).
//   2. Selector names in __objc_methname are matched the same way; matching
//      ObjC methods are hooked only if their type encoding is "BOOL, no args".
//   3. Safety: functions whose code is shared with another visible symbol
//      (linker de-duplication) or that are only 1-3 instructions long are not
//      inline-patched, because patching them could change unrelated code.
//
// SPDX-License-Identifier: MIT

#import "WFImageHooks.h"
#import "WFCrash.h"
#import "WFLog.h"
#import "WFMatch.h"
#import "WFSafety.h"
#import "WFConfig.h"

#import <substrate.h>
#include <dlfcn.h>
#include <mach-o/dyld.h>
#include <mach-o/loader.h>
#include <mach-o/nlist.h>
#include <objc/runtime.h>
#include <os/lock.h>
#include <stdatomic.h>
#include <string.h>

#define WF_SLOT_COUNT 64
#define WF_MAX_TARGETS 64
#define WF_MAX_SECTIONS 255
#define WF_MAX_SELECTORS 64
#define WF_MAX_CANDIDATES 1500

static WFImageHookOptions sOpt;
static char sAppDir[1024];
static os_unfair_lock sLock = OS_UNFAIR_LOCK_INIT;
static BOOL sInitialPassDone;
static NSMutableArray<NSString *> *sCandidates;
static NSMutableArray<NSString *> *sHookSummary;

// ---------------------------------------------------------------------------
// Replacement functions
// ---------------------------------------------------------------------------

static char *sSlotName[WF_SLOT_COUNT];
static bool sSlotResult[WF_SLOT_COUNT];
static _Atomic unsigned int sSlotHits[WF_SLOT_COUNT];
static void *sSlotOrig[WF_SLOT_COUNT];
static int sSlotUsed;

static void wf_slot_hit(int i) {
    unsigned int n = atomic_fetch_add_explicit(&sSlotHits[i], 1, memory_order_relaxed) + 1;
    if (n == 1 || n == 10 || n == 100 || n == 1000 || n == 10000 || n == 100000) {
        WFLog(@"ACTIVE: %s called -> %s (call #%u)", sSlotName[i] ?: "?", sSlotResult[i] ? "YES" : "NO", n);
    }
}

#include "WFSlots.inc"

static _Atomic unsigned int sCutoffHits, sExpiryHits, sObjCHits;
static void *sOrigCutoff, *sOrigExpiry;
static BOOL sCutoffHooked, sExpiryHooked;

static NSDate *wf_future_date(void) {
    // Two years ahead, re-evaluated on every call so it never "arrives".
    return [NSDate dateWithTimeIntervalSinceNow:2.0 * 365.0 * 24.0 * 3600.0];
}

static NSDate *wf_repl_cutoff_date(void) {
    unsigned int n = atomic_fetch_add_explicit(&sCutoffHits, 1, memory_order_relaxed) + 1;
    if (n == 1 || n == 100 || n == 10000) WFLog(@"ACTIVE: WADeprecatedPlatformCutOffDate called -> +2 years (call #%u)", n);
    return wf_future_date();
}

static NSDate *wf_repl_expiration_date(void) {
    unsigned int n = atomic_fetch_add_explicit(&sExpiryHits, 1, memory_order_relaxed) + 1;
    if (n == 1 || n == 100 || n == 10000) WFLog(@"ACTIVE: WAAppExpirationDate called -> +2 years (call #%u)", n);
    return wf_future_date();
}

static void wf_objc_hit(id self, SEL cmd, BOOL result) {
    unsigned int n = atomic_fetch_add_explicit(&sObjCHits, 1, memory_order_relaxed) + 1;
    if (n <= 20 || n % 1000 == 0) {
        BOOL meta = self ? class_isMetaClass(object_getClass(self)) : NO;
        WFLog(@"ACTIVE: %c[%s %s] -> %s (ObjC hook call #%u)", meta ? '+' : '-',
              self ? object_getClassName(self) : "nil", sel_getName(cmd), result ? "YES" : "NO", n);
    }
}

static BOOL wf_objc_ret_no(id self, SEL _cmd) {
    wf_objc_hit(self, _cmd, NO);
    return NO;
}

static BOOL wf_objc_ret_yes(id self, SEL _cmd) {
    wf_objc_hit(self, _cmd, YES);
    return YES;
}

// ---------------------------------------------------------------------------
// Mach-O helpers
// ---------------------------------------------------------------------------

typedef struct {
    const struct mach_header_64 *mh;
    intptr_t slide;
    const char *path;
    const char *shortName;
    const struct symtab_command *symtab;
    const struct segment_command_64 *linkedit;
    const struct section_64 *sections[WF_MAX_SECTIONS];
    uint32_t nsections;
    const struct section_64 *methname;
} WFImage;

typedef enum { WFKindBoolNO, WFKindBoolYES, WFKindCutoffDate, WFKindExpiryDate } WFKind;

typedef struct {
    uint64_t addr;
    const char *name;   // points into the image string table (always mapped)
    WFKind kind;
    WFCategory category;
    BOOL swift;
    unsigned int aliases;
} WFTarget;

typedef struct {
    const char *symbol;
    WFKind kind;
    WFCategory category;
} WFExactSymbol;

// Exact C symbols. Signatures: BOOL f(void) / NSDate *f(void).
static const WFExactSymbol kExactSymbols[] = {
    {"_WAIsPlatformDeprecated", WFKindBoolNO, WFCategoryDeprecation},
    {"_WAShouldShowPlatformDeprecationNags", WFKindBoolNO, WFCategoryDeprecation},
    {"_WADeprecatedPlatformCutOffDate", WFKindCutoffDate, WFCategoryDeprecation},
    {"_WAAppExpirationDate", WFKindExpiryDate, WFCategoryExpiry},
};
#define WF_EXACT_COUNT (sizeof(kExactSymbols) / sizeof(kExactSymbols[0]))
static char sExactWhere[WF_EXACT_COUNT][96]; // "" = not found yet

// Names the user asked us to verify, reported in the "target check" summary.
static unsigned int sSeenIsPlatformDeprecated, sSeenIsBuildExpired;

static const char *wf_strip_private(const char *p) {
    return strncmp(p, "/private/", 9) == 0 ? p + 8 : p;
}

static BOOL wf_path_in_app(const char *path) {
    if (!path || !sAppDir[0]) return NO;
    return strncmp(wf_strip_private(path), sAppDir, strlen(sAppDir)) == 0;
}

static BOOL wf_parse_image(const struct mach_header *mh0, intptr_t slide, const char *path, WFImage *img) {
    memset(img, 0, sizeof(*img));
    if (!mh0 || mh0->magic != MH_MAGIC_64) return NO;
    img->mh = (const struct mach_header_64 *)mh0;
    img->slide = slide;
    img->path = path;
    const char *slash = strrchr(path, '/');
    img->shortName = slash ? slash + 1 : path;

    const uint8_t *cmd = (const uint8_t *)(img->mh + 1);
    for (uint32_t i = 0; i < img->mh->ncmds; i++) {
        const struct load_command *lc = (const struct load_command *)cmd;
        if (lc->cmdsize == 0) return NO;
        if (lc->cmd == LC_SEGMENT_64) {
            const struct segment_command_64 *seg = (const struct segment_command_64 *)lc;
            if (strncmp(seg->segname, "__LINKEDIT", 16) == 0) img->linkedit = seg;
            const struct section_64 *sects = (const struct section_64 *)(seg + 1);
            for (uint32_t j = 0; j < seg->nsects; j++) {
                if (img->nsections < WF_MAX_SECTIONS) img->sections[img->nsections++] = &sects[j];
                if (strncmp(sects[j].segname, "__TEXT", 16) == 0 && strncmp(sects[j].sectname, "__objc_methname", 16) == 0) {
                    img->methname = &sects[j];
                }
            }
        } else if (lc->cmd == LC_SYMTAB) {
            img->symtab = (const struct symtab_command *)lc;
        }
        cmd += lc->cmdsize;
    }
    return YES;
}

static BOOL wf_sect_is_code(const WFImage *img, uint8_t nsect) {
    if (nsect == NO_SECT || nsect > img->nsections) return NO;
    const struct section_64 *s = img->sections[nsect - 1];
    if (strncmp(s->segname, "__TEXT", 16) != 0) return NO;
    return (s->flags & (S_ATTR_PURE_INSTRUCTIONS | S_ATTR_SOME_INSTRUCTIONS)) != 0;
}

// Returns YES for functions that return within their first three instructions.
static BOOL wf_body_is_trivial(const void *addr) {
    const uint32_t *ins = (const uint32_t *)addr;
    for (int i = 0; i < 3; i++) {
        uint32_t x = ins[i];
        if (x == 0xd65f03c0 /* ret */ || x == 0xd65f0bff /* retaa */ || x == 0xd65f0fff /* retab */) return YES;
    }
    return NO;
}

static void wf_add_candidate(const WFImage *img, NSString *kind, const char *name) {
    if (!sOpt.discovery || !name) return;
    if (sCandidates.count >= WF_MAX_CANDIDATES) return;
    [sCandidates addObject:[NSString stringWithFormat:@"%@\t%s\t%s", kind, img->shortName, name]];
}

static BOOL wf_category_enabled(WFCategory c) {
    if (c == WFCategoryDeprecation) return sOpt.deprecation;
    if (c == WFCategoryExpiry) return sOpt.expiry;
    return NO;
}

static void wf_note_identifier(const char *ident, size_t len) {
    if (len == 20 && strncmp(ident, "isPlatformDeprecated", 20) == 0) sSeenIsPlatformDeprecated++;
    if (len == 14 && strncmp(ident, "isBuildExpired", 14) == 0) sSeenIsBuildExpired++;
}

// ---------------------------------------------------------------------------
// Inline (function) hooks
// ---------------------------------------------------------------------------

static void wf_hook_target(const WFImage *img, WFTarget *t) {
    void *addr = (void *)(uintptr_t)t->addr;
    const char *label = t->name[0] == '_' ? t->name + 1 : t->name;

    if (t->aliases > 1) {
        WFLog(@"SKIPPED %s (%s): its code is shared with %u other symbol(s); patching it could change unrelated code",
              label, img->shortName, t->aliases - 1);
        return;
    }
    if (!sOpt.trivialBodies && wf_body_is_trivial(addr)) {
        WFLog(@"SKIPPED %s (%s): 1-3 instruction body (possible linker de-duplication); set HookTrivialFunctions to override",
              label, img->shortName);
        return;
    }

    switch (t->kind) {
        case WFKindBoolNO:
        case WFKindBoolYES: {
            if (sSlotUsed >= WF_SLOT_COUNT) {
                WFLog(@"SKIPPED %s: no free hook slot", label);
                return;
            }
            int slot = sSlotUsed++;
            sSlotName[slot] = strdup(label);
            sSlotResult[slot] = (t->kind == WFKindBoolYES);
            void *repl = (void *)(t->kind == WFKindBoolYES ? kWFRetYES[slot] : kWFRetNO[slot]);
            MSHookFunction(addr, repl, &sSlotOrig[slot]);
            break;
        }
        case WFKindCutoffDate:
            if (sCutoffHooked) return;
            sCutoffHooked = YES;
            MSHookFunction(addr, (void *)wf_repl_cutoff_date, &sOrigCutoff);
            break;
        case WFKindExpiryDate:
            if (sExpiryHooked) return;
            sExpiryHooked = YES;
            MSHookFunction(addr, (void *)wf_repl_expiration_date, &sOrigExpiry);
            break;
    }

    const char *result = t->kind == WFKindBoolYES ? "YES" : (t->kind == WFKindBoolNO ? "NO" : "date +2 years");
    WFLog(@"HOOKED %s %s in %s -> %s", t->swift ? "Swift" : "C", label, img->shortName, result);
    [sHookSummary addObject:[NSString stringWithFormat:@"%s %s (%s) -> %s", t->swift ? "Swift" : "C", label, img->shortName, result]];
}

static void wf_scan_symbols(const WFImage *img) {
    if (!img->symtab || !img->linkedit || img->symtab->nsyms == 0) return;

    const uint8_t *linkeditBase = (const uint8_t *)(img->slide + img->linkedit->vmaddr - img->linkedit->fileoff);
    const struct nlist_64 *syms = (const struct nlist_64 *)(linkeditBase + img->symtab->symoff);
    const char *strtab = (const char *)(linkeditBase + img->symtab->stroff);
    const uint32_t nsyms = img->symtab->nsyms;
    const uint32_t strsize = img->symtab->strsize;

    WFTarget targets[WF_MAX_TARGETS];
    int ntargets = 0;

    for (uint32_t i = 0; i < nsyms; i++) {
        const struct nlist_64 *nl = &syms[i];
        if (nl->n_type & N_STAB) continue;
        if ((nl->n_type & N_TYPE) != N_SECT) continue;
        if (nl->n_un.n_strx == 0 || nl->n_un.n_strx >= strsize) continue;
        const char *name = strtab + nl->n_un.n_strx;
        if (name[0] != '_') continue;

        // 1. Exact C symbols.
        if (name[1] == 'W' && name[2] == 'A') {
            for (size_t k = 0; k < WF_EXACT_COUNT; k++) {
                if (strcmp(name, kExactSymbols[k].symbol) != 0) continue;
                if (!sExactWhere[k][0]) strlcpy(sExactWhere[k], img->shortName, sizeof(sExactWhere[k]));
                wf_add_candidate(img, @"c-exact", name);
                if (wf_category_enabled(kExactSymbols[k].category) && wf_sect_is_code(img, nl->n_sect) && ntargets < WF_MAX_TARGETS) {
                    targets[ntargets++] = (WFTarget){nl->n_value + (uint64_t)img->slide, name, kExactSymbols[k].kind,
                                                     kExactSymbols[k].category, NO, 0};
                }
            }
        }

        if (!WFNameMightBeInteresting(name)) {
            if (sOpt.discovery && (strstr(name, "OSVersion") || strstr(name, "osVersion") || strstr(name, "SystemVersion") ||
                                   strstr(name, "systemVersion") || strstr(name, "MinimumOS") || strstr(name, "minimumOS"))) {
                wf_add_candidate(img, @"symbol", name);
            }
            continue;
        }
        wf_add_candidate(img, @"symbol", name);

        // 2. Swift Bool accessors.
        const char *ident = NULL;
        size_t identLen = 0;
        if (!WFSwiftBoolAccessor(name, &ident, &identLen)) continue;
        wf_note_identifier(ident, identLen);
        WFMatchResult m = WFClassifyIdentifier(ident, identLen);
        if (m.action == WFActionNone) continue;
        if (!sOpt.swift || !wf_category_enabled(m.category)) {
            WFLog(@"FOUND (not hooked, disabled by settings) Swift %s in %s", name + 1, img->shortName);
            continue;
        }
        if (!wf_sect_is_code(img, nl->n_sect) || ntargets >= WF_MAX_TARGETS) continue;
        targets[ntargets++] = (WFTarget){nl->n_value + (uint64_t)img->slide, name,
                                         m.action == WFActionReturnYES ? WFKindBoolYES : WFKindBoolNO, m.category, YES, 0};
    }

    if (ntargets == 0) return;

    // Alias pass: count visible symbols sharing each target's address.
    for (uint32_t i = 0; i < nsyms; i++) {
        const struct nlist_64 *nl = &syms[i];
        if (nl->n_type & N_STAB) continue;
        if ((nl->n_type & N_TYPE) != N_SECT) continue;
        uint64_t a = nl->n_value + (uint64_t)img->slide;
        for (int t = 0; t < ntargets; t++) {
            if (targets[t].addr == a) targets[t].aliases++;
        }
    }
    // The same symbol can appear twice (e.g. local + external entry); only
    // distinct names count as real aliases.
    for (int t = 0; t < ntargets; t++) {
        if (targets[t].aliases <= 1) continue;
        unsigned int distinct = 0;
        for (uint32_t i = 0; i < nsyms && distinct < 8; i++) {
            const struct nlist_64 *nl = &syms[i];
            if ((nl->n_type & N_STAB) || (nl->n_type & N_TYPE) != N_SECT) continue;
            if (nl->n_value + (uint64_t)img->slide != targets[t].addr) continue;
            if (nl->n_un.n_strx >= strsize) continue;
            if (strcmp(strtab + nl->n_un.n_strx, targets[t].name) != 0) distinct++;
        }
        targets[t].aliases = distinct + 1;
    }

    for (int t = 0; t < ntargets; t++) wf_hook_target(img, &targets[t]);
}

// ---------------------------------------------------------------------------
// Objective-C hooks
// ---------------------------------------------------------------------------

typedef struct {
    SEL sel;
    WFAction action;
} WFSelTarget;

static int wf_collect_selectors(const WFImage *img, WFSelTarget *out, int cap) {
    if (!img->methname || img->methname->size == 0) return 0;
    const char *p = (const char *)(img->slide + img->methname->addr);
    const char *end = p + img->methname->size;
    int n = 0;
    while (p < end) {
        size_t len = strnlen(p, (size_t)(end - p));
        if (len > 0 && len < 200 && !memchr(p, ':', len) && WFNameMightBeInteresting(p)) {
            wf_add_candidate(img, @"selector", p);
            wf_note_identifier(p, len);
            WFMatchResult m = WFClassifyIdentifier(p, len);
            if (m.action != WFActionNone && wf_category_enabled(m.category) && n < cap) {
                SEL s = sel_registerName(p);
                BOOL dup = NO;
                for (int i = 0; i < n; i++) if (out[i].sel == s) dup = YES;
                if (!dup) out[n++] = (WFSelTarget){s, m.action};
            }
        }
        p += len + 1;
    }
    return n;
}

static int wf_objc_hook_class(Class cls, const WFSelTarget *sels, int nsels, const char *imageName) {
    unsigned int mc = 0;
    Method *ms = class_copyMethodList(cls, &mc);
    if (!ms) return 0;
    int hooked = 0;
    for (unsigned int i = 0; i < mc; i++) {
        SEL s = method_getName(ms[i]);
        for (int k = 0; k < nsels; k++) {
            if (sels[k].sel != s) continue;
            const char *enc = method_getTypeEncoding(ms[i]);
            BOOL meta = class_isMetaClass(cls);
            if (!enc || !(strcmp(enc, "B16@0:8") == 0 || strcmp(enc, "c16@0:8") == 0)) {
                WFLog(@"SKIPPED %c[%s %s]: unexpected signature %s", meta ? '+' : '-', class_getName(cls), sel_getName(s), enc ?: "?");
                continue;
            }
            IMP repl = sels[k].action == WFActionReturnYES ? (IMP)wf_objc_ret_yes : (IMP)wf_objc_ret_no;
            IMP previous = NULL;
            MSHookMessageEx(cls, s, repl, &previous);
            if (!previous) {
                WFLog(@"ERROR: hooking %c[%s %s] failed", meta ? '+' : '-', class_getName(cls), sel_getName(s));
                continue;
            }
            WFSafetyTrackObjCHook(cls, s, repl, sel_getName(s));
            hooked++;
            const char *res = sels[k].action == WFActionReturnYES ? "YES" : "NO";
            WFLog(@"HOOKED ObjC %c[%s %s] in %s -> %s", meta ? '+' : '-', class_getName(cls), sel_getName(s), imageName, res);
            [sHookSummary addObject:[NSString stringWithFormat:@"ObjC %c[%s %s] (%s) -> %s", meta ? '+' : '-', class_getName(cls),
                                                               sel_getName(s), imageName, res]];
        }
    }
    free(ms);
    return hooked;
}

static void wf_objc_pass(const struct mach_header *mh, intptr_t slide, const char *path) {
    WFImage img;
    if (!wf_parse_image(mh, slide, path, &img)) return;

    WFSelTarget sels[WF_MAX_SELECTORS];
    os_unfair_lock_lock(&sLock);
    int nsels = wf_collect_selectors(&img, sels, WF_MAX_SELECTORS);
    os_unfair_lock_unlock(&sLock);
    if (nsels == 0 || !sOpt.objc) return;

    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    unsigned int count = 0;
    const char **names = objc_copyClassNamesForImage(path, &count);
    int hooked = 0;
    if (names) {
        for (unsigned int i = 0; i < count; i++) {
            Class cls = objc_getClass(names[i]);
            if (!cls) continue;
            os_unfair_lock_lock(&sLock);
            hooked += wf_objc_hook_class(cls, sels, nsels, img.shortName);
            hooked += wf_objc_hook_class(object_getClass(cls), sels, nsels, img.shortName);
            os_unfair_lock_unlock(&sLock);
        }
        free(names);
    }
    WFLog(@"ObjC pass %s: %d matching selector name(s), %d method(s) hooked, %u classes checked in %.0f ms",
          img.shortName, nsels, hooked, count, (CFAbsoluteTimeGetCurrent() - t0) * 1000.0);
}

// ---------------------------------------------------------------------------
// Image callback
// ---------------------------------------------------------------------------

static void wf_on_add_image(const struct mach_header *mh, intptr_t slide) {
    Dl_info info;
    if (!dladdr(mh, &info) || !info.dli_fname) return;
    if (!wf_path_in_app(info.dli_fname)) return;

    WFImage img;
    if (!wf_parse_image(mh, slide, info.dli_fname, &img)) return;

    os_unfair_lock_lock(&sLock);
    wf_scan_symbols(&img);
    os_unfair_lock_unlock(&sLock);

    if (sInitialPassDone) {
        // Image loaded later with dlopen(): run the ObjC pass outside dyld's callback.
        char *pathCopy = strdup(info.dli_fname);
        WFLog(@"late image loaded: %s", img.shortName);
        dispatch_async(dispatch_get_main_queue(), ^{
            wf_objc_pass(mh, slide, pathCopy);
            free(pathCopy);
        });
    }
}

// dlsym() fallback for exact C symbols that were not found in any symbol table
// (e.g. only present in the export trie).
static void wf_dlsym_fallback(void) {
    for (size_t k = 0; k < WF_EXACT_COUNT; k++) {
        if (sExactWhere[k][0]) continue;
        uint32_t n = _dyld_image_count();
        for (uint32_t i = 0; i < n && !sExactWhere[k][0]; i++) {
            const char *path = _dyld_get_image_name(i);
            if (!wf_path_in_app(path)) continue;
            void *h = dlopen(path, RTLD_NOLOAD | RTLD_LAZY);
            if (!h) continue;
            void *sym = dlsym(h, kExactSymbols[k].symbol + 1);
            if (sym) {
                Dl_info info;
                if (dladdr(sym, &info) && info.dli_fname && wf_path_in_app(info.dli_fname)) {
                    WFImage img;
                    if (wf_parse_image((const struct mach_header *)info.dli_fbase, _dyld_get_image_vmaddr_slide(i), info.dli_fname, &img)) {
                        strlcpy(sExactWhere[k], img.shortName, sizeof(sExactWhere[k]));
                        if (wf_category_enabled(kExactSymbols[k].category)) {
                            WFTarget t = {(uint64_t)(uintptr_t)sym, kExactSymbols[k].symbol, kExactSymbols[k].kind,
                                          kExactSymbols[k].category, NO, 1};
                            os_unfair_lock_lock(&sLock);
                            wf_hook_target(&img, &t);
                            os_unfair_lock_unlock(&sLock);
                        }
                    }
                }
            }
            dlclose(h);
        }
    }
}

void WFImageHooksInstall(WFImageHookOptions options) {
    sOpt = options;
    sCandidates = [NSMutableArray array];
    sHookSummary = [NSMutableArray array];

    NSString *bundlePath = [[NSBundle mainBundle] bundlePath];
    const char *bp = bundlePath.fileSystemRepresentation;
    if (!bp || !*bp) {
        WFLog(@"ERROR: cannot determine WhatsApp bundle path; image hooks not installed");
        return;
    }
    snprintf(sAppDir, sizeof(sAppDir), "%s/", wf_strip_private(bp));

    WFLog(@"image hooks: deprecation=%d expiry=%d swift=%d objc=%d trivial=%d", options.deprecation, options.expiry,
          options.swift, options.objc, options.trivialBodies);

    CFAbsoluteTime t0 = CFAbsoluteTimeGetCurrent();
    WFCrashSetStage("layer A: symbol pass (WhatsApp images)");
    // Called synchronously for every image already loaded, then for each later dlopen().
    _dyld_register_func_for_add_image(wf_on_add_image);
    wf_dlsym_fallback();
    WFLog(@"symbol pass finished in %.0f ms", (CFAbsoluteTimeGetCurrent() - t0) * 1000.0);

    WFCrashSetStage("layer A: Objective-C pass (WhatsApp classes)");
    uint32_t n = _dyld_image_count();
    for (uint32_t i = 0; i < n; i++) {
        const char *path = _dyld_get_image_name(i);
        if (!wf_path_in_app(path)) continue;
        wf_objc_pass(_dyld_get_image_header(i), _dyld_get_image_vmaddr_slide(i), path);
    }
    sInitialPassDone = YES;

    // Target verification summary (what exists in THIS WhatsApp build).
    for (size_t k = 0; k < WF_EXACT_COUNT; k++) {
        WFLog(@"TARGET CHECK %s: %s%s", kExactSymbols[k].symbol + 1, sExactWhere[k][0] ? "present in " : "not present in this WhatsApp build",
              sExactWhere[k]);
    }
    WFLog(@"TARGET CHECK isPlatformDeprecated (Swift/ObjC names seen): %u", sSeenIsPlatformDeprecated);
    WFLog(@"TARGET CHECK isBuildExpired (Swift/ObjC names seen): %u", sSeenIsBuildExpired);
    WFLog(@"image hooks installed: %lu hook(s) in %.0f ms", (unsigned long)sHookSummary.count, (CFAbsoluteTimeGetCurrent() - t0) * 1000.0);
    if (sHookSummary.count == 0) {
        WFLog(@"NOTE: no WhatsApp-internal deprecation check was hooked. Only the OS-version layer is active. "
              @"Please share WA15Fix-candidates.txt so the next version can target this build.");
    }
}

void WFImageHooksScheduleDiscoveryReport(void) {
    if (!sOpt.discovery) return;
    dispatch_after(dispatch_time(DISPATCH_TIME_NOW, (int64_t)(4 * NSEC_PER_SEC)), dispatch_get_global_queue(QOS_CLASS_UTILITY, 0), ^{
        NSMutableString *out = [NSMutableString string];
        [out appendFormat:@"# WA15Fix %s discovery report\n", WF_TWEAK_VERSION];
        [out appendString:@"# Names only (symbols, selectors, class names). Contains no messages, contacts or account data.\n"];
        NSDictionary *info = [[NSBundle mainBundle] infoDictionary];
        [out appendFormat:@"# WhatsApp %@ (%@)\n\n", info[@"CFBundleShortVersionString"], info[@"CFBundleVersion"]];

        os_unfair_lock_lock(&sLock);
        NSArray *hooks = [sHookSummary copy];
        NSArray *cands = [sCandidates copy];
        os_unfair_lock_unlock(&sLock);

        [out appendFormat:@"## Hooks installed (%lu)\n", (unsigned long)hooks.count];
        for (NSString *h in hooks) [out appendFormat:@"%@\n", h];

        [out appendFormat:@"\n## Candidate names (%lu%@)\n", (unsigned long)cands.count, cands.count >= WF_MAX_CANDIDATES ? @", truncated" : @""];
        for (NSString *c in cands) [out appendFormat:@"%@\n", c];

        [out appendString:@"\n## Class names containing version/deprecation words\n"];
        uint32_t n = _dyld_image_count();
        NSUInteger classLines = 0;
        for (uint32_t i = 0; i < n && classLines < 600; i++) {
            const char *path = _dyld_get_image_name(i);
            if (!wf_path_in_app(path)) continue;
            unsigned int cc = 0;
            const char **names = objc_copyClassNamesForImage(path, &cc);
            if (!names) continue;
            const char *slash = strrchr(path, '/');
            for (unsigned int j = 0; j < cc && classLines < 600; j++) {
                const char *c = names[j];
                if (strstr(c, "eprecat") || strstr(c, "xpir") || strstr(c, "nsupported") || strstr(c, "OSVersion") ||
                    strstr(c, "ForceUpdate") || strstr(c, "MinimumOS") || strstr(c, "AppUpdate") || strstr(c, "Upgrade")) {
                    [out appendFormat:@"class\t%s\t%s\n", slash ? slash + 1 : path, c];
                    classLines++;
                }
            }
            free(names);
        }
        WFLogWriteSideFile(@"WA15Fix-candidates.txt", out);
        WFLog(@"discovery report written (%lu candidate names, %lu class names)", (unsigned long)cands.count, (unsigned long)classLines);
    });
}
