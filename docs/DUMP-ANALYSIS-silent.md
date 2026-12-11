# OB55 dump analysis — the aim-info object (silent aim ground truth)

Source: branch `dump/ob55-20261207` (dump.cs 82 MB, script.json 169 MB,
global-metadata.dat, UnityFramework.bin.gz). Class definitions below are
verbatim from `dump/ob55/dump.cs`.

## The aim-info object is `CGKJLKPMGDJ` (TypeDefIndex 34207, dump.cs:1358738)

```
public class CGKJLKPMGDJ : ObjectPoolCallbackBase
  private static ObjectPool<CGKJLKPMGDJ> NOBLHPEGOIK;   // POOLED
  public GameObject JHAINOBIFMA;   // 0x18
  public Collider   JINDNOFABKB;   // 0x20
  public Vector3    HPCOJHGFEEG;   // 0x28  start
  public Vector3    DOJDNHCGFGK;   // 0x34  dir
  public Vector3    HLDECMJFKJK;   // 0x40  ray   <-- the field silent writes
  public Vector3    EKPLMDDKOGB;   // 0x4C  impact
  public int        OLGEMBBDBID;   // 0x58
  public float      CFIPDNFBKHK;   // 0x5C  scatter
  public int        GABPHAKNADH;   // 0x60
  public LKOOALMKJND DKPDBLLJEAA;  // 0x64  hit zone {Default=0,Head=1,Body=2}
  ...
  public static CGKJLKPMGDJ JFAMDJDLFHJ();          // get from pool
  public static void KNHLJENANKE(CGKJLKPMGDJ);       // return to pool
```

Matches `Cofi/Core/GameOffsets.h` exactly (HitInfoStartPosition 0x28/0x4C,
HitInfoRayDirection 0x34/0x40, HitInfoScatter 0x5C).

## Where it lives — `Player` (dump.cs:1216554)

`internal class Player : AttackableEntity, ..., IReusableObjectOwner, ...`
holds the current pointer at:
```
private CGKJLKPMGDJ FDMIEDDNCEC; // 0xE50  (primary)   = GameOffsets::PlayerLastAimInfo
private CGKJLKPMGDJ PKIOAMDCOPB; // 0xE58  (alt)
... DLBKPKGNOJC 0x16C0, DLFPABOOIIB 0x1840, APBANLDKIMI 0x1BA0, FNNNGKGHOMM 0x2338, GBLDHLLFKOL 0x23F0
public CGKJLKPMGDJ get_LastAimingInfoFromWeapon();   // the getter the game itself uses
```

## Root cause of the intermittent "sag" (why silent sometimes just stops working)

BOTH `Player` (IReusableObjectOwner) and `CGKJLKPMGDJ` (ObjectPoolCallbackBase)
are pooled/reused. The pointer at `Player+0xE50` is a *live handle* that the
engine swaps when it recycles an aim-info for a new weapon/player. A cached
`CGKJLKPMGDJ*` therefore goes stale; writes then land on a recycled object and
the shot reverts to the game's own ray — exactly the "works for a while, then
sags" symptom.

## What the code does now (fix68 baseline, restored)

`ResolveAimInfo()` probes all 5 slots (0xE50/0xE58/0x16C0/0x1840/0x1BA0), picks
the one whose `0x28` start vector changed most recently, with hysteresis.
`ForceWrite()` re-reads `Player+slot` EVERY call and only re-probes when that
slot's pointer went invalid — so pool recycling is partly handled. That is why
it works most of the time but still sags: the slot *choice* can lag the engine's
actual current slot, and a write that lands just before the engine recomputes
0x40 from 0x34 is overwritten.

## The real, stable fix to pursue (from the dump)

1. Mirror the engine getter: resolve via the same path `get_LastAimingInfoFromWeapon`
   uses (Player -> 0xE50) but **re-read it on every write with no slot hysteresis**
   for the PRIMARY slot; only fall back to alt/probe slots when 0xE50 is null.
   The engine's own reader is a single field read, not a "most-recently-changed"
   heuristic.
2. Write **both** `0x40` (ray) and `0x34` (dir) consistently (same normalized
   vector) so the engine's recompute of 0x40 from 0x34 produces the same ray —
   this removes the "overwritten between write and shot" sag. (fix59 avoided 0x34
   for *unrelated* consumers; the OB55 struct shows 0x34 is this object's own dir,
   so keeping 0x34 and 0x40 equal is correct for this object.)
3. Write the `0x64` hit-zone enum to the aimed zone (Head/Body) so the ray's
   declared zone matches, instead of leaving it stale.
These three are the "not-glued-with-tape" solution; they need a device A/B
(fix68 vs this) to confirm the sag rate drops.
