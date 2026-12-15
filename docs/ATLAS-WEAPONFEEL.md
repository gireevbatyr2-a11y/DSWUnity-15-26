# Atlas — 1 classes

### `WeaponGunFeelProfileData`

- kind: class
- namespace: COW
- base: CSVBaseData, IGetId

| offset | type | name |
|---|---|---|
| 0x0010 | public float[] | adsRecoilPitchCurve |
| 0x0018 | public float[] | hipSoftAssistStrengthCurve |
| 0x0020 | public float[] | hipSoftAssistRegionWeights |
| 0x0028 | public float[] | adsSoftAssistStrengthCurve |
| 0x0030 | public float[] | adsSoftAssistRegionWeights |
| 0x0038 | public float[] | fireMoveRecoverCurve |
| 0x0040 | public float[] | adsRecoilYawCurve |
| 0x0048 | public float[] | recoilReturnCurve |
| 0x0050 | public float[] | hipShotSpreadCurve |
| 0x0058 | public float[] | hipSpreadRecoverCurve |
| 0x0060 | public float[] | adsShotSpreadCurve |
| 0x0068 | public float[] | hipRecoilPitchCurve |
| 0x0070 | public float[] | adsSpreadRecoverCurve |
| 0x0078 | public float[] | adsSettleCurve |
| 0x0080 | public float[] | hipRecoilYawCurve |
| 0x0088 | public float | visualPitchScale |
| 0x008c | public float | visualFollowRealRecoil |
| 0x0090 | public float | hipRecoilPitchNoise |
| 0x0094 | public float | adsSoftAssistMaxCancelHorizontalRatio |
| 0x0098 | public float | adsSoftAssistMaxCancelVerticalRatio |
| 0x009c | public float | adsSoftAssistBlendRatio |
| 0x00a0 | public float | adsSoftAssistMaxYawPerShot |
| 0x00a4 | public uint | fireMovePenaltyMode |
| 0x00a8 | public float | adsSoftAssistOuterAngle |
| 0x00ac | public float | adsSoftAssistBestAngle |
| 0x00b0 | public float | adsSoftAssistInnerAngle |
| 0x00b4 | public float | adsSoftAssistSustainStrength |
| 0x00b8 | public float | crouchRecoilScale |
| 0x00bc | public float | hipRecoilPitchMax |
| 0x00c0 | public float | hipSoftAssistMaxCancelHorizontalRatio |
| 0x00c4 | public float | hipSoftAssistMaxCancelVerticalRatio |
| 0x00c8 | public float | hipSoftAssistBlendRatio |
| 0x00cc | public float | hipSoftAssistMaxYawPerShot |
| 0x00d0 | public float | hipSoftAssistMaxPitchPerShot |
| 0x00d4 | public float | hipSoftAssistOuterAngle |
| 0x00d8 | public float | hipSoftAssistBestAngle |
| 0x00dc | public float | hipSoftAssistInnerAngle |
| 0x00e0 | public float | sightUIActionRatio |
| 0x00e4 | public float | hipRecoilYawScale |
| 0x00e8 | public float | softAssistSequentialSmoothingTime |
| 0x00ec | public float | softAssistOpposeInputScale |
| 0x00f0 | public float | softAssistInputOpposeThreshold |
| 0x00f4 | public float | hipSoftAssistSustainStrength |
| 0x00f8 | public float | softAssistInputThreshold |
| 0x00fc | public float | softAssistInputAttenuation |
| 0x0100 | public float | softAssistLostStrengthScale |
| 0x0104 | public float | softAssistTargetKeepTime |
| 0x0108 | public float | recoilReturnInputThreshold |
| 0x010c | public uint | adsSettleCurveType |
| 0x0110 | public float | adsSettleTime |
| 0x0114 | public float | adsSettleSpreadEnd |
| 0x0118 | public float | adsSettleSpreadStart |
| 0x011c | public float | adsSpreadRecoverTime |
| 0x0120 | public uint | adsSpreadRecoverCurveType |
| 0x0124 | public float | hipRecoilPitchMin |
| 0x0128 | public float | adsSpreadRecoverDelay |
| 0x012c | public float | adsSpreadClampMax |
| 0x0130 | public float | adsSpreadClampMin |
| 0x0134 | public float | recoilReturnDelay |
| 0x0138 | public float | adsSpreadStepPerSecond |
| 0x013c | public float | adsSpreadStepPerShot |
| 0x0140 | public float | adsSpreadLimit |
| 0x0144 | public float | adsSpreadStart |
| 0x0148 | public float | recoilReturnTime |
| 0x014c | public uint | hipSpreadRecoverCurveType |
| 0x0150 | public float | hipSpreadRecoverTime |
| 0x0154 | public float | hipSpreadRecoverDelay |
| 0x0158 | public float | hipSpreadClampMax |
| 0x015c | public float | hipSpreadClampMin |
| 0x0160 | public float | hipSpreadStepPerSecond |
| 0x0164 | public float | sightUIActionRecoveryRatio |
| 0x0168 | public float | hipSpreadStepPerShot |
| 0x016c | public float | hipSpreadLimit |
| 0x0170 | public float | hipSpreadStart |
| 0x0174 | public float | adsRecoilStableYawNoise |
| 0x0178 | public float | adsRecoilStablePitchNoise |
| 0x017c | public float | adsRecoilMaxYawOffset |
| 0x0180 | public float | adsRecoilMaxPitchOffset |
| 0x0184 | public float | adsRecoilTrendChangeChance |
| 0x0188 | public float | adsRecoilTrendYawStep |
| 0x018c | public float | adsRecoilYawNoise |
| 0x0190 | public float | adsRecoilPitchNoise |
| 0x0194 | public float | hipRecoilYawMin |
| 0x0198 | public float | adsRecoilYawMin |
| 0x019c | public float | adsRecoilPitchMax |
| 0x01a0 | public uint | strongAimAssistShot |
| 0x01a4 | public float | adsSoftAssistMaxPitchPerShot |
| 0x01a8 | public float | adsRecoilPitchScale |
| 0x01ac | public uint | profile_id |
| 0x01b0 | public float | hipRecoilStableYawNoise |
| 0x01b4 | public float | hipRecoilYawMax |
| 0x01b8 | public float | hipRecoilStablePitchNoise |
| 0x01bc | public float | hipRecoilMaxYawOffset |
| 0x01c0 | public float | hipRecoilMaxPitchOffset |
| 0x01c4 | public float | hipRecoilTrendChangeChance |
| 0x01c8 | public float | hipRecoilYawNoise |
| 0x01cc | public float | hipRecoilTrendYawStep |
| 0x01d0 | public float | fireMoveStackLimit |
| 0x01d4 | public float | fireMoveStackStep |
| 0x01d8 | public float | adsRecoilYawScale |
| 0x01dc | public float | adsRecoilPitchMin |
| 0x01e0 | public float | adsRecoilYawMax |
| 0x01e4 | public float | recoilShotResetTime |
| 0x01e8 | public float | hipRecoilPitchScale |
| 0x01ec | public float | visualMaxPitch |
| 0x01f0 | public float | visualMaxYaw |
| 0x01f4 | public float | visualSpringStiffness |
| 0x01f8 | public float | fireMoveHoldTime |
| 0x01fc | public uint | recoilReturnCurveType |
| 0x0200 | public float | fireMoveRecoverTime |
| 0x0204 | public uint | fireMoveRecoverCurveType |
| 0x0208 | public float | recoilReturnRatio |
| 0x020c | public float | visualSpringDamping |
| 0x0210 | public float | visualYawScale |
| 0x0214 | public bool | enableRecoil |
| 0x0215 | public bool | enableVisualRecoil |
| 0x0216 | public bool | enableFireMoveCurve |
| 0x0217 | public bool | enableLegacyCameraShake |
| 0x0218 | public bool | enableGunFeel |
| 0x0219 | public bool | softAssistRespectInputDirection |
| 0x021a | public bool | enableSpread |
| 0x021b | public bool | enableSoftAssist |
| 0x021c | public bool | enableAdsSettle |

| RVA | signature |
|---|---|
| 0x4ec3290 | `public override string GetPrimaryKey()` |
| 0x4ec32ec | `public uint GetId()` |
| 0x4ec3344 | `public override uint GetUIntKey()` |
| 0x4ec339c | `public override int GetIntKey()` |
| 0x4ec33f4 | `public override void DeserializeData(MutableStringBinaryReader bR)` |
| 0x4ec4390 | `public void .ctor()` |
| 0x4ec4418 | `public string <>iFixBaseProxy_GetPrimaryKey()` |
| 0x4ec4464 | `public uint <>iFixBaseProxy_GetUIntKey()` |
| 0x4ec446c | `public int <>iFixBaseProxy_GetIntKey()` |
| 0x4ec4474 | `public void <>iFixBaseProxy_DeserializeData(MutableStringBinaryReader P0)` |

