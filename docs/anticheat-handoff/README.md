# anticheat-handoff — snapshot of the RE/anticheat lane (2026-12-10)

Snapshot of the reverse-engineering / write-path lane, collected for the agent
working on `fix/panic-20261209-resetcounter`. Everything here already existed
in the repo or the analysis workspaces; this directory is a consolidated
handoff copy, not new work. Durable single sources of truth stay where they
are: `AGENTS.md` (root), `HISTORY.md`, `docs/BUGJOURNAL.md`.

## Contents

- `ANTIDETECT.md` — copy of `docs/ANTIDETECT.md` (write-path detection
  analysis: the three observers of writes, Tss slot mechanics, write policy).
  The branch-local original lives in the other lane's `docs/`.
- `anticheat_report.md` — full OB55 `UnityFramework` reverse-engineering
  report: ffantihack / Tss / DataDomeSDK / EMULATORCHECK / AppsFlyer /
  DCAppAttestService surface, method cross-references, string literals,
  binary-string findings.
- `IOS_DETECTION.md` — the detection-argument table CORRECTED against real
  xnu headers (see BUG-057: the original table drove wrong engineering).
- `snippets/WriteSilentDir_stealth.mm` — stealth write snippet (fire-window
  only, restore on decay).
- `tools/mine_anticheat.py` — the binary scanner that produced the report
  (section/string-literal/callsite mining over UnityFramework).

## Binary + dump provenance

- `Projects/FreeFire-OB55-Dump/` — dump.cs (79 MB), il2cpp.h (126 MB),
  script.json (401,615 methods), stringliteral.json, DummyDll/.
- Source: `FreeFire.zip` (FreeFire.app 1.132.1 — note: TrollFools mod with
  CydiaSubstrate + `RESET GUEST FFTH.dylib`, NOT a clean-client reference),
  dumped with `dumper.zip` (ob55-dumper, net8.0; build via
  `dotnet build Il2CppDumper/Il2CppDumper.csproj -c Release`).

## Standing rules carried over (do not regress these)

1. **fix23u — extmod is dead, keep it dead.** `vm_extmod_statistics` has
   exactly six counters (task_for_pid ×2, thread_creation ×2,
   thread_set_state ×2 — xnu-8019 `osfmk/kern/extmod_statistics.c`). The
   kernel-rw transport never touches them; `TASK_EXTMOD_INFO` zeroing was
   deleted and must never return (monotonic counters that decrease are
   themselves tamper evidence).
2. **Clean-client control protocol (BUG-057).** Any detection test must run
   on a fresh App Store install + fresh guest account on a device that never
   had the TrollFools mod, ESP-only first. The uploaded FreeFire.app is a mod.
3. **Divergence-at-rest rule (fix24).** Writers only act inside the fire
   window and restore captured values on decay; no idle writes.
4. **offsets.m hygiene.** One `;`-terminated assignment per line; after any
   band edit grep-verify every `off_* =` in the touched band (fix14 lesson).
5. **Every new kernel-VA/offset claim is verified against a real kernelcache
   via `tools/kcverify/` before it ships.**

## Where the chronicle lives

- `AGENTS.md` — root index + hard rules + dated anticheat notes.
- `HISTORY.md` — per-fix chronicle + release table with LC_UUIDs.
- `docs/BUGJOURNAL.md` — every failure, append-only.
- `docs/RESOURCES.md` — donor/link registry.
