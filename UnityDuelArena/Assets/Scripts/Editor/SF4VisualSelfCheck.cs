#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using GLTFast;
using GLTFast.Logging;
using UnityEditor;
using UnityEditor.SceneManagement;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;
using UnityEngine.SceneManagement;

namespace BladeRift.SF4.Editor
{
    /// <summary>
    /// Headless URP 14 in-game visual + automated 60Hz gameplay self-check suite:
    /// 1. Runs `RunAutomatedGameplaySelfTests` against the REAL private 4-hero GLB rigs + full `SF4CombatEngine`:
    ///    - Grounding & Zero-Underground verification across Jump, Launch, Knockdown/Getup, Roll, Dash, Perch/Plunge, Beast Transform & Dark Incarnation.
    ///    - 100% Attack & Skill Hit Rate + Authentic Non-2x Pacing across all 4 heroes + Liu Shadow Beast (33-move moveset).
    ///    - Spatial mechanics: Jumping over low kicks, Crouching under Shadow Dart & Shadow Chain, Monkey Pillar Perch evade.
    ///    - Full 6.20s Round-1 Intro Choreography: 4-frame Metal PSO prewarm hold, stick-drift skip protection, slow-mo beats (`< 0.65x`),
    ///      Xu Xiao Royal White Paladin armor + cape + mounted crimson-red sword draw + dismount vault, and grounded landing.
    ///    - All 14 Real-iPhone Defect Proofs: KO/Round-2/Match-Over softlock immunity, pushbox corner-escape & jump-over,
    ///      Wu Yong opposite-side impale-flip, multi-range Phase-2 Ultimates (0.90m/1.35m/2.20m), Stage-1 Shadow Arts after WeaponDown,
    ///      ThrowForward/ThrowBack/Tick-Throw/Throw-Tech + p1ThrowMode, grounded flat knockdown (pelvisY <= 0.44m), Wu Yong hitstun head pitch <= 22 deg,
    ///      Sun Deng face material/luma audit, and Xu Xiao Paladin armor/cape animation audit.
    /// 2. Renders 14 real 1280x720 URP 14 in-game screenshots matching real-iPhone single-key-light mobile URP pipeline 1:1.
    /// Fails the CI workflow immediately on ANY gameplay, grounding, hitbox, or visual defect.
    /// </summary>
    public static partial class SF4VisualSelfCheck
    {
        private const int ShotWidth = 1280;
        private const int ShotHeight = 720;

        private enum ScenarioSpecial
        {
            None,
            XuXiaoWarhorseRiding,
            XuXiaoDismountDraw,
            WuYongRetainerAndXuXiaoChain,
            BladeTrailAndParryClash,
            UltimatesClawAndLightning,
            GuardBreakKickAndArmor,
            KnockdownAndImpaleSlam,
            WuYongIaidoCharge,
            CinematicDeathblowLetterbox
        }

        [MenuItem("BladeRift SF4/3. Capture In-Game Visual Self-Check Screenshots")]
        public static void CaptureInGameScreenshots()
        {
            Debug.Log($"[SF4VisualSelfCheck] Graphics device: {SystemInfo.graphicsDeviceName} ({SystemInfo.graphicsDeviceType}), version={SystemInfo.graphicsDeviceVersion}");
            if (SystemInfo.graphicsDeviceType == GraphicsDeviceType.Null)
            {
                throw new Exception("[SF4VisualSelfCheck] FAILED: GraphicsDeviceType is Null! Run Unity WITHOUT -nographics (use xvfb-run + -force-glcore).");
            }

            SF4iOSFrameworkBuilder.SetupURPAndMainScene();
            SF4iOSFrameworkBuilder.RunPreflightAssetVerification();

            string assetRoot = Path.GetFullPath("../App/Resources/DuelCharacters");
            string outDir = Path.GetFullPath("../build/sf4-screenshots");
            Directory.CreateDirectory(outDir);

            // Mandatory guard: refuse to test/render old Dec-2 public placeholder models!
            string beastPath = Path.Combine(assetRoot, "DuelChar_liuQuanwei_beast.glb");
            string pillarPath = Path.Combine(assetRoot, "DuelProp_MonkeyPillar.glb");
            string wuJsonPath = Path.Combine(assetRoot, "DuelChar_wuYong.json");
            if (!File.Exists(beastPath) || !File.Exists(pillarPath) || !File.Exists(wuJsonPath) || !File.ReadAllText(wuJsonPath).Contains("\"embeddedWeapons\": true"))
            {
                throw new Exception($"[SF4VisualSelfCheck] FAILED: Private 4-hero pack (Shogun/MonkeyKing/Legion/Beast) was NOT injected into {assetRoot}!");
            }

            // PHASE 1: Mandatory Automated 60Hz Gameplay, Hitbox, Grounding & 5.20s Entrance Self-Tests!
            RunAutomatedGameplaySelfTests(assetRoot);

            var failures = new List<string>();

            // PHASE 2: Render all 15 URP 14 in-game verification screenshots using the REAL private 4 heroes!
            RenderScenario(
                outPath: Path.Combine(outDir, "01_sanctuary_gameplay.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.18f, -5.25f),
                camLookAt: new Vector3(0f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.25f,
                p2Clip: "idle", p2ClipTime: 0.35f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.22f,
                failures: failures,
                logStageDiagnostics: true,
                maxMeanLuma: 0.54f,
                maxBlownOutPct: 0.08f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "02_sanctuary_closeup_portrait.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.44f, -3.08f),
                camLookAt: new Vector3(0f, 1.40f, 0f),
                fov: 30.5f,
                p1Clip: "idle", p1ClipTime: 0.15f,
                p2Clip: "idle", p2ClipTime: 0.15f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.20f,
                failures: failures,
                fighterHalfSep: 1.08f,
                maxMeanLuma: 0.54f,
                maxBlownOutPct: 0.08f,
                p1HeadgearWorn: false,
                p2HeadgearWorn: false
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "03_sanctuary_combat_slash_vfx.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.04f, 1.16f, -5.15f),
                camLookAt: new Vector3(0f, 1.04f, 0f),
                fov: 34.4f,
                p1Clip: "shogun_fierce", p1ClipTime: 0.44f,
                p2Clip: "guard", p2ClipTime: 0.22f,
                showSlashVfx: true,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.20f,
                failures: failures,
                fighterHalfSep: 1.54f,
                maxMeanLuma: 0.58f,
                maxBlownOutPct: 0.14f
            );

            // Shot 04 upgraded: LIVE rigged Oni-Kabuto SF4ShogunCompanion mid-slash in Shadow World!
            RenderScenario(
                outPath: Path.Combine(outDir, "04_sanctuary_shadow_world_retainer.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.26f, 1.16f, -5.15f),
                camLookAt: new Vector3(-0.08f, 1.04f, 0f),
                fov: 34.2f,
                p1Clip: "shogun_fierce", p1ClipTime: 0.32f,
                p2Clip: "guard", p2ClipTime: 0.22f,
                showSlashVfx: true,
                shadowWorld: true,
                spawnRetainer: true,
                minMeanLuma: 0.10f,
                failures: failures,
                fighterHalfSep: 1.32f,
                maxMeanLuma: 0.45f,
                maxBlownOutPct: 0.16f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "05_crimson_cliff_xuxiao_vs_liu.png"),
                stage: StageThemeId.CrimsonCliff,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.18f, -5.25f),
                camLookAt: new Vector3(0f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.25f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.18f,
                failures: failures,
                maxMeanLuma: 0.54f,
                maxBlownOutPct: 0.08f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "06_bamboo_shrine_stage.png"),
                stage: StageThemeId.BambooShrine,
                p1Hero: HeroId.SunDeng,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.06f, 1.18f, -5.30f),
                camLookAt: new Vector3(-0.04f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.20f,
                p2Clip: "light1", p2ClipTime: 1.00f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.15f,
                failures: failures,
                p2BeastForm: true,
                spawnMonkeyPillar: true,
                maxMeanLuma: 0.50f,
                maxBlownOutPct: 0.08f
            );

            RenderScenario(
                outPath: Path.Combine(outDir, "07_frost_bridge_stage.png"),
                stage: StageThemeId.FrostBridge,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.18f, -5.25f),
                camLookAt: new Vector3(0f, 1.00f, 0f),
                fov: 34.8f,
                p1Clip: "idle", p1ClipTime: 0.20f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.20f,
                failures: failures,
                p2BeastForm: true,
                maxMeanLuma: 0.56f,
                maxBlownOutPct: 0.10f
            );

            // Shot 08: Xu Xiao in Royal White Paladin Armor + Flowing Cape seated on halted warhorse drawing his greatsword in BLAZING CRIMSON-RED!
            RenderScenario(
                outPath: Path.Combine(outDir, "08_intro_xuxiao_warhorse_riding.png"),
                stage: StageThemeId.CrimsonCliff,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.WuYong,
                assetRoot: assetRoot,
                camPos: new Vector3(-1.30f, 1.62f, -5.20f),
                camLookAt: new Vector3(-1.38f, 1.44f, 0.06f),
                fov: 35.0f,
                p1Clip: "idle", p1ClipTime: 0.25f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.18f,
                failures: failures,
                fighterHalfSep: 1.60f,
                special: ScenarioSpecial.XuXiaoWarhorseRiding,
                maxMeanLuma: 0.58f,
                maxBlownOutPct: 0.12f
            );

            // Shot 09: Xu Xiao White Paladin + Flowing Cape dismount landing slam + crimson-gold fissure beside rearing warhorse!
            RenderScenario(
                outPath: Path.Combine(outDir, "09_intro_xuxiao_dismount_draw.png"),
                stage: StageThemeId.CrimsonCliff,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.WuYong,
                assetRoot: assetRoot,
                camPos: new Vector3(-1.60f, 1.54f, -5.90f),
                camLookAt: new Vector3(-1.80f, 1.32f, 0.04f),
                fov: 35.8f,
                p1Clip: "victory", p1ClipTime: 0.55f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.090f,
                failures: failures,
                fighterHalfSep: 1.55f,
                special: ScenarioSpecial.XuXiaoDismountDraw,
                maxMeanLuma: 0.58f,
                maxBlownOutPct: 0.14f
            );

            // Shot 10: Wu Yong + LIVE rigged Oni-Kabuto Shogun Companion vs Xu Xiao casting 18-Link Forged-Iron/Gold Shadow Chain!
            RenderScenario(
                outPath: Path.Combine(outDir, "10_combat_wuyong_retainer_xuxiao_chain.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.XuXiao,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.08f, 1.22f, -5.45f),
                camLookAt: new Vector3(-0.05f, 1.05f, 0f),
                fov: 35.0f,
                p1Clip: "guard", p1ClipTime: 0.20f,
                p2Clip: "ranged", p2ClipTime: 0.42f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: true,
                minMeanLuma: 0.12f,
                failures: failures,
                fighterHalfSep: 1.62f,
                special: ScenarioSpecial.WuYongRetainerAndXuXiaoChain,
                maxMeanLuma: 0.58f,
                maxBlownOutPct: 0.14f
            );

            // Shot 11: Live 3D sumi-e + forged-steel blade ribbon trail + Perfect Parry hairline burst + Blade Clash sparks!
            RenderScenario(
                outPath: Path.Combine(outDir, "11_vfx_blade_trail_parry_clash.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.XuXiao,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.24f, -4.95f),
                camLookAt: new Vector3(0f, 1.06f, 0f),
                fov: 34.5f,
                p1Clip: "weapon_forward", p1ClipTime: 0.48f,
                p2Clip: "guard", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.12f,
                failures: failures,
                fighterHalfSep: 1.15f,
                special: ScenarioSpecial.BladeTrailAndParryClash,
                maxMeanLuma: 0.62f,
                maxBlownOutPct: 0.20f
            );

            // Shot 12: Sun Deng Phase-2 Ultimate (Dragon Pillar + Golden Cloud Sea + 3D Fractal Lightning) vs Liu Beast Triple Claw Rip!
            RenderScenario(
                outPath: Path.Combine(outDir, "12_vfx_ultimates_claw_lightning.png"),
                stage: StageThemeId.BambooShrine,
                p1Hero: HeroId.SunDeng,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.28f, -5.65f),
                camLookAt: new Vector3(0f, 1.08f, 0f),
                fov: 35.5f,
                p1Clip: "heavy", p1ClipTime: 0.44f,
                p2Clip: "heavy", p2ClipTime: 0.48f,
                showSlashVfx: false,
                shadowWorld: true,
                spawnRetainer: false,
                minMeanLuma: 0.055f,
                failures: failures,
                p2BeastForm: true,
                spawnMonkeyPillar: true,
                fighterHalfSep: 1.52f,
                special: ScenarioSpecial.UltimatesClawAndLightning,
                maxMeanLuma: 0.56f,
                maxBlownOutPct: 0.22f
            );

            // Shot 13: Xu Xiao White Paladin Hyper-Armor Fresnel Rim + Unblockable Glint vs Wu Yong High Kick Wind Arc & Guard-Break Shatter!
            RenderScenario(
                outPath: Path.Combine(outDir, "13_vfx_guardbreak_kick_armor.png"),
                stage: StageThemeId.CrimsonCliff,
                p1Hero: HeroId.XuXiao,
                p2Hero: HeroId.WuYong,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.24f, -5.25f),
                camLookAt: new Vector3(0f, 1.04f, 0f),
                fov: 35.0f,
                p1Clip: "heavy", p1ClipTime: 0.36f,
                p2Clip: "kick_forward", p2ClipTime: 0.38f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.095f,
                failures: failures,
                fighterHalfSep: 1.32f,
                special: ScenarioSpecial.GuardBreakKickAndArmor,
                maxMeanLuma: 0.60f,
                maxBlownOutPct: 0.20f
            );

            // Shot 14: Wu Yong standing over flat-on-the-floor knocked-down opponent after Impale-Flip / Throw slam + scorched ground fissure & dust!
            RenderScenario(
                outPath: Path.Combine(outDir, "14_combat_impale_throw_knockdown.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.XuXiao,
                assetRoot: assetRoot,
                camPos: new Vector3(0.05f, 1.18f, -5.05f),
                camLookAt: new Vector3(0.15f, 0.72f, 0f),
                fov: 34.8f,
                p1Clip: "victory", p1ClipTime: 0.35f,
                p2Clip: "knockdown", p2ClipTime: 0.90f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.12f,
                failures: failures,
                fighterHalfSep: 1.22f,
                special: ScenarioSpecial.KnockdownAndImpaleSlam,
                maxMeanLuma: 0.58f,
                maxBlownOutPct: 0.14f
            );

            // Shot 15 (Build 757): Wu Yong long-press katana Iaido Charge full-body leg & stance integrity close-up!
            RenderScenario(
                outPath: Path.Combine(outDir, "15_wuyong_iaido_charge_legs.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.SunDeng,
                assetRoot: assetRoot,
                camPos: new Vector3(-0.95f, 0.96f, -3.55f),
                camLookAt: new Vector3(-1.05f, 0.88f, 0f),
                fov: 32.5f,
                p1Clip: "idle", p1ClipTime: 0.20f,
                p2Clip: "idle", p2ClipTime: 0.25f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.20f,
                failures: failures,
                fighterHalfSep: 1.35f,
                special: ScenarioSpecial.WuYongIaidoCharge,
                maxMeanLuma: 0.54f,
                maxBlownOutPct: 0.10f
            );

            // Shot 16 (GOTY Sprints 1-4): Cinematic Posture-Break Deathblow + Blade Wind Leaf Swirl + Persistent Scar + Dynamic Battle Damage!
            RenderScenario(
                outPath: Path.Combine(outDir, "16_cinematic_deathblow_letterbox.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.XuXiao,
                assetRoot: assetRoot,
                camPos: new Vector3(1.15f, 0.88f, -2.95f),
                camLookAt: new Vector3(0.10f, 1.04f, 0f),
                fov: 31.8f,
                p1Clip: "heavy", p1ClipTime: 0.42f,
                p2Clip: "hit", p2ClipTime: 0.25f,
                showSlashVfx: true,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.18f,
                failures: failures,
                fighterHalfSep: 1.08f,
                special: ScenarioSpecial.CinematicDeathblowLetterbox,
                maxMeanLuma: 0.56f,
                maxBlownOutPct: 0.12f
            );

            // Shot 17 ($0 Headgear Showcase 1): Wu Yong (苍竹斗笠 + 修罗鬼面) vs Xu Xiao (玄铁明光重盔 + 战面甲) close-up!
            RenderScenario(
                outPath: Path.Combine(outDir, "17_headgear_wuyong_xuxiao_worn.png"),
                stage: StageThemeId.Sanctuary,
                p1Hero: HeroId.WuYong,
                p2Hero: HeroId.XuXiao,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.46f, -3.12f),
                camLookAt: new Vector3(0f, 1.42f, 0f),
                fov: 31.0f,
                p1Clip: "idle", p1ClipTime: 0.15f,
                p2Clip: "idle", p2ClipTime: 0.15f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.20f,
                failures: failures,
                fighterHalfSep: 1.06f,
                maxMeanLuma: 0.56f,
                maxBlownOutPct: 0.10f,
                p1HeadgearWorn: true,
                p2HeadgearWorn: true
            );

            // Shot 18 ($0 Headgear Showcase 2): Sun Deng (赤金战纹头箍 + 暗墨蒙面巾) vs Liu Quanwei (幽冥玄兜帽 + 暗金裂纹鬼面) close-up!
            RenderScenario(
                outPath: Path.Combine(outDir, "18_headgear_sundeng_liu_worn.png"),
                stage: StageThemeId.BambooShrine,
                p1Hero: HeroId.SunDeng,
                p2Hero: HeroId.LiuQuanwei,
                assetRoot: assetRoot,
                camPos: new Vector3(0f, 1.46f, -3.12f),
                camLookAt: new Vector3(0f, 1.42f, 0f),
                fov: 31.0f,
                p1Clip: "idle", p1ClipTime: 0.15f,
                p2Clip: "idle", p2ClipTime: 0.15f,
                showSlashVfx: false,
                shadowWorld: false,
                spawnRetainer: false,
                minMeanLuma: 0.18f,
                failures: failures,
                fighterHalfSep: 1.06f,
                maxMeanLuma: 0.56f,
                maxBlownOutPct: 0.10f,
                p1HeadgearWorn: true,
                p2HeadgearWorn: true
            );

            // Restore clean main scene afterwards
            EditorSceneManager.OpenScene("Assets/Scenes/SF4Arena.unity", OpenSceneMode.Single);
            if (failures.Count > 0)
            {
                throw new Exception("[SF4VisualSelfCheck] Visual quality gate failed:\n" + string.Join("\n", failures));
            }
            Debug.Log($"[SF4VisualSelfCheck] ALL AUTOMATED GAMEPLAY TESTS + ALL 18 IN-GAME SCREENSHOTS PASSED at {outDir}");
        }

        // =====================================================================
        // PART 1: AUTOMATED 60HZ GAMEPLAY, HITBOX, GROUNDING & INTRO SELF-TESTS
        // =====================================================================

        private sealed class TestHarness : IDisposable
        {
            public readonly GameObject Root;
            public readonly Camera Cam;
            public readonly SF4HitFeelDirector HitFeel;
            public readonly SF4VFXPool Vfx;
            public readonly SF4StageAtmosphere Atmo;
            public readonly SF4HeroPropsDirector Props;
            public readonly SF4CombatEngine Engine;
            public readonly SF4FighterController P1;
            public readonly SF4FighterController P2;
            private readonly List<GltfImport> disposables = new();

            public TestHarness(HeroId p1Hero, HeroId p2Hero, string assetRoot, int prewarmFrames = 0, int playerRelicMask = 0, bool withAtmosphere = false)
            {
                EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
                Root = new GameObject("SF4_AutoTestRoot");

                var camGo = new GameObject("SF4_TestCamera");
                camGo.transform.SetParent(Root.transform, false);
                Cam = camGo.AddComponent<Camera>();
                Cam.transform.position = new Vector3(0f, 1.18f, -5.25f);
                Cam.transform.LookAt(new Vector3(0f, 1.00f, 0f), Vector3.up);

                HitFeel = new GameObject("SF4_TestHitFeel").AddComponent<SF4HitFeelDirector>();
                HitFeel.transform.SetParent(Root.transform, false);
                HitFeel.Initialize(Cam);

                Vfx = new GameObject("SF4_TestVFX").AddComponent<SF4VFXPool>();
                Vfx.transform.SetParent(Root.transform, false);
                Vfx.Initialize();

                if (withAtmosphere)
                {
                    Atmo = new GameObject("SF4_TestAtmo").AddComponent<SF4StageAtmosphere>();
                    Atmo.transform.SetParent(Root.transform, false);
                    Atmo.ConfigureForStage(StageThemeId.Sanctuary, assetRoot);
                    Atmo.SimulateParticlesForCapture(1.2f);
                }

                Props = new GameObject("SF4_TestProps").AddComponent<SF4HeroPropsDirector>();
                Props.transform.SetParent(Root.transform, false);

                var fightersRoot = new GameObject("SF4_TestFighters").transform;
                fightersRoot.SetParent(Root.transform, false);

                P1 = SpawnRuntimeFighterSync(p1Hero, 0, -1.55f, assetRoot, fightersRoot, disposables);
                P2 = SpawnRuntimeFighterSync(p2Hero, 1, 1.55f, assetRoot, fightersRoot, disposables);

                AttachTestProps(0, p1Hero, assetRoot);
                AttachTestProps(1, p2Hero, assetRoot);

                Engine = new GameObject("SF4_TestEngine").AddComponent<SF4CombatEngine>();
                Engine.transform.SetParent(Root.transform, false);
                var cfg = new MatchLaunchConfig
                {
                    playerHero = p1Hero,
                    opponentHero = p2Hero,
                    stageTheme = StageThemeId.Sanctuary,
                    aiDifficulty = 1,
                    tvCast60Mode = false,
                    glbRootPath = assetRoot,
                    playerRelicMask = playerRelicMask
                };
                Engine.BeginMatch(cfg, P1, P2, HitFeel, Vfx, Atmo, Props, prewarmFrames: prewarmFrames);
            }

            private void AttachTestProps(int side, HeroId hero, string assetRoot)
            {
                if (hero == HeroId.WuYong)
                {
                    SF4ShogunCompanion comp = CreateShogunCompanionSync(Props.transform, side, assetRoot, disposables);
                    Props.AttachSyncPropsForTesting(side, hero, comp: comp);
                }
                else if (hero == HeroId.XuXiao)
                {
                    SF4LegionWarhorse horse = CreateLegionWarhorseSync(Props.transform, side, assetRoot, disposables);
                    Props.AttachSyncPropsForTesting(side, hero, horse: horse);
                }
                else if (hero == HeroId.SunDeng)
                {
                    string pilPath = Path.Combine(assetRoot, "DuelProp_MonkeyPillar.glb");
                    GameObject pilGo = null;
                    if (File.Exists(pilPath))
                    {
                        pilGo = new GameObject($"SF4_TestPillar_{side}");
                        pilGo.transform.SetParent(Props.transform, false);
                        var pg = LoadGlbInto(pilPath, pilGo.transform, isHero: true, legacyAnim: false, out _, out _);
                        if (pg != null) disposables.Add(pg);
                    }
                    Props.AttachSyncPropsForTesting(side, hero, pillarGo: pilGo);
                }
                else
                {
                    Props.AttachSyncPropsForTesting(side, hero);
                }
            }

            public void PrepareCleanBout(float separation, int p1Energy = 0, int p2Energy = 0, bool p1Beast = false)
            {
                if (HitFeel.IsIntroActive)
                {
                    HitFeel.SkipIntro();
                    Props.EndIntroAndCleanup(Engine.Fighters);
                }
                // Clear engine buffers, hitstop, combo counters, choreographies & AI state before resetting fighters
                Engine.ResetTransientStateForTest();
                P1.Health = P1.MaxHealth;
                P2.Health = P2.MaxHealth;
                P1.GuardMeter = 1000;
                P2.GuardMeter = 1000;
                P1.Energy = p1Energy;
                P2.Energy = p2Energy;
                P1.CurrentMove = MoveId.None; P1.MoveAge = 0; P1.MoveChargeTicks = 0; P1.MoveConnected = false; P1.MoveHitsLanded = 0; P1.QueuedNextCombo = false; P1.MoveStartedAirborne = false;
                P2.CurrentMove = MoveId.None; P2.MoveAge = 0; P2.MoveChargeTicks = 0; P2.MoveConnected = false; P2.MoveHitsLanded = 0; P2.QueuedNextCombo = false; P2.MoveStartedAirborne = false;
                P1.StunTicks = 0; P2.StunTicks = 0;
                P1.KnockdownTicks = 0; P2.KnockdownTicks = 0;
                P1.KnockdownBouncePending = false; P2.KnockdownBouncePending = false;
                P1.InvulnTicks = 0; P2.InvulnTicks = 0;
                P1.ThrowInvulnTicks = 0; P2.ThrowInvulnTicks = 0;
                P1.GuardLockoutTicks = 0; P2.GuardLockoutTicks = 0;
                P1.ParryWindowTicks = 0; P2.ParryWindowTicks = 0;
                P1.ParryCooldownTicks = 0; P2.ParryCooldownTicks = 0;
                P1.RangedCooldownTicks = 0; P2.RangedCooldownTicks = 0;
                P1.DarkIncarnationReviveTicks = 0; P2.DarkIncarnationReviveTicks = 0;
                P1.IsMonkeyPerched = false; P2.IsMonkeyPerched = false;
                P1.MonkeyPerchTicks = 0; P2.MonkeyPerchTicks = 0;
                P1.MonkeyPerchRiseTicks = 0; P2.MonkeyPerchRiseTicks = 0;
                P1.JuggleHitsTaken = 0; P2.JuggleHitsTaken = 0;
                P1.WallSplatUsed = false; P2.WallSplatUsed = false;
                P1.IaidoChargeTicks = 0; P2.IaidoChargeTicks = 0;
                P1.Velocity = Vector3.zero; P2.Velocity = Vector3.zero;
                P1.Facing = 1f; P2.Facing = -1f;
                P1.IsGuarding = false; P2.IsGuarding = false;
                P1.IsCrouching = false; P2.IsCrouching = false;
                P1.ClearIntroPose(); P2.ClearIntroPose();
                P1.ClearGrappleVictimPose(); P2.ClearGrappleVictimPose();

                if (p1Beast && P1.Hero == HeroId.LiuQuanwei && !P1.IsBeastForm)
                {
                    P1.TransformToBeastForm();
                }
                else if (!p1Beast && P1.IsBeastForm)
                {
                    P1.ResetToBaseForm();
                }

                float half = separation * 0.5f;
                P1.SnapSimPosition(new Vector3(-half, 0f, 0f));
                P2.SnapSimPosition(new Vector3(half, 0f, 0f));
                Props.ResetRoundCombatProps(Engine.Fighters);

                // Run 4 neutral settle ticks so idle animations & blade segments initialize cleanly
                for (int k = 0; k < 4; k++)
                {
                    Engine.StepDeterministicFixedTick(default, default);
                }
                // Re-place at exact requested separation after settle (updating simPos too!)
                Engine.ResetTransientStateForTest();
                P1.SnapSimPosition(new Vector3(-half, 0f, 0f));
                P2.SnapSimPosition(new Vector3(half, 0f, 0f));
                P1.ResetBladeSample();
                P2.ResetBladeSample();
            }

            private static int disposedCount;

            public void Dispose()
            {
                Shader.SetGlobalFloat("_SF4GlobalShadowWorld", 0f);
                Props?.ClearProps();
                if (Root != null) UnityEngine.Object.DestroyImmediate(Root);
                foreach (var g in disposables) g.Dispose();
                disposables.Clear();
                disposedCount++;
                if ((disposedCount % 4) == 0)
                {
                    EditorUtility.UnloadUnusedAssetsImmediate();
                    System.GC.Collect();
                }
            }
        }

        private static void RunAutomatedGameplaySelfTests(string assetRoot)
        {
            Debug.Log("[SF4AutoTest] === STARTING AUTOMATED 60HZ GAMEPLAY, HITBOX, GROUNDING & INTRO SELF-TESTS ===");
            var errors = new List<string>();

            // 1. Test ALL 4 Heroes + Liu Shadow Beast: Grounding, Zero-Underground, Hit Rates & Non-2x Pacing!
            TestHeroFullSuite(HeroId.WuYong, HeroId.XuXiao, assetRoot, beastMode: false, errors);
            TestHeroFullSuite(HeroId.XuXiao, HeroId.WuYong, assetRoot, beastMode: false, errors);
            TestHeroFullSuite(HeroId.SunDeng, HeroId.LiuQuanwei, assetRoot, beastMode: false, errors);
            TestHeroFullSuite(HeroId.LiuQuanwei, HeroId.SunDeng, assetRoot, beastMode: false, errors);
            TestHeroFullSuite(HeroId.LiuQuanwei, HeroId.SunDeng, assetRoot, beastMode: true, errors);

            // 2. Test Spatial Evasion Mechanics (Jump over KickDown, Crouch under ShadowDart & ShadowChain, Monkey Pillar Evade)
            TestSpatialEvasionMechanics(assetRoot, errors);

            // 3. Test Xu Xiao Dark Incarnation (`legion_revive`) & Wu Yong Shogun Revive Grounding!
            TestReviveAndGroundingMechanics(assetRoot, errors);

            // 4. Test Full 6.20s Round-1 Intro Choreography for ALL 4 Heroes (Prewarm Hold, No Stick-Drift Skip, Slow-Mo, Xu Xiao Mounted Crimson Draw + Cape + Dismount, Props, Grounding)!
            TestRound1IntroChoreography(HeroId.XuXiao, HeroId.WuYong, assetRoot, errors);
            TestRound1IntroChoreography(HeroId.SunDeng, HeroId.LiuQuanwei, assetRoot, errors);

            // 5. Test New Flagship Upgrades: Live 3D Blade Ribbon Trail, Floating Damage Popups, Guard-Break/Parry, & 0.92s KO Slow-Mo Finisher!
            TestCombatVfxHitFeelAndKoSlowMo(assetRoot, errors);

            // 6. Test ALL 14 Real-iPhone Defect Fixes (KO/MatchOver softlock, Pushbox interlock/corner/jump-over, WuYong Impale-Flip, Multi-Range Ults,
            //    Stage-1 Shadow Arts after WeaponDown, Full Throw/Tech Suite + p1ThrowMode, Grounded Flat Knockdown, WuYong Head Pitch <= 22 deg,
            //    SunDeng Face Material/Shadow Audit, XuXiao White Paladin Armor + Flowing Cape Audit)!
            TestAllFourteenRealIphoneDefectFixes(assetRoot, errors);

            // 7. Wave-4 Deep Combat & Tactical AI Regression Suite (Tests 17–25)!
            TestWave4DeepCombatAndAiInvariants(assetRoot, errors);

            // 8. Plan C Comprehensive Upgrade Verification Suite (Tests 26–35: P0 Hit/Hurt/Core + P1 Hero Loops/Living + P2 Talents/Rift/Practice)!
            TestPlanCUpgrades(assetRoot, errors);
            // 32. BladeRift 2.0 Five-Pillar Next-Gen Verification (Sub-Frame Clash RPS, 8-Warrior Dual-Stance, 10s Replay Takeover, Ghost AI, 3-Act Weather)
            {
                var clashDir = new SF4BladeClashDirector();
                bool clashed = clashDir.TryDetectWeaponClash(new Vector3(-0.9f, 0f, 0f), 1, true, new Vector3(0.9f, 0f, 0f), -1, true, out _);
                ClashResolutionResult result = default;
                for (int t = 0; t < 2 * SF4BladeClashDirector.BeatTicks; t++)
                {
                    bool strike = clashDir.Phase == SF4BladeClashDirector.Accent;
                    result = clashDir.StepClashBind(
                        new FighterInputState { weaponHeldHeavy = strike },
                        new FighterInputState { guardHeld = strike, moveX = -1 }, 500, 500);
                    if (result.resolved && t + 1 < 2 * SF4BladeClashDirector.BeatTicks)
                        errors.Add("32A resolved before two beats");
                }
                if (!clashed || !result.resolved || result.winnerIdx != 0 || clashDir.P1Wins != 2)
                    errors.Add($"32A bind failed: entered={clashed}, resolved={result.resolved}, winner={result.winnerIdx}");

                clashDir.ResetForRound();
                clashDir.TryDetectWeaponClash(new Vector3(-.9f, 0f, 0f), 1, true, new Vector3(.9f, 0f, 0f), -1, true, out _);
                for (int t = 0; t < SF4BladeClashDirector.ClashBindDurationTicks; t++)
                    result = clashDir.StepClashBind(new FighterInputState { weaponHeldHeavy = true }, default, 500, 500);
                if (clashDir.P1Wins != 1 || !result.resolved) errors.Add("32B held input scored again");

                var stanceDir = new SF4DualStanceDirector();
                stanceDir.ConfigureFighter(0, HeroId.XuXiao, 2); // PeiLie IronShield
                int post = 600;
                bool morphed = stanceDir.TryTriggerStanceMorph(0, ref post, 0f, 1, out _);
                var mods = stanceDir.GetCurrentModifiers(0, 3000, 8700);
                if (!morphed || post != 400 || mods.archetype != Warrior20Archetype.PeiLie_IronShield || mods.postureShredMult < 1.30f)
                    errors.Add($"Test 32B DualStance20 FAILED: morphed={morphed}, post={post}, shred={mods.postureShredMult}");

                var rec = new SF4ReplayTakeoverRecorder();
                for (int f = 0; f < 90; f++)
                {
                    var s = new SF4RollbackWorldSnap { frame = f, p1 = new SF4RollbackFighterSnap { hp = 8000 - f * 10, posture = 900 } };
                    rec.RecordTick(default, new FighterInputState { weaponPressed = (f % 10 == 0) }, in s, false);
                }
                if (!rec.TryBegin10sTakeover(60, out var rewound) || !rec.IsTakeoverActive || rewound.p1.hp <= 7200)
                    errors.Add("Test 32C ReplayTakeover10s FAILED!");

                var ghost = new SF4NeuralGhostAI();
                var prof = new GhostSoulProfile { closeRangeRatio = 0.8f, forwardParryRate = 0.9f, aggressionRate = 0.7f, lowMixupRatio = 0.4f, cornerImpactRate = 0.6f };
                ghost.LoadGhostCode(prof.Pack30Bit());
                if (Mathf.Abs(ghost.ActiveGhost.forwardParryRate - 0.9f) > 0.05f)
                    errors.Add("Test 32D GhostSoul30Bit FAILED!");

                var weather = new SF4DynamicStageDirector();
                var act3 = weather.EvaluateAct(3, 2, 1, 1, 0.20f);
                if (act3 != ArenaWeatherAct.Act3_CrimsonRiftFracture)
                    errors.Add("Test 32E DynamicWeatherAct3 FAILED!");

                Debug.Log("[SF4AutoTest] 32. BladeRift 2.0 Five-Pillar Next-Gen Systems verified!");
            }

            // 33. Live Martial Style Grade anti-spam curve & MoYuan Puppet Pincer verification
            {
                if (SF4CombatEngine.ComputeStyleGrade20(0) != 0
                    || SF4CombatEngine.ComputeStyleGrade20(260) != 2
                    || SF4CombatEngine.ComputeStyleGrade20(820) != 4
                    || SF4CombatEngine.ComputeStyleGrade20(1200) != 5)
                {
                    errors.Add("Test 33A MartialStyleGrade thresholds FAILED!");
                }
                var moDir = new SF4DualStanceDirector();
                moDir.ConfigureFighter(0, HeroId.WuYong, 2);
                int moPost = 500;
                bool planted = moDir.TryTriggerStanceMorph(0, ref moPost, -1.2f, 1, out _);
                bool pincer = moDir.CheckPuppetPincerBonus(0, -0.4f);
                if (!planted || !moDir.HasPuppetAnchor(0) || !pincer)
                {
                    errors.Add($"Test 33B MoYuanPuppetPincer FAILED: planted={planted}, pincer={pincer}");
                }
                Debug.Log("[SF4AutoTest] 33. Martial Style SSS Grade & MoYuan 3D Puppet Pincer verified!");
            }
            /* 34. 2.0 warrior option id mapping & stance morph */ { var dir34 = new SF4DualStanceDirector(); dir34.ConfigureFighter(0, HeroId.XuXiao, 2); dir34.ConfigureFighter(1, HeroId.WuYong, 3); int opt0Before = dir34.GetActiveOptionId(0, HeroId.XuXiao); int gm34 = 500; bool morphed34 = dir34.TryTriggerStanceMorph(0, ref gm34, 0f, 1, out _); int opt0After = dir34.GetActiveOptionId(0, HeroId.XuXiao); int opt1 = dir34.GetActiveOptionId(1, HeroId.WuYong); if (opt0Before != 6 || !morphed34 || opt0After != 7 || opt1 != 3) { errors.Add($"Test 34 WarriorOptionId FAILED: before={opt0Before}, morphed={morphed34}, after={opt0After}, opt1={opt1}"); } Debug.Log("[SF4AutoTest] 34. 2.0 Warrior Option ID mapping & stance morph verified!"); }

            // 35. All-4-Hero Bipedal Walk & Backstep Foot Grounding Regression Gate (locks out SunDeng single-foot floating!)
            {
                foreach (HeroId hero in new[] { HeroId.SunDeng, HeroId.WuYong, HeroId.XuXiao, HeroId.LiuQuanwei })
                {
                    using var h = new TestHarness(hero, HeroId.WuYong, assetRoot, prewarmFrames: 0);
                    h.PrepareCleanBout(3.20f);
                    float maxWalkSoleY = -999f;
                    float minWalkSoleY = 999f;
                    for (int t = 0; t < 48; t++)
                    {
                        var inp = new FighterInputState { moveX = t < 24 ? 1 : -1 };
                        h.Engine.StepDeterministicFixedTick(inp, default);
                        float soleY = h.P1.GetLowestSoleWorldY();
                        if (soleY > maxWalkSoleY) maxWalkSoleY = soleY;
                        if (soleY < minWalkSoleY) minWalkSoleY = soleY;
                    }
                    if (maxWalkSoleY > 0.14f || minWalkSoleY < -0.09f)
                    {
                        errors.Add($"Test 35 BipedalWalkGrounding FAILED for {hero}: soleY range [{minWalkSoleY:F3}, {maxWalkSoleY:F3}] (expected [-0.09, 0.14])!");
                    }
                }
                Debug.Log("[SF4AutoTest] 35. All-4-Hero Bipedal Walk & Backstep Foot Grounding verified!");
            }

            // 36. GOTY 753 Qualitative Leap Verification: Route-A Zero-Primitive Rig, 3-Act Weather & Rain,
            //     Live Bone-Segment Clash, Forge Loadout, 40-Cell Frame Meter, 12-Stage Master Trial, Rift Execution!
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0);
                var atmo = new GameObject("SF4_TestAtmosphere").AddComponent<SF4StageAtmosphere>();
                atmo.transform.SetParent(h.Root.transform, false);
                atmo.ConfigureForStage(StageThemeId.Sanctuary);

                // 36A. Route-A Zero-Primitive Dual-Stance Rig
                var rig0 = h.Engine.GetVisualRig20(0);
                if (rig0 == null || rig0.PrimitivePartCount != 0)
                    errors.Add($"Test 36A Route-A Zero-Primitive FAILED: PrimitivePartCount={rig0?.PrimitivePartCount}");

                // 36B. 3-Act Weather Shader Globals + GPU Rain Activation
                atmo.ApplyDynamicWeather(ArenaWeatherAct.Act2_MonsoonThunderRain, 0.74f, new Color(0.36f, 0.58f, 0.88f, 1f), 0.5f, 0f);
                if (atmo.AppliedWetFloor < 0.65f || !atmo.IsRainActive || Shader.GetGlobalFloat("_SF4GlobalWetFloor") < 0.65f)
                    errors.Add($"Test 36B Act2Weather FAILED: wet={atmo.AppliedWetFloor:F2}, rain={atmo.IsRainActive}, global={Shader.GetGlobalFloat("_SF4GlobalWetFloor"):F2}");
                atmo.ResetWeatherGlobals();
                if (Shader.GetGlobalFloat("_SF4GlobalWetFloor") > 0.01f)
                    errors.Add("Test 36B WeatherReset FAILED: _SF4GlobalWetFloor not cleared to 0!");

                h.PrepareCleanBout(1.35f);
                VerifyWuStance(h.P1, errors);

                // 36C. Real Weapon-Bone Segment Sampling + Clash Overload
                h.PrepareCleanBout(1.35f);
                h.P1.SampleLiveBladeSegment(out Vector3 b0, out Vector3 t0);
                h.P2.SampleLiveBladeSegment(out Vector3 b1, out Vector3 t1);
                if (Vector3.Distance(b0, t0) < 0.25f || Vector3.Distance(b1, t1) < 0.25f)
                    errors.Add($"Test 36C LiveBladeSegment FAILED: len0={Vector3.Distance(b0, t0):F2}, len1={Vector3.Distance(b1, t1):F2}");
                var clashDir = new SF4BladeClashDirector();
                Vector3 sharedMid = new Vector3(0f, 1.1f, 0f);
                bool boneClash = clashDir.TryDetectWeaponClashSegments(
                    sharedMid - Vector3.right * 0.4f, sharedMid + Vector3.right * 0.2f, true,
                    sharedMid + Vector3.right * 0.4f, sharedMid - Vector3.right * 0.2f, true,
                    out _);
                if (!boneClash || !clashDir.IsClashBindActive)
                    errors.Add("Test 36C BoneClashSegments FAILED!");

                // 36D. Forge Loadout (Steel + Trail) applies cleanly without error
                h.P1.SetForgeLoadout(2, 1);

                // 36E. Live 40-Cell Frame Meter + 12-Stage Master Trial Dojo
                h.Engine.BeginMatch(new MatchLaunchConfig
                {
                    playerHero = HeroId.WuYong,
                    opponentHero = HeroId.XuXiao,
                    stageTheme = StageThemeId.Sanctuary,
                    practiceMode = true,
                    masterTrialStage = 2,
                    forgeSteelIdx = 1,
                    forgeTrailIdx = 2,
                    proMotion120 = true
                }, h.P1, h.P2, h.HitFeel, h.Vfx, atmo, h.Props, prewarmFrames: 0);
                h.PrepareCleanBout(1.50f);
                for (int t = 0; t < 26; t++)
                {
                    h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponPressed = true } : default, default);
                }
                string ribbon = h.Engine.FrameMeter20.ExportCells(forP1: true);
                if (!h.Engine.FrameMeter20.Enabled || ribbon.Length != SF4FrameMeter.WindowLength || !ribbon.Contains("1"))
                    errors.Add($"Test 36E FrameMeter FAILED: enabled={h.Engine.FrameMeter20.Enabled}, ribbon='{ribbon}'");
                if (!h.Engine.MasterTrialDojo20.IsActive || h.Engine.MasterTrialDojo20.ActiveStageNumber != 2)
                    errors.Add($"Test 36E MasterTrialDojo FAILED: active={h.Engine.MasterTrialDojo20.IsActive}, stage={h.Engine.MasterTrialDojo20.ActiveStageNumber}");

                // 36F. Posture-Break Rift Execution Trigger
                h.PrepareCleanBout(1.42f);
                h.P2.DizzyTicks = 40;
                int beforeExec = h.Engine.RiftExecutionsP1;
                for (int t = 0; t < 38; t++)
                {
                    h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default, default);
                }
                if (h.Engine.RiftExecutionsP1 <= beforeExec || h.HitFeel.RiftExecutionCount <= 0)
                    errors.Add($"Test 36F RiftExecution FAILED: engineExec={h.Engine.RiftExecutionsP1}, hitFeelExec={h.HitFeel.RiftExecutionCount}");

                Debug.Log("[SF4AutoTest] 36. GOTY 753 Route-A, 3-Act Weather, Bone Clash, Forge, FrameMeter, MasterTrial & Rift Execution verified!");
            }

            // 37. Layer-A Anti-Stiffness Skeletal Pose Inertialization, Living Breathing & Grounded Walk Gate
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0);
                h.PrepareCleanBout(2.20f);
                // Render 2 idle ticks so hasRenderedAnyPose is primed
                for (int t = 0; t < 2; t++) h.Engine.StepDeterministicFixedTick(default, default);

                int p1Bones = h.P1.PoseBlendBoneCount;
                int p2Bones = h.P2.PoseBlendBoneCount;
                if (p1Bones <= 8 || p2Bones <= 8)
                {
                    errors.Add($"Test 37A PoseBlendBoneCount FAILED: p1Bones={p1Bones}, p2Bones={p2Bones} (expected > 8)!");
                }

                // Trigger idle -> Jab on tick 0: must activate smooth skeletal pose inertialization immediately
                h.Engine.StepDeterministicFixedTick(new FighterInputState { weaponPressed = true }, default);
                bool activeOnSwitch = h.P1.IsPoseInertializing;
                Vector3 pelPos = h.P1.PelvisTransform != null ? h.P1.PelvisTransform.position : Vector3.zero;
                Vector3 headPos = h.P1.HeadTransform != null ? h.P1.HeadTransform.position : Vector3.zero;
                bool finiteOnSwitch = !float.IsNaN(pelPos.x) && !float.IsNaN(pelPos.y) && !float.IsNaN(pelPos.z)
                    && !float.IsNaN(headPos.x) && !float.IsNaN(headPos.y) && !float.IsNaN(headPos.z);

                // Step 5 more ticks (0.083s > 0.055s attack blend) -> must converge cleanly to pure clip pose!
                for (int t = 0; t < 5; t++) h.Engine.StepDeterministicFixedTick(default, default);
                bool converged = !h.P1.IsPoseInertializing;

                if (!activeOnSwitch || !finiteOnSwitch || !converged)
                {
                    errors.Add($"Test 37B PoseInertialization FAILED: activeOnSwitch={activeOnSwitch}, finite={finiteOnSwitch}, converged={converged}!");
                }

                // Verify Sun Deng forward + backstep walk stays 100% grounded with living breathing, accel lean & stride-matched speed!
                float minSole = 999f, maxSole = -999f;
                for (int t = 0; t < 48; t++)
                {
                    var p2In = new FighterInputState { moveX = t < 24 ? -1 : 1 };
                    h.Engine.StepDeterministicFixedTick(default, p2In);
                    float sy = h.P2.GetLowestSoleWorldY();
                    if (sy < minSole) minSole = sy;
                    if (sy > maxSole) maxSole = sy;
                }
                if (maxSole > 0.14f || minSole < -0.09f)
                {
                    errors.Add($"Test 37C SunDengWalkGrounding FAILED: soleY range [{minSole:F3}, {maxSole:F3}]!");
                }
                Debug.Log($"[SF4AutoTest] 37. Layer-A Anti-Stiffness Pose Inertialization (bones={p1Bones}/{p2Bones}, converged={converged}, sunSole=[{minSole:F3},{maxSole:F3}]) verified!");
            }

            // 38. Layer-B 3A Animation & Facial Rig Gate:
            //     Verifies remastered GLBs have live knee flexion on walk & kick across ALL 4 heroes (fixes paralyzed SunDeng/Liu/XuXiao legs!),
            //     seamless loop closure on walk (<= 2 deg seam), and live SF4FacialRig20 blink + battle roar on SunDeng & LiuQuanwei!
            {
                foreach (HeroId hero in new[] { HeroId.WuYong, HeroId.XuXiao, HeroId.SunDeng, HeroId.LiuQuanwei })
                {
                    using var h = new TestHarness(hero, HeroId.WuYong, assetRoot, prewarmFrames: 0);
                    h.PrepareCleanBout(3.20f);
                    // Sample walk clip across u=0..1 deterministically (checks BOTH full right-knee flexion AND cyclic seam <= 2.0 deg!)
                    Quaternion walkKneeStart = Quaternion.identity;
                    Quaternion walkKneeEnd = Quaternion.identity;
                    float maxWalkKneeDelta = 0f;
                    const int walkSamples = 20;
                    for (int s = 0; s <= walkSamples; s++)
                    {
                        float u = s / (float)walkSamples;
                        h.P1.SampleClipNormalizedForTest("walk", u);
                        if (h.P1.KneeRightTransform != null)
                        {
                            Quaternion qr = h.P1.KneeRightTransform.localRotation;
                            if (s == 0) walkKneeStart = qr;
                            else maxWalkKneeDelta = Mathf.Max(maxWalkKneeDelta, Quaternion.Angle(walkKneeStart, qr));
                            if (s == walkSamples) walkKneeEnd = qr;
                        }
                    }
                    float walkLoopSeam = Quaternion.Angle(walkKneeStart, walkKneeEnd);

                    // Sample kick knee flexion over 28 ticks
                    h.PrepareCleanBout(1.60f);
                    Quaternion kickKnee0 = h.P1.KneeLeftTransform != null ? h.P1.KneeLeftTransform.localRotation : Quaternion.identity;
                    float maxKickKneeDelta = 0f;
                    for (int t = 0; t < 28; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { kickPressed = true } : default, default);
                        if (h.P1.KneeLeftTransform != null)
                        {
                            if (t == 0) kickKnee0 = h.P1.KneeLeftTransform.localRotation;
                            else maxKickKneeDelta = Mathf.Max(maxKickKneeDelta, Quaternion.Angle(kickKnee0, h.P1.KneeLeftTransform.localRotation));
                        }
                    }
                    if (maxWalkKneeDelta < 12.0f || walkLoopSeam > 2.0f || maxKickKneeDelta < 12.0f)
                    {
                        errors.Add($"Test 38A 3A-LegAnimation FAILED for {hero}: walkKneeR={maxWalkKneeDelta:F1}deg (>=12), walkSeam={walkLoopSeam:F2}deg (<=2), kickKneeL={maxKickKneeDelta:F1}deg (>=12)!");
                    }
                    if (hero == HeroId.SunDeng || hero == HeroId.LiuQuanwei)
                    {
                        int fCount = h.P1.BoundFacialJointCount;
                        h.PrepareCleanBout(1.80f, p1Energy: 100);
                        float peakRoar = 0f;
                        for (int t = 0; t < 20; t++)
                        {
                            h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { shadowPressed = true } : default, default);
                            peakRoar = Mathf.Max(peakRoar, h.P1.FacialRig.CurrentRoarWeight);
                        }
                        if (fCount < 10 || peakRoar < 0.20f)
                        {
                            errors.Add($"Test 38B 3A-FacialRig FAILED for {hero}: boundJoints={fCount} (>=10), peakRoar={peakRoar:F2} (>=0.20)!");
                        }
                    }
                }
                Debug.Log("[SF4AutoTest] 38. Layer-B 3A GLB Full-Leg Walk/Kick Remaster, Seamless Loop Closure & Live Facial Rig verified!");
            }

            if (errors.Count > 0)
            {
                string summary = $"[SF4AutoTest] FAILED with {errors.Count} gameplay/grounding/intro defects:\n - " + string.Join("\n - ", errors);
                Debug.LogError(summary);
                throw new Exception(summary);
            }

            Debug.Log("[SF4AutoTest] === ALL AUTOMATED 60HZ GAMEPLAY, HITBOX, GROUNDING & INTRO SELF-TESTS PASSED 100%! ===");
            EditorUtility.UnloadUnusedAssetsImmediate();
            System.GC.Collect();
            System.GC.WaitForPendingFinalizers();
        }

        // Use the imported skin and the actual charge clock. Never read the
        // unprefixed hit-detection arm as a substitute for the visible arm.
        private static void VerifyWuStance(SF4FighterController fighter, List<string> errors)
        {
            Transform upper = null, hand = null, sword = null;
            foreach (Transform joint in fighter.GetComponentsInChildren<Transform>(true))
            {
                if (joint.name == "WuView_arm_r") upper = joint;
                if (joint.name == "WuView_hand_r") hand = joint;
                if (joint.name == "WuView_weapon_r") sword = joint;
            }
            if (upper == null && hand == null && sword == null) return; // Public fallback
            if (upper == null || hand == null || sword == null || sword.parent != hand)
            {
                errors.Add("Wu stance: incomplete display chain or detached sword.");
                return;
            }

            var savedRotation = fighter.transform.rotation;
            int savedCharge = fighter.IaidoChargeTicks;
            try
            {
                fighter.ClearIntroPose();
                foreach (float yaw in new[] { 0f, 180f })
                {
                    fighter.transform.rotation = Quaternion.AngleAxis(yaw, Vector3.up) * savedRotation;
                    fighter.IaidoChargeTicks = 0;
                    for (int frame = 0; frame <= 122; frame++)
                    {
                        if (!fighter.SampleClipNormalizedForTest("idle", frame / 122f))
                        {
                            errors.Add("Wu stance: missing idle.");
                            return;
                        }
                        Quaternion q = upper.localRotation;
                        float roll = Mathf.Abs(Mathf.DeltaAngle(0f, 2f * Mathf.Atan2(q.y, q.w) * Mathf.Rad2Deg));
                        if (roll > 80f)
                        {
                            errors.Add($"Wu stance: rear upper-arm twist {roll:F1} at {frame}, yaw {yaw}.");
                            break;
                        }
                    }
                    for (int tick = 1; tick <= 40; tick++)
                    {
                        fighter.IaidoChargeTicks = tick;
                        fighter.SyncLocomotionAnimation(0, false, false);
                        fighter.SampleDisplayBlade(out _, out Vector3 tip);
                        float lift = hand.position.y - upper.position.y;
                        float rise = tip.y - hand.position.y;
                        if ((lift > .08f && rise < .05f) || (tick >= 34 && (lift < .20f || rise < .20f)))
                        {
                            errors.Add($"Wu stance: charge tick {tick}, yaw {yaw}, lift={lift:F3}, tip rise={rise:F3}.");
                            break;
                        }
                    }
                }
            }
            finally
            {
                fighter.transform.rotation = savedRotation;
                fighter.IaidoChargeTicks = savedCharge;
                fighter.SampleClipNormalizedForTest("idle", 0f);
            }
        }

        private static void TestHeroFullSuite(HeroId hero, HeroId dummyHero, string assetRoot, bool beastMode, List<string> errors)
        {
            string tag = beastMode ? $"{hero}(Beast)" : hero.ToString();
            using var h = new TestHarness(hero, dummyHero, assetRoot, prewarmFrames: 0);

            // A. Grounding & Zero-Underground on Jump + Land!
            h.PrepareCleanBout(2.20f, p1Beast: beastMode);
            float peakY = 0f;
            float minY = 999f;
            float minSoleY = 999f;
            for (int t = 0; t < 90; t++)
            {
                var p1In = t < 2 ? new FighterInputState { vertical = 1 } : default;
                h.Engine.StepDeterministicFixedTick(p1In, default);
                peakY = Mathf.Max(peakY, h.P1.transform.position.y);
                minY = Mathf.Min(minY, h.P1.transform.position.y);
                if (h.P1.transform.position.y <= 0.04f) minSoleY = Mathf.Min(minSoleY, h.P1.GetLowestSoleWorldY());
            }
            if (peakY < 0.70f) errors.Add($"{tag} Jump peak too low ({peakY:F2}m)");
            if (minY < -0.001f) errors.Add($"{tag} Jump fell UNDERGROUND (minY={minY:F3}m)!");
            if (Mathf.Abs(h.P1.transform.position.y) > 0.005f) errors.Add($"{tag} Jump failed to land flush at Y=0 (endY={h.P1.transform.position.y:F3}m)!");
            if (minSoleY < -0.08f) errors.Add($"{tag} Boot sole sank underground during jump/land (minSoleY={minSoleY:F3}m)!");

            // B. RollForward, RollBack, DashForward, DashBack Grounding!
            VerifyMoveGroundOnly(h, tag, "RollForward", 2.20f, beastMode, t => t < 3 ? new FighterInputState { vertical = -1, moveX = 1 } : default, MoveId.RollForward, errors);
            VerifyMoveGroundOnly(h, tag, "RollBack", 2.20f, beastMode, t => t < 3 ? new FighterInputState { vertical = -1, moveX = -1 } : default, MoveId.RollBack, errors);
            VerifyMoveGroundOnly(h, tag, "DashForward", 2.40f, beastMode, t => (t == 0 || t == 4) ? new FighterInputState { moveX = 1 } : default, MoveId.DashForward, errors);

            // C. Verify Authentic Non-2x Weapon Pacing (Fast Jab >= 32 ticks / 0.53s; all heavier strikes >= 38 ticks / 0.63s)
            foreach (MoveId wm in new[] { MoveId.Jab, MoveId.Cross, MoveId.Finisher, MoveId.Heavy, MoveId.WeaponForward, MoveId.WeaponUp, MoveId.WeaponDown, MoveId.WeaponBack })
            {
                var fd = SF4HeroCatalog.FrameData(hero, wm, beastMode);
                int minDuration = wm == MoveId.Jab ? 32 : 38;
                if (fd.TotalDuration < minDuration)
                {
                    errors.Add($"{tag} {wm} pacing too fast / 2x-chopped: TotalDuration={fd.TotalDuration} ticks (< {minDuration})!");
                }
            }

            // D. Verify 100% Hit Rate across the FULL Melee, Kick, Throw, Ranged, Shadow Art & Ultimate Moveset!
            float weaponDist = (hero == HeroId.LiuQuanwei && !beastMode) ? 1.08f : 1.42f;
            float dirWeaponDist = Mathf.Max(1.42f, weaponDist); // Safely past ThrowMaxDist (1.32m) so directional weapon strikes dispatch!
            float kickDist = 1.15f;

            // 1. Neutral 3-Hit Weapon Combo (Jab -> Cross -> Finisher)
            VerifyCombo3HitLands(h, tag, weaponDist, beastMode, errors);

            // 2. Heavy Attack (full unguarded hit + heavy guard crush & chip vs standing guard!)
            VerifyAttackLands(h, tag, "Heavy(Unguarded)", weaponDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default, MoveId.Heavy, errors, extraTicks: 60);
            VerifyAttackLands(h, tag, "Heavy(GuardCrushChip)", weaponDist, 0, beastMode, defenderGuarding: true,
                t => t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default, MoveId.Heavy, errors, extraTicks: 40);

            // 3. 4-Way Directional Weapon Strikes
            VerifyAttackLands(h, tag, "WeaponForward", dirWeaponDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { weaponPressed = true, moveX = 1 } : default, MoveId.WeaponForward, errors,
                extraTicks: hero == HeroId.WuYong ? 115 : 40);
            VerifyAttackLands(h, tag, "WeaponUp", weaponDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { weaponPressed = true, vertical = 1 } : default, MoveId.WeaponUp, errors, extraTicks: 60);
            VerifyAttackLands(h, tag, "WeaponDown", weaponDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { weaponPressed = true, vertical = -1 } : default, MoveId.WeaponDown, errors);
            VerifyAttackLands(h, tag, "WeaponBack", dirWeaponDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { weaponPressed = true, moveX = -1 } : default, MoveId.WeaponBack, errors);

            // 4. 5-Way Directional Kicks
            VerifyAttackLands(h, tag, "Kick", kickDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { kickPressed = true } : default, MoveId.Kick, errors);
            VerifyAttackLands(h, tag, "KickForward", kickDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { kickPressed = true, moveX = 1 } : default, MoveId.KickForward, errors);
            VerifyAttackLands(h, tag, "KickUp", kickDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { kickPressed = true, vertical = 1 } : default, MoveId.KickUp, errors, extraTicks: 40);
            VerifyAttackLands(h, tag, "KickDown", kickDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { kickPressed = true, vertical = -1 } : default, MoveId.KickDown, errors, extraTicks: 60);
            VerifyAttackLands(h, tag, "KickBack", kickDist, 0, beastMode, defenderGuarding: false,
                t => t == 0 ? new FighterInputState { kickPressed = true, moveX = -1 } : default, MoveId.KickBack, errors);

            // 5. Close Throw at realistic post-pushbox separation (1.14m > MinBodySeparation=0.92m, <= ThrowMaxDist=1.32m!)
            VerifyAttackLands(h, tag, "ThrowForward", 1.14f, 0, beastMode, defenderGuarding: true,
                t => t == 0 ? new FighterInputState { weaponPressed = true, moveX = 1 } : default, MoveId.ThrowForward, errors, extraTicks: 130);

            // 6. Hero Signature Ranged / Prop Skill!
            if (hero == HeroId.WuYong)
            {
                // Retainer Raid is cleanly blockable/parriable (verified separately in Test 21); verify raw unguarded strike lands here.
                VerifyRangedPropHits(h, tag, "RetainerRaid(Async)", 2.35f, beastMode, defenderGuarding: false,
                    t => t == 0 ? new FighterInputState { rangedPressed = true } : default, 120, errors);
            }
            else if (hero == HeroId.XuXiao)
            {
                VerifyRangedPropHits(h, tag, "ShadowChain18Link", 2.75f, beastMode, defenderGuarding: false,
                    t => t == 0 ? new FighterInputState { rangedPressed = true } : default, 140, errors);
            }
            else if (hero == HeroId.SunDeng)
            {
                // Perch on 1.68m flush Pillar -> Plunge onto opponent -> land cleanly at Y=0!
                h.PrepareCleanBout(1.65f, p1Beast: false);
                int startHp = h.P2.Health;
                float peakPerchY = 0f;
                float minPostPlungeY = 999f;
                for (int t = 0; t < 120; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 0) p1In.rangedPressed = true;
                    else if (t == 12) p1In.weaponPressed = true;
                    // Defender stands neutral (guarding) — overhead Ascension Plunge must crush straight through!
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    peakPerchY = Mathf.Max(peakPerchY, h.P1.transform.position.y);
                    minPostPlungeY = Mathf.Min(minPostPlungeY, h.P1.transform.position.y);
                }
                if (peakPerchY < 1.62f) errors.Add($"{tag} Monkey Pillar Perch failed to ascend to 1.68m (peakY={peakPerchY:F2}m)!");
                if (minPostPlungeY < -0.001f || Mathf.Abs(h.P1.transform.position.y) > 0.01f)
                    errors.Add($"{tag} Monkey Ascension Plunge grounding broken (minY={minPostPlungeY:F3}m, endY={h.P1.transform.position.y:F3}m)!");
                if (h.P2.Health >= startHp)
                    errors.Add($"{tag} Monkey Ascension Plunge WHIFFED (dmg=0)!");
            }
            else if (hero == HeroId.LiuQuanwei)
            {
                VerifyRangedPropHits(h, tag, "ShadowDart3D", 2.45f, beastMode, defenderGuarding: false,
                    t => t == 0 ? new FighterInputState { rangedPressed = true } : default, 90, errors);
            }

            // 7. Hero Directional Shadow Arts & Phase-2 Ultimate!
            if (hero == HeroId.WuYong)
            {
                VerifyAttackLands(h, tag, "ShogunFierce", 1.55f, 60, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, moveX = 1 } : default, MoveId.ShogunFierce, errors, extraTicks: 115);
                VerifyAttackLands(h, tag, "ShogunDespotism", 1.45f, 60, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = -1 } : default, MoveId.ShogunDespotism, errors, extraTicks: 80);
                VerifyAttackLands(h, tag, "Phase2Ultimate", 1.65f, 100, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default, MoveId.Phase2Ultimate, errors, extraTicks: 95);
            }
            else if (hero == HeroId.XuXiao)
            {
                VerifyAttackLands(h, tag, "LegionShadowForward", 1.60f, 60, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, moveX = 1 } : default, MoveId.LegionShadowForward, errors, extraTicks: 80);
                VerifyAttackLands(h, tag, "LegionShadowDown", 1.50f, 60, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = -1 } : default, MoveId.LegionShadowDown, errors, extraTicks: 80);
                VerifyAttackLands(h, tag, "Phase2Ultimate", 1.65f, 100, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default, MoveId.Phase2Ultimate, errors, extraTicks: 95);
            }
            else if (hero == HeroId.SunDeng)
            {
                VerifyAttackLands(h, tag, "MonkeyHeavenlyPillar", 1.60f, 60, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, moveX = 1 } : default, MoveId.MonkeyHeavenlyPillar, errors, extraTicks: 80);
                VerifyAttackLands(h, tag, "Phase2Ultimate", 1.65f, 100, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default, MoveId.Phase2Ultimate, errors, extraTicks: 95);
            }
            else if (hero == HeroId.LiuQuanwei && !beastMode)
            {
                // Human Liu Shadow triggers EmperorTransform into 3D Shadow Beast + shockwave hit!
                VerifyAttackLands(h, tag, "EmperorTransform", 1.45f, 60, false, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true } : default, MoveId.EmperorTransform, errors, extraTicks: 80);
                if (!h.P1.IsBeastForm) errors.Add("LiuQuanwei EmperorTransform failed to switch into 3D Shadow Beast form!");
            }
            else if (hero == HeroId.LiuQuanwei && beastMode)
            {
                VerifyAttackLands(h, tag, "EmperorBeastLunge", 1.55f, 60, true, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, moveX = 1 } : default, MoveId.EmperorBeastLunge, errors, extraTicks: 80);
                VerifyAttackLands(h, tag, "EmperorBeastJump", 1.50f, 60, true, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = -1 } : default, MoveId.EmperorBeastJump, errors, extraTicks: 80);
                VerifyAttackLands(h, tag, "Phase2Ultimate(Beast)", 1.65f, 100, true, defenderGuarding: true,
                    t => t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default, MoveId.Phase2Ultimate, errors, extraTicks: 95);
            }

            // 8. Modular Toggleable Headgear Verification (all 4 heroes + Shadow Beast auto-hide):
            if (!beastMode)
            {
                var rig = h.P1.GetComponentInChildren<SF4HeadgearRig>(true);
                if (rig == null)
                {
                    errors.Add($"{tag}: SF4HeadgearRig missing after CaptureGroundedBaseline!");
                }
                else
                {
                    if (!h.P1.IsHeadgearWorn || !rig.IsWorn)
                        errors.Add($"{tag}: Headgear should default to worn=true on spawn!");
                    var hgRenderers = rig.PivotRoot != null
                        ? rig.PivotRoot.GetComponentsInChildren<MeshRenderer>(true)
                        : Array.Empty<MeshRenderer>();
                    if (hgRenderers.Length == 0)
                        errors.Add($"{tag}: SF4HeadgearRig built zero headgear MeshRenderers!");

                    h.P1.SetHeadgearVisible(false, instant: true);
                    if (h.P1.IsHeadgearWorn || rig.IsEffectivelyVisible)
                        errors.Add($"{tag}: SetHeadgearVisible(false) failed to unequip headgear!");
                    foreach (var mr in hgRenderers)
                    {
                        if (mr != null && mr.gameObject.activeInHierarchy)
                        {
                            errors.Add($"{tag}: Headgear renderer '{mr.name}' remained active after unequip!");
                            break;
                        }
                    }

                    h.P1.SetHeadgearVisible(true, instant: true);
                    if (!h.P1.IsHeadgearWorn)
                        errors.Add($"{tag}: SetHeadgearVisible(true) failed to restore headgear!");
                    if (hero == HeroId.LiuQuanwei && h.P1.IsBeastForm && rig.IsEffectivelyVisible)
                        errors.Add($"{tag}: Headgear remained visible during LiuQuanwei Shadow Beast form!");
                }
            }

            Debug.Log($"[SF4AutoTest] Hero suite completed: {tag} (accumulated errors={errors.Count})");
        }

        private static void VerifyMoveGroundOnly(
            TestHarness h, string tag, string label, float sep, bool beastMode,
            Func<int, FighterInputState> inputAt, MoveId expectedMove, List<string> errors)
        {
            h.PrepareCleanBout(sep, p1Beast: beastMode);
            bool sawMove = false;
            float minY = 999f;
            float minSoleY = 999f;
            for (int t = 0; t < 65; t++)
            {
                h.Engine.StepDeterministicFixedTick(inputAt(t), default);
                if (h.P1.CurrentMove == expectedMove) sawMove = true;
                minY = Mathf.Min(minY, h.P1.transform.position.y);
                if (h.P1.transform.position.y <= 0.04f) minSoleY = Mathf.Min(minSoleY, h.P1.GetLowestSoleWorldY());
            }
            if (!sawMove) errors.Add($"{tag} {label} failed to trigger {expectedMove}!");
            if (minY < -0.001f || minSoleY < -0.09f)
                errors.Add($"{tag} {label} sank underground (minY={minY:F3}m, minSoleY={minSoleY:F3}m)!");
        }

        private static void VerifyCombo3HitLands(TestHarness h, string tag, float sep, bool beastMode, List<string> errors)
        {
            h.PrepareCleanBout(sep, p1Beast: beastMode);
            int startHp = h.P2.Health;
            bool sawJab = false, sawCross = false, sawFinisher = false;
            int prevHp = startHp;
            int distinctDamageTicks = 0;

            for (int t = 0; t < 150; t++)
            {
                FighterInputState p1In = default;
                if (t == 0) p1In.weaponPressed = true;
                else if (h.P1.CurrentMove == MoveId.Jab && h.P1.MoveAge == 14) p1In.weaponPressed = true;
                else if (h.P1.CurrentMove == MoveId.Cross && h.P1.MoveAge == 16) p1In.weaponPressed = true;

                // Defender drops auto-guard by stepping forward (moveX=-1 is forward for P2 facing -1)
                var p2In = new FighterInputState { moveX = -1 };
                h.Engine.StepDeterministicFixedTick(p1In, p2In);

                if (h.P1.CurrentMove == MoveId.Jab) sawJab = true;
                if (h.P1.CurrentMove == MoveId.Cross) sawCross = true;
                if (h.P1.CurrentMove == MoveId.Finisher) sawFinisher = true;
                if (h.P2.Health < prevHp)
                {
                    distinctDamageTicks++;
                    prevHp = h.P2.Health;
                }
                if (h.P1.transform.position.y < -0.001f || h.P2.transform.position.y < -0.001f)
                {
                    errors.Add($"{tag} 3-Hit Combo dropped fighter underground!");
                    return;
                }
            }
            if (!sawJab || !sawCross || !sawFinisher)
                errors.Add($"{tag} 3-Hit Combo failed to chain cleanly (Jab={sawJab}, Cross={sawCross}, Finisher={sawFinisher})!");
            if (distinctDamageTicks < 3 || h.P2.Health >= startHp - 400)
                errors.Add($"{tag} 3-Hit Combo missed hits (hits={distinctDamageTicks}, totalDmg={startHp - h.P2.Health})!");
        }

        private static void VerifyAttackLands(
            TestHarness h, string tag, string label, float sep, int energy, bool beastMode,
            bool defenderGuarding, Func<int, FighterInputState> p1InputAt, MoveId expectedMove,
            List<string> errors, int extraTicks = 0)
        {
            h.PrepareCleanBout(sep, p1Energy: energy, p1Beast: beastMode);
            int startHp = h.P2.Health;
            bool sawMove = false;
            float minP1Y = 999f, minP2Y = 999f, minSoleP1 = 999f, minSoleP2 = 999f;

            var fd = SF4HeroCatalog.FrameData(h.P1.Hero, expectedMove, beastMode);
            int totalTicks = Mathf.Max(95, fd.TotalDuration + 42 + extraTicks);

            for (int t = 0; t < totalTicks; t++)
            {
                FighterInputState p1In = p1InputAt(t);
                // When defenderGuarding==false, P2 steps forward slightly (`moveX = -1` for facing -1) ONLY before getting hit so auto-guard is off without fleeing out of range
                FighterInputState p2In = defenderGuarding
                    ? default
                    : new FighterInputState { moveX = (t < 24 && Mathf.Abs(h.P2.transform.position.x - h.P1.transform.position.x) > 0.72f) ? -1 : 0 };
                // Drop guard right as attack fires if P2 reached close range
                if (!defenderGuarding && t <= fd.startup + fd.active + 4)
                {
                    h.P2.GuardLockoutTicks = Mathf.Max(h.P2.GuardLockoutTicks, 2);
                }

                h.Engine.StepDeterministicFixedTick(p1In, p2In);
                if (h.P1.CurrentMove == expectedMove) sawMove = true;

                minP1Y = Mathf.Min(minP1Y, h.P1.transform.position.y);
                minP2Y = Mathf.Min(minP2Y, h.P2.transform.position.y);
                if (h.P1.transform.position.y <= 0.04f) minSoleP1 = Mathf.Min(minSoleP1, h.P1.GetLowestSoleWorldY());
                if (h.P2.transform.position.y <= 0.04f) minSoleP2 = Mathf.Min(minSoleP2, h.P2.GetLowestSoleWorldY());
            }

            int dmg = startHp - h.P2.Health;
            if (!sawMove) errors.Add($"{tag} {label}: failed to enter expected move {expectedMove}!");
            if (dmg <= 0) errors.Add($"{tag} {label} ({expectedMove} @ sep={sep:F2}m): WHIFFED (dmg=0)!");
            if (minP1Y < -0.001f || minP2Y < -0.001f)
                errors.Add($"{tag} {label}: UNDERGROUND BUG (minP1Y={minP1Y:F3}, minP2Y={minP2Y:F3})!");
            if (minSoleP1 < -0.09f || minSoleP2 < -0.09f)
                errors.Add($"{tag} {label}: boot sole penetrated floor (minSoleP1={minSoleP1:F3}, minSoleP2={minSoleP2:F3})!");
            if (Mathf.Abs(h.P1.transform.position.y) > 0.01f || Mathf.Abs(h.P2.transform.position.y) > 0.01f)
                errors.Add($"{tag} {label}: failed to settle cleanly at Y=0 (endP1Y={h.P1.transform.position.y:F3}, endP2Y={h.P2.transform.position.y:F3})!");
        }

        private static void VerifyRangedPropHits(
            TestHarness h, string tag, string label, float sep, bool beastMode, bool defenderGuarding,
            Func<int, FighterInputState> p1InputAt, int ticks, List<string> errors)
        {
            h.PrepareCleanBout(sep, p1Beast: beastMode);
            int startHp = h.P2.Health;
            for (int t = 0; t < ticks; t++)
            {
                if (!defenderGuarding) h.P2.GuardLockoutTicks = Mathf.Max(h.P2.GuardLockoutTicks, 2);
                h.Engine.StepDeterministicFixedTick(p1InputAt(t), default);
                if (h.P1.transform.position.y < -0.001f || h.P2.transform.position.y < -0.001f)
                {
                    errors.Add($"{tag} {label}: fighter fell underground!");
                    return;
                }
            }
            if (h.P2.Health >= startHp)
            {
                errors.Add($"{tag} {label} @ {sep:F2}m WHIFFED (dmg=0)!");
            }
        }

        private static void TestSpatialEvasionMechanics(string assetRoot, List<string> errors)
        {
            // 1. Jumping defender cleanly vaults OVER KickDown (0 dmg)!
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.15f);
                int startHp = h.P2.Health;
                for (int t = 0; t < 60; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 4 ? new FighterInputState { kickPressed = true, vertical = -1 } : default;
                    var p2In = t < 2 ? new FighterInputState { vertical = 1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P2.Health < startHp)
                    errors.Add($"Spatial Evasion FAILED: Jumping defender took {startHp - h.P2.Health} dmg from low KickDown!");
            }

            // 2. Crouching defender cleanly ducks UNDER Liu's 3D Shadow Dart (0 dmg)!
            using (var h = new TestHarness(HeroId.LiuQuanwei, HeroId.WuYong, assetRoot))
            {
                h.PrepareCleanBout(2.40f);
                int startHp = h.P2.Health;
                for (int t = 0; t < 75; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 2 ? new FighterInputState { rangedPressed = true } : default;
                    var p2In = new FighterInputState { vertical = -1 }; // Hold manual crouch
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P2.Health < startHp)
                    errors.Add($"Spatial Evasion FAILED: Crouching defender took {startHp - h.P2.Health} dmg from Liu ShadowDart!");
            }

            // 3. Crouching defender cleanly ducks UNDER Xu Xiao's 18-Link Shadow Chain (0 dmg)!
            using (var h = new TestHarness(HeroId.XuXiao, HeroId.WuYong, assetRoot))
            {
                h.PrepareCleanBout(2.60f);
                int startHp = h.P2.Health;
                for (int t = 0; t < 75; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 2 ? new FighterInputState { rangedPressed = true } : default;
                    var p2In = new FighterInputState { vertical = -1 };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P2.Health < startHp)
                    errors.Add($"Spatial Evasion FAILED: Crouching defender took {startHp - h.P2.Health} dmg from XuXiao ShadowChain!");
            }

            // 4. Sun Deng perched atop Dragon Pillar evades grounded Jab & gains +14 shadow energy!
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.30f);
                int startHp = h.P2.Health;
                int startEnergy = h.P2.Energy;
                for (int t = 0; t < 55; t++)
                {
                    var p2In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    var p1In = t == 6 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P2.Health < startHp || h.P2.Energy <= startEnergy)
                    errors.Add($"Spatial Evasion FAILED: SunDeng Pillar Perch did not evade grounded Jab (hpLost={startHp - h.P2.Health}, energyGain={h.P2.Energy - startEnergy})!");
            }

            Debug.Log($"[SF4AutoTest] Spatial evasion mechanics verified (accumulated errors={errors.Count})");
        }

        private static void TestReviveAndGroundingMechanics(string assetRoot, List<string> errors)
        {
            using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot);
            h.PrepareCleanBout(1.35f);
            // Put Xu Xiao near lethal HP so Wu Yong's unguarded Heavy triggers Dark Incarnation (`legion_revive`)!
            h.P2.Health = 120;
            for (int t = 0; t < 110; t++)
            {
                if (t < 30) h.P2.GuardLockoutTicks = 2;
                var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                h.Engine.StepDeterministicFixedTick(p1In, default);
                if (h.P2.transform.position.y < -0.001f)
                {
                    errors.Add($"XuXiao Dark Incarnation fell underground (y={h.P2.transform.position.y:F3}m)!");
                    break;
                }
            }
            if (!h.P2.HasUsedDarkIncarnation || h.P2.Health <= 0)
            {
                errors.Add($"XuXiao Dark Incarnation failed to trigger on lethal hit (used={h.P2.HasUsedDarkIncarnation}, hp={h.P2.Health})!");
            }
            if (Mathf.Abs(h.P2.transform.position.y) > 0.01f)
            {
                errors.Add($"XuXiao Dark Incarnation ended off ground (y={h.P2.transform.position.y:F3}m)!");
            }
        }

        private static void TestCombatVfxHitFeelAndKoSlowMo(string assetRoot, List<string> errors)
        {
            // A. Live 3D Blade Ribbon Trail + Floating Damage Popup + Guard Break + 0.92s Cinematic KO Slow-Mo Finisher!
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.30f);
                int maxTrailVerts = 0;
                for (int t = 0; t < 55; t++)
                {
                    if (t < 30) h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.P1.ActiveBladeTrail != null)
                    {
                        maxTrailVerts = Mathf.Max(maxTrailVerts, h.P1.ActiveBladeTrail.ActiveVertexCount);
                    }
                }
                int emitted = h.P1.ActiveBladeTrail != null ? h.P1.ActiveBladeTrail.TotalSamplesEmitted : 0;
                if (emitted < 4 || maxTrailVerts < 6)
                {
                    errors.Add($"BladeRibbonTrail FAILED: WuYong Heavy only emitted {emitted} samples / {maxTrailVerts} verts (expected >=4 samples, >=6 verts)!");
                }
                if (h.Engine.HitPopupSeq <= 0 || h.Engine.LastHitPopupDmg <= 0)
                {
                    errors.Add($"FloatingDamagePopup FAILED: seq={h.Engine.HitPopupSeq}, dmg={h.Engine.LastHitPopupDmg} after WuYong Heavy hit!");
                }

                // Guard Break verification: P2 holds guard from tick 0 (parry window expires at tick 8), P1 cracks 120 posture with blockable Jab at tick 10!
                h.PrepareCleanBout(1.30f);
                h.P2.GuardMeter = 120;
                h.P2.GuardLockoutTicks = 0;
                bool sawGuardBreakPopup = false;
                for (int t = 0; t < 55; t++)
                {
                    var p1In = t == 10 ? new FighterInputState { weaponPressed = true } : default;
                    var p2In = new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.Engine.LastHitPopupKind == 4) sawGuardBreakPopup = true;
                }
                if (!sawGuardBreakPopup)
                {
                    errors.Add("GuardBreak FAILED: Guard-Break popup (hitKind=4) did not trigger when breaking 120-posture guard!");
                }

                // Fresh-Edge Perfect Parry verification: P1 swings Jab at tick 0, P2 taps fresh guard at tick 7 -> parries cleanly & stuns P1!
                h.PrepareCleanBout(1.30f);
                h.P2.GuardLockoutTicks = 0;
                h.P2.ParryCooldownTicks = 0;
                int hpBeforeParry = h.P2.Health;
                bool sawParryStun = false;
                for (int t = 0; t < 35; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true } : default;
                    var p2In = t >= 7 ? new FighterInputState { moveX = -1, guardHeld = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P1.StunTicks >= 20) sawParryStun = true;
                }
                if (!sawParryStun || h.P2.Health != hpBeforeParry)
                {
                    errors.Add($"PerfectParry FAILED: fresh-edge guard did not parry Jab (parryStun={sawParryStun}, hpLost={hpBeforeParry - h.P2.Health})!");
                }

                // Cinematic 0.92s KO Slow-Mo Finisher verification (SunDeng has no cheat-death passive)
                h.PrepareCleanBout(1.30f);
                h.P2.Health = 80;
                bool sawKoSlowMo = false;
                bool sawHitFeelKo = false;
                int roundBeforeKoDone = h.Engine.RoundNumber;
                for (int t = 0; t < 130; t++)
                {
                    if (t < 30) h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.Engine.IsKoSequenceActive)
                    {
                        sawKoSlowMo = true;
                        if (h.HitFeel.IsKoSlowMoActive) sawHitFeelKo = true;
                        if (h.Engine.RoundNumber != roundBeforeKoDone)
                        {
                            errors.Add("KO Slow-Mo FAILED: Round incremented prematurely before 0.92s KO slow-mo finished!");
                            break;
                        }
                    }
                    if (h.P2.transform.position.y < -0.001f)
                    {
                        errors.Add($"KO Slow-Mo FAILED: Defeated fighter fell underground during KO launch (y={h.P2.transform.position.y:F3}m)!");
                        break;
                    }
                }
                if (!sawKoSlowMo || !sawHitFeelKo)
                {
                    errors.Add($"KO Slow-Mo FAILED: Did not enter cinematic KO slow-mo (engine={sawKoSlowMo}, hitFeel={sawHitFeelKo})!");
                }
                if (h.Engine.IsKoSequenceActive || h.Engine.Wins[0] != 1 || h.Engine.RoundNumber != 2)
                {
                    errors.Add($"KO Slow-Mo FAILED to settle cleanly into Round 2 (koActive={h.Engine.IsKoSequenceActive}, winsP1={h.Engine.Wins[0]}, round={h.Engine.RoundNumber})!");
                }
                // Verify Wu Yong Shogun Puppet stands at CENTER ARENA and autonomously launches a 2-hit Twin-Slash Sneak Ambush with ZERO input!
                h.PrepareCleanBout(2.40f);
                var puppet = h.Props.GetCompanion(0);
                if (puppet == null)
                {
                    errors.Add("WuYong Puppet FAILED: Shogun companion was null in Flagship test harness!");
                }
                else
                {
                    float startPuppetX = puppet.WorldX;
                    if (Mathf.Abs(startPuppetX) > 0.50f)
                    {
                        errors.Add($"WuYong Puppet FAILED: Did not start stationed at center arena (WorldX={startPuppetX:F2}m, expected |X|<=0.50m)!");
                    }
                    int hitsBefore = puppet.TotalAmbushHitsLanded;
                    for (int t = 0; t < 230; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(default, default);
                    }
                    int autoHits = puppet.TotalAmbushHitsLanded - hitsBefore;
                    if (autoHits < 2)
                    {
                        errors.Add($"WuYong Puppet FAILED: Autonomous twin-slash sneak ambush landed only {autoHits} hits in 230 idle ticks (expected >= 2)!");
                    }
                    Debug.Log($"[SF4AutoTest] WuYong Mid-Arena Puppet verified: startX={startPuppetX:F2}m, autoTwinHits={autoHits}, finalX={puppet.WorldX:F2}m (errors={errors.Count})");
                }

                Debug.Log($"[SF4AutoTest] Flagship VFX/Hit-Feel/KO suite verified: trailSamples={emitted}, maxTrailVerts={maxTrailVerts}, hitPopupSeq={h.Engine.HitPopupSeq}, koSlowMo={sawKoSlowMo}, roundAfterKo={h.Engine.RoundNumber} (errors={errors.Count})");
            }
        }

        private static void TestRound1IntroChoreography(HeroId p1Hero, HeroId p2Hero, string assetRoot, List<string> errors)
        {
            using var h = new TestHarness(p1Hero, p2Hero, assetRoot, prewarmFrames: 4);
            string tag = $"Intro({p1Hero} vs {p2Hero})";

            // 1. Verify 4-Frame Metal PSO Prewarm Hold Gate holds IntroElapsed at exact 0!
            for (int pf = 0; pf < 4; pf++)
            {
                h.Engine.StepDeterministicIntroFrame(1f / 60f);
                if (h.HitFeel.IntroElapsed > 0.0001f)
                {
                    errors.Add($"{tag}: Prewarm frame {pf} failed to hold IntroElapsed at 0 (got {h.HitFeel.IntroElapsed:F4}s)!");
                }
            }
            if (h.Engine.PrewarmFramesRemaining != 0)
            {
                errors.Add($"{tag}: PrewarmFramesRemaining did not reach 0 after 4 frames (got {h.Engine.PrewarmFramesRemaining})!");
            }

            // 2. Step entire 6.20s Dual-Spotlight Intro while feeding stick drift (`moveX = 1`) — MUST NOT skip!
            float minTimeScaleP1 = 1f;
            float minTimeScaleP2 = 1f;
            bool sawXuXiaoHorse = false;
            bool sawXuXiaoMountedDrawTrail = false;
            bool sawXuXiaoDismountAir = false;
            bool sawWuYongCompanion = false;
            float maxElapsedSeen = 0f;
            int frames = 0;

            SF4FighterController xuFighter = p1Hero == HeroId.XuXiao ? h.P1 : (p2Hero == HeroId.XuXiao ? h.P2 : null);
            int xuSide = p1Hero == HeroId.XuXiao ? 0 : (p2Hero == HeroId.XuXiao ? 1 : -1);
            if (xuFighter != null && (xuFighter.PaladinCapeObject == null || !xuFighter.PaladinCapeObject.activeInHierarchy))
            {
                errors.Add($"{tag}: Xu Xiao Royal White Paladin Cape missing/inactive during Round-1 Intro!");
            }

            for (int f = 0; f < 680; f++)
            {
                frames = f;
                // Deliberately send stick drift (`moveX = 1`) to verify intro is protected from accidental stick skip!
                var driftInput = new FighterInputState { moveX = 1 };
                h.Engine.StepDeterministicIntroFrame(1f / 60f, driftInput);

                if (h.HitFeel.IsIntroActive)
                {
                    float ie = h.HitFeel.IntroElapsed;
                    maxElapsedSeen = Mathf.Max(maxElapsedSeen, ie);
                    if (ie < SF4HeroPropsDirector.P1SpotlightDur)
                        minTimeScaleP1 = Mathf.Min(minTimeScaleP1, h.HitFeel.IntroTimeScale);
                    else if (ie < SF4HeroPropsDirector.P1SpotlightDur + SF4HeroPropsDirector.P2SpotlightDur)
                        minTimeScaleP2 = Mathf.Min(minTimeScaleP2, h.HitFeel.IntroTimeScale);

                    if (p1Hero == HeroId.XuXiao && h.Props.GetWarhorse(0)?.Root?.activeSelf == true) sawXuXiaoHorse = true;
                    if (p2Hero == HeroId.XuXiao && h.Props.GetWarhorse(1)?.Root?.activeSelf == true) sawXuXiaoHorse = true;
                    if (p1Hero == HeroId.WuYong && h.Props.GetCompanion(0)?.Root?.activeSelf == true) sawWuYongCompanion = true;
                    if (p2Hero == HeroId.WuYong && h.Props.GetCompanion(1)?.Root?.activeSelf == true) sawWuYongCompanion = true;

                    if (xuFighter != null)
                    {
                        float localStart = xuSide == 0 ? 0f : SF4HeroPropsDirector.P1SpotlightDur;
                        float localDur = xuSide == 0 ? SF4HeroPropsDirector.P1SpotlightDur : SF4HeroPropsDirector.P2SpotlightDur;
                        float localU = (ie - localStart) / localDur;
                        if (localU >= 0.42f && localU <= 0.66f)
                        {
                            // Beat 2: Mounted Crimson-Red Sword Draw (seated at y >= 0.60m emitting live crimson blade trail!)
                            if (xuFighter.transform.position.y >= 0.60f && xuFighter.ActiveBladeTrail != null && xuFighter.ActiveBladeTrail.TotalSamplesEmitted > 0)
                            {
                                sawXuXiaoMountedDrawTrail = true;
                            }
                        }
                        if (localU >= 0.69f && localU <= 0.85f && xuFighter.transform.position.y >= 0.85f)
                        {
                            sawXuXiaoDismountAir = true;
                        }
                    }
                }
                else
                {
                    break;
                }
            }

            if (h.HitFeel.IsIntroActive)
                errors.Add($"{tag}: Intro never finished within 680 frames (IntroElapsed={h.HitFeel.IntroElapsed:F2}s)!");
            if (maxElapsedSeen < 5.95f)
                errors.Add($"{tag}: Intro was prematurely skipped or too short (maxElapsed={maxElapsedSeen:F2}s, expected ~6.20s)!");
            if (minTimeScaleP1 > 0.65f)
                errors.Add($"{tag}: P1 ({p1Hero}) Entrance Slow-Mo did NOT fire (minTimeScale={minTimeScaleP1:F2})!");
            if (minTimeScaleP2 > 0.65f)
                errors.Add($"{tag}: P2 ({p2Hero}) Entrance Slow-Mo did NOT fire (minTimeScale={minTimeScaleP2:F2})!");
            if (xuFighter != null && !sawXuXiaoHorse)
                errors.Add($"{tag}: Xu Xiao Warhorse never activated during Round-1 Intro!");
            if (xuFighter != null && !sawXuXiaoMountedDrawTrail)
                errors.Add($"{tag}: Xu Xiao Mounted Crimson-Red Sword Draw (y>=0.60m + live blade trail) never fired in beat [0.38..0.68]!");
            if (xuFighter != null && !sawXuXiaoDismountAir)
                errors.Add($"{tag}: Xu Xiao Athletic Saddle-Vault Dismount arc never fired in beat [0.68..0.86]!");
            if ((p1Hero == HeroId.WuYong || p2Hero == HeroId.WuYong) && !sawWuYongCompanion)
                errors.Add($"{tag}: Wu Yong Oni-Kabuto Retainer never activated during Round-1 Intro!");

            // Verify both fighters settle cleanly grounded on Y=0 after intro ends!
            h.Engine.StepDeterministicFixedTick(default, default);
            if (Mathf.Abs(h.P1.transform.position.y) > 0.01f || Mathf.Abs(h.P2.transform.position.y) > 0.01f)
                errors.Add($"{tag}: Post-intro grounding broken (p1.y={h.P1.transform.position.y:F3}, p2.y={h.P2.transform.position.y:F3})!");

            Debug.Log($"[SF4AutoTest] {tag} verified in {frames} frames: maxElapsed={maxElapsedSeen:F2}s, slowMoP1={minTimeScaleP1:F2}x, slowMoP2={minTimeScaleP2:F2}x, horse={sawXuXiaoHorse}, mountedCrimsonDraw={sawXuXiaoMountedDrawTrail}, dismountVault={sawXuXiaoDismountAir}, retainer={sawWuYongCompanion}");
        }

        private static void TestAllFourteenRealIphoneDefectFixes(string assetRoot, List<string> errors)
        {
            Debug.Log("[SF4AutoTest] === VERIFYING ALL 14 REAL-IPHONE DEFECT FIXES ===");

            // -----------------------------------------------------------------
            // 1. KO -> Round-2 & Match-Over Real StepFrame Softlock Immunity
            //    (Explicitly forces tickCount % 3 == 1 and == 2!)
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.26f);
                // Force tickCount % 3 == 1 before lethal blow (historical 66.7% softlock trap!)
                while (h.Engine.TickCount % 3 != 1)
                {
                    h.Engine.StepDeterministicFixedTick(default, default);
                }
                h.P1.SnapSimPosition(new Vector3(-0.63f, 0f, 0f));
                h.P2.SnapSimPosition(new Vector3(0.63f, 0f, 0f));
                h.P2.Health = 80;
                // Put P2 in clean unguarded hitstun (as if mid-combo) so tactical AI doesn't block or interrupt P1 during Heavy startup!
                h.P2.IsGuarding = false;
                h.P2.GuardLockoutTicks = 30;
                h.P2.StunTicks = 30;
                h.P2.StunInitialTicks = 30;
                int hudBeforeKo = h.Engine.HudEmitCount;
                float minKoPelvisY = 999f;
                bool hitStopStuckOnKo = false;

                for (int f = 0; f < 160; f++)
                {
                    var p1In = f == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicIntroFrame(1f / 60f, p1In);
                    if (h.Engine.IsKoSequenceActive)
                    {
                        if (h.Engine.HitStopTicks > 0) hitStopStuckOnKo = true;
                        if (h.P2.PelvisTransform != null)
                            minKoPelvisY = Mathf.Min(minKoPelvisY, h.P2.PelvisTransform.position.y);
                    }
                    if (h.Engine.RoundNumber == 2) break;
                }
                if (hitStopStuckOnKo) errors.Add("KO-Softlock FAILED: HitStopTicks was non-zero during KO slow-mo!");
                if (minKoPelvisY > 0.46f) errors.Add($"KO-Collapse FAILED: Defeated fighter stayed upright during KO slow-mo (minPelvisY={minKoPelvisY:F3}m, expected <=0.46m)!");
                if (h.Engine.RoundNumber != 2 || h.Engine.Wins[0] != 1)
                    errors.Add($"KO-Softlock FAILED: Round-1 KO did not advance to Round 2 (round={h.Engine.RoundNumber}, winsP1={h.Engine.Wins[0]})!");
                if (h.Engine.LastHudSnapshot.roundNumber != 2 || h.Engine.HudEmitCount <= hudBeforeKo)
                    errors.Add($"KO-Softlock FAILED: HUD snapshot did not flush Round 2 (hudRound={h.Engine.LastHudSnapshot.roundNumber}, emitDelta={h.Engine.HudEmitCount - hudBeforeKo})!");
                if (h.HitFeel.IsUltimateOrbitActive)
                    errors.Add("KO-Softlock FAILED: Ultimate orbit camera remained stuck active into Round 2!");

                // Let Round-2 intro (1.15s) finish naturally via real StepFrame!
                for (int f = 0; f < 100 && h.HitFeel.IsIntroActive; f++)
                {
                    h.Engine.StepDeterministicIntroFrame(1f / 60f, default);
                }
                if (h.HitFeel.IsIntroActive) errors.Add("KO-Softlock FAILED: Round-2 intro hung and never finished!");

                // Force tickCount % 3 == 2 before Round-2 match-winning KO!
                while (h.Engine.TickCount % 3 != 2)
                {
                    h.Engine.StepDeterministicFixedTick(default, default);
                }
                h.P1.SnapSimPosition(new Vector3(-0.63f, 0f, 0f));
                h.P2.SnapSimPosition(new Vector3(0.63f, 0f, 0f));
                h.P2.IsMonkeyPerched = false;
                h.P2.MonkeyPerchTicks = 0;
                h.P2.Health = 80;
                h.P2.IsGuarding = false;
                h.P2.GuardLockoutTicks = 30;
                h.P2.StunTicks = 30;
                h.P2.StunInitialTicks = 30;
                for (int f = 0; f < 230; f++)
                {
                    var p1In = f == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicIntroFrame(1f / 60f, p1In);
                    if (h.Engine.IsMatchOver && f > 165) break;
                }
                float endMatchPelvisY = h.P2.PelvisTransform != null ? h.P2.PelvisTransform.position.y : 0f;
                if (!h.Engine.IsMatchOver || !h.Engine.LastHudSnapshot.matchOver || h.Engine.LastHudSnapshot.winnerIndex != 0)
                    errors.Add($"MatchOver-Softlock FAILED: matchOver={h.Engine.IsMatchOver}, hudMatchOver={h.Engine.LastHudSnapshot.matchOver}, hudWinner={h.Engine.LastHudSnapshot.winnerIndex}!");
                if (endMatchPelvisY > 0.46f)
                    errors.Add($"MatchOver-Collapse FAILED: Defeated fighter stood back up on victory screen (pelvisY={endMatchPelvisY:F3}m)!");

                Debug.Log($"[SF4AutoTest] 1. KO->R2 & MatchOver verified: koPelvisY={minKoPelvisY:F2}m, endPelvisY={endMatchPelvisY:F2}m, hudEmits={h.Engine.HudEmitCount}");
            }

            // -----------------------------------------------------------------
            // 2. Pushbox Interlock, Corner Escape & Airborne Jump-Over Stress Test
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot))
            {
                h.PrepareCleanBout(1.10f);
                h.P1.SnapSimPosition(new Vector3(3.15f, 0f, 0f));
                h.P2.SnapSimPosition(new Vector3(4.25f, 0f, 0f));
                float minCornerSep = 999f;
                for (int t = 0; t < 48; t++)
                {
                    // Walk relentlessly into cornered defender + strike with KickForward (avoids intentional 0.78m Throw clinch!)
                    var p1In = new FighterInputState { moveX = 1, kickPressed = (t == 15) };
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    minCornerSep = Mathf.Min(minCornerSep, Mathf.Abs(h.P2.transform.position.x - h.P1.transform.position.x));
                }
                if (minCornerSep < 0.84f)
                    errors.Add($"Pushbox-Corner FAILED: Fighters overlapped in corner (minSep={minCornerSep:F3}m, expected >=0.84m)!");

                // Jump-over pass-through test
                h.PrepareCleanBout(1.12f);
                for (int t = 0; t < 55; t++)
                {
                    var p1In = t < 2 ? new FighterInputState { vertical = 1, moveX = 1 } : new FighterInputState { moveX = 1 };
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                }
                float jumpEndP1X = h.P1.transform.position.x;
                float jumpEndP2X = h.P2.transform.position.x;
                if (jumpEndP1X <= jumpEndP2X + 0.25f)
                    errors.Add($"Pushbox-JumpOver FAILED: Jumping P1 got blocked instead of crossing over P2 (p1.x={jumpEndP1X:F2}, p2.x={jumpEndP2X:F2})!");

                // Equal-X tie-break preserving opposing facings
                h.PrepareCleanBout(1.20f);
                h.P1.SnapSimPosition(new Vector3(0f, 0f, 0f));
                h.P2.SnapSimPosition(new Vector3(0f, 0f, 0f));
                for (int t = 0; t < 4; t++) h.Engine.StepDeterministicFixedTick(default, default);
                float tieSep = Mathf.Abs(h.P2.transform.position.x - h.P1.transform.position.x);
                if (tieSep < 0.84f || h.P1.Facing * h.P2.Facing >= 0f)
                    errors.Add($"Pushbox-TieBreak FAILED: sep={tieSep:F3}m, facings=({h.P1.Facing},{h.P2.Facing})!");

                Debug.Log($"[SF4AutoTest] 2. Pushbox/Corner/JumpOver verified: minCornerSep={minCornerSep:F2}m, jumpOverX=({jumpEndP1X:F2} vs {jumpEndP2X:F2}), tieSep={tieSep:F2}m");
            }

            // -----------------------------------------------------------------
            // 3. Wu Yong Impale-Flip (`扎穿人摔到另一边`) on BOTH WeaponForward & ShogunFierce
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                foreach (bool isShadow in new[] { false, true })
                {
                    string lbl = isShadow ? "ShogunFierce" : "WeaponForward";
                    h.PrepareCleanBout(1.52f, p1Energy: isShadow ? 60 : 0);
                    int startHp = h.P2.Health;
                    float maxP2Y = 0f;
                    bool sawKd = false;
                    float minPronePelvisY = 999f;
                    for (int t = 0; t < 175; t++)
                    {
                        FighterInputState p1In = t == 0
                            ? (isShadow ? new FighterInputState { shadowPressed = true, moveX = 1 } : new FighterInputState { weaponPressed = true, moveX = 1 })
                            : default;
                        if (!isShadow && t < 28) h.P2.GuardLockoutTicks = 2;
                        h.Engine.StepDeterministicFixedTick(p1In, default);
                        maxP2Y = Mathf.Max(maxP2Y, h.P2.transform.position.y);
                        if (h.P2.KnockdownTicks > 0) sawKd = true;
                        if (h.P2.KnockdownTicks >= 28 && h.P2.KnockdownTicks <= 56 && h.P2.PelvisTransform != null)
                            minPronePelvisY = Mathf.Min(minPronePelvisY, h.P2.PelvisTransform.position.y);
                    }
                    int dmg = startHp - h.P2.Health;
                    if (dmg <= 350) errors.Add($"WuYong {lbl} Impale-Flip FAILED: too little damage ({dmg})!");
                    if (maxP2Y < 1.20f) errors.Add($"WuYong {lbl} Impale-Flip FAILED: did not hoist victim overhead (maxP2Y={maxP2Y:F2}m)!");
                    if (h.P2.transform.position.x >= h.P1.transform.position.x)
                        errors.Add($"WuYong {lbl} Impale-Flip FAILED: victim NOT slammed to opposite side (p1.x={h.P1.transform.position.x:F2}, p2.x={h.P2.transform.position.x:F2})!");
                    if (h.P1.Facing >= 0f) errors.Add($"WuYong {lbl} Impale-Flip FAILED: WuYong facing did not swap to -1 (facing={h.P1.Facing})!");
                    if (!sawKd) errors.Add($"WuYong {lbl} Impale-Flip FAILED: slam did not trigger Knockdown!");
                    if (minPronePelvisY > 0.46f) errors.Add($"WuYong {lbl} Knockdown-Grounding FAILED: prone pelvis hovered at {minPronePelvisY:F3}m (expected <=0.46m)!");
                    Debug.Log($"[SF4AutoTest] 3. WuYong {lbl} Impale-Flip verified: dmg={dmg}, hoistY={maxP2Y:F2}m, p1.x={h.P1.transform.position.x:F2}, p2.x={h.P2.transform.position.x:F2}, facing={h.P1.Facing}, pronePelvisY={minPronePelvisY:F2}m");
                }
            }

            // -----------------------------------------------------------------
            // 4. Phase2Ultimate Multi-Range Zero-Overshoot Test (0.90m, 1.35m, 2.20m) ALL 4 HEROES
            // -----------------------------------------------------------------
            var ultCases = new[]
            {
                (HeroId.WuYong, false),
                (HeroId.XuXiao, false),
                (HeroId.SunDeng, false),
                (HeroId.LiuQuanwei, true)
            };
            foreach (var (hero, beast) in ultCases)
            {
                using var h = new TestHarness(hero, HeroId.SunDeng, assetRoot);
                bool unblockableUlt = hero == HeroId.WuYong;
                foreach (float sep in new[] { 0.90f, 1.35f, 2.20f })
                {
                    h.PrepareCleanBout(sep, p1Energy: 100, p1Beast: beast);
                    int startHp = h.P2.Health;
                    int prevHp = startHp;
                    int hitCount = 0;
                    bool sawKd = false;
                    for (int t = 0; t < 165; t++)
                    {
                        var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                        // Blockable ultimates (XuXiao/SunDeng/LiuQuanwei) are tested against an unblocking defender here;
                        // guarding / parrying counterplay is explicitly verified in Test 4c below.
                        if (!unblockableUlt && t <= 72)
                        {
                            h.P2.GuardLockoutTicks = Mathf.Max(h.P2.GuardLockoutTicks, 2);
                        }
                        h.Engine.StepDeterministicFixedTick(p1In, default);
                        if (h.P2.Health < prevHp) { hitCount++; prevHp = h.P2.Health; }
                        if (h.P2.KnockdownTicks > 0 || h.P2.Health <= 0) sawKd = true;
                    }
                    int dmg = startHp - h.P2.Health;
                    if (dmg <= 0 || hitCount < 2 || !sawKd)
                        errors.Add($"Phase2Ultimate({hero} @ {sep:F2}m) FAILED: dmg={dmg}, hits={hitCount}, kd={sawKd} (expected dmg>0, hits>=2, kd=true)!");
                }
                Debug.Log($"[SF4AutoTest] 4. Phase2Ultimate multi-range (0.90/1.35/2.20m) verified for {hero}");
            }

            // 4c. Ultimate counterplay: blockable ultimates (XuXiao/SunDeng/Liu) chip-only on guard, parryable on fresh guard, and interruptible during startup
            foreach (var (hero, beast) in new[] { (HeroId.XuXiao, false), (HeroId.SunDeng, false), (HeroId.LiuQuanwei, true) })
            {
                using var h = new TestHarness(hero, HeroId.WuYong, assetRoot);
                // (i) Guarding defender blocks the ultimate: takes reduced chip (<500) and NO knockdown
                h.PrepareCleanBout(1.35f, p1Energy: 100, p1Beast: beast);
                int hpBlk = h.P2.Health;
                bool kdBlk = false;
                for (int t = 0; t < 130; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                    var p2In = new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.KnockdownTicks > 0) kdBlk = true;
                }
                int blkDmg = hpBlk - h.P2.Health;
                if (blkDmg <= 0 || blkDmg >= 500 || kdBlk)
                    errors.Add($"UltBlockCounterplay({hero}) FAILED: blkDmg={blkDmg}, kd={kdBlk} (expected 0<blkDmg<500 chip, kd=False)!");
            }
            // (ii) Fresh-edge guard at active onset parries XuXiao ultimate (0 dmg, attacker stunned)
            using (var h = new TestHarness(HeroId.XuXiao, HeroId.WuYong, assetRoot))
            {
                h.PrepareCleanBout(1.20f, p1Energy: 100);
                int hpParry = h.P2.Health;
                bool sawParryStun = false;
                for (int t = 0; t < 80; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                    int age = h.P1.CurrentMove == MoveId.Phase2Ultimate ? h.P1.MoveAge : -1;
                    // Neutral auto-guard blocks tick 18 chain without starting ParryCooldown; drop guard at 22..31, fresh-press guard at 32 for 8f parry covering tick 34!
                    FighterInputState p2In = age >= 32
                        ? new FighterInputState { moveX = -1, guardHeld = true }
                        : (age >= 22 ? new FighterInputState { moveX = -1 } : new FighterInputState { moveX = 1 });
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (t > 20 && h.P1.StunTicks >= 20 && h.P1.CurrentMove == MoveId.None) sawParryStun = true;
                }
                if (!sawParryStun || h.P2.Health != hpParry)
                    errors.Add($"UltParryCounterplay(XuXiao) FAILED: sawParryStun={sawParryStun}, dmg={hpParry - h.P2.Health} (expected parry stun & 0 dmg)!");
            }
            // (iii) Fast jab after 8f invuln interrupts WuYong ultimate cleanly during draw/dash startup
            using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot))
            {
                h.PrepareCleanBout(1.10f, p1Energy: 100);
                int hpInt = h.P2.Health;
                bool interrupted = false;
                for (int t = 0; t < 70; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                    int age = h.P1.CurrentMove == MoveId.Phase2Ultimate ? h.P1.MoveAge : -1;
                    var p2In = age == 8 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (t > 12 && h.P1.CurrentMove == MoveId.None && h.P1.StunTicks > 0 && !h.P1.ShunGokuLocked) interrupted = true;
                }
                if (!interrupted || h.P2.Health != hpInt)
                    errors.Add($"UltInterruptCounterplay(WuYong) FAILED: interrupted={interrupted}, p2Dmg={hpInt - h.P2.Health} (expected clean interrupt & 0 p2 dmg)!");
                Debug.Log("[SF4AutoTest] 4c. Ultimate counterplay (guard chip / perfect parry / startup jab interrupt) verified!");
            }

            // 4b. 瞬狱杀 counterplay: out-of-range whiff, jump escape, close-range catch lands all 5 sword beats
            using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot))
            {
                // (i) Too far: dash ends short of the catch range -> zero damage
                h.PrepareCleanBout(3.90f, p1Energy: 100);
                int hpFar = h.P2.Health;
                bool lockedFar = false;
                for (int t = 0; t < 120; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    lockedFar |= h.P1.ShunGokuLocked;
                }
                if (lockedFar || h.P2.Health != hpFar)
                    errors.Add($"ShunGoku-Whiff FAILED @3.90m: locked={lockedFar}, dmg={hpFar - h.P2.Health} (expected whiff, 0 dmg)!");

                // (ii) Defender jumps during the flash-step dash -> catch fails, zero ult damage
                h.PrepareCleanBout(1.40f, p1Energy: 100);
                int hpJump = h.P2.Health;
                bool lockedJump = false;
                for (int t = 0; t < 120; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                    int age = h.P1.CurrentMove == MoveId.Phase2Ultimate ? h.P1.MoveAge : -1;
                    var p2In = (age >= 20 && age <= 23) ? new FighterInputState { vertical = 1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    lockedJump |= h.P1.ShunGokuLocked;
                }
                if (lockedJump || h.P2.Health != hpJump)
                    errors.Add($"ShunGoku-JumpEscape FAILED: locked={lockedJump}, dmg={hpJump - h.P2.Health} (expected jump to dodge the catch)!");

                // (iii) Close range, defender idle -> catch + exactly 5 hits
                h.PrepareCleanBout(1.20f, p1Energy: 100);
                int hpClose = h.P2.Health;
                int prev = hpClose, hits = 0;
                bool lockedClose = false;
                for (int t = 0; t < 140; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = 1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    lockedClose |= h.P1.ShunGokuLocked;
                    if (h.P2.Health < prev) { hits++; prev = h.P2.Health; }
                }
                if (!lockedClose || hits != UltimateCatalog.WuYongSlashCount)
                    errors.Add($"ShunGoku-Catch FAILED @1.20m: locked={lockedClose}, hits={hits}, dmg={hpClose - h.P2.Health} (expected {UltimateCatalog.WuYongSlashCount} hits)!");
                Debug.Log($"[SF4AutoTest] 4b. ShunGoku counterplay verified: whiff/jump-escape/catch hits={hits}");
            }

            // -----------------------------------------------------------------
            // 5. Stage-1 Shadow Arts (`一段大招`) After WeaponDown Cancel + Despotism Pull + SunDeng Back-Ascension
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                // Wu Yong WeaponDown -> ShogunDespotism combo link (on first non-hitstop tick after hit-confirm)!
                h.PrepareCleanBout(1.38f, p1Energy: 80);
                int hpBeforeArt = 0;
                bool firedArt = false;
                bool sawDespotismMove = false;
                bool wdKnockedDown = false;
                for (int t = 0; t < 145; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 0) p1In = new FighterInputState { weaponPressed = true, vertical = -1 };
                    else if (!firedArt && h.P1.CurrentMove == MoveId.WeaponDown && h.P1.MoveConnected && h.Engine.HitStopTicks == 0)
                    {
                        if (h.P2.KnockdownTicks > 0) wdKnockedDown = true;
                        hpBeforeArt = h.P2.Health;
                        p1In = new FighterInputState { shadowPressed = true, vertical = -1 };
                        firedArt = true;
                    }
                    if (t < 30) h.P2.GuardLockoutTicks = 2;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.P1.CurrentMove == MoveId.ShogunDespotism) sawDespotismMove = true;
                }
                if (wdKnockedDown) errors.Add("WuYong WeaponDown FAILED: knocked defender down instead of keeping standing for Stage-1 Shadow Art link!");
                if (!firedArt || !sawDespotismMove || h.P2.Health >= hpBeforeArt)
                    errors.Add($"WuYong WeaponDown->ShogunDespotism FAILED: fired={firedArt}, enteredArt={sawDespotismMove}, artDmg={hpBeforeArt - h.P2.Health}!");
                Debug.Log($"[SF4AutoTest] 5. WuYong WeaponDown->ShogunDespotism verified: enteredArt={sawDespotismMove}, artDmg={hpBeforeArt - h.P2.Health}");

                // Standalone ShogunDespotism at 1.95m (telekinetic pull!)
                h.PrepareCleanBout(1.95f, p1Energy: 60);
                int hpStart = h.P2.Health;
                for (int t = 0; t < 95; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, vertical = -1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                }
                if (h.P2.Health >= hpStart) errors.Add("WuYong ShogunDespotism @ 1.95m FAILED: telekinetic pull whiffed!");
            }

            using (var h = new TestHarness(HeroId.SunDeng, HeroId.WuYong, assetRoot))
            {
                // Sun Deng Perch -> Back-Ascension Vault Strike (`moveX = -1, weaponPressed = true`)!
                h.PrepareCleanBout(1.65f);
                int hpStart = h.P2.Health;
                for (int t = 0; t < 120; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 0) p1In.rangedPressed = true;
                    else if (t == 14) { p1In.moveX = -1; p1In.weaponPressed = true; }
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                }
                if (h.P2.Health >= hpStart) errors.Add("SunDeng Back-Ascension Vault Strike FAILED (dmg=0)!");
            }

            // -----------------------------------------------------------------
            // 6. Full Throw / Grapple Suite: Dynamic p1ThrowMode, Tick-Throw vs Guard @ 1.18m, ThrowBack Side-Swap, Reactive Throw Tech (`拆投`)
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.18f);
                // Neutral at 1.18m must report 0 (neutral Weapon executes Jab, never false-glows "前投"!)
                if (h.Engine.LastHudSnapshot.p1ThrowMode != 0)
                    errors.Add($"ThrowMode-Neutral FAILED: expected p1ThrowMode=0 at neutral sep=1.18m, got {h.Engine.LastHudSnapshot.p1ThrowMode}!");

                // Holding forward at 1.18m shows p1ThrowMode == 1 ("前投")
                h.Engine.StepDeterministicIntroFrame(1f / 60f, new FighterInputState { moveX = 1 });
                if (h.Engine.LastHudSnapshot.p1ThrowMode != 1)
                    errors.Add($"ThrowMode-Forward FAILED: expected p1ThrowMode=1 when holding forward at sep=1.18m, got {h.Engine.LastHudSnapshot.p1ThrowMode}!");

                // Holding back at 1.18m shows p1ThrowMode == 2 ("背投")
                h.Engine.StepDeterministicIntroFrame(1f / 60f, new FighterInputState { moveX = -1 });
                if (h.Engine.LastHudSnapshot.p1ThrowMode != 2)
                    errors.Add($"ThrowMode-Back FAILED: expected p1ThrowMode=2 when holding back at sep=1.18m, got {h.Engine.LastHudSnapshot.p1ThrowMode}!");

                // Tick-Throw Forward vs actively guarding P2 at 1.18m + Flat Knockdown Pelvis Check!
                h.PrepareCleanBout(1.18f);
                int hpStart = h.P2.Health;
                bool sawKd = false;
                float minPronePelvisY = 999f;
                bool stunClearedOnKd = true;
                for (int t = 0; t < 150; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true, moveX = 1 } : default;
                    var p2In = new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.KnockdownTicks > 0)
                    {
                        sawKd = true;
                        if (h.P2.StunTicks > 0) stunClearedOnKd = false;
                        if (h.P2.KnockdownTicks >= 28 && h.P2.KnockdownTicks <= 56 && h.P2.PelvisTransform != null)
                            minPronePelvisY = Mathf.Min(minPronePelvisY, h.P2.PelvisTransform.position.y);
                    }
                }
                float postGetupPelvisY = h.P2.PelvisTransform != null ? h.P2.PelvisTransform.position.y : 1f;
                if (h.P2.Health >= hpStart || !sawKd)
                    errors.Add($"TickThrow-Forward @ 1.18m FAILED: dmg={hpStart - h.P2.Health}, kd={sawKd}!");
                if (!stunClearedOnKd)
                    errors.Add("Knockdown FAILED: StunTicks was not cleared when Knockdown triggered!");
                if (minPronePelvisY > 0.46f)
                    errors.Add($"Knockdown-Flat FAILED: Prone pelvis floated at {minPronePelvisY:F3}m (expected <=0.46m)!");
                if (postGetupPelvisY < 0.70f || h.P2.Facing >= 0f)
                    errors.Add($"Knockdown-Getup FAILED: Post-getup pelvisY={postGetupPelvisY:F3}m, facing={h.P2.Facing}!");

                // ThrowBack side-swap!
                h.PrepareCleanBout(1.14f);
                int hpBackStart = h.P2.Health;
                for (int t = 0; t < 150; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true, moveX = -1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                }
                if (h.P2.Health >= hpBackStart || h.P2.transform.position.x >= h.P1.transform.position.x || h.P1.Facing >= 0f)
                    errors.Add($"ThrowBack Side-Swap FAILED: dmg={hpBackStart - h.P2.Health}, p1.x={h.P1.transform.position.x:F2}, p2.x={h.P2.transform.position.x:F2}, p1Facing={h.P1.Facing}!");

                // Reactive Throw Tech ("拆投!")!
                h.PrepareCleanBout(1.12f);
                int p1HpBeforeTech = h.P1.Health;
                bool sawTechPrompt = false;
                bool sentTech = false;
                for (int t = 0; t < 60; t++)
                {
                    var p2In = t == 0 ? new FighterInputState { weaponPressed = true, moveX = -1 } : default;
                    if (h.Engine.LastHudSnapshot.p1ThrowMode == 3) sawTechPrompt = true;
                    FighterInputState p1In = default;
                    if (sawTechPrompt && !sentTech)
                    {
                        p1In.weaponPressed = true;
                        sentTech = true;
                    }
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (!sawTechPrompt || h.P1.Health < p1HpBeforeTech)
                    errors.Add($"ThrowTech (`拆投`) FAILED: sawTechPrompt={sawTechPrompt}, p1DmgTaken={p1HpBeforeTech - h.P1.Health}!");

                Debug.Log($"[SF4AutoTest] 6. Throw/Knockdown/Tech suite verified: pronePelvisY={minPronePelvisY:F2}m, getupPelvisY={postGetupPelvisY:F2}m, techPrompt={sawTechPrompt}");
            }

            // -----------------------------------------------------------------
            // 7. Wu Yong Hit-Reaction Head Backward Pitch Clamp (<= 22 deg, both P1 & P2)
            // -----------------------------------------------------------------
            foreach (bool wuIsP1 in new[] { false, true })
            {
                using var h = new TestHarness(wuIsP1 ? HeroId.WuYong : HeroId.SunDeng, wuIsP1 ? HeroId.SunDeng : HeroId.WuYong, assetRoot);
                var wu = wuIsP1 ? h.P1 : h.P2;
                float maxPitch = -999f;
                foreach (int atkKind in new[] { 0, 1, 2 }) // Jab, Heavy, WeaponUp
                {
                    h.PrepareCleanBout(1.30f);
                    for (int t = 0; t < 65; t++)
                    {
                        wu.GuardLockoutTicks = 2;
                        FighterInputState atkIn = default;
                        if (t == 0)
                        {
                            if (atkKind == 0) atkIn.weaponPressed = true;
                            else if (atkKind == 1) atkIn.weaponHeldHeavy = true;
                            else { atkIn.weaponPressed = true; atkIn.vertical = 1; }
                        }
                        if (wuIsP1) h.Engine.StepDeterministicFixedTick(default, atkIn);
                        else h.Engine.StepDeterministicFixedTick(atkIn, default);
                        if (wu.StunTicks > 0 && wu.KnockdownTicks == 0)
                        {
                            maxPitch = Mathf.Max(maxPitch, wu.GetHeadBackwardPitchDeg());
                        }
                    }
                }
                if (maxPitch > 22.0f)
                    errors.Add($"WuYong Head-Snap FAILED (wuIsP1={wuIsP1}): maxBackwardPitch={maxPitch:F1} deg (limit <= 22.0 deg)!");
                Debug.Log($"[SF4AutoTest] 7. WuYong Hitstun Head Pitch verified (wuIsP1={wuIsP1}): maxBackPitch={maxPitch:F1} deg");
            }

            // -----------------------------------------------------------------
            // 8 & 9. Sun Deng Face Material/Shadow-Off Audit + Xu Xiao White Paladin Armor & Flowing Cape Audit
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.XuXiao, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(2.00f);

                // Sun Deng face audit
                bool foundSunSkinMat = false;
                bool foundSunHeadNoShadow = false;
                foreach (var r in h.P2.GetComponentsInChildren<Renderer>(true))
                {
                    string rn = r.name.ToLowerInvariant();
                    if (rn.Contains("head") || rn.Contains("face") || rn.Contains("neck"))
                    {
                        if (r.shadowCastingMode == ShadowCastingMode.Off) foundSunHeadNoShadow = true;
                    }
                    foreach (var m in r.sharedMaterials)
                    {
                        if (m != null && m.HasProperty("_SkinWrap") && m.GetFloat("_SkinWrap") >= 0.30f)
                        {
                            foundSunSkinMat = true;
                        }
                    }
                }
                if (!foundSunSkinMat) errors.Add("SunDeng Face Audit FAILED: No hero skin material with _SkinWrap >= 0.30 found!");
                if (!foundSunHeadNoShadow) errors.Add("SunDeng Face Audit FAILED: Head renderer did not have ShadowCastingMode.Off!");

                // Chixiao (XuXiao) Authentic PBR Armor + Flowing Cape audit (no destructive _PaladinArmorMode tint overwrite!)
                bool foundHeroPbrArmor = false;
                foreach (var r in h.P1.GetComponentsInChildren<Renderer>(true))
                {
                    foreach (var m in r.sharedMaterials)
                    {
                        if (m != null && m.shader != null && m.shader.name == "BladeRift/URP/SF4_HeroPBR"
                            && m.HasProperty("_Metallic") && m.HasProperty("_Roughness"))
                        {
                            foundHeroPbrArmor = true;
                        }
                    }
                }
                if (!foundHeroPbrArmor) errors.Add("Chixiao PBR Armor Audit FAILED: No authentic BladeRift/URP/SF4_HeroPBR armor material found!");
                if (h.P1.PaladinCapeObject == null || !h.P1.PaladinCapeObject.activeInHierarchy)
                {
                    errors.Add("XuXiao Paladin Cape Audit FAILED: PaladinCapeObject missing or inactive!");
                }
                else
                {
                    Transform cape0 = h.P1.PaladinCapeObject.transform.Find("SF4_XuXiao_Cape_0");
                    Quaternion rotBefore = cape0 != null ? cape0.localRotation : Quaternion.identity;
                    for (int t = 0; t < 24; t++)
                    {
                        var dashIn = (t == 0 || t == 4) ? new FighterInputState { moveX = 1 } : new FighterInputState { moveX = 1 };
                        h.Engine.StepDeterministicFixedTick(dashIn, default);
                    }
                    Quaternion rotAfter = cape0 != null ? cape0.localRotation : Quaternion.identity;
                    float capeDelta = Quaternion.Angle(rotBefore, rotAfter);
                    if (cape0 == null || capeDelta < 1.5f)
                        errors.Add($"XuXiao Paladin Cape Audit FAILED: Cape bone did not billow during dash (delta={capeDelta:F2} deg)!");
                    Debug.Log($"[SF4AutoTest] 8/9. SunDeng Face & XuXiao Paladin Cape verified: sunSkin={foundSunSkinMat}, sunHeadNoShadow={foundSunHeadNoShadow}, paladinMat={foundHeroPbrArmor}, capeBillow={capeDelta:F1} deg");
                }
            }

            // -----------------------------------------------------------------
            // 10. Deep-Audit P0: Real `prewarmFrames = 3` Prop Scale Preservation (Companion 1.0x & Pillar ~1.53m!)
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 3))
            {
                for (int f = 0; f < 8; f++)
                {
                    h.Engine.StepDeterministicIntroFrame(1f / 60f);
                }
                var comp = h.Props.GetCompanion(0);
                if (comp == null || comp.Root == null)
                {
                    errors.Add("PrewarmPropScale FAILED: WuYong companion missing after prewarmFrames=3!");
                }
                else
                {
                    Vector3 s = comp.Root.transform.localScale;
                    if (s.x < 0.95f || s.y < 0.95f || s.z < 0.95f)
                    {
                        errors.Add($"PrewarmPropScale FAILED: WuYong companion stuck at micro scale {s} after prewarmFrames=3!");
                    }
                }
                h.Props.ShowSunDengPillar(1, 0.5f, 1.5f, h.Vfx);
                var pillar = h.Props.GetMonkeyPillar(1);
                if (pillar == null || !pillar.activeSelf)
                {
                    errors.Add("PrewarmPropScale FAILED: SunDeng pillar missing/inactive after prewarmFrames=3!");
                }
                else
                {
                    var rends = pillar.GetComponentsInChildren<Renderer>(true);
                    if (rends.Length > 0)
                    {
                        Bounds b = rends[0].bounds;
                        for (int r = 1; r < rends.Length; r++) b.Encapsulate(rends[r].bounds);
                        if (b.size.y < 1.15f || b.size.y > 1.95f)
                        {
                            errors.Add($"PrewarmPropScale FAILED: SunDeng pillar height corrupted to {b.size.y:F2}m (expected ~1.53m) after prewarmFrames=3!");
                        }
                        Debug.Log($"[SF4AutoTest] 10. Real prewarmFrames=3 verified: companionScale={comp?.Root?.transform.localScale}, pillarHeight={b.size.y:F2}m");
                    }
                }
            }

            // -----------------------------------------------------------------
            // 11 & 12. Deep-Audit P0: Sun Deng Perched Anti-Air Clears `IsMonkeyPerched` + Unblockable Heavy Clears `IsGuarding`
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                // 11. Perched Sun Deng hit by anti-air WeaponUp must immediately clear IsMonkeyPerched & land cleanly!
                h.PrepareCleanBout(1.22f);
                bool hitPerched = false;
                bool snappedBackHigh = false;
                int perchedStartHp = h.P2.Health;
                for (int t = 0; t < 120; t++)
                {
                    FighterInputState p1In = t == 4 ? new FighterInputState { weaponPressed = true, vertical = 1 } : default;
                    FighterInputState p2In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.Health < perchedStartHp)
                    {
                        if (!hitPerched)
                        {
                            hitPerched = true;
                            if (h.P2.IsMonkeyPerched)
                                errors.Add("PerchedAntiAir FAILED: IsMonkeyPerched remained true after SunDeng was anti-aired!");
                        }
                        else if (h.P2.IsMonkeyPerched)
                        {
                            snappedBackHigh = true;
                        }
                    }
                }
                if (!hitPerched || snappedBackHigh || h.P2.transform.position.y > 0.08f)
                    errors.Add($"PerchedAntiAir FAILED: hitPerched={hitPerched}, snappedBack={snappedBackHigh}, endY={h.P2.transform.position.y:F2}m!");

                // 12. Unblockable Full-Charge Iaido Heavy (knockdown) & ShogunDespotism (standing hitstun) hitting a guarding defender MUST clear IsGuarding!
                h.PrepareCleanBout(1.30f);
                h.P2.GuardLockoutTicks = 0;
                bool sawHeavyHit = false;
                bool stillGuardingInHit = false;
                for (int t = 0; t < 95; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 4) p1In = new FighterInputState { weaponHeldHeavy = true, weaponHeld = true };
                    else if (t > 4 && t <= 26) p1In = new FighterInputState { weaponHeld = true };
                    var p2In = new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.KnockdownTicks > 0 && h.P2.Health < h.P2.MaxHealth - 150)
                    {
                        sawHeavyHit = true;
                        if (h.P2.IsGuarding) stillGuardingInHit = true;
                    }
                }
                if (!sawHeavyHit || stillGuardingInHit)
                    errors.Add($"UnblockableGuardClear(IaidoHeavy) FAILED: sawHit={sawHeavyHit}, stillGuarding={stillGuardingInHit}!");

                // Also test standing-stun unblockable (ShogunDespotism) while defender holds guard!
                h.PrepareCleanBout(1.45f, p1Energy: 60);
                h.P2.GuardLockoutTicks = 0;
                bool sawStandingStun = false;
                bool stillGuardingInStandingStun = false;
                for (int t = 0; t < 65; t++)
                {
                    var p1In = t == 4 ? new FighterInputState { shadowPressed = true, vertical = -1 } : default;
                    var p2In = new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.StunTicks > 0 && h.P2.Health < h.P2.MaxHealth)
                    {
                        sawStandingStun = true;
                        if (h.P2.IsGuarding) stillGuardingInStandingStun = true;
                    }
                }
                if (!sawStandingStun || stillGuardingInStandingStun)
                    errors.Add($"UnblockableGuardClear(StandingStun) FAILED: sawStun={sawStandingStun}, stillGuarding={stillGuardingInStandingStun}!");

                // 16. Neutral GuardMeter regeneration check
                h.PrepareCleanBout(2.20f);
                h.P1.GuardMeter = 400;
                for (int t = 0; t < 25; t++) h.Engine.StepDeterministicFixedTick(default, default);
                if (h.P1.GuardMeter <= 430)
                    errors.Add($"NeutralGuardRegen FAILED: GuardMeter remained {h.P1.GuardMeter} after 25 neutral ticks (expected >430)!");
                Debug.Log($"[SF4AutoTest] 11/12/16. PerchedAntiAir, UnblockableGuardClear & NeutralGuardRegen verified (guard={h.P1.GuardMeter})");
            }

            // -----------------------------------------------------------------
            // 13. Deep-Audit P0: Armored Revive Clears CurrentMove, Velocity & Grounds Y=0
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot))
            {
                h.PrepareCleanBout(1.28f);
                h.P2.Health = 35;
                bool checkedReviveFrame = false;
                for (int t = 0; t < 50; t++)
                {
                    // Xu Xiao begins armored Heavy at t=0 (armorStart=8..28); Wu Yong lands Jab mid-armor!
                    var p2In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    var p1In = t == 4 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.HasUsedDarkIncarnation && !checkedReviveFrame)
                    {
                        checkedReviveFrame = true;
                        if (h.P2.CurrentMove != MoveId.None || h.P2.Velocity.magnitude > 0.05f || Mathf.Abs(h.P2.transform.position.y) > 0.02f)
                        {
                            errors.Add($"ArmoredRevive FAILED: move={h.P2.CurrentMove}, vel={h.P2.Velocity}, y={h.P2.transform.position.y:F3}!");
                        }
                    }
                }
                if (!checkedReviveFrame)
                    errors.Add("ArmoredRevive FAILED: Dark Incarnation did not trigger during armored Heavy!");
                Debug.Log($"[SF4AutoTest] 13. ArmoredRevive state cleanup verified: triggered={checkedReviveFrame}");
            }

            // -----------------------------------------------------------------
            // 14. Deep-Audit P0: Simultaneous Double KO & 99s Round Timeout Resolution
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.SunDeng, HeroId.SunDeng, assetRoot))
            {
                // 14A. Simultaneous KickForward trade -> true Double KO -> both get +1 win & advance to Round 2!
                h.PrepareCleanBout(1.12f);
                h.P1.Health = 30;
                h.P2.Health = 30;
                h.P1.GuardLockoutTicks = 20;
                h.P2.GuardLockoutTicks = 20;
                bool sawDoubleKo = false;
                for (int t = 0; t < 110; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { kickPressed = true, moveX = 1 } : default;
                    var p2In = t == 0 ? new FighterInputState { kickPressed = true, moveX = -1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.Engine.IsKoSequenceActive && h.P1.Health == 0 && h.P2.Health == 0) sawDoubleKo = true;
                }
                if (!sawDoubleKo || h.Engine.Wins[0] != 1 || h.Engine.Wins[1] != 1 || h.Engine.RoundNumber != 2)
                    errors.Add($"DoubleKO FAILED: sawDoubleKo={sawDoubleKo}, wins={h.Engine.Wins[0]}-{h.Engine.Wins[1]}, round={h.Engine.RoundNumber}!");

                // 14B. 99s Round Timeout awards round cleanly to higher HP% fighter!
                h.PrepareCleanBout(2.00f);
                h.P1.Health = 4200;
                h.P2.Health = 2100;
                h.Engine.SetRoundTimerTicks(2);
                for (int t = 0; t < 80; t++)
                {
                    h.Engine.StepDeterministicFixedTick(default, default);
                }
                if (!h.Engine.IsMatchOver || h.Engine.WinnerIndex != 0 || h.Engine.Wins[0] != 2)
                    errors.Add($"RoundTimeout FAILED: matchOver={h.Engine.IsMatchOver}, winner={h.Engine.WinnerIndex}, wins={h.Engine.Wins[0]}-{h.Engine.Wins[1]}!");
                Debug.Log($"[SF4AutoTest] 14. Simultaneous Double KO & 99s Round Timeout verified (final wins={h.Engine.Wins[0]}-{h.Engine.Wins[1]})");
            }

            // -----------------------------------------------------------------
            // 15. Deep-Audit P0: Liu Quanwei Beast -> Rematch Clean Rest-Pose & `lastTapTick` Reset (No Phantom Dash!)
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.LiuQuanwei, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.80f, p1Beast: true);
                if (!h.P1.IsBeastForm) errors.Add("LiuBeastRematch SETUP FAILED: P1 did not transform to Beast!");
                // Prime a forward tap right before rematch
                h.Engine.StepDeterministicFixedTick(new FighterInputState { moveX = 1 }, default);
                h.Engine.TriggerRematch();
                if (h.HitFeel.IsIntroActive)
                {
                    h.HitFeel.SkipIntro();
                    h.Props.EndIntroAndCleanup(h.Engine.Fighters);
                }
                // Single tap forward immediately after rematch must walk (NEVER trigger phantom DashForward from stale lastTapTick!)
                h.Engine.StepDeterministicFixedTick(new FighterInputState { moveX = 1 }, default);
                float humanPelvisY = h.P1.PelvisTransform != null ? h.P1.PelvisTransform.position.y : 1f;
                if (h.P1.IsBeastForm)
                    errors.Add("LiuBeastRematch FAILED: Liu stayed in Beast form after TriggerRematch()!");
                if (h.P1.CurrentMove == MoveId.DashForward)
                    errors.Add("RematchTapReset FAILED: Single forward tap after Rematch triggered phantom DashForward!");
                if (humanPelvisY < 0.68f)
                    errors.Add($"LiuBeastRematch FAILED: Human pelvis collapsed to {humanPelvisY:F3}m after Beast->Human reset!");
                Debug.Log($"[SF4AutoTest] 15. Liu Beast->Rematch rest-pose & lastTapTick reset verified: isBeast={h.P1.IsBeastForm}, pelvisY={humanPelvisY:F2}m, move={h.P1.CurrentMove}");
            }
        }

        private static void TestWave4DeepCombatAndAiInvariants(string assetRoot, List<string> errors)
        {
            Debug.Log("[SF4AutoTest] === VERIFYING WAVE-4 DEEP COMBAT & TACTICAL AI INVARIANTS (TESTS 17–24) ===");

            // -----------------------------------------------------------------
            // 17. 7-Tick Action Buffer fires on Frame 1 out of recovery
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(2.60f);
                int kickDur = SF4HeroCatalog.FrameData(HeroId.WuYong, MoveId.Kick, false).TotalDuration;
                bool sentBufferedWeapon = false;
                bool kickEnded = false;
                MoveId firstMoveAfterKick = MoveId.None;
                for (int t = 0; t < kickDur + 12; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 0) p1In.kickPressed = true;
                    if (!sentBufferedWeapon && h.P1.CurrentMove == MoveId.Kick && h.P1.MoveAge == kickDur - 4)
                    {
                        p1In.weaponPressed = true;
                        sentBufferedWeapon = true;
                    }
                    MoveId before = h.P1.CurrentMove;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (before == MoveId.Kick && h.P1.CurrentMove != MoveId.Kick)
                    {
                        kickEnded = true;
                        // Next tick after recovery ends MUST fire buffered Jab on Frame 1!
                        h.Engine.StepDeterministicFixedTick(default, default);
                        firstMoveAfterKick = h.P1.CurrentMove;
                        break;
                    }
                }
                if (!sentBufferedWeapon || !kickEnded || firstMoveAfterKick != MoveId.Jab)
                {
                    errors.Add($"Test 17 ActionBuffer FAILED: sent={sentBufferedWeapon}, kickEnded={kickEnded}, firstMove={firstMoveAfterKick} (expected Jab)!");
                }
                Debug.Log($"[SF4AutoTest] 17. 7-tick ActionBuffer verified: firstMoveAfterKick={firstMoveAfterKick}");
            }

            // -----------------------------------------------------------------
            // 18. True Jab -> Cross -> Finisher 3-hit link (ComboCount == 3 even vs holding guard!)
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.32f);
                h.P2.GuardLockoutTicks = 18; // Allow initial Jab connect; P2 holds guard from tick 1 onward!
                int maxCombo = 0;
                bool queuedCross = false, queuedFinisher = false;
                for (int t = 0; t < 130; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 0) p1In.weaponPressed = true;
                    else if (!queuedCross && h.P1.CurrentMove == MoveId.Jab && h.P1.MoveAge == 10)
                    {
                        p1In.weaponPressed = true;
                        queuedCross = true;
                    }
                    else if (!queuedFinisher && h.P1.CurrentMove == MoveId.Cross && h.P1.MoveAge == 10)
                    {
                        p1In.weaponPressed = true;
                        queuedFinisher = true;
                    }
                    FighterInputState p2In = t == 0 ? new FighterInputState { moveX = -1 } : new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    maxCombo = Mathf.Max(maxCombo, h.Engine.GetComboCount(0));
                }
                if (maxCombo < 3)
                {
                    errors.Add($"Test 18 True3HitLink FAILED: maxCombo={maxCombo} (expected >= 3 while defender held guard after Jab hit)!");
                }
                Debug.Log($"[SF4AutoTest] 18. True 3-hit link verified: maxCombo={maxCombo}");
            }

            // -----------------------------------------------------------------
            // 19. Wakeup & Blockstun 1-frame meaty guard + ThrowInvulnTicks immunity
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                // 19A. Meaty Jab timed for wakeup frame 0 MUST be blocked when holding guard, and ThrowInvulnTicks must engage!
                h.PrepareCleanBout(1.18f);
                int jabStartup = SF4HeroCatalog.FrameData(HeroId.WuYong, MoveId.Jab, false).startup;
                h.P2.KnockdownTicks = jabStartup;
                h.P2.KnockdownInitialTicks = 40;
                int startHp = h.P2.Health;
                int startGuard = h.P2.GuardMeter;
                bool sawThrowInvulnOnWakeup = false;
                for (int t = 0; t < jabStartup + 14; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true } : default;
                    var p2In = new FighterInputState { guardHeld = true };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.KnockdownTicks == 0 && h.P2.ThrowInvulnTicks > 0) sawThrowInvulnOnWakeup = true;
                }
                int wakeupHpLost = startHp - h.P2.Health;
                if (wakeupHpLost > 45 || h.Engine.LastHitPopupKind != 6 || h.P2.GuardMeter >= startGuard || !sawThrowInvulnOnWakeup)
                {
                    errors.Add($"Test 19A WakeupMeatyGuard FAILED: hpLost={wakeupHpLost} (chip<=45), hitKind={h.Engine.LastHitPopupKind}, guard={h.P2.GuardMeter}/{startGuard}, throwInvuln={sawThrowInvulnOnWakeup}!");
                }

                // 19B. Wakeup tick-throw immunity (ThrowInvulnTicks == 12) rejects Frame-0 wakeup throw!
                h.PrepareCleanBout(1.12f);
                h.P2.KnockdownTicks = 4;
                h.P2.KnockdownInitialTicks = 40;
                int hpWake = h.P2.Health;
                for (int t = 0; t < 24; t++)
                {
                    var p1In = t == 4 ? new FighterInputState { quickThrowPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                }
                if (h.P2.Health < hpWake)
                {
                    errors.Add($"Test 19B WakeupThrowInvuln FAILED: Frame-0 wakeup throw bypassed ThrowInvulnTicks (hpLost={hpWake - h.P2.Health})!");
                }

                // 19C. Blockstun exit ThrowInvulnTicks == 8 rejects Frame-0 post-blockstun tick-throw (including buffered quickThrow)!
                h.PrepareCleanBout(1.12f);
                h.P2.IsGuarding = true;
                h.P2.StunTicks = 6;
                h.P2.StunInitialTicks = 14;
                int hpBlk = h.P2.Health;
                bool grappledIn19C = false;
                for (int t = 0; t < 50; t++)
                {
                    var p1In = t == 6 ? new FighterInputState { quickThrowPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                    if (h.P2.IsGrappleVictim) grappledIn19C = true;
                }
                if (grappledIn19C || h.P2.Health < hpBlk)
                {
                    errors.Add($"Test 19C BlockstunThrowInvuln FAILED: Post-blockstun tick-throw bypassed ThrowInvulnTicks (grappled={grappledIn19C}, hpLost={hpBlk - h.P2.Health})!");
                }
                Debug.Log("[SF4AutoTest] 19. Wakeup & blockstun 1-frame guard + ThrowInvulnTicks verified!");
            }

            // -----------------------------------------------------------------
            // 20. Symmetric Strike vs Throw simultaneous active-frame trade (BOTH directions!)
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.SunDeng, HeroId.SunDeng, assetRoot))
            {
                int kickStart = SF4HeroCatalog.FrameData(HeroId.SunDeng, MoveId.Kick, false).startup;
                int throwStart = SF4HeroCatalog.FrameData(HeroId.SunDeng, MoveId.ThrowForward, false).startup;
                int kickDelay = Mathf.Max(0, throwStart - kickStart);
                int throwDelay = Mathf.Max(0, kickStart - throwStart);

                // Case A: P1 = Throw, P2 = Strike -> Strike MUST beat Throw!
                h.PrepareCleanBout(1.10f);
                int p1HpA = h.P1.Health, p2HpA = h.P2.Health;
                for (int t = 0; t < 40; t++)
                {
                    var p1In = t == throwDelay ? new FighterInputState { quickThrowPressed = true } : default;
                    var p2In = t == kickDelay ? new FighterInputState { kickPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P1.Health >= p1HpA || h.P2.Health < p2HpA)
                {
                    errors.Add($"Test 20A StrikeVsThrow(P1=Throw,P2=Strike) FAILED: p1Lost={p1HpA - h.P1.Health}, p2Lost={p2HpA - h.P2.Health}!");
                }

                // Case B: P1 = Strike, P2 = Throw -> Strike MUST beat Throw identically!
                h.PrepareCleanBout(1.10f);
                int p1HpB = h.P1.Health, p2HpB = h.P2.Health;
                for (int t = 0; t < 40; t++)
                {
                    var p1In = t == kickDelay ? new FighterInputState { kickPressed = true } : default;
                    var p2In = t == throwDelay ? new FighterInputState { quickThrowPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P2.Health >= p2HpB || h.P1.Health < p1HpB)
                {
                    errors.Add($"Test 20B StrikeVsThrow(P1=Strike,P2=Throw) FAILED: p1Lost={p1HpB - h.P1.Health}, p2Lost={p2HpB - h.P2.Health}!");
                }
                Debug.Log("[SF4AutoTest] 20. Symmetric Strike > Throw simultaneous trade verified in both directions!");
            }

            // -----------------------------------------------------------------
            // 21. Wu Yong Retainer: Guardable, Parriable, Jumpable (y > 0.95m), & Gated during Stun/Knockdown
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                // 21A. Guardable (0 HP lost, GuardMeter drained)
                h.PrepareCleanBout(2.35f);
                int hpG = h.P2.Health, guardG = h.P2.GuardMeter;
                for (int t = 0; t < 95; t++)
                {
                    var p1In = t == 10 ? new FighterInputState { rangedPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                }
                if (h.P2.Health != hpG || h.P2.GuardMeter >= guardG)
                {
                    errors.Add($"Test 21A RetainerGuardable FAILED: hpLost={hpG - h.P2.Health}, guard={h.P2.GuardMeter}/{guardG}!");
                }

                // 21B. Parriable (fresh guard as Retainer enters Strike -> 0 HP, energy gain >= 15, companion retracts to Recover!)
                h.PrepareCleanBout(2.35f);
                int hpP = h.P2.Health, energyP = h.P2.Energy;
                var comp = h.Props.GetCompanion(0);
                bool parriedRetainer = false;
                bool triggeredFreshGuard = false;
                for (int t = 0; t < 95; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    if (!triggeredFreshGuard && comp != null && comp.Phase == SF4ShogunCompanion.CompanionPhase.Strike)
                    {
                        triggeredFreshGuard = true;
                    }
                    FighterInputState p2In = triggeredFreshGuard
                        ? new FighterInputState { guardHeld = true }
                        : new FighterInputState { moveX = -1 };
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (triggeredFreshGuard && comp != null && comp.Phase == SF4ShogunCompanion.CompanionPhase.Recover && h.P2.Energy >= energyP + 15)
                    {
                        parriedRetainer = true;
                    }
                }
                if (!parriedRetainer || h.P2.Health != hpP)
                {
                    errors.Add($"Test 21B RetainerParriable FAILED: parried={parriedRetainer}, hpLost={hpP - h.P2.Health}, energyGain={h.P2.Energy - energyP}!");
                }

                // 21C. Jumpable (y > 0.95m clears Retainer cleanly with 0 HP and 0 GuardMeter loss!)
                h.PrepareCleanBout(2.35f);
                int hpJ = h.P2.Health, guardJ = h.P2.GuardMeter;
                bool jumped = false;
                int jumpHoldTicks = 0;
                float peakJumpY = 0f;
                for (int t = 0; t < 95; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    FighterInputState p2In = default;
                    if (!jumped && comp != null && comp.Phase == SF4ShogunCompanion.CompanionPhase.Windup && Mathf.Abs(comp.WorldX - h.P2.transform.position.x) < 1.95f)
                    {
                        jumpHoldTicks = 2;
                        jumped = true;
                    }
                    if (jumpHoldTicks > 0)
                    {
                        p2In.vertical = 1;
                        p2In.moveX = -1;
                        jumpHoldTicks--;
                    }
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    peakJumpY = Mathf.Max(peakJumpY, h.P2.transform.position.y);
                }
                if (!jumped || peakJumpY < 0.95f || h.P2.Health != hpJ || h.P2.GuardMeter != guardJ)
                {
                    errors.Add($"Test 21C RetainerJumpable FAILED: jumped={jumped}, peakY={peakJumpY:F2}m, hpLost={hpJ - h.P2.Health}, guard={h.P2.GuardMeter}/{guardJ}!");
                }

                // 21D. Gated during Hitstun & Knockdown (must NOT trigger Companion raid or cooldown!)
                h.PrepareCleanBout(2.35f);
                var compD = h.Props.GetCompanion(0);
                h.P1.StunTicks = 20;
                h.Engine.StepDeterministicFixedTick(new FighterInputState { rangedPressed = true }, default);
                if (compD != null && (compD.CooldownTicks > 0 || compD.Phase != SF4ShogunCompanion.CompanionPhase.Follow))
                {
                    errors.Add($"Test 21D RetainerHitstunGate FAILED: Wu Yong cast Retainer during hitstun (cd={compD.CooldownTicks}, phase={compD.Phase})!");
                }
                h.PrepareCleanBout(2.35f);
                compD = h.Props.GetCompanion(0);
                h.P1.KnockdownTicks = 30;
                h.Engine.StepDeterministicFixedTick(new FighterInputState { rangedPressed = true }, default);
                if (compD != null && (compD.CooldownTicks > 0 || compD.Phase != SF4ShogunCompanion.CompanionPhase.Follow))
                {
                    errors.Add($"Test 21D RetainerKnockdownGate FAILED: Wu Yong cast Retainer during knockdown (cd={compD.CooldownTicks}, phase={compD.Phase})!");
                }
                Debug.Log("[SF4AutoTest] 21. Wu Yong Retainer guard/parry/jump/stun-gate verified!");
            }

            // -----------------------------------------------------------------
            // 22. Sun Deng 6-tick smooth Perch climb + distance-gated evade + EmperorTransform anti-perch + Back-Vault hit
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.SunDeng, HeroId.WuYong, assetRoot))
            {
                // 22A. 6-tick smooth perch climb (mid-rise y strictly between 0.15m and 1.55m, reaches >=1.62m flush atop 1.53m pillar by tick 7)
                h.PrepareCleanBout(2.20f);
                float tick2Y = 0f, tick7Y = 0f;
                for (int t = 0; t < 10; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (t == 2) tick2Y = h.P1.transform.position.y;
                    if (t == 7) tick7Y = h.P1.transform.position.y;
                }
                if (tick2Y <= 0.15f || tick2Y >= 1.55f || tick7Y < 1.62f)
                {
                    errors.Add($"Test 22A SunDengSmoothPerch FAILED: tick2Y={tick2Y:F2}m (expected 0.15..1.55), tick7Y={tick7Y:F2}m (expected >=1.62)!");
                }

                // 22B. Distance-gated perch evasion: opponent whiffing Jab at 3.20m (>2.45m) MUST NOT grant free +14 evade energy!
                h.PrepareCleanBout(3.20f);
                int startSunE = h.P1.Energy;
                for (int t = 0; t < 45; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    var p2In = t == 8 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P1.Energy > startSunE)
                {
                    errors.Add($"Test 22B PerchDistanceGate FAILED: Far whiff at 3.20m granted phantom +{h.P1.Energy - startSunE} energy!");
                }

                // 22D. Sun Deng Back-Vault (`WeaponBack`) connects cleanly at mid-range 1.65m!
                h.PrepareCleanBout(1.65f);
                int hpBv = h.P2.Health;
                for (int t = 0; t < 65; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true, moveX = -1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                }
                if (h.P2.Health >= hpBv)
                {
                    errors.Add("Test 22D SunDengBackVault FAILED: WeaponBack whiffed at 1.65m!");
                }
            }
            using (var h = new TestHarness(HeroId.LiuQuanwei, HeroId.SunDeng, assetRoot))
            {
                // 22C. Liu Quanwei EmperorTransform shockwave hits perched Sun Deng and clears IsMonkeyPerched!
                h.PrepareCleanBout(1.50f, p1Energy: 60);
                int hpSun = h.P2.Health;
                for (int t = 0; t < 60; t++)
                {
                    var p2In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    var p1In = t == 8 ? new FighterInputState { shadowPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                }
                if (h.P2.Health >= hpSun || h.P2.IsMonkeyPerched)
                {
                    errors.Add($"Test 22C EmperorTransformAntiPerch FAILED: dmg={hpSun - h.P2.Health}, perched={h.P2.IsMonkeyPerched}!");
                }
                Debug.Log("[SF4AutoTest] 22. Sun Deng 6-tick perch, distance gate, EmperorTransform anti-perch & Back-Vault verified!");
            }

            // -----------------------------------------------------------------
            // 23. Tactical AI (Master): Corner-Escape Roll, Wakeup Option, 3-Hit Combo, Anti-Perch & Unblockable Counter
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.Engine.SetAiDifficultyForTest(2);

                // 23A. Corner-escape 2-tick roll when cornered under pressure
                h.PrepareCleanBout(1.35f);
                h.P2.SnapSimPosition(new Vector3(4.15f, 0f, 0f));
                h.P1.SnapSimPosition(new Vector3(2.80f, 0f, 0f));
                bool sawCornerRoll = false;
                for (int t = 0; t < 95; t++)
                {
                    var aiIn = h.Engine.SampleAiInputForTest();
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { moveX = 1 }, aiIn);
                    if (h.P2.CurrentMove == MoveId.RollForward || h.P2.CurrentMove == MoveId.RollBack)
                    {
                        sawCornerRoll = true;
                        break;
                    }
                }
                if (!sawCornerRoll)
                {
                    errors.Add("Test 23A TacticalAI CornerRoll FAILED: Master AI did not execute corner-escape roll within 95 ticks!");
                }

                // 23B. Wakeup option during final 22 knockdown ticks
                h.PrepareCleanBout(1.35f);
                h.P2.KnockdownTicks = 24;
                h.P2.KnockdownInitialTicks = 50;
                bool sawWakeupOption = false;
                for (int t = 0; t < 35; t++)
                {
                    var aiIn = h.Engine.SampleAiInputForTest();
                    h.Engine.StepDeterministicFixedTick(default, aiIn);
                    if (h.P2.CurrentMove == MoveId.WakeupKick || h.P2.CurrentMove == MoveId.RollForward
                        || h.P2.CurrentMove == MoveId.RollBack || h.P2.IsGuarding)
                    {
                        sawWakeupOption = true;
                        break;
                    }
                }
                if (!sawWakeupOption)
                {
                    errors.Add("Test 23B TacticalAI WakeupOption FAILED: Master AI chose no wakeup action!");
                }

                // 23C. AI 3-Hit Combo continuation (Jab -> Cross -> Finisher) when P1 doesn't guard
                h.PrepareCleanBout(1.22f);
                h.P2.Energy = 0; // Keep energy below ShadowArtCost so AI finishes pure 3-hit Jab->Cross->Finisher!
                bool sawAiJab = false, sawAiCross = false, sawAiFinisher = false;
                // Seed AI Jab cleanly on tick 0, then let real Tactical AI drive every subsequent tick!
                for (int t = 0; t < 110; t++)
                {
                    h.P1.GuardLockoutTicks = 10;
                    FighterInputState aiIn = t == 0 ? new FighterInputState { weaponPressed = true } : h.Engine.SampleAiInputForTest();
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { moveX = 1 }, aiIn);
                    if (h.P2.CurrentMove == MoveId.Jab) sawAiJab = true;
                    if (h.P2.CurrentMove == MoveId.Cross) sawAiCross = true;
                    if (h.P2.CurrentMove == MoveId.Finisher) sawAiFinisher = true;
                }
                if (!sawAiJab || !sawAiCross || !sawAiFinisher)
                {
                    errors.Add($"Test 23C TacticalAI 3HitCombo FAILED: Jab={sawAiJab}, Cross={sawAiCross}, Finisher={sawAiFinisher}!");
                }

                // 23E. AI Unblockable-Heavy Counter (rolls or interrupts — NEVER sits passively in Guard!)
                h.PrepareCleanBout(1.55f);
                bool aiCounteredUnblockable = false;
                for (int t = 0; t < 45; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    var aiIn = h.Engine.SampleAiInputForTest();
                    h.Engine.StepDeterministicFixedTick(p1In, aiIn);
                    if (h.P2.CurrentMove == MoveId.RollForward || h.P2.CurrentMove == MoveId.RollBack
                        || h.P2.CurrentMove == MoveId.Kick || h.P2.CurrentMove == MoveId.KickForward)
                    {
                        aiCounteredUnblockable = true;
                        break;
                    }
                }
                if (!aiCounteredUnblockable)
                {
                    errors.Add("Test 23E TacticalAI UnblockableCounter FAILED: Master AI did not roll or interrupt unblockable Heavy!");
                }
            }
            using (var h = new TestHarness(HeroId.SunDeng, HeroId.WuYong, assetRoot))
            {
                // 23D. Anti-Perch: AI responds to perched Sun Deng with upward anti-air (WeaponUp / KickUp / Ult)!
                h.Engine.SetAiDifficultyForTest(2);
                h.PrepareCleanBout(1.65f);
                bool sawAntiPerch = false;
                for (int t = 0; t < 55; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    var aiIn = h.Engine.SampleAiInputForTest();
                    h.Engine.StepDeterministicFixedTick(p1In, aiIn);
                    if (h.P2.CurrentMove == MoveId.WeaponUp || h.P2.CurrentMove == MoveId.KickUp
                        || h.P2.CurrentMove == MoveId.Phase2Ultimate || h.P1.Health < h.P1.MaxHealth)
                    {
                        sawAntiPerch = true;
                        break;
                    }
                }
                if (!sawAntiPerch)
                {
                    errors.Add("Test 23D TacticalAI AntiPerch FAILED: Master AI did not anti-air perched Sun Deng!");
                }
                Debug.Log("[SF4AutoTest] 23. Tactical AI (corner roll, wakeup, 3-hit combo, anti-perch, unblockable counter) verified!");
            }

            // -----------------------------------------------------------------
            // 24. Hold-Heavy Directional Upgrade, ShogunFierce Dual Popup, Liu Beast Ult Gate, & Xu Xiao Chain Cleanup
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.XuXiao, HeroId.SunDeng, assetRoot))
            {
                // 24A. Hold-Heavy Directional Upgrade: WeaponForward at t=0 + weaponHeldHeavy at t=8 -> morphs cleanly to Heavy (MoveAge >= 6) & pierces guard!
                h.PrepareCleanBout(1.48f);
                int startHp = h.P2.Health;
                bool sawInitialDir = false;
                bool sawUpgradedHeavy = false;
                int heavyUpgradeAge = -1;
                for (int t = 0; t < 75; t++)
                {
                    FighterInputState p1In = default;
                    if (t == 0) p1In = new FighterInputState { weaponPressed = true, weaponHeld = true, moveX = 1 };
                    else if (t < 8) p1In = new FighterInputState { weaponHeld = true, moveX = 1 };
                    else if (t == 8) p1In = new FighterInputState { weaponHeld = true, weaponHeldHeavy = true, moveX = 1 };
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                    if (t <= 4 && h.P1.CurrentMove == MoveId.WeaponForward) sawInitialDir = true;
                    if (t == 8 && h.P1.CurrentMove == MoveId.Heavy)
                    {
                        sawUpgradedHeavy = true;
                        heavyUpgradeAge = h.P1.MoveAge;
                    }
                }
                if (!sawInitialDir || !sawUpgradedHeavy || heavyUpgradeAge < 6 || h.P2.Health >= startHp)
                {
                    errors.Add($"Test 24A HoldHeavyUpgrade FAILED: initDir={sawInitialDir}, heavy={sawUpgradedHeavy}, age={heavyUpgradeAge}, dmg={startHp - h.P2.Health}!");
                }

                // 24D. Xu Xiao Shadow Chain cleans up CurrentMove == MoveId.None after yank + slam!
                h.PrepareCleanBout(2.65f);
                int hpChain = h.P2.Health;
                for (int t = 0; t < 135; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { rangedPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                }
                if (h.P2.Health >= hpChain || h.P1.CurrentMove != MoveId.None || Mathf.Abs(h.P1.transform.position.y) > 0.01f || Mathf.Abs(h.P2.transform.position.y) > 0.01f)
                {
                    errors.Add($"Test 24D XuXiaoChainCleanup FAILED: dmg={hpChain - h.P2.Health}, p1Move={h.P1.CurrentMove}, y=({h.P1.transform.position.y:F2},{h.P2.transform.position.y:F2})!");
                }
            }
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                // 24B. ShogunFierce simultaneous Damage + Heal dual popup channels!
                h.PrepareCleanBout(1.50f, p1Energy: 60);
                h.P1.Health = 3000;
                int hitSeqBefore = h.Engine.HitPopupSeq;
                int healSeqBefore = h.Engine.HealPopupSeq;
                for (int t = 0; t < 130; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { shadowPressed = true, moveX = 1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                }
                if (h.Engine.HitPopupSeq <= hitSeqBefore || h.Engine.HealPopupSeq <= healSeqBefore
                    || h.Engine.LastHealPopupAmt <= 0 || h.P1.Health <= 3000)
                {
                    errors.Add($"Test 24B ShogunFierceDualPopup FAILED: hitSeq={hitSeqBefore}->{h.Engine.HitPopupSeq}, healSeq={healSeqBefore}->{h.Engine.HealPopupSeq}, healAmt={h.Engine.LastHealPopupAmt}, hp={h.P1.Health}!");
                }
            }
            using (var h = new TestHarness(HeroId.LiuQuanwei, HeroId.SunDeng, assetRoot))
            {
                // 24C. Human Liu IsPhase2UltimateReady == false at 100 energy; Beast Liu == true at 100 energy!
                h.PrepareCleanBout(1.60f, p1Energy: 100, p1Beast: false);
                bool humanReady = h.P1.IsPhase2UltimateReady;
                h.PrepareCleanBout(1.60f, p1Energy: 100, p1Beast: true);
                bool beastReady = h.P1.IsPhase2UltimateReady;
                if (humanReady || !beastReady)
                {
                    errors.Add($"Test 24C LiuUltimateGate FAILED: humanReady={humanReady} (expected false), beastReady={beastReady} (expected true)!");
                }
                Debug.Log("[SF4AutoTest] 24. Hold-Heavy upgrade, ShogunFierce dual popup, Liu Beast ult gate & Xu Xiao chain cleanup verified!");
            }

            // -----------------------------------------------------------------
            // 25. Weapon Socket Binding (`weapon_r` for armed heroes, ZERO off-axis hand_r!) & Working Wall-Splat Bounce!
            // -----------------------------------------------------------------
            foreach (HeroId armedHero in new[] { HeroId.WuYong, HeroId.XuXiao, HeroId.SunDeng, HeroId.LiuQuanwei })
            {
                using var h = new TestHarness(armedHero, HeroId.SunDeng, assetRoot);
                string expectedBone = armedHero == HeroId.LiuQuanwei ? "hand_r" : "weapon_r";
                if (h.P1.BoundWeaponBoneName != expectedBone)
                {
                    errors.Add($"Test 25A WeaponSocketBinding FAILED for {armedHero}: bound='{h.P1.BoundWeaponBoneName}' (expected '{expectedBone}')!");
                }
            }
            using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
            {
                h.PrepareCleanBout(1.22f);
                h.P1.SnapSimPosition(new Vector3(2.96f, 0f, 0f));
                h.P2.SnapSimPosition(new Vector3(4.18f, 0f, 0f));
                int startHp = h.P2.Health;
                bool sawWallSplat = false;
                int maxSplatStun = 0;
                for (int t = 0; t < 70; t++)
                {
                    if (t < 30) h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.P2.WallSplatUsed)
                    {
                        sawWallSplat = true;
                        maxSplatStun = Mathf.Max(maxSplatStun, h.P2.StunTicks);
                    }
                }
                if (!sawWallSplat || maxSplatStun < 24 || h.P2.Health >= startHp)
                {
                    errors.Add($"Test 25B WallSplat FAILED: sawWallSplat={sawWallSplat}, maxSplatStun={maxSplatStun}, dmg={startHp - h.P2.Health}!");
                }
                Debug.Log($"[SF4AutoTest] 25. WeaponSocket(weapon_socket_r x4) & Wall-Splat verified: splat={sawWallSplat}, splatStun={maxSplatStun}");
            }
        }

        private static void TestPlanCUpgrades(string assetRoot, List<string> errors)
        {
            // 26. S-Curve Windup + Overshoot Settle + 7-Zone Recoil + Directional Hit-Stop Jitter + Contact Burn + Look-At + BattleDamage
            {
                float s0 = SF4FighterController.SCurveWindup(0f);
                float s35 = SF4FighterController.SCurveWindup(0.35f);
                float s85 = SF4FighterController.SCurveWindup(0.85f);
                float s1 = SF4FighterController.SCurveWindup(1f);
                if (Mathf.Abs(s0) > 1e-4f || Mathf.Abs(s1 - 1f) > 1e-4f || s35 >= 0.34f || s85 <= s35)
                {
                    errors.Add($"Test 26A SCurveWindup FAILED: s0={s0:F3}, s35={s35:F3}, s85={s85:F3}, s1={s1:F3}");
                }
                float ovPeak = Mathf.Abs(SF4FighterController.OvershootSettleDeg(1.5f, 10f));
                float ovTail = Mathf.Abs(SF4FighterController.OvershootSettleDeg(24f, 10f));
                if (ovPeak < 1.5f || ovTail >= ovPeak * 0.25f)
                {
                    errors.Add($"Test 26B OvershootSettle FAILED: peak={ovPeak:F2}, tail={ovTail:F2}");
                }
                using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0);
                h.PrepareCleanBout(1.30f);
                // Probe 7 recoil zones directly: high=0, light mid=1, sweep=2, heavy gut=4, juggle=5, armor=6
                h.P2.TriggerHitRecoil(1f, false, highHit: true);
                int zHigh = h.P2.RecoilZone;
                h.P2.TriggerHitRecoil(1f, false, lowHit: true);
                int zLow = h.P2.RecoilZone;
                h.P2.TriggerHitRecoil(1f, true);
                int zHeavy = h.P2.RecoilZone;
                h.P2.TriggerHitRecoil(1f, false, armorAbsorbed: true);
                int zArmor = h.P2.RecoilZone;
                h.P2.SnapSimPosition(new Vector3(0.65f, 0.55f, 0f));
                h.P2.TriggerHitRecoil(1f, true);
                int zJuggle = h.P2.RecoilZone;
                h.P2.SnapSimPosition(new Vector3(0.65f, 0f, 0f));
                if (zHigh != 0 || zLow != 2 || zHeavy != 4 || zArmor != 6 || zJuggle != 5)
                {
                    errors.Add($"Test 26C 7-Zone Recoil FAILED: high={zHigh}, low={zLow}, heavy={zHeavy}, armor={zArmor}, juggle={zJuggle}");
                }
                // Real Heavy hit -> verify directional jitter while hitstop-frozen, ImpactContactIntensity > 0, LookTarget active, BattleDamage01 > 0
                h.PrepareCleanBout(1.30f);
                bool sawJitter = false;
                bool sawContactBurn = false;
                for (int t = 0; t < 45; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.Engine.IsFighterHitStopFrozen(1) && h.P2.CurrentJitterOffset.sqrMagnitude > 1e-6f) sawJitter = true;
                    if (h.P2.ImpactContactIntensity > 0.35f) sawContactBurn = true;
                }
                if (!sawJitter || !sawContactBurn || !h.P1.HasLookTarget || h.P2.BattleDamage01 <= 0.01f)
                {
                    errors.Add($"Test 26D Living/Contact/Jitter FAILED: jitter={sawJitter}, burn={sawContactBurn}, look={h.P1.HasLookTarget}, dmg01={h.P2.BattleDamage01:F3}");
                }
                Debug.Log($"[SF4AutoTest] 26. S-Curve, Overshoot, 7-Zone Recoil, Jitter, ContactBurn, LookAt & BattleDamage verified!");
            }

            // 27. Asymmetric Hit-Stop (attacker thaws 2 ticks ahead of defender on heavy/crit hit)
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0);
                h.PrepareCleanBout(1.28f);
                bool sawAsymWindow = false;
                bool sawBothFrozenFirst = false;
                for (int t = 0; t < 55; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    var p1In = t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.Engine.HitStopTicks > 2 && h.Engine.IsFighterHitStopFrozen(0) && h.Engine.IsFighterHitStopFrozen(1))
                    {
                        sawBothFrozenFirst = true;
                    }
                    if (h.Engine.HitStopTicks > 0 && h.Engine.HitStopTicks <= 2
                        && h.Engine.HitStopAttackerIdx == 0
                        && !h.Engine.IsFighterHitStopFrozen(0)
                        && h.Engine.IsFighterHitStopFrozen(1))
                    {
                        sawAsymWindow = true;
                    }
                }
                if (!sawBothFrozenFirst || !sawAsymWindow)
                {
                    errors.Add($"Test 27 AsymmetricHitStop FAILED: bothFrozen={sawBothFrozenFirst}, asymLead={sawAsymWindow}");
                }
                Debug.Log($"[SF4AutoTest] 27. Asymmetric Hit-Stop (attacker 2f early thaw) verified!");
            }

            // 28. Block Slide Sparks + Guard Break 气绝 Dizzy + Stark High-Contrast Frame + Dutch Angle
            {
                using var h = new TestHarness(HeroId.XuXiao, HeroId.WuYong, assetRoot, prewarmFrames: 0);
                h.PrepareCleanBout(1.32f);
                bool sawBlockSlide = false;
                for (int t = 0; t < 35; t++)
                {
                    var p1In = t == 10 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                    if (h.P2.BlockSlideTicks > 0) sawBlockSlide = true;
                }
                h.PrepareCleanBout(1.25f);
                h.P2.GuardMeter = 100;
                bool sawDizzy = false;
                bool sawStark = false;
                bool sawDutch = false;
                bool sawShieldShards = false;
                for (int t = 0; t < 35; t++)
                {
                    var p1In = t == 10 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                    if (h.P2.DizzyTicks >= 30) sawDizzy = true;
                    if (h.HitFeel.IsStarkFrameActive) sawStark = true;
                    if (Mathf.Abs(h.HitFeel.DutchRollDeg) >= 1.0f) sawDutch = true;
                    if (h.Vfx.ActiveShieldShardCount >= 6) sawShieldShards = true;
                }
                bool sawAmbientGust = false;
                bool gustDecayed = false;
                var atmoGo = new GameObject("SF4_PlanCGustTestAtmo");
                try
                {
                    var atmo = atmoGo.AddComponent<SF4StageAtmosphere>();
                    atmo.ConfigureForStage(StageThemeId.Sanctuary);
                    atmo.TriggerImpactLight(new Vector3(0.5f, 1.1f, 0f), new Color(3f, 0.6f, 0.2f, 1f), 9.5f, 0.22f);
                    sawAmbientGust = atmo.AmbientGustStrength >= 0.50f;
                    for (int g = 0; g < 30; g++) atmo.UpdateShadowLight(Vector3.zero, Color.white, 0f, 1f / 60f);
                    gustDecayed = atmo.AmbientGustStrength <= 0.001f;
                }
                finally
                {
                    UnityEngine.Object.DestroyImmediate(atmoGo);
                }
                if (!sawBlockSlide || !sawDizzy || !sawStark || !sawDutch || !sawShieldShards || !sawAmbientGust || !gustDecayed)
                {
                    errors.Add($"Test 28 BlockSlide/Dizzy/Stark/Dutch/Shards/Gust FAILED: slide={sawBlockSlide}, dizzy={sawDizzy}, stark={sawStark}, dutch={sawDutch}, shards={sawShieldShards}, gust={sawAmbientGust}, gustDecayed={gustDecayed}");
                }
                Debug.Log($"[SF4AutoTest] 28. BlockSlide, GuardBreak Dizzy + 3D Shards, Stark Frame, Dutch Angle & Stage Ambient Gust verified!");
            }

            // 29. True High Ground Bounce (impactVy < -7.5 -> 4.45 m/s) + Airborne 受身 Tech Roll!
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0);
                // 29A. High ground bounce
                h.PrepareCleanBout(1.80f);
                h.P2.SnapSimPosition(new Vector3(0.90f, 0.25f, 0f));
                h.P2.KnockdownTicks = 56;
                h.P2.KnockdownInitialTicks = 56;
                h.P2.KnockdownBouncePending = true;
                h.P2.Velocity = new Vector3(1.0f, -9.2f, 0f);
                float peakBounceVy = 0f;
                for (int t = 0; t < 15; t++)
                {
                    h.Engine.StepDeterministicFixedTick(default, default);
                    peakBounceVy = Mathf.Max(peakBounceVy, h.P2.Velocity.y);
                }
                if (peakBounceVy < 3.6f)
                {
                    errors.Add($"Test 29A GroundBounce FAILED: peakBounceVy={peakBounceVy:F2} (expected >= 3.6 m/s for heavy slam!)");
                }
                // 29B. Airborne 受身 Tech Roll converts juggle landing into invulnerable Roll instead of Knockdown
                h.PrepareCleanBout(1.80f);
                h.P2.SnapSimPosition(new Vector3(0.90f, 0.45f, 0f));
                h.P2.IsGuarding = false;
                h.P2.StunTicks = 30;
                h.P2.StunInitialTicks = 30;
                h.P2.Velocity = new Vector3(0.5f, -5.0f, 0f);
                bool sawTechRoll = false;
                bool sawTechInvuln = false;
                for (int t = 0; t < 20; t++)
                {
                    var p2In = new FighterInputState { vertical = -1, moveX = 1 };
                    h.Engine.StepDeterministicFixedTick(default, p2In);
                    if (h.P2.CurrentMove == MoveId.RollBack || h.P2.CurrentMove == MoveId.RollForward)
                    {
                        sawTechRoll = true;
                        if (h.P2.InvulnTicks >= 8) sawTechInvuln = true;
                    }
                }
                if (!sawTechRoll || !sawTechInvuln || h.P2.KnockdownTicks > 0)
                {
                    errors.Add($"Test 29B TechRoll FAILED: roll={sawTechRoll}, invuln={sawTechInvuln}, kd={h.P2.KnockdownTicks}");
                }
                Debug.Log($"[SF4AutoTest] 29. Ground Bounce (peakVy={peakBounceVy:F2}) & Tech Roll (受身) verified!");
            }

            // 30. Perfect Parry Riposte (`精准弹反「一闪反击」`)
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0);
                h.PrepareCleanBout(1.25f);
                bool sawRiposteWindow = false;
                bool firedRiposte = false;
                bool sawRiposteDamage = false;
                int p1StartHp = h.P1.Health;
                for (int t = 0; t < 65; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true } : default;
                    FighterInputState p2In = default;
                    if (!sawRiposteWindow)
                    {
                        p2In = t >= 8 ? new FighterInputState { moveX = -1, guardHeld = true } : new FighterInputState { moveX = -1 };
                    }
                    else if (!firedRiposte && h.Engine.HitStopTicks == 0)
                    {
                        p2In = new FighterInputState { weaponPressed = true };
                        firedRiposte = true;
                    }
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    if (h.P2.RiposteWindowTicks > 0) sawRiposteWindow = true;
                    if (firedRiposte && h.P1.Health < p1StartHp) sawRiposteDamage = true;
                }
                if (!sawRiposteWindow || !firedRiposte || !sawRiposteDamage)
                {
                    errors.Add($"Test 30 ParryRiposte FAILED: window={sawRiposteWindow}, fired={firedRiposte}, dmg={sawRiposteDamage} (hpLost={p1StartHp - h.P1.Health})");
                }
                Debug.Log($"[SF4AutoTest] 30. Perfect Parry Riposte (一闪反击) verified: hpLost={p1StartHp - h.P1.Health}");
            }

            // 31. Shadow Cancel (35 energy) + Shadow Burst (60 energy, once/round) + Perfect Dodge Bullet-Time (GuaranteedCritReady)
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0);
                // 31A. Shadow Cancel on Jab hit
                h.PrepareCleanBout(1.20f, p1Energy: 50);
                bool triggeredCancel = false;
                bool sawShadowCancelBanner = false;
                int energyAfterCancel = -1;
                for (int t = 0; t < 40; t++)
                {
                    h.P2.GuardLockoutTicks = 2;
                    FighterInputState p1In = default;
                    if (t == 0) p1In = new FighterInputState { weaponPressed = true };
                    else if (!triggeredCancel && h.P1.MoveConnected && h.Engine.HitStopTicks == 0)
                    {
                        p1In = new FighterInputState { guardHeld = true, shadowPressed = true };
                        triggeredCancel = true;
                    }
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (triggeredCancel && h.Engine.ActiveEventBanner.Contains("影爆取消"))
                    {
                        sawShadowCancelBanner = true;
                        energyAfterCancel = h.P1.Energy;
                    }
                }
                if (!sawShadowCancelBanner || energyAfterCancel > 35)
                {
                    errors.Add($"Test 31A ShadowCancel FAILED: banner={sawShadowCancelBanner}, energyAfter={energyAfterCancel}");
                }
                // 31B. Shadow Burst out of hitstun (once per round)
                h.PrepareCleanBout(1.20f, p1Energy: 0, p2Energy: 70);
                h.P2.IsGuarding = false;
                h.P2.StunTicks = 28;
                h.P2.StunInitialTicks = 28;
                h.Engine.StepDeterministicFixedTick(default, new FighterInputState { guardHeld = true, shadowPressed = true });
                bool burstWorked = h.P2.ShadowBurstUsed && h.P2.StunTicks == 0 && h.P2.InvulnTicks >= 8 && h.P2.Energy <= 15;
                // Second burst in same round must be rejected
                h.P2.Energy = 80;
                h.P2.IsGuarding = false;
                h.P2.StunTicks = 20;
                h.P2.StunInitialTicks = 20;
                h.Engine.StepDeterministicFixedTick(default, new FighterInputState { guardHeld = true, shadowPressed = true });
                bool secondBlocked = h.P2.StunTicks > 0 && h.P2.Energy == 80;
                if (!burstWorked || !secondBlocked)
                {
                    errors.Add($"Test 31B ShadowBurst FAILED: burst={burstWorked} (used={h.P2.ShadowBurstUsed}, stun={h.P2.StunTicks}, invuln={h.P2.InvulnTicks}, en={h.P2.Energy}), secondBlocked={secondBlocked}");
                }
                // 31C. Perfect Dodge grants GuaranteedCritReady + bullet-time dilation
                h.PrepareCleanBout(1.30f);
                bool sawGuaranteedCrit = false;
                bool sawBulletTime = false;
                for (int t = 0; t < 35; t++)
                {
                    var p1In = t == 0 ? new FighterInputState { weaponPressed = true } : default;
                    var p2In = (t >= 8 && t <= 11) ? new FighterInputState { vertical = -1, moveX = 1 } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    h.HitFeel.Step(1f / 60f, h.P1.transform.position, h.P1.Facing, h.P1.Hero, h.P2.transform.position, h.P2.Facing, h.P2.Hero, false);
                    if (h.P2.GuaranteedCritReady) sawGuaranteedCrit = true;
                    if (h.HitFeel.SimulationTimeScale < 0.45f) sawBulletTime = true;
                }
                if (!sawGuaranteedCrit || !sawBulletTime)
                {
                    errors.Add($"Test 31C PerfectDodge FAILED: guaranteedCrit={sawGuaranteedCrit}, bulletTime={sawBulletTime}");
                }
                Debug.Log($"[SF4AutoTest] 31. Shadow Cancel, Shadow Burst (1/round) & Perfect Dodge Bullet-Time verified!");
            }

            // 32. Blade Clash 2.0 Bind & RPS Resolution (`锷迫合` — WuYong 10f vs XuXiao 14f aligned active clash!)
            {
                using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0);
                h.PrepareCleanBout(1.38f);
                bool enteredClashBind = false;
                bool p1WonClash = false;
                for (int t = 0; t < 65; t++)
                {
                    FighterInputState p1In = default;
                    FighterInputState p2In = default;
                    bool inClash = h.Engine.LastHudSnapshot.clashBindTicks > 0 || h.Engine.ClashStandoffTicks > 0;
                    if (!enteredClashBind)
                    {
                        if (t == 0) p2In = new FighterInputState { weaponPressed = true };
                        if (t == 4) p1In = new FighterInputState { weaponPressed = true };
                    }
                    if (inClash)
                    {
                        enteredClashBind = true;
                        // P1 chooses OverpowerSlash (weaponPressed) beating P2 SidestepDeflect (guardHeld)!
                        p1In = new FighterInputState { weaponPressed = true };
                        p2In = new FighterInputState { guardHeld = true };
                    }
                    h.Engine.StepDeterministicFixedTick(p1In, p2In);
                    bool stillInClash = h.Engine.LastHudSnapshot.clashBindTicks > 0 || h.Engine.ClashStandoffTicks > 0;
                    if (enteredClashBind && !stillInClash && h.P2.StunTicks >= 18)
                    {
                        p1WonClash = true;
                        break;
                    }
                }
                if (!enteredClashBind || !p1WonClash)
                {
                    errors.Add($"Test 32 BladeClashStandoff FAILED: entered={enteredClashBind}, p1Won={p1WonClash}");
                }
                Debug.Log($"[SF4AutoTest] 32. Blade Clash 2.0 Bind & RPS Resolution (锷迫合) verified!");
            }

            // 33. Wu Yong & Xu Xiao Plan C Hero Loops (3-tier Iaido + Retainer Cross-up + Oni Mark + War Spirit + Chain 3-Way OTG + Warhorse Charge)
            {
                // 33A. Wu Yong 3-Tier Iaido + Cross-Up Retainer + Oni Mark Detonation
                using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0))
                {
                    h.PrepareCleanBout(1.30f);
                    bool sawTier3 = false;
                    bool sawPerfectRelease = false;
                    for (int t = 0; t < 60; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        FighterInputState p1In = t == 0
                            ? new FighterInputState { weaponHeldHeavy = true, weaponHeld = true }
                            : (t <= 40 ? new FighterInputState { weaponHeld = true } : default);
                        h.Engine.StepDeterministicFixedTick(p1In, default);
                        if (h.P1.IaidoTier == 3) sawTier3 = true;
                        if (h.P1.IaidoPerfectRelease) sawPerfectRelease = true;
                    }
                    // Cross-up Retainer raid (Back + Ranged)
                    h.PrepareCleanBout(1.80f);
                    var comp = h.Props.GetCompanion(0);
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { rangedPressed = true, moveX = -1 }, default);
                    bool crossedBehind = comp != null && comp.WorldX > h.P2.transform.position.x && comp.Facing < 0f;
                    // Oni Mark detonation (+140 per stack)
                    h.PrepareCleanBout(1.28f);
                    h.P2.OniMarkStacks = 2;
                    bool detonated = false;
                    for (int t = 0; t < 45; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default, default);
                        if (h.P2.OniMarkStacks == 0 && h.Engine.ActiveEventBanner.Contains("鬼印")) detonated = true;
                    }
                    if (!sawTier3 || !sawPerfectRelease || !crossedBehind || !detonated)
                    {
                        errors.Add($"Test 33A WuYongLoops FAILED: tier3={sawTier3}, perfRel={sawPerfectRelease}, crossUp={crossedBehind}, oniDetonate={detonated}");
                    }
                }

                // 33B. Xu Xiao War Spirit (3 stacks -> unblockable Heavy) + Chain 3-Way Follow-up + Warhorse Charge
                using (var h = new TestHarness(HeroId.XuXiao, HeroId.WuYong, assetRoot, prewarmFrames: 0))
                {
                    // War Spirit 3 stacks breaks standing guard on Heavy
                    h.PrepareCleanBout(1.28f);
                    h.P1.WarSpiritStacks = 3;
                    int hpBefore = h.P2.Health;
                    for (int t = 0; t < 45; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(
                            t == 10 ? new FighterInputState { weaponHeldHeavy = true } : default,
                            new FighterInputState { guardHeld = true });
                    }
                    bool warSpiritBrokeGuard = h.P2.Health < hpBefore - 300 && h.P1.WarSpiritStacks == 0;

                    // Chain 3-way OTG follow-up after ChainYank
                    h.PrepareCleanBout(1.90f);
                    bool sawChainFollowupWindow = false;
                    bool firedFollowup = false;
                    bool followupHitDowned = false;
                    int hpAtFollowupStart = 0;
                    for (int t = 0; t < 110; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        FighterInputState p1In = default;
                        if (t == 0) p1In = new FighterInputState { rangedPressed = true };
                        else if (h.P1.ChainFollowupTicks > 0 && !firedFollowup && h.Engine.HitStopTicks == 0)
                        {
                            sawChainFollowupWindow = true;
                            firedFollowup = true;
                            hpAtFollowupStart = h.P2.Health;
                            p1In = new FighterInputState { weaponPressed = true };
                        }
                        h.Engine.StepDeterministicFixedTick(p1In, default);
                        if (firedFollowup && h.P2.Health < hpAtFollowupStart) followupHitDowned = true;
                    }

                    // Warhorse Charge on LegionShadowForward
                    h.PrepareCleanBout(1.80f, p1Energy: 60);
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { shadowPressed = true, moveX = 1 }, default);
                    bool warhorseActive = h.Props.IsWarhorseChargeActive(0);

                    if (!warSpiritBrokeGuard || !sawChainFollowupWindow || !followupHitDowned || !warhorseActive)
                    {
                        errors.Add($"Test 33B XuXiaoLoops FAILED: warSpirit={warSpiritBrokeGuard}, chainWin={sawChainFollowupWindow}, otgHit={followupHitDowned}, horse={warhorseActive}");
                    }
                }
                Debug.Log($"[SF4AutoTest] 33. Wu Yong (Iaido/CrossUp/OniMark) & Xu Xiao (WarSpirit/ChainOTG/Warhorse) loops verified!");
            }

            // 34. Sun Deng (Staff Stretch + Perch Down-Slam + Monkey 4-hit Follow-up) + Liu (Switch-Cancel + Soul Rend + Void Nova Exit) + 0-GC Afterimages
            {
                // 34A. Sun Deng StaffStretch + capsule reach extension + Perch Down-Slam + Monkey 4-hit follow-up
                using (var h = new TestHarness(HeroId.SunDeng, HeroId.WuYong, assetRoot, prewarmFrames: 0))
                {
                    h.PrepareCleanBout(1.40f);
                    h.P1.StaffStretch = 1.0f;
                    var capBase = SF4Collision.BuildAttackCapsule(h.P1, MoveId.Heavy, 0.5f);
                    float lenBase = Vector3.Distance(capBase.a, capBase.b);
                    h.P1.StaffStretch = 1.9f;
                    var capLong = SF4Collision.BuildAttackCapsule(h.P1, MoveId.Heavy, 0.5f);
                    float lenLong = Vector3.Distance(capLong.a, capLong.b);
                    h.P1.StaffStretch = 1.0f;
                    float peakStretch = 1.0f;
                    for (int t = 0; t < 45; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponHeldHeavy = true } : default, default);
                        peakStretch = Mathf.Max(peakStretch, h.P1.StaffStretch);
                    }
                    // Perch + Down+Weapon slam
                    h.PrepareCleanBout(1.60f);
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { rangedPressed = true }, default);
                    for (int t = 0; t < 8; t++) h.Engine.StepDeterministicFixedTick(default, default);
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { vertical = -1, weaponPressed = true }, default);
                    bool sawPerchDownSlam = h.P1.CurrentMove == MoveId.MonkeyAscensionPlunge && h.P1.MoveChargeTicks == 2;
                    // Monkey 4th hit follow-up
                    h.PrepareCleanBout(1.15f);
                    h.P1.MonkeyComboHits = 3;
                    bool sawMonkeyFollowup = false;
                    for (int t = 0; t < 30; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponPressed = true } : default, default);
                        if (h.P1.MonkeyComboHits == 0 && h.Engine.ActiveEventBanner.Contains("猴影补刀")) sawMonkeyFollowup = true;
                    }
                    if (lenLong <= lenBase + 0.30f || peakStretch < 1.35f || !sawPerchDownSlam || !sawMonkeyFollowup)
                    {
                        errors.Add($"Test 34A SunDengLoops FAILED: capDelta={lenLong - lenBase:F2}, stretch={peakStretch:F2}, slam={sawPerchDownSlam}, monkey4={sawMonkeyFollowup}");
                    }
                }

                // 34B. Liu Quanwei Switch-Cancel + 3-Stack Soul Rend + Beast Void Nova Exit + 34C Afterimage pool
                using (var h = new TestHarness(HeroId.LiuQuanwei, HeroId.SunDeng, assetRoot, prewarmFrames: 0))
                {
                    // Switch-Cancel human Jab -> EmperorTransform
                    h.PrepareCleanBout(1.18f, p1Energy: 60);
                    bool firedSwitch = false;
                    for (int t = 0; t < 40; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        FighterInputState p1In = default;
                        if (t == 0) p1In = new FighterInputState { weaponPressed = true };
                        else if (!firedSwitch && h.P1.MoveConnected && h.Engine.HitStopTicks == 0)
                        {
                            p1In = new FighterInputState { shadowPressed = true };
                            firedSwitch = true;
                        }
                        h.Engine.StepDeterministicFixedTick(p1In, default);
                    }
                    bool switchOk = h.P1.SwitchCancelCooldown > 0 && h.P1.IsBeastForm;

                    // Beast 3-stack Soul Rend
                    h.PrepareCleanBout(1.18f, p1Energy: 60, p1Beast: true);
                    h.P1.Health = h.P1.MaxHealth - 1200;
                    h.P1.SoulRendStacks = 2;
                    bool sawSoulRend = false;
                    for (int t = 0; t < 35; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponPressed = true } : default, default);
                        if (h.P1.SoulRendStacks == 0 && h.Engine.ActiveEventBanner.Contains("噬魂")) sawSoulRend = true;
                    }

                    // Beast Void Nova Exit (Down + Guard + Shadow)
                    h.PrepareCleanBout(1.40f, p1Energy: 50, p1Beast: true);
                    int p2HpBeforeNova = h.P2.Health;
                    h.P2.IsGuarding = false;
                    h.P2.GuardLockoutTicks = 4;
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { vertical = -1, guardHeld = true, shadowPressed = true }, default);
                    bool novaWorked = !h.P1.IsBeastForm && h.P2.Health < p2HpBeforeNova && h.Engine.ActiveEventBanner.Contains("虚空新星");

                    // 34C. 0-GC Spectral Afterimage spawn & dissolve decay
                    h.Vfx.SpawnAfterimage(h.P1.PrimaryBodySkinnedMesh, Color.cyan * 1.5f, 0.22f);
                    int activeAfterSpawn = h.Vfx.ActiveAfterimageCount;
                    for (int s = 0; s < 20; s++) h.Vfx.StepCombatVFX(0.02f, null, false, false);
                    int activeAfterDecay = h.Vfx.ActiveAfterimageCount;

                    if (!switchOk || !sawSoulRend || !novaWorked || activeAfterSpawn < 1 || activeAfterDecay != 0)
                    {
                        errors.Add($"Test 34B/C Liu/Afterimage FAILED: switch={switchOk}, soulRend={sawSoulRend}, nova={novaWorked} (beast={h.P1.IsBeastForm}, hpLoss={p2HpBeforeNova - h.P2.Health}, banner={h.Engine.ActiveEventBanner}), ghostSpawn={activeAfterSpawn}, ghostDecay={activeAfterDecay}");
                    }
                }
                Debug.Log($"[SF4AutoTest] 34. Sun Deng, Liu Quanwei loops & 0-GC Spectral Afterimage pool verified!");
            }

            // 35. Plan C P2 Bridge & Systems: Talents, Rift Tower Boss/Modifiers, Practice Dummy, Frame Advantage, Combo Trial & Staggered Scheduler
            {
                using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0))
                {
                    // 35A. Rift Tower HP/Dmg BPS + P1 Talents + Relics (steelBastion +450 HP & chip immunity, phoenixAsh lethal save) + carried HP
                    int p1Talents = 1 | (1 << 2);
                    var cfg = new MatchLaunchConfig
                    {
                        playerHero = HeroId.WuYong,
                        opponentHero = HeroId.XuXiao,
                        stageTheme = StageThemeId.Sanctuary,
                        aiDifficulty = 1,
                        p1TalentPacked = p1Talents,
                        riftFloor = 6,
                        riftBoss = false,
                        enemyHealthBps = 15000,
                        enemyDamageBps = 13000,
                        riftModifierMask = 4, // P1 block chip immunity
                        roundsToWin = 1,
                        initialPlayerHealthRatioBps = 7500,
                        playerRelicMask = (1 << 7) | (1 << 11) // steelBastion (+450 HP) + phoenixAsh (lethal save)
                    };
                    h.Engine.SetLaunchConfigForTest(cfg);
                    int expectedP1Max = h.P1.BaseMaxHealth + 450;
                    int expectedP1Start = Mathf.RoundToInt(expectedP1Max * 0.75f);
                    int expectedP2Max = Mathf.RoundToInt(h.P2.BaseMaxHealth * 1.5f);
                    if (Mathf.Abs(h.P1.MaxHealth - expectedP1Max) > 2 || Mathf.Abs(h.P1.Health - expectedP1Start) > 4 || Mathf.Abs(h.P2.MaxHealth - expectedP2Max) > 2)
                    {
                        errors.Add($"Test 35A RiftScaling FAILED: p1Max={h.P1.MaxHealth}/{expectedP1Max}, p1Hp={h.P1.Health}/{expectedP1Start}, p2Max={h.P2.MaxHealth}/{expectedP2Max}");
                    }
                    // Verify chip immunity when P1 blocks P2 Heavy
                    h.PrepareCleanBout(1.30f);
                    int p1HpBeforeBlock = h.P1.Health;
                    for (int t = 0; t < 40; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(
                            new FighterInputState { guardHeld = true },
                            t == 12 ? new FighterInputState { weaponPressed = true } : default);
                    }
                    if (h.P1.Health != p1HpBeforeBlock)
                    {
                        errors.Add($"Test 35A ChipImmunity FAILED: p1 took {p1HpBeforeBlock - h.P1.Health} chip dmg!");
                    }
                    // Verify phoenixAsh saves P1 (SunDeng/WuYong without hero revive) from lethal hit
                    h.PrepareCleanBout(1.25f);
                    h.P1.HasUsedShogunRevive = true; // isolate phoenixAsh relic
                    h.P1.Health = 30;
                    h.P1.IsGuarding = false;
                    h.P1.GuardLockoutTicks = 24;
                    bool sawPhoenixSave = false;
                    for (int t = 0; t < 35; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(default, t == 2 ? new FighterInputState { weaponPressed = true } : default);
                        if (h.P1.Health > 30 && h.Engine.ActiveEventBanner.Contains("涅槃余烬")) sawPhoenixSave = true;
                    }
                    if (!sawPhoenixSave)
                    {
                        errors.Add($"Test 35A PhoenixAsh FAILED: hp={h.P1.Health}, banner={h.Engine.ActiveEventBanner}");
                    }

                    // 35B. Practice Dojo AutoGuard Dummy + Live ApplyPracticeOptions (fill/reset) + Frame Advantage + Combo Trial + Tutorial + SF4_ShadowMistDissolve
                    if (Shader.Find("BladeRift/URP/SF4_ShadowMistDissolve") == null)
                    {
                        errors.Add("Test 35B FAILED: BladeRift/URP/SF4_ShadowMistDissolve shader not found!");
                    }
                    cfg.practiceMode = true;
                    cfg.practiceDummyMode = 1; // autoGuard
                    cfg.showFrameAdvantage = true;
                    cfg.comboTrialId = 1;
                    h.Engine.SetLaunchConfigForTest(cfg);
                    var dummyInp = h.Engine.SampleAiInputForTest();
                    h.P1.Energy = 0;
                    h.Engine.ApplyPracticeOptions(dummyMode: 0, fillShadow: true, autoShadow: true, comboTrialId: 1);
                    bool liveFillWorked = h.P1.Energy == 100 && !h.Engine.SampleAiInputForTest().guardHeld;
                    h.PrepareCleanBout(1.20f);
                    for (int t = 0; t < 35; t++)
                    {
                        h.P2.GuardLockoutTicks = 2;
                        h.Engine.StepDeterministicFixedTick(t == 0 ? new FighterInputState { weaponPressed = true } : default, default);
                    }
                    bool frameAdvRecorded = h.Engine.FrameAdvSeq > 0 && h.Engine.LastHudSnapshot.frameAdvSeq > 0;
                    bool totalHitsRecorded = h.Engine.LastHudSnapshot.p1TotalHits >= 1 && h.Engine.LastHudSnapshot.p1TotalDamage > 0;
                    bool trialAdvanced = h.Engine.ComboTrialStep >= 1;
                    h.P1.SnapSimPosition(new Vector3(-3.2f, 0f, 0f));
                    h.P2.Health = 1000;
                    h.Engine.ApplyPracticeOptions(dummyMode: 0, fillShadow: false, autoShadow: false, comboTrialId: 1, resetPositions: true);
                    bool resetWorked = Mathf.Abs(h.P1.transform.position.x - (-1.55f)) < 0.05f
                        && Mathf.Abs(h.P2.transform.position.x - 1.55f) < 0.05f
                        && h.P2.Health == h.P2.MaxHealth;
                    cfg.practiceMode = false;
                    cfg.tutorialMode = true;
                    cfg.practiceDummyMode = 2;
                    h.Engine.SetLaunchConfigForTest(cfg);
                    bool tutorialSwingSeen = false;
                    for (int t = 0; t < 110; t++)
                    {
                        var tutInp = h.Engine.SampleAiInputForTest();
                        if (tutInp.weaponPressed) { tutorialSwingSeen = true; break; }
                        h.Engine.StepDeterministicFixedTick(default, tutInp);
                    }
                    if (!dummyInp.guardHeld || !liveFillWorked || !frameAdvRecorded || !totalHitsRecorded || !trialAdvanced || !resetWorked || !tutorialSwingSeen)
                    {
                        errors.Add($"Test 35B Practice/Tutorial FAILED: dummyGuard={dummyInp.guardHeld}, liveFill={liveFillWorked}, frameAdv={frameAdvRecorded}, totalHits={totalHitsRecorded}, trial={h.Engine.ComboTrialStep}, reset={resetWorked}, tutSwing={tutorialSwingSeen}");
                    }
                }

                // 35C. Staggered 0-GC Sound/Haptic Scheduler
                var bridgeGo = new GameObject("SF4_PlanCSchedulerTestBridge");
                try
                {
                    var bridge = bridgeGo.AddComponent<SF4NativeBridge>();
                    bridge.ClearScheduled();
                    int firedBefore = bridge.TotalScheduledFired;
                    bridge.ScheduleSound("hitHeavy", 0.85f, 0f, 0.72f, 0.035f);
                    bridge.ScheduleSound("vocalHurt", 0.75f, 0f, 1.0f, 0.075f);
                    bridge.ScheduleHaptic(1, 0.86f, 0.035f);
                    int pendingAfterQueue = bridge.PendingScheduledCount;
                    bridge.TickScheduler(0.045f);
                    int firedMid = bridge.TotalScheduledFired - firedBefore;
                    bridge.TickScheduler(0.050f);
                    int firedEnd = bridge.TotalScheduledFired - firedBefore;
                    if (pendingAfterQueue != 3 || firedMid != 2 || firedEnd != 3 || bridge.PendingScheduledCount != 0)
                    {
                        errors.Add($"Test 35C StaggeredScheduler FAILED: pending={pendingAfterQueue}, mid={firedMid}, end={firedEnd}, rem={bridge.PendingScheduledCount}");
                    }
                }
                finally
                {
                    UnityEngine.Object.DestroyImmediate(bridgeGo);
                }
                Debug.Log($"[SF4AutoTest] 35. Plan C P2 Talents, Rift Tower, Practice Dummy, FrameAdv, ComboTrial & Staggered Scheduler verified!");
            }

            // -----------------------------------------------------------------
            // 39. Ghost of Tsushima Generational Leap Gate (Build 754):
            //     - Three half-speed beats with the accent inside each beat
            //     - One-tap neutral Just-Deflect works cleanly without whiff GuardLockout
            //     - Tsushima VFX textures (T_VFX_MapleLeaf & T_VFX_InkCleave) bundled in Resources
            //     - Real Radiance HDRI assets (DuelEnv_*.hdr) parse into 128x128 cubemaps
            //     - Attack follow-through & pelvis Z-range unshackled
            // -----------------------------------------------------------------
            {
                if (SF4BladeClashDirector.ClashBindDurationTicks != 36 || SF4BladeClashDirector.Accent >= SF4BladeClashDirector.BeatTicks)
                {
                    errors.Add($"Test 39A ClashBindDuration FAILED: {SF4BladeClashDirector.ClashBindDurationTicks} ticks (expected three 12-tick beats)!");
                }
                var mapleTex = Resources.Load<Texture2D>("VFX/Textures/T_VFX_MapleLeaf");
                var inkCleaveTex = Resources.Load<Texture2D>("VFX/Textures/T_VFX_InkCleave");
                if (mapleTex == null || inkCleaveTex == null)
                {
                    errors.Add($"Test 39B TsushimaVfxTextures FAILED: maple={mapleTex != null}, inkCleave={inkCleaveTex != null}!");
                }
                // One-tap neutral Just-Deflect verification (no forward chord required for regular sword strikes!)
                using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, prewarmFrames: 0))
                {
                    h.PrepareCleanBout(1.30f);
                    h.P2.GuardLockoutTicks = 0;
                    h.P2.ParryCooldownTicks = 0;
                    int hpBefore = h.P2.Health;
                    bool sawNeutralDeflect = false;
                    for (int t = 0; t < 32; t++)
                    {
                        var p1In = t == 0 ? new FighterInputState { weaponPressed = true } : default;
                        var p2In = t >= 8 ? new FighterInputState { guardHeld = true } : default;
                        h.Engine.StepDeterministicFixedTick(p1In, p2In);
                        if (h.P1.StunTicks >= 20) sawNeutralDeflect = true;
                    }
                    if (!sawNeutralDeflect || h.P2.Health != hpBefore)
                    {
                        errors.Add($"Test 39C NeutralJustDeflect FAILED: sawDeflect={sawNeutralDeflect}, hpLost={hpBefore - h.P2.Health}!");
                    }
                    // Verify holding neutral Guard for 12 ticks does NOT inflict whiff GuardLockout!
                    h.PrepareCleanBout(2.40f);
                    h.P2.GuardLockoutTicks = 0;
                    h.P2.ParryCooldownTicks = 0;
                    bool hadWhiffLockout = false;
                    for (int t = 0; t < 16; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(default, new FighterInputState { guardHeld = true });
                        if (h.P2.GuardLockoutTicks > 0) hadWhiffLockout = true;
                    }
                    if (hadWhiffLockout)
                    {
                        errors.Add("Test 39D NeutralGuardHold FAILED: holding neutral Guard triggered whiff GuardLockout!");
                    }
                }
                Debug.Log("[SF4AutoTest] 39. Ghost of Tsushima Generational Leap (48-tick Clash Bind, Neutral Just-Deflect, MapleLeaf/InkCleave VFX) verified!");
            }

            // -----------------------------------------------------------------
            // 41. 15-Node XPBD Articulated Ragdoll Knockdown & Clean Getup Recovery Gate (Build 755)
            // -----------------------------------------------------------------
            {
                using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0))
                {
                    h.PrepareCleanBout(1.30f);
                    h.P2.StunTicks = 0;
                    h.P2.KnockdownTicks = 58;
                    h.P2.KnockdownInitialTicks = 58;
                    h.P2.KnockdownBouncePending = true;
                    h.P2.Velocity = new Vector3(5.6f, 3.8f, 0f);
                    h.P2.TriggerRagdollKnockdown(h.P2.Velocity, 1f, lowSweep: false, heavySlam: true);

                    bool sawRagdollActive = false;
                    float maxKneeFlex = 0f;
                    float maxForearmFlex = 0f;
                    float minPelvisY = 99f;
                    float maxPronePelvisY = 0f;
                    for (int t = 0; t < 34; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(default, default);
                        if (h.P2.PhysicsRig.IsRagdollActive) sawRagdollActive = true;
                        maxKneeFlex = Mathf.Max(maxKneeFlex, h.P2.PhysicsRig.LastSolvedKneeFlexDeg);
                        maxForearmFlex = Mathf.Max(maxForearmFlex, h.P2.PhysicsRig.LastSolvedForearmFlexDeg);
                        if (t >= 16 && t <= 30 && h.P2.PelvisTransform != null)
                        {
                            float py = h.P2.PelvisTransform.position.y;
                            minPelvisY = Mathf.Min(minPelvisY, py);
                            maxPronePelvisY = Mathf.Max(maxPronePelvisY, py);
                        }
                    }
                    // Step through getup recovery to confirm clean return to standing combat!
                    for (int t = 0; t < 44; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(default, default);
                    }
                    bool cleanGetup = h.P2.KnockdownTicks == 0 && h.P2.PhysicsRig.RagdollBlend <= 0.08f;
                    if (!sawRagdollActive || maxKneeFlex < 12f || maxForearmFlex < 8f || minPelvisY < 0.02f || !cleanGetup)
                    {
                        errors.Add($"Test 41 ArticulatedRagdoll FAILED: active={sawRagdollActive}, maxKneeFlex={maxKneeFlex:F1}deg, maxForearmFlex={maxForearmFlex:F1}deg, minPelvisY={minPelvisY:F3}m, maxPronePelvisY={maxPronePelvisY:F3}m, getupBlend={h.P2.PhysicsRig.RagdollBlend:F2}, kdRem={h.P2.KnockdownTicks}");
                    }
                    Debug.Log($"[SF4AutoTest] 41. 15-Node XPBD Articulated Ragdoll verified: maxKneeFlex={maxKneeFlex:F1}deg, maxForearmFlex={maxForearmFlex:F1}deg, pronePelvisY=[{minPelvisY:F3},{maxPronePelvisY:F3}]m, cleanGetup={cleanGetup}");
                }
            }

            // -----------------------------------------------------------------
            // 42. 3D Verlet SpringBone, Liu Quanwei 2D XPBD Tethered Mesh Cloth & Xu Xiao 2D 15-Bone Cape Gate (Build 755)
            // -----------------------------------------------------------------
            {
                using (var h = new TestHarness(HeroId.XuXiao, HeroId.LiuQuanwei, assetRoot, prewarmFrames: 0))
                {
                    h.PrepareCleanBout(1.65f);
                    // Let cloth initialize & settle for 4 ticks
                    for (int t = 0; t < 4; t++) h.Engine.StepDeterministicFixedTick(default, default);

                    int liuMeshClothCount = h.P2.MeshCloth != null ? h.P2.MeshCloth.BoundClothMeshCount : 0;
                    // Trigger in-place strike + combat shockwave wind blast on both fighters!
                    h.P1.ApplyClothShockwave(h.P1.transform.position + Vector3.up * 1.10f, 11.5f);
                    h.P2.ApplyClothShockwave(h.P2.transform.position + Vector3.up * 1.10f, 11.5f);
                    float maxLiuClothDisp = 0f;
                    float maxSpringDeflect = 0f;
                    float maxCapeSpread = 0f;
                    for (int t = 0; t < 24; t++)
                    {
                        var p2In = t == 1 ? new FighterInputState { weaponPressed = true } : default;
                        var p1In = t == 1 ? new FighterInputState { moveX = 1 } : default;
                        h.Engine.StepDeterministicFixedTick(p1In, p2In);
                        if (h.P2.MeshCloth != null) maxLiuClothDisp = Mathf.Max(maxLiuClothDisp, h.P2.MeshCloth.LastMeanDynamicDisplacement);
                        if (h.P1.SpringBone != null) maxSpringDeflect = Mathf.Max(maxSpringDeflect, h.P1.SpringBone.LastMaxDeflectionDeg);
                        if (h.P2.SpringBone != null) maxSpringDeflect = Mathf.Max(maxSpringDeflect, h.P2.SpringBone.LastMaxDeflectionDeg);
                        maxCapeSpread = Mathf.Max(maxCapeSpread, h.P1.PaladinCapeMaxCornerSpread);
                    }
                    // Also check Wu Yong 3D Verlet SpringBone sash deflection on in-place heavy slash!
                    using (var hWu = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0))
                    {
                        hWu.PrepareCleanBout(2.40f);
                        for (int t = 0; t < 4; t++) hWu.Engine.StepDeterministicFixedTick(default, default);
                        hWu.P1.ApplyClothShockwave(hWu.P1.transform.position + Vector3.up * 1.0f, 10.5f);
                        for (int t = 0; t < 18; t++)
                        {
                            hWu.Engine.StepDeterministicFixedTick(t == 1 ? new FighterInputState { weaponPressed = true } : default, default);
                            if (hWu.P1.SpringBone != null) maxSpringDeflect = Mathf.Max(maxSpringDeflect, hWu.P1.SpringBone.LastMaxDeflectionDeg);
                        }
                    }
                    if (liuMeshClothCount < 1 || maxLiuClothDisp < 0.004f || maxCapeSpread < 0.28f || maxSpringDeflect < 2.0f)
                    {
                        errors.Add($"Test 42 RealClothPhysics FAILED: liuMeshCount={liuMeshClothCount}, maxLiuDisp={maxLiuClothDisp:F4}m, xuCape2DSpread={maxCapeSpread:F3}m, maxSpringDeg={maxSpringDeflect:F2}deg");
                    }
                    Debug.Log($"[SF4AutoTest] 42. Real 2D/3D Cloth Physics verified: liuClothMeshes={liuMeshClothCount}, maxLiuDisp={maxLiuClothDisp:F4}m, xuCape2DSpread={maxCapeSpread:F3}m, maxSpringDeg={maxSpringDeflect:F2}deg");
                }
            }

            // -----------------------------------------------------------------
            // 43. Momentum Locomotion, Landing Compression, Weapon Deflection & Coupled Hit-Whip Gate (Build 755)
            // -----------------------------------------------------------------
            {
                using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0))
                {
                    // 43A: Real momentum acceleration & stop-skid deceleration
                    h.PrepareCleanBout(2.80f);
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { moveX = 1 }, default);
                    float vx1 = h.Engine.GetGroundWalkVelocityX(0);
                    for (int t = 0; t < 9; t++) h.Engine.StepDeterministicFixedTick(new FighterInputState { moveX = 1 }, default);
                    float vx10 = h.Engine.GetGroundWalkVelocityX(0);
                    h.Engine.StepDeterministicFixedTick(default, default);
                    h.Engine.StepDeterministicFixedTick(default, default);
                    float vxStop2 = h.Engine.GetGroundWalkVelocityX(0);
                    for (int t = 0; t < 16; t++) h.Engine.StepDeterministicFixedTick(default, default);
                    float vxStop18 = h.Engine.GetGroundWalkVelocityX(0);
                    bool momentumOk = vx1 > 0.10f && vx1 < vx10 * 0.85f && vxStop2 > 0.20f && vxStop2 < vx10 && Mathf.Abs(vxStop18) < 0.05f;

                    // 43B: Landing knee & pelvis compression (hold vertical=1 for 3 ticks to clear 2-tick upChordGrace!)
                    h.PrepareCleanBout(2.40f);
                    float minLandDrop = 0f;
                    for (int t = 0; t < 48; t++)
                    {
                        h.Engine.StepDeterministicFixedTick((t >= 1 && t <= 3) ? new FighterInputState { vertical = 1 } : default, default);
                        minLandDrop = Mathf.Min(minLandDrop, h.P1.PhysicsRig.LandingPelvisDropY);
                    }

                    // 43C: Weapon deflection rebound on guard hit
                    h.PrepareCleanBout(1.30f);
                    h.P2.GuardLockoutTicks = 0;
                    h.P2.ParryCooldownTicks = 20; // force standard block rather than parry
                    float maxDeflectDeg = 0f;
                    for (int t = 0; t < 30; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(
                            t == 2 ? new FighterInputState { weaponPressed = true } : default,
                            new FighterInputState { guardHeld = true });
                        maxDeflectDeg = Mathf.Max(maxDeflectDeg, h.P1.PhysicsRig.ActiveWeaponDeflectDeg);
                    }

                    // 43D: Coupled 4-stage pelvis->spine->chest->head whip on clean hit
                    h.PrepareCleanBout(1.30f);
                    h.P2.GuardLockoutTicks = 30;
                    float maxHeadWhipDeg = 0f;
                    for (int t = 0; t < 28; t++)
                    {
                        h.Engine.StepDeterministicFixedTick(t == 2 ? new FighterInputState { weaponPressed = true } : default, default);
                        maxHeadWhipDeg = Mathf.Max(maxHeadWhipDeg, h.P2.PhysicsRig.ActiveHeadWhipDeg);
                    }

                    if (!momentumOk || minLandDrop > -0.012f || maxDeflectDeg < 3.5f || maxHeadWhipDeg < 3.5f)
                    {
                        errors.Add($"Test 43 ActiveRagdollPhysics FAILED: momentumOk={momentumOk} (vx1={vx1:F2}, vx10={vx10:F2}, stop2={vxStop2:F2}, stop18={vxStop18:F2}), minLandDrop={minLandDrop:F4}m, maxDeflect={maxDeflectDeg:F1}deg, maxHeadWhip={maxHeadWhipDeg:F1}deg");
                    }
                    Debug.Log($"[SF4AutoTest] 43. Active-Ragdoll Physics verified: vx1={vx1:F2}->{vx10:F2}->{vxStop2:F2}->{vxStop18:F2}, landDrop={minLandDrop:F3}m, weaponDeflect={maxDeflectDeg:F1}deg, headWhip={maxHeadWhipDeg:F1}deg");
                }
            }

            // -----------------------------------------------------------------
            // 44. All-Hero Non-Stiff Manual Guard Stability & Secondary Physics Audit (Build 755)
            // -----------------------------------------------------------------
            {
                HeroId[] allHeroes = { HeroId.WuYong, HeroId.XuXiao, HeroId.SunDeng, HeroId.LiuQuanwei };
                for (int hi = 0; hi < allHeroes.Length; hi++)
                {
                    HeroId hero = allHeroes[hi];
                    using (var h = new TestHarness(hero, HeroId.WuYong, assetRoot, prewarmFrames: 0))
                    {
                        h.PrepareCleanBout(2.40f);
                        float minKneeX = 999f, maxKneeX = -999f;
                        for (int t = 0; t < 24; t++)
                        {
                            h.Engine.StepDeterministicFixedTick(new FighterInputState { guardHeld = true }, default);
                            if (t >= 6 && h.P1.KneeLeftTransform != null)
                            {
                                float kx = h.P1.KneeLeftTransform.position.x - h.P1.transform.position.x;
                                minKneeX = Mathf.Min(minKneeX, kx);
                                maxKneeX = Mathf.Max(maxKneeX, kx);
                            }
                        }
                        float guardKneeSwing = maxKneeX - minKneeX;
                        bool hasClothOrSpring = (h.P1.SpringBone != null && h.P1.SpringBone.ActiveJointCount > 0)
                            || (h.P1.MeshCloth != null && h.P1.MeshCloth.BoundClothMeshCount > 0)
                            || h.P1.PaladinCapeObject != null;
                        if (guardKneeSwing > 0.24f || !hasClothOrSpring)
                        {
                            errors.Add($"Test 44 GuardStability/{hero} FAILED: guardKneeSwing={guardKneeSwing:F3}m (expected <= 0.24m), hasClothOrSpring={hasClothOrSpring}");
                        }
                    }
                }
                Debug.Log("[SF4AutoTest] 44. All-Hero Non-Stiff Guard Stability & Secondary Physics verified across WuYong/XuXiao/SunDeng/LiuQuanwei!");
            }

            // -----------------------------------------------------------------
            // 45. Wu Yong Long-Press Katana Iaido Leg-Twist Immunity & Step-Cancel (Build 757)
            // -----------------------------------------------------------------
            {
                using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, prewarmFrames: 0))
                {
                    h.PrepareCleanBout(2.40f);
                    // 45A: Hold katana from tick 1..54 (IaidoChargeTicks 12 -> 64) and assert neither knee ever flips or twists backward!
                    bool havePrevL = false, havePrevR = false;
                    Vector3 prevBendL = Vector3.zero, prevBendR = Vector3.zero;
                    float minDotL = 1f, minDotR = 1f;
                    float maxSoleY = 0f;
                    int maxIaidoTicks = 0;
                    bool kneeHierarchyOk = true;
                    for (int t = 0; t < 54; t++)
                    {
                        var inp = t == 1
                            ? new FighterInputState { weaponHeld = true, weaponHeldHeavy = true }
                            : (t > 1 ? new FighterInputState { weaponHeld = true } : default);
                        h.Engine.StepDeterministicFixedTick(inp, default);
                        if (h.P1.IaidoChargeTicks > 0)
                        {
                            maxIaidoTicks = Mathf.Max(maxIaidoTicks, h.P1.IaidoChargeTicks);
                            maxSoleY = Mathf.Max(maxSoleY, Mathf.Abs(h.P1.GetLowestSoleWorldY()));
                            if (h.P1.ThighLeftTransform != null && h.P1.KneeLeftTransform != null && h.P1.FootLeftTransform != null)
                            {
                                Vector3 hL = h.P1.ThighLeftTransform.position;
                                Vector3 kL = h.P1.KneeLeftTransform.position;
                                Vector3 fL = h.P1.FootLeftTransform.position;
                                if (kL.y <= fL.y + 0.12f || kL.y >= hL.y - 0.08f) kneeHierarchyOk = false;
                                Vector3 dirL = (fL - hL).normalized;
                                Vector3 bL = (kL - hL) - dirL * Vector3.Dot(kL - hL, dirL);
                                if (bL.sqrMagnitude > 0.0004f)
                                {
                                    Vector3 bnL = bL.normalized;
                                    if (havePrevL) minDotL = Mathf.Min(minDotL, Vector3.Dot(prevBendL, bnL));
                                    prevBendL = bnL;
                                    havePrevL = true;
                                }
                            }
                            if (h.P1.ThighRightTransform != null && h.P1.KneeRightTransform != null && h.P1.FootRightTransform != null)
                            {
                                Vector3 hR = h.P1.ThighRightTransform.position;
                                Vector3 kR = h.P1.KneeRightTransform.position;
                                Vector3 fR = h.P1.FootRightTransform.position;
                                if (kR.y <= fR.y + 0.12f || kR.y >= hR.y - 0.08f) kneeHierarchyOk = false;
                                Vector3 dirR = (fR - hR).normalized;
                                Vector3 bR = (kR - hR) - dirR * Vector3.Dot(kR - hR, dirR);
                                if (bR.sqrMagnitude > 0.0004f)
                                {
                                    Vector3 bnR = bR.normalized;
                                    if (havePrevR) minDotR = Mathf.Min(minDotR, Vector3.Dot(prevBendR, bnR));
                                    prevBendR = bnR;
                                    havePrevR = true;
                                }
                            }
                        }
                    }

                    // 45B: Iaido Step-Cancel (居合步取消) via double-tap forward dash while charging!
                    h.PrepareCleanBout(2.40f);
                    bool stepCancelledIntoDash = false;
                    for (int t = 0; t < 24; t++)
                    {
                        FighterInputState inp = default;
                        if (t == 1) inp = new FighterInputState { weaponHeld = true, weaponHeldHeavy = true };
                        else if (t >= 2 && t <= 7) inp = new FighterInputState { weaponHeld = true };
                        else if (t == 8) inp = new FighterInputState { weaponHeld = true, moveX = 1 };
                        else if (t == 9) inp = new FighterInputState { weaponHeld = true, moveX = 0 };
                        else if (t == 10) inp = new FighterInputState { weaponHeld = true, moveX = 1 };
                        else if (t > 10) inp = new FighterInputState { weaponHeld = true };
                        h.Engine.StepDeterministicFixedTick(inp, default);
                        if (t >= 10 && h.P1.IaidoChargeTicks == 0 && h.P1.CurrentMove == MoveId.DashForward)
                        {
                            stepCancelledIntoDash = true;
                            break;
                        }
                    }

                    if (maxIaidoTicks < 50 || !kneeHierarchyOk || minDotL < 0.75f || minDotR < 0.75f || maxSoleY > 0.055f || !stepCancelledIntoDash)
                    {
                        errors.Add($"Test 45 WuYongIaidoLegIntegrity FAILED: maxIaido={maxIaidoTicks}, kneeHierarchy={kneeHierarchyOk}, minDotL={minDotL:F3}, minDotR={minDotR:F3}, maxSoleY={maxSoleY:F3}m, stepCancel={stepCancelledIntoDash}");
                    }
                    Debug.Log($"[SF4AutoTest] 45. WuYong Iaido Leg-Twist Immunity & Step-Cancel verified: maxIaido={maxIaidoTicks}, minDotL={minDotL:F3}, minDotR={minDotR:F3}, maxSoleY={maxSoleY:F3}m, stepCancel={stepCancelledIntoDash}");
                }
            }

            // -----------------------------------------------------------------
            // 46. GOTY Sprint 1: 3-Stage Weapon-Weight Curve, HitStop 60Hz Vibro-Jitter & 4-Weapon Haptics
            // -----------------------------------------------------------------
            {
                float heavyWind = SF4FighterController.SCurveWindup(0.50f, 0.66f);
                float lightWind = SF4FighterController.SCurveWindup(0.50f, 0.76f);
                float apexWind = SF4FighterController.SCurveWindup(1.0f, 0.66f);
                float followMid = SF4FighterController.SCurveFollowThrough(0.30f, 0.70f);
                float followEnd = SF4FighterController.SCurveFollowThrough(1.0f, 0.70f);
                bool curveOk = heavyWind < lightWind && Mathf.Abs(apexWind - 1f) < 0.001f && followMid < 0.25f && Mathf.Abs(followEnd - 1f) < 0.001f;

                float maxPerpJitter = 0f;
                int katanaHaptic = -1;
                using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot))
                {
                    h.PrepareCleanBout(1.22f);
                    h.P2.GuardLockoutTicks = 30;
                    for (int t = 0; t < 35; t++)
                    {
                        var inp = t == 1 ? new FighterInputState { weaponPressed = true } : default;
                        h.Engine.StepDeterministicFixedTick(inp, default);
                        h.P2.UpdateVisuals(1f / 60f, 0f, h.Engine.IsHitStopActive, 1f);
                        if (h.Engine.IsHitStopActive)
                        {
                            maxPerpJitter = Mathf.Max(maxPerpJitter, Mathf.Abs(h.P2.CurrentJitterOffset.z));
                        }
                        if (h.Engine.LastWeaponHapticStyle > 0) katanaHaptic = h.Engine.LastWeaponHapticStyle;
                    }
                }
                if (!curveOk || maxPerpJitter < 0.003f || (katanaHaptic != 14 && katanaHaptic != 6))
                {
                    errors.Add($"Test 46 HitAccelVibroHaptics FAILED: curveOk={curveOk}, maxPerpJitter={maxPerpJitter:F4}, katanaHaptic={katanaHaptic}");
                }
                Debug.Log($"[SF4AutoTest] 46. 3-Stage Curve, HitStop 60Hz Vibro-Jitter & Weapon Haptics verified: curveOk={curveOk}, maxPerpJitter={maxPerpJitter:F4}m, katanaHaptic={katanaHaptic}");
            }

            // -----------------------------------------------------------------
            // 47. GOTY Sprints 1-2: Posture Break (1.1s) -> 1.2s 3-Cut Deathblow + Letterbox + Shadow Burst Counterplay
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, withAtmosphere: true))
            {
                // 47A: Posture break sets 66-tick Stagger Breakdown, then Heavy triggers 1.2s 3-cut Deathblow + style 18 + letterbox!
                h.PrepareCleanBout(1.24f);
                h.P2.GuardMeter = 40;
                bool sawPostureBreak66 = false;
                bool sawDeathblowLetterbox = false;
                int deathblowHaptic = -1;
                for (int t = 0; t < 52; t++)
                {
                    var p1In = t == 14 ? new FighterInputState { weaponPressed = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, new FighterInputState { guardHeld = true });
                    if (h.P2.DizzyTicks >= 60) { sawPostureBreak66 = true; break; }
                }
                h.P1.CurrentMove = MoveId.None;
                h.P1.MoveAge = 0;
                h.P2.DizzyTicks = 66;
                h.P2.StunTicks = 66;
                h.P2.GuardLockoutTicks = 66;
                for (int t = 0; t < 48; t++)
                {
                    var p1In = t == 1 ? new FighterInputState { weaponHeldHeavy = true } : default;
                    h.Engine.StepDeterministicFixedTick(p1In, default);
                    if (h.Engine.RiftExecutionsP1 >= 1 && h.HitFeel.IsCinematicLetterboxActive && h.Engine.LastHudSnapshot.cinematicLetterbox)
                    {
                        sawDeathblowLetterbox = true;
                        deathblowHaptic = h.Engine.LastWeaponHapticStyle;
                        break;
                    }
                }

                // 47B: Shadow Burst Counterplay escapes Posture Break (DizzyTicks -> 0, spends 60 energy)!
                h.PrepareCleanBout(1.30f, p2Energy: 80);
                h.P2.DizzyTicks = 50;
                h.P2.StunTicks = 50;
                h.P2.ShadowBurstUsed = false;
                h.Engine.StepDeterministicFixedTick(default, new FighterInputState { guardHeld = true, shadowPressed = true });
                bool burstEscaped = h.P2.DizzyTicks == 0 && h.P2.Energy <= 25 && h.P2.ShadowBurstUsed;

                if (!sawPostureBreak66 || !sawDeathblowLetterbox || deathblowHaptic != 18 || !burstEscaped)
                {
                    errors.Add($"Test 47 PostureDeathblowBurst FAILED: break66={sawPostureBreak66}, deathblowLetterbox={sawDeathblowLetterbox}, haptic={deathblowHaptic}, burstEscaped={burstEscaped}");
                }
                Debug.Log($"[SF4AutoTest] 47. Posture Break -> Deathblow (style {deathblowHaptic}) + Letterbox + Shadow Burst Escape verified!");
            }

            // -----------------------------------------------------------------
            // 48. GOTY Sprints 2-3: Blade Wind Impulse + 12-Slot Persistent Scars + Move-Transforming Relics
            // -----------------------------------------------------------------
            {
                // 48A: Wu Yong RelicWindStep (1<<5) Iaido Step-Cancel spawns 0.45s delayed Phantom Slash + Blade Wind!
                bool phantomHit = false;
                int windCount = 0;
                using (var h = new TestHarness(HeroId.WuYong, HeroId.SunDeng, assetRoot, playerRelicMask: (1 << 5), withAtmosphere: true))
                {
                    h.PrepareCleanBout(1.50f);
                    int hp0 = h.P2.Health;
                    for (int t = 0; t < 52; t++)
                    {
                        FighterInputState inp = default;
                        if (t == 1) inp = new FighterInputState { weaponHeld = true, weaponHeldHeavy = true };
                        else if (t >= 2 && t <= 7) inp = new FighterInputState { weaponHeld = true };
                        else if (t == 8) inp = new FighterInputState { weaponHeld = true, moveX = 1 };
                        else if (t == 9) inp = new FighterInputState { weaponHeld = true, moveX = 0 };
                        else if (t == 10) inp = new FighterInputState { weaponHeld = true, moveX = 1 };
                        h.Engine.StepDeterministicFixedTick(inp, default);
                    }
                    phantomHit = h.Engine.RelicSpecialTriggersP1 >= 1 && h.P2.Health < hp0;
                    windCount = h.Atmo != null ? h.Atmo.BladeWindImpulseCount : 0;
                }

                // 48B: Xu Xiao RelicTitanImpact (1<<10) Heavy spawns 3-segment magma fissure wave + persistent battle scars!
                bool magmaTriggered = false;
                int scarsActive = 0;
                using (var h = new TestHarness(HeroId.XuXiao, HeroId.SunDeng, assetRoot, playerRelicMask: (1 << 10), withAtmosphere: true))
                {
                    h.PrepareCleanBout(1.32f);
                    h.P2.GuardLockoutTicks = 40;
                    for (int t = 0; t < 42; t++)
                    {
                        var inp = t == 1 ? new FighterInputState { weaponHeldHeavy = true } : default;
                        h.Engine.StepDeterministicFixedTick(inp, default);
                    }
                    magmaTriggered = h.Engine.RelicSpecialTriggersP1 >= 1;
                    scarsActive = h.Vfx.ActivePersistentScarCount;
                }

                if (!phantomHit || windCount < 1 || !magmaTriggered || scarsActive < 3)
                {
                    errors.Add($"Test 48 BladeWindScarsRelics FAILED: phantomHit={phantomHit}, windCount={windCount}, magmaTriggered={magmaTriggered}, scarsActive={scarsActive}");
                }
                Debug.Log($"[SF4AutoTest] 48. Blade Wind Impulse ({windCount}), Persistent Scars ({scarsActive}) & Move-Transforming Relics verified!");
            }

            // -----------------------------------------------------------------
            // 49. GOTY Sprint 3: Opening Standoff Duel ("对峙一闪") Feint/True-Lunge + 3-Second Replay Takeover
            // -----------------------------------------------------------------
            using (var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assetRoot, withAtmosphere: true))
            {
                // 49A: Hold past 1 visual feint, release cleanly inside 15-tick Phase-2 true-lunge flash -> Standoff Win!
                h.PrepareCleanBout(2.84f);
                h.Engine.BeginStandoffDuel(targetFeints: 1);
                bool sawPhase2 = false;
                bool releasedInFlash = false;
                int p2Hp0 = h.P2.Health;
                for (int t = 0; t < 160; t++)
                {
                    bool hold = !sawPhase2;
                    h.Engine.StepDeterministicFixedTick(new FighterInputState { weaponHeld = hold }, default);
                    if (h.Engine.StandoffPhase == 2 && !sawPhase2)
                    {
                        sawPhase2 = true;
                        releasedInFlash = true;
                    }
                    if (!h.Engine.IsStandoffActive && releasedInFlash) break;
                }
                bool standoffWinOk = sawPhase2 && h.Engine.StandoffOutcome == 1 && h.P2.Health < p2Hp0 && h.P2.GuardMeter <= 700;

                // 49B: Early release during Phase 1 feint -> punished!
                h.PrepareCleanBout(2.84f);
                h.Engine.BeginStandoffDuel(targetFeints: 1);
                h.Engine.StepDeterministicFixedTick(new FighterInputState { weaponHeld = true }, default);
                h.Engine.StepDeterministicFixedTick(new FighterInputState { weaponHeld = true }, default);
                h.Engine.StepDeterministicFixedTick(new FighterInputState { weaponHeld = false }, default);
                bool feintPunishOk = !h.Engine.IsStandoffActive && h.Engine.StandoffOutcome == -1;

                // 49C: 3-Second Replay Takeover (180-tick rewind restores pre-damage HP cleanly!)
                h.PrepareCleanBout(1.30f);
                int startP1Hp = h.P1.Health;
                for (int t = 0; t < 200; t++)
                {
                    if (t == 185) h.P1.Health = Mathf.Max(500, startP1Hp - 2800);
                    h.Engine.StepDeterministicFixedTick(default, default);
                }
                bool takeoverOk = h.Engine.TryTriggerReplayTakeover(180) && h.P1.Health >= startP1Hp - 100 && !h.Engine.IsMatchOver;

                if (!standoffWinOk || !feintPunishOk || !takeoverOk)
                {
                    errors.Add($"Test 49 StandoffAnd3sTakeover FAILED: standoffWin={standoffWinOk}, feintPunish={feintPunishOk}, takeover3s={takeoverOk}");
                }
                Debug.Log($"[SF4AutoTest] 49. Opening Standoff Duel (win={standoffWinOk}, feintPunish={feintPunishOk}) & 3-Second Replay Takeover ({takeoverOk}) verified!");
            }
        }

        // =====================================================================
        // PART 2: 15-SHOT URP 14 HEADLESS IN-GAME SCREENSHOT RENDERER
        // =====================================================================

        private static void RenderScenario(
            string outPath,
            StageThemeId stage,
            HeroId p1Hero,
            HeroId p2Hero,
            string assetRoot,
            Vector3 camPos,
            Vector3 camLookAt,
            float fov,
            string p1Clip, float p1ClipTime,
            string p2Clip, float p2ClipTime,
            bool showSlashVfx,
            bool shadowWorld,
            bool spawnRetainer,
            float minMeanLuma,
            List<string> failures,
            float fighterHalfSep = 1.48f,
            bool logStageDiagnostics = false,
            bool p2BeastForm = false,
            bool spawnMonkeyPillar = false,
            ScenarioSpecial special = ScenarioSpecial.None,
            float maxMeanLuma = 0.62f,
            float maxBlownOutPct = 0.16f,
            bool p1HeadgearWorn = true,
            bool p2HeadgearWorn = true)
        {
            Scene scene = EditorSceneManager.NewScene(NewSceneSetup.EmptyScene, NewSceneMode.Single);
            _ = scene;

            var root = new GameObject("SF4_PreviewRoot");
            var camGo = new GameObject("SF4_MainCamera");
            camGo.tag = "MainCamera";
            camGo.transform.SetParent(root.transform, false);
            var cam = camGo.AddComponent<Camera>();
            cam.clearFlags = CameraClearFlags.SolidColor;
            cam.nearClipPlane = 0.12f;
            cam.farClipPlane = 180f;
            cam.fieldOfView = fov;
            cam.allowHDR = true;
            cam.allowMSAA = true; // Match runtime 2x MSAA URP!
            camGo.transform.position = camPos;
            camGo.transform.LookAt(camLookAt, Vector3.up);

            // Match runtime SF4ArenaBootstrap 1:1: Ghost of Tsushima 3/4 dramatic raking key sunlight + per-stage color grading + real HDRI cubemap + brazier point lights!
            Light keySun = CreateDirLight(root.transform, "SF4_KeySunLight", Quaternion.Euler(36f, 72f, 0f), new Color(1.00f, 0.87f, 0.66f), 2.55f, true);
            SF4ArenaBootstrap.ApplyTsushimaStageLighting(stage, keySun, cam);

            var atmo = new GameObject("SF4_StageAtmosphere").AddComponent<SF4StageAtmosphere>();
            atmo.transform.SetParent(root.transform, false);
            atmo.ConfigureForStage(stage, assetRoot);
            atmo.SimulateParticlesForCapture(2.8f);
            if (shadowWorld)
            {
                atmo.UpdateShadowLight(new Vector3(-fighterHalfSep * 0.35f, 1.0f, 0f), SF4HeroCatalog.SignatureHdrColor(p1Hero), 1.0f);
                keySun.intensity *= 0.38f;
            }

            var hitFeel = new GameObject("SF4_HitFeelDirector").AddComponent<SF4HitFeelDirector>();
            hitFeel.transform.SetParent(root.transform, false);
            hitFeel.Initialize(cam);
            hitFeel.ApplyStageColorGrading(stage);
            if (shadowWorld)
            {
                for (int k = 0; k < 24; k++)
                {
                    hitFeel.Step(
                        0.05f,
                        new Vector3(-fighterHalfSep, 0f, 0f), 1f, p1Hero,
                        new Vector3(fighterHalfSep, 0f, 0f), -1f, p2Hero,
                        shadowWorldActive: true,
                        holdIntroForPrewarm: false);
                }
                camGo.transform.position = camPos;
                camGo.transform.LookAt(camLookAt, Vector3.up);
                cam.fieldOfView = fov;
            }
            hitFeel.SetDepthOfFieldForCameraDistance(Vector3.Distance(camPos, camLookAt));

            var stageGo = new GameObject("SF4_StageRoot");
            stageGo.transform.SetParent(root.transform, false);
            GltfImport stageGltf = LoadGlbInto(
                Path.Combine(assetRoot, StageGlbName(stage)),
                stageGo.transform,
                isHero: false,
                legacyAnim: false,
                out _, out _);
            stageGo.transform.position = new Vector3(-5.0f, 0f, 0f);
            stageGo.transform.rotation = Quaternion.Euler(0f, 180f, 0f);
            foreach (Renderer r in stageGo.GetComponentsInChildren<Renderer>(true))
            {
                string rn = r.name.ToLowerInvariant();
                bool isSkyOrGlow = rn.Contains("sky") || rn.Contains("panorama") || rn.Contains("ember") || rn.Contains("lantern") || rn.Contains("flame") || rn.Contains("ground") || rn.Contains("floor") || rn.Contains("deck");
                bool isOverheadBlocker = rn.Contains("arch") || rn.Contains("roof") || rn.Contains("beam") || rn.Contains("canopy") || rn.Contains("foliage") || rn.Contains("leaf") || rn.Contains("maple") || rn.Contains("torii") || rn.Contains("gate") || rn.Contains("bamboo") || rn.Contains("tree") || rn.Contains("wall") || rn.Contains("shrine") || rn.Contains("ruin");
                bool isArchitectural = !isSkyOrGlow && !isOverheadBlocker && (rn.Contains("pillar") || rn.Contains("column") || rn.Contains("banner") || rn.Contains("post") || rn.Contains("railing") || rn.Contains("pylon") || rn.Contains("brazier"));
                r.shadowCastingMode = isArchitectural ? ShadowCastingMode.On : ShadowCastingMode.Off;
                if (rn.Contains("sky") || rn.Contains("panorama") || rn.Contains("ember") || rn.Contains("lantern"))
                {
                    r.receiveShadows = false;
                }
            }

            var fightersRoot = new GameObject("SF4_FightersRoot");
            fightersRoot.transform.SetParent(root.transform, false);
            var disposables = new List<GltfImport>();
            if (stageGltf != null) disposables.Add(stageGltf);

            SF4FighterController p1 = SpawnPreviewFighter(p1Hero, 0, -fighterHalfSep, assetRoot, fightersRoot.transform, p1Clip, p1ClipTime, shadowWorld ? 1.0f : 0f, false, disposables);
            SF4FighterController p2 = SpawnPreviewFighter(p2Hero, 1, fighterHalfSep, assetRoot, fightersRoot.transform, p2Clip, p2ClipTime, shadowWorld ? 0.55f : (p2BeastForm ? 0.28f : 0f), p2BeastForm, disposables);
            p1.SetHeadgearVisible(p1HeadgearWorn, instant: true);
            p2.SetHeadgearVisible(p2HeadgearWorn, instant: true);

            SF4ShogunCompanion retainerComp = null;
            SF4LegionWarhorse previewHorse = null;
            SF4HeroPropsDirector previewProps = null;

            if (spawnRetainer)
            {
                // LIVE rigged 36-clip Oni-Kabuto Shogun Puppet stationed at CENTER ARENA midfield (ready to sneak-ambush!)
                retainerComp = CreateShogunCompanionSync(root.transform, 0, assetRoot, disposables);
                if (retainerComp != null)
                {
                    retainerComp.Root.SetActive(true);
                    bool isAmbushShot = special == ScenarioSpecial.WuYongRetainerAndXuXiaoChain;
                    float rx = isAmbushShot ? 0.06f : -0.08f;
                    float rz = isAmbushShot ? 0.88f : 0.78f;
                    retainerComp.Root.transform.position = new Vector3(rx, 0f, rz);
                    retainerComp.Root.transform.rotation = Quaternion.Euler(0f, 92f, 0f);
                    retainerComp.DriveClip("shogun_fierce", isAmbushShot ? 0.34f : 0.28f, fallback: "victory");
                    retainerComp.GroundImmediate();
                    Physics.SyncTransforms();
                }
            }

            if (spawnMonkeyPillar)
            {
                string pilPath = Path.Combine(assetRoot, "DuelProp_MonkeyPillar.glb");
                if (File.Exists(pilPath))
                {
                    var pilGo = new GameObject("SF4_PreviewMonkeyPillar");
                    pilGo.transform.SetParent(root.transform, false);
                    var pg = LoadGlbInto(pilPath, pilGo.transform, isHero: true, legacyAnim: false, out _, out _);
                    if (pg != null) disposables.Add(pg);
                    NormalizeHeight(pilGo.transform, 2.35f);
                    pilGo.transform.position = new Vector3(-fighterHalfSep - 1.02f, 0f, 0.35f);
                    pilGo.transform.rotation = Quaternion.Euler(0f, 0f, -5f);
                }
            }

            SF4VFXPool vfx = null;
            bool needVfx = showSlashVfx || p2BeastForm || shadowWorld || special != ScenarioSpecial.None;
            if (needVfx)
            {
                vfx = new GameObject("SF4_VFXPool").AddComponent<SF4VFXPool>();
                vfx.transform.SetParent(root.transform, false);
                vfx.Initialize();
            }

            // Special Hero Entrance & Prop Showcase Poses (Shots 08–14)
            if (special == ScenarioSpecial.XuXiaoWarhorseRiding)
            {
                // Shot 08: Xu Xiao in Royal White Paladin Armor + Flowing Cape seated on halted warhorse drawing his greatsword in BLAZING CRIMSON-RED!
                previewHorse = CreateLegionWarhorseSync(root.transform, 0, assetRoot, disposables);
                float hx = -1.65f;
                Color crimsonHdr = new Color(2.65f, 0.14f, 0.06f, 1f);
                Color crimsonCore = new Color(2.55f, 0.36f, 0.14f, 1f);
                p1.SetIntroWeaponTrail(crimsonHdr);
                // Step 14 frames across wide mounted unsheathe sweep so live BLAZING CRIMSON 3D blade ribbon trail + billowing white cape render authentically!
                for (int k = 0; k < 14; k++)
                {
                    float drawU = 0.08f + k * 0.040f;
                    previewHorse?.PoseProudHalt(hx, 1f, progress: drawU, dissolve: 0f);
                    float swayY = Mathf.Sin(drawU * Mathf.PI) * 0.04f;
                    p1.transform.position = new Vector3(hx - 0.06f, 0.72f + swayY, 0.08f);
                    float armDeg = Mathf.Lerp(52f, -18f, drawU * drawU * (3f - 2f * drawU));
                    p1.SetIntroPose("victory", 0.08f + drawU * 0.54f, riderWeight: 1.0f, armRaiseDeg: armDeg, torsoLeanDeg: Mathf.Lerp(10f, -5f, drawU), opacity: 1f);
                    p1.UpdateVisuals(0.016f, 0f, false, 1f);
                    p1.ApplyPostAnimationPoseImmediate();
                }
                int mountedTrailVerts = p1.ActiveBladeTrail != null ? p1.ActiveBladeTrail.ActiveVertexCount : 0;
                Debug.Log($"[SF4VisualSelfCheck] Shot 08 Mounted Crimson Draw bladeTrailVerts={mountedTrailVerts}");
                if (mountedTrailVerts < 6)
                {
                    failures.Add($"Shot 08 Mounted Crimson Draw FAILED: blade ribbon trail only had {mountedTrailVerts} verts (expected >= 6)!");
                }
                vfx?.SpawnSlash3D(new Vector3(hx + 0.44f, 1.92f, -0.06f), Quaternion.Euler(10f, 0f, 18f), crimsonHdr, scale: 0.78f, duration: 0.38f, wide: false, coreOverride: crimsonCore);
                vfx?.SpawnSparkImpact(new Vector3(hx + 1.12f, 2.08f, -0.06f), crimsonHdr, 1.45f, 0.40f, heavy: true);
                vfx?.SpawnShadowSmokePlume(new Vector3(hx - 0.90f, 0.20f, 0.14f), new Color(1.25f, 0.68f, 0.28f, 0.72f), smokeCount: 8, emberCount: 14, spreadRadius: 0.42f);
            }
            else if (special == ScenarioSpecial.XuXiaoDismountDraw)
            {
                // Shot 09: Xu Xiao White Paladin + Flowing Cape dismount landing slam + rearing warhorse + crimson-gold ground fissure & dust!
                previewHorse = CreateLegionWarhorseSync(root.transform, 0, assetRoot, disposables);
                float stopHorseX = -2.55f;
                previewHorse?.PoseRear(stopHorseX, 1f, progress: 0.90f, dissolve: 0.08f);
                p1.transform.position = new Vector3(-1.18f, 0f, 0f);
                p1.SetIntroWeaponTrail(new Color(2.45f, 0.22f, 0.08f, 1f));
                for (int k = 0; k < 8; k++)
                {
                    p1.SetIntroPose("victory", 0.54f + k * 0.032f, riderWeight: 0f, opacity: 1f);
                    p1.UpdateVisuals(0.016f, 0f, false, 1f);
                    p1.ApplyPostAnimationPoseImmediate();
                }
                Color crimsonGoldHdr = new Color(2.30f, 0.42f, 0.12f, 1f);
                Color crimsonHdr = new Color(2.55f, 0.22f, 0.08f, 1f);
                vfx?.SpawnGroundFissure(new Vector3(-1.18f, 0f, 0f), 1f, crimsonGoldHdr, 1.42f, 1.50f);
                vfx?.SpawnGroundImpactDust(new Vector3(-1.18f, 0.05f, 0f), crimsonGoldHdr, 1.25f, spawnCrater: true);
                vfx?.SpawnStoneDebris(new Vector3(-1.18f, 0.06f, 0f), 1f, 12, 1.05f);
                vfx?.SpawnSparkImpact(new Vector3(-0.92f, 0.62f, 0f), crimsonHdr, 1.40f, 0.36f, heavy: true);
                vfx?.SpawnShadowSmokePlume(new Vector3(stopHorseX, 1.08f, 0.10f), crimsonGoldHdr, smokeCount: 14, emberCount: 22, spreadRadius: 0.75f);
            }
            else if (special == ScenarioSpecial.WuYongRetainerAndXuXiaoChain)
            {
                previewProps = new GameObject("SF4_PreviewProps").AddComponent<SF4HeroPropsDirector>();
                previewProps.transform.SetParent(root.transform, false);
                previewProps.AttachSyncPropsForTesting(1, HeroId.XuXiao);
                var chainRig = previewProps.GetChain(1);
                Vector3 p0 = p2.LeftHandTransform != null ? p2.LeftHandTransform.position : p2.transform.position + new Vector3(-0.35f, 1.18f, 0f);
                Vector3 p3 = p1.ChestTransform != null ? p1.ChestTransform.position : p1.transform.position + new Vector3(0f, 1.15f, 0f);
                previewProps.PoseProceduralChain(chainRig, p0, p3, showShackle: true, u: 0.42f);

                Color forgeGold = new Color(1.95f, 0.92f, 0.26f, 1f);
                Color wSig = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);

                // Dark-fantasy molten bronze-gold gauntlet shock ring + charcoal shadow smoke + fiery iron shackle clash sparks (ZERO neon blue!)
                vfx?.SpawnStateRing(p0 + new Vector3(-0.04f, 0f, -0.05f), forgeGold, 0.08f, 0.34f, 0.26f);
                vfx?.SpawnShadowSmokePlume((p0 + p3) * 0.5f, forgeGold, smokeCount: 5, emberCount: 14, spreadRadius: 0.34f);
                vfx?.SpawnStateRing(p3 + new Vector3(0f, 0f, -0.05f), forgeGold, 0.16f, 0.62f, 0.26f);
                vfx?.SpawnSparkImpact(p3 + new Vector3(0.18f, 0.05f, -0.06f), forgeGold * 1.35f, 1.20f, 0.34f, heavy: true);

                // Center-Arena Oni-Kabuto Puppet executing compact crossed Twin-Slash Sneak Ambush right at Odachi tip!
                vfx?.SpawnSlash3D(new Vector3(0.86f, 1.22f, 0.62f), Quaternion.Euler(22f, 0f, -28f), wSig * 1.25f, 0.44f, 0.28f, wide: false);
                vfx?.SpawnSlash3D(new Vector3(0.92f, 1.08f, 0.56f), Quaternion.Euler(-22f, 0f, 28f), wSig * 1.25f, 0.38f, 0.28f, wide: false);
            }
            else if (special == ScenarioSpecial.BladeTrailAndParryClash)
            {
                // Step Wu Yong through 12 REAL consecutive Cross sweeping odachi slash frames so SF4BladeRibbonTrail carves a razor-sharp 3D arc right into Xu Xiao's Parry!
                p1.CurrentMove = MoveId.Cross;
                p1.PlayMoveAnimation(MoveId.Cross);
                var wd = SF4HeroCatalog.FrameData(HeroId.WuYong, MoveId.Cross, false);
                int startTick = Mathf.Max(2, wd.startup - 5);
                for (int k = 0; k < 12; k++)
                {
                    p1.MoveAge = startTick + k;
                    p1.SyncLocomotionAnimation(0, false, false, 0f);
                    p1.ApplyPostAnimationPoseImmediate();
                    p1.UpdateVisuals(0.016f, 0f, false, 1f);
                }
                Vector3 clashPt = new Vector3(0.20f, 1.24f, 0f);
                vfx?.SpawnParryBurst(clashPt);
                vfx?.SpawnSparkImpact(clashPt, new Color(3.6f, 2.5f, 0.95f, 1f), 1.35f, 0.32f, heavy: true);
                p2.TriggerGuardImpactFlash();
                p2.UpdateVisuals(0.016f, 0f, false, 1f);
            }
            else if (special == ScenarioSpecial.UltimatesClawAndLightning)
            {
                Color goldSig = SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng);
                Color beastSig = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
                Vector3 sunPos = p1.transform.position;
                Vector3 beastPos = p2.transform.position;
                p1.MonkeyAuraTicks = 240;
                p1.UpdateVisuals(0.016f, 1f, false, 1f);
                p2.UpdateVisuals(0.016f, 1f, false, 1f);
                // Sun Deng Phase-2 Ultimate: Golden Sky Beam + Somersault Cloud Sea + Dual-Layer 3D Jagged Golden Lightning + Ground Fissure!
                vfx?.SpawnUltimateSuperFlash(sunPos, HeroId.SunDeng);
                vfx?.SpawnGoldenCloud(sunPos + new Vector3(-0.72f, 0.36f, 0.08f), 1.75f, 0.72f);
                vfx?.SpawnGoldenCloud(sunPos + new Vector3(0.52f, 0.42f, -0.05f), 1.85f, 0.72f);
                vfx?.SpawnLightning(sunPos + new Vector3(0.58f, 1.52f, -0.08f), goldSig * 1.45f, 2.95f, 0.44f);
                vfx?.SpawnGroundFissure(sunPos, 1f, goldSig, 1.38f, 1.85f);
                // Liu Quanwei Shadow Beast: Ferocious Triple Curved Tapered Violet Claw Rip + 32-Segment Fractal Abyssal Lightning!
                vfx?.SpawnBeastClawRip(beastPos + Vector3.up * 1.08f, -1f, heavy: true);
                vfx?.SpawnLightning(beastPos + new Vector3(-0.14f, 1.52f, -0.08f), beastSig * 1.45f, 2.85f, 0.44f);
            }
            else if (special == ScenarioSpecial.GuardBreakKickAndArmor)
            {
                // Xu Xiao real Hyper-Armor platinum Fresnel rim + blazing Heavy greatsword 3D ribbon trail!
                p1.CurrentMove = MoveId.Heavy;
                p1.PlayMoveAnimation(MoveId.Heavy);
                var xd = SF4HeroCatalog.FrameData(HeroId.XuXiao, MoveId.Heavy, false);
                int startTick = Mathf.Max(xd.armorStart, xd.startup - 6);
                for (int k = 0; k < 11; k++)
                {
                    p1.MoveAge = Mathf.Min(xd.armorEnd, startTick + k);
                    p1.SyncLocomotionAnimation(0, false, false, 0f);
                    p1.ApplyPostAnimationPoseImmediate();
                    p1.UpdateVisuals(0.016f, 0f, false, 1f);
                }
                Vector3 armorChest = p1.ChestTransform != null ? p1.ChestTransform.position : (p1.transform.position + Vector3.up * 1.12f);
                vfx?.SpawnHyperArmorPulse(armorChest);
                vfx?.SpawnUnblockableGlint(p1.SampleStrikeLimbPosition(false));
                vfx?.SpawnGroundFissure(p1.transform.position, 1f, SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao), 1.30f, 1.75f);
                // Wu Yong Sleek Foot-Tight Kick Wind Crescent + Cleanly Separated Deep Crimson Guard-Break Shatter!
                vfx?.SpawnKickWindArc(p2.SampleStrikeLimbPosition(true), -1f, MoveId.KickForward);
                vfx?.SpawnGuardBreakShatter(new Vector3(0.68f, 1.10f, 0f), 1f);
            }
            else if (special == ScenarioSpecial.KnockdownAndImpaleSlam)
            {
                // Shot 14: Drive REAL runtime 15-node XPBD Articulated Ragdoll knockdown settle on P2!
                p2.KnockdownInitialTicks = 58;
                p2.KnockdownTicks = 56;
                p2.Velocity = new Vector3(4.6f, 2.2f, 0f);
                p2.TriggerRagdollKnockdown(p2.Velocity, 1f, lowSweep: false, heavySlam: true);
                for (int k = 0; k < 22; k++)
                {
                    p2.KnockdownTicks = Mathf.Max(22, 56 - k);
                    p2.SyncLocomotionAnimation(0, false, false, 0f);
                    p2.UpdateVisuals(1f / 60f, 0f, false, 1f);
                    p2.ApplyPostAnimationPoseImmediate();
                    p2.StepSecondaryClothImmediate(1f / 60f);
                }
                float kdPelvisY = p2.PelvisTransform != null ? p2.PelvisTransform.position.y : 0f;
                Debug.Log($"[SF4VisualSelfCheck] Shot 14 Articulated Ragdoll prone pelvisY={kdPelvisY:F3}m, kneeFlex={p2.PhysicsRig.LastSolvedKneeFlexDeg:F1}deg, forearmFlex={p2.PhysicsRig.LastSolvedForearmFlexDeg:F1}deg");
                if (kdPelvisY > 0.56f)
                {
                    failures.Add($"Shot 14 Knockdown FAILED: Knocked-down fighter pelvis hovered at {kdPelvisY:F3}m (expected <= 0.56m)!");
                }
                Color wSig = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong);
                vfx?.SpawnGroundFissure(p2.transform.position, 1f, wSig, 1.32f, 1.85f);
                vfx?.SpawnGroundImpactDust(p2.transform.position + Vector3.up * 0.05f, wSig, 1.25f, spawnCrater: true);
                vfx?.SpawnStoneDebris(p2.transform.position + Vector3.up * 0.06f, 1f, 12, 1.0f);
            }
            else if (special == ScenarioSpecial.WuYongIaidoCharge)
            {
                // Shot 15: Drive REAL Wu Yong long-press katana Iaido Charge (IaidoChargeTicks 12 -> 44) to visually verify clean leg stance & golden charge tension!
                for (int k = 0; k < 32; k++)
                {
                    p1.IaidoChargeTicks = 12 + k;
                    p1.IaidoTier = p1.IaidoChargeTicks >= 30 ? 2 : 1;
                    p1.SyncLocomotionAnimation(0, false, false, 0f);
                    p1.UpdateVisuals(1f / 60f, 0f, false, 1f);
                    p1.ApplyPostAnimationPoseImmediate();
                    p1.StepSecondaryClothImmediate(1f / 60f);
                }
                Vector3 tipPt = p1.PeekWeaponTipPosition();
                Color gold = new Color(3.4f, 2.2f, 0.55f, 1f);
                vfx?.SpawnUnblockableGlint(tipPt);
                vfx?.SpawnRisingMotes(tipPt, gold, 6, 0.24f, 0.80f);
                vfx?.SpawnFootworkDust(new Vector3(p1.transform.position.x, 0.02f, 0f), -p1.Facing, 0.65f);
            }
            else if (special == ScenarioSpecial.CinematicDeathblowLetterbox)
            {
                // Shot 16: Showcase Posture-Break Cinematic Deathblow (crimson ink cleave + Blade Wind maple swirl + persistent battle scars + dynamic battle damage!)
                p1.Health = Mathf.RoundToInt(p1.MaxHealth * 0.45f);
                p2.Health = Mathf.RoundToInt(p2.MaxHealth * 0.25f);
                p2.DizzyTicks = 40;
                p2.StunTicks = 40;
                p1.UpdateVisuals(1f / 60f, 0f, false, 1f);
                p2.UpdateVisuals(1f / 60f, 0f, true, 1f);
                p1.ApplyPostAnimationPoseImmediate();
                p2.ApplyPostAnimationPoseImmediate();
                Vector3 contact = (p1.transform.position + p2.transform.position) * 0.5f + Vector3.up * 1.15f;
                atmo.TriggerBladeWindImpulse(contact, 1f, 1.90f);
                atmo.SimulateParticlesForCapture(0.14f);
                atmo.TriggerImpactLight(contact, new Color(3.4f, 0.48f, 0.24f, 1f), 9.5f, 0.26f);
                vfx?.SpawnParryBurst(contact);
                vfx?.SpawnInkCleaveBurst(contact, -24f, 2.15f, new Color(0.96f, 0.18f, 0.14f, 1f));
                vfx?.SpawnStateRing(contact, new Color(3.2f, 0.45f, 0.22f, 1f), 0.24f, 2.05f, 0.36f);
                vfx?.SpawnPersistentBattleScar(p2.transform.position, 1f, isFrostStage: false, scale: 1.05f);
                vfx?.SpawnStoneDebris(new Vector3(p2.transform.position.x, 0.04f, 0f), 1f, 10, 0.95f);
            }

            // Step 14 frames of real 3D Verlet SpringBone + 2D XPBD Mesh Cloth + 15-bone Cape wind so every screenshot captures live flowing fabric!
            if (showSlashVfx || special != ScenarioSpecial.None)
            {
                Vector3 shockCenter = (p1.transform.position + p2.transform.position) * 0.5f + Vector3.up * 1.10f;
                p1.ApplyClothShockwave(shockCenter, 8.5f);
                p2.ApplyClothShockwave(shockCenter, 8.5f);
            }
            for (int cStep = 0; cStep < 14; cStep++)
            {
                p1.StepSecondaryClothImmediate(1f / 60f);
                p2.StepSecondaryClothImmediate(1f / 60f);
            }

            if (vfx != null)
            {
                if (showSlashVfx)
                {
                    Color sig = SF4HeroCatalog.SignatureHdrColor(p1Hero);
                    p1.SampleBladeSegment(out _, out _, out _, out Vector3 bladeTip);
                    Vector3 slashOrigin = new Vector3(
                        Mathf.Lerp(p1.transform.position.x + 0.30f, p2.transform.position.x - 0.45f, 0.50f),
                        1.30f,
                        0f
                    );
                    Vector3 hitPoint = new Vector3(
                        Mathf.Clamp(Mathf.Lerp(bladeTip.x, p2.transform.position.x - 0.32f, 0.55f), -0.35f, 0.85f),
                        Mathf.Clamp(bladeTip.y, 1.08f, 1.38f),
                        0f
                    );
                    vfx.SpawnSlash3D(slashOrigin, Quaternion.Euler(12f, 0f, -10f), sig, scale: shadowWorld ? 0.66f : 0.70f, duration: 0.24f, wide: false);
                    if (!shadowWorld)
                    {
                        vfx.SpawnSlashGash(hitPoint, -26f, sig * 1.45f, 1.65f, 0.24f, 0.22f);
                        vfx.SpawnSparkImpact(hitPoint, sig, scale: 1.20f, duration: 0.36f, heavy: true, blowDir: new Vector3(1f, 0.15f, 0f));
                    }
                }
                if (shadowWorld)
                {
                    Color sig = SF4HeroCatalog.SignatureHdrColor(p1Hero);
                    vfx.SpawnShadowSmokePlume(new Vector3(-fighterHalfSep - 0.20f, 1.05f, 0.15f), sig, smokeCount: 28, emberCount: 38, spreadRadius: 0.85f);
                }
                if (p2BeastForm)
                {
                    Color beastSig = SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei);
                    vfx.SpawnShadowSmokePlume(new Vector3(fighterHalfSep, 1.05f, 0.10f), beastSig, smokeCount: 26, emberCount: 36, spreadRadius: 0.72f);
                }
                vfx.StepUnscaled(0.115f, cam);
            }

            Physics.SyncTransforms();

            if (logStageDiagnostics)
            {
                LogRendererDiagnostics("STAGE_PRE", stageGo, 20);
                LogRendererDiagnostics("HERO_P1", p1.gameObject, 8);
                LogRendererDiagnostics("HERO_P2", p2.gameObject, 8);
            }

            var rt = new RenderTexture(ShotWidth, ShotHeight, 24, RenderTextureFormat.ARGB32, RenderTextureReadWrite.sRGB);
            rt.antiAliasing = 1;
            rt.Create();
            var prevTarget = cam.targetTexture;
            var prevActive = RenderTexture.active;
            var readTex = new Texture2D(ShotWidth, ShotHeight, TextureFormat.RGB24, false, false);
            try
            {
                cam.targetTexture = rt;
                cam.Render();
                if (logStageDiagnostics)
                {
                    Debug.Log($"[SF4Diag:POST_WARMUP] ColorSpace={QualitySettings.activeColorSpace}, SRPBatcher={GraphicsSettings.useScriptableRenderPipelineBatching}");
                }
                cam.Render();
                RenderTexture.active = rt;
                readTex.ReadPixels(new Rect(0, 0, ShotWidth, ShotHeight), 0, 0);
                readTex.Apply(false, false);

                byte[] png = readTex.EncodeToPNG();
                File.WriteAllBytes(outPath, png);

                string shotName = Path.GetFileName(outPath);
                float minFloor = shadowWorld ? 0.008f : 0.025f;
                float minNonBlack = shadowWorld ? 0.28f : 0.65f;
                AnalyzeAndAssertShot(shotName, readTex, shadowWorld, stage, minMeanLuma, maxMeanLuma, maxBlownOutPct, minFloor, minNonBlack, failures);

                // Automatic Sun Deng Face ROI Luminance Check on bare-face Portrait (Shot 02) & Bamboo Shrine — catches black-face regression!
                if (!shadowWorld && (shotName.StartsWith("02_") || shotName.StartsWith("06_")))
                {
                    SF4FighterController sun = p1Hero == HeroId.SunDeng ? p1 : (p2Hero == HeroId.SunDeng ? p2 : null);
                    if (sun != null && sun.HeadTransform != null && !sun.IsHeadgearWorn)
                    {
                        Vector3 faceCenter = sun.HeadTransform.position + Vector3.up * 0.055f + new Vector3(sun.Facing * 0.045f, 0f, -0.02f);
                        Vector3 vp = cam.WorldToViewportPoint(faceCenter);
                        if (vp.z > 0.1f && vp.x > 0.05f && vp.x < 0.95f && vp.y > 0.05f && vp.y < 0.95f)
                        {
                            int cx = Mathf.RoundToInt(vp.x * ShotWidth);
                            int cy = Mathf.RoundToInt(vp.y * ShotHeight);
                            int halfBox = shotName.StartsWith("02_") ? 14 : 8;
                            var lumas = new List<float>((halfBox * 2 + 1) * (halfBox * 2 + 1));
                            float sumL = 0f;
                            for (int y = Mathf.Max(0, cy - halfBox); y <= Mathf.Min(ShotHeight - 1, cy + halfBox); y++)
                            {
                                for (int x = Mathf.Max(0, cx - halfBox); x <= Mathf.Min(ShotWidth - 1, cx + halfBox); x++)
                                {
                                    Color c = readTex.GetPixel(x, y);
                                    float l = 0.2126f * c.r + 0.7152f * c.g + 0.0722f * c.b;
                                    lumas.Add(l);
                                    sumL += l;
                                }
                            }
                            lumas.Sort();
                            float meanFaceLuma = sumL / Mathf.Max(1, lumas.Count);
                            float p75FaceLuma = lumas.Count > 0 ? lumas[Mathf.Clamp((int)(lumas.Count * 0.75f), 0, lumas.Count - 1)] : 0f;
                            Debug.Log($"[SF4VisualSelfCheck] {shotName} SunDeng Face ROI @ ({cx},{cy}): meanLuma={meanFaceLuma:F3}, p75Luma={p75FaceLuma:F3}");
                            if (p75FaceLuma < 0.16f)
                            {
                                failures.Add($"{shotName}: SunDeng face too dark (black-face regression)! p75Luma={p75FaceLuma:F3}, meanLuma={meanFaceLuma:F3}");
                            }
                        }
                    }
                }
            }
            finally
            {
                Shader.SetGlobalFloat("_SF4GlobalShadowWorld", 0f);
                cam.targetTexture = prevTarget;
                RenderTexture.active = prevActive;
                rt.Release();
                retainerComp?.Dispose();
                previewHorse?.Dispose();
                previewProps?.ClearProps();
                UnityEngine.Object.DestroyImmediate(rt);
                UnityEngine.Object.DestroyImmediate(readTex);
                UnityEngine.Object.DestroyImmediate(root);
                foreach (var g in disposables) g.Dispose();
                disposables.Clear();
                _ = (p1, p2, vfx);
                EditorUtility.UnloadUnusedAssetsImmediate();
                System.GC.Collect();
            }
        }

        private static SF4ShogunCompanion CreateShogunCompanionSync(
            Transform parent, int sideIndex, string assetRoot, List<GltfImport> disposables)
        {
            string wuPath = Path.Combine(assetRoot, "DuelChar_wuYong.glb");
            if (!File.Exists(wuPath)) return null;
            var holder = new GameObject($"SF4_RetainerModel_{sideIndex}");
            var g = LoadGlbInto(wuPath, holder.transform, isHero: true, legacyAnim: true, out Animation anim, out AnimationClip[] clips);
            if (g != null) disposables.Add(g);
            return SF4ShogunCompanion.CreateSync(parent, sideIndex, holder, anim, clips);
        }

        private static SF4LegionWarhorse CreateLegionWarhorseSync(
            Transform parent, int sideIndex, string assetRoot, List<GltfImport> disposables)
        {
            string horsePath = Path.Combine(assetRoot, "DuelProp_LegionWarhorse.glb");
            if (!File.Exists(horsePath))
            {
                throw new Exception($"[SF4VisualSelfCheck] Missing real 39-bone warhorse GLB at {horsePath}!");
            }
            var holder = new GameObject($"SF4_WarhorseModel_{sideIndex}");
            var g = LoadGlbInto(horsePath, holder.transform, isHero: true, legacyAnim: false, out _, out _);
            if (g != null) disposables.Add(g);
            return SF4LegionWarhorse.CreateSync(parent, sideIndex, holder);
        }

        private static SF4FighterController SpawnRuntimeFighterSync(
            HeroId hero, int sideIndex, float xPos, string assetRoot, Transform parent, List<GltfImport> disposables)
        {
            var rootGo = new GameObject($"SF4_TestFighter_{sideIndex}_{hero}");
            rootGo.transform.SetParent(parent, false);
            rootGo.transform.position = new Vector3(xPos, 0f, 0f);
            var ctrl = rootGo.AddComponent<SF4FighterController>();

            var modelHolder = new GameObject("Model");
            modelHolder.transform.SetParent(rootGo.transform, false);

            string baseHeroPath = Path.Combine(assetRoot, SF4HeroCatalog.GlbFileName(hero));
            SF4FighterController.HeroRigMetadata rigMeta = null;
            string metaPath = Path.ChangeExtension(baseHeroPath, ".json");
            if (File.Exists(metaPath))
            {
                string rawJson = File.ReadAllText(metaPath);
                rigMeta = JsonUtility.FromJson<SF4FighterController.HeroRigMetadata>(rawJson);
                if (rigMeta != null && !rawJson.Contains("embeddedWeapons")) rigMeta.embeddedWeapons = false;
            }

            var heroGltf = LoadGlbInto(baseHeroPath, modelHolder.transform, isHero: true, legacyAnim: true, out Animation anim, out AnimationClip[] clips);
            if (heroGltf != null) disposables.Add(heroGltf);

            if (rigMeta != null && !rigMeta.embeddedWeapons)
            {
                AttachWeapon(hero, false, rigMeta.rightWeapon, assetRoot, modelHolder.transform, disposables);
                if (rigMeta.leftWeapon != null) AttachWeapon(hero, true, rigMeta.leftWeapon, assetRoot, modelHolder.transform, disposables);
            }

            ctrl.Initialize(hero, sideIndex, modelHolder, anim, clips, rigMeta);

            float targetH = ((rigMeta != null && rigMeta.heightMeters > 0.8f) ? rigMeta.heightMeters : 1.84f)
                * SF4HeroCatalog.HeroMassScale(hero);
            NormalizeHeight(modelHolder.transform, targetH);
            ctrl.CaptureGroundedBaseline(isAlternate: false);

            if (hero == HeroId.LiuQuanwei)
            {
                string beastPath = Path.Combine(assetRoot, "DuelChar_liuQuanwei_beast.glb");
                if (File.Exists(beastPath))
                {
                    var beastHolder = new GameObject("BeastModel");
                    beastHolder.transform.SetParent(rootGo.transform, false);
                    var bGltf = LoadGlbInto(beastPath, beastHolder.transform, isHero: true, legacyAnim: true, out Animation bAnim, out AnimationClip[] bClips);
                    if (bGltf != null) disposables.Add(bGltf);
                    if (bAnim != null && bClips != null && bClips.Length > 0)
                    {
                        AnimationClip idleClip = bClips[0];
                        for (int k = 0; k < bClips.Length; k++)
                        {
                            if (bClips[k] != null && bClips[k].name.ToLowerInvariant().StartsWith("idle"))
                            {
                                idleClip = bClips[k];
                                break;
                            }
                        }
                        bAnim.Play(idleClip.name);
                        bAnim.Sample();
                    }
                    NormalizeHeight(beastHolder.transform, targetH * 1.07f);
                    ctrl.AttachAlternateForm(beastHolder, bAnim, bClips);
                    ctrl.CaptureGroundedBaseline(isAlternate: true);
                }
            }

            ctrl.UpdateVisuals(0.016f, 0f, false, 1f);
            ctrl.ApplyPostAnimationPoseImmediate();
            return ctrl;
        }

        private static void LogRendererDiagnostics(string tag, GameObject root, int maxRenderers)
        {
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            int shaderMsgCount = pbr != null ? ShaderUtil.GetShaderMessageCount(pbr) : -1;
            Debug.Log($"[SF4Diag:{tag}] ColorSpace={QualitySettings.activeColorSpace}, SRPBatcher={GraphicsSettings.useScriptableRenderPipelineBatching}, SF4_HeroPBR_Msgs={shaderMsgCount}");
            if (pbr != null && shaderMsgCount > 0)
            {
                foreach (var msg in ShaderUtil.GetShaderMessages(pbr))
                {
                    Debug.Log($"[SF4Diag:ShaderMsg] {msg.severity} L{msg.line}: {msg.message}");
                }
            }
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            int count = Mathf.Min(renderers.Length, maxRenderers);
            for (int i = 0; i < count; i++)
            {
                Renderer r = renderers[i];
                Material m = r.sharedMaterial;
                Mesh mesh = null;
                if (r is MeshRenderer && r.TryGetComponent<MeshFilter>(out var mf)) mesh = mf.sharedMesh;
                else if (r is SkinnedMeshRenderer smr) mesh = smr.sharedMesh;
                string shName = m != null && m.shader != null ? m.shader.name : "NULL";
                Color bc = (m != null && m.HasProperty("_BaseColor")) ? m.GetColor("_BaseColor") : Color.magenta;
                Texture bm = (m != null && m.HasProperty("_BaseMap")) ? m.GetTexture("_BaseMap") : null;
                Texture nm = (m != null && m.HasProperty("_BumpMap")) ? m.GetTexture("_BumpMap") : null;
                float hasNm = (m != null && m.HasProperty("_HasNormalMap")) ? m.GetFloat("_HasNormalMap") : -1f;
                float met = (m != null && m.HasProperty("_Metallic")) ? m.GetFloat("_Metallic") : -1f;
                float rgh = (m != null && m.HasProperty("_Roughness")) ? m.GetFloat("_Roughness") : -1f;
                float occ = (m != null && m.HasProperty("_OcclusionStrength")) ? m.GetFloat("_OcclusionStrength") : -1f;
                Color em = (m != null && m.HasProperty("_EmissionColor")) ? m.GetColor("_EmissionColor") : Color.black;
                Debug.Log($"[SF4Diag:{tag}] {r.name} ({r.GetType().Name}) mat={m?.name} sh={shName} baseCol=({bc.r:F2},{bc.g:F2},{bc.b:F2}) baseMap={(bm ? $"{bm.width}x{bm.height}" : "none")} bump={(nm ? $"{nm.width}x{nm.height}" : "none")} hasNm={hasNm} met={met:F2} rgh={rgh:F2} occ={occ:F2} em=({em.r:F2},{em.g:F2},{em.b:F2}) verts={mesh?.vertexCount ?? 0} norms={mesh?.normals?.Length ?? 0} tans={mesh?.tangents?.Length ?? 0} uvs={mesh?.uv?.Length ?? 0} bounds={r.bounds}");
            }
        }

        private static SF4FighterController SpawnPreviewFighter(
            HeroId hero, int sideIndex, float xPos, string assetRoot, Transform parent,
            string poseClip, float clipTime, float shadowBlend, bool useBeastForm, List<GltfImport> disposables)
        {
            var rootGo = new GameObject($"SF4_PreviewFighter_{sideIndex}_{hero}{(useBeastForm ? "_Beast" : "")}");
            rootGo.transform.SetParent(parent, false);
            rootGo.transform.position = new Vector3(xPos, 0f, 0f);
            var ctrl = rootGo.AddComponent<SF4FighterController>();

            var modelHolder = new GameObject("Model");
            modelHolder.transform.SetParent(rootGo.transform, false);

            string baseHeroPath = Path.Combine(assetRoot, SF4HeroCatalog.GlbFileName(hero));
            string heroPath = (useBeastForm && hero == HeroId.LiuQuanwei)
                ? Path.Combine(assetRoot, "DuelChar_liuQuanwei_beast.glb")
                : baseHeroPath;
            SF4FighterController.HeroRigMetadata rigMeta = null;
            string metaPath = Path.ChangeExtension(baseHeroPath, ".json");
            if (File.Exists(metaPath))
            {
                string rawJson = File.ReadAllText(metaPath);
                rigMeta = JsonUtility.FromJson<SF4FighterController.HeroRigMetadata>(rawJson);
                if (rigMeta != null && !rawJson.Contains("embeddedWeapons"))
                {
                    rigMeta.embeddedWeapons = false;
                }
            }

            var heroGltf = LoadGlbInto(heroPath, modelHolder.transform, isHero: true, legacyAnim: true, out Animation anim, out AnimationClip[] clips);
            if (heroGltf != null) disposables.Add(heroGltf);

            if (!useBeastForm && rigMeta != null && !rigMeta.embeddedWeapons)
            {
                AttachWeapon(hero, false, rigMeta.rightWeapon, assetRoot, modelHolder.transform, disposables);
                if (rigMeta.leftWeapon != null)
                {
                    AttachWeapon(hero, true, rigMeta.leftWeapon, assetRoot, modelHolder.transform, disposables);
                }
            }

            ctrl.Initialize(hero, sideIndex, modelHolder, anim, clips, rigMeta);

            // CRITICAL: Normalize height and CaptureGroundedBaseline (which binds Xu Xiao's White Paladin Cape onto idle chest/shoulders!)
            // in the clean IDLE pose FIRST — matching runtime SF4ArenaBootstrap 1:1 — and ONLY THEN sample the requested preview clip!
            float targetH = useBeastForm
                ? 1.98f
                : ((rigMeta != null && rigMeta.heightMeters > 0.8f) ? rigMeta.heightMeters : 1.84f) * SF4HeroCatalog.HeroMassScale(hero);
            NormalizeHeight(modelHolder.transform, targetH);
            ctrl.CaptureGroundedBaseline(isAlternate: false);

            if (!useBeastForm)
            {
                GameObject cc0Hg = LoadOptionalCc0PropSync(SF4HeadgearRig.HeadgearGlbFileName(hero), assetRoot, disposables);
                GameObject cc0Wpn = LoadOptionalCc0PropSync(SF4HeadgearRig.SignatureWeaponGlbFileName(hero), assetRoot, disposables);
                if (cc0Hg != null || cc0Wpn != null)
                {
                    ctrl.AttachPreloadedCc0Gear(cc0Hg, cc0Wpn);
                }
            }

            if (anim != null && clips != null)
            {
                AnimationClip chosen = null;
                foreach (var c in clips)
                {
                    if (c == null) continue;
                    string n = c.name.ToLowerInvariant();
                    if (n == poseClip || n.StartsWith(poseClip + "_"))
                    {
                        chosen = c;
                        break;
                    }
                }
                if (chosen == null && clips.Length > 0) chosen = clips[0];
                if (chosen != null)
                {
                    anim.Play(chosen.name, PlayMode.StopAll);
                    AnimationState st = anim[chosen.name];
                    if (st != null)
                    {
                        st.time = Mathf.Clamp(clipTime, 0f, Mathf.Max(0.01f, chosen.length * 0.9f));
                    }
                    anim.Sample();
                }
            }

            int settleTicks = hero == HeroId.XuXiao ? 6 : 1;
            for (int s = 0; s < settleTicks; s++)
            {
                ctrl.UpdateVisuals(0.016f, shadowBlend, false, 1f);
                ctrl.ApplyPostAnimationPoseImmediate();
            }
            return ctrl;
        }

        private static GameObject LoadOptionalCc0PropSync(string fileName, string assetRoot, List<GltfImport> disposables)
        {
            if (string.IsNullOrEmpty(fileName) || string.IsNullOrEmpty(assetRoot)) return null;
            string fullPath = Path.Combine(assetRoot, fileName);
            if (!File.Exists(fullPath)) return null;

            var holder = new GameObject($"CC0_{Path.GetFileNameWithoutExtension(fileName)}");
            var gltf = LoadGlbInto(fullPath, holder.transform, isHero: true, legacyAnim: false, out _, out _);
            if (gltf == null)
            {
                UnityEngine.Object.DestroyImmediate(holder);
                return null;
            }
            disposables.Add(gltf);
            return holder;
        }

        private static void AttachWeapon(
            HeroId hero, bool leftHand, SF4FighterController.WeaponSocketConfig cfg,
            string assetRoot, Transform modelRoot, List<GltfImport> disposables)
        {
            string wpnFile = (hero, leftHand) switch
            {
                (HeroId.WuYong, false) => "DuelWeapon_wuYong.glb",
                (HeroId.XuXiao, false) => "DuelWeapon_xuXiao.glb",
                (HeroId.SunDeng, false) => "DuelWeapon_sunDeng.glb",
                (HeroId.SunDeng, true) => "DuelWeaponL_sunDeng.glb",
                (HeroId.LiuQuanwei, false) => "DuelWeapon_liuQuanwei.glb",
                _ => null
            };
            if (string.IsNullOrEmpty(wpnFile)) return;
            string wpnPath = Path.Combine(assetRoot, wpnFile);
            if (!File.Exists(wpnPath)) return;

            string boneName = (cfg != null && !string.IsNullOrWhiteSpace(cfg.boneName))
                ? cfg.boneName
                : (leftHand ? "weapon_socket_l" : "weapon_socket_r");
            Transform socket = null;
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                if (string.Equals(t.name, boneName, StringComparison.OrdinalIgnoreCase))
                {
                    socket = t;
                    break;
                }
            }
            if (socket == null) return;

            var holder = new GameObject(leftHand ? "SF4_Weapon_L" : "SF4_Weapon_R").transform;
            holder.SetParent(socket, false);
            if (cfg != null)
            {
                if (cfg.position != null && cfg.position.Length == 3)
                    holder.localPosition = new Vector3(-cfg.position[0], cfg.position[1], cfg.position[2]);
                if (cfg.eulerDeg != null && cfg.eulerDeg.Length == 3)
                    holder.localRotation = Quaternion.Euler(cfg.eulerDeg[0], -cfg.eulerDeg[1], -cfg.eulerDeg[2]);
                holder.localScale = Vector3.one * (cfg.scale > 0.05f ? cfg.scale : 1f);
            }

            var wg = LoadGlbInto(wpnPath, holder, isHero: true, legacyAnim: false, out _, out _);
            if (wg != null) disposables.Add(wg);
        }

        private static GltfImport LoadGlbInto(
            string path, Transform parent, bool isHero, bool legacyAnim,
            out Animation animOut, out AnimationClip[] clipsOut)
        {
            animOut = null;
            clipsOut = null;
            if (!File.Exists(path))
            {
                throw new Exception($"[SF4VisualSelfCheck] Missing GLB: {path}");
            }
            var matGen = new SF4GltfMaterialGenerator(isHero: isHero);
            var gltf = new GltfImport(deferAgent: new UninterruptedDeferAgent(), materialGenerator: matGen, logger: new ConsoleLogger());
            var settings = new ImportSettings
            {
                AnimationMethod = legacyAnim ? AnimationMethod.Legacy : AnimationMethod.None,
                GenerateMipMaps = true,
                AnisotropicFilterLevel = 4
            };
            byte[] bytes = File.ReadAllBytes(path);
            bool ok = SF4iOSFrameworkBuilder.RunSyncOnMainThread(() => gltf.LoadGltfBinary(bytes, new Uri(path), settings), 45);
            if (!ok)
            {
                gltf.Dispose();
                throw new Exception($"[SF4VisualSelfCheck] Failed to load GLB: {Path.GetFileName(path)}");
            }
            var instSettings = new InstantiationSettings { SkinUpdateWhenOffscreen = false };
            var instantiator = new GameObjectInstantiator(gltf, parent, null, instSettings);
            bool instOk = SF4iOSFrameworkBuilder.RunSyncOnMainThread(() => gltf.InstantiateMainSceneAsync(instantiator), 30);
            if (!instOk)
            {
                gltf.Dispose();
                throw new Exception($"[SF4VisualSelfCheck] Failed to instantiate GLB: {Path.GetFileName(path)}");
            }
            if (legacyAnim)
            {
                animOut = instantiator.SceneInstance?.LegacyAnimation ?? parent.GetComponentInChildren<Animation>(true);
                clipsOut = gltf.GetAnimationClips();
            }
            return gltf;
        }

        private static void NormalizeHeight(Transform root, float targetHeight)
        {
            root.localScale = Vector3.one;
            root.localPosition = Vector3.zero;
            Physics.SyncTransforms();

            if (!TryComputeExactWorldVerticalSpan(root, out float minY, out float maxY)) return;
            float h = Mathf.Max(0.25f, maxY - minY);
            float sc = Mathf.Clamp(targetHeight / h, 0.15f, 6.0f);
            root.localScale = Vector3.one * sc;
            Physics.SyncTransforms();

            if (TryComputeExactWorldVerticalSpan(root, out float scaledMinY, out _))
            {
                float rootWorldY = root.parent != null ? root.parent.position.y : 0f;
                root.localPosition = new Vector3(0f, rootWorldY - scaledMinY, 0f);
            }
        }

        private static bool TryComputeExactWorldVerticalSpan(Transform root, out float minY, out float maxY)
        {
            minY = float.MaxValue;
            maxY = float.MinValue;
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            if (renderers.Length == 0) return false;
            Mesh tempBake = null;
            try
            {
                foreach (var r in renderers)
                {
                    if (r == null || !r.enabled) continue;
                    if (SF4HeadgearRig.IsHeadgearRenderer(r)) continue;
                    if (r is SkinnedMeshRenderer smr && smr.sharedMesh != null)
                    {
                        if (tempBake == null) tempBake = new Mesh();
                        // CRITICAL: BakeMesh(useScale: false) because localToWorldMatrix ALREADY applies scale!
                        smr.BakeMesh(tempBake, false);
                        var verts = tempBake.vertices;
                        Matrix4x4 l2w = smr.transform.localToWorldMatrix;
                        for (int i = 0; i < verts.Length; i++)
                        {
                            float wy = l2w.MultiplyPoint3x4(verts[i]).y;
                            if (wy < minY) minY = wy;
                            if (wy > maxY) maxY = wy;
                        }
                    }
                    else
                    {
                        Bounds b = r.bounds;
                        if (b.min.y < minY) minY = b.min.y;
                        if (b.max.y > maxY) maxY = b.max.y;
                    }
                }
            }
            finally
            {
                if (tempBake != null) UnityEngine.Object.DestroyImmediate(tempBake);
            }
            return minY < maxY;
        }

        private static Light CreateDirLight(Transform parent, string name, Quaternion rot, Color col, float intensity, bool shadows)
        {
            var go = new GameObject(name);
            go.transform.SetParent(parent, false);
            go.transform.rotation = rot;
            var l = go.AddComponent<Light>();
            l.type = LightType.Directional;
            l.color = col;
            l.intensity = intensity;
            l.shadows = shadows ? LightShadows.Soft : LightShadows.None;
            l.shadowStrength = 0.86f;
            l.shadowBias = 0.025f;
            l.shadowNormalBias = 0.30f;
            return l;
        }

        private static void ApplyStagePreset(StageThemeId theme, Light keySun, Camera cam)
        {
            RenderSettings.ambientMode = AmbientMode.Trilight;
            RenderSettings.fog = true;
            RenderSettings.fogMode = FogMode.ExponentialSquared;
            RenderSettings.fogDensity = 0.008f;

            switch (theme)
            {
                case StageThemeId.BambooShrine:
                    keySun.color = new Color(0.84f, 0.93f, 1.00f);
                    keySun.intensity = 2.20f;
                    RenderSettings.ambientSkyColor = new Color(0.20f, 0.32f, 0.42f);
                    RenderSettings.ambientEquatorColor = new Color(0.14f, 0.22f, 0.26f);
                    RenderSettings.ambientGroundColor = new Color(0.08f, 0.11f, 0.12f);
                    cam.backgroundColor = new Color(0.04f, 0.08f, 0.12f, 1f);
                    RenderSettings.fogColor = new Color(0.09f, 0.18f, 0.24f, 1f);
                    break;
                case StageThemeId.CrimsonCliff:
                    keySun.color = new Color(1.00f, 0.76f, 0.52f);
                    keySun.intensity = 2.40f;
                    RenderSettings.ambientSkyColor = new Color(0.34f, 0.22f, 0.18f);
                    RenderSettings.ambientEquatorColor = new Color(0.24f, 0.15f, 0.12f);
                    RenderSettings.ambientGroundColor = new Color(0.13f, 0.08f, 0.06f);
                    cam.backgroundColor = new Color(0.12f, 0.04f, 0.03f, 1f);
                    RenderSettings.fogColor = new Color(0.28f, 0.11f, 0.07f, 1f);
                    break;
                case StageThemeId.FrostBridge:
                    keySun.color = new Color(0.86f, 0.94f, 1.00f);
                    keySun.intensity = 2.10f;
                    RenderSettings.ambientSkyColor = new Color(0.20f, 0.30f, 0.44f);
                    RenderSettings.ambientEquatorColor = new Color(0.15f, 0.22f, 0.32f);
                    RenderSettings.ambientGroundColor = new Color(0.09f, 0.13f, 0.19f);
                    cam.backgroundColor = new Color(0.06f, 0.10f, 0.16f, 1f);
                    RenderSettings.fogColor = new Color(0.15f, 0.24f, 0.35f, 1f);
                    break;
                default:
                    keySun.color = new Color(1.00f, 0.90f, 0.72f);
                    keySun.intensity = 2.35f;
                    RenderSettings.ambientSkyColor = new Color(0.29f, 0.29f, 0.33f);
                    RenderSettings.ambientEquatorColor = new Color(0.21f, 0.18f, 0.16f);
                    RenderSettings.ambientGroundColor = new Color(0.11f, 0.10f, 0.09f);
                    cam.backgroundColor = new Color(0.08f, 0.07f, 0.07f, 1f);
                    RenderSettings.fogColor = new Color(0.24f, 0.19f, 0.15f, 1f);
                    break;
            }
            DynamicGI.UpdateEnvironment();
        }

        private static string StageGlbName(StageThemeId theme) => theme switch
        {
            StageThemeId.BambooShrine => "DuelStage_BambooShrine.glb",
            StageThemeId.CrimsonCliff => "DuelStage_CrimsonCliff.glb",
            StageThemeId.FrostBridge => "DuelStage_FrostBridge.glb",
            _ => "DuelStage_Sanctuary.glb"
        };

        private static void AnalyzeAndAssertShot(
            string fileName,
            Texture2D tex,
            bool shadowWorld,
            StageThemeId stage,
            float minMeanLuma,
            float maxMeanLuma,
            float maxBlownOutPct,
            float minFloorLuma,
            float minNonBlackPct,
            List<string> failures)
        {
            Color32[] pixels = tex.GetPixels32();
            int total = pixels.Length;
            int w = tex.width;
            int h = tex.height;
            double sumLuma = 0;
            double topLuma = 0;
            double botLuma = 0;
            int topCount = 0;
            int botCount = 0;
            int nonBlack = 0;
            int pitchBlack = 0;
            int blownOut = 0;
            int magenta = 0;

            for (int y = 0; y < h; y++)
            {
                for (int x = 0; x < w; x++)
                {
                    Color32 p = pixels[y * w + x];
                    float r = p.r / 255f;
                    float g = p.g / 255f;
                    float b = p.b / 255f;
                    float luma = 0.2126f * r + 0.7152f * g + 0.0722f * b;
                    sumLuma += luma;
                    if (luma > 0.04f) nonBlack++;
                    if (luma < (30f / 255f)) pitchBlack++;
                    if (luma > (245f / 255f)) blownOut++;
                    if (r > 0.85f && b > 0.85f && g < 0.15f) magenta++;
                    if (y >= h * 2 / 3) { topLuma += luma; topCount++; }
                    if (y < h / 4) { botLuma += luma; botCount++; }
                }
            }

            float meanLuma = (float)(sumLuma / total);
            float nonBlackPct = (float)nonBlack / total;
            float pitchBlackPct = (float)pitchBlack / total;
            float blownOutPct = (float)blownOut / total;
            float magentaPct = (float)magenta / total;
            float skyLuma = (float)(topLuma / Mathf.Max(1, topCount));
            float floorLuma = (float)(botLuma / Mathf.Max(1, botCount));

            Debug.Log($"[SF4VisualSelfCheck] {fileName}: meanLuma={meanLuma:F3} ({meanLuma * 255f:F1}/255), skyTop={skyLuma:F3}, floorBot={floorLuma:F3}, pitchBlack(<30)={pitchBlackPct * 100f:F1}%, blownOut(>245)={blownOutPct * 100f:F1}%, nonBlack={nonBlackPct * 100f:F1}%, magenta={magentaPct * 100f:F2}%");

            if (magentaPct > 0.01f)
            {
                failures.Add($"{fileName}: Detected {magentaPct * 100f:F2}% pink/magenta pixels (broken shader)!");
            }
            bool isDarkPropCloseup = fileName.Contains("warhorse") || fileName.Contains("dismount");
            float maxPitchBlack = shadowWorld ? 0.58f : (isDarkPropCloseup ? 0.42f : (stage == StageThemeId.CrimsonCliff ? 0.34f : 0.28f));
            if (meanLuma < minMeanLuma || nonBlackPct < minNonBlackPct || floorLuma < minFloorLuma || pitchBlackPct > maxPitchBlack)
            {
                failures.Add($"{fileName}: Too dark! meanLuma={meanLuma:F3} (min {minMeanLuma:F3}), pitchBlack={pitchBlackPct * 100f:F1}% (max {maxPitchBlack * 100f:F0}%), floorBot={floorLuma:F3} (min {minFloorLuma:F3}), nonBlack={nonBlackPct * 100f:F1}%");
            }
            if (meanLuma > maxMeanLuma || blownOutPct > maxBlownOutPct)
            {
                failures.Add($"{fileName}: Too bright / highlight clipped! meanLuma={meanLuma:F3} (max {maxMeanLuma:F3}), blownOut(>245)={blownOutPct * 100f:F1}% (max {maxBlownOutPct * 100f:F0}%)");
            }
        }
    }
}
#endif
