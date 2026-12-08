using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Zero-GC pre-allocated URP VFX pool driving genuine 3D curved slash meshes,
    /// screen-space shockwave refraction domes (_CameraOpaqueTexture), 8x8 flipbook bursts
    /// (forged-steel sparks, shadow ink, dark lightning, golden somersault clouds),
    /// 3D erupted ground fissures, and volumetric Phase-2 Ultimate sky beams.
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
            public Vector3 velocity;
        }

        private Mesh crescentMesh;
        private Mesh wideArcMesh;
        private Mesh shockwaveDomeMesh;
        private Mesh fissureMesh;
        private Mesh skyBeamMesh;
        private Mesh quadMesh;

        private Material slashMat;
        private Material distortionMat;
        private Material sparkFlipbookMat;
        private Material inkFlipbookMat;
        private Material lightningFlipbookMat;
        private Material cloudFlipbookMat;
        private Material beamMat;

        private readonly List<ActiveInstance> slashPool = new();
        private readonly List<ActiveInstance> distortPool = new();
        private readonly List<ActiveInstance> sparkPool = new();
        private readonly List<ActiveInstance> inkPool = new();
        private readonly List<ActiveInstance> lightningPool = new();
        private readonly List<ActiveInstance> cloudPool = new();
        private readonly List<ActiveInstance> beamPool = new();
        private readonly List<ActiveInstance> fissurePool = new();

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

            var slashNoise = Resources.Load<Texture2D>("VFX/Textures/T_VFX_SlashNoiseFlow");
            var shockNormal = Resources.Load<Texture2D>("VFX/Textures/T_VFX_ShockwaveNormal");
            var sparkAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_SparkBurst_8x8");
            var inkAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_InkShadow_8x8");
            var lightningAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_Lightning_8x8");
            var cloudAtlas = Resources.Load<Texture2D>("VFX/Textures/T_VFX_GoldenCloud_8x8");

            slashMat = MakeMaterial("BladeRift/URP/SF4_BladeSlash3D", "_NoiseTex", slashNoise);
            distortionMat = MakeMaterial("BladeRift/URP/SF4_ShockwaveDistortion", "_DistortNormal", shockNormal);
            sparkFlipbookMat = MakeFlipbookMaterial(sparkAtlas, additive: true);
            inkFlipbookMat = MakeFlipbookMaterial(inkAtlas, additive: false);
            lightningFlipbookMat = MakeFlipbookMaterial(lightningAtlas, additive: true);
            cloudFlipbookMat = MakeFlipbookMaterial(cloudAtlas, additive: false);
            beamMat = MakeMaterial("BladeRift/URP/SF4_BladeSlash3D", "_NoiseTex", slashNoise);

            AllocatePool(slashPool, "Slash3D", crescentMesh, slashMat, 12);
            AllocatePool(distortPool, "ShockwaveDistort", shockwaveDomeMesh, distortionMat, 8);
            AllocatePool(sparkPool, "SparkFlipbook", quadMesh, sparkFlipbookMat, 16);
            AllocatePool(inkPool, "InkFlipbook", quadMesh, inkFlipbookMat, 18);
            AllocatePool(lightningPool, "LightningFlipbook", quadMesh, lightningFlipbookMat, 10);
            AllocatePool(cloudPool, "CloudFlipbook", quadMesh, cloudFlipbookMat, 16);
            AllocatePool(beamPool, "SkyBeam3D", skyBeamMesh, beamMat, 4);
            AllocatePool(fissurePool, "GroundFissure3D", fissureMesh, slashMat, 6);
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
            inst.endScale = scale * 1.18f;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.velocity = Vector3.zero;
            inst.mpb.SetColor(CoreColorProp, Color.white * 2.8f);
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
            // Point the hemisphere +Y pole toward the -Z camera so it reads as a crisp circular spatial ripple
            inst.go.transform.SetPositionAndRotation(pos + new Vector3(0f, 0f, -0.14f), Quaternion.Euler(-90f, 0f, 0f));
            inst.startScale = 0.16f;
            inst.endScale = Mathf.Min(maxScale, 2.0f);
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.velocity = Vector3.zero;
            inst.mpb.SetColor(RingTintProp, hdrTint * 0.28f);
            inst.mpb.SetFloat(DistortStrengthProp, strength);
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * inst.startScale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        public void SpawnSparkImpact(Vector3 pos, Color hdrTint, float scale = 1.35f, float duration = 0.34f, bool heavy = false)
        {
            // Blend forged-steel hot white-gold core with hero signature tint for authentic metallic clash sparks
            Color sparkTint = Color.Lerp(hdrTint, new Color(2.85f, 2.25f, 1.30f, 1f), 0.58f);
            SpawnFlipbook(sparkPool, pos + new Vector3(0f, 0f, -0.26f), sparkTint * (heavy ? 1.55f : 1.25f), scale * 0.65f, scale * 1.05f, duration, Vector3.zero);
            if (heavy)
            {
                SpawnShockwaveDistortion(pos, hdrTint, maxScale: 0.88f, strength: 0.040f, duration: 0.20f);
            }
            else
            {
                SpawnShockwaveDistortion(pos, hdrTint, maxScale: 0.56f, strength: 0.022f, duration: 0.14f);
            }
        }

        public void SpawnInkCloud(Vector3 pos, Color tint, float scale = 1.2f, float duration = 0.55f, Vector3 velocity = default)
        {
            SpawnFlipbook(inkPool, pos, tint, scale * 0.65f, scale * 1.45f, duration, velocity);
        }

        public void SpawnGoldenCloud(Vector3 pos, float scale = 1.45f, float duration = 0.58f, Vector3 velocity = default)
        {
            SpawnFlipbook(cloudPool, pos, new Color(1.35f, 1.18f, 0.72f, 0.95f), scale * 0.70f, scale * 1.55f, duration, velocity);
        }

        public void SpawnLightning(Vector3 pos, Color hdrTint, float heightScale = 2.4f, float duration = 0.28f)
        {
            SpawnFlipbook(lightningPool, pos, hdrTint * 2.4f, heightScale * 0.85f, heightScale, duration, Vector3.zero);
        }

        public void SpawnUltimateSuperFlash(Vector3 casterPos, HeroId hero)
        {
            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            // 1. Towering volumetric HDR sky beam (triggers real URP Bloom!)
            var beam = Acquire(beamPool);
            if (beam != null)
            {
                beam.go.transform.SetPositionAndRotation(new Vector3(casterPos.x, 0.02f, casterPos.z), Quaternion.identity);
                beam.startScale = 0.75f;
                beam.endScale = 1.45f;
                beam.duration = 0.56f;
                beam.age = 0f;
                beam.faceCamera = false;
                beam.mpb.SetColor(CoreColorProp, Color.white * 3.2f);
                beam.mpb.SetColor(EdgeColorProp, sig * 1.5f);
                beam.mpb.SetFloat(ProgressProp, 0f);
                beam.renderer.SetPropertyBlock(beam.mpb);
                beam.go.SetActive(true);
                beam.active = true;
            }
            // 2. Crisp screen-space spatial warp shockwave
            SpawnShockwaveDistortion(casterPos + Vector3.up * 1.15f, sig, maxScale: 1.95f, strength: 0.068f, duration: 0.36f);
            // 3. Radial spark detonation + dark ink swirl
            SpawnSparkImpact(casterPos + Vector3.up * 1.18f, sig, scale: 2.35f, duration: 0.45f, heavy: true);
            SpawnInkCloud(casterPos + Vector3.up * 1.0f, sig * 0.65f, scale: 2.4f, duration: 0.62f);
            if (hero == HeroId.XuXiao || hero == HeroId.LiuQuanwei)
            {
                SpawnLightning(casterPos + Vector3.up * 1.35f, sig, heightScale: 2.9f, duration: 0.38f);
            }
        }

        public void SpawnGroundFissure(Vector3 groundPos, float facing, Color hdrGlow, float scale = 1.25f, float duration = 1.8f)
        {
            var inst = Acquire(fissurePool);
            if (inst == null) return;
            // Compensate OBJ X-flip so ground fissures erupt forward in front of the slam
            inst.go.transform.SetPositionAndRotation(
                new Vector3(groundPos.x, 0.02f, groundPos.z),
                Quaternion.Euler(0f, facing >= 0 ? 180f : 0f, 0f));
            inst.startScale = scale;
            inst.endScale = scale;
            inst.duration = duration;
            inst.age = 0f;
            inst.faceCamera = false;
            inst.mpb.SetColor(CoreColorProp, hdrGlow * 2.2f);
            inst.mpb.SetColor(EdgeColorProp, hdrGlow);
            inst.mpb.SetFloat(ProgressProp, 0f);
            inst.renderer.SetPropertyBlock(inst.mpb);
            inst.go.transform.localScale = Vector3.one * scale;
            inst.go.SetActive(true);
            inst.active = true;
        }

        /// <summary>Steps all VFX pools using unscaled deltaTime so super-flash bursts animate at 60 FPS during 0.42s Time-Freeze!</summary>
        public void StepUnscaled(float unscaledDt, Camera cam)
        {
            StepList(slashPool, unscaledDt, cam);
            StepList(distortPool, unscaledDt, cam);
            StepList(sparkPool, unscaledDt, cam);
            StepList(inkPool, unscaledDt, cam);
            StepList(lightningPool, unscaledDt, cam);
            StepList(cloudPool, unscaledDt, cam);
            StepList(beamPool, unscaledDt, cam);
            StepList(fissurePool, unscaledDt, cam);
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

        private static Mesh BuildFallbackQuad()
        {
            var m = new Mesh { name = "SF4_Quad" };
            m.vertices = new[]
            {
                new Vector3(-0.5f, -0.5f, 0f),
                new Vector3(0.5f, -0.5f, 0f),
                new Vector3(0.5f, 0.5f, 0f),
                new Vector3(-0.5f, 0.5f, 0f)
            };
            m.uv = new[] { Vector2.zero, Vector2.right, Vector2.one, Vector2.up };
            m.triangles = new[] { 0, 2, 1, 0, 3, 2 };
            m.RecalculateNormals();
            return m;
        }
    }
}
