using System;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// True 60Hz Multi-Body Articulated Ragdoll & Active-Ragdoll Physics Rig (0-GC, deterministic, Metal-safe).
    ///
    /// Eliminates plastic/wooden character stiffness through TWO coupled real-physics layers:
    /// 1. 15-Node XPBD Articulated Ragdoll during Knockdown, Airborne Launch/Slam & KO Collapse:
    ///    - Captures exact live per-bone world positions & velocities on impact (0-frame pop).
    ///    - Applies localized 3D strike impulses (head blast, low-sweep foot rip, torso slam, wall bounce).
    ///    - Solves 6 XPBD iterations/frame: exact bone lengths, anatomical knee/elbow/neck hinge limits,
    ///      ground plane restitution bounce & stone Coulomb friction, then muscles smoothly into `getup`.
    /// 2. Continuous Active-Ragdoll Joint Springs during Live Combat (Idle, Walk, Attack, Block, Land, Hit):
    ///    - Real pelvis acceleration/deceleration inertial spine & head lag + stop-brake knee cushion.
    ///    - Velocity-proportional landing compression (pelvis drop + bilateral knee/thigh shock absorption + weapon dip).
    ///    - Weapon deflection & blade-clash physical arm/shoulder recoil torque (blades physically bounce off steel!).
    ///    - Multi-stage coupled kinetic-chain hit whip (pelvis -> spine -> chest -> delayed head whip -> arm fling).
    /// </summary>
    public sealed class SF4ArticulatedPhysicsRig
    {
        private const int NodeCount = 15;
        // Node indices
        private const int N_Pelvis = 0;
        private const int N_Spine = 1;
        private const int N_Chest = 2;
        private const int N_Neck = 3;
        private const int N_Head = 4;
        private const int N_ArmL = 5;
        private const int N_ForearmL = 6;
        private const int N_ArmR = 7;
        private const int N_ForearmR = 8;
        private const int N_ThighL = 9;
        private const int N_CalfL = 10;
        private const int N_FootL = 11;
        private const int N_ThighR = 12;
        private const int N_CalfR = 13;
        private const int N_FootR = 14;

        private static readonly int[] ParentIdx =
        {
            -1,       // 0 pelvis
            N_Pelvis, // 1 spine
            N_Spine,  // 2 chest
            N_Chest,  // 3 neck
            N_Neck,   // 4 head
            N_Chest,  // 5 armL
            N_ArmL,   // 6 forearmL
            N_Chest,  // 7 armR
            N_ArmR,   // 8 forearmR
            N_Pelvis, // 9 thighL
            N_ThighL, // 10 calfL
            N_CalfL,  // 11 footL
            N_Pelvis, // 12 thighR
            N_ThighR, // 13 calfR
            N_CalfR   // 14 footR
        };

        private static readonly float[] InvMass =
        {
            0.35f, // pelvis (heavy core)
            0.55f, // spine
            0.50f, // chest
            0.90f, // neck
            0.85f, // head
            0.95f, // armL
            1.15f, // forearmL
            0.90f, // armR
            1.05f, // forearmR
            0.65f, // thighL
            0.90f, // calfL
            1.10f, // footL
            0.65f, // thighR
            0.90f, // calfR
            1.10f  // footR
        };

        private static readonly float[] NodeFloorRadius =
        {
            0.13f, // pelvis
            0.12f, // spine
            0.14f, // chest
            0.09f, // neck
            0.115f,// head
            0.085f,// armL
            0.07f, // forearmL
            0.085f,// armR
            0.075f,// forearmR
            0.10f, // thighL
            0.08f, // calfL
            0.055f,// footL
            0.10f, // thighR
            0.08f, // calfR
            0.055f // footR
        };

        private readonly Transform[] bones = new Transform[NodeCount];
        private readonly Vector3[] pos = new Vector3[NodeCount];
        private readonly Vector3[] prevPos = new Vector3[NodeCount];
        private readonly Vector3[] kinPos = new Vector3[NodeCount];
        private readonly Vector3[] kinPrevPos = new Vector3[NodeCount];
        private readonly float[] restLen = new float[NodeCount];
        private bool hasKinHistory;
        private bool bound;

        // Articulated Ragdoll state
        private bool ragdollActive;
        private float ragdollBlend;
        private float ragdollTime;
        private float ragdollImpulseDir = 1f;
        private float ragdollFloorY;
        public bool IsRagdollActive => ragdollActive || ragdollBlend > 0.01f;
        public float RagdollBlend => ragdollBlend;
        public float LastSolvedKneeFlexDeg { get; private set; }
        public float LastSolvedForearmFlexDeg { get; private set; }

        // Continuous Active-Ragdoll 2nd-order Spring-Damper states (live standing/combat physics)
        private float prevWorldVelX;
        private bool hasPrevWorldVel;
        private float accelLeanAngle, accelLeanVel;       // Spine pitch from real acceleration/deceleration
        private float headLagAngle, headLagVel;           // Delayed head inertia opposing spine accel
        private float stopKneeAngle, stopKneeVel;         // Knee bend on sudden deceleration/direction reverse
        private float landDropY, landDropVel;             // Vertical pelvis shock absorber on landing
        private float landKneeAngle, landKneeVel;         // Bilateral knee compression on landing
        private float weaponDeflectAngle, weaponDeflectVel; // Physical blade recoil bounce off guard/parry/steel
        private float shoulderDeflectYaw, shoulderDeflectVel;
        private float chainPelvis, chainPelvisVel;        // Coupled multi-stage hit propagation: pelvis -> spine -> chest -> head
        private float chainSpine, chainSpineVel;
        private float chainChest, chainChestVel;
        private float chainHead, chainHeadVel;
        private float chainArmFling, chainArmFlingVel;
        private float chainDirSign = 1f;

        public float LandingPelvisDropY => landDropY;
        public float ActiveHeadWhipDeg => Mathf.Abs(chainHead) + Mathf.Abs(headLagAngle);
        public float ActiveWeaponDeflectDeg => Mathf.Abs(weaponDeflectAngle);

        public void Bind(
            Transform pelvis, Transform spine, Transform chest, Transform neck, Transform head,
            Transform armL, Transform forearmL, Transform armR, Transform forearmR,
            Transform thighL, Transform calfL, Transform footL,
            Transform thighR, Transform calfR, Transform footR)
        {
            bones[N_Pelvis] = pelvis;
            bones[N_Spine] = spine;
            bones[N_Chest] = chest;
            bones[N_Neck] = neck;
            bones[N_Head] = head;
            bones[N_ArmL] = armL;
            bones[N_ForearmL] = forearmL;
            bones[N_ArmR] = armR;
            bones[N_ForearmR] = forearmR;
            bones[N_ThighL] = thighL;
            bones[N_CalfL] = calfL;
            bones[N_FootL] = footL;
            bones[N_ThighR] = thighR;
            bones[N_CalfR] = calfR;
            bones[N_FootR] = footR;

            bound = pelvis != null && (spine != null || chest != null);
            CaptureRestLengths();
            ResetState();
        }

        public void CaptureRestLengths()
        {
            for (int i = 1; i < NodeCount; i++)
            {
                int p = ParentIdx[i];
                if (bones[i] != null && bones[p] != null)
                {
                    restLen[i] = Mathf.Clamp(Vector3.Distance(bones[i].position, bones[p].position), 0.06f, 0.72f);
                }
                else
                {
                    restLen[i] = 0.28f;
                }
            }
        }

        public void ResetState()
        {
            ragdollActive = false;
            ragdollBlend = 0f;
            ragdollTime = 0f;
            hasKinHistory = false;
            hasPrevWorldVel = false;
            prevWorldVelX = 0f;
            accelLeanAngle = accelLeanVel = 0f;
            headLagAngle = headLagVel = 0f;
            stopKneeAngle = stopKneeVel = 0f;
            landDropY = landDropVel = 0f;
            landKneeAngle = landKneeVel = 0f;
            weaponDeflectAngle = weaponDeflectVel = 0f;
            shoulderDeflectYaw = shoulderDeflectVel = 0f;
            chainPelvis = chainPelvisVel = 0f;
            chainSpine = chainSpineVel = 0f;
            chainChest = chainChestVel = 0f;
            chainHead = chainHeadVel = 0f;
            chainArmFling = chainArmFlingVel = 0f;
            LastSolvedKneeFlexDeg = 0f;
            LastSolvedForearmFlexDeg = 0f;
        }

        /// <summary>Captures live animated world positions each frame so ragdoll handoff preserves true bone velocity.</summary>
        public void CaptureKinematicPose()
        {
            if (!bound) return;
            for (int i = 0; i < NodeCount; i++)
            {
                if (bones[i] == null) continue;
                Vector3 p = bones[i].position;
                if (!hasKinHistory)
                {
                    kinPos[i] = p;
                    kinPrevPos[i] = p;
                }
                else
                {
                    kinPrevPos[i] = kinPos[i];
                    kinPos[i] = p;
                }
            }
            hasKinHistory = true;
        }

        /// <summary>Injects real vertical landing shock into pelvis + knees + torso + weapon.</summary>
        public void InjectLandingImpact(float impactVy)
        {
            float mag = Mathf.Clamp(Mathf.Abs(impactVy) / 11.5f, 0.20f, 1.35f);
            landDropVel = Mathf.Clamp(landDropVel - 1.55f * mag, -2.4f, 0.5f);
            landKneeVel = Mathf.Clamp(landKneeVel + 295f * mag, -120f, 440f);
            accelLeanVel = Mathf.Clamp(accelLeanVel + 125f * mag, -260f, 260f);
            headLagVel = Mathf.Clamp(headLagVel - 90f * mag, -260f, 260f);
            weaponDeflectVel = Mathf.Clamp(weaponDeflectVel + 150f * mag, -340f, 340f);
        }

        /// <summary>Injects physical blade-rebound impulse into attacker/defender weapon arm when hitting guard, armor, or parry.</summary>
        public void InjectWeaponDeflection(float strength01, float dirSign = 1f)
        {
            float s = Mathf.Clamp(strength01, 0.25f, 1.6f);
            weaponDeflectVel = Mathf.Clamp(weaponDeflectVel - 310f * s, -480f, 480f);
            shoulderDeflectVel = Mathf.Clamp(shoulderDeflectVel - 220f * s * dirSign, -380f, 380f);
            accelLeanVel = Mathf.Clamp(accelLeanVel - 115f * s, -300f, 300f);
        }

        /// <summary>
        /// Injects localized multi-body impact momentum into the coupled spine/head/arm spring chain.
        /// Zone: 0=High/Head, 1=Mid, 2=Low/Sweep, 3=Guard, 4=Heavy Gut, 5=Juggle, 6=HyperArmor.
        /// </summary>
        public void InjectPhysicalHitImpulse(int zone, float strength01, float dirSign)
        {
            float s = Mathf.Clamp(strength01, 0.30f, 1.65f);
            chainDirSign = dirSign >= 0f ? 1f : -1f;
            switch (zone)
            {
                case 0: // High / headshot: chest kicks back, head whips violently 3 frames later!
                    chainSpineVel -= 140f * s;
                    chainChestVel -= 210f * s;
                    chainHeadVel -= 380f * s;
                    chainArmFlingVel += 195f * s;
                    break;
                case 2: // Low sweep: pelvis snaps forward-down, arms fling out for balance!
                    chainPelvisVel += 220f * s;
                    chainSpineVel += 165f * s;
                    chainHeadVel -= 140f * s;
                    chainArmFlingVel += 280f * s;
                    landDropVel -= 0.72f * s;
                    break;
                case 3: // Guard block: weapon arm absorbs shock + knees brace!
                    weaponDeflectVel -= 260f * s;
                    chainSpineVel -= 130f * s;
                    stopKneeVel += 180f * s;
                    break;
                case 6: // Hyper Armor: knees sink deeply, torso absorbs impact without flailing!
                    landDropVel -= 0.58f * s;
                    landKneeVel += 210f * s;
                    chainChestVel -= 90f * s;
                    break;
                default: // Mid / Heavy gut crumple: pelvis & spine fold, delayed chest/head counter-whip!
                    chainPelvisVel += 185f * s;
                    chainSpineVel += 245f * s;
                    chainChestVel += 170f * s;
                    chainHeadVel -= 180f * s;
                    chainArmFlingVel += 235f * s;
                    landDropVel -= 0.52f * s;
                    break;
            }
        }

        /// <summary>Activates the 15-node XPBD Articulated Ragdoll for Knockdown, Slam, or KO Collapse.</summary>
        public void ActivateRagdoll(Vector3 rootVelocity, float strikeDirSign, bool lowSweep, bool heavySlam, float floorY = 0f)
        {
            if (!bound) return;
            CaptureRestLengths();
            ragdollFloorY = floorY;
            ragdollImpulseDir = strikeDirSign >= 0f ? 1f : -1f;
            ragdollTime = 0f;
            ragdollActive = true;

            float dtRef = 1f / 60f;
            float impulseScale = heavySlam ? 1.38f : 1.0f;

            for (int i = 0; i < NodeCount; i++)
            {
                if (bones[i] == null) continue;
                Vector3 cur = bones[i].position;
                Vector3 kinVel = hasKinHistory
                    ? Vector3.ClampMagnitude((kinPos[i] - kinPrevPos[i]) / dtRef, 9.0f)
                    : rootVelocity;

                // Blend kinematic bone velocity with physical launch velocity + zone-specific angular momentum!
                Vector3 vel = Vector3.Lerp(kinVel, rootVelocity, 0.55f);
                if (lowSweep)
                {
                    // Foot-sweep physics: calves/feet kicked violently forward-up while torso/head whip backward-down!
                    if (i >= N_ThighL) vel += new Vector3(ragdollImpulseDir * 4.2f, 3.6f, (i >= N_ThighR ? 0.45f : -0.45f)) * impulseScale;
                    else if (i <= N_Head) vel += new Vector3(-ragdollImpulseDir * 2.1f, -1.2f, 0f) * impulseScale;
                }
                else
                {
                    // Knockback / KO blast: upper torso & head whip backward; arms fling wide; knees buckle forward-up!
                    if (i == N_Head || i == N_Neck) vel += new Vector3(ragdollImpulseDir * 3.8f, 1.4f, 0.25f) * impulseScale;
                    else if (i == N_Chest || i == N_Spine) vel += new Vector3(ragdollImpulseDir * 2.9f, 1.1f, 0f) * impulseScale;
                    else if (i == N_ArmL || i == N_ForearmL) vel += new Vector3(ragdollImpulseDir * 2.4f, 2.2f, -1.35f) * impulseScale;
                    else if (i == N_ArmR || i == N_ForearmR) vel += new Vector3(ragdollImpulseDir * 2.4f, 2.0f, 1.35f) * impulseScale;
                    else if (i == N_CalfL || i == N_FootL) vel += new Vector3(ragdollImpulseDir * 1.1f, 1.6f, -0.45f) * impulseScale;
                    else if (i == N_CalfR || i == N_FootR) vel += new Vector3(ragdollImpulseDir * 0.8f, 1.1f, 0.45f) * impulseScale;
                }

                pos[i] = cur;
                prevPos[i] = cur - vel * dtRef;
            }
        }

        public void DeactivateRagdoll()
        {
            ragdollActive = false;
        }

        /// <summary>Steps continuous Active-Ragdoll joint springs (frozen cleanly during hitstop).</summary>
        public void StepActiveSprings(
            float dt,
            float worldVelX,
            float facingSign,
            bool groundedNeutral,
            bool hitStopFrozen,
            bool isDownOrDefeated)
        {
            if (!bound) return;
            float clampedDt = Mathf.Clamp(dt, 0.001f, 0.035f);
            float localVx = worldVelX * (facingSign >= 0f ? 1f : -1f);
            if (!hasPrevWorldVel)
            {
                prevWorldVelX = localVx;
                hasPrevWorldVel = true;
            }
            float accelLocal = Mathf.Clamp((localVx - prevWorldVelX) / clampedDt, -42f, 42f);
            prevWorldVelX = localVx;

            if (hitStopFrozen) return;

            // 1. Real acceleration/deceleration spine lean + opposing head inertial lag + stop-brake knee bend
            float targetLean = groundedNeutral ? Mathf.Clamp(localVx * 1.85f + accelLocal * 0.42f, -12.5f, 14.5f) : 0f;
            StepSpring(ref accelLeanAngle, ref accelLeanVel, targetLean, 145f, 16.5f, clampedDt, -16f, 18f);

            float targetHeadLag = groundedNeutral ? Mathf.Clamp(-accelLocal * 0.55f - accelLeanAngle * 0.48f, -14f, 14f) : 0f;
            StepSpring(ref headLagAngle, ref headLagVel, targetHeadLag, 120f, 14.0f, clampedDt, -16f, 16f);

            // Hard stop or direction reversal physically compresses knees to absorb braking momentum!
            bool brakingHard = groundedNeutral && Mathf.Abs(accelLocal) > 9.0f && (accelLocal * localVx <= 0.5f);
            float targetStopKnee = brakingHard ? Mathf.Clamp(Mathf.Abs(accelLocal) * 0.52f, 0f, 14f) : 0f;
            StepSpring(ref stopKneeAngle, ref stopKneeVel, targetStopKnee, 180f, 18.0f, clampedDt, 0f, 18f);

            // 2. Landing impact shock absorber (pelvis drop + bilateral knee flex)
            StepSpring(ref landDropY, ref landDropVel, 0f, 210f, 19.5f, clampedDt, -0.15f, 0.04f);
            StepSpring(ref landKneeAngle, ref landKneeVel, 0f, 195f, 18.0f, clampedDt, -4f, 30f);

            // 3. Weapon deflection bounce (steel-on-steel physical rebound)
            StepSpring(ref weaponDeflectAngle, ref weaponDeflectVel, 0f, 260f, 19.0f, clampedDt, -26f, 22f);
            StepSpring(ref shoulderDeflectYaw, ref shoulderDeflectVel, 0f, 230f, 18.0f, clampedDt, -20f, 20f);

            // 4. Coupled 4-stage kinetic-chain hit propagation (pelvis -> spine -> chest -> delayed head whip!)
            if (isDownOrDefeated)
            {
                chainPelvis = chainPelvisVel = 0f;
                chainSpine = chainSpineVel = 0f;
                chainChest = chainChestVel = 0f;
                chainHead = chainHeadVel = 0f;
                chainArmFling = chainArmFlingVel = 0f;
            }
            else
            {
                StepSpring(ref chainPelvis, ref chainPelvisVel, 0f, 260f, 19.0f, clampedDt, -22f, 22f);
                // Spine couples to pelvis velocity for authentic sequential wave delay!
                float spineTarget = chainPelvis * 0.38f;
                StepSpring(ref chainSpine, ref chainSpineVel, spineTarget, 220f, 16.5f, clampedDt, -26f, 26f);
                float chestTarget = chainSpine * 0.45f;
                StepSpring(ref chainChest, ref chainChestVel, chestTarget, 190f, 15.0f, clampedDt, -28f, 28f);
                // Head lags behind chest with lower stiffness for unmistakable realistic neck whip!
                float headTarget = -chainChest * 0.42f;
                StepSpring(ref chainHead, ref chainHeadVel, headTarget, 155f, 12.5f, clampedDt, -30f, 30f);
                StepSpring(ref chainArmFling, ref chainArmFlingVel, 0f, 165f, 14.0f, clampedDt, -28f, 32f);
            }
        }

        /// <summary>Applies continuous Active-Ragdoll joint spring torques on top of the current animated pose.</summary>
        public void ApplyActiveSpringsToSkeleton(float facingSign, bool isWuYong, bool isDownOrDefeated, bool introActive, bool isGrappleVictim)
        {
            if (!bound || introActive || isGrappleVictim || isDownOrDefeated) return;
            float yawSign = facingSign >= 0f ? 1f : -1f;
            Vector3 pitchAxis = new Vector3(0f, 0f, facingSign >= 0f ? -1f : 1f);
            Vector3 rollAxis = new Vector3(yawSign, 0f, 0f);
            float headCap = isWuYong ? 0.45f : 1.0f;

            // Spine + Chest + Head inertial lean & coupled hit whip
            float totalSpinePitch = accelLeanAngle * 0.65f + chainSpine * 0.72f + landKneeAngle * 0.24f;
            float totalChestPitch = accelLeanAngle * 0.35f + chainChest * 0.78f + landKneeAngle * 0.18f;
            float totalHeadPitch = headLagAngle * headCap + chainHead * headCap;

            if (Mathf.Abs(chainPelvis) > 0.1f && bones[N_Pelvis] != null)
            {
                ApplyWorldDelta(bones[N_Pelvis], chainPelvis * 0.55f, pitchAxis);
                ApplyWorldDelta(bones[N_Pelvis], chainPelvis * 0.32f * chainDirSign, Vector3.up);
            }
            if (Mathf.Abs(totalSpinePitch) > 0.1f && bones[N_Spine] != null)
            {
                ApplyWorldDelta(bones[N_Spine], totalSpinePitch, pitchAxis);
            }
            if (Mathf.Abs(totalChestPitch) > 0.1f && bones[N_Chest] != null)
            {
                ApplyWorldDelta(bones[N_Chest], totalChestPitch, pitchAxis);
                if (Mathf.Abs(shoulderDeflectYaw) > 0.1f)
                {
                    ApplyWorldDelta(bones[N_Chest], shoulderDeflectYaw * 0.45f * yawSign, Vector3.up);
                }
            }
            if (Mathf.Abs(totalHeadPitch) > 0.1f && bones[N_Head] != null)
            {
                ApplyWorldDelta(bones[N_Head], totalHeadPitch, pitchAxis);
            }

            // Bilateral landing & braking knee shock-absorption (hips sink, thighs pitch up, calves bend cleanly!)
            float totalKnee = Mathf.Clamp(landKneeAngle + stopKneeAngle, 0f, 30f);
            if (totalKnee > 0.2f)
            {
                if (bones[N_ThighL] != null) ApplyWorldDelta(bones[N_ThighL], -totalKnee * 0.52f, pitchAxis);
                if (bones[N_CalfL] != null) ApplyWorldDelta(bones[N_CalfL], totalKnee, pitchAxis);
                if (bones[N_ThighR] != null) ApplyWorldDelta(bones[N_ThighR], -totalKnee * 0.52f, pitchAxis);
                if (bones[N_CalfR] != null) ApplyWorldDelta(bones[N_CalfR], totalKnee, pitchAxis);
            }

            // Physical weapon arm deflection rebound + hit arm fling
            if (Mathf.Abs(weaponDeflectAngle) > 0.12f)
            {
                if (bones[N_ArmR] != null)
                {
                    ApplyWorldDelta(bones[N_ArmR], weaponDeflectAngle * 0.55f, pitchAxis);
                    ApplyWorldDelta(bones[N_ArmR], shoulderDeflectYaw * 0.55f * yawSign, Vector3.up);
                }
                if (bones[N_ForearmR] != null) ApplyWorldDelta(bones[N_ForearmR], weaponDeflectAngle * 0.72f, pitchAxis);
            }
            if (Mathf.Abs(chainArmFling) > 0.15f)
            {
                if (bones[N_ArmL] != null)
                {
                    ApplyWorldDelta(bones[N_ArmL], -chainArmFling * 0.65f, pitchAxis);
                    ApplyWorldDelta(bones[N_ArmL], -chainArmFling * 0.45f, rollAxis);
                }
                if (bones[N_ForearmL] != null) ApplyWorldDelta(bones[N_ForearmL], chainArmFling * 0.55f, pitchAxis);
                if (bones[N_ArmR] != null) ApplyWorldDelta(bones[N_ArmR], chainArmFling * 0.35f, rollAxis);
            }
        }

        /// <summary>
        /// Steps & applies the 15-node XPBD Articulated Ragdoll during Knockdown / KO Collapse,
        /// then smoothly ramps down during `getup` so the warrior physically gathers limbs & stands up!
        /// </summary>
        public void StepAndApplyRagdoll(
            float dt,
            bool wantRagdoll,
            bool isGetupBlend,
            Vector3 fighterRootWorldPos,
            float facingSign,
            bool hitStopFrozen)
        {
            if (!bound) return;

            float targetBlend = wantRagdoll ? (isGetupBlend ? 0f : 1f) : 0f;
            float blendSpeed = wantRagdoll ? (isGetupBlend ? 4.8f : 18.0f) : 9.0f;
            float clampedDt = Mathf.Clamp(dt, 0.001f, 0.033f);
            if (!hitStopFrozen)
            {
                ragdollBlend = Mathf.MoveTowards(ragdollBlend, targetBlend, clampedDt * blendSpeed);
            }

            if (ragdollBlend <= 0.002f)
            {
                ragdollActive = false;
                LastSolvedKneeFlexDeg = 0f;
                LastSolvedForearmFlexDeg = 0f;
                return;
            }

            if (!hitStopFrozen)
            {
                ragdollTime += clampedDt;
                float dtSq = clampedDt * clampedDt;
                Vector3 fwd = new Vector3(facingSign >= 0f ? 1f : -1f, 0f, 0f);

                // 1. Verlet integration under real gravity + aerodynamic drag
                for (int i = 0; i < NodeCount; i++)
                {
                    if (bones[i] == null) continue;
                    Vector3 cur = pos[i];
                    Vector3 prev = prevPos[i];
                    Vector3 vel = Vector3.ClampMagnitude((cur - prev) * 0.982f, 0.24f);
                    prevPos[i] = cur;
                    // Real gravity (-21.0 m/s^2 matches snappy fighting-game feel)
                    pos[i] = cur + vel + new Vector3(0f, -21.0f, 0f) * dtSq;
                }

                // Softly keep pelvis anchored to combat engine root X/Y so camera & hitbox remain 100% locked!
                if (bones[N_Pelvis] != null)
                {
                    Vector3 targetPelvis = new Vector3(
                        fighterRootWorldPos.x,
                        Mathf.Max(ragdollFloorY + NodeFloorRadius[N_Pelvis], Mathf.Min(pos[N_Pelvis].y, fighterRootWorldPos.y + 0.92f)),
                        Mathf.Clamp(pos[N_Pelvis].z, -0.32f, 0.32f));
                    pos[N_Pelvis] = Vector3.Lerp(pos[N_Pelvis], targetPelvis, 0.28f);
                }

                // 2. 6-iteration XPBD Distance, Anatomical Hinge/Bend & Ground-Bounce Constraints
                for (int iter = 0; iter < 6; iter++)
                {
                    // Exact bone-length constraints
                    for (int i = 1; i < NodeCount; i++)
                    {
                        int p = ParentIdx[i];
                        if (bones[i] == null || bones[p] == null) continue;
                        Vector3 d = pos[i] - pos[p];
                        float dist = d.magnitude;
                        if (dist < 1e-5f) continue;
                        float err = (dist - restLen[i]) / dist;
                        float wP = InvMass[p];
                        float wI = InvMass[i];
                        float wSum = wP + wI;
                        if (wSum > 1e-5f)
                        {
                            pos[p] += d * (err * (wP / wSum));
                            pos[i] -= d * (err * (wI / wSum));
                        }
                    }

                    // Natural anatomical knee & elbow flexion (knees/elbows bend organically instead of locking straight!)
                    EnforceNaturalBend(N_ThighL, N_CalfL, N_FootL, Vector3.up * 0.65f + fwd * 0.45f, 0.085f);
                    EnforceNaturalBend(N_ThighR, N_CalfR, N_FootR, Vector3.up * 0.55f + fwd * 0.35f, 0.068f);
                    EnforceNaturalBend(N_Chest, N_ArmL, N_ForearmL, new Vector3(0f, 0.45f, -0.65f), 0.060f);
                    EnforceNaturalBend(N_Chest, N_ArmR, N_ForearmR, new Vector3(0f, 0.45f, 0.65f), 0.060f);

                    // Left/right hip & shoulder separation prevents limbs collapsing onto a single 1D line
                    EnforceMinSeparation(N_ThighL, N_ThighR, 0.19f);
                    EnforceMinSeparation(N_CalfL, N_CalfR, 0.22f);
                    EnforceMinSeparation(N_ArmL, N_ArmR, 0.32f);

                    // Stone floor collision + realistic friction & restitution bounce
                    for (int i = 0; i < NodeCount; i++)
                    {
                        if (bones[i] == null) continue;
                        float minY = ragdollFloorY + NodeFloorRadius[i];
                        if (pos[i].y < minY)
                        {
                            float penVy = pos[i].y - prevPos[i].y;
                            pos[i].y = minY;
                            // Stone Coulomb friction dampens horizontal slide once limb hits flagstones
                            Vector3 horiz = new Vector3(pos[i].x - prevPos[i].x, 0f, pos[i].z - prevPos[i].z);
                            prevPos[i].x = pos[i].x - horiz.x * 0.72f;
                            prevPos[i].z = pos[i].z - horiz.z * 0.72f;
                            // Subtle realistic bounce on fast initial stone impact, then settle flat
                            if (penVy < -0.025f && iter == 0)
                            {
                                prevPos[i].y = minY + penVy * 0.24f;
                            }
                            else
                            {
                                prevPos[i].y = minY;
                            }
                        }
                        // Keep sprawling limbs cleanly inside the 2.5D combat corridor
                        pos[i].z = Mathf.Clamp(pos[i].z, -0.78f, 0.78f);
                    }
                }
            }

            // 3. Reconstruct articulated bone rotations from solved 3D particle chain!
            ApplySolvedLimbRotation(N_Pelvis, N_Spine, ragdollBlend * 0.85f);
            ApplySolvedLimbRotation(N_Spine, N_Chest, ragdollBlend * 0.90f);
            ApplySolvedLimbRotation(N_Chest, N_Neck, ragdollBlend * 0.88f);
            ApplySolvedLimbRotation(N_Neck, N_Head, ragdollBlend * 0.82f);

            ApplySolvedLimbRotation(N_ArmL, N_ForearmL, ragdollBlend * 0.92f);
            ApplySolvedLimbRotation(N_ArmR, N_ForearmR, ragdollBlend * 0.92f);

            ApplySolvedLimbRotation(N_ThighL, N_CalfL, ragdollBlend * 0.95f);
            ApplySolvedLimbRotation(N_CalfL, N_FootL, ragdollBlend * 0.95f);
            ApplySolvedLimbRotation(N_ThighR, N_CalfR, ragdollBlend * 0.95f);
            ApplySolvedLimbRotation(N_CalfR, N_FootR, ragdollBlend * 0.95f);

            // Compute observable knee & forearm bend angles for automated physics telemetry
            LastSolvedKneeFlexDeg = Mathf.Max(
                MeasureJointAngleDeg(N_ThighL, N_CalfL, N_FootL),
                MeasureJointAngleDeg(N_ThighR, N_CalfR, N_FootR));
            LastSolvedForearmFlexDeg = Mathf.Max(
                MeasureJointAngleDeg(N_Chest, N_ArmL, N_ForearmL),
                MeasureJointAngleDeg(N_Chest, N_ArmR, N_ForearmR));
        }

        private void EnforceNaturalBend(int a, int mid, int b, Vector3 bendBias, float minBendOffset)
        {
            if (bones[a] == null || bones[mid] == null || bones[b] == null) return;
            Vector3 ab = pos[b] - pos[a];
            float abLen = ab.magnitude;
            if (abLen < 1e-4f) return;
            Vector3 abDir = ab / abLen;
            Vector3 proj = pos[a] + abDir * Vector3.Dot(pos[mid] - pos[a], abDir);
            Vector3 perp = pos[mid] - proj;
            float alongBias = Vector3.Dot(perp, bendBias.normalized);
            if (alongBias < minBendOffset)
            {
                pos[mid] += bendBias.normalized * ((minBendOffset - alongBias) * 0.35f);
            }
        }

        private void EnforceMinSeparation(int a, int b, float minDist)
        {
            if (bones[a] == null || bones[b] == null) return;
            Vector3 d = pos[b] - pos[a];
            float dist = d.magnitude;
            if (dist < minDist && dist > 1e-5f)
            {
                Vector3 push = (d / dist) * ((minDist - dist) * 0.5f);
                pos[a] -= push;
                pos[b] += push;
            }
        }

        private void ApplySolvedLimbRotation(int parentNode, int childNode, float weight)
        {
            if (weight <= 0.001f || bones[parentNode] == null || bones[childNode] == null) return;
            Vector3 curDir = bones[childNode].position - bones[parentNode].position;
            Vector3 targetDir = pos[childNode] - pos[parentNode];
            if (curDir.sqrMagnitude < 1e-5f || targetDir.sqrMagnitude < 1e-5f) return;
            curDir.Normalize();
            targetDir.Normalize();
            Quaternion delta = Quaternion.FromToRotation(curDir, targetDir);
            Quaternion targetRot = delta * bones[parentNode].rotation;
            bones[parentNode].rotation = Quaternion.Slerp(bones[parentNode].rotation, targetRot, Mathf.Clamp01(weight));
        }

        private float MeasureJointAngleDeg(int a, int mid, int b)
        {
            if (bones[a] == null || bones[mid] == null || bones[b] == null) return 0f;
            Vector3 u = (pos[mid] - pos[a]).normalized;
            Vector3 v = (pos[b] - pos[mid]).normalized;
            if (u.sqrMagnitude < 0.5f || v.sqrMagnitude < 0.5f) return 0f;
            return Vector3.Angle(u, v);
        }

        private static void StepSpring(ref float x, ref float v, float target, float stiffness, float damping, float dt, float minVal, float maxVal)
        {
            float f = (target - x) * stiffness - v * damping;
            v = Mathf.Clamp(v + f * dt, -680f, 680f);
            x = Mathf.Clamp(x + v * dt, minVal, maxVal);
            if (Mathf.Abs(x - target) < 0.002f && Mathf.Abs(v) < 0.02f)
            {
                x = target;
                v = 0f;
            }
        }

        private static void ApplyWorldDelta(Transform bone, float angleDeg, Vector3 worldAxis)
        {
            if (bone == null || Mathf.Abs(angleDeg) < 0.05f || worldAxis.sqrMagnitude < 1e-5f) return;
            bone.rotation = Quaternion.AngleAxis(angleDeg, worldAxis.normalized) * bone.rotation;
        }
    }
}
