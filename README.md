# WA15Fix

[العربية](README.ar.md) · [Research notes](docs/RESEARCH.md) · [Crash reports](docs/CRASH_REPORTS.md) · [Changelog](CHANGELOG.md) · [Releases](https://github.com/abu00salman/WA15Fix/releases)

> **Experimental beta.** No iOS version is claimed compatible until it has been confirmed on a
> physical device. If WhatsApp blocks old iOS versions on its **server**, no tweak can fix that
> (see [Limitations](#limitations)).

A small jailbreak tweak for **Dopamine** (RootHide or rootless) that tries to keep WhatsApp working
on **iOS 15.x below 15.5** now that WhatsApp requires **iOS 15.5** (since 30 November 2026).

## Test status

| WA15Fix | iOS | Device | Jailbreak | Result |
|---|---|---|---|---|
| 1.0.0 | 15.4.1 | iPhone 13 Pro | Dopamine RootHide | **Works**, but only after removing the conflicting **DLEasy** tweak |
| 1.0.0 | 15.2 | ? | ? | **Crashes.** Cause not confirmed; [crash report requested](docs/CRASH_REPORTS.md) |
| 1.1.0-beta1 | any | — | — | **Not yet tested on a device.** Only compiled and statically validated in CI |

Built and validated for iOS 15.0 or newer (arm64 + arm64e), WhatsApp `net.whatsapp.WhatsApp`
(written against 26.46.74). That is a build target, not a compatibility claim.

## Download

**v1.1.0-beta1 (beta).** Pick the file that matches your jailbreak:

| Jailbreak | File |
|---|---|
| Dopamine **RootHide** | [WA15Fix_1.1.0-beta1_roothide_iphoneos-arm64e.deb](https://github.com/abu00salman/WA15Fix/releases/download/v1.1.0-beta1/WA15Fix_1.1.0-beta1_roothide_iphoneos-arm64e.deb) |
| Dopamine **rootless** (normal Dopamine) | [WA15Fix_1.1.0-beta1_rootless_iphoneos-arm64.deb](https://github.com/abu00salman/WA15Fix/releases/download/v1.1.0-beta1/WA15Fix_1.1.0-beta1_rootless_iphoneos-arm64.deb) |

To check which one you have: on RootHide, the Dopamine app says "RootHide" and Sileo's packages use
`iphoneos-arm64e`. On normal Dopamine, packages are `iphoneos-arm64` and the jailbreak lives in `/var/jb`.
Sileo refuses a package with the wrong architecture. Don't force it with Filza.

**v1.0.0 (previous version, kept for rollback, RootHide only):**
[com.abu00salman.wa15fix_1.0.0_iphoneos-arm64e.deb](https://github.com/abu00salman/WA15Fix/releases/download/v1.0.0/com.abu00salman.wa15fix_1.0.0_iphoneos-arm64e.deb)
([release page](https://github.com/abu00salman/WA15Fix/releases/tag/v1.0.0))

SHA-256 checksums are in `SHA256SUMS.txt` on each [release page](https://github.com/abu00salman/WA15Fix/releases).

## What it does

Everything happens **only inside WhatsApp**. Nothing is changed for iOS or for other apps.

1. **WhatsApp's own checks.** At launch, WA15Fix looks inside WhatsApp for its "platform deprecated" and
   "build expired" checks (`WAIsPlatformDeprecated`, `WAShouldShowPlatformDeprecationNags`,
   `WADeprecatedPlatformCutOffDate`, `WAAppExpirationDate`, and Swift/Objective-C checks like
   `isPlatformDeprecated` / `isBuildExpired`). Every check it finds is answered with "not deprecated".
   A check is hooked only if it exists in your WhatsApp build and has the expected shape.
2. **The iOS version WhatsApp sees.** Inside WhatsApp, the iOS version reads as **15.5 (build 19F77)**
   instead of 15.4.1. That is the smallest change that meets WhatsApp's new minimum. This covers
   `UIDevice.systemVersion`, `NSProcessInfo` (`operatingSystemVersion`,
   `isOperatingSystemAtLeastVersion:`), and, as a deeper layer, `sysctl` (`kern.osproductversion`,
   `kern.osversion`), Swift `#available` / Objective-C `@available` (only for requirements ≤ 15.5),
   and reads of `SystemVersion.plist`.
   **Since v1.1 this depends on your iOS version** (profile `auto`):
   - **iOS 15.4.x → `v1.0` profile:** exactly the v1.0.0 behaviour (the device-verified one).
   - **iOS 15.0–15.3.x → `conservative` profile:** "is the OS at least X?" checks answer YES only
     for iOS **15.5 itself**. Checks for 15.3/15.4 features keep their real answer, so WhatsApp does
     not try to use features your iOS doesn't have. Apple's own system code inside WhatsApp always
     sees the real version.
3. **Diagnostics.** A log records whether the tweak was injected, which checks were found and
   which hooks actually ran. A "discovery report" lists the related names found in your WhatsApp
   build. Both contain names and version numbers only. They never contain messages, contacts,
   phone numbers or keys.
4. **Conflict detection (v1.1).** WA15Fix names known conflicting tweaks in its log (**DLEasy**,
   **Watusi**, 3DAppVersionSpoofer, FckZck, …). It also reports when another tweak re-hooks the same
   methods or functions.
5. **Crash diagnostics (v1.1).** If WhatsApp crashes while WA15Fix is loaded, a small `crash-*.txt`
   is saved. It records which code crashed (`image + offset`), the signal or exception (redacted), and
   the names of injected tweaks. It contains no messages, contacts, numbers or account data. If
   WA15Fix's own code was involved, the next launch starts in safe mode.

### What it never does

- It does not delete, reset, move, read or modify your WhatsApp chats, media, databases, settings,
  keychain, account, encryption or login. Your ~96 GB of data stays exactly where it is.
- It does not write to the system partition and does not change `SystemVersion.plist` on disk.
- It does not spoof the OS for other apps, and it does not lower your real iOS version.
- It does not require reinstalling WhatsApp, updating iOS, restoring, or removing the jailbreak.
- The package has **no install or uninstall scripts**. Installing it only copies three files.

The only files it creates are inside WhatsApp's cache folder: `Library/Caches/WA15Fix/`
(`WA15Fix.log`, `WA15Fix.previous.log`, `WA15Fix-candidates.txt`, `launch-guard`, `crash-*.txt`).

## Before you install: backup (recommended)

WA15Fix does not touch your data, but take a backup before testing any tweak:

1. **WhatsApp chat backup:** WhatsApp → Settings → Chats → Chat Backup → **Back Up Now** (iCloud).
   With ~96 GB you may need enough iCloud storage, or you can turn off "Include Videos" to keep it smaller.
2. **Do not delete or "Offload" WhatsApp.** The App Store may no longer offer a version for
   iOS 15.4.1, so reinstalling may be impossible. Also turn off automatic app updates in
   Settings → App Store.
3. Optional: note which other tweaks are injected into WhatsApp, so you can restore that setup later.

## Install

First, turn off conflicting tweaks for WhatsApp:

- **DLEasy**: on the verified iOS 15.4.1 device, WhatsApp only worked after DLEasy was removed.
- **Watusi**: hooks WhatsApp heavily. If you have problems, disable it for WhatsApp.
- **3DAppVersionSpoofer**, FckZck, WALegacy, blockWAUpdates and other version spoofers: disable them for
  WhatsApp, or remove WhatsApp from their list.

WA15Fix writes `CONFLICT` lines to its log when it detects one of these.

### With Sileo

1. On the iPhone, open the download link for **your jailbreak** (above) in Safari and download the `.deb`.
2. Open the downloaded file (Safari downloads → tap the file → Share → **Sileo**). Sileo shows the
   package **WA15Fix 1.1.0~beta1**. Tap **Get / Install**, then **Confirm**.
3. Sileo may install `mobilesubstrate` (ElleKit provides it on Dopamine) if it is missing.
4. No respring is needed: **force-quit WhatsApp** (swipe it away in the app switcher) and open it.

### With Filza (the RootHide or rootless build of Filza matching your jailbreak)

1. Download the `.deb` in Safari (it goes to *Files → On My iPhone → Downloads*).
2. Open **Filza (RootHide)** and go to the Downloads folder (`/var/mobile/Downloads` or the folder
   where Safari saved it).
3. Tap the `.deb` → **Install**. Wait for "Done".
4. Force-quit WhatsApp and open it again.

### Check that it works

1. Open WhatsApp and see if the iOS update screen is gone.
2. In Filza, open WhatsApp's **data container**. Use Filza's app list (Apps Manager) → WhatsApp → Data,
   or browse to `/var/mobile/Containers/Data/Application/<WhatsApp folder>/`. On RootHide this may appear
   under `/rootfs/var/...`. Then open `Library/Caches/WA15Fix/WA15Fix.log`.
3. What the lines mean:
   - `WA15Fix 1.1.0-beta1 injected into net.whatsapp.WhatsApp`: the tweak loaded.
   - `compatibility profile: ...`: `v1.0` or `conservative` (see above).
   - `device ..., real iOS ..., package RootHide|rootless`: confirms the right package.
   - `TARGET CHECK ...`: whether each check exists in your WhatsApp build.
   - `HOOKED ...`: a hook was installed.
   - `ACTIVE ...`: WhatsApp actually called a hooked check or read the spoofed version.
   - `CONFLICT ...`: a conflicting tweak is loaded or re-hooked WA15Fix's hooks. Disable it for WhatsApp.
   - `SKIPPED ...`: a hook target is missing or has an unexpected shape on your iOS, so it was left alone.
   - `PREVIOUS LAUNCH CRASHED ...`: a crash was recorded (see [crash reports](docs/CRASH_REPORTS.md)).
   - `SAFE MODE`: see [Troubleshooting](#troubleshooting).

## Settings

The settings live in `/var/mobile/Library/Preferences/com.abu00salman.wa15fix.plist` inside the
RootHide jail root, or `/var/jb/var/mobile/Library/Preferences/com.abu00salman.wa15fix.plist` on rootless Dopamine. Edit them with Filza, then force-quit WhatsApp. If WhatsApp cannot read this file,
the built-in defaults (all values below) are used, and the log says `settings: built-in defaults`.

| Key | Default | Meaning |
|---|---|---|
| `Enabled` | `true` | Master switch. `false` = tweak loads but does nothing. |
| `PlatformDeprecationHooks` | `true` | Answer "not deprecated" to WhatsApp's own platform checks. |
| `BuildExpiryHooks` | `true` | Answer "not expired" to WhatsApp's build-expiry checks. |
| `SwiftHooks` | `true` | Allow hooks on Swift checks (only safe shapes, see research notes). |
| `ObjCHooks` | `true` | Allow hooks on Objective-C checks. |
| `HookTrivialFunctions` | `false` | Allow patching 1–3 instruction functions (normally skipped for safety). |
| `CompatibilityProfile` | `auto` | `auto` (v1.0 on 15.4.x, conservative on 15.0–15.3.x), `v1.0`, or `conservative`. |
| `CapabilityFloor` | `15.5` | Conservative profile: lowest "at least X" check answered YES although the device is older. |
| `CallerScopedSpoof` | (profile) | Optional. `true`: only WhatsApp/tweak code sees the spoofed version, Apple system code sees the real one. Default: on for conservative, off for v1.0. |
| `ReportedVersionSpoof` | `true` | `false`: keep the real version strings and only answer the iOS 15.5 check. |
| `OSVersionSpoof` | `true` | WhatsApp sees `SpoofedOSVersion` instead of the real version. |
| `SpoofedOSVersion` | `15.5` | Only raised, never lowered. Keep at 15.5 unless WhatsApp asks for more. |
| `SpoofedOSBuild` | `19F77` | Build number matching 15.5. |
| `DeepOSVersionSpoof` | `true` | Also `sysctl`, `#available` and `SystemVersion.plist` reads (WhatsApp only). |
| `DiagnosticLog` | `true` | Write `WA15Fix.log`. |
| `DiscoveryReport` | `true` | Write `WA15Fix-candidates.txt` (names only). |
| `CrashLoopGuard` | `true` | After 3 early exits in a row, turn off the riskier layers for one launch. |
| `CrashDiagnostics` | `true` | Write privacy-safe `crash-*.txt` files when WhatsApp crashes. |

## Troubleshooting

| Symptom | What to do |
|---|---|
| No `WA15Fix` folder or log | The tweak was not injected. Check that tweak injection is enabled in Dopamine, that WhatsApp is **not** on the RootHide blacklist, and that ElleKit is installed. Force-quit WhatsApp and try again. Rebooting and re-jailbreaking also re-enables injection. |
| Log exists, update screen still shown | Look for `ACTIVE` lines. If hooks are `ACTIVE` and the screen remains, WhatsApp may use a check this version doesn't know, or the block is **server-side**. Please open an issue and attach `WA15Fix.log` and `WA15Fix-candidates.txt`. Both contain only names and version numbers, but look them over before sharing. |
| `TARGET CHECK ... not present` for all four C functions | Expected if WhatsApp moved those checks to Swift. The Swift/ObjC passes and the OS-version layer still run. The discovery report shows what exists. |
| WhatsApp crashes (e.g. on iOS 15.2) | Please [send a crash report](docs/CRASH_REPORTS.md): the `.ips` file from Settings → Privacy → Analytics Data plus `crash-*.txt`. Then follow the step-by-step settings test in that guide. |
| WhatsApp crashes on launch | After 3 quick crashes WA15Fix enters **SAFE MODE** automatically (Swift hooks and deep OS spoof off). If it keeps crashing: set `Enabled` to `false` in the settings plist, or uninstall WA15Fix (below). Your data is not affected. |
| `CONFLICT` lines (DLEasy, Watusi, version spoofers) | Disable that tweak **for WhatsApp** and force-quit WhatsApp. |
| Wrong package installed | The log shows `package RootHide` or `package rootless`. It must match your jailbreak; remove and install the other `.deb`. |
| Connection problems after installing | Try `DeepOSVersionSpoof` = `false`, then `OSVersionSpoof` = `false` (one at a time), force-quit WhatsApp each time, and note which setting changes the behaviour. |

## Uninstall / rollback

1. **Sileo:** Installed → **WA15Fix** → Remove → Confirm.
   **Or terminal:** `sudo apt remove com.abu00salman.wa15fix` (add `--purge` to also delete the settings plist).
2. Force-quit WhatsApp and open it. WhatsApp runs exactly as before. No WhatsApp data was changed,
   so nothing needs restoring.
3. Optional: delete WhatsApp's `Library/Caches/WA15Fix/` folder (only WA15Fix's own logs).
4. If you disabled 3DAppVersionSpoofer for WhatsApp, re-enable it if you want the previous setup back.

Quick rollback without uninstalling: set `Enabled` to `false` in the settings plist.

**Back to v1.0.0 (RootHide):** remove WA15Fix in Sileo, then install the
[v1.0.0 `.deb`](https://github.com/abu00salman/WA15Fix/releases/download/v1.0.0/com.abu00salman.wa15fix_1.0.0_iphoneos-arm64e.deb).
Removing first avoids a "downgrade" prompt. Your settings plist is kept unless you purged it; v1.0.0 ignores the
v1.1-only keys.

## Limitations

- **Server-side blocks cannot be fixed by a tweak.** If WhatsApp's servers reject iOS 15.4.x, the
  app will not connect, whatever the screen shows.
- WhatsApp may change these checks in a future build. The discovery report helps adapt the tweak.
- Your WhatsApp version can no longer update from the App Store. Eventually the server may refuse
  this app version itself.
- Features that genuinely need iOS 15.5 APIs could fail, because WhatsApp believes it is on 15.5.
  No such feature is known.
- Using modified clients may break WhatsApp's Terms of Service. Use at your own risk.

## Build in the cloud (no Mac needed)

GitHub Actions ([`.github/workflows/build.yml`](.github/workflows/build.yml)) does everything:

1. runs the host unit tests for the name matcher (`tests/match_tests.c`)
2. on a GitHub macOS runner: installs `ldid`, GNU `make`, `dpkg` and `xz` with Homebrew, and clones
   the **RootHide fork of Theos** at a pinned commit
3. compiles with **Xcode's own iPhoneOS SDK** (Apple's SDK from the runner image; nothing from
   third-party SDK mirrors)
4. builds both packages: `THEOS_PACKAGE_SCHEME=roothide` and `THEOS_PACKAGE_SCHEME=rootless`
5. validates each `.deb` with [`scripts/validate_deb.py`](scripts/validate_deb.py): architecture per scheme,
   file layout, WhatsApp-only filter, arm64 + arm64e slices, new arm64e ABI, minimum iOS ≤ 15.4, code
   signature, linkage (`@loader_path/.jbroot` for RootHide, `@rpath` + `/var/jb` for rootless), conffile,
   no maintainer scripts, and no weak imports (no API newer than iOS 15.0)
6. uploads the `.deb` as a workflow artifact
7. publishes a **prerelease** when you push a `v*` tag, run the workflow manually with "publish",
   or push a commit whose message contains `[release]`

To rebuild: GitHub → **Actions** → *Build WA15Fix* → **Run workflow**.

Local build (optional): install [roothide/theos](https://github.com/roothide/theos), then
`make package FINALPACKAGE=1`.

## Source layout

| File | Purpose |
|---|---|
| `Tweak.x` | Entry point; chooses the compatibility profile |
| `Sources/WFImageHooks.m` | Runtime discovery and hooks of WhatsApp's own checks (Mach-O symbol table, selectors) |
| `Sources/WFMatch.c` | Pure-C name matching and Swift mangling checks (unit-tested) |
| `Sources/WFOSSpoof.m` | OS-version layer: verified ObjC hooks, `sysctl`, `_availability_version_check`, `_stdlib_isOSVersionAtLeast`, `_CFCopySystemVersionDictionary`; per-profile policy |
| `Sources/WFSafety.m` | Crash-loop guard, environment log, conflict detection, hook-ownership audit |
| `Sources/WFCrash.m` | Privacy-safe crash diagnostics (signals + uncaught exceptions) |
| `Sources/WFRuntime.m` | Address ownership, shared-cache check, detection of functions patched by other tweaks |
| `Sources/WFConfig.m`, `Sources/WFLog.m` | Settings (via `jbroot()`), diagnostic log |
| `WA15Fix.plist` | Injection filter: `net.whatsapp.WhatsApp` only |
| `layout/` | Default settings plist (a dpkg conffile) |

## Credits and license

- WA15Fix is MIT-licensed ([LICENSE](LICENSE)).
- Prior art studied: [FckZck Revival](https://github.com/elpapafrita23/FckZck-Revival) by Fabián
  (continuing ifilipis' FckZck) and blockWAUpdates by 0xkuj. FckZck Revival has no license file, so
  **none of its code is included**. WA15Fix is an independent implementation. The publicly documented
  WhatsApp symbol names it lists helped direct the research. See [docs/RESEARCH.md](docs/RESEARCH.md).
- Built with [Theos](https://theos.dev) / [roothide/theos](https://github.com/roothide/theos).
- Not affiliated with WhatsApp or Meta.
