using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

namespace BladeRift.SF4
{
    /// <summary>
    /// Shadow Fight 4-parity Hit-Feel, Camera & URP Post-Processing Director (strictly surpassing Pre-Unity):
    /// - Phase-locked exponential directional impact shake (`shakeAge = 0` -> Frame 0 is 100% along strike vector!)
    ///   held across hit-stop freeze so camera punch bridges seamlessly into knockback release!
    /// - Dramatic Focus Pull (`TriggerDramaticFocus`) with Z zoom-in, target focus shift, micro slow-mo, AND
    ///   zero-cost URP color-coded screen-edge Vignette & Exposure impact strobe (Gold / Crimson / Cyan / Violet)!
    /// - True 0.42s Time-Freeze Super-Flash + 0.22x Fluid Slow-Mo (immune to Beat-1 overwrite!) + 3-Phase 2.95m Orbit!
    /// - 2-Stage Match KO Camera: 0.90s @ 0.22x collapse -> 1.35s heroic 26° 3/4 Winner Victory Orbit!
    /// - High-contrast Shadow World (`keySunLight * 0.24f`) so forged blades & neon rims blaze!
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
        private SplitToning splitToning;

        private static readonly int GlobalShadowWorldProp = Shader.PropertyToID("_SF4GlobalShadowWorld");

        private float shadowWorldBlend;
        private float impactPulse;
        private float chromaPulse;
        private float shakeAmp;
        private float shakeAge;
        private Vector2 shakeDir = Vector2.right;
        private float rollKick;
        // Plan C stark high-contrast freeze frame + Dutch-angle roll (guard break / parry / crit / riposte / execution)
        private float starkRemaining;
        private float starkDuration = 0.11f;
        private float dutchRoll;
        private float heartbeatClock;
        public bool IsStarkFrameActive => starkRemaining > 0f;
        public float DutchRollDeg => dutchRoll;
        public int RiftExecutionCount { get; private set; }
        private float fovPunch;

        // Zero-cost colored screen-edge flash + dramatic focus pull state
        private float edgeFlashWeight;
        private Color edgeFlashColor = Color.black;
        private float focusElapsed;
        private float focusDuration;
        private float focusPullMeters;
        private float focusFovExtra;
        private Vector3 focusTargetPos;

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
        private bool koIsMatchFinish;
        private float koCinematicElapsed;
        private float koCinematicDuration = 0.95f;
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

        private float lastBloomIntensity = -1f;
        private float lastBloomThreshold = -1f;
        private float lastChroma = -1f;
        private float lastVignette = -1f;
        private Color lastVignetteColor = new Color(-1f, -1f, -1f, 1f);
        private float lastSaturation = -999f;
        private float lastContrast = -999f;
        private float lastExposure = -999f;
        private float lastGlobalShadowWorld = -1f;
        private float lastKeySunIntensity = -1f;

        private Light keySunLight;
        private float baseKeySunIntensity = 2.35f;

        public void Initialize(Camera cam)
        {
            MainCamera = cam;
            MainCamera.fieldOfView = BaseFov;
            MainCamera.allowHDR = true;
            MainCamera.allowMSAA = false;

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
            bloom.threshold.Override(1.02f);
            bloom.intensity.Override(0.54f);
            bloom.scatter.Override(0.64f);
            bloom.highQualityFiltering.Override(false);
            bloom.maxIterations.Override(3);

            chroma = profile.Add<ChromaticAberration>(true);
            chroma.intensity.Override(0f);

            vignette = profile.Add<Vignette>(true);
            vignette.intensity.Override(0.22f);
            vignette.smoothness.Override(0.46f);
            vignette.color.Override(Color.black);

            splitToning = profile.Add<SplitToning>(true);
            splitToning.shadows.Override(new Color(0.44f, 0.50f, 0.62f, 1f));
            splitToning.highlights.Override(new Color(0.66f, 0.58f, 0.46f, 1f));
            splitToning.balance.Override(-10f);

            colorAdjust = profile.Add<ColorAdjustments>(true);
            colorAdjust.postExposure.Override(0.02f);
            colorAdjust.contrast.Override(13f);
            colorAdjust.saturation.Override(7f);

            postVolume.sharedProfile = profile;
        }

        public void SetDepthOfFieldForCameraDistance(float camDistToFighters) => _ = camDistToFighters;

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
            koIsMatchFinish = false;
            koCinematicElapsed = 0f;
            koExitBlendRemaining = 0f;
            ultimateOrbitActive = false;
            ultimateFreezeRemaining = 0f;
            slowMoRemaining = 0f;
            slowMoScale = 0.22f;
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
            shakeAge = 0f;
            rollKick = 0f;
            starkRemaining = 0f;
            dutchRoll = 0f;
            fovPunch = 0f;
            impactPulse = 0f;
            chromaPulse = 0f;
            edgeFlashWeight = 0f;
            edgeFlashColor = Color.black;
            focusElapsed = 0f;
            focusDuration = 0f;
            focusPullMeters = 0f;
            focusFovExtra = 0f;
            smoothedCamZ = 5.45f;
            smoothedFocus = new Vector3(0f, 1.05f, 0f);
            ActiveBanner = "";
            if (bloom != null) { lastBloomIntensity = 0.54f; bloom.intensity.Override(0.54f); lastBloomThreshold = 1.02f; bloom.threshold.Override(1.02f); }
            if (chroma != null) { lastChroma = 0f; chroma.intensity.Override(0f); }
            if (vignette != null) { lastVignette = 0.22f; vignette.intensity.Override(0.22f); lastVignetteColor = Color.black; vignette.color.Override(Color.black); }
            if (colorAdjust != null) { lastSaturation = 7f; colorAdjust.saturation.Override(7f); lastContrast = 13f; colorAdjust.contrast.Override(13f); lastExposure = 0.02f; colorAdjust.postExposure.Override(0.02f); }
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

        /// <summary>
        /// Phase-locked directional impact punch: resets `shakeAge = 0` so Frame 0 kicks 100% along `dir`,
        /// decays exponentially (`0.72^tick`), and NEVER overwrites a deeper active Ultimate slow-mo!
        /// </summary>
        public void TriggerImpact(Vector2 dir, bool heavy, bool isCritOrCounter, bool isBlock = false, Color? edgeTint = null)
        {
            float newAmp = isBlock
                ? 0.044f
                : (isCritOrCounter ? 0.215f : (heavy ? 0.172f : 0.082f));
            float currentEnv = shakeAmp * Mathf.Pow(0.72f, shakeAge * 60f);
            if (newAmp >= currentEnv * 0.85f)
            {
                shakeDir = dir.sqrMagnitude > 0.01f ? dir.normalized : Vector2.right;
                shakeAmp = newAmp;
                shakeAge = 0f;
            }
            float dirSign = dir.x >= 0f ? 1f : -1f;
            rollKick = dirSign * (isBlock ? 0.45f : (isCritOrCounter ? 2.65f : (heavy ? 1.75f : 0.88f)));
            fovPunch = Mathf.Max(fovPunch, isBlock ? 0.48f : (isCritOrCounter ? 3.25f : (heavy ? 2.15f : 0.98f)));
            impactPulse = Mathf.Max(impactPulse, isBlock ? 0.22f : (isCritOrCounter ? 0.95f : (heavy ? 0.68f : 0.34f)));
            chromaPulse = Mathf.Max(chromaPulse, isBlock ? 0.10f : (isCritOrCounter ? 0.74f : (heavy ? 0.46f : 0.18f)));
            if (edgeTint.HasValue)
            {
                edgeFlashColor = edgeTint.Value;
                edgeFlashWeight = Mathf.Max(edgeFlashWeight, isCritOrCounter ? 0.88f : (heavy ? 0.56f : 0.30f));
            }
            else if (!isBlock && (heavy || isCritOrCounter))
            {
                edgeFlashColor = new Color(0.95f, 0.70f, 0.26f, 1f);
                edgeFlashWeight = Mathf.Max(edgeFlashWeight, isCritOrCounter ? 0.72f : 0.42f);
            }
            if (isCritOrCounter)
            {
                // Preserve deeper slow-mo during Phase-2 Ultimates (0.22x) — NEVER speed up an Ultimate on Beat 1!
                if (slowMoRemaining <= 0f || 0.44f < slowMoScale)
                {
                    slowMoScale = 0.44f;
                }
                slowMoRemaining = Mathf.Max(slowMoRemaining, 0.14f);
            }
        }

        /// <summary>
        /// Dramatic combat focus punch (ported from Pre-Unity `triggerDramaticFocus`):
        /// pulls camera Z closer, shifts framing 22% toward contact point, applies crisp micro slow-mo,
        /// and strobes color-coded URP Vignette edge tint (Gold / Crimson / Cyan / Violet)!
        /// </summary>
        public void TriggerDramaticFocus(
            Vector3 targetPos,
            float zoomDurationSec,
            float pullMeters,
            float fovExtraDeg,
            float slowDurationSec,
            float targetSlowScale,
            Color edgeTint,
            float flashStrength = 0.78f)
        {
            focusTargetPos = targetPos;
            focusElapsed = 0f;
            focusDuration = Mathf.Max(0.14f, zoomDurationSec);
            focusPullMeters = Mathf.Clamp(pullMeters, 0.12f, 0.65f);
            focusFovExtra = Mathf.Clamp(fovExtraDeg, 0f, 3.6f);

            edgeFlashColor = edgeTint;
            edgeFlashWeight = Mathf.Max(edgeFlashWeight, Mathf.Clamp01(flashStrength));
            impactPulse = Mathf.Max(impactPulse, Mathf.Clamp01(flashStrength * 0.92f));
            chromaPulse = Mathf.Max(chromaPulse, Mathf.Clamp01(flashStrength * 0.68f));

            if (slowDurationSec > 0.01f)
            {
                float clampedScale = Mathf.Clamp(targetSlowScale, 0.22f, 0.65f);
                if (slowMoRemaining <= 0f || clampedScale < slowMoScale)
                {
                    slowMoScale = clampedScale;
                }
                slowMoRemaining = Mathf.Max(slowMoRemaining, slowDurationSec);
            }
        }

        /// <summary>
        /// Plan C: 0.11s stark desaturated high-contrast freeze frame (saturation -72 / contrast +38) plus a
        /// 3.5° Dutch-angle camera roll that decays over ~0.35s. Zero allocations (drives existing Volume overrides).
        /// </summary>
        public void TriggerStarkFrame(float dirSign, float durationSec = 0.11f)
        {
            starkDuration = Mathf.Clamp(durationSec, 0.06f, 0.22f);
            starkRemaining = starkDuration;
            dutchRoll = (dirSign >= 0f ? 1f : -1f) * 3.5f;
            impactPulse = Mathf.Max(impactPulse, 0.55f);
        }

        /// <summary>
        /// GOTY 753 Posture-Break / Riposte Rift Execution ("裂隙一闪 · 破绽处决"):
        /// 140ms Stark Ink-Wash freeze frame + 5.2° Dutch angle + 0.56m push-in + crimson edge flare + 0.26x slow-mo burst.
        /// </summary>
        public void TriggerRiftExecution(Vector3 focusPt, float dirSign)
        {
            RiftExecutionCount++;
            starkDuration = 0.14f;
            starkRemaining = 0.14f;
            dutchRoll = (dirSign >= 0f ? 1f : -1f) * 5.2f;
            shakeDir = new Vector2(dirSign >= 0f ? 1f : -1f, 0.25f).normalized;
            shakeAmp = 0.24f;
            shakeAge = 0f;
            fovPunch = Mathf.Max(fovPunch, 3.6f);
            TriggerDramaticFocus(
                focusPt,
                zoomDurationSec: 0.48f,
                pullMeters: 0.56f,
                fovExtraDeg: 3.1f,
                slowDurationSec: 0.24f,
                targetSlowScale: 0.26f,
                edgeTint: new Color(1.0f, 0.24f, 0.18f, 1f),
                flashStrength: 0.94f);
        }

        public void TriggerKoFinish(int winnerIdx, int loserIdx, float durationSec = 0.95f, bool isMatchFinish = false)
        {
            koCinematicActive = true;
            koIsMatchFinish = isMatchFinish;
            koCinematicElapsed = 0f;
            koExitBlendRemaining = 0f;
            koCinematicDuration = Mathf.Max(0.55f, isMatchFinish ? Mathf.Max(durationSec, 2.20f) : durationSec);
            koWinnerIdx = winnerIdx;
            koLoserIdx = loserIdx;
            ultimateOrbitActive = false;
            ultimateFreezeRemaining = Mathf.Max(ultimateFreezeRemaining, isMatchFinish ? 0.15f : 0.12f);
            slowMoScale = isMatchFinish ? 0.20f : 0.22f;
            slowMoRemaining = Mathf.Max(slowMoRemaining, isMatchFinish ? 0.92f : 0.80f);
            shakeDir = new Vector2(winnerIdx == 0 ? 1f : -1f, 0.35f).normalized;
            shakeAmp = isMatchFinish ? 0.285f : 0.255f;
            shakeAge = 0f;
            rollKick = (winnerIdx == 0 ? 1f : -1f) * (isMatchFinish ? 4.4f : 3.4f);
            if (isMatchFinish)
            {
                starkDuration = 0.14f;
                starkRemaining = 0.14f;
                dutchRoll = (winnerIdx == 0 ? 1f : -1f) * 4.5f;
            }
            fovPunch = isMatchFinish ? 4.6f : 4.2f;
            impactPulse = 1.0f;
            chromaPulse = 0.90f;
            edgeFlashColor = new Color(1.0f, 0.24f, 0.14f, 1f);
            edgeFlashWeight = 0.94f;
            ActiveBanner = isMatchFinish ? "绝 杀 决 胜！" : "一 击 决 胜！";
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
            koIsMatchFinish = false;
            koCinematicElapsed = 0f;
            ultimateOrbitActive = false;
            slowMoRemaining = 0f;
            ultimateFreezeRemaining = 0f;
            SimulationTimeScale = 1f;
            shakeAmp = 0f;
            shakeAge = 0f;
            rollKick = 0f;
            fovPunch = 0f;
            impactPulse = 0f;
            chromaPulse = 0f;
            edgeFlashWeight = 0f;
            focusDuration = 0f;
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
            ultimateFreezeRemaining = 0.32f;
            ultimateOrbitActive = true;
            ultimateOrbitElapsed = 0f;
            ultimateOrbitDuration = 1.48f;
            ultimateCasterIdx = casterIndex;
            ultimateDir = facing >= 0 ? 1f : -1f;
            slowMoScale = 0.35f;
            slowMoRemaining = 0.65f;
            impactPulse = 1.0f;
            chromaPulse = 0.88f;
            fovPunch = 3.8f;
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            float maxC = Mathf.Max(0.01f, Mathf.Max(sig.r, Mathf.Max(sig.g, sig.b)));
            edgeFlashColor = new Color(sig.r / maxC, sig.g / maxC, sig.b / maxC, 1f);
            edgeFlashWeight = 0.90f;
            ActiveBanner = SF4HeroCatalog.UltimateBanner(hero);
        }

        public void Step(
            float unscaledDt,
            Vector3 p1Pos, float p1Facing, HeroId p1Hero,
            Vector3 p2Pos, float p2Facing, HeroId p2Hero,
            bool shadowWorldActive,
            bool holdIntroForPrewarm = false,
            bool hitStopActive = false,
            float lowHpHeartbeatWeight = 0f)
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

                    introElapsed += unscaledDt * IntroTimeScale;

                    float titleEndTime = introRoundNumber == 1 ? 0.95f : 0.48f;
                    float gongTime = introRoundNumber == 1 ? Round1GongTime : 0.62f;
                    if (introElapsed < titleEndTime)
                    {
                        ActiveBanner = $"第 {introRoundNumber} 回合";
                    }
                    else if (introElapsed < gongTime)
                    {
                        ActiveBanner = "";
                    }
                    else if (introElapsed < activeIntroDuration)
                    {
                        ActiveBanner = "交 锋！";
                    }
                    else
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
                if (ultimateOrbitElapsed >= 0.85f && !string.IsNullOrEmpty(ActiveBanner))
                {
                    ActiveBanner = "";
                }
                if (ultimateOrbitElapsed >= ultimateOrbitDuration)
                {
                    ultimateOrbitActive = false;
                }
            }

            if (focusDuration > 0f)
            {
                focusElapsed += hitStopActive ? (unscaledDt * 0.25f) : unscaledDt;
                if (focusElapsed >= focusDuration)
                {
                    focusDuration = 0f;
                    focusPullMeters = 0f;
                    focusFovExtra = 0f;
                }
            }

            // 3. Drive live URP Global Volume + High-Contrast Shadow-World Stage Plunge (keySun -> 24%!)
            float targetShadow = (shadowWorldActive || ultimateOrbitActive) ? 1f : 0f;
            shadowWorldBlend = Mathf.Lerp(shadowWorldBlend, targetShadow, 1f - Mathf.Exp(-9f * unscaledDt));
            if (Mathf.Abs(shadowWorldBlend - lastGlobalShadowWorld) > 0.002f)
            {
                lastGlobalShadowWorld = shadowWorldBlend;
                Shader.SetGlobalFloat(GlobalShadowWorldProp, shadowWorldBlend);
            }
            if (keySunLight != null)
            {
                // Deep 24% sun plunge makes hero neon silhouettes, glowing veins, and blades POP like Shadow Fight 4!
                float targetSun = Mathf.Lerp(baseKeySunIntensity, baseKeySunIntensity * 0.24f, shadowWorldBlend);
                if (Mathf.Abs(targetSun - lastKeySunIntensity) > 0.005f)
                {
                    lastKeySunIntensity = targetSun;
                    keySunLight.intensity = targetSun;
                }
            }

            // Hold impact camera & post-process punch across hit-stop freeze (`0.18x` decay) so juice peaks WITH knockback!
            float juiceDt = hitStopActive ? (unscaledDt * 0.18f) : unscaledDt;
            impactPulse = Mathf.MoveTowards(impactPulse, 0f, juiceDt * 2.8f);
            chromaPulse = Mathf.MoveTowards(chromaPulse, 0f, juiceDt * 3.1f);
            edgeFlashWeight = Mathf.MoveTowards(edgeFlashWeight, 0f, juiceDt * 3.2f);
            if (shakeAmp > 0.001f)
            {
                shakeAge += hitStopActive ? (unscaledDt * 0.25f) : unscaledDt;
                if (shakeAmp * Mathf.Pow(0.72f, shakeAge * 60f) < 0.0015f)
                {
                    shakeAmp = 0f;
                    shakeAge = 0f;
                }
            }
            rollKick = Mathf.Lerp(rollKick, 0f, 1f - Mathf.Exp(-12f * juiceDt));
            if (starkRemaining > 0f) starkRemaining = Mathf.Max(0f, starkRemaining - unscaledDt);
            if (Mathf.Abs(dutchRoll) > 0.01f) dutchRoll = Mathf.Lerp(dutchRoll, 0f, 1f - Mathf.Exp(-8.5f * unscaledDt));
            else dutchRoll = 0f;
            float starkW = starkRemaining > 0f ? Mathf.Clamp01(starkRemaining / Mathf.Max(0.01f, starkDuration) * 1.6f) : 0f;
            fovPunch = Mathf.Lerp(fovPunch, 0f, 1f - Mathf.Exp(-9f * juiceDt));

            float koBoost = koCinematicActive ? 0.16f : 0f;
            float hbPulse = 0f;
            if (lowHpHeartbeatWeight > 0.01f && !introActive && !koCinematicActive)
            {
                heartbeatClock += unscaledDt * 1.35f;
                float frac = heartbeatClock - Mathf.Floor(heartbeatClock);
                float lub = Mathf.Exp(-Mathf.Pow((frac - 0.14f) / 0.055f, 2f));
                float dub = 0.72f * Mathf.Exp(-Mathf.Pow((frac - 0.30f) / 0.065f, 2f));
                hbPulse = Mathf.Clamp01(lub + dub) * Mathf.Clamp01(lowHpHeartbeatWeight);
            }
            float nextBloomI = 0.54f + impactPulse * 0.72f + shadowWorldBlend * 0.42f + koBoost * 1.1f;
            float nextBloomT = Mathf.Lerp(1.02f, 0.78f, Mathf.Max(impactPulse, shadowWorldBlend * 0.65f));
            float nextChroma = holdIntroForPrewarm ? 0.002f : Mathf.Clamp01(chromaPulse);
            float nextVig = Mathf.Clamp(0.22f + shadowWorldBlend * 0.22f + impactPulse * 0.16f + edgeFlashWeight * 0.24f + koBoost + hbPulse * 0.065f + (introSlowMoRemaining > 0f ? 0.06f : 0f), 0.18f, 0.66f);
            Color baseVigCol = hbPulse > 0.02f ? Color.Lerp(Color.black, new Color(0.68f, 0.06f, 0.08f, 1f), hbPulse * 0.58f) : Color.black;
            Color nextVigCol = Color.Lerp(baseVigCol, edgeFlashColor, Mathf.Clamp01(edgeFlashWeight * 0.68f));
            float nextSat = Mathf.Lerp(Mathf.Lerp(7f, -36f, shadowWorldBlend) - (koCinematicActive ? 10f : 0f), -72f, starkW);
            float nextCon = 13f + shadowWorldBlend * 14f + impactPulse * 10f + (koCinematicActive ? 8f : 0f) + starkW * 38f;
            float nextExp = 0.02f - shadowWorldBlend * 0.12f + impactPulse * 0.22f;

            if (bloom != null)
            {
                if (Mathf.Abs(nextBloomI - lastBloomIntensity) > 0.003f) { lastBloomIntensity = nextBloomI; bloom.intensity.Override(nextBloomI); }
                if (Mathf.Abs(nextBloomT - lastBloomThreshold) > 0.003f) { lastBloomThreshold = nextBloomT; bloom.threshold.Override(nextBloomT); }
            }
            if (chroma != null && Mathf.Abs(nextChroma - lastChroma) > 0.001f) { lastChroma = nextChroma; chroma.intensity.Override(nextChroma); }
            if (vignette != null)
            {
                if (Mathf.Abs(nextVig - lastVignette) > 0.003f) { lastVignette = nextVig; vignette.intensity.Override(nextVig); }
                if ((nextVigCol - lastVignetteColor).maxColorComponent > 0.006f) { lastVignetteColor = nextVigCol; vignette.color.Override(nextVigCol); }
            }
            if (colorAdjust != null)
            {
                if (Mathf.Abs(nextSat - lastSaturation) > 0.05f) { lastSaturation = nextSat; colorAdjust.saturation.Override(nextSat); }
                if (Mathf.Abs(nextCon - lastContrast) > 0.05f) { lastContrast = nextCon; colorAdjust.contrast.Override(nextCon); }
                if (Mathf.Abs(nextExp - lastExposure) > 0.003f) { lastExposure = nextExp; colorAdjust.postExposure.Override(nextExp); }
            }

            // 4. Camera Framing (Battle + Dramatic Focus Pull / 2-Stage KO / Dual-Spotlight Intro / 3-Phase Ultimate Orbit)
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

            // Dramatic Focus Pull during live combat (Parry / Crit / Counter / Guard Break / Throw / Impale / Chain / Shadow Art!)
            if (focusDuration > 0f && !koCinematicActive && !ultimateOrbitActive && !introActive)
            {
                float u = Mathf.Clamp01(focusElapsed / focusDuration);
                float env = Mathf.Min(1f, u * 4.5f) * Mathf.Sin((1f - u) * Mathf.PI * 0.5f);
                lookAt = Vector3.Lerp(lookAt, new Vector3(focusTargetPos.x, Mathf.Clamp(focusTargetPos.y, 0.72f, 1.48f), 0f), 0.24f * env);
                camPos.z += focusPullMeters * env;
                fov -= focusFovExtra * env;
            }

            if (koCinematicActive)
            {
                Vector3 loser = koLoserIdx == 0 ? p1 : p2;
                Vector3 winner = koWinnerIdx == 0 ? p1 : p2;
                float dir = koWinnerIdx == 0 ? 1f : -1f;
                const float stage1End = 0.90f;

                if (!koIsMatchFinish || koCinematicElapsed < stage1End)
                {
                    // Stage 1 (0..0.90s): Dramatic slow-mo collapse push onto defeated fighter!
                    float u = Mathf.Clamp01(koCinematicElapsed / Mathf.Min(stage1End, koCinematicDuration));
                    float e = 1f - Mathf.Pow(1f - Mathf.Min(1f, u * 2.4f), 3f);
                    float ang = dir * Mathf.Lerp(0.18f, 0.34f, u);
                    float koMinRad = Mathf.Clamp(Mathf.Max(3.10f, sep * 0.70f), 3.10f, 5.80f);
                    float rad = Mathf.Lerp(smoothedCamZ, koMinRad, e);
                    lookAt = Vector3.Lerp(battleLook, Vector3.Lerp(winner, loser, 0.62f) + Vector3.up * (0.86f + loser.y * 0.35f), e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, 0.94f + loser.y * 0.25f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 3.6f * e - fovPunch * 0.35f;
                }
                else
                {
                    // Stage 2 (0.90..2.25s on Match KO): Heroic 26° 3/4 Winner Victory Orbit down to 2.75m!
                    float u2 = Mathf.Clamp01((koCinematicElapsed - stage1End) / Mathf.Max(0.25f, koCinematicDuration - stage1End));
                    float e2 = u2 * u2 * (3f - 2f * u2);
                    float startRad = Mathf.Clamp(Mathf.Max(3.10f, sep * 0.70f), 3.10f, 5.80f);
                    Vector3 fromLook = Vector3.Lerp(winner, loser, 0.62f) + Vector3.up * 0.86f;
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(dir * 0.34f) * startRad, 0.94f, -Mathf.Cos(dir * 0.34f) * startRad);

                    float winAng = dir * Mathf.Lerp(0.34f, 0.46f, e2);
                    float winRad = Mathf.Lerp(startRad, 2.75f, e2);
                    Vector3 toLook = winner + Vector3.up * 1.12f;
                    Vector3 toPos = new Vector3(toLook.x + Mathf.Sin(winAng) * winRad, 1.04f, -Mathf.Cos(winAng) * winRad);
                    lookAt = Vector3.Lerp(fromLook, toLook, e2);
                    camPos = Vector3.Lerp(fromPos, toPos, e2);
                    fov = BaseFov - Mathf.Lerp(3.6f, 4.3f, e2);
                }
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
                    float rad = Mathf.Lerp(smoothedCamZ, 2.95f + Mathf.Max(0f, caster.y) * 0.42f, e);
                    lookAt = Vector3.Lerp(battleLook, caster + Vector3.up * 1.12f, e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, caster.y + 0.92f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 4.4f * e;
                }
                else if (t < 1.25f)
                {
                    float u = Mathf.Clamp01((t - 0.42f) / 0.83f);
                    float e = u * u * (3f - 2f * u);
                    float ang = ultimateDir * Mathf.Lerp(0.40f, -0.22f, e);
                    float rad = Mathf.Lerp(2.95f + Mathf.Max(0f, caster.y) * 0.42f, Mathf.Max(3.65f, sep * 0.72f), e);
                    lookAt = Vector3.Lerp(caster + Vector3.up * 1.12f, victim + Vector3.up * 1.02f, 0.65f * e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(caster.y + 0.92f, 1.06f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - Mathf.Lerp(4.4f, 2.8f, e);
                }
                else
                {
                    float u = Mathf.Clamp01((t - 1.25f) / Mathf.Max(0.1f, ultimateOrbitDuration - 1.25f));
                    float e = u * u * (3f - 2f * u);
                    float ang = -ultimateDir * 0.22f;
                    float endRad = Mathf.Max(3.65f, sep * 0.72f);
                    Vector3 endLook = Vector3.Lerp(caster + Vector3.up * 1.12f, victim + Vector3.up * 1.02f, 0.65f);
                    Vector3 fromPos = new Vector3(endLook.x + Mathf.Sin(ang) * endRad, 1.06f, -Mathf.Cos(ang) * endRad);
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

            // Phase-locked exponential directional shake (Frame 0 = 100% along strike vector `cos(0) == 1`!)
            if (shakeAmp > 0.001f)
            {
                float ageTicks = shakeAge * 60f;
                float env = shakeAmp * Mathf.Pow(0.72f, ageTicks);
                camPos.x += shakeDir.x * env * Mathf.Cos(ageTicks * 2.4f);
                camPos.y += (shakeDir.y * 0.55f + 0.45f) * env * Mathf.Sin(ageTicks * 1.9f + 0.45f) * 0.52f;
            }

            camPos.x = Mathf.Clamp(camPos.x, -5.2f, 5.2f);
            camPos.y = Mathf.Max(0.45f, camPos.y);

            MainCamera.transform.position = camPos;
            MainCamera.transform.LookAt(lookAt, Vector3.up);
            float totalRoll = rollKick + dutchRoll;
            if (Mathf.Abs(totalRoll) > 0.01f)
            {
                MainCamera.transform.Rotate(0f, 0f, totalRoll, Space.Self);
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
