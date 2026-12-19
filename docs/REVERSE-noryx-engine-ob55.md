# NoryxEngine.dll (OB55) — static reverse

Sample: `NoryxEngine.dll`, 8 292 352 B, PE32+ x64 DLL, imagebase `0x180000000`,
MSVC, no packer (.text entropy 6.50). ImGui + D3D11 overlay, WinHTTP/WinINET
(licence re-check), WS2_32 (`WSASend`/`WSASendTo`/`sendto` hooks),
`dbghelp`, `bcrypt`.
3947 functions (`.pdata`), 353 616 decoded instructions.

## Architecture

1. Injected into **`HD-Player.exe`** (BlueStacks) by `NoryxLauncher.exe`
   (`LoadLibraryA` remote thread).
2. `IL2CPP locator` finds the Android guest: `HD-Adb.exe`/`adb.exe` next to the
   emulator exe → `adb devices` → V7A package PID → `libil2cpp.so` base from
   the guest maps. Log tags: `IL2CPP locator | V7A detected | package=… pid=…`,
   `libil2cpp.so base resolved: …`, `IL2CPPWORKER started | tid=…`.
3. Guest memory is read through BlueStacks' VMM
   (`IL2CPP maps method=bstk-su`, `VMM_CAPTURE_SELF_TEST`), i.e. the cheat reads
   the Free Fire process inside the VM from the host.
4. Rendering: D3D11 present hook + ImGui (`DX11 BeginFrame`, `##Menu`, etc.).
5. `[Noryx C2SManipulator] module ready (signature learning on shoot windows,
   mutation off by default)` — outgoing packet rewriter (`WSASend`/`sendto`).

## Memory model (OB55)

```
localPlayer  = *(game + 0x500-ish chain)         // "LOCAL PLAYER connected | localPlayer=0x%08X"
lp + 0x60            Vector3 world position      // read/write, 12 bytes
lp + 0x344           component A
lp + 0x500           component B  (weapon/character controller)
component + 0x1C8    fire interval (float)       // FastFire writes 0.3
component + 0x24     speed / interval field      // SpeedRun lerps to 0.05
component + 0x4C     recoil / freeze field
lp + 0x348           cc   (logged by DP)
lp + 0x14E8          physx (logged by DP)

entity + 0x4B0  -> +0x8 -> +0x8 -> +0x20  -> transform
transform + 0x60     Vector3 world position      // Down Enemy writes here
```

`rootOff=0x4B0` is the constant the engine logs in `DP NEW_OFFSETS`.

## Feature registry (keys → label)

`fast_medikit, double_gun, mira_bonita, night_mode, fake_damage,
invisible_player, vision_hack, vision_360, up_player, down_player,
down_enemy, under_player, sabor_tela_parada, speed_lite, speed_run,
speed_x99, no_clip, pull_enemy, magnet_lite, teleport_base, tele_kill,
teleport_wall, teleport_waypoint, no_reload, no_recoil, fast_fire,
glitch_fire, fast_switch, bug_mira, scope_sniper, sniper_fast_switch,
sniper_aim, fix_lag, flush_lag, freeze_time, kill_fix_lag, fly_hack,
wallhack_arch, ghost, ghost_sync, underground, camera`

Config bools live at `0x7C1700…0x7C1858` (8-byte records; `+0` enabled,
`+5` armed).

## Implemented writers (verified in code)

### Down Player — `0x79a5e` (tick), `0x79770` (write)

```c
if (lp <= 0x1000) return;
vec3 p; read(lp + 0x60, &p, 12);      // 0x9d340
if (!finite(p)) return;
float targetY = p.y - 0.9f;           // const 0.9
g_lp = lp; g_targetY = targetY; g_active = 1;
log("DP NEW_OFFSETS cc=0x%08X physx=0x%08X rootOff=0x%03X", *(u32*)(lp+0x348), *(u32*)(lp+0x14e8), 0x4B0);
log("DP CAPTURE lp=… pos=(%.6f,%.6f,%.6f) targetY=%.6f");
for (int i = 0; i < 2; i++) { write_vec3_y(lp + 0x60, targetY); sleep(1); }
```

`0x79770(lp, y)` re-reads `lp+0x60`, rejects NaN, writes 12 bytes back.

### Down Enemy — `0x7a9aa` (tick), `0x7a630` (write), `0x7a400` (restore)

```c
if (game_state != 1) restore_all();
if (!read8(lp + 0x58C))  /* not in fire window */ restore_all();   // "DE FIRE_END"
if (!select_target(&ctx)) restore_all();                          // "target_lost"
if (target != g_prev) { restore_all(); log("DE TARGET entity=… distance=…"); }
de_write(target);

de_write(e):
  a = read32(e + 0x4B0);  if (a <= 0x1000) return;
  a = read32(a + 0x8);    if (a <= 0x1000) return;
  a = read32(a + 0x8);    if (a <= 0x1000) return;
  t = read32(a + 0x20);   if (t <= 0x1000) return;
  p = read_vec3(t + 0x60);
  if (!entry) { entry = {entity, originalY=p.y, transform=t}; log("DE CAPTURE …"); }
  desiredY = entry->originalY - 0.9f;            // same 0.9 as DP
  if (fabs(p.y - desiredY) <= 0.2f) return;      // epsilon
  p.y = desiredY;
  ok = write(t + 0x60, &p, 12);
  log("DE WRITE entity=… matrix=… desiredY=%.6f ok=%d");
```

`DE RESTORE_*` iterates the stored list and writes the original Y back.
`downValue` is logged as `-0.9`.

### Fly Hack — inside `0x7aeb0` (same transform chain as DE)

Reads `lp+0x4B0 → +8 → +8 → +0x20`, takes the transform, writes
`transform+0x60` Y toward `targetY` (`FLY CAPTURE/BEFORE_WRITE/AFTER_WRITE`).
On disable: `FLY DISABLE` and restore.

### Fast Fire — `0x13e990`

```c
if (!on) { write32(g_saved_lp + 0x1C8, g_saved_interval); return; }
if (game_state != 1) return;
comp = read32(lp + 0x500);
cur  = read_f32(comp + 0x1C8);
if (!(cur > 0.05f && cur < 10.0f)) cur = 1.0f;   // sanity clamp
g_saved_interval = cur; g_saved_lp = lp;
write_f32(comp + 0x1C8, 0.3f);                   // <- the actual cheat value
```

### Speed Run — `0x13f1f0`

```c
dt = (now - last);  t = dt * 1e-6f;              // seconds
if (!(t > 0) || t > 0.5f) t = 0.016f;
k = min(1.0f, t * 14.0f);
newVal = orig + (0.05f - orig) * k;              // lerp toward 0.05
write_f32(cc + 0x24, newVal);
```

### Sabor Tela Parada (screen freeze) — `0x13fd90`

Writes `(lp + 0x344) + 0x4C` (0 on disable), then `rbx+0x50/0x58/0x4C`.

### Teleport Wall / Waypoint — `0x13f5c0`

Entity chain `0x4B0→8→8→0x20`, then `write(transform + 0x60, vec3)`.

### SpinBot360 — `0x140040`, FastMedikit — `0x13ecc0`

Both drive `lp+0x500` component fields; SpinBot uses `exploits.SpinBotSpeed`.

### No Recoil / No Reload

Not separate writers: the flags are packed into the `C2SManipulator` packet
blob (`0x988ce` region, 0x280-byte buffer, `no_recoil`/`no_reload` bytes) and
applied on the outgoing-shot path.

## Features present in UI but with no writer in this build

`under_player`, `up_player`, `underground`, `wallhack_arch`, `fake_damage`,
`invisible_player`, `night_mode`, `vision_360`, `vision_hack`, `tele_kill`,
`pull_enemy`, `magnet_lite`, `ghost`, `ghost_sync`, `no_clip`, `camera`.
Their config bytes are referenced only by the settings loader (`0xc1920`),
the menu (`0xc3710`) and the feature list builders (`0xe9cc0`, `0xea1af`,
`0xea9d0`) — no memory writer, no log tag. Treat them as stubs in this build.

## Notes vs our OB56 line

- The engine is fully **external-memory based** (VMM reads of the guest), no
  injection into the game itself — same class of access we get from kernel r/w.
- Its "Down Player"/"Down Enemy" trick is exactly the divergence trick: shift
  the transform Y by 0.9 m and restore on exit. Both are visible in the game's
  own position stream — the server sees a 0.9 m jump per toggle.
- FastFire writes a fixed 0.3 s interval, not a scale. Our OB56 slider on
  `PlayerAttributes+0x260` is the same idea with a multiplier and a restore.
- OB55 field map here (`lp+0x500` → `+0x1C8` fire interval, `+0x24` speed,
  `+0x4C` recoil/freeze) is the OB55 analogue of our `PlayerAttributes`
  block; do not copy these offsets into the OB56 build.
