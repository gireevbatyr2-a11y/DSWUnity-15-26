# HANDOFF — per-version thread offsets for the SB remote-call channel (2026-12-11)

Goal: make the fix83 SpringBoard remote-call channel (overlay) work on **all
Dopamine 3.0.13 devices/versions** — iOS 15.0–17.3.1 (arm64e), 15.0–18.7.1
(A12/A13), 15.0–18.7.1 (arm64) — not just the proven 16.6/20G75 A14.

## What is DONE and pushed (this branch)

1. **`tools/kcverify/matrix.py`** — downloads JUST the kernelcache per build
   (`ipsw download ipsw --kernel`, ~130 MB, not the 6.8 GB IPSW), symbolicates,
   groups by xnu. Output: `reports/matrix_<device>.json`.
2. **`reports/matrix_iPhone13,2.json`** — all iPhone13,2 (A14) builds 15.0–17.3.1.
   They collapse to **5 xnu groups** (struct layout identical within a group):

   | xnu | iOS versions |
   |---|---|
   | xnu-8019 | 15.0–15.3.1 |
   | xnu-8020 | 15.4–15.6.1 |
   | xnu-8792 | 16.0–16.3.1 |
   | xnu-8796 | 16.4–16.6.1 |
   | xnu-10002 | 17.0–17.3.1 |

   => the SB channel needs **5 profiles per SoC generation** (×{A12,A13/A14,A15,…}),
   NOT one per build. `offsets.m` currently has only TWO coarse bands (15.x, 16.x);
   each spans TWO xnu groups, so a value right for 15.6 can be wrong for 15.0.

## What WORKS for tooling

- `ipsw` (blacktop) installed at /tmp/ipsw: `download ipsw --kernel`,
  `kernel sym`, `kernel extract <kc> com.apple.kernel -o <dir>`, `macho disass`.
- **Ghidra 12.2 headless WORKS but needs JDK 25+** (JDK 21 makes it hang with
  "JDK 25+ could not be found"). Install openjdk-25, set JAVA_HOME, then:
  `analyzeHeadless <proj> <name> -import /tmp/kext/com.apple.kernel -noanalysis`
  → import succeeds (Mach-O loader, AARCH64 AppleSilicon).
- Extract the kernel first: `ipsw kernel extract <kc> com.apple.kernel -o /tmp/kext`
  gives a 10.8 MB standalone Mach-O (fast Ghidra import vs the whole fileset).

## The BLOCKER (why offsets are not extracted yet)

The kernelcache is stripped and the thread/task accessors are **PAC
trampolines** (`braa x2, x16` / `blraa x8, x17`) that branch to real bodies not
statically reachable (pointer lives in `__DATA.__common`, filled at boot).
`thread_selfid`, `bsdthread_create`, `thread_self_trap` are all stubs or call
`_current_task`; they do not expose `thread->ctid` directly. So the offsets must
be read in a disassembler by **following the PAC stub to the real function**, or
by matching against the xnu source struct layout.

## Recipe for the next agent (per xnu group × SoC)

1. `ipsw kernel extract <kc> com.apple.kernel -o out/` for one representative
   build of the group (e.g. 19A346, 19E258, 20A362, 20E252, 21A329).
2. Ghidra (JDK 25) import + full analysis (`-import` without `-noanalysis`).
3. Resolve the PAC stubs (Ghidra: follow `braa`/`blraa` target; or the
   `__DATA.__common` slot). In the real function read the field offsets:
   `thread->{ctid, ast, mutex_lck_mtx_data, kstackptr, t_tro, jop_pid, rop_pid,
   guard_exc_info_code, contextdata}` and `task->threads`.
4. Compare against `Cofi/kexploit/offsets.m` bands; add a `sysctl`-gated
   per-group profile (fix16 pattern) for each (xnu group × SoC) that differs.
5. Verify on device: log line `SpringBoard channel open|unavailable` + overlay
   present. A wrong offset must abort safely (fix17/BUG-068), not respring.

## Offsets currently in offsets.m (for comparison)

- 16.6/20G75 (xnu-8796, A14) KC-verified profile: ctid 0x418, ast 0x340,
  mutex_lck_mtx_data 0x3a0, task_threads_next 0x360, t_tro 0x370, kstackptr 0xf0,
  jop 0x160, rop 0x158, guard 0x318, contextdata 0xa8. This is the ONLY
  KC-verified set; the band defaults for the other groups are donor-sourced.
