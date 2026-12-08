using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

namespace BladeRift.SF4
{
    /// <summary>
    /// Shadow Fight 4-parity Hit-Feel, Camera & URP Post-Processing Director:
    /// - True 0.42s Time-Freeze Super-Flash + 0.22x Fluid Slow-Mo + 3-Phase Low-Angle 3/4 Orbit Camera
    /// - 3.40s Dual-Spotlight Round-1 Entrance Camera (P1 -> Whip-Pan P2 -> Pullback)
    /// - Live URP Global Volume modulation (HDR Bloom surge, ACES Tonemapping, Chromatic Aberration, Vignette, Shadow-World Desaturation)
    /// - Directional Hit Shake, Dutch Roll Kick & FOV Impact Punch
    /// </summary>
    public sealed class SF4HitFeelDirector : MonoBehaviour
    {
        public Camera MainCamera { get; private set; }
        public bool IsTimeFrozen => ultimateFreezeRemaining > 0f;
        public float SimulationTimeScale { get; private set; } = 1f;
        public string ActiveBanner { get; private set; } = "";

        private Volume postVolume;
        private Bloom bloom;
        private ChromaticAberration chroma;
        private Vignette vignette;
        private ColorAdjustments colorAdjust;
        private Tonemapping tonemapping;
        private DepthOfField depthOfField;
        private SplitToning splitToning;

        private static readonly int GlobalShadowWorldProp = Shader.PropertyToID("_SF4GlobalShadowWorld");

        private float shadowWorldBlend;
        private float impactPulse;
        private float chromaPulse;
        private float shakeAmp;
        private Vector2 shakeDir;
        private float rollKick;
        private float fovPunch;

        private float ultimateFreezeRemaining;
        private bool ultimateOrbitActive;
        private float ultimateOrbitElapsed;
        private float ultimateOrbitDuration = 1.68f;
        private int ultimateCasterIdx;
        private float ultimateDir = 1f;
        private float slowMoRemaining;
        private float slowMoScale = 0.22f;

        private bool introActive;
        private float introElapsed;
        private const float IntroDuration = 3.40f;

        private float smoothedCamZ = 5.25f;
        private Vector3 smoothedFocus = new Vector3(0f, 1.02f, 0f);
        private const float BaseFov = 34.8f;

        public void Initialize(Camera cam)
        {
            MainCamera = cam;
            MainCamera.fieldOfView = BaseFov;
            MainCamera.allowHDR = true;
            MainCamera.allowMSAA = true;

            var camData = MainCamera.GetUniversalAdditionalCameraData();
            camData.renderPostProcessing = true;
            camData.antialiasing = AntialiasingMode.FastApproximateAntialiasing;

            Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);

            var volGo = new GameObject("SF4_URP_GlobalVolume");
            volGo.transform.SetParent(transform, false);
            postVolume = volGo.AddComponent<Volume>();
            postVolume.isGlobal = true;
            postVolume.priority = 10f;

            var profile = ScriptableObject.CreateInstance<VolumeProfile>();
            tonemapping = profile.Add<Tonemapping>(true);
            tonemapping.mode.Override(TonemappingMode.ACES);

            bloom = profile.Add<Bloom>(true);
            bloom.threshold.Override(1.04f);
            bloom.intensity.Override(0.52f);
            bloom.scatter.Override(0.68f);
            bloom.highQualityFiltering.Override(true);

            chroma = profile.Add<ChromaticAberration>(true);
            chroma.intensity.Override(0f);

            vignette = profile.Add<Vignette>(true);
            vignette.intensity.Override(0.24f);
            vignette.smoothness.Override(0.48f);

            // SF4 cinema lens depth separation: fighters at Z=0 stay 100% razor-sharp while distant ruins/bamboo soften cleanly!
            depthOfField = profile.Add<DepthOfField>(true);
            depthOfField.mode.Override(DepthOfFieldMode.Gaussian);
            depthOfField.gaussianStart.Override(6.8f);
            depthOfField.gaussianEnd.Override(17.5f);
            depthOfField.gaussianMaxRadius.Override(1.15f);
            depthOfField.highQualitySampling.Override(true);

            // Warm sunlit highlights + rich cool slate shadows (SF4 signature cinema color grading!)
            splitToning = profile.Add<SplitToning>(true);
            splitToning.shadows.Override(new Color(0.42f, 0.50f, 0.64f, 1f));
            splitToning.highlights.Override(new Color(0.66f, 0.58f, 0.46f, 1f));
            splitToning.balance.Override(-12f);

            colorAdjust = profile.Add<ColorAdjustments>(true);
            colorAdjust.postExposure.Override(0.02f);
            colorAdjust.contrast.Override(14f);
            colorAdjust.saturation.Override(8f);

            postVolume.sharedProfile = profile;
        }

        public void SetDepthOfFieldForCameraDistance(float camDistToFighters)
        {
            if (depthOfField == null) return;
            float d = Mathf.Clamp(camDistToFighters, 2.2f, 9.0f);
            depthOfField.gaussianStart.Override(d + 1.55f);
            depthOfField.gaussianEnd.Override(d + 11.8f);
        }

        public void StartRound1Intro()
        {
            introActive = true;
            introElapsed = 0f;
            ActiveBanner = "第 1 回合";
        }

        public void SkipIntro()
        {
            introActive = false;
            introElapsed = IntroDuration;
            ActiveBanner = "";
        }

        public bool IsIntroActive => introActive;
        public float IntroElapsed => introElapsed;

        public void TriggerImpact(Vector2 dir, bool heavy, bool isCritOrCounter)
        {
            shakeDir = dir.sqrMagnitude > 0.01f ? dir.normalized : Vector2.right;
            shakeAmp = Mathf.Max(shakeAmp, isCritOrCounter ? 0.16f : (heavy ? 0.11f : 0.055f));
            rollKick = (dir.x >= 0 ? 1f : -1f) * (isCritOrCounter ? 2.4f : (heavy ? 1.5f : 0.75f));
            fovPunch = Mathf.Max(fovPunch, isCritOrCounter ? 2.6f : (heavy ? 1.6f : 0.8f));
            impactPulse = Mathf.Max(impactPulse, isCritOrCounter ? 0.95f : (heavy ? 0.65f : 0.32f));
            chromaPulse = Mathf.Max(chromaPulse, isCritOrCounter ? 0.78f : (heavy ? 0.48f : 0.22f));
            if (isCritOrCounter)
            {
                slowMoScale = 0.36f;
                slowMoRemaining = Mathf.Max(slowMoRemaining, 0.14f);
            }
        }

        public void TriggerPhase2Ultimate(int casterIndex, float facing, HeroId hero)
        {
            ultimateFreezeRemaining = 0.42f;
            ultimateOrbitActive = true;
            ultimateOrbitElapsed = 0f;
            ultimateOrbitDuration = 1.68f;
            ultimateCasterIdx = casterIndex;
            ultimateDir = facing >= 0 ? 1f : -1f;
            slowMoScale = 0.22f;
            slowMoRemaining = 1.05f;
            impactPulse = 1.0f;
            chromaPulse = 0.95f;
            fovPunch = 3.2f;
            ActiveBanner = SF4HeroCatalog.UltimateBanner(hero);
        }

        public void Step(float unscaledDt, Vector3 p1Pos, float p1Facing, Vector3 p2Pos, float p2Facing, bool shadowWorldActive)
        {
            // 1. Update Round-1 3.40s Dual-Spotlight Intro timeline
            if (introActive)
            {
                introElapsed += unscaledDt;
                if (introElapsed >= 2.85f && introElapsed < IntroDuration)
                {
                    ActiveBanner = "交锋！";
                }
                else if (introElapsed >= IntroDuration)
                {
                    introActive = false;
                    ActiveBanner = "";
                }
            }

            // 2. Update SF4 3-Phase Ultimate Time-Freeze + Fluid 0.22x Slow-Motion
            if (ultimateFreezeRemaining > 0f)
            {
                ultimateFreezeRemaining = Mathf.Max(0f, ultimateFreezeRemaining - unscaledDt);
                SimulationTimeScale = 0f;
            }
            else if (slowMoRemaining > 0f)
            {
                slowMoRemaining = Mathf.Max(0f, slowMoRemaining - unscaledDt);
                SimulationTimeScale = Mathf.Lerp(SimulationTimeScale, slowMoScale, 1f - Mathf.Exp(-18f * unscaledDt));
            }
            else
            {
                SimulationTimeScale = Mathf.Lerp(SimulationTimeScale, 1f, 1f - Mathf.Exp(-12f * unscaledDt));
                if (Mathf.Abs(1f - SimulationTimeScale) < 0.02f) SimulationTimeScale = 1f;
            }

            if (ultimateOrbitActive)
            {
                ultimateOrbitElapsed += unscaledDt;
                if (ultimateOrbitElapsed >= 0.72f && !string.IsNullOrEmpty(ActiveBanner))
                {
                    ActiveBanner = "";
                }
                if (ultimateOrbitElapsed >= ultimateOrbitDuration)
                {
                    ultimateOrbitActive = false;
                }
            }

            // 3. Drive live URP Global Volume + Global Shadow-World Stage Plunge!
            float targetShadow = (shadowWorldActive || ultimateOrbitActive) ? 1f : 0f;
            shadowWorldBlend = Mathf.Lerp(shadowWorldBlend, targetShadow, 1f - Mathf.Exp(-9f * unscaledDt));
            Shader.SetGlobalFloat(GlobalShadowWorldProp, shadowWorldBlend);

            impactPulse = Mathf.MoveTowards(impactPulse, 0f, unscaledDt * 3.8f);
            chromaPulse = Mathf.MoveTowards(chromaPulse, 0f, unscaledDt * 4.2f);
            shakeAmp = Mathf.MoveTowards(shakeAmp, 0f, unscaledDt * 1.15f);
            rollKick = Mathf.Lerp(rollKick, 0f, 1f - Mathf.Exp(-14f * unscaledDt));
            fovPunch = Mathf.Lerp(fovPunch, 0f, 1f - Mathf.Exp(-12f * unscaledDt));

            if (bloom != null)
            {
                bloom.intensity.Override(0.52f + impactPulse * 0.78f + shadowWorldBlend * 0.42f);
                bloom.threshold.Override(Mathf.Lerp(1.04f, 0.76f, Mathf.Max(impactPulse, shadowWorldBlend * 0.65f)));
            }
            if (chroma != null) chroma.intensity.Override(Mathf.Clamp01(chromaPulse));
            if (vignette != null) vignette.intensity.Override(0.24f + shadowWorldBlend * 0.22f + impactPulse * 0.16f);
            if (colorAdjust != null)
            {
                colorAdjust.saturation.Override(Mathf.Lerp(8f, -38f, shadowWorldBlend));
                colorAdjust.contrast.Override(14f + shadowWorldBlend * 14f + impactPulse * 10f);
                colorAdjust.postExposure.Override(0.02f - shadowWorldBlend * 0.12f + impactPulse * 0.14f);
            }

            // 4. Camera Framing (Battle / Dual-Spotlight Intro / 3-Phase Ultimate Orbit)
            UpdateCamera(unscaledDt, p1Pos, p1Facing, p2Pos, p2Facing);
            SetDepthOfFieldForCameraDistance(Mathf.Abs(MainCamera.transform.position.z));
        }

        private void UpdateCamera(float dt, Vector3 p1, float f1, Vector3 p2, float f2)
        {
            if (MainCamera == null) return;

            float sep = Mathf.Abs(p1.x - p2.x);
            float maxAir = Mathf.Max(p1.y, p2.y);
            float targetZ = Mathf.Clamp(5.15f + Mathf.Max(0f, sep - 1.3f) * 0.34f + maxAir * 0.65f, 4.75f, 11.5f);
            smoothedCamZ = Mathf.Lerp(smoothedCamZ, targetZ, 1f - Mathf.Exp(-(targetZ > smoothedCamZ ? 12f : 6f) * dt));
            Vector3 battleLook = new Vector3((p1.x + p2.x) * 0.5f, 0.98f + maxAir * 0.45f, 0f);
            smoothedFocus = Vector3.Lerp(smoothedFocus, battleLook, 1f - Mathf.Exp(-11f * dt));
            Vector3 battlePos = new Vector3(smoothedFocus.x, 1.14f + (smoothedCamZ - 5.15f) * 0.07f + maxAir * 0.45f, -smoothedCamZ);

            Vector3 camPos = battlePos;
            Vector3 lookAt = smoothedFocus;
            float fov = BaseFov - fovPunch;

            if (ultimateOrbitActive)
            {
                Vector3 caster = ultimateCasterIdx == 0 ? p1 : p2;
                Vector3 victim = ultimateCasterIdx == 0 ? p2 : p1;
                float t = ultimateOrbitElapsed;
                if (t < 0.42f)
                {
                    float e = 1f - Mathf.Pow(1f - Mathf.Clamp01(t / 0.42f), 3f);
                    float ang = ultimateDir * 0.40f * e;
                    float rad = Mathf.Lerp(smoothedCamZ, 2.95f, e);
                    lookAt = Vector3.Lerp(battleLook, caster + Vector3.up * 1.12f, e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, caster.y + 0.92f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 4.4f * e;
                }
                else if (t < 1.25f)
                {
                    float u = Mathf.Clamp01((t - 0.42f) / 0.83f);
                    float e = u * u * (3f - 2f * u);
                    float ang = ultimateDir * Mathf.Lerp(0.40f, -0.22f, e);
                    float rad = Mathf.Lerp(2.95f, 3.68f, e);
                    lookAt = Vector3.Lerp(caster + Vector3.up * 1.08f, victim + Vector3.up * 1.02f, 0.35f + 0.30f * e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(0.92f, 1.06f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - Mathf.Lerp(4.4f, 3.0f, e);
                }
                else
                {
                    float u = Mathf.Clamp01((t - 1.25f) / Mathf.Max(0.1f, ultimateOrbitDuration - 1.25f));
                    float e = u * u * (3f - 2f * u);
                    float ang = -ultimateDir * 0.22f;
                    Vector3 endLook = Vector3.Lerp(caster + Vector3.up * 1.08f, victim + Vector3.up * 1.02f, 0.65f);
                    Vector3 fromPos = new Vector3(endLook.x + Mathf.Sin(ang) * 3.68f, 1.06f, -Mathf.Cos(ang) * 3.68f);
                    lookAt = Vector3.Lerp(endLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 3.0f * (1f - e);
                }
            }
            else if (introActive)
            {
                float t = introElapsed;
                if (t < 1.25f)
                {
                    float u = t / 1.25f;
                    float ang = f1 * (0.40f - 0.14f * u);
                    lookAt = p1 + Vector3.up * 1.05f;
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * 3.35f, 1.08f + p1.y * 0.28f, -Mathf.Cos(ang) * 3.35f);
                    fov = BaseFov - 2.6f;
                }
                else if (t < 2.50f)
                {
                    float localT = t - 1.25f;
                    float pan = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01(localT / 0.28f));
                    float u = localT / 1.25f;
                    Vector3 fromLook = p1 + Vector3.up * 1.05f;
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f1 * 0.26f) * 3.35f, 1.08f, -Mathf.Cos(f1 * 0.26f) * 3.35f);
                    float ang2 = f2 * (0.40f - 0.14f * u);
                    Vector3 toLook = p2 + Vector3.up * 1.05f;
                    Vector3 toPos = new Vector3(toLook.x + Mathf.Sin(ang2) * 3.35f, 1.08f + p2.y * 0.28f, -Mathf.Cos(ang2) * 3.35f);
                    lookAt = Vector3.Lerp(fromLook, toLook, pan);
                    camPos = Vector3.Lerp(fromPos, toPos, pan);
                    fov = BaseFov - 2.6f;
                }
                else
                {
                    float e = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01((t - 2.50f) / 0.88f));
                    Vector3 fromLook = p2 + Vector3.up * 1.05f;
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f2 * 0.26f) * 3.35f, 1.08f, -Mathf.Cos(f2 * 0.26f) * 3.35f);
                    lookAt = Vector3.Lerp(fromLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 2.6f * (1f - e);
                }
            }

            if (shakeAmp > 0.001f)
            {
                float jitter = Mathf.Sin(Time.unscaledTime * 115f) * shakeAmp;
                camPos.x += shakeDir.x * jitter;
                camPos.y += (shakeDir.y * 0.7f + 0.3f) * Mathf.Cos(Time.unscaledTime * 92f) * shakeAmp;
            }

            MainCamera.transform.position = camPos;
            MainCamera.transform.LookAt(lookAt, Vector3.up);
            if (Mathf.Abs(rollKick) > 0.01f)
            {
                MainCamera.transform.Rotate(0f, 0f, rollKick, Space.Self);
            }
            MainCamera.fieldOfView = Mathf.Clamp(fov, 26f, 44f);
        }
    }
}
