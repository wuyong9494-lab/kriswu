using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// True 60Hz 3D World-Space Verlet Secondary Chain Physics (`[DefaultExecutionOrder(120)]`).
    ///
    /// Replaces old 1D scalar root-velocity sine wobbling with real per-bone 3D particle Verlet
    /// simulation: every belt strap, waist sash, rope, ribbon, tassel, and hair bone tracks its own
    /// live world-space tip position & velocity, so in-place sword swings, torso spins, kicks, jumps,
    /// ambient Tsushima wind gusts, and radial combat shockwave blasts whip cloth organically in 3D
    /// while colliding cleanly against the torso/pelvis capsule and stone arena floor!
    /// </summary>
    [DefaultExecutionOrder(120)]
    public sealed class SF4SpringBone : MonoBehaviour
    {
        public sealed class ClothJoint
        {
            public Transform bone;
            public Vector3 localTipDir;       // Unit direction toward child (or inferred hang axis) in bone local space
            public float boneLen;
            public Quaternion baseRot;
            public Quaternion lastFinalRot;
            public Vector3 tipPos;            // Live 3D world-space Verlet tip position
            public Vector3 prevTipPos;        // Previous 3D world-space Verlet tip position
            public bool hasApplied;
            public bool hasVerletInit;
            public float phaseOffset;
            public float stiffness;           // Restoring pull toward animated target tip
            public float damping;
            public float maxSwingDeg;
        }

        private List<ClothJoint> joints = new();
        private Transform pelvisCollider;
        private float clothClock;
        private bool initialized;
        private Vector3 pendingShockwaveOrigin;
        private float pendingShockwaveStrength;

        /// <summary>Driven by SF4FighterController (0 during hitstop/time-freeze, 0.22..1.0 during slow-mo/combat).</summary>
        public float ExternalTimeScale { get; set; } = 1f;
        public int ActiveJointCount => joints != null ? joints.Count : 0;
        public float LastMaxDeflectionDeg { get; private set; }

        public void SetPelvisCollider(Transform pelvis)
        {
            pelvisCollider = pelvis;
        }

        public void ApplyWindImpulse(Vector3 worldOrigin, float strength)
        {
            if (strength <= pendingShockwaveStrength) return;
            pendingShockwaveOrigin = worldOrigin;
            pendingShockwaveStrength = Mathf.Clamp(strength, 0f, 20f);
        }

        public static bool IsClothJointName(string lowerName)
        {
            if (string.IsNullOrEmpty(lowerName)) return false;
            if (lowerName.Contains("detail")) return false;
            return lowerName.Contains("cape") || lowerName.Contains("cloak") || lowerName.Contains("coat")
                || lowerName.Contains("tie") || lowerName.Contains("belt") || lowerName.Contains("rope")
                || lowerName.Contains("ribbon") || lowerName.Contains("hair")
                || lowerName.Contains("skirt") || lowerName.Contains("tassel") || lowerName.Contains("sash")
                || lowerName.Contains("cloth") || lowerName.Contains("scarf") || lowerName.Contains("tail")
                || lowerName.Contains("ponytail") || lowerName.Contains("plume") || lowerName.Contains("flap")
                || lowerName.Contains("drape") || lowerName.Contains("strap");
        }

        public static List<ClothJoint> BuildJointList(Transform modelRoot)
        {
            var list = new List<ClothJoint>();
            if (modelRoot == null) return list;

            int idx = 0;
            // Hierarchy-order traversal guarantees parents update before children in Verlet chains!
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (!IsClothJointName(n)) continue;
                if (n.Contains("mesh") || n.Contains("collider") || n.Contains("zero_joint")) continue;

                // Determine bone's natural local tip vector from its first child or world-down fallback
                Vector3 localDir = Vector3.down;
                float len = 0.14f;
                if (t.childCount > 0)
                {
                    Transform ch = t.GetChild(0);
                    Vector3 d = ch.localPosition;
                    if (d.sqrMagnitude > 1e-4f)
                    {
                        len = Mathf.Clamp(d.magnitude, 0.06f, 0.36f);
                        localDir = d.normalized;
                    }
                }
                else
                {
                    Vector3 downLocal = t.InverseTransformDirection(Vector3.down);
                    if (downLocal.sqrMagnitude > 1e-4f) localDir = downLocal.normalized;
                }

                bool isDistal = n.Contains("tip") || n.Contains("2") || n.Contains("3") || n.Contains("4") || n.Contains("5") || n.Contains("6");
                bool isHair = n.Contains("hair");
                list.Add(new ClothJoint
                {
                    bone = t,
                    localTipDir = localDir,
                    boneLen = len,
                    baseRot = t.localRotation,
                    lastFinalRot = t.localRotation,
                    hasApplied = false,
                    hasVerletInit = false,
                    phaseOffset = idx * 0.73f,
                    stiffness = isHair ? 48f : (isDistal ? 18f : 32f),
                    damping = isHair ? 0.86f : (isDistal ? 0.93f : 0.90f),
                    maxSwingDeg = isHair ? 20f : (isDistal ? 46f : 32f)
                });
                idx++;
            }
            return list;
        }

        public void BindFromModel(Transform modelRoot)
        {
            UseCachedJoints(BuildJointList(modelRoot));
        }

        public void UseCachedJoints(List<ClothJoint> cached)
        {
            joints = cached ?? new List<ClothJoint>();
            ResetState();
            initialized = true;
        }

        public void ResetState()
        {
            pendingShockwaveStrength = 0f;
            LastMaxDeflectionDeg = 0f;
            if (joints == null) return;
            for (int i = 0; i < joints.Count; i++)
            {
                var j = joints[i];
                if (j == null) continue;
                j.hasApplied = false;
                j.hasVerletInit = false;
                if (j.bone != null)
                {
                    j.baseRot = j.bone.localRotation;
                    j.lastFinalRot = j.bone.localRotation;
                    Vector3 tip = j.bone.position + j.bone.TransformDirection(j.localTipDir) * j.boneLen;
                    j.tipPos = tip;
                    j.prevTipPos = tip;
                }
            }
        }

        private void LateUpdate()
        {
            float scale = Mathf.Clamp(ExternalTimeScale, 0f, 1.5f);
            float rawDt = Mathf.Min(0.033f, Time.unscaledDeltaTime) * scale;
            StepImmediate(rawDt);
        }

        public void StepImmediate(float rawDt)
        {
            if (SF4CombatEngine.IsGloballyPaused || !initialized || joints == null || joints.Count == 0) return;

            if (rawDt <= 0.0001f)
            {
                // Preserve frozen 3D Verlet cloth pose cleanly across hitstop freeze frames!
                for (int i = 0; i < joints.Count; i++)
                {
                    var j = joints[i];
                    if (j != null && j.hasApplied && j.bone != null)
                    {
                        j.bone.localRotation = j.lastFinalRot;
                    }
                }
                return;
            }

            clothClock = (clothClock + rawDt) % 628.3185f;
            float dtSq = rawDt * rawDt;
            Vector3 bodyCenter = pelvisCollider != null ? pelvisCollider.position : (transform.position + Vector3.up * 0.90f);

            float maxDeg = 0f;

            for (int i = 0; i < joints.Count; i++)
            {
                var j = joints[i];
                if (j == null || j.bone == null || !j.bone.gameObject.activeInHierarchy) continue;

                // Capture fresh animated localRotation if Unity Animation wrote this frame; otherwise keep resting baseRot
                if (!j.hasApplied || Mathf.Abs(Quaternion.Dot(j.bone.localRotation, j.lastFinalRot)) < 0.99998f)
                {
                    j.baseRot = j.bone.localRotation;
                }
                else
                {
                    j.bone.localRotation = j.baseRot;
                }

                Vector3 rootPos = j.bone.position;
                Vector3 animWorldDir = j.bone.TransformDirection(j.localTipDir).normalized;
                Vector3 targetTip = rootPos + animWorldDir * j.boneLen;

                // Teleport guard (round reset / Wu Yong Ultimate teleport / Beast form swap)
                if (!j.hasVerletInit || (targetTip - j.tipPos).sqrMagnitude > 0.64f)
                {
                    j.tipPos = targetTip;
                    j.prevTipPos = targetTip;
                    j.hasVerletInit = true;
                    j.lastFinalRot = j.baseRot;
                    j.hasApplied = true;
                    continue;
                }

                // True 3D World-Space Verlet Integration (automatically captures parent bone swing/spin inertia!)
                Vector3 vel = Vector3.ClampMagnitude((j.tipPos - j.prevTipPos) * j.damping, 0.14f);
                j.prevTipPos = j.tipPos;

                float breezeX = Mathf.Sin(clothClock * 3.1f + j.phaseOffset) * 2.4f
                    + Mathf.Sin(clothClock * 6.4f + j.phaseOffset * 1.6f) * 1.1f;
                float breezeZ = Mathf.Cos(clothClock * 2.5f + j.phaseOffset * 1.3f) * 1.2f;

                Vector3 accel = new Vector3(breezeX, -11.5f, breezeZ) + (targetTip - j.tipPos) * j.stiffness;
                if (pendingShockwaveStrength > 0.05f)
                {
                    Vector3 fromOrg = j.tipPos - pendingShockwaveOrigin;
                    float d2 = fromOrg.sqrMagnitude + 0.25f;
                    if (d2 < 16f)
                    {
                        accel += fromOrg.normalized * (pendingShockwaveStrength * 16f / d2);
                    }
                }

                Vector3 nextTip = j.tipPos + vel + accel * dtSq;

                // Body-core sphere collision keeps waist ties & sashes draping OUTSIDE armor!
                Vector3 fromBody = nextTip - bodyCenter;
                float bodyRad = 0.19f;
                if (fromBody.sqrMagnitude < bodyRad * bodyRad && fromBody.sqrMagnitude > 1e-6f)
                {
                    nextTip = bodyCenter + fromBody.normalized * bodyRad;
                }

                // Stone arena floor collision
                if (nextTip.y < 0.03f) nextTip.y = 0.03f;

                // Exact bone-length constraint + anatomical angular cone limit around animated target
                Vector3 solvedDir = nextTip - rootPos;
                if (solvedDir.sqrMagnitude < 1e-6f) solvedDir = animWorldDir;
                else solvedDir.Normalize();

                float angleDeg = Vector3.Angle(animWorldDir, solvedDir);
                if (angleDeg > j.maxSwingDeg)
                {
                    solvedDir = Vector3.Slerp(animWorldDir, solvedDir, j.maxSwingDeg / angleDeg).normalized;
                    angleDeg = j.maxSwingDeg;
                }
                j.tipPos = rootPos + solvedDir * j.boneLen;

                // Apply exact world-space rotation swing to bone
                if (angleDeg > 0.05f)
                {
                    Quaternion swing = Quaternion.FromToRotation(animWorldDir, solvedDir);
                    j.bone.rotation = swing * j.bone.rotation;
                    if (angleDeg > maxDeg) maxDeg = angleDeg;
                }

                j.lastFinalRot = j.bone.localRotation;
                j.hasApplied = true;
            }

            pendingShockwaveStrength = 0f;
            LastMaxDeflectionDeg = maxDeg;
        }
    }
}
