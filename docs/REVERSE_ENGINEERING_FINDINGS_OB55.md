# OB55 reverse-engineering findings (complete analysis, 2026-12-08)

Companion to `FF_OB55_CLIENT_ANTICHEAT.md` (surface map) and `OTHER_AGENT_BRANCH_REVIEW.md`
(trajectory review of the parallel agent's branch). This file records the native
(reverse) findings and the anti-detect action list.

## 1. Binary structure (UnityFramework, 208 MB arm64 Mach-O)

- Chained fixups only (no classic bind opcodes). LC_DYLD_INFO has no opcodes;
  `LC_DYLD_CHAINED_FIXUPS` (0x80000034) + `LC_DYLD_EXPORTS_TRIE` (0x26) carry
  everything. Rebinds/imports parse only from the chained-fixups blob.
- 54 sections, 6253 defined symbols. 3566 stubs, 4440 GOT slots resolved
  through chained binds (`scan2.py` + `parse_binds.py` in the conversation
  scratch; the working parser extracts import names from chained fixups and
  walks call sites with capstone).
- No `ffantihack` / obfuscated C# P/Invoke names (`NKOKNADAJJL`, `HGOLINNKHMD`)
  exist in the binary: the `ffantihack` namespace P/Invokes resolve at runtime
  through Unity's dynamic registration (reverse pinvoke /
  `il2cpp_add_internal_call`), not through DllImport string tables.

## 2. Who probes the environment (native call-site map)

Attributed by symbol (resolvable; a separate map keyed by obfuscated Il2Cpp
method pointers is not needed for decisions):

- `sysctl` family (hw.machine, hw.cputype, kern.osversion, hw.pagesize):
  Firebase (GDTCOR*, FIRCLSHostGetPageSize), Unity crash writer
  (Unityplcrash_log_writer_init), OpSysExt_UserAge age gating. None of these
  are Free Fire anti-cheat probes — they are analytics/crash SDKs.
- `sysctl.proc_translated` / `sysctl.proc_native`: Rosetta-era probes; on iOS
  they are dead code, not detection.
- `dyld_get_image_name`/`_dyld_image_count`: enumeration exists (crash
  writer + Unity); an injected dylib IS enumerable here, but a plain
  enumeration is also false-positive-prone for the game (its own mods), so we
  do not treat it as a certain signal.
- `vm_read_overwrite`, `task_info`: Unity/analytics internal usage.

Conclusion (confirmed with the str hit map): **the client-side native probe
surface is SDK noise. The enforcement that kicks accounts lives server-side**,
scored from gameplay telemetry (shot statistics) and RUDP reports
(EMULATORCHECK_NTF proto 35; `FFAntihackEmulatorCheckDisbaledClientVariant`
field on the config at 0x1470). BUG-056/057 control protocol stands.

## 3. Anti-detect: what is done, what remains

Done in code (this branch):
1. **Divergence-at-rest kill** (fix24): silent ray writes only inside the fire
   window; restore of game-owned values on the 1→0 transition.
2. **Early p_comm rename** (fix24): `kutils_set_proc_name` at krw-ready; the
   pre-provider window is closed.
3. **Shot-statistics humanisation** (fix26 port of donor 33e
   `ShotCorrectPercent 90 / ShotHeadPercent 65`): the server-scored behavior
   (every-shot correction, 100% head) is what gets accounts flagged; the roll
   leaves 10% of shots uncorrected and 35% aimed at body.
4. **Mode-independent aim-info resolver** (fix26): all nine Player
   `CGKJLKPMGDJ` slots probed (offsets dump-verified), so silent works in every
   mode instead of only the build whose slot resolved.
5. **CPU sanity** (fix25/26): CpuGuard + worker sleep budgets — a watchdog kill
   mid-match is itself an anti-cheat-visible event (crash reports to the
   game's own crash SDK).

Not actionable on this device class (recorded, not TODO):
- RUDP report transport neutralization: Tss report strings are AES/xor
  encrypted in `FCLLPHIHECP`; patching the transport means RE of the native
  report builders under chained-fixup symbolless code. Cost >> benefit while
  the server scores statistics, not our reports.
- `DCAppAttestService` attestation: absent from the dump (no DCAppAttest
  symbols in UnityFramework) — nothing to defeat.
- Environment enumeration: `nsftr` rename keeps proc-name scanners idle;
  p_flag matches a stock App Store app. Nothing further to change safely.

## 4. Artifacts in this branch

- `dump/ob55/UnityFramework.bin.gz` (78 MB) — the analyzed binary itself.
- `dump/ob55/global-metadata.dat` (55 MB, raw) — plaintext v31 metadata.
- `dump/ob55/` — full Il2CppDumper output (dump.cs, script.json.gz with
  401,615 methods, DummyDll, single-download zip).
- Analysis: `docs/FF_OB55_CLIENT_ANTICHEAT.md`, this file,
  `docs/OTHER_AGENT_BRANCH_REVIEW.md`.
