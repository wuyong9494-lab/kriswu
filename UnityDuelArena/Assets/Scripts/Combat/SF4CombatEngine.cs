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

        private struct FighterActionBuffer
        {
            public int moveX;
            public int vertical;
            public bool guardHeld;
            public bool weaponHeld;
            public int weaponTTL, weaponX, weaponV;
            public int heavyTTL, heavyX, heavyV;
            public int kickTTL, kickX, kickV;
            public int rangedTTL, rangedX, rangedV;
            public int shadowTTL, shadowX, shadowV;
            public int quickThrowTTL, quickThrowX, quickThrowV;
            public int ultimateTTL;
            public int dashTTL, dashDir;

            public void ClearOneShots()
            {
                weaponTTL = heavyTTL = kickTTL = rangedTTL = shadowTTL = quickThrowTTL = ultimateTTL = dashTTL = 0;
                dashDir = 0;
            }

            public void ClearAll()
            {
                moveX = 0;
                vertical = 0;
                guardHeld = false;
                weaponHeld = false;
                ClearOneShots();
            }

            public void PushInput(FighterInputState inp, int ttl)
            {
                moveX = inp.moveX;
                vertical = inp.vertical;
                guardHeld = inp.guardHeld;
                weaponHeld = inp.weaponHeld;
                if (inp.weaponPressed) { weaponTTL = ttl; weaponX = inp.moveX; weaponV = inp.vertical; }
                if (inp.weaponHeldHeavy) { heavyTTL = ttl; heavyX = inp.moveX; heavyV = inp.vertical; }
                if (inp.kickPressed) { kickTTL = ttl; kickX = inp.moveX; kickV = inp.vertical; }
                if (inp.rangedPressed) { rangedTTL = ttl; rangedX = inp.moveX; rangedV = inp.vertical; }
                if (inp.shadowPressed) { shadowTTL = ttl; shadowX = inp.moveX; shadowV = inp.vertical; }
                if (inp.quickThrowPressed) { quickThrowTTL = ttl; quickThrowX = inp.moveX; quickThrowV = inp.vertical; }
                if (inp.ultimatePressed) { ultimateTTL = ttl; }
            }

            public void TickDecay()
            {
                if (weaponTTL > 0) weaponTTL--;
                if (heavyTTL > 0) heavyTTL--;
                if (kickTTL > 0) kickTTL--;
                if (rangedTTL > 0) rangedTTL--;
                if (shadowTTL > 0) shadowTTL--;
                if (quickThrowTTL > 0) quickThrowTTL--;
                if (ultimateTTL > 0) ultimateTTL--;
                if (dashTTL > 0)
                {
                    dashTTL--;
                    if (dashTTL == 0) dashDir = 0;
                }
            }

            public FighterInputState BuildEffectiveInput()
            {
                return new FighterInputState
                {
                    moveX = moveX,
                    vertical = vertical,
                    guardHeld = guardHeld,
                    weaponHeld = weaponHeld,
                    weaponPressed = weaponTTL > 0,
                    weaponHeldHeavy = heavyTTL > 0,
                    kickPressed = kickTTL > 0,
                    rangedPressed = rangedTTL > 0,
                    shadowPressed = shadowTTL > 0,
                    quickThrowPressed = quickThrowTTL > 0,
                    ultimatePressed = ultimateTTL > 0
                };
            }
        }

        private const int ActionBufferWindowTicks = 7; // 117ms authentic fighting-game action & dash buffer!
        private readonly FighterActionBuffer[] actionBuffers = new FighterActionBuffer[2];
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
        private int simTickCount; // Advances ONLY outside hitStop so double-tap dash windows never break during impact freeze!
        private int prewarmFramesRemaining;
        private int postPrewarmSafeFrames;
        private float hudEmitAccum;
        private bool hudDirty;
        private int lastEmittedThrowMode = -1;
        private bool hasLastHudPacket;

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

        // Floating damage & independent heal popup telemetry streamed to SwiftUI HUD (zero-GC scalar packet)
        // hitKind: 0=normal, 1=crit/counter, 2=headshot, 3=shadow/ultimate, 4=guardBreak, 5=lifestealHeal
        private int hitPopupSeq;
        private int hitPopupDmg;
        private int hitPopupTarget;
        private int hitPopupKind;
        private float hitPopupScreenX = 0.5f;
        private float hitPopupScreenY = 0.44f;
        private int healPopupSeq;
        private int healPopupAmt;
        private int healPopupTarget;
        private bool hitPopupDirty;

        // Tactical AI state (human reaction delay + 3x spam habit-counter + corner roll + relative-dir footwork)
        private MoveId lastPlayerMove = MoveId.None;
        private int playerRepeatCount;
        private int aiDecisionCooldown;
        private int aiPlannedRelDir; // +1 toward, -1 away, 0 hold (immune to side-switch inversion!)
        private int aiDecisionSeq;
        private int aiPendingRollTicks;
        private int aiPendingRollDir;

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
        public int HealPopupSeq => healPopupSeq;
        public int LastHealPopupAmt => healPopupAmt;
        public int RoundNumber => roundNumber;
        public int RoundTimeSeconds => Mathf.Clamp(Mathf.CeilToInt(roundTimerTicks / 60f), 0, 99);
        public bool IsMatchOver => matchOver;
        public int WinnerIndex => winnerIndex;
        public int[] Wins => wins;
        public int HitStopTicks => hitStopTicks;
        public int HudEmitCount { get; private set; }
        public SF4NativeBridge.HudSnapshotPacket LastHudSnapshot { get; private set; }
        public int GetComboCount(int side) => comboCount[Mathf.Clamp(side, 0, 1)];
        public void SetAiDifficultyForTest(int difficulty) => config.aiDifficulty = Mathf.Clamp(difficulty, 0, 2);
        public FighterInputState SampleAiInputForTest() => EvaluateTacticalAIInput();

        public void ResetBeforeReload()
        {
            SetPaused(false);
            if (prewarmFramesRemaining > 0)
            {
                Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
                propsDirector?.SetPrewarmAllProps(false, cam);
                vfxPool?.SetPrewarmVfxVisible(false, cam);
                stageAtmosphere?.SetPrewarmShadowLight(false);
                if (fighters != null)
                {
                    for (int i = 0; i < fighters.Length; i++) fighters[i]?.SetBeastPrewarmVisible(false, cam);
                }
                prewarmFramesRemaining = 0;
            }
            fighters = null;
            actionBuffers[0].ClearAll();
            actionBuffers[1].ClearAll();
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koWinnerIndex = -1;
            koIsDoubleKo = false;
            koIsTimeout = false;
            matchOver = false;
            hitStopTicks = 0;
            fixedAccum = 0f;
            hasLastHudPacket = false;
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

            actionBuffers[0].ClearAll();
            actionBuffers[1].ClearAll();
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
            aiPlannedRelDir = 0;
            aiDecisionSeq = 0;
            aiPendingRollTicks = 0;
            aiPendingRollDir = 0;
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
            simTickCount = 0;
            hudEmitAccum = 0f;
            hudDirty = true;
            hasLastHudPacket = false;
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
            healPopupSeq = 0;
            healPopupAmt = 0;
            healPopupTarget = 0;
            hitPopupDirty = false;

            prewarmFramesRemaining = Mathf.Max(0, prewarmFrames);
            postPrewarmSafeFrames = 3;

            ResetRoundPositions(resetForms: true);
            propsDirector?.ResetIntroSequence(fighters);
            hitFeel.StartRoundIntro(1);
            // Position prewarm targets AFTER StartRoundIntro so they sit directly in front of the live Frame-0 camera!
            if (prewarmFramesRemaining > 0)
            {
                Camera prewarmCam = hitFeel != null ? hitFeel.MainCamera : null;
                propsDirector?.SetPrewarmAllProps(true, prewarmCam);
                vfxPool?.SetPrewarmVfxVisible(true, prewarmCam);
                stageAtmosphere?.SetPrewarmShadowLight(true);
                fighters[0]?.SetBeastPrewarmVisible(true, prewarmCam);
                fighters[1]?.SetBeastPrewarmVisible(true, prewarmCam);
            }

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
            // Ignore accidental buffered presses during PSO prewarm or the first 0.45s of Round intro!
            bool ignoreOneShots = prewarmFramesRemaining > 0
                || (hitFeel != null && hitFeel.IsIntroActive && hitFeel.IntroElapsed < 0.45f);
            if (ignoreOneShots)
            {
                actionBuffers[0].moveX = inp.moveX;
                actionBuffers[0].vertical = inp.vertical;
                actionBuffers[0].guardHeld = inp.guardHeld;
                actionBuffers[0].weaponHeld = inp.weaponHeld;
                actionBuffers[0].ClearOneShots();
                return;
            }
            actionBuffers[0].PushInput(inp, ActionBufferWindowTicks);
        }

        private void HandlePauseToggle() => SetPaused(!paused);

        public void SetPaused(bool shouldPause)
        {
            paused = shouldPause;
            IsGloballyPaused = shouldPause;
            // Clear held & buffered inputs on both pause & resume so lifted thumbs NEVER stick!
            actionBuffers[0].ClearAll();
            actionBuffers[1].ClearAll();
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
            if (prewarmFramesRemaining > 0)
            {
                Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
                propsDirector?.SetPrewarmAllProps(false, cam);
                vfxPool?.SetPrewarmVfxVisible(false, cam);
                stageAtmosphere?.SetPrewarmShadowLight(false);
                fighters[0]?.SetBeastPrewarmVisible(false, cam);
                fighters[1]?.SetBeastPrewarmVisible(false, cam);
                prewarmFramesRemaining = 0;
            }
            actionBuffers[0].ClearAll();
            actionBuffers[1].ClearAll();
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
            aiPlannedRelDir = 0;
            aiDecisionSeq = 0;
            aiPendingRollTicks = 0;
            aiPendingRollDir = 0;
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
            simTickCount = 0;
            hudEmitAccum = 0f;
            hudDirty = true;
            hasLastHudPacket = false;
            lastEmittedThrowMode = -1;
            hitPopupDirty = false;
            roundGongPlayed = false;
            eventBanner = "";
            eventBannerTimer = 0f;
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
            actionBuffers[0].ClearOneShots();
            actionBuffers[1].ClearAll();
            hitStopTicks = 0;
            fixedAccum = 0f;
            roundTimerTicks = RoundTimerMaxTicks;
            lastPlayerMove = MoveId.None;
            playerRepeatCount = 0;
            aiPlannedRelDir = 0;
            aiPendingRollTicks = 0;
            aiPendingRollDir = 0;
            fighters[0].SnapSimPosition(new Vector3(-1.55f, 0f, 0f));
            fighters[1].SnapSimPosition(new Vector3(1.55f, 0f, 0f));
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
                f.QueuedNextCombo = false;
                f.StunTicks = 0;
                f.StunInitialTicks = 0;
                f.KnockdownTicks = 0;
                f.KnockdownInitialTicks = 0;
                f.InvulnTicks = 0;
                f.ThrowInvulnTicks = 0;
                f.DarkIncarnationReviveTicks = 0;
                f.IsGuarding = false;
                f.IsCrouching = false;
                f.ParryWindowTicks = 0;
                f.ParryCooldownTicks = 0;
                f.GuardLockoutTicks = 0;
                f.IsMonkeyPerched = false;
                f.MonkeyPerchTicks = 0;
                f.MonkeyPerchRiseTicks = 0;
                f.MonkeyAuraTicks = 0;
                f.IaidoChargeTicks = 0;
                f.ShadowEmpowerTicks = 0;
                f.RangedCooldownTicks = 0;
                f.JuggleHitsTaken = 0;
                f.WallSplatUsed = false;
                f.MoveStartedAirborne = false;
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

        /// <summary>Clears transient action buffers, hitstop, combo counters, choreographies, and AI timers between automated bouts.</summary>
        public void ResetTransientStateForTest()
        {
            actionBuffers[0].ClearAll();
            actionBuffers[1].ClearAll();
            hitStopTicks = 0;
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            aiDecisionCooldown = 0;
            aiDecisionSeq = 0;
            aiPendingRollTicks = 0;
            aiPendingRollDir = 0;
            aiPlannedRelDir = 0;
            lastPlayerMove = MoveId.None;
            playerRepeatCount = 0;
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
            ClearAllChoreographyStates();
        }

        /// <summary>Deterministic single 60Hz combat tick for automated Unity batchmode combat, hitbox & grounding tests.</summary>
        public void StepDeterministicFixedTick(FighterInputState p1Input, FighterInputState p2Input)
        {
            if (fighters == null) return;
            if (hitFeel != null && hitFeel.IsIntroActive)
            {
                hitFeel.SkipIntro();
                propsDirector?.EndIntroAndCleanup(fighters);
            }
            fighters[0].RestoreSimPosition();
            fighters[1].RestoreSimPosition();
            if (koSequenceActive)
            {
                koSequenceRemaining -= FixedDt;
                IntegratePhysicsAndFloorClamp(fighters[0], 0f);
                IntegratePhysicsAndFloorClamp(fighters[1], 0f);
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                hitFeel?.Step(FixedDt, fighters[0].transform.position, fighters[0].Facing, fighters[0].Hero,
                    fighters[1].transform.position, fighters[1].Facing, fighters[1].Hero, false, hitStopActive: false);
                if (koSequenceRemaining <= 0f)
                {
                    FinalizeKoOutcome();
                }
            }
            else if (!matchOver)
            {
                bool wasHitStop = hitStopTicks > 0;
                actionBuffers[0].PushInput(p1Input, ActionBufferWindowTicks);
                actionBuffers[1].PushInput(p2Input, ActionBufferWindowTicks);
                StepSimulation60HzInternal(actionBuffers[0].BuildEffectiveInput(), actionBuffers[1].BuildEffectiveInput());
                if (!wasHitStop)
                {
                    actionBuffers[0].TickDecay();
                    actionBuffers[1].TickDecay();
                }
            }
            else if (fighters[0].transform.position.y > 0.01f || fighters[1].transform.position.y > 0.01f)
            {
                IntegratePhysicsAndFloorClamp(fighters[0], 0f);
                IntegratePhysicsAndFloorClamp(fighters[1], 0f);
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
            }
            ApplyAntiClippingZSeparation();
            bool frozen = hitStopTicks > 0 || (hitFeel != null && hitFeel.IsTimeFrozen);
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = (!koIsTimeout && matchOver && winnerIndex >= 0 && winnerIndex != i && fighters[i].Health <= 0)
                    || (koSequenceActive && !koIsTimeout && (koIsDoubleKo || (koWinnerIndex >= 0 && koWinnerIndex != i)));
                fighters[i].SyncLocomotionAnimation(latestMoveX[i], isWinner, isLoser, 0f, 1f);
                fighters[i].UpdateVisuals(FixedDt, 0f, frozen, 1f);
                fighters[i].ApplyPostAnimationPoseImmediate();
            }
            vfxPool?.StepUnscaled(FixedDt, hitFeel != null ? hitFeel.MainCamera : null);
            EmitHudSnapshot(
                SF4HeroCatalog.IsShadowMove(fighters[0].CurrentMove) || fighters[0].IsBeastForm || fighters[0].ShadowEmpowerTicks > 0,
                SF4HeroCatalog.IsShadowMove(fighters[1].CurrentMove) || fighters[1].IsBeastForm || fighters[1].ShadowEmpowerTicks > 0,
                ComputeP1ThrowMode(),
                forceEmit: true);
        }

        private void StepFrame(float unscaledDt, bool useHostInput)
        {
            // Restore exact 60Hz sim positions before stepping physics (undoes last frame's render-only interpolation!)
            fighters[0].RestoreSimPosition();
            fighters[1].RestoreSimPosition();

            // 1. 4-Frame In-Frustum Metal PSO Prewarm Hold Gate (compiles EVERY hero/prop/Beast/VFX/light shader before Frame 0!)
            bool holdingForPrewarm = prewarmFramesRemaining > 0;
            bool prewarmFinishedThisFrame = false;
            if (holdingForPrewarm)
            {
                prewarmFramesRemaining--;
                if (prewarmFramesRemaining == 0)
                {
                    prewarmFinishedThisFrame = true;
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
            bool explicitSkipAction = actionBuffers[0].weaponTTL > 0 || actionBuffers[0].kickTTL > 0
                || actionBuffers[0].rangedTTL > 0 || actionBuffers[0].shadowTTL > 0 || actionBuffers[0].ultimateTTL > 0;
            if (!holdingForPrewarm && hitFeel.IsIntroActive && hitFeel.IntroElapsed >= 0.45f && explicitSkipAction)
            {
                hitFeel.SkipIntro();
                propsDirector?.EndIntroAndCleanup(fighters);
                fighters[0].SnapSimPosition(new Vector3(-1.55f, 0f, 0f));
                fighters[1].SnapSimPosition(new Vector3(1.55f, 0f, 0f));
                actionBuffers[0].ClearOneShots();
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
                holdIntroForPrewarm: holdingForPrewarm,
                hitStopActive: hitStopTicks > 0);

            // Keep prewarm targets anchored strictly in front of the updated camera during prewarm frames!
            if (holdingForPrewarm)
            {
                Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
                if (prewarmFinishedThisFrame)
                {
                    propsDirector?.SetPrewarmAllProps(false, cam);
                    vfxPool?.SetPrewarmVfxVisible(false, cam);
                    stageAtmosphere?.SetPrewarmShadowLight(false);
                    fighters[0]?.SetBeastPrewarmVisible(false, cam);
                    fighters[1]?.SetBeastPrewarmVisible(false, cam);
                    propsDirector?.ResetIntroSequence(fighters);
                    if (hitFeel.IsRound1HeroIntro)
                    {
                        propsDirector?.StepIntroEntrances(0f, fighters, vfxPool, hitFeel);
                    }
                    hudDirty = true;
                }
                else
                {
                    propsDirector?.SetPrewarmAllProps(true, cam);
                    vfxPool?.SetPrewarmVfxVisible(true, cam);
                    stageAtmosphere?.SetPrewarmShadowLight(true);
                    fighters[0]?.SetBeastPrewarmVisible(true, cam);
                    fighters[1]?.SetBeastPrewarmVisible(true, cam);
                }
            }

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
                fighters[0].SnapSimPosition(new Vector3(-1.55f, 0f, 0f));
                fighters[1].SnapSimPosition(new Vector3(1.55f, 0f, 0f));
                actionBuffers[0].ClearOneShots();
                hudDirty = true;
            }

            vfxPool?.StepUnscaled(unscaledDt, hitFeel.MainCamera);

            Vector3 midFocus = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f;
            HeroId shadowHero = p1Shadow ? fighters[0].Hero : fighters[1].Hero;
            if (!holdingForPrewarm || prewarmFinishedThisFrame)
            {
                stageAtmosphere?.UpdateShadowLight(midFocus, SF4HeroCatalog.SignatureHdrColor(shadowHero), shadowWorld ? 1f : (p1Shadow || p2Shadow ? 0.35f : 0f));
            }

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
                            fighters[i].CapturePrevSimPosition();
                            if (fighters[i].KnockdownTicks > 0) fighters[i].KnockdownTicks--;
                            IntegratePhysicsAndFloorClamp(fighters[i], 0f);
                            fighters[i].CommitSimPosition();
                        }
                        steps++;
                    }
                    fixedAccum = Mathf.Min(fixedAccum, FixedDt);
                }
                if (koSequenceRemaining <= 0f)
                {
                    FinalizeKoOutcome();
                }
            }
            else if (matchOver)
            {
                // Ensure any airborne fighter cleanly finishes touching down after final KO/Timeout!
                if (fighters[0].transform.position.y > 0.01f || fighters[1].transform.position.y > 0.01f)
                {
                    fixedAccum += unscaledDt;
                    int steps = 0;
                    while (fixedAccum >= FixedDt && steps < 2)
                    {
                        fixedAccum -= FixedDt;
                        for (int i = 0; i < 2; i++)
                        {
                            fighters[i].CapturePrevSimPosition();
                            IntegratePhysicsAndFloorClamp(fighters[i], 0f);
                            fighters[i].CommitSimPosition();
                        }
                        steps++;
                    }
                    fixedAccum = Mathf.Min(fixedAccum, FixedDt);
                }
            }
            else if (!holdingForPrewarm && !hitFeel.IsIntroActive && !hitFeel.IsTimeFrozen && useHostInput)
            {
                float simDt = unscaledDt * (hitStopTicks > 0 ? 1f : hitFeel.SimulationTimeScale);
                fixedAccum += simDt;
                int steps = 0;
                while (fixedAccum >= FixedDt && steps < 2)
                {
                    fixedAccum -= FixedDt;
                    // Hit-stop pauses action buffer decay so buffered moves fire on Frame 1 out of freeze!
                    if (hitStopTicks > 0)
                    {
                        tickCount++;
                        hitStopTicks--;
                        steps++;
                        continue;
                    }
                    FighterInputState p1In = actionBuffers[0].BuildEffectiveInput();
                    FighterInputState p2In = EvaluateTacticalAIInput();
                    actionBuffers[1].PushInput(p2In, 2);
                    StepSimulation60HzInternal(p1In, actionBuffers[1].BuildEffectiveInput());
                    actionBuffers[0].TickDecay();
                    actionBuffers[1].TickDecay();
                    steps++;
                    if (koSequenceActive || matchOver) break;
                }
                fixedAccum = Mathf.Min(fixedAccum, FixedDt);
            }

            bool frozen = hitStopTicks > 0 || hitFeel.IsTimeFrozen;
            float subframeTicks = (!hitFeel.IsIntroActive && !frozen && !AnyChoreographyActive) ? Mathf.Clamp01(fixedAccum / FixedDt) : 0f;
            float interpAlpha = frozen ? 1f : subframeTicks;
            if (!hitFeel.IsIntroActive && !holdingForPrewarm && !AnyChoreographyActive)
            {
                fighters[0].ApplyInterpolatedPosition(interpAlpha);
                fighters[1].ApplyInterpolatedPosition(interpAlpha);
                propsDirector?.ApplyCompanionInterpolation(interpAlpha);
                ApplyAntiClippingZSeparation();
            }

            float animScale = hitFeel.IsIntroActive ? hitFeel.IntroTimeScale : hitFeel.SimulationTimeScale;
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = (!koIsTimeout && matchOver && winnerIndex >= 0 && winnerIndex != i && fighters[i].Health <= 0)
                    || (koSequenceActive && !koIsTimeout && (koIsDoubleKo || (koWinnerIndex >= 0 && koWinnerIndex != i)));
                fighters[i].SyncLocomotionAnimation((hitFeel.IsIntroActive || koSequenceActive) ? 0 : latestMoveX[i], isWinner, isLoser, subframeTicks, animScale, unscaledDt);
                fighters[i].UpdateVisuals(unscaledDt, shadowWorld ? 1f : 0f, frozen, animScale);
            }

            // Suppress HUD emit while prewarming so SwiftUI loading veil stays cleanly over prewarm quads!
            if (holdingForPrewarm && !prewarmFinishedThisFrame) return;

            hudEmitAccum += unscaledDt;
            int curThrowMode = ComputeP1ThrowMode();
            if (curThrowMode != lastEmittedThrowMode) hudDirty = true;
            if (hudDirty || hitPopupDirty || hudEmitAccum >= 0.05f)
            {
                bool forceNow = hudDirty || hitPopupDirty || !hasLastHudPacket;
                hudDirty = false;
                hitPopupDirty = false;
                hudEmitAccum = 0f;
                lastEmittedThrowMode = curThrowMode;
                EmitHudSnapshot(p1Shadow, p2Shadow, curThrowMode, forceEmit: forceNow);
            }
        }

        private int ComputeP1ThrowMode()
        {
            if (fighters == null || fighters.Length < 2) return 0;
            if (throwChoreo.active && throwChoreo.defIdx == 0 && throwChoreo.tick <= 11) return 3; // Reactive Throw Tech ("拆投")!
            if (koSequenceActive || matchOver || (hitFeel != null && hitFeel.IsIntroActive) || AnyChoreographyActive) return 0;
            var p1 = fighters[0];
            var p2 = fighters[1];
            if (p1.CurrentMove != MoveId.None || p1.StunTicks > 0 || p1.KnockdownTicks > 0
                || p1.IaidoChargeTicks > 0 || p1.IsMonkeyPerched || p1.DarkIncarnationReviveTicks > 0
                || p1.transform.position.y > 0.06f) return 0;
            float dist = Mathf.Abs(p2.transform.position.x - p1.transform.position.x);
            bool oppThrowable = p2.KnockdownTicks == 0 && p2.StunTicks == 0
                && p2.ThrowInvulnTicks == 0 && p2.transform.position.y <= 0.08f && !p2.IsMonkeyPerched;
            if (dist <= ThrowMaxDist && oppThrowable && actionBuffers[0].vertical == 0)
            {
                if (actionBuffers[0].moveX == (int)p1.Facing) return 1;
                if (actionBuffers[0].moveX == -(int)p1.Facing) return 2;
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
                float sx = float.IsFinite(vp.x) ? vp.x : (targetIdx == 0 ? 0.34f : 0.66f);
                float sy = float.IsFinite(vp.y) ? vp.y : 0.56f;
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

        private void RecordHealPopup(int targetIdx, int amt)
        {
            if (amt <= 0) return;
            healPopupSeq++;
            healPopupTarget = targetIdx;
            healPopupAmt = amt;
            hitPopupDirty = true;
        }

        private void EmitHudSnapshot(bool p1Shadow, bool p2Shadow, int p1ThrowMode, bool forceEmit = false)
        {
            var p1 = fighters[0];
            var p2 = fighters[1];
            string activeBanner = !string.IsNullOrEmpty(hitFeel.ActiveBanner) ? hitFeel.ActiveBanner : eventBanner;
            int rangedCdTicks = p1.Hero == HeroId.WuYong && propsDirector?.GetCompanion(0) != null
                ? propsDirector.GetCompanion(0).CooldownTicks
                : p1.RangedCooldownTicks;
            int rangedCdMax = p1.Hero == HeroId.WuYong && propsDirector?.GetCompanion(0) != null
                ? propsDirector.GetCompanion(0).MaxCooldownTicks
                : (p1.Hero == HeroId.LiuQuanwei && p1.IsBeastForm ? 95 : RangedCooldownMax);
            int rangedCdPct = Mathf.Clamp(Mathf.RoundToInt(rangedCdTicks * 100f / Mathf.Max(1, rangedCdMax)), 0, 100);
            int rangedCdSecTenths = Mathf.Clamp(Mathf.CeilToInt(rangedCdTicks / 6f), 0, 99);

            int p1IaidoPct = p1.Hero == HeroId.WuYong && p1.IaidoChargeTicks > 0
                ? Mathf.Clamp(Mathf.RoundToInt(p1.IaidoChargeTicks * 100f / 30f), 0, 100)
                : 0;
            int p1PerchPct = p1.Hero == HeroId.SunDeng && p1.IsMonkeyPerched
                ? Mathf.Clamp(Mathf.RoundToInt(p1.MonkeyPerchTicks * 100f / 150f), 0, 100)
                : 0;
            bool p1WakeupReady = p1.KnockdownTicks > 0 && p1.KnockdownTicks <= 24 && p1.transform.position.y <= 0.04f;
            bool p1ReviveReady = (p1.Hero == HeroId.XuXiao && !p1.HasUsedDarkIncarnation)
                || (p1.Hero == HeroId.WuYong && !p1.HasUsedShogunRevive);
            bool p2ReviveReady = (p2.Hero == HeroId.XuXiao && !p2.HasUsedDarkIncarnation)
                || (p2.Hero == HeroId.WuYong && !p2.HasUsedShogunRevive);

            var packet = new SF4NativeBridge.HudSnapshotPacket
            {
                p1Hp = p1.Health,
                p1MaxHp = p1.MaxHealth,
                p1Energy = p1.Energy,
                p1Guard = p1.GuardMeter,
                p1UltReady = p1.IsPhase2UltimateReady,
                p1RangedCd = rangedCdPct,
                p1RangedCdSecTenths = rangedCdSecTenths,
                p1ShadowActive = p1Shadow,
                p1BeastForm = p1.IsBeastForm,
                p1IaidoPct = p1IaidoPct,
                p1PerchPct = p1PerchPct,
                p1WakeupReady = p1WakeupReady,
                p1ReviveReady = p1ReviveReady,
                p2Hp = p2.Health,
                p2MaxHp = p2.MaxHealth,
                p2Energy = p2.Energy,
                p2Guard = p2.GuardMeter,
                p2UltReady = p2.IsPhase2UltimateReady,
                p2ShadowActive = p2Shadow,
                p2BeastForm = p2.IsBeastForm,
                p2ReviveReady = p2ReviveReady,
                p1Wins = wins[0],
                p2Wins = wins[1],
                roundNumber = roundNumber,
                roundTimeSeconds = RoundTimeSeconds,
                isIntroActive = hitFeel != null && hitFeel.IsIntroActive,
                comboHits = comboCount[0],
                comboDamage = comboDamage[0],
                p2ComboHits = comboCount[1],
                p2ComboDamage = comboDamage[1],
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
                healSeq = healPopupSeq,
                healAmt = healPopupAmt,
                healTarget = healPopupTarget,
                p1ThrowMode = p1ThrowMode
            };

            // Delta-filter idle snapshots so static frames don't spam JSON -> SwiftUI body recomputes!
            if (!forceEmit && hasLastHudPacket && HudPacketsEquivalent(LastHudSnapshot, packet))
            {
                return;
            }
            hasLastHudPacket = true;
            LastHudSnapshot = packet;
            HudEmitCount++;
            SF4NativeBridge.Instance?.EmitHudSnapshot(packet);
        }

        private static bool HudPacketsEquivalent(in SF4NativeBridge.HudSnapshotPacket a, in SF4NativeBridge.HudSnapshotPacket b)
        {
            return a.p1Hp == b.p1Hp && a.p2Hp == b.p2Hp
                && a.p1Energy == b.p1Energy && a.p2Energy == b.p2Energy
                && a.p1Guard == b.p1Guard && a.p2Guard == b.p2Guard
                && a.p1RangedCd == b.p1RangedCd && a.p1RangedCdSecTenths == b.p1RangedCdSecTenths
                && a.p1UltReady == b.p1UltReady && a.p2UltReady == b.p2UltReady
                && a.p1ShadowActive == b.p1ShadowActive && a.p2ShadowActive == b.p2ShadowActive
                && a.p1BeastForm == b.p1BeastForm && a.p2BeastForm == b.p2BeastForm
                && a.p1IaidoPct == b.p1IaidoPct && a.p1PerchPct == b.p1PerchPct
                && a.p1WakeupReady == b.p1WakeupReady
                && a.p1ReviveReady == b.p1ReviveReady && a.p2ReviveReady == b.p2ReviveReady
                && a.p1Wins == b.p1Wins && a.p2Wins == b.p2Wins
                && a.roundNumber == b.roundNumber && a.roundTimeSeconds == b.roundTimeSeconds
                && a.isIntroActive == b.isIntroActive
                && a.comboHits == b.comboHits && a.comboDamage == b.comboDamage
                && a.p2ComboHits == b.p2ComboHits && a.p2ComboDamage == b.p2ComboDamage
                && a.matchOver == b.matchOver && a.winnerIndex == b.winnerIndex
                && a.hitSeq == b.hitSeq && a.healSeq == b.healSeq
                && a.p1ThrowMode == b.p1ThrowMode
                && string.Equals(a.banner, b.banner, StringComparison.Ordinal);
        }

        private void StepSimulation60HzInternal(FighterInputState p1Input, FighterInputState p2Input)
        {
            tickCount++;
            if (hitStopTicks > 0)
            {
                hitStopTicks--;
                return;
            }
            simTickCount++;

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

            fighters[0].CapturePrevSimPosition();
            fighters[1].CapturePrevSimPosition();

            // Step active locked cinematic choreographies (Wu Yong Impale-Flip, 3-Stage Throws, Xu Xiao Chain Whip-Slam)
            if (impaleChoreo.active)
            {
                StepImpaleChoreography();
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                return;
            }
            if (throwChoreo.active)
            {
                StepThrowChoreography(p1Input, p2Input);
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                return;
            }
            if (chainChoreo.active)
            {
                StepChainYankChoreography();
                if (hitStopTicks == 0)
                {
                    propsDirector?.StepCombatProps60Hz(fighters, tickCount, vfxPool, cachedRetainerHitCb, cachedShadowDartHitCb, suppressPropHits: true);
                }
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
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
            if (koSequenceActive || matchOver || AnyChoreographyActive)
            {
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                return;
            }

            // Sample exact-tick skeletal poses for active attackers so blade/foot capsule sweeps are 100% synced!
            for (int i = 0; i < 2; i++)
            {
                var fi = fighters[i];
                if (fi.CurrentMove != MoveId.None)
                {
                    var d = SF4HeroCatalog.FrameData(fi.Hero, fi.CurrentMove, fi.IsBeastForm, fi.MoveChargeTicks);
                    if (fi.MoveAge >= d.startup && fi.MoveAge < d.startup + d.active)
                    {
                        fi.DriveActiveMoveClip(0f);
                    }
                }
            }

            // Check simultaneous Blade Clash (拼刀) & Throw Tech (拆投) before symmetric strike resolution
            if (!TryResolveBladeClash())
            {
                ResolveStrikesSymmetric();
            }

            fighters[0].CommitSimPosition();
            fighters[1].CommitSimPosition();
        }

        private void BeginImpaleChoreography(int atkIdx, int defIdx, bool isFierceShadow)
        {
            propsDirector?.RetractCompanion(0);
            propsDirector?.RetractCompanion(1);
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
            def.MonkeyPerchRiseTicks = 0;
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
                def.SnapSimPosition(new Vector3(impaleChoreo.targetLandX, 0.02f, 0f));
                atk.Facing = -dir;
                def.Facing = dir;

                float scale = ComboScaleTable[Mathf.Clamp(comboCount[impaleChoreo.atkIdx], 0, ComboScaleTable.Length - 1)];
                int slamDmg = Mathf.Max(90, Mathf.RoundToInt((impaleChoreo.isFierceShadow ? 320 : 225) * scale));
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
                    RecordHealPopup(impaleChoreo.atkIdx, heal);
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
            propsDirector?.RetractCompanion(0);
            propsDirector?.RetractCompanion(1);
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
            def.MonkeyPerchRiseTicks = 0;
            def.IaidoChargeTicks = 0;
            def.StunTicks = 32;
            def.StunInitialTicks = 32;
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

            // Stage 1 (ticks 0..11 = 200ms human-reactable window): Clinch Lock — Victim can input Weapon or QuickThrow to REACTIVE THROW TECH ("拆投!")!
            if (t <= 11)
            {
                if (defIn.weaponPressed || defIn.quickThrowPressed)
                {
                    throwChoreo.active = false;
                    actionBuffers[throwChoreo.defIdx].ClearOneShots();
                    def.ClearGrappleVictimPose();
                    def.SnapSimPosition(new Vector3(Mathf.Clamp(ap.x + dir * 0.96f, -ArenaHalfWidth, ArenaHalfWidth), 0f, 0f));
                    atk.CurrentMove = MoveId.None;
                    def.CurrentMove = MoveId.None;
                    def.StunTicks = 0;
                    def.StunInitialTicks = 0;
                    def.ThrowInvulnTicks = 12;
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

            // Stage 2 (ticks 12..20): Overhead Hoist (Forward Throw) OR Overhead Suplex Side-Swap (Back Throw)!
            if (t <= 20)
            {
                float u = (t - 12) / 8f;
                float smooth = u * u * (3f - 2f * u);
                float startX = ap.x + dir * 0.78f;
                float curX = Mathf.Lerp(startX, throwChoreo.targetLandX, smooth);
                float arcPeak = throwChoreo.isBackThrow ? 1.55f : 1.15f;
                float curY = Mathf.Lerp(0.18f, 0.12f, u) + Mathf.Sin(u * Mathf.PI) * arcPeak;
                float roll = throwChoreo.isBackThrow ? Mathf.Lerp(-10f, 178f, u) : Mathf.Lerp(-10f, 138f, u);
                def.SetGrappleVictimPose(new Vector3(curX, Mathf.Max(0.08f, curY), 0f), roll);
                if (t == 16 && throwChoreo.isBackThrow)
                {
                    atk.Facing = -dir;
                }
                return;
            }

            // Stage 3 (tick 21): Ground Slam + Heavy Knockdown!
            throwChoreo.active = false;
            def.ClearGrappleVictimPose();
            def.SnapSimPosition(new Vector3(throwChoreo.targetLandX, 0.02f, 0f));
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
            propsDirector?.RetractCompanion(0);
            propsDirector?.RetractCompanion(1);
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
            def.MonkeyPerchRiseTicks = 0;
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
                def.SnapSimPosition(new Vector3(chainChoreo.targetLandX, 0.02f, 0f));
                float scale = ComboScaleTable[Mathf.Clamp(comboCount[chainChoreo.atkIdx], 0, ComboScaleTable.Length - 1)];
                int slamDmg = Mathf.Max(80, Mathf.RoundToInt(180 * scale));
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

                atk.CurrentMove = MoveId.None;
                atk.MoveAge = 0;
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
            if (f.ThrowInvulnTicks > 0) f.ThrowInvulnTicks--;
            if (f.MonkeyAuraTicks > 0) f.MonkeyAuraTicks--;
            if (f.ShadowEmpowerTicks > 0) f.ShadowEmpowerTicks--;

            // Track fresh Guard / Back-pull edges UNCONDITIONALLY so holding Back across recovery never triggers phantom parries!
            bool holdingBack = input.moveX == -(int)f.Facing;
            bool freshBackEdge = holdingBack && prevBackHeld[idx] == 0;
            prevBackHeld[idx] = holdingBack ? 1 : 0;
            bool freshGuardEdge = input.guardHeld && prevGuardHeld[idx] == 0;
            prevGuardHeld[idx] = input.guardHeld ? 1 : 0;

            // Continuous ambient aura particles for empowered states (Shadow Beast wisps, Monkey golden sparks, Dark Incarnation cyan embers)
            if (simTickCount % 5 == 0 && (f.IsBeastForm || f.MonkeyAuraTicks > 0 || f.ShadowEmpowerTicks > 0))
            {
                vfxPool?.SpawnAmbientHeroAuraTick(f.transform.position + Vector3.up * 1.04f, f.Hero, f.IsBeastForm);
            }

            // Wu Yong Asynchronous Retainer Raid: usable in neutral or mid-attack, NEVER while stunned or knocked down!
            if (f.Hero == HeroId.WuYong && input.rangedPressed && propsDirector != null
                && f.KnockdownTicks == 0 && f.StunTicks == 0 && !AnyChoreographyActive)
            {
                if (propsDirector.TriggerWuYongRetainerRaid(idx, f, opp, vfxPool))
                {
                    actionBuffers[idx].rangedTTL = 0;
                    ShowCallout("死士突袭！", 0.70f);
                }
            }

            // Double-tap Dash detection on rising moveX edge within 16 active simTicks (buffered 7t so dashes out of recovery feel crisp!)
            if (input.moveX != 0 && prevMoveX[idx] == 0)
            {
                if (lastTapDir[idx] == input.moveX && (simTickCount - lastTapTick[idx]) <= 16)
                {
                    actionBuffers[idx].dashTTL = ActionBufferWindowTicks;
                    actionBuffers[idx].dashDir = input.moveX;
                    lastTapDir[idx] = 0;
                }
                else
                {
                    lastTapDir[idx] = input.moveX;
                    lastTapTick[idx] = simTickCount;
                }
            }
            prevMoveX[idx] = input.moveX;
            int bufferedDashDir = actionBuffers[idx].dashTTL > 0 ? actionBuffers[idx].dashDir : 0;

            // Update facing only while standing/neutral (NEVER spin a prone knockdown body 180 deg when opponent jumps over!)
            if (f.CurrentMove == MoveId.None && f.KnockdownTicks == 0 && !f.IsMonkeyPerched && f.DarkIncarnationReviveTicks == 0)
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

            // Sun Deng Ascension Pillar Perch Stance (smooth 6-tick climb to `Y = 1.68m`; Forward Plunge, Back-Vault Strike, & Heavenly Pillar!)
            if (f.IsMonkeyPerched)
            {
                f.MonkeyPerchTicks--;
                f.IsGuarding = false;
                f.IsCrouching = false;
                f.Velocity = Vector3.zero;
                float perchY = 1.68f;
                if (f.MonkeyPerchRiseTicks > 0)
                {
                    f.MonkeyPerchRiseTicks--;
                    float riseU = 1f - f.MonkeyPerchRiseTicks / 6f;
                    perchY = Mathf.Lerp(0f, 1.68f, riseU * riseU * (3f - 2f * riseU));
                }
                f.transform.position = new Vector3(f.transform.position.x, perchY, 0f);
                float pdx = opp.transform.position.x - f.transform.position.x;
                if (Mathf.Abs(pdx) >= 0.02f) f.Facing = pdx > 0f ? 1f : -1f;

                if ((input.shadowPressed || input.ultimatePressed) && f.Energy >= ShadowArtCost)
                {
                    actionBuffers[idx].shadowTTL = 0;
                    actionBuffers[idx].ultimateTTL = 0;
                    f.IsMonkeyPerched = false;
                    f.MonkeyPerchTicks = 0;
                    f.MonkeyPerchRiseTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Energy = Mathf.Max(0, f.Energy - ShadowArtCost);
                    f.MonkeyAuraTicks = 280;
                    f.Velocity = new Vector3(f.Facing * 2.2f, -3.2f, 0f);
                    TriggerDirectionalShadowArt(idx, f, MoveId.MonkeyHeavenlyPillar);
                }
                else if (input.weaponPressed || input.kickPressed || input.rangedPressed)
                {
                    int actMoveX = input.weaponPressed ? actionBuffers[idx].weaponX : (input.kickPressed ? actionBuffers[idx].kickX : input.moveX);
                    actionBuffers[idx].weaponTTL = 0;
                    actionBuffers[idx].kickTTL = 0;
                    actionBuffers[idx].rangedTTL = 0;
                    bool backVault = actMoveX == -(int)f.Facing || input.moveX == -(int)f.Facing;
                    f.IsMonkeyPerched = false;
                    f.MonkeyPerchTicks = 0;
                    f.MonkeyPerchRiseTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Velocity = backVault
                        ? new Vector3(-f.Facing * 2.15f, 1.80f, 0f)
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
                    f.MonkeyPerchRiseTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Velocity = new Vector3(-f.Facing * 1.4f, 1.2f, 0f);
                }
                else if (input.moveX == -(int)f.Facing)
                {
                    // 12-tick (200ms) grace so player can comfortably chord Back + Weapon for Back-Ascension Vault Strike!
                    perchBackGrace[idx]++;
                    if (perchBackGrace[idx] >= 12)
                    {
                        f.IsMonkeyPerched = false;
                        f.MonkeyPerchTicks = 0;
                        f.MonkeyPerchRiseTicks = 0;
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
                        actionBuffers[idx].kickTTL = 0;
                        f.KnockdownTicks = 0;
                        f.JuggleHitsTaken = 0;
                        f.WallSplatUsed = false;
                        comboCount[1 - idx] = 0;
                        comboDamage[1 - idx] = 0;
                        StartMove(idx, f, MoveId.WakeupKick);
                    }
                    else if ((input.vertical < 0 && input.moveX != 0) || bufferedDashDir != 0)
                    {
                        int rDir = bufferedDashDir != 0 ? bufferedDashDir : input.moveX;
                        actionBuffers[idx].dashTTL = 0;
                        actionBuffers[idx].dashDir = 0;
                        f.KnockdownTicks = 0;
                        f.JuggleHitsTaken = 0;
                        f.WallSplatUsed = false;
                        comboCount[1 - idx] = 0;
                        comboDamage[1 - idx] = 0;
                        StartMove(idx, f, rDir == (int)f.Facing ? MoveId.RollForward : MoveId.RollBack);
                    }
                }
                // Close 1-frame wakeup meaty/throw loop hole immediately upon natural getup!
                if (f.KnockdownTicks == 0 && f.CurrentMove == MoveId.None)
                {
                    f.InvulnTicks = Mathf.Max(f.InvulnTicks, 4);
                    f.ThrowInvulnTicks = Mathf.Max(f.ThrowInvulnTicks, 12);
                    f.IsGuarding = f.GuardLockoutTicks == 0 && (input.guardHeld || input.moveX == 0 || holdingBack);
                    f.JuggleHitsTaken = 0;
                    f.WallSplatUsed = false;
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                }
            }
            else if (f.StunTicks > 0)
            {
                f.StunTicks--;
                if (f.StunTicks == 0)
                {
                    // Preserve guard across stun -> neutral transition (eliminates 1-frame unblockable gap!) + throw invuln > 7t action buffer!
                    f.ThrowInvulnTicks = Mathf.Max(f.ThrowInvulnTicks, 8);
                    f.IsGuarding = f.transform.position.y <= 0.04f && f.GuardLockoutTicks == 0 && (input.guardHeld || input.moveX == 0 || holdingBack);
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                    f.JuggleHitsTaken = 0;
                    f.WallSplatUsed = false;
                }
            }
            else if (f.IaidoChargeTicks > 0 && f.Hero == HeroId.WuYong)
            {
                // Wu Yong Hold-Weapon Iaido Charge (`heavy_charge` -> unblockable Critical Heavy on release or 68t!)
                f.IsGuarding = false;
                if (input.weaponHeld && f.IaidoChargeTicks < 68)
                {
                    f.IaidoChargeTicks++;
                    if (f.IaidoChargeTicks == 30)
                    {
                        vfxPool?.SpawnUnblockableGlint(f.PeekWeaponTipPosition());
                        SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.88f, pan);
                        ShowCallout("居合蓄满！", 0.55f);
                    }
                }
                else
                {
                    int charged = f.IaidoChargeTicks;
                    f.IaidoChargeTicks = 0;
                    actionBuffers[idx].heavyTTL = 0;
                    StartMove(idx, f, MoveId.Heavy, chargeTicks: charged);
                }
            }
            else if (f.CurrentMove != MoveId.None)
            {
                StepActiveMove(idx, f, opp, input, pan);
            }
            else
            {
                StepNeutralFighter(idx, f, opp, input, bufferedDashDir, holdingBack, freshBackEdge, freshGuardEdge, pan);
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

            // Seamless Hold-Weapon upgrade: holding weapon during early windup of ANY grounded normal weapon attack morphs cleanly into Heavy (or Wu Yong Iaido Charge!)
            bool canUpgradeToHeavy = f.CurrentMove == MoveId.Jab
                || f.CurrentMove == MoveId.WeaponForward
                || f.CurrentMove == MoveId.WeaponBack
                || f.CurrentMove == MoveId.WeaponUp
                || f.CurrentMove == MoveId.WeaponDown;
            if (input.weaponHeldHeavy && canUpgradeToHeavy && !f.MoveStartedAirborne && f.transform.position.y <= 0.04f && f.MoveAge <= 12 && !f.MoveConnected)
            {
                actionBuffers[idx].heavyTTL = 0;
                actionBuffers[idx].weaponTTL = 0;
                if (f.Hero == HeroId.WuYong && input.weaponHeld)
                {
                    f.CurrentMove = MoveId.None;
                    f.MoveAge = 0;
                    f.IaidoChargeTicks = 12;
                    vfxPool?.SpawnUnblockableGlint(f.PeekWeaponTipPosition());
                    SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.82f, pan);
                }
                else
                {
                    StartMove(idx, f, MoveId.Heavy);
                    // Credit the player's hold duration cleanly so Heavy doesn't feel sluggish after hold threshold!
                    f.MoveAge = 6;
                }
                return;
            }

            // DashForward cancelable from age 4+ into valid attacks/throws for crisp SF4 rushdown!
            if (f.CurrentMove == MoveId.DashForward && f.MoveAge >= 4)
            {
                bool canShadowCancel = (input.shadowPressed || input.ultimatePressed) && CanCastShadowOrUltimate(f);
                float cancelDist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);
                bool cancelOppThrowable = opp.KnockdownTicks == 0 && opp.StunTicks == 0
                    && opp.ThrowInvulnTicks == 0 && opp.transform.position.y <= 0.08f && !opp.IsMonkeyPerched;
                bool canThrowCancel = input.quickThrowPressed && cancelDist <= ThrowMaxDist + 0.14f && cancelOppThrowable;
                if (input.weaponPressed || input.kickPressed || canShadowCancel || canThrowCancel)
                {
                    float faceDx = opp.transform.position.x - f.transform.position.x;
                    if (Mathf.Abs(faceDx) >= 0.02f) f.Facing = faceDx > 0f ? 1f : -1f;
                    f.CurrentMove = MoveId.None;
                    f.MoveAge = 0;
                    f.InvulnTicks = 0;
                    StepNeutralFighter(idx, f, opp, input, 0, input.moveX == -(int)f.Facing, false, false, pan);
                    return;
                }
            }

            // Queue 3-hit weapon combo (Jab -> Cross -> Finisher) cleanly from tick 2+ so crisp tapping NEVER drops strings!
            if (input.weaponPressed && (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                && f.MoveAge >= 2 && !f.QueuedNextCombo)
            {
                actionBuffers[idx].weaponTTL = 0;
                f.QueuedNextCombo = true;
            }

            // Hit-Confirm Cancel Tree: opens IMMEDIATELY on hit so players can cleanly cancel normals into Shadow Arts / Ultimates!
            if (f.MoveConnected && f.MoveAge >= data.startup && f.MoveAge <= data.startup + data.active + data.recovery / 2)
            {
                if ((input.shadowPressed || input.ultimatePressed) && CanCastShadowOrUltimate(f))
                {
                    var shIn = input;
                    if (actionBuffers[idx].shadowTTL > 0)
                    {
                        shIn.moveX = actionBuffers[idx].shadowX;
                        shIn.vertical = actionBuffers[idx].shadowV;
                    }
                    actionBuffers[idx].shadowTTL = 0;
                    actionBuffers[idx].ultimateTTL = 0;
                    DispatchShadowButton(idx, f, opp, shIn);
                    return;
                }
                if (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                {
                    if (input.kickPressed)
                    {
                        var kIn = input;
                        if (actionBuffers[idx].kickTTL > 0)
                        {
                            kIn.moveX = actionBuffers[idx].kickX;
                            kIn.vertical = actionBuffers[idx].kickV;
                        }
                        actionBuffers[idx].kickTTL = 0;
                        StartMove(idx, f, ResolveKickDirection(f, kIn));
                        return;
                    }
                    if (input.rangedPressed && CanCastRanged(idx, f))
                    {
                        actionBuffers[idx].rangedTTL = 0;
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
                        stepX = f.MoveAge <= 10 ? f.Facing * data.lungeSpeed * FixedDt : f.Facing * Mathf.Min(3.4f * FixedDt, Mathf.Max(0f, gap - 0.72f));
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

            // Smoothly chain into next 3-hit combo step (+2t hit-confirm link guarantees true Jab -> Cross -> Finisher combo!)
            int comboChainTick = f.MoveConnected ? (data.startup + data.active + 2) : (data.startup + data.active + 10);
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
                f.MoveStartedAirborne = false;
            }
        }

        private void StepPhase2UltimateChoreography(int idx, SF4FighterController f, SF4FighterController opp, float pan)
        {
            switch (f.Hero)
            {
                case HeroId.WuYong:
                    // 奥义 · 瞬狱杀: Tick 12 phantom flash-step behind opponent, freeze them, and IMMEDIATELY flip Facing toward victim!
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
                        f.SnapSimPosition(new Vector3(behindX, 0f, 0f));
                        float dxNow = opp.transform.position.x - f.transform.position.x;
                        if (Mathf.Abs(dxNow) >= 0.02f) f.Facing = dxNow > 0f ? 1f : -1f;
                        vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 1.05f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong), 1.55f, 0.36f);
                        if (opp.InvulnTicks == 0)
                        {
                            opp.CurrentMove = MoveId.None;
                            opp.QueuedNextCombo = false;
                            opp.IsGuarding = false;
                            opp.IsMonkeyPerched = false;
                            opp.MonkeyPerchTicks = 0;
                            opp.MonkeyPerchRiseTicks = 0;
                            opp.IaidoChargeTicks = 0;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 24);
                            opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 24);
                        }
                        SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.92f, pan);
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
                            opp.MonkeyPerchRiseTicks = 0;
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

        private void StepNeutralFighter(
            int idx,
            SF4FighterController f,
            SF4FighterController opp,
            FighterInputState input,
            int detectedDashDir,
            bool holdingBack,
            bool freshBackEdge,
            bool freshGuardEdge,
            float pan)
        {
            bool grounded = f.transform.position.y <= 0.04f;
            float dist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);

            // Air attacks when jumping (`Weapon` -> diving `WeaponDown`, `Kick` -> diving `KickUp`)
            if (!grounded)
            {
                f.IsGuarding = false;
                f.IsCrouching = false;
                if (input.weaponPressed)
                {
                    actionBuffers[idx].weaponTTL = 0;
                    StartMove(idx, f, MoveId.WeaponDown);
                    return;
                }
                if (input.kickPressed)
                {
                    actionBuffers[idx].kickTTL = 0;
                    StartMove(idx, f, MoveId.KickUp);
                    return;
                }
                return;
            }

            // Manual Crouch (`Down` neutral ducks High kicks, Shadow Darts & Xu Xiao Chain!)
            f.IsCrouching = input.vertical < 0 && input.moveX == 0;

            // Evasive Roll (`Down + Forward/Back` with 2-tick chord grace so Down+Weapon doesn't roll accidentally)
            if (input.vertical < 0 && input.moveX != 0
                && !input.weaponPressed && !input.kickPressed && !input.shadowPressed && !input.ultimatePressed && !input.rangedPressed && !input.quickThrowPressed)
            {
                rollChordGrace[idx]++;
                if (rollChordGrace[idx] >= 2)
                {
                    rollChordGrace[idx] = 0;
                    actionBuffers[idx].dashTTL = 0;
                    actionBuffers[idx].dashDir = 0;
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
            if (detectedDashDir != 0
                && !input.weaponPressed && !input.weaponHeldHeavy && !input.kickPressed && !input.shadowPressed && !input.ultimatePressed && !input.rangedPressed && !input.quickThrowPressed)
            {
                actionBuffers[idx].dashTTL = 0;
                actionBuffers[idx].dashDir = 0;
                bool forward = detectedDashDir == (int)f.Facing;
                StartMove(idx, f, forward ? MoveId.DashForward : MoveId.DashBack);
                SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.68f, pan);
                return;
            }

            // Auto-Block + Fresh-Edge 8-Tick Perfect Parry (gated cleanly on GuardLockoutTicks == 0!)
            bool canGuard = f.GuardLockoutTicks == 0 && (input.guardHeld || input.moveX == 0 || holdingBack);
            f.IsGuarding = canGuard;
            if (f.GuardLockoutTicks == 0 && (freshGuardEdge || freshBackEdge) && f.ParryCooldownTicks == 0)
            {
                f.ParryWindowTicks = 8;
                f.ParryCooldownTicks = 18;
            }
            // Regenerate guard posture both when actively advancing (+4/tick) AND when standing neutral (+2/tick)!
            if (!f.IsGuarding) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 4);
            else if (!input.guardHeld && input.moveX == 0 && f.StunTicks == 0) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 2);

            // Priority 1: Shadow / Directional Shadow Arts / Phase-2 Ultimate!
            if ((input.shadowPressed || input.ultimatePressed) && CanCastShadowOrUltimate(f))
            {
                var shIn = input;
                if (actionBuffers[idx].shadowTTL > 0)
                {
                    shIn.moveX = actionBuffers[idx].shadowX;
                    shIn.vertical = actionBuffers[idx].shadowV;
                }
                actionBuffers[idx].shadowTTL = 0;
                actionBuffers[idx].ultimateTTL = 0;
                DispatchShadowButton(idx, f, opp, shIn);
                return;
            }

            // Priority 2: Hero Signature Ranged / Ascension Perch
            if (input.rangedPressed && CanCastRanged(idx, f))
            {
                actionBuffers[idx].rangedTTL = 0;
                TriggerRangedSkill(idx, f, opp);
                return;
            }

            // Priority 3: Quick Throw (Gamepad RB or Contextual Throw — beats standing guard, never active stun/blockstun, respects ThrowInvulnTicks!)
            bool oppThrowable = opp.KnockdownTicks == 0 && opp.StunTicks == 0
                && opp.ThrowInvulnTicks == 0 && opp.transform.position.y <= 0.08f && !opp.IsMonkeyPerched;
            if (input.quickThrowPressed && dist <= ThrowMaxDist + 0.14f && oppThrowable)
            {
                int qx = actionBuffers[idx].quickThrowTTL > 0 ? actionBuffers[idx].quickThrowX : input.moveX;
                actionBuffers[idx].quickThrowTTL = 0;
                StartMove(idx, f, qx == -(int)f.Facing ? MoveId.ThrowBack : MoveId.ThrowForward);
                return;
            }

            // Priority 4: Hold-Weapon Heavy / Wu Yong Iaido Charge
            if (input.weaponHeldHeavy)
            {
                actionBuffers[idx].heavyTTL = 0;
                actionBuffers[idx].weaponTTL = 0;
                if (f.Hero == HeroId.WuYong && input.weaponHeld)
                {
                    f.IaidoChargeTicks = 12;
                    vfxPool?.SpawnUnblockableGlint(f.PeekWeaponTipPosition());
                    SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.80f, pan);
                }
                else
                {
                    StartMove(idx, f, MoveId.Heavy);
                }
                return;
            }

            // Priority 5: 4-Way Directional Weapon + Close Throw (uses captured buffered direction!) + Neutral 3-Hit Combo
            if (input.weaponPressed)
            {
                int wX = actionBuffers[idx].weaponTTL > 0 ? actionBuffers[idx].weaponX : input.moveX;
                int wV = actionBuffers[idx].weaponTTL > 0 ? actionBuffers[idx].weaponV : input.vertical;
                actionBuffers[idx].weaponTTL = 0;
                bool canCloseThrow = dist <= ThrowMaxDist && oppThrowable && wV == 0;
                if (canCloseThrow && wX == (int)f.Facing) StartMove(idx, f, MoveId.ThrowForward);
                else if (canCloseThrow && wX == -(int)f.Facing) StartMove(idx, f, MoveId.ThrowBack);
                else if (wV > 0) StartMove(idx, f, MoveId.WeaponUp);
                else if (wV < 0) StartMove(idx, f, MoveId.WeaponDown);
                else if (wX == (int)f.Facing) StartMove(idx, f, MoveId.WeaponForward);
                else if (wX == -(int)f.Facing) StartMove(idx, f, MoveId.WeaponBack);
                else StartMove(idx, f, MoveId.Jab);
                return;
            }

            // Priority 6: 5-Way Directional Kicks (including KickBack, uses captured buffered direction!)
            if (input.kickPressed)
            {
                var kIn = input;
                if (actionBuffers[idx].kickTTL > 0)
                {
                    kIn.moveX = actionBuffers[idx].kickX;
                    kIn.vertical = actionBuffers[idx].kickV;
                }
                actionBuffers[idx].kickTTL = 0;
                StartMove(idx, f, ResolveKickDirection(f, kIn));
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
                if ((simTickCount % 18) == 0)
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

            // Unconditional gravity & floor clamp (progressive juggle gravity prevents infinite air loops!)
            if (p.y > 0f || v.y > 0f)
            {
                float grav = (f.StunTicks > 0 && p.y > 0.05f)
                    ? 16.5f * (1f + f.JuggleHitsTaken * 0.16f)
                    : 16.5f;
                v.y -= grav * FixedDt;
            }
            if (p.y <= 0f)
            {
                float impactVy = v.y;
                p.y = 0f;

                // Clean landing cancel for airborne normal attacks (6-tick crisp landing recovery!)
                if (wasAirborne && f.MoveStartedAirborne && f.CurrentMove != MoveId.None
                    && f.CurrentMove != MoveId.MonkeyAscensionPlunge)
                {
                    var mData = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
                    if (!mData.isShadowSkill && !mData.isPhase2Ultimate)
                    {
                        f.MoveAge = Mathf.Max(f.MoveAge, mData.TotalDuration - 6);
                        f.MoveStartedAirborne = false;
                    }
                }
                if (f.StunTicks == 0 && f.KnockdownTicks == 0)
                {
                    f.JuggleHitsTaken = 0;
                    f.WallSplatUsed = false;
                }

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

            // Single-per-combo Wall-Splat bounce when heavily knocked into arena edge (prevents infinite corner splat loop!)
            if (f.StunTicks > 10 && !f.WallSplatUsed && Mathf.Abs(p.x) >= ArenaHalfWidth && Mathf.Abs(v.x) > 3.2f)
            {
                f.WallSplatUsed = true;
                float bounceDir = p.x > 0f ? -1f : 1f;
                v.x = bounceDir * 2.4f;
                v.y = Mathf.Max(v.y, 2.8f);
                f.StunTicks += 16;
                f.StunInitialTicks = Mathf.Max(f.StunInitialTicks, f.StunTicks);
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
            // At 100% Shadow, tapping Shadow/Ultimate ALWAYS fires Phase-2 Ultimate (even while moving forward/back); Down+Shadow casts Directional Shadow Art!
            bool wantsPhase2 = f.IsPhase2UltimateReady && (input.ultimatePressed || input.vertical >= 0);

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
                // Smooth 6-tick climb atop the Dragon Monkey Pillar (`0 -> 1.68m`) — matches pillar rise animation!
                f.RangedCooldownTicks = RangedCooldownMax;
                f.IsMonkeyPerched = true;
                f.MonkeyPerchTicks = 150;
                f.MonkeyPerchRiseTicks = 6;
                perchBackGrace[idx] = 0;
                f.Velocity = Vector3.zero;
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
                    // Launch chain unsnagged; ApplyStrikeHit upgrades to SetChainSnagged ONLY on real unblocked hit!
                    propsDirector?.TriggerXuXiaoChain(idx, f, opp, snagged: false);
                    Color forgeGold = new Color(1.95f, 0.92f, 0.26f, 1f);
                    Vector3 castPt = f.LeftHandTransform != null ? f.LeftHandTransform.position : f.transform.position + new Vector3(f.Facing * 0.42f, 1.18f, 0f);
                    vfxPool?.SpawnStateRing(castPt, forgeGold, 0.10f, 0.44f, 0.24f);
                    vfxPool?.SpawnShadowSmokePlume(castPt, forgeGold, smokeCount: 6, emberCount: 12, spreadRadius: 0.32f);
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
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);

            // Retainer Raid is cleanly parriable and blockable (never an unfair unblockable puppet loop!)
            if (def.IsGuarding && def.ParryWindowTicks > 0)
            {
                def.ParryWindowTicks = 0;
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 200);
                def.Energy = Mathf.Min(100, def.Energy + 20);
                def.TriggerGuardImpactFlash();
                propsDirector?.RetractCompanion(ownerIdx);
                if (1 - ownerIdx == 0) parryCountP1++;
                hitFeel?.TriggerImpact(new Vector2(-hitDir, 0.2f), true, false);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.92f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.90f);
                ShowCallout("精准弹反！", 0.78f);
                return;
            }
            if (def.IsGuarding)
            {
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - 125);
                def.TriggerGuardImpactFlash();
                if (def.GuardMeter == 0)
                {
                    def.IsGuarding = false;
                    def.StunTicks = 48;
                    def.StunInitialTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(hitDir, true, false, false);
                    hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), true, true);
                    vfxPool?.SpawnGuardBreakShatter(contactPt, hitDir);
                    RecordHitPopup(1 - ownerIdx, 0, kind: 4, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.95f, pan);
                    ShowCallout("破 防！", 0.85f);
                }
                else
                {
                    def.StunTicks = Mathf.Max(def.StunTicks, 12);
                    def.StunInitialTicks = Mathf.Max(def.StunInitialTicks, def.StunTicks);
                    def.Velocity = new Vector3(hitDir * 0.75f, 0f, 0f);
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 0.95f, 0.22f, false);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.82f, pan);
                }
                owner.Energy = Mathf.Min(100, owner.Energy + 8);
                def.Energy = Mathf.Min(100, def.Energy + 6);
                return;
            }

            float scale = ComboScaleTable[Mathf.Clamp(comboCount[ownerIdx], 0, ComboScaleTable.Length - 1)];
            int rawDmg = Mathf.Max(20, Mathf.RoundToInt((isSecondSlash ? 200 : 180) * scale));
            bool armorAbsorbed = def.IsHyperArmored;
            int dmg = armorAbsorbed ? Mathf.Max(20, Mathf.RoundToInt(rawDmg * 0.45f)) : rawDmg;
            def.Health = Mathf.Max(0, def.Health - dmg);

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
                def.MonkeyPerchRiseTicks = 0;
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
            if (!armorAbsorbed)
            {
                comboCount[ownerIdx]++;
                comboDamage[ownerIdx] += dmg;
                if (ownerIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
            }
            CheckDefeatOrRevive(ownerIdx, 1 - ownerIdx, pan);
        }

        private void HandleShadowDartHit(int ownerIdx, Vector3 contactPt, bool isBeast, float dartDir)
        {
            var owner = fighters[ownerIdx];
            var def = fighters[1 - ownerIdx];
            if (def.Health <= 0 || def.InvulnTicks > 0 || koSequenceActive || AnyChoreographyActive) return;

            float hitDir = Mathf.Abs(dartDir) > 0.01f ? Mathf.Sign(dartDir) : owner.Facing;
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);
            if (def.IsGuarding && def.ParryWindowTicks > 0)
            {
                def.ParryWindowTicks = 0;
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 200);
                def.Energy = Mathf.Min(100, def.Energy + 20);
                def.TriggerGuardImpactFlash();
                if (1 - ownerIdx == 0) parryCountP1++;
                hitFeel?.TriggerImpact(new Vector2(-hitDir, 0.2f), true, false);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.92f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.90f);
                ShowCallout("精准弹反！", 0.78f);
                return;
            }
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
                owner.Energy = Mathf.Min(100, owner.Energy + 8);
                def.Energy = Mathf.Min(100, def.Energy + 8);
                return;
            }

            float scale = ComboScaleTable[Mathf.Clamp(comboCount[ownerIdx], 0, ComboScaleTable.Length - 1)];
            int rawDmg = Mathf.Max(20, Mathf.RoundToInt((isBeast ? 290 : 250) * scale));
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
                def.MonkeyPerchRiseTicks = 0;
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
            def.Energy = Mathf.Min(100, def.Energy + 8);
            if (!armorAbsorbed)
            {
                comboCount[ownerIdx]++;
                comboDamage[ownerIdx] += dmg;
                if (ownerIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
            }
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
                    a.QueuedNextCombo = false; b.QueuedNextCombo = false;
                    a.ThrowInvulnTicks = 12; b.ThrowInvulnTicks = 12;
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
            // Both fighters must be facing each other and their 3D weapon capsules must physically intersect!
            if ((b.transform.position.x - a.transform.position.x) * a.Facing < -0.25f) return false;
            if ((a.transform.position.x - b.transform.position.x) * b.Facing < -0.25f) return false;

            float tA = Mathf.Clamp01((a.MoveAge - da.startup) / (float)Mathf.Max(1, da.active - 1));
            float tB = Mathf.Clamp01((b.MoveAge - db.startup) / (float)Mathf.Max(1, db.active - 1));
            var capA = SF4Collision.BuildAttackCapsule(a, a.CurrentMove, tA);
            var capB = SF4Collision.BuildAttackCapsule(b, b.CurrentMove, tB);
            if (!SF4Collision.CapsulesIntersect(capA, capB, out Vector3 clashPt)) return false;

            a.MoveConnected = true; b.MoveConnected = true;
            a.CurrentMove = MoveId.None; b.CurrentMove = MoveId.None;
            a.QueuedNextCombo = false; b.QueuedNextCombo = false;
            a.Velocity = new Vector3(-a.Facing * 3.2f, 0f, 0f);
            b.Velocity = new Vector3(-b.Facing * 3.2f, 0f, 0f);
            a.TriggerGuardImpactFlash(); b.TriggerGuardImpactFlash();
            hitStopTicks = 9;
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
            f.MoveStartedAirborne = f.transform.position.y > 0.08f;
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

        private struct StrikeProbeResult
        {
            public bool valid;
            public bool isThrow;
            public bool isChain;
            public bool perchEvaded;
            public HitZone hitZone;
            public Vector3 contactPt;
            public MoveFrameData data;
            public int curSlice;
            public int allowedHits;
        }

        private bool IsInAttackStartup(SF4FighterController f)
        {
            if (f.CurrentMove == MoveId.None) return false;
            var d = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
            return f.MoveAge < d.startup;
        }

        private void ResolveStrikesSymmetric()
        {
            if (koSequenceActive || matchOver || AnyChoreographyActive) return;

            bool p0InStartupBefore = IsInAttackStartup(fighters[0]);
            bool p1InStartupBefore = IsInAttackStartup(fighters[1]);

            ProbeStrikeHit(0, 1, out StrikeProbeResult p0);
            ProbeStrikeHit(1, 0, out StrikeProbeResult p1);

            if (p0.perchEvaded)
            {
                fighters[1].Energy = Mathf.Min(100, fighters[1].Energy + 14);
                ShowCallout("攀棍闪避！", 0.55f);
            }
            if (p1.perchEvaded)
            {
                fighters[0].Energy = Mathf.Min(100, fighters[0].Energy + 14);
                ShowCallout("攀棍闪避！", 0.55f);
            }

            if (!p0.valid && !p1.valid) return;

            // True Symmetric Trade Arbitration: Strike cleanly beats Throw on BOTH sides; Throw vs Throw techs!
            if (p0.valid && p1.valid)
            {
                if (p0.isThrow && !p1.isThrow)
                {
                    p0.valid = false;
                    fighters[0].CurrentMove = MoveId.None;
                    fighters[0].MoveAge = 0;
                    fighters[0].QueuedNextCombo = false;
                }
                else if (p1.isThrow && !p0.isThrow)
                {
                    p1.valid = false;
                    fighters[1].CurrentMove = MoveId.None;
                    fighters[1].MoveAge = 0;
                    fighters[1].QueuedNextCombo = false;
                }
                else if (p0.isThrow && p1.isThrow)
                {
                    fighters[0].CurrentMove = MoveId.None; fighters[1].CurrentMove = MoveId.None;
                    fighters[0].QueuedNextCombo = false; fighters[1].QueuedNextCombo = false;
                    fighters[0].ThrowInvulnTicks = 12; fighters[1].ThrowInvulnTicks = 12;
                    fighters[0].Velocity = new Vector3(-fighters[0].Facing * 3.8f, 0f, 0f);
                    fighters[1].Velocity = new Vector3(-fighters[1].Facing * 3.8f, 0f, 0f);
                    hitStopTicks = 7;
                    Vector3 mid = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f + Vector3.up * 1.1f;
                    vfxPool?.SpawnParryBurst(mid);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, 0f);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.85f);
                    ShowCallout("拆 投！", 0.72f);
                    return;
                }
            }

            bool isTrade = p0.valid && p1.valid;
            bool p1DeferredKo = p0.valid && ApplyStrikeHit(0, 1, p0, p1InStartupBefore, deferKo: isTrade, suppressChoreo: isTrade);
            bool p2DeferredKo = p1.valid && ApplyStrikeHit(1, 0, p1, p0InStartupBefore, deferKo: isTrade, suppressChoreo: isTrade);

            if (p1DeferredKo || p2DeferredKo)
            {
                ResolveDeferredKoOrDoubleKo();
            }
        }

        private void ProbeStrikeHit(int atkIdx, int defIdx, out StrikeProbeResult res)
        {
            res = default;
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (atk.CurrentMove == MoveId.None) return;

            var data = SF4HeroCatalog.FrameData(atk.Hero, atk.CurrentMove, atk.IsBeastForm, atk.MoveChargeTicks);
            if (data.active <= 0 || data.hitCount <= 0) return;
            if (atk.MoveAge < data.startup || atk.MoveAge >= data.startup + data.active) return;

            // Liu Quanwei Ranged fires an independent 3D Shadow Kunai projectile (resolved in StepCombatProps60Hz)
            if (atk.CurrentMove == MoveId.Ranged && atk.Hero == HeroId.LiuQuanwei) return;

            float dxSigned = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
            float absDx = Mathf.Abs(def.transform.position.x - atk.transform.position.x);

            // Sun Deng perched high evades grounded low/mid strikes & gains +14 shadow energy ONLY when perched above 0.85m and attacker faces within strike range!
            if (def.IsMonkeyPerched && def.transform.position.y >= 0.85f && !data.isHigh && !data.isPhase2Ultimate && !atk.MoveStartedAirborne
                && atk.CurrentMove != MoveId.MonkeyHeavenlyPillar && atk.CurrentMove != MoveId.EmperorTransform)
            {
                if (atk.MoveAge == data.startup && dxSigned >= -0.25f && absDx <= 2.45f)
                {
                    res.perchEvaded = true;
                }
                return;
            }

            // High attacks whiff cleanly over a manual crouching defender (airborne attacks are Overheads and NEVER duckable!)
            if (data.isHigh && def.IsCrouching && !atk.MoveStartedAirborne && atk.transform.position.y <= 0.12f
                && atk.CurrentMove != MoveId.WeaponUp && atk.CurrentMove != MoveId.MonkeyAscensionPlunge && atk.CurrentMove != MoveId.MonkeyHeavenlyPillar)
            {
                return;
            }

            int allowedHits = Mathf.Max(1, data.hitCount);
            if (atk.MoveHitsLanded >= allowedHits) return;
            int hitSpacing = Mathf.Max(1, data.active / allowedHits);
            if (atk.MoveHitsLanded > 0 && (atk.MoveAge - data.startup) < atk.MoveHitsLanded * hitSpacing) return;

            HitZone hitZone = data.isHigh ? HitZone.High : (data.isLow ? HitZone.Low : HitZone.Mid);
            Vector3 contactPt = def.transform.position + new Vector3(-atk.Facing * 0.22f, 1.08f, 0f);
            bool hitValid;
            bool isChain = atk.CurrentMove == MoveId.Ranged && atk.Hero == HeroId.XuXiao;

            if (data.IsThrow)
            {
                hitValid = dxSigned >= -0.25f
                    && absDx <= ThrowMaxDist + 0.18f
                    && def.KnockdownTicks == 0
                    && def.StunTicks == 0
                    && def.ThrowInvulnTicks == 0
                    && def.InvulnTicks == 0
                    && def.transform.position.y <= 0.10f
                    && !def.IsMonkeyPerched;
            }
            else if (isChain)
            {
                bool defEvadingLow = def.IsCrouching
                    || def.CurrentMove == MoveId.RollForward || def.CurrentMove == MoveId.RollBack
                    || def.CurrentMove == MoveId.KickDown || def.CurrentMove == MoveId.WeaponDown;
                hitValid = dxSigned >= -0.25f && dxSigned <= 4.35f
                    && !defEvadingLow && !def.IsMonkeyPerched
                    && def.transform.position.y <= 0.65f
                    && def.KnockdownTicks == 0 && def.InvulnTicks == 0;
            }
            else
            {
                float denom = Mathf.Max(1, data.active - 1);
                float prevT = Mathf.Clamp01((atk.MoveAge - 1 - data.startup) / denom);
                float curT = Mathf.Clamp01((atk.MoveAge - data.startup) / denom);
                hitValid = SF4Collision.TestStrikeContact(atk, def, atk.CurrentMove, prevT, curT, data.hitsDowned, out hitZone, out contactPt);
            }

            if (!hitValid) return;

            res.valid = true;
            res.isThrow = data.IsThrow;
            res.isChain = isChain;
            res.hitZone = hitZone;
            res.contactPt = contactPt;
            res.data = data;
            res.allowedHits = allowedHits;
            res.curSlice = Mathf.Clamp((atk.MoveAge - data.startup) / hitSpacing, 0, allowedHits - 1);
        }

        private bool ApplyStrikeHit(int atkIdx, int defIdx, in StrikeProbeResult probe, bool defWasInStartup, bool deferKo, bool suppressChoreo)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            var data = probe.data;
            HitZone hitZone = probe.hitZone;
            Vector3 contactPt = probe.contactPt;

            // 3-Stage Grapple / Throw entry (clinch with 12-tick reactive Throw Tech window -> overhead hoist/suplex -> ground slam!)
            if (probe.isThrow)
            {
                atk.MoveConnected = true;
                atk.MoveHitsLanded = 1;
                BeginThrowChoreography(atkIdx, defIdx, data.move == MoveId.ThrowBack);
                return false;
            }

            atk.MoveConnected = true;
            // Synchronize multi-hit counter with current active slice so late final-slice strikes ALWAYS trigger knockdown!
            atk.MoveHitsLanded = Mathf.Max(atk.MoveHitsLanded + 1, probe.curSlice + 1);
            bool isFinalHitOfMove = atk.MoveHitsLanded >= probe.allowedHits;
            bool heavy = data.hitStop >= 9 || data.isPhase2Ultimate || data.isShadowSkill;
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);

            // Wu Yong ShogunDespotism frontal damage absorption (ticks 0..24: absorbs incoming frontal strikes into Shadow Energy!)
            if (def.Hero == HeroId.WuYong && def.CurrentMove == MoveId.ShogunDespotism && def.MoveAge <= 24
                && !data.isPhase2Ultimate && (atk.transform.position.x - def.transform.position.x) * def.Facing >= -0.25f)
            {
                if (probe.isChain) propsDirector?.CancelChain(atkIdx);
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
                if (probe.isChain) propsDirector?.CancelChain(atkIdx);
                def.ParryWindowTicks = 0;
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 240);
                def.Energy = Mathf.Min(100, def.Energy + 22);
                def.TriggerGuardImpactFlash();
                atk.CurrentMove = MoveId.None;
                atk.StunTicks = 30;
                atk.StunInitialTicks = 30;
                hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, 7) : 7;
                if (defIdx == 0) parryCountP1++;
                hitFeel?.TriggerImpact(new Vector2(-atk.Facing, 0.2f), true, true);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(2, 0.95f);
                ShowCallout("精准弹反！", 0.78f);
                return false;
            }

            // Standard Block / Guard Break check (Crouch cleanly blocks grounded lows with 0 posture drain; airborne attacks are Overheads!)
            if (!data.breaksBlock && def.IsGuarding)
            {
                if (probe.isChain) propsDirector?.CancelChain(atkIdx);
                bool lowBlockedByCrouch = data.isLow && def.IsCrouching && !atk.MoveStartedAirborne;
                int drain = lowBlockedByCrouch ? 0
                    : ((data.move == MoveId.Heavy || data.move == MoveId.Finisher) ? 360 : 140);
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - drain);
                def.TriggerGuardImpactFlash();

                // Corner pushback recoil onto attacker (full recoil on final hit; gentle on intermediate multi-hits!)
                if (Mathf.Abs(def.transform.position.x) >= ArenaHalfWidth - 0.14f)
                {
                    float cornerRecoil = isFinalHitOfMove ? 2.25f : 0.55f;
                    atk.Velocity = new Vector3(-atk.Facing * cornerRecoil, atk.Velocity.y, 0f);
                }

                // Liu Quanwei Beast Form 12% lifesteal on blocked claw strikes too!
                if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick)
                {
                    int heal = Mathf.RoundToInt(data.damage * 0.12f);
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                    RecordHealPopup(atkIdx, heal);
                }

                if (def.GuardMeter == 0)
                {
                    def.IsGuarding = false;
                    def.StunTicks = 48;
                    def.StunInitialTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(atk.Facing, true, hitZone == HitZone.High, hitZone == HitZone.Low);
                    hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, 8) : 8;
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
                    hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, 4) : 4;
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
            bool counterHit = !armorAbsorbed && defWasInStartup;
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

            bool willTriggerImpaleFlip = !suppressChoreo && !armorAbsorbed && atk.Health > 0 && def.Health > 0
                && atk.Hero == HeroId.WuYong
                && (data.move == MoveId.WeaponForward || data.move == MoveId.ShogunFierce);
            bool willTriggerChainYank = !suppressChoreo && !armorAbsorbed && atk.Health > 0 && def.Health > 0
                && probe.isChain;

            if (probe.isChain)
            {
                if (willTriggerChainYank)
                {
                    propsDirector?.SetChainSnagged(atkIdx, true, def);
                    Color forgeGold = new Color(1.95f, 0.92f, 0.26f, 1f);
                    Vector3 chestPt = def.ChestTransform != null ? def.ChestTransform.position : def.transform.position + Vector3.up * 1.12f;
                    vfxPool?.SpawnStateRing(chestPt, forgeGold, 0.18f, 0.85f, 0.28f);
                    vfxPool?.SpawnSparkImpact(chestPt, forgeGold * 1.25f, 1.35f, 0.32f, heavy: true);
                }
                else
                {
                    propsDirector?.CancelChain(atkIdx);
                }
            }

            if (armorAbsorbed)
            {
                def.TriggerHitRecoil(atk.Facing, false, false, false, armorAbsorbed: true);
                hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, 5) : 5;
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
                def.MonkeyPerchRiseTicks = 0;
                def.IaidoChargeTicks = 0;

                // Phase-2 Ultimate Beat 1 pulls a high/perched victim down cleanly so Beats 2-5 connect reliably!
                if (data.isPhase2Ultimate && atk.MoveHitsLanded == 1 && def.transform.position.y > 0.35f)
                {
                    Vector3 dp = def.transform.position;
                    dp.y = 0.35f;
                    def.transform.position = dp;
                    def.Velocity = new Vector3(def.Velocity.x, Mathf.Min(def.Velocity.y, 0f), 0f);
                }

                // Corner hit recoil onto attacker (full recoil on final hit; gentle on intermediate multi-hits!)
                if (Mathf.Abs(def.transform.position.x) >= ArenaHalfWidth - 0.14f && !willTriggerImpaleFlip && !willTriggerChainYank)
                {
                    float cornerRecoil = isFinalHitOfMove ? 2.15f : 0.55f;
                    atk.Velocity = new Vector3(-atk.Facing * cornerRecoil, atk.Velocity.y, 0f);
                }

                // Wu Yong ShogunDespotism on-hit pull to 0.88m & high juggle launch!
                if (data.move == MoveId.ShogunDespotism)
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

                // Authentic diminishing mid-air juggle pop when hitting an airborne defender!
                if (!willTriggerImpaleFlip && !willTriggerChainYank && !(data.knocksDown && isFinalHitOfMove) && def.transform.position.y > 0.14f)
                {
                    float jugglePop = Mathf.Max(1.6f, 4.4f - def.JuggleHitsTaken * 0.75f);
                    launchY = Mathf.Max(launchY, jugglePop);
                    def.JuggleHitsTaken++;
                }

                if (!willTriggerImpaleFlip && !willTriggerChainYank)
                {
                    def.Velocity = new Vector3(atk.Facing * kbScalar, launchY, 0f);
                    def.TriggerHitRecoil(atk.Facing, heavy || counterHit, hitZone == HitZone.High, hitZone == HitZone.Low);
                }
            }

            // Hero lifesteals: Liu Beast 18% claw lifesteal + Wu Yong Fierce Reprisal 25% lifesteal (independent heal popup channel!)
            if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick && !data.IsThrow)
            {
                int heal = Mathf.RoundToInt(finalDmg * 0.18f);
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                RecordHealPopup(atkIdx, heal);
            }
            else if (atk.Hero == HeroId.WuYong && data.move == MoveId.ShogunFierce)
            {
                int heal = Mathf.RoundToInt(finalDmg * 0.25f);
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                RecordHealPopup(atkIdx, heal);
            }

            atk.Energy = Mathf.Min(100, atk.Energy + (counterHit ? 22 : (data.isShadowSkill ? 0 : 14)));
            def.Energy = Mathf.Min(100, def.Energy + 12);
            if (!armorAbsorbed)
            {
                comboCount[atkIdx]++;
                comboDamage[atkIdx] += finalDmg;
                if (atkIdx == 0)
                {
                    if (comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
                    if (counterHit) counterHitsP1++;
                }

                int desiredStop = (willTriggerImpaleFlip || willTriggerChainYank)
                    ? 5
                    : (isFinalHitOfMove ? Mathf.Clamp(data.hitStop + (counterHit ? 3 : 0), 4, 11) : 3);
                hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, desiredStop) : desiredStop;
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
                    BeginImpaleChoreography(atkIdx, defIdx, data.move == MoveId.ShogunFierce);
                }
                else if (willTriggerChainYank)
                {
                    BeginChainYankChoreography(atkIdx, defIdx);
                }
            }

            if (deferKo && def.Health <= 0)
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
                hitStopTicks = 0;
                comboCount[atkIdx] = 0;
                comboDamage[atkIdx] = 0;
                def.HasUsedDarkIncarnation = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.24f);
                ResetRevivedFighterState(def);
                def.InvulnTicks = 46;
                def.DarkIncarnationReviveTicks = 42;
                def.ShadowEmpowerTicks = 360;
                def.Energy = 100;
                ApplyReviveShockwavePush(def, atk, 4.8f, 3.4f);
                RecordHealPopup(defIdx, def.Health);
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
                hitStopTicks = 0;
                comboCount[atkIdx] = 0;
                comboDamage[atkIdx] = 0;
                def.HasUsedShogunRevive = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.18f);
                ResetRevivedFighterState(def);
                def.InvulnTicks = 32;
                def.ShadowEmpowerTicks = 360;
                def.Energy = Mathf.Min(100, def.Energy + 65);
                ApplyReviveShockwavePush(def, atk, 4.2f, 2.8f);
                RecordHealPopup(defIdx, def.Health);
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
            def.MonkeyPerchRiseTicks = 0;
            def.KnockdownTicks = 0;
            def.KnockdownInitialTicks = 0;
            def.KnockdownBouncePending = false;
            def.StunTicks = 0;
            def.StunInitialTicks = 0;
            def.JuggleHitsTaken = 0;
            def.WallSplatUsed = false;
            def.Velocity = Vector3.zero;
            Vector3 dp = def.transform.position;
            dp.y = 0f;
            def.SnapSimPosition(dp);
        }

        private static void ApplyReviveShockwavePush(SF4FighterController def, SF4FighterController atk, float pushX, float pushY)
        {
            float reviveDx = atk.transform.position.x - def.transform.position.x;
            if (Mathf.Abs(reviveDx) <= 2.65f)
            {
                float pushDir = Mathf.Abs(reviveDx) >= 0.01f ? Mathf.Sign(reviveDx) : -atk.Facing;
                atk.Velocity = new Vector3(pushDir * pushX, pushY, 0f);
                if (atk.InvulnTicks == 0)
                {
                    atk.CurrentMove = MoveId.None;
                    atk.MoveAge = 0;
                    atk.QueuedNextCombo = false;
                    atk.StunTicks = Mathf.Max(atk.StunTicks, 14);
                    atk.StunInitialTicks = Mathf.Max(atk.StunInitialTicks, 14);
                }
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
            def.MonkeyPerchRiseTicks = 0;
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
                    d.MonkeyPerchRiseTicks = 0;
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
                fighters[i].MonkeyPerchRiseTicks = 0;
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
            bool willEndMatch = wasDoubleKo
                ? !(wins[0] == 1 && wins[1] == 1) && (wins[0] + 1 >= 2 || wins[1] + 1 >= 2)
                : (wins[Mathf.Clamp(koWinnerIndex, 0, 1)] + 1 >= 2);
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koIsDoubleKo = false;
            koIsTimeout = false;
            hitStopTicks = 0;
            fixedAccum = 0f;
            hitFeel?.ClearKoFinish(smoothExit: willEndMatch);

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

            // Keep standing neutral fighters symmetrically facing each other after pushback separation (NEVER flip prone knockdown!)
            float finalDx = p1.x - p0.x;
            if (Mathf.Abs(finalDx) >= 0.02f)
            {
                if (fighters[0].CurrentMove == MoveId.None && fighters[0].KnockdownTicks == 0) fighters[0].Facing = finalDx > 0f ? 1f : -1f;
                if (fighters[1].CurrentMove == MoveId.None && fighters[1].KnockdownTicks == 0) fighters[1].Facing = finalDx > 0f ? -1f : 1f;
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

            float dx = p1.transform.position.x - ai.transform.position.x;
            float dist = Mathf.Abs(dx);
            int toward = dx >= 0 ? 1 : -1;

            // Reactive AI Throw-Tech during clinch lock (checked BEFORE StunTicks guard because clinch sets StunTicks = 32!)
            if (throwChoreo.active && throwChoreo.defIdx == 1 && config.aiDifficulty >= 1)
            {
                bool techWindow = config.aiDifficulty >= 2
                    ? (throwChoreo.tick == 5 && ((aiDecisionSeq + tickCount) % 5 < 3))
                    : (throwChoreo.tick == 6 && ((aiDecisionSeq + tickCount) % 3 == 0));
                if (techWindow)
                {
                    outInp.quickThrowPressed = true;
                }
                return outInp;
            }

            // AI Wake-up options in final 22 ticks of knockdown (WakeupKick, Forward/Back Roll, or Guard!)
            if (ai.KnockdownTicks > 0)
            {
                aiPendingRollTicks = 0;
                if (ai.KnockdownTicks <= 22 && ai.transform.position.y <= 0.04f && config.aiDifficulty >= 1)
                {
                    bool aiCorneredKd = (ai.transform.position.x <= -ArenaHalfWidth + 0.75f && toward > 0)
                        || (ai.transform.position.x >= ArenaHalfWidth - 0.75f && toward < 0);
                    int choice = (aiDecisionSeq + ai.KnockdownTicks) % 4;
                    if (dist < 1.55f && choice == 0)
                    {
                        outInp.kickPressed = true;
                    }
                    else if (aiCorneredKd && dist < 2.2f && choice <= 2)
                    {
                        outInp.vertical = -1;
                        outInp.moveX = toward;
                    }
                    else if (dist < 1.9f && choice == 1)
                    {
                        outInp.vertical = -1;
                        outInp.moveX = -toward;
                    }
                    else
                    {
                        outInp.guardHeld = true;
                    }
                }
                return outInp;
            }

            if (ai.StunTicks > 0 || ai.DarkIncarnationReviveTicks > 0)
            {
                aiPendingRollTicks = 0;
                return outInp;
            }

            // AI 3-Hit Combo Continuation & Hit-Confirm Shadow Cancel while mid-combo!
            if (ai.CurrentMove != MoveId.None)
            {
                aiPendingRollTicks = 0;
                if ((ai.CurrentMove == MoveId.Jab || ai.CurrentMove == MoveId.Cross) && ai.MoveConnected && config.aiDifficulty >= 1)
                {
                    if (ai.Energy >= ShadowArtCost && (aiDecisionSeq % 3 == 0))
                    {
                        outInp.shadowPressed = true;
                        outInp.moveX = toward;
                    }
                    else if (!ai.QueuedNextCombo && (config.aiDifficulty >= 2 || ai.CurrentMove == MoveId.Jab))
                    {
                        outInp.weaponPressed = true;
                    }
                }
                return outInp;
            }

            // Sun Deng perched AI plunges or casts Heavenly Pillar cleanly onto player!
            if (ai.IsMonkeyPerched)
            {
                aiPendingRollTicks = 0;
                if (ai.MonkeyPerchTicks <= 130)
                {
                    if (ai.Energy >= ShadowArtCost && dist < 2.4f && (aiDecisionSeq % 3 == 0))
                        outInp.shadowPressed = true;
                    else
                        outInp.weaponPressed = true;
                }
                return outInp;
            }

            // Finish active 2-tick corner/evasion roll chord cleanly (only when grounded & neutral)!
            if (aiPendingRollTicks > 0)
            {
                aiPendingRollTicks--;
                if (ai.transform.position.y <= 0.04f)
                {
                    outInp.vertical = -1;
                    outInp.moveX = aiPendingRollDir;
                    return outInp;
                }
            }

            // Human-like martial pacing cadence (Learning 26f / Normal 16f / Master+ 10f — NEVER frantic spam!)
            int reactionCadence = config.aiDifficulty == 0 ? 26 : (config.aiDifficulty == 1 ? 16 : 10);

            if (aiDecisionCooldown > 0)
            {
                aiDecisionCooldown--;
                outInp.moveX = aiPlannedRelDir * toward;
                return outInp;
            }
            aiDecisionCooldown = reactionCadence;
            int seq = aiDecisionSeq++;

            // Anti-Perch: punish perched Sun Deng with upward anti-air WeaponUp / KickUp / Shadow Art instead of whiffing mids!
            if (p1.IsMonkeyPerched)
            {
                if (dist <= 2.35f)
                {
                    if (ai.Hero == HeroId.LiuQuanwei && !ai.IsBeastForm && ai.Energy >= ShadowArtCost)
                    {
                        outInp.shadowPressed = true;
                    }
                    else if (ai.IsPhase2UltimateReady)
                    {
                        outInp.ultimatePressed = true;
                    }
                    else if (seq % 2 == 0)
                    {
                        outInp.weaponPressed = true;
                        outInp.vertical = 1;
                    }
                    else
                    {
                        outInp.kickPressed = true;
                        outInp.vertical = 1;
                    }
                    return outInp;
                }
                aiPlannedRelDir = 1;
                outInp.moveX = toward;
                return outInp;
            }

            // Unblockable Heavy / Iaido Counter: NEVER sit in Guard against an unblockable! Interrupt or 2-tick Roll through!
            bool p1ThreatUnblockable = p1.IaidoChargeTicks >= 16;
            if (!p1ThreatUnblockable && p1.CurrentMove != MoveId.None)
            {
                var p1Data = SF4HeroCatalog.FrameData(p1.Hero, p1.CurrentMove, p1.IsBeastForm, p1.MoveChargeTicks);
                p1ThreatUnblockable = p1Data.breaksBlock && p1.MoveAge < p1Data.startup + p1Data.active;
            }
            if (p1ThreatUnblockable && dist < 2.55f && config.aiDifficulty >= 1)
            {
                if ((dist <= 1.55f && (seq % 2 == 0)) || ai.transform.position.y > 0.04f)
                {
                    outInp.kickPressed = true;
                }
                else
                {
                    aiPendingRollTicks = 1;
                    aiPendingRollDir = toward;
                    outInp.vertical = -1;
                    outInp.moveX = toward;
                }
                return outInp;
            }

            // Habit-counter anti-spam guard evaluated strictly on human reaction cadence (zero Frame-1 input reading!)
            if (playerRepeatCount >= 3 && p1.CurrentMove != MoveId.None && dist < 2.4f && config.aiDifficulty >= 1)
            {
                outInp.guardHeld = true;
                aiPlannedRelDir = -1;
                outInp.moveX = -toward;
                return outInp;
            }

            // Corner escape: real 2-tick Forward Roll first (seq=0,6,...) or jump-over (seq=3,9,...) when backed into arena edge under pressure!
            bool aiCornered = (ai.transform.position.x <= -ArenaHalfWidth + 0.65f && toward > 0)
                || (ai.transform.position.x >= ArenaHalfWidth - 0.65f && toward < 0);
            if (aiCornered && dist < 2.15f && (seq % 3 == 0))
            {
                if (seq % 6 == 3 || ai.transform.position.y > 0.04f)
                {
                    outInp.vertical = 1;
                    outInp.moveX = toward;
                }
                else
                {
                    aiPendingRollTicks = 1;
                    aiPendingRollDir = toward;
                    outInp.vertical = -1;
                    outInp.moveX = toward;
                }
                aiPlannedRelDir = 1;
                return outInp;
            }

            // True whiff-punish (gated on Normal/Master difficulty so Learning AI remains forgiving!)
            if (config.aiDifficulty >= 1 && p1.CurrentMove == MoveId.None && p1.GuardLockoutTicks > 0 && dist < 2.25f)
            {
                outInp.weaponPressed = true;
                outInp.moveX = toward;
                return outInp;
            }

            if (ai.IsPhase2UltimateReady && dist < 2.6f && (ai.Health < ai.MaxHealth * 0.55f || config.aiDifficulty >= 2))
            {
                outInp.ultimatePressed = true;
                return outInp;
            }
            if (ai.Energy >= ShadowArtCost && dist < 2.35f && (seq % 4 == 0))
            {
                outInp.shadowPressed = true;
                outInp.vertical = (seq % 8 == 0) ? -1 : 0;
                outInp.moveX = toward;
                return outInp;
            }

            if (dist > 2.35f)
            {
                aiPlannedRelDir = 1;
                outInp.moveX = toward;
                if (dist <= 3.95f && CanCastRanged(1, ai) && (seq % 3 == 0))
                {
                    outInp.rangedPressed = true;
                }
            }
            else if (p1.CurrentMove != MoveId.None && dist < 2.15f && config.aiDifficulty >= 1)
            {
                outInp.guardHeld = true;
                aiPlannedRelDir = -1;
                outInp.moveX = -toward;
            }
            else
            {
                aiPlannedRelDir = (seq % 4 == 0) ? -1 : 1;
                int roll = seq % 11;
                if (dist <= ThrowMaxDist && roll == 0 && config.aiDifficulty >= 1)
                {
                    outInp.quickThrowPressed = true;
                    outInp.moveX = (seq % 2 == 0) ? toward : -toward;
                }
                else if (dist < 1.38f && roll == 1)
                {
                    outInp.kickPressed = true;
                }
                else if (dist < 1.55f && roll == 2)
                {
                    outInp.kickPressed = true;
                    outInp.vertical = -1;
                }
                else if (dist < 1.85f && roll == 3)
                {
                    outInp.kickPressed = true;
                    outInp.moveX = toward;
                }
                else if (roll == 4)
                {
                    outInp.weaponHeldHeavy = true;
                }
                else if (roll == 5)
                {
                    outInp.weaponPressed = true;
                    outInp.vertical = -1;
                }
                else if (roll == 6)
                {
                    outInp.weaponPressed = true;
                    outInp.moveX = toward;
                }
                else if (roll == 7)
                {
                    outInp.weaponPressed = true;
                    outInp.vertical = 1;
                }
                else if (roll == 8)
                {
                    outInp.weaponPressed = true;
                    outInp.moveX = -toward;
                }
                else if (roll == 9)
                {
                    outInp.weaponPressed = true;
                }
                else
                {
                    outInp.moveX = aiPlannedRelDir * toward;
                }
            }
            return outInp;
        }
    }
}
