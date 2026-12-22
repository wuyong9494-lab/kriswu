using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using GLTFast;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

namespace BladeRift.SF4
{
    /// <summary>
    /// Scene bootstrapper for the Unity URP SF4-parity combat engine:
    /// - Locked 60fps Apple Metal mobile configuration (tiered render scale, single KeySun directional light
    ///   paired with zero-cost analytical 3-point Fill/Rim in SF4_HeroPBR, HDR Cubemap IBL, ACES + fast Kawase Bloom).
    /// - Loads stage GLBs, hero GLBs, alternate Shadow Beast GLB, and 3D hero signature props via glTFast
    ///   with proper GltfImport disposal, static SkinnedMeshRenderer bounds (updateWhenOffscreen=false),
    ///   and head/neck ShadowCastingMode.Off (prevents double-sided hair/head self-shadowing!).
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
        private SF4FighterController activeP1;
        private SF4FighterController activeP2;
        private GameObject stageContainer;
        private GameObject fighterContainer;
        private Light keySunLight;
        private readonly List<GltfImport> activeGltfImports = new();
        private readonly Dictionary<string, GltfImport> matchGltfCache = new(StringComparer.OrdinalIgnoreCase);
        private readonly List<Material> fallbackOwnedMaterials = new();
        private bool isLoadingMatch;
        private int loadGeneration;
        private MatchLaunchConfig? queuedLaunchConfig;
        private int thermalTargetFpsCap = 60;
        private int activeGraphicsTier = 2; // 0=ThermalSafe, 1=Balanced, 2=High (default silky 60Hz), 3=Ultra (opt-in 120Hz)
        private bool currentMatchAllowsProMotion120 = false;

        private bool IsLoadStale(int gen) => this == null || gen != loadGeneration;

        private void Awake()
        {
            ApplyTargetFrameRate(allowProMotion120: false);
            QualitySettings.vSyncCount = 0;

            UpdateRenderScaleForScreen(tvCast60Mode: false);

            EnsureBridge();
            SetupCameraAndLighting();
            SetupSubsystems();
            hitFeel?.ApplyGraphicsTier(activeGraphicsTier, Application.targetFrameRate);

            SF4NativeBridge.Instance.OnLaunchRequested += HandleLaunchRequested;
            SF4NativeBridge.Instance.OnUnloadRequested += HandleUnloadRequested;
            SF4NativeBridge.Instance.OnThermalTargetFpsChanged += HandleThermalTargetFpsChanged;
            SF4NativeBridge.Instance.OnGraphicsTierChanged += HandleGraphicsTierChanged;
            SF4NativeBridge.Instance.OnHeadgearChanged += HandleHeadgearChanged;
        }

        private void HandleHeadgearChanged(int sideIndex, bool worn)
        {
            SF4FighterController target = sideIndex == 0 ? activeP1 : activeP2;
            if (target != null)
            {
                target.SetHeadgearVisible(worn, instant: false);
            }
        }

        private void ApplyTargetFrameRate(bool allowProMotion120)
        {
            currentMatchAllowsProMotion120 = allowProMotion120;
            bool supportsHighRefresh = Screen.currentResolution.refreshRateRatio.value >= 90.0;
            int target = 60;
            if (allowProMotion120 && supportsHighRefresh && thermalTargetFpsCap >= 80)
            {
                target = thermalTargetFpsCap >= 110 ? 120 : 90;
            }
            Application.targetFrameRate = target;
            // Launch and thermal changes may switch cadence without a new tier.
            hitFeel?.ApplyGraphicsTier(activeGraphicsTier, target);
        }

        private bool currentMatchTvCast60Mode;

        private void HandleThermalTargetFpsChanged(int capFps)
        {
            thermalTargetFpsCap = capFps >= 110 ? 120 : (capFps >= 80 ? 90 : 60);
            ApplyTargetFrameRate(currentMatchAllowsProMotion120);
            UpdateRenderScaleForScreen(currentMatchTvCast60Mode, thermalThrottled: thermalTargetFpsCap <= 60 && activeGraphicsTier <= 1);
        }

        private void HandleGraphicsTierChanged(int tier)
        {
            activeGraphicsTier = Mathf.Clamp(tier, 0, 3);
            hitFeel?.ApplyGraphicsTier(activeGraphicsTier, Application.targetFrameRate);
            UpdateRenderScaleForScreen(currentMatchTvCast60Mode, thermalThrottled: activeGraphicsTier <= 1);
        }

        private void UpdateRenderScaleForScreen(bool tvCast60Mode, bool thermalThrottled = false)
        {
            currentMatchTvCast60Mode = tvCast60Mode;
#if !UNITY_EDITOR && UNITY_IOS
            if (GraphicsSettings.currentRenderPipeline is UniversalRenderPipelineAsset urpAsset)
            {
                int sh = Mathf.Max(1, Mathf.Min(Screen.width, Screen.height));
                float tierTargetH = activeGraphicsTier switch
                {
                    3 => 940f,
                    2 => 810f,
                    1 => 660f,
                    _ => 580f
                };
                // Preserve the 120 Hz fill budget. Heat always takes priority.
                if (Application.targetFrameRate > 60) tierTargetH = Mathf.Min(tierTargetH, 820f);
                float targetH = thermalThrottled ? Mathf.Min(tierTargetH, 660f) : tvCast60Mode ? 840f : tierTargetH;
                urpAsset.renderScale = Mathf.Clamp(targetH / sh, 0.54f, 0.92f);
                urpAsset.msaaSampleCount = activeGraphicsTier >= 2 ? 2 : 1;
                urpAsset.shadowDistance = activeGraphicsTier >= 2 ? 16f : 12f;
                urpAsset.shadowCascadeCount = 1;
                urpAsset.supportsCameraOpaqueTexture = false;
                urpAsset.supportsCameraDepthTexture = false;
            }
#else
            _ = (tvCast60Mode, thermalThrottled);
#endif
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
            loadGeneration++;
            if (SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnLaunchRequested -= HandleLaunchRequested;
                SF4NativeBridge.Instance.OnUnloadRequested -= HandleUnloadRequested;
                SF4NativeBridge.Instance.OnThermalTargetFpsChanged -= HandleThermalTargetFpsChanged;
                SF4NativeBridge.Instance.OnGraphicsTierChanged -= HandleGraphicsTierChanged;
                SF4NativeBridge.Instance.OnHeadgearChanged -= HandleHeadgearChanged;
            }
            stageAtmosphere?.ResetWeatherGlobals();
            DisposeActiveGltfs();
        }

        private void DisposeActiveGltfs()
        {
            matchGltfCache.Clear();
            for (int i = 0; i < activeGltfImports.Count; i++)
            {
                activeGltfImports[i]?.Dispose();
            }
            activeGltfImports.Clear();
            for (int i = 0; i < fallbackOwnedMaterials.Count; i++)
            {
                if (fallbackOwnedMaterials[i] != null) Destroy(fallbackOwnedMaterials[i]);
            }
            fallbackOwnedMaterials.Clear();
        }

        private void HandleUnloadRequested()
        {
            // Invalidate any in-flight async GLB load and release ~150-300MB of stage/hero/beast/prop textures cleanly!
            loadGeneration++;
            queuedLaunchConfig = null;
            activeP1 = null;
            activeP2 = null;
            combatEngine?.ResetBeforeReload();
            vfxPool?.ClearAll();
            hitFeel?.ResetAllTransientState();
            stageAtmosphere?.ResetWeatherGlobals();
            propsDirector?.ClearProps();
            if (stageContainer != null) { stageContainer.SetActive(false); Destroy(stageContainer); stageContainer = null; }
            if (fighterContainer != null) { fighterContainer.SetActive(false); Destroy(fighterContainer); fighterContainer = null; }
            if (SF4NativeBridge.Instance != null) SF4NativeBridge.Instance.IsMatchActive = false;
            DisposeActiveGltfs();
            Resources.UnloadUnusedAssets();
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
            }
            mainCamera.clearFlags = CameraClearFlags.SolidColor;
            mainCamera.backgroundColor = new Color(0.08f, 0.10f, 0.14f, 1f);
            mainCamera.nearClipPlane = 0.12f;
            mainCamera.farClipPlane = 180f;

            // Ghost of Tsushima Raking 3/4 Key Sun casting dramatic long diagonal shadows across courtyard flagstones!
            var sunGo = new GameObject("SF4_KeySunLight");
            sunGo.transform.SetParent(transform, false);
            sunGo.transform.rotation = Quaternion.Euler(36f, 72f, 0f);
            keySunLight = sunGo.AddComponent<Light>();
            keySunLight.type = LightType.Directional;
            keySunLight.color = new Color(1.00f, 0.84f, 0.56f);
            keySunLight.intensity = 2.65f;
            keySunLight.shadows = LightShadows.Soft;
            keySunLight.shadowStrength = 0.94f;

            RenderSettings.ambientMode = AmbientMode.Trilight;
            RenderSettings.ambientSkyColor = new Color(0.18f, 0.23f, 0.34f);
            RenderSettings.ambientEquatorColor = new Color(0.15f, 0.14f, 0.16f);
            RenderSettings.ambientGroundColor = new Color(0.07f, 0.06f, 0.06f);
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            RenderSettings.fogDensity = 0.015f;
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
            try
            {
                vfxPool.Initialize();
            }
            catch (Exception ex)
            {
                Debug.LogError($"[SF4ArenaBootstrap] SF4VFXPool.Initialize failed (continuing match launch safely): {ex}");
            }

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
            // Acknowledge immediately so Swift cancels cold-boot retries and never triggers a double GLB reload!
            SF4NativeBridge.Instance?.NotifyLaunchAck();
            if (isLoadingMatch)
            {
                // Queue latest launch config & supersede the in-flight load immediately!
                queuedLaunchConfig = cfg;
                loadGeneration++;
                return;
            }
            isLoadingMatch = true;
            int gen = ++loadGeneration;
            try
            {
                ApplyTargetFrameRate(allowProMotion120: !cfg.tvCast60Mode && cfg.proMotion120);
                UpdateRenderScaleForScreen(cfg.tvCast60Mode);
                // Halt CombatEngine & clear transient state BEFORE destroying active fighters to prevent MissingReferenceException!
                combatEngine?.ResetBeforeReload();
                vfxPool?.ClearAll();
                hitFeel?.ResetAllTransientState();

                string assetRoot = ResolveAssetRoot(cfg.glbRootPath);
                ApplyStageLightingPreset(cfg.stageTheme);
                hitFeel?.ApplyStageColorGrading(cfg.stageTheme);
                stageAtmosphere.ConfigureForStage(cfg.stageTheme, assetRoot);

                propsDirector.ClearProps();
                // Hide containers BEFORE destroying & disposing GLBs so deferred Destroy never renders freed textures for 1 frame!
                if (stageContainer != null) { stageContainer.SetActive(false); Destroy(stageContainer); }
                if (fighterContainer != null) { fighterContainer.SetActive(false); Destroy(fighterContainer); }
                DisposeActiveGltfs();

                stageContainer = new GameObject("SF4_StageRoot");
                fighterContainer = new GameObject("SF4_FightersRoot");

                await LoadStageAsync(cfg.stageTheme, assetRoot, stageContainer.transform, gen);
                if (IsLoadStale(gen) || fighterContainer == null) return;

                var p1 = await SpawnFighterAsync(cfg.playerHero, 0, assetRoot, fighterContainer.transform, gen);
                if (IsLoadStale(gen) || fighterContainer == null || p1 == null) return;
                var p2 = await SpawnFighterAsync(cfg.opponentHero, 1, assetRoot, fighterContainer.transform, gen);
                if (IsLoadStale(gen) || p1 == null || p2 == null) return;

                activeP1 = p1;
                activeP2 = p2;
                p1.SetHeadgearVisible(!cfg.p1HideHeadgear, instant: true);
                p2.SetHeadgearVisible(!cfg.p2HideHeadgear, instant: true);

                await propsDirector.PreloadForFightersAsync(
                    p1,
                    p2,
                    assetRoot,
                    () => IsLoadStale(gen),
                    path => (!string.IsNullOrEmpty(path) && matchGltfCache.TryGetValue(Path.GetFullPath(path), out var cached)) ? cached : null);
                if (IsLoadStale(gen) || p1 == null || p2 == null || queuedLaunchConfig.HasValue)
                {
                    // Unloaded or superseded mid-load — never start a match with destroyed or stale fighters!
                    return;
                }

                if (SF4NativeBridge.Instance != null) SF4NativeBridge.Instance.IsMatchActive = true;
                combatEngine.BeginMatch(cfg, p1, p2, hitFeel, vfxPool, stageAtmosphere, propsDirector, prewarmFrames: 5);
            }
            catch (Exception ex)
            {
                Debug.LogError($"[SF4ArenaBootstrap] Failed to launch match: {ex}");
            }
            finally
            {
                isLoadingMatch = false;
                if (this != null && queuedLaunchConfig.HasValue)
                {
                    var next = queuedLaunchConfig.Value;
                    queuedLaunchConfig = null;
                    HandleLaunchRequested(next);
                }
            }
        }

        public static void ApplyTsushimaStageLighting(StageThemeId theme, Light sun, Camera cam)
        {
            RenderSettings.ambientMode = UnityEngine.Rendering.AmbientMode.Trilight;
            // Linear indirect light from lanterns or the open side of the court.
            // Independent of the environment tint and of both fighters' facing.
            Vector4 bounce = theme == StageThemeId.BambooShrine ? new Vector4(.40f,.185f,.072f,0f)
                : theme == StageThemeId.CrimsonCliff ? new Vector4(.105f,.17f,.29f,0f)
                : theme == StageThemeId.FrostBridge ? new Vector4(.25f,.145f,.077f,0f)
                : new Vector4(.145f,.175f,.225f,0f);
            // W controls the extra sky reflection and depth contrast on the
            // two courts with dark archways crossing the playable silhouettes.
            bounce.w = theme == StageThemeId.Sanctuary || theme == StageThemeId.BambooShrine ? 1f : 0f;
            Shader.SetGlobalVector("_DuelLaneBounce", bounce);
            if (sun != null)
            {
                RenderSettings.sun = sun;
                sun.shadowBias = .025f;
                sun.shadowNormalBias = .32f;
            }
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    // Balanced Moonlit Ghost of Tsushima Shrine: silver-blue moonlight + deep emerald shadow modeling (zero washout, zero dark crush!)
                    if (sun != null)
                    {
                        sun.transform.rotation = Quaternion.Euler(36f, -36f, 0f);
                        sun.color = new Color(0.90f, 0.94f, 1.00f);
                        sun.intensity = 1.68f;
                        sun.shadowStrength = 0.74f;
                    }
                    RenderSettings.ambientSkyColor = new Color(0.14f, 0.23f, 0.33f);
                    RenderSettings.ambientEquatorColor = new Color(0.11f, 0.18f, 0.24f);
                    RenderSettings.ambientGroundColor = new Color(0.07f, 0.10f, 0.13f);
                    if (cam != null) cam.backgroundColor = new Color(0.05f, 0.09f, 0.14f, 1f);
                    RenderSettings.fogColor = new Color(0.09f, 0.16f, 0.24f, 1f);
                    RenderSettings.fogDensity = 0.012f;
                    break;
                case StageThemeId.CrimsonCliff:
                    // Balanced Tsushima Sunset Cliff: rich golden-amber front-3/4 key + luminous plum-twilight shadows (zero crush, zero clip!)
                    if (sun != null)
                    {
                        sun.transform.rotation = Quaternion.Euler(30f, 38f, 0f);
                        sun.color = new Color(1.00f, 0.78f, 0.52f);
                        sun.intensity = 1.88f;
                        sun.shadowStrength = 0.72f;
                    }
                    RenderSettings.ambientSkyColor = new Color(0.26f, 0.21f, 0.31f);
                    RenderSettings.ambientEquatorColor = new Color(0.24f, 0.17f, 0.15f);
                    RenderSettings.ambientGroundColor = new Color(0.12f, 0.09f, 0.08f);
                    if (cam != null) cam.backgroundColor = new Color(0.14f, 0.06f, 0.06f, 1f);
                    RenderSettings.fogColor = new Color(0.28f, 0.14f, 0.11f, 1f);
                    RenderSettings.fogDensity = 0.010f;
                    break;
                case StageThemeId.FrostBridge:
                    // Balanced Alpine Winter Sun Bridge: crisp snow texture & armor filigree preserved with zero white blowout!
                    if (sun != null)
                    {
                        sun.transform.rotation = Quaternion.Euler(38f, -32f, 0f);
                        sun.color = new Color(0.94f, 0.97f, 1.00f);
                        sun.intensity = 1.48f;
                        sun.shadowStrength = 0.72f;
                    }
                    RenderSettings.ambientSkyColor = new Color(0.16f, 0.23f, 0.33f);
                    RenderSettings.ambientEquatorColor = new Color(0.14f, 0.19f, 0.26f);
                    RenderSettings.ambientGroundColor = new Color(0.09f, 0.12f, 0.17f);
                    if (cam != null) cam.backgroundColor = new Color(0.08f, 0.13f, 0.20f, 1f);
                    RenderSettings.fogColor = new Color(0.17f, 0.24f, 0.34f, 1f);
                    RenderSettings.fogDensity = 0.011f;
                    break;
                default: // Sanctuary: Goldilocks Ghost of Tsushima golden-hour autumn maple sanctuary (sculpted shadows + clear faces!)
                    if (sun != null)
                    {
                        sun.transform.rotation = Quaternion.Euler(34f, 34f, 0f);
                        sun.color = new Color(1.00f, 0.86f, 0.62f);
                        sun.intensity = 1.78f;
                        sun.shadowStrength = 0.74f;
                    }
                    RenderSettings.ambientSkyColor = new Color(0.21f, 0.25f, 0.33f);
                    RenderSettings.ambientEquatorColor = new Color(0.19f, 0.17f, 0.15f);
                    RenderSettings.ambientGroundColor = new Color(0.10f, 0.085f, 0.075f);
                    if (cam != null) cam.backgroundColor = new Color(0.10f, 0.09f, 0.09f, 1f);
                    RenderSettings.fogColor = new Color(0.24f, 0.19f, 0.14f, 1f);
                    RenderSettings.fogDensity = 0.010f;
                    break;
            }
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            DynamicGI.UpdateEnvironment();
        }

        // Share caster exclusions with the in-engine camera tests. Large backdrop
        // meshes must not shade the entire floor plane or the fighters' faces.
        public static void ConfigureStageShadows(Transform parent)
        {
            foreach (Renderer r in parent.GetComponentsInChildren<Renderer>(true))
            {
                string rn = r.name.ToLowerInvariant();
                // Prevent overhead arches/roofs/canopies/trees from blanketing the fighting lane in pitch-black shadow!
                bool disableCastShadow = rn.Contains("sky") || rn.Contains("panorama") || rn.Contains("ember")
                    || rn.Contains("lantern") || rn.Contains("floor") || rn.Contains("flagstone")
                    || rn.Contains("terrain") || rn.Contains("midground") || rn.Contains("snow")
                    || rn.Contains("arch") || rn.Contains("roof") || rn.Contains("beam")
                    || rn.Contains("canopy") || rn.Contains("foliage") || rn.Contains("leaf")
                    || rn.Contains("maple") || rn.Contains("torii") || rn.Contains("bamboo")
                    || rn.Contains("tree") || rn.Contains("ruin") || rn.Contains("wall");
                r.shadowCastingMode = disableCastShadow ? ShadowCastingMode.Off : ShadowCastingMode.On;
                if (rn.Contains("sky") || rn.Contains("panorama") || rn.Contains("ember") || rn.Contains("lantern"))
                {
                    r.receiveShadows = false;
                }
            }
        }

        private void ApplyStageLightingPreset(StageThemeId theme)
        {
            ApplyTsushimaStageLighting(theme, keySunLight, mainCamera);
            hitFeel?.SetKeySunLight(keySunLight, keySunLight.intensity);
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

        private async Task LoadStageAsync(StageThemeId theme, string assetRoot, Transform parent, int gen)
        {
            if (IsLoadStale(gen) || parent == null) return;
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
                if (IsLoadStale(gen) || parent == null)
                {
                    gltf.Dispose();
                    return;
                }
                if (ok && await gltf.InstantiateMainSceneAsync(parent))
                {
                    if (IsLoadStale(gen) || parent == null)
                    {
                        gltf.Dispose();
                        return;
                    }
                    activeGltfImports.Add(gltf);
                    parent.position = new Vector3(-5.0f, 0f, 0f);
                    parent.rotation = Quaternion.Euler(0f, 180f, 0f);

                    ConfigureStageShadows(parent);
                    return;
                }
                gltf.Dispose();
            }

            if (IsLoadStale(gen) || parent == null) return;
            var floor = GameObject.CreatePrimitive(PrimitiveType.Cube);
            floor.name = "SF4_FallbackStoneFloor";
            floor.transform.SetParent(parent, false);
            floor.transform.position = new Vector3(0f, -0.25f, 0f);
            floor.transform.localScale = new Vector3(18f, 0.5f, 9f);
            var mr = floor.GetComponent<MeshRenderer>();
            if (mr != null)
            {
                mr.shadowCastingMode = ShadowCastingMode.Off;
                Shader lit = Shader.Find("BladeRift/URP/SF4_HeroPBR");
                if (lit != null)
                {
                    var m = new Material(lit);
                    m.SetColor("_BaseColor", new Color(0.22f, 0.21f, 0.22f, 1f));
                    m.SetFloat("_Metallic", 0.0f);
                    m.SetFloat("_Roughness", 0.82f);
                    mr.sharedMaterial = m;
                    fallbackOwnedMaterials.Add(m);
                }
            }
        }

        private async Task<SF4FighterController> SpawnFighterAsync(HeroId hero, int sideIndex, string assetRoot, Transform parent, int gen)
        {
            if (IsLoadStale(gen) || parent == null) return null;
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

            // 0. Prefer Zero-Dollar ($0) assembled Humanoid optical-mocap prefab when staged under Resources/ZeroDollarPacks/
            string zdResourcePath = $"ZeroDollarPacks/{hero}/{hero}_HumanoidHero";
            GameObject zdPrefab = Resources.Load<GameObject>(zdResourcePath);
            if (zdPrefab != null)
            {
                GameObject zdInstance = Instantiate(zdPrefab, modelHolder.transform, false);
                zdInstance.name = $"{hero}_HumanoidRig";
                loaded = true;
            }

            if (!loaded && !string.IsNullOrEmpty(heroPath))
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

                string fullHeroPath = Path.GetFullPath(heroPath);
                bool reusedCached = matchGltfCache.TryGetValue(fullHeroPath, out GltfImport gltf) && gltf != null;
                bool gltfReady = reusedCached;
                if (!reusedCached)
                {
                    var matGen = new SF4GltfMaterialGenerator(isHero: true);
                    gltf = new GltfImport(materialGenerator: matGen);
                    var importSettings = new ImportSettings
                    {
                        AnimationMethod = AnimationMethod.Legacy,
                        GenerateMipMaps = true,
                        AnisotropicFilterLevel = 4
                    };
                    gltfReady = await LoadGlbFromDiskAsync(gltf, heroPath, importSettings);
                }
                if (gltfReady)
                {
                    if (IsLoadStale(gen) || modelHolder == null)
                    {
                        if (!reusedCached) gltf.Dispose();
                        return null;
                    }
                    var instSettings = new InstantiationSettings { SkinUpdateWhenOffscreen = false };
                    var instantiator = new GameObjectInstantiator(gltf, modelHolder.transform, null, instSettings);
                    loaded = await gltf.InstantiateMainSceneAsync(instantiator);
                    if (IsLoadStale(gen) || modelHolder == null)
                    {
                        if (!reusedCached) gltf.Dispose();
                        return null;
                    }
                    if (loaded)
                    {
                        if (!reusedCached)
                        {
                            activeGltfImports.Add(gltf);
                            matchGltfCache[fullHeroPath] = gltf;
                        }
                        legacyAnim = instantiator.SceneInstance?.LegacyAnimation
                            ?? modelHolder.GetComponentInChildren<Animation>(true);
                        clips = gltf.GetAnimationClips();
                    }
                    else if (!reusedCached) gltf.Dispose();
                }
                else if (!reusedCached) gltf.Dispose();
            }

            if (IsLoadStale(gen) || rootGo == null || modelHolder == null) return null;

            if (!loaded)
            {
                BuildFallbackSilhouetteRig(modelHolder.transform, hero);
            }
            else if (rigMeta != null && !rigMeta.embeddedWeapons)
            {
                await TryAttachStandaloneWeaponAsync(hero, false, rigMeta.rightWeapon, assetRoot, modelHolder.transform, gen);
                if (IsLoadStale(gen) || rootGo == null || modelHolder == null) return null;
                if (rigMeta.leftWeapon != null)
                {
                    await TryAttachStandaloneWeaponAsync(hero, true, rigMeta.leftWeapon, assetRoot, modelHolder.transform, gen);
                    if (IsLoadStale(gen) || rootGo == null || modelHolder == null) return null;
                }
            }

            ctrl.Initialize(hero, sideIndex, modelHolder, legacyAnim, clips, rigMeta);

            float targetHeight = ((rigMeta != null && rigMeta.heightMeters > 0.8f) ? rigMeta.heightMeters : 1.84f)
                * SF4HeroCatalog.HeroMassScale(hero);
            NormalizeHeroHeightAndGround(modelHolder.transform, targetHeight);
            ctrl.CaptureGroundedBaseline(isAlternate: false);

            // Load and mount CC0 1.0 sculpted headgear (Oni Mask, Kabuto, Bandana, Kitsune) & signature gear (Xu Xiao Shield, Liu Greataxe).
            GameObject cc0HeadgearGo = await TryInstantiateCc0PropAsync(SF4HeadgearRig.HeadgearGlbFileName(hero), assetRoot, gen);
            if (IsLoadStale(gen) || rootGo == null || ctrl == null)
            {
                if (cc0HeadgearGo != null) Destroy(cc0HeadgearGo);
                return null;
            }
            GameObject cc0WeaponGo = await TryInstantiateCc0PropAsync(SF4HeadgearRig.SignatureWeaponGlbFileName(hero), assetRoot, gen);
            if (IsLoadStale(gen) || rootGo == null || ctrl == null)
            {
                if (cc0HeadgearGo != null) Destroy(cc0HeadgearGo);
                if (cc0WeaponGo != null) Destroy(cc0WeaponGo);
                return null;
            }
            if (cc0HeadgearGo != null || cc0WeaponGo != null)
            {
                ctrl.AttachPreloadedCc0Gear(cc0HeadgearGo, cc0WeaponGo);
            }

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
                    var bImport = new ImportSettings { AnimationMethod = AnimationMethod.Legacy, GenerateMipMaps = true, AnisotropicFilterLevel = 4 };
                    if (await LoadGlbFromDiskAsync(bGltf, beastPath, bImport))
                    {
                        if (IsLoadStale(gen) || beastHolder == null || ctrl == null)
                        {
                            bGltf.Dispose();
                            if (beastHolder != null) Destroy(beastHolder);
                            return null;
                        }
                        var bInst = new GameObjectInstantiator(bGltf, beastHolder.transform, null,
                            new InstantiationSettings { SkinUpdateWhenOffscreen = false });
                        if (await bGltf.InstantiateMainSceneAsync(bInst))
                        {
                            if (IsLoadStale(gen) || beastHolder == null || ctrl == null)
                            {
                                bGltf.Dispose();
                                if (beastHolder != null) Destroy(beastHolder);
                                return null;
                            }
                            activeGltfImports.Add(bGltf);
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
                        else { bGltf.Dispose(); if (beastHolder != null) Destroy(beastHolder); }
                    }
                    else { bGltf.Dispose(); if (beastHolder != null) Destroy(beastHolder); }
                }
            }

            return IsLoadStale(gen) ? null : ctrl;
        }

        private async Task TryAttachStandaloneWeaponAsync(
            HeroId hero,
            bool leftHand,
            SF4FighterController.WeaponSocketConfig cfg,
            string assetRoot,
            Transform modelRoot,
            int gen)
        {
            if (IsLoadStale(gen) || modelRoot == null) return;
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
            if (await LoadGlbFromDiskAsync(gltf, wpnPath, new ImportSettings { AnimationMethod = AnimationMethod.None, GenerateMipMaps = true, AnisotropicFilterLevel = 4 }))
            {
                if (IsLoadStale(gen) || holder == null)
                {
                    gltf.Dispose();
                    return;
                }
                if (await gltf.InstantiateMainSceneAsync(holder))
                {
                    if (IsLoadStale(gen) || holder == null)
                    {
                        gltf.Dispose();
                        return;
                    }
                    activeGltfImports.Add(gltf);
                }
                else gltf.Dispose();
            }
            else gltf.Dispose();
        }

        private async Task<GameObject> TryInstantiateCc0PropAsync(string fileName, string assetRoot, int gen)
        {
            if (IsLoadStale(gen) || string.IsNullOrEmpty(fileName)) return null;
            string fullPath = FindGlbPath(assetRoot, fileName);
            if (string.IsNullOrEmpty(fullPath)) return null;

            bool reusedCached = matchGltfCache.TryGetValue(fullPath, out GltfImport gltf) && gltf != null;
            if (!reusedCached)
            {
                var matGen = new SF4GltfMaterialGenerator(isHero: true);
                gltf = new GltfImport(materialGenerator: matGen);
                var settings = new ImportSettings
                {
                    AnimationMethod = AnimationMethod.None,
                    GenerateMipMaps = true,
                    AnisotropicFilterLevel = 4
                };
                if (!await LoadGlbFromDiskAsync(gltf, fullPath, settings))
                {
                    gltf.Dispose();
                    return null;
                }
                if (IsLoadStale(gen))
                {
                    gltf.Dispose();
                    return null;
                }
                activeGltfImports.Add(gltf);
                matchGltfCache[fullPath] = gltf;
            }

            var holder = new GameObject($"CC0_{Path.GetFileNameWithoutExtension(fileName)}");
            var instSettings = new InstantiationSettings { SkinUpdateWhenOffscreen = false };
            var instantiator = new GameObjectInstantiator(gltf, holder.transform, null, instSettings);
            bool ok = await gltf.InstantiateMainSceneAsync(instantiator);
            if (!ok || IsLoadStale(gen))
            {
                if (holder != null) Destroy(holder);
                return null;
            }
            return holder;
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
                    if (SF4HeadgearRig.IsHeadgearRenderer(r)) continue;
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

        private void BuildFallbackSilhouetteRig(Transform parent, HeroId hero)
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
                fallbackOwnedMaterials.Add(mat);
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
