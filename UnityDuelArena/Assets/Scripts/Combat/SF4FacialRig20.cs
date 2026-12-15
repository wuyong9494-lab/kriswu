using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Layer-B 3A Live Facial Expression & Eye-Blink Rig.
    /// Drives the real 25-26 facial bones already present in SunDeng and LiuQuanwei rigs
    /// (eyelids, brows, jaw, cheeks, lip corners) using head/facing-aligned world-axis deltas
    /// so mirrored right-face joints (`zero_joint_r_face`) animate symmetrically with 0 GC.
    /// </summary>
    public sealed class SF4FacialRig20
    {
        private Transform jawBone;
        private Transform upperLidL;
        private Transform upperLidR;
        private Transform lowerLidL;
        private Transform lowerLidR;
        private Transform innerBrowL;
        private Transform innerBrowR;
        private Transform midBrowL;
        private Transform midBrowR;
        private Transform outerBrowL;
        private Transform outerBrowR;
        private Transform lipCornerL;
        private Transform lipCornerR;
        private Transform cheekUpL;
        private Transform cheekUpR;

        private float blinkTimer = 1.9f;
        private float blinkPhase = -1f; // <0 idle, 0..1 active blink curve
        private float angerSmoothed;
        private float painSmoothed;
        private float roarSmoothed;
        private float smirkSmoothed;

        public int BoundFacialJointCount { get; private set; }
        public float CurrentBlinkWeight { get; private set; }
        public float CurrentRoarWeight => roarSmoothed;

        public void Bind(Transform modelRoot, int sideSeed = 0)
        {
            ClearBindings();
            if (modelRoot == null) return;

            int count = 0;
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (jawBone == null && (n == "jaw" || n.Contains("jaw_1") || n.EndsWith("_jaw"))) { jawBone = t; count++; continue; }
                if (upperLidL == null && (n == "l_eyelid_gsj" || (n.StartsWith("l_") && n.Contains("eyelid") && !n.Contains("_b_")))) { upperLidL = t; count++; continue; }
                if (upperLidR == null && (n == "r_eyelid_gsj" || (n.StartsWith("r_") && n.Contains("eyelid") && !n.Contains("_b_")))) { upperLidR = t; count++; continue; }
                if (lowerLidL == null && n.StartsWith("l_") && n.Contains("_b_eyelid")) { lowerLidL = t; count++; continue; }
                if (lowerLidR == null && n.StartsWith("r_") && n.Contains("_b_eyelid")) { lowerLidR = t; count++; continue; }
                if (innerBrowL == null && n.StartsWith("l_brow_1")) { innerBrowL = t; count++; continue; }
                if (innerBrowR == null && n.StartsWith("r_brow_1")) { innerBrowR = t; count++; continue; }
                if (midBrowL == null && n.StartsWith("l_brow_2")) { midBrowL = t; count++; continue; }
                if (midBrowR == null && n.StartsWith("r_brow_2")) { midBrowR = t; count++; continue; }
                if (outerBrowL == null && n.StartsWith("l_brow_3")) { outerBrowL = t; count++; continue; }
                if (outerBrowR == null && n.StartsWith("r_brow_3")) { outerBrowR = t; count++; continue; }
                if (lipCornerL == null && n.StartsWith("l_lipcorner")) { lipCornerL = t; count++; continue; }
                if (lipCornerR == null && n.StartsWith("r_lipcorner")) { lipCornerR = t; count++; continue; }
                if (cheekUpL == null && n.StartsWith("l_cheekup")) { cheekUpL = t; count++; continue; }
                if (cheekUpR == null && n.StartsWith("r_cheekup")) { cheekUpR = t; count++; continue; }
            }
            BoundFacialJointCount = count;
            blinkTimer = 1.6f + (sideSeed % 3) * 0.85f;
        }

        public void ResetState(int sideSeed = 0)
        {
            blinkTimer = 1.6f + (sideSeed % 3) * 0.85f;
            blinkPhase = -1f;
            CurrentBlinkWeight = 0f;
            angerSmoothed = 0f;
            painSmoothed = 0f;
            roarSmoothed = 0f;
            smirkSmoothed = 0f;
        }

        private void ClearBindings()
        {
            jawBone = upperLidL = upperLidR = lowerLidL = lowerLidR = null;
            innerBrowL = innerBrowR = midBrowL = midBrowR = outerBrowL = outerBrowR = null;
            lipCornerL = lipCornerR = cheekUpL = cheekUpR = null;
            BoundFacialJointCount = 0;
        }

        /// <summary>
        /// Steps & applies live 3A facial expressions in world-axis space after headBone chin-clamp.
        /// </summary>
        public void StepAndApply(
            float dt,
            float facing,
            bool hitStopFrozen,
            bool isAttacking,
            bool isHeavyOrUltimate,
            bool isGuarding,
            bool isHurtOrDown,
            bool isDefeated,
            bool isVictory)
        {
            if (BoundFacialJointCount <= 0) return;

            float safeDt = Mathf.Clamp(dt, 0.001f, 0.05f);
            if (!hitStopFrozen)
            {
                if (isDefeated)
                {
                    CurrentBlinkWeight = Mathf.MoveTowards(CurrentBlinkWeight, 0.92f, safeDt * 5.0f);
                }
                else
                {
                    if (blinkPhase >= 0f)
                    {
                        blinkPhase += safeDt / 0.145f; // Crisp 145ms natural human blink
                        if (blinkPhase >= 1f)
                        {
                            blinkPhase = -1f;
                            CurrentBlinkWeight = 0f;
                            blinkTimer = 2.6f + (Time.frameCount % 7) * 0.31f;
                        }
                        else
                        {
                            // Asymmetric blink: snappy close (0..0.38), smooth open (0.38..1.0)
                            float w = blinkPhase < 0.38f
                                ? Mathf.Sin((blinkPhase / 0.38f) * (Mathf.PI * 0.5f))
                                : Mathf.Cos(((blinkPhase - 0.38f) / 0.62f) * (Mathf.PI * 0.5f));
                            CurrentBlinkWeight = Mathf.Clamp01(w);
                        }
                    }
                    else
                    {
                        CurrentBlinkWeight = 0f;
                        blinkTimer -= safeDt;
                        if (blinkTimer <= 0f && !isHurtOrDown && !isHeavyOrUltimate)
                        {
                            blinkPhase = 0f;
                        }
                    }
                }
            }

            float targetAnger = (isAttacking || isGuarding) && !isHurtOrDown && !isDefeated ? (isHeavyOrUltimate ? 1.0f : 0.62f) : 0.18f;
            float targetPain = (isHurtOrDown && !isDefeated) ? 1.0f : 0f;
            float targetRoar = (isHeavyOrUltimate && !isHurtOrDown && !isDefeated) ? 1.0f : 0f;
            float targetSmirk = (isVictory && !isDefeated) ? 1.0f : 0f;

            float exprDt = hitStopFrozen ? (safeDt * 0.55f) : safeDt;
            float k = 1f - Mathf.Exp(-exprDt * 14f);
            angerSmoothed = Mathf.Lerp(angerSmoothed, targetAnger, k);
            painSmoothed = Mathf.Lerp(painSmoothed, targetPain, k);
            roarSmoothed = Mathf.Lerp(roarSmoothed, targetRoar, k);
            smirkSmoothed = Mathf.Lerp(smirkSmoothed, targetSmirk, k);

            // World-space pitchAxis: +deg rotates front of face (+Facing) downward (-Y) identically for L & mirrored R joints!
            Vector3 pitchAxis = new Vector3(0f, 0f, facing >= 0f ? -1f : 1f);

            // 1. Eyelids: natural blink + battle squint + pain wince
            float upperClose = Mathf.Clamp01(CurrentBlinkWeight + painSmoothed * 0.58f + angerSmoothed * 0.16f);
            float lowerSquint = Mathf.Clamp01(CurrentBlinkWeight * 0.32f + painSmoothed * 0.55f + angerSmoothed * 0.28f + smirkSmoothed * 0.25f);
            ApplyDelta(upperLidL, 26f * upperClose, pitchAxis);
            ApplyDelta(upperLidR, 26f * upperClose, pitchAxis);
            ApplyDelta(lowerLidL, -11f * lowerSquint, pitchAxis);
            ApplyDelta(lowerLidR, -11f * lowerSquint, pitchAxis);

            // 2. Brows: warrior focus furrow on attacks/guard, pained inner lift on hitstun
            float innerBrowPitch = angerSmoothed * 9.5f - painSmoothed * 5.5f;
            float outerBrowPitch = -angerSmoothed * 5.0f + painSmoothed * 6.5f;
            ApplyDelta(innerBrowL, innerBrowPitch, pitchAxis);
            ApplyDelta(innerBrowR, innerBrowPitch, pitchAxis);
            ApplyDelta(midBrowL, innerBrowPitch * 0.55f, pitchAxis);
            ApplyDelta(midBrowR, innerBrowPitch * 0.55f, pitchAxis);
            ApplyDelta(outerBrowL, outerBrowPitch, pitchAxis);
            ApplyDelta(outerBrowR, outerBrowPitch, pitchAxis);

            // 3. Jaw & Cheeks/Lips: fierce battle roar on Shadow Arts/Ultimates, pain grimace on hitstun, subtle smirk on victory
            float jawOpenDeg = Mathf.Clamp(roarSmoothed * 17.5f + painSmoothed * 12.5f, 0f, 20f);
            ApplyDelta(jawBone, jawOpenDeg, pitchAxis);

            float lipLiftDeg = -smirkSmoothed * 6.5f + painSmoothed * 5.5f - roarSmoothed * 4.5f;
            ApplyDelta(lipCornerL, lipLiftDeg, pitchAxis);
            ApplyDelta(lipCornerR, lipLiftDeg, pitchAxis);
            ApplyDelta(cheekUpL, -lowerSquint * 4.5f, pitchAxis);
            ApplyDelta(cheekUpR, -lowerSquint * 4.5f, pitchAxis);
        }

        private static void ApplyDelta(Transform bone, float angleDeg, Vector3 worldAxis)
        {
            if (bone == null || Mathf.Abs(angleDeg) < 0.08f) return;
            bone.rotation = Quaternion.AngleAxis(angleDeg, worldAxis) * bone.rotation;
        }
    }
}
