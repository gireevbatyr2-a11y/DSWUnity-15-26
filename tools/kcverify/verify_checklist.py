#!/usr/bin/env python3
"""Emit a verification-report skeleton for a symbolicated kernelcache.

Reads the checklist tables and greps the symbol text for the anchor symbols
we rely on; the per-field KC values still need human/IDA confirmation, but
the report shows which anchors resolved.
"""
import argparse, json, re, sys
from pathlib import Path

ANCHORS = [
    "_proc_find", "_procbyname", "_allproc", "_kalloc_type_view",
    "_ip_init", "_in_pcbdetach", "_soclose", "_free_stub",
    "_lck_mtx_lock", "_zfree", "_zone_gc", "_ipc_port_release_send",
    "_ipc_entry_lookup", "_task_self_trap", "_sandbox_check",
    "_sbx_extension", "_ucred", "_vm_map_switch",
]

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--kc", required=True)
    ap.add_argument("--sym", required=True)
    ap.add_argument("--device", required=True)
    ap.add_argument("--build", required=True)
    ap.add_argument("--out", required=True)
    args = ap.parse_args()

    sym = Path(args.sym).read_text(errors="ignore") if Path(args.sym).exists() else ""
    kc = Path(args.kc)
    report = {
        "device": args.device,
        "build": args.build,
        "kernelcache": str(kc),
        "size_bytes": kc.stat().st_size if kc.exists() else None,
        "anchors": {a: (a in sym) for a in ANCHORS},
        "fields": {},
        "note": "fill fields from disassembly + xnu-source computation; "
                "mark 'verified' rows in offsets_checklist.md",
    }
    for m in re.finditer(r"0x[0-9a-fA-F]{9,16}", sym[:200000]):
        pass  # symbol table dump is too coarse for field values on purpose
    Path(args.out).write_text(json.dumps(report, indent=2))
    print(json.dumps(report["anchors"], indent=0))
    print(f"report -> {args.out}")

if __name__ == "__main__":
    main()
