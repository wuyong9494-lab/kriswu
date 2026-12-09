using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Sculpted organic 3D PBR gothic armored warhorse (King of the Legion — Xu Xiao Round-1 entrance):
    /// Built from continuous spline-lofted anatomical equine meshes (ZERO blocky cubes or balloon spheres!):
    /// - Continuous 14-station sculpted equine torso (muscular hindquarters, supple saddle back, tall withers, deep chest keel)
    /// - Conformed curved steel Peytral chest armor + embossed gold Legion cross crest & curved Croup rump barding
    /// - Smooth pleated draped crimson velvet caparison with natural cloth folds & scalloped gold embroidered hem
    /// - Arched S-curve stallion neck + 6 curved overlapping steel Crinet crest plates + 5 wind-swept curved spectral cyan mane ribbons
    /// - Sculpted 10-station anatomical equine head (cranium, brow ridges, tapered nasal bridge, nostrils, jaw)
    ///   + conformed curved steel Chanfron face armor + piercing glowing cyan eyes + swept pointed ears
    /// - 5 cascading S-curved spectral cyan tail ribbons
    /// - 4 articulated 2-segment anatomical tapered equine legs (muscular upper thigh/forearm, knee poleyn, slender cannon,
    ///   fetlock, angled pastern & trapezoidal gold-shod sloped hooves) + live GPU spectral hoof embers!
    /// - Local `+Z` faces forward; rotates cleanly via Euler Y (`+90°` / `-90°`) with ZERO negative scale.
    /// </summary>
    public sealed class SF4LegionWarhorse
    {
        public readonly GameObject Root;

        private readonly Transform scalePivot;
        private readonly Transform bodyPivot;
        private readonly Transform neckPivot;
        private readonly Transform headPivot;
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

        private struct LoftSection
        {
            public Vector3 center;
            public float rx;
            public float ry;
            public float pitchDeg;
            public float topPinch; // >0 sharpens dorsal crest (withers/neck crest)

            public LoftSection(Vector3 c, float rx, float ry, float pitchDeg = 0f, float topPinch = 0f)
            {
                this.center = c;
                this.rx = rx;
                this.ry = ry;
                this.pitchDeg = pitchDeg;
                this.topPinch = topPinch;
            }
        }

        public SF4LegionWarhorse(Transform parent, int sideIndex)
        {
            Root = new GameObject($"SF4_LegionWarhorse_{sideIndex}");
            Root.transform.SetParent(parent, false);

            var scaleGo = new GameObject("ScalePivot");
            scaleGo.transform.SetParent(Root.transform, false);
            scaleGo.transform.localScale = Vector3.one * 1.12f;
            scalePivot = scaleGo.transform;

            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            // Matte obsidian warhorse hide (no plastic balloon hotspots!), forged gothic gunmetal barding, antique gold, rich velvet crimson
            Material coatMat = MakePbr(pbr, "WarhorseCoat", new Color(0.065f, 0.072f, 0.095f, 1f), 0.06f, 0.72f, Color.black, 0.28f, doubleSided: false);
            Material bardingMat = MakePbr(pbr, "WarhorseBarding", new Color(0.20f, 0.23f, 0.30f, 1f), 0.88f, 0.28f, Color.black, 0.38f, doubleSided: true);
            Material darkSteelMat = MakePbr(pbr, "WarhorseDarkSteel", new Color(0.11f, 0.14f, 0.20f, 1f), 0.86f, 0.34f, Color.black, 0.30f, doubleSided: true);
            Material trimMat = MakePbr(pbr, "WarhorseGoldTrim", new Color(0.86f, 0.70f, 0.34f, 1f), 0.94f, 0.22f, new Color(0.10f, 0.07f, 0.02f, 1f), 0.26f, doubleSided: true);
            Material clothMat = MakePbr(pbr, "WarhorseCrimsonVelvet", new Color(0.40f, 0.065f, 0.095f, 1f), 0.02f, 0.86f, Color.black, 0.20f, doubleSided: true);
            Material leatherMat = MakePbr(pbr, "WarhorseLeather", new Color(0.15f, 0.085f, 0.065f, 1f), 0.06f, 0.70f, Color.black, 0.14f, doubleSided: true);
            Material spectralMat = MakePbr(pbr, "WarhorseSpectral", new Color(0.14f, 0.78f, 0.96f, 1f), 0.05f, 0.28f, new Color(0.32f, 1.55f, 2.15f, 1f), 0.85f, doubleSided: true);
            Material eyeMat = MakePbr(pbr, "WarhorseEyeGlow", new Color(0.55f, 0.98f, 1.0f, 1f), 0.0f, 0.15f, new Color(0.85f, 2.55f, 3.10f, 1f), 0.40f, doubleSided: false);

            // Hindquarters rear-pivot so rearing lifts naturally around the hind legs (hooves flush at Y ≈ 0.01m!)
            bodyPivot = new GameObject("BodyPivot").transform;
            bodyPivot.SetParent(scalePivot, false);
            bodyPivot.localPosition = new Vector3(0f, 1.12f, -0.34f);

            // 1. Continuous 14-station sculpted anatomical equine torso (rump -> croup -> loin -> ribcage -> withers -> deep chest keel)
            Mesh torsoMesh = TrackMesh(BuildLoftedTubeMesh(new[]
            {
                new LoftSection(new Vector3(0f,  0.04f, -0.44f), 0.09f, 0.12f, -12f, 0.10f),
                new LoftSection(new Vector3(0f,  0.08f, -0.34f), 0.22f, 0.24f,  -6f, 0.08f),
                new LoftSection(new Vector3(0f,  0.11f, -0.18f), 0.27f, 0.28f,  -2f, 0.06f), // powerful rounded croup
                new LoftSection(new Vector3(0f,  0.07f,  0.00f), 0.24f, 0.25f,   0f, 0.05f), // supple flank
                new LoftSection(new Vector3(0f,  0.02f,  0.18f), 0.24f, 0.24f,   0f, 0.04f), // saddle dip
                new LoftSection(new Vector3(0f,  0.01f,  0.34f), 0.26f, 0.27f,   2f, 0.06f), // deep barrel ribcage
                new LoftSection(new Vector3(0f,  0.05f,  0.54f), 0.28f, 0.30f,   5f, 0.14f), // muscular shoulder & rising withers
                new LoftSection(new Vector3(0f,  0.08f,  0.72f), 0.28f, 0.31f,   8f, 0.18f), // tall withers + deep chest
                new LoftSection(new Vector3(0f,  0.03f,  0.88f), 0.24f, 0.26f,  12f, 0.12f), // heroic chest keel
                new LoftSection(new Vector3(0f, -0.02f,  0.98f), 0.14f, 0.16f,  16f, 0.05f), // breastbone point
            }, radialSegs: 20, capStart: true, capEnd: true));
            AddCustomMesh(torsoMesh, "EquineTorso", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, coatMat, true);

            // 2. Conformed curved gothic steel Peytral (chest barding wrapping the front torso keel + gold trim + embossed Legion Cross)
            Mesh peytralMesh = TrackMesh(BuildArmorShellMesh(new[]
            {
                new LoftSection(new Vector3(0f,  0.06f, 0.62f), 0.295f, 0.315f,  6f, 0.14f),
                new LoftSection(new Vector3(0f,  0.07f, 0.76f), 0.302f, 0.325f,  9f, 0.16f),
                new LoftSection(new Vector3(0f,  0.03f, 0.90f), 0.265f, 0.285f, 14f, 0.12f),
                new LoftSection(new Vector3(0f, -0.02f, 1.00f), 0.175f, 0.195f, 18f, 0.06f),
                new LoftSection(new Vector3(0f, -0.05f, 1.04f), 0.060f, 0.070f, 22f, 0.02f),
            }, radialSegs: 16, angleMinDeg: -108f, angleMaxDeg: 108f));
            AddCustomMesh(peytralMesh, "PeytralBarding", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, bardingMat, true);

            Mesh peytralTrim = TrackMesh(BuildArmorShellMesh(new[]
            {
                new LoftSection(new Vector3(0f, 0.06f, 0.61f), 0.304f, 0.324f, 6f, 0.14f),
                new LoftSection(new Vector3(0f, 0.06f, 0.65f), 0.306f, 0.326f, 6f, 0.14f),
            }, radialSegs: 16, angleMinDeg: -108f, angleMaxDeg: 108f));
            AddCustomMesh(peytralTrim, "PeytralGoldTrim", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, trimMat, false);

            // Sculpted beveled gold Legion Cross on chest front
            Mesh crossV = TrackMesh(BuildTaperedBladeMesh(0.036f, 0.024f, 0.22f, 0.028f));
            Mesh crossH = TrackMesh(BuildTaperedBladeMesh(0.030f, 0.020f, 0.16f, 0.028f));
            AddCustomMesh(crossV, "LegionCrossV", bodyPivot, new Vector3(0f, 0.01f, 1.02f), Vector3.one, Quaternion.Euler(-14f, 0f, 0f), trimMat, false);
            AddCustomMesh(crossH, "LegionCrossH", bodyPivot, new Vector3(0f, 0.04f, 1.02f), Vector3.one, Quaternion.Euler(-14f, 0f, 90f), trimMat, false);

            // 3. Conformed curved steel Croup (hindquarters barding + gold edge trim)
            Mesh croupMesh = TrackMesh(BuildArmorShellMesh(new[]
            {
                new LoftSection(new Vector3(0f, 0.05f, -0.43f), 0.145f, 0.165f, -12f, 0.08f),
                new LoftSection(new Vector3(0f, 0.09f, -0.32f), 0.255f, 0.270f,  -5f, 0.08f),
                new LoftSection(new Vector3(0f, 0.12f, -0.15f), 0.288f, 0.295f,  -1f, 0.06f),
                new LoftSection(new Vector3(0f, 0.09f, -0.02f), 0.272f, 0.276f,   0f, 0.05f),
            }, radialSegs: 16, angleMinDeg: -96f, angleMaxDeg: 96f));
            AddCustomMesh(croupMesh, "CroupBarding", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, bardingMat, true);

            Mesh croupTrim = TrackMesh(BuildArmorShellMesh(new[]
            {
                new LoftSection(new Vector3(0f, 0.09f, -0.04f), 0.279f, 0.283f, 0f, 0.05f),
                new LoftSection(new Vector3(0f, 0.09f, -0.01f), 0.278f, 0.282f, 0f, 0.05f),
            }, radialSegs: 16, angleMinDeg: -96f, angleMaxDeg: 96f));
            AddCustomMesh(croupTrim, "CroupGoldTrim", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, trimMat, false);

            // 4. Smooth pleated draped Crimson Velvet Caparison + scalloped wavy gold embroidered hem (ZERO Lego boxes!)
            Mesh caparisonMesh = TrackMesh(BuildDrapedCaparisonMesh(zStart: -0.20f, zEnd: 0.72f, topY: 0.28f, dropY: -0.24f, halfWidth: 0.285f));
            Mesh caparisonHem = TrackMesh(BuildCaparisonGoldHemMesh(zStart: -0.205f, zEnd: 0.725f, dropY: -0.24f, halfWidth: 0.290f));
            AddCustomMesh(caparisonMesh, "CrimsonCaparison", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, clothMat, true);
            AddCustomMesh(caparisonHem, "CaparisonGoldHem", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, trimMat, false);

            // Sleek curved dark-steel flanchard flank plates + thin leather stirrup straps + gold stirrup rings
            Mesh stirrupTorus = TrackMesh(BuildTorusMesh(0.055f, 0.011f, 16, 8));
            for (int side = -1; side <= 1; side += 2)
            {
                float xSign = side;
                Mesh flanch = TrackMesh(BuildCurvedFlanchardPlate(xSign));
                AddCustomMesh(flanch, $"Flanchard_{side}", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, darkSteelMat, false);

                // Thin leather stirrup strap + gold ring right under rider's boot
                Mesh strap = TrackMesh(BuildTaperedBladeMesh(0.018f, 0.016f, 0.36f, 0.010f));
                AddCustomMesh(strap, $"StirrupStrap_{side}", bodyPivot, new Vector3(xSign * 0.305f, 0.02f, 0.30f), Vector3.one, Quaternion.Euler(0f, 90f, xSign * 5f), leatherMat, false);
                AddCustomMesh(stirrupTorus, $"StirrupRing_{side}", bodyPivot, new Vector3(xSign * 0.322f, -0.17f, 0.30f), Vector3.one, Quaternion.Euler(90f, 0f, 0f), trimMat, false);
            }

            // 5. Sculpted Curved Gothic War-Saddle (contoured saddle seat, curved pommel arch, high curved cantle arch with gold rim)
            Mesh saddleSeat = TrackMesh(BuildArmorShellMesh(new[]
            {
                new LoftSection(new Vector3(0f, 0.06f, 0.08f), 0.265f, 0.265f, 0f, 0f),
                new LoftSection(new Vector3(0f, 0.05f, 0.26f), 0.270f, 0.260f, 0f, 0f),
                new LoftSection(new Vector3(0f, 0.07f, 0.44f), 0.275f, 0.275f, 0f, 0f),
            }, radialSegs: 14, angleMinDeg: -62f, angleMaxDeg: 62f));
            AddCustomMesh(saddleSeat, "SaddleSeat", bodyPivot, Vector3.zero, Vector3.one, Quaternion.identity, leatherMat, false);

            Mesh cantleArch = TrackMesh(BuildSaddleArchMesh(radiusX: 0.23f, height: 0.16f, thickness: 0.048f));
            Mesh pommelArch = TrackMesh(BuildSaddleArchMesh(radiusX: 0.21f, height: 0.13f, thickness: 0.045f));
            AddCustomMesh(cantleArch, "SaddleCantle", bodyPivot, new Vector3(0f, 0.27f, 0.06f), Vector3.one, Quaternion.Euler(-16f, 0f, 0f), bardingMat, false);
            AddCustomMesh(pommelArch, "SaddlePommel", bodyPivot, new Vector3(0f, 0.28f, 0.46f), Vector3.one, Quaternion.Euler(14f, 0f, 0f), bardingMat, false);
            Mesh cantleRim = TrackMesh(BuildSaddleArchMesh(radiusX: 0.236f, height: 0.17f, thickness: 0.022f));
            AddCustomMesh(cantleRim, "SaddleCantleGoldRim", bodyPivot, new Vector3(0f, 0.28f, 0.055f), Vector3.one, Quaternion.Euler(-16f, 0f, 0f), trimMat, false);

            // 6. Sculpted Arched S-Curve Stallion Neck + 6 Overlapping Curved Steel Crinet Plates + 5 Wind-Swept Spectral Mane Ribbons
            neckPivot = new GameObject("NeckPivot").transform;
            neckPivot.SetParent(bodyPivot, false);
            neckPivot.localPosition = new Vector3(0f, 0.14f, 0.72f);

            // Neck rises UP (+Y) & FORWARD (+Z) at ~58° elevation -> cross-section normal is (+Y,+Z), so ellipse must pitch NEGATIVE (-54°..-64°)!
            Mesh neckMesh = TrackMesh(BuildLoftedTubeMesh(new[]
            {
                new LoftSection(new Vector3(0f, -0.06f, -0.08f), 0.215f, 0.255f, -50f, 0.18f),
                new LoftSection(new Vector3(0f,  0.12f,  0.07f), 0.180f, 0.220f, -54f, 0.20f),
                new LoftSection(new Vector3(0f,  0.29f,  0.18f), 0.150f, 0.185f, -58f, 0.20f),
                new LoftSection(new Vector3(0f,  0.46f,  0.26f), 0.125f, 0.152f, -62f, 0.18f),
                new LoftSection(new Vector3(0f,  0.61f,  0.33f), 0.105f, 0.128f, -66f, 0.14f), // muscular stallion poll
            }, radialSegs: 18, capStart: true, capEnd: true));
            AddCustomMesh(neckMesh, "EquineNeck", neckPivot, Vector3.zero, Vector3.one, Quaternion.identity, coatMat, true);

            // 6 sleek overlapping curved Crinet neck armor plates hugging the arched upper crest of the neck
            for (int step = 0; step < 6; step++)
            {
                float frac = step / 5f;
                Material mat = (step % 2 == 0) ? bardingMat : darkSteelMat;
                float y0 = Mathf.Lerp(0.06f, 0.54f, frac);
                float z0 = Mathf.Lerp(0.03f, 0.29f, frac);
                float rx = Mathf.Lerp(0.192f, 0.115f, frac);
                float ry = Mathf.Lerp(0.232f, 0.138f, frac);
                float pitch = Mathf.Lerp(-52f, -64f, frac);
                Mesh lame = TrackMesh(BuildArmorShellMesh(new[]
                {
                    new LoftSection(new Vector3(0f, y0 - 0.048f, z0 - 0.030f), rx, ry, pitch, 0.20f),
                    new LoftSection(new Vector3(0f, y0 + 0.048f, z0 + 0.030f), rx * 0.94f, ry * 0.94f, pitch - 2f, 0.20f),
                }, radialSegs: 12, angleMinDeg: -74f, angleMaxDeg: 74f));
                AddCustomMesh(lame, $"CrinetLame_{step}", neckPivot, Vector3.zero, Vector3.one, Quaternion.identity, mat, false);
            }

            // 5 curved wind-swept tapering spectral cyan mane ribbons streaming back from the arched neck crest
            for (int m = 0; m < 5; m++)
            {
                float fm = m / 4f;
                Vector3 rootPt = new Vector3(
                    (m % 2 == 0 ? -1f : 1f) * 0.022f,
                    Mathf.Lerp(0.20f, 0.65f, fm),
                    Mathf.Lerp(-0.08f, 0.20f, fm));
                Mesh maneLock = TrackMesh(BuildFlowingRibbonMesh(
                    rootPt,
                    dir: new Vector3((m % 2 == 0 ? -0.14f : 0.14f), -0.12f - fm * 0.14f, -0.95f),
                    length: Mathf.Lerp(0.46f, 0.58f, fm),
                    baseWidth: 0.052f,
                    droop: 0.18f,
                    waveAmp: 0.045f,
                    wavePhase: m * 1.15f));
                AddCustomMesh(maneLock, $"SpectralMane_{m}", neckPivot, Vector3.zero, Vector3.one, Quaternion.identity, spectralMat, false);
            }

            // 7. Sculpted 10-Station Anatomical Equine Head + Conformed Curved Gothic Chanfron + Glowing Almond Eyes + Pointed Ears!
            headPivot = new GameObject("HeadPivot").transform;
            headPivot.SetParent(neckPivot, false);
            headPivot.localPosition = new Vector3(0f, 0.64f, 0.35f);
            headPivot.localRotation = Quaternion.Euler(34f, 0f, 0f); // proud noble downward equine head angle!

            Mesh headMesh = TrackMesh(BuildLoftedTubeMesh(new[]
            {
                new LoftSection(new Vector3(0f,  0.02f, -0.11f), 0.095f, 0.118f,  0f, 0.14f), // poll back
                new LoftSection(new Vector3(0f,  0.00f, -0.02f), 0.124f, 0.155f,  2f, 0.12f), // cranium & muscular jowl cheek
                new LoftSection(new Vector3(0f,  0.00f,  0.09f), 0.116f, 0.138f,  4f, 0.10f), // eye orbit & wide forehead
                new LoftSection(new Vector3(0f, -0.01f,  0.21f), 0.085f, 0.108f,  6f, 0.08f), // sculpted tapering nasal bridge
                new LoftSection(new Vector3(0f, -0.02f,  0.34f), 0.070f, 0.084f,  6f, 0.06f), // slender muzzle
                new LoftSection(new Vector3(0f, -0.025f, 0.43f), 0.074f, 0.078f,  4f, 0.04f), // flared sculpted nostrils
                new LoftSection(new Vector3(0f, -0.030f, 0.48f), 0.054f, 0.056f,  0f, 0.02f), // soft nose tip
            }, radialSegs: 16, capStart: true, capEnd: true));
            AddCustomMesh(headMesh, "EquineHead", headPivot, Vector3.zero, Vector3.one, Quaternion.identity, coatMat, true);

            // Conformed curved gothic steel Chanfron armor hugging ONLY the upper brow & nasal bridge + gold central ridge & horn crest
            Mesh chanfronMesh = TrackMesh(BuildArmorShellMesh(new[]
            {
                new LoftSection(new Vector3(0f,  0.02f, -0.03f), 0.130f, 0.158f, 2f, 0.22f),
                new LoftSection(new Vector3(0f,  0.01f,  0.09f), 0.124f, 0.144f, 4f, 0.22f),
                new LoftSection(new Vector3(0f,  0.00f,  0.22f), 0.092f, 0.114f, 6f, 0.20f),
                new LoftSection(new Vector3(0f, -0.01f,  0.36f), 0.075f, 0.089f, 6f, 0.16f),
                new LoftSection(new Vector3(0f, -0.015f, 0.42f), 0.055f, 0.065f, 4f, 0.10f),
            }, radialSegs: 14, angleMinDeg: -68f, angleMaxDeg: 68f));
            AddCustomMesh(chanfronMesh, "GothicChanfron", headPivot, Vector3.zero, Vector3.one, Quaternion.identity, bardingMat, true);

            // Sleek gold nasal crest ridge + gothic forehead spike
            Mesh nasalCrest = TrackMesh(BuildTaperedBladeMesh(0.016f, 0.008f, 0.36f, 0.020f));
            AddCustomMesh(nasalCrest, "ChanfronGoldRidge", headPivot, new Vector3(0f, 0.108f, 0.20f), Vector3.one, Quaternion.Euler(98f, 0f, 0f), trimMat, false);
            Mesh spikeCone = TrackMesh(BuildConeMesh(0.024f, 0.004f, 0.16f, 12));
            AddCustomMesh(spikeCone, "ChanfronSpike", headPivot, new Vector3(0f, 0.172f, 0.08f), Vector3.one, Quaternion.Euler(26f, 0f, 0f), trimMat, false);

            // Fierce blazing almond-shaped spectral cyan eyes + sleek gold bridle cheek straps + swept pointed ears
            Mesh earMesh = TrackMesh(BuildConeMesh(0.032f, 0.006f, 0.16f, 10));
            for (int side = -1; side <= 1; side += 2)
            {
                float xSign = side;
                Mesh eyeMesh = TrackMesh(BuildTaperedBladeMesh(0.024f, 0.010f, 0.078f, 0.024f));
                AddCustomMesh(eyeMesh, $"SpectralEye_{side}", headPivot,
                    new Vector3(xSign * 0.118f, 0.048f, 0.105f), Vector3.one,
                    Quaternion.Euler(84f, xSign * 14f, xSign * 16f), eyeMat, false);

                Mesh bridle = TrackMesh(BuildTaperedBladeMesh(0.014f, 0.011f, 0.28f, 0.012f));
                AddCustomMesh(bridle, $"BridleCheek_{side}", headPivot,
                    new Vector3(xSign * 0.100f, -0.020f, 0.18f), Vector3.one,
                    Quaternion.Euler(96f, xSign * -11f, 0f), trimMat, false);

                AddCustomMesh(earMesh, $"Ear_{side}", headPivot,
                    new Vector3(xSign * 0.065f, 0.162f, -0.045f), new Vector3(0.85f, 1.0f, 1.15f),
                    Quaternion.Euler(-18f, 0f, -xSign * 14f), darkSteelMat, false);
            }

            // 8. Flowing 5-Strand S-Curved Spectral Cyan Tail
            tailPivot = new GameObject("TailPivot").transform;
            tailPivot.SetParent(bodyPivot, false);
            tailPivot.localPosition = new Vector3(0f, 0.11f, -0.40f);
            for (int s = 0; s < 5; s++)
            {
                float fs = (s - 2f) * 0.5f;
                Mesh tailStrand = TrackMesh(BuildFlowingRibbonMesh(
                    new Vector3(fs * 0.032f, 0.01f, -0.02f),
                    dir: new Vector3(fs * 0.10f, -0.52f - Mathf.Abs(fs) * 0.06f, -0.84f),
                    length: 0.96f - Mathf.Abs(fs) * 0.08f,
                    baseWidth: 0.068f - Mathf.Abs(fs) * 0.008f,
                    droop: 0.26f,
                    waveAmp: 0.055f,
                    wavePhase: s * 0.9f));
                AddCustomMesh(tailStrand, $"SpectralTail_{s}", tailPivot, Vector3.zero, Vector3.one, Quaternion.identity, spectralMat, false);
            }

            // 9. Four Articulated Anatomical Tapered Equine Legs (muscular upper, poleyn knee, slender cannon, fetlock, sloped pastern & gold-shod hoof!)
            Mesh frontUpperMesh = TrackMesh(BuildEquineUpperLegMesh(isHind: false));
            Mesh hindUpperMesh = TrackMesh(BuildEquineUpperLegMesh(isHind: true));
            Mesh lowerLegMesh = TrackMesh(BuildEquineLowerLegMesh());
            Mesh greaveMesh = TrackMesh(BuildEquineGreaveMesh());
            Mesh hoofMesh = TrackMesh(BuildEquineHoofMesh());
            Mesh poleynMesh = TrackMesh(BuildPoleynKneeMesh());

            BuildAnatomicalLeg("FL", bodyPivot, new Vector3(-0.185f, -0.06f,  0.66f), frontUpperMesh, lowerLegMesh, greaveMesh, poleynMesh, hoofMesh, coatMat, bardingMat, darkSteelMat, trimMat, out frontLeftUpper, out frontLeftLower);
            BuildAnatomicalLeg("FR", bodyPivot, new Vector3( 0.185f, -0.06f,  0.66f), frontUpperMesh, lowerLegMesh, greaveMesh, poleynMesh, hoofMesh, coatMat, bardingMat, darkSteelMat, trimMat, out frontRightUpper, out frontRightLower);
            BuildAnatomicalLeg("BL", bodyPivot, new Vector3(-0.185f, -0.05f, -0.18f), hindUpperMesh, lowerLegMesh, greaveMesh, poleynMesh, hoofMesh, coatMat, bardingMat, darkSteelMat, trimMat, out backLeftUpper, out backLeftLower);
            BuildAnatomicalLeg("BR", bodyPivot, new Vector3( 0.185f, -0.05f, -0.18f), hindUpperMesh, lowerLegMesh, greaveMesh, poleynMesh, hoofMesh, coatMat, bardingMat, darkSteelMat, trimMat, out backRightUpper, out backRightLower);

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
            float phase = time * 17.5f;
            float bounce = Mathf.Abs(Mathf.Sin(phase)) * 0.12f;
            Root.transform.position = new Vector3(x, bounce, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one;

            // Natural extended-suspension equine gallop cycle (forelegs reach forward while hindlegs drive back — ZERO awkward X-crossing!)
            float s = Mathf.Sin(phase);
            float c = Mathf.Cos(phase);
            bodyPivot.localRotation = Quaternion.Euler(-s * 6.5f, 0f, 0f);
            neckPivot.localRotation = Quaternion.Euler(s * 6.0f, 0f, 0f);
            headPivot.localRotation = Quaternion.Euler(32f - s * 5.0f, 0f, 0f);
            tailPivot.localRotation = Quaternion.Euler(-12f - Mathf.Sin(phase * 1.1f) * 10f, 0f, 0f);

            // Forelegs: lead leg reaches boldly forward (-angle around +X), trailing foreleg folds gracefully beneath chest
            frontLeftUpper.localRotation = Quaternion.Euler(-22f - s * 28f, 0f, 0f);
            frontLeftLower.localRotation = Quaternion.Euler(14f + Mathf.Max(0f, c) * 44f, 0f, 0f);
            frontRightUpper.localRotation = Quaternion.Euler(-14f - Mathf.Sin(phase - 0.55f) * 26f, 0f, 0f);
            frontRightLower.localRotation = Quaternion.Euler(18f + Mathf.Max(0f, Mathf.Cos(phase - 0.55f)) * 46f, 0f, 0f);

            // Hindlegs: drive powerfully backward (+angle around +X) with realistic hock bend
            backLeftUpper.localRotation = Quaternion.Euler(14f + s * 28f, 0f, 0f);
            backLeftLower.localRotation = Quaternion.Euler(-16f - Mathf.Max(0f, -c) * 28f, 0f, 0f);
            backRightUpper.localRotation = Quaternion.Euler(8f + Mathf.Sin(phase - 0.55f) * 26f, 0f, 0f);
            backRightLower.localRotation = Quaternion.Euler(-12f - Mathf.Max(0f, -Mathf.Cos(phase - 0.55f)) * 28f, 0f, 0f);

            ApplySpectralState(dissolve, emberRate: 26f);
        }

        public void PoseRear(float x, float facing, float progress, float dissolve = 0f)
        {
            if (Root == null) return;
            Root.SetActive(true);
            float u = Mathf.Clamp01(progress);
            float rearEase = Mathf.Sin(Mathf.Min(1f, u * 1.15f) * Mathf.PI * 0.5f);
            Root.transform.position = new Vector3(x, 0f, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one * (1f - Mathf.Clamp01(dissolve) * 0.16f);

            // Dramatic rearing balance off hindquarters (31° lift keeps regal armored stallion head cleanly inside camera frame!)
            bodyPivot.localRotation = Quaternion.Euler(-rearEase * 31.0f, 0f, 0f);
            neckPivot.localRotation = Quaternion.Euler(rearEase * 18.0f, 0f, 0f);
            headPivot.localRotation = Quaternion.Euler(36f + rearEase * 8f, 0f, 0f);
            tailPivot.localRotation = Quaternion.Euler(16f, 0f, 0f);

            float paw = Mathf.Sin(u * 13.0f) * 14f;
            frontLeftUpper.localRotation = Quaternion.Euler(-(44f + paw), 0f, 0f);
            frontLeftLower.localRotation = Quaternion.Euler(68f, 0f, 0f);
            frontRightUpper.localRotation = Quaternion.Euler(-(32f - paw), 0f, 0f);
            frontRightLower.localRotation = Quaternion.Euler(62f, 0f, 0f);

            // Hind legs stay planted firmly vertically on the flagstones while body rears!
            backLeftUpper.localRotation = Quaternion.Euler(rearEase * 24f, 0f, 0f);
            backLeftLower.localRotation = Quaternion.Euler(rearEase * 7f, 0f, 0f);
            backRightUpper.localRotation = Quaternion.Euler(rearEase * 20f, 0f, 0f);
            backRightLower.localRotation = Quaternion.Euler(rearEase * 10f, 0f, 0f);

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
            float rimBoost = 0.42f + Mathf.Clamp01(dissolve) * 1.45f;
            mpb.SetFloat(ShadowBlendProp, 0.14f + Mathf.Clamp01(dissolve) * 0.80f);
            mpb.SetColor(RimColorProp, new Color(0.24f, 1.85f, 2.55f, 1f));
            mpb.SetFloat(RimIntensityProp, rimBoost);
            for (int i = 0; i < renderers.Count; i++)
            {
                if (renderers[i] != null) renderers[i].SetPropertyBlock(mpb);
            }
        }

        private void BuildAnatomicalLeg(
            string tag, Transform parent, Vector3 offset,
            Mesh upperMesh, Mesh lowerMesh, Mesh greaveMesh, Mesh poleynMesh, Mesh hoofMesh,
            Material coat, Material barding, Material darkSteel, Material trim,
            out Transform upperPivot, out Transform lowerPivot)
        {
            upperPivot = new GameObject($"LegUpper_{tag}").transform;
            upperPivot.SetParent(parent, false);
            upperPivot.localPosition = offset;

            AddCustomMesh(upperMesh, $"Upper_{tag}", upperPivot, Vector3.zero, Vector3.one, Quaternion.identity, coat, true);
            AddCustomMesh(poleynMesh, $"KneePoleyn_{tag}", upperPivot, new Vector3(0f, -0.50f, 0.015f), Vector3.one, Quaternion.identity, barding, false);

            lowerPivot = new GameObject($"LegLower_{tag}").transform;
            lowerPivot.SetParent(upperPivot, false);
            lowerPivot.localPosition = new Vector3(0f, -0.50f, 0f);

            AddCustomMesh(lowerMesh, $"Lower_{tag}", lowerPivot, Vector3.zero, Vector3.one, Quaternion.identity, coat, true);
            AddCustomMesh(greaveMesh, $"Greave_{tag}", lowerPivot, Vector3.zero, Vector3.one, Quaternion.identity, darkSteel, false);
            AddCustomMesh(hoofMesh, $"Hoof_{tag}", lowerPivot, new Vector3(0f, -0.51f, 0.035f), Vector3.one, Quaternion.identity, trim, false);
        }

        // =====================================================================
        // ORGANIC PROCEDURAL LOFTED EQUINE MESH GENERATORS (ZERO BLOCKINESS!)
        // =====================================================================

        private static Mesh BuildLoftedTubeMesh(LoftSection[] sections, int radialSegs, bool capStart, bool capEnd)
        {
            int rings = sections.Length;
            int ringVerts = radialSegs + 1;
            var verts = new List<Vector3>(rings * ringVerts + 2);
            var uvs = new List<Vector2>(rings * ringVerts + 2);
            var tris = new List<int>(rings * radialSegs * 6);

            for (int r = 0; r < rings; r++)
            {
                LoftSection s = sections[r];
                Quaternion q = Quaternion.Euler(s.pitchDeg, 0f, 0f);
                float vCoord = (float)r / Mathf.Max(1, rings - 1);
                for (int c = 0; c <= radialSegs; c++)
                {
                    float u = (float)c / radialSegs;
                    float ang = u * Mathf.PI * 2f;
                    float sinA = Mathf.Sin(ang);
                    float cosA = Mathf.Cos(ang);
                    // Subtle anatomical dorsal pinch along spine/withers crest
                    float pinch = cosA > 0f ? (1f - s.topPinch * cosA * cosA) : 1f;
                    Vector3 local = new Vector3(sinA * s.rx * pinch, cosA * s.ry, 0f);
                    verts.Add(s.center + q * local);
                    uvs.Add(new Vector2(u, vCoord));
                }
            }

            for (int r = 0; r < rings - 1; r++)
            {
                for (int c = 0; c < radialSegs; c++)
                {
                    int i0 = r * ringVerts + c;
                    int i1 = i0 + 1;
                    int i2 = (r + 1) * ringVerts + c;
                    int i3 = i2 + 1;
                    // Outward winding along +Z progression in Unity left-handed coords
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                }
            }

            if (capStart)
            {
                int centerIdx = verts.Count;
                verts.Add(sections[0].center);
                uvs.Add(new Vector2(0.5f, 0f));
                for (int c = 0; c < radialSegs; c++)
                {
                    tris.Add(centerIdx); tris.Add(c); tris.Add(c + 1);
                }
            }
            if (capEnd)
            {
                int baseRing = (rings - 1) * ringVerts;
                int centerIdx = verts.Count;
                verts.Add(sections[rings - 1].center);
                uvs.Add(new Vector2(0.5f, 1f));
                for (int c = 0; c < radialSegs; c++)
                {
                    tris.Add(centerIdx); tris.Add(baseRing + c + 1); tris.Add(baseRing + c);
                }
            }

            var m = new Mesh { name = "SF4_EquineLoft" };
            m.vertices = verts.ToArray();
            m.uv = uvs.ToArray();
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildArmorShellMesh(LoftSection[] sections, int radialSegs, float angleMinDeg, float angleMaxDeg)
        {
            int rings = sections.Length;
            int cols = radialSegs + 1;
            var verts = new Vector3[rings * cols];
            var uvs = new Vector2[rings * cols];
            var tris = new List<int>((rings - 1) * radialSegs * 6);

            for (int r = 0; r < rings; r++)
            {
                LoftSection s = sections[r];
                Quaternion q = Quaternion.Euler(s.pitchDeg, 0f, 0f);
                float vCoord = (float)r / Mathf.Max(1, rings - 1);
                for (int c = 0; c < cols; c++)
                {
                    float u = (float)c / radialSegs;
                    float ang = Mathf.Lerp(angleMinDeg, angleMaxDeg, u) * Mathf.Deg2Rad;
                    float sinA = Mathf.Sin(ang);
                    float cosA = Mathf.Cos(ang);
                    float pinch = cosA > 0f ? (1f - s.topPinch * cosA * cosA) : 1f;
                    Vector3 local = new Vector3(sinA * s.rx * pinch, cosA * s.ry, 0f);
                    verts[r * cols + c] = s.center + q * local;
                    uvs[r * cols + c] = new Vector2(u, vCoord);
                }
            }

            for (int r = 0; r < rings - 1; r++)
            {
                for (int c = 0; c < radialSegs; c++)
                {
                    int i0 = r * cols + c;
                    int i1 = i0 + 1;
                    int i2 = (r + 1) * cols + c;
                    int i3 = i2 + 1;
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                }
            }

            var m = new Mesh { name = "SF4_EquineArmorShell" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildDrapedCaparisonMesh(float zStart, float zEnd, float topY, float dropY, float halfWidth)
        {
            const int zSteps = 18;
            const int arcSteps = 16;
            int rows = zSteps + 1;
            int cols = arcSteps + 1;
            var verts = new Vector3[rows * cols];
            var uvs = new Vector2[rows * cols];
            var tris = new List<int>(zSteps * arcSteps * 6);

            for (int r = 0; r < rows; r++)
            {
                float uz = (float)r / zSteps;
                float z = Mathf.Lerp(zStart, zEnd, uz);
                float spineDip = Mathf.Sin(uz * Mathf.PI) * -0.045f;
                float endTaper = 1f - 0.16f * Mathf.Pow(Mathf.Abs(uz - 0.5f) * 2f, 2.2f);
                float pleat = Mathf.Sin(uz * Mathf.PI * 6f) * 0.018f;
                float scallop = Mathf.Abs(Mathf.Sin(uz * Mathf.PI * 5f)) * 0.032f;

                for (int c = 0; c < cols; c++)
                {
                    float uc = (float)c / arcSteps;
                    float sideParam = (uc - 0.5f) * 2f;
                    float absS = Mathf.Abs(sideParam);
                    float sSign = sideParam >= 0f ? 1f : -1f;

                    float x;
                    float y;
                    if (absS <= 0.36f)
                    {
                        float arch = absS / 0.36f;
                        x = sSign * Mathf.Sin(arch * Mathf.PI * 0.5f) * halfWidth * endTaper;
                        y = topY + spineDip - (1f - Mathf.Cos(arch * Mathf.PI * 0.5f)) * 0.11f;
                    }
                    else
                    {
                        float skirtT = Mathf.Clamp01((absS - 0.36f) / 0.64f);
                        float flare = 1f + skirtT * 0.12f;
                        x = sSign * (halfWidth * endTaper * flare + pleat * skirtT);
                        float hemY = dropY + scallop * skirtT + (1f - endTaper) * 0.14f;
                        y = Mathf.Lerp(topY + spineDip - 0.11f, hemY, skirtT);
                    }

                    verts[r * cols + c] = new Vector3(x, y, z);
                    uvs[r * cols + c] = new Vector2(uc, uz);
                }
            }

            for (int r = 0; r < zSteps; r++)
            {
                for (int c = 0; c < arcSteps; c++)
                {
                    int i0 = r * cols + c;
                    int i1 = i0 + 1;
                    int i2 = (r + 1) * cols + c;
                    int i3 = i2 + 1;
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                }
            }

            var m = new Mesh { name = "SF4_CaparisonCloth" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildCaparisonGoldHemMesh(float zStart, float zEnd, float dropY, float halfWidth)
        {
            const int zSteps = 18;
            int rows = zSteps + 1;
            var verts = new List<Vector3>(rows * 4);
            var uvs = new List<Vector2>(rows * 4);
            var tris = new List<int>(zSteps * 12);

            for (int side = -1; side <= 1; side += 2)
            {
                int baseV = verts.Count;
                float sSign = side;
                for (int r = 0; r < rows; r++)
                {
                    float uz = (float)r / zSteps;
                    float z = Mathf.Lerp(zStart, zEnd, uz);
                    float endTaper = 1f - 0.16f * Mathf.Pow(Mathf.Abs(uz - 0.5f) * 2f, 2.2f);
                    float pleat = Mathf.Sin(uz * Mathf.PI * 6f) * 0.018f;
                    float scallop = Mathf.Abs(Mathf.Sin(uz * Mathf.PI * 5f)) * 0.032f;
                    float x = sSign * (halfWidth * endTaper * 1.12f + pleat + 0.004f);
                    float yBot = dropY + scallop + (1f - endTaper) * 0.14f - 0.022f;
                    float yTop = yBot + 0.044f;
                    verts.Add(new Vector3(x, yTop, z));
                    verts.Add(new Vector3(x, yBot, z));
                    uvs.Add(new Vector2(0f, uz));
                    uvs.Add(new Vector2(1f, uz));
                }
                for (int r = 0; r < zSteps; r++)
                {
                    int i0 = baseV + r * 2;
                    int i1 = i0 + 1;
                    int i2 = baseV + (r + 1) * 2;
                    int i3 = i2 + 1;
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                }
            }

            var m = new Mesh { name = "SF4_CaparisonGoldHem" };
            m.vertices = verts.ToArray();
            m.uv = uvs.ToArray();
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildCurvedFlanchardPlate(float xSign)
        {
            const int zSteps = 8;
            const int ySteps = 4;
            int rows = zSteps + 1;
            int cols = ySteps + 1;
            var verts = new Vector3[rows * cols];
            var uvs = new Vector2[rows * cols];
            var tris = new List<int>(zSteps * ySteps * 6);
            for (int r = 0; r < rows; r++)
            {
                float uz = (float)r / zSteps;
                float z = Mathf.Lerp(0.06f, 0.54f, uz);
                float bow = Mathf.Sin(uz * Mathf.PI) * 0.025f;
                for (int c = 0; c < cols; c++)
                {
                    float uy = (float)c / ySteps;
                    float y = Mathf.Lerp(-0.07f, 0.13f, uy);
                    float curveX = Mathf.Sin(uy * Mathf.PI) * 0.018f;
                    verts[r * cols + c] = new Vector3(xSign * (0.295f + bow + curveX), y, z);
                    uvs[r * cols + c] = new Vector2(uz, uy);
                }
            }
            for (int r = 0; r < zSteps; r++)
            {
                for (int c = 0; c < ySteps; c++)
                {
                    int i0 = r * cols + c;
                    int i1 = i0 + 1;
                    int i2 = (r + 1) * cols + c;
                    int i3 = i2 + 1;
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                }
            }
            var m = new Mesh { name = "SF4_Flanchard" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildSaddleArchMesh(float radiusX, float height, float thickness)
        {
            const int segs = 14;
            var verts = new List<Vector3>((segs + 1) * 4);
            var tris = new List<int>(segs * 24);
            for (int i = 0; i <= segs; i++)
            {
                float u = (float)i / segs;
                float ang = Mathf.Lerp(-0.5f * Mathf.PI, 0.5f * Mathf.PI, u);
                float x = Mathf.Sin(ang) * radiusX;
                float y = Mathf.Cos(ang) * height;
                float thick = thickness * (0.65f + 0.35f * Mathf.Cos(ang));
                Vector3 c = new Vector3(x, y, 0f);
                Vector3 nOut = new Vector3(Mathf.Sin(ang), Mathf.Cos(ang), 0f).normalized;
                verts.Add(c + nOut * (thick * 0.5f) + Vector3.forward * (thick * 0.45f));
                verts.Add(c + nOut * (thick * 0.5f) - Vector3.forward * (thick * 0.45f));
                verts.Add(c - nOut * (thick * 0.5f) - Vector3.forward * (thick * 0.45f));
                verts.Add(c - nOut * (thick * 0.5f) + Vector3.forward * (thick * 0.45f));
            }
            for (int i = 0; i < segs; i++)
            {
                int a = i * 4, b = (i + 1) * 4;
                for (int f = 0; f < 4; f++)
                {
                    int fn = (f + 1) % 4;
                    tris.Add(a + f); tris.Add(b + f); tris.Add(b + fn);
                    tris.Add(a + f); tris.Add(b + fn); tris.Add(a + fn);
                }
            }
            var m = new Mesh { name = "SF4_SaddleArch" };
            m.vertices = verts.ToArray();
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildFlowingRibbonMesh(
            Vector3 rootPt, Vector3 dir, float length, float baseWidth,
            float droop, float waveAmp, float wavePhase)
        {
            const int steps = 12;
            var verts = new Vector3[(steps + 1) * 2];
            var uvs = new Vector2[(steps + 1) * 2];
            var tris = new int[steps * 6];
            Vector3 fwd = dir.normalized;
            Vector3 side = Vector3.Cross(fwd, Vector3.right).normalized;
            if (side.sqrMagnitude < 0.01f) side = Vector3.up;

            for (int i = 0; i <= steps; i++)
            {
                float u = (float)i / steps;
                float w = baseWidth * Mathf.Pow(1f - u, 0.72f) * (0.4f + 0.6f * Mathf.Sin(Mathf.Min(1f, u * 3f) * Mathf.PI * 0.5f));
                Vector3 p = rootPt + fwd * (u * length)
                    + Vector3.down * (u * u * droop)
                    + Vector3.right * (Mathf.Sin(u * Mathf.PI * 2.2f + wavePhase) * waveAmp * u);
                verts[i * 2] = p + side * w;
                verts[i * 2 + 1] = p - side * w;
                uvs[i * 2] = new Vector2(0f, u);
                uvs[i * 2 + 1] = new Vector2(1f, u);
            }
            for (int i = 0; i < steps; i++)
            {
                int a = i * 2;
                tris[i * 6 + 0] = a; tris[i * 6 + 1] = a + 2; tris[i * 6 + 2] = a + 1;
                tris[i * 6 + 3] = a + 1; tris[i * 6 + 4] = a + 2; tris[i * 6 + 5] = a + 3;
            }
            var m = new Mesh { name = "SF4_SpectralRibbon" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris;
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildTaperedBladeMesh(float wBase, float wTip, float len, float thick)
        {
            // Clean beveled diamond-profile bar centered at origin along +Y
            float hy = len * 0.5f;
            float ht = thick * 0.5f;
            var verts = new[]
            {
                new Vector3(-wBase, -hy, 0f), new Vector3(0f, -hy,  ht), new Vector3(wBase, -hy, 0f), new Vector3(0f, -hy, -ht),
                new Vector3(-wTip,   hy, 0f), new Vector3(0f,  hy,  ht * 0.7f), new Vector3(wTip,   hy, 0f), new Vector3(0f,  hy, -ht * 0.7f),
            };
            var tris = new[]
            {
                0,4,1, 1,4,5,  1,5,2, 2,5,6,  2,6,3, 3,6,7,  3,7,0, 0,7,4,
                0,1,2, 0,2,3,  4,6,5, 4,7,6
            };
            var m = new Mesh { name = "SF4_BeveledBar" };
            m.vertices = verts;
            m.triangles = tris;
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildEquineUpperLegMesh(bool isHind)
        {
            // Muscular upper thigh/forearm tapering gracefully down to knee/hock at Y = -0.50!
            float topRx = isHind ? 0.118f : 0.102f;
            float topRz = isHind ? 0.165f : 0.125f;
            float zCurve = isHind ? -0.055f : 0.015f;
            return BuildVerticalLoftMesh(new[]
            {
                new Vector4(0f,  0.04f, 0.00f, 1.00f),
                new Vector4(0f, -0.10f, zCurve * 0.2f, 0.92f),
                new Vector4(0f, -0.26f, zCurve * 0.6f, 0.72f),
                new Vector4(0f, -0.40f, zCurve * 0.9f, 0.56f),
                new Vector4(0f, -0.51f, zCurve * 0.5f, 0.50f),
            }, topRx, topRz, radialSegs: 12);
        }

        private static Mesh BuildEquineLowerLegMesh()
        {
            // Slender equine cannon -> fetlock bulge -> forward-angled pastern down to Y = -0.51!
            return BuildVerticalLoftMesh(new[]
            {
                new Vector4(0f,  0.01f,  0.00f, 1.00f),
                new Vector4(0f, -0.16f, -0.005f, 0.76f),
                new Vector4(0f, -0.32f, -0.010f, 0.72f),
                new Vector4(0f, -0.40f, -0.015f, 0.88f), // fetlock joint
                new Vector4(0f, -0.48f,  0.018f, 0.74f), // sloped pastern
                new Vector4(0f, -0.52f,  0.035f, 0.82f), // hoof coronet
            }, baseRx: 0.056f, baseRz: 0.064f, radialSegs: 12);
        }

        private static Mesh BuildEquineGreaveMesh()
        {
            return BuildVerticalLoftMesh(new[]
            {
                new Vector4(0f, -0.04f, 0.005f, 1.00f),
                new Vector4(0f, -0.18f, 0.004f, 0.88f),
                new Vector4(0f, -0.34f, 0.000f, 0.84f),
            }, baseRx: 0.058f, baseRz: 0.066f, radialSegs: 10);
        }

        private static Mesh BuildPoleynKneeMesh()
        {
            return BuildVerticalLoftMesh(new[]
            {
                new Vector4(0f,  0.055f, 0.00f, 0.72f),
                new Vector4(0f,  0.000f, 0.014f, 1.00f),
                new Vector4(0f, -0.055f, 0.00f, 0.72f),
            }, baseRx: 0.064f, baseRz: 0.072f, radialSegs: 10);
        }

        private static Mesh BuildEquineHoofMesh()
        {
            // Sloped trapezoidal horse hoof (wider ground-contact rim, angled forward toe wall!)
            return BuildVerticalLoftMesh(new[]
            {
                new Vector4(0f,  0.03f, -0.005f, 0.78f),
                new Vector4(0f, -0.02f,  0.008f, 0.94f),
                new Vector4(0f, -0.06f,  0.018f, 1.06f),
            }, baseRx: 0.064f, baseRz: 0.076f, radialSegs: 12);
        }

        private static Mesh BuildVerticalLoftMesh(Vector4[] stations, float baseRx, float baseRz, int radialSegs)
        {
            // stations[r] = (centerX, y, centerZ, scale)
            int rings = stations.Length;
            int cols = radialSegs + 1;
            var verts = new List<Vector3>(rings * cols + 2);
            var uvs = new List<Vector2>(rings * cols + 2);
            var tris = new List<int>(rings * radialSegs * 6);

            for (int r = 0; r < rings; r++)
            {
                Vector4 st = stations[r];
                float vCoord = (float)r / Mathf.Max(1, rings - 1);
                for (int c = 0; c <= radialSegs; c++)
                {
                    float u = (float)c / radialSegs;
                    float ang = u * Mathf.PI * 2f;
                    verts.Add(new Vector3(
                        st.x + Mathf.Sin(ang) * baseRx * st.w,
                        st.y,
                        st.z + Mathf.Cos(ang) * baseRz * st.w));
                    uvs.Add(new Vector2(u, vCoord));
                }
            }

            for (int r = 0; r < rings - 1; r++)
            {
                for (int c = 0; c < radialSegs; c++)
                {
                    int i0 = r * cols + c;
                    int i1 = i0 + 1;
                    int i2 = (r + 1) * cols + c;
                    int i3 = i2 + 1;
                    tris.Add(i0); tris.Add(i2); tris.Add(i1);
                    tris.Add(i1); tris.Add(i2); tris.Add(i3);
                }
            }
            int botCenter = verts.Count;
            Vector4 bot = stations[rings - 1];
            verts.Add(new Vector3(bot.x, bot.y, bot.z));
            uvs.Add(new Vector2(0.5f, 1f));
            int botRing = (rings - 1) * cols;
            for (int c = 0; c < radialSegs; c++)
            {
                tris.Add(botCenter); tris.Add(botRing + c + 1); tris.Add(botRing + c);
            }

            var m = new Mesh { name = "SF4_EquineLimbLoft" };
            m.vertices = verts.ToArray();
            m.uv = uvs.ToArray();
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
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

        private Material MakePbr(Shader sh, string name, Color albedo, float metallic, float roughness, Color emission, float rim, bool doubleSided)
        {
            var m = new Material(sh) { name = name };
            if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", albedo);
            if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", metallic);
            if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", roughness);
            if (m.HasProperty("_EmissionColor")) m.SetColor("_EmissionColor", emission);
            if (m.HasProperty("_EdgeWearStrength")) m.SetFloat("_EdgeWearStrength", metallic > 0.5f ? 0.34f : 0f);
            if (m.HasProperty("_AnisoHighlight")) m.SetFloat("_AnisoHighlight", metallic > 0.5f ? 0.26f : 0f);
            if (m.HasProperty("_RimIntensity")) m.SetFloat("_RimIntensity", rim);
            if (m.HasProperty("_RimColor")) m.SetColor("_RimColor", new Color(0.24f, 0.92f, 1.0f, 1f));
            if (m.HasProperty("_Cull")) m.SetFloat("_Cull", (float)(doubleSided ? CullMode.Off : CullMode.Back));
            ownedMaterials.Add(m);
            return m;
        }

        private Mesh TrackMesh(Mesh m)
        {
            ownedMeshes.Add(m);
            return m;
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
                    tris[ti++] = a; tris[ti++] = b; tris[ti++] = a + 1;
                    tris[ti++] = a + 1; tris[ti++] = b; tris[ti++] = b + 1;
                }
            }
            var m = new Mesh { name = "SF4_Torus" };
            m.vertices = verts;
            m.normals = norms;
            m.uv = uvs;
            m.triangles = tris;
            m.RecalculateBounds();
            return m;
        }

        public static Mesh BuildConeMesh(float bottomR, float topR, float height, int segs)
        {
            int vertCount = (segs + 1) * 2 + 2;
            var verts = new Vector3[vertCount];
            var uvs = new Vector2[vertCount];
            var tris = new List<int>(segs * 12);
            float hy = height * 0.5f;
            for (int i = 0; i <= segs; i++)
            {
                float u = (float)i / segs;
                float a = u * Mathf.PI * 2f;
                float ca = Mathf.Cos(a), sa = Mathf.Sin(a);
                verts[i * 2] = new Vector3(bottomR * ca, -hy, bottomR * sa);
                uvs[i * 2] = new Vector2(u, 0f);
                verts[i * 2 + 1] = new Vector3(topR * ca, hy, topR * sa);
                uvs[i * 2 + 1] = new Vector2(u, 1f);
            }
            int botCenter = (segs + 1) * 2;
            int topCenter = botCenter + 1;
            verts[botCenter] = new Vector3(0f, -hy, 0f);
            verts[topCenter] = new Vector3(0f, hy, 0f);
            for (int i = 0; i < segs; i++)
            {
                int a = i * 2;
                int b = (i + 1) * 2;
                tris.Add(a); tris.Add(a + 1); tris.Add(b);
                tris.Add(a + 1); tris.Add(b + 1); tris.Add(b);
                tris.Add(botCenter); tris.Add(a); tris.Add(b);
                tris.Add(topCenter); tris.Add(b + 1); tris.Add(a + 1);
            }
            var m = new Mesh { name = "SF4_Cone" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }
    }
}
