using System;
using System.Collections.Generic;
using System.IO;
using System.Threading.Tasks;
using GLTFast;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Orchestrates all 4 heroes' flagship 3D props, 5.20s Dual-Spotlight Round-1 Entrances (with dramatic
    /// slow-motion beats & authentic mounted dismount / blade draw choreography), and live combat props:
    /// - Xu Xiao (King of the Legion): Monumental sculpted 1.22x `SF4LegionWarhorse` mounted gallop ->
    ///   horse rear + slow-mo saddle vault dismount -> seismic slam + greatsword draw/salute; PLUS live
    ///   procedural 18-link Bezier 3D Shadow Chain with 3 crossed torso shackle rings!
    /// - Wu Yong (Shogun): Live rigged 36-clip `SF4ShogunCompanion` (Oni-Kabuto + Menpo + Kuwa-gata Horns +
    ///   spectral Fresnel rim + ink smoke) ALWAYS active on the battlefield + asynchronous Odachi raid!
    /// - Sun Deng (Monkey King): High golden Somersault Cloud (筋斗云) sky descent + calibrated 1.53m
    ///   `DuelProp_MonkeyPillar.glb` Ascension Pillar with underground emerge/sink & golden sparks!
    /// - Liu Quanwei (Shadow Emperor): Imperial violet Shadow Rift lightning arrival + 3D flying Shadow Dart
    ///   / Beast Venom Stinger projectile + zero-hitch preloaded Shadow Beast swap!
    /// </summary>
    public sealed class SF4HeroPropsDirector : MonoBehaviour
    {
        public sealed class ProceduralChainRig
        {
            public GameObject root;
            public Transform[] links;
            public Transform tipHook;
            public Transform shackleRoot;
            public GameObject shadowWispGo;
            public Mesh shadowWispMesh;
            public GameObject soulArcGo;
            public Mesh soulArcMesh;
            public Material darkIronMat;
            public Material goldAccentMat;
            public Material spectralRimMat;
            public Material shadowWispMat;
            public Material soulArcMat;
            public Texture2D soulArcTex;
            public Mesh linkMesh;
            public Mesh shackleMesh;
            public Mesh spikeMesh;
            public Mesh hookMesh;
            // Pre-allocated zero-GC dynamic ribbon buffers for 60fps iOS Metal
            public Vector3[] wispVerts;
            public Vector2[] wispUvs;
            public Color[] wispCols;
            public int[] wispTris;
            public Vector3[] wispPtsBuf;
            public Vector3[] arcVerts;
            public Vector2[] arcUvs;
            public Color[] arcCols;
            public int[] arcTris;
            public Vector3[] arcPtsBuf;
            public bool dynamicTopologiesInitialized;
        }

        public sealed class ShadowDartState
        {
            public GameObject go;
            public bool active;
            public float x;
            public float y;
            public float dir;
            public int lifeTicks;
            public bool isBeast;
            public bool hitApplied;
            public Material mat;
        }

        private readonly SF4LegionWarhorse[] warhorses = new SF4LegionWarhorse[2];
        private readonly SF4ShogunCompanion[] companions = new SF4ShogunCompanion[2];
        private readonly GameObject[] pillars = new GameObject[2];
        private readonly ProceduralChainRig[] chains = new ProceduralChainRig[2];
        private readonly ShadowDartState[] darts = new ShadowDartState[2];
        private readonly List<GltfImport> ownedPropGltfs = new();

        private readonly float[] chainTimer = new float[2];
        private readonly float[] chainDuration = new float[2];
        private readonly bool[] chainSnagged = new bool[2];
        private readonly Vector3[] chainStart = new Vector3[2];
        private readonly Vector3[] chainEnd = new Vector3[2];

        private readonly float[] pillarTimer = new float[2];
        private readonly float[] pillarDuration = new float[2];
        private readonly float[] pillarAnchorX = new float[2];

        private readonly float[] warhorseChargeTimer = new float[2];
        private readonly float[] warhorseChargeDuration = new float[2];
        private readonly float[] warhorseChargeX = new float[2];
        private readonly float[] warhorseChargeDir = new float[2];
        private readonly bool[] warhorseChargeImpactFired = new bool[2];

        private readonly bool[] introAudioFired = new bool[2];
        private readonly bool[] introBurstFired = new bool[2];
        private readonly bool[] introSlowMoFired = new bool[2];
        private readonly bool[] introCrimsonSlashFired = new bool[2];
        private float lastIntroElapsed = -1f;
        private float introTrailAccum;
        private bool introTrailPulseThisFrame;
        private bool introPropsActive;
        private int chainWaveFrame;
        private int preloadGeneration;

        private const int ChainLinkCount = 26;
        private const int ChainRibbonSegs = 28;
        public const float P1SpotlightStart = 0.00f;
        public const float P1SpotlightDur = 2.95f;
        public const float P2SpotlightStart = 2.95f;
        public const float P2SpotlightDur = 2.55f;

        public SF4ShogunCompanion GetCompanion(int side) => (side >= 0 && side < 2) ? companions[side] : null;
        public SF4LegionWarhorse GetWarhorse(int side) => (side >= 0 && side < 2) ? warhorses[side] : null;
        public GameObject GetMonkeyPillar(int side) => (side >= 0 && side < 2) ? pillars[side] : null;
        public ProceduralChainRig GetChain(int side) => (side >= 0 && side < 2) ? chains[side] : null;
        public bool IsWarhorseChargeActive(int side) => side >= 0 && side < 2 && warhorseChargeTimer[side] > 0f;

        public async Task PreloadForFightersAsync(
            SF4FighterController p1,
            SF4FighterController p2,
            string assetRoot,
            Func<bool> isCancelled = null,
            Func<string, GltfImport> sharedGltfLookup = null)
        {
            ClearProps();
            int gen = preloadGeneration;
            bool Cancelled() => this == null || gen != preloadGeneration || (isCancelled != null && isCancelled());

            var list = new[] { p1, p2 };
            for (int i = 0; i < 2; i++)
            {
                if (Cancelled()) return;
                ResetIntroFlags(i);
                if (list[i] == null) continue;

                switch (list[i].Hero)
                {
                    case HeroId.XuXiao:
                    {
                        string horsePath = FindFile(assetRoot, "DuelProp_LegionWarhorse.glb");
                        var horse = await SF4LegionWarhorse.CreateAsync(transform, i, horsePath);
                        if (Cancelled())
                        {
                            horse?.Dispose();
                            return;
                        }
                        warhorses[i] = horse;
                        chains[i] = BuildProceduralChain(i);
                        break;
                    }

                    case HeroId.WuYong:
                    {
                        string wuPath = FindFile(assetRoot, "DuelChar_wuYong.glb");
                        GltfImport sharedWu = sharedGltfLookup != null ? sharedGltfLookup(wuPath) : null;
                        var comp = await SF4ShogunCompanion.CreateAsync(transform, i, wuPath, sharedWu);
                        if (Cancelled())
                        {
                            comp?.Dispose();
                            return;
                        }
                        companions[i] = comp;
                        if (companions[i] != null)
                        {
                            companions[i].ResetForRound(i == 0 ? -1.55f : 1.55f, i == 0 ? 1f : -1f);
                        }
                        break;
                    }

                    case HeroId.SunDeng:
                    {
                        var pil = await LoadPropGlbAsync(assetRoot, "DuelProp_MonkeyPillar.glb", $"SF4_MonkeyPillar_{i}", gen, isCancelled);
                        if (Cancelled())
                        {
                            DestroySafe(pil);
                            return;
                        }
                        pillars[i] = pil != null ? pil : BuildFallbackPillar(i);
                        CalibrateMonkeyPillar(pillars[i].transform);
                        pillars[i].SetActive(false);
                        break;
                    }

                    case HeroId.LiuQuanwei:
                        darts[i] = BuildShadowDart(i);
                        break;
                }
            }
        }

        /// <summary>Synchronous attachment helper for headless Editor gameplay & visual self-checks.</summary>
        public void AttachSyncPropsForTesting(int side, HeroId hero, SF4ShogunCompanion comp = null, GameObject pillarGo = null, SF4LegionWarhorse horse = null)
        {
            ResetIntroFlags(side);
            if (hero == HeroId.XuXiao)
            {
                warhorses[side]?.Dispose();
                warhorses[side] = horse;
                if (chains[side] == null) chains[side] = BuildProceduralChain(side);
            }
            else if (hero == HeroId.WuYong && comp != null)
            {
                companions[side]?.Dispose();
                companions[side] = comp;
                companions[side].ResetForRound(side == 0 ? -1.55f : 1.55f, side == 0 ? 1f : -1f);
            }
            else if (hero == HeroId.SunDeng)
            {
                pillars[side] = pillarGo != null ? pillarGo : BuildFallbackPillar(side);
                CalibrateMonkeyPillar(pillars[side].transform);
                pillars[side].SetActive(false);
            }
            else if (hero == HeroId.LiuQuanwei)
            {
                if (darts[side] == null) darts[side] = BuildShadowDart(side);
            }
        }

        /// <summary>
        /// Briefly activates every prop renderer INSIDE the camera frustum at ~0.015x (guaranteed non-culled on Metal TBDR)
        /// during the prewarm frames so Metal/URP compiles & caches every prop PSO before Round 1 Frame 0!
        /// </summary>
        public void SetPrewarmAllProps(bool active, Camera cam = null)
        {
            Vector3 anchor = cam != null
                ? cam.transform.position + cam.transform.forward * 3.8f
                : new Vector3(0f, 1.4f, -3.5f);
            for (int i = 0; i < 2; i++)
            {
                warhorses[i]?.SetPrewarmVisible(active, cam);
                companions[i]?.SetPrewarmVisible(active, cam);
                if (chains[i]?.root != null)
                {
                    chains[i].root.SetActive(active);
                    if (active)
                    {
                        chains[i].root.transform.position = anchor + new Vector3((i - 0.5f) * 0.2f, -0.25f, 0f);
                        chains[i].root.transform.localScale = Vector3.one * 0.015f;
                    }
                    else
                    {
                        chains[i].root.transform.position = Vector3.zero;
                        chains[i].root.transform.localScale = Vector3.one;
                    }
                }
                if (pillars[i] != null)
                {
                    if (active)
                    {
                        pillars[i].SetActive(true);
                        pillars[i].transform.position = anchor + new Vector3(0.15f * (i + 1), -0.25f, 0f);
                        pillars[i].transform.localScale = Vector3.one * 0.015f;
                    }
                    else
                    {
                        pillars[i].transform.position = Vector3.zero;
                        CalibrateMonkeyPillar(pillars[i].transform);
                        pillars[i].SetActive(false);
                    }
                }
                if (darts[i]?.go != null)
                {
                    darts[i].go.SetActive(active);
                    if (active)
                    {
                        darts[i].go.transform.position = anchor + new Vector3(-0.15f * (i + 1), -0.25f, 0f);
                        darts[i].go.transform.localScale = Vector3.one * 0.015f;
                    }
                    else
                    {
                        darts[i].go.transform.localScale = Vector3.one * 0.72f;
                    }
                }
            }
        }

        public void ResetIntroSequence(SF4FighterController[] fighters)
        {
            lastIntroElapsed = -1f;
            introTrailAccum = 0f;
            introTrailPulseThisFrame = false;
            introPropsActive = true;
            for (int i = 0; i < 2; i++)
            {
                ResetIntroFlags(i);
                chainTimer[i] = 0f;
                chainSnagged[i] = false;
                if (chains[i]?.root != null) chains[i].root.SetActive(false);
                pillarTimer[i] = 0f;
                if (pillars[i] != null) pillars[i].SetActive(false);
                if (darts[i] != null)
                {
                    darts[i].active = false;
                    darts[i].go?.SetActive(false);
                }
                if (fighters != null && i < fighters.Length && fighters[i] != null && companions[i] != null)
                {
                    companions[i].ResetForRound(i == 0 ? -1.55f : 1.55f, i == 0 ? 1f : -1f);
                }
            }
        }

        public void ResetRoundCombatProps(SF4FighterController[] fighters)
        {
            for (int i = 0; i < 2; i++)
            {
                warhorses[i]?.Hide();
                warhorseChargeTimer[i] = 0f;
                warhorseChargeImpactFired[i] = false;
                chainTimer[i] = 0f;
                chainSnagged[i] = false;
                if (chains[i]?.root != null) chains[i].root.SetActive(false);
                pillarTimer[i] = 0f;
                if (pillars[i] != null) pillars[i].SetActive(false);
                if (darts[i] != null)
                {
                    darts[i].active = false;
                    darts[i].go?.SetActive(false);
                }
                if (fighters != null && i < fighters.Length && fighters[i] != null && companions[i] != null)
                {
                    companions[i].ResetForRound(fighters[i].transform.position.x, fighters[i].Facing);
                }
            }
        }

        public void EndIntroAndCleanup(SF4FighterController[] fighters)
        {
            introPropsActive = false;
            for (int i = 0; i < 2; i++)
            {
                warhorses[i]?.Hide();
                if (pillars[i] != null && pillarTimer[i] <= 0f) pillars[i].SetActive(false);
                if (fighters != null && i < fighters.Length && fighters[i] != null)
                {
                    fighters[i].SetIntroWeaponTrail(null);
                    fighters[i].ClearIntroPose();
                    if (companions[i] != null)
                    {
                        companions[i].ResetForRound(fighters[i].transform.position.x, fighters[i].Facing);
                    }
                }
            }
        }

        public void ApplyCompanionInterpolation(float alpha)
        {
            for (int i = 0; i < 2; i++) companions[i]?.ApplyInterpolatedTransform(alpha);
        }

        public void RetractCompanion(int side)
        {
            if (side >= 0 && side < 2) companions[side]?.RetractToFollow();
        }

        /// <summary>
        /// Drives all 4 heroes' full Dual-Spotlight Round-1 Entrances with authentic poses,
        /// slower dignified warhorse ride-in, crimson-red mounted greatsword draw, saddle vault dismount,
        /// slow-mo beats, trails, decals & impact flashes!
        /// </summary>
        public void StepIntroEntrances(float introElapsed, SF4FighterController[] fighters, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            if (!introPropsActive || fighters == null || fighters.Length < 2) return;
            float dt = lastIntroElapsed < 0f ? 0.016f : Mathf.Clamp(introElapsed - lastIntroElapsed, 0f, 0.1f);
            lastIntroElapsed = introElapsed;
            introTrailAccum += dt;
            if (introTrailAccum >= 0.133f)
            {
                introTrailAccum -= 0.133f;
                introTrailPulseThisFrame = true;
            }
            else
            {
                introTrailPulseThisFrame = false;
            }

            StepSingleHeroEntrance(0, introElapsed, P1SpotlightStart, P1SpotlightDur, fighters[0], vfx, hitFeel);
            StepSingleHeroEntrance(1, introElapsed, P2SpotlightStart, P2SpotlightDur, fighters[1], vfx, hitFeel);
        }

        private void StepSingleHeroEntrance(
            int idx, float t, float startT, float dur,
            SF4FighterController f, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            float baseX = idx == 0 ? -1.55f : 1.55f;
            float facing = idx == 0 ? 1f : -1f;
            float pan = idx == 0 ? -0.35f : 0.35f;
            float localT = t - startT;
            f.Facing = facing;

            if (localT < 0f)
            {
                warhorses[idx]?.Hide();
                f.SetIntroWeaponTrail(null);
                switch (f.Hero)
                {
                    case HeroId.XuXiao:
                        f.transform.position = new Vector3(baseX - facing * 4.05f, 1.18f, 0f);
                        f.SetIntroPose("idle", 0f, riderWeight: 1f, opacity: 0f);
                        break;
                    case HeroId.SunDeng:
                        f.transform.position = new Vector3(baseX - facing * 1.15f, 3.35f, 0f);
                        f.SetIntroPose("monkey_climb_forward", 0.15f, opacity: 0f);
                        break;
                    default:
                        f.transform.position = new Vector3(baseX - facing * 1.55f, 0f, 0f);
                        f.SetIntroPose("idle", 0f, opacity: 0f);
                        if (companions[idx]?.Root != null) companions[idx].Root.SetActive(false);
                        break;
                }
                return;
            }

            // Finish faceoff phase cleanly in combat idle stance (and keep P1 Wu Yong companion breathing alive during P2 intro!)
            if (localT >= dur + 0.18f)
            {
                warhorses[idx]?.Hide();
                if (pillars[idx] != null) pillars[idx].SetActive(false);
                f.SetIntroWeaponTrail(null);
                f.transform.position = new Vector3(baseX, 0f, 0f);
                f.ClearIntroPose();
                companions[idx]?.StepIdleDuringWait(t, facing);
                return;
            }

            float u = Mathf.Clamp01(localT / dur);

            switch (f.Hero)
            {
                case HeroId.XuXiao:
                    StepXuXiaoEntrance(idx, f, baseX, facing, pan, localT, u, vfx, hitFeel);
                    break;
                case HeroId.WuYong:
                    StepWuYongEntrance(idx, f, baseX, facing, pan, localT, u, vfx, hitFeel);
                    break;
                case HeroId.SunDeng:
                    StepSunDengEntrance(idx, f, baseX, facing, pan, localT, u, vfx, hitFeel);
                    break;
                default:
                    StepLiuEntrance(idx, f, baseX, facing, pan, localT, u, vfx, hitFeel);
                    break;
            }
        }

        private void StepXuXiaoEntrance(
            int idx, SF4FighterController f, float baseX, float facing, float pan,
            float localT, float u, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            const float gallopEnd = 0.38f;
            const float mountedDrawEnd = 0.68f;
            const float vaultEnd = 0.86f;
            float startHorseX = baseX - facing * 4.05f;
            float stopHorseX = baseX - facing * 1.12f;
            var horse = warhorses[idx];
            Color crimsonHdr = new Color(2.55f, 0.22f, 0.08f, 1f);
            Color crimsonGoldHdr = new Color(2.30f, 0.42f, 0.12f, 1f);

            if (u < gallopEnd)
            {
                if (!introAudioFired[idx])
                {
                    introAudioFired[idx] = true;
                    SF4NativeBridge.Instance?.EmitSound("warhorseGallop", 0.90f, pan);
                }
                float gu = u / gallopEnd;
                float ease = 1f - Mathf.Pow(1f - gu, 2.3f);
                float hx = Mathf.Lerp(startHorseX, stopHorseX, ease);
                float bob = Mathf.Abs(Mathf.Sin(localT * 10.2f)) * 0.095f;
                horse?.PoseGallop(hx, facing, localT, 0f);
                f.transform.position = new Vector3(hx - facing * 0.08f, 0.72f + bob, 0.08f);
                f.SetIntroWeaponTrail(null);
                f.SetIntroPose("idle", (localT * 0.62f) % 1f, riderWeight: 1.0f, armRaiseDeg: -10f, torsoLeanDeg: 8f, opacity: 1f);
                if (introTrailPulseThisFrame)
                {
                    vfx?.SpawnInkCloud(new Vector3(hx - facing * 0.68f, 0.22f, 0.12f), new Color(0.28f, 0.22f, 0.20f, 0.62f), 0.90f, 0.42f);
                }
            }
            else if (u < mountedDrawEnd)
            {
                // BEAT 2: Mounted Crimson-Red Greatsword Draw ("拔剑是在马上拔剑 红色的")!
                float drawU = (u - gallopEnd) / (mountedDrawEnd - gallopEnd);
                horse?.PoseProudHalt(stopHorseX, facing, drawU, 0f);
                float swayY = Mathf.Sin(drawU * Mathf.PI) * 0.04f;
                f.transform.position = new Vector3(stopHorseX - facing * 0.06f, 0.72f + swayY, 0.08f);
                f.SetIntroWeaponTrail(crimsonHdr);
                // Sweep greatsword cleanly from low hip scabbard (+52° down) up-forward (-18° raised) in blazing crimson mounted draw!
                float armDeg = Mathf.Lerp(52f, -18f, drawU * drawU * (3f - 2f * drawU));
                f.SetIntroPose("victory", 0.08f + drawU * 0.54f, riderWeight: 1.0f, armRaiseDeg: armDeg, torsoLeanDeg: Mathf.Lerp(10f, -5f, drawU), opacity: 1f);

                if (!introSlowMoFired[idx] && drawU >= 0.26f)
                {
                    introSlowMoFired[idx] = true;
                    hitFeel?.TriggerIntroSlowMo(0.42f, 0.44f);
                    SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.92f, pan);
                    SF4NativeBridge.Instance?.EmitSound("bladeWhooshHeavy", 0.88f, pan);
                }
                if (!introCrimsonSlashFired[idx] && drawU >= 0.42f)
                {
                    introCrimsonSlashFired[idx] = true;
                    Color crimsonCore = new Color(2.55f, 0.36f, 0.14f, 1f);
                    Vector3 bladeArcPos = new Vector3(stopHorseX + facing * 0.44f, 1.92f, -0.06f);
                    vfx?.SpawnSlash3D(bladeArcPos, Quaternion.Euler(10f, facing >= 0f ? 0f : 180f, 18f),
                        crimsonHdr, scale: 0.78f, duration: 0.38f, wide: false, coreOverride: crimsonCore);
                    vfx?.SpawnSparkImpact(new Vector3(stopHorseX + facing * 1.12f, 2.08f, -0.06f), crimsonHdr, 1.45f, 0.40f, heavy: true);
                    SF4NativeBridge.Instance?.EmitHaptic(2, 0.82f);
                }
            }
            else if (u < vaultEnd)
            {
                // BEAT 3: Warhorse Rears + Athletic Saddle Vault Dismount ("下马")!
                float vu = (u - mountedDrawEnd) / (vaultEnd - mountedDrawEnd);
                float ease = vu * vu * (3f - 2f * vu);
                horse?.PoseRear(stopHorseX, facing, vu, 0f);
                float fx = Mathf.Lerp(stopHorseX - facing * 0.06f, baseX, ease);
                float fy = 0.72f * (1f - ease) + Mathf.Sin(vu * Mathf.PI) * 0.78f;
                float fz = Mathf.Lerp(0.08f, 0f, ease);
                f.transform.position = new Vector3(fx, Mathf.Max(0f, fy), fz);
                f.SetIntroWeaponTrail(crimsonHdr);
                f.SetIntroPose("heavy", 0.16f + vu * 0.48f, riderWeight: Mathf.Max(0f, 1f - vu * 2.4f), armRaiseDeg: -16f * (1f - vu), torsoLeanDeg: 10f * vu, opacity: 1f);
            }
            else
            {
                // BEAT 4: Grounded Landing Slam + Final Paladin Salute + Warhorse Dissolve!
                float settleU = Mathf.Clamp01((u - vaultEnd) / (1f - vaultEnd));
                f.transform.position = new Vector3(baseX, 0f, 0f);
                f.SetIntroWeaponTrail(settleU < 0.45f ? crimsonHdr : null);
                f.SetIntroPose("victory", 0.54f + settleU * 0.42f, riderWeight: 0f, opacity: 1f);

                if (!introBurstFired[idx])
                {
                    introBurstFired[idx] = true;
                    vfx?.SpawnGroundFissure(new Vector3(baseX, 0f, 0f), facing, crimsonGoldHdr, 1.38f, 1.45f);
                    vfx?.SpawnGroundImpactDust(new Vector3(baseX, 0.05f, 0f), crimsonGoldHdr, 1.25f);
                    vfx?.SpawnSparkImpact(new Vector3(baseX + facing * 0.25f, 0.55f, 0f), crimsonHdr, 1.60f, 0.36f, heavy: true);
                    vfx?.SpawnShadowSmokePlume(new Vector3(stopHorseX, 1.05f, 0.10f), crimsonGoldHdr, smokeCount: 14, emberCount: 18, spreadRadius: 0.85f);
                    hitFeel?.TriggerImpact(new Vector2(facing, -0.35f), true, false);
                    SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.90f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(2, 0.92f);
                }

                if (horse != null)
                {
                    if (settleU < 0.88f)
                    {
                        float dissolveU = settleU / 0.88f;
                        horse.PoseRear(stopHorseX - facing * dissolveU * 0.42f, facing, 1f, dissolveU);
                    }
                    else
                    {
                        horse.Hide();
                    }
                }
            }
        }

        private void StepWuYongEntrance(
            int idx, SF4FighterController f, float baseX, float facing, float pan,
            float localT, float u, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            // Wu Yong + Animated Oni-Kabuto Retainer: Shadow stride -> Dual Samurai formation -> Slow-Mo Iaido Odachi Unsheath!
            if (u < 0.44f)
            {
                float gu = u / 0.44f;
                float ease = 1f - Mathf.Pow(1f - gu, 3f);
                float wx = baseX - facing * 1.65f * (1f - ease);
                f.transform.position = new Vector3(wx, 0f, 0f);
                f.SetIntroPose("walk", gu, opacity: 1f);
                companions[idx]?.PoseIntroFormation(wx, facing, localT, false, vfx);
                if (introTrailPulseThisFrame)
                {
                    vfx?.SpawnInkCloud(new Vector3(wx, 0.85f, 0.15f), SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.72f, 1.05f, 0.40f);
                }
            }
            else
            {
                float su = Mathf.Clamp01((u - 0.44f) / 0.56f);
                f.transform.position = new Vector3(baseX, 0f, 0f);
                f.SetIntroPose("victory", 0.12f + su * 0.80f, opacity: 1f);
                companions[idx]?.PoseIntroFormation(baseX, facing, localT, su >= 0.45f, vfx);

                if (!introSlowMoFired[idx] && su >= 0.30f)
                {
                    introSlowMoFired[idx] = true;
                    hitFeel?.TriggerIntroSlowMo(0.42f, 0.38f);
                }
                if (!introBurstFired[idx] && su >= 0.48f)
                {
                    introBurstFired[idx] = true;
                    Color sig = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
                    vfx?.SpawnSlash3D(new Vector3(baseX + facing * 0.55f, 1.24f, 0f),
                        Quaternion.Euler(-8f, facing >= 0f ? 0f : 180f, -18f), sig, scale: 1.25f, duration: 0.28f, wide: true);
                    vfx?.SpawnSparkImpact(new Vector3(baseX + facing * 0.85f, 1.22f, 0f), sig, 1.45f, 0.34f, heavy: true);
                    vfx?.SpawnShadowSmokePlume(new Vector3(baseX - facing * 0.45f, 1.0f, 0.35f), sig, 12, 16, 0.72f);
                    hitFeel?.TriggerImpact(new Vector2(facing, 0.1f), true, false);
                    SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.88f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.80f);
                }
            }
        }

        private void StepSunDengEntrance(
            int idx, SF4FighterController f, float baseX, float facing, float pan,
            float localT, float u, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            // Sun Deng: High descent atop golden Somersault Cloud + carved Dragon Monkey Pillar rising -> Slow-Mo Landing & Jingu Flourish!
            if (u < 0.50f)
            {
                float du = u / 0.50f;
                float fall = 1f - du * du;
                float sx = baseX - facing * 1.25f * (1f - du);
                float sy = 3.35f * fall;
                f.transform.position = new Vector3(sx, sy, 0f);
                f.SetIntroPose("monkey_climb_forward", 0.14f + du * 0.64f, opacity: 1f);
                if (!introAudioFired[idx])
                {
                    introAudioFired[idx] = true;
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.84f, pan);
                }
                if (!introSlowMoFired[idx] && du >= 0.55f)
                {
                    introSlowMoFired[idx] = true;
                    hitFeel?.TriggerIntroSlowMo(0.40f, 0.38f);
                }
                if (introTrailPulseThisFrame)
                {
                    vfx?.SpawnGoldenCloud(new Vector3(sx, Mathf.Max(0.22f, sy + 0.08f), 0.12f), 1.65f, 0.58f, new Vector3(0f, -0.35f, 0f));
                }
                if (pillars[idx] != null)
                {
                    pillars[idx].SetActive(true);
                    float py = Mathf.Lerp(-1.65f, 0f, Mathf.SmoothStep(0f, 1f, du));
                    pillars[idx].transform.position = new Vector3(baseX - facing * 0.88f, py, 0.36f);
                }
            }
            else
            {
                float fu = Mathf.Clamp01((u - 0.50f) / 0.50f);
                f.transform.position = new Vector3(baseX, 0f, 0f);
                f.SetIntroPose("weapon_forward", 0.22f + fu * 0.65f, opacity: 1f);

                if (!introBurstFired[idx])
                {
                    introBurstFired[idx] = true;
                    Color sig = SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng);
                    vfx?.SpawnGoldenCloud(new Vector3(baseX, 0.32f, 0f), 2.15f, 0.72f);
                    vfx?.SpawnSparkImpact(new Vector3(baseX, 0.52f, 0f), sig, 1.65f, 0.38f, heavy: true);
                    vfx?.SpawnGroundFissure(new Vector3(baseX, 0f, 0f), facing, sig, 1.32f, 1.45f);
                    hitFeel?.TriggerImpact(new Vector2(facing, -0.3f), true, false);
                    SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.84f, pan);
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.86f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(2, 0.86f);
                }
                if (pillars[idx] != null)
                {
                    if (fu > 0.68f)
                    {
                        float sinkU = (fu - 0.68f) / 0.32f;
                        pillars[idx].transform.position = new Vector3(baseX - facing * 0.88f, Mathf.Lerp(0f, -1.75f, sinkU), 0.36f);
                    }
                    if (fu >= 0.98f) pillars[idx].SetActive(false);
                }
            }
        }

        private void StepLiuEntrance(
            int idx, SF4FighterController f, float baseX, float facing, float pan,
            float localT, float u, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            // Liu Quanwei: Emerges from obsidian-violet Shadow Rift & lightning -> Slow-Mo Imperial Shadow Burst & Salute!
            if (u < 0.52f)
            {
                float vu = u / 0.52f;
                float ease = 1f - Mathf.Pow(1f - vu, 3f);
                float lx = baseX - facing * 1.40f * (1f - ease);
                f.transform.position = new Vector3(lx, 0f, 0f);
                f.SetIntroPose("emperor_transition", 0.08f + vu * 0.28f, opacity: 1f);
                if (!introAudioFired[idx])
                {
                    introAudioFired[idx] = true;
                    SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.86f, pan);
                    vfx?.SpawnLightning(new Vector3(baseX, 1.45f, 0.08f), SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei), 2.5f, 0.36f);
                }
                if (introTrailPulseThisFrame)
                {
                    vfx?.SpawnShadowSmokePlume(new Vector3(lx, 0.95f, 0.12f), SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei), 8, 10, 0.62f);
                }
            }
            else
            {
                float su = Mathf.Clamp01((u - 0.52f) / 0.48f);
                f.transform.position = new Vector3(baseX, 0f, 0f);
                f.SetIntroPose("victory", 0.14f + su * 0.78f, opacity: 1f);
                if (!introSlowMoFired[idx])
                {
                    introSlowMoFired[idx] = true;
                    hitFeel?.TriggerIntroSlowMo(0.42f, 0.38f);
                }
                if (!introBurstFired[idx])
                {
                    introBurstFired[idx] = true;
                    Color sig = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
                    vfx?.SpawnLightning(new Vector3(baseX, 1.38f, 0f), sig, 2.4f, 0.34f);
                    vfx?.SpawnSparkImpact(new Vector3(baseX, 1.05f, 0f), sig, 1.55f, 0.36f, heavy: true);
                    vfx?.SpawnShadowSmokePlume(new Vector3(baseX, 1.0f, 0.08f), sig, 14, 18, 0.82f);
                    hitFeel?.TriggerImpact(new Vector2(facing, 0.15f), true, false);
                    SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.78f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.82f);
                }
            }
        }

        // MARK: - Live Combat Props (Retainer Raid, 26-Link Bezier Chain, Monkey Pillar, Liu Shadow Dart)

        public bool TriggerWuYongRetainerRaid(int idx, SF4FighterController owner, SF4FighterController opp, SF4VFXPool vfx, bool bypassCooldown = false, bool crossUp = false)
        {
            if (companions[idx] == null) return false;
            return companions[idx].TriggerRaid(owner, opp, vfx, bypassCooldown, crossUp);
        }

        /// <summary>Plan C P1: Summons Xu Xiao's preloaded spectral destrier for a 0.65s battlefield stampede charge.</summary>
        public bool TriggerXuXiaoWarhorseCharge(int idx, SF4FighterController caster, SF4VFXPool vfx)
        {
            if (idx < 0 || idx >= 2 || caster == null) return false;
            float dir = caster.Facing >= 0f ? 1f : -1f;
            warhorseChargeDir[idx] = dir;
            warhorseChargeX[idx] = Mathf.Clamp(caster.transform.position.x - dir * 2.25f, -4.65f, 4.65f);
            warhorseChargeDuration[idx] = 0.66f;
            warhorseChargeTimer[idx] = 0.66f;
            warhorseChargeImpactFired[idx] = false;
            if (warhorses[idx] != null)
            {
                warhorses[idx].PoseGallop(warhorseChargeX[idx], dir, 0f, dissolve: 0.35f);
            }
            Color emberGold = SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao);
            vfx?.SpawnShadowSmokePlume(new Vector3(warhorseChargeX[idx], 0.55f, 0.2f), emberGold, smokeCount: 8, emberCount: 12, spreadRadius: 0.45f);
            SF4NativeBridge.Instance?.EmitSound("warhorseGallop", 0.90f, Mathf.Clamp(caster.transform.position.x / 4f, -0.7f, 0.7f));
            return true;
        }

        public void TriggerXuXiaoChain(int idx, SF4FighterController caster, SF4FighterController target, bool snagged)
        {
            if (chains[idx] == null || caster == null || target == null) return;
            chainStart[idx] = caster.LeftHandTransform != null
                ? caster.LeftHandTransform.position
                : caster.transform.position + new Vector3(caster.Facing * 0.42f, 1.18f, 0f);
            chainEnd[idx] = snagged
                ? (target.ChestTransform != null ? target.ChestTransform.position : target.transform.position + Vector3.up * 1.08f)
                : chainStart[idx] + new Vector3(caster.Facing * 4.10f, 0f, 0f);
            chainSnagged[idx] = snagged;
            chainDuration[idx] = snagged ? 0.58f : 0.44f;
            chainTimer[idx] = chainDuration[idx];
            chains[idx].root.SetActive(true);
            float pan = Mathf.Clamp(caster.transform.position.x / 4.0f, -0.7f, 0.7f);
            SF4NativeBridge.Instance?.EmitSound("legionChainRattle", 0.92f, pan);
        }

        public void SetChainSnagged(int idx, bool snagged, SF4FighterController target = null)
        {
            if (idx < 0 || idx >= 2 || chains[idx] == null) return;
            chainSnagged[idx] = snagged;
            if (snagged)
            {
                if (target != null)
                {
                    chainEnd[idx] = target.ChestTransform != null
                        ? target.ChestTransform.position
                        : target.transform.position + Vector3.up * 1.08f;
                }
                chainDuration[idx] = 0.58f;
                chainTimer[idx] = Mathf.Max(chainTimer[idx], 0.48f);
            }
        }

        public void CancelChain(int idx)
        {
            if (idx < 0 || idx >= 2) return;
            chainSnagged[idx] = false;
            chainTimer[idx] = 0f;
            if (chains[idx]?.root != null) chains[idx].root.SetActive(false);
        }

        public void ShowSunDengPillar(int idx, float xPos, float durationSec, SF4VFXPool vfx)
        {
            if (pillars[idx] == null) return;
            bool alreadyRaised = pillars[idx].activeSelf && pillars[idx].transform.position.y > -0.35f;
            pillarAnchorX[idx] = xPos;
            pillarDuration[idx] = Mathf.Max(0.45f, durationSec);
            pillarTimer[idx] = pillarDuration[idx];
            pillars[idx].SetActive(true);
            if (!alreadyRaised)
            {
                pillars[idx].transform.position = new Vector3(xPos, -1.55f, 0.02f);
            }
            else
            {
                pillars[idx].transform.position = new Vector3(xPos, pillars[idx].transform.position.y, 0.02f);
            }
            vfx?.SpawnGoldenCloud(new Vector3(xPos, 0.35f, 0f), 1.85f, 0.56f);
        }

        public void SpawnLiuShadowDart(int idx, SF4FighterController caster, SF4VFXPool vfx)
        {
            if (darts[idx] == null || caster == null) return;
            var d = darts[idx];
            d.active = true;
            d.hitApplied = false;
            d.isBeast = caster.IsBeastForm;
            d.dir = caster.Facing;
            d.x = caster.transform.position.x + caster.Facing * 0.72f;
            d.y = 1.18f;
            d.lifeTicks = 48;
            d.go.SetActive(true);
            d.go.transform.position = new Vector3(d.x, d.y, 0f);
            d.go.transform.rotation = Quaternion.Euler(0f, d.dir >= 0f ? 90f : -90f, 0f);
            float pan = Mathf.Clamp(caster.transform.position.x / 4.0f, -0.7f, 0.7f);
            SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.85f, pan);
            vfx?.SpawnInkCloud(new Vector3(d.x, d.y, 0f), SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei), 1.1f, 0.35f);
        }

        /// <summary>
        /// Steps 60Hz live combat projectiles (Liu Shadow Dart) & procedural Bezier chains & Monkey Pillar.
        /// </summary>
        public void StepCombatProps60Hz(
            SF4FighterController[] fighters,
            int tickCount,
            SF4VFXPool vfx,
            Action<int, Vector3> onRetainerHit,
            Action<int, Vector3, bool, float> onShadowDartHit,
            bool suppressPropHits = false)
        {
            if (fighters == null || fighters.Length < 2) return;
            chainWaveFrame++;
            float dt = 1f / 60f;

            for (int i = 0; i < 2; i++)
            {
                var owner = fighters[i];
                var opp = fighters[1 - i];
                bool shadowAura = owner.Energy >= 100 || owner.ShadowEmpowerTicks > 0 || SF4HeroCatalog.IsShadowMove(owner.CurrentMove);

                // 1. Live Rigged Oni-Kabuto Shogun Companion (ALWAYS active on field for Wu Yong! Never consume ambush while choreo active!)
                if (companions[i] != null && !suppressPropHits)
                {
                    if (companions[i].Step60Hz(owner, opp, tickCount, shadowAura, vfx, out Vector3 retHitPt))
                    {
                        onRetainerHit?.Invoke(i, retHitPt);
                    }
                }

                // 2. Live 26-Link Forged Dark-Iron & Antique Gold Legion Chain (Xu Xiao!)
                if (chainTimer[i] > 0f && chains[i] != null)
                {
                    chainTimer[i] -= dt;
                    float u = 1f - Mathf.Clamp01(chainTimer[i] / Mathf.Max(0.05f, chainDuration[i]));
                    Vector3 liveStart = owner.LeftHandTransform != null
                        ? owner.LeftHandTransform.position
                        : owner.transform.position + new Vector3(owner.Facing * 0.42f, 1.18f, 0f);
                    Vector3 liveTarget = chainSnagged[i]
                        ? (opp.ChestTransform != null ? opp.ChestTransform.position : opp.transform.position + Vector3.up * 1.08f)
                        : chainEnd[i];
                    float extend = chainSnagged[i]
                        ? Mathf.Clamp01(u / 0.22f)
                        : (u < 0.45f ? (u / 0.45f) : (1f - (u - 0.45f) / 0.55f));
                    Vector3 curTip = Vector3.Lerp(liveStart, liveTarget, Mathf.Clamp01(extend));
                    PoseProceduralChain(chains[i], liveStart, curTip, chainSnagged[i], u);
                    if (vfx != null && (chainWaveFrame % 4 == 0))
                    {
                        Color emberCol = new Color(1.75f, 0.72f, 0.16f, 1f);
                        Vector3 midPt = Vector3.Lerp(liveStart, curTip, 0.50f + 0.25f * Mathf.Sin(chainWaveFrame * 0.7f));
                        vfx.SpawnShadowSmokePlume(midPt, emberCol, smokeCount: 4, emberCount: 6, spreadRadius: 0.26f);
                    }
                    if (chainTimer[i] <= 0f) chains[i].root.SetActive(false);
                }

                // 3. Sun Deng 1.53m Calibrated Ascension Pillar (emerges/holds while perched, smoothly sinks without Z-pop when unperched!)
                if (pillars[i] != null)
                {
                    if (owner.IsMonkeyPerched)
                    {
                        pillars[i].SetActive(true);
                        float elapsed = Mathf.Clamp01((150 - owner.MonkeyPerchTicks) / 6f);
                        float y = Mathf.Lerp(-1.55f, 0f, elapsed * elapsed * (3f - 2f * elapsed));
                        pillarAnchorX[i] = owner.transform.position.x;
                        pillars[i].transform.position = new Vector3(pillarAnchorX[i], y, 0.02f);
                        // Arm a short post-unperch retraction timer (never re-emerge from underground!)
                        pillarDuration[i] = 0.36f;
                        pillarTimer[i] = 0.36f;
                    }
                    else if (pillarTimer[i] > 0f)
                    {
                        pillarTimer[i] -= dt;
                        float rem = Mathf.Clamp01(pillarTimer[i] / Mathf.Max(0.1f, pillarDuration[i]));
                        float y;
                        if (pillarDuration[i] <= 0.45f)
                        {
                            // Smooth retraction straight down from floor after unperch/hit!
                            y = Mathf.Lerp(-1.75f, 0f, rem);
                        }
                        else
                        {
                            float u = 1f - rem;
                            y = u < 0.18f
                                ? Mathf.Lerp(-1.55f, 0f, u / 0.18f)
                                : (u > 0.76f ? Mathf.Lerp(0f, -1.75f, (u - 0.76f) / 0.24f) : 0f);
                        }
                        pillars[i].transform.position = new Vector3(pillarAnchorX[i], y, 0.02f);
                        if (pillarTimer[i] <= 0f) pillars[i].SetActive(false);
                    }
                }

                // 4. Liu Quanwei 3D Shadow Dart / Beast Venom Stinger Projectile (crouch/roll/low-attack duckable!)
                if (darts[i] != null && darts[i].active)
                {
                    var d = darts[i];
                    d.lifeTicks--;
                    d.x += d.dir * 11.8f * dt;
                    d.go.transform.position = new Vector3(d.x, d.y, 0f);
                    if (d.go.transform.childCount > 0)
                    {
                        d.go.transform.GetChild(0).Rotate(0f, 0f, 720f * dt, Space.Self);
                    }
                    else
                    {
                        d.go.transform.Rotate(0f, 0f, 720f * dt, Space.Self);
                    }
                    if (vfx != null && (d.lifeTicks % 2 == 0))
                    {
                        Color dartCol = d.isBeast
                            ? new Color(1.75f, 0.40f, 2.70f, 1f)
                            : new Color(0.85f, 0.55f, 2.55f, 1f);
                        vfx.SpawnRisingMotes(new Vector3(d.x - d.dir * 0.24f, d.y, 0f), dartCol, count: 2, spreadRadius: 0.12f, sizeScale: 0.72f);
                    }

                    bool oppLowDuck = opp.IsCrouching
                        || opp.CurrentMove == MoveId.RollForward
                        || opp.CurrentMove == MoveId.RollBack
                        || opp.CurrentMove == MoveId.KickDown
                        || opp.CurrentMove == MoveId.WeaponDown;

                    if (!suppressPropHits && !d.hitApplied && opp.KnockdownTicks == 0 && opp.InvulnTicks == 0 && !oppLowDuck && !opp.IsMonkeyPerched)
                    {
                        float dx = Mathf.Abs(opp.transform.position.x - d.x);
                        float dy = Mathf.Abs((opp.transform.position.y + 1.12f) - d.y);
                        if (dx <= 0.56f && dy <= 0.65f)
                        {
                            d.hitApplied = true;
                            d.active = false;
                            d.go.SetActive(false);
                            onShadowDartHit?.Invoke(i, new Vector3(d.x, d.y, 0f), d.isBeast, d.dir);
                        }
                    }
                    if (d.lifeTicks <= 0 || Mathf.Abs(d.x) > 4.65f)
                    {
                        d.active = false;
                        d.go.SetActive(false);
                    }
                }

                // 5. Xu Xiao Plan C Spectral Warhorse Battlefield Charge (preloaded destrier gallops through with hoof embers!)
                if (warhorseChargeTimer[i] > 0f)
                {
                    warhorseChargeTimer[i] -= dt;
                    float dur = Mathf.Max(0.1f, warhorseChargeDuration[i]);
                    float u = 1f - Mathf.Clamp01(warhorseChargeTimer[i] / dur);
                    warhorseChargeX[i] += warhorseChargeDir[i] * 9.8f * dt;
                    float dissolve = u < 0.16f
                        ? Mathf.Lerp(0.65f, 0.08f, u / 0.16f)
                        : (u > 0.72f ? Mathf.Lerp(0.08f, 1.0f, (u - 0.72f) / 0.28f) : 0.08f);
                    if (warhorses[i] != null)
                    {
                        warhorses[i].PoseGallop(warhorseChargeX[i], warhorseChargeDir[i], u * 1.45f, dissolve);
                    }
                    if (vfx != null && (chainWaveFrame % 3 == 0))
                    {
                        vfx.SpawnFootworkDust(new Vector3(warhorseChargeX[i], 0.03f, 0.22f), -warhorseChargeDir[i], 0.92f);
                    }
                    if (!suppressPropHits && !warhorseChargeImpactFired[i] && opp != null
                        && Mathf.Abs(opp.transform.position.x - warhorseChargeX[i]) < 0.95f)
                    {
                        warhorseChargeImpactFired[i] = true;
                        Color ember = SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao);
                        vfx?.SpawnGroundImpactDust(new Vector3(warhorseChargeX[i], 0.05f, 0f), ember, 1.35f, spawnCrater: false);
                        vfx?.SpawnStoneDebris(new Vector3(warhorseChargeX[i], 0.05f, 0f), warhorseChargeDir[i], 6, 0.80f);
                    }
                    if (warhorseChargeTimer[i] <= 0f)
                    {
                        warhorseChargeTimer[i] = 0f;
                        warhorses[i]?.Hide();
                    }
                }
            }
        }

        public void PoseProceduralChain(ProceduralChainRig rig, Vector3 p0, Vector3 p3, bool showShackle, float u)
        {
            if (rig == null || rig.links == null) return;
            rig.root.SetActive(true);
            rig.root.transform.SetPositionAndRotation(Vector3.zero, Quaternion.identity);

            Vector3 mid = (p0 + p3) * 0.5f;
            float dist = Mathf.Max(0.25f, Vector3.Distance(p0, p3));
            // Natural heavy iron weight sag under tension (real medieval forged chain physics!)
            float sag = showShackle ? (-0.22f + Mathf.Sin(u * Mathf.PI) * 0.08f) : -0.18f;
            Vector3 p1 = Vector3.Lerp(p0, mid, 0.50f) + Vector3.up * sag;
            Vector3 p2 = Vector3.Lerp(mid, p3, 0.50f) + Vector3.up * sag;

            float whipAmp = showShackle ? 0.020f : 0.075f;
            float spacing = dist / ChainLinkCount;
            // Sleek tightly interlocked 26-link forged executioner war-chain (ZERO oversized glowing plastic blocks!)
            float linkScaleZ = Mathf.Clamp(spacing / 0.112f, 0.78f, 1.55f);

            for (int k = 0; k < rig.links.Length; k++)
            {
                float t = (k + 0.5f) / rig.links.Length;
                float tNext = Mathf.Min(1f, t + 0.022f);
                Vector3 pos = EvalCubicBezier(p0, p1, p2, p3, t);
                Vector3 next = EvalCubicBezier(p0, p1, p2, p3, tNext);
                float wave = Mathf.Sin(t * Mathf.PI * 2.0f - chainWaveFrame * 0.45f) * Mathf.Sin(t * Mathf.PI) * whipAmp;
                pos.y += wave;
                next.y += wave;

                Vector3 tan = (next - pos);
                if (tan.sqrMagnitude < 1e-6f) tan = Vector3.right;
                Vector3 tanDir = tan.normalized;
                Vector3 safeUp = Mathf.Abs(Vector3.Dot(tanDir, Vector3.up)) > 0.96f ? Vector3.forward : Vector3.up;
                Quaternion rot = Quaternion.LookRotation(tanDir, safeUp) * Quaternion.Euler(0f, 0f, (k % 2 == 0) ? 0f : 90f);
                rig.links[k].position = pos;
                rig.links[k].rotation = rot;
                rig.links[k].localScale = new Vector3(1.00f, 1.00f, linkScaleZ);
            }

            if (rig.tipHook != null)
            {
                // Wicked blackened-iron & gold 4-barbed gothic executioner harpoon biting into the spiked shackle!
                rig.tipHook.gameObject.SetActive(true);
                Vector3 dir = (p3 - p2).sqrMagnitude > 1e-5f ? (p3 - p2).normalized : Vector3.right;
                Vector3 safeUp = Mathf.Abs(Vector3.Dot(dir, Vector3.up)) > 0.96f ? Vector3.forward : Vector3.up;
                rig.tipHook.position = showShackle ? (p3 - dir * 0.34f) : p3;
                rig.tipHook.rotation = Quaternion.LookRotation(dir, safeUp);
            }
            if (rig.shackleRoot != null)
            {
                rig.shackleRoot.gameObject.SetActive(showShackle);
                rig.shackleRoot.position = p3;
                float shSc = Mathf.Lerp(1.14f, 0.98f, Mathf.Clamp01(u * 2.6f));
                rig.shackleRoot.localScale = Vector3.one * shSc;
                rig.shackleRoot.rotation = Quaternion.Euler(0f, u * 34f, 0f);
            }

            // Rebuild dark abyssal shadow-smoke veil + razor-fine molten forge-ember streaks along the blackened iron chain!
            RebuildChainSoulArcMesh(rig, p0, p1, p2, p3, whipAmp, u);
        }

        private void EnsureChainDynamicBuffers(ProceduralChainRig rig)
        {
            if (rig.wispVerts != null) return;
            const int segs = ChainRibbonSegs;
            int vertCount = (segs + 1) * 4;
            int triCount = segs * 12;

            rig.wispVerts = new Vector3[vertCount];
            rig.wispUvs = new Vector2[vertCount];
            rig.wispCols = new Color[vertCount];
            rig.wispTris = new int[triCount];
            rig.wispPtsBuf = new Vector3[segs + 1];

            rig.arcVerts = new Vector3[vertCount];
            rig.arcUvs = new Vector2[vertCount];
            rig.arcCols = new Color[vertCount];
            rig.arcTris = new int[triCount];
            rig.arcPtsBuf = new Vector3[segs + 1];

            int wTriIdx = 0;
            int aTriIdx = 0;
            for (int band = 0; band < 2; band++)
            {
                int sv = band * (segs + 1) * 2;
                Color wCol = band == 0 ? new Color(0.05f, 0.04f, 0.05f, 0.56f) : new Color(0.10f, 0.07f, 0.06f, 0.42f);
                Color aCol = band == 0 ? new Color(0.95f, 0.48f, 0.14f, 0.42f) : new Color(1.0f, 0.88f, 0.55f, 0.82f);
                for (int s = 0; s <= segs; s++)
                {
                    float t = (float)s / segs;
                    int vi = sv + s * 2;
                    rig.wispUvs[vi] = new Vector2(0f, t);
                    rig.wispUvs[vi + 1] = new Vector2(1f, t);
                    rig.wispCols[vi] = wCol;
                    rig.wispCols[vi + 1] = wCol;

                    rig.arcUvs[vi] = new Vector2(0f, t);
                    rig.arcUvs[vi + 1] = new Vector2(1f, t);
                    rig.arcCols[vi] = aCol;
                    rig.arcCols[vi + 1] = aCol;
                }
                for (int s = 0; s < segs; s++)
                {
                    int a = sv + s * 2;
                    rig.wispTris[wTriIdx++] = a; rig.wispTris[wTriIdx++] = a + 1; rig.wispTris[wTriIdx++] = a + 2;
                    rig.wispTris[wTriIdx++] = a + 1; rig.wispTris[wTriIdx++] = a + 3; rig.wispTris[wTriIdx++] = a + 2;

                    rig.arcTris[aTriIdx++] = a; rig.arcTris[aTriIdx++] = a + 1; rig.arcTris[aTriIdx++] = a + 2;
                    rig.arcTris[aTriIdx++] = a + 1; rig.arcTris[aTriIdx++] = a + 3; rig.arcTris[aTriIdx++] = a + 2;
                }
            }
        }

        private void RebuildChainSoulArcMesh(
            ProceduralChainRig rig, Vector3 p0, Vector3 p1, Vector3 p2, Vector3 p3, float whipAmp, float u)
        {
            const int segs = ChainRibbonSegs;
            EnsureChainDynamicBuffers(rig);
            Vector3 camBack = new Vector3(0f, 0f, -1f);

            // 1. Dark Abyssal Charcoal Shadow-Smoke Ribbon (zero-GC fixed topology + static arena bounds!)
            if (rig.shadowWispMesh != null && rig.shadowWispGo != null)
            {
                Vector3[] pts = rig.wispPtsBuf;
                for (int band = 0; band < 2; band++)
                {
                    float sign = band == 0 ? 1f : -1f;
                    for (int s = 0; s <= segs; s++)
                    {
                        float t = (float)s / segs;
                        float tNext = Mathf.Min(1f, t + 0.02f);
                        Vector3 cPos = EvalCubicBezier(p0, p1, p2, p3, t);
                        Vector3 cNext = EvalCubicBezier(p0, p1, p2, p3, tNext);
                        float wave = Mathf.Sin(t * Mathf.PI * 2.0f - chainWaveFrame * 0.45f) * Mathf.Sin(t * Mathf.PI) * whipAmp;
                        cPos.y += wave;
                        cNext.y += wave;
                        Vector3 tan = (cNext - cPos);
                        if (tan.sqrMagnitude < 1e-6f) tan = Vector3.right;
                        tan.Normalize();
                        Vector3 upN = Vector3.Cross(tan, camBack).normalized;
                        if (upN.sqrMagnitude < 1e-4f) upN = Vector3.up;
                        float env = Mathf.Sin(t * Mathf.PI);
                        float drift = Mathf.Sin(t * Mathf.PI * 3.5f + band * 2.4f + chainWaveFrame * 0.25f) * 0.075f * env * sign;
                        pts[s] = cPos + upN * (drift + sign * 0.025f * env) + new Vector3(0f, 0.015f * env, 0.045f);
                    }
                    float hw = band == 0 ? 0.135f : 0.095f;
                    int sv = band * (segs + 1) * 2;
                    for (int s = 0; s <= segs; s++)
                    {
                        float t = (float)s / segs;
                        Vector3 segDir = s == 0 ? (pts[1] - pts[0]) : (s == segs ? (pts[s] - pts[s - 1]) : (pts[s + 1] - pts[s - 1]));
                        segDir.z = 0f;
                        if (segDir.sqrMagnitude < 1e-6f) segDir = Vector3.right;
                        segDir.Normalize();
                        Vector3 perp = new Vector3(-segDir.y, segDir.x, 0f);
                        float envW = hw * (0.35f + 0.65f * Mathf.Sin(t * Mathf.PI));
                        int vi = sv + s * 2;
                        rig.wispVerts[vi] = pts[s] - perp * envW;
                        rig.wispVerts[vi + 1] = pts[s] + perp * envW;
                    }
                }
                rig.shadowWispMesh.vertices = rig.wispVerts;
                if (!rig.dynamicTopologiesInitialized)
                {
                    rig.shadowWispMesh.uv = rig.wispUvs;
                    rig.shadowWispMesh.colors = rig.wispCols;
                    rig.shadowWispMesh.triangles = rig.wispTris;
                    rig.shadowWispMesh.bounds = new Bounds(new Vector3(0f, 1.5f, 0f), new Vector3(14f, 6f, 4f));
                }
                rig.shadowWispGo.SetActive(true);
            }

            // 2. Subtle Razor-Fine Molten Forge-Ember & Bronze Heat Streak (zero-GC fixed topology + static arena bounds!)
            if (rig.soulArcMesh == null || rig.soulArcGo == null) return;
            Vector3[] ePts = rig.arcPtsBuf;
            for (int s = 0; s <= segs; s++)
            {
                float t = (float)s / segs;
                float tNext = Mathf.Min(1f, t + 0.02f);
                Vector3 cPos = EvalCubicBezier(p0, p1, p2, p3, t);
                Vector3 cNext = EvalCubicBezier(p0, p1, p2, p3, tNext);
                float wave = Mathf.Sin(t * Mathf.PI * 2.0f - chainWaveFrame * 0.45f) * Mathf.Sin(t * Mathf.PI) * whipAmp;
                cPos.y += wave;
                cNext.y += wave;

                Vector3 tan = (cNext - cPos);
                if (tan.sqrMagnitude < 1e-6f) tan = Vector3.right;
                tan.Normalize();
                Vector3 upN = Vector3.Cross(tan, camBack).normalized;
                if (upN.sqrMagnitude < 1e-4f) upN = Vector3.up;

                float env = Mathf.Sin(t * Mathf.PI);
                float spiral = Mathf.Sin(t * Mathf.PI * 5.0f + chainWaveFrame * 0.35f + u * 4.0f) * 0.048f * env;
                float flutter = Mathf.Sin(s * 17.3f + chainWaveFrame * 1.4f) * 0.014f * env;
                ePts[s] = cPos + upN * (spiral + flutter) + camBack * (0.045f * env);
            }

            for (int layer = 0; layer < 2; layer++)
            {
                float hw = layer == 0 ? 0.017f : 0.0055f;
                float zBias = layer == 0 ? 0.006f : -0.010f;
                int sv = layer * (segs + 1) * 2;
                for (int s = 0; s <= segs; s++)
                {
                    Vector3 segDir = s == 0 ? (ePts[1] - ePts[0]) : (s == segs ? (ePts[s] - ePts[s - 1]) : (ePts[s + 1] - ePts[s - 1]));
                    segDir.z = 0f;
                    if (segDir.sqrMagnitude < 1e-6f) segDir = Vector3.right;
                    segDir.Normalize();
                    Vector3 perp = new Vector3(-segDir.y, segDir.x, 0f);
                    Vector3 pt = ePts[s] + new Vector3(0f, 0f, zBias);
                    int vi = sv + s * 2;
                    rig.arcVerts[vi] = pt - perp * hw;
                    rig.arcVerts[vi + 1] = pt + perp * hw;
                }
            }

            rig.soulArcMesh.vertices = rig.arcVerts;
            if (!rig.dynamicTopologiesInitialized)
            {
                rig.soulArcMesh.uv = rig.arcUvs;
                rig.soulArcMesh.colors = rig.arcCols;
                rig.soulArcMesh.triangles = rig.arcTris;
                rig.soulArcMesh.bounds = new Bounds(new Vector3(0f, 1.5f, 0f), new Vector3(14f, 6f, 4f));
                rig.dynamicTopologiesInitialized = true;
            }
            rig.soulArcGo.SetActive(true);
        }

        private static Vector3 EvalCubicBezier(Vector3 p0, Vector3 p1, Vector3 p2, Vector3 p3, float t)
        {
            float it = 1f - t;
            return it * it * it * p0 + 3f * it * it * t * p1 + 3f * it * t * t * p2 + t * t * t * p3;
        }

        private ProceduralChainRig BuildProceduralChain(int idx)
        {
            var rig = new ProceduralChainRig();
            rig.root = new GameObject($"SF4_LegionChain26_{idx}");
            rig.root.transform.SetParent(transform, false);

            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");

            // 1. Authentic Heavy Cold-Forged Blackened Executioner Iron (ZERO neon blue! Heavy hammered steel!)
            rig.darkIronMat = new Material(pbr) { name = "SF4_ChainForgedObsidianIron" };
            rig.darkIronMat.SetColor("_BaseColor", new Color(0.045f, 0.045f, 0.055f, 1f));
            rig.darkIronMat.SetFloat("_Metallic", 0.72f);
            rig.darkIronMat.SetFloat("_Roughness", 0.50f);
            rig.darkIronMat.SetVector("_EmissionColor", Vector4.zero);
            rig.darkIronMat.SetVector("_RimColor", new Vector4(0.62f, 0.50f, 0.34f, 1f));
            rig.darkIronMat.SetFloat("_RimIntensity", 0.14f);
            rig.darkIronMat.SetFloat("_RimPower", 3.6f);
            rig.darkIronMat.SetFloat("_ShadowWorldBlend", 0.0f);

            // 2. Burnished Antique Legion Bronze-Gold collars & barbs (matches Xu Xiao's ornate gothic gold trim 1-to-1!)
            rig.goldAccentMat = new Material(pbr) { name = "SF4_ChainLegionGold" };
            rig.goldAccentMat.SetColor("_BaseColor", new Color(0.76f, 0.56f, 0.20f, 1f));
            rig.goldAccentMat.SetFloat("_Metallic", 0.88f);
            rig.goldAccentMat.SetFloat("_Roughness", 0.28f);
            rig.goldAccentMat.SetVector("_EmissionColor", Vector4.zero);
            rig.goldAccentMat.SetVector("_RimColor", new Vector4(0.95f, 0.78f, 0.42f, 1f));
            rig.goldAccentMat.SetFloat("_RimIntensity", 0.28f);
            rig.goldAccentMat.SetFloat("_ShadowWorldBlend", 0.0f);

            // 3. Smoldering Molten Forge-Ember Rune Seal (warm dark-fantasy ember heat instead of clashing cyan!)
            rig.spectralRimMat = new Material(pbr) { name = "SF4_ChainForgeEmberCore" };
            rig.spectralRimMat.SetColor("_BaseColor", new Color(0.92f, 0.44f, 0.12f, 1f));
            rig.spectralRimMat.SetVector("_EmissionColor", new Vector4(1.75f, 0.62f, 0.10f, 1f));

            // 4. Alpha-Blended Dark Abyssal Shadow-Smoke Ribbon + Fine Additive Molten Forge-Ember Streak!
            rig.soulArcTex = BuildChainSoulArcTexture(64);
            Shader vfxSh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX")
                ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Unlit");

            rig.shadowWispMat = new Material(vfxSh) { name = "SF4_ChainShadowSmokeMat" };
            rig.shadowWispMat.renderQueue = 3005;
            if (rig.shadowWispMat.HasProperty("_MainTex")) rig.shadowWispMat.SetTexture("_MainTex", rig.soulArcTex);
            if (rig.shadowWispMat.HasProperty("_Grid")) rig.shadowWispMat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            if (rig.shadowWispMat.HasProperty("_Progress")) rig.shadowWispMat.SetFloat("_Progress", 0f);
            if (rig.shadowWispMat.HasProperty("_Tint")) rig.shadowWispMat.SetVector("_Tint", new Vector4(0.18f, 0.14f, 0.16f, 0.85f));
            if (rig.shadowWispMat.HasProperty("_SoftFade")) rig.shadowWispMat.SetFloat("_SoftFade", 0.16f);
            if (rig.shadowWispMat.HasProperty("_SrcBlend")) rig.shadowWispMat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (rig.shadowWispMat.HasProperty("_DstBlend")) rig.shadowWispMat.SetFloat("_DstBlend", (float)BlendMode.OneMinusSrcAlpha);

            rig.soulArcMat = new Material(vfxSh) { name = "SF4_ChainForgeEmberMat" };
            rig.soulArcMat.renderQueue = 3022;
            if (rig.soulArcMat.HasProperty("_MainTex")) rig.soulArcMat.SetTexture("_MainTex", rig.soulArcTex);
            if (rig.soulArcMat.HasProperty("_Grid")) rig.soulArcMat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            if (rig.soulArcMat.HasProperty("_Progress")) rig.soulArcMat.SetFloat("_Progress", 0f);
            if (rig.soulArcMat.HasProperty("_Tint")) rig.soulArcMat.SetVector("_Tint", new Vector4(2.20f, 0.94f, 0.24f, 1f));
            if (rig.soulArcMat.HasProperty("_SoftFade")) rig.soulArcMat.SetFloat("_SoftFade", 0.14f);
            if (rig.soulArcMat.HasProperty("_SrcBlend")) rig.soulArcMat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (rig.soulArcMat.HasProperty("_DstBlend")) rig.soulArcMat.SetFloat("_DstBlend", (float)BlendMode.One);

            rig.linkMesh = BuildForgedChainLinkMesh(halfLen: 0.048f, halfWidth: 0.036f, tubeR: 0.0165f);
            rig.shackleMesh = SF4LegionWarhorse.BuildTorusMesh(0.31f, 0.028f, 18, 6);
            rig.spikeMesh = SF4LegionWarhorse.BuildConeMesh(0.026f, 0.002f, 0.125f, 6);
            rig.hookMesh = BuildBarbedHarpoonMesh();

            rig.links = new Transform[ChainLinkCount];
            for (int k = 0; k < ChainLinkCount; k++)
            {
                var lgo = new GameObject($"Link_{k}");
                lgo.transform.SetParent(rig.root.transform, false);
                lgo.AddComponent<MeshFilter>().sharedMesh = rig.linkMesh;
                var mr = lgo.AddComponent<MeshRenderer>();
                // Heavy blackened forged-iron links with burnished antique Legion gold stud rings every 4th link!
                mr.sharedMaterial = (k % 4 == 2) ? rig.goldAccentMat : rig.darkIronMat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                rig.links[k] = lgo.transform;
            }

            // Sculpted 3D Barbed Gothic Executioner Harpoon Spearhead
            var hookGo = new GameObject("ChainBarbedHarpoon");
            hookGo.transform.SetParent(rig.root.transform, false);
            hookGo.AddComponent<MeshFilter>().sharedMesh = rig.hookMesh;
            var hmr = hookGo.AddComponent<MeshRenderer>();
            hmr.sharedMaterial = rig.darkIronMat;
            hmr.shadowCastingMode = ShadowCastingMode.Off;
            // Subtle smoldering forge-ember socket at harpoon collar
            var coreGo = GameObject.CreatePrimitive(PrimitiveType.Sphere);
            coreGo.name = "HarpoonEmberCore";
            DestroySafe(coreGo.GetComponent<Collider>());
            coreGo.transform.SetParent(hookGo.transform, false);
            coreGo.transform.localPosition = new Vector3(0f, 0f, 0.09f);
            coreGo.transform.localScale = new Vector3(0.056f, 0.056f, 0.105f);
            var cmr = coreGo.GetComponent<MeshRenderer>();
            if (cmr != null) { cmr.sharedMaterial = rig.spectralRimMat; cmr.shadowCastingMode = ShadowCastingMode.Off; }
            rig.tipHook = hookGo.transform;

            // Heavy Blackened-Iron & Gold Spiked Torso Shackle Cage (3 crossed collars + 12 spikes + subtle ember inner lock!)
            var shackleGo = new GameObject("ChainTorsoShackles");
            shackleGo.transform.SetParent(rig.root.transform, false);
            Vector3[] rots = { new Vector3(0f, 0f, 0f), new Vector3(52f, 0f, 26f), new Vector3(-52f, 0f, -26f) };
            for (int s = 0; s < 3; s++)
            {
                var rgo = new GameObject($"ShackleBand_{s}");
                rgo.transform.SetParent(shackleGo.transform, false);
                rgo.transform.localRotation = Quaternion.Euler(rots[s]);
                rgo.AddComponent<MeshFilter>().sharedMesh = rig.shackleMesh;
                var smr = rgo.AddComponent<MeshRenderer>();
                smr.sharedMaterial = s == 1 ? rig.goldAccentMat : rig.darkIronMat;
                smr.shadowCastingMode = ShadowCastingMode.Off;

                for (int sp = 0; sp < 4; sp++)
                {
                    float ang = (sp * 90f + s * 30f) * Mathf.Deg2Rad;
                    Vector3 radial = new Vector3(Mathf.Cos(ang), 0f, Mathf.Sin(ang));
                    var spGo = new GameObject($"Spike_{s}_{sp}");
                    spGo.transform.SetParent(rgo.transform, false);
                    spGo.transform.localPosition = radial * 0.345f;
                    spGo.transform.localRotation = Quaternion.FromToRotation(Vector3.up, radial);
                    spGo.AddComponent<MeshFilter>().sharedMesh = rig.spikeMesh;
                    var spMr = spGo.AddComponent<MeshRenderer>();
                    spMr.sharedMaterial = (sp % 2 == 0) ? rig.goldAccentMat : rig.darkIronMat;
                    spMr.shadowCastingMode = ShadowCastingMode.Off;
                }
            }
            var runeRing = new GameObject("InnerEmberSealRing");
            runeRing.transform.SetParent(shackleGo.transform, false);
            runeRing.transform.localScale = new Vector3(0.82f, 0.44f, 0.82f);
            runeRing.AddComponent<MeshFilter>().sharedMesh = rig.shackleMesh;
            var rmr = runeRing.AddComponent<MeshRenderer>();
            rmr.sharedMaterial = rig.spectralRimMat;
            rmr.shadowCastingMode = ShadowCastingMode.Off;
            rig.shackleRoot = shackleGo.transform;

            // Dark Abyssal Shadow-Smoke Veil Ribbon
            rig.shadowWispGo = new GameObject($"ChainShadowSmoke_{idx}");
            rig.shadowWispGo.transform.SetParent(rig.root.transform, false);
            rig.shadowWispMesh = new Mesh { name = $"SF4_ChainShadowSmokeMesh_{idx}" };
            rig.shadowWispMesh.MarkDynamic();
            rig.shadowWispGo.AddComponent<MeshFilter>().sharedMesh = rig.shadowWispMesh;
            var wmr = rig.shadowWispGo.AddComponent<MeshRenderer>();
            wmr.sharedMaterial = rig.shadowWispMat;
            wmr.shadowCastingMode = ShadowCastingMode.Off;
            wmr.receiveShadows = false;

            // Razor-Fine Molten Forge-Ember Streak
            rig.soulArcGo = new GameObject($"ChainEmberStreak_{idx}");
            rig.soulArcGo.transform.SetParent(rig.root.transform, false);
            rig.soulArcMesh = new Mesh { name = $"SF4_ChainEmberStreakMesh_{idx}" };
            rig.soulArcMesh.MarkDynamic();
            rig.soulArcGo.AddComponent<MeshFilter>().sharedMesh = rig.soulArcMesh;
            var amr = rig.soulArcGo.AddComponent<MeshRenderer>();
            amr.sharedMaterial = rig.soulArcMat;
            amr.shadowCastingMode = ShadowCastingMode.Off;
            amr.receiveShadows = false;

            // Pre-allocate dynamic chain buffers at load time (zero first-cast GC!)
            EnsureChainDynamicBuffers(rig);
            rig.root.SetActive(false);
            return rig;
        }

        /// <summary>Builds a heavy faceted elongated stadium-shaped forged war-chain link with central iron stud bar!</summary>
        private static Mesh BuildForgedChainLinkMesh(float halfLen, float halfWidth, float tubeR)
        {
            const int pathSegs = 20;
            const int tubeSegs = 6; // Hexagonal forged-iron cross-section catches razor metallic highlights!
            var verts = new List<Vector3>((pathSegs + 1) * (tubeSegs + 1) + 28);
            var norms = new List<Vector3>((pathSegs + 1) * (tubeSegs + 1) + 28);
            var uvs = new List<Vector2>((pathSegs + 1) * (tubeSegs + 1) + 28);
            var tris = new List<int>(pathSegs * tubeSegs * 6 + 72);

            // C1-smooth 20-point stadium perimeter along Z (2 straight sides + 2 8-segment semicircular ends, zero discontinuity!)
            var spine = new Vector3[pathSegs];
            spine[0] = new Vector3( halfWidth, 0f, -halfLen);
            spine[1] = new Vector3( halfWidth, 0f,  0f);
            for (int k = 0; k < 8; k++)
            {
                float a = k * (Mathf.PI / 8f);
                spine[2 + k] = new Vector3(halfWidth * Mathf.Cos(a), 0f, halfLen + halfWidth * Mathf.Sin(a));
            }
            spine[10] = new Vector3(-halfWidth, 0f,  halfLen);
            spine[11] = new Vector3(-halfWidth, 0f,  0f);
            for (int k = 0; k < 8; k++)
            {
                float a = Mathf.PI + k * (Mathf.PI / 8f);
                spine[12 + k] = new Vector3(halfWidth * Mathf.Cos(a), 0f, -halfLen + halfWidth * Mathf.Sin(a));
            }

            for (int i = 0; i <= pathSegs; i++)
            {
                int idx = i % pathSegs;
                int prev = (idx - 1 + pathSegs) % pathSegs;
                int next = (idx + 1) % pathSegs;
                Vector3 c = spine[idx];
                Vector3 tan = (spine[next] - spine[prev]).normalized;
                Vector3 up = Vector3.up;
                Vector3 outN = Vector3.Cross(up, tan).normalized;

                for (int j = 0; j <= tubeSegs; j++)
                {
                    float v = (float)j / tubeSegs;
                    float a = v * Mathf.PI * 2f;
                    Vector3 n = (outN * Mathf.Cos(a) + up * Mathf.Sin(a)).normalized;
                    verts.Add(c + n * tubeR);
                    norms.Add(n);
                    uvs.Add(new Vector2((float)i / pathSegs, v));
                }
            }
            int stride = tubeSegs + 1;
            for (int i = 0; i < pathSegs; i++)
            {
                for (int j = 0; j < tubeSegs; j++)
                {
                    int a = i * stride + j;
                    int b = (i + 1) * stride + j;
                    tris.Add(a); tris.Add(a + 1); tris.Add(b);
                    tris.Add(a + 1); tris.Add(b + 1); tris.Add(b);
                }
            }

            // Central heavy forged iron stud crossbar (authentic warship/medieval anchor stud-link with outward CW winding!)
            int studBase = verts.Count;
            float studR = tubeR * 0.72f;
            for (int end = 0; end < 2; end++)
            {
                float sx = end == 0 ? -halfWidth * 0.92f : halfWidth * 0.92f;
                for (int j = 0; j < 6; j++)
                {
                    float a = j * Mathf.PI * 2f / 6f;
                    Vector3 n = new Vector3(0f, Mathf.Sin(a), Mathf.Cos(a));
                    verts.Add(new Vector3(sx, n.y * studR, n.z * studR));
                    norms.Add(n);
                    uvs.Add(new Vector2(end, j / 6f));
                }
            }
            for (int j = 0; j < 6; j++)
            {
                int jn = (j + 1) % 6;
                int a = studBase + j, b = studBase + jn, c = studBase + 6 + j, d = studBase + 6 + jn;
                // Outward CW winding: Cross(c - a [+X], b - a [+Y]) = +Z (matches vertex normal!)
                tris.Add(a); tris.Add(c); tris.Add(b);
                tris.Add(b); tris.Add(c); tris.Add(d);
            }

            var m = new Mesh { name = "SF4_ForgedWarChainLink" };
            m.SetVertices(verts);
            m.SetNormals(norms);
            m.SetUVs(0, uvs);
            m.SetTriangles(tris, 0);
            m.RecalculateBounds();
            return m;
        }

        /// <summary>Builds a wicked faceted 4-barbed Gothic Legion Harpoon Spearhead aligned along +Z (all 4 faces per barb + UVs)!</summary>
        private static Mesh BuildBarbedHarpoonMesh()
        {
            var verts = new List<Vector3>();
            var uvs = new List<Vector2>();
            var tris = new List<int>();
            void AddTri(Vector3 a, Vector3 b, Vector3 c)
            {
                int s = verts.Count;
                verts.Add(a); verts.Add(b); verts.Add(c);
                uvs.Add(new Vector2(a.x * 2f + 0.5f, a.z * 1.5f + 0.3f));
                uvs.Add(new Vector2(b.x * 2f + 0.5f, b.z * 1.5f + 0.3f));
                uvs.Add(new Vector2(c.x * 2f + 0.5f, c.z * 1.5f + 0.3f));
                tris.Add(s); tris.Add(s + 1); tris.Add(s + 2);
            }
            // Main faceted diamond spearhead blade (+Z tip at 0.42, socket at -0.10, outward CW winding!)
            Vector3 tip = new Vector3(0f, 0f, 0.42f);
            Vector3 basePt = new Vector3(0f, 0f, -0.10f);
            Vector3[] mid =
            {
                new Vector3( 0.088f, 0f, 0.10f),
                new Vector3( 0f,  0.054f, 0.10f),
                new Vector3(-0.088f, 0f, 0.10f),
                new Vector3( 0f, -0.054f, 0.10f)
            };
            for (int i = 0; i < 4; i++)
            {
                int ni = (i + 1) % 4;
                AddTri(mid[i], mid[ni], tip);
                AddTri(mid[ni], mid[i], basePt);
            }
            // 4 swept-back wicked gothic barbs flaring outward & backward (watertight 4-sided pyramids!)
            Vector3[] barbTips =
            {
                new Vector3( 0.185f,  0.032f, -0.12f),
                new Vector3(-0.185f,  0.032f, -0.12f),
                new Vector3( 0.042f,  0.148f, -0.095f),
                new Vector3(-0.042f, -0.148f, -0.095f)
            };
            for (int i = 0; i < 4; i++)
            {
                Vector3 bt = barbTips[i];
                Vector3 rootA = new Vector3(bt.x * 0.28f, bt.y * 0.28f, 0.18f);
                Vector3 rootB = new Vector3(bt.x * 0.22f, bt.y * 0.22f, 0.03f);
                Vector3 perp = Vector3.Cross((bt - rootA).normalized, Vector3.forward).normalized * 0.020f;
                AddTri(rootA + perp, rootB + perp, bt);
                AddTri(rootB - perp, rootA - perp, bt);
                AddTri(rootA - perp, rootA + perp, bt);
                AddTri(rootB + perp, rootB - perp, bt);
            }
            var m = new Mesh { name = "SF4_BarbedGothicHarpoon" };
            m.SetVertices(verts);
            m.SetUVs(0, uvs);
            m.SetTriangles(tris, 0);
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static float SmoothRange(float edge0, float edge1, float x)
        {
            float t = Mathf.Clamp01((x - edge0) / (edge1 - edge0));
            return t * t * (3f - 2f * t);
        }

        private static Texture2D BuildChainSoulArcTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float v = (y + 0.5f) / size;
                float endFade = SmoothRange(0.0f, 0.07f, v) * SmoothRange(1.0f, 0.93f, v);
                for (int x = 0; x < size; x++)
                {
                    float u = (x + 0.5f) / size * 2f - 1f;
                    float core = Mathf.Exp(-u * u * 11.0f);
                    float halo = Mathf.Exp(-u * u * 2.4f) * 0.58f;
                    float a = Mathf.Clamp01((core + halo) * endFade);
                    cols[y * size + x] = new Color(1f, 1f, 1f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private ShadowDartState BuildShadowDart(int idx)
        {
            var go = new GameObject($"SF4_EmperorShadowDart_{idx}");
            go.transform.SetParent(transform, false);

            var spinGo = new GameObject("KunaiBlade");
            spinGo.transform.SetParent(go.transform, false);
            Mesh kunaiMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_ShadowKunai3D");
            if (kunaiMesh != null)
            {
                spinGo.AddComponent<MeshFilter>().sharedMesh = kunaiMesh;
                spinGo.transform.localScale = Vector3.one * 0.78f;
            }
            else
            {
                var prim = GameObject.CreatePrimitive(PrimitiveType.Cube);
                spinGo.AddComponent<MeshFilter>().sharedMesh = prim.GetComponent<MeshFilter>().sharedMesh;
                DestroySafe(prim);
                spinGo.transform.localScale = new Vector3(0.08f, 0.08f, 0.56f);
            }
            var mr = spinGo.AddComponent<MeshRenderer>();
            Material mat = null;
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            if (pbr != null)
            {
                mat = new Material(pbr) { name = "SF4_ShadowDartMat" };
                mat.SetColor("_BaseColor", new Color(0.24f, 0.18f, 0.44f, 1f));
                mat.SetFloat("_Metallic", 0.90f);
                mat.SetFloat("_Roughness", 0.24f);
                mat.SetVector("_EmissionColor", new Vector4(1.65f, 0.72f, 2.95f, 1f));
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
            }

            // 0.68m HDR additive violet wake streak trailing behind the kunai (matches Pre-Unity's blazing flying dart!)
            var wakeGo = GameObject.CreatePrimitive(PrimitiveType.Quad);
            wakeGo.name = "DartWakeStreak";
            DestroySafe(wakeGo.GetComponent<Collider>());
            wakeGo.transform.SetParent(go.transform, false);
            wakeGo.transform.localPosition = new Vector3(0f, 0f, -0.34f);
            wakeGo.transform.localRotation = Quaternion.Euler(0f, 90f, 0f);
            wakeGo.transform.localScale = new Vector3(0.76f, 0.22f, 1f);
            var wmr = wakeGo.GetComponent<MeshRenderer>();
            Shader vfxSh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX")
                ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Unlit");
            if (wmr != null && vfxSh != null)
            {
                var wakeMat = new Material(vfxSh) { name = "SF4_ShadowDartWakeMat" };
                wakeMat.renderQueue = 3025;
                Texture2D streak = Resources.Load<Texture2D>("VFX/Textures/vfx_slash_blade")
                    ?? Resources.Load<Texture2D>("VFX/Textures/vfx_spark_streak");
                if (streak != null && wakeMat.HasProperty("_MainTex")) wakeMat.SetTexture("_MainTex", streak);
                if (wakeMat.HasProperty("_Grid")) wakeMat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
                if (wakeMat.HasProperty("_Tint")) wakeMat.SetVector("_Tint", new Vector4(1.55f, 0.62f, 2.85f, 0.95f));
                if (wakeMat.HasProperty("_SrcBlend")) wakeMat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
                if (wakeMat.HasProperty("_DstBlend")) wakeMat.SetFloat("_DstBlend", (float)BlendMode.One);
                wmr.sharedMaterial = wakeMat;
                wmr.shadowCastingMode = ShadowCastingMode.Off;
                wmr.receiveShadows = false;
                fallbackPillarMats.Add(wakeMat);
            }

            go.SetActive(false);
            return new ShadowDartState { go = go, active = false, mat = mat };
        }

        private readonly List<Material> fallbackPillarMats = new();

        public void SetParticlesPaused(bool paused)
        {
            for (int i = 0; i < 2; i++)
            {
                companions[i]?.SetParticlesPaused(paused);
                warhorses[i]?.SetParticlesPaused(paused);
            }
        }

        private void OnDestroy()
        {
            ClearProps();
        }

        public void ClearProps()
        {
            preloadGeneration++;
            for (int i = 0; i < 2; i++)
            {
                warhorses[i]?.Dispose(); warhorses[i] = null;
                companions[i]?.Dispose(); companions[i] = null;
                DestroySafe(pillars[i]); pillars[i] = null;
                if (chains[i] != null)
                {
                    DestroySafe(chains[i].root);
                    DestroySafe(chains[i].darkIronMat);
                    DestroySafe(chains[i].goldAccentMat);
                    DestroySafe(chains[i].spectralRimMat);
                    DestroySafe(chains[i].shadowWispMat);
                    DestroySafe(chains[i].shadowWispMesh);
                    DestroySafe(chains[i].soulArcMat);
                    DestroySafe(chains[i].soulArcTex);
                    DestroySafe(chains[i].soulArcMesh);
                    DestroySafe(chains[i].linkMesh);
                    DestroySafe(chains[i].shackleMesh);
                    DestroySafe(chains[i].spikeMesh);
                    DestroySafe(chains[i].hookMesh);
                    chains[i] = null;
                }
                if (darts[i] != null)
                {
                    DestroySafe(darts[i].go);
                    DestroySafe(darts[i].mat);
                    darts[i] = null;
                }
                chainTimer[i] = 0f;
                pillarTimer[i] = 0f;
            }
            for (int i = 0; i < fallbackPillarMats.Count; i++) DestroySafe(fallbackPillarMats[i]);
            fallbackPillarMats.Clear();
            for (int i = 0; i < ownedPropGltfs.Count; i++) ownedPropGltfs[i]?.Dispose();
            ownedPropGltfs.Clear();
        }

        private void ResetIntroFlags(int i)
        {
            introAudioFired[i] = false;
            introBurstFired[i] = false;
            introSlowMoFired[i] = false;
            introCrimsonSlashFired[i] = false;
        }

        private async Task<GameObject> LoadPropGlbAsync(string assetRoot, string fileName, string goName, int gen, Func<bool> isCancelled)
        {
            bool Cancelled() => this == null || gen != preloadGeneration || (isCancelled != null && isCancelled());
            string path = FindFile(assetRoot, fileName);
            if (string.IsNullOrEmpty(path) || Cancelled()) return null;
            var holder = new GameObject(goName);
            holder.transform.SetParent(transform, false);
            var matGen = new SF4GltfMaterialGenerator(isHero: true);
            var gltf = new GltfImport(materialGenerator: matGen);
            var settings = new ImportSettings { AnimationMethod = AnimationMethod.None, GenerateMipMaps = true, AnisotropicFilterLevel = 4 };
            byte[] bytes = await Task.Run(() => File.ReadAllBytes(path));
            if (Cancelled() || holder == null)
            {
                gltf.Dispose();
                DestroySafe(holder);
                return null;
            }
            if (await gltf.LoadGltfBinary(bytes, new Uri(Path.GetFullPath(path)), settings))
            {
                if (Cancelled() || holder == null)
                {
                    gltf.Dispose();
                    DestroySafe(holder);
                    return null;
                }
                if (await gltf.InstantiateMainSceneAsync(holder.transform))
                {
                    if (Cancelled() || holder == null)
                    {
                        gltf.Dispose();
                        DestroySafe(holder);
                        return null;
                    }
                    ownedPropGltfs.Add(gltf);
                    foreach (var r in holder.GetComponentsInChildren<Renderer>(true))
                    {
                        if (r != null) r.shadowCastingMode = ShadowCastingMode.Off;
                    }
                    return holder;
                }
            }
            gltf.Dispose();
            DestroySafe(holder);
            return null;
        }

        private static string FindFile(string rootDir, string fileName)
        {
            if (!string.IsNullOrWhiteSpace(rootDir))
            {
                string direct = Path.Combine(rootDir, fileName);
                if (File.Exists(direct)) return direct;
                string sub = Path.Combine(rootDir, "DuelCharacters", fileName);
                if (File.Exists(sub)) return sub;
            }
            string streaming = Path.Combine(Application.streamingAssetsPath, "DuelCharacters", fileName);
            if (File.Exists(streaming)) return streaming;
            return null;
        }

        private static void CalibrateMonkeyPillar(Transform root)
        {
            if (root == null) return;
            // CRITICAL: Always reset to unit scale & active state before reading world bounds so prewarm's micro-scale
            // or prior calibration NEVER inflates the pillar to 4.0x (9m) or collapses it to 0.2x on rematch!
            bool wasActive = root.gameObject.activeSelf;
            root.localScale = Vector3.one;
            if (!wasActive) root.gameObject.SetActive(true);
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            if (renderers.Length == 0)
            {
                if (!wasActive) root.gameObject.SetActive(false);
                return;
            }
            Bounds b = renderers[0].bounds;
            for (int i = 1; i < renderers.Length; i++) b.Encapsulate(renderers[i].bounds);
            float h = Mathf.Max(0.2f, b.size.y);
            float sy = Mathf.Clamp(1.53f / h, 0.2f, 4f);
            root.localScale = new Vector3(1.0f, sy, 1.0f);
            if (!wasActive) root.gameObject.SetActive(false);
        }

        private GameObject BuildFallbackPillar(int idx)
        {
            // Wrap cylinder under root so CalibrateMonkeyPillar preserves 0.24m radius XZ scale cleanly!
            var holder = new GameObject($"SF4_FallbackPillar_{idx}");
            holder.transform.SetParent(transform, false);
            var go = GameObject.CreatePrimitive(PrimitiveType.Cylinder);
            go.name = "PillarShaft";
            go.transform.SetParent(holder.transform, false);
            go.transform.localPosition = new Vector3(0f, 0.78f, 0f);
            go.transform.localScale = new Vector3(0.24f, 0.78f, 0.24f);
            DestroySafe(go.GetComponent<Collider>());
            var mr = go.GetComponent<MeshRenderer>();
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            if (mr != null && pbr != null)
            {
                var m = new Material(pbr);
                m.SetColor("_BaseColor", new Color(0.86f, 0.62f, 0.16f, 1f));
                m.SetFloat("_Metallic", 0.85f);
                m.SetFloat("_Roughness", 0.28f);
                m.SetVector("_EmissionColor", new Vector4(0.45f, 0.28f, 0.05f, 1f));
                mr.sharedMaterial = m;
                fallbackPillarMats.Add(m);
            }
            return holder;
        }

        private static void DestroySafe(UnityEngine.Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) UnityEngine.Object.Destroy(obj);
            else UnityEngine.Object.DestroyImmediate(obj);
        }
    }
}
