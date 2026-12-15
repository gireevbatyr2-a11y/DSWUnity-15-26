# Atlas — 4 classes

### `Avatar`

- kind: class
- namespace: UnityEngine
- base: Object

| RVA | signature |
|---|---|
| 0x8cde364 | `public bool get_isValid()` |
| 0x8cde3b4 | `public bool get_isHuman()` |
| 0x8ce1278 | `private void .ctor()` |
| 0x8ce1300 | `public HumanDescription get_humanDescription()` |
| 0x8ce137c | `private void get_humanDescription_Injected(out HumanDescription ret)` |
| 0x8ce13e0 | `internal void SetMuscleMinMax(int muscleId, float min, float max)` |
| 0x8ce1460 | `internal void SetParameter(int parameterId, float value)` |
| 0x8ce14d8 | `internal float GetAxisLength(int humanId)` |
| 0x8ce1584 | `internal float Internal_GetAxisLength(int humanId)` |
| 0x8ce15e8 | `internal Quaternion GetPreRotation(int humanId)` |
| 0x8ce1680 | `internal Quaternion Internal_GetPreRotation(int humanId)` |
| 0x8ce16f0 | `internal Quaternion GetPostRotation(int humanId)` |
| 0x8ce1788 | `internal Quaternion Internal_GetPostRotation(int humanId)` |
| 0x8ce17f8 | `internal Quaternion GetZYPostQ(int humanId, Quaternion parentQ, Quaternion q)` |
| 0x8ce18e8 | `internal Quaternion Internal_GetZYPostQ(int humanId, Quaternion parentQ, Quaternion q)` |
| 0x8ce1970 | `internal Quaternion GetZYRoll(int humanId, Vector3 uvw)` |
| 0x8ce1a30 | `internal Quaternion Internal_GetZYRoll(int humanId, Vector3 uvw)` |
| 0x8ce1aac | `internal Vector3 GetLimitSign(int humanId)` |
| 0x8ce1b48 | `internal Vector3 Internal_GetLimitSign(int humanId)` |
| 0x8ce1bbc | `private void Internal_GetPreRotation_Injected(int humanId, out Quaternion ret)` |
| 0x8ce1c28 | `private void Internal_GetPostRotation_Injected(int humanId, out Quaternion ret)` |
| 0x8ce1c94 | `private void Internal_GetZYPostQ_Injected(int humanId, ref Quaternion parentQ, ref Quaternion q, out Quaternion ret)` |
| 0x8ce1d1c | `private void Internal_GetZYRoll_Injected(int humanId, ref Vector3 uvw, out Quaternion ret)` |
| 0x8ce1d9c | `private void Internal_GetLimitSign_Injected(int humanId, out Vector3 ret)` |

### `AvatarManager`

- kind: class
- namespace: COW.GamePlay
- base: MonoBehaviour

| offset | type | name |
|---|---|---|
| 0x0000 | public static int | LOCAL_PLAYER_TEXTURE_SCALE |
| 0x0004 | private static bool | AABGAOEIFDO |
| 0x0008 | private static int | BBJFDOPEMJF |
| 0x000c | private static int | CCPPPEPJODO |
| 0x0010 | private static List<string> | ICBMIBNCIGO |
| 0x0018 | private static Dictionary<string, Player.BFOONIGAIFK> | JHPCFDALDNM |
| 0x0020 | public SharedColorTable | SkinColor |
| 0x0020 | private static readonly Dictionary<int, string> | FMIAHJOJCCO |
| 0x0028 | private OverlayColorData | CALLIKAEKJG |
| 0x0028 | private static readonly Vector3 | BPILONEGNHG |
| 0x0030 | private OverlayColorData | ALIOICDNLLC |
| 0x0034 | private static readonly Vector3 | LDIHPEHMIFN |
| 0x0038 | public bool | NeedRebindOnCharacterUpdate |
| 0x0039 | public bool | IsChangedToDefaultModel |
| 0x003a | public bool | IsEquippedParachuteBag |
| 0x003c | private int | OMAOGMAOAGF |
| 0x0040 | private ulong | GLHLLPGIDCH |
| 0x0040 | private static readonly Vector3 | DBLMKBOEDKL |
| 0x0048 | private LazyDictionary<uint, List<int>> | ANOLEKFCOEL |
| 0x0050 | private bool | HBKBMFNGFPP |
| 0x0050 | private static ResourceID[] | CPKFELPCHPN |
| 0x0058 | public AvatarManager.JMEFEKOEIJG | OnCustomUMAUpdated |
| 0x0060 | private bool | MNCBOGOAKKL |
| 0x0068 | private List<int> | AEDBHHMJNBC |
| 0x0070 | private int | ICFLNENFIDG |
| 0x0078 | private LazyDictionary<int, bool> | HGBOFFJIIOA |
| 0x0080 | private UIModelTailor | OHBODHINJDM |
| 0x0088 | private LazyDictionary<int, List<ParticleSystem>> | MEENKAAKMOO |
| 0x0090 | private LazyDictionary<uint, AvatarManager.NOHPJECDGKD> | IKKBMEAKBLM |
| 0x0098 | private LazyDictionary<uint, bool> | MIBBEPOAHOD |
| 0x00a0 | private LazyDictionary<uint, bool> | OFPFEBNEAAI |
| 0x00a8 | private LazyDictionary<uint, IngameAvatarClothEffectComponent.ClothEffectObject> | EKBFPDJMKDG |
| 0x00b0 | private LazyDictionary<int, AvatarManager.DILDMEFOPJI> | EFBBBMLHLIN |
| 0x00b8 | public bool | IsRecycled |
| 0x00c0 | public AvatarManager.INOJDEDMHGF | m_PAvatarData |
| 0x00c8 | private ITransformNode | DDJKOKEDCGI |
| 0x00d0 | private ITransformNode | DCICIKHLMEH |
| 0x00d8 | private ITransformNode | IACPFNBOKEP |
| 0x00e0 | private ITransformNode | CDLNNAGOKMC |
| 0x00e8 | private GameObject | EAPNHINCPEC |
| 0x00f0 | private ITransformNode | AIBIPBBEEDJ |
| 0x00f8 | private GameObject | DNPMDDGBLCH |
| 0x0100 | private ParticleSystem[] | CHFANEMCNJD |
| 0x0108 | private GameObject | ABHEDONJFFK |
| 0x0110 | private GameObject | AMPIOELCKDI |
| 0x0118 | private GameObject | BAJCCBNJJDG |
| 0x0120 | private Dictionary<int, AvatarManager.MNMKILPEHBC> | INALHGNHGLM |
| 0x0128 | private Dictionary<uint, AvatarManager.MNMKILPEHBC> | FDJMGLKDMAJ |
| 0x0130 | private LazyDictionary<uint, GameObject> | DAJJFANCFOM |
| 0x0138 | internal IUmaAvatar | LHEDBMJJOLM |
| 0x0140 | public IngameAvatarClothEffectComponent | m_ClothEffectComponent |
| 0x0148 | public IngameAvatarMaterialAnimComponent | m_MaterialAnimComponent |
| 0x0150 | public IngameAvatarWeaponEffectComponent | m_WeaponEffectComponent |
| 0x0158 | private GameObject | DEELMNKAAAM |
| 0x0160 | private AvatarManager.PrefabBackPackCtrl | FPLAEEBAOFE |
| 0x0168 | private int | GLBDMHJDOPM |
| 0x016c | private int | JFMLOPPILKH |
| 0x0170 | private int | KLFCJICEIKC |
| 0x0174 | private int | AOPCIFBFKML |
| 0x0178 | private int | MDDPFIFFHCP |
| 0x017c | private int | ELFDIJMNJGN |
| 0x0180 | private int | NKAAIBDPBPH |
| 0x0184 | private int | GJPENDKGMOD |
| 0x0188 | private readonly Dictionary<string, uint> | LMMCCEEJKDM |
| 0x0190 | private readonly Dictionary<string, HashSet<string>> | KBJFGHGIJHA |
| 0x0198 | public AvatarSuitData | m_AvatarSuit |
| 0x01a0 | private ResourceID | MFMNIIIPFBB |
| 0x01a4 | private bool | <BONJEIIECCM>k__BackingField |
| 0x01a5 | public bool | init |
| 0x01a8 | private Player | <NPMJLIMGKPA>k__BackingField |
| 0x01b0 | private EntityVisualEffectManager | INGHMHFMLBP |
| 0x01b8 | private VisualEffectLoadMethod | HFBGADBFNGA |
| 0x01c0 | private EPPlayerInfo | <JJBLADECBDN>k__BackingField |
| 0x01c8 | private bool | AKAABNNCHNA |
| 0x01c9 | private bool | OJPHEKOOGMH |
| 0x01d0 | private string | AOHGAAENEJL |
| 0x01d8 | private uint | MOBIDGIEPGP |
| 0x01dc | private bool | GEHLFGKACGO |
| 0x01dd | private bool | HLJGLNJLDJP |
| 0x01e0 | private uint | FEKCGDKAINJ |
| 0x01e4 | private bool | FIOLFLEEEOK |
| 0x01e8 | private UMAContextSimple | INFLAFGHMLA |
| 0x01f0 | private float | EOJGPCMCLPG |
| 0x01f4 | private bool | OFEJJLGDLEB |
| 0x01f5 | private bool | JKACLOCKKPH |
| 0x01f6 | private bool | IHHKOHFHOLN |
| 0x01f7 | private bool | JOLDHGHKNMC |
| 0x01f8 | private bool | KPCHKKKPLKD |
| 0x01f9 | public bool | SkipBuildForSyncPropertyIfNotVisible |
| 0x01fa | private bool | EEFMKLIJMNE |
| 0x01fb | private bool | OCJGHNHKFLI |
| 0x01fc | private uint | HPEFPLLMCKH |
| 0x0200 | private uint | LIICCBGFCFM |
| 0x0204 | private bool | KCHOGEDHIEC |
| 0x0205 | private bool | DLCDMLNHLHO |
| 0x0206 | private bool | AIDIJBAALCI |
| 0x0208 | private int | CEOKLLFMHKL |
| 0x0210 | public Dictionary<uint, RenderTexture> | JerseyNumberTextureDic |
| 0x0218 | public int | JerseyNumber |
| 0x0220 | public string | Nickname |
| 0x0228 | public uint | LastCustomClothSlot |
| 0x0230 | private List<uint> | CDNOGPJDLDD |
| 0x0238 | private bool | OCGDMOGBHJI |
| 0x0239 | private bool | IIOAAKPNCDC |
| 0x0240 | private Dictionary<string, int> | IEBMJELCJBI |
| 0x0248 | private uint | COCCPOFBPIP |
| 0x024c | private uint | CHLHGJPKFNE |
| 0x0250 | private uint | BGAPILBAAJD |
| 0x0254 | private uint | LFAEIOIKNIG |
| 0x0258 | private bool | BHOGPBOLGGI |
| 0x025c | public UMAData.EffectType | m_NoUmaEffectType |
| 0x0260 | private bool | PMKHHPHBJMA |
| 0x0268 | private List<EventClothEffectsData> | MLGLLCAILPB |
| 0x0270 | private List<EventClothEffectsData> | OHGMBOEOFOB |
| 0x0278 | private List<string> | BIBONGDKIKP |
| 0x0280 | private List<int> | AGCHGICLIOH |
| 0x0288 | private uint | BCKDNODKDMA |
| 0x028c | private uint | KNKJALMGDBF |
| 0x0290 | private EpicClothesTextData | HJHJFFINOAL |
| 0x0298 | private ResourceID | OIEEIGGIEOI |
| 0x02a0 | private GameObject | BMACFEMPMNM |
| 0x02a8 | private bool | ODGOOCKPDPA |
| 0x02a9 | private bool | OJNNLFLNOPL |
| 0x02ac | private ResourceID | CBEOLFJNEJH |

| RVA | signature |
|---|---|
| 0x5885654 | `public static int get_AuroraBoy1PRenderQ()` |
| 0x5885700 | `public static int get_TRANSPARENT_RENDERQUEUE()` |
| 0x58857ac | `private int HKJBDDAMGDG()` |
| 0x588584c | `public ulong get_EffectTriggerClientValue()` |
| 0x58858ac | `private UIModelTailor HHBGMANPFPK()` |
| 0x5885978 | `public void EnterEffectTriggerClientInNeed()` |
| 0x5885c84 | `public void OnEffectTriggerClientValueChanged(object[] OAEELBGBGAJ)` |
| 0x5886008 | `public void OnMapEnemyEffectStart()` |
| 0x58860c4 | `private void APHHGCDDKFL()` |
| 0x58863a0 | `private void HNMBLOMDKIL(bool OCNNHFFGANO)` |
| 0x58864c0 | `public void Recycle()` |
| 0x5886848 | `public void SwitchEffect(UMAData.EffectType DIJBBHKLLNA)` |
| 0x5886c44 | `public void ClearTriggerEffect()` |
| 0x5886e48 | `public void ClearSlotsTextures()` |
| 0x5887158 | `public void OnReUse()` |
| 0x58871c4 | `public void SetVisible(bool DKKDOODLGPK, bool ICAABDBJJIO = False)` |
| 0x5887c8c | `public void OnMapEnemyEffectStop(object[] OAEELBGBGAJ)` |
| 0x5887cf4 | `public void OnMapEnemyEffectStop()` |
| 0x5887e24 | `private ResourceID KNIFOPFFDED(int ODDPIECAOIA, bool ODMBMPGHCGI = False, bool JKNEBKDKLOF = False)` |
| 0x5888084 | `public void StartTriggeredEffect(int ODDPIECAOIA, ResourceID KOOLDCOGAOJ)` |
| 0x5888288 | `private void HGPEKJEDCKD()` |
| 0x5889b28 | `public void StartTriggeredEffect(int ODDPIECAOIA)` |
| 0x588a498 | `public void StopTriggeredEffect(int ODDPIECAOIA, bool NFLNDAMHNDA = False)` |
| 0x588a82c | `private void BBKACEHKIAO(object[] OAEELBGBGAJ)` |
| 0x588abe0 | `public GameObject get_AvatarGO()` |
| 0x588ac40 | `public bool get_DynamicAvatarReady()` |
| 0x588ac48 | `public void set_DynamicAvatarReady(bool BOKHFCBMCAB)` |
| 0x588ac50 | `public Player get_OwnerPlayer()` |
| 0x588ac58 | `private void APHMIDDIBOC(Player BOKHFCBMCAB)` |
| 0x588ac64 | `public EPPlayerInfo get_OwnerEPPlayer()` |
| 0x588ac6c | `private void JFPLKGHCPLP(EPPlayerInfo BOKHFCBMCAB)` |
| 0x588ac78 | `private static ResourceID IFGGPBBKLCG(bool IAJMFJAAPKI, bool IMJNJDEMJKD, bool MCCKMDCINGI)` |
| 0x588aeb0 | `public static AvatarManager CreateEpAvatar(bool IMJNJDEMJKD)` |
| 0x588b038 | `public void InitElitePassPlayer(bool FAHCFNHEALM)` |
| 0x588bcd0 | `public static uint CreateEpAvatarAsync(bool IMJNJDEMJKD, Action<AvatarManager> DNLGHLJNMHH)` |
| 0x588beec | `public static AvatarManager CreateUGCAvatar(bool IMJNJDEMJKD, bool LBNMGMJCEBJ)` |
| 0x588c054 | `public void UGCInitCustom(bool LBNMGMJCEBJ = False)` |
| 0x588db18 | `public void Init(Player MBIDECIOIBM)` |
| 0x588fc00 | `public bool IsFemale()` |
| 0x588fcbc | `private bool NCBJDIIEEMI()` |
| 0x588fdb4 | `private void GLMFJIFNEME(bool DLFEPNJMMGF)` |
| 0x5890268 | `public void SetLayerRecursively(GameObject NPAOJCLNIEK, int PBBDDGIOOAK)` |
| 0x589044c | `private bool MKDJBEPJGJA()` |
| 0x58904a4 | `public void SetIsWithoutPlayerAvatar()` |
| 0x5890508 | `public bool InitArtModel(bool FAHCFNHEALM)` |
| 0x5891214 | `public void UGCSyncCustomAvatar(uint JOJPDBIACBM, uint OCLHIJILFMF, uint EDNOLCMMGEA)` |
| 0x58914e0 | `public void ChangeRace(string EGENOHBLDJP)` |
| 0x589163c | `public void UGCChangeACByWeaponWithoutPlayer(uint OCLHIJILFMF, bool LBNMGMJCEBJ)` |
| 0x5891bc8 | `public static ResourceID CalcAnimatorResIDByWeaponInfo(HBIBDMMOOOK.ELNCBDCJNLC JGEKBDMJIME, int OGGDBELCOHF, bool LBNMGMJCEBJ)` |
| 0x58923c4 | `private bool HCKBLINKAJN(SkinDataManager.SkinType DKDIDIBLJMK)` |
| 0x58924b4 | `private bool HAMJKFLPDJB()` |
| 0x5892588 | `private bool MKICCHELFPC()` |
| 0x5892670 | `private GameObject PNCAAOBHPHF(string GDEOFEHCPNH)` |
| 0x58928b0 | `private bool EHKNBDLIKOF()` |
| 0x5892998 | `public void UGCEquipBagSkinWithoutPlayer(uint EJBKFKEPAMD)` |
| 0x5892ae4 | `public void RemoveClothEffect(UIModelAvatarBase.EWardrobeType COHKKOFGMFC)` |
| 0x5892bd0 | `private void NNEGNEOCPHH(IJHHJLDNMGH JBNHNANCEJD, KAOANCLHAEL DGNKBKACJGN, uint JLKDJLHNALN = 0)` |
| 0x5893b0c | `public void RefreshBackPackSkinForSocialLobby(uint EJBKFKEPAMD)` |
| 0x5893c74 | `public void ResetEventClothesEffectsInited()` |
| 0x5893ccc | `public void RefreshClothesForSocialLobby(List<uint> OMNNPJCLEHO, bool EEBKPEJKDPO = False, List<AccountCollectionCustomItemInfo> JOFKHJHJAKG, string CMONCLMOKIK = "")` |
| 0x58944ec | `public void UpdateAvatarSlot(string HBJHIJKHKLA, int NHEAPHCCIJK, bool LODMNECLHEP = False)` |
| 0x58947e8 | `private void NJGNDOBFLBG()` |
| 0x5894860 | `private void PKFIAKHDPHP(bool JBNPMOMJPBA = False)` |
| 0x58952cc | `private void FBGEIHGBNIA()` |
| 0x58955a4 | `private void EALHIJMKDLI()` |
| 0x58956f0 | `private void HJHHPEJHCBE()` |
| 0x5895800 | `private void KOHMHCMKJCA()` |
| 0x58959e4 | `public bool UpdateClothesForSocialLobbyLight(List<uint> OMNNPJCLEHO, List<AccountCollectionCustomItemInfo> JOFKHJHJAKG, string CMONCLMOKIK = "")` |
| 0x5896240 | `private static bool CLHAMKPECOA(List<uint> KDFBHPBEPNC, List<uint> DNIGJHMHBCL)` |
| 0x58963b4 | `private static bool CHCEFDGABIN(List<AccountCollectionCustomItemInfo> KDFBHPBEPNC, List<AccountCollectionCustomItemInfo> DNIGJHMHBCL)` |
| 0x58965b0 | `private int CKGNCKOPKPP(List<uint> LNEIFJNJOAM, uint JOJPDBIACBM)` |
| 0x58968e8 | `public void UpdateFace(uint JOJPDBIACBM, bool JBNPMOMJPBA = False)` |
| 0x5897494 | `public void UnequipBagByAvatarUnequip()` |
| 0x5897544 | `private bool PBPMFGHIPPG(List<uint> LNEIFJNJOAM, bool KABNJPJKCIN, bool OOEEMEOBIMN, bool LJMPLNODOHE, bool LFBKGAJKMHF)` |
| 0x5897610 | `private bool COILAALPFHD()` |
| 0x5897840 | `private bool OEFHKFABHIO(List<uint> LNEIFJNJOAM)` |
| 0x5897d0c | `public bool HasReadyJerseyClothForSocialLobby()` |
| 0x5897d84 | `public void BindBattleBoardPlayerAnimation(AvatarManager.INOJDEDMHGF FPKKHMGHNMC, bool HFJEHHOIHOD = True)` |
| 0x589817c | `public void BindTargetAnimatorController(ResourceID NEBDDLAODMN, ResourceID FALLBBOJJID)` |
| 0x5898418 | `public void BindEPPlayerAndUpdateAnimation(EPPlayerInfo MBIDECIOIBM, bool BDELCHMILLL = True)` |
| 0x58984ac | `public void BindEPPlayer(EPPlayerInfo MBIDECIOIBM)` |
| 0x5898a00 | `public void UpdateEPPlayerAnimation()` |
| 0x5898c58 | `public void UpdateEPPlayerAnimation(ResourceID KOOLDCOGAOJ)` |
| 0x5898e88 | `public void BindArenaNPCPLayer(EPPlayerInfo MBIDECIOIBM, ResourceID LKAMPJOEMIP)` |
| 0x5898f14 | `public void UpdateAreanaNPCPlayerAnimation(ResourceID LKAMPJOEMIP)` |
| 0x5899144 | `public void SyncGenderFromAvatarId(uint JOJPDBIACBM)` |
| 0x5899200 | `public void ClearPlayerSlots()` |
| 0x589932c | `public void ClearSetSlot()` |
| 0x5899464 | `public void UpdateAvatarForce()` |
| 0x5899564 | `public void AddUMAFinishUpdateCallBack(UMAData.CharacterUpdatedDelgate EADEBDGIIMG)` |
| 0x58997b8 | `public void RemoveUMAFinishUpdateCallBack(UMAData.CharacterUpdatedDelgate EADEBDGIIMG)` |
| 0x5899a14 | `public void SetLocalPosition(Vector3 AKCOEBCBIEP)` |
| 0x5899ad4 | `public void ResetLocalPosition()` |
| 0x5899bcc | `public void SetSwimSurfDeadPostion()` |
| 0x5899ddc | `public Vector3 GetLocalPosition()` |
| 0x5899e48 | `public void SetAnimator(Animator GKNDNFNLHDE, bool ADCNKNBLIGE, bool DCMDJIIGJLB)` |
| 0x589a070 | `public void SetForceAnimatorAlwaysAnimate(bool GDPGGODAFOH)` |
| 0x589a268 | `public bool get_IsUMADataDirty()` |
| 0x589a398 | `private bool JHFIKCHAJGO()` |
| 0x589a44c | `public bool UpdateCloth(uint AKNPMCNAMKG, bool LBNMGMJCEBJ = False, bool LODMNECLHEP = False)` |
| 0x589a700 | `private void BNMILAEPKPD(uint HAIEDAHKOMF, ref bool NMBLLEFOGNH, ref bool GIIMDAPGBOD, ref bool KPLPABMADNC, ref bool MLHNHBPPIBL, ref bool MOOEGHGGMNC, ref bool GLOCDHDDLMF, ref bool OBIDNHALFBB)` |
| 0x589a880 | `private void LIMOKJGAAFF(bool NMBLLEFOGNH, bool GIIMDAPGBOD, bool KPLPABMADNC, bool MLHNHBPPIBL, bool MOOEGHGGMNC, bool GLOCDHDDLMF, bool OBIDNHALFBB)` |
| 0x589aa6c | `private bool DKMEFGJDLLB()` |
| 0x589ace0 | `public void UGCHideClothesEffect(bool FLOJKDDHDGM)` |
| 0x589ad7c | `public void ClearAllClothes(bool LIPBHIJOKAM = True, bool LODMNECLHEP = False)` |
| 0x589b140 | `private void JOBHIOCACJA()` |
| 0x589b1fc | `public void SetSkillClothesEffectVisible(bool AKDICDFEKAA)` |
| 0x589b2f4 | `private bool IIEKNBFCCHA()` |
| 0x589b49c | `private void CCJCIJBADDC()` |
| 0x589b67c | `private void LDJANDBCBHC(Dictionary<int, IngameAvatarClothEffectComponent.ClothEffectObject> CCKOPBPBPFH, bool JIOKIKKONKH)` |
| 0x589bbc8 | `private void ONHECDAMCLF()` |
| 0x589bc84 | `private void ONHECDAMCLF(List<uint> LNEIFJNJOAM)` |
| 0x589c2f0 | `private void EHDGBMCDMKP(uint JOJPDBIACBM, uint AKNPMCNAMKG, AvatarWardrobeData JPDOKAFOHED, bool LBNMGMJCEBJ, bool BLLGFPFHDLL, bool ADCNKNBLIGE)` |
| 0x589c928 | `private void HHOPIFDDPMM(List<uint> LNEIFJNJOAM)` |
| 0x589d10c | `private void HHOPIFDDPMM(AvatarWardrobeData HPJJAMACLBJ)` |
| 0x589d55c | `private ResourceID ICAADNDNNDI(ClothesTriggerData OHAHNOKBDOG, bool LBNMGMJCEBJ)` |
| 0x589d6c0 | `private void FJEJAIIMIJF(uint[] HNIFKDDKBDK, bool NLKHMMLJENF, bool MNOEKOADCFI)` |
| 0x589d7e0 | `private uint[] PPJBOGMANOJ(uint[] GHBGFAGELFK, uint[] EPJDANEPAAC)` |
| 0x589d91c | `private void KIBMIGLOKHO(ResourceID DBLLPDBOOOE, UIModelAvatarBase.EWardrobeType DPKICPOJAJA, bool JIFBCDLKKKG = False, uint[] CJMHLGOGIOO, bool CBGPAEEIHDJ = False)` |
| 0x589dbfc | `private void AAIHNFDJLDJ(ResourceID DBLLPDBOOOE, UIModelAvatarBase.EWardrobeType DPKICPOJAJA, bool NHFIMMKPIIC = False, bool JIFBCDLKKKG = False, uint[] CJMHLGOGIOO, bool MICFDAPMLJE = False, bool FBNKFMKKHGI = False)` |
| 0x589e0a0 | `private void FPDKLINCJHM(UIModelAvatarBase.EWardrobeType DPKICPOJAJA, uint OAPCILGOIKC, int DMONJFPKHBE = 0)` |
| 0x589e584 | `private void BNADCLFELHD(ResourceID DBLLPDBOOOE, UIModelAvatarBase.EWardrobeType DPKICPOJAJA, bool NHFIMMKPIIC = False, bool JIFBCDLKKKG = False)` |
| 0x589e6ec | `protected Transform CNDHCECGEMH(UIModelAvatarBase.EWardrobeType OECMNKCOMAD)` |
| 0x589e79c | `public void InitSingleGameAvatarData()` |
| 0x589ee8c | `public void SyncAvatarProperties(AvatarManager.INOJDEDMHGF KEJIFICDKFF, bool FELGCDMIONO = True, bool NIFPAOEHLII = False)` |
| 0x589f5a0 | `public bool IsSimple3PModel(bool BLFFINIELBC = False)` |
| 0x589f6bc | `public void ChangeAvatarIdToDefault()` |
| 0x589f7a8 | `private bool PLDODLOCDBH()` |
| 0x589f91c | `private void ABOFNPMMLAG(bool JBNPMOMJPBA = False)` |
| 0x589fe60 | `public string GetNickname()` |
| 0x589ff68 | `public void SetJerseyNumberTexture(RenderTexture JCPBEIOAAOP, uint PJIFAOOGBMI, bool OOKPMIANOIH = True, uint AKNPMCNAMKG = 0)` |
| 0x58a03c0 | `public void RefreshJerseyNumber()` |
| 0x58a0904 | `public void RefreshJerseyNumberInternal(int HOMKOCNEFCN, uint AKNPMCNAMKG)` |
| 0x58a0e20 | `private void LBNHPPEIFEI(bool HFMBJKAPPFE, RenderTexture JCPBEIOAAOP, uint PJIFAOOGBMI, string GDEOFEHCPNH, int HOMKOCNEFCN, uint AKNPMCNAMKG)` |
| 0x58a1098 | `public void SetOverrideDecalTexture(Texture LNBCAGNJGDF, uint AKNPMCNAMKG, int NHEAPHCCIJK)` |
| 0x58a11d0 | `public bool CanSimple3P()` |
| 0x58a1588 | `public bool IsSimple3PAttachment()` |
| 0x58a1698 | `public static bool SkipAllVestSlotAttachment()` |
| 0x58a1744 | `public void TryEnableSharedUMA()` |
| 0x58a1a78 | `public void UnequipBackpack()` |
| 0x58a1b88 | `private void PEFIPJCBEHM(IJHHJLDNMGH JBNHNANCEJD, KAOANCLHAEL DGNKBKACJGN)` |
| 0x58a1eb8 | `public void DisableSharedUMA()` |
| 0x58a218c | `public void EquipParachuteBag()` |
| 0x58a2238 | `public void EndCabinWaitingPhase(bool FELGCDMIONO, bool MILNEIGPNKH)` |
| 0x58a282c | `public bool UpdateAvatarSlotGeneral(string HBJHIJKHKLA, int NHEAPHCCIJK)` |
| 0x58a2b00 | `private void NOLNAHLEDDN()` |
| 0x58a2c3c | `private void HHMLMBHKPIC()` |
| 0x58a2fdc | `private bool MAIEEFCGEGN()` |
| 0x58a307c | `public bool HasCloth(uint AJKHHADOBEB)` |
| 0x58a31a8 | `private bool MCOGJKDNFIG()` |
| 0x58a32b4 | `public void UGCChangeAvatarCloth(List<uint> OMNNPJCLEHO, bool EEBKPEJKDPO = False, List<AccountCollectionCustomItemInfo> JOFKHJHJAKG, string CMONCLMOKIK = "")` |
| 0x58a39dc | `public void ClearAllSlots(bool LODMNECLHEP = False)` |
| 0x58a3af8 | `public void MetropolisChangeAvatarCloth(List<uint> OMNNPJCLEHO, bool EEBKPEJKDPO = False, List<AccountCollectionCustomItemInfo> JOFKHJHJAKG, string CMONCLMOKIK = "")` |
| 0x58a42b0 | `public void ChangeAvatarCloth(List<uint> OMNNPJCLEHO, bool ACCNBBJJEPI)` |
| 0x58a4730 | `public void OnDebugTestRecipe(int DHDPGLNKLEF, List<uint> DDMHJLFNMAG)` |
| 0x58a47a8 | `public void T_SyncAvatarProperties(List<uint> MOOLAFGOJBB, bool GELBOEGEKLG = False)` |
| 0x58a4820 | `public void autotestUMA(List<uint> MOOLAFGOJBB, uint JNPBJJGFMJB = 102000004, bool GELBOEGEKLG = False)` |
| 0x58a4adc | `public void T_UpdateAvatar(List<uint> MOOLAFGOJBB, bool GELBOEGEKLG = False)` |
| 0x58a4b54 | `private void AKHBCFKLOFC(UMAData HPJJAMACLBJ)` |
| 0x58a4ca4 | `private void DOFJHMKJANP()` |
| 0x58a4f34 | `private void DMKAANIILLF()` |
| 0x58a514c | `public void UpdateSpotLight()` |
| 0x58a51c0 | `public void SetClothEffectEmoteShowMaskVisibility(UIModelAvatarBase.EWardrobeType COHKKOFGMFC, bool DDAJKDOFMJC)` |
| 0x58a5248 | `public void ResetClothEffectEmoteShowMaskVisibility()` |
| 0x58a5320 | `public Vector3 GetAvatarScale()` |
| 0x58a53f0 | `public uint get_AvatarID()` |
| 0x58a5460 | `public void LocalPlayerCastShadow(bool POAGOJHMNFI)` |
| 0x58a5e68 | `public void DebugUpdateCloth(uint AKNPMCNAMKG, bool IAJMFJAAPKI)` |
| 0x58a61e8 | `public void SetObservered(bool KMAPBFFEKPB, bool ANDIDGKBDKF)` |
| 0x58a6830 | `public void LoadDefaultAvatar()` |
| 0x58a688c | `private void OnDestroy()` |
| 0x58a6d30 | `public void CharacterCreatedCB(UMAData OADDEFMJIEF)` |
| 0x58a6d94 | `public void UpdateOffset(bool ALGKFLMNMDG, bool EMNMNJLIJLG)` |
| 0x58a6e0c | `private bool KGOGEANGMMD()` |
| 0x58a6ea4 | `private IEnumerator OJFMPDHBOAO()` |
| 0x58a6f50 | `private EventClothEffectsData NJDPIOIPFBO(int ODDPIECAOIA)` |
| 0x58a701c | `private bool MNALAAEMOHP(uint OAEBGNALGGB)` |
| 0x58a70d8 | `private IEnumerator IIIEGLHFPDK()` |
| 0x58a7184 | `private void EECLJCHNPIE(bool EDBICHDEBJA)` |
| 0x58a7690 | `public void SetUMARendererActive(bool OCNNHFFGANO)` |
| 0x58a7888 | `public void SetUMARendererMaterial(Material LCMMPCBOELM)` |
| 0x58a7a88 | `public void UpdateBigHeadAvatar(uint IFLOIFCPMDB, ResourceID PIKMHLHFGDG)` |
| 0x58a8120 | `public void UpdateAvatarSlot(AvatarManager.KBCPDFMABKD ECJIMFKLIOD, int NHEAPHCCIJK, bool LODMNECLHEP = False)` |
| 0x58a8240 | `private int LBBKGOBKJIG(string JCOGLFHGAAF)` |
| 0x58a8418 | `private bool BNIKOMDKABA(string FADIEALCAJP)` |
| 0x58a8668 | `public static int FindReplacedRecipe(int IJJDJIIEBND, int PMCBJJBINDK)` |
| 0x58a884c | `private int ECJMJKFBADC(string HBJHIJKHKLA, int NHEAPHCCIJK)` |
| 0x58a8af8 | `private bool DLJIGONDFMP(string HBJHIJKHKLA, int NHEAPHCCIJK)` |
| 0x58a8e38 | `private int AALDIPFPEIO(string JCOGLFHGAAF)` |
| 0x58a900c | `public void OnSyncAvatarEquip(CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58a915c | `public void RefreshBackMountWeapon(KAOANCLHAEL PJIFAOOGBMI)` |
| 0x58a9258 | `public byte EnableBackpackLogo(Player PEKLPBDMGAL)` |
| 0x58a92b4 | `private ResourceID GHBMNBDDGIG(int DMONJFPKHBE)` |
| 0x58a9378 | `private void IENBBCMAMKC(DLLHPCEFHHH FPKKHMGHNMC, BackPackData ANGFHGDLEAG, uint LFFKPNLMMFL)` |
| 0x58a9598 | `private bool HIFMOEMAPNF()` |
| 0x58a96ec | `public void OnSyncAvatarUnEquip(CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58a9758 | `public void OnSyncDropItem(CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58a99c8 | `public void InitAvatarEquipments(List<CDMMCIIFHGM> PIBHCFNBLIB)` |
| 0x58a9b44 | `private bool OHEDBDGBNMK(GMOCOOEIFMK EHEGADHOIKA, KAOANCLHAEL PJIFAOOGBMI, bool PKLGIKPLHIA, bool GJJLBEPIELH = False)` |
| 0x58a9e00 | `public void RefreshBackMountWeaponForSwimming(bool PKLGIKPLHIA, bool GJJLBEPIELH = False, KAOANCLHAEL PJIFAOOGBMI = -1)` |
| 0x58aa07c | `private void MHCKANHABBH(AvatarManager.KBCPDFMABKD HKFNPLPPDLE, CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58ab9d8 | `public bool ShowSecondaryWeaponModel()` |
| 0x58abb8c | `public void RefreshBackMountWeaponForBackMounted(bool MKDLFPCMOKO, KAOANCLHAEL PJIFAOOGBMI = -1)` |
| 0x58abc14 | `public void SetBackMountWeaponVisibility(bool AKDICDFEKAA)` |
| 0x58abccc | `public void RefreshBackMountWeapon()` |
| 0x58abdb0 | `public void RefreshUGCBackMountWeapon(HBIBDMMOOOK CCKJDJEMBPM, bool HBBMMJNJAJD)` |
| 0x58ac234 | `public void RefreshBackMountWeaponForGettingOffSkateboard()` |
| 0x58ac320 | `public void RefreshPendingBackWeaponSkins()` |
| 0x58ac800 | `private AvatarManager.KBCPDFMABKD DMNIBDGHICB(uint JMLMILELCND)` |
| 0x58ac958 | `private void OBNADJEHCDL(uint JMLMILELCND, bool BODMEFFPMOG, Object NPAOJCLNIEK)` |
| 0x58acb70 | `private void HJMNEKHAMHH(uint CLDPAAHILFE, AvatarManager.KBCPDFMABKD PJIFAOOGBMI = -1)` |
| 0x58acfc8 | `private void DBHGOHFJGBB(uint JMLMILELCND, bool BODMEFFPMOG, Object NPAOJCLNIEK)` |
| 0x58ad504 | `private void ELAIFCMAAMO(uint CLDPAAHILFE, AvatarManager.KBCPDFMABKD PJIFAOOGBMI = -1)` |
| 0x58adbf0 | `public void RefreshWeaponModel()` |
| 0x58adf9c | `public Transform GetBackWeaponAttachPoint(AvatarManager.KBCPDFMABKD PJIFAOOGBMI)` |
| 0x58ae1c8 | `private void OIGOOHDBBPC(CDMMCIIFHGM LPLHDKBBHIO, GameObject CEEKDIIJKJA)` |
| 0x58ae39c | `private void LLOPAKALHDI(CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58ae478 | `public void DebugRefreshBackWeaponModel()` |
| 0x58ae4d4 | `private ResourceID BLBAKCGEFHA(NGCFCACJBCM KMKIFJPPAJJ, CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58ae638 | `private ResourceID FOOFCAFFKMO(NGCFCACJBCM KMKIFJPPAJJ, CDMMCIIFHGM LPLHDKBBHIO)` |
| 0x58ae79c | `private void CABEAEGDEOE(CDMMCIIFHGM LPLHDKBBHIO, GameObject BONOLHKAIHG)` |
| 0x58ae964 | `private void OIGOOHDBBPC(CDMMCIIFHGM LPLHDKBBHIO, AvatarManager.MNMKILPEHBC MKNIPGDIJNL)` |
| 0x58aeb50 | `public void OnSyncSwapWeapon(KAOANCLHAEL AFOOGPHFHMP, KAOANCLHAEL HPOGMHPIMJD)` |
| 0x58aec00 | `public void UnequipParachuteBag()` |
| 0x58aed1c | `public void ClearWardrobe4SnowMan()` |
| 0x58aef78 | `public void ResetSnowManAvatar()` |
| 0x58af054 | `public void UpdateEpicClothes(uint DMONJFPKHBE, uint ODDPIECAOIA, bool LELIHEBFMJF)` |
| 0x58af308 | `public void InitPartyComboEffet()` |
| 0x58afbec | `public void SetPartyEffectShow(uint DMONJFPKHBE = 0)` |
| 0x58afe98 | `public void OnEnterSurf()` |
| 0x58b0324 | `public void OnExitWater()` |
| 0x58b03e0 | `public void OnExitSurf()` |
| 0x58b0474 | `public void OnEnterWater()` |
| 0x58b071c | `public void OnSurfMove(bool GNFPJEJKCJC)` |
| 0x58b07dc | `public void OnWaterMove(bool GNFPJEJKCJC)` |
| 0x58b0ec8 | `public void OnWaterMoveEffectCallBack(uint LAMJFLFCOPA, ResourceID LKDEEKOILNN, GameObject IBKJJCMMLNA)` |
| 0x58b1314 | `public void PlayHitProtectionEffect()` |
| 0x58b1620 | `private bool GBCDIHJHGAP(IEnumerable<uint> HBCDDGEFBNA, uint JNPBJJGFMJB)` |
| 0x58b19c4 | `public ResourceID GetSuitAnimation()` |
| 0x58b1a88 | `public ResourceID GetAvatarSpecialAnimation()` |
| 0x58b1ae0 | `private void INJLOKANAGO(GameObject BBONEJIOKJD, byte BDGJIODGOJF)` |
| 0x58b1b50 | `public void SwitchEffectInNoUMAClothCheck(UMAData.EffectType BEFEBAPPPIP)` |
| 0x58b1d58 | `public UMAData.EffectType get_effectType()` |
| 0x58b1f38 | `private void IEAJNOOOKCF(UMAData.EffectType DIJBBHKLLNA)` |
| 0x58b21f8 | `private void NJGCHGHNMFB(Dictionary<int, IngameAvatarClothEffectComponent.ClothEffectObject> CCKOPBPBPFH)` |
| 0x58b27b4 | `public void SetAvatarColor(Color EDKBIAFEEDC)` |
| 0x58b29f8 | `public bool GetMeshBounds(ref Bounds CGBDGIIAFBP)` |
| 0x58b2bfc | `public void SetShader(string BOGCJDKMOEB, JGLLOLBODAG OIPPGBOECEM, Shader GLOGOBPILKG)` |
| 0x58b2e20 | `public void RevertToDefaultShader()` |
| 0x58b300c | `public void SetRenderQ(int MEKJBHIABPF, bool GDPGGODAFOH = False, bool HMELIIDEKEI = False)` |
| 0x58b322c | `public void RevertToDefaultRenderQ()` |
| 0x58b3418 | `public void SetThermalView(bool ANMBODFCMKG)` |
| 0x58b3838 | `public void SetThermalViewByModel(bool ANMBODFCMKG, GameObject BPEJGICNMLO)` |
| 0x58b3afc | `public void SetMaskColors(Color[] EKFMJDBHLNI, Color[] EFCPPIOCJFL, bool MPEGPNCHOAG = False)` |
| 0x58b3c80 | `public List<EventClothEffectsData> GetEventClothEffectsDataByType(uint DPKICPOJAJA)` |
| 0x58b3f58 | `private bool POEGBDAJNHG(int DPKICPOJAJA, bool HIIOICLAMJK)` |
| 0x58b4088 | `public bool CheckClothIsBackPack(int ODDPIECAOIA)` |
| 0x58b4154 | `private bool BCKKGDBINGH(int ODDPIECAOIA)` |
| 0x58b4324 | `private EffectsRegulatorData MAPLGHIJABJ(int ODDPIECAOIA, bool DMHHDKGAELG)` |
| 0x58b43e8 | `private bool FNDOHEOMCPI(int ODDPIECAOIA, ResourceID KOOLDCOGAOJ)` |
| 0x58b4530 | `public void StopTriggeredEffect(int ODDPIECAOIA, ResourceID KOOLDCOGAOJ)` |
| 0x58b4600 | `private void PMMOHGAOING(int ODDPIECAOIA, bool OHCAGHGKMKI)` |
| 0x58b471c | `private bool IKHMBNOIEBJ(int ODDPIECAOIA)` |
| 0x58b4860 | `private void JNGCAHHKPIA(int ODDPIECAOIA)` |
| 0x58b491c | `private bool JEPLKKPNAOO(int ODDPIECAOIA)` |
| 0x58b4af4 | `private ResourceID BEFLAJBFFKN(int ODDPIECAOIA)` |
| 0x58b4c84 | `private ResourceID NAFKEPKFIIJ(int ODDPIECAOIA)` |
| 0x58b4e0c | `private UIModelAvatarBase.EWardrobeType DPNPMENHEDF(int ODDPIECAOIA)` |
| 0x58b4ed0 | `private void DPLOGENFNEO(UIModelAvatarBase.EWardrobeType DPKICPOJAJA, ResourceID MMNKFOOMFLG, int ODDPIECAOIA, bool OHCAGHGKMKI)` |
| 0x58b550c | `private void OGFEKEHGOFA(bool NNHDDAECGAL, bool EPHBNOFDELG, int DPKICPOJAJA)` |
| 0x58b5720 | `private void CFFMJHMFFJB(int ODDPIECAOIA)` |
| 0x58b5904 | `public bool IsTransformEffect(int ODDPIECAOIA)` |
| 0x58b59e8 | `private bool ONNCJMDEABK(uint OAEBGNALGGB)` |
| 0x58b5aa4 | `private void DDKFAAMGIHJ(Dictionary<int, IngameAvatarClothEffectComponent.ClothEffectObject> CCKOPBPBPFH, bool OCNNHFFGANO)` |
| 0x58b5d68 | `private void GIBNOIDABBO(int ODDPIECAOIA, bool AKDICDFEKAA)` |
| 0x58b5e04 | `private bool IDAKIFDGCPP()` |
| 0x58b6040 | `internal void KKOBBDFBCCF(ClothesUpData HPJJAMACLBJ, bool LELIHEBFMJF)` |
| 0x58b630c | `private bool IFALJFPEKLJ()` |
| 0x58b63e0 | `private void DJLGIBMIBCA(ResourceID AHBODHKMGHJ)` |
| 0x58b64d8 | `private bool OEPIJEMMBEI()` |
| 0x58b6614 | `private void KFEMDLGFOFF()` |
| 0x58b6724 | `private void ACDOBKOHKPO()` |
| 0x58b6acc | `private void NDFDACOFDGO()` |
| 0x58b6ba0 | `private bool AJIHKIKPMDA()` |
| 0x58b710c | `private bool ODDFBPOKLMP()` |
| 0x58b72a8 | `public void SetAnimatorTickManually(bool NBDIFMFJAPP)` |
| 0x58b741c | `public void SetUpdateWhenOffScreen(bool PFIEHKHEFAM)` |
| 0x58b752c | `public void SetUpdateWhenOffScreenDefault()` |
| 0x58b7638 | `public GameObject GetBackWeaponGameObject(uint GANGJJNBHAP)` |
| 0x58b7718 | `public void RefreshBackWeaponHitProtectColliderInternal(HBIBDMMOOOK CCKJDJEMBPM)` |
| 0x58b793c | `public void SwapBackWeapon()` |
| 0x58b7d3c | `private void MPHFNOFIAKK(List<uint> PEGBBCAIMEN, uint[] HNIFKDDKBDK)` |
| 0x58b7edc | `public void .ctor()` |
| 0x58b84a4 | `private static void .cctor()` |
| 0x58b8c00 | `private void ECAPOJIAHLA(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c08 | `private void NIAHGNFOLAJ(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c10 | `private void BLNCBGGDBAM(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c18 | `private void HMFHELEGFCG(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c20 | `private void NLAICKBNEEO(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c28 | `private void NBOJOPFJLLI(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c30 | `private void FGPFHBJDGGE(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c38 | `private void BAGHKKAJBGK(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c40 | `private void APFLGPAGBKG(Player.BFOONIGAIFK HKIFGCOEJHD)` |
| 0x58b8c48 | `private void EFGIBPGFMGJ(Player.BFOONIGAIFK HKIFGCOEJHD)` |

### `UMASkeleton`

- kind: class
- namespace: UMA
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | protected bool | updating |
| 0x0014 | protected int | frame |
| 0x0018 | private int | <rootBoneHash>k__BackingField |
| 0x0020 | private List<UMASkeleton.BoneData> | boneHashDataBackup |
| 0x0028 | private Dictionary<int, UMASkeleton.BoneData> | boneHashDataLookup |

| RVA | signature |
|---|---|
| 0x1acaf34 | `public int get_rootBoneHash()` |
| 0x1acaf3c | `protected void set_rootBoneHash(int value)` |
| 0x1acaf44 | `public virtual int get_boneCount()` |
| 0x1acafa0 | `private Dictionary<int, UMASkeleton.BoneData> get_boneHashData()` |
| 0x1acb1c4 | `private void set_boneHashData(Dictionary<int, UMASkeleton.BoneData> value)` |
| 0x1acb288 | `public void .ctor(Transform rootBone)` |
| 0x1acb3c4 | `private void AddBonesRecursive(Transform transform)` |
| 0x1acb650 | `protected void .ctor()` |
| 0x1acb6dc | `public virtual void BeginSkeletonUpdate()` |
| 0x1acb6f8 | `public virtual void EndSkeletonUpdate()` |
| 0x1acb708 | `public virtual bool HasBone(int nameHash)` |
| 0x1acb774 | `public virtual void AddBone(UMATransform transform)` |
| 0x1acb998 | `public virtual Transform GetBoneTransform(int nameHash)` |
| 0x1acba44 | `public virtual GameObject GetBoneGameObject(int nameHash)` |
| 0x1acbafc | `public virtual void SetPosition(int nameHash, Vector3 position)` |
| 0x1acbbc4 | `public virtual void SetScale(int nameHash, Vector3 scale)` |
| 0x1acbc8c | `public virtual void SetRotation(int nameHash, Quaternion rotation)` |
| 0x1acbd5c | `public virtual void ResetAll()` |
| 0x1acc004 | `public virtual void ResetScales()` |
| 0x1acc1ec | `public static int StringToHash(string name)` |
| 0x1acc1f4 | `public virtual Transform[] HashesToTransforms(int[] boneNameHashes)` |
| 0x1acc350 | `public virtual Transform[] HashesToTransforms(List<int> boneNameHashes)` |
| 0x1acc4e0 | `public virtual void EnsureBone(UMATransform umaTransform)` |
| 0x1acc650 | `public virtual void EnsureBoneHierarchy()` |

### `BoneData`

- kind: class
- namespace: Spine
- base: -

| offset | type | name |
|---|---|---|
| 0x0010 | internal int | index |
| 0x0018 | internal string | name |
| 0x0020 | internal BoneData | parent |
| 0x0028 | internal float | length |
| 0x002c | internal float | x |
| 0x0030 | internal float | y |
| 0x0034 | internal float | rotation |
| 0x0038 | internal float | scaleX |
| 0x003c | internal float | scaleY |
| 0x0040 | internal float | shearX |
| 0x0044 | internal float | shearY |
| 0x0048 | internal TransformMode | transformMode |
| 0x004c | internal bool | skinRequired |

| RVA | signature |
|---|---|
| 0x1455edc | `public int get_Index()` |
| 0x1455ee4 | `public string get_Name()` |
| 0x1455eec | `public BoneData get_Parent()` |
| 0x1455ef4 | `public float get_Length()` |
| 0x1455efc | `public void set_Length(float value)` |
| 0x1455f04 | `public float get_X()` |
| 0x1455f0c | `public void set_X(float value)` |
| 0x1455f14 | `public float get_Y()` |
| 0x1455f1c | `public void set_Y(float value)` |
| 0x1455f24 | `public float get_Rotation()` |
| 0x1455f2c | `public void set_Rotation(float value)` |
| 0x1455f34 | `public float get_ScaleX()` |
| 0x1455f3c | `public void set_ScaleX(float value)` |
| 0x1455f44 | `public float get_ScaleY()` |
| 0x1455f4c | `public void set_ScaleY(float value)` |
| 0x1455f54 | `public float get_ShearX()` |
| 0x1455f5c | `public void set_ShearX(float value)` |
| 0x1455f64 | `public float get_ShearY()` |
| 0x1455f6c | `public void set_ShearY(float value)` |
| 0x1455f74 | `public TransformMode get_TransformMode()` |
| 0x1455f7c | `public void set_TransformMode(TransformMode value)` |
| 0x1455f84 | `public bool get_SkinRequired()` |
| 0x1455f8c | `public void set_SkinRequired(bool value)` |
| 0x1455f94 | `public void .ctor(int index, string name, BoneData parent)` |
| 0x14560b4 | `public override string ToString()` |

