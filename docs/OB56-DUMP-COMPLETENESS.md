# OB56 (FreeFire 1.135.1) dump — completeness audit

Verified 2026-12-16 on `/tmp/ob56` (`UnityFramework` 207,300,128 B thin arm64,
`global-metadata.dat` 58,856,920 B, metadata version 31).

## Ground truth (parsed straight from global-metadata.dat, no dumper)

| table | entries | struct size |
|---|---|---|
| typeDefinitions | **44 575** (index 0..44574) | 88 B |
| fields | **499 018** | 12 B |
| methods | **342 788** | 40 B |
| images | 62 | — |

Method-definition stride was proven empirically, not assumed: reading the
methods table at 32/36/44/48 B yields 2–22 % plausible `(nameIndex,
declaringType)` pairs, at **40 B it is 100 %** (20 000/20 000 sampled).

## Dumper outputs (`out6/`)

| file | size | content |
|---|---|---|
| `dump.cs` | 82 614 221 B | **44 575** `// TypeDefIndex:` blocks — every metadata type, none skipped |
| `dump.cs` | — | 263 056 field offsets (`// 0x…`), 335 166 `// RVA:` lines |
| `script.json` | 165 878 373 B | 604 318 method entries, **0** with `Address: 0` |
| `il2cpp.h` | 123 688 051 B | full struct header |
| `stringliteral.json` | 4 339 461 B | literals |
| `DummyDll/` | — | generated assemblies |

Run log (`dmp6.log`): `Dumping… Done! / Generate struct… Done! / Generate
dummy dll… Done!` with **zero** `ERROR:` lines.

Reproducible: a second run into `/tmp/repro` is byte-identical
(`dump.cs` md5 `284070a59a9ddd50289d0efefbd9401b`, `script.json`
`1b2938bfb2e0674975a069758d8a9ba2`, `stringliteral.json`
`9d31c116eff1c148a920321f29527bc1`).

## SQLite (`dump56.sqlite`) vs `dump.cs`

43 954 classes / 261 502 fields / 335 137 methods.
Full re-parse of `dump.cs` and diff against the DB: **0 classes missing,
0 offsets mismatched**. The DB is a lossless index of `dump.cs`.

The DB has fewer fields than the metadata on purpose: `dump.cs` prints
`const` and `static` fields without an offset (no instance slot exists).
Example — `Player`: 1 894 field lines, 1 785 with `// 0x`, 109 const/static;
the DB holds exactly the 1 785.

## Dumper matrix (why only one build works)

| build | result |
|---|---|
| `dumper.zip` → stock Il2CppDumper 6.7.46 | reads 36-byte v31 methodDef (upstream has `returnParameterToken` but not `unknown24`) → **50 × `ERROR: Some errors in dumping`**, dump.cs truncated to 913 lines |
| `ob56/dumper.zip` → `ob50-dumper` (tien0246 FF fork) | rejects v31 (`version > 29`). After patching the version gate, the 40-byte methodDef and a CodeRegistration override it *does* dump, but its `PlusSearch` picks `0xb10bde8` instead of `0xb10bdd8` and its `Il2CppDecompiler` throws `IndexOutOfRangeException` after 80 classes → unusable for this build |
| 6.7.46 + `tools/il2cppdb/v31-methoddef-40b.patch` (`/tmp/i2c/build`) | **clean**, all outputs, md5-stable across runs |

Correct registrations for this binary (both dumpers agree):
`CodeRegistration = 0xb10bdd8`, `MetadataRegistration = 0xb287310`.

## What is *not* in any dump

`fields.offset` is per declaring class and mixes static fields into the same
numbering; inherited instance fields appear only in the declaring class
(`Player+0x70` = `ReplicationEntity.m_PRiDataPool`). Getter disassembly
remains the final authority for any offset that matters (see fix185).
