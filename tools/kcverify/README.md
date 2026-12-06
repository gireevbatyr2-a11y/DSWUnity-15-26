# tools/kcverify — kernelcache-driven offsets verification

Goal: make offsets.m **universally** correct for iOS 15–26 across device
generations by verifying every runtime-read offset against the actual
kernelcache of each (device, build) pair instead of trusting donor tables.

## Pipeline

1. **acquire** — `kcverify.sh --device iPhone13,2 --version 16.6 --build 20G75`
   pulls the IPSW (Apple CDN via `blacktop/ipsw`, AppleDB-corrected) and
   extracts the kernelcache. Expect **6–8 GB** per firmware and several
   minutes; run on a roomy machine, not on a constrained sandbox.
2. **extract + symbolicate** — `ipsw extract --kernelcache`, then
   `ipsw macho info/sym` (the kernel ships its symbol tables; for stripped
   builds cross-check with the xnu source tree of the matching version —
   see `iOS-Kernel-Library/40-XNU-RESEARCH/`).
3. **verify** — `verify_checklist.py` emits `reports/<device>_<build>.json`;
   fill `offsets_checklist.md` rows from the disassembly + xnu computation.
4. **apply** — add/adjust a per-build profile block in `offsets.m`
   (follow the fix16 pattern: `sysctlbyname kern.osversion + hw.machine`
   gate, applied LAST, one `;`-terminated assignment per line).

## Rules carried over from the field campaign

- One iOS version ≠ one layout: **thread fields shift per SoC generation**
  (A12 vs A13 vs A14 differ by +0x8/+0x10 in the 16.x mach thread).
- Never "unify" p_fd/fd_ofiles across 15/16/17 — the fix3 split is real.
- After every band edit: grep-verify every `off_*` assignment in the band
  (a line-opening `//` comment silently swallows everything after it) and
  brace-balance the region. This bit us twice (fix14, fix16).
- Kernel VA window per band is mandatory (fix5 hard rule).

## Tooling notes

- `ipsw` CLI (blacktop/ipsw releases) — download/extract/symbolicate;
  single static binary.
- AppleDB (github.com/danbrough/appledb or the appledb.dev JSON) for
  build↔device↔version mapping when `--build` is unknown.
- For struct-layout confirmation prefer the matching xnu source
  (github.com/apple-oss-distributions/xnu tag `xnu-<n>`) with a small
  offsetof probe — the method used for the 8796/8019 computed offsets.
- Heavy downloads/decompressions are explicitly banned from the Zo sandbox —
  run them locally (user's terminal) or accept multi-GB temp usage elsewhere.
