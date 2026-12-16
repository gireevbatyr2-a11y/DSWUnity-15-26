# FreeFire 1.135.1 (OB56) dump — 2026-12-16

Extracted from the installed `FreeFire.app` (CFBundleShortVersionString 1.135.1,
build 2019121487) on iPhone13,2 / iOS 16.6 (20G75).

| file | what |
|---|---|
| `UnityFramework.bin.gz` | thin arm64 `UnityFramework.framework/UnityFramework`, 207 300 128 B, `__TEXT` vmaddr 0 → RVA == file offset |
| `global-metadata.dat.gz` | matching IL2CPP metadata, 58 856 920 B, metadata v31 (40-byte Il2CppMethodDefinition) |
| `dump.cs.gz` | Il2CppDumper 6.7.46 + `tools/il2cppdb/v31-methoddef-40b.patch` |
| `script.json.gz` | same run (methods + RVAs) |
| `il2cpp.h.gz` | same run (header dump) |
| `stringliteral.json.gz` | string literals |
| `DummyDll.tgz` | `DummyDll/` from the same run |
| `dump56.sqlite.gz` | `tools/il2cppdb/build.py` index of `dump.cs` (classes / fields / methods) |

Restore:

```
gunzip -c dump.cs.gz > dump.cs
gunzip -c dump56.sqlite.gz > dump56.sqlite
gunzip -c UnityFramework.bin.gz > /tmp/UF.bin     # ufre.py expects this path
```

Offsets verified against this dump for the 1.135.1 table:

| constant | value | evidence |
|---|---|---|
| `PlayerInventoryManager` | `0x7C0` | `Player.GetInventoryManager` → `ldr x0,[x19,#0x7c0]` |
| `InventoryItemOnHand` | `0xA0` | `0x5fcf998` → `ldr x0,[x19,#0xa0]` |
| `WeaponRepItem` | `0x608` | `LLKBKJNHFAO.DLDJFMBHDPP` (`UGCWeaponRepItem`) |
| `WeaponFireInterval` | `0x208` | `UGCWeaponRepItem.<FireInterval>k__BackingField` |
| `WeaponRepeatFireInterval` | `0x230` | `UGCWeaponRepItem.<RepeatFireInterval>k__BackingField` |
| `WeaponGunFeelProfile` | `0x328` | `LLKBKJNHFAO.LFAHJNMAECL` (`WeaponGunFeelProfileData`) |
| `GunFeelEnableRecoil` | `0x214` | `WeaponGunFeelProfileData.enableRecoil` |
| `GunFeelEnableVisualRecoil` | `0x215` | `enableVisualRecoil` |
| `GunFeelEnableLegacyCameraShake` | `0x217` | `enableLegacyCameraShake` |
| `GunFeelEnableSpread` | `0x21A` | `enableSpread` |
| `PlayerAimInfo` (primary) | `0xF18` | `Player.get_LastAimingInfoFromWeapon` → `ldr x0,[x19,#0xf18]` |
| `PlayerAimInfoAux` | `0xF20` | `get_LastAuxAimingInfoFromWeapon` → `ldr x0,[x19,#0xf20]` |
| `PlayerFollowCamera` | `0x710` | `Player.NPIGAIENJIN` (`FollowCamera`) |
| `CameraGunFeelSpring` | `0x48` | `CameraControllerBase.DKFLBLHJDNJ`, used by `StartGunFeelSpringRecoil` |
