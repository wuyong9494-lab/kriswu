using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Creates true Shadow Fight 4 cinema stage atmosphere inside Unity URP 14:
    /// 1. Stage-matched HDR Environment Reflection Cubemap (64x64 RGBAHalf) for forged steel & wet stone reflections.
    /// 2. Real per-pixel Stage Accent Point Lights inside braziers, lanterns, magma vents & ice lamps (with subtle flame flicker).
    /// 3. Diagonal Volumetric God Rays (sunbeams/moonbeams) & low drifting ground mist using `SF4_VolumetricBeam`.
    /// 4. Living GPU ambient particles (Sanctuary golden dust motes, Bamboo fireflies, Crimson rising embers, Frost snow flurries).
    /// 5. Dynamic Shadow-World Point Light illuminating fighters & wet flagstones during Shadow Form & Ultimates.
    /// </summary>
    public sealed class SF4StageAtmosphere : MonoBehaviour
    {
        private static readonly int GlobalWetFloorProp = Shader.PropertyToID("_SF4GlobalWetFloor");
        private static readonly int GlobalWeatherTintProp = Shader.PropertyToID("_SF4GlobalWeatherTint");

        private Cubemap activeCubemap;
        private StageThemeId? cachedCubemapTheme;
        private StageThemeId? cachedParticlesTheme;
        private ParticleSystem ambientParticles;
        private ParticleSystem weatherRainParticles;
        private Material weatherRainMat;
        private ArenaWeatherAct appliedWeatherAct = ArenaWeatherAct.Act1_TwilightMist;
        private float appliedWetFloor;
        private float lastShaderWetFloor = -1f;
        private Vector4 lastShaderWeatherTint = new Vector4(-1f, -1f, -1f, -1f);
        private Color baseFogColor = new Color(0.24f, 0.19f, 0.15f, 1f);
        private float baseFogDensity = 0.008f;
        public ArenaWeatherAct AppliedWeatherAct => appliedWeatherAct;
        public float AppliedWetFloor => appliedWetFloor;
        public bool IsRainActive => weatherRainParticles != null && weatherRainParticles.emission.rateOverTime.constant > 1f;
        private Light shadowAccentLight;
        private bool prewarmShadowLightActive;
        private float impactLightTimer;
        private float impactLightDuration;
        private float impactLightPeakIntensity;
        private Vector3 impactLightPos;
        private Color impactLightColor = Color.white;
        // Plan C P1: 0-GC stage ambient micro-interaction (heavy hits & ultimates perturb leaves/embers/snow/fireflies)
        private float gustTimer;
        private float gustDuration;
        private float gustDirX = 1f;
        private float gustStrength;
        private float baseVelXMin = -0.28f;
        private float baseVelXMax = 0.22f;
        private float baseVelYMin = 0.06f;
        private float baseVelYMax = 0.36f;
        private float baseEmissionRate = 24f;
        private bool gustDirty;
        public float AmbientGustStrength => gustTimer > 0f && gustDuration > 0.001f
            ? (gustTimer / gustDuration) * gustStrength
            : 0f;
        private readonly List<Light> stageLocalLights = new();
        private readonly List<float> stageLightBaseIntensity = new();
        private readonly List<GameObject> volumetricObjects = new();
        private readonly List<Material> volumetricMats = new();
        private Material particleMat;
        private Texture2D softDotTex;
        private Mesh unitQuadMesh;

        public void ConfigureForStage(StageThemeId theme)
        {
            baseFogColor = RenderSettings.fogColor;
            baseFogDensity = RenderSettings.fogDensity;
            BuildAndBindReflectionCubemap(theme);
            RebuildStageLocalLights(theme);
            RebuildVolumetricGodRaysAndMist(theme);
            RebuildAmbientParticles(theme);
            EnsureWeatherRainParticles();
            ResetWeatherGlobals();
            EnsureShadowAccentLight();
            impactLightTimer = 0f;
            gustTimer = 0f;
            gustDirty = false;
            enabled = stageLocalLights.Count > 0;
        }

        public void ResetWeatherGlobals()
        {
            appliedWeatherAct = ArenaWeatherAct.Act1_TwilightMist;
            appliedWetFloor = 0f;
            lastShaderWetFloor = 0f;
            lastShaderWeatherTint = Vector4.zero;
            Shader.SetGlobalFloat(GlobalWetFloorProp, 0f);
            Shader.SetGlobalVector(GlobalWeatherTintProp, Vector4.zero);
            if (weatherRainParticles != null)
            {
                var em = weatherRainParticles.emission;
                em.rateOverTime = 0f;
                weatherRainParticles.Clear(true);
            }
        }

        public void ApplyDynamicWeather(ArenaWeatherAct act, float wetFloorSpecular, Color skyTint, float thunderFlash, float dt)
        {
            appliedWeatherAct = act;
            float targetWet = act == ArenaWeatherAct.Act1_TwilightMist ? 0f : Mathf.Clamp01(wetFloorSpecular);
            float rate = dt > 0f ? (1f - Mathf.Exp(-3.5f * Mathf.Clamp(dt, 0.001f, 0.1f))) : 1f;
            appliedWetFloor = Mathf.Lerp(appliedWetFloor, targetWet, rate);
            if (Mathf.Abs(appliedWetFloor - targetWet) < 0.005f) appliedWetFloor = targetWet;

            float tintAlpha = act == ArenaWeatherAct.Act3_CrimsonRiftFracture ? 0.62f
                : (act == ArenaWeatherAct.Act2_MonsoonThunderRain ? 0.42f : 0f);
            Vector4 shaderTint = new Vector4(skyTint.r, skyTint.g, skyTint.b, tintAlpha);

            if (Mathf.Abs(appliedWetFloor - lastShaderWetFloor) > 0.004f)
            {
                lastShaderWetFloor = appliedWetFloor;
                Shader.SetGlobalFloat(GlobalWetFloorProp, appliedWetFloor);
            }
            if ((shaderTint - lastShaderWeatherTint).sqrMagnitude > 0.0002f)
            {
                lastShaderWeatherTint = shaderTint;
                Shader.SetGlobalVector(GlobalWeatherTintProp, shaderTint);
            }

            // Atmospheric fog mood shift across Acts 1 -> 2 -> 3
            Color targetFog = baseFogColor;
            float targetDensity = baseFogDensity;
            if (act == ArenaWeatherAct.Act2_MonsoonThunderRain)
            {
                targetFog = Color.Lerp(baseFogColor, new Color(0.11f, 0.18f, 0.28f, 1f), 0.52f);
                targetDensity = baseFogDensity * 1.32f;
            }
            else if (act == ArenaWeatherAct.Act3_CrimsonRiftFracture)
            {
                targetFog = Color.Lerp(baseFogColor, new Color(0.30f, 0.09f, 0.11f, 1f), 0.58f);
                targetDensity = baseFogDensity * 1.45f;
            }
            if (thunderFlash > 0.02f)
            {
                targetFog = Color.Lerp(targetFog, new Color(0.75f, 0.85f, 1.0f, 1f), Mathf.Clamp01(thunderFlash * 0.42f));
            }
            RenderSettings.fogColor = Color.Lerp(RenderSettings.fogColor, targetFog, rate);
            RenderSettings.fogDensity = Mathf.Lerp(RenderSettings.fogDensity, targetDensity, rate);

            if (weatherRainParticles != null)
            {
                var em = weatherRainParticles.emission;
                var main = weatherRainParticles.main;
                var vel = weatherRainParticles.velocityOverLifetime;
                if (act == ArenaWeatherAct.Act1_TwilightMist)
                {
                    if (em.rateOverTime.constant > 0.1f) em.rateOverTime = 0f;
                }
                else if (act == ArenaWeatherAct.Act2_MonsoonThunderRain)
                {
                    if (!weatherRainParticles.isPlaying) weatherRainParticles.Play(true);
                    em.rateOverTime = 115f;
                    main.startColor = new Color(0.74f, 0.86f, 1.0f, 0.46f);
                    vel.x = new ParticleSystem.MinMaxCurve(-4.2f, -3.0f);
                    vel.y = new ParticleSystem.MinMaxCurve(-15.5f, -12.5f);
                }
                else
                {
                    if (!weatherRainParticles.isPlaying) weatherRainParticles.Play(true);
                    em.rateOverTime = 85f;
                    main.startColor = new Color(1.0f, 0.34f, 0.26f, 0.54f);
                    vel.x = new ParticleSystem.MinMaxCurve(-2.8f, -1.6f);
                    vel.y = new ParticleSystem.MinMaxCurve(-11.8f, -8.8f);
                }
            }
        }

        public void SetPrewarmShadowLight(bool active)
        {
            prewarmShadowLightActive = active;
            EnsureShadowAccentLight();
            if (shadowAccentLight == null) return;
            if (active)
            {
                // Forces URP to compile `_ADDITIONAL_LIGHTS` Metal PSO during blackout prewarm BEFORE Round 1 Frame 0!
                shadowAccentLight.transform.position = new Vector3(0f, 2.0f, -1.5f);
                shadowAccentLight.color = Color.white;
                shadowAccentLight.intensity = 0.001f;
                shadowAccentLight.enabled = true;
            }
            else
            {
                // Keep the light ENABLED at intensity 0: toggling it flips URP between the 0 / 1 additional-light paths
                // (different PSO + per-draw state) on every hit, which showed up as hit-frame hitches.
                shadowAccentLight.intensity = 0f;
                shadowAccentLight.enabled = true;
            }
        }

        public void SimulateParticlesForCapture(float seconds)
        {
            if (ambientParticles != null)
            {
                ambientParticles.Simulate(seconds, true, true);
            }
        }

        /// <summary>
        /// Fires a localized dynamic specular impact flash using the single URP Additional Point Light
        /// (0 extra lights / 0 extra draw calls!) so hits, parries, clashes & ultimates gleam across armor and stone!
        /// Also perturbs stage ambient particles (maple motes / crimson embers / frost snow / fireflies) on heavy strikes.
        /// </summary>
        public void TriggerImpactLight(Vector3 worldPos, Color hdrColor, float intensity = 6.5f, float durationSec = 0.14f)
        {
            if (intensity >= 5.0f && !prewarmShadowLightActive)
            {
                gustDuration = 0.34f;
                gustTimer = gustDuration;
                gustDirX = Mathf.Abs(worldPos.x) >= 0.05f ? Mathf.Sign(worldPos.x) : -gustDirX;
                gustStrength = Mathf.Clamp01((intensity - 4.0f) / 6.0f);
                ApplyAmbientGust(gustStrength);
            }
            if (shadowAccentLight == null || prewarmShadowLightActive) return;
            impactLightPos = new Vector3(worldPos.x, Mathf.Max(0.45f, worldPos.y), -0.95f);
            float maxC = Mathf.Max(0.01f, Mathf.Max(hdrColor.r, Mathf.Max(hdrColor.g, hdrColor.b)));
            impactLightColor = new Color(
                Mathf.Clamp01(hdrColor.r / maxC),
                Mathf.Clamp01(hdrColor.g / maxC),
                Mathf.Clamp01(hdrColor.b / maxC),
                1f
            );
            impactLightPeakIntensity = Mathf.Clamp(intensity, 2.5f, 11.0f);
            impactLightDuration = Mathf.Max(0.06f, durationSec);
            impactLightTimer = impactLightDuration;
        }

        private void ApplyAmbientGust(float strength01)
        {
            if (ambientParticles == null) return;
            var vel = ambientParticles.velocityOverLifetime;
            var em = ambientParticles.emission;
            if (strength01 <= 0.001f)
            {
                vel.x = new ParticleSystem.MinMaxCurve(baseVelXMin, baseVelXMax);
                vel.y = new ParticleSystem.MinMaxCurve(baseVelYMin, baseVelYMax);
                em.rateOverTime = baseEmissionRate;
                gustDirty = false;
                return;
            }
            float lateral = gustDirX * (2.6f * strength01);
            float lift = (cachedParticlesTheme == StageThemeId.CrimsonCliff ? 2.4f : 1.15f) * strength01;
            vel.x = new ParticleSystem.MinMaxCurve(baseVelXMin + lateral * 0.55f, baseVelXMax + lateral);
            vel.y = new ParticleSystem.MinMaxCurve(baseVelYMin + lift * 0.45f, baseVelYMax + lift);
            em.rateOverTime = baseEmissionRate * (1f + 1.35f * strength01);
            gustDirty = true;
        }

        public void UpdateShadowLight(Vector3 focusPos, Color heroHdrColor, float shadowBlend, float dt = 1f / 60f)
        {
            float clampedDt = Mathf.Clamp(dt, 0f, 0.05f);
            if (gustTimer > 0f)
            {
                gustTimer = Mathf.Max(0f, gustTimer - clampedDt);
                float u = gustDuration > 0.001f ? gustTimer / gustDuration : 0f;
                ApplyAmbientGust(u * u * gustStrength);
            }
            else if (gustDirty)
            {
                ApplyAmbientGust(0f);
            }

            if (shadowAccentLight == null || prewarmShadowLightActive) return;
            if (impactLightTimer > 0f)
            {
                impactLightTimer = Mathf.Max(0f, impactLightTimer - clampedDt);
                float u = impactLightTimer / Mathf.Max(0.01f, impactLightDuration);
                float env = u * u;
                shadowAccentLight.transform.position = impactLightPos;
                shadowAccentLight.range = 6.2f;
                shadowAccentLight.color = impactLightColor;
                shadowAccentLight.intensity = impactLightPeakIntensity * env;
                if (!shadowAccentLight.enabled) shadowAccentLight.enabled = true;
                return;
            }
            shadowAccentLight.transform.position = new Vector3(focusPos.x, 2.0f, -1.5f);
            shadowAccentLight.range = 10f;
            Color norm = heroHdrColor;
            float maxC = Mathf.Max(0.01f, Mathf.Max(norm.r, Mathf.Max(norm.g, norm.b)));
            shadowAccentLight.color = new Color(norm.r / maxC, norm.g / maxC, norm.b / maxC, 1f);
            shadowAccentLight.intensity = shadowBlend * 8.2f;
            if (shadowBlend <= 0.02f) shadowAccentLight.intensity = 0f;
            if (!shadowAccentLight.enabled) shadowAccentLight.enabled = true;
        }

        public void SetParticlesPaused(bool paused)
        {
            if (ambientParticles != null)
            {
                if (paused) ambientParticles.Pause(true);
                else ambientParticles.Play(true);
            }
            if (weatherRainParticles != null)
            {
                if (paused) weatherRainParticles.Pause(true);
                else if (appliedWeatherAct != ArenaWeatherAct.Act1_TwilightMist) weatherRainParticles.Play(true);
            }
        }

        private void EnsureWeatherRainParticles()
        {
            if (weatherRainParticles != null) return;
            if (softDotTex == null) softDotTex = BuildSoftRadialDotTexture(64);
            if (weatherRainMat == null)
            {
                Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX")
                    ?? Shader.Find("BladeRift/URP/SF4_Unlit");
                if (sh != null)
                {
                    weatherRainMat = new Material(sh) { name = "SF4_WeatherRainParticleMat" };
                    if (weatherRainMat.HasProperty("_MainTex")) weatherRainMat.SetTexture("_MainTex", softDotTex);
                    if (weatherRainMat.HasProperty("_BaseMap")) weatherRainMat.SetTexture("_BaseMap", softDotTex);
                    if (weatherRainMat.HasProperty("_Grid")) weatherRainMat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
                    if (weatherRainMat.HasProperty("_Progress")) weatherRainMat.SetFloat("_Progress", 0f);
                    if (weatherRainMat.HasProperty("_Tint")) weatherRainMat.SetVector("_Tint", new Vector4(1.55f, 1.72f, 2.05f, 0.85f));
                    if (weatherRainMat.HasProperty("_SoftFade")) weatherRainMat.SetFloat("_SoftFade", 0.12f);
                    if (weatherRainMat.HasProperty("_SrcBlend")) weatherRainMat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
                    if (weatherRainMat.HasProperty("_DstBlend")) weatherRainMat.SetFloat("_DstBlend", (float)BlendMode.One);
                }
            }
            if (weatherRainMat == null) return;

            var go = new GameObject("SF4_WeatherMonsoonRain");
            go.transform.SetParent(transform, false);
            go.transform.position = new Vector3(0f, 6.2f, 0.8f);

            weatherRainParticles = go.AddComponent<ParticleSystem>();
            var main = weatherRainParticles.main;
            main.loop = true;
            main.prewarm = false;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.maxParticles = 160;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.45f, 0.72f);
            main.startSpeed = 0f;
            main.startSize = new ParticleSystem.MinMaxCurve(0.022f, 0.036f);
            main.startColor = new Color(0.74f, 0.86f, 1.0f, 0.46f);

            var emission = weatherRainParticles.emission;
            emission.rateOverTime = 0f;

            var shape = weatherRainParticles.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(13.5f, 0.6f, 4.4f);

            var vel = weatherRainParticles.velocityOverLifetime;
            vel.enabled = true;
            vel.x = new ParticleSystem.MinMaxCurve(-4.2f, -3.0f);
            vel.y = new ParticleSystem.MinMaxCurve(-15.5f, -12.5f);
            vel.z = new ParticleSystem.MinMaxCurve(-0.2f, 0.2f);

            var psr = go.GetComponent<ParticleSystemRenderer>();
            psr.renderMode = ParticleSystemRenderMode.Stretch;
            psr.lengthScale = 6.2f;
            psr.velocityScale = 0.028f;
            psr.sharedMaterial = weatherRainMat;
            psr.shadowCastingMode = ShadowCastingMode.Off;
            psr.receiveShadows = false;
        }

        private void Update()
        {
            if (SF4CombatEngine.IsGloballyPaused || stageLocalLights.Count == 0) return;
            float t = Time.time;
            for (int i = 0; i < stageLocalLights.Count; i++)
            {
                Light l = stageLocalLights[i];
                if (l == null) continue;
                float flicker = 1f + Mathf.Sin(t * (5.2f + i * 1.9f) + i * 2.1f) * 0.08f
                                   + Mathf.Sin(t * (11.7f + i * 2.4f)) * 0.04f;
                l.intensity = stageLightBaseIntensity[i] * flicker;
            }
        }

        private static void SafeDestroy(Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Destroy(obj);
            else DestroyImmediate(obj);
        }

        private void OnDestroy()
        {
            ResetWeatherGlobals();
            ClearStageExtras();
            if (RenderSettings.customReflectionTexture == activeCubemap)
            {
                RenderSettings.customReflectionTexture = null;
            }
            SafeDestroy(activeCubemap);
            SafeDestroy(particleMat);
            SafeDestroy(weatherRainMat);
            SafeDestroy(softDotTex);
            SafeDestroy(unitQuadMesh);
        }

        private void ClearStageExtras()
        {
            foreach (var l in stageLocalLights) if (l != null) SafeDestroy(l.gameObject);
            stageLocalLights.Clear();
            stageLightBaseIntensity.Clear();
            foreach (var g in volumetricObjects) SafeDestroy(g);
            volumetricObjects.Clear();
            foreach (var m in volumetricMats) SafeDestroy(m);
            volumetricMats.Clear();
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
            shadowAccentLight.enabled = true;
        }

        private void RebuildStageLocalLights(StageThemeId theme)
        {
            foreach (var l in stageLocalLights) if (l != null) SafeDestroy(l.gameObject);
            stageLocalLights.Clear();
            stageLightBaseIntensity.Clear();
            // Mobile 60fps Metal optimization: stage braziers/lanterns shine via emissive materials +
            // stage-matched HDR Reflection Cubemap IBL without costing 2 extra per-pixel URP point lights!
            _ = theme;
        }

        private void RebuildVolumetricGodRaysAndMist(StageThemeId theme)
        {
            foreach (var g in volumetricObjects) SafeDestroy(g);
            volumetricObjects.Clear();
            foreach (var m in volumetricMats) SafeDestroy(m);
            volumetricMats.Clear();

            Shader beamShader = Shader.Find("BladeRift/URP/SF4_VolumetricBeam");
            if (beamShader == null) return;
            if (unitQuadMesh == null) unitQuadMesh = BuildUnitQuad();
            Texture2D shaftTex = Resources.Load<Texture2D>("VFX/Textures/T_VFX_GodRayShaft");

            Color rayCol, mistCol;
            float rayTiltZ = -26f;
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    rayCol = new Color(0.55f, 0.88f, 1.25f, 0.14f);
                    mistCol = new Color(0.32f, 0.58f, 0.72f, 0.11f);
                    rayTiltZ = 24f; // Matches moonlit upper-right sky highlight
                    break;
                case StageThemeId.CrimsonCliff:
                    rayCol = new Color(1.45f, 0.58f, 0.20f, 0.14f);
                    mistCol = new Color(0.90f, 0.28f, 0.11f, 0.10f);
                    rayTiltZ = -26f;
                    break;
                case StageThemeId.FrostBridge:
                    rayCol = new Color(0.95f, 1.15f, 1.40f, 0.12f);
                    mistCol = new Color(0.68f, 0.84f, 0.98f, 0.11f);
                    rayTiltZ = 22f;
                    break;
                default: // Sanctuary golden hour sun shafts + temple dust haze
                    rayCol = new Color(1.48f, 1.12f, 0.62f, 0.15f);
                    mistCol = new Color(0.92f, 0.72f, 0.48f, 0.10f);
                    rayTiltZ = -26f;
                    break;
            }

            // Mobile-trimmed low-overdraw volumetric atmosphere: 2 crisp diagonal God Ray shafts + 1 clear-depth horizon mist ribbon (Z=2.35 clears Torii/vines/banners!)
            SpawnVolumetricQuad(beamShader, shaftTex, "SF4_GodRay_Left",   new Vector3(-2.1f, 2.8f, 4.8f), Quaternion.Euler(0f, 6f, rayTiltZ),  new Vector3(2.5f, 6.8f, 1f), rayCol, 2.2f, new Vector4(0.04f, -0.08f, 0f, 0f));
            SpawnVolumetricQuad(beamShader, shaftTex, "SF4_GodRay_Right",  new Vector3( 1.9f, 2.8f, 5.4f), Quaternion.Euler(0f, -6f, rayTiltZ - 1f), new Vector3(2.8f, 7.0f, 1f), rayCol * new Color(1f, 1f, 1f, 0.90f), 2.4f, new Vector4(0.04f, -0.07f, 0f, 0f));
            SpawnVolumetricQuad(beamShader, shaftTex, "SF4_GroundMist_Near", new Vector3(0f, 0.82f, 2.35f), Quaternion.identity, new Vector3(13.5f, 1.75f, 1f), mistCol, 2.8f, new Vector4(0.06f, 0.01f, 0f, 0f));
        }

        private void SpawnVolumetricQuad(Shader shader, Texture2D shaftTex, string name, Vector3 pos, Quaternion rot, Vector3 scale, Color color, float noiseScale, Vector4 scroll)
        {
            var go = new GameObject(name);
            go.transform.SetParent(transform, false);
            go.transform.SetPositionAndRotation(pos, rot);
            go.transform.localScale = scale;

            var mf = go.AddComponent<MeshFilter>();
            mf.sharedMesh = unitQuadMesh;
            var mr = go.AddComponent<MeshRenderer>();
            var mat = new Material(shader) { name = name + "_Mat" };
            mat.renderQueue = 3002;
            if (shaftTex != null && mat.HasProperty("_MainTex")) mat.SetTexture("_MainTex", shaftTex);
            mat.SetVector("_BeamColor", new Vector4(color.r, color.g, color.b, color.a));
            mat.SetFloat("_NoiseScale", noiseScale);
            mat.SetVector("_ScrollSpeed", scroll);
            mat.SetFloat("_SoftFade", 0.90f);
            mat.SetFloat("_EdgeSoftness", 0.30f);
            mr.sharedMaterial = mat;
            mr.shadowCastingMode = ShadowCastingMode.Off;
            mr.receiveShadows = false;

            volumetricObjects.Add(go);
            volumetricMats.Add(mat);
        }

        private void BuildAndBindReflectionCubemap(StageThemeId theme)
        {
            if (activeCubemap != null && cachedCubemapTheme == theme)
            {
                RenderSettings.defaultReflectionMode = DefaultReflectionMode.Custom;
                RenderSettings.customReflectionTexture = activeCubemap;
                RenderSettings.reflectionIntensity = 1.15f;
                return;
            }
            SafeDestroy(activeCubemap);
            cachedCubemapTheme = theme;

            Color zenith, horizon, ground, sunCol;
            Vector3 sunDir;
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    zenith = new Color(0.06f, 0.12f, 0.24f);
                    horizon = new Color(0.22f, 0.38f, 0.50f);
                    ground = new Color(0.05f, 0.08f, 0.10f);
                    sunCol = new Color(1.85f, 2.20f, 2.65f);
                    sunDir = new Vector3(0.45f, 0.58f, 0.68f).normalized;
                    break;
                case StageThemeId.CrimsonCliff:
                    zenith = new Color(0.16f, 0.05f, 0.04f);
                    horizon = new Color(0.76f, 0.28f, 0.12f);
                    ground = new Color(0.12f, 0.04f, 0.03f);
                    sunCol = new Color(3.20f, 1.40f, 0.48f);
                    sunDir = new Vector3(-0.42f, 0.48f, 0.76f).normalized;
                    break;
                case StageThemeId.FrostBridge:
                    zenith = new Color(0.14f, 0.26f, 0.44f);
                    horizon = new Color(0.58f, 0.74f, 0.90f);
                    ground = new Color(0.14f, 0.20f, 0.28f);
                    sunCol = new Color(2.10f, 2.35f, 2.70f);
                    sunDir = new Vector3(0.35f, 0.62f, 0.70f).normalized;
                    break;
                default: // Sanctuary
                    zenith = new Color(0.18f, 0.26f, 0.40f);
                    horizon = new Color(0.84f, 0.60f, 0.34f);
                    ground = new Color(0.12f, 0.10f, 0.09f);
                    sunCol = new Color(3.10f, 2.25f, 1.35f);
                    sunDir = new Vector3(-0.48f, 0.52f, 0.70f).normalized;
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
                            : Color.Lerp(horizon * 0.60f, ground, Mathf.Pow(-up, 0.55f));

                        float sunDot = Mathf.Max(0f, Vector3.Dot(dir, sunDir));
                        c += sunCol * (Mathf.Pow(sunDot, 46f) * 1.35f + Mathf.Pow(sunDot, 6f) * 0.24f);

                        Vector3 rimDir = new Vector3(-sunDir.x, 0.28f, -sunDir.z).normalized;
                        float rimDot = Mathf.Max(0f, Vector3.Dot(dir, rimDir));
                        c += new Color(0.32f, 0.48f, 0.70f) * Mathf.Pow(rimDot, 12f) * 0.42f;

                        c.a = 1f;
                        pixels[y * size + x] = c;
                    }
                }
                activeCubemap.SetPixels(pixels, face);
            }
            activeCubemap.Apply(true, true);

            RenderSettings.defaultReflectionMode = DefaultReflectionMode.Custom;
            RenderSettings.customReflectionTexture = activeCubemap;
            RenderSettings.reflectionIntensity = 1.15f;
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
            if (ambientParticles != null && cachedParticlesTheme == theme)
            {
                if (!ambientParticles.isPlaying) ambientParticles.Play(true);
                return;
            }
            cachedParticlesTheme = theme;
            if (ambientParticles != null)
            {
                SafeDestroy(ambientParticles.gameObject);
                ambientParticles = null;
            }

            if (softDotTex == null) softDotTex = BuildSoftRadialDotTexture(64);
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
                if (particleMat.HasProperty("_Tint")) particleMat.SetVector("_Tint", new Vector4(1.75f, 1.75f, 1.75f, 1f));
                if (particleMat.HasProperty("_SoftFade")) particleMat.SetFloat("_SoftFade", 0.25f);
                if (particleMat.HasProperty("_SrcBlend")) particleMat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
                if (particleMat.HasProperty("_DstBlend")) particleMat.SetFloat("_DstBlend", (float)BlendMode.One);
            }

            var go = new GameObject($"SF4_AmbientParticles_{theme}");
            go.transform.SetParent(transform, false);
            go.transform.position = new Vector3(0f, 1.9f, 1.2f);

            ambientParticles = go.AddComponent<ParticleSystem>();
            var main = ambientParticles.main;
            main.loop = true;
            main.prewarm = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.maxParticles = 128;

            var emission = ambientParticles.emission;
            var shape = ambientParticles.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(10.5f, 3.8f, 4.8f);

            var vel = ambientParticles.velocityOverLifetime;
            vel.enabled = true;

            Color hdrMatTint = new Color(2.0f, 1.9f, 1.7f, 1f);
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    main.startLifetime = new ParticleSystem.MinMaxCurve(3.8f, 6.5f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.08f, 0.28f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.045f, 0.095f);
                    main.startColor = new Color(0.45f, 0.96f, 0.82f, 0.90f);
                    hdrMatTint = new Color(2.1f, 2.3f, 2.1f, 1f);
                    emission.rateOverTime = 22f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.24f, 0.24f);
                    vel.y = new ParticleSystem.MinMaxCurve(0.06f, 0.28f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.12f, 0.12f);
                    baseVelXMin = -0.24f; baseVelXMax = 0.24f; baseVelYMin = 0.06f; baseVelYMax = 0.28f; baseEmissionRate = 22f;
                    break;
                case StageThemeId.CrimsonCliff:
                    go.transform.position = new Vector3(0f, 0.55f, 1.4f);
                    main.startLifetime = new ParticleSystem.MinMaxCurve(2.0f, 4.0f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.28f, 0.72f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.04f, 0.09f);
                    main.startColor = new Color(1.00f, 0.36f, 0.06f, 0.95f);
                    hdrMatTint = new Color(3.2f, 2.1f, 1.4f, 1f);
                    emission.rateOverTime = 34f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.45f, 0.65f);
                    vel.y = new ParticleSystem.MinMaxCurve(0.70f, 1.55f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.15f, 0.15f);
                    baseVelXMin = -0.45f; baseVelXMax = 0.65f; baseVelYMin = 0.70f; baseVelYMax = 1.55f; baseEmissionRate = 34f;
                    break;
                case StageThemeId.FrostBridge:
                    go.transform.position = new Vector3(0f, 3.6f, 1.2f);
                    main.startLifetime = new ParticleSystem.MinMaxCurve(3.2f, 5.5f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.18f, 0.42f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.045f, 0.09f);
                    main.startColor = new Color(0.86f, 0.94f, 1.00f, 0.85f);
                    hdrMatTint = new Color(1.65f, 1.75f, 1.95f, 1f);
                    emission.rateOverTime = 38f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.95f, -0.35f);
                    vel.y = new ParticleSystem.MinMaxCurve(-1.20f, -0.55f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.15f, 0.15f);
                    baseVelXMin = -0.95f; baseVelXMax = -0.35f; baseVelYMin = -1.20f; baseVelYMax = -0.55f; baseEmissionRate = 38f;
                    break;
                default: // Sanctuary: sunlit golden dust motes + rising temple embers
                    main.startLifetime = new ParticleSystem.MinMaxCurve(3.6f, 6.2f);
                    main.startSpeed = new ParticleSystem.MinMaxCurve(0.08f, 0.28f);
                    main.startSize = new ParticleSystem.MinMaxCurve(0.036f, 0.078f);
                    main.startColor = new Color(1.00f, 0.66f, 0.28f, 0.80f);
                    hdrMatTint = new Color(2.6f, 1.85f, 1.15f, 1f);
                    emission.rateOverTime = 24f;
                    vel.x = new ParticleSystem.MinMaxCurve(-0.28f, 0.22f);
                    vel.y = new ParticleSystem.MinMaxCurve(0.06f, 0.36f);
                    vel.z = new ParticleSystem.MinMaxCurve(-0.10f, 0.10f);
                    baseVelXMin = -0.28f; baseVelXMax = 0.22f; baseVelYMin = 0.06f; baseVelYMax = 0.36f; baseEmissionRate = 24f;
                    break;
            }
            if (particleMat != null && particleMat.HasProperty("_Tint"))
            {
                particleMat.SetVector("_Tint", new Vector4(hdrMatTint.r, hdrMatTint.g, hdrMatTint.b, hdrMatTint.a));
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

        private static Mesh BuildUnitQuad()
        {
            var m = new Mesh { name = "SF4_VolumetricQuad" };
            m.vertices = new[]
            {
                new Vector3(-0.5f, -0.5f, 0f),
                new Vector3( 0.5f, -0.5f, 0f),
                new Vector3( 0.5f,  0.5f, 0f),
                new Vector3(-0.5f,  0.5f, 0f)
            };
            m.normals = new[] { -Vector3.forward, -Vector3.forward, -Vector3.forward, -Vector3.forward };
            m.uv = new[] { Vector2.zero, Vector2.right, Vector2.one, Vector2.up };
            m.triangles = new[] { 0, 2, 1, 0, 3, 2 };
            return m;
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
