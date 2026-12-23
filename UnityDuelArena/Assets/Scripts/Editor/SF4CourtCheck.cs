#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using UnityEngine;
using UnityEngine.Rendering;
using UnityEngine.Rendering.Universal;

namespace BladeRift.SF4.Editor
{
    public static partial class SF4VisualSelfCheck
    {
        // Rotate in the actual fighter plane, relative to the settled boot.
        // Direct foot Euler values are misleading for a mirrored right ankle.
        private readonly struct CourtLeg
        {
            readonly Transform thigh, knee, foot, sole;
            readonly Quaternion neutral;
            readonly Vector3 forward;

            public CourtLeg(Transform thigh, Transform knee, Transform foot, string marker, int side)
            {
                this.thigh = thigh;
                this.knee = knee;
                this.foot = foot;
                sole = foot != null ? foot.Find(marker) : null;
                if (thigh == null || knee == null || foot == null || sole == null)
                    throw new InvalidDataException($"Missing stance joints for {marker}");
                neutral = foot.rotation;
                forward = Vector3.right * side;
            }

            public string Sample(ref Quaternion previous)
            {
                Vector3 femur = knee.position - thigh.position;
                Vector3 tibia = foot.position - knee.position;
                Vector3 axis = (foot.position - thigh.position).normalized;
                Vector3 pole = Vector3.ProjectOnPlane(femur, axis);
                Quaternion delta = foot.rotation * Quaternion.Inverse(neutral);
                Vector3 bootUp = delta * Vector3.up;
                float roll = Vector3.SignedAngle(Vector3.up, Vector3.ProjectOnPlane(bootUp, forward), forward);
                float step = Quaternion.Angle(previous, foot.rotation);
                previous = foot.rotation;
                return string.Join(",", CourtPos(thigh.position), CourtPos(knee.position), CourtPos(foot.position),
                    CourtPos(sole.position), CourtNumber(Vector3.Angle(femur,tibia)), CourtNumber(roll),
                    CourtNumber(Vector3.Angle(Vector3.up, bootUp)), CourtNumber(step),
                    CourtNumber(Vector3.Dot(pole, forward)), CourtNumber(pole.z * forward.x),
                    CourtNumber(femur.magnitude),CourtNumber(tibia.magnitude));
            }
        }

        private static string CourtNumber(float x)
        {
            if (float.IsNaN(x) || float.IsInfinity(x))
                throw new InvalidDataException("Non-finite post-physics pose");
            return x.ToString("F6", CultureInfo.InvariantCulture);
        }

        private static string CourtPos(Vector3 v) =>
            CourtNumber(v.x) + "," + CourtNumber(v.y) + "," + CourtNumber(v.z);

        // GPU-rendered gameplay with the production environment, independent of
        // the fixed-angle pose diagnostics. Never reframe a pose for a capture.
        public static void CaptureLook()
        {
            if (SystemInfo.graphicsDeviceType == GraphicsDeviceType.Null)
                throw new InvalidOperationException("A rendering device is required.");
            SF4iOSFrameworkBuilder.SetupURPAndMainScene();
            string assets=Path.GetFullPath("../App/Resources/DuelCharacters");
            string dir=Path.GetFullPath("../build/sf4-screenshots");
            Directory.CreateDirectory(dir);
            File.WriteAllText(Path.Combine(dir,"blade_view.csv"),"shot,section,x,y,offsetX,offsetY"+Environment.NewLine);
            string glintPass=Environment.GetEnvironmentVariable("LOOK_GLINT");
            bool edgeReview=glintPass=="edge";
            bool resumeFinish=glintPass=="finish-resume";
            bool reviewFinish=glintPass=="finish" || resumeFinish;
            using var reach=reviewFinish ? new StreamWriter(Path.Combine(dir,"reach.csv"),false) : null;
            reach?.WriteLine("side,step,window,count,hp,wristX,wristY,wristZ,handU,handV,gripX,gripY,gripZ,gripU,gripV,"
                +"heelX,heelY,heelZ,heelU,heelV,pointX,pointY,pointZ,pointU,pointV,"
                +"foeBaseX,foeBaseY,foeBaseZ,baseU,baseV,foeTipX,foeTipY,foeTipZ,tipU,tipV");
            using var onCatch=reviewFinish ? new StreamWriter(Path.Combine(dir,"on_catch.csv"),false) : null;
            onCatch?.WriteLine("side,t,heelX,heelY,heelZ,pointX,pointY,pointZ,foeBaseX,foeBaseY,foeBaseZ,foeTipX,foeTipY,foeTipZ");
            using var settle=reviewFinish ? new StreamWriter(Path.Combine(dir,"settle.csv"),false) : null;
            settle?.WriteLine("side,test,t,move,hp,guard,up,roll,elbow,wrist,step,wx,wy,wz,tx,ty,tz,gripMM,file");
            bool reviewGlint=glintPass=="1" || edgeReview;
            using var glintLog=reviewGlint ? new StreamWriter(Path.Combine(dir,"glint.csv"),false) : null;
            glintLog?.WriteLine("side,t,pressed,window,guarding,deflects,hp,glint,shot");
            bool reviewImpact=Environment.GetEnvironmentVariable("LOOK_IMPACT")=="1";
            int impactStep=0;
            int.TryParse(Environment.GetEnvironmentVariable("LOOK_IMPACT_FROM"),out int firstImage);
            if (reviewImpact && (firstImage<0 || firstImage>=560 || (firstImage&1)!=0))
                throw new ArgumentOutOfRangeException(nameof(firstImage),"Resume on an even step between 0 and 558.");
            using var impact=reviewImpact ? new StreamWriter(Path.Combine(dir,"impact.csv"),false) : null;
            impact?.WriteLine("stage,side,attack,tick,damage,hp,stop,serial,vertices,age,u,v,sweep,bx,by,bz,tx,ty,tz,frame");
            bool reviewWake=Environment.GetEnvironmentVariable("LOOK_WAKE")=="1";
            using var wake=reviewWake ? new StreamWriter(Path.Combine(dir,"wake.csv"),false) : null;
            wake?.WriteLine("stage,side,tick,age,stop,hp,vertices,samples,baseX,baseY,baseZ,tipX,tipY,tipZ,tipU,tipV,frame");
            using var ground=reviewWake || reviewImpact || reviewFinish ? null : new StreamWriter(Path.Combine(dir,"ground.csv"),false);
            ground?.WriteLine("stage,hero,side,action,tick,shot,rootY,soleL,soleR,bodyX,bodyZ,width,depth,opacity,leftOpacity,rightOpacity,leftError,rightError,bodyU,bodyV,leftU,leftV,rightU,rightV");
            using var report=new StreamWriter(Path.Combine(dir,"framing.csv"),false);
            report.WriteLine("stage,hero,side,shot,width,height,rootX,rootY,headX,headY,tipX,tipY,opponentX,opponentY,cameraZ");
            bool previousStage=false;
            Take(StageThemeId.Sanctuary,HeroId.WuYong,HeroId.XuXiao,1280,720);
            Take(StageThemeId.BambooShrine,HeroId.WuYong,HeroId.SunDeng,1560,720);
            Take(StageThemeId.CrimsonCliff,HeroId.XuXiao,HeroId.LiuQuanwei,1280,720);
            Take(StageThemeId.FrostBridge,HeroId.SunDeng,HeroId.WuYong,1560,720);

            void Take(StageThemeId theme,HeroId hero,HeroId enemy,int width,int height)
            {
                if (reviewGlint && theme!=StageThemeId.Sanctuary) return;
                if ((reviewImpact || reviewFinish) && hero!=HeroId.WuYong) return;
                string selected = Environment.GetEnvironmentVariable("LOOK_STAGE");
                if (!string.IsNullOrEmpty(selected) && Array.IndexOf(selected.Split(','), theme.ToString()) < 0) return;
                // Let the previous harness dispose its stage before reclaiming
                // orphaned imported textures. Never collect between paired views.
                if (previousStage) UnityEditor.EditorUtility.UnloadUnusedAssetsImmediate();
                previousStage=true;
                using var h=new TestHarness(hero,enemy,assets,withAtmosphere:true);
                var cam=h.Cam;
                var f=h.P1;
                var g=h.P2;
                cam.aspect=(float)width/height;
                cam.nearClipPlane=.12f;
                cam.farClipPlane=180f;
                cam.clearFlags=CameraClearFlags.SolidColor;
                var sun=CreateDirLight(h.Root.transform,"KeySun",Quaternion.identity,Color.white,1f,true);
                SF4ArenaBootstrap.ApplyTsushimaStageLighting(theme,sun,cam);
                h.HitFeel.SetKeySunLight(sun,sun.intensity);
                h.HitFeel.ApplyGraphicsTier(2);
                h.HitFeel.ApplyStageColorGrading(theme);
                h.Atmo.ConfigureForStage(theme,assets);
                h.Atmo.SimulateParticlesForCapture(1.45f);
                var root=new GameObject("Stage");
                root.transform.SetParent(h.Root.transform,false);
                using var stage=LoadGlbInto(Path.Combine(assets,StageGlbName(theme)),root.transform,
                    isHero:false,legacyAnim:false,out _,out _);
                root.transform.position=new Vector3(-5f,0f,0f);
                root.transform.rotation=Quaternion.Euler(0f,180f,0f);
                SF4ArenaBootstrap.ConfigureStageShadows(root.transform);
                h.Engine.SetLaunchConfigForTest(new MatchLaunchConfig {
                    playerHero=hero, opponentHero=enemy, glbRootPath=assets, stageTheme=theme,
                    aiDifficulty=1, courtRules=true, enable20ClashBind=true
                });
                // URP inherits the target's format for the camera colour buffer.
                // Keep lighting and bloom in HDR until after the ACES pass.
                var target=new RenderTexture(width,height,24,RenderTextureFormat.ARGBHalf,RenderTextureReadWrite.Linear);
                target.antiAliasing=2;
                if (!target.Create()) throw new InvalidOperationException("Failed to create HDR camera target");
                bool compare=Environment.GetEnvironmentVariable("LOOK_HDR_PAIR")=="1";
                RenderTexture legacyTarget=null;
                var pixels=new Texture2D(width,height,TextureFormat.RGB24,false);
                RenderTexture armTarget=null;
                Texture2D armPixels=null;
                int count=0;
                void Step(FighterInputState a,FighterInputState b)
                {
                    for(int i=0;i<120;i++)
                    {
                        h.HitFeel.Step(1f/60f,f.transform.position,f.Facing,f.Hero,g.transform.position,g.Facing,
                            g.Hero,false,hitStopActive:h.Engine.HitStopTicks>0);
                        if(!h.HitFeel.IsTimeFrozen) break;
                    }
                    h.Engine.StepDeterministicFixedTick(a,b);
                    h.HitFeel.FitFinalPoseForCapture();
                }
                void Begin(int side,float gap)
                {
                    h.Engine.TriggerRematch();
                    h.PrepareCleanBout(side*gap);
                    f.Facing=side;
                    g.Facing=-side;
                    for(int t=0;t<65;t++) Step(default,default);
                }
                // The comparison is on the same final pose. Only replace the three
                // contact patches while rendering the original distribution.
                void SampleGround(int side,string action,int tick,string shot)
                {
                    var (body,left,right)=f.ContactShadowsForTest;
                    var soles=f.SolesForTest;
                    var a=soles.left.position;
                    var b=soles.right.position;
                    var origin=f.transform.position;
                    float Opacity(Transform patch) => patch.GetComponent<Renderer>().sharedMaterial.GetColor("_Color").a;
                    string Screen(Transform patch)
                    {
                        var p=cam.WorldToViewportPoint(patch.position);
                        return CourtNumber(p.x)+","+CourtNumber(p.y);
                    }
                    float Error(Transform patch,Vector3 sole) => Vector3.ProjectOnPlane(patch.position-sole,Vector3.up).magnitude;
                    ground.WriteLine(string.Join(",",theme,hero,side,action,tick,shot,CourtNumber(origin.y),
                        CourtNumber(a.y),CourtNumber(b.y),CourtNumber(body.position.x),CourtNumber(body.position.z),
                        CourtNumber(body.localScale.x),CourtNumber(body.localScale.y),CourtNumber(Opacity(body)),
                        CourtNumber(Opacity(left)),CourtNumber(Opacity(right)),CourtNumber(Error(left,a)),
                        CourtNumber(Error(right,b)),Screen(body),Screen(left),Screen(right)));
                    if (string.IsNullOrEmpty(shot)) return;
                    ground.Flush();
                    var patches=new[]{body,left,right};
                    var scale=Array.ConvertAll(patches,patch=>patch.localScale);
                    var position=Array.ConvertAll(patches,patch=>patch.position);
                    var original=Array.ConvertAll(patches,patch=>patch.GetComponent<Renderer>().sharedMaterial);
                    var legacy=new Material(original[0]);
                    try
                    {
                        var color=legacy.GetColor("_Color");
                        color.a=.82f;
                        legacy.SetColor("_Color",color);
                        legacy.SetFloat("_Softness",.72f);
                        foreach (var patch in patches) patch.GetComponent<Renderer>().sharedMaterial=legacy;
                        bool feet=origin.y<.35f;
                        float x=feet ? .5f*(a.x+b.x) : origin.x+f.DisplayRoomForTest+f.WuStrideForTest;
                        float z=feet ? Mathf.Lerp(origin.z,.5f*(a.z+b.z),.7f) : origin.z;
                        float spread=feet ? Mathf.Abs(a.x-b.x) : .55f;
                        float size=Mathf.Lerp(1.22f,.56f,Mathf.Clamp01(origin.y/2.6f));
                        body.position=new Vector3(x,.015f,z);
                        body.localScale=new Vector3(size*Mathf.Clamp(.84f+spread*.42f,.88f,1.36f),size*.78f,1f);
                        void OldFoot(Transform patch,Vector3 at)
                        {
                            float extent=Mathf.Lerp(.41f,0f,Mathf.Clamp01(at.y/.48f));
                            patch.position=new Vector3(at.x,.019f,at.z);
                            patch.localScale=new Vector3(1.18f*extent,extent,1f);
                        }
                        OldFoot(left,a);
                        OldFoot(right,b);
                        SaveCourtFrame(h,Path.Combine(dir,"old_ground_"+shot),target,pixels,false,shot.EndsWith(".png"));
                    }
                    finally
                    {
                        for(int i=0;i<patches.Length;i++)
                        {
                            patches[i].GetComponent<Renderer>().sharedMaterial=original[i];
                            patches[i].position=position[i];
                            patches[i].localScale=scale[i];
                        }
                        UnityEngine.Object.DestroyImmediate(legacy);
                    }
                }
                const string finishProp="_CourtBladeFinish";
                var steelMats=new HashSet<Material>();
                if (reviewFinish || reviewGlint)
                {
                    foreach (var renderer in f.GetComponentsInChildren<Renderer>(true))
                        foreach (var mat in renderer.sharedMaterials)
                            if (mat!=null && mat.HasProperty("_BladeSteel") && mat.GetFloat("_BladeSteel")>.5f)
                                steelMats.Add(mat);
                    if (steelMats.Count==0) throw new InvalidDataException("Missing steel atlas");
                }
                void Frame(int side,string name)
                {
                    if (resumeFinish && theme==StageThemeId.Sanctuary && side==1) return;
                    var shot=$"look_{theme}_{side}_{name}.png";
                    // Render both material responses on one frozen simulation step.
                    // Keep the original actor, light, lens and random particle states.
                    bool pair=hero==HeroId.WuYong && (name=="stance" || name=="guard" || name=="contact");
                    if (reviewFinish)
                    {
                        foreach (var mat in steelMats)
                            if (!mat.HasProperty(finishProp) || mat.GetFloat(finishProp)<.5f)
                                throw new InvalidDataException($"Missing neutral steel on {shot}");
                        try
                        {
                            foreach (var mat in steelMats) mat.SetFloat(finishProp,0f);
                            SaveCourtFrame(h,Path.Combine(dir,"before_"+shot),target,pixels,count==0,true);
                        }
                        finally { foreach (var mat in steelMats) mat.SetFloat(finishProp,1f); }
                    }
                    else if (pair)
                    {
                        var lane=Shader.GetGlobalVector("_DuelLaneBounce");
                        if (lane.w < .99f) throw new InvalidDataException("Missing court lighting profile");
                        try
                        {
                            Shader.SetGlobalVector("_DuelLaneBounce",new Vector4(lane.x,lane.y,lane.z,0f));
                            SaveCourtFrame(h,Path.Combine(dir,"before_"+shot),target,pixels,count==0,true);
                        }
                        finally { Shader.SetGlobalVector("_DuelLaneBounce",lane); }
                    }
                    SaveCourtFrame(h,Path.Combine(dir,shot),target,pixels,count++==0 && !pair,true);
                    if (compare && (name=="stance" || name=="guard" || name=="contact"))
                    {
                        if (legacyTarget==null)
                        {
                            legacyTarget=new RenderTexture(width,height,24,RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
                            legacyTarget.antiAliasing=2;
                            if (!legacyTarget.Create()) throw new InvalidOperationException("Failed to create control target");
                        }
                        SaveCourtFrame(h,Path.Combine(dir,"ldr_"+shot),legacyTarget,pixels,false,true);
                    }
                    if (pair || reviewGlint || reviewFinish)
                    {
                        // Positions along the curved blade in the bound socket.
                        // Log the half-width too so the audit can reject edge-on
                        // projections without thresholding the colour under test.
                        var socket=Array.Find(f.GetComponentsInChildren<Transform>(true),
                            node=>node.name=="WuView_weapon_r");
                        if (socket==null) throw new InvalidDataException("Wu weapon socket missing");
                        var centers=new[]{new Vector2(.016f,.454f),new Vector2(.026f,.598f),
                            new Vector2(.039f,.741f),new Vector2(.055f,.885f),
                            new Vector2(.078f,1.029f),new Vector2(.106f,1.172f)};
                        using var bladeLog=new StreamWriter(Path.Combine(dir,"blade_view.csv"),true);
                        for (int j=0;j<centers.Length;j++)
                        {
                            Vector3 v=new Vector3(-centers[j].x,-.0033f,-centers[j].y);
                            Vector3 middle=cam.WorldToViewportPoint(socket.TransformPoint(v));
                            Vector3 offset=cam.WorldToViewportPoint(socket.TransformPoint(v+Vector3.right*.026f))-middle;
                            bladeLog.WriteLine(string.Join(",",shot,j,CourtNumber(middle.x),CourtNumber(middle.y),
                                CourtNumber(offset.x),CourtNumber(offset.y)));
                        }
                    }
                    string Project(Vector3 point)
                    {
                        var xy=cam.WorldToViewportPoint(point);
                        return CourtNumber(xy.x)+","+CourtNumber(xy.y);
                    }
                    f.SampleCrossing(out _,out var tip);
                    report.WriteLine(string.Join(",",theme,hero,side,shot,width,height,Project(f.transform.position),
                        Project(f.HeadTransform.position),Project(tip),Project(g.HeadTransform.position),CourtNumber(cam.transform.position.z)));
                    report.Flush();
                    if(ground!=null && (name=="stance" || name=="guard" || name=="rise"))
                        SampleGround(side,name,-1,side==1 ? shot : "");
                }
                // Old brush, clean scene and live brush use one and the same
                // mesh, camera and combat tick. Restore all renderer state even
                // when writing a reference image fails.
                void CompareWake(SF4BladeRibbonTrail trail, string name)
                {
                    var renderer=trail.Root.GetComponent<MeshRenderer>();
                    var material=renderer.sharedMaterial;
                    const string mode="_IsRibbonTrail";
                    if (trail.ActiveVertexCount<4 || !renderer.enabled || !trail.Root.activeInHierarchy ||
                        !material.HasProperty(mode) || material.GetFloat(mode)!=2f)
                        throw new InvalidDataException($"Inactive Wu trail on {name}");
                    try
                    {
                        renderer.enabled=false;
                        SaveCourtFrame(h,Path.Combine(dir,"clean_"+name),target,pixels,false,true);
                        renderer.enabled=true;
                        material.SetFloat(mode,1f);
                        SaveCourtFrame(h,Path.Combine(dir,"wide_"+name),target,pixels,false,true);
                    }
                    finally
                    {
                        renderer.enabled=true;
                        material.SetFloat(mode,2f);
                    }
                }
                void Strike(int side)
                {
                    Begin(side,1.54f);
                    int hp=g.Health;
                    int hit=-1;
                    bool log=reviewWake && hero==HeroId.WuYong;
                    for(int t=0;t<55;t++)
                    {
                        Step(new FighterInputState {weaponPressed=t==0},default);
                        bool first=hit<0 && g.Health<hp;
                        if(first)
                        {
                            hit=t;
                            if(side==1 || reviewFinish) Frame(side,"contact");
                            if(!log) break;
                        }
                        if(!log) continue;
                        var trail=f.ActiveBladeTrail;
                        string name="";
                        int elapsed=t-hit;
                        bool sequence=theme==StageThemeId.Sanctuary &&
                            ((hit<0 && t==9) || (hit>=0 &&
                             (elapsed==3 || elapsed==8 || elapsed==11 || elapsed==15 || elapsed==23)));
                        if(first || sequence)
                        {
                            name=first && side==1 ? $"look_{theme}_1_contact.png" : $"wake_{theme}_{side}_{t:D2}.png";
                            if(!first || side!=1)
                                SaveCourtFrame(h,Path.Combine(dir,name),target,pixels,false,true);
                            if(first) CompareWake(trail,name);
                        }
                        f.SampleDisplayBlade(out var grip,out var point);
                        var projected=cam.WorldToViewportPoint(point);
                        wake.WriteLine(string.Join(",",theme,side,t,f.MoveAge,h.Engine.HitStopTicks,g.Health,
                            trail.ActiveVertexCount,trail.TotalSamplesEmitted,CourtPos(grip),CourtPos(point),
                            CourtNumber(projected.x),CourtNumber(projected.y),name));
                    }
                    if(hit<0) throw new InvalidDataException($"No contact for {hero} facing {side}");
                    wake?.Flush();
                }
                void CaptureImpact(int side,bool heavy)
                {
                    Begin(side,heavy ? 1.62f : 1.54f);
                    int hp=g.Health,hit=-1;
                    string attack=heavy ? "heavy" : "jab";
                    string prefix=$"cut_{theme}_{side}_{attack}_";
                    for (int t=0;t<(heavy ? 84 : 56);t++)
                    {
                        Step(new FighterInputState {weaponPressed=!heavy&&t==0,weaponHeldHeavy=heavy&&t==0},default);
                        int damage=hp-g.Health;
                        hp=g.Health;
                        var fx=h.Vfx;
                        if (damage>0)
                        {
                            if (hit>=0 || !fx.CourtSteelCutForTest || fx.CourtVerticesForTest==0)
                                throw new InvalidDataException($"Missing or repeated steel contact {prefix}{t}");
                            hit=t;
                        }
                        int age=hit<0 ? -1 : t-hit;
                        string frame="";
                        Vector3 xy=hit<0 ? Vector3.zero : cam.WorldToViewportPoint(fx.CourtPointForTest);
                        f.SampleDisplayBlade(out var heel,out var tip);
                        string file=prefix+t.ToString("D2");
                        // Resume a timed-out film by replaying all inputs and
                        // skipping only the already archived camera draws.
                        bool draw=impactStep++>=firstImage;
                        if (draw && (t&1)==0)
                        {
                            frame=file+".jpg";
                            SaveCourtFrame(h,Path.Combine(dir,frame),target,pixels,count++==0,false);
                        }
                        // One lossless set at contact. For motion comparisons replay
                        // only the particle geometry; never step the simulation twice.
                        if (draw && age>=0 && fx.CourtVerticesForTest>0 && ((t&1)==0 || age==0))
                        {
                            try
                            {
                                if (age==0)
                                {
                                    SaveCourtFrame(h,Path.Combine(dir,file+".png"),target,pixels,false,true);
                                    fx.CompareCutForTest(cam,2);
                                    SaveCourtFrame(h,Path.Combine(dir,"clean_"+file+".png"),target,pixels,false,true);
                                }
                                fx.CompareCutForTest(cam,1);
                                if (age==0)
                                    SaveCourtFrame(h,Path.Combine(dir,"old_"+file+".png"),target,pixels,false,true);
                                if (frame!="")
                                    SaveCourtFrame(h,Path.Combine(dir,"old_"+frame),target,pixels,false,false);
                            }
                            finally { fx.CompareCutForTest(cam,0); }
                        }
                        impact.WriteLine(string.Join(",",theme,side,attack,t,damage,hp,h.Engine.HitStopTicks,
                            fx.CourtContactCountForTest,fx.CourtVerticesForTest,CourtNumber(fx.CourtAgeForTest),
                            CourtNumber(xy.x),CourtNumber(xy.y),CourtNumber(fx.CourtSweepForTest),
                            CourtPos(heel),CourtPos(tip),frame));
                        impact.Flush();
                    }
                    if (hit<0) throw new InvalidDataException("No blade contact for "+prefix);
                    Debug.Log($"[SF4VisualSelfCheck] {prefix} contact on {hit}, completed {impactStep}/560 input steps.");
                }
                void CaptureJumps()
                {
                    if (ground==null) return;
                    foreach (int side in new[]{1,-1})
                    {
                        Begin(side,3.24f);
                        bool rose=false,landed=false;
                        for (int t=0;t<80;t++)
                        {
                            Step(new FighterInputState {vertical=t<2 ? 1 : 0},default);
                            float y=f.transform.position.y;
                            bool landing=rose && !landed && y<=.01f;
                            if(y>.35f) rose=true;
                            if(landing) landed=true;
                            string file="";
                            if(side==1 && hero==HeroId.WuYong && (t==2 || t==7 || t==18 || landing))
                            {
                                file=$"jump_{theme}_{t:00}.jpg";
                                SaveCourtFrame(h,Path.Combine(dir,file),target,pixels,false,false);
                            }
                            SampleGround(side,"jump",t,file);
                        }
                    }
                    ground.Flush();
                }
                // No camera draws are needed for either jump on the bridge.
                // Flush both traces before the expensive first software draw.
                bool earlyJumps=theme==StageThemeId.FrostBridge;
                try
                {
                    if (reviewFinish)
                    {
                        foreach (int side in new[]{1,-1})
                        {
                            Begin(side,3.24f);
                            Frame(side,"stance");
                            for (int i=0;i<32;i++) Step(new FighterInputState {guardHeld=true},default);
                            Frame(side,"guard");
                            Strike(side);
                            if (theme!=StageThemeId.Sanctuary) continue;

                            // At arm's length a projected overlap does not imply a 3-D hit.
                            // Record the final view rig and both displayed blade segments.
                            Begin(side,1.30f);
                            var nodes=f.GetComponentsInChildren<Transform>(true);
                            var wristNode=Array.Find(nodes,x=>x.name=="WuView_hand_r");
                            var gripNode=Array.Find(nodes,x=>x.name=="WuView_weapon_r");
                            if (wristNode==null || gripNode==null) throw new InvalidDataException("Missing Wu view rig");
                            string Location(Vector3 p)
                            {
                                var screen=cam.WorldToViewportPoint(p);
                                return CourtPos(p)+","+CourtNumber(screen.x)+","+CourtNumber(screen.y);
                            }
                            var shoulderNode=Array.Find(nodes,x=>x.name=="WuView_arm_r");
                            var elbowNode=Array.Find(nodes,x=>x.name=="WuView_forearm_r");
                            if (shoulderNode==null || elbowNode==null) throw new InvalidDataException("Missing arm");
                            Quaternion lastUpper=shoulderNode.localRotation;
                            void RecordArm(string test,int tick)
                            {
                                f.SampleCrossing(out var baseNow,out var tipNow);
                                var upper=shoulderNode.localRotation;
                                var poseRoll=Mathf.DeltaAngle(0f,2f*Mathf.Atan2(upper.y,upper.w)*Mathf.Rad2Deg);
                                string file=$"arm_{side}_{test}_{tick:D3}.jpg";
                                settle.WriteLine(string.Join(",",side,test,tick,(int)f.CurrentMove,f.Health,f.IsGuarding?1:0,
                                    CourtNumber((tipNow-baseNow).normalized.y),CourtNumber(poseRoll),
                                    CourtNumber(Vector3.Angle(shoulderNode.up,elbowNode.up)),
                                    CourtNumber(Vector3.Angle(elbowNode.up,wristNode.up)),
                                    CourtNumber(Quaternion.Angle(upper,lastUpper)),
                                    CourtPos(wristNode.position-f.transform.position),CourtPos(tipNow-f.transform.position),
                                    CourtNumber(Vector3.Distance(gripNode.position,wristNode.position)*1000f),file));
                                lastUpper=upper;
                                settle.Flush();
                                // Resume the same fixed-step stream. Keep one overlap
                                // at t130 and regenerate all pose data to check it.
                                if (resumeFinish && side==1 && (test=="tap" || tick<130)) return;
                                // Sequence checks need every step, but only the paired
                                // material stills need a full 720p render on llvmpipe.
                                if (armTarget==null)
                                {
                                    armTarget=new RenderTexture(640,360,24,RenderTextureFormat.ARGBHalf,RenderTextureReadWrite.Linear);
                                    armTarget.antiAliasing=2;
                                    if (!armTarget.Create()) throw new InvalidOperationException("Guard sequence target");
                                    armPixels=new Texture2D(640,360,TextureFormat.RGB24,false);
                                }
                                SaveCourtFrame(h,Path.Combine(dir,file),armTarget,armPixels,false,false);
                            }
                            int startHealth=f.Health, startCount=h.Engine.DeflectsForTest;
                            int firstHit=SF4HeroCatalog.FrameData(enemy,MoveId.Jab).startup;
                            for (int t=0;t<36;t++)
                            {
                                Step(new FighterInputState {guardHeld=t==firstHit-3},new FighterInputState {weaponPressed=t==0});
                                if (t>=6) RecordArm("tap",t);
                                if (t<firstHit-4 || t>firstHit+2) continue;
                                int caught=h.Engine.DeflectsForTest-startCount;
                                if (f.Health!=startHealth || caught!=(t>=firstHit?1:0))
                                    throw new InvalidDataException($"Unexpected deflection on {side}, {t}");
                                f.SampleCrossing(out var heel,out var point);
                                g.SampleCrossing(out var foeBase,out var foeTip);
                                reach.WriteLine(string.Join(",",side,t,f.ParryWindowTicks,caught,f.Health,
                                    Location(wristNode.position),Location(gripNode.position),Location(heel),
                                    Location(point),Location(foeBase),Location(foeTip)));
                                if (t==firstHit-2) Frame(side,"meet");
                                if (t==firstHit)
                                {
                                    var axes=h.Engine.DeflectAxesForTest;
                                    onCatch.WriteLine(string.Join(",",side,t,CourtPos(axes.heel),CourtPos(axes.tip),
                                        CourtPos(axes.otherBase),CourtPos(axes.otherTip)));
                                    Frame(side,"deflect");
                                }
                            }
                            reach.Flush();
                            onCatch.Flush();
                            Begin(side,1.43f);
                            bool chained=false,finished=false;
                            int freeSteps=0;
                            for (int t=0;t<178 && freeSteps<32;t++)
                            {
                                var command=new FighterInputState {weaponPressed=t==0};
                                if (!chained && f.CurrentMove==MoveId.Jab && f.MoveAge==14)
                                    chained=command.weaponPressed=true;
                                if (!finished && f.CurrentMove==MoveId.Cross && f.MoveAge==16)
                                    finished=command.weaponPressed=true;
                                if (t>0 && f.CurrentMove==MoveId.None)
                                    command.guardHeld=++freeSteps<=16;
                                Step(command,default);
                                if (t>=105) RecordArm("combo",t);
                                else lastUpper=shoulderNode.localRotation;
                            }
                            settle.Flush();
                        }
                        return;
                    }
                    if (reviewGlint)
                    {
                        // Both draws use the final skin, camera and simulation step.
                        // Change only the response of the selected odachi atlas.
                        const string flag="_CourtParryGlint";
                        var cameraData=cam.GetUniversalAdditionalCameraData();
                        if (edgeReview)
                        {
                            // Exercise both power and refresh-rate changes before capturing.
                            foreach (var pair in new[]{(2,60),(3,120),(3,90),(3,60),(0,60),(1,60),(2,60)})
                            {
                                h.HitFeel.ApplyGraphicsTier(pair.Item1,pair.Item2);
                                bool high=pair.Item1>=2;
                                var expected=high && pair.Item2==60
                                    ? AntialiasingMode.FastApproximateAntialiasing : AntialiasingMode.None;
                                if (cam.allowMSAA!=high || !cameraData.renderPostProcessing || cameraData.antialiasing!=expected)
                                    throw new InvalidDataException("Wrong camera anti-aliasing for "+pair);
                            }
                        }
                        int hit=SF4HeroCatalog.FrameData(enemy,MoveId.Jab).startup;
                        foreach (int side in new[]{1,-1})
                        {
                            Begin(side,1.30f);
                            int initial=f.Health;
                            int deflections=h.Engine.DeflectsForTest;
                            for (int t=0;t<=hit+2;t++)
                            {
                                bool pressed=t==hit-3;
                                Step(new FighterInputState {guardHeld=pressed},new FighterInputState {weaponPressed=t==0});
                                if (t<hit-4) continue;
                                bool lit=f.ParryWindowTicks>0;
                                int countNow=h.Engine.DeflectsForTest-deflections;
                                if (f.Health!=initial || countNow!=(t>=hit?1:0) || lit!=(t>=hit-3 && t<hit))
                                    throw new InvalidDataException($"Unexpected deflection on {side}, {t}");
                                string name=$"glint_{t:D2}";
                                string file=$"look_{theme}_{side}_{name}.png";
                                foreach (var mat in steelMats)
                                    if (!mat.HasProperty(flag) || (mat.GetFloat(flag)>.5f)!=lit)
                                        throw new InvalidDataException($"Wrong glint on {side}, {t}");
                                Frame(side,name);
                                if (edgeReview && (lit || t==hit))
                                {
                                    var previousAA=cameraData.antialiasing;
                                    if (previousAA!=AntialiasingMode.FastApproximateAntialiasing)
                                        throw new InvalidDataException("Missing edge filtering");
                                    try
                                    {
                                        cameraData.antialiasing=AntialiasingMode.None;
                                        SaveCourtFrame(h,Path.Combine(dir,"aa_off_"+file),target,pixels,false,true);
                                    }
                                    finally { cameraData.antialiasing=previousAA; }
                                }
                                else if (lit)
                                {
                                    try
                                    {
                                        foreach (var mat in steelMats) mat.SetFloat(flag,0f);
                                        SaveCourtFrame(h,Path.Combine(dir,"old_"+file),target,pixels,false,true);
                                    }
                                    finally { foreach (var mat in steelMats) mat.SetFloat(flag,1f); }
                                }
                                glintLog.WriteLine(string.Join(",",side,t,pressed?1:0,f.ParryWindowTicks,
                                    f.IsGuarding?1:0,countNow,f.Health,lit?1:0,file));
                                glintLog.Flush();
                            }
                        }
                        return;
                    }
                    if (reviewImpact)
                    {
                        foreach (bool heavy in new[]{false,true})
                            foreach (int face in new[]{1,-1}) CaptureImpact(face,heavy);
                        return;
                    }
                    if (earlyJumps) CaptureJumps();
                    foreach(int side in new[]{1,-1})
                    {
                        Begin(side,3.24f);
                        Frame(side,"stance");
                        for(int t=0;t<32;t++) Step(new FighterInputState {guardHeld=true},default);
                        Frame(side,"guard");
                        if (hero == HeroId.WuYong)
                        {
                            // Strike and follow-through are sampled at the high blade arcs
                            // measured in the mirrored 60 Hz ward trace, including hit stop.
                            Begin(side,1.62f);
                            for(int t=0;t<=24;t++)
                                Step(new FighterInputState {kickPressed=t==0,vertical=t==0?1:0},default);
                            Frame(side,"rise");
                            Begin(side,1.62f);
                            for(int t=0;t<=60;t++)
                                Step(new FighterInputState {weaponPressed=t==0,moveX=t==0?side:0},default);
                            Frame(side,"return");
                        }
                    }
                    Strike(1);
                    if (reviewWake && hero==HeroId.WuYong) Strike(-1);
                    if (!earlyJumps) CaptureJumps();
                    report.Flush();
                }
                finally
                {
                    cam.targetTexture=null;
                    if (armTarget!=null)
                    {
                        armTarget.Release();
                        UnityEngine.Object.DestroyImmediate(armTarget);
                        UnityEngine.Object.DestroyImmediate(armPixels);
                    }
                    if (legacyTarget!=null)
                    {
                        legacyTarget.Release();
                        UnityEngine.Object.DestroyImmediate(legacyTarget);
                    }
                    target.Release();
                    UnityEngine.Object.DestroyImmediate(target);
                    UnityEngine.Object.DestroyImmediate(pixels);
                }
            }
        }

        // Re-run the court inputs without a GPU read-back to fit the sword
        // to the animated armour, before spending a full two-sided film pass.
        public static void CaptureSwordFit() => RunCourtCapture(collarOnly:false,defenseOnly:true,fitOnly:true);
        public static void CaptureDefense() => RunCourtCapture(collarOnly:false,defenseOnly:true);
        public static void CaptureGrip() => RunCourtCapture(collarOnly:false,defenseOnly:true,gripOnly:true);
        public static void CaptureCollar() => RunCourtCapture(collarOnly: true);
        public static void CaptureCourt() => RunCourtCapture(collarOnly: false);

        private static void RunCourtCapture(bool collarOnly, bool defenseOnly=false, bool gripOnly=false, bool fitOnly=false)
        {
            if (SystemInfo.graphicsDeviceType == GraphicsDeviceType.Null)
                throw new InvalidOperationException("Requires a rendering device.");
            SF4iOSFrameworkBuilder.SetupURPAndMainScene();
            string assets = Path.GetFullPath("../App/Resources/DuelCharacters");
            string dir = Path.GetFullPath("../build/sf4-screenshots");
            Directory.CreateDirectory(dir);
            if (defenseOnly)
            {
                CaptureCourtHero(HeroId.WuYong,assets,dir,null,defenseOnly:true,gripOnly:gripOnly,fitOnly:fitOnly);
                return;
            }
            if (collarOnly)
            {
                // Load the real arena pair, without decoding every other character
                // twice or truncating the stance and match traces of a full run.
                CaptureCourtHero(HeroId.WuYong,assets,dir,null,collarOnly:true);
                return;
            }
            SF4iOSFrameworkBuilder.RunPreflightAssetVerification();
            using var csv = new StreamWriter(Path.Combine(dir,"court.csv"),false);
            csv.Write("hero,case,side,t,face,move,age,down,guard,crouch,blocking,rx,ry,rz,px,py,pz,hx,hy,hz");
            foreach (string leg in new[] {"l","r"})
                foreach (string field in new[] {"hipx","hipy","hipz","kneex","kneey","kneez","footx","footy","footz",
                    "solex","soley","solez","bend","roll","tilt","step","poleForward","poleDepth","femur","tibia"})
                    csv.Write(","+leg+field);
            csv.WriteLine(",shot");
            foreach (HeroId hero in new[] {HeroId.WuYong, HeroId.XuXiao, HeroId.SunDeng, HeroId.LiuQuanwei})
                CaptureCourtHero(hero,assets,dir,csv);
            // Preserve all per-tick legacy Wu checks. Only reduce disk and software-render costs.
            RecordWuBouts(true);
        }

        private static void SaveCourtFrame(TestHarness h,string path,RenderTexture target,Texture2D pixels,
            bool warmup,bool png)
        {
            // No player-loop skinning pass between Camera.Render calls in batch mode.
            // Invalidate previous GPU skin buffers, including newly reactivated meshes.
            foreach(var sk in h.Root.GetComponentsInChildren<SkinnedMeshRenderer>(true))
            {
                if (!sk.enabled || !sk.gameObject.activeInHierarchy || sk.sharedMesh==null) continue;
                sk.forceMatrixRecalculationPerRender=true;
                var mesh=sk.sharedMesh;
                var bounds=sk.localBounds;
                sk.sharedMesh=null;
                sk.sharedMesh=mesh;
                sk.localBounds=bounds;
            }
            var cam=h.Cam;
            var active=RenderTexture.active;
            var previous=cam.targetTexture;
            var previousWrite=GL.sRGBWrite;
            RenderTexture display=null;
            try
            {
                cam.targetTexture=target;
                if(warmup) cam.Render();
                cam.Render();
                if (target.format==RenderTextureFormat.ARGBHalf)
                {
                    // Resolve into the same sRGB byte format used by PNG and JPG.
                    display=RenderTexture.GetTemporary(target.width,target.height,0,
                        RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
                    GL.sRGBWrite=true;
                    Graphics.Blit(target,display);
                }
                RenderTexture.active=display!=null ? display : target;
                pixels.ReadPixels(new Rect(0,0,target.width,target.height),0,0);
                pixels.Apply(false);
                File.WriteAllBytes(path,png ? pixels.EncodeToPNG() : pixels.EncodeToJPG(83));
            }
            finally
            {
                cam.targetTexture=previous;
                RenderTexture.active=active;
                GL.sRGBWrite=previousWrite;
                if (display!=null) RenderTexture.ReleaseTemporary(display);
            }
        }

        private static void RecordCollar(TestHarness h,string dir,Action<int,float,int> begin,
            Action<FighterInputState,FighterInputState> step)
        {
            var f=h.P1;
            var head=f.HeadTransform;
            if (head==null || head.parent==null || f.HeadgearRig==null)
                throw new InvalidDataException("Wu collar check requires the live head, neck and helmet rig.");
            var nodes=f.GetComponentsInChildren<Transform>(true);
            Renderer FindMesh(string name)
            {
                var node=Array.Find(nodes,t=>string.Equals(t.name,name,StringComparison.OrdinalIgnoreCase));
                var mesh=node!=null ? node.GetComponentInChildren<Renderer>(true) : null;
                if(mesh==null) throw new InvalidDataException("Missing Wu mesh: "+name);
                return mesh;
            }
            var portrait=FindMesh("WuYong_HighResHead");
            var helmet=FindMesh("Wu_Headgear");
            var seal=FindMesh("WuYong_InnerNeckSeal");
            bool Visible(Renderer mesh) => mesh.enabled && mesh.gameObject.activeInHierarchy;
            var cam=h.Cam;
            var oldPosition=cam.transform.position;
            var oldRotation=cam.transform.rotation;
            var oldFov=cam.fieldOfView;
            bool original=f.IsHeadgearWorn;
            const int size=720;
            var target=new RenderTexture(size,size,24,RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
            var pixels=new Texture2D(size,size,TextureFormat.RGB24,false);
            int count=0;
            try
            {
                if(!target.Create()) throw new InvalidOperationException("Cannot allocate Wu collar render target.");
                using var log=new StreamWriter(Path.Combine(dir,"collar.csv"),false);
                log.WriteLine("side,pose,view,helmet,portrait,seal,hx,hy,hz,nx,ny,nz,cx,cy,cz,shot");
                foreach(int side in new[]{1,-1})
                {
                    begin(side,3.8f,0);
                    foreach(bool low in new[]{false,true})
                    {
                        var input=new FighterInputState();
                        if(low) input.vertical=-1;
                        for(int t=0;t<36;t++) step(input,default);
                        if(f.IsCrouching!=low || f.CurrentMove!=MoveId.None || f.Facing*side<=0)
                            throw new InvalidDataException($"Unsettled collar pose: side={side} low={low}");
                        var neck=head.parent;
                        var center=Vector3.Lerp(head.position,neck.position,.12f);
                        var front=Vector3.ProjectOnPlane(head.forward,Vector3.up).normalized;
                        if(Vector3.Dot(front,Vector3.right)*side<0f) front=-front;
                        var profile=Vector3.Cross(Vector3.up,front)*side;
                        string pose=low?"low":"idle";
                        foreach(string view in new[]{"threequarter","profile","back"})
                        {
                            // Keep the frame fixed across both toggles. A slightly
                            // elevated rear angle exposes the nape behind the plate.
                            var offset=view=="back" ? -front+Vector3.up*.24f :
                                view=="profile" ? profile : front+profile;
                            var eye=center+offset.normalized*1.08f;
                            cam.transform.position=eye;
                            cam.transform.LookAt(center,Vector3.up);
                            cam.fieldOfView=34.8f;
                            Color32[] bare=null;
                            foreach(bool worn in new[]{false,true})
                            {
                                // No simulation ticks between shots. Repeated requests
                                // from the lobby and launch configuration must be safe.
                                for(int pass=0;pass<2;pass++)
                                {
                                    f.SetHeadgearVisible(worn,instant:true);
                                    if(f.IsHeadgearWorn!=worn || f.HeadgearRig.IsEffectivelyVisible!=worn ||
                                       Visible(helmet)!=worn || Visible(portrait)==worn || !Visible(seal))
                                        throw new InvalidDataException($"Wu helmet state mismatch: worn={worn}, pass={pass}");
                                }
                                string shot=$"collar_{(side>0?"R":"L")}_{pose}_{view}_{(worn?"on":"off")}.png";
                                SaveCourtFrame(h,Path.Combine(dir,shot),target,pixels,count==0,png:true);
                                var sample=pixels.GetPixels32();
                                if(!worn) bare=sample;
                                else
                                {
                                    // Catch stale GPU skinning or a blank frame even
                                    // when the scene graph reports correct visibility.
                                    int changed=0;
                                    for(int y=size/3;y<9*size/10;y+=8)
                                    for(int x=size/4;x<3*size/4;x+=8)
                                    {
                                        int i=y*size+x;
                                        var a=bare[i]; var b=sample[i];
                                        if(Math.Abs(a.r-b.r)+Math.Abs(a.g-b.g)+Math.Abs(a.b-b.b)>36) changed++;
                                    }
                                    if(changed<12) throw new InvalidDataException("No visible helmet change: "+shot);
                                }
                                log.WriteLine(string.Join(",",side,pose,view,Visible(helmet)?1:0,Visible(portrait)?1:0,
                                    Visible(seal)?1:0,CourtPos(head.position),CourtPos(neck.position),CourtPos(eye),shot));
                                count++;
                            }
                        }
                    }
                }
                Debug.Log($"[Court] Wu collar checks complete: {count} frames");
            }
            finally
            {
                f.SetHeadgearVisible(original,instant:true);
                cam.transform.SetPositionAndRotation(oldPosition,oldRotation);
                cam.fieldOfView=oldFov;
                target.Release();
                UnityEngine.Object.DestroyImmediate(target);
                UnityEngine.Object.DestroyImmediate(pixels);
            }
        }

        // A positive gap on any projected axis separates the whole helmet
        // from the opposing blade segment, even between the sampled vertices.
        // A nonpositive result alone cannot establish a 3D mesh collision.
        sealed class CourtHelmet : IDisposable
        {
            readonly Renderer[] parts;
            readonly List<Vector3> vertices = new List<Vector3>();
            readonly Mesh pose = new Mesh();
            readonly Vector2[] normals = new Vector2[9];
            readonly float[] low = new float[9], high = new float[9];

            public CourtHelmet(SF4FighterController owner)
            {
                var root = Array.Find(owner.GetComponentsInChildren<Transform>(true),
                    bone => string.Equals(bone.name,"Wu_Headgear",StringComparison.OrdinalIgnoreCase));
                parts = root != null ? root.GetComponentsInChildren<Renderer>(true) : Array.Empty<Renderer>();
                for (int j=0; j<8; j++)
                {
                    float angle=j*Mathf.PI/8f;
                    normals[j]=new Vector2(Mathf.Cos(angle),Mathf.Sin(angle));
                }
            }

            public float Gap(Camera cam, Vector3 heel, Vector3 tip, out int count)
            {
                Vector2 Project(Vector3 pt)
                {
                    Vector3 p=cam.WorldToViewportPoint(pt);
                    return new Vector2(p.x*640f,p.y*360f);
                }
                Vector2 a=Project(heel), b=Project(tip);
                normals[8]=Vector2.Perpendicular(b-a).normalized;
                count=0;
                for (int j=0; j<normals.Length; j++)
                {
                    low[j]=float.PositiveInfinity;
                    high[j]=float.NegativeInfinity;
                }
                foreach (var part in parts)
                {
                    if (!part.enabled || !part.gameObject.activeInHierarchy) continue;
                    Matrix4x4 matrix=part.localToWorldMatrix;
                    if (part is SkinnedMeshRenderer skin && skin.sharedMesh!=null)
                    {
                        skin.BakeMesh(pose,false);
                        pose.GetVertices(vertices);
                        matrix=Matrix4x4.TRS(part.transform.position,part.transform.rotation,Vector3.one);
                    }
                    else
                    {
                        var filter=part.GetComponent<MeshFilter>();
                        if (filter==null || filter.sharedMesh==null || !filter.sharedMesh.isReadable) continue;
                        filter.sharedMesh.GetVertices(vertices);
                    }
                    count+=vertices.Count;
                    foreach (var vertex in vertices)
                    {
                        Vector2 point=Project(matrix.MultiplyPoint3x4(vertex));
                        for (int j=0; j<normals.Length; j++)
                        {
                            float v=Vector2.Dot(normals[j],point);
                            low[j]=Mathf.Min(low[j],v);
                            high[j]=Mathf.Max(high[j],v);
                        }
                    }
                }
                if (count==0) return 0f;
                float gap=float.NegativeInfinity;
                for (int j=0; j<normals.Length; j++)
                {
                    float left=Vector2.Dot(normals[j],a), right=Vector2.Dot(normals[j],b);
                    float sep=Mathf.Max(Mathf.Min(left,right)-high[j],low[j]-Mathf.Max(left,right));
                    gap=Mathf.Max(gap,sep);
                }
                return gap;
            }

            public void Dispose() => UnityEngine.Object.DestroyImmediate(pose);
        }

        // Same three skinned odachi vertices as RecordWuBouts. A socket alone
        // cannot detect a reversed edge or a changed inverse bind.
        private sealed class CourtSteel : IDisposable
        {
            readonly SkinnedMeshRenderer steel;
            readonly Mesh mesh;
            readonly List<Vector3> vertices = new List<Vector3>(1611);
            public CourtSteel(SF4FighterController fighter)
            {
                foreach(var sk in fighter.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                    if(sk.sharedMesh!=null && sk.sharedMesh.vertexCount==1611 &&
                        (sk.name.IndexOf("Shogun",StringComparison.OrdinalIgnoreCase)>=0 ||
                         sk.sharedMesh.name.IndexOf("Shogun",StringComparison.OrdinalIgnoreCase)>=0)) steel=sk;
                if(steel==null) throw new InvalidDataException("Wu odachi skin missing");
                mesh=new Mesh();
            }
            public void Sample(out Vector3 tip,out Vector3 cut,out Vector3 edge)
            {
                steel.BakeMesh(mesh,false);
                mesh.GetVertices(vertices);
                Vector3 Vertex(int i)=>steel.transform.position+steel.transform.rotation*vertices[i];
                tip=Vertex(1126);
                cut=Vertex(1232);
                edge=(cut-Vertex(1143)).normalized;
            }
            public void Dispose()=>UnityEngine.Object.DestroyImmediate(mesh);
        }

        // Projected coverage cannot tell if a glove is behind another mesh
        // or cutting through it. Test transverse triangle crossings in 3D,
        // separately from the depth mask. Shared edges, coplanar faces and
        // complete containment are not classified as crossings.
        sealed class SwordGloveProbe
        {
            readonly struct Face
            {
                public readonly Vector3 a, b, c;
                public readonly Bounds box;
                public readonly byte part;
                public Face(Vector3 a, Vector3 b, Vector3 c, Bounds box, byte part)
                {
                    this.a=a; this.b=b; this.c=c; this.box=box; this.part=part;
                }

                bool PiercedBy(Vector3 u, Vector3 v)
                {
                    Vector3 edge=b-a, across=c-a, dir=v-u;
                    Vector3 h=Vector3.Cross(dir,across);
                    float det=Vector3.Dot(edge,h);
                    if (Mathf.Abs(det)<1e-12f) return false;
                    Vector3 r=u-a;
                    float x=Vector3.Dot(r,h)/det;
                    if (x<=0f || x>=1f) return false;
                    Vector3 q=Vector3.Cross(r,edge);
                    float y=Vector3.Dot(dir,q)/det;
                    if (y<=0f || x+y>=1f) return false;
                    float t=Vector3.Dot(across,q)/det;
                    return t>0.00001f && t<0.99999f;
                }

                public bool Crosses(Face f) => box.Intersects(f.box) &&
                    (PiercedBy(f.a,f.b) || PiercedBy(f.b,f.c) || PiercedBy(f.c,f.a) ||
                     f.PiercedBy(a,b) || f.PiercedBy(b,c) || f.PiercedBy(c,a));
            }

            readonly List<Face> hand = new List<Face>();
            readonly List<(Vector3[] vertices, int[] indices, byte part)> surfaces =
                new List<(Vector3[], int[], byte)>();
            readonly Vector3 grip;
            public float BindError = -1f;
            public SwordGloveProbe(Vector3 center) => grip = center;
            public void Add(Vector3[] points, int[] indices, bool right, byte part)
            {
                if (part == 6) return; // Intentional contact with Wu's own grip.
                // Keep world vertices until we know the full glove bounds.
                // Renderer enumeration order is independent of the skeleton.
                if (!right)
                {
                    surfaces.Add(((Vector3[])points.Clone(),indices,part));
                    return;
                }
                for (int i=0; i<indices.Length; i+=3)
                    hand.Add(MakeFace(points, indices, i, 0));
            }

            static Face MakeFace(Vector3[] points, int[] indices, int i, byte part)
            {
                Vector3 a=points[indices[i]], b=points[indices[i+1]], c=points[indices[i+2]];
                Bounds box=new Bounds(a,Vector3.zero);
                box.Encapsulate(b);
                box.Encapsulate(c);
                return new Face(a,b,c,box,part);
            }

            // Work in the moving grip space. Split the blade into short sections
            // so a diagonal cut doesn't test every breastplate triangle against
            // every triangle in the sword. Never include the intentional grip.
            public sealed class WeaponCheck : IDisposable
            {
                const int Count = 32;
                readonly List<Face>[] sections = new List<Face>[Count];
                readonly Bounds[] bounds = new Bounds[Count];
                readonly List<(SkinnedMeshRenderer skin, string part, int[] indices)> skins =
                    new List<(SkinnedMeshRenderer,string,int[])>();
                readonly Mesh mesh = new Mesh();
                readonly List<Vector3> points = new List<Vector3>();
                readonly StreamWriter log;
                readonly SkinnedMeshRenderer sword;
                readonly int[] indices;
                readonly Vector3[] verts = new Vector3[1611];
                public WeaponCheck(SF4FighterController owner, string path, SF4FighterController rival=null)
                {
                    for (int i=0; i<Count; ++i) sections[i]=new List<Face>();
                    foreach (var sk in owner.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                    {
                        if (sk.sharedMesh==null) continue;
                        string tag=(sk.name+" "+sk.sharedMesh.name+" "+
                            (sk.sharedMaterial!=null ? sk.sharedMaterial.name : "")).ToLowerInvariant();
                        if (sk.sharedMesh.vertexCount==1611 && tag.Contains("shogun"))
                        {
                            sword=sk; indices=sk.sharedMesh.triangles;
                            continue;
                        }
                        if (rival!=null) continue;
                        // The grip hand is deliberately in contact. The empty
                        // glove must clear the guard, hilt and blade.
                        // Both gloves share Reed_Glove_Leather. Match the mesh or
                        // object, never the material prefix, to identify the left.
                        bool offHand=(sk.name+" "+sk.sharedMesh.name).IndexOf(
                            "Reed_Glove_L",StringComparison.OrdinalIgnoreCase)>=0;
                        if ((!offHand && tag.Contains("reed_glove")) || tag.Contains("wpn_")) continue;
                        string part=offHand ? "offHand" : tag.Contains("flame_legs") ? "legs" : tag.Contains("flame_top") ? "top" :
                            tag.Contains("flame_details") ? "details" : tag.Contains("flame_armor") ? "armor" :
                            tag.Contains("flame_body") ? "body" : "other";
                        skins.Add((sk,part,sk.sharedMesh.triangles));
                    }
                    // Keep opponent contacts separate. Crossing a defending
                    // blade, armour, or one's own sleeve are different events.
                    if (rival!=null)
                    {
                        foreach (var sk in rival.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                        {
                            if (sk.sharedMesh==null) continue;
                            skins.Add((sk,sk.sharedMesh.name.Replace(',', '_'),sk.sharedMesh.triangles));
                        }
                    }
                    if (sword==null || skins.Count==0) throw new InvalidDataException("Missing steel or armour");
                    log = new StreamWriter(path,false);
                    log.WriteLine("side,test,t,part,triangles,blade,guard,tail");
                }

                static int Bin(float z) => Mathf.Clamp(Mathf.FloorToInt((z+1.6f)*14f),0,Count-1);

                Matrix4x4 Bake(SkinnedMeshRenderer skin, Matrix4x4 local)
                {
                    mesh.Clear();
                    skin.BakeMesh(mesh,false);
                    mesh.GetVertices(points);
                    return local*Matrix4x4.TRS(skin.transform.position,skin.transform.rotation,Vector3.one);
                }

                public void Test(int side, string key, int tick, Transform grip)
                {
                    var local=grip.worldToLocalMatrix;
                    var map=Bake(sword,local);
                    for(int i=0;i<verts.Length;++i) verts[i]=map.MultiplyPoint3x4(points[i]);
                    for(int i=0;i<Count;++i) sections[i].Clear();
                    for(int i=0;i<indices.Length;i+=3)
                    {
                        var face=MakeFace(verts,indices,i,6);
                        int end=Bin(face.box.max.z);
                        for(int j=Bin(face.box.min.z);j<=end;++j)
                        {
                            if(sections[j].Count==0) bounds[j]=face.box;
                            else bounds[j].Encapsulate(face.box);
                            sections[j].Add(face);
                        }
                    }
                    foreach(var (skin,part,tri) in skins)
                    {
                        if(!skin.enabled || !skin.gameObject.activeInHierarchy) continue;
                        map=Bake(skin,local);
                        for(int i=0;i<points.Count;++i) points[i]=map.MultiplyPoint3x4(points[i]);
                        int edge=0, guard=0, tail=0;
                        for(int i=0;i<tri.Length;i+=3)
                        {
                            var a=points[tri[i]]; var b=points[tri[i+1]]; var c=points[tri[i+2]];
                            var box=new Bounds(a,Vector3.zero); box.Encapsulate(b); box.Encapsulate(c);
                            int end=Bin(box.max.z), mask=0;
                            for(int j=Bin(box.min.z);j<=end;++j)
                            {
                                if(sections[j].Count==0 || !bounds[j].Intersects(box)) continue;
                                var surface=new Face(a,b,c,box,0);
                                foreach(var f in sections[j])
                                {
                                    if(!f.Crosses(surface)) continue;
                                    float z=(f.a.z+f.b.z+f.c.z)/3f;
                                    mask|=z<-.15f ? 1 : z<-.055f ? 2 : 4;
                                }
                            }
                            if((mask&1)!=0) ++edge;
                            if((mask&2)!=0) ++guard;
                            if((mask&4)!=0) ++tail;
                        }
                        log.WriteLine(string.Join(",",side,key,tick,part,tri.Length/3,edge,guard,tail));
                    }
                }

                public void Dispose()
                {
                    log.Dispose();
                    UnityEngine.Object.DestroyImmediate(mesh);
                }
            }

            // A blade can pass through a raised knee while the wrist and
            // hand are clear. Use the same skinned frame as the glove audit.
            // Count leg triangles pierced by any part of the actual sword,
            // including the hilt. A screen overlap alone is not a crossing.
            public static void CheckLegs(StreamWriter log, string action, int tick,
                Vector3[] steel, int[] edges, Vector3[] legs, int[] cloth, Vector3 grip)
            {
                if (steel == null || steel.Length != 1611 || legs == null || edges.Length == 0 || cloth.Length == 0)
                    throw new InvalidDataException("Missing Wu leg or sword surface");
                var faces = new Face[edges.Length / 3];
                Bounds box = new Bounds(steel[edges[0]], Vector3.zero);
                for (int i=0; i<faces.Length; ++i)
                {
                    faces[i] = MakeFace(steel, edges, i*3, 6);
                    box.Encapsulate(faces[i].box);
                }
                int count=0;
                var reach=steel[1126]-grip;
                if (reach.sqrMagnitude<.25f || reach.sqrMagnitude>9f)
                    throw new InvalidDataException("Expected a world-space blade");
                var axis=reach.normalized;
                float near=float.MaxValue, far=float.MinValue;
                var centre=Vector3.zero;
                for (int i=0; i<cloth.Length; i+=3)
                {
                    var leg=MakeFace(legs,cloth,i,2);
                    if (!box.Intersects(leg.box)) continue;
                    foreach (var face in faces)
                    {
                        if (!face.Crosses(leg)) continue;
                        var offset=(face.a+face.b+face.c)/3f-grip;
                        centre+=offset;
                        float extent=Vector3.Dot(axis,offset);
                        near=Mathf.Min(near,extent);
                        far=Mathf.Max(far,extent);
                        ++count;
                        break;
                    }
                }
                if (count>0) centre/=count;
                else near=far=0;
                log.WriteLine(string.Join(",",action,tick,faces.Length,cloth.Length/3,count,
                    CourtNumber(near),CourtNumber(far),CourtPos(centre)));
            }

            public string Measure(int tick, int total, int visible, int opponent,
                StreamWriter cloud=null)
            {
                if (hand.Count==0) throw new InvalidDataException("Missing sword glove surface");
                Bounds bounds=hand[0].box;
                foreach (var face in hand) bounds.Encapsulate(face.box);
                // A compact, grip-relative point cloud for offline pose fitting.
                // Quantization is never used by the intersection test.
                var saved=new HashSet<Vector3Int>();
                void Save(Vector3 v, int part)
                {
                    if (cloud==null) return;
                    Vector3Int mm=Vector3Int.RoundToInt((v-grip)*1000f);
                    if (saved.Add(mm)) cloud.WriteLine(string.Join(",",tick,part,mm.x,mm.y,mm.z));
                }
                if (cloud!=null)
                    foreach (var triangle in hand)
                    {
                        Save(triangle.a,0);
                        Save(triangle.b,0);
                        Save(triangle.c,0);
                    }
                int candidates=0;
                var hits=new int[9];
                Vector3 contact=Vector3.zero;
                int count=0;
                foreach (var surface in surfaces)
                {
                    if (cloud!=null)
                    {
                        saved.Clear();
                        foreach (var v in surface.vertices)
                            if (bounds.SqrDistance(v)<.04f) Save(v,surface.part);
                    }
                    for (int i=0; i<surface.indices.Length; i+=3)
                    {
                        var face=MakeFace(surface.vertices,surface.indices,i,surface.part);
                        if (!bounds.Intersects(face.box)) continue;
                        ++candidates;
                        foreach (var triangle in hand)
                        {
                            if (!triangle.Crosses(face)) continue;
                            ++hits[face.part];
                            contact+=(triangle.a+triangle.b+triangle.c)/3f - bounds.center;
                            ++count;
                            break;
                        }
                    }
                }
                if (count>0) contact/=count;
                return string.Join(",",tick,total,visible,opponent,hand.Count,candidates,
                    CourtNumber(contact.x),CourtNumber(contact.y),CourtNumber(contact.z),
                    hits[3],hits[2],hits[4],hits[5],hits[7],hits[8],hits[1],CourtNumber(BindError));
            }
        }

        // Compare rigid glove vertices to a second path using the skin's
        // inverse binds. A scale mistake here shifts the measured glove away
        // from its own grip even if the actual sword attachment is correct.
        static float CheckGloveSpace(SkinnedMeshRenderer skin, Vector3[] baked)
        {
            var source=skin.sharedMesh;
            var rest=source.vertices;
            var weights=source.boneWeights;
            var inverse=source.bindposes;
            var bones=skin.bones;
            float error=-1f;
            for (int i=0; i<weights.Length; ++i)
            {
                var w=weights[i];
                if (w.weight0 < .99999f) continue;
                int b=w.boneIndex0;
                var world=bones[b].TransformPoint(inverse[b].MultiplyPoint3x4(rest[i]));
                error=Mathf.Max(error,Vector3.Distance(world,baked[i]));
            }
            return error;
        }

        // Editor-only depth comparison around the bound right hand. Rasterize
        // both fighters' skinned geometry in a small crop of the live camera.
        // This is opaque geometry coverage, independent of colour and sparks.
        private static (string pixels,string faces) MeasureSwordHand(StreamWriter log, Camera camera, SF4FighterController owner,
            SF4FighterController opponent, Transform grip, string action, int tick, StreamWriter surfaces=null,
            StreamWriter cloud=null, StreamWriter lowerBody=null)
        {
            var probe = surfaces==null ? null : new SwordGloveProbe(grip.position);
            Vector3[] steel=null, legs=null;
            int[] edges=null, cloth=null;
            const int samples = 3, size = 72*samples;
            Vector3 center = camera.WorldToViewportPoint(grip.position);
            float[] glove = new float[size*size], others = new float[size*size];
            byte[] occluder = new byte[size*size];
            var mesh = new Mesh();
            int hands = 0;
            try
            {
                void Draw(SF4FighterController fighter)
                {
                    foreach (var skin in fighter.GetComponentsInChildren<SkinnedMeshRenderer>())
                    {
                        if (!skin.enabled || skin.sharedMesh == null) continue;
                        string tag = (skin.name+" "+skin.sharedMesh.name+" "+
                            (skin.sharedMaterial != null ? skin.sharedMaterial.name : "")).ToLowerInvariant();
                        mesh.Clear();
                        skin.BakeMesh(mesh, false);
                        // Like CourtSteel.Sample, BakeMesh(false) already
                        // includes the skin scale. Apply only the rigid frame.
                        var toWorld = Matrix4x4.TRS(skin.transform.position,
                            skin.transform.rotation,Vector3.one);
                        bool right = fighter == owner && tag.Contains("reed_glove") &&
                            (tag.Contains("glove_r") || (!tag.Contains("glove_l ") &&
                            (toWorld.MultiplyPoint3x4(mesh.bounds.center)-grip.position).sqrMagnitude < .04f));
                        if (right) ++hands;
                        byte group = (byte)(fighter != owner ? 3 : tag.Contains("flame_legs") ? 2 :
                            tag.Contains("flame_details") ? 4 : tag.Contains("flame_top") ? 5 :
                            tag.Contains("wpn_") ? 6 : tag.Contains("flame_body") ? 7 :
                            tag.Contains("flame_armor") ? 8 : 1);
                        float[] buffer = right ? glove : others;
                        Vector3[] pts = mesh.vertices;
                        int[] indices = mesh.triangles;
                        for (int i=0; i<pts.Length; ++i) pts[i]=toWorld.MultiplyPoint3x4(pts[i]);
                        if (right && probe!=null) probe.BindError=CheckGloveSpace(skin,pts);
                        // The rasterizer below replaces pts with camera pixels and
                        // reciprocal depth. Preserve metres for the triangle test.
                        if (lowerBody!=null && group==6) { steel=(Vector3[])pts.Clone(); edges=indices; }
                        if (lowerBody!=null && group==2) { legs=(Vector3[])pts.Clone(); cloth=indices; }
                        probe?.Add(pts,indices,right,group);
                        for (int i=0; i<pts.Length; ++i)
                        {
                            Vector3 v = camera.WorldToViewportPoint(pts[i]);
                            pts[i] = new Vector3(size*.5f + (v.x-center.x)*640f*samples,
                                size*.5f + (v.y-center.y)*360f*samples, v.z>0f ? 1f/v.z : 0f);
                        }
                        for (int i=0; i<indices.Length; i+=3)
                        {
                            Vector3 a=pts[indices[i]], b=pts[indices[i+1]], c=pts[indices[i+2]];
                            float x0=Mathf.Min(a.x,Mathf.Min(b.x,c.x)), x1=Mathf.Max(a.x,Mathf.Max(b.x,c.x));
                            float y0=Mathf.Min(a.y,Mathf.Min(b.y,c.y)), y1=Mathf.Max(a.y,Mathf.Max(b.y,c.y));
                            if (x0>=size || y0>=size || x1<0f || y1<0f) continue;
                            Vector3 u=b-a, v=c-a;
                            float det=u.x*v.y-u.y*v.x;
                            if (Mathf.Abs(det)<.00001f) continue;
                            int endX=Mathf.Min(size,Mathf.CeilToInt(x1)), endY=Mathf.Min(size,Mathf.CeilToInt(y1));
                            for (int y=Mathf.Max(0,(int)y0);y<endY;++y)
                            for (int x=Mathf.Max(0,(int)x0);x<endX;++x)
                            {
                                float dx=x+.5f-a.x, dy=y+.5f-a.y;
                                float s=(dx*v.y-dy*v.x)/det, t=(dy*u.x-dx*u.y)/det;
                                if (s<0f || t<0f || s+t>1f) continue;
                                int k=y*size+x;
                                float z=a.z+s*u.z+t*v.z;
                                if (z<=buffer[k]) continue;
                                buffer[k]=z;
                                if (!right) occluder[k]=group;
                            }
                        }
                    }
                }
                Draw(owner);
                Draw(opponent);
            }
            finally { UnityEngine.Object.DestroyImmediate(mesh); }

            int total=0, visible=0;
            var hidden = new int[9];
            for (int i=0; i<glove.Length; ++i)
            {
                if (glove[i]<=0f) continue;
                ++total;
                if (glove[i]>=others[i]) ++visible;
                else ++hidden[occluder[i]];
            }
            if (lowerBody!=null) SwordGloveProbe.CheckLegs(lowerBody,action,tick,steel,edges,legs,cloth,grip.position);
            string faces=probe?.Measure(tick,total,visible,hidden[3],cloud);
            string pixels=string.Join(",",action,tick,hands,CourtNumber(center.x*640f),
                CourtNumber((1f-center.y)*360f),total,visible,hidden[2],hidden[3],
                hidden[4],hidden[5],hidden[6],hidden[7],hidden[8],hidden[1],0,0);
            log?.WriteLine(pixels);
            surfaces?.WriteLine(faces);
            return (pixels,faces);
        }

        private static void CaptureCourtHero(HeroId hero,string assets,string dir,StreamWriter csv,bool collarOnly=false,bool defenseOnly=false,bool gripOnly=false,bool fitOnly=false)
        {
            // A passive second input avoids AI attacks during long grounding tests.
            bool postureArc = fitOnly && Environment.GetEnvironmentVariable("COURT_SWINGS") == "posture";
            bool exitStudy = fitOnly && Environment.GetEnvironmentVariable("COURT_SWINGS") == "exit";
            bool impactStudy = fitOnly && Environment.GetEnvironmentVariable("COURT_SWINGS") == "outcomes";
            bool rateStudy = fitOnly && Environment.GetEnvironmentVariable("COURT_SWINGS") == "rates";
            bool timeContacts = rateStudy || impactStudy || exitStudy || postureArc || (fitOnly && Environment.GetEnvironmentVariable("COURT_SWINGS") == "contact");
            using var h = new TestHarness(hero, hero == HeroId.XuXiao ? HeroId.SunDeng : HeroId.XuXiao, assets,
                withAtmosphere:timeContacts);
            var f=h.P1;
            var g=h.P2;
            var cam=h.Cam;
            var sun=CreateDirLight(h.Root.transform,"Key",Quaternion.Euler(36f,-27f,0f),new Color(1f,.91f,.83f),1.5f,false);
            cam.allowHDR=true;
            cam.nearClipPlane=.12f;
            cam.farClipPlane=180f;
            SF4ArenaBootstrap.ApplyTsushimaStageLighting(StageThemeId.Sanctuary,sun,cam);
            var stage = new GameObject("CourtStage");
            stage.transform.SetParent(h.Root.transform,false);
            var stageAsset=LoadGlbInto(Path.Combine(assets,StageGlbName(StageThemeId.Sanctuary)),stage.transform,
                isHero:false, legacyAnim:false, out _,out _);
            stage.transform.position=new Vector3(-5f,0f,0f);
            stage.transform.rotation=Quaternion.Euler(0f,180f,0f);
            var rim=CreateDirLight(h.Root.transform,"Rim",Quaternion.Euler(34f,151f,0f),new Color(.61f,.82f,1f),1.75f,false);
            RenderSettings.ambientMode=AmbientMode.Flat;
            RenderSettings.ambientLight=new Color(.45f,.46f,.49f);
            cam.clearFlags=CameraClearFlags.SolidColor;
            cam.backgroundColor=new Color(.09f,.14f,.19f);
            cam.aspect=16f/9f;
            var rt=new RenderTexture(640,360,24,RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
            rt.Create();
            var img=new Texture2D(rt.width,rt.height,TextureFormat.RGB24,false);
            void SetTrial(bool active, bool practice=false) => h.Engine.SetLaunchConfigForTest(new MatchLaunchConfig {
                playerHero=hero, opponentHero=g.Hero, glbRootPath=assets, stageTheme=StageThemeId.Sanctuary,
                aiDifficulty=1, courtRules=true, enable20ClashBind=true, courtTrial=active, roundsToWin=active ? 1 : 2,
                practiceMode=practice, practiceDummyMode=0, p2ControlMode=rateStudy ? 1 : 0
            });
            SetTrial(false);
            // Always retain every tick. Optional contact sheets can omit redundant
            // software renders when CI is checking a physics-only change.
            bool compact = Environment.GetEnvironmentVariable("COURT_COMPACT") == "1";
            int pics=0;
            void Snapshot(string shot,bool pair=false,bool frontView=false)
            {
                // One consistent crop for raised swords, strikes and the vertical guard.
                // Aiming slightly ahead includes both the high tip and the planted boots.
                float cx=frontView ? f.transform.position.x+.32f*f.Facing :
                    pair ? (f.transform.position.x+g.transform.position.x)*.5f : f.transform.position.x;
                float cy=frontView ? 1.47f : 1f;
                cam.transform.position=new Vector3(cx,cy+.16f,frontView ? -5.60f : -4.40f);
                cam.transform.LookAt(new Vector3(cx,cy,0f));
                cam.fieldOfView=34.8f;
                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,pics==0,png:false);
                pics++;
            }
            void Step(FighterInputState p,FighterInputState q)
            {
                for(int wall=0;wall<120;wall++)
                {
                    h.HitFeel.Step(1f/60f, f.transform.position, f.Facing, f.Hero,
                        g.transform.position,g.Facing,g.Hero,SF4HeroCatalog.IsShadowMove(f.CurrentMove),
                        hitStopActive:h.Engine.HitStopTicks>0);
                    if(!h.HitFeel.IsTimeFrozen) break;
                }
                h.Engine.StepDeterministicFixedTick(p,q);
                h.HitFeel.FitFinalPoseForCapture();
            }
            FighterInputState ChainInput(int tick,ref bool second,ref bool third)
            {
                var p=new FighterInputState {weaponPressed=tick==0};
                if (!second && f.CurrentMove==MoveId.Jab && f.MoveAge==14)
                    second=p.weaponPressed=true;
                if (!third && f.CurrentMove==MoveId.Cross && f.MoveAge==16)
                    third=p.weaponPressed=true;
                return p;
            }
            bool syncCadence=false;
            void Begin(int side,float gap,int energy=0)
            {
                h.Engine.TriggerRematch();
                h.PrepareCleanBout(gap*side,energy);
                if (syncCadence)
                {
                    h.Engine.ResetCadenceProbeForTest();
                    f.ResetCadenceClockForTest();
                    g.ResetCadenceClockForTest();
                }
                h.Engine.SetRoundTimerTicks(45*60);
                f.Facing=side;
                g.Facing=-side;
                for(int i=0;i<20;i++) Step(default, default);
            }
            try
            {
                if(collarOnly)
                {
                    RecordCollar(h,dir,Begin,Step);
                    return;
                }
                if (!defenseOnly)
                foreach (int side in new[] {1,-1})
                foreach (string tag in new[] {"hold","guard","walk","rollF","rollB","low","repeat"})
                {
                    Begin(side,3.8f);
                    var left=new CourtLeg(f.ThighLeftTransform,f.KneeLeftTransform,f.FootLeftTransform,"SF4_Sole_L",side);
                    var right=new CourtLeg(f.ThighRightTransform,f.KneeRightTransform,f.FootRightTransform,"SF4_Sole_R",side);
                    var prevL=f.FootLeftTransform.rotation;
                    var prevR=f.FootRightTransform.rotation;
                    int duration=tag=="hold"?480:tag=="repeat"?240:tag=="guard"?156:180;
                    var seen=new HashSet<MoveId>();
                    int duck=0, block=0;
                    for(int tick=0;tick<duration;tick++)
                    {
                        FighterInputState p=default;
                        bool snap=tick==duration-1;
                        switch(tag)
                        {
                            case "hold":
                                p.vertical=tick>=180&&tick<420?-1:0;
                                snap |= tick==8||tick==179||tick==183||tick==193||tick==300||
                                    tick==419||tick==423||tick==435;
                                break;
                            case "guard":
                                p.vertical=tick<110?-1:0;
                                p.guardHeld=tick>=24&&tick<98;
                                snap |= tick==15||tick==70||tick==108;
                                break;
                            case "walk":
                                p.vertical=tick<36?-1:0;
                                p.moveX=tick>=36&&tick<60?side:0;
                                snap |= tick==38||tick==52||tick==65;
                                break;
                            case "rollF": case "rollB":
                                p.vertical=tick<39?-1:0;
                                if(tick>=36&&tick<39) p.moveX=tag=="rollF"?side:-side;
                                snap |= tick==39||tick==49||tick==70;
                                break;
                            case "low":
                                p.vertical=tick<=36?-1:0;
                                p.weaponPressed=tick==36;
                                snap |= tick==37||tick==55||tick==88;
                                break;
                            case "repeat":
                                p.vertical=tick<210&&tick%30<15?-1:0;
                                snap |= tick==14||tick==194||tick==200;
                                break;
                        }
                        Step(p,default);
                        seen.Add(f.CurrentMove);
                        if (f.IsCrouching) duck++;
                        if (f.IsGuarding) block++;
                        string shot="";
                        // Even the compact pass records each actual transition, not just the return to neutral.
                        bool representative = tag switch
                        {
                            "hold" => tick==179 || tick==300 || tick==435,
                            "guard" => tick==70,
                            "walk" => tick==52,
                            "rollF" => tick==49,
                            "rollB" => tick==49,
                            "low" => tick==55,
                            "repeat" => tick==194,
                            _ => false
                        };
                        if(snap && (!compact || representative))
                        {
                            shot=$"court_{hero}_{(side==1?"R":"L")}_{tag}_{tick:000}.jpg";
                            Snapshot(shot);
                        }
                        csv.WriteLine(string.Join(",",hero,tag,side,tick,(int)f.Facing,f.CurrentMove,f.MoveAge,
                            p.vertical<0?1:0,p.guardHeld?1:0,f.IsCrouching?1:0,f.IsGuarding?1:0,
                            CourtPos(f.transform.position),CourtPos(f.PelvisTransform.position),CourtPos(f.HeadTransform.position),
                            left.Sample(ref prevL),right.Sample(ref prevR),shot));
                    }
                    csv.Flush();
                    Debug.Log($"[Court] {hero}/{side}/{tag} crouch={duck} guard={block} moves={string.Join(" ",seen)} shots={pics}");
                }
                SetTrial(true);
                using var match=new StreamWriter(Path.Combine(dir,$"round_{hero}.csv"),false);
                match.WriteLine("hero,side,test,gap,t,move,age,source,seconds,held,cooldown,bind,stun,guard,hp,otherhp,"+
                    "bx,by,bz,tx,ty,tz,obx,oby,obz,otx,oty,otz,shot,face,othermove,otherage,myguard,riposte,dizzy,"+
                    "guardIn,shadowIn,weaponIn,otherIn,deflects,blocks,breaks,crossings,stop,energy,verticalIn,legacy,ward,precision,replyHits,breakCredit");
                using var armLog=hero==HeroId.WuYong ? new StreamWriter(Path.Combine(dir,"ward.csv"),false) : null;
                using var steel=armLog!=null ? new CourtSteel(f) : null;
                string bracePass = defenseOnly ? Environment.GetEnvironmentVariable("COURT_BRACE") : null;
                bool filmBrace = bracePass == "1";
                bool finishBrace = bracePass == "end";
                // The ordinary defense pass covers the beginning of each
                // cut. Keep the longer return study in its own capture pass.
                bool filmCuts = defenseOnly && !filmBrace && !finishBrace && !gripOnly && !fitOnly;
                bool fullArc = filmCuts && Environment.GetEnvironmentVariable("COURT_ARCS") == "1";
                // The fit reel uses the same 60 Hz telemetry, without the
                // redundant stills used by the separate grip and scene audits.
                bool filmFit = fitOnly && Environment.GetEnvironmentVariable("COURT_ARCS") == "1";
                string filmSwings = fitOnly && !filmFit ? Environment.GetEnvironmentVariable("COURT_SWINGS") : null;
                bool filmSpacing = filmSwings == "space";
                bool filmPivots = fitOnly && Environment.GetEnvironmentVariable("COURT_PIVOTS") == "1";
                var formKeys = (fullArc || fitOnly) && armLog!=null
                    ? new HashSet<string>(StringComparer.Ordinal) {
                        "jab","up","down","back","forward","heavy","kick","kickU","kickD","kickF","kickB","combo","reply"
                    } : null;
                using var stepCheck = fitOnly && armLog!=null
                    ? new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"step_steel.csv")) : null;
                using var armorCheck = formKeys!=null ? new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"form_steel.csv")) : null;
                using var plant=armLog!=null ? new StreamWriter(Path.Combine(dir,"plant.csv"),false) : null;
                plant?.WriteLine("side,test,t,age,stop,frozen,hp,otherhp,x,y,z,leftX,leftY,leftZ,rightX,rightY,rightZ,"+
                    "sole,palmX,palmY,palmZ,tipX,tipY,tipZ,camX,camY,camZ,tipU,tipV,victimX,victimY,victimZ,shot,"+
                    "cleanAdvance,stepReturn,leftSoleX,leftSoleY,leftSoleZ,rightSoleX,rightSoleY,rightSoleZ");
                armLog?.WriteLine("side,test,t,roll,foreRoll,flex,wrist,step,guardX,tipX,tipY,baseY,deflects,blocks,shot,"+
                    "move,age,start,active,total,face,phase,guardShoulder,tipShoulder,handShoulder,bladeUp,"+
                    "rx,ry,rz,sx,sy,sz,ex,ey,ez,wx,wy,wz,hx,hy,hz,bx,by,bz,tx,ty,tz,"+
                    "cx,cy,cz,nx,ny,nz,damage,edgeDot,travel,bindError,guardHeld,guarding,stop,px,py,pz,pw,headx,heady,headz,chx,chy,chz,"+
                    "camZ,fov,viewTipX,viewTipY,viewRootY,viewHeadY,otherHeadY,guardSlide,selfStun");
                var skeleton=f.GetComponentsInChildren<Transform>(true);
                Transform Bone(string name) => Array.Find(skeleton,x => x.name=="WuView_"+name+"_r");
                var arm=Bone("arm");var fore=Bone("forearm");var hand=Bone("hand");
                var freeArm=Array.Find(skeleton,x=>x.name=="WuView_arm_l");
                var freeFore=Array.Find(skeleton,x=>x.name=="WuView_forearm_l");
                var freeHand=Array.Find(skeleton,x=>x.name=="WuView_hand_l");
                var fitBones = new List<Transform>();
                using var fit = fitOnly ? new StreamWriter(Path.Combine(dir,"rig.csv"),false) : null;
                if (fitOnly)
                {
                    foreach (var skin in f.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                    foreach (var bone in skin.bones)
                        if (bone!=null && !fitBones.Contains(bone)) fitBones.Add(bone);
                    fit.WriteLine("test,side,t,move,age,face,bone,x,y,z,qx,qy,qz,qw"+(timeContacts ? ",sx,sy,sz" : ""));
                }
                void RecordRig(string key,int side,int tick)
                {
                    Vector3 root=f.transform.position;
                    foreach (var bone in fitBones)
                    {
                        var q=bone.rotation;
                        fit.WriteLine(string.Join(",",key,side,tick,(int)f.CurrentMove,f.MoveAge,(int)f.Facing,bone.name,
                            CourtPos(bone.position-root),CourtNumber(q.x),CourtNumber(q.y),CourtNumber(q.z),CourtNumber(q.w)) +
                            (timeContacts ? ","+CourtPos(bone.lossyScale) : ""));
                    }
                }
                var socket=freeArm!=null ? freeArm.localPosition : Vector3.zero;
                var grip=Bone("weapon");
                var thumb=Array.Find(skeleton,x=>x.name=="WuFit_Thumb3");
                var indexBase=Array.Find(skeleton,x=>x.name=="WuFit_Index1");
                var little=Array.Find(skeleton,x=>x.name=="WuFit_Little1");
                using var wristLog=gripOnly ? new StreamWriter(Path.Combine(dir,"idle_wrist.csv"),false) : null;
                wristLog?.WriteLine("side,test,t,face,move,guard,clock,elbow,flex,twist,palm,thumbLead,indexLead,"+
                    "sx,sy,sz,ex,ey,ez,wx,wy,wz,gx,gy,gz,bx,by,bz,tx,ty,tz,shot");
                void RecordGrip(int sideId,string action,int frame,bool photo)
                {
                    if (wristLog==null) return;
                    f.SampleDisplayBlade(out var heel,out var point);
                    var axis=(heel-grip.position).normalized;
                    var lower=(hand.position-fore.position).normalized;
                    var bend=Vector3.ProjectOnPlane(arm.position-fore.position,lower);
                    float palm=indexBase && little ? Vector3.SignedAngle(bend,
                        Vector3.ProjectOnPlane(indexBase.position-little.position,lower),lower) : float.NaN;
                    float Lead(Transform digit) => digit && little ?
                        Vector3.Dot(digit.position-little.position,axis) : float.NaN;
                    string shot=photo ? $"idle_{sideId}_{action}_{frame:D3}.jpg" : "";
                    wristLog.WriteLine(string.Join(",",sideId,action,frame,(int)f.Facing,(int)f.CurrentMove,
                        f.IsGuarding?1:0,CourtNumber(f.PoseClockForTest),CourtNumber(Flex(fore)),
                        CourtNumber(Flex(hand)),CourtNumber(Twist(hand.localRotation)),CourtNumber(palm),
                        CourtNumber(Lead(thumb)),CourtNumber(Lead(indexBase)),CourtPos(arm.position),
                        CourtPos(fore.position),CourtPos(hand.position),CourtPos(grip.position),
                        CourtPos(heel),CourtPos(point),shot));
                    if (photo) SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                }
                // Record the visible shoulder against its unmodified animation
                // sibling, in the live fight camera before any diagnostic cuts.
                string shoulderFile = filmBrace ? "shoulder.csv" : "forward_shoulder.csv";
                using var shoulderLog = filmBrace || filmCuts
                    ? new StreamWriter(Path.Combine(dir,shoulderFile),false) : null;
                var sourceArm = shoulderLog!=null ? arm.parent.Find("arm_r") : null;
                shoulderLog?.WriteLine("side,test,t,face,source,motion,shoulderY,headY,rawY,radius,rawRadius,flex,wrist,roll,"+
                    "sx,sy,sz,ex,ey,ez,wx,wy,wz,bx,by,bz,tx,ty,tz,obx,oby,obz,otx,oty,otz,shot,age,stop,foeHP");
                void RecordShoulder(int direction,string kind,int frame,string imageName)
                {
                    if (shoulderLog == null) return;
                    f.SampleDisplayBlade(out var heel,out var point);
                    g.SampleCrossing(out var otherBase,out var otherTip);
                    var pivot = arm.parent.position;
                    shoulderLog.WriteLine(string.Join(",",direction,kind,frame,(int)f.Facing,f.SourceClip,
                        (int)f.CurrentMove,CourtNumber(arm.position.y),CourtNumber(f.HeadTransform.position.y),
                        CourtNumber(sourceArm.position.y),CourtNumber(Vector3.Distance(arm.position,pivot)),
                        CourtNumber(Vector3.Distance(sourceArm.position,pivot)),CourtNumber(Flex(fore)),
                        CourtNumber(Flex(hand)),CourtNumber(Twist(arm.localRotation)),
                        CourtPos(arm.position),CourtPos(fore.position),CourtPos(hand.position),CourtPos(heel),
                        CourtPos(point),CourtPos(otherBase),CourtPos(otherTip),imageName,
                        f.MoveAge,h.Engine.HitStopTicks,g.Health));
                }
                Quaternion previous=Quaternion.identity;
                float Twist(Quaternion q)=>Mathf.DeltaAngle(0f,2f*Mathf.Atan2(q.y,q.w)*Mathf.Rad2Deg);
                float Flex(Transform x)=>Vector3.Angle(Vector3.up, x.localRotation*Vector3.up);
                bool LegacyEffect(SF4FighterController x) =>
                    x.IsBeastForm || x.IsMonkeyPerched || x.IaidoChargeTicks>0 || x.MonkeyAuraTicks>0 ||
                    x.ShadowEmpowerTicks>0 || x.IsHyperArmored || x.StaffStretch>1.001f ||
                    x.OniMarkStacks+x.WarSpiritStacks+x.MonkeyComboHits+x.SoulRendStacks>0;
                const string coverageHeader = "test,t,hands,gripX,gripY,total,visible,legs,opponent,details,top,weapon,body,armor,other,pitch,yaw";
                const string surfaceHeader = "t,total,visible,hiddenByOpponent,gloveFaces,nearbyFaces,patchX,patchY,patchZ,opponent,legs,details,top,body,armor,other,gloveBindError";
                var engine=h.Engine;
                var jab=SF4HeroCatalog.FrameData(hero,MoveId.Jab);
                var incoming=SF4HeroCatalog.FrameData(g.Hero,MoveId.Jab);
                bool thirdStudy = filmSwings == "third";
                // Keep every simulation and mesh probe, limit costly GPU readback
                // to the parry release and its optional finishing stroke.
                bool reflectStudy = filmSwings == "reflect";
                bool returnStudy = filmSwings == "return" || reflectStudy || timeContacts;
                if (filmSwings == "cadence" || thirdStudy || returnStudy)
                {
                    syncCadence=true;
                    // Drive the host input and render-frame accumulator, including
                    // frames with zero and two combat ticks. Keep P2 stationary.
                    SetTrial(false,practice:true);
                    using var probes = new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"cadence_steel.csv"));
                    using var output = new StreamWriter(Path.Combine(dir,"cadence.csv"),false);
                    output.WriteLine("side,test,t,move,age,stop,hp,roll,flex,wrist,bind,u,v,sx,sy,sz,ex,ey,ez,wx,wy,wz,bx,by,bz,tx,ty,tz,bladeFraction,zone,gap,breath,path,press,edge");
                    using var handoff = thirdStudy ? null :
                        new StreamWriter(Path.Combine(dir,"handoff.csv"),false);
                    handoff?.WriteLine("side,"+coverageHeader);
                    // Paired PNGs use the same simulated instant and exposure.
                    // Toggle only the low lane reflection, preserving sky and parry.
                    using var reads = reflectStudy ?
                        new StreamWriter(Path.Combine(dir,"steel_light.csv"),false) : null;
                    reads?.WriteLine("action,side,t,bx,by,tx,ty,finish,parry");
                    bool firstPair=true;
                    void ReflectionPair(string action,int side,int tick,Vector3 rootEnd,Vector3 pointEnd)
                    {
                        const string property="_CourtLowReflection";
                        var materials = new HashSet<Material>();
                        foreach(var sk in f.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                        foreach(var mat in sk.sharedMaterials)
                            if(mat!=null && mat.HasProperty("_BladeSteel") && mat.GetFloat("_BladeSteel")>.5f)
                                materials.Add(mat);
                        if (materials.Count!=1) throw new InvalidDataException($"Wu steel material count {materials.Count}");
                        foreach (var mat in materials)
                        {
                            if (!mat.HasProperty(property) || mat.GetFloat(property)!=1f)
                                throw new InvalidDataException("Missing court reflection");
                            string file=$"{action}_{side}_{tick:D3}.png";
                            try
                            {
                                mat.SetFloat(property,0f);
                                SaveCourtFrame(h,Path.Combine(dir,"base_"+file),rt,img,firstPair,true);
                                firstPair=false;
                            }
                            finally { mat.SetFloat(property,1f); }
                            SaveCourtFrame(h,Path.Combine(dir,"lit_"+file),rt,img,false,true);
                            var b=cam.WorldToViewportPoint(rootEnd);
                            var p=cam.WorldToViewportPoint(pointEnd);
                            reads.WriteLine(string.Join(",",action,side,tick,CourtNumber(b.x),CourtNumber(b.y),
                                CourtNumber(p.x),CourtNumber(p.y),CourtNumber(mat.GetFloat("_CourtBladeFinish")),
                                CourtNumber(mat.GetFloat("_CourtParryGlint"))));
                        }
                    }
                    using var contactLog = timeContacts ?
                        new StreamWriter(Path.Combine(dir,"contact_time.csv"),false) : null;
                    contactLog?.WriteLine("side,test,t,move,age,hp,foeHP,stop,serial,kind,vertices,seconds,x,y,z,light,xLight,yLight,zLight,ownLoad,foeLoad,sounds,body,bodyLevel,bodyRate,edgeLevel,edgeRate");
                    bool firstContactPicture = true;
                    void RecordContact(string action, int side, int tick, bool picture)
                    {
                        if (!timeContacts) return;
                        var light = h.Atmo.AccentForTest;
                        if (light==null) throw new InvalidDataException("No court impact lamp");
                        var point = h.Vfx.CourtPointForTest;
                        var mix = engine.CourtMixForTest;
                        contactLog.WriteLine(string.Join(",",side,action,tick,(int)f.CurrentMove,f.MoveAge,
                            f.Health,g.Health,engine.HitStopTicks,h.Vfx.CourtContactCountForTest,
                            h.Vfx.CourtContactForTest,h.Vfx.CourtVerticesForTest,CourtNumber(h.Vfx.CourtAgeForTest),
                            CourtPos(point),CourtNumber(light.intensity),CourtPos(light.transform.position),
                            CourtNumber(f.ImpactContactIntensity),CourtNumber(g.ImpactContactIntensity),
                            engine.CourtCutSoundsForTest,engine.CourtBodyForTest,CourtNumber(mix.x),CourtNumber(mix.y),
                            CourtNumber(mix.z),CourtNumber(mix.w)));
                        if (!picture) return;
                        SaveCourtFrame(h,Path.Combine(dir,$"touch_{action}_{side}_{tick:D3}.jpg"),rt,img,firstContactPicture,false);
                        firstContactPicture=false;
                    }
                    if (impactStudy || rateStudy)
                    {
                        // Drive both controllers. The earlier practice dummy
                        // cannot exercise a timed guard on the visitor's side.
                        SetTrial(false);
                        int contactAge = SF4HeroCatalog.FrameData(f.Hero, MoveId.Heavy).startup;
                        // Optional repeat after a renderer timeout. Preserve the
                        // simulation, both rigs and every collision probe. Avoid
                        // reading back another movie when it has already rendered.
                        string stills = Environment.GetEnvironmentVariable("COURT_RETURN_STILLS");
                        bool retreatStills = rateStudy && stills=="retreat";
                        bool repeatStills = rateStudy && stills=="1";
                        using var outcomes = new StreamWriter(Path.Combine(dir,"heavy_outcomes.csv"), false);
                        outcomes.WriteLine("side,test,t,move,age,stop,hp,foeHP,posture,foePosture,stun,dizzy,guard,blocks,parries,recoil,body,clip,bind,edge,flex,wrist,sx,sy,sz,ex,ey,ez,wx,wy,wz,bx,by,bz,tx,ty,tz,u,v,lightR,lightG,lightB");
                        try
                        {
                            string[] casesToRun = rateStudy ? new[]{"miss","hit","held","turned","break"} :
                                new[]{"miss","hit","held","old","turned","high","low","break"};
                            using var clockLog = rateStudy ? new StreamWriter(Path.Combine(dir,"render_ticks.csv")) : null;
                            clockLog?.WriteLine("side,test,t,sim,draw");
                            using var rivalProbe = rateStudy ? new SwordGloveProbe.WeaponCheck(
                                f,Path.Combine(dir,"rival_skin.csv"),g) : null;
                            using var bindLog = rateStudy ? new StreamWriter(Path.Combine(dir,"guard_axes.csv")) : null;
                            using var guardRig = rateStudy ? new StreamWriter(Path.Combine(dir,"guard_rig.csv")) : null;
                            var guardBones = new List<Transform>();
                            if (rateStudy)
                            {
                                foreach (var skin in g.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                                foreach (var bone in skin.bones)
                                    if (bone!=null && !guardBones.Contains(bone)) guardBones.Add(bone);
                                guardRig.WriteLine("test,side,t,bone,x,y,z,qx,qy,qz,qw,sx,sy,sz");
                                bindLog.WriteLine("test,side,t,sim,age,stop,hero,fx,fy,fz,gx,gy,gz,"+
                                    "ax,ay,az,bx,by,bz,cx,cy,cz,dx,dy,dz,px,py,pz,"+
                                    "au,av,ad,bu,bv,bd,cu,cv,cd,du,dv,dd,pu,pv,pd,fRoom,fStride,gRoom");
                            }
                            foreach (int face in new[]{1,-1})
                            foreach (string scenario in casesToRun)
                            foreach (int rate in rateStudy ? new[]{30,60,90,120} : new[]{60})
                            foreach (int offset in rateStudy && rate==30 ? new[]{0,1} : new[]{0})
                            {
                                string trackName = rateStudy ? $"{scenario}_{rate}_{offset}" : scenario;
                                Begin(face, scenario=="miss" ? 4.35f : 1.62f);
                                int originTick=engine.TickCount;
                                int lastSimTick = scenario=="break" ? 102 : scenario=="turned" ? 58 : scenario=="held" ? 98 : 45;
                                int lastPhoto=-1;
                                engine.CompareOldHeavyDeflectForTest = scenario=="old";
                                f.LastHitWasHigh = scenario=="high";
                                f.LastHitWasLow = scenario=="low";
                                if (scenario=="break") f.GuardMeter=25;
                                int blockStart=engine.BothBlockSerialForTest, parryStart=engine.BothDeflectSerialForTest;
                                bool timed=scenario is "old" or "turned" or "high" or "low" or "break";
                                steel.Sample(out _,out var prevCut,out _);
                                int frameLimit = rateStudy ? rate*3 : (scenario=="break" ? 100 : 90);
                                for (int tick=0; tick<frameLimit; tick++)
                                {
                                    bool hold=scenario=="held" ? tick<40 : timed && tick==contactAge-3;
                                    int simulation=tick;
                                    if (rateStudy)
                                    {
                                        // Feed both local controllers before the normal render accumulator.
                                        // A draw may have zero, one or two 60 Hz simulation steps.
                                        hold = scenario=="held" ? engine.TickCount-originTick < 40 :
                                            timed && f.CurrentMove==MoveId.Heavy && f.MoveAge>=contactAge-4;
                                        engine.PushGuestSampleForTest(new FighterInputState {guardHeld=hold});
                                        float interval=offset==1 && tick==0 ? 1f/60f : 1f/rate;
                                        engine.StepDeterministicIntroFrame(interval,
                                            new FighterInputState {weaponHeldHeavy=tick==0});
                                        h.HitFeel.FitFinalPoseForCapture();
                                        simulation=engine.TickCount-originTick-1;
                                        if (simulation<16) continue;
                                    }
                                    else Step(new FighterInputState {weaponHeldHeavy=tick==0}, new FighterInputState {guardHeld=hold});
                                    f.SampleDisplayBlade(out var heel,out var bound);
                                    steel.Sample(out var tip,out var sharp,out var edge);
                                    var uv=cam.WorldToViewportPoint(tip);
                                    var origin=f.transform.position;
                                    var tint=h.Atmo.AccentForTest.color;
                                    outcomes.WriteLine(string.Join(",",face,trackName,tick,(int)f.CurrentMove,f.MoveAge,
                                        engine.HitStopTicks,f.Health,g.Health,f.GuardMeter,g.GuardMeter,f.StunTicks,f.DizzyTicks,
                                        hold?1:0,engine.BothBlockSerialForTest-blockStart,engine.BothDeflectSerialForTest-parryStart,
                                        f.SteelRecoilForTest?1:0,f.LocomotionForTest,f.SourceClip,
                                        CourtNumber(Vector3.Distance(bound,tip)),CourtNumber(Vector3.Dot(edge,(sharp-prevCut).normalized)),
                                        CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),CourtPos(arm.position-origin),
                                        CourtPos(fore.position-origin),CourtPos(hand.position-origin),CourtPos(heel-origin),CourtPos(tip-origin),
                                        CourtNumber(uv.x),CourtNumber(uv.y),CourtNumber(tint.r),CourtNumber(tint.g),CourtNumber(tint.b)));
                                    prevCut=sharp;
                                    probes.Test(face,trackName,tick,grip);
                                    RecordRig(trackName,face,tick);
                                    if (rateStudy)
                                    {
                                        if (scenario=="held")
                                        {
                                            rivalProbe.Test(face,trackName,tick,grip);
                                            g.SampleCrossing(out var guardHeel,out var guardTip);
                                            var spark=h.Vfx.CourtPointForTest;
                                            string Project(Vector3 v) => CourtPos(cam.WorldToViewportPoint(v));
                                            bindLog.WriteLine(string.Join(",",trackName,face,tick,simulation,f.MoveAge,
                                                engine.HitStopTicks,g.Hero,CourtPos(origin),CourtPos(g.transform.position),
                                                CourtPos(guardHeel),CourtPos(guardTip),CourtPos(heel),CourtPos(bound),CourtPos(spark),
                                                Project(guardHeel),Project(guardTip),Project(heel),Project(bound),Project(spark),
                                                CourtNumber(f.DisplayRoomForTest),CourtNumber(f.WuStrideForTest),CourtNumber(g.DisplayRoomForTest)));
                                            foreach (var bone in guardBones)
                                            {
                                                var rotation=bone.rotation;
                                                guardRig.WriteLine(string.Join(",",trackName,face,tick,bone.name,
                                                    CourtPos(bone.position-origin),CourtNumber(rotation.x),CourtNumber(rotation.y),
                                                    CourtNumber(rotation.z),CourtNumber(rotation.w),CourtPos(bone.lossyScale)));
                                            }
                                        }
                                        // Save actual camera frames at the close passes. Probe geometry
                                        // at every draw even when software readback is skipped.
                                        bool photo = rate==120 && simulation!=lastPhoto &&
                                            (scenario=="break" ? (simulation>=42 && simulation<=64) ||
                                                (simulation>=90 && simulation<=100) :
                                             scenario=="turned" ? simulation>=22 && simulation<=31 :
                                             scenario=="held" ? simulation>=16 && simulation<=98 :
                                             f.MoveAge>=22 && f.MoveAge<=26 && engine.HitStopTicks==0);
                                        if (photo && retreatStills)
                                            photo = scenario switch
                                            {
                                                "held" => simulation==76,
                                                "turned" => simulation==26,
                                                "break" => simulation==56,
                                                _ => f.MoveAge==24
                                            };
                                        if (photo && repeatStills)
                                            photo = scenario switch
                                            {
                                                "held" => simulation is 22 or 44 or 67 or 72 or 76 or 80 or 85 or 91 or 98,
                                                "turned" => simulation is 22 or 26 or 31,
                                                "break" => simulation is 42 or 56 or 64 or 90 or 100,
                                                _ => f.MoveAge is 22 or 24 or 26
                                            };
                                        if (photo) lastPhoto=simulation;
                                        clockLog.WriteLine(string.Join(",",face,trackName,tick,simulation,photo?1:0));
                                        RecordContact(trackName,face,tick,photo);
                                        if (simulation>=lastSimTick) break;
                                        continue;
                                    }
                                    bool show = scenario switch
                                    {
                                        "high" or "low" => false,
                                        "old" => tick>=18 && tick<48,
                                        "break" => tick>=18 && tick<70,
                                        _ => tick>=8 && tick<65
                                    };
                                    RecordContact(scenario,face,tick,show);
                                }
                            }
                            // Interrupt the handoff on a live two-controller bout.
                            // Keep this separate from the fixed-rate capture matrix.
                            if (rateStudy)
                            {
                                using var changes = new StreamWriter(Path.Combine(dir,"guard_inputs.csv"),false);
                                using var exits = new StreamWriter(Path.Combine(dir,"guard_input_rig.csv"),false);
                                exits.WriteLine("test,side,t,bone,x,y,z,qx,qy,qz,qw,sx,sy,sz");
                                changes.WriteLine("side,test,t,sim,move,rival,age,clip,block,guard,stun,stop,hp,rivalHp,"+
                                    "lx,ly,lz,rx,ry,rz,sx,sy,sz,ex,ey,ez,wx,wy,wz,tx,ty,tz,restores,error");
                                try
                                {
                                    foreach (int side in new[]{1,-1})
                                    foreach (string input in new[]{"step","cover","cut","rival"})
                                    {
                                        Begin(side,1.62f);
                                        int first=engine.TickCount;
                                        int blockedAt=engine.BothBlockSerialForTest;
                                        int restoredAt=f.HitRestoresForTest;
                                        f.AuditHitForTest=true;
                                        for (int tick=0; tick<98; ++tick)
                                        {
                                            var own = new FighterInputState {
                                                weaponHeldHeavy=tick==0,
                                                moveX=input=="step" && tick>=75 && tick<86 ? -side : 0,
                                                guardHeld=input=="cover" && tick>=75 && tick<86,
                                                weaponPressed=input=="cut" && tick==75
                                            };
                                            engine.PushGuestSampleForTest(new FighterInputState {
                                                guardHeld=tick<40,
                                                weaponPressed=input=="rival" && tick==75
                                            });
                                            engine.StepDeterministicIntroFrame(1f/60f,own);
                                            h.HitFeel.FitFinalPoseForCapture();
                                            if (tick<64) continue;
                                            steel.Sample(out var endPoint,out _,out _);
                                            changes.WriteLine(string.Join(",",side,input,tick,engine.TickCount-first-1,
                                                (int)f.CurrentMove,(int)g.CurrentMove,f.MoveAge,f.SourceClip,
                                                engine.BothBlockSerialForTest-blockedAt,f.IsGuarding?1:0,
                                                f.StunTicks,engine.HitStopTicks,f.Health,g.Health,
                                                CourtPos(f.FootLeftTransform.position),CourtPos(f.FootRightTransform.position),
                                                CourtPos(arm.position),CourtPos(fore.position),CourtPos(hand.position),
                                                CourtPos(endPoint),f.HitRestoresForTest-restoredAt,CourtNumber(f.HitRestoreErrorForTest)));
                                            foreach (var bone in fitBones)
                                            {
                                                var rotation=bone.rotation;
                                                exits.WriteLine(string.Join(",",input,side,tick,bone.name,
                                                    CourtPos(bone.position),CourtNumber(rotation.x),CourtNumber(rotation.y),
                                                    CourtNumber(rotation.z),CourtNumber(rotation.w),CourtPos(bone.lossyScale)));
                                            }
                                            if (!retreatStills && (tick==77 || tick==83))
                                                SaveCourtFrame(h,Path.Combine(dir,$"exit_{input}_{side}_{tick:D3}.jpg"),rt,img,false,false);
                                        }
                                        f.AuditHitForTest=false;
                                    }
                                }
                                finally { f.AuditHitForTest=false; }
                                // Keep the same controller path for both variants. Only
                                // bypass the displayed shoulder guide on the control run.
                                using var steps = new StreamWriter(Path.Combine(dir,"retreat.csv"),false);
                                using var bonesOut = new StreamWriter(Path.Combine(dir,"retreat_rig.csv"),false);
                                steps.WriteLine("side,test,t,sim,move,rival,age,clip,block,guard,stun,stop,hp,rivalHp,restores,error,bind");
                                bonesOut.WriteLine("test,side,t,bone,x,y,z,qx,qy,qz,qw,sx,sy,sz");
                                try
                                {
                                    foreach (int side in new[]{1,-1})
                                    foreach (int rate in new[]{30,60,90,120})
                                    foreach (int offset in rate==30 ? new[]{0,1} : new[]{0})
                                    foreach (int start in rate==120 ? new[]{75,72,79} : new[]{75})
                                    foreach (bool prior in new[]{true,false})
                                    {
                                        Begin(side,1.62f);
                                        string lane = $"{(prior ? "old" : "new")}_{rate}_{offset}_{start}";
                                        int first = engine.TickCount, blocks = engine.BothBlockSerialForTest;
                                        int restoredAt = f.HitRestoresForTest;
                                        f.SkipRetreatGuideForTest = prior;
                                        f.AuditHitForTest = true;
                                        for (int tick=0; tick<rate*3; tick++)
                                        {
                                            int next = engine.TickCount-first;
                                            engine.PushGuestSampleForTest(new FighterInputState {guardHeld=next<40});
                                            var own = new FighterInputState {
                                                weaponHeldHeavy=tick==0,
                                                moveX=next>=start && next<start+11 ? -side : 0
                                            };
                                            float interval=offset==1 && tick==0 ? 1f/60f : 1f/rate;
                                            engine.StepDeterministicIntroFrame(interval,own);
                                            h.HitFeel.FitFinalPoseForCapture();
                                            int sim=engine.TickCount-first-1;
                                            if (sim < start-3) continue;
                                            f.SampleDisplayBlade(out _,out var marker);
                                            steel.Sample(out var endPoint,out _,out _);
                                            steps.WriteLine(string.Join(",",side,lane,tick,sim,(int)f.CurrentMove,(int)g.CurrentMove,
                                                f.MoveAge,f.SourceClip,engine.BothBlockSerialForTest-blocks,f.IsGuarding?1:0,
                                                f.StunTicks,engine.HitStopTicks,f.Health,g.Health,f.HitRestoresForTest-restoredAt,
                                                CourtNumber(f.HitRestoreErrorForTest),CourtNumber(Vector3.Distance(marker,endPoint))));
                                            foreach (var bone in fitBones)
                                            {
                                                var rotation=bone.rotation;
                                                bonesOut.WriteLine(string.Join(",",lane,side,tick,bone.name,
                                                    CourtPos(bone.position),CourtNumber(rotation.x),CourtNumber(rotation.y),
                                                    CourtNumber(rotation.z),CourtNumber(rotation.w),CourtPos(bone.lossyScale)));
                                            }
                                            if (rate==60 && (sim==78 || sim==91 || sim==92))
                                                SaveCourtFrame(h,Path.Combine(dir,$"retreat_{lane}_{side}_{sim:D3}.jpg"),rt,img,false,false);
                                            if (sim>=start+28) break;
                                        }
                                        f.AuditHitForTest = f.SkipRetreatGuideForTest = false;
                                    }
                                }
                                finally { f.AuditHitForTest = f.SkipRetreatGuideForTest = false; }
                            }
                        }
                        finally
                        {
                            engine.CompareOldHeavyDeflectForTest=false;
                            f.LastHitWasHigh=f.LastHitWasLow=false;
                        }
                        return;
                    }
                    // The posture pass below has its own two-player setup and
                    // host playback. Avoid duplicating the full cadence sweep.
                    var cases = postureArc ? Array.Empty<string>() :
                        exitStudy ? new[]{"heavy","combo","16","19","22"} :
                        thirdStudy ? new[]{"16","19","22","31","37"} :
                        new[]{"jab","heavy","forward","back","down","up","kickD","combo","combo16","combo17"};
                    foreach (int face in new[]{1,-1})
                    foreach (int hz in new[]{60,90,120,30})
                    foreach (int phase in hz==30 ? new[]{0,1} : new[]{0})
                    foreach (string sample in cases)
                    {
                        Begin(face,1.62f);
                        // Retest the three queue windows alongside the two
                        // unqueued recoveries without changing their inputs.
                        bool follow = thirdStudy || (exitStudy && int.TryParse(sample, out _));
                        string id=(follow ? "link" : "")+$"{sample}_{hz}_{phase}";
                        int secondAt=sample=="combo16" ? 16 : sample=="combo17" ? 17 : 13;
                        bool queued=false, requested=false, reached=false;
                        int pressAfter=follow ? int.Parse(sample) : -1;
                        bool fullReturn=pressAfter==16 || pressAfter==37;
                        int tapped=-1, first=-1, idleFrames=0;
                        Vector3 priorEdge=default;
                        var filmed=new HashSet<int>();
                        int count=follow ? 3*hz : sample=="combo" ? 3*hz/2 :
                            exitStudy ? 7*hz/4 : 3*hz/4;
                        for (int frame=0;frame<count;frame++)
                        {
                            FighterInputState input=default;
                            if (frame==0)
                            {
                                input.moveX=sample=="forward" ? face : sample=="back" ? -face : 0;
                                input.vertical=sample=="up" ? 1 : sample=="down" || sample=="kickD" ? -1 : 0;
                                if (sample=="heavy") input.weaponHeldHeavy=true;
                                else if (sample=="kickD") input.kickPressed=true;
                                else input.weaponPressed=true;
                            }
                            else if ((follow || sample.StartsWith("combo",StringComparison.Ordinal)) &&
                                !queued && f.CurrentMove==MoveId.Jab && f.MoveAge>=secondAt)
                            {
                                if (!follow) tapped=f.MoveAge;
                                queued=input.weaponPressed=true;
                            }
                            else if (follow && !requested && f.CurrentMove==MoveId.Cross && f.MoveAge>=pressAfter)
                            {
                                tapped=f.MoveAge;
                                requested=input.weaponPressed=true;
                            }
                            float dt=phase==1 && frame==0 ? 1f/60f : 1f/hz;
                            engine.StepDeterministicIntroFrame(dt,input);
                            h.HitFeel.FitFinalPoseForCapture();
                            if (follow && first<0)
                            {
                                if (f.CurrentMove!=MoveId.Cross || f.MoveAge<16) continue;
                                first=frame;
                            }
                            int sampleFrame=follow ? frame-first : frame;
                            steel.Sample(out var point,out var edgePoint,out var edgeNormal);
                            float alignment=Vector3.Dot(edgeNormal,(edgePoint-priorEdge).normalized);
                            priorEdge=edgePoint;
                            f.SampleDisplayBlade(out var heel,out var bound);
                            var uv=cam.WorldToViewportPoint(point);
                            Vector3 origin=f.transform.position;
                            output.WriteLine(string.Join(",",face,id,sampleFrame,(int)f.CurrentMove,f.MoveAge,
                                engine.HitStopTicks,g.Health,CourtNumber(Twist(arm.localRotation)),
                                CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),CourtNumber(Vector3.Distance(bound,point)),
                                CourtNumber(uv.x),CourtNumber(uv.y),CourtPos(arm.position-origin),
                                CourtPos(fore.position-origin),CourtPos(hand.position-origin),CourtPos(heel-origin),
                                CourtPos(point-origin),CourtNumber(engine.BladeFractionForTest),
                                engine.ContactZoneForTest,CourtNumber(engine.ImpactGapForTest),
                                CourtNumber(g.PoseClockForTest),f.LinkedPathForTest,tapped,CourtNumber(alignment)));
                            probes.Test(face,id,sampleFrame,grip);
                            if (timeContacts)
                            {
                                bool film = exitStudy
                                    ? (!follow && hz==60) || (pressAfter==16 && sampleFrame<=(hz/4))
                                    : !postureArc && hz==60 && ((sample=="heavy" && frame>=18 && frame<=36) ||
                                                               (sample=="combo" && frame>=5 && frame<=48));
                                RecordContact(id,face,sampleFrame,film);
                            }
                            if (timeContacts && !postureArc && !exitStudy && ((id=="combo_90_0" && frame>=69 && frame<=73) ||
                                                 (id=="kickD_120_0" && frame>=1 && frame<=5)))
                                SaveCourtFrame(h,Path.Combine(dir,$"sleeve_{id}_{face}_{frame:D3}.jpg"),rt,img,false,false);
                            if (face==1 || timeContacts) RecordRig(id,face,sampleFrame);
                            // Measure the grip at game resolution, including self and opponent
                            // occlusion. Sample both render phases when testing late taps.
                            if (handoff!=null && sample.StartsWith("combo",StringComparison.Ordinal) &&
                                ((f.CurrentMove==MoveId.Jab && f.MoveAge>=14) ||
                                 (f.CurrentMove==MoveId.Cross && f.MoveAge<=2)))
                            {
                                handoff.Write(face+",");
                                MeasureSwordHand(handoff,cam,f,g,grip,id,frame);
                            }
                            // Continuous practice footage, including repeated hit-stop
                            // frames and the entire unqueued transition back to idle.
                            if (reflectStudy && hz==60 &&
                                ((sample=="combo" && (frame is 30 or 34 or 36 or 44 or 45)) ||
                                 (sample=="forward" && (frame is 8 or 14 or 24 or 28))))
                                ReflectionPair(sample,face,frame,heel,point);
                            if (!follow && !returnStudy && sample=="combo" && hz==60)
                                SaveCourtFrame(h,Path.Combine(dir,$"pair_{face}_{frame:D3}.jpg"),
                                    rt,img,face==1 && frame==0,false);
                            if (!follow && !returnStudy && sample=="forward" && hz==60)
                                SaveCourtFrame(h,Path.Combine(dir,$"stride_{face}_{frame:D3}.jpg"),
                                    rt,img,face==1 && frame==0,false);
                            if (!follow) continue;
                            if (f.CurrentMove==MoveId.Finisher)
                            {
                                reached=true;
                                if (!fullReturn && f.MoveAge>=20) break;
                                if (!exitStudy && fullReturn && hz==60 && (f.MoveAge is 0 or 4 or 8 or 10 or 12 or 14 or 16 or 20 or 24 or 32 or 46) &&
                                    filmed.Add(f.MoveAge))
                                    SaveCourtFrame(h,Path.Combine(dir,$"link_{face}_{pressAfter}_{f.MoveAge:D2}.jpg"),
                                        rt,img,face==1 && pressAfter==16 && f.MoveAge==0,false);
                            }
                            if (reached && f.CurrentMove==MoveId.None && ++idleFrames>=hz/5) break;
                        }
                    }
                    if (exitStudy) return;
                    // A stationary dummy cannot expose premature clashes. Line
                    // up the advancing blade and an opposing heavy on the same
                    // active tick, then vary the spacing and reverse the court.
                    if (postureArc) SetTrial(false);
                    else if (!thirdStudy)
                    {
                        SetTrial(false);
                        using var clashes = new StreamWriter(Path.Combine(dir,"stride_duel.csv"),false);
                        clashes.WriteLine("side,gap,t,move,foe,age,foeAge,crossings,lost,dealt");
                        int advance = SF4HeroCatalog.FrameData(f.Hero,MoveId.WeaponForward).startup;
                        int opposing = SF4HeroCatalog.FrameData(g.Hero,MoveId.Heavy).startup;
                        foreach (int face in new[]{1,-1})
                        foreach (float gap in new[]{1.30f,1.62f,2.2f,3.8f})
                        {
                            Begin(face,gap);
                            int initial = engine.CrossingsForTest, life = f.Health, foeLife = g.Health;
                            for (int tick=-Mathf.Max(advance,opposing); tick<=8; tick++)
                            {
                                Step(new FighterInputState {
                                        weaponPressed=tick == -advance, moveX=tick == -advance ? face : 0 },
                                     new FighterInputState { weaponHeldHeavy=tick == -opposing });
                                clashes.WriteLine(string.Join(",",face,CourtNumber(gap),tick,(int)f.CurrentMove,
                                    (int)g.CurrentMove,f.MoveAge,g.MoveAge,engine.CrossingsForTest-initial,
                                    life-f.Health,foeLife-g.Health));
                            }
                        }
                    }
                    if (!thirdStudy)
                    {
                        // Same incoming jab. Hold guard, time a single deflection,
                        // then repeat that tap with the attacker near posture break.
                        using var response = new StreamWriter(Path.Combine(dir,"last_cut.csv"),false);
                        using var responseCheck = new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"last_steel.csv"));
                        response.WriteLine("side,test,t,move,age,stop,hp,foeHP,posture,enemyPosture,blocks,deflects,breaks,dizzy,reply,input,effect,bind,edge,sx,sy,sz,ex,ey,ez,wx,wy,wz,bx,by,bz,tx,ty,tz,u,v,headLead,headRise");
                        foreach (int direction in new[]{1,-1})
                        foreach (string action in new[]{"block","deflect","last"})
                        {
                            Begin(direction,1.30f);
                            if (action=="last") g.GuardMeter=25;
                            int parries=engine.DeflectsForTest, stops=engine.BlocksForTest, breaks=engine.BreaksForTest;
                            bool answered=false;
                            steel.Sample(out _,out var previousPoint,out _);
                            for (int i=0;i<(action=="last"?100:42);i++)
                            {
                                var player=new FighterInputState {
                                    guardHeld=action=="block" ? i<=27 : i==incoming.startup-3 };
                                if (action=="last" && !answered && engine.DeflectsForTest>parries && engine.HitStopTicks==0)
                                    answered=player.weaponPressed=true;
                                Step(player,new FighterInputState { weaponPressed=i==0 });
                                f.SampleDisplayBlade(out var guard,out var attached);
                                steel.Sample(out var point,out var bladePoint,out var edge);
                                var uv=cam.WorldToViewportPoint(point);
                                var root=f.transform.position;
                                response.WriteLine(string.Join(",",direction,action,i,(int)f.CurrentMove,f.MoveAge,
                                    engine.HitStopTicks,f.Health,g.Health,f.GuardMeter,g.GuardMeter,
                                    engine.BlocksForTest-stops,engine.DeflectsForTest-parries,engine.BreaksForTest-breaks,
                                    g.DizzyTicks,f.RiposteWindowTicks,player.weaponPressed?1:0,h.Vfx.CourtContactForTest,
                                    CourtNumber(Vector3.Distance(attached,point)),
                                    CourtNumber(Vector3.Dot(edge,(bladePoint-previousPoint).normalized)),
                                    CourtPos(arm.position-root),CourtPos(fore.position-root),CourtPos(hand.position-root),
                                    CourtPos(guard-root),CourtPos(point-root),CourtNumber(uv.x),CourtNumber(uv.y),
                                    CourtNumber(direction*(f.HeadTransform.position.x-freeArm.position.x)),
                                    CourtNumber(f.HeadTransform.position.y-freeArm.position.y)));
                                previousPoint=bladePoint;
                                if (direction==1 || timeContacts) RecordRig(action,direction,i);
                                responseCheck.Test(direction,action,i,grip);
                                bool filmResponse = returnStudy
                                    ? (action=="deflect" && i>=6 && i<=29) || (action=="last" && i>=25 && i<=74)
                                    : action=="last" || i>=6 && i<=29;
                                if (timeContacts)
                                    RecordContact(action,direction,i,postureArc
                                        ? action=="last" && i>=10 && i<=85
                                        : i>=10 && i<=(action=="last" ? 53 : 23));
                                else if (reflectStudy)
                                {
                                    if ((action=="last" && (i is 34 or 37 or 46 or 48 or 50 or 54 or 60 or 65)) ||
                                        (action=="deflect" && i==14) || (action=="block" && i==14))
                                        ReflectionPair(action,direction,i,guard,point);
                                }
                                else if (filmResponse)
                                    SaveCourtFrame(h,Path.Combine(dir,$"{action}_{direction}_{i:D3}.jpg"),rt,img,false,false);
                            }
                        }
                        if (timeContacts)
                        {
                            // Replay the same posture cut as a round winner. The KO lamp
                            // must survive the deferred contact draw on both sides.
                            using var ko = new StreamWriter(Path.Combine(dir,"ko_light.csv"),false);
                            ko.WriteLine("side,t,health,ko,light,kind,vertices");
                            foreach (int direction in new[]{1,-1})
                            {
                                Begin(direction,1.30f);
                                g.GuardMeter=25;
                                g.Health=1;
                                int parries=engine.DeflectsForTest;
                                bool answered=false;
                                for (int i=0;i<=45;i++)
                                {
                                    var player=new FighterInputState { guardHeld=i==incoming.startup-3 };
                                    if (!answered && engine.DeflectsForTest>parries && engine.HitStopTicks==0)
                                        answered=player.weaponPressed=true;
                                    Step(player,new FighterInputState { weaponPressed=i==0 });
                                    RecordRig("ko",direction,i);
                                    ko.WriteLine(string.Join(",",direction,i,g.Health,engine.IsKoSequenceActive ? 1 : 0,
                                        CourtNumber(h.Atmo.AccentForTest.intensity),h.Vfx.CourtContactForTest,
                                        h.Vfx.CourtVerticesForTest));
                                    if (!postureArc && i>=34) SaveCourtFrame(h,Path.Combine(dir,$"ko_{direction}_{i:D3}.jpg"),
                                        rt,img,false,false);
                                }
                            }
                        }
                        if (postureArc)
                        {
                            // Establish the same break with both inputs. Once the
                            // catch releases, let the normal host accumulator sample
                            // the follow-up at zero, one and two ticks per frame.
                            SetTrial(false,practice:true);
                            using var swing = new StreamWriter(Path.Combine(dir,"posture_arc.csv"),false);
                            using var swingCheck = new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"posture_steel.csv"));
                            swing.WriteLine("side,test,t,move,age,stop,hp,foeHP,posture,breaks,press,bind,flex,wrist,twist,edge,sx,sy,sz,ex,ey,ez,wx,wy,wz,bx,by,bz,tx,ty,tz,u,v");
                            foreach (int direction in new[]{1,-1})
                            foreach (int hz in new[]{60,90,120,30})
                            foreach (int phase in hz==30 ? new[]{0,1} : new[]{0})
                            {
                                Begin(direction,1.30f);
                                g.GuardMeter=25;
                                int breaks=engine.BreaksForTest;
                                for (int i=0;i<=20;i++)
                                    Step(new FighterInputState { guardHeld=i==incoming.startup-3 },
                                        new FighterInputState { weaponPressed=i==0 });
                                string arcId=$"posture_{hz}_{phase}";
                                steel.Sample(out _,out var priorCut,out _);
                                for (int i=0;i<3*hz/2;i++)
                                {
                                    float delta=phase==1 && i==0 ? 1f/60f : 1f/hz;
                                    engine.StepDeterministicIntroFrame(delta,new FighterInputState { weaponPressed=i==0 });
                                    h.HitFeel.FitFinalPoseForCapture();
                                    steel.Sample(out var point,out var cut,out var normal);
                                    f.SampleDisplayBlade(out var guard,out var bound);
                                    var uv=cam.WorldToViewportPoint(point);
                                    var root=f.transform.position;
                                    swing.WriteLine(string.Join(",",direction,arcId,i,(int)f.CurrentMove,f.MoveAge,
                                        engine.HitStopTicks,f.Health,g.Health,g.GuardMeter,engine.BreaksForTest-breaks,
                                        i==0?1:0,CourtNumber(Vector3.Distance(point,bound)),CourtNumber(Flex(fore)),
                                        CourtNumber(Flex(hand)),CourtNumber(Twist(arm.localRotation)),
                                        CourtNumber(Vector3.Dot(normal,(cut-priorCut).normalized)),
                                        CourtPos(arm.position-root),CourtPos(fore.position-root),CourtPos(hand.position-root),
                                        CourtPos(guard-root),CourtPos(point-root),CourtNumber(uv.x),CourtNumber(uv.y)));
                                    priorCut=cut;
                                    RecordRig(arcId,direction,i);
                                    swingCheck.Test(direction,arcId,i,grip);
                                }
                            }
                        }
                    }
                    return;
                }
                string replies = Environment.GetEnvironmentVariable("COURT_REPLIES");
                if (fitOnly && hero == HeroId.WuYong && !string.IsNullOrEmpty(replies))
                {
                    using var checks = new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"reply_steel.csv"));
                    using var bursts = new StreamWriter(Path.Combine(dir,"reply_bursts.csv"),false);
                    bursts.WriteLine("side,test,t,serial,kind,profile,vertices,age,u,v,sweep,still");
                    using var answers = new StreamWriter(Path.Combine(dir,"replies.csv"),false);
                    answers.WriteLine("side,test,t,deflect,blocks,stop,window,press,move,age,reply,landed,credit,guard,foeGuard,foeLow,hp,foeHP,gap,roll,elbow,wrist,bind,vx,vy,edge,sx,sy,sz,ex,ey,ez,wx,wy,wz,bx,by,bz,tx,ty,tz,shot");
                    foreach (int face in new[]{1,-1})
                    foreach (string sample in new[]{"rise","step","sand","riseCancel","stepCancel","sandCancel","riseTap",
                        "stepBuffer","sandBuffer","sandStand","sandCrouch","stepStand","stepBroken"})
                    {
                        Begin(face,1.30f);
                        bool baseCut=sample=="rise" || sample=="step" || sample=="sand";
                        bool bufferTap=sample.EndsWith("Buffer");
                        bool letGuard=sample.EndsWith("Stand") || sample.EndsWith("Crouch");
                        if(sample=="stepBroken") g.GuardMeter=25;
                        int beforeDeflect=engine.DeflectsForTest, beforeBlock=engine.BlocksForTest, delay=0;
                        bool tapped=false;
                        int replyAt=-1;
                        steel.Sample(out _,out var priorCut,out _);
                        for(int t=0;t<104;t++)
                        {
                            FighterInputState p=default,q=default;
                            q.weaponPressed=t==0;
                            p.guardHeld=t==incoming.startup-3;
                            if(engine.DeflectsForTest>beforeDeflect)
                            {
                                q.guardHeld=letGuard;
                                if(sample=="sandCrouch") q.vertical=-1;
                                if(!tapped && engine.HitStopTicks<=(bufferTap?1:0) && (!letGuard || ++delay>=16))
                                {
                                    tapped=p.weaponPressed=true;
                                    if(sample.StartsWith("step") || sample=="sandBuffer") p.moveX=face;
                                    if(sample.StartsWith("sand")) p.vertical=-1;
                                }
                                // Release the direction and send a late heavy edge. Neither should
                                // replace the buffered action or re-open a second counter.
                                if(bufferTap && f.MoveAge==4 && f.CourtReplyForTest) p.weaponHeldHeavy=true;
                                if (tapped && (sample.EndsWith("Cancel") || sample=="riseTap") &&
                                    engine.HitStopTicks==0 && (f.ReplyLandedForTest ||
                                        (sample!="riseTap" && f.CurrentMove==MoveId.None && t<92)))
                                    p.guardHeld=true;
                            }
                            Step(p,q);
                            steel.Sample(out var point,out var cut,out var edge);
                            f.SampleDisplayBlade(out var heel,out var bound);
                            var uv=cam.WorldToViewportPoint(point);
                            string shot="";
                            var effect=h.Vfx;
                            int serial=effect.CourtContactCountForTest;
                            if (baseCut && replyAt<0 && f.ReplyLandedForTest) replyAt=t;
                            int since=replyAt<0 ? -1 : t-replyAt;
                            Vector3 center=serial>0 ? cam.WorldToViewportPoint(effect.CourtPointForTest) : Vector3.zero;
                            string still="";
                            if (replies=="sparks" && (since==0 || since==10 || since==14))
                            {
                                // Same pose, camera and emission age. Redraw only the particle
                                // mesh. Never re-run a strike to get its comparison frame.
                                still=$"spark_{sample}_{face}_{since}.png";
                                try
                                {
                                    SaveCourtFrame(h,Path.Combine(dir,still),rt,img,pics++==0,true);
                                    if (since!=14)
                                    {
                                        effect.CompareCutForTest(cam,1);
                                        SaveCourtFrame(h,Path.Combine(dir,"old_"+still),rt,img,false,true);
                                        effect.CompareCutForTest(cam,2);
                                        SaveCourtFrame(h,Path.Combine(dir,"clean_"+still),rt,img,false,true);
                                    }
                                }
                                finally { effect.CompareCutForTest(cam,0); }
                            }
                            bursts.WriteLine(string.Join(",",face,sample,t,serial,effect.CourtContactForTest,
                                effect.CourtReplyMoveForTest,effect.CourtVerticesForTest,CourtNumber(effect.CourtAgeForTest),
                                CourtNumber(center.x),CourtNumber(center.y),CourtNumber(effect.CourtSweepForTest),still));
                            if (replies=="film" && baseCut && t<92 && t%2==0)
                            {
                                shot=$"answer_{sample}_{face}_{t:000}.jpg";
                                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                            }
                            if(face==1 && !bufferTap && (t<46 || sample.EndsWith("Cancel") || sample=="riseTap"))
                                RecordRig(sample,face,t);
                            checks.Test(face,sample,t,grip);
                            answers.WriteLine(string.Join(",",face,sample,t,engine.DeflectsForTest-beforeDeflect,
                                engine.BlocksForTest-beforeBlock,engine.HitStopTicks,f.RiposteWindowTicks,
                                p.weaponPressed?1:0,f.CurrentMove,f.MoveAge,f.CourtReplyForTest?1:0,
                                f.ReplyLandedForTest?1:0,engine.LastHudSnapshot.replyHitsP1,f.IsGuarding?1:0,
                                g.IsGuarding?1:0,g.IsCrouching?1:0,f.Health,g.Health,
                                CourtNumber(Vector3.Distance(f.transform.position,g.transform.position)),
                                CourtNumber(Twist(arm.localRotation)),CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),
                                CourtNumber(Vector3.Distance(bound,point)),CourtNumber(uv.x),CourtNumber(uv.y),
                                CourtNumber(Vector3.Dot(edge,(cut-priorCut).normalized)),CourtPos(arm.position),
                                CourtPos(fore.position),CourtPos(hand.position),CourtPos(heel),CourtPos(point),shot));
                            priorCut=cut;
                        }
                    }
                    return;
                }
                foreach (int side in new[]{1,-1})
                {
                    using var fxLog = new StreamWriter(Path.Combine(dir,$"fx_{hero}_{side}.csv"),false);
                    fxLog.WriteLine("key,gap,tick,serial,kind,vertices,age,x,y,bladePx,otherPx,zoneRadius,axisDistance,zoneAX,zoneAY,zoneAZ,zoneBX,zoneBY,zoneBZ");
                    using var heavyLog = hero==HeroId.WuYong && !defenseOnly
                        ? new StreamWriter(Path.Combine(dir,$"heavy_motion_{side}.csv"),false) : null;
                    heavyLog?.WriteLine("tick,age,stop,headGap,torsoGap,sole,opponentHP,shot,inclination");
                    bool auditGrip = filmCuts || gripOnly;
                    using var gloveLog = hero==HeroId.WuYong
                        ? new StreamWriter(Path.Combine(dir,$"glove_{side}.csv"),false) : null;
                    gloveLog?.WriteLine(coverageHeader);
                    using var openingLog = filmCuts
                        ? new StreamWriter(Path.Combine(dir,$"entry_grip_{side}.csv"),false) : null;
                    openingLog?.WriteLine(coverageHeader);
                    using var cloudLog = filmCuts
                        ? new StreamWriter(Path.Combine(dir,$"turn_shape_{side}.csv"),false) : null;
                    cloudLog?.WriteLine("t,part,xMM,yMM,zMM");
                    using var pixelAudit = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"grip_pixels_{side}.csv"),false) : null;
                    pixelAudit?.WriteLine(coverageHeader);
                    using var poseLog = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"grip_pose_{side}.csv"),false) : null;
                    poseLog?.WriteLine("test,t,face,move,age,rx,ry,rz,hx,hy,hz,wx,wy,wz,camZ,fov,viewTipX,viewTipY");
                    using var stepGlove = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"opener_glove_{side}.csv"),false) : null;
                    stepGlove?.WriteLine(coverageHeader);
                    using var stepMesh = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"opener_mesh_{side}.csv"),false) : null;
                    stepMesh?.WriteLine(surfaceHeader);
                    using var stepBody = auditGrip || filmSpacing
                        ? new StreamWriter(Path.Combine(dir,$"opener_body_{side}.csv"),false) : null;
                    stepBody?.WriteLine("test,t,age,source,x,y,z,freeX,freeY,freeZ");
                    using var surfaceAudit = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"grip_surfaces_{side}.csv"),false) : null;
                    surfaceAudit?.WriteLine(surfaceHeader);
                    using var settlePixels = gripOnly
                        ? new StreamWriter(Path.Combine(dir,$"settle_pixels_{side}.csv"),false) : null;
                    using var settleMesh = gripOnly
                        ? new StreamWriter(Path.Combine(dir,$"settle_surfaces_{side}.csv"),false) : null;
                    settlePixels?.WriteLine(coverageHeader);
                    settleMesh?.WriteLine(surfaceHeader);
                    using var linkPixels = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"link_pixels_{side}.csv"),false) : null;
                    linkPixels?.WriteLine(coverageHeader);
                    using var linkMesh = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"link_surfaces_{side}.csv"),false) : null;
                    linkMesh?.WriteLine(surfaceHeader);
                    using var followPixels = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"follow_pixels_{side}.csv"),false) : null;
                    followPixels?.WriteLine(coverageHeader);
                    using var followMesh = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"follow_surfaces_{side}.csv"),false) : null;
                    followMesh?.WriteLine(surfaceHeader);
                    using var leadPixels = fullArc
                        ? new StreamWriter(Path.Combine(dir,$"lead_pixels_{side}.csv"),false) : null;
                    leadPixels?.WriteLine(coverageHeader);
                    using var leadFree = fullArc
                        ? new StreamWriter(Path.Combine(dir,$"lead_free_{side}.csv"),false) : null;
                    leadFree?.WriteLine("test,t,sx,sy,sz,ex,ey,ez,wx,wy,wz");
                    using var heavyPixels = fullArc
                        ? new StreamWriter(Path.Combine(dir,$"lift_pixels_{side}.csv"),false) : null;
                    heavyPixels?.WriteLine(coverageHeader);
                    using var heavyMesh = fullArc
                        ? new StreamWriter(Path.Combine(dir,$"lift_surfaces_{side}.csv"),false) : null;
                    heavyMesh?.WriteLine(surfaceHeader);
                    using var freeLift = fullArc
                        ? new StreamWriter(Path.Combine(dir,$"lift_free_{side}.csv"),false) : null;
                    freeLift?.WriteLine("t,age,sx,sy,sz,ex,ey,ez,wx,wy,wz,flex");
                    using var inspectSleeve = gripOnly && side==1
                        ? new StreamWriter(Path.Combine(dir,"sleeve_angles.csv"),false) : null;
                    inspectSleeve?.WriteLine("yaw,pitch,"+surfaceHeader);
                    using var turnLog = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"turn_{side}.csv"),false) : null;
                    turnLog?.WriteLine(surfaceHeader);
                    using var risePixels = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"rise_pixels_{side}.csv"),false) : null;
                    using var riseMesh = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"rise_surfaces_{side}.csv"),false) : null;
                    risePixels?.WriteLine(coverageHeader);
                    riseMesh?.WriteLine(surfaceHeader);
                    using var pivotPixels = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"pivot_pixels_{side}.csv"),false) : null;
                    using var pivotMesh = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"pivot_surfaces_{side}.csv"),false) : null;
                    using var lowerBody = auditGrip
                        ? new StreamWriter(Path.Combine(dir,$"sword_legs_{side}.csv"),false) : null;
                    pivotPixels?.WriteLine(coverageHeader);
                    pivotMesh?.WriteLine(surfaceHeader);
                    lowerBody?.WriteLine("test,t,swordFaces,legFaces,crossings,alongMin,alongMax,dx,dy,dz");
                    using var freeLog = gloveLog!=null
                        ? new StreamWriter(Path.Combine(dir,$"free_{side}.csv"),false) : null;
                    freeLog?.WriteLine("t,move,age,stop,clavicle,upper,lower,turn,gap,elbow,wx,wy,wz");
                    using var spaceLog = hero==HeroId.WuYong
                        ? new StreamWriter(Path.Combine(dir,$"space_{side}.csv"),false) : null;
                    spaceLog?.WriteLine("test,t,move,age,stop,rootGap,stride,heelX,gripX,headX,tipX,flashX,sole,queued,confirmed");
                    // Evaluate the glint after final posing, independently of the
                    // runtime solver. Error is measured on the 640 x 360 image.
                    float BladeDistance(Vector3 p, Vector3 a, Vector3 b)
                    {
                        Vector2 Pixel(Vector3 v) => new Vector2(v.x*rt.width,v.y*rt.height);
                        Vector2 u=Pixel(cam.WorldToViewportPoint(a));
                        Vector2 shaft=Pixel(cam.WorldToViewportPoint(b))-u;
                        Vector2 delta=Pixel(p)-u;
                        float t=Mathf.Clamp01(Vector2.Dot(delta,shaft)/Mathf.Max(.001f,shaft.sqrMagnitude));
                        return (delta-t*shaft).magnitude;
                    }
                    int lastFx=0;
                    var seenFx=new HashSet<string>();
                    int deflects=0,blocks=0,breaks=0,crossings=0;
                    Vector3 lastCut=default;
                    int lastHp=0,rest=0;
                    bool raised=false,struck=false,recovered=false;
                    void StartExchange(float gap,int energy=0)
                    {
                        Begin(side,gap,energy);
                        lastFx=h.Vfx.CourtContactCountForTest;
                        if(steel!=null) steel.Sample(out _,out lastCut,out _);
                        lastHp=g.Health;
                        rest=0;
                        raised=struck=recovered=false;
                        deflects=engine.DeflectsForTest;
                        blocks=engine.BlocksForTest;
                        breaks=engine.BreaksForTest;
                        crossings=engine.CrossingsForTest;
                    }
                    void Trace(string key,float gap,int tick,FighterInputState p,FighterInputState q,bool photo,bool wardOnly=false)
                    {
                        if (fitOnly)
                        {
                            if (side==1 && key!="shadow" && key!="cross" && key!="miss" && key!="full")
                                RecordRig(key,side,tick);
                            // Keep the same telemetry and mesh tests as the film.
                            // Only camera readback is skipped during a refit.
                            photo=false;
                        }
                        f.SampleCrossing(out var b,out var tip);
                        g.SampleCrossing(out var ob,out var otip);
                        var viewPoint=cam.WorldToViewportPoint(tip);
                        var camZ=cam.transform.position.z;
                        var fov=cam.fieldOfView;
                        var ground=cam.WorldToViewportPoint(f.transform.position);
                        var head=cam.WorldToViewportPoint(f.HeadTransform.position);
                        var enemyHead=cam.WorldToViewportPoint(g.HeadTransform.position);
                        int firstIdle = key=="kickF" ? 64 : key=="kick" ? 42 : key=="kickU" ? 50 :
                                        key=="forward" ? 60 : key=="back" ? 59 : key=="down" ? 61 : -1;
                        bool onReturn = firstIdle>0 && tick>=firstIdle-4 && tick<firstIdle+12;
                        // Check the whole amended recovery on each landing,
                        // including the exit from hit stop. Use both views so moving
                        // a blind spot earlier in the recovery stays visible.
                        bool returnProbe = onReturn || (key=="forward" && tick>=32 && tick<56) ||
                            (key=="kick" && tick<38) ||
                            (key=="retreat" && tick<=12) ||
                            (key=="kickD" && tick>=26 && tick<=46) ||
                            (key=="kickU" && tick>=39 && tick<46);
                        bool turning = key=="combo" && tick>=52 && tick<=68;
                        bool entrySample = key=="combo" && (tick==4 || tick==27 || tick==54 ||
                                                            tick==56 || tick==58 || tick==60 || tick==68);
                        // Bake once from the filmed pose, before switching to any detail camera.
                        if (auditGrip && (returnProbe || turning))
                        {
                            var origin=f.transform.position;
                            poseLog.WriteLine(string.Join(",",key,tick,(int)f.Facing,(int)f.CurrentMove,
                                f.MoveAge,CourtPos(origin),CourtPos(grip.position-origin),CourtPos(hand.position-origin),
                                CourtNumber(camZ),CourtNumber(fov),CourtNumber(viewPoint.x),CourtNumber(viewPoint.y)));
                            var audit=MeasureSwordHand(pixelAudit,cam,f,g,grip,key,tick,surfaceAudit,turning ? cloudLog : null,turning ? lowerBody : null);
                            if (turning) turnLog?.WriteLine(audit.faces);
                            if (entrySample) openingLog?.WriteLine(audit.pixels);
                        }
                        // Follow the grip from the dip through contact and into
                        // the first part of the recovery, including hit stop.
                        else if (risePixels!=null && key=="up" && tick<=34)
                            MeasureSwordHand(risePixels,cam,f,g,grip,key,tick,riseMesh,lowerBody:lowerBody);
                        else if (pivotPixels!=null && key=="kickB" && tick<=57)
                            MeasureSwordHand(pivotPixels,cam,f,g,grip,key,tick,pivotMesh,lowerBody:lowerBody);
                        else if (leadPixels!=null && tick<=8 && (key=="forward" || key=="down" || key=="back"))
                        {
                            MeasureSwordHand(leadPixels,cam,f,g,grip,key,tick);
                            if (freeArm != null && freeFore != null && freeHand != null)
                            {
                                var origin=f.transform.position;
                                leadFree.WriteLine(string.Join(",",key,tick,CourtPos(freeArm.position-origin),
                                    CourtPos(freeFore.position-origin),CourtPos(freeHand.position-origin)));
                            }
                        }
                        else if (heavyPixels!=null && key=="heavy" && tick<=22)
                        {
                            MeasureSwordHand(heavyPixels,cam,f,g,grip,key,tick,heavyMesh);
                            if (freeArm != null && freeFore != null && freeHand != null)
                            {
                                var rootPos = f.transform.position;
                                freeLift.WriteLine(string.Join(",",tick,f.MoveAge,
                                    CourtPos(freeArm.position-rootPos),CourtPos(freeFore.position-rootPos),
                                    CourtPos(freeHand.position-rootPos),
                                    CourtNumber(Vector3.Angle(freeFore.position-freeArm.position,
                                        freeHand.position-freeFore.position))));
                            }
                        }
                        else if (followPixels!=null && key=="combo" && tick>=37 && tick<=51)
                            MeasureSwordHand(followPixels,cam,f,g,grip,key,tick,followMesh);
                        else if (auditGrip && key=="combo" && tick>=22 && tick<=36)
                        {
                            var middle=MeasureSwordHand(linkPixels,cam,f,g,grip,key,tick,linkMesh);
                            if (entrySample) openingLog?.WriteLine(middle.pixels);
                            // If an overlap is found, isolate the empty sleeve
                            // from the sword cuff on the same baked frame. Keep
                            // diagnostic rotations out of every live capture.
                            if (inspectSleeve!=null && freeArm!=null &&
                                Array.FindIndex(middle.faces.Split(','),9,7,x=>x!="0")>=0)
                            {
                                Quaternion saved=freeArm.localRotation, world=freeArm.rotation;
                                using var discard=new StreamWriter(Stream.Null);
                                try
                                {
                                    foreach (int yaw in new[]{-24,24,48,72})
                                    foreach (int pitch in new[]{-26,0,26})
                                    {
                                        freeArm.rotation=Quaternion.AngleAxis(pitch,Vector3.forward)*
                                            Quaternion.AngleAxis(yaw,Vector3.up)*world;
                                        var scan=MeasureSwordHand(null,cam,f,g,grip,key,tick,discard);
                                        inspectSleeve.WriteLine(string.Join(",",yaw,pitch,scan.faces));
                                    }
                                }
                                finally { freeArm.localRotation=saved; }
                            }
                        }
                        else if (entrySample && filmCuts) MeasureSwordHand(openingLog,cam,f,g,grip,key,tick);
                        // Check the first live cut and the short approach to a
                        // crossing from the game camera, before detail views.
                        if (stepBody!=null && freeArm!=null && freeHand!=null && ((key=="jab" && tick<=25) ||
                            (key=="combo" && tick<=24) ||
                            (key=="cross" && Mathf.Abs(gap-1.30f)<.001f && tick>=4 && tick<=18)))
                        {
                            stepBody.WriteLine(string.Join(",",key,tick,f.MoveAge,f.SourceClip,
                                CourtPos(arm.position-freeArm.position),CourtPos(freeHand.position-f.transform.position)));
                            if (auditGrip && (key=="jab" && (tick<=10 || tick>=16) || key=="cross"))
                                MeasureSwordHand(stepGlove,cam,f,g,grip,key,tick,stepMesh);
                        }
                        // The reply loop ends on the sixteenth idle step. Skipping
                        // its phase counter adds 13 extra steps before changing
                        // sides, putting the idle sway out of phase with full runs.
                        // Exclude it from the compact match log, not the clock.
                        if (gripOnly && (key=="reply" || key=="up" || key=="kickB")) wardOnly=true;
                        else if (gripOnly && key!="jab" && key!="combo" && key!="cross" && key!="open") return;
                        // Share one match-camera JPEG per tick across the existing
                        // probes and the optional film. Never reuse a diagnostic crop.
                        string liveJpeg=null;
                        void SaveLiveJpeg(string name,bool warmup=false)
                        {
                            if (fitOnly && !(filmFit && name.StartsWith("form_",StringComparison.Ordinal)) &&
                                !(filmSpacing && name.StartsWith("cross_",StringComparison.Ordinal))) return;
                            var destination=Path.Combine(dir,name);
                            if (liveJpeg==null)
                            {
                                SaveCourtFrame(h,destination,rt,img,warmup,false);
                                if (formKeys!=null) liveJpeg=destination;
                            }
                            else if (liveJpeg!=destination) File.Copy(liveJpeg,destination,true);
                        }
                        // Sample before any diagnostic camera reposition. World
                        // positions distinguish foot sliding from lens motion.
                        if (plant!=null && (key=="jab" || key=="heavy"))
                        {
                            f.SampleDisplayBlade(out _,out var point);
                            var xy=cam.WorldToViewportPoint(point);
                            string file="";
                            if (defenseOnly && (key=="jab" ? tick>=6 && tick<=22 : tick>=17 && tick<=38))
                            {
                                file=$"plant_{key}_{(side>0?"R":"L")}_{tick:000}.jpg";
                                SaveLiveJpeg(file);
                            }
                            var feet=f.SolesForTest;
                            plant.WriteLine(string.Join(",",side,key,tick,f.MoveAge,engine.HitStopTicks,
                                engine.IsFighterHitStopFrozen(0)?1:0,f.Health,g.Health,CourtPos(f.transform.position),
                                CourtPos(f.FootLeftTransform.position),CourtPos(f.FootRightTransform.position),
                                CourtNumber(f.GetLowestSoleWorldY()),CourtPos(hand.position),CourtPos(point),
                                CourtPos(cam.transform.position),CourtNumber(xy.x),CourtNumber(xy.y),
                                CourtPos(g.ChestTransform.position),file,CourtNumber(f.CleanAdvanceForTest),
                                CourtNumber(f.StepReturnForTest),CourtPos((feet.left ?? f.FootLeftTransform).position),
                                CourtPos((feet.right ?? f.FootRightTransform).position)));
                        }
                        int serial=h.Vfx.CourtContactCountForTest;
                        string kind=h.Vfx.CourtContactForTest;
                        Vector3 flash=serial>0 ? cam.WorldToViewportPoint(h.Vfx.CourtPointForTest) : Vector3.zero;
                        // Measure the actual 3D segment against the original
                        // struck volume independently of camera and spark.
                        var zone = serial>lastFx ? h.Vfx.CourtZoneForTest : default;
                        float axisDistance = zone.radius>0f
                            ? SF4BladeClashDirector.SubFrameCapsuleSweepDistance(
                                b,tip,b,tip,zone.a,zone.b,zone.a,zone.b,out _) : -1f;
                        fxLog.WriteLine(string.Join(",",key,CourtNumber(gap),tick,serial,kind,h.Vfx.CourtVerticesForTest,
                            CourtNumber(h.Vfx.CourtAgeForTest),CourtNumber(flash.x),CourtNumber(flash.y),
                            CourtNumber(serial>lastFx ? BladeDistance(flash,b,tip) : -1f),
                            CourtNumber(serial>lastFx ? BladeDistance(flash,ob,otip) : -1f),
                            CourtNumber(zone.radius),CourtNumber(axisDistance),CourtPos(zone.a),CourtPos(zone.b)));
                        if (gloveLog!=null)
                        {
                            string direction=side>0?"R":"L";
                            // Include the whole amended arc for the forward cut.
                            if (defenseOnly && !gripOnly && returnProbe)
                                SaveLiveJpeg($"return_{direction}_{key}_{tick:000}.jpg");
                            if (defenseOnly && key=="cross" && Mathf.Abs(gap - 1.30f)<.001f && tick>=12 && tick<=32)
                                SaveCourtFrame(h,Path.Combine(dir,$"rebound_{direction}_{tick:000}.jpg"),rt,img,false,false);
                            if (defenseOnly && fullArc && key=="reply" && tick>=10 && tick<=42)
                                SaveLiveJpeg($"reply_{direction}_{tick:000}.jpg");
                            // Capture the release into the first authored pose
                            // with the match camera, before any photo changes it.
                            // Record the wind-up, contact and the first recoil
                            // samples of every normal sword move at match speed.
                            int lastLead = key=="jab" ? 20 : key=="heavy" ? 32 :
                                           key=="forward" ? 24 : key=="up" ? 25 :
                                           key=="back" || key=="down" ? 26 :
                                           key=="kickF" || key=="kickB" || key=="kickD" ? 9 : -1;
                            if (!fullArc && key!="forward")
                                lastLead = key=="jab" || key=="back" || key=="up" ? -1 : Math.Min(lastLead,9);
                            if (auditGrip && key=="up") lastLead=34;
                            // See the whole pivot, hit stop and the nine-step
                            // handoff from landing to the first idle grip.
                            if (auditGrip && key=="kickB") lastLead=57;
                            if (defenseOnly && tick<=lastLead)
                                SaveLiveJpeg($"lead_{direction}_{key}_{tick:000}.jpg");
                            if (key=="forward" || key=="combo")
                            {
                                if (key=="forward" ? (tick==10 || tick==13 || tick==14 || tick==24 || tick==28)
                                                   : (tick==32 || tick==35 || tick==36 || tick==45 || tick==49))
                                    MeasureSwordHand(gloveLog,cam,f,g,grip,key,tick);
                                if (key=="combo" && freeArm!=null && freeFore!=null && freeHand!=null)
                                {
                                    Vector3 upper=freeFore.position-freeArm.position;
                                    Vector3 lower=freeHand.position-freeFore.position;
                                    freeLog.WriteLine(string.Join(",",tick,(int)f.CurrentMove,f.MoveAge,engine.HitStopTicks,
                                        CourtNumber(Vector3.Distance(freeArm.parent.position,freeArm.position)),
                                        CourtNumber(upper.magnitude),CourtNumber(lower.magnitude),
                                        CourtNumber(Vector3.Angle(freeArm.localPosition,socket)),
                                        CourtNumber(Vector3.Distance(freeArm.position,grip.position)),
                                        CourtNumber(Vector3.Angle(upper,lower)),CourtPos(freeHand.position)));
                                }
                                if (!gripOnly && key=="combo" && tick>=30 && tick<=57)
                                    SaveLiveJpeg($"cross_{direction}_{tick:000}.jpg");
                                // Project all points before Snapshot replaces the combat camera.
                                float PixelX(Vector3 a) => cam.WorldToViewportPoint(a).x*640f;
                                spaceLog.WriteLine(string.Join(",",key,tick,(int)f.CurrentMove,f.MoveAge,engine.HitStopTicks,
                                    CourtNumber((g.transform.position.x-f.transform.position.x)*side),
                                    CourtNumber(-side*f.WuStrideForTest),CourtNumber(PixelX(b)),
                                    CourtNumber(PixelX(grip.position)),CourtNumber(head.x*640f),
                                    CourtNumber(viewPoint.x*640f),CourtNumber(serial>lastFx?flash.x*640f:-1f),
                                    CourtNumber(f.GetLowestSoleWorldY()),f.QueuedNextCombo?1:0,f.MoveConnected?1:0));
                            }
                            if (!defenseOnly && serial>lastFx && kind=="Cut" && key!="open" && key!="combo")
                                SaveCourtFrame(h,Path.Combine(dir,$"live_{direction}_{key}_{tick}.jpg"),rt,img,false,false);
                            if (!defenseOnly && serial>lastFx && seenFx.Add(kind))
                                SaveCourtFrame(h,Path.Combine(dir,$"touch_{direction}_{kind}.png"),rt,img,false,true);
                            if (heavyLog!=null && key=="heavy")
                            {
                                string frameName=$"sweep_{direction}_{tick:000}.jpg";
                                SaveLiveJpeg(frameName);
                                heavyLog.WriteLine(string.Join(",",tick,f.MoveAge,engine.HitStopTicks,
                                    CourtNumber((g.PelvisTransform.position.x-f.HeadTransform.position.x)*side),
                                    CourtNumber((g.ChestTransform.position.x-f.ChestTransform.position.x)*side),
                                    CourtNumber(f.GetLowestSoleWorldY()),g.Health,frameName,
                                    CourtNumber(Vector3.Angle(f.HeadTransform.position-f.ChestTransform.position,Vector3.up))));
                            }
                            if (!defenseOnly && key=="reply" && tick<72)
                                SaveCourtFrame(h,Path.Combine(dir,$"sequence_{direction}_{tick:000}.jpg"),rt,img,false,false);
                        }
                        lastFx=serial;
                        if ((filmCuts && key=="forward") ||
                            (filmBrace && (key=="tap" || key=="combo" || key=="block" || key=="reply")))
                            RecordShoulder(side,key,tick,"");
                        // Keep the battle camera before the diagnostic cuts below.
                        if (gripOnly)
                        {
                            // Last three attack steps, nine steps of release,
                            // three settled steps. The reply includes the catch.
                            int idle = key=="jab" ? 42 : key=="up" ? 59 : key=="reply" ? 77 : -1;
                            if (idle>=0 && tick>=idle-3 && tick<idle+12)
                            {
                                MeasureSwordHand(settlePixels,cam,f,g,grip,key,tick,settleMesh);
                                SaveCourtFrame(h,Path.Combine(dir,$"settle_{side}_{key}_{tick:D3}.jpg"),rt,img,false,false);
                            }
                        }
                        if (gripOnly && key=="combo" && tick>=110)
                            RecordGrip(side,key,tick,tick>=126 && tick%3==0);
                        if (gripOnly && key=="combo" && tick<=75)
                            SaveCourtFrame(h,Path.Combine(dir,$"cut_{side}_{key}_{tick:D3}.jpg"),rt,img,false,false);
                        if (filmCuts && ((key=="combo" && tick<=75) || (key=="tap" && tick>=6)))
                            SaveLiveJpeg($"cut_{side}_{key}_{tick:D3}.jpg");
                        if (filmBrace && key=="tap" && tick>=4 ||
                            (filmBrace || finishBrace) && key=="combo" && tick>=100)
                            SaveLiveJpeg($"brace_{side}_{key}_{tick:D3}.jpg");
                        // Save the unmodified combat view before the fixed framing used for diagnostics.
                        if(armLog!=null && (key=="block" && tick==14 || key=="combo" && (g.Health<lastHp ||
                            tick==92 || tick==125) || key=="kickD" && tick==33 ||
                            key=="kickB" && (tick==1 || tick==5)))
                        {
                            var file=$"live_{(side>0?"R":"L")}_{key}_{tick}.jpg";
                            SaveLiveJpeg(file,pics==0);
                            pics++;
                        }
                        // Sample the same live camera as the full reel, with the
                        // simulation tick in each filename for A/B inspection.
                        if ((filmSwings == "1" || (filmSwings == "link" && key == "combo") ||
                             (filmSpacing && key == "forward")) &&
                            tick % 2 == 0 && (key switch
                        {
                            "jab" => tick <= 26,
                            "heavy" => tick >= 8 && tick <= 38,
                            "combo" => tick >= 24 && tick <= 44,
                            "up" => tick is 8 or 12 or 16 or 26 or 28,
                            "reply" => tick is 24 or 28 or 32 or 42 or 46,
                            "back" or "down" => tick is 4 or 8 or 12 or 16 or 26 or 28,
                            "forward" => tick is 4 or 6 or 10 or 14 or 24 or 26,
                            _ => false
                        }))
                            SaveCourtFrame(h,Path.Combine(dir,$"form_{(side>0?"R":"L")}_{key}_{tick:D3}.jpg"),rt,img,false,false);
                        // Keep the original 60 Hz ward.csv tick, including hit stop
                        // and the ward-only recovery. Film kickD at full speed.
                        if (formKeys!=null && (key=="kickD" || tick%2==0) && formKeys.Contains(key))
                            SaveLiveJpeg($"form_{(side>0?"R":"L")}_{key}_{tick:D3}.jpg");
                        string path=photo?$"match_{hero}_{side}_{key}_{tick}.jpg":"";
                        bool attack=key=="jab"||key=="heavy"||key=="up"||key=="down"||
                            key=="forward"||key=="back"||key=="reply";
                        if(photo)Snapshot(path,q.weaponPressed||g.CurrentMove!=MoveId.None||
                            engine.DeflectsForTest>deflects||engine.CrossingsForTest>crossings,
                            frontView:armLog!=null && (attack||key=="block"));
                        if(armLog!=null && key!="strong")
                        {
                            var rot=arm.localRotation;
                            var root=f.transform.position;
                            var shoulder=arm.position;
                            float face=f.Facing;
                            int damage=lastHp-g.Health;
                            lastHp=g.Health;
                            steel.Sample(out var point,out var cut,out var edge);
                            if (armorCheck!=null && formKeys.Contains(key))
                                armorCheck.Test(side,key,tick,grip);
                            if (key=="probe" || key=="retreat" || key=="tap" || key=="block" || key=="break")
                                stepCheck?.Test(side,key,tick,grip);
                            var travel=cut-lastCut;
                            lastCut=cut;
                            var fd=SF4HeroCatalog.FrameData(hero,f.CurrentMove,f.IsBeastForm,f.MoveChargeTicks);
                            int age=f.MoveAge;
                            // The heavy and reply already have full sequences.
                            // Sample the other slashes around impact using move age
                            // so hit-stop cannot consume a recovery sample.
                            if (!defenseOnly && f.CurrentMove!=MoveId.None &&
                                (key=="jab" || key=="forward" || key=="up" || key=="back" ||
                                 key=="down" || key=="combo"))
                            {
                                int relative=age-fd.startup;
                                if (relative==-4 || relative==-1 || relative==2 || relative==6)
                                    SaveCourtFrame(h,Path.Combine(dir,$"arc_{(side>0?"R":"L")}_{key}_{tick}.jpg"),rt,img,false,false);
                            }
                            // 1 raise, 2 impact, 3 recovery, 4 settled idle, 5 standing guard.
                            int phase=0;
                            if(attack && f.CurrentMove!=MoveId.None)
                            {
                                if(!raised && age>=fd.startup*2/3 && age<fd.startup) { phase=1; raised=true; }
                                if(!struck && (damage>0 || age>=fd.startup)) { phase=2; struck=true; }
                                if(!recovered && age>=fd.startup+fd.active+fd.recovery/2)
                                    { phase=3; recovered=true; }
                            }
                            if(attack && struck && f.CurrentMove==MoveId.None && ++rest==12 &&
                                (key=="jab"||key=="reply")) phase=4;
                            if(key=="block" && tick==14) phase=5;
                            string shot=path;
                            if(phase!=0 && (!fitOnly || filmFit))
                            {
                                string tag=phase==1?"raise":phase==2?"impact":phase==3?"recover":phase==4?"idle":"guard";
                                shot=$"front_{(side>0?"R":"L")}_{key}_{tag}.jpg";
                                if(photo) File.Copy(Path.Combine(dir,path),Path.Combine(dir,shot),true);
                                else Snapshot(shot,frontView:true);
                            }
                            // All joint positions are world offsets from the root. The wrist
                            // is the hand joint, while the grip socket lies inside the palm.
                            var basis=arm.parent.rotation;
                            armLog.WriteLine(string.Join(",",side,key,tick,CourtNumber(Twist(rot)),
                                CourtNumber(Twist(fore.localRotation)),CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),
                                CourtNumber(tick==0?0:Quaternion.Angle(previous,rot)),
                                CourtNumber((b.x-root.x)*face), CourtNumber((point.x-root.x)*face),
                                CourtNumber(point.y),CourtNumber(b.y),engine.DeflectsForTest-deflects,engine.BlocksForTest-blocks,shot,
                                (int)f.CurrentMove,age,fd.startup,fd.active,fd.TotalDuration,(int)face,phase,
                                CourtNumber((b.x-shoulder.x)*face),CourtNumber((point.x-shoulder.x)*face),
                                CourtNumber((grip.position.x-shoulder.x)*face),CourtNumber((point-b).normalized.y),
                                CourtPos(root),CourtPos(shoulder-root),CourtPos(fore.position-root),CourtPos(hand.position-root),
                                CourtPos(grip.position-root),CourtPos(b-root),CourtPos(point-root),CourtPos(cut-root),CourtPos(edge),
                                damage,CourtNumber(Vector3.Dot(edge,travel.normalized)),CourtNumber(travel.magnitude),
                                CourtNumber(Vector3.Distance(point,tip)),p.guardHeld?1:0,f.IsGuarding?1:0,engine.HitStopTicks,
                                CourtNumber(basis.x),CourtNumber(basis.y),CourtNumber(basis.z),CourtNumber(basis.w),
                                CourtPos(f.HeadTransform.position-root),CourtPos(f.ChestTransform.position-root),
                                CourtNumber(camZ),CourtNumber(fov),CourtNumber(viewPoint.x),CourtNumber(viewPoint.y),
                                CourtNumber(ground.y),CourtNumber(head.y),CourtNumber(enemyHead.y),f.BlockSlideTicks,f.StunTicks));
                            previous=rot;
                        }
                        if(wardOnly) return;
                        match.WriteLine(string.Join(",",hero,side,key,CourtNumber(gap),tick,f.CurrentMove,f.MoveAge,
                            f.SourceClip,CourtNumber(f.SourceSeconds),f.CatchTicks,f.CatchCooldown,engine.ClashForTest.RemainingBindTicks,
                            g.StunTicks,g.GuardMeter,f.Health,g.Health,CourtPos(b),CourtPos(tip),CourtPos(ob),CourtPos(otip),
                            path,(int)f.Facing,g.CurrentMove,g.MoveAge,f.GuardMeter,f.RiposteWindowTicks,g.DizzyTicks,
                            p.guardHeld?1:0,p.shadowPressed?1:0,p.weaponPressed?1:0,q.weaponPressed?1:0,
                            engine.DeflectsForTest-deflects,engine.BlocksForTest-blocks,engine.BreaksForTest-breaks,
                            engine.CrossingsForTest-crossings,engine.HitStopTicks,f.Energy,p.vertical,
                            LegacyEffect(f)||LegacyEffect(g)?1:0,CourtNumber(f.CourtWardForTest),
                            engine.LastHudSnapshot.precisionP1,engine.LastHudSnapshot.replyHitsP1,engine.LastHudSnapshot.breakP1));
                    }
                    foreach(string key in new[]{"jab","heavy","up","down","forward","back","kick","kickF","kickB","kickU","kickD","probe","retreat","miss","full"})
                    {
                        bool miss=key=="miss"||key=="full";
                        float gap=miss?4f:1.62f;
                        StartExchange(gap,key=="full"?100:0);
                        bool got=false;
                        for(int t=0;t<80;t++)
                        {
                            FighterInputState p=default;
                            if(t==0)
                            {
                                p.moveX=key=="forward"||key=="kickF"?side:key=="back"||key=="kickB"?-side:0;
                                p.vertical=key=="up"||key=="kickU"?1:key=="down"||key=="kickD"?-1:0;
                                if(miss)p.shadowPressed=true;
                                else if(key=="probe" || key=="retreat"){p.rangedPressed=true;p.moveX=key=="retreat"?-side:0;}
                                else if(key.StartsWith("kick"))p.kickPressed=true;
                                else if(key=="heavy")p.weaponHeldHeavy=true;
                                else p.weaponPressed=true;
                            }
                            Step(p,default);
                            bool contact=!got && f.CurrentMove!=MoveId.None &&
                                f.MoveAge>=SF4HeroCatalog.FrameData(hero,f.CurrentMove,f.IsBeastForm,f.MoveChargeTicks).startup;
                            got|=contact;
                            Trace(key,gap,t,p,default,compact ? contact && key=="jab" : contact||miss&&t==10);
                        }
                        // Keep the historical match trace length. Watch the longer
                        // heavy recovery until the arm has settled back to idle.
                        if(armLog!=null && key=="heavy")
                            for(int t=80;t<104;t++) { Step(default,default); Trace(key,gap,t,default,default,false,true); }
                    }
                    // All contacts originate in normal input. Synchronize the two
                    // startup frames for a clash, never force overlap or a hit.
                    bool photographedCrossing=false;
                    void Exchange(string key,float gap)
                    {
                        StartExchange(gap,key=="strong"?100:0);
                        // Leave room to observe the posture transfer on a landed counter.
                        if(key=="reply" && hero==HeroId.LiuQuanwei) f.GuardMeter=600;
                        bool cross=key=="cross";
                        int attack=cross?Math.Max(0,jab.startup-incoming.startup):key=="block"?16:0;
                        int active=attack+incoming.startup;
                        bool replied=false,photographed=false;
                        if(key=="break")g.GuardMeter=25;
                        for(int t=0;t<active+(key=="reply"?60:22);t++)
                        {
                            FighterInputState p=default,q=default;
                            q.weaponPressed=t==attack;
                            p.guardHeld=key=="block"||((key=="tap"||key=="reply"||key=="break")&&t==active-3);
                            p.shadowPressed=(key=="shadow"||key=="strong")&&t==active-6;
                            p.weaponPressed=cross&&t==active-jab.startup;
                            if(key=="reply"&&!replied&&engine.DeflectsForTest>deflects&&engine.HitStopTicks==0)
                            {
                                replied=true;
                                p.weaponPressed=true;
                            }
                            Step(p,q);
                            bool photo=!photographed && (cross ? !photographedCrossing&&engine.CrossingsForTest>crossings :
                                key=="reply" ? replied&&f.CurrentMove!=MoveId.None&&
                                    f.MoveAge>=SF4HeroCatalog.FrameData(hero,f.CurrentMove).startup :
                                engine.DeflectsForTest>deflects||engine.BlocksForTest>blocks);
                            Trace(key,gap,t,p,q,photo);
                            photographed|=photo;
                            photographedCrossing|=photo&&cross;
                        }
                        // Continue past the fixed legacy trace only until the
                        // shorter upward response has returned to a settled idle.
                        if(armLog!=null && key=="reply")
                            for(int t=active+60;t<active+92 && rest<16;t++)
                                { Step(default,default); Trace(key,gap,t,default,default,false,true); }
                    }
                    // The undefended control proves the same attack can actually
                    // hit at this range. Far controls must never deflect or clash.
                    foreach(string key in new[]{"open","tap","shadow","block","reply","break"}) Exchange(key,1.30f);
                    Exchange("shadow",4f);
                    // Extra full-meter comparison is recorded only in the round trace.
                    if(!defenseOnly) Exchange("strong",1.30f);
                    foreach(float gap in new[]{1.30f,1.05f,1.55f,1.80f,2.05f,4f}) Exchange("cross",gap);
                    // Ward-only transition study. Keep one continuous history for
                    // Jab -> Cross -> Finisher -> held guard -> release. The existing
                    // block/tap cases cover opponent contact independently.
                    if(armLog!=null)
                    {
                        const float gap=1.43f;
                        StartExchange(gap);
                        bool second=false,third=false;
                        int freeTicks=0;
                        for(int t=0;t<178 && freeTicks<32;t++)
                        {
                            var p=ChainInput(t,ref second,ref third);
                            if(t>0 && f.CurrentMove==MoveId.None)
                                p.guardHeld=++freeTicks<=16;
                            Step(p,default);
                            Trace("combo",gap,t,p,default,false,wardOnly:true);
                        }
                    }
                    // Retain the last row of each side before any costly stage rendering.
                    armLog?.Flush();
                    plant?.Flush();
                    match.Flush();
                }
                // Keep the time-dependent idle and guard poses at the same
                // phase in the small grip run and the full defense run.
                if (fitOnly)
                {
                    CaptureFlinch();
                    CapturePivots();
                    return;
                }
                if (filmCuts || gripOnly) CaptureCrossings();
                if ((fullArc || gripOnly) && hero==HeroId.WuYong)
                {
                    CaptureBladeReads();
                    CapturePressure();
                    if (gripOnly)
                    {
                        CaptureLines();
                        CapturePursuit();
                        // Sample a complete weapon poise cycle after the other
                        // cases so their combat clocks stay comparable.
                        foreach (int facing in new[]{1,-1})
                        {
                            Begin(facing,3.2f);
                            for (int t=0;t<240;t++)
                            {
                                Step(default,default);
                                RecordGrip(facing,"hold",t,t%4==0);
                            }
                            for (int t=0;t<48;t++)
                            {
                                Step(new FighterInputState {guardHeld=t<20},default);
                                RecordGrip(facing,"brace",t,t%2==0);
                            }
                        }
                        CaptureFlinch();
                    }
                }
                if (gripOnly) return;
                if (defenseOnly && steel != null)
                {
                    // Interrupt the release with real inputs. Keep the normal
                    // round trace and fixed comparison cases unchanged.
                    using var interrupts=new StreamWriter(Path.Combine(dir,"release_input.csv"),false);
                    interrupts.WriteLine("side,input,t,face,move,age,clip,guard,baseX,tipX,tipY,rise,bindError,step");
                    foreach (int side in new[]{1,-1})
                    foreach (string action in new[]{"guard","attack","walk"})
                    {
                        Begin(side,1.62f);
                        Quaternion prevArm=arm.localRotation;
                        for (int t=0;t<82;t++)
                        {
                            FighterInputState input=default;
                            if (t==0) { input.kickPressed=true; input.moveX=side; }
                            if (action=="guard") input.guardHeld=t>=66 && t<76;
                            if (action=="attack") input.weaponPressed=t==66;
                            if (action=="walk" && t>=66 && t<76) input.moveX=side;
                            Step(input,default);
                            if (t>=63)
                            {
                                f.SampleDisplayBlade(out var basePos,out var tipPos);
                                steel.Sample(out var point,out _,out _);
                                interrupts.WriteLine(string.Join(",",side,action,t,(int)f.Facing,f.CurrentMove,
                                    f.MoveAge,f.SourceClip,f.IsGuarding?1:0,
                                    CourtNumber(side*(basePos.x-f.transform.position.x)),
                                    CourtNumber(side*(tipPos.x-f.transform.position.x)),CourtNumber(tipPos.y),
                                    CourtNumber((tipPos-basePos).normalized.y),CourtNumber(Vector3.Distance(point,tipPos)),
                                    CourtNumber(Quaternion.Angle(prevArm,arm.localRotation))));
                            }
                            prevArm=arm.localRotation;
                        }
                    }
                    // Let a real incoming Jab land. Hold guard during hit-stun or
                    // release before recovery. No edits to either fighter's state.
                    using var recovery=new StreamWriter(Path.Combine(dir,"brace.csv"),false);
                    recovery.WriteLine("side,held,t,hp,stun,stop,input,guard,parry,source,face,roll,flex,wrist,step,guardX,tipX,tipY,bladeUp,bindError,wx,wy,wz,tx,ty,tz,shot");
                    foreach (int side in new[]{1,-1})
                    foreach (bool held in new[]{true,false})
                    {
                        Begin(side,1.30f);
                        int initialHp=f.Health;
                        Quaternion prior=arm.localRotation;
                        for (int t=0;t<86;t++)
                        {
                            bool pressing=f.Health<initialHp && (held ? t<72 : f.StunTicks>8);
                            Step(new FighterInputState {guardHeld=pressing},new FighterInputState {weaponPressed=t==0});
                            var origin=f.transform.position;
                            f.SampleDisplayBlade(out var heel,out var tip);
                            steel.Sample(out var point,out _,out _);
                            string shot="";
                            if (held && (filmBrace && t>=8 || finishBrace && t>=70))
                            {
                                shot=$"brace_{side}_hit_{t:D3}.jpg";
                                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                            }
                            recovery.WriteLine(string.Join(",",side,held?1:0,t,f.Health,f.StunTicks,engine.HitStopTicks,
                                pressing?1:0,f.IsGuarding?1:0,f.ParryWindowTicks,f.SourceClip,(int)f.Facing,
                                CourtNumber(Twist(arm.localRotation)),CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),
                                CourtNumber(Quaternion.Angle(prior,arm.localRotation)),CourtNumber((heel.x-origin.x)*side),
                                CourtNumber((point.x-origin.x)*side),CourtNumber(point.y),CourtNumber((point-heel).normalized.y),
                                CourtNumber(Vector3.Distance(point,tip)),CourtPos(hand.position-origin),CourtPos(point-origin),shot));
                            prior=arm.localRotation;
                        }
                        recovery.Flush();
                    }
                }
                if (fullArc && steel!=null)
                {
                    CaptureFlinch();
                    CapturePivots();
                }

                // Exercise the animation paths that bypass the standing cut
                // sampler. Drive the real input buffer and keep tracking after
                // the move clears, through the return to guard.
                void CapturePivots()
                {
                    using var probe=new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"pivot_steel.csv"));
                    using var log=new StreamWriter(Path.Combine(dir,"pivot_carry.csv"),false);
                    log.WriteLine("side,test,t,move,age,face,guard,roll,flex,wrist,bindError,"+
                        "sx,sy,sz,ex,ey,ez,wx,wy,wz,hx,hy,hz,bx,by,bz,tx,ty,tz,headx,heady,headz,chx,chy,chz,shot");
                    foreach(int facing in new[]{1,-1})
                    foreach(string key in new[]{"rollF","rollB","throwF","throwB"})
                    {
                        bool roll=key.StartsWith("roll",StringComparison.Ordinal);
                        Begin(facing,roll ? 3.6f : 1.14f);
                        int direction=key.EndsWith("F",StringComparison.Ordinal)?facing:-facing;
                        bool started=false;
                        int exit=0;
                        for(int t=0;t<140 && exit<24;++t)
                        {
                            var input=new FighterInputState();
                            if(t<(roll?3:1))
                            {
                                input.moveX=direction;
                                if(roll) input.vertical=-1;
                                else input.quickThrowPressed=true;
                            }
                            if (started && f.CurrentMove==MoveId.None) input.guardHeld=++exit<=12;
                            Step(input,default);
                            started|=f.CurrentMove!=MoveId.None;
                            f.SampleDisplayBlade(out var heel,out var point);
                            steel.Sample(out var baked,out _,out _);
                            var root=f.transform.position;
                            string shot="";
                            if (fitOnly && facing==1) RecordRig(key,facing,t);
                            if((!fitOnly || filmFit || filmPivots) && (t%4==0 || exit==1))
                            {
                                shot=$"carry_{facing}_{key}_{t:000}.jpg";
                                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                            }
                            probe.Test(facing,key,t,grip);
                            log.WriteLine(string.Join(",",facing,key,t,f.CurrentMove,f.MoveAge,(int)f.Facing,
                                f.IsGuarding?1:0,CourtNumber(Twist(arm.localRotation)),CourtNumber(Flex(fore)),
                                CourtNumber(Flex(hand)),CourtNumber(Vector3.Distance(point,baked)),
                                CourtPos(arm.position-root),CourtPos(fore.position-root),CourtPos(hand.position-root),
                                CourtPos(grip.position-root),CourtPos(heel-root),CourtPos(point-root),
                                CourtPos(f.HeadTransform.position-root),CourtPos(f.ChestTransform.position-root),shot));
                        }
                    }
                }

                void CaptureFlinch()
                {
                    using var probe=new SwordGloveProbe.WeaponCheck(f,Path.Combine(dir,"flinch_steel.csv"));
                    // Continue the unguarded control through the last stun
                    // tick and a settled idle. Do not advance the clocks of
                    // the existing head-to-head comparisons above.
                    foreach (int facing in new[]{1,-1})
                    {
                        Begin(facing,1.30f);
                        using var impact = new StreamWriter(Path.Combine(dir,$"flinch_{facing}.csv"),false);
                        using var pixels = new StreamWriter(Path.Combine(dir,$"flinch_pixels_{facing}.csv"),false);
                        using var mesh = new StreamWriter(Path.Combine(dir,$"flinch_surfaces_{facing}.csv"),false);
                        pixels.WriteLine(coverageHeader);
                        mesh.WriteLine(surfaceHeader);
                        impact.WriteLine("t,face,hp,foeHP,stop,stun,guard,clip,rx,ry,rz,headx,heady,headz,"+
                            "sx,sy,sz,ex,ey,ez,wx,wy,wz,hx,hy,hz,bx,by,bz,tx,ty,tz,"+
                            "tipU,tipV,roll,foreRoll,flex,wrist,sole,restores,restoreError,shot");
                        int checks=f.HitRestoresForTest;
                        f.AuditHitForTest=true;
                        try
                        {
                            for(int t=0;t<76;t++)
                            {
                                Step(default,new FighterInputState {weaponPressed=t==0});
                                f.SampleDisplayBlade(out var heel,out var point);
                                var uv=cam.WorldToViewportPoint(point);
                                var origin=f.transform.position;
                                string file="";
                                if(t>=12 && t<=69)
                                {
                                    MeasureSwordHand(pixels,cam,f,g,grip,"open",t,mesh);
                                    file=$"flinch_{facing}_{t:D3}.jpg";
                                    if(!fitOnly || filmFit) SaveCourtFrame(h,Path.Combine(dir,file),rt,img,false,false);
                                }
                                probe.Test(facing,"flinch",t,grip);
                                if (fitOnly && facing==1) RecordRig("flinch",facing,t);
                                impact.WriteLine(string.Join(",",t,(int)f.Facing,f.Health,g.Health,
                                    h.Engine.HitStopTicks,f.StunTicks,f.IsGuarding?1:0,f.SourceClip,
                                    CourtPos(origin),CourtPos(f.HeadTransform.position-origin),
                                    CourtPos(arm.position-origin),CourtPos(fore.position-origin),
                                    CourtPos(hand.position-origin),CourtPos(grip.position-origin),
                                    CourtPos(heel-origin),CourtPos(point-origin),CourtNumber(uv.x),CourtNumber(uv.y),
                                    CourtNumber(Twist(arm.localRotation)),CourtNumber(Twist(fore.localRotation)),
                                    CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),CourtNumber(f.GetLowestSoleWorldY()),
                                    f.HitRestoresForTest-checks,CourtNumber(f.HitRestoreErrorForTest),file));
                            }
                        }
                        finally { f.AuditHitForTest=false; }
                    }
                }

                // Start the direction well before contact, then try a late
                // reversal. This is separate from the two-tick pressure cases.
                void CaptureLines()
                {
                    using var log = new StreamWriter(Path.Combine(dir,"lines.csv"),false);
                    log.WriteLine("side,plan,t,input,move,age,posture,loss,foeLoss,clashes,outcome,roll,foreRoll,flex,wrist,step,hx,hy,bx,by,tx,ty,gx,gy,gz,heelx,heely,heelz,pointx,pointy,pointz,shot");
                    int jabStart = SF4HeroCatalog.FrameData(f.Hero,MoveId.Jab).startup;
                    int heavyStart = SF4HeroCatalog.FrameData(g.Hero,MoveId.Heavy).startup;
                    foreach (int face in new[]{1,-1})
                    foreach (string plan in new[]{"press","yield","hold","switch"})
                    {
                        Begin(face,1.30f);
                        int first = engine.CrossingsForTest, hp = f.Health, otherHP = g.Health;
                        Quaternion prior = arm.localRotation;
                        string prefix=$"line_{face}_{plan}";
                        using var mesh = new StreamWriter(Path.Combine(dir,prefix+".csv"),false);
                        mesh.WriteLine("t,total,visible,hiddenByOpponent,gloveFaces,nearbyFaces,patchX,patchY,patchZ,opponent,legs,details,top,body,armor,other,gloveBindError");
                        for (int t=-heavyStart;t<=0;++t)
                        {
                            int line = plan=="hold" ? 0 : plan=="yield" || (plan=="switch" && t>=-4) ? -1 : 1;
                            var p=new FighterInputState { weaponPressed=t==-jabStart, moveX=t>=-8 ? face*line : 0 };
                            var q=new FighterInputState { weaponHeldHeavy=t==-heavyStart, moveX=t>=-2 ? -face : 0 };
                            Step(p,q);
                            if (t>=-9)
                            {
                                f.SampleCrossing(out var heel,out var tip);
                                g.SampleCrossing(out var otherHeel,out var otherPoint);
                                var palm=cam.WorldToViewportPoint(grip.position);
                                var blade=cam.WorldToViewportPoint(heel);
                                var point=cam.WorldToViewportPoint(tip);
                                string shot=$"{prefix}_{t+9:00}.jpg";
                                log.WriteLine(string.Join(",",face,plan,t,p.moveX,f.CurrentMove,f.MoveAge,
                                    f.GuardMeter,hp-f.Health,otherHP-g.Health,engine.CrossingsForTest-first,
                                    h.Vfx.CourtCrossingForTest,CourtNumber(Twist(arm.localRotation)),
                                    CourtNumber(Twist(fore.localRotation)),CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),
                                    CourtNumber(Quaternion.Angle(prior,arm.localRotation)),CourtNumber(palm.x),CourtNumber(palm.y),
                                    CourtNumber(blade.x),CourtNumber(blade.y),CourtNumber(point.x),CourtNumber(point.y),
                                    CourtPos(grip.position),CourtPos(otherHeel),CourtPos(otherPoint),shot));
                                MeasureSwordHand(null,cam,f,g,grip,plan,t,mesh);
                                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                            }
                            prior=arm.localRotation;
                        }
                    }
                }

                // Use a real losing clash, then keep the neutral weapon down.
                // Send the late native heavy packet even after a change of plan.
                void CapturePursuit()
                {
                    using var log = new StreamWriter(Path.Combine(dir,"pursuit.csv"),false);
                    log.WriteLine("side,plan,t,stick,blade,held,timer,kick,guard,step,catch,clashes,stop,stun,otherStun,move,age,otherMove,guarding,parry,catchTicks,cooldown,lockout,blocks,deflects,loss,otherLoss,gap,ink,shot");
                    int jab = SF4HeroCatalog.FrameData(f.Hero,MoveId.Jab).startup;
                    int heavy = SF4HeroCatalog.FrameData(g.Hero,MoveId.Heavy).startup;
                    foreach (int face in new[]{1,-1})
                    foreach (string plan in new[]{"hold","brace","kick","back","close","catch","bait","change","cancel","return"})
                    {
                        Begin(face,1.30f);
                        int first=engine.CrossingsForTest, hp=f.Health, otherHP=g.Health;
                        int blocks=engine.BothBlockSerialForTest, deflects=engine.BothDeflectSerialForTest;
                        for (int t=-Math.Max(jab,heavy);t<=42;t++)
                        {
                            var p=new FighterInputState { weaponPressed=t==-jab };
                            var q=new FighterInputState { weaponHeldHeavy=t==-heavy };
                            if(t>=-2 && t<=0) { p.moveX=face; q.moveX=-face; }
                            if(t>0)
                            {
                                q.weaponPressed=t==1 && plan!="bait";
                                p.weaponPressed=t==1 || (plan=="return" && t==13);
                                p.weaponHeld=t<=10 || (plan=="return" && t==13);
                                // Moving off neutral cancels the iOS timer at source.
                                p.weaponHeldHeavy=t==10 && plan!="back";
                                p.guardHeld=(plan=="brace" && t>=5) || (plan=="cancel" && t>=13);
                                if (t==5)
                                {
                                    p.kickPressed=plan=="kick";
                                    p.rangedPressed=plan=="back" || plan=="close" || plan=="change";
                                    if (plan=="back") p.moveX=-face;
                                    p.shadowPressed=plan=="catch" || plan=="bait" || plan=="cancel" || plan=="return";
                                }
                                if (plan=="change" && t==13) p.shadowPressed=true;
                            }
                            Step(p,q);
                            if(t<0) continue;
                            string shot="";
                            if (t<=34 && (plan=="brace" || plan=="back" || plan=="catch" || plan=="hold"))
                            {
                                shot=$"pursuit_{face}_{plan}_{t:00}.jpg";
                                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                            }
                            log.WriteLine(string.Join(",",face,plan,t,p.moveX,p.weaponPressed?1:0,p.weaponHeld?1:0,
                                p.weaponHeldHeavy?1:0,p.kickPressed?1:0,p.guardHeld?1:0,p.rangedPressed?1:0,
                                p.shadowPressed?1:0,engine.CrossingsForTest-first,engine.HitStopTicks,
                                f.StunTicks,g.StunTicks,f.CurrentMove,f.MoveAge,g.CurrentMove,
                                f.IsGuarding?1:0,f.ParryWindowTicks,f.CatchTicks,f.CatchCooldown,f.GuardLockoutTicks,
                                engine.BothBlockSerialForTest-blocks,engine.BothDeflectSerialForTest-deflects,
                                hp-f.Health,otherHP-g.Health,CourtNumber(Mathf.Abs(f.transform.position.x-g.transform.position.x)),
                                CourtNumber(Shader.GetGlobalFloat("_SF4GlobalInkFlash")),shot));
                        }
                    }
                }

                // Same time base as the blade reads. Vary the late stick choice.
                void CapturePressure()
                {
                    using var helmet = new CourtHelmet(f);
                    using var clearance = new StreamWriter(Path.Combine(dir,"pressure_clearance.csv"),false);
                    clearance.WriteLine("side,heavy,plan,t,vertices,gapPx,headX,headY,heelZ,tipZ");
                    using var edges = new StreamWriter(Path.Combine(dir,"pressure_edge.csv"),false);
                    edges.WriteLine("side,heavy,plan,t,ax,ay,bx,by,cx,cy,dx,dy,photoX,photoY");
                    using var log = new StreamWriter(Path.Combine(dir,"pressure.csv"),false);
                    log.WriteLine("side,heavy,plan,t,clashes,loss,foeLoss,cost,foeCost,stun,foeStun,recoil,foeRecoil,stop,move,foeMove,kind,outcome,vertices,x,y,age");
                    foreach (int face in new[]{1,-1})
                    foreach (int slot in new[]{0,1})
                    foreach (string plan in new[]{"press","yield","hold","equal"})
                    {
                        if (slot==1 && plan=="equal") continue;
                        Begin(face,1.30f);
                        bool firstHeavy = slot==0 || plan=="equal";
                        bool secondHeavy = slot==1 || plan=="equal";
                        int windupA = SF4HeroCatalog.FrameData(f.Hero,firstHeavy ? MoveId.Heavy : MoveId.Jab).startup;
                        int windupB = SF4HeroCatalog.FrameData(g.Hero,secondHeavy ? MoveId.Heavy : MoveId.Jab).startup;
                        int start = Math.Max(windupA,windupB);
                        int first = engine.CrossingsForTest, hp = f.Health, otherHP = g.Health;
                        int response = plan=="yield" ? -1 : plan=="hold" ? 0 : 1;
                        for (int t=0;t<=start+20;t++)
                        {
                            int after=t-start;
                            FighterInputState p=default,q=default;
                            if (after==-windupA) { p.weaponHeldHeavy=firstHeavy; p.weaponPressed=!firstHeavy; }
                            if (after==-windupB) { q.weaponHeldHeavy=secondHeavy; q.weaponPressed=!secondHeavy; }
                            if (after>=-2 && after<=0)
                            {
                                p.moveX=face*(firstHeavy ? 1 : response);
                                q.moveX=-face*(secondHeavy ? 1 : response);
                            }
                            if (after==4) p.weaponPressed=q.weaponPressed=true;
                            int guard=f.GuardMeter, otherGuard=g.GuardMeter;
                            Step(p,q);
                            if (after < -6) continue;
                            var fx=h.Vfx;
                            var point=cam.WorldToViewportPoint(fx.CourtPointForTest);
                            f.SampleCrossing(out var fromA,out var tipA);
                            g.SampleCrossing(out var fromB,out var tipB);
                            Vector3 a=cam.WorldToViewportPoint(fromA), b=cam.WorldToViewportPoint(tipA);
                            Vector3 c=cam.WorldToViewportPoint(fromB), d=cam.WorldToViewportPoint(tipB);
                            if (after<=7)
                            {
                                var headPoint=cam.WorldToViewportPoint(f.HeadTransform.position);
                                float clearancePx=helmet.Gap(cam,fromB,tipB,out int sampleCount);
                                clearance.WriteLine(string.Join(",",face,slot,plan,after,sampleCount,
                                    CourtNumber(clearancePx),CourtNumber(headPoint.x),CourtNumber(headPoint.y),
                                    CourtNumber(c.z),CourtNumber(d.z)));
                            }
                            edges.WriteLine(string.Join(",",face,slot,plan,after,CourtNumber(a.x),CourtNumber(a.y),
                                CourtNumber(b.x),CourtNumber(b.y),CourtNumber(c.x),CourtNumber(c.y),
                                CourtNumber(d.x),CourtNumber(d.y),CourtNumber(point.x),CourtNumber(point.y)));
                            log.WriteLine(string.Join(",",face,slot,plan,after,engine.CrossingsForTest-first,
                                hp-f.Health,otherHP-g.Health,guard-f.GuardMeter,otherGuard-g.GuardMeter,
                                f.StunTicks,g.StunTicks,CourtNumber(-face*f.Velocity.x),CourtNumber(face*g.Velocity.x),
                                engine.HitStopTicks,f.CurrentMove,g.CurrentMove,fx.CourtContactForTest,
                                fx.CourtCrossingForTest,fx.CourtVerticesForTest,CourtNumber(point.x),
                                CourtNumber(point.y),CourtNumber(fx.CourtAgeForTest)));
                            if (plan=="press" || plan=="yield")
                                SaveCourtFrame(h,Path.Combine(dir,$"press_{face}_{slot}_{plan}_{after+6:00}.jpg"),rt,img,false,false);
                        }
                    }
                }

                // Keep each sequence in one round. Only restore starting distance
                // between trials, never the plan or the previous clash result.
                void CaptureBladeReads()
                {
                    using var log = new StreamWriter(Path.Combine(dir,"blade_read.csv"),false);
                    log.WriteLine("side,level,final,pass,t,player,rival,clashes,hp,foeHP,stun,foeStun,move,foeMove,age,foeAge,posture,foePosture,stop,gap");
                    int start = Math.Max(jab.startup,incoming.startup);
                    foreach (int face in new[]{1,-1})
                    foreach (int level in new[]{2,1,0})
                    foreach (int last in new[]{1,0})
                    {
                        Begin(face,1.30f);
                        engine.SetAiDifficultyForTest(level);
                        int repeats = level==1 ? 3 : 2;
                        for (int pass=0;pass<=repeats;pass++)
                        {
                            if (pass>0)
                            {
                                for (int k=0;k<50;k++) Step(default,default);
                                f.Velocity=g.Velocity=Vector3.zero;
                                f.SnapSimPosition(new Vector3(-.65f*face,0f,0f));
                                g.SnapSimPosition(new Vector3(.65f*face,0f,0f));
                                f.ResetBladeSample();
                                g.ResetBladeSample();
                                for (int k=0;k<10;k++) Step(default,default);
                            }
                            int first=engine.CrossingsForTest;
                            bool finish=pass==repeats;
                            for (int t=0;t<=start+(finish ? 30 : 0);t++)
                            {
                                int after=t-start;
                                var p=new FighterInputState {weaponPressed=t==start-jab.startup};
                                var q=new FighterInputState {weaponPressed=t==start-incoming.startup};
                                if (after>=-5 && after<=0)
                                {
                                    // Delay the human change until the very last input.
                                    p.moveX=face*(finish && after==0 ? last : 1);
                                    q=engine.SampleAiInputForTest();
                                }
                                // Both sides ask for exactly the same follow-up.
                                if (after==1) p.weaponPressed=q.weaponPressed=true;
                                Step(p,q);
                                if (after < -5) continue;
                                log.WriteLine(string.Join(",",face,level,last,pass,after,p.moveX*face,-q.moveX*face,
                                    engine.CrossingsForTest-first,f.Health,g.Health,f.StunTicks,g.StunTicks,
                                    f.CurrentMove,g.CurrentMove,f.MoveAge,g.MoveAge,f.GuardMeter,g.GuardMeter,
                                    engine.HitStopTicks,CourtNumber(Mathf.Abs(f.transform.position.x-g.transform.position.x))));
                                if (level==2 && finish)
                                    SaveCourtFrame(h,Path.Combine(dir,$"read_{face}_{last}_{after+5:00}.jpg"),rt,img,false,false);
                            }
                        }
                    }
                    engine.SetAiDifficultyForTest(1);
                }
                void CaptureCrossings()
                {
                    using var lines = new StreamWriter(Path.Combine(dir,"cross_input.csv"),false);
                    lines.WriteLine("side,a,b,t,cross,hp,foeHP,guardCost,foeCost,stun,foeStun,recoil,foeRecoil,stop");
                    foreach (int face in new[]{1,-1})
                    for (int a=-1; a<=1; ++a)
                    for (int b=-1; b<=1; ++b)
                    {
                        Begin(face,1.30f);
                        int first = engine.CrossingsForTest;
                        int start = Math.Max(jab.startup,incoming.startup);
                        int hp = f.Health, foeHP = g.Health;
                        for (int t=0; t<=start+2; ++t)
                        {
                            var attacker=new FighterInputState { weaponPressed=t==start-jab.startup };
                            var opponent=new FighterInputState { weaponPressed=t==start-incoming.startup };
                            if (t>=start-2) { attacker.moveX=face*a; opponent.moveX=-face*b; }
                            int guard=f.GuardMeter, foeGuard=g.GuardMeter;
                            Step(attacker,opponent);
                            if (engine.CrossingsForTest==first && t<start+2) continue;
                            lines.WriteLine(string.Join(",",face,a,b,t,engine.CrossingsForTest-first,
                                hp-f.Health,foeHP-g.Health,guard-f.GuardMeter,foeGuard-g.GuardMeter,
                                f.StunTicks,g.StunTicks,CourtNumber(-face*f.Velocity.x),
                                CourtNumber(face*g.Velocity.x),engine.HitStopTicks));
                            break;
                        }
                    }
                    // Let the clash play out with the normal input buffer and
                    // hit stop. Neither fighter is forced into a recovery pose.
                    // Follow the display skeleton after the same accepted contact.
                    // Keep these separate from the combat event log, which is
                    // compared verbatim across pose revisions.
                    using var links = new StreamWriter(Path.Combine(dir,"cross_pose.csv"),false);
                    links.WriteLine("side,line,plan,t,move,age,face,stop,stun,guard,roll,foreRoll,flex,wrist,upperStep,elbowStep,wristStep,"+
                        "rx,ry,rz,sx,sy,sz,ex,ey,ez,wx,wy,wz,hx,hy,hz,bx,by,bz,tx,ty,tz,headx,heady,headz,viewTipX,viewTipY,bindError,clipSeconds,poseClock,gripOnly");
                    using var choices = new StreamWriter(Path.Combine(dir,"cross_choice.csv"),false);
                    choices.WriteLine("side,me,line,rival,plan,after,clashes,stun,otherStun,stop,move,age,guard,parry,loss,otherLoss,blocks,deflections,gap");
                    foreach (int facing in new[]{1,-1})
                    foreach (int me in new[]{0,1})
                    foreach (int line in new[]{1,0,-1})
                    foreach (string plan in new[]{"wait","press","change","return","brace","last","cover","late"})
                    {
                        Begin(facing,1.30f);
                        var player=me==0 ? f : g;
                        var other=me==0 ? g : f;
                        int sign=me==0 ? facing : -facing;
                        int rival=line==1 ? 0 : line==0 ? -1 : 1;
                        // "late" puts the player on the losing side, with the
                        // longest recovery for each of the three responses.
                        int ownLine=plan=="late" ? rival : line;
                        int otherLine=plan=="late" ? line : rival;
                        int crossingStart=engine.CrossingsForTest;
                        int blockStart=engine.BothBlockSerialForTest, deflectStart=engine.BothDeflectSerialForTest;
                        int initial=player.Health, otherInitial=other.Health;
                        int contact=Math.Max(jab.startup,incoming.startup);
                        Quaternion lastUpper=arm.localRotation,lastElbow=fore.localRotation,lastWrist=hand.localRotation;
                        for(int tick=0;tick<=contact+34;tick++)
                        {
                            int after=tick-contact;
                            var p=new FighterInputState { weaponPressed=tick==contact-jab.startup };
                            var q=new FighterInputState { weaponPressed=tick==contact-incoming.startup };
                            if(after>=-2 && after<=0)
                            {
                                p.moveX=facing*(me==0 ? ownLine : otherLine);
                                q.moveX=-facing*(me==0 ? otherLine : ownLine);
                            }
                            if(after>0)
                            {
                                FighterInputState next=default, answer=default;
                                if (after==1 && plan!="wait")
                                {
                                    if(plan=="return") next.kickPressed=true;
                                    else next.weaponPressed=true;
                                }
                                if ((plan=="change" && after==2) || (plan=="last" && after==7) ||
                                    (plan=="late" && after==4)) next.kickPressed=true;
                                if (plan=="return" && after==5)
                                {
                                    next.moveX=sign;
                                    next.weaponPressed=true;
                                }
                                if (plan=="brace")
                                {
                                    next.guardHeld=after>=3;
                                    answer.weaponPressed=after==1;
                                }
                                if (plan=="cover") answer.guardHeld=true;
                                p=me==0 ? next : answer;
                                q=me==0 ? answer : next;
                            }
                            Step(p,q);
                            // Keep the approach, impact pause and actual blocked reply
                            // around the existing 5..20 comparison, without extra ticks.
                            if(gripOnly && me==0 && line==1 && plan=="brace" && (after<5 || after>20))
                                SaveCourtFrame(h,Path.Combine(dir,$"follow_{facing}_{plan}_{after:00}.jpg"),rt,img,false,false);
                            if(me==0 && after>=0)
                            {
                                f.SampleDisplayBlade(out var heel,out var point);
                                var projected=cam.WorldToViewportPoint(point);
                                steel.Sample(out var baked,out _,out _);
                                links.WriteLine(string.Join(",",facing,ownLine,plan,after,f.CurrentMove,f.MoveAge,
                                    (int)f.Facing,engine.HitStopTicks,f.StunTicks,f.IsGuarding?1:0,
                                    CourtNumber(Twist(arm.localRotation)),CourtNumber(Twist(fore.localRotation)),
                                    CourtNumber(Flex(fore)),CourtNumber(Flex(hand)),
                                    CourtNumber(Quaternion.Angle(lastUpper,arm.localRotation)),
                                    CourtNumber(Quaternion.Angle(lastElbow,fore.localRotation)),
                                    CourtNumber(Quaternion.Angle(lastWrist,hand.localRotation)),
                                    CourtPos(f.transform.position),CourtPos(arm.position),CourtPos(fore.position),
                                    CourtPos(hand.position),CourtPos(grip.position),CourtPos(heel),CourtPos(point),
                                    CourtPos(f.HeadTransform.position),CourtNumber(projected.x),CourtNumber(projected.y),
                                    CourtNumber(Vector3.Distance(baked,point)),CourtNumber(f.SourceSeconds),
                                    CourtNumber(f.PoseClockForTest),gripOnly?1:0));
                                if(line==1 && after>=5 && after<=20 &&
                                    (plan=="press" || plan=="change" || plan=="brace" || plan=="return"))
                                    SaveCourtFrame(h,Path.Combine(dir,$"follow_{facing}_{plan}_{after:00}.jpg"),rt,img,false,false);
                            }
                            lastUpper=arm.localRotation;
                            lastElbow=fore.localRotation;
                            lastWrist=hand.localRotation;
                            if(after<0) continue;
                            choices.WriteLine(string.Join(",",facing,me,ownLine,otherLine,plan,after,
                                engine.CrossingsForTest-crossingStart,player.StunTicks,other.StunTicks,engine.HitStopTicks,
                                player.CurrentMove,player.MoveAge,player.IsGuarding?1:0,player.ParryWindowTicks,
                                initial-player.Health,otherInitial-other.Health,engine.BothBlockSerialForTest-blockStart,
                                engine.BothDeflectSerialForTest-deflectStart,CourtNumber(Mathf.Abs(f.transform.position.x-g.transform.position.x))));
                            if(me==0 && line==1 && (plan=="press" || plan=="change" || plan=="brace") &&
                               (after==0 || after==8 || after==19 || after==29))
                                SaveCourtFrame(h,Path.Combine(dir,$"choice_{facing}_{plan}_{after:00}.jpg"),rt,img,false,false);
                        }
                    }
                }
                // Run the same cut outside reach after the matched bouts, so the
                // unpaused recovery can be compared by move age in both facings.
                if (filmCuts)
                {
                    foreach (int side in new[]{1,-1})
                    {
                        // A four-metre start still lets the advancing cut land on age 18.
                        Begin(side,7f);
                        for (int t=0; t<64; ++t)
                        {
                            FighterInputState input=default;
                            if (t==0) { input.weaponPressed=true; input.moveX=side; }
                            Step(input,default);
                            RecordShoulder(side,"whiff",t,"");
                        }
                    }
                }
                if (filmBrace)
                {
                    foreach (int side in new[]{1,-1})
                    {
                        Begin(side,3.2f);
                        for (int t=0;t<400;t++)
                        {
                            // Full idle cadence, walk/stop, hold and release.
                            Step(new FighterInputState { moveX=t>=240 && t<259 ? side : 0,
                                guardHeld=t>=289 && t<364 },default);
                            string shot="";
                            if (t%30==0 || t==259 || t==263 || t==289 || t==292 || t==364 || t==369 || t==375)
                            {
                                shot=$"shoulder_{side}_{t:D3}.jpg";
                                SaveCourtFrame(h,Path.Combine(dir,shot),rt,img,false,false);
                            }
                            RecordShoulder(side,"stance",t,shot);
                        }
                        shoulderLog.Flush();
                    }
                }
                if (!defenseOnly)
                {
                    // Export the actual Unity packets consumed by native scoring.
                    // Resolve the match via the clock after a real parry and reply.
                    using var trial = new StreamWriter(Path.Combine(dir,$"trial_{hero}.jsonl"),false);
                    void Packet() => trial.WriteLine(JsonUtility.ToJson(engine.LastHudSnapshot));
                    Begin(1,1.30f);
                    engine.SetP1AutoPilot(true);
                    Packet();
                    bool sent=false;
                    for (int t=0;t<100;t++)
                    {
                        FighterInputState p=default,q=default;
                        q.weaponPressed=t==0;
                        if(t==incoming.startup-3)
                        {
                            // Both samples arrive before one simulation tick.
                            engine.PushHostSampleForTest(new FighterInputState { guardHeld=true });
                            engine.PushHostSampleForTest(default);
                        }
                        if(!sent && engine.DeflectsForTest>0 && engine.HitStopTicks==0)
                            sent=p.weaponPressed=true;
                        Step(p,q);
                    }
                    Packet();
                    engine.SetRoundTimerTicks(2);
                    for(int t=0;t<220 && !engine.IsMatchOver;t++) Step(default,default);
                    Packet();
                    var end=engine.LastHudSnapshot;
                    Begin(1,1.30f);
                    Packet();
                    if(!end.matchOver || end.winnerIndex!=0 || end.p1Wins!=1 || end.p1AutoPilotActive ||
                        end.precisionP1!=1 || end.replyHitsP1!=1 || engine.LastHudSnapshot.precisionP1!=0 ||
                        engine.LastHudSnapshot.replyHitsP1!=0 || engine.LastHudSnapshot.matchOver)
                        Debug.LogError($"[Court] {hero} invalid trial result: {end.p1Wins}, {end.precisionP1}, {end.replyHitsP1}");
                    SetTrial(false);
                    using var duel = new StreamWriter(Path.Combine(dir,$"spar_{hero}.csv"),false);
                    duel.WriteLine("side,t,gap,a,b,hp,otherhp,posture,otherposture,blocks,parries,clashes,catch,legacy,room,torso");
                    foreach (int side in new[] { 1, -1 })
                    {
                        Begin(side,3.45f);
                        int oldHp=f.Health+g.Health;
                        int def=engine.DeflectsForTest, crossed=engine.CrossingsForTest, block=engine.BlocksForTest;
                        bool recorded=false;
                        for (int t=0;t<480 && !engine.IsMatchOver;t++)
                        {
                            bool stopped=engine.HitStopTicks>0;
                            var a=stopped ? default(FighterInputState) : engine.SampleCourtLeadForTest();
                            var b=stopped ? default(FighterInputState) : engine.SampleAiInputForTest();
                            Step(a,b);
                            float gap=Mathf.Abs(f.transform.position.x-g.transform.position.x);
                            duel.WriteLine(string.Join(",",side,t,CourtNumber(gap),f.CurrentMove,g.CurrentMove,
                                f.Health,g.Health,f.GuardMeter,g.GuardMeter,engine.BlocksForTest-block,
                                engine.DeflectsForTest-def,engine.CrossingsForTest-crossed,
                                a.shadowPressed||b.shadowPressed ? 1:0,LegacyEffect(f)||LegacyEffect(g)?1:0,
                                CourtNumber((g.DisplayRoomForTest-f.DisplayRoomForTest)*side),
                                CourtNumber((g.ChestTransform.position.x-f.ChestTransform.position.x)*side)));
                            if (!recorded && (f.Health+g.Health<oldHp || engine.DeflectsForTest>def ||
                                engine.BlocksForTest>block || engine.CrossingsForTest>crossed))
                            {
                                SaveCourtFrame(h,Path.Combine(dir,$"spar_{hero}_{side}.jpg"),rt,img,pics==0,png:false);
                                recorded=true;
                            }
                        }
                    }
                }
                if(hero==HeroId.WuYong && !defenseOnly) RecordCollar(h,dir,Begin,Step);
                if(!defenseOnly)
                {
                    // Preserve the diagnostic captures above. Record a second pass with
                    // the stage light, the gameplay lens and no artificial inspection rim.
                    rim.gameObject.SetActive(false);
                    SF4ArenaBootstrap.ApplyTsushimaStageLighting(StageThemeId.Sanctuary,sun,cam);
                    SF4ArenaBootstrap.ConfigureStageShadows(stage.transform);
                    h.HitFeel.SetKeySunLight(sun,sun.intensity);
                    h.HitFeel.ApplyGraphicsTier(2);
                    h.HitFeel.ApplyStageColorGrading(StageThemeId.Sanctuary);
                    SetTrial(false);
                    var hd=new RenderTexture(1280,720,24,RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
                    // Software rendering of the atmospheric pass is much slower
                    // than pose capture. Compact CI keeps its original lighting.
                    // CaptureLook remains the dedicated full-stage review.
                    if (!compact)
                    {
                        sun.shadows=LightShadows.Soft;
                        var atmo=new GameObject("CourtStageAtmosphere").AddComponent<SF4StageAtmosphere>();
                        atmo.transform.SetParent(h.Root.transform,false);
                        atmo.ConfigureForStage(StageThemeId.Sanctuary,assets);
                        atmo.SimulateParticlesForCapture(1.45f);
                        hd.antiAliasing=2;
                    }
                    hd.Create();
                    var rgb=new Texture2D(hd.width,hd.height,TextureFormat.RGB24,false);
                    void Shot(string name,bool warm=false) =>
                        SaveCourtFrame(h,Path.Combine(dir,$"duel_{hero}_{name}.png"),hd,rgb,warm,true);
                    try
                    {
                        Begin(1,3.24f);
                        for(int t=0;t<45;t++) Step(default,default);
                        Shot("stance",true);
                        for(int t=0;t<32;t++) Step(new FighterInputState {guardHeld=true},default);
                        Shot("guard");
                        Begin(1,1.54f);
                        int beforeHit=g.Health;
                        for(int t=0;t<55;t++)
                        {
                            Step(new FighterInputState {weaponPressed=t==0},default);
                            if(g.Health<beforeHit) { Shot("contact");break; }
                        }
                        if (hero==HeroId.WuYong)
                        {
                            foreach (int facing in new[]{1,-1})
                            {
                                string prefix=facing>0?"R_":"L_";
                                Begin(facing,1.62f);
                                for (int tick=0;tick<=37;tick++)
                                {
                                    Step(new FighterInputState {weaponHeldHeavy=tick==0},default);
                                    if (tick==12 || tick==22 || tick==37) Shot(prefix+"heavy_"+tick);
                                }
                                Begin(facing,1.43f);
                                bool second=false,third=false;
                                for (int tick=0;tick<=49;tick++)
                                {
                                    Step(ChainInput(tick,ref second,ref third),default);
                                    if (tick==36 || tick==45 || tick==49) Shot(prefix+"combo_"+tick);
                                }
                                Begin(facing,1.30f);
                                bool replied=false;
                                int initial=engine.DeflectsForTest;
                                int last=h.Vfx.CourtContactCountForTest;
                                for (int tick=0;tick<incoming.startup+60;tick++)
                                {
                                    bool counter=!replied && engine.DeflectsForTest>initial && engine.HitStopTicks==0;
                                    replied|=counter;
                                    Step(new FighterInputState { guardHeld=tick==incoming.startup-3, weaponPressed=counter },
                                         new FighterInputState { weaponPressed=tick==0 });
                                    if (h.Vfx.CourtContactCountForTest<=last) continue;
                                    last=h.Vfx.CourtContactCountForTest;
                                    Shot((facing>0?"R_":"L_")+h.Vfx.CourtContactForTest);
                                }
                            }
                        }
                    }
                    finally
                    {
                        hd.Release();
                        UnityEngine.Object.DestroyImmediate(hd);
                        UnityEngine.Object.DestroyImmediate(rgb);
                    }
                }
            }
            finally
            {
                cam.targetTexture=null;
                stageAsset?.Dispose();
                rt.Release();
                UnityEngine.Object.DestroyImmediate(rt);
                UnityEngine.Object.DestroyImmediate(img);
            }
        }
    }
}
#endif
