#!/usr/bin/env python3
"""Build a (device, build) offset-verification matrix for Dopamine-supported iOS.

Dopamine (opa334) supports iOS 15.0-16.6.1 on A12+ (arm64e) and some arm64
devices. The SB remote-call channel (fix83) needs per-build thread offsets, so
we must know which builds share an xnu layout.

This script:
  1. queries api.ipsw.me for the device's 15.x/16.x builds (<= 16.6.1),
  2. downloads JUST the kernelcache per build (`ipsw download ipsw --kernel`,
     ~130 MB, not the 6.8 GB IPSW),
  3. records the xnu version + key anchor symbols,
  4. emits reports/matrix_<device>.json + a grouped table.

Heavy (a few GB total); run on a roomy machine. `ipsw` must be on PATH
(blacktop/ipsw). Usage:
  matrix.py --device iPhone13,2 [--max-builds N] [--workdir DIR]
"""
import argparse, json, subprocess, sys, urllib.request
from pathlib import Path

DOPAMINE_MAX = (17, 3, 1)  # Dopamine 3.0.13: iOS 15.0-17.3.1 (arm64e)
ANCHORS = [
    "_proc_find", "_procbyname", "_allproc", "_kalloc_type_view",
    "_ip_init", "_in_pcbdetach", "_soclose", "_lck_mtx_lock",
    "_ipc_port_release_send", "_ipc_entry_lookup", "_sandbox_check",
    "_ucred", "_vm_map_switch", "thread_selfid", "task_threads",
]


def vkey(v):
    return tuple(int(x) for x in v.split("."))


def api(device):
    return json.load(urllib.request.urlopen(
        f"https://api.ipsw.me/v4/device/{device}", timeout=30))


def run(cmd, **kw):
    return subprocess.run(cmd, capture_output=True, text=True, **kw)


def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--device", required=True)
    ap.add_argument("--workdir", default="./kcverify-work")
    ap.add_argument("--max-builds", type=int, default=0, help="0 = all")
    ap.add_argument("--skip-download", action="store_true")
    args = ap.parse_args()

    work = Path(args.workdir)
    work.mkdir(parents=True, exist_ok=True)
    reports = Path("reports")
    reports.mkdir(exist_ok=True)

    fw = [f for f in api(args.device)["firmwares"]
          if (f["version"].startswith("15.") or f["version"].startswith("16.")
              or f["version"].startswith("17."))
          and vkey(f["version"]) <= DOPAMINE_MAX]
    fw.sort(key=lambda f: vkey(f["version"]))
    if args.max_builds:
        fw = fw[: args.max_builds]

    rows = []
    for f in fw:
        ver, build = f["version"], f["buildid"]
        kcdir = work / f"{build}__{args.device}"
        kc = next(iter(kcdir.glob("kernelcache.release*")), None) if kcdir.exists() else None
        if kc is None and not args.skip_download:
            run(["ipsw", "download", "ipsw", "--device", args.device,
                 "--build", build, "--kernel", "--confirm", "--output", str(work)])
            kc = next(iter(kcdir.glob("kernelcache.release*")), None)
        row = {"version": ver, "build": build, "kernelcache": str(kc) if kc else None}
        if kc and kc.exists():
            kv = run(["ipsw", "kernel", "version", str(kc)]).stdout.strip().splitlines()
            row["xnu"] = kv[0] if kv else ""
            sym = run(["ipsw", "kernel", "sym", str(kc)]).stdout
            row["anchors"] = {a: (a in sym) for a in ANCHORS}
            row["n_syms"] = len(sym.splitlines())
        rows.append(row)
        print(f"{ver:8} {build:12} {row.get('xnu','')[:70]}")

    (reports / f"matrix_{args.device}.json").write_text(json.dumps(rows, indent=2))
    # group by xnu build token (e.g. xnu-8796)
    groups = {}
    for r in rows:
        tok = ""
        x = r.get("xnu", "")
        if "xnu-" in x:
            tok = x.split("xnu-")[1].split("~")[0].split(".")[0]
        groups.setdefault(f"xnu-{tok}" if tok else "?", []).append(f"{r['version']}({r['build']})")
    print("\n=== xnu groups (share a struct layout) ===")
    for g, items in groups.items():
        print(f"{g}: {', '.join(items)}")
    print(f"\nmatrix -> {reports / f'matrix_{args.device}.json'}")


if __name__ == "__main__":
    main()
