#!/usr/bin/env python3
"""Render class dossiers from the il2cpp index into a markdown file.

    python3 tools/il2cppdb/atlas.py docs/ATLAS.md Player HBIBDMMOOOK ...

Use `--all-namespace COW.GamePlay` to dump every class of a namespace, or
`--like Aim` to dump every class whose name contains a fragment.
"""

import os
import sqlite3
import sys

DB = os.environ.get("IL2CPPDB", os.path.join(os.path.dirname(os.path.abspath(__file__)), "dump.sqlite"))


def dossier(db, cid, kind, name, ns, base):
    out = [f"### `{name}`", "", f"- kind: {kind}", f"- namespace: {ns or '-'}",
           f"- base: {base or '-'}", ""]
    fields = db.execute("SELECT type, name, offset FROM fields WHERE class_id=? ORDER BY offset",
                        (cid,)).fetchall()
    if fields:
        out += ["| offset | type | name |", "|---|---|---|"]
        out += [f"| {off:#06x} | {t} | {n} |" for t, n, off in fields]
        out.append("")
    methods = db.execute("SELECT name, ret, args, rva FROM methods WHERE class_id=? ORDER BY rva",
                         (cid,)).fetchall()
    if methods:
        out += ["| RVA | signature |", "|---|---|"]
        out += [f"| {rva:#x} | `{ret} {m}({a})` |" for m, ret, a, rva in methods]
        out.append("")
    return "\n".join(out)


def main(argv):
    if len(argv) < 3:
        print(__doc__)
        return
    db = sqlite3.connect(DB)
    out_path, selectors = argv[1], argv[2:]
    rows = []
    if selectors[0] == "--all-namespace":
        rows = db.execute("SELECT id, kind, name, namespace, base FROM classes WHERE namespace=? "
                          "ORDER BY name", (selectors[1],)).fetchall()
    elif selectors[0] == "--like":
        rows = db.execute("SELECT id, kind, name, namespace, base FROM classes WHERE name LIKE ? "
                          "ORDER BY name", (f"%{selectors[1]}%",)).fetchall()
    else:
        for name in selectors:
            rows += db.execute("SELECT id, kind, name, namespace, base FROM classes WHERE name=?",
                               (name,)).fetchall()
    with open(out_path, "w") as fh:
        fh.write(f"# Atlas — {len(rows)} classes\n\n")
        for cid, kind, name, ns, base in rows:
            fh.write(dossier(db, cid, kind, name, ns, base) + "\n")
    print(f"wrote {out_path}: {len(rows)} classes")


if __name__ == "__main__":
    main(sys.argv)
