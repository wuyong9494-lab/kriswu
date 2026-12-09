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
        public int MoveChargeTicks { get; set; }
        public int StunTicks { get; set; }
        public int StunInitialTicks { get; set; }
        public int KnockdownTicks { get; set; }
        public int KnockdownInitialTicks { get; set; }
        public int InvulnTicks { get; set; }
        public int DarkIncarnationReviveTicks { get; set; }
        public bool IsGuarding { get; set; }
        public bool IsCrouching { get; set; }
        public bool IsMonkeyPerched { get; set; }
        public int MonkeyPerchTicks { get; set; }
        public int MonkeyAuraTicks { get; set; }
        public int IaidoChargeTicks { get; set; }
        public int ParryWindowTicks { get; set; }
        public int ParryCooldownTicks { get; set; }
        public int GuardLockoutTicks { get; set; }
        public int RangedCooldownTicks { get; set; }
        public int ComboStep { get; set; }
        public bool QueuedNextCombo { get; set; }
        public bool LastHitWasHigh { get; set; }
        public bool LastHitWasLow { get; set; }
        public bool HasUsedDarkIncarnation { get; set; }
        public bool HasUsedShogunRevive { get; set; }
        public int ShadowEmpowerTicks { get; set; }
        public bool IsBeastForm { get; private set; }

        public bool IsPhase2UltimateReady => Energy >= 100;
        public bool IsHyperArmored
        {
            get
            {
                if (CurrentMove == MoveId.None) return false;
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

        private GameObject baseModelGo;
        private Animation baseLegacyAnim;
        private readonly Dictionary<string, string> baseClipLookup = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, ClipTimingMeta> baseClipTiming = new(StringComparer.OrdinalIgnoreCase);
        private float baseGroundModelY;

        private GameObject beastModelGo;
        private Animation beastLegacyAnim;
        private readonly Dictionary<string, string> beastClipLookup = new(StringComparer.OrdinalIgnoreCase);
        private readonly Dictionary<string, ClipTimingMeta> beastClipTiming = new(StringComparer.OrdinalIgnoreCase);
        private float beastGroundModelY;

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
        private Transform headBone;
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
        private Transform footRightBone;
        private Transform footLeftBone;
        private Transform soleLeftMarker;
        private Transform soleRightMarker;
        private Transform contactShadowDisc;
        private SF4BladeRibbonTrail bladeTrail;
        private SF4SpringBone springBone;
        private HeroRigMetadata savedRigMeta;

        private readonly List<Renderer> heroRenderers = new();
        private MaterialPropertyBlock mpb;

        private Animation legacyAnim;
        private Dictionary<string, string> clipLookup = new(StringComparer.OrdinalIgnoreCase);
        private Dictionary<string, ClipTimingMeta> clipTiming = new(StringComparer.OrdinalIgnoreCase);
        private string activeClipName = "";
        private string desiredLocomotionClip = "idle";
        private float facingYawOffsetDeg;

        // Intro choreography state
        private bool introPoseActive;
        private float introRiderWeight;
        private float introArmRaiseDeg;
        private float introTorsoLeanDeg;
        private float introOpacity = 1f;

        // Visual polish & hit-feel state
        private float impactFlashWeight;
        private Color impactFlashColor = new Color(1.35f, 1.05f, 0.55f, 1f);
        private float hitRecoilAngle;
        private float hitRecoilVel;
        private float crouchBlend;
        private Vector3 prevWeaponBase;
        private Vector3 prevWeaponTip;
        private bool hasPrevBladeSample;
        private float currentAnimSpeed = 1f;
        private bool hitStopFrozenNow;
        private float tremorPhase;
        private float groundModelBaseY;
        private float statePulseTime;

        private static readonly int ImpactFlashProp = Shader.PropertyToID("_ImpactFlash");
        private static readonly int ImpactFlashColorProp = Shader.PropertyToID("_ImpactFlashColor");
        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");
        private static readonly int RimIntensityProp = Shader.PropertyToID("_RimIntensity");

        public Transform LeftHandTransform => handLeftBone != null ? handLeftBone : spineBone;
        public Transform ChestTransform => chestBone != null ? chestBone : spineBone;
        public float BaseGroundModelY => groundModelBaseY;
        public SF4BladeRibbonTrail ActiveBladeTrail => bladeTrail;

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

            RefreshActiveRenderersAndSockets(loadedModel);
            BuildContactShadowDisc();
            bladeTrail?.Dispose();
            bladeTrail = new SF4BladeRibbonTrail(transform.parent != null ? transform.parent : transform, $"SF4_BladeTrail_{sideIndex}");

            springBone = gameObject.GetComponent<SF4SpringBone>() ?? gameObject.AddComponent<SF4SpringBone>();
            springBone.BindFromModel(modelRoot);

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
            CaptureRestPoseAndSoleMarkers(loadedModel.transform);
        }

        public void CaptureGroundedBaseline(bool isAlternate = false)
        {
            if (isAlternate)
            {
                if (beastModelGo != null)
                {
                    beastGroundModelY = beastModelGo.transform.localPosition.y;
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
            foreach (Renderer r in beastModelGo.GetComponentsInChildren<Renderer>(true))
            {
                if (r is SkinnedMeshRenderer smr) smr.updateWhenOffscreen = true;
            }
            beastGroundModelY = beastModelGo.transform.localPosition.y;
            // Analyze Beast combat clips once while hidden/inactive right before hiding!
            var prevRoot = modelRoot;
            var prevAnim = legacyAnim;
            var prevLookup = clipLookup;
            var prevTiming = clipTiming;
            RefreshActiveRenderersAndSockets(beastModelGo);
            AnalyzeCombatClipPeaks(beastModelGo, beastLegacyAnim, beastClipTiming);
            if (beastLegacyAnim != null && beastClipLookup.TryGetValue("idle", out string idleName))
            {
                beastLegacyAnim.Play(idleName, PlayMode.StopAll);
                beastLegacyAnim.Sample();
            }
            CaptureRestPoseAndSoleMarkers(beastModelGo.transform);

            beastModelGo.SetActive(false);
            modelRoot = prevRoot;
            legacyAnim = prevAnim;
            clipLookup = prevLookup;
            clipTiming = prevTiming;
            if (baseModelGo != null)
            {
                RefreshActiveRenderersAndSockets(baseModelGo);
                CaptureRestPoseAndSoleMarkers(baseModelGo.transform);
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
            legacyAnim = beastLegacyAnim;
            clipLookup = beastClipLookup;
            clipTiming = beastClipTiming;
            activeClipName = "";
            desiredLocomotionClip = "";
            RefreshActiveRenderersAndSockets(beastModelGo);
            CaptureRestPoseAndSoleMarkers(beastModelGo.transform);
            springBone?.BindFromModel(modelRoot);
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
            if (modelRoot != null) modelRoot.localPosition = new Vector3(0f, groundModelBaseY, 0f);
            legacyAnim = baseLegacyAnim;
            clipLookup = baseClipLookup;
            clipTiming = baseClipTiming;
            activeClipName = "";
            desiredLocomotionClip = "";
            if (baseModelGo != null)
            {
                RefreshActiveRenderersAndSockets(baseModelGo);
                CaptureRestPoseAndSoleMarkers(baseModelGo.transform);
                springBone?.BindFromModel(modelRoot);
            }
            PlayNormalizedClip("idle", fade: 0f, forceRestart: true, loop: true);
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
        }

        public void SetIntroPose(
            string clipKey,
            float normalizedProgress,
            float riderWeight = 0f,
            float armRaiseDeg = 0f,
            float torsoLeanDeg = 0f,
            float opacity = 1f)
        {
            introPoseActive = true;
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
            SetRenderVisibility(true);
            desiredLocomotionClip = "";
            if (modelRoot != null)
            {
                modelRoot.localPosition = new Vector3(0f, groundModelBaseY, 0f);
            }
            PlayNormalizedClip("idle", fade: 0.08f, forceRestart: false, loop: true);
        }

        public void TriggerHitRecoil(float directionSign, bool heavy, bool highHit = false, bool lowHit = false, bool armorAbsorbed = false)
        {
            impactFlashColor = armorAbsorbed
                ? new Color(1.75f, 1.85f, 2.15f, 1f) // SF4 steel-white unbreakable armor flash!
                : new Color(1.45f, 1.05f, 0.50f, 1f);
            impactFlashWeight = heavy ? 0.92f : 0.62f;
            if (armorAbsorbed) return;

            hitRecoilVel = -directionSign * (heavy ? 18f : 11f);
            hitRecoilAngle = Mathf.Clamp(hitRecoilAngle - directionSign * (heavy ? 14f : 8f), -26f, 26f);
            LastHitWasHigh = highHit;
            LastHitWasLow = lowHit;

            if (KnockdownTicks > 0)
            {
                PlayNormalizedClip("knockdown", fade: 0.05f, forceRestart: true, loop: false);
            }
            else if (highHit)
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

        public void TriggerGuardImpactFlash()
        {
            impactFlashColor = new Color(0.85f, 1.45f, 2.0f, 1f);
            impactFlashWeight = Mathf.Max(impactFlashWeight, 0.18f);
            hitRecoilVel = -Facing * 8f;
            hitRecoilAngle = Mathf.Clamp(hitRecoilAngle - Facing * 5f, -14f, 14f);
        }

        public void PlayMoveAnimation(MoveId move)
        {
            ResolveMoveClipNames(move, out string primary, out string fallback);
            float fade = (move == MoveId.Jab || SF4HeroCatalog.IsKickMove(move)) ? 0.05f : 0.07f;
            PlayNormalizedClip(primary, fade: fade, forceRestart: true, loop: false, fallback: fallback);
        }

        public void PlayVictoryAnimation()
        {
            PlayNormalizedClip("victory", fade: 0.14f, forceRestart: true, loop: false, fallback: "idle");
        }

        public void SyncLocomotionAnimation(int moveX, bool isVictory, bool isDefeated, float subframeTicks = 0f)
        {
            if (introPoseActive) return;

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
                if (KnockdownTicks <= 24)
                {
                    desiredLocomotionClip = "getup";
                    float u = Mathf.Clamp01((24f - KnockdownTicks + subframeTicks) / 24f);
                    DriveClipNormalized("getup", u * 0.95f, "idle");
                }
                else
                {
                    desiredLocomotionClip = "knockdown";
                    float fallSpan = Mathf.Max(18f, KnockdownInitialTicks - 24f);
                    float elapsed = Mathf.Max(0f, (KnockdownInitialTicks - KnockdownTicks) + subframeTicks);
                    DriveClipNormalized("knockdown", Mathf.Clamp01(elapsed / fallSpan) * 0.92f, "hit");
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
                else if (transform.position.y > 0.14f)
                {
                    desiredLocomotionClip = "juggle";
                    float velNorm = Mathf.Clamp01((6.0f - Velocity.y) / 12.0f);
                    DriveClipNormalized("knockdown", 0.16f + 0.28f * velNorm, "hit");
                }
                else
                {
                    string hKey = LastHitWasHigh ? "hit_head" : (LastHitWasLow ? "hit_low" : "hit");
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

            if (moveX != 0 && !IsCrouching)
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

            string restClip = (IsGuarding && GuardLockoutTicks == 0 && ParryWindowTicks > 0) ? "guard" : "idle";
            if (!string.Equals(desiredLocomotionClip, restClip, StringComparison.Ordinal))
            {
                desiredLocomotionClip = restClip;
                PlayNormalizedClip(restClip, fade: 0.12f, forceRestart: false, loop: true, fallback: "idle");
            }
        }

        private void DriveActiveMoveClip(float subframeTicks)
        {
            if (legacyAnim == null) return;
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
            else if (IsBeastForm && CurrentMove == MoveId.Ranged)
            {
                // Beast skill1 is 6.93s — slice cleanly over fast dart cast 0.06..0.24!
                float u = Mathf.Clamp01(elapsedTicks / totalTicks);
                targetSec = (0.06f + 0.18f * u) * naturalSec;
            }
            else
            {
                // Authentic 2-phase 1.0x SF4 martial-arts curve locking physical strike apex onto active onset!
                targetSec = ComputeSyncedAttackSeconds(resolved, naturalSec, elapsedTicks, data);
            }

            st.wrapMode = WrapMode.ClampForever;
            st.speed = 0f;
            st.time = Mathf.Clamp(targetSec, 0f, naturalSec * 0.995f);

            if (!string.Equals(activeClipName, resolved, StringComparison.Ordinal) || !legacyAnim.isPlaying)
            {
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClipName = resolved;
            }
            legacyAnim.Sample();
        }

        private float ComputeSyncedAttackSeconds(string clipName, float naturalSec, float elapsedTicks, MoveFrameData data)
        {
            float elapsedSec = elapsedTicks / 60f;
            float moveSec = Mathf.Max(0.28f, data.TotalDuration / 60f);
            bool isBigSpecial = data.isShadowSkill || data.isPhase2Ultimate;
            int firstSlice = Mathf.Max(1, data.active / Mathf.Max(1, data.hitCount));
            float targetApexSec = Mathf.Max(0.16f, (Mathf.Max(1, data.startup) + Mathf.Min(2.2f, firstSlice * 0.45f)) / 60f);

            float minLeadIn = 0f;
            if (Hero == HeroId.XuXiao && (data.move == MoveId.Finisher || data.move == MoveId.WeaponBack)) minLeadIn = 0.14f;
            else if (data.IsThrow) minLeadIn = 0.10f;

            float maxRate = isBigSpecial ? 1.18f : 1.08f;
            if (!clipTiming.TryGetValue(clipName, out ClipTimingMeta meta) || !meta.hasPeak ||
                meta.strikePeakSec <= 0.04f || meta.strikePeakSec >= naturalSec - 0.02f)
            {
                float rate = Mathf.Clamp(naturalSec / moveSec, 0.86f, maxRate);
                return Mathf.Min(naturalSec, minLeadIn + elapsedSec * rate);
            }

            float peakSec = meta.strikePeakSec;
            float targetEndSec = Mathf.Min(naturalSec, Mathf.Max(meta.followThroughEndSec, peakSec + 0.24f));
            float maxWindupRate = Mathf.Min(isBigSpecial ? 1.38f : 1.30f, maxRate + 0.24f);
            float minWindupRate = 0.86f;
            float maxTrimFrac = isBigSpecial ? 0.36f : (data.IsKick ? 0.36f : 0.34f);

            float leadInSec = minLeadIn;
            float windupRate = Mathf.Max(0.1f, peakSec - leadInSec) / targetApexSec;
            if (windupRate > maxWindupRate)
            {
                leadInSec = Mathf.Max(minLeadIn, Mathf.Min(peakSec * maxTrimFrac, peakSec - maxWindupRate * targetApexSec));
                windupRate = Mathf.Min(maxWindupRate, Mathf.Max(0.1f, peakSec - leadInSec) / targetApexSec);
            }
            else if (windupRate < minWindupRate)
            {
                windupRate = minWindupRate;
                leadInSec = Mathf.Max(minLeadIn, Mathf.Max(0f, peakSec - minWindupRate * targetApexSec));
            }

            if (elapsedSec <= targetApexSec)
            {
                return Mathf.Clamp(leadInSec + elapsedSec * windupRate, 0f, naturalSec);
            }

            float apexSample = Mathf.Min(naturalSec, leadInSec + targetApexSec * windupRate);
            float tailClipSec = Mathf.Max(0.12f, Mathf.Max(targetEndSec, apexSample + 0.22f) - apexSample);
            float tailSimSec = Mathf.Max(0.20f, moveSec - targetApexSec);
            float maxTailRate = isBigSpecial ? 1.24f : (data.hitCount > 1 ? 1.16f : 1.10f);
            float tailRate = Mathf.Clamp(tailClipSec / tailSimSec, 0.86f, maxTailRate);
            return Mathf.Clamp(apexSample + (elapsedSec - targetApexSec) * tailRate, 0f, naturalSec);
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
            if (!string.Equals(activeClipName, resolved, StringComparison.Ordinal) || !legacyAnim.isPlaying)
            {
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClipName = resolved;
            }
            legacyAnim.Sample();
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
                MoveId.LegionShadowForward => "skill1",
                MoveId.LegionShadowDown => "skill2",
                MoveId.MonkeyHeavenlyPillar => "monkey_climb_pillar",
                MoveId.EmperorTransform => "emperor_transition",
                MoveId.EmperorBeastLunge => "skill2",
                MoveId.EmperorBeastJump => "emperor_transition",
                MoveId.ShadowArt => Hero switch
                {
                    HeroId.WuYong => "shogun_fierce",
                    HeroId.LiuQuanwei => "emperor_transition",
                    HeroId.SunDeng => "monkey_climb_pillar",
                    _ => "skill2"
                },
                MoveId.Phase2Ultimate => Hero switch
                {
                    HeroId.WuYong => "shogun_fierce",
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
                MoveId.LegionShadowDown => "heavy",
                MoveId.MonkeyHeavenlyPillar => "ultimate",
                MoveId.EmperorTransform => "skill2",
                MoveId.EmperorBeastLunge => "weapon_forward",
                MoveId.EmperorBeastJump => "ultimate",
                MoveId.Ranged => "skill1",
                MoveId.ShadowArt => "skill2",
                MoveId.Phase2Ultimate => "skill2",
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

        public void ResetBladeSample()
        {
            hasPrevBladeSample = false;
            bladeTrail?.Clear();
        }

        private void OnDestroy()
        {
            bladeTrail?.Dispose();
            bladeTrail = null;
        }

        /// <summary>Returns the current world Y of the lowest physical boot sole marker (used by automated grounding verification).</summary>
        public float GetLowestSoleWorldY()
        {
            float low = float.MaxValue;
            if (soleLeftMarker != null) low = Mathf.Min(low, soleLeftMarker.position.y);
            if (soleRightMarker != null) low = Mathf.Min(low, soleRightMarker.position.y);
            if (low == float.MaxValue) low = transform.position.y;
            return low;
        }

        public void UpdateVisuals(float dt, float shadowWorldBlend, bool hitStopFrozen, float animTimeScale)
        {
            hitStopFrozenNow = hitStopFrozen;
            statePulseTime += dt;
            float baseYaw = Facing >= 0f ? 90f : -90f;
            transform.rotation = Quaternion.Euler(0f, baseYaw + facingYawOffsetDeg, 0f);

            // Grounded contact shadow disc glued flush to courtyard floor Y = 0.004
            if (contactShadowDisc != null && contactShadowDisc.gameObject.activeSelf)
            {
                float alt = Mathf.Max(0f, transform.position.y);
                contactShadowDisc.position = new Vector3(transform.position.x, 0.004f, transform.position.z);
                float sc = Mathf.Lerp(1.34f, 0.72f, Mathf.Clamp01(alt / 2.6f));
                contactShadowDisc.localScale = new Vector3(sc, sc, 1f);
            }

            // Only advance Unity's automatic Animation playback for looping locomotion clips (idle/walk/backstep/victory).
            // Combat attacks, stun, knockdown, jump, perch, and intro are driven explicitly for exact 1.0x sync!
            bool drivenExplicitly = introPoseActive
                || CurrentMove != MoveId.None
                || DarkIncarnationReviveTicks > 0
                || IaidoChargeTicks > 0
                || IsMonkeyPerched
                || KnockdownTicks > 0
                || StunTicks > 0
                || transform.position.y > 0.08f;

            currentAnimSpeed = (hitStopFrozen || drivenExplicitly) ? 0f : Mathf.Clamp(animTimeScale, 0.05f, 1.35f);
            if (legacyAnim != null && !string.IsNullOrEmpty(activeClipName))
            {
                AnimationState st = legacyAnim[activeClipName];
                if (st != null)
                {
                    st.speed = currentAnimSpeed;
                }
            }

            if (hitStopFrozen)
            {
                tremorPhase += dt * 155f;
            }
            else
            {
                tremorPhase = 0f;
                float springForce = -hitRecoilAngle * 145f - hitRecoilVel * 15f;
                hitRecoilVel += springForce * dt;
                hitRecoilAngle += hitRecoilVel * dt;
                if (Mathf.Abs(hitRecoilAngle) < 0.05f && Mathf.Abs(hitRecoilVel) < 0.05f)
                {
                    hitRecoilAngle = 0f;
                    hitRecoilVel = 0f;
                }
            }

            float targetCrouch = (!introPoseActive && IsCrouching && CurrentMove == MoveId.None) ? 1f : 0f;
            crouchBlend = Mathf.MoveTowards(crouchBlend, targetCrouch, dt * 14f);

            impactFlashWeight = Mathf.MoveTowards(impactFlashWeight, 0f, dt * 6.0f);

            // SF4 Signature Visual State Signals: Pure Crisp Fresnel Silhouette Rim (ZERO full-body paint washout!)
            // Hero sculpted dark-gold/obsidian/crimson armor stays 100% rich in center while edges gleam platinum / crimson-gold / shadow!
            bool hyperArmorNow = IsHyperArmored;
            MoveFrameData curData = CurrentMove != MoveId.None
                ? SF4HeroCatalog.FrameData(Hero, CurrentMove, IsBeastForm, MoveChargeTicks)
                : default;
            bool unblockableGlowNow = (CurrentMove != MoveId.None && curData.breaksBlock && MoveAge < curData.startup + curData.active)
                || (Hero == HeroId.WuYong && IaidoChargeTicks >= 16);
            bool shadowEmpowerNow = SF4HeroCatalog.IsShadowMove(CurrentMove) || IsBeastForm || ShadowEmpowerTicks > 0 || MonkeyAuraTicks > 0;
            float pulse = 0.5f + 0.5f * Mathf.Sin(statePulseTime * 22f);

            float effectiveFlash = impactFlashWeight;
            Color effectiveFlashCol = impactFlashColor;
            Color rim = SF4HeroCatalog.SignatureHdrColor(Hero);
            float rimIntensity = 0.20f;

            if (hyperArmorNow)
            {
                // Subtle platinum metallic edge sheen ONLY (never washes armor into chalky grey!)
                effectiveFlash = Mathf.Max(effectiveFlash, 0.08f + 0.05f * pulse);
                if (impactFlashWeight < 0.25f) effectiveFlashCol = new Color(1.65f, 1.85f, 2.15f, 1f);
                rim = new Color(2.45f, 2.85f, 3.45f, 1f);
                rimIntensity = 1.60f + 0.30f * pulse;
            }
            else if (unblockableGlowNow)
            {
                // Crisp fiery crimson-gold rim edge ONLY (never paints hero solid orange-red!)
                effectiveFlash = Mathf.Max(effectiveFlash, 0.06f + 0.04f * pulse);
                if (impactFlashWeight < 0.25f) effectiveFlashCol = new Color(2.40f, 0.95f, 0.28f, 1f);
                rim = new Color(3.60f, 1.15f, 0.26f, 1f);
                rimIntensity = 1.45f + 0.28f * pulse;
            }
            else if (shadowEmpowerNow)
            {
                rimIntensity = IsBeastForm ? 1.15f : 0.92f;
            }

            float effectiveShadow = Mathf.Max(shadowWorldBlend, IsBeastForm ? 0.44f : (ShadowEmpowerTicks > 0 || MonkeyAuraTicks > 0 ? 0.28f : 0f));
            if (mpb == null) mpb = new MaterialPropertyBlock();
            mpb.SetFloat(ImpactFlashProp, effectiveFlash);
            mpb.SetColor(ImpactFlashColorProp, effectiveFlashCol);
            mpb.SetFloat(ShadowBlendProp, effectiveShadow);
            mpb.SetColor(RimColorProp, rim);
            mpb.SetFloat(RimIntensityProp, rimIntensity);
            for (int i = 0; i < heroRenderers.Count; i++)
            {
                if (heroRenderers[i] != null) heroRenderers[i].SetPropertyBlock(mpb);
            }

            // Live Dynamic 3D Weapon Blade Ribbon Trail sampled directly from real weapon base/tip bones!
            if (bladeTrail != null)
            {
                bool emitWeaponTrail = !introPoseActive
                    && CurrentMove != MoveId.None
                    && !curData.IsKick && !curData.IsRoll && !curData.IsDash && !curData.IsThrow
                    && CurrentMove != MoveId.Ranged
                    && MoveAge >= Mathf.Max(1, curData.startup - 3)
                    && MoveAge <= curData.startup + curData.active + 5;

                if (emitWeaponTrail && !hitStopFrozen)
                {
                    Color trailCol;
                    float trailLife;
                    if (curData.isShadowSkill || curData.isPhase2Ultimate || ShadowEmpowerTicks > 0 || IsBeastForm)
                    {
                        trailCol = SF4HeroCatalog.SignatureHdrColor(Hero) * 1.85f;
                        trailLife = 0.26f;
                    }
                    else if (curData.breaksBlock || CurrentMove == MoveId.Heavy || CurrentMove == MoveId.Finisher || MoveChargeTicks >= 18)
                    {
                        trailCol = new Color(3.60f, 0.52f, 0.12f, 1f);
                        trailLife = 0.24f;
                    }
                    else
                    {
                        trailCol = Color.Lerp(new Color(1.05f, 2.25f, 3.55f, 1f), SF4HeroCatalog.SignatureHdrColor(Hero) * 1.50f, 0.55f);
                        trailLife = 0.22f;
                    }
                    bladeTrail.SetStyle(trailCol, trailLife);
                    SampleLiveBladeTip(out Vector3 bPos, out Vector3 tPos);
                    bladeTrail.PushSegment(bPos, tPos);
                }

                bladeTrail.StepAndRebuild(hitStopFrozen ? dt * 0.12f : dt);
            }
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

        private void LateUpdate()
        {
            ApplyPostAnimationPoseImmediate();
        }

        /// <summary>
        /// Applies rig sanitization, pelvis drift clamp, mounted saddle straddle, crouch tuck, recoil,
        /// hit-stop tremor, AND per-frame boot-sole floor-penetration grounding.
        /// Public so headless batchmode gameplay tests can evaluate exact post-LateUpdate bone positions synchronously!
        /// </summary>
        public void ApplyPostAnimationPoseImmediate()
        {
            if (modelRoot == null || !modelRoot.gameObject.activeInHierarchy) return;

            // 1. Sanitize corrupted scapular offsets & Xu Xiao neutral biceps twist (matching Swift sanitizeRigPose)
            if (scapularLeftBone != null && Vector3.Distance(scapularLeftBone.localPosition, scapularLeftRestPos) > 0.12f)
                scapularLeftBone.localPosition = scapularLeftRestPos;
            if (scapularRightBone != null && Vector3.Distance(scapularRightBone.localPosition, scapularRightRestPos) > 0.12f)
                scapularRightBone.localPosition = scapularRightRestPos;
            if (Hero == HeroId.XuXiao && bicepsTwistRightBone != null &&
                (CurrentMove == MoveId.None || CurrentMove == MoveId.Ranged) && !introPoseActive)
            {
                bicepsTwistRightBone.localRotation = Quaternion.Slerp(bicepsTwistRightBone.localRotation, bicepsTwistRightRestRot, 0.55f);
            }

            // 2. Clamp baked pelvis root-slide Z drift & jump double-elevation
            if (pelvisBone != null)
            {
                Vector3 lp = pelvisBone.localPosition;
                bool allowFreeZ = CurrentMove == MoveId.RollForward || CurrentMove == MoveId.RollBack
                    || CurrentMove == MoveId.DashForward || CurrentMove == MoveId.DashBack;
                if (!allowFreeZ)
                {
                    float dz = lp.z - pelvisRestLocalPos.z;
                    float zCap = introPoseActive ? 0.08f : 0.10f;
                    lp.z = pelvisRestLocalPos.z + Mathf.Clamp(dz, -zCap, zCap);
                }
                if ((transform.position.y > 0.08f && CurrentMove == MoveId.None) || introRiderWeight > 0.01f)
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

            // 4. Manual Crouch upper-body tuck so ducking highs/projectiles is unmistakable
            if (crouchBlend > 0.01f)
            {
                Vector3 pitchAxis = new Vector3(0f, 0f, Facing >= 0f ? -1f : 1f);
                if (spineBone != null) ApplyWorldDeltaRotation(spineBone, 24f * crouchBlend, pitchAxis);
                if (chestBone != null) ApplyWorldDeltaRotation(chestBone, 12f * crouchBlend, pitchAxis);
                if (headBone != null) ApplyWorldDeltaRotation(headBone, -20f * crouchBlend, pitchAxis);
            }

            // 5. Additive non-accumulating hit recoil
            if (Mathf.Abs(hitRecoilAngle) > 0.08f)
            {
                if (spineBone != null) spineBone.localRotation *= Quaternion.Euler(hitRecoilAngle * 0.55f, 0f, 0f);
                if (headBone != null) headBone.localRotation *= Quaternion.Euler(hitRecoilAngle * 0.40f, 0f, 0f);
            }

            // 6. Per-frame Boot-Sole Ground-Clamp & Floor-Penetration Guard + Hit-Stop Tremor!
            float tremorX = hitStopFrozenNow ? Mathf.Sin(tremorPhase) * (StunTicks > 0 ? 0.024f : 0.008f) : 0f;
            Vector3 mPos = new Vector3(tremorX, groundModelBaseY, 0f);
            modelRoot.localPosition = mPos;

            if (introPoseActive && introRiderWeight > 0.01f)
            {
                // Mounted astride warhorse saddle: keep saddle-straddle elevation intact!
                return;
            }

            if (transform.position.y <= 0.04f && !IsMonkeyPerched)
            {
                float lowSoleY = GetLowestSoleWorldY();
                bool isLeapingOrDown = KnockdownTicks > 0
                    || CurrentMove == MoveId.RollForward || CurrentMove == MoveId.RollBack
                    || CurrentMove == MoveId.ThrowForward || CurrentMove == MoveId.ThrowBack
                    || CurrentMove == MoveId.KickUp || CurrentMove == MoveId.MonkeyAscensionPlunge
                    || CurrentMove == MoveId.MonkeyHeavenlyPillar || CurrentMove == MoveId.EmperorBeastJump
                    || (Hero == HeroId.SunDeng && (CurrentMove == MoveId.Heavy || CurrentMove == MoveId.WeaponBack || CurrentMove == MoveId.Phase2Ultimate))
                    || (IsBeastForm && (CurrentMove == MoveId.KickForward || CurrentMove == MoveId.WeaponUp || CurrentMove == MoveId.Phase2Ultimate));

                if (!isLeapingOrDown && !introPoseActive)
                {
                    float deltaY = Mathf.Clamp(0.002f - lowSoleY, -0.22f, 0.55f);
                    mPos.y += deltaY - 0.16f * crouchBlend;
                    modelRoot.localPosition = mPos;
                }
                else if (lowSoleY < 0.002f)
                {
                    // Floor-penetration-only guard: lifts buried soles/limbs cleanly onto Y=+0.002m without pulling airborne leaps down!
                    mPos.y += Mathf.Min(0.85f, 0.002f - lowSoleY);
                    modelRoot.localPosition = mPos;
                }

                // Extra safety guard on pelvis & head during knockdown / getup / roll so body NEVER clips underground!
                if (pelvisBone != null && pelvisBone.position.y < 0.14f)
                {
                    mPos.y += Mathf.Min(0.65f, 0.14f - pelvisBone.position.y);
                    modelRoot.localPosition = mPos;
                }
                if (headBone != null && headBone.position.y < 0.16f)
                {
                    mPos.y += Mathf.Min(0.65f, 0.16f - headBone.position.y);
                    modelRoot.localPosition = mPos;
                }
            }
        }

        private void ApplyMountedStraddlePose(float w)
        {
            // Calibrated for real 39-bone sculpted warhorse (`DuelProp_LegionWarhorse.glb`) & Xu Xiao's idle stance:
            // Xu Xiao's idle has left leg forward (~22°) and right leg back (~16°); compensate asymmetrically so BOTH
            // thighs straddle the crimson saddle flaps symmetrically (±28° splay, zero shoulder clip) and BOTH boots sit in the gold stirrups!
            float fSign = Facing >= 0f ? 1f : -1f;
            Vector3 pitchAxis = new Vector3(0f, 0f, -fSign);
            Vector3 splayAxis = new Vector3(fSign, 0f, 0f);
            if (thighLeftBone != null)
            {
                ApplyWorldDeltaRotation(thighLeftBone, -20.0f * w, pitchAxis);
                ApplyWorldDeltaRotation(thighLeftBone, -28.0f * w, splayAxis);
            }
            if (kneeLeftBone != null)
            {
                ApplyWorldDeltaRotation(kneeLeftBone, 54.0f * w, pitchAxis);
            }
            if (thighRightBone != null)
            {
                ApplyWorldDeltaRotation(thighRightBone, -48.0f * w, pitchAxis);
                ApplyWorldDeltaRotation(thighRightBone, 28.0f * w, splayAxis);
            }
            if (kneeRightBone != null)
            {
                ApplyWorldDeltaRotation(kneeRightBone, 56.0f * w, pitchAxis);
            }
        }

        private static void ApplyWorldDeltaRotation(Transform bone, float angleDeg, Vector3 worldAxis)
        {
            if (bone == null || Mathf.Abs(angleDeg) < 0.05f || worldAxis.sqrMagnitude < 1e-5f) return;
            Quaternion qDelta = Quaternion.AngleAxis(angleDeg, worldAxis.normalized);
            bone.rotation = qDelta * bone.rotation;
        }

        private void BuildContactShadowDisc()
        {
            if (contactShadowDisc != null) return;
            var disc = GameObject.CreatePrimitive(PrimitiveType.Quad);
            disc.name = $"SF4_ContactShadow_{SideIndex}";
            var col = disc.GetComponent<Collider>();
            if (col != null)
            {
                if (Application.isPlaying) Destroy(col);
                else DestroyImmediate(col);
            }
            disc.transform.SetParent(transform.parent != null ? transform.parent : transform, false);
            disc.transform.rotation = Quaternion.Euler(90f, 0f, 0f);
            disc.transform.localScale = new Vector3(1.38f, 1.38f, 1f);

            var mr = disc.GetComponent<MeshRenderer>();
            Shader sh = Shader.Find("BladeRift/URP/SF4_ContactShadow");
            if (mr != null && sh != null)
            {
                mr.sharedMaterial = new Material(sh);
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
            }
            else if (mr != null)
            {
                disc.SetActive(false);
            }
            contactShadowDisc = disc.transform;
        }

        private void RefreshActiveRenderersAndSockets(GameObject activeGo)
        {
            heroRenderers.Clear();
            foreach (Renderer r in activeGo.GetComponentsInChildren<Renderer>(true))
            {
                heroRenderers.Add(r);
                if (r is SkinnedMeshRenderer smr) smr.updateWhenOffscreen = true;
            }
            pelvisBone = null;
            scapularLeftBone = null;
            scapularRightBone = null;
            bicepsTwistRightBone = null;
            spineBone = null;
            chestBone = null;
            headBone = null;
            handLeftBone = null;
            upperArmRightBone = null;
            forearmRightBone = null;
            thighLeftBone = null;
            kneeLeftBone = null;
            thighRightBone = null;
            kneeRightBone = null;
            weaponBaseBone = null;
            weaponBaseMarker = null;
            weaponTipMarker = null;
            footRightBone = null;
            footLeftBone = null;
            soleLeftMarker = null;
            soleRightMarker = null;
            BindSkeletonSockets(activeGo.transform, savedRigMeta);
        }

        private void CaptureRestPoseAndSoleMarkers(Transform root)
        {
            if (pelvisBone != null) pelvisRestLocalPos = pelvisBone.localPosition;
            if (scapularLeftBone != null) scapularLeftRestPos = scapularLeftBone.localPosition;
            if (scapularRightBone != null) scapularRightRestPos = scapularRightBone.localPosition;
            if (bicepsTwistRightBone != null) bicepsTwistRightRestRot = bicepsTwistRightBone.localRotation;

            soleLeftMarker = EnsureSoleMarker(footLeftBone, root, "SF4_Sole_L");
            soleRightMarker = EnsureSoleMarker(footRightBone, root, "SF4_Sole_R");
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
            string requestedBone = IsBeastForm
                ? "f_main4_m_r"
                : (rigMeta != null && !string.IsNullOrWhiteSpace(rigMeta.bladeBone)
                    ? rigMeta.bladeBone.ToLowerInvariant()
                    : "");

            foreach (Transform t in root.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (pelvisBone == null && (n == "pelvis" || n == "hips")) pelvisBone = t;
                if (scapularLeftBone == null && n == "scapular_l") scapularLeftBone = t;
                if (scapularRightBone == null && n == "scapular_r") scapularRightBone = t;
                if (bicepsTwistRightBone == null && n == "biceps_twist_r") bicepsTwistRightBone = t;
                if (spineBone == null && (n == "stomach" || n == "spine" || n == "spine1")) spineBone = t;
                if (chestBone == null && (n == "chest" || n == "spine2")) chestBone = t;
                if (headBone == null && n == "head") headBone = t;
                if (handLeftBone == null && (n == "hand_l" || n == "hand.l" || n == "lefthand")) handLeftBone = t;
                if (upperArmRightBone == null && (n == "upperarm_r" || n == "biceps_r" || n == "arm_r" || n == "rightarm")) upperArmRightBone = t;
                if (forearmRightBone == null && (n == "forearm_r" || n == "lowerarm_r" || n == "rightforearm")) forearmRightBone = t;
                if (thighLeftBone == null && (n == "thigh_l" || n == "upleg_l" || n == "leftupleg")) thighLeftBone = t;
                if (kneeLeftBone == null && (n == "calf_l" || n == "shin_l" || n == "knee_l" || n == "leg_l" || n == "leftleg")) kneeLeftBone = t;
                if (thighRightBone == null && (n == "thigh_r" || n == "upleg_r" || n == "rightupleg")) thighRightBone = t;
                if (kneeRightBone == null && (n == "calf_r" || n == "shin_r" || n == "knee_r" || n == "leg_r" || n == "rightleg")) kneeRightBone = t;
                if (footRightBone == null && (n == "foot_r" || n == "foot.r" || n == "rightfoot")) footRightBone = t;
                if (footLeftBone == null && (n == "foot_l" || n == "foot.l" || n == "leftfoot")) footLeftBone = t;
                if (!string.IsNullOrEmpty(requestedBone) && n == requestedBone) weaponBaseBone = t;
                if (weaponBaseBone == null && (n == "weapon_r" || n == "weapon_socket_r" || n == "hand_r" || n == "hand.r" || n == "righthand")) weaponBaseBone = t;
            }
            if (spineBone == null) spineBone = chestBone;

            if (weaponBaseBone != null)
            {
                Transform existingBase = weaponBaseBone.Find("SF4_BladeBaseMarker");
                Transform existingTip = weaponBaseBone.Find("SF4_BladeTipMarker");
                if (existingBase != null && existingTip != null)
                {
                    weaponBaseMarker = existingBase;
                    weaponTipMarker = existingTip;
                    return;
                }

                var baseMarker = new GameObject("SF4_BladeBaseMarker").transform;
                baseMarker.SetParent(weaponBaseBone, false);
                var tipMarker = new GameObject("SF4_BladeTipMarker").transform;
                tipMarker.SetParent(weaponBaseBone, false);

                if (rigMeta != null && rigMeta.bladeBaseOffset != null && rigMeta.bladeBaseOffset.Length == 3 &&
                    rigMeta.bladeTipOffset != null && rigMeta.bladeTipOffset.Length == 3 && !IsBeastForm)
                {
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
                        _ => IsBeastForm ? 0.38f : 0.28f
                    };
                    baseMarker.localPosition = Vector3.zero;
                    tipMarker.localPosition = Hero == HeroId.LiuQuanwei ? new Vector3(0f, -len, 0f) : new Vector3(0f, 0f, -len);
                }
                weaponBaseMarker = baseMarker;
                weaponTipMarker = tipMarker;
            }
        }
    }
}
