# tools/kcrev — kernelcache reverse pipeline

Everything here works offline from Apple's own kernelcaches. No device needed.

## Fetch a kernelcache (range request, ~55 MB, not the full IPSW)

    ipsw download ipsw --device iPhone13,2 --build 20G75 --kernel -y -o kc/

Works for any (device, build) pair ipsw.me knows. The file is an MH_FILESET
Mach-O; `com.apple.kernel` is the main fileset entry.

## Named addresses

`ipsw kernel syscall <kc>` and `ipsw kernel mig <kc>` print **names with
addresses** (e.g. `proc_info @ 0xfffffff008251cec`). The KPI `__symbolsets`
plist (`ipsw kernel symbolsets`) carries names only — it has no addresses, so
use the syscall/MIG tables as anchors, not the symbol sets.

## Disassembly

    ipsw macho disass --fileset-entry com.apple.kernel --vaddr <addr> --count 400 <kc>

The first run builds `<kc>.a2s` (symbol cache) — that takes a minute, later runs
are instant.

## Pattern scan

`macho_scan.py` reads `__TEXT_EXEC.__text` and looks for instruction shapes
whose immediates *are* the struct offsets:

    ldr x8,[x0,#A]; ldr x0,[x8,#B]; ret      # proc_task → p_proc_ro, pr_task

`scan_add_imm()` finds `add x?, x?, #imm` sites for a candidate offset. Raw
immediate counts are noisy (0x568 occurs ~200× as a generic add), so an offset
is only trusted when the *function* shape around it matches a known anchor.

## Status

- 16.6 / 20G75 (T8101) kernelcache: downloaded, parsed, `proc_info` located via
  the syscall table, disassembly working.
- The `proc_task` shape is not a plain 2-load leaf on 16.6 — the null check
  and/or register choice differs, so the anchor needs the next iteration.
- Target list: every build in the 15.0–26.0.1 range for the devices we claim.

## First verified result — 16.6 / 20G75 (xnu-8796.142.1)

`ipsw kernel syscall` gives `proc_info @ 0xfffffff008251cec`. Inside it, the
pid-list loop is:

    0xfffffff00825229c: ldr  x26, [x26]        ; proc->p_list.le_next == 0x0
    0xfffffff008252288: ldr  w8, [x26, #0x60]  ; proc->p_pid       == 0x60
    0xfffffff00825228c: str  w8, [x23], #0x4

Both match `offsets.m`'s 16.x band (`off_proc_p_list_le_next = 0x0`,
`off_proc_p_pid = 0x60`). This is the first table entry proven from the binary
itself rather than from a donor table.

## Dopamine as a donor

`opa334/dopamine` ships `Application/Dopamine/Exploits/DarkSword/DarkSword.m`
(the same exploit, wired in by Lars Fröder). After r/w it does **not** carry a
consumer-side offset table: it plugs into libjailbreak primitives, which use
libkfd's `dynamic_info` (a fixed field list) and libkpf (on-device kernelcache
parsing). Field list worth mirroring:

    proc__p_list__le_prev/le_next, proc__task, proc__p_pid,
    proc__p_fd__fd_ofiles, proc__object_size, task__map,
    vm_map__hdr_links_*, vm_map__hdr_nentries, vm_map__pmap,
    thread__thread_id, kernelcache__allproc, device__T1SZ_BOOT

Dopamine is unsandboxed, so it never touches MAC labels — the sandbox escape in
this project has no counterpart there.
