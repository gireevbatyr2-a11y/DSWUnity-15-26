# HANDOFF (FULL) — universal thread offsets for the SB remote-call channel

Written 2026-12-11 for the next agent. Everything below is what THIS session did,
what it extracted, and exactly how to finish. Branch: `fix/panic-20261209-resetcounter`.

## GOAL
Make the fix83 SpringBoard remote-call channel (the overlay) work on ALL devices
Dopamine 3.0.13 supports: iOS 15.0–17.3.1 (arm64e), 15.0–18.7.1 (A12/A13),
15.0–18.7.1 (arm64). Today the channel is proven only on 16.6/20G75 (A14).
The channel hijacks a SpringBoard thread, so it needs correct per-build
`struct thread` / `struct task` offsets. Wrong offsets must abort safely
(fix17 / BUG-068), never respring.

## KEY RESULTS (verified this session)
### ctid per xnu group (raw disassembly, reliable)
`thread_self_trap` -> `mrs xN, tpidr_el1` (=current_thread) -> first
`ldr wK, [xN, #ctid]`:

| xnu group | iOS | thread->ctid |
|---|---|---|
| xnu-8019 | 15.0–15.3.1 | (different trap shape; not auto-caught) |
| xnu-8020 | 15.4–15.6.1 | (different trap shape) |
| xnu-8792 | 16.0–16.3.1 | 0x420 |
| xnu-8796 | 16.4–16.6.1 | 0x418 |
| xnu-10002 | 17.0–17.3.1 | 0x418 (17.0) / 0x428 (17.3.1) |

### mutex
`thread->mutex_lck_mtx_data` = 0x3a0 on 16.0 AND 16.6 (manual raw disass).

### STRUCT-SHIFT INSIGHT (important)
mutex is 0x3a0 on both 16.0 and 16.6, but ctid moves 0x420 -> 0x418. So the shift
is LOCALIZED between mutex(0x3a0) and ctid. => every field BEFORE mutex
(t_tro, ast, machine.kstackptr, machine.upcb, machine.contextdata, guard,
mach_exc, jop, rop) is the SAME across 16.x and equals the KC-verified 20G75
profile. The offsets.m band defaults for those (e.g. ast 0x38c) are DONOR ERRORS.

### 20G75 (xnu-8796, A14) KC-verified profile (reference; offsets.m fix16 block)
ctid 0x418, ast 0x340, mutex_lck_mtx_data 0x3a0, task_threads_next 0x360,
t_tro 0x370, machine_kstackptr 0xf0, jop 0x160, rop 0x158, guard_exc_info_code 0x318,
machine_contextdata 0xa8.

### Offsets the chain actually consumes (kexploit_opa334.m kexploit_log_offset_profile)
t_tro, ro_tro_proc, ro_tro_task, ctid, machine_kstackptr, task_threads_next,
machine_upcb, machine_contextdata, mutex_lck_mtx_data, ast, guard_exc_info_code,
mach_exc_info_code.

## TOOLS + ENV (installed this session, under /tmp)
- `ipsw` (blacktop v3.1.761). `download ipsw --kernel` gets JUST the kernelcache
  (~130 MB, not the 6.8 GB IPSW). `kernel sym`, `kernel extract`, `macho disass`.
- **`ipsw macho disass` on the FILESET needs `--fileset-entry com.apple.kernel`**
  or the vaddr resolves to garbage (this bug cost hours — remember it).
- Ghidra 12.2 at `/tmp/ghidra_12.2_PUBLIC`. **Needs JDK 25**
  (`/usr/lib/jvm/java-25-openjdk-amd64`), NOT 21 (21 hangs "JDK 25+ not found").
  Headless full analysis of a kernelcache works (~8 min, 127 MB project) but the
  DECOMPILER returns null for the `thread_self_trap` thunk — decompile other
  functions instead.
- Kernelcaches for all iPhone13,2 builds in `/tmp/kc/<build>__iPhone13,2/`.
  Extracted kernel: `/tmp/kext/com.apple.kernel` (16.0), `/tmp/kext20G75/...` (16.6).
- Ghidra project `/tmp/gh16` (16.0 analyzed). Decompiler script:
  `/tmp/ghidra_12.2_PUBLIC/Ghidra/Features/Base/ghidra_scripts/Dec.java`.

## MATRIX (tools/kcverify/matrix.py, reports/matrix_iPhone13,2.json)
iPhone13,2 (A14) 15.0–17.3.1 = 29 builds -> 5 xnu groups:
xnu-8019 (15.0–15.3.1), xnu-8020 (15.4–15.6.1), xnu-8792 (16.0–16.3.1),
xnu-8796 (16.4–16.6.1), xnu-10002 (17.0–17.3.1). Layout identical WITHIN a group.

## EXTRACTOR (tools/kcverify/extract_ctid.py)
Auto-extracts ctid+mutex from `thread_self_trap` per build. ctid is solid; mutex
false-matches a 0x300 `add` on 16.4+/17.x. Run: `ipsw` on PATH, kernelcaches in
`/tmp/kc`. Good for ctid; mutex/others need manual confirmation.

## HOW TO FINISH (the remaining RE)
1. For each xnu group, for each of {ast, t_tro, kstackptr, guard, contextdata, jop,
   rop, task_threads_next}: find the accessor function (ast_check,
   thread_get_turnstile, thread_bootstrap, task_threads, exception path) and read
   the `[xN,#off]` offset.
   - Fast path: `ipsw macho disass <kc> --fileset-entry com.apple.kernel
     --vaddr <fn> -c N` then read `[reg,#off]` where reg = tpidr_el1 (or thread arg).
   - Ghidra path: import+analyze (JDK25), decompile the accessor (NOT thread_self_trap).
2. For 16.x: the 20G75 profile values are almost certainly correct for all 16.x
   (they are before mutex). Verify one field (e.g. ast) on 16.0 vs 16.6 to confirm.
3. For 15.x and 17.x: layouts differ; extract per group.
4. Add `sysctl`-gated per-group profiles in `Cofi/kexploit/offsets.m` (fix16
   pattern), one block per (xnu group x SoC generation). NEVER widen a band by OS
   version alone.
5. Verify on device: log `SpringBoard channel open|unavailable` + overlay visible.

## OTHER FIXES SHIPPED THIS SESSION
- fix84 silent-aim CPU budget: Worker fire window 64 rounds/no-sleep -> 6 rounds
  + 8 ms (2+20 ms throttled); sync burst 32:4 -> 3:1. Fixes "проседания"/watchdog.
  IPA `releases/BlackSword-2026-12-11-fix84-silent-cpu-budget-macos-arm64e.ipa`
  (arm64 BCEDACB2 / arm64e 8B1A9663). BUG-065.

## FULL JOURNAL
See docs/BUGJOURNAL.md BUG-065..069 (fix84, SB coverage analysis, matrix, ctid per
group, fileset-entry fix). All append-only.

## STATUS BY VERSION RANGE (read this first)
### iOS 17.0 – 26.0.1 — ALREADY DONE (nothing to do here)
`offsets.m` 17.0+ band (`SYSTEM_VERSION_GREATER_THAN_OR_EQUAL_TO(@"17.0")`) is the
ORIGINAL **device-proven Cofi thread table**. It already carries every field the
SB channel needs, e.g.: `off_thread_t_tro=0x358`, `off_thread_ctid=0x408`,
`off_thread_mutex_lck_mtx_data=0x388`, `off_thread_machine_kstackptr=0xe8`,
`off_thread_guard_exc_info_code=0x308`, `off_thread_ast=0x37c`,
`off_thread_machine_contextdata=0xa8`, `off_thread_task_threads_next=0x58`,
`off_thread_ro_tro_proc=0x10`, `off_thread_ro_tro_task=0x20` (values shown are the
A12 column; the table has per-SoC columns A12/A13+/A15+/A17/M4/A10). The fix83 SB
channel uses exactly these globals, so on 17.0+ it is already fully wired.

### iOS <17.0 (15.0–16.7.x) — TO DO (the actual task)
The 15.x and 16.x bands are **donor-sourced, NOT device-proven per build**. The SB
channel needs the SAME thing that 17.0+ already has: a complete, verified thread
offset set per (xnu group x SoC). Today only 16.6/20G75/A14 is KC-verified (fix16
profile); everything else in the <17.0 bands is a donor guess.

**Do for <17.0 exactly what was done for 17.0+ / for the 20G75 profile:**
1. For each xnu group {xnu-8019, xnu-8020, xnu-8792, xnu-8796} x SoC {A12, A13/A14,
   A15}, extract the thread offsets (`ctid, t_tro, machine_kstackptr, ast, mutex,
   guard, contextdata, jop, rop, task_threads_next`) — ctid is already done (see
   the table above); the rest via `ipsw macho disass --fileset-entry com.apple.kernel`
   on the accessor functions, or Ghidra (JDK25).
2. Add a `sysctl`-gated profile block per (xnu group x SoC) in `offsets.m` — the
   fix16 pattern (the 20G75 block) is the template: gate on `kern.osversion` +
   `hw.machine`, apply LAST so it overrides the band default.
3. Keep 17.0+ band untouched (it is already correct).
4. Verify on device: log `SpringBoard channel open|unavailable` + overlay visible;
   a wrong offset must abort safely (fix17/BUG-068), never respring.

Net: **17.0+ = done; the entire remaining work is the <17.0 per-group thread
tables, built the same way the 17.0+ Cofi tables / the 20G75 profile were built.**
