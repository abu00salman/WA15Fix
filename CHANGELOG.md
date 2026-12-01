# Changelog

## 1.0.0 (experimental) - 2026-12-01

First prerelease. Compiled and statically validated in GitHub Actions; not yet tested on a device.

- Runtime discovery and hooks for WhatsApp's own platform-deprecation and build-expiry checks
  (C symbols, Swift Bool accessors, Objective-C BOOL getters), with safety checks for shared or
  trivial code.
- WhatsApp-only OS version layer: iOS 15.5 (build 19F77) via UIDevice / NSProcessInfo, plus a deep
  layer (sysctl, `_availability_version_check`, `_CFCopySystemVersionDictionary`, SystemVersion.plist reads).
- Crash-loop guard, conflict detection for other version spoofers, diagnostic log and discovery report.
- RootHide packaging (`iphoneos-arm64e`, arm64 + arm64e, `jbroot()` for settings), cloud build and
  static .deb validation.
