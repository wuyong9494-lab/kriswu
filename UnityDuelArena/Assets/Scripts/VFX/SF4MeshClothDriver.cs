using System;
using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    /// <summary>
    /// True 60Hz 2D/3D XPBD Tethered Skinned Vertex Cloth Simulator (0-GC per frame, Metal-safe).
    ///
    /// Brings GLB cloth submeshes that lack dedicated cloth bones (Liu Quanwei's rigid 108-vert
    /// `emperor_base_cloak`, Xu Xiao's `King_Default_cloak` tabards, Wu Yong's `Shogun_base_tie`
    /// waist tassets, and Sun Deng's `Monkeyking_arm_base_tie` sashes) to life with real gravity,
    /// aerodynamic drag, structural edge springs, MaxDistance skinning tethers, body-capsule
    /// collision backstops, stone floor clamping, and radial combat shockwave wind blasts!
    /// </summary>
    [DefaultExecutionOrder(125)]
    public sealed class SF4MeshClothDriver : MonoBehaviour
    {
        private struct EdgeConstraint
        {
            public int a;
            public int b;
            public float restLen;
        }

        private sealed class ClothSubmesh
        {
            public SkinnedMeshRenderer sourceSmr;
            public GameObject dynamicGo;
            public Mesh dynamicMesh;
            public MeshRenderer dynamicMr;
            public Transform[] bones;
            public Matrix4x4[] bindposes;

            // Welded spatial particles (prevents UV-seam tearing!)
            public int particleCount;
            public int[] vertToParticle;
            public Vector3[] bindPos;       // Particle bind-pose position (mesh local)
            public int[] primaryBone;       // Dominant skinning bone per particle
            public int[] secondaryBone;     // Secondary skinning bone per particle (-1 if single)
            public float[] primaryWeight;
            public float[] maxDistance;     // 0 = pinned collar/waist, >0 = free cloth max drift radius
            public bool isFreeCloak;        // True for back cloaks (emperor_base_cloak); allows dramatic 3D billow!

            public Vector3[] curPos;        // Live world-space Verlet particle positions
            public Vector3[] prevPos;       // Previous world-space Verlet particle positions
            public Vector3[] refPos;        // Live skinned reference world positions
            public Vector3[] outLocalVerts; // Pre-allocated output buffer written to dynamicMesh
            public EdgeConstraint[] edges;
            public bool initialized;
        }

        private readonly List<ClothSubmesh> clothMeshes = new();
        private Transform pelvisColliderBone;
        private Transform chestColliderBone;
        private Transform thighLColliderBone;
        private Transform thighRColliderBone;
        private float facingSign = 1f;
        private float windClock;
        private Vector3 pendingShockwaveOrigin;
        private float pendingShockwaveStrength;

        public float ExternalTimeScale { get; set; } = 1f;
        public int BoundClothMeshCount => clothMeshes.Count;
        public float LastMeanDynamicDisplacement { get; private set; }

        public void SetBodyColliders(Transform pelvis, Transform chest, Transform thighL, Transform thighR)
        {
            pelvisColliderBone = pelvis;
            chestColliderBone = chest;
            thighLColliderBone = thighL;
            thighRColliderBone = thighR;
        }

        public void SetFacing(float facing)
        {
            facingSign = facing >= 0f ? 1f : -1f;
        }

        /// <summary>Blasts all cloth particles radially outward from heavy impacts, parries, clashes & explosions!</summary>
        public void ApplyShockwave(Vector3 worldOrigin, float strength)
        {
            if (strength <= pendingShockwaveStrength) return;
            pendingShockwaveOrigin = worldOrigin;
            pendingShockwaveStrength = Mathf.Clamp(strength, 0f, 18f);
        }

        public void BindFromModel(Transform modelRoot, List<Renderer> registerRenderers = null)
        {
            ClearAll();
            if (modelRoot == null) return;

            var smrs = modelRoot.GetComponentsInChildren<SkinnedMeshRenderer>(true);
            for (int i = 0; i < smrs.Length; i++)
            {
                SkinnedMeshRenderer smr = smrs[i];
                if (smr == null || smr.sharedMesh == null || !smr.gameObject.activeInHierarchy) continue;
                string n = smr.name.ToLowerInvariant();
                if (n.StartsWith("sf4_", StringComparison.Ordinal)) continue;

                bool isFreeCloak = n.Contains("emperor_base_cloak");
                bool isRigidShoulderCloak = n.Contains("king_default_cloak3");
                bool isTetheredCloth = !isRigidShoulderCloak && (
                    isFreeCloak
                    || n.Contains("king_default_cloak")
                    || n.Contains("shogun_base_tie")
                    || n.Contains("monkeyking_arm__base_tie2")
                    || n.Contains("monkeyking_arm_base_tie1"));
                if (!isTetheredCloth) continue;

                // Keep vertex budget super tight for 60fps mobile (every target mesh here is 108..892 verts!)
                if (smr.sharedMesh.vertexCount > 1100 || smr.bones == null || smr.bones.Length == 0) continue;

                ClothSubmesh cm = BuildClothSubmesh(smr, isFreeCloak, modelRoot);
                if (cm != null)
                {
                    clothMeshes.Add(cm);
                    if (registerRenderers != null && cm.dynamicMr != null)
                    {
                        registerRenderers.Add(cm.dynamicMr);
                    }
                }
            }
        }

        public void ResetState()
        {
            pendingShockwaveStrength = 0f;
            LastMeanDynamicDisplacement = 0f;
            for (int i = 0; i < clothMeshes.Count; i++)
            {
                clothMeshes[i].initialized = false;
            }
        }

        private ClothSubmesh BuildClothSubmesh(SkinnedMeshRenderer smr, bool isFreeCloak, Transform modelRoot)
        {
            Mesh src = smr.sharedMesh;
            Vector3[] srcVerts = src.vertices;
            BoneWeight[] bws = src.boneWeights;
            Matrix4x4[] bindposes = src.bindposes;
            Transform[] bones = smr.bones;
            if (srcVerts == null || srcVerts.Length < 6 || bws == null || bws.Length != srcVerts.Length || bindposes == null || bindposes.Length == 0)
            {
                return null;
            }

            // Spatial weld (2mm quantization) so coincident UV-seam vertices share a single Verlet particle!
            var hashToP = new Dictionary<long, int>(srcVerts.Length);
            var vertToP = new int[srcVerts.Length];
            var pBindPos = new List<Vector3>(srcVerts.Length);
            var pBone0 = new List<int>(srcVerts.Length);
            var pBone1 = new List<int>(srcVerts.Length);
            var pWeight0 = new List<float>(srcVerts.Length);

            float minY = float.MaxValue;
            float maxY = float.MinValue;
            for (int v = 0; v < srcVerts.Length; v++)
            {
                Vector3 vp = srcVerts[v];
                if (vp.y < minY) minY = vp.y;
                if (vp.y > maxY) maxY = vp.y;
                long hx = Mathf.RoundToInt(vp.x * 500f);
                long hy = Mathf.RoundToInt(vp.y * 500f);
                long hz = Mathf.RoundToInt(vp.z * 500f);
                long key = (hx * 73856093L) ^ (hy * 19349663L) ^ (hz * 83492791L);
                if (!hashToP.TryGetValue(key, out int pIdx))
                {
                    pIdx = pBindPos.Count;
                    hashToP[key] = pIdx;
                    pBindPos.Add(vp);
                    BoneWeight bw = bws[v];
                    int b0 = Mathf.Clamp(bw.boneIndex0, 0, bones.Length - 1);
                    int b1 = bw.weight1 > 0.08f ? Mathf.Clamp(bw.boneIndex1, 0, bones.Length - 1) : -1;
                    float wSum = bw.weight0 + (b1 >= 0 ? bw.weight1 : 0f);
                    pBone0.Add(b0);
                    pBone1.Add(b1);
                    pWeight0.Add(wSum > 1e-4f ? (bw.weight0 / wSum) : 1f);
                }
                vertToP[v] = pIdx;
            }

            int pCount = pBindPos.Count;
            float spanY = Mathf.Max(0.08f, maxY - minY);
            var maxDist = new float[pCount];
            float pinTopFrac = isFreeCloak ? 0.16f : 0.28f;
            float peakDrift = isFreeCloak ? 0.44f : 0.135f;
            for (int p = 0; p < pCount; p++)
            {
                // 0 at top collar/waist, 1 at bottom hem
                float vDown = Mathf.Clamp01((maxY - pBindPos[p].y) / spanY);
                if (vDown <= pinTopFrac)
                {
                    maxDist[p] = 0f; // Rigidly pinned to collar/waist!
                }
                else
                {
                    float t = (vDown - pinTopFrac) / Mathf.Max(0.05f, 1f - pinTopFrac);
                    maxDist[p] = peakDrift * Mathf.Pow(t, isFreeCloak ? 1.35f : 1.55f);
                }
            }

            // Build unique structural edges from all submesh triangles
            var edgeSet = new HashSet<long>();
            var edgeList = new List<EdgeConstraint>(pCount * 3);
            for (int sm = 0; sm < src.subMeshCount; sm++)
            {
                int[] tris = src.GetTriangles(sm);
                for (int t = 0; t + 2 < tris.Length; t += 3)
                {
                    int p0 = vertToP[tris[t]];
                    int p1 = vertToP[tris[t + 1]];
                    int p2 = vertToP[tris[t + 2]];
                    TryAddEdge(p0, p1, pBindPos, edgeSet, edgeList);
                    TryAddEdge(p1, p2, pBindPos, edgeSet, edgeList);
                    TryAddEdge(p2, p0, pBindPos, edgeSet, edgeList);
                }
            }

            // Clone mesh for live vertex updates while preserving UVs, submeshes, tangents & materials
            Mesh dynMesh = Instantiate(src);
            dynMesh.name = src.name + "_VerletCloth";
            dynMesh.MarkDynamic();

            var dynGo = new GameObject($"SF4_Cloth_{smr.name}");
            dynGo.transform.SetParent(modelRoot, false);
            dynGo.transform.localPosition = Vector3.zero;
            dynGo.transform.localRotation = Quaternion.identity;
            dynGo.transform.localScale = Vector3.one;

            var mf = dynGo.AddComponent<MeshFilter>();
            mf.sharedMesh = dynMesh;
            var mr = dynGo.AddComponent<MeshRenderer>();
            mr.sharedMaterials = smr.sharedMaterials;
            mr.shadowCastingMode = ShadowCastingMode.Off;
            mr.receiveShadows = true;

            // Hide rigid original SkinnedMeshRenderer so only our dynamic Verlet cloth renders!
            smr.enabled = false;

            return new ClothSubmesh
            {
                sourceSmr = smr,
                dynamicGo = dynGo,
                dynamicMesh = dynMesh,
                dynamicMr = mr,
                bones = bones,
                bindposes = bindposes,
                particleCount = pCount,
                vertToParticle = vertToP,
                bindPos = pBindPos.ToArray(),
                primaryBone = pBone0.ToArray(),
                secondaryBone = pBone1.ToArray(),
                primaryWeight = pWeight0.ToArray(),
                maxDistance = maxDist,
                isFreeCloak = isFreeCloak,
                curPos = new Vector3[pCount],
                prevPos = new Vector3[pCount],
                refPos = new Vector3[pCount],
                outLocalVerts = new Vector3[srcVerts.Length],
                edges = edgeList.ToArray(),
                initialized = false
            };
        }

        private static void TryAddEdge(int a, int b, List<Vector3> pts, HashSet<long> seen, List<EdgeConstraint> list)
        {
            if (a == b) return;
            int lo = a < b ? a : b;
            int hi = a < b ? b : a;
            long key = ((long)lo << 20) | (uint)hi;
            if (!seen.Add(key)) return;
            float len = Vector3.Distance(pts[lo], pts[hi]);
            if (len > 0.002f && len < 0.65f)
            {
                list.Add(new EdgeConstraint { a = lo, b = hi, restLen = len });
            }
        }

        private void LateUpdate()
        {
            float scale = Mathf.Clamp(ExternalTimeScale, 0f, 1.5f);
            float rawDt = Mathf.Min(0.033f, Time.unscaledDeltaTime) * scale;
            StepImmediate(rawDt);
        }

        public void StepImmediate(float rawDt)
        {
            if (SF4CombatEngine.IsGloballyPaused || clothMeshes.Count == 0) return;

            bool stepSim = rawDt > 0.0001f;
            if (stepSim)
            {
                windClock = (windClock + rawDt) % 628.3185f;
            }

            Vector3 fwd = new Vector3(facingSign, 0f, 0f);
            Vector3 bodyCenter = pelvisColliderBone != null ? pelvisColliderBone.position : (transform.position + Vector3.up * 0.92f);
            Vector3 chestCenter = chestColliderBone != null ? chestColliderBone.position : (bodyCenter + Vector3.up * 0.36f);
            Vector3 thighLPos = thighLColliderBone != null ? thighLColliderBone.position : (bodyCenter + new Vector3(0f, -0.22f, -0.10f));
            Vector3 thighRPos = thighRColliderBone != null ? thighRColliderBone.position : (bodyCenter + new Vector3(0f, -0.22f, 0.10f));

            float dispSum = 0f;
            int freeCount = 0;

            for (int c = 0; c < clothMeshes.Count; c++)
            {
                ClothSubmesh cm = clothMeshes[c];
                if (cm.dynamicGo == null || cm.dynamicMesh == null || cm.sourceSmr == null) continue;
                bool activeNow = cm.sourceSmr.gameObject.activeInHierarchy;
                if (cm.dynamicGo.activeSelf != activeNow) cm.dynamicGo.SetActive(activeNow);
                if (!activeNow) continue;

                // 1. Compute live world-space skinned reference positions (fast 1-bone / 2-bone matrix, 0 GC!)
                int n = cm.particleCount;
                for (int p = 0; p < n; p++)
                {
                    int b0 = cm.primaryBone[p];
                    Transform t0 = cm.bones[b0];
                    Vector3 wp = t0 != null
                        ? t0.localToWorldMatrix.MultiplyPoint3x4(cm.bindposes[b0].MultiplyPoint3x4(cm.bindPos[p]))
                        : cm.dynamicGo.transform.TransformPoint(cm.bindPos[p]);
                    int b1 = cm.secondaryBone[p];
                    if (b1 >= 0 && cm.bones[b1] != null)
                    {
                        Vector3 wp1 = cm.bones[b1].localToWorldMatrix.MultiplyPoint3x4(cm.bindposes[b1].MultiplyPoint3x4(cm.bindPos[p]));
                        wp = Vector3.Lerp(wp1, wp, cm.primaryWeight[p]);
                    }
                    cm.refPos[p] = wp;
                }

                // Teleport guard (round reset / Wu Yong Phase-2 Ultimate / Beast swap)
                bool needReset = !cm.initialized;
                if (!needReset && n > 0 && (cm.refPos[0] - cm.curPos[0]).sqrMagnitude > 0.64f)
                {
                    needReset = true;
                }

                if (needReset)
                {
                    for (int p = 0; p < n; p++)
                    {
                        cm.curPos[p] = cm.refPos[p];
                        cm.prevPos[p] = cm.refPos[p];
                    }
                    cm.initialized = true;
                }
                else if (stepSim)
                {
                    float dtSq = rawDt * rawDt;
                    float damping = cm.isFreeCloak ? 0.945f : 0.915f;
                    float gravY = cm.isFreeCloak ? -13.5f : -16.5f;
                    float springPull = cm.isFreeCloak ? 14.0f : 38.0f;

                    for (int p = 0; p < n; p++)
                    {
                        float maxD = cm.maxDistance[p];
                        if (maxD <= 0.0005f)
                        {
                            cm.curPos[p] = cm.refPos[p];
                            cm.prevPos[p] = cm.refPos[p];
                            continue;
                        }

                        Vector3 cur = cm.curPos[p];
                        Vector3 vel = Vector3.ClampMagnitude((cur - cm.prevPos[p]) * damping, 0.16f);
                        cm.prevPos[p] = cur;

                        // Ambient Tsushima breeze + organic traveling cloth wave
                        float wavePhase = windClock * 3.8f + cur.y * 2.9f + cur.z * 3.4f;
                        float breeze = (cm.isFreeCloak ? 3.2f : 1.5f) * (0.55f + 0.45f * Mathf.Sin(wavePhase));
                        float latFlutter = Mathf.Cos(wavePhase * 0.83f) * (cm.isFreeCloak ? 1.45f : 0.65f);

                        // Soft elastic restoration toward skinned reference keeps silhouette heroic while flowing freely
                        Vector3 toRef = cm.refPos[p] - cur;
                        Vector3 accel = new Vector3(-fwd.x * breeze, gravY, latFlutter) + toRef * springPull;

                        // Radial combat shockwave impulse!
                        if (pendingShockwaveStrength > 0.05f)
                        {
                            Vector3 fromOrigin = cur - pendingShockwaveOrigin;
                            float d2 = fromOrigin.sqrMagnitude + 0.25f;
                            if (d2 < 16f)
                            {
                                accel += fromOrigin.normalized * (pendingShockwaveStrength * 14f / d2);
                            }
                        }

                        cm.curPos[p] = cur + vel + accel * dtSq;
                    }

                    // 3 XPBD Constraint Iterations: Structural Edges + MaxDistance Tether + Body Collision + Floor Clamp
                    EdgeConstraint[] edges = cm.edges;
                    for (int iter = 0; iter < 3; iter++)
                    {
                        for (int e = 0; e < edges.Length; e++)
                        {
                            int a = edges[e].a;
                            int b = edges[e].b;
                            bool pinA = cm.maxDistance[a] <= 0.0005f;
                            bool pinB = cm.maxDistance[b] <= 0.0005f;
                            if (pinA && pinB) continue;
                            Vector3 d = cm.curPos[b] - cm.curPos[a];
                            float dist = d.magnitude;
                            if (dist < 1e-5f) continue;
                            float corr = (dist - edges[e].restLen) / dist;
                            if (pinA)
                            {
                                cm.curPos[b] -= d * corr;
                            }
                            else if (pinB)
                            {
                                cm.curPos[a] += d * corr;
                            }
                            else
                            {
                                Vector3 half = d * (corr * 0.5f);
                                cm.curPos[a] += half;
                                cm.curPos[b] -= half;
                            }
                        }

                        for (int p = 0; p < n; p++)
                        {
                            float maxD = cm.maxDistance[p];
                            if (maxD <= 0.0005f)
                            {
                                cm.curPos[p] = cm.refPos[p];
                                continue;
                            }

                            Vector3 pt = cm.curPos[p];
                            // Push free back cloak behind torso/pelvis spheres so it NEVER clips through chest or legs!
                            if (cm.isFreeCloak)
                            {
                                pt = PushOutSphere(pt, chestCenter, 0.20f);
                                pt = PushOutSphere(pt, bodyCenter, 0.21f);
                                pt = PushOutSphere(pt, thighLPos, 0.14f);
                                pt = PushOutSphere(pt, thighRPos, 0.14f);
                            }
                            else
                            {
                                pt = PushOutSphere(pt, thighLPos, 0.12f);
                                pt = PushOutSphere(pt, thighRPos, 0.12f);
                            }

                            // MaxDistance tether to skinned vertex (guarantees zero detachment or explosion!)
                            Vector3 off = pt - cm.refPos[p];
                            float offLenSq = off.sqrMagnitude;
                            if (offLenSq > maxD * maxD)
                            {
                                pt = cm.refPos[p] + off * (maxD / Mathf.Sqrt(offLenSq));
                            }

                            if (pt.y < 0.035f) pt.y = 0.035f;
                            cm.curPos[p] = pt;
                        }
                    }
                }

                // 2. Write solved particles back into local-space vertex array & refresh normals (0 GC!)
                Matrix4x4 worldToLocal = cm.dynamicGo.transform.worldToLocalMatrix;
                int vCount = cm.outLocalVerts.Length;
                for (int v = 0; v < vCount; v++)
                {
                    cm.outLocalVerts[v] = worldToLocal.MultiplyPoint3x4(cm.curPos[cm.vertToParticle[v]]);
                }
                cm.dynamicMesh.vertices = cm.outLocalVerts;
                cm.dynamicMesh.RecalculateNormals();
                cm.dynamicMesh.RecalculateBounds();

                for (int p = 0; p < n; p++)
                {
                    if (cm.maxDistance[p] > 0.01f)
                    {
                        dispSum += Vector3.Distance(cm.curPos[p], cm.refPos[p]);
                        freeCount++;
                    }
                }
            }

            pendingShockwaveStrength = 0f;
            LastMeanDynamicDisplacement = freeCount > 0 ? (dispSum / freeCount) : 0f;
        }

        private static Vector3 PushOutSphere(Vector3 pt, Vector3 center, float radius)
        {
            Vector3 d = pt - center;
            float sq = d.sqrMagnitude;
            if (sq < radius * radius && sq > 1e-6f)
            {
                return center + d * (radius / Mathf.Sqrt(sq));
            }
            return pt;
        }

        private void ClearAll()
        {
            for (int i = 0; i < clothMeshes.Count; i++)
            {
                ClothSubmesh cm = clothMeshes[i];
                if (cm.sourceSmr != null) cm.sourceSmr.enabled = true;
                if (cm.dynamicMesh != null)
                {
                    if (Application.isPlaying) Destroy(cm.dynamicMesh);
                    else DestroyImmediate(cm.dynamicMesh);
                }
                if (cm.dynamicGo != null)
                {
                    if (Application.isPlaying) Destroy(cm.dynamicGo);
                    else DestroyImmediate(cm.dynamicGo);
                }
            }
            clothMeshes.Clear();
        }

        private void OnDestroy()
        {
            ClearAll();
        }
    }
}
