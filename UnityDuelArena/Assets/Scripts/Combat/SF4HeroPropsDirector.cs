using System;
using System.IO;
using System.Threading.Tasks;
using GLTFast;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Orchestrates signature 3D hero props, Round-1 hero-specific theatrical entrances, and live combat props:
    /// - Xu Xiao (King of the Legion): Sculpted multi-part armored gothic Warhorse gallop -> rear -> saddle vault
    ///   landing slam + spectral mist dissolve; plus live 3D `DuelProp_LegionChain.glb` ranged snare chain!
    /// - Wu Yong (Shogun): Live 3D `DuelProp_ShogunRetainer.glb` ghostly samurai for Round-1 dual draw & Ranged raid!
    /// - Sun Deng (Monkey King): Golden Somersault Cloud descent + live 3D `DuelProp_MonkeyPillar.glb` upright pillar!
    /// - Liu Quanwei (Shadow Emperor): Obsidian-violet Shadow Rift entrance + zero-hitch preloaded 3D
    ///   `DuelChar_liuQuanwei_beast.glb` Shadow Beast model swap!
    /// </summary>
    public sealed class SF4HeroPropsDirector : MonoBehaviour
    {
        private sealed class WarhorseRig
        {
            public GameObject root;
            public Transform body;
            public Transform neck;
            public Transform tail;
            public Transform[] legs = new Transform[4];
            public Material darkArmorMat;
            public Material glowEyeMat;
        }

        private readonly WarhorseRig[] warhorses = new WarhorseRig[2];
        private readonly GameObject[] retainers = new GameObject[2];
        private readonly GameObject[] pillars = new GameObject[2];
        private readonly GameObject[] chains = new GameObject[2];

        private readonly float[] retainerActiveTimer = new float[2];
        private readonly Vector3[] retainerStartPos = new Vector3[2];
        private readonly Vector3[] retainerEndPos = new Vector3[2];

        private readonly float[] pillarActiveTimer = new float[2];
        private readonly Vector3[] pillarAnchorPos = new Vector3[2];

        private readonly float[] chainActiveTimer = new float[2];
        private readonly Vector3[] chainStartPos = new Vector3[2];
        private readonly Vector3[] chainEndPos = new Vector3[2];

        private readonly bool[] entranceSoundFired = new bool[2];
        private readonly bool[] entranceSlamFired = new bool[2];
        private bool introPropsVisible;

        public async Task PreloadForFightersAsync(SF4FighterController p1, SF4FighterController p2, string assetRoot)
        {
            ClearProps();
            var list = new[] { p1, p2 };
            for (int i = 0; i < 2; i++)
            {
                entranceSoundFired[i] = false;
                entranceSlamFired[i] = false;
                if (list[i] == null) continue;

                switch (list[i].Hero)
                {
                    case HeroId.XuXiao:
                        warhorses[i] = BuildGothicWarhorse(i);
                        warhorses[i].root.SetActive(false);
                        chains[i] = await LoadPropGlbAsync(assetRoot, "DuelProp_LegionChain.glb", $"SF4_LegionChain_{i}");
                        if (chains[i] == null) chains[i] = BuildFallbackChain(i);
                        chains[i].SetActive(false);
                        break;

                    case HeroId.WuYong:
                        retainers[i] = await LoadPropGlbAsync(assetRoot, "DuelProp_ShogunRetainer.glb", $"SF4_Retainer_{i}");
                        if (retainers[i] != null)
                        {
                            NormalizePropHeight(retainers[i].transform, 1.82f);
                            retainers[i].SetActive(false);
                        }
                        break;

                    case HeroId.SunDeng:
                        pillars[i] = await LoadPropGlbAsync(assetRoot, "DuelProp_MonkeyPillar.glb", $"SF4_MonkeyPillar_{i}");
                        if (pillars[i] == null) pillars[i] = BuildFallbackPillar(i);
                        NormalizePropHeight(pillars[i].transform, 2.25f);
                        pillars[i].SetActive(false);
                        break;
                }
            }
        }

        public void ResetIntroSequence()
        {
            entranceSoundFired[0] = false;
            entranceSoundFired[1] = false;
            entranceSlamFired[0] = false;
            entranceSlamFired[1] = false;
            introPropsVisible = true;
        }

        public void HideAllIntroProps()
        {
            introPropsVisible = false;
            for (int i = 0; i < 2; i++)
            {
                if (warhorses[i]?.root != null) warhorses[i].root.SetActive(false);
                if (retainers[i] != null && retainerActiveTimer[i] <= 0f) retainers[i].SetActive(false);
                if (pillars[i] != null && pillarActiveTimer[i] <= 0f) pillars[i].SetActive(false);
            }
        }

        /// <summary>
        /// Drives hero-authentic Round-1 entrances during the 3.40s Dual-Spotlight Intro:
        /// P1 spotlight: [0.00s .. 1.35s], P2 spotlight: [1.35s .. 2.70s], Final Faceoff: [2.70s .. 3.40s].
        /// </summary>
        public void StepIntroEntrances(float introElapsed, SF4FighterController[] fighters, SF4VFXPool vfx)
        {
            if (!introPropsVisible || fighters == null || fighters.Length < 2) return;

            StepSingleHeroEntrance(0, introElapsed, 0.0f, 1.35f, fighters[0], vfx);
            StepSingleHeroEntrance(1, introElapsed, 1.30f, 2.65f, fighters[1], vfx);
        }

        private void StepSingleHeroEntrance(int idx, float t, float startT, float endT, SF4FighterController f, SF4VFXPool vfx)
        {
            float baseX = idx == 0 ? -1.55f : 1.55f;
            float facing = idx == 0 ? 1f : -1f;
            float pan = idx == 0 ? -0.35f : 0.35f;
            float dur = Mathf.Max(0.2f, endT - startT);
            float localT = t - startT;

            if (localT < 0f)
            {
                // Keep P2 subtly staged until their spotlight begins
                if (f.Hero == HeroId.XuXiao)
                {
                    f.transform.position = new Vector3(baseX - facing * 3.8f, 1.25f, 0f);
                }
                return;
            }

            if (f.Hero == HeroId.XuXiao && warhorses[idx] != null)
            {
                var h = warhorses[idx];
                float startHorseX = baseX - facing * 4.35f;
                float stopHorseX = baseX - facing * 0.42f;

                if (localT < 0.72f)
                {
                    // Monumental armored warhorse gallop in!
                    if (!entranceSoundFired[idx])
                    {
                        entranceSoundFired[idx] = true;
                        SF4NativeBridge.Instance?.EmitSound("warhorseGallop", 0.92f, pan);
                    }
                    float u = Mathf.Clamp01(localT / 0.72f);
                    float ease = 1f - Mathf.Pow(1f - u, 2.2f);
                    float hx = Mathf.Lerp(startHorseX, stopHorseX, ease);
                    h.root.SetActive(true);
                    PoseWarhorseGallop(h, hx, facing, localT);
                    f.transform.position = new Vector3(hx - facing * 0.08f, 1.28f + Mathf.Sin(localT * 18f) * 0.06f, 0f);
                    if (Mathf.FloorToInt(localT * 10f) != Mathf.FloorToInt((localT - 0.02f) * 10f))
                    {
                        vfx?.SpawnInkCloud(new Vector3(hx - facing * 0.55f, 0.2f, 0f), new Color(0.28f, 0.95f, 1.35f, 0.75f), 0.85f, 0.42f);
                    }
                }
                else if (localT < 1.08f)
                {
                    // Dramatic horse rear + Xu Xiao vaulting off saddle to courtyard floor!
                    float u = Mathf.Clamp01((localT - 0.72f) / 0.36f);
                    h.root.SetActive(true);
                    PoseWarhorseRear(h, stopHorseX, facing, u);
                    float arcY = Mathf.Lerp(1.28f, 0f, u) + Mathf.Sin(u * Mathf.PI) * 0.92f;
                    float fx = Mathf.Lerp(stopHorseX, baseX, u);
                    f.transform.position = new Vector3(fx, Mathf.Max(0f, arcY), 0f);
                }
                else
                {
                    // Seismic greatsword landing slam + warhorse dissolves into spectral shadow smoke!
                    f.transform.position = new Vector3(baseX, 0f, 0f);
                    if (!entranceSlamFired[idx])
                    {
                        entranceSlamFired[idx] = true;
                        SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.88f, pan);
                        SF4NativeBridge.Instance?.EmitSound("greatswordChime", 0.78f, pan);
                        SF4NativeBridge.Instance?.EmitHaptic(1, 0.85f);
                        vfx?.SpawnGroundFissure(new Vector3(baseX, 0f, 0f), facing, SF4HeroCatalog.SignatureHdrColor(HeroId.XuXiao), 1.15f, 1.2f);
                        vfx?.SpawnInkCloud(new Vector3(stopHorseX, 1.05f, 0f), new Color(0.24f, 1.4f, 1.9f, 0.9f), 2.1f, 0.62f);
                    }
                    float fadeU = Mathf.Clamp01((localT - 1.08f) / 0.30f);
                    if (fadeU < 1f)
                    {
                        h.root.SetActive(true);
                        PoseWarhorseRear(h, stopHorseX - facing * fadeU * 0.45f, facing, 1f);
                        h.root.transform.localScale = Vector3.one * (1f - fadeU * 0.25f);
                    }
                    else
                    {
                        h.root.SetActive(false);
                        h.root.transform.localScale = Vector3.one;
                    }
                }
                return;
            }

            if (f.Hero == HeroId.SunDeng)
            {
                if (localT < 0.75f)
                {
                    if (!entranceSoundFired[idx])
                    {
                        entranceSoundFired[idx] = true;
                        SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.84f, pan);
                        vfx?.SpawnGoldenCloud(new Vector3(baseX, 2.2f, 0f), 1.9f, 0.72f, new Vector3(0f, -0.6f, 0f));
                    }
                    float u = Mathf.Clamp01(localT / 0.75f);
                    float y = Mathf.Lerp(2.85f, 0f, u * u);
                    f.transform.position = new Vector3(baseX, y, 0f);
                    if (pillars[idx] != null)
                    {
                        pillars[idx].SetActive(true);
                        pillars[idx].transform.position = new Vector3(baseX - facing * 0.75f, Mathf.Lerp(-2.2f, 0f, u), 0.35f);
                    }
                }
                else
                {
                    f.transform.position = new Vector3(baseX, 0f, 0f);
                    if (!entranceSlamFired[idx])
                    {
                        entranceSlamFired[idx] = true;
                        SF4NativeBridge.Instance?.EmitSound("throwSlam", 0.80f, pan);
                        SF4NativeBridge.Instance?.EmitHaptic(1, 0.75f);
                        vfx?.SpawnGoldenCloud(new Vector3(baseX, 0.35f, 0f), 1.85f, 0.65f);
                        vfx?.SpawnSparkImpact(new Vector3(baseX, 0.45f, 0f), SF4HeroCatalog.SignatureHdrColor(HeroId.SunDeng), 1.5f, 0.34f, true);
                    }
                    if (pillars[idx] != null && localT > 1.25f)
                    {
                        pillars[idx].SetActive(false);
                    }
                }
                return;
            }

            if (f.Hero == HeroId.WuYong)
            {
                f.transform.position = new Vector3(baseX, 0f, 0f);
                if (!entranceSoundFired[idx])
                {
                    entranceSoundFired[idx] = true;
                    SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.85f, pan);
                    vfx?.SpawnInkCloud(new Vector3(baseX, 1.0f, 0f), SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.7f, 1.85f, 0.62f);
                }
                if (retainers[idx] != null)
                {
                    if (localT < 1.15f)
                    {
                        float u = Mathf.Clamp01(localT / 0.35f);
                        retainers[idx].SetActive(true);
                        retainers[idx].transform.position = new Vector3(baseX - facing * Mathf.Lerp(1.6f, 0.85f, u), 0f, 0.42f);
                        retainers[idx].transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
                    }
                    else
                    {
                        if (!entranceSlamFired[idx])
                        {
                            entranceSlamFired[idx] = true;
                            vfx?.SpawnInkCloud(retainers[idx].transform.position + Vector3.up * 1.0f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.7f, 1.4f, 0.45f);
                        }
                        retainers[idx].SetActive(false);
                    }
                }
                return;
            }

            // Liu Quanwei: Obsidian-violet Shadow Rift emergence
            f.transform.position = new Vector3(baseX, 0f, 0f);
            if (!entranceSoundFired[idx])
            {
                entranceSoundFired[idx] = true;
                SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.86f, pan);
                vfx?.SpawnInkCloud(new Vector3(baseX, 1.0f, 0f), SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei) * 0.8f, 2.0f, 0.68f);
                vfx?.SpawnLightning(new Vector3(baseX, 1.35f, 0f), SF4HeroCatalog.SignatureHdrColor(HeroId.LiuQuanwei), 2.3f, 0.36f);
            }
        }

        public void TriggerRangedProp(int idx, SF4FighterController caster, SF4FighterController target, SF4VFXPool vfx)
        {
            if (caster == null || target == null) return;
            float pan = Mathf.Clamp(caster.transform.position.x / 4.0f, -0.7f, 0.7f);

            switch (caster.Hero)
            {
                case HeroId.XuXiao:
                    if (chains[idx] != null)
                    {
                        chainStartPos[idx] = caster.transform.position + new Vector3(caster.Facing * 0.4f, 1.15f, 0f);
                        chainEndPos[idx] = target.transform.position + new Vector3(0f, 1.05f, 0f);
                        chainActiveTimer[idx] = 0.42f;
                        chains[idx].SetActive(true);
                    }
                    SF4NativeBridge.Instance?.EmitSound("legionChainRattle", 0.90f, pan);
                    break;

                case HeroId.WuYong:
                    if (retainers[idx] != null)
                    {
                        retainerStartPos[idx] = caster.transform.position + new Vector3(-caster.Facing * 0.6f, 0f, 0.35f);
                        retainerEndPos[idx] = target.transform.position + new Vector3(-caster.Facing * 0.55f, 0f, 0.25f);
                        retainerActiveTimer[idx] = 0.46f;
                        retainers[idx].SetActive(true);
                        retainers[idx].transform.rotation = Quaternion.Euler(0f, caster.Facing >= 0f ? 90f : -90f, 0f);
                    }
                    vfx?.SpawnInkCloud(caster.transform.position + Vector3.up, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.8f, 1.5f, 0.45f);
                    SF4NativeBridge.Instance?.EmitSound("shunGokuSlash", 0.88f, pan);
                    break;

                case HeroId.SunDeng:
                    if (pillars[idx] != null)
                    {
                        pillarAnchorPos[idx] = caster.transform.position;
                        pillarActiveTimer[idx] = 0.62f;
                        pillars[idx].SetActive(true);
                        pillars[idx].transform.position = new Vector3(caster.transform.position.x, 0f, 0.28f);
                    }
                    vfx?.SpawnGoldenCloud(caster.transform.position + Vector3.up * 0.35f, 1.75f, 0.58f);
                    SF4NativeBridge.Instance?.EmitSound("monkeyStaffCrack", 0.90f, pan);
                    break;

                default:
                    vfx?.SpawnInkCloud(caster.transform.position + new Vector3(caster.Facing * 1.1f, 1.1f, 0f),
                        SF4HeroCatalog.SignatureHdrColor(caster.Hero), 1.5f, 0.48f, new Vector3(caster.Facing * 5.2f, 0f, 0f));
                    SF4NativeBridge.Instance?.EmitSound("shadowActivate", 0.85f, pan);
                    break;
            }
        }

        public void StepCombatProps(float dt)
        {
            for (int i = 0; i < 2; i++)
            {
                if (retainerActiveTimer[i] > 0f && retainers[i] != null)
                {
                    retainerActiveTimer[i] -= dt;
                    float u = 1f - Mathf.Clamp01(retainerActiveTimer[i] / 0.46f);
                    float ease = 1f - Mathf.Pow(1f - u, 3f);
                    retainers[i].transform.position = Vector3.Lerp(retainerStartPos[i], retainerEndPos[i], ease);
                    if (retainerActiveTimer[i] <= 0f) retainers[i].SetActive(false);
                }

                if (pillarActiveTimer[i] > 0f && pillars[i] != null)
                {
                    pillarActiveTimer[i] -= dt;
                    float u = 1f - Mathf.Clamp01(pillarActiveTimer[i] / 0.62f);
                    float h = u < 0.25f ? Mathf.Lerp(-1.8f, 0f, u / 0.25f) : (u > 0.78f ? Mathf.Lerp(0f, -2.0f, (u - 0.78f) / 0.22f) : 0f);
                    pillars[i].transform.position = new Vector3(pillarAnchorPos[i].x, h, 0.28f);
                    if (pillarActiveTimer[i] <= 0f) pillars[i].SetActive(false);
                }

                if (chainActiveTimer[i] > 0f && chains[i] != null)
                {
                    chainActiveTimer[i] -= dt;
                    float u = 1f - Mathf.Clamp01(chainActiveTimer[i] / 0.42f);
                    float extend = u < 0.45f ? (u / 0.45f) : (1f - (u - 0.45f) / 0.55f);
                    Vector3 curEnd = Vector3.Lerp(chainStartPos[i], chainEndPos[i], Mathf.Clamp01(extend));
                    Vector3 delta = curEnd - chainStartPos[i];
                    float len = Mathf.Max(0.15f, delta.magnitude);
                    chains[i].transform.position = chainStartPos[i] + delta * 0.5f;
                    if (delta.sqrMagnitude > 0.001f)
                    {
                        chains[i].transform.rotation = Quaternion.LookRotation(delta.normalized, Vector3.up);
                    }
                    chains[i].transform.localScale = new Vector3(0.28f, 0.28f, len);
                    if (chainActiveTimer[i] <= 0f) chains[i].SetActive(false);
                }
            }
        }

        private void ClearProps()
        {
            for (int i = 0; i < 2; i++)
            {
                if (warhorses[i]?.root != null) Destroy(warhorses[i].root);
                warhorses[i] = null;
                if (retainers[i] != null) Destroy(retainers[i]);
                retainers[i] = null;
                if (pillars[i] != null) Destroy(pillars[i]);
                pillars[i] = null;
                if (chains[i] != null) Destroy(chains[i]);
                chains[i] = null;
                retainerActiveTimer[i] = 0f;
                pillarActiveTimer[i] = 0f;
                chainActiveTimer[i] = 0f;
            }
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
            byte[] bytes = File.ReadAllBytes(path);
            if (await gltf.LoadGltfBinary(bytes, new Uri(Path.GetFullPath(path)), settings))
            {
                if (await gltf.InstantiateMainSceneAsync(holder.transform))
                {
                    return holder;
                }
            }
            Destroy(holder);
            return null;
        }

        private static string FindFile(string rootDir, string fileName)
        {
            string direct = Path.Combine(rootDir, fileName);
            if (File.Exists(direct)) return direct;
            string sub = Path.Combine(rootDir, "DuelCharacters", fileName);
            if (File.Exists(sub)) return sub;
            string streaming = Path.Combine(Application.streamingAssetsPath, "DuelCharacters", fileName);
            if (File.Exists(streaming)) return streaming;
            return null;
        }

        private static void NormalizePropHeight(Transform root, float targetHeight)
        {
            var renderers = root.GetComponentsInChildren<Renderer>(true);
            if (renderers.Length == 0) return;
            Bounds b = renderers[0].bounds;
            for (int i = 1; i < renderers.Length; i++) b.Encapsulate(renderers[i].bounds);
            float h = Mathf.Max(0.2f, b.size.y);
            float sc = Mathf.Clamp(targetHeight / h, 0.1f, 6f);
            root.localScale = Vector3.one * sc;
        }

        private WarhorseRig BuildGothicWarhorse(int idx)
        {
            var rig = new WarhorseRig();
            rig.root = new GameObject($"SF4_GothicWarhorse_{idx}");
            rig.root.transform.SetParent(transform, false);

            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            rig.darkArmorMat = new Material(pbr) { name = "SF4_WarhorseArmor" };
            rig.darkArmorMat.SetColor("_BaseColor", new Color(0.11f, 0.13f, 0.17f, 1f));
            rig.darkArmorMat.SetFloat("_Metallic", 0.78f);
            rig.darkArmorMat.SetFloat("_Roughness", 0.34f);
            rig.darkArmorMat.SetFloat("_EdgeWearStrength", 0.28f);
            rig.darkArmorMat.SetFloat("_RimIntensity", 0.32f);
            rig.darkArmorMat.SetColor("_RimColor", new Color(0.24f, 0.90f, 1.0f, 1f));

            rig.glowEyeMat = new Material(pbr) { name = "SF4_WarhorseEye" };
            rig.glowEyeMat.SetColor("_BaseColor", new Color(0.2f, 0.95f, 1.0f, 1f));
            rig.glowEyeMat.SetColor("_EmissionColor", new Color(0.55f, 2.2f, 2.8f, 1f));

            var bodyGo = new GameObject("BodyPivot");
            bodyGo.transform.SetParent(rig.root.transform, false);
            bodyGo.transform.localPosition = new Vector3(0f, 1.18f, 0f);
            rig.body = bodyGo.transform;

            // Armored destrier torso + barding saddle
            var torso = CreatePart(PrimitiveType.Capsule, "Torso", rig.body, Vector3.zero, new Vector3(0.68f, 0.85f, 0.68f), Quaternion.Euler(90f, 0f, 0f), rig.darkArmorMat);
            CreatePart(PrimitiveType.Cube, "BardingPlate", rig.body, new Vector3(0f, 0.08f, 0.12f), new Vector3(0.76f, 0.44f, 1.18f), Quaternion.identity, rig.darkArmorMat);
            CreatePart(PrimitiveType.Cube, "ChestPlate", rig.body, new Vector3(0f, 0.06f, 0.76f), new Vector3(0.58f, 0.56f, 0.36f), Quaternion.Euler(14f, 0f, 0f), rig.darkArmorMat);

            // Arched armored neck + gothic horse head + glowing cyan eyes
            var neckPivot = new GameObject("NeckPivot").transform;
            neckPivot.SetParent(rig.body, false);
            neckPivot.localPosition = new Vector3(0f, 0.22f, 0.78f);
            rig.neck = neckPivot;

            CreatePart(PrimitiveType.Capsule, "Neck", neckPivot, new Vector3(0f, 0.36f, 0.18f), new Vector3(0.32f, 0.46f, 0.36f), Quaternion.Euler(26f, 0f, 0f), rig.darkArmorMat);
            CreatePart(PrimitiveType.Cube, "SkullChanfron", neckPivot, new Vector3(0f, 0.70f, 0.48f), new Vector3(0.28f, 0.30f, 0.58f), Quaternion.Euler(32f, 0f, 0f), rig.darkArmorMat);
            CreatePart(PrimitiveType.Sphere, "EyeL", neckPivot, new Vector3(-0.14f, 0.74f, 0.46f), Vector3.one * 0.065f, Quaternion.identity, rig.glowEyeMat);
            CreatePart(PrimitiveType.Sphere, "EyeR", neckPivot, new Vector3(0.14f, 0.74f, 0.46f), Vector3.one * 0.065f, Quaternion.identity, rig.glowEyeMat);

            // Flowing tail
            var tailPivot = new GameObject("TailPivot").transform;
            tailPivot.SetParent(rig.body, false);
            tailPivot.localPosition = new Vector3(0f, 0.14f, -0.84f);
            rig.tail = tailPivot;
            CreatePart(PrimitiveType.Capsule, "Tail", tailPivot, new Vector3(0f, -0.32f, -0.18f), new Vector3(0.16f, 0.46f, 0.16f), Quaternion.Euler(-30f, 0f, 0f), rig.darkArmorMat);

            // 4 articulated galloping legs (FL, FR, BL, BR)
            Vector3[] legOffsets =
            {
                new Vector3(-0.26f, -0.16f,  0.62f),
                new Vector3( 0.26f, -0.16f,  0.62f),
                new Vector3(-0.26f, -0.16f, -0.62f),
                new Vector3( 0.26f, -0.16f, -0.62f)
            };
            for (int l = 0; l < 4; l++)
            {
                var lp = new GameObject($"Leg_{l}").transform;
                lp.SetParent(rig.body, false);
                lp.localPosition = legOffsets[l];
                CreatePart(PrimitiveType.Capsule, "UpperLeg", lp, new Vector3(0f, -0.45f, 0f), new Vector3(0.16f, 0.54f, 0.16f), Quaternion.identity, rig.darkArmorMat);
                rig.legs[l] = lp;
            }

            _ = torso;
            return rig;
        }

        private static void PoseWarhorseGallop(WarhorseRig h, float x, float facing, float t)
        {
            h.root.transform.position = new Vector3(x, 0f, 0f);
            h.root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            float cycle = t * 18f;
            h.body.localPosition = new Vector3(0f, 1.18f + Mathf.Sin(cycle) * 0.08f, 0f);
            h.body.localRotation = Quaternion.Euler(Mathf.Cos(cycle) * 7f, 0f, 0f);
            h.neck.localRotation = Quaternion.Euler(Mathf.Sin(cycle - 0.5f) * 9f, 0f, 0f);
            h.tail.localRotation = Quaternion.Euler(24f + Mathf.Sin(cycle * 1.2f) * 14f, 0f, 0f);
            h.legs[0].localRotation = Quaternion.Euler(Mathf.Sin(cycle) * 44f, 0f, 0f);
            h.legs[1].localRotation = Quaternion.Euler(Mathf.Sin(cycle + 0.65f) * 44f, 0f, 0f);
            h.legs[2].localRotation = Quaternion.Euler(Mathf.Sin(cycle + Mathf.PI) * 44f, 0f, 0f);
            h.legs[3].localRotation = Quaternion.Euler(Mathf.Sin(cycle + Mathf.PI + 0.65f) * 44f, 0f, 0f);
        }

        private static void PoseWarhorseRear(WarhorseRig h, float x, float facing, float progress)
        {
            h.root.transform.position = new Vector3(x, 0f, 0f);
            h.root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            float e = Mathf.SmoothStep(0f, 1f, Mathf.Clamp01(progress));
            h.body.localPosition = new Vector3(0f, 1.18f + e * 0.36f, 0f);
            h.body.localRotation = Quaternion.Euler(-38f * e, 0f, 0f);
            h.neck.localRotation = Quaternion.Euler(18f * e, 0f, 0f);
            h.legs[0].localRotation = Quaternion.Euler(-48f * e, 0f, 0f);
            h.legs[1].localRotation = Quaternion.Euler(-36f * e, 0f, 0f);
            h.legs[2].localRotation = Quaternion.Euler(34f * e, 0f, 0f);
            h.legs[3].localRotation = Quaternion.Euler(34f * e, 0f, 0f);
        }

        private GameObject BuildFallbackChain(int idx)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cube);
            go.name = $"SF4_FallbackChain_{idx}";
            go.transform.SetParent(transform, false);
            var col = go.GetComponent<Collider>();
            if (col != null) Destroy(col);
            var mr = go.GetComponent<MeshRenderer>();
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            if (mr != null && pbr != null)
            {
                var m = new Material(pbr);
                m.SetColor("_BaseColor", new Color(0.22f, 0.78f, 0.96f, 1f));
                m.SetColor("_EmissionColor", new Color(0.45f, 1.75f, 2.35f, 1f));
                mr.sharedMaterial = m;
            }
            return go;
        }

        private GameObject BuildFallbackPillar(int idx)
        {
            var go = GameObject.CreatePrimitive(PrimitiveType.Cylinder);
            go.name = $"SF4_FallbackPillar_{idx}";
            go.transform.SetParent(transform, false);
            go.transform.localScale = new Vector3(0.24f, 1.15f, 0.24f);
            var col = go.GetComponent<Collider>();
            if (col != null) Destroy(col);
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

        private static GameObject CreatePart(PrimitiveType type, string name, Transform parent,
            Vector3 pos, Vector3 scale, Quaternion rot, Material mat)
        {
            var go = GameObject.CreatePrimitive(type);
            go.name = name;
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localRotation = rot;
            go.transform.localScale = scale;
            var col = go.GetComponent<Collider>();
            if (col != null) Destroy(col);
            var mr = go.GetComponent<MeshRenderer>();
            if (mr != null && mat != null) mr.sharedMaterial = mat;
            return go;
        }
    }
}
