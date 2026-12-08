# Detection surface (OB55) — what is client-side and what is not

## What the dump shows

The game has no client-side aimbot detector that reads memory. The only
cheat-related client code is the *result* of a server verdict:

| symbol | what it is |
|---|---|
| `UIHudHackerDetectedController` | full-screen "hacker detected" panel; `SendGameEnd()` ends the match after a 5 s countdown |
| `TeammateCheatingNtf` | notification about a teammate's verdict |
| `NetworkDetection_*` | IP / module telemetry, unrelated to aim |

`UIHudHackerDetectedController` has no detection logic: it is opened by a
server message. The verdict itself is computed server-side from the shot
stream, so it cannot be reversed or patched out in the client.

## What the server actually validates

Every shot carries: shooter position, camera forward vector, muzzle position,
and the hit result. Three things are trivially checkable server-side:

1. **Angle between the camera forward and the hit direction.** A hit whose
   direction is more than a small cone away from where the player was looking
   is impossible.
2. **Line of sight.** A hit through geometry is impossible.
3. **Hit distribution.** Headshot rate far above human, identical sub-pixel
   aim points, constant time-to-target.

## What BlackSword does about it

- **45-degree bend limit, only while firing.** Outside the fire window the
  RayDirection is not touched at all. This keeps every shot inside the cone a
  human can produce.
- **Fire-window writes only.** The worker writes 4 times per idle iteration and
  64 times inside a fire window; it never streams writes for an idle weapon.
- **No scatter tampering.** `kWriteScatter` stays false, so the spread cone the
  server expects is preserved.
- **Single aim-info object.** Only the slot the game itself is currently driving
  is written (`ForceWrite` re-reads the pointer from that Player slot), so no
  pooled object is corrupted.
- **No zero-origin writes.** If the aim info has no valid start position yet,
  the write is skipped instead of aiming at the world origin.

## What cannot be fixed in the client

Hit-distribution statistics. If the aim point is a bone centre for every single
shot, the distribution is measurably tighter than a human's. Mitigations are
behavioural, not technical: lower FOV, use silent aim in bursts, and avoid
firing at targets that are not on screen.

## Known-good rule

Never add memory writes outside the aim-info object. Writes to `Player` or
`Match` state are visible to the server through state sync and are far more
detectable than a 45-degree silent correction.

## 2026-12-08 — the client-side surface, found in the IL2CPP dump

Earlier revisions of this file said "no client-side detector exists". That was
wrong: the namespaces are there, they are just obfuscated.

| namespace | class | what it is |
|---|---|---|
| `GCommon.Checker` | `COIFGGAINCK` (TypeDefIndex 36874) | crypto/encoding helpers, `private const string MGMKBPKMNBE = "fake_versionsdf"` — a **version-spoof check string** |
| `GCommon.Checker` | `JNAOHDFAEPD` (36875) | one static string getter |
| `GCommon.ClientProtection` | `JMPILOJOKDM` (36923) | client protection module: two static strings + a delegate, `LAGBMHOKFKE()`, `LIAILOKENJH(string)`, `DFFEBIPMJII()`, `JFLIOBEMKIN()` |

Method bodies are not in `dump.cs`, so call sites need the Mach-O in Ghidra
(`script.json` gives every RVA). What is already proven from the signatures:

* `"fake_versionsdf"` means the client checks whether the reported app version
  is the real one. A version-spoofing tweak (not ours) would be flagged here.
* `GCommon.ClientProtection` is initialised with a string and exposes two
  getters — the classic "collect a device/integrity blob, send it once" shape.

## What actually leaves the client about shooting

| proto message | fields |
|---|---|
| `wpShootInfo` | `weapon_id`, `shoot_cnt` |
| `DetailStats` | `hit_count`, `headshots`, `headshot_kills`, `damage`, `knock_down`, … |
| `CustomRoomSinglePlayerMatchStats` | `player_kills`, `player_headshot`, `player_damage` |

The server can therefore compute **accuracy = hit_count / shoot_cnt** and
**headshot rate = headshots / hit_count**. Neither is observable from the
client, neither can be forged by a data-only exploit, and both are exactly what
silent aim distorts. fix41 caps them at 80% / 30% per trigger pull.

## What a client cannot do

* Fake damage → real damage: damage is applied server-side from the shooter's
  `wpShootInfo` + hit report. Writing HP in client memory only moves the local
  HUD bar and desyncs the next snapshot.
* Hide the external process: the game cannot enumerate other apps on iOS, and a
  data-only kernel exploit leaves no syscall trace in the game's own process.
  The remaining exposure is statistical, not forensic.

## 2026-12-08 — extmod counters removed

The `vm_extmod_statistics` watch/zero machinery is gone (`cofi_extmod_resolve`,
`cofi_extmod_zero_for_task`, `cofi_extmod_watch_task`, `cofi_extmod_log_watch`
and every call site). Zeroing a monotonic counter is itself a tamper signal, and
the watch was one kernel read plus a log line per tick on the UI thread. Since
the external never takes a task port and never calls `vm_read`/`vm_write`, the
counters stay at zero by construction, so there is nothing left to manage.
