#!/usr/bin/env python3
"""Extract thread->ctid and mutex_lck_mtx_data from thread_self_trap per build.

Requires `ipsw` (blacktop) on PATH and kernelcaches laid out as
  <workdir>/<build>__<device>/kernelcache.release*
(e.g. from `ipsw download ipsw --kernel`).

Method: thread_self_trap does `mrs xN, tpidr_el1` (=current_thread), then
`ldr wK, [xN, #ctid]` is thread->ctid. The mutex heuristic here is unreliable
(false-matches a 0x300 `add` on 16.4+/17.x) — treat ctid as the solid value.

CRITICAL: `ipsw macho disass` on the FILESET needs `--fileset-entry
com.apple.kernel` or the vaddr resolves to garbage.
"""
import subprocess, re, glob, sys, argparse

def addr_of(sym, name):
    for ln in sym.splitlines():
        p = ln.split()
        if len(p) == 2 and p[1] == name:
            return p[0]
    return None

def main():
    ap = argparse.ArgumentParser()
    ap.add_argument("--workdir", default="/tmp/kc")
    ap.add_argument("--builds", nargs="*", default=None)
    a = ap.parse_args()
    builds = a.builds or [p.split("__")[0] for p in glob.glob(f"{a.workdir}/*__*")]
    for b in sorted(builds):
        kd = glob.glob(f"{a.workdir}/{b}__*")
        if not kd:
            print(f"{b:8} NO KC"); continue
        kc = glob.glob(kd[0] + "/kernelcache.release*")[0]
        sym = subprocess.run(["ipsw", "kernel", "sym", kc],
                             capture_output=True, text=True).stdout
        addr = addr_of(sym, "thread_self_trap")
        if not addr:
            print(f"{b:8} no trap"); continue
        d = subprocess.run(["ipsw", "macho", "disass", kc,
                            "--fileset-entry", "com.apple.kernel",
                            "--vaddr", addr, "-c", "400"],
                           capture_output=True, text=True).stdout
        lines = d.splitlines()
        ctid = mutex = None
        for i, line in enumerate(lines):
            m = re.search(r"mrs\s+(x\d+),\s*tpidr_el1", line)
            if not m:
                continue
            reg = m.group(1)
            for j in range(i + 1, min(i + 10, len(lines))):
                L = lines[j]
                if "tpidr_el1" in L:
                    break
                mc = re.search(rf"ldr\s+w\d+,\s*\[{reg}, #(0x[0-9a-f]+)\]", L)
                if mc and ctid is None:
                    ctid = mc.group(1)
                mm = re.search(rf"add\s+x\d+,\s*{reg}, #(0x[0-9a-f]+)", L)
                if mm and mutex is None:
                    mutex = mm.group(1)
        print(f"{b:8} ctid={ctid} mutex={mutex}")

if __name__ == "__main__":
    main()
