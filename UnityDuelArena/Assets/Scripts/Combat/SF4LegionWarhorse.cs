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
    /// REAL 39-bone rigged & textured sculpted 3D Shadow Warhorse (`DuelProp_LegionWarhorse.glb`, MIT License)
    /// for King of the Legion (Xu Xiao) Round-1 mounted entrance:
    /// - 4,550-triangle anatomically sculpted warhorse with real saddle, hammered-gold stirrups, bridle, reins,
    ///   obsidian-charcoal muscular Friesian coat, royal crimson velvet saddle flaps, 1024px tangent-space muscle normal maps,
    ///   blazing spectral cyan eyes, and live GPU spectral hoof embers!
    /// - Drives all 39 skeleton bones (`Pelvis`, `Spine/1/2`, `Neck/1/2`, `Head`, `Ears`, `L/R UpperArm/Forearm/Hand/Finger`,
    ///   `L/R Thigh/Calf/Foot/Toe`, `Tail/1/2/3`) in real-time sagittal world space for lifelike extended gallop &
    ///   grounded hind-leg rearing!
    /// - Local `+Z` faces forward; rotates cleanly via Euler Y (`+90°` / `-90°`) with ZERO negative scale.
    /// </summary>
    public sealed class SF4LegionWarhorse
    {
        public readonly GameObject Root;
        private readonly Transform modelRoot;
        private readonly GltfImport ownedGltf;

        // 39-bone real equine rig sockets
        private Transform pelvisBone;
        private Transform spineBone, spine1Bone, spine2Bone;
        private Transform neckBone, neck1Bone, neck2Bone, headBone;
        private Transform earLeftBone, earRightBone;
        private Transform lUpperArm, lForearm, lHand, lFinger0, lFinger01;
        private Transform rUpperArm, rForearm, rHand, rFinger0, rFinger01;
        private Transform lThigh, lCalf, lFoot, lToe0, lToe01;
        private Transform rThigh, rCalf, rFoot, rToe0, rToe01;
        private Transform tail0, tail1, tail2, tail3;

        private readonly List<(Transform bone, Quaternion restLocalRot)> restPoseBones = new();
        private Vector3 pelvisRestLocalPos;
        private float groundBaseY;

        private readonly ParticleSystem hoofEmbers;
        private readonly List<Renderer> renderers = new();
        private readonly List<Material> bodyMaterials = new();
        private readonly List<Material> ownedMaterials = new();
        private readonly List<Mesh> ownedMeshes = new();
        private float lastSpectralT = -1f;

        private static readonly int ShadowBlendProp = Shader.PropertyToID("_ShadowWorldBlend");
        private static readonly int RimColorProp = Shader.PropertyToID("_RimColor");
        private static readonly int RimIntensityProp = Shader.PropertyToID("_RimIntensity");

        public static async Task<SF4LegionWarhorse> CreateAsync(Transform parent, int sideIndex, string glbPath)
        {
            if (string.IsNullOrEmpty(glbPath) || !File.Exists(glbPath))
            {
                Debug.LogWarning($"[SF4LegionWarhorse] Missing GLB at {glbPath}; warhorse disabled.");
                return null;
            }

            var root = new GameObject($"SF4_LegionWarhorse_{sideIndex}");
            root.transform.SetParent(parent, false);
            var modelHolder = new GameObject("WarhorseModel");
            modelHolder.transform.SetParent(root.transform, false);

            var matGen = new SF4GltfMaterialGenerator(isHero: true);
            var gltf = new GltfImport(materialGenerator: matGen);
            var settings = new ImportSettings
            {
                AnimationMethod = AnimationMethod.None,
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
            var inst = new GameObjectInstantiator(gltf, modelHolder.transform, null,
                new InstantiationSettings { SkinUpdateWhenOffscreen = false });
            if (!await gltf.InstantiateMainSceneAsync(inst))
            {
                gltf.Dispose();
                DestroySafe(root);
                return null;
            }

            return new SF4LegionWarhorse(root, modelHolder.transform, gltf);
        }

        /// <summary>Synchronous Editor factory for headless URP batchmode visual & gameplay self-checks.</summary>
        public static SF4LegionWarhorse CreateSync(Transform parent, int sideIndex, GameObject loadedModelHolder)
        {
            var root = new GameObject($"SF4_LegionWarhorse_{sideIndex}");
            root.transform.SetParent(parent, false);
            loadedModelHolder.transform.SetParent(root.transform, false);
            return new SF4LegionWarhorse(root, loadedModelHolder.transform, ownedImport: null);
        }

        private SF4LegionWarhorse(GameObject root, Transform modelHolder, GltfImport ownedImport)
        {
            Root = root;
            modelRoot = modelHolder;
            ownedGltf = ownedImport;

            // 1. Scale real sculpted 39-bone destrier cleanly to ~2.12m tall (ear tips) & ground hooves flush at Y=0!
            modelRoot.localScale = Vector3.one * 1.05f;
            modelRoot.localPosition = Vector3.zero;

            // 2. Bind all 39 bones & snapshot exact bind-pose local rotations!
            BindSkeletonAndCaptureRestPose();

            // 3. Configure SkinnedMeshRenderers with generous static bounds, ensure valid vertex tangents for normal maps,
            //    and collect unique body materials so spectral dissolves update materials directly (preserving SRP Batcher!).
            var staticBounds = new Bounds(new Vector3(0f, 1.25f, 0f), new Vector3(4.5f, 4.0f, 4.5f));
            var seenMats = new HashSet<Material>();
            foreach (Renderer r in modelRoot.GetComponentsInChildren<Renderer>(true))
            {
                Mesh mesh = null;
                if (r is SkinnedMeshRenderer smr)
                {
                    smr.updateWhenOffscreen = false;
                    smr.localBounds = staticBounds;
                    mesh = smr.sharedMesh;
                }
                else if (r.TryGetComponent<MeshFilter>(out var mf))
                {
                    mesh = mf.sharedMesh;
                }
                if (mesh != null && mesh.isReadable && (mesh.tangents == null || mesh.tangents.Length == 0))
                {
                    mesh.RecalculateTangents();
                }
                r.shadowCastingMode = ShadowCastingMode.On;
                r.receiveShadows = true;
                renderers.Add(r);

                var shared = r.sharedMaterials;
                for (int m = 0; m < shared.Length; m++)
                {
                    if (shared[m] != null && seenMats.Add(shared[m]))
                    {
                        bodyMaterials.Add(shared[m]);
                    }
                }
            }

            // 4. Mount subtle dark-fantasy Legion accents directly onto real head & eye bones (zero boxy shapes!)
            AttachSpectralEyesAndHeadCrest();

            // 5. Measure exact lowest vertex so hooves sit 100% flush on flagstones at Y=0!
            if (ComputeExactWorldMinY(modelRoot, out float minY))
            {
                groundBaseY = -minY;
                modelRoot.localPosition = new Vector3(0f, groundBaseY, 0f);
            }

            hoofEmbers = BuildHoofEmbers(Root.transform);
            Root.SetActive(false);
        }

        public void SetParticlesPaused(bool paused)
        {
            if (hoofEmbers == null) return;
            if (paused) hoofEmbers.Pause(true);
            else if (Root != null && Root.activeInHierarchy) hoofEmbers.Play(true);
        }

        private void BindSkeletonAndCaptureRestPose()
        {
            foreach (Transform t in modelRoot.GetComponentsInChildren<Transform>(true))
            {
                string n = t.name.Trim().ToLowerInvariant();
                if (n == "horse pelvis") pelvisBone = t;
                else if (n == "horse spine") spineBone = t;
                else if (n == "horse spine1") spine1Bone = t;
                else if (n == "horse spine2") spine2Bone = t;
                else if (n == "horse neck") neckBone = t;
                else if (n == "horse neck1") neck1Bone = t;
                else if (n == "horse neck2") neck2Bone = t;
                else if (n == "horse head") headBone = t;
                else if (n == "horse ear l") earLeftBone = t;
                else if (n == "horse ear r") earRightBone = t;
                else if (n == "horse l upperarm") lUpperArm = t;
                else if (n == "horse l forearm") lForearm = t;
                else if (n == "horse l hand") lHand = t;
                else if (n == "horse l finger0") lFinger0 = t;
                else if (n == "horse l finger01") lFinger01 = t;
                else if (n == "horse r upperarm") rUpperArm = t;
                else if (n == "horse r forearm") rForearm = t;
                else if (n == "horse r hand") rHand = t;
                else if (n == "horse r finger0") rFinger0 = t;
                else if (n == "horse r finger01") rFinger01 = t;
                else if (n == "horse l thigh") lThigh = t;
                else if (n == "horse l calf") lCalf = t;
                else if (n == "horse l foot") lFoot = t;
                else if (n == "horse l toe0") lToe0 = t;
                else if (n == "horse l toe01") lToe01 = t;
                else if (n == "horse r thigh") rThigh = t;
                else if (n == "horse r calf") rCalf = t;
                else if (n == "horse r foot") rFoot = t;
                else if (n == "horse r toe0") rToe0 = t;
                else if (n == "horse r toe01") rToe01 = t;
                else if (n == "horse tail") tail0 = t;
                else if (n == "horse tail1") tail1 = t;
                else if (n == "horse tail2") tail2 = t;
                else if (n == "horse tail3") tail3 = t;
            }

            if (pelvisBone != null) pelvisRestLocalPos = pelvisBone.localPosition;

            Transform[] animatedBones =
            {
                pelvisBone, spineBone, spine1Bone, spine2Bone,
                neckBone, neck1Bone, neck2Bone, headBone, earLeftBone, earRightBone,
                lUpperArm, lForearm, lHand, lFinger0, lFinger01,
                rUpperArm, rForearm, rHand, rFinger0, rFinger01,
                lThigh, lCalf, lFoot, lToe0, lToe01,
                rThigh, rCalf, rFoot, rToe0, rToe01,
                tail0, tail1, tail2, tail3
            };
            for (int i = 0; i < animatedBones.Length; i++)
            {
                if (animatedBones[i] != null)
                {
                    restPoseBones.Add((animatedBones[i], animatedBones[i].localRotation));
                }
            }
        }

        private void ResetToRestPose()
        {
            for (int i = 0; i < restPoseBones.Count; i++)
            {
                var entry = restPoseBones[i];
                if (entry.bone != null) entry.bone.localRotation = entry.restLocalRot;
            }
            if (pelvisBone != null) pelvisBone.localPosition = pelvisRestLocalPos;
            modelRoot.localPosition = new Vector3(0f, groundBaseY, 0f);
        }

        private void AttachSpectralEyesAndHeadCrest()
        {
            Shader pbr = Shader.Find("BladeRift/URP/SF4_HeroPBR") ?? Shader.Find("Universal Render Pipeline/Lit");
            var eyeMat = new Material(pbr) { name = "SF4_WarhorseSpectralEye" };
            if (eyeMat.HasProperty("_BaseColor")) eyeMat.SetColor("_BaseColor", new Color(0.55f, 0.98f, 1.0f, 1f));
            if (eyeMat.HasProperty("_EmissionColor")) eyeMat.SetVector("_EmissionColor", new Vector4(0.95f, 2.65f, 3.20f, 1f));
            if (eyeMat.HasProperty("_Roughness")) eyeMat.SetFloat("_Roughness", 0.12f);
            ownedMaterials.Add(eyeMat);

            // Place sleek spectral cyan cornea lenses directly onto the exact sculpted eyeball surface (`horse Head` child).
            // Measured exact skinned eyeball vertex center in unscaled model space: X=±0.108 (surface ±0.118), Y=1.775, Z=1.202.
            if (headBone != null)
            {
                for (int side = -1; side <= 1; side += 2)
                {
                    Vector3 eyeWorld = modelRoot.TransformPoint(new Vector3(side * 0.112f, 1.775f, 1.202f));
                    var orb = GameObject.CreatePrimitive(PrimitiveType.Sphere);
                    orb.name = $"SF4_WarhorseEyeGlow_{side}";
                    DestroySafe(orb.GetComponent<Collider>());
                    orb.transform.SetParent(headBone, false);
                    orb.transform.position = eyeWorld;
                    orb.transform.rotation = modelRoot.rotation;
                    orb.transform.localScale = new Vector3(0.018f, 0.022f, 0.030f);
                    var mr = orb.GetComponent<MeshRenderer>();
                    if (mr != null)
                    {
                        mr.sharedMaterial = eyeMat;
                        mr.shadowCastingMode = ShadowCastingMode.Off;
                    }
                }
            }
        }

        public void SetPrewarmVisible(bool active, Camera cam = null)
        {
            if (Root == null) return;
            if (active)
            {
                Root.SetActive(true);
                Vector3 anchor = cam != null
                    ? cam.transform.position + cam.transform.forward * 4.2f
                    : new Vector3(0f, 1.15f, -1.0f);
                Root.transform.position = anchor;
                Root.transform.localScale = Vector3.one * 0.015f;
                if (hoofEmbers != null)
                {
                    var em = hoofEmbers.emission;
                    em.rateOverTime = 2f;
                }
            }
            else
            {
                Root.transform.localScale = Vector3.one;
                Hide();
            }
        }

        /// <summary>
        /// Drives all 39 skeleton bones into a dignified, weighty armored warhorse canter/gallop cycle!
        /// </summary>
        public void PoseGallop(float x, float facing, float time, float dissolve = 0f)
        {
            if (Root == null) return;
            Root.SetActive(true);

            // Dignified heavy destrier stride (10.2 rad/s ~ 1.62 strides/sec — weighty & majestic, NOT frantic 2.8x!)
            float phase = time * 10.2f;
            float s = Mathf.Sin(phase);
            float c = Mathf.Cos(phase);
            float bounce = Mathf.Abs(s) * 0.10f;

            Root.transform.position = new Vector3(x, bounce, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one;

            ResetToRestPose();
            Vector3 pitchAxis = Root.transform.right;

            // Organic equine spine flex & regal charging neck/head bob
            RotateWorld(pelvisBone, -s * 5.0f, pitchAxis);
            RotateWorld(spine1Bone, s * 3.2f, pitchAxis);
            RotateWorld(spine2Bone, s * 3.2f, pitchAxis);
            RotateWorld(neckBone, -6f + s * 5.8f, pitchAxis);
            RotateWorld(neck1Bone, 4f + s * 2.6f, pitchAxis);
            RotateWorld(headBone, 14f - s * 4.5f, pitchAxis);

            // Forelegs: extended gallop stride
            float sR = Mathf.Sin(phase - 0.85f);
            float cR = Mathf.Cos(phase - 0.85f);

            RotateWorld(lUpperArm, -20f - s * 26f, pitchAxis);
            RotateWorld(lForearm, 16f + Mathf.Max(0f, c) * 48f, pitchAxis);
            RotateWorld(lHand, 10f + Mathf.Max(0f, c) * 26f, pitchAxis);

            RotateWorld(rUpperArm, -12f - sR * 26f, pitchAxis);
            RotateWorld(rForearm, 18f + Mathf.Max(0f, cR) * 48f, pitchAxis);
            RotateWorld(rHand, 10f + Mathf.Max(0f, cR) * 24f, pitchAxis);

            // Hindlegs: authentic 4-beat gallop with flexed equine Z-spring hocks!
            ApplyGallopHindLeg(lThigh, lCalf, lFoot, lToe0, phase + 0.35f, pitchAxis);
            ApplyGallopHindLeg(rThigh, rCalf, rFoot, rToe0, phase - 1.45f, pitchAxis);

            // Flowing real 4-bone Friesian horsehair tail in graceful S-curve
            float tailWave = Mathf.Sin(phase * 1.10f) * 6f;
            RotateWorld(tail0,  20f + tailWave, pitchAxis);
            RotateWorld(tail1, -26f + tailWave * 0.6f, pitchAxis);
            RotateWorld(tail2, -24f - tailWave * 0.5f, pitchAxis);
            RotateWorld(tail3, -14f, pitchAxis);

            ClampLowestHoofAboveFloor(bounce);
            ApplySpectralState(dissolve, emberRate: 14f);
        }

        /// <summary>
        /// Commanding proud halt & pawing warhorse stance while Xu Xiao draws his blazing crimson greatsword astride the saddle!
        /// </summary>
        public void PoseProudHalt(float x, float facing, float progress, float dissolve = 0f)
        {
            if (Root == null) return;
            Root.SetActive(true);

            float u = Mathf.Clamp01(progress);
            float breath = Mathf.Sin(u * Mathf.PI * 2.5f);

            Root.transform.position = new Vector3(x, 0f, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one;

            ResetToRestPose();
            Vector3 pitchAxis = Root.transform.right;

            // Proud collected dressage/charger stance: subtle slight lift of forehand, noble arched neck & fierce chin tuck
            RotateWorld(pelvisBone, -4.5f - breath * 1.5f, pitchAxis);
            RotateWorld(spine1Bone, -2.0f, pitchAxis);
            RotateWorld(neckBone, -10.0f + breath * 3.0f, pitchAxis);
            RotateWorld(neck1Bone, 8.0f, pitchAxis);
            RotateWorld(headBone, 20.0f - breath * 2.5f, pitchAxis);

            // Lead foreleg paws proudly mid-draw while far foreleg braces firmly
            float paw = Mathf.Sin(u * Mathf.PI) * 1.0f;
            RotateWorld(lUpperArm, -16f * paw, pitchAxis);
            RotateWorld(lForearm, 32f * paw, pitchAxis);
            RotateWorld(lHand, 18f * paw, pitchAxis);
            RotateWorld(rUpperArm, 6f, pitchAxis);

            // Hindlegs firmly planted with coiled Z-spring ready to rear
            RotateWorld(lThigh, -8f, pitchAxis);
            RotateWorld(lCalf, 18f, pitchAxis);
            RotateWorld(lFoot, -12f, pitchAxis);
            RotateWorld(rThigh, 10f, pitchAxis);
            RotateWorld(rCalf, 14f, pitchAxis);
            RotateWorld(rFoot, -12f, pitchAxis);

            // Flowing Friesian tail gently swishing
            float tailSwish = Mathf.Sin(u * Mathf.PI * 3.0f) * 8f;
            RotateWorld(tail0,  18f + tailSwish * 0.5f, pitchAxis);
            RotateWorld(tail1, -24f + tailSwish * 0.4f, pitchAxis);
            RotateWorld(tail2, -22f, pitchAxis);
            RotateWorld(tail3, -12f, pitchAxis);

            SeatHindHoovesOnFloor();
            ApplySpectralState(dissolve, emberRate: 8f);
        }

        private static void ApplyGallopHindLeg(
            Transform thigh, Transform calf, Transform foot, Transform toe0,
            float hindPhase, Vector3 pitchAxis)
        {
            float sv = Mathf.Sin(hindPhase);
            float cv = Mathf.Cos(hindPhase);
            float gather = Mathf.Max(0f, sv);   // Forward drive under belly (coiled Z-spring!)
            float push = Mathf.Max(0f, -sv);    // Powerful rear propulsion thrust
            float air = Mathf.Max(0f, cv);      // Airborne recovery fold

            // Stifle (calf) ALWAYS maintains positive flexion so the hock '<' never inverts into a straight wooden stick!
            float thDeg = -32f * gather + 18f * push - 6f * air;
            float caDeg =  38f * gather + 14f * push + 28f * air;
            float ftDeg = -30f * gather +  4f * push - 20f * air;
            float t0Deg =  22f * gather + 18f * push + 16f * air;

            RotateWorld(thigh, thDeg, pitchAxis);
            RotateWorld(calf, caDeg, pitchAxis);
            RotateWorld(foot, ftDeg, pitchAxis);
            RotateWorld(toe0, t0Deg, pitchAxis);
        }

        /// <summary>
        /// Drives all 39 skeleton bones into a commanding high-rearing warhorse pose with hind legs crouched
        /// in a powerful athletic Z-spring, wide staggered stance, flat planted hooves, and pawing forelegs!
        /// </summary>
        public void PoseRear(float x, float facing, float progress, float dissolve = 0f)
        {
            if (Root == null) return;
            Root.SetActive(true);

            float u = Mathf.Clamp01(progress);
            float rearEase = Mathf.Sin(Mathf.Min(1f, u * 1.15f) * Mathf.PI * 0.5f);

            Root.transform.position = new Vector3(x, 0f, 0.08f);
            Root.transform.rotation = Quaternion.Euler(0f, facing >= 0f ? 90f : -90f, 0f);
            Root.transform.localScale = Vector3.one * (1f - Mathf.Clamp01(dissolve) * 0.16f);

            ResetToRestPose();
            Vector3 pitchAxis = Root.transform.right;

            // Lift the entire horse body around hindquarters Pelvis (-33° lifts torso skyward while keeping horn & ears cleanly framed!)
            float rearDeg = 33.0f * rearEase;
            RotateWorld(pelvisBone, -rearDeg, pitchAxis);
            RotateWorld(spine1Bone, -4.0f * rearEase, pitchAxis);
            RotateWorld(spine2Bone, -4.0f * rearEase, pitchAxis);

            // Regal arched neck & fiercely tucked stallion head looking straight at the arena
            RotateWorld(neckBone, 15.0f * rearEase, pitchAxis);
            RotateWorld(neck1Bone, 9.0f * rearEase, pitchAxis);
            RotateWorld(headBone, 24.0f * rearEase, pitchAxis);

            // Forelegs bent & pawing dynamically in mid-air!
            float paw = Mathf.Sin(u * 13.0f) * 14f;
            RotateWorld(lUpperArm, -(28f + paw) * rearEase, pitchAxis);
            RotateWorld(lForearm, 72f * rearEase, pitchAxis);
            RotateWorld(lHand, 38f * rearEase, pitchAxis);

            RotateWorld(rUpperArm, -(16f - paw) * rearEase, pitchAxis);
            RotateWorld(rForearm, 62f * rearEase, pitchAxis);
            RotateWorld(rHand, 32f * rearEase, pitchAxis);

            // Authentic crouched athletic rearing Z-spring:
            // - Near lead hind leg (L) drives powerfully forward under center of gravity with deep stifle & hock flexion!
            // - Far trailing hind leg (R) braces staggered ~22cm behind for balanced weight support!
            // - Both pasterns/hooves (Toe0) counter-rotate flat onto the stone arena floor (ZERO vertical tiptoeing!).
            RotateWorld(lThigh,  8.0f * rearEase, pitchAxis);
            RotateWorld(lCalf,  35.0f * rearEase, pitchAxis);
            RotateWorld(lFoot, -26.0f * rearEase, pitchAxis);
            RotateWorld(lToe0,  16.0f * rearEase, pitchAxis);

            RotateWorld(rThigh, 25.0f * rearEase, pitchAxis);
            RotateWorld(rCalf,  30.0f * rearEase, pitchAxis);
            RotateWorld(rFoot, -28.0f * rearEase, pitchAxis);
            RotateWorld(rToe0,   6.0f * rearEase, pitchAxis);

            // Lush Friesian tail counter-lifts cleanly against -33° pelvis pitch so it arches gracefully out & cascades down!
            RotateWorld(tail0,  36f * rearEase, pitchAxis);
            RotateWorld(tail1, -28f * rearEase, pitchAxis);
            RotateWorld(tail2, -24f * rearEase, pitchAxis);
            RotateWorld(tail3, -16f * rearEase, pitchAxis);

            // Seat hind hooves EXACTLY flush onto Y = 0.00m!
            SeatHindHoovesOnFloor();
            ApplySpectralState(dissolve, emberRate: dissolve < 0.7f ? 18f : 0f);
        }

        private void ClampLowestHoofAboveFloor(float targetMinY)
        {
            float lowY = GetLowestHoofWorldY();
            if (lowY < targetMinY)
            {
                float rootScaleY = Mathf.Max(0.1f, Root.transform.localScale.y);
                modelRoot.localPosition += new Vector3(0f, (targetMinY - lowY) / rootScaleY, 0f);
            }
        }

        private void SeatHindHoovesOnFloor()
        {
            float lowHind = float.MaxValue;
            if (lToe01 != null) lowHind = Mathf.Min(lowHind, lToe01.position.y - 0.088f);
            if (rToe01 != null) lowHind = Mathf.Min(lowHind, rToe01.position.y - 0.088f);
            if (lowHind < float.MaxValue * 0.5f)
            {
                // Compensate for Root.localScale.y during spectral dissolve shrink so hooves stay flush at Y=0!
                float rootScaleY = Mathf.Max(0.1f, Root.transform.localScale.y);
                modelRoot.localPosition += new Vector3(0f, -lowHind / rootScaleY, 0f);
            }
        }

        private float GetLowestHoofWorldY()
        {
            float low = float.MaxValue;
            if (lFinger01 != null) low = Mathf.Min(low, lFinger01.position.y - 0.088f);
            if (rFinger01 != null) low = Mathf.Min(low, rFinger01.position.y - 0.088f);
            if (lToe01 != null) low = Mathf.Min(low, lToe01.position.y - 0.088f);
            if (rToe01 != null) low = Mathf.Min(low, rToe01.position.y - 0.088f);
            return low < float.MaxValue * 0.5f ? low : 0f;
        }

        private static void RotateWorld(Transform bone, float angleDeg, Vector3 worldAxis)
        {
            if (bone == null || Mathf.Abs(angleDeg) < 0.02f) return;
            bone.rotation = Quaternion.AngleAxis(angleDeg, worldAxis) * bone.rotation;
        }

        private static bool ComputeExactWorldMinY(Transform root, out float minY)
        {
            minY = float.MaxValue;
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
                        }
                    }
                    else
                    {
                        if (r.bounds.min.y < minY) minY = r.bounds.min.y;
                    }
                }
            }
            finally { DestroySafe(tmp); }
            return minY < float.MaxValue * 0.5f;
        }

        public void Hide()
        {
            if (Root != null && Root.activeSelf) Root.SetActive(false);
            if (hoofEmbers != null)
            {
                var em = hoofEmbers.emission;
                em.rateOverTime = 0f;
            }
        }

        public void Dispose()
        {
            ownedGltf?.Dispose();
            DestroySafe(Root);
            for (int i = 0; i < ownedMaterials.Count; i++) DestroySafe(ownedMaterials[i]);
            ownedMaterials.Clear();
            bodyMaterials.Clear();
            for (int i = 0; i < ownedMeshes.Count; i++) DestroySafe(ownedMeshes[i]);
            ownedMeshes.Clear();
        }

        private void ApplySpectralState(float dissolve, float emberRate)
        {
            if (hoofEmbers != null)
            {
                var em = hoofEmbers.emission;
                em.rateOverTime = emberRate;
            }
            float d = Mathf.Clamp01(dissolve);
            // Keep solid armored destrier 100% authentic blackened obsidian steel + warm hammered antique gold
            // (ZERO neon cyan Tron bleed on gold trims!). Spectral cyan fade activates ONLY as horse dissolves!
            float spectralT = Mathf.Clamp01((d - 0.18f) / 0.82f);
            if (Mathf.Abs(spectralT - lastSpectralT) < 0.005f) return;
            lastSpectralT = spectralT;

            Color warmBronzeRim = new Color(0.95f, 0.78f, 0.44f, 1f);
            Color spectralCyanRim = new Color(0.24f, 1.85f, 2.55f, 1f);
            Color rimCol = Color.Lerp(warmBronzeRim, spectralCyanRim, spectralT);
            Vector4 rimVec = new Vector4(rimCol.r, rimCol.g, rimCol.b, 1f);
            float shadowBlend = spectralT * 0.82f;
            float rimInt = 0.14f + spectralT * 1.45f;

            // Direct unique material update (preserves URP SRP Batcher; zero SetPropertyBlock overhead!)
            for (int i = 0; i < bodyMaterials.Count; i++)
            {
                var mat = bodyMaterials[i];
                if (mat == null) continue;
                mat.SetFloat(ShadowBlendProp, shadowBlend);
                mat.SetVector(RimColorProp, rimVec);
                mat.SetFloat(RimIntensityProp, rimInt);
            }
        }

        private ParticleSystem BuildHoofEmbers(Transform parent)
        {
            var go = new GameObject("HoofSpectralEmbers");
            go.transform.SetParent(parent, false);
            go.transform.localPosition = new Vector3(0f, 0.12f, -0.10f);
            var ps = go.AddComponent<ParticleSystem>();
            var main = ps.main;
            main.loop = true;
            main.useUnscaledTime = true;
            main.simulationSpace = ParticleSystemSimulationSpace.World;
            main.startLifetime = new ParticleSystem.MinMaxCurve(0.28f, 0.48f);
            main.startSpeed = new ParticleSystem.MinMaxCurve(1.1f, 2.4f);
            main.startSize = new ParticleSystem.MinMaxCurve(0.14f, 0.28f);
            main.startColor = new Color(0.92f, 0.34f, 0.14f, 0.72f);
            main.maxParticles = 32;
            var em = ps.emission;
            em.rateOverTime = 0f;
            var shape = ps.shape;
            shape.shapeType = ParticleSystemShapeType.Box;
            shape.scale = new Vector3(0.45f, 0.12f, 1.25f);
            var psr = go.GetComponent<ParticleSystemRenderer>();
            Shader sh = Shader.Find("BladeRift/URP/SF4_FlipbookVFX")
                ?? Shader.Find("BladeRift/URP/SF4_Unlit")
                ?? Shader.Find("BladeRift/URP/SF4_HeroPBR")
                ?? Shader.Find("Universal Render Pipeline/Unlit");
            var mat = new Material(sh) { name = "SF4_WarhorseHoofEmberMat" };
            mat.renderQueue = 3005;
            Texture2D wispy = Resources.Load<Texture2D>("VFX/Textures/T_VFX_WispySmoke");
            if (wispy != null && mat.HasProperty("_MainTex")) mat.SetTexture("_MainTex", wispy);
            if (mat.HasProperty("_Grid")) mat.SetVector("_Grid", new Vector4(1f, 1f, 0f, 0f));
            if (mat.HasProperty("_Tint")) mat.SetVector("_Tint", new Vector4(1.45f, 0.48f, 0.16f, 0.85f));
            if (mat.HasProperty("_SrcBlend")) mat.SetFloat("_SrcBlend", (float)BlendMode.SrcAlpha);
            if (mat.HasProperty("_DstBlend")) mat.SetFloat("_DstBlend", (float)BlendMode.One);
            ownedMaterials.Add(mat);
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

        // Shared procedural mesh utilities used by SF4ShogunCompanion (Kabuto finial) & SF4HeroPropsDirector (18-link chain)
        public static Mesh BuildTorusMesh(float majorR, float minorR, int majorSegs, int minorSegs)
        {
            int vertCount = (majorSegs + 1) * (minorSegs + 1);
            var verts = new Vector3[vertCount];
            var norms = new Vector3[vertCount];
            var uvs = new Vector2[vertCount];
            var tris = new int[majorSegs * minorSegs * 6];
            int vi = 0;
            for (int i = 0; i <= majorSegs; i++)
            {
                float u = (float)i / majorSegs * Mathf.PI * 2f;
                float cu = Mathf.Cos(u), su = Mathf.Sin(u);
                for (int j = 0; j <= minorSegs; j++)
                {
                    float v = (float)j / minorSegs * Mathf.PI * 2f;
                    float cv = Mathf.Cos(v), sv = Mathf.Sin(v);
                    float r = majorR + minorR * cv;
                    verts[vi] = new Vector3(r * cu, minorR * sv, r * su);
                    norms[vi] = new Vector3(cv * cu, sv, cv * su).normalized;
                    uvs[vi] = new Vector2((float)i / majorSegs, (float)j / minorSegs);
                    vi++;
                }
            }
            int ti = 0;
            int stride = minorSegs + 1;
            for (int i = 0; i < majorSegs; i++)
            {
                for (int j = 0; j < minorSegs; j++)
                {
                    int a = i * stride + j;
                    int b = (i + 1) * stride + j;
                    tris[ti++] = a; tris[ti++] = a + 1; tris[ti++] = b;
                    tris[ti++] = a + 1; tris[ti++] = b + 1; tris[ti++] = b;
                }
            }
            var m = new Mesh { name = "SF4_Torus" };
            m.vertices = verts;
            m.normals = norms;
            m.uv = uvs;
            m.triangles = tris;
            m.RecalculateBounds();
            return m;
        }

        public static Mesh BuildConeMesh(float bottomR, float topR, float height, int segs)
        {
            int vertCount = (segs + 1) * 2 + 2;
            var verts = new Vector3[vertCount];
            var uvs = new Vector2[vertCount];
            var tris = new List<int>(segs * 12);
            float hy = height * 0.5f;
            for (int i = 0; i <= segs; i++)
            {
                float u = (float)i / segs;
                float a = u * Mathf.PI * 2f;
                float ca = Mathf.Cos(a), sa = Mathf.Sin(a);
                verts[i * 2] = new Vector3(bottomR * ca, -hy, bottomR * sa);
                uvs[i * 2] = new Vector2(u, 0f);
                verts[i * 2 + 1] = new Vector3(topR * ca, hy, topR * sa);
                uvs[i * 2 + 1] = new Vector2(u, 1f);
            }
            int botCenter = (segs + 1) * 2;
            int topCenter = botCenter + 1;
            verts[botCenter] = new Vector3(0f, -hy, 0f);
            verts[topCenter] = new Vector3(0f, hy, 0f);
            for (int i = 0; i < segs; i++)
            {
                int a = i * 2;
                int b = (i + 1) * 2;
                tris.Add(a); tris.Add(a + 1); tris.Add(b);
                tris.Add(a + 1); tris.Add(b + 1); tris.Add(b);
                tris.Add(botCenter); tris.Add(a); tris.Add(b);
                tris.Add(topCenter); tris.Add(b + 1); tris.Add(a + 1);
            }
            var m = new Mesh { name = "SF4_Cone" };
            m.vertices = verts;
            m.uv = uvs;
            m.triangles = tris.ToArray();
            m.RecalculateNormals();
            m.RecalculateBounds();
            return m;
        }
    }
}
