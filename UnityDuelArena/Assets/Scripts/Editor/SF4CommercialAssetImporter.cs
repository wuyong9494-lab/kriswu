using System;
using UnityEditor;
using UnityEngine;

namespace BladeRift.SF4.Editor
{
    /// <summary>
    /// Phase 4 Commercial Asset Auto-Importer.
    /// Scoped strictly to assets staged under `Assets/CommercialPacks/` (never touches
    /// existing `Resources/` assets). Automatically applies iOS Metal ASTC 4x4/6x6
    /// compression, mipmaps, linear/sRGB classification, Humanoid Avatar rigging for
    /// character/mocap FBXs, and Built-in Standard -> URP Lit material upgrades so
    /// licensed Unity Asset Store / Fab packs drop in cleanly with zero pink shaders.
    /// </summary>
    public sealed class SF4CommercialAssetImporter : AssetPostprocessor
    {
        private const string CommercialRootMarker = "/CommercialPacks/";

        private bool IsCommercialAsset(out string normalizedPath)
        {
            normalizedPath = string.IsNullOrEmpty(assetPath) ? string.Empty : assetPath.Replace('\\', '/');
            return normalizedPath.IndexOf(CommercialRootMarker, StringComparison.OrdinalIgnoreCase) >= 0;
        }

        private void OnPreprocessTexture()
        {
            if (!IsCommercialAsset(out string path)) return;
            var ti = assetImporter as TextureImporter;
            if (ti == null) return;

            string lower = path.ToLowerInvariant();
            bool isNormal = lower.Contains("_normal")
                         || lower.Contains("_nrm")
                         || lower.Contains("_bump")
                         || lower.Contains("_ddn")
                         || lower.Contains("normalmap");
            bool isLinearMask = lower.Contains("_orm")
                             || lower.Contains("_arm")
                             || lower.Contains("_rough")
                             || lower.Contains("_metal")
                             || lower.Contains("_ao")
                             || lower.Contains("_mask")
                             || lower.Contains("_rma")
                             || lower.Contains("_gloss")
                             || lower.Contains("_height");
            bool isUiOrVfx = lower.Contains("/ui/")
                          || lower.Contains("/vfx/")
                          || lower.Contains("_icon")
                          || lower.Contains("_vfx")
                          || lower.Contains("_flipbook");
            bool isHeroOrEnv = lower.Contains("/characters/")
                            || lower.Contains("/heroes/")
                            || lower.Contains("/environments/")
                            || lower.Contains("/stages/");

            if (isNormal)
            {
                ti.textureType = TextureImporterType.NormalMap;
                ti.sRGBTexture = false;
                ti.mipmapEnabled = true;
                ti.anisoLevel = 4;
                ApplyIosAstc(ti, TextureImporterFormat.ASTC_4x4, isHeroOrEnv ? 2048 : 1024);
            }
            else if (isLinearMask)
            {
                ti.textureType = TextureImporterType.Default;
                ti.sRGBTexture = false;
                ti.mipmapEnabled = true;
                ti.anisoLevel = 4;
                ApplyIosAstc(ti, TextureImporterFormat.ASTC_6x6, isHeroOrEnv ? 2048 : 1024);
            }
            else if (isUiOrVfx)
            {
                ti.textureType = TextureImporterType.Default;
                ti.sRGBTexture = true;
                ti.mipmapEnabled = false;
                ti.wrapMode = TextureWrapMode.Clamp;
                ti.alphaIsTransparency = true;
                ApplyIosAstc(ti, TextureImporterFormat.ASTC_4x4, 1024);
            }
            else
            {
                ti.textureType = TextureImporterType.Default;
                ti.sRGBTexture = true;
                ti.mipmapEnabled = true;
                ti.anisoLevel = 4;
                ApplyIosAstc(ti, TextureImporterFormat.ASTC_6x6, isHeroOrEnv ? 2048 : 1024);
            }
        }

        private void OnPreprocessModel()
        {
            if (!IsCommercialAsset(out string path)) return;
            var mi = assetImporter as ModelImporter;
            if (mi == null) return;

            string lower = path.ToLowerInvariant();
            bool isCharacter = lower.Contains("/characters/") || lower.Contains("/heroes/");
            bool isAnimation = lower.Contains("/animations/") || lower.Contains("/mocap/");
            bool needsCpuRead = lower.Contains("/cloth/") || lower.Contains("/hitbox/");

            mi.importNormals = ModelImporterNormals.Import;
            mi.importTangents = ModelImporterTangents.CalculateMikk;
            mi.meshCompression = ModelImporterMeshCompression.Medium;
            mi.isReadable = needsCpuRead;
            mi.importBlendShapes = true;
            mi.importVisibility = false;
            mi.importCameras = false;
            mi.importLights = false;

            if (isCharacter)
            {
                mi.animationType = ModelImporterAnimationType.Human;
                mi.avatarSetup = ModelImporterAvatarSetup.CreateFromThisModel;
                // Preserve bone transforms so SF4Collision weapon/hurtbox sockets & spring bones can bind cleanly.
                mi.optimizeGameObjects = false;
                mi.skinWeights = ModelImporterSkinWeights.Standard;
            }
            else if (isAnimation)
            {
                mi.animationType = ModelImporterAnimationType.Human;
                mi.animationCompression = ModelImporterAnimationCompression.Optimal;
                mi.resampleCurves = true;
            }
            else
            {
                mi.animationType = ModelImporterAnimationType.None;
            }
        }

        private Material OnAssignMaterialModel(Material material, Renderer renderer)
        {
            if (!IsCommercialAsset(out string path)) return null;
            if (material == null || material.shader == null) return null;

            string shaderName = material.shader.name ?? string.Empty;
            bool isZeroDollarHero = path.IndexOf("/ZeroDollar/Characters/", StringComparison.OrdinalIgnoreCase) >= 0
                                 || path.IndexOf("/ZeroDollar/Weapons/", StringComparison.OrdinalIgnoreCase) >= 0;
            bool isLegacyBuiltin = shaderName == "Standard"
                                || shaderName == "Standard (Specular setup)"
                                || shaderName.StartsWith("Legacy Shaders/", StringComparison.Ordinal)
                                || (isZeroDollarHero && shaderName == "Universal Render Pipeline/Lit");
            if (!isLegacyBuiltin) return null;

            Shader targetShader = isZeroDollarHero
                ? (Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit"))
                : Shader.Find("Universal Render Pipeline/Lit");
            if (targetShader == null) return null;

            Texture mainTex = material.HasProperty("_BaseMap") ? material.GetTexture("_BaseMap")
                : (material.HasProperty("_MainTex") ? material.GetTexture("_MainTex") : null);
            Color mainColor = material.HasProperty("_BaseColor") ? material.GetColor("_BaseColor")
                : (material.HasProperty("_Color") ? material.GetColor("_Color") : Color.white);
            Texture bumpMap = material.HasProperty("_BumpMap") ? material.GetTexture("_BumpMap") : null;
            float bumpScale = material.HasProperty("_BumpScale") ? material.GetFloat("_BumpScale") : 1f;
            Texture metalMap = material.HasProperty("_MetallicGlossMap") ? material.GetTexture("_MetallicGlossMap") : null;
            float metallic = material.HasProperty("_Metallic") ? material.GetFloat("_Metallic") : 0f;
            float smoothness = material.HasProperty("_Smoothness") ? material.GetFloat("_Smoothness")
                : (material.HasProperty("_Glossiness") ? material.GetFloat("_Glossiness") : 0.45f);
            Texture occMap = material.HasProperty("_OcclusionMap") ? material.GetTexture("_OcclusionMap") : null;
            Texture emiMap = material.HasProperty("_EmissionMap") ? material.GetTexture("_EmissionMap") : null;
            Color emiColor = material.HasProperty("_EmissionColor") ? material.GetColor("_EmissionColor") : Color.black;

            material.shader = targetShader;
            if (mainTex != null && material.HasProperty("_BaseMap")) material.SetTexture("_BaseMap", mainTex);
            if (material.HasProperty("_BaseColor")) material.SetColor("_BaseColor", mainColor);
            if (bumpMap != null && material.HasProperty("_BumpMap"))
            {
                material.SetTexture("_BumpMap", bumpMap);
                material.EnableKeyword("_NORMALMAP");
                if (material.HasProperty("_HasNormalMap")) material.SetFloat("_HasNormalMap", 1f);
            }
            if (material.HasProperty("_BumpScale")) material.SetFloat("_BumpScale", bumpScale);
            if (metalMap != null && material.HasProperty("_MetallicGlossMap"))
            {
                material.SetTexture("_MetallicGlossMap", metalMap);
                material.EnableKeyword("_METALLICSPECGLOSSMAP");
            }
            if (material.HasProperty("_Metallic")) material.SetFloat("_Metallic", metallic);
            if (material.HasProperty("_Smoothness")) material.SetFloat("_Smoothness", smoothness);
            if (material.HasProperty("_Roughness")) material.SetFloat("_Roughness", Mathf.Clamp01(1f - smoothness));
            if (occMap != null && material.HasProperty("_OcclusionMap")) material.SetTexture("_OcclusionMap", occMap);
            if (emiMap != null && material.HasProperty("_EmissionMap"))
            {
                material.SetTexture("_EmissionMap", emiMap);
                material.EnableKeyword("_EMISSION");
            }
            if (material.HasProperty("_EmissionColor")) material.SetColor("_EmissionColor", emiColor);

            return material;
        }

        private static void ApplyIosAstc(TextureImporter ti, TextureImporterFormat format, int maxSize)
        {
            var ios = ti.GetPlatformTextureSettings("iPhone");
            ios.name = "iPhone";
            ios.overridden = true;
            ios.maxTextureSize = maxSize;
            ios.format = format;
            ios.compressionQuality = 100;
            ti.SetPlatformTextureSettings(ios);
        }
    }
}
