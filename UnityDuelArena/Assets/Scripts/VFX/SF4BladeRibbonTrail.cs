using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// Zero-GC dynamic 3D weapon blade ribbon trail attached directly to a fighter's real weapon base/tip bones.
    /// - Samples true `(weaponBase, weaponTip)` world positions during every active weapon swing and subdivides
    ///   adjacent samples via smooth Catmull-Rom interpolation so even fast heavy swings draw a razor-smooth,
    ///   curved luminous steel-and-energy ribbon following the exact odachi / greatsword / Jingu Bang / claw path!
    /// - Renders with `BladeRift/URP/SF4_FlipbookVFX` (additive HDR premultiplied bloom, zero new shader compile cost).
    /// </summary>
    public sealed class SF4BladeRibbonTrail
    {
        private struct Sample
        {
            public Vector3 basePos;
            public Vector3 tipPos;
            public float age;
        }

        private const int MaxSamples = 18;
        private const int SubSteps = 2; // 2x Catmull-Rom subdivision -> up to 35 ultra-smooth ribbon rings
        private const int MaxRings = (MaxSamples - 1) * SubSteps + 1;

        public readonly GameObject Root;
        public int ActiveVertexCount { get; private set; }
        public int TotalSamplesEmitted { get; private set; }

        private readonly Mesh mesh;
        private readonly MeshRenderer meshRenderer;
        private readonly Material material;
        private readonly MaterialPropertyBlock mpb;
        private readonly Texture2D ribbonTex;

        private readonly Sample[] samples = new Sample[MaxSamples];
        private int sampleCount;

        private readonly Vector3[] verts = new Vector3[MaxRings * 2];
        private readonly Vector2[] uvs = new Vector2[MaxRings * 2];
        private readonly Color[] colors = new Color[MaxRings * 2];
        private readonly int[] tris = new int[(MaxRings - 1) * 6];

        private Color activeHdrColor = new Color(1.8f, 2.2f, 2.8f, 1f);
        private float sampleLifetime = 0.19f;

        private static readonly int TintProp = Shader.PropertyToID("_Tint");
        private static readonly int GridProp = Shader.PropertyToID("_Grid");
        private static readonly int ProgressProp = Shader.PropertyToID("_Progress");
        private static readonly int SoftFadeProp = Shader.PropertyToID("_SoftFade");

        public SF4BladeRibbonTrail(Transform parent, string name)
        {
            Root = new GameObject(name);
            Root.transform.SetParent(parent, false);
            Root.transform.position = Vector3.zero;
            Root.transform.rotation = Quaternion.identity;

            mesh = new Mesh { name = $"{name}_Mesh" };
            mesh.MarkDynamic();

            var mf = Root.AddComponent<MeshFilter>();
            mf.sharedMesh = mesh;

            meshRenderer = Root.AddComponent<MeshRenderer>();
            meshRenderer.shadowCastingMode = ShadowCastingMode.Off;
            meshRenderer.receiveShadows = false;

            ribbonTex = BuildRibbonStreakTexture(64);
            Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX") ?? Shader.Find("Universal Render Pipeline/Unlit");
            material = new Material(sh) { name = $"{name}_Mat" };
            if (material.HasProperty("_MainTex")) material.SetTexture("_MainTex", ribbonTex);
            if (material.HasProperty(GridProp)) material.SetVector(GridProp, new Vector4(1f, 1f, 0f, 0f));
            if (material.HasProperty(ProgressProp)) material.SetFloat(ProgressProp, 0f);
            if (material.HasProperty(SoftFadeProp)) material.SetFloat(SoftFadeProp, 0.16f);
            if (material.HasProperty("_SrcBlend")) material.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (material.HasProperty("_DstBlend")) material.SetFloat("_DstBlend", (float)BlendMode.One);
            meshRenderer.sharedMaterial = material;

            mpb = new MaterialPropertyBlock();
            Root.SetActive(false);
        }

        public void SetStyle(Color hdrColor, float lifetimeSec)
        {
            activeHdrColor = hdrColor;
            sampleLifetime = Mathf.Clamp(lifetimeSec, 0.10f, 0.36f);
        }

        /// <summary>Appends a live world-space weapon segment `(basePos, tipPos)` when tip has moved measurably.</summary>
        public void PushSegment(Vector3 basePos, Vector3 tipPos)
        {
            if ((tipPos - basePos).sqrMagnitude < 0.01f) return;
            if (sampleCount > 0)
            {
                float tipMove = (tipPos - samples[0].tipPos).sqrMagnitude;
                float baseMove = (basePos - samples[0].basePos).sqrMagnitude;
                if (tipMove < 0.0004f && baseMove < 0.0004f)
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

        public void Clear()
        {
            sampleCount = 0;
            ActiveVertexCount = 0;
            if (Root != null && Root.activeSelf) Root.SetActive(false);
        }

        /// <summary>Ages existing ribbon samples and rebuilds the Catmull-Rom smoothed dynamic world-space blade ribbon.</summary>
        public void StepAndRebuild(float dt)
        {
            if (sampleCount == 0)
            {
                ActiveVertexCount = 0;
                if (Root != null && Root.activeSelf) Root.SetActive(false);
                return;
            }

            // Advance ages & prune expired tail samples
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

            if (sampleCount < 2)
            {
                ActiveVertexCount = 0;
                if (Root != null && Root.activeSelf) Root.SetActive(false);
                return;
            }

            // Enforce world-origin alignment so world-space weapon bone samples map 1:1 even if parent transforms move
            Root.transform.SetPositionAndRotation(Vector3.zero, Quaternion.identity);

            // Build Catmull-Rom subdivided smooth rings from newest (head, u=1) to oldest (tail, u=0)
            int ringCount = 0;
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

                    // Subtle camera-toward Z bias so the ribbon stays crisp over dark armor silhouettes without self-clipping
                    bPos.z -= 0.06f;
                    tPos.z -= 0.10f;

                    float lifeFade = Mathf.Clamp01(1f - age / sampleLifetime);
                    float smoothFade = Mathf.Pow(lifeFade, 1.15f);

                    // Cover 86% of full forged blade span for an unmistakable sweeping martial-arts arc
                    Vector3 wakeInner = Vector3.Lerp(bPos, tPos, 0.14f);

                    int vi = ringCount * 2;
                    verts[vi] = wakeInner;
                    verts[vi + 1] = tPos;

                    float u = 1f - (float)(i * SubSteps + s) / Mathf.Max(1, (sampleCount - 1) * SubSteps);
                    uvs[vi] = new Vector2(u, 0f);
                    uvs[vi + 1] = new Vector2(u, 1f);

                    // Inner edge silky hero energy wake, outer blade tip razor-bright white-hot HDR core!
                    colors[vi] = new Color(0.85f, 0.94f, 1.0f, smoothFade * 0.74f);
                    colors[vi + 1] = new Color(1.0f, 1.0f, 1.0f, smoothFade * 1.0f);
                    ringCount++;
                }
            }

            if (ringCount < 2)
            {
                ActiveVertexCount = 0;
                if (Root != null && Root.activeSelf) Root.SetActive(false);
                return;
            }

            int triCount = 0;
            for (int r = 0; r < ringCount - 1; r++)
            {
                int a = r * 2;
                int b = a + 1;
                int c = a + 2;
                int d = a + 3;
                tris[triCount++] = a; tris[triCount++] = b; tris[triCount++] = c;
                tris[triCount++] = b; tris[triCount++] = d; tris[triCount++] = c;
            }

            // Zero out unused trailing indices cleanly
            for (int k = triCount; k < tris.Length; k++) tris[k] = 0;

            mesh.Clear();
            mesh.SetVertices(verts, 0, ringCount * 2);
            mesh.SetUVs(0, uvs, 0, ringCount * 2);
            mesh.SetColors(colors, 0, ringCount * 2);
            mesh.SetTriangles(tris, 0, triCount, 0, true);
            mesh.RecalculateBounds();

            mpb.SetColor(TintProp, activeHdrColor);
            meshRenderer.SetPropertyBlock(mpb);
            ActiveVertexCount = ringCount * 2;
            if (!Root.activeSelf) Root.SetActive(true);
        }

        public void Dispose()
        {
            DestroySafe(mesh);
            DestroySafe(material);
            DestroySafe(ribbonTex);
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

        private static float SmoothRange(float edge0, float edge1, float x)
        {
            float t = Mathf.Clamp01((x - edge0) / (edge1 - edge0));
            return t * t * (3f - 2f * t);
        }

        private static Texture2D BuildRibbonStreakTexture(int size)
        {
            var tex = new Texture2D(size, size, TextureFormat.RGBA32, false)
            {
                wrapMode = TextureWrapMode.Clamp,
                filterMode = FilterMode.Bilinear
            };
            Color[] cols = new Color[size * size];
            for (int y = 0; y < size; y++)
            {
                float v = (y + 0.5f) / size; // 0 = inner wake, 1 = razor-sharp outer blade edge
                // Razor-bright forged-steel outer tip + silky aerodynamic wind-shear filaments across full blade width
                float outerEdge = SmoothRange(0.72f, 0.93f, v) * SmoothRange(1.0f, 0.955f, v);
                float midStreak = Mathf.Pow(Mathf.Sin(v * Mathf.PI), 1.10f) * (0.52f + 0.30f * Mathf.Sin(v * 20f) * Mathf.Sin(v * 20f));
                for (int x = 0; x < size; x++)
                {
                    float u = (x + 0.5f) / size; // 0 = oldest tail, 1 = newest live blade head
                    float headTaper = SmoothRange(1.0f, 0.94f, u);
                    float tailTaper = SmoothRange(0.0f, 0.28f, u);
                    float streakMask = Mathf.Clamp01((outerEdge * 1.35f + midStreak * 0.62f) * headTaper * tailTaper);
                    float core = Mathf.Clamp01(outerEdge * 1.45f);
                    cols[y * size + x] = new Color(
                        Mathf.Lerp(0.72f, 1.0f, core),
                        Mathf.Lerp(0.86f, 1.0f, core),
                        1.0f,
                        streakMask
                    );
                }
            }
            tex.SetPixels(cols);
            tex.Apply(false, true);
            return tex;
        }

        private static void DestroySafe(Object obj)
        {
            if (obj == null) return;
            if (Application.isPlaying) Object.Destroy(obj);
            else Object.DestroyImmediate(obj);
        }
    }
}
