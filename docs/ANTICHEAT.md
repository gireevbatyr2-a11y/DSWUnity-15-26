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
