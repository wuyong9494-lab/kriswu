using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Modular toggleable Eastern headgear + zero-dollar CC0 signature weapon rig.
    ///
    /// Headgear (toggleable in Lobby 3D preview & live mid-combat Pause menu):
    /// - Wu Yong: Woven-bamboo Ronin Kasa hat (AmbientCG CC0 Wicker013 1K PBR) + sculpted CC0 Crimson Oni Demon Mask
    /// - Xu Xiao: Sculpted CC0 Black-Lacquer & Gold Crescent Samurai Kabuto War Helm (open face cavity!)
    /// - Sun Deng: Sculpted CC0 Embroidered Crimson Martial Bandana (rear knot & tails) + strictly below-eyes woven cloth shinobi veil (Poly Haven CC0 denim_fabric_05 1K PBR)
    /// - Liu Quanwei: Sculpted CC0 Eastern Kitsune Spirit Mask with hollowed eye slits & crimson tassel cords (auto-hides in Shadow Beast form)
    ///
    /// Signature CC0 1.0 Weapons (always mounted on base human form, auto-hidden on alternate Beast form):
    /// - Xu Xiao: Riveted Iron-Boss Heavy Vanguard Shield on outer left forearm
    /// - Liu Quanwei: Obsidian Crimson-Rune Double-Bladed Shadow Greataxe in right hand
    /// </summary>
    public sealed class SF4HeadgearRig : MonoBehaviour
    {
        private HeroId hero;
        private Transform headBone;
        private Transform pivotRoot;
        private GameObject mountedSignatureWeaponGo;
        private readonly List<GameObject> authoredHeadgearNodes = new List<GameObject>(4);
        private readonly List<Transform> swayNodes = new List<Transform>(4);
        private readonly List<Quaternion> swayBaseLocalRots = new List<Quaternion>(4);
        private readonly List<Mesh> ownedMeshes = new List<Mesh>(8);
        private readonly List<Material> ownedMaterials = new List<Material>(8);

        private bool isWorn = true;
        private bool hiddenByAlternateForm;
        private float currentVisualWeight = 1f;
        private float targetVisualWeight = 1f;
        private float swayClock;

        public bool IsWorn => isWorn;
        public bool IsEffectivelyVisible => isWorn && !hiddenByAlternateForm;
        public Transform PivotRoot => pivotRoot;
        public Transform SignatureWeaponTransform => mountedSignatureWeaponGo != null ? mountedSignatureWeaponGo.transform : null;

        public static string HeadgearGlbFileName(HeroId heroId)
        {
            switch (heroId)
            {
                case HeroId.WuYong: return "DuelProp_Headgear_WuYong_OniMask.glb";
                case HeroId.XuXiao: return "DuelProp_Headgear_XuXiao_Kabuto.glb";
                case HeroId.SunDeng: return null; // Uses sculpted woven-crimson martial headband + golden Monkey-Sage circlet + contoured cloth veil (keeps hair visible!)
                case HeroId.LiuQuanwei: return "DuelProp_Headgear_Liu_KitsuneMask.glb";
                default: return null;
            }
        }

        public static string SignatureWeaponGlbFileName(HeroId heroId)
        {
            switch (heroId)
            {
                case HeroId.XuXiao: return "DuelProp_Weapon_XuXiao_Shield.glb";
                case HeroId.LiuQuanwei: return "DuelProp_Weapon_Liu_Greataxe.glb";
                default: return null;
            }
        }

        public void Bind(
            HeroId heroId,
            Transform modelRoot,
            Transform targetHeadBone,
            bool initiallyWorn = true,
            GameObject preloadedCc0Headgear = null)
        {
            CleanupHeadgearOnly();
            authoredHeadgearNodes.Clear();
            wuPortrait = null;
            fittedHelmet = false;
            swayNodes.Clear();
            swayBaseLocalRots.Clear();

            hero = heroId;
            headBone = targetHeadBone;
            isWorn = initiallyWorn;
            hiddenByAlternateForm = false;
            currentVisualWeight = initiallyWorn ? 1f : 0f;
            targetVisualWeight = currentVisualWeight;

            if (modelRoot == null || headBone == null)
            {
                if (preloadedCc0Headgear != null) DestroySafe(preloadedCc0Headgear);
                return;
            }

            // 1. Discover any pre-authored headgear child meshes on incoming custom FBX/GLB models first.
            DetectAuthoredHeadgear(modelRoot);

            // 2. Otherwise mount our CC0 sculpted PBR headgear + real woven bamboo/cloth pieces.
            if (authoredHeadgearNodes.Count == 0)
            {
                CreateHeadgearAssembly(modelRoot, headBone, heroId, preloadedCc0Headgear);
            }
            else if (preloadedCc0Headgear != null)
            {
                DestroySafe(preloadedCc0Headgear);
            }

            ApplyVisibilityImmediate(IsEffectivelyVisible);
        }

        /// <summary>
        /// Mounts hero-specific CC0 1.0 signature weapons (Xu Xiao's Vanguard Shield on left forearm,
        /// Liu Quanwei's Double-Bladed Shadow Greataxe in his lead left strike hand) without distorting height bounds.
        /// </summary>
        public void MountSignatureWeapon(
            HeroId heroId,
            Transform modelRoot,
            Transform chestBone,
            Transform forearmLeftBone,
            Transform handLeftBone,
            Transform handRightBone,
            Transform weaponRightBone,
            GameObject preloadedWeaponGlb)
        {
            if (mountedSignatureWeaponGo != null)
            {
                DestroySafe(mountedSignatureWeaponGo);
                mountedSignatureWeaponGo = null;
            }
            if (preloadedWeaponGlb == null || modelRoot == null) return;

            if (heroId == HeroId.XuXiao)
            {
                Transform anchor = forearmLeftBone != null ? forearmLeftBone : handLeftBone;
                if (anchor == null) { DestroySafe(preloadedWeaponGlb); return; }

                // Compute forearm axis & outward normal away from torso so the heavy shield sits flush on his outer vambrace.
                Vector3 armDir = (handLeftBone != null && forearmLeftBone != null && (handLeftBone.position - forearmLeftBone.position).sqrMagnitude > 0.002f)
                    ? (handLeftBone.position - forearmLeftBone.position).normalized
                    : Vector3.up;
                Vector3 torsoPos = chestBone != null ? chestBone.position : (modelRoot.position + Vector3.up * 1.25f);
                Vector3 outward = Vector3.ProjectOnPlane(anchor.position - torsoPos, armDir);
                if (outward.sqrMagnitude < 0.002f) outward = -modelRoot.right;
                outward.Normalize();

                var holder = new GameObject("SF4_ZeroDollarGear_XuXiaoShield");
                Vector3 mountWorldPos = (handLeftBone != null && forearmLeftBone != null)
                    ? Vector3.Lerp(forearmLeftBone.position, handLeftBone.position, 0.48f) + outward * 0.105f
                    : anchor.position + outward * 0.105f;
                holder.transform.position = mountWorldPos;
                holder.transform.rotation = Quaternion.LookRotation(outward, armDir);
                holder.transform.SetParent(anchor, worldPositionStays: true);

                float lossy = Mathf.Max(0.25f, holder.transform.lossyScale.y);
                // CC0 norman-kite-shield height is 1.904 units -> 0.62m heroic vanguard heater-shield
                float s = (0.62f / 1.904f) / lossy;
                preloadedWeaponGlb.transform.SetParent(holder.transform, false);
                preloadedWeaponGlb.transform.localPosition = Vector3.zero;
                preloadedWeaponGlb.transform.localRotation = Quaternion.identity;
                preloadedWeaponGlb.transform.localScale = Vector3.one * s;

                // Tint the steel-rimmed shield into dark forged iron + royal crimson-bronze matching Xu Xiao's armor!
                UpgradeGlbMaterialsToHeroPbr(
                    preloadedWeaponGlb,
                    tint: new Color(0.58f, 0.44f, 0.37f, 1f),
                    rimColor: new Color(0.95f, 0.66f, 0.32f, 1f),
                    metallicBoost: 0.35f,
                    edgeWear: 0.58f);

                mountedSignatureWeaponGo = holder;
            }
            else if (heroId == HeroId.LiuQuanwei)
            {
                // On DuelChar_liuQuanwei.glb, hand_l is the primary forward lead hand (z=+0.51 in idle, +1.48 in heavy, +1.31 in finisher),
                // and `mesh_emperor_wpn_base` contains his armored forearms & gloved fists — NEVER hide it!
                Transform anchor = handLeftBone != null ? handLeftBone : (handRightBone != null ? handRightBone : weaponRightBone);
                if (anchor == null) { DestroySafe(preloadedWeaponGlb); return; }

                var holder = new GameObject("SF4_ZeroDollarGear_LiuGreataxe");
                holder.transform.SetParent(anchor, false);
                // Euler(+90, 0, 0) maps Greataxe +Y haft -> hand_l +Z (straight UP in guard!) and twin ±Z blades -> hand_l ∓Y (forward/back slash plane!).
                holder.transform.localPosition = new Vector3(0.0f, 0.06f, 0.14f);
                holder.transform.localRotation = Quaternion.Euler(90f, 0f, 0f);

                float lossy = Mathf.Max(0.25f, holder.transform.lossyScale.y);
                // CC0 double-bladed-war-axe height is 1.908 units -> 1.04m lethal dark-obsidian Shadow Greataxe gripped snugly in hand_l!
                float s = (1.04f / 1.908f) / lossy;
                preloadedWeaponGlb.transform.SetParent(holder.transform, false);
                preloadedWeaponGlb.transform.localPosition = Vector3.zero;
                preloadedWeaponGlb.transform.localRotation = Quaternion.identity;
                preloadedWeaponGlb.transform.localScale = Vector3.one * s;

                // Deep forged obsidian-steel tint (zero flat pink emission wash!) + crisp dark-violet edge rim!
                UpgradeGlbMaterialsToHeroPbr(
                    preloadedWeaponGlb,
                    tint: new Color(0.28f, 0.26f, 0.30f, 1f),
                    rimColor: new Color(0.68f, 0.28f, 0.92f, 1f),
                    metallicBoost: 0.45f,
                    edgeWear: 0.65f,
                    emissionColor: null);

                mountedSignatureWeaponGo = holder;
                if (hiddenByAlternateForm) mountedSignatureWeaponGo.SetActive(false);
            }
            else
            {
                DestroySafe(preloadedWeaponGlb);
            }
        }

        public void SetWorn(bool worn, bool instant = false)
        {
            isWorn = worn;
            targetVisualWeight = IsEffectivelyVisible ? 1f : 0f;
            if (instant || fittedHelmet)
            {
                currentVisualWeight = targetVisualWeight;
                ApplyVisibilityImmediate(IsEffectivelyVisible);
            }
            else if (IsEffectivelyVisible)
            {
                SetNodesActive(true);
            }
        }

        public void SetHiddenForAlternateForm(bool hidden)
        {
            if (hiddenByAlternateForm == hidden) return;
            hiddenByAlternateForm = hidden;
            targetVisualWeight = IsEffectivelyVisible ? 1f : 0f;
            currentVisualWeight = targetVisualWeight;
            ApplyVisibilityImmediate(IsEffectivelyVisible);
            if (mountedSignatureWeaponGo != null)
            {
                mountedSignatureWeaponGo.SetActive(!hidden);
            }
        }

        private void LateUpdate()
        {
            float dt = Mathf.Min(0.05f, Time.unscaledDeltaTime);

            if (Mathf.Abs(currentVisualWeight - targetVisualWeight) > 0.001f)
            {
                currentVisualWeight = Mathf.MoveTowards(currentVisualWeight, targetVisualWeight, dt / 0.14f);
                float ease = 1f - Mathf.Pow(1f - currentVisualWeight, 3f);
                if (pivotRoot != null)
                {
                    float s = Mathf.Lerp(0.76f, 1.0f, ease);
                    pivotRoot.localScale = Vector3.one * s;
                }
                if (currentVisualWeight <= 0.001f && !IsEffectivelyVisible)
                {
                    SetNodesActive(false);
                }
            }

            if (!IsEffectivelyVisible || swayNodes.Count == 0) return;

            swayClock += dt * 4.2f;
            for (int i = 0; i < swayNodes.Count; i++)
            {
                Transform t = swayNodes[i];
                if (t == null) continue;
                float phase = swayClock + i * 1.35f;
                float pitch = Mathf.Sin(phase) * 7.5f + Mathf.Cos(phase * 1.7f) * 3.0f;
                float roll = Mathf.Cos(phase * 0.85f) * 5.5f;
                t.localRotation = swayBaseLocalRots[i] * Quaternion.Euler(pitch, 0f, roll);
            }
        }

        private void ApplyVisibilityImmediate(bool visible)
        {
            SetNodesActive(visible);
            if (pivotRoot != null)
            {
                pivotRoot.localScale = Vector3.one;
            }
        }

        private void SetNodesActive(bool active)
        {
            if (fittedHelmet && wuPortrait != null) wuPortrait.SetActive(!active);
            if (pivotRoot != null) pivotRoot.gameObject.SetActive(active);
            for (int i = 0; i < authoredHeadgearNodes.Count; i++)
            {
                if (authoredHeadgearNodes[i] != null) authoredHeadgearNodes[i].SetActive(active);
            }
        }

        private GameObject wuPortrait;
        private bool fittedHelmet;

        private void DetectAuthoredHeadgear(Transform modelRoot)
        {
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                if (t == null || t == modelRoot) continue;
                string lower = t.name.ToLowerInvariant();
                if (hero == HeroId.WuYong)
                {
                    // Toggle mesh nodes only. The head joint and collar remain live.
                    if (lower == "wuyong_highreshead" || lower == "headdonortop")
                        wuPortrait = t.gameObject;
                    if (lower == "wu_headgear")
                    {
                        fittedHelmet = true;
                        authoredHeadgearNodes.Add(t.gameObject);
                        continue;
                    }
                }
                bool isExplicitHeadgear = lower.StartsWith("headgear_", StringComparison.Ordinal)
                    || lower.StartsWith("sf4_headgear", StringComparison.Ordinal)
                    || lower.Contains("kasa_hat")
                    || lower.Contains("war_helm")
                    || lower.Contains("oni_mask")
                    || lower.Contains("reaver_hood")
                    || lower.Contains("face_veil")
                    || lower.Contains("removable_helm");
                if (isExplicitHeadgear && t.GetComponent<Renderer>() != null)
                {
                    authoredHeadgearNodes.Add(t.gameObject);
                }
            }
        }

        /// <summary>
        /// Identifies modular headgear & zero-dollar gear renderers so hero height normalization
        /// ignores tall bamboo hats, kabuto crests, shields & greataxes cleanly.
        /// </summary>
        public static bool IsHeadgearRenderer(Renderer r)
        {
            if (r == null) return false;
            Transform cur = r.transform;
            while (cur != null)
            {
                string n = cur.name;
                if (n.StartsWith("SF4_HeadgearPivot_", StringComparison.Ordinal)
                    || n.StartsWith("SF4_ZeroDollarGear_", StringComparison.Ordinal))
                    return true;
                string lower = n.ToLowerInvariant();
                if (lower == "wu_headgear" || lower.StartsWith("headgear_", StringComparison.Ordinal)
                    || lower.StartsWith("sf4_headgear", StringComparison.Ordinal)
                    || lower.Contains("kasa_hat")
                    || lower.Contains("war_helm")
                    || lower.Contains("oni_mask")
                    || lower.Contains("reaver_hood")
                    || lower.Contains("face_veil")
                    || lower.Contains("removable_helm"))
                {
                    return true;
                }
                cur = cur.parent;
            }
            return false;
        }

        private void CreateHeadgearAssembly(
            Transform modelRoot,
            Transform targetHead,
            HeroId heroId,
            GameObject cc0HeadgearModel)
        {
            Vector3 up = modelRoot.up.sqrMagnitude > 0.01f ? modelRoot.up.normalized : Vector3.up;
            Vector3 modelFwd = modelRoot.forward.sqrMagnitude > 0.01f ? modelRoot.forward.normalized : Vector3.forward;
            if (Mathf.Abs(Vector3.Dot(modelFwd, up)) > 0.95f) modelFwd = Vector3.forward;
            modelFwd = Vector3.ProjectOnPlane(modelFwd, up).normalized;

            Vector3 headFwdFlat = Vector3.ProjectOnPlane(targetHead.forward, up);
            Vector3 fwd = (headFwdFlat.sqrMagnitude > 0.04f && Vector3.Dot(headFwdFlat.normalized, modelFwd) > 0.25f)
                ? headFwdFlat.normalized
                : modelFwd;

            // Default head geometry calibrated to our 4 GLB likeness heads (chin=1.64, eyes=1.77, crown=1.90, width=0.188m)
            Vector3 headCenterWorld = targetHead.position + up * 0.048f + fwd * 0.014f;
            float headHalfWidth = 0.093f;
            float headTopY = headCenterWorld.y + 0.130f;
            float headBottomY = headCenterWorld.y - 0.128f;
            float faceFrontDist = 0.106f;

            if (TryMeasureHeadMeshBounds(modelRoot, targetHead, out Bounds hb))
            {
                headCenterWorld = new Vector3(hb.center.x, hb.center.y, hb.center.z);
                headHalfWidth = Mathf.Clamp(Mathf.Min(hb.extents.x, hb.extents.z), 0.080f, 0.108f);
                headTopY = hb.max.y;
                headBottomY = hb.min.y;
                float projExt = Mathf.Abs(fwd.x) * hb.extents.x + Mathf.Abs(fwd.y) * hb.extents.y + Mathf.Abs(fwd.z) * hb.extents.z;
                faceFrontDist = Mathf.Clamp(projExt, 0.095f, 0.132f);
            }

            var pivotGo = new GameObject($"SF4_HeadgearPivot_{heroId}");
            pivotRoot = pivotGo.transform;
            pivotRoot.position = headCenterWorld;
            pivotRoot.rotation = Quaternion.LookRotation(fwd, up);
            pivotRoot.SetParent(targetHead, worldPositionStays: true);

            float lossyScale = Mathf.Max(0.25f, pivotRoot.lossyScale.y);
            float r = headHalfWidth / lossyScale;
            float topH = Mathf.Clamp((headTopY - headCenterWorld.y) / lossyScale, r * 1.10f, r * 1.55f);
            float chinH = Mathf.Clamp((headCenterWorld.y - headBottomY) / lossyScale, r * 1.05f, r * 1.50f);
            float noseZ = Mathf.Clamp(faceFrontDist / lossyScale, r * 1.00f, r * 1.42f);

            switch (heroId)
            {
                case HeroId.WuYong:
                    BuildWuYongKasaAndOniMask(pivotRoot, r, topH, chinH, noseZ, cc0HeadgearModel);
                    break;
                case HeroId.XuXiao:
                    BuildXuXiaoKabutoWarHelm(pivotRoot, r, topH, chinH, noseZ, cc0HeadgearModel);
                    break;
                case HeroId.SunDeng:
                    BuildSunDengBandanaAndVeil(pivotRoot, r, topH, chinH, noseZ, cc0HeadgearModel);
                    break;
                default:
                    BuildLiuQuanweiKitsuneSpiritMask(pivotRoot, r, topH, chinH, noseZ, cc0HeadgearModel);
                    break;
            }
        }

        private static bool TryMeasureHeadMeshBounds(Transform modelRoot, Transform targetHead, out Bounds combined)
        {
            combined = default;
            bool found = false;
            foreach (Renderer r in modelRoot.GetComponentsInChildren<Renderer>(true))
            {
                if (r == null || !r.enabled || IsHeadgearRenderer(r)) continue;
                string n = r.name.ToLowerInvariant();
                bool isHeadRenderer = n.Contains("highreshead")
                    || n.Contains("cleanhead")
                    || n.Contains("headdonor")
                    || n.Contains("providedhead")
                    || n.Contains("liu head")
                    || (n.Contains("head") && !n.Contains("neck") && !n.Contains("shadow"));
                if (!isHeadRenderer) continue;

                Bounds b = r.bounds;
                if (b.size.y < 0.14f || b.size.y > 0.45f) continue;
                if (Vector3.Distance(b.center, targetHead.position) > 0.35f) continue;
                if (!found) { combined = b; found = true; }
                else combined.Encapsulate(b);
            }
            return found;
        }

        // ── 1. 吴庸：512px 真实竹编浪客斗笠（低檐压眉）+ CC0 3D 雕刻修罗赤鬼面 ──────
        private void BuildWuYongKasaAndOniMask(
            Transform parent, float r, float topH, float chinH, float noseZ, GameObject cc0OniMask)
        {
            Material matBamboo = CreatePbrMaterial(
                "SF4_HG_BambooKasa",
                new Color(0.54f, 0.42f, 0.28f, 1f),
                metallic: 0.04f,
                roughness: 0.78f,
                edgeWear: 0.08f,
                resourcePrefix: "ZeroDollarPBR/kasa_bamboo",
                uvScale: new Vector2(4.0f, 2.0f));
            Material matLacquer = CreatePbrMaterial("SF4_HG_BlackLacquer", new Color(0.08f, 0.085f, 0.10f, 1f), metallic: 0.58f, roughness: 0.28f, edgeWear: 0.45f, aniso: 0.45f);
            Material matCrimson = CreatePbrMaterial("SF4_HG_CrimsonSilk", new Color(0.70f, 0.12f, 0.09f, 1f), metallic: 0.06f, roughness: 0.56f);
            Material matGold = CreatePbrMaterial("SF4_HG_AntiqueGold", new Color(0.82f, 0.64f, 0.28f, 1f), metallic: 0.90f, roughness: 0.24f, edgeWear: 0.35f);

            // Low-seated wide Ghost-of-Tsushima Ronin Kasa tilted forward over the brow, cleanly clearing Oni horns!
            var hatHolder = new GameObject("KasaHat").transform;
            hatHolder.SetParent(parent, false);
            hatHolder.localPosition = new Vector3(0f, topH * 0.36f, -r * 0.02f);
            hatHolder.localRotation = Quaternion.Euler(8.5f, 0f, 0f);

            var kasaProfile = new Vector2[]
            {
                new Vector2(0.004f, r * 1.56f),
                new Vector2(r * 0.36f, r * 1.36f),
                new Vector2(r * 0.96f, r * 1.04f),
                new Vector2(r * 1.78f, r * 0.62f),
                new Vector2(r * 2.58f, r * 0.24f),
                new Vector2(r * 3.18f, -r * 0.04f),
                new Vector2(r * 3.34f, -r * 0.12f),
                new Vector2(r * 3.24f, -r * 0.18f),
                new Vector2(r * 2.48f, r * 0.16f),
                new Vector2(r * 1.28f, r * 0.68f),
                new Vector2(r * 0.95f, r * 0.36f)
            };
            AddPart(hatHolder, "KasaDome", BuildLatheMesh(kasaProfile, 40, doubleSided: true), matBamboo);

            var rimProfile = new Vector2[]
            {
                new Vector2(r * 3.12f, -r * 0.01f),
                new Vector2(r * 3.38f, -r * 0.11f),
                new Vector2(r * 3.31f, -r * 0.21f),
                new Vector2(r * 3.06f, -r * 0.10f),
                new Vector2(r * 3.12f, -r * 0.01f)
            };
            AddPart(hatHolder, "KasaRim", BuildLatheMesh(rimProfile, 40, doubleSided: false), matLacquer);

            var capProfile = new Vector2[]
            {
                new Vector2(0.002f, r * 1.66f),
                new Vector2(r * 0.25f, r * 1.58f),
                new Vector2(r * 0.40f, r * 1.36f),
                new Vector2(r * 0.30f, r * 1.32f)
            };
            AddPart(hatHolder, "KasaFinial", BuildLatheMesh(capProfile, 24, doubleSided: false), matGold);

            var tasselRoot = new GameObject("KasaTasselSway").transform;
            tasselRoot.SetParent(hatHolder, false);
            tasselRoot.localPosition = new Vector3(-r * 1.32f, r * 0.28f, r * 0.18f);
            AddPart(tasselRoot, "TasselCord", BuildTaperedStripMesh(r * 0.14f, r * 0.22f, r * 1.55f, 6), matCrimson);
            RegisterSwayNode(tasselRoot);

            if (cc0OniMask != null)
            {
                // Shot 17 v3 audit: seat Oni Mask forward (noseZ * 0.86) and tuck horn tips cleanly underneath the bamboo Kasa dome!
                float s = (r * 2.18f) / 1.267f;
                cc0OniMask.name = "CC0_WuYong_OniMask";
                cc0OniMask.transform.SetParent(parent, false);
                cc0OniMask.transform.localPosition = new Vector3(0f, -topH * 0.08f, noseZ * 0.86f);
                cc0OniMask.transform.localRotation = Quaternion.Euler(3f, 0f, 0f);
                cc0OniMask.transform.localScale = Vector3.one * s;
                UpgradeGlbMaterialsToHeroPbr(
                    cc0OniMask,
                    tint: new Color(0.95f, 0.90f, 0.88f, 1f),
                    rimColor: new Color(0.95f, 0.38f, 0.24f, 1f),
                    metallicBoost: 0.15f,
                    edgeWear: 0.32f);
            }
            else
            {
                // Fallback strictly below-eyes Oni half-mask (never blocks eyes!)
                var maskMesh = BuildContouredMaskMesh(r * 1.07f, noseZ * 1.08f, -chinH * 0.94f, -r * 0.14f, 78f, r * 0.16f, r * 0.10f);
                AddPart(parent, "OniHalfMaskFallback", maskMesh, matLacquer);
            }
        }

        // ── 2. 徐骁：CC0 3D 黑漆金月角明光重盔（露脸视窗 + 朱丝红结护喉编甲） ───────
        private void BuildXuXiaoKabutoWarHelm(
            Transform parent, float r, float topH, float chinH, float noseZ, GameObject cc0Kabuto)
        {
            if (cc0Kabuto != null)
            {
                // Shot 17/05 audit polish: 3.25*r scale & forward (-r*0.01) / lower (+topH*0.28) seating frames Xu Xiao's
                // face cleanly inside the open Kabuto window with zero cheek pinch and snug crimson-laced gorget below chin!
                float s = (r * 3.25f) / 1.523f;
                cc0Kabuto.name = "CC0_XuXiao_KabutoHelm";
                cc0Kabuto.transform.SetParent(parent, false);
                cc0Kabuto.transform.localPosition = new Vector3(0f, topH * 0.28f, -r * 0.01f);
                cc0Kabuto.transform.localRotation = Quaternion.Euler(-3f, 0f, 0f);
                cc0Kabuto.transform.localScale = Vector3.one * s;
                UpgradeGlbMaterialsToHeroPbr(
                    cc0Kabuto,
                    tint: Color.white,
                    rimColor: new Color(0.96f, 0.72f, 0.34f, 1f),
                    metallicBoost: 0.22f,
                    edgeWear: 0.45f);
                return;
            }

            // Procedural fallback if CC0 GLB unavailable
            Material matIron = CreatePbrMaterial("SF4_HG_ForgedIron", new Color(0.14f, 0.15f, 0.18f, 1f), metallic: 0.86f, roughness: 0.28f, edgeWear: 0.65f, aniso: 0.70f);
            Material matGold = CreatePbrMaterial("SF4_HG_ImperialGold", new Color(0.84f, 0.66f, 0.30f, 1f), metallic: 0.92f, roughness: 0.22f, edgeWear: 0.42f);
            var domeProfile = new Vector2[]
            {
                new Vector2(0.004f, topH * 1.18f),
                new Vector2(r * 0.44f, topH * 1.12f),
                new Vector2(r * 0.92f, topH * 0.88f),
                new Vector2(r * 1.18f, topH * 0.45f),
                new Vector2(r * 1.24f, topH * 0.22f)
            };
            AddPart(parent, "MingguangDomeFallback", BuildLatheMesh(domeProfile, 32, doubleSided: true), matIron);
            var browProfile = new Vector2[]
            {
                new Vector2(r * 1.20f, topH * 0.32f),
                new Vector2(r * 1.29f, topH * 0.24f),
                new Vector2(r * 1.20f, topH * 0.16f)
            };
            AddPart(parent, "HelmBrowFallback", BuildLatheMesh(browProfile, 32, doubleSided: false), matGold);
        }

        // ── 3. 孙登：赤金齐天武道头箍（露发 + 脑后双飘带）+ 贴颌织布忍面巾 ─────────
        private void BuildSunDengBandanaAndVeil(
            Transform parent, float r, float topH, float chinH, float noseZ, GameObject cc0Bandana)
        {
            if (cc0Bandana != null) DestroySafe(cc0Bandana);

            Material matCrimsonCloth = CreatePbrMaterial(
                "SF4_HG_CrimsonMartialBand",
                new Color(0.76f, 0.13f, 0.10f, 1f),
                metallic: 0.04f,
                roughness: 0.72f,
                edgeWear: 0.06f,
                resourcePrefix: "ZeroDollarPBR/cloth_veil",
                uvScale: new Vector2(5.0f, 1.4f));
            Material matGold = CreatePbrMaterial("SF4_HG_SageGoldCirclet", new Color(0.92f, 0.72f, 0.26f, 1f), metallic: 0.94f, roughness: 0.20f, edgeWear: 0.40f, aniso: 0.65f);
            Material matVeilCloth = CreatePbrMaterial(
                "SF4_HG_ShadowVeilCloth",
                new Color(0.15f, 0.16f, 0.20f, 1f),
                metallic: 0.04f,
                roughness: 0.86f,
                edgeWear: 0.05f,
                resourcePrefix: "ZeroDollarPBR/cloth_veil",
                uvScale: new Vector2(2.6f, 1.8f));

            // 1. Open-crown woven crimson martial headband (wraps brow cleanly so Sun Deng's real hair stays 100% visible!)
            var bandProfile = new Vector2[]
            {
                new Vector2(r * 1.03f, topH * 0.54f),
                new Vector2(r * 1.11f, topH * 0.48f),
                new Vector2(r * 1.12f, topH * 0.30f),
                new Vector2(r * 1.03f, topH * 0.24f)
            };
            AddPart(parent, "MartialHeadband", BuildLatheMesh(bandProfile, 36, doubleSided: true), matCrimsonCloth);

            // 2. Sculpted Forged-Gold Monkey-Sage Circlet brow bar + twin upturned golden side wings!
            var goldTrimProfile = new Vector2[]
            {
                new Vector2(r * 1.10f, topH * 0.44f),
                new Vector2(r * 1.16f, topH * 0.39f),
                new Vector2(r * 1.10f, topH * 0.34f)
            };
            AddPart(parent, "SageGoldCircletRing", BuildLatheMesh(goldTrimProfile, 36, doubleSided: false), matGold);

            var browPlate = BuildContouredMaskMesh(r * 1.16f, noseZ * 1.12f, topH * 0.26f, topH * 0.56f, 24f, r * 0.07f, 0f);
            AddPart(parent, "SageGoldBrowCrest", browPlate, matGold);

            for (int side = -1; side <= 1; side += 2)
            {
                var fin = new GameObject(side < 0 ? "CircletWingL" : "CircletWingR").transform;
                fin.SetParent(parent, false);
                fin.localPosition = new Vector3(side * r * 0.52f, topH * 0.44f, noseZ * 0.82f);
                fin.localRotation = Quaternion.Euler(-28f, side * 34f, side * -36f);
                AddPart(fin, "GoldWingMesh", BuildTaperedStripMesh(r * 0.16f, r * 0.03f, -r * 0.82f, 5), matGold);
            }

            // 3. Twin long dynamic crimson silk tails trailing from the rear nape knot!
            for (int side = -1; side <= 1; side += 2)
            {
                var tailRoot = new GameObject(side < 0 ? "BandTailL" : "BandTailR").transform;
                tailRoot.SetParent(parent, false);
                tailRoot.localPosition = new Vector3(side * r * 0.18f, topH * 0.34f, -r * 1.10f);
                tailRoot.localRotation = Quaternion.Euler(24f, side * 14f, side * -12f);
                AddPart(tailRoot, "TailRibbon", BuildTaperedStripMesh(r * 0.20f, r * 0.34f, r * (side < 0 ? 2.45f : 1.95f), 8), matCrimsonCloth);
                RegisterSwayNode(tailRoot);
            }

            // 4. Tightly jaw-contoured below-eyes woven shinobi cloth veil (V-contour nose bridge + tapered jawline, eyes 100% unobstructed!)
            var veil = BuildContouredMaskMesh(
                radiusX: r * 1.04f,
                radiusZ: noseZ * 1.02f,
                yBottom: -chinH * 0.96f,
                yTop: -r * 0.16f,
                arcHalfDeg: 84f,
                noseRidgeOut: r * 0.11f,
                chinPointOut: r * 0.02f);
            AddPart(parent, "MartialFaceVeil", veil, matVeilCloth);
        }

        // ── 4. 刘泉纬：CC0 3D 雕刻东方朱纹灵狐鬼面（镂空眼眶 + 双朱红流苏绳） ────────
        private void BuildLiuQuanweiKitsuneSpiritMask(
            Transform parent, float r, float topH, float chinH, float noseZ, GameObject cc0Kitsune)
        {
            if (cc0Kitsune != null)
            {
                // CC0 kitsune-fox-mask Y-bands: chin [-0.95], hollowed eyes [-0.25], pointed crimson ears [+0.25..+0.95].
                // Position at +0.36*topH so hollowed eye slits align directly with Liu Quanwei's real eyes and ears rise above brow!
                float s = (r * 2.15f) / 1.06f;
                cc0Kitsune.name = "CC0_Liu_KitsuneSpiritMask";
                cc0Kitsune.transform.SetParent(parent, false);
                cc0Kitsune.transform.localPosition = new Vector3(0f, topH * 0.36f, noseZ * 0.56f);
                cc0Kitsune.transform.localRotation = Quaternion.Euler(4f, 0f, 0f);
                cc0Kitsune.transform.localScale = Vector3.one * s;
                UpgradeGlbMaterialsToHeroPbr(
                    cc0Kitsune,
                    tint: new Color(0.95f, 0.93f, 0.90f, 1f),
                    rimColor: new Color(0.76f, 0.44f, 0.98f, 1f),
                    metallicBoost: 0.08f,
                    edgeWear: 0.20f);
                return;
            }

            Material matMask = CreatePbrMaterial("SF4_HG_ObsidianMask", new Color(0.11f, 0.105f, 0.135f, 1f), metallic: 0.62f, roughness: 0.26f, edgeWear: 0.55f);
            var spiritMask = BuildContouredMaskMesh(r * 1.07f, noseZ * 1.08f, -chinH * 0.92f, -r * 0.12f, 78f, r * 0.18f, r * 0.12f);
            AddPart(parent, "SpiritMaskFallback", spiritMask, matMask);
        }

        private void UpgradeGlbMaterialsToHeroPbr(
            GameObject target,
            Color tint,
            Color rimColor,
            float metallicBoost,
            float edgeWear,
            Color? emissionColor = null)
        {
            Shader heroShader = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            if (heroShader == null || target == null) return;

            foreach (Renderer r in target.GetComponentsInChildren<Renderer>(true))
            {
                if (r == null) continue;
                r.shadowCastingMode = ShadowCastingMode.On;
                r.receiveShadows = true;
                Material[] srcMats = r.sharedMaterials;
                var upgraded = new Material[srcMats.Length];
                for (int i = 0; i < srcMats.Length; i++)
                {
                    Material src = srcMats[i];
                    if (src == null) continue;

                    Material m;
                    if (src.shader == heroShader)
                    {
                        // Preserve 100% of glTFast's _BaseMap, _BumpMap, _MetallicGlossMap, _OcclusionMap, _EmissionMap & ST!
                        m = new Material(src) { name = $"{src.name}_SF4PBR" };
                        if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", m.GetColor("_BaseColor") * tint);
                        float curMet = m.HasProperty("_Metallic") ? m.GetFloat("_Metallic") : 0.2f;
                        float curRgh = m.HasProperty("_Roughness") ? m.GetFloat("_Roughness") : 0.48f;
                        if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", Mathf.Clamp01(curMet + metallicBoost));
                        if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", Mathf.Clamp(curRgh, 0.18f, 0.88f));
                    }
                    else
                    {
                        Texture baseMap = src.HasProperty("baseColorTexture") ? src.GetTexture("baseColorTexture")
                            : (src.HasProperty("_BaseMap") ? src.GetTexture("_BaseMap")
                            : (src.HasProperty("_MainTex") ? src.GetTexture("_MainTex") : null));
                        Texture bumpMap = src.HasProperty("normalTexture") ? src.GetTexture("normalTexture")
                            : (src.HasProperty("_BumpMap") ? src.GetTexture("_BumpMap") : null);
                        Texture mrMap = src.HasProperty("metallicRoughnessTexture") ? src.GetTexture("metallicRoughnessTexture")
                            : (src.HasProperty("_MetallicGlossMap") ? src.GetTexture("_MetallicGlossMap") : null);
                        Color baseCol = src.HasProperty("baseColorFactor") ? src.GetColor("baseColorFactor")
                            : (src.HasProperty("_BaseColor") ? src.GetColor("_BaseColor") : Color.white);
                        float metallic = src.HasProperty("metallicFactor") ? src.GetFloat("metallicFactor")
                            : (src.HasProperty("_Metallic") ? src.GetFloat("_Metallic") : 0.25f);
                        float roughness = src.HasProperty("roughnessFactor") ? src.GetFloat("roughnessFactor")
                            : (src.HasProperty("_Roughness") ? src.GetFloat("_Roughness") : 0.48f);

                        m = new Material(heroShader) { name = $"{src.name}_SF4PBR" };
                        if (baseMap != null && m.HasProperty("_BaseMap")) m.SetTexture("_BaseMap", baseMap);
                        if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", baseCol * tint);
                        if (bumpMap != null && m.HasProperty("_BumpMap"))
                        {
                            m.SetTexture("_BumpMap", bumpMap);
                            if (m.HasProperty("_HasNormalMap")) m.SetFloat("_HasNormalMap", 1f);
                        }
                        if (mrMap != null && m.HasProperty("_MetallicGlossMap"))
                        {
                            m.SetTexture("_MetallicGlossMap", mrMap);
                        }
                        if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", Mathf.Clamp01(metallic + metallicBoost));
                        if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", Mathf.Clamp(roughness, 0.18f, 0.88f));
                    }
                    if (m.HasProperty("_EdgeWearStrength")) m.SetFloat("_EdgeWearStrength", edgeWear);
                    if (m.HasProperty("_RimColor")) m.SetColor("_RimColor", rimColor);
                    if (m.HasProperty("_RimIntensity")) m.SetFloat("_RimIntensity", 0.30f);
                    if (m.HasProperty("_PreserveOutwardNormal")) m.SetFloat("_PreserveOutwardNormal", 1f);
                    if (m.HasProperty("_Cull")) m.SetFloat("_Cull", 0f); // CC0 hollow masks/helmets look solid from inside & outside!
                    if (emissionColor.HasValue && m.HasProperty("_EmissionColor"))
                    {
                        m.SetColor("_EmissionColor", emissionColor.Value);
                    }
                    ownedMaterials.Add(m);
                    upgraded[i] = m;
                }
                r.sharedMaterials = upgraded;
            }
        }

        private void RegisterSwayNode(Transform t)
        {
            swayNodes.Add(t);
            swayBaseLocalRots.Add(t.localRotation);
        }

        private Transform AddPart(Transform parent, string name, Mesh mesh, Material mat)
        {
            ownedMeshes.Add(mesh);
            var go = new GameObject(name);
            go.transform.SetParent(parent, false);
            var mf = go.AddComponent<MeshFilter>();
            mf.sharedMesh = mesh;
            var mr = go.AddComponent<MeshRenderer>();
            mr.sharedMaterial = mat;
            mr.shadowCastingMode = ShadowCastingMode.On;
            mr.receiveShadows = true;
            return go.transform;
        }

        private Material CreatePbrMaterial(
            string name,
            Color baseColor,
            float metallic,
            float roughness,
            float edgeWear = 0.0f,
            float aniso = 0.0f,
            Color? emission = null,
            string resourcePrefix = null,
            Vector2? uvScale = null)
        {
            Shader sh = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            var m = new Material(sh) { name = name };
            if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", baseColor);
            if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", metallic);
            if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", roughness);
            if (m.HasProperty("_Smoothness")) m.SetFloat("_Smoothness", 1f - roughness);
            if (m.HasProperty("_EdgeWearStrength")) m.SetFloat("_EdgeWearStrength", edgeWear);
            if (m.HasProperty("_AnisoHighlight")) m.SetFloat("_AnisoHighlight", aniso);
            if (m.HasProperty("_PreserveOutwardNormal")) m.SetFloat("_PreserveOutwardNormal", 1f);
            if (m.HasProperty("_Cull")) m.SetFloat("_Cull", 2f);

            if (!string.IsNullOrEmpty(resourcePrefix))
            {
                Texture2D albedo = Resources.Load<Texture2D>($"{resourcePrefix}_albedo");
                Texture2D normal = Resources.Load<Texture2D>($"{resourcePrefix}_normal");
                Texture2D roughTex = Resources.Load<Texture2D>($"{resourcePrefix}_roughness");
                if (albedo != null && m.HasProperty("_BaseMap"))
                {
                    m.SetTexture("_BaseMap", albedo);
                    if (uvScale.HasValue) m.SetTextureScale("_BaseMap", uvScale.Value);
                }
                if (normal != null && m.HasProperty("_BumpMap"))
                {
                    m.SetTexture("_BumpMap", normal);
                    if (m.HasProperty("_HasNormalMap")) m.SetFloat("_HasNormalMap", 1f);
                    if (m.HasProperty("_BumpScale")) m.SetFloat("_BumpScale", 1.75f);
                }
                if (roughTex != null && m.HasProperty("_MetallicGlossMap"))
                {
                    m.SetTexture("_MetallicGlossMap", roughTex);
                    // Grayscale roughness texture provides per-pixel G roughness; set _Roughness=1.0 so the map drives it cleanly.
                    if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", Mathf.Clamp(roughness + 0.18f, 0.72f, 1.0f));
                }
            }

            if (emission.HasValue && m.HasProperty("_EmissionColor"))
            {
                m.SetColor("_EmissionColor", emission.Value);
            }
            ownedMaterials.Add(m);
            return m;
        }

        private static Mesh BuildLatheMesh(Vector2[] profile, int radialSegs, bool doubleSided)
        {
            int rings = profile.Length;
            int vertsPerRing = radialSegs + 1;
            int frontVertCount = rings * vertsPerRing;
            int totalVerts = doubleSided ? frontVertCount * 2 : frontVertCount;
            var verts = new List<Vector3>(totalVerts);
            var uvs = new List<Vector2>(totalVerts);
            var tris = new List<int>((rings - 1) * radialSegs * (doubleSided ? 12 : 6));

            for (int r = 0; r < rings; r++)
            {
                float rad = profile[r].x;
                float y = profile[r].y;
                float v = (float)r / Mathf.Max(1, rings - 1);
                for (int s = 0; s <= radialSegs; s++)
                {
                    float u = (float)s / radialSegs;
                    float ang = u * Mathf.PI * 2f;
                    verts.Add(new Vector3(Mathf.Sin(ang) * rad, y, Mathf.Cos(ang) * rad));
                    uvs.Add(new Vector2(u, v));
                }
            }

            if (doubleSided)
            {
                for (int i = 0; i < frontVertCount; i++)
                {
                    verts.Add(verts[i]);
                    uvs.Add(uvs[i]);
                }
            }

            for (int r = 0; r < rings - 1; r++)
            {
                int rowA = r * vertsPerRing;
                int rowB = (r + 1) * vertsPerRing;
                for (int s = 0; s < radialSegs; s++)
                {
                    int i0 = rowA + s;
                    int i1 = rowA + s + 1;
                    int i2 = rowB + s;
                    int i3 = rowB + s + 1;
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                    if (doubleSided)
                    {
                        int b0 = frontVertCount + i0;
                        int b1 = frontVertCount + i1;
                        int b2 = frontVertCount + i2;
                        int b3 = frontVertCount + i3;
                        tris.Add(b0); tris.Add(b1); tris.Add(b2);
                        tris.Add(b1); tris.Add(b3); tris.Add(b2);
                    }
                }
            }

            var mesh = new Mesh { name = "SF4_HeadgearLathe" };
            mesh.SetVertices(verts);
            mesh.SetUVs(0, uvs);
            mesh.SetTriangles(tris, 0);
            mesh.RecalculateNormals();
            mesh.RecalculateTangents();
            mesh.RecalculateBounds();
            return mesh;
        }

        private static Mesh BuildContouredMaskMesh(
            float radiusX,
            float radiusZ,
            float yBottom,
            float yTop,
            float arcHalfDeg,
            float noseRidgeOut,
            float chinPointOut)
        {
            const int segU = 18;
            const int segV = 8;
            int frontVertCount = (segU + 1) * (segV + 1);
            var verts = new List<Vector3>(frontVertCount * 2);
            var uvs = new List<Vector2>(frontVertCount * 2);
            var tris = new List<int>(segU * segV * 12);

            float arcRad = arcHalfDeg * Mathf.Deg2Rad;
            for (int iv = 0; iv <= segV; iv++)
            {
                float v = (float)iv / segV;
                float taper = 1f - 0.32f * Mathf.Pow(1f - v, 1.4f) - 0.05f * Mathf.Pow(v, 2.2f);
                // Subtle pleated cloth wave ridges across the shinobi veil
                float pleat = Mathf.Sin(v * Mathf.PI * 5f) * (radiusX * 0.024f);
                for (int iu = 0; iu <= segU; iu++)
                {
                    float u = (float)iu / segU;
                    float ang = Mathf.Lerp(-arcRad, arcRad, u);
                    float centerBell = Mathf.Exp(-Mathf.Pow((u - 0.5f) * 3.8f, 2f));
                    float topCurve = (centerBell - 0.45f) * (radiusX * 0.14f) * v;
                    float y = Mathf.Lerp(yBottom, yTop, v) + topCurve;
                    float ridge = noseRidgeOut * centerBell * Mathf.Sin(v * Mathf.PI);
                    float chin = chinPointOut * centerBell * (1f - v);
                    float x = Mathf.Sin(ang) * radiusX * taper;
                    float z = Mathf.Cos(ang) * radiusZ * taper + ridge + chin + pleat;
                    verts.Add(new Vector3(x, y, z));
                    uvs.Add(new Vector2(u, v));
                }
            }

            for (int i = 0; i < frontVertCount; i++)
            {
                verts.Add(verts[i]);
                uvs.Add(uvs[i]);
            }

            int stride = segU + 1;
            for (int iv = 0; iv < segV; iv++)
            {
                for (int iu = 0; iu < segU; iu++)
                {
                    int i0 = iv * stride + iu;
                    int i1 = i0 + 1;
                    int i2 = (iv + 1) * stride + iu;
                    int i3 = i2 + 1;
                    tris.Add(i0); tris.Add(i1); tris.Add(i2);
                    tris.Add(i1); tris.Add(i3); tris.Add(i2);

                    int b0 = frontVertCount + i0;
                    int b1 = frontVertCount + i1;
                    int b2 = frontVertCount + i2;
                    int b3 = frontVertCount + i3;
                    tris.Add(b0); tris.Add(b2); tris.Add(b1);
                    tris.Add(b1); tris.Add(b2); tris.Add(b3);
                }
            }

            var mesh = new Mesh { name = "SF4_HeadgearMask" };
            mesh.SetVertices(verts);
            mesh.SetUVs(0, uvs);
            mesh.SetTriangles(tris, 0);
            mesh.RecalculateNormals();
            mesh.RecalculateTangents();
            mesh.RecalculateBounds();
            return mesh;
        }

        private static Mesh BuildTaperedStripMesh(float widthStart, float widthEnd, float lengthDown, int segs)
        {
            int frontVertCount = (segs + 1) * 2;
            var verts = new List<Vector3>(frontVertCount * 2);
            var uvs = new List<Vector2>(frontVertCount * 2);
            var tris = new List<int>(segs * 12);
            for (int i = 0; i <= segs; i++)
            {
                float t = (float)i / segs;
                float hw = Mathf.Lerp(widthStart, widthEnd, t) * 0.5f;
                float y = -lengthDown * t;
                float z = -Mathf.Sin(t * Mathf.PI) * Mathf.Abs(lengthDown) * 0.08f;
                verts.Add(new Vector3(-hw, y, z));
                verts.Add(new Vector3(hw, y, z));
                uvs.Add(new Vector2(0f, t));
                uvs.Add(new Vector2(1f, t));
            }
            for (int i = 0; i < frontVertCount; i++)
            {
                verts.Add(verts[i]);
                uvs.Add(uvs[i]);
            }
            for (int i = 0; i < segs; i++)
            {
                int i0 = i * 2;
                int i1 = i0 + 1;
                int i2 = i0 + 2;
                int i3 = i0 + 3;
                tris.Add(i0); tris.Add(i2); tris.Add(i1);
                tris.Add(i1); tris.Add(i2); tris.Add(i3);

                int b0 = frontVertCount + i0;
                int b1 = frontVertCount + i1;
                int b2 = frontVertCount + i2;
                int b3 = frontVertCount + i3;
                tris.Add(b0); tris.Add(b1); tris.Add(b2);
                tris.Add(b1); tris.Add(b3); tris.Add(b2);
            }
            var mesh = new Mesh { name = "SF4_HeadgearRibbon" };
            mesh.SetVertices(verts);
            mesh.SetUVs(0, uvs);
            mesh.SetTriangles(tris, 0);
            mesh.RecalculateNormals();
            mesh.RecalculateTangents();
            mesh.RecalculateBounds();
            return mesh;
        }

        private static void DestroySafe(UnityEngine.Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Destroy(obj);
            else DestroyImmediate(obj);
        }

        private void CleanupHeadgearOnly()
        {
            if (pivotRoot != null)
            {
                DestroySafe(pivotRoot.gameObject);
                pivotRoot = null;
            }
            for (int i = 0; i < ownedMeshes.Count; i++) DestroySafe(ownedMeshes[i]);
            ownedMeshes.Clear();
            for (int i = 0; i < ownedMaterials.Count; i++) DestroySafe(ownedMaterials[i]);
            ownedMaterials.Clear();
        }

        private void OnDestroy()
        {
            CleanupHeadgearOnly();
            if (mountedSignatureWeaponGo != null)
            {
                DestroySafe(mountedSignatureWeaponGo);
                mountedSignatureWeaponGo = null;
            }
        }
    }
}
