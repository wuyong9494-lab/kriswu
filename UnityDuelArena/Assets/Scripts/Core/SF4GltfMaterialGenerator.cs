using GLTFast;
using GLTFast.Logging;
using GLTFast.Materials;
using GLTFast.Schema;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Custom glTFast 6.x IMaterialGenerator that maps every glTF 2.0 material directly onto our
    /// always-included `BladeRift/URP/SF4_HeroPBR` and `BladeRift/URP/SF4_Unlit` HLSL shaders.
    /// Eliminates stripped glTFast ShaderGraph pink/magenta fallback errors and preserves 100% of
    /// embedded baseColor, normal, metallicRoughness, occlusion, emission, doubleSided & alphaMask data.
    /// </summary>
    public sealed class SF4GltfMaterialGenerator : IMaterialGenerator
    {
        private readonly bool isHero;
        private readonly Shader pbrShader;
        private readonly Shader unlitShader;
        private ICodeLogger logger;

        private static readonly int BaseMapId = Shader.PropertyToID("_BaseMap");
        private static readonly int BaseColorId = Shader.PropertyToID("_BaseColor");
        private static readonly int BumpMapId = Shader.PropertyToID("_BumpMap");
        private static readonly int BumpScaleId = Shader.PropertyToID("_BumpScale");
        private static readonly int HasNormalMapId = Shader.PropertyToID("_HasNormalMap");
        private static readonly int MetallicGlossMapId = Shader.PropertyToID("_MetallicGlossMap");
        private static readonly int MetallicId = Shader.PropertyToID("_Metallic");
        private static readonly int RoughnessId = Shader.PropertyToID("_Roughness");
        private static readonly int OcclusionMapId = Shader.PropertyToID("_OcclusionMap");
        private static readonly int OcclusionStrengthId = Shader.PropertyToID("_OcclusionStrength");
        private static readonly int EmissionMapId = Shader.PropertyToID("_EmissionMap");
        private static readonly int EmissionColorId = Shader.PropertyToID("_EmissionColor");
        private static readonly int AlphaClipId = Shader.PropertyToID("_AlphaClip");
        private static readonly int CutoffId = Shader.PropertyToID("_Cutoff");
        private static readonly int CullId = Shader.PropertyToID("_Cull");
        private static readonly int EdgeWearId = Shader.PropertyToID("_EdgeWearStrength");
        private static readonly int AnisoId = Shader.PropertyToID("_AnisoHighlight");
        private static readonly int SkinWrapId = Shader.PropertyToID("_SkinWrap");
        private static readonly int RimIntensityId = Shader.PropertyToID("_RimIntensity");

        public SF4GltfMaterialGenerator(bool isHero)
        {
            this.isHero = isHero;
            pbrShader = Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Lit")
                ?? Shader.Find("Standard");
            unlitShader = Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("Universal Render Pipeline/Unlit")
                ?? pbrShader;
        }

        public void SetLogger(ICodeLogger logger)
        {
            this.logger = logger;
        }

        public UnityEngine.Material GetDefaultMaterial(bool pointsSupport = false)
        {
            var mat = new UnityEngine.Material(pbrShader) { name = "SF4_DefaultGltfMaterial" };
            mat.SetColor(BaseColorId, new Color(0.55f, 0.55f, 0.58f, 1f));
            mat.SetFloat(MetallicId, 0.0f);
            mat.SetFloat(RoughnessId, 0.82f);
            mat.SetFloat(CullId, (float)CullMode.Back);
            return mat;
        }

        public UnityEngine.Material GenerateMaterial(MaterialBase gltfMaterial, IGltfReadable gltf, bool pointsSupport = false)
        {
            if (gltfMaterial == null)
            {
                return GetDefaultMaterial(pointsSupport);
            }

            string matName = string.IsNullOrEmpty(gltfMaterial.name) ? "SF4_GltfMat" : gltfMaterial.name;
            string lower = matName.ToLowerInvariant();
            bool isSkyOrUnlit = (gltfMaterial.Extensions != null && gltfMaterial.Extensions.KHR_materials_unlit != null)
                || lower.Contains("sky")
                || lower.Contains("panorama");

            if (isSkyOrUnlit && unlitShader != null)
            {
                var unlitMat = new UnityEngine.Material(unlitShader) { name = matName };
                Color baseCol = ReadSafeBaseColor(gltfMaterial.PbrMetallicRoughness);
                unlitMat.SetColor(BaseColorId, baseCol);
                if (gltfMaterial.PbrMetallicRoughness?.BaseColorTexture != null)
                {
                    AssignTexture(unlitMat, BaseMapId, gltfMaterial.PbrMetallicRoughness.BaseColorTexture.index, gltf, applyST: true);
                }
                unlitMat.SetFloat(CullId, (float)(gltfMaterial.doubleSided || isSkyOrUnlit ? CullMode.Off : CullMode.Back));
                if (gltfMaterial.GetAlphaMode() == MaterialBase.AlphaMode.Mask)
                {
                    unlitMat.SetFloat(AlphaClipId, 1f);
                    unlitMat.SetFloat(CutoffId, gltfMaterial.alphaCutoff);
                    unlitMat.renderQueue = (int)RenderQueue.AlphaTest;
                }
                return unlitMat;
            }

            var mat = new UnityEngine.Material(pbrShader) { name = matName };
            mat.SetFloat(CullId, (float)(gltfMaterial.doubleSided ? CullMode.Off : CullMode.Back));

            float metallic = 0.0f;
            float roughness = 0.85f;
            Color baseColor = Color.white;
            bool hasMRTex = false;

            var pbr = gltfMaterial.PbrMetallicRoughness;
            if (pbr != null)
            {
                baseColor = ReadSafeBaseColor(pbr);
                metallic = Mathf.Clamp01(pbr.metallicFactor);
                roughness = Mathf.Clamp01(pbr.roughnessFactor);

                if (pbr.BaseColorTexture != null)
                {
                    AssignTexture(mat, BaseMapId, pbr.BaseColorTexture.index, gltf, applyST: true);
                }
                if (pbr.MetallicRoughnessTexture != null)
                {
                    hasMRTex = AssignTexture(mat, MetallicGlossMapId, pbr.MetallicRoughnessTexture.index, gltf, applyST: false);
                }
            }

            // Safety fallback: if a material expected a metallicRoughness texture that wasn't present,
            // prevent glTF's default metallicFactor=1.0 from turning it into untextured chrome.
            if (!hasMRTex && pbr?.MetallicRoughnessTexture != null)
            {
                metallic = Mathf.Min(metallic, isHero ? 0.35f : 0.08f);
                roughness = Mathf.Max(roughness, 0.58f);
            }

            bool isSkin = isHero && (
                lower.Contains("skin") || lower.Contains("head") || lower.Contains("face")
                || lower.Contains("neck") || lower.Contains("likeness") || lower.Contains("portrait")
                || lower.Contains("hand")
                || (lower.StartsWith("material.") && metallic <= 0.05f && gltfMaterial.NormalTexture == null)
            );
            if (isSkin)
            {
                // Keep human portraits matte & warm (never metallic chrome!)
                metallic = Mathf.Min(metallic, 0.04f);
                roughness = Mathf.Max(roughness, 0.64f);
            }

            mat.SetColor(BaseColorId, baseColor);
            mat.SetFloat(MetallicId, metallic);
            mat.SetFloat(RoughnessId, roughness);

            if (gltfMaterial.NormalTexture != null && gltfMaterial.NormalTexture.index >= 0)
            {
                if (AssignTexture(mat, BumpMapId, gltfMaterial.NormalTexture.index, gltf, applyST: false))
                {
                    mat.SetFloat(HasNormalMapId, 1f);
                    mat.SetFloat(BumpScaleId, Mathf.Clamp(gltfMaterial.NormalTexture.scale, 0.1f, 2.2f));
                }
            }

            if (gltfMaterial.OcclusionTexture != null && gltfMaterial.OcclusionTexture.index >= 0)
            {
                if (AssignTexture(mat, OcclusionMapId, gltfMaterial.OcclusionTexture.index, gltf, applyST: false))
                {
                    mat.SetFloat(OcclusionStrengthId, Mathf.Clamp01(gltfMaterial.OcclusionTexture.strength));
                }
            }

            Color emissive = ReadSafeEmissive(gltfMaterial);
            bool hasEmissiveColor = emissive.r > 0.001f || emissive.g > 0.001f || emissive.b > 0.001f;
            if (gltfMaterial.EmissiveTexture != null && gltfMaterial.EmissiveTexture.index >= 0)
            {
                AssignTexture(mat, EmissionMapId, gltfMaterial.EmissiveTexture.index, gltf, applyST: false);
                mat.SetColor(EmissionColorId, hasEmissiveColor ? emissive * 1.45f : Color.white * 1.25f);
            }
            else if (hasEmissiveColor)
            {
                mat.SetColor(EmissionColorId, new Color(emissive.r * 1.85f, emissive.g * 1.85f, emissive.b * 1.85f, 1f));
            }
            else
            {
                mat.SetColor(EmissionColorId, Color.black);
            }

            if (gltfMaterial.GetAlphaMode() == MaterialBase.AlphaMode.Mask)
            {
                mat.SetFloat(AlphaClipId, 1f);
                mat.SetFloat(CutoffId, Mathf.Clamp(gltfMaterial.alphaCutoff, 0.05f, 0.95f));
                mat.renderQueue = (int)RenderQueue.AlphaTest;
            }

            // Explicitly initialize dynamic combat uniforms so stage & hero materials share clean state
            mat.SetColor("_RimColor", new Color(0.65f, 0.78f, 0.95f, 1f));
            mat.SetFloat("_RimPower", 3.2f);
            mat.SetColor("_ImpactFlashColor", new Color(1.35f, 1.05f, 0.55f, 1f));
            mat.SetFloat("_ImpactFlash", 0f);
            mat.SetFloat("_ShadowWorldBlend", 0f);

            // Sculptural SF4 hero enhancements (subtle in normal combat; vivid rim surges during Shadow World)
            if (isHero)
            {
                mat.SetFloat(SkinWrapId, isSkin ? 0.28f : 0.0f);
                mat.SetFloat(EdgeWearId, isSkin ? 0.0f : 0.20f);
                mat.SetFloat(AnisoId, isSkin ? 0.0f : 0.22f);
                mat.SetFloat(RimIntensityId, isSkin ? 0.05f : 0.11f);
            }
            else
            {
                mat.SetFloat(SkinWrapId, 0.0f);
                mat.SetFloat(EdgeWearId, 0.0f);
                mat.SetFloat(AnisoId, 0.0f);
                mat.SetFloat(RimIntensityId, 0.0f);
            }

            return mat;
        }

        private static Color ReadSafeBaseColor(PbrMetallicRoughnessBase pbr)
        {
            if (pbr == null) return Color.white;
            float[] f = pbr.baseColorFactor;
            if (f == null || f.Length < 3)
            {
                return Color.white;
            }
            float r = Mathf.Clamp01(f[0]);
            float g = Mathf.Clamp01(f[1]);
            float b = Mathf.Clamp01(f[2]);
            float a = f.Length >= 4 ? Mathf.Clamp01(f[3]) : 1f;
            // glTF baseColorFactor is specified in linear space; Unity Material.SetColor expects gamma sRGB
            // and automatically converts to linear on GPU upload when PlayerSettings.colorSpace == Linear.
            return new Color(r, g, b, a).gamma;
        }

        private static Color ReadSafeEmissive(MaterialBase mat)
        {
            if (mat == null) return Color.black;
            float[] e = mat.emissiveFactor;
            if (e == null || e.Length < 3) return Color.black;
            float r = Mathf.Max(0f, e[0]);
            float g = Mathf.Max(0f, e[1]);
            float b = Mathf.Max(0f, e[2]);
            if (r < 0.001f && g < 0.001f && b < 0.001f) return Color.black;
            return new Color(r, g, b, 1f).gamma;
        }

        private static bool AssignTexture(UnityEngine.Material mat, int propId, int texIndex, IGltfReadable gltf, bool applyST)
        {
            if (texIndex < 0) return false;
            Texture2D tex = gltf.GetTexture(texIndex);
            if (tex == null || tex.width <= 0 || tex.height <= 0) return false;
            mat.SetTexture(propId, tex);
            if (applyST)
            {
                bool flipY = gltf.IsTextureYFlipped(texIndex);
                mat.SetTextureScale(propId, flipY ? new Vector2(1f, -1f) : Vector2.one);
                mat.SetTextureOffset(propId, flipY ? new Vector2(0f, 1f) : Vector2.zero);
            }
            return true;
        }
    }
}
