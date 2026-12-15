# Atlas — 9 classes

### `EAntiHackType`

- kind: enum
- namespace: COW
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | public int | value__ |

### `AntiHackCenterDesc`

- kind: class
- namespace: proto
- base: IMessage

| offset | type | name |
|---|---|---|
| 0x0010 | public uint | id |
| 0x0018 | public string | region |
| 0x0020 | public string | link |
| 0x0028 | public string | ban_list_url |

| RVA | signature |
|---|---|
| 0x3c3d8c4 | `public void .ctor()` |
| 0x3c3d948 | `public void ParseFrom(ProtoReader reader)` |

### `AssistAntiHackInfo`

- kind: class
- namespace: COW
- base: IGameAssistItemData

| offset | type | name |
|---|---|---|
| 0x0010 | public EAntiHackType | FeedbackType |
| 0x0018 | public CreditReportInfo | ReportInfo |
| 0x0020 | public CreditCompensationInfo | CompensationInfo |
| 0x0028 | private ELobbyAssistDataType | m_SubType |
| 0x0030 | private ulong | m_AssistId |
| 0x0038 | private bool | m_HasRead |
| 0x0039 | private bool | m_NeedHideLine |

| RVA | signature |
|---|---|
| 0x1d6e8c4 | `public bool get_HasRead()` |
| 0x1d6e91c | `public void set_HasRead(bool value)` |
| 0x1d6e97c | `public bool get_NeedHideLine()` |
| 0x1d6e9d4 | `public void set_NeedHideLine(bool value)` |
| 0x1d6ea34 | `public ELobbyAssistDataType get_SubType()` |
| 0x1d6ea8c | `public void set_SubType(ELobbyAssistDataType value)` |
| 0x1d6eaec | `public ulong get_Assist_Id()` |
| 0x1d6eb44 | `public void set_Assist_Id(ulong value)` |
| 0x1d6eba4 | `public bool CheckAssistStateIsFit(bool checkNewMessage)` |
| 0x1d6ec90 | `public bool CheckCanAddToList()` |
| 0x1d6ece8 | `public void AddDataToViewList(uint index, List<IGameAssistItemData> list)` |
| 0x1d6efe4 | `public void .ctor()` |

### `AntiHackerMemCheckDesc`

- kind: class
- namespace: proto
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | public string | client_version |
| 0x0018 | public uint | platform_type |
| 0x001c | public uint | channel_type |
| 0x0020 | public uint | cpu_type |
| 0x0028 | public string | check_info |
| 0x0030 | public uint | percent |

| RVA | signature |
|---|---|
| 0x3e4b7cc | `public void .ctor()` |

### `TssSdtFloat`

- kind: class
- namespace: -
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | private TssSdtFloatSlot | m_slot |

| RVA | signature |
|---|---|
| 0x15aae6c | `public static TssSdtFloat NewTssSdtFloat()` |
| 0x15aaf1c | `public void .ctor()` |
| 0x15aaf24 | `public float GetValue()` |
| 0x15aafd0 | `public void SetValue(float v)` |
| 0x15ab0ac | `public static float op_Implicit(TssSdtFloat v)` |
| 0x15ab0f0 | `public static bool op_Equality(TssSdtFloat a, TssSdtFloat b)` |
| 0x15ab1c8 | `public static TssSdtFloat op_Implicit(float v)` |
| 0x15ab240 | `public override bool Equals(object obj)` |
| 0x15ab248 | `public override int GetHashCode()` |
| 0x15ab274 | `public static bool op_Inequality(TssSdtFloat a, TssSdtFloat b)` |
| 0x15ab34c | `public static TssSdtFloat op_Increment(TssSdtFloat v)` |
| 0x15ab3f0 | `public static TssSdtFloat op_Decrement(TssSdtFloat v)` |
| 0x15ab494 | `public override string ToString()` |

### `TssSdtInt`

- kind: class
- namespace: -
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | private TssSdtIntSlot | m_slot |

| RVA | signature |
|---|---|
| 0x15aa434 | `public static TssSdtInt NewTssSdtInt()` |
| 0x15aa4e4 | `public void .ctor()` |
| 0x15aa4ec | `private int GetValue()` |
| 0x15aa598 | `private void SetValue(int v)` |
| 0x15aa660 | `public static int op_Implicit(TssSdtInt v)` |
| 0x15aa6a4 | `public static bool op_Equality(TssSdtInt a, TssSdtInt b)` |
| 0x15aa768 | `public static TssSdtInt op_Implicit(int v)` |
| 0x15aa7e0 | `public override bool Equals(object obj)` |
| 0x15aa7e8 | `public override int GetHashCode()` |
| 0x15aa814 | `public static bool op_Inequality(TssSdtInt a, TssSdtInt b)` |
| 0x15aa8d8 | `public static TssSdtInt op_Increment(TssSdtInt v)` |
| 0x15aa978 | `public static TssSdtInt op_Decrement(TssSdtInt v)` |
| 0x15aaa18 | `public override string ToString()` |

### `TssSdtSmallFloat`

- kind: class
- namespace: -
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | private TssSdtLongSlot | m_slot |

| RVA | signature |
|---|---|
| 0x15ab528 | `public static TssSdtSmallFloat NewTssSdtSmallFloat()` |
| 0x15ab5d8 | `public void .ctor()` |
| 0x15ab5e0 | `public float GetValue()` |
| 0x15ab69c | `public void SetValue(float v)` |
| 0x15ab7b8 | `public static float op_Implicit(TssSdtSmallFloat v)` |
| 0x15ab7fc | `public static bool op_Equality(TssSdtSmallFloat a, TssSdtSmallFloat b)` |
| 0x15ab8d4 | `public static TssSdtSmallFloat op_Implicit(float v)` |
| 0x15ab94c | `public override bool Equals(object obj)` |
| 0x15ab954 | `public override int GetHashCode()` |
| 0x15ab980 | `public static bool op_Inequality(TssSdtSmallFloat a, TssSdtSmallFloat b)` |
| 0x15aba58 | `public override string ToString()` |

### `TssSdtIntSlot`

- kind: class
- namespace: -
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | private int[] | m_value |
| 0x0018 | private int | m_xor_key |
| 0x001c | private int | m_index |

| RVA | signature |
|---|---|
| 0x15aa264 | `public static TssSdtIntSlot NewSlot(TssSdtIntSlot slot)` |
| 0x15aa2b8 | `private static void CollectSlot(TssSdtIntSlot slot)` |
| 0x15aa2bc | `public void .ctor()` |
| 0x15aa38c | `public void SetValue(int v)` |
| 0x15aa3f4 | `public int GetValue()` |

### `TssSdtFloatSlot`

- kind: class
- namespace: -
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | private uint[] | m_value |
| 0x0018 | private byte | m_xor_key |
| 0x001c | private int | m_index |

| RVA | signature |
|---|---|
| 0x15aac7c | `public static TssSdtFloatSlot NewSlot(TssSdtFloatSlot slot)` |
| 0x15aacd0 | `private static void CollectSlot(TssSdtFloatSlot slot)` |
| 0x15aacd4 | `public void .ctor()` |
| 0x15aada4 | `public void SetValue(float v)` |
| 0x15aae28 | `public float GetValue()` |

