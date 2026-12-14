# Plan — magnet, ESP freeze, Ghidra (2026-12-14)

## 0. Done in this pass

| # | item | state |
|---|---|---|
| 1 | Long Range removed (controller, pref, tick, Settings, both menus) | done (fix153) |
| 2 | `dump.cs` → offset reference (`docs/OB55-DUMP-MAP.md`, `tools/dumpmap/extract.py`) | done (fix154) |
| 3 | Magnet moves the entity root, Y from the enemy, 30 m/s cap | done (fix154) |
| 4 | Every camera-projection failure names itself (`[PROJ] fail=…`) | done (fix155) |
| 5 | Ghidra runs on GitHub, pulls the binary from the dump branch itself | done (workflow live) |

## 1. Magnet — what it is now

Target point:

```
target.xz = camera.xz + aimDir.xz * horizontalDistance(camera, enemy)
target.y  = enemy.y            // never the aim ray's Y
```

Write:

```
enemy + 0x58 (Entity.m_CachedTransform) → TransformAccess slot
local = inverse(parentWorld) * target      (parent chain walked, as before)
```

The game itself moves entities the same way: `Entity.set_Position`
(`0x6B49E10`) resolves the transform through vtable slot `0x1e8`, and
`Player.ForceMoveByClientHit` (`0x562D798`) / `APICCTTeleport` (`0x562BBD0`)
both tail-call `Transform.set_position` (`0x6D47D90`).

Reading `[MAGNET]` after the next device run:

- `persist=N/M` close to 1 → the game is not overwriting our value;
  the pull works and only the *target* needs tuning.
- `persist` low → the game rewrites the root every frame; the next step is the
  game's own path (`ForceMoveByClientHit` semantics, i.e. also touching the
  character controller), not a faster write loop.
- `engine=` far from `target=` while `back=` follows `target=` → the renderer
  reads a different transform than the one we write (fallback: the bone path).

## 2. ESP freeze (`packet=FAIL`)

`buildDrawPacket` returns NO when `FindCameraProjection` fails; the overlay then
keeps the last packet, which is what looks like a freeze. fix155 makes the
failure explicit:

```
[PROJ] fail=<inputs|camera-ptr|camera-read|frozen-matrix|anchor-drift|
             anchor-drift-grace|locked-invalid|distortion|structural|
             calibrating|no-candidate|lock-unproven> cam=… alt=… match=…
```

Next step is mechanical: one device run, read `[PROJ]`, then

| reason | fix |
|---|---|
| `frozen-matrix` | 2-frame drop is too eager: require 3 frames or a real view delta |
| `anchor-drift` | re-baseline the anchor instead of dropping after 10 frames |
| `distortion` | extend the neutral-publish grace from 4 frames to ~15 |
| `no-candidate` / `calibrating` | candidates are scoring below 4.0: log the top score and offset |
| `camera-ptr` / `camera-read` | camera object changed → re-arbitrate immediately, not after 90 frames |

Also: `[RDIFF]` writes ~80 log lines/s during bursts. That is file I/O on the
ESP path; it should be off by default in a shipped build.

## 3. Ghidra

`.github/workflows/ghidra.yml`:

- fetches `dump/ob55/UnityFramework.bin.gz` and `script.json.gz` from
  `dump/ob55-20261207` with `GITHUB_TOKEN` (works for private repos),
- installs Ghidra 11.3.2 + JDK 21,
- runs `Targeted.java` (decompile by il2cpp RVA, no analysis needed) and
  `Export.java` (decompile by method-name regex over the analysed program),
- uploads `ghidra-out/`.

Runs on any push that touches `tools/ghidra/**`, or manually with
`rvas=0x...,0x...` / `symbols=...` inputs. Default analysis budget is 10 min
(a run must not block a build) — and it does not need more: the decompiler
works on a no-analysis import, verified in run 49381872442. Setup, the three
headless traps and the first decompiled functions:
`docs/RE-2026-12-14-ghidra.md`.

Local: same thing works from a Linux box —
`MAXMEM=8G RVAS=0x... OUT_DIR=./out analyzeHeadless ./proj ob55 -import UnityFramework.bin -noanalysis -postScript Targeted.java`.

## 4. Order of work from here

1. Device run → `[PROJ]` + `[MAGNET] persist` tell us which of the two is
   broken and why. No code guesswork before that.
2. Magnet target tuning (distance / height) once persistence is proven.
3. `[RDIFF]` off by default.
4. Ghidra full sweep for `PlayerAttributes`/`Player` methods that the dump map
   shows but we do not call yet (`SetAimRotation`, `GetMeshBounds`,
   `SetForceMoveVelocity`).
