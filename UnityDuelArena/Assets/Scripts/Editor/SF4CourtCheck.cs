#if UNITY_EDITOR
using System;
using System.Collections.Generic;
using System.Globalization;
using System.IO;
using UnityEngine;
using UnityEngine.Rendering;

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

        public static void CaptureCourt()
        {
            if (SystemInfo.graphicsDeviceType == GraphicsDeviceType.Null)
                throw new InvalidOperationException("Requires a rendering device.");
            SF4iOSFrameworkBuilder.SetupURPAndMainScene();
            SF4iOSFrameworkBuilder.RunPreflightAssetVerification();
            string assets = Path.GetFullPath("../App/Resources/DuelCharacters");
            string dir = Path.GetFullPath("../build/sf4-screenshots");
            Directory.CreateDirectory(dir);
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

        private static void CaptureCourtHero(HeroId hero,string assets,string dir,StreamWriter csv)
        {
            // A passive second input avoids AI attacks during long grounding tests.
            using var h = new TestHarness(hero, hero == HeroId.XuXiao ? HeroId.SunDeng : HeroId.XuXiao, assets);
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
            CreateDirLight(h.Root.transform,"Rim",Quaternion.Euler(34f,151f,0f),new Color(.61f,.82f,1f),1.75f,false);
            RenderSettings.ambientMode=AmbientMode.Flat;
            RenderSettings.ambientLight=new Color(.45f,.46f,.49f);
            cam.clearFlags=CameraClearFlags.SolidColor;
            cam.backgroundColor=new Color(.09f,.14f,.19f);
            var rt=new RenderTexture(640,360,24,RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
            rt.Create();
            var img=new Texture2D(rt.width,rt.height,TextureFormat.RGB24,false);
            h.Engine.SetLaunchConfigForTest(new MatchLaunchConfig {
                playerHero=hero, opponentHero=g.Hero, glbRootPath=assets, stageTheme=StageThemeId.Sanctuary,
                aiDifficulty=1, courtRules=true, enable20ClashBind=true
            });
            int pics=0;
            void Snapshot(string shot,bool pair=false)
            {
                float cx=pair?(f.transform.position.x+g.transform.position.x)*.5f:f.transform.position.x;
                cam.transform.position=new Vector3(cx,1.16f,-4.40f);
                cam.transform.LookAt(new Vector3(cx,1f,0f));
                cam.fieldOfView=34.8f;
                // No player-loop skinning pass between Camera.Render calls
                // in batch mode. Invalidate the previous GPU skin buffers.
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
                var active=RenderTexture.active;
                cam.targetTexture=rt;if(pics==0)cam.Render();cam.Render();RenderTexture.active=rt;
                img.ReadPixels(new Rect(0,0,rt.width,rt.height),0,0);img.Apply(false);
                File.WriteAllBytes(Path.Combine(dir,shot),img.EncodeToJPG(83));
                cam.targetTexture=null;
                RenderTexture.active=active;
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
            }
            void Begin(int side,float gap,int energy=0)
            {
                h.Engine.TriggerRematch();
                h.PrepareCleanBout(gap*side,energy);
                h.Engine.SetRoundTimerTicks(45*60);
                f.Facing=side;
                g.Facing=-side;
                for(int i=0;i<20;i++) Step(default, default);
            }
            try
            {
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
                        if(snap)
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
                using var match=new StreamWriter(Path.Combine(dir,$"round_{hero}.csv"),false);
                match.WriteLine("hero,side,test,gap,t,move,age,source,seconds,held,cooldown,bind,stun,guard,hp,otherhp,"+
                    "bx,by,bz,tx,ty,tz,obx,oby,obz,otx,oty,otz,shot,face,othermove,otherage,myguard,riposte,dizzy,"+
                    "guardIn,shadowIn,weaponIn,otherIn,deflects,blocks,breaks,crossings,stop,energy");
                var engine=h.Engine;
                var jab=SF4HeroCatalog.FrameData(hero,MoveId.Jab);
                var incoming=SF4HeroCatalog.FrameData(g.Hero,MoveId.Jab);
                foreach (int side in new[]{1,-1})
                {
                    int deflects=0,blocks=0,breaks=0,crossings=0;
                    void StartExchange(float gap,int energy=0)
                    {
                        Begin(side,gap,energy);
                        deflects=engine.DeflectsForTest;
                        blocks=engine.BlocksForTest;
                        breaks=engine.BreaksForTest;
                        crossings=engine.CrossingsForTest;
                    }
                    void Trace(string key,float gap,int tick,FighterInputState p,FighterInputState q,bool photo)
                    {
                        f.SampleCrossing(out var b,out var tip);
                        g.SampleCrossing(out var ob,out var otip);
                        string path=photo?$"match_{hero}_{side}_{key}_{tick}.jpg":"";
                        if(photo)Snapshot(path,q.weaponPressed||g.CurrentMove!=MoveId.None||
                            engine.DeflectsForTest>deflects||engine.CrossingsForTest>crossings);
                        match.WriteLine(string.Join(",",hero,side,key,CourtNumber(gap),tick,f.CurrentMove,f.MoveAge,
                            f.SourceClip,CourtNumber(f.SourceSeconds),f.CatchTicks,f.CatchCooldown,engine.ClashForTest.RemainingBindTicks,
                            g.StunTicks,g.GuardMeter,f.Health,g.Health,CourtPos(b),CourtPos(tip),CourtPos(ob),CourtPos(otip),
                            path,(int)f.Facing,g.CurrentMove,g.MoveAge,f.GuardMeter,f.RiposteWindowTicks,g.DizzyTicks,
                            p.guardHeld?1:0,p.shadowPressed?1:0,p.weaponPressed?1:0,q.weaponPressed?1:0,
                            engine.DeflectsForTest-deflects,engine.BlocksForTest-blocks,engine.BreaksForTest-breaks,
                            engine.CrossingsForTest-crossings,engine.HitStopTicks,f.Energy));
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
                                p.vertical=key=="up"||key=="kickU"||key=="full"?1:key=="down"||key=="kickD"?-1:0;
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
                            Trace(key,gap,t,p,default,contact||miss&&t==10);
                        }
                    }
                    // All contacts originate in normal input. Synchronize the two
                    // startup frames for a clash, never force overlap or a hit.
                    bool photographedCrossing=false;
                    void Exchange(string key,float gap)
                    {
                        StartExchange(gap);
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
                            p.shadowPressed=key=="shadow"&&t==active-6;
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
                    }
                    // The undefended control proves the same attack can actually
                    // hit at this range. Far controls must never deflect or clash.
                    foreach(string key in new[]{"open","tap","shadow","block","reply","break"}) Exchange(key,1.30f);
                    Exchange("shadow",4f);
                    foreach(float gap in new[]{1.30f,1.05f,1.55f,1.80f,2.05f,4f}) Exchange("cross",gap);
                    match.Flush();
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
