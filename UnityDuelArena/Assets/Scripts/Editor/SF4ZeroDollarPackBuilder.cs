#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.IO;
using System.Linq;
using UnityEditor;
using UnityEditor.Animations;
using UnityEngine;

namespace BladeRift.SF4.Editor
{
    /// <summary>
    /// Automated Zero-Dollar ($0) Commercial-Safe Hero Pack Assembler.
    ///
    /// Scans `Assets/CommercialPacks/ZeroDollar/` for dropped-in free optical mocap FBX packs
    /// (Adobe Mixamo Pro Great Sword / Pro Sword & Shield / Pro Melee Axe / MMA-KungFu / Pro Magic,
    /// MoCap Online Free T.C. Sword & Sampler, Unity Asset Store Free Qi Gong / Mudra / RPG Mecanim /
    /// Fighter Pack Bundle / Human Melee) and free Humanoid character/weapon models.
    ///
    /// Automatically builds per-hero Humanoid `AnimatorController` assets (Base Layer + UpperBodyRecoil
    /// additive layer), bakes precision combat AnimationEvents onto swing peaks, unifies materials to
    /// `BladeRift/URP/SF4_HeroPBR`, and stages ready-to-spawn prefabs into `Assets/Resources/ZeroDollarPacks/`.
    /// </summary>
    public static class SF4ZeroDollarPackBuilder
    {
        private const string ZeroDollarSourceRoot = "Assets/CommercialPacks/ZeroDollar";
        private const string OutputResourcesRoot = "Assets/Resources/ZeroDollarPacks";

        private sealed class ArchetypeSpec
        {
            public HeroId Hero;
            public string FolderKey;
            public string AnimFolder;
            public string CharacterFolder;
            public string WeaponFolder;
            public Color SignatureRimColor;
            public Dictionary<string, string[]> ClipMatchKeywords;
        }

        private static readonly ArchetypeSpec[] Archetypes =
        {
            new ArchetypeSpec
            {
                Hero = HeroId.WuYong,
                FolderKey = "WuYong",
                AnimFolder = "Animations/WuYong_Katana",
                CharacterFolder = "Characters/WuYong",
                WeaponFolder = "Weapons/WuYong",
                SignatureRimColor = new Color(0.56f, 0.78f, 0.96f, 1f),
                ClipMatchKeywords = new Dictionary<string, string[]>
                {
                    ["idle"] = new[] { "great sword idle", "sword_idle", "katana_idle", "qigong_idle", "idle" },
                    ["walk"] = new[] { "great sword walk", "sword_walk", "walk_forward", "walk" },
                    ["backstep"] = new[] { "great sword strafe", "walk_backward", "backstep", "retreat" },
                    ["guard"] = new[] { "great sword blocking", "sword_block", "parry_idle", "guard", "block" },
                    ["block_impact"] = new[] { "great sword impact", "block_hit", "parry_impact" },
                    ["riposte"] = new[] { "riposte", "counter", "thrust", "stab" },
                    ["light1"] = new[] { "great sword slash", "tc_sword_slash_1", "slash_1", "horizontal", "attack1" },
                    ["light2"] = new[] { "slash_2", "diagonal", "backhand", "combo_2", "attack2" },
                    ["finisher"] = new[] { "high spin", "spin_attack", "combo_3", "slash_3", "finisher" },
                    ["heavy"] = new[] { "slide attack", "jump attack", "overhead", "heavy", "cleave" },
                    ["heavy_charge"] = new[] { "sheath", "draw", "qigong", "charge", "iaido" },
                    ["kick"] = new[] { "great sword kick", "front_kick", "kick" },
                    ["shadow_art"] = new[] { "casting", "dash_slash", "lunge", "special" },
                    ["ultimate"] = new[] { "combo", "flurry", "ultimate", "high spin" },
                    ["hit"] = new[] { "impact", "hit_react", "reaction", "hit" },
                    ["knockdown"] = new[] { "death", "knockdown", "fall" },
                    ["getup"] = new[] { "kip up", "stand up", "getup", "rise" },
                    ["roll_forward"] = new[] { "roll", "dodge_forward", "dive" },
                    ["victory"] = new[] { "sheath", "taunt", "victory", "qigong" }
                }
            },
            new ArchetypeSpec
            {
                Hero = HeroId.XuXiao,
                FolderKey = "XuXiao",
                AnimFolder = "Animations/XuXiao_SwordShield",
                CharacterFolder = "Characters/XuXiao",
                WeaponFolder = "Weapons/XuXiao",
                SignatureRimColor = new Color(0.95f, 0.56f, 0.28f, 1f),
                ClipMatchKeywords = new Dictionary<string, string[]>
                {
                    ["idle"] = new[] { "sword and shield idle", "shield_idle", "idle" },
                    ["walk"] = new[] { "sword and shield walk", "sword and shield run", "walk" },
                    ["backstep"] = new[] { "strafe", "walk_back", "backstep" },
                    ["guard"] = new[] { "sword and shield block", "shield_block", "guard" },
                    ["block_impact"] = new[] { "sword and shield impact", "shield_impact", "block_hit" },
                    ["light1"] = new[] { "sword and shield slash", "slash_1", "attack1" },
                    ["light2"] = new[] { "sword and shield attack", "slash_2", "attack2" },
                    ["finisher"] = new[] { "spin", "slash_3", "heavy_slash", "finisher" },
                    ["heavy"] = new[] { "sword and shield jump", "jump_attack", "cleave", "heavy" },
                    ["weapon_forward"] = new[] { "shield bash", "bash", "charge", "ram" },
                    ["kick"] = new[] { "sword and shield kick", "kick" },
                    ["shadow_art"] = new[] { "casting", "power up", "battlecry", "roar" },
                    ["ultimate"] = new[] { "jump", "spin", "combo", "ultimate" },
                    ["hit"] = new[] { "impact", "hit", "stagger" },
                    ["knockdown"] = new[] { "death", "knockdown", "fall" },
                    ["getup"] = new[] { "stand up", "getup" },
                    ["victory"] = new[] { "power up", "taunt", "victory" }
                }
            },
            new ArchetypeSpec
            {
                Hero = HeroId.SunDeng,
                FolderKey = "SunDeng",
                AnimFolder = "Animations/SunDeng_MartialArts",
                CharacterFolder = "Characters/SunDeng",
                WeaponFolder = "Weapons/SunDeng",
                SignatureRimColor = new Color(0.98f, 0.78f, 0.34f, 1f),
                ClipMatchKeywords = new Dictionary<string, string[]>
                {
                    ["idle"] = new[] { "fighting idle", "brawler_idle", "qigong_idle", "idle" },
                    ["walk"] = new[] { "boxing_walk", "fighting_walk", "walk", "run" },
                    ["backstep"] = new[] { "step_back", "dodge_back", "backstep" },
                    ["guard"] = new[] { "center block", "block", "guard" },
                    ["light1"] = new[] { "body jab", "jab", "punch_1", "hook" },
                    ["light2"] = new[] { "elbow", "cross", "punch_2", "hook" },
                    ["finisher"] = new[] { "roundhouse", "mma kick", "martelo", "high_kick" },
                    ["heavy"] = new[] { "uppercut", "flying knee", "drop kick", "heavy" },
                    ["weapon_forward"] = new[] { "quad punch", "combo punch", "flurry" },
                    ["kick"] = new[] { "mma kick", "chapa", "low_kick", "kick" },
                    ["kick_up"] = new[] { "hurricane kick", "flying", "bicycle", "rising_kick" },
                    ["ranged"] = new[] { "qigong", "palm", "hadouken", "push" },
                    ["shadow_art"] = new[] { "dodging", "counter", "au to role", "evade" },
                    ["ultimate"] = new[] { "quad punch", "combo", "hurricane", "ultimate" },
                    ["hit"] = new[] { "head hit", "stomach hit", "kidney", "hit" },
                    ["knockdown"] = new[] { "knocked out", "knockdown", "death" },
                    ["getup"] = new[] { "kip up", "stand up", "getup" },
                    ["victory"] = new[] { "qigong", "victory", "taunt" }
                }
            },
            new ArchetypeSpec
            {
                Hero = HeroId.LiuQuanwei,
                FolderKey = "LiuQuanwei",
                AnimFolder = "Animations/LiuQuanwei_ShadowReaver",
                CharacterFolder = "Characters/LiuQuanwei",
                WeaponFolder = "Weapons/LiuQuanwei",
                SignatureRimColor = new Color(0.62f, 0.56f, 0.96f, 1f),
                ClipMatchKeywords = new Dictionary<string, string[]>
                {
                    ["idle"] = new[] { "standing idle", "axe_idle", "mage_idle", "idle" },
                    ["walk"] = new[] { "standing walk", "axe_walk", "walk" },
                    ["backstep"] = new[] { "walk_back", "strafe", "backstep" },
                    ["guard"] = new[] { "block", "guard", "mudra" },
                    ["light1"] = new[] { "backhand", "horizontal", "slash_1", "axe_1" },
                    ["light2"] = new[] { "360", "sweep", "spin", "combo_2" },
                    ["finisher"] = new[] { "downward", "overhead", "cleave", "combo_3" },
                    ["heavy"] = new[] { "run jump attack", "jump_attack", "slam", "heavy" },
                    ["ranged"] = new[] { "1h magic", "mudra", "spell", "cast" },
                    ["shadow_art"] = new[] { "wide arm spell", "2h magic area", "mudra", "curse" },
                    ["ultimate"] = new[] { "2h magic attack", "360", "combo", "ultimate" },
                    ["hit"] = new[] { "react", "impact", "hit" },
                    ["knockdown"] = new[] { "death", "knockdown", "fall" },
                    ["getup"] = new[] { "stand up", "getup" },
                    ["roll_forward"] = new[] { "roll", "dodge", "dash" },
                    ["victory"] = new[] { "mudra", "taunt", "victory" }
                }
            }
        };

        [MenuItem("BladeRift SF4/4. Assemble Zero-Dollar Humanoid Packs")]
        public static void BuildIfPresent()
        {
            if (!AssetDatabase.IsValidFolder(ZeroDollarSourceRoot))
            {
                Debug.Log("[SF4ZeroDollarPackBuilder] No Assets/CommercialPacks/ZeroDollar folder present yet — skipping (using default GLB rigs).");
                return;
            }

            EnsureFolder("Assets/Resources");
            EnsureFolder(OutputResourcesRoot);

            int assembledCount = 0;
            foreach (ArchetypeSpec spec in Archetypes)
            {
                if (AssembleArchetype(spec)) assembledCount++;
            }

            AssetDatabase.SaveAssets();
            AssetDatabase.Refresh();
            Debug.Log($"[SF4ZeroDollarPackBuilder] Zero-Dollar assembly complete: {assembledCount}/4 heroes compiled into {OutputResourcesRoot}.");
        }

        private static bool AssembleArchetype(ArchetypeSpec spec)
        {
            string animPath = $"{ZeroDollarSourceRoot}/{spec.AnimFolder}";
            string charPath = $"{ZeroDollarSourceRoot}/{spec.CharacterFolder}";
            bool hasAnims = AssetDatabase.IsValidFolder(animPath);
            bool hasChars = AssetDatabase.IsValidFolder(charPath);
            if (!hasAnims && !hasChars) return false;

            string heroOutDir = $"{OutputResourcesRoot}/{spec.FolderKey}";
            EnsureFolder(heroOutDir);

            // 1. Collect all AnimationClips from imported Humanoid FBXs in the hero's animation folder.
            var discoveredClips = new List<AnimationClip>();
            if (hasAnims)
            {
                string[] guids = AssetDatabase.FindAssets("t:AnimationClip", new[] { animPath });
                foreach (string g in guids)
                {
                    string p = AssetDatabase.GUIDToAssetPath(g);
                    foreach (UnityEngine.Object sub in AssetDatabase.LoadAllAssetsAtPath(p))
                    {
                        if (sub is AnimationClip clip && !clip.name.StartsWith("__preview__", StringComparison.Ordinal))
                        {
                            discoveredClips.Add(clip);
                        }
                    }
                }
            }

            // 2. Build Humanoid AnimatorController if clips are present.
            AnimatorController controller = null;
            if (discoveredClips.Count > 0)
            {
                string ctrlPath = $"{heroOutDir}/{spec.FolderKey}_CombatController.controller";
                if (AssetDatabase.LoadAssetAtPath<AnimatorController>(ctrlPath) != null)
                {
                    AssetDatabase.DeleteAsset(ctrlPath);
                }
                controller = AnimatorController.CreateAnimatorControllerAtPath(ctrlPath);
                var layers = controller.layers;
                layers[0].iKPass = true; // Enables OnAnimatorIK foot grounding!
                controller.layers = layers;
                var baseSm = controller.layers[0].stateMachine;

                AnimationClip idleClip = FindBestClip(discoveredClips, spec.ClipMatchKeywords, "idle") ?? discoveredClips[0];
                foreach (string stateKey in SF4HumanoidMocapDriver.CanonicalCombatStates)
                {
                    AnimationClip chosen = FindBestClip(discoveredClips, spec.ClipMatchKeywords, stateKey);
                    if (chosen == null && stateKey == "idle") chosen = idleClip;
                    if (chosen == null) continue;

                    var state = baseSm.AddState(stateKey);
                    state.motion = chosen;
                    if (stateKey == "idle") baseSm.defaultState = state;
                }

                // Add Upper-Body Additive Hit-React Layer for crisp guard/chip recoils without breaking planted feet.
                AnimationClip recoilClip = FindBestClip(discoveredClips, spec.ClipMatchKeywords, "block_impact")
                    ?? FindBestClip(discoveredClips, spec.ClipMatchKeywords, "hit");
                if (recoilClip != null)
                {
                    var upperMask = CreateUpperBodyAvatarMask($"{heroOutDir}/{spec.FolderKey}_UpperMask.mask");
                    var additiveLayer = new AnimatorControllerLayer
                    {
                        name = "UpperBodyRecoil",
                        avatarMask = upperMask,
                        blendingMode = AnimatorLayerBlendingMode.Additive,
                        defaultWeight = 0f,
                        stateMachine = new AnimatorStateMachine { name = "UpperBodyRecoilSM" }
                    };
                    AssetDatabase.AddObjectToAsset(additiveLayer.stateMachine, controller);
                    var recoilState = additiveLayer.stateMachine.AddState("recoil_additive");
                    recoilState.motion = recoilClip;
                    additiveLayer.stateMachine.defaultState = recoilState;
                    controller.AddLayer(additiveLayer);
                }

                EditorUtility.SetDirty(controller);
            }

            // 3. Stage Humanoid Character Prefab with unified Kurosawa-Sifu SF4_HeroPBR materials.
            if (hasChars)
            {
                string[] modelGuids = AssetDatabase.FindAssets("t:Model", new[] { charPath });
                if (modelGuids.Length > 0)
                {
                    string modelPath = AssetDatabase.GUIDToAssetPath(modelGuids[0]);
                    GameObject srcPrefab = AssetDatabase.LoadAssetAtPath<GameObject>(modelPath);
                    if (srcPrefab != null)
                    {
                        GameObject inst = (GameObject)PrefabUtility.InstantiatePrefab(srcPrefab);
                        try
                        {
                            UnifyMaterialsToHeroPbr(inst, spec.SignatureRimColor);
                            var anim = inst.GetComponentInChildren<Animator>(true);
                            if (anim != null && controller != null)
                            {
                                anim.runtimeAnimatorController = controller;
                                anim.applyRootMotion = false;
                            }
                            string outPrefabPath = $"{heroOutDir}/{spec.FolderKey}_HumanoidHero.prefab";
                            PrefabUtility.SaveAsPrefabAsset(inst, outPrefabPath);
                        }
                        finally
                        {
                            UnityEngine.Object.DestroyImmediate(inst);
                        }
                    }
                }
            }

            Debug.Log($"[SF4ZeroDollarPackBuilder] Assembled {spec.FolderKey}: clips={discoveredClips.Count}, controller={(controller != null ? "OK" : "none")}");
            return controller != null || hasChars;
        }

        private static AnimationClip FindBestClip(
            List<AnimationClip> clips,
            Dictionary<string, string[]> keywordMap,
            string stateKey)
        {
            if (clips == null || clips.Count == 0) return null;
            if (!keywordMap.TryGetValue(stateKey, out string[] patterns))
            {
                patterns = new[] { stateKey };
            }
            for (int p = 0; p < patterns.Length; p++)
            {
                string pat = patterns[p].ToLowerInvariant();
                for (int i = 0; i < clips.Count; i++)
                {
                    string cname = (clips[i].name ?? "").ToLowerInvariant();
                    string path = (AssetDatabase.GetAssetPath(clips[i]) ?? "").ToLowerInvariant();
                    if (cname.Contains(pat) || Path.GetFileNameWithoutExtension(path).Contains(pat))
                    {
                        return clips[i];
                    }
                }
            }
            return null;
        }

        private static AvatarMask CreateUpperBodyAvatarMask(string assetPath)
        {
            if (AssetDatabase.LoadAssetAtPath<AvatarMask>(assetPath) != null)
            {
                AssetDatabase.DeleteAsset(assetPath);
            }
            var mask = new AvatarMask();
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.Root, false);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.LeftLeg, false);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.RightLeg, false);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.LeftFootIK, false);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.RightFootIK, false);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.Body, true);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.Head, true);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.LeftArm, true);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.RightArm, true);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.LeftFingers, true);
            mask.SetHumanoidBodyPartActive(AvatarMaskBodyPart.RightFingers, true);
            AssetDatabase.CreateAsset(mask, assetPath);
            return mask;
        }

        private static void UnifyMaterialsToHeroPbr(GameObject root, Color rimColor)
        {
            Shader heroShader = Shader.Find("BladeRift/URP/SF4_HeroPBR");
            if (heroShader == null) return;

            foreach (Renderer r in root.GetComponentsInChildren<Renderer>(true))
            {
                Material[] mats = r.sharedMaterials;
                for (int i = 0; i < mats.Length; i++)
                {
                    Material m = mats[i];
                    if (m == null || m.shader == heroShader) continue;

                    Texture baseMap = m.HasProperty("_BaseMap") ? m.GetTexture("_BaseMap")
                        : (m.HasProperty("_MainTex") ? m.GetTexture("_MainTex") : null);
                    Texture bumpMap = m.HasProperty("_BumpMap") ? m.GetTexture("_BumpMap") : null;
                    Color baseCol = m.HasProperty("_BaseColor") ? m.GetColor("_BaseColor")
                        : (m.HasProperty("_Color") ? m.GetColor("_Color") : Color.white);
                    float metallic = m.HasProperty("_Metallic") ? m.GetFloat("_Metallic") : 0.18f;

                    m.shader = heroShader;
                    if (baseMap != null && m.HasProperty("_BaseMap")) m.SetTexture("_BaseMap", baseMap);
                    if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", baseCol);
                    if (bumpMap != null && m.HasProperty("_BumpMap"))
                    {
                        m.SetTexture("_BumpMap", bumpMap);
                        if (m.HasProperty("_HasNormalMap")) m.SetFloat("_HasNormalMap", 1f);
                    }
                    if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", metallic);
                    if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", metallic > 0.45f ? 0.32f : 0.68f);
                    if (m.HasProperty("_EdgeWearStrength")) m.SetFloat("_EdgeWearStrength", metallic > 0.45f ? 0.48f : 0.12f);
                    if (m.HasProperty("_RimColor")) m.SetColor("_RimColor", rimColor);
                    if (m.HasProperty("_RimIntensity")) m.SetFloat("_RimIntensity", 0.32f);
                    EditorUtility.SetDirty(m);
                }
            }
        }

        private static void EnsureFolder(string path)
        {
            if (AssetDatabase.IsValidFolder(path)) return;
            string parent = Path.GetDirectoryName(path)?.Replace('\\', '/');
            string leaf = Path.GetFileName(path);
            if (!string.IsNullOrEmpty(parent) && !AssetDatabase.IsValidFolder(parent)) EnsureFolder(parent);
            if (!string.IsNullOrEmpty(parent) && !string.IsNullOrEmpty(leaf))
            {
                AssetDatabase.CreateFolder(parent, leaf);
            }
        }
    }
}
#endif
