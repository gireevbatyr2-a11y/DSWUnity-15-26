# ANTIDETECT — why the writes get flagged and the write policy that fixes it

Date: 2026-12-10. Scope: the silent-aim / write-path lane (this branch).
The overlay lane lives on `fix/panic-20261209-resetcounter` (fix45–fix71) — see
`docs/HINTS-FOR-OVERLAY-AGENT.md` for that lane.

## 1. Who can actually see what

There are exactly three observers of our writes:

1. **The game process itself (client-side native anti-cheat).** Free Fire's
   Tss/ffantihack stack lives in UnityFramework (native, not IL2CPP). From the
   OB55 dump:
   - `TssSdt*` slots (`TssSdtIntSlot`/`FloatSlot`: `m_value[]` XOR `m_xor_key`,
     rolling `m_index`) protect *scalar stats* (currency, ammo, HP-like
     values). A plaintext kernel write to a Tss-protected field desyncs the
     XOR stream and is detected on the next `GetValue()`. **Our ray writes do
     not touch Tss fields** — `CGKJLKPMGDJ` (aim-info) keeps plain `Vector3`
     fields (start 0x28/0x4C, dir 0x34/0x40, scatter 0x5C). So Tss is not the
     leak.
   - What the client CAN see is *value-level* nonsense: a `RayDirection` that
     points 90° away from `PlayerAimRotation` for hundreds of ms, or a
     `Scatter` that is 0.0 while the weapon state says otherwise. The
     `ffantihack.MHJKABKLFEB` anomaly enum has an explicit `Rotation = 1`
     anomaly type, and the string table carries
     `@Match.RunOneFrame(): Hacker Detected...` — an in-match client-side
     check that force-ends the match and reports. Aim/rotation consistency is
     exactly its lane.
2. **The server (replay/statistical validation).** FF hit registration is
     client-authoritative for the ray, but the server records every shot with
     the client's view rotation stream and validates post-hoc (head-shot rate,
     ray-vs-view divergence, distributions). A player whose every bullet
     lands on an enemy head while the recorded view pointed at a wall is
     flagged by statistics, not by memory inspection. The ban wave "for
     writes" is this: the written ray creates shots that diverge from the
     view stream.
3. **Kernel-level observers.** extmod counters (fix23u ground truth: only 6
   task_for_pid/thread_creation counters exist, all zero under kernel-rw),
   mach port tables, sandbox state. Nothing there reports memory writes.
   This channel is clean.

## 2. Root cause of the current bans (fix68 silent, donor 21ea69f)

The donor model writes an unnormalized `dir = aim - origin` that can deviate
from the game's own sampled ray by up to 90°+ (the 45° gate only *rejects*;
it never *limits*). Three detectable artifacts:

1. **Divergence magnitude**: shots whose recorded ray is >45° from the view
   stream are the definition of an aimbot in replay analysis. The gate's
   rejection means "no correction that bullet", not "plausible bullet".
2. **Value churn**: up to 32 writes/burst × 60 Hz rewrites the same field
   with slightly different vectors ~2k times/s. Any checker diffing the field
   sees constant external mutation even between shots.
3. **Residue**: our ray stays in memory until the game's next shot overwrites
   it (~100 ms for an AR). During idle-after-fire the field points at an
   enemy head while the camera moved on — the cheapest possible check.

## 3. The write policy (what `docs/snippets/WriteSilentDir_stealth.mm` implements)

Order of operations per write:

1. Compute the lead-corrected `dir` exactly as the donor does (4-iteration
   extrapolation, velocity fuse — keep; that math is what makes hits land).
2. **Cone clamp, not reject**: measure the angle between `dir` and the game's
   current ray (both normalized). If the angle exceeds `kConeMaxDeg`
   (default 8°), rotate `dir` *toward* the current ray so the result sits
   exactly on the cone edge (Rodrigues rotation around
   `normalize(cross(cur, dir))`). The written ray is then always within 8° of
   what the game itself sampled — server-side this reads as recoil/drag,
   client-side a rotation-consistency check passes at 8° (real players drag
   5–10° between sample and shot). Bullets still connect because the target
   lead is preserved along the clamped direction for close/medium range.
3. **Jitter**: add a per-write random yaw/pitch perturbation ≤
   `kJitterDeg` (0.6°) before writing. Two consecutive shots never carry a
   bit-identical direction; the distribution matches natural spread.
4. **Miss budget**: when the pre-clamp deviation exceeds `kMissDeg` (2.5°),
   skip the correction for that write with probability `kMissRate` (0.12).
   The server must see misses; a player whose every corrected bullet lands
   while dragging across a smoke screen is statistically loud. The skipped
   write is just "this bullet is the game's own".
5. **Rate limit**: ≥ `kMinWriteIntervalMs` (3 ms) between actual field
   writes. The game samples the ray once per shot; anything faster is churn
   with zero benefit. Fire-window bursts shrink from ~2k/s to ~300/s.
6. **End-of-fire restore**: snapshot the game's ray on the first write of a
   burst; when firing ends, write the snapshot back once. Residue window
   after the last shot drops from "until next shot" (~100 ms of firing
   cadence, infinite if fire stops) to one write. Restore is skipped when the
   snapshot is older than 2 s (the field may have been legitimately rewritten
   by a mode switch; writing a 2 s old ray is worse than the residue).

## 4. What NOT to write (hard rules)

- Never zero `HitInfoScatter` (0x5C). Scatter is a weapon-state field the
  game maintains per-bullet (bloom). A constant 0.0 is a standing anomaly;
  the donor builds already ship `kWriteScatter=false` — keep it false.
- Never write `AimRotation` (the view quaternion). That is the one field the
  server mirrors 1:1 in the view stream; touching it breaks every
  consistency check at once. Silent aim corrects only the ray.
- Never write the 0x28/0x34 "canonical" pair in `CGKJLKPMGDJ` — fix59 proved
  it corrupts unrelated consumers, and each extra written field multiplies
  the anomaly surface. Primary ray (0x40) only.
- Never write while not firing (fix24 rule, still correct): idle writes are
  integrity mismatches against the player's view rotation with no shot to
  justify them.

## 5. Left to verify on device

- The `[SILENT]` log gains `dev=<deg> pre=<deg> miss=<n> rest=<n>` fields:
  `dev` = post-clamp deviation (must stay ≤ 8.0), `pre` = pre-clamp deviation
  (tells how often the clamp engages; if pre > 30° constantly the aim mode is
  pointing at targets outside plausible drag range), `miss`/`rest` counters.
- If bans persist with the policy active, the next suspect is hit *position*
  (headshot-only distribution) — switch `aimPos` to body/chest for a control
  session before touching the transport again.

## 6. OB55 reverse findings (this branch, 2026-12-10)

- `CGKJLKPMGDJ` (the aim-info object behind slots 0xE50/0xE58) is an
  ObjectPool'd ray-descriptor, not a plain struct: fields
  `0x28 HPCOJHGFEEG` (start), `0x34 DOJDNHCGFGK` (dir), `0x40 HLDECMJFKJK`
  (ray), `0x4C EKPLMDDKOGB` (impact), `0x64 DKPDBLLJEAA` = enum
  `LKOOALMKJND {Default=0, Head=1, Body=2}` (declared hit zone).
  Any checker that walks this object sees our 0x40 write next to the game's
  own 0x34 dir — they must agree within spread; that is exactly what the
  cone-clamp in section 3 enforces.
- Client-side kill switch: string literal `@Match.RunOneFrame(): Hacker
  Detected...` (stringliteral @0xBC44E18) — the in-match ffantihack verdict
  path inside `Match.RunOneFrame`. A triggered client check does not need the
  server; it ends the match locally and reports via GGP.
- `ffantihack.MHJKABKLFEB.NABHOBAFLPJ { Rotation = 1, ... }` — anomaly type
  enum with Rotation as the first anomaly: view-rotation consistency is a
  first-class client check. Silent-aim rays that diverge from
  `PlayerAimRotation` (0x614) are its exact target.
- `ffantihack.DKPDEMLPNOE` collects per-report flags
  (`DCGBGHDEEIJ` Dictionary<string,bool>) and `MHJKABKLFEB.DHEHFAGCCDM`
  ships `ReportGGPInfo` (proto: is_report_to_ggp, ggp_url, ut_flag,
  gin_token, ...) — the report transport. Neutralizing these fields is
  pointless (server recomputes); the only winning move is not producing
  anomalies in the first place.
- `TssSdtInt/Float/Long` slots store `m_value[]` XOR `m_xor_key` + rolling
  `m_index` (TssSdtIntSlot @ dump.cs:24628). Values routed through Tss
  CANNOT be forged by plaintext kernel writes — the getter decrypts from the
  XOR stream and a raw write desynchronizes it (instant anomaly). Only write
  fields the game itself reads/writes as raw memory (HitInfo ray is raw;
  ammo/currency/score are Tss-routed).
- Server-side: `AccountHackerTagInfo { hacker_tag, hackerpool_time,
  ban_type }` + `GuildWarHackerPunishNtf` — bans are tag-based pools with
  delayed punishment windows, consistent with the observed
  "played fine, banned later" pattern. Statistical/replay validation, not
  per-shot detection.
