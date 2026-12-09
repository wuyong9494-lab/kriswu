using System;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Fixed 60Hz Shadow Fight 4-parity combat engine running inside Unity URP 14:
    /// - Continuous Swept 3D Capsule Collision (`SF4Collision`) + Multi-Hit Glue + Per-Tick Forward Lunges -> 100% reliable hit detection!
    /// - Unconditional gravity floor clamp + per-frame boot-sole grounding -> ZERO falling underground!
    /// - 4-frame Metal PSO Prewarm Hold Gate + 5.20s Dual-Spotlight Round-1 Intro with dramatic slow-mo beats (immune to stick drift!).
    /// - Full 4-Hero moveset parity:
    ///   * Wu Yong: Live rigged Oni-Kabuto Retainer Raid (async), Iaido Charge Heavy, Fierce Reprisal, Despotism, Shun Goku Satsu, Shogun Revive.
    ///   * Xu Xiao: 18-Link Bezier Shadow Chain Snare & Yank, Unbreakable Hyper-Armor, Sorrowful Prayer, Earthsplitter OTG, Abyss Judgement, Dark Incarnation (`legion_revive`).
    ///   * Sun Deng: 1.53m Ascension Pillar Perch (evades low/mid!) + Plunge, Heavenly Pillar OTG + Aura, Sky Shatter, Somersault Cloud.
    ///   * Liu Quanwei: 3D Shadow Dart, Permanent 3D Shadow Beast Transformation + 18%/12% Claw Lifesteal, Beast Rift-Claw Lunge, Beast Shadow Jump OTG, Void Cataclysm.
    ///   * Universal: 3-Hit Combo, Hold-Heavy, 4-Way Weapon, 5-Way Kick, Rolls, Double-Tap Dashes, Bypass Hop, Wall-Jump, Wakeup Kick, Air Attacks, Throws + Throw Tech, Blade Clash, Perfect Parry, Counter-Hit, Wall-Splat!
    /// </summary>
    public sealed class SF4CombatEngine : MonoBehaviour
    {
        private SF4FighterController[] fighters;
        private SF4HitFeelDirector hitFeel;
        private SF4VFXPool vfxPool;
        private SF4StageAtmosphere stageAtmosphere;
        private SF4HeroPropsDirector propsDirector;
        private MatchLaunchConfig config;

        private FighterInputState latestHostInput;
        private int hostButtonBufferTTL;
        private readonly int[] latestMoveX = new int[2];
        private readonly int[] prevMoveX = new int[2];
        private readonly int[] lastTapDir = new int[2];
        private readonly int[] lastTapTick = new int[2];
        private readonly int[] prevBackHeld = new int[2];
        private readonly int[] prevGuardHeld = new int[2];
        private readonly int[] rollChordGrace = new int[2];
        private readonly int[] perchBackGrace = new int[2];

        private int hitStopTicks;
        private float fixedAccum;
        private int tickCount;
        private int prewarmFramesRemaining;
        private int postPrewarmSafeFrames;
        private float hudEmitAccum;
        private bool hudDirty;
        private int lastEmittedThrowMode = -1;

        private int[] wins = new int[2];
        private int[] comboCount = new int[2];
        private int[] comboDamage = new int[2];
        private int maxComboP1;
        private int counterHitsP1;
        private int parryCountP1;
        private int roundNumber = 1;
        private bool paused;
        private bool matchOver;
        private int winnerIndex = -1;
        private bool roundGongPlayed;
        private string eventBanner = "";
        private float eventBannerTimer;

        // Cinematic 0.92s KO Finisher slow-motion state
        private bool koSequenceActive;
        private float koSequenceRemaining;
        private int koWinnerIndex = -1;

        // 1. Wu Yong Signature Forward-Impale -> Overhead Lift -> Opposite-Side Slam (`扎穿人摔到另一边`)
        private struct ImpaleChoreography
        {
            public bool active;
            public int atkIdx;
            public int defIdx;
            public int tick;
            public bool isFierceShadow;
            public float origFacing;
            public float targetLandX;
            public float atkFinalX;
        }

        // 2. Universal 3-Stage Grapple / Throw (`前投` / `背投` + Reactive `拆投!`)
        private struct ThrowChoreography
        {
            public bool active;
            public int atkIdx;
            public int defIdx;
            public int tick;
            public bool isBackThrow;
            public float origFacing;
            public float targetLandX;
            public float atkFinalX;
        }

        // 3. Xu Xiao 4-Phase Shadow Chain Snare -> Overhead Whip-Yank -> Ground Slam (`锁链重摔！`)
        private struct ChainYankChoreography
        {
            public bool active;
            public int atkIdx;
            public int defIdx;
            public int tick;
            public float origFacing;
            public float startX;
            public float targetLandX;
        }

        private ImpaleChoreography impaleChoreo;
        private ThrowChoreography throwChoreo;
        private ChainYankChoreography chainChoreo;

        // Floating damage popup telemetry streamed to SwiftUI HUD (zero-GC scalar packet)
        // hitKind: 0=normal, 1=crit/counter, 2=headshot, 3=shadow/ultimate, 4=guardBreak, 5=lifestealHeal
        private int hitPopupSeq;
        private int hitPopupDmg;
        private int hitPopupTarget;
        private int hitPopupKind;
        private float hitPopupScreenX = 0.5f;
        private float hitPopupScreenY = 0.44f;
        private bool hitPopupDirty;

        // Tactical AI state (human reaction delay + 3x spam habit-counter + modulo-safe decision counter)
        private MoveId lastPlayerMove = MoveId.None;
        private int playerRepeatCount;
        private int aiDecisionCooldown;
        private int aiPlannedMoveX;
        private int aiDecisionSeq;

        // 99-second SF4 Round Countdown Timer + Double-KO / Timeout Resolution
        private int roundTimerTicks = RoundTimerMaxTicks;
        private bool koIsDoubleKo;
        private bool koIsTimeout;

        // Cached zero-GC delegates & static damage scaling table
        private Action<int, Vector3> cachedRetainerHitCb;
        private Action<int, Vector3, bool, float> cachedShadowDartHitCb;
        private static readonly float[] ComboScaleTable = { 1.0f, 0.86f, 0.74f, 0.62f, 0.52f, 0.44f };

        private const float FixedDt = 1f / 60f;
        private const float ArenaHalfWidth = 4.35f;
        private const float MinBodySeparation = 0.92f;
        private const float ThrowMaxDist = 1.32f;
        private const int RangedCooldownMax = 180; // 3.0s
        private const int ShadowArtCost = 50;
        private const int RoundTimerMaxTicks = 99 * 60;

        private bool bridgeSubscribed;

        public static bool IsGloballyPaused { get; private set; }
        public SF4FighterController[] Fighters => fighters;
        public int TickCount => tickCount;
        public int PrewarmFramesRemaining => prewarmFramesRemaining;
        public bool IsKoSequenceActive => koSequenceActive;
        public bool IsTimeoutKoActive => koIsTimeout;
        public int HitPopupSeq => hitPopupSeq;
        public int LastHitPopupDmg => hitPopupDmg;
        public int LastHitPopupKind => hitPopupKind;
        public int RoundNumber => roundNumber;
        public int RoundTimeSeconds => Mathf.Clamp(Mathf.CeilToInt(roundTimerTicks / 60f), 0, 99);
        public bool IsMatchOver => matchOver;
        public int WinnerIndex => winnerIndex;
        public int[] Wins => wins;
        public int HitStopTicks => hitStopTicks;
        public int HudEmitCount { get; private set; }
        public SF4NativeBridge.HudSnapshotPacket LastHudSnapshot { get; private set; }

        public void ResetBeforeReload()
        {
            SetPaused(false);
            fighters = null;
            latestHostInput = default;
            hostButtonBufferTTL = 0;
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koWinnerIndex = -1;
            koIsDoubleKo = false;
            koIsTimeout = false;
            matchOver = false;
            hitStopTicks = 0;
            fixedAccum = 0f;
            ClearAllChoreographyStates();
        }

        public void BeginMatch(
            MatchLaunchConfig cfg,
            SF4FighterController p1,
            SF4FighterController p2,
            SF4HitFeelDirector director,
            SF4VFXPool pool,
            SF4StageAtmosphere atmosphere = null,
            SF4HeroPropsDirector props = null,
            int prewarmFrames = 4)
        {
            cachedRetainerHitCb ??= HandleRetainerRaidHit;
            cachedShadowDartHitCb ??= HandleShadowDartHit;

            config = cfg;
            fighters = new[] { p1, p2 };
            hitFeel = director;
            vfxPool = pool;
            stageAtmosphere = atmosphere;
            propsDirector = props;

            latestHostInput = default;
            hostButtonBufferTTL = 0;
            wins[0] = 0; wins[1] = 0;
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            maxComboP1 = 0;
            counterHitsP1 = 0;
            parryCountP1 = 0;
            roundNumber = 1;
            roundTimerTicks = RoundTimerMaxTicks;
            lastPlayerMove = MoveId.None;
            playerRepeatCount = 0;
            aiPlannedMoveX = 0;
            aiDecisionSeq = 0;
            for (int i = 0; i < 2; i++)
            {
                latestMoveX[i] = 0;
                prevMoveX[i] = 0;
                lastTapDir[i] = 0;
                lastTapTick[i] = -100;
                prevBackHeld[i] = 0;
                prevGuardHeld[i] = 0;
                rollChordGrace[i] = 0;
                perchBackGrace[i] = 0;
            }
            matchOver = false;
            SetPaused(false);
            winnerIndex = -1;
            hitStopTicks = 0;
            fixedAccum = 0f;
            tickCount = 0;
            hudEmitAccum = 0f;
            hudDirty = true;
            lastEmittedThrowMode = -1;
            HudEmitCount = 0;
            roundGongPlayed = false;
            eventBanner = "";
            eventBannerTimer = 0f;
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koWinnerIndex = -1;
            koIsDoubleKo = false;
            koIsTimeout = false;
            ClearAllChoreographyStates();
            hitPopupSeq = 0;
            hitPopupDmg = 0;
            hitPopupTarget = 1;
            hitPopupKind = 0;
            hitPopupScreenX = 0.5f;
            hitPopupScreenY = 0.44f;
            hitPopupDirty = false;

            prewarmFramesRemaining = Mathf.Max(0, prewarmFrames);
            postPrewarmSafeFrames = 3;

            ResetRoundPositions(resetForms: true);
            propsDirector?.ResetIntroSequence(fighters);
            Camera prewarmCam = hitFeel != null ? hitFeel.MainCamera : null;
            if (prewarmFramesRemaining > 0)
            {
                propsDirector?.SetPrewarmAllProps(true, prewarmCam);
                vfxPool?.SetPrewarmVfxVisible(true, prewarmCam);
            }
            hitFeel.StartRoundIntro(1);

            if (!bridgeSubscribed && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnHostInputUpdated += HandleHostInput;
                SF4NativeBridge.Instance.OnPauseToggled += HandlePauseToggle;
                SF4NativeBridge.Instance.OnPauseStateSet += SetPaused;
                SF4NativeBridge.Instance.OnRematchRequested += HandleRematch;
                bridgeSubscribed = true;
            }
        }

        private void OnDestroy()
        {
            IsGloballyPaused = false;
            if (bridgeSubscribed && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnHostInputUpdated -= HandleHostInput;
                SF4NativeBridge.Instance.OnPauseToggled -= HandlePauseToggle;
                SF4NativeBridge.Instance.OnPauseStateSet -= SetPaused;
                SF4NativeBridge.Instance.OnRematchRequested -= HandleRematch;
                bridgeSubscribed = false;
            }
        }

        private void ClearAllChoreographyStates()
        {
            impaleChoreo = default;
            throwChoreo = default;
            chainChoreo = default;
            if (fighters != null)
            {
                for (int i = 0; i < fighters.Length; i++)
                {
                    if (fighters[i] != null) fighters[i].ClearGrappleVictimPose();
                }
            }
        }

        private bool AnyChoreographyActive => impaleChoreo.active || throwChoreo.active || chainChoreo.active;

        private void HandleHostInput(FighterInputState inp)
        {
            latestHostInput.moveX = inp.moveX;
            latestHostInput.vertical = inp.vertical;
            latestHostInput.guardHeld = inp.guardHeld;
            latestHostInput.weaponHeld = inp.weaponHeld;
            bool anyOneShot = inp.weaponPressed || inp.weaponHeldHeavy || inp.kickPressed
                || inp.rangedPressed || inp.shadowPressed || inp.quickThrowPressed;
            latestHostInput.weaponPressed |= inp.weaponPressed;
            latestHostInput.weaponHeldHeavy |= inp.weaponHeldHeavy;
            latestHostInput.kickPressed |= inp.kickPressed;
            latestHostInput.rangedPressed |= inp.rangedPressed;
            latestHostInput.shadowPressed |= inp.shadowPressed;
            latestHostInput.quickThrowPressed |= inp.quickThrowPressed;
            if (anyOneShot)
            {
                hostButtonBufferTTL = 12; // 200ms buffer survives hit-stop & brief recovery!
            }
        }

        private void HandlePauseToggle() => SetPaused(!paused);

        public void SetPaused(bool shouldPause)
        {
            paused = shouldPause;
            IsGloballyPaused = shouldPause;
            // Clear held & one-shot inputs on both pause & resume so lifted thumbs NEVER stick!
            latestHostInput = default;
            hostButtonBufferTTL = 0;
            if (fighters != null)
            {
                for (int i = 0; i < fighters.Length; i++)
                {
                    if (fighters[i] != null) fighters[i].SetAnimationsPaused(paused);
                }
            }
            vfxPool?.SetParticlesPaused(paused);
            stageAtmosphere?.SetParticlesPaused(paused);
            propsDirector?.SetParticlesPaused(paused);
        }

        public void TriggerRematch() => HandleRematch();

        private void HandleRematch()
        {
            if (fighters == null || fighters.Length < 2 || fighters[0] == null || fighters[1] == null) return;
            SetPaused(false);
            latestHostInput = default;
            hostButtonBufferTTL = 0;
            wins[0] = 0; wins[1] = 0;
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            maxComboP1 = 0;
            counterHitsP1 = 0;
            parryCountP1 = 0;
            roundNumber = 1;
            roundTimerTicks = RoundTimerMaxTicks;
            lastPlayerMove = MoveId.None;
            playerRepeatCount = 0;
            aiPlannedMoveX = 0;
            aiDecisionSeq = 0;
            for (int i = 0; i < 2; i++)
            {
                latestMoveX[i] = 0;
                prevMoveX[i] = 0;
                lastTapDir[i] = 0;
                lastTapTick[i] = -100;
                prevBackHeld[i] = 0;
                prevGuardHeld[i] = 0;
                rollChordGrace[i] = 0;
                perchBackGrace[i] = 0;
            }
            matchOver = false; winnerIndex = -1;
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koWinnerIndex = -1;
            koIsDoubleKo = false;
            koIsTimeout = false;
            hitStopTicks = 0;
            fixedAccum = 0f;
            tickCount = 0;
            hudEmitAccum = 0f;
            hudDirty = true;
            lastEmittedThrowMode = -1;
            hitPopupDirty = false;
            roundGongPlayed = false;
            eventBanner = "";
            eventBannerTimer = 0f;
            // PSOs are already warmed on first launch — never run SetPrewarmAllProps(false) without true!
            prewarmFramesRemaining = 0;
            postPrewarmSafeFrames = 2;
            ClearAllChoreographyStates();
            vfxPool?.ClearAll();
            hitFeel?.ResetAllTransientState();
            ResetRoundPositions(resetForms: true);
            propsDirector?.ResetIntroSequence(fighters);
            hitFeel.StartRoundIntro(1);
        }

        private void ResetRoundPositions(bool resetForms)
        {
            ClearAllChoreographyStates();
            vfxPool?.ClearAll();
            ConsumeOneShotHostButtons();
            hitStopTicks = 0;
            fixedAccum = 0f;
            roundTimerTicks = RoundTimerMaxTicks;
            lastPlayerMove = MoveId.None;
            playerRepeatCount = 0;
            aiPlannedMoveX = 0;
            fighters[0].transform.position = new Vector3(-1.55f, 0f, 0f);
            fighters[1].transform.position = new Vector3(1.55f, 0f, 0f);
            for (int i = 0; i < 2; i++)
            {
                var f = fighters[i];
                f.Health = f.MaxHealth;
                f.GuardMeter = 1000;
                f.CurrentMove = MoveId.None;
                f.MoveAge = 0;
                f.MoveChargeTicks = 0;
                f.MoveConnected = false;
                f.MoveHitsLanded = 0;
                f.ComboStep = 0;
                f.QueuedNextCombo = false;
                f.StunTicks = 0;
                f.StunInitialTicks = 0;
                f.KnockdownTicks = 0;
                f.KnockdownInitialTicks = 0;
                f.InvulnTicks = 0;
                f.DarkIncarnationReviveTicks = 0;
                f.IsGuarding = false;
                f.IsCrouching = false;
                f.ParryWindowTicks = 0;
                f.ParryCooldownTicks = 0;
                f.GuardLockoutTicks = 0;
                f.IsMonkeyPerched = false;
                f.MonkeyPerchTicks = 0;
                f.MonkeyAuraTicks = 0;
                f.IaidoChargeTicks = 0;
                f.ShadowEmpowerTicks = 0;
                f.RangedCooldownTicks = 0;
                f.HasUsedDarkIncarnation = false;
                f.HasUsedShogunRevive = false;
                f.Velocity = Vector3.zero;
                f.Facing = i == 0 ? 1f : -1f;
                // Swap back to Base Form BEFORE ResetTransientVisualState so baseModelGo transform/sockets reset cleanly!
                if (resetForms)
                {
                    f.Energy = 0;
                    f.ResetToBaseForm();
                }
                f.ResetTransientVisualState();
                f.ClearIntroPose();
                f.SyncLocomotionAnimation(0, false, false);
                latestMoveX[i] = 0;
                prevMoveX[i] = 0;
                lastTapDir[i] = 0;
                lastTapTick[i] = -100;
                prevBackHeld[i] = 0;
                prevGuardHeld[i] = 0;
                rollChordGrace[i] = 0;
                perchBackGrace[i] = 0;
            }
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            aiDecisionCooldown = 14;
            propsDirector?.ResetRoundCombatProps(fighters);
            hudDirty = true;
        }

        private void ShowCallout(string text, float duration = 0.85f)
        {
            eventBanner = text;
            eventBannerTimer = duration;
            hudDirty = true;
        }

        private void Update()
        {
            if (fighters == null || fighters.Length < 2 || fighters[0] == null || fighters[1] == null || paused) return;

            float rawDt = Time.unscaledDeltaTime;
            float unscaledDt = postPrewarmSafeFrames > 0
                ? Mathf.Min(FixedDt, rawDt)
                : Mathf.Min(1f / 30f, rawDt);

            StepFrame(unscaledDt, useHostInput: true);
        }

        /// <summary>Deterministic single-frame intro / real-frame stepper for automated Unity batchmode verification.</summary>
        public void StepDeterministicIntroFrame(float dt, FighterInputState p1Input = default)
        {
            HandleHostInput(p1Input);
            StepFrame(dt, useHostInput: true);
            if (fighters != null)
            {
                for (int i = 0; i < fighters.Length; i++)
                {
                    fighters[i]?.ApplyPostAnimationPoseImmediate();
                }
            }
        }

        /// <summary>Sets remaining round timer ticks (used by automated timeout regression tests).</summary>
        public void SetRoundTimerTicks(int ticks) => roundTimerTicks = Mathf.Clamp(ticks, 0, RoundTimerMaxTicks);

        /// <summary>Deterministic single 60Hz combat tick for automated Unity batchmode combat, hitbox & grounding tests.</summary>
        public void StepDeterministicFixedTick(FighterInputState p1Input, FighterInputState p2Input)
        {
            if (fighters == null) return;
            if (hitFeel != null && hitFeel.IsIntroActive)
            {
                hitFeel.SkipIntro();
                propsDirector?.EndIntroAndCleanup(fighters);
            }
            if (koSequenceActive)
            {
                koSequenceRemaining -= FixedDt;
                IntegratePhysicsAndFloorClamp(fighters[0], 0f);
                IntegratePhysicsAndFloorClamp(fighters[1], 0f);
                hitFeel?.Step(FixedDt, fighters[0].transform.position, fighters[0].Facing, fighters[0].Hero,
                    fighters[1].transform.position, fighters[1].Facing, fighters[1].Hero, false);
                if (koSequenceRemaining <= 0f)
                {
                    FinalizeKoOutcome();
                }
            }
            else if (!matchOver)
            {
                StepSimulation60HzInternal(p1Input, p2Input);
            }
            ApplyAntiClippingZSeparation();
            bool frozen = hitStopTicks > 0 || (hitFeel != null && hitFeel.IsTimeFrozen);
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = (matchOver && winnerIndex >= 0 && winnerIndex != i)
                    || (koSequenceActive && (koIsDoubleKo || (koWinnerIndex >= 0 && koWinnerIndex != i)));
                fighters[i].SyncLocomotionAnimation(latestMoveX[i], isWinner, isLoser, 0f);
                fighters[i].UpdateVisuals(FixedDt, 0f, frozen, 1f);
                fighters[i].ApplyPostAnimationPoseImmediate();
            }
            vfxPool?.StepUnscaled(FixedDt, hitFeel != null ? hitFeel.MainCamera : null);
            EmitHudSnapshot(
                SF4HeroCatalog.IsShadowMove(fighters[0].CurrentMove) || fighters[0].IsBeastForm || fighters[0].ShadowEmpowerTicks > 0,
                SF4HeroCatalog.IsShadowMove(fighters[1].CurrentMove) || fighters[1].IsBeastForm || fighters[1].ShadowEmpowerTicks > 0,
                ComputeP1ThrowMode());
        }

        private void StepFrame(float unscaledDt, bool useHostInput)
        {
            // 1. 4-Frame In-Frustum Metal PSO Prewarm Hold Gate (compiles EVERY hero/prop/VFX shader before Frame 0!)
            bool holdingForPrewarm = prewarmFramesRemaining > 0;
            if (holdingForPrewarm)
            {
                prewarmFramesRemaining--;
                if (prewarmFramesRemaining == 0)
                {
                    Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
                    propsDirector?.SetPrewarmAllProps(false, cam);
                    vfxPool?.SetPrewarmVfxVisible(false, cam);
                    propsDirector?.ResetIntroSequence(fighters);
                }
            }
            else if (postPrewarmSafeFrames > 0)
            {
                postPrewarmSafeFrames--;
            }

            if (eventBannerTimer > 0f)
            {
                eventBannerTimer -= unscaledDt;
                if (eventBannerTimer <= 0f)
                {
                    eventBanner = "";
                    hudDirty = true;
                }
            }

            // Protect intro from accidental thumb stick drift (`moveX != 0`) and early frame-0 presses!
            bool explicitSkipAction = latestHostInput.weaponPressed || latestHostInput.kickPressed
                || latestHostInput.rangedPressed || latestHostInput.shadowPressed;
            if (!holdingForPrewarm && hitFeel.IsIntroActive && hitFeel.IntroElapsed >= 0.45f && explicitSkipAction)
            {
                hitFeel.SkipIntro();
                propsDirector?.EndIntroAndCleanup(fighters);
                fighters[0].transform.position = new Vector3(-1.55f, 0f, 0f);
                fighters[1].transform.position = new Vector3(1.55f, 0f, 0f);
                ConsumeOneShotHostButtons();
                if (!roundGongPlayed)
                {
                    roundGongPlayed = true;
                    SF4NativeBridge.Instance?.EmitSound("roundGong", 0.88f, 0f);
                }
                hudDirty = true;
            }

            bool p1Shadow = SF4HeroCatalog.IsShadowMove(fighters[0].CurrentMove) || fighters[0].IsBeastForm || fighters[0].ShadowEmpowerTicks > 0;
            bool p2Shadow = SF4HeroCatalog.IsShadowMove(fighters[1].CurrentMove) || fighters[1].IsBeastForm || fighters[1].ShadowEmpowerTicks > 0;
            bool shadowWorld = SF4HeroCatalog.IsShadowMove(fighters[0].CurrentMove) || SF4HeroCatalog.IsShadowMove(fighters[1].CurrentMove);

            bool wasIntro = hitFeel.IsIntroActive;
            hitFeel.Step(
                unscaledDt,
                fighters[0].transform.position, fighters[0].Facing, fighters[0].Hero,
                fighters[1].transform.position, fighters[1].Facing, fighters[1].Hero,
                shadowWorld,
                holdIntroForPrewarm: holdingForPrewarm);

            if (hitFeel.IsIntroActive)
            {
                if (!holdingForPrewarm && hitFeel.IsRound1HeroIntro)
                {
                    propsDirector?.StepIntroEntrances(hitFeel.IntroElapsed, fighters, vfxPool, hitFeel);
                }
                float gongAt = hitFeel.IsRound1HeroIntro ? SF4HitFeelDirector.Round1GongTime : 0.62f;
                if (!holdingForPrewarm && hitFeel.IntroElapsed >= gongAt && !roundGongPlayed)
                {
                    roundGongPlayed = true;
                    SF4NativeBridge.Instance?.EmitSound("roundGong", 0.90f, 0f);
                }
            }
            else if (wasIntro)
            {
                propsDirector?.EndIntroAndCleanup(fighters);
                fighters[0].transform.position = new Vector3(-1.55f, 0f, 0f);
                fighters[1].transform.position = new Vector3(1.55f, 0f, 0f);
                ConsumeOneShotHostButtons();
                hudDirty = true;
            }

            vfxPool?.StepUnscaled(unscaledDt, hitFeel.MainCamera);

            Vector3 midFocus = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f;
            HeroId shadowHero = p1Shadow ? fighters[0].Hero : fighters[1].Hero;
            stageAtmosphere?.UpdateShadowLight(midFocus, SF4HeroCatalog.SignatureHdrColor(shadowHero), shadowWorld ? 1f : (p1Shadow || p2Shadow ? 0.35f : 0f));

            if (koSequenceActive)
            {
                koSequenceRemaining -= unscaledDt;
                if (!hitFeel.IsTimeFrozen)
                {
                    float simDt = unscaledDt * Mathf.Max(0.42f, hitFeel.SimulationTimeScale);
                    fixedAccum += simDt;
                    int steps = 0;
                    while (fixedAccum >= FixedDt && steps < 2)
                    {
                        fixedAccum -= FixedDt;
                        for (int i = 0; i < 2; i++)
                        {
                            if (fighters[i].KnockdownTicks > 0) fighters[i].KnockdownTicks--;
                            IntegratePhysicsAndFloorClamp(fighters[i], 0f);
                        }
                        steps++;
                    }
                }
                if (koSequenceRemaining <= 0f)
                {
                    FinalizeKoOutcome();
                }
            }
            else if (!hitFeel.IsIntroActive && !hitFeel.IsTimeFrozen && !matchOver && useHostInput)
            {
                float simDt = unscaledDt * (hitStopTicks > 0 ? 1f : hitFeel.SimulationTimeScale);
                fixedAccum += simDt;
                int steps = 0;
                while (fixedAccum >= FixedDt && steps < 2)
                {
                    fixedAccum -= FixedDt;
                    // Hit-stop preserves buffered host button presses so inputs during impact freeze NEVER get dropped!
                    if (hitStopTicks > 0)
                    {
                        tickCount++;
                        hitStopTicks--;
                        if (hostButtonBufferTTL > 0)
                        {
                            hostButtonBufferTTL--;
                            if (hostButtonBufferTTL == 0) ConsumeOneShotHostButtons();
                        }
                        steps++;
                        continue;
                    }
                    FighterInputState p1In = latestHostInput;
                    ConsumeOneShotHostButtons();
                    FighterInputState p2In = EvaluateTacticalAIInput();
                    StepSimulation60HzInternal(p1In, p2In);
                    steps++;
                    if (koSequenceActive || matchOver) break;
                }
            }

            if (!hitFeel.IsIntroActive)
            {
                ApplyAntiClippingZSeparation();
            }
            bool frozen = hitStopTicks > 0 || hitFeel.IsTimeFrozen;
            float subframeTicks = (!hitFeel.IsIntroActive && !frozen && !koSequenceActive) ? Mathf.Clamp01(fixedAccum / FixedDt) : 0f;
            float animScale = hitFeel.IsIntroActive ? hitFeel.IntroTimeScale : hitFeel.SimulationTimeScale;
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = (matchOver && winnerIndex >= 0 && winnerIndex != i)
                    || (koSequenceActive && (koIsDoubleKo || (koWinnerIndex >= 0 && koWinnerIndex != i)));
                fighters[i].SyncLocomotionAnimation((hitFeel.IsIntroActive || koSequenceActive) ? 0 : latestMoveX[i], isWinner, isLoser, subframeTicks);
                fighters[i].UpdateVisuals(unscaledDt, shadowWorld ? 1f : 0f, frozen, animScale);
            }

            // Steady 20Hz HUD stream + immediate dirty flush (ELIMINATES the 66.7% KO/Round-2/MatchOver softlock!)
            hudEmitAccum += unscaledDt;
            int curThrowMode = ComputeP1ThrowMode();
            if (curThrowMode != lastEmittedThrowMode) hudDirty = true;
            if (hudDirty || hitPopupDirty || hudEmitAccum >= 0.05f)
            {
                hudDirty = false;
                hitPopupDirty = false;
                hudEmitAccum = 0f;
                lastEmittedThrowMode = curThrowMode;
                EmitHudSnapshot(p1Shadow, p2Shadow, curThrowMode);
            }
        }

        private int ComputeP1ThrowMode()
        {
            if (fighters == null || fighters.Length < 2) return 0;
            if (throwChoreo.active && throwChoreo.defIdx == 0 && throwChoreo.tick <= 7) return 3; // Reactive Throw Tech ("拆投")!
            if (koSequenceActive || matchOver || (hitFeel != null && hitFeel.IsIntroActive) || AnyChoreographyActive) return 0;
            var p1 = fighters[0];
            var p2 = fighters[1];
            if (p1.CurrentMove != MoveId.None || p1.StunTicks > 0 || p1.KnockdownTicks > 0 || p1.transform.position.y > 0.06f) return 0;
            float dist = Mathf.Abs(p2.transform.position.x - p1.transform.position.x);
            bool oppThrowable = p2.KnockdownTicks == 0 && !(p2.StunTicks > 0 && !p2.IsGuarding) && p2.transform.position.y <= 0.08f && !p2.IsMonkeyPerched;
            if (dist <= ThrowMaxDist && oppThrowable && latestHostInput.vertical == 0)
            {
                // Match actual throw trigger 1:1 (only light up "前投"/"背投" when holding Forward or Back — NEVER false-positive on neutral Jab!)
                if (latestHostInput.moveX == (int)p1.Facing) return 1;
                if (latestHostInput.moveX == -(int)p1.Facing) return 2;
            }
            return 0;
        }

        private void RecordHitPopup(int targetIdx, int dmg, int kind, Vector3 worldPos)
        {
            hitPopupSeq++;
            hitPopupTarget = targetIdx;
            hitPopupDmg = dmg;
            hitPopupKind = kind;
            if (hitFeel != null && hitFeel.MainCamera != null)
            {
                Vector3 vp = hitFeel.MainCamera.WorldToViewportPoint(worldPos + Vector3.up * 0.25f);
                float sx = (float.IsNaN(vp.x) || float.IsInfinity(vp.x)) ? (targetIdx == 0 ? 0.34f : 0.66f) : vp.x;
                float sy = (float.IsNaN(vp.y) || float.IsInfinity(vp.y)) ? 0.56f : vp.y;
                hitPopupScreenX = Mathf.Clamp(sx, 0.14f, 0.86f);
                hitPopupScreenY = Mathf.Clamp(1f - sy, 0.22f, 0.72f);
            }
            else
            {
                hitPopupScreenX = targetIdx == 0 ? 0.34f : 0.66f;
                hitPopupScreenY = 0.44f;
            }
            hitPopupDirty = true;
        }

        private void ConsumeOneShotHostButtons()
        {
            latestHostInput.weaponPressed = false;
            latestHostInput.weaponHeldHeavy = false;
            latestHostInput.kickPressed = false;
            latestHostInput.rangedPressed = false;
            latestHostInput.shadowPressed = false;
            latestHostInput.quickThrowPressed = false;
            hostButtonBufferTTL = 0;
        }

        private void EmitHudSnapshot(bool p1Shadow, bool p2Shadow, int p1ThrowMode)
        {
            string activeBanner = !string.IsNullOrEmpty(hitFeel.ActiveBanner) ? hitFeel.ActiveBanner : eventBanner;
            int rangedCdTicks = fighters[0].Hero == HeroId.WuYong && propsDirector?.GetCompanion(0) != null
                ? propsDirector.GetCompanion(0).CooldownTicks
                : fighters[0].RangedCooldownTicks;
            int rangedCdMax = fighters[0].Hero == HeroId.WuYong && propsDirector?.GetCompanion(0) != null
                ? propsDirector.GetCompanion(0).MaxCooldownTicks
                : RangedCooldownMax;
            int rangedCdPct = Mathf.Clamp(Mathf.RoundToInt(rangedCdTicks * 100f / Mathf.Max(1, rangedCdMax)), 0, 100);

            var packet = new SF4NativeBridge.HudSnapshotPacket
            {
                p1Hp = fighters[0].Health,
                p1MaxHp = fighters[0].MaxHealth,
                p1Energy = fighters[0].Energy,
                p1Guard = fighters[0].GuardMeter,
                p1UltReady = fighters[0].IsPhase2UltimateReady,
                p1RangedCd = rangedCdPct,
                p1ShadowActive = p1Shadow,
                p2Hp = fighters[1].Health,
                p2MaxHp = fighters[1].MaxHealth,
                p2Energy = fighters[1].Energy,
                p2Guard = fighters[1].GuardMeter,
                p2ShadowActive = p2Shadow,
                p1Wins = wins[0],
                p2Wins = wins[1],
                roundNumber = roundNumber,
                roundTimeSeconds = RoundTimeSeconds,
                comboHits = comboCount[0],
                comboDamage = comboDamage[0],
                maxCombo = maxComboP1,
                counterHits = counterHitsP1,
                parryCount = parryCountP1,
                banner = activeBanner,
                matchOver = matchOver,
                winnerIndex = winnerIndex,
                hitSeq = hitPopupSeq,
                hitDmg = hitPopupDmg,
                hitTarget = hitPopupTarget,
                hitKind = hitPopupKind,
                hitScreenX = hitPopupScreenX,
                hitScreenY = hitPopupScreenY,
                p1ThrowMode = p1ThrowMode
            };
            LastHudSnapshot = packet;
            HudEmitCount++;
            SF4NativeBridge.Instance?.EmitHudSnapshot(packet);
        }

        private void StepSimulation60HzInternal(FighterInputState p1Input, FighterInputState p2Input)
        {
            tickCount++;
            if (hitStopTicks > 0)
            {
                hitStopTicks--;
                return;
            }

            // 99-second SF4 Round Countdown Timer (pauses during locked throw/impale/KO cinematics!)
            if (!AnyChoreographyActive && !koSequenceActive && !matchOver)
            {
                int prevSec = RoundTimeSeconds;
                if (roundTimerTicks > 0) roundTimerTicks--;
                if (RoundTimeSeconds != prevSec) hudDirty = true;
                if (roundTimerTicks <= 0)
                {
                    TriggerRoundTimeout();
                    return;
                }
            }

            latestMoveX[0] = p1Input.moveX;
            latestMoveX[1] = p2Input.moveX;

            // Step active locked cinematic choreographies (Wu Yong Impale-Flip, 3-Stage Throws, Xu Xiao Chain Whip-Slam)
            if (impaleChoreo.active)
            {
                StepImpaleChoreography();
                return;
            }
            if (throwChoreo.active)
            {
                StepThrowChoreography(p1Input, p2Input);
                return;
            }
            if (chainChoreo.active)
            {
                StepChainYankChoreography();
                if (hitStopTicks == 0)
                {
                    propsDirector?.StepCombatProps60Hz(fighters, tickCount, vfxPool, cachedRetainerHitCb, cachedShadowDartHitCb, suppressPropHits: true);
                }
                return;
            }

            StepFighter(0, p1Input);
            StepFighter(1, p2Input);
            ResolveBodyPushback();

            // Step persistent 3D combat props (Oni-Kabuto Retainer AI, 26-Link Bezier Chain, Monkey Pillar, Shadow Kunai)
            propsDirector?.StepCombatProps60Hz(
                fighters,
                tickCount,
                vfxPool,
                onRetainerHit: cachedRetainerHitCb,
                onShadowDartHit: cachedShadowDartHitCb,
                suppressPropHits: false
            );
            if (koSequenceActive || matchOver || AnyChoreographyActive) return;

            // Check simultaneous Blade Clash (拼刀) & Throw Tech (拆投) before strike resolution
            if (!TryResolveBladeClash())
            {
                // Fair simultaneous trade & Double KO evaluation: snapshot P2's active strike BEFORE P1 mutates P2 so P1-first never erases trades!
                bool bothActive = fighters[0].CurrentMove != MoveId.None && fighters[1].CurrentMove != MoveId.None;
                MoveId p2OrigMove = fighters[1].CurrentMove;
                int p2OrigAge = fighters[1].MoveAge;
                int p2OrigCharge = fighters[1].MoveChargeTicks;
                bool p2OrigConnected = fighters[1].MoveConnected;
                int p2OrigHits = fighters[1].MoveHitsLanded;

                bool p1HitDeferredKo = ResolveStrikes(0, 1, deferKoAndKeepVictimMove: bothActive);
                bool p2HitDeferredKo = false;
                if (bothActive && !AnyChoreographyActive)
                {
                    bool p2WasInterrupted = fighters[1].CurrentMove == MoveId.None;
                    if (p2WasInterrupted)
                    {
                        fighters[1].CurrentMove = p2OrigMove;
                        fighters[1].MoveAge = p2OrigAge;
                        fighters[1].MoveChargeTicks = p2OrigCharge;
                        fighters[1].MoveConnected = p2OrigConnected;
                        fighters[1].MoveHitsLanded = p2OrigHits;
                    }
                    p2HitDeferredKo = ResolveStrikes(1, 0, deferKoAndKeepVictimMove: true);
                    if (p2WasInterrupted && !AnyChoreographyActive)
                    {
                        fighters[1].CurrentMove = MoveId.None;
                    }
                }
                else if (!AnyChoreographyActive && !koSequenceActive)
                {
                    ResolveStrikes(1, 0, deferKoAndKeepVictimMove: false);
                }

                // Resolve deferred single KO or true simultaneous Double KO cleanly!
                if (p1HitDeferredKo || p2HitDeferredKo)
                {
                    ResolveDeferredKoOrDoubleKo();
                }
            }
        }

        private void BeginImpaleChoreography(int atkIdx, int defIdx, bool isFierceShadow)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            float origDir = atk.Facing >= 0f ? 1f : -1f;

            // Guarantee enough opposite-side clearance behind Wu Yong even when his back is near the wall!
            float atkX = atk.transform.position.x;
            float desiredLandX = atkX - origDir * 1.48f;
            float minBound = -ArenaHalfWidth + 0.18f;
            float maxBound = ArenaHalfWidth - 0.18f;
            float atkFinalX = atkX;
            if (desiredLandX < minBound)
            {
                desiredLandX = minBound;
                atkFinalX = Mathf.Min(maxBound, minBound + 1.38f);
            }
            else if (desiredLandX > maxBound)
            {
                desiredLandX = maxBound;
                atkFinalX = Mathf.Max(minBound, maxBound - 1.38f);
            }

            impaleChoreo = new ImpaleChoreography
            {
                active = true,
                atkIdx = atkIdx,
                defIdx = defIdx,
                tick = 0,
                isFierceShadow = isFierceShadow,
                origFacing = origDir,
                targetLandX = desiredLandX,
                atkFinalX = atkFinalX
            };
            def.CurrentMove = MoveId.None;
            def.QueuedNextCombo = false;
            def.IsGuarding = false;
            def.IsMonkeyPerched = false;
            def.MonkeyPerchTicks = 0;
            def.IaidoChargeTicks = 0;
            def.StunTicks = 34;
            def.StunInitialTicks = 34;
            def.Velocity = Vector3.zero;
            ShowCallout(isFierceShadow ? "恶鬼贯穿抛摔！" : "贯穿抛摔！", 0.90f);
        }

        private void StepImpaleChoreography()
        {
            var atk = fighters[impaleChoreo.atkIdx];
            var def = fighters[impaleChoreo.defIdx];
            float dir = impaleChoreo.origFacing;
            int t = impaleChoreo.tick++;
            float pan = Mathf.Clamp(atk.transform.position.x / 4.0f, -0.7f, 0.7f);

            // Smoothly shift Wu Yong inward if needed so opposite-side landing never clips outside arena
            Vector3 ap = atk.transform.position;
            ap.x = Mathf.Lerp(ap.x, impaleChoreo.atkFinalX, 0.25f);
            atk.transform.position = ap;
            atk.MoveAge = Mathf.Min(atk.MoveAge + 1, 52);

            if (t <= 9)
            {
                // Phase 1: Skewered on Wu Yong's Odachi tip!
                float liftU = t / 9f;
                Vector3 skewerPos = new Vector3(
                    Mathf.Clamp(ap.x + dir * Mathf.Lerp(1.12f, 0.92f, liftU), -ArenaHalfWidth, ArenaHalfWidth),
                    Mathf.Lerp(0.88f, 1.34f, liftU),
                    0f);
                def.SetGrappleVictimPose(skewerPos, Mathf.Lerp(-12f, -38f, liftU));
                if (t == 2)
                {
                    vfxPool?.SpawnSparkImpact(skewerPos + Vector3.up * 0.2f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.4f, 1.55f, 0.30f, true);
                }
            }
            else if (t <= 23)
            {
                // Phase 2: Overhead Lift & Opposite-Side Fling ("扎穿人摔到另一边")!
                float u = (t - 10) / 13f;
                float smooth = u * u * (3f - 2f * u);
                float startX = ap.x + dir * 0.92f;
                float curX = Mathf.Lerp(startX, impaleChoreo.targetLandX, smooth);
                float curY = Mathf.Lerp(1.34f, 0.14f, u) + Mathf.Sin(u * Mathf.PI) * 1.18f;
                float roll = Mathf.Lerp(-38f, 168f, u);
                def.SetGrappleVictimPose(new Vector3(curX, Mathf.Max(0.08f, curY), 0f), roll);
                if (t == 15)
                {
                    // Mid-fling facing turn so Wu Yong tracks his opponent sailing over his head!
                    atk.Facing = -dir;
                    SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.90f, pan);
                }
            }
            else
            {
                // Phase 3: Violent Opposite-Side Ground Slam + Facing Swap + Real Knockdown!
                impaleChoreo.active = false;
                def.ClearGrappleVictimPose();
                def.transform.position = new Vector3(impaleChoreo.targetLandX, 0.02f, 0f);
                atk.Facing = -dir;
                def.Facing = dir;

                int slamDmg = impaleChoreo.isFierceShadow ? 320 : 225;
                def.Health = Mathf.Max(0, def.Health - slamDmg);
                def.StunTicks = 0;
                def.StunInitialTicks = 0;
                def.KnockdownTicks = 82;
                def.KnockdownInitialTicks = 82;
                def.KnockdownBouncePending = true;
                def.Velocity = new Vector3(-dir * 2.15f, 2.75f, 0f);
                def.TriggerHitRecoil(-dir, heavy: true, highHit: false, lowHit: false);

                if (impaleChoreo.isFierceShadow)
                {
                    int heal = Mathf.RoundToInt(slamDmg * 0.25f);
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                    RecordHitPopup(impaleChoreo.atkIdx, heal, kind: 5, atk.transform.position + Vector3.up * 1.45f);
                }
                comboCount[impaleChoreo.atkIdx]++;
                comboDamage[impaleChoreo.atkIdx] += slamDmg;
                if (impaleChoreo.atkIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];

                Vector3 slamPt = new Vector3(impaleChoreo.targetLandX, 0.25f, 0f);
                hitStopTicks = 7;
                hitFeel?.TriggerImpact(new Vector2(-dir, -0.45f), true, impaleChoreo.isFierceShadow);
                vfxPool?.SpawnGroundFissure(new Vector3(impaleChoreo.targetLandX, 0f, 0f), -dir, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong), 1.38f, 1.55f);
                vfxPool?.SpawnGroundImpactDust(slamPt, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong), 1.25f);
                vfxPool?.SpawnSparkImpact(slamPt + Vector3.up * 0.25f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.5f, 1.75f, 0.36f, true);
                RecordHitPopup(impaleChoreo.defIdx, slamDmg, kind: impaleChoreo.isFierceShadow ? 3 : 1, slamPt + Vector3.up * 0.4f);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);

                atk.CurrentMove = MoveId.None;
                atk.MoveAge = 0;
                CheckDefeatOrRevive(impaleChoreo.atkIdx, impaleChoreo.defIdx, pan);
            }
        }

        private void BeginThrowChoreography(int atkIdx, int defIdx, bool isBackThrow)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            float origDir = atk.Facing >= 0f ? 1f : -1f;
            float atkX = atk.transform.position.x;
            float landDir = isBackThrow ? -origDir : origDir;
            float desiredLandX = atkX + landDir * 1.46f;
            float minBound = -ArenaHalfWidth + 0.18f;
            float maxBound = ArenaHalfWidth - 0.18f;
            float atkFinalX = atkX;
            if (desiredLandX < minBound)
            {
                desiredLandX = minBound;
                atkFinalX = Mathf.Min(maxBound, minBound + 1.36f);
            }
            else if (desiredLandX > maxBound)
            {
                desiredLandX = maxBound;
                atkFinalX = Mathf.Max(minBound, maxBound - 1.36f);
            }

            throwChoreo = new ThrowChoreography
            {
                active = true,
                atkIdx = atkIdx,
                defIdx = defIdx,
                tick = 0,
                isBackThrow = isBackThrow,
                origFacing = origDir,
                targetLandX = desiredLandX,
                atkFinalX = atkFinalX
            };
            def.CurrentMove = MoveId.None;
            def.QueuedNextCombo = false;
            def.IsGuarding = false;
            def.IsMonkeyPerched = false;
            def.MonkeyPerchTicks = 0;
            def.IaidoChargeTicks = 0;
            def.StunTicks = 28;
            def.StunInitialTicks = 28;
            def.Velocity = Vector3.zero;
            hudDirty = true;
        }

        private void StepThrowChoreography(FighterInputState p1In, FighterInputState p2In)
        {
            var atk = fighters[throwChoreo.atkIdx];
            var def = fighters[throwChoreo.defIdx];
            FighterInputState defIn = throwChoreo.defIdx == 0 ? p1In : p2In;
            float dir = throwChoreo.origFacing;
            int t = throwChoreo.tick++;
            float pan = Mathf.Clamp(atk.transform.position.x / 4.0f, -0.7f, 0.7f);

            Vector3 ap = atk.transform.position;
            ap.x = Mathf.Lerp(ap.x, throwChoreo.atkFinalX, 0.22f);
            atk.transform.position = ap;
            atk.MoveAge = Mathf.Min(atk.MoveAge + 1, 44);

            // Stage 1 (ticks 0..7): Clinch Lock — Victim can input Weapon or QuickThrow to REACTIVE THROW TECH ("拆投!")!
            if (t <= 7)
            {
                if (defIn.weaponPressed || defIn.quickThrowPressed)
                {
                    throwChoreo.active = false;
                    def.ClearGrappleVictimPose();
                    atk.CurrentMove = MoveId.None;
                    def.CurrentMove = MoveId.None;
                    def.StunTicks = 0;
                    def.StunInitialTicks = 0;
                    atk.Velocity = new Vector3(-dir * 3.8f, 0f, 0f);
                    def.Velocity = new Vector3(dir * 3.8f, 0f, 0f);
                    hitStopTicks = 7;
                    Vector3 mid = (atk.transform.position + def.transform.position) * 0.5f + Vector3.up * 1.1f;
                    vfxPool?.SpawnParryBurst(mid);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.85f);
                    ShowCallout("拆 投！", 0.78f);
                    return;
                }
                Vector3 clinchPos = new Vector3(Mathf.Clamp(ap.x + dir * 0.78f, -ArenaHalfWidth, ArenaHalfWidth), 0.08f, 0f);
                def.SetGrappleVictimPose(clinchPos, -10f);
                return;
            }

            // Stage 2 (ticks 8..16): Overhead Hoist (Forward Throw) OR Overhead Suplex Side-Swap (Back Throw)!
            if (t <= 16)
            {
                float u = (t - 8) / 8f;
                float smooth = u * u * (3f - 2f * u);
                float startX = ap.x + dir * 0.78f;
                float curX = Mathf.Lerp(startX, throwChoreo.targetLandX, smooth);
                float arcPeak = throwChoreo.isBackThrow ? 1.55f : 1.15f;
                float curY = Mathf.Lerp(0.18f, 0.12f, u) + Mathf.Sin(u * Mathf.PI) * arcPeak;
                float roll = throwChoreo.isBackThrow ? Mathf.Lerp(-10f, 178f, u) : Mathf.Lerp(-10f, 138f, u);
                def.SetGrappleVictimPose(new Vector3(curX, Mathf.Max(0.08f, curY), 0f), roll);
                if (t == 12 && throwChoreo.isBackThrow)
                {
                    atk.Facing = -dir;
                }
                return;
            }

            // Stage 3 (tick 17): Ground Slam + Heavy Knockdown!
            throwChoreo.active = false;
            def.ClearGrappleVictimPose();
            def.transform.position = new Vector3(throwChoreo.targetLandX, 0.02f, 0f);
            float slamDir = throwChoreo.isBackThrow ? -dir : dir;
            if (throwChoreo.isBackThrow)
            {
                atk.Facing = -dir;
                def.Facing = dir;
            }

            float scale = ComboScaleTable[Mathf.Clamp(comboCount[throwChoreo.atkIdx], 0, ComboScaleTable.Length - 1)];
            int slamDmg = Mathf.Max(140, Mathf.RoundToInt(490 * scale));
            def.Health = Mathf.Max(0, def.Health - slamDmg);
            def.GuardMeter = Mathf.Max(0, def.GuardMeter - 420);
            def.StunTicks = 0;
            def.StunInitialTicks = 0;
            def.KnockdownTicks = 80;
            def.KnockdownInitialTicks = 80;
            def.KnockdownBouncePending = true;
            def.Velocity = new Vector3(slamDir * 2.25f, 2.85f, 0f);
            def.TriggerHitRecoil(slamDir, heavy: true);

            atk.Energy = Mathf.Min(100, atk.Energy + 18);
            def.Energy = Mathf.Min(100, def.Energy + 14);
            comboCount[throwChoreo.atkIdx]++;
            comboDamage[throwChoreo.atkIdx] += slamDmg;
            if (throwChoreo.atkIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];

            Vector3 slamPt = new Vector3(throwChoreo.targetLandX, 0.22f, 0f);
            hitStopTicks = 8;
            hitFeel?.TriggerImpact(new Vector2(slamDir, -0.45f), true, false);
            vfxPool?.SpawnGroundFissure(new Vector3(throwChoreo.targetLandX, 0f, 0f), slamDir, SF4HeroCatalog.SignatureHdrColor(atk.Hero), 1.35f, 1.50f);
            vfxPool?.SpawnGroundImpactDust(slamPt, SF4HeroCatalog.SignatureHdrColor(atk.Hero), 1.30f);
            vfxPool?.SpawnSparkImpact(slamPt + Vector3.up * 0.22f, new Color(2.4f, 1.55f, 0.42f, 1f), 1.70f, 0.36f, true);
            RecordHitPopup(throwChoreo.defIdx, slamDmg, kind: 1, slamPt + Vector3.up * 0.4f);
            SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.96f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(2, 0.96f);
            ShowCallout(throwChoreo.isBackThrow ? "背 投！" : "前 投！", 0.85f);

            atk.CurrentMove = MoveId.None;
            atk.MoveAge = 0;
            CheckDefeatOrRevive(throwChoreo.atkIdx, throwChoreo.defIdx, pan);
        }

        private void BeginChainYankChoreography(int atkIdx, int defIdx)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            float dir = atk.Facing >= 0f ? 1f : -1f;
            float targetLandX = Mathf.Clamp(atk.transform.position.x + dir * 1.14f, -ArenaHalfWidth + 0.18f, ArenaHalfWidth - 0.18f);
            chainChoreo = new ChainYankChoreography
            {
                active = true,
                atkIdx = atkIdx,
                defIdx = defIdx,
                tick = 0,
                origFacing = dir,
                startX = def.transform.position.x,
                targetLandX = targetLandX
            };
            def.CurrentMove = MoveId.None;
            def.QueuedNextCombo = false;
            def.IsGuarding = false;
            def.IsMonkeyPerched = false;
            def.MonkeyPerchTicks = 0;
            def.IaidoChargeTicks = 0;
            def.StunTicks = 30;
            def.StunInitialTicks = 30;
            def.Velocity = Vector3.zero;
        }

        private void StepChainYankChoreography()
        {
            var atk = fighters[chainChoreo.atkIdx];
            var def = fighters[chainChoreo.defIdx];
            float dir = chainChoreo.origFacing;
            int t = chainChoreo.tick++;
            float pan = Mathf.Clamp(atk.transform.position.x / 4.0f, -0.7f, 0.7f);
            atk.MoveAge = Mathf.Min(atk.MoveAge + 1, 56);

            if (t <= 3)
            {
                // Phase 1: Shackle Cinch Lock
                def.SetGrappleVictimPose(new Vector3(chainChoreo.startX, 0.10f, 0f), -16f);
            }
            else if (t <= 14)
            {
                // Phase 2-3: Parabolic 1.55m Overhead Whip-Yank straight toward Xu Xiao!
                float u = (t - 4) / 10f;
                float smooth = u * u * (3f - 2f * u);
                float curX = Mathf.Lerp(chainChoreo.startX, chainChoreo.targetLandX, smooth);
                float curY = 0.14f + Mathf.Sin(u * Mathf.PI) * 1.50f;
                float roll = Mathf.Lerp(-16f, 155f, u);
                def.SetGrappleVictimPose(new Vector3(curX, curY, 0f), roll);
            }
            else
            {
                // Phase 4: Ground Slam + Guard Crush + Real Knockdown!
                chainChoreo.active = false;
                def.ClearGrappleVictimPose();
                def.transform.position = new Vector3(chainChoreo.targetLandX, 0.02f, 0f);
                int slamDmg = 180;
                def.Health = Mathf.Max(0, def.Health - slamDmg);
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - 240);
                def.StunTicks = 0;
                def.StunInitialTicks = 0;
                def.KnockdownTicks = 78;
                def.KnockdownInitialTicks = 78;
                def.KnockdownBouncePending = true;
                def.Velocity = new Vector3(dir * 1.35f, 2.55f, 0f);
                def.TriggerHitRecoil(dir, heavy: true);

                comboCount[chainChoreo.atkIdx]++;
                comboDamage[chainChoreo.atkIdx] += slamDmg;
                if (chainChoreo.atkIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];

                Color emberGold = new Color(2.25f, 0.85f, 0.22f, 1f);
                Vector3 slamPt = new Vector3(chainChoreo.targetLandX, 0.20f, 0f);
                hitStopTicks = 6;
                hitFeel?.TriggerImpact(new Vector2(dir, -0.4f), true, false);
                vfxPool?.SpawnGroundFissure(new Vector3(chainChoreo.targetLandX, 0f, 0f), dir, emberGold, 1.30f, 1.45f);
                vfxPool?.SpawnGroundImpactDust(slamPt, emberGold, 1.20f);
                vfxPool?.SpawnSparkImpact(slamPt + Vector3.up * 0.22f, emberGold, 1.55f, 0.34f, true);
                RecordHitPopup(chainChoreo.defIdx, slamDmg, kind: 3, slamPt + Vector3.up * 0.4f);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.90f);
                ShowCallout("锁链重摔！", 0.85f);
                CheckDefeatOrRevive(chainChoreo.atkIdx, chainChoreo.defIdx, pan);
            }
        }

        private void StepFighter(int idx, FighterInputState input)
        {
            var f = fighters[idx];
            var opp = fighters[1 - idx];
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);

            if (f.ParryWindowTicks > 0) f.ParryWindowTicks--;
            if (f.ParryCooldownTicks > 0) f.ParryCooldownTicks--;
            if (f.GuardLockoutTicks > 0) f.GuardLockoutTicks--;
            if (f.RangedCooldownTicks > 0) f.RangedCooldownTicks--;
            if (f.InvulnTicks > 0) f.InvulnTicks--;
            if (f.MonkeyAuraTicks > 0) f.MonkeyAuraTicks--;
            if (f.ShadowEmpowerTicks > 0) f.ShadowEmpowerTicks--;

            // Continuous ambient aura particles for empowered states (Shadow Beast wisps, Monkey golden sparks, Dark Incarnation cyan embers)
            if (tickCount % 5 == 0 && (f.IsBeastForm || f.MonkeyAuraTicks > 0 || f.ShadowEmpowerTicks > 0))
            {
                vfxPool?.SpawnAmbientHeroAuraTick(f.transform.position + Vector3.up * 1.04f, f.Hero, f.IsBeastForm);
            }

            // Wu Yong Asynchronous Retainer Raid: usable even mid-attack or during hitstun!
            if (f.Hero == HeroId.WuYong && input.rangedPressed && propsDirector != null)
            {
                if (propsDirector.TriggerWuYongRetainerRaid(idx, f, opp, vfxPool))
                {
                    ShowCallout("死士突袭！", 0.70f);
                }
            }

            // Double-tap Dash detection on rising moveX edge within 16 ticks
            int detectedDashDir = 0;
            if (input.moveX != 0 && prevMoveX[idx] == 0)
            {
                if (lastTapDir[idx] == input.moveX && (tickCount - lastTapTick[idx]) <= 16)
                {
                    detectedDashDir = input.moveX;
                    lastTapDir[idx] = 0;
                }
                else
                {
                    lastTapDir[idx] = input.moveX;
                    lastTapTick[idx] = tickCount;
                }
            }
            prevMoveX[idx] = input.moveX;

            if (f.CurrentMove == MoveId.None && !f.IsMonkeyPerched && f.DarkIncarnationReviveTicks == 0)
            {
                float faceDx = opp.transform.position.x - f.transform.position.x;
                if (Mathf.Abs(faceDx) >= 0.02f)
                {
                    f.Facing = faceDx > 0f ? 1f : -1f;
                }
            }

            // Xu Xiao Dark Incarnation rising animation lock (`legion_revive` sliced 0.50..0.86)
            if (f.DarkIncarnationReviveTicks > 0)
            {
                f.DarkIncarnationReviveTicks--;
                f.IsGuarding = false;
                f.IsCrouching = false;
                IntegratePhysicsAndFloorClamp(f, pan);
                return;
            }

            // Sun Deng Ascension Pillar Perch Stance (`Y = 1.88m`, evades low/mid attacks; supports Forward Plunge, Back-Ascension Vault Strike, & Heavenly Pillar!)
            if (f.IsMonkeyPerched)
            {
                f.MonkeyPerchTicks--;
                f.IsGuarding = false;
                f.IsCrouching = false;
                f.Velocity = Vector3.zero;
                f.transform.position = new Vector3(f.transform.position.x, 1.88f, 0f);
                float pdx = opp.transform.position.x - f.transform.position.x;
                if (Mathf.Abs(pdx) >= 0.02f) f.Facing = pdx > 0f ? 1f : -1f;

                if (input.shadowPressed && f.Energy >= ShadowArtCost)
                {
                    f.IsMonkeyPerched = false;
                    f.MonkeyPerchTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Energy = Mathf.Max(0, f.Energy - ShadowArtCost);
                    f.MonkeyAuraTicks = 280;
                    TriggerDirectionalShadowArt(idx, f, MoveId.MonkeyHeavenlyPillar);
                }
                else if (input.weaponPressed || input.kickPressed || input.rangedPressed)
                {
                    bool backVault = input.moveX == -(int)f.Facing;
                    f.IsMonkeyPerched = false;
                    f.MonkeyPerchTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Velocity = backVault
                        ? new Vector3(-f.Facing * 2.4f, 1.85f, 0f)
                        : new Vector3(f.Facing * 1.45f, -2.55f, 0f);
                    StartMove(idx, f, MoveId.MonkeyAscensionPlunge, chargeTicks: backVault ? 1 : 0);
                    vfxPool?.SpawnGoldenCloud(f.transform.position, 1.75f, 0.52f);
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.88f, pan);
                    if (backVault) ShowCallout("回马金箍！", 0.72f);
                }
                else if (f.MonkeyPerchTicks <= 0 || input.vertical < 0)
                {
                    f.IsMonkeyPerched = false;
                    f.MonkeyPerchTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Velocity = new Vector3(-f.Facing * 1.4f, 1.2f, 0f);
                }
                else if (input.moveX == -(int)f.Facing)
                {
                    // 6-tick grace so player can comfortably chord Back + Weapon for Back-Ascension Vault Strike!
                    perchBackGrace[idx]++;
                    if (perchBackGrace[idx] >= 6)
                    {
                        f.IsMonkeyPerched = false;
                        f.MonkeyPerchTicks = 0;
                        perchBackGrace[idx] = 0;
                        f.Velocity = new Vector3(-f.Facing * 1.6f, 1.2f, 0f);
                    }
                }
                else
                {
                    perchBackGrace[idx] = 0;
                }
                return;
            }

            if (f.KnockdownTicks > 0)
            {
                f.KnockdownTicks--;
                f.IsGuarding = false;
                f.IsCrouching = false;
                // Wake-up options in final 24 ticks!
                if (f.KnockdownTicks <= 24 && f.transform.position.y <= 0.04f)
                {
                    if (input.kickPressed)
                    {
                        f.KnockdownTicks = 0;
                        StartMove(idx, f, MoveId.WakeupKick);
                    }
                    else if ((input.vertical < 0 && input.moveX != 0) || detectedDashDir != 0)
                    {
                        int rDir = detectedDashDir != 0 ? detectedDashDir : input.moveX;
                        f.KnockdownTicks = 0;
                        StartMove(idx, f, rDir == (int)f.Facing ? MoveId.RollForward : MoveId.RollBack);
                    }
                }
            }
            else if (f.StunTicks > 0)
            {
                f.StunTicks--;
                if (f.StunTicks == 0)
                {
                    f.IsGuarding = false;
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                }
            }
            else if (f.IaidoChargeTicks > 0 && f.Hero == HeroId.WuYong)
            {
                // Wu Yong Hold-Weapon Iaido Charge (`heavy_charge` -> unblockable Critical Heavy on release or 34t!)
                f.IsGuarding = false;
                if (input.weaponHeld && f.IaidoChargeTicks < 68)
                {
                    f.IaidoChargeTicks++;
                    if (f.IaidoChargeTicks == 30)
                    {
                        vfxPool?.SpawnUnblockableGlint(f.SampleStrikeLimbPosition(false));
                        SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.88f, pan);
                        ShowCallout("居合蓄满！", 0.55f);
                    }
                }
                else
                {
                    int charged = f.IaidoChargeTicks;
                    f.IaidoChargeTicks = 0;
                    StartMove(idx, f, MoveId.Heavy, chargeTicks: charged);
                }
            }
            else if (f.CurrentMove != MoveId.None)
            {
                StepActiveMove(idx, f, opp, input, pan);
            }
            else
            {
                StepNeutralFighter(idx, f, opp, input, detectedDashDir, pan);
            }

            IntegratePhysicsAndFloorClamp(f, pan);
        }

        private void StepActiveMove(int idx, SF4FighterController f, SF4FighterController opp, FighterInputState input, float pan)
        {
            var data = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
            f.MoveAge++;

            // SF4 Hyper-Armor onset platinum steel halo pulse!
            if (data.armorStart >= 0 && f.MoveAge == data.armorStart)
            {
                vfxPool?.SpawnHyperArmorPulse(f.transform.position + Vector3.up * 1.12f);
            }
            // Trailing golden somersault clouds during Monkey King Ascension Plunge!
            if (f.CurrentMove == MoveId.MonkeyAscensionPlunge && f.MoveAge % 4 == 0)
            {
                vfxPool?.SpawnGoldenCloud(f.transform.position + Vector3.up * 0.45f, 1.35f, 0.42f);
            }

            // Wu Yong ShogunDespotism tick-5 telekinetic pull (guarantees Stage-1 Ultimate connects cleanly!)
            if (f.CurrentMove == MoveId.ShogunDespotism && f.MoveAge == 5)
            {
                float signedGap = (opp.transform.position.x - f.transform.position.x) * f.Facing;
                if (signedGap > 0.78f && signedGap <= 2.95f && opp.InvulnTicks == 0)
                {
                    float pull = Mathf.Min(0.68f, signedGap - 0.78f);
                    Vector3 op = opp.transform.position;
                    op.x = Mathf.Clamp(op.x - f.Facing * pull, -ArenaHalfWidth, ArenaHalfWidth);
                    opp.transform.position = op;
                    vfxPool?.SpawnStateRing(op + Vector3.up * 1.05f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.5f, 0.95f, 0.20f, 0.26f);
                }
            }

            // Liu Quanwei EmperorTransform: delayed visual swap into 3D Shadow Beast cleanly at strike startup!
            if (f.CurrentMove == MoveId.EmperorTransform && f.Hero == HeroId.LiuQuanwei && !f.IsBeastForm && f.MoveAge == data.startup)
            {
                f.TransformToBeastForm();
                vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.50f, SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei) * 1.6f, 2.95f, 0.38f);
                vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 1.05f, new Color(2.6f, 0.50f, 3.6f, 1f), 0.25f, 2.35f, 0.36f);
                SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.96f, pan);
            }

            // Hero-Specific Phase-2 Ultimate Tracking & Choreography (ZERO close-range overshoot for all 4 heroes!)
            if (f.CurrentMove == MoveId.Phase2Ultimate)
            {
                StepPhase2UltimateChoreography(idx, f, opp, pan);
            }

            // Seamless Hold-Weapon upgrade: holding weapon during early Jab morphs cleanly into Heavy (or Wu Yong Iaido Charge!)
            if (input.weaponHeldHeavy && f.CurrentMove == MoveId.Jab && f.MoveAge <= 18 && !f.MoveConnected)
            {
                if (f.Hero == HeroId.WuYong && input.weaponHeld)
                {
                    f.CurrentMove = MoveId.None;
                    f.MoveAge = 0;
                    f.IaidoChargeTicks = 12;
                    vfxPool?.SpawnUnblockableGlint(f.SampleStrikeLimbPosition(false));
                    SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.82f, pan);
                }
                else
                {
                    StartMove(idx, f, MoveId.Heavy);
                    SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.82f, pan);
                    vfxPool?.SpawnUnblockableGlint(f.SampleStrikeLimbPosition(false));
                }
                return;
            }

            // DashForward cancelable from age 4+ into attacks/throws for crisp SF4 rushdown!
            if (f.CurrentMove == MoveId.DashForward && f.MoveAge >= 4)
            {
                if (input.weaponPressed || input.kickPressed || input.shadowPressed)
                {
                    f.CurrentMove = MoveId.None;
                    f.MoveAge = 0;
                    StepNeutralFighter(idx, f, opp, input, 0, pan);
                    return;
                }
            }

            // Queue 3-hit weapon combo (Jab -> Cross -> Finisher) cleanly during active/late-startup
            if (input.weaponPressed && (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                && f.MoveAge >= Mathf.Max(6, data.startup - 4))
            {
                f.QueuedNextCombo = true;
            }

            // Hit-Confirm Cancel Tree: opens IMMEDIATELY on hit so players can cleanly cancel normals into Shadow Arts / Ultimates!
            if (f.MoveConnected && f.MoveAge >= data.startup && f.MoveAge <= data.startup + data.active + data.recovery / 2)
            {
                if (input.shadowPressed && CanCastShadowOrUltimate(f))
                {
                    DispatchShadowButton(idx, f, opp, input);
                    return;
                }
                if (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                {
                    if (input.kickPressed)
                    {
                        StartMove(idx, f, ResolveKickDirection(f, input));
                        return;
                    }
                    if (input.rangedPressed && CanCastRanged(idx, f))
                    {
                        TriggerRangedSkill(idx, f, opp);
                        return;
                    }
                }
            }

            // Continuous Per-Tick Forward Lunge Step with strict non-overshoot & non-crossover body clamping!
            if (data.lungeSpeed != 0f && f.MoveAge >= data.lungeStartTick && f.MoveAge <= data.lungeEndTick)
            {
                float stepX = f.Facing * data.lungeSpeed * FixedDt;
                float gap = (opp.transform.position.x - f.transform.position.x) * f.Facing;

                if (f.CurrentMove == MoveId.Phase2Ultimate)
                {
                    // NEVER sprint past the opponent! Close gap smoothly to ideal strike distance (0.85m), then hold!
                    if (f.Hero == HeroId.WuYong && f.MoveAge >= 12)
                    {
                        stepX = 0f; // Shun Goku Satsu teleports behind at tick 12 & locks in place for 5 omni slashes
                    }
                    else if (gap > 0.85f)
                    {
                        stepX = f.Facing * Mathf.Min(Mathf.Abs(stepX) * 1.15f, gap - 0.82f);
                    }
                    else
                    {
                        stepX = 0f;
                    }
                }
                else if (f.CurrentMove == MoveId.MonkeyAscensionPlunge)
                {
                    if (f.MoveChargeTicks == 1)
                    {
                        // Back-Ascension vault hops backward smoothly first, then dives toward target
                        stepX = f.MoveAge <= 10 ? f.Facing * data.lungeSpeed * FixedDt : f.Facing * Mathf.Min(3.2f * FixedDt, Mathf.Max(0f, gap - 0.72f));
                    }
                    else if (gap > 0.76f)
                    {
                        stepX = f.Facing * Mathf.Min(Mathf.Abs(stepX) * 1.20f, gap - 0.72f);
                    }
                    else
                    {
                        stepX = 0f;
                    }
                }

                Vector3 pos = f.transform.position;
                float nextX = Mathf.Clamp(pos.x + stepX, -ArenaHalfWidth, ArenaHalfWidth);

                // Prevent non-bypass lunges from crossing through a same-plane opponent and getting stuck inside them!
                bool bypassPassThrough = data.IsRoll || data.IsDash || (f.CurrentMove == MoveId.Phase2Ultimate && f.Hero == HeroId.WuYong);
                bool sameHeightPlane = Mathf.Abs(f.transform.position.y - opp.transform.position.y) < 0.80f;
                if (!bypassPassThrough && sameHeightPlane && data.lungeSpeed > 0f)
                {
                    float minGap = MinBodySeparation * 0.90f;
                    if (f.Facing > 0f && pos.x < opp.transform.position.x)
                    {
                        nextX = Mathf.Min(nextX, opp.transform.position.x - minGap);
                    }
                    else if (f.Facing < 0f && pos.x > opp.transform.position.x)
                    {
                        nextX = Mathf.Max(nextX, opp.transform.position.x + minGap);
                    }
                }

                pos.x = Mathf.Clamp(nextX, -ArenaHalfWidth, ArenaHalfWidth);
                f.transform.position = pos;
            }

            // Active-frame onset VFX, projectile spawns, and sound cues!
            if (f.MoveAge == data.startup)
            {
                SpawnMoveOnsetVFXAndSound(idx, f, opp, pan);
            }

            // Smoothly chain into next 3-hit combo step AFTER follow-through (never chopping Jab at 0.30s on whiff!)
            int comboChainTick = f.MoveConnected ? (data.startup + data.active + 5) : (data.startup + data.active + 10);
            if (f.QueuedNextCombo && f.MoveAge >= comboChainTick)
            {
                MoveId next = f.CurrentMove == MoveId.Jab ? MoveId.Cross : MoveId.Finisher;
                StartMove(idx, f, next);
                return;
            }

            // End of move
            if (f.MoveAge >= data.TotalDuration)
            {
                if (!f.MoveConnected && !data.IsRoll && !data.IsDash)
                {
                    f.GuardLockoutTicks = (f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher) ? 14 : 8;
                }
                f.CurrentMove = MoveId.None;
                f.MoveAge = 0;
                f.MoveChargeTicks = 0;
                f.MoveConnected = false;
                f.MoveHitsLanded = 0;
                f.QueuedNextCombo = false;
            }
        }

        private void StepPhase2UltimateChoreography(int idx, SF4FighterController f, SF4FighterController opp, float pan)
        {
            switch (f.Hero)
            {
                case HeroId.WuYong:
                    // 奥义 · 瞬狱杀: Tick 12 phantom flash-step behind opponent, freeze them, flip Facing at tick 18!
                    if (f.MoveAge == 12)
                    {
                        float dir = f.Facing >= 0f ? 1f : -1f;
                        float oppX = opp.transform.position.x;
                        float behindX = oppX + dir * 1.12f;
                        if (behindX > ArenaHalfWidth - 0.16f)
                        {
                            behindX = ArenaHalfWidth - 0.16f;
                            opp.transform.position = new Vector3(behindX - 1.05f, opp.transform.position.y, 0f);
                        }
                        else if (behindX < -ArenaHalfWidth + 0.16f)
                        {
                            behindX = -ArenaHalfWidth + 0.16f;
                            opp.transform.position = new Vector3(behindX + 1.05f, opp.transform.position.y, 0f);
                        }
                        vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 1.05f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong), 1.55f, 0.36f);
                        f.transform.position = new Vector3(behindX, 0f, 0f);
                        vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 1.05f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong), 1.55f, 0.36f);
                        if (opp.InvulnTicks == 0)
                        {
                            opp.CurrentMove = MoveId.None;
                            opp.QueuedNextCombo = false;
                            opp.IsGuarding = false;
                            opp.IsMonkeyPerched = false;
                            opp.MonkeyPerchTicks = 0;
                            opp.IaidoChargeTicks = 0;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 24);
                            opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 24);
                        }
                        SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.92f, pan);
                    }
                    else if (f.MoveAge == 18)
                    {
                        float dx = opp.transform.position.x - f.transform.position.x;
                        if (Mathf.Abs(dx) >= 0.02f) f.Facing = dx > 0f ? 1f : -1f;
                    }
                    break;

                case HeroId.XuXiao:
                    // 奥义 · 军团裁决: Tick 4 chain pull-freeze, then heroic airborne vault-slam!
                    if (f.MoveAge == 4)
                    {
                        float signedGap = (opp.transform.position.x - f.transform.position.x) * f.Facing;
                        if (signedGap > 0.92f && signedGap <= 3.55f && opp.InvulnTicks == 0)
                        {
                            float pull = Mathf.Min(0.95f, signedGap - 0.92f);
                            Vector3 op = opp.transform.position;
                            op.x = Mathf.Clamp(op.x - f.Facing * pull, -ArenaHalfWidth, ArenaHalfWidth);
                            opp.transform.position = op;
                            opp.CurrentMove = MoveId.None;
                            opp.QueuedNextCombo = false;
                            opp.IsGuarding = false;
                            opp.IsMonkeyPerched = false;
                            opp.MonkeyPerchTicks = 0;
                            opp.IaidoChargeTicks = 0;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 20);
                            opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 20);
                        }
                    }
                    else if (f.MoveAge >= 10 && f.MoveAge <= 25)
                    {
                        float u = (f.MoveAge - 10) / 15f;
                        Vector3 p = f.transform.position;
                        p.y = Mathf.Sin(u * Mathf.PI) * 1.42f;
                        f.transform.position = p;
                        f.Velocity = Vector3.zero;
                    }
                    break;

                case HeroId.SunDeng:
                    // 奥义 · 擎天金箍: Celestial sky-vault up to 2.05m then thunderous pillar plunge!
                    if (f.MoveAge >= 4 && f.MoveAge <= 25)
                    {
                        float u = (f.MoveAge - 4) / 21f;
                        Vector3 p = f.transform.position;
                        p.y = Mathf.Sin(u * Mathf.PI) * 2.05f;
                        f.transform.position = p;
                        f.Velocity = Vector3.zero;
                    }
                    break;
            }
        }

        private void StepNeutralFighter(int idx, SF4FighterController f, SF4FighterController opp, FighterInputState input, int detectedDashDir, float pan)
        {
            bool grounded = f.transform.position.y <= 0.04f;
            float dist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);

            // Air attacks when jumping (`Weapon` -> diving `WeaponDown`, `Kick` -> diving `KickUp`)
            if (!grounded)
            {
                f.IsGuarding = false;
                f.IsCrouching = false;
                if (input.weaponPressed) { StartMove(idx, f, MoveId.WeaponDown); return; }
                if (input.kickPressed) { StartMove(idx, f, MoveId.KickUp); return; }
                return;
            }

            // Manual Crouch (`Down` neutral ducks High kicks, Shadow Darts & Xu Xiao Chain!)
            f.IsCrouching = input.vertical < 0 && input.moveX == 0;

            // Evasive Roll (`Down + Forward/Back` with 2-tick chord grace so Down+Weapon doesn't roll accidentally)
            if (input.vertical < 0 && input.moveX != 0 && !input.weaponPressed && !input.kickPressed && !input.shadowPressed && !input.rangedPressed)
            {
                rollChordGrace[idx]++;
                if (rollChordGrace[idx] >= 2)
                {
                    rollChordGrace[idx] = 0;
                    StartMove(idx, f, input.moveX == (int)f.Facing ? MoveId.RollForward : MoveId.RollBack);
                    SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.72f, pan);
                    return;
                }
            }
            else
            {
                rollChordGrace[idx] = 0;
            }

            // Double-Tap Dash / Close Bypass Hop (never hijack a directional Attack/Throw input on the same tick!)
            if (detectedDashDir != 0 && !input.weaponPressed && !input.weaponHeldHeavy && !input.kickPressed && !input.shadowPressed && !input.rangedPressed && !input.quickThrowPressed)
            {
                bool forward = detectedDashDir == (int)f.Facing;
                StartMove(idx, f, forward ? MoveId.DashForward : MoveId.DashBack);
                SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.68f, pan);
                return;
            }

            // Auto-Block + Fresh-Edge 8-Tick Perfect Parry (fresh Guard press OR fresh Back-pull ONLY!)
            bool holdingBack = input.moveX == -(int)f.Facing;
            bool freshBackEdge = holdingBack && prevBackHeld[idx] == 0;
            prevBackHeld[idx] = holdingBack ? 1 : 0;
            bool freshGuardEdge = input.guardHeld && prevGuardHeld[idx] == 0;
            prevGuardHeld[idx] = input.guardHeld ? 1 : 0;

            bool canGuard = f.GuardLockoutTicks == 0 && (input.guardHeld || input.moveX == 0 || holdingBack);
            f.IsGuarding = canGuard;
            if ((freshGuardEdge || freshBackEdge) && f.ParryCooldownTicks == 0)
            {
                f.ParryWindowTicks = 8;
                f.ParryCooldownTicks = 18;
            }
            // Regenerate guard posture both when actively advancing (+4/tick) AND when standing neutral (+2/tick)!
            if (!f.IsGuarding) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 4);
            else if (!input.guardHeld && input.moveX == 0 && f.StunTicks == 0) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 2);

            // Priority 1: Shadow / Directional Shadow Arts / Phase-2 Ultimate!
            if (input.shadowPressed && CanCastShadowOrUltimate(f))
            {
                DispatchShadowButton(idx, f, opp, input);
                return;
            }

            // Priority 2: Hero Signature Ranged / Ascension Perch
            if (input.rangedPressed && CanCastRanged(idx, f))
            {
                TriggerRangedSkill(idx, f, opp);
                return;
            }

            // Priority 3: Quick Throw (Gamepad RB or Contextual Throw — beats blocking opponents!)
            bool oppThrowable = opp.KnockdownTicks == 0 && !(opp.StunTicks > 0 && !opp.IsGuarding)
                && opp.transform.position.y <= 0.08f && !opp.IsMonkeyPerched;
            if (input.quickThrowPressed && dist <= ThrowMaxDist + 0.14f && oppThrowable)
            {
                StartMove(idx, f, input.moveX == -(int)f.Facing ? MoveId.ThrowBack : MoveId.ThrowForward);
                return;
            }

            // Priority 4: Hold-Weapon Heavy / Wu Yong Iaido Charge
            if (input.weaponHeldHeavy)
            {
                if (f.Hero == HeroId.WuYong && input.weaponHeld)
                {
                    f.IaidoChargeTicks = 12;
                }
                else
                {
                    StartMove(idx, f, MoveId.Heavy);
                }
                SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.80f, pan);
                return;
            }

            // Priority 5: 4-Way Directional Weapon + Close Throw (including Tick-Throw vs Blocking Defender!) + Neutral 3-Hit Combo
            if (input.weaponPressed)
            {
                bool canCloseThrow = dist <= ThrowMaxDist && oppThrowable && input.vertical == 0;
                if (canCloseThrow && input.moveX == (int)f.Facing) StartMove(idx, f, MoveId.ThrowForward);
                else if (canCloseThrow && input.moveX == -(int)f.Facing) StartMove(idx, f, MoveId.ThrowBack);
                else if (input.vertical > 0) StartMove(idx, f, MoveId.WeaponUp);
                else if (input.vertical < 0) StartMove(idx, f, MoveId.WeaponDown);
                else if (input.moveX == (int)f.Facing) StartMove(idx, f, MoveId.WeaponForward);
                else if (input.moveX == -(int)f.Facing) StartMove(idx, f, MoveId.WeaponBack);
                else StartMove(idx, f, MoveId.Jab);
                return;
            }

            // Priority 6: 5-Way Directional Kicks (including KickBack!)
            if (input.kickPressed)
            {
                StartMove(idx, f, ResolveKickDirection(f, input));
                return;
            }

            // Priority 7: Jump & Agile Wall-Jump!
            if (input.vertical > 0)
            {
                f.IsGuarding = false;
                f.IsCrouching = false;
                bool nearBackWall = SF4HeroCatalog.CanWallJump(f.Hero)
                    && holdingBack
                    && ((f.Facing > 0f && f.transform.position.x <= -ArenaHalfWidth + 0.55f)
                        || (f.Facing < 0f && f.transform.position.x >= ArenaHalfWidth - 0.55f));
                if (nearBackWall)
                {
                    f.InvulnTicks = 10;
                    f.Velocity = new Vector3(f.Facing * 4.4f, 6.8f, 0f);
                    ShowCallout("踏墙反跃！", 0.55f);
                }
                else
                {
                    f.Velocity = new Vector3(input.moveX * 2.75f, 6.35f, 0f);
                }
                SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.65f, pan);
                return;
            }

            // Priority 8: Grounded Footwork
            if (input.moveX != 0 && !f.IsCrouching)
            {
                float walk = SF4HeroCatalog.WalkSpeed(f.Hero, f.IsBeastForm);
                float speed = input.moveX == (int)f.Facing ? walk : walk * 0.78f;
                f.transform.position += new Vector3(input.moveX * speed * FixedDt, 0f, 0f);
                if ((tickCount % 18) == 0)
                {
                    SF4NativeBridge.Instance?.EmitSound("footstepStone", 0.42f, pan);
                }
            }
        }

        private static MoveId ResolveKickDirection(SF4FighterController f, FighterInputState input)
        {
            if (input.vertical > 0) return MoveId.KickUp;
            if (input.vertical < 0) return MoveId.KickDown;
            if (input.moveX == (int)f.Facing) return MoveId.KickForward;
            if (input.moveX == -(int)f.Facing) return MoveId.KickBack;
            return MoveId.Kick;
        }

        private void IntegratePhysicsAndFloorClamp(SF4FighterController f, float pan)
        {
            if (f.IsGrappleVictim) return;

            bool wasAirborne = f.transform.position.y > 0.08f;
            Vector3 p = f.transform.position + f.Velocity * FixedDt;
            Vector3 v = f.Velocity;

            // Unconditional gravity & floor clamp — NEVER sinks underground!
            if (p.y > 0f || v.y > 0f)
            {
                v.y -= 16.5f * FixedDt;
            }
            if (p.y <= 0f)
            {
                float impactVy = v.y;
                p.y = 0f;

                // Airborne juggled/launched fighter hitting the stone automatically transitions into grounded Knockdown!
                if (wasAirborne && f.StunTicks > 0 && f.KnockdownTicks == 0 && f.Health > 0 && impactVy < -2.2f)
                {
                    f.KnockdownTicks = 72;
                    f.KnockdownInitialTicks = 72;
                    f.StunTicks = 0;
                    f.StunInitialTicks = 0;
                    f.KnockdownBouncePending = true;
                }

                // Realistic single-bounce knockdown ground impact + dust + thud!
                if ((f.KnockdownTicks > 0 || f.Health <= 0) && f.KnockdownBouncePending && impactVy < -2.2f)
                {
                    f.KnockdownBouncePending = false;
                    v.y = 1.95f;
                    vfxPool?.SpawnGroundImpactDust(new Vector3(p.x, 0.04f, 0f), new Color(0.88f, 0.80f, 0.68f, 1f), 1.08f);
                    hitFeel?.TriggerImpact(new Vector2(0f, -0.35f), false, false);
                    SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.70f, pan);
                }
                else
                {
                    if (impactVy < -4.2f)
                    {
                        SF4NativeBridge.Instance?.EmitSound("footstepStone", 0.72f, pan);
                    }
                    if (v.y < 0f) v.y = 0f;
                }
            }

            // Wall-Splat bounce when heavily knocked into arena edge!
            if (f.StunTicks > 10 && Mathf.Abs(p.x) >= ArenaHalfWidth && Mathf.Abs(v.x) > 3.2f)
            {
                float bounceDir = p.x > 0f ? -1f : 1f;
                v.x = bounceDir * 2.4f;
                v.y = Mathf.Max(v.y, 2.8f);
                f.StunTicks += 16;
                hitFeel?.TriggerImpact(new Vector2(bounceDir, 0.2f), true, false);
                vfxPool?.SpawnSparkImpact(new Vector3(p.x, 1.1f, 0f), new Color(1.4f, 1.2f, 0.9f, 1f), 1.35f, 0.28f, true);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.82f, pan);
                ShowCallout("撞墙反弹！", 0.65f);
            }

            // Grounded friction stops knockback crisply; mid-air preserves parabolic jump arc so forward jumps cleanly vault opponents!
            float xDamp = p.y <= 0.01f
                ? 0.86f
                : ((f.StunTicks > 0 || f.KnockdownTicks > 0) ? 0.96f : 0.992f);
            v.x *= xDamp;
            if (Mathf.Abs(v.x) < 0.02f) v.x = 0f;
            p.x = Mathf.Clamp(p.x, -ArenaHalfWidth, ArenaHalfWidth);
            f.transform.position = p;
            f.Velocity = v;
        }

        private bool CanCastShadowOrUltimate(SF4FighterController f) => f.Energy >= ShadowArtCost;

        private bool CanCastRanged(int idx, SF4FighterController f)
        {
            if (f.Hero == HeroId.WuYong)
            {
                var comp = propsDirector?.GetCompanion(idx);
                return comp != null && comp.IsRaidReady;
            }
            return f.RangedCooldownTicks == 0;
        }

        private void DispatchShadowButton(int idx, SF4FighterController f, SF4FighterController opp, FighterInputState input)
        {
            bool wantsPhase2 = f.IsPhase2UltimateReady && (input.vertical > 0 || (input.moveX == 0 && input.vertical == 0));

            // Liu Quanwei in Human Form casts EmperorTransform FIRST and swaps to 3D Shadow Beast at startup frame!
            if (f.Hero == HeroId.LiuQuanwei && !f.IsBeastForm)
            {
                f.Energy = Mathf.Max(0, f.Energy - ShadowArtCost);
                TriggerDirectionalShadowArt(idx, f, MoveId.EmperorTransform);
                return;
            }

            if (wantsPhase2)
            {
                TriggerPhase2Ultimate(idx, f, opp);
                return;
            }

            // Hero-specific Directional Shadow Arts!
            f.Energy = Mathf.Max(0, f.Energy - ShadowArtCost);
            MoveId art;
            switch (f.Hero)
            {
                case HeroId.WuYong:
                    art = (input.moveX == -(int)f.Facing || input.vertical < 0) ? MoveId.ShogunDespotism : MoveId.ShogunFierce;
                    break;
                case HeroId.XuXiao:
                    art = (input.vertical < 0 || opp.KnockdownTicks > 0) ? MoveId.LegionShadowDown : MoveId.LegionShadowForward;
                    break;
                case HeroId.SunDeng:
                    f.MonkeyAuraTicks = 280;
                    art = MoveId.MonkeyHeavenlyPillar;
                    break;
                case HeroId.LiuQuanwei:
                    art = (input.moveX == (int)f.Facing && input.vertical == 0) ? MoveId.EmperorBeastLunge : MoveId.EmperorBeastJump;
                    break;
                default:
                    art = MoveId.ShadowArt;
                    break;
            }
            TriggerDirectionalShadowArt(idx, f, art);
        }

        private void TriggerDirectionalShadowArt(int idx, SF4FighterController f, MoveId art)
        {
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
            StartMove(idx, f, art);

            // Hero-differentiated Shadow Art signature onset VFX!
            switch (art)
            {
                case MoveId.ShogunFierce:
                case MoveId.ShogunDespotism:
                    vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 1.12f, sig * 1.45f, 0.25f, 1.65f, 0.34f);
                    vfxPool?.SpawnSlash3D(f.transform.position + new Vector3(f.Facing * 0.62f, 1.15f, 0f),
                        Quaternion.Euler(-24f, f.Facing >= 0 ? 0f : 180f, 34f), sig * 1.4f, 1.35f, 0.30f, wide: false);
                    vfxPool?.SpawnSlash3D(f.transform.position + new Vector3(f.Facing * 0.62f, 1.15f, -0.05f),
                        Quaternion.Euler(22f, f.Facing >= 0 ? 0f : 180f, -34f), sig * 1.4f, 1.35f, 0.30f, wide: false);
                    break;

                case MoveId.LegionShadowForward:
                case MoveId.LegionShadowDown:
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(f.Facing * 0.55f, 1.40f, 0f), sig * 1.4f, 2.65f, 0.36f);
                    vfxPool?.SpawnGroundFissure(f.transform.position + new Vector3(f.Facing * 0.85f, 0f, 0f), f.Facing, sig, 1.35f, 1.55f);
                    vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 1.12f, sig * 1.4f, 0.30f, 1.85f, 0.36f);
                    break;

                case MoveId.MonkeyHeavenlyPillar:
                    propsDirector?.ShowSunDengPillar(idx, f.transform.position.x, 0.95f, vfxPool);
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.65f, sig * 1.5f, 3.0f, 0.38f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(-0.6f, 0.35f, 0f), 1.95f, 0.66f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(0.6f, 0.35f, 0f), 1.95f, 0.66f);
                    vfxPool?.SpawnGroundFissure(f.transform.position, f.Facing, sig, 1.45f, 1.65f);
                    break;

                case MoveId.EmperorTransform:
                case MoveId.EmperorBeastLunge:
                case MoveId.EmperorBeastJump:
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.45f, sig * 1.5f, 2.85f, 0.38f);
                    vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 1.12f, new Color(2.4f, 0.48f, 3.2f, 1f), 0.28f, 1.95f, 0.38f);
                    vfxPool?.SpawnBeastClawRip(f.transform.position + Vector3.up * 1.08f, f.Facing, heavy: true);
                    break;
            }

            vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 1.0f, sig * 0.9f, 1.95f, 0.58f);
            ShowCallout(SF4HeroCatalog.ShadowArtBanner(f.Hero, art), 0.85f);
            SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.90f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(1, 0.84f);
        }

        private void TriggerPhase2Ultimate(int idx, SF4FighterController f, SF4FighterController opp)
        {
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
            f.Energy = 0;

            StartMove(idx, f, MoveId.Phase2Ultimate);
            hitFeel?.TriggerPhase2Ultimate(idx, f.Facing, f.Hero);
            vfxPool?.SpawnUltimateSuperFlash(f.transform.position, f.Hero);

            // Hero-specific Phase-2 Ultimate Signature Opening Spectacle!
            switch (f.Hero)
            {
                case HeroId.WuYong:
                    propsDirector?.TriggerWuYongRetainerRaid(idx, f, opp, vfxPool, bypassCooldown: true);
                    vfxPool?.SpawnSlash3D(f.transform.position + new Vector3(f.Facing * 0.7f, 1.18f, 0f),
                        Quaternion.Euler(-28f, f.Facing >= 0 ? 0f : 180f, 38f), sig * 1.6f, 1.55f, 0.36f, wide: true);
                    vfxPool?.SpawnSlash3D(f.transform.position + new Vector3(f.Facing * 0.7f, 1.18f, -0.06f),
                        Quaternion.Euler(26f, f.Facing >= 0 ? 0f : 180f, -38f), sig * 1.6f, 1.55f, 0.36f, wide: true);
                    SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.96f, pan);
                    break;

                case HeroId.XuXiao:
                    propsDirector?.TriggerXuXiaoChain(idx, f, opp, true);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(-0.75f, 1.5f, 0f), sig * 1.5f, 3.1f, 0.44f);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(0.75f, 1.5f, 0f), sig * 1.5f, 3.1f, 0.44f);
                    vfxPool?.SpawnGroundFissure(f.transform.position, f.Facing, sig, 1.65f, 2.0f);
                    break;

                case HeroId.SunDeng:
                    f.MonkeyAuraTicks = 360;
                    propsDirector?.ShowSunDengPillar(idx, f.transform.position.x, 1.35f, vfxPool);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(-0.85f, 0.42f, 0.06f), 2.15f, 0.78f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(0f, 0.65f, -0.04f), 2.35f, 0.82f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(0.85f, 0.42f, 0.06f), 2.15f, 0.78f);
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.6f, sig * 1.6f, 3.2f, 0.44f);
                    break;

                case HeroId.LiuQuanwei:
                    vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 1.15f, new Color(2.8f, 0.55f, 3.8f, 1f), 0.30f, 2.45f, 0.45f);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(-0.6f, 1.55f, 0f), sig * 1.6f, 3.1f, 0.42f);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(0.6f, 1.55f, 0f), sig * 1.6f, 3.1f, 0.42f);
                    vfxPool?.SpawnBeastClawRip(f.transform.position + Vector3.up * 1.10f, f.Facing, heavy: true);
                    SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.96f, pan);
                    break;
            }

            SF4NativeBridge.Instance?.EmitSound("phase2SlowMoBoom", 0.98f, pan);
            SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.90f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
        }

        private void TriggerRangedSkill(int idx, SF4FighterController f, SF4FighterController opp)
        {
            if (f.Hero == HeroId.WuYong)
            {
                if (propsDirector != null && propsDirector.TriggerWuYongRetainerRaid(idx, f, opp, vfxPool))
                {
                    ShowCallout("死士突袭！", 0.70f);
                }
                return;
            }
            if (f.Hero == HeroId.SunDeng)
            {
                // Climb atop the Dragon Monkey Pillar (`Y = 1.88m`) — evades low/mid grounded strikes!
                f.RangedCooldownTicks = RangedCooldownMax;
                f.IsMonkeyPerched = true;
                f.MonkeyPerchTicks = 150;
                perchBackGrace[idx] = 0;
                f.Velocity = Vector3.zero;
                f.transform.position = new Vector3(f.transform.position.x, 1.88f, 0f);
                propsDirector?.ShowSunDengPillar(idx, f.transform.position.x, 2.5f, vfxPool);
                ShowCallout("腾云攀棍！", 0.70f);
                SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.88f, Mathf.Clamp(f.transform.position.x / 4f, -0.7f, 0.7f));
                return;
            }
            if (f.Hero == HeroId.LiuQuanwei)
            {
                f.RangedCooldownTicks = f.IsBeastForm ? 95 : RangedCooldownMax;
                StartMove(idx, f, MoveId.Ranged);
                return;
            }

            // Xu Xiao 26-Link Shadow Chain!
            f.RangedCooldownTicks = RangedCooldownMax;
            StartMove(idx, f, MoveId.Ranged);
        }

        private void SpawnMoveOnsetVFXAndSound(int idx, SF4FighterController f, SF4FighterController opp, float pan)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);

            if (f.CurrentMove == MoveId.Ranged)
            {
                if (f.Hero == HeroId.XuXiao)
                {
                    float dx = (opp.transform.position.x - f.transform.position.x) * f.Facing;
                    bool willReach = dx >= 0f && dx <= 4.35f && !opp.IsCrouching && !opp.IsMonkeyPerched && opp.KnockdownTicks == 0 && opp.InvulnTicks == 0;
                    propsDirector?.TriggerXuXiaoChain(idx, f, opp, willReach);
                    Color forgeGold = new Color(1.95f, 0.92f, 0.26f, 1f);
                    Vector3 castPt = f.LeftHandTransform != null ? f.LeftHandTransform.position : f.transform.position + new Vector3(f.Facing * 0.42f, 1.18f, 0f);
                    vfxPool?.SpawnStateRing(castPt, forgeGold, 0.10f, 0.44f, 0.24f);
                    vfxPool?.SpawnShadowSmokePlume(castPt, forgeGold, smokeCount: 6, emberCount: 12, spreadRadius: 0.32f);
                    if (willReach)
                    {
                        Vector3 hitPt = opp.ChestTransform != null ? opp.ChestTransform.position : opp.transform.position + Vector3.up * 1.12f;
                        vfxPool?.SpawnStateRing(hitPt, forgeGold, 0.18f, 0.85f, 0.28f);
                        vfxPool?.SpawnSparkImpact(hitPt, forgeGold * 1.25f, 1.35f, 0.32f, heavy: true);
                    }
                }
                else if (f.Hero == HeroId.LiuQuanwei)
                {
                    propsDirector?.SpawnLiuShadowDart(idx, f, vfxPool);
                }
                return;
            }

            if (SF4HeroCatalog.IsKickMove(f.CurrentMove))
            {
                vfxPool?.SpawnKickWindArc(f.SampleStrikeLimbPosition(true), f.Facing, f.CurrentMove);
                SF4NativeBridge.Instance?.EmitSound("kickWhoosh", 0.76f, pan);
                return;
            }
            if (f.CurrentMove == MoveId.ThrowForward || f.CurrentMove == MoveId.ThrowBack || f.CurrentMove == MoveId.RollForward || f.CurrentMove == MoveId.RollBack || f.CurrentMove == MoveId.DashForward || f.CurrentMove == MoveId.DashBack)
            {
                SF4NativeBridge.Instance?.EmitSound("vocalEffortLight", 0.72f, pan);
                return;
            }

            bool wide = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                || SF4HeroCatalog.IsShadowMove(f.CurrentMove) || f.CurrentMove == MoveId.MonkeyAscensionPlunge;

            string swingCue = f.Hero switch
            {
                HeroId.WuYong => wide ? "odachiSlice" : "bladeWhooshLight",
                HeroId.XuXiao => wide ? "greatswordChime" : "bladeWhooshHeavy",
                HeroId.SunDeng => wide ? "monkeyStaffCrack" : "bladeWhooshLight",
                _ => f.IsBeastForm ? "emperorBeastClaw" : (wide ? "bladeWhooshHeavy" : "bladeWhooshLight")
            };
            SF4NativeBridge.Instance?.EmitSound(swingCue, wide ? 0.88f : 0.72f, pan);

            // Liu Quanwei Shadow Beast strikes tear the air with triple parallel violet-crimson claw arcs!
            if (f.Hero == HeroId.LiuQuanwei && f.IsBeastForm)
            {
                vfxPool?.SpawnBeastClawRip(f.transform.position + Vector3.up * 1.08f, f.Facing, heavy: wide);
                return;
            }

            float pitch = f.CurrentMove == MoveId.WeaponUp ? -32f : (f.CurrentMove == MoveId.WeaponDown ? 24f : (wide ? 10f : -14f));
            float roll = f.CurrentMove == MoveId.Cross ? -22f : (wide ? -8f : 16f);
            Quaternion slashRot = Quaternion.Euler(pitch, f.Facing >= 0 ? 0f : 180f, roll);
            vfxPool?.SpawnSlash3D(
                f.transform.position + new Vector3(f.Facing * 0.56f, 1.12f, 0f),
                slashRot,
                sig,
                wide ? 1.32f : 0.96f,
                wide ? 0.28f : 0.20f,
                wide
            );
        }

        private void HandleRetainerRaidHit(int ownerIdx, Vector3 contactPt)
        {
            var owner = fighters[ownerIdx];
            var def = fighters[1 - ownerIdx];
            if (def.Health <= 0 || def.InvulnTicks > 0 || koSequenceActive || AnyChoreographyActive) return;

            var comp = propsDirector?.GetCompanion(ownerIdx);
            bool isSecondSlash = comp != null && comp.Phase == SF4ShogunCompanion.CompanionPhase.Strike2;
            float hitDir = comp != null ? comp.Facing : owner.Facing;
            int rawDmg = isSecondSlash ? 200 : 180;
            bool armorAbsorbed = def.IsHyperArmored;
            int dmg = armorAbsorbed ? Mathf.Max(20, Mathf.RoundToInt(rawDmg * 0.45f)) : rawDmg;
            def.Health = Mathf.Max(0, def.Health - dmg);

            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);
            if (armorAbsorbed)
            {
                def.TriggerHitRecoil(hitDir, false, false, false, armorAbsorbed: true);
                vfxPool?.SpawnSparkImpact(contactPt, new Color(1.8f, 2.0f, 2.4f, 1f), 1.25f, 0.26f, false);
                vfxPool?.SpawnHyperArmorPulse(def.transform.position + Vector3.up * 1.10f);
                RecordHitPopup(1 - ownerIdx, dmg, kind: 0, contactPt);
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.86f, pan);
                ShowCallout("霸 体！", 0.55f);
            }
            else
            {
                def.CurrentMove = MoveId.None;
                def.QueuedNextCombo = false;
                def.IsGuarding = false;
                def.IsMonkeyPerched = false;
                def.MonkeyPerchTicks = 0;
                def.IaidoChargeTicks = 0;
                def.StunTicks = isSecondSlash ? 32 : 24;
                def.StunInitialTicks = def.StunTicks;
                def.Energy = Mathf.Max(0, def.Energy - (isSecondSlash ? 12 : 8));
                def.Velocity = new Vector3(hitDir * (isSecondSlash ? 2.1f : 0.65f), 0f, 0f);
                def.TriggerHitRecoil(hitDir, isSecondSlash, false, false);

                // Do NOT inflict global hitStopTicks on autonomous puppet hits so Wu Yong's player inputs are never frozen!
                hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), isSecondSlash, false);
                vfxPool?.SpawnSparkImpact(contactPt, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong), isSecondSlash ? 1.65f : 1.35f, 0.34f, heavy: isSecondSlash);
                if (isSecondSlash)
                {
                    vfxPool?.SpawnStateRing(contactPt, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.45f, 0.22f, 1.30f, 0.26f);
                }
                RecordHitPopup(1 - ownerIdx, dmg, kind: 3, contactPt);
                SF4NativeBridge.Instance?.EmitSound(isSecondSlash ? "hitHeavy" : "hitLight", 0.90f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(isSecondSlash ? 1 : 0, isSecondSlash ? 0.85f : 0.65f);
            }

            owner.Energy = Mathf.Min(100, owner.Energy + (isSecondSlash ? 14 : 12));
            comboCount[ownerIdx]++;
            comboDamage[ownerIdx] += dmg;
            if (ownerIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
            CheckDefeatOrRevive(ownerIdx, 1 - ownerIdx, pan);
        }

        private void HandleShadowDartHit(int ownerIdx, Vector3 contactPt, bool isBeast, float dartDir)
        {
            var owner = fighters[ownerIdx];
            var def = fighters[1 - ownerIdx];
            if (def.Health <= 0 || def.InvulnTicks > 0 || koSequenceActive || AnyChoreographyActive) return;

            float hitDir = Mathf.Abs(dartDir) > 0.01f ? Mathf.Sign(dartDir) : owner.Facing;
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);
            if (def.IsGuarding)
            {
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - 120);
                def.TriggerGuardImpactFlash();
                if (def.GuardMeter == 0)
                {
                    def.IsGuarding = false;
                    def.StunTicks = 48;
                    def.StunInitialTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(hitDir, true, false, false);
                    hitStopTicks = 8;
                    hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), true, true);
                    vfxPool?.SpawnGuardBreakShatter(contactPt, hitDir);
                    RecordHitPopup(1 - ownerIdx, 0, kind: 4, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.95f, pan);
                    ShowCallout("破 防！", 0.85f);
                }
                else
                {
                    def.StunTicks = 12;
                    def.StunInitialTicks = 12;
                    def.Velocity = new Vector3(hitDir * 0.65f, 0f, 0f);
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 0.95f, 0.22f, false);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.82f, pan);
                }
                return;
            }

            int rawDmg = isBeast ? 290 : 250;
            bool armorAbsorbed = def.IsHyperArmored;
            int dmg = armorAbsorbed ? Mathf.Max(20, Mathf.RoundToInt(rawDmg * 0.45f)) : rawDmg;
            def.Health = Mathf.Max(0, def.Health - dmg);

            if (armorAbsorbed)
            {
                def.TriggerHitRecoil(hitDir, false, false, false, armorAbsorbed: true);
                vfxPool?.SpawnSparkImpact(contactPt, new Color(1.8f, 2.0f, 2.4f, 1f), 1.20f, 0.24f, false);
                vfxPool?.SpawnHyperArmorPulse(def.transform.position + Vector3.up * 1.10f);
                RecordHitPopup(1 - ownerIdx, dmg, kind: 0, contactPt);
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.84f, pan);
                ShowCallout("霸 体！", 0.55f);
            }
            else
            {
                def.CurrentMove = MoveId.None;
                def.QueuedNextCombo = false;
                def.IsGuarding = false;
                def.IsMonkeyPerched = false;
                def.MonkeyPerchTicks = 0;
                def.IaidoChargeTicks = 0;
                def.StunTicks = 26;
                def.StunInitialTicks = 26;
                def.Velocity = new Vector3(hitDir * 2.1f, 0f, 0f);
                def.TriggerHitRecoil(hitDir, false, false, false);
                hitStopTicks = 5;
                vfxPool?.SpawnSparkImpact(contactPt, SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei), 1.35f, 0.30f, false);
                RecordHitPopup(1 - ownerIdx, dmg, kind: 3, contactPt);
                SF4NativeBridge.Instance?.EmitSound("hitLight", 0.84f, pan);
            }
            owner.Energy = Mathf.Min(100, owner.Energy + 14);
            comboCount[ownerIdx]++;
            comboDamage[ownerIdx] += dmg;
            if (ownerIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
            CheckDefeatOrRevive(ownerIdx, 1 - ownerIdx, pan);
        }

        private bool TryResolveBladeClash()
        {
            var a = fighters[0];
            var b = fighters[1];
            if (a.CurrentMove == MoveId.None || b.CurrentMove == MoveId.None) return false;
            if (SF4HeroCatalog.IsKickMove(a.CurrentMove) || SF4HeroCatalog.IsKickMove(b.CurrentMove)) return false;
            if (a.CurrentMove == MoveId.Ranged || b.CurrentMove == MoveId.Ranged) return false;

            bool aThrow = a.CurrentMove == MoveId.ThrowForward || a.CurrentMove == MoveId.ThrowBack;
            bool bThrow = b.CurrentMove == MoveId.ThrowForward || b.CurrentMove == MoveId.ThrowBack;
            if (aThrow || bThrow)
            {
                if (aThrow && bThrow && Mathf.Abs(a.MoveAge - b.MoveAge) <= 6 && Mathf.Abs(a.transform.position.x - b.transform.position.x) <= ThrowMaxDist + 0.25f)
                {
                    a.CurrentMove = MoveId.None; b.CurrentMove = MoveId.None;
                    a.Velocity = new Vector3(-a.Facing * 3.8f, 0f, 0f);
                    b.Velocity = new Vector3(-b.Facing * 3.8f, 0f, 0f);
                    hitStopTicks = 7;
                    Vector3 mid = (a.transform.position + b.transform.position) * 0.5f + Vector3.up * 1.1f;
                    vfxPool?.SpawnParryBurst(mid);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, 0f);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.85f);
                    ShowCallout("拆 投！", 0.72f);
                    return true;
                }
                return false;
            }

            var da = SF4HeroCatalog.FrameData(a.Hero, a.CurrentMove, a.IsBeastForm, a.MoveChargeTicks);
            var db = SF4HeroCatalog.FrameData(b.Hero, b.CurrentMove, b.IsBeastForm, b.MoveChargeTicks);
            bool aActive = a.MoveAge >= da.startup && a.MoveAge < da.startup + da.active && !a.MoveConnected && !da.isShadowSkill;
            bool bActive = b.MoveAge >= db.startup && b.MoveAge < db.startup + db.active && !b.MoveConnected && !db.isShadowSkill;
            if (!aActive || !bActive) return false;
            if (Mathf.Abs(a.transform.position.x - b.transform.position.x) > 2.35f) return false;
            if (Mathf.Abs(a.transform.position.y - b.transform.position.y) > 0.75f) return false;
            // Both fighters must be roughly facing one another for blades to clash
            if ((b.transform.position.x - a.transform.position.x) * a.Facing < -0.25f) return false;
            if ((a.transform.position.x - b.transform.position.x) * b.Facing < -0.25f) return false;

            a.MoveConnected = true; b.MoveConnected = true;
            a.CurrentMove = MoveId.None; b.CurrentMove = MoveId.None;
            a.Velocity = new Vector3(-a.Facing * 3.2f, 0f, 0f);
            b.Velocity = new Vector3(-b.Facing * 3.2f, 0f, 0f);
            a.TriggerGuardImpactFlash(); b.TriggerGuardImpactFlash();
            hitStopTicks = 9;
            Vector3 clashPt = (a.transform.position + b.transform.position) * 0.5f + Vector3.up * 1.15f;
            hitFeel?.TriggerImpact(Vector2.right, true, true);
            vfxPool?.SpawnBladeClashExplosion(clashPt);
            SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.96f, 0f);
            SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);
            ShowCallout("拼刀！", 0.78f);
            return true;
        }

        private void StartMove(int idx, SF4FighterController f, MoveId move, int chargeTicks = 0)
        {
            if (idx == 0)
            {
                if (move == lastPlayerMove) playerRepeatCount++;
                else { lastPlayerMove = move; playerRepeatCount = 1; }
            }
            var data = SF4HeroCatalog.FrameData(f.Hero, move, f.IsBeastForm, chargeTicks);
            f.CurrentMove = move;
            f.MoveAge = 0;
            f.MoveChargeTicks = chargeTicks;
            f.MoveConnected = false;
            f.MoveHitsLanded = 0;
            f.QueuedNextCombo = false;
            f.IsGuarding = false;
            f.IsCrouching = false;
            if (data.invulnEnd > 0) f.InvulnTicks = Mathf.Max(f.InvulnTicks, data.invulnEnd);
            f.ResetBladeSample();
            f.PlayMoveAnimation(move);
            if (data.breaksBlock && !data.isShadowSkill && !data.IsThrow)
            {
                // Do NOT call SampleStrikeLimbPosition here — it would seed prevBladeBase/Tip on tick 0 windup!
                Vector3 warnPt = f.transform.position + new Vector3(f.Facing * 0.45f, 1.18f, 0f);
                vfxPool?.SpawnUnblockableGlint(warnPt);
                float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
                SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.80f, pan);
            }
        }

        private bool ResolveStrikes(int atkIdx, int defIdx, bool deferKoAndKeepVictimMove = false)
        {
            if (koSequenceActive || matchOver || AnyChoreographyActive) return false;

            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (atk.CurrentMove == MoveId.None) return false;

            var data = SF4HeroCatalog.FrameData(atk.Hero, atk.CurrentMove, atk.IsBeastForm, atk.MoveChargeTicks);
            if (data.active <= 0 || data.hitCount <= 0) return false;
            if (atk.MoveAge < data.startup || atk.MoveAge >= data.startup + data.active) return false;

            // Liu Quanwei Ranged fires an independent 3D Shadow Kunai projectile (resolved in StepCombatProps60Hz)
            if (atk.CurrentMove == MoveId.Ranged && atk.Hero == HeroId.LiuQuanwei) return false;

            // Sun Deng perched high evades low/mid strikes & gains +14 shadow energy!
            if (def.IsMonkeyPerched && !data.isHigh && !data.isPhase2Ultimate && atk.CurrentMove != MoveId.MonkeyHeavenlyPillar && atk.CurrentMove != MoveId.EmperorTransform)
            {
                if (atk.MoveAge == data.startup)
                {
                    def.Energy = Mathf.Min(100, def.Energy + 14);
                    ShowCallout("攀棍闪避！", 0.55f);
                }
                return false;
            }

            // High attacks whiff cleanly over a manual crouching defender (unless airborne diving overhead!)
            if (data.isHigh && def.IsCrouching && atk.transform.position.y <= 0.12f && atk.CurrentMove != MoveId.WeaponUp && atk.CurrentMove != MoveId.MonkeyAscensionPlunge && atk.CurrentMove != MoveId.MonkeyHeavenlyPillar)
            {
                return false;
            }

            int allowedHits = Mathf.Max(1, data.hitCount);
            if (atk.MoveHitsLanded >= allowedHits) return false;
            int hitSpacing = Mathf.Max(1, data.active / allowedHits);
            if (atk.MoveHitsLanded > 0 && (atk.MoveAge - data.startup) < atk.MoveHitsLanded * hitSpacing) return false;

            float dxSigned = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
            float absDx = Mathf.Abs(def.transform.position.x - atk.transform.position.x);
            HitZone hitZone = data.isHigh ? HitZone.High : (data.isLow ? HitZone.Low : HitZone.Mid);
            Vector3 contactPt = def.transform.position + new Vector3(-atk.Facing * 0.22f, 1.08f, 0f);
            bool hitValid;

            if (data.IsThrow)
            {
                hitValid = absDx <= ThrowMaxDist + 0.18f
                    && def.KnockdownTicks == 0
                    && def.InvulnTicks == 0
                    && def.transform.position.y <= 0.10f
                    && !def.IsMonkeyPerched;
            }
            else if (atk.CurrentMove == MoveId.Ranged && atk.Hero == HeroId.XuXiao)
            {
                hitValid = dxSigned >= -0.25f && dxSigned <= 4.35f && !def.IsCrouching && !def.IsMonkeyPerched && def.KnockdownTicks == 0 && def.InvulnTicks == 0;
            }
            else
            {
                float prevT = Mathf.Clamp01((atk.MoveAge - 1 - data.startup) / (float)Mathf.Max(1, data.active));
                float curT = Mathf.Clamp01((atk.MoveAge - data.startup) / (float)Mathf.Max(1, data.active));
                hitValid = SF4Collision.TestStrikeContact(atk, def, atk.CurrentMove, prevT, curT, data.hitsDowned, out hitZone, out contactPt);
            }

            if (!hitValid) return false;

            // 3-Stage Grapple / Throw entry (clinch with reactive Throw Tech window -> overhead hoist/suplex -> ground slam!)
            if (data.IsThrow)
            {
                atk.MoveConnected = true;
                atk.MoveHitsLanded = 1;
                BeginThrowChoreography(atkIdx, defIdx, atk.CurrentMove == MoveId.ThrowBack);
                return false;
            }

            atk.MoveConnected = true;
            // Synchronize multi-hit counter with current active slice so late final-slice strikes ALWAYS trigger knockdown!
            int curSlice = Mathf.Clamp((atk.MoveAge - data.startup) / hitSpacing, 0, allowedHits - 1);
            atk.MoveHitsLanded = Mathf.Max(atk.MoveHitsLanded + 1, curSlice + 1);
            bool isFinalHitOfMove = atk.MoveHitsLanded >= allowedHits;
            bool heavy = data.hitStop >= 9 || data.isPhase2Ultimate || data.isShadowSkill;
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);

            // Wu Yong ShogunDespotism frontal damage absorption (ticks 0..24: absorbs incoming frontal strikes into Shadow Energy!)
            if (def.Hero == HeroId.WuYong && def.CurrentMove == MoveId.ShogunDespotism && def.MoveAge <= 24
                && !data.isPhase2Ultimate && (atk.transform.position.x - def.transform.position.x) * def.Facing >= -0.25f)
            {
                def.Energy = Mathf.Min(100, def.Energy + 14);
                def.TriggerGuardImpactFlash();
                vfxPool?.SpawnStateRing(contactPt, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.6f, 0.20f, 1.35f, 0.28f);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.88f, pan);
                ShowCallout("霸道吞噬！", 0.65f);
                return false;
            }

            // Perfect Parry check!
            if (!data.breaksBlock && def.IsGuarding && def.ParryWindowTicks > 0)
            {
                def.ParryWindowTicks = 0;
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 240);
                def.Energy = Mathf.Min(100, def.Energy + 22);
                def.TriggerGuardImpactFlash();
                atk.CurrentMove = MoveId.None;
                atk.StunTicks = 30;
                atk.StunInitialTicks = 30;
                hitStopTicks = 7;
                if (defIdx == 0) parryCountP1++;
                hitFeel?.TriggerImpact(new Vector2(-atk.Facing, 0.2f), true, true);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);
                ShowCallout("精准弹反！", 0.78f);
                return false;
            }

            // Standard Block / Guard Break check (Crouch cleanly blocks lows with zero posture drain!)
            if (!data.breaksBlock && def.IsGuarding)
            {
                int drain = (data.isLow && def.IsCrouching) ? 0
                    : ((atk.CurrentMove == MoveId.Heavy || atk.CurrentMove == MoveId.Finisher) ? 360 : 140);
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - drain);
                def.TriggerGuardImpactFlash();

                // Corner pushback recoil onto attacker so blocking in the corner never glues fighters together!
                if (Mathf.Abs(def.transform.position.x) >= ArenaHalfWidth - 0.14f)
                {
                    atk.Velocity = new Vector3(-atk.Facing * 2.25f, atk.Velocity.y, 0f);
                }

                // Liu Quanwei Beast Form 12% lifesteal on blocked claw strikes too!
                if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick)
                {
                    int heal = Mathf.RoundToInt(data.damage * 0.12f);
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                    RecordHitPopup(atkIdx, heal, kind: 5, atk.transform.position + Vector3.up * 1.45f);
                }

                if (def.GuardMeter == 0)
                {
                    def.IsGuarding = false;
                    def.StunTicks = 48;
                    def.StunInitialTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(atk.Facing, true, hitZone == HitZone.High, hitZone == HitZone.Low);
                    hitStopTicks = 8;
                    hitFeel?.TriggerImpact(new Vector2(atk.Facing, 0.1f), true, true);
                    vfxPool?.SpawnGuardBreakShatter(contactPt, atk.Facing);
                    RecordHitPopup(defIdx, 0, kind: 4, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.95f, pan);
                    ShowCallout("破 防！", 0.85f);
                }
                else
                {
                    def.StunTicks = Mathf.Max(10, data.blockStunTicks);
                    def.StunInitialTicks = def.StunTicks;
                    def.Velocity = new Vector3(atk.Facing * (isFinalHitOfMove ? 1.55f : 0.45f), 0f, 0f);
                    hitStopTicks = 4;
                    hitFeel?.TriggerImpact(new Vector2(atk.Facing, 0f), false, false);
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 1.05f, 0.24f, heavy: false);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.84f, pan);
                }
                atk.Energy = Mathf.Min(100, atk.Energy + 10);
                def.Energy = Mathf.Min(100, def.Energy + 8);
                SF4NativeBridge.Instance?.EmitHaptic(0, 0.65f);
                return false;
            }

            // Hyper-Armor absorption (takes 45% dmg, ZERO stun / move interrupt, steel-white flash!)
            bool armorAbsorbed = def.IsHyperArmored && !data.breaksBlock && !data.isPhase2Ultimate && !data.IsThrow;

            // Clean Hit / Counter-Hit / Head-Hit damage scaling!
            bool counterHit = !armorAbsorbed && def.CurrentMove != MoveId.None
                && def.MoveAge < SF4HeroCatalog.FrameData(def.Hero, def.CurrentMove, def.IsBeastForm, def.MoveChargeTicks).startup;
            float mult = 1.0f;
            if (atk.IsBeastForm) mult *= 1.12f;
            if (atk.MonkeyAuraTicks > 0 || atk.ShadowEmpowerTicks > 0) mult *= 1.12f;
            if (def.IsBeastForm) mult *= 1.08f;
            if (counterHit) mult *= 1.28f;
            if (hitZone == HitZone.High && !data.isPhase2Ultimate) mult *= 1.12f;
            if (armorAbsorbed) mult *= 0.45f;
            mult *= ComboScaleTable[Mathf.Clamp(comboCount[atkIdx], 0, ComboScaleTable.Length - 1)];

            int finalDmg = Mathf.Max(20, Mathf.RoundToInt(data.damage * mult));
            def.Health = Mathf.Max(0, def.Health - finalDmg);

            bool willTriggerImpaleFlip = !armorAbsorbed && def.Health > 0
                && atk.Hero == HeroId.WuYong
                && (atk.CurrentMove == MoveId.WeaponForward || atk.CurrentMove == MoveId.ShogunFierce);
            bool willTriggerChainYank = !armorAbsorbed && def.Health > 0
                && atk.Hero == HeroId.XuXiao
                && atk.CurrentMove == MoveId.Ranged;

            if (armorAbsorbed)
            {
                def.TriggerHitRecoil(atk.Facing, false, false, false, armorAbsorbed: true);
                hitStopTicks = 5;
                vfxPool?.SpawnSparkImpact(contactPt, new Color(1.8f, 2.0f, 2.4f, 1f), 1.30f, 0.26f, false);
                vfxPool?.SpawnHyperArmorPulse(def.transform.position + Vector3.up * 1.10f);
                RecordHitPopup(defIdx, finalDmg, kind: 0, contactPt);
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.88f, pan);
                ShowCallout("霸 体！", 0.55f);
            }
            else
            {
                def.CurrentMove = MoveId.None;
                def.QueuedNextCombo = false;
                def.IsGuarding = false;
                def.IsMonkeyPerched = false;
                def.MonkeyPerchTicks = 0;
                def.IaidoChargeTicks = 0;

                // Corner hit recoil onto attacker so hitting a cornered enemy never pins both fighters inside one another!
                if (Mathf.Abs(def.transform.position.x) >= ArenaHalfWidth - 0.14f && !willTriggerImpaleFlip && !willTriggerChainYank)
                {
                    atk.Velocity = new Vector3(-atk.Facing * 2.15f, atk.Velocity.y, 0f);
                }

                // Wu Yong ShogunDespotism on-hit pull to 0.85m & high juggle launch!
                if (atk.CurrentMove == MoveId.ShogunDespotism)
                {
                    float pullX = Mathf.Clamp(atk.transform.position.x + atk.Facing * 0.88f, -ArenaHalfWidth, ArenaHalfWidth);
                    def.transform.position = new Vector3(pullX, def.transform.position.y, 0f);
                }

                if (data.knocksDown && isFinalHitOfMove && !willTriggerImpaleFlip && !willTriggerChainYank)
                {
                    // Real grounded Knockdown: clear StunTicks so victim NEVER snaps back into hit_head after getup!
                    def.StunTicks = 0;
                    def.StunInitialTicks = 0;
                    def.KnockdownTicks = 80;
                    def.KnockdownInitialTicks = 80;
                    def.KnockdownBouncePending = true;
                }
                else
                {
                    def.StunTicks = data.stunTicks + (counterHit ? 12 : 0);
                    def.StunInitialTicks = def.StunTicks;
                }

                float kbScalar = isFinalHitOfMove ? (data.knockback * 2.45f) : Mathf.Clamp(data.knockback * 0.55f, 0.25f, 0.75f);
                float launchY = 0f;
                if (isFinalHitOfMove && (data.launches || counterHit)) launchY = 5.2f;
                else if (data.knocksDown && isFinalHitOfMove && !willTriggerImpaleFlip && !willTriggerChainYank) launchY = 3.1f;

                if (!willTriggerImpaleFlip && !willTriggerChainYank)
                {
                    def.Velocity = new Vector3(atk.Facing * kbScalar, launchY, 0f);
                    def.TriggerHitRecoil(atk.Facing, heavy || counterHit, hitZone == HitZone.High, hitZone == HitZone.Low);
                }
            }

            // Hero lifesteals: Liu Beast 18% claw lifesteal + Wu Yong Fierce Reprisal 25% lifesteal
            if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick && !data.IsThrow)
            {
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + Mathf.RoundToInt(finalDmg * 0.18f));
            }
            else if (atk.Hero == HeroId.WuYong && atk.CurrentMove == MoveId.ShogunFierce)
            {
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + Mathf.RoundToInt(finalDmg * 0.25f));
            }

            atk.Energy = Mathf.Min(100, atk.Energy + (counterHit ? 22 : (data.isShadowSkill ? 0 : 14)));
            def.Energy = Mathf.Min(100, def.Energy + 12);
            comboCount[atkIdx]++;
            comboDamage[atkIdx] += finalDmg;
            if (atkIdx == 0)
            {
                if (comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
                if (counterHit) counterHitsP1++;
            }

            if (!armorAbsorbed)
            {
                hitStopTicks = (willTriggerImpaleFlip || willTriggerChainYank)
                    ? 5
                    : (isFinalHitOfMove ? Mathf.Clamp(data.hitStop + (counterHit ? 3 : 0), 4, 11) : 3);
                hitFeel?.TriggerImpact(new Vector2(atk.Facing, data.launches ? 0.4f : 0.1f), heavy, counterHit || data.isPhase2Ultimate);
                vfxPool?.SpawnSparkImpact(contactPt, SF4HeroCatalog.SignatureHdrColor(atk.Hero), heavy ? 1.80f : 1.25f, heavy ? 0.38f : 0.28f, heavy || counterHit);

                if (counterHit)
                {
                    vfxPool?.SpawnStateRing(contactPt, new Color(4.8f, 1.85f, 0.35f, 1f), 0.20f, 1.60f, 0.30f);
                }
                if (data.isPhase2Ultimate || data.isShadowSkill)
                {
                    SpawnHeroUltimateBeatVFX(atk, def, contactPt, atk.MoveHitsLanded, isFinalHitOfMove, pan);
                }
                else if (isFinalHitOfMove && data.knocksDown)
                {
                    vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, SF4HeroCatalog.SignatureHdrColor(atk.Hero));
                }

                int popupKind = data.isPhase2Ultimate || data.isShadowSkill ? 3
                    : (counterHit ? 1 : (hitZone == HitZone.High ? 2 : 0));
                RecordHitPopup(defIdx, finalDmg, popupKind, contactPt);

                if (counterHit || data.isPhase2Ultimate)
                    SF4NativeBridge.Instance?.EmitSound("criticalHit", 0.96f, pan);
                else if (hitZone == HitZone.High)
                    SF4NativeBridge.Instance?.EmitSound("headHit", 0.90f, pan);
                else
                    SF4NativeBridge.Instance?.EmitSound(heavy ? "hitHeavy" : "hitLight", heavy ? 0.92f : 0.80f, pan);

                if (heavy || counterHit) SF4NativeBridge.Instance?.EmitSound("vocalHurt", 0.72f, pan);
                if (counterHit) ShowCallout("破 招！", 0.78f);
                else if (hitZone == HitZone.High && isFinalHitOfMove && !data.isPhase2Ultimate) ShowCallout("头部重击！", 0.55f);
                SF4NativeBridge.Instance?.EmitHaptic(heavy || counterHit ? 1 : 0, heavy ? 0.95f : 0.72f);

                // Hand off to Wu Yong Impale-Flip (`扎穿人摔到另一边`) or Xu Xiao 4-Phase Chain Whip-Slam!
                if (willTriggerImpaleFlip)
                {
                    BeginImpaleChoreography(atkIdx, defIdx, atk.CurrentMove == MoveId.ShogunFierce);
                }
                else if (willTriggerChainYank)
                {
                    BeginChainYankChoreography(atkIdx, defIdx);
                }
            }

            if (deferKoAndKeepVictimMove && def.Health <= 0)
            {
                return true;
            }
            CheckDefeatOrRevive(atkIdx, defIdx, pan);
            return false;
        }

        private void SpawnHeroUltimateBeatVFX(SF4FighterController atk, SF4FighterController def, Vector3 contactPt, int hitBeat, bool isFinalBeat, float pan)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(atk.Hero);
            switch (atk.Hero)
            {
                case HeroId.WuYong:
                    float slashRoll = hitBeat == 1 ? 38f : (hitBeat == 2 ? -38f : 0f);
                    float slashPitch = hitBeat == 1 ? -22f : (hitBeat == 2 ? 22f : 6f);
                    vfxPool?.SpawnSlash3D(contactPt, Quaternion.Euler(slashPitch, atk.Facing >= 0 ? 0f : 180f, slashRoll),
                        sig * 1.6f, isFinalBeat ? 1.55f : 1.25f, 0.32f, wide: isFinalBeat);
                    if (isFinalBeat)
                    {
                        vfxPool?.SpawnStateRing(contactPt, sig * 1.8f, 0.24f, 1.95f, 0.36f);
                        SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.95f, pan);
                    }
                    break;

                case HeroId.XuXiao:
                    vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 1.45f, sig * 1.55f, isFinalBeat ? 3.2f : 2.4f, 0.36f);
                    vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, sig, isFinalBeat ? 1.60f : 1.20f, 1.85f);
                    break;

                case HeroId.SunDeng:
                    vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 1.55f, sig * 1.6f, isFinalBeat ? 3.2f : 2.5f, 0.36f);
                    vfxPool?.SpawnGoldenCloud(def.transform.position + Vector3.up * 0.45f, isFinalBeat ? 2.20f : 1.65f, 0.62f);
                    if (isFinalBeat) vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, sig, 1.55f, 1.85f);
                    break;

                case HeroId.LiuQuanwei:
                    vfxPool?.SpawnBeastClawRip(def.transform.position + Vector3.up * 1.08f, atk.Facing, heavy: isFinalBeat);
                    if (isFinalBeat)
                    {
                        vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 1.50f, sig * 1.6f, 3.0f, 0.38f);
                        vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, sig, 1.50f, 1.85f);
                    }
                    break;
            }
        }

        private bool TryConsumeRevive(int atkIdx, int defIdx, float pan)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (def.Health > 0 || koSequenceActive) return false;

            // Xu Xiao Passive: Dark Incarnation Revival (plays real `legion_revive` clip + explosion + 100% Shadow!)
            if (def.Hero == HeroId.XuXiao && !def.HasUsedDarkIncarnation)
            {
                ClearAllChoreographyStates();
                def.HasUsedDarkIncarnation = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.24f);
                ResetRevivedFighterState(def);
                def.InvulnTicks = 46;
                def.DarkIncarnationReviveTicks = 42;
                def.ShadowEmpowerTicks = 360;
                def.Energy = 100;
                ApplyReviveShockwavePush(def, atk, 4.8f, 3.4f);
                hitFeel?.TriggerImpact(Vector2.up, true, true);
                vfxPool?.SpawnUltimateSuperFlash(def.transform.position, HeroId.XuXiao);
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
                ShowCallout("暗影化身 · 复苏！", 1.25f);
                return true;
            }

            // Wu Yong Passive: Shogun Cheat-Death Revive (once per round!)
            if (def.Hero == HeroId.WuYong && !def.HasUsedShogunRevive)
            {
                ClearAllChoreographyStates();
                def.HasUsedShogunRevive = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.18f);
                ResetRevivedFighterState(def);
                def.InvulnTicks = 32;
                def.ShadowEmpowerTicks = 360;
                def.Energy = Mathf.Min(100, def.Energy + 65);
                ApplyReviveShockwavePush(def, atk, 4.2f, 2.8f);
                hitFeel?.TriggerImpact(Vector2.up, true, true);
                vfxPool?.SpawnUltimateSuperFlash(def.transform.position, HeroId.WuYong);
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
                ShowCallout("幕府执念 · 绝境再起！", 1.20f);
                return true;
            }
            return false;
        }

        private static void ResetRevivedFighterState(SF4FighterController def)
        {
            def.CurrentMove = MoveId.None;
            def.MoveAge = 0;
            def.MoveChargeTicks = 0;
            def.MoveConnected = false;
            def.MoveHitsLanded = 0;
            def.QueuedNextCombo = false;
            def.IaidoChargeTicks = 0;
            def.IsGuarding = false;
            def.IsCrouching = false;
            def.IsMonkeyPerched = false;
            def.MonkeyPerchTicks = 0;
            def.KnockdownTicks = 0;
            def.KnockdownInitialTicks = 0;
            def.KnockdownBouncePending = false;
            def.StunTicks = 0;
            def.StunInitialTicks = 0;
            def.Velocity = Vector3.zero;
            Vector3 dp = def.transform.position;
            dp.y = 0f;
            def.transform.position = dp;
        }

        private static void ApplyReviveShockwavePush(SF4FighterController def, SF4FighterController atk, float pushX, float pushY)
        {
            float reviveDx = atk.transform.position.x - def.transform.position.x;
            if (Mathf.Abs(reviveDx) <= 2.65f)
            {
                float pushDir = Mathf.Abs(reviveDx) >= 0.01f ? Mathf.Sign(reviveDx) : -atk.Facing;
                atk.Velocity = new Vector3(pushDir * pushX, pushY, 0f);
            }
        }

        private void CheckDefeatOrRevive(int atkIdx, int defIdx, float pan)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (def.Health > 0 || koSequenceActive) return;

            if (TryConsumeRevive(atkIdx, defIdx, pan)) return;

            // SF4 Cinematic 0.92s KO Slow-Motion Finisher — clear hitStop & choreo so Round-2 / Match-Over NEVER freezes!
            ClearAllChoreographyStates();
            hitStopTicks = 0;
            fixedAccum = 0f;
            koSequenceActive = true;
            koSequenceRemaining = 0.92f;
            koWinnerIndex = atkIdx;
            koIsDoubleKo = false;
            koIsTimeout = false;
            def.CurrentMove = MoveId.None;
            def.QueuedNextCombo = false;
            def.IsGuarding = false;
            def.IsMonkeyPerched = false;
            def.MonkeyPerchTicks = 0;
            def.IaidoChargeTicks = 0;
            def.StunTicks = 0;
            def.StunInitialTicks = 0;
            def.KnockdownTicks = 96;
            def.KnockdownInitialTicks = 96;
            def.KnockdownBouncePending = true;
            def.Velocity = new Vector3(atk.Facing * 3.8f, 1.45f, 0f);
            def.TriggerHitRecoil(atk.Facing, heavy: true, highHit: false);
            hitFeel?.TriggerKoFinish(atkIdx, defIdx, 0.92f);
            vfxPool?.SpawnKoFinisherBurst(def.transform.position + Vector3.up * 1.05f, def.transform.position, atk.Facing, atk.Hero);
            SF4NativeBridge.Instance?.EmitSound("koFinishBoom", 0.98f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
            hudDirty = true;
        }

        private void ResolveDeferredKoOrDoubleKo()
        {
            if (koSequenceActive || matchOver) return;

            if (fighters[0].Health <= 0) TryConsumeRevive(1, 0, Mathf.Clamp(fighters[0].transform.position.x / 4f, -0.7f, 0.7f));
            if (fighters[1].Health <= 0) TryConsumeRevive(0, 1, Mathf.Clamp(fighters[1].transform.position.x / 4f, -0.7f, 0.7f));

            bool p1Dead = fighters[0].Health <= 0;
            bool p2Dead = fighters[1].Health <= 0;
            if (p1Dead && p2Dead)
            {
                // True Simultaneous Double KO!
                ClearAllChoreographyStates();
                hitStopTicks = 0;
                fixedAccum = 0f;
                koSequenceActive = true;
                koSequenceRemaining = 0.92f;
                koWinnerIndex = -1;
                koIsDoubleKo = true;
                koIsTimeout = false;
                for (int i = 0; i < 2; i++)
                {
                    var d = fighters[i];
                    float away = i == 0 ? -1f : 1f;
                    d.CurrentMove = MoveId.None;
                    d.QueuedNextCombo = false;
                    d.IsGuarding = false;
                    d.IsMonkeyPerched = false;
                    d.MonkeyPerchTicks = 0;
                    d.IaidoChargeTicks = 0;
                    d.StunTicks = 0;
                    d.StunInitialTicks = 0;
                    d.KnockdownTicks = 96;
                    d.KnockdownInitialTicks = 96;
                    d.KnockdownBouncePending = true;
                    d.Velocity = new Vector3(away * 3.4f, 1.45f, 0f);
                    d.TriggerHitRecoil(away, heavy: true, highHit: false);
                }
                hitFeel?.TriggerKoFinish(0, 1, 0.92f);
                Vector3 mid = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f;
                vfxPool?.SpawnKoFinisherBurst(mid + Vector3.up * 1.05f, mid, 1f, fighters[0].Hero);
                SF4NativeBridge.Instance?.EmitSound("koFinishBoom", 0.98f, 0f);
                SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f);
                ShowCallout("双 杀！", 1.15f);
                hudDirty = true;
            }
            else if (p2Dead)
            {
                CheckDefeatOrRevive(0, 1, Mathf.Clamp(fighters[1].transform.position.x / 4f, -0.7f, 0.7f));
            }
            else if (p1Dead)
            {
                CheckDefeatOrRevive(1, 0, Mathf.Clamp(fighters[0].transform.position.x / 4f, -0.7f, 0.7f));
            }
        }

        private void TriggerRoundTimeout()
        {
            if (koSequenceActive || matchOver) return;
            ClearAllChoreographyStates();
            hitStopTicks = 0;
            fixedAccum = 0f;
            for (int i = 0; i < 2; i++)
            {
                fighters[i].CurrentMove = MoveId.None;
                fighters[i].QueuedNextCombo = false;
                fighters[i].IsGuarding = false;
                fighters[i].IsMonkeyPerched = false;
                fighters[i].MonkeyPerchTicks = 0;
                fighters[i].IaidoChargeTicks = 0;
                fighters[i].Velocity = Vector3.zero;
            }
            float p1Pct = fighters[0].Health / (float)Mathf.Max(1, fighters[0].MaxHealth);
            float p2Pct = fighters[1].Health / (float)Mathf.Max(1, fighters[1].MaxHealth);
            koSequenceActive = true;
            koSequenceRemaining = 0.92f;
            koIsTimeout = true;
            if (Mathf.Abs(p1Pct - p2Pct) < 0.001f)
            {
                koIsDoubleKo = true;
                koWinnerIndex = -1;
                ShowCallout("时间到 · 平局！", 1.15f);
            }
            else
            {
                koIsDoubleKo = false;
                koWinnerIndex = p1Pct > p2Pct ? 0 : 1;
                ShowCallout(koWinnerIndex == 0 ? "时间到 · 胜出！" : "时间到 · 败北", 1.15f);
            }
            SF4NativeBridge.Instance?.EmitSound("roundGong", 0.95f, 0f);
            SF4NativeBridge.Instance?.EmitHaptic(2, 0.90f);
            hudDirty = true;
        }

        private void FinalizeKoOutcome()
        {
            if (!koSequenceActive) return;
            bool wasDoubleKo = koIsDoubleKo;
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koIsDoubleKo = false;
            koIsTimeout = false;
            hitStopTicks = 0;
            fixedAccum = 0f;
            hitFeel?.ClearKoFinish();

            if (wasDoubleKo)
            {
                // Double KO / Draw: grant both a round unless both would reach 2 (in which case play Final Tiebreaker Round!)
                if (wins[0] == 1 && wins[1] == 1)
                {
                    roundNumber++;
                    roundGongPlayed = false;
                    ResetRoundPositions(resetForms: false);
                    hitFeel?.StartRoundIntro(roundNumber);
                    ShowCallout("加 赛 决 胜！", 1.20f);
                    hudDirty = true;
                    return;
                }
                wins[0]++;
                wins[1]++;
                if (wins[0] >= 2 || wins[1] >= 2)
                {
                    int w = wins[0] >= 2 ? 0 : 1;
                    matchOver = true;
                    winnerIndex = w;
                    fighters[w].PlayVictoryAnimation();
                    ShowCallout(w == 0 ? "完 胜！" : "战 败", 2.0f);
                    SF4NativeBridge.Instance?.EmitMatchFinished(w);
                }
                else
                {
                    roundNumber++;
                    roundGongPlayed = false;
                    ResetRoundPositions(resetForms: false);
                    hitFeel?.StartRoundIntro(roundNumber);
                }
                hudDirty = true;
                return;
            }

            int atkIdx = Mathf.Clamp(koWinnerIndex, 0, 1);
            var atk = fighters[atkIdx];
            wins[atkIdx]++;
            if (wins[atkIdx] >= 2)
            {
                matchOver = true;
                winnerIndex = atkIdx;
                atk.PlayVictoryAnimation();
                ShowCallout(atkIdx == 0 ? "完 胜！" : "战 败", 2.0f);
                SF4NativeBridge.Instance?.EmitMatchFinished(atkIdx);
            }
            else
            {
                roundNumber++;
                roundGongPlayed = false;
                ResetRoundPositions(resetForms: false);
                hitFeel?.StartRoundIntro(roundNumber);
            }
            hudDirty = true;
        }

        private void ResolveBodyPushback()
        {
            if (AnyChoreographyActive) return;

            Vector3 p0 = fighters[0].transform.position;
            Vector3 p1 = fighters[1].transform.position;

            // Airborne vertical clearance: jumping or Monkey-Pillar fighters cross cleanly OVER grounded opponents!
            if (Mathf.Abs(p0.y - p1.y) >= 0.42f) return;

            // Active pass-through frames ONLY (never lingering through recovery!)
            bool bypass = (fighters[0].CurrentMove == MoveId.RollForward && fighters[0].MoveAge < 16)
                || (fighters[1].CurrentMove == MoveId.RollForward && fighters[1].MoveAge < 16)
                || (fighters[0].CurrentMove == MoveId.DashForward && fighters[0].MoveAge < 12)
                || (fighters[1].CurrentMove == MoveId.DashForward && fighters[1].MoveAge < 12)
                || (fighters[0].CurrentMove == MoveId.Phase2Ultimate && fighters[0].Hero == HeroId.WuYong && fighters[0].MoveAge >= 10 && fighters[0].MoveAge <= 20)
                || (fighters[1].CurrentMove == MoveId.Phase2Ultimate && fighters[1].Hero == HeroId.WuYong && fighters[1].MoveAge >= 10 && fighters[1].MoveAge <= 20);
            if (bypass) return;

            float dx = p1.x - p0.x;
            float overlap = MinBodySeparation - Mathf.Abs(dx);
            if (overlap <= 0f) return;

            // Equal-X tie-break preserves P1's existing facing so both fighters NEVER flip onto the same side!
            float sign = Mathf.Abs(dx) < 0.005f
                ? (fighters[0].Facing >= 0f ? 1f : -1f)
                : (dx > 0f ? 1f : -1f);

            p0.x = Mathf.Clamp(p0.x - sign * overlap * 0.5f, -ArenaHalfWidth, ArenaHalfWidth);
            p1.x = Mathf.Clamp(p1.x + sign * overlap * 0.5f, -ArenaHalfWidth, ArenaHalfWidth);

            // Corner Residual Pushback Transfer: if one fighter hit the arena wall, push the OTHER fighter cleanly out!
            float residual = MinBodySeparation - Mathf.Abs(p1.x - p0.x);
            if (residual > 0.001f)
            {
                if (Mathf.Abs(p0.x) >= ArenaHalfWidth - 0.01f)
                {
                    p1.x = Mathf.Clamp(p0.x + (p0.x < 0f ? MinBodySeparation : -MinBodySeparation), -ArenaHalfWidth, ArenaHalfWidth);
                }
                else if (Mathf.Abs(p1.x) >= ArenaHalfWidth - 0.01f)
                {
                    p0.x = Mathf.Clamp(p1.x + (p1.x < 0f ? MinBodySeparation : -MinBodySeparation), -ArenaHalfWidth, ArenaHalfWidth);
                }
                else
                {
                    p0.x = Mathf.Clamp(p0.x - sign * residual * 0.5f, -ArenaHalfWidth, ArenaHalfWidth);
                    p1.x = Mathf.Clamp(p1.x + sign * residual * 0.5f, -ArenaHalfWidth, ArenaHalfWidth);
                }
            }

            fighters[0].transform.position = p0;
            fighters[1].transform.position = p1;

            // Keep neutral fighters symmetrically facing each other after pushback separation
            float finalDx = p1.x - p0.x;
            if (Mathf.Abs(finalDx) >= 0.02f)
            {
                if (fighters[0].CurrentMove == MoveId.None) fighters[0].Facing = finalDx > 0f ? 1f : -1f;
                if (fighters[1].CurrentMove == MoveId.None) fighters[1].Facing = finalDx > 0f ? -1f : 1f;
            }
        }

        private void ApplyAntiClippingZSeparation()
        {
            float dx = Mathf.Abs(fighters[1].transform.position.x - fighters[0].transform.position.x);
            float zOffset = dx < 1.25f ? Mathf.Lerp(0.12f, 0f, dx / 1.25f) : 0f;
            Vector3 p0 = fighters[0].transform.position;
            Vector3 p1 = fighters[1].transform.position;
            p0.z = -zOffset;
            p1.z = zOffset;
            fighters[0].transform.position = p0;
            fighters[1].transform.position = p1;
        }

        private FighterInputState EvaluateTacticalAIInput()
        {
            var ai = fighters[1];
            var p1 = fighters[0];
            var outInp = new FighterInputState();

            // Reactive AI Throw-Tech during clinch lock (checked BEFORE StunTicks guard because clinch sets StunTicks = 28!)
            if (throwChoreo.active && throwChoreo.defIdx == 1 && config.aiDifficulty >= 1)
            {
                bool techWindow = config.aiDifficulty >= 2
                    ? (throwChoreo.tick == 3 && ((aiDecisionSeq + tickCount) % 5 < 3))
                    : (throwChoreo.tick == 4 && ((aiDecisionSeq + tickCount) % 3 == 0));
                if (techWindow)
                {
                    outInp.quickThrowPressed = true;
                }
                return outInp;
            }

            if (ai.CurrentMove != MoveId.None || ai.StunTicks > 0 || ai.KnockdownTicks > 0 || ai.DarkIncarnationReviveTicks > 0) return outInp;

            float dx = p1.transform.position.x - ai.transform.position.x;
            float dist = Mathf.Abs(dx);
            int toward = dx >= 0 ? 1 : -1;

            // Sun Deng perched AI plunges right onto player!
            if (ai.IsMonkeyPerched)
            {
                if (ai.MonkeyPerchTicks <= 125) outInp.weaponPressed = true;
                return outInp;
            }

            // Human-like martial pacing cadence (Learning 28f / Normal 18f / Master+ 11f — NEVER frantic spam!)
            int reactionCadence = config.aiDifficulty == 0 ? 28 : (config.aiDifficulty == 1 ? 18 : 11);

            if (aiDecisionCooldown > 0)
            {
                aiDecisionCooldown--;
                outInp.moveX = aiPlannedMoveX;
                return outInp;
            }
            aiDecisionCooldown = reactionCadence;
            int seq = aiDecisionSeq++;

            // Habit-counter anti-spam guard evaluated strictly on human reaction cadence (zero Frame-1 input reading!)
            if (playerRepeatCount >= 3 && p1.CurrentMove != MoveId.None && dist < 2.4f && config.aiDifficulty >= 1)
            {
                outInp.guardHeld = true;
                aiPlannedMoveX = -toward;
                outInp.moveX = -toward;
                return outInp;
            }

            // Corner escape: when backed into arena edge under pressure, roll forward or leap out instead of turtling forever!
            bool aiCornered = (ai.transform.position.x <= -ArenaHalfWidth + 0.65f && toward > 0)
                || (ai.transform.position.x >= ArenaHalfWidth - 0.65f && toward < 0);
            if (aiCornered && dist < 2.15f && (seq % 3 == 0))
            {
                outInp.vertical = (seq % 6 == 0) ? 1 : -1;
                outInp.moveX = toward;
                aiPlannedMoveX = toward;
                return outInp;
            }

            // True whiff-punish: punish opponent during post-whiff GuardLockoutTicks after their move ends!
            if (p1.CurrentMove == MoveId.None && p1.GuardLockoutTicks > 0 && dist < 2.25f)
            {
                outInp.weaponPressed = true;
                outInp.moveX = toward;
                return outInp;
            }

            if (ai.IsPhase2UltimateReady && dist < 2.6f && (ai.Health < ai.MaxHealth * 0.55f || config.aiDifficulty >= 2))
            {
                outInp.shadowPressed = true;
                return outInp;
            }
            if (ai.Energy >= ShadowArtCost && dist < 2.2f && (seq % 5 == 0))
            {
                outInp.shadowPressed = true;
                outInp.moveX = toward;
                return outInp;
            }

            if (dist > 2.35f)
            {
                aiPlannedMoveX = toward;
                outInp.moveX = toward;
                if (dist <= 3.85f && CanCastRanged(1, ai) && (seq % 3 == 0))
                {
                    outInp.rangedPressed = true;
                }
            }
            else if (p1.CurrentMove != MoveId.None && dist < 2.15f && config.aiDifficulty >= 1)
            {
                outInp.guardHeld = true;
                aiPlannedMoveX = -toward;
                outInp.moveX = -toward;
            }
            else
            {
                aiPlannedMoveX = (seq % 4 == 0) ? -toward : toward;
                int roll = seq % 8;
                if (dist <= ThrowMaxDist && roll == 0 && config.aiDifficulty >= 1)
                {
                    outInp.weaponPressed = true;
                    outInp.moveX = toward;
                }
                else if (dist < 1.38f && roll == 1)
                {
                    outInp.kickPressed = true;
                }
                else if (roll == 2)
                {
                    outInp.weaponHeldHeavy = true;
                }
                else if (roll == 3)
                {
                    outInp.weaponPressed = true;
                    outInp.vertical = -1;
                }
                else if (roll == 4)
                {
                    outInp.weaponPressed = true;
                    outInp.moveX = toward;
                }
                else if (roll == 5)
                {
                    outInp.weaponPressed = true;
                }
                else
                {
                    outInp.moveX = aiPlannedMoveX;
                }
            }
            return outInp;
        }
    }
}
