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
    ///    - One contact impulse drives a limited hip, thorax, neck and shoulder response.
    ///      Guard and weapon events share this response and preserve the authored grip.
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
            0.12f, // thighL
            0.135f,// calfL
            0.155f,// footL
            0.12f, // thighR
            0.135f,// calfR
            0.155f // footR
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
        private float prevLocalVelX, prevWorldVelX;
        private bool hasPrevWorldVel;
        private float accelLeanAngle, accelLeanVel;       // Spine pitch from real acceleration/deceleration
        private float headLagAngle, headLagVel;           // Delayed head inertia opposing spine accel
        private float stopKneeAngle, stopKneeVel;         // Knee bend on sudden deceleration/direction reverse
        private float landDropY, landDropVel;             // Vertical pelvis shock absorber on landing
        private float landKneeAngle, landKneeVel;         // Bilateral knee compression on landing
        private Transform clavicleL, clavicleR;

        // Angular offsets are expressed in world degrees. A mid-reaction turn
        // must not reverse an impulse that has already entered the body.
        private struct Joint
        {
            public float Angle;
            private float velocity;
            public bool Moving => Angle != 0f || velocity != 0f;

            public void Kick(float degreesPerSecond)
            {
                velocity = Mathf.Clamp(velocity + degreesPerSecond, -510f, 510f);
            }

            public void Step(float dt, float frequency, float damping, float limit, float target = 0f)
            {
                velocity += ((target - Angle) * frequency * frequency - 2f * damping * frequency * velocity) * dt;
                Angle = Mathf.Clamp(Angle + velocity * dt, -limit, limit);
                if (Mathf.Abs(Angle) >= limit && Angle * velocity > 0f) velocity = 0f;
                if (Mathf.Abs(Angle) < 0.012f && Mathf.Abs(velocity) < 0.24f) Angle = velocity = 0f;
            }
        }

        private Joint hipPitch, lumbarPitch, chestPitch, chestYaw, neckPitch, shoulderPitch;
        private Vector3 contactPoint;
        private float contactWeight, impulse, impulseDir;
        private int zone;
        private bool hasContact;
        public bool HasContactRecoil => impulse > 0f || hipPitch.Moving || lumbarPitch.Moving ||
            chestPitch.Moving || chestYaw.Moving || neckPitch.Moving || shoulderPitch.Moving;
        public float LandingPelvisDropY => landDropY;
        public float ActiveHeadWhipDeg => Mathf.Abs(neckPitch.Angle) + Mathf.Abs(headLagAngle);
        public float ActiveWeaponDeflectDeg => Mathf.Abs(shoulderPitch.Angle);

        public void Bind(
            Transform pelvis, Transform spine, Transform chest, Transform neck, Transform head,
            Transform armL, Transform forearmL, Transform armR, Transform forearmR,
            Transform thighL, Transform calfL, Transform footL,
            Transform thighR, Transform calfR, Transform footR,
            Transform leftClavicle = null, Transform rightClavicle = null)
        {
            clavicleL = leftClavicle;
            clavicleR = rightClavicle;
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
            prevLocalVelX = prevWorldVelX = 0f;
            accelLeanAngle = accelLeanVel = 0f;
            headLagAngle = headLagVel = 0f;
            stopKneeAngle = stopKneeVel = 0f;
            landDropY = landDropVel = 0f;
            landKneeAngle = landKneeVel = 0f;
            ClearContact();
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

        /// <summary>Injects vertical landing shock into pelvis, knees and torso.</summary>
        public void InjectLandingImpact(float impactVy)
        {
            float mag = Mathf.Clamp(Mathf.Abs(impactVy) / 11.5f, 0.20f, 1.35f);
            landDropVel = Mathf.Clamp(landDropVel - 1.55f * mag, -2.4f, 0.5f);
            landKneeVel = Mathf.Clamp(landKneeVel + 295f * mag, -120f, 440f);
            accelLeanVel = Mathf.Clamp(accelLeanVel + 125f * mag, -260f, 260f);
            headLagVel = Mathf.Clamp(headLagVel - 90f * mag, -260f, 260f);
        }

        private void ClearContact()
        {
            hipPitch = lumbarPitch = chestPitch = chestYaw = neckPitch = shoulderPitch = default;
            impulse = 0f;
            hasContact = false;
        }

        // The engine can deliver the contact either side of the hit/guard event.
        // Cache for this visual tick only. Unassociated points expire at Step.
        public void SetImpactContact(Vector3 worldPt, float intensity)
        {
            if (!(worldPt.sqrMagnitude < float.MaxValue) || !(intensity > 0f)) return;
            contactPoint = worldPt;
            contactWeight = Mathf.Clamp01(intensity);
            hasContact = true;
        }

        public void InjectWeaponDeflection(float strength01, float dirSign = 1f)
        {
            InjectPhysicalHitImpulse(3, strength01, dirSign);
        }

        // The block flash and blade deflection describe the SAME collision.
        // On a guard break, a confirmed hit supersedes the block.
        public void InjectPhysicalHitImpulse(int zone, float strength01, float dirSign)
        {
            if (!bound || !(strength01 > 0f)) return;
            if (impulse > 0f && ((this.zone != 3 && zone == 3) ||
                ((this.zone == 3) == (zone == 3) && strength01 <= impulse))) return;
            this.zone = zone;
            impulse = Mathf.Min(strength01, 1.65f);
            impulseDir = dirSign >= 0f ? 1f : -1f;
        }

        private void ResolveContact(float deltaV)
        {
            Vector3 hip = bones[N_Pelvis].position;
            Vector3 chest = (bones[N_Chest] != null ? bones[N_Chest] : bones[N_Spine]).position;
            float span = Mathf.Max(0.34f, bones[N_Head] != null ? bones[N_Head].position.y - hip.y : 0.68f);
            bool guard = zone == 3, armor = zone == 6;
            float height = hasContact ? Mathf.Clamp((contactPoint.y - hip.y) / span, -0.7f, 1.15f)
                : zone == 0 ? 1f : zone == 2 ? -0.45f : guard ? 0.72f : 0.42f;
            float lateral = hasContact ? Mathf.Clamp((contactPoint.z - chest.z) / (span * 0.32f), -1f, 1f) : 0f;
            // Horizontal impulse J at lever arm r gives pitch -r.y*J and yaw r.z*J.
            // The guard spreads most of the load through the shoulder girdle.
            float kick = impulse * impulseDir * (hasContact ? 0.80f + 0.32f * contactWeight : 1f);
            // At equal mass, the change in velocity along the incoming impulse
            // estimates momentum transferred. Ignore motion in the other direction.
            kick *= 1f + 0.18f * Mathf.Clamp01(deltaV * impulseDir / 5f);
            float body = kick * (guard ? 0.33f : armor ? 0.23f : 1f);
            float low = Mathf.Clamp01((0.36f - height) * 1.6f);
            float high = Mathf.Clamp01((height - 0.54f) * 2.3f);
            hipPitch.Kick(-body * (65f - 215f * low));
            lumbarPitch.Kick(-body * (100f + 65f * height - 205f * low));
            chestPitch.Kick(-body * (155f + 88f * height - 170f * low));
            chestYaw.Kick(body * 205f * lateral);
            neckPitch.Kick(-body * (255f + 105f * high - 185f * low));
            shoulderPitch.Kick(-kick * (guard ? 405f : armor ? 42f : 85f + high * 40f));
            impulse = 0f;
        }

        private void StepContact(float dt, bool frozen, bool down, float deltaV)
        {
            if (down || IsRagdollActive) { ClearContact(); return; }
            bool struck = impulse > 0f;
            if (struck) ResolveContact(deltaV);
            hasContact = false;
            if (!HasContactRecoil) return;
            // One contact sample on entry, then hold the same pose through hit-stop.
            if (frozen && !struck) return;
            if (frozen) dt = 1f / 120f;
            int count = Mathf.CeilToInt(dt * 120f);
            if (count <= 0) return;
            float h = dt / count;
            for (int i = 0; i < count; ++i)
            {
                hipPitch.Step(h, 16f, 0.73f, 3f);
                lumbarPitch.Step(h, 19f, 0.68f, 5f, hipPitch.Angle * 0.24f);
                chestPitch.Step(h, 21f, 0.64f, 7f, lumbarPitch.Angle * 0.30f);
                chestYaw.Step(h, 19f, 0.72f, 5f);
                neckPitch.Step(h, 17f, 0.59f, 8f, -chestPitch.Angle * 0.45f);
                shoulderPitch.Step(h, 25f, 0.63f, 7f);
            }
        }

        /// <summary>Activates the 15-node XPBD Articulated Ragdoll for Knockdown, Slam, or KO Collapse.</summary>
        public void ActivateRagdoll(Vector3 rootVelocity, float strikeDirSign, bool lowSweep, bool heavySlam, float floorY = 0f)
        {
            if (!bound) return;
            ClearContact();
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
                prevLocalVelX = localVx;
                prevWorldVelX = worldVelX;
                hasPrevWorldVel = true;
            }
            float accelLocal = Mathf.Clamp((localVx - prevLocalVelX) / clampedDt, -42f, 42f);
            StepContact(clampedDt, hitStopFrozen, isDownOrDefeated, worldVelX - prevWorldVelX);
            prevWorldVelX = worldVelX;
            prevLocalVelX = localVx;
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
        }

        // Rotate about the line through both hip sockets. The sockets stay
        // fixed and both thigh world orientations are restored, so the lower
        // chains and planted soles remain exactly where the clip put them.
        private float ApplyHipHinge(float angle)
        {
            Transform l = bones[N_ThighL], r = bones[N_ThighR], pelvis = bones[N_Pelvis];
            if (Mathf.Abs(angle) < 0.05f || l == null || r == null) return angle;
            Vector3 pivot = l.position;
            Vector3 axis = (r.position - pivot).normalized;
            float applied = angle * axis.z;
            if (Mathf.Abs(applied) < 0.05f) return angle;
            Quaternion a = l.rotation, b = r.rotation;
            pelvis.RotateAround(pivot, axis, applied);
            l.rotation = a;
            r.rotation = b;
            return angle - applied * axis.z;
        }

        /// <summary>Apply once to the sampled pose before terrain grounding.</summary>
        public void ApplyActiveSpringsToSkeleton(float facingSign, bool isWuYong, bool isDownOrDefeated, bool introActive, bool isGrappleVictim)
        {
            if (!bound || introActive || isGrappleVictim || isDownOrDefeated)
            {
                ClearContact();
                return;
            }
            Vector3 pitchAxis = facingSign >= 0f ? Vector3.back : Vector3.forward;
            float headCap = isWuYong ? 0.45f : 1f;
            float lower = lumbarPitch.Angle + ApplyHipHinge(hipPitch.Angle);
            // In a side-on stance the clavicle line can point along the strike.
            // Transfer the unresolvable pitch to the thorax instead of twisting a wrist.
            float shoulder = shoulderPitch.Angle;
            float projection = 0f;
            if (Mathf.Abs(shoulder) > 0.05f && clavicleL != null && clavicleR != null)
                projection = (clavicleR.position - clavicleL.position).normalized.z;
            float upper = chestPitch.Angle + 0.5f * shoulder * (1f - projection * projection);
            Transform spine = bones[N_Spine], chest = bones[N_Chest];
            if (chest == null) chest = spine;

            // Motion and landing remain in facing space. Contact stays in world space.
            lower += pitchAxis.z * (accelLeanAngle * 0.65f + landKneeAngle * 0.24f);
            upper += pitchAxis.z * (accelLeanAngle * 0.35f + landKneeAngle * 0.18f);
            if (spine != null && spine != chest)
                ApplyWorldDelta(spine, Mathf.Clamp(lower, -12f, 12f), Vector3.forward);
            else upper += lower;
            ApplyWorldDelta(chest, Mathf.Clamp(upper, -12f, 12f), Vector3.forward);
            ApplyWorldDelta(chest, chestYaw.Angle, Vector3.up);

            // Both clavicles turn about their common axis. Every point below
            // them receives the same rigid transform, even with a two-hand grip.
            // No upper arm, forearm, wrist, finger or blade rotation is edited.
            if (Mathf.Abs(shoulder * projection) > 0.05f)
            {
                Vector3 axis = (clavicleR.position - clavicleL.position).normalized;
                float tilt = shoulder * projection;
                ApplyWorldDelta(clavicleL, tilt, axis);
                ApplyWorldDelta(clavicleR, tilt, axis);
            }
            float head = Mathf.Clamp((pitchAxis.z * headLagAngle + neckPitch.Angle) * headCap, -12f * headCap, 12f * headCap);
            if (bones[N_Neck] != null && bones[N_Neck] != bones[N_Head])
            {
                ApplyWorldDelta(bones[N_Neck], head * 0.38f, Vector3.forward);
                head *= 0.62f;
            }
            ApplyWorldDelta(bones[N_Head], head, Vector3.forward);

            // Bilateral landing & braking knee shock-absorption (hips sink, thighs pitch up, calves bend cleanly!)
            float totalKnee = Mathf.Clamp(landKneeAngle + stopKneeAngle, 0f, 30f);
            if (totalKnee > 0.2f)
            {
                if (bones[N_ThighL] != null) ApplyWorldDelta(bones[N_ThighL], -totalKnee * 0.52f, pitchAxis);
                if (bones[N_CalfL] != null) ApplyWorldDelta(bones[N_CalfL], totalKnee, pitchAxis);
                if (bones[N_ThighR] != null) ApplyWorldDelta(bones[N_ThighR], -totalKnee * 0.52f, pitchAxis);
                if (bones[N_CalfR] != null) ApplyWorldDelta(bones[N_CalfR], totalKnee, pitchAxis);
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
