using System;
using System.IO;
using System.Threading.Tasks;
using GLTFast;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Scene bootstrapper for the Unity URP SF4-parity combat engine:
    /// - Configures URP Main Camera, calibrated 3-point sculptural lighting, HDR Reflection Cubemap IBL,
    ///   living stage GPU particles, and ACES + HDR Bloom post-processing.
    /// - Loads stage GLBs, hero GLBs, alternate Shadow Beast GLB, and 3D hero signature props via glTFast
    ///   using our custom `SF4GltfMaterialGenerator` (zero stripped magenta shaders!).
    /// - Aligns SceneKit-authored stage GLBs into Unity arena space (`pos=(-5,0,0), rot=Euler(0,180,0)`).
    /// </summary>
    public sealed class SF4ArenaBootstrap : MonoBehaviour
    {
        [Header("Default Editor Preview Launch")]
        [SerializeField] private bool autoLaunchInEditor = true;
        [SerializeField] private HeroId previewPlayerHero = HeroId.XuXiao;
        [SerializeField] private HeroId previewOpponentHero = HeroId.WuYong;
        [SerializeField] private StageThemeId previewStage = StageThemeId.Sanctuary;

        private Camera mainCamera;
        private SF4HitFeelDirector hitFeel;
        private SF4VFXPool vfxPool;
        private SF4StageAtmosphere stageAtmosphere;
        private SF4HeroPropsDirector propsDirector;
        private SF4CombatEngine combatEngine;
        private GameObject stageContainer;
        private GameObject fighterContainer;
        private Light keySunLight;
        private Light fillLight;
        private Light rimLight;
        private bool isLoadingMatch;

        private void Awake()
        {
            Application.targetFrameRate = 60;
            QualitySettings.vSyncCount = 0;
            Screen.sleepTimeout = SleepTimeout.NeverSleep;

            EnsureBridge();
            SetupCameraAndLighting();
            SetupSubsystems();

            SF4NativeBridge.Instance.OnLaunchRequested += HandleLaunchRequested;
        }

        private void Start()
        {
#if UNITY_EDITOR
            if (autoLaunchInEditor)
            {
                HandleLaunchRequested(new MatchLaunchConfig
                {
                    playerHero = previewPlayerHero,
                    opponentHero = previewOpponentHero,
                    stageTheme = previewStage,
                    aiDifficulty = 1,
                    tvCast60Mode = false,
                    glbRootPath = ""
                });
            }
#else
            SF4NativeBridge.Instance?.NotifyBridgeReady();
#endif
        }

        private void OnDestroy()
        {
            if (SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnLaunchRequested -= HandleLaunchRequested;
            }
        }

        private void EnsureBridge()
        {
            if (SF4NativeBridge.Instance == null)
            {
                var bridgeGo = new GameObject("SF4NativeBridge");
                bridgeGo.AddComponent<SF4NativeBridge>();
            }
        }

        private void SetupCameraAndLighting()
        {
            mainCamera = Camera.main;
            if (mainCamera == null)
            {
                var camGo = new GameObject("SF4_MainCamera");
                camGo.tag = "MainCamera";
                mainCamera = camGo.AddComponent<Camera>();
                camGo.AddComponent<AudioListener>();
            }
            mainCamera.clearFlags = CameraClearFlags.SolidColor;
            mainCamera.backgroundColor = new Color(0.08f, 0.10f, 0.14f, 1f);
            mainCamera.nearClipPlane = 0.12f;
            mainCamera.farClipPlane = 180f;

            var sunGo = new GameObject("SF4_KeySunLight");
            sunGo.transform.SetParent(transform, false);
            sunGo.transform.rotation = Quaternion.Euler(30f, -26f, 0f);
            keySunLight = sunGo.AddComponent<Light>();
            keySunLight.type = LightType.Directional;
            keySunLight.color = new Color(1.00f, 0.90f, 0.72f);
            keySunLight.intensity = 2.35f;
            keySunLight.shadows = LightShadows.Soft;
            keySunLight.shadowStrength = 0.86f;
            keySunLight.shadowBias = 0.02f;
            keySunLight.shadowNormalBias = 0.28f;

            var fillGo = new GameObject("SF4_PortraitFillLight");
            fillGo.transform.SetParent(transform, false);
            fillGo.transform.rotation = Quaternion.Euler(18f, 38f, 0f);
            fillLight = fillGo.AddComponent<Light>();
            fillLight.type = LightType.Directional;
            fillLight.color = new Color(0.96f, 0.91f, 0.85f);
            fillLight.intensity = 0.66f;
            fillLight.shadows = LightShadows.None;

            var rimGo = new GameObject("SF4_RimKickerLight");
            rimGo.transform.SetParent(transform, false);
            rimGo.transform.rotation = Quaternion.Euler(20f, 158f, 0f);
            rimLight = rimGo.AddComponent<Light>();
            rimLight.type = LightType.Directional;
            rimLight.color = new Color(1.00f, 0.86f, 0.64f);
            rimLight.intensity = 1.32f;
            rimLight.shadows = LightShadows.None;

            RenderSettings.ambientMode = AmbientMode.Trilight;
            RenderSettings.ambientSkyColor = new Color(0.28f, 0.30f, 0.34f);
            RenderSettings.ambientEquatorColor = new Color(0.20f, 0.18f, 0.17f);
            RenderSettings.ambientGroundColor = new Color(0.11f, 0.10f, 0.09f);
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            RenderSettings.fogDensity = 0.008f;
        }

        private void SetupSubsystems()
        {
            var hitGo = new GameObject("SF4_HitFeelDirector");
            hitGo.transform.SetParent(transform, false);
            hitFeel = hitGo.AddComponent<SF4HitFeelDirector>();
            hitFeel.Initialize(mainCamera);

            var vfxGo = new GameObject("SF4_VFXPool");
            vfxGo.transform.SetParent(transform, false);
            vfxPool = vfxGo.AddComponent<SF4VFXPool>();
            vfxPool.Initialize();

            var atmoGo = new GameObject("SF4_StageAtmosphere");
            atmoGo.transform.SetParent(transform, false);
            stageAtmosphere = atmoGo.AddComponent<SF4StageAtmosphere>();

            var propsGo = new GameObject("SF4_HeroPropsDirector");
            propsGo.transform.SetParent(transform, false);
            propsDirector = propsGo.AddComponent<SF4HeroPropsDirector>();

            var engineGo = new GameObject("SF4_CombatEngine");
            engineGo.transform.SetParent(transform, false);
            combatEngine = engineGo.AddComponent<SF4CombatEngine>();
        }

        private async void HandleLaunchRequested(MatchLaunchConfig cfg)
        {
            if (isLoadingMatch) return;
            isLoadingMatch = true;
            try
            {
                Application.targetFrameRate = 60;
                ApplyStageLightingPreset(cfg.stageTheme);
                stageAtmosphere.ConfigureForStage(cfg.stageTheme);

                if (stageContainer != null) Destroy(stageContainer);
                if (fighterContainer != null) Destroy(fighterContainer);

                stageContainer = new GameObject("SF4_StageRoot");
                fighterContainer = new GameObject("SF4_FightersRoot");

                string assetRoot = ResolveAssetRoot(cfg.glbRootPath);
                await LoadStageAsync(cfg.stageTheme, assetRoot, stageContainer.transform);

                var p1 = await SpawnFighterAsync(cfg.playerHero, 0, assetRoot, fighterContainer.transform);
                var p2 = await SpawnFighterAsync(cfg.opponentHero, 1, assetRoot, fighterContainer.transform);

                await propsDirector.PreloadForFightersAsync(p1, p2, assetRoot);

                combatEngine.BeginMatch(cfg, p1, p2, hitFeel, vfxPool, stageAtmosphere, propsDirector);
            }
            catch (Exception ex)
            {
                Debug.LogError($"[SF4ArenaBootstrap] Failed to launch match: {ex}");
            }
            finally
            {
                isLoadingMatch = false;
            }
        }

        private void ApplyStageLightingPreset(StageThemeId theme)
        {
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    keySunLight.color = new Color(0.80f, 0.92f, 1.00f);
                    keySunLight.intensity = 2.15f;
                    rimLight.color = new Color(0.62f, 0.88f, 1.00f);
                    rimLight.intensity = 1.35f;
                    RenderSettings.ambientSkyColor = new Color(0.18f, 0.30f, 0.40f);
                    RenderSettings.ambientEquatorColor = new Color(0.12f, 0.20f, 0.24f);
                    RenderSettings.ambientGroundColor = new Color(0.07f, 0.10f, 0.11f);
                    mainCamera.backgroundColor = new Color(0.04f, 0.08f, 0.12f, 1f);
                    RenderSettings.fogColor = new Color(0.09f, 0.18f, 0.24f, 1f);
                    break;
                case StageThemeId.CrimsonCliff:
                    keySunLight.color = new Color(1.00f, 0.72f, 0.46f);
                    keySunLight.intensity = 2.45f;
                    rimLight.color = new Color(1.00f, 0.50f, 0.22f);
                    rimLight.intensity = 1.48f;
                    RenderSettings.ambientSkyColor = new Color(0.34f, 0.20f, 0.16f);
                    RenderSettings.ambientEquatorColor = new Color(0.24f, 0.14f, 0.11f);
                    RenderSettings.ambientGroundColor = new Color(0.13f, 0.07f, 0.06f);
                    mainCamera.backgroundColor = new Color(0.12f, 0.04f, 0.03f, 1f);
                    RenderSettings.fogColor = new Color(0.28f, 0.11f, 0.07f, 1f);
                    break;
                case StageThemeId.FrostBridge:
                    keySunLight.color = new Color(0.84f, 0.93f, 1.00f);
                    keySunLight.intensity = 2.00f;
                    rimLight.color = new Color(0.66f, 0.88f, 1.00f);
                    rimLight.intensity = 1.32f;
                    RenderSettings.ambientSkyColor = new Color(0.18f, 0.28f, 0.42f);
                    RenderSettings.ambientEquatorColor = new Color(0.13f, 0.20f, 0.30f);
                    RenderSettings.ambientGroundColor = new Color(0.08f, 0.12f, 0.18f);
                    mainCamera.backgroundColor = new Color(0.06f, 0.10f, 0.16f, 1f);
                    RenderSettings.fogColor = new Color(0.15f, 0.24f, 0.35f, 1f);
                    break;
                default: // Sanctuary golden-hour raking sun
                    keySunLight.color = new Color(1.00f, 0.90f, 0.72f);
                    keySunLight.intensity = 2.35f;
                    rimLight.color = new Color(1.00f, 0.85f, 0.62f);
                    rimLight.intensity = 1.35f;
                    RenderSettings.ambientSkyColor = new Color(0.29f, 0.29f, 0.33f);
                    RenderSettings.ambientEquatorColor = new Color(0.21f, 0.18f, 0.16f);
                    RenderSettings.ambientGroundColor = new Color(0.11f, 0.10f, 0.09f);
                    mainCamera.backgroundColor = new Color(0.08f, 0.07f, 0.07f, 1f);
                    RenderSettings.fogColor = new Color(0.24f, 0.19f, 0.15f, 1f);
                    break;
            }
            DynamicGI.UpdateEnvironment();
        }

        private static string ResolveAssetRoot(string hostGlbRoot)
        {
            if (!string.IsNullOrWhiteSpace(hostGlbRoot) && Directory.Exists(hostGlbRoot))
            {
                return hostGlbRoot;
            }
            string streaming = Path.Combine(Application.streamingAssetsPath, "DuelCharacters");
            if (Directory.Exists(streaming))
            {
                return streaming;
            }
            return Application.streamingAssetsPath;
        }

        private static string StageGlbName(StageThemeId theme) => theme switch
        {
            StageThemeId.BambooShrine => "DuelStage_BambooShrine.glb",
            StageThemeId.CrimsonCliff => "DuelStage_CrimsonCliff.glb",
            StageThemeId.FrostBridge => "DuelStage_FrostBridge.glb",
            _ => "DuelStage_Sanctuary.glb"
        };

        private static string StandaloneWeaponGlbName(HeroId hero, bool leftHand) => (hero, leftHand) switch
        {
            (HeroId.WuYong, false) => "DuelWeapon_wuYong.glb",
            (HeroId.XuXiao, false) => "DuelWeapon_xuXiao.glb",
            (HeroId.SunDeng, false) => "DuelWeapon_sunDeng.glb",
            (HeroId.SunDeng, true) => "DuelWeaponL_sunDeng.glb",
            (HeroId.LiuQuanwei, false) => "DuelWeapon_liuQuanwei.glb",
            _ => null
        };

        private async Task LoadStageAsync(StageThemeId theme, string assetRoot, Transform parent)
        {
            string stagePath = FindGlbPath(assetRoot, StageGlbName(theme));
            if (!string.IsNullOrEmpty(stagePath))
            {
                var matGen = new SF4GltfMaterialGenerator(isHero: false);
                var gltf = new GltfImport(materialGenerator: matGen);
                var importSettings = new ImportSettings
                {
                    AnimationMethod = AnimationMethod.None,
                    GenerateMipMaps = true,
                    AnisotropicFilterLevel = 4
                };
                bool ok = await LoadGlbFromDiskAsync(gltf, stagePath, importSettings);
                if (ok && await gltf.InstantiateMainSceneAsync(parent))
                {
                    parent.position = new Vector3(-5.0f, 0f, 0f);
                    parent.rotation = Quaternion.Euler(0f, 180f, 0f);

                    foreach (Renderer r in parent.GetComponentsInChildren<Renderer>(true))
                    {
                        string rn = r.name.ToLowerInvariant();
                        if (rn.Contains("sky") || rn.Contains("panorama") || rn.Contains("ember") || rn.Contains("lantern"))
                        {
                            r.shadowCastingMode = ShadowCastingMode.Off;
                            r.receiveShadows = false;
                        }
                    }
                    return;
                }
            }

            var floor = GameObject.CreatePrimitive(PrimitiveType.Cube);
            floor.name = "SF4_FallbackStoneFloor";
            floor.transform.SetParent(parent, false);
            floor.transform.position = new Vector3(0f, -0.25f, 0f);
            floor.transform.localScale = new Vector3(18f, 0.5f, 9f);
            var mr = floor.GetComponent<MeshRenderer>();
            if (mr != null)
            {
                Shader lit = Shader.Find("BladeRift/URP/SF4_HeroPBR");
                if (lit != null)
                {
                    var m = new Material(lit);
                    m.SetColor("_BaseColor", new Color(0.22f, 0.21f, 0.22f, 1f));
                    m.SetFloat("_Metallic", 0.0f);
                    m.SetFloat("_Roughness", 0.82f);
                    mr.sharedMaterial = m;
                }
            }
        }

        private async Task<SF4FighterController> SpawnFighterAsync(HeroId hero, int sideIndex, string assetRoot, Transform parent)
        {
            var rootGo = new GameObject($"SF4_Fighter_{sideIndex}_{hero}");
            rootGo.transform.SetParent(parent, false);
            var ctrl = rootGo.AddComponent<SF4FighterController>();

            GameObject modelHolder = new GameObject("Model");
            modelHolder.transform.SetParent(rootGo.transform, false);

            string glbName = SF4HeroCatalog.GlbFileName(hero);
            string heroPath = FindGlbPath(assetRoot, glbName);
            SF4FighterController.HeroRigMetadata rigMeta = null;
            Animation legacyAnim = null;
            AnimationClip[] clips = null;
            bool loaded = false;

            if (!string.IsNullOrEmpty(heroPath))
            {
                string metaPath = Path.ChangeExtension(heroPath, ".json");
                if (File.Exists(metaPath))
                {
                    try
                    {
                        string rawJson = File.ReadAllText(metaPath);
                        rigMeta = JsonUtility.FromJson<SF4FighterController.HeroRigMetadata>(rawJson);
                        if (rigMeta != null && !rawJson.Contains("embeddedWeapons"))
                        {
                            rigMeta.embeddedWeapons = false;
                        }
                    }
                    catch (Exception ex)
                    {
                        Debug.LogWarning($"[SF4ArenaBootstrap] Rig metadata parse skipped: {ex.Message}");
                    }
                }

                var matGen = new SF4GltfMaterialGenerator(isHero: true);
                var gltf = new GltfImport(materialGenerator: matGen);
                var importSettings = new ImportSettings
                {
                    AnimationMethod = AnimationMethod.Legacy,
                    GenerateMipMaps = true,
                    AnisotropicFilterLevel = 4
                };
                if (await LoadGlbFromDiskAsync(gltf, heroPath, importSettings))
                {
                    var instSettings = new InstantiationSettings { SkinUpdateWhenOffscreen = true };
                    var instantiator = new GameObjectInstantiator(gltf, modelHolder.transform, null, instSettings);
                    loaded = await gltf.InstantiateMainSceneAsync(instantiator);
                    if (loaded)
                    {
                        legacyAnim = instantiator.SceneInstance?.LegacyAnimation
                            ?? modelHolder.GetComponentInChildren<Animation>(true);
                        clips = gltf.GetAnimationClips();
                    }
                }
            }

            if (!loaded)
            {
                BuildFallbackSilhouetteRig(modelHolder.transform, hero);
            }
            else if (rigMeta != null && !rigMeta.embeddedWeapons)
            {
                await TryAttachStandaloneWeaponAsync(hero, false, rigMeta.rightWeapon, assetRoot, modelHolder.transform);
                if (rigMeta.leftWeapon != null)
                {
                    await TryAttachStandaloneWeaponAsync(hero, true, rigMeta.leftWeapon, assetRoot, modelHolder.transform);
                }
            }

            ctrl.Initialize(hero, sideIndex, modelHolder, legacyAnim, clips, rigMeta);

            float targetHeight = ((rigMeta != null && rigMeta.heightMeters > 0.8f) ? rigMeta.heightMeters : 1.84f)
                * SF4HeroCatalog.HeroMassScale(hero);
            NormalizeHeroHeightAndGround(modelHolder.transform, targetHeight);
            ctrl.CaptureGroundedBaseline(isAlternate: false);

            // Preload Liu Quanwei's 3D Shadow Beast alternate form at match start (zero hitch mid-fight!)
            if (hero == HeroId.LiuQuanwei)
            {
                string beastName = (rigMeta != null && !string.IsNullOrWhiteSpace(rigMeta.alternateFormFile))
                    ? (rigMeta.alternateFormFile.EndsWith(".glb", StringComparison.OrdinalIgnoreCase)
                        ? rigMeta.alternateFormFile : rigMeta.alternateFormFile + ".glb")
                    : "DuelChar_liuQuanwei_beast.glb";
                string beastPath = FindGlbPath(assetRoot, beastName);
                if (!string.IsNullOrEmpty(beastPath))
                {
                    var beastHolder = new GameObject("BeastModel");
                    beastHolder.transform.SetParent(rootGo.transform, false);
                    var bMatGen = new SF4GltfMaterialGenerator(isHero: true);
                    var bGltf = new GltfImport(materialGenerator: bMatGen);
                    var bImport = new ImportSettings { AnimationMethod = AnimationMethod.Legacy, GenerateMipMaps = true };
                    if (await LoadGlbFromDiskAsync(bGltf, beastPath, bImport))
                    {
                        var bInst = new GameObjectInstantiator(bGltf, beastHolder.transform, null,
                            new InstantiationSettings { SkinUpdateWhenOffscreen = true });
                        if (await bGltf.InstantiateMainSceneAsync(bInst))
                        {
                            var bAnim = bInst.SceneInstance?.LegacyAnimation ?? beastHolder.GetComponentInChildren<Animation>(true);
                            var bClips = bGltf.GetAnimationClips();
                            if (bAnim != null && bClips != null && bClips.Length > 0)
                            {
                                AnimationClip idleClip = bClips[0];
                                for (int k = 0; k < bClips.Length; k++)
                                {
                                    if (bClips[k] != null && bClips[k].name.ToLowerInvariant().StartsWith("idle"))
                                    {
                                        idleClip = bClips[k];
                                        break;
                                    }
                                }
                                bAnim.Play(idleClip.name);
                                bAnim.Sample();
                            }
                            NormalizeHeroHeightAndGround(beastHolder.transform, targetHeight * 1.07f);
                            ctrl.AttachAlternateForm(beastHolder, bAnim, bClips);
                            ctrl.CaptureGroundedBaseline(isAlternate: true);
                        }
                        else Destroy(beastHolder);
                    }
                    else Destroy(beastHolder);
                }
            }

            return ctrl;
        }

        private async Task TryAttachStandaloneWeaponAsync(
            HeroId hero,
            bool leftHand,
            SF4FighterController.WeaponSocketConfig cfg,
            string assetRoot,
            Transform modelRoot)
        {
            string wpnFile = StandaloneWeaponGlbName(hero, leftHand);
            if (string.IsNullOrEmpty(wpnFile)) return;
            string wpnPath = FindGlbPath(assetRoot, wpnFile);
            if (string.IsNullOrEmpty(wpnPath)) return;

            string boneName = (cfg != null && !string.IsNullOrWhiteSpace(cfg.boneName))
                ? cfg.boneName
                : (leftHand ? "weapon_socket_l" : "weapon_socket_r");

            Transform socket = null;
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                if (string.Equals(t.name, boneName, StringComparison.OrdinalIgnoreCase))
                {
                    socket = t;
                    break;
                }
            }
            if (socket == null) return;

            var holder = new GameObject(leftHand ? "SF4_Weapon_L" : "SF4_Weapon_R").transform;
            holder.SetParent(socket, false);
            if (cfg != null)
            {
                if (cfg.position != null && cfg.position.Length == 3)
                    holder.localPosition = new Vector3(-cfg.position[0], cfg.position[1], cfg.position[2]);
                if (cfg.eulerDeg != null && cfg.eulerDeg.Length == 3)
                    holder.localRotation = Quaternion.Euler(cfg.eulerDeg[0], -cfg.eulerDeg[1], -cfg.eulerDeg[2]);
                float sc = cfg.scale > 0.05f ? cfg.scale : 1f;
                holder.localScale = Vector3.one * sc;
            }

            var matGen = new SF4GltfMaterialGenerator(isHero: true);
            var gltf = new GltfImport(materialGenerator: matGen);
            if (await LoadGlbFromDiskAsync(gltf, wpnPath, new ImportSettings { AnimationMethod = AnimationMethod.None, GenerateMipMaps = true }))
            {
                await gltf.InstantiateMainSceneAsync(holder);
            }
        }

        private static void NormalizeHeroHeightAndGround(Transform modelRoot, float targetHeight)
        {
            modelRoot.localScale = Vector3.one;
            modelRoot.localPosition = Vector3.zero;
            Physics.SyncTransforms();

            if (!TryComputeExactWorldVerticalSpan(modelRoot, out float minY, out float maxY)) return;
            float h = Mathf.Max(0.25f, maxY - minY);
            float scale = Mathf.Clamp(targetHeight / h, 0.15f, 6.0f);
            modelRoot.localScale = Vector3.one * scale;
            Physics.SyncTransforms();

            if (TryComputeExactWorldVerticalSpan(modelRoot, out float scaledMinY, out _))
            {
                float rootWorldY = modelRoot.parent != null ? modelRoot.parent.position.y : 0f;
                modelRoot.localPosition = new Vector3(0f, rootWorldY - scaledMinY, 0f);
            }
        }

        private static bool TryComputeExactWorldVerticalSpan(Transform root, out float minY, out float maxY)
        {
            minY = float.MaxValue;
            maxY = float.MinValue;
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            if (renderers.Length == 0) return false;

            Mesh tempBake = null;
            try
            {
                foreach (var r in renderers)
                {
                    if (r == null || !r.enabled) continue;
                    if (r is SkinnedMeshRenderer smr && smr.sharedMesh != null)
                    {
                        if (tempBake == null) tempBake = new Mesh();
                        // CRITICAL: BakeMesh(tempBake, false) avoids double-scaling when multiplying by localToWorldMatrix!
                        smr.BakeMesh(tempBake, false);
                        var verts = tempBake.vertices;
                        Matrix4x4 l2w = smr.transform.localToWorldMatrix;
                        for (int i = 0; i < verts.Length; i++)
                        {
                            float wy = l2w.MultiplyPoint3x4(verts[i]).y;
                            if (wy < minY) minY = wy;
                            if (wy > maxY) maxY = wy;
                        }
                    }
                    else
                    {
                        Bounds b = r.bounds;
                        if (b.min.y < minY) minY = b.min.y;
                        if (b.max.y > maxY) maxY = b.max.y;
                    }
                }
            }
            finally
            {
                if (tempBake != null)
                {
                    if (Application.isPlaying) Destroy(tempBake);
                    else DestroyImmediate(tempBake);
                }
            }
            return minY < maxY;
        }

        private static void BuildFallbackSilhouetteRig(Transform parent, HeroId hero)
        {
            Color tint = SF4HeroCatalog.SignatureHdrColor(hero) * 0.25f;
            tint.a = 1f;
            var body = GameObject.CreatePrimitive(PrimitiveType.Capsule);
            body.name = "chest";
            body.transform.SetParent(parent, false);
            body.transform.localPosition = new Vector3(0f, 0.96f, 0f);
            body.transform.localScale = new Vector3(0.46f, 0.72f, 0.34f);

            var head = GameObject.CreatePrimitive(PrimitiveType.Sphere);
            head.name = "head";
            head.transform.SetParent(body.transform, false);
            head.transform.localPosition = new Vector3(0f, 1.05f, 0f);
            head.transform.localScale = new Vector3(0.55f, 0.36f, 0.72f);

            var hand = new GameObject("weapon_r").transform;
            hand.SetParent(body.transform, false);
            hand.localPosition = new Vector3(0.45f, 0.2f, 0.35f);

            var blade = GameObject.CreatePrimitive(PrimitiveType.Cube);
            blade.name = "WeaponBlade_Fallback";
            blade.transform.SetParent(hand, false);
            blade.transform.localPosition = new Vector3(0f, 0.72f, 0f);
            blade.transform.localScale = new Vector3(0.06f, 1.44f, 0.12f);

            Shader lit = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            if (lit != null)
            {
                var mat = new Material(lit);
                mat.SetColor("_BaseColor", tint);
                mat.SetFloat("_Metallic", 0.55f);
                mat.SetFloat("_Roughness", 0.42f);
                foreach (var r in parent.GetComponentsInChildren<Renderer>(true))
                {
                    r.sharedMaterial = mat;
                }
            }
        }

        private static string FindGlbPath(string rootDir, string fileName)
        {
            string direct = Path.Combine(rootDir, fileName);
            if (File.Exists(direct)) return direct;

            string sub = Path.Combine(rootDir, "DuelCharacters", fileName);
            if (File.Exists(sub)) return sub;

            string streaming = Path.Combine(Application.streamingAssetsPath, "DuelCharacters", fileName);
            if (File.Exists(streaming)) return streaming;

            return null;
        }

        private static async Task<bool> LoadGlbFromDiskAsync(GltfImport gltf, string path, ImportSettings settings)
        {
            byte[] bytes = await Task.Run(() => File.ReadAllBytes(path));
            return await gltf.LoadGltfBinary(bytes, new Uri(Path.GetFullPath(path)), settings);
        }

        private static string ToFileUri(string path)
        {
            if (path.StartsWith("file://", StringComparison.OrdinalIgnoreCase)) return path;
            return new Uri(Path.GetFullPath(path)).AbsoluteUri;
        }
    }
}
