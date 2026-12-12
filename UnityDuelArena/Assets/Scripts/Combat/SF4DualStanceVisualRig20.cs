using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    public sealed class SF4DualStanceVisualRig20
    {
        private readonly int sideIndex;
        private GameObject rootAnchor, rightHandMount, leftHandMount, chestCrestMount, stagePuppetRoot, morphBurstRing;
        private GameObject peiShieldGroup, peiGuardFlashDisc, peiHammerGroup;
        private GameObject qingniOpenUmbrellaGroup, qingniFoldedRapierGroup;
        private GameObject xiaoDualHookLeft, xiaoDualHookRight, xiaoChainTetherBar;
        private GameObject moSpoolGroupLeft, moSpoolGroupRight, coreStanceAGroup, coreStanceBGroup;
        private Transform puppetLeftArmPivot, puppetRightArmPivot, puppetFloorSeal;
        private readonly List<Material> ownedMaterials = new List<Material>();
        private Material crestSharedMat, morphBurstMat;
        private MaterialPropertyBlock bodyPropBlock;
        private Warrior20Archetype lastArchetype = (Warrior20Archetype)255;
        private int lastStance = -1, morphBurstTicks;
        private float spinAngleDeg;

        public bool IsPeiShieldVisible => peiShieldGroup != null && peiShieldGroup.activeSelf;
        public bool IsPeiHammerVisible => peiHammerGroup != null && peiHammerGroup.activeSelf;
        public bool IsStagePuppetVisible => stagePuppetRoot != null && stagePuppetRoot.activeSelf;

        public SF4DualStanceVisualRig20(int sideIdx) { sideIndex = Mathf.Clamp(sideIdx, 0, 1); }
        private static void SafeDestroy(Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Object.Destroy(obj);
            else Object.DestroyImmediate(obj);
        }
        
        public void EnsureBuilt(SF4FighterController fighter)
        {
            if (fighter == null || rootAnchor != null) return;
            bodyPropBlock = new MaterialPropertyBlock();
            rootAnchor = new GameObject($"BR20_VisualRig_P{sideIndex + 1}");
            rootAnchor.transform.SetParent(fighter.transform, false);
            Transform rParent = fighter.RightWeaponTransform != null ? fighter.RightWeaponTransform : fighter.ChestTransform;
            Transform lParent = fighter.LeftHandTransform != null ? fighter.LeftHandTransform : fighter.ChestTransform;
            Transform cParent = fighter.ChestTransform != null ? fighter.ChestTransform : fighter.transform;
            rightHandMount = CreateMount("BR20_RightMount", rParent);
            leftHandMount = CreateMount("BR20_LeftMount", lParent);
            chestCrestMount = CreateMount("BR20_ChestMount", cParent);
            crestSharedMat = CreateMat(new Color(0.92f, 0.75f, 0.36f), new Color(0.55f, 0.38f, 0.10f), 0.88f, 0.78f);
            morphBurstMat = CreateMat(new Color(0.98f, 0.78f, 0.32f), new Color(0.96f, 0.48f, 0.16f), 0.50f, 0.85f);

            GameObject halo = CreatePart("BackHalo", PrimitiveType.Cylinder, chestCrestMount.transform, new Vector3(0f, 0.12f, -0.18f), new Vector3(90f, 0f, 0f), new Vector3(0.34f, 0.008f, 0.34f), crestSharedMat);
            CreatePart("BackCore", PrimitiveType.Cube, halo.transform, Vector3.zero, new Vector3(0f, 45f, 0f), new Vector3(0.42f, 1.4f, 0.42f), crestSharedMat);
            morphBurstRing = CreatePart("MorphBurst", PrimitiveType.Cylinder, fighter.transform, new Vector3(0f, 0.92f, 0f), Vector3.zero, new Vector3(0.6f, 0.02f, 0.6f), morphBurstMat);
            morphBurstRing.SetActive(false);

            Material iron = CreateMat(new Color(0.11f, 0.12f, 0.15f), new Color(0.03f, 0.03f, 0.05f), 0.92f, 0.65f);
            Material gold = CreateMat(new Color(0.90f, 0.74f, 0.34f), new Color(0.45f, 0.32f, 0.08f), 0.95f, 0.82f);
            Material cinnabar = CreateMat(new Color(0.88f, 0.20f, 0.15f), new Color(0.75f, 0.16f, 0.08f), 0.78f, 0.74f);
            Material barrier = CreateMat(new Color(1f, 0.86f, 0.38f), new Color(1f, 0.72f, 0.20f), 0.50f, 0.90f);

            peiShieldGroup = CreateMount("Pei_Shield", leftHandMount.transform);
            CreatePart("Plate", PrimitiveType.Cube, peiShieldGroup.transform, new Vector3(0.06f, 0.02f, 0.08f), new Vector3(8f, 12f, 0f), new Vector3(0.44f, 0.68f, 0.055f), iron);
            CreatePart("TrimV", PrimitiveType.Cube, peiShieldGroup.transform, new Vector3(0.06f, 0.02f, 0.095f), new Vector3(8f, 12f, 0f), new Vector3(0.07f, 0.72f, 0.065f), gold);
            CreatePart("Boss", PrimitiveType.Sphere, peiShieldGroup.transform, new Vector3(0.06f, 0.06f, 0.12f), Vector3.zero, new Vector3(0.16f, 0.16f, 0.10f), gold);
            peiGuardFlashDisc = CreatePart("GP", PrimitiveType.Cylinder, peiShieldGroup.transform, new Vector3(0.08f, 0.04f, 0.16f), new Vector3(90f, 0f, 0f), new Vector3(0.78f, 0.012f, 0.78f), barrier);
            peiGuardFlashDisc.SetActive(false); peiShieldGroup.SetActive(false);

            peiHammerGroup = CreateMount("Pei_Hammer", rightHandMount.transform);
            CreatePart("Shaft", PrimitiveType.Cylinder, peiHammerGroup.transform, new Vector3(0f, 0.34f, 0f), Vector3.zero, new Vector3(0.042f, 0.46f, 0.042f), iron);
            CreatePart("Head", PrimitiveType.Cube, peiHammerGroup.transform, new Vector3(0f, 0.74f, 0f), Vector3.zero, new Vector3(0.26f, 0.22f, 0.42f), iron);
            CreatePart("Band", PrimitiveType.Cube, peiHammerGroup.transform, new Vector3(0f, 0.74f, 0f), Vector3.zero, new Vector3(0.28f, 0.10f, 0.45f), cinnabar);
            peiHammerGroup.SetActive(false);

            Material silk = CreateMat(new Color(0.78f, 0.14f, 0.22f), new Color(0.38f, 0.06f, 0.10f), 0.35f, 0.62f);
            Material silver = CreateMat(new Color(0.88f, 0.93f, 0.98f), new Color(0.30f, 0.44f, 0.62f), 0.96f, 0.90f);
            qingniOpenUmbrellaGroup = CreateMount("Qingni_Umbrella", rightHandMount.transform);
            CreatePart("Pole", PrimitiveType.Cylinder, qingniOpenUmbrellaGroup.transform, new Vector3(0f, 0.36f, 0f), Vector3.zero, new Vector3(0.028f, 0.42f, 0.028f), gold);
            CreatePart("Canopy", PrimitiveType.Cylinder, qingniOpenUmbrellaGroup.transform, new Vector3(0f, 0.72f, 0f), Vector3.zero, new Vector3(0.86f, 0.022f, 0.86f), silk);
            CreatePart("Crown", PrimitiveType.Cylinder, qingniOpenUmbrellaGroup.transform, new Vector3(0f, 0.76f, 0f), Vector3.zero, new Vector3(0.46f, 0.028f, 0.46f), gold);
            for (int r = 0; r < 4; r++) CreatePart($"Rib{r}", PrimitiveType.Cube, qingniOpenUmbrellaGroup.transform, new Vector3(0f, 0.73f, 0f), new Vector3(0f, r * 45f, 0f), new Vector3(0.96f, 0.015f, 0.032f), silver);
            qingniOpenUmbrellaGroup.SetActive(false);

            qingniFoldedRapierGroup = CreateMount("Qingni_Rapier", rightHandMount.transform);
            CreatePart("Bell", PrimitiveType.Cylinder, qingniFoldedRapierGroup.transform, new Vector3(0f, 0.14f, 0f), Vector3.zero, new Vector3(0.14f, 0.024f, 0.14f), gold);
            CreatePart("Tip", PrimitiveType.Cylinder, qingniFoldedRapierGroup.transform, new Vector3(0f, 0.66f, 0f), Vector3.zero, new Vector3(0.024f, 0.38f, 0.024f), silver);
            qingniFoldedRapierGroup.SetActive(false);

            Material jade = CreateMat(new Color(0.24f, 0.88f, 0.76f), new Color(0.10f, 0.48f, 0.40f), 0.90f, 0.85f);
            xiaoDualHookLeft = BuildHook("HookL", leftHandMount.transform, jade, iron);
            xiaoDualHookRight = BuildHook("HookR", rightHandMount.transform, jade, iron);
            xiaoChainTetherBar = CreatePart("Chain", PrimitiveType.Cylinder, rootAnchor.transform, new Vector3(0f, 1f, 0f), Vector3.zero, new Vector3(0.024f, 0.35f, 0.024f), cinnabar);
            xiaoDualHookLeft.SetActive(false); xiaoDualHookRight.SetActive(false); xiaoChainTetherBar.SetActive(false);

            Material cyan = CreateMat(new Color(0.32f, 0.90f, 0.98f), new Color(0.14f, 0.54f, 0.66f), 0.78f, 0.88f);
            Material wood = CreateMat(new Color(0.28f, 0.16f, 0.10f), new Color(0.06f, 0.03f, 0.01f), 0.35f, 0.55f);
            Material bronze = CreateMat(new Color(0.82f, 0.64f, 0.28f), new Color(0.36f, 0.24f, 0.06f), 0.90f, 0.76f);
            moSpoolGroupLeft = CreateMount("SpoolL", leftHandMount.transform);
            CreatePart("RingL", PrimitiveType.Cylinder, moSpoolGroupLeft.transform, Vector3.zero, Vector3.zero, new Vector3(0.18f, 0.018f, 0.18f), cyan);
            moSpoolGroupLeft.SetActive(false);
            moSpoolGroupRight = CreateMount("SpoolR", rightHandMount.transform);
            CreatePart("RingR", PrimitiveType.Cylinder, moSpoolGroupRight.transform, Vector3.zero, Vector3.zero, new Vector3(0.18f, 0.018f, 0.18f), cyan);
            moSpoolGroupRight.SetActive(false);

            stagePuppetRoot = new GameObject($"BR20_MechaPuppet_P{sideIndex + 1}");
            puppetFloorSeal = CreatePart("Seal", PrimitiveType.Cylinder, stagePuppetRoot.transform, new Vector3(0f, 0.02f, 0f), Vector3.zero, new Vector3(0.95f, 0.012f, 0.95f), bronze).transform;
            CreatePart("Leg", PrimitiveType.Cylinder, stagePuppetRoot.transform, new Vector3(0f, 0.44f, 0f), Vector3.zero, new Vector3(0.16f, 0.42f, 0.16f), wood);
            CreatePart("Torso", PrimitiveType.Cube, stagePuppetRoot.transform, new Vector3(0f, 0.94f, 0f), Vector3.zero, new Vector3(0.36f, 0.46f, 0.24f), wood);
            CreatePart("Core", PrimitiveType.Sphere, stagePuppetRoot.transform, new Vector3(0f, 0.98f, 0.13f), Vector3.zero, new Vector3(0.13f, 0.13f, 0.08f), cyan);
            CreatePart("Head", PrimitiveType.Cube, stagePuppetRoot.transform, new Vector3(0f, 1.30f, 0f), Vector3.zero, new Vector3(0.22f, 0.22f, 0.22f), wood);
            GameObject aL = CreateMount("ArmL", stagePuppetRoot.transform); aL.transform.localPosition = new Vector3(-0.28f, 1.06f, 0f);
            CreatePart("BladeL", PrimitiveType.Cube, aL.transform, new Vector3(0f, 0f, 0.32f), Vector3.zero, new Vector3(0.04f, 0.09f, 0.62f), bronze);
            puppetLeftArmPivot = aL.transform;
            GameObject aR = CreateMount("ArmR", stagePuppetRoot.transform); aR.transform.localPosition = new Vector3(0.28f, 1.06f, 0f);
            CreatePart("BladeR", PrimitiveType.Cube, aR.transform, new Vector3(0f, 0f, 0.32f), Vector3.zero, new Vector3(0.04f, 0.09f, 0.62f), bronze);
            puppetRightArmPivot = aR.transform;
            stagePuppetRoot.SetActive(false);

            coreStanceAGroup = CreateMount("CoreA", rightHandMount.transform);
            CreatePart("SealA", PrimitiveType.Cylinder, coreStanceAGroup.transform, new Vector3(0f, 0.10f, 0f), Vector3.zero, new Vector3(0.14f, 0.016f, 0.14f), crestSharedMat);
            coreStanceAGroup.SetActive(false);
            coreStanceBGroup = CreateMount("CoreB", rightHandMount.transform);
            CreatePart("RingB", PrimitiveType.Cylinder, coreStanceBGroup.transform, new Vector3(0f, 0.18f, 0f), new Vector3(22f, 0f, 0f), new Vector3(0.22f, 0.018f, 0.22f), crestSharedMat);
            coreStanceBGroup.SetActive(false);
        }

        private static GameObject BuildHook(string n, Transform p, Material blade, Material hilt)
        {
            GameObject g = CreateMount(n, p);
            CreatePart("Grip", PrimitiveType.Cylinder, g.transform, new Vector3(0f, 0.08f, 0f), Vector3.zero, new Vector3(0.032f, 0.12f, 0.032f), hilt);
            CreatePart("Shaft", PrimitiveType.Cube, g.transform, new Vector3(0f, 0.44f, 0f), Vector3.zero, new Vector3(0.022f, 0.56f, 0.048f), blade);
            CreatePart("Tip", PrimitiveType.Cube, g.transform, new Vector3(0f, 0.72f, 0.10f), new Vector3(52f, 0f, 0f), new Vector3(0.022f, 0.20f, 0.048f), blade);
            return g;
        }

        public void UpdateTick(SF4FighterController fighter, Warrior20Archetype archetype, int activeStance, bool heavyGP, bool hasPuppet, float puppetX, float oppX, bool airborne)
        {
            if (fighter == null) return;
            EnsureBuilt(fighter);
            if (rootAnchor == null) return;
            spinAngleDeg = (spinAngleDeg + 4.5f) % 360f;
            if (archetype != lastArchetype || activeStance != lastStance)
            {
                if (archetype == lastArchetype && lastStance >= 0) morphBurstTicks = 16;
                lastArchetype = archetype; lastStance = activeStance;
                ApplyVisibility(fighter, archetype, activeStance);
            }
            if (morphBurstRing != null)
            {
                if (morphBurstTicks > 0)
                {
                    morphBurstRing.SetActive(true);
                    float r = Mathf.Lerp(0.45f, 1.55f, 1f - morphBurstTicks / 16f);
                    morphBurstRing.transform.localScale = new Vector3(r, 0.022f, r);
                    morphBurstTicks--;
                }
                else if (morphBurstRing.activeSelf) morphBurstRing.SetActive(false);
            }
            if (chestCrestMount != null) chestCrestMount.transform.localRotation = Quaternion.Euler(0f, 0f, spinAngleDeg * 0.45f);
            if (peiGuardFlashDisc != null) SetSafe(peiGuardFlashDisc, archetype == Warrior20Archetype.PeiLie_IronShield && activeStance == 0 && heavyGP);
            if (qingniOpenUmbrellaGroup != null && qingniOpenUmbrellaGroup.activeSelf)
            {
                qingniOpenUmbrellaGroup.transform.localScale = Vector3.one * (airborne ? 1.28f : 0.92f);
                qingniOpenUmbrellaGroup.transform.localRotation = Quaternion.Euler(airborne ? -25f : 12f, spinAngleDeg * (airborne ? 2.4f : 0.5f), 0f);
            }
            if (xiaoChainTetherBar != null && xiaoChainTetherBar.activeSelf && leftHandMount != null && rightHandMount != null)
            {
                Vector3 pL = leftHandMount.transform.position, pR = rightHandMount.transform.position, d = pR - pL;
                xiaoChainTetherBar.transform.position = (pL + pR) * 0.5f;
                if (d.sqrMagnitude > 0.001f) xiaoChainTetherBar.transform.rotation = Quaternion.LookRotation(d.normalized) * Quaternion.Euler(90f, 0f, 0f);
                xiaoChainTetherBar.transform.localScale = new Vector3(0.024f, Mathf.Clamp(d.magnitude, 0.15f, 1.6f) * 0.5f, 0.024f);
            }
            if (stagePuppetRoot != null)
            {
                bool show = archetype == Warrior20Archetype.MoYuan_Puppeteer && (activeStance == 1 || hasPuppet);
                SetSafe(stagePuppetRoot, show);
                if (show)
                {
                    float px = hasPuppet ? puppetX : (fighter.transform.position.x + fighter.Facing * 1.45f);
                    stagePuppetRoot.transform.position = new Vector3(px, 0f, 0.18f * (sideIndex == 0 ? 1f : -1f));
                    stagePuppetRoot.transform.rotation = Quaternion.Euler(0f, oppX >= px ? 90f : -90f, 0f);
                    if (puppetFloorSeal != null) puppetFloorSeal.localRotation = Quaternion.Euler(0f, spinAngleDeg * 1.4f, 0f);
                    float pitch = fighter.CurrentMove != MoveId.None ? Mathf.Sin(spinAngleDeg * 0.35f) * 58f - 35f : -14f;
                    if (puppetLeftArmPivot != null) puppetLeftArmPivot.localRotation = Quaternion.Euler(pitch, 0f, -12f);
                    if (puppetRightArmPivot != null) puppetRightArmPivot.localRotation = Quaternion.Euler(-pitch * 0.8f - 20f, 0f, 12f);
                }
            }
        }

        private void ApplyVisibility(SF4FighterController fighter, Warrior20Archetype arch, int st)
        {
            SetSafe(peiShieldGroup, arch == Warrior20Archetype.PeiLie_IronShield && st == 0);
            SetSafe(peiHammerGroup, arch == Warrior20Archetype.PeiLie_IronShield && st == 1);
            SetSafe(qingniOpenUmbrellaGroup, arch == Warrior20Archetype.ShenQingni_Umbrella && st == 0);
            SetSafe(qingniFoldedRapierGroup, arch == Warrior20Archetype.ShenQingni_Umbrella && st == 1);
            SetSafe(xiaoDualHookLeft, arch == Warrior20Archetype.XiaoDuanhun_TwinHook);
            SetSafe(xiaoDualHookRight, arch == Warrior20Archetype.XiaoDuanhun_TwinHook);
            SetSafe(xiaoChainTetherBar, arch == Warrior20Archetype.XiaoDuanhun_TwinHook && st == 1);
            SetSafe(moSpoolGroupLeft, arch == Warrior20Archetype.MoYuan_Puppeteer);
            SetSafe(moSpoolGroupRight, arch == Warrior20Archetype.MoYuan_Puppeteer);
            SetSafe(coreStanceAGroup, (int)arch <= 3 && st == 0);
            SetSafe(coreStanceBGroup, (int)arch <= 3 && st == 1);

            Color c = st == 0 ? new Color(0.92f, 0.76f, 0.36f) : new Color(0.92f, 0.26f, 0.20f);
            if (arch == Warrior20Archetype.MoYuan_Puppeteer) c = st == 0 ? new Color(0.32f, 0.88f, 0.96f) : new Color(0.88f, 0.64f, 0.28f);
            else if (arch == Warrior20Archetype.XiaoDuanhun_TwinHook) c = st == 0 ? new Color(0.24f, 0.92f, 0.78f) : new Color(0.86f, 0.22f, 0.32f);
            SetColors(crestSharedMat, c, c * 0.55f);
            if (fighter.PrimaryBodySkinnedMesh != null && bodyPropBlock != null)
            {
                fighter.PrimaryBodySkinnedMesh.GetPropertyBlock(bodyPropBlock);
                Color tint = (int)arch >= 4 ? Color.Lerp(Color.white, c, 0.22f) : (st == 1 ? Color.Lerp(Color.white, c, 0.12f) : Color.white);
                bodyPropBlock.SetColor("_BaseColor", tint); bodyPropBlock.SetColor("_Color", tint);
                fighter.PrimaryBodySkinnedMesh.SetPropertyBlock(bodyPropBlock);
            }
        }

        public void Dispose()
        {
            if (stagePuppetRoot != null) { SafeDestroy(stagePuppetRoot); stagePuppetRoot = null; }
            if (rootAnchor != null) { SafeDestroy(rootAnchor); rootAnchor = null; }
            for (int i = 0; i < ownedMaterials.Count; i++) if (ownedMaterials[i] != null) SafeDestroy(ownedMaterials[i]);
            ownedMaterials.Clear();
            lastArchetype = (Warrior20Archetype)255; lastStance = -1;
        }

        private static GameObject CreateMount(string n, Transform p)
        {
            var g = new GameObject(n); if (p != null) g.transform.SetParent(p, false); return g;
        }

        private static GameObject CreatePart(string n, PrimitiveType pt, Transform p, Vector3 pos, Vector3 rot, Vector3 sc, Material m)
        {
            GameObject g = GameObject.CreatePrimitive(pt); g.name = n;
            Collider c = g.GetComponent<Collider>(); if (c != null) SafeDestroy(c);
            if (p != null) g.transform.SetParent(p, false);
            g.transform.localPosition = pos; g.transform.localRotation = Quaternion.Euler(rot); g.transform.localScale = sc;
            Renderer r = g.GetComponent<Renderer>(); if (r != null && m != null) r.sharedMaterial = m;
            return g;
        }

        private Material CreateMat(Color b, Color e, float met, float sm)
        {
            Shader s = Shader.Find("Universal Render Pipeline/Lit") ?? Shader.Find("Standard") ?? Shader.Find("Sprites/Default");
            var m = new Material(s); SetColors(m, b, e);
            if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", met);
            if (m.HasProperty("_Smoothness")) m.SetFloat("_Smoothness", sm);
            ownedMaterials.Add(m); return m;
        }

        private static void SetColors(Material m, Color b, Color e)
        {
            if (m == null) return;
            if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", b);
            if (m.HasProperty("_Color")) m.SetColor("_Color", b);
            if (m.HasProperty("_EmissionColor")) { m.EnableKeyword("_EMISSION"); m.SetColor("_EmissionColor", e); }
        }

        private static void SetSafe(GameObject g, bool a) { if (g != null && g.activeSelf != a) g.SetActive(a); }
    }
}
