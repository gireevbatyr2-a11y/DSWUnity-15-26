#!/usr/bin/env python3
"""Disassembly helpers for the in-tree UnityFramework dump.

    python3 tools/ufre/ufre.py dis 0x6397330 40
    python3 tools/ufre/ufre.py bl 0x639755c
    python3 tools/ufre/ufre.py scan 0x56a64c4 0x56a7900 "#0xe50"

The image is expected at /tmp/UF.bin (208 MB, from the dump branch) and has
RVA == file offset: __TEXT vmaddr is 0.
"""

import os
import sys

import numpy as np

try:
    import capstone
except ImportError:
    sys.exit("pip install capstone numpy")

IMAGE = os.environ.get("UF_BIN", "/tmp/UF.bin")

MD = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
DATA = None
WORDS = None


def load():
    global DATA, WORDS
    if DATA is None:
        DATA = np.fromfile(IMAGE, dtype=np.uint8)
        WORDS = DATA[: len(DATA) // 4 * 4].view(np.uint32)
    return DATA


def dis(addr, count=40, before=0):
    data = load()
    start = addr - before
    out = []
    for ins in MD.disasm(data[start:start + count * 4 + before], start):
        out.append(f"{ins.address:#x}: {ins.mnemonic:8} {ins.op_str}")
        if len(out) >= count:
            break
    return "\n".join(out)


def bl_callers(target, tol=0):
    """Every BL whose target is within `tol` bytes of `target`."""
    load()
    idx = np.nonzero((WORDS >> 26) == 0b100101)[0]
    imm = (WORDS[idx] & 0x3FFFFF).astype(np.int64)
    imm = np.where((imm >> 25) & 1, imm | 0xFFC00000, imm)
    hits = idx[np.abs(idx * 4 + (imm << 2) - target) <= tol]
    return [int(i) * 4 for i in hits]


def scan(lo, hi, needle):
    """Instructions in [lo,hi) whose operand text contains `needle`."""
    data = load()
    out = []
    for ins in MD.disasm(data[lo:hi], lo):
        if needle in ins.op_str:
            out.append(f"{ins.address:#x}: {ins.mnemonic} {ins.op_str}")
    return "\n".join(out)


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return
    cmd = argv[1]
    if cmd == "dis":
        print(dis(int(argv[2], 16), int(argv[3]) if len(argv) > 3 else 40,
                  int(argv[4], 16) if len(argv) > 4 else 0))
    elif cmd == "bl":
        for c in bl_callers(int(argv[2], 16)):
            print(f"{c:#x}")
    elif cmd == "scan":
        print(scan(int(argv[2], 16), int(argv[3], 16), argv[4]))
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv)


def bl_callers(target):
    """All BL sites whose decoded target equals `target` (vectorised)."""
    load()
    w = WORDS
    is_bl = ((w & np.uint32(0xFC000000)) == np.uint32(0x94000000)) | \
            ((w & np.uint32(0xFC000000)) == np.uint32(0x14000000))
    idx = np.nonzero(is_bl)[0].astype(np.int64)
    imm = (w[idx] & np.uint32(0x03FFFFFF)).astype(np.int64)
    imm = np.where(imm >= 0x02000000, imm - 0x04000000, imm) * 4
    tgt = idx * 4 + imm
    return idx[tgt == target] * 4
