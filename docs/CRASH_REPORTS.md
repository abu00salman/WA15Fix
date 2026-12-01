# Reporting a crash (iOS 15.2 testers: please read)

The cause of the iOS 15.2 crash with v1.0.0 is **not confirmed**. The leading hypothesis
(see [RESEARCH.md §6](RESEARCH.md#6-ios-150153-and-the-ios-152-crash-report)) needs a real crash
report to confirm or reject it. Please send the items below.

## 1. The iOS crash report (`.ips`), most important

1. Reproduce the crash once (open WhatsApp until it closes).
2. Open **Settings → Privacy → Analytics & Improvements → Analytics Data**.
3. Find the newest entry that starts with **`WhatsApp`** (e.g. `WhatsApp-2026-12-01-101530.ips`).
   If several exist, send the newest two or three.
4. Tap it → Share icon → save to Files or send it.

The `.ips` file contains the OS version, the list of loaded libraries and the crashing code
addresses. It does not contain your messages. It does contain an anonymous `crashReporterKey` and
an `incident` id. You may delete those two lines before sharing.

## 2. WA15Fix's own files

In Filza, open WhatsApp's data container → `Library/Caches/WA15Fix/`:

| File | What it is |
|---|---|
| `WA15Fix.log` | start-up log of the launch that crashed is usually in `WA15Fix.previous.log` |
| `WA15Fix.previous.log` | log of the launch before the current one |
| `crash-<number>.txt` | WA15Fix's privacy-safe crash record (v1.1+): signal or exception, redacted reason, backtrace as `image + offset`, WA15Fix start-up stage, names of injected tweaks |
| `WA15Fix-candidates.txt` | names of WhatsApp's version-related functions |

None of these files contain messages, contacts, phone numbers or account data. Exception text is
redacted: long digit runs and e-mail/JID-like tokens are masked.

## 3. Facts we need

- Exact iOS version (Settings → General → About), device model
- Jailbreak: Dopamine **RootHide** or Dopamine **rootless**, and its version
- Which WA15Fix `.deb` you installed (file name)
- WhatsApp version (App Store page or Settings → Help)
- Other tweaks injected into WhatsApp (especially **DLEasy**, **Watusi**, 3DAppVersionSpoofer, FckZck)
- When it crashes: immediately on launch, after a few seconds, or when doing something specific
- Does WhatsApp still crash with WA15Fix **disabled** (`Enabled` = `false`) or **removed**?

## 4. Narrowing it down (optional, very helpful)

Edit `com.abu00salman.wa15fix.plist` (see README → Settings), force-quit WhatsApp after each
change, and note whether it still crashes. Change one thing at a time:

1. v1.1.0-beta1 with default settings (profile `auto` → `conservative` on iOS 15.0–15.3)
2. `ReportedVersionSpoof` = `false`
3. `DeepOSVersionSpoof` = `false`
4. `SwiftHooks` = `false`
5. `ObjCHooks` = `false`
6. `Enabled` = `false`. If it still crashes now, WA15Fix's hooks are not the cause. A WhatsApp build
   that does not run on this iOS version, or another tweak, is more likely.

Open an issue with the **Crash report** template:
<https://github.com/abu00salman/WA15Fix/issues/new?template=crash_report.md>
