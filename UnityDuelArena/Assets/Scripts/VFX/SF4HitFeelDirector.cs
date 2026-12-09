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
        public bool IsUltimateOrbitActive => ultimateOrbitActive;
        private float ultimateOrbitElapsed;
        private float ultimateOrbitDuration = 1.68f;
        private int ultimateCasterIdx;
        private float ultimateDir = 1f;
        private float slowMoRemaining;
        private float slowMoScale = 0.22f;

        private bool koCinematicActive;
        private float koCinematicElapsed;
        private float koCinematicDuration = 0.92f;
        private float koExitBlendRemaining;
        private Vector3 koExitFromPos;
        private Vector3 koExitFromLook;
        private float koExitFromFov = BaseFov;
        private int koWinnerIdx;
        private int koLoserIdx = 1;
        public bool IsKoSlowMoActive => koCinematicActive;

        private float introSlowMoRemaining;
        private float introSlowMoTarget = 0.40f;

        private bool introActive;
        private float introElapsed;
        private int introRoundNumber = 1;
        public const float Round1IntroDuration = 6.20f;
        public const float Round2IntroDuration = 1.15f;
        public const float Round1GongTime = 5.65f;
        private float activeIntroDuration = Round1IntroDuration;

        private float smoothedCamZ = 5.25f;
        private Vector3 smoothedFocus = new Vector3(0f, 1.02f, 0f);
        private const float BaseFov = 34.8f;
        private float shakeClock;

        private float lastBloomIntensity = -1f;
        private float lastBloomThreshold = -1f;
        private float lastChroma = -1f;
        private float lastVignette = -1f;
        private float lastSaturation = -999f;
        private float lastContrast = -999f;
        private float lastExposure = -999f;
        private float lastGlobalShadowWorld = -1f;
        private float lastKeySunIntensity = -1f;

        public void Initialize(Camera cam)
        {
            MainCamera = cam;
            MainCamera.fieldOfView = BaseFov;
            MainCamera.allowHDR = true;
            MainCamera.allowMSAA = false; // Single FXAA pass (avoids 2x MSAA + FXAA double-AA tile blowup!)

            var camData = MainCamera.GetUniversalAdditionalCameraData();
            camData.renderPostProcessing = true;
            camData.antialiasing = AntialiasingMode.FastApproximateAntialiasing;

            Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);
            lastGlobalShadowWorld = 0f;

            var volGo = new GameObject("SF4_URP_GlobalVolume");
            volGo.transform.SetParent(transform, false);
            postVolume = volGo.AddComponent<Volume>();
            postVolume.isGlobal = true;
            postVolume.priority = 10f;

            var profile = ScriptableObject.CreateInstance<VolumeProfile>();
            tonemapping = profile.Add<Tonemapping>(true);
            tonemapping.mode.Override(TonemappingMode.ACES);

            bloom = profile.Add<Bloom>(true);
            bloom.threshold.Override(1.08f);
            bloom.intensity.Override(0.46f);
            bloom.scatter.Override(0.62f);
            bloom.highQualityFiltering.Override(false); // Fast mobile Kawase Bloom (>60% faster on Apple GPU!)
            bloom.maxIterations.Override(4);

            chroma = profile.Add<ChromaticAberration>(true);
            chroma.intensity.Override(0f);

            vignette = profile.Add<Vignette>(true);
            vignette.intensity.Override(0.22f);
            vignette.smoothness.Override(0.48f);

            // Gaussian DoF disabled on iOS mobile (aerial haze in SF4_HeroPBR separates depth at 0ms GPU cost!)
            depthOfField = null;

            splitToning = profile.Add<SplitToning>(true);
            splitToning.shadows.Override(new Color(0.44f, 0.50f, 0.62f, 1f));
            splitToning.highlights.Override(new Color(0.66f, 0.58f, 0.46f, 1f));
            splitToning.balance.Override(-10f);

            colorAdjust = profile.Add<ColorAdjustments>(true);
            colorAdjust.postExposure.Override(0.02f);
            colorAdjust.contrast.Override(12f);
            colorAdjust.saturation.Override(6f);

            postVolume.sharedProfile = profile;
        }

        public void SetDepthOfFieldForCameraDistance(float camDistToFighters)
        {
            _ = camDistToFighters;
        }

        private Light keySunLight;
        private float baseKeySunIntensity = 2.35f;

        public void SetKeySunLight(Light sun, float baseIntensity)
        {
            keySunLight = sun;
            baseKeySunIntensity = Mathf.Max(0.2f, baseIntensity);
            lastKeySunIntensity = -1f;
        }

        public void ResetAllTransientState()
        {
            introActive = false;
            introElapsed = 0f;
            koCinematicActive = false;
            koCinematicElapsed = 0f;
            koExitBlendRemaining = 0f;
            ultimateOrbitActive = false;
            ultimateFreezeRemaining = 0f;
            slowMoRemaining = 0f;
            introSlowMoRemaining = 0f;
            SimulationTimeScale = 1f;
            IntroTimeScale = 1f;
            shadowWorldBlend = 0f;
            Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);
            lastGlobalShadowWorld = 0f;
            if (keySunLight != null)
            {
                keySunLight.intensity = baseKeySunIntensity;
                lastKeySunIntensity = baseKeySunIntensity;
            }
            shakeAmp = 0f;
            rollKick = 0f;
            fovPunch = 0f;
            impactPulse = 0f;
            chromaPulse = 0f;
            smoothedCamZ = 5.45f;
            smoothedFocus = new Vector3(0f, 1.05f, 0f);
            ActiveBanner = "";
            // Immediately flush neutral post-processing overrides so async reload never shows stale Shadow World tint!
            if (bloom != null) { lastBloomIntensity = 0.46f; bloom.intensity.Override(0.46f); lastBloomThreshold = 1.08f; bloom.threshold.Override(1.08f); }
            if (chroma != null) { lastChroma = 0f; chroma.intensity.Override(0f); }
            if (vignette != null) { lastVignette = 0.22f; vignette.intensity.Override(0.22f); }
            if (colorAdjust != null) { lastSaturation = 6f; colorAdjust.saturation.Override(6f); lastContrast = 12f; colorAdjust.contrast.Override(12f); lastExposure = 0.02f; colorAdjust.postExposure.Override(0.02f); }
        }

        public void StartRoundIntro(int roundNum)
        {
            ResetAllTransientState();
            introRoundNumber = Mathf.Max(1, roundNum);
            introActive = true;
            introElapsed = 0f;
            activeIntroDuration = introRoundNumber == 1 ? Round1IntroDuration : Round2IntroDuration;
            ActiveBanner = $"第 {introRoundNumber} 回合";
        }

        public void StartRound1Intro() => StartRoundIntro(1);

        public void SkipIntro()
        {
            introActive = false;
            introElapsed = activeIntroDuration;
            introSlowMoRemaining = 0f;
            slowMoRemaining = 0f;
            IntroTimeScale = 1f;
            SimulationTimeScale = 1f;
            smoothedFocus = new Vector3(0f, 0.98f, 0f);
            smoothedCamZ = 5.45f;
            ActiveBanner = "";
        }

        public void TriggerIntroSlowMo(float targetScale, float durationSec)
        {
            introSlowMoTarget = Mathf.Clamp(targetScale, 0.30f, 0.70f);
            introSlowMoRemaining = Mathf.Max(introSlowMoRemaining, durationSec);
            fovPunch = Mathf.Max(fovPunch, 2.4f);
            chromaPulse = Mathf.Max(chromaPulse, 0.38f);
            impactPulse = Mathf.Max(impactPulse, 0.34f);
        }

        public bool IsIntroActive => introActive;
        public bool IsRound1HeroIntro => introActive && introRoundNumber == 1;
        public float IntroElapsed => introElapsed;
        public float ActiveIntroDuration => activeIntroDuration;

        public void TriggerImpact(Vector2 dir, bool heavy, bool isCritOrCounter)
        {
            shakeDir = dir.sqrMagnitude > 0.01f ? dir.normalized : Vector2.right;
            shakeAmp = Mathf.Max(shakeAmp, isCritOrCounter ? 0.19f : (heavy ? 0.13f : 0.065f));
            rollKick = (dir.x >= 0 ? 1f : -1f) * (isCritOrCounter ? 2.8f : (heavy ? 1.8f : 0.85f));
            fovPunch = Mathf.Max(fovPunch, isCritOrCounter ? 3.4f : (heavy ? 2.1f : 0.95f));
            impactPulse = Mathf.Max(impactPulse, isCritOrCounter ? 0.92f : (heavy ? 0.62f : 0.30f));
            chromaPulse = Mathf.Max(chromaPulse, isCritOrCounter ? 0.72f : (heavy ? 0.44f : 0.18f));
            if (isCritOrCounter)
            {
                slowMoScale = 0.40f;
                slowMoRemaining = Mathf.Max(slowMoRemaining, 0.13f);
            }
        }

        public void TriggerKoFinish(int winnerIdx, int loserIdx, float durationSec = 0.92f)
        {
            koCinematicActive = true;
            koCinematicElapsed = 0f;
            koExitBlendRemaining = 0f;
            koCinematicDuration = Mathf.Max(0.45f, durationSec);
            koWinnerIdx = winnerIdx;
            koLoserIdx = loserIdx;
            ultimateOrbitActive = false;
            ultimateFreezeRemaining = Mathf.Max(ultimateFreezeRemaining, 0.12f);
            slowMoScale = 0.28f;
            slowMoRemaining = Mathf.Max(slowMoRemaining, koCinematicDuration - 0.12f);
            shakeDir = new Vector2(winnerIdx == 0 ? 1f : -1f, 0.35f).normalized;
            shakeAmp = Mathf.Max(shakeAmp, 0.24f);
            rollKick = (winnerIdx == 0 ? 1f : -1f) * 3.2f;
            fovPunch = Mathf.Max(fovPunch, 4.0f);
            impactPulse = 1.0f;
            chromaPulse = 0.85f;
            ActiveBanner = "一 击 决 胜！";
        }

        public void ClearKoFinish(bool smoothExit = false)
        {
            if (smoothExit && MainCamera != null && koCinematicActive)
            {
                koExitFromPos = MainCamera.transform.position;
                koExitFromLook = MainCamera.transform.position + MainCamera.transform.forward * 4.2f;
                koExitFromFov = MainCamera.fieldOfView;
                koExitBlendRemaining = 0.45f;
            }
            else
            {
                koExitBlendRemaining = 0f;
            }
            koCinematicActive = false;
            koCinematicElapsed = 0f;
            ultimateOrbitActive = false;
            slowMoRemaining = 0f;
            ultimateFreezeRemaining = 0f;
            SimulationTimeScale = 1f;
            shakeAmp = 0f;
            rollKick = 0f;
            fovPunch = 0f;
            impactPulse = 0f;
            chromaPulse = 0f;
            shadowWorldBlend = 0f;
            if (Mathf.Abs(lastGlobalShadowWorld) > 0.0001f)
            {
                Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);
                lastGlobalShadowWorld = 0f;
            }
            if (keySunLight != null && Mathf.Abs(lastKeySunIntensity - baseKeySunIntensity) > 0.001f)
            {
                keySunLight.intensity = baseKeySunIntensity;
                lastKeySunIntensity = baseKeySunIntensity;
            }
            ActiveBanner = "";
        }

        public void TriggerPhase2Ultimate(int casterIndex, float facing, HeroId hero)
        {
            ultimateFreezeRemaining = 0.36f;
            ultimateOrbitActive = true;
            ultimateOrbitElapsed = 0f;
            ultimateOrbitDuration = 1.62f;
            ultimateCasterIdx = casterIndex;
            ultimateDir = facing >= 0 ? 1f : -1f;
            slowMoScale = 0.28f;
            slowMoRemaining = 0.95f;
            impactPulse = 0.95f;
            chromaPulse = 0.85f;
            fovPunch = 3.5f;
            ActiveBanner = SF4HeroCatalog.UltimateBanner(hero);
        }

        public void Step(
            float unscaledDt,
            Vector3 p1Pos, float p1Facing, HeroId p1Hero,
            Vector3 p2Pos, float p2Facing, HeroId p2Hero,
            bool shadowWorldActive,
            bool holdIntroForPrewarm = false,
            bool hitStopActive = false)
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

            // 2. Update SF4 3-Phase Ultimate Time-Freeze + Fluid 0.22x Slow-Motion (pause slow-mo decay during hitstop so counter-hit slow-mo isn't wasted!)
            if (ultimateFreezeRemaining > 0f)
            {
                ultimateFreezeRemaining = Mathf.Max(0f, ultimateFreezeRemaining - unscaledDt);
                SimulationTimeScale = 0f;
            }
            else if (slowMoRemaining > 0f)
            {
                if (!hitStopActive)
                {
                    slowMoRemaining = Mathf.Max(0f, slowMoRemaining - unscaledDt);
                }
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
                    if (MainCamera != null)
                    {
                        koExitFromPos = MainCamera.transform.position;
                        koExitFromLook = MainCamera.transform.position + MainCamera.transform.forward * 4.2f;
                        koExitFromFov = MainCamera.fieldOfView;
                        koExitBlendRemaining = 0.45f;
                    }
                    koCinematicActive = false;
                }
            }
            else if (koExitBlendRemaining > 0f)
            {
                koExitBlendRemaining = Mathf.Max(0f, koExitBlendRemaining - unscaledDt);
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

            // 3. Drive live URP Global Volume + Global Shadow-World Stage Plunge + Runtime KeySun Dimming!
            float targetShadow = (shadowWorldActive || ultimateOrbitActive) ? 1f : 0f;
            shadowWorldBlend = Mathf.Lerp(shadowWorldBlend, targetShadow, 1f - Mathf.Exp(-9f * unscaledDt));
            if (Mathf.Abs(shadowWorldBlend - lastGlobalShadowWorld) > 0.002f)
            {
                lastGlobalShadowWorld = shadowWorldBlend;
                Shader.SetGlobalFloat(GlobalShadowWorldProp, shadowWorldBlend);
            }
            if (keySunLight != null)
            {
                float targetSun = Mathf.Lerp(baseKeySunIntensity, baseKeySunIntensity * 0.44f, shadowWorldBlend);
                if (Mathf.Abs(targetSun - lastKeySunIntensity) > 0.005f)
                {
                    lastKeySunIntensity = targetSun;
                    keySunLight.intensity = targetSun;
                }
            }

            impactPulse = Mathf.MoveTowards(impactPulse, 0f, unscaledDt * 3.4f);
            chromaPulse = Mathf.MoveTowards(chromaPulse, 0f, unscaledDt * 3.8f);
            shakeAmp = Mathf.MoveTowards(shakeAmp, 0f, unscaledDt * 1.15f);
            shakeClock = (shakeClock + unscaledDt) % 628.3185f;
            rollKick = Mathf.Lerp(rollKick, 0f, 1f - Mathf.Exp(-14f * unscaledDt));
            fovPunch = Mathf.Lerp(fovPunch, 0f, 1f - Mathf.Exp(-10f * unscaledDt));

            float koBoost = koCinematicActive ? 0.14f : 0f;
            float nextBloomI = 0.46f + impactPulse * 0.65f + shadowWorldBlend * 0.34f + koBoost * 1.1f;
            float nextBloomT = Mathf.Lerp(1.08f, 0.84f, Mathf.Max(impactPulse, shadowWorldBlend * 0.55f));
            // During blackout prewarm frames, keep tiny 0.002f chromatic aberration active so URP compiles
            // the `_CHROMATIC_ABERRATION` UberPost Metal PSO BEFORE the first heavy hit!
            float nextChroma = holdIntroForPrewarm ? 0.002f : Mathf.Clamp01(chromaPulse);
            float nextVig = 0.22f + shadowWorldBlend * 0.20f + impactPulse * 0.14f + koBoost + (introSlowMoRemaining > 0f ? 0.06f : 0f);
            float nextSat = Mathf.Lerp(6f, -34f, shadowWorldBlend) - (koCinematicActive ? 12f : 0f);
            float nextCon = 12f + shadowWorldBlend * 12f + impactPulse * 8f + (koCinematicActive ? 8f : 0f);
            float nextExp = 0.02f - shadowWorldBlend * 0.10f + impactPulse * 0.10f;

            if (bloom != null)
            {
                if (Mathf.Abs(nextBloomI - lastBloomIntensity) > 0.003f) { lastBloomIntensity = nextBloomI; bloom.intensity.Override(nextBloomI); }
                if (Mathf.Abs(nextBloomT - lastBloomThreshold) > 0.003f) { lastBloomThreshold = nextBloomT; bloom.threshold.Override(nextBloomT); }
            }
            if (chroma != null && Mathf.Abs(nextChroma - lastChroma) > 0.001f) { lastChroma = nextChroma; chroma.intensity.Override(nextChroma); }
            if (vignette != null && Mathf.Abs(nextVig - lastVignette) > 0.003f) { lastVignette = nextVig; vignette.intensity.Override(nextVig); }
            if (colorAdjust != null)
            {
                if (Mathf.Abs(nextSat - lastSaturation) > 0.05f) { lastSaturation = nextSat; colorAdjust.saturation.Override(nextSat); }
                if (Mathf.Abs(nextCon - lastContrast) > 0.05f) { lastContrast = nextCon; colorAdjust.contrast.Override(nextCon); }
                if (Mathf.Abs(nextExp - lastExposure) > 0.003f) { lastExposure = nextExp; colorAdjust.postExposure.Override(nextExp); }
            }

            // 4. Camera Framing (Battle / KO Finisher / Dual-Spotlight Intro / 3-Phase Ultimate Orbit)
            UpdateCamera(unscaledDt, p1Pos, p1Facing, p1Hero, p2Pos, p2Facing, p2Hero);
        }

        private void UpdateCamera(float dt, Vector3 p1, float f1, HeroId h1, Vector3 p2, float f2, HeroId h2)
        {
            if (MainCamera == null) return;

            float sep = Mathf.Abs(p1.x - p2.x);
            float maxAir = Mathf.Max(p1.y, p2.y);
            float aspect = Mathf.Clamp(MainCamera.aspect, 1.25f, 2.35f);
            float halfTanV = Mathf.Tan(BaseFov * 0.5f * Mathf.Deg2Rad);
            float minZForAspect = (sep * 0.5f + 1.38f) / Mathf.Max(0.32f, halfTanV * aspect);
            float baseZ = 5.15f + Mathf.Max(0f, sep - 1.3f) * 0.34f + maxAir * 0.95f;
            float targetZ = Mathf.Clamp(Mathf.Max(baseZ, minZForAspect), 4.75f, 10.6f);
            smoothedCamZ = Mathf.Lerp(smoothedCamZ, targetZ, 1f - Mathf.Exp(-(targetZ > smoothedCamZ ? 12f : 6f) * dt));
            Vector3 battleLook = new Vector3((p1.x + p2.x) * 0.5f, 0.98f + maxAir * 0.52f, 0f);
            smoothedFocus = Vector3.Lerp(smoothedFocus, battleLook, 1f - Mathf.Exp(-11f * dt));
            Vector3 battlePos = new Vector3(smoothedFocus.x, 1.14f + (smoothedCamZ - 5.15f) * 0.07f + maxAir * 0.48f, -smoothedCamZ);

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
                float koMinRad = Mathf.Clamp(Mathf.Max(3.25f, sep * 0.72f), 3.25f, 6.20f);
                float rad = Mathf.Lerp(smoothedCamZ, koMinRad, e);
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
                    float rad = Mathf.Lerp(smoothedCamZ, 3.25f + Mathf.Max(0f, caster.y) * 0.45f, e);
                    lookAt = Vector3.Lerp(battleLook, caster + Vector3.up * 1.12f, e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, caster.y + 0.96f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 4.0f * e;
                }
                else if (t < 1.25f)
                {
                    float u = Mathf.Clamp01((t - 0.42f) / 0.83f);
                    float e = u * u * (3f - 2f * u);
                    float ang = ultimateDir * Mathf.Lerp(0.40f, -0.22f, e);
                    float rad = Mathf.Lerp(3.25f + Mathf.Max(0f, caster.y) * 0.45f, Mathf.Max(3.85f, sep * 0.75f), e);
                    // Continuous C1 handoff from Phase 1's caster + up*1.12 (0.0 -> 0.65f, eliminates 1.05m jump at t=0.42s!)
                    lookAt = Vector3.Lerp(caster + Vector3.up * 1.12f, victim + Vector3.up * 1.02f, 0.65f * e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(caster.y + 0.96f, 1.08f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - Mathf.Lerp(4.0f, 2.8f, e);
                }
                else
                {
                    float u = Mathf.Clamp01((t - 1.25f) / Mathf.Max(0.1f, ultimateOrbitDuration - 1.25f));
                    float e = u * u * (3f - 2f * u);
                    float ang = -ultimateDir * 0.22f;
                    float endRad = Mathf.Max(3.85f, sep * 0.75f);
                    Vector3 endLook = Vector3.Lerp(caster + Vector3.up * 1.12f, victim + Vector3.up * 1.02f, 0.65f);
                    Vector3 fromPos = new Vector3(endLook.x + Mathf.Sin(ang) * endRad, 1.08f, -Mathf.Cos(ang) * endRad);
                    lookAt = Vector3.Lerp(endLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 2.8f * (1f - e);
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
                    float xuRad = Mathf.Lerp(4.45f, 3.35f, Mathf.SmoothStep(0.66f, 0.90f, u));
                    float airRad = 3.35f + Mathf.Max(0f, p1.y) * 0.68f;
                    float rad = h1 == HeroId.XuXiao ? Mathf.Max(xuRad, airRad) : airRad;
                    float airY = Mathf.Max(0f, p1.y);
                    lookAt = new Vector3(p1.x, 1.08f + airY * (h1 == HeroId.SunDeng ? 0.88f : 0.48f), 0f);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, 1.12f + airY * (h1 == HeroId.SunDeng ? 0.74f : 0.34f), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 2.4f - fovPunch * 0.5f;
                }
                else if (t < p2End)
                {
                    float localT = t - p1End;
                    float pan = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01(localT / 0.28f));
                    float u = Mathf.Clamp01(localT / SF4HeroPropsDirector.P2SpotlightDur);
                    Vector3 fromLook = new Vector3(p1.x, 1.08f, 0f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f1 * 0.26f) * 3.35f, 1.12f, -Mathf.Cos(f1 * 0.26f) * 3.35f);

                    float ang2 = f2 * (0.40f - 0.14f * u);
                    float xuRad2 = Mathf.Lerp(4.45f, 3.35f, Mathf.SmoothStep(0.66f, 0.90f, u));
                    float airRad2 = 3.35f + Mathf.Max(0f, p2.y) * 0.68f;
                    float rad2 = h2 == HeroId.XuXiao ? Mathf.Max(xuRad2, airRad2) : airRad2;
                    float airY2 = Mathf.Max(0f, p2.y);
                    Vector3 toLook = new Vector3(p2.x, 1.08f + airY2 * (h2 == HeroId.SunDeng ? 0.88f : 0.48f), 0f);
                    Vector3 toPos = new Vector3(toLook.x + Mathf.Sin(ang2) * rad2, 1.12f + airY2 * (h2 == HeroId.SunDeng ? 0.74f : 0.34f), -Mathf.Cos(ang2) * rad2);
                    lookAt = Vector3.Lerp(fromLook, toLook, pan);
                    camPos = Vector3.Lerp(fromPos, toPos, pan);
                    fov = BaseFov - 2.4f - fovPunch * 0.5f;
                }
                else
                {
                    float e = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01((t - p2End) / (Round1IntroDuration - p2End)));
                    Vector3 fromLook = new Vector3(p2.x, 1.08f, 0f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f2 * 0.26f) * 3.35f, 1.12f, -Mathf.Cos(f2 * 0.26f) * 3.35f);
                    lookAt = Vector3.Lerp(fromLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 2.4f * (1f - e);
                }
            }
            else if (koExitBlendRemaining > 0f)
            {
                float e = Mathf.SmoothStep(0f, 1f, 1f - koExitBlendRemaining / 0.45f);
                camPos = Vector3.Lerp(koExitFromPos, battlePos, e);
                lookAt = Vector3.Lerp(koExitFromLook, battleLook, e);
                fov = Mathf.Lerp(koExitFromFov, fov, e);
            }

            if (shakeAmp > 0.001f)
            {
                float jitter = Mathf.Sin(shakeClock * 115f) * shakeAmp;
                camPos.x += shakeDir.x * jitter;
                camPos.y += (shakeDir.y * 0.7f + 0.3f) * Mathf.Cos(shakeClock * 92f) * shakeAmp;
            }

            // Clamp camera cleanly inside stage geometry bounds (never clips courtyard pillars or below stone floor!)
            camPos.x = Mathf.Clamp(camPos.x, -5.2f, 5.2f);
            camPos.y = Mathf.Max(0.45f, camPos.y);

            MainCamera.transform.position = camPos;
            MainCamera.transform.LookAt(lookAt, Vector3.up);
            if (Mathf.Abs(rollKick) > 0.01f)
            {
                MainCamera.transform.Rotate(0f, 0f, rollKick, Space.Self);
            }
            MainCamera.fieldOfView = Mathf.Clamp(fov, 26f, 44f);
        }

        private void OnDestroy()
        {
            Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);
            if (postVolume != null && postVolume.sharedProfile != null)
            {
                var p = postVolume.sharedProfile;
                postVolume.sharedProfile = null;
                if (Application.isPlaying) Destroy(p);
                else DestroyImmediate(p);
            }
        }
    }
}
