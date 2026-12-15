using System;
using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Zero-Dollar ($0) True Optical Mocap Humanoid Animator + Built-in Foot IK +
    /// Upper-Body Additive Hit-React driver.
    ///
    /// Activates automatically whenever a warrior's Humanoid Animator pack has been
    /// assembled by `SF4ZeroDollarPackBuilder` from free commercial-safe packs
    /// (Adobe Mixamo Pro Sword & Shield / Great Sword / Melee Axe / MMA-KungFu,
    /// MoCap Online Free T.C. Sword, Motion Cast Qi Gong / Mudra, Explosive RPG Free).
    /// Eliminates sliding feet and single-foot hover via `OnAnimatorIK` grounding.
    /// </summary>
    public sealed class SF4HumanoidMocapDriver : MonoBehaviour
    {
        public const int BaseLayerIndex = 0;
        public const int UpperBodyRecoilLayerIndex = 1;

        private Animator animator;
        private HeroId heroId;
        private int sideIndex;
        private readonly Dictionary<string, int> stateHashMap = new Dictionary<string, int>(StringComparer.OrdinalIgnoreCase);

        private string currentStateName = "";
        private float upperBodyRecoilWeight;
        private float footIkBlend = 1f;
        private float groundPlaneY;
        private float footSoleOffset = 0.085f;
        private bool hitWindowOpen;

        public bool IsBound => animator != null && animator.isHuman && animator.runtimeAnimatorController != null;
        public bool IsHitWindowOpen => hitWindowOpen;
        public Animator ActiveAnimator => animator;

        public event Action<string> OnMocapCue;

        public bool Bind(Animator targetAnimator, HeroId hero, int side, float floorY = 0f)
        {
            animator = targetAnimator;
            heroId = hero;
            sideIndex = side;
            groundPlaneY = floorY;
            stateHashMap.Clear();

            if (!IsBound) return false;

            animator.applyRootMotion = false; // CombatEngine owns deterministic rollback X/Y sim coordinates!
            animator.cullingMode = AnimatorCullingMode.AlwaysAnimate;
            animator.updateMode = AnimatorUpdateMode.Normal;

            // Index every canonical combat state hash once at bind time (0-GC runtime crossfades).
            foreach (string key in CanonicalCombatStates)
            {
                int hash = Animator.StringToHash(key);
                if (animator.HasState(BaseLayerIndex, hash))
                {
                    stateHashMap[key] = hash;
                }
            }

            PlayCombatState("idle", fadeSec: 0f, forceRestart: true);
            return stateHashMap.Count > 0;
        }

        public bool PlayCombatState(string clipKey, float fadeSec = 0.09f, bool forceRestart = false, string fallbackKey = "idle")
        {
            if (!IsBound) return false;
            string resolved = ResolveStateKey(clipKey, fallbackKey);
            if (string.IsNullOrEmpty(resolved)) return false;
            if (!forceRestart && string.Equals(currentStateName, resolved, StringComparison.OrdinalIgnoreCase))
            {
                return true;
            }
            if (!stateHashMap.TryGetValue(resolved, out int hash)) return false;

            currentStateName = resolved;
            hitWindowOpen = false;

            // Disable foot IK during airborne jumps, knockdowns, rolls & flying kicks so feet leave the floor naturally!
            bool airborneOrGroundDown = resolved.Contains("jump")
                || resolved.Contains("knockdown")
                || resolved.Contains("roll")
                || resolved.Contains("kick_up")
                || resolved.Contains("aerial");
            footIkBlend = airborneOrGroundDown ? 0f : 1f;

            if (fadeSec <= 0.001f)
            {
                animator.Play(hash, BaseLayerIndex, 0f);
            }
            else
            {
                animator.CrossFadeInFixedTime(hash, Mathf.Clamp(fadeSec, 0.04f, 0.22f), BaseLayerIndex, 0f);
            }
            return true;
        }

        public void SetPlaybackSpeed(float speed)
        {
            if (animator != null)
            {
                animator.speed = Mathf.Clamp(speed, 0f, 2.5f);
            }
        }

        public void TriggerUpperBodyHitRecoil(float intensity = 0.85f)
        {
            if (!IsBound || animator.layerCount <= UpperBodyRecoilLayerIndex) return;
            upperBodyRecoilWeight = Mathf.Clamp01(intensity);
            animator.SetLayerWeight(UpperBodyRecoilLayerIndex, upperBodyRecoilWeight);
            int hitHash = Animator.StringToHash("recoil_additive");
            if (animator.HasState(UpperBodyRecoilLayerIndex, hitHash))
            {
                animator.Play(hitHash, UpperBodyRecoilLayerIndex, 0f);
            }
        }

        private void Update()
        {
            if (!IsBound) return;
            if (upperBodyRecoilWeight > 0.001f && animator.layerCount > UpperBodyRecoilLayerIndex)
            {
                upperBodyRecoilWeight = Mathf.MoveTowards(upperBodyRecoilWeight, 0f, Time.deltaTime * 3.8f);
                animator.SetLayerWeight(UpperBodyRecoilLayerIndex, upperBodyRecoilWeight);
            }
        }

        /// <summary>
        /// Unity Humanoid Built-in Foot IK pass: locks planted feet flush onto the arena floor
        /// during idle, guard, walk, and grounded strikes — permanently fixing floating single-foot hover.
        /// </summary>
        private void OnAnimatorIK(int layerIndex)
        {
            if (!IsBound || layerIndex != BaseLayerIndex) return;
            if (footIkBlend <= 0.01f)
            {
                animator.SetIKPositionWeight(AvatarIKGoal.LeftFoot, 0f);
                animator.SetIKRotationWeight(AvatarIKGoal.LeftFoot, 0f);
                animator.SetIKPositionWeight(AvatarIKGoal.RightFoot, 0f);
                animator.SetIKRotationWeight(AvatarIKGoal.RightFoot, 0f);
                return;
            }

            ApplySingleFootGroundIK(AvatarIKGoal.LeftFoot, HumanBodyBones.LeftFoot);
            ApplySingleFootGroundIK(AvatarIKGoal.RightFoot, HumanBodyBones.RightFoot);
        }

        private void ApplySingleFootGroundIK(AvatarIKGoal goal, HumanBodyBones bone)
        {
            Transform footTf = animator.GetBoneTransform(bone);
            if (footTf == null) return;

            Vector3 pos = footTf.position;
            float heightAboveFloor = pos.y - (groundPlaneY + footSoleOffset);
            // Only lock feet that are within 14cm of the floor (allows natural lifted knee/kick arcs!).
            float plantWeight = footIkBlend * (1f - Mathf.SmoothStep(0.02f, 0.15f, heightAboveFloor));
            if (plantWeight <= 0.01f)
            {
                animator.SetIKPositionWeight(goal, 0f);
                animator.SetIKRotationWeight(goal, 0f);
                return;
            }

            Vector3 targetPos = new Vector3(pos.x, groundPlaneY + footSoleOffset, pos.z);
            animator.SetIKPositionWeight(goal, plantWeight);
            animator.SetIKPosition(goal, targetPos);

            // Keep foot sole level with arena plane while preserving character yaw.
            Vector3 flatFwd = Vector3.ProjectOnPlane(footTf.forward, Vector3.up);
            if (flatFwd.sqrMagnitude > 0.01f)
            {
                Quaternion flatRot = Quaternion.LookRotation(flatFwd.normalized, Vector3.up);
                animator.SetIKRotationWeight(goal, plantWeight * 0.72f);
                animator.SetIKRotation(goal, flatRot);
            }
        }

        // ── AnimationEvent Callbacks (baked automatically by SF4ZeroDollarPackBuilder) ──
        public void AnimEvent_HitWindowStart() => hitWindowOpen = true;
        public void AnimEvent_HitWindowEnd() => hitWindowOpen = false;

        public void AnimEvent_Whoosh(string intensity)
        {
            string cue = string.Equals(intensity, "heavy", StringComparison.OrdinalIgnoreCase)
                ? "blade_whoosh_heavy"
                : "blade_whoosh_light";
            SF4NativeBridge.Instance?.EmitSound(cue, 0.76f, sideIndex == 0 ? -0.18f : 0.18f, UnityEngine.Random.Range(0.94f, 1.06f));
            OnMocapCue?.Invoke(cue);
        }

        public void AnimEvent_Footstep()
        {
            SF4NativeBridge.Instance?.EmitSound("footstep_stone", 0.42f, sideIndex == 0 ? -0.14f : 0.14f, UnityEngine.Random.Range(0.92f, 1.08f));
            OnMocapCue?.Invoke("footstep");
        }

        private string ResolveStateKey(string requested, string fallback)
        {
            if (!string.IsNullOrEmpty(requested) && stateHashMap.ContainsKey(requested)) return requested;
            if (!string.IsNullOrEmpty(fallback) && stateHashMap.ContainsKey(fallback)) return fallback;
            return stateHashMap.ContainsKey("idle") ? "idle" : string.Empty;
        }

        public static readonly string[] CanonicalCombatStates =
        {
            "idle", "walk", "backstep", "dash_forward", "dash_back",
            "guard", "block_impact", "parry", "riposte",
            "light1", "light2", "finisher", "heavy", "heavy_charge",
            "weapon_forward", "weapon_up", "weapon_down", "weapon_back",
            "kick", "kick_forward", "kick_up", "kick_down", "kick_back",
            "ranged", "shadow_art", "ultimate",
            "hit", "hit_head", "hit_low", "knockdown", "getup",
            "roll_forward", "roll_back", "jump", "victory", "defeat"
        };
    }
}
