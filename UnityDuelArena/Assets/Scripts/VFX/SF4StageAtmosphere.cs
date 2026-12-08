using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Creates Shadow Fight 4-parity stage atmosphere inside Unity URP:
    /// 1. Procedurally synthesizes a stage-matched HDR Environment Reflection Cubemap (64x64 RGBAHalf)
    ///    so forged steel armor, katana blades, and gold trim catch rich specular IBL reflections.
    /// 2. Spawns zero-magenta living GPU stage particles (Sanctuary dust/embers, BambooShrine fireflies,
    ///    CrimsonCliff rising sparks, FrostBridge snow flurries).
    /// 3. Drives a dynamic Shadow-World Point Light illuminating fighters & courtyard flagstones during Ultimates.
    /// </summary>
    public sealed class SF4StageAtmosphere : MonoBehaviour
    {
        private Cubemap activeCubemap;
        private ParticleSystem ambientParticles;
        private Light shadowAccentLight;
        private Material particleMat;
        private Texture2D softDotTex;

        public void ConfigureForStage(StageThemeId theme)
        {
            BuildAndBindReflectionCubemap(theme);
            RebuildAmbientParticles(theme);
            EnsureShadowAccentLight();
        }

        public void UpdateShadowLight(Vector3 focusPos, Color heroHdrColor, float shadowBlend)
        {
            if (shadowAccentLight == null) return;
            shadowAccentLight.transform.position = new Vector3(focusPos.x, 2.2f, -1.6f);
            Color norm = heroHdrColor;
            float maxC = Mathf.Max(0.01f, Mathf.Max(norm.r, Mathf.Max(norm.g, norm.b)));
            shadowAccentLight.color = new Color(norm.r / maxC, norm.g / maxC, norm.b / maxC, 1f);
            shadowAccentLight.intensity = shadowBlend * 6.5f;
            shadowAccentLight.enabled = shadowBlend > 0.02f;
        }

        private static void SafeDestroy(Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Destroy(obj);
            else DestroyImmediate(obj);
        }

        private void OnDestroy()
        {
            SafeDestroy(activeCubemap);
            SafeDestroy(particleMat);
            SafeDestroy(softDotTex);
        }

        private void EnsureShadowAccentLight()
        {
            if (shadowAccentLight != null) return;
            var go = new GameObject("SF4_ShadowAccentLight");
            go.transform.SetParent(transform, false);
            shadowAccentLight = go.AddComponent<Light>();
            shadowAccentLight.type = LightType.Point;
            shadowAccentLight.range = 10f;
            shadowAccentLight.intensity = 0f;
            shadowAccentLight.shadows = LightShadows.None;
            shadowAccentLight.enabled = false;
        }

        private void BuildAndBindReflectionCubemap(StageThemeId theme)
        {
            SafeDestroy(activeCubemap);

            Color zenith, horizon, ground, sunCol;
            Vector3 sunDir;
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    zenith = new Color(0.08f, 0.14f, 0.24f);
                    horizon = new Color(0.24f, 0.36f, 0.46f);
                    ground = new Color(0.07f, 0.10f, 0.11f);
                    sunCol = new Color(1.65f, 1.95f, 2.30f);
                    sunDir = new Vector3(0.45f, 0.62f, 0.64f).normalized;
                    break;
                case StageThemeId.CrimsonCliff:
                    zenith = new Color(0.18f, 0.07f, 0.06f);
                    horizon = new Color(0.68f, 0.28f, 0.14f);
                    ground = new Color(0.14f, 0.06f, 0.04f);
                    sunCol = new Color(2.80f, 1.35f, 0.55f);
                    sunDir = new Vector3(-0.42f, 0.52f, 0.74f).normalized;
                    break;
                case StageThemeId.FrostBridge:
                    zenith = new Color(0.16f, 0.28f, 0.44f);
                    horizon = new Color(0.55f, 0.72f, 0.86f);
                    ground = new Color(0.18f, 0.24f, 0.30f);
                    sunCol = new Color(1.85f, 2.15f, 2.45f);
                    sunDir = new Vector3(0.35f, 0.66f, 0.66f).normalized;
                    break;
                default: // Sanctuary
                    zenith = new Color(0.22f, 0.30f, 0.42f);
                    horizon = new Color(0.76f, 0.58f, 0.38f);
                    ground = new Color(0.16f, 0.14f, 0.12f);
                    sunCol = new Color(2.60f, 2.10f, 1.45f);
                    sunDir = new Vector3(-0.48f, 0.58f, 0.65f).normalized;
                    break;
            }

            const int size = 64;
            activeCubemap = new Cubemap(size, TextureFormat.RGBAHalf, true)
            {
                name = $"SF4_EnvCube_{theme}",
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Trilinear
            };

            CubemapFace[] faces =
            {
                CubemapFace.PositiveX, CubemapFace.NegativeX,
                CubemapFace.PositiveY, CubemapFace.NegativeY,
                CubemapFace.PositiveZ, CubemapFace.NegativeZ
            };

            Color[] pixels = new Color[size * size];
            for (int f = 0; f < faces.Length; f++)
            {
                CubemapFace face = faces[f];
                for (int y = 0; y < size; y++)
                {
                    float v = ((y + 0.5f) / size) * 2f - 1f;
                    for (int x = 0; x < size; x++)
                    {
                        float u = ((x + 0.5f) / size) * 2f - 1f;
                        Vector3 dir = FaceUVToDir(face, u, -v).normalized;
                        float up = dir.y;
                        Color c = up >= 0f
                            ? Color.Lerp(horizon, zenith, Mathf.Pow(up, 0.65f))
                            : Color.Lerp(horizon * 0.65f, ground, Mathf.Pow(-up, 0.55f));

                        // Crisp forged-steel specular hotspot + opposing cool rim bounce
                        float sunDot = Mathf.Max(0f, Vector3.Dot(dir, sunDir));
                        c += sunCol * (Mathf.Pow(sunDot, 42f) * 1.15f + Mathf.Pow(sunDot, 6f) * 0.22f);

                        Vector3 rimDir = new Vector3(-sunDir.x, 0.28f, -sunDir.z).normalized;
                        float rimDot = Mathf.Max(0f, Vector3.Dot(dir, rimDir));
                        c += new Color(0.35f, 0.48f, 0.65f) * Mathf.Pow(rimDot, 12f) * 0.35f;

                        c.a = 1f;
                        pixels[y * size + x] = c;
                    }
                }
                activeCubemap.SetPixels(pixels, face);
            }
            activeCubemap.Apply(true, false);

            RenderSettings.defaultReflectionMode = DefaultReflectionMode.Custom;
            RenderSettings.customReflectionTexture = activeCubemap;
            RenderSettings.reflectionIntensity = 1.05f;
        }

        private static Vector3 FaceUVToDir(CubemapFace face, float u, float v) => face switch
        {
            CubemapFace.PositiveX => new Vector3(1f, v, -u),
            CubemapFace.NegativeX => new Vector3(-1f, v, u),
            CubemapFace.PositiveY => new Vector3(u, 1f, -v),
            CubemapFace.NegativeY => new Vector3(u, -1f, v),
            CubemapFace.PositiveZ => new Vector3(u, v, 1f),
            _ => new Vector3(-u, v, -1f)
        };

        private void RebuildAmbientParticles(StageThemeId theme)
        {
            if (ambientParticles != null)
            {
                SafeDestroy(ambientParticles.gameObject);
                ambientParticles = null;
            }

            if (softDotTex == null)
            {
                softDotTex = BuildSoftRadialDotTexture(64);
            }
            if (particleMat == null)
            {
                Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX")
                    ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                    ?? Shader.Find("Universal Render Pipeline/Unlit");
                particleMat = new Material(sh) { name = "SF4_StageAmbientParticleMat" };
                if (particleMat.HasProperty("_MainTex")) particleMat.SetTexture("_MainTex", softDotTex);
                if (particleMat.HasProperty("_BaseMap")) particleMat.SetTexture("_BaseMap", softDotTex);
                if (particleMat.HasProperty("_Grid")) particleMat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
                if (particleMat.HasProperty("_Progress")) particleMat.SetFloat("_Progress", 0f);
                if (particleMat.HasProperty("_Tint")) particleMat.SetColor("_Tint", Color.white);
                if (particleMat.HasProperty("_SoftFade")) particleMat.SetFloat("_SoftFade", 0.25f);
                if (particleMat.HasProperty("_SrcBlend")) particleMat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
                if (particleMat.HasProperty("_DstBlend")) particleMat.SetFloat("_DstBlend", (float)BlendMode.One);
            }

            var go = new GameObject($"SF4_AmbientParticles_{theme}");
            go.transform.SetParent(transform, false);
            go.transform.position = new Vector3(0f, 2.2f, 1.5f);

            ambientParticles = go.AddComponent<ParticleSystem>();
            var main = ambientParticles.main;
            main.loop = true;
            main.prewarm = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.maxParticles = 96;

            var emission = ambientParticles.emission;
            var shape = ambientParticles.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(11.5f, 4.2f, 5.5f);

            var vel = ambientParticles.velocityOverLifetime;
            vel.enabled = true;

            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    main.startLifetime = new ParticleSystem.MinMaxCurve(4.0f, 7.0f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.08f, 0.25f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.05f, 0.11f);
                    main.startColor = new Color(0.85f, 1.35f, 0.72f, 0.85f);
                    emission.rateOverTime = 14f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.22f, 0.22f);
                    vel.y = new ParticleSystem.MinMaxCurve(0.05f, 0.24f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.12f, 0.12f);
                    break;
                case StageThemeId.CrimsonCliff:
                    go.transform.position = new Vector3(0f, 0.5f, 1.6f);
                    main.startLifetime = new ParticleSystem.MinMaxCurve(2.2f, 4.4f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.25f, 0.65f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.04f, 0.09f);
                    main.startColor = new Color(1.95f, 0.72f, 0.18f, 0.92f);
                    emission.rateOverTime = 24f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.45f, 0.65f);
                    vel.y = new ParticleSystem.MinMaxCurve(0.65f, 1.45f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.15f, 0.15f);
                    break;
                case StageThemeId.FrostBridge:
                    go.transform.position = new Vector3(0f, 3.8f, 1.4f);
                    main.startLifetime = new ParticleSystem.MinMaxCurve(3.5f, 6.0f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.15f, 0.35f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.04f, 0.08f);
                    main.startColor = new Color(0.86f, 0.94f, 1.0f, 0.72f);
                    emission.rateOverTime = 28f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.85f, -0.35f);
                    vel.y = new ParticleSystem.MinMaxCurve(-1.15f, -0.55f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.15f, 0.15f);
                    break;
                default: // Sanctuary: sunlit dust motes + warm temple embers
                    main.startLifetime = new ParticleSystem.MinMaxCurve(3.8f, 6.8f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.08f, 0.25f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.045f, 0.095f);
                    main.startColor = new Color(1.45f, 1.05f, 0.52f, 0.75f);
                    emission.rateOverTime = 16f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.28f, 0.20f);
                    vel.y = new ParticleSystem.MinMaxCurve(-0.12f, 0.32f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.10f, 0.10f);
                    break;
            }

            var colOverLife = ambientParticles.colorOverLifetime;
            colOverLife.enabled = true;
            var grad = new Gradient();
            grad.SetKeys(
                new[] { new GradientColorKey(Color.white, 0f), new GradientColorKey(Color.white, 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(1f, 0.18f), new GradientAlphaKey(1f, 0.75f), new GradientAlphaKey(0f, 1f) }
            );
            colOverLife.color = new ParticleSystem.MinMaxGradient(grad);

            var psr = go.GetComponent<ParticleSystemRenderer>();
            psr.sharedMaterial = particleMat;
            psr.shadowCastingMode = ShadowCastingMode.Off;
            psr.receiveShadows = false;
        }

        private static Texture2D BuildSoftRadialDotTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float dy = (y + 0.5f) / size * 2f - 1f;
                for (int x = 0; x < size; x++)
                {
                    float dx = (x + 0.5f) / size * 2f - 1f;
                    float r = Mathf.Sqrt(dx * dx + dy * dy);
                    float a = Mathf.Clamp01(1f - r);
                    a = a * a * (3f - 2f * a);
                    cols[y * size + x] = new Color(1f, 1f, 1f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }
    }
}
