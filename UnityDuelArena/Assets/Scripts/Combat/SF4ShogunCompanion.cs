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
    /// Live rigged 3D Spectral Oni-Kabuto Samurai Companion for Wu Yong (Shogun) —
    /// 1:1 Unity URP 14 port of Swift's `DuelShogunCompanionNode`:
    /// - Instantiates the FULL rigged `DuelChar_wuYong.glb` with all 36 Legacy animations (0.96x height ~1.77m).
    /// - Strips the human portrait head mesh (`WuYong_HighResHead` / face/hair) and mounts a sculpted
    ///   Dark-Lacquer Suji-bachi Samurai Kabuto + Mabizashi Visor + Gold Brow Trim + 3-Tier Layered Shikoro +
    ///   Demon Oni Menpo War Mask + Swept Hammered-Gold Kuwa-gata Crescent Horns + Blazing Cyan/Crimson Oni Slit Eyes
    ///   directly onto the live `head` bone!
    /// - Applies forged obsidian-steel PBR + intense spectral cyan/crimson Fresnel rim + billowing GPU ink smoke.
    /// - ALWAYS present on the battlefield following behind Wu Yong (`Z = +0.62m` in Unity camera depth!),
    ///   breathing/walking independently, shadow-stepping when switching sides, and executing an asynchronous
    ///   3-phase Odachi raid (`Windup: dash_forward -> heavy_charge` -> `Strike: shogun_fierce 0.18..0.44`
    ///   with live Odachi slash VFX & unblockable hit -> `Recover: shogun_fierce 0.44..0.86`).
    /// - Grounds itself every frame via exact bind-pose boot sole markers so it NEVER floats or sinks underground!
    /// </summary>
    public sealed class SF4ShogunCompanion
    {
        public enum CompanionPhase
        {
            Follow = 0,
            Windup = 1,
            Strike = 2,
            Strike2 = 3,
            Recover = 4
        }

        public readonly GameObject Root;
        public CompanionPhase Phase { get; private set; } = CompanionPhase.Follow;
        public float WorldX { get; private set; }
        public float Facing { get; private set; } = 1f;
        public bool IsRaidReady => Phase == CompanionPhase.Follow && cooldownTicks <= 0;
        public int CooldownTicks => cooldownTicks;
        public int MaxCooldownTicks => 180; // 3.0s
        public int TotalAmbushHitsLanded { get; private set; }

        private readonly Transform modelRoot;
        private readonly Animation legacyAnim;
        private readonly GltfImport ownedGltf;
        private readonly Dictionary<string, string> clipLookup = new(StringComparer.OrdinalIgnoreCase);
        private readonly List<Renderer> armorRenderers = new();
        private readonly List<Material> armorMaterials = new();
        private readonly List<Material> eyeMaterials = new();
        private readonly List<Material> ownedMaterials = new();
        private readonly List<Mesh> ownedMeshes = new();
        private readonly ParticleSystem inkSmoke;

        private Transform pelvisBone;
        private Vector3 pelvisRestPos;
        private Transform soleLeft;
        private Transform soleRight;
        private Transform weaponBone;
        private float groundBaseY;
        private string activeClip = "";

        private int phaseTicks;
        private int cooldownTicks;
        private int autoAmbushTicks = 135; // Autonomously sneaks out from mid-arena to ambush the enemy twice every ~4.5s!
        private bool strikeHitApplied;
        private float smoothedX;
        private float currentZ = 0.84f;
        private Vector3 prevSimPos;
        private Vector3 simPos;
        private bool hasSmoothedX;
        private float shadowStepFade;
        private float lastFacing;
        private float idlePhaseOffset = 0.38f;
        private bool paletteInitialized;
        private bool lastIsCrimson;
        private float lastRimStrength = -1f;
        private float lastShadowBlend = -1f;
        private CompanionPhase lastSmokePhase = (CompanionPhase)(-1);

        private const int WindupTicks = 13;
        private const int Strike1Ticks = 11;
        private const int Strike2Ticks = 12;
        private const int RecoverTicks = 14;
        private const int AutoAmbushCadenceTicks = 270; // 4.5s between autonomous twin-slash sneak ambushes

        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");
        private static readonly int RimIntensityProp = Shader.PropertyToID("_RimIntensity");
        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int ImpactFlashProp = Shader.PropertyToID("_ImpactFlash");
        private static readonly int EmissionColorProp = Shader.PropertyToID("_EmissionColor");

        private SF4ShogunCompanion(
            GameObject root,
            Transform modelRoot,
            Animation anim,
            ParticleSystem smoke,
            GltfImport ownedImport = null)
        {
            Root = root;
            this.modelRoot = modelRoot;
            legacyAnim = anim;
            inkSmoke = smoke;
            ownedGltf = ownedImport;
            if (smoke != null)
            {
                var psr = smoke.GetComponent<ParticleSystemRenderer>();
                if (psr != null && psr.sharedMaterial != null) ownedMaterials.Add(psr.sharedMaterial);
            }
        }

        public void SetParticlesPaused(bool paused)
        {
            if (inkSmoke == null) return;
            if (paused) inkSmoke.Pause(true);
            else if (Root != null && Root.activeInHierarchy) inkSmoke.Play(true);
        }

        public static async Task<SF4ShogunCompanion> CreateAsync(
            Transform parent,
            int sideIndex,
            string glbPath,
            GltfImport sharedGltf = null)
        {
            if (sharedGltf == null && (string.IsNullOrEmpty(glbPath) || !File.Exists(glbPath))) return null;

            var root = new GameObject($"SF4_ShogunCompanion_{sideIndex}");
            root.transform.SetParent(parent, false);
            var modelHolder = new GameObject("Model");
            modelHolder.transform.SetParent(root.transform, false);

            GltfImport gltf = sharedGltf;
            bool ownsImport = false;
            if (gltf == null)
            {
                var matGen = new SF4GltfMaterialGenerator(isHero: true);
                gltf = new GltfImport(materialGenerator: matGen);
                ownsImport = true;
                var settings = new ImportSettings
                {
                    AnimationMethod = AnimationMethod.Legacy,
                    GenerateMipMaps = true,
                    AnisotropicFilterLevel = 4
                };
                byte[] bytes = await Task.Run(() => File.ReadAllBytes(glbPath));
                bool ok = await gltf.LoadGltfBinary(bytes, new Uri(Path.GetFullPath(glbPath)), settings);
                if (!ok)
                {
                    gltf.Dispose();
                    DestroySafe(root);
                    return null;
                }
            }
            var instSettings = new InstantiationSettings { SkinUpdateWhenOffscreen = false };
            var instantiator = new GameObjectInstantiator(gltf, modelHolder.transform, null, instSettings);
            if (!await gltf.InstantiateMainSceneAsync(instantiator))
            {
                if (ownsImport) gltf.Dispose();
                DestroySafe(root);
                return null;
            }

            Animation anim = instantiator.SceneInstance?.LegacyAnimation ?? modelHolder.GetComponentInChildren<Animation>(true);
            AnimationClip[] clips = gltf.GetAnimationClips();
            var smoke = BuildInkSmoke(root.transform);
            var comp = new SF4ShogunCompanion(root, modelHolder.transform, anim, smoke, ownsImport ? gltf : null);
            comp.InitializeRig(clips);
            return comp;
        }

        /// <summary>Synchronous Editor factory for headless URP batchmode visual & gameplay self-checks.</summary>
        public static SF4ShogunCompanion CreateSync(
            Transform parent, int sideIndex, GameObject loadedModelHolder,
            Animation anim, AnimationClip[] clips)
        {
            var root = new GameObject($"SF4_ShogunCompanion_{sideIndex}");
            root.transform.SetParent(parent, false);
            loadedModelHolder.transform.SetParent(root.transform, false);
            var smoke = BuildInkSmoke(root.transform);
            var comp = new SF4ShogunCompanion(root, loadedModelHolder.transform, anim, smoke, null);
            comp.InitializeRig(clips);
            return comp;
        }

        private void InitializeRig(AnimationClip[] clips)
        {
            if (legacyAnim != null)
            {
                legacyAnim.playAutomatically = false;
                legacyAnim.cullingType = AnimationCullingType.AlwaysAnimate;
                if (clips != null)
                {
                    for (int i = 0; i < clips.Length; i++)
                    {
                        var c = clips[i];
                        if (c == null) continue;
                        c.legacy = true;
                        if (legacyAnim.GetClip(c.name) == null) legacyAnim.AddClip(c, c.name);
                    }
                }
                foreach (AnimationState st in legacyAnim)
                {
                    if (st == null || st.clip == null) continue;
                    string norm = st.name.Trim().ToLowerInvariant();
                    if (norm.EndsWith("_wuyong_rig", StringComparison.Ordinal))
                        norm = norm.Substring(0, norm.Length - "_wuyong_rig".Length);
                    if (!clipLookup.ContainsKey(st.name)) clipLookup[st.name] = st.name;
                    if (!clipLookup.ContainsKey(norm)) clipLookup[norm] = st.name;
                }
            }

            // Strip human portrait head mesh & re-tint samurai armor to forged obsidian-steel spectral aesthetic!
            var staticBounds = new Bounds(new Vector3(0f, 1.1f, 0f), new Vector3(4.5f, 3.8f, 4.5f));
            var stripTargets = new List<GameObject>();
            foreach (Renderer r in modelRoot.GetComponentsInChildren<Renderer>(true))
            {
                if (r is SkinnedMeshRenderer smr)
                {
                    smr.updateWhenOffscreen = false;
                    smr.localBounds = staticBounds;
                }
                string rn = r.name.ToLowerInvariant();
                bool isPortraitHead = rn == "wu_headgear" || rn.Contains("highreshead") || rn.Contains("cleanhead")
                    || rn.Contains("portrait") || rn.Contains("head_donor") || rn.Contains("hair")
                    || rn.Contains("neck_bridge") || rn.Contains("wuyong_neck");
                if (!isPortraitHead && r.sharedMaterial != null)
                {
                    string mn = r.sharedMaterial.name.ToLowerInvariant();
                    if (mn.Contains("skin") || mn.Contains("head") || mn.Contains("face") || mn.Contains("neck") || mn.StartsWith("material."))
                        isPortraitHead = true;
                }
                if (isPortraitHead)
                {
                    stripTargets.Add(r.gameObject);
                    continue;
                }

                r.shadowCastingMode = ShadowCastingMode.Off;
                var sharedMats = r.sharedMaterials;
                var mats = new Material[sharedMats.Length];
                for (int m = 0; m < sharedMats.Length; m++)
                {
                    if (sharedMats[m] == null) continue;
                    var mat = new Material(sharedMats[m]) { name = sharedMats[m].name + "_Retainer" };
                    mats[m] = mat;
                    ownedMaterials.Add(mat);
                    armorMaterials.Add(mat);
                    string mn = mat.name.ToLowerInvariant();
                    Color baseCol = mat.HasProperty("_BaseColor") ? mat.GetColor("_BaseColor") : Color.white;
                    if (mn.Contains("wpn") || mn.Contains("weapon") || mn.Contains("katana") || mn.Contains("odachi") || mn.Contains("blade"))
                    {
                        mat.SetColor("_BaseColor", baseCol * new Color(0.42f, 0.56f, 0.72f, 1f));
                        if (mat.HasProperty("_Metallic")) mat.SetFloat("_Metallic", 0.94f);
                        if (mat.HasProperty("_Roughness")) mat.SetFloat("_Roughness", 0.20f);
                        if (mat.HasProperty("_WeaponGlowColor")) mat.SetVector("_WeaponGlowColor", new Vector4(0.32f, 1.45f, 2.25f, 1f));
                        if (mat.HasProperty("_WeaponGlow")) mat.SetFloat("_WeaponGlow", 0.55f);
                    }
                    else if (mn.Contains("cloth") || mn.Contains("tie") || mn.Contains("sash") || mn.Contains("belt") || mn.Contains("skirt"))
                    {
                        mat.SetColor("_BaseColor", baseCol * new Color(0.10f, 0.12f, 0.18f, 1f));
                    }
                    else
                    {
                        // Authentic dark obsidian-lacquer shadow samurai phantom (NOT a bright neon blue toy!)
                        mat.SetColor("_BaseColor", baseCol * new Color(0.14f, 0.17f, 0.24f, 1f));
                        if (mat.HasProperty("_Metallic")) mat.SetFloat("_Metallic", Mathf.Max(0.74f, mat.GetFloat("_Metallic")));
                        if (mat.HasProperty("_Roughness")) mat.SetFloat("_Roughness", Mathf.Min(0.34f, mat.GetFloat("_Roughness")));
                    }
                    if (mat.HasProperty("_RimPower")) mat.SetFloat("_RimPower", 3.4f);
                    if (mat.HasProperty("_RimIntensity")) mat.SetFloat("_RimIntensity", 0.42f);
                }
                r.sharedMaterials = mats;
                armorRenderers.Add(r);
            }
            for (int i = 0; i < stripTargets.Count; i++)
            {
                var r = stripTargets[i].GetComponent<Renderer>();
                if (r != null) r.enabled = false;
            }

            // Locate skeleton sockets & mount the sculpted Oni-Kabuto + Demon Menpo + Kuwa-gata Horns onto `head`!
            Transform headBone = null, footL = null, footR = null;
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.ToLowerInvariant();
                if (pelvisBone == null && (n == "pelvis" || n == "hips")) pelvisBone = t;
                if (headBone == null && n == "head") headBone = t;
                if (footL == null && (n == "foot_l" || n == "foot.l" || n == "leftfoot")) footL = t;
                if (footR == null && (n == "foot_r" || n == "foot.r" || n == "rightfoot")) footR = t;
                if (weaponBone == null && (n == "weapon_r" || n == "hand_r")) weaponBone = t;
            }

            if (headBone != null)
            {
                GameObject kabuto = BuildSamuraiKabutoAndOniMask();
                kabuto.transform.SetParent(headBone, false);
                // Align Kabuto cleanly forward along head bone (+Z forward in glTFast space)
                kabuto.transform.localPosition = new Vector3(0f, 0.02f, 0.01f);
                kabuto.transform.localRotation = Quaternion.identity;
            }

            // Sample idle once, normalize height to 0.96x Shogun (~1.77m) and attach boot sole markers!
            DriveClip("idle", 0f);
            if (pelvisBone != null) pelvisRestPos = pelvisBone.localPosition;
            NormalizeAndGround(1.77f);
            soleLeft = AttachSoleMarker(footL, "SF4_RetainerSole_L");
            soleRight = AttachSoleMarker(footR, "SF4_RetainerSole_R");
            ApplySpectralPalette(isCrimson: false, rimStrength: 1.35f, shadowBlend: 0.48f);
        }

        public void ResetForRound(float ownerX, float ownerFacing)
        {
            Phase = CompanionPhase.Follow;
            phaseTicks = 0;
            cooldownTicks = 0;
            autoAmbushTicks = 135; // First autonomous mid-arena twin-slash sneak ambush triggers ~2.25s after Round start!
            strikeHitApplied = false;
            Facing = ownerFacing;
            lastFacing = ownerFacing;
            // Original Shogun Puppet stands ominously at CENTER ARENA midfield (NOT hiding behind Wu Yong's back!)
            WorldX = Mathf.Clamp(ownerFacing * -0.18f, -1.25f, 1.25f);
            smoothedX = WorldX;
            hasSmoothedX = true;
            currentZ = 0.84f;
            shadowStepFade = 0f;
            simPos = new Vector3(WorldX, 0f, currentZ);
            prevSimPos = simPos;
            Root.SetActive(true);
            Root.transform.localScale = Vector3.one;
            Root.transform.position = simPos;
            Root.transform.rotation = Quaternion.Euler(0f, Facing >= 0f ? 90f : -90f, 0f);
            DriveClip("idle", idlePhaseOffset);
            GroundImmediate();
        }

        public void RetractToFollow()
        {
            if (Phase != CompanionPhase.Follow)
            {
                Phase = CompanionPhase.Recover;
                phaseTicks = 0;
                strikeHitApplied = true;
            }
        }

        public void StepIdleDuringWait(float timeSec, float facing)
        {
            if (Root == null) return;
            if (!Root.activeSelf) Root.SetActive(true);
            Facing = facing;
            Root.transform.localScale = Vector3.one;
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            DriveLoop("idle", timeSec, 0.90f);
            ApplySpectralPalette(isCrimson: false, rimStrength: 1.35f, shadowBlend: 0.48f);
            GroundImmediate();
        }

        public void ApplyInterpolatedTransform(float alpha)
        {
            if (Root == null || !Root.activeSelf) return;
            Root.transform.position = Vector3.Lerp(prevSimPos, simPos, Mathf.Clamp01(alpha));
        }

        public void SetPrewarmVisible(bool active, Camera cam = null)
        {
            if (Root == null) return;
            Root.SetActive(active);
            if (active)
            {
                Vector3 anchor = cam != null
                    ? cam.transform.position + cam.transform.forward * 4.2f
                    : new Vector3(0f, 1.15f, -1.0f);
                Root.transform.position = anchor + new Vector3(0.02f, 0f, 0f);
                Root.transform.localScale = Vector3.one * 0.015f;
            }
            else
            {
                Root.transform.localScale = Vector3.one;
            }
        }

        public bool TriggerRaid(SF4FighterController owner, SF4FighterController target, SF4VFXPool vfx, bool bypassCooldown = false, bool crossUp = false)
        {
            if ((!bypassCooldown && !IsRaidReady) || owner == null || target == null) return false;
            Phase = CompanionPhase.Windup;
            phaseTicks = 0;
            strikeHitApplied = false;
            if (!bypassCooldown) cooldownTicks = MaxCooldownTicks;
            autoAmbushTicks = AutoAmbushCadenceTicks;
            if (crossUp)
            {
                // 影武者主动夹击: shadow-step cleanly BEHIND the opponent to set up a true left/right sandwich!
                vfx?.SpawnInkCloud(Root.transform.position + Vector3.up * 1.0f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.90f, 1.35f, 0.42f);
                float behindX = Mathf.Clamp(target.transform.position.x + owner.Facing * 1.12f, -4.15f, 4.15f);
                WorldX = behindX;
                smoothedX = behindX;
                currentZ = 0.08f;
                simPos = new Vector3(behindX, 0f, currentZ);
                prevSimPos = simPos;
                Root.transform.position = simPos;
                Facing = -owner.Facing;
                Root.transform.rotation = Quaternion.Euler(0f, Facing >= 0f ? 90f : -90f, 0f);
            }
            else
            {
                Facing = target.transform.position.x >= WorldX ? 1f : -1f;
            }
            vfx?.SpawnInkCloud(Root.transform.position + Vector3.up * 1.0f, SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.95f, 1.45f, 0.45f);
            return true;
        }

        /// <summary>Poses the live Oni-Kabuto Retainer dramatically marching to mid-arena during Round-1 Intro!</summary>
        public void PoseIntroFormation(float ownerX, float facing, float localT, bool flashSalute, SF4VFXPool vfx)
        {
            if (Root == null) return;
            Root.SetActive(true);
            Root.transform.localScale = Vector3.one;
            Facing = facing;
            float u = Mathf.Clamp01(localT / 0.65f);
            float ease = 1f - Mathf.Pow(1f - u, 3f);
            float x = Mathf.Lerp(ownerX - facing * 1.40f, -facing * 0.18f, ease);
            WorldX = x;
            smoothedX = x;
            currentZ = 0.84f;
            simPos = new Vector3(x, 0f, currentZ);
            prevSimPos = simPos;
            Root.transform.position = simPos;
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);

            if (localT < 0.72f)
            {
                DriveClip("walk", (localT * 1.15f) % 1f);
            }
            else
            {
                float su = Mathf.Clamp01((localT - 0.72f) / 1.10f);
                DriveClip("shogun_fierce", 0.08f + su * 0.36f, fallback: "victory");
            }
            ApplySpectralPalette(isCrimson: false, rimStrength: flashSalute ? 2.15f : 1.45f, shadowBlend: flashSalute ? 0.78f : 0.50f);
            GroundImmediate();
            _ = vfx;
        }

        /// <summary>
        /// Steps autonomous 60Hz Shogun Puppet AI:
        /// - Patrols center-arena midfield (`X ≈ 0`, `Z = 0.84m`) eyeing the opponent.
        /// - Periodically launches autonomous **Twin-Slash Sneak Ambushes** (`Strike` + `Strike2` — two fast back-to-back slashes!)
        ///   before shadow-stepping back to mid-arena.
        /// Returns true on the exact tick either ambush Odachi slash lands on `opponent`!
        /// </summary>
        public bool Step60Hz(
            SF4FighterController owner,
            SF4FighterController opponent,
            int tickCount,
            bool shadowAura,
            SF4VFXPool vfx,
            out Vector3 hitContactPt)
        {
            hitContactPt = Vector3.zero;
            if (Root == null || owner == null || opponent == null) return false;
            if (!Root.activeSelf) Root.SetActive(true);
            if (Root.transform.localScale != Vector3.one) Root.transform.localScale = Vector3.one;

            prevSimPos = simPos;

            bool ownerInCinematicMove = owner.CurrentMove == MoveId.Phase2Ultimate
                || owner.CurrentMove == MoveId.ThrowForward
                || owner.CurrentMove == MoveId.ThrowBack
                || owner.CurrentMove == MoveId.WeaponForward
                || owner.CurrentMove == MoveId.ShogunFierce;

            if (cooldownTicks > 0) cooldownTicks--;
            if (Phase == CompanionPhase.Follow && autoAmbushTicks > 0 && !ownerInCinematicMove) autoAmbushTicks--;

            bool landedHit = false;
            float dt = 1f / 60f;

            switch (Phase)
            {
                case CompanionPhase.Follow:
                {
                    // Mid-arena spectral sentinel: holds center-stage midground right between both fighters!
                    float arenaMid = Mathf.Clamp(Mathf.Lerp(0f, (owner.transform.position.x + opponent.transform.position.x) * 0.5f, 0.35f), -1.65f, 1.65f);
                    float diff = arenaMid - WorldX;
                    float maxStep = 2.45f * dt;
                    int moveDir = 0;
                    if (Mathf.Abs(diff) > 0.08f)
                    {
                        WorldX += Mathf.Clamp(diff, -maxStep, maxStep);
                        moveDir = diff > 0f ? 1 : -1;
                    }
                    Facing = opponent.transform.position.x >= WorldX ? 1f : -1f;
                    if (lastFacing != 0f && Facing != lastFacing)
                    {
                        shadowStepFade = 10f;
                    }
                    lastFacing = Facing;
                    if (shadowStepFade > 0f) shadowStepFade = Mathf.Max(0f, shadowStepFade - 1f);

                    currentZ = Mathf.Lerp(currentZ, shadowStepFade > 0.5f ? 1.12f : 0.84f, 0.22f);
                    if (moveDir != 0)
                    {
                        bool forward = (moveDir > 0 && Facing > 0f) || (moveDir < 0 && Facing < 0f);
                        DriveLoop(forward ? "walk" : "backstep", (tickCount + 11) / 60f, 0.96f);
                    }
                    else
                    {
                        DriveLoop("idle", (tickCount + 23) / 60f, 0.95f);
                    }
                    ApplySpectralPalette(shadowAura, shadowAura ? 1.65f : 1.32f, shadowAura ? 0.66f : 0.48f);

                    // Autonomous Periodic Twin-Slash Sneak Ambush ("没事偷袭敌方两下")!
                    // Pause while Wu Yong performs his own impale-throw, grapple, or Phase-2 Ultimate so puppet never disrupts cinematics.
                    if (autoAmbushTicks <= 0
                        && !ownerInCinematicMove
                        && owner.Health > 0 && opponent.Health > 0
                        && owner.KnockdownTicks == 0
                        && opponent.KnockdownTicks == 0
                        && opponent.InvulnTicks == 0
                        && !opponent.IsMonkeyPerched)
                    {
                        autoAmbushTicks = AutoAmbushCadenceTicks + (tickCount % 60);
                        Phase = CompanionPhase.Windup;
                        phaseTicks = 0;
                        strikeHitApplied = false;
                        // Shadow-step vanish puff at midfield before darting onto the enemy!
                        vfx?.SpawnInkCloud(new Vector3(WorldX, 1.05f, currentZ), SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 0.95f, 1.35f, 0.42f);
                    }
                    break;
                }

                case CompanionPhase.Windup:
                {
                    phaseTicks++;
                    float oppX = opponent.transform.position.x;
                    // Sneak behind/flank opponent from opposite side of Wu Yong for classic pincer ambush!
                    float flankSide = owner.transform.position.x <= oppX ? 1f : -1f;
                    float targetStrikeX = Mathf.Clamp(oppX + flankSide * 1.12f, -4.15f, 4.15f);
                    Facing = oppX >= targetStrikeX ? 1f : -1f;
                    float u = Mathf.Clamp01(phaseTicks / (float)WindupTicks);
                    WorldX = Mathf.Lerp(WorldX, targetStrikeX, 0.30f);
                    currentZ = Mathf.Lerp(currentZ, 0.30f, 0.28f);
                    if (u < 0.46f) DriveClip("dash_forward", 0.14f + (u / 0.46f) * 0.72f, "walk");
                    else DriveClip("heavy_charge", 0.25f + ((u - 0.46f) / 0.54f) * 0.52f, "heavy");
                    ApplySpectralPalette(shadowAura, 1.95f, 0.74f);

                    if (phaseTicks >= WindupTicks)
                    {
                        Phase = CompanionPhase.Strike;
                        phaseTicks = 0;
                        strikeHitApplied = false;
                        Facing = oppX >= WorldX ? 1f : -1f;
                        Vector3 slashPos = new Vector3(WorldX + Facing * 0.62f, 1.18f, 0.12f);
                        Color wuyongCol = SF4HeroCatalog.SignatureHdrColor(HeroId.WuYong) * 1.45f;
                        vfx?.SpawnSlash3D(slashPos, Quaternion.Euler(-16f, Facing >= 0f ? 0f : 180f, 22f),
                            wuyongCol, scale: 0.78f, duration: 0.22f, wide: false);
                        vfx?.SpawnSlashGash(slashPos + new Vector3(Facing * 0.28f, 0.04f, -0.04f), Facing >= 0f ? -26f : 26f, wuyongCol, 1.35f, 0.20f);
                        float pan = Mathf.Clamp(WorldX / 4.0f, -0.7f, 0.7f);
                        SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.90f, pan, 1.04f);
                    }
                    break;
                }

                case CompanionPhase.Strike:
                {
                    // Sneak Ambush Slash #1 (第一刀偷袭斜斩)!
                    phaseTicks++;
                    float u = Mathf.Clamp01(phaseTicks / (float)Strike1Ticks);
                    currentZ = Mathf.Lerp(currentZ, 0.22f, 0.38f);
                    WorldX = Mathf.Clamp(WorldX + Facing * 2.1f * dt, -4.25f, 4.25f);
                    DriveClip("shogun_fierce", 0.16f + u * 0.26f, "heavy");
                    ApplySpectralPalette(shadowAura, 2.35f, 0.85f);

                    if (!strikeHitApplied && phaseTicks >= 3 && phaseTicks <= 7 && opponent.KnockdownTicks == 0 && opponent.InvulnTicks == 0 && !opponent.IsMonkeyPerched)
                    {
                        float signedDx = (opponent.transform.position.x - WorldX) * Facing;
                        // 0.76m jump-tuck ceiling lets a crisp jump clear the Retainer's horizontal ground ambush cleanly!
                        if (signedDx >= -0.45f && signedDx <= 2.15f && opponent.transform.position.y < 0.76f)
                        {
                            strikeHitApplied = true;
                            landedHit = true;
                            TotalAmbushHitsLanded++;
                            hitContactPt = opponent.transform.position + new Vector3(-Facing * 0.22f, 1.12f, 0f);
                        }
                    }

                    if (phaseTicks >= Strike1Ticks)
                    {
                        // Chain seamlessly into Sneak Ambush Slash #2 (第二刀回身反斩)!
                        Phase = CompanionPhase.Strike2;
                        phaseTicks = 0;
                        strikeHitApplied = false;
                        Facing = opponent.transform.position.x >= WorldX ? 1f : -1f;
                        Vector3 slash2Pos = new Vector3(WorldX + Facing * 0.64f, 1.12f, 0.08f);
                        Color cyanFlash = new Color(0.55f, 2.35f, 3.60f, 1f);
                        vfx?.SpawnSlash3D(slash2Pos, Quaternion.Euler(18f, Facing >= 0f ? 0f : 180f, -26f),
                            cyanFlash, scale: 0.82f, duration: 0.24f, wide: false);
                        vfx?.SpawnSlashGash(slash2Pos + new Vector3(Facing * 0.30f, -0.02f, -0.04f), Facing >= 0f ? 28f : -28f, cyanFlash, 1.48f, 0.22f);
                        float pan = Mathf.Clamp(WorldX / 4.0f, -0.7f, 0.7f);
                        SF4NativeBridge.Instance?.EmitSound("odachiSlice", 0.94f, pan, 1.12f);
                    }
                    break;
                }

                case CompanionPhase.Strike2:
                {
                    // Sneak Ambush Slash #2 (第二刀偷袭反手连斩)!
                    phaseTicks++;
                    float u = Mathf.Clamp01(phaseTicks / (float)Strike2Ticks);
                    currentZ = Mathf.Lerp(currentZ, 0.20f, 0.35f);
                    WorldX = Mathf.Clamp(WorldX + Facing * 1.9f * dt, -4.25f, 4.25f);
                    DriveClip("cross", 0.24f + u * 0.44f, "shogun_fierce");
                    ApplySpectralPalette(true, 2.50f, 0.88f);

                    if (!strikeHitApplied && phaseTicks >= 3 && phaseTicks <= 7 && opponent.KnockdownTicks == 0 && opponent.InvulnTicks == 0 && !opponent.IsMonkeyPerched)
                    {
                        float signedDx = (opponent.transform.position.x - WorldX) * Facing;
                        if (signedDx >= -0.45f && signedDx <= 2.25f && opponent.transform.position.y < 0.76f)
                        {
                            strikeHitApplied = true;
                            landedHit = true;
                            TotalAmbushHitsLanded++;
                            hitContactPt = opponent.transform.position + new Vector3(-Facing * 0.20f, 1.04f, 0f);
                        }
                    }

                    if (phaseTicks >= Strike2Ticks)
                    {
                        Phase = CompanionPhase.Recover;
                        phaseTicks = 0;
                    }
                    break;
                }

                case CompanionPhase.Recover:
                {
                    phaseTicks++;
                    float u = Mathf.Clamp01(phaseTicks / (float)RecoverTicks);
                    currentZ = Mathf.Lerp(currentZ, 0.80f, 0.22f);
                    WorldX = Mathf.Lerp(WorldX, 0f, 0.14f);
                    DriveClip("shogun_fierce", 0.50f + u * 0.36f, "heavy");
                    ApplySpectralPalette(shadowAura, 1.35f, 0.52f);
                    if (phaseTicks >= RecoverTicks)
                    {
                        Phase = CompanionPhase.Follow;
                        phaseTicks = 0;
                    }
                    break;
                }
            }

            if (!hasSmoothedX || Mathf.Abs(WorldX - smoothedX) > 2.4f)
            {
                smoothedX = WorldX;
                hasSmoothedX = true;
            }
            else
            {
                float alpha = (Phase == CompanionPhase.Strike || Phase == CompanionPhase.Strike2 || Phase == CompanionPhase.Windup) ? 0.52f : 0.30f;
                smoothedX = Mathf.Lerp(smoothedX, WorldX, alpha);
            }

            simPos = new Vector3(smoothedX, 0f, currentZ);
            Root.transform.position = simPos;
            Root.transform.rotation = Quaternion.Euler(0f, Facing >= 0f ? 90f : -90f, 0f);
            GroundImmediate();
            return landedHit;
        }

        public void Dispose()
        {
            ownedGltf?.Dispose();
            DestroySafe(Root);
            for (int i = 0; i < ownedMaterials.Count; i++) DestroySafe(ownedMaterials[i]);
            ownedMaterials.Clear();
            armorMaterials.Clear();
            eyeMaterials.Clear();
            for (int i = 0; i < ownedMeshes.Count; i++) DestroySafe(ownedMeshes[i]);
            ownedMeshes.Clear();
        }

        public void GroundImmediate()
        {
            if (pelvisBone != null)
            {
                Vector3 lp = pelvisBone.localPosition;
                float dz = lp.z - pelvisRestPos.z;
                lp.z = pelvisRestPos.z + Mathf.Clamp(dz, -0.18f, 0.18f);
                pelvisBone.localPosition = lp;
            }
            modelRoot.localPosition = new Vector3(0f, groundBaseY, 0f);
            float minY = float.MaxValue;
            if (soleLeft != null) minY = Mathf.Min(minY, soleLeft.position.y);
            if (soleRight != null) minY = Mathf.Min(minY, soleRight.position.y);
            if (minY < float.MaxValue)
            {
                float corr = Mathf.Clamp(0.002f - minY, -0.26f, 0.38f);
                modelRoot.localPosition = new Vector3(0f, groundBaseY + corr, 0f);
            }
        }

        private void DriveLoop(string key, float timeSec, float speedScale)
        {
            if (legacyAnim == null) return;
            string resolved = ResolveClip(key, "idle");
            if (string.IsNullOrEmpty(resolved)) return;
            AnimationState st = legacyAnim[resolved];
            if (st == null || st.clip == null) return;
            float len = Mathf.Max(0.2f, st.clip.length);
            float wrapped = (timeSec * speedScale) % len;
            st.wrapMode = WrapMode.Loop;
            st.speed = 0f;
            st.time = wrapped;
            if (!string.Equals(activeClip, resolved, StringComparison.Ordinal) || !legacyAnim.isPlaying)
            {
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClip = resolved;
            }
            legacyAnim.Sample();
        }

        public void DriveClip(string key, float normalized, string fallback = "idle")
        {
            if (legacyAnim == null) return;
            string resolved = ResolveClip(key, fallback);
            if (string.IsNullOrEmpty(resolved)) return;
            AnimationState st = legacyAnim[resolved];
            if (st == null || st.clip == null) return;
            st.wrapMode = WrapMode.ClampForever;
            st.speed = 0f;
            st.time = Mathf.Clamp01(normalized) * Mathf.Max(0.05f, st.clip.length);
            if (!string.Equals(activeClip, resolved, StringComparison.Ordinal) || !legacyAnim.isPlaying)
            {
                legacyAnim.Play(resolved, PlayMode.StopAll);
                activeClip = resolved;
            }
            legacyAnim.Sample();
        }

        private string ResolveClip(string key, string fallback)
        {
            if (!string.IsNullOrEmpty(key) && clipLookup.TryGetValue(key, out string exact)) return exact;
            if (!string.IsNullOrEmpty(fallback) && clipLookup.TryGetValue(fallback, out string fb)) return fb;
            if (clipLookup.TryGetValue("idle", out string idle)) return idle;
            return null;
        }

        private void ApplySpectralPalette(bool isCrimson, float rimStrength, float shadowBlend)
        {
            if (inkSmoke != null && lastSmokePhase != Phase)
            {
                lastSmokePhase = Phase;
                var em = inkSmoke.emission;
                em.rateOverTime = (Phase == CompanionPhase.Strike || Phase == CompanionPhase.Strike2)
                    ? 14f
                    : (Phase == CompanionPhase.Windup ? 10f : 4f);
            }

            if (paletteInitialized
                && lastIsCrimson == isCrimson
                && Mathf.Abs(lastRimStrength - rimStrength) < 0.01f
                && Mathf.Abs(lastShadowBlend - shadowBlend) < 0.01f)
            {
                return;
            }
            paletteInitialized = true;
            lastIsCrimson = isCrimson;
            lastRimStrength = rimStrength;
            lastShadowBlend = shadowBlend;

            // Direct unique material update (restores 100% URP SRP Batcher; linear HDR via SetVector!)
            // Keep armor body dark obsidian-charcoal with a razor spectral edge (ZERO neon-blue plastic washout!)
            float safeRim = Mathf.Clamp(rimStrength * 0.34f, 0.22f, 0.92f);
            float safeShadow = Mathf.Clamp(shadowBlend * 0.32f, 0.08f, 0.30f);
            Vector4 rimVec = isCrimson
                ? new Vector4(1.95f, 0.28f, 0.18f, 1f)
                : new Vector4(0.22f, 1.35f, 1.95f, 1f);
            for (int i = 0; i < armorMaterials.Count; i++)
            {
                var mat = armorMaterials[i];
                if (mat == null) continue;
                mat.SetVector(RimColorProp, rimVec);
                mat.SetFloat(RimIntensityProp, safeRim);
                mat.SetFloat(ShadowBlendProp, safeShadow);
                mat.SetFloat(ImpactFlashProp, 0f);
            }
            Vector4 eyeVec = isCrimson
                ? new Vector4(3.0f, 0.38f, 0.22f, 1f)
                : new Vector4(0.42f, 2.25f, 2.95f, 1f);
            for (int i = 0; i < eyeMaterials.Count; i++)
            {
                if (eyeMaterials[i] != null && eyeMaterials[i].HasProperty(EmissionColorProp))
                    eyeMaterials[i].SetVector(EmissionColorProp, eyeVec);
            }
        }

        private void NormalizeAndGround(float targetHeight)
        {
            modelRoot.localScale = Vector3.one;
            modelRoot.localPosition = Vector3.zero;
            if (!ComputeExactSpan(modelRoot, out float minY, out float maxY)) return;
            float h = Mathf.Max(0.25f, maxY - minY);
            float sc = Mathf.Clamp(targetHeight / h, 0.15f, 4.0f);
            modelRoot.localScale = Vector3.one * sc;
            if (ComputeExactSpan(modelRoot, out float sMinY, out _))
            {
                float rootY = modelRoot.parent != null ? modelRoot.parent.position.y : 0f;
                groundBaseY = rootY - sMinY;
                modelRoot.localPosition = new Vector3(0f, groundBaseY, 0f);
            }
        }

        private static bool ComputeExactSpan(Transform root, out float minY, out float maxY)
        {
            minY = float.MaxValue;
            maxY = float.MinValue;
            Mesh tmp = null;
            try
            {
                foreach (var r in root.GetComponentsInChildren<Renderer>(true))
                {
                    if (r == null || !r.enabled) continue;
                    if (r is SkinnedMeshRenderer smr && smr.sharedMesh != null)
                    {
                        if (tmp == null) tmp = new Mesh();
                        smr.BakeMesh(tmp, false);
                        var verts = tmp.vertices;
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
            finally { DestroySafe(tmp); }
            return minY < maxY;
        }

        private Transform AttachSoleMarker(Transform foot, string name)
        {
            if (foot == null) return null;
            Vector3 fLocal = modelRoot.InverseTransformPoint(foot.position);
            float drop = Mathf.Clamp(fLocal.y, 0.04f, 0.13f);
            Vector3 soleW = modelRoot.TransformPoint(new Vector3(fLocal.x, fLocal.y - drop, fLocal.z));
            var m = new GameObject(name).transform;
            m.SetParent(foot, false);
            m.localPosition = foot.InverseTransformPoint(soleW);
            return m;
        }

        /// <summary>
        /// Sculpted Dark-Lacquer Suji-bachi Samurai Kabuto + Mabizashi Visor + Gold Brow Trim +
        /// 3-Tier Layered Shikoro + Fierce Demon Oni Menpo + Swept Hammered-Gold Kuwa-gata Crescent Horns + Blazing Oni Eyes!
        /// Ported directly from Swift `DuelShogunCompanionNode.buildSamuraiKabutoAndOniMask`.
        /// </summary>
        private GameObject BuildSamuraiKabutoAndOniMask()
        {
            var headRoot = new GameObject("SF4_RetainerKabutoRoot");
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");

            Material domeLacquerMat = MakeKabutoMat(pbr, "KabutoDomeLacquer", new Color(0.055f, 0.072f, 0.110f, 1f), 0.72f, 0.25f, Color.black, 1.45f, false, addToRimList: true);
            Material lacquerMat = MakeKabutoMat(pbr, "KabutoLacquer", new Color(0.055f, 0.072f, 0.110f, 1f), 0.72f, 0.25f, Color.black, 1.45f, true, addToRimList: true);
            Material menpoMat = MakeKabutoMat(pbr, "KabutoMenpo", new Color(0.088f, 0.100f, 0.135f, 1f), 0.80f, 0.24f, Color.black, 1.55f, true, addToRimList: true);
            Material goldMat = MakeKabutoMat(pbr, "KabutoGold", new Color(0.84f, 0.66f, 0.30f, 1f), 0.94f, 0.20f, Color.black, 0.65f, true, addToRimList: true);
            Material voidMat = MakeKabutoMat(pbr, "KabutoVoid", new Color(0.015f, 0.018f, 0.032f, 1f), 0.05f, 0.90f, Color.black, 0f, false, addToRimList: false);
            Material eyeMat = MakeKabutoMat(pbr, "KabutoOniEye", new Color(0.45f, 0.98f, 1.0f, 1f), 0f, 0.2f, new Color(0.55f, 2.35f, 2.85f, 1f), 0.5f, false, addToRimList: false);
            eyeMaterials.Add(eyeMat);

            // Inner dark skull shell sealing eye cavity cleanly
            AddHeadPart(PrimitiveType.Sphere, "SkullLiner", headRoot.transform, new Vector3(0f, 0.048f, 0.006f), new Vector3(0.176f, 0.202f, 0.198f), Quaternion.identity, voidMat, addToRimList: false);

            // 1. Suji-bachi Kabuto Dome (closed 360° lathe surface with outward CW winding + CullMode.Back!)
            Mesh dome = TrackMesh(BuildLatheMesh(new[]
            {
                new Vector3(0.114f, 0.058f, 0.004f),
                new Vector3(0.118f, 0.078f, 0.004f),
                new Vector3(0.114f, 0.106f, 0.002f),
                new Vector3(0.100f, 0.138f, 0.000f),
                new Vector3(0.074f, 0.168f, -0.002f),
                new Vector3(0.042f, 0.186f, -0.004f),
                new Vector3(0.014f, 0.194f, -0.005f)
            }, 22, -Mathf.PI, Mathf.PI, 1.14f));
            AddHeadMesh(dome, "KabutoDome", headRoot.transform, Vector3.zero, Quaternion.identity, domeLacquerMat);

            // Crown Tehen-kanamono gold finial
            Mesh finial = TrackMesh(SF4LegionWarhorse.BuildTorusMesh(0.022f, 0.0065f, 16, 8));
            AddHeadMesh(finial, "KabutoFinial", headRoot.transform, new Vector3(0f, 0.192f, -0.004f), Quaternion.identity, goldMat);

            // Forward Mabizashi brow visor + gold brow trim
            Mesh visor = TrackMesh(BuildLatheMesh(new[]
            {
                new Vector3(0.146f, 0.056f, 0.018f),
                new Vector3(0.130f, 0.074f, 0.010f),
                new Vector3(0.114f, 0.088f, 0.004f)
            }, 14, -0.44f * Mathf.PI, 0.44f * Mathf.PI, 1.15f));
            AddHeadMesh(visor, "MabizashiVisor", headRoot.transform, Vector3.zero, Quaternion.identity, lacquerMat);

            Mesh browTrim = TrackMesh(BuildLatheMesh(new[]
            {
                new Vector3(0.148f, 0.055f, 0.019f),
                new Vector3(0.143f, 0.063f, 0.016f)
            }, 14, -0.42f * Mathf.PI, 0.42f * Mathf.PI, 1.15f));
            AddHeadMesh(browTrim, "VisorGoldTrim", headRoot.transform, Vector3.zero, Quaternion.identity, goldMat);

            // 3-tier flaring layered Shikoro neck guard
            Vector4[] tiers =
            {
                new Vector4(0.066f, 0.020f, 0.116f, 0.136f),
                new Vector4(0.024f, -0.026f, 0.132f, 0.156f),
                new Vector4(-0.022f, -0.078f, 0.150f, 0.178f)
            };
            float[] zOffs = { -0.002f, -0.006f, -0.012f };
            for (int t = 0; t < tiers.Length; t++)
            {
                Mesh plate = TrackMesh(BuildLatheMesh(new[]
                {
                    new Vector3(tiers[t].w, tiers[t].y, zOffs[t] - 0.004f),
                    new Vector3(tiers[t].z, tiers[t].x, zOffs[t])
                }, 16, 0.34f * Mathf.PI, 1.66f * Mathf.PI, 1.10f));
                AddHeadMesh(plate, $"ShikoroTier_{t}", headRoot.transform, Vector3.zero, Quaternion.identity, lacquerMat);
            }

            // Fierce sculpted Demon Oni Menpo lower-face war mask + gold fang grimace
            Mesh menpo = TrackMesh(BuildLatheMesh(new[]
            {
                new Vector3(0.068f, -0.088f, 0.018f),
                new Vector3(0.094f, -0.054f, 0.024f),
                new Vector3(0.106f, -0.016f, 0.026f),
                new Vector3(0.110f, 0.018f, 0.020f),
                new Vector3(0.102f, 0.036f, 0.012f)
            }, 14, -0.45f * Mathf.PI, 0.45f * Mathf.PI, 1.06f));
            AddHeadMesh(menpo, "OniMenpoMask", headRoot.transform, Vector3.zero, Quaternion.identity, menpoMat);
            AddHeadPart(PrimitiveType.Cube, "OniGoldGrimace", headRoot.transform, new Vector3(0f, -0.030f, 0.130f), new Vector3(0.068f, 0.012f, 0.014f), Quaternion.identity, goldMat, addToRimList: true);

            // Swept Hammered-Gold Kuwa-gata Crescent Horns + Fukigaeshi cheek wings + Blazing Oni slit eyes
            for (int side = -1; side <= 1; side += 2)
            {
                Mesh horn = TrackMesh(BuildSweptCrescentHorn(side));
                AddHeadMesh(horn, $"KuwaGataHorn_{side}", headRoot.transform, Vector3.zero, Quaternion.identity, goldMat);

                AddHeadPart(PrimitiveType.Cube, $"Fukigaeshi_{side}", headRoot.transform,
                    new Vector3(side * 0.120f, 0.052f, 0.036f),
                    new Vector3(0.014f, 0.068f, 0.052f),
                    Quaternion.Euler(5f, side * 24f, -side * 14f), lacquerMat, addToRimList: true);

                AddHeadPart(PrimitiveType.Cube, $"OniEye_{side}", headRoot.transform,
                    new Vector3(side * 0.037f, 0.044f, 0.112f),
                    new Vector3(0.036f, 0.010f, 0.012f),
                    Quaternion.Euler(4f, -side * 15f, side * 12f), eyeMat, addToRimList: false);
            }

            // Forehead Maedate Gold War-Crest Diamond Medallion
            AddHeadPart(PrimitiveType.Cube, "MaedateCrest", headRoot.transform,
                new Vector3(0f, 0.104f, 0.136f), new Vector3(0.038f, 0.046f, 0.016f),
                Quaternion.Euler(-13f, 0f, 45f), goldMat, addToRimList: true);

            return headRoot;
        }

        private static Mesh BuildLatheMesh(Vector3[] profile, int segments, float arcStart, float arcEnd, float squashZ)
        {
            int rows = profile.Length;
            int cols = segments + 1;
            var verts = new Vector3[rows * cols];
            var uvs = new Vector2[rows * cols];
            var tris = new List<int>((rows - 1) * segments * 6);

            for (int r = 0; r < rows; r++)
            {
                float rad = profile[r].x;
                float y = profile[r].y;
                float zOff = profile[r].z;
                for (int c = 0; c < cols; c++)
                {
                    float u = (float)c / segments;
                    float ang = Mathf.Lerp(arcStart, arcEnd, u);
                    float x = Mathf.Sin(ang) * rad;
                    float z = Mathf.Cos(ang) * rad * squashZ + zOff;
                    verts[r * cols + c] = new Vector3(x, y, z);
                    uvs[r * cols + c] = new Vector2(u, (float)r / Mathf.Max(1, rows - 1));
                }
            }
            for (int r = 0; r < rows - 1; r++)
            {
                for (int c = 0; c < segments; c++)
                {
                    int i0 = r * cols + c;
                    int i1 = i0 + 1;
                    int i2 = (r + 1) * cols + c;
                    int i3 = i2 + 1;
                    // Outward CW winding in Unity LH space: Cross(i1 - i0 [+X], i2 - i0 [+Y]) = +Z (outward!)
                    tris.Add(i0); tris.Add(i1); tris.Add(i2);
                    tris.Add(i1); tris.Add(i3); tris.Add(i2);
                }
            }
            var m = new Mesh { name = "SF4_KabutoLathe" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildSweptCrescentHorn(float side)
        {
            const int steps = 12;
            var centers = new Vector3[steps + 1];
            for (int i = 0; i <= steps; i++)
            {
                float u = i / (float)steps;
                // Dramatic upward-and-outward Samurai commander Kuwa-gata crescent sweep from Maedate crest!
                float x = side * (0.018f + Mathf.Sin(u * Mathf.PI * 0.72f) * 0.215f);
                float y = 0.102f + Mathf.Pow(u, 1.15f) * 0.305f;
                float z = 0.138f + Mathf.Sin(u * Mathf.PI * 0.5f) * 0.032f - u * u * 0.048f;
                centers[i] = new Vector3(x, y, z);
            }

            var verts = new List<Vector3>((steps + 1) * 4);
            var uvs = new List<Vector2>((steps + 1) * 4);
            var tris = new List<int>(steps * 24);
            for (int i = 0; i <= steps; i++)
            {
                float u = i / (float)steps;
                Vector3 c = centers[i];
                Vector3 tan = (i == 0 ? (centers[1] - centers[0]) : (i == steps ? (centers[steps] - centers[steps - 1]) : (centers[i + 1] - centers[i - 1]))).normalized;
                // Tangent-aligned diamond cross-section prevents pinching/twisting along the crescent arc!
                Vector3 normal = Vector3.Cross(tan, Vector3.forward);
                if (normal.sqrMagnitude < 1e-5f) normal = Vector3.right;
                normal.Normalize();
                Vector3 binormal = Vector3.Cross(normal, tan).normalized;

                float halfW = Mathf.Lerp(0.025f, 0.003f, u);
                float halfT = Mathf.Lerp(0.011f, 0.002f, u);
                verts.Add(c + normal * halfW);
                verts.Add(c + binormal * halfT);
                verts.Add(c - normal * halfW);
                verts.Add(c - binormal * halfT);
                uvs.Add(new Vector2(0.00f, u));
                uvs.Add(new Vector2(0.25f, u));
                uvs.Add(new Vector2(0.50f, u));
                uvs.Add(new Vector2(0.75f, u));
            }

            // Consistent outward CW winding on both left and right horns
            for (int i = 0; i < steps; i++)
            {
                int a = i * 4;
                int b = (i + 1) * 4;
                for (int f = 0; f < 4; f++)
                {
                    int fn = (f + 1) % 4;
                    tris.Add(a + f); tris.Add(b + f); tris.Add(b + fn);
                    tris.Add(a + f); tris.Add(b + fn); tris.Add(a + fn);
                }
            }
            var m = new Mesh { name = "SF4_KuwaGataHorn" };
            m.vertices = verts.ToArray();
            m.uv = uvs.ToArray();
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private Material MakeKabutoMat(Shader sh, string name, Color col, float met, float rgh, Color em, float rim, bool doubleSided, bool addToRimList)
        {
            var m = new Material(sh) { name = name };
            if (m.HasProperty("_BaseColor")) m.SetColor("_BaseColor", col);
            if (m.HasProperty("_Metallic")) m.SetFloat("_Metallic", met);
            if (m.HasProperty("_Roughness")) m.SetFloat("_Roughness", rgh);
            if (m.HasProperty("_EmissionColor")) m.SetVector("_EmissionColor", new Vector4(em.r, em.g, em.b, em.a));
            if (m.HasProperty("_RimPower")) m.SetFloat("_RimPower", 2.35f);
            if (m.HasProperty("_RimIntensity")) m.SetFloat("_RimIntensity", rim);
            if (m.HasProperty("_Cull")) m.SetFloat("_Cull", (float)(doubleSided ? CullMode.Off : CullMode.Back));
            ownedMaterials.Add(m);
            if (addToRimList) armorMaterials.Add(m);
            return m;
        }

        private Mesh TrackMesh(Mesh m) { ownedMeshes.Add(m); return m; }

        private void AddHeadMesh(Mesh mesh, string name, Transform parent, Vector3 pos, Quaternion rot, Material mat)
        {
            var go = new GameObject(name);
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localRotation = rot;
            go.AddComponent<MeshFilter>().sharedMesh = mesh;
            var mr = go.AddComponent<MeshRenderer>();
            mr.sharedMaterial = mat;
            mr.shadowCastingMode = ShadowCastingMode.Off;
            armorRenderers.Add(mr);
        }

        private void AddHeadPart(PrimitiveType type, string name, Transform parent, Vector3 pos, Vector3 scale, Quaternion rot, Material mat, bool addToRimList)
        {
            var go = GameObject.CreatePrimitive(type);
            go.name = name;
            go.transform.SetParent(parent, false);
            go.transform.localPosition = pos;
            go.transform.localRotation = rot;
            go.transform.localScale = scale;
            DestroySafe(go.GetComponent<Collider>());
            var mr = go.GetComponent<MeshRenderer>();
            if (mr != null)
            {
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                if (addToRimList) armorRenderers.Add(mr);
            }
        }

        private static ParticleSystem BuildInkSmoke(Transform parent)
        {
            var go = new GameObject("SF4_RetainerInkSmoke");
            go.transform.SetParent(parent, false);
            go.transform.localPosition = new Vector3(0f, 0.96f, 0f);
            var ps = go.AddComponent<ParticleSystem>();
            var main = ps.main;
            main.loop = true;
            main.useUnscaledTime = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.40f, 0.72f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(0.22f, 0.58f);
            main.startSize = new ParticleSystem.MinMaxCurve(0.28f, 0.52f);
            main.startColor = new Color(0.06f, 0.09f, 0.14f, 0.48f);
            main.maxParticles = 24;
            var em = ps.emission;
            em.rateOverTime = 4f;
            var psr = go.GetComponent<ParticleSystemRenderer>();
            Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX")
                ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Unlit");
            var mat = new Material(sh) { name = "SF4_RetainerInkSmokeMat" };
            mat.renderQueue = 3005;
            Texture2D wispy = Resources.Load<Texture2D>("VFX/Textures/T_VFX_WispySmoke");
            if (wispy != null && mat.HasProperty("_MainTex")) mat.SetTexture("_MainTex", wispy);
            if (mat.HasProperty("_Grid")) mat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            if (mat.HasProperty("_Tint")) mat.SetVector("_Tint", new Vector4(0.14f, 0.24f, 0.34f, 0.62f));
            if (mat.HasProperty("_SrcBlend")) mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (mat.HasProperty("_DstBlend")) mat.SetFloat("_DstBlend", (float)BlendMode.OneMinusSrcAlpha);
            psr.sharedMaterial = mat;
            psr.shadowCastingMode = ShadowCastingMode.Off;
            psr.receiveShadows = false;
            return ps;
        }

        private static void DestroySafe(UnityEngine.Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) UnityEngine.Object.Destroy(obj);
            else UnityEngine.Object.DestroyImmediate(obj);
        }
    }
}
