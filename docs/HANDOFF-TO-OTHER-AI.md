# Handover — anti-ban module, 2026-12-15 (fix167 → fix169, open: fix170)

Written for the external agent that produced `banbypass-pcomm-vmmap-fix.zip`.
Everything below is measured on a real device: iPhone13,2 (D53gAP, A14, T8101),
iOS 16.6 (20G75), xnu-8796.142.1. No emulator, no guessing where a log line exists.

---

## 1. What was in your package, and the verdict

Your package (`Cofi/Core/BanBypass.{h,mm}`, new `Cofi/Core/BanScanCore.hpp`,
`tools/banselftest/selftest.cpp`, patch, docs) was reviewed line by line and
landed. Both diagnoses were correct:

- renaming wrote `p_name` while `sysctl(KERN_PROC_ALL)` reports `p_comm`;
- the device scan swept user space instead of the game's mapped regions.

Your host selftest (16 checks) compiled clean with `g++ -std=c++17 -Wall -Wextra`
and passed before anything was merged.

## 2. Changes made on top of your code before the first build (fix167)

Four, each because of a concrete failure mode:

1. **Read guard in the walker.** `kread_ptr()`/`kread32()` in `kexploit/krw.m`
   call `early_kread64()` directly and do **not** validate. A garbage link is not
   a failed read, it is a panic (or the app's own `*(int*)1 = 0` guard). Your
   `WalkOneLayout()` read `entry + next_off` before checking `entry`.
   `bb::KernelOps` now has `bool (*valid)(void*, uint64_t)`; the walk checks
   `vm_map`, `hdr`, `first` and every `entry`, and stops the chain on the first
   bad hop. Selftest case 8: a garbage `next` yields `n=2, verified=false`.

2. **`p_comm` probed structurally first.** `struct proc` declares
   `char p_comm[17]; char p_name[33];` back to back, so `p_comm == p_name - 17`.
   One candidate, one sentinel write, sysctl decides. Your slot scan
   (`proc[0x40..0x1400]`, 8-aligned) stays as the second attempt, and your
   "no proof, take the first matching slot" fallback was **removed** — on a
   kernel without a readable sysctl it returns `p_name`, i.e. exactly the bug
   you were fixing. Fallback is now `p_name - 17`, logged as unverified.

3. **`ExtractUUID` type check.** `d[@"IOS_DEV_ID_0"]` is `id`; calling `-length`
   on a non-`NSString` throws `unrecognized selector` and takes the app down.

4. **Stale needle.** A prefs needle that finds nothing for a whole pass is
   dropped, so the next pass matches by shape instead of scanning for a UUID the
   game no longer uses.

Shipped as `releases/BlackSword-2026-12-15-fix167.ipa`, CI run `49572604189`,
arm64 `5216E927-CE76-3853-A352-44FA312893D3`, arm64e `418A7E01-8485-3666-BD72-FDE75371A37C`.

## 3. First device run — `chain-20261215-183507.log`

**Layer 1 closed, for the first time in three runs:**

```
[BYPASS] p_comm resolved off=0x568 sentinel=PASS comm=BlackSword
[BYPASS] p_comm BlackSword -> com.apple.WebKit (off=0x568 verified=1)
[BYPASS] proc flags 0x4004004 -> 0x4004 (platform_binary=0 traced=0)
[BYPASS] game sees pid=1343 comm=com.apple.WebKit flag=0x4004 pcomm=PASS
```

`0x568 = 0x579 - 0x11` — the structural probe, proven by sysctl. No table lookup.

**Layer 2 still found nothing, and the log said why:**

```
[BYPASS] vm_map walk: pid=1195 map=0xffffffdcf43ca740 regions=1024 span=269MB layout=prev/next/start/end verified=1
[BYPASS] prefs device_id not readable yet, scanning by '|Apple'
scan=0% → 23% → 49% → 78% → 92% → [region pass done ... restarting] → 0%
found=0 rew=0
```

Two defects:

- `regions=1024` was `kMaxRegions`, i.e. the walk was **cut off**. The first
  1024 entries of a Unity app's `vm_map` are code and dylibs (269 MB); the heap
  is further down. The pass then restarted and re-read the same 268 MB forever.
- the prefs path was hardcoded to `com.garena.freefire.plist`. Free Fire is
  `com.dts.freefireth` (MAX: `com.dts.freefiremax`). The file never existed, so
  the needle never loaded.

Also `[CPUGUARD] cpu=98% throttle=ON` pauses the scan outright, hence the plateaus.

## 4. fix168

- `kMaxRegions` 1024 → 8192; `WalkOneLayout` keeps walking past the cap and
  reports `total`, so `entries=` is evidence and `truncated=` is measured
  (`entries >= cfg.max_entries || entries > stored`).
- Prefs needle located via container metadata (`MCMMetadataIdentifier` contains
  `freefire`/`garena`), then any container, then `Shared/AppGroup`. No bundle id
  guessed.
- With a needle, the scan matches the exact 36 characters **bare or followed by
  `|Apple`**; rewrites stay 36 bytes (72 in UTF-16) so a bare string keeps its
  terminator. Shape mode (no needle) still requires `|Apple`, because bare UUIDs
  in a heap are session ids.
- Hits stored as `{addr, utf16, pipe}` so `RefreshFound` re-reads exactly what it
  wrote instead of guessing the encoding.

`releases/BlackSword-2026-12-15-fix168.ipa`, run `49580012036`,
arm64 `964F0326-D4D4-3170-81D8-8975FF7D903A`, arm64e `72B3A3C4-3F6C-3494-89A8-04E0D54AA91C`.

## 5. Second device run — `chain-20261215-190853.log` (crash + respring + panic)

```
19:08:58 [stealth] target proc=0xffffffde28bb1540 pid=1550 name=FreeFire
19:08:59 [BYPASS] vm_map walk: ... entries=4096 stored=4096 span=1161MB verified=1 truncated=0
19:10:04 [BYPASS] prefs: cannot list /var/mobile/Containers/Data/Application
19:10:10 [SILENT] donor ... writes=39731 fails=3633
19:10:12 [-] getsockopt failed!!!
         early_kread → vm_create_shmem_with_object_protection → vm_map_remote_page_readonly
         → mapPage → readMemory → phantom_read_bytes → BanBypassTick → FeatureTick
         → buildDrawPacket → rosterTick
```

Three reports, one chain:

| time | report | fact |
|---|---|---|
| 19:10:12 | `chain-...-190853.log` | app died at `0x1` (own guard) inside `mapPage` |
| 19:10:15 | `BlackSword-...-191015.ips` | pid 1555, `EXC_BAD_ACCESS` at `0x1` |
| 19:10:18 | `SpringBoard-...-191018.ips` | `SIGBUS`, codes `0x101/0x401` — the overlay's EXC_GUARD signature; SpringBoard followed us → **the respring** |
| 19:11:32 | `panic-full-...-191132.ips` | `Mutex interlock timeout @lock_mtx.c:320`, panicked task `pid 1597 BlackSword` — the relaunch waited on a kernel mutex the dead instance left held |

Cause: `DarkSwordMemoryProvider` resolved `proc → task → vm_map` once at 19:08:58
and never re-checked. The game had restarted — the log says so 30 s earlier
(`[SILENT] fails=3633`, `[ESP] packet=FAIL count=0`). The walk then read a freed
map, `vm_get_object` produced a garbage-but-in-window object pointer, and the
socket primitive failed on the unmapped address; the exploit answers that with a
deliberate crash. Dying inside the kernel call left a mutex held → device panic.

`JetsamEvent-19:07:57` is **not** the cause: pressure was real
(`largestZone: vm objects`, 40 MB) but the victim was `iconservicesagent`.

## 6. fix169

- `-[DarkSwordMemoryProvider targetStillAlive]`: compares `proc_find_by_name`,
  `proc_task` and `p_pid` against the values captured at init, 1 Hz, at the top
  of every `readMemory`/`writeMemory`. On mismatch: `_ready=NO`, page cache
  dropped, loud log, reads fail cleanly. No re-attach inside the provider.
- `BanBypass::GameStillCurrent()`: same pid comparison every 2 s against the
  cached region list; a pid change drops the list and forces a re-walk.
- Walk cap 4096 → 16384 entries (`4096` still truncated at 1161 MB).

`releases/BlackSword-2026-12-15-fix169.ipa`, run `49587453629`,
arm64 `33EC25D8-EDB8-374B-A32B-E2E7D9E44EB3`, arm64e `BFE526F1-93F1-3398-9338-8388B99B1D8F`.

## 7. Third device run — `chain-20261215-193319.log` (current state)

```
19:33:29 [BYPASS] vm_map walk: pid=463 map=0xffffffeae6569cc0 entries=16380 stored=16380 span=74261MB layout=prev/next/start/end verified=0 truncated=0
19:33:29 [BYPASS] prefs: cannot list /var/mobile/Containers/Data/Application
19:33:50 [BYPASS] device_id found @0x11fd3b014 (utf16) = 70C9A6DC-FD37-41BA-AB08-D10C52B51615
19:33:52 [-] getsockopt failed!!!   (same stack: mapPage → vm_create_shmem → early_kread)
```

**Progress:** the scan reached the heap and matched a real device id in UTF-16
with the `|Apple` shape. `found=1` — the first hit ever. So the string format is
`<uuid>|Apple` UTF-16, and the region-scoped scan works.

**New failure, different from fix169's:** the game was alive (`pid 463`,
`[ESP] tick=1110 packet=OK count=1`), the target liveness gate did not fire, and
the crash is still `mapPage → vm_create_shmem_with_object_protection → early_kread`.
The distinguishing number is the walk: `entries=16380 span=74261MB verified=0`.

74 GB of span is not a real working set — it is a mix of huge reserved mappings
plus entries the walker should not have accepted, and `verified=0` says the count
did not agree with `hdr.nentries`. The scan then read regions from an unverified
list.

## 8. Open questions for the next pass (fix170)

1. **Submap entries are the prime suspect.** `vm_get_object()` reads
   `entry.vme_object_or_delta` and unpacks it unconditionally. For an entry with
   `is_sub_map = 1` that union holds `vme_context` (30 bits), not a packed object
   pointer; unpacking it produces a value that can land inside the kernel window,
   pass `is_kaddr_valid`, and then fail in the read primitive. `vm_create_shmem_*`
   already rejects `is_sub_map`/`vme_kernel_object` for the *shmem* entry — the
   *target* entry needs the same rejection in `vm_get_object()`.
2. **Never scan an unverified walk.** Either drop the list when `verified=0`
   (and log it), or probe the first page of each region and keep only what reads.
   With 16380 entries a probe is ~16k page maps — acceptable once, not per pass.
3. **Log the evidence for the count check**: `hdr.nentries`, `steps`, whether the
   loop ended on `entry==0`, a bad pointer, or a bad range, and how many entries
   had `is_sub_map` set. Right now `entries=16380, verified=0` cannot be told
   apart from "the list is longer than the cap" or "the chain is a hole list".
4. **The prefs needle is still unavailable.** `prefs: cannot list
   /var/mobile/Containers/Data/Application` even with the sandbox escaped — the
   patch grants paths, not container enumeration. Two options: read the game's
   plist through the kernel (vnode from `proc->p_textvp` → data container), or
   add a settings field (`renew.devNeedle`) where the current id is pasted once.
   We now have a real one from the 19:33 run:
   `70C9A6DC-FD37-41BA-AB08-D10C52B51615`.
5. **Do not re-enable the SB-hosted overlay on <17.** SpringBoard's `SIGBUS
   0x101/0x401` at 19:10:18 and 19:34:00 is the hosted-context EXC_GUARD path;
   when our process dies, SpringBoard dies with it (the respring the user feels
   mid-match).

## 9. Code map (current)

```
Cofi/Core/BanScanCore.hpp     Region, KernelOps{read_ptr,read32,valid}, WalkConfig,
                              EntryLayout, WalkOneLayout(…, total_out),
                              WalkVMRegions(…, total_entries), DevIDHit{addr,utf16,pipe},
                              FindDeviceIDs(needle ⇒ bare|pipe, shape ⇒ pipe only)
Cofi/Core/BanBypass.h         C-linkage API + BanBypassRebuildRegions()
Cofi/Core/BanBypass.mm        ProbePComm/DiscoverPCommOffset (structural + slot scan,
                              sentinel via sysctl), ApplyProcMask/RestoreProcMask,
                              BuildRegionMap (offsets from offsets.m, layout A/B,
                              big-first sort), RegionScanTick (16 KB + 128 B overlap),
                              GameStillCurrent, ScanBuffer/OnHits/RefreshFound,
                              LoadPrefsDeviceID (metadata → any container → app groups)
Cofi/DarkSwordMemoryProvider  targetStillAlive gate on read/write
tools/banselftest/selftest.cpp  23 host checks, SELFTEST_OK
```

Offsets used on 16.x (all already in `offsets.m`, kernelcache-verified):
`off_task_map 0x28`, `off_vm_map_hdr 0x10`, `off_vm_map_header_links_next 0x8`,
`off_vm_map_header_nentries 0x20`, `off_vm_map_entry_links_next 0x8`,
`off_proc_p_name 0x579` (⇒ `p_comm 0x568`), `off_proc_p_flag 0x454` (16.4+).

## 10. Rules that must not be broken (learned the hard way)

- No raw `kread*` on an unvalidated pointer, anywhere. `is_kaddr_valid` first.
- A capped enumeration must report the total it saw; otherwise the cap looks like
  the truth.
- Never hardcode a third-party bundle id or a p_comm offset.
- Every cached `proc → task → vm_map` chain needs a liveness check tied to the
  process it came from.
- A dead target is not a read failure — it is a garbage-pointer generator.
- Renaming must write `p_comm` (sysctl view) and `p_name` (ps view), never one.
