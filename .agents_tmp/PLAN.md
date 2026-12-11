# 1. OBJECTIVE

Две задачи, обе подтверждены последним логом (`chain-20261210-213810.log`):

1. **Оверлея нет.** HUD-процесс стартует и рисует (`stage=4 draw≈20k`), но
   `host=0` — окно не композитится, ESP на экране не видно.
2. **Антибан-«прорыв» не в сборке.** Silent по-прежнему пишет в память игры с
   огромным churn (`writes=241849 fails=45187 gate=90584306`), тогда как
   HID-snap (ноль записей) лежит только в ветке
   `fix/universal-ios17-26-sandbox-20261206` (3 коммита впереди локального
   клона), а stealth-политика записей — только как сниппет-инструкция.

Результат: IPA, в котором оверлей реально виден на 16.6, а аим работает либо
через HID без единой записи в память, либо через stealth-политику записи — с
логами, доказывающими выбранный путь.

# 2. CONTEXT SUMMARY

**Ветки (проверено по GitHub):**
- `fix/universal-ios17-26-sandbox-20261206` — локальный checkout на `92000f2`
  (fix32), впереди 3 коммита от 2026-12-10:
  - `97d3321` — `docs/ANTIDETECT.md` (модель «кто видит записи» + политика),
    `docs/HINTS-FOR-OVERLAY-AGENT.md`, `docs/snippets/WriteSilentDir_stealth.mm`
    (только комментарии, в код не внедрён);
  - `6c09097` — OB55-находки (CGKJLKPMGDJ, kill-switch `Match.RunOneFrame`,
    Tss-слоты, GGP-теги банов);
  - `b2efd5f` — **fix33: aim HID snap** + NEVER-WRITE Tss map.
- `fix/panic-20261209-resetcounter` (fix45–fix71) — линия оверлея/HUD, которую
  реально гоняет устройство (в логах `[HUD] child stage=5 host=0`, `[SILENT]`
  слоты 0xE50/0xE58); сюда уже добавлен handoff `docs/anticheat-handoff/`.
- `blacksword-fix50`, `blacksword-universal`, `fix/reboot-antidetect-20261207`
  (fix24–fix51), `dump/ob55-20261207` (RE-дамп), `blacksword-base`, `black/ci-fix27`.

**Новый код (только в b2efd5f):**
- `Cofi/Core/HIDVirtualTouch.{h,m}` — `IOHIDUserDeviceCreate` + 7-байтовый
  digitizer-отчёт (contact 7), слабые линки IOKit.
- `Cofi/Core/AimAssistEngine.mm` — `gAimHidSnap` / `gAimHidGain`,
  `AimHidState`, `AimHidSteer/AimHidLift`, пропуск всех записей аима в этом режиме.
- Ключ настроек `renew.aimHidSnap` — читается, но **UI-тумблера нет**.

**Факты с устройства (iPhone13,2 / 16.6, `chain-20261210-180230.log`):**
- активация проходит, ESP видит игроков, но silent пишет в память:
  `writes=170135 fails=35453 gate=100412338 fire=1` — ровно тот churn, который
  описан в ANTIDETECT §2;
- HUD-процесс (pid 834) падает (`BlackSword-2026-12-10-180235.ips`, bug_type 309);
- паника 18:08 (`panic-full-2026-12-10-180802.000.ips`, bug_type 210, зона
  `proc_task`, «use-after-free», far `0xffffffe451fefe48`).

**Последняя сборка (`chain-20261210-213810.log`, 21:38–21:44):**
- `[ESPOverlay] SpringBoard channel unavailable — running local overlay only`,
  затем `[HUD] spawn root/persona/pgroup rc=0 pid=770`;
- `[HUD] child stage=4 host=0 cid=4251016791 draw≈20k cnt=0 sub=579 hid=0
  a=100 w=390 h=844` — окно нарисовано, но не скомпоновано (host=0);
- ESP видит игроков (`roster enemies=3..7 status=ESP Active`), т.е. данные и
  память в порядке — проблема только в композиции окна;
- silent пишет в память всё время стрельбы: `writes=241849 fails=45187
  gate=90584306 fire=1` (это и есть поведение, которое ANTIDETECT §2 называет
  причиной банов);
- `[CPUGUARD] cpu=1% throttle=OFF` — CPU не при чём, падений в этом прогоне нет.

**Ограничения:** документы append-only; правила AGENTS (divergence-at-rest,
CPU-бюджет 80%/60 с, extmod не трогать, offsets hygiene); сборка через CI/
`scripts/linux-build.sh`; новые offset-утверждения — через `tools/kcverify/`.

# 3. APPROACH OVERVIEW

0. **Оверлей — отдельная линия, не смешивать с антибаном.** Окно уже имеет
   непустой `cid`, но регистрация хостинга возвращает `host=0`. По
   `docs/HINTS-FOR-OVERLAY-AGENT.md` на 16.6 нужен не ещё один флаг, а окно с
   настоящим hosting-контекстом: рецепт `UIScreen _createMainWindow…` (Lum1na)
   либо `CAContext`-хостинг (`window.layer.context.contextID` →
   `registerWindowWithContextID:atLevel:`), с логом `_contextId`/`contextID` и
   возврата регистрации до и после. Если 16.6 не даёт хостинг из дочернего
   процесса — проверить in-process хостинг из BlackSword и только потом
   честно зафиксировать ограничение.

1. Не мержим ветки целиком. Новый код один — коммит `b2efd5f`; переносим его
   (cherry-pick) на линию, которую гоняет устройство
   (`fix/panic-20261209-resetcounter` head), а doc-коммиты берём как есть.
2. HID-snap — основной путь: ноль записей в память означает, что клиентская
   проверка rotation-consistency и серверная статистика «луч-против-взгляда»
   физически нечего проверять (движение делает настоящий touch-ввод).
3. Stealth-политика записи — резерв, если HID-отчёты не доходят до игры на 16.6.
4. Порядок «сначала доказать, потом включать»: smoke-тест HID (создание
   устройства + доставка отчётов + движение прицела в Free Fire) до того, как
   режим станет основным. Всё пишем в chain log (`log_user`, не `os_log`).

# 4. IMPLEMENTATION STEPS

**Фаза A — вернуть оверлей на 16.6 (блокер: «оверлея нет»).**

A1. **Замерить, где ломается хостинг.**
    *Цель:* отделить «нет контекста» от «отказ регистрации».
    *Метод:* в HUD-процессе перед `registerWindowWithContextID:atLevel:` логировать
    `window._contextId`, `window.layer.context.contextID`, `window.windowScene`,
    `windowLevel`, класс окна и возвращаемое значение регистрации; те же поля
    после вызова. Ожидаемо: `cid` непустой (в логе 4251016791), `host=0` —
    значит отказ в регистрации, а не отсутствие контекста.
    *Ссылки:* модуль HUD-ребёнка (строка `[HUD] child stage=`), `docs/HINTS-FOR-OVERLAY-AGENT.md` §1.

A2. **Пересоздать окно по донорскому рецепту.**
    *Цель:* окно, которое 16.6 принимает в хостинг.
    *Метод:* заменить `[[HUDMainWindow alloc] initWithFrame:]` на
    `[[UIScreen mainScreen] _createMainWindowWithScene:]` / `_createMainWindow`
    (Lum1na), затем `makeKeyAndVisible`, затем регистрация; логировать
    `_contextId` до регистрации. Если селектор недоступен — вариант `CAContext`:
    создать displayable-контекст, присвоить `window.layer.context`, регистрировать
    `context.contextID`.

A3. **Проверить энтайтлменты дочернего процесса.**
    *Цель:* исключить отказ по правам.
    *Метод:* `ldid -e` на бинаре `-hud` из собранного IPA, сверить с
    `Cofi/TrollStore.entitlements` (springboard/hosting-исключения); при
    отсутствии — добавить и пересобрать.

A4. **Резерв: in-process хостинг и честный фолбэк.**
    *Цель:* видимый ESP даже если дочерний процесс не хостится.
    *Метод:* включить путь fix58/59 (hosting из BlackSword) и, если 16.6 всё
    равно не даёт композицию, оставить локальный оверлей только на переднем
    плане BlackSword и зафиксировать это в AGENTS как ограничение 16.6.

**Фаза B — антибан-прорыв.**

1. **Синхронизировать репозиторий.**
   *Цель:* локальный клон = head нужных веток.
   *Метод:* `git fetch origin` (+ `--unshallow` при необходимости), вывести
   `git log --oneline -5` для `b2efd5f` и head `fix/panic-20261209-resetcounter`,
   зафиксировать SHA в плане/заметке. Проверить, что рабочее дерево чистое.

2. **Аудит трёх коммитов до переноса.**
   *Цель:* убедиться, что HID-snap — действительно «ноль записей» и собирается.
   *Метод:* `git show --stat` + чтение diff; проверить:
   - `HIDVirtualTouch.m` зарегистрирован в проекте/`scripts/linux-build.sh`;
   - в HID-режиме нет вызовов записи аима (`AimWriteSteering`, forced rotation,
     `PriVarFire`), нет записи `AimRotation`, `HitInfoScatter`, пары 0x28/0x34;
   - `gAimHidSnap` не включается сам (только из `renew.aimHidSnap`);
   - NEVER-WRITE Tss-карта отражена в правилах, а не «на словах».
   *Ссылки:* `Cofi/Core/AimAssistEngine.mm`, `Cofi/Core/HIDVirtualTouch.m`,
   `docs/ANTIDETECT.md`.

3. **Диагностика и управление HID-режимом.**
   *Цель:* режим можно включить и увидеть, что он делает.
   *Метод:* заменить `os_log` на `log_user` в `HIDVirtualTouch`/`AimHidSteer`
   (`[HIDSnap] create ok/fail`, `[HIDSnap] report n=… err=…`, `[AIMHID] aim=…
   dx=… dy=… active=…`), добавить строку тумблера в `SettingsViewController`
   (ключ `renew.aimHidSnap`, по умолчанию выключен до smoke-теста) и слайдер
   gain; логировать значение флага при старте silent-воркера.
   *Ссылки:* `Cofi/Core/HIDVirtualTouch.m`, `Cofi/SettingsViewController.m`,
   `Cofi/ESP/ESPMenuLocal.m`.

4. **Перенос на shipping-линию.**
   *Цель:* HID-snap на той линии, которую гоняет устройство.
   *Метод:* `git cherry-pick b2efd5f` в `fix/panic-20261209-resetcounter`,
   разрешить конфликты с fix68-silent вручную (сохранить slot-probe/hysteresis
   fix68, добавить HID-ветку), убедиться, что fix59/62/66/71 (окно, события) не
   затронуты. Прогнать сборку (`scripts/linux-build.sh`, arm64+arm64e).

5. **HID smoke-тест на устройстве (до включения по умолчанию).**
   *Цель:* доказать, что отчёты доходят до игры.
   *Метод:* запустить BlackSword, включить тумблер, встать в матч, посмотреть
   `[HIDSnap] create ok`, рост `report n`, движение прицела без memory-записей
   (в `[SILENT]` не должно быть `writes`). Если `IOHIDUserDeviceCreate` падает —
   проверить энтайтлменты (`Cofi/TrollStore.entitlements`, IOKit exception) и
   записать вывод в BUGJOURNAL.

6. **Выбор основного пути по результату smoke.**
   *Цель:* одна детектируемая поверхность вместо двух.
   *Метод:* если HID работает — сделать его основным для аима, memory-silent
   оставить выключенным (или только trigger, если он не пишет поля);
   если нет — внедрить `docs/snippets/WriteSilentDir_stealth.mm` в
   `Cofi/Core/SilentAimDonor.mm` (конус 8°, джиттер 0.6°, miss 12% при pre>2.5°,
   лимит 3 мс, restore на выходе из fire-window) и добавить в лог
   `dev=/pre=/miss=/rest=`.

7. **Разобрать панику 18:08 до баночного теста.**
   *Цель:* тест бана недействителен, если телефон падает.
   *Метод:* по `panic-full-2026-12-10-180802.000.ips` (зона `proc_task`,
   UAF) проверить путь `proc_task`/ref_count (известное правило: пиновать
   `task.ref_count` и не отпускать), завести запись BUG-0xx; исправить или
   явно зафиксировать как блокер.

8. **Сборка и релиз.**
   *Цель:* проверяемый артефакт.
   *Метод:* CI/`linux-build.sh` → IPA (arm64+arm64e, Info.plist, иконки),
   извлечь LC_UUID через `tools/kcverify/extract_ipa_uuids.py`, добавить строку
   в release-таблицу `HISTORY.md`.

9. **Документация (append-only).**
   *Цель:* следующий агент видит состояние, а не догадки.
   *Метод:* раздел `fixNN` в `HISTORY.md`; записи в `docs/BUGJOURNAL.md`
   (HID-создание, паника, конфликты cherry-pick); правила в `AGENTS.md`
   (HID-режим = ноль записей; список NEVER-WRITE; dev/pre/miss/rest; «сначала
   smoke, потом default»); донор/источник HID-дескриптора в `docs/RESOURCES.md`.

# 5. TESTING AND VALIDATION

**Сборка:** `BUILD SUCCEEDED`, IPA ~7.3 МБ, `Payload/BlackSword.app/Info.plist`,
оба слайса, LC_UUID совпадает с release-строкой.

**Оверлей (главный критерий этой итерации):**
- в логе `[HUD] child ... host=<не 0>`, и ESP реально виден поверх Free Fire;
- если хостинг на 16.6 недоступен — в логе явная причина отказа, а не `host=0`
  без объяснения; ограничение записано в AGENTS.

**HID-режим (основная проверка):**
- `[HIDSnap] create ok` один раз, `report n` растёт;
- в логе нет `writes=`/`[SILENT] write` во время стрельбы;
- прицел реально доводится на цель при ручной стрельбе;
- работает, когда BlackSword в фоне (HID — системный ввод, в отличие от оверлея).

**Stealth-режим (если HID не сработал):**
- `dev ≤ 8.0` в каждой строке, `pre` распределён (не «всегда >30°»),
  `miss > 0`, `rest > 0`;
- нет записей вне fire-window; нет записи `AimRotation`/`Scatter`/0x28-0x34.

**Стабильность и негатив:** нет паник/крашей (в т.ч. паники `proc_task`),
`[CPUGUARD]` не уходит в throttle, клиент не пишет «Hacker Detected», матч не
рвётся, аккаунт жив после N матчей в окне задержки бана.

**Контрольный протокол (BUG-057):** свежая установка Free Fire из App Store +
свежий guest-аккаунт на устройстве без TrollFools-мода; сначала ESP-only сессия,
затем aim; сравнивать поведение, а не «ощущения».

**Регрессии:** ESP/HUD и меню работают как до переноса (известная проблема
`host=0` — отдельная задача, не регрессия этого плана).

