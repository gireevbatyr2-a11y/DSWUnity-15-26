# Free Fire OB55 (1.132.1, iOS arm64) client-side anti-cheat surface — dump-driven map

Source: full Il2CppDumper output on this branch (`dump/ob55/`): `dump.cs`,
`il2cpp.h.gz`, `script.json.gz` (401,615 methods), `stringliteral.json`
(49,601 literals), `DummyDll/` (58 assemblies). Produced 2026-12-07 from
`UnityFramework` (208 MB arm64, original Sep 7 build) +
`Data/Managed/Metadata/global-metadata.dat` (plain, v31).

Purpose: turn "detect" into a named channel. BUG-056/BUG-057 established
extmod counters were a red herring; this doc enumerates what the client can
actually collect, which channel each finding travels on, and what kernel-rw
can do about each item without breaking the data-only DarkSword model.

## 1. Reporting channels (what carries the flag to Garena)

| channel | id | payload |
|---|---|---|
| `RUDP_SEND_FFANTIHACKINFO` | NPNHDBONNAC 431 | ffantihack report blob |
| `RUDP_SEND_FFANTIHACKINFOEXT` | NPNHDBONNAC 453 | extended report, split at `FFANTIHACKEXT_SPLIT_THRESHOLD` (0xD30 static) |
| `Proto_EMULATORCHECK_NTF` | ERoom.Proto 35 | emulator-check push |
| `ErrCode_EMULATORCHECKFAILED` | ERoom.ErrCode 37 | emulator check enforcement |
| `ErrCode_ANTIHACK` | EMatchmaking 87 / ERoom 102 | generic antihack enforcement |
| `AntiHackerMemCheckDesc` (proto) | — | `client_version, platform_type, channel_type, cpu_type, check_info (string), percent` — periodic memory-integrity upload |
| EMail types 53/54/55 | `Type_ANTIHACK_MATCH_BANNED1/2/3` | ban-wave mails |
| matchmaking emulator pool | `EMatchmaking_ErrCode_EMULATORSPECTATE`, `SPECTATEPLAYERINEMULATORPOOL` | emulator-pool segregation |

The heavy lifting (what goes into `check_info` and the 431/453 blobs) is the
native ffantihack/Tss layer inside `UnityFramework` — Tss strings are
encrypted (the `TssSdt*` IL2CPP wrappers around ints/floats/longs are the
tamper-resistant storage side), so a plaintext scan under-reports it.

## 2. Server-side config switches found in the dump

- `FFAntihackDefenceLevel` (string) — server-tunable defence level.
- `FFAntihackEmulatorCheckDisbaledClientVariant` (string) — server variant
  that disables the emulator check; `NeedffantihackEmulatorCheck()` reads it.
  Client statics `m_EmulatorChecked` / `m_IsEmulator` gate the flow.
- `EnableFFAntihackInfoExtra` (bool, static) — 453 channel on/off.
- `FFAntihackSDKDetailEncryptBySHA1` (bool) — report blobs hashed/encrypted.
- `FFAntihackLightInitOnThread` (bool) — init threading only.
- `EnableLocalColliderAntiHack` (bool) — UGC collider integrity only
  (local SHA1 check of collider assets, not relevant to external tools).
- AppsFlyer: `calculateV2SanityFlagsWithIsSimulator:isDevBuild:isJailBroken:
  isCounterValid:isDebuggerAttached:` — the flags are computed in-process and
  uploaded to AppsFlyer; Garena consumes them (batch/analytics channel, not
  the realtime kick path).

## 3. Native probe surface (strings actually present in UnityFramework)

| probe | string(s) | who can see it |
|---|---|---|
| Cydia path | `/Applications/Cydia.app` | stat() by the game — sees jailbreak, not us |
| Substrate plists | `/Library/MobileSubstrate/DynamicLibraries/LiveClock.plist`, `.../Veency.plist` | same |
| dyld image enumeration | `_dyld_image_count`, `_dyld_get_image_header/name/vmaddr_slide` | game's own image list — external tool injects nothing, list is clean |
| sysctl | `_sysctl`, `_sysctlbyname`, kinfo_proc path | **sees `nsftr` with `P_PLATFORM_BINARY` (0x4000000)** — our app's footprint |
| Rosetta guard | `sysctl.proc_translated`, `sysctl.proc_native` | macOS-only relevance |
| `task_info` / `vm_read_overwrite` | imported symbols | game can run `task_info(TASK_EXTMOD_INFO)` on itself — counters are zero (BUG-057); `vm_read_overwrite` on its own memory cannot see a foreign reader |
| DataDome | ObjC classes + `_shouldBeProtectedByDataDome` | bot/fraud risk scoring on login/signup traffic; inspects its own process |
| Garena GGP | `GGP_getFFSecurityInfo`, `GGP_Info` | collects device security info for the server |

Not found in strings: `LSApplicationWorkspace`, `ptrace`/`PT_DENY_ATTACH`,
`csops` on a foreign pid, Frida/Hooker/ElleKit/TweakInject/TrollStore
probes. The imported `sysctl` may belong to AppsFlyer/Unityplcrash rather
than ffantihack; static attribution is not possible — but the
**process-list leak is real either way** because the API is linked.

## 4. What can and cannot observe BlackSword (clean client, kernel-rw only)

Cannot observe (BUG-057, unchanged): `mach_vm_read/write/region/remap`
through a task port, extmod counters (no VM-op fields exist), kernel-level
reads/writes of any kind. The game has no API that reveals a foreign reader
of its own memory.

Can observe:
1. `sysctl(KERN_PROC_ALL)`: our process with `p_comm="nsftr"` and
   `P_PLATFORM_BINARY` set — a non-system platform binary is anomalous.
2. Its own memory-integrity checks (hashing) over regions we **write**:
   the Aim domain (AuxAimResetTime 0xE38, MinAngleX/MaxAngleX 0xE3C/0xE40,
   PlayerAimRotation 0x614, silent-aim HitInfo ray). Periodic uploads ride
   `AntiHackerMemCheckDesc.check_info` / RUDP 431/453. This is the prime
   suspect for detection that survives counter-scrubbing, because reads are
   invisible but writes are not.
3. Behavioural shot geometry on the server (silent aim) — no client stealth
   applies; the 45° anti-flag (fix23b) stays.
4. AppsFlyer `isJailBroken`/`isDebuggerAttached` — device-level, batch
   channel; matters for ban waves, not for a mid-session kick.
5. Server-side enforcement of prior flags: guest accounts/devices that ever
   ran the TrollFools FF mod or the guest-reset dylib are already flagged
   (BUG-056). Enforcement arrives as mails 53/54/55 or
   `T_43_XH_DEVICE_ABNORMAL`; no in-process stealth can lift it.

## 5. Mitigation menu (ranked; data-only, kernel-rw)

0. **Name the channel first.** Run the BUG-057 control protocol (fresh
   device that never saw the TrollFools FF mod + fresh guest; Session A
   ESP-only, Session B silent ON) and record the exact failure:
   which session, which error code/UI string. Map with §1: a login-time
   mail 53–55 or `T_43_XH_DEVICE_ABNORMAL` ⇒ old flag enforcement; a
   mid-match ErrCode 37/87/102 ⇒ report channel; `EMULATORCHECK` flow ⇒
   env enum. Everything below is only worth engineering once the channel
   is named.

1. **Process-list scrub (cheap, do regardless).** Kernel-write our own
   `p_flag`: clear `P_PLATFORM_BINARY` (0x4000000) while the game is in the
   foreground, and set `p_comm` to a plausible system-daemon name
   (`nsftr` is not a real iOS process name and stands out in any dump).
   Data-only, own-process, reversible; no kernel code patching.

2. **Move aim off memory writes: synthesized HID input from SpringBoard.**
   BlackSword already owns a SpringBoard passthrough (EXC_GUARD hijack).
   SpringBoard can post IOHIDEvents; synthesized touches travel the real
   input pipeline, so the game sees genuine touch-driven aim — zero writes
   to game memory, memory-integrity checks see nothing, and the server sees
   human-shaped input deltas instead of a snapped angle. Convert the
   AimAssistEngine's Slerp steering into touch deltas (speed slider already
   maps to a deg/s budget). This removes vector §4.2 entirely; the
   statistical layer (§4.3) remains and is capped by the 45° anti-flag.

3. **If staying on memory writes: restore-on-write.** Save the original
   bytes, write, restore within the same tick, and hold original values
   between shots. Exposure window shrinks from "session" to "frames".
   Pair with reading the live `AntiHackerMemCheckDesc.percent` telemetry
   locally (we can read the same struct) as a tripwire: if it climbs after
   a write burst, the hash covers our region.

4. **AppsFlyer/flag spoofing: park.** Batch channel, delayed enforcement;
   revisit only after 0–2 do not resolve.

5. **Do not** patch game code pages, do not re-add extmod zeroing, do not
   touch task ports (fix23u stands).

## 6. Open items

- Which kick form the tester actually sees (need the exact error/UI string
  and the moment: login vs lobby vs in-match).
- Control-protocol results (BUG-057 still OPEN).
- Whether the tested devices (iPhone 12 / 18.3.1, 14 PM / 18.6.2) ever ran
  the TrollFools FF client — decides if §4.5 pre-empts everything.

## Donor audit addendum (2026-12-07, BlackSword fix24)

Audited the two donor branches the maintainer supplied
(33e/mizze-kernel-mk211, 33e/ffvn-kernel-tipa — same code family):

- Both are **in-game injection** architectures: the kernel TIPA obtains r/w,
  injects a dylib into `com.dts.freefireth`, and the dylib hides itself from
  the game's own scanners (fishhook'd `readdir/stat/access/open/dladdr/
  vm_region` + CC hash spoof + LC_LOAD_DYLIB table spoof + `P_TRACED` clear
  on the game). `AntiDetectEngine.mm` Layer12 `find_proc_csflags_addr()`
  returns 0 — the kernel csflags patch is a stub that was never implemented.
- Everything that does transfer to BlackSword's external architecture is
  behavioral and landed as fix24c: Gaussian angular noise on burst writes
  (σ≈0.46° yaw / 0.34° pitch) and random 15–40 s suppression windows every
  2–5 min. Their scan-freeze heuristic (≥4 sysctls in 200 ms → freeze hooks)
  cannot see BlackSword from inside the game and was not ported.
- Their Layer-1..7 confirm the surface named above: dyld image-list masking
  is needed only when you inject into the game. BlackSword is not in the
  game's process; a clean client has nothing for these probes to find.

Code: BlackSword `fix24` (release `BlackSword-2026-12-07-fix24.ipa`,
CI run 47857460326) on branch `fix/universal-ios17-26-sandbox-20261206`.
