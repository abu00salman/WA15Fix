#!/usr/bin/env python3
"""Static validation of the WA15Fix .deb (runs in CI and locally).

Checks package metadata, file layout, the injection filter, Mach-O slices,
arm64e ABI, code signature, RootHide linkage and the absence of hard-coded
jailbreak paths. Needs only python3 and dpkg-deb.

Usage: validate_deb.py path/to/package.deb [--require-new-arm64e-abi]
"""

import plistlib
import re
import struct
import subprocess
import sys
import tempfile
from pathlib import Path

FAILS = []
WARNS = []


def ok(msg):
    print(f"  ok    {msg}")


def fail(msg):
    print(f"  FAIL  {msg}")
    FAILS.append(msg)


def warn(msg):
    print(f"  warn  {msg}")
    WARNS.append(msg)


def check(cond, msg):
    (ok if cond else fail)(msg)


# --- Mach-O helpers ---------------------------------------------------------

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF
CPU_TYPE_ARM64 = 0x0100000C
LC_CODE_SIGNATURE = 0x1D
LC_ID_DYLIB = 0xD
LC_LOAD_DYLIB = 0xC
LC_LOAD_WEAK_DYLIB = 0x80000018
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
PLATFORM_IOS = 2


def parse_thin(data, off):
    magic, cputype, cpusub, filetype, ncmds, sizeofcmds, flags, _ = struct.unpack_from("<IiIIIIII", data, off)
    if magic != MH_MAGIC_64:
        raise ValueError("not a 64-bit Mach-O slice")
    cmds = []
    p = off + 32
    for _ in range(ncmds):
        cmd, size = struct.unpack_from("<II", data, p)
        if cmd == LC_BUILD_VERSION:
            platform, minos, sdk = struct.unpack_from("<III", data, p + 8)
            cmds.append((cmd, (platform, minos, sdk)))
        elif cmd == LC_VERSION_MIN_IPHONEOS:
            minos, sdk = struct.unpack_from("<II", data, p + 8)
            cmds.append((cmd, (PLATFORM_IOS, minos, sdk)))
        elif cmd in (LC_ID_DYLIB, LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB):
            name_off = struct.unpack_from("<I", data, p + 8)[0]
            name = data[p + name_off:p + size].split(b"\0", 1)[0].decode()
            cmds.append((cmd, name))
        else:
            cmds.append((cmd, None))
        p += size
    sub = cpusub & 0xFF
    caps = (cpusub >> 24) & 0xFF
    arch = "arm64e" if (cputype == CPU_TYPE_ARM64 and sub == 2) else ("arm64" if cputype == CPU_TYPE_ARM64 else hex(cputype))
    return {"arch": arch, "caps": caps, "filetype": filetype, "cmds": cmds}


def fmt_ver(v):
    return f"{v >> 16}.{(v >> 8) & 0xFF}.{v & 0xFF}"


def parse_macho(data):
    magic = struct.unpack_from(">I", data, 0)[0]
    if magic == FAT_MAGIC:
        n = struct.unpack_from(">I", data, 4)[0]
        slices = []
        for i in range(n):
            _, _, off, size, _ = struct.unpack_from(">iiIII", data, 8 + 20 * i)
            slices.append(parse_thin(data, off))
        return slices
    return [parse_thin(data, 0)]


# --- main --------------------------------------------------------------------

def main():
    if len(sys.argv) < 2:
        print(__doc__)
        return 2
    deb = Path(sys.argv[1])
    require_new_abi = "--require-new-arm64e-abi" in sys.argv

    print(f"Validating {deb}")
    with tempfile.TemporaryDirectory() as tmp:
        root = Path(tmp) / "data"
        ctrl = Path(tmp) / "control"
        subprocess.run(["dpkg-deb", "-x", str(deb), str(root)], check=True)
        subprocess.run(["dpkg-deb", "-e", str(deb), str(ctrl)], check=True)

        print("[control]")
        fields = {}
        for line in (ctrl / "control").read_text().splitlines():
            if ":" in line and not line.startswith(" "):
                k, v = line.split(":", 1)
                fields[k.strip()] = v.strip()
        check(fields.get("Package") == "com.abu00salman.wa15fix", f"Package = {fields.get('Package')}")
        check(fields.get("Architecture") == "iphoneos-arm64e", f"Architecture = {fields.get('Architecture')} (RootHide uses iphoneos-arm64e)")
        check(re.fullmatch(r"\d+\.\d+\.\d+", fields.get("Version", "")) is not None, f"Version = {fields.get('Version')} (final, no debug suffix)")
        check("mobilesubstrate" in fields.get("Depends", ""), "Depends on mobilesubstrate (ElleKit provides it on Dopamine)")
        conffiles = (ctrl / "conffiles").read_text().split() if (ctrl / "conffiles").exists() else []
        check("/var/mobile/Library/Preferences/com.abu00salman.wa15fix.plist" in conffiles, "settings plist is a conffile (user edits survive upgrades)")
        for script in ("preinst", "postinst", "prerm", "postrm"):
            check(not (ctrl / script).exists(), f"no {script} maintainer script (nothing runs as root on install/remove)")

        print("[layout]")
        files = sorted(str(p.relative_to(root)) for p in root.rglob("*") if p.is_file())
        for f in files:
            print(f"        {f}")
        allowed = ("Library/MobileSubstrate/DynamicLibraries/", "var/mobile/Library/Preferences/")
        check(all(f.startswith(allowed) for f in files), "every file is under Library/MobileSubstrate or var/mobile/Library/Preferences")
        check(not any(f.startswith(("System/", "usr/", "bin/", "sbin/", "etc/", "private/", "Applications/")) for f in files),
              "nothing installed into system-like locations")
        check(not any(f.startswith("var/jb") for f in files), "no /var/jb prefix (RootHide uses a random jbroot)")
        dylib = root / "Library/MobileSubstrate/DynamicLibraries/WA15Fix.dylib"
        filt = root / "Library/MobileSubstrate/DynamicLibraries/WA15Fix.plist"
        prefs = root / "var/mobile/Library/Preferences/com.abu00salman.wa15fix.plist"
        check(dylib.exists(), "WA15Fix.dylib present")
        check(filt.exists(), "WA15Fix.plist filter present")
        check(prefs.exists(), "default settings plist present")

        print("[filter]")
        raw = filt.read_bytes() if filt.exists() else b""
        try:
            # Theos converts the filter to a binary/XML plist when plutil is available.
            flt = plistlib.loads(raw).get("Filter", {})
            bundles = list(flt.get("Bundles", []))
            extra = [k for k in flt if k != "Bundles"]
        except Exception:  # noqa: BLE001 - OpenStep text format
            text = raw.decode("utf-8", "replace")
            bundles = re.findall(r'"([^"]+)"', text)
            extra = [k for k in ("Executables", "Classes", "CoreFoundationVersion") if k in text]
        check(bundles == ["net.whatsapp.WhatsApp"], f"filter bundles = {bundles} (WhatsApp only)")
        check(not extra, f"no extra filter keys {extra}")

        print("[settings]")
        try:
            settings = plistlib.loads(prefs.read_bytes())
            check(settings.get("SpoofedOSVersion") == "15.5", f"SpoofedOSVersion = {settings.get('SpoofedOSVersion')}")
            check(settings.get("Enabled") is True, "Enabled = true")
        except Exception as e:  # noqa: BLE001
            fail(f"settings plist does not parse: {e}")

        print("[mach-o]")
        data = dylib.read_bytes() if dylib.exists() else b""
        slices = parse_macho(data) if data else []
        archs = [s["arch"] for s in slices]
        check("arm64" in archs, f"arm64 slice present (WhatsApp on A15 runs arm64) -> {archs}")
        check("arm64e" in archs, "arm64e slice present")
        for s in slices:
            check(s["filetype"] == 6, f"{s['arch']}: MH_DYLIB")
            check(any(c == LC_CODE_SIGNATURE for c, _ in s["cmds"]), f"{s['arch']}: code signature present (ldid)")
            bv = [n for c, n in s["cmds"] if c in (LC_BUILD_VERSION, LC_VERSION_MIN_IPHONEOS)]
            if bv:
                platform, minos, sdk = bv[0]
                check(platform == PLATFORM_IOS, f"{s['arch']}: platform iOS ({platform})")
                check(minos <= 0x000F0400, f"{s['arch']}: minimum iOS {fmt_ver(minos)} <= 15.4 (loads on iOS 15.4.1), SDK {fmt_ver(sdk)}")
            else:
                fail(f"{s['arch']}: no LC_BUILD_VERSION / LC_VERSION_MIN_IPHONEOS")
            libs = [n for c, n in s["cmds"] if c in (LC_LOAD_DYLIB, LC_LOAD_WEAK_DYLIB)]
            ident = [n for c, n in s["cmds"] if c == LC_ID_DYLIB]
            check(ident and ident[0].startswith("@loader_path/.jbroot/"), f"{s['arch']}: install name {ident}")
            jb = [l for l in libs if not l.startswith(("/usr/lib/", "/System/"))]
            check(all(l.startswith("@loader_path/.jbroot/") for l in jb), f"{s['arch']}: jailbreak libs linked via @loader_path/.jbroot {jb}")
            check(any(l.endswith("libsubstrate.dylib") for l in libs), f"{s['arch']}: links libsubstrate (ElleKit)")
            if s["arch"] == "arm64e":
                if s["caps"] & 0x80:
                    ok("arm64e: new (iOS 14+) pointer-authentication ABI")
                elif require_new_abi:
                    fail("arm64e: OLD ABI slice (build on macOS/Xcode for the new ABI)")
                else:
                    warn("arm64e: old ABI slice (expected on Linux toolchains; WhatsApp loads the arm64 slice)")
        check(b"/var/jb" not in data, "no hard-coded /var/jb string in the binary")
        check(b"/var/mobile/Containers" not in data, "no hard-coded app container paths")

    print()
    print(f"{'PASSED' if not FAILS else 'FAILED'}: {len(FAILS)} failure(s), {len(WARNS)} warning(s)")
    return 1 if FAILS else 0


if __name__ == "__main__":
    sys.exit(main())
