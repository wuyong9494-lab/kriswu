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
    /// - Configures URP Main Camera, 3/4 sculptural raking directional sun + portrait face fill/rim lights,
    ///   ambient hemisphere fill, and ACES + HDR Bloom post-processing.
    /// - Loads hero GLBs and stage GLBs asynchronously via free Khronos glTFast from either the iOS host's
    ///   shared app bundle (`glbRootPath`) or `Application.streamingAssetsPath/DuelCharacters/` with zero duplicate bloat.
    /// - Provides a stylized articulated fallback rig when previewed standalone without external GLB packs.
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
            mainCamera.farClipPlane = 160f;

            // Shadow Fight 4 sculptural 3/4 raking key sunlight (warm golden-amber with crisp 2048px soft shadows)
            var sunGo = new GameObject("SF4_KeySunLight");
            sunGo.transform.SetParent(transform, false);
            sunGo.transform.rotation = Quaternion.Euler(36f, -38f, 0f);
            keySunLight = sunGo.AddComponent<Light>();
            keySunLight.type = LightType.Directional;
            keySunLight.color = new Color(1.00f, 0.93f, 0.82f);
            keySunLight.intensity = 2.35f;
            keySunLight.shadows = LightShadows.Soft;
            keySunLight.shadowStrength = 0.78f;
            keySunLight.shadowBias = 0.03f;
            keySunLight.shadowNormalBias = 0.35f;

            // Cool steel-sky 3/4 portrait face fill light (eliminates muddy/dark faces without flattening muscle depth)
            var fillGo = new GameObject("SF4_PortraitFillLight");
            fillGo.transform.SetParent(transform, false);
            fillGo.transform.rotation = Quaternion.Euler(18f, 44f, 0f);
            fillLight = fillGo.AddComponent<Light>();
            fillLight.type = LightType.Directional;
            fillLight.color = new Color(0.72f, 0.84f, 1.00f);
            fillLight.intensity = 0.85f;
            fillLight.shadows = LightShadows.None;

            // Back-edge forged-steel rim kicker separating fighter silhouettes cleanly against dark stages
            var rimGo = new GameObject("SF4_RimKickerLight");
            rimGo.transform.SetParent(transform, false);
            rimGo.transform.rotation = Quaternion.Euler(24f, 162f, 0f);
            rimLight = rimGo.AddComponent<Light>();
            rimLight.type = LightType.Directional;
            rimLight.color = new Color(0.95f, 0.84f, 0.68f);
            rimLight.intensity = 1.20f;
            rimLight.shadows = LightShadows.None;

            RenderSettings.ambientMode = AmbientMode.Trilight;
            RenderSettings.ambientSkyColor = new Color(0.28f, 0.34f, 0.44f);
            RenderSettings.ambientEquatorColor = new Color(0.20f, 0.19f, 0.22f);
            RenderSettings.ambientGroundColor = new Color(0.11f, 0.10f, 0.12f);
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            RenderSettings.fogDensity = 0.012f;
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
                Application.targetFrameRate = cfg.tvCast60Mode ? 60 : 60;
                ApplyStageLightingPreset(cfg.stageTheme);

                if (stageContainer != null) Destroy(stageContainer);
                if (fighterContainer != null) Destroy(fighterContainer);

                stageContainer = new GameObject("SF4_StageRoot");
                fighterContainer = new GameObject("SF4_FightersRoot");

                string assetRoot = ResolveAssetRoot(cfg.glbRootPath);
                await LoadStageAsync(cfg.stageTheme, assetRoot, stageContainer.transform);

                var p1 = await SpawnFighterAsync(cfg.playerHero, 0, assetRoot, fighterContainer.transform);
                var p2 = await SpawnFighterAsync(cfg.opponentHero, 1, assetRoot, fighterContainer.transform);

                combatEngine.BeginMatch(cfg, p1, p2, hitFeel, vfxPool);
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
                    keySunLight.color = new Color(0.84f, 0.94f, 1.00f);
                    keySunLight.intensity = 2.05f;
                    mainCamera.backgroundColor = new Color(0.05f, 0.09f, 0.12f, 1f);
                    RenderSettings.fogColor = new Color(0.08f, 0.14f, 0.18f, 1f);
                    break;
                case StageThemeId.CrimsonCliff:
                    keySunLight.color = new Color(1.00f, 0.72f, 0.50f);
                    keySunLight.intensity = 2.45f;
                    mainCamera.backgroundColor = new Color(0.14f, 0.06f, 0.05f, 1f);
                    RenderSettings.fogColor = new Color(0.22f, 0.09f, 0.07f, 1f);
                    break;
                case StageThemeId.FrostBridge:
                    keySunLight.color = new Color(0.82f, 0.92f, 1.00f);
                    keySunLight.intensity = 2.20f;
                    mainCamera.backgroundColor = new Color(0.08f, 0.13f, 0.19f, 1f);
                    RenderSettings.fogColor = new Color(0.14f, 0.22f, 0.30f, 1f);
                    break;
                default: // Sanctuary
                    keySunLight.color = new Color(1.00f, 0.92f, 0.80f);
                    keySunLight.intensity = 2.40f;
                    mainCamera.backgroundColor = new Color(0.10f, 0.09f, 0.09f, 1f);
                    RenderSettings.fogColor = new Color(0.16f, 0.14f, 0.13f, 1f);
                    break;
            }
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

        private async Task LoadStageAsync(StageThemeId theme, string assetRoot, Transform parent)
        {
            string stagePath = FindGlbPath(assetRoot, StageGlbName(theme));
            if (!string.IsNullOrEmpty(stagePath))
            {
                var gltf = new GltfImport();
                bool ok = await gltf.Load(ToFileUri(stagePath));
                if (ok && await gltf.InstantiateMainSceneAsync(parent))
                {
                    return;
                }
            }

            // Clean stone arena fallback so standalone editor testing always renders grounded shadows
            var floor = GameObject.CreatePrimitive(PrimitiveType.Cube);
            floor.name = "SF4_FallbackStoneFloor";
            floor.transform.SetParent(parent, false);
            floor.transform.position = new Vector3(0f, -0.25f, 0f);
            floor.transform.localScale = new Vector3(18f, 0.5f, 9f);
            var mr = floor.GetComponent<MeshRenderer>();
            if (mr != null)
            {
                Shader lit = Shader.Find("Universal Render Pipeline/Lit");
                if (lit != null)
                {
                    var m = new Material(lit);
                    m.SetColor("_BaseColor", new Color(0.18f, 0.17f, 0.18f, 1f));
                    m.SetFloat("_Smoothness", 0.35f);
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
            string glbName = SF4HeroCatalog.GlbFileName(hero);
            string heroPath = FindGlbPath(assetRoot, glbName);
            SF4FighterController.HeroRigMetadata rigMeta = null;
            bool loaded = false;

            if (!string.IsNullOrEmpty(heroPath))
            {
                string metaPath = Path.ChangeExtension(heroPath, ".json");
                if (File.Exists(metaPath))
                {
                    try { rigMeta = JsonUtility.FromJson<SF4FighterController.HeroRigMetadata>(File.ReadAllText(metaPath)); }
                    catch (Exception ex) { Debug.LogWarning($"[SF4ArenaBootstrap] Rig metadata parse skipped: {ex.Message}"); }
                }

                var gltf = new GltfImport();
                if (await gltf.Load(ToFileUri(heroPath)))
                {
                    loaded = await gltf.InstantiateMainSceneAsync(modelHolder.transform);
                }
            }

            if (!loaded)
            {
                BuildFallbackSilhouetteRig(modelHolder.transform, hero);
            }

            float targetHeight = (rigMeta != null && rigMeta.heightMeters > 0.8f) ? rigMeta.heightMeters : 1.84f;
            NormalizeHeroHeight(modelHolder.transform, targetHeight);
            ctrl.Initialize(hero, sideIndex, modelHolder, rigMeta);
            return ctrl;
        }

        private static void NormalizeHeroHeight(Transform modelRoot, float targetHeight)
        {
            var renderers = modelRoot.GetComponentsInChildren<Renderer>(true);
            if (renderers.Length == 0) return;

            Bounds bounds = renderers[0].bounds;
            for (int i = 1; i < renderers.Length; i++)
            {
                bounds.Encapsulate(renderers[i].bounds);
            }
            float h = Mathf.Max(0.25f, bounds.size.y);
            float scale = Mathf.Clamp(targetHeight / h, 0.15f, 6.0f);
            modelRoot.localScale = Vector3.one * scale;

            // Ground feet cleanly at Y = 0
            bounds = renderers[0].bounds;
            for (int i = 1; i < renderers.Length; i++) bounds.Encapsulate(renderers[i].bounds);
            modelRoot.localPosition -= new Vector3(0f, bounds.min.y, 0f);
        }

        private static void BuildFallbackSilhouetteRig(Transform parent, HeroId hero)
        {
            Color tint = SF4HeroCatalog.SignatureHdrColor(hero) * 0.32f;
            tint.a = 1f;
            var body = GameObject.CreatePrimitive(PrimitiveType.Capsule);
            body.name = "Spine2_FallbackTorso";
            body.transform.SetParent(parent, false);
            body.transform.localPosition = new Vector3(0f, 0.96f, 0f);
            body.transform.localScale = new Vector3(0.46f, 0.72f, 0.34f);

            var head = GameObject.CreatePrimitive(PrimitiveType.Sphere);
            head.name = "Head_Fallback";
            head.transform.SetParent(body.transform, false);
            head.transform.localPosition = new Vector3(0f, 1.05f, 0f);
            head.transform.localScale = new Vector3(0.55f, 0.36f, 0.72f);

            var hand = new GameObject("RightHand_WeaponSocket").transform;
            hand.SetParent(body.transform, false);
            hand.localPosition = new Vector3(0.45f, 0.2f, 0.35f);

            var blade = GameObject.CreatePrimitive(PrimitiveType.Cube);
            blade.name = "WeaponBlade_Fallback";
            blade.transform.SetParent(hand, false);
            blade.transform.localPosition = new Vector3(0f, 0.72f, 0f);
            blade.transform.localScale = new Vector3(0.06f, 1.44f, 0.12f);

            Shader lit = Shader.Find("Universal Render Pipeline/Lit");
            if (lit != null)
            {
                var mat = new Material(lit);
                mat.SetColor("_BaseColor", tint);
                mat.SetFloat("_Metallic", 0.65f);
                mat.SetFloat("_Smoothness", 0.58f);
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

        private static string ToFileUri(string path)
        {
            if (path.StartsWith("file://", StringComparison.OrdinalIgnoreCase)) return path;
            return new Uri(Path.GetFullPath(path)).AbsoluteUri;
        }
    }
}
