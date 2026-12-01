# WA15Fix — research notes

Last updated: 2026-12-01

## 1. What changed in WhatsApp

WhatsApp's Help Center says that **from 30 November 2026 only iOS 15.5 and newer are supported**
(before that the minimum was iOS 15.1). iPhones on iOS 15.1–15.4.x are affected. That is exactly
the device in question (iPhone 13 Pro, iOS 15.4.1), so the smallest useful spoof is **15.5**, not
16 or 18. Sources:

- [WABetaInfo — WhatsApp drops support for iOS versions older than iOS 15.5](https://wabetainfo.com/whatsapp-drops-support-for-ios-versions-older-than-ios-15-5/)
- [9to5Mac — WhatsApp to drop support for older iOS versions later this year](https://9to5mac.com/2026/06/10/whatsapp-to-drop-support-for-these-older-ios-and-ipados-versions-later-this-year/)
- [Make Tech Easier — iOS 15.5 minimum from 30 November 2026](https://maketecheasier.com/whatsapp-iphone-ios-15-5-minimum-november-2026/)

iOS 15.5's build number is `19F77`, which WA15Fix reports together with the version so the two
stay consistent.

## 2. FckZck Revival review

Repository: <https://github.com/elpapafrita23/FckZck-Revival> (reviewed at commit `a36c42c`).

| Topic | Finding |
|---|---|
| Goal | Keep WhatsApp working on *old devices* (tested: iOS 12, WhatsApp 2.25.1.83). |
| License | **No license file.** Under default copyright this means all rights reserved, so **no code was copied** into WA15Fix. WA15Fix is an independent implementation; only publicly documented facts (symbol names such as `WAIsPlatformDeprecated`, the idea of answering "not deprecated") were used, with credit. |
| Deprecation handling | Hooks C symbols `_WAIsPlatformDeprecated`, `_WAShouldShowPlatformDeprecationNags`, `_WADeprecatedPlatformCutOffDate`, `_WAAppExpirationDate` found with `MSFindSymbol` in `SharedModules.framework` (and, from 1.26.3, in every image of WhatsApp.app), and ObjC BOOL getters whose names contain `BuildExpired` / `PlatformDeprecat`. |
| Version checks | Spoofs the **app** version sent to WhatsApp's server (`2.26.38.74` + MD5 build hash) and, optionally, the OS version sent in `ClientPayload.UserAgent`. Its README reports that an OS spoof on an iPhone 6 made the server **drop the connection**. |
| Other hooks | Keychain (`SecItem*`), file/defaults diagnostics, XMPP stanzas, device-pairing and history-sync behaviour. Several of these touch authentication / pairing flows. |
| Packaging | Rootful (`iphoneos-arm`, `Depends: mobilesubstrate`, hard-coded `/var/mobile/Library/Preferences/...`), `ARCHS = arm64`, built with stock Theos on `macos-latest`. Not RootHide-aware. |
| Modern WhatsApp | Its author tests only very old builds. Whether the C symbols still exist in 26.x builds is **not established** by that project. |

### What WA15Fix takes from this, and what it deliberately does not

- **Takes (as ideas, re-implemented):** answering NO to WhatsApp's own "platform deprecated" /
  "build expired" questions, and searching every image inside WhatsApp.app rather than one framework.
- **Does not take:** app-version spoofing towards the server, any keychain / pairing / stanza / history
  hooks, any change to the login payload. Your WhatsApp (26.46.74) is current, so the app version does
  not need to be faked, and those areas involve authentication, which is out of scope.

## 3. Target verification

WhatsApp from the App Store is FairPlay-encrypted, and no decrypted 26.46.74 binary was available
while building, so the targets **could not be verified statically**. WA15Fix therefore verifies every
target **at runtime on your device** and writes the result to its log (`TARGET CHECK` lines), and
installs a hook only when the target is present and has the expected shape.

| Target | Kind | How WA15Fix handles it | Verified? |
|---|---|---|---|
| `WAIsPlatformDeprecated` | C function, `BOOL f(void)` | Found in the symbol table of any WhatsApp image (or via `dlsym`) → returns NO | Runtime check, pending device test |
| `WAShouldShowPlatformDeprecationNags` | C function, `BOOL f(void)` | → returns NO | Runtime check, pending |
| `WADeprecatedPlatformCutOffDate` | C function, `NSDate *f(void)` | → date two years ahead | Runtime check, pending |
| `WAAppExpirationDate` | C function, `NSDate *f(void)` | → date two years ahead (build-expiry layer) | Runtime check, pending |
| `isPlatformDeprecated`, `isBuildExpired` and similar | ObjC getter or Swift accessor | ObjC: hooked only if the type encoding is `BOOL (no args)`. Swift: hooked only if the mangling ends in `Sbvg`/`SbvgZ`/`SbyF`/`SbyFZ` (no arguments, returns `Bool`, non-throwing, non-async) | Runtime check, pending |
| `UIDevice.systemVersion` | ObjC | → `15.5` inside WhatsApp only | Always exists |
| `NSProcessInfo.operatingSystemVersion` / `operatingSystemVersionString` / `isOperatingSystemAtLeastVersion:` | ObjC | → 15.5 / "Version 15.5 (Build 19F77)" / compares against 15.5 | Always exists |
| `kern.osproductversion`, `kern.osversion` | sysctl | `sysctlbyname` and `sysctl` return 15.5 / 19F77 for these two names only | Always exists on iOS 15 |
| Swift `#available`, ObjC `@available` | `_availability_version_check` (libdyld) | answers YES only for iOS requirements ≤ 15.5 | Exists on iOS 14+; checked with `dlsym` |
| `SystemVersion.plist` reads | `_CFCopySystemVersionDictionary`, `+[NSDictionary dictionaryWithContentsOfFile/URL:]` | ProductVersion/ProductBuildVersion replaced | Checked with `dlsym` |

### Why 3DAppVersionSpoofer may not have helped (hypotheses)

1. WhatsApp may decide with its **own** deprecation functions (dates / server flags), not only with
   `UIDevice` / `NSProcessInfo`. Layer A covers that.
2. Swift `#available` checks go through `_availability_version_check`, which ordinary ObjC spoofers do
   not touch. Layer C covers that.
3. The spoofed value (16 / 18) may be inconsistent with other values WhatsApp reads (build number,
   `sysctl`), or two spoofers may have been fighting. WA15Fix keeps version and build consistent and
   warns in its log when another spoofer is loaded.
4. The block may be **server-side**. No client-side tweak can fix that (see §5).

## 4. Safety design

- Injected **only** into `net.whatsapp.WhatsApp` (filter plist + bundle-ID check in the constructor).
  WhatsApp's extensions, other apps and system processes are not affected.
- Only images inside WhatsApp.app are scanned and patched for Layer A. System libraries are only
  hooked for the OS-version layer, and only inside the WhatsApp process.
- The OS version is only ever **raised** to the configured value; if the device is already at or
  above it, nothing is spoofed.
- Inline hooks are skipped when the target's code is shared with another visible symbol (linker
  de-duplication) or is only 1–3 instructions long, because patching such code could change
  unrelated functions.
- Crash-loop guard: if WhatsApp fails to stay up for 20 s three launches in a row, the riskier layers
  (Swift inline hooks, deep OS spoof) are disabled for the next launch automatically.
- The only files written are inside WhatsApp's `Library/Caches/WA15Fix/` folder (log, previous log,
  discovery report, crash-loop counter). No WhatsApp file, database, preference, keychain item or
  network payload is read for content or modified.

## 5. Known limitations

- **Server-side enforcement.** If WhatsApp's servers refuse iOS 15.4.x clients (for example by the OS
  version in the login payload), a client-side tweak cannot fix it. WA15Fix's OS layer does make
  WhatsApp *see* 15.5, which would also change what WhatsApp itself reports, but whether that is
  sufficient is unknown until tested.
- **iOS 15.5-only APIs.** None are known to be needed by WhatsApp, but if WhatsApp calls an API that
  only exists on iOS 15.5 because it believes it is on 15.5, that feature could fail. The
  `#available` spoof is limited to ≤ 15.5 to keep this window as small as possible.
- **Future WhatsApp builds** may rename or restructure these checks. The discovery report exists so
  the next version can target them.
- **App version expiry.** Your WhatsApp can no longer update from the App Store on iOS 15.4.1. Over time
  the server may refuse this app version. The build-expiry layer only removes the *client-side* expiry
  screen.
- Using modified clients may violate WhatsApp's Terms of Service.
