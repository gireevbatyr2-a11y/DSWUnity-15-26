# База знаний: iOS / iPhone (источники, которые реально используем)

## Исходники ядра (ground truth по структурам)

Локально в `docs/kb/xnu/<tag>/`: `proc_internal.h`, `task.h`, `thread.h`, `ucred.h`, `filedesc.h`.

| Тег | Ветка | Покрывает |
|---|---|---|
| `xnu-8796.141.3` | 16.x | 16.0–16.7.x |
| `xnu-10002.81.5` | 17.x | 17.0–17.7.x |
| `xnu-11215.81.4` | 18.0 | 18.0–18.3 |
| `xnu-11417.140.69` | 18.4+ | 18.4–18.7.1 |
| `xnu-12377.121.6` | 26.x | 26.0–26.0.1 |

Полный список: https://github.com/apple-oss-distributions/xnu/tags

## Прошивки и кернелкеши

- `ipsw` (blacktop): https://github.com/blacktop/ipsw — скачивание, парсинг MH_FILESET,
  `kernel syscall`, `kernel mig`, `macho disass`, `kernel kexts`, `kernel symbolsets`.
- ipsw.me API: https://api.ipsw.me/v4/device/iPhone13,2 — сборки и URL прошивок.
- appledb.dev: https://appledb.dev — какие сборки существуют для каких устройств.
- IPSW Downloads: https://ipsw.dev — зеркала.

## Эксплойт и примитивы

- `opa334/darksword-kexploit` — наш движок (сокет/inpcb/icmp6filt, syscall 336).
- `opa334/dopamine` — `Exploits/DarkSword/DarkSword.m` + `Exploits/kfd/Exploit/libkfd/info/dynamic_info.h`.
  Показывает, какие поля резолвятся на устройстве и что MAC-метки не трогаются.
- `felix-pb/kfd` — таблицы оффсетов 15.0–16.6.1, page-table геометрия 16K.
- `opa334/XPF` — парсер кернелкеша (у нас в `Cofi/XPF`).
- `opa334/TrollStore` — README: 14.0b2–16.6.1, 16.7 RC (20H18), 17.0; entitlements сохраняются.

## Установка и запуск приложений

- TrollStore: https://github.com/opa334/TrollStore (permasigned jailed app, CoreTrust bug).
- ios.cfw.guide — установка TrollStore по версиям.
- palera1n: https://palera.in — checkm8-устройства (A11 и старше), 15.0–18.x.

## Книги и справочники

- Jonathan Levin, *\*OS Internals, Volume I: User Mode* — Mach, BSD, launchd, entitlements.
- Jonathan Levin, *\*OS Internals, Volume II: Kernel Mode* — task/proc/vm_map, IPC, kexts.
- Jonathan Levin, *\*OS Internals, Volume III: Security & Insecurity* — AMFI, sandbox, codesign, PAC.
- *iOS Hacker's Handbook* (Miller, Blazakis, DaiZovi, Esser, Iozzo, Weinmann) — база по iOS-эксплойтам.
- *Practical Reverse Engineering* (Dang, Gazet, Bachaalany) — ARM/x86 реверс.
- Arm Architecture Reference Manual (ARMv8-A) — кодировки инструкций, нужны для сканера шаблонов.
- Apple Platform Security: https://support.apple.com/guide/security/welcome/web
- XNU docs: https://github.com/apple-oss-distributions/xnu/tree/main/doc

## Инструменты реверса

- `ipsw` (headless, скриптуется, работает в CI) — основной.
- Ghidra (открытый, есть headless `analyzeHeadless`) — второй.
- IDA Pro — только с легальной лицензией.
