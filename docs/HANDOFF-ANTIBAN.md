# Anti-ban / blacklist module — handoff

This file is written so another agent can pick the module up from the logs
alone. Everything below is either dump-verified or explicitly marked as
unverified. Nothing here is a promise that the bypass works.

## What was built

`Cofi/Core/BanBypass.{h,mm}` — three independent layers, each switchable from
`NSUserDefaults`, so they can be A/B tested one at a time:

| Layer | Switch | What it does | Blast radius |
|---|---|---|---|
| 1. Process mask | `renew.procMask` | `kutils_set_proc_name(proc_self(), comm)` + clear `P_PLATFORM_BINARY (0x04000000)` and `P_TRACED (0x00000800)` in `p_flag` | our own proc only |
| 2. Device rotation | `renew.devSpoof` | finds every `"{uuid}\|Apple"` in the game (UTF-16LE and ANSI) and rewrites it, then keeps rewriting | remote writes, `RemoteWriteDomain::Feature` |
| 2b. Log only | `renew.devLogOnly` | layer 2 finds and logs, never writes | none |
| 3. Sentinel | always on | `sysctl(KERN_PROC_ALL)` read-back + a 5 s status line | read only |

Wiring (all in this repo, no manual steps):

- `FeatureController.mm`: `#import "BanBypass.h"`, `BanBypassWantsWrite()` inside
  `AnyWriteFeatureEnabled()`, `BanBypassTick()` in `FeatureTick()` **before** the
  write-feature gate, `BanBypassReset()` in `FeatureReset()`.
- `SettingsViewController.m`: section "Anti-Ban / Blacklist" — mask, rotate,
  log-only, rescan, scan budget, "Log Bypass Status".

Two deviations from the donor package, both about the cpu_resource watchdog:

1. default scan budget is **128** pages/tick (512 KB per frame), not 1024;
2. the scan is skipped while `FeatureCpuThrottled()` is true (>65% of one core).

## Why device_id and not the ban flag

`dump.cs` (OB55, `/tmp/dump.cs` in the analysis container):

- `AccountMatchInfo` (line 68227, TypeDefIndex 2272) carries `hacker_tag` at
  `+0x118`; `AccountHackerTagInfo` (line 67890) holds `hacker_tag +0x10`,
  `hackerpool_time +0x18`, `ban_type +0x20`. All three arrive **from the
  server**; the client only displays them. Zeroing them in memory is cosmetic —
  the next login returns them.
- `DeviceIdentifier` (line 318859) is the key the server actually keeps:
  `FORMAT = "{0}|{1}"`, `PROVIDER_APPLE = "Apple"`,
  `PLAYER_PREFS_KEY_IOS_DEVICE_IDENTIFIER = "IOS_DEV_ID_0"`,
  `IOS_KEYCHAIN_SERVICE = "com.garena.freefire"`,
  `IOS_KEYCHAIN_ACCOUNT_UUID = "random_uuid"`.

So an account can be swapped, the device key cannot — that is the thread the
server holds. The Keychain item of another app cannot be rewritten from outside
(different access group), hence the in-process string rewrite and the rescan:
the game re-reads `random_uuid` and allocates a fresh string on every login.

## Log grammar — what to send back

Every line starts with `[BYPASS]`. Read them in this order.

```
[BYPASS] device_id found @0x... (utf16|ansi) = <36 chars>
```
A live copy of the key. `@addr` must be stable between passes; if the same UUID
keeps appearing at new addresses, the game is re-allocating (that is why
`renew.devScanLoop` exists).

```
[BYPASS] mask=1 comm=com.apple.WebKit devSpoof=1 logOnly=0 uuid=<36> scan=37% pages=<n> found=<n> rew=<n>
```
5 s status. `found` = tracked copies, `rew` = successful writes, `pages` = pages
read since start, `scan` = progress of the current pass.

```
[BYPASS] game sees pid=<pid> comm=<comm> flag=0x...
```
The sentinel: exactly what any process calling `sysctl(KERN_PROC_ALL)` sees
about us — the same call the game's anti-cheat makes. This is the only proof
that layer 1 worked. `comm` must equal the mask target and `flag` must not
contain `0x04000000`.

```
[BYPASS] device scan pass done (<n> pages), restarting
[BYPASS] device scan complete: <n> pages, <h> hits, <r> rewrites
```

## Test protocol (A/B/C) — run it in this order

1. `Rotate Device ID` ON + `log only` ON → enter lobby, profile, shop → back to
   the log. Expect `device_id found` lines. Record: how many distinct addresses,
   how many stable across passes.
2. `log only` OFF, restart the app, same walk. Expect `rew` to climb and
   `found` to stay stable. If `found` collapses to 0 after a rewrite, the game
   re-read the keychain and the new copy was not caught — raise the scan budget.
3. `Mask Process Identity` ON → tap `Log Bypass Status` → check the
   `game sees ...` line.
4. Three runs of 3-5 matches each: A everything off, B mask only, C mask +
   rotation. Compare **lobby composition**, not numbers.

## Known limits (do not re-litigate)

- Client-side cannot prove server-side pooling. If C does not change the lobby,
  the server also keys the pool on the account, and a warm account will not
  move — that needs a clean account with B/C from the first launch.
- `renew.devSeed` pins the spoofed UUID. A new UUID every launch is itself an
  anomaly; keep the seed unless deliberately rotating.
- Layer 1 clears `P_PLATFORM_BINARY` on our own process only. It is restored by
  `BanBypassReset()` (Settings → reset / `FeatureReset`).

## Status

`FIXED-UNVERIFIED` — code is in, CI builds it, no device log yet. First thing to
collect: the `[BYPASS]` block from a run with `log only` ON.

## Where the rest of the state lives

- `AGENTS.md` — architecture, hard rules, per-version offset bands.
- `HISTORY.md` — every fix with root cause; release table with IPA LC_UUIDs.
- `docs/BUGJOURNAL.md` — every failure, manifest → evidence → root cause → fix.
- `docs/RESOURCES.md` — donor registry.

## First device run — 2026-12-15 (iPhone13,2 / 16.6, fix166)

Two chain logs, both `logOnly=1` + mask ON, Free Fire pid 817, BlackSword 959:
`chain-20261215-164621.log`, `chain-20261215-165158.log`. No crash, clean
shutdown in both (`[BYPASS] proc mask restored` → provider shutdown).

What the logs prove:

```
[BYPASS] proc flags 0x4004004 -> 0x4004 (platform_binary=0 traced=0)
[BYPASS] game sees pid=959 comm=BlackSword flag=0x4004
```

- **p_flag masking works.** `0x4004004 -> 0x4004`; the sysctl read-back agrees.
- **The rename does not.** `comm=BlackSword` — `kutils_set_proc_name()` writes
  `off_proc_p_name` (0x579 on 16.x, and the helper's own log line calls it
  "p_comm" which is wrong). `sysctl(KERN_PROC_ALL)` reports `kp_proc.p_comm`,
  a different field. So layer 1 currently changes a name nothing checks.
  To make it real: resolve `proc.p_comm` for the 15.x/16.x/17+/18.x bands,
  write it (17 bytes) and re-run the sentinel. Do not assume p_name-0x11.
- **The scan does not reach the string.** `found=0`, `rew=0` after 89,088 pages
  in ~35 s (~250 pages/s averaged; the CPU guard trips at 108% of one core and
  then skips ticks). The scan space is `0x100000000..0x1600000000` =
  22,020,096 pages, so one pass is ~11 hours. A linear whole-user-space scan is
  not viable on this hardware; scope it to the game's own writable regions
  (walk `proc->task->vm_map` and read only `VM_PROT_WRITE` entries, skipping
  guard/shared-cache), or chase `PlayerPrefs`/`Keychain` readers instead.
- `scan=0%` is only the integer percentage of a 90 GB pass — not a stall.

Next run to collect, once p_comm is real: same two logs, `logOnly=1`, plus one
match entered, so the `game sees ...` line can be compared with the p_comm
value while the game is actually running.

## 2026-12-16 — both failures from the first device run fixed

Follow-up to the section above. The two defects it names are the only two things
this commit changes; the layer structure, the prefs keys and the UI are unchanged.

### 1. p_comm: resolved at runtime and *proven*, not taken from a table

`BanBypass.mm` no longer renames through `kutils_set_proc_name()` (that helper
writes `off_proc_p_name`). New flow, in `DiscoverPCommOffset()`:

1. read our own comm **from `sysctl(KERN_PROC_ALL)`** — ground truth, not a guess;
2. walk the first `0x1400` bytes of our own `proc` on 8-byte alignment and keep
   every slot whose 17 bytes are that exact NUL-terminated string;
3. for each candidate write a `"bbsent"` sentinel into the slot, re-read sysctl,
   and accept **only** if the sysctl copy changed. Every candidate is restored
   immediately, whether it matched or not.

Consequences:

- no `off_proc_p_comm` per band is needed, so a new iOS band cannot silently
  break the mask;
- `p_comm` and `p_name` are both masked now (`p_name` is written directly so the
  original 33 bytes can be restored exactly, not the 32 `kutils` writes);
- the status line prints the outcome of the measurement:

```
[BYPASS] p_comm resolved off=0x2a8 cand=1 sentinel=PASS comm=BlackSword
[BYPASS] p_comm BlackSword -> com.apple.WebKit (off=0x2a8 verified=1)
[BYPASS] game sees pid=959 comm=com.apple.WebKit flag=0x4004 pcomm=PASS
```

`pcomm=PASS` is the only line that matters. If it says `FAIL`, the offset was not
found (the log then also says how many candidates matched the name), and nothing
downstream should be trusted.

Written length is exactly 17 bytes (`MAXCOMLEN + 1`). Names longer than 16 chars
are truncated, same as the kernel would.

### 2. Scan: the game's vm_map instead of 90 GB of user space

`Cofi/Core/BanScanCore.hpp` (new, header-only, no Foundation, no kernel deps) does
two things:

- `WalkVMRegions()` — walks `game proc -> task -> map`, using the offsets that
  already exist in `offsets.m` (`off_task_map`, `off_vm_map_hdr`,
  `off_vm_map_header_links_next`, `off_vm_map_header_nentries`,
  `off_vm_map_entry_links_next`, 0x10/0x8/0x20/0x8 on 16.x). The entry layout is
  **detected**: layout A (`prev@0, next@0x8, start@0x10, end@0x18`) is tried
  first, then B (pre-2018 `next@0, start@0x8, end@0x10`). A layout wins only if
  the chain is monotonic, every range is inside user space, and the entry count
  agrees with `hdr.nentries` within ±2. Otherwise the walk is reported
  `verified=0` and nothing pretends it worked.
- `FindDeviceIDs()` — matches `"{uuid}|Apple"` in ANSI and UTF-16LE, either any
  well-formed UUID or one specific UUID.

`BanBypass.mm` now:

- builds the region list once (retried every 10 s if the game was not up yet),
  sorts it **largest first** — the IL2CPP heap and the managed string pool are
  the big anonymous mappings, so hits appear in the first minute;
- reads 16 KB chunks (the provider's page size) with a 128-byte overlap so a
  string split across a chunk boundary is still found;
- takes the needle from the game's own `com.garena.freefire.plist`
  (`IOS_DEV_ID_0`) when that file is readable — then the scan searches for the
  value the game is using right now instead of any UUID-shaped string, which
  both speeds it up and makes every hit verifiable;
- **does not** fall back to the linear sweep unless the band has no vm_map
  offsets at all. A failed walk is retried, not replaced by an 11-hour pass.

New status line:

```
[BYPASS] vm_map walk: pid=817 map=0xffffffe0... regions=298 span=1837MB layout=prev/next/start/end verified=1
[BYPASS] mask=1 comm=com.apple.WebKit devSpoof=1 logOnly=1 uuid=... scan=37% regions=298 span=1837MB pages=47104 found=2 rew=2
```

### 3. What was tested here, and what was not

Host-side only, `tools/banselftest/selftest.cpp` (plain g++, no Mac needed):

```
g++ -std=c++17 -O2 -Wall -Wextra -o selftest selftest.cpp && ./selftest
SELFTEST_OK (0 failures)
```

16 checks: layout A detection, layout B detection, broken chain rejected, empty
map, ANSI hit, UTF-16 hit, specific-UUID mode, wrong UUID finds nothing, two
false-positive shapes, and a match at the very start of the buffer (no
out-of-bounds read before it).

**Not tested:** the Objective-C++ side has not been compiled here (no clang / no
Xcode on this host) and nothing has run on a device. The kernel-facing pieces —
`proc_find_by_name`, `kread_ptr` on a `vm_map` chain, the sentinel write — are
exactly the calls the rest of the tool already makes, but only a device run can
confirm them for this module.

### 4. Next device run

`renew.procMask=1`, `renew.devSpoof=1`, `renew.devLogOnly=1`, scan budget 1024:

1. lobby → profile → shop, ~30 s. Expect `pcomm=PASS` in the first 5 s and
   `vm_map walk: ... verified=1`.
2. If `verified=0` — the walk lost the layout; the log names the layout it tried
   and `regions=` will be small. Send that, do not iterate on it blindly.
3. `found=N` with stable addresses → turn log-only off, restart the game, check
   `rew=` climbs and the addresses stay the same.
4. One match, then compare the lobby composition — that is the only measurement
   of the blacklist itself.

## Safety pass on top of the p_comm/vm_map commit (AR, 2026-12-15)

The package above was reviewed line by line before it went in. Three things
changed; everything else is as delivered.

1. **Every kernel read in the walker is now gated by `is_kaddr_valid`.**
   `kread_ptr`/`kread32` do not validate — `early_kread64` on a garbage pointer is
   a panic (BUG-166 class). `bb::KernelOps` grew a `valid()` callback; the walk
   checks `vm_map`, `hdr`, `first` and every `entry` before touching it, and
   stops the chain instead of following a bad link. `tools/banselftest` has a
   case for it: a garbage `next` yields `n=2, verified=false` instead of a read.

2. **`p_comm` is probed structurally first.** `struct proc` declares
   `char p_comm[17]; char p_name[33];` back to back, so `p_comm == p_name - 17`.
   That single candidate is tried first (one write, sysctl decides), and only if
   it fails does the 0x40..0x1400 slot scan run. The old "no proof, take the
   first slot that matches the name" fallback would have returned `p_name` on a
   kernel without a readable sysctl — the exact bug this commit fixes.

3. **Two crash/robustness fixes in the new code**: `ExtractUUID` now checks
   `isKindOfClass:[NSString class]` before `-length` (a non-string
   `IOS_DEV_ID_0` would take the app down), and a prefs needle that finds nothing
   for a whole pass is dropped so the next pass matches by shape instead of
   silently scanning for a stale UUID forever.

Selftest: 18 checks, `SELFTEST_OK (0 failures)`, `g++ -std=c++17 -Wall -Wextra`.

## 2026-12-15 18:35 device run — what the log proved (fix168)

`chain-20261215-183507.log`, 1018 lines, no panic, clean shutdown.

**Layer 1 is done.** `p_comm resolved off=0x568 sentinel=PASS` — exactly
`p_name (0x579) - 17`, proven on the running kernel, and
`game sees pid=1343 comm=com.apple.WebKit flag=0x4004 pcomm=PASS`. The mask is
now visible from outside, which the previous two runs never achieved.

**Layer 2 has two defects, both visible in the same lines:**

1. `vm_map walk: ... regions=1024 span=269MB` — 1024 was `kMaxRegions`, i.e. the
   walk was **cut off at the cap** after the first 1024 entries. Those are the
   low-address code and dylib mappings (269 MB total). The Unity heap and the
   managed string pool live further down the list, so `found=0` was guaranteed
   no matter how long the scan ran: it re-scanned the same 268 MB twice
   (`region pass done ... restarting` at 18:39:12) and never saw the heap.
2. `prefs device_id not readable yet` — the path was hardcoded to
   `com.garena.freefire.plist`, and Free Fire's bundle id is `com.dts.freefireth`
   (MAX: `com.dts.freefiremax`). The file was simply never there, so the needle
   was never available and the scan fell back to shape mode.

Also visible: `[CPUGUARD] cpu=98% throttle=ON` pauses the scan outright, so a pass
that takes minutes also stalls for minutes.

fix168:

- `kMaxRegions` 1024 → 8192, and the walker now **counts every entry** even past
  the cap and logs `entries=… stored=… truncated=…`. The count is evidence: if
  `entries > stored` we know the cap still bites.
- The prefs needle is found by container **metadata** (`MCMMetadataIdentifier`
  containing `freefire`/`garena`), then any container, then shared app groups.
  No bundle id is guessed.
- With a needle, the scan now matches the exact 36 characters **bare or followed
  by `|Apple`**. A bare match is rewritten with 36 bytes (72 in UTF-16) — never
  the pipe, so the byte after the string is untouched. Shape mode (no needle)
  still requires `|Apple`, because bare UUIDs are session ids and every other
  GUID in the heap.
- Hits are stored as `{addr, utf16, pipe}` so the refresh loop re-reads the exact
  length it wrote instead of guessing the encoding from the bytes.

Selftest: 23 checks, `SELFTEST_OK`.

## 2026-12-15 19:08–19:11 — crash, respring, panic: one chain (fix169)

Read the three reports together, in this order:

1. `chain-20261215-190853.log` 19:10:12 — `getsockopt failed!!!` and the stack
   `mapPage -> vm_create_shmem -> early_kread`. App died at 0x1 (its own guard).
2. `SpringBoard-...-191018.ips` — SIGBUS `0x101/0x401`, the EXC_GUARD signature of
   the hosted overlay context: SpringBoard went down 6 s after us → the respring.
3. `panic-full-...-191132.ips` — `Mutex interlock timeout`, panicked task
   `pid 1597 BlackSword`: the relaunch waited on a kernel mutex the dead instance
   left held.

Before the crash the log already said the target was gone: `[SILENT] fails=3633`,
`[ESP] packet=FAIL count=0` for 30 s. The provider had cached `proc->task->vm_map`
at 19:08:58 and never looked again.

fix169 adds a liveness gate (`proc_find_by_name` + `proc_task` + `p_pid`, 1 Hz) to
every provider read/write and a 2 s pid check to the BanBypass region cache; the
walk cap goes to 16384 entries (the 19:08 run stopped at 4096 = 1161 MB).

Note `JetsamEvent-19:07:57`: memory pressure was real (`largestZone: vm objects`
40 MB) but the victim was `iconservicesagent`. The game restart, not the jetsam,
is what invalidated the map.
