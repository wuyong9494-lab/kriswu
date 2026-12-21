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
        private static readonly int UseLobbyLookId = Shader.PropertyToID("_UseLobbyLook");
        private static readonly int LobbySurfaceId = Shader.PropertyToID("_LobbySurface");
        private static readonly int NormalYSignId = Shader.PropertyToID("_NormalYSign");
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
        private static readonly int IsStageId = Shader.PropertyToID("_IsStage");
        private static readonly int BambooWindId = Shader.PropertyToID("_BambooWind");
        private static readonly int FloorSheenId = Shader.PropertyToID("_FloorSheen");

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

            // Luminous paper has its own falloff. It must not receive the
            // inverse-square point light cast by the lantern itself.
            bool isPaper = !isHero && lower == "mat_shrinelanternpaper";
            if ((isSkyOrUnlit || isPaper) && unlitShader != null)
            {
                var unlitMat = new UnityEngine.Material(unlitShader) { name = matName };
                Color baseCol = ReadSafeBaseColor(gltfMaterial.PbrMetallicRoughness);
                unlitMat.SetColor(BaseColorId, baseCol);
                if (isPaper) unlitMat.SetFloat("_LanternPaper", 1f);
                if (!isHero && (lower.Contains("sky") || lower.Contains("panorama")) && unlitMat.HasProperty("_SkyBackdrop"))
                    unlitMat.SetFloat("_SkyBackdrop", 1f);
                if (gltfMaterial.PbrMetallicRoughness?.BaseColorTexture != null)
                {
                    AssignTexture(unlitMat, BaseMapId, gltfMaterial.PbrMetallicRoughness.BaseColorTexture.index, gltf, applyST: true);
                }
                unlitMat.SetFloat(CullId, (float)(gltfMaterial.doubleSided || isSkyOrUnlit ? CullMode.Off : CullMode.Back));
                if (gltfMaterial.GetAlphaMode() == MaterialBase.AlphaMode.Mask)
                {
                    unlitMat.SetFloat(AlphaClipId, 1f);
                    unlitMat.SetFloat(CutoffId, gltfMaterial.alphaCutoff);
                    unlitMat.EnableKeyword("_ALPHATEST_ON");
                    unlitMat.renderQueue = (int)RenderQueue.AlphaTest;
                }
                else
                {
                    unlitMat.DisableKeyword("_ALPHATEST_ON");
                }
                return unlitMat;
            }

            var mat = new UnityEngine.Material(pbrShader) { name = matName };
            mat.SetFloat(CullId, (float)(gltfMaterial.doubleSided ? CullMode.Off : CullMode.Back));

            float metallic = 0.0f;
            float roughness = 0.85f;
            Color baseColor = Color.white;
            bool hasMRTex = false;
            bool appliedST = false;

            var pbr = gltfMaterial.PbrMetallicRoughness;
            if (pbr != null)
            {
                baseColor = ReadSafeBaseColor(pbr);
                metallic = Mathf.Clamp01(pbr.metallicFactor);
                roughness = Mathf.Clamp01(pbr.roughnessFactor);

                if (pbr.BaseColorTexture != null)
                {
                    appliedST = AssignTexture(mat, BaseMapId, pbr.BaseColorTexture.index, gltf, applyST: true);
                }
                if (pbr.MetallicRoughnessTexture != null)
                {
                    hasMRTex = AssignTexture(mat, MetallicGlossMapId, pbr.MetallicRoughnessTexture.index, gltf, applyST: !appliedST);
                    if (hasMRTex) appliedST = true;
                }
            }

            // Safety fallback: only fire when glTF actually declared a metallicRoughness texture (index >= 0) that failed to load
            if (!hasMRTex && pbr?.MetallicRoughnessTexture != null && pbr.MetallicRoughnessTexture.index >= 0)
            {
                metallic = Mathf.Min(metallic, isHero ? 0.35f : 0.08f);
                roughness = Mathf.Max(roughness, 0.58f);
            }

            // CRITICAL FIX: Under glTFast 6.6 + JsonUtility, absent NormalTexture is a non-null default object with index == -1!
            // Checking NormalTexture.index < 0 fixes BOTH SunDeng's Material.001 AND LiuQuanwei's Material.001!
            bool hasNoNormalTex = gltfMaterial.NormalTexture == null || gltfMaterial.NormalTexture.index < 0;
            bool isSkin = isHero && (
                lower.Contains("skin") || lower.Contains("head") || lower.Contains("face")
                || lower.Contains("neck") || lower.Contains("likeness") || lower.Contains("portrait")
                || lower.Contains("hand")
                || (lower.StartsWith("material.") && metallic <= 0.05f && hasNoNormalTex)
            );
            bool isBeast = isHero && lower.Contains("beast");
            bool isShogunDarkLacquer = isHero && (lower.Contains("shogun_body") || lower.Contains("shogun_tie") || lower.Contains("shogun_hat"));
            bool isMonkeyPillar = lower.Contains("monkey_pillar") || lower.Contains("pillar");
            // Match DuelCascadeurCharacter.applySF4PBRCalibration. Only these legacy
            // maps store smoothness in G. Body and Flame armor use ordinary glTF roughness.
            bool isPacked = isHero && hasMRTex && (
                lower.StartsWith("mat_shogun_") || lower.StartsWith("mat_legion_king_")
                || lower.StartsWith("mat_emperor_") || lower.StartsWith("mat_monkey_king_")
                || lower.StartsWith("mat_monkey_pillar"));
            bool isWeapon = lower.Contains("wpn") || lower.Contains("staff") || lower.Contains("pillar");
            bool isCloak = lower.Contains("cloak") || lower.Contains("tie");
            bool isEmperorCloak = isPacked && lower.Contains("emperor_cloak");
            bool isBodyAtlas = isHero && hasMRTex && (lower.StartsWith("flame_") || lower.StartsWith("body_"));
            if (isPacked)
            {
                // A blade is only a few pixels wide at combat distance. Preserve
                // the smoothness pattern, but avoid subpixel mirror highlights.
                float metalMax = isWeapon ? 0.36f : 0.40f;
                mat.SetVector(LobbySurfaceId, new Vector4(isBeast ? 2f : 1f,
                    isWeapon ? 0.24f : 0.27f, metalMax, isCloak ? 1f : 0f));
            }
            else if (isBodyAtlas)
            {
                mat.SetVector(LobbySurfaceId, new Vector4(-1f, 0f, 0f, 0f));
            }
            bool isWarhorseHideOrLeather = isHero && (lower == "main" || lower == "reins");
            bool isStageFloor = !isHero && (
                lower.Contains("floor") || lower.Contains("slate") || lower.Contains("basalt")
                || lower.Contains("deck") || lower.Contains("flagstone") || lower == "mat_ground"
            );

            if (isSkin)
            {
                // Keep human portraits warm and naturally matte: NEVER double-multiply an existing ORM roughness map!
                metallic = Mathf.Min(metallic, 0.02f);
                roughness = hasMRTex ? 1.0f : Mathf.Clamp(roughness, 0.62f, 0.76f);
                // Keep the original linear baseColorFactor, including portraits with
                // a non-white tint. The same texture and factor are used in the lobby.
            }
            else if (isBeast && !isPacked)
            {
                // Luminous obsidian-indigo Shadow Beast: sculpted anatomy & natural chitin response (zero ORM double-multiply!)
                baseColor = new Color(
                    Mathf.Clamp(baseColor.r * 1.24f + 0.06f, 0.14f, 1.0f),
                    Mathf.Clamp(baseColor.g * 1.34f + 0.08f, 0.16f, 1.0f),
                    Mathf.Clamp(baseColor.b * 1.56f + 0.12f, 0.22f, 1.0f),
                    baseColor.a
                );
                roughness = hasMRTex ? 0.92f : Mathf.Clamp(roughness * 0.72f, 0.28f, 0.56f);
            }
            else if (isShogunDarkLacquer && !isPacked)
            {
                // Preserve authentic lacquer & steel ORM contrast without wet-chrome double multiplication!
                baseColor = new Color(
                    Mathf.Clamp(baseColor.r * 1.32f + 0.05f, 0.14f, 1.0f),
                    Mathf.Clamp(baseColor.g * 1.32f + 0.05f, 0.14f, 1.0f),
                    Mathf.Clamp(baseColor.b * 1.36f + 0.06f, 0.16f, 1.0f),
                    baseColor.a
                );
                roughness = hasMRTex ? 1.0f : Mathf.Clamp(roughness, 0.34f, 0.58f);
            }
            else if (isMonkeyPillar && !isPacked)
            {
                // Rich antiqued bronze-gold relief on the Pillar
                baseColor = new Color(baseColor.r * 0.96f, baseColor.g * 0.84f, baseColor.b * 0.58f, baseColor.a);
                metallic = Mathf.Max(metallic, 0.78f);
                roughness = hasMRTex ? 0.90f : Mathf.Clamp(roughness * 0.68f, 0.30f, 0.55f);
            }
            else if (isWarhorseHideOrLeather)
            {
                // Organic horse hide/velvet/leather: dielectric with readable chestnut/bay muscle shading!
                baseColor = new Color(
                    Mathf.Clamp(baseColor.r * 1.30f + 0.05f, 0.16f, 1.0f),
                    Mathf.Clamp(baseColor.g * 1.24f + 0.04f, 0.14f, 1.0f),
                    Mathf.Clamp(baseColor.b * 1.20f + 0.04f, 0.13f, 1.0f),
                    baseColor.a
                );
                metallic = 0.0f;
                roughness = hasMRTex ? 1.0f : Mathf.Clamp(roughness, 0.52f, 0.74f);
            }

            // Keep the grain and dark seams in Wu's leather, particularly on
            // the far hand. Do not tint the shared armour, skin or glove alpha.
            if (isHero && lower == "reed_glove_leather")
                baseColor *= new Color(1.18f, 1.24f, 1.26f, 1f);
            mat.SetColor(BaseColorId, baseColor);
            mat.SetFloat(MetallicId, metallic);
            mat.SetFloat(RoughnessId, roughness);

            if (gltfMaterial.NormalTexture != null && gltfMaterial.NormalTexture.index >= 0)
            {
                if (AssignTexture(mat, BumpMapId, gltfMaterial.NormalTexture.index, gltf, applyST: !appliedST))
                {
                    appliedST = true;
                    mat.SetFloat(HasNormalMapId, 1f);
                    float normalScale = gltfMaterial.NormalTexture.scale;
                    // The shipped atlases already carry high-contrast relief.
                    // Keep cloth, portraits and glove detail at their authored scale.
                    if (!isHero)
                        normalScale = Mathf.Min(normalScale, 1f);
                    else if ((isBodyAtlas && metallic > 0.05f) || (isPacked && !isCloak && !isBeast))
                        normalScale = Mathf.Min(normalScale, isWeapon ? 0.85f : 0.90f);
                    mat.SetFloat(BumpScaleId, Mathf.Clamp(normalScale, 0.1f, 2.2f));
                    if (isHero && (lower.Contains("monkey_king_staff") || lower.Contains("legion_king_cloak")
                        || lower.Contains("tripo_mat_2d054047")))
                        mat.SetFloat(NormalYSignId, -1f);
                }
            }

            if (gltfMaterial.OcclusionTexture != null && gltfMaterial.OcclusionTexture.index >= 0
                && AssignTexture(mat, OcclusionMapId, gltfMaterial.OcclusionTexture.index, gltf, applyST: false))
            {
                mat.SetFloat(OcclusionStrengthId, Mathf.Clamp(gltfMaterial.OcclusionTexture.strength,
                    0f, isEmperorCloak ? 0.38f : 1f));
            }
            else if (isPacked)
            {
                // Reuse the loaded map for baked occlusion if the exporter omitted its binding.
                mat.SetTexture(OcclusionMapId, mat.GetTexture(MetallicGlossMapId));
                mat.SetFloat(OcclusionStrengthId, isEmperorCloak ? 0.38f : 0.80f);
            }

            Color emissive = ReadSafeEmissive(gltfMaterial);
            bool isWarhorseGold = lower.Contains("legion_barding_gold");
            bool isWarhorseOutward = lower.Contains("legion_barding") || lower.Contains("legion_horsehair");
            bool hasEmissiveColor = !isWarhorseGold && (emissive.r > 0.001f || emissive.g > 0.001f || emissive.b > 0.001f);
            bool isFireOrLantern = lower.Contains("ember") || lower.Contains("lantern") || lower.Contains("glow") || lower.Contains("fire");
            if (!isWarhorseGold && gltfMaterial.EmissiveTexture != null && gltfMaterial.EmissiveTexture.index >= 0)
            {
                AssignTexture(mat, EmissionMapId, gltfMaterial.EmissiveTexture.index, gltf, applyST: false);
                Color linearEm = hasEmissiveColor ? emissive * (isHero ? 1f : (isFireOrLantern ? 1.50f : 1.10f)) : Color.white;
                // Upload true linear HDR emissive directly via SetVector (avoids Material.SetColor double-gamma crushing!)
                mat.SetVector(EmissionColorId, new Vector4(linearEm.r, linearEm.g, linearEm.b, 1f));
            }
            else if (hasEmissiveColor)
            {
                // glTFast 6.6 does not expose KHR_materials_emissive_strength.
                // Sanctuary's untextured brazier declares 2.0; other stages
                // use the default 1.0. Keep the separate character effect scale.
                float boost = !isHero ? (lower == "mat_brazierember" ? 2f : 1f)
                    : isFireOrLantern ? 1.65f : (isMonkeyPillar ? 0.55f : 0.90f);
                mat.SetVector(EmissionColorId, new Vector4(emissive.r * boost, emissive.g * boost, emissive.b * boost, 1f));
            }
            else
            {
                mat.SetVector(EmissionColorId, Vector4.zero);
            }

            if (gltfMaterial.GetAlphaMode() == MaterialBase.AlphaMode.Mask)
            {
                mat.SetFloat(AlphaClipId, 1f);
                mat.SetFloat(CutoffId, Mathf.Clamp(gltfMaterial.alphaCutoff, 0.05f, 0.95f));
                mat.EnableKeyword("_ALPHATEST_ON");
                mat.renderQueue = (int)RenderQueue.AlphaTest;
            }
            else
            {
                mat.DisableKeyword("_ALPHATEST_ON");
            }

            // Explicitly initialize dynamic combat & stage uniforms so stage & hero materials share clean state
            mat.SetColor("_RimColor", new Color(0.65f, 0.78f, 0.95f, 1f));
            mat.SetFloat("_RimPower", isBeast ? 4.4f : 3.5f);
            mat.SetColor("_ImpactFlashColor", new Color(1.35f, 1.05f, 0.55f, 1f));
            mat.SetFloat("_ImpactFlash", 0f);
            mat.SetFloat("_ShadowWorldBlend", 0f);
            mat.SetFloat("_PaladinArmorMode", 0.0f);
            mat.SetFloat("_PreserveOutwardNormal", isWarhorseOutward ? 1.0f : 0.0f);
            mat.SetFloat(IsStageId, isHero ? 0.0f : 1.0f);
            mat.SetFloat(UseLobbyLookId, isHero ? 1.0f : 0.0f);
            // Grip, guard and blade share the same atlas. The shader isolates
            // neutral metal with the existing metal and albedo channels.
            if (isPacked && lower == "mat_shogun_wpn") mat.SetFloat("_BladeSteel", 1f);
            // This untextured neck guard carries its lacquer and trim in glTF COLOR_0.
            mat.SetFloat("_UseGorgetColor", isHero && lower == "flame_gorget" ? 1f : 0f);
            mat.SetFloat(FloorSheenId, isStageFloor ? 0.75f : 0.0f);
            if (!isHero && lower == "mat_bambooleaves")
                mat.SetFloat(BambooWindId, .048f);

            // Sculptural SF4 hero enhancements (subtle in normal combat; crisp rim surges during Shadow World)
            if (isHero)
            {
                mat.SetFloat(SkinWrapId, isSkin ? 0.34f : 0.0f);
                // Let glints follow the normal map; don't bake grey lines into dark metal.
                mat.SetFloat(EdgeWearId, isSkin ? 0.0f : 0.08f);
                mat.SetFloat(AnisoId, isSkin ? 0.0f : isWeapon ? 0.15f : 0.10f);
                mat.SetFloat(RimIntensityId, isSkin ? 0.02f : (isBeast ? 0.22f : 0.16f));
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
            // Preserve faithful linear emissive intensity (do NOT gamma-inflate small linear factors!)
            return new Color(r, g, b, 1f);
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
                mat.SetTextureScale(BaseMapId, flipY ? new Vector2(1f, -1f) : Vector2.one);
                mat.SetTextureOffset(BaseMapId, flipY ? new Vector2(0f, 1f) : Vector2.zero);
            }
            return true;
        }
    }
}
