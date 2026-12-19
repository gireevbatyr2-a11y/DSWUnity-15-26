# Donor: `Anonymousyasin/ffmax-external`

Выбран как рабочий референс для OB56: самый свежий из найденных FF-проектов
с реальным кодом (не муляж интерфейса).

- Репозиторий: <https://github.com/Anonymousyasin/ffmax-external>
- Коммит: `44ccf66` (2026-12-18 02:53 +0600), `main`
- Что это: Free Fire MAX, Android, `armeabi-v7a` NDK-проект. Внешний процесс
  читает память игры, ESP-данные гонит по сокету в отдельный оверлей.
  Aimbot (silent / magnet), ESP, view matrix — без внутренних хуков.
- Кода про Down/Underground в нём нет. Ценность — **актуальная цепочка
  игрока и математика трансформа**, снятая с живого билда.

## Цепочка (их билд)

```
base + 0xA984D48                     GameFacade TypeInfo
  + 0xB8                             static fields
  + 0x8                              CurrentMatchGame
  + 0x90                             m_Match
  + 0xD8                             m_LocalPlayer
localPlayer + 0x638                  FollowCamera
  + 0x30                             Camera
  + 0x10                             m_CachedPtr
  + 0x100                            view matrix (Matrix4x4)
localPlayer + 0x670                  ITransformNode (root pos)
localPlayer + 0x398                  MainCameraTransform
localPlayer + 0x19E0                 PhysX data
  + 0x20                             current PhysX state class
  + 0x10                             EPHYSXPOSE (enum, 0..31)
Match + 0x128                        replication entities
  + 0x18                             entries array
  + 0x20                             count, items at +0x20
```

## Трансформ — главное

`get_position(transform)`:

```
cachedPtr  = read(transform + 0x10)      // UnityEngine.Object::m_CachedPtr
transformData = read(cachedPtr + 0x38)   // TransformAccess
index      = read32(cachedPtr + 0x40)
matrices   = read(transformData + 0x18)  // LDP X9,X8,[X0,#0x18]
indices    = read(transformData + 0x20)  // parent indices
local      = read<Vector3>(matrices + index * 0x30)
world      = local; затем подъём по parentIndex:
             world = parent.position + parent.rotation * (parent.scale * world)
```

`sizeof(TMatrix) = 0x30`, позиция в начале записи. Значит `entry + 4` — это
**локальная** Y узла, а мировая получается композицией родителей. Для корневого
объекта (parent = -1) локальная и мировая совпадают — поэтому наши записи в
корневую кость и в трансформ сущности визуально работали, но не переживали
ресинк.

## Поза (совпадает с нашим OB56-реверсом)

Полный enum из их `Data (1).h`: 0 standing, 1 crouching, 2 dashing, 3 creeping,
4 swimdash, 5 skydiving, 6 crossover, 7 climbover, **8 knockdown**, 9
swimsurfing, 10 highfalling, 11 lowfalling, 12 jetflyrush, 13 secondfalling,
14 sitting, 15 catapultfalling, 16 catapultstanding, 17 gliding, 18
glidefalling, 19 fountainfalling, 20 humantirefalling, 21 partydance, 22
flightroamrush, 23 cannonstanding, 24 platform_falling, 25 jumppadfalling, 26
stropfalling, 27 slide_off_falling, 28 dash_falling, 29 fast_falling, 30
snowslide_grab, 31 parachut_falling.

Наш OB56 читает ту же тройку (`Player+0x2178` → `+0x20` → `+0x10`), только
смещение physx-блока другое — у них 0x19E0 (Android FF MAX), у нас 0x2178 (iOS
OB56). Это независимое подтверждение fix250.

## Сопоставление с OB56 (iOS 1.135.1)

| их билд | OB56 iOS | статус |
|---|---|---|
| `localPlayer + 0x19E0` PhysX | `Player + 0x2178` | подтверждено (fix250) |
| `+ 0x20` state class | `+ 0x20` | совпадает |
| `+ 0x10` pose | `+ 0x10` | совпадает |
| `localPlayer + 0x398` MainCameraTransform | `Player + 0x398` Vector3 | вероятно то же поле |
| `Match + 0xD8` m_LocalPlayer | `Match + 0x94` (наш `getLocalPlayer`) | разное, версии |
| `transform + 0x10` m_CachedPtr | `+ 0x8` (`UnityObjectCachedPtr`) | разное |
| `cachedPtr + 0x38` TransformAccess | `+ 0x38` | совпадает |
| `index` в `+ 0x40` | `+ 0x24` (`TransformIndex`) | разное |
| `matrices` `transformData + 0x18` | `+ 0x18` (`TransformData`) | совпадает |
| stride `0x30` | `0x30` (`TMatrix`) | совпадает |

Вывод для будущей реализации Down: писать надо **источник**, из которого
собирается мировая позиция, и учитывать, что запись в матрицу — это локальная
позиция узла, а не мировая.
