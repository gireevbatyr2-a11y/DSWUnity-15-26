# WeaponGunFeelProfileData — full tuning surface

`COW.GamePlay.WeaponGunFeelProfileData : CSVBaseData, IGetId` (TypeDefIndex
11548). One row per weapon; every `HBIBDMMOOOK` holds its row at `+0x4A0`
(`IOKEALMHBKN` is the config wrapper, `+0x98` inside it is the config object).

All values are plain fields on the row object; `float[]` curves are managed
arrays (data at `array+0x20`, `length` at `array+0x18`).

## Soft assist — hip fire

| offset | field | meaning |
|---|---|---|
| 0x18 | hipSoftAssistStrengthCurve | float[] strength over distance |
| 0x20 | hipSoftAssistRegionWeights | float[] per-region weights |
| 0xC0 | hipSoftAssistMaxCancelHorizontalRatio | how much assist cancels horizontal input |
| 0xC4 | hipSoftAssistMaxCancelVerticalRatio | vertical counterpart |
| 0xC8 | hipSoftAssistBlendRatio | blend between input and assist |
| 0xCC | hipSoftAssistMaxYawPerShot | yaw cap per shot |
| 0xD0 | hipSoftAssistMaxPitchPerShot | pitch cap per shot |
| 0xD4 | hipSoftAssistOuterAngle | cone outer edge |
| 0xD8 | hipSoftAssistBestAngle | cone sweet spot |
| 0xDC | hipSoftAssistInnerAngle | cone inner edge |
| 0xF4 | hipSoftAssistSustainStrength | sustained pull |

## Soft assist — ADS

| offset | field |
|---|---|
| 0x28 | adsSoftAssistStrengthCurve (float[]) |
| 0x30 | adsSoftAssistRegionWeights (float[]) |
| 0x94 | adsSoftAssistMaxCancelHorizontalRatio |
| 0x98 | adsSoftAssistMaxCancelVerticalRatio |
| 0x9C | adsSoftAssistBlendRatio |
| 0xA0 | adsSoftAssistMaxYawPerShot |
| 0xA8 | adsSoftAssistOuterAngle |
| 0xAC | adsSoftAssistBestAngle |
| 0xB0 | adsSoftAssistInnerAngle |
| 0xB4 | adsSoftAssistSustainStrength |

## Shared soft-assist behaviour

| offset | field | meaning |
|---|---|---|
| 0xE8 | softAssistSequentialSmoothingTime | smoothing across frames |
| 0xEC | softAssistOpposeInputScale | assist vs opposing input |
| 0xF0 | softAssistInputOpposeThreshold | threshold for opposing input |
| 0xF8 | softAssistInputThreshold | minimum input to engage |
| 0xFC | softAssistInputAttenuation | input attenuation while assisting |
| 0x100 | softAssistLostStrengthScale | decay when target lost |
| 0x104 | softAssistTargetKeepTime | how long the target is kept |

## Spread / recoil (never write these casually — integrity + feel)

`hipShotSpreadCurve` 0x50, `hipSpreadRecoverCurve` 0x58, `adsShotSpreadCurve`
0x60, `adsSpreadRecoverCurve` 0x70, `hipRecoilPitchCurve` 0x68,
`hipRecoilYawCurve` 0x80, `adsRecoilPitchCurve` 0x10, `adsRecoilYawCurve` 0x40,
`recoilReturnCurve` 0x48, `adsSettleCurve` 0x78, plus the scalar block
0x88–0x184 (`visualPitchScale`, `crouchRecoilScale`, spread clamps, step
values, noise).

## Practical notes

* The bend itself is `Lerp(current, LookRotation(target - origin), t)` inside
  `IILKFCMKIBG.PMPNKCIAPBC` (0x63b6a18). `t` is driven by the curves above, so
  raising a curve changes how hard the assist pulls, never whether the shot is
  valid.
* Angles (`*OuterAngle`, `*BestAngle`, `*InnerAngle`) widen the cone; a target
  outside the outer angle is rejected by `LLADMDAJAKB` (0x63b7c10) before any
  curve is evaluated.
* The row is shared by every copy of that weapon, so a change applies to all
  players' weapons of the same id on the local client only.
