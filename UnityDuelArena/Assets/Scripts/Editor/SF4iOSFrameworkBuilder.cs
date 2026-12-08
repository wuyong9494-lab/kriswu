#if UNITY_EDITOR
using System;
using System.IO;
using System.Linq;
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
    /// 3. Registers all 5 custom `BladeRift/URP/SF4_*` HLSL shaders in `Always Included Shaders`.
    /// 4. Exports an iOS ARM64 Metal Xcode project configured for `UnityFramework.xcframework` UAAL embedding.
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
            "Universal Render Pipeline/Lit",
            "Universal Render Pipeline/Unlit"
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
            // Chromatic Aberration, Blit, CopyColor, CopyDepth) so URP renders full HDR post-processing on iPhone!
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

            var pipelineAsset = AssetDatabase.LoadAssetAtPath<UniversalRenderPipelineAsset>(pipelinePath);
            if (pipelineAsset == null)
            {
                pipelineAsset = UniversalRenderPipelineAsset.Create(rendererData);
                AssetDatabase.CreateAsset(pipelineAsset, pipelinePath);
            }
            ResourceReloader.ReloadAllNullIn(pipelineAsset, UrpPackagePath);

            // Configure mobile-flagship SF4 quality (matches iPhone A14-A18 60fps thermal budget)
            pipelineAsset.supportsHDR = true;
            pipelineAsset.msaaSampleCount = 2;
            pipelineAsset.renderScale = 1.0f;
            pipelineAsset.supportsCameraOpaqueTexture = true;  // Required for SF4_ShockwaveDistortion!
            pipelineAsset.supportsCameraDepthTexture = true;   // Required for soft depth-faded slashes & flipbooks!
            pipelineAsset.shadowDistance = 26f;
            pipelineAsset.shadowCascadeCount = 2;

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
            PlayerSettings.defaultInterfaceOrientation = UIOrientation.LandscapeLeft;
            PlayerSettings.allowedAutorotateToPortrait = false;
            PlayerSettings.allowedAutorotateToPortraitUpsideDown = false;
            PlayerSettings.allowedAutorotateToLandscapeLeft = true;
            PlayerSettings.allowedAutorotateToLandscapeRight = true;
            PlayerSettings.stripEngineCode = false; // Keep glTFast & dynamic URP components intact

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
