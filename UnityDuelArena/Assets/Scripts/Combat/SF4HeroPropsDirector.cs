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
            public Material darkIronMat;
            public Material spectralRimMat;
            public Mesh linkMesh;
            public Mesh shackleMesh;
            public Mesh hookMesh;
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
        }

        private readonly SF4LegionWarhorse[] warhorses = new SF4LegionWarhorse[2];
        private readonly SF4ShogunCompanion[] companions = new SF4ShogunCompanion[2];
        private readonly GameObject[] pillars = new GameObject[2];
        private readonly ProceduralChainRig[] chains = new ProceduralChainRig[2];
        private readonly ShadowDartState[] darts = new ShadowDartState[2];

        private readonly float[] chainTimer = new float[2];
        private readonly float[] chainDuration = new float[2];
        private readonly bool[] chainSnagged = new bool[2];
        private readonly Vector3[] chainStart = new Vector3[2];
        private readonly Vector3[] chainEnd = new Vector3[2];

        private readonly float[] pillarTimer = new float[2];
        private readonly float[] pillarDuration = new float[2];
        private readonly float[] pillarAnchorX = new float[2];

        private readonly bool[] introAudioFired = new bool[2];
        private readonly bool[] introBurstFired = new bool[2];
        private readonly bool[] introSlowMoFired = new bool[2];
        private int introTrailTick;
        private bool introPropsActive;
        private int chainWaveFrame;

        private const int ChainLinkCount = 18;
        public const float P1SpotlightStart = 0.00f;
        public const float P1SpotlightDur = 2.15f;
        public const float P2SpotlightStart = 2.15f;
        public const float P2SpotlightDur = 2.15f;

        public SF4ShogunCompanion GetCompanion(int side) => (side >= 0 && side < 2) ? companions[side] : null;
        public SF4LegionWarhorse GetWarhorse(int side) => (side >= 0 && side < 2) ? warhorses[side] : null;
        public ProceduralChainRig GetChain(int side) => (side >= 0 && side < 2) ? chains[side] : null;

        public async Task PreloadForFightersAsync(SF4FighterController p1, SF4FighterController p2, string assetRoot)
        {
            ClearProps();
            var list = new[] { p1, p2 };
            for (int i = 0; i < 2; i++)
            {
                ResetIntroFlags(i);
                if (list[i] == null) continue;

                switch (list[i].Hero)
                {
                    case HeroId.XuXiao:
                    {
                        string horsePath = FindFile(assetRoot, "DuelProp_LegionWarhorse.glb");
                        warhorses[i] = await SF4LegionWarhorse.CreateAsync(transform, i, horsePath);
                        chains[i] = BuildProceduralChain(i);
                        break;
                    }

                    case HeroId.WuYong:
                    {
                        string wuPath = FindFile(assetRoot, "DuelChar_wuYong.glb");
                        companions[i] = await SF4ShogunCompanion.CreateAsync(transform, i, wuPath);
                        if (companions[i] != null)
                        {
                            companions[i].ResetForRound(i == 0 ? -1.55f : 1.55f, i == 0 ? 1f : -1f);
                        }
                        break;
                    }

                    case HeroId.SunDeng:
                        pillars[i] = await LoadPropGlbAsync(assetRoot, "DuelProp_MonkeyPillar.glb", $"SF4_MonkeyPillar_{i}");
                        if (pillars[i] == null) pillars[i] = BuildFallbackPillar(i);
                        CalibrateMonkeyPillar(pillars[i].transform);
                        pillars[i].SetActive(false);
                        break;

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

        /// <summary>Briefly activates all prop renderers offscreen so URP/Metal compiles every prop PSO before Round-1 Frame 0!</summary>
        public void SetPrewarmAllProps(bool active)
        {
            for (int i = 0; i < 2; i++)
            {
                warhorses[i]?.SetPrewarmVisible(active);
                if (companions[i] != null && active) companions[i].SetPrewarmVisible(true);
                if (chains[i]?.root != null)
                {
                    chains[i].root.SetActive(active);
                    if (active) chains[i].root.transform.position = new Vector3(-34f, -20f, -18f);
                    else chains[i].root.transform.position = Vector3.zero;
                }
                if (pillars[i] != null)
                {
                    pillars[i].SetActive(active);
                    if (active) pillars[i].transform.position = new Vector3(-32f, -20f, -18f);
                }
                if (darts[i]?.go != null)
                {
                    darts[i].go.SetActive(active);
                    if (active) darts[i].go.transform.position = new Vector3(-30f, -20f, -18f);
                }
            }
        }

        public void ResetIntroSequence(SF4FighterController[] fighters)
        {
            introTrailTick = 0;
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
                    fighters[i].ClearIntroPose();
                    if (companions[i] != null)
                    {
                        companions[i].ResetForRound(fighters[i].transform.position.x, fighters[i].Facing);
                    }
                }
            }
        }

        /// <summary>
        /// Drives all 4 heroes' full 5.20s Dual-Spotlight Round-1 Entrances with authentic poses,
        /// mounted warhorse dismount + greatsword draw, slow-mo beats, trails, decals & impact flashes!
        /// </summary>
        public void StepIntroEntrances(float introElapsed, SF4FighterController[] fighters, SF4VFXPool vfx, SF4HitFeelDirector hitFeel)
        {
            if (!introPropsActive || fighters == null || fighters.Length < 2) return;
            introTrailTick++;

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
                switch (f.Hero)
                {
                    case HeroId.XuXiao:
                        f.transform.position = new Vector3(baseX - facing * 4.4f, 1.18f, 0f);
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

            // Finish faceoff phase cleanly in combat idle stance
            if (localT >= dur + 0.18f)
            {
                warhorses[idx]?.Hide();
                if (pillars[idx] != null) pillars[idx].SetActive(false);
                f.transform.position = new Vector3(baseX, 0f, 0f);
                f.ClearIntroPose();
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
            // Authentic 4-Stage Xu Xiao Mounted Entrance over 2.15s:
            // [0.00..0.44]: Monumental sculpted gothic warhorse gallops in with Xu Xiao seated straddling the saddle!
            // [0.44..0.72]: Horse rears high on hind legs + Xu Xiao vaults off saddle in dramatic 0.40x SLOW-MO raising greatsword!
            // [0.72..1.00]: Seismic landing slam + commanding greatsword draw & salute (`victory`) + warhorse spectral dissolve!
            const float gallopEnd = 0.44f;
            const float vaultEnd = 0.72f;
            float startHorseX = baseX - facing * 4.55f;
            float stopHorseX = baseX - facing * 1.15f;
            var horse = warhorses[idx];

            if (u < gallopEnd)
            {
                if (!introAudioFired[idx])
                {
                    introAudioFired[idx] = true;
                    SF4NativeBridge.Instance?.EmitSound("warhorseGallop", 0.92f, pan);
                }
                float gu = u / gallopEnd;
                float ease = 1f - (1f - gu) * (1f - gu);
                float hx = Mathf.Lerp(startHorseX, stopHorseX, ease);
                float bob = Mathf.Abs(Mathf.Sin(localT * 17.5f)) * 0.12f;
                horse?.PoseGallop(hx, facing, localT, 0f);
                f.transform.position = new Vector3(hx - facing * 0.08f, 0.72f + bob, 0.08f);
                f.SetIntroPose("idle", (localT * 0.75f) % 1f, riderWeight: 1.0f, armRaiseDeg: -14f, torsoLeanDeg: 10f, opacity: 1f);
                if (introTrailTick % 3 == 0)
                {
                    vfx?.SpawnInkCloud(new Vector3(hx - facing * 0.65f, 0.22f, 0.10f), new Color(0.24f, 1.45f, 2.0f, 0.85f), 0.95f, 0.44f);
                }
            }
            else if (u < vaultEnd)
            {
                float vu = (u - gallopEnd) / (vaultEnd - gallopEnd);
                float ease = vu * vu * (3f - 2f * vu);
                if (!introSlowMoFired[idx] && vu >= 0.20f)
                {
                    introSlowMoFired[idx] = true;
                    // Dramatic mid-air saddle dismount & greatsword raise SLOW-MOTION beat!
                    hitFeel?.TriggerIntroSlowMo(0.40f, 0.42f);
                    SF4NativeBridge.Instance?.EmitSound("bladeWhooshHeavy", 0.82f, pan);
                }
                horse?.PoseRear(stopHorseX, facing, vu, 0f);
                float fx = Mathf.Lerp(stopHorseX - facing * 0.08f, baseX, ease);
                float fy = 0.72f * (1f - ease) + Mathf.Sin(vu * Mathf.PI) * 0.85f;
                float fz = Mathf.Lerp(0.08f, 0f, ease);
                f.transform.position = new Vector3(fx, Mathf.Max(0f, fy), fz);
                f.SetIntroPose("heavy", 0.14f + vu * 0.50f, riderWeight: Mathf.Max(0f, 1f - vu * 2.2f), armRaiseDeg: -24f * (1f - vu), torsoLeanDeg: 11f * vu, opacity: 1f);
            }
            else
            {
                float settleU = Mathf.Clamp01((u - vaultEnd) / (1f - vaultEnd));
                f.transform.position = new Vector3(baseX, 0f, 0f);
                // Commanding Greatsword Draw / Salute pose!
                f.SetIntroPose("victory", 0.18f + settleU * 0.74f, riderWeight: 0f, opacity: 1f);

                if (!introBurstFired[idx])
                {
                    introBurstFired[idx] = true;
                    Color sig = SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao);
                    vfx?.SpawnGroundFissure(new Vector3(baseX, 0f, 0f), facing, sig, 1.38f, 1.55f);
                    vfx?.SpawnSparkImpact(new Vector3(baseX + facing * 0.25f, 0.55f, 0f), sig, 1.75f, 0.42f, heavy: true);
                    vfx?.SpawnShadowSmokePlume(new Vector3(stopHorseX, 1.08f, 0.10f), sig, smokeCount: 24, emberCount: 34, spreadRadius: 0.95f);
                    hitFeel?.TriggerImpact(new Vector2(facing, -0.35f), true, false);
                    SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.88f, pan);
                    SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.84f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(2, 0.90f);
                }

                if (horse != null)
                {
                    if (settleU < 0.85f)
                    {
                        float dissolveU = settleU / 0.85f;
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
                if (introTrailTick % 3 == 0)
                {
                    vfx?.SpawnInkCloud(new Vector3(wx, 0.85f, 0.15f), SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.75f, 1.15f, 0.42f);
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
                    vfx?.SpawnShadowSmokePlume(new Vector3(baseX - facing * 0.45f, 1.0f, 0.35f), sig, 18, 26, 0.75f);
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
                if (introTrailTick % 3 == 0)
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
                if (introTrailTick % 3 == 0)
                {
                    vfx?.SpawnShadowSmokePlume(new Vector3(lx, 0.95f, 0.12f), SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei), 12, 18, 0.65f);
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
                    vfx?.SpawnShadowSmokePlume(new Vector3(baseX, 1.0f, 0.08f), sig, 22, 32, 0.85f);
                    hitFeel?.TriggerImpact(new Vector2(facing, 0.15f), true, false);
                    SF4NativeBridge.Instance?.EmitSound("emperorVoidRoar", 0.78f, pan);
                    SF4NativeBridge.Instance?.EmitHaptic(1, 0.82f);
                }
            }
        }

        // MARK: - Live Combat Props (Retainer Raid, 18-Link Bezier Chain, Monkey Pillar, Liu Shadow Dart)

        public bool TriggerWuYongRetainerRaid(int idx, SF4FighterController owner, SF4FighterController opp, SF4VFXPool vfx, bool bypassCooldown = false)
        {
            if (companions[idx] == null) return false;
            return companions[idx].TriggerRaid(owner, opp, vfx, bypassCooldown);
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

        public void ShowSunDengPillar(int idx, float xPos, float durationSec, SF4VFXPool vfx)
        {
            if (pillars[idx] == null) return;
            pillarAnchorX[idx] = xPos;
            pillarDuration[idx] = Mathf.Max(0.45f, durationSec);
            pillarTimer[idx] = pillarDuration[idx];
            pillars[idx].SetActive(true);
            pillars[idx].transform.position = new Vector3(xPos, -1.55f, 0.04f);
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
            Action<int, Vector3, bool> onShadowDartHit)
        {
            if (fighters == null || fighters.Length < 2) return;
            chainWaveFrame++;
            float dt = 1f / 60f;

            for (int i = 0; i < 2; i++)
            {
                var owner = fighters[i];
                var opp = fighters[1 - i];
                bool shadowAura = owner.Energy >= 100 || owner.ShadowEmpowerTicks > 0 || SF4HeroCatalog.IsShadowMove(owner.CurrentMove);

                // 1. Live Rigged Oni-Kabuto Shogun Companion (ALWAYS active on field for Wu Yong!)
                if (companions[i] != null)
                {
                    if (companions[i].Step60Hz(owner, opp, tickCount, shadowAura, vfx, out Vector3 retHitPt))
                    {
                        onRetainerHit?.Invoke(i, retHitPt);
                    }
                }

                // 2. Live 18-Link Procedural Bezier 3D Shadow Chain (Xu Xiao!)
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
                        ? Mathf.Clamp01(u / 0.25f)
                        : (u < 0.45f ? (u / 0.45f) : (1f - (u - 0.45f) / 0.55f));
                    Vector3 curTip = Vector3.Lerp(liveStart, liveTarget, Mathf.Clamp01(extend));
                    PoseProceduralChain(chains[i], liveStart, curTip, chainSnagged[i], u);
                    if (chainTimer[i] <= 0f) chains[i].root.SetActive(false);
                }

                // 3. Sun Deng 1.53m Calibrated Ascension Pillar (emerges/holds while perched or slams/sinks!)
                if (pillars[i] != null)
                {
                    if (owner.IsMonkeyPerched)
                    {
                        pillars[i].SetActive(true);
                        float elapsed = Mathf.Clamp01((150 - owner.MonkeyPerchTicks) / 7f);
                        float y = Mathf.Lerp(-1.55f, 0f, elapsed * elapsed * (3f - 2f * elapsed));
                        pillars[i].transform.position = new Vector3(owner.transform.position.x, y, 0.02f);
                    }
                    else if (pillarTimer[i] > 0f)
                    {
                        pillarTimer[i] -= dt;
                        float u = 1f - Mathf.Clamp01(pillarTimer[i] / Mathf.Max(0.1f, pillarDuration[i]));
                        float y = u < 0.18f
                            ? Mathf.Lerp(-1.55f, 0f, u / 0.18f)
                            : (u > 0.76f ? Mathf.Lerp(0f, -1.75f, (u - 0.76f) / 0.24f) : 0f);
                        pillars[i].transform.position = new Vector3(pillarAnchorX[i], y, 0.24f);
                        if (pillarTimer[i] <= 0f) pillars[i].SetActive(false);
                    }
                }

                // 4. Liu Quanwei 3D Shadow Dart / Beast Venom Stinger Projectile (crouch-duckable!)
                if (darts[i] != null && darts[i].active)
                {
                    var d = darts[i];
                    d.lifeTicks--;
                    d.x += d.dir * 11.8f * dt;
                    d.go.transform.position = new Vector3(d.x, d.y, 0f);
                    d.go.transform.Rotate(0f, 0f, 720f * dt, Space.Self);

                    if (!d.hitApplied && opp.KnockdownTicks == 0 && opp.InvulnTicks == 0 && !opp.IsCrouching && !opp.IsMonkeyPerched)
                    {
                        float dx = Mathf.Abs(opp.transform.position.x - d.x);
                        float dy = Mathf.Abs((opp.transform.position.y + 1.12f) - d.y);
                        if (dx <= 0.56f && dy <= 0.65f)
                        {
                            d.hitApplied = true;
                            d.active = false;
                            d.go.SetActive(false);
                            onShadowDartHit?.Invoke(i, new Vector3(d.x, d.y, 0f), d.isBeast);
                        }
                    }
                    if (d.lifeTicks <= 0 || Mathf.Abs(d.x) > 4.65f)
                    {
                        d.active = false;
                        d.go.SetActive(false);
                    }
                }
            }
        }

        public void PoseProceduralChain(ProceduralChainRig rig, Vector3 p0, Vector3 p3, bool showShackle, float u)
        {
            if (rig == null || rig.links == null) return;
            rig.root.SetActive(true);
            Vector3 mid = (p0 + p3) * 0.5f;
            float dist = Mathf.Max(0.25f, Vector3.Distance(p0, p3));
            float sag = showShackle ? Mathf.Sin(u * Mathf.PI) * 0.45f : -0.16f;
            Vector3 p1 = Vector3.Lerp(p0, mid, 0.55f) + Vector3.up * (sag * 0.85f);
            Vector3 p2 = Vector3.Lerp(mid, p3, 0.45f) + Vector3.up * (sag * 0.85f);

            float whipAmp = showShackle ? 0.05f : 0.14f;
            float spacing = dist / ChainLinkCount;
            float linkScaleZ = Mathf.Clamp(spacing / 0.078f, 0.80f, 2.20f);

            for (int k = 0; k < rig.links.Length; k++)
            {
                float t = (k + 0.5f) / rig.links.Length;
                float tNext = Mathf.Min(1f, t + 0.03f);
                Vector3 pos = EvalCubicBezier(p0, p1, p2, p3, t);
                Vector3 next = EvalCubicBezier(p0, p1, p2, p3, tNext);
                float wave = Mathf.Sin(t * Mathf.PI * 2.4f - chainWaveFrame * 0.52f) * Mathf.Sin(t * Mathf.PI) * whipAmp;
                pos.y += wave;
                next.y += wave;

                Vector3 tan = (next - pos);
                if (tan.sqrMagnitude < 1e-6f) tan = Vector3.right;
                Quaternion rot = Quaternion.LookRotation(tan.normalized, Vector3.up) * Quaternion.Euler(0f, 0f, (k % 2 == 0) ? 0f : 90f);
                rig.links[k].position = pos;
                rig.links[k].rotation = rot;
                rig.links[k].localScale = new Vector3(0.88f, 0.96f, linkScaleZ);
            }

            if (rig.tipHook != null)
            {
                rig.tipHook.gameObject.SetActive(!showShackle);
                Vector3 dir = (p3 - p2).sqrMagnitude > 1e-5f ? (p3 - p2).normalized : Vector3.right;
                rig.tipHook.position = p3;
                rig.tipHook.rotation = Quaternion.LookRotation(dir, Vector3.up);
            }
            if (rig.shackleRoot != null)
            {
                rig.shackleRoot.gameObject.SetActive(showShackle);
                rig.shackleRoot.position = p3;
                float shSc = Mathf.Lerp(1.18f, 1.02f, Mathf.Clamp01(u * 2.5f));
                rig.shackleRoot.localScale = Vector3.one * shSc;
            }
        }

        private static Vector3 EvalCubicBezier(Vector3 p0, Vector3 p1, Vector3 p2, Vector3 p3, float t)
        {
            float it = 1f - t;
            return it * it * it * p0 + 3f * it * it * t * p1 + 3f * it * t * t * p2 + t * t * t * p3;
        }

        private ProceduralChainRig BuildProceduralChain(int idx)
        {
            var rig = new ProceduralChainRig();
            rig.root = new GameObject($"SF4_LegionChain18_{idx}");
            rig.root.transform.SetParent(transform, false);

            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            rig.darkIronMat = new Material(pbr) { name = "SF4_ChainDarkIron" };
            rig.darkIronMat.SetColor("_BaseColor", new Color(0.14f, 0.18f, 0.25f, 1f));
            rig.darkIronMat.SetFloat("_Metallic", 0.92f);
            rig.darkIronMat.SetFloat("_Roughness", 0.26f);
            rig.darkIronMat.SetColor("_RimColor", new Color(0.32f, 2.0f, 2.65f, 1f));
            rig.darkIronMat.SetFloat("_RimIntensity", 1.35f);
            rig.darkIronMat.SetFloat("_ShadowWorldBlend", 0.65f);

            rig.spectralRimMat = new Material(pbr) { name = "SF4_ChainSpectral" };
            rig.spectralRimMat.SetColor("_BaseColor", new Color(0.24f, 0.85f, 1.0f, 1f));
            rig.spectralRimMat.SetColor("_EmissionColor", new Color(0.55f, 2.2f, 2.85f, 1f));

            rig.linkMesh = SF4LegionWarhorse.BuildTorusMesh(0.052f, 0.015f, 14, 7);
            rig.shackleMesh = SF4LegionWarhorse.BuildTorusMesh(0.26f, 0.022f, 20, 8);
            rig.hookMesh = SF4LegionWarhorse.BuildConeMesh(0.065f, 0.008f, 0.26f, 10);

            rig.links = new Transform[ChainLinkCount];
            for (int k = 0; k < ChainLinkCount; k++)
            {
                var lgo = new GameObject($"Link_{k}");
                lgo.transform.SetParent(rig.root.transform, false);
                lgo.AddComponent<MeshFilter>().sharedMesh = rig.linkMesh;
                var mr = lgo.AddComponent<MeshRenderer>();
                mr.sharedMaterial = rig.darkIronMat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                rig.links[k] = lgo.transform;
            }

            var hookGo = new GameObject("ChainTipHook");
            hookGo.transform.SetParent(rig.root.transform, false);
            hookGo.AddComponent<MeshFilter>().sharedMesh = rig.hookMesh;
            var hmr = hookGo.AddComponent<MeshRenderer>();
            hmr.sharedMaterial = rig.spectralRimMat;
            hmr.shadowCastingMode = ShadowCastingMode.Off;
            rig.tipHook = hookGo.transform;

            var shackleGo = new GameObject("ChainTorsoShackles");
            shackleGo.transform.SetParent(rig.root.transform, false);
            Vector3[] rots = { new Vector3(0f, 0f, 0f), new Vector3(58f, 0f, 28f), new Vector3(-58f, 0f, -28f) };
            for (int s = 0; s < 3; s++)
            {
                var rgo = new GameObject($"ShackleRing_{s}");
                rgo.transform.SetParent(shackleGo.transform, false);
                rgo.transform.localRotation = Quaternion.Euler(rots[s]);
                rgo.AddComponent<MeshFilter>().sharedMesh = rig.shackleMesh;
                var smr = rgo.AddComponent<MeshRenderer>();
                smr.sharedMaterial = s == 0 ? rig.spectralRimMat : rig.darkIronMat;
                smr.shadowCastingMode = ShadowCastingMode.Off;
            }
            rig.shackleRoot = shackleGo.transform;
            rig.root.SetActive(false);
            return rig;
        }

        private ShadowDartState BuildShadowDart(int idx)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            go.name = $"SF4_EmperorShadowDart_{idx}";
            go.transform.SetParent(transform, false);
            go.transform.localScale = new Vector3(0.08f, 0.08f, 0.56f);
            DestroySafe(go.GetComponent<Collider>());
            var mr = go.GetComponent<MeshRenderer>();
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            if (mr != null && pbr != null)
            {
                var mat = new Material(pbr) { name = "SF4_ShadowDartMat" };
                mat.SetColor("_BaseColor", new Color(0.55f, 0.35f, 1.0f, 1f));
                mat.SetColor("_EmissionColor", new Color(1.55f, 0.85f, 2.85f, 1f));
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
            }
            go.SetActive(false);
            return new ShadowDartState { go = go, active = false };
        }

        public void ClearProps()
        {
            for (int i = 0; i < 2; i++)
            {
                warhorses[i]?.Dispose(); warhorses[i] = null;
                companions[i]?.Dispose(); companions[i] = null;
                DestroySafe(pillars[i]); pillars[i] = null;
                if (chains[i] != null)
                {
                    DestroySafe(chains[i].root);
                    DestroySafe(chains[i].darkIronMat);
                    DestroySafe(chains[i].spectralRimMat);
                    DestroySafe(chains[i].linkMesh);
                    DestroySafe(chains[i].shackleMesh);
                    DestroySafe(chains[i].hookMesh);
                    chains[i] = null;
                }
                if (darts[i] != null) { DestroySafe(darts[i].go); darts[i] = null; }
                chainTimer[i] = 0f;
                pillarTimer[i] = 0f;
            }
        }

        private void ResetIntroFlags(int i)
        {
            introAudioFired[i] = false;
            introBurstFired[i] = false;
            introSlowMoFired[i] = false;
        }

        private async Task<GameObject> LoadPropGlbAsync(string assetRoot, string fileName, string goName)
        {
            string path = FindFile(assetRoot, fileName);
            if (string.IsNullOrEmpty(path)) return null;
            var holder = new GameObject(goName);
            holder.transform.SetParent(transform, false);
            var matGen = new SF4GltfMaterialGenerator(isHero: true);
            var gltf = new GltfImport(materialGenerator: matGen);
            var settings = new ImportSettings { AnimationMethod = AnimationMethod.None, GenerateMipMaps = true };
            byte[] bytes = await Task.Run(() => File.ReadAllBytes(path));
            if (await gltf.LoadGltfBinary(bytes, new Uri(Path.GetFullPath(path)), settings))
            {
                if (await gltf.InstantiateMainSceneAsync(holder.transform)) return holder;
            }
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
            // Calibrate Dragon Monkey Pillar cleanly to 1.53m height (matching Swift DuelMonkeyPillarNode 2.25m * 0.68)
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            if (renderers.Length == 0) return;
            Bounds b = renderers[0].bounds;
            for (int i = 1; i < renderers.Length; i++) b.Encapsulate(renderers[i].bounds);
            float h = Mathf.Max(0.2f, b.size.y);
            float sy = Mathf.Clamp(1.53f / h, 0.2f, 4f);
            root.localScale = new Vector3(1.0f, sy, 1.0f);
        }

        private GameObject BuildFallbackPillar(int idx)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cylinder);
            go.name = $"SF4_FallbackPillar_{idx}";
            go.transform.SetParent(transform, false);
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
                m.SetColor("_EmissionColor", new Color(0.45f, 0.28f, 0.05f, 1f));
                mr.sharedMaterial = m;
            }
            return go;
        }

        private static void DestroySafe(UnityEngine.Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) UnityEngine.Object.Destroy(obj);
            else UnityEngine.Object.DestroyImmediate(obj);
        }
    }
}
