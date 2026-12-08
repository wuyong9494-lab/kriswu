using System;
using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Controls a 3D rigged fighter loaded via glTFast:
    /// - Drives all 34–37 embedded glTF Legacy AnimationClips (idle, walk, backstep, guard, jump,
    ///   light1/light2/finisher, heavy, weapon_*, kick_*, throw, skill1/skill2, ultimate, hit*, knockdown,
    ///   getup, victory, and hero-specific signature clips) with smooth crossfade and Hit-Stop / Slow-Mo speed sync.
    /// - Samples exact live FK weapon base->tip and foot world segments for accurate 3D combat hit detection.
    /// - Applies non-accumulating spring-damped directional hit recoil in LateUpdate() on top of live animation.
    /// - Modulates calibrated Shader HDR rim & hit-flash via MaterialPropertyBlock without altering glTF textures.
    /// </summary>
    public sealed class SF4FighterController : MonoBehaviour
    {
        public HeroId Hero { get; private set; }
        public int SideIndex { get; private set; }
        public int Health { get; set; } = 5400;
        public int MaxHealth { get; private set; } = 5400;
        public int GuardMeter { get; set; } = 1000;
        public int Energy { get; set; } = 0;
        public float Facing { get; set; } = 1f;
        public Vector3 Velocity { get; set; }

        public MoveId CurrentMove { get; set; } = MoveId.None;
        public int MoveAge { get; set; }
        public int MoveHitsLanded { get; set; }
        public bool MoveConnected { get; set; }
        public int StunTicks { get; set; }
        public int KnockdownTicks { get; set; }
        public bool IsGuarding { get; set; }
        public int ParryWindowTicks { get; set; }
        public int ParryCooldownTicks { get; set; }
        public int GuardLockoutTicks { get; set; }
        public int ComboStep { get; set; }
        public bool QueuedNextCombo { get; set; }
        public bool LastHitWasHigh { get; set; }
        public bool LastHitWasLow { get; set; }

        public bool IsPhase2UltimateReady => Energy >= 100;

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
            public float facingYawOffsetDeg = 0f;
            public string bladeBone = "";
            public float[] bladeBaseOffset;
            public float[] bladeTipOffset;
            public WeaponSocketConfig rightWeapon;
            public WeaponSocketConfig leftWeapon;
        }

        private Transform modelRoot;
        private Transform spineBone;
        private Transform headBone;
        private Transform weaponBaseBone;
        private Transform weaponBaseMarker;
        private Transform weaponTipMarker;
        private Transform footRightBone;
        private Transform footLeftBone;
        private readonly List<Renderer> heroRenderers = new();
        private readonly MaterialPropertyBlock mpb = new();

        // Embedded glTF Legacy Animation registry
        private Animation legacyAnim;
        private readonly Dictionary<string, string> clipLookup = new(StringComparer.OrdinalIgnoreCase);
        private string activeClipName = "";
        private string desiredLocomotionClip = "idle";
        private float facingYawOffsetDeg;

        // Non-accumulating hit recoil applied strictly in LateUpdate() AFTER Animation samples bones
        private float impactFlashWeight;
        private float hitRecoilAngle;
        private float hitRecoilVel;
        private Vector3 prevWeaponBase;
        private Vector3 prevWeaponTip;
        private bool hasPrevBladeSample;
        private float currentAnimSpeed = 1f;

        private static readonly int ImpactFlashProp = Shader.PropertyToID("_ImpactFlash");
        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");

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
            MaxHealth = hero switch
            {
                HeroId.XuXiao => 5800,
                HeroId.WuYong => 5400,
                HeroId.SunDeng => 5100,
                _ => 5000
            };
            Health = MaxHealth;
            Facing = sideIndex == 0 ? 1f : -1f;
            facingYawOffsetDeg = rigMeta != null ? rigMeta.facingYawOffsetDeg : 0f;

            modelRoot = loadedModel.transform;
            if (modelRoot.parent != transform)
            {
                modelRoot.SetParent(transform, false);
            }

            // Collect renderers and guarantee animated skinned meshes never cull off-screen
            heroRenderers.Clear();
            foreach (Renderer r in loadedModel.GetComponentsInChildren<Renderer>(true))
            {
                heroRenderers.Add(r);
                if (r is SkinnedMeshRenderer smr)
                {
                    smr.updateWhenOffscreen = true;
                }
            }

            BindSkeletonSockets(modelRoot, rigMeta);
            RegisterAnimations(loadedModel, importedAnimation, extraClips);

            // Start immediately in authentic martial-arts idle stance (never T-pose!)
            PlayNormalizedClip("idle", fade: 0f, forceRestart: true, loop: true);
            if (legacyAnim != null)
            {
                legacyAnim.Sample();
            }
        }

        public void TriggerHitRecoil(float directionSign, bool heavy, bool highHit = false, bool lowHit = false)
        {
            impactFlashWeight = heavy ? 0.92f : 0.62f;
            hitRecoilVel = -directionSign * (heavy ? 18f : 11f);
            hitRecoilAngle = Mathf.Clamp(hitRecoilAngle - directionSign * (heavy ? 14f : 8f), -26f, 26f);
            LastHitWasHigh = highHit;
            LastHitWasLow = lowHit;

            if (KnockdownTicks > 0)
            {
                PlayNormalizedClip("knockdown", fade: 0.06f, forceRestart: true, loop: false);
            }
            else if (highHit)
            {
                PlayNormalizedClip("hit_head", fade: 0.04f, forceRestart: true, loop: false, fallback: "hit");
            }
            else if (lowHit)
            {
                PlayNormalizedClip("hit_low", fade: 0.04f, forceRestart: true, loop: false, fallback: "hit");
            }
            else
            {
                PlayNormalizedClip("hit", fade: 0.04f, forceRestart: true, loop: false);
            }
        }

        public void PlayMoveAnimation(MoveId move)
        {
            string primary = move switch
            {
                MoveId.Jab => "light1",
                MoveId.Cross => "light2",
                MoveId.Finisher => "finisher",
                MoveId.Heavy => "heavy",
                MoveId.WeaponForward => Hero == HeroId.XuXiao ? "inquisitor_spin" : "weapon_forward",
                MoveId.WeaponUp => "weapon_up",
                MoveId.WeaponDown => "weapon_down",
                MoveId.WeaponBack => "weapon_back",
                MoveId.Kick => "kick",
                MoveId.KickForward => "kick_forward",
                MoveId.KickUp => "kick_up",
                MoveId.KickDown => "kick_down",
                MoveId.ThrowForward or MoveId.ThrowBack => "throw",
                MoveId.Ranged => Hero switch
                {
                    HeroId.XuXiao => "shadow_ranged_chain",
                    HeroId.SunDeng => "monkey_climb_pillar",
                    _ => "skill1"
                },
                MoveId.ShadowArt => Hero switch
                {
                    HeroId.WuYong => "shogun_fierce",
                    HeroId.LiuQuanwei => "emperor_transition",
                    _ => "skill2"
                },
                MoveId.Phase2Ultimate => "ultimate",
                _ => "idle"
            };

            string fallback = move switch
            {
                MoveId.WeaponForward => "weapon_forward",
                MoveId.Ranged => "skill1",
                MoveId.ShadowArt => "skill2",
                MoveId.Phase2Ultimate => "skill2",
                _ => "light1"
            };

            PlayNormalizedClip(primary, fade: 0.06f, forceRestart: true, loop: false, fallback: fallback);
        }

        public void PlayVictoryAnimation()
        {
            PlayNormalizedClip("victory", fade: 0.14f, forceRestart: true, loop: false, fallback: "idle");
        }

        public void SyncLocomotionAnimation(int moveX, bool isVictory, bool isDefeated)
        {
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
                if (!string.Equals(desiredLocomotionClip, "knockdown", StringComparison.Ordinal))
                {
                    desiredLocomotionClip = "knockdown";
                    PlayNormalizedClip("knockdown", fade: 0.08f, forceRestart: false, loop: false, fallback: "hit");
                }
                return;
            }

            if (CurrentMove != MoveId.None)
            {
                desiredLocomotionClip = "move";
                return;
            }

            if (KnockdownTicks > 0)
            {
                string kdClip = KnockdownTicks <= 18 ? "getup" : "knockdown";
                if (!string.Equals(desiredLocomotionClip, kdClip, StringComparison.Ordinal))
                {
                    desiredLocomotionClip = kdClip;
                    PlayNormalizedClip(kdClip, fade: 0.08f, forceRestart: kdClip == "getup", loop: false, fallback: "idle");
                }
                return;
            }

            if (StunTicks > 0)
            {
                if (IsGuarding)
                {
                    if (!string.Equals(desiredLocomotionClip, "guard", StringComparison.Ordinal))
                    {
                        desiredLocomotionClip = "guard";
                        PlayNormalizedClip("guard", fade: 0.05f, forceRestart: false, loop: true, fallback: "idle");
                    }
                }
                return;
            }

            if (transform.position.y > 0.08f)
            {
                if (!string.Equals(desiredLocomotionClip, "jump", StringComparison.Ordinal))
                {
                    desiredLocomotionClip = "jump";
                    PlayNormalizedClip("jump", fade: 0.06f, forceRestart: true, loop: false, fallback: "idle");
                }
                return;
            }

            if (moveX != 0)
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

            string restClip = IsGuarding && GuardLockoutTicks == 0 && ParryWindowTicks > 0 ? "guard" : "idle";
            if (!string.Equals(desiredLocomotionClip, restClip, StringComparison.Ordinal))
            {
                desiredLocomotionClip = restClip;
                PlayNormalizedClip(restClip, fade: 0.12f, forceRestart: false, loop: true, fallback: "idle");
            }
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
                float reach = Hero switch
                {
                    HeroId.XuXiao => 1.86f,
                    HeroId.SunDeng => 1.84f,
                    HeroId.WuYong => 1.78f,
                    _ => 1.24f
                };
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

        public Vector3 SampleStrikeLimbPosition(bool isKick)
        {
            if (isKick)
            {
                if (footRightBone != null) return footRightBone.position;
                if (footLeftBone != null) return footLeftBone.position;
                return transform.position + new Vector3(Facing * 1.15f, 0.85f, 0f);
            }
            SampleBladeSegment(out _, out _, out _, out Vector3 tip);
            return tip;
        }

        public void ResetBladeSample() => hasPrevBladeSample = false;

        public void UpdateVisuals(float dt, float shadowWorldBlend, bool hitStopFrozen, float animTimeScale)
        {
            // Keep hero facing strictly along arena X axis (+90 = face right +X, -90 = face left -X)
            float baseYaw = Facing >= 0f ? 90f : -90f;
            transform.rotation = Quaternion.Euler(0f, baseYaw + facingYawOffsetDeg, 0f);

            // Sync embedded glTF animation playback speed with Hit-Stop freeze & Phase-2 Slow-Mo!
            currentAnimSpeed = hitStopFrozen ? 0f : Mathf.Clamp(animTimeScale, 0.05f, 1.5f);
            if (legacyAnim != null && !string.IsNullOrEmpty(activeClipName))
            {
                AnimationState st = legacyAnim[activeClipName];
                if (st != null)
                {
                    st.speed = currentAnimSpeed;
                }
            }

            // Spring-damped directional hit recoil physics (applied cleanly in LateUpdate!)
            if (!hitStopFrozen)
            {
                float springForce = -hitRecoilAngle * 145f - hitRecoilVel * 15f;
                hitRecoilVel += springForce * dt;
                hitRecoilAngle += hitRecoilVel * dt;
                if (Mathf.Abs(hitRecoilAngle) < 0.05f && Mathf.Abs(hitRecoilVel) < 0.05f)
                {
                    hitRecoilAngle = 0f;
                    hitRecoilVel = 0f;
                }
            }

            impactFlashWeight = Mathf.MoveTowards(impactFlashWeight, 0f, dt * 6.5f);
            Color rim = SF4HeroCatalog.SignatureHdrColor(Hero);
            mpb.SetFloat(ImpactFlashProp, impactFlashWeight);
            mpb.SetFloat(ShadowBlendProp, shadowWorldBlend);
            mpb.SetColor(RimColorProp, rim);
            for (int i = 0; i < heroRenderers.Count; i++)
            {
                if (heroRenderers[i] != null) heroRenderers[i].SetPropertyBlock(mpb);
            }
        }

        private void LateUpdate()
        {
            // Apply additive hit-recoil ONLY after Unity's Animation component has written the fresh frame pose,
            // preventing the cumulative 90-degree spine bend when recoil was previously applied in Update().
            if (legacyAnim == null || !legacyAnim.isPlaying) return;
            if (Mathf.Abs(hitRecoilAngle) > 0.08f)
            {
                if (spineBone != null)
                {
                    spineBone.localRotation *= Quaternion.Euler(hitRecoilAngle * 0.55f, 0f, 0f);
                }
                if (headBone != null)
                {
                    headBone.localRotation *= Quaternion.Euler(hitRecoilAngle * 0.40f, 0f, 0f);
                }
            }
        }

        private void RegisterAnimations(GameObject root, Animation importedAnim, AnimationClip[] extraClips)
        {
            legacyAnim = importedAnim != null ? importedAnim : root.GetComponentInChildren<Animation>(true);
            if (legacyAnim == null && extraClips != null && extraClips.Length > 0)
            {
                legacyAnim = root.AddComponent<Animation>();
            }
            if (legacyAnim == null)
            {
                Debug.LogWarning($"[SF4FighterController] No Animation component found for {Hero}.");
                return;
            }

            legacyAnim.playAutomatically = false;
            legacyAnim.cullingType = AnimationCullingType.AlwaysAnimate;
            clipLookup.Clear();

            if (extraClips != null)
            {
                for (int i = 0; i < extraClips.Length; i++)
                {
                    AnimationClip clip = extraClips[i];
                    if (clip == null) continue;
                    clip.legacy = true;
                    if (legacyAnim.GetClip(clip.name) == null)
                    {
                        legacyAnim.AddClip(clip, clip.name);
                    }
                }
            }

            foreach (AnimationState st in legacyAnim)
            {
                if (st == null || st.clip == null) continue;
                string rawName = st.name;
                string norm = NormalizeClipKey(rawName);
                bool shouldLoop = norm == "idle" || norm == "walk" || norm == "backstep"
                    || norm == "guard" || norm == "monkey_climb_stance";
                st.clip.wrapMode = shouldLoop ? WrapMode.Loop : WrapMode.ClampForever;
                st.wrapMode = st.clip.wrapMode;

                if (!clipLookup.ContainsKey(rawName)) clipLookup[rawName] = rawName;
                if (!string.IsNullOrEmpty(norm) && !clipLookup.ContainsKey(norm))
                {
                    clipLookup[norm] = rawName;
                }
            }

            Debug.Log($"[SF4FighterController] {Hero} registered {clipLookup.Count} animation keys.");
        }

        private static string NormalizeClipKey(string raw)
        {
            if (string.IsNullOrEmpty(raw)) return "";
            string s = raw.Trim().ToLowerInvariant();
            string[] suffixes =
            {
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

        private void PlayNormalizedClip(string key, float fade, bool forceRestart, bool loop, string fallback = null)
        {
            if (legacyAnim == null || clipLookup.Count == 0) return;

            string resolved = null;
            if (!string.IsNullOrEmpty(key) && clipLookup.TryGetValue(key, out string exact))
            {
                resolved = exact;
            }
            else if (!string.IsNullOrEmpty(fallback) && clipLookup.TryGetValue(fallback, out string fb))
            {
                resolved = fb;
            }
            else if (clipLookup.TryGetValue("idle", out string idleClip))
            {
                resolved = idleClip;
            }

            if (string.IsNullOrEmpty(resolved)) return;

            AnimationState st = legacyAnim[resolved];
            if (st != null)
            {
                st.wrapMode = loop ? WrapMode.Loop : WrapMode.ClampForever;
                st.speed = currentAnimSpeed;
                if (forceRestart)
                {
                    st.time = 0f;
                }
            }

            if (forceRestart || fade <= 0.001f || !legacyAnim.isPlaying)
            {
                legacyAnim.Play(resolved, PlayMode.StopAll);
            }
            else if (!string.Equals(activeClipName, resolved, StringComparison.Ordinal))
            {
                legacyAnim.CrossFade(resolved, fade, PlayMode.StopAll);
            }
            activeClipName = resolved;
        }

        private void BindSkeletonSockets(Transform root, HeroRigMetadata rigMeta)
        {
            string requestedBone = rigMeta != null && !string.IsNullOrWhiteSpace(rigMeta.bladeBone)
                ? rigMeta.bladeBone.ToLowerInvariant()
                : "";

            foreach (Transform t in root.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (spineBone == null && (n == "chest" || n == "spine2" || n == "spine1" || n == "spine" || n == "stomach"))
                    spineBone = t;
                if (headBone == null && n == "head")
                    headBone = t;
                if (footRightBone == null && (n == "foot_r" || n == "foot.r" || n == "rightfoot"))
                    footRightBone = t;
                if (footLeftBone == null && (n == "foot_l" || n == "foot.l" || n == "leftfoot"))
                    footLeftBone = t;
                if (!string.IsNullOrEmpty(requestedBone) && n == requestedBone)
                    weaponBaseBone = t;
                if (weaponBaseBone == null && (n == "weapon_r" || n == "weapon_socket_r" || n == "hand_r" || n == "hand.r" || n == "righthand"))
                    weaponBaseBone = t;
            }

            if (weaponBaseBone != null)
            {
                var baseMarker = new GameObject("SF4_BladeBaseMarker").transform;
                baseMarker.SetParent(weaponBaseBone, false);
                var tipMarker = new GameObject("SF4_BladeTipMarker").transform;
                tipMarker.SetParent(weaponBaseBone, false);

                if (rigMeta != null && rigMeta.bladeBaseOffset != null && rigMeta.bladeBaseOffset.Length == 3 &&
                    rigMeta.bladeTipOffset != null && rigMeta.bladeTipOffset.Length == 3)
                {
                    // glTFast converts right-handed glTF local space to Unity left-handed by negating X
                    baseMarker.localPosition = new Vector3(-rigMeta.bladeBaseOffset[0], rigMeta.bladeBaseOffset[1], rigMeta.bladeBaseOffset[2]);
                    tipMarker.localPosition = new Vector3(-rigMeta.bladeTipOffset[0], rigMeta.bladeTipOffset[1], rigMeta.bladeTipOffset[2]);
                }
                else
                {
                    float len = Hero switch
                    {
                        HeroId.XuXiao => 1.33f,
                        HeroId.SunDeng => 1.56f,
                        HeroId.WuYong => 1.54f,
                        _ => 0.30f
                    };
                    baseMarker.localPosition = Vector3.zero;
                    tipMarker.localPosition = new Vector3(0f, 0f, -len);
                }
                weaponBaseMarker = baseMarker;
                weaponTipMarker = tipMarker;
            }
        }
    }
}
