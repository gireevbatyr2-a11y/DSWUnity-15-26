# Free Fire OB55 (1.132.1, iOS arm64) — full Il2CppDumper dump

Generated 2026-12-07 with `ob55-console` (tien0246 fork of Il2CppDumper GUI,
.NET 8) from the uploaded `FreeFire.app` bundle:

- binary: `Frameworks/UnityFramework.framework/UnityFramework` (208,648,544 B,
  arm64 Mach-O, NLIST_OUTOFSYNC_WITH_DYLDINFO — memory-extracted build)
- metadata: `Data/Managed/Metadata/global-metadata.dat` (56,666,136 B,
  magic `0xFAB11BAF`, version 31, **not** encrypted)

## Contents

| file | size | what |
|---|---|---|
| `dump.cs` | 79 MB | classes/fields/methods with RVA offsets (raw) |
| `il2cpp.h.gz` | 5.7 MB | C header for IDA/Ghidra (`gunzip` → 126 MB `il2cpp.h`) |
| `script.json.gz` | 13 MB | 401,615 ScriptMethod + ScriptMetadata + string/addr tables (`gunzip` → 162 MB) |
| `stringliteral.json` | 4.1 MB | 49,601 string literals (raw JSON) |
| `DummyDll/` | 58 files | dummy assemblies for dnSpy/ILSpy |
| `FreeFire-OB55-full-dump.zip` | 65 MB | everything above in one zip |

## Notes

- Type names are obfuscated (BEADLMGGGGL-style) — normal for FF; grep
  `stringliteral.json` and native strings for real anchors.
- Some methods have `RVA: -1` (abstract/generic stubs) — expected.
- Anti-cheat surface located so far in metadata: `ffantihack.AntihackSDKManager`,
  `OneSDKTss` (TssSdt* types), `NeedffantihackEmulatorCheck`,
  `Proto_EMULATORCHECK_NTF`, `ErrCode_EMULATORCHECKFAILED`, DataDomeSDK,
  AppsFlyer `isJailBroken`, `DCAppAttestService`, `GGP_getFFSecurityInfo`.
  See `docs/BUGJOURNAL.md` BUG-056/BUG-057 for the detection-model context.
