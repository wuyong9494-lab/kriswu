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
        private DepthOfField depthOfField;
        private LiftGammaGain liftGammaGain;

        private static readonly int GlobalShadowWorldProp = Shader.PropertyToID("_SF4GlobalShadowWorld");
        private static readonly int FighterExposureProp = Shader.PropertyToID("_SF4FighterExposure");
        private static readonly int GlobalInkFlashProp = Shader.PropertyToID("_SF4GlobalInkFlash");

        private float shadowWorldBlend;
        private float impactPulse;
        private float chromaPulse;
        private float shakeAmp;
        private float shakeAge;
        private Vector2 cutKick;
        private float cutAge;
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

        // Zero-cost colored screen-edge flash + dramatic orbital focus pull state
        private float edgeFlashWeight;
        private Color edgeFlashColor = Color.black;
        private float focusElapsed;
        private float focusDuration;
        private float focusPullMeters;
        private float focusFovExtra;
        private float focusYawRad;
        private Vector3 focusTargetPos;

        private float ultimateFreezeRemaining;
        private bool ultimateOrbitActive;
        public bool IsUltimateOrbitActive => ultimateOrbitActive;
        private float ultimateOrbitElapsed;
        private float ultimateOrbitDuration = 1.68f;
        private int ultimateCasterIdx;
        private float ultimateDir = 1f;
        // GOTY Sprint 2 — 1.20s 3-Cut Cinematic Deathblow Camera & Standoff Letterbox Framing
        private bool executionCinematicActive;
        private float executionCinematicElapsed;
        private float executionCinematicDuration = 1.20f;
        private Vector3 executionFocusPt;
        private float executionDir = 1f;
        private bool standoffCameraActive;
        private float standoffTension01;
        public bool IsExecutionCinematicActive => executionCinematicActive;
        public bool IsStandoffCameraActive => standoffCameraActive;
        public bool IsCinematicLetterboxActive => ultimateOrbitActive || executionCinematicActive || standoffCameraActive;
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

        private float smoothedCamZ = 5.15f;
        private Vector3 smoothedFocus = new Vector3(0f, 1.04f, 0f);
        private const float BaseFov = 37.6f;

        private float lastBloomIntensity = -1f;
        private float lastBloomThreshold = -1f;
        private float lastChroma = -1f;
        private float lastVignette = -1f;
        private Color lastVignetteColor = new Color(-1f, -1f, -1f, 1f);
        private float lastSaturation = -999f;
        private float lastContrast = -999f;
        private float lastExposure = -999f;
        private float lastDofStart = -1f;
        private float lastGlobalShadowWorld = -1f;
        private float lastGlobalInkFlash = -1f;
        private float lastKeySunIntensity = -1f;

        private Light keySunLight;
        private float baseKeySunIntensity = 1.78f;
        private const float LobbyExposure = 0.06f; // DuelFighterLook.exposure
        private const float StageSaturation = 2f;
        private const float StageContrast = 8f;
        private float stageBaseExposure = -0.06f;
        private float smoothedLethalTension;

        public void Initialize(Camera cam)
        {
            MainCamera = cam;
            MainCamera.fieldOfView = BaseFov;
            MainCamera.allowHDR = true;
            MainCamera.allowMSAA = true;

            var camData = MainCamera.GetUniversalAdditionalCameraData();
            camData.renderPostProcessing = true;
            // Tier and frame-rate selection follow camera initialisation.
            camData.antialiasing = AntialiasingMode.None;

            Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);
            lastGlobalShadowWorld = 0f;
            Shader.SetGlobalFloat(GlobalInkFlashProp, 0f);
            lastGlobalInkFlash = 0f;

            var volGo = new GameObject("SF4_URP_GlobalVolume");
            volGo.transform.SetParent(transform, false);
            postVolume = volGo.AddComponent<Volume>();
            postVolume.isGlobal = true;
            postVolume.priority = 10f;

            var profile = ScriptableObject.CreateInstance<VolumeProfile>();
            tonemapping = profile.Add<Tonemapping>(true);
            tonemapping.mode.Override(TonemappingMode.ACES);

            bloom = profile.Add<Bloom>(true);
            bloom.threshold.Override(1.28f);
            bloom.intensity.Override(0.36f);
            bloom.scatter.Override(0.60f);
            bloom.highQualityFiltering.Override(false);
            bloom.maxIterations.Override(3);

            depthOfField = profile.Add<DepthOfField>(false);
            depthOfField.active = false;
            depthOfField.mode.Override(DepthOfFieldMode.Gaussian);
            depthOfField.gaussianStart.Override(6.8f);
            depthOfField.gaussianEnd.Override(14.5f);
            depthOfField.gaussianMaxRadius.Override(0.78f);
            depthOfField.highQualitySampling.Override(false);

            chroma = profile.Add<ChromaticAberration>(true);
            chroma.intensity.Override(0f);

            vignette = profile.Add<Vignette>(true);
            vignette.intensity.Override(0.16f);
            vignette.smoothness.Override(0.52f);
            vignette.color.Override(Color.black);

            splitToning = profile.Add<SplitToning>(true);
            splitToning.shadows.Override(new Color(0.40f, 0.48f, 0.64f, 1f));
            splitToning.highlights.Override(new Color(0.76f, 0.64f, 0.50f, 1f));
            splitToning.balance.Override(-4f);

            liftGammaGain = profile.Add<LiftGammaGain>(true);
            liftGammaGain.lift.Override(new Vector4(0.99f, 1.00f, 1.02f, 0.000f));
            liftGammaGain.gamma.Override(new Vector4(1.00f, 1.00f, 1.00f, 0.000f));
            liftGammaGain.gain.Override(new Vector4(1.02f, 1.01f, 0.98f, 0.000f));

            colorAdjust = profile.Add<ColorAdjustments>(true);
            ApplyNeutralGrade();

            postVolume.sharedProfile = profile;
        }

        /// <summary>Live 4-tier mobile graphics quality control driven by Swift Settings & thermal state (0=ThermalSafe .. 3=Ultra).</summary>
        public void ApplyGraphicsTier(int tier, int targetFps = 60)
        {
            int t = Mathf.Clamp(tier, 0, 3);
            if (bloom != null)
            {
                // Fast Kawase/bilinear Bloom stays visually crisp at 1/3 the mobile GPU fragment cost.
                bloom.highQualityFiltering.Override(false);
                bloom.maxIterations.Override(t >= 3 ? 4 : 3);
            }
            if (depthOfField != null)
            {
                // Keep Gaussian DoF disabled on mobile so URP never allocates or resolves a full-scene Depth texture.
                depthOfField.active = false;
            }
            if (MainCamera != null)
            {
                MainCamera.allowMSAA = (t >= 2);
                // MSAA resolves geometry. At 60 Hz the final colour pass also
                // filters thin specular lines and leaf cutouts inside triangles.
                // No history buffer or jitter on turns. The native HUD is separate.
                MainCamera.GetUniversalAdditionalCameraData().antialiasing = t >= 2 && targetFps == 60
                    ? AntialiasingMode.FastApproximateAntialiasing
                    : AntialiasingMode.None;
            }
        }

        public void ApplyStageColorGrading(StageThemeId theme)
        {
            if (splitToning == null || liftGammaGain == null) return;
            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    stageBaseExposure = -0.08f;
                    splitToning.shadows.Override(new Color(0.435f, 0.48f, 0.55f, 1f));
                    splitToning.highlights.Override(new Color(0.71f, 0.63f, 0.51f, 1f));
                    splitToning.balance.Override(-12f);
                    liftGammaGain.lift.Override(new Vector4(1f, 1f, 1.012f, 0.000f));
                    liftGammaGain.gamma.Override(new Vector4(1.02f, 1f, 1f, 0.000f));
                    liftGammaGain.gain.Override(new Vector4(0.98f, 1.01f, 1.03f, 0.000f));
                    break;
                case StageThemeId.CrimsonCliff:
                    stageBaseExposure = -0.02f;
                    splitToning.shadows.Override(new Color(0.36f, 0.34f, 0.48f, 1f));
                    splitToning.highlights.Override(new Color(0.78f, 0.63f, 0.48f, 1f));
                    splitToning.balance.Override(2f);
                    liftGammaGain.lift.Override(new Vector4(1.00f, 0.99f, 1.02f, 0.000f));
                    liftGammaGain.gamma.Override(new Vector4(1.01f, 1.00f, 0.99f, 0.000f));
                    liftGammaGain.gain.Override(new Vector4(1.03f, 1.00f, 0.96f, 0.000f));
                    break;
                case StageThemeId.FrostBridge:
                    stageBaseExposure = -0.20f;
                    splitToning.shadows.Override(new Color(0.41f, 0.46f, 0.56f, 1f));
                    splitToning.highlights.Override(new Color(0.80f, 0.85f, 0.92f, 1f));
                    splitToning.balance.Override(-12f);
                    liftGammaGain.lift.Override(new Vector4(0.98f, 1.00f, 1.04f, 0.000f));
                    liftGammaGain.gamma.Override(new Vector4(0.99f, 1.00f, 1.02f, 0.000f));
                    liftGammaGain.gain.Override(new Vector4(0.99f, 1.00f, 1.03f, 0.000f));
                    break;
                default: // Sanctuary autumn golden hour (Goldilocks balanced Ghost of Tsushima contrast & warmth!)
                    stageBaseExposure = -0.06f;
                    splitToning.shadows.Override(new Color(0.40f, 0.48f, 0.64f, 1f));
                    splitToning.highlights.Override(new Color(0.76f, 0.64f, 0.50f, 1f));
                    splitToning.balance.Override(-4f);
                    liftGammaGain.lift.Override(new Vector4(0.99f, 1.00f, 1.02f, 0.000f));
                    liftGammaGain.gamma.Override(new Vector4(1.00f, 1.00f, 1.00f, 0.000f));
                    liftGammaGain.gain.Override(new Vector4(1.02f, 1.01f, 0.97f, 0.000f));
                    break;
            }
            ApplyNeutralGrade();
        }

        private void ApplyNeutralGrade()
        {
            if (colorAdjust == null) return;
            lastExposure = stageBaseExposure;
            lastSaturation = StageSaturation;
            lastContrast = StageContrast;
            colorAdjust.postExposure.Override(lastExposure);
            colorAdjust.saturation.Override(lastSaturation);
            colorAdjust.contrast.Override(lastContrast);
            // EVs compose multiplicatively in linear light. Compensate only the
            // baseline, never the temporary exposure from clashes or Shadow World.
            Shader.SetGlobalFloat(FighterExposureProp, Mathf.Pow(2f, LobbyExposure - stageBaseExposure) - 1f);
        }

        public void SetDepthOfFieldForCameraDistance(float camDistToFighters)
        {
            if (depthOfField == null || !depthOfField.active) return;
            float startDist = Mathf.Clamp(camDistToFighters + 1.65f, 2.4f, 12.5f);
            if (Mathf.Abs(startDist - lastDofStart) > 0.08f)
            {
                lastDofStart = startDist;
                depthOfField.gaussianStart.Override(startDist);
                depthOfField.gaussianEnd.Override(startDist + 7.2f);
            }
        }

        public void SetKeySunLight(Light sun, float baseIntensity)
        {
            keySunLight = sun;
            baseKeySunIntensity = Mathf.Max(0.2f, baseIntensity);
            lastKeySunIntensity = -1f;
        }

        public void ResetAllTransientState()
        {
            cutKick = Vector2.zero;
            introActive = false;
            introElapsed = 0f;
            koCinematicActive = false;
            koIsMatchFinish = false;
            koCinematicElapsed = 0f;
            koExitBlendRemaining = 0f;
            ultimateOrbitActive = false;
            ultimateFreezeRemaining = 0f;
            executionCinematicActive = false;
            executionCinematicElapsed = 0f;
            standoffCameraActive = false;
            standoffTension01 = 0f;
            slowMoRemaining = 0f;
            slowMoScale = 0.22f;
            smoothedLethalTension = 0f;
            introSlowMoRemaining = 0f;
            SimulationTimeScale = 1f;
            IntroTimeScale = 1f;
            shadowWorldBlend = 0f;
            Shader.SetGlobalFloat(GlobalShadowWorldProp, 0f);
            lastGlobalShadowWorld = 0f;
            Shader.SetGlobalFloat(GlobalInkFlashProp, 0f);
            lastGlobalInkFlash = 0f;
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
            focusYawRad = 0f;
            smoothedCamZ = 5.15f;
            smoothedFocus = new Vector3(0f, 1.04f, 0f);
            ActiveBanner = "";
            if (bloom != null) { lastBloomIntensity = 0.50f; bloom.intensity.Override(0.50f); lastBloomThreshold = 1.02f; bloom.threshold.Override(1.02f); }
            if (chroma != null) { lastChroma = 0f; chroma.intensity.Override(0f); }
            if (vignette != null) { lastVignette = 0.14f; vignette.intensity.Override(0.14f); lastVignetteColor = Color.black; vignette.color.Override(Color.black); }
            ApplyNeutralGrade();
            lastDofStart = -1f;
            SetDepthOfFieldForCameraDistance(smoothedCamZ);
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

        public void TriggerImpact(Vector2 dir, bool heavy, bool isCritOrCounter, bool isBlock = false,
            Color? edgeTint = null, bool courtCut = false)
        {
            if (courtCut && !isBlock && !isCritOrCounter)
            {
                // One stroke along the contact direction. No RGB split on a plain cut.
                cutKick = dir.normalized * (heavy ? 1f : .5f);
                cutAge = 0f;
            }
            else
            {
                cutKick = Vector2.zero;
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
                chromaPulse = Mathf.Max(chromaPulse, isBlock ? 0.10f : (isCritOrCounter ? 0.74f : (heavy ? 0.46f : 0.18f)));
            }
            impactPulse = Mathf.Max(impactPulse, isBlock ? 0.22f : (isCritOrCounter ? 0.95f : (heavy ? 0.68f : 0.34f)));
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
            float flashStrength = 0.78f,
            float orbitalYawDeg = 0f)
        {
            focusTargetPos = targetPos;
            focusElapsed = 0f;
            focusDuration = Mathf.Max(0.16f, zoomDurationSec);
            focusPullMeters = Mathf.Clamp(pullMeters * 1.45f, 0.24f, 1.55f);
            focusFovExtra = Mathf.Clamp(fovExtraDeg * 1.15f, 0f, 5.2f);
            float autoYawDeg = Mathf.Abs(orbitalYawDeg) > 0.1f
                ? orbitalYawDeg
                : (pullMeters >= 0.30f ? (targetPos.x >= 0f ? 15f : -15f) : (targetPos.x >= 0f ? 8f : -8f));
            focusYawRad = Mathf.Clamp(autoYawDeg, -34f, 34f) * Mathf.Deg2Rad;

            edgeFlashColor = edgeTint;
            edgeFlashWeight = Mathf.Max(edgeFlashWeight, Mathf.Clamp01(flashStrength));
            impactPulse = Mathf.Max(impactPulse, Mathf.Clamp01(flashStrength * 0.92f));
            chromaPulse = Mathf.Max(chromaPulse, Mathf.Clamp01(flashStrength * 0.68f));

            if (slowDurationSec > 0.01f)
            {
                float clampedScale = Mathf.Clamp(targetSlowScale, 0.20f, 0.65f);
                if (slowMoRemaining <= 0f || clampedScale < slowMoScale)
                {
                    slowMoScale = clampedScale;
                }
                slowMoRemaining = Mathf.Max(slowMoRemaining, slowDurationSec);
            }
        }

        /// <summary>
        /// ABD Pillar B: Kurosawa Sumi-e Rice-Paper & Vermilion Ink Flash (`水墨朱砂一闪`) —
        /// snaps the arena into stark monochrome woodblock + glowing vermilion warrior silhouettes & blade trails!
        /// </summary>
        public void TriggerStarkFrame(float dirSign, float durationSec = 0.24f)
        {
            starkDuration = Mathf.Clamp(durationSec, 0.10f, 0.46f);
            starkRemaining = starkDuration;
            dutchRoll = (dirSign >= 0f ? 1f : -1f) * 4.2f;
            impactPulse = Mathf.Max(impactPulse, 0.68f);
        }

        /// <summary>
        /// ABD Pillar B Ghost of Tsushima Rift Deathblow ("架势崩解 · 水墨一闪处决"):
        /// 0.60s 3-Cut 2.35:1 Cinematic Camera synchronized with 0.48s slow-mo + 0.42s Kurosawa Sumi-e Vermilion Flash!
        /// </summary>
        public void TriggerRiftExecution(Vector3 focusPt, float dirSign)
        {
            RiftExecutionCount++;
            executionCinematicActive = true;
            executionCinematicElapsed = 0f;
            executionCinematicDuration = 0.60f;
            executionFocusPt = focusPt;
            executionDir = dirSign >= 0f ? 1f : -1f;
            starkDuration = 0.42f;
            starkRemaining = 0.42f;
            dutchRoll = executionDir * 5.2f;
            shakeDir = new Vector2(executionDir, 0.25f).normalized;
            shakeAmp = 0.24f;
            shakeAge = 0f;
            fovPunch = Mathf.Max(fovPunch, 4.2f);
            TriggerDramaticFocus(
                focusPt,
                zoomDurationSec: 0.56f,
                pullMeters: 0.92f,
                fovExtraDeg: 4.0f,
                slowDurationSec: 0.48f,
                targetSlowScale: 0.22f,
                edgeTint: new Color(1.0f, 0.22f, 0.14f, 1f),
                flashStrength: 0.94f,
                orbitalYawDeg: executionDir * 24f);
        }

        public void SetStandoffCameraActive(bool active, float tension01 = 0f)
        {
            standoffCameraActive = active;
            standoffTension01 = active ? Mathf.Clamp01(tension01) : 0f;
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
            float lowHpHeartbeatWeight = 0f,
            float lethalDuelTension = 0f)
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

            if (executionCinematicActive)
            {
                executionCinematicElapsed += unscaledDt;
                if (executionCinematicElapsed >= executionCinematicDuration)
                {
                    executionCinematicActive = false;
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

            // 3. Drive live URP Global Volume + High-Contrast Shadow-World Stage Plunge (keySun -> 34%!)
            float targetShadow = (shadowWorldActive || ultimateOrbitActive) ? 1f : 0f;
            shadowWorldBlend = Mathf.Lerp(shadowWorldBlend, targetShadow, 1f - Mathf.Exp(-9f * unscaledDt));
            float targetLethal = (!introActive && !koCinematicActive) ? Mathf.Clamp01(lethalDuelTension) : 0f;
            smoothedLethalTension = Mathf.Lerp(smoothedLethalTension, targetLethal, 1f - Mathf.Exp(-3.5f * unscaledDt));
            if (Mathf.Abs(shadowWorldBlend - lastGlobalShadowWorld) > 0.002f)
            {
                lastGlobalShadowWorld = shadowWorldBlend;
                Shader.SetGlobalFloat(GlobalShadowWorldProp, shadowWorldBlend);
            }
            if (keySunLight != null)
            {
                // Crisp 48% sun floor in Shadow World: moody dramatic indigo stage where glowing steel & heroes pop cleanly without crushed blacks!
                float targetSun = Mathf.Lerp(baseKeySunIntensity, baseKeySunIntensity * 0.48f, shadowWorldBlend);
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
            float starkProgress = starkRemaining > 0f ? Mathf.Clamp01(starkRemaining / Mathf.Max(0.01f, starkDuration)) : 0f;
            float starkW = Mathf.Clamp01(starkProgress * 1.65f); // crisp Kurosawa rice-paper plateau, then organic fadeout
            float inkFlashW = Mathf.SmoothStep(0f, 1f, starkW);
            if (Mathf.Abs(inkFlashW - lastGlobalInkFlash) > 0.004f)
            {
                lastGlobalInkFlash = inkFlashW;
                Shader.SetGlobalFloat(GlobalInkFlashProp, inkFlashW);
            }
            fovPunch = Mathf.Lerp(fovPunch, 0f, 1f - Mathf.Exp(-9f * juiceDt));

            float koBoost = koCinematicActive ? 0.14f : 0f;
            float hbPulse = 0f;
            if (lowHpHeartbeatWeight > 0.01f && !introActive && !koCinematicActive)
            {
                heartbeatClock += unscaledDt * 1.35f;
                float frac = heartbeatClock - Mathf.Floor(heartbeatClock);
                float lub = Mathf.Exp(-Mathf.Pow((frac - 0.14f) / 0.055f, 2f));
                float dub = 0.72f * Mathf.Exp(-Mathf.Pow((frac - 0.30f) / 0.065f, 2f));
                hbPulse = Mathf.Clamp01(lub + dub) * Mathf.Clamp01(lowHpHeartbeatWeight);
            }
            float nextBloomI = 0.36f + impactPulse * 0.62f + shadowWorldBlend * 0.34f + koBoost * 0.90f + inkFlashW * 0.42f;
            float nextBloomT = Mathf.Lerp(1.28f, 0.90f, Mathf.Max(impactPulse, Mathf.Max(shadowWorldBlend * 0.60f, inkFlashW * 0.78f)));
            float nextChroma = holdIntroForPrewarm ? 0.002f : Mathf.Clamp01(chromaPulse + inkFlashW * 0.28f);
            float nextVig = Mathf.Clamp(0.16f + shadowWorldBlend * 0.12f + impactPulse * 0.12f + edgeFlashWeight * 0.20f + inkFlashW * 0.22f + koBoost + hbPulse * 0.065f + smoothedLethalTension * 0.035f + (introSlowMoRemaining > 0f ? 0.04f : 0f) + (standoffCameraActive ? 0.08f : 0f), 0.14f, 0.58f);
            Color baseVigCol = hbPulse > 0.02f ? Color.Lerp(Color.black, new Color(0.68f, 0.06f, 0.08f, 1f), hbPulse * 0.58f) : Color.black;
            Color inkVigCol = Color.Lerp(baseVigCol, new Color(0.82f, 0.08f, 0.05f, 1f), inkFlashW * 0.80f);
            Color nextVigCol = Color.Lerp(inkVigCol, edgeFlashColor, Mathf.Clamp01(edgeFlashWeight * 0.68f));
            float nextSat = Mathf.Lerp(Mathf.Lerp(StageSaturation, -30f, shadowWorldBlend) - (koCinematicActive ? 8f : 0f), -96f, starkW);
            float nextCon = StageContrast + shadowWorldBlend * 10f + impactPulse * 8f + (koCinematicActive ? 6f : 0f) + smoothedLethalTension * 2.5f + starkW * 58f;
            float nextExp = stageBaseExposure - shadowWorldBlend * 0.04f + impactPulse * 0.12f + inkFlashW * 0.10f;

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

            // 4. Camera Framing (Battle + 3-Cut Deathblow / Standoff / Focus Pull / 2-Stage KO / Intro / Ultimate)
            UpdateCamera(unscaledDt, p1Pos, p1Facing, p1Hero, p2Pos, p2Facing, p2Hero);
        }

        private SF4FighterController frameLeft, frameRight;

        public void SetFighterFraming(SF4FighterController p1, SF4FighterController p2)
        {
            frameLeft = p1;
            frameRight = p2;
            RenderPipelineManager.beginCameraRendering -= ProtectFinalPose;
            RenderPipelineManager.beginCameraRendering += ProtectFinalPose;
        }

        private bool frameCourt;
        private Vector3 trackedPosition;

        // Check final IK in camera-local metres. Rebalance empty space
        // above and below the duel before pulling back. A single high tip
        // must not produce a large dolly when room remains at the feet.
        private void ProtectFinalPose(ScriptableRenderContext context, Camera cam) => FitFinalPose(cam);
#if UNITY_EDITOR
        // Batch mode doesn't render every frame. Sample the same camera fit
        // at the end of each simulated pose, even between captured images.
        public void FitFinalPoseForCapture() => FitFinalPose(MainCamera);
#endif
        private void FitFinalPose(Camera cam)
        {
            if (!frameCourt || cam != MainCamera || cam.transform.position != trackedPosition ||
                frameLeft == null || frameRight == null) return;
            float half = Mathf.Tan(cam.fieldOfView * .5f * Mathf.Deg2Rad) * .976f;
            var local = cam.transform.worldToLocalMatrix;
            float horizontal = Mathf.Max(1f, cam.aspect) * half;
            float top = -100f, bottom = -100f, sides = 0f;
            FitFighter(frameLeft, local, half, horizontal, ref top, ref bottom, ref sides);
            FitFighter(frameRight, local, half, horizontal, ref top, ref bottom, ref sides);
            float extra = Mathf.Max(sides, (top + bottom) * .5f);
            float vertical = (Mathf.Max(top - extra, 0f) - Mathf.Max(bottom - extra, 0f)) * half;
            if (extra < .001f && Mathf.Abs(vertical) < .001f) return;
            extra = Mathf.Min(extra, 2.8f);
            cam.transform.position += cam.transform.up * Mathf.Clamp(vertical, -.25f, .25f)
                - cam.transform.forward * extra;
            smoothedCamZ = Mathf.Max(smoothedCamZ, Mathf.Abs(cam.transform.position.z));
        }

        private static void FitFighter(SF4FighterController fighter, Matrix4x4 local, float half,
            float horizontal, ref float top, ref float bottom, ref float sides)
        {
            fighter.SampleCrossing(out var grip, out var tip);
            var a = local.MultiplyPoint3x4(grip);
            var b = local.MultiplyPoint3x4(tip);
            var foot = local.MultiplyPoint3x4(fighter.transform.position);
            var head = local.MultiplyPoint3x4(fighter.HeadTransform != null ?
                fighter.HeadTransform.position : fighter.transform.position + Vector3.up * 1.65f);
            top = Mathf.Max(top, Mathf.Max(a.y / half - a.z, b.y / half - b.z));
            top = Mathf.Max(top, (head.y + .22f) / half - head.z);
            bottom = Mathf.Max(bottom, -foot.y / half - foot.z);
            sides = Mathf.Max(sides, Mathf.Max(Mathf.Abs(a.x) / horizontal - a.z, Mathf.Abs(b.x) / horizontal - b.z));
        }

        // Project the previous pose's blade into the fight plane. A point
        // directed at the lens occupies more height than a distant point.
        // Sampling socket transforms is allocation free and never writes a pose.
        private static float BladeCeiling(SF4FighterController fighter, float halfTan)
        {
            fighter.SampleCrossing(out var grip, out var tip);
            float height = Mathf.Max(grip.y - halfTan * grip.z, tip.y - halfTan * tip.z);
            // Reserve space during the lift, before the tall end pose is visible.
            if (fighter.Hero == HeroId.WuYong)
            {
                if (fighter.IsGuarding || fighter.CatchTicks > 0) height = Mathf.Max(height, 3.15f);
                // Projected high points measured from both sides of the rig.
                // Ease out during startup, before the arc or recovery arrives.
                if (fighter.CurrentMove == MoveId.KickUp && fighter.MoveAge < 22)
                    height = Mathf.Max(height, 4.23f);
                if (fighter.CurrentMove == MoveId.WeaponForward &&
                    fighter.MoveAge >= SF4HeroCatalog.FrameData(fighter.Hero, fighter.CurrentMove).TotalDuration - 14)
                    height = Mathf.Max(height, 3.19f);
            }
            return height;
        }

        private static bool NeedsSweepRoom(SF4FighterController fighter)
        {
            if (fighter.Hero != HeroId.WuYong ||
                (fighter.CurrentMove != MoveId.WeaponUp && fighter.CurrentMove != MoveId.Heavy))
                return false;
            var data = SF4HeroCatalog.FrameData(fighter.Hero, fighter.CurrentMove,
                fighter.IsBeastForm, fighter.MoveChargeTicks);
            return fighter.MoveAge >= data.startup - 5 && fighter.MoveAge <= data.startup + 15;
        }

        private void UpdateCamera(float dt, Vector3 p1, float f1, HeroId h1, Vector3 p2, float f2, HeroId h2)
        {
            if (MainCamera == null) return;

            float sep = Mathf.Abs(p1.x - p2.x);
            float maxAir = Mathf.Max(p1.y, p2.y);
            float aspect = Mathf.Clamp(MainCamera.aspect, 1.25f, 2.35f);
            float halfTanV = Mathf.Tan(BaseFov * 0.5f * Mathf.Deg2Rad);
            bool court = frameLeft != null && frameRight != null && frameLeft.UseCourtGuard &&
                !introActive && !koCinematicActive && !ultimateOrbitActive && !executionCinematicActive &&
                !standoffCameraActive && koExitBlendRemaining <= 0f;
            bool longGuard = h1 == HeroId.WuYong || h2 == HeroId.WuYong;
            float baseZ = 5.05f + Mathf.Max(0f, sep - 1.3f) * .34f + maxAir * .95f - smoothedLethalTension * .24f;
            if (longGuard) baseZ = Mathf.Max(baseZ, 5.62f + maxAir * .95f);
            float margin = 1.38f;
            float ceiling = 0f;
            if (court)
            {
                // Keep close exchanges large on both wide phones and 16:9.
                // Distance between roots, rather than a fixed device width,
                // drives the pullback as the duel opens up.
                // A long blade can sweep outwards on the second tick of an
                // attack. Open up with the fighters before the wind-up begins.
                margin = Mathf.SmoothStep(1.14f, 1.62f, Mathf.InverseLerp(3.25f, 4f, sep));
                baseZ = (longGuard ? 4.66f : 4.32f) + Mathf.Max(0f, sep - 3.05f) * .27f + maxAir * .98f
                    - smoothedLethalTension * .12f;
                ceiling = Mathf.Max(BladeCeiling(frameLeft, halfTanV), BladeCeiling(frameRight, halfTanV));
                baseZ = Mathf.Max(baseZ, (ceiling + .10f) / (1.85f * halfTanV));
            }

            float minZForAspect = (sep * .5f + margin) / Mathf.Max(.32f, halfTanV * aspect);
            // Lateral extent of the slash and the opponent's recoil, measured
            // on both sides. Wider phones already have room at the base zoom.
            if (court && (NeedsSweepRoom(frameLeft) || NeedsSweepRoom(frameRight)))
                minZForAspect = Mathf.Max(minZForAspect, 3.10f / (halfTanV * aspect));
            float targetZ = Mathf.Clamp(Mathf.Max(baseZ, minZForAspect), court ? 4.2f : 4.45f, 10.6f);
            float speed = targetZ > smoothedCamZ ? (court ? 16f : 12f) : (court ? 4.5f : 6f);
            float nextZ = Mathf.Lerp(smoothedCamZ, targetZ, 1f - Mathf.Exp(-speed * dt));
            smoothedCamZ = court ? Mathf.Min(nextZ, smoothedCamZ + 7.8f * dt) : nextZ;
            float lookY = (longGuard ? 1.30f : 1.04f) + maxAir * .52f;
            if (court)
            {
                // Leave a strip of ground below the fighters and handle a
                // sudden upward arc by tilting a little before zoom catches up.
                float halfHeight = halfTanV * smoothedCamZ;
                lookY = Mathf.Min(.837f * halfHeight, 1.54f + maxAir * .52f);
                lookY = Mathf.Max(lookY, Mathf.Min(.883f * halfHeight, ceiling + .06f - halfHeight));
            }
            Vector3 battleLook = new Vector3((p1.x + p2.x) * .5f, lookY, 0f);
            smoothedFocus = Vector3.Lerp(smoothedFocus, battleLook, 1f - Mathf.Exp(-11f * dt));
            if (court && smoothedFocus.y < lookY) smoothedFocus.y = Mathf.MoveTowards(smoothedFocus.y, lookY, 2f * dt);
            Vector3 battlePos = new Vector3(smoothedFocus.x * .86f, 1f + (smoothedCamZ - 5.05f) * .07f + maxAir * .48f, -smoothedCamZ);

            Vector3 camPos = battlePos;
            Vector3 lookAt = smoothedFocus;
            float fov = BaseFov - fovPunch;

            // GOTY Sprint 2: Crisp 0.60s 3-Cut Cinematic Deathblow synchronized with 0.48s slow-mo (zero wild orbit during live play!)
            if (executionCinematicActive && !koCinematicActive && !ultimateOrbitActive && !introActive)
            {
                float t = executionCinematicElapsed;
                Vector3 center = new Vector3(executionFocusPt.x, Mathf.Clamp(executionFocusPt.y, 0.84f, 1.38f), 0f);
                if (t < 0.18f)
                {
                    float e = 1f - Mathf.Pow(1f - Mathf.Clamp01(t / 0.18f), 3f);
                    float ang = executionDir * 0.42f * e;
                    float rad = Mathf.Lerp(smoothedCamZ, 2.55f, e);
                    lookAt = Vector3.Lerp(battleLook, center + Vector3.up * 0.14f, e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, 0.84f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 5.2f * e - fovPunch * 0.35f;
                }
                else if (t < 0.44f)
                {
                    float u = Mathf.Clamp01((t - 0.18f) / 0.26f);
                    float e = u * u * (3f - 2f * u);
                    float ang = executionDir * Mathf.Lerp(0.42f, -0.28f, e);
                    float rad = Mathf.Lerp(2.55f, Mathf.Max(3.65f, sep * 0.72f), e);
                    lookAt = Vector3.Lerp(center + Vector3.up * 0.14f, battleLook, 0.45f * e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(0.84f, 0.92f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - Mathf.Lerp(5.2f, 2.2f, e);
                }
                else
                {
                    float u = Mathf.Clamp01((t - 0.44f) / Mathf.Max(0.08f, executionCinematicDuration - 0.44f));
                    float e = u * u * (3f - 2f * u);
                    float ang = -executionDir * 0.28f;
                    float endRad = Mathf.Max(3.65f, sep * 0.72f);
                    Vector3 fromLook = Vector3.Lerp(center + Vector3.up * 0.14f, battleLook, 0.45f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(ang) * endRad, 0.92f, -Mathf.Cos(ang) * endRad);
                    lookAt = Vector3.Lerp(fromLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 2.2f * (1f - e);
                }
            }
            // GOTY Sprint 3: Kurosawa Opening Standoff Duel low-angle silhouette framing!
            else if (standoffCameraActive && !koCinematicActive && !ultimateOrbitActive && !introActive)
            {
                float rad = Mathf.Lerp(4.45f, 3.65f, standoffTension01);
                float ang = Mathf.Lerp(0.24f, 0.12f, standoffTension01);
                lookAt = new Vector3((p1.x + p2.x) * 0.5f, 1.06f, 0f);
                camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, 0.78f, -Mathf.Cos(ang) * rad);
                fov = BaseFov - Mathf.Lerp(2.4f, 5.2f, standoffTension01);
            }
            // Dramatic Focus Pull + Orbital Yaw Swing during live combat (Parry / Crit / Counter / Guard Break / Throw!)
            else if (focusDuration > 0f && !koCinematicActive && !ultimateOrbitActive && !introActive)
            {
                float u = Mathf.Clamp01(focusElapsed / focusDuration);
                float env = Mathf.Min(1f, u * 4.8f) * Mathf.Sin((1f - u) * Mathf.PI * 0.5f);
                lookAt = Vector3.Lerp(lookAt, new Vector3(focusTargetPos.x, Mathf.Clamp(focusTargetPos.y, 0.72f, 1.48f), 0f), 0.32f * env);
                if (Mathf.Abs(focusYawRad) > 0.001f)
                {
                    float baseDist = Mathf.Max(2.20f, Mathf.Abs(camPos.z) - focusPullMeters * env);
                    float ang = focusYawRad * env;
                    camPos.x = lookAt.x + Mathf.Sin(ang) * baseDist;
                    camPos.z = lookAt.z - Mathf.Cos(ang) * baseDist;
                    camPos.y = Mathf.Lerp(camPos.y, Mathf.Max(0.84f, focusTargetPos.y - 0.14f), 0.35f * env);
                }
                else
                {
                    camPos.z += focusPullMeters * env;
                }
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
                    float ang = dir * Mathf.Lerp(0.20f, 0.38f, u);
                    float koMinRad = Mathf.Clamp(Mathf.Max(2.95f, sep * 0.68f), 2.95f, 5.60f);
                    float rad = Mathf.Lerp(smoothedCamZ, koMinRad, e);
                    lookAt = Vector3.Lerp(battleLook, Vector3.Lerp(winner, loser, 0.62f) + Vector3.up * (0.86f + loser.y * 0.35f), e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, 0.88f + loser.y * 0.25f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 4.2f * e - fovPunch * 0.35f;
                }
                else
                {
                    // Stage 2 (0.90..2.25s on Match KO): Heroic 28° 3/4 Winner Victory Orbit down to 2.55m!
                    float u2 = Mathf.Clamp01((koCinematicElapsed - stage1End) / Mathf.Max(0.25f, koCinematicDuration - stage1End));
                    float e2 = u2 * u2 * (3f - 2f * u2);
                    float startRad = Mathf.Clamp(Mathf.Max(2.95f, sep * 0.68f), 2.95f, 5.60f);
                    Vector3 fromLook = Vector3.Lerp(winner, loser, 0.62f) + Vector3.up * 0.86f;
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(dir * 0.38f) * startRad, 0.88f, -Mathf.Cos(dir * 0.38f) * startRad);

                    float winAng = dir * Mathf.Lerp(0.38f, 0.50f, e2);
                    float winRad = Mathf.Lerp(startRad, 2.55f, e2);
                    Vector3 toLook = winner + Vector3.up * 1.18f;
                    Vector3 toPos = new Vector3(toLook.x + Mathf.Sin(winAng) * winRad, 0.96f, -Mathf.Cos(winAng) * winRad);
                    lookAt = Vector3.Lerp(fromLook, toLook, e2);
                    camPos = Vector3.Lerp(fromPos, toPos, e2);
                    fov = BaseFov - Mathf.Lerp(4.2f, 5.0f, e2);
                }
            }
            else if (ultimateOrbitActive)
            {
                Vector3 caster = ultimateCasterIdx == 0 ? p1 : p2;
                Vector3 victim = ultimateCasterIdx == 0 ? p2 : p1;
                float t = ultimateOrbitElapsed;
                if (t < 0.42f)
                {
                    // Shot 1: Tight heroic low-angle Kurosawa portrait close-up (`2.15m`, 29° flank)!
                    float e = 1f - Mathf.Pow(1f - Mathf.Clamp01(t / 0.42f), 3f);
                    float ang = ultimateDir * 0.50f * e;
                    float rad = Mathf.Lerp(smoothedCamZ, 2.15f + Mathf.Max(0f, caster.y) * 0.38f, e);
                    lookAt = Vector3.Lerp(battleLook, caster + Vector3.up * 1.24f, e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(battlePos.y, caster.y + 0.88f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 6.0f * e;
                }
                else if (t < 1.25f)
                {
                    // Shot 2: Sweeping counter-orbit across the strike plane onto victim!
                    float u = Mathf.Clamp01((t - 0.42f) / 0.83f);
                    float e = u * u * (3f - 2f * u);
                    float ang = ultimateDir * Mathf.Lerp(0.50f, -0.28f, e);
                    float rad = Mathf.Lerp(2.15f + Mathf.Max(0f, caster.y) * 0.38f, Mathf.Max(3.45f, sep * 0.70f), e);
                    lookAt = Vector3.Lerp(caster + Vector3.up * 1.24f, victim + Vector3.up * 1.02f, 0.68f * e);
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, Mathf.Lerp(caster.y + 0.88f, 1.02f, e), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - Mathf.Lerp(6.0f, 3.4f, e);
                }
                else
                {
                    // Shot 3: Smooth dramatic settle back into battle framing
                    float u = Mathf.Clamp01((t - 1.25f) / Mathf.Max(0.1f, ultimateOrbitDuration - 1.25f));
                    float e = u * u * (3f - 2f * u);
                    float ang = -ultimateDir * 0.28f;
                    float endRad = Mathf.Max(3.45f, sep * 0.70f);
                    Vector3 endLook = Vector3.Lerp(caster + Vector3.up * 1.24f, victim + Vector3.up * 1.02f, 0.68f);
                    Vector3 fromPos = new Vector3(endLook.x + Mathf.Sin(ang) * endRad, 1.02f, -Mathf.Cos(ang) * endRad);
                    lookAt = Vector3.Lerp(endLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 3.4f * (1f - e);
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
                    camPos = new Vector3(lookAt.x + Mathf.Sin(ang) * rad, 1.04f + airY * (h1 == HeroId.SunDeng ? 0.74f : 0.34f), -Mathf.Cos(ang) * rad);
                    fov = BaseFov - 2.6f - fovPunch * 0.5f;
                }
                else if (t < p2End)
                {
                    float localT = t - p1End;
                    float pan = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01(localT / 0.28f));
                    float u = Mathf.Clamp01(localT / SF4HeroPropsDirector.P2SpotlightDur);
                    Vector3 fromLook = new Vector3(p1.x, 1.08f, 0f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f1 * 0.26f) * 3.35f, 1.04f, -Mathf.Cos(f1 * 0.26f) * 3.35f);

                    float ang2 = f2 * (0.40f - 0.14f * u);
                    float xuRad2 = Mathf.Lerp(4.45f, 3.35f, Mathf.SmoothStep(0.66f, 0.90f, u));
                    float airRad2 = 3.35f + Mathf.Max(0f, p2.y) * 0.68f;
                    float rad2 = h2 == HeroId.XuXiao ? Mathf.Max(xuRad2, airRad2) : airRad2;
                    float airY2 = Mathf.Max(0f, p2.y);
                    Vector3 toLook = new Vector3(p2.x, 1.08f + airY2 * (h2 == HeroId.SunDeng ? 0.88f : 0.48f), 0f);
                    Vector3 toPos = new Vector3(toLook.x + Mathf.Sin(ang2) * rad2, 1.04f + airY2 * (h2 == HeroId.SunDeng ? 0.74f : 0.34f), -Mathf.Cos(ang2) * rad2);
                    lookAt = Vector3.Lerp(fromLook, toLook, pan);
                    camPos = Vector3.Lerp(fromPos, toPos, pan);
                    fov = BaseFov - 2.6f - fovPunch * 0.5f;
                }
                else
                {
                    float e = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01((t - p2End) / (Round1IntroDuration - p2End)));
                    Vector3 fromLook = new Vector3(p2.x, 1.08f, 0f);
                    Vector3 fromPos = new Vector3(fromLook.x + Mathf.Sin(f2 * 0.26f) * 3.35f, 1.04f, -Mathf.Cos(f2 * 0.26f) * 3.35f);
                    lookAt = Vector3.Lerp(fromLook, battleLook, e);
                    camPos = Vector3.Lerp(fromPos, battlePos, e);
                    fov = BaseFov - 2.6f * (1f - e);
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

            // Critically damped response, peaking at 28 ms. Use elapsed real time
            // throughout hit-stop so the camera doesn't speed up when it ends.
            float cutRoll = 0f;
            if (cutKick != Vector2.zero)
            {
                cutAge += dt;
                if (!court || cutAge >= .30f)
                    cutKick = Vector2.zero;
                else
                {
                    float t = 36f * cutAge;
                    float pulse = t * Mathf.Exp(1f - t);
                    Vector2 impulse = cutKick * pulse;
                    camPos.x += .052f * impulse.x;
                    camPos.y += .03f * impulse.y;
                    cutRoll = .36f * impulse.x;
                    fov -= .68f * Mathf.Abs(impulse.x);
                }
            }

            camPos.x = Mathf.Clamp(camPos.x, -5.2f, 5.2f);
            camPos.y = Mathf.Max(0.45f, camPos.y);

            MainCamera.transform.position = camPos;
            MainCamera.transform.LookAt(lookAt, Vector3.up);
            float totalRoll = rollKick + dutchRoll + cutRoll;
            if (Mathf.Abs(totalRoll) > 0.01f)
            {
                MainCamera.transform.Rotate(0f, 0f, totalRoll, Space.Self);
            }
            MainCamera.fieldOfView = Mathf.Clamp(fov, 25f, 44f);
            frameCourt = court;
            trackedPosition = camPos;
            SetDepthOfFieldForCameraDistance(Vector3.Distance(camPos, lookAt));
        }

        private void OnDestroy()
        {
            RenderPipelineManager.beginCameraRendering -= ProtectFinalPose;
            Shader.SetGlobalFloat(FighterExposureProp, 0f);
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
