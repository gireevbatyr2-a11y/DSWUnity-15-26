#!/usr/bin/env python3
"""Index an Il2CppDumper dump.cs into SQLite for fast lookups.

Usage:
    python3 tools/il2cppdb/build.py /tmp/dump.cs tools/il2cppdb/dump.sqlite

The dump is a flat listing: one class/struct/enum per block, fields carrying
`// 0x<offset>` and methods preceded by `// RVA: 0x<rva> ...`. Nesting is only
used for compiler-generated children, so a depth stack is enough.
"""

import os
import re
import sqlite3
import sys

CLASS_RE = re.compile(
    r"^\s*(?:(?:public|internal|private|protected|sealed|abstract|static|readonly|ref|partial)\s+)*"
    r"(class|struct|interface|enum)\s+([\w.<>`]+)(?:\s*:\s*([^/]+?))?\s*(?://\s*TypeDefIndex:\s*(\d+))?\s*$"
)
FIELD_RE = re.compile(r"^\s*(.+?)\s+([\w<>\[\],.`]+)\s*;\s*//\s*0x([0-9A-Fa-f]+)\s*$")
RVA_RE = re.compile(
    r"^\s*//\s*RVA:\s*0x([0-9A-Fa-f]+)\s+Offset:\s*0x([0-9A-Fa-f]+)\s+VA:\s*0x([0-9A-Fa-f]+)(?:\s+Slot:\s*(\d+))?"
)
METHOD_RE = re.compile(r"^\s*(.+?)\s+([\w.<>`]+)\s*\((.*)\)\s*\{\s*\}\s*$")
IMAGE_RE = re.compile(r"^//\s*Image\s+(\d+):\s*(\S+)\s*-\s*(\d+)")


def main(dump_path: str, db_path: str) -> None:
    if os.path.exists(db_path):
        os.remove(db_path)
    db = sqlite3.connect(db_path)
    db.executescript(
        """
        CREATE TABLE images (idx INTEGER, name TEXT, type_start INTEGER);
        CREATE TABLE classes (id INTEGER PRIMARY KEY, kind TEXT, name TEXT,
                              namespace TEXT, base TEXT, type_index INTEGER);
        CREATE TABLE fields (class_id INTEGER, type TEXT, name TEXT, offset INTEGER);
        CREATE TABLE methods (class_id INTEGER, name TEXT, ret TEXT, args TEXT,
                              rva INTEGER, slot INTEGER);
        CREATE INDEX fields_offset ON fields(offset);
        CREATE INDEX methods_rva ON methods(rva);
        CREATE INDEX classes_name ON classes(name);
        """
    )

    stack = []          # (class_id, depth_at_entry)
    pending = None      # class decl waiting for its '{'
    namespace = ""
    depth = 0
    pending_rva = None
    class_rows = []
    field_rows = []
    method_rows = []
    image_rows = []
    next_id = 1

    with open(dump_path, "r", encoding="utf-8", errors="replace") as fh:
        for line in fh:
            m = IMAGE_RE.match(line)
            if m:
                image_rows.append((int(m.group(1)), m.group(2), int(m.group(3))))
                continue
            if line.startswith("// Namespace:"):
                namespace = line.split(":", 1)[1].strip()
                continue

            m = CLASS_RE.match(line)
            if m:
                pending = (m.group(1), m.group(2), m.group(3), m.group(4), namespace)
                continue

            if line.strip() == "{" and pending is not None:
                kind, name, base, tdi, ns = pending
                class_rows.append((next_id, kind, name, ns, (base or "").strip(),
                                   int(tdi) if tdi else None))
                stack.append((next_id, depth))
                next_id += 1
                pending = None
                depth += 1
                continue

            if line.strip().startswith("}"):
                depth -= 1
                while stack and stack[-1][1] == depth:
                    stack.pop()
                continue

            if not stack:
                continue
            current = stack[-1][0]

            m = RVA_RE.match(line)
            if m:
                pending_rva = (int(m.group(1), 16), int(m.group(4)) if m.group(4) else None)
                continue

            m = FIELD_RE.match(line)
            if m:
                field_rows.append((current, m.group(1).strip(), m.group(2), int(m.group(3), 16)))
                pending_rva = None
                continue

            m = METHOD_RE.match(line)
            if m and pending_rva:
                method_rows.append((current, m.group(2), m.group(1).strip(),
                                    m.group(3).strip(), pending_rva[0], pending_rva[1]))
                pending_rva = None
                continue

            if line.strip() and not line.strip().startswith("//"):
                pending_rva = None

    db.executemany("INSERT INTO images VALUES (?,?,?)", image_rows)
    db.executemany("INSERT INTO classes VALUES (?,?,?,?,?,?)", class_rows)
    db.executemany("INSERT INTO fields VALUES (?,?,?,?)", field_rows)
    db.executemany("INSERT INTO methods VALUES (?,?,?,?,?,?)", method_rows)
    db.commit()
    print(f"classes={len(class_rows)} fields={len(field_rows)} methods={len(method_rows)}")


if __name__ == "__main__":
    main(sys.argv[1] if len(sys.argv) > 1 else "/tmp/dump.cs",
         sys.argv[2] if len(sys.argv) > 2 else "tools/il2cppdb/dump.sqlite")
