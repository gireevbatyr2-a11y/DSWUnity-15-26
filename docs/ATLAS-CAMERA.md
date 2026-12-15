# Atlas — 2 classes

### `CameraControllerManager`

- kind: class
- namespace: COW.GamePlay
- base: MonoBehaviour

| offset | type | name |
|---|---|---|
| 0x0020 | private Camera | EKIPKGNKILM |
| 0x0028 | private Camera | LBHAFMEPGCO |
| 0x0030 | private BlackWhiteEffect | BHPDFEFEPBB |
| 0x0038 | private RoundnessFadeEffect | FMLDIOJNBCE |
| 0x0040 | private CameraControllerBase[] | IGFPKLMPHKE |
| 0x0048 | private CameraControllerManager.FFPPNGAMDLO | PABBEMKFAEN |
| 0x004c | private bool | BNHEPGPPILD |
| 0x0050 | private CameraControllerManager.FFPPNGAMDLO | CMOKKLIAHIG |
| 0x0058 | private FOFLCPGGGPJ | MKCFPGIMJNJ |
| 0x0060 | private CameraControllerManager.FNFBFKHDELN | FEAKNOPKHMP |
| 0x0068 | private RenderUIToMainCam | ADNFBGLAOKK |
| 0x0070 | private float | FPDDPFAJONE |
| 0x0074 | private float | JIHKCCDLACA |
| 0x0078 | public float | CameraModeBackOffsetCoefficient |
| 0x007c | public float | CameraModeHeightOffset |
| 0x0080 | private bool | DJDMFKCDEKA |
| 0x0084 | private int | MLMJLPPOFKL |
| 0x0088 | private bool | DHGMPEOKHBL |
| 0x0090 | private CameraControllerManager.FDHAMLKELGA | BIEEFEMCOBA |

| RVA | signature |
|---|---|
| 0x58dd500 | `public void OnCameraUpdated()` |
| 0x58dd930 | `public Camera get_GameCamera()` |
| 0x58dd988 | `public void SetFarClipPlane(float PFOKHFGPGCD)` |
| 0x58dda80 | `public void ReSetFarClipPlane()` |
| 0x58ddb4c | `public void SetFov(float AELLINGBLKF)` |
| 0x58ddc4c | `public void ReSetFov()` |
| 0x58ddd20 | `public void SetlayerCullDistances(int PBBDDGIOOAK, float PMLNMKCEPIJ)` |
| 0x58dde60 | `public void SetlayerCullDistancesByName(string JELJFPJLJAB, float PMLNMKCEPIJ)` |
| 0x58ddef0 | `public static bool IsUGCCareType(CameraControllerManager.FFPPNGAMDLO DPKICPOJAJA)` |
| 0x58ddf5c | `public static bool ShouldDegradeUGCFirstPersonModelInVehicle(Player PEKLPBDMGAL)` |
| 0x58de07c | `private void Awake()` |
| 0x58deacc | `public void ChangeCamera(CameraControllerManager.FFPPNGAMDLO BAENKJGNDME, bool NKKBKFCGKEP = False, FOFLCPGGGPJ OEKJOBHPIOA, bool GDPGGODAFOH = False, bool LKJDHGFKPGF = False)` |
| 0x58df3fc | `private void NLADKDKCNKN()` |
| 0x58df764 | `private void BKBKPIADLGA()` |
| 0x58dfbb4 | `public bool SetCustomCullingMask(int ANEOJGCPMBD)` |
| 0x58dfdb4 | `public void RestoreCullingMask()` |
| 0x58dff28 | `private void AHKMJCCOGHJ(object[] HPJJAMACLBJ)` |
| 0x58e0158 | `private void MEDEJANKAGH(object[] HPJJAMACLBJ)` |
| 0x58e02a4 | `private void DKKKIPDGIFI(bool PJEMLFKKGNG)` |
| 0x58e0314 | `private void OnDestroy()` |
| 0x58e0680 | `public void OpenEndSwtichSkydiving(Vector3 JOBALEANIAI, Quaternion APAPELOCKLJ)` |
| 0x58e0a5c | `public void Shutdown()` |
| 0x58e0b1c | `public void RegistCameraChangedCallBack(CameraControllerManager.FNFBFKHDELN CDKIEPOHFOA)` |
| 0x58e0c10 | `public void UnRegistCameraChangedCallBack(CameraControllerManager.FNFBFKHDELN CDKIEPOHFOA)` |
| 0x58e0d04 | `private CameraControllerManager.FFPPNGAMDLO FMAADLLPCEK(CameraControllerManager.FFPPNGAMDLO BAENKJGNDME, ref FOFLCPGGGPJ CACHKIJPONN)` |
| 0x58e14c0 | `public CameraControllerBase CurrentCameraController()` |
| 0x58e1550 | `public bool IsCurExclusiveCameraController()` |
| 0x58e15a8 | `public void UnloadCurExclusiveCamera(CameraControllerManager.FFPPNGAMDLO BAENKJGNDME)` |
| 0x58e1630 | `public void ChangeCameraToPrevious()` |
| 0x58e1724 | `public void ChangeCameraToFollow(bool NKKBKFCGKEP = False, Player PEKLPBDMGAL, bool GDPGGODAFOH = False, bool APCGGONJNGA = False)` |
| 0x58e184c | `public void StopRebornModeBlackWhiteEffect()` |
| 0x58e19a0 | `public void ClearCurrentTargetEntity()` |
| 0x58e1a34 | `public void ClearAllTargetEntity()` |
| 0x58e1b60 | `public void ClearTargetEntity(FOFLCPGGGPJ CACHKIJPONN)` |
| 0x58e1cf8 | `public void SetCurrentTargetEntity(FOFLCPGGGPJ CACHKIJPONN)` |
| 0x58e1d9c | `public void ShowRebornModeBlackWhiteEffect()` |
| 0x58e2034 | `public CameraControllerManager.FFPPNGAMDLO GetCurrentECameraControllerType()` |
| 0x58e208c | `public CameraControllerManager.FFPPNGAMDLO GetPreviousECameraControllerType()` |
| 0x58e20e4 | `public void CopyPostEffectToCamera(Camera NEPCEDGGCPD)` |
| 0x58e23a4 | `public bool IsLookDownCtrlMode()` |
| 0x58e2404 | `public bool IsTwoDimensionCtrlMode()` |
| 0x58e2464 | `public void CacheServerCameraTransition(string EIEMIDBLMAJ, int KAGNJGBONPJ, float JHFFBEHNCMP)` |
| 0x58e255c | `public CameraControllerManager.FDHAMLKELGA GetCameraTransition()` |
| 0x58e26a4 | `public void .ctor()` |

### `FollowCamera`

- kind: class
- namespace: COW.GamePlay
- base: CameraControllerBase, NNIMOBMFDGD<UGCCameraConfigRepItem>

| offset | type | name |
|---|---|---|
| 0x0000 | public static readonly float | C_OFFSET_RIGHT |
| 0x0004 | public static readonly float | C_OFFSET_RIGHT_PASSENGER |
| 0x0008 | public static readonly float | C_OFFSET_RIGHT_CAMERAMODE |
| 0x000c | public static readonly float | C_OFFSET_UP |
| 0x0010 | public static readonly float | C_OFFSET_FOV |
| 0x0014 | public static readonly float | C_OFFSET_FOV_SKILLSHIELD |
| 0x0018 | public static readonly float | C_OFFSET_UP_PASSENGER |
| 0x001c | public static readonly float | C_OFFSET_UP_CAMERAMODE |
| 0x0020 | public static readonly float | C_FOV_NORMAL |
| 0x0024 | public static readonly float | C_FOV_UGC_1P_MOD |
| 0x0028 | private static readonly float | DBDMGIAAKME |
| 0x002c | public static readonly float | OFFSET_FOR_NORMAL |
| 0x0030 | private static readonly float | NHMHIMMMNCH |
| 0x0034 | private static readonly float | MPFOBDHPICB |
| 0x0038 | private static readonly float | LGAIEKHOAPO |
| 0x003c | private static readonly float | IHCIGLLJIAK |
| 0x0040 | private static readonly float | CPALDNHBJLO |
| 0x0044 | private static readonly float | HODNGPNAFMB |
| 0x0048 | private static readonly float | MGDJMJLCLPB |
| 0x004c | private static readonly float | DEPAPMIAGFN |
| 0x0050 | private static readonly float | ACEFFJGOMPI |
| 0x0054 | private static readonly float | JOFFFHOEOIN |
| 0x0058 | public static float | OFFSET_FOR_STROP |
| 0x005c | public static readonly float | C_OFFSET_UP_SKILLL_SHIELD |
| 0x0060 | public static readonly float | C_OFFSET_BACK_SKILLL_SHIELD |
| 0x0064 | public static readonly float | BackOffsetInRoom |
| 0x0068 | public static readonly float | BackOffsetCannon |
| 0x006c | private static readonly float | JPLOKKDJKNM |
| 0x0070 | private readonly BGCMABMKJJP | NOLINLLKKDJ |
| 0x0070 | public static readonly float | UpOffsetCannon |
| 0x0078 | public float | RightOffset |
| 0x007c | public float | UpOffset |
| 0x0080 | public float | BackOffset |
| 0x0084 | public float | FOVOffset |
| 0x0088 | public float | RightOffsetInRoom |
| 0x008c | public float | UpOffsetInCreep |
| 0x0090 | public float | UpOffsetSurf |
| 0x0094 | public float | UpOffsetCatapult |
| 0x0098 | public float | UpOffsetOnChair |
| 0x009c | public float | UpOffsetOnSeesaw |
| 0x00a0 | public float | m_RightOffset |
| 0x00a4 | public float | m_UpOffset |
| 0x00a8 | private float | JKEKKNPGPKB |
| 0x00ac | protected float | DGKNOMDCLPE |
| 0x00b0 | public bool | IsOnHead |
| 0x00b1 | public bool | NeedUpdate |
| 0x00b4 | public float | CameraCollisionOffsetRight |
| 0x00b8 | public float | CameraCollisionOffsetBack |
| 0x00bc | private float | ELACFMNCFJL |
| 0x00c0 | protected bool | LNGGGIEGKHG |
| 0x00c8 | protected CGKJLKPMGDJ | OAOGOEIJFNI |
| 0x00d0 | private float | LEHBBGNGMBN |
| 0x00d4 | private bool | ACEEHNCHGAN |
| 0x00d5 | private bool | LOEPHOBFMHC |
| 0x00d8 | private float | EKLNNHKIHAA |
| 0x00dc | protected FollowCamera.EMLHBIINBJL | GBHPMKAAIBC |
| 0x00e0 | protected FollowCamera.EMLHBIINBJL | CAOHEKEFLPL |
| 0x00e8 | private HelicopterCameraPassengerPara | NHGADFGCCKJ |
| 0x00f0 | private HelicopterCameraParameter | DNKLGNIOFLI |
| 0x00f8 | protected Vector3 | NIAJLAIGCBN |
| 0x0104 | protected Vector3 | PPNMGDKJMIC |
| 0x0110 | private bool | OJCMHCFDACM |
| 0x0114 | protected Vector3 | BKBDHJPKNDK |
| 0x0120 | protected Vector3 | EFBEAAHFAFK |
| 0x0130 | protected BKBBMOAFKFN | PMENEMMDELF |
| 0x0138 | private bool | LGFENFHKMIB |
| 0x013c | private float | LKANBAMOAKB |
| 0x0140 | private float | LOGBGCNAHKB |
| 0x0144 | private float | LOJGBNCICJK |
| 0x0148 | private float | NNMGLEKDANA |
| 0x014c | private float | CMKPPAIKNBC |
| 0x0150 | private Quaternion | HDGHBGGKHEA |
| 0x0160 | private float | NKDPFJENMLA |
| 0x0164 | private float | BHLFKGMNDMP |
| 0x0168 | private bool | MPGBHLIPAGN |
| 0x016c | private float | KJDOCABMMIA |
| 0x0170 | private float | IAAPHGGNMMO |
| 0x0174 | private float | HGLOMALEDAA |
| 0x0178 | private Vector2 | HHJOPHAKKGC |
| 0x0180 | private AnimationCurve | IOIKEOPNGEL |
| 0x0188 | private bool | HBBAJKJPGME |
| 0x018c | private EDHCPBKNAIF | DMAFAFLNCOJ |
| 0x0190 | private CKJNLJCMDEB | HLNECBDJBHC |
| 0x0194 | private float | AEBADBBKOFA |
| 0x0198 | private float | FNNBHKMIBAL |
| 0x019c | private float | GKEPCKBHDMC |
| 0x01a0 | private float | KLOMFIFEMIJ |
| 0x01a4 | private float | JPGHLIDMPPN |
| 0x01a8 | private float | APJPKHHMIND |
| 0x01ac | private float | FCIIGACEAPL |
| 0x01b0 | private float | DDEOEJKBFLN |
| 0x01b4 | private float | BAEEMIAFGMF |
| 0x01b8 | private float | PEPKOKCIDFC |

| RVA | signature |
|---|---|
| 0x58e9f74 | `public override void OnCameraChanged()` |
| 0x58ea530 | `public void .ctor()` |
| 0x58ea788 | `protected override void PFOGMCJCIDH()` |
| 0x58edc18 | `private void Start()` |
| 0x58edd8c | `public void SetOffestRightAndBack()` |
| 0x58ee234 | `protected Player GLPHJGNLFLO()` |
| 0x58ee3d4 | `public void SetOffestFOV()` |
| 0x58ee538 | `protected virtual float JCIKHCGAEDD()` |
| 0x58ee590 | `public virtual float get_OffsetForNormal()` |
| 0x58eebc8 | `private float JPKFKOHCPNN()` |
| 0x58eed38 | `private float MCODEMMHAHN()` |
| 0x58eef50 | `public virtual float GetFovNormal()` |
| 0x58eeffc | `private bool NKEDMNLLMPA()` |
| 0x58ef09c | `private bool OPJCCEEIMJE(Player PEKLPBDMGAL)` |
| 0x58ef1a4 | `private bool LBCOLOPHCMD(Player PEKLPBDMGAL)` |
| 0x58ef29c | `public virtual float GetCapSuleOffsetZ()` |
| 0x58ef2f4 | `private bool POMCDJFHLLC(Player PEKLPBDMGAL, bool MBBDCFJCAJL)` |
| 0x58ef558 | `protected virtual float BLOHHEDFPIL(Player PEKLPBDMGAL)` |
| 0x58efa40 | `private float IDACLEEHEJC(float AMLIPAOPDKI, float PNLMIMIPLHB)` |
| 0x58efc78 | `protected virtual float HDAEDGIKAPM(Player PEKLPBDMGAL, Vector3 POGPKBKBDKB, Vector3 PPJJMPGHLDC)` |
| 0x58f0230 | `protected virtual float FDIFAMGMKKF(Player PEKLPBDMGAL)` |
| 0x58f0728 | `private float KENGGBKNENN(Vector3 AANMOCNOICI, Vector3 IHIEMCPENJE, float JIFHJIPEGHF, float EJDLKKEEOMA, string GGEKPJGFJDB)` |
| 0x58f08d0 | `private bool PGAIFNOGDAN(CGKJLKPMGDJ OIPPGBOECEM, string BDLOEIGLBFL)` |
| 0x58f09fc | `protected float NCKBBAMCFAD(Vector3 AANMOCNOICI, Vector3 IHIEMCPENJE, bool DOIPDPONJLH, float APFEKALOLCM, string GGEKPJGFJDB)` |
| 0x58f1174 | `private Quaternion GMCEGPKLPOB(Quaternion FIDDLEBHDLH)` |
| 0x58f1610 | `public void ForceUpdate()` |
| 0x58f1678 | `private FOFLCPGGGPJ HDELNFPPPOO(Player PEKLPBDMGAL)` |
| 0x58f1810 | `protected Player PEBCGGNHEEO()` |
| 0x58f1a18 | `protected Quaternion KAAKGKFPGDO()` |
| 0x58f1af0 | `public Vector3 GetTransPos()` |
| 0x58f1bf0 | `protected void NLDAHKCKEMD()` |
| 0x58f1d08 | `protected virtual Quaternion PCICJCEKIPC()` |
| 0x58f1df8 | `private Quaternion AODFGJJENNI(bool LOPHGFHNKCM = False)` |
| 0x58f2200 | `private Quaternion KLLBIEHAGGG()` |
| 0x58f2348 | `protected Vector3 ALHGMLGMNDP(Player PEKLPBDMGAL, bool LOPHGFHNKCM = False)` |
| 0x58f2fd0 | `private void PBMNGPIDCBH(ref float CGHJADKDPKE, ref float PBNDDBLBMHL)` |
| 0x58f3254 | `private float JCCBILAJFMJ(Vector3 JBAGFNBLJJJ, Vector3 IHIEMCPENJE, float NCIFOKIIKBJ, float EJDLKKEEOMA, string GGEKPJGFJDB)` |
| 0x58f3548 | `private void JEGCENCHNLK(Player PEKLPBDMGAL, Vector3 IHIEMCPENJE, bool NDKIKHCIIEB)` |
| 0x58f3758 | `public Vector3 GetTransCameraFollowPos()` |
| 0x58f37c8 | `public Vector3 get_CurrentRefPosition()` |
| 0x58f382c | `protected override void PLKJPBJIIHF()` |
| 0x58f3a4c | `public void StopZoomOutCameraAnimation(EDHCPBKNAIF BCJDDPKGBCH, bool NFLNDAMHNDA = False)` |
| 0x58f3ad4 | `public void UpdateCurrentHelicopterPassengerParam(int MMCLJBLFCNN)` |
| 0x58f3d14 | `public HelicopterCameraPassengerPara GetCurHelicopterPassengerParam()` |
| 0x58f3d74 | `public bool get_IsZooming()` |
| 0x58f3ddc | `public void SetZoomDest(float PBJGHCLELCH, float AELLINGBLKF = 0)` |
| 0x58f3ee0 | `public void SetZoomDestDefault(float GFIOLAJIDDC = 0)` |
| 0x58f3fe8 | `public void ForceSetFovToLerpDestination()` |
| 0x58f4050 | `public void ForceSetOffsetToLerpDestination()` |
| 0x58f445c | `private void AHBGMBPCBJA(ref float CNPKGPPDBDK, ref float ELPPACPCBAI)` |
| 0x58f4560 | `public float GetDistanceToTarget()` |
| 0x58f4720 | `public float GetMaxDistanceToTarget()` |
| 0x58f47d8 | `public void BeginLerpBackOffset(float GIGFCMDMCAD, float KHIFJNBCEDN = -1)` |
| 0x58f494c | `public bool get_IsLerpingBackRightUp()` |
| 0x58f49e4 | `public void BeginLerpBackRightUpOffset(float GIGFCMDMCAD)` |
| 0x58f4c60 | `public void InitBackOffsetFromWorldPosition(Vector3 HFHFHAPAIJK)` |
| 0x58f4e58 | `public void InitOffsetOnLerpBegin()` |
| 0x58f4ec0 | `public bool IsOffsetLerpBackProtecting(float ACFLHLKMANF)` |
| 0x58f4f6c | `public void SnapToFollowTarget()` |
| 0x58f538c | `public override Vector3 get_TransTargetPos()` |
| 0x58f5400 | `protected virtual Vector3 LHBCIECJPAO()` |
| 0x58f5634 | `public override Quaternion get_TransTargetRot()` |
| 0x58f5694 | `public virtual void RefreshState(UGCCameraConfigRepItem GNEBGNIEFLC)` |
| 0x58f5aa4 | `public void InitManually(HADPGKIIDLM LEDJFEEHIAO, float AELLINGBLKF, float BHBKCJGNLFG, float JGHGHAHEOGD, float MCPNFCIGEKH, Vector3 AFNBCHPILLE, ALLBABCPPPA AGDKEFCBBGK, PFHKOCHOHMF PHAHJNLJJOP, FOFLCPGGGPJ APADNMMJEJG)` |
| 0x58f5ba0 | `public void UninitManually()` |
| 0x58f5bfc | `public void ClearTrans()` |
| 0x58f5c68 | `public void SetParameters(float DDACKKPCLOB, float JDMFPNKEILP, Vector3 IANMPJDCFKA, float NECJOKLGGAD, AnimationCurve PLBECIFMEHF)` |
| 0x58f5d40 | `public void SetIsInNinthArea(bool HBBAJKJPGME)` |
| 0x58f5da8 | `public void StartZoomoutAnimation(EDHCPBKNAIF BCJDDPKGBCH, float KCFCJHGHKPD, float JHJAOBOBMGK, float BAKOLPNEEPL, float ODCNNEJOHCH = 5, float MNNAHABDGDM = 0)` |
| 0x58f5e8c | `public void BeginReturnFromZoomOut(EDHCPBKNAIF BCJDDPKGBCH, float BAKOLPNEEPL)` |
| 0x58f5f30 | `private static void .cctor()` |
| 0x58f5fc8 | `public void <>iFixBaseProxy_OnCameraChanged()` |
| 0x58f5fd0 | `public void <>iFixBaseProxy_PFOGMCJCIDH()` |
| 0x58f5fd8 | `public void <>iFixBaseProxy_PLKJPBJIIHF()` |
| 0x58f5fe0 | `public Vector3 <>iFixBaseProxy_get_TransTargetPos()` |
| 0x58f5fe8 | `public Quaternion <>iFixBaseProxy_get_TransTargetRot()` |

