#!/usr/bin/env python3
"""Mark the arm64e slice of a fat Mach-O as a versioned ptrauth ABI binary.

XNU's grade_arm64e_binary() (bsd/dev/arm/kern_machdep.c) returns grade 0 for an
"unversioned arm64e slice" whose cpusubtype lacks CPU_SUBTYPE_PTRAUTH_ABI, so
iOS falls back to the arm64 slice. In an arm64 process every user-space pacia is
a NOP, which breaks the SpringBoard remote-call signing (BUG-068). Setting the
arm64e slice's cpusubtype to 0x80000002 (PTRAUTH_ABI | ABI version 0) makes the
kernel grade it 12 (preferred) so the app runs arm64e with PAC enabled.

Run before ldid/codesign so the signature covers the patched header.
"""
import struct
import sys


def patch(path: str) -> int:
    data = bytearray(open(path, "rb").read())
    be_magic = struct.unpack(">I", data[:4])[0]
    le_magic = struct.unpack("<I", data[:4])[0]
    if le_magic == 0xFEEDFACF:  # thin 64-bit Mach-O (magic stored little-endian)
        _, mcpu, mcpusub = struct.unpack("<III", data[0:12])
        if (mcpusub & 0x00FFFFFF) == 2 and not (mcpusub & 0x80000000):
            struct.pack_into("<I", data, 8, 0x80000002)
            open(path, "wb").write(data)
            print("patch_arm64e: thin cpusubtype 0x%08x -> 0x80000002" % mcpusub)
        else:
            print("patch_arm64e: thin, nothing to do (cpusubtype 0x%08x)" % mcpusub)
        return 0
    if be_magic != 0xCAFEBABE:
        print("patch_arm64e: not a Mach-O, nothing to do")
        return 0
    n = struct.unpack(">I", data[4:8])[0]
    changed = False
    for i in range(n):
        base = 8 + i * 20
        ct, cs, off, sz, al = struct.unpack(">iiIII", data[base:base + 20])
        _, mcpu, mcpusub = struct.unpack("<III", data[off:off + 12])
        if (mcpusub & 0x00FFFFFF) == 2 and not (mcpusub & 0x80000000):
            struct.pack_into("<I", data, off + 8, 0x80000002)
            struct.pack_into(">I", data, base + 4, 0x80000002)
            changed = True
            print("patch_arm64e: slice %d cpusubtype 0x%08x -> 0x80000002" % (i, mcpusub))
    if changed:
        open(path, "wb").write(data)
        print("patch_arm64e: done")
    else:
        print("patch_arm64e: no unversioned arm64e slice found")
    return 0


if __name__ == "__main__":
    sys.exit(patch(sys.argv[1]))
