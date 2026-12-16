#!/usr/bin/env python3
"""List every bl/b site that targets an address, with its owning method."""
import bisect
import sqlite3
import sys

import ufre


def main():
    target = int(sys.argv[1], 0)
    db = sqlite3.connect("/tmp/dump.sqlite")
    rows = db.execute(
        "select c.name,m.name,m.rva from methods m join classes c on c.id=m.class_id "
        "where m.rva>0 order by m.rva").fetchall()
    starts = [r[2] for r in rows]

    sites = ufre.bl_callers(target)
    print(f"{len(sites)} call sites -> {target:#x}")
    for s in sites:
        i = bisect.bisect_right(starts, int(s)) - 1
        owner = rows[i] if i >= 0 else ("?", "?", 0)
        print(f"  {int(s):#x}  {owner[0]}.{owner[1]}")


if __name__ == "__main__":
    main()
