using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Modular toggleable Eastern headgear rig mounted to each warrior's Head bone.
    /// Supports both authored FBX/GLB headgear submeshes (detected by naming convention)
    /// and sculpted PBR fallback headgear meshes so players can manually toggle wearing
    /// or removing each hero's bamboo hat / war helm / face mask / reaver hood in both
    /// the lobby and mid-combat to inspect the full likeness head underneath.
    /// </summary>
    public sealed class SF4HeadgearRig : MonoBehaviour
    {
        private HeroId hero;
        private Transform headBone;
        private Transform pivotRoot;
        private readonly List<GameObject> authoredHeadgearNodes = new List<GameObject>(4);
        private readonly List<Transform> swayNodes = new List<Transform>(4);
        private readonly List<Quaternion> swayBaseLocalRots = new List<Quaternion>(4);
        private readonly List<Mesh> ownedMeshes = new List<Mesh>(8);
        private readonly List<Material> ownedMaterials = new List<Material>(6);

        private bool isWorn = true;
        private bool hiddenByAlternateForm;
        private float currentVisualWeight = 1f;
        private float targetVisualWeight = 1f;
        private float swayClock;

        public bool IsWorn => isWorn;
        public bool IsEffectivelyVisible => isWorn && !hiddenByAlternateForm;
        public Transform PivotRoot => pivotRoot;

        public void Bind(HeroId heroId, Transform modelRoot, Transform targetHeadBone, bool initiallyWorn = true)
        {
            CleanupOwned();
            authoredHeadgearNodes.Clear();
            swayNodes.Clear();
            swayBaseLocalRots.Clear();

            hero = heroId;
            headBone = targetHeadBone;
            isWorn = initiallyWorn;
            hiddenByAlternateForm = false;
            currentVisualWeight = initiallyWorn ? 1f : 0f;
            targetVisualWeight = currentVisualWeight;

            if (modelRoot == null || headBone == null) return;

            // 1. Discover any authored headgear child meshes on incoming FBX/GLB models first.
            DetectAuthoredHeadgear(modelRoot);

            // 2. If the model has no pre-authored headgear nodes, attach sculpted PBR headgear
            // calibrated dynamically to the exact world head-mesh center & upright orientation.
            if (authoredHeadgearNodes.Count == 0)
            {
                CreateSculptedHeadgear(modelRoot, headBone, heroId);
            }

            ApplyVisibilityImmediate(IsEffectivelyVisible);
        }

        public void SetWorn(bool worn, bool instant = false)
        {
            isWorn = worn;
            targetVisualWeight = IsEffectivelyVisible ? 1f : 0f;
            if (instant)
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
        }

        private void LateUpdate()
        {
            float dt = Mathf.Min(0.05f, Time.unscaledDeltaTime);

            // Smooth equip/unequip scale pop (0.14s) so manual toggling feels tactile and crisp.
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

            // Lightweight secondary wind & combat sway for tassels, plumes, and headband ribbons.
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
            if (pivotRoot != null) pivotRoot.gameObject.SetActive(active);
            for (int i = 0; i < authoredHeadgearNodes.Count; i++)
            {
                if (authoredHeadgearNodes[i] != null) authoredHeadgearNodes[i].SetActive(active);
            }
        }

        private void DetectAuthoredHeadgear(Transform modelRoot)
        {
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                if (t == null || t == modelRoot) continue;
                string lower = t.name.ToLowerInvariant();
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
        /// Identifies modular headgear renderers (authored or sculpted) so hero height normalization
        /// ignores tall bamboo hats / helmet plumes without accidentally excluding torso armor meshes.
        /// </summary>
        public static bool IsHeadgearRenderer(Renderer r)
        {
            if (r == null) return false;
            Transform cur = r.transform;
            while (cur != null)
            {
                string n = cur.name;
                if (n.StartsWith("SF4_HeadgearPivot_", StringComparison.Ordinal))
                    return true;
                string lower = n.ToLowerInvariant();
                if (lower.StartsWith("headgear_", StringComparison.Ordinal)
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

        private void CreateSculptedHeadgear(Transform modelRoot, Transform targetHead, HeroId heroId)
        {
            // Compute upright head center & radius directly from the actual head mesh bounds
            // so headgear sits flush on current GLBs AND any future Mixamo/Sketchfab Humanoid FBX.
            Vector3 up = modelRoot.up.sqrMagnitude > 0.01f ? modelRoot.up.normalized : Vector3.up;
            Vector3 modelFwd = modelRoot.forward.sqrMagnitude > 0.01f ? modelRoot.forward.normalized : Vector3.forward;
            if (Mathf.Abs(Vector3.Dot(modelFwd, up)) > 0.95f) modelFwd = Vector3.forward;
            modelFwd = Vector3.ProjectOnPlane(modelFwd, up).normalized;

            Vector3 headFwdFlat = Vector3.ProjectOnPlane(targetHead.forward, up);
            Vector3 fwd = (headFwdFlat.sqrMagnitude > 0.04f && Vector3.Dot(headFwdFlat.normalized, modelFwd) > 0.25f)
                ? headFwdFlat.normalized
                : modelFwd;

            Vector3 headCenterWorld = targetHead.position + up * 0.072f + fwd * 0.012f;
            float headHalfWidth = 0.092f;
            float headTopY = headCenterWorld.y + 0.115f;
            float headBottomY = headCenterWorld.y - 0.110f;
            float faceFrontDist = 0.105f;

            if (TryMeasureHeadMeshBounds(modelRoot, targetHead, out Bounds hb))
            {
                headCenterWorld = new Vector3(hb.center.x, hb.center.y, hb.center.z);
                headHalfWidth = Mathf.Clamp(Mathf.Min(hb.extents.x, hb.extents.z), 0.078f, 0.112f);
                headTopY = hb.max.y;
                headBottomY = hb.min.y;
                // Compute signed distance along forward to the frontmost point of the head AABB.
                Vector3 toCenter = hb.center - headCenterWorld;
                float projExt = Mathf.Abs(fwd.x) * hb.extents.x + Mathf.Abs(fwd.y) * hb.extents.y + Mathf.Abs(fwd.z) * hb.extents.z;
                faceFrontDist = Mathf.Clamp(Vector3.Dot(toCenter, fwd) + projExt, 0.095f, 0.135f);
            }

            // Create upright pivot at headCenterWorld and parent into headBone preserving world transform.
            var pivotGo = new GameObject($"SF4_HeadgearPivot_{heroId}");
            pivotRoot = pivotGo.transform;
            pivotRoot.position = headCenterWorld;
            pivotRoot.rotation = Quaternion.LookRotation(fwd, up);
            pivotRoot.SetParent(targetHead, worldPositionStays: true);

            // Convert world measurements into pivot local scale units (accounts for hero height scaling!).
            float lossyScale = Mathf.Max(0.25f, pivotRoot.lossyScale.y);
            float r = headHalfWidth / lossyScale;
            float topH = Mathf.Clamp((headTopY - headCenterWorld.y) / lossyScale, r * 0.95f, r * 1.45f);
            float chinH = Mathf.Clamp((headCenterWorld.y - headBottomY) / lossyScale, r * 0.85f, r * 1.35f);
            float noseZ = Mathf.Clamp(faceFrontDist / lossyScale, r * 0.95f, r * 1.42f);

            switch (heroId)
            {
                case HeroId.WuYong:
                    BuildWuYongKasaAndOniMask(pivotRoot, r, topH, chinH, noseZ);
                    break;
                case HeroId.XuXiao:
                    BuildXuXiaoMingguangWarHelm(pivotRoot, r, topH, chinH, noseZ);
                    break;
                case HeroId.SunDeng:
                    BuildSunDengMartialHeadbandAndVeil(pivotRoot, r, topH, chinH, noseZ);
                    break;
                default:
                    BuildLiuQuanweiShadowHoodAndSpiritMask(pivotRoot, r, topH, chinH, noseZ);
                    break;
            }
        }

        private static bool TryMeasureHeadMeshBounds(Transform modelRoot, Transform targetHead, out Bounds combined)
        {
            combined = default;
            bool found = false;
            foreach (Renderer r in modelRoot.GetComponentsInChildren<Renderer>(true))
            {
                if (r == null || !r.enabled) continue;
                string n = r.name.ToLowerInvariant();
                bool isHeadRenderer = n.Contains("headdonor")
                    || n.Contains("providedhead")
                    || n.Contains("liu head")
                    || n == "mesh_0"
                    || (n.Contains("head") && !n.Contains("headgear") && !n.Contains("shadow"));
                if (!isHeadRenderer) continue;

                Bounds b = r.bounds;
                if (b.size.y < 0.12f || b.size.y > 0.45f) continue;
                if (Vector3.Distance(b.center, targetHead.position) > 0.35f) continue;
                if (!found) { combined = b; found = true; }
                else combined.Encapsulate(b);
            }
            return found;
        }

        // ── 1. 吴庸：苍竹浪客斗笠 + 漆黑修罗半面具 ───────────────────────────────
        private void BuildWuYongKasaAndOniMask(Transform parent, float r, float topH, float chinH, float noseZ)
        {
            Material matBamboo = CreatePbrMaterial("SF4_HG_BambooKasa", new Color(0.32f, 0.24f, 0.14f, 1f), metallic: 0.05f, roughness: 0.72f, edgeWear: 0.12f);
            Material matLacquer = CreatePbrMaterial("SF4_HG_BlackLacquer", new Color(0.08f, 0.085f, 0.10f, 1f), metallic: 0.55f, roughness: 0.30f, edgeWear: 0.48f, aniso: 0.45f);
            Material matCrimson = CreatePbrMaterial("SF4_HG_CrimsonSilk", new Color(0.68f, 0.11f, 0.09f, 1f), metallic: 0.08f, roughness: 0.55f);
            Material matGold = CreatePbrMaterial("SF4_HG_AntiqueGold", new Color(0.78f, 0.60f, 0.28f, 1f), metallic: 0.88f, roughness: 0.26f, edgeWear: 0.35f);

            // Curved concave conical Ronin Kasa straw hat (sits slightly angled forward over the brow!)
            var hatHolder = new GameObject("KasaHat").transform;
            hatHolder.SetParent(parent, false);
            hatHolder.localPosition = new Vector3(0f, topH * 0.48f, -r * 0.04f);
            hatHolder.localRotation = Quaternion.Euler(7.5f, 0f, 0f);

            // Profile (radius, y) from apex to outer curved brim
            var kasaProfile = new Vector2[]
            {
                new Vector2(0.004f, r * 1.42f),
                new Vector2(r * 0.32f, r * 1.24f),
                new Vector2(r * 0.88f, r * 0.96f),
                new Vector2(r * 1.62f, r * 0.60f),
                new Vector2(r * 2.38f, r * 0.26f),
                new Vector2(r * 2.98f, r * 0.02f),
                new Vector2(r * 3.12f, -r * 0.05f),
                new Vector2(r * 3.04f, -r * 0.10f),
                new Vector2(r * 2.35f, r * 0.18f),
                new Vector2(r * 1.20f, r * 0.64f),
                new Vector2(r * 0.88f, r * 0.35f)
            };
            AddPart(hatHolder, "KasaDome", BuildLatheMesh(kasaProfile, 36, doubleSided: true), matBamboo);

            // Dark lacquered outer reinforcement ring
            var rimProfile = new Vector2[]
            {
                new Vector2(r * 2.94f, r * 0.05f),
                new Vector2(r * 3.16f, -r * 0.04f),
                new Vector2(r * 3.10f, -r * 0.13f),
                new Vector2(r * 2.88f, -r * 0.04f),
                new Vector2(r * 2.94f, r * 0.05f)
            };
            AddPart(hatHolder, "KasaRim", BuildLatheMesh(rimProfile, 36, doubleSided: false), matLacquer);

            // Top crimson cord knot & antique gold finial cap
            var capProfile = new Vector2[]
            {
                new Vector2(0.002f, r * 1.50f),
                new Vector2(r * 0.24f, r * 1.44f),
                new Vector2(r * 0.36f, r * 1.26f),
                new Vector2(r * 0.28f, r * 1.22f)
            };
            AddPart(hatHolder, "KasaFinial", BuildLatheMesh(capProfile, 20, doubleSided: false), matGold);

            // Hanging crimson wind-tassel cord from left brim edge
            var tasselRoot = new GameObject("KasaTasselSway").transform;
            tasselRoot.SetParent(hatHolder, false);
            tasselRoot.localPosition = new Vector3(-r * 1.22f, r * 0.30f, r * 0.18f);
            AddPart(tasselRoot, "TasselCord", BuildTaperedStripMesh(r * 0.14f, r * 0.22f, r * 1.45f, 6), matCrimson);
            RegisterSwayNode(tasselRoot);

            // Sculpted obsidian Oni lower half-mask (Mempo) hugging nose-bridge & jaw cleanly
            var maskMesh = BuildContouredMaskMesh(
                radiusX: r * 1.07f,
                radiusZ: noseZ * 1.08f,
                yBottom: -chinH * 0.94f,
                yTop: r * 0.10f,
                arcHalfDeg: 82f,
                noseRidgeOut: r * 0.16f,
                chinPointOut: r * 0.10f,
                eyeholeCutout: false);
            AddPart(parent, "OniHalfMask", maskMesh, matLacquer);

            // Antique-gold cheek fang trim on the Oni half-mask
            var trimMesh = BuildContouredMaskMesh(
                radiusX: r * 1.10f,
                radiusZ: noseZ * 1.12f,
                yBottom: -chinH * 0.56f,
                yTop: -chinH * 0.36f,
                arcHalfDeg: 64f,
                noseRidgeOut: r * 0.14f,
                chinPointOut: r * 0.06f,
                eyeholeCutout: false);
            AddPart(parent, "OniMaskGoldTrim", trimMesh, matGold);
        }

        // ── 2. 徐骁：玄铁明光重盔 + 朱漆战面甲 ───────────────────────────────────
        private void BuildXuXiaoMingguangWarHelm(Transform parent, float r, float topH, float chinH, float noseZ)
        {
            Material matIron = CreatePbrMaterial("SF4_HG_ForgedIron", new Color(0.14f, 0.15f, 0.18f, 1f), metallic: 0.86f, roughness: 0.28f, edgeWear: 0.65f, aniso: 0.70f);
            Material matGold = CreatePbrMaterial("SF4_HG_ImperialGold", new Color(0.84f, 0.66f, 0.30f, 1f), metallic: 0.92f, roughness: 0.22f, edgeWear: 0.42f);
            Material matCrimson = CreatePbrMaterial("SF4_HG_WarPlume", new Color(0.76f, 0.12f, 0.10f, 1f), metallic: 0.06f, roughness: 0.58f);

            // Domed Ming-Guang helmet bowl (sits solidly over upper cranium with sweeping brow peak)
            var domeProfile = new Vector2[]
            {
                new Vector2(0.004f, topH * 1.24f),
                new Vector2(r * 0.42f, topH * 1.18f),
                new Vector2(r * 0.88f, topH * 0.96f),
                new Vector2(r * 1.16f, topH * 0.52f),
                new Vector2(r * 1.22f, r * 0.22f),
                new Vector2(r * 1.28f, r * 0.12f),
                new Vector2(r * 1.16f, r * 0.12f)
            };
            AddPart(parent, "MingguangDome", BuildLatheMesh(domeProfile, 32, doubleSided: true), matIron);

            // Golden brow band + front central helm peak
            var browProfile = new Vector2[]
            {
                new Vector2(r * 1.20f, r * 0.32f),
                new Vector2(r * 1.29f, r * 0.22f),
                new Vector2(r * 1.29f, r * 0.12f),
                new Vector2(r * 1.20f, r * 0.12f)
            };
            AddPart(parent, "HelmBrowBand", BuildLatheMesh(browProfile, 32, doubleSided: false), matGold);

            // Swept twin golden Maedate forehead horns
            for (int side = -1; side <= 1; side += 2)
            {
                var horn = new GameObject(side < 0 ? "HelmCrestL" : "HelmCrestR").transform;
                horn.SetParent(parent, false);
                horn.localPosition = new Vector3(side * r * 0.18f, topH * 0.62f, noseZ * 1.05f);
                horn.localRotation = Quaternion.Euler(-22f, side * 18f, side * -38f);
                AddPart(horn, "HornBlade", BuildTaperedStripMesh(r * 0.26f, r * 0.04f, -r * 1.15f, 5), matGold);
            }

            // Flared lamellar neck & ear guard (Shikoro) covering the back & sides
            var neckGuard = BuildContouredMaskMesh(
                radiusX: r * 1.32f,
                radiusZ: r * 1.32f,
                yBottom: -chinH * 0.72f,
                yTop: r * 0.26f,
                arcHalfDeg: 118f,
                noseRidgeOut: r * 0.14f,
                chinPointOut: r * 0.20f,
                eyeholeCutout: false);
            var ngNode = AddPart(parent, "HelmNeckGuard", neckGuard, matIron);
            ngNode.localRotation = Quaternion.Euler(0f, 180f, 0f);

            // Sculpted forged lower battle-visor mask
            var visor = BuildContouredMaskMesh(
                radiusX: r * 1.10f,
                radiusZ: noseZ * 1.12f,
                yBottom: -chinH * 0.96f,
                yTop: r * 0.14f,
                arcHalfDeg: 86f,
                noseRidgeOut: r * 0.18f,
                chinPointOut: r * 0.12f,
                eyeholeCutout: false);
            AddPart(parent, "IronBattleVisor", visor, matIron);

            // Crimson horsehair war-plume swaying off the apex spike
            var plumePivot = new GameObject("HelmPlumeSway").transform;
            plumePivot.SetParent(parent, false);
            plumePivot.localPosition = new Vector3(0f, topH * 1.24f, -r * 0.08f);
            plumePivot.localRotation = Quaternion.Euler(36f, 0f, 0f);
            AddPart(plumePivot, "PlumeTail", BuildTaperedStripMesh(r * 0.24f, r * 0.42f, r * 1.75f, 8), matCrimson);
            RegisterSwayNode(plumePivot);
        }

        // ── 3. 孙登：赤金武僧战纹头箍 + 暗墨蒙面巾 ──────────────────────────────
        private void BuildSunDengMartialHeadbandAndVeil(Transform parent, float r, float topH, float chinH, float noseZ)
        {
            Material matCrimson = CreatePbrMaterial("SF4_HG_MartialBand", new Color(0.74f, 0.14f, 0.10f, 1f), metallic: 0.08f, roughness: 0.56f);
            Material matGold = CreatePbrMaterial("SF4_HG_BronzeMedallion", new Color(0.86f, 0.68f, 0.30f, 1f), metallic: 0.90f, roughness: 0.24f, edgeWear: 0.38f);
            Material matCharcoal = CreatePbrMaterial("SF4_HG_ShadowVeil", new Color(0.11f, 0.115f, 0.13f, 1f), metallic: 0.05f, roughness: 0.82f);

            // Layered martial headband circling the brow cleanly above the eyes
            var bandProfile = new Vector2[]
            {
                new Vector2(r * 1.07f, topH * 0.62f),
                new Vector2(r * 1.15f, topH * 0.54f),
                new Vector2(r * 1.15f, topH * 0.32f),
                new Vector2(r * 1.07f, topH * 0.26f)
            };
            AddPart(parent, "MartialHeadband", BuildLatheMesh(bandProfile, 32, doubleSided: true), matCrimson);

            // Antique-gold front forehead emblem plate
            var crest = BuildContouredMaskMesh(
                radiusX: r * 1.18f,
                radiusZ: noseZ * 1.14f,
                yBottom: topH * 0.30f,
                yTop: topH * 0.60f,
                arcHalfDeg: 26f,
                noseRidgeOut: r * 0.06f,
                chinPointOut: 0f,
                eyeholeCutout: false);
            AddPart(parent, "HeadbandMedallion", crest, matGold);

            // Twin flowing back silk headband tails driven by secondary sway
            for (int side = -1; side <= 1; side += 2)
            {
                var tailPivot = new GameObject(side < 0 ? "HeadbandTailL" : "HeadbandTailR").transform;
                tailPivot.SetParent(parent, false);
                tailPivot.localPosition = new Vector3(side * r * 0.20f, topH * 0.36f, -r * 1.12f);
                tailPivot.localRotation = Quaternion.Euler(22f, side * 14f, side * -12f);
                AddPart(tailPivot, "SilkRibbon", BuildTaperedStripMesh(r * 0.22f, r * 0.34f, r * (side < 0 ? 2.25f : 1.85f), 8), matCrimson);
                RegisterSwayNode(tailPivot);
            }

            // Contoured dark cloth martial face-veil covering nose & chin (eyes sharp and unobstructed)
            var veil = BuildContouredMaskMesh(
                radiusX: r * 1.08f,
                radiusZ: noseZ * 1.08f,
                yBottom: -chinH * 0.95f,
                yTop: r * 0.08f,
                arcHalfDeg: 92f,
                noseRidgeOut: r * 0.14f,
                chinPointOut: r * 0.08f,
                eyeholeCutout: false);
            AddPart(parent, "MartialFaceVeil", veil, matCharcoal);
        }

        // ── 4. 刘泉纬：幽冥玄兜帽 + 暗金裂纹鬼面 ────────────────────────────────
        private void BuildLiuQuanweiShadowHoodAndSpiritMask(Transform parent, float r, float topH, float chinH, float noseZ)
        {
            Material matHood = CreatePbrMaterial("SF4_HG_ReaverHood", new Color(0.085f, 0.08f, 0.11f, 1f), metallic: 0.10f, roughness: 0.78f);
            Material matMask = CreatePbrMaterial("SF4_HG_ObsidianMask", new Color(0.11f, 0.105f, 0.135f, 1f), metallic: 0.62f, roughness: 0.26f, edgeWear: 0.55f, aniso: 0.50f);
            Material matGoldGlow = CreatePbrMaterial("SF4_HG_KintsugiGold", new Color(0.86f, 0.66f, 0.26f, 1f), metallic: 0.90f, roughness: 0.22f, emission: new Color(0.45f, 0.24f, 0.06f, 1f));

            // Draped shadow-reaver hood cowl framing top, back & sides with pointed brow canopy
            var cowl = BuildContouredMaskMesh(
                radiusX: r * 1.30f,
                radiusZ: r * 1.38f,
                yBottom: -chinH * 0.88f,
                yTop: topH * 1.28f,
                arcHalfDeg: 138f,
                noseRidgeOut: r * 0.26f,
                chinPointOut: r * 0.18f,
                eyeholeCutout: false);
            var cowlNode = AddPart(parent, "ReaverHoodCowl", cowl, matHood);
            cowlNode.localRotation = Quaternion.Euler(0f, 180f, 0f);

            // Upper hood canopy dome
            var hoodCap = new Vector2[]
            {
                new Vector2(0.005f, topH * 1.32f),
                new Vector2(r * 0.58f, topH * 1.24f),
                new Vector2(r * 1.12f, topH * 0.94f),
                new Vector2(r * 1.32f, topH * 0.42f),
                new Vector2(r * 1.24f, topH * 0.36f)
            };
            AddPart(parent, "ReaverHoodCrown", BuildLatheMesh(hoodCap, 28, doubleSided: true), matHood);

            // Angular full/three-quarter obsidian spirit mask covering the face
            var spiritMask = BuildContouredMaskMesh(
                radiusX: r * 1.08f,
                radiusZ: noseZ * 1.11f,
                yBottom: -chinH * 0.92f,
                yTop: topH * 0.72f,
                arcHalfDeg: 78f,
                noseRidgeOut: r * 0.20f,
                chinPointOut: r * 0.14f,
                eyeholeCutout: false);
            AddPart(parent, "ObsidianSpiritMask", spiritMask, matMask);

            // Kintsugi antique-gold brow & cheek filigree ridge across the mask
            var kintsugiRidge = BuildContouredMaskMesh(
                radiusX: r * 1.11f,
                radiusZ: noseZ * 1.15f,
                yBottom: r * 0.10f,
                yTop: r * 0.26f,
                arcHalfDeg: 58f,
                noseRidgeOut: r * 0.22f,
                chinPointOut: r * 0.06f,
                eyeholeCutout: false);
            AddPart(parent, "MaskKintsugiGold", kintsugiRidge, matGoldGlow);

            // Twin trailing torn shadow cowl tails at the nape
            for (int side = -1; side <= 1; side += 2)
            {
                var tail = new GameObject(side < 0 ? "ReaverRibbonL" : "ReaverRibbonR").transform;
                tail.SetParent(parent, false);
                tail.localPosition = new Vector3(side * r * 0.45f, -chinH * 0.35f, -r * 1.18f);
                tail.localRotation = Quaternion.Euler(14f, side * 12f, side * -8f);
                AddPart(tail, "ShadowTail", BuildTaperedStripMesh(r * 0.28f, r * 0.08f, r * 2.15f, 7), matHood);
                RegisterSwayNode(tail);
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
            Color? emission = null)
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
            if (m.HasProperty("_Cull")) m.SetFloat("_Cull", 2f); // Back-face cull cleanly separates duplicated front/back shells with zero z-fighting
            if (emission.HasValue && m.HasProperty("_EmissionColor"))
            {
                m.SetColor("_EmissionColor", emission.Value);
                m.EnableKeyword("_EMISSION");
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
                    // Outward-facing winding (top->bottom profile => Cross(i2-i0, i1-i0) points outward + upward).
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
            float chinPointOut,
            bool eyeholeCutout)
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
                float y = Mathf.Lerp(yBottom, yTop, v);
                // Natural jawline taper toward bottom & subtle temple taper toward top
                float taper = 1f - 0.18f * Mathf.Pow(1f - v, 1.8f) - 0.08f * Mathf.Pow(v, 2.2f);
                for (int iu = 0; iu <= segU; iu++)
                {
                    float u = (float)iu / segU;
                    float ang = Mathf.Lerp(-arcRad, arcRad, u);
                    float centerBell = Mathf.Exp(-Mathf.Pow((u - 0.5f) * 3.8f, 2f));
                    float ridge = noseRidgeOut * centerBell * Mathf.Sin(v * Mathf.PI);
                    float chin = chinPointOut * centerBell * (1f - v);
                    float x = Mathf.Sin(ang) * radiusX * taper;
                    float z = Mathf.Cos(ang) * radiusZ * taper + ridge + chin;
                    verts.Add(new Vector3(x, y, z));
                    uvs.Add(new Vector2(u, v));
                }
            }

            // Duplicate vertices for inner shell so front & back normals remain crisp and outward/inward respectively.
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
                    if (eyeholeCutout && iv == segV - 2 && (iu == 5 || iu == 6 || iu == segU - 6 || iu == segU - 7))
                        continue;
                    int i0 = iv * stride + iu;
                    int i1 = i0 + 1;
                    int i2 = (iv + 1) * stride + iu;
                    int i3 = i2 + 1;
                    // Outward +Z normal: Cross(i1-i0 (+X), i2-i0 (+Y)) = +Z.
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

        private void CleanupOwned()
        {
            if (pivotRoot != null)
            {
                Destroy(pivotRoot.gameObject);
                pivotRoot = null;
            }
            for (int i = 0; i < ownedMeshes.Count; i++)
            {
                if (ownedMeshes[i] != null) Destroy(ownedMeshes[i]);
            }
            ownedMeshes.Clear();
            for (int i = 0; i < ownedMaterials.Count; i++)
            {
                if (ownedMaterials[i] != null) Destroy(ownedMaterials[i]);
            }
            ownedMaterials.Clear();
        }

        private void OnDestroy()
        {
            CleanupOwned();
        }
    }
}
