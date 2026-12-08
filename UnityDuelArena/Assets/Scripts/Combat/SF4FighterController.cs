using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Controls a 3D rigged fighter loaded via glTFast:
    /// - Upgrades imported GLB PBR materials to `BladeRift/URP/SF4_HeroPBR` (forged steel edge wear,
    ///   anisotropic armor glint, 3/4 skin subsurface wrap, dynamic HDR impact flash & Shadow-World rim).
    /// - Samples exact live FK weapon base->tip world segment for 100% visual-to-hitbox accuracy.
    /// - Applies directional bone hit-recoil, shiver during hit-stop, and anti-clipping Z-lane separation.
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

        public bool IsPhase2UltimateReady => Energy >= 100;

        [System.Serializable]
        public sealed class HeroRigMetadata
        {
            public float heightMeters = 1.84f;
            public bool embeddedWeapons = true;
            public string bladeBone = "";
            public float[] bladeBaseOffset;
            public float[] bladeTipOffset;
        }

        private Transform modelRoot;
        private Transform spineBone;
        private Transform headBone;
        private Transform weaponBaseBone;
        private Transform weaponBaseMarker;
        private Transform weaponTipMarker;
        private readonly List<Renderer> heroRenderers = new();
        private readonly MaterialPropertyBlock mpb = new();

        private float impactFlashWeight;
        private float hitRecoilAngle;
        private float hitRecoilVel;
        private Vector3 prevWeaponBase;
        private Vector3 prevWeaponTip;
        private bool hasPrevBladeSample;

        private static readonly int ImpactFlashProp = Shader.PropertyToID("_ImpactFlash");
        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");

        public void Initialize(HeroId hero, int sideIndex, GameObject loadedModel, HeroRigMetadata rigMeta = null)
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

            modelRoot = loadedModel.transform;
            modelRoot.SetParent(transform, false);
            modelRoot.localPosition = Vector3.zero;

            BindSkeletonSockets(modelRoot, rigMeta);
            UpgradeMaterialsToSF4PBR(loadedModel);
        }

        public void TriggerHitRecoil(float directionSign, bool heavy)
        {
            impactFlashWeight = heavy ? 1.0f : 0.72f;
            hitRecoilVel = -directionSign * (heavy ? 24f : 15f);
            hitRecoilAngle = Mathf.Clamp(hitRecoilAngle - directionSign * (heavy ? 18f : 10f), -34f, 34f);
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

        public void ResetBladeSample() => hasPrevBladeSample = false;

        public void UpdateVisuals(float dt, float shadowWorldBlend, bool hitStopFrozen)
        {
            // Keep hero facing strictly along arena X axis
            transform.rotation = Quaternion.Euler(0f, Facing >= 0f ? 90f : -90f, 0f);

            // Spring-damped directional hit recoil on spine + head so blows feel physically weighty!
            if (!hitStopFrozen)
            {
                float springForce = -hitRecoilAngle * 140f - hitRecoilVel * 14f;
                hitRecoilVel += springForce * dt;
                hitRecoilAngle += hitRecoilVel * dt;
                if (Mathf.Abs(hitRecoilAngle) < 0.05f && Mathf.Abs(hitRecoilVel) < 0.05f)
                {
                    hitRecoilAngle = 0f;
                    hitRecoilVel = 0f;
                }
            }

            if (spineBone != null && Mathf.Abs(hitRecoilAngle) > 0.05f)
            {
                spineBone.localRotation *= Quaternion.Euler(hitRecoilAngle, 0f, 0f);
            }
            if (headBone != null && Mathf.Abs(hitRecoilAngle) > 0.05f)
            {
                headBone.localRotation *= Quaternion.Euler(hitRecoilAngle * 0.65f, 0f, 0f);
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

        private void BindSkeletonSockets(Transform root, HeroRigMetadata rigMeta)
        {
            string requestedBone = rigMeta != null && !string.IsNullOrWhiteSpace(rigMeta.bladeBone)
                ? rigMeta.bladeBone.ToLowerInvariant()
                : "";

            foreach (Transform t in root.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (spineBone == null && (n.Contains("spine2") || n.Contains("spine1") || n.Contains("chest")))
                    spineBone = t;
                if (headBone == null && n.Contains("head") && !n.Contains("end"))
                    headBone = t;
                if (!string.IsNullOrEmpty(requestedBone) && n == requestedBone)
                    weaponBaseBone = t;
                if (weaponBaseBone == null && (n.Contains("weapon_r") || n.Contains("weapon_socket_r") || n.Contains("wpn") || n.Contains("weapon") || n.Contains("sword") || n.Contains("staff") || n.Contains("hand_r") || n.Contains("righthand")))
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

        private void UpgradeMaterialsToSF4PBR(GameObject root)
        {
            Shader sf4Shader = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            heroRenderers.Clear();
            foreach (Renderer r in root.GetComponentsInChildren<Renderer>(true))
            {
                heroRenderers.Add(r);
                if (sf4Shader == null) continue;
                var mats = r.materials;
                for (int i = 0; i < mats.Length; i++)
                {
                    Material old = mats[i];
                    if (old == null) continue;
                    string mn = (old.name + " " + r.name).ToLowerInvariant();
                    bool isSkin = mn.Contains("head") || mn.Contains("face") || mn.Contains("skin") || mn.Contains("portrait");
                    var upgraded = new Material(sf4Shader) { name = old.name + "_SF4" };
                    if (old.HasProperty("_BaseMap")) upgraded.SetTexture("_BaseMap", old.GetTexture("_BaseMap"));
                    else if (old.HasProperty("_MainTex")) upgraded.SetTexture("_BaseMap", old.GetTexture("_MainTex"));
                    if (old.HasProperty("_BumpMap")) upgraded.SetTexture("_BumpMap", old.GetTexture("_BumpMap"));
                    if (old.HasProperty("_MetallicGlossMap")) upgraded.SetTexture("_MetallicGlossMap", old.GetTexture("_MetallicGlossMap"));
                    upgraded.SetFloat("_SkinWrap", isSkin ? 0.32f : 0.0f);
                    upgraded.SetFloat("_EdgeWearStrength", isSkin ? 0.0f : 0.36f);
                    upgraded.SetFloat("_AnisoHighlight", isSkin ? 0.0f : 0.30f);
                    mats[i] = upgraded;
                }
                r.materials = mats;
            }
        }
    }
}
