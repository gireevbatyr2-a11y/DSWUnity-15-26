#!/usr/bin/env python3
"""Extract field/offset maps from an il2cpp dump.cs into markdown.

Usage: extract.py dump.cs ClassName [ClassName...]
"""
import re
import sys

FIELD_RE = re.compile(
    r"^\s+(?:public|private|protected|internal|readonly|static|const|virtual|\s)*"
    r"(?P<type>[\w\.<>,\[\]\*]+)\s+(?P<name>[\w\.<>=\+]+);\s*//\s*(?P<off>0x[0-9A-Fa-f]+)"
)
RVA_RE = re.compile(r"//\s*RVA:\s*(?P<rva>0x[0-9A-Fa-f]+)")


def find_class(lines, name):
    pat = re.compile(
        r"^(?:public|internal|private|protected)?\s*(?:sealed |abstract |partial )*class "
        + re.escape(name) + r"[ :]")
    for i, line in enumerate(lines):
        if pat.match(line):
            return i
    return -1


def extract(lines, name):
    start = find_class(lines, name)
    if start < 0:
        return None
    fields, methods = [], []
    i = start + 1
    while i < len(lines) and not lines[i].startswith("}"):
        m = FIELD_RE.match(lines[i])
        if m:
            decl = lines[i].split("//")[0]
            if "static" in decl or "const " in decl:
                i += 1
                continue
            fields.append((m.group("off"), m.group("type"), m.group("name")))
        else:
            mm = RVA_RE.search(lines[i])
            if mm and i + 1 < len(lines):
                sig = lines[i + 1].strip()
                if sig.endswith("{}"):
                    methods.append((mm.group("rva"), sig[:-2].strip()))
        i += 1
    return fields, methods


def main():
    dump, names = sys.argv[1], sys.argv[2:]
    with open(dump, encoding="utf-8", errors="replace") as fh:
        lines = fh.read().splitlines()
    for name in names:
        print(f"## {name}\n")
        res = extract(lines, name)
        if not res:
            print("_not found_\n")
            continue
        fields, methods = res
        if fields:
            print("| offset | type | field |")
            print("|---|---|---|")
            for off, typ, fname in sorted(fields, key=lambda x: int(x[0], 16)):
                print(f"| `{off}` | `{typ}` | {fname} |")
            print()
        if methods:
            print("| RVA | method |")
            print("|---|---|")
            for rva, sig in methods:
                print(f"| `{rva}` | `{sig}` |")
            print()


if __name__ == "__main__":
    main()
