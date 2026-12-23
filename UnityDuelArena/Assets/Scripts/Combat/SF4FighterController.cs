using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Controls a 3D rigged fighter loaded via glTFast:
    /// - Load-time 30Hz 3D strike-peak & follow-through analyzer locking every attack clip's physical blade/foot
    ///   impact apex onto active hitbox onset at authentic 0.86x..1.28x Shadow Fight 4 speed (NEVER 2x chopped!).
    /// - Exact bind-pose boot sole markers + per-frame LateUpdate floor-penetration & ground-clamp guard
    ///   (ZERO underground sinking on jumps, launches, knockdowns, rolls, throws, or Beast transform!).
    /// - Mounted Warhorse saddle straddle pose (`SetIntroPose` with `riderWeight`) for Xu Xiao's Round-1 entrance.
    /// - Pelvis root-motion sanitization + scapular glitch clamp + manual crouch spine tuck + hyper-armor glow
    ///   + zero-hitch Shadow Beast alternate form swap + secondary cloth physics (`SF4SpringBone`).
    /// </summary>
    public sealed class SF4FighterController : MonoBehaviour
    {
        public HeroId Hero { get; private set; }
        public int SideIndex { get; private set; }
        public int Health { get; set; } = 8100;
        public int BaseMaxHealth { get; private set; } = 8100;
        public int MaxHealth { get; private set; } = 8100;
        public void SetMaxHealthForMatch(int maxHp)
        {
            MaxHealth = Mathf.Clamp(maxHp, 1000, 40000);
            Health = MaxHealth;
        }
        public int GuardMeter { get; set; } = 1000;
        public int Energy { get; set; } = 0;
        public float Facing { get; set; } = 1f;
        public Vector3 Velocity { get; set; }

        private MoveId currentMove = MoveId.None;
        public MoveId CurrentMove
        {
            get => currentMove;
            set
            {
                if (value != MoveId.Heavy) HeavyMetGuard = false;
                currentMove = value;
                if (value != MoveId.Phase2Ultimate) ShunGokuLocked = false;
            }
        }
        public int MoveAge { get; set; }
        public int MoveHitsLanded { get; set; }
        public bool MoveConnected { get; set; }
        /// <summary>True once Wu Yong's 瞬狱杀 dash has caught the opponent (drives the per-beat slash swings).</summary>
        public bool ShunGokuLocked { get; set; }
        public int MoveChargeTicks { get; set; }
        public int StunTicks { get; set; }
        public int StunInitialTicks { get; set; }
        public int KnockdownTicks { get; set; }
        public int KnockdownInitialTicks { get; set; }
        public int InvulnTicks { get; set; }
        public int ThrowInvulnTicks { get; set; }
        public int DarkIncarnationReviveTicks { get; set; }
        public bool IsGuarding { get; set; }
        public bool IsManualGuarding { get; set; }
        public bool IsCrouching { get; set; }
        public int CatchTicks { get; set; }
        internal bool UseCourtGuard { get; set; }
        internal bool CourtReply, ReplyLanded, StrongCatch;
#if UNITY_EDITOR
        public bool CourtReplyForTest => CourtReply;
        public bool ReplyLandedForTest => ReplyLanded;
        public bool SteelRecoilForTest => CourtBladeRecoil;
        public string LocomotionForTest => desiredLocomotionClip;
#endif
        // Presentation only. Two blades met without a body hit.
        internal bool CourtBladeRecoil;
        internal bool HeavyMetGuard;
        internal void ShowTurnedHeavy(int contactAge, bool broken)
        {
            CourtBladeRecoil = !broken;
            wuDisplay?.BeginHeavyRebound(contactAge);
        }
        private int courtSwingLine;
        public int CatchCooldown { get; set; }
        public void SampleCrossing(out Vector3 from, out Vector3 to)
        {
            // Liu catches on the armoured forearm. Do not extend an invisible sword.
            if (Hero == HeroId.LiuQuanwei && forearmRightBone != null && weaponBaseBone != null)
            {
                from = forearmRightBone.position;
                to = weaponBaseBone.position;
                return;
            }
            SampleDisplayBlade(out from, out to);
        }
        public bool IsMonkeyPerched { get; set; }
        public int MonkeyPerchTicks { get; set; }
        public int MonkeyPerchRiseTicks { get; set; }
        public int MonkeyAuraTicks { get; set; }
        public int IaidoChargeTicks { get; set; }
        public int ParryWindowTicks { get; set; }
        public int ParryCooldownTicks { get; set; }
        public int GuardLockoutTicks { get; set; }
        public int RangedCooldownTicks { get; set; }
        public int JuggleHitsTaken { get; set; }
        public bool WallSplatUsed { get; set; }
        public bool MoveStartedAirborne { get; set; }
        public bool QueuedNextCombo { get; set; }
        public bool LastHitWasHigh { get; set; }
        public bool LastHitWasLow { get; set; }
        public bool HasUsedDarkIncarnation { get; set; }
        public bool HasUsedShogunRevive { get; set; }
        public int ShadowEmpowerTicks { get; set; }
        public bool IsBeastForm { get; private set; }

        // ── Plan C core-mindgame & hero-loop state (reset every round via ResetPlanCState) ──
        public int RiposteWindowTicks { get; set; }      // post-perfect-parry 一闪反击 window
        public bool RiposteArmed { get; set; }           // current move is a riposte -> forced crit + stark frame
        public bool ShadowBurstUsed { get; set; }        // 影爆解围 once per round
        public bool GuaranteedCritReady { get; set; }    // 极限闪避 reward: next final hit is a crit
        public int BlockSlideTicks { get; set; }         // guard push-slide spark/dust window
        public int DizzyTicks { get; set; }              // guard-break 气绝 head wobble
        public int TechInputTicks { get; set; }          // 受身 input buffer while airborne in hitstun
        public int IaidoTier { get; set; }               // Wu Yong 3-tier Iaido (0..3) captured at release
        public bool IaidoPerfectRelease { get; set; }    // released inside the gold 5f window
        public int OniMarkStacks { get; set; }           // Wu Yong 鬼印 stacks on the VICTIM (0..3)
        public int WarSpiritStacks { get; set; }         // Xu Xiao 圣焰战意 (0..3)
        public int ChainFollowupTicks { get; set; }      // Xu Xiao post-chain 3-way follow-up window
        public int MonkeyComboHits { get; set; }         // Sun Deng consecutive hits for 猴影补刀
        public int SoulRendStacks { get; set; }          // Liu 噬魂 stacks (0..3)
        public int SwitchCancelCooldown { get; set; }    // Liu human->beast switch-cancel lockout
        public int ClashMashCount { get; set; }          // 拼刀拉锯 presses during standoff
        public int PerfectDodgeCooldown { get; set; }
        public int RecoilZone => recoilZone;
        public float StaffStretch { get => staffStretch; set => staffStretch = Mathf.Clamp(value, 1f, 2.4f); }
        public float ImpactContactIntensity => impactContactW;
        public Vector3 CurrentJitterOffset { get; private set; }
        public Vector3 LookTarget { get; set; }
        public bool HasLookTarget { get; set; }
        public float BattleDamage01 => MaxHealth > 0 ? Mathf.Clamp01(1f - Health / (float)MaxHealth) : 0f;

        public void ResetPlanCState()
        {
            RiposteWindowTicks = 0;
            RiposteArmed = false;
            ShadowBurstUsed = false;
            GuaranteedCritReady = false;
            BlockSlideTicks = 0;
            DizzyTicks = 0;
            TechInputTicks = 0;
            IaidoTier = 0;
            IaidoPerfectRelease = false;
            OniMarkStacks = 0;
            WarSpiritStacks = 0;
            ChainFollowupTicks = 0;
            MonkeyComboHits = 0;
            SoulRendStacks = 0;
            SwitchCancelCooldown = 0;
            ClashMashCount = 0;
            PerfectDodgeCooldown = 0;
            hitJitterAmp = 0f;
            hitJitterTime = 0f;
            CurrentJitterOffset = Vector3.zero;
            impactContactW = 0f;
            staffStretch = 1f;
            smoothedLocalVelX = 0f;
            bodyLeanDeg = 0f;
            courtWard = 0f;
            weaponSettleAngle = 0f;
            weaponSettleVel = 0f;
            lastWeaponImpulseMoveAge = -1;
        }

        // Human Liu Quanwei must awaken Shadow Beast before casting his Phase-2 Beast Ultimate!
        public bool IsPhase2UltimateReady => Energy >= 100 && (Hero != HeroId.LiuQuanwei || IsBeastForm);
        public bool IsHyperArmored
        {
            get
            {
                if (UseCourtGuard || CurrentMove == MoveId.None) return false;
                var d = SF4HeroCatalog.FrameData(Hero, CurrentMove, IsBeastForm, MoveChargeTicks);
                return d.armorStart >= 0 && MoveAge >= d.armorStart && MoveAge <= d.armorEnd;
            }
        }

        [Serializable]
        public sealed class WeaponSocketConfig
        {
            public string boneName = "weapon_socket_r";
            public float[] position;
            public float[] eulerDeg;
            public float scale = 1.0f;
        }

        [Serializable]
        public sealed class HeroRigMetadata
        {
            public float heightMeters = 1.84f;
            public bool embeddedWeapons = true;
            public string alternateFormFile = "";
            public float facingYawOffsetDeg = 0f;
            public string bladeBone = "";
            public WuDisplayClips wuView;
            public float[] bladeBaseOffset;
            public float[] bladeTipOffset;
            public WeaponSocketConfig rightWeapon;
            public WeaponSocketConfig leftWeapon;
        }

        private sealed class ClipTimingMeta
        {
            public float duration;
            public float strikePeakSec;
            public float followThroughEndSec;
            public bool hasPeak;
        }

        /// <summary>Pre-cached per-form rig sockets, unique materials & SpringBone joints (0-GC Beast transform + SRP Batcher!).</summary>
        private sealed class FormRigCache
        {
            public readonly List<Renderer> renderers = new();
            public readonly List<Material> uniqueMaterials = new();
            public readonly List<Material> weaponMaterials = new();
            public readonly List<Material> beastVeinMaterials = new();
            public SkinnedMeshRenderer primarySkinnedMesh;
            public List<SF4SpringBone.ClothJoint> springJoints;
            public Transform[] poseBlendBones;
            public Quaternion[] poseSnapRots;
            public Quaternion[] poseCleanAnimRots;
            public Quaternion[] posePrevCleanRots;
            public Vector3[] poseVelAxes;
            public float[] poseVelDegPerSec;
            public Transform pelvisBone;
            public Vector3 pelvisRestLocalPos;
            public Transform scapularLeftBone;
            public Transform scapularRightBone;
            public Vector3 scapularLeftRestPos;
            public Vector3 scapularRightRestPos;
            public Transform bicepsTwistRightBone;
            public Quaternion bicepsTwistRightRestRot;
            public Transform spineBone;
            public Transform chestBone;
            public Transform neckBone;
            public Transform headBone;
            public Vector3 headLocalUpAxis = Vector3.up;
            public bool hasHeadLocalUpAxis;
            public Transform clavicleLeftBone;
            public Transform clavicleRightBone;
            public Transform upperArmLeftBone;
            public Transform forearmLeftBone;
            public Transform handLeftBone;
            public Transform upperArmRightBone;
            public Transform forearmRightBone;
            public Transform thighLeftBone;
            public Transform kneeLeftBone;
            public Transform thighRightBone;
            public Transform kneeRightBone;
            public Transform weaponBaseBone;
            public Transform weaponBaseMarker;
            public Transform weaponTipMarker;
            public Transform leftWeaponBaseBone;
            public Transform leftWeaponBaseMarker;
            public Transform leftWeaponTipMarker;
            public Transform footRightBone;
            public Transform footLeftBone;
            public Transform soleLeftMarker;
            public Transform soleRightMarker;
        }

        private GameObject baseModelGo;
        private Animation baseLegacyAnim;
        private readonly Dictionary<string, string> baseClipLookup = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, ClipTimingMeta> baseClipTiming = new(StringComparer.OrdinalIgnoreCase);
        private float baseGroundModelY;
        private FormRigCache baseRigCache;

        private GameObject beastModelGo;
        private Animation beastLegacyAnim;
        private readonly Dictionary<string, string> beastClipLookup = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, ClipTimingMeta> beastClipTiming = new(StringComparer.OrdinalIgnoreCase);
        private float beastGroundModelY;
        private Vector3 beastSavedLocalScale = Vector3.one;
        private FormRigCache beastRigCache;

        private Transform modelRoot;
        private Transform pelvisBone;
        private Vector3 pelvisRestLocalPos;
        private Transform scapularLeftBone;
        private Transform scapularRightBone;
        private Vector3 scapularLeftRestPos;
        private Vector3 scapularRightRestPos;
        private Transform bicepsTwistRightBone;
        private Quaternion bicepsTwistRightRestRot;
        private Transform spineBone;
        private Transform chestBone;
        private Transform neckBone;
        private Transform headBone;
        private Transform clavicleLeftBone;
        private Transform clavicleRightBone;
        private Transform upperArmLeftBone;
        private Transform forearmLeftBone;
        private Transform handLeftBone;
        private Transform upperArmRightBone;
        private Transform forearmRightBone;
        private Transform thighLeftBone;
        private Transform kneeLeftBone;
        private Transform thighRightBone;
        private Transform kneeRightBone;
        private Transform weaponBaseBone;
        private Transform weaponBaseMarker;
        private Transform weaponTipMarker;
        private Transform leftWeaponBaseBone;
        private Transform leftWeaponBaseMarker;
        private Transform leftWeaponTipMarker;
        private Transform footRightBone;
        private Transform footLeftBone;
        private Transform soleLeftMarker;
        private Transform soleRightMarker;
        private Transform contactShadowDisc;
        private Transform contactShadowLeftFoot;
        private Transform contactShadowRightFoot;
        private SF4BladeRibbonTrail bladeTrail;
        private SF4BladeRibbonTrail leftBladeTrail;
        private GameObject telegraphGlintGo;
        private Camera cachedTelegraphCam;
        private Material telegraphGlintMat;
        private SF4SpringBone springBone;
        private SF4HeadgearRig headgearRig;
        private SF4HumanoidMocapDriver humanoidDriver;
        private HeroRigMetadata savedRigMeta;
        private WuDisplayPose wuDisplay;

        [Serializable]
        public sealed class WuDisplayClips
        {
            public WuClip light1, light2, heavy, skill2, finisher;
            public WuClip weapon_forward, weapon_up, weapon_down, weapon_back;
            public WuClip shogun_despotism, shogun_fierce;
        }

        [Serializable]
        public sealed class WuClip
        {
            public float contact;
        }

        // The visible arms and the body are baked on one timeline. A second
        // sampler for the arms fights the animated clavicles, especially on turns.
        private sealed class WuDisplayPose
        {
            readonly WuDisplayClips clips;
            public readonly Transform blade;
            readonly Transform arm, hand, sleeve, fore, cuff;
            public Transform SwordArm => arm;
            public Transform SwordForearm => fore;
            readonly Transform freeArm, freeFore, freeHand;
            readonly Vector3 freeSocket, swordSocket;
            float restWeight;
            float retraction, freeFold, stepFold, openHandTurn, stepExit, breakExit;
            bool usedStepCut, carryBladeHome, plainStep;
            float lineWeight;
            Quaternion freeSource, freeResult;
            bool folded;
            Quaternion previous, previousHand, previousFore;
            bool tracking;

            public WuDisplayPose(Transform root, WuDisplayClips source)
            {
                clips = source;
                foreach (var node in root.GetComponentsInChildren<Transform>(true))
                {
                    if (node.name == "WuView_weapon_r") blade = node;
                    if (node.name == "WuView_arm_r")
                    {
                        arm = node;
                        swordSocket = node.localPosition;
                    }
                    if (node.name == "WuView_arm_l")
                    {
                        freeArm = node;
                        freeSocket = node.localPosition;
                    }
                    if (node.name == "WuView_forearm_l") freeFore = node;
                    if (node.name == "WuView_hand_l") freeHand = node;
                    if (node.name == "WuView_forearm_r") fore = node;
                    if (node.name == "WuView_forearm_twist_r") cuff = node;
                    if (node.name == "WuView_hand_r") hand = node;
                    if (node.name == "WuView_biceps_twist_r") sleeve = node;
                }
            }

            static float Twist(Quaternion q) =>
                Mathf.DeltaAngle(0f, 2f * Mathf.Atan2(q.y,q.w) * Mathf.Rad2Deg);

            // Use the existing shoulder and socket. Do not let a source clip's
            // retreat into its old back carry override a live low or high guard.
            Quaternion priorWorld;
            bool frontActive, leavingCarry;
            float priorFacing;
            float brace;
            float finisherReturn, recoilReturn;
            int turnedHeavy = -1;
            public void BeginHeavyRebound(int contactAge) => turnedHeavy = contactAge;
            public bool BreakingHeavy(SF4FighterController f) =>
                turnedHeavy >= 0 && !f.CourtBladeRecoil && f.DizzyTicks > 0 &&
                f.StunTicks > 0 && f.StunInitialTicks == SF4CourtTempo.BreakTicks &&
                f.CurrentMove == MoveId.None && !f.IsGuarding && !f.IsGrappleVictim &&
                f.KnockdownTicks == 0 && !f.IsDefeatedNow && f.UseCourtGuard;
            public bool LeavingCrossing => recoilReturn > 0f;
            public const float RecoilLift = 6f / 60f;
            MoveId startingCut, lastFormMove;
            bool turningFromCross, stepToCross, riseFromReady;
            float cutDrop;
            bool linkedLift, socketGuided, lowPass, lateLift, temporaryFreeShift;
            int joinAge;
            Quaternion displayedLiftWrist;
            bool hasLiftWrist;
            bool lowSweep;
            float sweepTick;
            SF4WuSwordForm.Pose cutOrigin, releaseOrigin;
            public const float ReleaseDuration = 9f / 60f;
            float releaseSeconds;
            bool rearLanding;

            // Commit from the simulation tick. A 30 Hz draw may skip the first
            // recovery key entirely. Only the linked, grounded lift uses it.
            public void NoteCrossRecovery(bool buffered)
            {
                lowPass = stepToCross && buffered;
            }
#if UNITY_EDITOR
            public int LinkedPath => lowPass ? 1 : lateLift ? 2 : 0;
#endif

            // Capture the solved joints, including any local roll limits, in
            // the same facing space used by the authored poses.
            SF4WuSwordForm.Pose LastGrip()
            {
                Quaternion upper = priorFacing < 0f
                    ? Quaternion.AngleAxis(180f, Vector3.up) * priorWorld : priorWorld;
                return new SF4WuSwordForm.Pose(0, upper, previousFore, previousHand);
            }

            // These tracks end on a grip different
            // from ready. Bring that grip home with the torso, never during
            // a live strike, a guard, a clash or a hit response.
            SF4WuSwordForm.Pose ReleaseGrip(SF4FighterController f, SF4WuSwordForm.Pose target,
                                            bool defending, float dt)
            {
                if (f.CurrentMove != MoveId.None || !tracking || !frontActive || defending ||
                    f.StunTicks > 0 || f.DizzyTicks > 0 || f.desiredLocomotionClip != "idle")
                {
                    releaseSeconds = 0f;
                    return target;
                }
                const float duration = ReleaseDuration;
                if (carryBladeHome || lastFormMove == MoveId.KickForward || lastFormMove == MoveId.Kick ||
                    lastFormMove == MoveId.KickBack ||
                    lastFormMove == MoveId.KickUp || lastFormMove == MoveId.WeaponForward ||
                    lastFormMove == MoveId.WeaponBack || lastFormMove == MoveId.WeaponDown)
                {
                    rearLanding = lastFormMove == MoveId.KickBack;
                    releaseOrigin = LastGrip();
                    releaseSeconds = duration;
                }
                if (releaseSeconds <= 0f) return target;
                if (!f.hitStopFrozenNow)
                    releaseSeconds = Mathf.Max(0f, releaseSeconds - Mathf.Max(0f, dt));
                float u = Mathf.SmoothStep(0f, 1f, 1f - releaseSeconds / duration);
                // The rear kick lands with the chest still turning. Spread the
                // return over the same nine samples, with less peak angular speed.
                if (rearLanding) u = Mathf.Lerp(u,1f-releaseSeconds/duration,.36f);
                return releaseOrigin.Blend(target, u);
            }

            // Take one snapshot per input, including buffered second/third
            // cuts. Store it in the facing-independent space used by Sample.
            // Return the torso blend duration, never the strike timing.
            public float BeginCut(MoveId move, float fallback)
            {
                lowSweep = tracking && frontActive && move == MoveId.KickDown &&
                    lastFormMove == MoveId.None && brace <= 0f;
                sweepTick = -1f;
                bracedFinish = move == MoveId.Finisher && lastFormMove == MoveId.None && brace > 0f;
                bracedLow = move == MoveId.WeaponDown && lastFormMove == MoveId.None && brace > 0f;
                linkedLift = move == MoveId.Finisher && stepToCross && lastFormMove == MoveId.Cross;
                hasLiftWrist = false;
                lateLift = linkedLift && !lowPass && carryBladeHome;
                lowPass = lowPass && linkedLift;
                startingCut = MoveId.None;
                turningFromCross = stepToCross = riseFromReady = false;
                if (!tracking || !frontActive) return fallback;
                int bodyTicks;
                switch (move)
                {
                    case MoveId.Jab:      joinAge = 2; bodyTicks = 8; break;
                    case MoveId.Cross:
                        stepToCross = lastFormMove == MoveId.Jab && usedStepCut;
                        joinAge = stepToCross ? 16 : 6;
                        bodyTicks = 9;
                        break;
                    // Grounded entries. The old 3-4 tick torso fade took
                    // almost the whole shoulder turn in two samples. Lead
                    // from the last grip, then let the original clip finish
                    // the lift well before the first possible live frame.
                    // Carry the trunk into the planted leg over twelve steps.
                    // Let the hilt rise with it, with ten steps to spare before
                    // the active frame. Accelerated ripostes retain their fade.
                    case MoveId.Heavy:         joinAge = 6; bodyTicks = 12; break;
                    // Give the shoulder time to travel with the chest. The
                    // arm rejoins the lift early, before the body settles.
                    case MoveId.WeaponForward: joinAge = 2; bodyTicks = 9; break;
                    case MoveId.WeaponDown:    joinAge = 3; bodyTicks = 9; break;
                    // The rear pivot already has a complete opening track.
                    // Blend only the body, leaving the first grip key intact.
                    case MoveId.WeaponBack: return 6f / 60f;
                    // A catch leaves the sword upright. Carry that actual
                    // grip through the dip instead of snapping to the low
                    // entry used by an ordinary rising cut. The engine sets
                    // CourtReply after StartMove, so read the prior brace.
                    case MoveId.WeaponUp:
                        if (lastFormMove != MoveId.None) return fallback;
                        // Keep the immediate reply from a high catch on its own
                        // eight-step track. The low grip has room for a full dip.
                        riseFromReady = brace <= 0f;
                        joinAge = riseFromReady ? SF4WuSwordForm.RiseTicks : 8;
                        bodyTicks = 9;
                        break;
                    // The rear pivot and low sweep pass through their own
                    // intermediate grips before rejoining the contact pose.
                    case MoveId.Kick:
                        // A short recoil can end with the rib cage still
                        // turning. Keep that grip through the pivot and finish
                        // the chest turn before the foot becomes active.
                        if (!LeavingCrossing) return fallback;
                        joinAge = 7;
                        bodyTicks = 8;
                        break;
                    case MoveId.KickForward:   joinAge = 4; bodyTicks = 6; break;
                    case MoveId.KickDown:      joinAge = 3; bodyTicks = 8; break;
                    case MoveId.KickBack:      joinAge = 3; bodyTicks = 9; break;
                    case MoveId.Finisher:
                        turningFromCross = lastFormMove == MoveId.Cross;
                        joinAge = turningFromCross ? SF4WuSwordForm.TurnTicks : 5;
                        bodyTicks = 9;
                        break;
                    default: return fallback;
                }
                // From an unbraced idle the fitted entries already start
                // at the carried grip. A straight blend skips the clearance
                // keys around the front knee on the way into the sweep.
                if (lastFormMove == MoveId.None && brace <= 0f &&
                    (move == MoveId.Heavy || move == MoveId.WeaponForward || move == MoveId.WeaponDown ||
                     move == MoveId.KickForward || move == MoveId.KickDown || move == MoveId.KickBack))
                    return bodyTicks / 60f;
                cutOrigin = LastGrip();
                startingCut = move;
                return bodyTicks / 60f;
            }

            SF4WuSwordForm.Pose SwordPose(MoveId move, int age, float follow, bool stepCut)
            {
                // Keep the posture cut on its own track through the low settle.
                if (bracedFinish && move == MoveId.Finisher)
                    return SF4WuSwordForm.BreakFromGuard(age);
                if (startingCut != MoveId.None && startingCut == move && age < joinAge)
                {
                    if (riseFromReady) return SF4WuSwordForm.RiseFromReady(age);
                    if (turningFromCross) return SF4WuSwordForm.TurnFromCross(cutOrigin, age, lateLift);
                    if (stepToCross && move == MoveId.Cross) return SF4WuSwordForm.LinkStepCut(cutOrigin, age);
                    if (move == MoveId.Kick)
                    {
                        // Follow each key in order. The later upper-arm
                        // keys pass 180 degrees from ready, so interpolating
                        // straight to one of them can wind the wrong way.
                        if (age >= 4) return SF4WuSwordForm.RecoilPivot(age);
                        var pivot = SF4WuSwordForm.Sample(move, age, 0f, 0f, 0f);
                        return cutOrigin.Blend(pivot, (age + 1f) / 5f);
                    }
                    if (move == MoveId.KickDown || move == MoveId.KickBack)
                        return SF4WuSwordForm.PivotGrip(move, cutOrigin, age, joinAge);
                    // Ages 0 through joinAge lead directly into the authored
                    // upswing. The contact, edge alignment and exit stay intact.
                    var lift = SF4WuSwordForm.Sample(move, joinAge, 0f, 0f, 0f, stepCut);
                    float t = (age + 1f) / (joinAge + 1f);
                    float eased = Mathf.SmoothStep(0f, 1f, t);
                    // Preserve momentum from the deflection. Rejoin the
                    // rising arc seven ticks before its live contact.
                    return cutOrigin.Blend(lift, move == MoveId.WeaponUp ? .5f * (t + eased) : eased);
                }
                startingCut = MoveId.None;
                turningFromCross = riseFromReady = false;
                return SF4WuSwordForm.Sample(move, age, brace, restWeight, follow, stepCut);
            }

            bool PlantedSecond(SF4FighterController f) =>
                stepToCross && f.CurrentMove == MoveId.Cross && !f.MoveStartedAirborne &&
                f.StunTicks == 0 && f.KnockdownTicks == 0 && !f.IsDefeatedNow && !f.IsGrappleVictim;

            // Bound both ends to the simulation clock, including hit stop.
            static float CutPulse(int age, int start, int rise, int release, int end)
            {
                float t = Mathf.InverseLerp(start, rise, age) - Mathf.InverseLerp(release, end, age);
                return .5f - .5f * Mathf.Cos(Mathf.PI * t);
            }

            static bool AdvancingCut(SF4FighterController f) =>
                f.CurrentMove == MoveId.WeaponForward && PlainGroundCut(f) &&
                !f.IsGrappleVictim && f.KnockdownTicks == 0 && !f.IsDefeatedNow;

            // Consume the existing contact impulse. It is frozen with the
            // blades and decays once after release, even on high-refresh draws.
            static float GuardLoad(SF4FighterController f)
            {
                if (f.CurrentMove != MoveId.None || f.IsDefeatedNow || f.IsGrappleVictim ||
                    f.KnockdownTicks > 0 || f.DizzyTicks > 0) return 0f;
                bool turned = f.RiposteWindowTicks > 0;
                if (!turned && !f.IsGuarding) return 0f;
                return Mathf.SmoothStep(0f, turned ? .54f : 1f, f.ImpactContactIntensity * 2f);
            }

            public void WindChest(SF4FighterController f)
            {
                float load = GuardLoad(f);
                if (load > 0f)
                {
                    ApplyWorldDeltaRotation(f.chestBone, 3.2f * f.Facing * load, Vector3.forward);
                    return;
                }
                if (bracedFinish && f.CurrentMove == MoveId.Finisher && !f.MoveStartedAirborne &&
                    f.StunTicks == 0 && f.KnockdownTicks == 0 && !f.IsGrappleVictim && !f.IsDefeatedNow)
                {
                    // Unwind the lateral bend on the planted legs. At contact
                    // the helmet must clear the off shoulder in profile. Split
                    // the turn across the trunk, leaving the head and grip local.
                    float lift = CutPulse(f.MoveAge, 7, 17, 26, 40);
                    Vector3 unwind = new Vector3(-31f * f.Facing, 22f, -4f * f.Facing);
                    float degrees = unwind.magnitude * lift;
                    ApplyWorldDeltaRotation(f.spineBone, .42f * degrees, unwind);
                    ApplyWorldDeltaRotation(f.chestBone, .58f * degrees, unwind);
                    return;
                }
                bool advancing = AdvancingCut(f);
                if (advancing || PlantedSecond(f))
                {
                    // Recover from the lunge ahead of the hilt, then transfer
                    // weight back onto the bent leg through the downswing.
                    float lift = f.Facing * (advancing ? 15f * CutPulse(f.MoveAge, 2, 7, 7, 17)
                                                      : 21f * CutPulse(f.MoveAge, 2, 6, 6, 15));
                    ApplyWorldDeltaRotation(f.spineBone, .62f * lift, Vector3.forward);
                    ApplyWorldDeltaRotation(f.chestBone, .38f * lift, Vector3.forward);
                    return;
                }
                // The planted knee fixes the lower body. Let the rib cage lead
                // the arm around it, unwinding completely by the first hit.
                // Facing is a half turn around Y, so this signed yaw is shared.
                if (!turningFromCross || f.CurrentMove != MoveId.Finisher ||
                    f.MoveAge <= 6 || f.MoveAge >= 16 || f.StunTicks > 0 ||
                    f.KnockdownTicks > 0 || f.IsGrappleVictim || f.IsDefeatedNow) return;
                float u = (f.MoveAge - 6f) / 10f;
                float wind = -12f * (1f - Mathf.Cos(2f * Mathf.PI * u));
                ApplyWorldDeltaRotation(f.chestBone, wind, Vector3.up);
            }

            public bool LeavingFinisher => finisherReturn > 0f;
            // The parry rise can cancel twenty-seven steps earlier than an
            // ordinary attack. Its last active frame is already a high grip.
            public bool LeavingRise { get; private set; }
            public float RiseFacing => LeavingRise ? priorFacing : 0f;
            // Both grounded cuts can leave forward reach on the pelvis.
            // Only the unqueued Cross sets carryBladeHome in GuideLinkedShoulder.
            public bool LeavingSecondCut => carryBladeHome && stepToCross && lastFormMove == MoveId.Cross;
            public float StepExitFacing =>
                ((usedStepCut && carryBladeHome) || LeavingSecondCut) ? priorFacing : 0f;
            // Wu's display arm shares clavicle_r with the combat rig. Swing
            // only its socket on the bind radius. The idle clip lifts the
            // outer end much higher than the brace, so follow the actual
            // clavicle slope through turns instead of offsetting world Y.
            void SettleShoulder(SF4FighterController f, float dt, bool defending)
            {
                bool atRest = f.CurrentMove == MoveId.None && (defending ||
                    (f.desiredLocomotionClip == "idle" && f.StunTicks == 0 && !f.IsCrouching));
                float target = atRest ? 1f : 0f;
                if (!tracking) restWeight = target;
                else if (!f.hitStopFrozenNow)
                    restWeight = Mathf.MoveTowards(restWeight, target, Mathf.Max(0f, dt) *
                        (f.CurrentMove == MoveId.None ? 10f : 20f));
                // Lower the socket on its original arc while drawing the hand
                // under the guard. On interruption release it over three ticks.
                if (turningFromCross && f.CurrentMove == MoveId.Finisher)
                {
                    float fold = Mathf.Clamp01((f.MoveAge + 1f) / 4.5f);
                    float rise = Mathf.Clamp01((f.MoveAge - 4f) / 6f);
                    cutDrop = 4.5f * (1f - Mathf.Cos(Mathf.PI * fold)) * (1f + Mathf.Cos(Mathf.PI * rise));
                }
                else if (f.CurrentMove == MoveId.WeaponForward && !f.MoveStartedAirborne &&
                         f.StunTicks == 0 && !f.hitStopFrozenNow)
                {
                    // The clavicle hikes up as the torso straightens. Let the
                    // display shoulder settle before the elbow folds in. Use
                    // recovery age so misses need no hit-stop compensation.
                    var move = SF4HeroCatalog.FrameData(f.Hero, f.CurrentMove, f.IsBeastForm, f.MoveChargeTicks);
                    int elapsed = f.MoveAge - move.startup - move.active;
                    float lower = Mathf.SmoothStep(0f, 1f, elapsed / 7f);
                    float release = Mathf.SmoothStep(0f, 1f, (move.recovery - 1 - elapsed) / 13f);
                    cutDrop = 12f * lower * release;
                }
                else if (!f.hitStopFrozenNow)
                    cutDrop = Mathf.MoveTowards(cutDrop, 0f, Mathf.Max(0f, dt) * 360f);
                if (restWeight <= 0f && cutDrop <= 0f)
                {
                    arm.localPosition = swordSocket;
                    return;
                }
                float slope = (arm.parent.rotation * swordSocket.normalized).y;
                float angle = Mathf.Clamp(11f + 26f * slope, 8f, 26f);
                arm.localPosition = Quaternion.AngleAxis(Mathf.Max(angle * restWeight, cutDrop),
                    Vector3.forward) * swordSocket;
            }

            // Solve in the current rig, not against an idealized fixed arm
            // length. The two segment lengths fix a circle for the elbow. Transport the
            // original bend plane so neither facing can pick the other elbow.
            bool GuideLinkedShoulder(SF4FighterController f, float dt)
            {
                bool second = stepToCross && f.CurrentMove == MoveId.Cross;
                bool third = linkedLift && turningFromCross && f.CurrentMove == MoveId.Finisher;
                if ((!second && !third) || f.MoveStartedAirborne || f.StunTicks > 0) return false;
                if (lowPass && SF4WuSwordForm.TryLowPass(third, f.MoveAge, out var pass, out var offset))
                {
                    // These keys already contain the elbow and palm solution.
                    // Sample instead of banking the wrist a second time.
                    arm.localPosition = Quaternion.AngleAxis(offset.magnitude,
                        new Vector3(offset.x, 0f, offset.y)) * arm.localPosition;
                    arm.rotation = f.Facing < 0f ? Quaternion.AngleAxis(180f, Vector3.up) * pass.arm : pass.arm;
                    fore.localRotation = pass.elbow;
                    // Split a buffered wrist key over high-refresh displays.
                    // Retain the solver's own history for the end of the lift.
                    if (third)
                    {
                        displayedLiftWrist = hasLiftWrist
                            ? Quaternion.RotateTowards(displayedLiftWrist,pass.wrist,
                                f.hitStopFrozenNow ? 0f : 23f*Mathf.Clamp(dt*60f,.25f,1.5f))
                            : pass.wrist;
                        hasLiftWrist = true;
                    }
                    hand.localRotation = third ? displayedLiftWrist : pass.wrist;
                    return true;
                }
                Vector3 key = SF4WuSwordForm.LinkedShoulder(third, f.MoveAge);
                if (second && !lowPass && !f.QueuedNextCombo && f.DizzyTicks == 0 &&
                    SF4WuSwordForm.TrySecondReturn(f.MoveAge, out var recovery))
                {
                    // Retain the existing socket fade at 21–24. The hand path
                    // already includes the elbow solve and palm roll.
                    if (key != Vector3.zero)
                    {
                        Vector3 shift = new Vector3(key.x, 0f, key.y);
                        arm.localPosition = Quaternion.AngleAxis(shift.magnitude, shift) * arm.localPosition;
                    }
                    arm.rotation = f.Facing < 0f ? Quaternion.AngleAxis(180f, Vector3.up) * recovery.arm : recovery.arm;
                    fore.localRotation = recovery.elbow;
                    hand.localRotation = recovery.wrist;
                    // A late third input and the idle release must both start
                    // from the visible grip. The buffered low pass stays separate.
                    previous = arm.localRotation;
                    previousFore = fore.localRotation;
                    previousHand = hand.localRotation;
                    priorWorld = arm.rotation;
                    carryBladeHome = true;
                    return key != Vector3.zero;
                }
                if (key == Vector3.zero) return false;

                Vector3 axis = new Vector3(key.x, 0f, key.y);
                Vector3 socket = Quaternion.AngleAxis(axis.magnitude, axis) * arm.localPosition;
                if (PlantedSecond(f) &&
                    SF4WuSwordForm.TryLongCut(f.MoveAge, !lowPass && !f.QueuedNextCombo, out var stroke))
                {
                    // Keep the original solve history for the release or the
                    // buffered finisher. Never rotate the weapon independently.
                    arm.localPosition = socket;
                    arm.rotation = f.Facing < 0f ? Quaternion.AngleAxis(180f, Vector3.up) * stroke.arm : stroke.arm;
                    fore.localRotation = stroke.elbow;
                    hand.localRotation = stroke.wrist;
                    return true;
                }
                // The second wind-up is keyed relative to this moving socket.
                // Solving for the old wrist here would fold the elbow back in.
                if (second && f.MoveAge < SF4WuSwordForm.CrossContact)
                {
                    arm.localPosition = socket;
                    return true;
                }
                Vector3 shoulder = arm.parent.TransformPoint(socket);
                Vector3 upper = fore.position - arm.position;
                Vector3 lower = hand.position - fore.position;
                Vector2 roll = SF4WuSwordForm.LinkedRoll(third, f.MoveAge);
                // Move the wrist and palm together about the actual displayed
                // segment. The grip stays local to the palm, including on a turn.
                Vector3 wrist = hand.position;
                Quaternion gripWorld = hand.rotation;
                if (roll.x != 0f)
                {
                    f.SampleDisplayBlade(out Vector3 guard, out Vector3 point);
                    Quaternion bank = Quaternion.AngleAxis(roll.x, point - guard);
                    wrist = guard + bank * (wrist - guard);
                    gripWorld = bank * gripWorld;
                }
                Vector3 aim = wrist - shoulder;
                float distance = aim.magnitude;
                Vector3 normal = Vector3.Cross(upper, lower);
                if (distance < .001f || normal.sqrMagnitude < 1e-8f) return false;
                float along = (upper.sqrMagnitude - lower.sqrMagnitude + aim.sqrMagnitude) / (2f * distance);
                float radiusSq = upper.sqrMagnitude - along * along;
                if (radiusSq <= 1e-6f) return false;

                Vector3 direction = aim / distance;
                Vector3 bend = Quaternion.AngleAxis(key.z, direction) *
                    (Quaternion.FromToRotation(upper + lower, aim) * normal.normalized);
                Vector3 nextUpper = direction * along + Vector3.Cross(direction, bend) * Mathf.Sqrt(radiusSq);
                Quaternion swing = Quaternion.LookRotation(bend, nextUpper) *
                    Quaternion.Inverse(Quaternion.LookRotation(normal, upper));
                Quaternion foreWorld = Quaternion.FromToRotation(lower, aim - nextUpper) * fore.rotation;
                foreWorld = Quaternion.AngleAxis(roll.y, nextUpper - aim) * foreWorld;
                arm.localPosition = socket;
                arm.rotation = swing * arm.rotation;
                fore.rotation = foreWorld;
                hand.rotation = gripWorld;
                return true;
            }

            static bool PlainGroundCut(SF4FighterController f) =>
                !f.MoveStartedAirborne && !f.CourtReply && !f.RiposteArmed &&
                f.StunTicks == 0 && f.DizzyTicks == 0;

            static bool PreparingSecondCut(SF4FighterController f) =>
                f.CurrentMove == MoveId.Jab && f.UseStepCut && f.MoveConnected &&
                f.QueuedNextCombo && f.StunTicks == 0 && !f.MoveStartedAirborne;

            void FrontForm(SF4FighterController f, float dt, bool defending)
            {
                // The finisher leaves the trailing shoulder in front. Carry the
                // longer torso turn only into an immediate return to guard.
                finisherReturn = f.CurrentMove == MoveId.Finisher && !f.MoveStartedAirborne ? .10f :
                    f.CurrentMove == MoveId.None && f.StunTicks == 0 ? Mathf.Max(0f,finisherReturn-dt) : 0f;
                // Only the displayed arm needs a little more time after
                // a grounded blade crossing. Do not extend stun or guard
                // lockout. A confirmed block still takes the fast path below.
                // At eight or more stun steps the lead-in to the next kick
                // starts from a settled chest. Its authored turn is shorter.
                if (f.CourtBladeRecoil)
                    recoilReturn = f.StunInitialTicks < 8 ? .10f : 0f;
                else if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || f.DizzyTicks > 0)
                    recoilReturn = 0f;
                else if (!f.hitStopFrozenNow)
                    recoilReturn = Mathf.Max(0f, recoilReturn - dt);
                // Reversing a tap continues from the current grip. An attack takes
                // its own track immediately. Never play a release over a counter.
                if (f.CurrentMove != MoveId.None || !frontActive || !tracking)
                    brace = 0f;
                if (f.CurrentMove == MoveId.None)
                {
                    // A last-instant block can be confirmed before the next draw.
                    // Retain the existing per-joint limits even on that frame.
                    if (defending && (f.RiposteWindowTicks == SF4CourtTempo.ReplyTicks || f.StunTicks > 0))
                        brace = 1f;
                    else
                    {
                        float lift = LeavingCrossing && f.CatchTicks == 0 ? RecoilLift : SF4WuSwordForm.BraceSeconds;
                        brace = Mathf.MoveTowards(brace, defending ? 1f : 0f, Mathf.Max(0f,dt) /
                            (defending ? lift : SF4WuSwordForm.LowerSeconds));
                    }
                }
                if (f.CurrentMove != MoveId.None || defending || f.StunTicks > 0 ||
                    f.desiredLocomotionClip != "idle" || !tracking)
                    stepSettle = 0f;
                else if (lastFormMove == MoveId.DashBack || lastFormMove == MoveId.DashForward)
                {
                    settlingDash = lastFormMove;
                    stepSettle = 6f / 60f;
                }
                else if (!f.hitStopFrozenNow)
                    stepSettle = Mathf.Max(0f,stepSettle-dt);
                if (LeavingRise && f.CurrentMove == MoveId.None && defending && f.StunTicks == 0)
                    brace = Mathf.Max(brace,.76f);
                LeavingRise = f.CourtReply && f.CurrentMove==MoveId.WeaponUp && f.ReplyLanded;
                SettleShoulder(f, dt, defending);
                // Follow the torso's existing poise cycle and the actual
                // contact spring. No autonomous timer or extra impact event.
                float poise = Mathf.Sin(f.statePulseTime * (2.05f * .82f) + .7f);
                float give = Mathf.Min(4f, .65f * f.physicsRig.ActiveWeaponDeflectDeg);
                float follow = restWeight * Mathf.Lerp(1.55f * poise, give, brace);
                usedStepCut = f.CurrentMove == MoveId.Jab && f.UseStepCut;
                var pose = f.CourtReply && f.CurrentMove == MoveId.WeaponUp
                    ? SF4WuSwordForm.HighReply(f.MoveAge)
                    : SwordPose(f.CurrentMove, f.MoveAge, follow, usedStepCut);
                if (f.CurrentMove == MoveId.None && brace > 0f)
                {
                    // Close the elbow against the pauldron. Opposite turns
                    // about one hinge translate the hilt without tipping the
                    // blade back through the face or bending the wrist.
                    float load = GuardLoad(f) * brace;
                    if (load > 0f)
                    {
                        Quaternion flex = Quaternion.AngleAxis(10f * load, new Vector3(.925f, 0f, -.38f));
                        pose = new SF4WuSwordForm.Pose(pose.age, pose.arm * Quaternion.Inverse(flex),
                            flex * pose.elbow, pose.wrist);
                    }
                }
                if (PreparingSecondCut(f))
                    pose = SF4WuSwordForm.LeadStepLink(pose, f.MoveAge);
                else if (AdvancingCut(f))
                    pose = SF4WuSwordForm.AdvancingCut(f.MoveAge, pose);
                else if (f.CurrentMove == MoveId.Heavy && PlainGroundCut(f))
                {
                    pose = SF4WuSwordForm.GroundHeavyExit(f.MoveAge, pose);
                    if (f.HeavyMetGuard && f.MoveConnected)
                        pose = SF4WuSwordForm.CheckedHeavyExit(f.MoveAge, pose);
                }
                // The turn is integrated by render time, just like the torso
                // fade. Two display frames per tick must not advance it twice.
                bool onSweep = lowSweep && f.CurrentMove == MoveId.KickDown &&
                    PlainGroundCut(f) && f.MoveAge < 12;
                if (onSweep)
                {
                    if (!f.hitStopFrozenNow)
                        sweepTick = Mathf.Clamp(sweepTick + dt*60f, f.MoveAge-1f, f.MoveAge+1f);
                    pose = SF4WuSwordForm.SweepEntry(sweepTick);
                }
                // Only the display track anticipates the held line. Reversing
                // goes through neutral. A stop cannot advance the preparation.
                if (!usedStepCut || f.MoveAge < 2 || f.MoveAge >= 10 ||
                    f.StunTicks > 0 || f.CourtReply || f.RiposteArmed)
                    lineWeight = 0f;
                else
                {
                    if (!f.hitStopFrozenNow)
                    {
                        if (lineWeight * f.courtSwingLine < 0f) lineWeight = 0f;
                        else lineWeight = Mathf.MoveTowards(lineWeight, f.courtSwingLine, Mathf.Max(0f, dt) * 36f);
                    }
                    pose = SF4WuSwordForm.ShowLine(pose, f.MoveAge, lineWeight);
                }
                pose = ReleaseGrip(f, pose, defending, dt);
                if (BreakingHeavy(f))
                    pose = SF4WuSwordForm.BrokenHeavy(turnedHeavy, f.StunInitialTicks - f.StunTicks);
                else if (!f.CourtBladeRecoil || f.CurrentMove != MoveId.None || f.StunTicks <= 0 ||
                    defending || f.DizzyTicks > 0)
                    turnedHeavy = -1;
                else if (turnedHeavy >= 0)
                    pose = SF4WuSwordForm.HeavyRebound(turnedHeavy,
                        f.StunInitialTicks - f.StunTicks, pose);
                if (stepSettle > 0f)
                    pose = SF4WuSwordForm.StepEnd(settlingDash, 26f-stepSettle*60f, pose);
                Quaternion world=f.Facing<0f ? Quaternion.AngleAxis(180f,Vector3.up)*pose.arm : pose.arm;
                // Free the pommel from the rising thigh on either side of a
                // throw. Keep following the player's guard input during this
                // small shoulder opening. An attack or hit takes over at once.
                if (throwRecovery > 0f)
                {
                    if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || f.DizzyTicks > 0)
                        throwRecovery = 0f;
                    else
                    {
                        if (!f.hitStopFrozenNow) throwRecovery = Mathf.Max(0f,throwRecovery-dt);
                        float ticks = 60f * throwRecovery;
                        float release = Mathf.SmoothStep(0f,1f,Mathf.Min(ticks,26f-ticks)/7f);
                        Vector3 arc = new Vector3(10f*f.Facing,0f,9f*f.Facing);
                        world = Quaternion.AngleAxis(arc.magnitude * release,arc) * world;
                    }
                }
                float time=Mathf.Clamp(dt*60f,.25f,onSweep ? 2f : 1.5f);
                // Use the last solved shoulder on the first step out of a
                // tumble too. A new round resets tracking independently.
                bool live=(frontActive || leavingCarry) && tracking;
                float shoulderStep=0f;
                if (live)
                {
                    if (f.Facing*priorFacing<0f) priorWorld=Quaternion.AngleAxis(180f,Vector3.up)*priorWorld;
                    // A quick torso turn changes the local basis even for a hand
                    // at rest. Allow the shoulder to follow that turn, without
                    // increasing wrist or elbow speeds.
                    shoulderStep=Quaternion.Angle(arm.parent.rotation*previous,priorWorld);
                    // In the first two ticks the rib cage turns through the
                    // shoulder plane. Follow the fitted upper arm through that
                    // turn without borrowing angular speed from the wrist.
                    float shoulderRate = onSweep && sweepTick <= 2f ? 38f : 24f;
                    world=Quaternion.RotateTowards(priorWorld,world,Mathf.Min(46f*time,shoulderRate*time+.56f*shoulderStep));
                }
                // Limit anatomical roll locally, independent of the direction of play.
                Quaternion q=Quaternion.Inverse(arm.parent.rotation)*world;
                float twist=Twist(q);
                q*=Quaternion.AngleAxis(Mathf.Clamp(twist,-66f,66f)-twist,Vector3.up);
                if (live)
                {
                    float localLimit = Mathf.Min(68f*time,43f*time+.5f*shoulderStep);
                    if (rearLanding && releaseSeconds > 0f && f.CurrentMove == MoveId.None)
                        localLimit = Mathf.Min(localLimit,33f*time);
                    q=Quaternion.RotateTowards(previous,q,localLimit);
                    // Limited-arc interpolation near an overhead pose can
                    // introduce an additional axial turn. Bound the result too.
                    twist=Twist(q);
                    q*=Quaternion.AngleAxis(Mathf.Clamp(twist,-72f,72f)-twist,Vector3.up);
                }
                arm.localRotation=q;
                fore.localRotation=live ? Quaternion.RotateTowards(previousFore,pose.elbow,22f*time) : pose.elbow;
                hand.localRotation=live ? Quaternion.RotateTowards(previousHand,pose.wrist,23f*time) : pose.wrist;
                SettleAfterPivot(f,dt,defending);

                // The next grip and the speed limits use the authored line.
                // Never accumulate the socket solution over a hit stop.
                previous=arm.localRotation; previousFore=fore.localRotation; previousHand=hand.localRotation;
                // The step cut ends extended and the rise ends with a turned
                // palm. Remember that grounded exit before the engine clears
                // the airborne flag. A queued strike still takes its own path.
                carryBladeHome = (usedStepCut || (f.CurrentMove == MoveId.WeaponUp && !f.MoveStartedAirborne))
                    && f.StunTicks == 0 && f.DizzyTicks == 0;
                lastFormMove = f.CurrentMove;
                priorWorld=arm.rotation; priorFacing=f.Facing;
                socketGuided = GuideLinkedShoulder(f,dt);
                GuideReply(f,dt);
                // Clear the loose sleeve on entry without affecting the next grip.
                if (usedStepCut) plainStep = PlainGroundCut(f);
                if (usedStepCut && plainStep && f.MoveAge <= 2)
                    ApplyWorldDeltaRotation(arm, f.MoveAge == 1 ? 7.5f : 3.75f, Vector3.up);
                if (f.CurrentMove == MoveId.Finisher && linkedLift && PlainGroundCut(f))
                {
                    Vector3 arc = SF4WuSwordForm.LinkedClearance(f.MoveAge);
                    arc.x *= f.Facing;
                    arc.z *= f.Facing;
                    if (arc != Vector3.zero) ApplyWorldDeltaRotation(arm,arc.magnitude,arc);
                }
                // The thigh rises as the first post-throw guard comes up.
                // Guide the hilt out on the lift and lead with the elbow on
                // release. Both corrections vanish at either planted pose.
                // As with the linked lift, do not accumulate this socket
                // solution in the next step's angular velocity limit.
                if (throwRecovery > 0f && brace > 0f && brace < 1f)
                {
                    float reach = 4f * brace * (1f - brace);
                    Vector3 guide = defending ? new Vector3(6f*f.Facing,0f,5f*f.Facing)
                                              : new Vector3(0f,7f,0f);
                    arm.rotation = Quaternion.AngleAxis(guide.magnitude*reach,guide)*arm.rotation;
                }
                if (sleeve!=null) sleeve.localRotation=Quaternion.AngleAxis(-.45f*Twist(arm.localRotation),Vector3.up);
                if (cuff!=null) cuff.localRotation=Quaternion.AngleAxis(.5f*(Twist(hand.localRotation)+25f),Vector3.up);
                tracking=frontActive=true;
            }

            // On the second cut the left deltoid folds across the right glove.
            // Retract only the display socket on a constant-radius clavicle arc.
            // Its local axis mirrors with the rig. Leave the shared clavicle and
            // the captured upper arm, elbow and wrist rotations untouched.
            bool GroundedLift(SF4FighterController f) =>
                linkedLift && turningFromCross && f.UseCourtGuard &&
                f.CurrentMove == MoveId.Finisher && !f.MoveStartedAirborne && !f.IsGrappleVictim &&
                f.KnockdownTicks == 0 && !f.IsDefeatedNow && f.StunTicks == 0;

            bool ImmediateLift(SF4FighterController f) => !lowPass && !lateLift && GroundedLift(f);

            void ClearFreeShoulder(SF4FighterController f, float dt)
            {
                if (freeArm == null) return;
                bool cross = f.UseCourtGuard && f.CurrentMove == MoveId.Cross && !f.MoveStartedAirborne &&
                    !f.IsGrappleVictim && f.KnockdownTicks == 0 && !f.IsDefeatedNow && f.StunTicks == 0;
                // At the start of a grounded sweep the sword glove passes
                // over the loose sleeve between two animation keys. Arc the
                // free socket away, preserving the clavicle and elbow lengths.
                if (f.UseCourtGuard && f.CurrentMove == MoveId.KickDown && f.MoveAge < 4 &&
                    !f.MoveStartedAirborne && !f.IsGrappleVictim && f.KnockdownTicks == 0 &&
                    !f.IsDefeatedNow && f.StunTicks == 0)
                {
                    float ease = f.MoveAge switch { 0 => .38f, 1 => 1f, 2 => .53f, _ => .17f };
                    freeArm.localPosition = Quaternion.AngleAxis(5.66f * ease, new Vector3(-1f,0f,1f)) * freeSocket;
                    retraction = 0f;
                    temporaryFreeShift = true;
                    return;
                }
                // On a buffered third cut the outside sleeve crosses the
                // glove while the torso is still blending. Continue the arc
                // from Cross 20 for the first lift sample only. Start from
                // bind space even if the camera draws this tick twice.
                if (lowPass && f.MoveAge == 0 && GroundedLift(f))
                {
                    var axis = new Vector3(-10f, 0f, 3f);
                    freeArm.localPosition = Quaternion.AngleAxis(axis.magnitude, axis) * freeSocket;
                    retraction = 0f;
                    temporaryFreeShift = true;
                    return;
                }
                // A tap just beyond the buffered window lifts straight off the
                // cross. Clear the guard before the pauldron returns to rest.
                if (ImmediateLift(f) && f.MoveAge < 2)
                {
                    float tuck = f.MoveAge == 0 ? 15f : 7.5f;
                    freeArm.localPosition = Quaternion.AngleAxis(tuck, Vector3.forward) * freeSocket;
                    retraction = 0f;
                    temporaryFreeShift = true;
                    return;
                }
                if (temporaryFreeShift)
                {
                    freeArm.localPosition = freeSocket;
                    temporaryFreeShift = false;
                }
                if (!cross && retraction == 0f) return;
                float target = cross ? Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(2f,9f,f.MoveAge)) *
                    Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(17f,21f,f.MoveAge)) : 0f;
                // Ease out through an interrupted swing. Re-sampling during hit
                // stop always uses the socket origin, never the previous offset.
                retraction = cross ? target : Mathf.MoveTowards(retraction,0f,15f*dt);
                // Sweep toward the trailing hip. A second, lateral component
                // pushed the pauldron back in front of the grip on the near side.
                // Follow the loose sleeve through the first frames after
                // the second hit releases, including the 90 Hz in-between.
                float relax = cross && stepToCross ? f.MoveAge switch
                    { 13 => .44f, 14 => 1.3f, 15 => 2f, 16 => 1.06f, _ => 0f } : 0f;
                float retract = 23f * retraction + relax;
                freeArm.localPosition = cross && stepToCross && f.MoveAge >= 16 && f.MoveAge <= 20
                    ? SF4WuSwordForm.FreeShoulderArc(freeSocket, f.MoveAge, retract, lowPass)
                    : Quaternion.AngleAxis(retract, Vector3.right) * freeSocket;
            }

            void RemoveFreeFold()
            {
                // A paused/repeated sample may still contain our previous pose.
                // Never overwrite a fresh upper-arm key from the animator.
                if (folded && freeArm!=null &&
                    Mathf.Abs(Quaternion.Dot(freeArm.localRotation,freeResult)) > .9999999f)
                    freeArm.localRotation = freeSource;
                folded = false;
            }

            void TuckFreeArm(SF4FighterController f, float dt, bool defending)
            {
                RemoveFreeFold();
                if (freeArm == null) return;
                // Bring the loose sleeve to the ribs before the wrists cross.
                // Rotate at the shoulder, preserving the clavicle, elbow bend
                // and the entire weapon arm. Do not anticipate an unqueued cut.
                bool exit = f.CurrentMove == MoveId.Cross && f.MoveConnected && f.QueuedNextCombo;
                bool enter = f.CurrentMove == MoveId.Finisher && turningFromCross;
                bool link = (exit || enter) && !f.MoveStartedAirborne && f.StunTicks == 0;
                float tick = exit ? f.MoveAge - 18f : f.MoveAge + 3f;
                float angle = link && tick > 0f && tick < 8f
                    ? 18f * (1f - Mathf.Cos(Mathf.PI * .25f * tick)) : 0f;
                if (!f.hitStopFrozenNow)
                    freeFold = Mathf.MoveTowards(freeFold,angle,Mathf.Max(0f,dt)*840f);
                // The free forearm passes the hilt as the torso turns away.
                // Lead the retreat with the empty hand for eight samples.
                // Preserve its elbow bend, the shoulder socket and wrist.
                float step = f.CurrentMove == MoveId.DashBack && f.StunTicks == 0 ? f.MoveAge : 0f;
                float lead = step > 0f && step < 8f
                    ? 12.5f * (1f - Mathf.Cos(Mathf.PI * .25f * step)) : 0f;
                if (!f.hitStopFrozenNow)
                    stepFold = Mathf.MoveTowards(stepFold, lead, Mathf.Max(0f, dt) * 600f);
                // The original lunge reaches across the new hilt with the
                // empty sleeve. Open the left elbow toward the trailing hip
                // before the glove passes. The half turn mirrors the hinge.
                float open = f.CurrentMove == MoveId.Jab && f.UseStepCut && f.StunTicks == 0
                    ? Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(15f, 24f, f.MoveAge)) : 0f;
                if (!f.hitStopFrozenNow)
                    openHandTurn = Mathf.MoveTowards(openHandTurn,open,Mathf.Max(0f,dt)*(open > 0f ? 12f : 9f));
                // Clear the hilt on the linked second cut. Let the empty
                // elbow drop before it crosses the grip in the far camera.
                bool second = stepToCross && f.CurrentMove == MoveId.Cross &&
                    f.StunTicks == 0 && !f.MoveStartedAirborne;
                float phase = f.MoveAge < 3 ? (f.MoveAge + 1f) / 3f : (7f - f.MoveAge) / 4f;
                float dip = second && f.MoveAge < 7 ? 14f * (1f - Mathf.Cos(phase * Mathf.PI)) : 0f;
                // The near forearm used to cross the hilt a tick before
                // the second lift. Lead with the empty elbow on a confirmed
                // buffer only. The lateral axis follows the half-turn of the
                // fighter. Leave the animated forearm hinge alone.
                bool preparing = PreparingSecondCut(f);
                float lower = preparing ? f.MoveAge switch { 16 => 2f, 17 => 21f, _ => 0f } : 0f;
                if (second && f.MoveAge < 3)
                    lower = f.MoveAge == 0 ? 31f : f.MoveAge == 1 ? 24f : 10f;
                // As the hilt comes back, lead the empty shoulder away from
                // the crossing. Keep the blade and the struck point fixed.
                float clear = second ? Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(3f, 6f, f.MoveAge)) *
                    Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(12f, 18f, f.MoveAge)) : 0f;
                // On a planted heavy the empty elbow leads the wrist.
                // Keep the sleeve forward until the grip starts to pass it,
                // then bring it back with the chest, easing out by age eight.
                float trail = 0f;
                if (f.CurrentMove == MoveId.Heavy && !f.MoveStartedAirborne && !f.RiposteArmed &&
                    f.StunTicks == 0 && f.MoveAge > 1 && f.MoveAge < 8)
                {
                    trail = f.MoveAge == 2 ? -8f : f.MoveAge == 3 ? 13f :
                        Mathf.SmoothStep(16f, 0f, Mathf.InverseLerp(4f, 8f, f.MoveAge));
                }
                // On the rear cut the loose elbow passes the hilt as the
                // rear leg takes the weight. Lead the last part of the pivot
                // with the elbow, then let the sleeve settle with the chest.
                float pivot = 0f;
                if (f.CurrentMove == MoveId.WeaponBack && !f.MoveStartedAirborne &&
                    f.StunTicks == 0 && f.MoveAge > 1 && f.MoveAge < 7)
                {
                    pivot = f.MoveAge == 2 ? 3f :
                        Mathf.SmoothStep(17f, 0f, Mathf.InverseLerp(3f, 7f, f.MoveAge));
                }
                float leadSleeve = second ? SF4WuSwordForm.FreeElbowLead(f.MoveAge) :
                    link && enter && linkedLift ? SF4WuSwordForm.FreeElbowLead(21 + f.MoveAge) : 0f;
                // Match the empty sleeve to the returning steel. Keep the
                // correction in the facing plane and leave the elbow hinge free.
                Vector3 clearSleeve = Vector3.zero;
                bool plainSecond = second && plainStep && PlainGroundCut(f);
                if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || defending) stepExit = 0f;
                else if (usedStepCut && carryBladeHome) stepExit = 4f/60f;
                else if (!f.hitStopFrozenNow) stepExit = Mathf.Max(0f,stepExit-dt);
                if (f.StunTicks == 0 && !f.IsGrappleVictim)
                {
                    int age = f.MoveAge;
                    // Lead the free elbow down and toward the trailing hip.
                    // Otherwise the empty glove appears to take the sword
                    // on the last frame before Cross in the far view.
                    if (preparing && (age == 16 || age == 17))
                        clearSleeve = age == 16 ? new Vector3(7f, -8f, -13f) : new Vector3(8f, -4f, -13f);
                    else if (second)
                    {
                        float arc = age switch { 4 => .54f, 5 or 6 => 1f, 7 => .64f, 8 => .26f, _ => 0f };
                        clearSleeve = arc * new Vector3(-10f, 5f, -5f);
                        if (plainSecond && age <= 1)
                            clearSleeve = age == 0 ? new Vector3(-4f, -7f, -14f) : new Vector3(0f, -5f, -15f);
                        if (age == 19 || age == 20) clearSleeve.x = age == 19 ? -4f : -8f;
                    }
                    else if (f.CurrentMove == MoveId.WeaponForward && PlainGroundCut(f))
                    {
                        // Draw the loose hand clear of the guard on the lift,
                        // then let it trail behind the descending edge.
                        if (age >= 3 && age <= 5) clearSleeve.x = age == 4 ? -3f : -1.5f;
                        if (age >= 11 && age <= 13) clearSleeve.x = age == 12 ? 2f : 1f;
                    }
                    else if (enter && age <= 1)
                    {
                        if (age == 0) clearSleeve.x = -4f;
                        if (link && linkedLift && lowPass)
                            clearSleeve += new Vector3(-12f,8f,-10f) * (age == 0 ? .33f : 1f);
                        else if (ImmediateLift(f))
                            clearSleeve += new Vector3(-3f,6f,-10f) * (age == 0 ? 1f : .5f);
                    }
                    else if (f.CurrentMove == MoveId.KickDown && !f.MoveStartedAirborne)
                        clearSleeve = new Vector3(5f,5f,10f) * (age == 1 ? 1f : age == 2 ? .25f : 0f);
                    else if (f.CurrentMove == MoveId.None)
                    {
                        // ReleaseGrip consumes the first tick later in FrontForm.
                        if (stepExit > 0f)
                            clearSleeve = new Vector3(-8f,plainStep ? -26f : -20f,0f) * Mathf.SmoothStep(0f,1f,
                                Mathf.Clamp01(stepExit*30f));
                        else if (!defending && brace > 0f && brace < .8f)
                            clearSleeve.x = -7f * Mathf.SmoothStep(0f,1f,Mathf.Min(brace,.8f-brace)*3.33f);
                    }
                }
                // Let the off hand clear the upright guard, then pass
                // behind the advancing blade. Roll the whole loose sleeve
                // from the shoulder, retaining the authored wrist and elbow.
                if (!f.hitStopFrozenNow)
                {
                    // The confirmed rise can be cancelled already raised.
                    // Follow the high grip through a one-tick guard tap, even
                    // if the input is released before the next rendered frame.
                    if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || (!defending && brace <= .22f))
                        highGuardExit = false;
                    else if (defending && LeavingRise)
                        highGuardExit = true;
                    float fold = 0f;
                    if (f.CurrentMove == MoveId.None && (defending || highGuardExit ||
                        (f.StunTicks == 0 && f.RiposteWindowTicks > 0 && brace > .30f))) fold = 25f;
                    else if (f.CourtReply && f.MoveAge <= 9 && guardFold > 0f)
                        fold = 27f * Mathf.SmoothStep(1f,0f,(f.MoveAge-5f)/5f);
                    float foldRate = fold > guardFold ? (highGuardExit ? 1200f : 600f) : 390f;
                    guardFold = Mathf.MoveTowards(guardFold,fold,foldRate*Mathf.Max(0f,dt));
                }
                // The guard cord swings across the empty cuff when the
                // stagger ends. Open before the blend, carry it through the
                // first three steps of idle, then lower over five more.
                if (BreakingHeavy(f))
                {
                    breakExit = f.StunTicks < 5 ? 8f/60f : 0f;
                    clearSleeve.z += 5f * Mathf.SmoothStep(0f,1f,(5f-f.StunTicks)/4f);
                }
                else if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || defending ||
                         f.DizzyTicks > 0 || f.desiredLocomotionClip != "idle")
                    breakExit = 0f;
                else if (breakExit > 0f)
                {
                    clearSleeve.z += 5f * Mathf.SmoothStep(0f,1f,breakExit * 12f);
                    if (!f.hitStopFrozenNow) breakExit = Mathf.Max(0f,breakExit-dt);
                }
                clearSleeve.y -= guardFold;
                float pull = PlantedSecond(f) ? CutPulse(f.MoveAge, 6, 11, 13, 19) : 0f;
                // If a parry goes unanswered, give the returning edge room
                // beside the off-arm cuff. Only the empty shoulder yields.
                float release = f.CurrentMove == MoveId.None && !defending && !f.IsGrappleVictim &&
                    f.StunTicks == 0 && f.RiposteWindowTicks > 0
                    ? CutPulse(SF4CourtTempo.ReplyTicks - f.RiposteWindowTicks, 4, 7, 7, 10) : 0f;
                if (release <= 0f && pull <= 0f && freeFold <= 0f && stepFold <= 0f && openHandTurn <= 0f && dip <= 0f &&
                    lower <= 0f && clear <= 0f && trail == 0f && pivot == 0f && leadSleeve == 0f && clearSleeve == Vector3.zero) return;
                freeSource = freeArm.localRotation;
                ApplyWorldDeltaRotation(freeArm, freeFold, new Vector3(0f,1f,-f.Facing));
                ApplyWorldDeltaRotation(freeArm, stepFold, new Vector3(.62f*f.Facing,0f,f.Facing));
                ApplyWorldDeltaRotation(freeArm, -112f * openHandTurn - 38f * clear, Vector3.up);
                if (dip > 0f) ApplyWorldDeltaRotation(freeArm, -dip, Vector3.forward * f.Facing);
                if (lower > 0f) ApplyWorldDeltaRotation(freeArm, lower, Vector3.right * f.Facing);
                // Couple the pull to the turn so the hand lags the elbow.
                // The yaw is shared and the bend mirrors with the facing.
                if (trail != 0f) ApplyWorldDeltaRotation(freeArm, trail, new Vector3(0f,-1f,-f.Facing));
                if (pivot > 0f) ApplyWorldDeltaRotation(freeArm, pivot, new Vector3(0f,-.5f,-f.Facing));
                // Tuck the cuff through the narrowest part of the pass,
                // before the opposite forearm extends toward its contact.
                // At age six the clavicle is already pulling back. Carrying
                // the extra elbow turn into it would scoop the cuff back up.
                if (second && (f.MoveAge == 4 || f.MoveAge == 5))
                {
                    float tuck = (f.MoveAge - 3) * .5f;
                    ApplyWorldDeltaRotation(freeArm, -24f * tuck, Vector3.up);
                    ApplyWorldDeltaRotation(freeArm, -26f * tuck, Vector3.forward * f.Facing);
                }
                // Sweep the free hand under the grip before opening out.
                // On the far view the two gloves otherwise share a silhouette.
                if (f.CurrentMove == MoveId.Jab && f.UseStepCut && f.MoveAge < 8)
                {
                    float low = Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(3f, 8f, f.MoveAge));
                    ApplyWorldDeltaRotation(freeArm, -54f * low * openHandTurn, Vector3.forward * f.Facing);
                }
                if (leadSleeve > 0f)
                {
                    Vector3 arc = new Vector3(-41f * f.Facing, 18f, -32f * f.Facing);
                    ApplyWorldDeltaRotation(freeArm, leadSleeve * arc.magnitude, arc);
                }
                if (clearSleeve != Vector3.zero)
                {
                    clearSleeve.x *= f.Facing;
                    clearSleeve.z *= f.Facing;
                    ApplyWorldDeltaRotation(freeArm, clearSleeve.magnitude, clearSleeve);
                }
                // Fan the empty hand around the pommel as the second
                // stroke turns. Preserve both clavicle and elbow lengths.
                if (second && f.MoveAge >= 4 && f.MoveAge <= 8)
                {
                    float u = f.MoveAge switch { 4 => .18f, 5 => .5f, 6 => 1f, 7 => .6f, _ => .2f };
                    Vector3 sweep = new Vector3(0f,10f,-9f*f.Facing) * u;
                    if (plainSecond)
                    {
                        float fan = f.MoveAge switch { 5 => .45f, 6 or 7 => 1f, 8 => .43f, _ => 0f };
                        sweep += new Vector3(-4f*f.Facing,11f,-5f*f.Facing) * fan;
                    }
                    ApplyWorldDeltaRotation(freeArm,sweep.magnitude,sweep);
                }
                if (pull > 0f)
                {
                    Vector3 counter = new Vector3(12f * f.Facing, 30f, -5f * f.Facing);
                    ApplyWorldDeltaRotation(freeArm, pull * counter.magnitude, counter);
                }
                if (release > 0f) ApplyWorldDeltaRotation(freeArm, -5f * release, Vector3.right * f.Facing);
                freeResult = freeArm.localRotation;
                folded = true;
            }

            // The roll and throw clips turn the body away from the fixed
            // fighting plane. Check the curved blade in the shoulder parent's
            // frame instead of steering towards a screen-space direction.
            readonly struct CarrySpace
            {
                // All candidates share the same body segments in the shoulder
                // parent's frame. Expand their boxes once, outside the search.
                readonly struct Zone
                {
                    readonly Vector3 from, to, lo, hi;
                    readonly float edge, tail, rim;

                    public Zone(Vector3 from, Vector3 to, float radius, float extra = 0f)
                    {
                        this.from = from;
                        this.to = to;
                        edge = radius + extra;
                        tail = radius + .013f;
                        rim = radius - .015f;
                        Vector3 pad = Vector3.one * Mathf.Max(edge,tail);
                        lo = Vector3.Min(from,to) - pad;
                        hi = Vector3.Max(from,to) + pad;
                    }

                    float Depth(Vector3 a, Vector3 b, float radius, float best)
                    {
                        if (radius <= best ||
                            (a.x < lo.x && b.x < lo.x) || (a.x > hi.x && b.x > hi.x) ||
                            (a.y < lo.y && b.y < lo.y) || (a.y > hi.y && b.y > hi.y) ||
                            (a.z < lo.z && b.z < lo.z) || (a.z > hi.z && b.z > hi.z))
                            return best;
                        float d = SF4Collision.SegmentToSegmentDistSq(a,b,from,to,out _,out _);
                        float limit = radius - best;
                        return d >= limit * limit ? best : radius - Mathf.Sqrt(Mathf.Max(0f,d));
                    }

                    public float Check(Vector3 a, Vector3 b, Vector3 c, Vector3 butt,
                                       Vector3 lip, Vector3 spur, float best)
                    {
                        if (edge == 0f) return best;
                        best = Depth(a,b,edge,best);
                        best = Depth(b,c,edge,best);
                        best = Depth(butt,a,tail,best);
                        best = Depth(a,lip,rim,best);
                        return Depth(a,spur,rim,best);
                    }
                }

                readonly Vector3 heel, bend, tip, pommel, flange, quillon;
                readonly Zone trunk, mask, thighL, thighR, shinL, shinR, upper, lower;
                readonly bool enabled;

                public CarrySpace(SF4FighterController f, Transform arm, Transform blade, Vector3 point)
                {
                    this = default;
                    if (!f.UseCourtGuard || f.IsDefeatedNow || f.PelvisTransform == null ||
                        f.ChestTransform == null || f.HeadTransform == null) return;
                    enabled = true;
                    Quaternion local = Quaternion.Inverse(arm.rotation);
                    Quaternion parent = Quaternion.Inverse(arm.parent.rotation);
                    Vector3 origin = arm.position;
                    Vector3 OnSword(float x, float y, float z) =>
                        local * (blade.TransformPoint(new Vector3(x,y,z)) - origin);
                    Vector3 OnBody(Transform bone) => parent * (bone.position - origin);
                    // The rim, pommel and blade all rotate with one grip.
                    heel = OnSword(-.005f, -.0033f, -.14f);
                    bend = OnSword(-.062f, -.0033f, -.94f);
                    tip = local * (point - origin);
                    pommel = OnSword(-.1017f, -.0032f, .512f);
                    flange = OnSword(.16847f, .01147f, -.10061f);
                    quillon = OnSword(-.07026f, -.09424f, -.13562f);
                    Vector3 head = OnBody(f.HeadTransform);
                    Vector3 neck = Vector3.Lerp(OnBody(f.ChestTransform),head,.57f);
                    // Preserve the previous edge-to-torso and helmet clearances.
                    trunk = new Zone(OnBody(f.PelvisTransform),neck,.236f,.025f);
                    mask = new Zone(neck,head,.198f,.025f);
                    if (f.ThighLeftTransform != null && f.KneeLeftTransform != null && f.FootLeftTransform != null)
                    {
                        Vector3 knee = OnBody(f.KneeLeftTransform);
                        thighL = new Zone(OnBody(f.ThighLeftTransform),knee,.201f);
                        shinL = new Zone(knee,OnBody(f.FootLeftTransform),.119f);
                    }
                    if (f.ThighRightTransform != null && f.KneeRightTransform != null && f.FootRightTransform != null)
                    {
                        Vector3 knee = OnBody(f.KneeRightTransform);
                        thighR = new Zone(OnBody(f.ThighRightTransform),knee,.201f);
                        shinR = new Zone(knee,OnBody(f.FootRightTransform),.119f);
                    }
                    WuDisplayPose rig = f.wuDisplay;
                    if (rig != null && rig.freeArm != null && rig.freeFore != null && rig.freeHand != null)
                    {
                        Vector3 elbow = OnBody(rig.freeFore);
                        upper = new Zone(OnBody(rig.freeArm),elbow,.125f);
                        lower = new Zone(elbow,OnBody(rig.freeHand),.120f);
                    }
                }

                public float Intrusion(Quaternion q)
                {
                    if (!enabled) return 0f;
                    Vector3 a = q * heel, b = q * bend, c = q * tip;
                    Vector3 butt = q * pommel, lip = q * flange, spur = q * quillon;
                    float best = trunk.Check(a,b,c,butt,lip,spur,0f);
                    best = mask.Check(a,b,c,butt,lip,spur,best);
                    best = thighL.Check(a,b,c,butt,lip,spur,best);
                    best = thighR.Check(a,b,c,butt,lip,spur,best);
                    best = shinL.Check(a,b,c,butt,lip,spur,best);
                    best = shinR.Check(a,b,c,butt,lip,spur,best);
                    best = upper.Check(a,b,c,butt,lip,spur,best);
                    return lower.Check(a,b,c,butt,lip,spur,best);
                }
            }

            // The hips keep rising for several steps after a roll or a throw.
            // Ease the loaded hilt past the knee before releasing the guard.
            float pivotExit, throwRecovery;
            float guardFold, stepSettle;
            bool highGuardExit;
            MoveId settlingDash;
            bool bracedFinish, bracedLow;
            float stepRecovery;
            // Sink through the returning thigh with the hilt outside it.
            // Follow the actual guard on entry, including a delayed reply.
            void GuideReply(SF4FighterController f, float dt)
            {
                if (f.CurrentMove == MoveId.WeaponForward && f.CourtReply) stepRecovery = .10f;
                else if (f.CurrentMove != MoveId.None || f.StunTicks > 0) stepRecovery = 0f;
                else if (!f.hitStopFrozenNow) stepRecovery = Mathf.Max(0f,stepRecovery-dt);
                if (f.IsGrappleVictim || f.MoveStartedAirborne) return;
                if (f.IsGuarding && f.CurrentMove == MoveId.None && f.BlockSlideTicks > 0)
                {
                    float recoil = Mathf.SmoothStep(0f,1f,Mathf.Min(f.BlockSlideTicks,12-f.BlockSlideTicks)/3f);
                    arm.rotation = Quaternion.AngleAxis(7f*recoil,new Vector3(f.Facing,0f,.38f*f.Facing))*arm.rotation;
                }
                if (f.StunTicks > 0) return;
                float arc = 0f;
                if (f.CurrentMove == MoveId.WeaponDown && bracedLow && f.CourtReply)
                {
                    float age = f.MoveAge;
                    arc = 11f * Mathf.SmoothStep(0f,1f,(age+1f)/3f) *
                        Mathf.SmoothStep(1f,0f,(age-3f)/4f);
                }
                else if (f.CurrentMove == MoveId.None)
                {
                    if (stepRecovery > 0f && brace > 0f)
                        arc = 16f * Mathf.SmoothStep(0f,1f,stepRecovery*24f);
                    else if (f.RiposteWindowTicks > 0)
                    {
                        // The cloak rises as the body straightens. Sweep
                        // around the belt on a delayed release, not through it.
                        arc = 16f * Mathf.SmoothStep(0f,1f,(1f-brace)/.4f) *
                            Mathf.SmoothStep(0f,1f,(brace-.12f)/.38f);
                    }
                }
                if (arc > 0f)
                    arm.rotation = Quaternion.AngleAxis(arc, new Vector3(f.Facing,0f,.38f*f.Facing)) * arm.rotation;
            }

            void SettleAfterPivot(SF4FighterController f, float dt, bool defending)
            {
                if (leavingCarry) pivotExit = throwRecovery > 0f ? 0f : .45f;
                leavingCarry = false;
                if (f.CurrentMove != MoveId.None || f.StunTicks > 0 || f.IsGrappleVictim)
                    pivotExit = 0f;
                bool lifted = f.CurrentMove == MoveId.None && f.StunTicks == 0 &&
                    (defending || brace > 0f) && f.RiposteWindowTicks>0;
                if (pivotExit <= 0f && !lifted) return;
                if (!f.hitStopFrozenNow) pivotExit = Mathf.Max(0f, pivotExit - dt);
                Vector3 point = blade.TransformPoint(new Vector3(-.2541094f, -.003329f, -1.5455f));
                var room = new CarrySpace(f, arm, blade, point);
                var authored = arm.localRotation;
                float first = room.Intrusion(authored);
                if (first <= 0f) return;
                var best = authored;
                float cost = first*first*3600f + .18f*(1f-Mathf.Abs(Quaternion.Dot(previous,authored)));
                void Fit(Quaternion key)
                {
                    float twist = Twist(key);
                    key *= Quaternion.AngleAxis(Mathf.Clamp(twist,-66f,66f)-twist,Vector3.up);
                    float gap = room.Intrusion(key);
                    float change = 1f - Mathf.Abs(Quaternion.Dot(previous,key));
                    float excess = Mathf.Max(0f,change - .050f);
                    float c = 3600f*gap*gap + 1f-Mathf.Abs(Quaternion.Dot(authored,key))
                              + .18f*change + 520f*excess*excess;
                    if (c < cost) { best=key; cost=c; }
                }
                Fit(previous);
                for (float step=24f; step>=.37f; step*=.5f)
                {
                    Quaternion centre=best;
                    for (int j=0; j<3; ++j)
                    {
                        Vector3 axis=j==0 ? Vector3.right : j==1 ? Vector3.forward : Vector3.up;
                        Fit(centre*Quaternion.AngleAxis(step,axis));
                        Fit(centre*Quaternion.AngleAxis(-step,axis));
                    }
                }
                arm.localRotation = best;
            }

            public void CarryClearance(SF4FighterController f, float dt, bool fastCounter, bool defending)
            {
                ClearFreeShoulder(f,dt);
                if (arm == null || hand == null || blade == null || fore == null) return;
                if (f.UseCourtGuard && !f.IsDefeatedNow && f.KnockdownTicks==0 && !f.IsGrappleVictim &&
                    f.CurrentMove!=MoveId.RollForward && f.CurrentMove!=MoveId.RollBack &&
                    f.CurrentMove!=MoveId.ThrowForward && f.CurrentMove!=MoveId.ThrowBack)
                {
                    TuckFreeArm(f,dt,defending);
                    // Solve the broken posture against the final rib cage.
                    // The hilt must not inherit a second turn from FollowHit.
                    if (BreakingHeavy(f)) FollowHit(f,dt);
                    FrontForm(f,dt,defending);
                    return;
                }
                if (frontActive) RestoreShoulder();
                throwRecovery = 0f;
                leavingCarry = f.UseCourtGuard && !f.IsDefeatedNow;
                frontActive=false;
                finisherReturn=0f;
                // Stay on the fitted side of the torso throughout the pivot.
                // Re-solving each frame independently can jump between two
                // equally clear paths on opposite sides of the rolling body.
                if (leavingCarry && !f.IsGrappleVictim && f.KnockdownTicks == 0 &&
                    SF4WuSwordForm.TryCarry(f.CurrentMove, f.MoveAge, out var carry))
                {
                    if (f.CurrentMove == MoveId.ThrowForward || f.CurrentMove == MoveId.ThrowBack)
                        throwRecovery = 26f/60f;
                    arm.rotation = f.Facing < 0f ? Quaternion.AngleAxis(180f,Vector3.up)*carry.arm : carry.arm;
                    fore.localRotation = carry.elbow;
                    hand.localRotation = carry.wrist;
                    previous = arm.localRotation;
                    previousFore = fore.localRotation;
                    previousHand = hand.localRotation;
                    if (sleeve != null)
                        sleeve.localRotation = Quaternion.AngleAxis(-.45f * Twist(previous),Vector3.up);
                    if (cuff != null)
                        cuff.localRotation = Quaternion.AngleAxis(.5f * (Twist(previousHand)+25f),Vector3.up);
                    priorWorld = arm.rotation;
                    priorFacing = f.Facing;
                    tracking = true;
                    return;
                }
                // Guard outcomes, airborne attacks and the ragdoll hand-off can
                // skip normal clip blending. Limit only a discontinuous joint.
                // Store local rotations so a flash step never twists the wrist.
                float speed = Mathf.Clamp(dt * 60f, .25f, 1.5f);
                if (tracking)
                {
                    fore.localRotation = Quaternion.RotateTowards(previousFore, fore.localRotation, 38f * speed);
                    var target = hand.localRotation;
                    hand.localRotation = Quaternion.RotateTowards(previousHand, target, 40f * speed);
                    if (cuff != null)
                        cuff.localRotation *= Quaternion.AngleAxis(.5f*Mathf.DeltaAngle(Twist(target),Twist(hand.localRotation)),Vector3.up);
                }
                previousHand=hand.localRotation;
                previousFore=fore.localRotation;
                // A riposte has only five ticks to clear the parry pose.
                float limit = (fastCounter ? 54f : 43f) * speed;
                float permitted = 1f - Mathf.Cos(limit*.5f*Mathf.Deg2Rad);
                Vector3 origin = arm.position;
                Vector3 point = blade.TransformPoint(new Vector3(-.2541094f, -.003329f, -1.5455f));
                Vector3 h = hand.position;
                var room = new CarrySpace(f, arm, blade, point);
                if (room.Intrusion(arm.localRotation) <= 0f &&
                    (!tracking || Quaternion.Angle(previous,arm.localRotation) <= limit)
                    && point.y > .09f && (h.y < origin.y + .025f || point.y > h.y + .12f || origin.y < .82f))
                {
                    priorWorld=arm.rotation;
                    priorFacing=f.Facing;
                    previous=arm.localRotation;
                    tracking=true;
                    return;
                }
                Quaternion parent = arm.parent.rotation;
                Quaternion local = arm.localRotation;
                Quaternion inv = Quaternion.Inverse(arm.rotation);
                Vector3 wristVec = inv * (h - origin);
                Vector3 tipVec = inv * (point - origin);
                Vector3 up = Quaternion.Inverse(parent) * Vector3.up;
                var best = local;
                float cost = float.MaxValue;
                float start = Twist(local);
                void Try(Quaternion q)
                {
                    float twist = Twist(q);
                    q *= Quaternion.AngleAxis(Mathf.Clamp(twist,-66f,66f)-twist,Vector3.up);
                    Vector3 axis = Quaternion.Inverse(q)*up;
                    float yTip = Vector3.Dot(tipVec,axis);
                    float yWrist = Vector3.Dot(wristVec,axis);
                    float floorError = Mathf.Max(0f, .07f - origin.y - yTip);
                    float carryError = origin.y < .82f ? 0f :
                        Mathf.Max(0f, Mathf.Min(yWrist-.024f,.11f+yWrist-yTip));
                    float distance = 1f - Mathf.Abs(Quaternion.Dot(q,local));
                    float change = tracking ? 1f-Mathf.Abs(Quaternion.Dot(q,previous)) : 0f;
                    float excess = Mathf.Max(0f,change-permitted);
                    float value = 1200f*(floorError*floorError+carryError*carryError)
                        +distance+.05f*change+520f*excess*excess;
                    if (value >= cost) return;
                    float intrusion = room.Intrusion(q);
                    value += 3600f * intrusion * intrusion;
                    if (value < cost) { cost=value; best=q; }
                }
                Try(local);
                if (tracking)
                {
                    Try(previous);
                    Try(Quaternion.RotateTowards(previous,local,limit));
                }
                // Coarse shoulder directions followed by a small local search.
                Vector3 tangent = Vector3.Cross(up,Mathf.Abs(up.x)<.8f ? Vector3.right : Vector3.forward).normalized;
                for (int n=0;n<16;n++)
                {
                    float a=n*Mathf.PI/8f;
                    Vector3 axis = tangent*Mathf.Cos(a) + Vector3.Cross(up,tangent)*Mathf.Sin(a);
                    for (int angle=10;angle<=120;angle+=10)
                    {
                        Quaternion swing=Quaternion.AngleAxis(angle,axis);
                        Try(swing*local);
                        if (tracking && angle<=70) Try(swing*previous);
                    }
                }
                for(float d=12f;d>=.35f;d*=.5f)
                {
                    var q=best;
                    for(int j=0;j<3;j++)
                    {
                        Vector3 axis=j==0 ? Vector3.right : j==1 ? Vector3.forward : Vector3.up;
                        Try(q*Quaternion.AngleAxis(d,axis));
                        Try(q*Quaternion.AngleAxis(-d,axis));
                    }
                }
                previous = best;
                tracking = true;
                arm.localRotation = best;
                priorWorld=arm.rotation;
                priorFacing=f.Facing;
                if (sleeve != null)
                    sleeve.localRotation *= Quaternion.AngleAxis(-.45f*Mathf.DeltaAngle(start,Twist(best)), Vector3.up);
            }

            // Keep the exact contact spring for simulation. In a light body
            // hit the three-step clip blend finishes before the sword arm
            // can absorb the chest turn. Follow the same pose over eight
            // steps, starting from the last frozen sample. No extra impulse.
            struct HitJoint
            {
                Quaternion held, source, displayed;
                Transform joint;

                public void Capture(Transform node, bool world = false)
                {
                    if (node != null) held = world ? node.rotation : node.localRotation;
                }

                public void Follow(Transform node, float weight, bool world = false)
                {
                    if (node == null) return;
                    joint = node;
                    source = node.localRotation;
                    if (world) node.rotation = Quaternion.Slerp(node.rotation, held, weight);
                    else node.localRotation = Quaternion.Slerp(source, held, weight);
                    displayed = node.localRotation;
                }

                public void AimFrom(Transform node, Quaternion world)
                {
                    joint = node;
                    source = node.localRotation;
                    Aim(world);
                }

                public void Aim(Quaternion world)
                {
                    if (joint == null) return;
                    joint.rotation = world;
                    displayed = joint.localRotation;
                }

                public void Restore()
                {
                    // A fresh clip sample may already have replaced this pose.
                    if (joint != null && Mathf.Abs(Quaternion.Dot(joint.localRotation, displayed)) > .999999f)
                        joint.localRotation = source;
                    joint = null;
                }
            }

            // Lead the return from the hips, let the ribs follow and preserve
            // the blade direction. The hand still travels with the shoulder.
            HitJoint returnHips, returnRibs, returnArm, returnElbow, returnWrist;
            Quaternion outgoingArm;

            public void SaveBindExit()
            {
                outgoingArm = arm.rotation;
                returnElbow.Capture(fore);
                returnWrist.Capture(hand);
            }

            public void TurnAfterBind(Transform hips, Transform ribs, float degrees, float carry)
            {
                if (Mathf.Abs(degrees) < .01f && carry <= 0f) return;
                Quaternion swordLine = carry > 0f ? Quaternion.Slerp(arm.rotation, outgoingArm, carry) : arm.rotation;
                Quaternion chestLine = Quaternion.AngleAxis(.61f * degrees, Vector3.up) * ribs.rotation;
                returnHips.AimFrom(hips, Quaternion.AngleAxis(degrees, Vector3.up) * hips.rotation);
                returnRibs.AimFrom(ribs, chestLine);
                returnArm.AimFrom(arm, swordLine);
                if (carry > 0f)
                {
                    // Ease the closing elbow and wrist in their parents'
                    // frames. The socket, fingers and long blade stay rigid.
                    returnElbow.Follow(fore, carry);
                    returnWrist.Follow(hand, carry);
                }
            }

            public void UndoBindTurn()
            {
                returnWrist.Restore();
                returnElbow.Restore();
                returnArm.Restore();
                returnRibs.Restore();
                returnHips.Restore();
            }

            // Hold the last displayed line of a blocked heavy, including
            // the final turn and planted foot IK. Never sample a preview rig.
            HitJoint retreatArm, retreatFore, retreatWrist, retreatFree;
            SF4WuSwordForm.Pose retreatSource;
            float retreatFacing, retreatAge, retreatExit;

            public void UndoRetreat()
            {
                retreatWrist.Restore();
                retreatFore.Restore();
                retreatArm.Restore();
                retreatFree.Restore();
            }

            public void ResetRetreat()
            {
                UndoRetreat();
                retreatFacing = retreatAge = retreatExit = 0f;
            }

            public void GuideRetreat(SF4FighterController f)
            {
                if (arm == null || fore == null || hand == null) return;
                bool back = f.desiredLocomotionClip == "backstep";
                bool collecting = f.wardStepFacing * f.Facing > 0f && f.wardHandoff == 0f &&
                    (f.CurrentMove == MoveId.Heavy || (f.CurrentMove == MoveId.None && !back));
                if (!collecting && (retreatFacing * f.Facing <= 0f || f.CurrentMove != MoveId.None ||
                    !f.UseCourtGuard || !f.CanGiveGround || f.IsCrouching || f.IsDefeatedNow ||
                    f.StunTicks > 0 || f.DizzyTicks > 0 ||
                    (!back && (f.desiredLocomotionClip != "idle" || f.IsGuarding))))
                {
                    retreatFacing = 0f;
                    return;
                }
                Quaternion mirror = f.Facing < 0f ? Quaternion.AngleAxis(180f,Vector3.up) : Quaternion.identity;
                var live = new SF4WuSwordForm.Pose(0, Quaternion.Inverse(mirror) * arm.rotation,
                    fore.localRotation, hand.localRotation);
                if (collecting)
                {
                    retreatSource = live;
                    retreatFacing = f.Facing;
                    retreatAge = retreatExit = 0f;
                    return;
                }

                // Holding back also sets IsGuarding. The locomotion clip
                // distinguishes it from an explicit stationary block.
                if (retreatAge <= 0f && (!back || f.wardHandoff <= 0f))
                {
                    retreatFacing = 0f;
                    return;
                }
                float dt = f.hitStopFrozenNow ? 0f : 60f * Mathf.Clamp(f.lastVisualDt,0f,.034f);
                if (back)
                {
                    retreatAge = Mathf.Min(8f,retreatAge + dt);
                    retreatExit = Mathf.Max(0f,retreatExit - dt);
                }
                else retreatExit += dt;
                if (retreatExit >= 13f)
                {
                    retreatFacing = 0f;
                    return;
                }

                if (retreatExit < 10f)
                {
                    var line = SF4WuSwordForm.Retreat(retreatSource,live,EaseStep(retreatAge,0f,8f),
                        EaseStep(retreatExit,0f,10f),EaseStep(retreatExit,7f,10f));
                    retreatArm.AimFrom(arm,mirror * line.arm);
                    retreatFore.AimFrom(fore,fore.parent.rotation * line.elbow);
                    retreatWrist.AimFrom(hand,hand.parent.rotation * line.wrist);
                }
                // Give the empty hand room over the hanging left plates.
                float open = EaseStep(retreatExit,1.5f,6f) * (1f - EaseStep(retreatExit,7f,12.5f));
                if (open > 0f && freeArm != null)
                {
                    var axis = new Vector3(.4f * f.Facing,.08f,.91f * f.Facing);
                    retreatFree.AimFrom(freeArm,Quaternion.AngleAxis(4.6f * open,axis) * freeArm.rotation);
                }
            }

            HitJoint hitSpine, hitChest, hitArm, hitSleeve, hitHand;
            HitJoint hitFreeArm, hitFreeFore, hitFreeHand;
            float hitFacing, followTime;
            bool showingHit;

            public void RestoreHit()
            {
                if (!showingHit) return;
                showingHit = false;
                hitSpine.Restore();
                hitChest.Restore();
                hitArm.Restore();
                hitHand.Restore();
                hitSleeve.Restore();
                hitFreeArm.Restore();
                hitFreeFore.Restore();
                hitFreeHand.Restore();
            }

            public void FollowHit(SF4FighterController f, float dt)
            {
                bool broken = BreakingHeavy(f);
                if (!f.UseCourtGuard || f.StunTicks <= 0 || (!broken && f.recoilZone != 1) ||
                    f.spineBone == null || f.chestBone == null || f.spineBone == f.chestBone ||
                    f.CurrentMove != MoveId.None || f.desiredLocomotionClip != "hit" ||
                    f.IsGuarding || f.CourtBladeRecoil || f.transform.position.y > .04f ||
                    f.IsGrappleVictim || f.IsDefeatedNow || f.KnockdownTicks > 0 || f.introPoseActive)
                {
                    hitFacing = 0f;
                    return;
                }
                if (f.hitStopFrozenNow)
                {
                    followTime = 0f;
                    hitFacing = f.Facing;
                    // The hips and planted legs retain their own motion.
                    hitSpine.Capture(f.spineBone, true);
                    hitChest.Capture(f.chestBone);
                    hitArm.Capture(arm);
                    hitHand.Capture(hand);
                    hitSleeve.Capture(sleeve);
                    hitFreeArm.Capture(freeArm);
                    hitFreeFore.Capture(freeFore);
                    hitFreeHand.Capture(freeHand);
                    return;
                }
                const float catchUp = 8f / 60f, settle = 14f / 60f;
                followTime += Mathf.Clamp(dt, 0f, .035f);
                if (hitFacing * f.Facing <= 0f || followTime >= (broken ? 43f : 23f)/60f)
                {
                    hitFacing = 0f;
                    return;
                }
                // The target is already part-way through its clip blend.
                // Compensate for that blend rather than easing the pose twice.
                float clip = Mathf.SmoothStep(0f, 1f, followTime / f.poseBlendDuration);
                float progress = Mathf.SmoothStep(0f, 1f, followTime / catchUp);
                float weight = clip > 0f ? 1f - Mathf.Clamp01(progress / clip) : 1f;
                showingHit = true;
                hitSpine.Follow(f.spineBone, weight, true);
                hitChest.Follow(f.chestBone, weight);
                if (!broken)
                {
                    hitArm.Follow(arm, weight);
                    hitSleeve.Follow(sleeve, weight);
                }
                // The unarmed hand must travel with this chest turn. Advancing
                // the original short clip here lets it cut across the hilt.
                hitFreeArm.Follow(freeArm, weight);
                hitFreeFore.Follow(freeFore, weight);
                hitFreeHand.Follow(freeHand, weight);
                // Keep the hand just ahead of the recoiling chest. The point
                // retains its line as the shoulder yields. Restore both local
                // channels before the next combat sample, including on turn.
                // Retract the empty sleeve with the ribs. The initial lift
                // clears the hip, then the arm settles past the guard.
                float ticks = 60f * followTime;
                if (freeArm != null)
                {
                    // Keep the empty sleeve back as the point comes down.
                    // Release over twelve steps once it passes the guard.
                    float fold = broken && ticks > 6f
                        ? Mathf.SmoothStep(1f,0f,(ticks-31f)/12f)
                        : Mathf.Clamp01(Mathf.Min(ticks,23f-ticks)/6f);
                    float lift = 7f * Mathf.Sin(Mathf.PI * Mathf.Clamp01(ticks/6f));
                    var bend = new Vector3(-33f*f.Facing*fold,-29f*fold,(8f*fold+lift)*f.Facing);
                    if (broken)
                    {
                        // Hold the palm outside the descending edge. On the
                        // release swing the elbow past the skirt plates before
                        // the glove drops to the thigh. Mirror at the shoulder.
                        float clear = Mathf.SmoothStep(0f,1f,Mathf.Min((ticks-12f)/8f,(37f-ticks)/8f));
                        float skirt = Mathf.SmoothStep(0f,1f,Mathf.Min((ticks-30f)/7f,(43f-ticks)/5f));
                        bend.x -= 8f * f.Facing * clear;
                        bend.z += 6f * f.Facing * (skirt-clear);
                    }
                    hitFreeArm.Aim(Quaternion.AngleAxis(bend.magnitude,bend)*freeArm.rotation);
                }
                if (!broken && arm != null && hand != null && followTime < settle)
                {
                    hitHand.Follow(hand, 0f);
                    Quaternion line = hand.rotation;
                    float lead = Mathf.Sin(Mathf.PI * followTime / settle);
                    Vector3 axis = new Vector3(-1.13f*f.Facing, -7.08f, 5.89f*f.Facing);
                    hitArm.Aim(Quaternion.AngleAxis(axis.magnitude * lead * lead,axis) * arm.rotation);
                    hitHand.Aim(line);
                }
            }

            void RestoreShoulder()
            {
                RemoveFreeFold();
                turnedHeavy = -1;
                freeFold = stepFold = recoilReturn = openHandTurn = stepExit = breakExit = 0f;
                carryBladeHome = usedStepCut = stepToCross = plainStep = lowSweep = false;
                if (arm != null && (restWeight > 0f || cutDrop > 0f || socketGuided)) arm.localPosition = swordSocket;
                lowPass = linkedLift = socketGuided = lateLift = hasLiftWrist = false;
                lineWeight = restWeight = cutDrop = 0f;
                lastFormMove = MoveId.None;
                releaseSeconds = 0f;
                turningFromCross = riseFromReady = false;
                startingCut = MoveId.None;
            }

            public void Reset()
            {
                ResetRetreat();
                RestoreHit();
                hitFacing = 0f;
                RestoreShoulder();
                throwRecovery = pivotExit = guardFold = 0f;
                bracedFinish = bracedLow = LeavingRise = highGuardExit = false;
                stepRecovery = stepSettle = 0f;
                settlingDash = MoveId.None;
                leavingCarry = frontActive = false;
                tracking=false;
                finisherReturn=0f;
                if (freeArm!=null && (retraction>0f || temporaryFreeShift)) freeArm.localPosition=freeSocket;
                temporaryFreeShift=false;
                retraction=0f;
            }

            public float Contact(string key)
            {
                if (blade == null) return 0f;
                WuClip clip = key switch
                {
                    "light1" => clips.light1, "light2" => clips.light2,
                    "heavy" => clips.heavy, "finisher" => clips.finisher,
                    "weapon_forward" => clips.weapon_forward, "weapon_up" => clips.weapon_up,
                    "weapon_down" => clips.weapon_down, "weapon_back" => clips.weapon_back,
                    "skill2" => clips.skill2, "shogun_despotism" => clips.shogun_despotism,
                    "shogun_fierce" => clips.shogun_fierce, _ => null
                };
                return clip != null && clip.contact > 0f && clip.contact < 1f ? clip.contact : 0f;
            }
        }

        private readonly List<Renderer> heroRenderers = new();
        private readonly List<Material> activeUniqueMaterials = new();
        private readonly List<Material> activeWeaponMaterials = new();
        private readonly List<Material> activeBeastVeinMaterials = new();
        private bool materialStateInitialized;
        private float lastAppliedFlash = -1f;
        private Vector4 lastAppliedFlashCol;
        private float lastAppliedShadow = -1f;
        private Vector4 lastAppliedRimCol;
        private float lastAppliedRimInt = -1f;
        private float lastAppliedWeaponGlow = -1f;
        private bool lastAppliedParryGlint;
        private bool lastAppliedBladeFinish;
        private Vector4 lastAppliedWeaponGlowCol;
        private float lastAppliedVeinPulse = -1f;

        private Animation legacyAnim;
        private Dictionary<string, string> clipLookup = new(StringComparer.OrdinalIgnoreCase);
        private Dictionary<string, ClipTimingMeta> clipTiming = new(StringComparer.OrdinalIgnoreCase);
        private string activeClipName = "";
        private string desiredLocomotionClip = "idle";
        private float facingYawOffsetDeg;

        // 60Hz -> 120Hz/slow-mo subframe visual interpolation state
        private Vector3 prevSimPos;
        private Vector3 simPos;
        private bool hasSimPos;
        private bool renderInterpolatedThisFrame;
        private SF4RenderInterpolator renderInterpolator;

        // Intro choreography state
        private bool introPoseActive;
        private float introRiderWeight;
        private float introArmRaiseDeg;
        private float introTorsoLeanDeg;
        private float introOpacity = 1f;
        private bool introTrailEnabled;
        private Color introTrailColor = new Color(2.55f, 0.22f, 0.08f, 1f);
        private float lastVisualDt = 0.016f;
        private float lastScaledDt = 0.016f;
        private bool pendingCombatTrailEmit;
        private Color pendingCombatTrailColor;
        private Color? pendingCombatTrailCore;
        private float pendingCombatTrailLife = 0.22f;
        private float wuBrushSpan;
        private MoveId wuBrushMove;
        private int wuBrushAge;
        private float wuBrushFacing;
        private bool pendingCombatTrailStep;
        private float pendingCombatTrailStepDt;
        private bool wasHitStopFrozen;

        // Live grapple / impale / chain-whip victim & attacker additive bone choreography
        public bool IsGrappleVictim { get; private set; }
        public bool IsDefeatedNow { get; private set; }
        public bool KnockdownBouncePending { get; set; }
        private float grappleRollPitchDeg;
        private float grappleYawOffset;
        private float koFallProgress;
        private int attackerChoreoMode; // 0=none, 1=WuYong Impale Hoist/Fling, 2=XuXiao Chain Whip
        private float attackerChoreoProgress;

        // Contact flash and last resolved reaction zone
        private float impactFlashWeight;
        private Color impactFlashColor = new Color(1.35f, 1.05f, 0.55f, 1f);
        private int recoilZone = 1; // 0=High(Headshot), 1=Mid(Torso Crunch), 2=Low(Sweep), 3=Guard
        private float crouchBlend;
        private bool crouchPlanted;
        private Vector3 crouchLeft, crouchRight;
        private Quaternion crouchLeftBoot, crouchRightBoot;
        private float crouchFacing;
        public float SourceSeconds { get; private set; }
        public string SourceClip => activeClipName;
        private Vector3 prevWeaponBase;
        private Vector3 prevWeaponTip;
        private bool hasPrevBladeSample;
        private float currentAnimSpeed = 1f;
        private bool hitStopFrozenNow;
        private bool holdCutOnStop;
        private bool holdCutLook;
        private float tremorPhase;
        private float groundModelBaseY;
        private float statePulseTime;
#if UNITY_EDITOR
        // Idle breathing and the held guard sample this clock, even when
        // two recordings start on identical combat ticks.
        public float PoseClockForTest => statePulseTime;
        public void ResetCadenceClockForTest()
        {
            statePulseTime = 0f;
            PlayNormalizedClip("idle", fade: 0f, forceRestart: true, loop: true, fallback: "idle");
        }
#endif
        private Vector3 headLocalUpAxis = Vector3.up;
        private bool hasHeadLocalUpAxis;

        // Plan C visual state
        private float hitJitterAmp;
        private float hitJitterTime;
        private float hitJitterDir = 1f;
        private Vector3 impactContactPos = new Vector3(0f, -100f, 0f);
        private float impactContactW;
        private Vector4 lastAppliedImpactContact = new Vector4(0f, -999f, 0f, -1f);
        private float staffStretch = 1f;
        private float staffStretchVisual = 1f;
        private Vector3 weaponBaseRestScale = Vector3.one;
        private bool weaponBaseRestScaleCaptured;
        private float lookPitchSmoothed;
        private float weaponLagVel;
        private float battleDamageApplied = -1f;
        private static readonly int ImpactLocalPosProp = Shader.PropertyToID("_ImpactLocalPos");
        private static readonly int BattleDamageProp = Shader.PropertyToID("_BattleDamage");

        // Layer-A/B/755 3A True Physics: Velocity-Continuous Inertialization + 15-Node XPBD Articulated Ragdoll + Active-Ragdoll Springs + 2D Cloth
        private Transform[] poseBlendBones;
        private Quaternion[] poseSnapRots;
        private Quaternion[] poseCleanAnimRots;
        private Quaternion[] posePrevCleanRots;
        private Vector3[] poseVelAxes;
        private float[] poseVelDegPerSec;
        private Vector3 poseSnapPelvisPos;
        private float stepExitFacing, riseExitFacing;
        private Vector3 poseCleanPelvisPos;
        private bool hasSnapPelvisPos;
        private bool hasCleanPelvisPos;
        private bool hasPrevCleanRots;
        private bool poseBlendActive;
        private float poseBlendElapsed;
        private float poseBlendDuration = 0.082f;
        private bool hasRenderedAnyPose;
        private bool hasCleanAnimRots;
        private bool lastClipWasDriven;
        private float smoothedLocalVelX;
        private float bodyLeanDeg;
        private float courtWard;
        private float weaponSettleAngle;
        private float weaponSettleVel;
        private int lastWeaponImpulseMoveAge = -1;
        private readonly SF4FacialRig20 facialRig = new();
        private readonly SF4ArticulatedPhysicsRig physicsRig = new();
        private SF4MeshClothDriver meshCloth;
        private bool ragdollArmedForFall;
        private Vector3 pendingCapeShockwaveOrigin;
        private float pendingCapeShockwaveStrength;

        // Stance-Foot World-X Ground Locking (Anti-Ice-Skating IK)
        private bool footLockLActive;
        private bool footLockRActive;
        private float footLockWorldXL;
        private float footLockWorldXR;

        public bool IsPoseInertializing => poseBlendActive;
        public int PoseBlendBoneCount => poseBlendBones != null ? poseBlendBones.Length : 0;
        public int BoundFacialJointCount => facialRig.BoundFacialJointCount;
        public SF4FacialRig20 FacialRig => facialRig;
        public SF4ArticulatedPhysicsRig PhysicsRig => physicsRig;
        public SF4MeshClothDriver MeshCloth => meshCloth;
        public SF4SpringBone SpringBone => springBone;
        public Transform ThighLeftTransform => thighLeftBone;
        public Transform ThighRightTransform => thighRightBone;
        public Transform KneeLeftTransform => kneeLeftBone;
        public Transform KneeRightTransform => kneeRightBone;
        public Transform FootLeftTransform => footLeftBone;
        public Transform FootRightTransform => footRightBone;
        public float PaladinCapeMaxCornerSpread { get; private set; }

        // Xu Xiao Royal White Paladin 2D 3x5 (15-Bone) Multi-Column World-Space Verlet Cloth Sheet
        private const int CapeCols = 3;
        private const int CapeRows = 5;
        private const int CapeNodeCount = CapeCols * CapeRows;
        private GameObject paladinCapeGo;
        private Transform[] paladinCapeBones;
        private Vector3[] paladinCapeNodePos;
        private Vector3[] paladinCapeNodePrevPos;
        private bool paladinCapeHasPrevPos;
        private readonly List<UnityEngine.Object> paladinCapeOwnedAssets = new();

        private static readonly int ImpactFlashProp = Shader.PropertyToID("_ImpactFlash");
        private static readonly int ImpactFlashColorProp = Shader.PropertyToID("_ImpactFlashColor");
        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");
        private static readonly int RimIntensityProp = Shader.PropertyToID("_RimIntensity");
        private static readonly int BladeFinishProp = Shader.PropertyToID("_CourtBladeFinish");
        private static readonly int ParryGlintProp = Shader.PropertyToID("_CourtParryGlint");
        private static readonly int WeaponGlowProp = Shader.PropertyToID("_WeaponGlow");
        private static readonly int WeaponGlowColorProp = Shader.PropertyToID("_WeaponGlowColor");
        private static readonly int VeinPulseProp = Shader.PropertyToID("_VeinPulse");

        public Transform LeftHandTransform => handLeftBone != null ? handLeftBone : spineBone;
public Transform RightWeaponTransform => weaponBaseBone != null ? weaponBaseBone : (forearmRightBone != null ? forearmRightBone : ChestTransform);
        public Transform ChestTransform => chestBone != null ? chestBone : spineBone;
        public Transform PelvisTransform => pelvisBone;
        public Transform HeadTransform => headBone;
        public SkinnedMeshRenderer PrimaryBodySkinnedMesh { get; private set; }
        public GameObject PaladinCapeObject => paladinCapeGo;
        public float BaseGroundModelY => groundModelBaseY;
        public SF4BladeRibbonTrail ActiveBladeTrail => bladeTrail;
        public bool IsHeadgearWorn => headgearRig != null ? headgearRig.IsWorn : pendingHeadgearWorn;
        public SF4HeadgearRig HeadgearRig => headgearRig;
        public SF4HumanoidMocapDriver HumanoidMocapDriver => humanoidDriver;

        public void SetHeadgearVisible(bool worn, bool instant = false)
        {
            pendingHeadgearWorn = worn;
            headgearRig?.SetWorn(worn, instant);
        }

        public void Initialize(
            HeroId hero,
            int sideIndex,
            GameObject loadedModel,
            Animation importedAnimation,
            AnimationClip[] extraClips,
            HeroRigMetadata rigMeta = null)
        {
            Hero = hero;
            SideIndex = sideIndex;
            savedRigMeta = rigMeta;
            wuDisplay = hero == HeroId.WuYong && rigMeta?.wuView != null
                ? new WuDisplayPose(loadedModel.transform, rigMeta.wuView) : null;
            // 1.5x HP pool: longer, more tactical rounds (no more 3-combo deaths) while ultimates stay ~17-20% of a bar.
            BaseMaxHealth = hero switch
            {
                HeroId.XuXiao => 8700,
                HeroId.WuYong => 8100,
                HeroId.SunDeng => 7700,
                _ => 7500
            };
            MaxHealth = BaseMaxHealth;
            Health = MaxHealth;
            Facing = sideIndex == 0 ? 1f : -1f;
            facingYawOffsetDeg = rigMeta != null ? rigMeta.facingYawOffsetDeg : 0f;
            transform.rotation = Quaternion.Euler(0f, (Facing >= 0f ? 90f : -90f) + facingYawOffsetDeg, 0f);
            SnapSimPosition(transform.position);

            baseModelGo = loadedModel;
            modelRoot = loadedModel.transform;
            if (modelRoot.parent != transform)
            {
                modelRoot.SetParent(transform, false);
            }

            RegisterAnimationsInto(loadedModel, importedAnimation, extraClips, out baseLegacyAnim, baseClipLookup);
            legacyAnim = baseLegacyAnim;
            clipLookup = baseClipLookup;
            clipTiming = baseClipTiming;

            baseRigCache = BuildFormRigCache(loadedModel, isBeast: false);
            ApplyFormRigCache(baseRigCache);

            BuildContactShadowDisc();
            bladeTrail?.Dispose();
            bladeTrail = new SF4BladeRibbonTrail(transform.parent != null ? transform.parent : transform, $"SF4_BladeTrail_{sideIndex}");
            leftBladeTrail?.Dispose();
            leftBladeTrail = Hero == HeroId.LiuQuanwei
                ? new SF4BladeRibbonTrail(transform.parent != null ? transform.parent : transform, $"SF4_LeftBladeTrail_{sideIndex}")
                : null;
            BuildTelegraphGlint();

            springBone = gameObject.GetComponent<SF4SpringBone>() ?? gameObject.AddComponent<SF4SpringBone>();
            baseRigCache.springJoints = SF4SpringBone.BuildJointList(modelRoot);
            springBone.UseCachedJoints(baseRigCache.springJoints);
            meshCloth = gameObject.GetComponent<SF4MeshClothDriver>() ?? gameObject.AddComponent<SF4MeshClothDriver>();
            facialRig.Bind(modelRoot, sideIndex);

            // Auto-bind Unity Humanoid optical mocap driver if a Zero-Dollar Humanoid pack prefab is loaded.
            Animator humanAnim = loadedModel.GetComponentInChildren<Animator>(true);
            if (humanAnim != null && humanAnim.isHuman && humanAnim.runtimeAnimatorController != null)
            {
                humanoidDriver = gameObject.GetComponent<SF4HumanoidMocapDriver>() ?? gameObject.AddComponent<SF4HumanoidMocapDriver>();
                humanoidDriver.Bind(humanAnim, hero, sideIndex, floorY: 0f);
            }

            PlayNormalizedClip("idle", fade: 0f, forceRestart: true, loop: true);
            if (legacyAnim != null)
            {
                legacyAnim.Sample();
            }
            AnalyzeCombatClipPeaks(loadedModel, baseLegacyAnim, baseClipTiming);
            PlayNormalizedClip("idle", fade: 0f, forceRestart: true, loop: true);
            if (legacyAnim != null)
            {
                legacyAnim.Sample();
            }
            CaptureRestPoseAndSoleMarkers(loadedModel.transform, baseRigCache);
            ApplyFormRigCache(baseRigCache);
        }

        private bool pendingHeadgearWorn = true;
        private GameObject pendingCc0HeadgearGo;
        private GameObject pendingCc0WeaponGo;

        /// <summary>
        /// Attaches preloaded CC0 1.0 PBR GLB headgear and hero signature weapon (Xu Xiao Heavy Shield,
        /// Liu Quanwei Shadow Greataxe) onto the normalized human rig. Safe to call before or after CaptureGroundedBaseline.
        /// </summary>
        public void AttachPreloadedCc0Gear(GameObject cc0HeadgearGo, GameObject cc0SignatureWeaponGo)
        {
            pendingCc0HeadgearGo = cc0HeadgearGo;
            pendingCc0WeaponGo = cc0SignatureWeaponGo;
            if (headgearRig != null && baseModelGo != null)
            {
                BindHeadgearAndSignatureWeaponNow();
            }
        }

        private void BindHeadgearAndSignatureWeaponNow()
        {
            if (baseModelGo == null) return;
            headgearRig = gameObject.GetComponent<SF4HeadgearRig>() ?? gameObject.AddComponent<SF4HeadgearRig>();
            GameObject hg = pendingCc0HeadgearGo;
            GameObject wp = pendingCc0WeaponGo;
            pendingCc0HeadgearGo = null;
            pendingCc0WeaponGo = null;

            headgearRig.Bind(Hero, baseModelGo.transform, headBone, initiallyWorn: pendingHeadgearWorn, preloadedCc0Headgear: hg);

            if (wp != null)
            {
                Transform handR = null;
                foreach (Transform t in baseModelGo.transform.GetComponentsInChildren<Transform>(true))
                {
                    string n = t.name.ToLowerInvariant();
                    if (n == "hand_r" || n == "hand.r" || n == "righthand" || n == "mixamorig:righthand")
                    {
                        handR = t;
                        break;
                    }
                }
                headgearRig.MountSignatureWeapon(
                    Hero,
                    baseModelGo.transform,
                    chestBone,
                    forearmLeftBone,
                    handLeftBone,
                    handR,
                    weaponBaseBone,
                    wp);
            }
        }

        public void CaptureGroundedBaseline(bool isAlternate = false)
        {
            if (isAlternate)
            {
                if (beastModelGo != null)
                {
                    beastGroundModelY = beastModelGo.transform.localPosition.y;
                    beastSavedLocalScale = beastModelGo.transform.localScale;
                    RecalibrateSoleMarkersToFloor(beastModelGo.transform);
                }
                if (IsBeastForm) groundModelBaseY = beastGroundModelY;
            }
            else
            {
                if (baseModelGo != null)
                {
                    baseGroundModelY = baseModelGo.transform.localPosition.y;
                    RecalibrateSoleMarkersToFloor(baseModelGo.transform);
                    if (Hero == HeroId.XuXiao && paladinCapeGo == null)
                    {
                        BuildXuXiaoPaladinCape();
                    }
                    if (meshCloth != null && meshCloth.BoundClothMeshCount == 0)
                    {
                        meshCloth.BindFromModel(baseModelGo.transform, baseRigCache?.renderers);
                        meshCloth.SetBodyColliders(pelvisBone, chestBone, thighLeftBone, thighRightBone);
                        meshCloth.SetFacing(Facing);
                    }
                    // Bind modular toggleable headgear AFTER height normalization & grounding so tall hats/crests/weapons
                    // never distort body height scaling and head bounds match exact final scaled skull geometry.
                    if (headgearRig == null)
                    {
                        BindHeadgearAndSignatureWeaponNow();
                    }
                }
                if (!IsBeastForm) groundModelBaseY = baseGroundModelY;
            }
        }

        private void RecalibrateSoleMarkersToFloor(Transform root)
        {
            if (root == null) return;
            Transform fL = null, fR = null;
            foreach (Transform t in root.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (fL == null && (n == "foot_l" || n == "foot.l" || n == "leftfoot" || n == "mixamorig:leftfoot" || n.Contains("foot_l"))) fL = t;
                if (fR == null && (n == "foot_r" || n == "foot.r" || n == "rightfoot" || n == "mixamorig:rightfoot" || n.Contains("foot_r"))) fR = t;
            }
            float floorY = transform.position.y;
            CalibrateSingleSole(fL, "SF4_Sole_L", floorY);
            CalibrateSingleSole(fR, "SF4_Sole_R", floorY);
        }

        private static void CalibrateSingleSole(Transform foot, string markerName, float floorY)
        {
            if (foot == null) return;
            Transform marker = foot.Find(markerName);
            if (marker == null)
            {
                marker = new GameObject(markerName).transform;
                marker.SetParent(foot, false);
            }
            float drop = Mathf.Clamp(foot.position.y - floorY, 0.02f, 0.22f);
            Vector3 soleWorld = new Vector3(foot.position.x, foot.position.y - drop, foot.position.z);
            marker.localPosition = foot.InverseTransformPoint(soleWorld);
        }

        public void AttachAlternateForm(GameObject altModel, Animation altAnimation, AnimationClip[] altClips)
        {
            if (altModel == null) return;
            beastModelGo = altModel;
            if (beastModelGo.transform.parent != transform)
            {
                beastModelGo.transform.SetParent(transform, false);
            }
            RegisterAnimationsInto(beastModelGo, altAnimation, altClips, out beastLegacyAnim, beastClipLookup);
            beastGroundModelY = beastModelGo.transform.localPosition.y;
            beastSavedLocalScale = beastModelGo.transform.localScale;

            // Pre-cache all Beast rig sockets, materials, rest poses, combat peaks & SpringBone joints at load time (0-GC mid-fight swap!)
            var prevRoot = modelRoot;
            var prevAnim = legacyAnim;
            var prevLookup = clipLookup;
            var prevTiming = clipTiming;
            bool prevBeast = IsBeastForm;
            IsBeastForm = true;
            beastRigCache = BuildFormRigCache(beastModelGo, isBeast: true);
            ApplyFormRigCache(beastRigCache);
            if (springBone != null)
            {
                beastRigCache.springJoints = SF4SpringBone.BuildJointList(beastModelGo.transform);
            }
            AnalyzeCombatClipPeaks(beastModelGo, beastLegacyAnim, beastClipTiming);
            if (beastLegacyAnim != null && beastClipLookup.TryGetValue("idle", out string idleName))
            {
                beastLegacyAnim.Play(idleName, PlayMode.StopAll);
                beastLegacyAnim.Sample();
            }
            CaptureRestPoseAndSoleMarkers(beastModelGo.transform, beastRigCache);

            beastModelGo.SetActive(false);
            IsBeastForm = prevBeast;
            modelRoot = prevRoot;
            legacyAnim = prevAnim;
            clipLookup = prevLookup;
            clipTiming = prevTiming;
            if (baseRigCache != null)
            {
                ApplyFormRigCache(baseRigCache);
                springBone?.UseCachedJoints(baseRigCache.springJoints);
            }
        }

        /// <summary>Temporarily shows Liu Quanwei's preloaded Shadow Beast in-frustum during prewarm to compile Metal PSOs before first transform!</summary>
        public void SetBeastPrewarmVisible(bool active, Camera cam)
        {
            if (beastModelGo == null || IsBeastForm) return;
            if (active)
            {
                Vector3 anchor = cam != null
                    ? cam.transform.position + cam.transform.forward * 4.0f
                    : new Vector3(0f, 1.15f, -1.0f);
                beastModelGo.SetActive(true);
                beastModelGo.transform.position = anchor + new Vector3(-0.08f, -0.05f, 0f);
                beastModelGo.transform.localScale = Vector3.one * 0.015f;
            }
            else
            {
                beastModelGo.transform.localPosition = new Vector3(0f, beastGroundModelY, 0f);
                beastModelGo.transform.localScale = beastSavedLocalScale;
                beastModelGo.SetActive(false);
            }
        }

        public bool TransformToBeastForm()
        {
            if (beastModelGo == null || IsBeastForm) return false;
            IsBeastForm = true;
            if (baseModelGo != null) baseModelGo.SetActive(false);
            beastModelGo.SetActive(true);
            modelRoot = beastModelGo.transform;
            groundModelBaseY = beastGroundModelY;
            modelRoot.localPosition = new Vector3(0f, groundModelBaseY, 0f);
            modelRoot.localRotation = Quaternion.identity;
            modelRoot.localScale = beastSavedLocalScale;
            legacyAnim = beastLegacyAnim;
            clipLookup = beastClipLookup;
            clipTiming = beastClipTiming;
            activeClipName = "";
            desiredLocomotionClip = "";
            ClearPoseInertialization(clearRenderedFlag: true);
            // 0-GC swap using pre-cached Beast rig sockets, unique materials & SpringBone joints!
            if (beastRigCache != null)
            {
                ApplyFormRigCache(beastRigCache);
                springBone?.UseCachedJoints(beastRigCache.springJoints);
            }
            facialRig.Bind(modelRoot, SideIndex);
            headgearRig?.SetHiddenForAlternateForm(true);
            ResetBladeSample();
            PlayNormalizedClip("emperor_transition", fade: 0f, forceRestart: true, loop: false, fallback: "skill2");
            return true;
        }

        public void ResetToBaseForm()
        {
            if (!IsBeastForm) return;
            IsBeastForm = false;
            if (beastModelGo != null) beastModelGo.SetActive(false);
            if (baseModelGo != null) baseModelGo.SetActive(true);
            modelRoot = baseModelGo != null ? baseModelGo.transform : null;
            groundModelBaseY = baseGroundModelY;
            if (modelRoot != null)
            {
                modelRoot.localPosition = new Vector3(0f, groundModelBaseY, 0f);
                modelRoot.localRotation = Quaternion.identity;
            }
            legacyAnim = baseLegacyAnim;
            clipLookup = baseClipLookup;
            clipTiming = baseClipTiming;
            activeClipName = "";
            desiredLocomotionClip = "";
            ClearPoseInertialization(clearRenderedFlag: true);
            if (baseRigCache != null)
            {
                ApplyFormRigCache(baseRigCache);
                springBone?.UseCachedJoints(baseRigCache.springJoints);
            }
            facialRig.Bind(modelRoot, SideIndex);
            headgearRig?.SetHiddenForAlternateForm(false);
            ResetBladeSample();
            PlayNormalizedClip("idle", fade: 0f, forceRestart: true, loop: true);
            if (legacyAnim != null) legacyAnim.Sample();
        }

        public void BindRenderInterpolator(SF4RenderInterpolator interpolator)
        {
            renderInterpolator = interpolator;
            if (renderInterpolator != null && hasSimPos)
            {
                renderInterpolator.PushSimulationSample(simPos, 0f, snapImmediate: true);
            }
        }

        // The attack clips already advance the hips. At point-blank range,
        // give both silhouettes space before grounding the feet. Keep the
        // authoritative roots and weapon sweeps in simulation coordinates.
        private float roomTarget, roomX;
        private float wuStrideX, wuStrideLimit;
        private Vector3 roomLocal;
        internal bool CanGiveGround => !IsGrappleVictim && !introPoseActive && KnockdownTicks == 0 &&
            transform.position.y < .05f && CurrentMove != MoveId.RollForward && CurrentMove != MoveId.RollBack &&
            CurrentMove != MoveId.ThrowForward && CurrentMove != MoveId.ThrowBack;
        // Room is display-only and is removed before each rules tick.
        // The captured hips advance through the whole three-cut sequence.
        // Returning the room between cuts buries the glove in the opponent.
        private float WuStrideTarget()
        {
            if (!UseCourtGuard || wuDisplay == null || MoveStartedAirborne ||
                IsGrappleVictim || introPoseActive || KnockdownTicks > 0) return 0f;
            // The defender can leave the floor before the attacker's last
            // stop frame. Losing the ground pair must not move a planted hand.
            if (CurrentMove == MoveId.Finisher && MoveConnected && MoveAge <= 18 &&
                wuStrideX * Facing < 0f) return wuStrideX;
            if (wuStrideLimit == 0f) return 0f;
            const float chainRoom = .27f;
            switch (CurrentMove)
            {
                case MoveId.Heavy:
                    // At close range the planted lunge takes the hilt into
                    // the defender's thigh before the blade arrives. Absorb
                    // the final part of that stride before foot IK. Keep the
                    // display planted through impact, then release the step.
                    float sink = Mathf.SmoothStep(0f, 1f, MoveAge / 16f);
                    float rise = Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(26f, 46f, MoveAge));
                    return wuStrideLimit * .41f * sink * rise;
                case MoveId.WeaponForward:
                    return wuStrideLimit * .235f * Mathf.SmoothStep(0f, 1f, MoveAge / 12f) *
                           Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(16f, 36f, MoveAge));
                case MoveId.Jab:
                    // The presentation step already advances the lead foot.
                    // Keep the glove outside the other fighter at close range.
                    if (UseStepCut)
                    {
                        float plant = Mathf.SmoothStep(0f, 1f, MoveAge / 7f);
                        float exit = Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(14f, 29f, MoveAge));
                        float close = Mathf.InverseLerp(.084f, .115f, Mathf.Abs(roomTarget));
                        float room = (.18f + .115f * close) * plant * exit;
                        if (MoveConnected && QueuedNextCombo)
                            room = Mathf.Lerp(room, chainRoom, Mathf.InverseLerp(12f, 18f, MoveAge));
                        return wuStrideLimit * room;
                    }
                    // Only make room after a confirmed hit with a queued link.
                    if (!MoveConnected || !QueuedNextCombo) return 0f;
                    return wuStrideLimit * chainRoom *
                           Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(11f, 18f, MoveAge));
                case MoveId.Cross:
                    float enter = Mathf.SmoothStep(0f, 1f, (MoveAge + 5f) / 8f);
                    float leave = QueuedNextCombo ? 0f : Mathf.InverseLerp(17f, 25f, MoveAge);
                    // Absorb the last 45 mm of a close step through the
                    // stance, so the wrist stays outside the sleeve. Return
                    // to the inherited spacing before the third cut begins.
                    float checkStep = Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(6f, 11f, MoveAge))
                                    * Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(12f, 18f, MoveAge));
                    return wuStrideLimit * (chainRoom + .045f * checkStep) * enter *
                           Mathf.SmoothStep(1f, 0f, leave);
                case MoveId.Finisher:
                    // Inherit only the room already present on the same side.
                    // No extra step on a standalone finisher or a facing change.
                    if (wuStrideX * wuStrideLimit <= 0f) return 0f;
                    float retained = Mathf.Abs(wuStrideLimit) * chainRoom *
                        Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(18f, 32f, MoveAge));
                    return Mathf.Sign(wuStrideX) * Mathf.Min(Mathf.Abs(wuStrideX), retained);
                default:
                    return 0f;
            }
        }

        // Two simultaneous, grounded cuts can be heading for different heights.
        // Shorten the last step and intercept the opposing steel before the
        // authored follow-through. Never move a weapon off its grip socket.
        private float meetTarget, meetSpace, meetWeight, meetAngle, meetX, meetHeight;
        private float passingLead, passingYaw, plantedRoom, releaseTime;
        private bool xuRecovering;
        private Transform meetingArm;
        private Quaternion sourceArm, resultArm;

        // A settled two-handed guard arrests the long cut considerably further
        // out than a body hit. Keep the extra step in roomLocal so it is gone
        // before every collision sweep. No preparation on a last-second parry.
        private Vector3 wardRoom, wardTarget;
        private bool wardApproach, wardPoseReady, wardTouch;
        private float wardLift, wardExit, wardYaw, wardYawTarget, wardBank, wardLead;
        private Transform wardForearm;
        private Quaternion sourceForearm, resultForearm;
        private SF4FighterController wardPartner;
        private Vector3 wardPoint;

        // A stopped long cut is caught over the right boot. The rear foot
        // gathers first, then takes the load while the lead foot steps out.
        // Keep these poses out of the hit volumes and the next animation blend.
        private struct GuardLeg
        {
            Transform hip, knee, boot, toe;
            Quaternion h, k, b, t, shownH, shownK, shownB, shownT;

            public void Save(Transform upper, Transform lower, Transform foot, Transform tip)
            {
                hip = upper; knee = lower; boot = foot; toe = tip;
                h = upper.localRotation; k = lower.localRotation; b = foot.localRotation;
                if (toe != null) t = toe.localRotation;
            }

            public void Finish()
            {
                shownH = hip.localRotation; shownK = knee.localRotation; shownB = boot.localRotation;
                if (toe != null) shownT = toe.localRotation;
            }

            // Locomotion is blended from clean clips. Carry only the displayed
            // legs into a step, a block or a grounded opening cut. Never
            // capture the weapon or arms for this handoff.
            Quaternion thighWorld, kneeLocal, ankleWorld, toeLocal;
            Vector3 planted, last;
            public void Hold()
            {
                planted = last = boot.position;
                thighWorld = hip.rotation;
                kneeLocal = shownK;
                ankleWorld = boot.rotation;
                toeLocal = shownT;
            }

            public void Release(float age, float tick, Transform sole, bool left, float facing)
            {
                // A large hip turn can move an ankle by 36 cm in one draw,
                // even if every local quaternion is smoothly interpolated.
                // Aim for the incoming stance in world space, then solve from
                // the moving hip. Keep time for the forward boot to clear.
                float weight = 1f - EaseStep(age,0f,9f);
                Vector3 source = boot.position;
                Vector3 target = Vector3.Lerp(source,planted,weight);
                Quaternion incoming = boot.rotation;
                hip.rotation = Quaternion.Slerp(hip.rotation,thighWorld,weight);
                knee.localRotation = Quaternion.Slerp(knee.localRotation,kneeLocal,weight);
                boot.rotation = Quaternion.Slerp(incoming,ankleWorld,weight);
                toe.localRotation = Quaternion.Slerp(toe.localRotation,toeLocal,weight);
                float height = .003f - BootBottom(boot,toe,left);
                float clearance = left ? .047f * StepHeight(age,0f,9f) : 0f;
                target.y = Mathf.Max(target.y, Mathf.Lerp(height + clearance, source.y, EaseStep(age,7f,10f)));
                target = Vector3.MoveTowards(last,target,.109f*tick);
                Vector3 delta = target - boot.position;
                SolveTwoBoneLegIK(hip,knee,boot,sole,delta.x,sole.position.y+delta.y,1f,
                    Vector3.right*facing,delta.z,true);
                last = boot.position;
                Finish();
            }

            // The pelvis can keep turning after we solve the handoff. Keep
            // the incoming boot position, orientation and knee bend plane.
            public void Replant(Quaternion upper, Transform sole, float facing)
            {
                hip.rotation = upper;
                Vector3 delta = last - boot.position;
                SolveTwoBoneLegIK(hip,knee,boot,sole,delta.x,sole.position.y + delta.y,1f,
                    Vector3.right*facing,delta.z,true);
                last = boot.position;
                Finish();
            }

            static void Undo(Transform bone, Quaternion shown, Quaternion source)
            {
                if (bone != null && Mathf.Abs(Quaternion.Dot(bone.localRotation,shown)) > .999999f)
                    bone.localRotation = source;
            }

            public void Restore()
            {
                if (hip == null) return;
                Undo(hip,shownH,h); Undo(knee,shownK,k); Undo(boot,shownB,b); Undo(toe,shownT,t);
                hip = knee = boot = toe = null;
            }
        }

        private GuardLeg wardRear, wardLeadLeg;
        private Vector3 wardRearStart, wardLeadStart;
        private float wardStepFacing, wardStepClock, wardHandoff;
        private Transform wardToe, wardRearToe;
        private Quaternion wardRearLevel, wardRearToeLevel;

        private void StepThroughGuard()
        {
            int age = MoveAge;
            bool cutting = CurrentMove == MoveId.Heavy && wardApproach && HeavyMetGuard &&
                age >= 22 && !MoveStartedAirborne;
            bool chaining = CurrentMove == MoveId.Jab && !RiposteArmed && !CourtReply;
            bool grounded = (CurrentMove == MoveId.None || chaining) &&
                !IsCrouching && StunTicks == 0 && DizzyTicks == 0 &&
                CanGiveGround && !IsDefeatedNow && !MoveStartedAirborne && UseCourtGuard;
            bool finishing = grounded && wardStepClock >= 55f && wardStepFacing * Facing > 0f;
            if (Hero != HeroId.WuYong || wuDisplay == null || (!cutting && !finishing) ||
                wuDisplay.SwordArm == null || pelvisBone == null || spineBone == null ||
                thighLeftBone == null || kneeLeftBone == null || footLeftBone == null ||
                thighRightBone == null || kneeRightBone == null || footRightBone == null ||
                soleLeftMarker == null || soleRightMarker == null)
            {
                wardStepFacing = wardHandoff = 0f;
                return;
            }

            if (cutting && age == 22 && wardPartner != null && wardStepFacing == 0f)
            {
                wardToe = footRightBone.Find("toe_r");
                wardRearToe = footLeftBone.Find("toe_l");
                if (wardToe == null || wardRearToe == null) return;
                wardRearLevel = footLeftBone.rotation;
                wardRearToeLevel = wardRearToe.localRotation;
                wardStepFacing = Facing;
                wardHandoff = 0f;
                wardStepClock = 22f;
                wardRearStart = footLeftBone.position;
                wardLeadStart = footRightBone.position;
            }
            if (wardStepFacing == 0f || wardStepFacing*Facing <= 0f || wardToe == null || wardRearToe == null)
            {
                wardStepFacing = 0f;
                return;
            }

            // Follow the move clock, including its pause. Draw intermediate
            // samples on fast displays without advancing into the next step.
            if (cutting && age > 22)
                wardStepClock = Mathf.Clamp(wardStepClock + 60f*lastScaledDt,age-.65f,age+.5f);
            bool yieldLegs = finishing && (wardHandoff > 0f || chaining || IsGuarding || desiredLocomotionClip != "idle");
            // Do not start a fresh handoff on an input made long after the
            // turn ended. Ordinary idle entries retain their existing timing.
            if (yieldLegs && wardStepClock >= 84f && wardHandoff <= 0f)
            {
                wardStepFacing = 0f;
                return;
            }
            // A rival's next command cancels the shared blade pass. It must
            // not cancel Wu's own weight transfer. Keep a separate draw clock.
            float tick = 60f * Mathf.Clamp(lastVisualDt,0f,.034f);
            if (finishing)
                wardStepClock = wardExit > 0f ? wardExit :
                    Mathf.Min(84f,Mathf.Max(65f,wardStepClock) + tick);
            float phase = wardStepClock;
            if (yieldLegs)
            {
                wardHandoff += tick;
                if (wardHandoff >= 12f)
                {
                    wardStepFacing = wardHandoff = 0f;
                    return;
                }
            }
            wardRear.Save(thighLeftBone,kneeLeftBone,footLeftBone,wardRearToe);
            wardLeadLeg.Save(thighRightBone,kneeRightBone,footRightBone,wardToe);
            if (yieldLegs)
            {
                wardRear.Release(wardHandoff,tick,soleLeftMarker,true,wardStepFacing);
                wardLeadLeg.Release(wardHandoff,tick,soleRightMarker,false,wardStepFacing);
                // Abruptly dropping the outgoing yaw moves the shoulder by a
                // hand span on the first draw, especially at high refresh.
                if (desiredLocomotionClip == "backstep" && wardHandoff < 6f
#if UNITY_EDITOR
                    && !SkipRetreatGuideForTest
#endif
                    )
                {
                    Quaternion left = thighLeftBone.rotation, right = thighRightBone.rotation;
                    float angle = GuardTurn(phase) * (1f - EaseStep(wardHandoff,0f,6f));
                    wuDisplay.TurnAfterBind(pelvisBone,spineBone,angle,0f);
                    wardRear.Replant(left,soleLeftMarker,wardStepFacing);
                    wardLeadLeg.Replant(right,soleRightMarker,wardStepFacing);
                }
                return;
            }
            if (phase < 56f)
            {
                float lean = EaseStep(phase,22f,32f) * Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(33f,42f,phase));
                StepGuardBoot(true, phase, 22f, 32f, .857f, .084f, .068f, 44f, 53f, 0f);
                StepGuardBoot(false, phase, 32f, 44f, .665f, .082f, .066f, 48f, 56f, lean);
            }
            if (cutting && age >= 54) wuDisplay.SaveBindExit();
            if (phase > 48f) RecoverGuardStance(phase, finishing);
            wardRear.Finish();
            wardLeadLeg.Finish();
            if (phase >= 54f)
            {
                wardRear.Hold();
                wardLeadLeg.Hold();
            }
        }

        private void StepGuardBoot(bool rear, float phase, float start, float land, float stride,
            float lateral, float lift, float release, float end, float lean)
        {
            float weight = Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(release,end,phase));
            if (weight <= 0f) return;
            var hip = rear ? thighLeftBone : thighRightBone;
            var knee = rear ? kneeLeftBone : kneeRightBone;
            var boot = rear ? footLeftBone : footRightBone;
            var sole = rear ? soleLeftMarker : soleRightMarker;
            float time = Mathf.InverseLerp(start,land,phase);
            float bow = 4f*time*(1f-time);
            Vector3 target = (rear ? wardRearStart : wardLeadStart) +
                new Vector3(stride,0f,lateral) * (wardStepFacing * Mathf.SmoothStep(0f,1f,time));

            if (rear)
            {
                // Keep the whole sole grounded while it supports the other
                // leg. A locked ankle alone lets the animated heel peel off.
                float planted = Mathf.SmoothStep(0f,1f,time)*weight;
                boot.rotation = Quaternion.Slerp(boot.rotation,wardRearLevel,planted);
                wardRearToe.localRotation = Quaternion.Slerp(wardRearToe.localRotation,wardRearToeLevel,planted);
            }
            // Sample the counter and forefoot on Wu's asymmetric boots. The
            // ordinary ankle marker misses the low edge as the sole banks.
            float bottom = rear ? Mathf.Min(
                boot.TransformVector(new Vector3(.04094f,-.12602f,.16564f)).y,
                boot.TransformVector(new Vector3(.03546f,-.12090f,.22711f)).y) :
                Mathf.Min(boot.TransformVector(new Vector3(.00801f,.12772f,.06340f)).y,
                    boot.TransformVector(new Vector3(-.02968f,.12609f,.06603f)).y);
            target.y = .003f - bottom + lift*bow*bow;
            if (lean > 0f)
            {
                // Roll on the ball, leaving the toes level while the shin
                // moves past the ankle. The pivot lies 198 mm ahead of it.
                Vector3 forward = Vector3.ProjectOnPlane(wardToe.position-boot.position,Vector3.up).normalized;
                Quaternion toeWorld = wardToe.rotation;
                Quaternion roll = Quaternion.AngleAxis(22f*lean,Vector3.Cross(Vector3.up,forward));
                Vector3 pivot = .198f*forward - .136f*Vector3.up;
                target += pivot - roll*pivot;
                target.y -= .0075f * Mathf.SmoothStep(0f,1f,lean/.12f) * (1f-lean);
                boot.rotation = roll*boot.rotation;
                wardToe.rotation = toeWorld;
            }
            Vector3 delta = (target-boot.position)*weight;
            SolveTwoBoneLegIK(hip,knee,boot,sole,delta.x,sole.position.y+delta.y,1f,
                Vector3.right*wardStepFacing,delta.z,true);
        }

        private static float EaseStep(float t, float start, float land)
        {
            return Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(start, land, t));
        }

        private static float StepHeight(float t, float start, float land)
        {
            float u = Mathf.InverseLerp(start, land, t);
            float arch = 4f * u * (1f - u);
            return arch * arch;
        }

        private float GuardTurn(float phase)
        {
            Vector3 hips = (thighRightBone.position - thighLeftBone.position) * wardStepFacing;
            float heading = Mathf.Lerp(15f, 164f, EaseStep(phase, 59f, 78f));
            float change = Mathf.DeltaAngle(Mathf.Atan2(-hips.z, hips.x) * Mathf.Rad2Deg, heading);
            return Mathf.Clamp(change,-43f,43f);
        }

        // The closing pose has the right leg forward. Idle has the left
        // leg forward. Blending the two poses rotates both boots in a single
        // arc. Turn on successive supports, starting under the raised point.
        private void RecoverGuardStance(float phase, bool settling)
        {
            Vector3 leftAnkle = footLeftBone.position;
            Vector3 rightAnkle = footRightBone.position;
            float on = EaseStep(phase, 48f, 53f);
            // At 84 the idle clip owns the whole pose except sole height.
            // Keep the boot geometry above the floor until an input takes over.
            float steer = on * (1f - EaseStep(phase, 81f, 84f));
            float shift = EaseStep(phase, 48f, 56f);
            float gather = EaseStep(phase, 56f, 67f);
            float pivot = EaseStep(phase, 67f, 74f);
            float stride = EaseStep(phase, 74f, 84f);
            float turn = EaseStep(phase, 56f, 60f) * (1f - EaseStep(phase, 79f, 83f));
            if (turn > 0f)
            {
                float carry = settling ? 1f - EaseStep(phase, 65f, 69.5f) : 0f;
                wuDisplay.TurnAfterBind(pelvisBone, spineBone, turn * GuardTurn(phase), carry);
            }

            // Metres from the settled stance. Keep the depth offset during
            // the pass so the boots do not collide as they exchange leads.
            float gatherLift = StepHeight(phase, 56f, 67f);
            float pivotLift = StepHeight(phase, 67f, 74f);
            ReturnGuardBoot(true, leftAnkle, on, steer,
                -1.10f + .885f * gather + .598f * stride,
                .204f + .067f * gatherLift - .095f * stride,
                .083f * gatherLift + .051f * StepHeight(phase, 74f, 84f),
                -124f + 93f * gather + 24f * pivot + 44f * stride);
            ReturnGuardBoot(false, rightAnkle, on, steer,
                -.13f - .071f * shift - .212f * pivot,
                .247f - .372f * shift + .158f * pivot - .15f * pivotLift,
                .062f * StepHeight(phase, 48f, 56f) + .085f * pivotLift,
                -40f + 47f * shift + 11f * gather + 107f * EaseStep(phase, 67f, 75f));
        }

        private void ReturnGuardBoot(bool left, Vector3 source, float weight, float steer,
            float along, float depth, float lift, float heading)
        {
            Transform hip = left ? thighLeftBone : thighRightBone;
            Transform knee = left ? kneeLeftBone : kneeRightBone;
            Transform boot = left ? footLeftBone : footRightBone;
            Transform toe = left ? wardRearToe : wardToe;
            Transform sole = left ? soleLeftMarker : soleRightMarker;
            Vector3 line = (toe.position - boot.position) * wardStepFacing;
            float angle = Mathf.DeltaAngle(Mathf.Atan2(-line.z, line.x) * Mathf.Rad2Deg, heading);
            // Steer the entire leg before solving reach, keeping the original
            // knee plane and the boot together through the turn.
            hip.rotation = Quaternion.AngleAxis(steer * Mathf.Clamp(angle, -54f, 54f), Vector3.up) * hip.rotation;
            float bottom = BootBottom(boot,toe,left);
            Vector3 center = transform.position + Vector3.right * roomX;
            Vector3 target = Vector3.Lerp(source, center + new Vector3(along,0f,depth) * wardStepFacing, steer);
            target.y = Mathf.Lerp(source.y, .004f - bottom + lift, weight);
            Vector3 delta = target - boot.position;
            SolveTwoBoneLegIK(hip,knee,boot,sole,delta.x,sole.position.y+delta.y,1f,
                Vector3.right * wardStepFacing,delta.z,true);
        }

        private static float BootBottom(Transform boot, Transform toe, bool left)
        {
            float sign = left ? 1f : -1f;
            float heel = Mathf.Min(Mathf.Min(
                boot.TransformVector(sign * new Vector3(.04094f,-.12602f,.16564f)).y,
                boot.TransformVector(sign * new Vector3(.02969f,-.12609f,-.06605f)).y),
                boot.TransformVector(sign * new Vector3(.04287f,-.12602f,-.04910f)).y);
            float ball = Mathf.Min(Mathf.Min(
                toe.TransformVector(sign * new Vector3(-.00490f,-.02496f,.04492f)).y,
                toe.TransformVector(sign * new Vector3(.04782f,-.02145f,.04657f)).y),
                toe.TransformVector(sign * new Vector3(-.01044f,-.02916f,-.01581f)).y);
            return Mathf.Min(heel, ball + toe.position.y - boot.position.y);
        }

        private void PrepareGuardPass(SF4FighterController other, bool free)
        {
            wardPoseReady = wardTouch = false;
            wardPartner = null;
            wardTarget = Vector3.zero;
            wardLift = wardYawTarget = wardBank = wardLead = 0f;
            bool cutting = Hero == HeroId.WuYong;
            var wu = cutting ? this : other;
            var guard = cutting ? other : this;
            Vector3 delta = guard.transform.position - wu.transform.position;
            bool returning = wardExit > 0f && wu.CurrentMove == MoveId.None &&
                !wu.IsGuarding && !wu.IsCrouching && guard.CurrentMove == MoveId.None;
            if (!free || wu.Hero != HeroId.WuYong || guard.Hero != HeroId.XuXiao ||
                (!returning && (wu.CurrentMove != MoveId.Heavy || wu.MoveStartedAirborne ||
                    wu.RiposteArmed || wu.CourtReply)) || wu.StunTicks > 0 || wu.DizzyTicks > 0 ||
                delta.x*wu.Facing <= 0f || wu.Facing*guard.Facing >= 0f)
            {
                wardExit = 0f;
                wardApproach = false;
                return;
            }

            int age = wu.MoveAge;
            if (!returning)
            {
                if (age <= 16)
                    wardApproach = guard.IsGuarding && guard.ParryWindowTicks == 0 &&
                        guard.CatchTicks == 0 && guard.CurrentMove == MoveId.None;
                if ((!wu.MoveConnected && !guard.IsGuarding) || (wu.MoveConnected && !wu.HeavyMetGuard))
                    wardApproach = false;
                wardExit = wardApproach && age >= 48 && wu.HeavyMetGuard ? 65f : 0f;
                if (!wardApproach) return;
            }
            else
            {
                // The move ends at 65, but the planted foot and blade have yet
                // to settle. Use elapsed display time only after the rules exit.
                wardApproach = false;
                wardExit = Mathf.Min(84f,wardExit + 60f*Mathf.Min(.034f,lastVisualDt));
            }

            float range = Mathf.Abs(delta.x);
            float phase = returning ? wardExit : age;
            float enter = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(4f,19f,phase));
            float close = Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(1.84f,2.14f,range));
            float settle = Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(65f,84f,phase));
            // Stay on the outside through the low pass. Step back into the
            // fighting plane while the returning blade is above eye level.
            float clear = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(28f,43f,phase));
            float pass = .30f + .24f*clear + .115f*Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(18f,22f,phase));
            float outside = Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(53f,62f,phase));
            // Make room for the tip to clear the far end of the guard
            // before crossing back to the camera side.
            float stepBack = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(43f,53f,phase)) *
                Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(58f,66f,phase));
            float space = Mathf.Clamp(2.14f-range,0f,1.26f) + .42f*stepBack;
            float share = cutting ? -.46f : .54f;
            wardTarget = new Vector3(wu.Facing*space*settle,0f,(-wu.Facing*pass-delta.z)*outside) *
                (share*enter*close);
            if (cutting)
            {
                float up = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(16f,22f,phase));
                float down = Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(22f,26f,phase));
                float rebound = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(22f,26f,phase)) *
                    Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(26f,31f,phase));
                float returnArc = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(48f,55f,phase)) *
                    Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(58f,80f,phase));
                float crest = Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(49f,55f,phase)) *
                    Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(58f,63f,phase));
                wardLift = (7f*up*down + 5f*rebound + 18f*returnArc + 14f*crest) * Facing * close;
                // Expose the cutting edge through the elbow, without changing
                // the wrist, grip or elbow lengths. Keep the approaching flat
                // on the same side of the sword through the first rebound.
                wardBank = close * Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(17f,22f,phase)) *
                    Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(22f,29f,phase));
                if (phase < 22f)
                    wardLead = 3.2f * close * Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(19f,21f,phase));
                else if (phase > 22f)
                    wardLead = 1.35f * close * Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(24f,26f,phase));

                // At very close range carry the edge alongside the opponent
                // instead of pointing through him after the feet have closed.
                wardYawTarget = 17f * Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(67f,77f,phase)) *
                    Mathf.SmoothStep(1f,0f,Mathf.InverseLerp(1.02f,1.65f,range));
            }
            if (!returning && wu.HeavyMetGuard && age == 22 && close > .9f)
                wardPartner = other;
        }

        // Both pivots aim down the same radius to the distal edge. Neither
        // rotation displaces that point. The whole forearm, hand and weapon
        // stay rigid together while the elbow opens into the catch.
        private static readonly Vector3 WardEdge = new Vector3(-.149f,-.00333f,-1.405f);

        private void BankGuardEdge()
        {
            if (wardBank <= 0f || meetingArm == null || wuDisplay?.blade == null ||
                wuDisplay.SwordForearm == null) return;
            Vector3 edge = wuDisplay.blade.TransformPoint(WardEdge);
            wardForearm = wuDisplay.SwordForearm;
            sourceForearm = wardForearm.localRotation;
            ApplyWorldDeltaRotation(wardForearm,8f*wardBank,edge-wardForearm.position);
            resultForearm = wardForearm.localRotation;
            ApplyWorldDeltaRotation(meetingArm,7f*wardBank,edge-meetingArm.position);
            ApplyWorldDeltaRotation(meetingArm,-wardLead,Vector3.up);
            resultArm = meetingArm.localRotation;
        }

        // Either fighter can be rendered first. Resolve once from both finished
        // poses, after foot IK and before the impact is drawn. The guard is
        // rigid in both hands. Move only the cutting arm on its shoulder radius.
        private void FinishGuardPass()
        {
            wardPoseReady = true;
            if (wardPartner == null || !wardPartner.wardPoseReady || wardPartner.wardPartner != this) return;
            var wu = Hero == HeroId.WuYong ? this : wardPartner;
            var guard = wu == this ? wardPartner : this;
            if (wu.meetingArm == null || wu.wuDisplay?.blade == null) return;
            guard.SampleDisplayBlade(out var heel,out var tip);
            Vector3 shaft = tip-heel;
            float length = shaft.magnitude;
            if (length < .35f) return;
            // Measured on the sharpened curve, about 90% out to the point.
            // The straight marker chord is several centimetres off the edge.
            var blade = wu.wuDisplay.blade;
            Vector3 pivot = wu.meetingArm.position;
            Vector3 radius = blade.TransformPoint(WardEdge)-pivot;
            Vector3 tangent = blade.TransformDirection(new Vector3(-.4f,0f,-1f));
            Vector3 axis = shaft/length;
            Vector3 normal = Vector3.zero;
            Quaternion fit = Quaternion.identity;
            // The measured blade faces meet off the centreline. Re-evaluate
            // the common normal after turning the shoulder, including during
            // hit-stop recoil. Only commit once the fitted pose is valid.
            for (int pass = 0; pass < 3; ++pass)
            {
                normal = Vector3.Cross(fit*tangent,axis).normalized;
                if (normal.sqrMagnitude < .5f) return;
                Vector3 offset = heel + .0115f*normal - pivot;
                float along = Vector3.Dot(offset,axis);
                float square = along*along + radius.sqrMagnitude - offset.sqrMagnitude;
                if (square < 0f) return;
                float slide = -along-Mathf.Sqrt(square);
                if (slide < length*.14f || slide > length*.51f) return;
                fit = Quaternion.FromToRotation(radius,offset+axis*slide);
            }
            if (Quaternion.Angle(Quaternion.identity,fit)>10f) return;
            wu.meetingArm.rotation = fit * wu.meetingArm.rotation;
            wu.resultArm = wu.meetingArm.localRotation;
            // Place the spark between the honed edge and the guard's near
            // bevel, a little further out than the axis crossing.
            wu.wardPoint = blade.TransformPoint(new Vector3(-.1551f,-.00333f,-1.4221f)) - .0008f*normal;
            wu.wardTouch = true;
        }

        internal bool TryGuardPoint(out Vector3 point)
        {
            point = wardPoint;
            return wardTouch && HeavyMetGuard && CurrentMove == MoveId.Heavy;
        }

        internal void PrepareBladeMeeting(SF4FighterController other, bool free, bool sharedStop)
        {
            PrepareGuardPass(other,free);
            if (!free || StunTicks <= 0 || CurrentMove != MoveId.None)
                xuRecovering = false;
            passingLead = passingYaw = 0f;
            if (sharedStop && free && (CourtBladeRecoil || other.CourtBladeRecoil) && meetWeight > 0f)
            {
                xuRecovering = Hero == HeroId.XuXiao && other.CourtBladeRecoil;
                plantedRoom = meetSpace;
                releaseTime = 0f;
                meetWeight = 1f;
                return;
            }
            meetTarget = meetWeight = 0f;
            if (!free || MoveStartedAirborne || other.MoveStartedAirborne || MoveConnected || other.MoveConnected ||
                (CurrentMove != MoveId.Heavy && other.CurrentMove != MoveId.Heavy)) return;
            // Only this pair uses the low passing lunge against a high cut.
            if (!((Hero == HeroId.WuYong && other.Hero == HeroId.XuXiao) ||
                  (Hero == HeroId.XuXiao && other.Hero == HeroId.WuYong))) return;
            MoveId response = CurrentMove == MoveId.Heavy ? other.CurrentMove : CurrentMove;
            if (response != MoveId.Jab && response != MoveId.Cross && response != MoveId.Heavy) return;
            float dx = other.transform.position.x - transform.position.x;
            if (dx * Facing <= 0f || dx * other.Facing >= 0f || Mathf.Abs(dx) > 1.72f) return;
            int a = SF4HeroCatalog.FrameData(Hero, CurrentMove, IsBeastForm, MoveChargeTicks).startup - MoveAge;
            int b = SF4HeroCatalog.FrameData(other.Hero, other.CurrentMove, other.IsBeastForm, other.MoveChargeTicks).startup - other.MoveAge;
            if (a != b || a <= 0 || a > 12) return;
            bool lowPass = Hero == HeroId.XuXiao && CurrentMove == MoveId.Heavy;
            // Xu's diving thrust travels farther than his standing cut.
            // Brake both steps before planting the feet so they meet on the
            // middle of the steel, clear of the opposite helmet and glove.
            bool deep = lowPass || (other.Hero == HeroId.XuXiao && other.CurrentMove == MoveId.Heavy);
            float room = lowPass ? .98f : Hero == HeroId.WuYong && CurrentMove != MoveId.Heavy ? .82f : .55f;
            float range = Mathf.InverseLerp(1.72f, 1.10f, Mathf.Abs(dx));
            meetHeight = deep ? 1.095f : 1.13f;
            if (lowPass)
            {
                passingLead = range * Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(9f,6f,a)) *
                              Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(1f,2f,a));
                // Take the outside line around Wu's glove on the way up.
                // The shoulder opens toward Xu's sword side in either facing.
                // Return to the original plane before the blades meet.
                if (other.CurrentMove == MoveId.Jab && other.UseStepCut)
                    passingYaw = 13f * range * Mathf.SmoothStep(0f, 1f, 1f - Mathf.Abs(a - 5f) / 4f);
            }
            meetTarget = -Mathf.Sign(dx) * room * range;
            meetX = transform.position.x + .5f * dx;
            meetWeight = Mathf.SmoothStep(0f, 1f, Mathf.InverseLerp(7f, 1f, a)) * range;
        }

        private void MeetBlade()
        {
            wardYaw = Mathf.MoveTowards(wardYaw,wardYawTarget,Mathf.Clamp(lastVisualDt,0f,.034f)*360f);
            if (meetWeight == 0f && meetAngle == 0f && passingLead == 0f && wardLift == 0f && wardYaw == 0f) return;
            var socket = wuDisplay != null ? wuDisplay.SwordArm : upperArmRightBone;
            if (socket == null) return;
            float desired = wardLift;
            if (meetWeight > 0f || passingLead > 0f)
            {
                // In the fighting plane, intersect the sword with the circle
                // of shoulder-to-contact radius. The elbow hinge and wrist
                // flex keep their authored angles as the entire arm swings.
                SampleDisplayBlade(out var h, out var tip);
                Vector2 origin = socket.position;
                Vector2 goal = new Vector2(meetX, meetHeight) - origin;
                Vector2 heel = (Vector2)h - origin;
                Vector2 shaft = tip - h;
                float len = shaft.magnitude;
                if (len > .12f)
                {
                    Vector2 dir = shaft / len;
                    float along = Vector2.Dot(heel, dir);
                    float d = goal.sqrMagnitude - heel.sqrMagnitude + along * along;
                    float cut = Mathf.Clamp(Mathf.Sqrt(Mathf.Max(0f,d)) - along, .10f*len, .87f*len);
                    float turn = Vector2.SignedAngle(heel + dir*cut, goal);
                    desired = meetWeight * Mathf.Clamp(turn, -63f, 63f);
                    if (passingLead > 0f)
                    {
                        // Keep the rising point on the low side of the bind.
                        // Release this guide before the shared contact sample.
                        Vector2 radius = (Vector2)tip - origin;
                        if (radius.x * Facing > .2f)
                        {
                            float limit = Mathf.Asin(Mathf.Clamp((meetHeight-.025f-origin.y)/radius.magnitude,-1f,1f));
                            float pitch = Mathf.Atan2(radius.y,radius.x*Facing);
                            float ceiling = Mathf.Rad2Deg * (limit-pitch);
                            float aimed = Mathf.Clamp(Mathf.Min(desired*Facing, ceiling),-42f,42f);
                            desired = Mathf.Lerp(desired, aimed*Facing, passingLead);
                        }
                    }
                }
            }
            float step = Mathf.Clamp(lastVisualDt, 0f, 1f/30f);
            // On release, the long blade clears the visor horizontally
            // before gathering speed through the upward arc. This rate
            // belongs to the confirmed rebound, never the next attack.
            float rate = 600f;
            if (meetWeight > 0f || passingLead > 0f) rate = 1020f;
            else if (xuRecovering)
                rate = Mathf.Lerp(90f, 360f, Mathf.InverseLerp(1f/60f, 3f/60f, releaseTime));
            meetAngle = Mathf.MoveTowards(meetAngle, desired, step * rate);
            if (meetAngle == 0f && passingYaw == 0f && wardYaw == 0f) return;
            meetingArm = socket;
            sourceArm = socket.localRotation;
            ApplyWorldDeltaRotation(socket, meetAngle, Vector3.forward);
            ApplyWorldDeltaRotation(socket, passingYaw + wardYaw, Vector3.up);
            resultArm = socket.localRotation;
        }

        internal void SetDisplayRoom(float dx)
        {
            wuStrideLimit = dx * Facing > 0f ? -Mathf.Sign(dx) * Mathf.InverseLerp(2f, 1.48f, Mathf.Abs(dx)) : 0f;
            float pressure = Mathf.InverseLerp(1.56f, .92f, Mathf.Abs(dx));
            float reach = Hero == HeroId.LiuQuanwei ? .070f : Hero == HeroId.WuYong ? .115f :
                Hero == HeroId.SunDeng ? .155f : .140f;
            roomTarget = dx == 0f ? 0f : -Mathf.Sign(dx) * reach * Mathf.SmoothStep(0f, 1f, pressure);
        }
#if UNITY_EDITOR
        public float DisplayRoomForTest => roomX;
        public float WuStrideForTest => wuStrideX;
        // Compare the actual collision volumes on either side of the display
        // pass, before the ordinary stride offset is removed for simulation.
        public bool AuditHitForTest { get; set; }
        public float HitRestoreErrorForTest { get; private set; }
        public int HitRestoresForTest { get; private set; }
        bool pendingHitCheck;
        SF4Collision.Capsule hitHead, hitChest, hitLegs;
        void RecordRawHit()
        {
            if (!AuditHitForTest) return;
            SF4Collision.GetHurtCapsules(this, out hitHead, out hitChest, out hitLegs);
            pendingHitCheck = true;
        }
        void CheckRestoredHit()
        {
            if (!pendingHitCheck) return;
            pendingHitCheck = false;
            SF4Collision.GetHurtCapsules(this, out var head, out var torso, out var legs);
            float Error(SF4Collision.Capsule a, SF4Collision.Capsule b) =>
                Mathf.Max(Vector3.Distance(a.a,b.a),Vector3.Distance(a.b,b.b),Mathf.Abs(a.radius-b.radius));
            HitRestoreErrorForTest = Mathf.Max(Error(head,hitHead),Error(torso,hitChest),Error(legs,hitLegs));
            HitRestoresForTest++;
        }
        public bool SkipRetreatGuideForTest { get; set; }
        public float CleanAdvanceForTest => poseCleanPelvisPos.z - pelvisRestLocalPos.z;
        public float StepReturnForTest { get; private set; }
        public (Transform body, Transform left, Transform right) ContactShadowsForTest =>
            (contactShadowDisc,contactShadowLeftFoot,contactShadowRightFoot);
        public (Transform left, Transform right) SolesForTest => (soleLeftMarker,soleRightMarker);
#endif
        private void RemoveDisplayRoom()
        {
            wuDisplay?.UndoRetreat();
            wuDisplay?.UndoBindTurn();
            wardRear.Restore();
            wardLeadLeg.Restore();
            wuDisplay?.RestoreHit();
#if UNITY_EDITOR
            CheckRestoredHit();
#endif
            if (roomLocal.sqrMagnitude > 0f && modelRoot != null) modelRoot.localPosition -= roomLocal;
            roomLocal = Vector3.zero;
            // The next collision sweep must see the unmodified weapon markers.
            if (wardForearm != null && Mathf.Abs(Quaternion.Dot(wardForearm.localRotation, resultForearm)) > .999999f)
                wardForearm.localRotation = sourceForearm;
            wardForearm = null;
            if (meetingArm != null && Mathf.Abs(Quaternion.Dot(meetingArm.localRotation, resultArm)) > .999999f)
                meetingArm.localRotation = sourceArm;
            meetingArm = null;
        }

        public void SnapSimPosition(Vector3 pos)
        {
            RemoveDisplayRoom();
            roomX = roomTarget = wuStrideX = wuStrideLimit = 0f;
            meetSpace = meetTarget = meetWeight = meetAngle = passingLead = passingYaw = 0f;
            wardApproach = wardPoseReady = wardTouch = false;
            wardPartner = null;
            wardLift = wardExit = wardYaw = wardYawTarget = wardBank = wardLead = 0f;
            wardRoom = wardTarget = Vector3.zero;
            wuDisplay?.ResetRetreat();
            wardStepFacing = wardHandoff = wardStepClock = 0f;
            plantedRoom = releaseTime = 0f;
            xuRecovering = false;
            transform.position = pos;
            prevSimPos = pos;
            simPos = pos;
            hasSimPos = true;
            renderInterpolatedThisFrame = false;
            renderInterpolator?.PushSimulationSample(pos, 0f, snapImmediate: true);
            paladinCapeHasPrevPos = false;
            footLockLActive = false;
            footLockRActive = false;
            ClearPoseInertialization(clearRenderedFlag: false);
            physicsRig.ResetState();
            ragdollArmedForFall = false;
            springBone?.ResetState();
            meshCloth?.ResetState();
        }

        public void CapturePrevSimPosition()
        {
            RestoreSimPosition();
            prevSimPos = transform.position;
        }

        public void CommitSimPosition()
        {
            simPos = transform.position;
            renderInterpolatedThisFrame = false;
            if (!hasSimPos)
            {
                prevSimPos = simPos;
                hasSimPos = true;
                renderInterpolator?.PushSimulationSample(simPos, 0f, snapImmediate: true);
            }
            else
            {
                renderInterpolator?.PushSimulationSample(simPos, Velocity.x, snapImmediate: false);
            }
        }

        public void RestoreSimPosition()
        {
            RemoveDisplayRoom();
            if (renderInterpolatedThisFrame && hasSimPos)
            {
                transform.position = simPos;
                renderInterpolatedThisFrame = false;
            }
        }

        public void ApplyInterpolatedPosition(float alpha, float unscaledDt = 0f)
        {
            if (!hasSimPos) return;
            if (renderInterpolator != null)
            {
                renderInterpolator.ApplyInterpolatedVisual(alpha, unscaledDt);
            }
            else
            {
                transform.position = Vector3.Lerp(prevSimPos, simPos, Mathf.Clamp01(alpha));
            }
            renderInterpolatedThisFrame = true;
        }

        public void ResetTransientVisualState()
        {
            CourtBladeRecoil = false;
            IsDefeatedNow = false;
            koFallProgress = 0f;
            KnockdownBouncePending = false;
            recoilZone = 1;
            impactFlashWeight = 0f;
            hitJitterAmp = 0f;
            hitJitterTime = 0f;
            CurrentJitterOffset = Vector3.zero;
            impactContactW = 0f;
            lastAppliedImpactContact = new Vector4(0f, -999f, 0f, -1f);
            battleDamageApplied = -1f;
            lookPitchSmoothed = 0f;
            weaponLagVel = 0f;
            smoothedLocalVelX = 0f;
            bodyLeanDeg = 0f;
            courtWard = 0f;
            weaponSettleAngle = 0f;
            weaponSettleVel = 0f;
            lastWeaponImpulseMoveAge = -1;
            staffStretch = 1f;
            staffStretchVisual = 1f;
            crouchBlend = 0f;
            crouchPlanted = false;
            desiredLocomotionClip = "";
            materialStateInitialized = false;
            pendingCombatTrailEmit = false;
            pendingCombatTrailStep = false;
            wasHitStopFrozen = false;
            attackerChoreoMode = 0;
            attackerChoreoProgress = 0f;
            paladinCapeHasPrevPos = false;
            pendingCapeShockwaveStrength = 0f;
            footLockLActive = false;
            footLockRActive = false;
            ragdollArmedForFall = false;
            ClearPoseInertialization(clearRenderedFlag: true);
            physicsRig.ResetState();
            facialRig.ResetState(SideIndex);
            if (telegraphGlintGo != null) telegraphGlintGo.SetActive(false);
            springBone?.ResetState();
            meshCloth?.ResetState();
            ClearGrappleVictimPose();
            SetIntroWeaponTrail(null);
            ResetBladeSample();
            if (modelRoot != null)
            {
                modelRoot.localRotation = Quaternion.identity;
                modelRoot.localPosition = new Vector3(0f, groundModelBaseY, 0f);
            }
        }

        public void SetAttackerChoreoPose(int mode, float progress)
        {
            attackerChoreoMode = mode;
            attackerChoreoProgress = Mathf.Clamp01(progress);
        }

        public void ClearAttackerChoreoPose()
        {
            attackerChoreoMode = 0;
            attackerChoreoProgress = 0f;
        }

        public void SetAnimationsPaused(bool paused)
        {
            if (legacyAnim == null) return;
            legacyAnim.enabled = !paused;
            foreach (AnimationState st in legacyAnim)
            {
                if (st != null) st.speed = paused ? 0f : currentAnimSpeed;
            }
        }

        public void SetIntroWeaponTrail(Color? hdrColor)
        {
            if (hdrColor.HasValue)
            {
                introTrailEnabled = true;
                introTrailColor = hdrColor.Value;
            }
            else
            {
                introTrailEnabled = false;
            }
        }

        public void SetGrappleVictimPose(Vector3 worldPos, float rollPitchDeg, float flipYawOffset = 0f)
        {
            if (!IsGrappleVictim)
            {
                bladeTrail?.Clear();
                pendingCombatTrailStep = false;
            }
            IsGrappleVictim = true;
            grappleRollPitchDeg = rollPitchDeg;
            grappleYawOffset = flipYawOffset;
            transform.position = worldPos;
            simPos = worldPos;
            prevSimPos = worldPos;
            hasSimPos = true;
            renderInterpolatedThisFrame = false;
            ClearPoseInertialization(clearRenderedFlag: false);
        }

        public void ClearGrappleVictimPose()
        {
            if (!IsGrappleVictim) return;
            IsGrappleVictim = false;
            grappleRollPitchDeg = 0f;
            grappleYawOffset = 0f;
            if (modelRoot != null)
            {
                modelRoot.localRotation = Quaternion.identity;
            }
        }

        public void SetRenderVisibility(bool visible)
        {
            if (modelRoot != null)
            {
                modelRoot.gameObject.SetActive(visible);
            }
            if (contactShadowDisc != null)
            {
                contactShadowDisc.gameObject.SetActive(visible);
            }
            if (contactShadowLeftFoot != null)
            {
                contactShadowLeftFoot.gameObject.SetActive(visible);
            }
            if (contactShadowRightFoot != null)
            {
                contactShadowRightFoot.gameObject.SetActive(visible);
            }
        }

        public void SetIntroPose(
            string clipKey,
            float normalizedProgress,
            float riderWeight = 0f,
            float armRaiseDeg = 0f,
            float torsoLeanDeg = 0f,
            float opacity = 1f)
        {
            if (!introPoseActive) wuDisplay?.Reset();
            introPoseActive = true;
            ClearPoseInertialization(clearRenderedFlag: false);
            introRiderWeight = Mathf.Clamp01(riderWeight);
            introArmRaiseDeg = armRaiseDeg;
            introTorsoLeanDeg = torsoLeanDeg;
            introOpacity = Mathf.Clamp01(opacity);

            bool shouldShow = introOpacity > 0.04f;
            SetRenderVisibility(shouldShow);
            if (!shouldShow || legacyAnim == null) return;

            string resolved = ResolveClipName(clipKey, "idle");
            if (string.IsNullOrEmpty(resolved)) return;
            AnimationState st = legacyAnim[resolved];
            if (st == null || st.clip == null) return;

            st.wrapMode = WrapMode.ClampForever;
            st.speed = 0f;
            st.time = Mathf.Clamp01(normalizedProgress) * Mathf.Max(0.05f, st.clip.length);
            if (!string.Equals(activeClipName, resolved, StringComparison.Ordinal) || !legacyAnim.isPlaying)
            {
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClipName = resolved;
            }
            legacyAnim.Sample();
        }

        public void ClearIntroPose()
        {
            if (!introPoseActive) return;
            introPoseActive = false;
            introRiderWeight = 0f;
            introArmRaiseDeg = 0f;
            introTorsoLeanDeg = 0f;
            introOpacity = 1f;
            introTrailEnabled = false;
            SetRenderVisibility(true);
            desiredLocomotionClip = "";
            if (modelRoot != null)
            {
                modelRoot.localPosition = new Vector3(0f, groundModelBaseY, 0f);
                modelRoot.localRotation = Quaternion.identity;
            }
            PlayNormalizedClip("idle", fade: 0.08f, forceRestart: false, loop: true);
        }

        /// <summary>Injects real vertical landing shock into pelvis/knees/torso/weapon & cloth.</summary>
        public void InjectLandingImpact(float impactVy)
        {
            physicsRig.InjectLandingImpact(impactVy);
            float mag = Mathf.Clamp(Mathf.Abs(impactVy) * 0.7f, 1.5f, 9f);
            ApplyClothShockwave(transform.position + Vector3.up * 0.1f, mag);
        }

        /// <summary>Injects physical blade-rebound recoil into attacker/defender weapon arm on guard/parry/clash.</summary>
        public void InjectWeaponDeflection(float strength01, float dirSign = 1f)
        {
            physicsRig.InjectWeaponDeflection(strength01, dirSign);
        }

        /// <summary>Activates the 15-node XPBD articulated ragdoll on knockdown/slam/KO with live strike velocity.</summary>
        public void TriggerRagdollKnockdown(Vector3 launchVel, float strikeDirSign, bool lowSweep, bool heavySlam)
        {
            ragdollArmedForFall = true;
            physicsRig.ActivateRagdoll(launchVel, strikeDirSign, lowSweep, heavySlam, floorY: 0f);
        }

        /// <summary>Blasts all 3D Verlet spring chains, mesh cloth cloaks, and Xu Xiao's 2D cape radially outward from combat impacts!</summary>
        public void ApplyClothShockwave(Vector3 worldOrigin, float strength)
        {
            springBone?.ApplyWindImpulse(worldOrigin, strength);
            meshCloth?.ApplyShockwave(worldOrigin, strength);
            if (strength > pendingCapeShockwaveStrength)
            {
                pendingCapeShockwaveOrigin = worldOrigin;
                pendingCapeShockwaveStrength = Mathf.Clamp(strength, 0f, 18f);
            }
        }

        public void StepSecondaryClothImmediate(float dt)
        {
            springBone?.StepImmediate(dt);
            meshCloth?.StepImmediate(dt);
        }

        public void TriggerHitRecoil(float directionSign, bool heavy, bool highHit = false, bool lowHit = false, bool armorAbsorbed = false)
        {
            CourtBladeRecoil = xuRecovering = false;
            impactFlashColor = armorAbsorbed
                ? new Color(2.15f, 2.30f, 2.65f, 1f) // Crisp steel-white unbreakable armor flash!
                : (heavy ? new Color(2.55f, 1.55f, 0.58f, 1f) : new Color(1.95f, 1.38f, 0.62f, 1f));
            impactFlashWeight = armorAbsorbed ? 0.85f : (heavy ? 1.00f : 0.74f);

            // Plan C: hit-stop micro-jitter seeded ALONG the true hit direction (decaying envelope while frozen)
            hitJitterDir = directionSign >= 0f ? 1f : -1f;
            hitJitterAmp = armorAbsorbed ? 0.012f : (heavy ? 0.034f : 0.018f);
            hitJitterTime = 0f;

            if (armorAbsorbed)
            {
                // Absorb into the upper body without interrupting the attack.
                recoilZone = 6;
                physicsRig.InjectPhysicalHitImpulse(6, heavy ? 1.15f : 0.75f, hitJitterDir);
                return;
            }

            LastHitWasHigh = highHit;
            LastHitWasLow = lowHit;

            if (KnockdownTicks > 0)
            {
                TriggerRagdollKnockdown(Velocity, hitJitterDir, lowHit, heavy);
                PlayNormalizedClip("knockdown", fade: 0.04f, forceRestart: true, loop: false);
                return;
            }

            // Send the zone and impulse once. The rig also consumes the contact point.
            bool airborneNow = transform.position.y > 0.14f || Velocity.y > 1.5f;
            if (highHit) recoilZone = 0;                 // HIGH: directional head snap + yaw
            else if (lowHit) recoilZone = 2;             // LOW: load below the hips
            else if (airborneNow) recoilZone = 5;        // JUGGLE: airborne reaction
            else if (heavy) recoilZone = 4;              // HEAVY MID
            else recoilZone = 1;                         // LIGHT MID: crisp torso flinch
            float w = heavy ? 1.24f : 0.82f;
            physicsRig.InjectPhysicalHitImpulse(recoilZone, w, hitJitterDir);

            if (highHit)
            {
                PlayNormalizedClip("hit_head", fade: 0.03f, forceRestart: true, loop: false, fallback: "hit");
            }
            else if (lowHit)
            {
                PlayNormalizedClip("hit_low", fade: 0.03f, forceRestart: true, loop: false, fallback: "hit");
            }
            else
            {
                PlayNormalizedClip("hit", fade: 0.03f, forceRestart: true, loop: false);
            }
        }

        /// <summary>Plan C localized contact burn: world-space strike point + intensity (written to `_ImpactLocalPos`).</summary>
        public void SetImpactContact(Vector3 worldPt, float intensity, Vector3? reflection = null)
        {
            if (float.IsNaN(worldPt.x) || float.IsNaN(worldPt.y) || float.IsNaN(worldPt.z)) return;
            physicsRig.SetImpactContact(worldPt, intensity);
            // Reflection may be on the displayed guard. The physics rig above
            // always gets the unmodified contact from the collision solver.
            impactContactPos = reflection ?? worldPt;
            impactContactW = Mathf.Clamp01(Mathf.Max(impactContactW, intensity));
        }

        public void TriggerGuardImpactFlash()
        {
            impactFlashColor = new Color(0.82f, 1.85f, 2.65f, 1f);
            impactFlashWeight = Mathf.Max(impactFlashWeight, 0.62f);
            recoilZone = 3; // Guard load enters through the shoulders.
            hitJitterAmp = Mathf.Max(hitJitterAmp, 0.010f);
            hitJitterTime = 0f;
            physicsRig.InjectPhysicalHitImpulse(3, 0.95f, -Facing);
        }

        internal void NoteWuCrossRecovery()
        {
            if (UseCourtGuard && !MoveStartedAirborne)
                wuDisplay?.NoteCrossRecovery(MoveConnected && QueuedNextCombo);
        }
#if UNITY_EDITOR
        public int LinkedPathForTest => wuDisplay?.LinkedPath ?? 0;
#endif

        public void PlayMoveAnimation(MoveId move)
        {
            ResolveMoveClipNames(move, out string primary, out string fallback);
            float fade = (move == MoveId.Jab || SF4HeroCatalog.IsKickMove(move)) ? 0.05f : 0.07f;
            if (UseCourtGuard && wuDisplay != null && !MoveStartedAirborne)
                fade = wuDisplay.BeginCut(move, fade);
            PlayNormalizedClip(primary, fade: fade, forceRestart: true, loop: false, fallback: fallback);
        }

        public void PlayVictoryAnimation()
        {
            PlayNormalizedClip("victory", fade: 0.14f, forceRestart: true, loop: false, fallback: "idle");
        }

        public void SyncLocomotionAnimation(int moveX, bool isVictory, bool isDefeated, float subframeTicks = 0f, float animTimeScale = 1f, float unscaledDt = 1f / 60f)
        {
            if (introPoseActive) return;

            // Use the same direction and posture cutoff as a real crossing.
            // Neither the opponent's input nor the result is available here.
            courtSwingLine = CurrentMove == MoveId.Jab && UseStepCut
                ? SF4CourtTempo.SwordLine(moveX, Facing, GuardMeter) : 0;
            IsDefeatedNow = isDefeated;
            if (isVictory)
            {
                if (!string.Equals(desiredLocomotionClip, "victory", StringComparison.Ordinal))
                {
                    desiredLocomotionClip = "victory";
                    PlayNormalizedClip("victory", fade: 0.16f, forceRestart: true, loop: false, fallback: "idle");
                }
                return;
            }
            if (isDefeated)
            {
                // True cinematic KO slow-mo collapse: dramatic impact float followed by full flush stone slam before round transition!
                desiredLocomotionClip = "knockdown";
                float safeDt = Mathf.Clamp(unscaledDt > 0.0001f ? unscaledDt : (1f / 60f), 1f / 120f, 0.05f);
                float koScale = Mathf.Lerp(0.46f, 1.0f, Mathf.Clamp01(animTimeScale));
                koFallProgress = Mathf.MoveTowards(koFallProgress, 1f, (safeDt * koScale) / 0.44f);
                float easedFall = 1f - (1f - koFallProgress) * (1f - koFallProgress);
                DriveClipNormalized("knockdown", 0.14f + 0.80f * easedFall, "hit");
                return;
            }
            koFallProgress = 0f;

            if (IsGrappleVictim)
            {
                desiredLocomotionClip = "grapple_victim";
                DriveClipNormalized("knockdown", 0.28f, "hit");
                return;
            }

            if (DarkIncarnationReviveTicks > 0)
            {
                desiredLocomotionClip = "legion_revive";
                float u = Mathf.Clamp01((42f - DarkIncarnationReviveTicks + subframeTicks) / 42f);
                DriveClipNormalized("legion_revive", 0.50f + 0.36f * u, "victory");
                return;
            }

            if (CurrentMove != MoveId.None)
            {
                desiredLocomotionClip = "move";
                DriveActiveMoveClip(subframeTicks);
                return;
            }

            if (IaidoChargeTicks > 0 && Hero == HeroId.WuYong)
            {
                desiredLocomotionClip = "heavy_charge";
                float u = Mathf.Clamp01((IaidoChargeTicks + subframeTicks) / 34f);
                DriveClipNormalized("heavy_charge", u * 0.92f, "heavy");
                return;
            }

            if (IsMonkeyPerched && Hero == HeroId.SunDeng)
            {
                desiredLocomotionClip = "monkey_perch";
                float elapsed = Mathf.Max(0f, (150 - MonkeyPerchTicks) + subframeTicks);
                float p = elapsed < 16f ? (elapsed / 16f) * 0.44f : 0.44f + 0.035f * Mathf.Sin((elapsed - 16f) * 0.085f);
                DriveClipNormalized("monkey_climb_stance", p, "skill1");
                return;
            }

            if (KnockdownTicks > 0)
            {
                // Authentic 3-stage Knockdown: fall (18t) -> floor dwell -> real getup clip (or smooth reverse knockdown!)
                if (KnockdownTicks <= 22)
                {
                    desiredLocomotionClip = "getup";
                    float u = Mathf.Clamp01((22f - KnockdownTicks + subframeTicks) / 22f);
                    float smooth = u * u * (3f - 2f * u);
                    if (clipLookup.ContainsKey("getup") || clipLookup.ContainsKey("get_up"))
                    {
                        DriveClipNormalized(clipLookup.ContainsKey("getup") ? "getup" : "get_up", smooth, "idle");
                    }
                    else
                    {
                        DriveClipNormalized("knockdown", Mathf.Lerp(0.94f, 0.0f, smooth), "idle");
                    }
                }
                else
                {
                    desiredLocomotionClip = "knockdown";
                    float elapsed = Mathf.Max(0f, (KnockdownInitialTicks - KnockdownTicks) + subframeTicks);
                    float fallT = Mathf.Clamp01(elapsed / 18f);
                    float easeOut = 1f - (1f - fallT) * (1f - fallT);
                    DriveClipNormalized("knockdown", 0.08f + 0.86f * easeOut, "hit");
                }
                return;
            }

            if (StunTicks > 0)
            {
                if (IsGuarding)
                {
                    desiredLocomotionClip = "guard";
                    float elapsed = Mathf.Max(0f, (StunInitialTicks - StunTicks) + subframeTicks);
                    float ease = 1f - Mathf.Pow(1f - Mathf.Clamp01(elapsed / 14f), 2f);
                    DriveClipNormalized("guard", 0.04f + 0.20f * ease, "idle");
                }
                else if (UseCourtGuard && ((CourtBladeRecoil && wuDisplay != null) || xuRecovering) &&
                         transform.position.y <= 0.04f)
                {
                    // The sword already carries the deflection spring. Absorb
                    // the remaining torso turn over the stagger and continue
                    // the same clip as input resumes. Do not enter a block.
                    if (desiredLocomotionClip != "idle")
                    {
                        desiredLocomotionClip = "idle";
                        PlayNormalizedClip("idle", fade: .15f, forceRestart: true, loop: true);
                    }
                }
                else if (transform.position.y > 0.14f)
                {
                    desiredLocomotionClip = "juggle";
                    float velNorm = Mathf.Clamp01((6.0f - Velocity.y) / 12.0f);
                    DriveClipNormalized("knockdown", 0.16f + 0.28f * velNorm, "hit");
                }
                else
                {
                    string hKey = wuDisplay != null && wuDisplay.BreakingHeavy(this) ? "hit" :
                        LastHitWasHigh ? "hit_head" : (LastHitWasLow ? "hit_low" : "hit");
                    desiredLocomotionClip = hKey;
                    float total = Mathf.Max(14f, StunInitialTicks);
                    float elapsed = Mathf.Max(0f, (StunInitialTicks - StunTicks) + subframeTicks);
                    float raw = Mathf.Clamp01(elapsed / total);
                    DriveClipNormalized(hKey, 0.14f + raw * 0.84f, "hit");
                }
                return;
            }

            if (transform.position.y > 0.08f)
            {
                desiredLocomotionClip = "jump";
                float jumpP;
                if (Velocity.y > 1.2f) jumpP = Mathf.Lerp(0.38f, 0.08f, Mathf.Clamp01((Velocity.y - 1.2f) / 5.2f));
                else if (Velocity.y >= -1.2f) jumpP = Mathf.Lerp(0.54f, 0.38f, (Velocity.y + 1.2f) / 2.4f);
                else jumpP = Mathf.Lerp(0.54f, 0.78f, Mathf.Clamp01((-Velocity.y - 1.2f) / 5.5f));
                DriveClipNormalized("jump", jumpP, "idle");
                return;
            }

            if (moveX != 0 && !IsCrouching && CatchTicks==0)
            {
                bool movingForward = (moveX > 0 && Facing > 0f) || (moveX < 0 && Facing < 0f);
                string moveClip = movingForward ? "walk" : "backstep";
                if (!string.Equals(desiredLocomotionClip, moveClip, StringComparison.Ordinal))
                {
                    desiredLocomotionClip = moveClip;
                    PlayNormalizedClip(moveClip, fade: 0.10f, forceRestart: false, loop: true, fallback: "walk");
                }
                return;
            }

            if (CatchTicks > 0)
            {
                desiredLocomotionClip = "guard";
                DriveClipNormalized("guard", .055f, "idle");
                return;
            }
            // Court has no passive guard. On the first free step after a hit or
            // get-up the engine has restored IsGuarding, but the manual flag
            // still belongs to the previous state. Follow the same flag as the arm.
            bool manualGuardActive = IsGuarding && (IsManualGuarding || UseCourtGuard) && GuardLockoutTicks == 0;
            if (manualGuardActive)
            {
                desiredLocomotionClip = "guard";
                if (!IsBeastForm && (Hero == HeroId.SunDeng || Hero == HeroId.LiuQuanwei))
                {
                    if (!string.Equals(activeClipName, ResolveClipName("guard", "idle"), StringComparison.Ordinal))
                    {
                        PlayNormalizedClip("guard", fade: 0.11f, forceRestart: false, loop: true, fallback: "idle");
                    }
                }
                else
                {
                    // WuYong / XuXiao / Beast `guard` clips contain a 75° block-stagger tail; hold crisp braced guard stance with living breathing!
                    float bracePhase = 0.055f + 0.022f * Mathf.Sin(statePulseTime * 3.2f);
                    DriveClipNormalized("guard", bracePhase, "idle");
                }
                return;
            }

            if (!string.Equals(desiredLocomotionClip, "idle", StringComparison.Ordinal))
            {
                desiredLocomotionClip = "idle";
                PlayNormalizedClip("idle", fade: 0.13f, forceRestart: false, loop: true, fallback: "idle");
            }
        }

        public void DriveActiveMoveClip(float subframeTicks)
        {
            if (legacyAnim == null) return;
            if (Hero == HeroId.WuYong && CurrentMove == MoveId.Phase2Ultimate)
            {
                DriveShunGokuSatsuClip(Mathf.Max(0f, MoveAge + subframeTicks));
                return;
            }
            ResolveMoveClipNames(CurrentMove, out string primary, out string fallback);
            string resolved = ResolveClipName(primary, fallback);
            if (string.IsNullOrEmpty(resolved)) return;

            AnimationState st = legacyAnim[resolved];
            if (st == null || st.clip == null) return;

            var data = SF4HeroCatalog.FrameData(Hero, CurrentMove, IsBeastForm, MoveChargeTicks);
            float elapsedTicks = Mathf.Max(0f, MoveAge + subframeTicks);
            float totalTicks = Mathf.Max(1f, data.TotalDuration);
            float naturalSec = Mathf.Max(0.15f, st.clip.length);

            float targetSec;
            if (data.IsRoll)
            {
                float u = Mathf.Clamp01(elapsedTicks / totalTicks);
                targetSec = (0.08f + 0.80f * u) * naturalSec;
            }
            else if (data.IsDash)
            {
                float u = Mathf.Clamp01(elapsedTicks / totalTicks);
                targetSec = (0.05f + 0.70f * u) * naturalSec;
            }
            else
            {
                // Use a real-time excerpt around the contact, never squeeze the
                // whole capture into a shorter gameplay window.
                float peak = wuDisplay?.Contact(primary) ?? 0f;
                if (peak > 0f && primary == "heavy") peak += .019f;
                float contact;
                if (peak > 0f) contact = peak * naturalSec;
                else if (clipTiming.TryGetValue(resolved, out ClipTimingMeta meta) && meta.hasPeak
                         && meta.strikePeakSec > .04f && meta.strikePeakSec < naturalSec-.02f)
                    contact = meta.strikePeakSec;
                else contact = naturalSec * data.startup / totalTicks;
                targetSec = Mathf.Clamp(contact + (elapsedTicks - data.startup) / 60f, 0f, naturalSec);
            }

            st.wrapMode = WrapMode.ClampForever;
            st.speed = 0f;
            st.time = Mathf.Clamp(targetSec, 0f, naturalSec * 0.995f);

            bool clipChanged = !string.Equals(activeClipName, resolved, StringComparison.Ordinal);
            if (clipChanged || !legacyAnim.isPlaying)
            {
                if (clipChanged)
                {
                    CapturePoseInertialization(0.072f);
                }
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClipName = resolved;
            }
            st.time = SourceSeconds = Mathf.Clamp(targetSec, 0f, st.clip.length);
            lastClipWasDriven = true;
            legacyAnim.Sample();
        }

        private float ComputeEffectiveWorldVelX()
        {
            if (Mathf.Abs(Velocity.x) > 0.05f) return Velocity.x;
            if (!hasSimPos) return 0f;
            float dx = simPos.x - prevSimPos.x;
            if (Mathf.Abs(dx) > 0.45f) return 0f;
            return Mathf.Clamp(dx * 60f, -12f, 12f);
        }

        /// <summary>
        /// GOTY Sprint 1 Stage 1->2 windup remap u∈[0,1] -> f∈[0,1]. Holds coiled anticipation at `coilSlope` (0.66..0.78)
        /// through 72% of startup, then C1-continuous quadratic whip-snap landing EXACTLY on f(1)=1 (hitbox sync preserved).
        /// </summary>
        public static float SCurveWindup(float u, float coilSlope = 0.78f)
        {
            u = Mathf.Clamp01(u);
            float s = Mathf.Clamp(coilSlope, 0.60f, 0.85f);
            const float split = 0.72f;
            if (u <= split) return s * u;
            float baseVal = s * split;
            float remVal = 1f - baseVal;
            float remU = 1f - split;
            float v = (u - split) / remU;
            // C1 continuous match: slope at v=0 is s*remU/remVal; ends at f(1)=1
            float linearTerm = (s * remU) / Mathf.Max(1e-4f, remVal);
            float quadTerm = 1f - linearTerm;
            return baseVal + remVal * (linearTerm * v + quadTerm * v * v);
        }

        /// <summary>
        /// GOTY Sprint 1 Stage 3 penetration follow-through curve u∈[0,1] -> f∈[0,1]. Decelerates to `penetrationSlope`
        /// across the initial 45% post-apex cleave so weapon weight visibly bites through impact, then settles cleanly to f(1)=1.
        /// </summary>
        public static float SCurveFollowThrough(float u, float penetrationSlope = 0.76f)
        {
            u = Mathf.Clamp01(u);
            float s = Mathf.Clamp(penetrationSlope, 0.62f, 0.92f);
            const float split = 0.45f;
            if (u <= split) return s * u;
            float baseVal = s * split;
            float remVal = 1f - baseVal;
            float remU = 1f - split;
            float v = (u - split) / remU;
            float linearTerm = (s * remU) / Mathf.Max(1e-4f, remVal);
            float quadTerm = 1f - linearTerm;
            return baseVal + remVal * (linearTerm * v + quadTerm * v * v);
        }

        /// <summary>Plan C overshoot settle angle (deg) for N ticks after active onset: forward over-rotation that rings back (≈8 ticks).</summary>
        public static float OvershootSettleDeg(float ticksSinceActive, float amp)
        {
            if (ticksSinceActive < 0f || ticksSinceActive >= 10f) return 0f;
            return amp * Mathf.Exp(-ticksSinceActive / 3.2f) * Mathf.Sin(ticksSinceActive * 0.95f + 0.4f);
        }

        // A visual offset on the sampled guard. The contact spring owns the impact.
        // Ease out before the first swept attack sample, including fast replies.
#if UNITY_EDITOR
        public float CourtWardForTest => courtWard;
#endif
        private bool HasCourtWard => UseCourtGuard && !IsBeastForm &&
            (Hero == HeroId.XuXiao || Hero == HeroId.SunDeng || Hero == HeroId.LiuQuanwei);

        private void StepCourtWard(MoveFrameData move, float dt)
        {
            if (!HasCourtWard || introPoseActive || IsDefeatedNow || IsGrappleVictim ||
                KnockdownTicks > 0 || DizzyTicks > 0 || IsMonkeyPerched || transform.position.y > .08f ||
                (StunTicks > 0 && !IsGuarding) || (CurrentMove != MoveId.None && !CourtReply))
            {
                courtWard = 0f;
                return;
            }
            if (CurrentMove != MoveId.None)
            {
                int clearAt = move.startup - 2;
                if (MoveAge >= clearAt) courtWard = 0f;
                else if (dt > 0f)
                {
                    float left = Mathf.Min(clearAt - MoveAge, Hero == HeroId.XuXiao ? 7 : 5);
                    courtWard = Mathf.MoveTowards(courtWard, 0f, 60f * dt / left);
                }
                return;
            }
            if (dt <= 0f) return;
            float target = CatchTicks > 0 ? (StrongCatch ? 1f : .76f) : IsGuarding ? .54f : 0f;
            // Keep the weapon ready for the first beat of a successful deflection.
            if (RiposteWindowTicks >= SF4CourtTempo.ReplyTicks - 2)
                target = Mathf.Max(target, courtWard);
            float rate = target > courtWard ? 16f : Hero == HeroId.XuXiao ? 7.5f : 11f;
            courtWard = Mathf.MoveTowards(courtWard, target, dt * rate);
        }

        private void ApplyCourtWard(float settle)
        {
            float sign = Facing >= 0f ? 1f : -1f;
            if (Hero == HeroId.LiuQuanwei)
            {
                // Lift the bracer toward the centreline. Keep the elbow and fist
                // angles authored, with the shorter rebound driven at the shoulder.
                if (upperArmRightBone != null)
                    ApplyWorldDeltaRotation(upperArmRightBone, sign * (16f * courtWard - .45f * settle), Vector3.forward);
                return;
            }
            if (clavicleLeftBone == null || clavicleRightBone == null) return;
            // A single rigid rotation about both sockets preserves the staff or
            // greatsword's two hand contacts, including on the reversed side.
            Vector3 hinge = (clavicleRightBone.position - clavicleLeftBone.position).normalized;
            float lift = Hero == HeroId.XuXiao ? -6f * courtWard - .52f * settle
                                             : 8f * courtWard - .34f * settle;
            float angle = Mathf.Clamp(lift, -8f, 8f) * sign * Mathf.Clamp(hinge.z * 2f, -1f, 1f);
            ApplyWorldDeltaRotation(clavicleLeftBone, angle, hinge);
            ApplyWorldDeltaRotation(clavicleRightBone, angle, hinge);
        }

        private void ApplyPlanCLivingLayer(bool isDownOrDefeated)
        {
            if (introPoseActive || IsGrappleVictim) return;
            float dt = Mathf.Clamp(lastVisualDt, 0f, 0.05f);
            float yawSign = Facing >= 0f ? 1f : -1f;
            Vector3 pitchAxis = new Vector3(0f, 0f, Facing >= 0f ? -1f : 1f);
            Vector3 rollAxis = new Vector3(Facing >= 0f ? 1f : -1f, 0f, 0f);

            // (a) Layer-A 3-Phase Martial-Arts Kinetic Chain: Startup Coil -> Active Snap & Overshoot -> Weapon Settle Spring
            bool applyWeaponSettleNow = false;
            // Wu's retimed attacks already include clavicle lead and trunk follow-through.
            // The generic yaw impulse reverses one direction on the first active tick.
            if (wuDisplay == null && !isDownOrDefeated && CurrentMove != MoveId.None && spineBone != null)
            {
                var od = SF4HeroCatalog.FrameData(Hero, CurrentMove, IsBeastForm, MoveChargeTicks);
                if (!od.IsRoll && !od.IsDash && !od.IsThrow)
                {
                    bool isHeavyStrike = od.isShadowSkill || od.isPhase2Ultimate || CurrentMove == MoveId.Heavy || CurrentMove == MoveId.Finisher;
                    float chainScale = isHeavyStrike ? 1.22f : (od.IsKick ? 0.78f : 0.92f);

                    if (MoveAge < od.startup)
                    {
                        float u = Mathf.Clamp01(MoveAge / Mathf.Max(1f, (float)od.startup));
                        float coil = Mathf.Sin(u * Mathf.PI * 0.85f);
                        float coilYaw = -7.5f * coil * chainScale * yawSign;
                        ApplyWorldDeltaRotation(spineBone, coilYaw * 0.45f, Vector3.up);
                        if (chestBone != null)
                        {
                            ApplyWorldDeltaRotation(chestBone, coilYaw * 0.55f, Vector3.up);
                            ApplyWorldDeltaRotation(chestBone, -2.4f * coil * chainScale, pitchAxis);
                        }
                        // Layer-B 3A Shoulder/Clavicle anticipation & off-hand counterbalance
                        if (clavicleRightBone != null) ApplyWorldDeltaRotation(clavicleRightBone, -6.2f * coil * chainScale * yawSign, Vector3.up);
                        if (clavicleLeftBone != null) ApplyWorldDeltaRotation(clavicleLeftBone, 5.2f * coil * chainScale * yawSign, Vector3.up);
                        if (upperArmLeftBone != null && !od.IsKick) ApplyWorldDeltaRotation(upperArmLeftBone, 6.5f * coil * chainScale, pitchAxis);
                    }
                    else if (MoveAge < od.startup + od.active)
                    {
                        float a = Mathf.Clamp01((MoveAge - od.startup) / Mathf.Max(1f, (float)od.active));
                        float snapFactor = (1f - a * 0.45f) * chainScale;
                        float snapYaw = 10.5f * snapFactor * yawSign;
                        ApplyWorldDeltaRotation(spineBone, snapYaw * 0.45f, Vector3.up);
                        if (chestBone != null) ApplyWorldDeltaRotation(chestBone, snapYaw * 0.55f, Vector3.up);
                        // Layer-B 3A Shoulder follow-through drive + off-hand whip counterbalance
                        if (clavicleRightBone != null) ApplyWorldDeltaRotation(clavicleRightBone, 8.2f * snapFactor * yawSign, Vector3.up);
                        if (clavicleLeftBone != null) ApplyWorldDeltaRotation(clavicleLeftBone, -7.2f * snapFactor * yawSign, Vector3.up);
                        if (upperArmLeftBone != null && !od.IsKick) ApplyWorldDeltaRotation(upperArmLeftBone, -8.8f * snapFactor, pitchAxis);
                        if (!od.IsKick && MoveAge == od.startup && lastWeaponImpulseMoveAge != MoveAge)
                        {
                            lastWeaponImpulseMoveAge = MoveAge;
                            weaponSettleVel = Mathf.Clamp(weaponSettleVel + (isHeavyStrike ? 165f : 110f), -320f, 320f);
                        }
                    }
                    else
                    {
                        applyWeaponSettleNow = !od.IsKick;
                    }

                    float amp = (od.IsKick ? 3.5f : 5.0f) * ((od.isShadowSkill || od.isPhase2Ultimate) ? 1.2f : 1f);
                    float ang = OvershootSettleDeg(MoveAge - od.startup, amp);
                    if (Mathf.Abs(ang) > 0.05f)
                    {
                        ApplyWorldDeltaRotation(spineBone, ang, pitchAxis);
                        if (chestBone != null) ApplyWorldDeltaRotation(chestBone, ang * 0.6f, pitchAxis);
                    }
                }
            }
            else
            {
                lastWeaponImpulseMoveAge = -1;
                applyWeaponSettleNow = !isDownOrDefeated && StunTicks == 0;
            }

            // Step 2nd-order damped forearm/weapon follow-through spring (freezes cleanly on hitstop!)
            if (!hitStopFrozenNow && (Mathf.Abs(weaponSettleAngle) > 0.02f || Mathf.Abs(weaponSettleVel) > 0.05f))
            {
                float wForce = -weaponSettleAngle * 195f - weaponSettleVel * 14.5f;
                weaponSettleVel = Mathf.Clamp(weaponSettleVel + wForce * dt, -420f, 420f);
                weaponSettleAngle = Mathf.Clamp(weaponSettleAngle + weaponSettleVel * dt, -14f, 14f);
                if (Mathf.Abs(weaponSettleAngle) < 0.03f && Mathf.Abs(weaponSettleVel) < 0.2f)
                {
                    weaponSettleAngle = 0f;
                    weaponSettleVel = 0f;
                }
            }
            // Route the existing rebound through the guard chain once. A separate
            // forearm kick during recovery would peel one hand away from the grip.
            if (HasCourtWard && !isDownOrDefeated && (courtWard > 0f || CourtReply))
            {
                ApplyCourtWard(applyWeaponSettleNow ? weaponSettleAngle : 0f);
            }
            else if (applyWeaponSettleNow && forearmRightBone != null && Mathf.Abs(weaponSettleAngle) > 0.05f)
            {
                ApplyWorldDeltaRotation(forearmRightBone, weaponSettleAngle, pitchAxis);
            }

            // (b) Guard-break 气绝 dizzy: circular head wobble + drunken spine sway
            if (!isDownOrDefeated && DizzyTicks > 0 && StunTicks > 0 && headBone != null)
            {
                float t = statePulseTime * 5.6f;
                ApplyWorldDeltaRotation(headBone, 7f * Mathf.Sin(t), pitchAxis);
                ApplyWorldDeltaRotation(headBone, 10f * Mathf.Cos(t), rollAxis);
                if (spineBone != null) ApplyWorldDeltaRotation(spineBone, 5f * Mathf.Sin(t * 0.5f), rollAxis);
            }

            // (c) Look-At IK: head/chest track the opponent's head height ±20° (jump-ins, perches, juggles)
            bool canLook = HasLookTarget && !isDownOrDefeated && StunTicks == 0 && headBone != null;
            float targetPitch = 0f;
            if (canLook)
            {
                Vector3 hp = headBone.position;
                float dx = Mathf.Max(0.45f, Mathf.Abs(LookTarget.x - hp.x));
                targetPitch = Mathf.Clamp(Mathf.Atan2(LookTarget.y - hp.y, dx) * Mathf.Rad2Deg, -20f, 20f);
                if (CurrentMove != MoveId.None) targetPitch *= 0.5f;
            }
            if (!holdCutLook)
                lookPitchSmoothed = Mathf.Lerp(lookPitchSmoothed, targetPitch, 1f - Mathf.Exp(-dt * 9f));
            if (Mathf.Abs(lookPitchSmoothed) > 0.2f && !isDownOrDefeated)
            {
                if (chestBone != null) ApplyWorldDeltaRotation(chestBone, -0.30f * lookPitchSmoothed, pitchAxis);
                if (neckBone != null) ApplyWorldDeltaRotation(neckBone, -0.25f * lookPitchSmoothed, pitchAxis);
                if (headBone != null) ApplyWorldDeltaRotation(headBone, -0.45f * lookPitchSmoothed, pitchAxis);
            }

            // (d) All-HP Living Breathing & Samurai Stance Cadence (distinct living posture for all 4 heroes!)
            float hpFrac = MaxHealth > 0 ? Health / (float)MaxHealth : 1f;
            if (Health > 0 && !isDownOrDefeated && CurrentMove == MoveId.None && StunTicks == 0 && IaidoChargeTicks == 0 && DarkIncarnationReviveTicks == 0 && spineBone != null)
            {
                float lowHpK = hpFrac < 0.35f ? Mathf.Clamp01((0.35f - hpFrac) / 0.25f) : 0f;
                float baseFreq = Hero switch
                {
                    HeroId.XuXiao => 1.72f,
                    HeroId.SunDeng => 2.75f,
                    HeroId.LiuQuanwei => 2.35f,
                    _ => 2.05f
                };
                float baseAmp = Hero switch
                {
                    HeroId.XuXiao => 2.25f,
                    HeroId.SunDeng => 2.55f,
                    HeroId.LiuQuanwei => 2.35f,
                    _ => 2.05f
                };
                float breathFreq = Mathf.Lerp(baseFreq, 2.75f, lowHpK);
                float breath = Mathf.Sin(statePulseTime * breathFreq);
                float poiseWave = Mathf.Sin(statePulseTime * (baseFreq * 0.56f) + SideIndex * 1.3f);
                float weaponPoise = Mathf.Sin(statePulseTime * (baseFreq * 0.82f) + 0.7f);

                float spineBreath = baseAmp * (0.35f + 0.65f * breath) + lowHpK * (4.0f + 3.0f * lowHpK) * (0.6f + 0.4f * breath);
                float chestCounter = -baseAmp * 0.55f * breath - 2.5f * lowHpK * breath;
                float headCounter = -baseAmp * 0.48f * (0.35f + 0.65f * breath) - lowHpK * (3.0f + 2.0f * lowHpK) * (0.6f + 0.4f * breath);

                ApplyWorldDeltaRotation(spineBone, spineBreath, pitchAxis);
                if (chestBone != null) ApplyWorldDeltaRotation(chestBone, chestCounter, pitchAxis);
                if (headBone != null) ApplyWorldDeltaRotation(headBone, headCounter, pitchAxis);

                // Clavicle & weapon-hand micro-readiness cadence (eliminates mannequin stillness!)
                float clavWave = Mathf.Sin(statePulseTime * breathFreq - 0.40f) * (1.85f + 1.8f * lowHpK);
                if (clavicleLeftBone != null) ApplyWorldDeltaRotation(clavicleLeftBone, -clavWave, rollAxis);
                if (clavicleRightBone != null) ApplyWorldDeltaRotation(clavicleRightBone, clavWave, rollAxis);
                if (upperArmRightBone != null) ApplyWorldDeltaRotation(upperArmRightBone, 2.15f * weaponPoise, pitchAxis);
                if (forearmRightBone != null) ApplyWorldDeltaRotation(forearmRightBone, -2.65f * weaponPoise, pitchAxis);

                // Hero-differentiated samurai stance cadence
                if (Hero == HeroId.SunDeng)
                {
                    ApplyWorldDeltaRotation(spineBone, 2.65f * poiseWave, rollAxis);
                    if (chestBone != null) ApplyWorldDeltaRotation(chestBone, 2.20f * poiseWave * yawSign, Vector3.up);
                }
                else if (Hero == HeroId.LiuQuanwei)
                {
                    if (chestBone != null) ApplyWorldDeltaRotation(chestBone, 2.45f * poiseWave * yawSign, Vector3.up);
                    if (upperArmLeftBone != null) ApplyWorldDeltaRotation(upperArmLeftBone, 2.6f * poiseWave, pitchAxis);
                }
                else if (Hero == HeroId.XuXiao)
                {
                    if (chestBone != null) ApplyWorldDeltaRotation(chestBone, 1.55f * poiseWave * yawSign, Vector3.up);
                }
                else if (Hero == HeroId.WuYong && chestBone != null)
                {
                    ApplyWorldDeltaRotation(chestBone, 1.85f * poiseWave * yawSign, Vector3.up);
                    if (upperArmLeftBone != null) ApplyWorldDeltaRotation(upperArmLeftBone, -1.8f * weaponPoise, pitchAxis);
                }
            }
            else if (Health > 0 && !isDownOrDefeated && CurrentMove == MoveId.None && StunTicks == 0
                && IaidoChargeTicks > 0 && Hero == HeroId.WuYong && spineBone != null)
            {
                // Upper-body-only coiled Iaido draw tension (escalating subtle chest/blade tremor with tier — ZERO hip/leg distortion!)
                float chargeK = Mathf.Clamp01(IaidoChargeTicks / 50f);
                float coilBreath = Mathf.Sin(statePulseTime * (4.2f + chargeK * 3.8f));
                float bladeTremor = Mathf.Sin(statePulseTime * (22f + IaidoTier * 8f)) * (0.45f + chargeK * 1.15f);
                ApplyWorldDeltaRotation(spineBone, (1.6f + chargeK * 2.2f) + coilBreath * 0.75f, pitchAxis);
                if (chestBone != null) ApplyWorldDeltaRotation(chestBone, -(0.8f + chargeK * 1.4f) * yawSign, Vector3.up);
                if (clavicleRightBone != null) ApplyWorldDeltaRotation(clavicleRightBone, bladeTremor * 0.75f, rollAxis);
                if (forearmRightBone != null) ApplyWorldDeltaRotation(forearmRightBone, bladeTremor, pitchAxis);
            }

            // (e) Real Acceleration Weight Lean, Decel Knee Cushion & Weapon Arm Inertia (tracks real ground footwork!)
            float vxLocal = ComputeEffectiveWorldVelX() * yawSign;
            smoothedLocalVelX = Mathf.Lerp(smoothedLocalVelX, vxLocal, 1f - Mathf.Exp(-dt * 9.5f));
            float accelLocal = vxLocal - smoothedLocalVelX;
            bool groundedNeutral = !isDownOrDefeated && CurrentMove == MoveId.None && StunTicks == 0
                && KnockdownTicks == 0 && IaidoChargeTicks == 0 && DarkIncarnationReviveTicks == 0
                && transform.position.y < 0.08f && !IsCrouching;
            float targetLean = groundedNeutral
                ? Mathf.Clamp(vxLocal * 1.45f + accelLocal * 2.15f, -7.2f, 8.8f)
                : 0f;
            bodyLeanDeg = Mathf.Lerp(bodyLeanDeg, targetLean, 1f - Mathf.Exp(-dt * 12f));
            if (groundedNeutral && Mathf.Abs(bodyLeanDeg) > 0.15f && spineBone != null)
            {
                ApplyWorldDeltaRotation(spineBone, bodyLeanDeg * 0.65f, pitchAxis);
                if (chestBone != null) ApplyWorldDeltaRotation(chestBone, bodyLeanDeg * 0.35f, pitchAxis);
                if (headBone != null) ApplyWorldDeltaRotation(headBone, -bodyLeanDeg * 0.45f, pitchAxis);
            }
            if (groundedNeutral && Mathf.Abs(vxLocal) < 0.25f && Mathf.Abs(smoothedLocalVelX) > 0.55f)
            {
                float decelFlex = Mathf.Clamp(Mathf.Abs(smoothedLocalVelX) * 2.1f, 0f, 6.5f);
                if (kneeLeftBone != null) ApplyWorldDeltaRotation(kneeLeftBone, decelFlex, pitchAxis);
                if (kneeRightBone != null) ApplyWorldDeltaRotation(kneeRightBone, decelFlex, pitchAxis);
            }

            weaponLagVel = Mathf.Lerp(weaponLagVel, vxLocal, 1f - Mathf.Exp(-dt * 5f));
            float lag = Mathf.Clamp((vxLocal - weaponLagVel) * 3.2f, -12f, 12f);
            if (!isDownOrDefeated && CurrentMove == MoveId.None && StunTicks == 0 && IaidoChargeTicks == 0 && Mathf.Abs(lag) > 0.2f && forearmRightBone != null)
            {
                ApplyWorldDeltaRotation(forearmRightBone, -lag, pitchAxis);
            }

            // (f) Sun Deng 如意金箍棒 live stretch (bone scaled along its own staff axis; hitbox mirrors StaffStretch)
            if (Hero == HeroId.SunDeng && weaponBaseBone != null && weaponTipMarker != null && !IsBeastForm)
            {
                string bn = weaponBaseBone.name;
                bool isHandBone = bn.IndexOf("hand", StringComparison.OrdinalIgnoreCase) >= 0;
                if (!isHandBone)
                {
                    if (!weaponBaseRestScaleCaptured)
                    {
                        weaponBaseRestScale = weaponBaseBone.localScale;
                        weaponBaseRestScaleCaptured = true;
                    }
                    staffStretchVisual = Mathf.MoveTowards(staffStretchVisual, staffStretch, dt * 10f);
                    if (Mathf.Abs(staffStretchVisual - 1f) > 0.002f || weaponBaseBone.localScale != weaponBaseRestScale)
                    {
                        Vector3 axis = weaponTipMarker.localPosition;
                        float ax = Mathf.Abs(axis.x), ay = Mathf.Abs(axis.y), az = Mathf.Abs(axis.z);
                        Vector3 sc = weaponBaseRestScale;
                        if (ax >= ay && ax >= az) sc.x *= staffStretchVisual;
                        else if (ay >= az) sc.y *= staffStretchVisual;
                        else sc.z *= staffStretchVisual;
                        weaponBaseBone.localScale = sc;
                    }
                }
            }
        }

        // 瞬狱杀 per-beat sword swings: rising cut -> uppercut -> cross cut -> back cut -> finishing iaido
        // Exit and entry swings must be neighbours. The old high-to-cross
        // pair demanded a 177 degree upper-arm change inside one flash step.
        private static readonly string[] ShunGokuBeatClips = { "shogun_despotism", "weapon_down", "light1", "weapon_forward", "finisher" };
        private static readonly string[] ShunGokuBeatFallbacks = { "light2", "light1", "light1", "light2", "heavy" };

        private void DriveShunGokuSatsuClip(float t)
        {
            const float dashStart = UltimateCatalog.WuYongDashStartTick;
            const float catchTick = UltimateCatalog.WuYongCatchTick;
            const float spacing = UltimateCatalog.WuYongSlashSpacing;
            const int count = UltimateCatalog.WuYongSlashCount;

            if (t < dashStart)
            {
                // Readable iaido draw stance (the defender's reaction cue)
                float u = Mathf.Clamp01(t / dashStart);
                DriveClipNormalized("heavy_charge", 0.10f + 0.82f * u * (2f - u), "heavy");
                return;
            }
            if (t < catchTick)
            {
                float u = Mathf.Clamp01((t - dashStart) / (catchTick - dashStart));
                DriveClipNormalized("dash_forward", 0.05f + 0.65f * u, "heavy_charge");
                return;
            }
            if (!ShunGokuLocked)
            {
                // Whiff: full iaido cuts empty air, then an overextended (punishable) follow-through
                float u = Mathf.Clamp01((t - catchTick) / 46f);
                DriveClipNormalized("heavy", 0.30f + 0.68f * u, "finisher");
                return;
            }

            // Each beat window starts 2 ticks before its hit so the blade apex lands exactly on the scripted slash
            float anticipation = wuDisplay != null ? 2f : 0f;
            float rel = t - catchTick + anticipation;
            int beat = Mathf.Clamp(Mathf.FloorToInt(rel / spacing), 0, count - 1);
            float local = beat < count - 1
                ? Mathf.Clamp01((rel - beat * spacing) / spacing)
                : Mathf.Clamp01((rel - beat * spacing) / 22f);
            float peak = wuDisplay?.Contact(ShunGokuBeatClips[beat]) ?? 0f;
            if (peak > 0f)
            {
                float age = rel - beat * spacing;
                float untilHit = UltimateCatalog.WuYongFirstSlashTick - catchTick + anticipation;
                float phase = age <= untilHit
                    ? peak - (untilHit - age) * .025f
                    : Mathf.Lerp(peak, beat == count - 1 ? 1f : peak + .047f,
                        (age - untilHit) / (beat == count-1 ? 20f : spacing-untilHit));
                DriveClipNormalized(ShunGokuBeatClips[beat], phase, ShunGokuBeatFallbacks[beat]);
            }
            else
            {
                float eased = 1f - (1f - local) * (1f - local);
                DriveClipNormalized(ShunGokuBeatClips[beat], .22f + .56f * eased, ShunGokuBeatFallbacks[beat]);
            }
        }

        private void DriveClipNormalized(string primary, float normalized, string fallback)
        {
            if (legacyAnim == null) return;
            string resolved = ResolveClipName(primary, fallback);
            if (string.IsNullOrEmpty(resolved)) return;
            AnimationState st = legacyAnim[resolved];
            if (st == null || st.clip == null) return;

            st.wrapMode = WrapMode.ClampForever;
            st.speed = 0f;
            st.time = Mathf.Clamp01(normalized) * Mathf.Max(0.05f, st.clip.length);
            bool clipChanged = !string.Equals(activeClipName, resolved, StringComparison.Ordinal);
            if (clipChanged || !legacyAnim.isPlaying)
            {
                if (clipChanged)
                {
                    bool skipInstantProneSnap = string.Equals(primary, "knockdown", StringComparison.OrdinalIgnoreCase) && normalized > 0.50f;
                    if (skipInstantProneSnap)
                    {
                        ClearPoseInertialization(clearRenderedFlag: false);
                    }
                    else
                    {
                        float blendDur = string.Equals(primary, "guard", StringComparison.OrdinalIgnoreCase) ? 0.050f : 0.068f;
                        if (wuDisplay != null && UseCourtGuard && primary == "guard" && StunTicks == 0)
                        {
                            // The wider turn out of the finisher keeps its own fade.
                            if (wuDisplay.LeavingRise) blendDur = 8f / 60f;
                            else if (wuDisplay.LeavingFinisher) blendDur = 7f / 60f;
                            else if (wuDisplay.LeavingCrossing && CatchTicks == 0) blendDur = WuDisplayPose.RecoilLift;
                            else blendDur = SF4WuSwordForm.ChestSeconds;
                        }
                        if (Hero == HeroId.WuYong && CurrentMove == MoveId.Phase2Ultimate && ShunGokuLocked)
                            blendDur = MoveAge < UltimateCatalog.WuYongFirstSlashTick ? 2f / 60f : 4f / 60f;
                        CapturePoseInertialization(blendDur);
                    }
                }
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClipName = resolved;
            }
            st.time = SourceSeconds = Mathf.Clamp01(normalized) * st.clip.length;
            lastClipWasDriven = true;
            legacyAnim.Sample();
        }

        /// <summary>Deterministic clip sampler for automated 3A locomotion knee-flexion & cyclic loop-seam verification.</summary>
        public bool SampleClipNormalizedForTest(string clipKey, float normalized)
        {
            if (legacyAnim == null) return false;
            string resolved = ResolveClipName(clipKey, null);
            if (string.IsNullOrEmpty(resolved)) return false;
            AnimationState st = legacyAnim[resolved];
            if (st == null || st.clip == null) return false;
            ClearPoseInertialization(clearRenderedFlag: false);
            st.wrapMode = WrapMode.ClampForever;
            st.speed = 0f;
            st.time = Mathf.Clamp01(normalized) * Mathf.Max(0.05f, st.clip.length);
            legacyAnim.Play(resolved, PlayMode.StopAll);
            activeClipName = resolved;
            legacyAnim.Sample();
            return true;
        }

        // The old grounded opener spun the trunk away from the planted
        // sword arm. Use the first step of the lunge with its own short
        // diagonal grip track. Air, other fighters and legacy rigs keep light1.
        private bool UseStepCut => UseCourtGuard && !MoveStartedAirborne && wuDisplay != null &&
            clipLookup.ContainsKey("weapon_forward") && wuDisplay.Contact("weapon_forward") > 0f;

        // Keep the same exact-tick light1 sample for the combat sweep. Its
        // hilt and tip determine both reach and which part of the blade hits.
        // Only the post-animation render pass needs the forward footwork.
        private void SampleStepCut()
        {
            if (CurrentMove != MoveId.Jab || !UseStepCut || legacyAnim == null || introPoseActive ||
                StunTicks > 0 || IsDefeatedNow || IsGrappleVictim || KnockdownTicks > 0) return;
            var step = legacyAnim[clipLookup["weapon_forward"]];
            if (step == null || step.clip == null) return;
            var motion = step.clip;
            float contact = wuDisplay.Contact("weapon_forward") * motion.length;
            int start = SF4HeroCatalog.FrameData(Hero, MoveId.WeaponForward).startup;
            float time = contact + (MoveAge - start) / 60f;
            motion.SampleAnimation(legacyAnim.gameObject, Mathf.Clamp(time, 0f, motion.length));
        }

        private void ResolveMoveClipNames(MoveId move, out string primary, out string fallback)
        {
            primary = move switch
            {
                MoveId.Jab => "light1",
                MoveId.Cross => "light2",
                MoveId.Finisher => "finisher",
                MoveId.Heavy => "heavy",
                MoveId.WeaponForward => "weapon_forward",
                MoveId.WeaponUp => "weapon_up",
                MoveId.WeaponDown => "weapon_down",
                MoveId.WeaponBack => "weapon_back",
                MoveId.Kick => "kick",
                MoveId.KickForward => "kick_forward",
                MoveId.KickUp => "kick_up",
                MoveId.KickDown => "kick_down",
                MoveId.KickBack => "kick_back",
                MoveId.WakeupKick => "wakeup_kick",
                MoveId.ThrowForward or MoveId.ThrowBack => "throw",
                MoveId.RollForward => "roll_forward",
                MoveId.RollBack => "roll_back",
                MoveId.DashForward => "dash_forward",
                MoveId.DashBack => "dash_back",
                MoveId.Ranged => Hero switch
                {
                    HeroId.XuXiao => "shadow_ranged_chain",
                    HeroId.SunDeng => "monkey_climb_stance",
                    _ => "skill1"
                },
                MoveId.MonkeyAscensionPlunge => "monkey_climb_forward",
                MoveId.ShogunFierce => "shogun_fierce",
                MoveId.ShogunDespotism => "shogun_despotism",
                MoveId.LegionShadowForward => "skill2",
                MoveId.LegionShadowDown => "ultimate",
                MoveId.MonkeyHeavenlyPillar => "monkey_climb_pillar",
                MoveId.EmperorTransform => "emperor_transition",
                MoveId.EmperorBeastLunge => "skill2",
                MoveId.EmperorBeastJump => "ultimate",
                MoveId.ShadowArt => Hero switch
                {
                    HeroId.WuYong => "shogun_fierce",
                    HeroId.LiuQuanwei => "emperor_transition",
                    HeroId.SunDeng => "monkey_climb_pillar",
                    _ => "skill2"
                },
                MoveId.Phase2Ultimate => Hero switch
                {
                    HeroId.SunDeng => "monkey_climb_pillar",
                    _ => "ultimate"
                },
                _ => "idle"
            };

            fallback = move switch
            {
                MoveId.WeaponForward => "weapon_forward",
                MoveId.KickBack => "kick",
                MoveId.WakeupKick => "kick_down",
                MoveId.MonkeyAscensionPlunge => "skill2",
                MoveId.ShogunDespotism => "shogun_fierce",
                MoveId.LegionShadowForward => "weapon_forward",
                MoveId.LegionShadowDown => "skill2",
                MoveId.MonkeyHeavenlyPillar => "ultimate",
                MoveId.EmperorTransform => "skill2",
                MoveId.EmperorBeastLunge => "weapon_forward",
                MoveId.EmperorBeastJump => "skill2",
                MoveId.Ranged => "skill1",
                MoveId.ShadowArt => "skill2",
                MoveId.Phase2Ultimate => Hero == HeroId.WuYong ? "shogun_fierce" : "skill2",
                _ => "light1"
            };
        }

        public void SampleBladeSegment(out Vector3 prevBase, out Vector3 prevTip, out Vector3 curBase, out Vector3 curTip)
        {
            if (weaponBaseMarker != null && weaponTipMarker != null)
            {
                curBase = weaponBaseMarker.position;
                curTip = weaponTipMarker.position;
            }
            else if (weaponBaseBone != null && weaponTipMarker != null)
            {
                curBase = weaponBaseBone.position;
                curTip = weaponTipMarker.position;
            }
            else
            {
                float reach = SF4Collision.WeaponLengthMeters(Hero, IsBeastForm);
                curBase = transform.position + new Vector3(Facing * 0.22f, 1.12f, 0f);
                curTip = curBase + new Vector3(Facing * reach, 0.08f, 0f);
            }

            if (!hasPrevBladeSample)
            {
                prevBase = curBase;
                prevTip = curTip;
                hasPrevBladeSample = true;
            }
            else
            {
                prevBase = prevWeaponBase;
                prevTip = prevWeaponTip;
            }

            prevWeaponBase = curBase;
            prevWeaponTip = curTip;
        }

        public Vector3 PeekWeaponTipPosition()
        {
            if (weaponTipMarker != null) return weaponTipMarker.position;
            if (weaponBaseBone != null) return weaponBaseBone.position + weaponBaseBone.up * SF4Collision.WeaponLengthMeters(Hero, IsBeastForm);
            float reach = SF4Collision.WeaponLengthMeters(Hero, IsBeastForm);
            return transform.position + new Vector3(Facing * (0.22f + reach), 1.20f, 0f);
        }

        public Vector3 SampleStrikeLimbPosition(bool isKick)
        {
            if (isKick)
            {
                if (footRightBone != null) return footRightBone.position;
                if (footLeftBone != null) return footLeftBone.position;
                return transform.position + new Vector3(Facing * 1.15f, 0.85f, 0f);
            }
            return PeekWeaponTipPosition();
        }

        public void ResetBladeSample()
        {
            hasPrevBladeSample = false;
            wasHitStopFrozen = false;
            bladeTrail?.Clear();
            leftBladeTrail?.Clear();
            if (telegraphGlintGo != null) telegraphGlintGo.SetActive(false);
        }

        private void BuildTelegraphGlint()
        {
            if (telegraphGlintGo != null) return;
            var go = GameObject.CreatePrimitive(PrimitiveType.Quad);
            go.name = $"SF4_TelegraphGlint_{SideIndex}";
            var col = go.GetComponent<Collider>();
            if (col != null)
            {
                if (Application.isPlaying) Destroy(col);
                else DestroyImmediate(col);
            }
            go.transform.SetParent(transform.parent != null ? transform.parent : transform, false);
            go.transform.localScale = Vector3.one * 0.42f;

            var mr = go.GetComponent<MeshRenderer>();
            Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX") ?? Shader.Find("Universal Render Pipeline/Unlit");
            var tex = Resources.Load<Texture2D>("VFX/Textures/vfx_hit_flare");
            if (mr != null && sh != null)
            {
                telegraphGlintMat = new Material(sh) { name = $"SF4_TelegraphGlintMat_{SideIndex}" };
                telegraphGlintMat.renderQueue = 3032;
                if (tex != null && telegraphGlintMat.HasProperty("_MainTex")) telegraphGlintMat.SetTexture("_MainTex", tex);
                if (telegraphGlintMat.HasProperty("_Grid")) telegraphGlintMat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
                if (telegraphGlintMat.HasProperty("_Progress")) telegraphGlintMat.SetFloat("_Progress", 0f);
                if (telegraphGlintMat.HasProperty("_SrcBlend")) telegraphGlintMat.SetFloat("_SrcBlend", 5f); // SrcAlpha
                if (telegraphGlintMat.HasProperty("_DstBlend")) telegraphGlintMat.SetFloat("_DstBlend", 1f); // One (Additive)
                if (telegraphGlintMat.HasProperty("_Tint")) telegraphGlintMat.SetVector("_Tint", new Vector4(3.2f, 1.15f, 0.30f, 1f));
                mr.sharedMaterial = telegraphGlintMat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
            }
            go.SetActive(false);
            telegraphGlintGo = go;
        }

        private void OnDestroy()
        {
            bladeTrail?.Dispose();
            bladeTrail = null;
            leftBladeTrail?.Dispose();
            leftBladeTrail = null;
            if (telegraphGlintGo != null)
            {
                if (Application.isPlaying) Destroy(telegraphGlintGo);
                else DestroyImmediate(telegraphGlintGo);
                telegraphGlintGo = null;
            }
            if (telegraphGlintMat != null)
            {
                if (Application.isPlaying) Destroy(telegraphGlintMat);
                else DestroyImmediate(telegraphGlintMat);
                telegraphGlintMat = null;
            }
            for (int i = 0; i < paladinCapeOwnedAssets.Count; i++)
            {
                if (paladinCapeOwnedAssets[i] == null) continue;
                if (Application.isPlaying) Destroy(paladinCapeOwnedAssets[i]);
                else DestroyImmediate(paladinCapeOwnedAssets[i]);
            }
            paladinCapeOwnedAssets.Clear();
        }

        /// <summary>Returns the current world Y of the lowest physical boot sole marker (used by automated grounding verification).</summary>
        private float walkSoleFloorL = 0.002f;
    private float walkSoleFloorR = 0.002f;
    private float legGroundIkBlend = 0f;
    private bool walkSoleFloorPrimed = false;

    private static void SymmetrizeSoleMarkers(Transform footL, Transform soleL, Transform footR, Transform soleR, Transform modelRoot)
    {
        if (footL == null || soleL == null || footR == null || soleR == null || modelRoot == null) return;
        Vector3 fl = modelRoot.InverseTransformPoint(footL.position);
        Vector3 sl = modelRoot.InverseTransformPoint(soleL.position);
        Vector3 fr = modelRoot.InverseTransformPoint(footR.position);
        Vector3 sr = modelRoot.InverseTransformPoint(soleR.position);
        float dropL = Mathf.Max(0.025f, fl.y - sl.y);
        float dropR = Mathf.Max(0.025f, fr.y - sr.y);
        float sharedDrop = Mathf.Clamp(Mathf.Min(dropL, dropR), 0.03f, 0.125f);
        soleL.localPosition = footL.InverseTransformPoint(modelRoot.TransformPoint(new Vector3(fl.x, fl.y - sharedDrop, fl.z)));
        soleR.localPosition = footR.InverseTransformPoint(modelRoot.TransformPoint(new Vector3(fr.x, fr.y - sharedDrop, fr.z)));
    }

    private void ApplyBipedalFootGroundingIK(bool isDownOrDefeated)
    {
        if (thighLeftBone == null || kneeLeftBone == null || footLeftBone == null || soleLeftMarker == null ||
            thighRightBone == null || kneeRightBone == null || footRightBone == null || soleRightMarker == null)
        {
            return;
        }

        float dt = Mathf.Clamp(lastVisualDt > 0f ? lastVisualDt : (1f / 60f), 0.001f, 0.05f);
        if (crouchBlend > .0001f && !isDownOrDefeated && !IsGrappleVictim)
        {
            // Keep the support polygon from the start of the hold. Targets live
            // in fighter space, so pushes and side changes move both boots together.
            if (!crouchPlanted || Facing != crouchFacing)
            {
                crouchLeft = transform.InverseTransformPoint(soleLeftMarker.position);
                crouchRight = transform.InverseTransformPoint(soleRightMarker.position);
                crouchLeftBoot = Quaternion.Inverse(transform.rotation) * footLeftBone.rotation;
                crouchRightBoot = Quaternion.Inverse(transform.rotation) * footRightBone.rotation;
                crouchFacing = Facing;
                crouchPlanted = true;
            }
            footLockLActive = footLockRActive = walkSoleFloorPrimed = false;
            legGroundIkBlend = 1f;
            float t = Mathf.SmoothStep(0f,1f,crouchBlend);
            float room = Mathf.Min(AvailableDrop(thighLeftBone,kneeLeftBone,footLeftBone),
                                   AvailableDrop(thighRightBone,kneeRightBone,footRightBone));
            modelRoot.position -= Vector3.up * (t * room);
            PlantCrouchLeg(thighLeftBone,kneeLeftBone,footLeftBone,soleLeftMarker,crouchLeft,crouchLeftBoot,t);
            PlantCrouchLeg(thighRightBone,kneeRightBone,footRightBone,soleRightMarker,crouchRight,crouchRightBoot,t);
            return;
        }
        crouchPlanted = false;
        bool groundedLocomotion = !introPoseActive && !isDownOrDefeated && !IsGrappleVictim && !IsMonkeyPerched
            && CurrentMove == MoveId.None && StunTicks == 0 && KnockdownTicks == 0
            && IaidoChargeTicks == 0 && DarkIncarnationReviveTicks == 0
            && transform.position.y < 0.045f && !IsCrouching && crouchBlend < 0.05f;

        legGroundIkBlend = Mathf.MoveTowards(legGroundIkBlend, groundedLocomotion ? 1f : 0f, dt * (groundedLocomotion ? 9.5f : 28f));
        if (legGroundIkBlend <= 0.002f)
        {
            walkSoleFloorPrimed = false;
            footLockLActive = false;
            footLockRActive = false;
            return;
        }

        float soleLY = soleLeftMarker.position.y;
        float soleRY = soleRightMarker.position.y;
        bool isWalking = string.Equals(desiredLocomotionClip, "walk", StringComparison.Ordinal)
            || string.Equals(desiredLocomotionClip, "backstep", StringComparison.Ordinal);

        float desiredLY;
        float desiredRY;
        float lockDeltaXL = 0f;
        float lockDeltaXR = 0f;
        if (!isWalking)
        {
            walkSoleFloorPrimed = false;
            footLockLActive = false;
            footLockRActive = false;
            desiredLY = 0.002f;
            desiredRY = 0.002f;
        }
        else
        {
            if (!walkSoleFloorPrimed)
            {
                walkSoleFloorL = soleLY;
                walkSoleFloorR = soleRY;
                walkSoleFloorPrimed = true;
            }
            if (soleLY < walkSoleFloorL) walkSoleFloorL = soleLY;
            else walkSoleFloorL = Mathf.MoveTowards(walkSoleFloorL, soleLY, dt * 0.085f);

            if (soleRY < walkSoleFloorR) walkSoleFloorR = soleRY;
            else walkSoleFloorR = Mathf.MoveTowards(walkSoleFloorR, soleRY, dt * 0.085f);

            float liftL = Mathf.Clamp(soleLY - walkSoleFloorL, 0f, 0.054f);
            float liftR = Mathf.Clamp(soleRY - walkSoleFloorR, 0f, 0.054f);
            float stanceBias = Mathf.Min(liftL, liftR);
            float relLiftL = Mathf.Max(0f, liftL - stanceBias);
            float relLiftR = Mathf.Max(0f, liftR - stanceBias);
            desiredLY = 0.002f + relLiftL;
            desiredRY = 0.002f + relLiftR;

            // True Stance-Foot World-X Ground Locking: pin the grounded stance boot to stone within anatomical stride reach (kills ice-skating!)
            bool plantL = relLiftL < 0.012f;
            bool plantR = relLiftR < 0.012f;
            if (plantL)
            {
                if (!footLockLActive)
                {
                    footLockWorldXL = soleLeftMarker.position.x;
                    footLockLActive = true;
                }
                float rawDx = footLockWorldXL - soleLeftMarker.position.x;
                lockDeltaXL = Mathf.Clamp(rawDx, -0.14f, 0.14f) * 0.72f;
                if (Mathf.Abs(rawDx) > 0.16f) footLockWorldXL = soleLeftMarker.position.x + Mathf.Sign(rawDx) * 0.14f;
            }
            else
            {
                footLockLActive = false;
            }

            if (plantR)
            {
                if (!footLockRActive)
                {
                    footLockWorldXR = soleRightMarker.position.x;
                    footLockRActive = true;
                }
                float rawDx = footLockWorldXR - soleRightMarker.position.x;
                lockDeltaXR = Mathf.Clamp(rawDx, -0.14f, 0.14f) * 0.72f;
                if (Mathf.Abs(rawDx) > 0.16f) footLockWorldXR = soleRightMarker.position.x + Mathf.Sign(rawDx) * 0.14f;
            }
            else
            {
                footLockRActive = false;
            }
        }

        float ankleDropL = Mathf.Max(0.02f, footLeftBone.position.y - soleLeftMarker.position.y);
        float ankleDropR = Mathf.Max(0.02f, footRightBone.position.y - soleRightMarker.position.y);
        float maxReachL = (Vector3.Distance(thighLeftBone.position, kneeLeftBone.position)
            + Vector3.Distance(kneeLeftBone.position, footLeftBone.position)) * 0.985f + ankleDropL;
        float maxReachR = (Vector3.Distance(thighRightBone.position, kneeRightBone.position)
            + Vector3.Distance(kneeRightBone.position, footRightBone.position)) * 0.985f + ankleDropR;

        float deficitL = (thighLeftBone.position.y - desiredLY) - maxReachL;
        float deficitR = (thighRightBone.position.y - desiredRY) - maxReachR;
        float rootSink = Mathf.Clamp(Mathf.Max(0f, Mathf.Max(deficitL, deficitR)), 0f, 0.25f) * legGroundIkBlend;
        if (rootSink > 0.001f)
        {
            Vector3 mp = modelRoot.localPosition;
            mp.y -= rootSink;
            modelRoot.localPosition = mp;
        }

        Vector3 forwardHint = new Vector3(Facing >= 0f ? 1f : -1f, 0f, 0f);
        SolveTwoBoneLegIK(thighLeftBone, kneeLeftBone, footLeftBone, soleLeftMarker, lockDeltaXL, desiredLY, legGroundIkBlend, forwardHint);
        SolveTwoBoneLegIK(thighRightBone, kneeRightBone, footRightBone, soleRightMarker, lockDeltaXR, desiredRY, legGroundIkBlend, forwardHint);
    }

    private static float AvailableDrop(Transform hip, Transform knee, Transform foot)
    {
        float length = Vector3.Distance(hip.position,knee.position)+Vector3.Distance(knee.position,foot.position);
        // Keep hips clear of the boot even in the lowest guard pose.
        return Mathf.Min(.32f, .31f * length, Mathf.Max(0f,hip.position.y-foot.position.y-.30f*length));
    }

    private void PlantCrouchLeg(Transform hip, Transform knee, Transform foot, Transform sole,
                                Vector3 anchor, Quaternion boot, float amount)
    {
        // Lock the boot frame, not just its pivot. The sole may be off-centre.
        // Use the updated sole position to calculate the ankle displacement.
        foot.rotation = Quaternion.Slerp(foot.rotation, transform.rotation * boot, amount);
        Vector3 toward = transform.TransformPoint(anchor)-sole.position;
        toward.y = 0f;
        // Some idle captures shift over 40 cm. Clamp the resulting limb reach
        // in the solver instead of allowing a fixed translation cap to slide a foot.
        toward *= amount;
        Vector3 pole = Vector3.ProjectOnPlane(foot.position-hip.position,Vector3.up);
        if (pole.sqrMagnitude < .0025f) pole = transform.forward;
        SolveTwoBoneLegIK(hip,knee,foot,sole,toward.x,.002f,1f,pole.normalized,toward.z,true);
    }

    private static void SolveTwoBoneLegIK(
        Transform thigh, Transform knee, Transform foot, Transform sole,
        float deltaX, float targetSoleY, float weight, Vector3 forwardKneeFallback, float deltaZ = 0f, bool planted = false)
    {
        Vector3 hipPos = thigh.position;
        Vector3 kneePos = knee.position;
        Vector3 anklePos = foot.position;
        float deltaY = (targetSoleY - sole.position.y) * weight;
        float dx = deltaX * weight;
        if (Mathf.Abs(deltaY) < 0.0015f && Mathf.Abs(dx) < 0.002f && Mathf.Abs(deltaZ) < .002f) return;

        float lenUpper = Vector3.Distance(hipPos, kneePos);
        float lenLower = Vector3.Distance(kneePos, anklePos);
        if (lenUpper < 0.05f || lenLower < 0.05f) return;

        Quaternion savedFootRot = foot.rotation;
        Vector3 curChain = anklePos - hipPos;
        float curDist = curChain.magnitude;
        if (curDist < 0.05f) return;

        Vector3 targetAnkle = anklePos + new Vector3(dx, deltaY, deltaZ);
        Vector3 tgtChain = targetAnkle - hipPos;
        float minReach = Mathf.Abs(lenUpper - lenLower) + 0.025f;
        float maxReach = (lenUpper + lenLower) * 0.994f;
        float tgtDist = Mathf.Clamp(tgtChain.magnitude, minReach, maxReach);
        Vector3 curDir = curChain / curDist;
        Vector3 tgtDir = tgtChain.sqrMagnitude > 1e-6f ? tgtChain.normalized : curDir;

        // Preserve the clip's authentic 3D knee bend plane whenever the leg has real bend (>= 2cm),
        // even in open-hip side-on samurai/martial stances where one knee opens away from +Facing!
        // Only fall back to forwardKneeFallback when the leg is nearly colinear (< 2cm bend).
        Vector3 curBend = kneePos - (hipPos + curDir * Vector3.Dot(kneePos - hipPos, curDir));
        if (curBend.sqrMagnitude < 0.0004f)
        {
            curBend = Vector3.ProjectOnPlane(forwardKneeFallback, curDir);
        }
        Quaternion chainSwing = Quaternion.FromToRotation(curDir, tgtDir);
        Vector3 bendNormal = Vector3.ProjectOnPlane(chainSwing * curBend, tgtDir);
        if (bendNormal.sqrMagnitude < 1e-5f) bendNormal = Vector3.ProjectOnPlane(forwardKneeFallback, tgtDir);
        bendNormal.Normalize();

        float cosA = Mathf.Clamp((lenUpper * lenUpper + tgtDist * tgtDist - lenLower * lenLower) / (2f * lenUpper * tgtDist), -0.999f, 0.999f);
        float sinA = Mathf.Sqrt(Mathf.Max(0f, 1f - cosA * cosA));
        Vector3 solvedKnee = hipPos + tgtDir * (cosA * lenUpper) + bendNormal * (sinA * lenUpper);
        Vector3 solvedAnkle = hipPos + tgtDir * tgtDist;

        Vector3 oldUpper = (kneePos - hipPos).normalized;
        Vector3 newUpper = (solvedKnee - hipPos).normalized;
        Quaternion thighDelta = Quaternion.FromToRotation(oldUpper, newUpper);
        thighDelta.ToAngleAxis(out float thighAng, out Vector3 thighAxis);
        if (thighAng > 180f) { thighAng = 360f - thighAng; thighAxis = -thighAxis; }
        float thighLimit = planted ? 54f : 26f;
        if (thighAng > thighLimit && thighAxis.sqrMagnitude > 1e-4f)
        {
            thighDelta = Quaternion.AngleAxis(thighLimit, thighAxis.normalized);
        }
        thigh.rotation = thighDelta * thigh.rotation;

        Vector3 updatedKnee = knee.position;
        Vector3 oldLower = (foot.position - updatedKnee).normalized;
        Vector3 newLower = (solvedAnkle - updatedKnee).normalized;
        if (oldLower.sqrMagnitude > 0.5f && newLower.sqrMagnitude > 0.5f)
        {
            Quaternion kneeDelta = Quaternion.FromToRotation(oldLower, newLower);
            kneeDelta.ToAngleAxis(out float kneeAng, out Vector3 kneeAxis);
            if (kneeAng > 180f) { kneeAng = 360f - kneeAng; kneeAxis = -kneeAxis; }
            float kneeLimit = planted ? 89f : 32f;
            if (kneeAng > kneeLimit && kneeAxis.sqrMagnitude > 1e-4f)
            {
                kneeDelta = Quaternion.AngleAxis(kneeLimit, kneeAxis.normalized);
            }
            knee.rotation = kneeDelta * knee.rotation;
        }
        foot.rotation = planted ? savedFootRot : Quaternion.Slerp(foot.rotation, savedFootRot, 0.88f);
    }

    public float GetLowestSoleWorldY()
        {
            float low = float.MaxValue;
            if (soleLeftMarker != null) low = Mathf.Min(low, soleLeftMarker.position.y);
            if (soleRightMarker != null) low = Mathf.Min(low, soleRightMarker.position.y);
            if (low == float.MaxValue) low = transform.position.y;
            return low;
        }

        /// <summary>
        /// Measures how many degrees the fighter's head is pitched backward (chin snapped upward along -Facing).
        /// Used both by the anatomical hitstun chin-clamp and by automated 60Hz verification tests!
        /// </summary>
        public float GetHeadBackwardPitchDeg()
        {
            if (headBone == null) return 0f;
            Vector3 localUp = hasHeadLocalUpAxis ? headLocalUpAxis : Vector3.up;
            Vector3 worldHeadUp = headBone.TransformDirection(localUp);
            Vector3 fwd = new Vector3(Facing >= 0f ? 1f : -1f, 0f, 0f);
            float backComp = Vector3.Dot(worldHeadUp, -fwd);
            float upComp = Mathf.Max(0.05f, worldHeadUp.y);
            return Mathf.Atan2(backComp, upComp) * Mathf.Rad2Deg;
        }

        public void UpdateVisuals(float dt, float shadowWorldBlend, bool hitStopFrozen, float animTimeScale,
            bool landedCut = false)
        {
            // The impact sample still looks at the defender. Once planted,
            // keep its pitch even as the target recoils during hit stop.
            holdCutLook = holdCutOnStop && hitStopFrozen && landedCut;
            holdCutOnStop = hitStopFrozen && landedCut;
            bool enteringHitStop = hitStopFrozen && !wasHitStopFrozen;
            wasHitStopFrozen = hitStopFrozen;
            hitStopFrozenNow = hitStopFrozen;

            float clampedScale = Mathf.Clamp(animTimeScale, 0.05f, 1.35f);
            lastScaledDt = hitStopFrozen ? 0f : dt * clampedScale;
            if (springBone != null) springBone.ExternalTimeScale = hitStopFrozen ? 0f : clampedScale;
            if (meshCloth != null)
            {
                meshCloth.ExternalTimeScale = hitStopFrozen ? 0f : clampedScale;
                meshCloth.SetFacing(Facing);
            }
            bool groundedNeutralNow = !introPoseActive && !IsDefeatedNow && CurrentMove == MoveId.None
                && StunTicks == 0 && KnockdownTicks == 0 && IaidoChargeTicks == 0 && DarkIncarnationReviveTicks == 0
                && transform.position.y < 0.08f && !IsCrouching;
            physicsRig.StepActiveSprings(
                dt * clampedScale,
                ComputeEffectiveWorldVelX(),
                Facing,
                groundedNeutralNow,
                hitStopFrozen,
                KnockdownTicks > 0 || IsDefeatedNow);
            statePulseTime += dt;
            float baseYaw = Facing >= 0f ? 90f : -90f;
            transform.rotation = Quaternion.Euler(0f, baseYaw + facingYawOffsetDeg + (IsGrappleVictim ? grappleYawOffset : 0f), 0f);

            // Only advance Unity's automatic Animation playback for looping locomotion clips (idle/walk/backstep/victory).
            // Combat attacks, stun, knockdown, defeat, grapple, jump, perch, and intro are driven explicitly!
            bool drivenExplicitly = introPoseActive
                || IsDefeatedNow
                || IsGrappleVictim
                || CurrentMove != MoveId.None
                || DarkIncarnationReviveTicks > 0
                || IaidoChargeTicks > 0
                || IsMonkeyPerched
                || KnockdownTicks > 0
                || StunTicks > 0
                || transform.position.y > 0.08f;

            float strideScale = 1f;
            if (!hitStopFrozen && !drivenExplicitly
                && (string.Equals(desiredLocomotionClip, "walk", StringComparison.Ordinal)
                    || string.Equals(desiredLocomotionClip, "backstep", StringComparison.Ordinal)))
            {
                float refWalk = Mathf.Max(1.8f, SF4HeroCatalog.WalkSpeed(Hero, IsBeastForm));
                float actualSpeed = Mathf.Abs(ComputeEffectiveWorldVelX());
                strideScale = actualSpeed > 0.15f ? Mathf.Clamp(actualSpeed / refWalk, 0.72f, 1.38f) : 0.85f;
            }
            currentAnimSpeed = (hitStopFrozen || drivenExplicitly) ? 0f : (clampedScale * strideScale);
            if (legacyAnim != null && !string.IsNullOrEmpty(activeClipName))
            {
                AnimationState st = legacyAnim[activeClipName];
                if (st != null)
                {
                    st.speed = currentAnimSpeed;
                }
            }

#if UNITY_EDITOR
            // Edit-mode fixed ticks run without the player loop. Advance the
            // actual legacy animation once before additive visual corrections.
            if (!Application.isPlaying && legacyAnim != null && !string.IsNullOrEmpty(activeClipName))
            {
                var editState = legacyAnim[activeClipName];
                if (editState != null)
                {
                    if (!lastClipWasDriven) editState.time += dt * currentAnimSpeed;
                    legacyAnim.Sample();
                }
            }
#endif
            if (hitStopFrozen)
            {
                tremorPhase += dt * 188.49556f; // Exact pi rad/frame at 60Hz -> Cos(k*pi) alternates -1/+1 cleanly!
                bool isVictimHit = StunTicks > 0 || DizzyTicks > 0 || KnockdownTicks > 0 || IsDefeatedNow;
                // GOTY Sprint 1 HitStop 60Hz Vibro-Jitter: crisp decaying ±1.5cm alternating bone recoil during freeze frames!
                if (hitJitterAmp > 0.0005f)
                {
                    hitJitterTime += dt;
                    float env = Mathf.Exp(-hitJitterTime * 6.5f);
                    float alt = Mathf.Cos(tremorPhase);
                    float jx = hitJitterDir * hitJitterAmp * env * (0.45f + 0.55f * alt);
                    float jy = hitJitterAmp * 0.30f * env * Mathf.Sin(tremorPhase * 1.73f + 0.6f);
                    float jz = isVictimHit ? (0.015f * env * alt) : 0f;
                    CurrentJitterOffset = new Vector3(jx, jy, jz);
                }
                else if (isVictimHit)
                {
                    hitJitterTime += dt;
                    float env = Mathf.Exp(-hitJitterTime * 7.2f);
                    float alt = Mathf.Cos(tremorPhase);
                    CurrentJitterOffset = new Vector3(alt * 0.015f * env, 0f, -alt * 0.012f * env);
                }
                else
                {
                    CurrentJitterOffset = Vector3.zero;
                }
            }
            else
            {
                tremorPhase = 0f;
                if (hitJitterAmp > 0f) hitJitterAmp = Mathf.MoveTowards(hitJitterAmp, 0f, dt * 0.6f);
                hitJitterTime = 0f;
                CurrentJitterOffset = Vector3.zero;
                // Contact burn fades fast once hitstop releases (~0.16s)
                if (impactContactW > 0f) impactContactW = Mathf.MoveTowards(impactContactW, 0f, dt * 6.2f);
                // Hold impact flash crisp across hitstop freeze frames; only decay once hitstop releases!
                impactFlashWeight = Mathf.MoveTowards(impactFlashWeight, 0f, dt * 5.8f);
            }

            bool canPlant = !introPoseActive && !IsDefeatedNow && !IsGrappleVictim && !IsMonkeyPerched
                && transform.position.y < .045f && KnockdownTicks == 0 && StunTicks == 0
                && DarkIncarnationReviveTicks == 0 && IaidoChargeTicks == 0 && CurrentMove == MoveId.None;
            // Never drag a planted knee along with a roll, launch or low cut.
            if (!canPlant) crouchBlend = 0f;
            else if (!hitStopFrozen) crouchBlend = Mathf.MoveTowards(crouchBlend, IsCrouching ? 1f : 0f, dt * 6.5f);

            // Ghost of Tsushima Natural Visual State Signals: ZERO plastic cyan idle glow; burnished gold Hyper Armor; crisp crimson Unblockable!
            bool hyperArmorNow = IsHyperArmored;
            MoveFrameData curData = CurrentMove != MoveId.None
                ? SF4HeroCatalog.FrameData(Hero, CurrentMove, IsBeastForm, MoveChargeTicks)
                : default;
            StepCourtWard(curData, hitStopFrozen ? 0f : dt * clampedScale);
            bool unblockableGlowNow = (CurrentMove != MoveId.None && curData.breaksBlock && MoveAge < curData.startup + curData.active)
                || (Hero == HeroId.WuYong && IaidoChargeTicks >= 16);
            bool shadowEmpowerNow = SF4HeroCatalog.IsShadowMove(CurrentMove) || IsBeastForm || ShadowEmpowerTicks > 0 || MonkeyAuraTicks > 0;
            float pulse = 0.5f + 0.5f * Mathf.Sin(statePulseTime * 22f);

            float effectiveFlash = impactFlashWeight;
            Color effectiveFlashCol = impactFlashColor;
            Color rim = (hasDualStanceAura && dualStanceIsB)
                ? dualStanceAuraColor
                : new Color(0.95f, 0.88f, 0.74f, 1f);
            float rimIntensity = (hasDualStanceAura && dualStanceIsB) ? 0.24f : 0.06f;

            if (hyperArmorNow)
            {
                // Refined burnished imperial gold filigree rim — NEVER chalky white plaster washout!
                effectiveFlash = Mathf.Max(effectiveFlash, 0.04f + 0.03f * pulse);
                if (impactFlashWeight < 0.25f) effectiveFlashCol = new Color(1.38f, 1.06f, 0.48f, 1f);
                rim = new Color(2.15f, 1.56f, 0.56f, 1f);
                rimIntensity = 0.78f + 0.22f * pulse;
            }
            else if (unblockableGlowNow)
            {
                effectiveFlash = Mathf.Max(effectiveFlash, 0.06f + 0.04f * pulse);
                if (impactFlashWeight < 0.25f) effectiveFlashCol = new Color(2.10f, 0.72f, 0.22f, 1f);
                rim = new Color(2.85f, 0.88f, 0.22f, 1f);
                rimIntensity = 1.08f + 0.26f * pulse;
            }
            else if (shadowEmpowerNow)
            {
                rim = SF4HeroCatalog.SignatureHdrColor(Hero);
                rimIntensity = IsBeastForm ? 1.05f : 0.78f;
            }

            float effectiveShadow = Mathf.Max(shadowWorldBlend, IsBeastForm ? 0.44f : (ShadowEmpowerTicks > 0 || MonkeyAuraTicks > 0 ? 0.28f : 0f));

            // Dedicated weapon-only HDR edge glow (Iaido gold charge, Parry cold steel, Forge steel sheen, Dual-Stance, Shadow blaze)
            float weaponGlow = forgeSteelIndex > 0 ? 0.26f : (hasDualStanceAura && dualStanceIsB ? 0.24f : 0.08f);
            Color weaponGlowCol = forgeSteelIndex > 0
                ? ResolveForgeSteelHdrColor(forgeSteelIndex)
                : (hasDualStanceAura ? dualStanceAuraColor : SF4HeroCatalog.SignatureHdrColor(Hero));
            // Neutral steel in the Court. Retain the warning, charge and
            // parry colours below and leave the green vambraces untouched.
            bool courtSteel = UseCourtGuard && wuDisplay != null && forgeSteelIndex <= 0 && !dualStanceIsB;
            bool parryGlint = false;
            bool bladeFinish = false;
            if (Hero == HeroId.WuYong && IaidoChargeTicks > 0)
            {
                float chargeFrac = Mathf.Clamp01(IaidoChargeTicks / 30f);
                weaponGlow = Mathf.Lerp(0.45f, 1.95f, chargeFrac) + (IaidoChargeTicks >= 28 ? 0.35f * pulse : 0f);
                weaponGlowCol = Color.Lerp(new Color(2.20f, 1.65f, 0.45f, 1f), new Color(3.20f, 0.90f, 0.24f, 1f), chargeFrac);
            }
            else if (ParryWindowTicks > 0)
            {
                parryGlint = courtSteel;
                bladeFinish = courtSteel;
                weaponGlow = 1.45f;
                weaponGlowCol = new Color(1.55f, 2.35f, 3.10f, 1f);
            }
            else if (unblockableGlowNow)
            {
                weaponGlow = 1.45f + 0.40f * pulse;
                weaponGlowCol = new Color(3.15f, 0.85f, 0.22f, 1f);
            }
            else if (shadowEmpowerNow)
            {
                weaponGlow = 1.15f + 0.22f * pulse;
                weaponGlowCol = (hasDualStanceAura ? dualStanceAuraColor : SF4HeroCatalog.SignatureHdrColor(Hero)) * 1.35f;
            }
            else if (GuardMeter < 280 && !IsDefeatedNow)
            {
                weaponGlow = 0.55f + 0.45f * pulse;
                weaponGlowCol = new Color(2.60f, 0.35f, 0.18f, 1f);
            }
            else if (courtSteel)
            {
                bladeFinish = true;
                weaponGlow = .115f;
                weaponGlowCol = new Color(1.04f, 1.20f, 1.36f, 1f);
            }

            float veinPulse = IsBeastForm ? (0.95f + 0.35f * Mathf.Sin(statePulseTime * 5.8f)) : 0f;

            // Direct dirty-checked per-hero material CBUFFER writes preserve URP SRP Batcher (NO MaterialPropertyBlock!)
            // and use SetVector for linear HDR colors to avoid Unity's ~pow(x, 2.2) sRGB->Linear SetColor blowup!
            if (UseCourtGuard) effectiveFlash *= .32f;
            Vector4 flashVec = new Vector4(effectiveFlashCol.r, effectiveFlashCol.g, effectiveFlashCol.b, 1f);
            Vector4 rimVec = new Vector4(rim.r, rim.g, rim.b, 1f);
            bool matDirty = !materialStateInitialized
                || Mathf.Abs(effectiveFlash - lastAppliedFlash) > 0.002f
                || Mathf.Abs(effectiveShadow - lastAppliedShadow) > 0.002f
                || Mathf.Abs(rimIntensity - lastAppliedRimInt) > 0.003f
                || (flashVec - lastAppliedFlashCol).sqrMagnitude > 1e-5f
                || (rimVec - lastAppliedRimCol).sqrMagnitude > 1e-5f;
            if (matDirty)
            {
                lastAppliedFlash = effectiveFlash;
                lastAppliedFlashCol = flashVec;
                lastAppliedShadow = effectiveShadow;
                lastAppliedRimCol = rimVec;
                lastAppliedRimInt = rimIntensity;
                materialStateInitialized = true;
                for (int i = 0; i < activeUniqueMaterials.Count; i++)
                {
                    Material mat = activeUniqueMaterials[i];
                    if (mat == null) continue;
                    mat.SetFloat(ImpactFlashProp, effectiveFlash);
                    mat.SetVector(ImpactFlashColorProp, flashVec);
                    mat.SetFloat(ShadowBlendProp, effectiveShadow);
                    mat.SetVector(RimColorProp, rimVec);
                    mat.SetFloat(RimIntensityProp, rimIntensity);
                }
            }

            Vector4 wGlowVec = new Vector4(weaponGlowCol.r, weaponGlowCol.g, weaponGlowCol.b, 1f);
            if (activeWeaponMaterials.Count > 0 &&
                (bladeFinish != lastAppliedBladeFinish || parryGlint != lastAppliedParryGlint ||
                 Mathf.Abs(weaponGlow - lastAppliedWeaponGlow) > 0.004f || (wGlowVec - lastAppliedWeaponGlowCol).sqrMagnitude > 1e-4f))
            {
                lastAppliedBladeFinish = bladeFinish;
                lastAppliedParryGlint = parryGlint;
                lastAppliedWeaponGlow = weaponGlow;
                lastAppliedWeaponGlowCol = wGlowVec;
                for (int i = 0; i < activeWeaponMaterials.Count; i++)
                {
                    Material mat = activeWeaponMaterials[i];
                    if (mat == null) continue;
                    if (wuDisplay != null && mat.HasProperty(BladeFinishProp))
                        mat.SetFloat(BladeFinishProp, bladeFinish ? 1f : 0f);
                    if (wuDisplay != null && mat.HasProperty(ParryGlintProp))
                        mat.SetFloat(ParryGlintProp, parryGlint ? 1f : 0f);
                    mat.SetFloat(WeaponGlowProp, weaponGlow);
                    mat.SetVector(WeaponGlowColorProp, wGlowVec);
                }
            }

            if (activeBeastVeinMaterials.Count > 0 && Mathf.Abs(veinPulse - lastAppliedVeinPulse) > 0.005f)
            {
                lastAppliedVeinPulse = veinPulse;
                for (int i = 0; i < activeBeastVeinMaterials.Count; i++)
                {
                    Material mat = activeBeastVeinMaterials[i];
                    if (mat == null) continue;
                    mat.SetFloat(VeinPulseProp, veinPulse);
                }
            }

            // Plan C: localized strike-point burn + progressive battle-damage grime (dirty-checked, 0 GC)
            Vector4 contactVec = impactContactW > 0.004f
                ? new Vector4(impactContactPos.x, impactContactPos.y, impactContactPos.z, UseCourtGuard ? impactContactW * .34f : impactContactW)
                : new Vector4(0f, -100f, 0f, 0f);
            float dmg = IsDefeatedNow ? 1f : BattleDamage01;
            bool contactDirty = (contactVec - lastAppliedImpactContact).sqrMagnitude > 1e-5f;
            bool dmgDirty = Mathf.Abs(dmg - battleDamageApplied) > 0.02f;
            if (contactDirty || dmgDirty)
            {
                lastAppliedImpactContact = contactVec;
                if (dmgDirty) battleDamageApplied = dmg;
                for (int i = 0; i < activeUniqueMaterials.Count; i++)
                {
                    Material mat = activeUniqueMaterials[i];
                    if (mat == null) continue;
                    if (contactDirty) mat.SetVector(ImpactLocalPosProp, contactVec);
                    if (dmgDirty) mat.SetFloat(BattleDamageProp, battleDamageApplied);
                }
            }

            // Live weapon-tip unblockable / Iaido charge telegraph glint (tracks real weapon tip every frame!)
            if (telegraphGlintGo != null)
            {
                bool showGlint = !introPoseActive && !IsDefeatedNow && KnockdownTicks == 0
                    && ((unblockableGlowNow && CurrentMove != MoveId.None && MoveAge < curData.startup)
                        || (Hero == HeroId.WuYong && IaidoChargeTicks >= 16));
                if (telegraphGlintGo.activeSelf != showGlint)
                {
                    telegraphGlintGo.SetActive(showGlint);
                }
                if (showGlint)
                {
                    telegraphGlintGo.transform.position = PeekWeaponTipPosition();
                    if (cachedTelegraphCam == null) cachedTelegraphCam = Camera.main;
                    Camera cam = cachedTelegraphCam;
                    if (cam != null)
                    {
                        telegraphGlintGo.transform.rotation = cam.transform.rotation * Quaternion.Euler(0f, 0f, statePulseTime * 115f);
                    }
                    else
                    {
                        telegraphGlintGo.transform.rotation = Quaternion.Euler(0f, 0f, statePulseTime * 115f);
                    }
                    float glintScale = (Hero == HeroId.WuYong && IaidoChargeTicks >= 28)
                        ? (0.52f + 0.22f * pulse)
                        : (0.36f + 0.16f * pulse);
                    telegraphGlintGo.transform.localScale = Vector3.one * glintScale;
                    if (telegraphGlintMat != null)
                    {
                        Vector4 gCol = (Hero == HeroId.WuYong && IaidoChargeTicks >= 16)
                            ? new Vector4(3.4f, 2.25f, 0.55f, 0.95f)
                            : new Vector4(3.6f, 0.92f, 0.24f, 0.95f);
                        telegraphGlintMat.SetVector("_Tint", gCol);
                    }
                }
            }

            // Stage combat 3D Weapon Blade Ribbon Trail params; actual PushSegment & StepAndRebuild execute
            // AFTER post-animation pose sanitization & ground-clamping inside ApplyPostAnimationPoseImmediate()!
            lastVisualDt = dt;
            if (bladeTrail != null && !(introPoseActive && introTrailEnabled))
            {
                bool wuCut = UseCourtGuard && wuDisplay != null && !MoveStartedAirborne;
                var stroke = wuCut ? SF4WuSwordForm.Stroke(CurrentMove, CourtReply) : default;
                bool inSwingWindow = !introPoseActive
                    && CurrentMove != MoveId.None
                    && !curData.IsKick && !curData.IsRoll && !curData.IsDash && !curData.IsThrow
                    && CurrentMove != MoveId.Ranged
                    && MoveAge >= Mathf.Max(1, curData.startup - (wuCut ? stroke.lead : 3))
                    && MoveAge <= curData.startup + curData.active + (wuCut ? stroke.follow : 5);

                // On the rising frame of hitstop, emit ONE final segment into the contact point, then freeze!
                bool emitCombatTrail = inSwingWindow && (!hitStopFrozen || enteringHitStop);

                pendingCombatTrailEmit = emitCombatTrail;
                wuBrushSpan = wuCut ? stroke.width : 0f;
                if (emitCombatTrail)
                {
                    if (curData.isShadowSkill || curData.isPhase2Ultimate || ShadowEmpowerTicks > 0 || IsBeastForm)
                    {
                        pendingCombatTrailColor = (forgeTrailIndex > 0
                            ? ResolveForgeTrailHdrColor(forgeTrailIndex)
                            : (hasDualStanceAura ? dualStanceAuraColor : SF4HeroCatalog.SignatureHdrColor(Hero))) * 1.75f;
                        pendingCombatTrailCore = ResolveForgeTrailCoreColor(forgeTrailIndex);
                        pendingCombatTrailLife = 0.26f;
                    }
                    else if (curData.breaksBlock || CurrentMove == MoveId.Heavy || CurrentMove == MoveId.Finisher || MoveChargeTicks >= 18)
                    {
                        pendingCombatTrailColor = forgeTrailIndex > 0
                            ? ResolveForgeTrailHdrColor(forgeTrailIndex) * 1.55f
                            : new Color(3.45f, 0.56f, 0.14f, 1f);
                        pendingCombatTrailCore = ResolveForgeTrailCoreColor(forgeTrailIndex) ?? new Color(2.55f, 1.95f, 1.15f, 1f);
                        pendingCombatTrailLife = 0.24f;
                    }
                    else
                    {
                        // Authentic SF4 forged-steel silver arc tinted by equipped Forge trail (or hero signature)
                        Color accent = forgeTrailIndex > 0
                            ? ResolveForgeTrailHdrColor(forgeTrailIndex)
                            : (hasDualStanceAura ? dualStanceAuraColor : SF4HeroCatalog.SignatureHdrColor(Hero));
                        pendingCombatTrailColor = Color.Lerp(new Color(0.92f, 0.96f, 1.08f, 1f), accent, forgeTrailIndex > 0 ? 0.58f : 0.25f);
                        pendingCombatTrailCore = ResolveForgeTrailCoreColor(forgeTrailIndex) ?? new Color(1.75f, 1.80f, 1.88f, 1f);
                        pendingCombatTrailLife = 0.17f;
                    }
                    if (UseCourtGuard)
                    {
                        pendingCombatTrailLife = wuCut ? stroke.life : (pendingCombatTrailLife >= .24f ? .15f : .12f);
                        // Use the outer edge for the gesture. Leave the flash at
                        // the contact point and preserve equipped forge colours.
                        if (wuCut && forgeTrailIndex <= 0 && stroke.width > 0f)
                        {
                            if (CourtReply)
                            {
                                pendingCombatTrailColor = new Color(.30f, 2.35f, 1.96f);
                                pendingCombatTrailCore = new Color(2.35f, 3.35f, 3.20f);
                            }
                            else if (CurrentMove == MoveId.Heavy || CurrentMove == MoveId.Finisher)
                            {
                                pendingCombatTrailColor = new Color(3.45f, 1.19f, .24f);
                                pendingCombatTrailCore = new Color(3.65f, 2.72f, 1.36f);
                            }
                            else
                            {
                                pendingCombatTrailColor = new Color(.67f, 1.25f, 1.68f);
                                pendingCombatTrailCore = new Color(2.36f, 2.54f, 2.73f);
                            }
                        }
                        pendingCombatTrailColor *= .72f;
                        if (pendingCombatTrailCore.HasValue)
                            pendingCombatTrailCore = pendingCombatTrailCore.Value * .68f;
                    }
                }
                pendingCombatTrailStep = true;
                // FREEZE blade ribbon cleanly during hit-stop so impact slash stays locked in mid-air until release!
                pendingCombatTrailStepDt = hitStopFrozen ? 0f : dt;
            }
            else
            {
                pendingCombatTrailEmit = false;
                pendingCombatTrailStep = false;
            }
        }

        private bool hasDualStanceAura;
        private bool dualStanceIsB;
        private Color dualStanceAuraColor = Color.white;
        private int forgeSteelIndex;
        private int forgeTrailIndex;
        public int ActiveForgeSteelIndex => forgeSteelIndex;
        public int ActiveForgeTrailIndex => forgeTrailIndex;

        public void SetDualStanceAura(Color stanceHdr, bool isStanceB)
        {
            hasDualStanceAura = true;
            dualStanceIsB = isStanceB;
            dualStanceAuraColor = stanceHdr;
            materialStateInitialized = false;
        }

        public void SetForgeLoadout(int steelIdx, int trailIdx)
        {
            forgeSteelIndex = Mathf.Clamp(steelIdx, 0, 3);
            forgeTrailIndex = Mathf.Clamp(trailIdx, 0, 3);
            materialStateInitialized = false;
        }

        private static Color ResolveForgeSteelHdrColor(int idx) => idx switch
        {
            1 => new Color(2.45f, 0.68f, 0.28f, 1f), // 赤霄陨铁纹
            2 => new Color(0.55f, 1.85f, 2.75f, 1f), // 墨玉雷鸣钢
            3 => new Color(2.55f, 2.25f, 1.35f, 1f), // 白金龙鳞锻
            _ => new Color(1.35f, 1.55f, 1.85f, 1f)  // 寒铁流云钢
        };

        private static Color ResolveForgeTrailHdrColor(int idx) => idx switch
        {
            1 => new Color(0.45f, 1.95f, 3.10f, 1f), // 苍雷电弧刀光
            2 => new Color(3.25f, 0.72f, 0.20f, 1f), // 赤焰流火刀光
            3 => new Color(1.45f, 2.25f, 2.95f, 1f), // 霜月寒芒刀光
            _ => new Color(0.75f, 0.92f, 1.15f, 1f)  // 水墨残影刀光
        };

        private static Color? ResolveForgeTrailCoreColor(int idx) => idx switch
        {
            1 => new Color(1.85f, 2.55f, 3.20f, 1f),
            2 => new Color(3.10f, 2.15f, 1.05f, 1f),
            3 => new Color(2.40f, 2.65f, 2.95f, 1f),
            _ => null
        };

        /// <summary>Public live world-space weapon segment (base -> tip) for true weapon-bone clash detection.</summary>
        public void SampleLiveBladeSegment(out Vector3 curBase, out Vector3 curTip) => SampleLiveBladeTip(out curBase, out curTip);

        // Trails and contact glints follow the rendered sword. Collision history and
        // the live parry sweep continue to read the original weapon markers.
        public void SampleDisplayBlade(out Vector3 curBase, out Vector3 curTip)
        {
            if (wuDisplay != null && wuDisplay.blade != null && weaponBaseMarker != null && weaponTipMarker != null)
            {
                // Measured guard and point in the view socket (glTF X reflected by the importer).
                curBase = wuDisplay.blade.TransformPoint(new Vector3(-.005f, -.0033f, -.14f));
                curTip = wuDisplay.blade.TransformPoint(new Vector3(-.2541094f, -.003329f, -1.5455f));
                return;
            }
            SampleLiveBladeTip(out curBase, out curTip);
        }

        private void SampleLiveBladeTip(out Vector3 curBase, out Vector3 curTip)
        {
            if (weaponBaseMarker != null && weaponTipMarker != null)
            {
                curBase = weaponBaseMarker.position;
                curTip = weaponTipMarker.position;
            }
            else if (weaponBaseBone != null)
            {
                curBase = weaponBaseBone.position;
                curTip = curBase + weaponBaseBone.up * 1.12f;
            }
            else
            {
                curBase = transform.position + new Vector3(Facing * 0.35f, 1.08f, 0f);
                curTip = curBase + new Vector3(Facing * 1.15f, 0.08f, 0f);
            }
        }

        private bool SampleLeftBladeTip(out Vector3 curBase, out Vector3 curTip)
        {
            if (leftWeaponBaseMarker != null && leftWeaponTipMarker != null)
            {
                curBase = leftWeaponBaseMarker.position;
                curTip = leftWeaponTipMarker.position;
                return true;
            }
            if (leftWeaponBaseBone != null)
            {
                curBase = leftWeaponBaseBone.position;
                curTip = curBase + leftWeaponBaseBone.up * (IsBeastForm ? 0.36f : 0.26f);
                return true;
            }
            curBase = Vector3.zero;
            curTip = Vector3.zero;
            return false;
        }

        private void LateUpdate()
        {
            if (SF4CombatEngine.IsGloballyPaused) return;
            ApplyPostAnimationPoseImmediate();
        }

        /// <summary>
        /// Applies rig sanitization, pelvis drift clamp, mounted saddle straddle, crouch knee squat & tuck,
        /// world-space torso recoil, anatomical hitstun chin-up clamp, smooth grounded prone knockdown,
        /// grapple aerial spin, post-pose combat blade ribbon trail, AND Xu Xiao's 5-bone flowing Royal White Paladin Cape!
        /// </summary>
        private float hitPosePitch20Deg;
        private float hitPoseYaw20Deg;

        public void SetHitPoseImpulse20(float pitchDeg, float yawDeg)
        {
            hitPosePitch20Deg = pitchDeg;
            hitPoseYaw20Deg = yawDeg;
        }

        private void ClearPoseInertialization(bool clearRenderedFlag)
        {
            poseBlendActive = false;
            poseBlendElapsed = 0f;
            hasSnapPelvisPos = false;
            riseExitFacing = 0f;
            if (clearRenderedFlag)
            {
                wuDisplay?.Reset();
                hasRenderedAnyPose = false;
                hasCleanAnimRots = false;
                hasPrevCleanRots = false;
                hasCleanPelvisPos = false;
                lastClipWasDriven = false;
            }
        }

        private bool ShouldSkipPoseInertialization()
        {
            return introPoseActive
                || IsDefeatedNow
                || IsGrappleVictim
                || KnockdownTicks > 0
                || (StunTicks > 0 && transform.position.y > 0.14f);
        }

        private void CapturePoseInertialization(float durationSec)
        {
            if (!hasRenderedAnyPose || ShouldSkipPoseInertialization())
            {
                poseBlendActive = false;
                return;
            }
            if (poseBlendBones == null || poseSnapRots == null || poseBlendBones.Length == 0) return;
            int n = Mathf.Min(poseBlendBones.Length, poseSnapRots.Length);
            bool useClean = hasCleanAnimRots && poseCleanAnimRots != null && poseCleanAnimRots.Length >= n;
            bool hasVel = useClean && hasPrevCleanRots && posePrevCleanRots != null && posePrevCleanRots.Length >= n
                && poseVelAxes != null && poseVelDegPerSec != null && poseVelAxes.Length >= n;
            float invDt = 1f / Mathf.Clamp(lastVisualDt > 0.001f ? lastVisualDt : (1f / 60f), 0.004f, 0.035f);

            for (int i = 0; i < n; i++)
            {
                Transform b = poseBlendBones[i];
                if (b == null) continue;
                Quaternion r = useClean ? poseCleanAnimRots[i] : b.localRotation;
                float sq = r.x * r.x + r.y * r.y + r.z * r.z + r.w * r.w;
                poseSnapRots[i] = sq > 0.25f ? r : Quaternion.identity;

                if (hasVel)
                {
                    Quaternion prev = posePrevCleanRots[i];
                    if (Quaternion.Dot(prev, poseSnapRots[i]) < 0f)
                    {
                        prev = new Quaternion(-prev.x, -prev.y, -prev.z, -prev.w);
                    }
                    Quaternion delta = poseSnapRots[i] * Quaternion.Inverse(prev);
                    delta.ToAngleAxis(out float angDeg, out Vector3 ax);
                    if (angDeg > 180f) angDeg -= 360f;
                    if (Mathf.Abs(angDeg) > 0.08f && ax.sqrMagnitude > 0.5f && !float.IsNaN(ax.x))
                    {
                        poseVelAxes[i] = ax.normalized;
                        poseVelDegPerSec[i] = Mathf.Clamp(angDeg * invDt, -420f, 420f);
                    }
                    else
                    {
                        poseVelAxes[i] = Vector3.up;
                        poseVelDegPerSec[i] = 0f;
                    }
                }
                else if (poseVelDegPerSec != null && i < poseVelDegPerSec.Length)
                {
                    poseVelDegPerSec[i] = 0f;
                }
            }
            if (pelvisBone != null)
            {
                poseSnapPelvisPos = hasCleanPelvisPos ? poseCleanPelvisPos : pelvisBone.localPosition;
                hasSnapPelvisPos = true;
            }
            else
            {
                hasSnapPelvisPos = false;
            }
            // A tap can hand the same blend on to idle one tick later.
            // Once the torso has settled there is no excess left to carry.
            if (wuDisplay != null && UseCourtGuard && CurrentMove == MoveId.None &&
                desiredLocomotionClip == "guard" && wuDisplay.LeavingRise)
                riseExitFacing = wuDisplay.RiseFacing;
            else if (!poseBlendActive || desiredLocomotionClip != "idle" || CurrentMove != MoveId.None)
                riseExitFacing = 0f;
            // Keep the outgoing hip travel only on a direct step or linked
            // second cut to idle. A walk, block or fresh cut replaces it.
            stepExitFacing = CurrentMove == MoveId.None && desiredLocomotionClip == "idle" &&
                UseCourtGuard && wuDisplay != null ? wuDisplay.StepExitFacing : 0f;
            // Match the hip release to the grip instead of finishing the
            // reach early. A follow-up or change of facing owns its own fade.
            if (stepExitFacing * Facing > 0f && wuDisplay != null && wuDisplay.LeavingSecondCut &&
                StunTicks == 0 && DizzyTicks == 0 && !IsGuarding && !IsGrappleVictim)
                durationSec = WuDisplayPose.ReleaseDuration;
            poseBlendElapsed = 0f;
            // The generic 165 ms cap clips the twelve-step planted heavy
            // before the forward lean settles. Preserve that duration only
            // for this grounded Wu entry. Other actions retain the normal cap.
            bool plantedHeavy = wuDisplay != null && UseCourtGuard && !MoveStartedAirborne &&
                CurrentMove == MoveId.Heavy && durationSec == 12f / 60f;
            poseBlendDuration = plantedHeavy ? durationSec :
                Hero == HeroId.WuYong && CurrentMove == MoveId.Phase2Ultimate && ShunGokuLocked
                ? Mathf.Clamp(durationSec, 1f/60f, 4f/60f) : Mathf.Clamp(durationSec, .048f, .165f);
            poseBlendActive = true;
        }

        private void ApplyPoseInertialization()
        {
            if (!poseBlendActive) return;
            if (ShouldSkipPoseInertialization() || poseBlendBones == null || poseSnapRots == null)
            {
                poseBlendActive = false;
                return;
            }

            if (!hitStopFrozenNow)
            {
                float stepDt = Mathf.Clamp(lastVisualDt > 0.0001f ? lastVisualDt : (1f / 60f), 0.002f, 0.035f);
                poseBlendElapsed += stepDt;
            }

            float duration = wuDisplay != null && RiposteArmed && CurrentMove == MoveId.Heavy
                ? Mathf.Min(poseBlendDuration, 3f/60f) : poseBlendDuration;
            float u = duration > 0.001f ? poseBlendElapsed / duration : 1f;
            if (u >= 1f)
            {
                poseBlendActive = false;
                return;
            }

            // Spread the ordinary guard turn across all three preparation
            // steps. Keep the exact same pose at the first possible catch,
            // including when hit stop holds that sample. The longer turn
            // after a finisher and the arm's independent timing are untouched.
            if (wuDisplay != null && UseCourtGuard && CurrentMove == MoveId.None &&
                desiredLocomotionClip == "guard" && duration == SF4WuSwordForm.ChestSeconds)
            {
                float lead = Mathf.Max(0f, SF4WuSwordForm.BraceSeconds / duration - u);
                u += 1.3f * u * lead * lead;
            }
            // On a short crossing the chest is still travelling forward.
            // Start turning it back before the wrist finishes raising the
            // blade. Both settle on the sixth step. Leave catches alone.
            else if (wuDisplay != null && UseCourtGuard && CurrentMove == MoveId.None &&
                     desiredLocomotionClip == "guard" && duration == WuDisplayPose.RecoilLift &&
                     StunTicks == 0 && CatchTicks == 0)
            {
                u += (2f / 3f) * u * (1f - u) * (1f - u);
            }

            // The incoming chest is already rotating. Ease toward that
            // moving target before its fastest part, especially on cut three.
            // Both curves preserve the endpoints of the original blend.
            if (wuDisplay != null && UseCourtGuard && !MoveStartedAirborne && StunTicks == 0 &&
                (CurrentMove == MoveId.Jab || CurrentMove == MoveId.Cross || CurrentMove == MoveId.Finisher ||
                 CurrentMove == MoveId.Heavy || CurrentMove == MoveId.KickDown))
            {
                float bias = CurrentMove == MoveId.Finisher ? 1f - .4f * u : .7f - u;
                u += u * (1f - u) * bias;
            }

            // Velocity-continuous critically-damped spring decay: preserves angular momentum into the new clip with zero velocity stall!
            float rem = 1f - Mathf.Clamp01(u);
            float snapWeight = rem * rem * (1f + 2.0f * u) * Mathf.Exp(-1.35f * u);
            if (wuDisplay != null || xuRecovering)
                snapWeight = rem * rem * (1f + 2f * u);
            float velCarrySec = poseBlendElapsed * rem * rem * Mathf.Exp(-2.2f * u) * 0.55f;
            if (snapWeight <= 0.002f)
            {
                poseBlendActive = false;
                return;
            }

            int n = Mathf.Min(poseBlendBones.Length, poseSnapRots.Length);
            bool useVel = poseVelAxes != null && poseVelDegPerSec != null && poseVelAxes.Length >= n && velCarrySec > 0.0001f;
            for (int i = 0; i < n; i++)
            {
                Transform b = poseBlendBones[i];
                if (b == null) continue;
                Quaternion carrySnap = poseSnapRots[i];
                if (useVel && Mathf.Abs(poseVelDegPerSec[i]) > 2.0f)
                {
                    float carryDeg = Mathf.Clamp(poseVelDegPerSec[i] * velCarrySec, -18f, 18f);
                    carrySnap = Quaternion.AngleAxis(carryDeg, poseVelAxes[i]) * carrySnap;
                }
                b.localRotation = Quaternion.Slerp(b.localRotation, carrySnap, snapWeight);
            }
            if (hasSnapPelvisPos && pelvisBone != null)
            {
                Vector3 curPel = pelvisBone.localPosition;
                if ((curPel - poseSnapPelvisPos).sqrMagnitude < 0.25f)
                {
                    pelvisBone.localPosition = Vector3.Lerp(curPel, poseSnapPelvisPos, snapWeight);
                }
            }
        }

        // The ground heavy was captured with a deep lateral fold. Measure it in
        // 3D since both the rib cage and the shoulders turn during the cut.
        // An angular ceiling is stable when the same pose is evaluated twice.
        private void ShapeWuHeavy()
        {
            if (wuDisplay == null || !UseCourtGuard || CurrentMove != MoveId.Heavy ||
                MoveAge <= 2 || MoveAge >= 39 || MoveStartedAirborne || IsGrappleVictim ||
                introPoseActive || KnockdownTicks > 0 || IsDefeatedNow || StunTicks > 0 ||
                spineBone == null || chestBone == null || headBone == null) return;

            Vector3 torso = headBone.position - chestBone.position;
            Vector3 axis = Vector3.Cross(torso, Vector3.up);
            if (axis.sqrMagnitude < 1e-6f || torso.y <= 0f) return;
            float limit = 32f + Mathf.SmoothStep(0f, 12f, Mathf.InverseLerp(6f, 13f, MoveAge))
                              + Mathf.SmoothStep(0f, 4f, Mathf.InverseLerp(13f, 22f, MoveAge))
                              + Mathf.SmoothStep(0f, 24f, Mathf.InverseLerp(25f, 39f, MoveAge));
            float lift = Vector3.Angle(torso, Vector3.up) - limit;
            if (lift <= .05f) return;
            // Keep the pelvis, knee bend, off hand and neck on the source clip.
            // The sword arm is solved later against the resulting clavicle.
            ApplyWorldDeltaRotation(spineBone, lift * .56f, axis);
            ApplyWorldDeltaRotation(chestBone, lift * .44f, axis);
        }

        // At very close range the early finisher doubles the forward
        // lean left by the cross. Unfold the upper spine only when the
        // measured forward bend is excessive. Preserve the stance and
        // restore the full cut before its active frames.
        private void ShapeWuFinisher()
        {
            if (wuDisplay == null || !UseCourtGuard || CurrentMove != MoveId.Finisher ||
                MoveAge >= 13 || MoveStartedAirborne || IsGrappleVictim || introPoseActive ||
                KnockdownTicks > 0 || IsDefeatedNow || StunTicks > 0 || wuStrideLimit == 0f ||
                spineBone == null || headBone == null) return;

            Vector3 reach = headBone.position - spineBone.position;
            if (reach.y <= 0f) return;
            float lean = Mathf.Atan2(reach.x * Facing, reach.y) * Mathf.Rad2Deg;
            float lift = Mathf.Clamp(lean - 22f, 0f, 10f);
            float weight = Mathf.SmoothStep(0f, 1f, (MoveAge + 1f) / 4f) *
                           Mathf.SmoothStep(1f, 0f, Mathf.InverseLerp(5f, 13f, MoveAge));
            ApplyWorldDeltaRotation(spineBone, Facing * lift * weight * Mathf.Abs(wuStrideLimit), Vector3.forward);
        }

        private void SnapshotCleanAnimPose()
        {
            if (poseBlendBones == null || poseCleanAnimRots == null) return;
            int n = Mathf.Min(poseBlendBones.Length, poseCleanAnimRots.Length);
            bool copyPrev = hasCleanAnimRots && posePrevCleanRots != null && posePrevCleanRots.Length >= n;
            for (int i = 0; i < n; i++)
            {
                Transform b = poseBlendBones[i];
                if (b == null) continue;
                if (copyPrev) posePrevCleanRots[i] = poseCleanAnimRots[i];
                poseCleanAnimRots[i] = b.localRotation;
            }
            hasPrevCleanRots = copyPrev && n > 0;
            hasCleanAnimRots = n > 0;
            if (pelvisBone != null)
            {
                poseCleanPelvisPos = pelvisBone.localPosition;
                hasCleanPelvisPos = true;
            }
        }

        public void ApplyPostAnimationPoseImmediate()
        {
            if (modelRoot == null || !modelRoot.gameObject.activeInHierarchy) return;

            // 0. Layer-A 0-GC Skeletal Pose Inertialization (runs BEFORE clamps/recoil/living-layer/grounding-IK so feet stay 100% grounded!)
            SampleStepCut();
            ApplyPoseInertialization();
            // Include the shaped torso in any transition out of this clip.
            ShapeWuHeavy();
            ShapeWuFinisher();
            if (UseCourtGuard && !introPoseActive) wuDisplay?.WindChest(this);
            // Snapshot clean post-inertializer animation rotations BEFORE procedural recoil/crouch/IK so hit recoil NEVER double-stacks!
            SnapshotCleanAnimPose();

            // 1. Sanitize corrupted scapular offsets & Xu Xiao neutral biceps twist
            if (scapularLeftBone != null && Vector3.Distance(scapularLeftBone.localPosition, scapularLeftRestPos) > 0.12f)
                scapularLeftBone.localPosition = scapularLeftRestPos;
            if (scapularRightBone != null && Vector3.Distance(scapularRightBone.localPosition, scapularRightRestPos) > 0.12f)
                scapularRightBone.localPosition = scapularRightRestPos;
            if (Hero == HeroId.XuXiao && bicepsTwistRightBone != null &&
                (CurrentMove == MoveId.None || CurrentMove == MoveId.Ranged) && !introPoseActive)
            {
                bicepsTwistRightBone.localRotation = Quaternion.Slerp(bicepsTwistRightBone.localRotation, bicepsTwistRightRestRot, 0.55f);
            }

            float stepReturn = 0f;
            // 2. Unshackle pelvis forward lunge during attacks (up to 48cm hip reach!) while guarding intro/idle Z drift & jump double-elevation
            if (pelvisBone != null)
            {
                Vector3 lp = pelvisBone.localPosition;
                bool allowFreeZ = CurrentMove == MoveId.RollForward || CurrentMove == MoveId.RollBack
                    || CurrentMove == MoveId.DashForward || CurrentMove == MoveId.DashBack
                    || KnockdownTicks > 0 || IsDefeatedNow;
                if (!allowFreeZ)
                {
                    float dz = lp.z - pelvisRestLocalPos.z;
                    bool isCombatAttack = CurrentMove != MoveId.None && !introPoseActive;
                    float zCap = introPoseActive ? 0.08f : (isCombatAttack ? 0.48f : 0.14f);
                    // Preserve the attacker's existing hip reach during the
                    // shared impact pause. Release it as the spring unwinds.
                    // This is a cap on the display skeleton, never added travel.
                    if (CourtBladeRecoil && !introPoseActive && !isCombatAttack && wuDisplay != null)
                        zCap = Mathf.SmoothStep(.14f, .48f, Mathf.Clamp01(StunTicks / 6f));
                    // The step cut still has forward lean when the idle cap
                    // takes over. Keep just the already blended excess on the
                    // display root until the hips come back inside that cap.
                    bool returningStep = stepExitFacing * Facing > 0f &&
                        desiredLocomotionClip == "idle" && !IsGuarding;
                    bool returningRise = riseExitFacing * Facing > 0f &&
                        (desiredLocomotionClip == "guard" || desiredLocomotionClip == "idle");
                    if (poseBlendActive && hasSnapPelvisPos && (returningStep || returningRise) &&
                        CurrentMove == MoveId.None && StunTicks == 0 && DizzyTicks == 0 && !introPoseActive &&
                        !IsGrappleVictim && pelvisBone.parent != null && UseCourtGuard)
                    {
                        float outgoing = Mathf.Min(.48f, poseSnapPelvisPos.z - pelvisRestLocalPos.z);
                        stepReturn = Mathf.Max(0f, Mathf.Min(dz, outgoing) - zCap);
                    }
                    lp.z = pelvisRestLocalPos.z + Mathf.Clamp(dz, -zCap, zCap);
                }
                if ((transform.position.y > 0.08f && CurrentMove == MoveId.None && !IsGrappleVictim) || introRiderWeight > 0.01f)
                {
                    if (lp.y > pelvisRestLocalPos.y) lp.y = pelvisRestLocalPos.y;
                }
                pelvisBone.localPosition = lp;
            }

            // 3. Mounted Warhorse Saddle Straddle Pose (Xu Xiao Round-1 entrance!)
            if (introPoseActive && introRiderWeight > 0.01f)
            {
                ApplyMountedStraddlePose(introRiderWeight);
            }
            if (introPoseActive)
            {
                Vector3 pitchAxis = new Vector3(0f, 0f, Facing >= 0f ? -1f : 1f);
                if (Mathf.Abs(introTorsoLeanDeg) > 0.1f && spineBone != null)
                {
                    ApplyWorldDeltaRotation(spineBone, introTorsoLeanDeg, pitchAxis);
                }
                if (Mathf.Abs(introArmRaiseDeg) > 0.1f)
                {
                    if (upperArmRightBone != null) ApplyWorldDeltaRotation(upperArmRightBone, introArmRaiseDeg * 0.72f, pitchAxis);
                    if (forearmRightBone != null) ApplyWorldDeltaRotation(forearmRightBone, introArmRaiseDeg * 0.45f, pitchAxis);
                }
            }

            // 4. Manual Crouch full-body squat (thigh/knee flexion + upper-body tuck; sole ground-clamp plants boots flush at Y=0!)
            if (crouchBlend > 0f)
            {
                // Torso attitude only. The knees are solved after root grounding.
                Vector3 pitchAxis = Facing >= 0f ? Vector3.back : Vector3.forward;
                float tuck = Mathf.SmoothStep(0f,1f,crouchBlend);
                if (spineBone != null) ApplyWorldDeltaRotation(spineBone, 9f*tuck, pitchAxis);
                if (chestBone != null && spineBone!=chestBone) ApplyWorldDeltaRotation(chestBone, 5f*tuck, pitchAxis);
                if (headBone != null) ApplyWorldDeltaRotation(headBone, -11f*tuck, pitchAxis);
            }

            if (!physicsRig.HasContactRecoil && (Mathf.Abs(hitPosePitch20Deg) > 0.05f || Mathf.Abs(hitPoseYaw20Deg) > 0.05f) && KnockdownTicks == 0 && !IsDefeatedNow && !IsGrappleVictim)
            {
                Vector3 pAxis20 = new Vector3(0f, 0f, Facing >= 0f ? -1f : 1f);
                if (spineBone != null)
                {
                    ApplyWorldDeltaRotation(spineBone, hitPosePitch20Deg * 0.45f, pAxis20);
                    ApplyWorldDeltaRotation(spineBone, hitPoseYaw20Deg * 0.40f, Vector3.up);
                }
                if (chestBone != null)
                {
                    ApplyWorldDeltaRotation(chestBone, hitPosePitch20Deg * 0.65f, pAxis20);
                    ApplyWorldDeltaRotation(chestBone, hitPoseYaw20Deg * 0.60f, Vector3.up);
                }
            }

            // 5. Resolve one constrained reaction per contact before grounding.
            bool isDownOrDefeated = KnockdownTicks > 0 || IsDefeatedNow;
            ApplyPlanCLivingLayer(isDownOrDefeated);
            physicsRig.ApplyActiveSpringsToSkeleton(Facing, Hero == HeroId.WuYong, isDownOrDefeated, introPoseActive, IsGrappleVictim);

            // 5a. Attacker Additive Bone Choreography (Wu Yong Impale Hoist/Fling & Xu Xiao Chain Overhead Whip!)
            if (!introPoseActive && !isDownOrDefeated && !IsGrappleVictim && attackerChoreoMode != 0)
            {
                Vector3 pitchAxis = new Vector3(0f, 0f, Facing >= 0f ? -1f : 1f);
                float yawSign = Facing >= 0f ? 1f : -1f;
                float p = attackerChoreoProgress;
                if (attackerChoreoMode == 1)
                {
                    // Wu Yong Impale: lift victim overhead (0..0.48), then violently slam across (0.48..1.0)
                    float armAng = p < 0.48f
                        ? Mathf.Lerp(-8f, -44f, p / 0.48f)
                        : Mathf.Lerp(-44f, 58f, Mathf.SmoothStep(0f, 1f, (p - 0.48f) / 0.52f));
                    float spineAng = p < 0.48f
                        ? Mathf.Lerp(0f, -15f, p / 0.48f)
                        : Mathf.Lerp(-15f, 24f, Mathf.SmoothStep(0f, 1f, (p - 0.48f) / 0.52f));
                    if (spineBone != null) ApplyWorldDeltaRotation(spineBone, spineAng, pitchAxis);
                    if (upperArmRightBone != null) ApplyWorldDeltaRotation(upperArmRightBone, armAng, pitchAxis);
                    if (forearmRightBone != null) ApplyWorldDeltaRotation(forearmRightBone, armAng * 0.42f, pitchAxis);
                }
                else if (attackerChoreoMode == 2)
                {
                    // Xu Xiao Chain Overhead Whip-Slam: wind back torque, then slam victim down!
                    float whip = Mathf.Sin(p * Mathf.PI);
                    float spinePitch = p < 0.45f ? Mathf.Lerp(-14f, -24f, p / 0.45f) : Mathf.Lerp(-24f, 28f, (p - 0.45f) / 0.55f);
                    if (spineBone != null)
                    {
                        ApplyWorldDeltaRotation(spineBone, spinePitch, pitchAxis);
                        ApplyWorldDeltaRotation(spineBone, -22f * whip * yawSign, Vector3.up);
                    }
                    if (chestBone != null) ApplyWorldDeltaRotation(chestBone, spinePitch * 0.55f, pitchAxis);
                }
            }

            // 6. Grapple/Impale Overhead Flip Orientation, Airborne Juggle Tumble & TRUE World-X/Z 60Hz Hit-Stop Vibro-Jitter!
            // Fighter root is rotated +/-90 deg Y, so modelRoot local +Z aligns with World X and local X aligns with World Z!
            bool victimTremor = StunTicks > 0 || DizzyTicks > 0 || KnockdownTicks > 0 || IsDefeatedNow;
            float tremorWorldX;
            float jitterY = 0f;
            float jitterLocalX = 0f;
            if (hitStopFrozenNow && CurrentJitterOffset.sqrMagnitude > 1e-8f)
            {
                tremorWorldX = CurrentJitterOffset.x;
                jitterY = CurrentJitterOffset.y;
                jitterLocalX = CurrentJitterOffset.z;
            }
            else
            {
                // A planted cut already has a directional camera impulse.
                // Alternating the entire model here moves both soles and pulls
                // the tip away from its frozen trail. Keep explicit recoil above.
                bool tremble = hitStopFrozenNow && (victimTremor || (!holdCutOnStop && wardPartner == null));
                tremorWorldX = tremble ? Mathf.Cos(tremorPhase) * (victimTremor ? 0.028f : 0.009f) : 0f;
            }
            float tremorLocalZ = tremorWorldX * (Facing >= 0f ? 1f : -1f);
            float landDrop = (!introPoseActive && !isDownOrDefeated && !IsGrappleVictim) ? physicsRig.LandingPelvisDropY : 0f;
            Vector3 mPos = new Vector3(jitterLocalX, groundModelBaseY + landDrop + jitterY, tremorLocalZ);
            if (IsGrappleVictim || introPoseActive) roomX = wuStrideX = 0f;
            else if (!hitStopFrozenNow)
            {
                float roomDt = Mathf.Clamp(lastVisualDt, 0f, .034f);
                roomX = Mathf.MoveTowards(roomX, roomTarget, 1.25f * roomDt);
                // Keep a signed world offset through a cancel or turn instead of
                // flipping the whole correction with the new facing.
                wuStrideX = Mathf.MoveTowards(wuStrideX, WuStrideTarget(), 2.10f * roomDt);
            }
            if (!CanGiveGround) meetSpace = meetWeight = meetAngle = plantedRoom = 0f;
            else if (!hitStopFrozenNow)
            {
                float meetingDt = Mathf.Clamp(lastVisualDt, 0f, .034f);
                if (plantedRoom != 0f && meetTarget == 0f)
                {
                    // After a confirmed bind the point rises past the brow.
                    // Keep the plant for two ticks, then ease back to the
                    // authored stride before the earliest buffered jab hits.
                    releaseTime += meetingDt;
                    float u = Mathf.InverseLerp(2f/60f, 15f/60f, releaseTime);
                    meetSpace = Mathf.SmoothStep(plantedRoom, 0f, u);
                    if (u >= 1f) plantedRoom = 0f;
                }
                else
                {
                    plantedRoom = 0f;
                    float rate = meetTarget == 0f ? 4f : Mathf.Max(4.3f, Mathf.Abs(meetTarget)*6.1f);
                    meetSpace = Mathf.MoveTowards(meetSpace, meetTarget, meetingDt*rate);
                }
            }
            if (!CanGiveGround) wardRoom = Vector3.zero;
            else if (!hitStopFrozenNow || wardPartner != null)
                wardRoom = Vector3.MoveTowards(wardRoom,wardTarget,Mathf.Min(lastVisualDt,.034f)*5.6f);
            roomLocal = transform.InverseTransformVector(Vector3.right * (roomX + wuStrideX + meetSpace) + wardRoom);
            // Never feed this displacement into the next collision sweep.
            // RemoveDisplayRoom undoes it together with the ordinary stride.
            if (stepReturn > 0f)
            {
                Vector3 offset = pelvisBone.parent.TransformVector(Vector3.forward * stepReturn);
                roomLocal += transform.InverseTransformVector(offset);
            }
#if UNITY_EDITOR
            StepReturnForTest = stepReturn;
#endif
            if (UseCourtGuard && wuDisplay != null && CurrentMove == MoveId.Heavy &&
                !introPoseActive && !isDownOrDefeated && !IsGrappleVictim && pelvisBone != null &&
                pelvisBone.parent != null && !MoveStartedAirborne)
            {
                // The heavy clip holds a 47 cm hip advance on top of the
                // simulated step. Keep the lean and leg bend, but take the
                // duplicate travel out of the displayed pose before foot IK.
                // RestoreSimPosition removes roomLocal before each rules tick.
                float recovery = Mathf.InverseLerp(32f, 60f, MoveAge);
                float allowance = Mathf.SmoothStep(.075f, .14f, recovery);
                float advance = pelvisBone.localPosition.z - pelvisRestLocalPos.z;
                float excess = Mathf.Max(0f, advance - allowance);
                Vector3 travel = pelvisBone.parent.TransformVector(Vector3.forward * excess);
                roomLocal -= transform.InverseTransformVector(travel);
            }
            mPos += roomLocal;
            modelRoot.localPosition = mPos;

            if (IsGrappleVictim)
            {
                modelRoot.localRotation = Quaternion.Euler(grappleRollPitchDeg, 0f, 0f);
                UpdatePaladinCapePhysics();
                return;
            }
            else if (!introPoseActive && !isDownOrDefeated && StunTicks > 0 && transform.position.y > 0.14f)
            {
                // Expressive airborne juggle tumble pitch proportional to vertical flight velocity (modest on armored Wu Yong)!
                float airPitch = Hero == HeroId.WuYong
                    ? -(11f + 7f * Mathf.Clamp(Velocity.y / 8.5f, -1f, 1f))
                    : -(20f + 16f * Mathf.Clamp(Velocity.y / 8.5f, -1f, 1f));
                modelRoot.localRotation = Quaternion.Euler(airPitch, 0f, 0f);
            }
            else if (modelRoot.localRotation != Quaternion.identity)
            {
                modelRoot.localRotation = Quaternion.identity;
            }

            // 6a. Anatomical Hitstun Head Chin-Up Clamp (uses true signed Y so Wu Yong's Kabuto NEVER exceeds 16.5 deg!)
            if (!introPoseActive && !isDownOrDefeated && !IsGrappleVictim && StunTicks > 0 && !IsGuarding && headBone != null)
            {
                Vector3 localUp = hasHeadLocalUpAxis ? headLocalUpAxis : Vector3.up;
                Vector3 worldHeadUp = headBone.TransformDirection(localUp);
                Vector3 fwd = new Vector3(Facing >= 0f ? 1f : -1f, 0f, 0f);
                float backComp = Vector3.Dot(worldHeadUp, -fwd);
                float trueBackPitch = Mathf.Atan2(backComp, worldHeadUp.y) * Mathf.Rad2Deg;
                float maxAllowedBackPitch = Hero == HeroId.WuYong ? 16.5f : (LastHitWasHigh ? 28f : 18f);
                if (trueBackPitch > maxAllowedBackPitch)
                {
                    Vector3 pitchAxis = new Vector3(0f, 0f, Facing >= 0f ? -1f : 1f);
                    ApplyWorldDeltaRotation(headBone, trueBackPitch - maxAllowedBackPitch, pitchAxis);
                }
            }

            // 6a-1. Layer-B 3A Live Facial Expression & Eye-Blink Rig (drives real SunDeng/LiuQuanwei face bones with 0 GC!)
            if (facialRig.BoundFacialJointCount > 0)
            {
                bool attackingNow = CurrentMove != MoveId.None;
                bool heavyOrUltNow = attackingNow && (CurrentMove == MoveId.Heavy || CurrentMove == MoveId.Finisher
                    || SF4HeroCatalog.IsShadowMove(CurrentMove) || CurrentMove == MoveId.Phase2Ultimate);
                bool hurtOrDownNow = (StunTicks > 0 && !IsGuarding) || KnockdownTicks > 0;
                bool victoryNow = string.Equals(desiredLocomotionClip, "victory", StringComparison.Ordinal);
                facialRig.StepAndApply(
                    lastVisualDt > 0.0001f ? lastVisualDt : (1f / 60f),
                    Facing,
                    hitStopFrozenNow,
                    attackingNow,
                    heavyOrUltNow,
                    IsGuarding && !hurtOrDownNow,
                    hurtOrDownNow,
                    IsDefeatedNow,
                    victoryNow);
            }

            if (introPoseActive && introRiderWeight > 0.01f)
            {
                // Mounted astride warhorse saddle: keep saddle-straddle elevation intact, sample post-armRaiseDeg crimson draw ribbon, & animate white cape!
                if (introTrailEnabled && bladeTrail != null)
                {
                    bladeTrail.SetStyle(introTrailColor, 0.36f);
                    SampleDisplayBlade(out Vector3 bPos, out Vector3 tPos);
                    bladeTrail.PushSegment(bPos, tPos);
                    bladeTrail.StepAndRebuild(lastVisualDt);
                }
                UpdatePaladinCapePhysics();
                return;
            }
            if (introPoseActive && introTrailEnabled && bladeTrail != null)
            {
                bladeTrail.SetStyle(introTrailColor, 0.34f);
                SampleDisplayBlade(out Vector3 bPos, out Vector3 tPos);
                bladeTrail.PushSegment(bPos, tPos);
                bladeTrail.StepAndRebuild(lastVisualDt);
            }

            // 6a-2. 755 15-Node XPBD Articulated Ragdoll during Knockdown / KO Collapse (runs BEFORE floor clamp so boots NEVER sink underground!)
            if (isDownOrDefeated && !introPoseActive && !IsGrappleVictim)
            {
                bool isGetupNow = KnockdownTicks > 0 && KnockdownTicks <= 22 && !IsDefeatedNow;
                if (!ragdollArmedForFall && !isGetupNow)
                {
                    TriggerRagdollKnockdown(Velocity, -Facing, LastHitWasLow, IsDefeatedNow);
                }
                physicsRig.StepAndApplyRagdoll(
                    lastScaledDt > 0.0001f ? lastScaledDt : (1f / 60f),
                    wantRagdoll: true,
                    isGetupBlend: isGetupNow,
                    fighterRootWorldPos: transform.position,
                    facingSign: Facing,
                    hitStopFrozen: hitStopFrozenNow);
            }
            else
            {
                ragdollArmedForFall = false;
                if (physicsRig.IsRagdollActive)
                {
                    physicsRig.StepAndApplyRagdoll(
                        lastScaledDt > 0.0001f ? lastScaledDt : (1f / 60f),
                        wantRagdoll: false,
                        isGetupBlend: true,
                        fighterRootWorldPos: transform.position,
                        facingSign: Facing,
                        hitStopFrozen: hitStopFrozenNow);
                }
            }

            // Smooth ground-clamp blend across Y = 0.02..0.22m (eliminates 42cm knockdown-bounce teleport pop!)
            float gWeight = IsMonkeyPerched ? 0f : Mathf.Clamp01(1f - Mathf.InverseLerp(0.02f, 0.22f, transform.position.y));
            if (isDownOrDefeated && !IsMonkeyPerched)
            {
                // REAL GROUNDED KNOCKDOWN / KO PRONE:
                // Settle prone bodies flush to the courtyard stone while strictly guaranteeing boots/ankles NEVER penetrate below Y = -0.045m!
                bool flatPronePhase = (IsDefeatedNow && koFallProgress >= 0.55f)
                    || (KnockdownTicks > 20 && (KnockdownInitialTicks - KnockdownTicks) >= 14);
                float kdSoleY = GetLowestSoleWorldY();
                if (gWeight > 0.001f && flatPronePhase && pelvisBone != null && pelvisBone.position.y > 0.34f)
                {
                    float maxSafeDrop = Mathf.Max(0f, kdSoleY + 0.04f);
                    float drop = Mathf.Min(maxSafeDrop, Mathf.Min(0.42f, pelvisBone.position.y - 0.24f)) * gWeight;
                    if (drop > 0f)
                    {
                        mPos.y -= drop;
                        modelRoot.localPosition = mPos;
                        kdSoleY -= drop;
                    }
                }
                float minAllowedKdSole = flatPronePhase ? -0.042f : -0.015f;
                if (kdSoleY < minAllowedKdSole)
                {
                    // Unconditional anti-underground safety lift (protects boots even during mid-air ragdoll tumble/bounce!)
                    float lift = Mathf.Min(1.25f, minAllowedKdSole - kdSoleY);
                    mPos.y += lift;
                    modelRoot.localPosition = mPos;
                }
                if (gWeight > 0.001f)
                {
                    if (pelvisBone != null && pelvisBone.position.y < 0.09f)
                    {
                        mPos.y += Mathf.Min(0.65f, 0.09f - pelvisBone.position.y) * gWeight;
                        modelRoot.localPosition = mPos;
                    }
                    if (headBone != null && headBone.position.y < 0.12f)
                    {
                        mPos.y += Mathf.Min(0.65f, 0.12f - headBone.position.y) * gWeight;
                        modelRoot.localPosition = mPos;
                    }
                }
            }
            else if (gWeight > 0.001f)
            {
                float lowSoleY = GetLowestSoleWorldY();
                bool isLeaping = CurrentMove == MoveId.RollForward || CurrentMove == MoveId.RollBack
                    || CurrentMove == MoveId.ThrowForward || CurrentMove == MoveId.ThrowBack
                    || CurrentMove == MoveId.KickUp || CurrentMove == MoveId.MonkeyAscensionPlunge
                    || CurrentMove == MoveId.MonkeyHeavenlyPillar || CurrentMove == MoveId.EmperorBeastJump
                    || (Hero == HeroId.SunDeng && (CurrentMove == MoveId.Heavy || CurrentMove == MoveId.WeaponBack || CurrentMove == MoveId.Phase2Ultimate))
                    || (IsBeastForm && (CurrentMove == MoveId.KickForward || CurrentMove == MoveId.WeaponUp || CurrentMove == MoveId.Phase2Ultimate));

                if (!isLeaping && !introPoseActive)
                {
                    float rawDelta = Mathf.Clamp(0.002f - lowSoleY, -0.22f, 0.55f);
                    float downWeight = Mathf.Clamp01(1f - Mathf.InverseLerp(0.02f, 0.06f, transform.position.y));
                    float deltaY = rawDelta * (rawDelta < 0f ? downWeight : gWeight);
                    mPos.y += deltaY;
                    modelRoot.localPosition = mPos;
                }
                else if (lowSoleY < 0.002f)
                {
                    mPos.y += Mathf.Min(0.85f, 0.002f - lowSoleY) * gWeight;
                    modelRoot.localPosition = mPos;
                }

                if (pelvisBone != null && pelvisBone.position.y < 0.14f)
                {
                    mPos.y += Mathf.Min(0.65f, 0.14f - pelvisBone.position.y) * gWeight;
                    modelRoot.localPosition = mPos;
                }
                if (headBone != null && headBone.position.y < 0.16f)
                {
                    mPos.y += Mathf.Min(0.65f, 0.16f - headBone.position.y) * gWeight;
                    modelRoot.localPosition = mPos;
                }
            }

            if (!isDownOrDefeated && !introPoseActive && !IsGrappleVictim)
            {
                // 6a-3. Bipedal Two-Bone Leg Grounding & Stance-Foot World-X Lock IK
                ApplyBipedalFootGroundingIK(isDownOrDefeated);
                // Capture kinematic bone velocities for seamless zero-pop ragdoll handoff on future impacts!
                physicsRig.CaptureKinematicPose();
            }

            if (!introPoseActive) wuDisplay?.CarryClearance(this, lastVisualDt, RiposteArmed && CurrentMove == MoveId.Heavy,
                UseCourtGuard && CurrentMove == MoveId.None && !isDownOrDefeated && !IsGrappleVictim && DizzyTicks == 0 &&
                (CatchTicks > 0 || IsGuarding || RiposteWindowTicks >= SF4CourtTempo.ReplyTicks - 2));

            MeetBlade();
            BankGuardEdge();
            FinishGuardPass();
#if UNITY_EDITOR
            RecordRawHit();
#endif
            if (wuDisplay != null && !wuDisplay.BreakingHeavy(this))
                wuDisplay.FollowHit(this, lastVisualDt);
            StepThroughGuard();
#if UNITY_EDITOR
            if (!SkipRetreatGuideForTest)
#endif
                wuDisplay?.GuideRetreat(this);
            // Use the final pose, including room offset and planted foot IK.
            UpdateContactShadows();

            // 6b. Post-pose combat 3D Weapon Blade Ribbon Trail (exact world-space blade tip after ground-clamp & recoil!)
            if (pendingCombatTrailStep && bladeTrail != null && !(introPoseActive && introTrailEnabled))
            {
                if (pendingCombatTrailEmit)
                {
                    // Never bridge a turn, a new cut or a cancelled backswing with a
                    // triangle across the spine. Keep the same stroke through hit stop.
                    if (wuBrushSpan > 0f)
                    {
                        if (wuBrushFacing * Facing < 0f || wuBrushMove != CurrentMove || MoveAge < wuBrushAge)
                            bladeTrail.Clear();
                        wuBrushMove = CurrentMove;
                        wuBrushAge = MoveAge;
                        wuBrushFacing = Facing;
                    }
                    bladeTrail.SetStyle(pendingCombatTrailColor, pendingCombatTrailLife, pendingCombatTrailCore,
                        UseCourtGuard, taper: UseCourtGuard && Hero == HeroId.WuYong, strokeWidth: wuBrushSpan);
                    SampleDisplayBlade(out Vector3 bPos, out Vector3 tPos);
                    bladeTrail.PushSegment(bPos, tPos);
                    if (leftBladeTrail != null && SampleLeftBladeTip(out Vector3 lbPos, out Vector3 ltPos))
                    {
                        leftBladeTrail.SetStyle(pendingCombatTrailColor, pendingCombatTrailLife, pendingCombatTrailCore, UseCourtGuard);
                        leftBladeTrail.PushSegment(lbPos, ltPos);
                    }
                }
                bladeTrail.StepAndRebuild(pendingCombatTrailStepDt);
                leftBladeTrail?.StepAndRebuild(pendingCombatTrailStepDt);
                pendingCombatTrailStep = false;
                pendingCombatTrailEmit = false;
            }

            // 7. Animate Xu Xiao's 2D 3x5 (15-bone) Multi-Column Verlet Royal White Paladin Cape!
            UpdatePaladinCapePhysics();
            hasRenderedAnyPose = true;
        }

        /// <summary>
        /// Builds Xu Xiao's sculpted 2D 3x5 (15-bone) skinned Royal White Paladin Cape with antique burnished-gold border,
        /// shoulder clasp medallions, and rich royal crimson inner velvet lining — simulated as a true 2D world-space
        /// multi-column Verlet cloth sheet with structural, horizontal, and shear springs + body collision + combat shockwaves!
        /// </summary>
        private void BuildXuXiaoPaladinCape()
        {
            Transform parentBone = chestBone != null ? chestBone : spineBone;
            if (parentBone == null || paladinCapeGo != null) return;

            // Ensure root transform already matches Facing yaw before computing world-space cape anchor & alignment!
            float baseYaw = Facing >= 0f ? 90f : -90f;
            transform.rotation = Quaternion.Euler(0f, baseYaw + facingYawOffsetDeg, 0f);

            // Compute exact world-space frame aligned to hero's facing so cape local +Z = forward, -Z = back, +Y = up!
            Vector3 fwdWorld = new Vector3(Facing >= 0f ? 1f : -1f, 0f, 0f);
            Quaternion worldAlign = Quaternion.LookRotation(fwdWorld, Vector3.up);
            Vector3 anchorWorldPos = parentBone.position - fwdWorld * 0.21f + Vector3.up * 0.20f;

            // Parent to fighter root (NOT chestBone) so wild torso twists NEVER flip the cape sideways/upward!
            paladinCapeGo = new GameObject("SF4_XuXiao_PaladinCape");
            paladinCapeGo.transform.position = anchorWorldPos;
            paladinCapeGo.transform.rotation = worldAlign;
            paladinCapeGo.transform.SetParent(transform, worldPositionStays: true);

            const int cols = 8;
            const int rows = 8;
            const float capeLen = 1.24f;
            float segLen = capeLen / (CapeRows - 1);

            paladinCapeBones = new Transform[CapeNodeCount];
            paladinCapeNodePos = new Vector3[CapeNodeCount];
            paladinCapeNodePrevPos = new Vector3[CapeNodeCount];
            var bindPoses = new Matrix4x4[CapeNodeCount];

            // Flat 3x5 bone grid (cols: -1 left, 0 center, +1 right; rows: 0 collar .. 4 hem)
            for (int r = 0; r < CapeRows; r++)
            {
                float v = (float)r / (CapeRows - 1);
                float halfW = Mathf.Lerp(0.24f, 0.48f, Mathf.Pow(v, 0.85f));
                for (int c = 0; c < CapeCols; c++)
                {
                    int idx = r * CapeCols + c;
                    float sx = c - 1; // -1, 0, +1
                    string boneName = (r == 0 && c == 1) ? "SF4_XuXiao_Cape_0" : $"SF4_XuXiao_Cape_{r}_{c}";
                    var bGo = new GameObject(boneName);
                    bGo.transform.SetParent(paladinCapeGo.transform, false);
                    bGo.transform.localPosition = new Vector3(sx * halfW * 0.82f, -r * segLen, -r * 0.045f);
                    bGo.transform.localRotation = Quaternion.identity;
                    paladinCapeBones[idx] = bGo.transform;
                    paladinCapeNodePos[idx] = bGo.transform.position;
                    paladinCapeNodePrevPos[idx] = bGo.transform.position;
                    bindPoses[idx] = bGo.transform.worldToLocalMatrix * paladinCapeGo.transform.localToWorldMatrix;
                }
            }
            paladinCapeHasPrevPos = true;

            // Build double-sided pleated cape mesh with bilinear 4-bone skinning across our 3x5 cloth bone sheet!
            int gridVerts = (cols + 1) * (rows + 1);
            var verts = new Vector3[gridVerts * 2];
            var norms = new Vector3[gridVerts * 2];
            var uvs = new Vector2[gridVerts * 2];
            var weights = new BoneWeight[gridVerts * 2];
            var outerTris = new int[cols * rows * 6];
            var innerTris = new int[cols * rows * 6];

            for (int r = 0; r <= rows; r++)
            {
                float v = (float)r / rows; // 0 = shoulder clasp, 1 = ankle hem
                float halfW = Mathf.Lerp(0.24f, 0.48f, Mathf.Pow(v, 0.85f));
                float baseBackZ = -v * 0.18f;

                float rf = v * (CapeRows - 1);
                int r0 = Mathf.Clamp(Mathf.FloorToInt(rf), 0, CapeRows - 1);
                int r1 = Mathf.Clamp(r0 + 1, 0, CapeRows - 1);
                float wr1 = r0 == r1 ? 0f : (rf - r0);
                float wr0 = 1f - wr1;

                for (int c = 0; c <= cols; c++)
                {
                    float u = (float)c / cols; // 0..1 across width
                    float sx = (u * 2f - 1f);
                    float x = sx * halfW;
                    float hemCurve = 1.0f - 0.11f * (sx * sx) * v;
                    float y = -v * capeLen * hemCurve;
                    float shoulderWrap = (1f - v) * (sx * sx) * 0.088f;
                    float edgeCurl = v * (sx * sx) * 0.045f;
                    float pleats = Mathf.Sin(u * Mathf.PI * 5.0f) * 0.048f * Mathf.SmoothStep(0f, 1f, v);
                    float z = baseBackZ + shoulderWrap + edgeCurl + pleats;

                    int idxOut = r * (cols + 1) + c;
                    int idxIn = gridVerts + idxOut;

                    float foldSlope = Mathf.Cos(u * Mathf.PI * 5.0f) * 0.34f * v;
                    verts[idxOut] = new Vector3(x, y, z - 0.004f);
                    norms[idxOut] = new Vector3(sx * 0.18f + foldSlope, 0.06f, -1f).normalized;
                    uvs[idxOut] = new Vector2(u, 1f - v);

                    verts[idxIn] = new Vector3(x, y, z + 0.004f);
                    norms[idxIn] = new Vector3(-sx * 0.18f - foldSlope, -0.06f, 1f).normalized;
                    uvs[idxIn] = new Vector2(u, 1f - v);

                    float cf = u * (CapeCols - 1);
                    int c0 = Mathf.Clamp(Mathf.FloorToInt(cf), 0, CapeCols - 1);
                    int c1 = Mathf.Clamp(c0 + 1, 0, CapeCols - 1);
                    float wc1 = c0 == c1 ? 0f : (cf - c0);
                    float wc0 = 1f - wc1;

                    var bw = new BoneWeight
                    {
                        boneIndex0 = r0 * CapeCols + c0, weight0 = wr0 * wc0,
                        boneIndex1 = r0 * CapeCols + c1, weight1 = wr0 * wc1,
                        boneIndex2 = r1 * CapeCols + c0, weight2 = wr1 * wc0,
                        boneIndex3 = r1 * CapeCols + c1, weight3 = wr1 * wc1
                    };
                    weights[idxOut] = bw;
                    weights[idxIn] = bw;
                }
            }

            int ti = 0;
            for (int r = 0; r < rows; r++)
            {
                for (int c = 0; c < cols; c++)
                {
                    int a = r * (cols + 1) + c;
                    int b = a + 1;
                    int d = a + (cols + 1);
                    int e = d + 1;
                    outerTris[ti] = a; outerTris[ti + 1] = b; outerTris[ti + 2] = d;
                    outerTris[ti + 3] = b; outerTris[ti + 4] = e; outerTris[ti + 5] = d;
                    int ia = gridVerts + a, ib = gridVerts + b, id = gridVerts + d, ie = gridVerts + e;
                    innerTris[ti] = ia; innerTris[ti + 1] = id; innerTris[ti + 2] = ib;
                    innerTris[ti + 3] = ib; innerTris[ti + 4] = id; innerTris[ti + 5] = ie;
                    ti += 6;
                }
            }

            var mesh = new Mesh { name = "SF4_XuXiao_PaladinCapeMesh", subMeshCount = 2 };
            mesh.vertices = verts;
            mesh.normals = norms;
            mesh.uv = uvs;
            mesh.boneWeights = weights;
            mesh.bindposes = bindPoses;
            mesh.SetTriangles(outerTris, 0);
            mesh.SetTriangles(innerTris, 1);
            mesh.RecalculateBounds();
            paladinCapeOwnedAssets.Add(mesh);

            Texture2D capeTex = BuildPaladinCapeTexture(256);
            paladinCapeOwnedAssets.Add(capeTex);

            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            var outerMat = new Material(pbr) { name = "SF4_XuXiao_PaladinCapeOuterMat" };
            outerMat.SetTexture("_BaseMap", capeTex);
            outerMat.SetColor("_BaseColor", new Color(0.90f, 0.87f, 0.81f, 1f));
            outerMat.SetFloat("_Metallic", 0.06f);
            outerMat.SetFloat("_Roughness", 0.74f);
            outerMat.SetVector("_RimColor", new Vector4(0.96f, 0.84f, 0.56f, 1f));
            outerMat.SetFloat("_RimIntensity", 0.14f);
            outerMat.SetFloat("_Cull", 2f);
            paladinCapeOwnedAssets.Add(outerMat);

            var innerMat = new Material(pbr) { name = "SF4_XuXiao_PaladinCapeInnerMat" };
            innerMat.SetColor("_BaseColor", new Color(0.56f, 0.09f, 0.09f, 1f));
            innerMat.SetFloat("_Metallic", 0.04f);
            innerMat.SetFloat("_Roughness", 0.74f);
            innerMat.SetVector("_RimColor", new Vector4(0.92f, 0.28f, 0.14f, 1f));
            innerMat.SetFloat("_RimIntensity", 0.15f);
            innerMat.SetFloat("_Cull", 2f);
            paladinCapeOwnedAssets.Add(innerMat);

            var smr = paladinCapeGo.AddComponent<SkinnedMeshRenderer>();
            smr.sharedMesh = mesh;
            smr.bones = paladinCapeBones;
            smr.rootBone = paladinCapeBones[1];
            smr.sharedMaterials = new[] { outerMat, innerMat };
            smr.shadowCastingMode = ShadowCastingMode.Off;
            smr.receiveShadows = true;
            smr.updateWhenOffscreen = false;
            smr.localBounds = new Bounds(new Vector3(0f, -0.62f, -0.35f), new Vector3(2.6f, 2.6f, 2.6f));
            baseRigCache?.renderers.Add(smr);
            if (baseRigCache != null)
            {
                baseRigCache.uniqueMaterials.Add(outerMat);
                baseRigCache.uniqueMaterials.Add(innerMat);
            }
            if (!IsBeastForm)
            {
                heroRenderers.Add(smr);
                activeUniqueMaterials.Add(outerMat);
                activeUniqueMaterials.Add(innerMat);
                materialStateInitialized = false;
            }

            // Two gleaming 24k gold shoulder clasp medallions anchoring the cape cleanly onto the white pauldrons
            var claspMat = new Material(pbr) { name = "SF4_XuXiao_PaladinCapeClaspMat" };
            claspMat.SetColor("_BaseColor", new Color(0.88f, 0.69f, 0.26f, 1f));
            claspMat.SetFloat("_Metallic", 0.88f);
            claspMat.SetFloat("_Roughness", 0.24f);
            paladinCapeOwnedAssets.Add(claspMat);
            baseRigCache?.uniqueMaterials.Add(claspMat);
            if (!IsBeastForm)
            {
                activeUniqueMaterials.Add(claspMat);
                materialStateInitialized = false;
            }

            for (int side = -1; side <= 1; side += 2)
            {
                var clasp = GameObject.CreatePrimitive(PrimitiveType.Sphere);
                clasp.name = side < 0 ? "SF4_CapeClasp_L" : "SF4_CapeClasp_R";
                if (Application.isPlaying) Destroy(clasp.GetComponent<Collider>());
                else DestroyImmediate(clasp.GetComponent<Collider>());
                clasp.transform.SetParent(paladinCapeBones[1], false);
                clasp.transform.localPosition = new Vector3(side * 0.22f, 0.00f, 0.04f);
                clasp.transform.localScale = new Vector3(0.082f, 0.082f, 0.044f);
                var cmr = clasp.GetComponent<MeshRenderer>();
                if (cmr != null)
                {
                    cmr.sharedMaterial = claspMat;
                    cmr.shadowCastingMode = ShadowCastingMode.Off;
                    baseRigCache?.renderers.Add(cmr);
                    if (!IsBeastForm) heroRenderers.Add(cmr);
                }
            }
        }

        private static Texture2D BuildPaladinCapeTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, true)
            {
                name = "T_XuXiao_PaladinCape",
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            Color ivory = new Color(0.92f, 0.89f, 0.83f, 1f);
            Color ivoryShade = new Color(0.68f, 0.64f, 0.58f, 1f);
            Color hemDust = new Color(0.56f, 0.52f, 0.47f, 1f);
            Color burnishedGold = new Color(0.76f, 0.58f, 0.22f, 1f);
            Color darkGoldEdge = new Color(0.42f, 0.30f, 0.10f, 1f);
            Color crimsonTrim = new Color(0.52f, 0.07f, 0.07f, 1f);

            for (int y = 0; y < size; y++)
            {
                float v = (y + 0.5f) / size; // 0 = bottom hem, 1 = shoulder collar
                float bottomWeather = Mathf.Clamp01(1f - v * 3.8f); // Subtle battlefield weathering near lower hem
                for (int x = 0; x < size; x++)
                {
                    float u = (x + 0.5f) / size;
                    float edgeDist = Mathf.Min(u, 1f - u);

                    // Heavy woven ivory linen + natural vertical 5-fold drapery shading (ZERO flat blocky emblem!)
                    float foldAO = 0.5f + 0.5f * Mathf.Sin(u * Mathf.PI * 5.0f);
                    float fineWeave = 0.5f + 0.5f * Mathf.Sin(u * 130f) * Mathf.Cos(v * 130f);
                    float clothShade = Mathf.Lerp(0.34f, 1.0f, foldAO * 0.72f + fineWeave * 0.28f);
                    Color c = Color.Lerp(ivoryShade, ivory, clothShade);
                    c = Color.Lerp(c, hemDust, bottomWeather * 0.38f);

                    // Refined antique burnished-gold border + royal crimson inner piping + delicate filigree hem band
                    bool outerGoldBorder = edgeDist < 0.034f || v < 0.048f || v > 0.964f;
                    bool goldSeam = (edgeDist >= 0.034f && edgeDist < 0.042f) || (v >= 0.048f && v < 0.058f);
                    bool innerCrimsonLine = (edgeDist >= 0.042f && edgeDist < 0.060f) || (v >= 0.058f && v < 0.078f);
                    bool lowerFiligree = (v >= 0.102f && v < 0.116f && edgeDist > 0.060f);
                    float filigreeNotch = Mathf.Sin(u * Mathf.PI * 18f);

                    float foldMul = 0.72f + 0.28f * foldAO;
                    if (outerGoldBorder || (lowerFiligree && filigreeNotch > -0.25f))
                    {
                        c = burnishedGold * foldMul;
                    }
                    else if (goldSeam)
                    {
                        c = darkGoldEdge * foldMul;
                    }
                    else if (innerCrimsonLine)
                    {
                        c = crimsonTrim * foldMul;
                    }
                    c.a = 1f;
                    cols[y * size + x] = c;
                }
            }
            tex.SetPixels(cols);
            tex.Apply(true, true);
            return tex;
        }

        private void UpdatePaladinCapePhysics()
        {
            if (SF4CombatEngine.IsGloballyPaused
                || paladinCapeBones == null || paladinCapeBones.Length < CapeNodeCount
                || paladinCapeNodePos == null || paladinCapeNodePrevPos == null
                || paladinCapeGo == null || !paladinCapeGo.activeInHierarchy)
            {
                return;
            }

            Transform anchorBone = chestBone != null ? chestBone : spineBone;
            if (anchorBone == null) return;

            bool proneNow = KnockdownTicks > 0 || IsDefeatedNow;
            Vector3 fwdWorld = new Vector3(Facing >= 0f ? 1f : -1f, 0f, 0f);
            Vector3 anchorPos = proneNow
                ? (anchorBone.position - fwdWorld * 0.14f + Vector3.up * 0.10f)
                : (anchorBone.position - fwdWorld * 0.21f + Vector3.up * 0.20f);

            paladinCapeGo.transform.position = anchorPos;
            paladinCapeGo.transform.rotation = Quaternion.LookRotation(fwdWorld, Vector3.up);
            Vector3 rightAxis = paladinCapeGo.transform.right;

            const float capeLen = 1.24f;
            float segLen = capeLen / (CapeRows - 1);
            const float collarHalfW = 0.20f;

            Vector3 col0Anchor = anchorPos - rightAxis * collarHalfW;
            Vector3 col1Anchor = anchorPos;
            Vector3 col2Anchor = anchorPos + rightAxis * collarHalfW;

            bool needReset = !paladinCapeHasPrevPos || Vector3.SqrMagnitude(col1Anchor - paladinCapeNodePos[1]) > 0.20f;
            if (needReset)
            {
                for (int r = 0; r < CapeRows; r++)
                {
                    float v = (float)r / (CapeRows - 1);
                    float halfW = Mathf.Lerp(collarHalfW, 0.39f, Mathf.Pow(v, 0.85f));
                    float backStep = proneNow ? (r * 0.08f) : (r * (introPoseActive && introRiderWeight > 0.1f ? 0.20f : 0.085f));
                    float downStep = proneNow ? (r * 0.04f) : (r * segLen * (introPoseActive && introRiderWeight > 0.1f ? 0.76f : 0.95f));
                    for (int c = 0; c < CapeCols; c++)
                    {
                        int idx = r * CapeCols + c;
                        float sx = c - 1;
                        Vector3 restPos = anchorPos + rightAxis * (sx * halfW) + new Vector3(-fwdWorld.x * backStep, -downStep, 0f);
                        restPos.y = Mathf.Max(proneNow ? 0.035f : 0.06f, restPos.y);
                        paladinCapeNodePos[idx] = restPos;
                        paladinCapeNodePrevPos[idx] = restPos;
                    }
                }
                paladinCapeHasPrevPos = true;
            }

            float dt = Mathf.Clamp(lastScaledDt, 0f, 0.033f);
            if (dt > 0.0001f)
            {
                Vector3 anchorVel = (col1Anchor - paladinCapeNodePos[1]) / dt;
                float fwdSpeed = proneNow ? 0f : Mathf.Clamp(Vector3.Dot(anchorVel, fwdWorld), -3.5f, 8.5f);
                float gallopWind = (!proneNow && introPoseActive && introRiderWeight > 0.1f) ? 8.2f : 0f;
                float actionWind = (!proneNow && CurrentMove != MoveId.None) ? 4.4f : 0f;
                float airWind = (!proneNow && transform.position.y > 0.12f) ? 4.8f : 0f;
                float backPushAccel = proneNow ? 0.0f : (3.0f + Mathf.Max(0f, fwdSpeed) * 2.4f + gallopWind + actionWind + airWind);

                // Pin top collar row (r == 0) onto shoulders
                paladinCapeNodePos[0] = col0Anchor; paladinCapeNodePrevPos[0] = col0Anchor;
                paladinCapeNodePos[1] = col1Anchor; paladinCapeNodePrevPos[1] = col1Anchor;
                paladinCapeNodePos[2] = col2Anchor; paladinCapeNodePrevPos[2] = col2Anchor;

                float dtSq = dt * dt;
                for (int r = 1; r < CapeRows; r++)
                {
                    for (int c = 0; c < CapeCols; c++)
                    {
                        int idx = r * CapeCols + c;
                        float sx = c - 1;
                        Vector3 cur = paladinCapeNodePos[idx];
                        Vector3 prev = paladinCapeNodePrevPos[idx];
                        Vector3 vel = Vector3.ClampMagnitude((cur - prev) * 0.90f, 0.14f);

                        // Independent column phase offset gives organic 3D ripples & corner flutter!
                        float colPhase = c * 1.18f;
                        float sway = proneNow ? 0f : Mathf.Sin(statePulseTime * 4.5f - r * 0.85f + colPhase) * (1.8f + r * 0.72f);
                        float latWave = proneNow ? 0f : Mathf.Cos(statePulseTime * 3.4f - r * 0.75f + colPhase) * (0.95f + r * 0.45f) + sx * (actionWind * 0.35f);
                        Vector3 accel = -fwdWorld * (backPushAccel + sway) + Vector3.up * (proneNow ? -26.0f : -16.8f) + rightAxis * latWave;

                        if (pendingCapeShockwaveStrength > 0.05f)
                        {
                            Vector3 fromOrg = cur - pendingCapeShockwaveOrigin;
                            float d2 = fromOrg.sqrMagnitude + 0.25f;
                            if (d2 < 16f)
                            {
                                accel += fromOrg.normalized * (pendingCapeShockwaveStrength * 16f / d2);
                            }
                        }

                        paladinCapeNodePrevPos[idx] = cur;
                        paladinCapeNodePos[idx] = cur + vel + accel * dtSq;
                    }
                }
                pendingCapeShockwaveStrength = 0f;

                Vector3 pelvisPos = pelvisBone != null ? pelvisBone.position : (transform.position + Vector3.up * 0.92f);
                float floorClamp = proneNow ? 0.035f : 0.06f;

                // 4 XPBD iterations: vertical structural, horizontal width, diagonal shear, torso/pelvis clearance & floor!
                for (int iter = 0; iter < 4; iter++)
                {
                    paladinCapeNodePos[0] = col0Anchor;
                    paladinCapeNodePos[1] = col1Anchor;
                    paladinCapeNodePos[2] = col2Anchor;

                    // Vertical structural springs
                    for (int r = 1; r < CapeRows; r++)
                    {
                        for (int c = 0; c < CapeCols; c++)
                        {
                            int idx = r * CapeCols + c;
                            int upIdx = (r - 1) * CapeCols + c;
                            Vector3 d = paladinCapeNodePos[idx] - paladinCapeNodePos[upIdx];
                            float dist = d.magnitude;
                            if (dist > 1e-4f)
                            {
                                if (r == 1)
                                {
                                    paladinCapeNodePos[idx] = paladinCapeNodePos[upIdx] + d * (segLen / dist);
                                }
                                else
                                {
                                    Vector3 corr = d * ((dist - segLen) / dist * 0.5f);
                                    paladinCapeNodePos[upIdx] += corr;
                                    paladinCapeNodePos[idx] -= corr;
                                }
                            }
                        }
                    }

                    // Horizontal width + diagonal shear springs
                    for (int r = 1; r < CapeRows; r++)
                    {
                        float v = (float)r / (CapeRows - 1);
                        float colGap = Mathf.Lerp(collarHalfW, 0.39f, Mathf.Pow(v, 0.85f));
                        float diagLen = Mathf.Sqrt(segLen * segLen + colGap * colGap);
                        for (int c = 0; c < CapeCols - 1; c++)
                        {
                            SolveCapeConstraint(r * CapeCols + c, r * CapeCols + c + 1, colGap, pinA: false);
                            // Shear diagonals prevent cloth ribbon from collapsing horizontally
                            SolveCapeConstraint((r - 1) * CapeCols + c, r * CapeCols + c + 1, diagLen, pinA: r == 1);
                            SolveCapeConstraint((r - 1) * CapeCols + c + 1, r * CapeCols + c, diagLen, pinA: r == 1);
                        }
                    }

                    // Body capsule clearance & stone floor clamp
                    for (int r = 1; r < CapeRows; r++)
                    {
                        for (int c = 0; c < CapeCols; c++)
                        {
                            int idx = r * CapeCols + c;
                            Vector3 pt = paladinCapeNodePos[idx];
                            if (!proneNow)
                            {
                                // Keep heavy cloak draping naturally behind body & pelvis
                                float minBack = r * 0.048f;
                                float backDist = Vector3.Dot(pt - anchorPos, -fwdWorld);
                                if (backDist < minBack) pt += (-fwdWorld) * (minBack - backDist);
                                Vector3 fromPel = pt - pelvisPos;
                                float pelSq = fromPel.sqrMagnitude;
                                if (pelSq < 0.24f * 0.24f && pelSq > 1e-5f)
                                {
                                    pt = pelvisPos + fromPel * (0.24f / Mathf.Sqrt(pelSq));
                                }
                                float maxNodeY = paladinCapeNodePos[(r - 1) * CapeCols + c].y + segLen * 0.15f;
                                if (pt.y > maxNodeY) pt.y = maxNodeY;
                            }
                            if (pt.y < floorClamp) pt.y = floorClamp;
                            paladinCapeNodePos[idx] = pt;
                        }
                    }
                }
            }
            else
            {
                Vector3 shift = col1Anchor - paladinCapeNodePos[1];
                for (int i = 0; i < CapeNodeCount; i++)
                {
                    paladinCapeNodePos[i] += shift;
                    paladinCapeNodePrevPos[i] += shift;
                }
            }

            // Apply world-space node positions & locally twisted 2D sheet orientations to all 15 skinned bones!
            for (int r = 0; r < CapeRows; r++)
            {
                for (int c = 0; c < CapeCols; c++)
                {
                    int idx = r * CapeCols + c;
                    if (paladinCapeBones[idx] == null) continue;
                    paladinCapeBones[idx].position = paladinCapeNodePos[idx];

                    Vector3 dirDown = r < CapeRows - 1
                        ? (paladinCapeNodePos[(r + 1) * CapeCols + c] - paladinCapeNodePos[idx])
                        : (paladinCapeNodePos[idx] - paladinCapeNodePos[(r - 1) * CapeCols + c]);
                    if (dirDown.sqrMagnitude < 1e-5f) dirDown = Vector3.down;
                    else dirDown.Normalize();

                    Vector3 localRight = c < CapeCols - 1
                        ? (paladinCapeNodePos[r * CapeCols + c + 1] - paladinCapeNodePos[idx])
                        : (paladinCapeNodePos[idx] - paladinCapeNodePos[r * CapeCols + c - 1]);
                    if (localRight.sqrMagnitude < 1e-5f) localRight = rightAxis;
                    else localRight.Normalize();

                    Vector3 upAxis = -dirDown;
                    Vector3 fwdAxis = Vector3.Cross(localRight, upAxis);
                    if (fwdAxis.sqrMagnitude < 1e-4f) fwdAxis = fwdWorld;
                    else fwdAxis.Normalize();
                    paladinCapeBones[idx].rotation = Quaternion.LookRotation(fwdAxis, upAxis);
                }
            }

            // Track live hem-corner 3D spread for automated 2D cloth telemetry
            int hemL = (CapeRows - 1) * CapeCols;
            int hemR = hemL + (CapeCols - 1);
            PaladinCapeMaxCornerSpread = Vector3.Distance(paladinCapeNodePos[hemL], paladinCapeNodePos[hemR]);
        }

        private void SolveCapeConstraint(int idxA, int idxB, float targetLen, bool pinA)
        {
            Vector3 d = paladinCapeNodePos[idxB] - paladinCapeNodePos[idxA];
            float dist = d.magnitude;
            if (dist < 1e-4f) return;
            float err = (dist - targetLen) / dist;
            if (pinA)
            {
                paladinCapeNodePos[idxB] -= d * (err * 0.85f);
            }
            else
            {
                Vector3 half = d * (err * 0.42f);
                paladinCapeNodePos[idxA] += half;
                paladinCapeNodePos[idxB] -= half;
            }
        }

        private void ApplyMountedStraddlePose(float w)
        {
            float fSign = Facing >= 0f ? 1f : -1f;
            Vector3 pitchAxis = new Vector3(0f, 0f, -fSign);
            Vector3 splayAxis = new Vector3(fSign, 0f, 0f);
            if (thighLeftBone != null)
            {
                ApplyWorldDeltaRotation(thighLeftBone, -16.0f * w, pitchAxis);
                ApplyWorldDeltaRotation(thighLeftBone, -18.0f * w, splayAxis);
            }
            if (kneeLeftBone != null)
            {
                ApplyWorldDeltaRotation(kneeLeftBone, 24.0f * w, pitchAxis);
            }
            if (thighRightBone != null)
            {
                ApplyWorldDeltaRotation(thighRightBone, -24.0f * w, pitchAxis);
                ApplyWorldDeltaRotation(thighRightBone, 20.0f * w, splayAxis);
            }
            if (kneeRightBone != null)
            {
                ApplyWorldDeltaRotation(kneeRightBone, 28.0f * w, pitchAxis);
            }
        }

        private static void ApplyWorldDeltaRotation(Transform bone, float angleDeg, Vector3 worldAxis)
        {
            if (bone == null || Mathf.Abs(angleDeg) < 0.05f || worldAxis.sqrMagnitude < 1e-5f) return;
            Quaternion qDelta = Quaternion.AngleAxis(angleDeg, worldAxis.normalized);
            bone.rotation = qDelta * bone.rotation;
        }

        // A single low-density patch for ambient occlusion, with a sharper
        // contact patch on each sole. These are independent of sun shadows.
        private Material bodyShadowMat, leftShadowMat, rightShadowMat;
        private float bodyOpacity=-1f, leftOpacity=-1f, rightOpacity=-1f;
        private static readonly int ShadowColorId = Shader.PropertyToID("_Color");

        private static void SetShadowOpacity(Material material, ref float previous, float opacity)
        {
            if (material == null || Mathf.Abs(previous-opacity)<.001f) return;
            Color color=material.GetColor(ShadowColorId);
            color.a=opacity;
            material.SetColor(ShadowColorId,color);
            previous=opacity;
        }

        private static float SoleContact(Vector3 point)
        {
            float lift = Mathf.InverseLerp(.008f,.46f,point.y);
            float contact = 1f-lift;
            return contact*contact;
        }

        private static void PlaceFootShadow(Transform patch, Material material, ref float previous,
            Vector3 sole, float contact)
        {
            if (patch==null || !patch.gameObject.activeSelf) return;
            patch.position = new Vector3(sole.x,.012f,sole.z);
            // A raised foot casts a softer, lighter impression. Do not shrink
            // it to a pin-sized opaque dot as it leaves the ground.
            float size=contact>0f ? Mathf.Lerp(.57f,.42f,contact) : 0f;
            patch.localScale = new Vector3(size*1.34f,size,1f);
            SetShadowOpacity(material,ref previous,.82f*contact);
        }

        private void UpdateContactShadows()
        {
            Vector3 root=transform.position;
            root.x+=roomX+wuStrideX+meetSpace;
            Vector3 left=soleLeftMarker!=null ? soleLeftMarker.position : root-Vector3.right*.18f;
            Vector3 right=soleRightMarker!=null ? soleRightMarker.position : root+Vector3.right*.18f;
            float l=SoleContact(left), r=SoleContact(right);
            if (contactShadowDisc!=null && contactShadowDisc.gameObject.activeSelf)
            {
                // Follow the supporting foot on a kick. Blend toward the root
                // throughout takeoff instead of snapping across at 35 cm.
                float lift=Mathf.Max(0f,root.y);
                float air=Mathf.SmoothStep(0f,1f,Mathf.InverseLerp(.015f,.78f,lift));
                float support=Mathf.Max(l,r);
                Vector3 center=Vector3.Lerp(left,right,.5f+.34f*(r-l));
                center=Vector3.Lerp(root,center,(1f-air)*(.36f+.64f*support));
                float spread=Mathf.Clamp(Mathf.Abs(left.x-right.x),.34f,1.60f);
                float width=Mathf.Lerp(1.18f,1.04f+.72f*spread,Mathf.Min(l,r));
                contactShadowDisc.position=new Vector3(center.x,.009f,center.z);
                contactShadowDisc.localScale=new Vector3(Mathf.Lerp(width,1.48f,air),.98f+.22f*air,1f);
                float opacity=Mathf.Lerp(.34f,.46f,support)/(1f+1.8f*lift*lift);
                SetShadowOpacity(bodyShadowMat,ref bodyOpacity,opacity);
            }
            PlaceFootShadow(contactShadowLeftFoot,leftShadowMat,ref leftOpacity,left,l);
            PlaceFootShadow(contactShadowRightFoot,rightShadowMat,ref rightOpacity,right,r);
        }

        private void BuildContactShadowDisc()
        {
            if (contactShadowDisc != null) return;
            Transform parentTf = transform.parent != null ? transform.parent : transform;
            Shader sh = Shader.Find("BladeRift/URP/SF4_ContactShadow");
            Transform MakeShadowQuad(string quadName, Vector3 initScale, out Material shadowMat)
            {
                // Allocate once per patch. Keep the material constant buffer
                // independent so moving one foot never fades the other.
                shadowMat = sh != null ? new Material(sh) : null;
                if (shadowMat!=null) paladinCapeOwnedAssets.Add(shadowMat);
                var q = GameObject.CreatePrimitive(PrimitiveType.Quad);
                q.name = quadName;
                var col = q.GetComponent<Collider>();
                if (col != null)
                {
                    if (Application.isPlaying) Destroy(col);
                    else DestroyImmediate(col);
                }
                q.transform.SetParent(parentTf, false);
                q.transform.rotation = Quaternion.Euler(90f, 0f, 0f);
                q.transform.localScale = initScale;
                var mr = q.GetComponent<MeshRenderer>();
                if (mr != null && shadowMat != null)
                {
                    mr.sharedMaterial = shadowMat;
                    mr.shadowCastingMode = ShadowCastingMode.Off;
                    mr.receiveShadows = false;
                }
                else if (mr != null)
                {
                    q.SetActive(false);
                }
                paladinCapeOwnedAssets.Add(q);
                return q.transform;
            }

            contactShadowDisc = MakeShadowQuad($"SF4_ContactShadow_{SideIndex}", new Vector3(1.22f, 0.96f, 1f),out bodyShadowMat);
            contactShadowLeftFoot = MakeShadowQuad($"SF4_FootShadowL_{SideIndex}", new Vector3(0.46f, 0.40f, 1f),out leftShadowMat);
            contactShadowRightFoot = MakeShadowQuad($"SF4_FootShadowR_{SideIndex}", new Vector3(0.46f, 0.40f, 1f),out rightShadowMat);
            if (bodyShadowMat!=null) bodyShadowMat.SetFloat("_Softness",1f);
        }

        public string BoundWeaponBoneName => weaponBaseBone != null ? weaponBaseBone.name : "";

        private FormRigCache BuildFormRigCache(GameObject activeGo, bool isBeast)
        {
            var cache = new FormRigCache();
            var seenMats = new HashSet<Material>();
            var seenWeaponMats = new HashSet<Material>();
            var seenVeinMats = new HashSet<Material>();
            int bestSmrVerts = -1;
            foreach (Renderer r in activeGo.GetComponentsInChildren<Renderer>(true))
            {
                cache.renderers.Add(r);
                if (r is SkinnedMeshRenderer smr)
                {
                    // The imported Wu skin is already in the model's bind space.
                    // Keep its render root stable when the animated pelvis turns.
                    // No retargeting of the skeleton or of the combat sockets.
                    if (wuDisplay != null && !isBeast)
                    {
                        smr.rootBone = smr.transform;
                        // Hit-stop, rematches and capture cameras can render more
                        // than one sampled pose within a single Unity player frame.
                        // Never reuse a palette from the previous stance.
                        smr.forceMatrixRecalculationPerRender = true;
                    }
#if UNITY_EDITOR
                    if (!Application.isPlaying) smr.forceMatrixRecalculationPerRender = true;
#endif
                    smr.updateWhenOffscreen = false;
                    // Generous 3.8x3.6x3.8m local bounds prevent culling during leaps, perch, knockdowns, or Beast claw lunges!
                    smr.localBounds = new Bounds(new Vector3(0f, 1.1f, 0f), new Vector3(3.8f, 3.6f, 3.8f));
                    string smrLower = smr.name.ToLowerInvariant();
                    if (!smrLower.Contains("cape") && !smrLower.Contains("head") && smr.sharedMesh != null)
                    {
                        int vc = smr.sharedMesh.vertexCount;
                        if (vc > bestSmrVerts)
                        {
                            bestSmrVerts = vc;
                            cache.primarySkinnedMesh = smr;
                        }
                    }
                    else if (cache.primarySkinnedMesh == null && !smrLower.Contains("cape"))
                    {
                        cache.primarySkinnedMesh = smr;
                    }
                }
                // Disable shadow casting on double-sided portrait head/neck meshes so Sun Deng & other heroes NEVER self-shadow dark blotches!
                string rn = r.name.ToLowerInvariant();
                bool isHeadRenderer = rn.Contains("head") || rn.Contains("neck") || rn.Contains("likeness") || rn.Contains("face");
                bool isWeaponRenderer = !isHeadRenderer && !rn.Contains("cape")
                    && (rn.Contains("wpn") || rn.Contains("weapon") || rn.Contains("katana") || rn.Contains("odachi")
                        || rn.Contains("sword") || rn.Contains("staff") || rn.Contains("pillar")
                        || rn.Contains("blade") || rn.Contains("gauntlet") || rn.Contains("claw"));
                var mats = r.sharedMaterials;
                if (mats != null)
                {
                    for (int m = 0; m < mats.Length; m++)
                    {
                        Material mat = mats[m];
                        if (mat == null) continue;
                        if (seenMats.Add(mat))
                        {
                            cache.uniqueMaterials.Add(mat);
                        }
                        string mn = mat.name.ToLowerInvariant();
                        if (!isHeadRenderer)
                        {
                            if (mn.Contains("head") || mn.Contains("neck") || mn.Contains("material.001"))
                            {
                                isHeadRenderer = true;
                            }
                        }
                        bool isWeaponMat = isWeaponRenderer
                            || (!mn.Contains("head") && !mn.Contains("face") && !mn.Contains("cape")
                                && (mn.Contains("wpn") || mn.Contains("weapon") || mn.Contains("katana") || mn.Contains("odachi")
                                    || mn.Contains("sword") || mn.Contains("staff") || mn.Contains("pillar")
                                    || mn.Contains("blade") || mn.Contains("gauntlet") || mn.Contains("claw")));
                        if (isWeaponMat && seenWeaponMats.Add(mat))
                        {
                            cache.weaponMaterials.Add(mat);
                        }
                        if (isBeast && !mn.Contains("eye") && seenVeinMats.Add(mat))
                        {
                            cache.beastVeinMaterials.Add(mat);
                        }
                    }
                }
                if (isHeadRenderer)
                {
                    r.shadowCastingMode = ShadowCastingMode.Off;
                }
            }
            BindSkeletonSockets(activeGo.transform, savedRigMeta, cache, isBeast);
            BuildPoseBlendBoneCache(activeGo.transform, cache);
            return cache;
        }

        private static void BuildPoseBlendBoneCache(Transform modelRoot, FormRigCache cache)
        {
            var uniqueBones = new HashSet<Transform>();
            var orderedBones = new List<Transform>(64);

            static void TryAddBone(Transform t, Transform rootTf, HashSet<Transform> seen, List<Transform> list)
            {
                if (t == null || t == rootTf) return;
                string bn = t.name;
                if (bn.StartsWith("SF4_", StringComparison.Ordinal)) return;
                string lower = bn.ToLowerInvariant();
                if (SF4SpringBone.IsClothJointName(lower)) return;
                if (lower.Contains("collider") || lower.Contains("camera") || lower.Contains("light")) return;
                // Facial joints are driven by SF4FacialRig20
                if (lower.Contains("jaw") || lower.Contains("eyelid") || lower.Contains("brow") || lower.Contains("lip")
                    || lower.Contains("cheek") || lower.Contains("eye_joint") || lower.Contains("nostrill")
                    || lower.Contains("nosetip") || lower.Contains("tooth") || lower.Contains("face_joints")) return;
                if (seen.Add(t)) list.Add(t);
            }

            for (int i = 0; i < cache.renderers.Count; i++)
            {
                if (cache.renderers[i] is SkinnedMeshRenderer smr && smr.bones != null)
                {
                    var bones = smr.bones;
                    for (int b = 0; b < bones.Length; b++)
                    {
                        TryAddBone(bones[b], modelRoot, uniqueBones, orderedBones);
                    }
                }
            }

            TryAddBone(cache.pelvisBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.spineBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.chestBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.neckBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.headBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.clavicleLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.clavicleRightBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.upperArmLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.forearmLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.upperArmRightBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.forearmRightBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.handLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.weaponBaseBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.leftWeaponBaseBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.thighLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.kneeLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.footLeftBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.thighRightBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.kneeRightBone, modelRoot, uniqueBones, orderedBones);
            TryAddBone(cache.footRightBone, modelRoot, uniqueBones, orderedBones);

            cache.poseBlendBones = orderedBones.ToArray();
            int len = cache.poseBlendBones.Length;
            cache.poseSnapRots = new Quaternion[len];
            cache.poseCleanAnimRots = new Quaternion[len];
            cache.posePrevCleanRots = new Quaternion[len];
            cache.poseVelAxes = new Vector3[len];
            cache.poseVelDegPerSec = new float[len];
            for (int i = 0; i < len; i++)
            {
                cache.poseSnapRots[i] = Quaternion.identity;
                cache.poseCleanAnimRots[i] = Quaternion.identity;
                cache.posePrevCleanRots[i] = Quaternion.identity;
                cache.poseVelAxes[i] = Vector3.up;
                cache.poseVelDegPerSec[i] = 0f;
            }
        }

        private void ApplyFormRigCache(FormRigCache cache)
        {
            if (cache == null) return;
            heroRenderers.Clear();
            heroRenderers.AddRange(cache.renderers);
            activeUniqueMaterials.Clear();
            activeUniqueMaterials.AddRange(cache.uniqueMaterials);
            activeWeaponMaterials.Clear();
            activeWeaponMaterials.AddRange(cache.weaponMaterials);
            activeBeastVeinMaterials.Clear();
            activeBeastVeinMaterials.AddRange(cache.beastVeinMaterials);
            PrimaryBodySkinnedMesh = cache.primarySkinnedMesh;
            materialStateInitialized = false;
            lastAppliedWeaponGlow = -1f;
            lastAppliedVeinPulse = -1f;

            poseBlendBones = cache.poseBlendBones;
            poseSnapRots = cache.poseSnapRots;
            poseCleanAnimRots = cache.poseCleanAnimRots;
            posePrevCleanRots = cache.posePrevCleanRots;
            poseVelAxes = cache.poseVelAxes;
            poseVelDegPerSec = cache.poseVelDegPerSec;
            hasCleanAnimRots = false;
            hasPrevCleanRots = false;
            ClearPoseInertialization(clearRenderedFlag: false);

            pelvisBone = cache.pelvisBone;
            pelvisRestLocalPos = cache.pelvisRestLocalPos;
            scapularLeftBone = cache.scapularLeftBone;
            scapularRightBone = cache.scapularRightBone;
            scapularLeftRestPos = cache.scapularLeftRestPos;
            scapularRightRestPos = cache.scapularRightRestPos;
            bicepsTwistRightBone = cache.bicepsTwistRightBone;
            bicepsTwistRightRestRot = cache.bicepsTwistRightRestRot;
            spineBone = cache.spineBone;
            chestBone = cache.chestBone;
            neckBone = cache.neckBone;
            headBone = cache.headBone;
            headLocalUpAxis = cache.headLocalUpAxis;
            hasHeadLocalUpAxis = cache.hasHeadLocalUpAxis;
            clavicleLeftBone = cache.clavicleLeftBone;
            clavicleRightBone = cache.clavicleRightBone;
            upperArmLeftBone = cache.upperArmLeftBone;
            forearmLeftBone = cache.forearmLeftBone;
            handLeftBone = cache.handLeftBone;
            upperArmRightBone = cache.upperArmRightBone;
            forearmRightBone = cache.forearmRightBone;
            thighLeftBone = cache.thighLeftBone;
            kneeLeftBone = cache.kneeLeftBone;
            thighRightBone = cache.thighRightBone;
            kneeRightBone = cache.kneeRightBone;
            weaponBaseBone = cache.weaponBaseBone;
            weaponBaseMarker = cache.weaponBaseMarker;
            weaponTipMarker = cache.weaponTipMarker;
            leftWeaponBaseBone = cache.leftWeaponBaseBone;
            leftWeaponBaseMarker = cache.leftWeaponBaseMarker;
            leftWeaponTipMarker = cache.leftWeaponTipMarker;
            footRightBone = cache.footRightBone;
            footLeftBone = cache.footLeftBone;
            soleLeftMarker = cache.soleLeftMarker;
            soleRightMarker = cache.soleRightMarker;

            physicsRig.Bind(
                pelvisBone, spineBone, chestBone, neckBone, headBone,
                upperArmLeftBone, forearmLeftBone, upperArmRightBone, forearmRightBone,
                thighLeftBone, kneeLeftBone, footLeftBone,
                thighRightBone, kneeRightBone, footRightBone,
                clavicleLeftBone, clavicleRightBone);
            springBone?.SetPelvisCollider(pelvisBone);
            meshCloth?.SetBodyColliders(pelvisBone, chestBone, thighLeftBone, thighRightBone);
        }

        private void CaptureRestPoseAndSoleMarkers(Transform root, FormRigCache cache)
        {
            if (cache == null) return;
            if (cache.pelvisBone != null) cache.pelvisRestLocalPos = cache.pelvisBone.localPosition;
            if (cache.scapularLeftBone != null) cache.scapularLeftRestPos = cache.scapularLeftBone.localPosition;
            if (cache.scapularRightBone != null) cache.scapularRightRestPos = cache.scapularRightBone.localPosition;
            if (cache.bicepsTwistRightBone != null) cache.bicepsTwistRightRestRot = cache.bicepsTwistRightBone.localRotation;
            if (cache.headBone != null)
            {
                cache.headLocalUpAxis = cache.headBone.InverseTransformDirection(Vector3.up).normalized;
                cache.hasHeadLocalUpAxis = cache.headLocalUpAxis.sqrMagnitude > 0.5f;
            }

            cache.soleLeftMarker = EnsureSoleMarker(cache.footLeftBone, root, "SF4_Sole_L");
            cache.soleRightMarker = EnsureSoleMarker(cache.footRightBone, root, "SF4_Sole_R");
            SymmetrizeSoleMarkers(cache.footLeftBone, cache.soleLeftMarker, cache.footRightBone, cache.soleRightMarker, root);

            pelvisRestLocalPos = cache.pelvisRestLocalPos;
            scapularLeftRestPos = cache.scapularLeftRestPos;
            scapularRightRestPos = cache.scapularRightRestPos;
            bicepsTwistRightRestRot = cache.bicepsTwistRightRestRot;
            headLocalUpAxis = cache.headLocalUpAxis;
            hasHeadLocalUpAxis = cache.hasHeadLocalUpAxis;
            soleLeftMarker = cache.soleLeftMarker;
            soleRightMarker = cache.soleRightMarker;
        }

        private static Transform EnsureSoleMarker(Transform foot, Transform modelRoot, string markerName)
        {
            if (foot == null || modelRoot == null) return null;
            Transform existing = foot.Find(markerName);
            if (existing != null) return existing;

            // Compute exact world-downward boot sole position in modelRoot space (handles mirrored upside-down foot_r cleanly!)
            Vector3 footInRoot = modelRoot.InverseTransformPoint(foot.position);
            Transform toe = null;
            foreach (Transform child in foot.GetComponentsInChildren<Transform>(true))
            {
                if (child != foot && child.name.ToLowerInvariant().Contains("toe"))
                {
                    toe = child;
                    break;
                }
            }
            float soleYInRoot;
            if (toe != null)
            {
                Vector3 toeInRoot = modelRoot.InverseTransformPoint(toe.position);
                soleYInRoot = Mathf.Max(0f, toeInRoot.y - 0.026f);
            }
            else
            {
                soleYInRoot = Mathf.Max(0f, footInRoot.y - Mathf.Clamp(footInRoot.y, 0.04f, 0.13f));
            }
            float drop = Mathf.Clamp(footInRoot.y - soleYInRoot, 0.03f, 0.16f);
            Vector3 soleInRoot = new Vector3(footInRoot.x, footInRoot.y - drop, footInRoot.z);
            Vector3 soleWorld = modelRoot.TransformPoint(soleInRoot);

            var marker = new GameObject(markerName).transform;
            marker.SetParent(foot, false);
            marker.localPosition = foot.InverseTransformPoint(soleWorld);
            return marker;
        }

        /// <summary>
        /// Load-time 30Hz 3D strike-peak & follow-through analyzer ported from DuelCascadeurCharacter.buildClipLookup:
        /// Measures real weapon tip / foot / chain-hand velocity & forward reach across every combat AnimationClip
        /// so Unity locks every attack's visual strike apex directly onto the active hitbox window at authentic 1.0x speed!
        /// </summary>
        private void AnalyzeCombatClipPeaks(GameObject modelGo, Animation anim, Dictionary<string, ClipTimingMeta> table)
        {
            table.Clear();
            if (modelGo == null || anim == null) return;

            Transform rootTf = modelGo.transform;
            foreach (AnimationState st in anim)
            {
                if (st == null || st.clip == null) continue;
                AnimationClip clip = st.clip;
                float span = Mathf.Max(0.05f, clip.length);
                string low = NormalizeClipKey(st.name);

                bool skip = low.Contains("idle") || low.Contains("walk") || low.Contains("backstep")
                    || low.Contains("guard") || low.Contains("victory") || low.Contains("knockdown")
                    || low.Contains("getup") || low.Contains("hit") || low.Contains("roll")
                    || low.Contains("dash") || low.Contains("jump") || low.Contains("heavy_charge")
                    || low.Contains("climb_stance") || low.Contains("revive");
                if (skip)
                {
                    table[st.name] = new ClipTimingMeta { duration = span, strikePeakSec = span * 0.4f, followThroughEndSec = span, hasPeak = false };
                    continue;
                }

                bool isKick = low.Contains("kick");
                bool isChain = low.Contains("chain");
                bool isPlunge = low.Contains("ultimate") || low.Contains("down") || low.Contains("pillar");

                int samples = Mathf.Clamp(Mathf.CeilToInt(span / (1f / 30f)) + 1, 6, 96);
                float dt = span / (samples - 1);
                float[] speeds = new float[samples];
                float[] scores = new float[samples];
                Vector3 prevA = Vector3.zero, prevB = Vector3.zero;
                bool hasPrevA = false, hasPrevB = false;
                float maxSpeed = 0f, maxScore = 0f;

                for (int s = 0; s < samples; s++)
                {
                    float t = s * dt;
                    clip.SampleAnimation(modelGo, t);
                    float pelZ = pelvisBone != null ? rootTf.InverseTransformPoint(pelvisBone.position).z : 0f;
                    float v = 0f, fwdZ = -10f, fwdVel = 0f, downVel = 0f;

                    if (isKick)
                    {
                        if (footRightBone != null)
                        {
                            Vector3 p = rootTf.InverseTransformPoint(footRightBone.position);
                            fwdZ = Mathf.Max(fwdZ, p.z - pelZ);
                            if (hasPrevA) { v = Mathf.Max(v, Vector3.Distance(p, prevA) / dt); fwdVel = Mathf.Max(fwdVel, (p.z - prevA.z) / dt); }
                            prevA = p; hasPrevA = true;
                        }
                        if (footLeftBone != null)
                        {
                            Vector3 p = rootTf.InverseTransformPoint(footLeftBone.position);
                            fwdZ = Mathf.Max(fwdZ, p.z - pelZ);
                            if (hasPrevB) { v = Mathf.Max(v, Vector3.Distance(p, prevB) / dt); fwdVel = Mathf.Max(fwdVel, (p.z - prevB.z) / dt); }
                            prevB = p; hasPrevB = true;
                        }
                    }
                    else if (isChain && handLeftBone != null)
                    {
                        Vector3 p = rootTf.InverseTransformPoint(handLeftBone.position);
                        fwdZ = p.z - pelZ;
                        if (hasPrevA) { v = Vector3.Distance(p, prevA) / dt; fwdVel = (p.z - prevA.z) / dt; }
                        prevA = p; hasPrevA = true;
                    }
                    else if (weaponTipMarker != null)
                    {
                        Vector3 p = rootTf.InverseTransformPoint(weaponTipMarker.position);
                        fwdZ = p.z - pelZ;
                        if (hasPrevA)
                        {
                            v = Vector3.Distance(p, prevA) / dt;
                            fwdVel = (p.z - prevA.z) / dt;
                            downVel = (prevA.y - p.y) / dt;
                        }
                        prevA = p; hasPrevA = true;
                    }

                    speeds[s] = v;
                    float score;
                    if (isPlunge)
                    {
                        float rg = 0.55f + Mathf.Min(2.0f, Mathf.Max(0f, fwdZ));
                        score = (v * 0.45f + Mathf.Max(0f, fwdVel) * 0.55f + Mathf.Max(0f, downVel) * 0.95f) * rg;
                    }
                    else
                    {
                        float rg = fwdZ > 0.22f ? (0.45f + Mathf.Min(2.4f, fwdZ)) : 0.15f;
                        score = (v * 0.55f + Mathf.Max(0f, fwdVel) * 0.90f) * rg;
                    }
                    scores[s] = score;
                    if (t <= span * 0.86f)
                    {
                        if (v > maxSpeed) maxSpeed = v;
                        if (t >= Mathf.Min(0.14f, span * 0.20f) && score > maxScore) maxScore = score;
                    }
                }

                if (maxSpeed > 0.8f && maxScore > 0.1f)
                {
                    int searchStart = Mathf.Max(1, Mathf.CeilToInt(Mathf.Min(0.14f, span * 0.20f) / dt));
                    int searchEnd = Mathf.Clamp(Mathf.FloorToInt((span * 0.85f) / dt), searchStart, samples - 1);
                    float thresh = maxScore * 0.56f;
                    int peakIdx = searchStart;
                    float peakVal = 0f;
                    bool foundCluster = false;
                    for (int s = searchStart; s <= searchEnd; s++)
                    {
                        if (!foundCluster)
                        {
                            if (scores[s] >= thresh) { foundCluster = true; peakVal = scores[s]; peakIdx = s; }
                        }
                        else
                        {
                            if (scores[s] >= peakVal) { peakVal = scores[s]; peakIdx = s; }
                            else if (scores[s] < thresh * 0.65f) break;
                        }
                    }
                    if (!foundCluster)
                    {
                        for (int s = searchStart; s <= searchEnd; s++)
                        {
                            if (scores[s] > peakVal) { peakVal = scores[s]; peakIdx = s; }
                        }
                    }

                    float peakSec = Mathf.Max(0.08f, peakIdx * dt);
                    float motionFloor = Mathf.Max(0.55f, maxSpeed * 0.14f);
                    int lastIdx = peakIdx;
                    for (int s = samples - 1; s >= peakIdx; s--)
                    {
                        if (speeds[s] >= motionFloor) { lastIdx = s; break; }
                    }
                    float endSec = Mathf.Min(span, Mathf.Max(peakSec + 0.22f, lastIdx * dt + 0.14f));
                    table[st.name] = new ClipTimingMeta { duration = span, strikePeakSec = peakSec, followThroughEndSec = endSec, hasPeak = true };
                }
                else
                {
                    table[st.name] = new ClipTimingMeta { duration = span, strikePeakSec = span * 0.36f, followThroughEndSec = span * 0.88f, hasPeak = false };
                }
            }
        }

        private static void RegisterAnimationsInto(
            GameObject root,
            Animation importedAnim,
            AnimationClip[] extraClips,
            out Animation animOut,
            Dictionary<string, string> lookup)
        {
            animOut = importedAnim != null ? importedAnim : root.GetComponentInChildren<Animation>(true);
            if (animOut == null && extraClips != null && extraClips.Length > 0)
            {
                animOut = root.AddComponent<Animation>();
            }
            lookup.Clear();
            if (animOut == null) return;

            animOut.playAutomatically = false;
            animOut.cullingType = AnimationCullingType.AlwaysAnimate;

            if (extraClips != null)
            {
                for (int i = 0; i < extraClips.Length; i++)
                {
                    AnimationClip clip = extraClips[i];
                    if (clip == null) continue;
                    clip.legacy = true;
                    if (animOut.GetClip(clip.name) == null)
                    {
                        animOut.AddClip(clip, clip.name);
                    }
                }
            }

            foreach (AnimationState st in animOut)
            {
                if (st == null || st.clip == null) continue;
                string rawName = st.name;
                string norm = NormalizeClipKey(rawName);
                bool shouldLoop = norm == "idle" || norm == "walk" || norm == "backstep"
                    || norm == "guard" || norm == "monkey_climb_stance";
                st.clip.wrapMode = shouldLoop ? WrapMode.Loop : WrapMode.ClampForever;
                st.wrapMode = st.clip.wrapMode;

                if (!lookup.ContainsKey(rawName)) lookup[rawName] = rawName;
                if (!string.IsNullOrEmpty(norm) && !lookup.ContainsKey(norm))
                {
                    lookup[norm] = rawName;
                }
            }
        }

        private static string NormalizeClipKey(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            string s = raw.Trim().ToLowerInvariant();
            string[] suffixes =
            {
                "_liuquanwei_beast_rig", "_beast_rig",
                "_wuyong_rig", "_xuxiao_rig", "_sundeng_rig", "_liuquanwei_rig",
                "_rig", "_armature"
            };
            for (int i = 0; i < suffixes.Length; i++)
            {
                if (s.EndsWith(suffixes[i], StringComparison.Ordinal))
                {
                    s = s.Substring(0, s.Length - suffixes[i].Length);
                    break;
                }
            }
            return s;
        }

        private string ResolveClipName(string key, string fallback = null)
        {
            if (!string.IsNullOrEmpty(key) && clipLookup.TryGetValue(key, out string exact)) return exact;
            if (!string.IsNullOrEmpty(fallback) && clipLookup.TryGetValue(fallback, out string fb)) return fb;
            if (clipLookup.TryGetValue("idle", out string idleClip)) return idleClip;
            return null;
        }

        private void PlayNormalizedClip(string key, float fade, bool forceRestart, bool loop, string fallback = null)
        {
            if (humanoidDriver != null && humanoidDriver.IsBound && !IsBeastForm)
            {
                humanoidDriver.PlayCombatState(key, fadeSec: fade > 0.001f ? fade : 0.08f, forceRestart: forceRestart, fallbackKey: fallback ?? "idle");
                activeClipName = key ?? "idle";
                lastClipWasDriven = !loop;
                return;
            }
            if (legacyAnim == null || clipLookup.Count == 0) return;
            string resolved = ResolveClipName(key, fallback);
            if (string.IsNullOrEmpty(resolved)) return;

            AnimationState st = legacyAnim[resolved];
            if (st != null)
            {
                st.wrapMode = loop ? WrapMode.Loop : WrapMode.ClampForever;
                st.speed = loop ? Mathf.Max(0.1f, currentAnimSpeed) : 0f;
                if (forceRestart) st.time = 0f;
            }

            bool clipChanged = !string.Equals(activeClipName, resolved, StringComparison.Ordinal);
            if (fade <= 0.001f)
            {
                ClearPoseInertialization(clearRenderedFlag: false);
                legacyAnim.Play(resolved, PlayMode.StopAll);
            }
            else if (forceRestart || !loop || lastClipWasDriven || !legacyAnim.isPlaying)
            {
                if (clipChanged || forceRestart)
                {
                    CapturePoseInertialization(loop ? Mathf.Max(fade, 0.125f) : fade);
                }
                legacyAnim.Play(resolved, PlayMode.StopAll);
            }
            else if (clipChanged)
            {
#if UNITY_EDITOR
                if (!Application.isPlaying)
                {
                    CapturePoseInertialization(fade);
                    legacyAnim.Play(resolved, PlayMode.StopAll);
                    activeClipName = resolved;
                    lastClipWasDriven = !loop;
                    return;
                }
#endif
                // Smooth native CrossFade for looping locomotion transitions (idle <-> walk <-> backstep)
                ClearPoseInertialization(clearRenderedFlag: false);
                legacyAnim.CrossFade(resolved, fade, PlayMode.StopAll);
            }
            activeClipName = resolved;
            lastClipWasDriven = !loop;
        }

        private void BindSkeletonSockets(Transform root, HeroRigMetadata rigMeta, FormRigCache cache, bool isBeast)
        {
            string requestedRightBone = isBeast
                ? "f_main4_m_r"
                : (rigMeta != null && !string.IsNullOrWhiteSpace(rigMeta.bladeBone)
                    ? rigMeta.bladeBone.Trim().ToLowerInvariant()
                    : (rigMeta?.rightWeapon != null && !string.IsNullOrWhiteSpace(rigMeta.rightWeapon.boneName)
                        ? rigMeta.rightWeapon.boneName.Trim().ToLowerInvariant()
                        : ""));
            string requestedLeftBone = isBeast
                ? "f_main4_m_l"
                : (rigMeta?.leftWeapon != null && !string.IsNullOrWhiteSpace(rigMeta.leftWeapon.boneName)
                    ? rigMeta.leftWeapon.boneName.Trim().ToLowerInvariant()
                    : "");

            // STRICT 2-PASS PRIORITY: weapon_socket_r ALWAYS wins over parent hand_r (fixes ~92-110 deg off-axis weapon trails!)
            Transform exactRightWeapon = null;
            Transform socketRightWeapon = null;
            Transform fallbackRightHand = null;
            Transform exactLeftWeapon = null;
            Transform socketLeftWeapon = null;
            Transform fallbackLeftHand = null;
            Transform fallbackKneeLeft = null;
            Transform fallbackKneeRight = null;

            foreach (Transform t in root.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (cache.pelvisBone == null && (n == "pelvis" || n == "hips")) cache.pelvisBone = t;
                if (cache.scapularLeftBone == null && n == "scapular_l") cache.scapularLeftBone = t;
                if (cache.scapularRightBone == null && n == "scapular_r") cache.scapularRightBone = t;
                if (cache.bicepsTwistRightBone == null && n == "biceps_twist_r") cache.bicepsTwistRightBone = t;
                if (cache.spineBone == null && (n == "stomach" || n == "spine" || n == "spine1" || n == "spine_01")) cache.spineBone = t;
                if (cache.chestBone == null && (n == "chest" || n == "spine2" || n == "spine_02")) cache.chestBone = t;
                if (cache.neckBone == null && (n == "neck" || n == "neck_01" || n == "neck1")) cache.neckBone = t;
                if (cache.headBone == null && n == "head") cache.headBone = t;
                if (cache.clavicleLeftBone == null && (n == "clavicle_l" || n == "clavicle.l" || n == "leftshoulder")) cache.clavicleLeftBone = t;
                if (cache.clavicleRightBone == null && (n == "clavicle_r" || n == "clavicle.r" || n == "rightshoulder")) cache.clavicleRightBone = t;
                if (cache.upperArmLeftBone == null && (n == "upperarm_l" || n == "upperarm.l" || n == "biceps_l" || n == "arm_l" || n == "leftarm")) cache.upperArmLeftBone = t;
                if (cache.forearmLeftBone == null && (n == "forearm_l" || n == "forearm.l" || n == "lowerarm_l" || n == "leftforearm")) cache.forearmLeftBone = t;
                if (cache.handLeftBone == null && (n == "hand_l" || n == "hand.l" || n == "lefthand")) cache.handLeftBone = t;
                if (cache.upperArmRightBone == null && (n == "upperarm_r" || n == "upperarm.r" || n == "biceps_r" || n == "arm_r" || n == "rightarm")) cache.upperArmRightBone = t;
                if (cache.forearmRightBone == null && (n == "forearm_r" || n == "forearm.r" || n == "lowerarm_r" || n == "rightforearm")) cache.forearmRightBone = t;
                if (cache.thighLeftBone == null && (n == "thigh_l" || n == "thigh.l" || n == "upleg_l" || n == "leftupleg")) cache.thighLeftBone = t;
                if (cache.kneeLeftBone == null && (n == "calf_l" || n == "shin_l" || n == "shin.l" || n == "leg_l" || n == "leftleg")) cache.kneeLeftBone = t;
                if (fallbackKneeLeft == null && n == "knee_l") fallbackKneeLeft = t;
                if (cache.thighRightBone == null && (n == "thigh_r" || n == "thigh.r" || n == "upleg_r" || n == "rightupleg")) cache.thighRightBone = t;
                if (cache.kneeRightBone == null && (n == "calf_r" || n == "shin_r" || n == "shin.r" || n == "leg_r" || n == "rightleg")) cache.kneeRightBone = t;
                if (fallbackKneeRight == null && n == "knee_r") fallbackKneeRight = t;
                if (cache.footRightBone == null && (n == "foot_r" || n == "foot.r" || n == "rightfoot")) cache.footRightBone = t;
                if (cache.footLeftBone == null && (n == "foot_l" || n == "foot.l" || n == "leftfoot")) cache.footLeftBone = t;

                if (!string.IsNullOrEmpty(requestedRightBone) && n == requestedRightBone) exactRightWeapon = t;
                if (socketRightWeapon == null && (n == "weapon_socket_r" || n == "weapon_r")) socketRightWeapon = t;
                if (fallbackRightHand == null && (n == "hand_r" || n == "hand.r" || n == "righthand")) fallbackRightHand = t;

                if (!string.IsNullOrEmpty(requestedLeftBone) && n == requestedLeftBone) exactLeftWeapon = t;
                if (socketLeftWeapon == null && (n == "weapon_socket_l" || n == "weapon_l")) socketLeftWeapon = t;
                if (fallbackLeftHand == null && (n == "hand_l" || n == "hand.l" || n == "lefthand")) fallbackLeftHand = t;
            }
            if (cache.spineBone == null) cache.spineBone = cache.chestBone;
            if (cache.kneeLeftBone == null) cache.kneeLeftBone = fallbackKneeLeft;
            if (cache.kneeRightBone == null) cache.kneeRightBone = fallbackKneeRight;

            cache.weaponBaseBone = exactRightWeapon ?? socketRightWeapon ?? fallbackRightHand;
            cache.leftWeaponBaseBone = exactLeftWeapon ?? (isBeast ? fallbackLeftHand : (Hero == HeroId.LiuQuanwei ? (fallbackLeftHand ?? socketLeftWeapon) : socketLeftWeapon));

            if (cache.weaponBaseBone != null)
            {
                Transform existingBase = cache.weaponBaseBone.Find("SF4_BladeBaseMarker");
                Transform existingTip = cache.weaponBaseBone.Find("SF4_BladeTipMarker");
                if (existingBase != null && existingTip != null)
                {
                    cache.weaponBaseMarker = existingBase;
                    cache.weaponTipMarker = existingTip;
                }
                else
                {
                    var baseMarker = new GameObject("SF4_BladeBaseMarker").transform;
                    baseMarker.SetParent(cache.weaponBaseBone, false);
                    var tipMarker = new GameObject("SF4_BladeTipMarker").transform;
                    tipMarker.SetParent(cache.weaponBaseBone, false);

                    if (rigMeta != null && rigMeta.bladeBaseOffset != null && rigMeta.bladeBaseOffset.Length == 3 &&
                        rigMeta.bladeTipOffset != null && rigMeta.bladeTipOffset.Length == 3 && !isBeast)
                    {
                        baseMarker.localPosition = new Vector3(-rigMeta.bladeBaseOffset[0], rigMeta.bladeBaseOffset[1], rigMeta.bladeBaseOffset[2]);
                        tipMarker.localPosition = new Vector3(-rigMeta.bladeTipOffset[0], rigMeta.bladeTipOffset[1], rigMeta.bladeTipOffset[2]);
                    }
                    else if (isBeast)
                    {
                        baseMarker.localPosition = new Vector3(0f, 0.0504f, 0f);
                        tipMarker.localPosition = new Vector3(0f, -0.36f, 0f);
                    }
                    else
                    {
                        float len = Hero switch
                        {
                            HeroId.XuXiao => 1.33f,
                            HeroId.SunDeng => 1.56f,
                            HeroId.WuYong => 1.54f,
                            _ => 0.28f
                        };
                        baseMarker.localPosition = Vector3.zero;
                        tipMarker.localPosition = Hero == HeroId.LiuQuanwei ? new Vector3(0f, -len, 0f) : new Vector3(0f, 0f, -len);
                    }
                    cache.weaponBaseMarker = baseMarker;
                    cache.weaponTipMarker = tipMarker;
                }
            }

            if (Hero == HeroId.LiuQuanwei && cache.leftWeaponBaseBone != null)
            {
                Transform existingLBase = cache.leftWeaponBaseBone.Find("SF4_LeftBladeBaseMarker");
                Transform existingLTip = cache.leftWeaponBaseBone.Find("SF4_LeftBladeTipMarker");
                if (existingLBase != null && existingLTip != null)
                {
                    cache.leftWeaponBaseMarker = existingLBase;
                    cache.leftWeaponTipMarker = existingLTip;
                }
                else
                {
                    var lBase = new GameObject("SF4_LeftBladeBaseMarker").transform;
                    lBase.SetParent(cache.leftWeaponBaseBone, false);
                    var lTip = new GameObject("SF4_LeftBladeTipMarker").transform;
                    lTip.SetParent(cache.leftWeaponBaseBone, false);
                    if (isBeast)
                    {
                        lBase.localPosition = new Vector3(0f, -0.0504f, 0f);
                        lTip.localPosition = new Vector3(0f, 0.36f, 0f);
                    }
                    else
                    {
                        lBase.localPosition = new Vector3(0f, 0.04f, 0f);
                        lTip.localPosition = new Vector3(0f, 0.262f, 0f);
                    }
                    cache.leftWeaponBaseMarker = lBase;
                    cache.leftWeaponTipMarker = lTip;
                }
            }
        }
    }
}
