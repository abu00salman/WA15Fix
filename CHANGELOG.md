# Changelog

## 1.1.0~beta1 (beta, experimental) - 2026-12-01

Compiled and statically validated in GitHub Actions. Not yet tested on a device.

- Per-iOS compatibility profiles: `v1.0` (iOS 15.4.x, unchanged v1.0.0 behaviour) and `conservative`
  (iOS 15.0–15.3.x: version checks answer YES only for iOS 15.5 itself; Apple system code always sees the
  real version). Overridable with `CompatibilityProfile`, `CapabilityFloor`, `CallerScopedSpoof`,
  `ReportedVersionSpoof`.
- New hook on Swift's `_stdlib_isOSVersionAtLeast` (conservative profile only).
- Runtime verification of every Objective-C hook (class, method, signature) and C symbol (`dlsym`); unexpected
  shapes are skipped and logged.
- Conflict detection: DLEasy, Watusi and version spoofers named in the log; injected tweak list; audit of
  Objective-C hooks replaced by other tweaks; detection of functions already inline-patched by another tweak.
- Privacy-safe crash diagnostics (`crash-*.txt`: signal/exception, redacted reason, image+offset backtrace,
  start-up stage, tweak names). A crash with WA15Fix frames puts the next launch into safe mode.
- Separate packages for Dopamine RootHide (`iphoneos-arm64e`) and Dopamine rootless (`iphoneos-arm64`).
- Build: `-Wunguarded-availability -Werror`; CI validates both packages (weak imports, min iOS, ABI, layout).

## 1.0.0 (experimental) - 2026-12-01

First prerelease. Later reported working on iOS 15.4.1 / iPhone 13 Pro / Dopamine RootHide after removing the
conflicting DLEasy tweak; reported crashing on iOS 15.2 (cause unconfirmed).

- Runtime discovery and hooks for WhatsApp's own platform-deprecation and build-expiry checks
  (C symbols, Swift Bool accessors, Objective-C BOOL getters), with safety checks for shared or
  trivial code.
- WhatsApp-only OS version layer: iOS 15.5 (build 19F77) via UIDevice / NSProcessInfo, plus a deep
  layer (sysctl, `_availability_version_check`, `_CFCopySystemVersionDictionary`, SystemVersion.plist reads).
- Crash-loop guard, conflict detection for other version spoofers, diagnostic log and discovery report.
- RootHide packaging (`iphoneos-arm64e`, arm64 + arm64e, `jbroot()` for settings), cloud build and
  static .deb validation.
