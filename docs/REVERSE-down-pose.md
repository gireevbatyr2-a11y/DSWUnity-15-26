# «Down» в OB56 — PhysX pose machine (глобальный поиск)

Задача: найти штатную функцию, которая кладёт персонажа на плоскость и
переворачивает его (knockdown/ragdoll), вместо того чтобы двигать трансформ.

Всё ниже снято с `UnityFramework` (1.135.1, OB56) и `dump56.sqlite`.

## 1. Цепочка данных

```
Player + 0x2178   Player.DLELIGPICPB MIFFPBABMFI     (PhysX data)
  + 0x10          Player  APHCKJEAOHA                 (обратная ссылка)
  + 0x18          Player.FMMPPDGAMIJ MDKEIFMGKIA      (physx state)
  + 0x20          Player.DHOPOCELBFA <LHMHGMPCPPA>    (активный pose-объект)
  + 0x28/0x34     Vector3 HGIAMANHDKA / JDIAPJPCDDJ
  + 0x48/0x54/0x60 Vector3

Player.DHOPOCELBFA (pose-объект)
  + 0x10          JKLBHBEFFAI BNFHMOOALBD             (значение позы)
  + 0x18          Player <NPLGDPBPNIM>k__BackingField
```

Чтение подтверждено дизасмом:
`Player.GetPhysXPose()` @0x5b40680 → `[x0+0x2178]` → `DLELIGPICPB.AJCKNDFGDIH`
@0x5d0e098 → значение позы. Наша `TryGetPlayerPhysXState()` (GameLogic.mm)
ходит по той же цепочке и отбрасывает значения >= 38.

## 2. Значения позы (JKLBHBEFFAI, 0..37)

Имена в дампе вырезаны, известны по коду игры/поведению:

| value | поза |
|---|---|
| 5  | sky-diving |
| 8  | **knockdown** — падение на плоскость и переворот (ragdoll) |
| 31 | parachute falling |

`Player.FMMPPDGAMIJ` — состояние (standing/crouch/prone/...), отдельное от позы.

## 3. Точки входа (методы Player)

| адрес | метод |
|---|---|
| 0x5b40680 | `GetPhysXPose() -> JKLBHBEFFAI` |
| 0x5b1c024 | `GetPhysXState() -> Player.FMMPPDGAMIJ` |
| 0x5cdf250 | `SwitchPhysXPose(JKLBHBEFFAI)` — берёт `[player+0x2178]`, получает pose-объект (`0x5d0dfa4`), зовёт виртуальный `klass+0x1a18` |
| 0x5cddd50 | `SwitchPhysXState(FMMPPDGAMIJ state, JKLBHBEFFAI pose = 0)` |
| 0x5cc926c | `RequestOrSwitchPhysXState(state, pose, ctx)` — серверная ветка |
| 0x5cc91ec | `ShouldUseServerAuthorizedPhysXStateSwitch(...)` |
| 0x5cc8f50 | `IsApplyingServerAuthorizedPhysXStateSwitch()` |
| 0x5cdce7c | `PlayKnockDownAnim(bool)` |
| 0x5bee15c | `RefreshLyingScatterState()` — разброс в положении лёжа |
| 0x5b0e130 | `UpdateFallingPose(bool)` |

`Player.DLELIGPICPB` (PhysX data) методы: `OAEABOHGKNE()` (state),
`AJCKNDFGDIH()` (pose, 0x5d0e098), `DFNKHLHKJDO(state)` — смена состояния,
плюс 25 булевых предикатов состояния (grounded/falling/slide/...).

`Player.DHOPOCELBFA` (pose-объект) — 15 методов, ключевые:
`PLDLDBGNGJA()` (0x5d0e128, вернуть позу), `POHDEINNDOA(state, cur, next)`
(0x5d10de4, публичная смена), `JEOEKAAAMDJ(pose)` (0x5d1107c),
`AGDMMLIBOHE(state, pose)` (0x5d07970), `EGBLPMCGJAC(pose)` (0x5d1135c, bool).

## 4. Поведения поз (21 класс)

Каждая поза — отдельный экземпляр-поведение, наследник `Player.DHOPOCELBFA`:

```
Player.KMBMJJFPDGD  Player.FANGACKLLON  Player.LOJKGOIPMJA  Player.MCDFPGIJOMF
Player.OEDAAOPEMPN  Player.IHKCMIPLKNB  Player.JIOGDPAFPCH  Player.MIPFPKDCKNE
Player.DNJMFGJDHKD  Player.DAMALDCMALN  Player.JMHCJANCOFJ  Player.FCCIKBMPFCB
Player.FGLLHJLEFOA  Player.HDCJGPLFKDO  Player.BIBGFBLLKJM  Player.HPNPHJCKHDM
Player.GHNCPJPJEPC  Player.AJANLJBFGIK  Player.IEBEMIOLKDO  Player.GPKPGKGGDEK
Player.HBGEBNNNLPK
```

У `DNJMFGJDHKD` есть собственное поле `+0x20 bool HCGGGIAJLDA` — единственный,
кто хранит состояние; остальные — чистое поведение (анимация, высота капсулы,
скорость).

Вывод: **значение позы (+0x10) — это то, что читает весь геймплей**, но сама
анимация выбирается классом pose-объекта. Поэтому:

- запись `8` в `+0x10` — дёшево, безопасно, меняет то, что видит геймплей
  (высоту хита, «лёжа», скорость), и откатывается одной записью обратно;
- чтобы персонаж **реально лёг и перевернулся**, нужно подменить сам
  pose-объект (`physX + 0x20`) на экземпляр knockdown-поведения. Готовый
  экземпляр можно «одолжить» у любого игрока, который в этот момент лежит
  (поза 8), — это следующий шаг, если значения позы не хватит.

## 5. Почему трансформ — тупик

`PhysicalCCT` двигает узел сущности сам и разрешает penetration выбросом:
лог `BlackSword-log-20261219-112853.txt` — 7.450 → −16.092 → −15.000 за
секунду. Парковка CCT (`UseGravity` 0x48, `SolveMovementCollisions` 0x8D,
`ShouldDetectGroundHit` 0x94) не сработала: `PlayerPhysicalCCT` (0x2E0) в том
матче не разрешался (`g=-1 sc=-1 gh=-1`). Поза не имеет коллизии и не может
«выбросить» тело.
