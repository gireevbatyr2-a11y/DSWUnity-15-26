#!/usr/bin/env python3
"""Extract LC_UUIDs for every slice of the main binary in a shipped IPA.

Canonical source for the release-table UUID column: the .ips crash reports
embed the binary's LC_UUID, so the table must carry exactly these values.

The main executable is located structurally: a Payload/<App>/<Name> member
with no file extension whose Mach-O is a FAT (universal) binary — the same
selection the packager uses for CFBundleExecutable. Info.plist is a binary
plist, so it is NOT string-parsed.

Usage: python3 tools/kcverify/extract_ipa_uuids.py releases/Cofi-2026-12-06-fixNN.ipa
"""
import struct
import sys
import zipfile

FAT_MAGIC = 0xCAFEBABE
MH_MAGIC_64 = 0xFEEDFACF
LC_UUID = 0x1B
CPU_ARM64 = 0x0100000C
CPU_ARM64E = 0x0100000D


def slice_uuids(s: bytes):
    hm, nc = struct.unpack("<II", s[:8])
    if hm != MH_MAGIC_64:
        return []
    q = 32  # mach_header_64 is 32 bytes
    out = []
    for _ in range(nc):
        if q + 8 > len(s):
            break
        cmd, cs = struct.unpack("<II", s[q:q + 8])
        if cmd == LC_UUID and cs >= 24:
            out.append(s[q + 8:q + 24].hex())
        q += cs
    return out


def uuid_str(h: str) -> str:
    b = bytes.fromhex(h)
    return f"{b[0]:02X}{b[1]:02X}{b[2]:02X}{b[3]:02X}-{b[4]:02X}{b[5]:02X}-" \
           f"{b[6]:02X}{b[7]:02X}-{b[8]:02X}{b[9]:02X}-" \
           f"{b[10]:02X}{b[11]:02X}{b[12]:02X}{b[13]:02X}{b[14]:02X}{b[15]:02X}"


def main() -> None:
    ipa = sys.argv[1]
    z = zipfile.ZipFile(ipa)
    candidates = [n for n in z.namelist()
                  if n.startswith("Payload/") and n.count("/") == 2
                  and "." not in n.split("/")[-1]]
    if not candidates:
        raise SystemExit("no extension-less executable member in Payload/")
    # Main executable: the first candidate that is a fat Mach-O.
    data = None
    used = None
    for name in candidates:
        try:
            d = z.read(name)
        except KeyError:
            continue
        if len(d) > 8 and struct.unpack(">I", d[:4])[0] == FAT_MAGIC:
            data = d
            used = name
            break
    if data is None:
        raise SystemExit("no fat Mach-O member found in Payload/")
    names = {CPU_ARM64: "arm64", CPU_ARM64E: "arm64e"}
    n = struct.unpack(">I", data[4:8])[0]
    off = 8
    found = False
    for _ in range(n):
        ct, st, fo, fs = struct.unpack(">IIII", data[off:off + 16])
        off += 20
        for u in slice_uuids(data[fo:fo + fs]):
            print(f"{("arm64e" if (st & 0xFF) == 0x2 else names.get(ct, hex(ct)))} ({used}): {uuid_str(u)}")
            found = True
    if not found:
        raise SystemExit("no LC_UUID load command found in any slice")


if __name__ == "__main__":
    main()
