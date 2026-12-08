#if UNITY_EDITOR
using System;
using System.IO;
using GLTFast;
using GLTFast.Logging;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using UnityEngine.SceneManagement;

namespace BladeRift.SF4.Editor
{
    /// <summary>
    /// Headless URP 14 in-game visual self-check renderer:
    /// Loads the real Unity URP pipeline (ACES Tonemapping + HDR Bloom + Per-Pixel 3-Point Lighting + HDR Cubemap IBL),
    /// instantiates the actual GLB stages, 4 heroes, weapons, Retainer prop, Contact Shadows, and 3D VFX pools,
    /// renders 7 real 1280x720 in-game camera screenshots to PNG, and runs automated pixel luminance / magenta checks.
    /// Runs WITHOUT uploading anything to TestFlight so screenshots can be inspected first.
    /// </summary>
    public static class SF4VisualSelfCheck
    {
        private const int ShotWidth = 1280;
        private const int ShotHeight = 720;

        [MenuItem("BladeRift SF4/3. Capture In-Game Visual Self-Check Screenshots")]
        public static void CaptureInGameScreenshots()
        {
            Debug.Log($"[SF4VisualSelfCheck] Graphics device: {SystemInfo.graphicsDeviceName} ({SystemInfo.graphicsDeviceType}), version={SystemInfo.graphicsDeviceVersion}");
            if (SystemInfo.graphicsDeviceType == GraphicsDeviceType.Null)
            {
                throw new Exception("[SF4VisualSelfCheck] FAILED: GraphicsDeviceType is Null! Run Unity WITHOUT -nographics (use xvfb-run + -force-glcore).");
            }

            SF4iOSFrameworkBuilder.SetupURPAndMainScene();
            SF4iOSFrameworkBuilder.RunPreflightAssetVerification();

            string assetRoot = Path.GetFullPath("../App/Resources/DuelCharacters");
            string outDir = Path.GetFullPath("../build/sf4-screenshots");
            Directory.CreateDirectory(outDir);

            // Mandatory guard: refuse to render old Dec-2 public placeholder models!
            string beastPath = Path.Combine(assetRoot, "DuelChar_liuQuanwei_beast.glb");
            string pillarPath = Path.Combine(assetRoot, "DuelProp_MonkeyPillar.glb");
            string wuJsonPath = Path.Combine(assetRoot, "DuelChar_wuYong.json");
            if (!File.Exists(beastPath) || !File.Exists(pillarPath) || !File.Exists(wuJsonPath) || !File.ReadAllText(wuJsonPath).Contains("\"embeddedWeapons\": true"))
            {
                throw new Exception($"[SF4VisualSelfCheck] FAILED: Private 4-hero pack (Shogun/MonkeyKing/Legion/Beast) was NOT injected into {assetRoot}!");
            }

            var failures = new System.Collections.Generic.List<string>();

            // Render all 7 verification shots using the REAL private 4 heroes (幕府将军吴庸 / 齐天大圣孙登 / 军团骑士徐潇 / 影皇&变身兽刘权纬)!
            RenderScenario(
                outPath: Path.Combine(outDir, "01_sanctuary_gameplay.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.18f, -5.25f),
                camLookAt: new Vector3(0f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.25f,
                p2Clip: "idle", p2ClipTime: 0.35f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.14f,
                failures: failures,
                logStageDiagnostics: true
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "02_sanctuary_closeup_portrait.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.44f, -3.08f),
                camLookAt: new Vector3(0f, 1.40f, 0f),
                fov: 30.5f,
                p1Clip: "idle", p1ClipTime: 0.15f,
                p2Clip: "idle", p2ClipTime: 0.15f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.14f,
                failures: failures,
                fighterHalfSep: 1.08f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "03_sanctuary_combat_slash_vfx.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.04f, 1.16f, -5.15f),
                camLookAt: new Vector3(0f, 1.04f, 0f),
                fov: 34.4f,
                p1Clip: "shogun_fierce", p1ClipTime: 0.44f,
                p2Clip: "guard", p2ClipTime: 0.22f,
                showSlashVfx: true,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.12f,
                failures: failures,
                fighterHalfSep: 1.54f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "04_sanctuary_shadow_world_retainer.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.26f, 1.16f, -5.15f),
                camLookAt: new Vector3(-0.08f, 1.04f, 0f),
                fov: 34.2f,
                p1Clip: "shogun_fierce", p1ClipTime: 0.32f,
                p2Clip: "guard", p2ClipTime: 0.22f,
                showSlashVfx: true,
                shadowWorld: true,
                spawnRetainer: true,
                minMeanLuma: 0.045f,
                failures: failures,
                fighterHalfSep: 1.32f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "05_crimson_cliff_xuxiao_vs_liu.png"),
                stage: StageThemeId.CrimsonCliff,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.18f, -5.25f),
                camLookAt: new Vector3(0f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.25f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.095f,
                failures: failures
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "06_bamboo_shrine_stage.png"),
                stage: StageThemeId.BambooShrine,
                p1Hero: HeroId.SunDeng,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.06f, 1.18f, -5.30f),
                camLookAt: new Vector3(-0.04f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.20f,
                p2Clip: "light1", p2ClipTime: 1.00f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.085f,
                failures: failures,
                p2BeastForm: true,
                spawnMonkeyPillar: true
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "07_frost_bridge_stage.png"),
                stage: StageThemeId.FrostBridge,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.18f, -5.25f),
                camLookAt: new Vector3(0f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.20f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.13f,
                failures: failures,
                p2BeastForm: true
            );

            // Restore clean main scene afterwards
            EditorSceneManager.OpenScene("Assets/Scenes/SF4Arena.unity", OpenSceneMode.Single);
            if (failures.Count > 0)
            {
                throw new Exception("[SF4VisualSelfCheck] Visual quality gate failed:\n" + string.Join("\n", failures));
            }
            Debug.Log($"[SF4VisualSelfCheck] ALL 7 IN-GAME SCREENSHOTS RENDERED & VERIFIED at {outDir}");
        }

        private static void RenderScenario(
            string outPath,
            StageThemeId stage,
            HeroId p1Hero,
            HeroId p2Hero,
            string assetRoot,
            Vector3 camPos,
            Vector3 camLookAt,
            float fov,
            string p1Clip, float p1ClipTime,
            string p2Clip, float p2ClipTime,
            bool showSlashVfx,
            bool shadowWorld,
            bool spawnRetainer,
            float minMeanLuma,
            System.Collections.Generic.List<string> failures,
            float fighterHalfSep = 1.48f,
            bool logStageDiagnostics = false,
            bool p2BeastForm = false,
            bool spawnMonkeyPillar = false)
        {
            Scene scene = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
            _ = scene;

            var root = new GameObject("SF4_PreviewRoot");
            var camGo = new GameObject("SF4_MainCamera");
            camGo.tag = "MainCamera";
            camGo.transform.SetParent(root.transform, false);
            var cam = camGo.AddComponent<Camera>();
            cam.clearFlags = CameraClearFlags.SolidColor;
            cam.nearClipPlane = 0.12f;
            cam.farClipPlane = 180f;
            cam.fieldOfView = fov;
            cam.allowHDR = true;
            cam.allowMSAA = true;
            camGo.transform.position = camPos;
            camGo.transform.LookAt(camLookAt, Vector3.up);

            // Exact runtime symmetric P1/P2 fighting-game cinema lighting + stage local point lights + volumetric God Rays & mist
            Light keySun = CreateDirLight(root.transform, "SF4_KeySunLight", Quaternion.Euler(30f, -26f, 0f), new Color(1.00f, 0.90f, 0.72f), 2.35f, true);
            CreateDirLight(root.transform, "SF4_PortraitFillLight", Quaternion.Euler(18f, 38f, 0f), new Color(0.96f, 0.91f, 0.85f), 0.66f, false);
            Light rimLight = CreateDirLight(root.transform, "SF4_RimKickerLight", Quaternion.Euler(20f, 158f, 0f), new Color(1.00f, 0.85f, 0.62f), 1.35f, false);
            ApplyStagePreset(stage, keySun, rimLight, cam);

            var atmo = new GameObject("SF4_StageAtmosphere").AddComponent<SF4StageAtmosphere>();
            atmo.transform.SetParent(root.transform, false);
            atmo.ConfigureForStage(stage);
            atmo.SimulateParticlesForCapture(2.6f);
            if (shadowWorld)
            {
                atmo.UpdateShadowLight(new Vector3(-fighterHalfSep * 0.35f, 1.0f, 0f), SF4HeroCatalog.SignatureHdrColor(p1Hero), 1.0f);
                keySun.intensity *= 0.44f;
            }

            var hitFeel = new GameObject("SF4_HitFeelDirector").AddComponent<SF4HitFeelDirector>();
            hitFeel.transform.SetParent(root.transform, false);
            hitFeel.Initialize(cam);
            if (shadowWorld)
            {
                // Apply Shadow-World URP Global Volume + global _SF4GlobalShadowWorld stage & sky plunge!
                for (int k = 0; k < 24; k++)
                {
                    hitFeel.Step(0.05f, new Vector3(-fighterHalfSep, 0f, 0f), 1f, new Vector3(fighterHalfSep, 0f, 0f), -1f, true);
                }
                camGo.transform.position = camPos;
                camGo.transform.LookAt(camLookAt, Vector3.up);
                cam.fieldOfView = fov;
            }
            hitFeel.SetDepthOfFieldForCameraDistance(Mathf.Abs(camPos.z));

            // Load real Stage GLB
            var stageGo = new GameObject("SF4_StageRoot");
            stageGo.transform.SetParent(root.transform, false);
            GltfImport stageGltf = LoadGlbInto(
                Path.Combine(assetRoot, StageGlbName(stage)),
                stageGo.transform,
                isHero: false,
                legacyAnim: false,
                out _, out _);
            stageGo.transform.position = new Vector3(-5.0f, 0f, 0f);
            stageGo.transform.rotation = Quaternion.Euler(0f, 180f, 0f);
            foreach (Renderer r in stageGo.GetComponentsInChildren<Renderer>(true))
            {
                string rn = r.name.ToLowerInvariant();
                if (rn.Contains("sky") || rn.Contains("panorama") || rn.Contains("ember") || rn.Contains("lantern"))
                {
                    r.shadowCastingMode = ShadowCastingMode.Off;
                    r.receiveShadows = false;
                }
            }

            // Load both real Heroes + embedded weapons + contact shadows + animation poses!
            var fightersRoot = new GameObject("SF4_FightersRoot");
            fightersRoot.transform.SetParent(root.transform, false);
            var disposables = new System.Collections.Generic.List<GltfImport>();
            if (stageGltf != null) disposables.Add(stageGltf);

            SF4FighterController p1 = SpawnPreviewFighter(p1Hero, 0, -fighterHalfSep, assetRoot, fightersRoot.transform, p1Clip, p1ClipTime, shadowWorld ? 1.0f : 0f, false, disposables);
            SF4FighterController p2 = SpawnPreviewFighter(p2Hero, 1, fighterHalfSep, assetRoot, fightersRoot.transform, p2Clip, p2ClipTime, shadowWorld ? 0.55f : (p2BeastForm ? 0.28f : 0f), p2BeastForm, disposables);

            if (spawnRetainer)
            {
                string retPath = Path.Combine(assetRoot, "DuelProp_ShogunRetainer.glb");
                if (File.Exists(retPath))
                {
                    var retGo = new GameObject("SF4_PreviewRetainer");
                    retGo.transform.SetParent(root.transform, false);
                    var rg = LoadGlbInto(retPath, retGo.transform, isHero: true, legacyAnim: false, out _, out _);
                    if (rg != null) disposables.Add(rg);
                    NormalizeHeight(retGo.transform, 1.82f);
                    // Clean silhouette separation behind Shogun WuYong (ZERO leg tangle!)
                    retGo.transform.position = new Vector3(-fighterHalfSep - 1.18f, 0f, 0.55f);
                    retGo.transform.rotation = Quaternion.Euler(0f, 95f, 0f);
                    if (shadowWorld)
                    {
                        Color retRim = SF4HeroCatalog.SignatureHdrColor(p1Hero);
                        foreach (Renderer rr in retGo.GetComponentsInChildren<Renderer>(true))
                        {
                            var mpb = new MaterialPropertyBlock();
                            rr.GetPropertyBlock(mpb);
                            mpb.SetColor("_RimColor", retRim);
                            mpb.SetFloat("_ShadowWorldBlend", 0.78f);
                            rr.SetPropertyBlock(mpb);
                        }
                    }
                }
            }

            if (spawnMonkeyPillar)
            {
                string pilPath = Path.Combine(assetRoot, "DuelProp_MonkeyPillar.glb");
                if (File.Exists(pilPath))
                {
                    var pilGo = new GameObject("SF4_PreviewMonkeyPillar");
                    pilGo.transform.SetParent(root.transform, false);
                    var pg = LoadGlbInto(pilPath, pilGo.transform, isHero: true, legacyAnim: false, out _, out _);
                    if (pg != null) disposables.Add(pg);
                    NormalizeHeight(pilGo.transform, 2.35f);
                    // Stand heroically behind SunDeng with ZERO shoulder-guard clipping!
                    pilGo.transform.position = new Vector3(-fighterHalfSep - 1.02f, 0f, 0.35f);
                    pilGo.transform.rotation = Quaternion.Euler(0f, 0f, -5f);
                }
            }

            SF4VFXPool vfx = null;
            if (showSlashVfx || p2BeastForm || shadowWorld)
            {
                vfx = new GameObject("SF4_VFXPool").AddComponent<SF4VFXPool>();
                vfx.transform.SetParent(root.transform, false);
                vfx.Initialize();
                if (showSlashVfx)
                {
                    Color sig = SF4HeroCatalog.SignatureHdrColor(p1Hero);
                    // Anchor sleek tapered katana slash & GPU forged-steel spark explosion right along WuYong's forward extended blade!
                    p1.SampleBladeSegment(out _, out _, out _, out Vector3 bladeTip);
                    Vector3 slashOrigin = new Vector3(
                        Mathf.Lerp(p1.transform.position.x + 0.30f, p2.transform.position.x - 0.45f, 0.50f),
                        1.30f,
                        0f
                    );
                    Vector3 hitPoint = new Vector3(
                        Mathf.Clamp(Mathf.Lerp(bladeTip.x, p2.transform.position.x - 0.32f, 0.55f), -0.35f, 0.85f),
                        Mathf.Clamp(bladeTip.y, 1.08f, 1.38f),
                        0f
                    );
                    vfx.SpawnSlash3D(slashOrigin, Quaternion.Euler(12f, 0f, -10f), sig, scale: shadowWorld ? 0.66f : 0.70f, duration: 0.24f, wide: false);
                    if (!shadowWorld)
                    {
                        vfx.SpawnSparkImpact(hitPoint, sig, scale: 1.20f, duration: 0.36f, heavy: true);
                    }
                }
                if (shadowWorld)
                {
                    Color sig = SF4HeroCatalog.SignatureHdrColor(p1Hero);
                    vfx.SpawnShadowSmokePlume(new Vector3(-fighterHalfSep - 0.20f, 1.05f, 0.15f), sig, smokeCount: 28, emberCount: 38, spreadRadius: 0.85f);
                }
                if (p2BeastForm)
                {
                    Color beastSig = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
                    vfx.SpawnShadowSmokePlume(new Vector3(fighterHalfSep, 1.05f, 0.10f), beastSig, smokeCount: 26, emberCount: 36, spreadRadius: 0.72f);
                }
                // Advance GPU particle physics cleanly so forged-steel sparks fly outward into separated ballistic arcs!
                vfx.StepUnscaled(0.115f, cam);
            }

            Physics.SyncTransforms();

            if (logStageDiagnostics)
            {
                LogRendererDiagnostics("STAGE_PRE", stageGo, 20);
                LogRendererDiagnostics("HERO_P1", p1.gameObject, 8);
                LogRendererDiagnostics("HERO_P2", p2.gameObject, 8);
            }

            // Render through URP 14 into an sRGB RenderTexture so ACES tonemapping + linear->sRGB matches iPhone output!
            var rt = new RenderTexture(ShotWidth, ShotHeight, 24, RenderTextureFormat.ARGB32, RenderTextureReadWrite.sRGB);
            rt.antiAliasing = 1;
            rt.Create();
            var prevTarget = cam.targetTexture;
            var prevActive = RenderTexture.active;
            var readTex = new Texture2D(ShotWidth, ShotHeight, TextureFormat.RGB24, false, false);
            try
            {
                cam.targetTexture = rt;
                cam.Render();
                if (logStageDiagnostics)
                {
                    Debug.Log($"[SF4Diag:POST_WARMUP] ColorSpace={QualitySettings.activeColorSpace}, SRPBatcher={GraphicsSettings.useScriptableRenderPipelineBatching}");
                }
                cam.Render();
                RenderTexture.active = rt;
                readTex.ReadPixels(new Rect(0, 0, ShotWidth, ShotHeight), 0, 0);
                readTex.Apply(false, false);

                byte[] png = readTex.EncodeToPNG();
                File.WriteAllBytes(outPath, png);

                float minFloor = shadowWorld ? 0.008f : 0.025f;
                float minNonBlack = shadowWorld ? 0.35f : 0.65f;
                AnalyzeAndAssertShot(Path.GetFileName(outPath), readTex, minMeanLuma, minFloor, minNonBlack, failures);
            }
            finally
            {
                Shader.SetGlobalFloat("_SF4GlobalShadowWorld", 0f);
                cam.targetTexture = prevTarget;
                RenderTexture.active = prevActive;
                rt.Release();
                UnityEngine.Object.DestroyImmediate(rt);
                UnityEngine.Object.DestroyImmediate(readTex);
                UnityEngine.Object.DestroyImmediate(root);
                foreach (var g in disposables) g.Dispose();
                _ = (p1, p2, vfx);
            }
        }

        private static void LogRendererDiagnostics(string tag, GameObject root, int maxRenderers)
        {
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            int shaderMsgCount = pbr != null ? ShaderUtil.GetShaderMessageCount(pbr) : -1;
            Debug.Log($"[SF4Diag:{tag}] ColorSpace={QualitySettings.activeColorSpace}, SRPBatcher={GraphicsSettings.useScriptableRenderPipelineBatching}, SF4_HeroPBR_Msgs={shaderMsgCount}");
            if (pbr != null && shaderMsgCount > 0)
            {
                foreach (var msg in ShaderUtil.GetShaderMessages(pbr))
                {
                    Debug.Log($"[SF4Diag:ShaderMsg] {msg.severity} L{msg.line}: {msg.message}");
                }
            }
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            int count = Mathf.Min(renderers.Length, maxRenderers);
            for (int i = 0; i < count; i++)
            {
                Renderer r = renderers[i];
                Material m = r.sharedMaterial;
                Mesh mesh = null;
                if (r is MeshRenderer && r.TryGetComponent<MeshFilter>(out var mf)) mesh = mf.sharedMesh;
                else if (r is SkinnedMeshRenderer smr) mesh = smr.sharedMesh;
                string shName = m != null && m.shader != null ? m.shader.name : "NULL";
                Color bc = (m != null && m.HasProperty("_BaseColor")) ? m.GetColor("_BaseColor") : Color.magenta;
                Texture bm = (m != null && m.HasProperty("_BaseMap")) ? m.GetTexture("_BaseMap") : null;
                Texture nm = (m != null && m.HasProperty("_BumpMap")) ? m.GetTexture("_BumpMap") : null;
                float hasNm = (m != null && m.HasProperty("_HasNormalMap")) ? m.GetFloat("_HasNormalMap") : -1f;
                float met = (m != null && m.HasProperty("_Metallic")) ? m.GetFloat("_Metallic") : -1f;
                float rgh = (m != null && m.HasProperty("_Roughness")) ? m.GetFloat("_Roughness") : -1f;
                float occ = (m != null && m.HasProperty("_OcclusionStrength")) ? m.GetFloat("_OcclusionStrength") : -1f;
                Color em = (m != null && m.HasProperty("_EmissionColor")) ? m.GetColor("_EmissionColor") : Color.black;
                Debug.Log($"[SF4Diag:{tag}] {r.name} ({r.GetType().Name}) mat={m?.name} sh={shName} baseCol=({bc.r:F2},{bc.g:F2},{bc.b:F2}) baseMap={(bm ? $"{bm.width}x{bm.height}" : "none")} bump={(nm ? $"{nm.width}x{nm.height}" : "none")} hasNm={hasNm} met={met:F2} rgh={rgh:F2} occ={occ:F2} em=({em.r:F2},{em.g:F2},{em.b:F2}) verts={mesh?.vertexCount ?? 0} norms={mesh?.normals?.Length ?? 0} tans={mesh?.tangents?.Length ?? 0} uvs={mesh?.uv?.Length ?? 0} bounds={r.bounds}");
            }
        }

        private static SF4FighterController SpawnPreviewFighter(
            HeroId hero, int sideIndex, float xPos, string assetRoot, Transform parent,
            string poseClip, float clipTime, float shadowBlend, bool useBeastForm, System.Collections.Generic.List<GltfImport> disposables)
        {
            var rootGo = new GameObject($"SF4_PreviewFighter_{sideIndex}_{hero}{(useBeastForm ? "_Beast" : "")}");
            rootGo.transform.SetParent(parent, false);
            rootGo.transform.position = new Vector3(xPos, 0f, 0f);
            var ctrl = rootGo.AddComponent<SF4FighterController>();

            var modelHolder = new GameObject("Model");
            modelHolder.transform.SetParent(rootGo.transform, false);

            string baseHeroPath = Path.Combine(assetRoot, SF4HeroCatalog.GlbFileName(hero));
            string heroPath = (useBeastForm && hero == HeroId.LiuQuanwei)
                ? Path.Combine(assetRoot, "DuelChar_liuQuanwei_beast.glb")
                : baseHeroPath;
            SF4FighterController.HeroRigMetadata rigMeta = null;
            string metaPath = Path.ChangeExtension(baseHeroPath, ".json");
            if (File.Exists(metaPath))
            {
                string rawJson = File.ReadAllText(metaPath);
                rigMeta = JsonUtility.FromJson<SF4FighterController.HeroRigMetadata>(rawJson);
                if (rigMeta != null && !rawJson.Contains("embeddedWeapons"))
                {
                    rigMeta.embeddedWeapons = false;
                }
            }

            var heroGltf = LoadGlbInto(heroPath, modelHolder.transform, isHero: true, legacyAnim: true, out Animation anim, out AnimationClip[] clips);
            if (heroGltf != null) disposables.Add(heroGltf);

            if (!useBeastForm && rigMeta != null && !rigMeta.embeddedWeapons)
            {
                AttachWeapon(hero, false, rigMeta.rightWeapon, assetRoot, modelHolder.transform, disposables);
                if (rigMeta.leftWeapon != null)
                {
                    AttachWeapon(hero, true, rigMeta.leftWeapon, assetRoot, modelHolder.transform, disposables);
                }
            }

            ctrl.Initialize(hero, sideIndex, modelHolder, anim, clips, rigMeta);

            // Pose animation clip FIRST, THEN normalize & ground via exact BakeMesh so boots sit 100% flush on flagstones!
            if (anim != null && clips != null)
            {
                AnimationClip chosen = null;
                foreach (var c in clips)
                {
                    if (c == null) continue;
                    string n = c.name.ToLowerInvariant();
                    if (n == poseClip || n.StartsWith(poseClip + "_"))
                    {
                        chosen = c;
                        break;
                    }
                }
                if (chosen == null && clips.Length > 0) chosen = clips[0];
                if (chosen != null)
                {
                    anim.Play(chosen.name, PlayMode.StopAll);
                    AnimationState st = anim[chosen.name];
                    if (st != null)
                    {
                        st.time = Mathf.Clamp(clipTime, 0f, Mathf.Max(0.01f, chosen.length * 0.9f));
                    }
                    anim.Sample();
                }
            }

            float targetH = useBeastForm ? 1.98f : ((rigMeta != null && rigMeta.heightMeters > 0.8f) ? rigMeta.heightMeters : 1.84f);
            NormalizeHeight(modelHolder.transform, targetH);

            ctrl.UpdateVisuals(0.016f, shadowBlend, false, 1f);
            return ctrl;
        }

        private static void AttachWeapon(
            HeroId hero, bool leftHand, SF4FighterController.WeaponSocketConfig cfg,
            string assetRoot, Transform modelRoot, System.Collections.Generic.List<GltfImport> disposables)
        {
            string wpnFile = (hero, leftHand) switch
            {
                (HeroId.WuYong, false) => "DuelWeapon_wuYong.glb",
                (HeroId.XuXiao, false) => "DuelWeapon_xuXiao.glb",
                (HeroId.SunDeng, false) => "DuelWeapon_sunDeng.glb",
                (HeroId.SunDeng, true) => "DuelWeaponL_sunDeng.glb",
                (HeroId.LiuQuanwei, false) => "DuelWeapon_liuQuanwei.glb",
                _ => null
            };
            if (string.IsNullOrEmpty(wpnFile)) return;
            string wpnPath = Path.Combine(assetRoot, wpnFile);
            if (!File.Exists(wpnPath)) return;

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
                holder.localScale = Vector3.one * (cfg.scale > 0.05f ? cfg.scale : 1f);
            }

            var wg = LoadGlbInto(wpnPath, holder, isHero: true, legacyAnim: false, out _, out _);
            if (wg != null) disposables.Add(wg);
        }

        private static GltfImport LoadGlbInto(
            string path, Transform parent, bool isHero, bool legacyAnim,
            out Animation animOut, out AnimationClip[] clipsOut)
        {
            animOut = null;
            clipsOut = null;
            if (!File.Exists(path))
            {
                throw new Exception($"[SF4VisualSelfCheck] Missing GLB: {path}");
            }
            var matGen = new SF4GltfMaterialGenerator(isHero: isHero);
            var gltf = new GltfImport(deferAgent: new UninterruptedDeferAgent(), materialGenerator: matGen, logger: new ConsoleLogger());
            var settings = new ImportSettings
            {
                AnimationMethod = legacyAnim ? AnimationMethod.Legacy : AnimationMethod.None,
                GenerateMipMaps = true,
                AnisotropicFilterLevel = 4
            };
            byte[] bytes = File.ReadAllBytes(path);
            bool ok = SF4iOSFrameworkBuilder.RunSyncOnMainThread(() => gltf.LoadGltfBinary(bytes, new Uri(path), settings), 45);
            if (!ok)
            {
                gltf.Dispose();
                throw new Exception($"[SF4VisualSelfCheck] Failed to load GLB: {Path.GetFileName(path)}");
            }
            var instSettings = new InstantiationSettings { SkinUpdateWhenOffscreen = true };
            var instantiator = new GameObjectInstantiator(gltf, parent, null, instSettings);
            bool instOk = SF4iOSFrameworkBuilder.RunSyncOnMainThread(() => gltf.InstantiateMainSceneAsync(instantiator), 30);
            if (!instOk)
            {
                gltf.Dispose();
                throw new Exception($"[SF4VisualSelfCheck] Failed to instantiate GLB: {Path.GetFileName(path)}");
            }
            if (legacyAnim)
            {
                animOut = instantiator.SceneInstance?.LegacyAnimation ?? parent.GetComponentInChildren<Animation>(true);
                clipsOut = gltf.GetAnimationClips();
            }
            return gltf;
        }

        private static void NormalizeHeight(Transform root, float targetHeight)
        {
            root.localScale = Vector3.one;
            root.localPosition = Vector3.zero;
            Physics.SyncTransforms();

            if (!TryComputeExactWorldVerticalSpan(root, out float minY, out float maxY)) return;
            float h = Mathf.Max(0.25f, maxY - minY);
            float sc = Mathf.Clamp(targetHeight / h, 0.15f, 6.0f);
            root.localScale = Vector3.one * sc;
            Physics.SyncTransforms();

            if (TryComputeExactWorldVerticalSpan(root, out float scaledMinY, out _))
            {
                float rootWorldY = root.parent != null ? root.parent.position.y : 0f;
                root.localPosition = new Vector3(0f, rootWorldY - scaledMinY, 0f);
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
                        smr.BakeMesh(tempBake, true);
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
                if (tempBake != null) UnityEngine.Object.DestroyImmediate(tempBake);
            }
            return minY < maxY;
        }

        private static Light CreateDirLight(Transform parent, string name, Quaternion rot, Color col, float intensity, bool shadows)
        {
            var go = new GameObject(name);
            go.transform.SetParent(parent, false);
            go.transform.rotation = rot;
            var l = go.AddComponent<Light>();
            l.type = LightType.Directional;
            l.color = col;
            l.intensity = intensity;
            l.shadows = shadows ? LightShadows.Soft : LightShadows.None;
            l.shadowStrength = 0.88f;
            l.shadowBias = 0.02f;
            l.shadowNormalBias = 0.28f;
            return l;
        }

        private static void ApplyStagePreset(StageThemeId theme, Light keySun, Light rimLight, Camera cam)
        {
            RenderSettings.ambientMode = AmbientMode.Trilight;
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            RenderSettings.fogDensity = 0.008f;

            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    keySun.color = new Color(0.80f, 0.92f, 1.00f);
                    keySun.intensity = 2.15f;
                    rimLight.color = new Color(0.62f, 0.88f, 1.00f);
                    rimLight.intensity = 1.35f;
                    RenderSettings.ambientSkyColor = new Color(0.18f, 0.30f, 0.40f);
                    RenderSettings.ambientEquatorColor = new Color(0.12f, 0.20f, 0.24f);
                    RenderSettings.ambientGroundColor = new Color(0.07f, 0.10f, 0.11f);
                    cam.backgroundColor = new Color(0.04f, 0.08f, 0.12f, 1f);
                    RenderSettings.fogColor = new Color(0.09f, 0.18f, 0.24f, 1f);
                    break;
                case StageThemeId.CrimsonCliff:
                    keySun.color = new Color(1.00f, 0.72f, 0.46f);
                    keySun.intensity = 2.45f;
                    rimLight.color = new Color(1.00f, 0.50f, 0.22f);
                    rimLight.intensity = 1.48f;
                    RenderSettings.ambientSkyColor = new Color(0.34f, 0.20f, 0.16f);
                    RenderSettings.ambientEquatorColor = new Color(0.24f, 0.14f, 0.11f);
                    RenderSettings.ambientGroundColor = new Color(0.13f, 0.07f, 0.06f);
                    cam.backgroundColor = new Color(0.12f, 0.04f, 0.03f, 1f);
                    RenderSettings.fogColor = new Color(0.28f, 0.11f, 0.07f, 1f);
                    break;
                case StageThemeId.FrostBridge:
                    keySun.color = new Color(0.84f, 0.93f, 1.00f);
                    keySun.intensity = 2.00f;
                    rimLight.color = new Color(0.66f, 0.88f, 1.00f);
                    rimLight.intensity = 1.32f;
                    RenderSettings.ambientSkyColor = new Color(0.18f, 0.28f, 0.42f);
                    RenderSettings.ambientEquatorColor = new Color(0.13f, 0.20f, 0.30f);
                    RenderSettings.ambientGroundColor = new Color(0.08f, 0.12f, 0.18f);
                    cam.backgroundColor = new Color(0.06f, 0.10f, 0.16f, 1f);
                    RenderSettings.fogColor = new Color(0.15f, 0.24f, 0.35f, 1f);
                    break;
                default: // Sanctuary golden-hour raking sun
                    keySun.color = new Color(1.00f, 0.90f, 0.72f);
                    keySun.intensity = 2.35f;
                    rimLight.color = new Color(1.00f, 0.85f, 0.62f);
                    rimLight.intensity = 1.35f;
                    RenderSettings.ambientSkyColor = new Color(0.29f, 0.29f, 0.33f);
                    RenderSettings.ambientEquatorColor = new Color(0.21f, 0.18f, 0.16f);
                    RenderSettings.ambientGroundColor = new Color(0.11f, 0.10f, 0.09f);
                    cam.backgroundColor = new Color(0.08f, 0.07f, 0.07f, 1f);
                    RenderSettings.fogColor = new Color(0.24f, 0.19f, 0.15f, 1f);
                    break;
            }
            DynamicGI.UpdateEnvironment();
        }

        private static string StageGlbName(StageThemeId theme) => theme switch
        {
            StageThemeId.BambooShrine => "DuelStage_BambooShrine.glb",
            StageThemeId.CrimsonCliff => "DuelStage_CrimsonCliff.glb",
            StageThemeId.FrostBridge => "DuelStage_FrostBridge.glb",
            _ => "DuelStage_Sanctuary.glb"
        };

        private static void AnalyzeAndAssertShot(
            string fileName,
            Texture2D tex,
            float minMeanLuma,
            float minFloorLuma,
            float minNonBlackPct,
            System.Collections.Generic.List<string> failures)
        {
            Color32[] pixels = tex.GetPixels32();
            int total = pixels.Length;
            int w = tex.width;
            int h = tex.height;
            double sumLuma = 0;
            double topLuma = 0;
            double botLuma = 0;
            int topCount = 0;
            int botCount = 0;
            int nonBlack = 0;
            int magenta = 0;

            for (int y = 0; y < h; y++)
            {
                for (int x = 0; x < w; x++)
                {
                    Color32 p = pixels[y * w + x];
                    float r = p.r / 255f;
                    float g = p.g / 255f;
                    float b = p.b / 255f;
                    float luma = 0.2126f * r + 0.7152f * g + 0.0722f * b;
                    sumLuma += luma;
                    if (luma > 0.04f) nonBlack++;
                    if (r > 0.85f && b > 0.85f && g < 0.15f) magenta++;
                    if (y >= h * 2 / 3) { topLuma += luma; topCount++; }
                    if (y < h / 4) { botLuma += luma; botCount++; }
                }
            }

            float meanLuma = (float)(sumLuma / total);
            float nonBlackPct = (float)nonBlack / total;
            float magentaPct = (float)magenta / total;
            float skyLuma = (float)(topLuma / Mathf.Max(1, topCount));
            float floorLuma = (float)(botLuma / Mathf.Max(1, botCount));

            Debug.Log($"[SF4VisualSelfCheck] {fileName}: meanLuma={meanLuma:F3}, skyTop={skyLuma:F3}, floorBot={floorLuma:F3}, nonBlack={nonBlackPct * 100f:F1}%, magenta={magentaPct * 100f:F2}%");

            if (magentaPct > 0.01f)
            {
                failures.Add($"{fileName}: Detected {magentaPct * 100f:F2}% pink/magenta pixels (broken shader)!");
            }
            if (meanLuma < minMeanLuma || nonBlackPct < minNonBlackPct || floorLuma < minFloorLuma)
            {
                failures.Add($"{fileName}: Too dark! meanLuma={meanLuma:F3} (min {minMeanLuma:F3}), floorBot={floorLuma:F3} (min {minFloorLuma:F3}), nonBlack={nonBlackPct * 100f:F1}%");
            }
        }
    }
}
#endif
