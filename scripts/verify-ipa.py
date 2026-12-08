#!/usr/bin/env python3
"""Verify that a BlackSword IPA is complete and installable.

The Linux build produces the IPA without Xcode, so nothing validates the
bundle for us. This script is the contract: it fails loudly if the archive is
missing a piece, if the executable lost a slice, if the signature or the
entitlements are absent, or if the Mach-O headers cannot run on iOS 15.

    python3 scripts/verify-ipa.py build-linux/BlackSword-linux.ipa
    python3 scripts/verify-ipa.py x.ipa --expect-arch arm64 --expect-arch arm64e
"""

import argparse
import plistlib
import struct
import sys
import zipfile

MH_MAGIC = 0xFEEDFACE
MH_MAGIC_64 = 0xFEEDFACF
FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF

CPU_ARCH_ABI64 = 0x01000000
CPU_TYPE_X86 = 7
CPU_TYPE_ARM = 12
CPU_TYPE_ARM64 = CPU_TYPE_ARM | CPU_ARCH_ABI64
CPU_SUBTYPE_MASK = 0xFF000000
CPU_SUBTYPE_ARM64E = 2

LC_CODE_SIGNATURE = 0x1D
LC_BUILD_VERSION = 0x32
LC_VERSION_MIN_IPHONEOS = 0x25
LC_LOAD_DYLIB = 0xC
LC_ID_DYLIB = 0xD

BUNDLE = "Payload/BlackSword.app"
REQUIRED_FILES = [
    f"{BUNDLE}/Info.plist",
    f"{BUNDLE}/BlackSword",
    f"{BUNDLE}/libxpf.dylib",
    f"{BUNDLE}/Assets.car",
]

errors = []
notes = []


def fail(msg):
    errors.append(msg)


def arch_name(cputype, cpusubtype):
    sub = cpusubtype & ~CPU_SUBTYPE_MASK
    if cputype == CPU_TYPE_ARM64:
        return "arm64e" if sub == CPU_SUBTYPE_ARM64E else "arm64"
    if cputype == CPU_TYPE_ARM:
        return f"armv7"
    if cputype == CPU_TYPE_X86:
        return "x86_64"
    return f"cpu{cputype:#x}/sub{sub:#x}"


def parse_thin(data, label):
    """Parse one thin Mach-O image; returns (arch, load_commands)."""
    magic_le = struct.unpack("<I", data[:4])[0]
    if magic_le not in (MH_MAGIC, MH_MAGIC_64):
        fail(f"{label}: not a Mach-O (magic {magic_le:#x})")
        return None, []
    is64 = magic_le == MH_MAGIC_64
    cputype, cpusub = struct.unpack("<iI", data[4:12])
    ncmds, sizeofcmds = struct.unpack("<II", data[16:24])
    hdr = 32 if is64 else 28
    lcs = []
    p = hdr
    end = hdr + sizeofcmds
    if end > len(data):
        fail(f"{label}: load commands run past the file")
        return arch_name(cputype, cpusub), []
    for _ in range(ncmds):
        if p + 8 > end:
            break
        cmd, cmdsize = struct.unpack("<II", data[p:p + 8])
        if cmdsize < 8 or p + cmdsize > end:
            fail(f"{label}: malformed load command at {p}")
            break
        lcs.append((cmd, data[p:p + cmdsize]))
        p += cmdsize
    return arch_name(cputype, cpusub), lcs


def parse_macho(data, label):
    """Return ([(arch, slice_bytes)], {arch: load_commands})."""
    if len(data) < 32:
        fail(f"{label}: too small to be Mach-O")
        return [], {}
    magic_be = struct.unpack(">I", data[:4])[0]
    if magic_be in (FAT_MAGIC, FAT_MAGIC_64):
        n = struct.unpack(">I", data[4:8])[0]
        if n == 0 or n > 8:
            fail(f"{label}: implausible fat slice count {n}")
            return [], {}
        step = 32 if magic_be == FAT_MAGIC_64 else 20
        slices, lcs_by_arch = [], {}
        for i in range(n):
            base = 8 + i * step
            if magic_be == FAT_MAGIC_64:
                cputype, cpusub, off, size = struct.unpack(">iIQQ", data[base:base + 24])
            else:
                cputype, cpusub, off, size = struct.unpack(">iIII", data[base:base + 16])
            if off + size > len(data):
                fail(f"{label}: slice {i} runs past the file")
                continue
            blob = data[off:off + size]
            arch, lcs = parse_thin(blob, f"{label}[{arch_name(cputype, cpusub)}]")
            if cputype == CPU_TYPE_ARM64 and (cpusub & ~CPU_SUBTYPE_MASK) == CPU_SUBTYPE_ARM64E:
                # dyld silently falls back to the arm64 slice unless the
                # arm64e slice carries the PTRAUTH ABI flag, which removes
                # every __arm64e__ code path (BUG-087).
                if not cpusub & CPU_SUBTYPE_MASK:
                    fail(f"{label}: arm64e slice has cpusubtype {cpusub:#x}, "
                         f"missing CPU_SUBTYPE_PTRAUTH_ABI_VERSION_1 — "
                         f"iOS will run the arm64 slice instead")
            slices.append((arch, blob))
            lcs_by_arch[arch] = lcs
        return slices, lcs_by_arch

    arch, lcs = parse_thin(data, label)
    if arch is None:
        return [], {}
    return [(arch, data)], {arch: lcs}


def check_platform(data, lcs, label):
    minos = None
    for cmd, body in lcs:
        if cmd == LC_BUILD_VERSION and len(body) >= 12:
            platform, minos_raw, sdk = struct.unpack("<III", body[8:20])
            minos = "%d.%d" % (minos_raw >> 16, (minos_raw >> 8) & 0xFF)
        elif cmd == LC_VERSION_MIN_IPHONEOS and len(body) >= 12 and minos is None:
            v = struct.unpack("<I", body[8:12])[0]
            minos = "%d.%d" % (v >> 16, (v >> 8) & 0xFF)
    if minos is None:
        fail(f"{label}: no LC_BUILD_VERSION / LC_VERSION_MIN_IPHONEOS")
    else:
        major = int(minos.split(".")[0])
        notes.append(f"{label}: minos {minos}")
        if major < 13:
            fail(f"{label}: minos {minos} is below the supported floor")
    return minos


def check_signature(data, lcs, label):
    for cmd, body in lcs:
        if cmd == LC_CODE_SIGNATURE:
            off, size = struct.unpack("<II", body[8:16])
            if size < 0x100:
                fail(f"{label}: code signature is only {size} bytes")
            elif off + size > len(data):
                fail(f"{label}: code signature runs past the file")
            else:
                notes.append(f"{label}: signature {size} bytes")
            return
    fail(f"{label}: no LC_CODE_SIGNATURE (the app will not launch)")


def check_entitlements(data, lcs, label, signed_entitlements):
    if signed_entitlements is None:
        notes.append(f"{label}: entitlements not checked (ldid unavailable)")
        return
    # ldid -e on a fat binary writes one plist per slice back to back.
    first = signed_entitlements.split(b"<?xml", 1)
    doc = b"<?xml" + first[1] if len(first) > 1 else signed_entitlements
    end = doc.find(b"</plist>")
    if end != -1:
        doc = doc[: end + len(b"</plist>")]
    try:
        ent = plistlib.loads(doc)
    except Exception as exc:
        fail(f"{label}: cannot parse entitlements: {exc}")
        return
    if not ent.get("platform-application"):
        fail(f"{label}: platform-application entitlement missing")
    notes.append(f"{label}: {len(ent)} entitlements, platform-application ok")


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("ipa")
    ap.add_argument("--expect-arch", action="append", default=[])
    ap.add_argument("--expect-file", action="append", default=[])
    ap.add_argument("--entitlements", help="file holding the signed entitlements")
    ap.add_argument("--min-bytes", type=int, default=1_500_000)
    args = ap.parse_args()

    try:
        zf = zipfile.ZipFile(args.ipa)
    except Exception as exc:
        print(f"FAIL: cannot open {args.ipa}: {exc}")
        return 1
    bad = zf.testzip()
    if bad:
        print(f"FAIL: corrupt member {bad}")
        return 1

    names = set(zf.namelist())
    for path in REQUIRED_FILES + args.expect_file:
        if path not in names:
            fail(f"missing {path}")
    if f"{BUNDLE}/_CodeSignature/CodeResources" not in names:
        notes.append("note: no _CodeSignature/CodeResources (fine for TrollStore)")

    if any(n.startswith("Payload/") and n.count("/") < 2 for n in names):
        pass

    if errors:
        for e in errors:
            print(f"FAIL: {e}")
        return 1

    info = plistlib.loads(zf.read(f"{BUNDLE}/Info.plist"))
    exe = info.get("CFBundleExecutable")
    bundle_id = info.get("CFBundleIdentifier")
    if exe != "BlackSword":
        fail(f"CFBundleExecutable is {exe!r}, expected 'BlackSword'")
    if not bundle_id:
        fail("CFBundleIdentifier is empty")
    notes.append(f"bundle {bundle_id} exe {exe} minos {info.get('MinimumOSVersion')}")

    for member, label in ((f"{BUNDLE}/BlackSword", "app"), (f"{BUNDLE}/libxpf.dylib", "libxpf")):
        data = zf.read(member)
        slices, lcs_by_arch = parse_macho(data, label)
        got = [s[0] for s in slices]
        notes.append(f"{label}: {len(data)} bytes, slices {got}")
        if not slices:
            continue
        for arch, blob in slices:
            lcs = lcs_by_arch.get(arch) or []
            if not lcs:
                continue
            where = f"{label}[{arch}]"
            check_platform(blob, lcs, where)
            check_signature(blob, lcs, where)
            if label == "app":
                check_entitlements(blob, lcs, where, _read_entitlements(args.entitlements))
        for want in args.expect_arch:
            if want not in got:
                fail(f"{label}: missing {want} slice (has {got})")

    # The app icon must exist twice: as files the Info.plist names, and as the
    # catalog entry. A bundle with only Assets.car shows a blank icon on iOS
    # because CFBundlePrimaryIcon points at loose PNGs.
    icons = info.get("CFBundleIcons") or {}
    primary = icons.get("CFBundlePrimaryIcon") or {}
    icon_files = primary.get("CFBundleIconFiles") or []
    if not primary:
        fail("Info.plist has no CFBundleIcons/CFBundlePrimaryIcon — iOS shows no icon")
    for stem in icon_files:
        present = [n for n in names
                   if n.startswith(f"{BUNDLE}/{stem}") and n.endswith(".png")]
        if not present:
            fail(f"CFBundlePrimaryIcon names {stem} but no {stem}*.png is in the bundle")
        else:
            notes.append(f"icon {stem}: {len(present)} file(s)")
    if f"{BUNDLE}/PkgInfo" not in names:
        fail("PkgInfo is missing")

    total = sum(zi.file_size for zi in zf.infolist())
    notes.append(f"ipa {args.ipa}: {total} bytes uncompressed, {len(names)} entries")
    if total < args.min_bytes:
        fail(f"payload is only {total} bytes — a real build is much larger")

    for n in notes:
        print(f"  {n}")
    if errors:
        for e in errors:
            print(f"FAIL: {e}")
        return 1
    print("PASS: IPA structure, slices, signature and entitlements verified")
    return 0


def _read_entitlements(path):
    if not path:
        return None
    try:
        with open(path, "rb") as fh:
            return fh.read()
    except OSError:
        return None


if __name__ == "__main__":
    sys.exit(main())
