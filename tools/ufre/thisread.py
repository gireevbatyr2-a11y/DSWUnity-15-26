#!/usr/bin/env python3
"""Proven field access scan: only counts accesses whose base register is `this`.

  python3 tools/ufre/thisread.py Player 0xE50

How it decides "this": the method prologue must contain `mov xN, x0` within the
first 15 instructions; xN is then treated as the object pointer for the whole
body. Anything else (including vtable slots reached through `ldr x8,[x19]`) is
ignored. This is the check that separates real field accesses from interface
slot reads -- see docs/RE-UNITYFRAMEWORK.md section 22.
"""
import argparse, os, re, sqlite3, sys
import capstone

DEFAULT_BIN = "/tmp/UF.bin"
DEFAULT_DB = "/tmp/dump.sqlite"

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cls")
    ap.add_argument("offset")
    ap.add_argument("--bin", default=os.environ.get("UFBIN", DEFAULT_BIN))
    ap.add_argument("--db", default=os.environ.get("IL2CPPDB", DEFAULT_DB))
    a = ap.parse_args()
    off = int(a.offset, 0)

    db = sqlite3.connect(a.db)
    rows = db.execute(
        "select m.name, m.rva from methods m join classes c on c.id = m.class_id "
        "where c.name = ? order by m.rva", (a.cls,)).fetchall()
    if not rows:
        print(f"no methods for class {a.cls}", file=sys.stderr)
        return 1
    starts = [r[1] for r in rows]

    data = open(a.bin, "rb").read()
    md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
    pat = re.compile(r"\[(x\d+), #0x%x\]" % off)

    total = 0
    for i, (name, rva) in enumerate(rows):
        hi = starts[i + 1] if i + 1 < len(starts) else rva + 0x8000
        regs = set()
        for j, ins in enumerate(md.disasm(data[rva:min(hi, rva + 0x60)], rva)):
            if j > 14:
                break
            m = re.match(r"(x\d+), x0$", ins.op_str)
            if ins.mnemonic == "mov" and m:
                regs.add(m.group(1))
        if not regs:
            continue
        for ins in md.disasm(data[rva:hi], rva):
            m = pat.search(ins.op_str)
            if m and m.group(1) in regs:
                print(f"{ins.address:#x}  {a.cls}.{name}  {ins.mnemonic} {ins.op_str}")
                total += 1
    print(f"-- {total} proven accesses of {a.cls}+{off:#x}")
    return 0

if __name__ == "__main__":
    sys.exit(main())
