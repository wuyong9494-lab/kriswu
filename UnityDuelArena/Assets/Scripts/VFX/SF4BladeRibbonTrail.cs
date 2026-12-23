using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Zero-GC, zero-mesh-Clear dynamic 3D weapon blade ribbon trail attached directly to a fighter's real weapon base/tip bones.
    /// - Uses `BladeRift/URP/SF4_BladeSlash3D` (`_IsRibbonTrail = 1`) + `T_VFX_SlashNoiseFlow` so every weapon swing
    ///   draws a gritty Shadow Fight 4 dark sumi-e ink wake + razor-hot forged-steel edge (ZERO plastic neon tape!).
    /// - Updates fixed-size vertex/UV/color buffers in-place with pre-baked topology and collapsed degenerate tail triangles
    ///   so Metal NEVER reallocates vertex/index buffers mid-fight!
    /// </summary>
    public sealed class SF4BladeRibbonTrail
    {
        private struct Sample
        {
            public Vector3 basePos;
            public Vector3 tipPos;
            public float age;
        }

        private const int MaxSamples = 14;
        private const int SubSteps = 3; // 3x Catmull-Rom subdivision -> up to 40 silky-smooth ribbon rings (zero polygonal edges!)
        private const int MaxRings = (MaxSamples - 1) * SubSteps + 1;
        private const int FixedVertCount = MaxRings * 2;
        private const float TeleportGuardDistSq = 3.24f; // 1.80m discontinuity threshold (prevents flash-step smears!)

        public readonly GameObject Root;
        public int ActiveVertexCount { get; private set; }
        public int TotalSamplesEmitted { get; private set; }

        private readonly Mesh mesh;
        private readonly MeshRenderer meshRenderer;
        private readonly Material material;

        private readonly Sample[] samples = new Sample[MaxSamples];
        private int sampleCount;

        private readonly Vector3[] verts = new Vector3[FixedVertCount];
        private readonly Vector2[] uvs = new Vector2[FixedVertCount];
        private readonly Color[] colors = new Color[FixedVertCount];
        private readonly int[] tris = new int[(MaxRings - 1) * 6];

        private Color activeEdgeColor = new Color(0.55f, 1.35f, 2.10f, 1f);
        private Color activeCoreColor = new Color(2.15f, 2.05f, 1.85f, 1f);
        private float sampleLifetime = 0.20f;

        private static readonly int CoreColorProp = Shader.PropertyToID("_CoreColor");
        private static readonly int EdgeColorProp = Shader.PropertyToID("_EdgeColor");
        private static readonly int IsRibbonProp = Shader.PropertyToID("_IsRibbonTrail");

        public SF4BladeRibbonTrail(Transform parent, string name)
        {
            Root = new GameObject(name);
            Root.transform.SetParent(parent, false);
            Root.transform.position = Vector3.zero;
            Root.transform.rotation = Quaternion.identity;

            mesh = new Mesh { name = $"{name}_Mesh" };
            mesh.MarkDynamic();

            // Pre-bake fixed index topology ONCE so StepAndRebuild NEVER calls mesh.Clear() or reallocates index buffers!
            int ti = 0;
            for (int r = 0; r < MaxRings - 1; r++)
            {
                int a = r * 2;
                int b = a + 1;
                int c = a + 2;
                int d = a + 3;
                tris[ti++] = a; tris[ti++] = b; tris[ti++] = c;
                tris[ti++] = b; tris[ti++] = d; tris[ti++] = c;
            }
            mesh.SetVertices(verts);
            mesh.SetUVs(0, uvs);
            mesh.SetColors(colors);
            mesh.SetTriangles(tris, 0, calculateBounds: false);
            mesh.bounds = new Bounds(new Vector3(0f, 1.4f, 0f), new Vector3(14f, 6f, 4f));

            var mf = Root.AddComponent<MeshFilter>();
            mf.sharedMesh = mesh;

            meshRenderer = Root.AddComponent<MeshRenderer>();
            meshRenderer.shadowCastingMode = ShadowCastingMode.Off;
            meshRenderer.receiveShadows = false;

            var slashNoise = Resources.Load<Texture2D>("VFX/Textures/T_VFX_SlashNoiseFlow");
            Shader sh = Shader.Find("BladeRift/URP/SF4_BladeSlash3D")
                ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Unlit");
            material = new Material(sh) { name = $"{name}_Mat" };
            material.renderQueue = 3012; // Strictly above dark smoke (3005) and fissures (3008), below bright sparks (3025)
            if (slashNoise != null && material.HasProperty("_NoiseTex")) material.SetTexture("_NoiseTex", slashNoise);
            if (material.HasProperty(IsRibbonProp)) material.SetFloat(IsRibbonProp, 1.0f);
            if (material.HasProperty("_InkColor")) material.SetColor("_InkColor", new Color(0.03f, 0.04f, 0.06f, 1f));
            if (material.HasProperty("_ScrollSpeed")) material.SetVector("_ScrollSpeed", new Vector4(-2.2f, 0.18f, 0f, 0f));
            ApplyMaterialColors();
            meshRenderer.sharedMaterial = material;

            Root.SetActive(false);
        }

        private void ApplyMaterialColors()
        {
            if (material == null) return;
            // Upload true linear HDR directly via SetVector (avoids Material.SetColor double-gamma blowout & preserves URP SRP Batcher!)
            material.SetVector(CoreColorProp, new Vector4(activeCoreColor.r, activeCoreColor.g, activeCoreColor.b, 1f));
            material.SetVector(EdgeColorProp, new Vector4(activeEdgeColor.r, activeEdgeColor.g, activeEdgeColor.b, 1f));
        }

        private bool tipOnly;
        private bool tapered;
        private float brushWidth;
        public void SetStyle(Color hdrEdgeColor, float lifetimeSec, Color? coreOverride = null,
            bool narrow = false, bool taper = false, float strokeWidth = 0f)
        {
            tipOnly = narrow;
            brushWidth = strokeWidth;
            // This renderer also handles the rider intro. Restore its original
            // brush when a court round ends or a new intro starts.
            if (tapered != taper)
            {
                tapered = taper;
                if (material.HasProperty(IsRibbonProp))
                    material.SetFloat(IsRibbonProp, taper ? 2f : 1f);
            }
            // Keep HDR edge peak cleanly saturated under true HDR ACES tonemapping
            float maxC = Mathf.Max(1f, Mathf.Max(hdrEdgeColor.r, Mathf.Max(hdrEdgeColor.g, hdrEdgeColor.b)));
            float cap = maxC > 2.65f ? (2.65f / maxC) : 1f;
            activeEdgeColor = new Color(hdrEdgeColor.r * cap, hdrEdgeColor.g * cap, hdrEdgeColor.b * cap, 1f);
            if (coreOverride.HasValue)
            {
                activeCoreColor = coreOverride.Value;
            }
            else
            {
                bool isCrimson = hdrEdgeColor.r > 1.75f && hdrEdgeColor.g < 0.48f && hdrEdgeColor.b < 0.40f;
                activeCoreColor = isCrimson
                    ? new Color(2.75f, 0.52f, 0.18f, 1f)
                    : Color.Lerp(new Color(2.15f, 2.08f, 1.92f, 1f), activeEdgeColor * 1.15f, 0.25f);
            }
            sampleLifetime = Mathf.Clamp(lifetimeSec, 0.11f, 0.36f);
            ApplyMaterialColors();
        }

        public void PushSegment(Vector3 basePos, Vector3 tipPos)
        {
            if ((tipPos - basePos).sqrMagnitude < 0.01f) return;
            if (sampleCount > 0)
            {
                float tipMove = (tipPos - samples[0].tipPos).sqrMagnitude;
                float baseMove = (basePos - samples[0].basePos).sqrMagnitude;
                // Teleport / flash-step discontinuity guard (prevents 3m ribbon smears across the arena!)
                if (tipMove > TeleportGuardDistSq || baseMove > TeleportGuardDistSq)
                {
                    sampleCount = 0;
                }
                else if (tipMove < 0.0004f && baseMove < 0.0004f)
                {
                    samples[0].age = 0f;
                    return;
                }
            }

            int shiftLimit = Mathf.Min(sampleCount, MaxSamples - 1);
            for (int i = shiftLimit; i > 0; i--)
            {
                samples[i] = samples[i - 1];
            }
            samples[0] = new Sample
            {
                basePos = basePos,
                tipPos = tipPos,
                age = 0f
            };
            if (sampleCount < MaxSamples) sampleCount++;
            TotalSamplesEmitted++;
        }

        // Read the display sweep at the part of the blade that touched the
        // target. Sampling collision history here would advance the next hit test.
        internal Vector3 CutTravel(Vector3 contact)
        {
            if (sampleCount < 2 || samples[0].age > .05f || samples[1].age > .10f)
                return Vector3.zero;
            var now = samples[0];
            var then = samples[1];
            Vector3 axis = now.tipPos - now.basePos;
            float t = Mathf.Clamp01(Vector3.Dot(contact-now.basePos, axis) / Mathf.Max(.0001f, axis.sqrMagnitude));
            return Vector3.Lerp(now.basePos-then.basePos, now.tipPos-then.tipPos, t);
        }

        public void Clear()
        {
            sampleCount = 0;
            ActiveVertexCount = 0;
            if (Root != null && Root.activeSelf) Root.SetActive(false);
        }

        public void StepAndRebuild(float dt)
        {
            if (sampleCount == 0)
            {
                ActiveVertexCount = 0;
                if (Root != null && Root.activeSelf) Root.SetActive(false);
                return;
            }

            if (dt > 0f)
            {
                int alive = 0;
                for (int i = 0; i < sampleCount; i++)
                {
                    samples[i].age += dt;
                    if (samples[i].age < sampleLifetime)
                    {
                        alive = i + 1;
                    }
                }
                sampleCount = alive;
            }

            if (sampleCount < 2)
            {
                ActiveVertexCount = 0;
                if (Root != null && Root.activeSelf) Root.SetActive(false);
                return;
            }

            Root.transform.SetPositionAndRotation(Vector3.zero, Quaternion.identity);

            int ringCount = 0;
            Vector3 lastBase = samples[sampleCount - 1].basePos;
            Vector3 lastTip = samples[sampleCount - 1].tipPos;
            for (int i = 0; i < sampleCount - 1; i++)
            {
                int i0 = Mathf.Max(0, i - 1);
                int i1 = i;
                int i2 = i + 1;
                int i3 = Mathf.Min(sampleCount - 1, i + 2);

                int steps = (i == sampleCount - 2) ? SubSteps + 1 : SubSteps;
                for (int s = 0; s < steps; s++)
                {
                    if (ringCount >= MaxRings) break;
                    float t = (float)s / SubSteps;
                    Vector3 bPos = CatmullRom(samples[i0].basePos, samples[i1].basePos, samples[i2].basePos, samples[i3].basePos, t);
                    Vector3 tPos = CatmullRom(samples[i0].tipPos, samples[i1].tipPos, samples[i2].tipPos, samples[i3].tipPos, t);
                    float age = Mathf.Lerp(samples[i1].age, samples[i2].age, t);

                    bPos.z -= 0.04f;
                    tPos.z -= 0.08f;

                    float lifeFade = Mathf.Clamp01(1f - age / sampleLifetime);
                    float smoothFade = Mathf.Pow(lifeFade, 1.35f);
                    // Auto-clamp double-ended polearms (Sun Deng 1.87m staff) to leading half so spins NEVER collapse into bowties!
                    float span = Vector3.Distance(bPos, tPos);
                    float innerFrac = span > 1.55f ? 0.54f : (tipOnly ? 0.48f : 0.22f);
                    // Draw only the outer steel. A gliding point leaves a hairline,
                    // the fast middle of a cut opens up, then the old end tapers.
                    if (brushWidth > 0f)
                    {
                        float travel = Vector3.Distance(samples[i1].tipPos, samples[i2].tipPos);
                        float weight = Mathf.SmoothStep(.38f, 1f, Mathf.InverseLerp(.04f, .33f, travel));
                        innerFrac = 1f - brushWidth * weight * Mathf.SmoothStep(.08f, 1f, lifeFade);
                    }
                    Vector3 wakeInner = Vector3.Lerp(bPos, tPos, innerFrac);

                    int vi = ringCount * 2;
                    verts[vi] = wakeInner;
                    verts[vi + 1] = tPos;
                    lastBase = wakeInner;
                    lastTip = tPos;

                    float u = 1f - (float)(i * SubSteps + s) / Mathf.Max(1, (sampleCount - 1) * SubSteps);
                    uvs[vi] = new Vector2(u, 0f);
                    uvs[vi + 1] = new Vector2(u, 1f);

                    colors[vi] = new Color(1f, 1f, 1f, smoothFade * 0.80f);
                    colors[vi + 1] = new Color(1f, 1f, 1f, smoothFade);
                    ringCount++;
                }
            }

            if (ringCount < 2)
            {
                ActiveVertexCount = 0;
                if (Root != null && Root.activeSelf) Root.SetActive(false);
                return;
            }

            // Collapse unused tail rings cleanly to last degenerate vertex (zero mesh.Clear(), zero Metal buffer re-alloc!)
            for (int r = ringCount; r < MaxRings; r++)
            {
                int vi = r * 2;
                verts[vi] = lastBase;
                verts[vi + 1] = lastTip;
                uvs[vi] = Vector2.zero;
                uvs[vi + 1] = new Vector2(0f, 1f);
                colors[vi] = Color.clear;
                colors[vi + 1] = Color.clear;
            }

            mesh.SetVertices(verts);
            mesh.SetUVs(0, uvs);
            mesh.SetColors(colors);

            ActiveVertexCount = ringCount * 2;
            if (!Root.activeSelf) Root.SetActive(true);
        }

        public void Dispose()
        {
            DestroySafe(mesh);
            DestroySafe(material);
            DestroySafe(Root);
        }

        private static Vector3 CatmullRom(Vector3 p0, Vector3 p1, Vector3 p2, Vector3 p3, float t)
        {
            float t2 = t * t;
            float t3 = t2 * t;
            return 0.5f * (
                (2f * p1)
                + (-p0 + p2) * t
                + (2f * p0 - 5f * p1 + 4f * p2 - p3) * t2
                + (-p0 + 3f * p1 - 3f * p2 + p3) * t3
            );
        }

        private static void DestroySafe(Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Object.Destroy(obj);
            else Object.DestroyImmediate(obj);
        }
    }
}
