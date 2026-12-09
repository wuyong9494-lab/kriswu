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
        private sealed class ClothJoint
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

        private readonly List<ClothJoint> joints = new();
        private Vector3 prevRootPos;
        private bool initialized;

        public void BindFromModel(Transform modelRoot)
        {
            joints.Clear();
            if (modelRoot == null) return;

            int idx = 0;
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                bool isCloth = n.Contains("cape") || n.Contains("cloak") || n.Contains("coat")
                    || n.Contains("tie") || n.Contains("belt") || n.Contains("rope")
                    || n.Contains("ribbon") || n.Contains("hair");
                if (!isCloth) continue;
                // Skip mesh/root holder nodes
                if (n.Contains("mesh") || n.Contains("collider") || n.Contains("zero_joint")) continue;

                float strength = n.Contains("tip") || n.Contains("3") || n.Contains("4") || n.Contains("5")
                    ? 1.35f : 0.85f;
                joints.Add(new ClothJoint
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

            prevRootPos = transform.position;
            initialized = true;
        }

        private void LateUpdate()
        {
            if (SF4CombatEngine.IsGloballyPaused || !initialized || joints.Count == 0) return;

            float dt = Mathf.Min(0.05f, Time.unscaledDeltaTime);
            if (dt <= 0.0001f) return;

            Vector3 vel = (transform.position - prevRootPos) / dt;
            prevRootPos = transform.position;

            float horizAccel = Mathf.Clamp(vel.x, -8f, 8f);
            float vertVel = Mathf.Clamp(vel.y, -8f, 8f);
            float time = Time.unscaledTime;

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

                float breeze = Mathf.Sin(time * 2.6f + j.phaseOffset) * 3.8f
                    + Mathf.Sin(time * 5.1f + j.phaseOffset * 1.7f) * 1.6f;
                float targetPitch = (-Mathf.Abs(horizAccel) * 2.4f - vertVel * 1.8f + breeze) * j.swayStrength;
                targetPitch = Mathf.Clamp(targetPitch, -24f, 18f);

                float force = (targetPitch - j.lagAngle) * 72f - j.lagVel * 10.5f;
                j.lagVel += force * dt;
                j.lagAngle += j.lagVel * dt;

                float rollSway = Mathf.Cos(time * 2.1f + j.phaseOffset) * 2.4f * j.swayStrength;
                Quaternion finalRot = j.baseRot * Quaternion.Euler(j.lagAngle, 0f, rollSway);
                j.bone.localRotation = finalRot;
                j.lastFinalRot = finalRot;
                j.hasApplied = true;
            }
        }
    }
}
