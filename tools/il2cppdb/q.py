#!/usr/bin/env python3
"""Query the il2cpp dump index built by build.py.

    q.py class Player
    q.py fields Player
    q.py methods Player | grep Aim
    q.py field 0x614            # every class with a field at that offset
    q.py rva 0x5636F80          # which method lives at that address
    q.py find AimRotation       # name search across classes/fields/methods
"""

import os
import sqlite3
import sys

DB = os.environ.get("IL2CPPDB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "dump.sqlite"))


def conn():
    if not os.path.exists(DB):
        sys.exit(f"no index at {DB}; run build.py first")
    return sqlite3.connect(DB)


def show_class(db, name):
    rows = db.execute("SELECT id, kind, name, namespace, base FROM classes WHERE name=? OR name LIKE ?",
                      (name, f"%.{name}")).fetchall()
    if not rows:
        print("no such class")
        return
    for cid, kind, cname, ns, base in rows:
        print(f"{kind} {cname}  ns={ns or '-'}  base={base or '-'}")
        print("  fields:")
        for typ, fname, off in db.execute(
                "SELECT type, name, offset FROM fields WHERE class_id=? ORDER BY offset", (cid,)):
            print(f"    +{off:#06x}  {typ} {fname}")
        print("  methods:")
        for mname, ret, args, rva in db.execute(
                "SELECT name, ret, args, rva FROM methods WHERE class_id=? ORDER BY rva", (cid,)):
            print(f"    {rva:#x}  {ret} {mname}({args})")


def main(argv):
    if len(argv) < 2:
        print(__doc__)
        return
    cmd, arg = argv[1], (argv[2] if len(argv) > 2 else "")
    db = conn()
    if cmd == "class":
        show_class(db, arg)
    elif cmd == "fields":
        for cid, cname in db.execute("SELECT id, name FROM classes WHERE name=?", (arg,)):
            for typ, fname, off in db.execute(
                    "SELECT type, name, offset FROM fields WHERE class_id=? ORDER BY offset", (cid,)):
                print(f"{cname} +{off:#06x}  {typ} {fname}")
    elif cmd == "methods":
        for cid, cname in db.execute("SELECT id, name FROM classes WHERE name=?", (arg,)):
            for mname, ret, args, rva in db.execute(
                    "SELECT name, ret, args, rva FROM methods WHERE class_id=? ORDER BY rva", (cid,)):
                print(f"{cname}.{mname}({args}) -> {ret} @ {rva:#x}")
    elif cmd == "field":
        off = int(arg, 16)
        for cname, typ, fname in db.execute(
                "SELECT c.name, f.type, f.name FROM fields f JOIN classes c ON c.id=f.class_id "
                "WHERE f.offset=? ORDER BY c.name", (off,)):
            print(f"{cname} +{off:#06x}  {typ} {fname}")
    elif cmd == "rva":
        rva = int(arg, 16)
        for cname, mname, ret, args in db.execute(
                "SELECT c.name, m.name, m.ret, m.args FROM methods m JOIN classes c ON c.id=m.class_id "
                "WHERE m.rva=?", (rva,)):
            print(f"{cname}.{mname}({args}) -> {ret}")
    elif cmd == "find":
        like = f"%{arg}%"
        for cname, kind in db.execute(
                "SELECT name, kind FROM classes WHERE name LIKE ? ORDER BY length(name) LIMIT 40", (like,)):
            print(f"class {cname} ({kind})")
        for cname, typ, fname, off in db.execute(
                "SELECT c.name, f.type, f.name, f.offset FROM fields f JOIN classes c ON c.id=f.class_id "
                "WHERE f.name LIKE ? ORDER BY length(f.name) LIMIT 40", (like,)):
            print(f"field {cname} +{off:#06x} {typ} {fname}")
        for cname, mname, rva in db.execute(
                "SELECT c.name, m.name, m.rva FROM methods m JOIN classes c ON c.id=m.class_id "
                "WHERE m.name LIKE ? ORDER BY length(m.name) LIMIT 40", (like,)):
            print(f"method {cname}.{mname} @ {rva:#x}")
    else:
        print(__doc__)


if __name__ == "__main__":
    main(sys.argv)
