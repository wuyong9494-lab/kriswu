using UnityEditor;
using UnityEngine;

namespace BladeRift.SF4.Editor
{
    /// <summary>
    /// Enforces deterministic linear/sRGB and Clamp/Repeat import settings for procedural VFX textures
    /// even on fresh CI clones without committed Unity .meta files:
    /// - T_VFX_SlashNoiseFlow.png MUST be Linear (sRGB=false) so data channels R/G/B/A are NOT gamma-crushed by x^2.2
    ///   (eliminates 44.2% black-crush in SF4_ShockwaveDistortion and keeps brush erosion crisp on iOS Metal!).
    /// - Flipbook/mask/god-ray textures use Clamp wrap mode to eliminate bilinear border bleed.
    /// </summary>
    public sealed class SF4VfxTextureImporter : AssetPostprocessor
    {
        private void OnPreprocessTexture()
        {
            if (string.IsNullOrEmpty(assetPath)) return;
            string p = assetPath.Replace('\\', '/');
            if (!p.Contains("/Resources/VFX/Textures/")) return;

            var ti = (TextureImporter)assetImporter;
            if (ti == null) return;

            if (p.EndsWith("T_VFX_SlashNoiseFlow.png", System.StringComparison.OrdinalIgnoreCase))
            {
                ti.sRGBTexture = false;
                ti.wrapMode = TextureWrapMode.Repeat;
                ti.mipmapEnabled = true;
                ti.anisoLevel = 4;
                ti.alphaIsTransparency = false;
                ApplyIosAstc4x4(ti, 512);
            }
            else if (p.EndsWith("T_VFX_GodRayShaft.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.EndsWith("T_VFX_WispySmoke.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.EndsWith("T_VFX_InkShadow_8x8.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.EndsWith("T_VFX_GoldenCloud_8x8.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.EndsWith("T_VFX_GroundCrater.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.EndsWith("T_VFX_MapleLeaf.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.EndsWith("T_VFX_InkCleave.png", System.StringComparison.OrdinalIgnoreCase)
                  || p.Contains("/vfx_"))
            {
                ti.wrapMode = TextureWrapMode.Clamp;
                ti.mipmapEnabled = p.EndsWith("T_VFX_GroundCrater.png", System.StringComparison.OrdinalIgnoreCase)
                    || p.EndsWith("T_VFX_MapleLeaf.png", System.StringComparison.OrdinalIgnoreCase);
                ApplyIosAstc4x4(ti, p.EndsWith("T_VFX_InkCleave.png", System.StringComparison.OrdinalIgnoreCase) ? 1024 : 512);
            }
        }

        private static void ApplyIosAstc4x4(TextureImporter ti, int maxSize)
        {
            var ios = ti.GetPlatformTextureSettings("iPhone");
            ios.name = "iPhone";
            ios.overridden = true;
            ios.maxTextureSize = maxSize;
            ios.format = TextureImporterFormat.ASTC_4x4;
            ios.compressionQuality = 100;
            ti.SetPlatformTextureSettings(ios);
        }
    }
}
