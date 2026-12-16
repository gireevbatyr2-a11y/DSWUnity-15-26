#!/usr/bin/env python3
"""Recover a field offset from a getter/setter in the il2cpp dump + binary.

    getoff.py Player get_IsPrepareAttack
    getoff.py Player RootTF --image /workspace/dumps/ob56/UnityFramework

Finds the method RVA in the dump index (IL2CPPDB), disassembles the first
window with capstone and prints every load/store that uses a register
displacement, so the offset the method really touches is visible even when
the field name is obfuscated. Free Fire wraps most methods in the IFix
prologue, hence the window is wider than a hand-written getter needs.
"""

import argparse
import os
import re
import sqlite3
import sys

import capstone

DB = os.environ.get("IL2CPPDB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "dump.sqlite"))


def find(db, cls, method):
    rows = db.execute(
        "select c.namespace, c.name, m.rva from methods m join classes c on c.id = m.class_id "
        "where m.name = ? and (? is null or c.name = ?)",
        (method, cls, cls),
    ).fetchall()
    return rows


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("cls", nargs="?", default=None)
    ap.add_argument("method")
    ap.add_argument("--image", default=os.environ.get("UF_BIN", "/tmp/UF.bin"))
    ap.add_argument("--count", type=int, default=30)
    ap.add_argument("--all", action="store_true", help="print every instruction")
    args = ap.parse_args()

    db = sqlite3.connect(DB)
    rows = find(db, args.cls, args.method)
    if not rows:
        sys.exit(f"no method {args.cls}::{args.method}")

    md = capstone.Cs(capstone.CS_ARCH_ARM64, capstone.CS_MODE_ARM)
    data = open(args.image, "rb").read()
    for ns, name, rva in rows:
        if not rva:
            continue
        print(f"== {ns}.{name}::{args.method} @ {rva:#x}")
        code = data[rva:rva + args.count * 4]
        bodies = [rva]
        for ins in md.disasm(code, rva):
            op = ins.op_str
            interesting = args.all or any(k in op for k in ("[x0", "[x19", "[x20", "[x1", "#0x"))
            if interesting:
                print(f"  {ins.address:#x}: {ins.mnemonic:8} {op}")
            # IFix prologue: cbz w0, <unpatched body>
            m = re.match(r"cbz\s+w0, #(0x[0-9a-f]+)", op)
            if m:
                bodies.append(int(m.group(1), 16))
        for body in bodies[1:]:
            print(f"-- unpatched body @ {body:#x}")
            for ins in md.disasm(data[body:body + 14 * 4], body):
                op = ins.op_str
                if args.all or any(k in op for k in ("[x0", "[x19", "[x20", "[x1", "#0x")):
                    print(f"  {ins.address:#x}: {ins.mnemonic:8} {op}")


if __name__ == "__main__":
    main()
