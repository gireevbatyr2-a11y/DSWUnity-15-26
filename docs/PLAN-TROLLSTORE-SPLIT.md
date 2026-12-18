# План: два трека по способу установки (от базы fix245 / c3f7f95)

База отката: коммит `c3f7f95` (fix245), CI run `50342739992`.
IPA базы: `releases/BlackSword-2026-12-18-fix245-baseline.ipa`
arm64 `FC41F332-8489-3A40-9F55-8D36F40F74DA`, arm64e `8FCDB72D-EF48-38FB-A884-EF287EDAC13A`.

На этой базе **нет ни одной записи в ядро ради песочницы**: `kSandboxSurgeryEnabled = false`,
`patch_sandbox_ext` выходит сразу. Отсюда отсутствие паники.

## Факт, на котором держится разделение

TrollStore (opa334, README): поддерживаемые версии — **14.0b2 – 16.6.1, 16.7 RC (20H18), 17.0**.
TrollStore сохраняет **произвольные entitlements** бинаря (`ldid -S<plist>` при сборке, при установке
он переподписывает фейковым корневым сертификатом и entitlements не теряет).

Наши entitlements (`Cofi/TrollStore.entitlements`) уже содержат:
`platform-application`, `com.apple.private.security.no-sandbox`, `no-container`,
`storage.AppBundles`, `system-application`, IOKit-исключения.

Значит: на TrollStore-версиях приложение стартует **без песочницы**, и:

- `sandbox_unsandboxed_fastpath()` проходит (пишет `/var/mobile/.cofi_sbx_probe`) → эскейп не нужен;
- `SBSAccessibilityWindowHostingController registerWindowWithContextID:atLevel:` регистрирует окно
  из нашего процесса → **оверлей поверх игры без угонов SpringBoard**.

## Трек A — TrollStore-версии (15.0–16.6.1, 16.7 RC 20H18, 17.0)

1. Проба записи в `/var/mobile` в начале цепочки. Успех → все ветки песочницы пропускаются.
2. Оверлей: `ESPMenuLocal` + `HUDMainWindow`-рецепт, уровень `10000010`,
   `ESPMenuPassthroughView`, `_isSystemWindow/_isWindowServerHostingManaged/_isSecure`.
3. Угон SpringBoard (`renew.sbChannel`) — выключен, оставлен только как резерв.
4. Никаких записей в `l_perpolicy`, `extension_set`, `MAC Labels`.

## Трек B — всё остальное (16.7.x без RC, 17.0.1–17.7.x, 18.0–18.7.1, 26.0–26.0.1)

Здесь приложение в песочнице, и оверлей поверх чужого приложения без выхода из песочницы невозможен.
Правила для этого трека:

1. **Никогда не писать в общие слоты меток.** Слот `l_perpolicy[]` держит `struct sandbox_label *`;
   запись туда указателя на `extension_set` — это type confusion, порча соседнего объекта в зоне
   `MAC Labels` и паника `zalloc.c:1282`. Именно это дала fix246.
2. **Менять только объекты, которыми владеем мы.** Путь lara (`ios16_sbx_escape`):
   выдать себе реальный extension через `sandbox_extension_consume_file`, затем переписать данные
   **своего же** ext-узла (meta/флаги/путь), а не чужого. Ядро само сделало узел консистентным.
3. Проверка результата — реальный `open()`/`unlink()` по целевому пути, иначе считаем, что эскейпа нет.
4. Если проверенного эскейпа нет — ESP продолжает работать (kernel r/w от него не зависит),
   оверлей доступен только пока наше приложение на переднем плане.

## Как получаем оффсеты (обязательное правило)

Никаких «взял из донора и поверил». Для каждой сборки:

1. `ipsw download ipsw --device <dev> --build <build> --kernel` — только kernelcache, range-запрос.
2. `ipsw kernel syscall|mig` — имена с адресами (`proc_info`, `task_info`, ...).
3. `ipsw macho disass --fileset-entry com.apple.kernel --vaddr <addr>` — иммедиаты в инструкциях
   и есть оффсеты полей.
4. Сверка с `docs/kb/xnu/<tag>/*.h` (исходники XNU той же ветки) как вторым источником.

Уже подтверждено из `20G75`: `p_list.le_next = 0x0`, `p_pid = 0x60`
(`proc_info`, `0xfffffff008252288`).

## Порядок работ

1. База fix245 — эталон, из неё ничего не выкидываем.
2. Трек A: довести до конца (проба, оверлей, отключённый хиджек). Сборка и проверка на устройстве.
3. Оффлайн: вывести оффсеты для 15.x / 17.x / 18.x / 26.x из кернелкешей и сверить с таблицей.
4. Трек B: только после п.3 и только по правилу «свои объекты».
