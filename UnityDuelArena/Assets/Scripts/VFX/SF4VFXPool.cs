using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Mobile-60fps, Zero-GC URP 14 VFX pool engineered for crisp Shadow Fight 4 dark-fantasy impact (ZERO plastic neon!):
    /// - Two-layer sumi-e dark ink + razor forged-steel 3D crescent slashes (`SF4_BladeSlash3D`).
    /// - Dedicated scorched-basalt & molten central-crack 3D ground fissures (`SF4_GroundFissure`).
    /// - Dedicated Fresnel-dissolved vertical plasma sky beams (`SF4_SkyBeam`).
    /// - Depth-free & CopyColor-free 3D world-space radial shockwave crest rings (`SF4_ShockwaveDistortion`).
    /// - Multi-threaded GPU particle systems (`useUnscaledTime = true`, `octaveCount = 1`, organic `T_VFX_WispySmoke`).
    /// - Dynamic multi-frame crackling fractal 3D lightning bolts + true in-frustum Metal PSO prewarm!
    /// </summary>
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
            public bool faceCamera;
            public bool active;
            public bool fadeAlpha;
            public bool isLightning;
            public int lightningFrame;
            public Color baseTint;
            public Vector3 velocity;
        }

        private Mesh crescentMesh;
        private Mesh wideArcMesh;
        private Mesh shockwaveRingMesh;
        private Mesh fissureMesh;
        private Mesh skyBeamMesh;
        private Mesh quadMesh;
        private Mesh[] lightningBoltMeshes;

        private Material slashMat;
        private Material shockRingMat;
        private Material flashCoreMat;
        private Material ringMat;
        private Material inkFlipbookMat;
        private Material lightningBoltMat;
        private Material cloudFlipbookMat;
        private Material beamMat;
        private Material fissureMat;

        private ParticleSystem gpuSparkSystem;
        private ParticleSystem gpuShadowSmokeSystem;
        private ParticleSystem gpuShadowEmberSystem;
        private Material gpuSparkMat;
        private Material gpuWispMat;
        private Material gpuSmokeMat;
        private Texture2D sparkStreakTex;
        private Texture2D wispySmokeTex;
        private Texture2D steelGlintTex;
        private Texture2D energyRingTex;
        private Texture2D lightningCoreTex;

        private readonly List<ActiveInstance> slashPool = new();
        private readonly List<ActiveInstance> shockRingPool = new();
        private readonly List<ActiveInstance> flashCorePool = new();
        private readonly List<ActiveInstance> ringPool = new();
        private readonly List<ActiveInstance> inkPool = new();
        private readonly List<ActiveInstance> lightningPool = new();
        private readonly List<ActiveInstance> cloudPool = new();
        private readonly List<ActiveInstance> beamPool = new();
        private readonly List<ActiveInstance> fissurePool = new();
        private readonly List<GameObject> prewarmDummies = new();
        private readonly List<UnityEngine.Object> ownedProceduralFallbacks = new();
        private int lightningSeedCycle;

        private static readonly int ProgressProp = Shader.PropertyToID("_Progress");
        private static readonly int CoreColorProp = Shader.PropertyToID("_CoreColor");
        private static readonly int EdgeColorProp = Shader.PropertyToID("_EdgeColor");
        private static readonly int TintProp = Shader.PropertyToID("_Tint");
        private static readonly int RingTintProp = Shader.PropertyToID("_RingTint");

        public Texture2D SharedWispySmokeTexture => wispySmokeTex;

        private T TrackFallback<T>(T obj) where T : UnityEngine.Object
        {
            if (obj != null) ownedProceduralFallbacks.Add(obj);
            return obj;
        }

        public void Initialize()
        {
            quadMesh = BuildFallbackQuad();
            crescentMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_CrescentSlash3D") ?? quadMesh;
            wideArcMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_WideHorizontalArc3D") ?? crescentMesh;
            shockwaveRingMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_ShockwaveDome3D") ?? quadMesh;
            fissureMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_GroundFissure3D") ?? quadMesh;
            skyBeamMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_SkyBeamColumn3D") ?? quadMesh;
            lightningBoltMeshes = new[]
            {
                BuildJaggedLightningMesh(17),
                BuildJaggedLightningMesh(43),
                BuildJaggedLightningMesh(89)
            };

            var slashNoise = Resources.Load<Texture2D>("VFX/Textures/T_VFX_SlashNoiseFlow");
            var inkAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_InkShadow_8x8");
            var cloudAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_GoldenCloud_8x8");
            wispySmokeTex = Resources.Load<Texture2D>("VFX/Textures/T_VFX_WispySmoke") ?? TrackFallback(BuildFallbackSmokeTexture(64));

            sparkStreakTex = BuildSparkStreakTexture(64);
            steelGlintTex = BuildSteelClashGlintTexture(64);
            energyRingTex = BuildEnergyRingTexture(128);
            lightningCoreTex = BuildLightningCoreTexture(64);

            slashMat = MakeMaterial("BladeRift/URP/SF4_BladeSlash3D", "_NoiseTex", slashNoise);
            slashMat.renderQueue = 3012;
            if (slashMat.HasProperty("_IsRibbonTrail")) slashMat.SetFloat("_IsRibbonTrail", 0f);
            shockRingMat = MakeMaterial("BladeRift/URP/SF4_ShockwaveDistortion", "_NoiseTex", slashNoise);
            shockRingMat.renderQueue = 3030;
            flashCoreMat = MakeSingleFrameParticleMat(steelGlintTex, additive: true);
            flashCoreMat.renderQueue = 3025;
            ringMat = MakeSingleFrameParticleMat(energyRingTex, additive: true);
            ringMat.renderQueue = 3025;
            inkFlipbookMat = MakeFlipbookMaterial(inkAtlas, additive: false);
            inkFlipbookMat.renderQueue = 3005;
            lightningBoltMat = MakeSingleFrameParticleMat(lightningCoreTex, additive: true);
            lightningBoltMat.renderQueue = 3025;
            cloudFlipbookMat = MakeFlipbookMaterial(cloudAtlas, additive: false);
            cloudFlipbookMat.renderQueue = 3005;
            beamMat = MakeMaterial("BladeRift/URP/SF4_SkyBeam", "_NoiseTex", slashNoise);
            beamMat.renderQueue = 3015;
            fissureMat = MakeMaterial("BladeRift/URP/SF4_GroundFissure", "_NoiseTex", slashNoise);
            fissureMat.renderQueue = 3008;

            AllocatePool(slashPool, "Slash3D", crescentMesh, slashMat, 14);
            AllocatePool(shockRingPool, "ShockwaveRing3D", shockwaveRingMesh, shockRingMat, 8);
            AllocatePool(flashCorePool, "ImpactFlashCore", quadMesh, flashCoreMat, 12);
            AllocatePool(ringPool, "EnergyRing", quadMesh, ringMat, 10);
            AllocatePool(inkPool, "InkFlipbook", quadMesh, inkFlipbookMat, 10);
            AllocatePool(lightningPool, "LightningBolt3D", lightningBoltMeshes[0], lightningBoltMat, 10, isLightning: true);
            AllocatePool(cloudPool, "CloudFlipbook", quadMesh, cloudFlipbookMat, 12);
            AllocatePool(beamPool, "SkyBeam3D", skyBeamMesh, beamMat, 4);
            AllocatePool(fissurePool, "GroundFissure3D", fissureMesh, fissureMat, 6);

            BuildGpuSparkShowerSystem();
            BuildGpuShadowAuraSystems();
            BuildPsoPrewarmDummies();
        }

        /// <summary>
        /// Places 0.018m (~6-8px, guaranteed non-culled on Metal TBDR!) quads AND 1 particle per ParticleSystem
        /// directly IN FRONT of the active camera during the prewarm gate so Apple Metal genuinely compiles
        /// every VFX MeshRenderer & ParticleSystemRenderer PSO before Round-1 Frame 0!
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
                    g.transform.position = anchor + new Vector3((i - 4) * 0.04f, -0.05f, 0f);
                    g.transform.localScale = Vector3.one * 0.018f;
                }
            }
            if (active)
            {
                PrewarmParticleSystem(gpuSparkSystem, anchor);
                PrewarmParticleSystem(gpuShadowSmokeSystem, anchor);
                PrewarmParticleSystem(gpuShadowEmberSystem, anchor);
            }
            else
            {
                if (gpuSparkSystem != null) gpuSparkSystem.Clear(true);
                if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Clear(true);
                if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Clear(true);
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
            Material[] mats =
            {
                slashMat, shockRingMat, flashCoreMat, inkFlipbookMat,
                beamMat, fissureMat, gpuSparkMat, gpuSmokeMat
            };
            for (int i = 0; i < mats.Length; i++)
            {
                if (mats[i] == null) continue;
                var go = new GameObject($"SF4_VFX_Prewarm_{i}");
                go.transform.SetParent(transform, false);
                go.AddComponent<MeshFilter>().sharedMesh = quadMesh;
                var mr = go.AddComponent<MeshRenderer>();
                mr.sharedMaterial = mats[i];
                mr.shadowCastingMode = ShadowCastingMode.Off;
                mr.receiveShadows = false;
                go.SetActive(false);
                prewarmDummies.Add(go);
            }
        }

        private void BuildGpuSparkShowerSystem()
        {
            gpuSparkMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            gpuSparkMat.renderQueue = 3025;
            // True linear HDR via SetVector (avoids Material.SetColor double-gamma 3.4 -> 14.8 FP16 Bloom blowout!)
            gpuSparkMat.SetVector(TintProp, new Vector4(3.2f, 1.55f, 0.42f, 1f));
            var go = new GameObject("SF4_GPU_SteelSparks");
            go.transform.SetParent(transform, false);
            gpuSparkSystem = go.AddComponent<ParticleSystem>();

            var main = gpuSparkSystem.main;
            main.playOnAwake = false;
            main.loop = true;
            main.useUnscaledTime = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.24f, 0.48f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(4.2f, 10.6f);
            main.startSize = new ParticleSystem.MinMaxCurve(0.024f, 0.052f);
            main.gravityModifier = 2.25f;
            main.maxParticles = 128;

            var emission = gpuSparkSystem.emission;
            emission.enabled = false;

            var shape = gpuSparkSystem.shape;
            shape.enabled = true;
            shape.shapeType = ParticleSystemShapeType.Sphere;
            shape.radius = 0.05f;

            var colOverLife = gpuSparkSystem.colorOverLifetime;
            colOverLife.enabled = true;
            var grad = new Gradient();
            grad.SetKeys(
                new[]
                {
                    new GradientColorKey(new Color(1.0f, 0.92f, 0.68f), 0f),
                    new GradientColorKey(new Color(1.0f, 0.50f, 0.12f), 0.48f),
                    new GradientColorKey(new Color(0.85f, 0.16f, 0.03f), 1f)
                },
                new[]
                {
                    new GradientAlphaKey(1f, 0f),
                    new GradientAlphaKey(0.92f, 0.58f),
                    new GradientAlphaKey(0f, 1f)
                }
            );
            colOverLife.color = new ParticleSystem.MinMaxGradient(grad);

            var psr = go.GetComponent<ParticleSystemRenderer>();
            psr.renderMode = ParticleSystemRenderMode.Stretch;
            psr.lengthScale = 2.1f;
            psr.velocityScale = 0.070f;
            psr.sharedMaterial = gpuSparkMat;
            psr.shadowCastingMode = ShadowCastingMode.Off;
            psr.receiveShadows = false;
            if (Application.isPlaying) gpuSparkSystem.Play(false);
            else gpuSparkSystem.Simulate(0f, true, true, false);
        }

        private void BuildGpuShadowAuraSystems()
        {
            // Organic multi-lobe sumi-e billowing smoke strictly sorted BEHIND slashes/sparks (queue 3005!)
            gpuSmokeMat = MakeSingleFrameParticleMat(wispySmokeTex, additive: false);
            gpuSmokeMat.renderQueue = 3005;
            gpuSmokeMat.SetVector(TintProp, new Vector4(0.10f, 0.12f, 0.18f, 0.82f));
            gpuWispMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            gpuWispMat.renderQueue = 3025;
            gpuWispMat.SetVector(TintProp, new Vector4(0.55f, 1.45f, 2.85f, 1f));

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
            smMain.startSize = new ParticleSystem.MinMaxCurve(0.42f, 0.82f);
            smMain.startRotation = new ParticleSystem.MinMaxCurve(0f, Mathf.PI * 2f);
            smMain.gravityModifier = -0.28f;
            smMain.maxParticles = 64;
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
            smSize.size = new ParticleSystem.MinMaxCurve(1f, AnimationCurve.Linear(0f, 0.65f, 1f, 1.45f));
            var smCol = gpuShadowSmokeSystem.colorOverLifetime;
            smCol.enabled = true;
            var sGrad = new Gradient();
            sGrad.SetKeys(
                new[] { new GradientColorKey(new Color(0.24f, 0.28f, 0.42f), 0f), new GradientColorKey(new Color(0.05f, 0.06f, 0.10f), 1f) },
                new[] { new GradientAlphaKey(0f, 0f), new GradientAlphaKey(0.76f, 0.22f), new GradientAlphaKey(0f, 1f) }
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
            emMain.startLifetime = new ParticleSystem.MinMaxCurve(0.40f, 0.82f);
            emMain.startSpeed = new ParticleSystem.MinMaxCurve(0.75f, 1.85f);
            emMain.startSize = new ParticleSystem.MinMaxCurve(0.028f, 0.060f);
            emMain.gravityModifier = -0.40f;
            emMain.maxParticles = 64;
            var emEm = gpuShadowEmberSystem.emission;
            emEm.enabled = false;
            var emNoise = gpuShadowEmberSystem.noise;
            emNoise.enabled = true;
            emNoise.strength = 0.95f;
            emNoise.frequency = 1.6f;
            emNoise.octaveCount = 1;
            emNoise.quality = ParticleSystemNoiseQuality.Low;
            var emR = emberGo.GetComponent<ParticleSystemRenderer>();
            emR.renderMode = ParticleSystemRenderMode.Stretch;
            emR.lengthScale = 1.35f;
            emR.velocityScale = 0.055f;
            emR.sharedMaterial = gpuWispMat;
            emR.shadowCastingMode = ShadowCastingMode.Off;
            emR.receiveShadows = false;
            if (Application.isPlaying) gpuShadowEmberSystem.Play(false);
            else gpuShadowEmberSystem.Simulate(0f, true, true, false);
        }

        private void AllocatePool(List<ActiveInstance> list, string prefix, Mesh mesh, Material mat, int count, bool isLightning = false)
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
                    isLightning = isLightning
                });
            }
        }

        private static Vector4 ToLinearHdrVec(Color c) => new Vector4(c.r, c.g, c.b, c.a);

        private static Color ClampHdrSaturation(Color c, float maxPeak = 2.25f)
        {
            float m = Mathf.Max(1f, Mathf.Max(c.r, Mathf.Max(c.g, c.b)));
            float sc = m > maxPeak ? (maxPeak / m) : 1f;
            return new Color(c.r * sc, c.g * sc, c.b * sc, c.a);
        }

        public void SpawnSlash3D(Vector3 pos, Quaternion rot, Color hdrEdge, float scale = 1.0f, float duration = 0.22f, bool wide = false, Color? coreOverride = null)
        {
            var inst = Acquire(slashPool);
            if (inst == null) return;
            if (inst.filter != null) inst.filter.sharedMesh = wide ? wideArcMesh : crescentMesh;
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.20f), rot * Quaternion.Euler(0f, 180f, 0f));
            inst.startScale = scale * 0.88f;
            inst.endScale = scale * 1.12f;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            inst.velocity = Vector3.zero;
            Color core = coreOverride.HasValue
                ? ClampHdrSaturation(coreOverride.Value, 2.50f)
                : new Color(2.25f, 2.08f, 1.78f, 1f);
            inst.mpb.SetVector(CoreColorProp, ToLinearHdrVec(core));
            inst.mpb.SetVector(EdgeColorProp, ToLinearHdrVec(ClampHdrSaturation(hdrEdge, 2.35f)));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>3D World-Space Razor Pressure-Wave Ring (depth-free & CopyColor-free — zero soap bubble!).</summary>
        public void SpawnShockwaveDistortion(Vector3 pos, Color hdrTint, float maxScale = 0.95f, float strength = 0.038f, float duration = 0.22f)
        {
            _ = strength;
            var inst = Acquire(shockRingPool);
            if (inst == null) return;
            bool groundRing = pos.y < 0.25f;
            Quaternion rot = groundRing ? Quaternion.identity : Quaternion.Euler(78f, 0f, 0f);
            Vector3 p = groundRing ? new Vector3(pos.x, 0.045f, pos.z) : (pos + new Vector3(0f, 0f, -0.14f));
            inst.go.transform.SetPositionAndRotation(p, rot);
            inst.startScale = 0.22f;
            inst.endScale = Mathf.Min(maxScale * 1.15f, 2.25f);
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(RingTintProp, ToLinearHdrVec(ClampHdrSaturation(hdrTint, 2.15f)));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        public void SpawnSparkImpact(Vector3 pos, Color hdrTint, float scale = 1.35f, float duration = 0.34f, bool heavy = false)
        {
            _ = scale;
            _ = duration;
            Vector3 burstPos = pos + new Vector3(0f, 0f, -0.34f);

            EmitDirectionalSparks(
                pos,
                Vector3.up,
                radial: true,
                count: heavy ? 28 : 14,
                minSpeed: heavy ? 4.0f : 3.0f,
                maxSpeed: heavy ? 10.2f : 7.0f,
                colA: new Color(1.0f, 0.90f, 0.62f, 1f),
                colB: new Color(1.0f, 0.44f, 0.08f, 1f),
                minSize: heavy ? 0.022f : 0.018f,
                maxSize: heavy ? 0.048f : 0.036f,
                minLife: 0.22f,
                maxLife: heavy ? 0.46f : 0.30f);

            Color coreGlow = Color.Lerp(new Color(2.8f, 1.95f, 1.05f, 1f), ClampHdrSaturation(hdrTint, 2.0f), 0.22f);
            SpawnFlipbook(flashCorePool, burstPos, coreGlow, 0.12f, heavy ? 0.28f : 0.18f, 0.13f, Vector3.zero);
            if (heavy)
            {
                SpawnShockwaveDistortion(pos, Color.Lerp(hdrTint, Color.white, 0.35f), maxScale: 0.56f, duration: 0.16f);
            }
        }

        /// <summary>Grounded impact dust ring & wispy debris cloud for knockdowns, slams & heavy landings!</summary>
        public void SpawnGroundImpactDust(Vector3 groundPos, Color accentTint, float scale = 1.25f)
        {
            _ = accentTint;
            Vector3 p = new Vector3(groundPos.x, 0.05f, groundPos.z);
            // Authentic dusty stone shock ripple (warm sandstone-ash, NEVER a glowing neon floor frisbee!)
            SpawnShockwaveDistortion(p, new Color(0.82f, 0.74f, 0.62f, 0.72f), maxScale: scale * 0.80f, duration: 0.24f);
            SpawnShadowSmokePlume(p + Vector3.up * 0.16f, new Color(0.62f, 0.54f, 0.44f, 1f), smokeCount: 12, emberCount: 6, spreadRadius: 0.52f * scale);
        }

        public void SpawnInkCloud(Vector3 pos, Color tint, float scale = 1.2f, float duration = 0.52f, Vector3 velocity = default)
        {
            SpawnShadowSmokePlume(pos, tint, smokeCount: 6, emberCount: 8, spreadRadius: 0.48f * Mathf.Clamp(scale, 0.65f, 1.6f));
            SpawnFlipbook(inkPool, pos, new Color(0.88f, 0.90f, 0.96f, 0.86f), scale * 0.65f, scale * 1.38f, duration, velocity);
        }

        public void SpawnShadowSmokePlume(Vector3 center, Color energyHdrTint, int smokeCount = 10, int emberCount = 14, float spreadRadius = 0.60f)
        {
            int cappedSmoke = Mathf.Min(smokeCount, 12);
            int cappedEmber = Mathf.Min(emberCount, 16);
            float maxC = Mathf.Max(0.01f, Mathf.Max(energyHdrTint.r, Mathf.Max(energyHdrTint.g, energyHdrTint.b)));
            Color normTint = new Color(
                Mathf.Clamp01(energyHdrTint.r / maxC),
                Mathf.Clamp01(energyHdrTint.g / maxC),
                Mathf.Clamp01(energyHdrTint.b / maxC),
                1f
            );
            float rad = Mathf.Max(0.08f, spreadRadius);
            if (gpuShadowSmokeSystem != null && cappedSmoke > 0)
            {
                // Batched single C++ Emit call (replaces 12 per-particle icalls!)
                gpuShadowSmokeSystem.transform.position = center + new Vector3(0f, 0f, -0.10f);
                var smShape = gpuShadowSmokeSystem.shape;
                smShape.enabled = true;
                smShape.shapeType = ParticleSystemShapeType.Sphere;
                smShape.radius = rad;
                smShape.scale = new Vector3(1f, 1f, 0.30f);
                var smMain = gpuShadowSmokeSystem.main;
                smMain.startColor = Color.Lerp(new Color(0.18f, 0.22f, 0.32f, 0.78f), normTint * 0.58f, 0.28f);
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
                emMain.startColor = Color.Lerp(Color.white, normTint, 0.65f);
                gpuShadowEmberSystem.Emit(cappedEmber);
            }
        }

        public void SpawnGoldenCloud(Vector3 pos, float scale = 1.45f, float duration = 0.58f, Vector3 velocity = default)
        {
            SpawnFlipbook(cloudPool, pos, new Color(1.18f, 1.08f, 0.88f, 0.92f), scale * 0.72f, scale * 1.52f, duration, velocity);
        }

        public void SpawnLightning(Vector3 pos, Color hdrTint, float heightScale = 2.4f, float duration = 0.28f)
        {
            var inst = Acquire(lightningPool);
            if (inst == null) return;
            if (inst.filter != null && lightningBoltMeshes != null && lightningBoltMeshes.Length > 0)
            {
                inst.filter.sharedMesh = lightningBoltMeshes[lightningSeedCycle++ % lightningBoltMeshes.Length];
            }
            float yawTilt = ((lightningSeedCycle % 3) - 1) * 12f;
            float rollTilt = ((lightningSeedCycle % 2) == 0 ? 1f : -1f) * 6f;
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.24f), Quaternion.Euler(0f, yawTilt, rollTilt));
            inst.startScale = heightScale * 0.96f;
            inst.endScale = heightScale;
            inst.duration = duration;
            inst.age = 0f;
            inst.lightningFrame = 0;
            inst.faceCamera = false;
            inst.fadeAlpha = true;
            inst.baseTint = ClampHdrSaturation(hdrTint * 1.35f, 2.60f);
            inst.baseTint.a = 1f;
            inst.velocity = Vector3.zero;
            inst.mpb.SetVector(TintProp, ToLinearHdrVec(inst.baseTint));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        public void SpawnUltimateSuperFlash(Vector3 casterPos, HeroId hero)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            var beam = Acquire(beamPool);
            if (beam != null)
            {
                beam.go.transform.SetPositionAndRotation(new Vector3(casterPos.x, 0.02f, casterPos.z + 0.18f), Quaternion.identity);
                beam.startScale = 0.65f;
                beam.endScale = 1.05f;
                beam.duration = 0.50f;
                beam.age = 0f;
                beam.faceCamera = false;
                beam.fadeAlpha = false;
                beam.mpb.SetVector(CoreColorProp, ToLinearHdrVec(new Color(2.15f, 2.05f, 1.95f, 1f)));
                beam.mpb.SetVector(EdgeColorProp, ToLinearHdrVec(ClampHdrSaturation(sig, 2.10f)));
                beam.mpb.SetFloat(ProgressProp, 0f);
                beam.renderer.SetPropertyBlock(beam.mpb);
                beam.go.transform.localScale = Vector3.one * beam.startScale;
                beam.go.SetActive(true);
                beam.active = true;
            }
            SpawnShockwaveDistortion(new Vector3(casterPos.x, 0.06f, casterPos.z), sig, maxScale: 1.05f, duration: 0.28f);
            SpawnSparkImpact(casterPos + Vector3.up * 1.14f, sig, scale: 1.35f, duration: 0.36f, heavy: true);
            SpawnShadowSmokePlume(casterPos + Vector3.up * 1.0f, sig, smokeCount: 10, emberCount: 14, spreadRadius: 0.72f);
            if (hero == HeroId.XuXiao || hero == HeroId.LiuQuanwei)
            {
                SpawnLightning(casterPos + Vector3.up * 1.38f, sig, heightScale: 2.65f, duration: 0.34f);
            }
        }

        public void SpawnGroundFissure(Vector3 groundPos, float facing, Color hdrGlow, float scale = 1.25f, float duration = 1.75f)
        {
            var inst = Acquire(fissurePool);
            if (inst == null) return;
            // Lift cleanly to Y=0.038f (above floor & contact shadow at 0.018f) to prevent mobile depth Z-fighting
            inst.go.transform.SetPositionAndRotation(
                new Vector3(groundPos.x, 0.038f, groundPos.z),
                Quaternion.Euler(0f, facing >= 0 ? 180f : 0f, 0f));
            inst.startScale = scale;
            inst.endScale = scale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            Color clamped = ClampHdrSaturation(hdrGlow, 2.15f);
            inst.mpb.SetVector(CoreColorProp, ToLinearHdrVec(Color.Lerp(clamped, new Color(2.4f, 1.95f, 1.25f, 1f), 0.35f)));
            inst.mpb.SetVector(EdgeColorProp, ToLinearHdrVec(clamped * 0.78f));
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * scale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        public void SpawnStateRing(Vector3 pos, Color hdrColor, float startScale = 0.22f, float endScale = 1.10f, float duration = 0.26f)
        {
            SpawnFlipbook(ringPool, pos + new Vector3(0f, 0f, -0.32f), ClampHdrSaturation(hdrColor, 1.95f), startScale, endScale * 0.84f, duration, Vector3.zero);
        }

        public void SpawnKickWindArc(Vector3 footPos, float facing, MoveId kickMove)
        {
            float pitch = kickMove switch
            {
                MoveId.KickUp => -36f,
                MoveId.KickDown => 24f,
                MoveId.WakeupKick => 16f,
                MoveId.KickBack => -10f,
                _ => -12f
            };
            float roll = kickMove == MoveId.KickBack ? -22f : (kickMove == MoveId.KickDown ? 10f : 14f);
            float scale = (kickMove == MoveId.KickForward || kickMove == MoveId.KickBack || kickMove == MoveId.WakeupKick) ? 0.56f : 0.48f;
            Quaternion rot = Quaternion.Euler(pitch, facing >= 0f ? 0f : 180f, roll);
            Color windEdge = new Color(0.62f, 1.55f, 2.20f, 1f);
            SpawnSlash3D(footPos + new Vector3(facing * 0.18f, 0.02f, 0f), rot, windEdge, scale, 0.19f, wide: false);
        }

        private static readonly float[] BeastClawYOffsets = { 0.16f, 0.0f, -0.15f };
        private static readonly float[] BeastClawRollOffsets = { -18f, -12f, -6f };

        public void SpawnBeastClawRip(Vector3 origin, float facing, bool heavy = false)
        {
            Color clawEdge = heavy ? new Color(0.95f, 0.36f, 2.25f, 1f) : new Color(0.76f, 0.38f, 2.05f, 1f);
            float baseScale = heavy ? 0.68f : 0.56f;
            float dur = heavy ? 0.24f : 0.19f;
            for (int i = 0; i < 3; i++)
            {
                Vector3 pos = origin + new Vector3(facing * (0.34f + i * 0.03f), BeastClawYOffsets[i], -0.04f * i);
                Quaternion rot = Quaternion.Euler(-10f + i * 6f, facing >= 0f ? 0f : 180f, BeastClawRollOffsets[i]);
                SpawnSlash3D(pos, rot, clawEdge, baseScale * (i == 1 ? 1.08f : 0.92f), dur, wide: false);
            }
            SpawnShadowSmokePlume(origin + new Vector3(facing * 0.34f, 0f, 0f), clawEdge, smokeCount: heavy ? 8 : 5, emberCount: heavy ? 12 : 7, spreadRadius: 0.44f);
        }

        public void SpawnParryBurst(Vector3 contactPt)
        {
            Color parryCyan = new Color(0.45f, 1.85f, 2.40f, 1f);
            SpawnStateRing(contactPt, parryCyan, 0.18f, 0.96f, 0.22f);
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.36f), new Color(1.4f, 2.3f, 2.8f, 1f), 0.16f, 0.42f, 0.16f, Vector3.zero);
            SpawnShockwaveDistortion(contactPt, parryCyan, maxScale: 0.72f, duration: 0.18f);
            EmitDirectionalSparks(contactPt, Vector3.zero, radial: true, count: 24, minSpeed: 4.5f, maxSpeed: 10.0f,
                colA: new Color(0.72f, 0.96f, 1.0f, 1f), colB: new Color(0.28f, 0.72f, 1.0f, 1f));
        }

        public void SpawnGuardBreakShatter(Vector3 contactPt, float pushDir)
        {
            Color breakCrimson = new Color(2.45f, 0.22f, 0.10f, 1f);
            SpawnStateRing(contactPt, breakCrimson, 0.20f, 1.04f, 0.26f);
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.36f), new Color(2.8f, 0.48f, 0.16f, 1f), 0.18f, 0.44f, 0.18f, Vector3.zero);
            SpawnShockwaveDistortion(contactPt, breakCrimson, maxScale: 0.78f, duration: 0.20f);
            EmitDirectionalSparks(contactPt, new Vector3(pushDir, 0.25f, 0f), radial: false, count: 30, minSpeed: 4.8f, maxSpeed: 11.5f,
                colA: new Color(1.0f, 0.56f, 0.18f, 1f), colB: new Color(1.0f, 0.14f, 0.04f, 1f));
        }

        public void SpawnBladeClashExplosion(Vector3 clashPt)
        {
            Color clashGold = new Color(2.45f, 1.75f, 0.58f, 1f);
            SpawnStateRing(clashPt, clashGold, 0.16f, 0.96f, 0.22f);
            SpawnFlipbook(flashCorePool, clashPt + new Vector3(0f, 0f, -0.38f), new Color(2.8f, 2.25f, 1.25f, 1f), 0.18f, 0.46f, 0.16f, Vector3.zero);
            SpawnShockwaveDistortion(clashPt, clashGold, maxScale: 0.76f, duration: 0.18f);
            EmitDirectionalSparks(clashPt, Vector3.up * 0.55f, radial: true, count: 32, minSpeed: 5.2f, maxSpeed: 12.2f,
                colA: new Color(1.0f, 0.96f, 0.72f, 1f), colB: new Color(1.0f, 0.50f, 0.10f, 1f));
        }

        public void SpawnUnblockableGlint(Vector3 pos)
        {
            Color warnCol = new Color(2.55f, 0.30f, 0.08f, 1f);
            SpawnStateRing(pos, warnCol, 0.14f, 0.72f, 0.24f);
            SpawnFlipbook(flashCorePool, pos + new Vector3(0f, 0f, -0.36f), new Color(2.9f, 0.65f, 0.18f, 1f), 0.14f, 0.36f, 0.20f, Vector3.zero);
        }

        public void SpawnHyperArmorPulse(Vector3 torsoPos)
        {
            Color steelWhite = new Color(1.85f, 2.05f, 2.35f, 1f);
            SpawnStateRing(torsoPos, steelWhite, 0.28f, 1.02f, 0.22f);
        }

        public void SpawnKoFinisherBurst(Vector3 contactPt, Vector3 groundPos, float facing, HeroId atkHero)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(atkHero);
            SpawnStateRing(contactPt, new Color(2.6f, 1.95f, 0.95f, 1f), 0.24f, 2.15f, 0.40f);
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.38f), new Color(2.9f, 2.4f, 1.6f, 1f), 0.26f, 0.68f, 0.24f, Vector3.zero);
            SpawnShockwaveDistortion(contactPt, sig, maxScale: 1.90f, duration: 0.36f);
            EmitDirectionalSparks(contactPt, new Vector3(facing, 0.35f, 0f), radial: true, count: 38, minSpeed: 5.0f, maxSpeed: 13.0f,
                colA: new Color(1.0f, 0.94f, 0.68f, 1f), colB: new Color(1.0f, 0.42f, 0.08f, 1f));
            SpawnShadowSmokePlume(contactPt, sig, smokeCount: 10, emberCount: 16, spreadRadius: 0.80f);
            SpawnGroundFissure(groundPos, facing, sig, scale: 1.48f, duration: 1.9f);
        }

        public void SpawnAmbientHeroAuraTick(Vector3 center, HeroId hero, bool isBeastForm)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            if (isBeastForm)
            {
                SpawnShadowSmokePlume(center, new Color(1.4f, 0.40f, 2.2f, 1f), smokeCount: 2, emberCount: 4, spreadRadius: 0.45f);
            }
            else if (hero == HeroId.SunDeng)
            {
                EmitDirectionalSparks(center, Vector3.up * 0.6f, radial: true, count: 3, minSpeed: 0.8f, maxSpeed: 2.0f,
                    colA: new Color(1.0f, 0.92f, 0.48f, 1f), colB: new Color(1.0f, 0.68f, 0.16f, 1f));
            }
            else
            {
                SpawnShadowSmokePlume(center, sig, smokeCount: 2, emberCount: 3, spreadRadius: 0.40f);
            }
        }

        private void EmitDirectionalSparks(
            Vector3 pos, Vector3 biasDir, bool radial, int count,
            float minSpeed, float maxSpeed, Color colA, Color colB,
            float minSize = 0.022f, float maxSize = 0.050f,
            float minLife = 0.22f, float maxLife = 0.46f)
        {
            if (gpuSparkSystem == null || count <= 0) return;
            // Batched single C++ Emit call (replaces up to 38 per-particle Emit icalls on impact frames!)
            gpuSparkSystem.transform.position = pos + new Vector3(0f, 0f, -0.34f);
            var shape = gpuSparkSystem.shape;
            shape.enabled = true;
            if (!radial && biasDir.sqrMagnitude > 0.01f)
            {
                gpuSparkSystem.transform.rotation = Quaternion.LookRotation(biasDir.normalized, Vector3.up);
                shape.shapeType = ParticleSystemShapeType.Cone;
                shape.angle = 36f;
                shape.radius = 0.04f;
                shape.scale = Vector3.one;
            }
            else
            {
                gpuSparkSystem.transform.rotation = Quaternion.LookRotation(new Vector3(0f, 1f, 0.01f), Vector3.forward);
                shape.shapeType = ParticleSystemShapeType.Cone;
                shape.angle = 74f;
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
            StepList(slashPool, unscaledDt, cam);
            StepList(shockRingPool, unscaledDt, cam);
            StepList(flashCorePool, unscaledDt, cam);
            StepList(ringPool, unscaledDt, cam);
            StepList(inkPool, unscaledDt, cam);
            StepList(lightningPool, unscaledDt, cam);
            StepList(cloudPool, unscaledDt, cam);
            StepList(beamPool, unscaledDt, cam);
            StepList(fissurePool, unscaledDt, cam);

            // Runtime iOS lets Unity's multi-threaded C++ worker threads advance particles via useUnscaledTime + Play()!
            // Only call manual Simulate() in headless EditMode screenshot capture where Play() doesn't tick.
            if (!Application.isPlaying)
            {
                if (gpuSparkSystem != null) gpuSparkSystem.Simulate(unscaledDt, true, false, false);
                if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Simulate(unscaledDt, true, false, false);
                if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Simulate(unscaledDt, true, false, false);
            }
        }

        private void StepList(List<ActiveInstance> list, float dt, Camera cam)
        {
            for (int i = 0; i < list.Count; i++)
            {
                var inst = list[i];
                if (!inst.active) continue;
                inst.age += dt;
                if (inst.age >= inst.duration)
                {
                    inst.active = false;
                    inst.go.SetActive(false);
                    continue;
                }
                float t = Mathf.Clamp01(inst.age / Mathf.Max(0.01f, inst.duration));
                float sc = Mathf.Lerp(inst.startScale, inst.endScale, 1f - Mathf.Pow(1f - t, 2f));
                inst.go.transform.localScale = Vector3.one * sc;
                if (inst.velocity.sqrMagnitude > 0.0001f)
                {
                    inst.go.transform.position += inst.velocity * dt;
                }
                if (inst.faceCamera && cam != null)
                {
                    inst.go.transform.rotation = Quaternion.LookRotation(cam.transform.forward, cam.transform.up);
                }
                // Frame-rate-independent crackling lightning jitter (~30Hz mesh swap regardless of 60Hz/120Hz!)
                if (inst.isLightning && lightningBoltMeshes != null && lightningBoltMeshes.Length > 1)
                {
                    int bucket = Mathf.FloorToInt(inst.age / 0.033f);
                    if (bucket != inst.lightningFrame && inst.filter != null)
                    {
                        inst.lightningFrame = bucket;
                        inst.filter.sharedMesh = lightningBoltMeshes[(bucket + i) % lightningBoltMeshes.Length];
                    }
                }
                if (inst.fadeAlpha)
                {
                    float a = Mathf.Clamp01(1f - t * t);
                    Color c = inst.baseTint;
                    c.a *= a;
                    inst.mpb.SetVector(TintProp, ToLinearHdrVec(c));
                }
                inst.mpb.SetFloat(ProgressProp, t);
                inst.renderer.SetPropertyBlock(inst.mpb);
            }
        }

        private void SpawnFlipbook(List<ActiveInstance> pool, Vector3 pos, Color hdrTint,
            float startScale, float endScale, float duration, Vector3 velocity)
        {
            var inst = Acquire(pool);
            if (inst == null) return;
            inst.go.transform.position = pos;
            inst.startScale = startScale;
            inst.endScale = endScale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = true;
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

        private static Material MakeMaterial(string shaderName, string texProp, Texture2D tex)
        {
            var shader = Shader.Find(shaderName) ?? Shader.Find("Universal Render Pipeline/Unlit");
            var mat = new Material(shader);
            if (tex != null && mat.HasProperty(texProp)) mat.SetTexture(texProp, tex);
            return mat;
        }

        private static Material MakeFlipbookMaterial(Texture2D atlas, bool additive)
        {
            var shader = Shader.Find("BladeRift/URP/SF4_FlipbookVFX") ?? Shader.Find("Universal Render Pipeline/Unlit");
            var mat = new Material(shader);
            if (atlas != null) mat.SetTexture("_MainTex", atlas);
            mat.SetVector("_Grid", new Vector4(8f, 8f, 0f, 0f));
            mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            mat.SetFloat("_DstBlend", (float)(additive ? BlendMode.One : BlendMode.OneMinusSrcAlpha));
            return mat;
        }

        private static Material MakeSingleFrameParticleMat(Texture2D tex, bool additive)
        {
            var shader = Shader.Find("BladeRift/URP/SF4_FlipbookVFX") ?? Shader.Find("Universal Render Pipeline/Unlit");
            var mat = new Material(shader);
            if (tex != null) mat.SetTexture("_MainTex", tex);
            mat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            mat.SetFloat("_Progress", 0f);
            mat.SetColor("_Tint", Color.white);
            mat.SetFloat("_SoftFade", 0.14f);
            mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            mat.SetFloat("_DstBlend", (float)(additive ? BlendMode.One : BlendMode.OneMinusSrcAlpha));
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
                    float core = Mathf.Exp(-r * r * 18.0f);
                    float horizSpike = Mathf.Exp(-Mathf.Abs(dy) * 14.0f) * Mathf.Clamp01(1f - Mathf.Abs(dx));
                    float vertSpike = Mathf.Exp(-Mathf.Abs(dx) * 14.0f) * Mathf.Clamp01(1f - Mathf.Abs(dy)) * 0.70f;
                    float a = Mathf.Clamp01(core + (horizSpike + vertSpike) * 0.65f) * Mathf.Clamp01((1f - r) * 2.5f);
                    cols[y * size + x] = new Color(1f, 0.96f, 0.88f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static Texture2D BuildEnergyRingTexture(int size)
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
                    float hairline = Mathf.Exp(-Mathf.Pow((r - 0.84f) / 0.020f, 2f));
                    float innerVeil = Mathf.Exp(-Mathf.Pow((r - 0.76f) / 0.060f, 2f)) * 0.20f;
                    float wisps = 0.68f + 0.32f * Mathf.Sin(ang * 9f + 0.6f) * Mathf.Sin(ang * 5f);
                    float edgeClip = Mathf.Clamp01((0.99f - r) * 10.0f);
                    float a = Mathf.Clamp01((hairline * 1.15f + innerVeil) * wisps * edgeClip);
                    cols[y * size + x] = new Color(1f, 0.99f, 0.96f, a);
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
                float endFade = SmoothRange(0.0f, 0.06f, v) * SmoothRange(1.0f, 0.93f, v);
                for (int x = 0; x < size; x++)
                {
                    float u = (x + 0.5f) / size * 2f - 1f;
                    float core = Mathf.Exp(-u * u * 12.0f);
                    float halo = Mathf.Exp(-u * u * 2.6f) * 0.52f;
                    float a = Mathf.Clamp01((core + halo) * endFade);
                    cols[y * size + x] = new Color(1f, 1f, 1f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static Mesh BuildJaggedLightningMesh(int seed)
        {
            var rng = new System.Random(seed);
            var verts = new List<Vector3>(360);
            var uvs = new List<Vector2>(360);
            var colors = new List<Color>(360);
            var tris = new List<int>(640);

            void AddBoltChain(List<Vector3> pts, float baseHalfWidth, float zOffset, Color vCol)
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
                    float taper = Mathf.Lerp(1.0f, 0.42f, t);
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

            var trunk = new List<Vector3>(18);
            float x = 0f;
            const int segs = 16;
            for (int i = 0; i <= segs; i++)
            {
                float t = (float)i / segs;
                float y = Mathf.Lerp(0.52f, -0.48f, t);
                if (i > 0 && i < segs)
                {
                    float kick = ((float)rng.NextDouble() * 2f - 1f) * 0.092f;
                    x = Mathf.Clamp(x * 0.50f + kick, -0.15f, 0.15f);
                }
                else x = 0f;
                trunk.Add(new Vector3(x, y, 0f));
            }
            AddBoltChain(trunk, baseHalfWidth: 0.044f, zOffset: 0.01f, new Color(0.85f, 0.88f, 1.0f, 0.48f));
            AddBoltChain(trunk, baseHalfWidth: 0.015f, zOffset: -0.01f, new Color(1.0f, 1.0f, 1.0f, 1.0f));

            int[] branchIndices = { 2, 5, 8, 11, 13 };
            for (int bi = 0; bi < branchIndices.Length; bi++)
            {
                Vector3 origin = trunk[branchIndices[bi]];
                float dirX = (bi % 2 == 0) ? 1f : -1f;
                var fork = new List<Vector3>(6) { origin };
                Vector3 cur = origin;
                for (int s = 1; s <= 5; s++)
                {
                    cur += new Vector3(
                        dirX * (0.036f + (float)rng.NextDouble() * 0.050f),
                        -(0.042f + (float)rng.NextDouble() * 0.036f),
                        0f
                    );
                    fork.Add(cur);
                }
                AddBoltChain(fork, baseHalfWidth: 0.024f, zOffset: 0.01f, new Color(0.85f, 0.88f, 1.0f, 0.40f));
                AddBoltChain(fork, baseHalfWidth: 0.009f, zOffset: -0.01f, new Color(1.0f, 1.0f, 1.0f, 0.90f));
            }

            var m = new Mesh { name = $"SF4_FractalLightning_{seed}" };
            m.SetVertices(verts);
            m.SetUVs(0, uvs);
            m.SetColors(colors);
            m.SetTriangles(tris, 0);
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
            DeactivatePool(slashPool);
            DeactivatePool(shockRingPool);
            DeactivatePool(flashCorePool);
            DeactivatePool(ringPool);
            DeactivatePool(inkPool);
            DeactivatePool(lightningPool);
            DeactivatePool(cloudPool);
            DeactivatePool(beamPool);
            DeactivatePool(fissurePool);
            if (gpuSparkSystem != null) gpuSparkSystem.Clear(true);
            if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Clear(true);
            if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Clear(true);
        }

        public void SetParticlesPaused(bool paused)
        {
            SetParticlePause(gpuSparkSystem, paused);
            SetParticlePause(gpuShadowSmokeSystem, paused);
            SetParticlePause(gpuShadowEmberSystem, paused);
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
            DestroySafe(slashMat);
            DestroySafe(shockRingMat);
            DestroySafe(flashCoreMat);
            DestroySafe(ringMat);
            DestroySafe(inkFlipbookMat);
            DestroySafe(lightningBoltMat);
            DestroySafe(cloudFlipbookMat);
            DestroySafe(beamMat);
            DestroySafe(fissureMat);
            DestroySafe(gpuSparkMat);
            DestroySafe(gpuSmokeMat);
            DestroySafe(gpuWispMat);
            DestroySafe(sparkStreakTex);
            DestroySafe(steelGlintTex);
            DestroySafe(energyRingTex);
            DestroySafe(lightningCoreTex);
            DestroySafe(quadMesh);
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
