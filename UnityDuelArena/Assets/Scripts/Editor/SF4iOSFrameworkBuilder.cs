#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using System.Threading;
using System.Threading.Tasks;
using GLTFast;
using GLTFast.Logging;
using UnityEditor;
using UnityEditor.Build.Reporting;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using UnityEngine.SceneManagement;
#if UNITY_IOS
using UnityEditor.iOS.Xcode;
#endif

namespace BladeRift.SF4.Editor
{
    /// <summary>
    /// Headless Unity batchmode builder for Route 1 (Unity Personal Free + URP + UAAL UnityFramework):
    /// 1. Programmatically creates UniversalRendererData with populated PostProcessData + URP 14 built-in shaders
    ///    (via ResourceReloader.ReloadAllNullIn) and UniversalRenderPipelineAsset (HDR ON, 2x MSAA,
    ///    _CameraOpaqueTexture ON for shockwave refraction distortion, _CameraDepthTexture ON for soft slashes).
    /// 2. Assigns the URP asset across GraphicsSettings AND every QualitySettings level so iOS never falls back.
    /// 3. Registers all 7 custom `BladeRift/URP/SF4_*` HLSL shaders in `Always Included Shaders` with zero-error gate.
    /// 4. Runs mandatory preflight GLB texture/material self-test inside Unity batchmode before exporting Xcode.
    /// 5. Exports an iOS ARM64 Metal Xcode project configured for `UnityFramework.xcframework` UAAL embedding
    ///    with AutoRotation (all 4 orientations allowed) so host portrait<->landscape transitions NEVER crash.
    /// </summary>
    public static class SF4iOSFrameworkBuilder
    {
        private const string UrpFolder = "Assets/Settings";
        private const string UrpPackagePath = "Packages/com.unity.render-pipelines.universal";
        private const string ScenePath = "Assets/Scenes/SF4Arena.unity";
        private static readonly string[] RequiredShaders =
        {
            "BladeRift/URP/SF4_HeroPBR",
            "BladeRift/URP/SF4_Unlit",
            "BladeRift/URP/SF4_ContactShadow",
            "BladeRift/URP/SF4_BladeSlash3D",
            "BladeRift/URP/SF4_ShockwaveDistortion",
            "BladeRift/URP/SF4_FlipbookVFX",
            "BladeRift/URP/SF4_ShadowMistDissolve",
            "BladeRift/URP/SF4_VolumetricBeam"
        };

        [MenuItem("BladeRift SF4/1. Setup URP Pipeline & Main Scene")]
        public static void SetupURPAndMainScene()
        {
            PlayerSettings.colorSpace = ColorSpace.Linear;
            EnsureDirectory(UrpFolder);
            EnsureDirectory("Assets/Scenes");

            string rendererPath = $"{UrpFolder}/SF4_URP_Renderer.asset";
            string pipelinePath = $"{UrpFolder}/SF4_URP_Pipeline.asset";

            var rendererData = AssetDatabase.LoadAssetAtPath<UniversalRendererData>(rendererPath);
            if (rendererData == null)
            {
                rendererData = ScriptableObject.CreateInstance<UniversalRendererData>();
                AssetDatabase.CreateAsset(rendererData, rendererPath);
            }

            // CRITICAL: Populate built-in URP 14 shaders & PostProcessData (Bloom, ACES Tonemapping, Vignette,
            // Depth of Field, Split Toning, Chromatic Aberration, Blit, CopyColor, CopyDepth) for flagship iOS look!
            PostProcessData ppData = AssetDatabase.LoadAssetAtPath<PostProcessData>($"{UrpPackagePath}/Runtime/Data/PostProcessData.asset");
            if (ppData == null)
            {
                string[] guids = AssetDatabase.FindAssets("t:PostProcessData");
                if (guids.Length > 0)
                {
                    ppData = AssetDatabase.LoadAssetAtPath<PostProcessData>(AssetDatabase.GUIDToAssetPath(guids[0]));
                }
            }
            if (ppData != null)
            {
                rendererData.postProcessData = ppData;
            }
            rendererData.opaqueLayerMask = -1;
            rendererData.transparentLayerMask = -1;
            ResourceReloader.ReloadAllNullIn(rendererData, UrpPackagePath);
            AttachSSAOFeature(rendererData);

            var pipelineAsset = AssetDatabase.LoadAssetAtPath<UniversalRenderPipelineAsset>(pipelinePath);
            if (pipelineAsset == null)
            {
                pipelineAsset = UniversalRenderPipelineAsset.Create(rendererData);
                AssetDatabase.CreateAsset(pipelineAsset, pipelinePath);
            }
            ResourceReloader.ReloadAllNullIn(pipelineAsset, UrpPackagePath);

            // Configure mobile-flagship SF4 cinema quality (2048 soft shadows + SSAO + HDR + Per-Pixel Point Lights!)
            pipelineAsset.supportsHDR = true;
            pipelineAsset.msaaSampleCount = 2;
            pipelineAsset.renderScale = 1.0f;
            pipelineAsset.supportsCameraOpaqueTexture = true;  // Required for SF4_ShockwaveDistortion!
            pipelineAsset.supportsCameraDepthTexture = true;   // Required for SSAO, DoF, God Rays & soft particles!
            pipelineAsset.maxAdditionalLightsCount = 4;
            pipelineAsset.shadowDistance = 24f;
            pipelineAsset.shadowCascadeCount = 2;

            var pipeSO = new SerializedObject(pipelineAsset);
            SetSerializedBool(pipeSO, "m_MainLightShadowsSupported", true);
            SetSerializedInt(pipeSO, "m_MainLightShadowmapResolution", 2048);
            SetSerializedBool(pipeSO, "m_SoftShadowsSupported", true);
            SetSerializedInt(pipeSO, "m_SoftShadowQuality", 2);
            SetSerializedInt(pipeSO, "m_MainLightRenderingMode", (int)LightRenderingMode.PerPixel);
            SetSerializedInt(pipeSO, "m_AdditionalLightsRenderingMode", (int)LightRenderingMode.PerPixel);
            SetSerializedInt(pipeSO, "m_AdditionalLightsPerObjectLimit", 4);
            SetSerializedFloat(pipeSO, "m_Cascade2Split", 0.34f);
            SetSerializedFloat(pipeSO, "m_ShadowDepthBias", 0.35f);
            SetSerializedFloat(pipeSO, "m_ShadowNormalBias", 0.55f);
            pipeSO.ApplyModifiedPropertiesWithoutUndo();

            EditorUtility.SetDirty(rendererData);
            EditorUtility.SetDirty(pipelineAsset);

            // Bind URP asset to GraphicsSettings AND every QualitySettings level so iOS never picks a null fallback
            GraphicsSettings.defaultRenderPipeline = pipelineAsset;
            int prevQuality = QualitySettings.GetQualityLevel();
            for (int q = 0; q < QualitySettings.names.Length; q++)
            {
                QualitySettings.SetQualityLevel(q, false);
                QualitySettings.renderPipeline = pipelineAsset;
            }
            QualitySettings.SetQualityLevel(prevQuality, false);
            QualitySettings.renderPipeline = pipelineAsset;

            // Guarantee UAAL AutoRotation across Portrait & Landscape in both preview and iOS export
            PlayerSettings.defaultInterfaceOrientation = UIOrientation.AutoRotation;
            PlayerSettings.allowedAutorotateToPortrait = true;
            PlayerSettings.allowedAutorotateToPortraitUpsideDown = true;
            PlayerSettings.allowedAutorotateToLandscapeLeft = true;
            PlayerSettings.allowedAutorotateToLandscapeRight = true;

            RegisterAlwaysIncludedShaders();
            BuildMainArenaScene();

            AssetDatabase.SaveAssets();
            AssetDatabase.Refresh();
            Debug.Log("[SF4iOSFrameworkBuilder] URP Pipeline (with PostProcessData + built-in shaders), Always-Included Shaders, and SF4Arena.unity ready.");
        }

        [MenuItem("BladeRift SF4/2. Export iOS UnityFramework Xcode Project")]
        public static void BuildiOSLibrary()
        {
            SetupURPAndMainScene();

            // GameCI passes -customBuildPath (inside container workspace); support -sf4OutputPath too
            string outputDir = GetCommandLineArg("-customBuildPath")
                ?? GetCommandLineArg("-sf4OutputPath")
                ?? Path.GetFullPath("../build/iOS/unity-ios");
            Directory.CreateDirectory(outputDir);
            Debug.Log($"[SF4iOSFrameworkBuilder] Exporting iOS UAAL Xcode project to: {outputDir}");

            EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.iOS, BuildTarget.iOS);
            PlayerSettings.colorSpace = ColorSpace.Linear;
            PlayerSettings.companyName = "WuMind";
            PlayerSettings.productName = "BladeRiftSF4Unity";
            PlayerSettings.SetApplicationIdentifier(BuildTargetGroup.iOS, "com.kriswu.bladerift.unity");
            PlayerSettings.SetScriptingBackend(BuildTargetGroup.iOS, ScriptingImplementation.IL2CPP);
            PlayerSettings.SetArchitecture(BuildTargetGroup.iOS, 1); // ARM64 only
            PlayerSettings.SetUseDefaultGraphicsAPIs(BuildTarget.iOS, false);
            PlayerSettings.SetGraphicsAPIs(BuildTarget.iOS, new[] { GraphicsDeviceType.Metal });
            PlayerSettings.iOS.targetOSVersionString = "16.2";
            PlayerSettings.iOS.sdkVersion = iOSSdkVersion.DeviceSDK;

            // CRITICAL UAAL FIX: ShiftReminder is a Portrait+Landscape host app. Unity's internal hidden UIWindow
            // MUST allow ALL 4 orientations so exiting a landscape duel back to portrait NEVER throws
            // NSInternalInconsistencyException in -[UIViewController __supportedInterfaceOrientations]!
            PlayerSettings.defaultInterfaceOrientation = UIOrientation.AutoRotation;
            PlayerSettings.allowedAutorotateToPortrait = true;
            PlayerSettings.allowedAutorotateToPortraitUpsideDown = true;
            PlayerSettings.allowedAutorotateToLandscapeLeft = true;
            PlayerSettings.allowedAutorotateToLandscapeRight = true;
            PlayerSettings.stripEngineCode = false; // Keep glTFast, ImageConversion & dynamic URP components intact

            // Mandatory automated preflight: verify ImageConversion JPEG/PNG decoding, glTFast materials,
            // non-black BaseColor & orientation settings BEFORE wasting time on Xcode archive!
            RunPreflightAssetVerification();

            var buildOptions = new BuildPlayerOptions
            {
                scenes = new[] { ScenePath },
                locationPathName = outputDir,
                target = BuildTarget.iOS,
                options = BuildOptions.None
            };

            BuildReport report = BuildPipeline.BuildPlayer(buildOptions);
            if (report.summary.result != BuildResult.Succeeded)
            {
                throw new Exception($"[SF4iOSFrameworkBuilder] iOS UAAL build failed: {report.summary.result} ({report.summary.totalErrors} errors)");
            }

            PatchXcodeProjectForUAAL(outputDir);
            Debug.Log($"[SF4iOSFrameworkBuilder] iOS UnityFramework Xcode project exported cleanly to: {outputDir}");
        }

        internal static void RunPreflightAssetVerification()
        {
            if (PlayerSettings.defaultInterfaceOrientation != UIOrientation.AutoRotation ||
                !PlayerSettings.allowedAutorotateToPortrait ||
                !PlayerSettings.allowedAutorotateToLandscapeLeft ||
                !PlayerSettings.allowedAutorotateToLandscapeRight)
            {
                throw new Exception("[SF4Preflight] FAILED: Unity UAAL PlayerSettings MUST enable AutoRotation across Portrait & Landscape!");
            }

            // Verify Unity ImageConversion module is compiled in (required by glTFast 6.x to decode GLB JPEG/PNG textures!)
            var testTex = new Texture2D(2, 2, TextureFormat.RGBA32, false);
            try
            {
                byte[] whitePng = Convert.FromBase64String(
                    "iVBORw0KGgoAAAANSUhEUgAAAAEAAAABCAYAAAAfFcSJAAAADUlEQVR42mP8/5+hHgAHggJ/PchI7wAAAABJRU5ErkJggg==");
                if (!ImageConversion.LoadImage(testTex, whitePng) || testTex.width != 1 || testTex.height != 1)
                {
                    throw new Exception("[SF4Preflight] FAILED: ImageConversion.LoadImage failed to decode PNG!");
                }
            }
            finally
            {
                UnityEngine.Object.DestroyImmediate(testTex);
            }

            VerifyGlbAsset(
                Path.GetFullPath("../App/Resources/DuelCharacters/DuelStage_Sanctuary.glb"),
                isHero: false,
                minDecodedTextures: 10,
                requireSkyAndFloor: true
            );

            VerifyGlbAsset(
                Path.GetFullPath("../App/Resources/DuelCharacters/DuelChar_wuYong.glb"),
                isHero: true,
                minDecodedTextures: 6,
                requireSkyAndFloor: false
            );

            VerifyGlbAsset(
                Path.GetFullPath("../App/Resources/DuelCharacters/DuelProp_LegionWarhorse.glb"),
                isHero: true,
                minDecodedTextures: 4,
                requireSkyAndFloor: false,
                minTexturedMaterials: 2
            );
        }

        private static void VerifyGlbAsset(string glbPath, bool isHero, int minDecodedTextures, bool requireSkyAndFloor, int minTexturedMaterials = 4)
        {
            if (!File.Exists(glbPath))
            {
                throw new Exception($"[SF4Preflight] FAILED: Required GLB missing at {glbPath}");
            }

            string fileName = Path.GetFileName(glbPath);
            var matGen = new SF4GltfMaterialGenerator(isHero: isHero);
            var deferAgent = new UninterruptedDeferAgent();
            var gltf = new GltfImport(deferAgent: deferAgent, materialGenerator: matGen, logger: new ConsoleLogger());
            var settings = new ImportSettings { AnimationMethod = AnimationMethod.None, GenerateMipMaps = true };
            byte[] glbBytes = File.ReadAllBytes(glbPath);

            bool loaded = RunSyncOnMainThread(() => gltf.LoadGltfBinary(glbBytes, new Uri(glbPath), settings), timeoutSeconds: 45);
            if (!loaded)
            {
                gltf.Dispose();
                throw new Exception($"[SF4Preflight] FAILED: glTFast could not load {fileName}!");
            }

            int decodedCount = 0;
            int maxDim = 0;
            for (int i = 0; i < gltf.TextureCount; i++)
            {
                Texture2D t = gltf.GetTexture(i);
                if (t != null && t.width >= 64 && t.height >= 64)
                {
                    decodedCount++;
                    maxDim = Mathf.Max(maxDim, Mathf.Max(t.width, t.height));
                }
            }
            if (decodedCount < minDecodedTextures)
            {
                gltf.Dispose();
                throw new Exception($"[SF4Preflight] FAILED: {fileName} only decoded {decodedCount}/{gltf.TextureCount} valid textures (expected >= {minDecodedTextures})! Check com.unity.modules.imageconversion!");
            }

            var tempRoot = new GameObject($"SF4_PreflightTemp_{fileName}");
            try
            {
                bool instantiated = RunSyncOnMainThread(() => gltf.InstantiateMainSceneAsync(tempRoot.transform), timeoutSeconds: 30);
                if (!instantiated)
                {
                    throw new Exception($"[SF4Preflight] FAILED: InstantiateMainSceneAsync failed for {fileName}!");
                }

                int checkedMats = 0;
                int texturedMats = 0;
                bool verifiedSky = false;
                bool verifiedFloor = false;
                foreach (Renderer r in tempRoot.GetComponentsInChildren<Renderer>(true))
                {
                    foreach (Material m in r.sharedMaterials)
                    {
                        if (m == null) continue;
                        checkedMats++;
                        string shName = m.shader != null ? m.shader.name : "null";
                        if (shName.Contains("InternalErrorShader"))
                        {
                            throw new Exception($"[SF4Preflight] FAILED: {fileName} material '{m.name}' fell back to pink InternalErrorShader!");
                        }
                        if (m.HasProperty("_BaseColor"))
                        {
                            Color bc = m.GetColor("_BaseColor");
                            if (bc.maxColorComponent < 0.05f)
                            {
                                throw new Exception($"[SF4Preflight] FAILED: {fileName} material '{m.name}' has near-black _BaseColor={bc}!");
                            }
                        }
                        Texture baseTex = m.HasProperty("_BaseMap") ? m.GetTexture("_BaseMap") : null;
                        if (baseTex != null && baseTex.width >= 64)
                        {
                            texturedMats++;
                        }
                        if (requireSkyAndFloor && m.name.IndexOf("Sky", StringComparison.OrdinalIgnoreCase) >= 0)
                        {
                            if (baseTex == null || baseTex.width < 256)
                            {
                                throw new Exception($"[SF4Preflight] FAILED: Sky material '{m.name}' missing decoded _BaseMap texture!");
                            }
                            verifiedSky = true;
                        }
                        if (requireSkyAndFloor && m.name.IndexOf("CourtyardFloor", StringComparison.OrdinalIgnoreCase) >= 0)
                        {
                            if (baseTex == null || baseTex.width < 256)
                            {
                                throw new Exception($"[SF4Preflight] FAILED: Floor material '{m.name}' missing decoded _BaseMap texture!");
                            }
                            verifiedFloor = true;
                        }
                    }
                }

                if (requireSkyAndFloor && (!verifiedSky || !verifiedFloor))
                {
                    throw new Exception($"[SF4Preflight] FAILED: {fileName} missing Sky ({verifiedSky}) or CourtyardFloor ({verifiedFloor}) verification!");
                }
                if (texturedMats < minTexturedMaterials)
                {
                    throw new Exception($"[SF4Preflight] FAILED: {fileName} only had {texturedMats}/{checkedMats} textured materials (min {minTexturedMaterials})!");
                }

                Debug.Log($"[SF4Preflight] PASSED ({fileName}): Decoded {decodedCount}/{gltf.TextureCount} real GLB textures (max {maxDim}px), verified {checkedMats} materials ({texturedMats} textured, Sky={verifiedSky}, Floor={verifiedFloor}, 0 pink, 0 black BaseColor), AutoRotation=ALL.");
            }
            finally
            {
                UnityEngine.Object.DestroyImmediate(tempRoot);
                gltf.Dispose();
            }
        }

        /// <summary>
        /// Pumps async/await continuations on the Unity main thread inside headless batchmode `-executeMethod`
        /// (same pattern as glTFast's own GltfImporter) so glTFast tasks never deadlock UnitySynchronizationContext.
        /// </summary>
        internal static T RunSyncOnMainThread<T>(Func<Task<T>> taskFactory, int timeoutSeconds)
        {
            SynchronizationContext oldContext = SynchronizationContext.Current;
            var synch = new SingleThreadSyncContext();
            SynchronizationContext.SetSynchronizationContext(synch);
            T result = default;
            try
            {
                synch.Post(async _ =>
                {
                    try
                    {
                        result = await taskFactory();
                    }
                    catch (Exception e)
                    {
                        synch.InnerException = e;
                    }
                    finally
                    {
                        synch.EndMessageLoop();
                    }
                }, null);
                synch.BeginMessageLoop(TimeSpan.FromSeconds(timeoutSeconds));
            }
            finally
            {
                SynchronizationContext.SetSynchronizationContext(oldContext);
            }
            return result;
        }

        private sealed class SingleThreadSyncContext : SynchronizationContext
        {
            private readonly AutoResetEvent workItemsWaiting = new AutoResetEvent(false);
            private readonly Queue<Tuple<SendOrPostCallback, object>> items = new Queue<Tuple<SendOrPostCallback, object>>();
            private bool done;
            public Exception InnerException { get; set; }

            public override void Send(SendOrPostCallback d, object state)
            {
                throw new NotSupportedException("Cannot synchronously send to SingleThreadSyncContext");
            }

            public override void Post(SendOrPostCallback d, object state)
            {
                lock (items)
                {
                    items.Enqueue(Tuple.Create(d, state));
                }
                workItemsWaiting.Set();
            }

            public void EndMessageLoop()
            {
                Post(_ => done = true, null);
            }

            public void BeginMessageLoop(TimeSpan timeout)
            {
                DateTime deadline = DateTime.UtcNow + timeout;
                while (!done)
                {
                    Tuple<SendOrPostCallback, object> task = null;
                    lock (items)
                    {
                        if (items.Count > 0)
                        {
                            task = items.Dequeue();
                        }
                    }

                    if (task != null)
                    {
                        task.Item1(task.Item2);
                        if (InnerException != null)
                        {
                            throw new AggregateException("SF4Preflight async task threw an exception", InnerException);
                        }
                    }
                    else
                    {
                        if (DateTime.UtcNow > deadline)
                        {
                            throw new TimeoutException($"SF4Preflight timed out after {timeout.TotalSeconds:F0}s waiting for async glTFast completion.");
                        }
                        workItemsWaiting.WaitOne(25);
                    }
                }
            }

            public override SynchronizationContext CreateCopy() => this;
        }

        private static void BuildMainArenaScene()
        {
            Scene scene = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);

            var bridgeGo = new GameObject("SF4NativeBridge");
            bridgeGo.AddComponent<SF4NativeBridge>();

            var bootstrapGo = new GameObject("SF4ArenaBootstrap");
            bootstrapGo.AddComponent<SF4ArenaBootstrap>();

            EditorSceneManager.SaveScene(scene, ScenePath);
            EditorBuildSettings.scenes = new[] { new EditorBuildSettingsScene(ScenePath, true) };
        }

        private static void RegisterAlwaysIncludedShaders()
        {
            var graphicsSettingsObj = AssetDatabase.LoadAllAssetsAtPath("ProjectSettings/GraphicsSettings.asset").FirstOrDefault();
            if (graphicsSettingsObj == null) return;

            var serialized = new SerializedObject(graphicsSettingsObj);
            SerializedProperty prop = serialized.FindProperty("m_AlwaysIncludedShaders");
            if (prop == null) return;

            int addedCount = 0;
            var failedShaders = new System.Collections.Generic.List<string>();
            foreach (string shaderName in RequiredShaders)
            {
                Shader shader = Shader.Find(shaderName);
                if (shader == null)
                {
                    if (shaderName.StartsWith("BladeRift/", StringComparison.Ordinal))
                    {
                        failedShaders.Add($"missing:{shaderName}");
                    }
                    else
                    {
                        Debug.LogWarning($"[SF4iOSFrameworkBuilder] Optional fallback shader not found during registration: {shaderName}");
                    }
                    continue;
                }

                if (shaderName.StartsWith("BladeRift/", StringComparison.Ordinal) && ShaderUtil.ShaderHasError(shader))
                {
                    var msgs = ShaderUtil.GetShaderMessages(shader);
                    if (msgs != null)
                    {
                        foreach (var m in msgs)
                        {
                            Debug.LogError($"[SF4ShaderError] {shaderName} L{m.line} ({m.severity}): {m.message} {m.messageDetails}");
                        }
                    }
                    failedShaders.Add(shaderName);
                    continue;
                }

                bool alreadyPresent = false;
                for (int i = 0; i < prop.arraySize; i++)
                {
                    if (prop.GetArrayElementAtIndex(i).objectReferenceValue == shader)
                    {
                        alreadyPresent = true;
                        break;
                    }
                }
                if (!alreadyPresent)
                {
                    int idx = prop.arraySize;
                    prop.InsertArrayElementAtIndex(idx);
                    prop.GetArrayElementAtIndex(idx).objectReferenceValue = shader;
                    addedCount++;
                }
            }

            if (failedShaders.Count > 0)
            {
                throw new Exception($"[SF4iOSFrameworkBuilder] Critical custom shader compilation errors: {string.Join(", ", failedShaders)}");
            }

            serialized.ApplyModifiedPropertiesWithoutUndo();
            EditorUtility.SetDirty(graphicsSettingsObj);
            Debug.Log($"[SF4iOSFrameworkBuilder] Verified all BladeRift/URP/SF4_* shaders (zero HLSL errors; added {addedCount} to AlwaysIncludedShaders, total={prop.arraySize}).");
        }

        private static void PatchXcodeProjectForUAAL(string outputDir)
        {
#if UNITY_IOS
            string pbxPath = PBXProject.GetPBXProjectPath(outputDir);
            if (!File.Exists(pbxPath))
            {
                Debug.LogWarning($"[SF4iOSFrameworkBuilder] PBXProject not found at {pbxPath}");
                return;
            }

            var pbx = new PBXProject();
            pbx.ReadFromFile(pbxPath);

            string unityFrameworkGuid = pbx.GetUnityFrameworkTargetGuid();
            string mainTargetGuid = pbx.GetUnityMainTargetGuid();

            // Crucial UAAL fix: attach Unity's Data folder to UnityFramework so ShiftReminder can load
            // the Unity runtime solely by embedding UnityFramework.xcframework!
            string dataFileGuid = pbx.FindFileGuidByProjectPath("Data");
            if (!string.IsNullOrEmpty(dataFileGuid))
            {
                pbx.RemoveFileFromBuild(mainTargetGuid, dataFileGuid);
                pbx.AddFileToBuild(unityFrameworkGuid, dataFileGuid);
            }

            // Guarantee Swift `import UnityFramework`, stable bundle ID, and XCFramework distribution
            pbx.SetBuildProperty(unityFrameworkGuid, "DEFINES_MODULE", "YES");
            pbx.SetBuildProperty(unityFrameworkGuid, "PRODUCT_BUNDLE_IDENTIFIER", "com.unity3d.framework");
            pbx.SetBuildProperty(unityFrameworkGuid, "ENABLE_BITCODE", "NO");
            pbx.SetBuildProperty(unityFrameworkGuid, "BUILD_LIBRARY_FOR_DISTRIBUTION", "YES");
            pbx.SetBuildProperty(unityFrameworkGuid, "SKIP_INSTALL", "NO");
            pbx.SetBuildProperty(unityFrameworkGuid, "IPHONEOS_DEPLOYMENT_TARGET", "16.2");

            pbx.WriteToFile(pbxPath);
            Debug.Log("[SF4iOSFrameworkBuilder] Patched Unity-iPhone.xcodeproj for UnityFramework.xcframework UAAL packaging.");
#endif
        }

        private static void AttachSSAOFeature(UniversalRendererData rendererData)
        {
            if (rendererData == null) return;
            foreach (var existing in rendererData.rendererFeatures)
            {
                if (existing != null && existing.GetType().Name.Contains("ScreenSpaceAmbientOcclusion"))
                {
                    existing.SetActive(true);
                    ResourceReloader.ReloadAllNullIn(existing, UrpPackagePath);
                    return;
                }
            }

            Type ssaoType = typeof(UniversalRendererData).Assembly.GetType("UnityEngine.Rendering.Universal.ScreenSpaceAmbientOcclusion");
            if (ssaoType == null)
            {
                Debug.LogWarning("[SF4iOSFrameworkBuilder] URP ScreenSpaceAmbientOcclusion type not found; skipping SSAO mount.");
                return;
            }

            var ssao = ScriptableObject.CreateInstance(ssaoType) as ScriptableRendererFeature;
            if (ssao == null) return;
            ssao.name = "SF4_ScreenSpaceAmbientOcclusion";
            ssao.SetActive(true);
            ResourceReloader.ReloadAllNullIn(ssao, UrpPackagePath);

            var ssaoSO = new SerializedObject(ssao);
            var settings = ssaoSO.FindProperty("m_Settings");
            if (settings != null)
            {
                var intensity = settings.FindPropertyRelative("Intensity");
                if (intensity != null) intensity.floatValue = 0.85f;
                var radius = settings.FindPropertyRelative("Radius");
                if (radius != null) radius.floatValue = 0.42f;
                var direct = settings.FindPropertyRelative("DirectLightingStrength");
                if (direct != null) direct.floatValue = 0.24f;
                var source = settings.FindPropertyRelative("Source");
                if (source != null) source.intValue = 0; // Depth (fast & works cleanly on iPhone + OpenGLCore!)
                var downsample = settings.FindPropertyRelative("Downsample");
                if (downsample != null) downsample.boolValue = true;
                var afterOpaque = settings.FindPropertyRelative("AfterOpaque");
                if (afterOpaque != null) afterOpaque.boolValue = false;
                ssaoSO.ApplyModifiedPropertiesWithoutUndo();
            }

            AssetDatabase.AddObjectToAsset(ssao, rendererData);
            var rdSO = new SerializedObject(rendererData);
            var featuresProp = rdSO.FindProperty("m_RendererFeatures");
            var mapProp = rdSO.FindProperty("m_RendererFeatureMap");
            if (featuresProp != null && mapProp != null)
            {
                int idx = featuresProp.arraySize;
                featuresProp.InsertArrayElementAtIndex(idx);
                featuresProp.GetArrayElementAtIndex(idx).objectReferenceValue = ssao;
                mapProp.InsertArrayElementAtIndex(idx);
                mapProp.GetArrayElementAtIndex(idx).longValue = ssao.GetInstanceID();
                rdSO.ApplyModifiedPropertiesWithoutUndo();
            }
            rendererData.SetDirty();
            Debug.Log("[SF4iOSFrameworkBuilder] Mounted URP 14 ScreenSpaceAmbientOcclusion (Intensity=0.85, Radius=0.42) on SF4_URP_Renderer.");
        }

        private static void SetSerializedBool(SerializedObject so, string propName, bool val)
        {
            var p = so.FindProperty(propName);
            if (p != null) p.boolValue = val;
        }

        private static void SetSerializedInt(SerializedObject so, string propName, int val)
        {
            var p = so.FindProperty(propName);
            if (p != null) p.intValue = val;
        }

        private static void SetSerializedFloat(SerializedObject so, string propName, float val)
        {
            var p = so.FindProperty(propName);
            if (p != null) p.floatValue = val;
        }

        private static void EnsureDirectory(string assetRelativePath)
        {
            string full = Path.GetFullPath(assetRelativePath);
            if (!Directory.Exists(full))
            {
                Directory.CreateDirectory(full);
            }
        }

        private static string GetCommandLineArg(string name)
        {
            string[] args = Environment.GetCommandLineArgs();
            for (int i = 0; i < args.Length - 1; i++)
            {
                if (string.Equals(args[i], name, StringComparison.OrdinalIgnoreCase))
                {
                    return args[i + 1];
                }
            }
            return null;
        }
    }
}
#endif
