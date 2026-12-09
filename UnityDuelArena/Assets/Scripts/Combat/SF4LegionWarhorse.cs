using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Monumental sculpted 3D PBR gothic armored warhorse (1.22x destrier scale) for King of the Legion (Xu Xiao)
    /// Round-1 spotlight entrance — 1:1 Unity URP 14 port of Swift's `DuelLegionWarhorseNode`:
    /// - Hindquarters rear-pivot (`bodyPivot`) so rearing lifts naturally off the hind legs!
    /// - Layered 5-plate steel crinet neck armor, beveled peytral + gold Legion cross crest, crupper armor,
    ///   draped crimson caparison + gold-hemmed side skirts + flanchards + leather stirrup straps & gold stirrup rings,
    ///   high-cantle & high-pommel gothic war-saddle, 3-part equine head (cranium + tapered cone muzzle + jaw)
    ///   + spiked gothic chanfron + glowing spectral cyan eyes + cheek plates + pointed ears,
    ///   3-ribbon flowing spectral mane + 3-strand spectral tail, 4 articulated TWO-SEGMENT armored legs
    ///   with knee spheres, steel greaves & gold-rimmed hooves, plus live GPU spectral cyan hoof embers!
    /// - Local `+Z` faces forward; rotates cleanly via Euler Y (`+90°` / `-90°`) with ZERO negative scale.
    /// </summary>
    public sealed class SF4LegionWarhorse
    {
        public readonly GameObject Root;

        private readonly Transform scalePivot;
        private readonly Transform bodyPivot;
        private readonly Transform neckPivot;
        private readonly Transform tailPivot;
        private readonly Transform frontLeftUpper;
        private readonly Transform frontLeftLower;
        private readonly Transform frontRightUpper;
        private readonly Transform frontRightLower;
        private readonly Transform backLeftUpper;
        private readonly Transform backLeftLower;
        private readonly Transform backRightUpper;
        private readonly Transform backRightLower;
        private readonly ParticleSystem hoofEmbers;
        private readonly List<Renderer> renderers = new();
        private readonly List<Material> ownedMaterials = new();
        private readonly List<Mesh> ownedMeshes = new();
        private MaterialPropertyBlock mpb;

        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");
        private static readonly int RimIntensityProp = Shader.PropertyToID("_RimIntensity");

        public SF4LegionWarhorse(Transform parent, int sideIndex)
        {
            Root = new GameObject($"SF4_LegionWarhorse_{sideIndex}");
            Root.transform.SetParent(parent, false);

            var scaleGo = new GameObject("ScalePivot");
            scaleGo.transform.SetParent(Root.transform, false);
            scaleGo.transform.localScale = Vector3.one * 1.22f;
            scalePivot = scaleGo.transform;

            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            Material coatMat = MakePbr(pbr, "WarhorseCoat", new Color(0.075f, 0.082f, 0.105f, 1f), 0.14f, 0.52f, Color.black, 0.18f);
            Material bardingMat = MakePbr(pbr, "WarhorseBarding", new Color(0.22f, 0.25f, 0.33f, 1f), 0.90f, 0.24f, Color.black, 0.34f);
            Material darkSteelMat = MakePbr(pbr, "WarhorseDarkSteel", new Color(0.13f, 0.16f, 0.22f, 1f), 0.88f, 0.30f, Color.black, 0.28f);
            Material trimMat = MakePbr(pbr, "WarhorseGoldTrim", new Color(0.84f, 0.72f, 0.40f, 1f), 0.94f, 0.20f, Color.black, 0.24f);
            Material clothMat = MakePbr(pbr, "WarhorseCrimsonCloth", new Color(0.42f, 0.08f, 0.11f, 1f), 0.04f, 0.82f, Color.black, 0.16f);
            Material leatherMat = MakePbr(pbr, "WarhorseLeather", new Color(0.17f, 0.10f, 0.08f, 1f), 0.08f, 0.68f, Color.black, 0.12f);
            Material spectralMat = MakePbr(pbr, "WarhorseSpectral", new Color(0.18f, 0.84f, 0.98f, 1f), 0.10f, 0.30f, new Color(0.42f, 1.85f, 2.35f, 1f), 0.65f);

            Mesh peytralTorus = TrackMesh(BuildTorusMesh(0.34f, 0.022f, 22, 10));
            Mesh croupTorus = TrackMesh(BuildTorusMesh(0.33f, 0.020f, 22, 10));
            Mesh stirrupTorus = TrackMesh(BuildTorusMesh(0.062f, 0.013f, 16, 8));
            Mesh muzzleCone = TrackMesh(BuildConeMesh(0.125f, 0.072f, 0.44f, 16));
            Mesh spikeCone = TrackMesh(BuildConeMesh(0.032f, 0.006f, 0.18f, 12));
            Mesh earCone = TrackMesh(BuildConeMesh(0.036f, 0.008f, 0.15f, 10));

            // Rear pivot at hindquarters hip level so rearing rotates naturally around the hind legs!
            // Mapping from Swift (+X fwd, +Y up, +Z right) -> Unity (+Z fwd, +Y up, -X right)
            bodyPivot = new GameObject("BodyPivot").transform;
            bodyPivot.SetParent(scalePivot, false);
            bodyPivot.localPosition = new Vector3(0f, 1.09f, -0.34f);

            // Muscular barrel torso + withers rise
            AddPrimitive(PrimitiveType.Capsule, "Barrel", bodyPivot, new Vector3(0f, 0.04f, 0.34f), new Vector3(0.66f, 0.76f, 0.66f), Quaternion.Euler(90f, 0f, 0f), coatMat, true);
            AddPrimitive(PrimitiveType.Sphere, "Withers", bodyPivot, new Vector3(0f, 0.17f, 0.72f), new Vector3(0.53f, 0.54f, 0.69f), Quaternion.identity, coatMat, true);

            // Heavy beveled gothic peytral (chest barding) + gold Legion cross crest
            AddPrimitive(PrimitiveType.Sphere, "PeytralChest", bodyPivot, new Vector3(0f, 0.06f, 0.84f), new Vector3(0.69f, 0.78f, 0.79f), Quaternion.identity, bardingMat, true);
            AddCustomMesh(peytralTorus, "PeytralTrim", bodyPivot, new Vector3(0f, 0.04f, 0.86f), Vector3.one, Quaternion.Euler(78f, 0f, 0f), trimMat, false);
            AddPrimitive(PrimitiveType.Cube, "LegionCrestV", bodyPivot, new Vector3(0f, 0.07f, 1.20f), new Vector3(0.065f, 0.28f, 0.045f), Quaternion.identity, trimMat, false);
            AddPrimitive(PrimitiveType.Cube, "LegionCrestH", bodyPivot, new Vector3(0f, 0.12f, 1.20f), new Vector3(0.20f, 0.06f, 0.045f), Quaternion.identity, trimMat, false);

            // Armored crupper (hindquarters gothic steel barding + gold rim)
            AddPrimitive(PrimitiveType.Sphere, "CroupArmor", bodyPivot, new Vector3(0f, 0.07f, -0.14f), new Vector3(0.67f, 0.71f, 0.80f), Quaternion.identity, bardingMat, true);
            AddCustomMesh(croupTorus, "CroupTrim", bodyPivot, new Vector3(0f, 0.05f, -0.16f), Vector3.one, Quaternion.Euler(102f, 0f, 0f), trimMat, false);

            // Draped crimson velvet caparison + gold-hemmed side skirts + gothic steel flanchards + twin stirrups
            AddPrimitive(PrimitiveType.Cube, "CaparisonTop", bodyPivot, new Vector3(0f, 0.12f, 0.32f), new Vector3(0.72f, 0.42f, 0.84f), Quaternion.identity, clothMat, true);
            for (int side = -1; side <= 1; side += 2)
            {
                float xSign = side;
                AddPrimitive(PrimitiveType.Cube, $"CaparisonSkirt_{side}", bodyPivot, new Vector3(xSign * 0.34f, -0.08f, 0.34f), new Vector3(0.045f, 0.34f, 1.24f), Quaternion.Euler(0f, 0f, -xSign * 8f), clothMat, false);
                AddPrimitive(PrimitiveType.Cube, $"SkirtGoldHem_{side}", bodyPivot, new Vector3(xSign * 0.365f, -0.25f, 0.34f), new Vector3(0.052f, 0.04f, 1.26f), Quaternion.identity, trimMat, false);
                AddPrimitive(PrimitiveType.Cube, $"Flanchard_{side}", bodyPivot, new Vector3(xSign * 0.355f, 0.06f, 0.34f), new Vector3(0.05f, 0.24f, 0.56f), Quaternion.identity, darkSteelMat, false);

                AddPrimitive(PrimitiveType.Cube, $"StirrupStrap_{side}", bodyPivot, new Vector3(xSign * 0.39f, 0.02f, 0.38f), new Vector3(0.022f, 0.42f, 0.04f), Quaternion.identity, leatherMat, false);
                AddCustomMesh(stirrupTorus, $"StirrupRing_{side}", bodyPivot, new Vector3(xSign * 0.40f, -0.20f, 0.38f), Vector3.one, Quaternion.Euler(90f, 0f, 0f), trimMat, false);
            }

            // High-cantle & high-pommel gothic war-saddle
            AddPrimitive(PrimitiveType.Cube, "SaddleSeat", bodyPivot, new Vector3(0f, 0.36f, 0.30f), new Vector3(0.52f, 0.10f, 0.54f), Quaternion.identity, leatherMat, false);
            AddPrimitive(PrimitiveType.Cube, "SaddlePommel", bodyPivot, new Vector3(0f, 0.45f, 0.56f), new Vector3(0.44f, 0.22f, 0.12f), Quaternion.Euler(14f, 0f, 0f), bardingMat, false);
            AddPrimitive(PrimitiveType.Cube, "SaddleCantle", bodyPivot, new Vector3(0f, 0.47f, 0.04f), new Vector3(0.48f, 0.26f, 0.12f), Quaternion.Euler(-15f, 0f, 0f), bardingMat, false);
            AddPrimitive(PrimitiveType.Cube, "SaddleCantleTrim", bodyPivot, new Vector3(0f, 0.59f, 0.02f), new Vector3(0.50f, 0.045f, 0.13f), Quaternion.Euler(-15f, 0f, 0f), trimMat, false);

            // Arched muscular neck + 5 overlapping steel crinet lames + 3 flowing spectral cyan mane ribbons
            neckPivot = new GameObject("NeckPivot").transform;
            neckPivot.SetParent(bodyPivot, false);
            neckPivot.localPosition = new Vector3(0f, 0.22f, 0.86f);

            AddPrimitive(PrimitiveType.Capsule, "NeckMuscle", neckPivot, new Vector3(0f, 0.32f, 0.22f), new Vector3(0.37f, 0.42f, 0.37f), Quaternion.Euler(32f, 0f, 0f), coatMat, true);

            for (int step = 0; step < 5; step++)
            {
                float frac = step / 4f;
                Material mat = (step % 2 == 0) ? bardingMat : darkSteelMat;
                AddPrimitive(PrimitiveType.Cube, $"CrinetPlate_{step}", neckPivot,
                    new Vector3(0f, 0.14f + frac * 0.44f, 0.09f + frac * 0.32f),
                    new Vector3(0.34f - frac * 0.08f, 0.14f, 0.15f),
                    Quaternion.Euler(33f - frac * 6f, 0f, 0f), mat, false);
            }

            for (int m = 0; m < 3; m++)
            {
                float fm = m;
                AddPrimitive(PrimitiveType.Cube, $"SpectralMane_{m}", neckPivot,
                    new Vector3((fm - 1f) * 0.045f, 0.34f + fm * 0.08f, 0.02f + fm * 0.06f),
                    new Vector3(0.05f, 0.62f - fm * 0.08f, 0.16f),
                    Quaternion.Euler(39f + fm * 4.5f, 0f, 0f), spectralMat, false);
            }

            // Sculpted 3-part equine head (cranium + tapered cone muzzle + jaw) + spiked gothic chanfron + glowing eyes + ears
            var headPivot = new GameObject("HeadPivot").transform;
            headPivot.SetParent(neckPivot, false);
            headPivot.localPosition = new Vector3(0f, 0.62f, 0.48f);
            headPivot.localRotation = Quaternion.Euler(26f, 0f, 0f);

            AddPrimitive(PrimitiveType.Sphere, "Cranium", headPivot, new Vector3(0f, 0.02f, 0.02f), new Vector3(0.27f, 0.30f, 0.36f), Quaternion.identity, coatMat, true);
            AddCustomMesh(muzzleCone, "Muzzle", headPivot, new Vector3(0f, -0.01f, 0.24f), Vector3.one, Quaternion.Euler(90f, 0f, 0f), coatMat, true);
            AddPrimitive(PrimitiveType.Sphere, "Jaw", headPivot, new Vector3(0f, -0.07f, 0.04f), new Vector3(0.19f, 0.19f, 0.28f), Quaternion.identity, coatMat, false);
            AddPrimitive(PrimitiveType.Cube, "Chanfron", headPivot, new Vector3(0f, 0.07f, 0.18f), new Vector3(0.21f, 0.13f, 0.44f), Quaternion.identity, bardingMat, true);
            AddCustomMesh(spikeCone, "ForeheadSpike", headPivot, new Vector3(0f, 0.18f, 0.12f), Vector3.one, Quaternion.Euler(20f, 0f, 0f), trimMat, false);

            for (int side = -1; side <= 1; side += 2)
            {
                float xSign = side;
                AddPrimitive(PrimitiveType.Sphere, $"SpectralEye_{side}", headPivot, new Vector3(xSign * 0.118f, 0.055f, 0.14f), Vector3.one * 0.068f, Quaternion.identity, spectralMat, false);
                AddPrimitive(PrimitiveType.Cube, $"CheekPlate_{side}", headPivot, new Vector3(xSign * 0.11f, -0.02f, 0.16f), new Vector3(0.035f, 0.09f, 0.22f), Quaternion.identity, trimMat, false);
                AddCustomMesh(earCone, $"Ear_{side}", headPivot, new Vector3(xSign * 0.068f, 0.18f, -0.04f), Vector3.one, Quaternion.Euler(-14f, 0f, 0f), darkSteelMat, false);
            }

            // Flowing 3-strand spectral tail
            tailPivot = new GameObject("TailPivot").transform;
            tailPivot.SetParent(bodyPivot, false);
            tailPivot.localPosition = new Vector3(0f, 0.16f, -0.38f);
            for (int s = 0; s < 3; s++)
            {
                float fs = s;
                AddPrimitive(PrimitiveType.Capsule, $"SpectralTail_{s}", tailPivot,
                    new Vector3((fs - 1f) * 0.055f, -0.28f - fs * 0.04f, -0.24f - fs * 0.05f),
                    new Vector3(0.136f - fs * 0.024f, 0.42f - fs * 0.04f, 0.136f - fs * 0.024f),
                    Quaternion.Euler(41f + fs * 3.5f, 0f, 0f), spectralMat, false);
            }

            // Four articulated TWO-SEGMENT legs with thigh plates, knees, steel greaves & gold-rimmed hooves
            BuildLeg("FL", bodyPivot, new Vector3(-0.23f, -0.14f, 0.78f), coatMat, bardingMat, darkSteelMat, trimMat, out frontLeftUpper, out frontLeftLower);
            BuildLeg("FR", bodyPivot, new Vector3( 0.23f, -0.14f, 0.78f), coatMat, bardingMat, darkSteelMat, trimMat, out frontRightUpper, out frontRightLower);
            BuildLeg("BL", bodyPivot, new Vector3(-0.23f, -0.14f, -0.14f), coatMat, bardingMat, darkSteelMat, trimMat, out backLeftUpper, out backLeftLower);
            BuildLeg("BR", bodyPivot, new Vector3( 0.23f, -0.14f, -0.14f), coatMat, bardingMat, darkSteelMat, trimMat, out backRightUpper, out backRightLower);

            // Live GPU Spectral Cyan Hoof Embers
            hoofEmbers = BuildHoofEmbers(Root.transform);
            Root.SetActive(false);
        }

        public void SetPrewarmVisible(bool active)
        {
            if (Root == null) return;
            if (active)
            {
                Root.SetActive(true);
                Root.transform.position = new Vector3(-40f, -20f, -20f);
                if (hoofEmbers != null)
                {
                    var em = hoofEmbers.emission;
                    em.rateOverTime = 2f;
                }
            }
            else
            {
                Hide();
            }
        }

        public void PoseGallop(float x, float facing, float time, float dissolve = 0f)
        {
            if (Root == null) return;
            Root.SetActive(true);
            float phase = time * 19.0f;
            float bounce = Mathf.Abs(Mathf.Sin(phase)) * 0.14f;
            Root.transform.position = new Vector3(x, bounce, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one;

            bodyPivot.localRotation = Quaternion.Euler(-Mathf.Sin(phase) * 6.3f, 0f, 0f);
            neckPivot.localRotation = Quaternion.Euler(Mathf.Sin(phase - 0.5f) * 7.5f, 0f, 0f);
            tailPivot.localRotation = Quaternion.Euler(-14f - Mathf.Sin(phase * 1.1f) * 14f, 0f, 0f);

            frontLeftUpper.localRotation = Quaternion.Euler(-Mathf.Sin(phase) * 42f, 0f, 0f);
            frontLeftLower.localRotation = Quaternion.Euler(Mathf.Max(0f, Mathf.Cos(phase)) * 50f, 0f, 0f);
            frontRightUpper.localRotation = Quaternion.Euler(-Mathf.Sin(phase + 0.9f) * 42f, 0f, 0f);
            frontRightLower.localRotation = Quaternion.Euler(Mathf.Max(0f, Mathf.Cos(phase + 0.9f)) * 50f, 0f, 0f);

            backLeftUpper.localRotation = Quaternion.Euler(-Mathf.Sin(phase + Mathf.PI) * 40f, 0f, 0f);
            backLeftLower.localRotation = Quaternion.Euler(-Mathf.Max(0f, Mathf.Cos(phase + Mathf.PI)) * 37f, 0f, 0f);
            backRightUpper.localRotation = Quaternion.Euler(-Mathf.Sin(phase + Mathf.PI + 0.9f) * 40f, 0f, 0f);
            backRightLower.localRotation = Quaternion.Euler(-Mathf.Max(0f, Mathf.Cos(phase + Mathf.PI + 0.9f)) * 37f, 0f, 0f);

            ApplySpectralState(dissolve, emberRate: 28f);
        }

        public void PoseRear(float x, float facing, float progress, float dissolve = 0f)
        {
            if (Root == null) return;
            Root.SetActive(true);
            float u = Mathf.Clamp01(progress);
            float rearEase = Mathf.Sin(Mathf.Min(1f, u * 1.15f) * Mathf.PI * 0.5f);
            Root.transform.position = new Vector3(x, 0f, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one * (1f - Mathf.Clamp01(dissolve) * 0.18f);

            bodyPivot.localRotation = Quaternion.Euler(-rearEase * 35.5f, 0f, 0f);
            neckPivot.localRotation = Quaternion.Euler(rearEase * 17.0f, 0f, 0f);
            tailPivot.localRotation = Quaternion.Euler(12f, 0f, 0f);

            float paw = Mathf.Sin(u * 14.0f) * 15f;
            frontLeftUpper.localRotation = Quaternion.Euler(-(41f + paw), 0f, 0f);
            frontLeftLower.localRotation = Quaternion.Euler(62f, 0f, 0f);
            frontRightUpper.localRotation = Quaternion.Euler(-(31f - paw), 0f, 0f);
            frontRightLower.localRotation = Quaternion.Euler(56f, 0f, 0f);

            backLeftUpper.localRotation = Quaternion.Euler(rearEase * 25f, 0f, 0f);
            backLeftLower.localRotation = Quaternion.Euler(-rearEase * 15f, 0f, 0f);
            backRightUpper.localRotation = Quaternion.Euler(rearEase * 25f, 0f, 0f);
            backRightLower.localRotation = Quaternion.Euler(-rearEase * 15f, 0f, 0f);

            ApplySpectralState(dissolve, emberRate: dissolve < 0.7f ? 18f : 0f);
        }

        public void Hide()
        {
            if (Root != null && Root.activeSelf) Root.SetActive(false);
            if (hoofEmbers != null)
            {
                var em = hoofEmbers.emission;
                em.rateOverTime = 0f;
            }
        }

        public void Dispose()
        {
            if (Root != null)
            {
                if (Application.isPlaying) Object.Destroy(Root);
                else Object.DestroyImmediate(Root);
            }
            for (int i = 0; i < ownedMaterials.Count; i++)
            {
                if (ownedMaterials[i] != null)
                {
                    if (Application.isPlaying) Object.Destroy(ownedMaterials[i]);
                    else Object.DestroyImmediate(ownedMaterials[i]);
                }
            }
            ownedMaterials.Clear();
            for (int i = 0; i < ownedMeshes.Count; i++)
            {
                if (ownedMeshes[i] != null)
                {
                    if (Application.isPlaying) Object.Destroy(ownedMeshes[i]);
                    else Object.DestroyImmediate(ownedMeshes[i]);
                }
            }
            ownedMeshes.Clear();
        }

        private void ApplySpectralState(float dissolve, float emberRate)
        {
            if (hoofEmbers != null)
            {
                var em = hoofEmbers.emission;
                em.rateOverTime = emberRate;
            }
            if (mpb == null) mpb = new MaterialPropertyBlock();
            float rimBoost = 0.35f + Mathf.Clamp01(dissolve) * 1.45f;
            mpb.SetFloat(ShadowBlendProp, 0.18f + Mathf.Clamp01(dissolve) * 0.78f);
            mpb.SetColor(RimColorProp, new Color(0.24f, 1.85f, 2.55f, 1f));
            mpb.SetFloat(RimIntensityProp, rimBoost);
            for (int i = 0; i < renderers.Count; i++)
            {
                if (renderers[i] != null) renderers[i].SetPropertyBlock(mpb);
            }
        }

        private void BuildLeg(
            string tag, Transform parent, Vector3 offset,
            Material coat, Material barding, Material darkSteel, Material hoof,
            out Transform upperPivot, out Transform lowerPivot)
        {
            upperPivot = new GameObject($"LegUpper_{tag}").transform;
            upperPivot.SetParent(parent, false);
            upperPivot.localPosition = offset;

            AddPrimitive(PrimitiveType.Capsule, $"Upper_{tag}", upperPivot, new Vector3(0f, -0.22f, 0f), new Vector3(0.184f, 0.25f, 0.184f), Quaternion.identity, coat, true);
            AddPrimitive(PrimitiveType.Cylinder, $"ThighPlate_{tag}", upperPivot, new Vector3(0f, -0.18f, 0f), new Vector3(0.196f, 0.13f, 0.196f), Quaternion.identity, darkSteel, false);
            AddPrimitive(PrimitiveType.Sphere, $"Knee_{tag}", upperPivot, new Vector3(0f, -0.45f, 0f), Vector3.one * 0.164f, Quaternion.identity, barding, false);

            lowerPivot = new GameObject($"LegLower_{tag}").transform;
            lowerPivot.SetParent(upperPivot, false);
            lowerPivot.localPosition = new Vector3(0f, -0.46f, 0f);

            AddPrimitive(PrimitiveType.Capsule, $"Lower_{tag}", lowerPivot, new Vector3(0f, -0.21f, 0f), new Vector3(0.116f, 0.23f, 0.116f), Quaternion.identity, coat, true);
            AddPrimitive(PrimitiveType.Cylinder, $"Greave_{tag}", lowerPivot, new Vector3(0f, -0.20f, 0.01f), new Vector3(0.136f, 0.14f, 0.136f), Quaternion.identity, barding, false);
            AddPrimitive(PrimitiveType.Cylinder, $"Hoof_{tag}", lowerPivot, new Vector3(0f, -0.44f, 0.02f), new Vector3(0.148f, 0.048f, 0.148f), Quaternion.identity, hoof, false);
        }

        private ParticleSystem BuildHoofEmbers(Transform parent)
        {
            var go = new GameObject("HoofSpectralEmbers");
            go.transform.SetParent(parent, false);
            go.transform.localPosition = new Vector3(0f, 0.14f, -0.10f);
            var ps = go.AddComponent<ParticleSystem>();
            var main = ps.main;
            main.loop = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.24f, 0.44f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(1.4f, 3.0f);
            main.startSize = new ParticleSystem.MinMaxCurve(0.05f, 0.11f);
            main.startColor = new Color(0.28f, 0.92f, 1.0f, 0.90f);
            main.maxParticles = 64;
            var em = ps.emission;
            em.rateOverTime = 0f;
            var shape = ps.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(0.45f, 0.12f, 1.25f);
            var psr = go.GetComponent<ParticleSystemRenderer>();
            Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX") ?? Shader.Find("Universal Render Pipeline/Unlit");
            var mat = new Material(sh) { name = "SF4_WarhorseHoofEmberMat" };
            if (mat.HasProperty("_Grid")) mat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            if (mat.HasProperty("_Tint")) mat.SetColor("_Tint", new Color(0.55f, 2.2f, 2.8f, 1f));
            if (mat.HasProperty("_SrcBlend")) mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (mat.HasProperty("_DstBlend")) mat.SetFloat("_DstBlend", (float)BlendMode.One);
            ownedMaterials.Add(mat);
            psr.sharedMaterial = mat;
            psr.shadowCastingMode = ShadowCastingMode.Off;
            psr.receiveShadows = false;
            return ps;
        }

        private Material MakePbr(Shader sh, string name, Color albedo, float metallic, float roughness, Color emission, float rim)
        {
            var m = new Material(sh) { name = name };
            if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", albedo);
            if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", metallic);
            if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", roughness);
            if (m.HasProperty("_EmissionColor")) m.SetColor("_EmissionColor", emission);
            if (m.HasProperty("_EdgeWearStrength")) m.SetFloat("_EdgeWearStrength", metallic > 0.5f ? 0.30f : 0f);
            if (m.HasProperty("_AnisoHighlight")) m.SetFloat("_AnisoHighlight", metallic > 0.5f ? 0.28f : 0f);
            if (m.HasProperty("_RimIntensity")) m.SetFloat("_RimIntensity", rim);
            if (m.HasProperty("_RimColor")) m.SetColor("_RimColor", new Color(0.24f, 0.92f, 1.0f, 1f));
            ownedMaterials.Add(m);
            return m;
        }

        private Mesh TrackMesh(Mesh m)
        {
            ownedMeshes.Add(m);
            return m;
        }

        private void AddPrimitive(PrimitiveType type, string name, Transform parent, Vector3 pos, Vector3 scale, Quaternion rot, Material mat, bool castShadow)
        {
            var go = GameObject.CreatePrimitive(type);
            go.name = name;
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localRotation = rot;
            go.transform.localScale = scale;
            var col = go.GetComponent<Collider>();
            if (col != null)
            {
                if (Application.isPlaying) Object.Destroy(col);
                else Object.DestroyImmediate(col);
            }
            var mr = go.GetComponent<MeshRenderer>();
            if (mr != null)
            {
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = castShadow ? ShadowCastingMode.On : ShadowCastingMode.Off;
                renderers.Add(mr);
            }
        }

        private void AddCustomMesh(Mesh mesh, string name, Transform parent, Vector3 pos, Vector3 scale, Quaternion rot, Material mat, bool castShadow)
        {
            var go = new GameObject(name);
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localRotation = rot;
            go.transform.localScale = scale;
            var mf = go.AddComponent<MeshFilter>();
            mf.sharedMesh = mesh;
            var mr = go.AddComponent<MeshRenderer>();
            mr.sharedMaterial = mat;
            mr.shadowCastingMode = castShadow ? ShadowCastingMode.On : ShadowCastingMode.Off;
            renderers.Add(mr);
        }

        public static Mesh BuildTorusMesh(float majorR, float minorR, int majorSegs, int minorSegs)
        {
            int vertCount = (majorSegs + 1) * (minorSegs + 1);
            var verts = new Vector3[vertCount];
            var norms = new Vector3[vertCount];
            var uvs = new Vector2[vertCount];
            var tris = new int[majorSegs * minorSegs * 6];
            int vi = 0;
            for (int i = 0; i <= majorSegs; i++)
            {
                float u = (float)i / majorSegs * Mathf.PI * 2f;
                float cu = Mathf.Cos(u), su = Mathf.Sin(u);
                for (int j = 0; j <= minorSegs; j++)
                {
                    float v = (float)j / minorSegs * Mathf.PI * 2f;
                    float cv = Mathf.Cos(v), sv = Mathf.Sin(v);
                    float r = majorR + minorR * cv;
                    verts[vi] = new Vector3(r * cu, minorR * sv, r * su);
                    norms[vi] = new Vector3(cv * cu, sv, cv * su).normalized;
                    uvs[vi] = new Vector2((float)i / majorSegs, (float)j / minorSegs);
                    vi++;
                }
            }
            int ti = 0;
            int stride = minorSegs + 1;
            for (int i = 0; i < majorSegs; i++)
            {
                for (int j = 0; j < minorSegs; j++)
                {
                    int a = i * stride + j;
                    int b = (i + 1) * stride + j;
                    int c = (i + 1) * stride + j + 1;
                    int d = i * stride + j + 1;
                    tris[ti++] = a; tris[ti++] = c; tris[ti++] = b;
                    tris[ti++] = a; tris[ti++] = d; tris[ti++] = c;
                }
            }
            var mesh = new Mesh { name = "SF4_ProceduralTorus" };
            mesh.vertices = verts;
            mesh.normals = norms;
            mesh.uv = uvs;
            mesh.triangles = tris;
            mesh.RecalculateBounds();
            return mesh;
        }

        public static Mesh BuildConeMesh(float bottomR, float topR, float height, int segs)
        {
            int ringVerts = segs + 1;
            var verts = new Vector3[ringVerts * 2 + 2];
            var norms = new Vector3[ringVerts * 2 + 2];
            var uvs = new Vector2[ringVerts * 2 + 2];
            var tris = new List<int>(segs * 12);
            float halfH = height * 0.5f;
            float slope = (bottomR - topR) / Mathf.Max(0.001f, height);

            for (int i = 0; i <= segs; i++)
            {
                float a = (float)i / segs * Mathf.PI * 2f;
                float ca = Mathf.Cos(a), sa = Mathf.Sin(a);
                Vector3 n = new Vector3(ca, slope, sa).normalized;
                verts[i] = new Vector3(bottomR * ca, -halfH, bottomR * sa);
                norms[i] = n;
                uvs[i] = new Vector2((float)i / segs, 0f);
                verts[ringVerts + i] = new Vector3(topR * ca, halfH, topR * sa);
                norms[ringVerts + i] = n;
                uvs[ringVerts + i] = new Vector2((float)i / segs, 1f);
            }
            int botCenter = ringVerts * 2;
            int topCenter = botCenter + 1;
            verts[botCenter] = new Vector3(0f, -halfH, 0f); norms[botCenter] = Vector3.down; uvs[botCenter] = new Vector2(0.5f, 0f);
            verts[topCenter] = new Vector3(0f, halfH, 0f); norms[topCenter] = Vector3.up; uvs[topCenter] = new Vector2(0.5f, 1f);

            for (int i = 0; i < segs; i++)
            {
                int b0 = i, b1 = i + 1, t0 = ringVerts + i, t1 = ringVerts + i + 1;
                tris.Add(b0); tris.Add(t0); tris.Add(t1);
                tris.Add(b0); tris.Add(t1); tris.Add(b1);
                tris.Add(botCenter); tris.Add(b1); tris.Add(b0);
                tris.Add(topCenter); tris.Add(t0); tris.Add(t1);
            }
            var mesh = new Mesh { name = "SF4_ProceduralCone" };
            mesh.vertices = verts;
            mesh.normals = norms;
            mesh.uv = uvs;
            mesh.triangles = tris.ToArray();
            mesh.RecalculateBounds();
            return mesh;
        }
    }
}
