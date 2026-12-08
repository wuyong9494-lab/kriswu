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
    /// 1. Programmatically generates the URP Pipeline Asset (HDR ON, 2x MSAA, _CameraOpaqueTexture ON for
    ///    shockwave refraction distortion, _CameraDepthTexture ON for soft blade slashes, 2048px soft shadows).
    /// 2. Registers all 5 custom `BladeRift/URP/SF4_*` HLSL shaders in `Always Included Shaders` so IL2CPP
    ///    never strips them on iPhone.
    /// 3. Builds `Assets/Scenes/SF4Arena.unity` and exports an iOS ARM64 Metal Xcode project configured for
    ///    Unity-as-a-Library (`UnityFramework.xcframework` with Data folder bound to UnityFramework target!).
    /// </summary>
    public static class SF4iOSFrameworkBuilder
    {
        private const string UrpFolder = "Assets/Settings";
        private const string ScenePath = "Assets/Scenes/SF4Arena.unity";
        private static readonly string[] RequiredShaders =
        {
            "BladeRift/URP/SF4_HeroPBR",
            "BladeRift/URP/SF4_BladeSlash3D",
            "BladeRift/URP/SF4_ShockwaveDistortion",
            "BladeRift/URP/SF4_FlipbookVFX",
            "BladeRift/URP/SF4_ShadowMistDissolve",
            "Universal Render Pipeline/Lit"
        };

        [MenuItem("BladeRift SF4/1. Setup URP Pipeline & Main Scene")]
        public static void SetupURPAndMainScene()
        {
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

            var pipelineAsset = AssetDatabase.LoadAssetAtPath<UniversalRenderPipelineAsset>(pipelinePath);
            if (pipelineAsset == null)
            {
                pipelineAsset = UniversalRenderPipelineAsset.Create(rendererData);
                AssetDatabase.CreateAsset(pipelineAsset, pipelinePath);
            }

            // Configure mobile-flagship SF4 quality (matches real iPhone A14-A18 60fps budget)
            pipelineAsset.supportsHDR = true;
            pipelineAsset.msaaSampleCount = 2;
            pipelineAsset.renderScale = 1.0f;
            pipelineAsset.supportsCameraOpaqueTexture = true;  // Required for SF4_ShockwaveDistortion!
            pipelineAsset.supportsCameraDepthTexture = true;   // Required for soft depth-faded slashes & flipbooks!
            pipelineAsset.shadowDistance = 26f;
            pipelineAsset.shadowCascadeCount = 2;

            EditorUtility.SetDirty(rendererData);
            EditorUtility.SetDirty(pipelineAsset);

            GraphicsSettings.defaultRenderPipeline = pipelineAsset;
            QualitySettings.renderPipeline = pipelineAsset;

            RegisterAlwaysIncludedShaders();
            BuildMainArenaScene();

            AssetDatabase.SaveAssets();
            AssetDatabase.Refresh();
            Debug.Log("[SF4iOSFrameworkBuilder] URP Pipeline, Always-Included Shaders, and SF4Arena.unity ready.");
        }

        [MenuItem("BladeRift SF4/2. Export iOS UnityFramework Xcode Project")]
        public static void BuildiOSLibrary()
        {
            SetupURPAndMainScene();

            string outputDir = GetCommandLineArg("-sf4OutputPath")
                ?? GetCommandLineArg("-customBuildPath")
                ?? Path.GetFullPath("Build/iOS");
            Directory.CreateDirectory(outputDir);

            // Switch to iOS ARM64 Metal + IL2CPP (iOS 16.2+ matching ShiftReminder deployment target)
            EditorUserBuildSettings.SwitchActiveBuildTarget(BuildTargetGroup.iOS, BuildTarget.iOS);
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
            Debug.Log($"[SF4iOSFrameworkBuilder] iOS UnityFramework Xcode project exported to: {outputDir}");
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

            foreach (string shaderName in RequiredShaders)
            {
                Shader shader = Shader.Find(shaderName);
                if (shader == null)
                {
                    Debug.LogWarning($"[SF4iOSFrameworkBuilder] Shader not found during registration: {shaderName}");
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
                }
            }

            serialized.ApplyModifiedPropertiesWithoutUndo();
            EditorUtility.SetDirty(graphicsSettingsObj);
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

            // Enable bitcode off + module stability + library distribution for XCFramework packaging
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
