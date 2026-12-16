#!/usr/bin/env python3
"""List code that writes a field offset, resolved to owning methods.

  python3 tools/ufre/writers.py 0x614 [--class Player] [--bin /tmp/UF.bin]

Scans str/strb/strh/str s/str d/stp/stur forms whose immediate equals the
offset (scaled), and resolves each site to the nearest method start.

Caveat: a match only proves *some* object at that offset is written. Verify the
base register is the `this` pointer (or a known class instance) before treating
the site as a field write -- vtable slots share the same encoding.
"""
import argparse, bisect, os, sqlite3, sys
import numpy as np

DEFAULT_BIN = "/tmp/UF.bin"
DEFAULT_DB = "/tmp/dump.sqlite"

def load_db(path):
    db = sqlite3.connect(path)
    rows = db.execute(
        "select c.name, m.name, m.args, m.rva from methods m "
        "join classes c on c.id = m.class_id order by m.rva").fetchall()
    return rows

def scan(W, off):
    sites = []
    # str w / str x / str s / str d : imm12 = off / size
    for size, cls in ((4, 0xB9000000), (8, 0xF9000000),
                      (4, 0xBD000000), (8, 0xFD000000)):
        if off % size:
            continue
        imm = off // size
        if imm > 0xFFF:
            continue
        m = ((W & 0xFFC00000) == cls) & (((W >> 10) & 0xFFF) == imm)
        sites += [int(i) * 4 for i in np.nonzero(m)[0]]
    # strb / strh
    for size, cls in ((1, 0x39000000), (2, 0x79000000)):
        if off % size:
            continue
        imm = off // size
        if imm > 0xFFF:
            continue
        m = ((W & 0xFFC00000) == cls) & (((W >> 10) & 0xFFF) == imm)
        sites += [int(i) * 4 for i in np.nonzero(m)[0]]
    return sorted(sites)

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("offset", help="field offset, e.g. 0x614")
    ap.add_argument("--class", dest="cls", default=None,
                    help="only report methods of this class")
    ap.add_argument("--bin", default=os.environ.get("UFBIN", DEFAULT_BIN))
    ap.add_argument("--db", default=os.environ.get("IL2CPPDB", DEFAULT_DB))
    a = ap.parse_args()
    off = int(a.offset, 0)

    raw = np.fromfile(a.bin, dtype=np.uint8)
    W = raw[: len(raw) // 4 * 4].view(np.uint32)
    rows = load_db(a.db)
    starts = [r[3] for r in rows]

    seen = {}
    for site in scan(W, off):
        i = bisect.bisect_right(starts, site) - 1
        if i < 0:
            continue
        cls, name, args, rva = rows[i]
        if a.cls and cls != a.cls:
            continue
        seen.setdefault(rva, (cls, name, args, site, 0))
        c, n, ar, s, cnt = seen[rva]
        seen[rva] = (c, n, ar, s, cnt + 1)

    for rva in sorted(seen):
        cls, name, args, site, cnt = seen[rva]
        print(f"{rva:#x}  {cls}.{name}({args[:60]})  sites={cnt} first={site:#x}")

if __name__ == "__main__":
    sys.exit(main())
