#!/usr/bin/env python3
"""Stamp CPU_SUBTYPE_PTRAUTH_ABI_VERSION_1 on the arm64e slice of a fat Mach-O.

ld64.lld 11 (the theos toolchain) writes the arm64e slice with cpusubtype 2.
Xcode's ld64 writes 0x80000002 (ARM64E | PTRAUTH_ABI_VERSION_1). Without the
ABI flag dyld refuses the arm64e slice and runs the arm64 one instead, so every
__arm64e__ code path disappears — including __xpaci, which turns into an
identity macro and leaves kernel pointers PAC-signed. That is what broke the
iOS 15/16 proto walk after the build moved off macOS.

Run this after lipo and before signing: the code signature covers the header.
"""
import struct
import sys

CPU_TYPE_ARM64 = 0x0100000C
CPU_SUBTYPE_ARM64E = 2
CPU_SUBTYPE_PTRAUTH_ABI_VERSION_1 = 0x80000000

FAT_MAGIC = 0xCAFEBABE
FAT_MAGIC_64 = 0xCAFEBABF


def arch_entries(data):
    magic = struct.unpack(">I", data[:4])[0]
    if magic not in (FAT_MAGIC, FAT_MAGIC_64):
        return magic, []
    count = struct.unpack(">I", data[4:8])[0]
    step = 32 if magic == FAT_MAGIC_64 else 20
    out = []
    for i in range(count):
        base = 8 + i * step
        cputype, cpusubtype = struct.unpack(">iI", data[base:base + 8])
        if magic == FAT_MAGIC_64:
            offset, size = struct.unpack(">QQ", data[base + 8:base + 24])
        else:
            offset, size = struct.unpack(">II", data[base + 8:base + 16])
        out.append((base, cputype, cpusubtype, offset, size))
    return magic, out


def main(path):
    with open(path, "rb") as fh:
        data = bytearray(fh.read())

    magic, entries = arch_entries(data)
    if magic not in (FAT_MAGIC, FAT_MAGIC_64):
        print(f"{path}: thin binary, nothing to stamp")
        return 0

    patched = 0
    for base, cputype, cpusubtype, offset, _ in entries:
        if cputype != CPU_TYPE_ARM64:
            continue
        if (cpusubtype & 0x00FFFFFF) != CPU_SUBTYPE_ARM64E:
            continue
        if cpusubtype & CPU_SUBTYPE_PTRAUTH_ABI_VERSION_1:
            continue
        stamped = cpusubtype | CPU_SUBTYPE_PTRAUTH_ABI_VERSION_1
        struct.pack_into(">I", data, base + 4, stamped)
        inner = offset + 8
        struct.pack_into("<I", data, inner, stamped)
        patched += 1
        print(f"{path}: arm64e cpusubtype {cpusubtype:#010x} -> {stamped:#010x}")

    if not patched:
        print(f"{path}: no arm64e slice needed stamping")
        return 0

    with open(path, "wb") as fh:
        fh.write(data)
    return 0


if __name__ == "__main__":
    if len(sys.argv) < 2:
        print(__doc__)
        sys.exit(2)
    sys.exit(main(sys.argv[1]))
