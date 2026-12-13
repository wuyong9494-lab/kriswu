using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Lightweight 60Hz secondary cloth/cape/belt/ribbon dynamics running in LateUpdate()
    /// after Unity's Animation component writes skeletal keyframes. Makes cloaks, waist sashes,
    /// and shoulder ribbons whip organically with fighter acceleration and subtle stage breeze.
    /// </summary>
    public sealed class SF4SpringBone : MonoBehaviour
    {
        public sealed class ClothJoint
        {
            public Transform bone;
            public Quaternion baseRot;
            public Quaternion lastFinalRot;
            public bool hasApplied;
            public float phaseOffset;
            public float swayStrength;
            public float lagAngle;
            public float lagVel;
        }

        private List<ClothJoint> joints = new();
        private Vector3 prevRootPos;
        private float clothClock;
        private bool initialized;

        /// <summary>Driven by SF4FighterController (0 during hitstop/time-freeze, 0.22..1.0 during slow-mo/combat).</summary>
        public float ExternalTimeScale { get; set; } = 1f;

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
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (!IsClothJointName(n)) continue;
                if (n.Contains("mesh") || n.Contains("collider") || n.Contains("zero_joint")) continue;

                float strength = n.Contains("tip") || n.Contains("3") || n.Contains("4") || n.Contains("5")
                    ? 1.25f : 0.80f;
                list.Add(new ClothJoint
                {
                    bone = t,
                    baseRot = t.localRotation,
                    lastFinalRot = t.localRotation,
                    hasApplied = false,
                    phaseOffset = idx * 0.73f,
                    swayStrength = strength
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
            prevRootPos = transform.position;
            if (joints == null) return;
            for (int i = 0; i < joints.Count; i++)
            {
                var j = joints[i];
                if (j == null) continue;
                j.lagAngle = 0f;
                j.lagVel = 0f;
                j.hasApplied = false;
                if (j.bone != null)
                {
                    j.baseRot = j.bone.localRotation;
                    j.lastFinalRot = j.bone.localRotation;
                }
            }
        }

        private void LateUpdate()
        {
            if (SF4CombatEngine.IsGloballyPaused || !initialized || joints == null || joints.Count == 0) return;

            float scale = Mathf.Clamp(ExternalTimeScale, 0f, 1.5f);
            if (scale <= 0.001f)
            {
                prevRootPos = transform.position;
                // Re-apply frozen spring pose after LegacyAnimation.Sample() so sashes/cloaks never snap flat during hit-stop!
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

            float rawDt = Mathf.Min(0.033f, Time.unscaledDeltaTime) * scale;
            if (rawDt <= 0.0001f) return;

            Vector3 deltaPos = transform.position - prevRootPos;
            prevRootPos = transform.position;
            // Suppress violent cloth snap on round reset, intro skip, or Wu Yong Phase-2 Ultimate teleport!
            if (deltaPos.sqrMagnitude > 1.0f)
            {
                deltaPos = Vector3.zero;
            }

            Vector3 vel = deltaPos / rawDt;
            float horizSpeed = Mathf.Clamp(Mathf.Abs(vel.x), 0f, 7.5f);
            float vertVel = Mathf.Clamp(vel.y, -7.5f, 7.5f);
            clothClock = (clothClock + rawDt) % 628.3185f;
            float time = clothClock;

            int subSteps = rawDt > 0.018f ? 2 : 1;
            float stepDt = rawDt / subSteps;

            for (int i = 0; i < joints.Count; i++)
            {
                var j = joints[i];
                if (j.bone == null) continue;

                // If LegacyAnimation wrote a fresh keyframe this frame, capture it as baseRot;
                // otherwise keep previous baseRot so non-animated cloth bones NEVER drift/spin!
                if (!j.hasApplied || Mathf.Abs(Quaternion.Dot(j.bone.localRotation, j.lastFinalRot)) < 0.99998f)
                {
                    j.baseRot = j.bone.localRotation;
                }

                float breeze = Mathf.Sin(time * 2.6f + j.phaseOffset) * 3.2f
                    + Mathf.Sin(time * 5.1f + j.phaseOffset * 1.7f) * 1.3f;
                float targetPitch = (-horizSpeed * 2.1f - vertVel * 1.6f + breeze) * j.swayStrength;
                targetPitch = Mathf.Clamp(targetPitch, -22f, 16f);

                for (int s = 0; s < subSteps; s++)
                {
                    float force = (targetPitch - j.lagAngle) * 68f - j.lagVel * 11.5f;
                    j.lagVel = Mathf.Clamp(j.lagVel + force * stepDt, -180f, 180f);
                    j.lagAngle = Mathf.Clamp(j.lagAngle + j.lagVel * stepDt, -26f, 22f);
                }

                float rollSway = Mathf.Cos(time * 2.1f + j.phaseOffset) * 2.0f * j.swayStrength;
                Quaternion finalRot = j.baseRot * Quaternion.Euler(j.lagAngle, 0f, rollSway);
                j.bone.localRotation = finalRot;
                j.lastFinalRot = finalRot;
                j.hasApplied = true;
            }
        }
    }
}
