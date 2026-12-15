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
