using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

namespace BladeRift.SF4
{
    /// <summary>
    /// Shadow Fight 4-parity Hit-Feel, Camera & URP Post-Processing Director:
    /// - 5.20s Dual-Spotlight Round-1 Entrance (P1 [0..2.15s] -> Whip-Pan P2 [2.15..4.30s] -> Pullback [4.30..5.20s])
    ///   with dramatic 0.40x–0.42x Entrance Slow-Motion beats & 4-frame Metal PSO Prewarm Hold Gate!
    /// - True 0.42s Time-Freeze Super-Flash + 0.22x Fluid Slow-Mo + 3-Phase Low-Angle 3/4 Orbit Camera for Phase-2 Ultimates!
    /// - Live URP Global Volume modulation (ACES Tonemapping, HDR Bloom, Chromatic Aberration, Vignette, Gaussian DoF, Split Toning)
    /// - Directional Hit Shake, Dutch Roll Kick & FOV Impact Punch.
    /// </summary>
    public sealed class SF4HitFeelDirector : MonoBehaviour
    {
        public Camera MainCamera { get; private set; }
        public bool IsTimeFrozen => ultimateFreezeRemaining > 0f;
        public float SimulationTimeScale { get; private set; } = 1f;
        public float IntroTimeScale { get; private set; } = 1f;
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

        private bool koCinematicActive;
        private float koCinematicElapsed;
        private float koCinematicDuration = 0.92f;
        private int koWinnerIdx;
        private int koLoserIdx = 1;
        public bool IsKoSlowMoActive => koCinematicActive;

        private float introSlowMoRemaining;
        private float introSlowMoTarget = 0.40f;

        private bool introActive;
        private float introElapsed;
        private int introRoundNumber = 1;
        public const float Round1IntroDuration = 5.20f;
        public const float Round2IntroDuration = 1.15f;
        public const float Round1GongTime = 4.65f;
        private float activeIntroDuration = Round1IntroDuration;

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

            // SF4 cinema lens depth separation: Z=0 fighters razor-sharp, background softened cleanly (fast mobile Gaussian DoF!)
            depthOfField = profile.Add<DepthOfField>(true);
            depthOfField.mode.Override(DepthOfFieldMode.Gaussian);
            depthOfField.gaussianStart.Override(6.8f);
            depthOfField.gaussianEnd.Override(17.5f);
            depthOfField.gaussianMaxRadius.Override(1.10f);
            depthOfField.highQualitySampling.Override(false);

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

        public void StartRoundIntro(int roundNum)
        {
            koCinematicActive = false;
            koCinematicElapsed = 0f;
            introRoundNumber = Mathf.Max(1, roundNum);
            introActive = true;
            introElapsed = 0f;
            introSlowMoRemaining = 0f;
            IntroTimeScale = 1f;
            activeIntroDuration = introRoundNumber == 1 ? Round1IntroDuration : Round2IntroDuration;
            ActiveBanner = $"第 {introRoundNumber} 回合";
        }

        public void StartRound1Intro() => StartRoundIntro(1);

        public void SkipIntro()
        {
            introActive = false;
            introElapsed = activeIntroDuration;
            introSlowMoRemaining = 0f;
            IntroTimeScale = 1f;
            ActiveBanner = "";
        }

        public void TriggerIntroSlowMo(float targetScale, float durationSec)
        {
            introSlowMoTarget = Mathf.Clamp(targetScale, 0.28f, 0.70f);
            introSlowMoRemaining = Mathf.Max(introSlowMoRemaining, durationSec);
            fovPunch = Mathf.Max(fovPunch, 2.2f);
            chromaPulse = Mathf.Max(chromaPulse, 0.42f);
            impactPulse = Mathf.Max(impactPulse, 0.36f);
        }

        public bool IsIntroActive => introActive;
        public bool IsRound1HeroIntro => introActive && introRoundNumber == 1;
        public float IntroElapsed => introElapsed;
        public float ActiveIntroDuration => activeIntroDuration;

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
                slowMoScale = 0.38f;
                slowMoRemaining = Mathf.Max(slowMoRemaining, 0.14f);
            }
        }

        public void TriggerKoFinish(int winnerIdx, int loserIdx, float durationSec = 0.92f)
        {
            koCinematicActive = true;
            koCinematicElapsed = 0f;
            koCinematicDuration = Mathf.Max(0.45f, durationSec);
            koWinnerIdx = winnerIdx;
            koLoserIdx = loserIdx;
            ultimateFreezeRemaining = Mathf.Max(ultimateFreezeRemaining, 0.14f);
            slowMoScale = 0.24f;
            slowMoRemaining = Mathf.Max(slowMoRemaining, koCinematicDuration - 0.10f);
            shakeDir = new Vector2(winnerIdx == 0 ? 1f : -1f, 0.35f).normalized;
            shakeAmp = Mathf.Max(shakeAmp, 0.22f);
            rollKick = (winnerIdx == 0 ? 1f : -1f) * 3.1f;
            fovPunch = Mathf.Max(fovPunch, 3.8f);
            impactPulse = 1.0f;
            chromaPulse = 0.92f;
            ActiveBanner = "一 击 决 胜！";
        }

        public void ClearKoFinish()
        {
            koCinematicActive = false;
            koCinematicElapsed = 0f;
            slowMoRemaining = 0f;
            ultimateFreezeRemaining = 0f;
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

        public void Step(
            float unscaledDt,
            Vector3 p1Pos, float p1Facing, HeroId p1Hero,
            Vector3 p2Pos, float p2Facing, HeroId p2Hero,
            bool shadowWorldActive,
            bool holdIntroForPrewarm = false)
        {
            // 1. Update Round Intro timeline with dramatic Entrance Slow-Mo!
            if (introActive)
            {
                if (holdIntroForPrewarm)
                {
                    IntroTimeScale = 1f;
                }
                else
                {
                    if (introSlowMoRemaining > 0f)
                    {
                        introSlowMoRemaining = Mathf.Max(0f, introSlowMoRemaining - unscaledDt);
                        IntroTimeScale = Mathf.Lerp(IntroTimeScale, introSlowMoTarget, 1f - Mathf.Exp(-18f * unscaledDt));
                    }
                    else
                    {
                        IntroTimeScale = Mathf.Lerp(IntroTimeScale, 1f, 1f - Mathf.Exp(-12f * unscaledDt));
                        if (Mathf.Abs(1f - IntroTimeScale) < 0.02f) IntroTimeScale = 1f;
                    }

                    // Advance choreography time at IntroTimeScale so slow-mo visibly lingers on horse dismount / sword draw / cloud slam!
                    introElapsed += unscaledDt * IntroTimeScale;

                    float gongTime = introRoundNumber == 1 ? Round1GongTime : 0.62f;
                    if (introElapsed >= gongTime && introElapsed < activeIntroDuration)
                    {
                        ActiveBanner = "交锋！";
                    }
                    else if (introElapsed >= activeIntroDuration)
                    {
                        introActive = false;
                        introSlowMoRemaining = 0f;
                        IntroTimeScale = 1f;
                        ActiveBanner = "";
                    }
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
            else if (introActive && introSlowMoRemaining > 0f)
            {
                SimulationTimeScale = IntroTimeScale;
            }
            else
            {
                SimulationTimeScale = Mathf.Lerp(SimulationTimeScale, 1f, 1f - Mathf.Exp(-12f * unscaledDt));
                if (Mathf.Abs(1f - SimulationTimeScale) < 0.02f) SimulationTimeScale = 1f;
            }

            if (koCinematicActive)
            {
                koCinematicElapsed += unscaledDt;
                if (koCinematicElapsed >= koCinematicDuration)
                {
                    koCinematicActive = false;
                }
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

            impactPulse = Mathf.MoveTowards(impactPulse, 0f, unscaledDt * 3.4f);
            chromaPulse = Mathf.MoveTowards(chromaPulse, 0f, unscaledDt * 3.8f);
            shakeAmp = Mathf.MoveTowards(shakeAmp, 0f, unscaledDt * 1.15f);
            rollKick = Mathf.Lerp(rollKick, 0f, 1f - Mathf.Exp(-14f * unscaledDt));
            fovPunch = Mathf.Lerp(fovPunch, 0f, 1f - Mathf.Exp(-10f * unscaledDt));

            float koBoost = koCinematicActive ? 0.16f : 0f;
            if (bloom != null)
            {
                bloom.intensity.Override(0.52f + impactPulse * 0.78f + shadowWorldBlend * 0.42f + koBoost * 1.2f);
                bloom.threshold.Override(Mathf.Lerp(1.04f, 0.76f, Mathf.Max(impactPulse, shadowWorldBlend * 0.65f)));
            }
            if (chroma != null) chroma.intensity.Override(Mathf.Clamp01(chromaPulse));
            if (vignette != null) vignette.intensity.Override(0.24f + shadowWorldBlend * 0.22f + impactPulse * 0.16f + koBoost + (introSlowMoRemaining > 0f ? 0.08f : 0f));
            if (colorAdjust != null)
            {
                colorAdjust.saturation.Override(Mathf.Lerp(8f, -38f, shadowWorldBlend) - (koCinematicActive ? 14f : 0f));
                colorAdjust.contrast.Override(14f + shadowWorldBlend * 14f + impactPulse * 10f + (koCinematicActive ? 10f : 0f));
                colorAdjust.postExposure.Override(0.02f - shadowWorldBlend * 0.12f + impactPulse * 0.14f);
            }

            // 4. Camera Framing (Battle / KO Finisher / Dual-Spotlight 5.20s Intro / 3-Phase Ultimate Orbit)
            UpdateCamera(unscaledDt, p1Pos, p1Facing, p1Hero, p2Pos, p2Facing, p2Hero);
            SetDepthOfFieldForCameraDistance(Mathf.Abs(MainCamera.transform.position.z));
        }

        private void UpdateCamera(float dt, Vector3 p1, float f1, HeroId h1, Vector3 p2, float f2, HeroId h2)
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

            if (koCinematicActive)
            {
                Vector3 loser = koLoserIdx == 0 ? p1 : p2;
                Vector3 winner = koWinnerIdx == 0 ? p1 : p2;
                float u = Mathf.Clamp01(koCinematicElapsed / Mathf.Max(0.1f, koCinematicDuration));
                float e = 1f - Mathf.Pow(1f - Mathf.Min(1f, u * 2.2f), 3f);
                float dir = koWinnerIdx == 0 ? 1f : -1f;
                float ang = dir * Mathf.Lerp(0.18f, 0.34f, u);
                float rad = Mathf.Lerp(smoothedCamZ, 3.25f, e);
                lookAt = Vector3.Lerp(battleLook, Vector3.Lerp(winner, loser, 0.62f) + Vector3.up * (0.86f + loser.y * 0.35f), e);
                camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, 0.94f + loser.y * 0.25f, e), -Mathf.Cos(ang) * rad);
                fov = BaseFov - 4.0f * e - fovPunch * 0.4f;
            }
            else if (ultimateOrbitActive)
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
            else if (introActive && introRoundNumber == 1)
            {
                float t = introElapsed;
                const float p1End = SF4HeroPropsDirector.P1SpotlightDur;
                const float p2End = SF4HeroPropsDirector.P2SpotlightStart + SF4HeroPropsDirector.P2SpotlightDur;

                if (t < p1End)
                {
                    float u = Mathf.Clamp01(t / p1End);
                    float ang = f1 * (0.40f - 0.14f * u);
                    float rad = (h1 == HeroId.XuXiao && u < 0.72f) ? 4.05f : 3.30f;
                    lookAt = new Vector3(p1.x, 1.06f + Mathf.Min(2.0f, Mathf.Max(0f, p1.y)) * 0.42f, 0f);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, 1.10f + Mathf.Max(0f, p1.y) * 0.28f, -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 2.6f - fovPunch * 0.6f;
                }
                else if (t < p2End)
                {
                    float localT = t - p1End;
                    float pan = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01(localT / 0.30f));
                    float u = Mathf.Clamp01(localT / SF4HeroPropsDirector.P2SpotlightDur);
                    Vector3 fromLook = new Vector3(p1.x, 1.06f, 0f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f1 * 0.26f) * 3.30f, 1.10f, -Mathf.Cos(f1 * 0.26f) * 3.30f);

                    float ang2 = f2 * (0.40f - 0.14f * u);
                    float rad2 = (h2 == HeroId.XuXiao && u < 0.72f) ? 4.05f : 3.30f;
                    Vector3 toLook = new Vector3(p2.x, 1.06f + Mathf.Min(2.0f, Mathf.Max(0f, p2.y)) * 0.42f, 0f);
                    Vector3 toPos = new Vector3(toLook.x + Mathf.Sin(ang2) * rad2, 1.10f + Mathf.Max(0f, p2.y) * 0.28f, -Mathf.Cos(ang2) * rad2);
                    lookAt = Vector3.Lerp(fromLook, toLook, pan);
                    camPos = Vector3.Lerp(fromPos, toPos, pan);
                    fov = BaseFov - 2.6f - fovPunch * 0.6f;
                }
                else
                {
                    float e = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01((t - p2End) / (Round1IntroDuration - p2End)));
                    Vector3 fromLook = new Vector3(p2.x, 1.06f, 0f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f2 * 0.26f) * 3.30f, 1.10f, -Mathf.Cos(f2 * 0.26f) * 3.30f);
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
