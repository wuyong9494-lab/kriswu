using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Zero-GC pre-allocated URP 14 VFX pool driving:
    /// - True GPU Stretched-Billboard Forged-Steel Spark Showers (flying streaks + gravity + crisp HDR core — NO paper stars!)
    /// - True GPU Billowing Shadow Smoke & Abyssal Energy Wisps (Shadow World & Shadow Beast aura)
    /// - Genuine 3D tapered curved blade slash meshes (`SF4_BladeSlash3D`)
    /// - Screen-space shockwave refraction ripples (`_CameraOpaqueTexture`)
    /// - 8x8 flipbooks (shadow ink, dark lightning, golden somersault clouds), ground fissures, and volumetric sky beams.
    /// </summary>
    public sealed class SF4VFXPool : MonoBehaviour
    {
        private sealed class ActiveInstance
        {
            public GameObject go;
            public MeshRenderer renderer;
            public MaterialPropertyBlock mpb;
            public float age;
            public float duration;
            public float startScale;
            public float endScale;
            public bool faceCamera;
            public bool active;
            public bool fadeAlpha;
            public Color baseTint;
            public Vector3 velocity;
        }

        private Mesh crescentMesh;
        private Mesh wideArcMesh;
        private Mesh shockwaveDomeMesh;
        private Mesh fissureMesh;
        private Mesh skyBeamMesh;
        private Mesh quadMesh;
        private Mesh[] lightningBoltMeshes;

        private Material slashMat;
        private Material distortionMat;
        private Material flashCoreMat;
        private Material ringMat;
        private Material inkFlipbookMat;
        private Material lightningBoltMat;
        private Material cloudFlipbookMat;
        private Material beamMat;

        private ParticleSystem gpuSparkSystem;
        private ParticleSystem gpuShadowSmokeSystem;
        private ParticleSystem gpuShadowEmberSystem;
        private Material gpuSparkMat;
        private Material gpuWispMat;
        private Material gpuSmokeMat;
        private Texture2D sparkStreakTex;
        private Texture2D softSmokeTex;
        private Texture2D steelGlintTex;
        private Texture2D energyRingTex;
        private Texture2D lightningCoreTex;

        private readonly List<ActiveInstance> slashPool = new();
        private readonly List<ActiveInstance> distortPool = new();
        private readonly List<ActiveInstance> flashCorePool = new();
        private readonly List<ActiveInstance> ringPool = new();
        private readonly List<ActiveInstance> inkPool = new();
        private readonly List<ActiveInstance> lightningPool = new();
        private readonly List<ActiveInstance> cloudPool = new();
        private readonly List<ActiveInstance> beamPool = new();
        private readonly List<ActiveInstance> fissurePool = new();
        private int lightningSeedCycle;

        private static readonly int ProgressProp = Shader.PropertyToID("_Progress");
        private static readonly int CoreColorProp = Shader.PropertyToID("_CoreColor");
        private static readonly int EdgeColorProp = Shader.PropertyToID("_EdgeColor");
        private static readonly int TintProp = Shader.PropertyToID("_Tint");
        private static readonly int RingTintProp = Shader.PropertyToID("_RingTint");
        private static readonly int DistortStrengthProp = Shader.PropertyToID("_DistortionStrength");

        public void Initialize()
        {
            crescentMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_CrescentSlash3D") ?? BuildFallbackQuad();
            wideArcMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_WideHorizontalArc3D") ?? crescentMesh;
            shockwaveDomeMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_ShockwaveDome3D") ?? BuildFallbackQuad();
            fissureMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_GroundFissure3D") ?? BuildFallbackQuad();
            skyBeamMesh = Resources.Load<Mesh>("VFX/Meshes/M_VFX_SkyBeamColumn3D") ?? BuildFallbackQuad();
            quadMesh = BuildFallbackQuad();
            lightningBoltMeshes = new[]
            {
                BuildJaggedLightningMesh(17),
                BuildJaggedLightningMesh(43),
                BuildJaggedLightningMesh(89)
            };

            var slashNoise = Resources.Load<Texture2D>("VFX/Textures/T_VFX_SlashNoiseFlow");
            var shockNormal = Resources.Load<Texture2D>("VFX/Textures/T_VFX_ShockwaveNormal");
            var inkAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_InkShadow_8x8");
            var cloudAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_GoldenCloud_8x8");

            sparkStreakTex = BuildSparkStreakTexture(64);
            softSmokeTex = BuildSoftRadialSmokeTexture(64);
            steelGlintTex = BuildSteelClashGlintTexture(64);
            energyRingTex = BuildEnergyRingTexture(128);
            lightningCoreTex = BuildLightningCoreTexture(64);

            slashMat = MakeMaterial("BladeRift/URP/SF4_BladeSlash3D", "_NoiseTex", slashNoise);
            distortionMat = MakeMaterial("BladeRift/URP/SF4_ShockwaveDistortion", "_DistortNormal", shockNormal);
            flashCoreMat = MakeSingleFrameParticleMat(steelGlintTex, additive: true);
            ringMat = MakeSingleFrameParticleMat(energyRingTex, additive: true);
            inkFlipbookMat = MakeFlipbookMaterial(inkAtlas, additive: false);
            lightningBoltMat = MakeSingleFrameParticleMat(lightningCoreTex, additive: true);
            cloudFlipbookMat = MakeFlipbookMaterial(cloudAtlas, additive: false);
            beamMat = MakeMaterial("BladeRift/URP/SF4_BladeSlash3D", "_NoiseTex", slashNoise);

            AllocatePool(slashPool, "Slash3D", crescentMesh, slashMat, 18);
            AllocatePool(distortPool, "ShockwaveDistort", shockwaveDomeMesh, distortionMat, 10);
            AllocatePool(flashCorePool, "ImpactFlashCore", quadMesh, flashCoreMat, 16);
            AllocatePool(ringPool, "EnergyRing", quadMesh, ringMat, 14);
            AllocatePool(inkPool, "InkFlipbook", quadMesh, inkFlipbookMat, 18);
            AllocatePool(lightningPool, "LightningBolt3D", lightningBoltMeshes[0], lightningBoltMat, 12);
            AllocatePool(cloudPool, "CloudFlipbook", quadMesh, cloudFlipbookMat, 18);
            AllocatePool(beamPool, "SkyBeam3D", skyBeamMesh, beamMat, 6);
            AllocatePool(fissurePool, "GroundFissure3D", fissureMesh, slashMat, 8);

            BuildGpuSparkShowerSystem();
            BuildGpuShadowAuraSystems();
        }

        private void BuildGpuSparkShowerSystem()
        {
            gpuSparkMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            // Authentic hot forged-steel molten orange-gold HDR tint (ZERO greenish tint!)
            gpuSparkMat.SetColor(TintProp, new Color(5.4f, 2.35f, 0.58f, 1f));
            var go = new GameObject("SF4_GPU_SteelSparks");
            go.transform.SetParent(transform, false);
            gpuSparkSystem = go.AddComponent<ParticleSystem>();

            var main = gpuSparkSystem.main;
            main.playOnAwake = false;
            main.loop = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.28f, 0.58f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(4.2f, 11.2f);
            main.startSize = new ParticleSystem.MinMaxCurve(0.026f, 0.056f);
            main.gravityModifier = 2.15f;
            main.maxParticles = 256;

            var emission = gpuSparkSystem.emission;
            emission.enabled = false;

            var shape = gpuSparkSystem.shape;
            shape.enabled = true;
            shape.shapeType = ParticleSystemShapeType.Sphere;
            shape.radius = 0.06f;

            var colOverLife = gpuSparkSystem.colorOverLifetime;
            colOverLife.enabled = true;
            var grad = new Gradient();
            grad.SetKeys(
                new[]
                {
                    new GradientColorKey(new Color(1.0f, 0.90f, 0.65f), 0f),
                    new GradientColorKey(new Color(1.0f, 0.52f, 0.14f), 0.50f),
                    new GradientColorKey(new Color(0.90f, 0.18f, 0.03f), 1f)
                },
                new[]
                {
                    new GradientAlphaKey(1f, 0f),
                    new GradientAlphaKey(0.95f, 0.60f),
                    new GradientAlphaKey(0f, 1f)
                }
            );
            colOverLife.color = new ParticleSystem.MinMaxGradient(grad);

            var psr = go.GetComponent<ParticleSystemRenderer>();
            psr.renderMode = ParticleSystemRenderMode.Stretch;
            psr.lengthScale = 2.0f;
            psr.velocityScale = 0.075f;
            psr.sharedMaterial = gpuSparkMat;
            psr.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            psr.receiveShadows = false;
            gpuSparkSystem.Simulate(0f, true, true, false);
        }

        private void BuildGpuShadowAuraSystems()
        {
            gpuSmokeMat = MakeSingleFrameParticleMat(softSmokeTex, additive: false);
            gpuSmokeMat.SetColor(TintProp, new Color(0.05f, 0.09f, 0.19f, 0.88f));
            gpuWispMat = MakeSingleFrameParticleMat(sparkStreakTex, additive: true);
            gpuWispMat.SetColor(TintProp, new Color(0.55f, 1.35f, 4.6f, 1f));

            // 1. Billowing ink-obsidian shadow smoke with organic curl turbulence (authentic SF4 Shadow aura!)
            var smokeGo = new GameObject("SF4_GPU_ShadowSmoke");
            smokeGo.transform.SetParent(transform, false);
            gpuShadowSmokeSystem = smokeGo.AddComponent<ParticleSystem>();
            var smMain = gpuShadowSmokeSystem.main;
            smMain.playOnAwake = false;
            smMain.loop = true;
            smMain.simulationSpace = ParticleSystemSimulationSpace.World;
            smMain.startLifetime = new ParticleSystem.MinMaxCurve(0.65f, 1.25f);
            smMain.startSpeed = new ParticleSystem.MinMaxCurve(0.40f, 1.10f);
            smMain.startSize = new ParticleSystem.MinMaxCurve(0.45f, 0.92f);
            smMain.gravityModifier = -0.32f;
            smMain.maxParticles = 180;
            var smEm = gpuShadowSmokeSystem.emission;
            smEm.enabled = false;
            var smNoise = gpuShadowSmokeSystem.noise;
            smNoise.enabled = true;
            smNoise.strength = 0.85f;
            smNoise.frequency = 1.4f;
            smNoise.octaveCount = 2;
            var smCol = gpuShadowSmokeSystem.colorOverLifetime;
            smCol.enabled = true;
            var sGrad = new Gradient();
            sGrad.SetKeys(
                new[] { new GradientColorKey(new Color(0.14f, 0.24f, 0.48f), 0f), new GradientColorKey(new Color(0.03f, 0.06f, 0.14f), 1f) },
                new[] { new GradientAlphaKey(0.65f, 0f), new GradientAlphaKey(0.84f, 0.28f), new GradientAlphaKey(0f, 1f) }
            );
            smCol.color = new ParticleSystem.MinMaxGradient(sGrad);
            var smR = smokeGo.GetComponent<ParticleSystemRenderer>();
            smR.sharedMaterial = gpuSmokeMat;
            smR.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            smR.receiveShadows = false;
            gpuShadowSmokeSystem.Simulate(0f, true, true, false);

            // 2. Swirling sapphire-indigo abyssal wisps (short organic curved tendrils, NEVER stiff vertical icicles!)
            var emberGo = new GameObject("SF4_GPU_ShadowWisps");
            emberGo.transform.SetParent(transform, false);
            gpuShadowEmberSystem = emberGo.AddComponent<ParticleSystem>();
            var emMain = gpuShadowEmberSystem.main;
            emMain.playOnAwake = false;
            emMain.loop = true;
            emMain.simulationSpace = ParticleSystemSimulationSpace.World;
            emMain.startLifetime = new ParticleSystem.MinMaxCurve(0.45f, 0.95f);
            emMain.startSpeed = new ParticleSystem.MinMaxCurve(0.75f, 1.95f);
            emMain.startSize = new ParticleSystem.MinMaxCurve(0.032f, 0.068f);
            emMain.gravityModifier = -0.45f;
            emMain.maxParticles = 180;
            var emEm = gpuShadowEmberSystem.emission;
            emEm.enabled = false;
            var emNoise = gpuShadowEmberSystem.noise;
            emNoise.enabled = true;
            emNoise.strength = 1.25f;
            emNoise.frequency = 2.0f;
            emNoise.octaveCount = 2;
            var emR = emberGo.GetComponent<ParticleSystemRenderer>();
            emR.renderMode = ParticleSystemRenderMode.Stretch;
            emR.lengthScale = 1.35f;
            emR.velocityScale = 0.055f;
            emR.sharedMaterial = gpuWispMat;
            emR.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
            emR.receiveShadows = false;
            gpuShadowEmberSystem.Simulate(0f, true, true, false);
        }

        private void AllocatePool(List<ActiveInstance> list, string prefix, Mesh mesh, Material mat, int count)
        {
            for (int i = 0; i < count; i++)
            {
                var go = new GameObject($"{prefix}_{i}");
                go.transform.SetParent(transform, false);
                var mf = go.AddComponent<MeshFilter>();
                mf.sharedMesh = mesh;
                var mr = go.AddComponent<MeshRenderer>();
                mr.sharedMaterial = mat;
                mr.shadowCastingMode = UnityEngine.Rendering.ShadowCastingMode.Off;
                mr.receiveShadows = false;
                go.SetActive(false);
                list.Add(new ActiveInstance { go = go, renderer = mr, mpb = new MaterialPropertyBlock() });
            }
        }

        public void SpawnSlash3D(Vector3 pos, Quaternion rot, Color hdrEdge, float scale = 1.0f, float duration = 0.22f, bool wide = false)
        {
            var inst = Acquire(slashPool);
            if (inst == null) return;
            var mf = inst.go.GetComponent<MeshFilter>();
            if (mf != null) mf.sharedMesh = wide ? wideArcMesh : crescentMesh;
            // Unity's OBJ importer negates X (right-handed -> left-handed), so rotate 180 deg around Y
            // so the crescent arc always projects FORWARD in front of the attacker's blade!
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.22f), rot * Quaternion.Euler(0f, 180f, 0f));
            inst.startScale = scale * 0.88f;
            inst.endScale = scale * 1.14f;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.velocity = Vector3.zero;
            inst.mpb.SetColor(CoreColorProp, new Color(3.2f, 2.95f, 2.45f, 1f));
            inst.mpb.SetColor(EdgeColorProp, hdrEdge);
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        public void SpawnShockwaveDistortion(Vector3 pos, Color hdrTint, float maxScale = 0.88f, float strength = 0.038f, float duration = 0.20f)
        {
            var inst = Acquire(distortPool);
            if (inst == null) return;
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.14f), Quaternion.Euler(-90f, 0f, 0f));
            inst.startScale = 0.16f;
            inst.endScale = Mathf.Min(maxScale, 2.0f);
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.velocity = Vector3.zero;
            inst.mpb.SetColor(RingTintProp, hdrTint * 0.24f);
            inst.mpb.SetFloat(DistortStrengthProp, strength);
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        public void SpawnSparkImpact(Vector3 pos, Color hdrTint, float scale = 1.35f, float duration = 0.34f, bool heavy = false)
        {
            Vector3 burstPos = pos + new Vector3(0f, 0f, -0.36f);

            // 1. Real GPU Stretched-Billboard Forged-Steel Spark Shower (NO cartoon white star, NO Color32 wrap!)
            if (gpuSparkSystem != null)
            {
                int count = heavy ? 56 : 30;
                var emitParams = new ParticleSystem.EmitParams
                {
                    position = burstPos,
                    applyShapeToPosition = true
                };
                for (int i = 0; i < count; i++)
                {
                    Vector3 dir = Random.onUnitSphere;
                    dir.y = dir.y * 0.80f + 0.38f; // ballistic forged-steel arc erupting upward & outward
                    dir.z *= 0.30f;
                    emitParams.velocity = dir.normalized * Random.Range(heavy ? 3.8f : 2.8f, heavy ? 10.5f : 7.2f);
                    emitParams.startSize = Random.Range(heavy ? 0.024f : 0.020f, heavy ? 0.052f : 0.040f);
                    emitParams.startLifetime = Random.Range(0.24f, heavy ? 0.52f : 0.34f);
                    // Strictly [0..1] Color32; HDR bloom intensity lives on gpuSparkMat._Tint!
                    emitParams.startColor = Color.Lerp(new Color(1.0f, 0.86f, 0.54f, 1f), new Color(1.0f, 0.44f, 0.08f, 1f), Random.value);
                    gpuSparkSystem.Emit(emitParams, 1);
                }
            }

            // 2. Crisp 4-point anamorphic forged-steel clash glint (compact 0.12m..0.28m — NO fuzzy snowball!)
            Color coreGlow = Color.Lerp(new Color(4.2f, 2.85f, 1.35f, 1f), hdrTint, 0.18f);
            SpawnFlipbook(flashCorePool, burstPos, coreGlow, 0.12f, heavy ? 0.28f : 0.20f, 0.14f, Vector3.zero);

            // 3. Subtle spatial heat-refraction ripple
            if (heavy)
            {
                SpawnShockwaveDistortion(pos, hdrTint, maxScale: 0.82f, strength: 0.040f, duration: 0.20f);
            }
            else
            {
                SpawnShockwaveDistortion(pos, hdrTint, maxScale: 0.50f, strength: 0.022f, duration: 0.14f);
            }
        }

        public void SpawnInkCloud(Vector3 pos, Color tint, float scale = 1.2f, float duration = 0.55f, Vector3 velocity = default)
        {
            SpawnShadowSmokePlume(pos, tint, smokeCount: 18, emberCount: 24, spreadRadius: 0.55f * Mathf.Clamp(scale, 0.7f, 1.8f));
            SpawnFlipbook(inkPool, pos, new Color(0.08f, 0.12f, 0.22f, 0.78f), scale * 0.55f, scale * 1.25f, duration, velocity);
        }

        public void SpawnShadowSmokePlume(Vector3 center, Color energyHdrTint, int smokeCount = 24, int emberCount = 34, float spreadRadius = 0.65f)
        {
            float maxC = Mathf.Max(0.01f, Mathf.Max(energyHdrTint.r, Mathf.Max(energyHdrTint.g, energyHdrTint.b)));
            Color normTint = new Color(
                Mathf.Clamp01(energyHdrTint.r / maxC),
                Mathf.Clamp01(energyHdrTint.g / maxC),
                Mathf.Clamp01(energyHdrTint.b / maxC),
                1f
            );
            if (gpuShadowSmokeSystem != null)
            {
                var p = new ParticleSystem.EmitParams();
                for (int i = 0; i < smokeCount; i++)
                {
                    Vector3 off = Random.insideUnitSphere * spreadRadius;
                    off.z = off.z * 0.35f - 0.12f;
                    p.position = center + off;
                    p.velocity = new Vector3(Random.Range(-0.55f, 0.55f), Random.Range(0.45f, 1.45f), Random.Range(-0.20f, 0.20f));
                    p.startSize = Random.Range(0.50f, 1.05f);
                    p.startLifetime = Random.Range(0.60f, 1.25f);
                    p.startColor = Color.Lerp(new Color(0.16f, 0.26f, 0.48f, 0.78f), normTint * 0.55f, 0.35f);
                    gpuShadowSmokeSystem.Emit(p, 1);
                }
            }
            if (gpuShadowEmberSystem != null)
            {
                var e = new ParticleSystem.EmitParams();
                for (int i = 0; i < emberCount; i++)
                {
                    Vector3 off = Random.insideUnitSphere * (spreadRadius * 0.95f);
                    off.z = off.z * 0.35f - 0.20f;
                    e.position = center + off;
                    e.velocity = new Vector3(Random.Range(-0.95f, 0.95f), Random.Range(1.2f, 3.0f), Random.Range(-0.25f, 0.25f));
                    e.startSize = Random.Range(0.055f, 0.115f);
                    e.startLifetime = Random.Range(0.40f, 0.90f);
                    e.startColor = Color.Lerp(Color.white, normTint, 0.65f);
                    gpuShadowEmberSystem.Emit(e, 1);
                }
            }
        }

        public void SpawnGoldenCloud(Vector3 pos, float scale = 1.45f, float duration = 0.58f, Vector3 velocity = default)
        {
            SpawnFlipbook(cloudPool, pos, new Color(1.35f, 1.18f, 0.72f, 0.95f), scale * 0.70f, scale * 1.55f, duration, velocity);
        }

        public void SpawnLightning(Vector3 pos, Color hdrTint, float heightScale = 2.4f, float duration = 0.28f)
        {
            var inst = Acquire(lightningPool);
            if (inst == null) return;
            var mf = inst.go.GetComponent<MeshFilter>();
            if (mf != null && lightningBoltMeshes != null && lightningBoltMeshes.Length > 0)
            {
                mf.sharedMesh = lightningBoltMeshes[lightningSeedCycle++ % lightningBoltMeshes.Length];
            }
            float yawTilt = ((lightningSeedCycle % 3) - 1) * 12f;
            float rollTilt = ((lightningSeedCycle % 2) == 0 ? 1f : -1f) * 6f;
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.26f), Quaternion.Euler(0f, yawTilt, rollTilt));
            inst.startScale = heightScale * 0.96f;
            inst.endScale = heightScale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = true;
            inst.baseTint = hdrTint * 1.65f;
            inst.baseTint.a = 1f;
            inst.velocity = Vector3.zero;
            inst.mpb.SetColor(TintProp, inst.baseTint);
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
                beam.startScale = 0.58f;
                beam.endScale = 0.96f;
                beam.duration = 0.52f;
                beam.age = 0f;
                beam.faceCamera = false;
                beam.fadeAlpha = false;
                beam.mpb.SetColor(CoreColorProp, Color.white * 1.95f);
                beam.mpb.SetColor(EdgeColorProp, sig * 1.25f);
                beam.mpb.SetFloat(ProgressProp, 0f);
                beam.renderer.SetPropertyBlock(beam.mpb);
                beam.go.SetActive(true);
                beam.active = true;
            }
            SpawnShockwaveDistortion(casterPos + Vector3.up * 1.12f, sig, maxScale: 1.65f, strength: 0.056f, duration: 0.34f);
            SpawnSparkImpact(casterPos + Vector3.up * 1.14f, sig, scale: 1.55f, duration: 0.42f, heavy: true);
            SpawnShadowSmokePlume(casterPos + Vector3.up * 1.0f, sig, smokeCount: 20, emberCount: 30, spreadRadius: 0.78f);
            if (hero == HeroId.XuXiao || hero == HeroId.LiuQuanwei)
            {
                SpawnLightning(casterPos + Vector3.up * 1.38f, sig, heightScale: 2.75f, duration: 0.36f);
            }
        }

        public void SpawnGroundFissure(Vector3 groundPos, float facing, Color hdrGlow, float scale = 1.25f, float duration = 1.8f)
        {
            var inst = Acquire(fissurePool);
            if (inst == null) return;
            inst.go.transform.SetPositionAndRotation(
                new Vector3(groundPos.x, 0.02f, groundPos.z),
                Quaternion.Euler(0f, facing >= 0 ? 180f : 0f, 0f));
            inst.startScale = scale;
            inst.endScale = scale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.fadeAlpha = false;
            inst.mpb.SetColor(CoreColorProp, hdrGlow * 2.1f);
            inst.mpb.SetColor(EdgeColorProp, hdrGlow);
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * scale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>Spawns a single razor-thin hairline shockwave ring (parry, guard break, unblockable warning, armor pulse).</summary>
        public void SpawnStateRing(Vector3 pos, Color hdrColor, float startScale = 0.22f, float endScale = 1.10f, float duration = 0.26f)
        {
            SpawnFlipbook(ringPool, pos + new Vector3(0f, 0f, -0.34f), hdrColor, startScale, endScale, duration, Vector3.zero);
        }

        /// <summary>Sleek foot-proportional steel-cyan aerodynamic wind crescent centered directly on the striking boot for all 5-way & wakeup kicks.</summary>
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
            Color windEdge = new Color(0.75f, 2.25f, 3.60f, 1f);
            // Always use sleek crescentMesh (wide: false) so kick arcs hug the striking boot instead of spanning the sky!
            SpawnSlash3D(footPos + new Vector3(facing * 0.18f, 0.02f, 0f), rot, windEdge, scale, 0.20f, wide: false);
        }

        /// <summary>Liu Quanwei Shadow Beast signature: 3 tight parallel razor-curved abyssal indigo-violet claw-rip slashes.</summary>
        public void SpawnBeastClawRip(Vector3 origin, float facing, bool heavy = false)
        {
            Color clawEdge = heavy ? new Color(0.75f, 0.38f, 3.10f, 1f) : new Color(0.58f, 0.42f, 2.75f, 1f);
            float baseScale = heavy ? 0.68f : 0.56f;
            float dur = heavy ? 0.26f : 0.20f;
            float[] yOffsets = { 0.16f, 0.0f, -0.15f };
            float[] rollOffsets = { -18f, -12f, -6f };
            for (int i = 0; i < 3; i++)
            {
                Vector3 pos = origin + new Vector3(facing * (0.34f + i * 0.03f), yOffsets[i], -0.04f * i);
                Quaternion rot = Quaternion.Euler(-10f + i * 6f, facing >= 0f ? 0f : 180f, rollOffsets[i]);
                SpawnSlash3D(pos, rot, clawEdge, baseScale * (i == 1 ? 1.08f : 0.92f), dur, wide: false);
            }
            SpawnShadowSmokePlume(origin + new Vector3(facing * 0.34f, 0f, 0f), clawEdge, smokeCount: heavy ? 12 : 7, emberCount: heavy ? 20 : 12, spreadRadius: 0.48f);
        }

        /// <summary>Distinct Perfect Parry burst: single razor-thin ice-cyan shockwave ring + sharp cross-star steel flare + radial cyan sparks.</summary>
        public void SpawnParryBurst(Vector3 contactPt)
        {
            Color parryCyan = new Color(0.45f, 2.55f, 3.90f, 1f);
            SpawnStateRing(contactPt, parryCyan, 0.20f, 1.15f, 0.26f);
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.38f), new Color(1.6f, 3.2f, 4.2f, 1f), 0.18f, 0.48f, 0.20f, Vector3.zero);
            SpawnShockwaveDistortion(contactPt, parryCyan, maxScale: 1.05f, strength: 0.046f, duration: 0.22f);
            EmitDirectionalSparks(contactPt, Vector3.zero, radial: true, count: 44, minSpeed: 4.5f, maxSpeed: 10.2f,
                colA: new Color(0.68f, 0.95f, 1.0f, 1f), colB: new Color(0.28f, 0.72f, 1.0f, 1f));
        }

        /// <summary>Distinct Guard-Break shatter: deep fiery crimson-scarlet hairline shock ring (ACES-calibrated, zero yellow-green shift) + directional fiery sparks.</summary>
        public void SpawnGuardBreakShatter(Vector3 contactPt, float pushDir)
        {
            Color breakCrimson = new Color(4.4f, 0.12f, 0.06f, 1f);
            SpawnStateRing(contactPt, breakCrimson, 0.22f, 1.24f, 0.30f);
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.38f), new Color(4.8f, 0.42f, 0.14f, 1f), 0.20f, 0.50f, 0.22f, Vector3.zero);
            SpawnShockwaveDistortion(contactPt, breakCrimson, maxScale: 1.15f, strength: 0.056f, duration: 0.26f);
            EmitDirectionalSparks(contactPt, new Vector3(pushDir, 0.25f, 0f), radial: false, count: 64, minSpeed: 4.8f, maxSpeed: 12.0f,
                colA: new Color(1.0f, 0.52f, 0.18f, 1f), colB: new Color(1.0f, 0.12f, 0.04f, 1f));
        }

        /// <summary>Distinct Blade Clash explosion: massive twin molten-gold spark fountain + razor anamorphic glint + thin golden shock ring.</summary>
        public void SpawnBladeClashExplosion(Vector3 clashPt)
        {
            Color clashGold = new Color(4.2f, 2.8f, 0.95f, 1f);
            SpawnStateRing(clashPt, clashGold, 0.16f, 1.12f, 0.26f);
            SpawnFlipbook(flashCorePool, clashPt + new Vector3(0f, 0f, -0.40f), new Color(4.8f, 3.8f, 2.0f, 1f), 0.20f, 0.56f, 0.20f, Vector3.zero);
            SpawnShockwaveDistortion(clashPt, clashGold, maxScale: 1.15f, strength: 0.050f, duration: 0.24f);
            EmitDirectionalSparks(clashPt, Vector3.up * 0.55f, radial: true, count: 72, minSpeed: 5.2f, maxSpeed: 12.6f,
                colA: new Color(1.0f, 0.96f, 0.72f, 1f), colB: new Color(1.0f, 0.50f, 0.10f, 1f));
        }

        /// <summary>SF4 unmistakable Unblockable / Full Iaido Charge compact fiery crimson-ember warning glint & hairline ring.</summary>
        public void SpawnUnblockableGlint(Vector3 pos)
        {
            Color warnCol = new Color(4.6f, 0.28f, 0.05f, 1f);
            SpawnStateRing(pos, warnCol, 0.14f, 0.76f, 0.26f);
            SpawnFlipbook(flashCorePool, pos + new Vector3(0f, 0f, -0.38f), new Color(5.0f, 0.72f, 0.18f, 1f), 0.14f, 0.38f, 0.22f, Vector3.zero);
        }

        /// <summary>SF4 unbreakable Hyper-Armor razor platinum-white pulse halo around torso.</summary>
        public void SpawnHyperArmorPulse(Vector3 torsoPos)
        {
            Color steelWhite = new Color(2.4f, 2.8f, 3.4f, 1f);
            SpawnStateRing(torsoPos, steelWhite, 0.28f, 1.05f, 0.24f);
        }

        /// <summary>Dramatic KO Finisher burst: double shock rings + heavy refraction dome + dense spark fountain + hero energy plume + ground fissure.</summary>
        public void SpawnKoFinisherBurst(Vector3 contactPt, Vector3 groundPos, float facing, HeroId atkHero)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(atkHero);
            SpawnStateRing(contactPt, new Color(4.6f, 3.4f, 1.6f, 1f), 0.25f, 2.35f, 0.44f);
            SpawnStateRing(contactPt, sig * 1.4f, 0.18f, 1.75f, 0.36f);
            SpawnFlipbook(flashCorePool, contactPt + new Vector3(0f, 0f, -0.40f), new Color(5.2f, 4.4f, 3.2f, 1f), 0.28f, 0.78f, 0.28f, Vector3.zero);
            SpawnShockwaveDistortion(contactPt, sig, maxScale: 2.0f, strength: 0.075f, duration: 0.40f);
            EmitDirectionalSparks(contactPt, new Vector3(facing, 0.35f, 0f), radial: true, count: 84, minSpeed: 5.0f, maxSpeed: 13.5f,
                colA: new Color(1.0f, 0.94f, 0.68f, 1f), colB: new Color(1.0f, 0.42f, 0.08f, 1f));
            SpawnShadowSmokePlume(contactPt, sig, smokeCount: 24, emberCount: 38, spreadRadius: 0.90f);
            SpawnGroundFissure(groundPos, facing, sig, scale: 1.55f, duration: 2.0f);
        }

        /// <summary>Lightweight ambient GPU aura particles emitted every few ticks for Shadow Beast, Monkey Aura, or Dark Incarnation.</summary>
        public void SpawnAmbientHeroAuraTick(Vector3 center, HeroId hero, bool isBeastForm)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            if (isBeastForm)
            {
                SpawnShadowSmokePlume(center, new Color(1.6f, 0.45f, 2.8f, 1f), smokeCount: 3, emberCount: 6, spreadRadius: 0.48f);
            }
            else if (hero == HeroId.SunDeng)
            {
                EmitDirectionalSparks(center, Vector3.up * 0.6f, radial: true, count: 4, minSpeed: 0.8f, maxSpeed: 2.2f,
                    colA: new Color(1.0f, 0.92f, 0.48f, 1f), colB: new Color(1.0f, 0.68f, 0.16f, 1f));
            }
            else
            {
                SpawnShadowSmokePlume(center, sig, smokeCount: 2, emberCount: 5, spreadRadius: 0.42f);
            }
        }

        private void EmitDirectionalSparks(Vector3 pos, Vector3 biasDir, bool radial, int count, float minSpeed, float maxSpeed, Color colA, Color colB)
        {
            if (gpuSparkSystem == null) return;
            Vector3 burstPos = pos + new Vector3(0f, 0f, -0.36f);
            var emitParams = new ParticleSystem.EmitParams
            {
                position = burstPos,
                applyShapeToPosition = true
            };
            for (int i = 0; i < count; i++)
            {
                Vector3 dir = Random.onUnitSphere;
                if (!radial && biasDir.sqrMagnitude > 0.01f)
                {
                    dir = (dir * 0.65f + biasDir.normalized * 1.15f).normalized;
                }
                dir.y = dir.y * 0.78f + 0.34f;
                dir.z *= 0.28f;
                emitParams.velocity = dir.normalized * Random.Range(minSpeed, maxSpeed);
                emitParams.startSize = Random.Range(0.024f, 0.056f);
                emitParams.startLifetime = Random.Range(0.24f, 0.54f);
                emitParams.startColor = Color.Lerp(colA, colB, Random.value);
                gpuSparkSystem.Emit(emitParams, 1);
            }
        }

        /// <summary>Steps all VFX pools + GPU particles using unscaled deltaTime so super-flash bursts animate smoothly at 60 FPS!</summary>
        public void StepUnscaled(float unscaledDt, Camera cam)
        {
            StepList(slashPool, unscaledDt, cam);
            StepList(distortPool, unscaledDt, cam);
            StepList(flashCorePool, unscaledDt, cam);
            StepList(ringPool, unscaledDt, cam);
            StepList(inkPool, unscaledDt, cam);
            StepList(lightningPool, unscaledDt, cam);
            StepList(cloudPool, unscaledDt, cam);
            StepList(beamPool, unscaledDt, cam);
            StepList(fissurePool, unscaledDt, cam);

            if (gpuSparkSystem != null) gpuSparkSystem.Simulate(unscaledDt, true, false, false);
            if (gpuShadowSmokeSystem != null) gpuShadowSmokeSystem.Simulate(unscaledDt, true, false, false);
            if (gpuShadowEmberSystem != null) gpuShadowEmberSystem.Simulate(unscaledDt, true, false, false);
        }

        private static void StepList(List<ActiveInstance> list, float dt, Camera cam)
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
                if (inst.fadeAlpha)
                {
                    float a = Mathf.Clamp01(1f - t * t);
                    Color c = inst.baseTint;
                    c.a *= a;
                    inst.mpb.SetColor(TintProp, c);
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
            inst.mpb.SetColor(TintProp, hdrTint);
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
            mat.SetFloat("_SrcBlend", (float)UnityEngine.Rendering.BlendMode.SrcAlpha);
            mat.SetFloat("_DstBlend", (float)(additive ? UnityEngine.Rendering.BlendMode.One : UnityEngine.Rendering.BlendMode.OneMinusSrcAlpha));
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
            mat.SetFloat("_SrcBlend", (float)UnityEngine.Rendering.BlendMode.SrcAlpha);
            mat.SetFloat("_DstBlend", (float)(additive ? UnityEngine.Rendering.BlendMode.One : UnityEngine.Rendering.BlendMode.OneMinusSrcAlpha));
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
                    // Razor-sharp glowing needle streak along X (stretched along velocity by Unity Stretched Billboard!)
                    float dist = Mathf.Sqrt(dx * dx + dy * dy * 4.8f);
                    float a = Mathf.Pow(Mathf.Clamp01(1f - dist), 1.9f);
                    cols[y * size + x] = new Color(1f, 0.98f, 0.92f, a);
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static Texture2D BuildSoftRadialSmokeTexture(int size)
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
                    cols[y * size + x] = new Color(1f, 1f, 1f, a);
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
                    // Razor pinpoint core + sleek 4-point anamorphic lens flare spikes (ZERO fuzzy snowball!)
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
                    // Single razor-thin hairline shockwave ring (NO thick concentric bullseye donut!)
                    float hairline = Mathf.Exp(-Mathf.Pow((r - 0.84f) / 0.022f, 2f));
                    float innerVeil = Mathf.Exp(-Mathf.Pow((r - 0.77f) / 0.065f, 2f)) * 0.22f;
                    float wisps = 0.70f + 0.30f * Mathf.Sin(ang * 9f + 0.6f) * Mathf.Sin(ang * 5f);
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
                    float u = (x + 0.5f) / size * 2f - 1f; // -1..+1 across bolt width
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

            // Main jagged crackling trunk from sky (+0.52) down to arena floor (-0.48)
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
            // Dual-layer razor bolt: saturated outer electric corona + blazing white-hot jagged core!
            AddBoltChain(trunk, baseHalfWidth: 0.044f, zOffset: 0.01f, new Color(0.85f, 0.88f, 1.0f, 0.48f));
            AddBoltChain(trunk, baseHalfWidth: 0.015f, zOffset: -0.01f, new Color(1.0f, 1.0f, 1.0f, 1.0f));

            // 5 crisp branching angular sub-forks shooting outward & downward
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
    }
}
