using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Mobile-60fps, Zero-GC URP 14 VFX pool engineered to strictly surpass the pre-Unity native Metal engine:
    /// - True dual-mode sumi-e ink + pure-additive HDR 3D crescent/horizontal slashes (`SF4_BladeSlash3D`) facing forward!
    /// - High-res bundled organic VFX sprites (`vfx_hit_flare`, `vfx_slash_blade`, `vfx_shockwave_ring`, `vfx_spark_streak`,
    ///   `vfx_shadow_smoke`, `vfx_dust_puff`, `T_VFX_GroundCrater`) — ZERO soap-bubble rings or muddy black dust!
    /// - 4-layer visceral hit impacts: asymmetric starburst flare + razor directional slash-gash + true-color directional sparks
    ///   + fractured air-pressure wave + 3D tumbling stone debris + persistent 5.5s radial crater scars!
    /// - High-resolution razor-tapered 34-segment fractal lightning (NO thick 23cm zigzag neon sticks!).
    /// - Dedicated sunlit sandstone dust & negative-gravity rising spirit motes (Sun Deng gold / Liu emerald lifesteal).
    /// - Hit-stop bloom-then-freeze synchronizer (2-tick bloom -> lock at peak silhouette -> explode outward with knockback!).
    /// </summary>
    [DefaultExecutionOrder(200)] // Draw steel after the fighters' LateUpdate.
    public sealed class SF4VFXPool : MonoBehaviour
    {
        private sealed class ActiveInstance
        {
            public GameObject go;
            public MeshFilter filter;
            public MeshRenderer renderer;
            public MaterialPropertyBlock mpb;
            public float age;
            public float duration;
            public float startScale;
            public float endScale;
            public Vector3 nonUniformScale = Vector3.one;
            public bool useNonUniformScale;
            public bool faceCamera;
            public bool active;
            public bool fadeAlpha;
            public bool isLightning;
            public bool freezeDuringHitStop;
            public bool slowDuringUltFreeze;
            public int lightningFrame;
            public float rollDeg;
            public Color baseTint;
            public Vector3 velocity;
        }

        private sealed class DebrisChip
        {
            public GameObject go;
            public Vector3 vel;
            public Vector3 angVel;
            public float age;
            public float duration;
            public float baseScale;
            public bool active;
        }

        private Mesh crescentMesh;
        private Mesh wideArcMesh;
        private Mesh shockwaveRingMesh;
        private Mesh fissureMesh;
        private Mesh skyBeamMesh;
        private Mesh quadMesh;
        private Mesh clawArcMesh;
        private Mesh debrisRockMesh;
        private Mesh shieldShardMesh;
        private Mesh[] lightningBoltMeshes;

        private Material slashMat;
        private Material slashGashMat;
        private Material shockRingMat;
        private Material flashCoreMat;
        private Material ringMat;
        private Material inkFlipbookMat;
        private Material lightningBoltMat;
        private Material cloudFlipbookMat;
        private Material beamMat;
        private Material fissureMat;
        private Material groundCraterMat;
        private Material debrisRockMat;
        private Material shieldShardMat;
        private Material inkCleaveMat;

        private ParticleSystem gpuSparkSystem;
        private ParticleSystem gpuShadowSmokeSystem;
        private ParticleSystem gpuShadowEmberSystem;
        private ParticleSystem gpuDustSystem;
        private ParticleSystem gpuRisingMotesSystem;
        private Material gpuSparkMat;
        private Material gpuWispMat;
        private Material gpuSmokeMat;
        private Material gpuDustMat;
        private Material gpuMotesMat;
        private Texture2D sparkStreakTex;
        private Texture2D wispySmokeTex;
        private Texture2D dustPuffTex;
        private Texture2D hitFlareTex;
        private Texture2D slashBladeTex;
        private Texture2D shockwaveRingTex;
        private Texture2D groundCraterTex;
        private Texture2D lightningCoreTex;
        private Texture2D inkCleaveTex;

        private readonly List<ActiveInstance> slashPool = new();
        private readonly List<ActiveInstance> slashGashPool = new();
        private readonly List<ActiveInstance> shockRingPool = new();
        private readonly List<ActiveInstance> flashCorePool = new();
        private readonly List<ActiveInstance> ringPool = new();
        private readonly List<ActiveInstance> inkPool = new();
        private readonly List<ActiveInstance> inkCleavePool = new();
        private readonly List<ActiveInstance> lightningPool = new();
        private readonly List<ActiveInstance> cloudPool = new();
        private readonly List<ActiveInstance> beamPool = new();
        private readonly List<ActiveInstance> fissurePool = new();
        private readonly List<ActiveInstance> groundDecalPool = new();
        private readonly List<DebrisChip> debrisPool = new();
        private readonly List<DebrisChip> shieldShardPool = new();
        private readonly List<GameObject> prewarmDummies = new();
        private readonly List<UnityEngine.Object> ownedProceduralFallbacks = new();

        private int lightningSeedCycle;
        private int rollCycle;
        private float hitStopBloomTimer;
        private bool sparksPausedForHitStop;

        private sealed class AfterimageSlot
        {
            public GameObject go;
            public MeshFilter filter;
            public MeshRenderer renderer;
            public Mesh mesh;
            public Material mat;
            public bool active;
            public float age;
            public float duration;
        }

        private readonly List<AfterimageSlot> afterimagePool = new();
        private Material afterimagePrewarmMat;
        public int ActiveAfterimageCount { get; private set; }
        public int ActiveShieldShardCount { get; private set; }

        private static readonly int ProgressProp = Shader.PropertyToID("_Progress");
        private static readonly int CoreColorProp = Shader.PropertyToID("_CoreColor");
        private static readonly int EdgeColorProp = Shader.PropertyToID("_EdgeColor");
        private static readonly int TintProp = Shader.PropertyToID("_Tint");
        private static readonly int DissolveProp = Shader.PropertyToID("_Dissolve");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");
        private static readonly int BaseColorProp = Shader.PropertyToID("_BaseColor");
        private static readonly int RingTintProp = Shader.PropertyToID("_RingTint");

        private SF4CourtSparks courtSparks;
        private bool courtPaused, courtPending, courtStop;
        private float courtDelta;
        private Camera courtCamera;

        private void LateUpdate()
        {
            if (!courtPending) return;
            courtPending = false;
            if (!courtPaused) courtSparks?.Step(courtDelta, courtCamera, courtStop);
        }

        // Host input can begin or end a stop after StepCombatVFX has advanced
        // the general particles. Resolve steel only once both poses are final.
        internal void SetCourtStop(bool frozen) => courtStop = frozen;
        internal void FinishCourtPose()
        {
            if (!Application.isPlaying) LateUpdate();
        }

        internal void SpawnCourtContact(CourtTouch kind, Vector3 point, SF4FighterController source,
            bool heavy = false, bool armored = true, SF4FighterController incoming = null,
            SF4Collision.Capsule cutZone = default, CourtCrossing crossing = CourtCrossing.Even,
            MoveId reply = MoveId.None, CourtFlash flash = default)
        {
            source.SampleCrossing(out var a, out var b);
            courtSparks?.Emit(kind, point, source, b-a, heavy, armored, incoming, cutZone, crossing, reply, flash);
        }

#if UNITY_EDITOR
        public void CompareCutForTest(Camera cam,int mode) => courtSparks.CompareCut(cam,mode);
        public MoveId CourtReplyMoveForTest => courtSparks.LastReply;
        public float CourtSweepForTest => courtSparks.LastSweep;
        public bool CourtSteelCutForTest => courtSparks.LastSteelCut;
        public int CourtContactCountForTest => courtSparks?.Serial ?? 0;
        public string CourtCrossingForTest => courtSparks.LastCrossing.ToString();
        public string CourtContactForTest => CourtContactCountForTest == 0 ? "" : courtSparks.LastKind.ToString();
        public Vector3 CourtPointForTest => courtSparks?.LastPoint ?? Vector3.zero;
        public int CourtVerticesForTest => courtSparks?.VertexCount ?? 0;
        public SF4Collision.Capsule CourtZoneForTest => courtSparks?.LastZone ?? default;
        public float CourtAgeForTest => courtSparks?.LastAge ?? 0f;
#endif

        public Texture2D SharedWispySmokeTexture => wispySmokeTex;

        private T TrackFallback<T>(T obj) where T : UnityEngine.Object
        {
            if (obj != null) ownedProceduralFallbacks.Add(obj);
            return obj;
        }

        private float NextPseudoRandom01()
        {
            rollCycle = (rollCycle * 1103515245 + 12345) & 0x7fffffff;
            return (rollCycle % 10000) / 10000f;
        }

        public void Initialize()
        {
            quadMesh = BuildFallbackQuad();
            clawArcMesh = BuildCurvedClawArcMesh();
            debrisRockMesh = BuildRockChipMesh();
            shieldShardMesh = BuildShieldShardMesh();
            crescentMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_CrescentSlash3D") ?? quadMesh;
            wideArcMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_WideHorizontalArc3D") ?? crescentMesh;
            shockwaveRingMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_ShockwaveDome3D") ?? quadMesh;
            fissureMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_GroundFissure3D") ?? quadMesh;
            skyBeamMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_SkyBeamColumn3D") ?? quadMesh;
            lightningBoltMeshes = new[]
            {
                BuildFractalLightningMesh(17),
                BuildFractalLightningMesh(43),
                BuildFractalLightningMesh(89),
                BuildFractalLightningMesh(131)
            };

            var slashNoise = Resources.Load<Texture2D>("VFX/Textures/T_VFX_SlashNoiseFlow");
            var inkAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_InkShadow_8x8");
            var cloudAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_GoldenCloud_8x8");
            wispySmokeTex = Resources.Load<Texture2D>("VFX/Textures/vfx_shadow_smoke")
                ?? Resources.Load<Texture2D>("VFX/Textures/T_VFX_WispySmoke")
                ?? TrackFallback(BuildFallbackSmokeTexture(64));
            dustPuffTex = Resources.Load<Texture2D>("VFX/Textures/vfx_dust_puff")
                ?? wispySmokeTex;
            sparkStreakTex = Resources.Load<Texture2D>("VFX/Textures/vfx_spark_streak")
                ?? TrackFallback(BuildSparkStreakTexture(64));
            hitFlareTex = Resources.Load<Texture2D>("VFX/Textures/vfx_hit_flare")
                ?? TrackFallback(BuildSteelClashGlintTexture(64));
            slashBladeTex = Resources.Load<Texture2D>("VFX/Textures/vfx_slash_blade")
                ?? sparkStreakTex;
            shockwaveRingTex = Resources.Load<Texture2D>("VFX/Textures/vfx_shockwave_ring")
                ?? TrackFallback(BuildOrganicShockRingTexture(128));
            groundCraterTex = Resources.Load<Texture2D>("VFX/Textures/T_VFX_GroundCrater")
                ?? dustPuffTex;
            inkCleaveTex = Resources.Load<Texture2D>("VFX/Textures/T_VFX_InkCleave")
                ?? slashBladeTex;
            lightningCoreTex = TrackFallback(BuildLightningCoreTexture(64));

            slashMat = MakeMaterial("BladeRift/URP/SF4_BladeSlash3D", "_NoiseTex", slashNoise);
            slashMat.renderQueue = 3014;
            if (slashMat.HasProperty("_IsRibbonTrail")) slashMat.SetFloat("_IsRibbonTrail", 0f);

            // Use razor-tapered double-pointed `vfx_spark_streak` so slash gashes & curved claw arcs taper cleanly to 0px needle points (ZERO blunt rectangular bars!)
            slashGashMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            slashGashMat.renderQueue = 3026;

            // Kurosawa sumi-e dry-brush ink cleave material (alpha-blended deep ink silhouette behind razor steel sparks!)
            inkCleaveMat = MakeSingleFrameParticleMat(inkCleaveTex, additive: false);
            inkCleaveMat.renderQueue = 3023;

            shockRingMat = MakeMaterial("BladeRift/URP/SF4_ShockwaveDistortion", "_NoiseTex", slashNoise);
            shockRingMat.renderQueue = 3030;

            flashCoreMat = MakeSingleFrameParticleMat(hitFlareTex, additive: true);
            flashCoreMat.renderQueue = 3028;
            var courtMat = MakeSingleFrameParticleMat(Texture2D.whiteTexture, additive: true);
            courtMat.renderQueue = 3027;
            courtSparks = new SF4CourtSparks(transform, courtMat);

            ringMat = MakeSingleFrameParticleMat(shockwaveRingTex, additive: true);
            ringMat.renderQueue = 3024;

            inkFlipbookMat = MakeFlipbookMaterial(inkAtlas, additive: false);
            inkFlipbookMat.renderQueue = 3005;

            lightningBoltMat = MakeSingleFrameParticleMat(lightningCoreTex, additive: true);
            lightningBoltMat.renderQueue = 3027;

            cloudFlipbookMat = MakeFlipbookMaterial(cloudAtlas, additive: false);
            cloudFlipbookMat.renderQueue = 3006;

            beamMat = MakeMaterial("BladeRift/URP/SF4_SkyBeam", "_NoiseTex", slashNoise);
            beamMat.renderQueue = 3015;

            fissureMat = MakeMaterial("BladeRift/URP/SF4_GroundFissure", "_NoiseTex", slashNoise);
            fissureMat.renderQueue = 3008;

            groundCraterMat = MakeSingleFrameParticleMat(groundCraterTex, additive: false);
            groundCraterMat.renderQueue = 3003;

            Shader rockSh = FindShaderSafe("BladeRift/URP/SF4_HeroPBR", preferLit: true);
            debrisRockMat = new Material(rockSh) { name = "SF4_StoneDebrisMat" };
            debrisRockMat.enableInstancing = true;
            if (debrisRockMat.HasProperty("_BaseColor")) debrisRockMat.SetColor("_BaseColor", new Color(0.36f, 0.33f, 0.29f, 1f));
            if (debrisRockMat.HasProperty("_Metallic")) debrisRockMat.SetFloat("_Metallic", 0.04f);
            if (debrisRockMat.HasProperty("_Roughness")) debrisRockMat.SetFloat("_Roughness", 0.86f);

            Shader shardSh = FindShaderSafe("BladeRift/URP/SF4_ShadowMistDissolve");
            shieldShardMat = new Material(shardSh) { name = "SF4_ShieldShardMat" };
            shieldShardMat.renderQueue = 3022;
            if (shieldShardMat.HasProperty("_NoiseTex") && slashNoise != null) shieldShardMat.SetTexture("_NoiseTex", slashNoise);
            if (shieldShardMat.HasProperty("_BaseColor")) shieldShardMat.SetColor(BaseColorProp, new Color(0.42f, 0.08f, 0.04f, 1f));
            if (shieldShardMat.HasProperty("_RimColor")) shieldShardMat.SetVector(RimColorProp, new Vector4(3.2f, 0.96f, 0.28f, 1f));
            if (shieldShardMat.HasProperty("_Dissolve")) shieldShardMat.SetFloat(DissolveProp, 0.05f);
            if (shieldShardMat.HasProperty("_EdgeWidth")) shieldShardMat.SetFloat("_EdgeWidth", 0.16f);
            if (shieldShardMat.HasProperty("_RimPower")) shieldShardMat.SetFloat("_RimPower", 1.55f);

            AllocatePool(slashPool, "Slash3D", crescentMesh, slashMat, 12, freezeOnHitStop: true, slowOnUltFreeze: true);
            AllocatePool(slashGashPool, "SlashGash", quadMesh, slashGashMat, 14, freezeOnHitStop: true, slowOnUltFreeze: false);
            AllocatePool(inkCleavePool, "InkCleaveBrush", quadMesh, inkCleaveMat, 10, freezeOnHitStop: true, slowOnUltFreeze: false);
            AllocatePool(shockRingPool, "ShockwaveRing3D", shockwaveRingMesh, shockRingMat, 10, freezeOnHitStop: true, slowOnUltFreeze: true);
            AllocatePool(flashCorePool, "ImpactFlashCore", quadMesh, flashCoreMat, 14, freezeOnHitStop: true, slowOnUltFreeze: false);
            AllocatePool(ringPool, "OrganicBlastRing", quadMesh, ringMat, 10, freezeOnHitStop: true, slowOnUltFreeze: true);
            AllocatePool(inkPool, "InkFlipbook", quadMesh, inkFlipbookMat, 10, freezeOnHitStop: false, slowOnUltFreeze: true);
            AllocatePool(lightningPool, "LightningBolt3D", lightningBoltMeshes[0], lightningBoltMat, 10, isLightning: true, freezeOnHitStop: false, slowOnUltFreeze: true);
            AllocatePool(cloudPool, "CloudFlipbook", quadMesh, cloudFlipbookMat, 12, freezeOnHitStop: false, slowOnUltFreeze: true);
            AllocatePool(beamPool, "SkyBeam3D", skyBeamMesh, beamMat, 4, freezeOnHitStop: false, slowOnUltFreeze: true);
            AllocatePool(fissurePool, "GroundFissure3D", fissureMesh, fissureMat, 12, freezeOnHitStop: false, slowOnUltFreeze: false);
            AllocatePool(groundDecalPool, "GroundCraterDecal", quadMesh, groundCraterMat, 12, freezeOnHitStop: false, slowOnUltFreeze: false);
            AllocateDebrisPool(24);
            AllocateShieldShardPool(12);
            AllocateAfterimagePool(6, slashNoise);

            BuildGpuSparkShowerSystem();
            BuildGpuShadowAuraSystems();
            BuildGpuDustAndMotesSystems();
            BuildPsoPrewarmDummies();
        }

        /// <summary>
        /// Places small non-culled quads & 1 particle per ParticleSystem directly in front of the active camera
        /// during the prewarm gate so Apple Metal compiles EVERY VFX PSO before Round-1 Frame 0!
        /// </summary>
        public void SetPrewarmVfxVisible(bool active, Camera cam)
        {
            Vector3 anchor = cam != null
                ? cam.transform.position + cam.transform.forward * 3.6f
                : new Vector3(0f, 1.15f, -1.5f);
            for (int i = 0; i < prewarmDummies.Count; i++)
            {
                var g = prewarmDummies[i];
                if (g == null) continue;
                g.SetActive(active);
                if (active)
                {
                    g.transform.position = anchor + new Vector3((i - 5) * 0.036f, -0.05f, 0f);
                    g.transform.localScale = Vector3.one * 0.018f;
                }
            }
            if (active)
            {
                PrewarmParticleSystem(gpuSparkSystem, anchor);
                PrewarmParticleSystem(gpuShadowSmokeSystem, anchor);
                PrewarmParticleSystem(gpuShadowEmberSystem, anchor);
                PrewarmParticleSystem(gpuDustSystem, anchor);
                PrewarmParticleSystem(gpuRisingMotesSystem, anchor);
            }
            else
            {
                if (gpuSparkSystem != null) gpuSparkSystem.Clear(true);
                if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Clear(true);
                if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Clear(true);
                if (gpuDustSystem != null) gpuDustSystem.Clear(true);
                if (gpuRisingMotesSystem != null) gpuRisingMotesSystem.Clear(true);
            }
        }

        private static void PrewarmParticleSystem(ParticleSystem ps, Vector3 anchor)
        {
            if (ps == null) return;
            var ep = new ParticleSystem.EmitParams
            {
                position = anchor,
                velocity = Vector3.zero,
                startSize = 0.025f,
                startLifetime = 0.08f,
                startColor = new Color(1f, 1f, 1f, 0.01f)
            };
            ps.Emit(ep, 1);
        }

        private void BuildPsoPrewarmDummies()
        {
            // Pair each material with the REAL mesh it is drawn with in combat (Metal PSOs bake the vertex descriptor),
            // plus the lightning / cloud materials that were previously missing from the prewarm set.
            var pairs = new List<(Material mat, Mesh mesh)>
            {
                (slashMat, crescentMesh), (slashMat, wideArcMesh), (slashGashMat, quadMesh), (slashGashMat, clawArcMesh),
                (inkCleaveMat, quadMesh), (shockRingMat, shockwaveRingMesh), (flashCoreMat, quadMesh), (ringMat, quadMesh),
                (inkFlipbookMat, quadMesh), (beamMat, skyBeamMesh), (fissureMat, fissureMesh), (groundCraterMat, quadMesh),
                (debrisRockMat, debrisRockMesh), (shieldShardMat, shieldShardMesh), (afterimagePrewarmMat, quadMesh),
                (gpuSparkMat, quadMesh), (gpuSmokeMat, quadMesh), (gpuDustMat, quadMesh), (gpuMotesMat, quadMesh),
                (cloudFlipbookMat, quadMesh)
            };
            if (lightningBoltMeshes != null && lightningBoltMeshes.Length > 0 && lightningBoltMeshes[0] != null)
            {
                pairs.Add((lightningBoltMat, lightningBoltMeshes[0]));
            }
            for (int i = 0; i < pairs.Count; i++)
            {
                Material mat = pairs[i].mat;
                Mesh mesh = pairs[i].mesh;
                if (mat == null) continue;
                var go = new GameObject($"SF4_VFX_Prewarm_{i}");
                go.transform.SetParent(transform, false);
                go.AddComponent<MeshFilter>().sharedMesh = mesh != null ? mesh : quadMesh;
                var mr = go.AddComponent<MeshRenderer>();
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
                go.SetActive(false);
                prewarmDummies.Add(go);
            }
        }

        private void AllocateDebrisPool(int count)
        {
            for (int i = 0; i < count; i++)
            {
                var go = new GameObject($"StoneDebris_{i}");
                go.transform.SetParent(transform, false);
                go.AddComponent<MeshFilter>().sharedMesh = debrisRockMesh;
                var mr = go.AddComponent<MeshRenderer>();
                mr.sharedMaterial = debrisRockMat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = true;
                go.SetActive(false);
                debrisPool.Add(new DebrisChip { go = go });
            }
        }

        private void AllocateShieldShardPool(int count)
        {
            for (int i = 0; i < count; i++)
            {
                var go = new GameObject($"GuardBreakShard_{i}");
                go.transform.SetParent(transform, false);
                go.AddComponent<MeshFilter>().sharedMesh = shieldShardMesh;
                var mr = go.AddComponent<MeshRenderer>();
                mr.sharedMaterial = shieldShardMat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
                go.SetActive(false);
                shieldShardPool.Add(new DebrisChip { go = go });
            }
        }

        private void AllocateAfterimagePool(int count, Texture2D noiseTex)
        {
            Shader sh = FindShaderSafe("BladeRift/URP/SF4_ShadowMistDissolve");
            afterimagePrewarmMat = new Material(sh) { name = "SF4_AfterimagePrewarm" };
            if (afterimagePrewarmMat.HasProperty("_NoiseTex") && noiseTex != null) afterimagePrewarmMat.SetTexture("_NoiseTex", noiseTex);
            if (afterimagePrewarmMat.HasProperty("_BaseColor")) afterimagePrewarmMat.SetColor(BaseColorProp, new Color(0.06f, 0.08f, 0.14f, 1f));
            if (afterimagePrewarmMat.HasProperty("_RimColor")) afterimagePrewarmMat.SetVector(RimColorProp, new Vector4(0.45f, 1.95f, 2.85f, 1f));
            if (afterimagePrewarmMat.HasProperty("_Dissolve")) afterimagePrewarmMat.SetFloat(DissolveProp, 0.35f);
            if (afterimagePrewarmMat.HasProperty("_EdgeWidth")) afterimagePrewarmMat.SetFloat("_EdgeWidth", 0.14f);
            if (afterimagePrewarmMat.HasProperty("_RimPower")) afterimagePrewarmMat.SetFloat("_RimPower", 2.1f);

            for (int i = 0; i < count; i++)
            {
                var go = new GameObject($"SF4_Afterimage_{i}");
                go.transform.SetParent(transform, false);
                var mesh = new Mesh { name = $"SF4_AfterimageMesh_{i}" };
                mesh.MarkDynamic();
                var mf = go.AddComponent<MeshFilter>();
                mf.sharedMesh = mesh;
                var mr = go.AddComponent<MeshRenderer>();
                var mat = new Material(afterimagePrewarmMat) { name = $"SF4_AfterimageMat_{i}" };
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
                go.SetActive(false);
                afterimagePool.Add(new AfterimageSlot
                {
                    go = go, filter = mf, renderer = mr, mesh = mesh, mat = mat,
                    active = false, age = 0f, duration = 0.24f
                });
            }
        }

        private int lastAfterimageBakeFrame = -1;

        /// <summary>
        /// Prewarm: bakes each fighter's skinned mesh into every afterimage slot (allocates vertex/index buffers once)
        /// and shows one tiny slot in front of the camera so Metal builds the baked-layout PSO before Round-1 Frame 0.
        /// </summary>
        public void SetPrewarmAfterimages(bool active, SkinnedMeshRenderer a, SkinnedMeshRenderer b, Camera cam)
        {
            if (afterimagePool.Count == 0) return;
            if (active)
            {
                Vector3 anchor = cam != null
                    ? cam.transform.position + cam.transform.forward * 3.6f
                    : new Vector3(0f, 1.15f, -1.5f);
                for (int i = 0; i < afterimagePool.Count; i++)
                {
                    var slot = afterimagePool[i];
                    if (slot.active) continue;
                    SkinnedMeshRenderer src = i % 2 == 0 ? a : b;
                    if (src == null) src = a != null ? a : b;
                    if (src == null) return;
                    src.BakeMesh(slot.mesh, true);
                    slot.mesh.RecalculateBounds();
                    if (i == 0)
                    {
                        slot.go.transform.position = anchor + new Vector3(0f, -0.08f, 0f);
                        slot.go.transform.localScale = Vector3.one * 0.01f;
                        slot.go.SetActive(true);
                    }
                }
            }
            else
            {
                for (int i = 0; i < afterimagePool.Count; i++)
                {
                    var slot = afterimagePool[i];
                    if (!slot.active && slot.go != null) slot.go.SetActive(false);
                }
            }
        }

        /// <summary>
        /// Plan C 0-GC Spectral Afterimage: bakes the fighter's primary SkinnedMeshRenderer into a preallocated Mesh slot
        /// using `SF4_ShadowMistDissolve` (obsidian core + HDR rim burn-away from dissolve 0.18 -> 1.0).
        /// </summary>
        public void SpawnAfterimage(SkinnedMeshRenderer smr, Color rimHdr, float duration = 0.24f)
        {
            if (smr == null || afterimagePool.Count == 0) return;
            // Hitch guard: BakeMesh is synchronous CPU skinning of the full hero mesh — never more than one per frame.
            if (Application.isPlaying && lastAfterimageBakeFrame == Time.frameCount) return;
            AfterimageSlot slot = null;
            for (int i = 0; i < afterimagePool.Count; i++)
            {
                if (!afterimagePool[i].active) { slot = afterimagePool[i]; break; }
                if (slot == null || afterimagePool[i].age > slot.age) slot = afterimagePool[i];
            }
            if (slot == null) return;
            lastAfterimageBakeFrame = Time.frameCount;
            smr.BakeMesh(slot.mesh, true);
            slot.mesh.RecalculateBounds();
            slot.go.transform.position = smr.transform.position;
            slot.go.transform.rotation = smr.transform.rotation;
            slot.go.transform.localScale = Vector3.one;
            if (slot.mat.HasProperty(RimColorProp)) slot.mat.SetVector(RimColorProp, ToLinearHdrVec(rimHdr));
            if (slot.mat.HasProperty(DissolveProp)) slot.mat.SetFloat(DissolveProp, 0.18f);
            slot.age = 0f;
            slot.duration = Mathf.Clamp(duration, 0.08f, 0.65f);
            if (!slot.active) ActiveAfterimageCount++;
            slot.active = true;
            slot.go.SetActive(true);
        }

        private void StepAfterimages(float dt)
        {
            if (dt <= 0f || ActiveAfterimageCount <= 0) return;
            int alive = 0;
            for (int i = 0; i < afterimagePool.Count; i++)
            {
                var slot = afterimagePool[i];
                if (!slot.active) continue;
                slot.age += dt;
                if (slot.age >= slot.duration)
                {
                    slot.active = false;
                    slot.go.SetActive(false);
                    continue;
                }
                alive++;
                float t = Mathf.Clamp01(slot.age / slot.duration);
                float dissolve = Mathf.Lerp(0.18f, 1.02f, t * t);
                if (slot.mat.HasProperty(DissolveProp)) slot.mat.SetFloat(DissolveProp, dissolve);
            }
            ActiveAfterimageCount = alive;
        }

        private void BuildGpuSparkShowerSystem()
        {
            // Sekiro / Ghost of Tsushima molten steel spark cascade with real floor bounce & hot->amber cooling!
            gpuSparkMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            gpuSparkMat.renderQueue = 3026;
            gpuSparkMat.SetVector(TintProp, new Vector4(2.85f, 2.75f, 2.55f, 1f));
            var go = new GameObject("SF4_GPU_SteelSparks");
            go.transform.SetParent(transform, false);
            gpuSparkSystem = go.AddComponent<ParticleSystem>();

            var main = gpuSparkSystem.main;
            main.playOnAwake = false;
            main.loop = true;
            main.useUnscaledTime = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.28f, 0.65f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(5.2f, 13.5f);
            main.startSize = new ParticleSystem.MinMaxCurve(0.036f, 0.082f);
            main.gravityModifier = 2.15f;
            main.maxParticles = 320;

            var emission = gpuSparkSystem.emission;
            emission.enabled = false;

            var shape = gpuSparkSystem.shape;
            shape.enabled = true;
            shape.shapeType = ParticleSystemShapeType.Sphere;
            shape.radius = 0.04f;

            // Physical stone-floor spark bounce!
            var floorPlaneGo = new GameObject("SF4_SparkBouncePlane");
            floorPlaneGo.transform.SetParent(transform, false);
            floorPlaneGo.transform.position = new Vector3(0f, 0.02f, 0f);
            var col = gpuSparkSystem.collision;
            col.enabled = true;
            col.type = ParticleSystemCollisionType.Planes;
            col.SetPlane(0, floorPlaneGo.transform);
            col.bounce = 0.52f;
            col.dampen = 0.22f;
            col.lifetimeLoss = 0.14f;

            // Molten hot-white -> warm ember fade (preserves startColor tint while adding realistic cooling!)
            var colOverLife = gpuSparkSystem.colorOverLifetime;
            colOverLife.enabled = true;
            var grad = new Gradient();
            grad.SetKeys(
                new[]
                {
                    new GradientColorKey(Color.white, 0f),
                    new GradientColorKey(new Color(1.0f, 0.84f, 0.56f), 0.45f),
                    new GradientColorKey(new Color(0.85f, 0.36f, 0.14f), 1f)
                },
                new[]
                {
                    new GradientAlphaKey(1f, 0f),
                    new GradientAlphaKey(0.95f, 0.58f),
                    new GradientAlphaKey(0f, 1f)
                }
            );
            colOverLife.color = new ParticleSystem.MinMaxGradient(grad);

            var psr = go.GetComponent<ParticleSystemRenderer>();
            psr.renderMode = ParticleSystemRenderMode.Stretch;
            psr.lengthScale = 3.2f;
            psr.velocityScale = 0.095f;
            psr.sharedMaterial = gpuSparkMat;
            psr.shadowCastingMode = ShadowCastingMode.Off;
            psr.receiveShadows = false;
            if (Application.isPlaying) gpuSparkSystem.Play(false);
            else gpuSparkSystem.Simulate(0f, true, true, false);
        }

        private void BuildGpuShadowAuraSystems()
        {
            // NEUTRAL _Tint on both smoke & wisp materials so hero colors NEVER turn pitch-black or muddy olive-green!
            gpuSmokeMat = MakeSingleFrameParticleMat(wispySmokeTex, additive: false);
            gpuSmokeMat.renderQueue = 3005;
            gpuSmokeMat.SetVector(TintProp, new Vector4(1.0f, 1.0f, 1.0f, 0.84f));

            gpuWispMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            gpuWispMat.renderQueue = 3024;
            gpuWispMat.SetVector(TintProp, new Vector4(2.15f, 2.15f, 2.15f, 1f));

            var smokeGo = new GameObject("SF4_GPU_ShadowSmoke");
            smokeGo.transform.SetParent(transform, false);
            gpuShadowSmokeSystem = smokeGo.AddComponent<ParticleSystem>();
            var smMain = gpuShadowSmokeSystem.main;
            smMain.playOnAwake = false;
            smMain.loop = true;
            smMain.useUnscaledTime = true;
            smMain.simulationSpace = ParticleSystemSimulationSpace.World;
            smMain.startLifetime = new ParticleSystem.MinMaxCurve(0.55f, 1.05f);
            smMain.startSpeed = new ParticleSystem.MinMaxCurve(0.35f, 0.95f);
            smMain.startSize = new ParticleSystem.MinMaxCurve(0.42f, 0.86f);
            smMain.startRotation = new ParticleSystem.MinMaxCurve(0f, Mathf.PI * 2f);
            smMain.gravityModifier = -0.26f;
            smMain.maxParticles = 72;
            var smEm = gpuShadowSmokeSystem.emission;
            smEm.enabled = false;
            var smNoise = gpuShadowSmokeSystem.noise;
            smNoise.enabled = true;
            smNoise.strength = 0.65f;
            smNoise.frequency = 1.2f;
            smNoise.octaveCount = 1;
            smNoise.quality = ParticleSystemNoiseQuality.Low;
            var smSize = gpuShadowSmokeSystem.sizeOverLifetime;
            smSize.enabled = true;
            smSize.size = new ParticleSystem.MinMaxCurve(1f, AnimationCurve.Linear(0f, 0.65f, 1f, 1.50f));
            var smCol = gpuShadowSmokeSystem.colorOverLifetime;
            smCol.enabled = true;
            var sGrad = new Gradient();
            sGrad.SetKeys(
                new[] { new GradientColorKey(Color.white, 0f), new GradientColorKey(new Color(0.52f, 0.54f, 0.60f), 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(0.76f, 0.20f), new GradientAlphaKey(0f, 1f) }
            );
            smCol.color = new ParticleSystem.MinMaxGradient(sGrad);
            var smR = smokeGo.GetComponent<ParticleSystemRenderer>();
            smR.sharedMaterial = gpuSmokeMat;
            smR.shadowCastingMode = ShadowCastingMode.Off;
            smR.receiveShadows = false;
            if (Application.isPlaying) gpuShadowSmokeSystem.Play(false);
            else gpuShadowSmokeSystem.Simulate(0f, true, true, false);

            var emberGo = new GameObject("SF4_GPU_ShadowWisps");
            emberGo.transform.SetParent(transform, false);
            gpuShadowEmberSystem = emberGo.AddComponent<ParticleSystem>();
            var emMain = gpuShadowEmberSystem.main;
            emMain.playOnAwake = false;
            emMain.loop = true;
            emMain.useUnscaledTime = true;
            emMain.simulationSpace = ParticleSystemSimulationSpace.World;
            emMain.startLifetime = new ParticleSystem.MinMaxCurve(0.42f, 0.85f);
            emMain.startSpeed = new ParticleSystem.MinMaxCurve(0.75f, 1.85f);
            emMain.startSize = new ParticleSystem.MinMaxCurve(0.028f, 0.062f);
            emMain.gravityModifier = -0.42f;
            emMain.maxParticles = 72;
            var emEm = gpuShadowEmberSystem.emission;
            emEm.enabled = false;
            var emNoise = gpuShadowEmberSystem.noise;
            emNoise.enabled = true;
            emNoise.strength = 0.90f;
            emNoise.frequency = 1.5f;
            emNoise.octaveCount = 1;
            emNoise.quality = ParticleSystemNoiseQuality.Low;
            var emCol = gpuShadowEmberSystem.colorOverLifetime;
            emCol.enabled = true;
            var eGrad = new Gradient();
            eGrad.SetKeys(
                new[] { new GradientColorKey(Color.white, 0f), new GradientColorKey(Color.white, 1f) },
                new[] { new GradientAlphaKey(0.95f, 0f), new GradientAlphaKey(0.85f, 0.55f), new GradientAlphaKey(0f, 1f) }
            );
            emCol.color = new ParticleSystem.MinMaxGradient(eGrad);
            var emR = emberGo.GetComponent<ParticleSystemRenderer>();
            emR.renderMode = ParticleSystemRenderMode.Stretch;
            emR.lengthScale = 1.45f;
            emR.velocityScale = 0.060f;
            emR.sharedMaterial = gpuWispMat;
            emR.shadowCastingMode = ShadowCastingMode.Off;
            emR.receiveShadows = false;
            if (Application.isPlaying) gpuShadowEmberSystem.Play(false);
            else gpuShadowEmberSystem.Simulate(0f, true, true, false);
        }

        private void BuildGpuDustAndMotesSystems()
        {
            // 1. Dedicated Warm Sunlit Courtyard Dust Cloud System (for slams, knockdowns, landings, dashes & rolls!)
            gpuDustMat = MakeSingleFrameParticleMat(dustPuffTex, additive: false);
            gpuDustMat.renderQueue = 3006;
            gpuDustMat.SetVector(TintProp, new Vector4(1.0f, 1.0f, 1.0f, 0.80f));

            var dustGo = new GameObject("SF4_GPU_GroundDust");
            dustGo.transform.SetParent(transform, false);
            gpuDustSystem = dustGo.AddComponent<ParticleSystem>();
            var dMain = gpuDustSystem.main;
            dMain.playOnAwake = false;
            dMain.loop = true;
            dMain.useUnscaledTime = true;
            dMain.simulationSpace = ParticleSystemSimulationSpace.World;
            dMain.startLifetime = new ParticleSystem.MinMaxCurve(0.45f, 0.90f);
            dMain.startSpeed = new ParticleSystem.MinMaxCurve(0.9f, 2.8f);
            dMain.startSize = new ParticleSystem.MinMaxCurve(0.36f, 0.78f);
            dMain.startRotation = new ParticleSystem.MinMaxCurve(0f, Mathf.PI * 2f);
            dMain.gravityModifier = -0.14f;
            dMain.maxParticles = 64;
            var dEm = gpuDustSystem.emission;
            dEm.enabled = false;
            var dSize = gpuDustSystem.sizeOverLifetime;
            dSize.enabled = true;
            dSize.size = new ParticleSystem.MinMaxCurve(1f, AnimationCurve.Linear(0f, 0.55f, 1f, 1.65f));
            var dCol = gpuDustSystem.colorOverLifetime;
            dCol.enabled = true;
            var dGrad = new Gradient();
            dGrad.SetKeys(
                new[] { new GradientColorKey(new Color(0.92f, 0.86f, 0.76f), 0f), new GradientColorKey(new Color(0.68f, 0.62f, 0.54f), 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(0.72f, 0.16f), new GradientAlphaKey(0f, 1f) }
            );
            dCol.color = new ParticleSystem.MinMaxGradient(dGrad);
            var dR = dustGo.GetComponent<ParticleSystemRenderer>();
            dR.sharedMaterial = gpuDustMat;
            dR.shadowCastingMode = ShadowCastingMode.Off;
            dR.receiveShadows = false;
            if (Application.isPlaying) gpuDustSystem.Play(false);
            else gpuDustSystem.Simulate(0f, true, true, false);

            // 2. Dedicated Rising Spirit / Lifesteal / Projectile Trail Motes (negative gravity — floats upward!)
            gpuMotesMat = MakeSingleFrameParticleMat(hitFlareTex, additive: true);
            gpuMotesMat.renderQueue = 3025;
            gpuMotesMat.SetVector(TintProp, new Vector4(2.10f, 2.10f, 2.10f, 1f));

            var moteGo = new GameObject("SF4_GPU_RisingMotes");
            moteGo.transform.SetParent(transform, false);
            gpuRisingMotesSystem = moteGo.AddComponent<ParticleSystem>();
            var mMain = gpuRisingMotesSystem.main;
            mMain.playOnAwake = false;
            mMain.loop = true;
            mMain.useUnscaledTime = true;
            mMain.simulationSpace = ParticleSystemSimulationSpace.World;
            mMain.startLifetime = new ParticleSystem.MinMaxCurve(0.45f, 0.92f);
            mMain.startSpeed = new ParticleSystem.MinMaxCurve(0.45f, 1.35f);
            mMain.startSize = new ParticleSystem.MinMaxCurve(0.065f, 0.145f);
            mMain.startRotation = new ParticleSystem.MinMaxCurve(0f, Mathf.PI * 2f);
            mMain.gravityModifier = -0.52f;
            mMain.maxParticles = 64;
            var mEm = gpuRisingMotesSystem.emission;
            mEm.enabled = false;
            var mCol = gpuRisingMotesSystem.colorOverLifetime;
            mCol.enabled = true;
            var mGrad = new Gradient();
            mGrad.SetKeys(
                new[] { new GradientColorKey(Color.white, 0f), new GradientColorKey(Color.white, 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(0.95f, 0.18f), new GradientAlphaKey(0f, 1f) }
            );
            mCol.color = new ParticleSystem.MinMaxGradient(mGrad);
            var mR = moteGo.GetComponent<ParticleSystemRenderer>();
            mR.sharedMaterial = gpuMotesMat;
            mR.shadowCastingMode = ShadowCastingMode.Off;
            mR.receiveShadows = false;
            if (Application.isPlaying) gpuRisingMotesSystem.Play(false);
            else gpuRisingMotesSystem.Simulate(0f, true, true, false);
        }

        private void AllocatePool(
            List<ActiveInstance> list, string prefix, Mesh mesh, Material mat, int count,
            bool isLightning = false, bool freezeOnHitStop = false, bool slowOnUltFreeze = false)
        {
            for (int i = 0; i < count; i++)
            {
                var go = new GameObject($"{prefix}_{i}");
                go.transform.SetParent(transform, false);
                var mf = go.AddComponent<MeshFilter>();
                mf.sharedMesh = mesh;
                var mr = go.AddComponent<MeshRenderer>();
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
                go.SetActive(false);
                list.Add(new ActiveInstance
                {
                    go = go,
                    filter = mf,
                    renderer = mr,
                    mpb = new MaterialPropertyBlock(),
                    isLightning = isLightning,
                    freezeDuringHitStop = freezeOnHitStop,
                    slowDuringUltFreeze = slowOnUltFreeze
                });
            }
        }

        private static Vector4 ToLinearHdrVec(Color c) => new Vector4(c.r, c.g, c.b, c.a);

        private static Color ClampHdrSaturation(Color c, float maxPeak = 2.55f)
        {
            float m = Mathf.Max(1f, Mathf.Max(c.r, Mathf.Max(c.g, c.b)));
            float sc = m > maxPeak ? (maxPeak / m) : 1f;
            return new Color(c.r * sc, c.g * sc, c.b * sc, c.a);
        }

        private static Color NormalizeToUnitColor(Color hdr)
        {
            float m = Mathf.Max(0.01f, Mathf.Max(hdr.r, Mathf.Max(hdr.g, hdr.b)));
            return new Color(Mathf.Clamp01(hdr.r / m), Mathf.Clamp01(hdr.g / m), Mathf.Clamp01(hdr.b / m), 1f);
        }

        /// <summary>
        /// Spawns a proportional 3D curved slash wave aligned FORWARD along `rot` (fixed Y=180° backward-flip bug!).
        /// Uses true XZ horizontal sweep mesh when `wide == true`, or proportional 2.0m arc when `wide == false`.
        /// </summary>
        public void SpawnSlash3D(Vector3 pos, Quaternion rot, Color hdrEdge, float scale = 1.0f, float duration = 0.24f, bool wide = false, Color? coreOverride = null)
        {
            var inst = Acquire(slashPool);
            if (inst == null) return;
            if (inst.filter != null) inst.filter.sharedMesh = wide ? wideArcMesh : crescentMesh;
            // Fixed: M_VFX_CrescentSlash3D (+X forward arc) & M_VFX_WideHorizontalArc3D (+X XZ sweep) face forward natively!
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.18f), rot);
            inst.useNonUniformScale = false;
            inst.startScale = scale * 0.84f;
            inst.endScale = scale * 1.12f;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            inst.velocity = Vector3.zero;
            Color core = coreOverride.HasValue
                ? ClampHdrSaturation(coreOverride.Value, 2.85f)
                : new Color(2.45f, 2.28f, 1.98f, 1f);
            inst.mpb.SetVector(CoreColorProp, ToLinearHdrVec(core));
            inst.mpb.SetVector(EdgeColorProp, ToLinearHdrVec(ClampHdrSaturation(hdrEdge, 2.55f)));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>Razor-sharp double-tapered needle blade cut streak (`vfx_spark_streak.png`) — ZERO blunt rectangular bars!</summary>
        public void SpawnSlashGash(Vector3 pos, float angleDeg, Color hdrColor, float length = 1.35f, float width = 0.22f, float duration = 0.22f, bool curvedClaw = false)
        {
            var inst = Acquire(slashGashPool);
            if (inst == null) return;
            if (inst.filter != null) inst.filter.sharedMesh = curvedClaw ? clawArcMesh : quadMesh;
            Quaternion rot;
            if (curvedClaw)
            {
                // Normalize angle to [0, 360) and mirror across Y for left-facing strikes so the claw crescent arches UP-FORWARD on both sides!
                float normAng = ((angleDeg % 360f) + 360f) % 360f;
                bool facingLeft = normAng > 90f && normAng < 270f;
                rot = facingLeft
                    ? Quaternion.Euler(0f, 180f, 180f - normAng)
                    : Quaternion.Euler(0f, 0f, angleDeg);
            }
            else
            {
                rot = Quaternion.Euler(0f, 0f, angleDeg - 90f);
            }
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.34f), rot);
            inst.useNonUniformScale = true;
            // For curvedClaw, keep proportional arch height (~0.84*length) so the curved crescent NEVER squashes flat!
            // For straight quadMesh gashes, `vfx_spark_streak.png` runs vertically along Y (~20% horizontal halo) -> scale X by 2.4x.
            inst.nonUniformScale = curvedClaw
                ? new Vector3(length, Mathf.Max(length * 0.84f, width * 4.2f), 1f)
                : new Vector3(width * 2.40f, length, 1f);
            inst.startScale = 0.72f;
            inst.endScale = 1.15f;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = true;
            inst.baseTint = ClampHdrSaturation(hdrColor * 1.18f, 2.75f);
            inst.baseTint.a = 1f;
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(TintProp, ToLinearHdrVec(inst.baseTint));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = inst.nonUniformScale * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>3D World-Space Fractured Air-Pressure Shockwave Ring (tight combat scale, in-plane spin — ZERO giant 4m soap-bubble hoops!).</summary>
        public void SpawnShockwaveDistortion(Vector3 pos, Color hdrTint, float maxScale = 1.25f, float strength = 0.038f, float duration = 0.24f)
        {
            _ = strength;
            var inst = Acquire(shockRingPool);
            if (inst == null) return;
            bool groundRing = pos.y < 0.25f;
            float spinY = NextPseudoRandom01() * 360f;
            // Spin cleanly IN the ring's local XZ plane (Euler(82, 18, 0) * Euler(0, spinY, 0)) so aerial discs NEVER squash into tall vertical surfboards!
            Quaternion rot = groundRing
                ? Quaternion.Euler(0f, spinY, 0f)
                : Quaternion.Euler(80f, 18f, 0f) * Quaternion.Euler(0f, spinY, 0f);
            Vector3 p = groundRing ? new Vector3(pos.x, 0.045f, pos.z) : (pos + new Vector3(0f, 0f, -0.18f));
            inst.go.transform.SetPositionAndRotation(p, rot);
            inst.useNonUniformScale = false;
            inst.startScale = groundRing ? 0.24f : 0.16f;
            // shockwaveRingMesh has radius 1.0m (diameter 2.0m at scale=1.0), so aerial cap 0.86 => crisp 1.72m max diameter!
            inst.endScale = groundRing
                ? Mathf.Min(maxScale * 0.78f, 1.48f)
                : Mathf.Min(maxScale * 0.46f, 0.86f);
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(RingTintProp, ToLinearHdrVec(ClampHdrSaturation(hdrTint, 2.35f)));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>
        /// Ghost of Tsushima / Kurosawa dry-brush sumi-e ink cleave (`T_VFX_InkCleave.png`):
        /// slashes an expressive black ink ribbon across the impact plane behind glowing steel sparks!
        /// </summary>
        public void SpawnInkCleaveBurst(Vector3 pos, float angleDeg, float scale = 1.45f, Color? accentTint = null)
        {
            var inst = Acquire(inkCleavePool);
            if (inst == null) return;
            Quaternion rot = Quaternion.Euler(0f, 0f, angleDeg);
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.30f), rot);
            inst.useNonUniformScale = true;
            float sc = Mathf.Clamp(scale, 0.75f, 2.40f);
            inst.nonUniformScale = new Vector3(1.85f * sc, 0.78f * sc, 1f);
            inst.startScale = 0.62f;
            inst.endScale = 1.24f;
            inst.duration = 0.28f;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = true;
            Color inkDark = accentTint.HasValue
                ? Color.Lerp(new Color(0.05f, 0.05f, 0.06f, 0.92f), new Color(accentTint.Value.r * 0.22f, accentTint.Value.g * 0.16f, accentTint.Value.b * 0.14f, 0.92f), 0.35f)
                : new Color(0.04f, 0.04f, 0.05f, 0.92f);
            inst.baseTint = inkDark;
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(TintProp, ToLinearHdrVec(inkDark));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = inst.nonUniformScale * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>
        /// 4-Layer Visceral Tsushima Hit Impact:
        /// 1) Asymmetric 512px `vfx_hit_flare` molten spark starburst
        /// 2) Razor-tapered needle-point `vfx_spark_streak` wound flash aligned to strike vector
        /// 3) High-velocity floor-bouncing molten steel spark shower along `blowDir`
        /// 4) Kurosawa sumi-e ink cleave + real screen-space air-pressure refraction disc on heavy/crit blows!
        /// </summary>
        public void SpawnSparkImpact(Vector3 pos, Color hdrTint, float scale = 1.35f, float duration = 0.34f, bool heavy = false, Vector3? blowDir = null)
        {
            float sc = Mathf.Clamp(scale, 0.75f, 2.25f);
            float dur = Mathf.Clamp(duration, 0.18f, 0.48f);
            Vector3 burstPos = pos + new Vector3(0f, 0f, -0.34f);
            Color unitTint = NormalizeToUnitColor(hdrTint);
            Color sparkA = Color.Lerp(new Color(1.0f, 0.96f, 0.80f, 1f), unitTint, 0.32f);
            Color sparkB = Color.Lerp(new Color(1.0f, 0.52f, 0.12f, 1f), unitTint, 0.58f);

            bool hasDir = blowDir.HasValue && blowDir.Value.sqrMagnitude > 0.01f;
            Vector3 dirVec = hasDir ? blowDir.Value.normalized : Vector3.up;

            EmitDirectionalSparks(
                pos,
                dirVec,
                radial: !hasDir,
                count: heavy ? 48 : 22,
                minSpeed: heavy ? 6.0f : 4.2f,
                maxSpeed: heavy ? 14.5f : 9.4f,
                colA: sparkA,
                colB: sparkB,
                minSize: heavy ? 0.032f : 0.024f,
                maxSize: heavy ? 0.072f : 0.050f,
                minLife: 0.26f,
                maxLife: heavy ? 0.58f : 0.36f);

            // 1. Asymmetric sunburst flare scaled cleanly by caller's `scale` & `duration`!
            Color coreGlow = Color.Lerp(new Color(2.75f, 2.15f, 1.20f, 1f), ClampHdrSaturation(hdrTint, 2.40f), 0.32f);
            float flareStart = (heavy ? 0.24f : 0.16f) * sc;
            float flareEnd = (heavy ? 0.82f : 0.50f) * sc;
            SpawnFlipbook(flashCorePool, burstPos, coreGlow, flareStart, flareEnd, Mathf.Clamp(dur * 0.68f, 0.16f, 0.28f), Vector3.zero, randomRoll: true);

            // 2. Sleek needle-tapered slash-gash aligned along blow vector!
            float gashAng = hasDir
                ? Mathf.Atan2(dirVec.y, dirVec.x) * Mathf.Rad2Deg + (NextPseudoRandom01() - 0.5f) * 26f
                : ((NextPseudoRandom01() - 0.5f) * 70f);
            float gashLen = (heavy ? 1.18f : 0.82f) * sc;
            float gashW = (heavy ? 0.18f : 0.13f) * sc;
            SpawnSlashGash(pos, gashAng, Color.Lerp(new Color(2.55f, 2.25f, 1.65f, 1f), hdrTint, 0.52f), gashLen, gashW, Mathf.Clamp(dur * 0.65f, 0.15f, 0.26f));

            // 3. Kurosawa sumi-e brush ink cleave + real refracted air-pressure shock disc on heavy/crit blows!
            if (heavy)
            {
                SpawnInkCleaveBurst(pos, gashAng, scale: 1.18f * sc, accentTint: unitTint);
                SpawnShockwaveDistortion(pos, Color.Lerp(hdrTint, new Color(2.2f, 1.95f, 1.55f, 1f), 0.30f), maxScale: 0.92f * sc, duration: Mathf.Clamp(dur * 0.72f, 0.18f, 0.28f));
            }
        }

        /// <summary>Persistent flat shattered-stone courtyard crater decal (`T_VFX_GroundCrater.png`, 12.0s fade — battle scars endure through the duel!).</summary>
        public void SpawnGroundCraterDecal(Vector3 groundPos, float scale = 1.65f, float duration = 12.0f)
        {
            var inst = Acquire(groundDecalPool);
            if (inst == null) return;
            inst.go.transform.SetPositionAndRotation(
                new Vector3(groundPos.x, 0.028f, groundPos.z),
                Quaternion.Euler(90f, NextPseudoRandom01() * 360f, 0f)
            );
            inst.useNonUniformScale = false;
            inst.startScale = scale * 1.02f;
            inst.endScale = scale * 1.16f;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = true;
            inst.baseTint = new Color(1f, 1f, 1f, 0.98f);
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(TintProp, ToLinearHdrVec(inst.baseTint));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>Spawns tumbling 3D courtyard rock chips with real ballistic gravity & ground bounce!</summary>
        public void SpawnStoneDebris(Vector3 groundPos, float pushDir = 0f, int count = 10, float scale = 1.0f)
        {
            int spawned = 0;
            for (int i = 0; i < debrisPool.Count && spawned < count; i++)
            {
                var chip = debrisPool[i];
                if (chip.active) continue;
                float r1 = NextPseudoRandom01();
                float r2 = NextPseudoRandom01();
                float r3 = NextPseudoRandom01();
                chip.active = true;
                chip.age = 0f;
                chip.duration = 0.55f + r1 * 0.45f;
                chip.baseScale = (0.045f + r2 * 0.055f) * scale;
                float vx = (r1 * 2f - 1f) * 3.8f + pushDir * (1.2f + r3 * 2.2f);
                float vy = 3.2f + r2 * 4.6f;
                float vz = (r3 * 2f - 1f) * 1.8f;
                chip.vel = new Vector3(vx, vy, vz);
                chip.angVel = new Vector3((r1 - 0.5f) * 720f, (r2 - 0.5f) * 720f, (r3 - 0.5f) * 720f);
                chip.go.transform.SetPositionAndRotation(
                    new Vector3(groundPos.x + (r1 - 0.5f) * 0.45f, 0.08f, groundPos.z + (r3 - 0.5f) * 0.25f),
                    Quaternion.Euler(r1 * 360f, r2 * 360f, r3 * 360f)
                );
                chip.go.transform.localScale = Vector3.one * chip.baseScale;
                chip.go.SetActive(true);
                spawned++;
            }
        }

        /// <summary>Grounded warm sandstone dust burst + shattered stone crater + 3D rock chips for knockdowns, slams & landings!</summary>
        public void SpawnGroundImpactDust(Vector3 groundPos, Color accentTint, float scale = 1.25f, bool spawnCrater = true)
        {
            _ = accentTint;
            Vector3 p = new Vector3(groundPos.x, 0.05f, groundPos.z);
            if (spawnCrater && scale >= 1.0f)
            {
                SpawnGroundCraterDecal(p, scale * 1.48f, 11.5f);
                SpawnStoneDebris(p, 0f, scale >= 1.2f ? 12 : 7, Mathf.Clamp(scale, 0.8f, 1.35f));
            }
            // Authentic dusty stone pressure ripple (warm sandstone-ash, NEVER a glowing cyan puddle!)
            SpawnShockwaveDistortion(p, new Color(1.15f, 1.02f, 0.84f, 0.88f), maxScale: scale * 1.02f, duration: 0.26f);
            EmitGroundDustCloud(p + Vector3.up * 0.14f, count: Mathf.Clamp(Mathf.RoundToInt(12 * scale), 6, 18), spreadRadius: 0.48f * scale, speedScale: Mathf.Clamp(scale, 0.7f, 1.4f));
        }

        /// <summary>Lightweight footwork sandstone dust puff for dashes, rolls, jump takeoffs & knockback boot skids!</summary>
        public void SpawnFootworkDust(Vector3 footPos, float moveDir = 0f, float scale = 0.75f)
        {
            EmitGroundDustCloud(new Vector3(footPos.x - moveDir * 0.18f, 0.10f, footPos.z), count: 5, spreadRadius: 0.22f * scale, speedScale: 0.65f * scale);
        }

        private void EmitGroundDustCloud(Vector3 pos, int count, float spreadRadius, float speedScale)
        {
            if (gpuDustSystem == null || count <= 0) return;
            gpuDustSystem.transform.position = pos;
            var sh = gpuDustSystem.shape;
            sh.enabled = true;
            sh.shapeType = ParticleSystemShapeType.Hemisphere;
            sh.radius = Mathf.Max(0.10f, spreadRadius);
            var main = gpuDustSystem.main;
            main.startSpeed = new ParticleSystem.MinMaxCurve(0.85f * speedScale, 2.45f * speedScale);
            main.startSize = new ParticleSystem.MinMaxCurve(0.32f * speedScale, 0.74f * speedScale);
            main.startColor = new ParticleSystem.MinMaxGradient(
                new Color(0.86f, 0.79f, 0.68f, 0.78f),
                new Color(0.68f, 0.62f, 0.54f, 0.62f)
            );
            gpuDustSystem.Emit(count);
        }

        /// <summary>Emits upward-floating glowing spirit / lifesteal / projectile trail motes (negative gravity!).</summary>
        public void SpawnRisingMotes(Vector3 pos, Color hdrColor, int count = 8, float spreadRadius = 0.36f, float sizeScale = 1.0f)
        {
            if (gpuRisingMotesSystem == null || count <= 0) return;
            Color norm = NormalizeToUnitColor(hdrColor);
            gpuRisingMotesSystem.transform.position = pos + new Vector3(0f, 0f, -0.16f);
            var sh = gpuRisingMotesSystem.shape;
            sh.enabled = true;
            sh.shapeType = ParticleSystemShapeType.Sphere;
            sh.radius = Mathf.Max(0.06f, spreadRadius);
            var main = gpuRisingMotesSystem.main;
            main.startSize = new ParticleSystem.MinMaxCurve(0.055f * sizeScale, 0.135f * sizeScale);
            main.startColor = new ParticleSystem.MinMaxGradient(Color.Lerp(Color.white, norm, 0.45f), norm);
            gpuRisingMotesSystem.Emit(count);
        }

        public void SpawnInkCloud(Vector3 pos, Color tint, float scale = 1.2f, float duration = 0.52f, Vector3 velocity = default)
        {
            SpawnShadowSmokePlume(pos, tint, smokeCount: 6, emberCount: 8, spreadRadius: 0.48f * Mathf.Clamp(scale, 0.65f, 1.6f));
            SpawnFlipbook(inkPool, pos, new Color(0.88f, 0.90f, 0.96f, 0.82f), scale * 0.65f, scale * 1.38f, duration, velocity, randomRoll: true);
        }

        public void SpawnShadowSmokePlume(Vector3 center, Color energyHdrTint, int smokeCount = 10, int emberCount = 14, float spreadRadius = 0.60f)
        {
            int cappedSmoke = Mathf.Min(smokeCount, 12);
            int cappedEmber = Mathf.Min(emberCount, 16);
            Color normTint = NormalizeToUnitColor(energyHdrTint);
            float rad = Mathf.Max(0.08f, spreadRadius);
            if (gpuShadowSmokeSystem != null && cappedSmoke > 0)
            {
                gpuShadowSmokeSystem.transform.position = center + new Vector3(0f, 0f, -0.10f);
                var smShape = gpuShadowSmokeSystem.shape;
                smShape.enabled = true;
                smShape.shapeType = ParticleSystemShapeType.Sphere;
                smShape.radius = rad;
                smShape.scale = new Vector3(1f, 1f, 0.30f);
                var smMain = gpuShadowSmokeSystem.main;
                smMain.startColor = Color.Lerp(new Color(0.11f, 0.13f, 0.19f, 0.78f), normTint * 0.44f, 0.30f);
                gpuShadowSmokeSystem.Emit(cappedSmoke);
            }
            if (gpuShadowEmberSystem != null && cappedEmber > 0)
            {
                gpuShadowEmberSystem.transform.position = center + new Vector3(0f, 0f, -0.18f);
                var emShape = gpuShadowEmberSystem.shape;
                emShape.enabled = true;
                emShape.shapeType = ParticleSystemShapeType.Sphere;
                emShape.radius = rad * 0.90f;
                emShape.scale = new Vector3(1f, 1f, 0.30f);
                var emMain = gpuShadowEmberSystem.main;
                emMain.startColor = Color.Lerp(Color.white, normTint, 0.70f);
                gpuShadowEmberSystem.Emit(cappedEmber);
            }
        }

        public void SpawnGoldenCloud(Vector3 pos, float scale = 1.45f, float duration = 0.58f, Vector3 velocity = default)
        {
            SpawnFlipbook(cloudPool, pos, new Color(1.16f, 1.06f, 0.86f, 0.90f), scale * 0.72f, scale * 1.48f, duration, velocity, randomRoll: true);
        }

        public void SpawnLightning(Vector3 pos, Color hdrTint, float heightScale = 2.4f, float duration = 0.32f)
        {
            var inst = Acquire(lightningPool);
            if (inst == null) return;
            if (inst.filter != null && lightningBoltMeshes != null && lightningBoltMeshes.Length > 0)
            {
                inst.filter.sharedMesh = lightningBoltMeshes[lightningSeedCycle++ % lightningBoltMeshes.Length];
            }
            float yawTilt = ((lightningSeedCycle % 3) - 1) * 14f;
            float rollTilt = ((lightningSeedCycle % 2) == 0 ? 1f : -1f) * 5f;
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.24f), Quaternion.Euler(0f, yawTilt, rollTilt));
            inst.useNonUniformScale = false;
            inst.startScale = heightScale * 0.96f;
            inst.endScale = heightScale * 1.04f;
            inst.duration = duration;
            inst.age = 0f;
            inst.lightningFrame = 0;
            inst.faceCamera = false;
            inst.fadeAlpha = true;
            inst.baseTint = ClampHdrSaturation(hdrTint * 1.40f, 2.85f);
            inst.baseTint.a = 1f;
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(TintProp, ToLinearHdrVec(inst.baseTint));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
            // Ground impact flare + ionized sparks at lightning touchdown!
            Vector3 strikeFloor = new Vector3(pos.x, 0.14f, pos.z);
            SpawnFlipbook(flashCorePool, strikeFloor + new Vector3(0f, 0f, -0.26f), inst.baseTint, 0.24f, 0.92f, 0.20f, Vector3.zero, randomRoll: true);
        }

        public void SpawnUltimateSuperFlash(Vector3 casterPos, HeroId hero)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            var beam = Acquire(beamPool);
            if (beam != null)
            {
                beam.go.transform.SetPositionAndRotation(new Vector3(casterPos.x, 0.02f, casterPos.z + 0.18f), Quaternion.identity);
                beam.useNonUniformScale = false;
                beam.startScale = 0.65f;
                beam.endScale = 1.10f;
                beam.duration = 0.72f; // Extended so super-flash peaks cleanly AS the 0.42s time-freeze releases!
                beam.age = 0f;
                beam.faceCamera = false;
                beam.fadeAlpha = false;
                beam.mpb.SetVector(CoreColorProp, ToLinearHdrVec(new Color(2.35f, 2.25f, 2.15f, 1f)));
                beam.mpb.SetVector(EdgeColorProp, ToLinearHdrVec(ClampHdrSaturation(sig, 2.35f)));
                beam.mpb.SetFloat(ProgressProp, 0f);
                beam.renderer.SetPropertyBlock(beam.mpb);
                beam.go.transform.localScale = Vector3.one * beam.startScale;
                beam.go.SetActive(true);
                beam.active = true;
            }
            SpawnShockwaveDistortion(new Vector3(casterPos.x, 0.06f, casterPos.z), sig, maxScale: 1.55f, duration: 0.46f);
            SpawnGroundCraterDecal(new Vector3(casterPos.x, 0.02f, casterPos.z), 1.95f, 13.0f);
            SpawnStoneDebris(new Vector3(casterPos.x, 0.05f, casterPos.z), 0f, 6, 1.1f);
            SpawnSparkImpact(casterPos + Vector3.up * 1.14f, sig, scale: 1.25f, duration: 0.42f, heavy: true);
            SpawnShadowSmokePlume(casterPos + Vector3.up * 1.0f, sig, smokeCount: 6, emberCount: 10, spreadRadius: 0.78f);
            if (hero == HeroId.XuXiao || hero == HeroId.LiuQuanwei)
            {
                SpawnLightning(casterPos + Vector3.up * 1.38f, sig, heightScale: 2.65f, duration: 0.48f);
            }
        }

        public int ActivePersistentScarCount
        {
            get
            {
                int total = 0;
                for (int i = 0; i < fissurePool.Count; i++) if (fissurePool[i].active) total++;
                for (int i = 0; i < groundDecalPool.Count; i++) if (groundDecalPool[i].active) total++;
                return total;
            }
        }

        public void SpawnPersistentBattleScar(Vector3 groundPos, float facing, bool isFrostStage, float scale = 0.72f)
        {
            Color tint = isFrostStage
                ? new Color(0.70f, 0.92f, 1.25f, 1f)
                : new Color(1.35f, 0.78f, 0.34f, 1f);
            SpawnGroundCraterDecal(new Vector3(groundPos.x, 0.02f, groundPos.z), scale * 1.12f, 9.5f);
            SpawnGroundFissure(new Vector3(groundPos.x, 0.02f, groundPos.z), facing, tint, scale * 0.78f, 9.5f);
        }

        public void SpawnGroundFissure(Vector3 groundPos, float facing, Color hdrGlow, float scale = 1.25f, float duration = 9.5f)
        {
            var inst = Acquire(fissurePool);
            if (inst == null) return;
            // Fixed rotation: M_VFX_GroundFissure3D extends along +X, so facing >= 0 uses Y=0 (forward!), facing < 0 uses Y=180!
            inst.go.transform.SetPositionAndRotation(
                new Vector3(groundPos.x, 0.032f, groundPos.z),
                Quaternion.Euler(0f, facing >= 0f ? 0f : 180f, 0f));
            inst.useNonUniformScale = false;
            inst.startScale = scale;
            inst.endScale = scale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            Color clamped = ClampHdrSaturation(hdrGlow, 2.25f);
            inst.mpb.SetVector(CoreColorProp, ToLinearHdrVec(Color.Lerp(clamped, new Color(2.5f, 2.05f, 1.35f, 1f), 0.35f)));
            inst.mpb.SetVector(EdgeColorProp, ToLinearHdrVec(clamped * 0.75f));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * scale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>Organic rippled energy wave burst (`vfx_shockwave_ring.png`, random roll — NEVER a hollow 1px soap bubble!).</summary>
        public void SpawnStateRing(Vector3 pos, Color hdrColor, float startScale = 0.24f, float endScale = 1.25f, float duration = 0.26f)
        {
            SpawnFlipbook(ringPool, pos + new Vector3(0f, 0f, -0.32f), ClampHdrSaturation(hdrColor, 2.15f), startScale, endScale, duration, Vector3.zero, randomRoll: true);
        }

        public void SpawnKickWindArc(Vector3 footPos, float facing, MoveId kickMove)
        {
            float ang = kickMove switch
            {
                MoveId.KickUp => facing >= 0f ? 32f : 148f,
                MoveId.KickDown => facing >= 0f ? -14f : 194f,
                MoveId.WakeupKick => facing >= 0f ? -10f : 190f,
                MoveId.KickBack => facing >= 0f ? 8f : 172f,
                _ => facing >= 0f ? 10f : 170f
            };
            Color windCol = new Color(0.55f, 2.25f, 2.85f, 1f);
            SpawnSlashGash(footPos + new Vector3(facing * 0.22f, 0.06f, -0.06f), ang, windCol, length: 1.12f, width: 0.20f, duration: 0.22f, curvedClaw: true);
            EmitDirectionalSparks(footPos, new Vector3(facing, 0.18f, 0f), radial: false, count: 6,
                minSpeed: 2.6f, maxSpeed: 5.2f, colA: new Color(0.95f, 0.98f, 1.0f, 1f), colB: new Color(0.55f, 0.85f, 1.0f, 1f),
                minSize: 0.018f, maxSize: 0.032f, minLife: 0.14f, maxLife: 0.24f);
        }

        private static readonly float[] BeastClawYOffsets = { 0.23f, 0.0f, -0.22f };
        private static readonly float[] BeastClawAngles = { -24f, -18f, -12f };

        /// <summary>Ferocious triple curved tapered violet-crimson claw rip arcs (ZERO straight fluorescent bars!).</summary>
        public void SpawnBeastClawRip(Vector3 origin, float facing, bool heavy = false)
        {
            Color clawCol = heavy ? new Color(2.05f, 0.42f, 2.85f, 1f) : new Color(1.55f, 0.48f, 2.55f, 1f);
            float baseLen = heavy ? 1.52f : 1.18f;
            float baseW = heavy ? 0.24f : 0.18f;
            float dur = heavy ? 0.26f : 0.20f;
            for (int i = 0; i < 3; i++)
            {
                Vector3 pos = origin + new Vector3(facing * (0.52f + i * 0.05f), BeastClawYOffsets[i], -0.04f - 0.02f * i);
                float ang = facing >= 0f ? BeastClawAngles[i] : (180f - BeastClawAngles[i]);
                SpawnSlashGash(pos, ang, clawCol, baseLen * (i == 1 ? 1.14f : 0.92f), baseW, dur, curvedClaw: true);
            }
            SpawnShadowSmokePlume(origin + new Vector3(facing * 0.44f, 0f, 0f), clawCol, smokeCount: heavy ? 8 : 5, emberCount: heavy ? 12 : 7, spreadRadius: 0.42f);
        }

        public void SpawnParryBurst(Vector3 contactPt)
        {
            // Sekiro / Ghost of Tsushima iconic molten gold deflect burst + Kurosawa sumi-e ink cleave!
            Color parryAmber = new Color(2.75f, 1.85f, 0.58f, 1f);
            Color parryGold = new Color(2.95f, 2.48f, 1.48f, 1f);
            SpawnInkCleaveBurst(contactPt, 22f, scale: 1.45f, accentTint: new Color(0.95f, 0.72f, 0.25f, 1f));
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.36f), parryGold, 0.30f, 1.24f, 0.22f, Vector3.zero, randomRoll: true);
            SpawnSlashGash(contactPt, 38f, parryGold, 1.42f, 0.17f, 0.20f);
            SpawnSlashGash(contactPt, -38f, parryAmber, 1.24f, 0.15f, 0.20f);
            SpawnShockwaveDistortion(contactPt, parryAmber, maxScale: 1.15f, duration: 0.26f);
            EmitDirectionalSparks(contactPt, Vector3.zero, radial: true, count: 64, minSpeed: 6.2f, maxSpeed: 14.2f,
                colA: new Color(1.0f, 0.97f, 0.84f, 1f), colB: new Color(1.0f, 0.56f, 0.14f, 1f),
                minSize: 0.032f, maxSize: 0.072f, minLife: 0.28f, maxLife: 0.62f);
        }

        public void SpawnGuardBreakShatter(Vector3 contactPt, float pushDir)
        {
            Color breakCrimson = new Color(2.75f, 0.28f, 0.12f, 1f);
            SpawnInkCleaveBurst(contactPt, pushDir >= 0f ? -24f : 204f, scale: 1.75f, accentTint: new Color(0.92f, 0.18f, 0.10f, 1f));
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.36f), new Color(2.9f, 0.72f, 0.24f, 1f), 0.34f, 1.38f, 0.24f, Vector3.zero, randomRoll: true);
            SpawnSlashGash(contactPt, pushDir >= 0f ? -26f : 206f, breakCrimson, 1.65f, 0.22f, 0.25f);
            SpawnSlashGash(contactPt, pushDir >= 0f ? 28f : 152f, new Color(2.8f, 1.45f, 0.35f, 1f), 1.38f, 0.18f, 0.24f);
            SpawnShockwaveDistortion(contactPt, breakCrimson, maxScale: 1.24f, duration: 0.28f);
            SpawnGuardBreakShards(contactPt, pushDir, count: 7);
            EmitDirectionalSparks(contactPt, new Vector3(pushDir, 0.25f, 0f), radial: false, count: 68, minSpeed: 6.0f, maxSpeed: 14.8f,
                colA: new Color(1.0f, 0.72f, 0.26f, 1f), colB: new Color(1.0f, 0.18f, 0.06f, 1f),
                minSize: 0.032f, maxSize: 0.074f, minLife: 0.28f, maxLife: 0.62f);
        }

        /// <summary>Plan C P0: 6-8 tumbling 3D translucent crystal shield shards spraying along the Guard Break force vector (0 GC).</summary>
        public void SpawnGuardBreakShards(Vector3 contactPt, float pushDir, int count = 7)
        {
            float dir = Mathf.Abs(pushDir) >= 0.01f ? Mathf.Sign(pushDir) : 1f;
            int spawned = 0;
            for (int i = 0; i < shieldShardPool.Count && spawned < count; i++)
            {
                var shard = shieldShardPool[i];
                if (shard.active) continue;
                float r1 = NextPseudoRandom01();
                float r2 = NextPseudoRandom01();
                float r3 = NextPseudoRandom01();
                shard.active = true;
                shard.age = 0f;
                shard.duration = 0.44f + r1 * 0.26f;
                shard.baseScale = 0.11f + r2 * 0.085f;
                float vx = dir * (2.6f + r1 * 4.4f) + (r3 - 0.5f) * 1.4f;
                float vy = 1.6f + r2 * 3.6f;
                float vz = (r3 - 0.5f) * 1.8f;
                shard.vel = new Vector3(vx, vy, vz);
                shard.angVel = new Vector3((r1 - 0.5f) * 860f, (r2 - 0.5f) * 860f, (r3 - 0.5f) * 860f);
                shard.go.transform.SetPositionAndRotation(
                    contactPt + new Vector3((r1 - 0.5f) * 0.26f, (r2 - 0.5f) * 0.34f, -0.18f + (r3 - 0.5f) * 0.22f),
                    Quaternion.Euler(r1 * 360f, r2 * 360f, r3 * 360f)
                );
                shard.go.transform.localScale = Vector3.one * shard.baseScale;
                shard.go.SetActive(true);
                spawned++;
            }
            RecountShieldShards();
        }

        private void RecountShieldShards()
        {
            int n = 0;
            for (int i = 0; i < shieldShardPool.Count; i++) if (shieldShardPool[i].active) n++;
            ActiveShieldShardCount = n;
        }

        public void SpawnBladeClashExplosion(Vector3 clashPt)
        {
            Color clashGold = new Color(2.65f, 1.92f, 0.68f, 1f);
            SpawnInkCleaveBurst(clashPt, 14f, scale: 1.55f, accentTint: new Color(1.0f, 0.72f, 0.22f, 1f));
            SpawnFlipbook(flashCorePool, clashPt + new Vector3(0f, 0f, -0.38f), new Color(2.95f, 2.45f, 1.45f, 1f), 0.34f, 1.44f, 0.24f, Vector3.zero, randomRoll: true);
            SpawnSlashGash(clashPt, 35f, clashGold, 1.65f, 0.22f, 0.22f);
            SpawnSlashGash(clashPt, -35f, new Color(2.75f, 2.35f, 1.65f, 1f), 1.46f, 0.19f, 0.22f);
            SpawnShockwaveDistortion(clashPt, clashGold, maxScale: 1.24f, duration: 0.26f);
            EmitDirectionalSparks(clashPt, Vector3.up * 0.55f, radial: true, count: 56, minSpeed: 6.2f, maxSpeed: 14.5f,
                colA: new Color(1.0f, 0.96f, 0.76f, 1f), colB: new Color(1.0f, 0.50f, 0.10f, 1f),
                minSize: 0.032f, maxSize: 0.072f, minLife: 0.26f, maxLife: 0.58f);
        }

        public void SpawnUnblockableGlint(Vector3 pos)
        {
            Color warnCol = new Color(2.85f, 0.46f, 0.12f, 1f);
            SpawnFlipbook(flashCorePool, pos + new Vector3(0f, 0f, -0.36f), new Color(3.0f, 0.88f, 0.24f, 1f), 0.20f, 0.64f, 0.22f, Vector3.zero, randomRoll: true);
            SpawnSlashGash(pos, 14f, warnCol, 0.88f, 0.14f, 0.20f);
        }

        public void SpawnHyperArmorPulse(Vector3 torsoPos)
        {
            Color warmGold = new Color(2.45f, 1.85f, 0.78f, 1f);
            SpawnShockwaveDistortion(torsoPos, warmGold, maxScale: 0.70f, duration: 0.20f);
            SpawnFlipbook(flashCorePool, torsoPos + new Vector3(0f, 0f, -0.34f), warmGold, 0.16f, 0.48f, 0.16f, Vector3.zero, randomRoll: true);
        }

        public void SpawnKoFinisherBurst(Vector3 contactPt, Vector3 groundPos, float facing, HeroId atkHero)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(atkHero);
            SpawnInkCleaveBurst(contactPt, facing >= 0f ? -22f : 202f, scale: 2.15f, accentTint: NormalizeToUnitColor(sig));
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.38f), new Color(3.0f, 2.55f, 1.75f, 1f), 0.42f, 1.82f, 0.30f, Vector3.zero, randomRoll: true);
            SpawnSlashGash(contactPt, facing >= 0f ? -24f : 204f, sig, 2.15f, 0.28f, 0.32f);
            SpawnSlashGash(contactPt, facing >= 0f ? 26f : 154f, new Color(2.8f, 2.2f, 1.25f, 1f), 1.80f, 0.24f, 0.30f);
            SpawnShockwaveDistortion(contactPt, sig, maxScale: 1.65f, duration: 0.42f);
            EmitDirectionalSparks(contactPt, new Vector3(facing, 0.35f, 0f), radial: false, count: 72, minSpeed: 6.4f, maxSpeed: 15.8f,
                colA: new Color(1.0f, 0.94f, 0.72f, 1f), colB: NormalizeToUnitColor(sig),
                minSize: 0.034f, maxSize: 0.078f, minLife: 0.30f, maxLife: 0.65f);
            SpawnShadowSmokePlume(contactPt, sig, smokeCount: 10, emberCount: 16, spreadRadius: 0.80f);
            SpawnGroundCraterDecal(groundPos, 2.15f, 14.0f);
            SpawnStoneDebris(groundPos, facing, 14, 1.25f);
            SpawnGroundFissure(groundPos, facing, sig, scale: 1.48f, duration: 1.9f);
        }

        public void SpawnAmbientHeroAuraTick(Vector3 center, HeroId hero, bool isBeastForm)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            if (isBeastForm)
            {
                SpawnShadowSmokePlume(center, new Color(1.55f, 0.42f, 2.45f, 1f), smokeCount: 2, emberCount: 4, spreadRadius: 0.45f);
                SpawnRisingMotes(center, new Color(1.65f, 0.55f, 2.65f, 1f), count: 3, spreadRadius: 0.40f, sizeScale: 0.85f);
            }
            else if (hero == HeroId.SunDeng)
            {
                // Rising golden spirit motes (NEVER downward welding sparks to his shoes!)
                SpawnRisingMotes(center, new Color(2.65f, 1.95f, 0.45f, 1f), count: 4, spreadRadius: 0.42f, sizeScale: 0.92f);
            }
            else
            {
                SpawnShadowSmokePlume(center, sig, smokeCount: 2, emberCount: 3, spreadRadius: 0.40f);
            }
        }

        public void SpawnLifestealMotes(Vector3 fromPos, Vector3 toPos, Color hdrColor)
        {
            Vector3 mid = Vector3.Lerp(fromPos, toPos, 0.45f);
            SpawnRisingMotes(mid, hdrColor, count: 7, spreadRadius: 0.34f, sizeScale: 1.0f);
            EmitDirectionalSparks(fromPos, (toPos - fromPos).normalized + Vector3.up * 0.25f, radial: false, count: 10,
                minSpeed: 3.4f, maxSpeed: 6.8f, colA: new Color(0.55f, 1.0f, 0.68f, 1f), colB: new Color(0.22f, 0.92f, 0.48f, 1f),
                minSize: 0.022f, maxSize: 0.042f, minLife: 0.24f, maxLife: 0.42f);
        }

        // ── 四极武道 · 四角色专属高品级打击与招式特效 ──────────────────────────────
        // Wu's edge takes one flash and one streak from the existing pools. Both
        // stay at the resolved contact, even when the camera or fighter switches sides.
        public void SpawnWuContact(Vector3 point, Vector3 normal, float edgeAngle, float weight,
            bool blocked, bool armored, bool shadow, bool finish)
        {
            float w = Mathf.Clamp01(weight);
            var steel = new Color(1.45f, 2.1f, 2.6f, 1f);
            var jade = new Color(0.42f, 2.55f, 1.62f, 1f);
            var warm = new Color(2.70f, 1.58f, 0.52f, 1f);
            Color tint = blocked ? steel : shadow ? jade : warm;
            Color core = Color.Lerp(new Color(2.6f, 2.48f, 2.16f, 1f), tint, 0.42f);
            float size = blocked ? 0.32f : Mathf.Lerp(0.36f, 0.86f, w);
            SpawnFlipbook(flashCorePool, point + Vector3.back * 0.34f, core,
                size * 0.26f, size, 0.105f + 0.065f * w, Vector3.zero, randomRoll: true);

            // Armor sheds small reflected chips. Soft targets get a short, dimmer spray.
            Vector3 spray = normal + new Vector3(0f, 0.32f, -0.18f);
            if (spray.x * spray.x + spray.z * spray.z < 0.001f) spray.z = -0.1f;
            int chips = blocked ? 9 : Mathf.RoundToInt(Mathf.Lerp(5f, 16f, w)) + (armored ? 4 : 0);
            EmitDirectionalSparks(point, spray, false, chips, 2.8f, 5.2f + 3.6f * w,
                armored ? new Color(0.95f, 0.97f, 1f, 1f) : new Color(1f, 0.92f, 0.69f, 1f),
                NormalizeToUnitColor(tint), 0.016f, 0.028f + 0.018f * w, 0.105f, 0.21f + 0.11f * w);
            if (blocked) return;

            SpawnSlashGash(point, edgeAngle, core, 0.55f + 0.87f * w, 0.09f + 0.07f * w, 0.12f + 0.075f * w);
            if (finish && (shadow || w > 0.62f))
                SpawnShockwaveDistortion(point, tint, 0.58f + 0.65f * w, 0.018f + 0.018f * w, 0.18f);
        }

        public void SpawnIaidoSakuraFlash(Vector3 hiltPos, Vector3 slashPt, float facing)
        {
            Color silverWhite = new Color(2.90f, 2.75f, 2.55f, 1f);
            Color crimsonInk = new Color(2.60f, 0.22f, 0.16f, 1f);
            SpawnUnblockableGlint(hiltPos);
            SpawnInkCleaveBurst(slashPt, facing >= 0f ? -18f : 198f, scale: 1.72f, accentTint: new Color(0.88f, 0.16f, 0.14f, 1f));
            SpawnSlashGash(slashPt, facing >= 0f ? -16f : 196f, silverWhite, length: 1.75f, width: 0.20f, duration: 0.24f);
            EmitDirectionalSparks(slashPt, new Vector3(facing, 0.22f, 0f), radial: false, count: 24,
                minSpeed: 4.5f, maxSpeed: 10.5f, colA: new Color(1.0f, 0.82f, 0.86f, 1f), colB: NormalizeToUnitColor(crimsonInk),
                minSize: 0.026f, maxSize: 0.062f, minLife: 0.26f, maxLife: 0.56f);
        }

        public void SpawnShieldBashBurst(Vector3 shieldPos, float facing, bool guardImpactOnly = false)
        {
            Color ironGold = new Color(2.75f, 1.85f, 0.52f, 1f);
            SpawnStateRing(shieldPos, ironGold, startScale: 0.20f, endScale: guardImpactOnly ? 0.92f : 1.38f, duration: guardImpactOnly ? 0.18f : 0.28f);
            SpawnShockwaveDistortion(shieldPos, ironGold, maxScale: guardImpactOnly ? 0.78f : 1.28f, strength: guardImpactOnly ? 0.028f : 0.044f, duration: 0.22f);
            EmitDirectionalSparks(shieldPos, new Vector3(facing, 0.18f, 0f), radial: guardImpactOnly, count: guardImpactOnly ? 16 : 34,
                minSpeed: 4.0f, maxSpeed: guardImpactOnly ? 8.5f : 13.0f,
                colA: new Color(1.0f, 0.92f, 0.62f, 1f), colB: new Color(0.95f, 0.44f, 0.16f, 1f),
                minSize: 0.024f, maxSize: 0.058f, minLife: 0.20f, maxLife: 0.44f);
            if (!guardImpactOnly)
            {
                Vector3 groundPos = new Vector3(shieldPos.x, 0f, 0f);
                SpawnGroundImpactDust(groundPos, new Color(0.95f, 0.68f, 0.28f, 1f), scale: 1.15f, spawnCrater: false);
            }
        }

        public void SpawnQigongPalmBurst(Vector3 strikePos, float facing, bool heavy = false)
        {
            Color goldenEmber = new Color(2.85f, 1.65f, 0.32f, 1f);
            Color crimsonCore = new Color(2.55f, 0.48f, 0.18f, 1f);
            SpawnStateRing(strikePos, goldenEmber, startScale: 0.16f, endScale: heavy ? 1.48f : 0.96f, duration: heavy ? 0.28f : 0.20f);
            SpawnShockwaveDistortion(strikePos, crimsonCore, maxScale: heavy ? 1.35f : 0.88f, strength: heavy ? 0.042f : 0.028f, duration: 0.22f);
            SpawnRisingMotes(strikePos, goldenEmber, count: heavy ? 14 : 7, spreadRadius: 0.44f, sizeScale: heavy ? 1.18f : 0.90f);
            EmitDirectionalSparks(strikePos, new Vector3(facing, 0.25f, 0f), radial: false, count: heavy ? 30 : 14,
                minSpeed: 4.5f, maxSpeed: heavy ? 12.2f : 8.2f,
                colA: new Color(1.0f, 0.92f, 0.48f, 1f), colB: new Color(0.95f, 0.28f, 0.12f, 1f),
                minSize: 0.022f, maxSize: 0.052f, minLife: 0.18f, maxLife: 0.42f);
        }

        public void SpawnMudraSealBurst(Vector3 pos, float facing, bool detonation)
        {
            Color shadowViolet = new Color(1.85f, 0.45f, 2.85f, 1f);
            Color talismanGold = new Color(2.70f, 1.98f, 0.56f, 1f);
            SpawnStateRing(pos, talismanGold, startScale: 0.22f, endScale: detonation ? 1.68f : 1.05f, duration: detonation ? 0.34f : 0.26f);
            SpawnStateRing(pos + new Vector3(facing * 0.08f, 0.04f, -0.08f), shadowViolet, startScale: 0.30f, endScale: detonation ? 1.92f : 1.18f, duration: detonation ? 0.38f : 0.28f);
            SpawnShockwaveDistortion(pos, shadowViolet, maxScale: detonation ? 1.55f : 0.90f, strength: detonation ? 0.048f : 0.026f, duration: 0.28f);
            SpawnRisingMotes(pos, talismanGold, count: detonation ? 16 : 8, spreadRadius: 0.52f, sizeScale: detonation ? 1.25f : 0.92f);
            if (detonation)
            {
                SpawnInkCleaveBurst(pos, facing >= 0f ? -32f : 212f, scale: 1.85f, accentTint: new Color(0.56f, 0.22f, 0.95f, 1f));
                SpawnShadowSmokePlume(pos, shadowViolet, smokeCount: 8, emberCount: 14, spreadRadius: 0.68f);
            }
        }

        private void EmitDirectionalSparks(
            Vector3 pos, Vector3 biasDir, bool radial, int count,
            float minSpeed, float maxSpeed, Color colA, Color colB,
            float minSize = 0.024f, float maxSize = 0.056f,
            float minLife = 0.22f, float maxLife = 0.46f)
        {
            if (gpuSparkSystem == null || count <= 0) return;
            gpuSparkSystem.transform.position = pos + new Vector3(0f, 0f, -0.34f);
            var shape = gpuSparkSystem.shape;
            shape.enabled = true;
            if (!radial && biasDir.sqrMagnitude > 0.01f)
            {
                gpuSparkSystem.transform.rotation = Quaternion.LookRotation(biasDir.normalized, Vector3.up);
                shape.shapeType = ParticleSystemShapeType.Cone;
                shape.angle = 34f;
                shape.radius = 0.04f;
                shape.scale = Vector3.one;
            }
            else
            {
                gpuSparkSystem.transform.rotation = Quaternion.LookRotation(new Vector3(0f, 1f, 0.01f), Vector3.forward);
                shape.shapeType = ParticleSystemShapeType.Cone;
                shape.angle = 78f;
                shape.radius = 0.05f;
                shape.scale = Vector3.one;
            }
            var main = gpuSparkSystem.main;
            main.startSpeed = new ParticleSystem.MinMaxCurve(minSpeed, maxSpeed);
            main.startSize = new ParticleSystem.MinMaxCurve(minSize, maxSize);
            main.startLifetime = new ParticleSystem.MinMaxCurve(minLife, maxLife);
            main.startColor = new ParticleSystem.MinMaxGradient(colA, colB);
            gpuSparkSystem.Emit(count);
        }

        public void StepUnscaled(float unscaledDt, Camera cam)
        {
            StepCombatVFX(unscaledDt, cam, hitStopFrozen: false, ultTimeFrozen: false);
        }

        /// <summary>
        /// Hit-stop bloom-then-freeze synchronizer:
        /// - During `hitStopFrozen`, newly spawned impact silhouettes bloom for 2 frames (0.033s) then LOCK at peak readability
        ///   and pause GPU sparks until hit-stop ends so sparks explode outward simultaneously with knockback!
        /// - During `ultTimeFrozen`, Ultimate super-flash pillars/lightning advance smoothly at 0.38x so they peak as freeze releases!
        /// </summary>
        public void StepCombatVFX(float unscaledDt, Camera cam, bool hitStopFrozen, bool ultTimeFrozen,
            bool deferCourtPose = false)
        {
            if (!courtPaused)
            {
                courtDelta = ultTimeFrozen ? 0f : unscaledDt;
                courtCamera = cam;
                courtStop = hitStopFrozen;
                courtPending = true;
                // In a deterministic editor capture both poses have already
                // been evaluated explicitly and no player loop follows.
                if (!deferCourtPose && !Application.isPlaying) LateUpdate();
            }
            if (hitStopFrozen)
            {
                hitStopBloomTimer += unscaledDt;
                if (Application.isPlaying && !sparksPausedForHitStop && hitStopBloomTimer >= 0.034f)
                {
                    sparksPausedForHitStop = true;
                    if (gpuSparkSystem != null) gpuSparkSystem.Pause(true);
                }
            }
            else
            {
                hitStopBloomTimer = 0f;
                if (sparksPausedForHitStop)
                {
                    sparksPausedForHitStop = false;
                    if (Application.isPlaying && gpuSparkSystem != null) gpuSparkSystem.Play(true);
                }
            }

            StepList(slashPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(slashGashPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(inkCleavePool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(shockRingPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(flashCorePool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(ringPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(inkPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(lightningPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(cloudPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(beamPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(fissurePool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepList(groundDecalPool, unscaledDt, cam, hitStopFrozen, ultTimeFrozen);
            StepDebris(hitStopFrozen ? 0f : (ultTimeFrozen ? unscaledDt * 0.25f : unscaledDt));
            StepShieldShards(hitStopFrozen ? 0f : (ultTimeFrozen ? unscaledDt * 0.30f : unscaledDt));
            StepAfterimages(hitStopFrozen ? 0f : (ultTimeFrozen ? unscaledDt * 0.35f : unscaledDt));

            if (!Application.isPlaying)
            {
                float pDt = (hitStopFrozen && hitStopBloomTimer >= 0.034f) ? 0f : unscaledDt;
                if (gpuSparkSystem != null && pDt > 0f) gpuSparkSystem.Simulate(pDt, true, false, false);
                if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Simulate(unscaledDt, true, false, false);
                if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Simulate(unscaledDt, true, false, false);
                if (gpuDustSystem != null) gpuDustSystem.Simulate(unscaledDt, true, false, false);
                if (gpuRisingMotesSystem != null) gpuRisingMotesSystem.Simulate(unscaledDt, true, false, false);
            }
        }

        private void StepDebris(float dt)
        {
            if (dt <= 0f) return;
            for (int i = 0; i < debrisPool.Count; i++)
            {
                var chip = debrisPool[i];
                if (!chip.active) continue;
                chip.age += dt;
                if (chip.age >= chip.duration)
                {
                    chip.active = false;
                    chip.go.SetActive(false);
                    continue;
                }
                chip.vel.y -= 26.0f * dt;
                Vector3 pos = chip.go.transform.position + chip.vel * dt;
                if (pos.y < 0.03f)
                {
                    pos.y = 0.03f;
                    chip.vel.y = Mathf.Abs(chip.vel.y) * 0.36f;
                    chip.vel.x *= 0.62f;
                    chip.vel.z *= 0.62f;
                }
                chip.go.transform.position = pos;
                chip.go.transform.Rotate(chip.angVel * dt, Space.Self);
                float t = chip.age / Mathf.Max(0.05f, chip.duration);
                float shrink = t > 0.68f ? Mathf.Clamp01(1f - (t - 0.68f) / 0.32f) : 1f;
                chip.go.transform.localScale = Vector3.one * (chip.baseScale * shrink);
            }
        }

        private void StepShieldShards(float dt)
        {
            if (dt <= 0f || ActiveShieldShardCount == 0) return;
            int alive = 0;
            for (int i = 0; i < shieldShardPool.Count; i++)
            {
                var shard = shieldShardPool[i];
                if (!shard.active) continue;
                shard.age += dt;
                if (shard.age >= shard.duration)
                {
                    shard.active = false;
                    shard.go.SetActive(false);
                    continue;
                }
                shard.vel.y -= 14.5f * dt;
                Vector3 pos = shard.go.transform.position + shard.vel * dt;
                if (pos.y < 0.04f)
                {
                    pos.y = 0.04f;
                    shard.vel.y = Mathf.Abs(shard.vel.y) * 0.25f;
                    shard.vel.x *= 0.72f;
                }
                shard.go.transform.position = pos;
                shard.go.transform.Rotate(shard.angVel * dt, Space.Self);
                float t = shard.age / Mathf.Max(0.05f, shard.duration);
                float shrink = t > 0.55f ? Mathf.Clamp01(1f - (t - 0.55f) / 0.45f) : 1f;
                shard.go.transform.localScale = Vector3.one * (shard.baseScale * shrink);
                alive++;
            }
            ActiveShieldShardCount = alive;
        }

        private void StepList(List<ActiveInstance> list, float dt, Camera cam, bool hitStopFrozen, bool ultTimeFrozen)
        {
            for (int i = 0; i < list.Count; i++)
            {
                var inst = list[i];
                if (!inst.active) continue;

                float effDt = dt;
                if (hitStopFrozen && inst.freezeDuringHitStop && inst.age >= 0.033f)
                {
                    effDt = 0f;
                }
                else if (ultTimeFrozen && inst.slowDuringUltFreeze)
                {
                    effDt = dt * 0.38f;
                }

                inst.age += effDt;
                if (inst.age >= inst.duration)
                {
                    inst.active = false;
                    inst.go.SetActive(false);
                    continue;
                }
                float t = Mathf.Clamp01(inst.age / Mathf.Max(0.01f, inst.duration));
                float sc = Mathf.Lerp(inst.startScale, inst.endScale, 1f - Mathf.Pow(1f - t, 2f));
                inst.go.transform.localScale = inst.useNonUniformScale ? (inst.nonUniformScale * sc) : (Vector3.one * sc);
                if (effDt > 0f && inst.velocity.sqrMagnitude > 0.0001f)
                {
                    inst.go.transform.position += inst.velocity * effDt;
                }
                if (inst.faceCamera && cam != null)
                {
                    Quaternion camRot = Quaternion.LookRotation(cam.transform.forward, cam.transform.up);
                    inst.go.transform.rotation = Mathf.Abs(inst.rollDeg) > 0.01f
                        ? camRot * Quaternion.Euler(0f, 0f, inst.rollDeg)
                        : camRot;
                }
                if (inst.isLightning && lightningBoltMeshes != null && lightningBoltMeshes.Length > 1)
                {
                    int bucket = Mathf.FloorToInt(inst.age / 0.030f);
                    if (bucket != inst.lightningFrame && inst.filter != null)
                    {
                        inst.lightningFrame = bucket;
                        inst.filter.sharedMesh = lightningBoltMeshes[(bucket + i) % lightningBoltMeshes.Length];
                    }
                }
                if (inst.fadeAlpha)
                {
                    // Persistent ground decals hold strong for 70% of lifetime, then fade smoothly!
                    float a = (list == groundDecalPool)
                        ? (t < 0.70f ? 1f : Mathf.Clamp01(1f - (t - 0.70f) / 0.30f))
                        : Mathf.Clamp01(1f - t * t);
                    Color c = inst.baseTint;
                    c.a *= a;
                    inst.mpb.SetVector(TintProp, ToLinearHdrVec(c));
                }
                inst.mpb.SetFloat(ProgressProp, t);
                inst.renderer.SetPropertyBlock(inst.mpb);
            }
        }

        private void SpawnFlipbook(List<ActiveInstance> pool, Vector3 pos, Color hdrTint,
            float startScale, float endScale, float duration, Vector3 velocity, bool randomRoll = false)
        {
            var inst = Acquire(pool);
            if (inst == null) return;
            inst.go.transform.position = pos;
            inst.useNonUniformScale = false;
            inst.startScale = startScale;
            inst.endScale = endScale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = true;
            inst.rollDeg = randomRoll ? (NextPseudoRandom01() * 360f) : 0f;
            inst.fadeAlpha = (pool == ringPool || pool == flashCorePool);
            inst.baseTint = hdrTint;
            inst.velocity = velocity;
            inst.mpb.SetVector(TintProp, ToLinearHdrVec(hdrTint));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        private static ActiveInstance Acquire(List<ActiveInstance> pool)
        {
            ActiveInstance oldest = null;
            for (int i = 0; i < pool.Count; i++)
            {
                if (!pool[i].active) return pool[i];
                if (oldest == null || pool[i].age > oldest.age) oldest = pool[i];
            }
            return oldest;
        }

        private static Shader FindShaderSafe(string primary, bool preferLit = false)
        {
            Shader sh = Shader.Find(primary);
            if (sh != null) return sh;
            if (preferLit)
            {
                return Shader.Find("BladeRift/URP/SF4_HeroPBR")
                    ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                    ?? Shader.Find("Universal Render Pipeline/Lit")
                    ?? Shader.Find("Universal Render Pipeline/Unlit");
            }
            return Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Unlit");
        }

        private static Material MakeMaterial(string shaderName, string texProp, Texture2D tex)
        {
            var shader = FindShaderSafe(shaderName);
            var mat = new Material(shader);
            if (tex != null && mat.HasProperty(texProp)) mat.SetTexture(texProp, tex);
            return mat;
        }

        private static Material MakeFlipbookMaterial(Texture2D atlas, bool additive)
        {
            var shader = FindShaderSafe("BladeRift/URP/SF4_FlipbookVFX");
            var mat = new Material(shader);
            if (atlas != null && mat.HasProperty("_MainTex")) mat.SetTexture("_MainTex", atlas);
            if (mat.HasProperty("_Grid")) mat.SetVector("_Grid", new Vector4(8f, 8f, 0f, 0f));
            if (mat.HasProperty("_SrcBlend")) mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (mat.HasProperty("_DstBlend")) mat.SetFloat("_DstBlend", (float)(additive ? BlendMode.One : BlendMode.OneMinusSrcAlpha));
            return mat;
        }

        private static Material MakeSingleFrameParticleMat(Texture2D tex, bool additive)
        {
            var shader = FindShaderSafe("BladeRift/URP/SF4_FlipbookVFX");
            var mat = new Material(shader);
            if (tex != null && mat.HasProperty("_MainTex")) mat.SetTexture("_MainTex", tex);
            if (mat.HasProperty("_Grid")) mat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            if (mat.HasProperty("_Progress")) mat.SetFloat("_Progress", 0f);
            if (mat.HasProperty("_Tint")) mat.SetColor("_Tint", Color.white);
            if (mat.HasProperty("_SoftFade")) mat.SetFloat("_SoftFade", 0.14f);
            if (mat.HasProperty("_SrcBlend")) mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (mat.HasProperty("_DstBlend")) mat.SetFloat("_DstBlend", (float)(additive ? BlendMode.One : BlendMode.OneMinusSrcAlpha));
            return mat;
        }

        private static Texture2D BuildSparkStreakTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float dy = (y + 0.5f) / size * 2f - 1f;
                for (int x = 0; x < size; x++)
                {
                    float dx = (x + 0.5f) / size * 2f - 1f;
                    float dist = Mathf.Sqrt(dx * dx + dy * dy * 4.8f);
                    float a = Mathf.Pow(Mathf.Clamp01(1f - dist), 1.9f);
                    cols[y * size + x] = new Color(1f, 0.98f, 0.92f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static Texture2D BuildFallbackSmokeTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float dy = (y + 0.5f) / size * 2f - 1f;
                for (int x = 0; x < size; x++)
                {
                    float dx = (x + 0.5f) / size * 2f - 1f;
                    float r = Mathf.Sqrt(dx * dx + dy * dy);
                    float a = Mathf.Clamp01(1f - r);
                    a = a * a * (3f - 2f * a);
                    cols[y * size + x] = new Color(0.85f, 0.85f, 0.88f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static Texture2D BuildSteelClashGlintTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float dy = (y + 0.5f) / size * 2f - 1f;
                for (int x = 0; x < size; x++)
                {
                    float dx = (x + 0.5f) / size * 2f - 1f;
                    float r = Mathf.Sqrt(dx * dx + dy * dy);
                    float core = Mathf.Exp(-r * r * 16.0f);
                    float horizSpike = Mathf.Exp(-Mathf.Abs(dy) * 12.0f) * Mathf.Clamp01(1f - Mathf.Abs(dx));
                    float vertSpike = Mathf.Exp(-Mathf.Abs(dx) * 14.0f) * Mathf.Clamp01(1f - Mathf.Abs(dy)) * 0.65f;
                    float a = Mathf.Clamp01(core + (horizSpike + vertSpike) * 0.72f) * Mathf.Clamp01((1f - r) * 2.5f);
                    cols[y * size + x] = new Color(1f, 0.96f, 0.88f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static Texture2D BuildOrganicShockRingTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float dy = (y + 0.5f) / size * 2f - 1f;
                for (int x = 0; x < size; x++)
                {
                    float dx = (x + 0.5f) / size * 2f - 1f;
                    float r = Mathf.Sqrt(dx * dx + dy * dy);
                    float ang = Mathf.Atan2(dy, dx);
                    float breakup = 0.45f + 0.55f * Mathf.Abs(Mathf.Sin(ang * 7f + 0.8f) * Mathf.Cos(ang * 4f - 0.3f));
                    float band = Mathf.Exp(-Mathf.Pow((r - 0.76f) / 0.085f, 2f)) * breakup;
                    float rays = Mathf.Exp(-Mathf.Pow((r - 0.58f) / 0.16f, 2f)) * Mathf.Pow(Mathf.Abs(Mathf.Sin(ang * 13f)), 3f) * 0.55f;
                    float edgeClip = Mathf.Clamp01((0.99f - r) * 8.0f);
                    float a = Mathf.Clamp01((band + rays) * edgeClip);
                    cols[y * size + x] = new Color(1f, 0.98f, 0.94f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static float SmoothRange(float edge0, float edge1, float x)
        {
            float t = Mathf.Clamp01((x - edge0) / (edge1 - edge0));
            return t * t * (3f - 2f * t);
        }

        private static Texture2D BuildLightningCoreTexture(int size)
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
                float endFade = SmoothRange(0.0f, 0.05f, v) * SmoothRange(1.0f, 0.92f, v);
                for (int x = 0; x < size; x++)
                {
                    float u = (x + 0.5f) / size * 2f - 1f;
                    // Razor-bright thin ionized plasma filament inside soft atmospheric halo (NEVER blocky neon tape!)
                    float core = Mathf.Exp(-u * u * 26.0f);
                    float midGlow = Mathf.Exp(-u * u * 6.5f) * 0.42f;
                    float outerIon = Mathf.Exp(-u * u * 1.9f) * 0.16f;
                    float a = Mathf.Clamp01((core + midGlow + outerIon) * endFade);
                    cols[y * size + x] = new Color(1f, 1f, 1f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        /// <summary>
        /// High-resolution 32-segment recursive midpoint-displaced fractal lightning bolt with delicate primary & secondary forks,
        /// razor-thin plasma core (0.0055m) and ionized atmospheric halo (0.017m) — eliminates thick MS-Paint zigzag sticks!
        /// </summary>
        private static Mesh BuildFractalLightningMesh(int seed)
        {
            var rng = new System.Random(seed);
            var verts = new List<Vector3>(960);
            var uvs = new List<Vector2>(960);
            var colors = new List<Color>(960);
            var tris = new List<int>(1800);

            List<Vector3> SubdivideFractal(Vector3 a, Vector3 b, int depth, float maxDisp)
            {
                var pts = new List<Vector3>(33) { a, b };
                float disp = maxDisp;
                for (int d = 0; d < depth; d++)
                {
                    var next = new List<Vector3>(pts.Count * 2);
                    for (int i = 0; i < pts.Count - 1; i++)
                    {
                        Vector3 p0 = pts[i];
                        Vector3 p1 = pts[i + 1];
                        Vector3 seg = p1 - p0;
                        Vector3 perp = new Vector3(-seg.y, seg.x, 0f).normalized;
                        float jitter = ((float)rng.NextDouble() * 2f - 1f) * disp;
                        float zJit = ((float)rng.NextDouble() * 2f - 1f) * disp * 0.25f;
                        next.Add(p0);
                        next.Add((p0 + p1) * 0.5f + perp * jitter + new Vector3(0f, 0f, zJit));
                    }
                    next.Add(pts[pts.Count - 1]);
                    pts = next;
                    disp *= 0.54f;
                }
                return pts;
            }

            void AddBoltChain(List<Vector3> pts, float baseHalfWidth, float endTaper, float zOffset, Color vCol)
            {
                if (pts.Count < 2) return;
                int startVert = verts.Count;
                for (int i = 0; i < pts.Count; i++)
                {
                    float t = (float)i / (pts.Count - 1);
                    Vector3 tangent = (i == 0)
                        ? (pts[1] - pts[0])
                        : (i == pts.Count - 1 ? (pts[i] - pts[i - 1]) : (pts[i + 1] - pts[i - 1]));
                    tangent.z = 0f;
                    if (tangent.sqrMagnitude < 1e-6f) tangent = Vector3.up;
                    tangent.Normalize();
                    Vector3 perp = new Vector3(-tangent.y, tangent.x, 0f);
                    float taper = Mathf.Lerp(1.0f, endTaper, t);
                    float hw = baseHalfWidth * taper;
                    Vector3 p = new Vector3(pts[i].x, pts[i].y, pts[i].z + zOffset);

                    verts.Add(p - perp * hw);
                    verts.Add(p + perp * hw);
                    uvs.Add(new Vector2(0f, t));
                    uvs.Add(new Vector2(1f, t));
                    colors.Add(vCol);
                    colors.Add(vCol);
                }
                for (int i = 0; i < pts.Count - 1; i++)
                {
                    int a = startVert + i * 2;
                    int b = a + 1;
                    int c = a + 2;
                    int d = a + 3;
                    tris.Add(a); tris.Add(b); tris.Add(c);
                    tris.Add(b); tris.Add(d); tris.Add(c);
                }
            }

            // 32-segment organic fractal main trunk (depth=5 -> 33 points!)
            float topX = ((float)rng.NextDouble() * 2f - 1f) * 0.06f;
            var trunk = SubdivideFractal(new Vector3(topX, 0.56f, 0f), new Vector3(0f, -0.48f, 0f), depth: 5, maxDisp: 0.085f);
            AddBoltChain(trunk, baseHalfWidth: 0.020f, endTaper: 0.35f, zOffset: 0.012f, new Color(0.85f, 0.90f, 1.0f, 0.42f));
            AddBoltChain(trunk, baseHalfWidth: 0.0058f, endTaper: 0.30f, zOffset: -0.008f, new Color(1.0f, 1.0f, 1.0f, 1.0f));

            // 7 delicate tapered primary side forks + secondary micro-twigs
            int[] forkNodes = { 4, 8, 12, 16, 20, 24, 27 };
            for (int fi = 0; fi < forkNodes.Length; fi++)
            {
                Vector3 origin = trunk[forkNodes[fi]];
                float side = (fi % 2 == 0) ? 1f : -1f;
                float forkLen = 0.14f + (float)rng.NextDouble() * 0.16f;
                Vector3 tip = origin + new Vector3(side * (0.09f + (float)rng.NextDouble() * 0.13f), -forkLen, 0f);
                var fork = SubdivideFractal(origin, tip, depth: 3, maxDisp: 0.028f);
                AddBoltChain(fork, baseHalfWidth: 0.010f, endTaper: 0.12f, zOffset: 0.010f, new Color(0.85f, 0.90f, 1.0f, 0.34f));
                AddBoltChain(fork, baseHalfWidth: 0.0032f, endTaper: 0.10f, zOffset: -0.006f, new Color(1.0f, 1.0f, 1.0f, 0.88f));

                if (fi % 2 == 1 && fork.Count > 4)
                {
                    Vector3 subStart = fork[fork.Count / 2];
                    Vector3 subTip = subStart + new Vector3(side * 0.07f, -0.08f, 0f);
                    var twig = SubdivideFractal(subStart, subTip, depth: 2, maxDisp: 0.014f);
                    AddBoltChain(twig, baseHalfWidth: 0.0024f, endTaper: 0.08f, zOffset: -0.005f, new Color(0.95f, 0.96f, 1.0f, 0.72f));
                }
            }

            var m = new Mesh { name = $"SF4_FractalLightning_{seed}" };
            m.SetVertices(verts);
            m.SetUVs(0, uvs);
            m.SetColors(colors);
            m.SetTriangles(tris, 0);
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildRockChipMesh()
        {
            // Sharp faceted 6-vertex angular basalt chip for 3D ground impact debris
            var m = new Mesh { name = "SF4_StoneDebrisChip" };
            m.vertices = new[]
            {
                new Vector3( 0.00f,  0.58f,  0.00f),
                new Vector3(-0.52f,  0.04f, -0.34f),
                new Vector3( 0.48f, -0.06f, -0.38f),
                new Vector3( 0.36f,  0.10f,  0.48f),
                new Vector3(-0.42f, -0.08f,  0.44f),
                new Vector3( 0.02f, -0.52f,  0.02f)
            };
            m.triangles = new[]
            {
                0, 2, 1,  0, 3, 2,  0, 4, 3,  0, 1, 4,
                5, 1, 2,  5, 2, 3,  5, 3, 4,  5, 4, 1
            };
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildShieldShardMesh()
        {
            // Sharp elongated hexagonal crystal diamond shard (thin faceted glass-shield splinter)
            var m = new Mesh { name = "SF4_GuardBreakShard" };
            m.vertices = new[]
            {
                new Vector3( 0.00f,  0.95f,  0.00f),
                new Vector3(-0.48f,  0.14f, -0.14f),
                new Vector3( 0.52f,  0.08f, -0.12f),
                new Vector3( 0.34f, -0.10f,  0.16f),
                new Vector3(-0.38f, -0.14f,  0.15f),
                new Vector3( 0.04f, -0.82f,  0.00f)
            };
            m.uv = new[]
            {
                new Vector2(0.5f, 1.0f),
                new Vector2(0.0f, 0.55f),
                new Vector2(1.0f, 0.55f),
                new Vector2(0.85f, 0.45f),
                new Vector2(0.15f, 0.45f),
                new Vector2(0.5f, 0.0f)
            };
            m.triangles = new[]
            {
                0, 2, 1,  0, 3, 2,  0, 4, 3,  0, 1, 4,
                5, 1, 2,  5, 2, 3,  5, 3, 4,  5, 4, 1
            };
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        /// <summary>
        /// 16-segment curved claw-slash crescent ribbon tapering smoothly to exact 0.00 needle points at BOTH ends.
        /// Clamps sin(t*PI) >= 0 so t=1 NEVER triggers Mathf.Pow(-8.7e-8, 0.72) -> NaN frustum-cull bounds!
        /// U maps cleanly across the active luminous band [0.43..0.57] of `vfx_spark_streak.png`; V maps trailing tail -> blazing tip!
        /// </summary>
        private static Mesh BuildCurvedClawArcMesh()
        {
            const int segs = 16;
            const float halfSweepRad = 38f * Mathf.Deg2Rad;
            const float radius = 0.812f; // sin(38 deg) * 0.812 = 0.500 -> exact 1.00m span, 0.172m bold crescent arch!
            float baseCenterY = -radius * Mathf.Cos(halfSweepRad);

            var verts = new Vector3[(segs + 1) * 2];
            var uvs = new Vector2[(segs + 1) * 2];
            var colors = new Color[(segs + 1) * 2];
            var tris = new int[segs * 6];

            for (int i = 0; i <= segs; i++)
            {
                float t = (float)i / segs;
                float ang = Mathf.Lerp(-halfSweepRad, halfSweepRad, t);
                float sx = Mathf.Sin(ang);
                float cy = Mathf.Cos(ang);
                Vector3 center = new Vector3(sx * radius, baseCenterY + cy * radius, 0f);
                Vector3 radialOut = new Vector3(sx, cy, 0f);
                // Safe non-negative base (Mathf.Sin(Mathf.PI) is -8.74e-8 in float32!) -> ZERO NaN bounds ever!
                float sinT = Mathf.Max(0f, Mathf.Sin(t * Mathf.PI));
                float halfW = 0.095f * Mathf.Pow(sinT, 0.72f);

                verts[i * 2] = center - radialOut * halfW;
                verts[i * 2 + 1] = center + radialOut * halfW;
                float v = Mathf.Lerp(0.20f, 0.95f, t);
                uvs[i * 2] = new Vector2(0.43f, v);
                uvs[i * 2 + 1] = new Vector2(0.57f, v);
                colors[i * 2] = Color.white;
                colors[i * 2 + 1] = Color.white;

                if (i < segs)
                {
                    int ti = i * 6;
                    int a = i * 2;
                    tris[ti] = a;
                    tris[ti + 1] = a + 1;
                    tris[ti + 2] = a + 2;
                    tris[ti + 3] = a + 1;
                    tris[ti + 4] = a + 3;
                    tris[ti + 5] = a + 2;
                }
            }

            var m = new Mesh { name = "SF4_CurvedClawArc" };
            m.vertices = verts;
            m.uv = uvs;
            m.colors = colors;
            m.triangles = tris;
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }

        private static Mesh BuildFallbackQuad()
        {
            var m = new Mesh { name = "SF4_Quad" };
            m.vertices = new[]
            {
                new Vector3(-0.5f, -0.5f, 0f),
                new Vector3( 0.5f, -0.5f, 0f),
                new Vector3( 0.5f,  0.5f, 0f),
                new Vector3(-0.5f,  0.5f, 0f)
            };
            m.uv = new[] { Vector2.zero, Vector2.right, Vector2.one, Vector2.up };
            m.triangles = new[] { 0, 2, 1, 0, 3, 2 };
            m.RecalculateNormals();
            return m;
        }

        public void ClearAll()
        {
            courtPending = false;
            courtSparks?.Clear();
            hitStopBloomTimer = 0f;
            sparksPausedForHitStop = false;
            DeactivatePool(slashPool);
            DeactivatePool(slashGashPool);
            DeactivatePool(inkCleavePool);
            DeactivatePool(shockRingPool);
            DeactivatePool(flashCorePool);
            DeactivatePool(ringPool);
            DeactivatePool(inkPool);
            DeactivatePool(lightningPool);
            DeactivatePool(cloudPool);
            DeactivatePool(beamPool);
            DeactivatePool(fissurePool);
            DeactivatePool(groundDecalPool);
            for (int i = 0; i < debrisPool.Count; i++)
            {
                debrisPool[i].active = false;
                if (debrisPool[i].go != null && debrisPool[i].go.activeSelf) debrisPool[i].go.SetActive(false);
            }
            for (int i = 0; i < shieldShardPool.Count; i++)
            {
                shieldShardPool[i].active = false;
                if (shieldShardPool[i].go != null && shieldShardPool[i].go.activeSelf) shieldShardPool[i].go.SetActive(false);
            }
            ActiveShieldShardCount = 0;
            for (int i = 0; i < afterimagePool.Count; i++)
            {
                afterimagePool[i].active = false;
                afterimagePool[i].age = 0f;
                if (afterimagePool[i].go != null && afterimagePool[i].go.activeSelf) afterimagePool[i].go.SetActive(false);
            }
            ActiveAfterimageCount = 0;
            if (gpuSparkSystem != null) gpuSparkSystem.Clear(true);
            if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Clear(true);
            if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Clear(true);
            if (gpuDustSystem != null) gpuDustSystem.Clear(true);
            if (gpuRisingMotesSystem != null) gpuRisingMotesSystem.Clear(true);
        }

        public void SetParticlesPaused(bool paused)
        {
            courtPaused = paused;
            SetParticlePause(gpuSparkSystem, paused);
            SetParticlePause(gpuShadowSmokeSystem, paused);
            SetParticlePause(gpuShadowEmberSystem, paused);
            SetParticlePause(gpuDustSystem, paused);
            SetParticlePause(gpuRisingMotesSystem, paused);
        }

        private static void SetParticlePause(ParticleSystem ps, bool paused)
        {
            if (ps == null) return;
            if (paused) ps.Pause(true);
            else ps.Play(true);
        }

        private static void DeactivatePool(List<ActiveInstance> pool)
        {
            if (pool == null) return;
            for (int i = 0; i < pool.Count; i++)
            {
                var inst = pool[i];
                if (inst == null) continue;
                inst.active = false;
                inst.age = 0f;
                if (inst.go != null && inst.go.activeSelf) inst.go.SetActive(false);
            }
        }

        private void OnDestroy()
        {
            if (courtSparks != null)
            {
                DestroySafe(courtSparks.Mesh);
                DestroySafe(courtSparks.Material);
            }
            DestroySafe(slashMat);
            DestroySafe(slashGashMat);
            DestroySafe(inkCleaveMat);
            DestroySafe(shockRingMat);
            DestroySafe(flashCoreMat);
            DestroySafe(ringMat);
            DestroySafe(inkFlipbookMat);
            DestroySafe(lightningBoltMat);
            DestroySafe(cloudFlipbookMat);
            DestroySafe(beamMat);
            DestroySafe(fissureMat);
            DestroySafe(groundCraterMat);
            DestroySafe(debrisRockMat);
            DestroySafe(shieldShardMat);
            DestroySafe(afterimagePrewarmMat);
            for (int i = 0; i < afterimagePool.Count; i++)
            {
                DestroySafe(afterimagePool[i].mesh);
                DestroySafe(afterimagePool[i].mat);
            }
            afterimagePool.Clear();
            DestroySafe(gpuSparkMat);
            DestroySafe(gpuSmokeMat);
            DestroySafe(gpuWispMat);
            DestroySafe(gpuDustMat);
            DestroySafe(gpuMotesMat);
            DestroySafe(quadMesh);
            DestroySafe(clawArcMesh);
            DestroySafe(debrisRockMesh);
            DestroySafe(shieldShardMesh);
            if (lightningBoltMeshes != null)
            {
                for (int i = 0; i < lightningBoltMeshes.Length; i++) DestroySafe(lightningBoltMeshes[i]);
            }
            for (int i = 0; i < ownedProceduralFallbacks.Count; i++) DestroySafe(ownedProceduralFallbacks[i]);
            ownedProceduralFallbacks.Clear();
        }

        private static void DestroySafe(UnityEngine.Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Destroy(obj);
            else DestroyImmediate(obj);
        }
    }
}
