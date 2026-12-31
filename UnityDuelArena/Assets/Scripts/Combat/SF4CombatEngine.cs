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
    public sealed class SF4CombatEngine : MonoBehaviour, ISF4DeterministicSim
    {
        private SF4FighterController[] fighters;
        private SF4HitFeelDirector hitFeel;
        private SF4VFXPool vfxPool;
        private SF4StageAtmosphere stageAtmosphere;
        private SF4HeroPropsDirector propsDirector;
        private MatchLaunchConfig config;
        private bool CourtActive => config.courtRules && config.enable20ClashBind
            && !config.tutorialMode;
        private readonly SF4BladeClashDirector bladeClash20 = new SF4BladeClashDirector();
        private readonly SF4DualStanceDirector dualStance20 = new SF4DualStanceDirector();
        private readonly SF4DualStanceVisualRig20[] visualRigs20 = new SF4DualStanceVisualRig20[] { new SF4DualStanceVisualRig20(0), new SF4DualStanceVisualRig20(1) };
        private readonly SF4ReplayTakeoverRecorder replayTakeover20 = new SF4ReplayTakeoverRecorder();
        private readonly SF4NeuralGhostAI neuralGhost20 = new SF4NeuralGhostAI();
        private readonly SF4DynamicStageDirector dynamicWeather20 = new SF4DynamicStageDirector();
        private readonly SF4FrameMeter frameMeter20 = new SF4FrameMeter();
        private readonly SF4MasterTrialDojo masterTrialDojo20 = new SF4MasterTrialDojo();
        private readonly SF4RenderInterpolator[] renderInterps = new SF4RenderInterpolator[2];
        private bool stances20Initialized;
        private int riftExecutionsP1;
        private int whiffPunishesP1;
        private int sweetspotHitsP1;
        private int tutorialPrologueBeat;
        private readonly int[] stylePoints20 = new int[2];
        private readonly MoveId[] lastStyledMove20 = new MoveId[2];
        private readonly int[] repeatMoveCount20 = new int[2];
        private int styleIdleDecayTicks20;

        public SF4FrameMeter FrameMeter20 => frameMeter20;
        public SF4MasterTrialDojo MasterTrialDojo20 => masterTrialDojo20;
        public SF4DynamicStageDirector DynamicWeather20 => dynamicWeather20;
        public SF4DualStanceVisualRig20 GetVisualRig20(int idx) => visualRigs20[Mathf.Clamp(idx, 0, 1)];
        public int RiftExecutionsP1 => riftExecutionsP1;
        public int WhiffPunishesP1 => whiffPunishesP1;
        public int SweetspotHitsP1 => sweetspotHitsP1;
        public bool IsHitStopActive => hitStopTicks > 0;

        public static int ComputeStyleGrade20(int pts)
        {
            if (pts >= 1150) return 5;
            if (pts >= 780) return 4;
            if (pts >= 480) return 3;
            if (pts >= 240) return 2;
            if (pts >= 90) return 1;
            return 0;
        }

        private void AddMartialStyle20(int idx, MoveId move, int basePts, bool forceUnique = false)
        {
            if (idx < 0 || idx > 1) return;
            int prevG = ComputeStyleGrade20(stylePoints20[idx]);
            float mult = 1f;
            if (!forceUnique && move != MoveId.None)
            {
                if (move == lastStyledMove20[idx])
                {
                    repeatMoveCount20[idx]++;
                    mult = repeatMoveCount20[idx] == 1 ? 0.65f : 0.25f;
                }
                else
                {
                    lastStyledMove20[idx] = move;
                    repeatMoveCount20[idx] = 0;
                }
            }
            stylePoints20[idx] = Mathf.Clamp(stylePoints20[idx] + Mathf.RoundToInt(basePts * mult), 0, 2500);
            styleIdleDecayTicks20 = 0;
            if (ComputeStyleGrade20(stylePoints20[idx]) != prevG) hudDirty = true;
        }
        
        private struct FighterActionBuffer
        {
            public int moveX;
            public int vertical;
            public bool guardHeld;
            public bool weaponHeld;
public bool assistHeld;
            public int weaponTTL, weaponX, weaponV;
            public int heavyTTL, heavyX, heavyV;
            public int kickTTL, kickX, kickV;
            public int rangedTTL, rangedX, rangedV;
            public int shadowTTL, shadowX, shadowV;
            public int quickThrowTTL, quickThrowX, quickThrowV;
            public int ultimateTTL;
public int impactTTL; public int modernSpTTL, modernSpX, modernSpV;
            public int dashTTL, dashDir;
            public bool bindDeflect;
            private bool guardEdge, withdrawnHold;
            public bool choosingAfterCrossing;

            public void ClearOneShots()
            {
                weaponTTL = heavyTTL = kickTTL = rangedTTL = shadowTTL = quickThrowTTL = ultimateTTL = dashTTL = 0;
                dashDir = 0;
                bindDeflect = false;
                guardEdge = false;
                choosingAfterCrossing = false;
impactTTL = modernSpTTL = 0;
            }

            public void ClearAll()
            {
                moveX = 0;
                vertical = 0;
                guardHeld = false;
                weaponHeld = withdrawnHold = false;
assistHeld = false;
                ClearOneShots();
            }

            public void PushInput(FighterInputState inp, int ttl, bool trackGuard = false)
            {
                if (inp.clashDeflectPressed) { bindDeflect = true; return; }
                // A neutral press on the native pad or screen generates a
                // second packet after 145 ms. A deliberate change of plan
                // invalidates that hold, even if the timer outlives recoil.
                if (!inp.weaponHeld || inp.weaponPressed) withdrawnHold = false;
                bool withdraw = inp.guardHeld && !guardHeld;
                bool catchBlade = inp.shadowPressed || inp.ultimatePressed || inp.modernSpecialPressed;
                if (choosingAfterCrossing && inp.weaponHeld && !inp.weaponPressed &&
                    (withdraw || inp.kickPressed || catchBlade || inp.rangedPressed))
                    withdrawnHold = true;
                if (withdrawnHold) inp.weaponHeldHeavy = false;

                // One reservation through the rebound. A later edge replaces
                // it; a held button or returning the stick to neutral cannot.
                if (choosingAfterCrossing && (inp.weaponPressed || inp.kickPressed ||
                    inp.weaponHeldHeavy || inp.impactPressed || withdraw || catchBlade || inp.rangedPressed))
                {
                    weaponTTL = heavyTTL = kickTTL = impactTTL = 0;
                    shadowTTL = modernSpTTL = ultimateTTL = rangedTTL = dashTTL = dashDir = 0;
                    // Deliberate same-sample chords retain heavy > blade >
                    // kick, followed by a catch and then a directional step.
                    if (inp.weaponHeldHeavy || inp.impactPressed)
                        inp.weaponPressed = inp.kickPressed = false;
                    else if (inp.weaponPressed)
                        inp.kickPressed = false;
                    if (inp.weaponHeldHeavy || inp.impactPressed || inp.weaponPressed || inp.kickPressed)
                        inp.shadowPressed = inp.ultimatePressed = inp.modernSpecialPressed = inp.rangedPressed = false;
                    else if (catchBlade)
                        inp.rangedPressed = false;
                }
                moveX = inp.moveX;
                vertical = inp.vertical;
                // Local touch/gamepad state can change several times within
                // one 60 Hz tick. Retain one down edge independently of level.
                if (trackGuard && inp.guardHeld && !guardHeld) guardEdge = true;
                guardHeld = inp.guardHeld;
assistHeld = inp.assistHeld;
                weaponHeld = inp.weaponHeld;
                if (inp.weaponPressed) { weaponTTL = ttl; weaponX = inp.moveX; weaponV = inp.vertical; }
                if (inp.weaponHeldHeavy) { heavyTTL = ttl; heavyX = inp.moveX; heavyV = inp.vertical; }
                if (inp.kickPressed) { kickTTL = ttl; kickX = inp.moveX; kickV = inp.vertical; }
                if (inp.rangedPressed) { rangedTTL = ttl; rangedX = inp.moveX; rangedV = inp.vertical; }
                if (inp.shadowPressed) { shadowTTL = ttl; shadowX = inp.moveX; shadowV = inp.vertical; }
                if (inp.quickThrowPressed) { quickThrowTTL = Mathf.Min(ttl, 6); quickThrowX = inp.moveX; quickThrowV = inp.vertical; }
                if (inp.ultimatePressed) { ultimateTTL = ttl; }
if (inp.impactPressed) { impactTTL = ttl; }
if (inp.modernSpecialPressed) { modernSpTTL = ttl; modernSpX = inp.moveX; modernSpV = inp.vertical; }
            }

            public void TickDecay()
            {
                if (weaponTTL > 0) weaponTTL--;
                if (heavyTTL > 0) heavyTTL--;
                if (kickTTL > 0) kickTTL--;
                if (rangedTTL > 0) rangedTTL--;
                if (shadowTTL > 0) shadowTTL--;
                if (quickThrowTTL > 0) quickThrowTTL--;
if (impactTTL > 0) impactTTL--;
if (modernSpTTL > 0) modernSpTTL--;
                if (ultimateTTL > 0) ultimateTTL--;
                if (dashTTL > 0)
                {
                    dashTTL--;
                    if (dashTTL == 0) dashDir = 0;
                }
            }

            // Only a live combat step consumes a tap. Frozen frames keep
            // reading held inputs; pause, intro and rematch flush one-shots.
            public FighterInputState ConsumeLiveInput(ref int previousGuard)
            {
                var input = BuildEffectiveInput();
                if (guardEdge)
                {
                    previousGuard = 0;
                    input.guardHeld = true;
                    guardEdge = false;
                }
                return input;
            }

            public FighterInputState BuildEffectiveInput()
            {
                return new FighterInputState
                {
                    moveX = moveX,
                    vertical = vertical,
                    guardHeld = guardHeld,
                    weaponHeld = weaponHeld,
                    clashDeflectPressed = bindDeflect,
                    weaponPressed = weaponTTL > 0,
                    weaponHeldHeavy = heavyTTL > 0,
                    kickPressed = kickTTL > 0,
                    rangedPressed = rangedTTL > 0,
                    shadowPressed = shadowTTL > 0,
                    quickThrowPressed = quickThrowTTL > 0,
                    ultimatePressed = ultimateTTL > 0, assistHeld = assistHeld, impactPressed = impactTTL > 0, modernSpecialPressed = modernSpTTL > 0
                };
            }
        }

        private const int ActionBufferWindowTicks = 12; // 200ms authentic SF4 action & dash buffer!
        private readonly FighterActionBuffer[] actionBuffers = new FighterActionBuffer[2];
        private readonly int[] latestMoveX = new int[2];
        private readonly int[] prevMoveX = new int[2];
        private readonly float[] groundWalkVelX = new float[2];
        private readonly int[] lastTapDir = new int[2];
        private readonly int[] lastTapTick = new int[2];
        private readonly int[] prevBackHeld = new int[2];
        private readonly int[] prevGuardHeld = new int[2];
        private readonly int[] rollChordGrace = new int[2];
        private readonly int[] upChordGrace = new int[2];
        private readonly int[] perchBackGrace = new int[2];
        private readonly bool[] moveTriggeredPreSwingSfx = new bool[2];
        private readonly bool[] moveBlockedLast = new bool[2];
        private readonly bool[] evadeAwardedThisMove = new bool[2];
        private readonly float[] shunGokuStartSide = new float[2];

        public float GetGroundWalkVelocityX(int idx) => (idx >= 0 && idx < 2) ? groundWalkVelX[idx] : 0f;

        private void BroadcastClothShockwave(Vector3 worldOrigin, float strength)
        {
            if (fighters == null) return;
            for (int i = 0; i < fighters.Length; i++)
            {
                fighters[i]?.ApplyClothShockwave(worldOrigin, strength);
            }
        }
        private int aiUltReactRoll = -1; // -1 = undecided for the current incoming player ultimate
        // Meter pacing: rounds are ~1.5x longer (HP x1.5), so per-hit gain is scaled down to keep ultimates rare & meaningful.
        private const float EnergyGainScale = 0.65f;
        private uint combatRngState = 0x5F4A9C1Du;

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
        private int courtDeflects, courtBlocks, courtBreaks, courtCrossings;
        private int courtPrecise, courtReplyHits;
        private readonly int[] deflectStreak = new int[2];
        private readonly int[] deflectStreakIdleTicks = new int[2];
        private int p2PerilousSeq;
        private readonly SF4CourtTempo[] tempo = new SF4CourtTempo[2];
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
        private readonly SF4CourtOpponent[] courtPlan = new SF4CourtOpponent[2];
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
        private const int ShadowCancelCost = 35;
        private const int ShadowBurstCost = 60;
        private const int AsymLeadTicks = 2;
        private const int ClashStandoffDuration = 21; // 0.35s @ 60Hz
        private const int RoundTimerMaxTicks = 99 * 60;

        // ── Plan C Combat State (Asymmetric HitStop, 拼刀拉锯, 受身, Frame Advantage, Talents, Practice Dojo) ──
        private int hitStopAttackerIdx = -1;
        private int clashStandoffTicks;
        private Vector3 clashStandoffPoint;
        private readonly int[] techRollDir = new int[2];
        private int lastP1FrameAdv;
        private int frameAdvSeq;
        private int comboTrialStep = -1;
        private bool practiceReversalArmed;
        private int practiceIdleHealTicks;
        private bool rivalIntroBannerShown;

        private struct TalentModifiers
        {
            public float damageMult;
            public float maxHpMult;
            public float energyGainMult;
            public float guardDrainMult;
            public int extraParryTicks;
            public int bonusCritPct;
            public float heavyLifesteal;

            public static TalentModifiers FromPacked(int packed)
            {
                var m = new TalentModifiers
                {
                    damageMult = 1f,
                    maxHpMult = 1f,
                    energyGainMult = 1f,
                    guardDrainMult = 1f,
                    extraParryTicks = 0,
                    bonusCritPct = 0,
                    heavyLifesteal = 0f
                };
                if (packed == 0) return m;
                int t0 = MatchLaunchConfig.TalentBranch(packed, 0);
                int t1 = MatchLaunchConfig.TalentBranch(packed, 1);
                int t2 = MatchLaunchConfig.TalentBranch(packed, 2);
                if (t0 == 1) m.damageMult = 1.10f;
                else if (t0 == 2) m.maxHpMult = 1.12f;
                if (t1 == 1) m.energyGainMult = 1.25f;
                else if (t1 == 2) { m.guardDrainMult = 0.75f; m.extraParryTicks = 2; }
                if (t2 == 1) m.bonusCritPct = 8;
                else if (t2 == 2) m.heavyLifesteal = 0.08f;
                return m;
            }
        }
        private readonly TalentModifiers[] talents = new TalentModifiers[2];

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
#if UNITY_EDITOR
        public void PushHostSampleForTest(FighterInputState sample) => HandleHostInput(sample);
        public int DeflectsForTest => courtDeflects;
        public (Vector3 heel, Vector3 tip, Vector3 otherBase, Vector3 otherTip) DeflectAxesForTest { get; private set; }
        public int BlocksForTest => courtBlocks;
        // The HUD counters belong to P1. These serials also see the guest,
        // so a guest block cannot pass a test as a harmless whiff.
        public int BothBlockSerialForTest { get; private set; }
        public int BothDeflectSerialForTest { get; private set; }
        public int BreaksForTest => courtBreaks;
        public int CrossingsForTest => courtCrossings;
        public SF4BladeClashDirector ClashForTest => bladeClash20;
#endif
        public int HitStopTicks => hitStopTicks;
        public int HitStopAttackerIdx => hitStopAttackerIdx;
        public int ClashStandoffTicks => clashStandoffTicks;
        public int LastP1FrameAdv => lastP1FrameAdv;
        public int FrameAdvSeq => frameAdvSeq;
        public int ComboTrialStep => comboTrialStep;
        public string ActiveEventBanner => eventBanner;

        /// <summary>Plan C Asymmetric Hit-Stop: attacker thaws 2 ticks ahead of defender for kinetic follow-through dominance.</summary>
        public bool IsFighterHitStopFrozen(int idx)
        {
            if (hitFeel != null && hitFeel.IsTimeFrozen) return true;
            if (hitStopTicks <= 0) return false;
            if (idx == hitStopAttackerIdx && hitStopTicks <= AsymLeadTicks && CanAttackerLead(idx)) return false;
            return true;
        }

        private bool CanAttackerLead(int idx)
        {
            if (fighters == null || idx < 0 || idx > 1 || fighters[idx] == null) return false;
            if (AnyChoreographyActive || clashStandoffTicks > 0 || koSequenceActive || matchOver) return false;
            var f = fighters[idx];
            return f.CurrentMove != MoveId.None && f.StunTicks == 0 && f.KnockdownTicks == 0 && f.Health > 0;
        }

        private void StepHitStopTick(FighterInputState p1Input, FighterInputState p2Input)
        {
            if (hitStopTicks <= AsymLeadTicks && CanAttackerLead(hitStopAttackerIdx))
            {
                int atk = hitStopAttackerIdx;
                FighterInputState src = atk == 0 ? p1Input : p2Input;
                // Keep movement/guard only so the attacker glides cleanly out of follow-through without misfiring buffered attacks
                var leadIn = new FighterInputState { moveX = src.moveX, guardHeld = src.guardHeld };
                fighters[atk].CapturePrevSimPosition();
                StepFighter(atk, leadIn);
                fighters[atk].CommitSimPosition();
            }
            hitStopTicks--;
            if (hitStopTicks <= 0)
            {
                hitStopTicks = 0;
                hitStopAttackerIdx = -1;
            }
        }

        public int HudEmitCount { get; private set; }
        public SF4NativeBridge.HudSnapshotPacket LastHudSnapshot { get; private set; }
        public int GetComboCount(int side) => comboCount[Mathf.Clamp(side, 0, 1)];
        public void SetAiDifficultyForTest(int difficulty) => config.aiDifficulty = Mathf.Clamp(difficulty, 0, 2);
        public void SetLaunchConfigForTest(MatchLaunchConfig cfg)
        {
            config = cfg;
            ApplyMatchConfigScaling();
        }
        private bool practiceAutoShadow;
        private int totalHitsP1;
        private int totalDamageP1;
        private int comboTrialShadowBurstDmg;
        private int tutorialSwingCooldownTicks;
        private bool phoenixAshUsedThisMatch;
        private int vampiricGuardCdTicks;

        // GOTY Sprints 1-3: Opening Standoff Duel ("对峙一闪") & Move-Transforming Relic Phantom Slash (0-GC)
        private bool standoffActive;
        private int standoffPhase; // 0=off, 1=awaitHold/feinting, 2=trueLungeFlash, 3=resolvedWin, 4=resolvedFail
        private int standoffTick;
        private int standoffFeintCount;
        private int standoffTargetFeints;
        private int standoffNextActionTick;
        private int standoffFlashRemainingTicks;
        private bool standoffPlayerWasHolding;
        private int standoffGraceTicks;
        public bool IsStandoffActive => standoffActive;
        public int StandoffPhase => standoffPhase;
        public int StandoffOutcome { get; private set; } // 0=none, 1=win, -1=fail
        public int RelicSpecialTriggersP1 { get; private set; }
        public int LastWeaponHapticStyle { get; private set; }

        private struct PendingPhantomSlash
        {
            public bool active;
            public int ownerIdx;
            public int ticksLeft;
            public Vector3 pos;
            public float facing;
        }
        private PendingPhantomSlash pendingPhantomSlash;

        private bool IsTrainingSandbox => config.practiceMode || config.tutorialMode;

        private const int RelicThunderParry   = 1 << 0;
        private const int RelicCrimsonEdge    = 1 << 1;
        private const int RelicBloodMoon      = 1 << 2;
        private const int RelicShadowSurge    = 1 << 3;
        private const int RelicIronWill       = 1 << 4;
        private const int RelicWindStep       = 1 << 5;
        private const int RelicExecutionBlade = 1 << 6;
        private const int RelicSteelBastion   = 1 << 7;
        private const int RelicLightningCombo = 1 << 8;
        private const int RelicVampiricGuard  = 1 << 9;
        private const int RelicTitanImpact    = 1 << 10;
        private const int RelicPhoenixAsh     = 1 << 11;

        // ABD Pillar A: 4 Build School Resonance Synergies (2+ relics in the same school unlock live combat awakening!)
        private const int SynergyThunder = 1 << 0; // thunderParry | lightningCombo | executionBlade
        private const int SynergyFlame   = 1 << 1; // crimsonEdge | titanImpact | steelBastion
        private const int SynergyBlood   = 1 << 2; // bloodMoon | vampiricGuard | phoenixAsh
        private const int SynergyShadow  = 1 << 3; // shadowSurge | windStep | ironWill

        private readonly SF4NeuralGhostAI p1SwordSoulGhost = new SF4NeuralGhostAI();
        private bool p1AutoPilotActive;

        private bool HasPlayerRelic(int flag) => (config.playerRelicMask & flag) != 0;

        private static int CountBits(int m)
        {
            int c = 0;
            while (m != 0) { m &= (m - 1); c++; }
            return c;
        }

        private int ComputePlayerSynergyMask()
        {
            int mask = config.playerRelicMask;
            if (mask == 0) return 0;
            int syn = 0;
            if (CountBits(mask & (RelicThunderParry | RelicLightningCombo | RelicExecutionBlade)) >= 2) syn |= SynergyThunder;
            if (CountBits(mask & (RelicCrimsonEdge | RelicTitanImpact | RelicSteelBastion)) >= 2) syn |= SynergyFlame;
            if (CountBits(mask & (RelicBloodMoon | RelicVampiricGuard | RelicPhoenixAsh)) >= 2) syn |= SynergyBlood;
            if (CountBits(mask & (RelicShadowSurge | RelicWindStep | RelicIronWill)) >= 2) syn |= SynergyShadow;
            return syn;
        }

        private bool HasPlayerSynergy(int synFlag) => (ComputePlayerSynergyMask() & synFlag) != 0;

        public void SetP1AutoPilot(bool enabled)
        {
            if (config.courtTrial && enabled) return;
            if (p1AutoPilotActive == enabled) return;
            p1AutoPilotActive = enabled;
            hudDirty = true;
            if (!enabled)
            {
                // Seamless "掌门亲临 · 接管战局！" live takeover flash & chime!
                hitFeel?.TriggerStarkFrame(fighters[0] != null ? fighters[0].Facing : 1f, 0.34f);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.92f, 0f, 1.15f);
                SF4NativeBridge.Instance?.EmitHaptic(3, 0.95f);
                ShowCallout("掌门亲临 · 接管战局！", 1.15f);
            }
            else
            {
                ShowCallout("剑魂代战 · 异步踢馆", 0.95f);
            }
        }

        public void ApplyPracticeOptions(
            int dummyMode,
            bool fillShadow,
            bool autoShadow,
            int comboTrialId,
            bool resetPositions = false,
            bool toggleBeastForm = false)
        {
            if (!IsTrainingSandbox) return;
            config.practiceDummyMode = Mathf.Clamp(dummyMode, 0, 3);
            practiceAutoShadow = autoShadow;
            if (config.practiceMode && !config.tutorialMode && config.enable20ClashBind)
            {
                // A drawer reset, dummy switch or an old trial hotkey must never
                // re-enable legacy move tables in the middle of a drill.
                comboTrialId = 0;
                if (!config.courtRules || resetPositions)
                {
                    config.courtRules = true;
                    resetPositions = true;
                    ResetCrossing();
                    tutorialSwingCooldownTicks = 40;
                    hudDirty = true;
                }
            }
            if (comboTrialId >= 0 && comboTrialId != config.comboTrialId)
            {
                config.comboTrialId = comboTrialId;
                comboTrialStep = comboTrialId > 0 ? 0 : -1;
                comboTrialShadowBurstDmg = 0;
            }
            if (resetPositions && fighters != null && fighters.Length >= 2 && fighters[0] != null && fighters[1] != null)
            {
                ResetRoundPositions(resetForms: CourtActive);
                comboCount[0] = 0; comboCount[1] = 0;
                comboDamage[0] = 0; comboDamage[1] = 0;
                totalHitsP1 = 0;
                totalDamageP1 = 0;
                comboTrialShadowBurstDmg = 0;
                if (config.comboTrialId > 0 && comboTrialStep < 3) comboTrialStep = 0;
                ShowCallout("已重置站位", 0.75f);
            }
            if (fillShadow && fighters != null && fighters.Length > 0 && fighters[0] != null)
            {
                fighters[0].Energy = 100;
                fighters[0].RangedCooldownTicks = 0;
                fighters[0].ShadowBurstUsed = false;
            }
            if (!CourtActive && toggleBeastForm && fighters != null && fighters.Length > 0 && fighters[0] != null
                && fighters[0].Hero == HeroId.LiuQuanwei)
            {
                var p1 = fighters[0];
                if (p1.IsBeastForm)
                {
                    p1.ResetToBaseForm();
                    ShowCallout("切回人形态", 0.75f);
                }
                else
                {
                    p1.Energy = 100;
                    p1.TransformToBeastForm();
                    Color beastHdr = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei) * 1.6f;
                    vfxPool?.SpawnShadowSmokePlume(p1.transform.position + Vector3.up * 1.10f, beastHdr, smokeCount: 8, emberCount: 12);
                    vfxPool?.SpawnStateRing(p1.transform.position + Vector3.up * 1.05f, beastHdr, 0.35f, 2.2f, 0.32f);
                    SF4NativeBridge.Instance?.EmitSound("emperorTransform", 0.92f, -0.15f);
                    ShowCallout("暗影兽形态！", 0.85f);
                }
            }
            hudDirty = true;
        }

        private void ApplyPracticeOptionsFromBridge(int dummyMode, bool fillShadow, bool autoShadow, int comboTrialId, bool resetPositions, bool toggleBeastForm)
        {
            ApplyPracticeOptions(dummyMode, fillShadow, autoShadow, comboTrialId, resetPositions, toggleBeastForm);
        }

        public FighterInputState SampleAiInputForTest() => EvaluateTacticalAIInput();

        private void ApplyMatchConfigScaling()
        {
            talents[0] = TalentModifiers.FromPacked(config.p1TalentPacked);
            talents[1] = TalentModifiers.FromPacked(config.p2TalentPacked);
            comboTrialStep = config.comboTrialId > 0 ? 0 : -1;
            phoenixAshUsedThisMatch = false;
            vampiricGuardCdTicks = 0;
            if (fighters == null || fighters.Length < 2) return;
            if (fighters[0] != null)
            {
                int p1Max = Mathf.RoundToInt(fighters[0].BaseMaxHealth * talents[0].maxHpMult)
                    + (HasPlayerRelic(RelicSteelBastion) ? 450 : 0);
                fighters[0].SetMaxHealthForMatch(p1Max);
                if (config.riftFloor > 0 && config.EffectivePlayerStartHpBps < 10000)
                {
                    fighters[0].Health = Mathf.Max(1, Mathf.RoundToInt(p1Max * (config.EffectivePlayerStartHpBps / 10000f)));
                }
            }
            if (fighters[1] != null)
            {
                float hpScale = talents[1].maxHpMult * (config.EffectiveEnemyHealthBps / 10000f);
                int p2Max = Mathf.RoundToInt(fighters[1].BaseMaxHealth * hpScale);
                fighters[1].SetMaxHealthForMatch(p2Max);
            }
        }

        private void UpdateFighterLookTargets()
        {
            if (fighters == null || fighters.Length < 2 || fighters[0] == null || fighters[1] == null) return;
            for (int i = 0; i < 2; i++)
            {
                var opp = fighters[1 - i];
                Vector3 headPt = opp.HeadTransform != null
                    ? opp.HeadTransform.position
                    : (opp.transform.position + Vector3.up * 1.56f);
                fighters[i].LookTarget = headPt;
                fighters[i].HasLookTarget = true;
                var self = fighters[i];
                bool free = CourtActive && !AnyChoreographyActive && !koSequenceActive && !matchOver &&
                    self.CanGiveGround && opp.CanGiveGround;
                self.SetDisplayRoom(free ? opp.transform.position.x - self.transform.position.x : 0f);
                self.PrepareBladeMeeting(opp, free, hitStopTicks > 0 && hitStopAttackerIdx == -1);
            }
        }

        private static string GetRivalIntroBanner(HeroId a, HeroId b)
        {
            if (a == b) return "镜花水月 · 宿敌争锋！";
            HeroId lo = a < b ? a : b;
            HeroId hi = a < b ? b : a;
            if (lo == HeroId.WuYong && hi == HeroId.XuXiao) return "幕府寒刃 · 决战军团铁骑！";
            if (lo == HeroId.WuYong && hi == HeroId.SunDeng) return "以剑破棍 · 宿命对决！";
            if (lo == HeroId.WuYong && hi == HeroId.LiuQuanwei) return "影鬼相逢 · 唯有死战！";
            if (lo == HeroId.XuXiao && hi == HeroId.SunDeng) return "铁骑圣焰 · 齐天金箍！";
            if (lo == HeroId.XuXiao && hi == HeroId.LiuQuanwei) return "钢铁意志 · 镇压虚空影兽！";
            return "大圣神通 · 荡尽暗影！";
        }

        private static int HeroStackMeter(SF4FighterController self, SF4FighterController opp)
        {
            if (self == null) return 0;
            return self.Hero switch
            {
                HeroId.WuYong => opp != null ? opp.OniMarkStacks : 0,
                HeroId.XuXiao => self.WarSpiritStacks,
                HeroId.SunDeng => self.MonkeyComboHits,
                _ => self.SoulRendStacks
            };
        }

        public void ResetBeforeReload()
        {
            SetPaused(false);
            if (prewarmFramesRemaining > 0)
            {
                Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
                propsDirector?.SetPrewarmAllProps(false, cam);
                vfxPool?.SetPrewarmVfxVisible(false, cam);
                vfxPool?.SetPrewarmAfterimages(false, null, null, null);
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
            hitStopAttackerIdx = -1;
            clashStandoffTicks = 0;
            ResetCrossing();
            lastP1FrameAdv = 0;
            frameAdvSeq = 0;
            comboTrialStep = -1;
            practiceReversalArmed = false;
            practiceIdleHealTicks = 0;
            rivalIntroBannerShown = false;
            fixedAccum = 0f;
            hasLastHudPacket = false;
            SF4NativeBridge.Instance?.ClearScheduled();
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
            stances20Initialized = false; visualRigs20[0].Dispose(); visualRigs20[1].Dispose();
            fighters = new[] { p1, p2 };
            hitFeel = director;
            hitFeel?.SetFighterFraming(p1, p2);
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
            courtDeflects = courtBlocks = courtBreaks = courtCrossings = courtPrecise = courtReplyHits = 0;
            deflectStreak[0] = deflectStreak[1] = 0;
            deflectStreakIdleTicks[0] = deflectStreakIdleTicks[1] = 0;
            p2PerilousSeq = 0;
            totalHitsP1 = 0;
            totalDamageP1 = 0;
            riftExecutionsP1 = 0;
            whiffPunishesP1 = 0;
            sweetspotHitsP1 = 0;
            tutorialPrologueBeat = 0;
            comboTrialShadowBurstDmg = 0;
            tutorialSwingCooldownTicks = 55;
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
                upChordGrace[i] = 0;
                perchBackGrace[i] = 0;
                moveTriggeredPreSwingSfx[i] = false;
                moveBlockedLast[i] = false;
                evadeAwardedThisMove[i] = false;
            }
            matchOver = false;
            SetPaused(false);
            winnerIndex = -1;
            hitStopTicks = 0;
            hitStopAttackerIdx = -1;
            clashStandoffTicks = 0;
            ResetCrossing();
            lastP1FrameAdv = 0;
            frameAdvSeq = 0;
            practiceReversalArmed = false;
            practiceIdleHealTicks = 0;
            rivalIntroBannerShown = false;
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
            SF4NativeBridge.Instance?.ClearScheduled();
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

            ApplyMatchConfigScaling();
            p1?.SetForgeLoadout(cfg.forgeSteelIdx, cfg.forgeTrailIdx);
            frameMeter20.Enabled = IsTrainingSandbox;
            frameMeter20.Reset();
            if (cfg.masterTrialStage >= 1 && cfg.masterTrialStage <= SF4MasterTrialDojo.Stages.Length)
            {
                masterTrialDojo20.StartStage(cfg.masterTrialStage);
                ConfigureDummyForMasterTrial(cfg.masterTrialStage);
            }
            else
            {
                masterTrialDojo20.StopTrial();
            }
            ResetRoundPositions(resetForms: true);
            for (int i = 0; i < 2; i++)
            {
                if (fighters[i] != null)
                {
                    var ri = fighters[i].GetComponent<SF4RenderInterpolator>();
                    if (ri == null) ri = fighters[i].gameObject.AddComponent<SF4RenderInterpolator>();
                    fighters[i].BindRenderInterpolator(ri);
                    renderInterps[i] = ri;
                }
            }
            propsDirector?.ResetIntroSequence(fighters);
            if (IsTrainingSandbox)
            {
                FinishHeroEntrances();
                hitFeel.SkipIntro();
            }
            else
            {
                hitFeel.StartRoundIntro(1);
            }
            // Position prewarm targets AFTER StartRoundIntro so they sit directly in front of the live Frame-0 camera!
            if (prewarmFramesRemaining > 0)
            {
                Camera prewarmCam = hitFeel != null ? hitFeel.MainCamera : null;
                propsDirector?.SetPrewarmAllProps(true, prewarmCam);
                vfxPool?.SetPrewarmVfxVisible(true, prewarmCam);
                vfxPool?.SetPrewarmAfterimages(true, fighters[0]?.PrimaryBodySkinnedMesh, fighters[1]?.PrimaryBodySkinnedMesh, prewarmCam);
                stageAtmosphere?.SetPrewarmShadowLight(true);
                fighters[0]?.SetBeastPrewarmVisible(true, prewarmCam);
                fighters[1]?.SetBeastPrewarmVisible(true, prewarmCam);
            }

            p1AutoPilotActive = cfg.p1AutoPilot && !cfg.courtTrial;
            p1SwordSoulGhost.LoadGhostCode(cfg.p1GhostProfilePacked > 0 ? cfg.p1GhostProfilePacked : 0x1A96A59E);

            if (!bridgeSubscribed && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnHostInputUpdated += HandleHostInput;
SF4NativeBridge.Instance.OnGuestInputUpdated += HandleGuestInput;
SF4NativeBridge.Instance.OnControlModeChanged += HandleControlModeChanged;
SF4NativeBridge.Instance.OnAuthoritativeSyncAnchor += HandleAuthoritativeSyncAnchor;
                SF4NativeBridge.Instance.OnPauseToggled += HandlePauseToggle;
                SF4NativeBridge.Instance.OnPauseStateSet += SetPaused;
                SF4NativeBridge.Instance.OnRematchRequested += HandleRematch;
                SF4NativeBridge.Instance.OnPracticeOptionsUpdated += ApplyPracticeOptionsFromBridge;
                SF4NativeBridge.Instance.OnP1AutoPilotChanged += SetP1AutoPilot;
                bridgeSubscribed = true;
            }
        }

        private void OnDestroy()
        {
            IsGloballyPaused = false;
            visualRigs20[0].Dispose(); visualRigs20[1].Dispose();
            if (bridgeSubscribed && SF4NativeBridge.Instance != null)
            {
                SF4NativeBridge.Instance.OnHostInputUpdated -= HandleHostInput;
SF4NativeBridge.Instance.OnGuestInputUpdated -= HandleGuestInput;
SF4NativeBridge.Instance.OnControlModeChanged -= HandleControlModeChanged;
SF4NativeBridge.Instance.OnAuthoritativeSyncAnchor -= HandleAuthoritativeSyncAnchor;
                SF4NativeBridge.Instance.OnPauseToggled -= HandlePauseToggle;
                SF4NativeBridge.Instance.OnPauseStateSet -= SetPaused;
                SF4NativeBridge.Instance.OnRematchRequested -= HandleRematch;
                SF4NativeBridge.Instance.OnPracticeOptionsUpdated -= ApplyPracticeOptionsFromBridge;
                SF4NativeBridge.Instance.OnP1AutoPilotChanged -= SetP1AutoPilot;
                bridgeSubscribed = false;
            }
        }

        private void ClearAllChoreographyStates()
        {
            impaleChoreo = default;
            throwChoreo = default;
            chainChoreo = default;
            clashStandoffTicks = 0;
            if (fighters != null)
            {
                for (int i = 0; i < fighters.Length; i++)
                {
                    if (fighters[i] != null)
                    {
                        fighters[i].ClearGrappleVictimPose();
                        fighters[i].ClearAttackerChoreoPose();
                    }
                }
            }
        }

        private bool AnyChoreographyActive => impaleChoreo.active || throwChoreo.active || chainChoreo.active;

        private void HandleHostInput(FighterInputState inp)
        {
            if (inp.clashDeflectPressed)
            {
                if (bladeClash20.IsClashBindActive) actionBuffers[0].PushInput(inp, 1);
                return;
            }
            // Ignore accidental buffered presses during PSO prewarm or the first 0.35s of Round intro!
            bool ignoreOneShots = prewarmFramesRemaining > 0
                || (hitFeel != null && hitFeel.IsIntroActive && hitFeel.IntroElapsed < 0.35f);
            if (ignoreOneShots)
            {
                actionBuffers[0].moveX = inp.moveX;
                actionBuffers[0].vertical = inp.vertical;
                actionBuffers[0].guardHeld = inp.guardHeld;
                actionBuffers[0].weaponHeld = inp.weaponHeld;
                actionBuffers[0].ClearOneShots();
                return;
            }
            // ABD Pillar D: Any active combat input during AI Sword-Soul Auto-Invasion seamlessly triggers Live Takeover!
            if (p1AutoPilotActive
                && (inp.weaponPressed || inp.weaponHeldHeavy || inp.kickPressed || inp.shadowPressed
                    || inp.ultimatePressed || inp.rangedPressed || inp.impactPressed || inp.modernSpecialPressed
                    || inp.quickThrowPressed || inp.guardHeld || inp.moveX != 0 || inp.vertical != 0))
            {
                SetP1AutoPilot(false);
            }
            bool localCourt = CourtActive && config.p2ControlMode == 0 && !paused && !matchOver &&
                !koSequenceActive && !AnyChoreographyActive && (hitFeel == null || !hitFeel.IsIntroActive);
            actionBuffers[0].PushInput(inp, ActionBufferWindowTicks, trackGuard: localCourt);
        }

private void HandleGuestInput(FighterInputState inp)
{
bool ignoreOneShots = prewarmFramesRemaining > 0
|| (hitFeel != null && hitFeel.IsIntroActive && hitFeel.IntroElapsed < 0.35f);
if (ignoreOneShots)
{
actionBuffers[1].moveX = inp.moveX;
actionBuffers[1].vertical = inp.vertical;
actionBuffers[1].guardHeld = inp.guardHeld;
actionBuffers[1].weaponHeld = inp.weaponHeld;
actionBuffers[1].assistHeld = inp.assistHeld;
actionBuffers[1].ClearOneShots();
return;
}
actionBuffers[1].PushInput(inp, ActionBufferWindowTicks);
}

        public bool TryTriggerReplayTakeover(int rewindTicks)
        {
            if (fighters == null || !replayTakeover20.TryBegin10sTakeover(rewindTicks, out var snap))
            {
                return false;
            }
            matchOver = false;
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            winnerIndex = -1;
            standoffActive = false;
            standoffPhase = 0;
            hitFeel?.SetStandoffCameraActive(false, 0f);
            hitFeel?.ClearKoFinish(smoothExit: false);
            fighters[0].SnapSimPosition(new Vector3(snap.p1.posX, snap.p1.posY, 0f));
            fighters[1].SnapSimPosition(new Vector3(snap.p2.posX, snap.p2.posY, 0f));
            fighters[0].Health = Mathf.Clamp(snap.p1.hp, 1, fighters[0].MaxHealth);
            fighters[1].Health = Mathf.Clamp(snap.p2.hp, 1, fighters[1].MaxHealth);
            fighters[0].GuardMeter = Mathf.Clamp(snap.p1.posture, 0, 1000);
            fighters[1].GuardMeter = Mathf.Clamp(snap.p2.posture, 0, 1000);
            fighters[0].StunTicks = 0;
            fighters[0].DizzyTicks = 0;
            fighters[0].KnockdownTicks = 0;
            fighters[0].CurrentMove = MoveId.None;
            fighters[1].StunTicks = 0;
            fighters[1].DizzyTicks = 0;
            fighters[1].KnockdownTicks = 0;
            fighters[1].CurrentMove = MoveId.None;
            SetPaused(false);
            string label = rewindTicks <= 200 ? "3秒回放接管 · 亲手破局！" : "接管战局 · 10秒复盘！";
            ShowCallout(label, 1.15f);
            SF4NativeBridge.Instance?.EmitHaptic(5, 0.95f);
            hudDirty = true;
            return true;
        }

        public void BeginStandoffDuel(int targetFeints = -1)
        {
            if (CourtActive || fighters == null || fighters.Length < 2) return;
            standoffActive = true;
            standoffPhase = 1;
            standoffTick = 0;
            standoffFeintCount = 0;
            standoffTargetFeints = targetFeints >= 0 ? Mathf.Clamp(targetFeints, 0, 2) : ((tickCount % 2 == 0) ? 1 : 2);
            standoffNextActionTick = 42; // 0.70s breathing beat before first feint/lunge
            standoffFlashRemainingTicks = 0;
            standoffPlayerWasHolding = false;
            standoffGraceTicks = 150; // 2.5s auto-proceed if player never holds
            StandoffOutcome = 0;
            fighters[0].SnapSimPosition(new Vector3(-1.42f, 0f, 0f));
            fighters[1].SnapSimPosition(new Vector3(1.42f, 0f, 0f));
            fighters[0].CurrentMove = MoveId.None;
            fighters[1].CurrentMove = MoveId.None;
            hitFeel?.SetStandoffCameraActive(true, 0.25f);
            ShowCallout("对峙一闪 · 长按蓄刃待敌真斩！", 1.80f);
            SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.65f, 0f, 0.85f);
            hudDirty = true;
        }

private void HandleControlModeChanged(string payload)
{
            if (payload == "TAKEOVER_3S")
            {
                TryTriggerReplayTakeover(180);
                return;
            }
            if (payload == "TAKEOVER_10S")
            {
                TryTriggerReplayTakeover(120);
                return;
            }
            if (payload == "START_STANDOFF")
            {
                if (CourtActive) return;
                hitFeel?.SkipIntro();
                BeginStandoffDuel();
                return;
            }
            if ((CourtActive || bladeClash20.IsClashBindActive) && (payload == "STANCE_MORPH_P1" || payload == "STANCE_MORPH_P2")) return;
            if (payload == "STANCE_MORPH_P1")
            {
                if (fighters != null)
                {
                    int gm = fighters[0].GuardMeter;
                    if (dualStance20.TryTriggerStanceMorph(0, ref gm, fighters[0].transform.position.x, (int)fighters[0].Facing, out string morphMsg))
                    {
                        fighters[0].GuardMeter = gm;
                        if (fighters[0].CurrentMove != MoveId.None && fighters[0].MoveConnected) fighters[0].CurrentMove = MoveId.None;
                        AddMartialStyle20(0, MoveId.None, 210, true);
                        ShowCallout(morphMsg, 0.85f);
                        SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.75f, 0f, 1.28f);
                        hudDirty = true;
                    }
                }
                return;
            }
            if (payload == "STANCE_MORPH_P2") { if (fighters != null && fighters.Length > 1) { int gm = fighters[1].GuardMeter; if (dualStance20.TryTriggerStanceMorph(1, ref gm, fighters[1].transform.position.x, (int)fighters[1].Facing, out string morphMsg)) { fighters[1].GuardMeter = gm; if (fighters[1].CurrentMove != MoveId.None && fighters[1].MoveConnected) fighters[1].CurrentMove = MoveId.None; AddMartialStyle20(1, MoveId.None, 210, true); ShowCallout(morphMsg, 0.85f); SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.75f, 0f, 1.28f); hudDirty = true; } } return; }
            if (payload != null && payload.StartsWith("TRIAL_STAGE:"))
            {
                if (int.TryParse(payload.Substring(12).Trim(), out int stageNum))
                {
                    config.masterTrialStage = Mathf.Clamp(stageNum, 0, SF4MasterTrialDojo.Stages.Length);
                    if (config.masterTrialStage > 0)
                    {
                        masterTrialDojo20.StartStage(config.masterTrialStage);
                        ConfigureDummyForMasterTrial(config.masterTrialStage);
                        ResetRoundPositions(resetForms: false);
                        ShowCallout(masterTrialDojo20.ActiveStage.titleZh, 1.15f);
                    }
                    else
                    {
                        masterTrialDojo20.StopTrial();
                    }
                    hudDirty = true;
                }
                return;
            }
            if (payload != null && payload.StartsWith("FORGE:"))
            {
                string[] fp = payload.Substring(6).Split(',');
                if (fp.Length >= 2 && int.TryParse(fp[0].Trim(), out int stIdx) && int.TryParse(fp[1].Trim(), out int trIdx))
                {
                    config.forgeSteelIdx = Mathf.Clamp(stIdx, 0, 3);
                    config.forgeTrailIdx = Mathf.Clamp(trIdx, 0, 3);
                    if (fighters != null && fighters.Length > 0)
                        fighters[0]?.SetForgeLoadout(config.forgeSteelIdx, config.forgeTrailIdx);
                }
                return;
            }
            if (payload != null && payload.StartsWith("TUTORIAL_BEAT:"))
            {
                if (int.TryParse(payload.Substring(14).Trim(), out int beat))
                {
                    tutorialPrologueBeat = Mathf.Clamp(beat, 0, 3);
                    if (tutorialPrologueBeat == 1)
                    {
                        config.practiceDummyMode = 2;
                        tutorialSwingCooldownTicks = 24;
                    }
                    else if (tutorialPrologueBeat == 2 && fighters != null && fighters.Length > 1)
                    {
                        config.practiceDummyMode = 1;
                        fighters[1].GuardMeter = 120;
                    }
                    else if (tutorialPrologueBeat == 3 && fighters != null && fighters.Length > 0)
                    {
                        config.practiceDummyMode = 0;
                        fighters[0].Energy = 100;
                    }
                    else
                    {
                        config.practiceDummyMode = 0;
                    }
                    hudDirty = true;
                }
                return;
            }
            if (payload != null && payload.StartsWith("GHOST:"))
            {
                if (int.TryParse(payload.Substring(6).Trim(), out int gCode))
                {
                    config.ghostAiEnabled = true;
                    config.ghostProfilePacked = gCode;
                    neuralGhost20.LoadGhostCode(gCode);
                }
                return;
            }
            string[] parts = payload.Split(',');
if (parts.Length >= 1) config.p1ModernControls = parts[0].Trim() == "1";
if (parts.Length >= 2) config.p2ModernControls = parts[1].Trim() == "1";
if (parts.Length >= 3 && int.TryParse(parts[2].Trim(), out int mode)) config.p2ControlMode = Mathf.Clamp(mode, 0, 2);
hudDirty = true;
}

        private void ConfigureDummyForMasterTrial(int stageNum)
        {
            switch (stageNum)
            {
                case 1:
                case 11:
                    config.practiceDummyMode = 2; // Telegraphed strikes for Parry / Burnout Parry
                    tutorialSwingCooldownTicks = 32;
                    break;
                case 5:
                case 10:
                    config.practiceDummyMode = 1; // Auto-guard for Wall-Splat / War Spirit Break
                    break;
                default:
                    config.practiceDummyMode = 0;
                    break;
            }
            if (fighters != null && fighters.Length >= 2)
            {
                fighters[0].Health = fighters[0].MaxHealth;
                fighters[1].Health = fighters[1].MaxHealth;
                fighters[0].GuardMeter = stageNum == 11 ? 0 : 1000;
                fighters[1].GuardMeter = 1000;
                if (stageNum == 11) TriggerBurnoutState(0, fighters[0]);
                if (stageNum == 8) venomGreyHp[0] = 280;
                if (stageNum == 10) fighters[0].WarSpiritStacks = 3;
                if (stageNum == 9) wuTianluMarks[0] = 2;
            }
        }

        private void ReportMasterTrialEvent(MasterTrialEventType evt)
        {
            if (!masterTrialDojo20.IsActive) return;
            bool clearedNow = masterTrialDojo20.ReportEvent(evt);
            hudDirty = true;
            if (clearedNow)
            {
                var st = masterTrialDojo20.ActiveStage;
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 1.0f, 0f, 1.18f);
                SF4NativeBridge.Instance?.EmitHaptic(3, 1.0f);
                ShowCallout($"试炼通关 · {st.titleZh}！", 1.35f);
            }
        }

private void HandleAuthoritativeSyncAnchor(string payload)
{
if (config.p2ControlMode != 2 || config.localPlayerSeat != 1 || fighters[0] == null || fighters[1] == null) return;
string[] p = payload.Split(',');
if (p.Length < 11) return;
var inv = System.Globalization.CultureInfo.InvariantCulture;
if (float.TryParse(p[0], System.Globalization.NumberStyles.Float, inv, out float x0))
{
Vector3 pos0 = fighters[0].transform.position;
if (Mathf.Abs(pos0.x - x0) > 0.14f) { pos0.x = Mathf.Lerp(pos0.x, x0, 0.5f); fighters[0].transform.position = pos0; }
}
if (int.TryParse(p[1], out int hp0) && hp0 > 0) fighters[0].Health = Mathf.Clamp(hp0, 0, fighters[0].MaxHealth);
if (int.TryParse(p[2], out int en0)) fighters[0].Energy = Mathf.Clamp(en0, 0, 100);
if (int.TryParse(p[3], out int gd0)) fighters[0].GuardMeter = Mathf.Clamp(gd0, 0, 1000);
if (float.TryParse(p[4], System.Globalization.NumberStyles.Float, inv, out float x1))
{
Vector3 pos1 = fighters[1].transform.position;
if (Mathf.Abs(pos1.x - x1) > 0.14f) { pos1.x = Mathf.Lerp(pos1.x, x1, 0.5f); fighters[1].transform.position = pos1; }
}
if (int.TryParse(p[5], out int hp1) && hp1 > 0) fighters[1].Health = Mathf.Clamp(hp1, 0, fighters[1].MaxHealth);
if (int.TryParse(p[6], out int en1)) fighters[1].Energy = Mathf.Clamp(en1, 0, 100);
if (int.TryParse(p[7], out int gd1)) fighters[1].GuardMeter = Mathf.Clamp(gd1, 0, 1000);
hudDirty = true;
}

private bool IsModernControls(int idx) => idx == 0 ? config.p1ModernControls : config.p2ModernControls;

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
                vfxPool?.SetPrewarmAfterimages(false, null, null, null);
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
            courtDeflects = courtBlocks = courtBreaks = courtCrossings = courtPrecise = courtReplyHits = 0;
            deflectStreak[0] = deflectStreak[1] = 0;
            deflectStreakIdleTicks[0] = deflectStreakIdleTicks[1] = 0;
            p2PerilousSeq = 0;
            totalHitsP1 = 0;
            totalDamageP1 = 0;
            comboTrialShadowBurstDmg = 0;
            tutorialSwingCooldownTicks = 55;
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
                upChordGrace[i] = 0;
                perchBackGrace[i] = 0;
                moveTriggeredPreSwingSfx[i] = false;
                moveBlockedLast[i] = false;
                evadeAwardedThisMove[i] = false;
            }
            matchOver = false; winnerIndex = -1;
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koWinnerIndex = -1;
            koIsDoubleKo = false;
            koIsTimeout = false;
            hitStopTicks = 0;
            hitStopAttackerIdx = -1;
            clashStandoffTicks = 0;
            ResetCrossing();
            lastP1FrameAdv = 0;
            frameAdvSeq = 0;
            practiceReversalArmed = false;
            practiceIdleHealTicks = 0;
            rivalIntroBannerShown = false;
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
            SF4NativeBridge.Instance?.ClearScheduled();
            ClearAllChoreographyStates();
            vfxPool?.ClearAll();
            hitFeel?.ResetAllTransientState();
            ApplyMatchConfigScaling();
            ResetRoundPositions(resetForms: true);
            propsDirector?.ResetIntroSequence(fighters);
            if (IsTrainingSandbox)
            {
                FinishHeroEntrances();
                hitFeel.SkipIntro();
            }
            else
            {
                hitFeel.StartRoundIntro(1);
            }
        }

        private void ResetRoundPositions(bool resetForms)
        {
            ClearAllChoreographyStates();
            SF4NativeBridge.Instance?.ClearScheduled();
            vfxPool?.ClearAll();
            actionBuffers[0].ClearOneShots();
            actionBuffers[1].ClearAll();
            hitStopTicks = 0;
            hitStopAttackerIdx = -1;
            clashStandoffTicks = 0;
            fixedCounterArmed[0] = fixedCounterArmed[1] = false;
            neutralDeflectArmed[0] = neutralDeflectArmed[1] = false;
            pendingPhantomSlash.active = false;
            standoffActive = false;
            standoffPhase = 0;
            StandoffOutcome = 0;
            hitFeel?.SetStandoffCameraActive(false, 0f);
            practiceReversalArmed = false;
            practiceIdleHealTicks = 0;
burnoutTicks[0] = burnoutTicks[1] = 0;
venomGreyHp[0] = venomGreyHp[1] = 0;
mudraSealTicks[0] = mudraSealTicks[1] = 0;
wuTianluMarks[0] = wuTianluMarks[1] = 0;
riftImpactArmed[0] = riftImpactArmed[1] = false;
modernMoveScale[0] = modernMoveScale[1] = 1f;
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
                f.Health = (i == 0 && roundNumber == 1 && config.riftFloor > 0 && config.EffectivePlayerStartHpBps < 10000)
                    ? Mathf.Max(1, Mathf.RoundToInt(f.MaxHealth * (config.EffectivePlayerStartHpBps / 10000f)))
                    : f.MaxHealth;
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
                f.ResetPlanCState();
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
                groundWalkVelX[i] = 0f;
                lastTapDir[i] = 0;
                lastTapTick[i] = -100;
                prevBackHeld[i] = 0;
                prevGuardHeld[i] = 0;
                rollChordGrace[i] = 0;
                upChordGrace[i] = 0;
                perchBackGrace[i] = 0;
                moveTriggeredPreSwingSfx[i] = false;
                moveBlockedLast[i] = false;
                evadeAwardedThisMove[i] = false;
                techRollDir[i] = 0;
            }
            comboCount[0] = 0; comboCount[1] = 0;
            comboDamage[0] = 0; comboDamage[1] = 0;
            aiDecisionCooldown = 14;
            propsDirector?.ResetRoundCombatProps(fighters);
            HideCourtRetainers();
            hudDirty = true;
        }

        // ResetForRound reactivates the old retainer at centre stage even
        // when its damage callback is muted. Keep it in the entrance only.
        private void HideCourtRetainers()
        {
            if (!CourtActive || propsDirector == null) return;
            for (int side = 0; side < 2; side++)
            {
                var root = propsDirector.GetCompanion(side)?.Root;
                if (root != null && root.activeSelf) root.SetActive(false);
            }
        }

        private void FinishHeroEntrances()
        {
            propsDirector?.EndIntroAndCleanup(fighters);
            HideCourtRetainers();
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
            hitStopAttackerIdx = -1;
            clashStandoffTicks = 0;
            ResetCrossing();
            lastP1FrameAdv = 0;
            frameAdvSeq = 0;
            practiceReversalArmed = false;
            practiceIdleHealTicks = 0;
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
                upChordGrace[i] = 0;
                perchBackGrace[i] = 0;
                moveTriggeredPreSwingSfx[i] = false;
                moveBlockedLast[i] = false;
                evadeAwardedThisMove[i] = false;
                techRollDir[i] = 0;
                fighters?[i]?.ResetPlanCState();
            }
            SF4NativeBridge.Instance?.ClearScheduled();
            ClearAllChoreographyStates();
        }

        /// <summary>Deterministic single 60Hz combat tick for automated Unity batchmode combat, hitbox & grounding tests.</summary>
        public void StepDeterministicFixedTick(FighterInputState p1Input, FighterInputState p2Input)
        {
            if (fighters == null) return;
            if (hitFeel != null && hitFeel.IsIntroActive)
            {
                hitFeel.SkipIntro();
                FinishHeroEntrances();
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
                var live = wasHitStop ? actionBuffers[0].BuildEffectiveInput() :
                    actionBuffers[0].ConsumeLiveInput(ref prevGuardHeld[0]);
                StepSimulation60HzInternal(live, actionBuffers[1].BuildEffectiveInput());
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
            UpdateFighterLookTargets();
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = (!koIsTimeout && matchOver && winnerIndex >= 0 && winnerIndex != i && fighters[i].Health <= 0)
                    || (koSequenceActive && !koIsTimeout && (koIsDoubleKo || (koWinnerIndex >= 0 && koWinnerIndex != i)));
                bool frozenForFighter = IsFighterHitStopFrozen(i) || bladeClash20.IsClashBindActive;
                fighters[i].SyncLocomotionAnimation(latestMoveX[i], isWinner, isLoser, 0f, 1f);
                fighters[i].UpdateVisuals(FixedDt, 0f, frozenForFighter, 1f,
                    landedCut: frozenForFighter && LandedWuCut(i));
                fighters[i].ApplyPostAnimationPoseImmediate();
                fighters[i].StepSecondaryClothImmediate(frozenForFighter ? 0f : FixedDt);
            }
            SF4NativeBridge.Instance?.TickScheduler(FixedDt);
            vfxPool?.StepCombatVFX(FixedDt, hitFeel != null ? hitFeel.MainCamera : null, hitStopTicks > 0, hitFeel != null && hitFeel.IsTimeFrozen);
            bool p1ShDet = SF4HeroCatalog.IsShadowMove(fighters[0].CurrentMove) || fighters[0].IsBeastForm || fighters[0].ShadowEmpowerTicks > 0;
            bool p2ShDet = SF4HeroCatalog.IsShadowMove(fighters[1].CurrentMove) || fighters[1].IsBeastForm || fighters[1].ShadowEmpowerTicks > 0;
            bool swDet = SF4HeroCatalog.IsShadowMove(fighters[0].CurrentMove) || SF4HeroCatalog.IsShadowMove(fighters[1].CurrentMove);
            stageAtmosphere?.UpdateShadowLight(
                (fighters[0].transform.position + fighters[1].transform.position) * 0.5f,
                SF4HeroCatalog.SignatureHdrColor(p1ShDet ? fighters[0].Hero : fighters[1].Hero),
                swDet ? 1f : (p1ShDet || p2ShDet ? 0.55f : 0f),
                FixedDt);
            EmitHudSnapshot(p1ShDet, p2ShDet, ComputeP1ThrowMode(), forceEmit: true);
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
            if (!holdingForPrewarm && hitFeel.IsIntroActive && hitFeel.IntroElapsed >= 0.35f && explicitSkipAction)
            {
                hitFeel.SkipIntro();
                FinishHeroEntrances();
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
            float lowHpWeight = (!IsTrainingSandbox && !koSequenceActive && !matchOver && fighters[0].Health > 0 && fighters[0].Health * 4 <= fighters[0].MaxHealth)
                ? Mathf.Clamp01(1f - (float)fighters[0].Health / Mathf.Max(1f, fighters[0].MaxHealth * 0.25f))
                : 0f;
            bool isMatchPointRound = wins[0] >= 1 || wins[1] >= 1;
            float minHpRatio = Mathf.Min(
                fighters[0].MaxHealth > 0 ? fighters[0].Health / (float)fighters[0].MaxHealth : 1f,
                fighters[1].MaxHealth > 0 ? fighters[1].Health / (float)fighters[1].MaxHealth : 1f);
            float lethalDuelTension = (!IsTrainingSandbox && !koSequenceActive && !matchOver && isMatchPointRound && minHpRatio <= 0.26f)
                ? Mathf.Clamp01((0.26f - minHpRatio) / 0.18f)
                : 0f;
            hitFeel.Step(
                unscaledDt,
                fighters[0].transform.position, fighters[0].Facing, fighters[0].Hero,
                fighters[1].transform.position, fighters[1].Facing, fighters[1].Hero,
                shadowWorld,
                holdIntroForPrewarm: holdingForPrewarm,
                hitStopActive: hitStopTicks > 0,
                lowHpHeartbeatWeight: lowHpWeight,
                lethalDuelTension: lethalDuelTension);

            // Keep prewarm targets anchored strictly in front of the updated camera during prewarm frames!
            if (holdingForPrewarm)
            {
                Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
                if (prewarmFinishedThisFrame)
                {
                    propsDirector?.SetPrewarmAllProps(false, cam);
                    vfxPool?.SetPrewarmVfxVisible(false, cam);
                    vfxPool?.SetPrewarmAfterimages(false, null, null, null);
                    stageAtmosphere?.SetPrewarmShadowLight(false);
                    fighters[0]?.SetBeastPrewarmVisible(false, cam);
                    fighters[1]?.SetBeastPrewarmVisible(false, cam);
                    propsDirector?.ResetIntroSequence(fighters);
                    if (hitFeel.IsRound1HeroIntro)
                    {
                        propsDirector?.StepIntroEntrances(0f, fighters, vfxPool, hitFeel);
                    }
                    else HideCourtRetainers();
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
                    if (!CourtActive && !rivalIntroBannerShown && hitFeel.IntroElapsed >= 0.20f)
                    {
                        rivalIntroBannerShown = true;
                        ShowCallout(GetRivalIntroBanner(fighters[0].Hero, fighters[1].Hero), 2.20f);
                    }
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
                FinishHeroEntrances();
                fighters[0].SnapSimPosition(new Vector3(-1.55f, 0f, 0f));
                fighters[1].SnapSimPosition(new Vector3(1.55f, 0f, 0f));
                actionBuffers[0].ClearOneShots();
                hudDirty = true;
            }

            // Synchronize VFX bloom-then-freeze with hit-stop & ultimate freeze frames!
            vfxPool?.StepCombatVFX(unscaledDt, hitFeel.MainCamera, hitStopTicks > 0, hitFeel.IsTimeFrozen);

            Vector3 midFocus = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f;
            HeroId shadowHero = p1Shadow ? fighters[0].Hero : fighters[1].Hero;
            if (!holdingForPrewarm || prewarmFinishedThisFrame)
            {
                stageAtmosphere?.UpdateShadowLight(
                    midFocus,
                    SF4HeroCatalog.SignatureHdrColor(shadowHero),
                    shadowWorld ? 1f : (p1Shadow || p2Shadow ? 0.55f : 0f),
                    unscaledDt);
            }

            if (koSequenceActive)
            {
                koSequenceRemaining -= unscaledDt;
                if (!hitFeel.IsTimeFrozen)
                {
                    // Dramatic 0.18x..0.22x initial KO slow-motion that accelerates cleanly into a heavy stone slam during the final 0.36s!
                    float endRamp = 1f - Mathf.Clamp01(koSequenceRemaining / 0.36f);
                    float koPhysScale = Mathf.Max(hitFeel.SimulationTimeScale, Mathf.Lerp(0.18f, 0.74f, endRamp * endRamp));
                    float simDt = unscaledDt * koPhysScale;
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
                bool inPhase2Ult = fighters[0].CurrentMove == MoveId.Phase2Ultimate || fighters[1].CurrentMove == MoveId.Phase2Ultimate;
                float hitStopScale = inPhase2Ult ? Mathf.Max(0.35f, hitFeel.SimulationTimeScale) : 1f;
                float clashScale = (config.enable20ClashBind && bladeClash20.IsClashBindActive) ? 0.50f : 1f;
                float simDt = unscaledDt * (hitStopTicks > 0 ? hitStopScale : (hitFeel.SimulationTimeScale * clashScale));
                fixedAccum += simDt;
                int steps = 0;
                while (fixedAccum >= FixedDt && steps < 2)
                {
                    fixedAccum -= FixedDt;
                    // Hit-stop pauses action buffer decay so buffered moves fire on Frame 1 out of freeze;
                    // Plan C Asymmetric Hit-Stop thaws the attacker 2 ticks early!
                    if (hitStopTicks > 0)
                    {
                        tickCount++;
StepHitStopTick(actionBuffers[0].BuildEffectiveInput(), config.p2ControlMode > 0 ? actionBuffers[1].BuildEffectiveInput() : default);
                        steps++;
                        continue;
                    }
                    if (p1AutoPilotActive)
                    {
                        FighterInputState p1GhostIn = EvaluateP1SwordSoulAIInput();
                        actionBuffers[0].PushInput(p1GhostIn, 2);
                    }
                    FighterInputState p1In = actionBuffers[0].ConsumeLiveInput(ref prevGuardHeld[0]);
if (config.p2ControlMode == 0)
{
FighterInputState aiIn = EvaluateTacticalAIInput();
actionBuffers[1].PushInput(aiIn, 2);
}
                    StepSimulation60HzInternal(p1In, actionBuffers[1].BuildEffectiveInput());
                    actionBuffers[0].TickDecay();
                    actionBuffers[1].TickDecay();
                    steps++;
                    if (koSequenceActive || matchOver) break;
                }
                fixedAccum = Mathf.Min(fixedAccum, FixedDt);
            }

            bool frozen = hitStopTicks > 0 || hitFeel.IsTimeFrozen || bladeClash20.IsClashBindActive;
            float subframeTicks = (!hitFeel.IsIntroActive && !frozen && !AnyChoreographyActive) ? Mathf.Clamp01(fixedAccum / FixedDt) : 0f;
            float interpAlpha = frozen ? 1f : subframeTicks;
            if (!hitFeel.IsIntroActive && !holdingForPrewarm && !AnyChoreographyActive)
            {
                fighters[0].ApplyInterpolatedPosition(interpAlpha, unscaledDt);
                fighters[1].ApplyInterpolatedPosition(interpAlpha, unscaledDt);
                propsDirector?.ApplyCompanionInterpolation(interpAlpha);
                ApplyAntiClippingZSeparation();
            }

            UpdateFighterLookTargets();
            float animScale = hitFeel.IsIntroActive ? hitFeel.IntroTimeScale : hitFeel.SimulationTimeScale;
            for (int i = 0; i < 2; i++)
            {
                bool isWinner = matchOver && winnerIndex == i;
                bool isLoser = (!koIsTimeout && matchOver && winnerIndex >= 0 && winnerIndex != i && fighters[i].Health <= 0)
                    || (koSequenceActive && !koIsTimeout && (koIsDoubleKo || (koWinnerIndex >= 0 && koWinnerIndex != i)));
                bool frozenForFighter = IsFighterHitStopFrozen(i) || bladeClash20.IsClashBindActive;
                fighters[i].SyncLocomotionAnimation((hitFeel.IsIntroActive || koSequenceActive) ? 0 : latestMoveX[i], isWinner, isLoser, subframeTicks, animScale, unscaledDt);
                fighters[i].UpdateVisuals(unscaledDt, shadowWorld ? 1f : 0f, frozenForFighter, animScale,
                    landedCut: frozenForFighter && LandedWuCut(i));
            }

            // Suppress HUD emit while prewarming so SwiftUI loading veil stays cleanly over prewarm quads!
            if (holdingForPrewarm && !prewarmFinishedThisFrame) return;

            hudEmitAccum += unscaledDt;
            int curThrowMode = ComputeP1ThrowMode();
            if (curThrowMode != lastEmittedThrowMode) hudDirty = true;
            // 10Hz idle cadence (hits / banners / round events set hudDirty and still emit immediately).
            // UAAL shares the main thread with SwiftUI, so every skipped decode + overlay re-render is frame budget back to Unity.
            if (hudDirty || hitPopupDirty || hudEmitAccum >= 0.10f)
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
            int rangedCdTicks = CourtActive ? 0 : p1.Hero == HeroId.WuYong && propsDirector?.GetCompanion(0) != null
                ? propsDirector.GetCompanion(0).CooldownTicks
                : p1.RangedCooldownTicks;
            int rangedCdMax = p1.Hero == HeroId.WuYong && propsDirector?.GetCompanion(0) != null
                ? propsDirector.GetCompanion(0).MaxCooldownTicks
                : (p1.Hero == HeroId.LiuQuanwei && p1.IsBeastForm ? 95 : RangedCooldownMax);
            int rangedCdPct = Mathf.Clamp(Mathf.RoundToInt(rangedCdTicks * 100f / Mathf.Max(1, rangedCdMax)), 0, 100);
            int rangedCdSecTenths = rangedCdTicks >= 60
                ? Mathf.Clamp(Mathf.CeilToInt(rangedCdTicks / 60f) * 10, 10, 99)
                : Mathf.Clamp(Mathf.CeilToInt(rangedCdTicks / 12f) * 2, 0, 10);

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
                p1ReviveReady = !CourtActive && p1ReviveReady,
                p2Hp = p2.Health,
                p2MaxHp = p2.MaxHealth,
                p2Energy = p2.Energy,
                p2Guard = p2.GuardMeter,
                p2UltReady = p2.IsPhase2UltimateReady,
                p2ShadowActive = p2Shadow,
                p2BeastForm = p2.IsBeastForm,
                p2ReviveReady = !CourtActive && p2ReviveReady,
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
                p1ThrowMode = p1ThrowMode,
                p1FrameAdv = lastP1FrameAdv,
                frameAdvSeq = frameAdvSeq,
                p1HeroStacks = CourtActive ? 0 : HeroStackMeter(p1, p2),
                p2HeroStacks = CourtActive ? 0 : HeroStackMeter(p2, p1),
                p1IaidoTier = !CourtActive && p1.Hero == HeroId.WuYong ? p1.IaidoTier : 0,
                comboTrialStep = comboTrialStep,
                p1TotalHits = totalHitsP1,
                p1TotalDamage = totalDamageP1,
                p1Burnout = burnoutTicks[0] > 0,
p2Burnout = burnoutTicks[1] > 0,
            p1VenomGreyHp = venomGreyHp[0],
            p2VenomGreyHp = venomGreyHp[1],
            p1Modern = IsModernControls(0),
            p2Modern = IsModernControls(1),
            p2ControlMode = config.p2ControlMode,
                p1PosX = p1 != null ? p1.transform.position.x : 0f,
                p2PosX = p2 != null ? p2.transform.position.x : 0f,
                clashBindTicks = bladeClash20.ClashRemainingTicks,
                clashWinsP1 = bladeClash20.P1Wins,
                clashWinsP2 = bladeClash20.P2Wins,
                clashLocked = bladeClash20.P1Locked,
                courtRules = CourtActive,
                deflectP1 = courtDeflects, blockP1 = courtBlocks, breakP1 = courtBreaks,
                precisionP1 = CourtActive ? courtPrecise : 0, replyHitsP1 = CourtActive ? courtReplyHits : 0,
                replyP1 = CourtActive ? p1.RiposteWindowTicks : 0,
                catchP1 = p1.CatchTicks,
                catchCooldownP1 = p1.CatchCooldown,
                p1StyleGrade = ComputeStyleGrade20(stylePoints20[0]),
                p1StylePoints = stylePoints20[0],
                p1GhostPacked = neuralGhost20.ExportLearnedHumanProfile().Pack30Bit(),
                p1WarriorOptId = CourtActive ? (int)p1.Hero * 4 : dualStance20.GetActiveOptionId(0, p1.Hero),
                p2WarriorOptId = CourtActive ? (int)p2.Hero * 4 : dualStance20.GetActiveOptionId(1, p2.Hero),
                p1FrameRibbon = frameMeter20.Enabled ? frameMeter20.ExportCells(forP1: true) : "",
                p2FrameRibbon = frameMeter20.Enabled ? frameMeter20.ExportCells(forP1: false) : "",
                masterTrialStage = masterTrialDojo20.ActiveStageNumber,
                masterTrialProgress = masterTrialDojo20.ActiveProgress,
                masterTrialTarget = masterTrialDojo20.ActiveTargetCount,
                masterTrialClearedMask = masterTrialDojo20.ClearedBitmask,
                weatherAct = (int)dynamicWeather20.CurrentAct,
                riftExecutions = riftExecutionsP1,
                whiffPunishes = whiffPunishesP1,
                sweetspotHits = sweetspotHitsP1,
                tutorialBeat = tutorialPrologueBeat,
                cinematicLetterbox = hitFeel != null && hitFeel.IsCinematicLetterboxActive,
                p1PostureBroken = p1.DizzyTicks > 0,
                p2PostureBroken = p2.DizzyTicks > 0,
                standoffActive = standoffActive,
                standoffPhase = standoffPhase,
                p1AutoPilotActive = p1AutoPilotActive,
                p1SynergyMask = ComputePlayerSynergyMask(),
                p2PerilousKind = CourtActive && p2 != null ? (int)p2.ActivePerilous : 0,
                p2PerilousSeq = p2PerilousSeq,
                deflectStreakP1 = deflectStreak[0],
                p1CombatArtReady = CourtActive && p1 != null && p1.Energy >= SF4CourtTempo.MortalDrawEnergyCost,
                deathblowScreenX = ComputeDeathblowScreenPos(p2).x,
                deathblowScreenY = ComputeDeathblowScreenPos(p2).y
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

        private FighterInputState EvaluateP1SwordSoulAIInput()
        {
            var self = fighters[0];
            var foe = fighters[1];
            if (self == null || foe == null) return default;
            if (config.enable20ClashBind && bladeClash20.IsClashBindActive)
            {
                return bladeClash20.BuildAIClashInput(2, (int)self.Facing, self.GuardMeter, combatRngState ^ (uint)tickCount);
            }
            if (CourtActive && !IsTrainingSandbox) return PlanCourtInput(0);
            float dist = Mathf.Abs(foe.transform.position.x - self.transform.position.x);
            bool foeAttacking = foe.CurrentMove != MoveId.None;
            bool foeIsLow = foeAttacking
                && SF4HeroCatalog.FrameData(foe.Hero, foe.CurrentMove, foe.IsBeastForm, foe.MoveChargeTicks).isLow
                && !foe.MoveStartedAirborne;
            bool foeCorner = Mathf.Abs(foe.transform.position.x) >= ArenaHalfWidth - 0.85f;
            return p1SwordSoulGhost.EvaluateGhostInput((int)self.Facing, dist, foeAttacking, foeCorner, self.Energy, foeIsLow);
        }

        private Vector2 ComputeDeathblowScreenPos(SF4FighterController target)
        {
            if (target == null) return new Vector2(0.5f, 0.45f);
            Camera cam = hitFeel != null ? hitFeel.MainCamera : null;
            if (cam == null) return new Vector2(0.5f, 0.45f);
            Vector3 world = target.ChestTransform != null
                ? target.ChestTransform.position
                : target.transform.position + Vector3.up * 1.15f;
            Vector3 vp = cam.WorldToViewportPoint(world);
            if (vp.z <= 0.01f) return new Vector2(0.5f, 0.45f);
            // Convert Unity bottom-left viewport Y to SwiftUI top-left normalized Y.
            return new Vector2(
                Mathf.Clamp(vp.x, 0.15f, 0.85f),
                Mathf.Clamp(1f - vp.y, 0.15f, 0.80f)
            );
        }

        private static bool HudPacketsEquivalent(in SF4NativeBridge.HudSnapshotPacket a, in SF4NativeBridge.HudSnapshotPacket b)
        {
            return a.p1Hp == b.p1Hp && a.p2Hp == b.p2Hp
                && a.p1Energy == b.p1Energy && a.p2Energy == b.p2Energy
                && a.p1Guard / 25 == b.p1Guard / 25 && a.p2Guard / 25 == b.p2Guard / 25
                && a.p1RangedCd / 10 == b.p1RangedCd / 10 && a.p1RangedCdSecTenths == b.p1RangedCdSecTenths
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
                && a.p1FrameAdv == b.p1FrameAdv && a.frameAdvSeq == b.frameAdvSeq
                && a.p1HeroStacks == b.p1HeroStacks && a.p2HeroStacks == b.p2HeroStacks
                && a.p1IaidoTier == b.p1IaidoTier && a.comboTrialStep == b.comboTrialStep
                && a.p1TotalHits == b.p1TotalHits && a.p1TotalDamage == b.p1TotalDamage
                && a.precisionP1 == b.precisionP1 && a.replyHitsP1 == b.replyHitsP1
                && a.deflectP1 == b.deflectP1 && a.blockP1 == b.blockP1 && a.breakP1 == b.breakP1 && a.replyP1 == b.replyP1
                && a.courtRules == b.courtRules && a.catchP1 == b.catchP1 && a.catchCooldownP1 == b.catchCooldownP1
                && a.p2PerilousKind == b.p2PerilousKind && a.p2PerilousSeq == b.p2PerilousSeq
                && a.deflectStreakP1 == b.deflectStreakP1 && a.p1CombatArtReady == b.p1CombatArtReady
                && (!b.p2PostureBroken || (Mathf.Abs(a.deathblowScreenX - b.deathblowScreenX) < 0.015f
                                           && Mathf.Abs(a.deathblowScreenY - b.deathblowScreenY) < 0.015f))
                && a.clashBindTicks == b.clashBindTicks && a.clashLocked == b.clashLocked
                && a.clashWinsP1 == b.clashWinsP1 && a.clashWinsP2 == b.clashWinsP2 && a.p1StyleGrade == b.p1StyleGrade
                && a.masterTrialStage == b.masterTrialStage && a.masterTrialProgress == b.masterTrialProgress
                && a.weatherAct == b.weatherAct && a.riftExecutions == b.riftExecutions
                && a.tutorialBeat == b.tutorialBeat
                && a.cinematicLetterbox == b.cinematicLetterbox
                && a.p1PostureBroken == b.p1PostureBroken && a.p2PostureBroken == b.p2PostureBroken
                && a.standoffActive == b.standoffActive && a.standoffPhase == b.standoffPhase
                && a.p1AutoPilotActive == b.p1AutoPilotActive && a.p1SynergyMask == b.p1SynergyMask
                && string.Equals(a.p1FrameRibbon, b.p1FrameRibbon, StringComparison.Ordinal)
                && string.Equals(a.p2FrameRibbon, b.p2FrameRibbon, StringComparison.Ordinal)
                && string.Equals(a.banner, b.banner, StringComparison.Ordinal);
        }

        private void StepPendingPhantomSlash()
        {
            if (!pendingPhantomSlash.active || fighters == null || fighters.Length < 2) return;
            pendingPhantomSlash.ticksLeft--;
            if (pendingPhantomSlash.ticksLeft > 0) return;

            pendingPhantomSlash.active = false;
            int atkIdx = Mathf.Clamp(pendingPhantomSlash.ownerIdx, 0, 1);
            int defIdx = 1 - atkIdx;
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            Vector3 origin = pendingPhantomSlash.pos + Vector3.up * 1.12f;
            float facing = pendingPhantomSlash.facing;
            Color gold = new Color(3.6f, 2.3f, 0.65f, 1f);
            vfxPool?.SpawnSlash3D(origin, Quaternion.Euler(-8f, facing >= 0f ? 0f : 180f, 18f), gold, 1.32f, 0.28f, wide: true);
            vfxPool?.SpawnInkCleaveBurst(origin, facing >= 0f ? -20f : 200f, 1.85f, new Color(0.95f, 0.30f, 0.16f, 1f));
            stageAtmosphere?.TriggerBladeWindImpulse(origin, facing, 1.35f);
            stageAtmosphere?.TriggerImpactLight(origin, gold, 8.2f, 0.18f);
            SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.90f, Mathf.Clamp(origin.x / 4f, -0.7f, 0.7f), 1.14f);

            float dist = Mathf.Abs(def.transform.position.x - pendingPhantomSlash.pos.x);
            if (dist <= 2.35f && def.Health > 0 && def.InvulnTicks == 0)
            {
                int dmg = Mathf.RoundToInt(def.MaxHealth * 0.045f);
                def.Health = Mathf.Max(1, def.Health - dmg);
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - 180);
                def.StunTicks = Mathf.Max(def.StunTicks, 18);
                def.StunInitialTicks = Mathf.Max(def.StunInitialTicks, 18);
                def.TriggerHitRecoil(facing, true, false, false);
                RecordHitPopup(defIdx, dmg, kind: 1, def.transform.position + Vector3.up * 1.15f);
                SF4NativeBridge.Instance?.EmitHaptic(14, 0.90f);
                ShowCallout("残影居合 · 双面拔刀！", 0.85f);
            }
        }

        private void StepStandoffDuel(FighterInputState p1Input)
        {
            var p1 = fighters[0];
            var p2 = fighters[1];
            standoffTick++;
            p1.Facing = 1f;
            p2.Facing = -1f;
            p1.IsGuarding = false;
            p2.IsGuarding = false;

            if (standoffPhase == 1)
            {
                bool holding = p1Input.weaponHeld || p1Input.weaponPressed || p1Input.weaponHeldHeavy;
                if (holding)
                {
                    standoffPlayerWasHolding = true;
                    p1.IaidoChargeTicks = Mathf.Min(30, p1.IaidoChargeTicks + 1);
                }
                else if (standoffPlayerWasHolding)
                {
                    // Released early on a feint / before true lunge!
                    ResolveStandoffOutcome(playerWon: false, reasonCallout: "虚晃落空 · 遭敌抢攻！");
                    return;
                }
                else
                {
                    standoffGraceTicks--;
                    if (standoffGraceTicks <= 0)
                    {
                        // Auto-advance cleanly into true lunge so idle matches never hang!
                        standoffPlayerWasHolding = true;
                    }
                }

                float tension = Mathf.Clamp01(standoffTick / 120f);
                hitFeel?.SetStandoffCameraActive(true, 0.25f + tension * 0.55f);

                if (standoffPlayerWasHolding && standoffTick >= standoffNextActionTick)
                {
                    if (standoffFeintCount < standoffTargetFeints)
                    {
                        // Visual Feint: shoulder twitch + 0.24m fake step WITHOUT lethal glint!
                        standoffFeintCount++;
                        standoffNextActionTick = standoffTick + 34 + (standoffFeintCount * 10);
                        p2.Velocity = new Vector3(-1.35f, 0f, 0f);
                        vfxPool?.SpawnFootworkDust(new Vector3(p2.transform.position.x, 0.02f, 0f), 1f, 0.72f);
                        SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.52f, 0.35f, 1.05f);
                        ShowCallout("虚 晃…稳住别松！", 0.55f);
                    }
                    else
                    {
                        // TRUE LETHAL LUNGE: 15-tick (250ms) bright crimson-gold release window!
                        standoffPhase = 2;
                        standoffFlashRemainingTicks = 15;
                        Vector3 glintPt = p2.transform.position + new Vector3(-0.35f, 1.24f, 0f);
                        vfxPool?.SpawnUnblockableGlint(glintPt);
                        vfxPool?.SpawnStateRing(glintPt, new Color(3.8f, 0.55f, 0.22f, 1f), 0.18f, 1.85f, 0.26f);
                        stageAtmosphere?.TriggerImpactLight(glintPt, new Color(3.6f, 0.58f, 0.22f, 1f), 10.2f, 0.25f);
                        hitFeel?.SetStandoffCameraActive(true, 1.0f);
                        SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 1.0f, 0.25f, 1.22f);
                        SF4NativeBridge.Instance?.EmitHaptic(8, 1.0f);
                        ShowCallout("就是此刻 · 松手一闪！", 0.45f);
                        hudDirty = true;
                    }
                }
                IntegratePhysicsAndFloorClamp(p1, -0.3f);
                IntegratePhysicsAndFloorClamp(p2, 0.3f);
                return;
            }

            if (standoffPhase == 2)
            {
                bool stillHolding = p1Input.weaponHeld || p1Input.weaponHeldHeavy;
                p2.Velocity = new Vector3(-4.2f, 0f, 0f);
                IntegratePhysicsAndFloorClamp(p1, -0.3f);
                IntegratePhysicsAndFloorClamp(p2, 0.3f);

                if (!stillHolding)
                {
                    ResolveStandoffOutcome(playerWon: true, reasonCallout: "对峙一闪 · 破敌先机！");
                    return;
                }
                standoffFlashRemainingTicks--;
                if (standoffFlashRemainingTicks <= 0)
                {
                    ResolveStandoffOutcome(playerWon: false, reasonCallout: "慢了一瞬 · 遭敌先斩！");
                    return;
                }
            }
        }

        private void ResolveStandoffOutcome(bool playerWon, string reasonCallout)
        {
            var p1 = fighters[0];
            var p2 = fighters[1];
            standoffActive = false;
            standoffPhase = playerWon ? 3 : 4;
            StandoffOutcome = playerWon ? 1 : -1;
            p1.IaidoChargeTicks = 0;
            hitFeel?.SetStandoffCameraActive(false, 0f);

            Vector3 mid = (p1.transform.position + p2.transform.position) * 0.5f + Vector3.up * 1.15f;
            if (playerWon)
            {
                p1.SnapSimPosition(new Vector3(Mathf.Min(ArenaHalfWidth - 0.8f, p2.transform.position.x + 0.95f), 0f, 0f));
                int bonusDmg = Mathf.RoundToInt(p2.MaxHealth * 0.14f);
                p2.Health = Mathf.Max(1, p2.Health - bonusDmg);
                p2.GuardMeter = Mathf.Max(0, p2.GuardMeter - 350);
                p2.StunTicks = 36;
                p2.StunInitialTicks = 36;
                p2.TriggerHitRecoil(1f, true, false, false);
                hitFeel?.TriggerRiftExecution(mid, 1f);
                vfxPool?.SpawnInkCleaveBurst(mid, -22f, 2.25f, new Color(0.98f, 0.18f, 0.14f, 1f));
                vfxPool?.SpawnParryBurst(mid);
                vfxPool?.SpawnPersistentBattleScar(p2.transform.position, 1f, config.stageTheme == StageThemeId.FrostBridge, 1.05f);
                stageAtmosphere?.TriggerBladeWindImpulse(mid, 1f, 1.85f);
                stageAtmosphere?.TriggerImpactLight(mid, new Color(3.6f, 0.45f, 0.22f, 1f), 11.2f, 0.28f);
                SF4NativeBridge.Instance?.EmitSound("riftExecution", 1.0f, 0f, 1.04f);
                SF4NativeBridge.Instance?.EmitHaptic(18, 1.0f);
                RecordHitPopup(1, bonusDmg, kind: 1, mid);
                AddMartialStyle20(0, MoveId.Heavy, 350, true);
                ShowCallout(reasonCallout, 1.25f);
            }
            else
            {
                int punishDmg = Mathf.RoundToInt(p1.MaxHealth * 0.10f);
                p1.Health = Mathf.Max(1, p1.Health - punishDmg);
                p1.GuardMeter = Mathf.Max(0, p1.GuardMeter - 220);
                p1.StunTicks = 24;
                p1.StunInitialTicks = 24;
                p1.TriggerHitRecoil(-1f, true, false, false);
                hitFeel?.TriggerImpact(new Vector2(-1f, 0.15f), true, true, edgeTint: new Color(1f, 0.24f, 0.18f, 1f));
                vfxPool?.SpawnInkCleaveBurst(mid, 202f, 1.85f, new Color(0.95f, 0.22f, 0.18f, 1f));
                stageAtmosphere?.TriggerBladeWindImpulse(mid, -1f, 1.30f);
                SF4NativeBridge.Instance?.EmitSound("criticalHit", 0.92f, 0f, 0.96f);
                SF4NativeBridge.Instance?.EmitHaptic(6, 0.94f);
                RecordHitPopup(0, punishDmg, kind: 1, mid);
                ShowCallout(reasonCallout, 1.15f);
            }
            hudDirty = true;
        }

        private void ResetCrossing()
        {
            bladeClash20.ResetForRound();
            tempo[0] = tempo[1] = default;
            uint planSeed = combatRngState ^ unchecked((uint)roundNumber * 0x9e3779b9u);
            courtPlan[0].Reset(planSeed ^ 0x38f4b31u);
            courtPlan[1].Reset(planSeed ^ 0x9af9725u);
            if (fighters == null) return;
            HideCourtRetainers();
            for (int side = 0; side < fighters.Length; side++)
            {
                var f = fighters[side];
                if (f == null) continue;
                f.CatchTicks = f.CatchCooldown = 0;
                if (CourtActive && !f.UseCourtGuard)
                {
                    visualRigs20[side].Dispose();
                    f.SetDualStanceAura(SF4HeroCatalog.SignatureHdrColor(f.Hero), false);
                    f.StaffStretch = 1f;
                    if (f.IsBeastForm) f.ResetToBaseForm();
                }
                f.UseCourtGuard = CourtActive;
                f.CourtBladeRecoil = false;
                f.StrongCatch = f.CourtReply = f.ReplyLanded = false;
                f.ActivePerilous = PerilousKind.None;
                f.IsCombatArtActive = f.IsDeathblowActive = false;
                f.ChainPressureRemaining = 0;
                deflectStreak[side] = 0;
                deflectStreakIdleTicks[side] = 0;
            }
        }

        // Handles Sekiro Step/Mikiri (Ranged) and Combat Arts (Shadow: neutral = Ichimonji, forward/down+50 = Mortal Draw).
        private void ReadCatch(int i, ref FighterInputState input)
        {
            var f = fighters[i];
            tempo[i].Tick();
            if (deflectStreak[i] > 0 && ++deflectStreakIdleTicks[i] >= 90)
            {
                deflectStreak[i] = 0;
                deflectStreakIdleTicks[i] = 0;
            }
            if (f.CatchCooldown > 0) f.CatchCooldown--;
            if (f.CatchTicks > 0 && --f.CatchTicks == 0)
            {
                f.GuardLockoutTicks = Mathf.Max(8, f.GuardLockoutTicks);
                whiffRecoveryTicks[i] = Mathf.Max(8, whiffRecoveryTicks[i]);
            }
            if (actionBuffers[i].choosingAfterCrossing && f.StunTicks > 0)
            {
                input.rangedPressed = input.shadowPressed = input.ultimatePressed = input.modernSpecialPressed = false;
            }
            if (input.rangedPressed)
            {
                int direction = actionBuffers[i].rangedX;
                actionBuffers[i].rangedTTL = 0;
                input.rangedPressed = false;
                if (f.CurrentMove == MoveId.None && f.StunTicks == 0 && f.KnockdownTicks == 0 &&
                    !f.IsGrappleVictim && f.DizzyTicks == 0 && f.transform.position.y <= .045f && !input.shadowPressed)
                {
                    int stepDir = direction == 0 ? (int)f.Facing : direction;
                    if (stepDir == (int)f.Facing && TryTriggerMikiri(i, f, fighters[1 - i]))
                    {
                        return;
                    }
                    actionBuffers[i].dashDir = stepDir;
                    actionBuffers[i].dashTTL = 1;
                }
            }
            bool requested = input.shadowPressed || input.ultimatePressed || input.modernSpecialPressed;
            if (!requested) return;
            int shX = actionBuffers[i].shadowTTL > 0 ? actionBuffers[i].shadowX : input.moveX;
            int shV = actionBuffers[i].shadowTTL > 0 ? actionBuffers[i].shadowV : input.vertical;
            actionBuffers[i].shadowTTL = actionBuffers[i].ultimateTTL = actionBuffers[i].modernSpTTL = 0;
            input.shadowPressed = input.ultimatePressed = input.modernSpecialPressed = false;
            if (f.Health <= 0 || f.StunTicks > 0 || f.KnockdownTicks > 0 || f.DizzyTicks > 0 ||
                f.IsGrappleVictim || f.IaidoChargeTicks > 0 || f.IsMonkeyPerched || f.CurrentMove != MoveId.None ||
                f.transform.position.y > .045f || f.DarkIncarnationReviveTicks > 0)
            {
                return;
            }

            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            bool forwardOrDown = (shX * f.Facing > 0f) || shV < 0;
            bool mortalDraw = forwardOrDown && (f.Energy >= SF4CourtTempo.MortalDrawEnergyCost || i == 1);
            if (mortalDraw)
            {
                if (i == 0) f.Energy = Mathf.Max(0, f.Energy - SF4CourtTempo.MortalDrawEnergyCost);
                MoveId mdMove = f.Hero switch
                {
                    HeroId.WuYong => MoveId.ShogunFierce,
                    HeroId.XuXiao => MoveId.LegionShadowForward,
                    HeroId.SunDeng => MoveId.MonkeyHeavenlyPillar,
                    _ => MoveId.EmperorBeastLunge
                };
                StartMove(i, f, mdMove);
                f.IsCombatArtActive = true;
                // Enemy thrust arts carry the crimson Perilous「危」sign so the player can Mikiri Counter!
                if (i == 1 && (f.Hero == HeroId.WuYong || f.Hero == HeroId.XuXiao))
                {
                    SetPerilous(i, f, PerilousKind.Thrust, pan);
                }
                else
                {
                    Color mdCol = new Color(1.00f, 0.24f, 0.14f, 1f);
                    vfxPool?.SpawnInkCleaveBurst(f.transform.position + Vector3.up * 1.1f, f.Facing >= 0f ? -18f : 198f, 1.85f, mdCol);
                    SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.94f, pan, 0.92f);
                    ShowCallout("秘传 · 不死斩！", 0.85f);
                }
                hudDirty = true;
            }
            else if (f.CatchCooldown == 0)
            {
                // Neutral Combat Art: 一文字 (Ichimonji / overhead posture cleave, restores own posture on contact).
                MoveId artMove = f.Hero switch
                {
                    HeroId.WuYong => MoveId.ShogunDespotism,
                    HeroId.XuXiao => MoveId.Heavy,
                    HeroId.SunDeng => MoveId.WeaponUp,
                    _ => MoveId.WeaponForward
                };
                f.CatchCooldown = 28;
                StartMove(i, f, artMove);
                f.IsCombatArtActive = true;
                vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), f.Facing, 0.85f);
                SF4NativeBridge.Instance?.EmitSound("heavySwing", 0.88f, pan, 0.95f);
                ShowCallout("流派 · 一文字！", 0.68f);
                hudDirty = true;
            }
        }

        private void SetPerilous(int idx, SF4FighterController f, PerilousKind kind, float pan)
        {
            if (f == null || kind == PerilousKind.None) return;
            f.ActivePerilous = kind;
            if (idx == 1) p2PerilousSeq++;
            Vector3 warnPt = f.transform.position + new Vector3(f.Facing * 0.45f, 1.25f, 0f);
            vfxPool?.SpawnUnblockableGlint(warnPt);
            SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 1.0f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(2, 0.90f);
            hudDirty = true;
        }

        private bool IsPerilousCounterable(SF4FighterController opp, PerilousKind kind, float maxDist)
        {
            if (opp == null || opp.ActivePerilous != kind || opp.CurrentMove == MoveId.None || opp.StunTicks > 0) return false;
            var d = SF4HeroCatalog.FrameData(opp.Hero, opp.CurrentMove, opp.IsBeastForm, opp.MoveChargeTicks);
            return opp.MoveAge >= Mathf.Max(2, d.startup - 10) && opp.MoveAge < d.startup + d.active;
        }

        private bool TryTriggerMikiri(int idx, SF4FighterController f, SF4FighterController opp)
        {
            if (!CourtActive || f == null || opp == null) return false;
            float dist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);
            if (dist > 2.45f || !IsPerilousCounterable(opp, PerilousKind.Thrust, 2.45f)) return false;
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            // Snap cleanly to blade-pin distance!
            float targetX = Mathf.Clamp(opp.transform.position.x - f.Facing * 1.02f, -ArenaHalfWidth + 0.2f, ArenaHalfWidth - 0.2f);
            f.SnapSimPosition(new Vector3(targetX, 0f, 0f));
            f.CurrentMove = MoveId.None;
            f.MoveAge = f.MoveHitsLanded = 0;
            f.InvulnTicks = Mathf.Max(f.InvulnTicks, 14);
            f.RiposteWindowTicks = SF4CourtTempo.ReplyTicks;
            f.Energy = Mathf.Min(100, f.Energy + 22);
            f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 90);
            opp.ActivePerilous = PerilousKind.None;
            opp.IsCombatArtActive = false;
            opp.GuardMeter = Mathf.Max(0, opp.GuardMeter - SF4CourtTempo.MikiriPostureDamage);
            bool broken = opp.GuardMeter == 0;
            StopCourtSwing(1 - idx, broken ? SF4CourtTempo.BreakTicks : 26, broken ? 0.35f : 0.75f);
            if (broken)
            {
                opp.DizzyTicks = SF4CourtTempo.BreakTicks;
                opp.GuardMeter = 420;
                if (idx == 0) courtBreaks++;
            }
            if (idx == 0)
            {
                parryCountP1++;
                courtDeflects++;
                courtPrecise++;
                deflectStreak[0]++;
                deflectStreakIdleTicks[0] = 0;
            }
            Vector3 pinPt = opp.transform.position + new Vector3(-f.Facing * 0.48f, 0.92f, 0f);
            Color gold = new Color(3.4f, 2.2f, 0.55f, 1f);
            hitStopTicks = 8;
            hitStopAttackerIdx = -1;
            hitFeel?.TriggerStarkFrame(f.Facing, 0.26f);
            hitFeel?.TriggerDramaticFocus(pinPt, 0.34f, 0.30f, 1.45f, 0.14f, 0.44f, gold, 0.80f);
            vfxPool?.SpawnParryBurst(pinPt);
            vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), f.Facing, 1.15f);
            stageAtmosphere?.TriggerImpactLight(pinPt, gold, 9.2f, 0.22f);
            SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.92f, pan, 1.18f);
            SF4NativeBridge.Instance?.ScheduleSound("perfectParryRing", 0.94f, pan, 1.12f, 0.045f);
            SF4NativeBridge.Instance?.EmitHaptic(4, 1.0f);
            ShowCallout("看破 · 踩刀！", 0.95f);
            AddMartialStyle20(idx, MoveId.None, 320, true);
            hudDirty = true;
            return true;
        }

        private bool TryTriggerJumpStomp(int idx, SF4FighterController f, SF4FighterController opp)
        {
            if (!CourtActive || f == null || opp == null || f.transform.position.y < 0.16f) return false;
            float dist = Mathf.Abs(opp.transform.position.x - f.transform.position.x);
            if (dist > 1.85f || !IsPerilousCounterable(opp, PerilousKind.Sweep, 1.85f)) return false;
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            f.Velocity = new Vector3(-f.Facing * 1.4f, 5.4f, 0f);
            f.InvulnTicks = Mathf.Max(f.InvulnTicks, 12);
            f.RiposteWindowTicks = SF4CourtTempo.ReplyTicks;
            f.Energy = Mathf.Min(100, f.Energy + 18);
            opp.ActivePerilous = PerilousKind.None;
            opp.GuardMeter = Mathf.Max(0, opp.GuardMeter - SF4CourtTempo.JumpStompPostureDamage);
            bool broken = opp.GuardMeter == 0;
            StopCourtSwing(1 - idx, broken ? SF4CourtTempo.BreakTicks : 28, 0.45f);
            if (broken)
            {
                opp.DizzyTicks = SF4CourtTempo.BreakTicks;
                opp.GuardMeter = 420;
                if (idx == 0) courtBreaks++;
            }
            if (idx == 0) { courtDeflects++; deflectStreak[0]++; deflectStreakIdleTicks[0] = 0; }
            Vector3 headPt = opp.HeadTransform != null ? opp.HeadTransform.position : opp.transform.position + Vector3.up * 1.55f;
            Color stompGold = new Color(3.0f, 1.85f, 0.45f, 1f);
            hitStopTicks = 6;
            hitStopAttackerIdx = -1;
            vfxPool?.SpawnStateRing(headPt, stompGold, 0.22f, 1.55f, 0.28f);
            vfxPool?.SpawnParryBurst(headPt);
            stageAtmosphere?.TriggerImpactLight(headPt, stompGold, 7.6f, 0.18f);
            SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.90f, pan, 1.15f);
            SF4NativeBridge.Instance?.EmitHaptic(7, 0.95f);
            ShowCallout("踏首 · 破势！", 0.90f);
            AddMartialStyle20(idx, MoveId.KickDown, 280, true);
            hudDirty = true;
            return true;
        }

        private bool CatchWindow(int side)
        {
            var f = fighters[side];
            if (CourtActive)
                return f.CatchTicks > 0 && (f.StrongCatch || f.CatchCooldown <= 63) && f.StunTicks == 0
                    && (fighters[1-side].transform.position.x - f.transform.position.x)*f.Facing > 0f;
            return config.enable20ClashBind && f.Hero == HeroId.WuYong
                && f.StunTicks == 0 && f.Health > 0 && !f.IsGrappleVictim
                && f.CurrentMove == MoveId.ShogunDespotism && f.MoveAge >= 4 && f.MoveAge < 18
                && (fighters[1-side].transform.position.x - f.transform.position.x) * f.Facing > 0f;
        }

        // The early-thaw attacker index is unset on a normal light cut.
        // Use the actual hit confirm, shared by the runtime and fixed-tick
        // renderer. A parry, blade crossing or blocked cut is not a hit here.
        private bool LandedWuCut(int side)
        {
            var f = fighters[side];
            return hitStopTicks > 0 && CourtActive && f.Hero == HeroId.WuYong &&
                f.MoveConnected && f.MoveHitsLanded > 0 && !moveBlockedLast[side] &&
                !f.IsGuarding && ActiveBlade(side);
        }

        private bool ActiveBlade(int side)
        {
            var f = fighters[side];
            if (f.StunTicks > 0 || f.Health <= 0 || f.IsGrappleVictim) return false;
            // The current Liu rig uses the hand as its end effector; do not ring steel on bare fists.
            if (!CourtActive && f.Hero == HeroId.LiuQuanwei) return false;
            switch (f.CurrentMove)
            {
                case MoveId.Jab: case MoveId.Cross: case MoveId.Finisher: case MoveId.Heavy:
                case MoveId.WeaponForward: case MoveId.WeaponUp: case MoveId.WeaponBack: case MoveId.WeaponDown:
                case MoveId.ShogunDespotism: case MoveId.ShogunFierce: break;
                default: return false;
            }
            var data = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
            return f.MoveAge >= data.startup && f.MoveAge < data.startup + data.active;
        }

        private void StepSimulation60HzInternal(FighterInputState p1Input, FighterInputState p2Input)
        {
            tickCount++;
            if (hitStopTicks > 0)
            {
                StepHitStopTick(p1Input, p2Input);
                return;
            }
            simTickCount++;
            if (!CourtActive && simTickCount == 1 && !IsTrainingSandbox && roundNumber == 1
                && !CourtActive && (config.standoffEnabled || config.riftBoss) && !standoffActive && standoffPhase == 0)
            {
                BeginStandoffDuel();
            }
            if (standoffActive)
            {
                fighters[0].CapturePrevSimPosition();
                fighters[1].CapturePrevSimPosition();
                StepStandoffDuel(p1Input);
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                return;
            }
            if (!CourtActive) StepPendingPhantomSlash();
            if (!stances20Initialized)
            {
                stances20Initialized = true;
                dualStance20.ConfigureFighter(0, fighters[0].Hero, config.p1Variant20);
                dualStance20.ConfigureFighter(1, fighters[1].Hero, config.p2Variant20);
                if (config.ghostProfilePacked > 0) neuralGhost20.LoadGhostCode(config.ghostProfilePacked);
            }
            dualStance20.StepTick(0);
            dualStance20.StepTick(1);
            float minHpRatio = Mathf.Min(
                (float)fighters[0].Health / Mathf.Max(1, fighters[0].MaxHealth),
                (float)fighters[1].Health / Mathf.Max(1, fighters[1].MaxHealth));
            ArenaWeatherAct prevAct = dynamicWeather20.CurrentAct;
            dynamicWeather20.EvaluateAct(RoundNumber, config.EffectiveRoundsToWin, wins[0], wins[1], minHpRatio);
            if (dynamicWeather20.CurrentAct != prevAct) hudDirty = true;
            if (dynamicWeather20.StepWeatherTick(FixedDt))
            {
                stageAtmosphere?.TriggerImpactLight(Vector3.up * 2.4f, dynamicWeather20.AmbientSkyTint * 1.6f, 6.2f, 0.24f);
                SF4NativeBridge.Instance?.EmitSound("koFinishBoom", 0.34f, 0f, 0.72f);
            }
            stageAtmosphere?.ApplyDynamicWeather(
                dynamicWeather20.CurrentAct,
                dynamicWeather20.WetFloorSpecular,
                dynamicWeather20.AmbientSkyTint,
                dynamicWeather20.ThunderFlashIntensity,
                FixedDt);
            for (int bi = 0; bi < 2; bi++)
            {
                if (bladeClash20.StepTorsoImpulseAndBattleWear(bi, fighters[bi].Health, fighters[bi].MaxHealth, FixedDt))
                {
                    if (!CourtActive) ShowCallout(bi == 0 ? "护甲战损·背水一战！" : "敌甲崩裂！", 0.75f);
                }
                fighters[bi].SetHitPoseImpulse20(bladeClash20.GetTorsoPitchDeg(bi), bladeClash20.GetTorsoYawTwistDeg(bi));
                // The two-stance variant, puppet, glide and aura belong to legacy modes.
                if (CourtActive) continue;
                if (dualStance20.HasPuppetAnchor(bi) && simTickCount % 20 == 0)
                    vfxPool?.SpawnStateRing(new Vector3(dualStance20.GetPuppetAnchorX(bi), 0.05f, 0f), new Color(0.35f, 2.1f, 2.8f, 1f), 0.24f, 0.95f, 0.30f);
                var m20 = dualStance20.GetCurrentModifiers(bi, fighters[bi].Health, fighters[bi].MaxHealth);
                FighterInputState curIn20 = bi == 0 ? p1Input : p2Input;
                if (m20.hasAirUmbrellaGlide && fighters[bi].transform.position.y > 0.24f && fighters[bi].Velocity.y < -0.45f && curIn20.vertical > 0)
                    fighters[bi].Velocity = new Vector3(fighters[bi].Velocity.x, Mathf.Max(fighters[bi].Velocity.y, -1.85f), 0f);
                if (!bladeClash20.IsClashBindActive && curIn20.vertical < 0 && curIn20.assistHeld && curIn20.kickPressed)
                {
                    int gm20 = fighters[bi].GuardMeter;
                    if (dualStance20.TryTriggerStanceMorph(bi, ref gm20, fighters[bi].transform.position.x, (int)fighters[bi].Facing, out string smMsg))
                    {
                        fighters[bi].GuardMeter = gm20;
                        if (fighters[bi].CurrentMove != MoveId.None && fighters[bi].MoveConnected) fighters[bi].CurrentMove = MoveId.None;
                        AddMartialStyle20(bi, MoveId.None, 210, true);
                        ShowCallout(smMsg, 0.85f);
                        hudDirty = true;
                    }
                    
                }
                visualRigs20[bi].UpdateTick(fighters[bi], dualStance20.GetArchetype(bi), dualStance20.GetActiveStance(bi), m20.hasHeavyGuardPoint && fighters[bi].CurrentMove != MoveId.None, dualStance20.HasPuppetAnchor(bi), dualStance20.GetPuppetAnchorX(bi), fighters[1 - bi].transform.position.x, fighters[bi].transform.position.y > 0.16f, vfxPool);
            }
            styleIdleDecayTicks20++; if (styleIdleDecayTicks20 > 210 && simTickCount % 15 == 0 && stylePoints20[0] > 0) { stylePoints20[0] = Mathf.Max(0, stylePoints20[0] - 12); hudDirty = true; }
            if (replayTakeover20.IsTakeoverActive)
            {
                p2Input = replayTakeover20.StepTakeoverOpponentInput();
            }
            else
            {
                var snap20 = new SF4RollbackWorldSnap
                {
                    frame = simTickCount,
                    hitStopTicks = hitStopTicks,
                    p1 = new SF4RollbackFighterSnap { posX = fighters[0].transform.position.x, posY = fighters[0].transform.position.y, hp = fighters[0].Health, posture = fighters[0].GuardMeter },
                    p2 = new SF4RollbackFighterSnap { posX = fighters[1].transform.position.x, posY = fighters[1].transform.position.y, hp = fighters[1].Health, posture = fighters[1].GuardMeter }
                };
                replayTakeover20.RecordTick(in p1Input, in p2Input, in snap20, false);
            }
            neuralGhost20.ObserveHumanTick(
                in p1Input,
                (int)fighters[0].Facing,
                Mathf.Abs(fighters[1].transform.position.x - fighters[0].transform.position.x),
                fighters[1].CurrentMove != MoveId.None,
                Mathf.Abs(fighters[1].transform.position.x) >= ArenaHalfWidth - 0.95f);

            if (config.enable20ClashBind && bladeClash20.IsClashBindActive)
            {
                // Hold the intersecting weapon poses and MoveAge. A buffer TTL is not a second tap.
                actionBuffers[0].ClearOneShots();
                actionBuffers[1].ClearOneShots();
                int phase = bladeClash20.Phase;
                if (phase == SF4BladeClashDirector.Accent - 1)
                {
                    var gold = new Color(3.4f, 2.3f, 0.85f, 1f);
                    vfxPool?.SpawnSparkImpact(bladeClash20.BindMidpoint, gold, 1.05f, 0.18f, heavy: false);
                    stageAtmosphere?.TriggerImpactLight(bladeClash20.BindMidpoint, gold, 6.2f, 0.08f);
                    SF4NativeBridge.Instance?.EmitHaptic(9, 0.58f);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.52f, 0f, 1.22f);
                }
                var cRes = bladeClash20.StepClashBind(in p1Input, in p2Input, fighters[0].GuardMeter, fighters[1].GuardMeter);
                hudDirty = true;
                if (phase == SF4BladeClashDirector.BeatTicks - 1 && bladeClash20.LastBeatWinner >= 0)
                {
                    int winner = bladeClash20.LastBeatWinner;
                    stageAtmosphere?.TriggerBladeWindImpulse(bladeClash20.BindMidpoint, fighters[winner].Facing, .48f);
                    SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.52f, 0f, winner == 0 ? 1.28f : .82f);
                }
                if (cRes.resolved)
                {
                    int catcher = cRes.winnerIdx >= 0 && CatchWindow(cRes.winnerIdx) ? cRes.winnerIdx : -1;
                    for (int i = 0; i < 2; i++)
                    {
                        fighters[i].IsGuarding = false;
                        fighters[i].CurrentMove = MoveId.None;
                        fighters[i].MoveAge = 0;
                        fighters[i].MoveHitsLanded = 0;
                        fighters[i].MoveConnected = false;
                        fighters[i].QueuedNextCombo = false;
                        fighters[i].MoveChargeTicks = 0;
                        fighters[i].Velocity = Vector3.zero;
                    }
                    if (catcher >= 0 && cRes.winnerIdx == catcher)
                    {
                        fighters[catcher].Energy = Mathf.Min(100, fighters[catcher].Energy + 14);
                        vfxPool?.SpawnStateRing(bladeClash20.BindMidpoint, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.6f, .18f, 1.10f, .30f);
                    }
                    if (cRes.winnerIdx >= 0)
                    {
                        int loseIdx = 1 - cRes.winnerIdx;
                        fighters[cRes.winnerIdx].GuardMeter = Mathf.Max(0, fighters[cRes.winnerIdx].GuardMeter - cRes.postureCostWinner);
                        fighters[loseIdx].Velocity = new Vector3(-fighters[loseIdx].Facing * 2.4f, 0f, 0f);
                        bladeClash20.TriggerHitPoseImpulse(loseIdx, (int)fighters[cRes.winnerIdx].Facing, false, false, true);
                        fighters[loseIdx].StunTicks = cRes.bonusStunTicks;
                        fighters[loseIdx].StunInitialTicks = cRes.bonusStunTicks;
                        SF4NativeBridge.Instance?.EmitHaptic(3, 1.0f);
                        stageAtmosphere?.TriggerBladeWindImpulse(bladeClash20.BindMidpoint, fighters[cRes.winnerIdx].Facing, 1.25f);
                        AddMartialStyle20(cRes.winnerIdx, MoveId.None, 280, true); hudDirty = true;
                    }
                    else
                    {
                        fighters[0].Velocity = new Vector3(-(int)fighters[0].Facing * 2.8f, 0f, 0f);
                        fighters[1].Velocity = new Vector3(-(int)fighters[1].Facing * 2.8f, 0f, 0f);
                    }
                    if (!string.IsNullOrEmpty(cRes.calloutZh)) ShowCallout(cRes.calloutZh, 0.85f);
                }
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                return;
            }
            if (vampiricGuardCdTicks > 0) vampiricGuardCdTicks--;

            // Practice Dojo & Tutorial: infinite round clock + 3s idle health/guard reset (+ optional auto-shadow)
            if (IsTrainingSandbox)
            {
                if (fighters[0].StunTicks == 0 && fighters[1].StunTicks == 0
                    && fighters[0].KnockdownTicks == 0 && fighters[1].KnockdownTicks == 0
                    && !AnyChoreographyActive)
                {
                    practiceIdleHealTicks++;
                    if (practiceAutoShadow && practiceIdleHealTicks >= 90 && fighters[0].Energy < 100)
                    {
                        fighters[0].Energy = 100;
                        hudDirty = true;
                    }
                    if (practiceIdleHealTicks >= 180)
                    {
                        for (int i = 0; i < 2; i++)
                        {
                            if (fighters[i].Health < fighters[i].MaxHealth)
                                fighters[i].Health = Mathf.Min(fighters[i].MaxHealth, fighters[i].Health + 180);
                            if (fighters[i].GuardMeter < 1000)
                                fighters[i].GuardMeter = Mathf.Min(1000, fighters[i].GuardMeter + 40);
                        }
                        if (config.comboTrialId == 1 && comboCount[0] == 0 && comboTrialStep < 3) comboTrialStep = 0;
                    }
                }
                else
                {
                    practiceIdleHealTicks = 0;
                }
            }
            else if (!AnyChoreographyActive && clashStandoffTicks == 0 && !koSequenceActive && !matchOver)
            {
                // 99-second SF4 Round Countdown Timer (pauses during locked throw/impale/KO cinematics!)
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

            // Step active locked cinematic choreographies (Wu Yong Impale-Flip, 3-Stage Throws, Xu Xiao Chain Whip-Slam, 拼刀拉锯)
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
            if (clashStandoffTicks > 0)
            {
                StepClashStandoff(p1Input, p2Input);
                fighters[0].CommitSimPosition();
                fighters[1].CommitSimPosition();
                return;
            }

            if (CourtActive)
            {
                ReadCatch(0,ref p1Input);
                ReadCatch(1,ref p2Input);
            }
            StepFighter(0, p1Input);
            StepFighter(1, p2Input);
            ResolveBodyPushback();

            // Step persistent 3D combat props (Oni-Kabuto Retainer AI, 26-Link Bezier Chain, Monkey Pillar, Shadow Kunai, Warhorse Charge)
            propsDirector?.StepCombatProps60Hz(
                fighters,
                tickCount,
                vfxPool,
                onRetainerHit: cachedRetainerHitCb,
                onShadowDartHit: cachedShadowDartHitCb,
                suppressPropHits: CourtActive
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
                    if (fi.MoveAge >= d.startup && fi.MoveAge < d.startup + d.active || CatchWindow(i))
                    {
                        fi.DriveActiveMoveClip(0f);
                    }
                }
            }
            if (!CourtActive && config.enable20ClashBind)
            {
                bool strike0 = ActiveBlade(0), strike1 = ActiveBlade(1);
                bool w0 = strike0 || (strike1 && CatchWindow(0));
                bool w1 = strike1 || (strike0 && CatchWindow(1));
                fighters[0].SampleDisplayBlade(out Vector3 bladeBase0, out Vector3 bladeTip0);
                fighters[1].SampleDisplayBlade(out Vector3 bladeBase1, out Vector3 bladeTip1);
                if (bladeClash20.TryDetectWeaponClashSegments(
                    bladeBase0, bladeTip0, w0,
                    bladeBase1, bladeTip1, w1,
                    out Vector3 clashPt20))
                {
                    hitStopAttackerIdx = -1;
                    actionBuffers[0].ClearOneShots();
                    actionBuffers[1].ClearOneShots();
                    hitStopTicks = 4;
                    vfxPool?.SpawnParryBurst(clashPt20);
                    SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.96f, 0f, 1.18f);
                    SF4NativeBridge.Instance?.EmitHaptic(11, 0.95f);
                    ShowCallout("听锋 · 金线合拢时出手", 0.52f);
                    hitFeel?.TriggerDramaticFocus(clashPt20, 0.35f, 0.30f, 1.48f, 0.14f, 0.48f, new Color(1.0f, 0.80f, 0.28f, 1f), 0.84f); hudDirty = true;
                    fighters[0].CommitSimPosition();
                    fighters[1].CommitSimPosition();
                    return;
                }
            }
            
            // Use single unified clash system: skip legacy mash standoff when 2.0 Clash Bind is enabled
            if (config.enable20ClashBind || !TryResolveBladeClash())
            {
                ResolveStrikesSymmetric();
            }

            if (frameMeter20.Enabled)
            {
                RecordFrameMeterTick();
            }

            fighters[0].CommitSimPosition();
            fighters[1].CommitSimPosition();
        }

        private void RecordFrameMeterTick()
        {
            FrameCellKind k0 = ClassifyFrameCell(0, out int b0);
            FrameCellKind k1 = ClassifyFrameCell(1, out int b1);
            frameMeter20.RecordTick(k0, k1, b0, b1);
        }

        private FrameCellKind ClassifyFrameCell(int idx, out int busyTicks)
        {
            var f = fighters[idx];
            busyTicks = 0;
            if (f == null) return FrameCellKind.Idle;
            if (f.IsGuarding && f.ParryWindowTicks > 0 && fixedCounterArmed[idx])
            {
                busyTicks = f.ParryWindowTicks;
                return FrameCellKind.ParryWindow;
            }
            if (f.StunTicks > 0 || f.KnockdownTicks > 0)
            {
                busyTicks = Mathf.Max(f.StunTicks, f.KnockdownTicks);
                return FrameCellKind.HitOrBlockStun;
            }
            if (f.CurrentMove != MoveId.None)
            {
                var d = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
                busyTicks = Mathf.Max(0, d.TotalDuration - f.MoveAge);
                if (!CourtActive && (riftImpactArmed[idx] || f.IsHyperArmored)) return FrameCellKind.ArmorOrImpact;
                if (f.MoveAge < d.startup) return FrameCellKind.Startup;
                if (f.MoveAge < d.startup + d.active) return FrameCellKind.Active;
                return FrameCellKind.Recovery;
            }
            return FrameCellKind.Idle;
        }

        /// <summary>Plan C 0.35s Blade Clash Standoff (拼刀拉锯): both sides mash weapon/kick to overpower the opponent.</summary>
        private void StepClashStandoff(FighterInputState p1Input, FighterInputState p2Input)
        {
            var a = fighters[0];
            var b = fighters[1];
            Color clashGold = new Color(3.2f, 2.2f, 0.85f, 1f);

            if (p1Input.weaponPressed || p1Input.kickPressed)
            {
                a.ClashMashCount++;
                actionBuffers[0].weaponTTL = 0;
                actionBuffers[0].kickTTL = 0;
                vfxPool?.SpawnSparkImpact(clashStandoffPoint, clashGold, 1.05f, 0.20f, false, new Vector3(a.Facing, 0.25f, 0f));
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.72f, 0f, 1.10f + Mathf.Min(0.25f, a.ClashMashCount * 0.04f));
                SF4NativeBridge.Instance?.EmitHaptic(0, 0.65f);
            }
            if (p2Input.weaponPressed || p2Input.kickPressed)
            {
                b.ClashMashCount++;
                actionBuffers[1].weaponTTL = 0;
                actionBuffers[1].kickTTL = 0;
                vfxPool?.SpawnSparkImpact(clashStandoffPoint, clashGold, 1.05f, 0.20f, false, new Vector3(b.Facing, 0.25f, 0f));
            }
            if ((clashStandoffTicks % 5) == 0)
            {
                vfxPool?.SpawnSparkImpact(clashStandoffPoint, clashGold, 0.90f, 0.18f, false, Vector3.up * 0.4f);
            }

            clashStandoffTicks--;
            if (clashStandoffTicks > 0) return;

            int winner = a.ClashMashCount > b.ClashMashCount ? 0 : (b.ClashMashCount > a.ClashMashCount ? 1 : -1);
            if (winner >= 0)
            {
                var w = fighters[winner];
                var l = fighters[1 - winner];
                w.Velocity = new Vector3(-w.Facing * 2.2f, 0f, 0f);
                w.Energy = Mathf.Min(100, w.Energy + 14);
                l.Velocity = new Vector3(-l.Facing * 6.4f, 0f, 0f);
                l.StunTicks = 24;
                l.StunInitialTicks = 24;
                l.TriggerHitRecoil(w.Facing, heavy: true);
                hitStopTicks = 6;
                hitStopAttackerIdx = winner;
                hitFeel?.TriggerStarkFrame(w.Facing, 0.10f);
                hitFeel?.TriggerImpact(new Vector2(w.Facing, 0.15f), true, true, edgeTint: clashGold);
                vfxPool?.SpawnBladeClashExplosion(clashStandoffPoint);
                vfxPool?.SpawnAfterimage(w.PrimaryBodySkinnedMesh, clashGold, 0.22f);
                SF4NativeBridge.Instance?.EmitSound("criticalHit", 0.92f, 0f, 1.08f);
                SF4NativeBridge.Instance?.EmitHaptic(6, 0.96f);
                ShowCallout("拼 刀 胜！", 0.80f);
            }
            else
            {
                a.Velocity = new Vector3(-a.Facing * 5.4f, 0f, 0f);
                b.Velocity = new Vector3(-b.Facing * 5.4f, 0f, 0f);
                hitStopTicks = 5;
                hitStopAttackerIdx = -1;
                vfxPool?.SpawnBladeClashExplosion(clashStandoffPoint);
                SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.92f, 0f);
                ShowCallout("拼 刀！", 0.72f);
            }
            a.ClashMashCount = 0;
            b.ClashMashCount = 0;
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
            hitStopTicks = Mathf.Max(hitStopTicks, 8);
            Color cyan = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
            Vector3 latchPt = def.transform.position + Vector3.up * 1.10f;
            stageAtmosphere?.TriggerImpactLight(latchPt, cyan * 1.6f, 7.5f, 0.18f);
            hitFeel?.TriggerDramaticFocus(latchPt, 0.34f, 0.32f, 1.4f, 0.14f, 0.56f, cyan, 0.62f);
            ShowCallout(isFierceShadow ? "恶鬼贯穿抛摔！" : "贯穿抛摔！", 0.90f);
        }

        private void StepImpaleChoreography()
        {
            var atk = fighters[impaleChoreo.atkIdx];
            var def = fighters[impaleChoreo.defIdx];
            float dir = impaleChoreo.origFacing;
            int t = impaleChoreo.tick++;
            float pan = Mathf.Clamp(atk.transform.position.x / 4.0f, -0.7f, 0.7f);
            Color cyan = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);

            // Smoothly shift Wu Yong inward if needed so opposite-side landing never clips outside arena
            Vector3 ap = atk.transform.position;
            ap.x = Mathf.Lerp(ap.x, impaleChoreo.atkFinalX, 0.25f);
            atk.transform.position = ap;
            atk.MoveAge = Mathf.Min(atk.MoveAge + 1, 52);
            atk.SetAttackerChoreoPose(1, Mathf.Clamp01(t / 23f));

            if (t <= 9)
            {
                // Phase 1: Skewered on Wu Yong's Odachi tip!
                float liftU = t / 9f;
                Vector3 skewerPos = new Vector3(
                    Mathf.Clamp(ap.x + dir * Mathf.Lerp(1.12f, 0.92f, liftU), -ArenaHalfWidth, ArenaHalfWidth),
                    Mathf.Lerp(0.88f, 1.34f, liftU),
                    0f);
                def.SetGrappleVictimPose(skewerPos, Mathf.Lerp(-12f, -38f, liftU));
                if (t == 1 || t == 5 || t == 8)
                {
                    vfxPool?.SpawnSparkImpact(skewerPos + Vector3.up * 0.2f, cyan * 1.45f, t == 1 ? 1.55f : 1.05f, 0.28f, t == 1, new Vector3(dir, 0.35f, 0f));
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
                    vfxPool?.SpawnSlashGash(new Vector3(curX, curY + 0.15f, 0f), dir > 0f ? 35f : -35f, cyan * 1.55f, 1.85f, 0.30f, 0.22f);
                    SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.92f, pan, 1.06f);
                }
            }
            else
            {
                // Phase 3: Violent Opposite-Side Ground Slam + Facing Swap + Real Knockdown!
                impaleChoreo.active = false;
                atk.ClearAttackerChoreoPose();
                def.ClearGrappleVictimPose();
                def.SnapSimPosition(new Vector3(impaleChoreo.targetLandX, 0.02f, 0f));
                atk.Facing = -dir;
                def.Facing = dir;

                float scale = ComboScaleTable[Mathf.Clamp(comboCount[impaleChoreo.atkIdx], 0, ComboScaleTable.Length - 1)];
                int slamDmg = Mathf.Max(90, Mathf.RoundToInt((impaleChoreo.isFierceShadow ? 320 : 225) * scale));
                def.Health = Mathf.Max(0, def.Health - slamDmg);
                def.StunTicks = 0;
                def.StunInitialTicks = 0;
                def.KnockdownTicks = 60;
                def.KnockdownInitialTicks = 60;
                def.KnockdownBouncePending = true;
                def.Velocity = new Vector3(-dir * 4.4f, 3.35f, 0f);
                def.TriggerHitRecoil(-dir, heavy: true, highHit: false, lowHit: false);
                def.TriggerRagdollKnockdown(def.Velocity, -dir, lowSweep: false, heavySlam: true);

                Vector3 slamPt = new Vector3(impaleChoreo.targetLandX, 0.25f, 0f);
                BroadcastClothShockwave(slamPt, 12.5f);
                if (impaleChoreo.isFierceShadow)
                {
                    int heal = Mathf.RoundToInt(slamDmg * 0.25f);
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                    RecordHealPopup(impaleChoreo.atkIdx, heal);
                    vfxPool?.SpawnLifestealMotes(slamPt + Vector3.up * 0.35f, atk.transform.position + Vector3.up * 1.15f, cyan * 1.5f);
                }
                comboCount[impaleChoreo.atkIdx]++;
                comboDamage[impaleChoreo.atkIdx] += slamDmg;
                if (impaleChoreo.atkIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];

                hitStopTicks = 9;
                hitFeel?.TriggerImpact(new Vector2(-dir, -0.55f), true, impaleChoreo.isFierceShadow, edgeTint: cyan);
                hitFeel?.TriggerDramaticFocus(slamPt, 0.34f, 0.34f, 1.5f, 0.14f, 0.52f, cyan, 0.72f);
                stageAtmosphere?.TriggerImpactLight(slamPt, cyan * 1.8f, 8.5f, 0.18f);
                vfxPool?.SpawnGroundFissure(new Vector3(impaleChoreo.targetLandX, 0f, 0f), -dir, cyan, 1.25f, 1.55f);
                vfxPool?.SpawnGroundImpactDust(slamPt, cyan, 1.32f, spawnCrater: true);
                vfxPool?.SpawnStoneDebris(new Vector3(impaleChoreo.targetLandX, 0.04f, 0f), -dir, 12, 1.05f);
                vfxPool?.SpawnSparkImpact(slamPt + Vector3.up * 0.25f, cyan * 1.5f, 1.75f, 0.36f, true, new Vector3(-dir, 0.45f, 0f));
                RecordHitPopup(impaleChoreo.defIdx, slamDmg, kind: impaleChoreo.isFierceShadow ? 3 : 1, slamPt + Vector3.up * 0.4f);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.84f, pan, 0.94f);
                SF4NativeBridge.Instance?.EmitHaptic(6, 0.98f); // critClashDoublePulse!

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
            float pan = Mathf.Clamp(atkX / 4.0f, -0.7f, 0.7f);
            SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.82f, pan, 0.92f);
            SF4NativeBridge.Instance?.EmitHaptic(0, 0.48f);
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
                    atk.Velocity = new Vector3(-dir * 5.6f, 0f, 0f);
                    def.Velocity = new Vector3(dir * 5.6f, 0f, 0f);
                    hitStopTicks = 7;
                    Vector3 mid = (atk.transform.position + def.transform.position) * 0.5f + Vector3.up * 1.1f;
                    Color techCyan = new Color(0.85f, 1.95f, 2.85f, 1f);
                    vfxPool?.SpawnParryBurst(mid);
                    stageAtmosphere?.TriggerImpactLight(mid, techCyan, 6.5f, 0.14f);
                    hitFeel?.TriggerDramaticFocus(mid, 0.26f, 0.22f, 1.0f, 0.10f, 0.58f, techCyan, 0.58f);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(6, 0.90f); // critClashDoublePulse!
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
                if (t == 12)
                {
                    SF4NativeBridge.Instance?.EmitSound("vocalEffortLight", 0.78f, pan);
                }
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
            def.KnockdownTicks = 58;
            def.KnockdownInitialTicks = 58;
            def.KnockdownBouncePending = true;
            def.Velocity = new Vector3(slamDir * 4.5f, 3.45f, 0f);
            def.TriggerHitRecoil(slamDir, heavy: true);
            def.TriggerRagdollKnockdown(def.Velocity, slamDir, lowSweep: false, heavySlam: true);

            atk.Energy = Mathf.Min(100, atk.Energy + 18);
            def.Energy = Mathf.Min(100, def.Energy + 14);
            comboCount[throwChoreo.atkIdx]++;
            comboDamage[throwChoreo.atkIdx] += slamDmg;
            if (throwChoreo.atkIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];

            Color slamCol = new Color(2.4f, 1.55f, 0.42f, 1f);
            Vector3 slamPt = new Vector3(throwChoreo.targetLandX, 0.22f, 0f);
            BroadcastClothShockwave(slamPt, 11.5f);
            hitStopTicks = 9;
            hitFeel?.TriggerImpact(new Vector2(slamDir, -0.55f), true, false, edgeTint: slamCol);
            hitFeel?.TriggerDramaticFocus(slamPt, 0.34f, 0.34f, 1.5f, 0.14f, 0.50f, slamCol, 0.72f);
            stageAtmosphere?.TriggerImpactLight(slamPt, slamCol, 8.2f, 0.18f);
            vfxPool?.SpawnGroundFissure(new Vector3(throwChoreo.targetLandX, 0f, 0f), slamDir, SF4HeroCatalog.SignatureHdrColor(atk.Hero), 1.22f, 1.50f);
            vfxPool?.SpawnGroundImpactDust(slamPt, SF4HeroCatalog.SignatureHdrColor(atk.Hero), 1.32f, spawnCrater: true);
            vfxPool?.SpawnStoneDebris(new Vector3(throwChoreo.targetLandX, 0.04f, 0f), slamDir, 12, 1.05f);
            vfxPool?.SpawnSparkImpact(slamPt + Vector3.up * 0.22f, slamCol, 1.70f, 0.36f, true, new Vector3(slamDir, 0.45f, 0f));
            RecordHitPopup(throwChoreo.defIdx, slamDmg, kind: 1, slamPt + Vector3.up * 0.4f);
            SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.98f, pan);
            SF4NativeBridge.Instance?.EmitSound("vocalHurt", 0.78f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(6, 0.98f); // critClashDoublePulse!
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
            hitStopTicks = Mathf.Max(hitStopTicks, 6);
            Color emberGold = new Color(2.25f, 0.85f, 0.22f, 1f);
            stageAtmosphere?.TriggerImpactLight(def.transform.position + Vector3.up * 1.1f, emberGold, 7.0f, 0.16f);
        }

        private void StepChainYankChoreography()
        {
            var atk = fighters[chainChoreo.atkIdx];
            var def = fighters[chainChoreo.defIdx];
            float dir = chainChoreo.origFacing;
            int t = chainChoreo.tick++;
            float pan = Mathf.Clamp(atk.transform.position.x / 4.0f, -0.7f, 0.7f);
            atk.MoveAge = Mathf.Min(atk.MoveAge + 1, 56);
            atk.SetAttackerChoreoPose(2, Mathf.Clamp01(t / 15f));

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
                if (t == 4)
                {
                    SF4NativeBridge.Instance?.EmitSound("legionChainRattle", 0.90f, pan, 1.08f);
                }
            }
            else
            {
                // Phase 4: Ground Slam + Guard Crush + Real Knockdown!
                chainChoreo.active = false;
                atk.ClearAttackerChoreoPose();
                def.ClearGrappleVictimPose();
                def.SnapSimPosition(new Vector3(chainChoreo.targetLandX, 0.02f, 0f));
                float scale = ComboScaleTable[Mathf.Clamp(comboCount[chainChoreo.atkIdx], 0, ComboScaleTable.Length - 1)];
                int slamDmg = Mathf.Max(80, Mathf.RoundToInt(180 * scale));
                def.Health = Mathf.Max(0, def.Health - slamDmg);
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - 240);
                def.StunTicks = 0;
                def.StunInitialTicks = 0;
                def.KnockdownTicks = 58;
                def.KnockdownInitialTicks = 58;
                def.KnockdownBouncePending = true;
                def.Velocity = new Vector3(dir * 3.8f, 3.25f, 0f);
                def.TriggerHitRecoil(dir, heavy: true);
                def.TriggerRagdollKnockdown(def.Velocity, dir, lowSweep: false, heavySlam: true);

                comboCount[chainChoreo.atkIdx]++;
                comboDamage[chainChoreo.atkIdx] += slamDmg;
                if (chainChoreo.atkIdx == 0 && comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];

                Color emberGold = new Color(2.25f, 0.85f, 0.22f, 1f);
                Vector3 slamPt = new Vector3(chainChoreo.targetLandX, 0.20f, 0f);
                BroadcastClothShockwave(slamPt, 11.0f);
                hitStopTicks = 9;
                hitFeel?.TriggerImpact(new Vector2(dir, -0.50f), true, false, edgeTint: emberGold);
                hitFeel?.TriggerDramaticFocus(slamPt, 0.32f, 0.30f, 1.4f, 0.12f, 0.54f, emberGold, 0.70f);
                stageAtmosphere?.TriggerImpactLight(slamPt, emberGold, 8.0f, 0.18f);
                vfxPool?.SpawnGroundFissure(new Vector3(chainChoreo.targetLandX, 0f, 0f), dir, emberGold, 1.20f, 1.45f);
                vfxPool?.SpawnGroundImpactDust(slamPt, emberGold, 1.28f, spawnCrater: true);
                vfxPool?.SpawnStoneDebris(new Vector3(chainChoreo.targetLandX, 0.04f, 0f), dir, 12, 1.0f);
                vfxPool?.SpawnSparkImpact(slamPt + Vector3.up * 0.22f, emberGold, 1.55f, 0.34f, true, new Vector3(dir, 0.45f, 0f));
                RecordHitPopup(chainChoreo.defIdx, slamDmg, kind: 3, slamPt + Vector3.up * 0.4f);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.72f, pan, 0.92f);
                SF4NativeBridge.Instance?.EmitHaptic(6, 0.95f); // critClashDoublePulse!
                ShowCallout("锁链重摔！", 0.85f);

                atk.CurrentMove = MoveId.None;
                atk.MoveAge = 0;
                atk.ChainFollowupTicks = 26; // Plan C: 3-way post-chain follow-up window (Weapon/Kick/Throw)
                CheckDefeatOrRevive(chainChoreo.atkIdx, chainChoreo.defIdx, pan);
            }
        }

        private void StepFighter(int idx, FighterInputState input)
        {
            var f = fighters[idx];
            // The first free input has already been sampled, so the choice
            // can close here even if the player elected to do nothing.
            if (f.StunTicks == 0) actionBuffers[idx].choosingAfterCrossing = false;
            // Legacy clients may send a separate Impact edge. In Court it is a
            // normal buffered heavy, with no armour charge or posture spend.
            if (CourtActive && input.impactPressed)
            {
                input.impactPressed = false;
                input.weaponHeldHeavy = true;
                actionBuffers[idx].heavyTTL = Mathf.Max(actionBuffers[idx].heavyTTL, actionBuffers[idx].impactTTL);
                actionBuffers[idx].impactTTL = 0;
            }
                if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || f.KnockdownTicks > 0) { fixedCounterArmed[idx] = false; neutralDeflectArmed[idx] = false; }
                if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || f.KnockdownTicks > 0 || f.IsMonkeyPerched || f.transform.position.y > 0.04f)
                {
                    groundWalkVelX[idx] = 0f;
                }
                if (f.CurrentMove == MoveId.None || f.StunTicks > 0 || f.KnockdownTicks > 0) { modernMoveScale[idx] = 1f; riftImpactArmed[idx] = false; riftArmorCharges[idx] = 0; wuJustFrameConsumed[idx] = false; }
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
            if (f.RiposteWindowTicks > 0) f.RiposteWindowTicks--;
            if (f.TechInputTicks > 0) f.TechInputTicks--;
            if (f.ChainFollowupTicks > 0) f.ChainFollowupTicks--;
            if (f.SwitchCancelCooldown > 0) f.SwitchCancelCooldown--;
            if (f.PerfectDodgeCooldown > 0) f.PerfectDodgeCooldown--;

            // Plan C: Guard push-slide boot sparks + dust & Guard-Break 气绝 dizzy head stars
            if (f.BlockSlideTicks > 0)
            {
                f.BlockSlideTicks--;
                if (f.transform.position.y <= 0.04f && Mathf.Abs(f.Velocity.x) > 0.8f && (f.BlockSlideTicks % 3) == 0)
                {
                    Vector3 footPt = new Vector3(f.transform.position.x, 0.04f, 0f);
                    vfxPool?.SpawnFootworkDust(footPt, -Mathf.Sign(f.Velocity.x), 0.72f);
                    vfxPool?.SpawnSparkImpact(footPt, new Color(2.4f, 1.85f, 0.90f, 1f), 0.55f, 0.14f, false, new Vector3(-Mathf.Sign(f.Velocity.x), 0.35f, 0f));
                }
            }
            if (f.DizzyTicks > 0)
            {
                f.DizzyTicks--;
                if ((f.DizzyTicks % 8) == 0)
                {
                    Vector3 headPt = f.HeadTransform != null ? f.HeadTransform.position + Vector3.up * 0.24f : f.transform.position + Vector3.up * 1.82f;
                    vfxPool?.SpawnRisingMotes(headPt, new Color(3.0f, 2.3f, 0.55f, 1f), 3, 0.22f, 0.75f);
                }
            }

            // Track fresh Guard / Back-pull edges UNCONDITIONALLY so holding Back across recovery never triggers phantom parries!
            bool holdingBack = input.moveX == -(int)f.Facing;
            bool freshBackEdge = holdingBack && prevBackHeld[idx] == 0;
            prevBackHeld[idx] = holdingBack ? 1 : 0;
            bool freshGuardEdge = input.guardHeld && prevGuardHeld[idx] == 0;
            prevGuardHeld[idx] = input.guardHeld ? 1 : 0;

            // Continuous ambient aura particles for empowered states (Shadow Beast wisps, Monkey golden sparks, Dark Incarnation cyan embers)
            if (!CourtActive && simTickCount % 5 == 0 && (f.IsBeastForm || f.MonkeyAuraTicks > 0 || f.ShadowEmpowerTicks > 0))
            {
                vfxPool?.SpawnAmbientHeroAuraTick(f.transform.position + Vector3.up * 1.04f, f.Hero, f.IsBeastForm);
            }

            // Wu Yong Asynchronous Retainer Raid (Plan C: Back+Ranged teleports retainer BEHIND opponent for cross-up sandwich!)
            if (!CourtActive && f.Hero == HeroId.WuYong && input.rangedPressed && propsDirector != null
                && f.KnockdownTicks == 0 && f.StunTicks == 0 && !AnyChoreographyActive)
            {
                bool crossUp = input.moveX == -(int)f.Facing;
                if (propsDirector.TriggerWuYongRetainerRaid(idx, f, opp, vfxPool, bypassCooldown: false, crossUp: crossUp))
                {
                    actionBuffers[idx].rangedTTL = 0;
                    ShowCallout(crossUp ? "影武夹击！" : "死士突袭！", 0.70f);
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

            // Sun Deng Ascension Pillar Perch Stance (smooth 6-tick climb to `Y = 1.68m`; Forward Plunge, Down-Slam, Back-Vault, & Triple-Cloud Pillar!)
            if (!CourtActive && f.IsMonkeyPerched)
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
                    // Plan C: 筋斗云三连衍生 (triple somersault golden cloud + afterimage!)
                    Vector3 pp = f.transform.position;
                    vfxPool?.SpawnGoldenCloud(pp + new Vector3(-0.75f, -0.35f, 0f), 1.85f, 0.58f);
                    vfxPool?.SpawnGoldenCloud(pp + new Vector3(0f, -0.10f, 0f), 2.05f, 0.62f);
                    vfxPool?.SpawnGoldenCloud(pp + new Vector3(0.75f, -0.35f, 0f), 1.85f, 0.58f);
                    vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 0.28f);
                    TriggerDirectionalShadowArt(idx, f, MoveId.MonkeyHeavenlyPillar);
                    ShowCallout("筋斗云·天柱！", 0.85f);
                }
                else if (input.weaponPressed || input.kickPressed || input.rangedPressed)
                {
                    int actMoveX = input.weaponPressed ? actionBuffers[idx].weaponX : (input.kickPressed ? actionBuffers[idx].kickX : input.moveX);
                    int actVert = input.weaponPressed ? actionBuffers[idx].weaponV : input.vertical;
                    actionBuffers[idx].weaponTTL = 0;
                    actionBuffers[idx].kickTTL = 0;
                    actionBuffers[idx].rangedTTL = 0;
                    bool downSlam = input.weaponPressed && (actVert < 0 || input.vertical < 0);
                    bool backVault = !downSlam && (actMoveX == -(int)f.Facing || input.moveX == -(int)f.Facing);
                    f.IsMonkeyPerched = false;
                    f.MonkeyPerchTicks = 0;
                    f.MonkeyPerchRiseTicks = 0;
                    perchBackGrace[idx] = 0;
                    f.Velocity = downSlam
                        ? new Vector3(f.Facing * 0.85f, -4.40f, 0f)
                        : (backVault
                            ? new Vector3(-f.Facing * 2.15f, 1.80f, 0f)
                            : new Vector3(f.Facing * 1.45f, -2.55f, 0f));
                    StartMove(idx, f, MoveId.MonkeyAscensionPlunge, chargeTicks: downSlam ? 2 : (backVault ? 1 : 0));
                    vfxPool?.SpawnGoldenCloud(f.transform.position, downSlam ? 2.10f : 1.75f, 0.52f);
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.90f, pan, downSlam ? 0.88f : 1.0f);
                    if (downSlam)
                    {
                        vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 0.24f);
                        ShowCallout("定海神针！", 0.75f);
                    }
                    else if (backVault)
                    {
                        ShowCallout("回马金箍！", 0.72f);
                    }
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
                        opp.MonkeyComboHits = 0;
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
                        opp.MonkeyComboHits = 0;
                        StartMove(idx, f, rDir == (int)f.Facing ? MoveId.RollForward : MoveId.RollBack);
                    }
                }
                // Close 1-frame wakeup meaty/throw loop hole immediately upon natural getup!
                if (f.KnockdownTicks == 0 && f.CurrentMove == MoveId.None)
                {
                    f.InvulnTicks = Mathf.Max(f.InvulnTicks, 4);
                    f.ThrowInvulnTicks = Mathf.Max(f.ThrowInvulnTicks, 14);
                    f.IsGuarding = f.GuardLockoutTicks == 0 && (input.guardHeld || holdingBack || (!CourtActive && input.moveX == 0));
                    f.JuggleHitsTaken = 0;
                    f.WallSplatUsed = false;
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                    opp.MonkeyComboHits = 0;
                }
            }
            else if (f.StunTicks > 0 || f.DizzyTicks > 0)
            {
                if (f.DizzyTicks > 0) f.IsGuarding = false;
                // Plan C + GOTY Sprint 1: 影爆解围 (Shadow Burst — Guard + Shadow while in hitstun OR Posture Break, costs 60 energy!)
                if (!CourtActive && !f.IsGuarding && !f.ShadowBurstUsed && input.guardHeld && input.shadowPressed
                    && f.Energy >= ShadowBurstCost && !AnyChoreographyActive)
                {
                    bool escapedBreak = f.DizzyTicks > 0;
                    actionBuffers[idx].shadowTTL = 0;
                    f.ShadowBurstUsed = true;
                    f.Energy = Mathf.Max(0, f.Energy - ShadowBurstCost);
                    f.StunTicks = 0;
                    f.StunInitialTicks = 0;
                    f.DizzyTicks = 0;
                    if (escapedBreak) f.GuardMeter = Mathf.Max(f.GuardMeter, 520);
                    f.InvulnTicks = 10;
                    f.JuggleHitsTaken = 0;
                    f.WallSplatUsed = false;
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                    opp.MonkeyComboHits = 0;
                    float bdx = opp.transform.position.x - f.transform.position.x;
                    if (Mathf.Abs(bdx) <= 2.85f)
                    {
                        float pushDir = Mathf.Abs(bdx) >= 0.01f ? Mathf.Sign(bdx) : f.Facing;
                        opp.Velocity = new Vector3(pushDir * 6.2f, 2.2f, 0f);
                        if (opp.InvulnTicks == 0)
                        {
                            opp.CurrentMove = MoveId.None;
                            opp.MoveAge = 0;
                            opp.QueuedNextCombo = false;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 12);
                            opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 12);
                        }
                    }
                    Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
                    Vector3 center = f.transform.position + Vector3.up * 1.12f;
                    hitFeel?.TriggerStarkFrame(f.Facing, 0.11f);
                    hitFeel?.TriggerImpact(new Vector2(f.Facing, 0.25f), true, true, edgeTint: sig);
                    vfxPool?.SpawnStateRing(center, sig * 1.8f, 0.25f, 2.45f, 0.36f);
                    vfxPool?.SpawnInkCloud(center, sig * 0.9f, 2.10f, 0.50f);
                    vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, sig * 1.5f, 0.26f);
                    stageAtmosphere?.TriggerBladeWindImpulse(center, f.Facing, 1.45f);
                    stageAtmosphere?.TriggerImpactLight(center, sig * 2.0f, 10.0f, 0.24f);
                    SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                    SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.94f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(5, 1.0f);
                    ShowCallout(escapedBreak ? "崩解逆转 · 影爆解围！" : "影爆解围！", 0.90f);
                    IntegratePhysicsAndFloorClamp(f, pan);
                    return;
                }

                // Plan C: 受身 (Tech Roll input buffer while airborne in hitstun!)
                if (!f.IsGuarding && f.transform.position.y > 0.001f
                    && ((input.vertical < 0 && input.moveX != 0) || freshGuardEdge))
                {
                    f.TechInputTicks = 6;
                    techRollDir[idx] = input.moveX != 0 ? input.moveX : -(int)f.Facing;
                }

                if (f.StunTicks > 0) f.StunTicks--;
                if (f.StunTicks == 0) f.CourtBladeRecoil = false;
                if (f.StunTicks == 0 && f.DizzyTicks == 0)
                {
                    // Preserve guard across stun -> neutral transition (eliminates 1-frame unblockable gap!) + throw invuln > 6t throw buffer!
                    f.ThrowInvulnTicks = Mathf.Max(f.ThrowInvulnTicks, 10);
                    f.IsGuarding = f.transform.position.y <= 0.04f && f.GuardLockoutTicks == 0 && (input.guardHeld || holdingBack || (!CourtActive && input.moveX == 0));
                    comboCount[1 - idx] = 0;
                    comboDamage[1 - idx] = 0;
                    opp.MonkeyComboHits = 0;
                    f.JuggleHitsTaken = 0;
                    f.WallSplatUsed = false;
                }
            }
            else if (!CourtActive && f.IaidoChargeTicks > 0 && f.Hero == HeroId.WuYong)
            {
                // Plan C + Build 757 + GOTY Sprint 3: Wu Yong 3-Tier Iaido Charge + Pro-Level Iaido Step-Cancel (居合步取消)
                // + Move-Transforming Relic 《残影居合》 (0.45s delayed katana phantom slash!)
                f.IsGuarding = false;
                if (f.IaidoChargeTicks >= 6 && bufferedDashDir != 0)
                {
                    Vector3 cancelOrigin = f.transform.position;
                    float cancelFacing = f.Facing;
                    f.IaidoChargeTicks = 0;
                    f.IaidoTier = 0;
                    f.IaidoPerfectRelease = false;
                    actionBuffers[idx].dashTTL = 0;
                    actionBuffers[idx].dashDir = 0;
                    actionBuffers[idx].heavyTTL = 0;
                    bool forward = bufferedDashDir == (int)f.Facing;
                    StartMove(idx, f, forward ? MoveId.DashForward : MoveId.DashBack);
                    vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, new Color(3.2f, 2.0f, 0.55f, 1f), 0.24f);
                    vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), bufferedDashDir, 1.05f);
                    stageAtmosphere?.TriggerBladeWindImpulse(cancelOrigin + Vector3.up * 0.9f, bufferedDashDir, 0.95f);
                    if (idx == 0 && (HasPlayerRelic(RelicWindStep) || HasPlayerRelic(RelicShadowSurge)))
                    {
                        pendingPhantomSlash = new PendingPhantomSlash
                        {
                            active = true,
                            ownerIdx = 0,
                            ticksLeft = 27, // 0.45s delayed katana phantom slash!
                            pos = cancelOrigin,
                            facing = cancelFacing
                        };
                        RelicSpecialTriggersP1++;
                        vfxPool?.SpawnStateRing(cancelOrigin + Vector3.up * 1.05f, new Color(3.4f, 2.2f, 0.55f, 1f), 0.18f, 1.15f, 0.32f);
                    }
                    SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.80f, pan, 1.12f);
                    SF4NativeBridge.Instance?.EmitHaptic(2, 0.55f);
                    ShowCallout(pendingPhantomSlash.active ? "残影居合步！" : "居合步！", 0.58f);
                }
                else if (input.weaponHeld && f.IaidoChargeTicks < 68)
                {
                    f.IaidoChargeTicks++;
                    f.IaidoTier = f.IaidoChargeTicks >= 50 ? 3 : (f.IaidoChargeTicks >= 30 ? 2 : 1);
                    if (f.IaidoChargeTicks % 10 == 0)
                    {
                        Vector3 tipPt = f.PeekWeaponTipPosition();
                        Color chargeCol = f.IaidoTier >= 3
                            ? new Color(3.8f, 2.6f, 0.65f, 1f)
                            : new Color(3.0f, 1.55f, 0.45f, 1f);
                        vfxPool?.SpawnRisingMotes(tipPt, chargeCol, 3 + f.IaidoTier, 0.22f, 0.72f);
                        vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), -f.Facing, 0.45f + f.IaidoTier * 0.14f);
                    }
                    if (f.IaidoChargeTicks == 30)
                    {
                        Vector3 tipPt = f.PeekWeaponTipPosition();
                        vfxPool?.SpawnUnblockableGlint(tipPt);
                        stageAtmosphere?.TriggerImpactLight(tipPt, new Color(3.2f, 2.0f, 0.50f, 1f), 6.0f, 0.16f);
                        SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.90f, pan, 1.08f);
                        SF4NativeBridge.Instance?.EmitHaptic(8, 0.92f); // chargeLock!
                        ShowCallout("居合蓄满！", 0.55f);
                    }
                    else if (f.IaidoChargeTicks == 50)
                    {
                        Vector3 tipPt = f.PeekWeaponTipPosition();
                        Color gold = new Color(3.8f, 2.6f, 0.65f, 1f);
                        vfxPool?.SpawnUnblockableGlint(tipPt);
                        vfxPool?.SpawnStateRing(tipPt, gold, 0.15f, 1.25f, 0.24f);
                        stageAtmosphere?.TriggerImpactLight(tipPt, gold, 8.2f, 0.20f);
                        SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.94f, pan, 1.18f);
                        SF4NativeBridge.Instance?.EmitHaptic(6, 0.96f);
                        ShowCallout("居合·极意！", 0.60f);
                    }
                }
                else
                {
                    int charged = f.IaidoChargeTicks;
                    int tier = charged >= 50 ? 3 : (charged >= 30 ? 2 : 1);
                    bool perfectRel = (charged >= 30 && charged <= 34) || (charged >= 50 && charged <= 55);
                    f.IaidoChargeTicks = 0;
                    actionBuffers[idx].heavyTTL = 0;
                    StartMove(idx, f, MoveId.Heavy, chargeTicks: charged);
                    f.IaidoTier = tier;
                    f.IaidoPerfectRelease = perfectRel;
                    vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), f.Facing, 1.15f);
                    if (perfectRel)
                    {
                        vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, new Color(3.4f, 2.2f, 0.55f, 1f), 0.26f);
                        ShowCallout("一闪·居合！", 0.72f);
                    }
                }
            }
            else if (f.CurrentMove != MoveId.None)
            {
                StepActiveMove(idx, f, opp, input, freshGuardEdge, pan);
            }
            else
            {
                StepNeutralFighter(idx, f, opp, input, bufferedDashDir, holdingBack, freshBackEdge, freshGuardEdge, pan);
            }

            IntegratePhysicsAndFloorClamp(f, pan);
        }

        private void StepActiveMove(int idx, SF4FighterController f, SF4FighterController opp, FighterInputState input, bool freshGuardEdge, float pan)
        {
            var data = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
            // Sekiro Attack-to-Deflect startup cancel: abort normal swing windup straight into deflect!
            if (CourtActive && f.StunTicks == 0 && f.ActivePerilous == PerilousKind.None
                && !f.IsCombatArtActive && !f.IsDeathblowActive
                && freshGuardEdge && f.GuardLockoutTicks == 0
                && SF4CourtTempo.CanCancelStartupToDeflect(f.CurrentMove, f.MoveAge, data.startup))
            {
                f.CurrentMove = MoveId.None;
                f.MoveAge = f.MoveHitsLanded = 0;
                f.QueuedNextCombo = f.CourtReply = f.ReplyLanded = false;
                f.IsGuarding = f.IsManualGuarding = true;
                f.ParryWindowTicks = tempo[idx].GuardPress();
                neutralDeflectArmed[idx] = true;
                fixedCounterArmed[idx] = false;
                actionBuffers[idx].ClearOneShots();
                return;
            }
            if (CourtActive && f.transform.position.y >= 0.16f && (input.kickPressed || input.vertical > 0)
                && TryTriggerJumpStomp(idx, f, opp))
            {
                return;
            }
            f.MoveAge++;
            // Wu buys the right to meet the next cut only after landing his
            // short rising cut. A blocked or missed attack pays full recovery.
            if (CourtActive && f.CourtReply && f.ReplyLanded && f.Hero == HeroId.WuYong &&
                f.CurrentMove == MoveId.WeaponUp && f.MoveAge >= data.startup + data.active && input.guardHeld)
            {
                f.CurrentMove = MoveId.None;
                f.MoveAge = f.MoveHitsLanded = 0;
                f.CourtReply = f.ReplyLanded = f.QueuedNextCombo = false;
                f.ActivePerilous = PerilousKind.None;
                f.IsCombatArtActive = f.IsDeathblowActive = false;
                f.IsManualGuarding = f.IsGuarding = true;
                actionBuffers[idx].ClearOneShots();
                return;
            }

            // SF4 Hyper-Armor onset platinum steel halo pulse anchored directly on chest plate!
            if (!CourtActive && data.armorStart >= 0 && f.MoveAge == data.armorStart)
            {
                Vector3 chestPt = f.ChestTransform != null ? f.ChestTransform.position : (f.transform.position + Vector3.up * 1.12f);
                vfxPool?.SpawnHyperArmorPulse(chestPt);
            }
            // Routine dashes/rolls skip synchronous BakeMesh afterimage to eliminate per-dash CPU skinning spikes
            // (afterimages stay reserved for ultimates, perfect evade, riposte, tech roll & switch cancels).
            // Plan C P1: Sun Deng 如意金箍棒 live dynamic extension (bone + hitbox capsule scale smoothly across active frames!)
            if (!CourtActive && f.Hero == HeroId.SunDeng)
            {
                float peakBonus = f.CurrentMove switch
                {
                    MoveId.Heavy => 0.90f,
                    MoveId.MonkeyHeavenlyPillar => 1.10f,
                    MoveId.WeaponForward => 0.55f,
                    MoveId.Finisher => 0.45f,
                    _ => 0f
                };
                if (peakBonus > 0f && f.MoveAge >= data.startup && f.MoveAge < data.startup + data.active)
                {
                    float activeU = (f.MoveAge - data.startup + 0.5f) / Mathf.Max(1f, data.active);
                    f.StaffStretch = 1f + peakBonus * Mathf.Sin(Mathf.PI * Mathf.Clamp01(activeU));
                }
                else
                {
                    f.StaffStretch = Mathf.MoveTowards(f.StaffStretch, 1f, 0.25f);
                }
            }
            // Trailing golden somersault clouds & rising motes during Monkey King Ascension Plunge!
            if (f.CurrentMove == MoveId.MonkeyAscensionPlunge && f.MoveAge % 4 == 0)
            {
                vfxPool?.SpawnGoldenCloud(f.transform.position + Vector3.up * 0.45f, 1.35f, 0.42f);
                vfxPool?.SpawnRisingMotes(f.transform.position + Vector3.up * 0.65f, SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 4, 0.28f, 0.85f);
            }

            // Pre-contact swing whoosh 2 frames BEFORE active frame so sound arcs cleanly into contact transient ("whoosh -> CRACK!")
            int preSwingTick = Mathf.Max(1, data.startup - 2);
            if (!moveTriggeredPreSwingSfx[idx] && f.MoveAge == preSwingTick && data.active > 0
                && !data.IsRoll && !data.IsDash && !data.IsThrow && f.CurrentMove != MoveId.Ranged)
            {
                moveTriggeredPreSwingSfx[idx] = true;
                if (SF4HeroCatalog.IsKickMove(f.CurrentMove))
                {
                    SF4NativeBridge.Instance?.EmitSound("kickWhoosh", 0.78f, pan);
                }
                else
                {
                    bool heavySwing = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                        || SF4HeroCatalog.IsShadowMove(f.CurrentMove) || f.CurrentMove == MoveId.MonkeyAscensionPlunge;
                    string whooshCue = f.Hero switch
                    {
                        HeroId.WuYong => heavySwing ? "bladeWhooshHeavy" : "bladeWhooshLight",
                        HeroId.XuXiao => "bladeWhooshHeavy",
                        HeroId.SunDeng => heavySwing ? "bladeWhooshHeavy" : "bladeWhooshLight",
                        _ => f.IsBeastForm ? "bladeWhooshHeavy" : (heavySwing ? "bladeWhooshHeavy" : "bladeWhooshLight")
                    };
                    SF4NativeBridge.Instance?.EmitSound(whooshCue, heavySwing ? 0.86f : 0.70f, pan, heavySwing ? 0.94f : 1.04f);
                    if (heavySwing)
                    {
                        SF4NativeBridge.Instance?.EmitSound("vocalEffortLight", 0.72f, pan, f.Hero == HeroId.XuXiao ? 0.90f : 1.02f);
                    }
                }
            }

            // Wu Yong ShogunDespotism tick-5 telekinetic pull (guarantees Stage-1 Ultimate connects cleanly!)
            if (!config.enable20ClashBind && f.CurrentMove == MoveId.ShogunDespotism && f.MoveAge == 5)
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
                Vector3 beastCenter = f.transform.position + Vector3.up * 1.10f;
                Color voidViolet = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
                vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.50f, voidViolet * 1.6f, 2.95f, 0.38f);
                vfxPool?.SpawnStateRing(beastCenter, new Color(2.6f, 0.50f, 3.6f, 1f), 0.25f, 2.35f, 0.36f);
                stageAtmosphere?.TriggerImpactLight(beastCenter, voidViolet * 2.0f, 9.5f, 0.28f);
                hitFeel?.TriggerDramaticFocus(beastCenter, 0.42f, 0.36f, 1.8f, 0.16f, 0.48f, voidViolet, 0.80f);
                SF4NativeBridge.Instance?.EmitSound("beastRoar", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.96f, pan);
            }

            // Hero-Specific Phase-2 Ultimate Tracking & Choreography (ZERO close-range overshoot for all 4 heroes!)
            if (f.CurrentMove == MoveId.Phase2Ultimate)
            {
                StepPhase2UltimateChoreography(idx, f, opp, pan);
            }

            // A held press sends a delayed heavy edge. It may upgrade a normal
            // windup, but must not replace a reply already selected by the tap.
            if (CourtActive && f.CourtReply && input.weaponHeldHeavy)
            {
                actionBuffers[idx].heavyTTL = 0;
                input.weaponHeldHeavy = false;
            }
            bool canUpgradeToHeavy = f.CurrentMove == MoveId.Jab
                || f.CurrentMove == MoveId.WeaponForward
                || f.CurrentMove == MoveId.WeaponBack
                || f.CurrentMove == MoveId.WeaponUp
                || f.CurrentMove == MoveId.WeaponDown;
            if (input.weaponHeldHeavy && canUpgradeToHeavy && !f.MoveStartedAirborne && f.transform.position.y <= 0.04f && f.MoveAge <= 12 && !f.MoveConnected)
            {
                actionBuffers[idx].heavyTTL = 0;
                actionBuffers[idx].weaponTTL = 0;
                if (!CourtActive && f.Hero == HeroId.WuYong && input.weaponHeld)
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
                    // Court plays a full heavy from its first frame on a held upgrade.
                    if (!CourtActive) f.MoveAge = 6;
                }
                return;
            }

            // Roll -> Shadow Art cancel (age >= 10) for snappy SF4 evasive counter-attacks!
            if ((f.CurrentMove == MoveId.RollForward || f.CurrentMove == MoveId.RollBack)
                && f.MoveAge >= 10
                && (input.shadowPressed || input.ultimatePressed) && CanCastShadowOrUltimate(f))
            {
                var shIn = input;
                if (actionBuffers[idx].shadowTTL > 0)
                {
                    shIn.moveX = actionBuffers[idx].shadowX;
                    shIn.vertical = actionBuffers[idx].shadowV;
                }
                actionBuffers[idx].shadowTTL = 0;
                actionBuffers[idx].ultimateTTL = 0;
                float faceDx = opp.transform.position.x - f.transform.position.x;
                if (Mathf.Abs(faceDx) >= 0.02f) f.Facing = faceDx > 0f ? 1f : -1f;
                DispatchShadowButton(idx, f, opp, shIn);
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
            // If a directional stick is held when tapping Weapon on hit, let the directional cancel below fire instead!
            bool neutralTap = actionBuffers[idx].weaponTTL > 0
                ? (actionBuffers[idx].weaponX == 0 && actionBuffers[idx].weaponV == 0)
                : (input.moveX == 0 && input.vertical == 0);
            if (input.weaponPressed && neutralTap && (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                && f.MoveAge >= 2 && !f.QueuedNextCombo)
            {
                actionBuffers[idx].weaponTTL = 0;
                f.QueuedNextCombo = true;
            }

            // Full SF4 Hit-Confirm & Block-Confirm Cancel Tree!
            bool cancelWindowOpen = (f.MoveConnected || moveBlockedLast[idx])
                && f.MoveAge >= data.startup
                && f.MoveAge <= data.startup + data.active + data.recovery / 2;
            if (cancelWindowOpen)
            {
                bool isHitConfirm = f.MoveConnected && !moveBlockedLast[idx];

                // 0a. Plan C Liu Quanwei Beast Void Nova Exit (`Down + Guard + Shadow` in Beast Form, costs 35 energy!)
                if (!CourtActive && f.Hero == HeroId.LiuQuanwei && f.IsBeastForm && input.vertical < 0 && input.guardHeld
                    && input.shadowPressed && f.Energy >= ShadowCancelCost)
                {
                    actionBuffers[idx].shadowTTL = 0;
                    TriggerLiuVoidNovaExit(idx, f, opp, pan);
                    return;
                }

                // 0b. Plan C Shadow Cancel (`影爆取消`: Guard + Shadow on hit or block, costs 35 energy -> instant neutral reset!)
                if (!CourtActive && input.guardHeld && input.shadowPressed && f.Energy >= ShadowCancelCost)
                {
                    actionBuffers[idx].shadowTTL = 0;
                    f.Energy = Mathf.Max(0, f.Energy - ShadowCancelCost);
                    f.CurrentMove = MoveId.None;
                    f.MoveAge = 0;
                    f.MoveChargeTicks = 0;
                    f.MoveConnected = false;
                    f.MoveHitsLanded = 0;
                    f.QueuedNextCombo = false;
                    f.MoveStartedAirborne = false;
                    f.RiposteArmed = false;
                    f.IaidoTier = 0;
                    f.IaidoPerfectRelease = false;
                    f.StaffStretch = 1f;
                    moveBlockedLast[idx] = false;
                    evadeAwardedThisMove[idx] = false;
                    Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
                    Vector3 center = f.transform.position + Vector3.up * 1.08f;
                    vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, sig * 1.45f, 0.26f);
                    vfxPool?.SpawnStateRing(center, sig * 1.65f, 0.20f, 1.55f, 0.28f);
                    hitFeel?.TriggerStarkFrame(f.Facing, 0.08f);
                    SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.88f, pan, 1.12f);
                    SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.78f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(5, 0.86f);
                    ShowCallout("影爆取消！", 0.72f);
                    return;
                }

                // 1. Hit-confirmed normals cancel cleanly into Shadow Art / Ultimate (never cancel blocked normals into inescapable unblockables!)
                //    Youming (LiuQuanwei) Human -> Beast Switch-Cancel accelerates EmperorTransform startup by 3f!
                if (isHitConfirm && (input.shadowPressed || input.ultimatePressed) && CanCastShadowOrUltimate(f))
                {
                    bool liuSwitchCancel = f.Hero == HeroId.LiuQuanwei && !f.IsBeastForm && f.SwitchCancelCooldown == 0;
                    var shIn = input;
                    if (actionBuffers[idx].shadowTTL > 0)
                    {
                        shIn.moveX = actionBuffers[idx].shadowX;
                        shIn.vertical = actionBuffers[idx].shadowV;
                    }
                    actionBuffers[idx].shadowTTL = 0;
                    actionBuffers[idx].ultimateTTL = 0;
                    DispatchShadowButton(idx, f, opp, shIn);
                    if (liuSwitchCancel && f.CurrentMove == MoveId.EmperorTransform)
                    {
                        var td = SF4HeroCatalog.FrameData(f.Hero, MoveId.EmperorTransform, false, 0);
                        f.MoveAge = Mathf.Max(0, td.startup - 10);
                        f.SwitchCancelCooldown = 90;
                        vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei) * 1.6f, 0.28f);
                        ShowCallout("影兽切形！", 0.78f);
                    }
                    return;
                }

                // 2. Jab / Cross cancels:
                //    - On HIT: Directional Weapon, Heavy, Kick, Ranged, or Back-Dash!
                //    - On BLOCK: Safe low/spacing mixups (WeaponDown, WeaponBack, KickDown) or Back-Dash!
                if (f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross)
                {
                    if (actionBuffers[idx].dashTTL > 0 && actionBuffers[idx].dashDir == -(int)f.Facing)
                    {
                        actionBuffers[idx].dashTTL = 0;
                        actionBuffers[idx].dashDir = 0;
                        StartMove(idx, f, MoveId.DashBack);
                        vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), f.Facing, 0.80f);
                        SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.68f, pan);
                        return;
                    }
                    if (input.weaponHeldHeavy && isHitConfirm && f.transform.position.y <= 0.04f)
                    {
                        actionBuffers[idx].heavyTTL = 0;
                        actionBuffers[idx].weaponTTL = 0;
                        StartMove(idx, f, MoveId.Heavy);
                        return;
                    }
                    if (input.weaponPressed && !neutralTap)
                    {
                        int wX = actionBuffers[idx].weaponTTL > 0 ? actionBuffers[idx].weaponX : input.moveX;
                        int wV = actionBuffers[idx].weaponTTL > 0 ? actionBuffers[idx].weaponV : input.vertical;
                        MoveId dirMove = wV > 0 ? MoveId.WeaponUp
                            : (wV < 0 ? MoveId.WeaponDown
                            : (wX == (int)f.Facing ? MoveId.WeaponForward : MoveId.WeaponBack));
                        bool allowed = isHitConfirm || dirMove == MoveId.WeaponDown || dirMove == MoveId.WeaponBack;
                        if (allowed)
                        {
                            actionBuffers[idx].weaponTTL = 0;
                            StartMove(idx, f, dirMove);
                            return;
                        }
                    }
                    if (input.kickPressed)
                    {
                        var kIn = input;
                        if (actionBuffers[idx].kickTTL > 0)
                        {
                            kIn.moveX = actionBuffers[idx].kickX;
                            kIn.vertical = actionBuffers[idx].kickV;
                        }
                        MoveId kMove = ResolveKickDirection(f, kIn);
                        if (isHitConfirm || kMove == MoveId.KickDown)
                        {
                            actionBuffers[idx].kickTTL = 0;
                            StartMove(idx, f, kMove);
                            return;
                        }
                    }
                    if (isHitConfirm && input.rangedPressed && CanCastRanged(idx, f))
                    {
                        actionBuffers[idx].rangedTTL = 0;
                        TriggerRangedSkill(idx, f, opp);
                        return;
                    }
                }
                // 3. Kick / KickForward on HIT -> Weapon / Directional Weapon cancel!
                else if (isHitConfirm && (f.CurrentMove == MoveId.Kick || f.CurrentMove == MoveId.KickForward) && input.weaponPressed)
                {
                    int wX = actionBuffers[idx].weaponTTL > 0 ? actionBuffers[idx].weaponX : input.moveX;
                    int wV = actionBuffers[idx].weaponTTL > 0 ? actionBuffers[idx].weaponV : input.vertical;
                    actionBuffers[idx].weaponTTL = 0;
                    if (wV > 0) StartMove(idx, f, MoveId.WeaponUp);
                    else if (wV < 0) StartMove(idx, f, MoveId.WeaponDown);
                    else if (wX == (int)f.Facing) StartMove(idx, f, MoveId.WeaponForward);
                    else if (wX == -(int)f.Facing) StartMove(idx, f, MoveId.WeaponBack);
                    else StartMove(idx, f, MoveId.Jab);
                    return;
                }
                // 4. WeaponForward (non-WuYong) / WeaponBack on HIT -> Ranged cancel!
                else if (isHitConfirm
                    && ((f.CurrentMove == MoveId.WeaponForward && f.Hero != HeroId.WuYong) || f.CurrentMove == MoveId.WeaponBack)
                    && input.rangedPressed && CanCastRanged(idx, f))
                {
                    actionBuffers[idx].rangedTTL = 0;
                    TriggerRangedSkill(idx, f, opp);
                    return;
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
                    if (f.ShunGokuLocked)
                    {
                        stepX = 0f; // flash-step beats position Wu Yong directly once the grab connects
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
                bool bypassPassThrough = data.IsRoll || data.IsDash || f.ShunGokuLocked;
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

            // Active-frame onset VFX & projectile spawns!
            if (f.MoveAge == data.startup)
            {
                SpawnMoveOnsetVFXAndSound(idx, f, opp, pan);
            }

      
// Wu Yong Just-Frame Spear Sheathe
if (!CourtActive && f.Hero == HeroId.WuYong && !data.isShadowSkill && !data.isPhase2Ultimate
&& f.MoveAge >= data.startup + data.active && f.MoveAge <= data.startup + data.active + 5
&& !wuJustFrameConsumed[idx] && input.guardHeld && prevJustFrameGuard[idx] == 0)
{
wuJustFrameConsumed[idx] = true;
wuTianluMarks[idx] = Mathf.Min(3, wuTianluMarks[idx] + 1);
f.MoveAge = Mathf.Min(data.TotalDuration, f.MoveAge + 4);
vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 1.0f, new Color(0.65f, 2.1f, 3.2f, 1f), 0.18f, 1.15f, 0.22f);
SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.78f, pan, 1.32f);
ShowCallout($"天律目押 {wuTianluMarks[idx]}/3！", 0.58f);
}
prevJustFrameGuard[idx] = input.guardHeld ? 1 : 0;

// Rift Rush Cancel
bool wantsRushCancel = (actionBuffers[idx].dashTTL > 0 && actionBuffers[idx].dashDir == (int)f.Facing)
|| (IsModernControls(idx) && input.assistHeld && input.moveX == (int)f.Facing && input.kickPressed);
if (!CourtActive && wantsRushCancel && f.MoveConnected && !data.isShadowSkill && !data.isPhase2Ultimate && !data.IsRoll && !data.IsDash
&& f.MoveAge >= data.startup + 1 && burnoutTicks[idx] == 0 && f.GuardMeter >= 300)
{
actionBuffers[idx].dashTTL = 0;
f.GuardMeter = Mathf.Max(0, f.GuardMeter - 300);
if (f.GuardMeter == 0) TriggerBurnoutState(idx, f);
riftImpactArmed[idx] = false;
StartMove(idx, f, MoveId.DashForward);
vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 0.85f, new Color(0.35f, 2.0f, 2.8f, 1f), 0.22f, 1.4f, 0.24f);
ShowCallout("踏影突进！", 0.58f);
if (idx == 0) ReportMasterTrialEvent(MasterTrialEventType.RiftRushCancelLink);
hudDirty = true;
return;
}

// SF6 Modern Controls Auto Hit-Confirm Assist Combo
if (IsModernControls(idx) && input.assistHeld && f.MoveConnected && !moveBlockedLast[idx])
{
if ((f.CurrentMove == MoveId.Jab || f.CurrentMove == MoveId.Cross) && input.weaponPressed)
{
f.QueuedNextCombo = true;
}
else if (f.CurrentMove == MoveId.Finisher && f.MoveAge >= data.startup + data.active && f.Energy >= ShadowArtCost && CanCastShadowOrUltimate(f))
{
modernMoveScale[idx] = 0.85f;
DispatchShadowButton(idx, f, opp, input);
return;
}
}      // Smoothly chain into next 3-hit combo step (+2t hit-confirm link guarantees true Jab -> Cross -> Finisher combo!)
            int comboChainTick = f.MoveConnected ? (data.startup + data.active + 2) : (data.startup + data.active + 10);
            if (f.QueuedNextCombo && f.MoveAge >= comboChainTick)
            {
                MoveId next = f.CurrentMove == MoveId.Jab ? MoveId.Cross : MoveId.Finisher;
                StartMove(idx, f, next);
                return;
            }

            // End of move: authentic weapon recovery inertia & competitive whiff-punish window!
            if (f.MoveAge >= data.TotalDuration)
            {
                if (!f.MoveConnected && !data.IsRoll && !data.IsDash)
                {
                    bool bigCommitment = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                    || data.isShadowSkill || data.isPhase2Ultimate;
                int lockout = bigCommitment ? 20 : 11;
                f.GuardLockoutTicks = Mathf.Max(f.GuardLockoutTicks, lockout);
                whiffRecoveryTicks[idx] = Mathf.Max(whiffRecoveryTicks[idx], lockout);
                }
                f.CurrentMove = MoveId.None;
riftImpactArmed[idx] = false;
wuJustFrameConsumed[idx] = false;
modernMoveScale[idx] = 1f;
                f.MoveAge = 0;
                f.MoveChargeTicks = 0;
                f.MoveConnected = false;
                f.MoveHitsLanded = 0;
                f.QueuedNextCombo = false;
                f.MoveStartedAirborne = false;
                f.ShunGokuLocked = false;
                f.RiposteArmed = false;
                f.IaidoTier = 0;
                f.IaidoPerfectRelease = false;
                f.StaffStretch = 1f;
                f.ActivePerilous = PerilousKind.None;
                f.IsCombatArtActive = false;
                f.IsDeathblowActive = false;
                moveBlockedLast[idx] = false;
                evadeAwardedThisMove[idx] = false;
            }
        }

        /// <summary>Plan C P1 Liu Quanwei Beast Exit: radial Void Nova blast reverts Beast -> Human with knockback + damage.</summary>
        private void TriggerLiuVoidNovaExit(int idx, SF4FighterController f, SF4FighterController opp, float pan)
        {
            f.Energy = Mathf.Max(0, f.Energy - ShadowCancelCost);
            f.CurrentMove = MoveId.None;
            f.MoveAge = 0;
            f.QueuedNextCombo = false;
            f.RiposteArmed = false;
            f.SwitchCancelCooldown = 90;
            Color voidCol = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
            Vector3 center = f.transform.position + Vector3.up * 1.12f;
            vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, voidCol * 1.8f, 0.30f);
            f.ResetToBaseForm();
            f.InvulnTicks = Mathf.Max(f.InvulnTicks, 12);

            float dx = opp.transform.position.x - f.transform.position.x;
            if (Mathf.Abs(dx) <= 2.65f && opp.InvulnTicks == 0 && opp.Health > 0)
            {
                float dir = Mathf.Abs(dx) >= 0.01f ? Mathf.Sign(dx) : f.Facing;
                int novaDmg = Mathf.RoundToInt(220 * talents[idx].damageMult);
                if (opp.IsGuarding)
                {
                    int defenderIdx = 1 - idx;
                    bool chipImmune = defenderIdx == 0 && (config.riftModifierMask & 4) != 0;
                    int chipDmg = chipImmune ? 0 : Mathf.Max(1, Mathf.RoundToInt(novaDmg * 0.18f));
                    if (chipDmg > 0 && opp.Health > 1)
                    {
                        opp.Health = Mathf.Max(1, opp.Health - chipDmg);
                        RecordHitPopup(defenderIdx, chipDmg, kind: 1, opp.transform.position + Vector3.up * 1.1f);
                    }
                    opp.GuardMeter = Mathf.Max(0, opp.GuardMeter - 220);
                    opp.TriggerGuardImpactFlash();
                    opp.BlockSlideTicks = 12;
                    opp.SetImpactContact(opp.transform.position + Vector3.up * 1.1f, 0.50f);
                    opp.Velocity = new Vector3(dir * 5.2f, 0f, 0f);
                    opp.StunTicks = Mathf.Max(opp.StunTicks, 14);
                    opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 14);
                }
                else
                {
                    opp.Health = Mathf.Max(0, opp.Health - novaDmg);
                    opp.CurrentMove = MoveId.None;
                    opp.Velocity = new Vector3(dir * 7.2f, 4.6f, 0f);
                    opp.StunTicks = 28;
                    opp.StunInitialTicks = 28;
                    opp.TriggerHitRecoil(dir, heavy: true);
                    RecordHitPopup(1 - idx, novaDmg, kind: 3, opp.transform.position + Vector3.up * 1.1f);
                    CheckDefeatOrRevive(idx, 1 - idx, pan);
                }
            }
            hitFeel?.TriggerStarkFrame(f.Facing, 0.28f);
            hitFeel?.TriggerImpact(new Vector2(f.Facing, 0.3f), true, true, edgeTint: voidCol);
            vfxPool?.SpawnStateRing(center, voidCol * 1.9f, 0.25f, 2.65f, 0.38f);
            vfxPool?.SpawnLightning(center + Vector3.up * 0.45f, voidCol * 1.7f, 2.95f, 0.34f);
            stageAtmosphere?.TriggerImpactLight(center, voidCol * 2.2f, 10.5f, 0.26f);
            SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.96f, pan);
            SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.92f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(5, 0.98f);
            ShowCallout("虚空新星！", 0.90f);
        }

        private void StepPhase2UltimateChoreography(int idx, SF4FighterController f, SF4FighterController opp, float pan)
        {
            switch (f.Hero)
            {
                case HeroId.WuYong:
                {
                    // 奥义 · 瞬狱杀 (counterplay-first): iaido draw telegraph -> flash-step dash -> catch check -> 5 flash-step sword cuts.
                    Color cyan = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
                    Color crimson = new Color(3.2f, 0.35f, 0.25f, 1f);
                    const int dashStart = UltimateCatalog.WuYongDashStartTick;
                    const int catchTick = UltimateCatalog.WuYongCatchTick;
                    const int firstSlash = UltimateCatalog.WuYongFirstSlashTick;
                    const int spacing = UltimateCatalog.WuYongSlashSpacing;
                    const int slashCount = UltimateCatalog.WuYongSlashCount;

                    if (f.MoveAge == 2)
                    {
                        // Readable "draw" cue: blade glint + warning tone tells the defender to jump / roll / interrupt NOW
                        vfxPool?.SpawnUnblockableGlint(f.PeekWeaponTipPosition());
                        SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.90f, pan);
                    }
                    else if (f.MoveAge == dashStart)
                    {
                        vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 1.0f, cyan, 1.35f, 0.30f);
                        vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), f.Facing, 1.10f);
                        SF4NativeBridge.Instance?.EmitSound("midnightPhase", 0.86f, pan, 1.10f);
                    }
                    else if (f.MoveAge == dashStart + 9)
                    {
                        vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, cyan * 1.3f, 0.24f);
                    }
                    else if (f.MoveAge == catchTick)
                    {
                        float gap = (opp.transform.position.x - f.transform.position.x) * f.Facing;
                        bool catchable = gap > -0.35f && gap <= UltimateCatalog.WuYongCatchRange
                            && opp.Health > 0
                            && opp.InvulnTicks == 0
                            && opp.KnockdownTicks == 0
                            && opp.transform.position.y <= 0.35f
                            && !opp.IsMonkeyPerched;
                        if (catchable)
                        {
                            f.ShunGokuLocked = true;
                            f.InvulnTicks = Mathf.Max(f.InvulnTicks, firstSlash + spacing * slashCount - catchTick + 4);
                            opp.CurrentMove = MoveId.None;
                            opp.QueuedNextCombo = false;
                            opp.IsGuarding = false;
                            opp.IsCrouching = false;
                            opp.MonkeyPerchTicks = 0;
                            opp.MonkeyPerchRiseTicks = 0;
                            opp.IaidoChargeTicks = 0;
                            opp.Velocity = Vector3.zero;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 40);
                            opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 40);
                            Vector3 lockPt = opp.transform.position + Vector3.up * 1.05f;
                            vfxPool?.SpawnStateRing(lockPt, cyan * 1.6f, 0.95f, 0.18f, 0.26f);
                            hitFeel?.TriggerDramaticFocus(lockPt, 0.40f, 0.30f, 1.6f, 0.14f, 0.50f, cyan, 0.80f);
                            stageAtmosphere?.TriggerImpactLight(lockPt, cyan * 2.0f, 9.0f, 0.18f);
                            SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.96f, pan);
                            SF4NativeBridge.Instance?.EmitHaptic(6, 0.95f);
                            ShowCallout("一瞬千击！", 0.80f);
                        }
                        else
                        {
                            f.Velocity = Vector3.zero;
                            vfxPool?.SpawnSlashGash(f.transform.position + new Vector3(f.Facing * 0.95f, 1.10f, 0f), f.Facing >= 0 ? 18f : -18f, cyan * 1.2f, 2.10f, 0.28f, 0.20f);
                            SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.86f, pan, 0.92f);
                            ShowCallout("瞬狱杀 · 落空！", 0.85f);
                        }
                    }

                    if (f.ShunGokuLocked && f.MoveAge >= firstSlash && f.MoveAge < firstSlash + spacing * slashCount)
                    {
                        int rel = f.MoveAge - firstSlash;
                        // Keep the victim pinned between cuts (the final cut's launch is applied after this and left untouched)
                        if (rel > 0 && rel <= spacing * (slashCount - 1))
                        {
                            opp.Velocity = Vector3.zero;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 14);
                        }
                        if (rel % spacing == 0)
                        {
                            int beat = rel / spacing;
                            bool finalCut = beat == slashCount - 1;
                            // Flash-step around the victim: even cuts from Wu Yong's starting side, odd cuts from behind
                            float oppX = opp.transform.position.x;
                            if (beat == 0) shunGokuStartSide[idx] = f.transform.position.x <= oppX ? -1f : 1f;
                            float sideSign = (beat % 2 == 1) ? -shunGokuStartSide[idx] : shunGokuStartSide[idx];
                            float targetX = oppX + sideSign * 0.92f;
                            if (targetX > ArenaHalfWidth - 0.16f || targetX < -ArenaHalfWidth + 0.16f)
                            {
                                targetX = oppX - sideSign * 0.92f;
                            }
                            targetX = Mathf.Clamp(targetX, -ArenaHalfWidth + 0.16f, ArenaHalfWidth - 0.16f);
                            if (beat == 1 || beat == 3)
                            {
                                vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, crimson * 1.2f, 0.22f);
                            }
                            f.SnapSimPosition(new Vector3(targetX, 0f, 0f));
                            float dxNow = oppX - targetX;
                            if (Mathf.Abs(dxNow) >= 0.02f) f.Facing = dxNow > 0f ? 1f : -1f;

                            Vector3 oppCenter = opp.transform.position + Vector3.up * (0.95f + (beat % 2) * 0.28f);
                            float ang = beat switch { 0 => 32f, 1 => -36f, 2 => 14f, 3 => -52f, _ => 4f };
                            Color col = (beat % 2 == 0) ? cyan * 1.75f : crimson;
                            vfxPool?.SpawnSlashGash(oppCenter, f.Facing >= 0 ? ang : -ang, col, finalCut ? 3.40f : 2.70f, 0.30f, 0.22f);
                            stageAtmosphere?.TriggerImpactLight(oppCenter, col, finalCut ? 10.0f : 7.5f, 0.12f);
                            SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.88f, pan, 1.02f + beat * 0.06f);
                            if (finalCut)
                            {
                                hitFeel?.TriggerDramaticFocus(oppCenter, 0.46f, 0.34f, 1.9f, 0.18f, 0.40f, cyan, 0.85f);
                                SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.98f, pan, 0.90f);
                            }
                        }
                    }
                    break;
                }

                case HeroId.XuXiao:
                {
                    // 奥义 · 军团裁决: tick 18 chain reel (blocked by guard / jump / roll), then heroic vault-slam landing on the 34f active onset!
                    Color ember = SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao);
                    if (f.MoveAge == 18)
                    {
                        float signedGap = (opp.transform.position.x - f.transform.position.x) * f.Facing;
                        bool reelable = signedGap > 0.92f && signedGap <= 3.55f && opp.InvulnTicks == 0
                            && !opp.IsGuarding && opp.transform.position.y <= 0.35f && opp.KnockdownTicks == 0;
                        if (reelable)
                        {
                            float pull = Mathf.Min(0.95f, signedGap - 0.92f);
                            Vector3 op = opp.transform.position;
                            op.x = Mathf.Clamp(op.x - f.Facing * pull, -ArenaHalfWidth, ArenaHalfWidth);
                            opp.transform.position = op;
                            opp.CurrentMove = MoveId.None;
                            opp.QueuedNextCombo = false;
                            opp.IsMonkeyPerched = false;
                            opp.MonkeyPerchTicks = 0;
                            opp.MonkeyPerchRiseTicks = 0;
                            opp.IaidoChargeTicks = 0;
                            opp.StunTicks = Mathf.Max(opp.StunTicks, 20);
                            opp.StunInitialTicks = Mathf.Max(opp.StunInitialTicks, 20);
                            propsDirector?.SetChainSnagged(idx, true, opp);
                        }
                        else if (opp.IsGuarding && signedGap <= 3.55f)
                        {
                            ShowCallout("格挡锁链！", 0.60f);
                        }
                        SF4NativeBridge.Instance?.EmitSound("legionChainRattle", 0.92f, pan);
                    }
                    else if (f.MoveAge >= 20 && f.MoveAge <= 34)
                    {
                        float u = (f.MoveAge - 20) / 14f;
                        Vector3 p = f.transform.position;
                        p.y = Mathf.Sin(u * Mathf.PI) * 1.48f;
                        f.transform.position = p;
                        f.Velocity = Vector3.zero;
                        if (f.MoveAge == 34)
                        {
                            Vector3 slamPos = new Vector3(p.x + f.Facing * 0.65f, 0.04f, 0f);
                            vfxPool?.SpawnGroundImpactDust(slamPos, ember, 1.45f, spawnCrater: true);
                            vfxPool?.SpawnStoneDebris(slamPos, f.Facing, 14, 1.15f);
                            stageAtmosphere?.TriggerImpactLight(slamPos + Vector3.up * 0.5f, ember * 1.9f, 9.0f, 0.20f);
                            SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.96f, pan, 0.92f);
                            SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.94f, pan);
                        }
                    }
                    break;
                }

                case HeroId.SunDeng:
                {
                    // 奥义 · 擎天金箍: Sky-vault (14..22) -> golden-cloud apex hover (23..27) -> meteor plunge (28..34) on the 34f active onset!
                    Color gold = SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng);
                    if (f.MoveAge >= 14 && f.MoveAge <= 34)
                    {
                        Vector3 p = f.transform.position;
                        if (f.MoveAge <= 22)
                        {
                            float u = (f.MoveAge - 14) / 8f;
                            p.y = Mathf.Sin(u * Mathf.PI * 0.5f) * 2.15f;
                        }
                        else if (f.MoveAge <= 27)
                        {
                            p.y = 2.15f + Mathf.Sin((f.MoveAge - 22) * 0.9f) * 0.06f;
                            if (f.MoveAge == 23 || f.MoveAge == 26)
                            {
                                vfxPool?.SpawnGoldenCloud(p + Vector3.down * 0.18f, 1.90f, 0.55f);
                                vfxPool?.SpawnRisingMotes(p, gold * 1.4f, 8, 0.45f, 1.1f);
                            }
                            if (f.MoveAge == 24)
                            {
                                SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.92f, pan, 1.12f);
                            }
                        }
                        else
                        {
                            float u = (f.MoveAge - 27) / 7f;
                            p.y = Mathf.Lerp(2.15f, 0f, u * u);
                            if (f.MoveAge == 34)
                            {
                                Vector3 slamPos = new Vector3(p.x + f.Facing * 0.55f, 0.04f, 0f);
                                vfxPool?.SpawnGroundImpactDust(slamPos, gold, 1.50f, spawnCrater: true);
                                vfxPool?.SpawnStoneDebris(slamPos, f.Facing, 16, 1.20f);
                                stageAtmosphere?.TriggerImpactLight(slamPos + Vector3.up * 0.6f, gold * 2.0f, 9.5f, 0.22f);
                                SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.98f, pan, 0.88f);
                                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.96f, pan);
                            }
                        }
                        f.transform.position = p;
                        f.Velocity = Vector3.zero;
                    }
                    break;
                }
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
                    if (TryTriggerJumpStomp(idx, f, opp)) return;
                    StartMove(idx, f, MoveId.KickUp);
                    return;
                }
                if (input.vertical > 0 && TryTriggerJumpStomp(idx, f, opp)) return;
                return;
            }

            // Manual Crouch & Crouch-Block (`Down` ducks Highs; `Down + Guard` or `Down + Back + Guard` holds Crouch-Block against Lows!)
            f.IsCrouching = input.vertical < 0 && (input.moveX == 0 || input.guardHeld);

            // Evasive Roll (`Down + Forward` = RollForward; `Down + Back` without Guard = RollBack; `Down + Back + Guard` = Crouch-Block!)
            bool wantsForwardRoll = input.vertical < 0 && input.moveX == (int)f.Facing && !input.guardHeld;
            bool wantsBackRoll = input.vertical < 0 && ((input.moveX == -(int)f.Facing && !input.guardHeld) || detectedDashDir == -(int)f.Facing);
            if ((wantsForwardRoll || wantsBackRoll)
                && !input.weaponPressed && !input.kickPressed && !input.shadowPressed && !input.ultimatePressed && !input.rangedPressed && !input.quickThrowPressed)
            {
                rollChordGrace[idx]++;
                if (rollChordGrace[idx] >= 2)
                {
                    rollChordGrace[idx] = 0;
                    upChordGrace[idx] = 0;
                    actionBuffers[idx].dashTTL = 0;
                    actionBuffers[idx].dashDir = 0;
                    if (wantsForwardRoll && TryTriggerMikiri(idx, f, opp)) return;
                    StartMove(idx, f, wantsForwardRoll ? MoveId.RollForward : MoveId.RollBack);
                    vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), wantsForwardRoll ? (int)f.Facing : -(int)f.Facing, 0.82f);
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
                upChordGrace[idx] = 0;
                bool forward = detectedDashDir == (int)f.Facing;
                if (forward && TryTriggerMikiri(idx, f, opp)) return;
                StartMove(idx, f, forward ? MoveId.DashForward : MoveId.DashBack);
                vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), detectedDashDir, 0.85f);
                SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.68f, pan);
                return;
            }

            // Competitive Active Guard + Fixed Skill-Counter Command (`→ Forward + Guard` = 迎刃识破!)
            if (whiffRecoveryTicks[idx] > 0) whiffRecoveryTicks[idx]--;
            if (f.StunTicks == 0 && f.KnockdownTicks == 0) comboProrationHits[idx] = 0;

            bool pushingForward = input.moveX != 0 && input.moveX == (int)f.Facing;
            if (pushingForward) forwardCounterChordTicks[idx] = 6;
            else if (forwardCounterChordTicks[idx] > 0) forwardCounterChordTicks[idx]--;

            if ((fixedCounterArmed[idx] || neutralDeflectArmed[idx]) && f.ParryWindowTicks == 0)
            {
                bool wasFixed = fixedCounterArmed[idx];
                fixedCounterArmed[idx] = false;
                neutralDeflectArmed[idx] = false;
                // Holding neutral Guard continuously blocks cleanly; ONLY punish directional Forward Parry whiffs
                // or released neutral deflect tap-spam so blocking never self-breaks into GuardLockout!
                if (!CourtActive && (wasFixed || !input.guardHeld))
                {
                    int lockout = wasFixed ? 12 : 8;
                    f.GuardLockoutTicks = Mathf.Max(f.GuardLockoutTicks, lockout);
                    whiffRecoveryTicks[idx] = Mathf.Max(whiffRecoveryTicks[idx], lockout);
                }
            }

            // Competitive skill-based defense: explicit Guard button OR holding Back (zero AFK hands-off auto-guard!)
            bool activeManualGuard = input.guardHeld || holdingBack;
            passiveGuardOnly[idx] = false;
            f.IsManualGuarding = f.GuardLockoutTicks == 0 && activeManualGuard;
            f.IsGuarding = f.IsManualGuarding;
            if (f.GuardMeter >= 1000 && burnoutTicks[idx] > 0) burnoutTicks[idx] = 0;
            if (burnoutTicks[idx] > 0)
            {
                burnoutTicks[idx]--;
                if (burnoutTicks[idx] == 0)
                {
                    f.GuardMeter = Mathf.Max(f.GuardMeter, 650);
                    ShowCallout("架势恢复！", 0.55f);
                }
            }
            if (mudraSealTicks[idx] > 0) mudraSealTicks[idx]--;
            if (!CourtActive && venomGreyHp[idx] > 0 && f.Health > 1 && !IsTrainingSandbox)
            {
                int drain = Mathf.Min(2, Mathf.Min(venomGreyHp[idx], f.Health - 1));
                venomGreyHp[idx] -= drain;
                f.Health -= drain;
            }
            if (!CourtActive && f.Hero == HeroId.XuXiao && pushingForward && dist < 2.65f && f.WarSpiritStacks < 3)
            {
                xuAdvanceTicks[idx]++;
                if (xuAdvanceTicks[idx] >= 75)
                {
                    xuAdvanceTicks[idx] = 0;
                    f.WarSpiritStacks = Mathf.Min(3, f.WarSpiritStacks + 1);
                    if (f.WarSpiritStacks == 3) ShowCallout("霸王战意满层！", 0.65f);
                }
            }
            // High-skill Burnout survival: `→ + Guard` Forward Parry stays available during Burnout (fixes Trial 11!)
            bool fixedForwardParryCmd = (pushingForward || forwardCounterChordTicks[idx] > 0) && freshGuardEdge;
            bool neutralJustDeflectCmd = !pushingForward && !holdingBack && freshGuardEdge && burnoutTicks[idx] == 0;
            if (CourtActive && freshGuardEdge && f.GuardLockoutTicks == 0 && f.CatchTicks == 0)
            {
                if (pushingForward && TryTriggerMikiri(idx, f, opp)) return;
                // A 12f Sekiro deflect window survives release; a held button cannot re-arm.
                f.ParryWindowTicks = tempo[idx].GuardPress();
                neutralDeflectArmed[idx] = true;
                fixedCounterArmed[idx] = false;
            }
            if (CourtActive && neutralDeflectArmed[idx] && f.ParryWindowTicks > 0 && f.GuardLockoutTicks == 0)
                f.IsGuarding = f.IsManualGuarding = true;
            if (!CourtActive && f.GuardLockoutTicks == 0 && f.ParryCooldownTicks == 0 && (fixedForwardParryCmd || neutralJustDeflectCmd))
            {
                f.IsManualGuarding = true;
                f.IsGuarding = true;
                passiveGuardOnly[idx] = false;
                fixedCounterArmed[idx] = fixedForwardParryCmd;
                neutralDeflectArmed[idx] = neutralJustDeflectCmd;
                f.ParryWindowTicks = (fixedForwardParryCmd ? 10 : 8) + talents[idx].extraParryTicks;
                f.ParryCooldownTicks = fixedForwardParryCmd ? 30 : 26;
                vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.03f, 0f), (int)f.Facing, 0.72f);
            }
            // Regenerate guard posture both when actively advancing (+4/tick) AND when standing neutral (+2/tick)!
            int guardRegen = (idx == 0 && HasPlayerRelic(RelicIronWill) && f.Health * 100 < f.MaxHealth * 35) ? 8 : 4;
            if (CourtActive)
            {
                if (f.CatchTicks == 0 && f.ParryWindowTicks == 0 && !input.weaponPressed && !input.kickPressed)
                    f.GuardMeter = Mathf.Min(1000, f.GuardMeter + tempo[idx].Restore(f.Health, f.MaxHealth, input.guardHeld, pushingForward));
            }
            else if (!f.IsGuarding) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + guardRegen);
            else if (!input.guardHeld && input.moveX == 0 && f.StunTicks == 0) f.GuardMeter = Mathf.Min(1000, f.GuardMeter + 2);

            // Plan C P1: Liu Quanwei Beast Void Nova Exit from neutral (`Down + Guard + Shadow`, 35 energy!)
            if (!CourtActive && f.Hero == HeroId.LiuQuanwei && f.IsBeastForm && input.vertical < 0 && input.guardHeld
                && input.shadowPressed && f.Energy >= ShadowCancelCost)
            {
                upChordGrace[idx] = 0;
                actionBuffers[idx].shadowTTL = 0;
                TriggerLiuVoidNovaExit(idx, f, opp, pan);
                return;
            }
// Priority 0a: Rift Impact
bool wantsRiftImpact = input.impactPressed || (input.guardHeld && input.weaponHeldHeavy);
if (!CourtActive && wantsRiftImpact && burnoutTicks[idx] == 0 && f.GuardMeter >= 250)
{
actionBuffers[idx].impactTTL = 0;
actionBuffers[idx].heavyTTL = 0;
f.GuardMeter = Mathf.Max(0, f.GuardMeter - 250);
if (f.GuardMeter == 0) TriggerBurnoutState(idx, f);
riftImpactArmed[idx] = true;
riftArmorCharges[idx] = 1;
modernMoveScale[idx] = 1f;
StartMove(idx, f, MoveId.Heavy);
vfxPool?.SpawnStateRing(f.transform.position + Vector3.up * 0.95f, new Color(2.6f, 1.35f, 0.30f, 1f), 0.25f, 1.45f, 0.28f);
ShowCallout("破势刚体！", 0.62f);
hudDirty = true;
return;
}

// Priority 0b: SF6 Modern 1-Button SP Special
if (IsModernControls(idx) && input.modernSpecialPressed)
{
var spIn = input;
if (actionBuffers[idx].modernSpTTL > 0) { spIn.moveX = actionBuffers[idx].modernSpX; spIn.vertical = actionBuffers[idx].modernSpV; }
actionBuffers[idx].modernSpTTL = 0;
modernMoveScale[idx] = 0.85f;
if (CanCastShadowOrUltimate(f))
{
DispatchShadowButton(idx, f, opp, spIn);
return;
}
if (spIn.moveX == -(int)f.Facing && CanCastRanged(idx, f))
{
TriggerRangedSkill(idx, f, opp);
return;
}
MoveId spMartial = spIn.vertical > 0 ? MoveId.WeaponUp : (spIn.vertical < 0 ? MoveId.WeaponDown : MoveId.WeaponForward);
StartMove(idx, f, spMartial);
return;
}

            // Priority 1: Shadow / Directional Shadow Arts / Phase-2 Ultimate!
            if ((input.shadowPressed || input.ultimatePressed) && CanCastShadowOrUltimate(f))
            {
                upChordGrace[idx] = 0;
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
                upChordGrace[idx] = 0;
                actionBuffers[idx].rangedTTL = 0;
                TriggerRangedSkill(idx, f, opp);
                return;
            }

            // Priority 3: Quick Throw (Gamepad RB or Contextual Throw — beats standing guard, never active stun/blockstun, respects ThrowInvulnTicks!)
            bool oppThrowable = opp.KnockdownTicks == 0 && opp.StunTicks == 0
                && opp.ThrowInvulnTicks == 0 && opp.transform.position.y <= 0.08f && !opp.IsMonkeyPerched;
            if (input.quickThrowPressed && dist <= ThrowMaxDist + 0.14f && oppThrowable)
            {
                upChordGrace[idx] = 0;
                int qx = actionBuffers[idx].quickThrowTTL > 0 ? actionBuffers[idx].quickThrowX : input.moveX;
                actionBuffers[idx].quickThrowTTL = 0;
                StartMove(idx, f, qx == -(int)f.Facing ? MoveId.ThrowBack : MoveId.ThrowForward);
                return;
            }

            // Plan C: Perfect Parry Riposte (`精准弹反「一闪反击」` — Weapon inside 18-tick riposte window fires 5f guaranteed-crit counter!)
            if ((f.RiposteWindowTicks > 0 || (CourtActive && opp.DizzyTicks > 0)) && input.weaponPressed)
            {
                upChordGrace[idx] = 0;
                // A tap may have been released while the deflection was frozen.
                ref var buffer = ref actionBuffers[idx];
                int replyX = buffer.weaponTTL > 0 ? buffer.weaponX : input.moveX;
                int replyV = buffer.weaponTTL > 0 ? buffer.weaponV : input.vertical;
                buffer.weaponTTL = 0;
                f.RiposteWindowTicks = 0;
                MoveId riposteMove = f.Hero switch
                {
                    HeroId.WuYong => MoveId.Heavy,
                    HeroId.XuXiao => MoveId.Finisher,
                    HeroId.SunDeng => MoveId.WeaponUp,
                    _ => MoveId.Finisher
                };
                bool punish = CourtActive && opp.DizzyTicks > 0;
                if (CourtActive && punish && dist <= 2.40f)
                {
                    float execX = Mathf.Clamp(opp.transform.position.x - f.Facing * 1.08f, -ArenaHalfWidth + 0.2f, ArenaHalfWidth - 0.2f);
                    f.SnapSimPosition(new Vector3(execX, 0f, 0f));
                    opp.ActivePerilous = PerilousKind.None;
                    StartMove(idx, f, MoveId.Finisher);
                    f.IsDeathblowActive = f.CurrentMove == MoveId.Finisher;
                    f.InvulnTicks = Mathf.Max(f.InvulnTicks, 16);
                    hudDirty = true;
                    return;
                }
                if (CourtActive)
                    riposteMove = SF4CourtTempo.Answer(f.Hero, punish, replyX, replyV, f.Facing);
                StartMove(idx, f, riposteMove);
                if (CourtActive)
                {
                    f.CourtReply = !punish && f.CurrentMove == riposteMove;
                    if (f.CourtReply && f.Hero == HeroId.WuYong)
                        ShowCallout(riposteMove == MoveId.WeaponDown ? "断潮 · 掠沙" :
                            riposteMove == MoveId.WeaponForward ? "断潮 · 逐浪" : "断潮 · 回锋", .48f);
                    // Do not skip the startup, force a crit or guarantee contact.
                    hudDirty = true;
                    return;
                }
                f.RiposteArmed = true;
                var rd = SF4HeroCatalog.FrameData(f.Hero, riposteMove, f.IsBeastForm, 0);
                f.MoveAge = Mathf.Max(0, rd.startup - 5);
                Color gold = new Color(3.4f, 2.2f, 0.55f, 1f);
                vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, gold, 0.28f);
                vfxPool?.SpawnUnblockableGlint(f.PeekWeaponTipPosition());
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.90f, pan, 1.28f);
                ShowCallout("一闪反击！", 0.80f);
                return;
            }

            // Chixiao (XuXiao) Post-Chain 3-Way Follow-Up (`铁链三向派生`: Weapon=Cleave / Kick=Stomp / QuickThrow=Shadow Execute if >=50 energy else Finisher!)
            if (!CourtActive && f.Hero == HeroId.XuXiao && f.ChainFollowupTicks > 0
                && (input.weaponPressed || input.kickPressed || input.quickThrowPressed))
            {
                upChordGrace[idx] = 0;
                f.ChainFollowupTicks = 0;
                if (input.weaponPressed)
                {
                    actionBuffers[idx].weaponTTL = 0;
                    StartMove(idx, f, MoveId.Heavy, chargeTicks: 99);
                    var hd = SF4HeroCatalog.FrameData(f.Hero, MoveId.Heavy, false, 99);
                    f.MoveAge = Mathf.Max(0, hd.startup - 4);
                    vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao), 0.24f);
                    ShowCallout("铁链·重斩！", 0.72f);
                    return;
                }
                if (input.kickPressed)
                {
                    actionBuffers[idx].kickTTL = 0;
                    StartMove(idx, f, MoveId.KickForward, chargeTicks: 99);
                    var kd = SF4HeroCatalog.FrameData(f.Hero, MoveId.KickForward, false, 99);
                    f.MoveAge = Mathf.Max(0, kd.startup - 3);
                    ShowCallout("铁链·踏击！", 0.72f);
                    return;
                }
                actionBuffers[idx].quickThrowTTL = 0;
                if (f.Energy >= ShadowArtCost)
                {
                    f.Energy = Mathf.Max(0, f.Energy - ShadowArtCost);
                    StartMove(idx, f, MoveId.LegionShadowDown, chargeTicks: 99);
                    ShowCallout("铁链·锁杀！", 0.75f);
                }
                else
                {
                    StartMove(idx, f, MoveId.Finisher, chargeTicks: 99);
                    ShowCallout("铁链·重摔！", 0.72f);
                }
                return;
            }

            // Priority 4: Hold-Weapon Heavy / Wu Yong Iaido Charge
            if (input.weaponHeldHeavy)
            {
                upChordGrace[idx] = 0;
                actionBuffers[idx].heavyTTL = 0;
                actionBuffers[idx].weaponTTL = 0;
                if (!CourtActive && f.Hero == HeroId.WuYong && input.weaponHeld)
                {
                    f.IaidoChargeTicks = 12;
                    f.IaidoTier = 1;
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
                upChordGrace[idx] = 0;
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
                upChordGrace[idx] = 0;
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

            // Priority 7: Jump & Agile Wall-Jump (2-tick chord grace so Up+Weapon / Up+Kick / Up+Shadow NEVER jumps accidentally!)
            if (input.vertical > 0)
            {
                upChordGrace[idx]++;
                if (upChordGrace[idx] >= 2)
                {
                    upChordGrace[idx] = 0;
                    f.IsGuarding = false;
                    f.IsCrouching = false;
                    bool nearBackWall = SF4HeroCatalog.CanWallJump(f.Hero)
                        && holdingBack
                        && ((f.Facing > 0f && f.transform.position.x <= -ArenaHalfWidth + 0.55f)
                            || (f.Facing < 0f && f.transform.position.x >= ArenaHalfWidth - 0.55f));
                    if (nearBackWall)
                    {
                        f.InvulnTicks = 10;
                        f.Velocity = new Vector3(f.Facing * 5.6f, 11.8f, 0f);
                        vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.35f, 0f), f.Facing, 1.0f);
                        ShowCallout("踏墙反跃！", 0.55f);
                    }
                    else
                    {
                        f.Velocity = new Vector3(input.moveX * 3.95f, 11.4f, 0f);
                        vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), input.moveX, 0.78f);
                    }
                    SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.65f, pan);
                    return;
                }
            }
            else
            {
                upChordGrace[idx] = 0;
            }

            // Priority 8: Grounded Footwork (Real Momentum Acceleration, Turn-Skid Dust & Stop-Brake Deceleration!)
            float walk = SF4HeroCatalog.WalkSpeed(f.Hero, f.IsBeastForm);
            float targetWalkVx = 0f;
            if (input.moveX != 0 && !f.IsCrouching)
            {
                float speed = input.moveX == (int)f.Facing ? walk : walk * 0.78f;
                targetWalkVx = input.moveX * speed;
            }
            float curWalkVx = groundWalkVelX[idx];
            bool reversingDir = targetWalkVx != 0f && curWalkVx != 0f && Mathf.Sign(targetWalkVx) != Mathf.Sign(curWalkVx);
            if (reversingDir && Mathf.Abs(curWalkVx) > 1.65f)
            {
                vfxPool?.SpawnFootworkDust(new Vector3(f.transform.position.x, 0.02f, 0f), Mathf.Sign(curWalkVx), 0.58f);
            }
            float accelRate = targetWalkVx == 0f ? 30.0f : (reversingDir ? 46.0f : 36.0f);
            curWalkVx = Mathf.MoveTowards(curWalkVx, targetWalkVx, accelRate * FixedDt);
            if (Mathf.Abs(curWalkVx) < 0.02f && targetWalkVx == 0f) curWalkVx = 0f;
            groundWalkVelX[idx] = curWalkVx;
            if (Mathf.Abs(curWalkVx) > 0.001f)
            {
                f.transform.position += new Vector3(curWalkVx * FixedDt, 0f, 0f);
                if (input.moveX != 0 && !f.IsCrouching && (simTickCount % 18) == 0)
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

            bool wasAirborne = f.transform.position.y > 0.001f;
            Vector3 p = f.transform.position + f.Velocity * FixedDt;
            Vector3 v = f.Velocity;

            // Snappy martial-arts gravity (42 m/s^2, progressive juggle gravity prevents floaty moon-jumps & infinite loops!)
            if (p.y > 0f || v.y > 0f)
            {
                float grav = (f.StunTicks > 0 && p.y > 0.05f)
                    ? 42.0f * (1f + f.JuggleHitsTaken * 0.16f)
                    : 42.0f;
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

                // Airborne juggled/launched fighter hitting the stone: Plan C 受身 Tech Roll if buffered, else grounded Knockdown!
                if (wasAirborne && f.StunTicks > 0 && f.KnockdownTicks == 0 && f.Health > 0 && impactVy < -3.2f)
                {
                    int fIdx = fighters != null && f == fighters[0] ? 0 : 1;
                    if (f.TechInputTicks > 0)
                    {
                        f.TechInputTicks = 0;
                        f.StunTicks = 0;
                        f.StunInitialTicks = 0;
                        f.JuggleHitsTaken = 0;
                        f.WallSplatUsed = false;
                        comboCount[1 - fIdx] = 0;
                        comboDamage[1 - fIdx] = 0;
                        fighters[1 - fIdx].MonkeyComboHits = 0;
                        v.y = 0f;
                        f.transform.position = p;
                        f.Velocity = v;
                        MoveId rollMove = techRollDir[fIdx] == (int)f.Facing ? MoveId.RollForward : MoveId.RollBack;
                        StartMove(fIdx, f, rollMove);
                        f.InvulnTicks = Mathf.Max(f.InvulnTicks, 12);
                        vfxPool?.SpawnFootworkDust(new Vector3(p.x, 0.02f, 0f), techRollDir[fIdx], 1.05f);
                        vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, new Color(0.75f, 2.25f, 3.10f, 1f), 0.24f);
                        SF4NativeBridge.Instance?.EmitSound("rollClothArmor", 0.86f, pan, 1.12f);
                        SF4NativeBridge.Instance?.EmitHaptic(11, 0.80f);
                        ShowCallout("受 身！", 0.72f);
                        return;
                    }
                    f.KnockdownTicks = 56;
                    f.KnockdownInitialTicks = 56;
                    f.StunTicks = 0;
                    f.StunInitialTicks = 0;
                    f.KnockdownBouncePending = true;
                    float fallDir = Mathf.Abs(v.x) > 0.2f ? Mathf.Sign(v.x) : -f.Facing;
                    f.TriggerRagdollKnockdown(new Vector3(v.x, Mathf.Max(1.6f, -impactVy * 0.35f), 0f), fallDir, lowSweep: false, heavySlam: impactVy < -7.5f);
                }

                // Plan C True Ground Bounce: heavy slams (impactVy < -7.5) bounce high (4.45 m/s) for follow-up juggles; normal knockdowns bounce 2.65 m/s!
                if ((f.KnockdownTicks > 0 || f.Health <= 0) && f.KnockdownBouncePending && impactVy < -2.6f)
                {
                    f.KnockdownBouncePending = false;
                    bool heavyBounce = impactVy < -7.5f;
                    v.y = heavyBounce ? 4.45f : 2.65f;
                    BroadcastClothShockwave(new Vector3(p.x, 0.22f, 0f), heavyBounce ? 11.5f : 7.0f);
                    vfxPool?.SpawnGroundImpactDust(new Vector3(p.x, 0.04f, 0f), new Color(0.88f, 0.80f, 0.68f, 1f), heavyBounce ? 1.55f : 1.15f, spawnCrater: heavyBounce);
                    vfxPool?.SpawnStoneDebris(new Vector3(p.x, 0.04f, 0f), Mathf.Sign(v.x), heavyBounce ? 12 : 7, heavyBounce ? 0.96f : 0.72f);
                    if (heavyBounce)
                    {
                        vfxPool?.SpawnShockwaveDistortion(new Vector3(p.x, 0.12f, 0f), new Color(2.4f, 1.75f, 0.90f, 1f), 1.45f, 0.044f, 0.24f);
                    }
                    hitFeel?.TriggerImpact(new Vector2(0f, heavyBounce ? -0.68f : -0.45f), heavyBounce, false);
                    SF4NativeBridge.Instance?.EmitSound("throwSlam", heavyBounce ? 0.92f : 0.76f, pan, heavyBounce ? 0.88f : 0.96f);
                    SF4NativeBridge.Instance?.EmitHaptic(7, heavyBounce ? 0.96f : 0.80f); // groundBounce!
                }
                else
                {
                    if (wasAirborne && impactVy < -2.2f)
                    {
                        // Real Active-Ragdoll spring-damper knee & pelvis compression on landing!
                        f.InjectLandingImpact(impactVy);
                        if (impactVy < -4.8f)
                        {
                            BroadcastClothShockwave(new Vector3(p.x, 0.16f, 0f), 4.6f);
                            vfxPool?.SpawnFootworkDust(new Vector3(p.x, 0.02f, 0f), 0f, 0.90f);
                            SF4NativeBridge.Instance?.EmitSound("footstepStone", 0.74f, pan);
                        }
                    }
                    if (v.y < 0f) v.y = 0f;
                }
            }

            // WORKING Single-per-combo Wall-Splat bounce (triggers on BOTH hitstun AND knockdown knockback into arena edge!)
            if ((f.StunTicks > 10 || f.KnockdownTicks > 20 || p.y > 0.10f)
                && !f.WallSplatUsed && Mathf.Abs(p.x) >= ArenaHalfWidth && Mathf.Abs(v.x) >= 4.2f)
            {
                f.WallSplatUsed = true;
                float bounceDir = p.x > 0f ? -1f : 1f;
                v.x = bounceDir * 3.8f;
                v.y = Mathf.Max(v.y, 4.8f);
                f.KnockdownTicks = 0;
                f.KnockdownInitialTicks = 0;
                f.StunTicks = Mathf.Max(f.StunTicks + 18, 38);
                f.StunInitialTicks = Mathf.Max(f.StunInitialTicks, f.StunTicks);
                hitStopTicks = Mathf.Max(hitStopTicks, 6);
                Vector3 wallPt = new Vector3(p.x, 1.12f, 0f);
                Color stoneGold = new Color(2.4f, 1.65f, 0.75f, 1f);
                hitFeel?.TriggerImpact(new Vector2(bounceDir, 0.25f), true, false, edgeTint: stoneGold);
                hitFeel?.TriggerDramaticFocus(wallPt, 0.30f, 0.28f, 1.3f, 0.12f, 0.54f, stoneGold, 0.68f);
                stageAtmosphere?.TriggerImpactLight(wallPt, stoneGold, 7.5f, 0.16f);
                vfxPool?.SpawnSparkImpact(wallPt, stoneGold, 1.55f, 0.32f, true, new Vector3(bounceDir, 0.3f, 0f));
                vfxPool?.SpawnGroundFissure(new Vector3(p.x, 0f, 0f), bounceDir, stoneGold, 1.10f, 1.30f);
                vfxPool?.SpawnStoneDebris(new Vector3(p.x, 0.25f, 0f), bounceDir, 10, 0.95f);
                SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.92f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(7, 0.92f); // groundBounce!
                ShowCallout("撞墙反弹！", 0.72f);
            }

            // Explosive Coulomb ground friction (72 m/s^2 linear stop — crisp martial foot-plant instead of viscous ice slide!)
            if (p.y <= 0.01f)
            {
                if (Mathf.Abs(v.x) > 4.2f && (simTickCount % 3) == 0)
                {
                    vfxPool?.SpawnFootworkDust(new Vector3(p.x, 0.02f, 0f), -Mathf.Sign(v.x), 0.72f);
                }
                v.x = Mathf.MoveTowards(v.x, 0f, 72.0f * FixedDt);
            }
            else
            {
                float airDamp = (f.StunTicks > 0 || f.KnockdownTicks > 0) ? 0.975f : 0.994f;
                v.x *= airDamp;
                if (Mathf.Abs(v.x) < 0.02f) v.x = 0f;
            }
            p.x = Mathf.Clamp(p.x, -ArenaHalfWidth, ArenaHalfWidth);
            f.transform.position = p;
            f.Velocity = v;
        }

        private bool CanCastShadowOrUltimate(SF4FighterController f) => !CourtActive && f.Energy >= ShadowArtCost;

        private bool CanCastRanged(int idx, SF4FighterController f)
        {
            if (CourtActive) return false;
            if (f.Hero == HeroId.WuYong)
            {
                var comp = propsDirector?.GetCompanion(idx);
                return comp != null && comp.IsRaidReady;
            }
            return f.RangedCooldownTicks == 0;
        }

        private void DispatchShadowButton(int idx, SF4FighterController f, SF4FighterController opp, FighterInputState input)
        {
            if (CourtActive) return;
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
            if (CourtActive) return;
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
            Vector3 center = f.transform.position + Vector3.up * 1.12f;
            StartMove(idx, f, art);

            // Hero-differentiated Shadow Art signature onset VFX & acoustics!
            switch (art)
            {
                case MoveId.ShogunFierce:
                    vfxPool?.SpawnStateRing(center, sig * 1.55f, 0.22f, 1.55f, 0.30f);
                    vfxPool?.SpawnSlashGash(center + new Vector3(f.Facing * 0.65f, 0.04f, 0f), f.Facing >= 0 ? -12f : 12f, sig * 1.75f, 2.20f, 0.32f, 0.24f);
                    SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.90f, pan, 1.06f);
                    break;

                case MoveId.ShogunDespotism:
                    if (config.enable20ClashBind)
                    {
                        vfxPool?.SpawnStateRing(center, sig * 1.4f, .68f, .16f, .24f);
                        SF4NativeBridge.Instance?.EmitSound("odachiSlice", .55f, pan, .82f);
                        break;
                    }
                    vfxPool?.SpawnStateRing(center, new Color(2.8f, 0.45f, 0.35f, 1f), 0.95f, 0.20f, 0.30f);
                    vfxPool?.SpawnSlash3D(f.transform.position + new Vector3(f.Facing * 0.58f, 1.15f, 0f),
                        Quaternion.Euler(-28f, f.Facing >= 0 ? 0f : 180f, 34f), sig * 1.55f, 1.05f, 0.28f, wide: false);
                    SF4NativeBridge.Instance?.EmitSound("midnightPhase", 0.90f, pan);
                    break;

                case MoveId.LegionShadowForward:
                    propsDirector?.TriggerXuXiaoWarhorseCharge(idx, f, vfxPool);
                    vfxPool?.SpawnSlash3D(f.transform.position + new Vector3(f.Facing * 0.62f, 1.12f, 0f),
                        Quaternion.Euler(6f, f.Facing >= 0 ? 0f : 180f, -12f), sig * 1.55f, 1.15f, 0.30f, wide: true);
                    vfxPool?.SpawnStateRing(center, sig * 1.45f, 0.28f, 1.75f, 0.34f);
                    SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.92f, pan, 0.94f);
                    break;

                case MoveId.LegionShadowDown:
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(f.Facing * 0.65f, 1.45f, 0f), sig * 1.55f, 2.85f, 0.36f);
                    vfxPool?.SpawnGroundFissure(f.transform.position + new Vector3(f.Facing * 0.85f, 0f, 0f), f.Facing, sig, 1.25f, 1.65f);
                    vfxPool?.SpawnGroundImpactDust(f.transform.position + new Vector3(f.Facing * 0.85f, 0.04f, 0f), sig, 1.35f, spawnCrater: true);
                    vfxPool?.SpawnStoneDebris(f.transform.position + new Vector3(f.Facing * 0.85f, 0.04f, 0f), f.Facing, 12, 1.05f);
                    SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.92f, pan);
                    break;

                case MoveId.MonkeyHeavenlyPillar:
                    propsDirector?.ShowSunDengPillar(idx, f.transform.position.x, 0.95f, vfxPool);
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.65f, sig * 1.55f, 3.0f, 0.38f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(-0.6f, 0.35f, 0f), 1.95f, 0.66f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(0.6f, 0.35f, 0f), 1.95f, 0.66f);
                    vfxPool?.SpawnRisingMotes(center, sig * 1.4f, 10, 0.48f, 1.15f);
                    vfxPool?.SpawnGroundFissure(f.transform.position, f.Facing, sig, 1.30f, 1.65f);
                    vfxPool?.SpawnStoneDebris(f.transform.position + Vector3.up * 0.04f, f.Facing, 10, 1.0f);
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.94f, pan, 0.92f);
                    break;

                case MoveId.EmperorTransform:
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.50f, sig * 1.6f, 2.95f, 0.40f);
                    vfxPool?.SpawnStateRing(center, new Color(2.6f, 0.50f, 3.5f, 1f), 0.25f, 2.20f, 0.40f);
                    SF4NativeBridge.Instance?.EmitSound("beastRoar", 0.94f, pan);
                    break;

                case MoveId.EmperorBeastLunge:
                    vfxPool?.SpawnBeastClawRip(center, f.Facing, heavy: true);
                    vfxPool?.SpawnStateRing(center, sig * 1.55f, 0.24f, 1.65f, 0.30f);
                    SF4NativeBridge.Instance?.EmitSound("emperorBeastClaw", 0.94f, pan, 1.06f);
                    break;

                case MoveId.EmperorBeastJump:
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.45f, sig * 1.55f, 2.85f, 0.38f);
                    vfxPool?.SpawnGroundImpactDust(f.transform.position + Vector3.up * 0.04f, sig, 1.35f, spawnCrater: true);
                    vfxPool?.SpawnStoneDebris(f.transform.position + Vector3.up * 0.04f, f.Facing, 10, 1.0f);
                    SF4NativeBridge.Instance?.EmitSound("beastRoar", 0.90f, pan, 1.08f);
                    break;
            }

            vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 1.0f, sig * 0.9f, 1.85f, 0.56f);
            stageAtmosphere?.TriggerImpactLight(center, sig * 1.9f, 8.5f, 0.22f);
            hitFeel?.TriggerDramaticFocus(center, 0.30f, 0.24f, 1.2f, 0.12f, 0.58f, sig, 0.62f);
            if (config.enable20ClashBind && art == MoveId.ShogunDespotism)
                ShowCallout("听锋 · 架刀迎击", .44f);
            else ShowCallout(SF4HeroCatalog.ShadowArtBanner(f.Hero, art), 0.85f);
            SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.92f, pan);
            SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.84f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(5, 0.92f); // shadowSurge!
        }

        private void TriggerPhase2Ultimate(int idx, SF4FighterController f, SF4FighterController opp)
        {
            if (CourtActive) return;
            float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
            Color sig = SF4HeroCatalog.SignatureHdrColor(f.Hero);
            Vector3 center = f.transform.position + Vector3.up * 1.15f;
            f.Energy = 0;

            StartMove(idx, f, MoveId.Phase2Ultimate);
            hitFeel?.TriggerPhase2Ultimate(idx, f.Facing, f.Hero);
            vfxPool?.SpawnUltimateSuperFlash(f.transform.position, f.Hero);
            stageAtmosphere?.TriggerImpactLight(center, sig * 2.2f, 11.0f, 0.35f);

            // Hero-specific Phase-2 Ultimate Signature Opening Spectacle!
            switch (f.Hero)
            {
                case HeroId.WuYong:
                    // Iaido stance aura only — slash gashes appear on the actual sword beats after the catch.
                    vfxPool?.SpawnInkCloud(f.transform.position + Vector3.up * 0.9f, sig * 1.2f, 1.45f, 0.48f);
                    SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.90f, pan);
                    break;

                case HeroId.XuXiao:
                    propsDirector?.TriggerXuXiaoChain(idx, f, opp, snagged: false);
                    propsDirector?.TriggerXuXiaoWarhorseCharge(idx, f, vfxPool);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(-0.75f, 1.5f, 0f), sig * 1.55f, 3.1f, 0.44f);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(0.75f, 1.5f, 0f), sig * 1.55f, 3.1f, 0.44f);
                    vfxPool?.SpawnGroundFissure(f.transform.position, f.Facing, sig, 1.40f, 2.0f);
                    SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.96f, pan, 0.88f);
                    break;

                case HeroId.SunDeng:
                    f.MonkeyAuraTicks = 360;
                    propsDirector?.ShowSunDengPillar(idx, f.transform.position.x, 1.35f, vfxPool);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(-0.85f, 0.42f, 0.06f), 2.15f, 0.78f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(0f, 0.65f, -0.04f), 2.35f, 0.82f);
                    vfxPool?.SpawnGoldenCloud(f.transform.position + new Vector3(0.85f, 0.42f, 0.06f), 2.15f, 0.78f);
                    vfxPool?.SpawnRisingMotes(center, sig * 1.6f, 14, 0.55f, 1.25f);
                    vfxPool?.SpawnLightning(f.transform.position + Vector3.up * 1.6f, sig * 1.6f, 3.2f, 0.44f);
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.96f, pan, 0.90f);
                    break;

                case HeroId.LiuQuanwei:
                    vfxPool?.SpawnStateRing(center, new Color(2.8f, 0.55f, 3.8f, 1f), 0.30f, 2.45f, 0.45f);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(-0.6f, 1.55f, 0f), sig * 1.6f, 3.1f, 0.42f);
                    vfxPool?.SpawnLightning(f.transform.position + new Vector3(0.6f, 1.55f, 0f), sig * 1.6f, 3.1f, 0.42f);
                    vfxPool?.SpawnBeastClawRip(f.transform.position + Vector3.up * 1.10f, f.Facing, heavy: true);
                    SF4NativeBridge.Instance?.EmitSound("beastRoar", 0.96f, pan);
                    SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.96f, pan);
                    break;
            }

            SF4NativeBridge.Instance?.EmitSound("phase2SlowMoBoom", 0.98f, pan);
            SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.92f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(5, 1.0f); // shadowSurge!
        }

        private void TriggerRangedSkill(int idx, SF4FighterController f, SF4FighterController opp)
        {
            if (CourtActive) return;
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
                vfxPool?.SpawnRisingMotes(f.transform.position + Vector3.up * 0.85f, SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 8, 0.35f, 1.0f);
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
                    Vector3 mudraPt = f.LeftHandTransform != null
                        ? f.LeftHandTransform.position + new Vector3(f.Facing * 0.20f, 0f, 0f)
                        : f.transform.position + new Vector3(f.Facing * 0.48f, 1.24f, 0f);
                    vfxPool?.SpawnMudraSealBurst(mudraPt, f.Facing, detonation: false);
                }
                return;
            }

            if (SF4HeroCatalog.IsKickMove(f.CurrentMove))
            {
                vfxPool?.SpawnKickWindArc(f.SampleStrikeLimbPosition(true), f.Facing, f.CurrentMove);
                return;
            }
            if (f.CurrentMove == MoveId.ThrowForward || f.CurrentMove == MoveId.ThrowBack
                || f.CurrentMove == MoveId.RollForward || f.CurrentMove == MoveId.RollBack
                || f.CurrentMove == MoveId.DashForward || f.CurrentMove == MoveId.DashBack)
            {
                SF4NativeBridge.Instance?.EmitSound("vocalEffortLight", 0.72f, pan);
                return;
            }

            // Liu Quanwei Shadow Beast strikes tear the air with tight triple parallel violet-crimson claw gashes!
            bool isHeavyOrSpecial = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                || SF4HeroCatalog.IsShadowMove(f.CurrentMove) || f.CurrentMove == MoveId.MonkeyAscensionPlunge;
            if (f.Hero == HeroId.LiuQuanwei && f.IsBeastForm)
            {
                vfxPool?.SpawnBeastClawRip(f.transform.position + Vector3.up * 1.08f, f.Facing, heavy: isHeavyOrSpecial);
                return;
            }

            // Court swings use the live blade ribbon only.
            if (CourtActive) return;

            // CRITICAL QUALITY RULE:
            // Light & directional normal attacks (Jab, Cross, WeaponForward, WeaponBack, WeaponUp, WeaponDown)
            // rely on our weapon_socket_r aligned 3D SF4BladeRibbonTrail (ZERO oversized static slash stickers!).
            // Reserve 3D Crescent/Horizontal Slash Meshes strictly for Heavy, Finisher, Shadow Arts & Ultimates!
            if (!isHeavyOrSpecial)
            {
                if (f.CurrentMove == MoveId.WeaponForward || f.CurrentMove == MoveId.WeaponUp)
                {
                    Vector3 tipPt = f.PeekWeaponTipPosition();
                    float ang = f.CurrentMove == MoveId.WeaponUp ? (f.Facing >= 0 ? 48f : -48f) : 0f;
                    vfxPool?.SpawnSlashGash(tipPt, ang, Color.Lerp(new Color(1.75f, 1.85f, 2.0f, 1f), sig * 1.3f, 0.45f), 1.25f, 0.20f, 0.16f);
                }
                return;
            }

            bool useWide = f.CurrentMove == MoveId.Heavy || f.CurrentMove == MoveId.Finisher
                || f.CurrentMove == MoveId.LegionShadowForward || f.CurrentMove == MoveId.Phase2Ultimate;
            float pitch = f.CurrentMove == MoveId.MonkeyAscensionPlunge ? 24f : (useWide ? 6f : -16f);
            float roll = useWide ? -8f : 22f;
            Quaternion slashRot = Quaternion.Euler(pitch, f.Facing >= 0 ? 0f : 180f, roll);
            Color slashCol = (f.CurrentMove == MoveId.Heavy && !SF4HeroCatalog.IsShadowMove(f.CurrentMove) && f.ShadowEmpowerTicks == 0)
                ? new Color(3.20f, 0.72f, 0.18f, 1f)
                : sig * 1.45f;
            vfxPool?.SpawnSlash3D(
                f.transform.position + new Vector3(f.Facing * 0.56f, 1.12f, 0f),
                slashRot,
                slashCol,
                useWide ? 1.08f : 0.96f,
                useWide ? 0.26f : 0.22f,
                useWide
            );
        }

        private void HandleRetainerRaidHit(int ownerIdx, Vector3 contactPt)
        {
            if (CourtActive) return;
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
                hitStopTicks = Mathf.Max(hitStopTicks, 7);
                Color parryCyan = new Color(0.80f, 2.20f, 3.20f, 1f);
                hitFeel?.TriggerImpact(new Vector2(-hitDir, 0.2f), true, false, isBlock: true, edgeTint: parryCyan);
                hitFeel?.TriggerDramaticFocus(contactPt, 0.30f, 0.28f, 1.3f, 0.14f, 0.48f, parryCyan, 0.72f);
                stageAtmosphere?.TriggerImpactLight(contactPt, parryCyan, 8.5f, 0.16f);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(3, 0.96f); // perfectParry!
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
                    def.DizzyTicks = 48;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(hitDir, true, false, false);
                    hitStopTicks = Mathf.Max(hitStopTicks, 8);
                    Color shatterCol = new Color(3.2f, 0.55f, 0.22f, 1f);
                    hitFeel?.TriggerStarkFrame(hitDir, 0.26f);
                    hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), true, true, edgeTint: shatterCol);
                    hitFeel?.TriggerDramaticFocus(contactPt, 0.36f, 0.34f, 1.6f, 0.16f, 0.46f, shatterCol, 0.80f);
                    stageAtmosphere?.TriggerImpactLight(contactPt, shatterCol, 9.0f, 0.20f);
                    vfxPool?.SpawnGuardBreakShatter(contactPt, hitDir);
                    RecordHitPopup(1 - ownerIdx, 0, kind: 4, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.95f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(4, 1.0f); // guardBreakShatter!
                    ShowCallout("破 防！", 0.85f);
                }
                else
                {
                    def.StunTicks = Mathf.Max(def.StunTicks, 12);
                    def.StunInitialTicks = Mathf.Max(def.StunInitialTicks, def.StunTicks);
                    def.Velocity = new Vector3(hitDir * 2.2f, 0f, 0f);
                    def.SetImpactContact(contactPt, 0.45f);
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 0.95f, 0.22f, false, new Vector3(hitDir, 0.1f, 0f));
                    RecordHitPopup(1 - ownerIdx, 0, kind: 6, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.82f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic((1 - ownerIdx) == 0 ? 9 : 10, 0.62f);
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
                def.SetImpactContact(contactPt, 0.70f);
                vfxPool?.SpawnSparkImpact(contactPt, new Color(1.8f, 2.0f, 2.4f, 1f), 1.25f, 0.26f, false, new Vector3(hitDir, 0.1f, 0f));
                vfxPool?.SpawnHyperArmorPulse(def.ChestTransform != null ? def.ChestTransform.position : (def.transform.position + Vector3.up * 1.10f));
                RecordHitPopup(1 - ownerIdx, dmg, kind: 0, contactPt);
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.86f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(10, 0.68f);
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
                def.Velocity = new Vector3(hitDir * (isSecondSlash ? 4.8f : 2.6f), 0f, 0f);
                def.TriggerHitRecoil(hitDir, isSecondSlash, false, false);
                def.SetImpactContact(contactPt, 0.72f);
                // Plan C P1: Retainer slash implants 鬼印 (Oni Mark, up to 3 stacks) on the victim for Wu Yong to detonate!
                def.OniMarkStacks = Mathf.Min(3, def.OniMarkStacks + 1);
                hudDirty = true;

                // Do NOT inflict global hitStopTicks on autonomous puppet hits so Wu Yong's player inputs are never frozen!
                Color cyan = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
                hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), isSecondSlash, false, edgeTint: cyan);
                stageAtmosphere?.TriggerImpactLight(contactPt, cyan * 1.6f, 6.2f, 0.14f);
                vfxPool?.SpawnSparkImpact(contactPt, cyan, isSecondSlash ? 1.65f : 1.35f, 0.34f, heavy: isSecondSlash, new Vector3(hitDir, 0.15f, 0f));
                vfxPool?.SpawnSlashGash(contactPt, isSecondSlash ? -28f : 24f, cyan * 1.55f, 1.50f, 0.24f, 0.20f);
                if (isSecondSlash)
                {
                    vfxPool?.SpawnStateRing(contactPt, cyan * 1.45f, 0.22f, 1.30f, 0.26f);
                }
                RecordHitPopup(1 - ownerIdx, dmg, kind: 3, contactPt);
                SF4NativeBridge.Instance?.EmitSound(isSecondSlash ? "hitHeavy" : "hitLight", 0.90f, pan, isSecondSlash ? 1.06f : 1.0f);
                SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.78f, pan, isSecondSlash ? 1.12f : 1.04f);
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
            if (CourtActive) return;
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
                hitStopTicks = Mathf.Max(hitStopTicks, 7);
                Color parryCyan = new Color(0.80f, 2.20f, 3.20f, 1f);
                hitFeel?.TriggerImpact(new Vector2(-hitDir, 0.2f), true, false, isBlock: true, edgeTint: parryCyan);
                hitFeel?.TriggerDramaticFocus(contactPt, 0.30f, 0.28f, 1.3f, 0.14f, 0.48f, parryCyan, 0.72f);
                stageAtmosphere?.TriggerImpactLight(contactPt, parryCyan, 8.5f, 0.16f);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(3, 0.96f); // perfectParry!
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
                    Color shatterCol = new Color(3.2f, 0.55f, 0.22f, 1f);
                    hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), true, true, edgeTint: shatterCol);
                    hitFeel?.TriggerDramaticFocus(contactPt, 0.36f, 0.34f, 1.6f, 0.16f, 0.46f, shatterCol, 0.80f);
                    stageAtmosphere?.TriggerImpactLight(contactPt, shatterCol, 9.0f, 0.20f);
                    vfxPool?.SpawnGuardBreakShatter(contactPt, hitDir);
                    RecordHitPopup(1 - ownerIdx, 0, kind: 4, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.95f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(4, 1.0f); // guardBreakShatter!
                    ShowCallout("破 防！", 0.85f);
                }
                else
                {
                    def.StunTicks = 12;
                    def.StunInitialTicks = 12;
                    def.Velocity = new Vector3(hitDir * 2.1f, 0f, 0f);
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), 0.95f, 0.22f, false, new Vector3(hitDir, 0.1f, 0f));
                    RecordHitPopup(1 - ownerIdx, 0, kind: 6, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("blockClang", 0.82f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic((1 - ownerIdx) == 0 ? 9 : 10, 0.60f);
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
                vfxPool?.SpawnSparkImpact(contactPt, new Color(1.8f, 2.0f, 2.4f, 1f), 1.20f, 0.24f, false, new Vector3(hitDir, 0.1f, 0f));
                vfxPool?.SpawnHyperArmorPulse(def.ChestTransform != null ? def.ChestTransform.position : (def.transform.position + Vector3.up * 1.10f));
                RecordHitPopup(1 - ownerIdx, dmg, kind: 0, contactPt);
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.84f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(10, 0.65f);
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
                def.Velocity = new Vector3(hitDir * 4.2f, 0f, 0f);
                def.TriggerHitRecoil(hitDir, false, true, false);
                hitStopTicks = 5;
                Color violet = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
                hitFeel?.TriggerImpact(new Vector2(hitDir, 0.1f), false, false, edgeTint: violet);
                stageAtmosphere?.TriggerImpactLight(contactPt, violet * 1.6f, 6.2f, 0.14f);
                vfxPool?.SpawnSparkImpact(contactPt, violet, 1.35f, 0.30f, false, new Vector3(hitDir, 0.15f, 0f));
                RecordHitPopup(1 - ownerIdx, dmg, kind: 3, contactPt);
                SF4NativeBridge.Instance?.EmitSound("hitLight", 0.86f, pan, 1.06f);
                SF4NativeBridge.Instance?.EmitSound("ninjatoTwinSlice", 0.72f, pan, 1.14f);
                SF4NativeBridge.Instance?.EmitHaptic(0, 0.72f);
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
                    a.Velocity = new Vector3(-a.Facing * 5.6f, 0f, 0f);
                    b.Velocity = new Vector3(-b.Facing * 5.6f, 0f, 0f);
                    hitStopTicks = 7;
                    Vector3 mid = (a.transform.position + b.transform.position) * 0.5f + Vector3.up * 1.1f;
                    Color techCyan = new Color(0.85f, 1.95f, 2.85f, 1f);
                    vfxPool?.SpawnParryBurst(mid);
                    stageAtmosphere?.TriggerImpactLight(mid, techCyan, 7.0f, 0.14f);
                    hitFeel?.TriggerDramaticFocus(mid, 0.26f, 0.22f, 1.0f, 0.10f, 0.58f, techCyan, 0.58f);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, 0f);
                    SF4NativeBridge.Instance?.EmitHaptic(6, 0.90f); // critClashDoublePulse!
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
            a.Velocity = Vector3.zero;
            b.Velocity = Vector3.zero;
            a.TriggerGuardImpactFlash(); b.TriggerGuardImpactFlash();
            a.InjectWeaponDeflection(1.25f, -a.Facing);
            b.InjectWeaponDeflection(1.25f, -b.Facing);
            BroadcastClothShockwave(clashPt, 12.0f);
            // Plan C: 0.35s Blade Clash Standoff (`拼刀拉锯` — 21 ticks of rapid weapon/kick mashing!)
            clashStandoffTicks = ClashStandoffDuration;
            clashStandoffPoint = clashPt;
            a.ClashMashCount = 0;
            b.ClashMashCount = 0;
            hitStopTicks = 4;
            hitStopAttackerIdx = -1;
            Color clashGold = new Color(3.2f, 2.2f, 0.85f, 1f);
            hitFeel?.TriggerImpact(Vector2.right, true, true, edgeTint: clashGold);
            hitFeel?.TriggerDramaticFocus(clashPt, 0.38f, 0.34f, 1.6f, 0.14f, 0.48f, clashGold, 0.78f);
            stageAtmosphere?.TriggerImpactLight(clashPt, clashGold, 9.5f, 0.22f);
            vfxPool?.SpawnBladeClashExplosion(clashPt);
            SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.96f, 0f);
            SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.88f, 0f, 1.12f);
            SF4NativeBridge.Instance?.EmitHaptic(6, 0.98f); // critClashDoublePulse!
            ShowCallout("拼刀拉锯！", 0.78f);
            return true;
        }

        // Shared by direct play, AI, assisted controls and restored snapshots.
        // Keep the legacy move IDs on the wire, never turn a rejected skill into a free hit.
        private static bool IsCourtMove(MoveId move)
        {
            switch (move)
            {
                case MoveId.None:
                case MoveId.Jab: case MoveId.Cross: case MoveId.Finisher: case MoveId.Heavy:
                case MoveId.WeaponForward: case MoveId.WeaponUp: case MoveId.WeaponDown: case MoveId.WeaponBack:
                case MoveId.Kick: case MoveId.KickForward: case MoveId.KickUp: case MoveId.KickDown:
                case MoveId.KickBack: case MoveId.WakeupKick:
                case MoveId.ThrowForward: case MoveId.ThrowBack:
                case MoveId.RollForward: case MoveId.RollBack: case MoveId.DashForward: case MoveId.DashBack:
                case MoveId.ShogunDespotism: case MoveId.ShogunFierce:
                case MoveId.LegionShadowForward: case MoveId.LegionShadowDown:
                case MoveId.MonkeyHeavenlyPillar: case MoveId.EmperorBeastLunge:
                    return true;
                default:
                    return false;
            }
        }

        private void StartMove(int idx, SF4FighterController f, MoveId move, int chargeTicks = 0)
        {
            f.CourtReply = f.ReplyLanded = false;
            f.ActivePerilous = PerilousKind.None;
            f.IsCombatArtActive = false;
            f.IsDeathblowActive = false;
            groundWalkVelX[idx] = 0f;
            if (idx == 0)
            {
                if (move == lastPlayerMove) playerRepeatCount++;
                else { lastPlayerMove = move; playerRepeatCount = 1; }
            }
            if (CourtActive)
            {
                if (!IsCourtMove(move)) return;
                // No Iaido tiers or 99-tick Legion chain follow-up on a normal move.
                chargeTicks = 0;
            }
            var data = SF4HeroCatalog.FrameData(f.Hero, move, f.IsBeastForm, chargeTicks);
            f.CurrentMove = move;
            f.MoveAge = 0;
            if (CourtActive) { f.RiposteWindowTicks = f.ParryWindowTicks = 0; f.CatchTicks = 0; }
            f.MoveChargeTicks = chargeTicks;
            f.MoveConnected = false;
            f.MoveHitsLanded = 0;
            f.QueuedNextCombo = false;
            f.MoveStartedAirborne = f.transform.position.y > 0.08f;
            f.ShunGokuLocked = false;
            f.IsGuarding = false;
            f.IsCrouching = false;
            f.RiposteArmed = false;
            f.StaffStretch = 1f;
            if (move != MoveId.Heavy || chargeTicks <= 0)
            {
                f.IaidoTier = 0;
                f.IaidoPerfectRelease = false;
            }
            if (CourtActive)
            {
                float panP = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
                if (move == MoveId.ThrowForward || move == MoveId.ThrowBack)
                    SetPerilous(idx, f, PerilousKind.Grab, panP);
                else if (idx == 1 && !f.MoveStartedAirborne && !f.CourtReply &&
                         (move == MoveId.WeaponDown || move == MoveId.KickDown))
                    SetPerilous(idx, f, PerilousKind.Sweep, panP);
            }
            moveTriggeredPreSwingSfx[idx] = false;
            moveBlockedLast[idx] = false;
            evadeAwardedThisMove[idx] = false;
            int invulnDur = data.invulnEnd;
            if (idx == 0 && HasPlayerRelic(RelicWindStep) && (data.IsRoll || data.IsDash))
            {
                invulnDur += 4;
            }
            if (idx == 0 && HasPlayerSynergy(SynergyShadow) && (data.IsRoll || data.IsDash))
            {
                vfxPool?.SpawnAfterimage(f.PrimaryBodySkinnedMesh, new Color(0.55f, 1.85f, 3.20f, 1f), 0.28f);
            }
            if (invulnDur > 0) f.InvulnTicks = Mathf.Max(f.InvulnTicks, invulnDur);
            f.ResetBladeSample();
            f.PlayMoveAnimation(move);
            bool breaksBlockNow = data.breaksBlock
                || (!CourtActive && f.Hero == HeroId.XuXiao && (f.ShadowEmpowerTicks > 0 || f.WarSpiritStacks >= 3) && move == MoveId.Heavy);
            if (breaksBlockNow && !data.isShadowSkill && !data.IsThrow)
            {
                // Do NOT call SampleStrikeLimbPosition here — it would seed prevBladeBase/Tip on tick 0 windup!
                Vector3 warnPt = f.transform.position + new Vector3(f.Facing * 0.45f, 1.18f, 0f);
                vfxPool?.SpawnUnblockableGlint(warnPt);
                float pan = Mathf.Clamp(f.transform.position.x / 4.0f, -0.7f, 0.7f);
                SF4NativeBridge.Instance?.EmitSound("unblockableWarn", 0.84f, pan);
            }
        }

        private struct StrikeProbeResult
        {
            public bool valid;
            public bool isThrow;
            public bool isChain;
            public bool perchEvaded;
            public bool perfectEvaded;
            public HitZone hitZone;
            public Vector3 contactPt;
            // Visual-only data, captured before either fighter reacts to a trade.
            public Vector3 wuNormal;
            public SF4Collision.Capsule wuContactZone;
            public float wuEdgeAngle;
            public float hitBladeT;
            public MoveFrameData data;
            public int curSlice;
            public int allowedHits;
        }

        private bool IsVulnerableToCounter(SF4FighterController f)
        {
            if (f.CurrentMove == MoveId.None) return false;
            var d = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
            if (d.IsRoll || d.IsDash) return false;
            // Authentic Counter-Hit: catching opponent during attack startup OR whiffed late recovery!
            return f.MoveAge < d.startup || (f.MoveAge >= d.startup + d.active && !f.MoveConnected);
        }

        private int NextCombatRngPct()
        {
            uint x = combatRngState;
            x ^= x << 13;
            x ^= x >> 17;
            x ^= x << 5;
            combatRngState = x;
            return (int)(x % 100u);
        }

        private void TriggerPerfectEvadeReward(int evaderIdx, SF4FighterController evader, float pan)
        {
            int energyGain = Mathf.RoundToInt(18 * talents[evaderIdx].energyGainMult);
            evader.Energy = Mathf.Min(100, evader.Energy + energyGain);
            evader.GuaranteedCritReady = true;
            evader.PerfectDodgeCooldown = 28;
            Vector3 center = evader.transform.position + Vector3.up * 1.08f;
            Color evadeCyan = new Color(0.65f, 2.25f, 3.15f, 1f);
            vfxPool?.SpawnStateRing(center, evadeCyan, 0.20f, 1.45f, 0.28f);
            vfxPool?.SpawnAfterimage(evader.PrimaryBodySkinnedMesh, evadeCyan * 1.4f, 0.28f);
            stageAtmosphere?.TriggerImpactLight(center, evadeCyan, 6.8f, 0.18f);
            // Plan C: 0.32s @ 0.35x bullet-time dilation on Perfect Dodge!
            hitFeel?.TriggerDramaticFocus(center, 0.34f, 0.28f, 1.3f, 0.32f, 0.35f, evadeCyan, 0.64f);
            SF4NativeBridge.Instance?.EmitSound("midnightPhase", 0.84f, pan, 1.18f);
            SF4NativeBridge.Instance?.EmitHaptic(11, 0.90f); // perfectEvade!
            ShowCallout("极限闪避 · 破绽！", 0.72f);
        }

        private void StopCourtSwing(int side, int stun, float speed)
        {
            var f = fighters[side];
            f.CurrentMove = MoveId.None;
            f.MoveAge = f.MoveChargeTicks = f.MoveHitsLanded = 0;
            f.QueuedNextCombo = f.MoveConnected = f.RiposteArmed = false;
            f.IsManualGuarding = f.IsGuarding = false;
            f.RiposteWindowTicks = f.ParryWindowTicks = f.CatchTicks = 0;
            f.StunTicks = f.StunInitialTicks = stun;
            f.CourtBladeRecoil = false;
            f.ActivePerilous = PerilousKind.None;
            f.IsCombatArtActive = false;
            f.IsDeathblowActive = false;
            f.Velocity = Vector3.right * (-f.Facing * speed);
            riftImpactArmed[side] = false;
            riftArmorCharges[side] = 0;
            modernMoveScale[side] = 1f;
            actionBuffers[side].ClearOneShots();
            tempo[side].Pressure();
            f.InjectWeaponDeflection(.86f, -f.Facing);
        }

        private bool TryLiveCrossing(in StrikeProbeResult a, in StrikeProbeResult b)
        {
            // Both techniques must be in active frames. Use the stage plane for
            // shaft intersections, or the two confirmed simultaneous hit probes.
            fighters[0].SampleCrossing(out var h0, out var t0);
            fighters[1].SampleCrossing(out var h1, out var t1);
            if ((t0 - h0).sqrMagnitude < .0001f || (t1 - h1).sqrMagnitude < .0001f) return false;
            // Perspective alone cannot cancel two whiffs. Long tips may cross
            // on screen while the two weapons are in different depth planes.
            float reach = SF4Collision.WeaponLengthMeters(fighters[0].Hero, fighters[0].IsBeastForm)
                        + SF4Collision.WeaponLengthMeters(fighters[1].Hero, fighters[1].IsBeastForm);
            float spacing = Mathf.Abs(fighters[0].transform.position.x - fighters[1].transform.position.x);
            if (spacing > reach) return false;
            if (!a.valid && !b.valid)
            {
                float steelGap = SF4BladeClashDirector.SubFrameCapsuleSweepDistance(
                    h0, t0, h0, t0, h1, t1, h1, t1, out _);
                if (steelGap > .10f) return false;
            }
            float depth = (h0.z + t0.z + h1.z + t1.z) * .25f;
            h0.z = t0.z = h1.z = t1.z = depth;
            float gap = SF4BladeClashDirector.SubFrameCapsuleSweepDistance(h0, t0, h0, t0, h1, t1, h1, t1, out var pt);
            if (gap > .16f)
            {
                if (!a.valid || !b.valid) return false;
                pt = (a.contactPt + b.contactPt) * .5f;
            }
            int line0 = SF4CourtTempo.SwordLine(latestMoveX[0], fighters[0].Facing, fighters[0].GuardMeter);
            int line1 = SF4CourtTempo.SwordLine(latestMoveX[1], fighters[1].Facing, fighters[1].GuardMeter);
            bool grounded = !fighters[0].MoveStartedAirborne && !fighters[1].MoveStartedAirborne &&
                fighters[0].transform.position.y <= .04f && fighters[1].transform.position.y <= .04f;
            var result = SF4CourtTempo.ReadCrossing(line0, line1, fighters[0].CurrentMove, fighters[1].CurrentMove,
                fighters[0].GuardMeter, fighters[1].GuardMeter, grounded, out int winner);
            for (int side = 0; side < 2; side++)
            {
                var fighter = fighters[side];
                bool groundedSword = fighter.Hero == HeroId.WuYong && !fighter.MoveStartedAirborne &&
                                     fighter.transform.position.y <= .04f;
                int rivalLine = side == 0 ? line1 : line0;
                SF4CourtTempo.ResolveSide(side == 0 ? line0 : line1, rivalLine, result, side == winner,
                    out int cost, out int recovery, out float recoil);
                courtPlan[side].ObserveCrossing(rivalLine);
                StopCourtSwing(side, recovery, recoil);
                actionBuffers[side].choosingAfterCrossing = true;
                fighter.CourtBladeRecoil = groundedSword;
                fighter.GuardMeter = Mathf.Max(1, fighter.GuardMeter - cost);
            }
            courtCrossings++;
            hitStopTicks = 3;
            hitStopAttackerIdx = -1;
            int source = winner < 0 ? 0 : winner;
            var driver = fighters[source];
            var rival = fighters[1-source];
            Vector3 glint = CourtGuardContact(driver, rival, false);
            vfxPool?.SpawnCourtContact(CourtTouch.Crossing, glint, driver, incoming: rival, crossing: result);
            bool heavy = result == CourtCrossing.HeavyPress;
            bool turned = result == CourtCrossing.Yield;
            SF4NativeBridge.Instance?.EmitSound("blockClang",.90f,0f,heavy ? .83f : turned ? 1.25f : 1.12f);
            SF4NativeBridge.Instance?.EmitHaptic(3,heavy ? .96f : turned ? .5f : .64f);
            string cue = result switch
            {
                CourtCrossing.HeavyPress => winner == 0 ? "重压" : "被重压",
                CourtCrossing.Yield => winner == 0 ? "卸力" : "压空",
                CourtCrossing.Press => winner == 0 ? "压刀" : "失势",
                CourtCrossing.Hold => winner == 0 ? "守线" : "退让",
                _ => line0 > 0 ? "对压" : line0 < 0 ? "分刃" : "交锋"
            };
            ShowCallout(cue,.42f);
            hudDirty = true;
            return true;
        }

        // Only called after the engine has accepted a contact.
        private Vector3 CourtGuardContact(SF4FighterController def, SF4FighterController atk, bool kick)
        {
            def.SampleCrossing(out var a, out var b);
            atk.SampleCrossing(out var c, out var d);
            if (kick) c = d = atk.SampleStrikeLimbPosition(true);
            return SF4CourtSparks.GuardPoint(a, b, c, d, hitFeel != null ? hitFeel.MainCamera : null);
        }

        private static bool IsMidChainCourtAttack(SF4FighterController atk)
        {
            if (atk == null || atk.IsCombatArtActive || atk.IsDeathblowActive || atk.ActivePerilous != PerilousKind.None)
                return false;
            return atk.CurrentMove == MoveId.Jab
                || atk.CurrentMove == MoveId.Cross
                || atk.CurrentMove == MoveId.WeaponForward;
        }

        private void ResolveDeflection(int attacker, int defender, Vector3 pt, bool heavy, float pan, bool kick)
        {
            var atk = fighters[attacker];
            var def = fighters[defender];
#if UNITY_EDITOR
            // Capture accepted contact before recoil changes the displayed pose.
            def.SampleCrossing(out var guardBaseTest, out var guardTipTest);
            atk.SampleCrossing(out var attackBaseTest, out var attackTipTest);
            BothDeflectSerialForTest++;
            DeflectAxesForTest = (guardBaseTest, guardTipTest, attackBaseTest, attackTipTest);
#endif
            Vector3 spark = CourtGuardContact(def, atk, kick);
            bool assisted = def.CatchTicks > 0;
            bool strong = assisted && def.StrongCatch;
            def.StrongCatch = false;
            deflectStreak[defender]++;
            deflectStreakIdleTicks[defender] = 0;
            int streak = deflectStreak[defender];
            bool midChain = IsMidChainCourtAttack(atk) && !heavy;

            tempo[defender].Deflected(def.Hero, heavy, assisted, strong, def.GuardMeter, atk.GuardMeter,
                midChain, streak, out int gain, out int damage, out int stun, out float push, out string label);
            // A perfect deflect NEVER breaks the defender's own posture.
            def.GuardMeter = Mathf.Max(1, Mathf.Min(1000, def.GuardMeter + gain));
            atk.GuardMeter = Mathf.Max(0, atk.GuardMeter - damage);
            bool broken = atk.GuardMeter == 0;

            def.CatchTicks = def.ParryWindowTicks = def.ParryCooldownTicks = 0;
            neutralDeflectArmed[defender] = fixedCounterArmed[defender] = false;
            def.Energy = strong ? 0 : Mathf.Min(100, def.Energy + (midChain ? 10 : (assisted ? 12 : 20)));
            def.TriggerGuardImpactFlash();
            def.SetImpactContact(pt, midChain ? 0.42f : 0.62f, spark);
            def.InjectWeaponDeflection(midChain ? 0.28f : 0.46f, -def.Facing);
            BroadcastClothShockwave(pt, midChain ? 6.5f : 10.5f);
            hitStopAttackerIdx = -1;

            if (defender == 0)
            {
                parryCountP1++;
                courtDeflects++;
                if (!assisted && !p1AutoPilotActive) ++courtPrecise;
                if (broken) courtBreaks++;
            }

            if (midChain && !broken)
            {
                // Mid-chain deflect: keep the enemy's combo flowing for authentic "叮-叮-叮-当!" clashing rhythm!
                atk.MoveHitsLanded = Mathf.Max(atk.MoveHitsLanded, 1);
                atk.Velocity = Vector3.right * (-atk.Facing * push);
                atk.InjectWeaponDeflection(0.55f, -atk.Facing);
                hitStopTicks = 4;
                Color midGold = new Color(1.00f, 0.80f, 0.34f, 1f);
                vfxPool?.SpawnParryBurst(spark);
                vfxPool?.SpawnCourtContact(CourtTouch.Deflect, spark, def, false, incoming: kick ? null : atk);
                stageAtmosphere?.TriggerImpactLight(spark, midGold, 4.5f, 0.10f);
                float pitch = 1.00f + Mathf.Min(0.30f, streak * 0.06f);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.96f, pan, pitch);
                SF4NativeBridge.Instance?.EmitHaptic(3, 0.88f);
                ShowCallout(streak >= 3 ? $"连弹 x{streak}" : label, 0.38f);
                AddMartialStyle20(defender, MoveId.None, 165 + streak * 15, true);
                hudDirty = true;
                return;
            }

            // Finisher / Heavy deflect or Posture Break: full Sekiro spectacle + stagger + 24f instant riposte!
            StopCourtSwing(attacker, broken ? SF4CourtTempo.BreakTicks : stun, broken ? 0.4f : push);
            def.RiposteWindowTicks = SF4CourtTempo.ReplyTicks;
            hitStopTicks = broken ? 9 : 7;
            if (broken)
            {
                atk.DizzyTicks = SF4CourtTempo.BreakTicks;
                atk.GuardMeter = 420;
                SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.96f, pan);
            }
            Color parryGold = broken ? new Color(1.00f, 0.36f, 0.16f, 1f) : new Color(1.00f, 0.84f, 0.28f, 1f);
            hitFeel?.TriggerStarkFrame(-atk.Facing, broken ? 0.30f : 0.22f);
            hitFeel?.TriggerDramaticFocus(spark, 0.28f, 0.24f, 1.35f, 0.12f, 0.50f, parryGold, 0.78f);
            vfxPool?.SpawnParryBurst(spark);
            vfxPool?.SpawnCourtContact(broken ? CourtTouch.Break : strong ? CourtTouch.StrongCatch : CourtTouch.Deflect,
                spark, def, heavy, incoming: kick ? null : atk);
            stageAtmosphere?.TriggerBladeWindImpulse(pt, def.Facing, 1.15f);
            stageAtmosphere?.TriggerImpactLight(spark, parryGold, 8.5f, 0.18f);
            SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.98f, pan, 0.92f);
            SF4NativeBridge.Instance?.ScheduleSound("perfectParryRing", 0.76f, pan, 1.24f, 0.05f);
            SF4NativeBridge.Instance?.EmitHaptic(3, 1.0f);
            ShowCallout(broken ? "破势 · 按攻击键「忍杀」！" : (strong ? "强接 · " + label : label), broken ? 1.15f : 0.48f);
            AddMartialStyle20(defender, MoveId.None, assisted ? 160 : 250, true);
            hudDirty = true;
        }

        private void ResolveStrikesSymmetric()
        {
            if (koSequenceActive || matchOver || AnyChoreographyActive) return;

            bool p0CounterVulnBefore = IsVulnerableToCounter(fighters[0]);
            bool p1CounterVulnBefore = IsVulnerableToCounter(fighters[1]);

            ProbeStrikeHit(0, 1, out StrikeProbeResult p0);
            ProbeStrikeHit(1, 0, out StrikeProbeResult p1);

            if (CourtActive && ActiveBlade(0) && ActiveBlade(1) && TryLiveCrossing(p0, p1)) return;
            if (p0.perchEvaded)
            {
                fighters[1].Energy = Mathf.Min(100, fighters[1].Energy + 14);
                vfxPool?.SpawnRisingMotes(fighters[1].transform.position + Vector3.up * 0.4f, SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 8, 0.35f, 1.0f);
                SF4NativeBridge.Instance?.EmitHaptic(11, 0.72f);
                ShowCallout("攀棍闪避！", 0.55f);
            }
            if (p1.perchEvaded)
            {
                fighters[0].Energy = Mathf.Min(100, fighters[0].Energy + 14);
                vfxPool?.SpawnRisingMotes(fighters[0].transform.position + Vector3.up * 0.4f, SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 8, 0.35f, 1.0f);
                SF4NativeBridge.Instance?.EmitHaptic(11, 0.72f);
                ShowCallout("攀棍闪避！", 0.55f);
            }
            if (p0.perfectEvaded)
            {
                TriggerPerfectEvadeReward(1, fighters[1], Mathf.Clamp(fighters[1].transform.position.x / 4f, -0.7f, 0.7f));
            }
            if (p1.perfectEvaded)
            {
                TriggerPerfectEvadeReward(0, fighters[0], Mathf.Clamp(fighters[0].transform.position.x / 4f, -0.7f, 0.7f));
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
                    fighters[0].Velocity = new Vector3(-fighters[0].Facing * 5.6f, 0f, 0f);
                    fighters[1].Velocity = new Vector3(-fighters[1].Facing * 5.6f, 0f, 0f);
                    hitStopTicks = 7;
                    hitStopAttackerIdx = -1;
                    Vector3 mid = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f + Vector3.up * 1.1f;
                    Color techCyan = new Color(0.85f, 1.95f, 2.85f, 1f);
                    vfxPool?.SpawnParryBurst(mid);
                    stageAtmosphere?.TriggerImpactLight(mid, techCyan, 7.0f, 0.14f);
                    hitFeel?.TriggerDramaticFocus(mid, 0.26f, 0.22f, 1.0f, 0.10f, 0.58f, techCyan, 0.58f);
                    SF4NativeBridge.Instance?.EmitSound("bladeClashGrind", 0.90f, 0f);
                    SF4NativeBridge.Instance?.EmitHaptic(6, 0.90f); // critClashDoublePulse!
                    ShowCallout("拆 投！", 0.72f);
                    return;
                }
            }

            bool isTrade = p0.valid && p1.valid;
            hitStopAttackerIdx = -1;
            bool p1DeferredKo = p0.valid && ApplyStrikeHit(0, 1, p0, p1CounterVulnBefore, deferKo: isTrade, suppressChoreo: isTrade);
            bool p2DeferredKo = p1.valid && ApplyStrikeHit(1, 0, p1, p0CounterVulnBefore, deferKo: isTrade, suppressChoreo: isTrade);
            if (isTrade) hitStopAttackerIdx = -1;

            if (p1DeferredKo || p2DeferredKo)
            {
                ResolveDeferredKoOrDoubleKo();
            }
        }

        private void ProbeStrikeHit(int atkIdx, int defIdx, out StrikeProbeResult res)
        {
            res = default;
            res.hitBladeT = 0.5f;
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (atk.CurrentMove == MoveId.None) return;

            var data = SF4HeroCatalog.FrameData(atk.Hero, atk.CurrentMove, atk.IsBeastForm, atk.MoveChargeTicks);
            if (data.active <= 0 || data.hitCount <= 0) return;
            if (atk.MoveAge < data.startup || atk.MoveAge >= data.startup + data.active) return;

            // Liu Quanwei Ranged fires an independent 3D Shadow Kunai projectile (resolved in StepCombatProps60Hz)
            if (atk.CurrentMove == MoveId.Ranged && atk.Hero == HeroId.LiuQuanwei) return;

            // 瞬狱杀: damage ONLY after a successful catch, one hit per flash-step sword beat (whiff = no damage).
            if (atk.CurrentMove == MoveId.Phase2Ultimate && atk.Hero == HeroId.WuYong)
            {
                if (!atk.ShunGokuLocked || def.Health <= 0) return;
                int relBeat = atk.MoveAge - data.startup;
                int sgHits = Mathf.Max(1, data.hitCount);
                if (relBeat < 0 || relBeat % UltimateCatalog.WuYongSlashSpacing != 0 || atk.MoveHitsLanded >= sgHits) return;
                res.valid = true;
                res.hitZone = HitZone.Mid;
                res.contactPt = def.transform.position + Vector3.up * 1.05f;
                res.hitBladeT = 0.85f;
                res.data = data;
                res.allowedHits = sgHits;
                res.curSlice = Mathf.Clamp(relBeat / UltimateCatalog.WuYongSlashSpacing, 0, sgHits - 1);
                return;
            }

            float dxSigned = (def.transform.position.x - atk.transform.position.x) * atk.Facing;
            float absDx = Mathf.Abs(def.transform.position.x - atk.transform.position.x);

            // Xuanyuan (SunDeng) perch pillar can be shattered by Heavy, RiftImpact, KickDown (sweeping the staff base!), or High anti-airs!
            bool shattersPerchBase = atk.CurrentMove == MoveId.Heavy
                || atk.CurrentMove == MoveId.KickDown
                || riftImpactArmed[atkIdx];
            if (def.IsMonkeyPerched && def.transform.position.y >= 0.85f && !data.isHigh && !data.isPhase2Ultimate && !atk.MoveStartedAirborne
                && !shattersPerchBase
                && atk.CurrentMove != MoveId.MonkeyHeavenlyPillar && atk.CurrentMove != MoveId.EmperorTransform)
            {
                if (atk.MoveAge == data.startup && dxSigned >= -0.25f && absDx <= 2.35f)
                {
                    res.perchEvaded = true;
                }
                return;
            }

            // Perfect Evade ("极限闪避!") when defender's Roll / Back-Dash i-frames dodge right through an active strike!
            if (!evadeAwardedThisMove[atkIdx] && !data.IsThrow && def.InvulnTicks > 0
                && (def.CurrentMove == MoveId.RollForward || def.CurrentMove == MoveId.RollBack || def.CurrentMove == MoveId.DashBack)
                && dxSigned >= -0.35f && absDx <= 2.25f)
            {
                evadeAwardedThisMove[atkIdx] = true;
                res.perfectEvaded = true;
                return;
            }

            // High attacks whiff cleanly over a manual crouching defender (airborne attacks are Overheads and NEVER duckable!)
            if (data.isHigh && def.IsCrouching && !atk.MoveStartedAirborne && atk.transform.position.y <= 0.12f
                && atk.CurrentMove != MoveId.WeaponUp && atk.CurrentMove != MoveId.MonkeyAscensionPlunge && atk.CurrentMove != MoveId.MonkeyHeavenlyPillar)
            {
                if (!evadeAwardedThisMove[atkIdx] && dxSigned >= -0.20f && absDx <= 2.35f)
                {
                    evadeAwardedThisMove[atkIdx] = true;
                    res.perfectEvaded = true;
                }
                return;
            }

            int allowedHits = Mathf.Max(1, data.hitCount);
            if (atk.MoveHitsLanded >= allowedHits) return;
            int hitSpacing = Mathf.Max(1, data.active / allowedHits);
            if (atk.MoveHitsLanded > 0 && (atk.MoveAge - data.startup) < atk.MoveHitsLanded * hitSpacing) return;

            HitZone hitZone = data.isHigh ? HitZone.High : (data.isLow ? HitZone.Low : HitZone.Mid);
            Vector3 contactPt = def.transform.position + new Vector3(-atk.Facing * 0.22f, 1.08f, 0f);
            float hitBladeT = 0.5f;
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
                if (defEvadingLow && !evadeAwardedThisMove[atkIdx] && dxSigned >= 0.35f && dxSigned <= 4.35f)
                {
                    evadeAwardedThisMove[atkIdx] = true;
                    res.perfectEvaded = true;
                }
                hitValid = dxSigned >= -0.25f && dxSigned <= 4.35f
                    && !defEvadingLow && !def.IsMonkeyPerched
                    && def.transform.position.y <= 0.65f
                    && def.KnockdownTicks == 0 && def.InvulnTicks == 0;
            }
            else if (def.IsMonkeyPerched && shattersPerchBase && dxSigned >= -0.15f && absDx <= SF4Collision.WeaponLengthMeters(atk.Hero, atk.IsBeastForm) + 0.45f)
            {
                // Striking the grounded staff pillar base directly shatters Xuanyuan's perch!
                hitValid = true;
                hitZone = HitZone.Low;
                contactPt = new Vector3(def.transform.position.x, 0.55f, 0f);
                hitBladeT = 0.80f;
            }
            else
            {
                float denom = Mathf.Max(1, data.active - 1);
                float prevT = Mathf.Clamp01((atk.MoveAge - 1 - data.startup) / denom);
                float curT = Mathf.Clamp01((atk.MoveAge - data.startup) / denom);
                bool hitsDownedNow = data.hitsDowned || (atk.Hero == HeroId.XuXiao && atk.MoveChargeTicks == 99);
                hitValid = SF4Collision.TestStrikeContact(atk, def, atk.CurrentMove, prevT, curT, hitsDownedNow, out hitZone, out contactPt, out hitBladeT);
            }

            if (!hitValid) return;

            res.valid = true;
            res.isThrow = data.IsThrow;
            res.isChain = isChain;
            res.hitZone = hitZone;
            res.contactPt = contactPt;
            if (atk.Hero == HeroId.WuYong && !data.IsKick && !data.IsThrow && data.move != MoveId.Ranged)
            {
                // Reconstruct the outward normal from the contact midpoint and its hurt capsule.
                SF4Collision.GetHurtCapsules(def, out var wuHead, out var wuTorso, out var wuLegs);
                var zone = hitZone == HitZone.High ? wuHead : (hitZone == HitZone.Low ? wuLegs : wuTorso);
                res.wuContactZone = zone;
                Vector3 axis = zone.b - zone.a;
                float u = Mathf.Clamp01(Vector3.Dot(contactPt - zone.a, axis) / Mathf.Max(1e-6f, axis.sqrMagnitude));
                Vector3 outward = contactPt - (zone.a + axis * u);
                res.wuNormal = outward.sqrMagnitude > 1e-6f ? outward.normalized : new Vector3(-atk.Facing, 0f, 0f);
                // Unlike SampleBladeSegment, this read doesn't advance the collision sweep.
                atk.SampleDisplayBlade(out var wuRoot, out var wuTip);
                Vector3 edge = wuTip - wuRoot;
                res.wuEdgeAngle = edge.x * edge.x + edge.y * edge.y > 0.0025f
                    ? Mathf.Atan2(edge.y, edge.x) * Mathf.Rad2Deg : -18f * atk.Facing;
            }
            res.hitBladeT = hitBladeT;
            res.data = data;
            res.allowedHits = allowedHits;
            res.curSlice = Mathf.Clamp((atk.MoveAge - data.startup) / hitSpacing, 0, allowedHits - 1);
        }

        private bool ApplyStrikeHit(int atkIdx, int defIdx, in StrikeProbeResult probe, bool defWasCounterVulnerable, bool deferKo, bool suppressChoreo)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            var data = probe.data;
            HitZone hitZone = probe.hitZone;
            Vector3 contactPt = probe.contactPt;
            bool wuBlade = probe.wuNormal.sqrMagnitude > 0.5f;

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
            bool warSpiritBreak = !CourtActive && atk.Hero == HeroId.XuXiao && atk.WarSpiritStacks >= 3
                && (data.move == MoveId.Heavy || data.move == MoveId.LegionShadowForward);
            bool breaksBlockNow = data.breaksBlock
                || (!CourtActive && atk.Hero == HeroId.XuXiao && atk.ShadowEmpowerTicks > 0 && data.move == MoveId.Heavy)
                || warSpiritBreak;
            float pan = Mathf.Clamp(contactPt.x / 4.0f, -0.7f, 0.7f);
            // Legacy variants must not intercept ordinary hits before Court defence.
            var atkMods20 = CourtActive ? default : dualStance20.GetCurrentModifiers(atkIdx, atk.Health, atk.MaxHealth);
            var defMods20 = CourtActive ? default : dualStance20.GetCurrentModifiers(defIdx, def.Health, def.MaxHealth);
            if (defMods20.hasHeavyGuardPoint && def.CurrentMove == MoveId.Heavy && def.MoveAge <= 14 && !data.isPhase2Ultimate && !probe.isThrow)
            {
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + 180);
                def.TriggerGuardImpactFlash();
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.90f, pan);
                AddMartialStyle20(defIdx, MoveId.Heavy, 220, true);
                ShowCallout("玄铁盾当身！", 0.75f);
                hudDirty = true;
                return false;
            }
            if (atkMods20.hasHookReturnPull && Mathf.Abs(def.transform.position.x - atk.transform.position.x) > 1.05f)
            {
                float pDir = Mathf.Sign(atk.transform.position.x - def.transform.position.x);
                def.transform.position += new Vector3(pDir * 0.34f, 0f, 0f);
                ShowCallout("双钩锁拽！", 0.60f);
            }

            // Wu Yong ShogunDespotism frontal damage absorption (ticks 0..24: absorbs incoming frontal strikes into Shadow Energy!)
            if (!config.enable20ClashBind && def.Hero == HeroId.WuYong && def.CurrentMove == MoveId.ShogunDespotism && def.MoveAge <= 24
                && !data.isPhase2Ultimate && (atk.transform.position.x - def.transform.position.x) * def.Facing >= -0.25f)
            {
                if (probe.isChain) propsDirector?.CancelChain(atkIdx);
                def.Energy = Mathf.Min(100, def.Energy + 14);
                def.TriggerGuardImpactFlash();
                Color wuCol = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
                vfxPool?.SpawnStateRing(contactPt, wuCol * 1.6f, 0.20f, 1.35f, 0.28f);
                stageAtmosphere?.TriggerImpactLight(contactPt, wuCol * 1.8f, 7.2f, 0.16f);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.88f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(3, 0.86f);
                ShowCallout("霸道吞噬！", 0.65f);
                return false;
            }

            // Resolve a timed defence only on a validated offensive contact.
            // Throws and Perilous Sweeps cannot be deflected (Sweeps must be Jump-Stomped).
            // Perilous Thrusts allow only a tight late deflect (or Mikiri Counter).
            if (CourtActive && (atk.ActivePerilous == PerilousKind.Thrust || atk.ActivePerilous == PerilousKind.Sweep))
            {
                breaksBlockNow = true;
            }
            bool thrustDeflectAllowed = atk.ActivePerilous != PerilousKind.Thrust || def.ParryWindowTicks >= 8;
            if (CourtActive && def.CurrentMove == MoveId.None && def.StunTicks == 0 &&
                def.DizzyTicks == 0 && def.KnockdownTicks == 0 && !data.IsThrow &&
                atk.ActivePerilous != PerilousKind.Sweep && thrustDeflectAllowed &&
                (!data.isLow || def.IsCrouching) && (!data.isOverhead || !def.IsCrouching) &&
                (CatchWindow(defIdx) || (def.IsGuarding && def.ParryWindowTicks > 0 && neutralDeflectArmed[defIdx])))
            {
                ResolveDeflection(atkIdx, defIdx, contactPt, heavy, pan, data.IsKick);
                return false;
            }

            // Fixed Directional Skill-Counter (`→ + Guard` 迎刃识破) + One-Tap Neutral Tsushima Just-Deflect (`御`)!
            bool isSkillOrHeavyStrike = data.isShadowSkill || data.isPhase2Ultimate || heavy;
            bool fixedCounterHit = (!breaksBlockNow || (fixedCounterArmed[defIdx] && data.isShadowSkill && !data.IsThrow))
                && def.IsGuarding && def.ParryWindowTicks > 0 && fixedCounterArmed[defIdx];
            bool neutralDeflectHit = !fixedCounterHit && !breaksBlockNow && !data.isPhase2Ultimate && !data.IsThrow
                && def.IsGuarding && def.ParryWindowTicks > 0 && !fixedCounterArmed[defIdx];
            if (!CourtActive && (fixedCounterHit || neutralDeflectHit))
            {
                if (probe.isChain) propsDirector?.CancelChain(atkIdx);
                bool wasFixedCounter = fixedCounterHit;
                fixedCounterArmed[defIdx] = false;
                neutralDeflectArmed[defIdx] = false;
                def.ParryWindowTicks = 0;
                def.ParryCooldownTicks = wasFixedCounter ? 12 : 16;
                def.RiposteWindowTicks = wasFixedCounter ? (isSkillOrHeavyStrike ? 22 : 18) : 12;
                def.GuardMeter = Mathf.Min(1000, def.GuardMeter + (wasFixedCounter ? (isSkillOrHeavyStrike ? 320 : 240) : 190));
                float parryEnMult = talents[defIdx].energyGainMult * (defIdx == 0 && HasPlayerRelic(RelicShadowSurge) ? 1.35f : 1f);
                def.Energy = Mathf.Min(100, def.Energy + Mathf.RoundToInt((wasFixedCounter ? (isSkillOrHeavyStrike ? 30 : 22) : 16) * parryEnMult));
                def.TriggerGuardImpactFlash();
                def.SetImpactContact(contactPt, 0.62f);
                atk.InjectWeaponDeflection(wasFixedCounter ? 1.40f : 1.15f, -atk.Facing);
                def.InjectWeaponDeflection(0.55f, -def.Facing);
                BroadcastClothShockwave(contactPt, wasFixedCounter ? 12.5f : 10.5f);
                atk.CurrentMove = MoveId.None; riftImpactArmed[atkIdx] = false; riftArmorCharges[atkIdx] = 0; modernMoveScale[atkIdx] = 1f;
                // GOTY Sprint 1: Perfect Parry / Fixed Counter ("迎刃识破") shatters 35% of attacker's Posture!
                int parryPostureShred = wasFixedCounter ? 350 : 240;
                atk.GuardMeter = Mathf.Max(0, atk.GuardMeter - parryPostureShred);
                int baseParryStun = wasFixedCounter ? (isSkillOrHeavyStrike ? 36 : 30) : 24;
                int parryStun = (defIdx == 0 && HasPlayerRelic(RelicThunderParry)) ? baseParryStun + 8 : baseParryStun;
                if (atk.GuardMeter == 0)
                {
                    atk.DizzyTicks = 66;
                    atk.StunTicks = 66;
                    atk.StunInitialTicks = 66;
                    atk.GuardMeter = 420;
                    TriggerBurnoutState(atkIdx, atk);
                    vfxPool?.SpawnGuardBreakShatter(contactPt, -atk.Facing);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.96f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(4, 1.0f);
                }
                else
                {
                    atk.StunTicks = parryStun;
                    atk.StunInitialTicks = parryStun;
                }
                if (defIdx == 0 && (HasPlayerRelic(RelicThunderParry) || HasPlayerSynergy(SynergyThunder)) && atk.Health > 0)
                {
                    bool thunderSyn = HasPlayerSynergy(SynergyThunder);
                    int boltDmg = (HasPlayerRelic(RelicThunderParry) ? 220 : 0) + (thunderSyn ? 160 : 0);
                    if (thunderSyn) def.Energy = Mathf.Min(100, def.Energy + 18);
                    atk.Health = Mathf.Max(0, atk.Health - boltDmg);
                    RecordHitPopup(atkIdx, boltDmg, kind: 3, atk.transform.position + Vector3.up * 1.15f);
                    vfxPool?.SpawnLightning(atk.transform.position + Vector3.up * 0.4f, new Color(0.70f, 2.25f, 3.25f, 1f), thunderSyn ? 3.4f : 2.8f, 0.34f);
                    RelicSpecialTriggersP1++;
                    if (!deferKo) CheckDefeatOrRevive(defIdx, atkIdx, pan);
                }
                stageAtmosphere?.TriggerBladeWindImpulse(contactPt, -atk.Facing, 1.35f);
                int stopFrames = wasFixedCounter ? (isSkillOrHeavyStrike ? 9 : 7) : 6;
                hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, stopFrames) : stopFrames;
                AddMartialStyle20(defIdx, MoveId.None, wasFixedCounter ? 260 : 190, true);
                if (defIdx == 0)
                {
                    parryCountP1++;
                    ReportMasterTrialEvent(MasterTrialEventType.FixedParrySuccess);
                    if (burnoutTicks[0] > 0) ReportMasterTrialEvent(MasterTrialEventType.BurnoutSurvivalBlock);
                    if (config.comboTrialId == 2 && comboTrialStep < 3)
                    {
                        comboTrialStep = 3;
                        hudDirty = true;
                        ShowCallout("试炼达成！", 1.15f);
                    }
                }
                Color parryTint = isSkillOrHeavyStrike ? new Color(1.00f, 0.84f, 0.28f, 1f) : new Color(1.00f, 0.88f, 0.48f, 1f);
                hitFeel?.TriggerStarkFrame(-atk.Facing, isSkillOrHeavyStrike ? 0.34f : 0.26f);
                hitFeel?.TriggerImpact(new Vector2(-atk.Facing, 0.22f), true, true, isBlock: true, edgeTint: parryTint);
                hitFeel?.TriggerDramaticFocus(contactPt, 0.36f, 0.34f, 1.55f, 0.16f, 0.42f, parryTint, 0.82f, -atk.Facing * 14f);
                stageAtmosphere?.TriggerImpactLight(contactPt, parryTint, 10.5f, 0.20f);
                vfxPool?.SpawnParryBurst(contactPt);
                SF4NativeBridge.Instance?.EmitSound("perfectParryRing", 0.98f, pan);
                SF4NativeBridge.Instance?.ScheduleSound("perfectParryRing", 0.76f, pan, 1.24f, 0.065f);
                SF4NativeBridge.Instance?.EmitHaptic(3, 1.0f);
                string counterLabel = wasFixedCounter ? (isSkillOrHeavyStrike ? "识破反制！" : "迎刃识破！") : "完美招架！";
                string parryBanner = (defIdx == 0 && HasPlayerSynergy(SynergyThunder))
                    ? "雷鸣共鸣 · 天雷一闪！"
                    : (defIdx == 0 && HasPlayerRelic(RelicThunderParry) ? "雷鸣识破！" : counterLabel);
                ShowCallout(parryBanner, 0.90f);
                return false;
            }

            bool isLowNow = data.isLow && !atk.MoveStartedAirborne;
            bool isOverheadNow = data.isOverhead || atk.MoveStartedAirborne;
            bool passiveBroken = passiveGuardOnly[defIdx]
                && (isSkillOrHeavyStrike || data.move == MoveId.Heavy || data.move == MoveId.Finisher || isLowNow || isOverheadNow);
            bool lowBeatsStandingGuard = isLowNow && !def.IsCrouching;
            bool overheadBeatsCrouch = isOverheadNow && def.IsCrouching;
if (riftImpactArmed[defIdx] && def.CurrentMove == MoveId.Heavy && riftArmorCharges[defIdx] > 0
&& !breaksBlockNow && !data.isPhase2Ultimate && !data.IsThrow)
{
riftArmorCharges[defIdx] = 0;
int absorbDmg = Mathf.Max(15, data.damage * 35 / 100);
def.Health = Mathf.Max(1, def.Health - absorbDmg);
def.TriggerGuardImpactFlash();
ShowCallout("刚体硬抗！", 0.55f);
hudDirty = true;
return false;
}
bool cornerWallSplat = riftImpactArmed[atkIdx] && Mathf.Abs(def.transform.position.x) >= ArenaHalfWidth - 0.92f;
if (cornerWallSplat) breaksBlockNow = true;
            // Standard Block / Chip Damage / Guard Break check!
            if (!breaksBlockNow && def.IsGuarding && def.DizzyTicks == 0 && !passiveBroken && !lowBeatsStandingGuard && !overheadBeatsCrouch)
            {
                moveBlockedLast[atkIdx] = true;
                if (probe.isChain) propsDirector?.CancelChain(atkIdx);
                bool lowBlockedByCrouch = isLowNow && def.IsCrouching;
                int baseDrain = (data.move == MoveId.Heavy || data.move == MoveId.Finisher) ? 420
                    : (data.isPhase2Ultimate ? Mathf.Max(150, 680 / Mathf.Max(1, probe.allowedHits)) : (data.isShadowSkill ? 320 : 145));
                int rawDrain = lowBlockedByCrouch ? 0 : baseDrain;
                if (CourtActive)
                {
                    tempo[defIdx].Pressure();
                    if (defIdx == 0) courtBlocks++;
#if UNITY_EDITOR
                    BothBlockSerialForTest++;
#endif
                    rawDrain = lowBlockedByCrouch ? 80 : heavy ? 285 : 160;
                    if (atk.CourtReply && atk.Hero == HeroId.XuXiao) rawDrain = 490;
                    if (atk.IsCombatArtActive)
                    {
                        bool isMortalDraw = data.move == MoveId.ShogunFierce || data.move == MoveId.LegionShadowForward
                            || data.move == MoveId.LegionShadowDown || data.move == MoveId.MonkeyHeavenlyPillar
                            || data.move == MoveId.EmperorBeastLunge;
                        if (isMortalDraw)
                        {
                            rawDrain = SF4CourtTempo.MortalDrawPostureDamage;
                            vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -18f : 198f, 1.75f, new Color(1.00f, 0.24f, 0.14f, 1f));
                        }
                        else
                        {
                            rawDrain = SF4CourtTempo.IchimonjiPostureDamage;
                            atk.GuardMeter = Mathf.Min(1000, atk.GuardMeter + SF4CourtTempo.IchimonjiSelfPostureGain);
                        }
                    }
                }
                float crimsonEdgeMult = (atkIdx == 0 && HasPlayerRelic(RelicCrimsonEdge)) ? 1.50f : 1.0f;
                float flameSynMult = (atkIdx == 0 && HasPlayerSynergy(SynergyFlame)) ? 1.35f : 1.0f;
                float defMetaGuardScale = (defIdx == 0) ? (10000f / config.EffectivePlayerMetaGuardBps) : 1.0f;
                int drain = Mathf.RoundToInt(rawDrain * talents[defIdx].guardDrainMult * crimsonEdgeMult * flameSynMult * defMetaGuardScale);
                if (atkIdx == 0 && HasPlayerSynergy(SynergyFlame) && (data.move == MoveId.Heavy || data.move == MoveId.Finisher))
                {
                    vfxPool?.SpawnStateRing(contactPt, new Color(3.2f, 0.72f, 0.16f, 1f), 0.25f, 1.95f, 0.30f);
                }
                if (atkMods20.postureShredMult > 1.01f) drain = Mathf.RoundToInt(drain * atkMods20.postureShredMult);
                // 四极武道 · 徐骁「镇狱重盾」：举盾防反架势损耗 -28% + 盾牌金铁震波；前重/前踢「镇狱盾冲」破防 +35%！
                if (!CourtActive && def.Hero == HeroId.XuXiao)
                {
                    drain = Mathf.Max(20, Mathf.RoundToInt(drain * 0.72f));
                    Vector3 shieldPt = def.HeadgearRig != null && def.HeadgearRig.SignatureWeaponTransform != null
                        ? def.HeadgearRig.SignatureWeaponTransform.position
                        : contactPt;
                    vfxPool?.SpawnShieldBashBurst(shieldPt, def.Facing, guardImpactOnly: true);
                }
                if (!CourtActive && atk.Hero == HeroId.XuXiao && (data.move == MoveId.WeaponForward || data.move == MoveId.KickForward))
                {
                    drain = Mathf.RoundToInt(drain * 1.35f);
                    vfxPool?.SpawnShieldBashBurst(contactPt, atk.Facing, guardImpactOnly: false);
                }
                else if (!CourtActive && atk.Hero == HeroId.SunDeng && data.IsKick)
                {
                    drain = Mathf.RoundToInt(drain * 1.12f);
                    vfxPool?.SpawnQigongPalmBurst(contactPt, atk.Facing, heavy: false);
                }
                def.GuardMeter = Mathf.Max(0, def.GuardMeter - drain);
                def.TriggerGuardImpactFlash();
                def.BlockSlideTicks = 12;
                Vector3 guardGlint = CourtActive ? CourtGuardContact(def, atk, data.IsKick) : contactPt;
                def.SetImpactContact(contactPt, 0.50f, guardGlint);
                atk.InjectWeaponDeflection(heavy ? 1.05f : 0.68f, -atk.Facing);
                def.InjectWeaponDeflection(heavy ? 0.48f : 0.28f, -def.Facing);
                BroadcastClothShockwave(contactPt, heavy ? 7.8f : 4.2f);

                // Authentic Block Chip Damage (Mortal Draw pierces 25% through block in CourtActive; never kills on chip!)
                bool isMortalDrawBlock = CourtActive && atk.IsCombatArtActive
                    && (data.move == MoveId.ShogunFierce || data.move == MoveId.LegionShadowForward
                        || data.move == MoveId.LegionShadowDown || data.move == MoveId.MonkeyHeavenlyPillar
                        || data.move == MoveId.EmperorBeastLunge);
                bool chipImmune = defIdx == 0 && ((config.riftModifierMask & 4) != 0 || HasPlayerRelic(RelicSteelBastion) || HasPlayerRelic(RelicVampiricGuard));
                int chipDmg = isMortalDrawBlock
                    ? Mathf.Max(1, data.damage / 4)
                    : (CourtActive || lowBlockedByCrouch || data.IsKick || chipImmune)
                        ? 0
                        : Mathf.RoundToInt(data.damage * (atk.ShadowEmpowerTicks > 0 || data.isShadowSkill ? 0.22f : 0.10f));
                if (chipDmg > 0 && def.Health > 1)
                {

                    def.Health = Mathf.Max(1, def.Health - chipDmg);
                }
                    if (!CourtActive && burnoutTicks[defIdx] > 0 && def.Health > 1) { def.Health = Mathf.Max(1, def.Health - 25); }
                if (defIdx == 0 && HasPlayerRelic(RelicVampiricGuard) && vampiricGuardCdTicks == 0 && def.GuardMeter > 0)
                {
                    vampiricGuardCdTicks = 12;
                    def.Health = Mathf.Min(def.MaxHealth, def.Health + 45);
                    def.Energy = Mathf.Min(100, def.Energy + 6);
                    RecordHealPopup(0, 45);
                }

                // Corner pushback recoil onto attacker (full recoil on final hit; gentle on intermediate multi-hits!)
                if (Mathf.Abs(def.transform.position.x) >= ArenaHalfWidth - 0.14f)
                {
                    float cornerRecoil = isFinalHitOfMove ? 4.4f : 1.5f;
                    atk.Velocity = new Vector3(-atk.Facing * cornerRecoil, atk.Velocity.y, 0f);
                }

                // Liu Quanwei Beast Form 12% lifesteal on blocked claw strikes too!
                if (!CourtActive && atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick)
                {
                    int heal = Mathf.RoundToInt(data.damage * 0.12f);
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                    RecordHealPopup(atkIdx, heal);
                    vfxPool?.SpawnLifestealMotes(contactPt, atk.transform.position + Vector3.up * 1.15f, new Color(0.28f, 2.35f, 1.25f, 1f));
                }

                if (def.GuardMeter == 0)
                {
                    if (atkIdx == 0 && config.comboTrialId == 3 && comboTrialStep < 3)
                    {
                        comboTrialStep = 3;
                        hudDirty = true;
                    }
                    def.IsGuarding = false;
                    // GOTY Sprint 1: 1.10s Stagger Breakdown ("架势崩解") -> Heavy triggers Cinematic Deathblow (or defender Shadow Bursts out!)
                    if (CourtActive && atkIdx == 0) courtBreaks++;
                    int breakDur = CourtActive ? SF4CourtTempo.BreakTicks : 66;
                    def.StunTicks = breakDur;
                    if (!CourtActive) TriggerBurnoutState(defIdx, def);
                    def.StunInitialTicks = breakDur;
                    def.DizzyTicks = breakDur;
                    def.GuardMeter = 420;
                    def.TriggerHitRecoil(atk.Facing, true, hitZone == HitZone.High, hitZone == HitZone.Low);
                    hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, 9) : 9;
                    if (!deferKo) hitStopAttackerIdx = atkIdx;
                    Color shatterCol = new Color(3.2f, 0.55f, 0.22f, 1f);
                    hitFeel?.TriggerStarkFrame(atk.Facing, 0.28f);
                    hitFeel?.TriggerImpact(new Vector2(atk.Facing, 0.15f), true, true, edgeTint: shatterCol);
                    hitFeel?.TriggerDramaticFocus(contactPt, 0.42f, 0.38f, 1.8f, 0.18f, 0.44f, shatterCol, 0.86f);
                    stageAtmosphere?.TriggerBladeWindImpulse(contactPt, atk.Facing, 1.55f);
                    if (CourtActive)
                    {
                        Vector3 spark = guardGlint;
                        stageAtmosphere?.TriggerImpactLight(spark, new Color(1.3f,.32f,.06f), 2.8f, .082f);
                        vfxPool?.SpawnCourtContact(CourtTouch.Break, spark, def, true, incoming: data.IsKick ? null : atk);
                    }
                    else
                    {
                        stageAtmosphere?.TriggerImpactLight(contactPt, shatterCol, 9.8f, 0.24f);
                        vfxPool?.SpawnGuardBreakShatter(contactPt, atk.Facing);
                        vfxPool?.SpawnRisingMotes(def.transform.position + Vector3.up * 1.75f, new Color(3.2f, 2.4f, 0.55f, 1f), 6, 0.24f, 0.85f);
                    }
                    RecordHitPopup(defIdx, 0, kind: 4, contactPt);
                    SF4NativeBridge.Instance?.EmitSound("guardBreak", 0.96f, pan);
                    SF4NativeBridge.Instance?.ScheduleSound("shadowSubBass", 0.82f, pan, 0.85f, 0.035f);
                    SF4NativeBridge.Instance?.EmitHaptic(4, 1.0f); // guardBreakShatter!
                    ShowCallout(CourtActive ? "破势 · 按攻击键「忍杀」！" : "架势崩解 · 重击一闪处决！", 1.15f);
                    hudDirty = true;
                }
                else
                {
                    // Prevent multi-hit subsequent blocked ticks from resetting full blockstun every hit (preserves true frame advantage!)
                    int appliedBlockStun = (atk.MoveHitsLanded > 1 && !isFinalHitOfMove)
                        ? Mathf.Max(8, data.blockStunTicks / 2)
                        : Mathf.Max(10, data.blockStunTicks);
                    def.StunTicks = Mathf.Max(def.StunTicks, appliedBlockStun);
                    def.StunInitialTicks = def.StunTicks;
                    def.Velocity = new Vector3(atk.Facing * (isFinalHitOfMove ? (heavy ? 5.2f : 3.6f) : 1.4f), 0f, 0f);
                    int blockStop = Mathf.Clamp(Mathf.RoundToInt(data.hitStop * 0.58f), 3, 6);
                    hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, blockStop) : blockStop;
                    hitFeel?.TriggerImpact(new Vector2(atk.Facing, 0f), heavy, false, isBlock: true);
                    if (CourtActive)
                        vfxPool?.SpawnCourtContact(CourtTouch.Guard, guardGlint, def, heavy, incoming: data.IsKick ? null : atk);
                    else if (wuBlade)
                        vfxPool?.SpawnWuContact(contactPt, probe.wuNormal, probe.wuEdgeAngle,
                            heavy ? 0.55f : 0.20f, blocked: true, armored: true, shadow: false, finish: false);
                    else
                        vfxPool?.SpawnSparkImpact(contactPt, new Color(1.5f, 1.9f, 2.5f, 1f), heavy ? 1.30f : 1.05f, 0.24f, heavy: false, new Vector3(atk.Facing, 0.12f, 0f));
                    RecordHitPopup(defIdx, chipDmg, kind: 6, contactPt); // Steel-blue "格挡" feedback popup!
                    SF4NativeBridge.Instance?.EmitSound("blockClang", heavy ? 0.90f : 0.82f, pan, heavy ? 0.92f : 1.04f);
                    if (atk.Hero == HeroId.SunDeng && !data.IsKick)
                    {
                        SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.58f, pan, 1.06f);
                    }
                    SF4NativeBridge.Instance?.EmitHaptic(defIdx == 0 ? 9 : 10, heavy ? 0.85f : 0.62f); // blockParry / enemyBlocked!
                }
                if (atkIdx == 0)
                {
                    int atkRem = Mathf.Max(0, data.TotalDuration - atk.MoveAge);
                    lastP1FrameAdv = Mathf.Clamp(def.StunTicks - atkRem, -40, 60);
                    frameAdvSeq++;
                    hudDirty = true;
                }
                float atkEnMultBlk = talents[atkIdx].energyGainMult
                    * (atkIdx == 1 && (config.riftModifierMask & 2) != 0 ? 1.35f : 1f)
                    * (atkIdx == 0 && HasPlayerRelic(RelicShadowSurge) ? 1.35f : 1f);
                float defEnMultBlk = talents[defIdx].energyGainMult
                    * (defIdx == 1 && (config.riftModifierMask & 2) != 0 ? 1.35f : 1f)
                    * (defIdx == 0 && HasPlayerRelic(RelicShadowSurge) ? 1.35f : 1f);
                int atkBlkBase = (data.isShadowSkill || data.isPhase2Ultimate) ? 0 : 10;
                atk.Energy = Mathf.Min(100, atk.Energy + Mathf.RoundToInt(atkBlkBase * atkEnMultBlk * EnergyGainScale));
                def.Energy = Mathf.Min(100, def.Energy + Mathf.RoundToInt(8 * defEnMultBlk * EnergyGainScale));
                return false;
            }
            bladeClash20.TriggerHitPoseImpulse(defIdx, (int)atk.Facing, hitZone == HitZone.High, hitZone == HitZone.Low, heavy);
            AddMartialStyle20(atkIdx, data.move, defWasCounterVulnerable ? 165 : (heavy ? 120 : 65));
            if (!CourtActive && dualStance20.CheckPuppetPincerBonus(atkIdx, def.transform.position.x) && def.Health > 1)
            {
                int pincerBonus = Mathf.Max(18, Mathf.RoundToInt(data.damage * 0.18f));
                def.Health = Mathf.Max(1, def.Health - pincerBonus);
                ShowCallout("傀儡双身夹击！", 0.75f);
            }

            // Hyper-Armor absorption (takes 45% dmg, ZERO stun / move interrupt, steel-white flash! Rift bit0 grants enemy Heavy/Finisher armor!)
            bool enemyRiftArmor = defIdx == 1 && (config.riftModifierMask & 1) != 0
                && (def.CurrentMove == MoveId.Heavy || def.CurrentMove == MoveId.Finisher);
            bool armorAbsorbed = !CourtActive && (def.IsHyperArmored || enemyRiftArmor) && !breaksBlockNow && !data.isPhase2Ultimate && !data.IsThrow;

            // Deterministic Skill-Based Combat: ZERO random RPG Crits! Crits reward Riposte, Perfect Evade, Iaido Perfect Release, Counter-Hit, or Blade-Tip Sweetspot!
            bool whiffPunishHit = !armorAbsorbed && whiffRecoveryTicks[defIdx] > 0;
            if (whiffPunishHit) whiffRecoveryTicks[defIdx] = 0;
            bool counterHit = !armorAbsorbed && (defWasCounterVulnerable || whiffPunishHit);
            bool forcedCrit = !armorAbsorbed && !data.isPhase2Ultimate && !data.IsThrow && isFinalHitOfMove
                && (atk.RiposteArmed || atk.GuaranteedCritReady || atk.IaidoPerfectRelease);
            bool isCrit = forcedCrit;
            if (forcedCrit && atk.GuaranteedCritReady) atk.GuaranteedCritReady = false;
            if (warSpiritBreak) atk.WarSpiritStacks = 0;

            bool longWeaponHero = atk.Hero == HeroId.SunDeng || atk.Hero == HeroId.WuYong || atk.Hero == HeroId.XuXiao;
            bool isWeaponStrike = !data.IsThrow && !data.IsKick;
            // True Skeletal Blade-Tip Sweetspot (outer 28% of physical blade segment: hitBladeT >= 0.72) vs Cramped Hilt Graze (<= 0.25)!
            bool sweetspotHit = isWeaponStrike && !data.isPhase2Ultimate && probe.hitBladeT >= 0.72f;
            bool crampedHiltGraze = isWeaponStrike && longWeaponHero && !data.isPhase2Ultimate && !data.isShadowSkill && probe.hitBladeT <= 0.25f;

            if (!armorAbsorbed) comboProrationHits[defIdx]++;
            float proration = comboProrationHits[defIdx] <= 3 ? 1.0f
                : Mathf.Max(0.64f, 1.0f - 0.11f * (comboProrationHits[defIdx] - 3));

            float mult = proration * (sweetspotHit ? 1.14f : (crampedHiltGraze ? 0.86f : 1.0f));
            mult *= modernMoveScale[atkIdx] > 0.01f ? modernMoveScale[atkIdx] : 1f;
            if (!CourtActive && atk.Hero == HeroId.WuYong && wuTianluMarks[atkIdx] >= 3 && (heavy || data.isShadowSkill))
            {
                wuTianluMarks[atkIdx] = 0;
                mult *= 1.26f;
                vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 0.4f, new Color(0.65f, 2.2f, 3.3f, 1f), 2.6f, 0.28f);
                ShowCallout("天律三印雷罚！", 0.78f);
                if (atkIdx == 0) ReportMasterTrialEvent(MasterTrialEventType.WuYongThreeMarkThunder);
            }
            if (def.Hero == HeroId.SunDeng && def.IsMonkeyPerched && (heavy || riftImpactArmed[atkIdx] || data.move == MoveId.KickDown || data.move == MoveId.WeaponUp))
            {
                def.IsMonkeyPerched = false;
                def.MonkeyPerchTicks = 0;
                ShowCallout("断棍跌落！", 0.82f);
                if (atkIdx == 0) ReportMasterTrialEvent(MasterTrialEventType.SunDengPerchShatter);
            }
            if (!CourtActive && !armorAbsorbed && venomGreyHp[atkIdx] > 0)
            {
                int cured = Mathf.Max(35, venomGreyHp[atkIdx] * 65 / 100);
                venomGreyHp[atkIdx] = 0;
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + cured);
                ShowCallout("进攻驱毒回血！", 0.65f);
                if (atkIdx == 0) ReportMasterTrialEvent(MasterTrialEventType.LiuVenomAggressiveCure);
            }
            if (!CourtActive && !armorAbsorbed && atk.Hero == HeroId.LiuQuanwei && !data.isPhase2Ultimate)
            {
                venomGreyHp[defIdx] = Mathf.Clamp(venomGreyHp[defIdx] + Mathf.RoundToInt(95f * mult), 0, Mathf.Max(0, def.Health - 1));
                bool isHeavyAxeCleave = !atk.IsBeastForm && (data.move == MoveId.Heavy || data.move == MoveId.Finisher);
                if (isHeavyAxeCleave && mudraSealTicks[defIdx] > 0)
                {
                    // 四极武道 · 刘泉纬「幽冥咒印 · 断魂引爆」：重斧劈碎已结印目标触发高爆暗影斩！
                    mudraSealTicks[defIdx] = 0;
                    mult *= 1.18f;
                    if (!deferKo) hitStopTicks = Mathf.Max(hitStopTicks, data.hitStop + 3);
                    vfxPool?.SpawnMudraSealBurst(contactPt, atk.Facing, detonation: true);
                    ShowCallout("幽冥咒印 · 断魂引爆！", 0.90f);
                }
                else if (data.move == MoveId.Ranged || data.move == MoveId.Jab || data.move == MoveId.Cross || data.isShadowSkill)
                {
                    mudraSealTicks[defIdx] = 300;
                    vfxPool?.SpawnMudraSealBurst(contactPt, atk.Facing, detonation: false);
                }
            }
            if (!CourtActive && !armorAbsorbed && !data.IsThrow)
            {
                if (!wuBlade && atk.Hero == HeroId.WuYong && (data.move == MoveId.Heavy || data.move == MoveId.WeaponForward || data.move == MoveId.Finisher || atk.RiposteArmed))
                {
                    Vector3 hiltPt = atk.RightWeaponTransform != null ? atk.RightWeaponTransform.position : contactPt;
                    vfxPool?.SpawnIaidoSakuraFlash(hiltPt, contactPt, atk.Facing);
                }
                else if (atk.Hero == HeroId.XuXiao && (data.move == MoveId.WeaponForward || data.move == MoveId.KickForward))
                {
                    vfxPool?.SpawnShieldBashBurst(contactPt, atk.Facing, guardImpactOnly: false);
                }
                else if (atk.Hero == HeroId.SunDeng && (data.IsKick || data.move == MoveId.Heavy || data.move == MoveId.Finisher))
                {
                    vfxPool?.SpawnQigongPalmBurst(contactPt, atk.Facing, heavy: heavy || data.move == MoveId.Finisher);
                }
            }
            // GOTY Sprints 1-2 Posture-Break / Riposte Cinematic Deathblow (all 4 heroes including Xuanyuan WeaponUp riposte!)
            bool triggerRiftExecution = !CourtActive && !armorAbsorbed && !data.IsThrow && !data.isPhase2Ultimate
                && (atk.RiposteArmed
                    || (def.DizzyTicks > 0 && (heavy || data.move == MoveId.Heavy || data.move == MoveId.Finisher || data.isShadowSkill)));
            bool firstReplyEffect = CourtActive && atk.CourtReply && !atk.ReplyLanded;
            bool postureFinish = CourtActive && (atk.IsDeathblowActive || (def.DizzyTicks > 0 && data.move == MoveId.Finisher));
            // Count a landed response only after HP is actually removed.
            // A two-hit staff follow-up earns one credit, even on hit stop.
            bool newReplyContact = CourtActive && atkIdx == 0 && atk.CourtReply && !atk.ReplyLanded
                && !p1AutoPilotActive && def.Health > 0;
            bool deathblowNow = false;
            if (CourtActive)
            {
                deflectStreak[defIdx] = 0;
                deflectStreakIdleTicks[defIdx] = 0;
                tempo[defIdx].Pressure();
                def.RiposteWindowTicks = def.CatchTicks = 0;
                if (atk.IsCombatArtActive)
                {
                    bool isMortalDrawHit = data.move == MoveId.ShogunFierce || data.move == MoveId.LegionShadowForward
                        || data.move == MoveId.LegionShadowDown || data.move == MoveId.MonkeyHeavenlyPillar
                        || data.move == MoveId.EmperorBeastLunge;
                    if (isMortalDrawHit)
                    {
                        def.GuardMeter = Mathf.Max(0, def.GuardMeter - SF4CourtTempo.MortalDrawPostureDamage);
                        vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -18f : 198f, 2.05f, new Color(1.00f, 0.22f, 0.14f, 1f));
                    }
                    else
                    {
                        def.GuardMeter = Mathf.Max(0, def.GuardMeter - SF4CourtTempo.IchimonjiPostureDamage);
                        atk.GuardMeter = Mathf.Min(1000, atk.GuardMeter + SF4CourtTempo.IchimonjiSelfPostureGain);
                    }
                }
                if (postureFinish)
                {
                    deathblowNow = true;
                    def.DizzyTicks = 0;
                    atk.IsDeathblowActive = false;
                    hitFeel?.TriggerRiftExecution(contactPt, atk.Facing);
                    vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -26f : 206f, 2.35f, new Color(0.95f, 0.16f, 0.12f, 1f));
                    vfxPool?.SpawnParryBurst(contactPt);
                    stageAtmosphere?.TriggerImpactLight(contactPt, new Color(3.4f, 0.35f, 0.20f, 1f), 11.4f, 0.28f);
                    SF4NativeBridge.Instance?.EmitSound("riftExecution", 1.0f, pan, 1.0f);
                    SF4NativeBridge.Instance?.EmitHaptic(18, 1.0f);
                    LastWeaponHapticStyle = 18;
                    if (atkIdx == 0) riftExecutionsP1++;
                    ShowCallout("忍 殺！", 1.15f);
                }
                else if (def.DizzyTicks > 0)
                {
                    def.DizzyTicks = 0;
                }
                if (atk.CourtReply)
                {
                    float gap=Mathf.Abs(atk.transform.position.x-def.transform.position.x);
                    mult *= SF4CourtTempo.ReplyPower(atk.Hero,gap);
                    if (!atk.ReplyLanded)
                    {
                        atk.ReplyLanded=true;
                        if (atk.Hero==HeroId.LiuQuanwei)
                        {
                            int taken=SF4CourtTempo.TakePosture(atk.GuardMeter,def.GuardMeter);
                            atk.GuardMeter+=taken;
                            def.GuardMeter-=taken;
                        }
                    }
                }
            }
            if (triggerRiftExecution)
            {
                bool wasPostureBroken = def.DizzyTicks > 0;
                def.DizzyTicks = 0;
                mult *= wasPostureBroken ? 1.32f : 1.18f;
                hitFeel?.TriggerRiftExecution(contactPt, atk.Facing);
                vfxPool?.SpawnParryBurst(contactPt);
                vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -26f : 206f, 2.25f, new Color(0.95f, 0.20f, 0.14f, 1f));
                vfxPool?.SpawnStateRing(contactPt, new Color(3.4f, 0.42f, 0.24f, 1f), 0.20f, 2.35f, 0.36f);
                vfxPool?.SpawnPersistentBattleScar(def.transform.position, atk.Facing, config.stageTheme == StageThemeId.FrostBridge, 1.10f);
                stageAtmosphere?.TriggerBladeWindImpulse(contactPt, atk.Facing, 1.95f);
                stageAtmosphere?.TriggerImpactLight(contactPt, new Color(3.2f, 0.45f, 0.25f, 1f), 11.4f, 0.28f);
                SF4NativeBridge.Instance?.EmitSound("riftExecution", 1.0f, pan, 1.0f);
                SF4NativeBridge.Instance?.EmitHaptic(18, 1.0f); // deathblowCleave!
                LastWeaponHapticStyle = 18;
                AddMartialStyle20(atkIdx, data.move, 340, true);
                ShowCallout("一闪处决 · 破绽斩杀！", 1.15f);
                if (atkIdx == 0)
                {
                    riftExecutionsP1++;
                    hudDirty = true;
                }
            }
            if (sweetspotHit && !deferKo) hitStopTicks = Mathf.Max(hitStopTicks, data.hitStop + 2);
            if (atkIdx == 0 && !armorAbsorbed)
            {
                if (whiffPunishHit)
                {
                    whiffPunishesP1++;
                    ReportMasterTrialEvent(MasterTrialEventType.WhiffPunishCounter);
                }
                if (sweetspotHit)
                {
                    sweetspotHitsP1++;
                    SF4NativeBridge.Instance?.EmitHaptic(13, 0.85f);
                    ReportMasterTrialEvent(MasterTrialEventType.BladeTipSweetspotHit);
                }
                if (cornerWallSplat) ReportMasterTrialEvent(MasterTrialEventType.RiftImpactWallSplat);
                if (IsModernControls(0) && riftImpactArmed[0]) ReportMasterTrialEvent(MasterTrialEventType.ModernAssistToImpact);
                if (warSpiritBreak) ReportMasterTrialEvent(MasterTrialEventType.XuXiaoFullWarSpiritBreak);
            }
            if (!triggerRiftExecution)
            {
                if (whiffPunishHit) ShowCallout("差合确反！", 0.72f);
                else if (sweetspotHit && (heavy || counterHit)) ShowCallout("刃尖重创！", 0.62f);
            }
            if (atk.IsBeastForm) mult *= 1.12f;
            if (atk.MonkeyAuraTicks > 0 || atk.ShadowEmpowerTicks > 0) mult *= 1.12f;
            if (def.IsBeastForm) mult *= 1.08f;
            if (counterHit) mult *= 1.28f;
            if (isCrit) mult *= 1.30f;
            if (!CourtActive && atk.Hero == HeroId.WuYong && data.move == MoveId.Heavy && atk.IaidoTier >= 2)
                mult *= atk.IaidoTier >= 3 ? 1.25f : 1.12f;
            if (warSpiritBreak) mult *= 1.18f;
            if (hitZone == HitZone.High && !data.isPhase2Ultimate) mult *= 1.12f;
            if (armorAbsorbed) mult *= 0.45f;
            mult *= talents[atkIdx].damageMult;
            if (atkIdx == 0)
            {
                mult *= config.EffectivePlayerMetaDamageBps / 10000f;
            }
            if (atkIdx == 0 && config.playerRelicMask != 0)
            {
                if (HasPlayerRelic(RelicIronWill) && atk.Health * 100 < atk.MaxHealth * 35) mult *= 1.22f;
                if (HasPlayerRelic(RelicExecutionBlade) && def.Health * 100 < def.MaxHealth * 25) mult *= 1.30f;
                if (HasPlayerRelic(RelicLightningCombo) && comboCount[0] >= 2)
                {
                    mult *= 1.14f;
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(0.70f, 2.25f, 3.20f, 1f), 1.15f, 0.22f, heavy: false, new Vector3(atk.Facing, 0.2f, 0f));
                }
                if (HasPlayerRelic(RelicTitanImpact) && (data.move == MoveId.Heavy || data.move == MoveId.Finisher || atk.MoveChargeTicks > 0))
                {
                    mult *= 1.18f;
                }
            }
            if (atkIdx == 1) mult *= config.EffectiveEnemyDamageBps / 10000f;
            mult *= ComboScaleTable[Mathf.Clamp(comboCount[atkIdx], 0, ComboScaleTable.Length - 1)];

            int finalDmg = Mathf.Max(20, Mathf.RoundToInt(data.damage * mult));
            int bonusLoopDmg = 0;
            string heroLoopCallout = null;

            // Plan C P1 Hero Combat Loops (Oni Mark detonation / Monkey Shadow 4th-hit follow-up / Liu 3-stack Soul Rend)
            if (!CourtActive && !armorAbsorbed)
            {
                if (atk.Hero == HeroId.WuYong && def.OniMarkStacks > 0
                    && (data.move == MoveId.Heavy || data.move == MoveId.Finisher || data.isShadowSkill || data.move == MoveId.WeaponForward))
                {
                    bonusLoopDmg += def.OniMarkStacks * 140;
                    def.OniMarkStacks = 0;
                    Color oniCol = new Color(3.4f, 0.42f, 0.30f, 1f);
                    vfxPool?.SpawnStateRing(contactPt, oniCol, 0.22f, 1.85f, 0.30f);
                    if (!wuBlade) vfxPool?.SpawnSparkImpact(contactPt, oniCol, 1.55f, 0.32f, true, new Vector3(atk.Facing, 0.3f, 0f));
                    heroLoopCallout = "鬼印·爆！";
                }
                else if (atk.Hero == HeroId.SunDeng)
                {
                    atk.MonkeyComboHits++;
                    if (atk.MonkeyComboHits >= 4)
                    {
                        atk.MonkeyComboHits = 0;
                        bonusLoopDmg += 160;
                        Color sunCol = SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng);
                        vfxPool?.SpawnGoldenCloud(def.transform.position + Vector3.up * 0.95f, 1.65f, 0.45f);
                        vfxPool?.SpawnAfterimage(atk.PrimaryBodySkinnedMesh, sunCol * 1.5f, 0.24f);
                        vfxPool?.SpawnSparkImpact(contactPt, sunCol, 1.55f, 0.32f, true, new Vector3(atk.Facing, 0.35f, 0f));
                        heroLoopCallout = "猴影补刀！";
                    }
                }
                else if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick && !data.IsThrow)
                {
                    atk.SoulRendStacks++;
                    if (atk.SoulRendStacks >= 3)
                    {
                        atk.SoulRendStacks = 0;
                        bonusLoopDmg += 120;
                        int rendHeal = Mathf.RoundToInt((finalDmg + bonusLoopDmg) * 0.25f);
                        atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + rendHeal);
                        RecordHealPopup(atkIdx, rendHeal);
                        Color rendCol = new Color(0.32f, 2.65f, 1.45f, 1f);
                        vfxPool?.SpawnStateRing(contactPt, rendCol, 0.22f, 1.80f, 0.32f);
                        vfxPool?.SpawnLifestealMotes(contactPt, atk.transform.position + Vector3.up * 1.15f, rendCol);
                        heroLoopCallout = "噬魂夺魄！";
                    }
                }
            }

            finalDmg += bonusLoopDmg;
            if (deathblowNow)
            {
                finalDmg = SF4CourtTempo.ComputeDeathblowDamage(def.Health, def.MaxHealth);
            }
            // Scale only the visual response. Save the strongest beat for the end of a combo.
            float wuWeight = wuBlade ? Mathf.Clamp01((finalDmg - 120f) / 500f
                + (heavy || counterHit || isCrit ? 0.20f : 0f)) * (isFinalHitOfMove ? 1f : 0.55f) : 0f;
            int healthBeforeContact = def.Health;
            def.Health = Mathf.Max(0, def.Health - finalDmg);
            if (newReplyContact && finalDmg > 0) { ++courtReplyHits; hudDirty = true; }

            var cutZone = CourtActive && wuBlade ? probe.wuContactZone : default;
            Vector3 strikeGlint = cutZone.radius > 0f
                ? SF4CourtSparks.CutPoint(atk, contactPt, cutZone, hitFeel != null ? hitFeel.MainCamera : null)
                : contactPt;

            bool willTriggerImpaleFlip = !CourtActive && !suppressChoreo && !armorAbsorbed && atk.Health > 0 && def.Health > 0
                && atk.Hero == HeroId.WuYong
                && (data.move == MoveId.WeaponForward || data.move == MoveId.ShogunFierce);
            bool willTriggerChainYank = !CourtActive && !suppressChoreo && !armorAbsorbed && atk.Health > 0 && def.Health > 0
                && probe.isChain;

            if (probe.isChain)
            {
                if (willTriggerChainYank)
                {
                    propsDirector?.SetChainSnagged(atkIdx, true, def);
                    Color forgeGold = new Color(1.95f, 0.92f, 0.26f, 1f);
                    Vector3 chestPt = def.ChestTransform != null ? def.ChestTransform.position : def.transform.position + Vector3.up * 1.12f;
                    vfxPool?.SpawnStateRing(chestPt, forgeGold, 0.18f, 0.85f, 0.28f);
                    vfxPool?.SpawnSparkImpact(chestPt, forgeGold * 1.25f, 1.35f, 0.32f, heavy: true, new Vector3(atk.Facing, 0.2f, 0f));
                }
                else
                {
                    propsDirector?.CancelChain(atkIdx);
                }
            }

            if (armorAbsorbed)
            {
                def.TriggerHitRecoil(atk.Facing, false, false, false, armorAbsorbed: true);
                def.SetImpactContact(contactPt, 0.80f);
                if (def.Hero == HeroId.XuXiao)
                {
                    def.WarSpiritStacks = Mathf.Min(3, def.WarSpiritStacks + 1);
                    hudDirty = true;
                }
                hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, 5) : 5;
                vfxPool?.SpawnSparkImpact(contactPt, new Color(1.8f, 2.0f, 2.4f, 1f), 1.30f, 0.26f, false, new Vector3(atk.Facing, 0.1f, 0f));
                vfxPool?.SpawnHyperArmorPulse(def.ChestTransform != null ? def.ChestTransform.position : (def.transform.position + Vector3.up * 1.10f));
                RecordHitPopup(defIdx, finalDmg, kind: 0, contactPt);
                SF4NativeBridge.Instance?.EmitSound("blockClang", 0.88f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(10, 0.72f);
                ShowCallout(def.Hero == HeroId.XuXiao ? "圣焰战意！" : "霸 体！", 0.60f);
            }
            else
            {
                if (def.Hero == HeroId.XuXiao && def.CurrentMove != MoveId.None)
                {
                    propsDirector?.CancelChain(defIdx);
                }
                def.CurrentMove = MoveId.None;
                def.QueuedNextCombo = false;
                def.IsGuarding = false;
                def.IsMonkeyPerched = false;
                def.MonkeyPerchTicks = 0;
                def.MonkeyPerchRiseTicks = 0;
                def.IaidoChargeTicks = 0;
                def.RiposteArmed = false;
                def.SetImpactContact(contactPt, wuBlade ? Mathf.Lerp(0.55f, 1f, wuWeight)
                    : (heavy || counterHit || isCrit) ? 1.0f : 0.72f, strikeGlint);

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
                    float cornerRecoil = isFinalHitOfMove ? 4.2f : 1.3f;
                    atk.Velocity = new Vector3(-atk.Facing * cornerRecoil, atk.Velocity.y, 0f);
                }

                // Wu Yong ShogunDespotism on-hit pull to 0.88m & high juggle launch!
                if (!config.enable20ClashBind && data.move == MoveId.ShogunDespotism)
                {
                    float pullX = Mathf.Clamp(atk.transform.position.x + atk.Facing * 0.88f, -ArenaHalfWidth, ArenaHalfWidth);
                    def.transform.position = new Vector3(pullX, def.transform.position.y, 0f);
                }

                bool causesKnockdown = (data.knocksDown || (isCrit && (data.move == MoveId.Heavy || data.move == MoveId.Finisher)))
                    && isFinalHitOfMove && !willTriggerImpaleFlip && !willTriggerChainYank;
                if (causesKnockdown)
                {
                    // Real grounded Knockdown: clear StunTicks so victim NEVER snaps back into hit_head after getup!
                    def.StunTicks = 0;
                    def.StunInitialTicks = 0;
                    def.KnockdownTicks = 58;
                    def.KnockdownInitialTicks = 58;
                    def.KnockdownBouncePending = true;
                }
                else
                {
                    def.StunTicks = data.stunTicks + ((counterHit || isCrit) ? 12 : 0) + (counterHit ? 6 : 0);
                    def.StunInitialTicks = def.StunTicks;
                        if (cornerWallSplat) { def.StunTicks = Mathf.Max(def.StunTicks, burnoutTicks[defIdx] > 0 ? 48 : 38); def.StunInitialTicks = Mathf.Max(def.StunInitialTicks, def.StunTicks); ShowCallout("震墙崩防！", 0.85f); }
                }
                    hudDirty = true;

                // Explosive SF4 knockback velocity paired with linear 72 m/s^2 Coulomb friction (crisp snap -> sharp boot plant!)
                float kbScalar = isFinalHitOfMove
                    ? Mathf.Clamp(data.knockback * 6.4f, 4.4f, 12.2f)
                    : Mathf.Clamp(data.knockback * 1.15f, 0.65f, 1.65f);
                float launchY = 0f;
                bool canCounterLaunch = counterHit && data.move != MoveId.Jab && data.move != MoveId.Kick;
                if (isFinalHitOfMove && (data.launches || canCounterLaunch)) launchY = 8.4f;
                else if (causesKnockdown) launchY = 3.6f;

                if (CourtActive && !data.IsThrow)
                {
                    // Keep the exchange close enough for a second cut. Only
                    // launches and knockdowns can lift the opponent off the floor.
                    kbScalar *= isFinalHitOfMove ? .79f : .85f;
                    launchY = causesKnockdown ? 2.1f : data.launches && isFinalHitOfMove ? 4.35f : 0f;
                    if (atk.CourtReply)
                    {
                        if (atk.Hero==HeroId.WuYong) { launchY=0f; kbScalar=2.25f; }
                        else if (atk.Hero==HeroId.XuXiao) kbScalar=8.8f;
                        else if (atk.Hero==HeroId.SunDeng && isFinalHitOfMove) kbScalar=10.4f;
                        else if (atk.Hero==HeroId.LiuQuanwei) kbScalar=1.9f;
                    }
                }
                // Authentic diminishing mid-air juggle pop when hitting an airborne defender (scaled to 42 m/s^2 gravity!)
                if (!willTriggerImpaleFlip && !willTriggerChainYank && !causesKnockdown && def.transform.position.y > 0.14f)
                {
                    float jugglePop = Mathf.Max(3.4f, 6.8f - def.JuggleHitsTaken * 1.0f);
                    launchY = Mathf.Max(launchY, jugglePop);
                    def.JuggleHitsTaken++;
                }

                if (!willTriggerImpaleFlip && !willTriggerChainYank)
                {
                    def.Velocity = new Vector3(atk.Facing * kbScalar, launchY, 0f);
                    def.TriggerHitRecoil(atk.Facing, heavy || counterHit || isCrit, hitZone == HitZone.High, hitZone == HitZone.Low);
                    BroadcastClothShockwave(contactPt, wuBlade ? Mathf.Lerp(3.5f, 10.5f, wuWeight)
                        : (heavy || counterHit || isCrit || data.isPhase2Ultimate) ? 10.5f : 5.5f);
                    if (causesKnockdown)
                    {
                        def.TriggerRagdollKnockdown(def.Velocity, atk.Facing, hitZone == HitZone.Low, heavy || counterHit || isCrit);
                    }
                }

                // Plan C P2: Record P1 Frame Advantage & Practice Combo Trial progress
                if (atkIdx == 0)
                {
                    int atkRem = Mathf.Max(0, data.TotalDuration - atk.MoveAge);
                    int defRec = causesKnockdown ? def.KnockdownTicks : def.StunTicks;
                    lastP1FrameAdv = Mathf.Clamp(defRec - atkRem, -40, 60);
                    frameAdvSeq++;
                    totalHitsP1++;
                    totalDamageP1 += finalDmg;
                    hudDirty = true;
                    if (config.comboTrialId > 0 && comboTrialStep < 3)
                    {
                        int projectedCombo = comboCount[0] + 1;
                        if (config.comboTrialId == 1)
                        {
                            int nextStep = Mathf.Clamp(projectedCombo, 0, 3);
                            if (nextStep > comboTrialStep) comboTrialStep = nextStep;
                            if (comboTrialStep >= 3) ShowCallout("试炼达成！", 1.15f);
                        }
                        else if (config.comboTrialId == 3 && (isCrit || data.breaksBlock || breaksBlockNow))
                        {
                            comboTrialStep = 3;
                            ShowCallout("试炼达成！", 1.15f);
                        }
                        else if (config.comboTrialId == 4 && (data.isShadowSkill || data.isPhase2Ultimate || atk.IsBeastForm || atk.ShadowEmpowerTicks > 0))
                        {
                            comboTrialShadowBurstDmg += finalDmg;
                            int nextStep = comboTrialShadowBurstDmg >= 1000 ? 3 : (comboTrialShadowBurstDmg >= 500 ? 2 : 1);
                            if (nextStep > comboTrialStep) comboTrialStep = nextStep;
                            if (comboTrialStep >= 3) ShowCallout("试炼达成！", 1.15f);
                        }
                    }
                }
            }

            // Hero lifesteals: Liu Beast 18% claw lifesteal + Wu Yong Fierce Reprisal 25% + Talent heavy/shadow lifesteal!
            if (!CourtActive && atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm && !data.IsKick && !data.IsThrow)
            {
                int heal = Mathf.RoundToInt(finalDmg * 0.18f);
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                RecordHealPopup(atkIdx, heal);
                vfxPool?.SpawnLifestealMotes(contactPt, atk.transform.position + Vector3.up * 1.15f, new Color(0.28f, 2.35f, 1.25f, 1f));
            }
            else if (!CourtActive && atk.Hero == HeroId.WuYong && data.move == MoveId.ShogunFierce)
            {
                int heal = Mathf.RoundToInt(finalDmg * 0.25f);
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + heal);
                RecordHealPopup(atkIdx, heal);
                vfxPool?.SpawnLifestealMotes(contactPt, atk.transform.position + Vector3.up * 1.15f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.4f);
            }
            if (talents[atkIdx].heavyLifesteal > 0f && (heavy || data.isShadowSkill))
            {
                int tHeal = Mathf.RoundToInt(finalDmg * talents[atkIdx].heavyLifesteal);
                if (tHeal > 0)
                {
                    atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + tHeal);
                    RecordHealPopup(atkIdx, tHeal);
                }
            }
            if (atkIdx == 0 && (HasPlayerRelic(RelicBloodMoon) || HasPlayerSynergy(SynergyBlood)) && (counterHit || isCrit) && atk.Health > 0)
            {
                bool bloodSyn = HasPlayerSynergy(SynergyBlood);
                float healRatio = bloodSyn ? 0.16f : 0.08f;
                int bHeal = Mathf.Max(1, Mathf.RoundToInt(atk.MaxHealth * healRatio));
                atk.Health = Mathf.Min(atk.MaxHealth, atk.Health + bHeal);
                RecordHealPopup(0, bHeal);
                Color bloodCol = new Color(2.8f, 0.32f, 0.42f, 1f);
                vfxPool?.SpawnLifestealMotes(contactPt, atk.transform.position + Vector3.up * 1.15f, bloodCol);
                if (bloodSyn)
                {
                    vfxPool?.SpawnStateRing(atk.transform.position + Vector3.up * 1.05f, bloodCol * 1.1f, 0.22f, 1.65f, 0.28f);
                }
            }

            float atkEnMult = talents[atkIdx].energyGainMult
                * (counterHit ? 1.25f : 1f)
                * (atkIdx == 1 && (config.riftModifierMask & 2) != 0 ? 1.35f : 1f)
                * (atkIdx == 0 && HasPlayerRelic(RelicShadowSurge) ? 1.35f : 1f)
                * (atkIdx == 0 && HasPlayerSynergy(SynergyShadow) ? 1.25f : 1f);
            float defEnMult = talents[defIdx].energyGainMult
                * (defIdx == 1 && (config.riftModifierMask & 2) != 0 ? 1.35f : 1f)
                * (defIdx == 0 && HasPlayerRelic(RelicShadowSurge) ? 1.35f : 1f)
                * (defIdx == 0 && HasPlayerSynergy(SynergyShadow) ? 1.25f : 1f);
            int baseAtkGain = (data.isShadowSkill || data.isPhase2Ultimate) ? 0 : (counterHit || isCrit ? 22 : 14);
            int baseDefGain = data.isPhase2Ultimate ? 4 : 12;
            atk.Energy = Mathf.Min(100, atk.Energy + Mathf.RoundToInt(baseAtkGain * atkEnMult * EnergyGainScale));
            def.Energy = Mathf.Min(100, def.Energy + Mathf.RoundToInt(baseDefGain * defEnMult * EnergyGainScale));
            if (!armorAbsorbed)
            {
                comboCount[atkIdx]++;
                comboDamage[atkIdx] += finalDmg;
                if (atkIdx == 0)
                {
                    if (comboCount[0] > maxComboP1) maxComboP1 = comboCount[0];
                    if (counterHit) counterHitsP1++;
                    if (comboCount[0] == 3) ReportMasterTrialEvent(MasterTrialEventType.ThreeHitMasterCombo);
                }

                Color heroSig = SF4HeroCatalog.SignatureHdrColor(atk.Hero);
                Color critGold = new Color(3.4f, 2.05f, 0.42f, 1f);
                Color impactCol = (counterHit || isCrit) ? critGold : heroSig;
                bool armorTarget = def.Hero == HeroId.XuXiao || def.Hero == HeroId.WuYong;

                int desiredStop = (willTriggerImpaleFlip || willTriggerChainYank)
                    ? 6
                    : (isFinalHitOfMove ? Mathf.Clamp(data.hitStop + ((counterHit || isCrit) ? 3 : 0), 4, 11) : 4);
                hitStopTicks = deferKo ? Mathf.Max(hitStopTicks, desiredStop) : desiredStop;
                // Plan C Asymmetric Hit-Stop: arm attacker 2-tick early thaw on heavy/crit/counter final hits!
                if (!deferKo && !willTriggerImpaleFlip && !willTriggerChainYank && isFinalHitOfMove && (heavy || counterHit || isCrit))
                {
                    hitStopAttackerIdx = atkIdx;
                }
                else if (!deferKo)
                {
                    hitStopAttackerIdx = -1;
                }

                // Keep the original stop and recoil. Project the inward impulse onto the
                // screen, with a stable horizontal sign for glancing or overhead contact.
                Vector2 viewImpulse = new Vector2(atk.Facing, data.launches ? 0.45f : 0.12f);
                if (wuBlade) viewImpulse.y = Mathf.Clamp(viewImpulse.y - 0.35f * probe.wuNormal.y, -0.35f, 0.65f);
                // A routine interruption needs a readable follow-through.
                // Keep the contact spark, shake, time scale and hit stop, but
                // reserve the full-screen ink effect for special beats.
                bool regularHit = CourtActive && finalDmg > 0 && def.Health > 0 &&
                    !deferKo && !postureFinish && !atk.CourtReply && !atk.RiposteArmed &&
                    !atk.IaidoPerfectRelease && !data.isShadowSkill && !data.isPhase2Ultimate;
                hitFeel?.TriggerImpact(viewImpulse, heavy, counterHit || isCrit,
                    edgeTint: impactCol, courtCut: regularHit && wuBlade);
                if (!regularHit && (counterHit || isCrit || atk.RiposteArmed || atk.IaidoPerfectRelease))
                {
                    hitFeel?.TriggerStarkFrame(atk.Facing, 0.22f);
                }
                if (CourtActive)
                {
                    bool blunt = data.IsKick || atk.Hero == HeroId.SunDeng || atk.Hero == HeroId.LiuQuanwei;
                    var kind = postureFinish ? CourtTouch.Break : firstReplyEffect ? CourtTouch.Reply :
                        blunt ? CourtTouch.Blunt : CourtTouch.Cut;
                    // Snapshot the resolved action for either player. The trial
                    // counter is P1-only and can never be a source of VFX state.
                    MoveId reply = kind == CourtTouch.Reply && atk.Hero == HeroId.WuYong &&
                        def.Health < healthBeforeContact ? data.move : MoveId.None;
                    vfxPool?.SpawnCourtContact(kind, contactPt, atk, heavy || counterHit || isCrit,
                        armorTarget, cutZone: cutZone, reply: reply);
                }
                else if (wuBlade)
                    vfxPool?.SpawnWuContact(contactPt, probe.wuNormal, probe.wuEdgeAngle,
                        wuWeight, false, armorTarget, data.isShadowSkill, isFinalHitOfMove);
                else
                    vfxPool?.SpawnSparkImpact(contactPt, impactCol, heavy || isCrit ? 1.80f : 1.25f, heavy || isCrit ? 0.38f : 0.28f, heavy || counterHit || isCrit, new Vector3(atk.Facing, data.launches ? 0.35f : 0.10f, 0f));

                // Plan C 4x3 Impact Matrix: weapon class (katana / greatsword / staff / claw / kick) x target material (flesh / armor)
                int weaponClass = data.IsKick ? 4
                    : (atk.Hero == HeroId.SunDeng ? 2
                    : (atk.Hero == HeroId.XuXiao ? 1
                    : (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm ? 3 : 0)));
                if (!CourtActive && !wuBlade && !data.IsKick && !probe.isChain && weaponClass != 2)
                {
                    // Directional blade/weapon slash gash directly across impact contact point (greatsword = wider cleave, claw = curved rake)
                    float gashAng = data.move == MoveId.WeaponUp ? (atk.Facing >= 0 ? 46f : -46f)
                        : (data.move == MoveId.WeaponDown ? (atk.Facing >= 0 ? -24f : 24f)
                        : (data.move == MoveId.Cross ? (atk.Facing >= 0 ? 28f : -28f)
                        : (atk.Facing >= 0 ? -30f : 30f)));
                    Color gashCol = (counterHit || isCrit) ? critGold : Color.Lerp(new Color(2.4f, 2.2f, 1.9f, 1f), heroSig * 1.55f, heavy ? 0.85f : 0.50f);
                    float classLen = weaponClass == 1 ? 1.22f : (weaponClass == 3 ? 0.92f : 1f);
                    float classWid = weaponClass == 1 ? 1.35f : 1f;
                    vfxPool?.SpawnSlashGash(contactPt, gashAng, gashCol, (heavy || isCrit ? 1.95f : 1.30f) * classLen,
                        (heavy || isCrit ? 0.30f : 0.20f) * classWid, heavy ? 0.24f : 0.16f, curvedClaw: weaponClass == 3);
                }
                else if (!CourtActive && weaponClass == 2 && !probe.isChain)
                {
                    // 如意金箍棒 blunt impact: radial compression shockwave + golden motes instead of a cut
                    Color staffGold = (counterHit || isCrit) ? critGold : new Color(2.9f, 2.1f, 0.75f, 1f);
                    vfxPool?.SpawnShockwaveDistortion(contactPt, staffGold, heavy || isCrit ? 1.55f : 1.05f, 0.045f, heavy ? 0.26f : 0.20f);
                    vfxPool?.SpawnRisingMotes(contactPt, staffGold, heavy ? 7 : 4, 0.22f, 0.8f);
                }
                else if (!CourtActive && weaponClass == 4)
                {
                    // Kick: tight compression ring at the boot contact
                    vfxPool?.SpawnShockwaveDistortion(contactPt, new Color(2.2f, 1.9f, 1.6f, 1f), heavy ? 1.10f : 0.78f, 0.032f, 0.18f);
                }
                if (!CourtActive && armorTarget && !wuBlade)
                {
                    // Lacquered plate / steel armor: hard reflected steel-white chips bounce back toward the attacker
                    vfxPool?.SpawnSparkImpact(contactPt, new Color(2.6f, 2.5f, 2.3f, 1f), heavy ? 0.95f : 0.70f, 0.18f, false, new Vector3(-atk.Facing, 0.35f, 0f));
                }

                if (heavy || counterHit || isCrit || data.isShadowSkill || data.isPhase2Ultimate)
                {
                    if (CourtActive)
                        stageAtmosphere?.TriggerImpactLight(strikeGlint, new Color(1.22f,.77f,.4f), 2.8f, .082f);
                    else
                        stageAtmosphere?.TriggerImpactLight(contactPt, impactCol * 1.6f, (counterHit || isCrit) ? 9.5f : 7.5f, 0.16f);
                }
                if (counterHit || isCrit)
                {
                    if (!CourtActive) vfxPool?.SpawnStateRing(contactPt, new Color(4.2f, 1.85f, 0.35f, 1f), 0.20f, 1.65f, 0.30f);
                    if (counterHit)
                    {
                        if (!CourtActive) vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -24f : 204f, heavy ? 2.10f : 1.55f, new Color(1.00f, 0.28f, 0.14f, 1f));
                        if (!data.isPhase2Ultimate && !data.isShadowSkill && (heavy || atk.MoveHitsLanded <= 1))
                        {
                            ShowCallout("破招！", 0.58f);
                        }
                    }
                    hitFeel?.TriggerDramaticFocus(contactPt, 0.34f, 0.34f, 1.6f, 0.14f, 0.48f, critGold, 0.80f);
                }
                else if (hitZone == HitZone.High && heavy && !data.isPhase2Ultimate)
                {
                    hitFeel?.TriggerDramaticFocus(contactPt, 0.26f, 0.24f, 1.1f, 0.10f, 0.56f, new Color(3.2f, 0.65f, 0.25f, 1f), 0.62f);
                }

                if (data.isPhase2Ultimate || data.isShadowSkill)
                {
                    if (wuBlade && data.isShadowSkill)
                    {
                        if (isFinalHitOfMove) SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.96f, pan);
                    }
                    else
                        SpawnHeroUltimateBeatVFX(atk, def, contactPt, atk.MoveHitsLanded, isFinalHitOfMove, pan);
                }
                else if (isFinalHitOfMove && data.knocksDown)
                {
                    vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, heroSig, 1.10f, 9.5f);
                    vfxPool?.SpawnStoneDebris(new Vector3(def.transform.position.x, 0.04f, 0f), atk.Facing, 8, 0.85f);
                }

                // GOTY Sprint 2: Blade Wind Impulse sweeps maple leaves / fireflies / embers / snowflakes along the slash vector + 12-slot Persistent Battle Scars!
                if (heavy || counterHit || isCrit || data.isShadowSkill || data.isPhase2Ultimate)
                {
                    float windStr = data.isPhase2Ultimate ? 1.85f : (counterHit || isCrit ? 1.55f : 1.15f);
                    stageAtmosphere?.TriggerBladeWindImpulse(contactPt, atk.Facing, windStr);
                    if (isFinalHitOfMove && (heavy || data.knocksDown || data.isShadowSkill))
                    {
                        vfxPool?.SpawnPersistentBattleScar(def.transform.position, atk.Facing, config.stageTheme == StageThemeId.FrostBridge, heavy ? 0.92f : 0.68f);
                    }
                }

                // GOTY Sprint 1: 4-Weapon x 3-Material Visual Material Response (heavy steel plate sparks vs crimson flesh/cloth ink cleave!)
                if (!CourtActive && !data.IsKick && !probe.isChain)
                {
                    if (armorTarget)
                    {
                        Color steelSpark = atk.Hero == HeroId.XuXiao
                            ? new Color(3.6f, 1.55f, 0.45f, 1f)
                            : new Color(2.8f, 3.0f, 3.5f, 1f);
                        vfxPool?.SpawnSparkImpact(contactPt, steelSpark, heavy ? 1.38f : 1.05f, 0.24f, heavy, new Vector3(atk.Facing, 0.25f, 0f));
                    }
                    else if (heavy || counterHit || isCrit)
                    {
                        Color cleaveCol = atk.Hero == HeroId.LiuQuanwei
                            ? new Color(0.85f, 0.26f, 1.0f, 1f)
                            : new Color(0.92f, 0.16f, 0.14f, 1f);
                        vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -24f : 204f, heavy ? 1.65f : 1.25f, cleaveCol);
                    }
                }

                // GOTY Sprint 3: Move-Transforming Rift Tower Relics (visibly transform attacks in live combat!)
                if (!CourtActive && atkIdx == 0 && config.playerRelicMask != 0 && !armorAbsorbed && isFinalHitOfMove)
                {
                    // Xu Xiao 《赤霄地裂》: Heavy / Finisher / Charged spawns a forward-traveling 3-segment magma fissure wave!
                    if (atk.Hero == HeroId.XuXiao
                        && (HasPlayerRelic(RelicTitanImpact) || HasPlayerRelic(RelicCrimsonEdge))
                        && (data.move == MoveId.Heavy || data.move == MoveId.Finisher || atk.MoveChargeTicks > 0))
                    {
                        Color magma = new Color(3.5f, 1.15f, 0.22f, 1f);
                        for (int wave = 0; wave < 3; wave++)
                        {
                            Vector3 fPos = def.transform.position + new Vector3(atk.Facing * (0.45f * wave), 0f, 0f);
                            vfxPool?.SpawnGroundFissure(fPos, atk.Facing, magma, 1.15f + wave * 0.16f, 9.5f);
                        }
                        int waveDmg = Mathf.Max(45, Mathf.RoundToInt(data.damage * 0.16f));
                        def.Health = Mathf.Max(1, def.Health - waveDmg);
                        RelicSpecialTriggersP1++;
                        ShowCallout("烈焰地裂 · 三段熔岩波！", 0.85f);
                    }
                    // Sun Deng 《雷鸣金箍》: Monkey Plunge / Heavenly Pillar calls tracking golden lightning bolts!
                    else if (atk.Hero == HeroId.SunDeng
                        && (HasPlayerRelic(RelicThunderParry) || HasPlayerRelic(RelicLightningCombo))
                        && (data.move == MoveId.MonkeyAscensionPlunge || data.move == MoveId.MonkeyHeavenlyPillar || heavy))
                    {
                        Color goldBolt = new Color(3.4f, 2.5f, 0.65f, 1f);
                        vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 0.4f, goldBolt, 2.85f, 0.30f);
                        int boltDmg = Mathf.Max(50, Mathf.RoundToInt(data.damage * 0.16f));
                        def.Health = Mathf.Max(1, def.Health - boltDmg);
                        RelicSpecialTriggersP1++;
                        ShowCallout("雷鸣金箍 · 追踪天雷！", 0.85f);
                    }
                    // Liu Quanwei 《深渊猎杀》: Beast Heavy / Shadow Lunge triggers triple crimson-violet abyssal rend!
                    else if (atk.Hero == HeroId.LiuQuanwei && atk.IsBeastForm
                        && (HasPlayerRelic(RelicBloodMoon) || HasPlayerRelic(RelicPhoenixAsh))
                        && (heavy || data.isShadowSkill))
                    {
                        Color abyss = new Color(1.35f, 0.32f, 2.60f, 1f);
                        vfxPool?.SpawnAfterimage(atk.PrimaryBodySkinnedMesh, abyss, 0.28f);
                        vfxPool?.SpawnInkCleaveBurst(contactPt, atk.Facing >= 0f ? -35f : 215f, 1.80f, abyss);
                        int rendDmg = Mathf.Max(48, Mathf.RoundToInt(data.damage * 0.15f));
                        def.Health = Mathf.Max(1, def.Health - rendDmg);
                        RelicSpecialTriggersP1++;
                        ShowCallout("深渊猎杀 · 三爪穿刺！", 0.85f);
                    }
                }

                int popupKind = data.isPhase2Ultimate || data.isShadowSkill ? 3
                    : ((counterHit || isCrit) ? 1 : (hitZone == HitZone.High ? 2 : 0));
                RecordHitPopup(defIdx, finalDmg, popupKind, contactPt);

                // Plan C + GOTY Sprint 1 3-Stage Staggered Impact Acoustics & 4-Weapon CoreHaptics:
                // 0ms weapon-signature transient -> 35ms low-end body thump -> 75ms material/vocal tail!
                float comboPitch = 1f + Mathf.Min(0.14f, Mathf.Max(0, comboCount[atkIdx] - 1) * 0.025f);
                if (counterHit || isCrit || data.isPhase2Ultimate)
                {
                    SF4NativeBridge.Instance?.EmitSound("criticalHit", 0.96f, pan, comboPitch);
                }
                else if (hitZone == HitZone.High)
                {
                    SF4NativeBridge.Instance?.EmitSound("headHit", 0.92f, pan, comboPitch);
                }
                else
                {
                    SF4NativeBridge.Instance?.EmitSound(heavy ? "hitHeavy" : "hitLight", heavy ? 0.94f : 0.82f, pan, comboPitch);
                }

                if (!data.IsKick && !probe.isChain)
                {
                    string sigCue = atk.Hero switch
                    {
                        HeroId.WuYong => "odachiSlice",
                        HeroId.XuXiao => "greatswordChime",
                        HeroId.SunDeng => "monkeyStaffCrack",
                        _ => atk.IsBeastForm ? "emperorBeastClaw" : "ninjatoTwinSlice"
                    };
                    SF4NativeBridge.Instance?.EmitSound(sigCue, heavy ? 0.86f : 0.68f, pan, comboPitch);
                }

                // Stage 2 (35ms): low-end punch thump / sub-bass
                SF4NativeBridge.Instance?.ScheduleSound(
                    (counterHit || isCrit) ? "shadowSubBass" : "hitHeavy",
                    (heavy || counterHit || isCrit) ? 0.86f : 0.68f,
                    pan,
                    (counterHit || isCrit) ? 0.95f : 0.72f,
                    0.035f);
                // Stage 3 (75ms): armor metallic ring OR flesh vocal hurt tail
                if (armorTarget)
                {
                    SF4NativeBridge.Instance?.ScheduleSound("blockClang", 0.62f, pan, 1.35f, 0.075f);
                }
                else if (comboCount[atkIdx] >= 2 || heavy || counterHit || isCrit)
                {
                    SF4NativeBridge.Instance?.ScheduleSound("vocalHurt", 0.76f, pan, def.Hero == HeroId.XuXiao ? 0.92f : 1.02f, 0.075f);
                }

                if (!string.IsNullOrEmpty(heroLoopCallout)) ShowCallout(heroLoopCallout, 0.82f);
                else if (warSpiritBreak) ShowCallout("圣焰破甲！", 0.82f);
                else if (counterHit) ShowCallout("破 招！", 0.78f);
                else if (isCrit) ShowCallout("会心一击！", 0.75f);
                else if (hitZone == HitZone.High && isFinalHitOfMove && !data.isPhase2Ultimate) ShowCallout("头部重击！", 0.55f);

                // GOTY Sprint 1: 4-Weapon Signature CoreHaptics (14=Katana, 15=Greatsword, 16=Staff, 17=Beast/Claw; 6=Crit/Counter!)
                int weaponHapticStyle = !data.IsKick
                    ? atk.Hero switch
                    {
                        HeroId.WuYong => 14,
                        HeroId.XuXiao => 15,
                        HeroId.SunDeng => 16,
                        _ => 17
                    }
                    : (heavy ? 1 : 0);
                int hapticStyle = triggerRiftExecution ? 18
                    : ((counterHit || isCrit || (hitZone == HitZone.High && heavy)) ? 6 : weaponHapticStyle);
                LastWeaponHapticStyle = hapticStyle;
                SF4NativeBridge.Instance?.EmitHaptic(hapticStyle, hapticStyle == 6 || hapticStyle == 18 ? 0.98f : (heavy ? 0.94f : 0.76f));
                if (heavy || counterHit || isCrit)
                {
                    SF4NativeBridge.Instance?.ScheduleHaptic(weaponHapticStyle, 0.86f, 0.038f);
                }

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
                        sig * 1.6f, isFinalBeat ? 1.25f : 0.98f, 0.30f, wide: isFinalBeat);
                    vfxPool?.SpawnSlashGash(contactPt, hitBeat % 2 == 0 ? -32f : 32f, sig * 1.75f, isFinalBeat ? 2.80f : 1.95f, 0.30f, 0.24f);
                    if (isFinalBeat)
                    {
                        vfxPool?.SpawnStateRing(contactPt, sig * 1.8f, 0.24f, 1.95f, 0.36f);
                        SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.96f, pan);
                    }
                    break;

                case HeroId.XuXiao:
                    vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 1.45f, sig * 1.55f, isFinalBeat ? 3.2f : 2.4f, 0.36f);
                    vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, sig, isFinalBeat ? 1.38f : 1.05f, 1.85f);
                    if (isFinalBeat)
                    {
                        vfxPool?.SpawnGroundImpactDust(def.transform.position + Vector3.up * 0.04f, sig, 1.40f, spawnCrater: true);
                        vfxPool?.SpawnStoneDebris(def.transform.position + Vector3.up * 0.04f, atk.Facing, 14, 1.15f);
                    }
                    break;

                case HeroId.SunDeng:
                    vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 1.55f, sig * 1.6f, isFinalBeat ? 3.2f : 2.5f, 0.36f);
                    vfxPool?.SpawnGoldenCloud(def.transform.position + Vector3.up * 0.45f, isFinalBeat ? 2.20f : 1.65f, 0.62f);
                    vfxPool?.SpawnRisingMotes(contactPt, sig * 1.5f, 8, 0.42f, 1.1f);
                    if (isFinalBeat)
                    {
                        vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, sig, 1.35f, 1.85f);
                        vfxPool?.SpawnGroundImpactDust(def.transform.position + Vector3.up * 0.04f, sig, 1.45f, spawnCrater: true);
                        vfxPool?.SpawnStoneDebris(def.transform.position + Vector3.up * 0.04f, atk.Facing, 14, 1.15f);
                    }
                    break;

                case HeroId.LiuQuanwei:
                    vfxPool?.SpawnBeastClawRip(def.transform.position + Vector3.up * 1.08f, atk.Facing, heavy: isFinalBeat);
                    if (isFinalBeat)
                    {
                        vfxPool?.SpawnLightning(def.transform.position + Vector3.up * 1.50f, sig * 1.6f, 3.0f, 0.38f);
                        vfxPool?.SpawnGroundFissure(def.transform.position, atk.Facing, sig, 1.32f, 1.85f);
                        vfxPool?.SpawnStoneDebris(def.transform.position + Vector3.up * 0.04f, atk.Facing, 12, 1.05f);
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
            if (!CourtActive && def.Hero == HeroId.XuXiao && !def.HasUsedDarkIncarnation)
            {
                ClearAllChoreographyStates();
                hitStopTicks = 10;
                comboCount[atkIdx] = 0;
                comboDamage[atkIdx] = 0;
                def.HasUsedDarkIncarnation = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.24f);
                ResetRevivedFighterState(def);
                def.InvulnTicks = 46;
                def.DarkIncarnationReviveTicks = 42;
                def.ShadowEmpowerTicks = 360;
                def.Energy = 100;
                ApplyReviveShockwavePush(def, atk, 7.8f, 6.2f);
                RecordHealPopup(defIdx, def.Health);
                Color ember = SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao);
                Vector3 revPt = def.transform.position + Vector3.up * 1.10f;
                hitFeel?.TriggerImpact(Vector2.up, true, true, edgeTint: ember);
                hitFeel?.TriggerDramaticFocus(revPt, 0.45f, 0.38f, 1.8f, 0.22f, 0.42f, ember, 0.85f);
                stageAtmosphere?.TriggerImpactLight(revPt, ember * 2.2f, 11.0f, 0.32f);
                vfxPool?.SpawnUltimateSuperFlash(def.transform.position, HeroId.XuXiao);
                vfxPool?.SpawnStoneDebris(def.transform.position + Vector3.up * 0.04f, 0f, 14, 1.15f);
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitSound("shadowSubBass", 0.94f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(5, 1.0f); // shadowSurge!
                ShowCallout("暗影化身 · 复苏！", 1.25f);
                return true;
            }

            // Wu Yong Passive: Shogun Cheat-Death Revive (once per round!)
            if (!CourtActive && def.Hero == HeroId.WuYong && !def.HasUsedShogunRevive)
            {
                ClearAllChoreographyStates();
                hitStopTicks = 9;
                comboCount[atkIdx] = 0;
                comboDamage[atkIdx] = 0;
                def.HasUsedShogunRevive = true;
                def.Health = Mathf.RoundToInt(def.MaxHealth * 0.18f);
                ResetRevivedFighterState(def);
                def.InvulnTicks = 32;
                def.ShadowEmpowerTicks = 360;
                def.Energy = Mathf.Min(100, def.Energy + 65);
                ApplyReviveShockwavePush(def, atk, 6.8f, 5.4f);
                RecordHealPopup(defIdx, def.Health);
                Color cyan = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
                Vector3 revPt = def.transform.position + Vector3.up * 1.10f;
                hitFeel?.TriggerImpact(Vector2.up, true, true, edgeTint: cyan);
                hitFeel?.TriggerDramaticFocus(revPt, 0.42f, 0.36f, 1.7f, 0.20f, 0.44f, cyan, 0.82f);
                stageAtmosphere?.TriggerImpactLight(revPt, cyan * 2.2f, 10.5f, 0.30f);
                vfxPool?.SpawnUltimateSuperFlash(def.transform.position, HeroId.WuYong);
                vfxPool?.SpawnStoneDebris(def.transform.position + Vector3.up * 0.04f, 0f, 12, 1.05f);
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitSound("midnightPhase", 0.92f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(5, 1.0f); // shadowSurge!
                ShowCallout("幕府执念 · 绝境再起！", 1.20f);
                return true;
            }

            // Rift Tower Relic: 涅槃余烬 (Phoenix Ash — once per floor, save P1 from lethal blow at 1 HP + 25% heal + knockback!)
            if (defIdx == 0 && HasPlayerRelic(RelicPhoenixAsh) && !phoenixAshUsedThisMatch)
            {
                ClearAllChoreographyStates();
                hitStopTicks = 9;
                comboCount[atkIdx] = 0;
                comboDamage[atkIdx] = 0;
                phoenixAshUsedThisMatch = true;
                def.Health = Mathf.Max(1, Mathf.RoundToInt(def.MaxHealth * 0.25f));
                ResetRevivedFighterState(def);
                def.InvulnTicks = 36;
                def.ShadowEmpowerTicks = Mathf.Max(def.ShadowEmpowerTicks, 180); // 3s automatic Shadow Surge domain!
                RelicSpecialTriggersP1++;
                ApplyReviveShockwavePush(def, atk, 7.2f, 5.2f);
                RecordHealPopup(0, def.Health);
                Color phoenixCol = new Color(3.2f, 1.35f, 0.24f, 1f);
                Vector3 revPt = def.transform.position + Vector3.up * 1.10f;
                hitFeel?.TriggerStarkFrame(def.Facing, 0.30f);
                hitFeel?.TriggerImpact(Vector2.up, true, true, edgeTint: phoenixCol);
                stageAtmosphere?.TriggerBladeWindImpulse(revPt, def.Facing, 1.80f);
                stageAtmosphere?.TriggerImpactLight(revPt, phoenixCol, 10.5f, 0.30f);
                vfxPool?.SpawnStateRing(revPt, phoenixCol, 0.25f, 2.65f, 0.38f);
                vfxPool?.SpawnStoneDebris(def.transform.position + Vector3.up * 0.04f, 0f, 10, 1.0f);
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.96f, pan);
                SF4NativeBridge.Instance?.EmitHaptic(5, 1.0f);
                ShowCallout("涅槃余烬 · 暗影领域！", 1.25f);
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
                    atk.StunTicks = Mathf.Max(atk.StunTicks, 16);
                    atk.StunInitialTicks = Mathf.Max(atk.StunInitialTicks, 16);
                }
            }
        }

        private void CheckDefeatOrRevive(int atkIdx, int defIdx, float pan)
        {
            var atk = fighters[atkIdx];
            var def = fighters[defIdx];
            if (def.Health > 0 || koSequenceActive) return;

            if (IsTrainingSandbox)
            {
                def.Health = def.MaxHealth;
                def.GuardMeter = 1000;
                hudDirty = true;
                return;
            }

            if (TryConsumeRevive(atkIdx, defIdx, pan)) return;

            // SF4 Cinematic KO Slow-Motion Finisher (0.96s Round KO / 2.20s 2-Stage Match Victory Orbit!)
            ClearAllChoreographyStates();
            hitStopTicks = 0;
            hitStopAttackerIdx = -1;
            fixedAccum = 0f;
            int targetWins = config.EffectiveRoundsToWin;
            bool isMatchFinish = (wins[atkIdx] + 1) >= targetWins;
            float koDur = isMatchFinish ? 2.20f : 0.96f;
            koSequenceActive = true;
            koSequenceRemaining = koDur;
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
            def.Velocity = new Vector3(atk.Facing * 7.8f, 4.2f, 0f);
            def.TriggerHitRecoil(atk.Facing, heavy: true, highHit: false);
            def.TriggerRagdollKnockdown(def.Velocity, atk.Facing, lowSweep: false, heavySlam: true);
            hitFeel?.TriggerKoFinish(atkIdx, defIdx, koDur, isMatchFinish: isMatchFinish);
            Vector3 koPt = def.transform.position + Vector3.up * 1.05f;
            BroadcastClothShockwave(koPt, 14.5f);
            stageAtmosphere?.TriggerImpactLight(koPt, SF4HeroCatalog.SignatureHdrColor(atk.Hero) * 2.4f, 12.0f, 0.40f);
            vfxPool?.SpawnKoFinisherBurst(koPt, def.transform.position, atk.Facing, atk.Hero);
            SF4NativeBridge.Instance?.EmitSound("koFinishBoom", 0.98f, pan);
            SF4NativeBridge.Instance?.EmitHaptic(2, 1.0f); // koFinishSlam!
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
                hitStopAttackerIdx = -1;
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
                    d.TriggerRagdollKnockdown(d.Velocity, away, lowSweep: false, heavySlam: true);
                }
                hitFeel?.TriggerKoFinish(0, 1, 0.92f);
                Vector3 mid = (fighters[0].transform.position + fighters[1].transform.position) * 0.5f;
                BroadcastClothShockwave(mid + Vector3.up * 1.05f, 14.0f);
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
            hitStopAttackerIdx = -1;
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

        private static string FormatVictoryBanner(int winnerIdx, SF4FighterController winner)
        {
            if (winnerIdx != 0) return "战 败";
            float hpPct = winner != null && winner.MaxHealth > 0 ? winner.Health / (float)winner.MaxHealth : 0.5f;
            if (hpPct >= 0.99f) return "无 伤 完 胜！";
            if (hpPct <= 0.22f) return "绝 境 翻 盘！";
            return "完 胜！";
        }

        private void FinalizeKoOutcome()
        {
            if (!koSequenceActive) return;
            int targetWins = config.EffectiveRoundsToWin;
            bool wasDoubleKo = koIsDoubleKo;
            bool bothOnMatchPoint = wins[0] == targetWins - 1 && wins[1] == targetWins - 1;
            bool willEndMatch = wasDoubleKo
                ? !bothOnMatchPoint && (wins[0] + 1 >= targetWins || wins[1] + 1 >= targetWins)
                : (wins[Mathf.Clamp(koWinnerIndex, 0, 1)] + 1 >= targetWins);
            koSequenceActive = false;
            koSequenceRemaining = 0f;
            koIsDoubleKo = false;
            koIsTimeout = false;
            hitStopTicks = 0;
            hitStopAttackerIdx = -1;
            fixedAccum = 0f;
            hitFeel?.ClearKoFinish(smoothExit: willEndMatch);

            if (wasDoubleKo)
            {
                // Double KO / Draw: grant both a round unless both would reach targetWins (in which case play Final Tiebreaker Round!)
                if (bothOnMatchPoint)
                {
                    // A drawn trial is replayed from zero. Never combine two
                    // rounds of manual inputs for a single-round objective.
                    if (CourtActive && config.courtTrial)
                    {
                        roundNumber = 1;
                        courtDeflects = courtBlocks = courtBreaks = courtCrossings = courtPrecise = courtReplyHits = 0;
            deflectStreak[0] = deflectStreak[1] = 0;
            deflectStreakIdleTicks[0] = deflectStreakIdleTicks[1] = 0;
            p2PerilousSeq = 0;
                    }
                    else roundNumber++;
                    roundGongPlayed = false;
                    ResetRoundPositions(resetForms: false);
                    hitFeel?.StartRoundIntro(roundNumber);
                    ShowCallout("加 赛 决 胜！", 1.20f);
                    hudDirty = true;
                    return;
                }
                wins[0]++;
                wins[1]++;
                if (wins[0] >= targetWins || wins[1] >= targetWins)
                {
                    int w = wins[0] >= targetWins ? 0 : 1;
                    matchOver = true;
                    winnerIndex = w;
                    fighters[w].PlayVictoryAnimation();
                    ShowCallout(FormatVictoryBanner(w, fighters[w]), 2.0f);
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
            if (wins[atkIdx] >= targetWins)
            {
                matchOver = true;
                winnerIndex = atkIdx;
                atk.PlayVictoryAnimation();
                ShowCallout(FormatVictoryBanner(atkIdx, atk), 2.0f);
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
                || fighters[0].ShunGokuLocked
                || fighters[1].ShunGokuLocked;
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

        /// <summary>Plan C P2 Practice Dojo & Tutorial dummy: 0 = stand, 1 = auto-guard (high/low), 2 = guard + reversal (or telegraphed tutorial swing), 3 = anti-air.</summary>
         private readonly bool[] fixedCounterArmed = new bool[2];
    private readonly bool[] neutralDeflectArmed = new bool[2];
    private readonly bool[] passiveGuardOnly = new bool[2];
    private readonly int[] forwardCounterChordTicks = new int[2];
    private readonly int[] whiffRecoveryTicks = new int[2];
    private readonly int[] comboProrationHits = new int[2];
    private int tutorialSkillToggle = 0;
    private readonly int[] burnoutTicks = new int[2];
    private readonly int[] venomGreyHp = new int[2];
    private readonly int[] mudraSealTicks = new int[2];
    private readonly int[] wuTianluMarks = new int[2];
    private readonly bool[] wuJustFrameConsumed = new bool[2];
    private readonly int[] prevJustFrameGuard = new int[2];
    private readonly int[] xuAdvanceTicks = new int[2];
    private readonly bool[] riftImpactArmed = new bool[2];
    private readonly int[] riftArmorCharges = new int[2];
    private readonly float[] modernMoveScale = new float[] { 1f, 1f };

    private void TriggerBurnoutState(int idx, SF4FighterController f)
    {
        if (burnoutTicks[idx] > 0) return;
        burnoutTicks[idx] = 360;
        ShowCallout("架势崩解 · 气绝！", 0.88f);
        hudDirty = true;
    }

    private FighterInputState EvaluatePracticeDummyInput(SF4FighterController ai, SF4FighterController p1, float dist, int toward)
    {
        var inp = new FighterInputState();
        int mode = Mathf.Clamp(config.practiceDummyMode, 0, 3);

        if (masterTrialDojo20.IsActive)
        {
            int st = masterTrialDojo20.ActiveStageNumber;
            if (st == 1 || st == 11)
            {
                if (st == 11 && burnoutTicks[0] == 0) TriggerBurnoutState(0, p1);
                if (ai.StunTicks == 0 && ai.KnockdownTicks == 0 && ai.CurrentMove == MoveId.None)
                {
                    if (dist > 1.72f) { inp.moveX = toward; return inp; }
                    if (tutorialSwingCooldownTicks > 0) tutorialSwingCooldownTicks--;
                    else { tutorialSwingCooldownTicks = 78; inp.weaponPressed = true; return inp; }
                }
                return inp;
            }
            if (st == 3)
            {
                // Whiff-Punish trial: dummy periodically swings Heavy from slightly outside range
                if (ai.StunTicks == 0 && ai.KnockdownTicks == 0 && ai.CurrentMove == MoveId.None)
                {
                    if (tutorialSwingCooldownTicks > 0) tutorialSwingCooldownTicks--;
                    else { tutorialSwingCooldownTicks = 88; inp.weaponHeldHeavy = true; return inp; }
                }
                return inp;
            }
            if (st == 7 && ai.Hero == HeroId.SunDeng && !ai.IsMonkeyPerched)
            {
                if (ai.StunTicks == 0 && ai.KnockdownTicks == 0 && ai.CurrentMove == MoveId.None)
                {
                    if (tutorialSwingCooldownTicks > 0) tutorialSwingCooldownTicks--;
                    else { tutorialSwingCooldownTicks = 64; inp.rangedPressed = true; return inp; }
                }
                return inp;
            }
            if (st == 8 && venomGreyHp[0] <= 0 && p1.Health > 200)
            {
                venomGreyHp[0] = 240;
            }
        }

        if (CourtActive && mode==2)
        {
            if (ai.StunTicks!=0 || ai.KnockdownTicks!=0 || ai.CurrentMove!=MoveId.None) return inp;
            if (dist>1.57f) { inp.moveX=toward; return inp; }
            if (tutorialSwingCooldownTicks>0)
            {
                if (--tutorialSwingCooldownTicks==26) ShowCallout("看肩起势 · 迎刃时接",.4f);
            }
            else
            {
                inp.weaponPressed=true;
                tutorialSwingCooldownTicks=85;
            }
            return inp;
        }
        if (mode == 0) return inp;

        // Interactive Tutorial Beat 2: alternate telegraphed slashes & shadow skills so player practices `→ + Guard` fixed skill counter!
        if (config.tutorialMode && mode == 2)
        {
            if (ai.StunTicks == 0 && ai.KnockdownTicks == 0 && ai.CurrentMove == MoveId.None)
            {
                if (dist > 1.68f)
                {
                    inp.moveX = toward;
                    return inp;
                }
                if (tutorialSwingCooldownTicks > 0)
                {
                    tutorialSwingCooldownTicks--;
                }
                else
                {
                    tutorialSwingCooldownTicks = 92;
                    tutorialSkillToggle++;
                    if (tutorialSkillToggle % 2 == 0)
                    {
                        ai.Energy = 100;
                        inp.shadowPressed = true;
                    }
                    else
                    {
                        inp.weaponPressed = true;
                    }
                    return inp;
                }
            }
            return inp;
        }

            bool p1Low = false;
            if (p1.CurrentMove != MoveId.None)
            {
                var pd = SF4HeroCatalog.FrameData(p1.Hero, p1.CurrentMove, p1.IsBeastForm, p1.MoveChargeTicks);
                p1Low = pd.isLow && !p1.MoveStartedAirborne;
            }

            if (mode == 3 && p1.transform.position.y > 0.30f && dist < 2.4f && ai.StunTicks == 0 && ai.KnockdownTicks == 0)
            {
                inp.weaponPressed = true;
                inp.vertical = 1;
                return inp;
            }

            if (mode == 2)
            {
                if (ai.StunTicks > 0 && ai.IsGuarding) practiceReversalArmed = true;
                if (practiceReversalArmed && ai.StunTicks == 0 && ai.KnockdownTicks == 0 && ai.CurrentMove == MoveId.None)
                {
                    practiceReversalArmed = false;
                    inp.weaponPressed = true;
                    inp.moveX = toward;
                    return inp;
                }
            }

            inp.guardHeld = true;
            if (p1Low) inp.vertical = -1;
            return inp;
        }

        // Shared by the rival and the optional player-side spectator. Practice
        // dummies and recorded ghosts keep their own input sources.
        private FighterInputState PlanCourtInput(int side)
        {
            var self = fighters[side];
            var foe = fighters[1-side];
            int level = Mathf.Clamp(config.aiDifficulty,0,2);
            if (matchOver || koSequenceActive || hitStopTicks > 0 || AnyChoreographyActive ||
                self.IsDefeatedNow || self.StunTicks > 0 || self.KnockdownTicks > 0 || self.DizzyTicks > 0 ||
                self.CatchTicks > 0 || self.IsGrappleVictim || self.transform.position.y > .05f)
                return default;
            if (self.CurrentMove != MoveId.None)
            {
                if (self.CourtReply && self.ReplyLanded && self.Hero == HeroId.WuYong &&
                    self.CurrentMove == MoveId.WeaponUp && level > 0)
                    return new FighterInputState { guardHeld = true };
                bool canLink = self.CurrentMove == MoveId.Jab && level > 0 ||
                               self.CurrentMove == MoveId.Cross && level > 1;
                if (canLink && self.MoveConnected && !self.QueuedNextCombo && !moveBlockedLast[side])
                    return new FighterInputState { weaponPressed = true };
                // Commit from visible posture and earlier exchanges. Never
                // inspect the other player's directional input.
                if (level > 0 && !self.MoveConnected && foe.CurrentMove != MoveId.None &&
                    (self.CurrentMove == MoveId.Jab || self.CurrentMove == MoveId.Cross ||
                     self.CurrentMove == MoveId.Heavy))
                {
                    int line = courtPlan[side].PlanBlade(self.Hero, level, self.GuardMeter);
                    return new FighterInputState { moveX = line * (int)self.Facing };
                }
                return default;
            }
            float dx = foe.transform.position.x - self.transform.position.x;
            int toward = dx >= 0f ? 1 : -1;
            MoveId move = foe.CurrentMove;
            var data = move == MoveId.None ? default(MoveFrameData)
                : SF4HeroCatalog.FrameData(foe.Hero,move,false,0);
            bool strike = move != MoveId.None && !data.IsDash && !data.IsRoll && !data.IsThrow;
            bool windup = foe.MoveAge < data.startup + data.active;
            var view = new SF4CourtOpponent.View {
                hero = self.Hero, level = level, gap = Mathf.Abs(dx), toward = toward,
                corner = -self.transform.position.x * toward > ArenaHalfWidth - .72f,
                posture = self.GuardMeter, enemyPosture = foe.GuardMeter, reply = self.RiposteWindowTicks,
                full = self.Energy >= 100, catchReady = self.CatchCooldown == 0 && self.GuardLockoutTicks == 0
                    && burnoutTicks[side] == 0 && whiffRecoveryTicks[side] == 0,
                enemyGuard = foe.IsGuarding, enemyLowGuard = foe.IsCrouching,
                enemyOpen = foe.DizzyTicks > 0, enemyAir = foe.transform.position.y > .38f,
                enemyMove = move, enemyAge = foe.MoveAge, threat = strike && windup,
                low = data.isLow && !foe.MoveStartedAirborne, kick = data.IsKick,
                heavy = move == MoveId.Heavy || move == MoveId.Finisher,
                missed = strike && !windup && !foe.MoveConnected
            };
            return courtPlan[side].Choose(in view);
        }

#if UNITY_EDITOR
        public FighterInputState SampleCourtLeadForTest() => EvaluateP1SwordSoulAIInput();
#endif

        private FighterInputState EvaluateTacticalAIInput()
        {
            var ai = fighters[1];
            var p1 = fighters[0];
            var outInp = new FighterInputState();

            float dx = p1.transform.position.x - ai.transform.position.x;
            float dist = Mathf.Abs(dx);
            int toward = dx >= 0 ? 1 : -1;

            // Active 2.0 Blade Clash Bind: AI participates fairly in the 3-way RPS!
            if (config.enable20ClashBind && bladeClash20.IsClashBindActive)
            {
                return bladeClash20.BuildAIClashInput(config.aiDifficulty, (int)ai.Facing, ai.GuardMeter, combatRngState ^ (uint)simTickCount);
            }

            // Plan C P2: Practice Dojo & Tutorial dummy replaces tactical AI
            if (IsTrainingSandbox)
            {
                return EvaluatePracticeDummyInput(ai, p1, dist, toward);
            }
            if (config.ghostAiEnabled)
            {
                bool p1Attacking = p1.CurrentMove != MoveId.None;
                bool p1IsLow = false;
                if (p1Attacking)
                {
                    var p1d = SF4HeroCatalog.FrameData(p1.Hero, p1.CurrentMove, p1.IsBeastForm, p1.MoveChargeTicks);
                    p1IsLow = p1d.isLow && !p1.MoveStartedAirborne;
                }
                bool p1Corner = Mathf.Abs(p1.transform.position.x) >= ArenaHalfWidth - 0.95f;
                return neuralGhost20.EvaluateGhostInput((int)ai.Facing, dist, p1Attacking, p1Corner, ai.Energy, p1IsLow);
            }

            // Legacy clash standoff mash cadence scales with difficulty
            if (clashStandoffTicks > 0)
            {
                int period = config.aiDifficulty >= 2 ? 5 : (config.aiDifficulty == 1 ? 7 : 9);
                if ((clashStandoffTicks + aiDecisionSeq) % period == 0) outInp.weaponPressed = true;
                return outInp;
            }

            // Air tech roll while juggled + Shadow Burst escape under heavy combo loss
            if (ai.StunTicks > 0 && !ai.IsGuarding && ai.KnockdownTicks == 0 && config.aiDifficulty >= 1 && !AnyChoreographyActive)
            {
                if (ai.transform.position.y > 0.12f && ai.Velocity.y < 0f)
                {
                    int techRoll = (aiDecisionSeq + ai.JuggleHitsTaken + comboCount[0]) % 3;
                    if (techRoll < config.aiDifficulty)
                    {
                        outInp.vertical = -1;
                        outInp.moveX = -toward;
                        return outInp;
                    }
                }
                if (!CourtActive && !ai.ShadowBurstUsed && ai.Energy >= ShadowBurstCost && comboCount[0] >= (config.aiDifficulty >= 2 ? 4 : 6))
                {
                    outInp.guardHeld = true;
                    outInp.shadowPressed = true;
                    return outInp;
                }
            }

            // Reactive AI Throw-Tech during clinch lock
            if (throwChoreo.active && throwChoreo.defIdx == 1 && config.aiDifficulty >= 1)
            {
                bool techWindow = config.aiDifficulty >= 2
                    ? (throwChoreo.tick == 7 && ((aiDecisionSeq + tickCount) % 5 < 3))
                    : (throwChoreo.tick == 8 && ((aiDecisionSeq + tickCount) % 3 == 0));
                if (techWindow)
                {
                    outInp.quickThrowPressed = true;
                }
                return outInp;
            }

            // AI Wake-up options in final 22 ticks of knockdown
            if (ai.KnockdownTicks > 0)
            {
                aiPendingRollTicks = 0;
                if (ai.KnockdownTicks <= 22 && ai.transform.position.y <= 0.04f && config.aiDifficulty >= 1)
                {
                    bool aiCorneredKd = (ai.transform.position.x <= -ArenaHalfWidth + 0.75f && toward > 0)
                        || (ai.transform.position.x >= ArenaHalfWidth - 0.75f && toward < 0);
                    int choice = (aiDecisionSeq + ai.KnockdownTicks) % 4;
                    if (dist < 1.45f && choice == 0)
                    {
                        outInp.kickPressed = true;
                    }
                    else if (aiCorneredKd && dist < 2.1f && choice <= 2)
                    {
                        outInp.vertical = -1;
                        outInp.moveX = toward;
                    }
                    else
                    {
                        outInp.guardHeld = true;
                        outInp.moveX = -toward;
                    }
                }
                return outInp;
            }

            if (ai.StunTicks > 0 || ai.DarkIncarnationReviveTicks > 0)
            {
                aiPendingRollTicks = 0;
                return outInp;
            }

            if (CourtActive) return PlanCourtInput(1);

            // AI 3-Hit Combo Continuation & Hit-Confirm Shadow Cancel (only on true hit confirm!)
            if (ai.CurrentMove != MoveId.None)
            {
                aiPendingRollTicks = 0;
                if ((ai.CurrentMove == MoveId.Jab || ai.CurrentMove == MoveId.Cross) && ai.MoveConnected && !moveBlockedLast[1] && config.aiDifficulty >= 1)
                {
                    if (!CourtActive && ai.Energy >= ShadowArtCost && (aiDecisionSeq % 3 == 0))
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

            // Xuanyuan (SunDeng) perched AI plunges or casts Heavenly Pillar cleanly onto player
            if (ai.IsMonkeyPerched)
            {
                aiPendingRollTicks = 0;
                if (ai.MonkeyPerchTicks <= 130)
                {
                    if (!CourtActive && ai.Energy >= ShadowArtCost && dist < 2.2f && (aiDecisionSeq % 3 == 0))
                        outInp.shadowPressed = true;
                    else
                        outInp.weaponPressed = true;
                }
                return outInp;
            }

            // Finish active 2-tick corner/evasion roll chord cleanly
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

            // Human-like visual reaction delay (Learning 24f / Normal 18f / Master 14f — ZERO Frame-1/Frame-2 input reading!)
            int minReactAge = config.aiDifficulty >= 2 ? 14 : (config.aiDifficulty == 1 ? 18 : 24);

            // Counterplay vs the player's ultimate: ONLY after human visual reaction delay!
            if (p1.CurrentMove == MoveId.Phase2Ultimate && p1.MoveAge >= minReactAge)
            {
                var ultData = SF4HeroCatalog.FrameData(p1.Hero, MoveId.Phase2Ultimate, p1.IsBeastForm, 0);
                if (aiUltReactRoll < 0)
                {
                    aiUltReactRoll = NextCombatRngPct();
                }
                int reactChance = config.aiDifficulty >= 2 ? 82 : (config.aiDifficulty == 1 ? 58 : 30);
                bool reacts = aiUltReactRoll < reactChance;
                if (reacts && p1.MoveAge < ultData.startup + ultData.active)
                {
                    if (p1.Hero == HeroId.WuYong)
                    {
                        if (p1.MoveAge >= 22 && p1.MoveAge <= 29 && ai.transform.position.y <= 0.04f)
                        {
                            outInp.vertical = 1;
                            outInp.moveX = -toward;
                            return outInp;
                        }
                        return outInp;
                    }
                    outInp.guardHeld = true;
                    outInp.moveX = -toward;
                    return outInp;
                }
            }
            else if (p1.CurrentMove != MoveId.Phase2Ultimate)
            {
                aiUltReactRoll = -1;
            }

            // Heavy overhead / unblockable threat counterplay (genuine >= 10f / 167ms visual reaction delay on Master,
            // >= 14f on Challenging — evaluates immediately once seen instead of stalling on stale neutral cadence!)
            if (p1.CurrentMove != MoveId.None && dist < 2.35f && config.aiDifficulty >= 1)
            {
                var p1ThreatData = SF4HeroCatalog.FrameData(p1.Hero, p1.CurrentMove, p1.IsBeastForm, p1.MoveChargeTicks);
                bool heavyOrUnblockable = p1ThreatData.breaksBlock || p1.CurrentMove == MoveId.Heavy || p1.IaidoChargeTicks >= 20;
                int threatReactAge = config.aiDifficulty >= 2 ? 10 : 14;
                if (heavyOrUnblockable && p1.MoveAge >= threatReactAge && p1.MoveAge < p1ThreatData.startup + p1ThreatData.active)
                {
                    int threatRng = NextCombatRngPct();
                    if (dist <= 1.45f && threatRng < 45)
                    {
                        outInp.kickPressed = true;
                    }
                    else if (ai.transform.position.y <= 0.04f)
                    {
                        aiPendingRollTicks = 1;
                        aiPendingRollDir = toward;
                        outInp.vertical = -1;
                        outInp.moveX = toward;
                    }
                    aiDecisionCooldown = config.aiDifficulty >= 2 ? 10 : 15;
                    return outInp;
                }
            }

            // Human-like martial pacing cadence (Learning 24f / Normal 15f / Master 10f)
            int reactionCadence = config.aiDifficulty == 0 ? 24 : (config.aiDifficulty == 1 ? 15 : 10);

            if (aiDecisionCooldown > 0)
            {
                aiDecisionCooldown--;
                outInp.moveX = aiPlannedRelDir * toward;
                return outInp;
            }
            aiDecisionCooldown = reactionCadence;
            int seq = aiDecisionSeq++;
            int rng = NextCombatRngPct();

            // Anti-Air / Anti-Perch: punish jumping or perched opponent with upward anti-air!
            if ((p1.IsMonkeyPerched || p1.transform.position.y > 0.38f) && dist <= 2.15f && config.aiDifficulty >= 1)
            {
                if (!CourtActive && p1.IsMonkeyPerched && ai.Hero == HeroId.LiuQuanwei && !ai.IsBeastForm && ai.Energy >= ShadowArtCost)
                {
                    outInp.shadowPressed = true;
                }
                else if (rng < 62)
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

            // Fair reaction-delayed defense (only after player's attack has been visible >= minReactAge ticks;
            // bright-gold unblockable Heavy windups are recognizable at 10f / 167ms on Master difficulty!)
            if (p1.CurrentMove != MoveId.None && dist < 2.35f)
            {
                var p1Data = SF4HeroCatalog.FrameData(p1.Hero, p1.CurrentMove, p1.IsBeastForm, p1.MoveChargeTicks);
                bool unblockableThreat = p1Data.breaksBlock || p1.CurrentMove == MoveId.Heavy || p1.IaidoChargeTicks >= 20;
                int effectiveReactAge = (unblockableThreat && config.aiDifficulty >= 2) ? 10 : minReactAge;
                if (p1.MoveAge >= effectiveReactAge)
                {
                    bool p1InWhiffRecovery = p1.MoveAge >= p1Data.startup + p1Data.active && !p1.MoveConnected;
                    if (p1InWhiffRecovery && config.aiDifficulty >= 1)
                    {
                        // Genuine whiff-punish!
                        outInp.weaponPressed = true;
                        outInp.moveX = toward;
                        return outInp;
                    }
                    if (p1.MoveAge < p1Data.startup + p1Data.active)
                    {
                        if (unblockableThreat && config.aiDifficulty >= 1)
                        {
                            if (dist <= 1.45f && rng < 50)
                            {
                                outInp.kickPressed = true;
                            }
                            else if (ai.transform.position.y <= 0.04f)
                            {
                                aiPendingRollTicks = 1;
                                aiPendingRollDir = toward;
                                outInp.vertical = -1;
                                outInp.moveX = toward;
                            }
                            return outInp;
                        }
                        // Master AI occasionally attempts forward Just-Parry (`→ + Guard`), otherwise blocks High/Mid/Low properly!
                        bool p1LowNow = p1Data.isLow && !p1.MoveStartedAirborne;
                        int parryChance = config.aiDifficulty >= 2 ? 22 : (config.aiDifficulty == 1 ? 8 : 0);
                        if (!p1LowNow && rng < parryChance)
                        {
                            outInp.guardHeld = true;
                            outInp.moveX = toward;
                            return outInp;
                        }
                        int blockChance = config.aiDifficulty >= 2 ? 78 : (config.aiDifficulty == 1 ? 56 : 28);
                        if (rng < blockChance)
                        {
                            outInp.guardHeld = true;
                            outInp.moveX = -toward;
                            outInp.vertical = p1LowNow ? -1 : 0;
                            aiPlannedRelDir = -1;
                            return outInp;
                        }
                    }
                }
                else if (unblockableThreat && p1.MoveAge >= 6 && config.aiDifficulty >= 2)
                {
                    // Stay neutral/mobile while reading the unblockable gold windup instead of suiciding into armor!
                    outInp.moveX = -toward;
                    return outInp;
                }
            }

            // Corner escape: forward roll or jump-over when backed into arena edge under pressure
            bool aiCornered = (ai.transform.position.x <= -ArenaHalfWidth + 0.65f && toward > 0)
                || (ai.transform.position.x >= ArenaHalfWidth - 0.65f && toward < 0);
            if (aiCornered && dist < 1.95f && rng < 26)
            {
                if (rng < 13 || ai.transform.position.y > 0.04f)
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

            // Whiff-punish guard lockout (after a whiffed deflect!)
            if (config.aiDifficulty >= 1 && p1.GuardLockoutTicks > 0 && dist < 2.05f)
            {
                outInp.weaponPressed = true;
                outInp.moveX = toward;
                return outInp;
            }

            // Hero-calibrated optimal footsies spacing (blade-tip sweetspot range!)
            float idealRange = ai.Hero switch
            {
                HeroId.SunDeng => 1.62f,
                HeroId.XuXiao => 1.54f,
                HeroId.WuYong => 1.48f,
                HeroId.LiuQuanwei => ai.IsBeastForm ? 1.24f : 1.08f,
                _ => 1.45f
            };

            // Spend full Ultimate or Shadow Art at meaningful spacing (never blind point-blank spam)
            if (!CourtActive && ai.IsPhase2UltimateReady && dist <= idealRange + 0.65f && (ai.Health < ai.MaxHealth * 0.55f || rng < 22))
            {
                outInp.ultimatePressed = true;
                return outInp;
            }
            if (!CourtActive && ai.Energy >= ShadowArtCost && dist <= idealRange + 0.45f && rng < 16)
            {
                outInp.shadowPressed = true;
                outInp.vertical = (seq % 2 == 0) ? -1 : 0;
                outInp.moveX = toward;
                return outInp;
            }

            // Far Neutral: advance into footsies range or harass with signature ranged tool
            if (dist > idealRange + 0.58f)
            {
                aiPlannedRelDir = 1;
                outInp.moveX = toward;
                if (dist <= 3.75f && CanCastRanged(1, ai) && rng < 24)
                {
                    outInp.rangedPressed = true;
                }
                return outInp;
            }

            // Opening neutral beat: read the opponent's initial spacing/stance for 1 cadence instead of blind Frame-0 mashing!
            if (seq == 0 && p1.CurrentMove == MoveId.None)
            {
                aiPlannedRelDir = -1;
                outInp.moveX = -toward;
                return outInp;
            }

            // Footsies Neutral & Pressure Mixup: weighted utility selection based on spacing and opponent guard!
            bool p1GuardingHigh = p1.IsGuarding && !p1.IsCrouching;
            bool p1Crouching = p1.IsCrouching;

            if (dist <= ThrowMaxDist + 0.08f && p1.IsGuarding && rng < (config.aiDifficulty >= 2 ? 34 : 20))
            {
                outInp.quickThrowPressed = true;
                outInp.moveX = (rng % 2 == 0) ? toward : -toward;
                return outInp;
            }

            if (dist < idealRange - 0.34f)
            {
                // Close range: fast poke, low sweep vs standing guard, overhead heavy vs crouch, or micro-shimmy back!
                if (p1GuardingHigh && rng < 45)
                {
                    outInp.kickPressed = true;
                    outInp.vertical = -1;
                }
                else if (p1Crouching && rng < 40)
                {
                    outInp.weaponHeldHeavy = true;
                }
                else if (rng < 38)
                {
                    outInp.weaponPressed = true;
                }
                else if (rng < 64)
                {
                    outInp.kickPressed = true;
                }
                else if (rng < 82)
                {
                    aiPlannedRelDir = -1;
                    outInp.moveX = -toward; // Footsies shimmy back to bait whiff!
                }
                else
                {
                    outInp.weaponPressed = true;
                    outInp.moveX = -toward;
                }
                return outInp;
            }

            // Sweetspot Footsies Band (around blade-tip idealRange): weave forward/back pokes, lows, heavies, and micro-spacing
            aiPlannedRelDir = (rng < 36) ? -1 : ((rng < 72) ? 1 : 0);
            if (p1GuardingHigh && rng < 32)
            {
                outInp.weaponPressed = true;
                outInp.vertical = -1; // Low blade sweep vs standing guard
            }
            else if (p1Crouching && rng < 28)
            {
                outInp.weaponHeldHeavy = true; // Overhead smash vs crouch-guard
            }
            else if (rng < 30)
            {
                outInp.weaponPressed = true; // Primary blade-tip poke
            }
            else if (rng < 50)
            {
                outInp.weaponPressed = true;
                outInp.moveX = toward; // Advancing lunge poke
            }
            else if (rng < 66)
            {
                outInp.kickPressed = true;
                outInp.moveX = toward;
            }
            else if (rng < 78)
            {
                outInp.weaponHeldHeavy = true;
            }
            else
            {
                outInp.moveX = aiPlannedRelDir * toward; // Neutral footsies footwork breath
            }
            return outInp;
        }

        // ── v1.1 GGPO Rollback Foundation (`ISF4DeterministicSim`) ──

        private static SF4FighterSimSnapshot CaptureFighterSnap(SF4FighterController f)
        {
            if (f == null) return default;
            Vector3 p = f.transform.position;
            return new SF4FighterSimSnapshot
            {
                posX = p.x,
                posY = p.y,
                velX = f.Velocity.x,
                velY = f.Velocity.y,
                facing = f.Facing,
                health = f.Health,
                maxHealth = f.MaxHealth,
                energy = f.Energy,
                guardMeter = f.GuardMeter,
                currentMove = f.CurrentMove,
                moveAge = f.MoveAge,
                moveChargeTicks = f.MoveChargeTicks,
                moveHitsLanded = f.MoveHitsLanded,
                stunTicks = f.StunTicks,
                knockdownTicks = f.KnockdownTicks,
                dizzyTicks = f.DizzyTicks,
                invulnTicks = f.InvulnTicks,
                parryWindowTicks = f.ParryWindowTicks,
                parryCooldownTicks = f.ParryCooldownTicks,
                guardLockoutTicks = f.GuardLockoutTicks,
                isGuarding = f.IsGuarding,
                isCrouching = f.IsCrouching,
                isBeastForm = f.IsBeastForm,
                isMonkeyPerched = f.IsMonkeyPerched,
                catchTicks = f.CatchTicks, catchCooldown = f.CatchCooldown, replyWindow = f.RiposteWindowTicks,
                manualGuard = f.IsManualGuarding, strongCatch = f.StrongCatch,
                courtReply = f.CourtReply, replyLanded = f.ReplyLanded,
                courtBladeRecoil = f.CourtBladeRecoil,
                activePerilous = f.ActivePerilous,
                isCombatArtActive = f.IsCombatArtActive,
                isDeathblowActive = f.IsDeathblowActive,
                chainPressureRemaining = f.ChainPressureRemaining,
                moveConnected = f.MoveConnected
            };
        }

        private void RestoreFighterSnap(SF4FighterController f, in SF4FighterSimSnapshot s)
        {
            if (f == null) return;
            f.SnapSimPosition(new Vector3(s.posX, s.posY, 0f));
            f.Velocity = new Vector3(s.velX, s.velY, 0f);
            f.Facing = s.facing;
            f.Health = s.health;
            f.Energy = s.energy;
            f.GuardMeter = s.guardMeter;
            bool validMove = !CourtActive || IsCourtMove(s.currentMove);
            f.CurrentMove = validMove ? s.currentMove : MoveId.None;
            f.MoveAge = validMove ? s.moveAge : 0;
            f.MoveChargeTicks = CourtActive ? 0 : s.moveChargeTicks;
            f.MoveHitsLanded = validMove ? s.moveHitsLanded : 0;
            f.StunTicks = s.stunTicks;
            f.KnockdownTicks = s.knockdownTicks;
            f.DizzyTicks = s.dizzyTicks;
            f.InvulnTicks = s.invulnTicks;
            f.ParryWindowTicks = s.parryWindowTicks;
            f.ParryCooldownTicks = s.parryCooldownTicks;
            f.GuardLockoutTicks = s.guardLockoutTicks;
            f.IsGuarding = s.isGuarding;
            f.IsCrouching = s.isCrouching;
            f.IsMonkeyPerched = !CourtActive && s.isMonkeyPerched;
            f.MoveConnected = validMove && s.moveConnected;
            f.IsManualGuarding = s.manualGuard;
            f.RiposteWindowTicks = s.replyWindow;
            f.CatchTicks = s.catchTicks;
            f.CatchCooldown = s.catchCooldown;
            f.StrongCatch = s.strongCatch;
            f.CourtReply = validMove && s.courtReply;
            f.ReplyLanded = validMove && s.replyLanded;
            f.CourtBladeRecoil = CourtActive && s.courtBladeRecoil && s.stunTicks > 0;
            f.ActivePerilous = validMove ? s.activePerilous : PerilousKind.None;
            f.IsCombatArtActive = validMove && s.isCombatArtActive;
            f.IsDeathblowActive = validMove && s.isDeathblowActive;
            f.ChainPressureRemaining = validMove ? s.chainPressureRemaining : 0;
        }

        public SF4SimSnapshot CaptureDeterministicSnapshot()
        {
            return new SF4SimSnapshot
            {
                frame = simTickCount,
                tempoP1 = tempo[0], tempoP2 = tempo[1],
                planP1 = courtPlan[0], planP2 = courtPlan[1],
                deflections = courtDeflects, blocks = courtBlocks, breaks = courtBreaks,
                crossings = courtCrossings, precise = courtPrecise, replyHits = courtReplyHits,
                deflectStreakP1 = deflectStreak[0], deflectStreakP2 = deflectStreak[1], p2PerilousSeq = p2PerilousSeq,
                armedP1 = neutralDeflectArmed[0], armedP2 = neutralDeflectArmed[1],
                roundNumber = roundNumber,
                roundTimerTicks = roundTimerTicks,
                hitStopTicks = hitStopTicks,
                rngState = combatRngState,
                p1Wins = wins[0],
                p2Wins = wins[1],
                p1 = CaptureFighterSnap(fighters != null && fighters.Length > 0 ? fighters[0] : null),
                p2 = CaptureFighterSnap(fighters != null && fighters.Length > 1 ? fighters[1] : null)
            };
        }

        public void RestoreDeterministicSnapshot(in SF4SimSnapshot snapshot)
        {
            simTickCount = snapshot.frame;
            courtDeflects = snapshot.deflections; courtBlocks = snapshot.blocks;
            courtBreaks = snapshot.breaks; courtCrossings = snapshot.crossings;
            courtPrecise = snapshot.precise; courtReplyHits = snapshot.replyHits;
            deflectStreak[0] = snapshot.deflectStreakP1;
            deflectStreak[1] = snapshot.deflectStreakP2;
            p2PerilousSeq = snapshot.p2PerilousSeq;
            courtPlan[0] = snapshot.planP1; courtPlan[1] = snapshot.planP2;
            tempo[0] = snapshot.tempoP1; tempo[1] = snapshot.tempoP2;
            neutralDeflectArmed[0] = snapshot.armedP1; neutralDeflectArmed[1] = snapshot.armedP2;
            roundNumber = snapshot.roundNumber;
            roundTimerTicks = snapshot.roundTimerTicks;
            hitStopTicks = snapshot.hitStopTicks;
            combatRngState = snapshot.rngState;
            wins[0] = snapshot.p1Wins;
            wins[1] = snapshot.p2Wins;
            if (fighters != null && fighters.Length >= 2)
            {
                RestoreFighterSnap(fighters[0], in snapshot.p1);
                RestoreFighterSnap(fighters[1], in snapshot.p2);
            }
            hudDirty = true;
        }
    }
}
