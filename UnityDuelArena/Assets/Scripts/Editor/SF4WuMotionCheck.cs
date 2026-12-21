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
        // Run after the combat engine's full fixed tick, including its visual,
        // inertia, recoil, hit-stop, grounding and secondary animation layers.
        public static void CaptureWuBouts() => RecordWuBouts(false);

        private static void RecordWuBouts(bool compact)
        {
            if (SystemInfo.graphicsDeviceType == GraphicsDeviceType.Null)
                throw new InvalidOperationException("Requires the rendering device.");
            if (!compact)
            {
                SF4iOSFrameworkBuilder.SetupURPAndMainScene();
                SF4iOSFrameworkBuilder.RunPreflightAssetVerification();
            }
            string assets = Path.GetFullPath("../App/Resources/DuelCharacters");
            string dir = Path.GetFullPath("../build/sf4-screenshots");
            Directory.CreateDirectory(dir);
            using var h = new TestHarness(HeroId.WuYong, HeroId.XuXiao, assets);
            var f = h.P1;
            var g = h.P2;
            var nodes = new Dictionary<string, Transform>();
            foreach (var bone in f.GetComponentsInChildren<Transform>(true))
                nodes[bone.name] = bone;
            Transform V(string s) => nodes["WuView_"+s];
            var arm=V("arm_r"); var fore=V("forearm_r"); var hand=V("hand_r"); var weapon=V("weapon_r");
            var la=V("arm_l"); var lf=V("forearm_l"); var lw=V("hand_l");
            if (weapon.parent != hand || hand.parent != fore || fore.parent != arm)
                throw new InvalidDataException("Wrong Wu view rig");
            // Audit the actual skin, including the odachi child and its inverse bind.
            SkinnedMeshRenderer steel=null;
            foreach (var sk in f.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                if (sk.sharedMesh != null && sk.sharedMesh.vertexCount==1611 &&
                    (sk.name.IndexOf("Shogun",StringComparison.OrdinalIgnoreCase)>=0 || sk.sharedMesh.name.IndexOf("Shogun",StringComparison.OrdinalIgnoreCase)>=0)) steel=sk;
            if (steel==null) throw new InvalidDataException("Wu odachi skin missing");
            Debug.Log($"[WuMotion] Skin {steel.name} {steel.rootBone?.name} scale={steel.transform.lossyScale} root={steel.rootBone?.lossyScale} joints={steel.bones[43].name}");
            var baked=new Mesh();
            var positions=new List<Vector3>(1611);
            var cam=h.Cam;
            var sun=CreateDirLight(h.Root.transform,"Key",Quaternion.Euler(36f,-27f,0f),new Color(1f,.91f,.83f),1.5f,false);
            cam.allowHDR=true;
            cam.nearClipPlane=.12f;
            cam.farClipPlane=180f;
            SF4ArenaBootstrap.ApplyTsushimaStageLighting(StageThemeId.Sanctuary,sun,cam);
            var stage = new GameObject("WuMotionStage");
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
            var rt=new RenderTexture(768,432,24,RenderTextureFormat.ARGB32,RenderTextureReadWrite.sRGB);
            rt.Create();
            var img=new Texture2D(rt.width,rt.height,TextureFormat.RGB24,false);
            var csv=new System.Text.StringBuilder();
            csv.AppendLine("case,side,t,face,move,age,start,active,charge,stop,hit,damage,stun,down,guard,roll,foreRoll,wristRoll,flex,wrist,leftRoll,leftFlex,leftWrist,sx,sy,sz,ex,ey,ez,wx,wy,wz,tx,ty,tz,bx,by,bz,cx,cy,cz,nx,ny,nz,hx,hy,hz,rx,ry,rz,arx,ary,arz,arw,frx,fry,frz,frw,wrx,wry,wrz,wrw,ownHp,riposte,bindError,edgeError,shot");
            string F(float x)=>x.ToString("F6",CultureInfo.InvariantCulture);
            string Pos(Vector3 x)=>F(x.x)+","+F(x.y)+","+F(x.z);
            string Rot(Transform x){var q=x.localRotation;return F(q.x)+","+F(q.y)+","+F(q.z)+","+F(q.w);}
            float Roll(Transform x){var q=x.localRotation;return Mathf.DeltaAngle(0f,2f*Mathf.Atan2(q.y,q.w)*Mathf.Rad2Deg);}
            float Flex(Transform x)=>Vector3.Angle(Vector3.up, x.localRotation*Vector3.up);
            string[] cases={"idle","walk","back","guard","crouch","jump","dashF","dashB","rollF","rollB",
                "combo","heavy","charge","chargeCancel","forward","up","down","reverse",
                "kick","kickF","kickB","kickU","kickD","throwF","throwB","ranged","fierce","despot","ultimate",
                "hit","knockdown","wake","chargeHit","block","parry","turn","victory",
                "riposte","impact","charge2","jumpAtk","hitLow","hitHigh","juggle","defeat","revive","fierceMiss","ultimateMiss","runIn"};
            int pics=0;
            try
            {
                foreach (string tag in cases)
                foreach (int side in new[]{1,-1})
                {
                    bool close=tag=="hitHigh"||tag.StartsWith("throw")||tag.StartsWith("kick")||tag=="wake";
                    float sep=tag.EndsWith("Miss")?6.4f:tag=="riposte"?1.33f:tag=="runIn"?2.15f:close?1.14f:tag=="ultimate"?1.65f:tag=="fierce"?1.55f:tag=="ranged"?2.35f:tag=="turn"?1.1f:
                        tag=="walk"||tag.StartsWith("dash")||tag.StartsWith("roll")||tag=="chargeCancel"?2.4f:1.43f;
                    h.Engine.TriggerRematch();
                    h.PrepareCleanBout(sep*side,tag.StartsWith("ultimate")?100:tag.StartsWith("fierce")||tag=="despot"||tag=="parry"?60:0,0);
                    h.Engine.SetRoundTimerTicks(45*60);
                    f.Facing=side;g.Facing=-side;
                    for(int i=0;i<20;i++) h.Engine.StepDeterministicFixedTick(default,default);
                    if(tag=="wake") f.KnockdownInitialTicks=f.KnockdownTicks=21;
                    if(tag=="victory"){g.HasUsedDarkIncarnation=true; g.Health=1;}
                    if(tag=="revive"||tag=="defeat"){f.HasUsedShogunRevive=tag=="defeat"; f.Health=1;}
                    int duration=tag=="idle"?135:tag=="combo"?190:tag.StartsWith("ultimate")||tag=="victory"||tag=="defeat"||tag=="revive"?215:
                        tag.StartsWith("throw")||tag=="charge"||tag=="forward"||tag=="knockdown"?155:105;
                    bool second=false,third=false;
                    var seen=new HashSet<MoveId>();
                    int lastShot=-20;int prevHealth=g.Health;
                    for(int tick=0;tick<duration;tick++)
                    {
                        FighterInputState p=default, o=default;
                        bool first=tick==0;
                        switch(tag)
                        {
                            case "walk":case "back": p.moveX=tick<20?(tag=="walk"?side:-side):0;break;
                            case "guard":p.guardHeld=tick<32;break;
                            case "block":p.guardHeld=tick<45;o.weaponPressed=tick==4;break;
                            case "crouch":p.vertical=tick<30?-1:0;break;
                            case "jump":p.vertical=tick<2?1:0;break;
                            case "dashF":case "dashB":if(first||tick==4)p.moveX=tag=="dashF"?side:-side;break;
                            case "rollF":case "rollB":if(tick<3){p.vertical=-1;p.moveX=tag=="rollF"?side:-side;}break;
                            case "combo":
                                p.weaponPressed=first;
                                if(f.CurrentMove==MoveId.Jab&&f.MoveAge==14&&!second){second=true;p.weaponPressed=true;}
                                if(f.CurrentMove==MoveId.Cross&&f.MoveAge==16&&!third){third=true;p.weaponPressed=true;}
                                break;
                            case "heavy":case "charge":case "chargeCancel":case "chargeHit":
                                p.weaponHeldHeavy=first;p.weaponHeld=tag!="heavy"&&tick<43;
                                if(tag=="chargeCancel"&&(tick==20||tick==24))p.moveX=-side;
                                if(tag=="chargeHit")o.weaponPressed=tick==5;
                                break;
                            case "forward": case "reverse":case "up":case "down":case "throwF":case "throwB":case "turn":
                                if(first){p.weaponPressed=true;p.moveX=tag=="throwF"||tag=="forward"?side:tag=="throwB"||tag=="turn"||tag=="reverse"?-side:0;p.vertical=tag=="up"?1:tag=="down"?-1:0;}break;
                            case "kick":case "kickF":case "kickB":case "kickU":case "kickD":case "wake":
                                if(first){p.kickPressed=true;p.moveX=tag=="kickF"?side:tag=="kickB"?-side:0;p.vertical=tag=="kickU"?1:tag=="kickD"?-1:0;}break;
                            case "ranged":p.rangedPressed=first;break;
                            case "fierce":case "despot":case "ultimate":case "parry":
                                if(first){p.shadowPressed=true;p.moveX=tag=="fierce"?side:0;p.vertical=tag=="ultimate"?1:tag=="fierce"?0:-1;}
                                if(tag=="parry")o.weaponPressed=first;
                                break;
                            case "hit":case "knockdown":p.moveX=tick<18?side:0;o.weaponPressed=first&&tag=="hit";o.weaponHeldHeavy=first&&tag=="knockdown";break;
                            case "victory":p.weaponPressed=first;break;
                            case "defeat":case "revive":o.weaponPressed=first;break;
                            case "riposte":
                                o.weaponPressed=first;
                                if(tick>=10&&tick<=15){p.guardHeld=true;p.moveX=side;}
                                if(f.RiposteWindowTicks>0&&h.Engine.HitStopTicks==0)p.weaponPressed=true;
                                break;
                            case "impact":p.impactPressed=first;break;
                            case "charge2":p.weaponHeldHeavy=first;p.weaponHeld=tick<20;break;
                            case "jumpAtk":p.vertical=tick<2?1:0;p.weaponPressed=tick==12;break;
                            case "hitHigh":o.kickPressed=first;o.vertical=first?1:0;p.moveX=tick<16?side:0;break;
                            case "hitLow":case "juggle":
                                o.weaponPressed=first;o.vertical=first?(tag=="juggle"?1:-1):0;p.moveX=tick<16?side:0;break;
                            case "ultimateMiss":case "fierceMiss":
                                if(first){p.shadowPressed=true;p.moveX=tag=="fierceMiss"?side:0;p.vertical=tag=="ultimateMiss"?1:0;}break;
                            case "runIn":p.moveX=tick<12?side:0;p.weaponPressed=tick==13;break;
                        }
                        // The deterministic entry skips the presentation clock.
                        // Drain its cinematic holds exactly as StepFrame does before
                        // advancing another combat tick. Never advance combat in a freeze.
                        for (int wall=0;wall<120;wall++)
                        {
                            h.HitFeel.Step(1f/60f, f.transform.position, f.Facing, f.Hero,
                                g.transform.position,g.Facing,g.Hero,SF4HeroCatalog.IsShadowMove(f.CurrentMove),
                                hitStopActive:h.Engine.HitStopTicks>0);
                            if (!h.HitFeel.IsTimeFrozen) break;
                        }
                        h.Engine.StepDeterministicFixedTick(p,o);
                        int hpLoss=prevHealth-g.Health;prevHealth=g.Health;
                        var id=f.CurrentMove;seen.Add(id);
                        var fd=SF4HeroCatalog.FrameData(HeroId.WuYong,id,false,f.MoveChargeTicks);
                        f.SampleDisplayBlade(out var b,out var tip);
                        Vector3 cut=weapon.TransformPoint(new Vector3(-.04511851f,-.00332889f,-1.01113571f));
                        Vector3 back=weapon.TransformPoint(new Vector3(-.09945057f,-.00793788f,-1.00016011f));
                        steel.BakeMesh(baked,false);
                        baked.GetVertices(positions);
                        // BakeMesh(false) leaves the model scale in the result.
                        // Convert with a rigid frame to avoid applying scale twice.
                        Vector3 Vertex(int index)=>steel.transform.position + steel.transform.rotation*positions[index];
                        Vector3 meshTip=Vertex(1126), meshCut=Vertex(1232), meshBack=Vertex(1143);
                        float bindError=Vector3.Distance(tip,meshTip);
                        float edgeError=Vector3.Distance(cut,meshCut);
                        tip=meshTip;cut=meshCut;back=meshBack;
                        Vector3 edge=(cut-back).normalized;
                        string shot="";
                        bool atImpact=id!=MoveId.None&&f.MoveAge==fd.startup&&h.Engine.HitStopTicks==0;
                        bool transition=(tag=="ultimate"&&tick>=51&&tick<=56)||
                            (tag=="knockdown"&&tick>=74&&tick<=80)||(tag=="block"&&tick>=46&&tick<=51)||
                            (tag=="jumpAtk"&&tick>=40&&tick<=44)||(tag=="wake"&&tick>=45&&tick<=50);
                        if(compact ? (tick==24 || hpLoss>0) : transition||(tag=="idle"&&tick%6==0)||(tick==50&&(tag=="wake"||tag=="kickU"||tag=="kickD"||tag=="knockdown"))||tick==4||tick==24||tick==duration-1||hpLoss>0||
                            (tick-lastShot>=6&&(atImpact||tick==13||tick==41||tick==62||tick==82||
                            ((tag=="charge"||tag=="combo"||tag=="ultimate"||tag=="heavy")&&tick<118))))
                        {
                            shot=tag+"_"+(side==1?"R":"L")+"_"+tick.ToString("000")+".jpg";
                            var mid=(f.transform.position+g.transform.position)*.5f;
                            float cx=Mathf.Clamp(mid.x,f.transform.position.x-.68f,f.transform.position.x+.68f);
                            float cy=1.20f+Mathf.Max(0f,f.transform.position.y-.45f)*.68f;
                            float depth=Mathf.Max(5.95f, Mathf.Abs(tip.x-cx)*2.10f, (tip.y-cy+.14f)*3.4f);
                            cam.transform.position=new Vector3(cx,cy+.24f,-depth);
                            cam.transform.LookAt(new Vector3(cx,cy,0f));cam.fieldOfView=34.8f;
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
                            if ((tag=="charge" && (tick==24||tick==60)) || (tag=="idle" && tick==24) || (tag=="ultimate" && tick==46))
                            {
                                var list=new List<(SkinnedMeshRenderer r,Mesh m,GameObject go)>();
                                foreach (var sk in f.GetComponentsInChildren<SkinnedMeshRenderer>(true))
                                {
                                    if (!sk.enabled||!sk.gameObject.activeInHierarchy||sk.sharedMesh==null) continue;
                                    var copy=new Mesh(); sk.BakeMesh(copy,false);
                                    var go=new GameObject("SkinReadback");
                                    go.transform.SetPositionAndRotation(sk.transform.position,sk.transform.rotation);
                                    go.AddComponent<MeshFilter>().sharedMesh=copy;
                                    go.AddComponent<MeshRenderer>().sharedMaterials=sk.sharedMaterials;
                                    sk.enabled=false;
                                    list.Add((sk,copy,go));
                                }
                                cam.Render();RenderTexture.active=rt;
                                img.ReadPixels(new Rect(0,0,rt.width,rt.height),0,0);img.Apply(false);
                                File.WriteAllBytes(Path.Combine(dir,"readback_"+shot),img.EncodeToJPG(90));
                                foreach (var tmp in list)
                                {
                                    tmp.r.enabled=true;
                                    UnityEngine.Object.DestroyImmediate(tmp.go);
                                    UnityEngine.Object.DestroyImmediate(tmp.m);
                                }
                            }
                            cam.targetTexture=null;RenderTexture.active=active;lastShot=tick;pics++;
                        }
                        csv.AppendLine(string.Join(",",tag,side,tick,F(f.Facing),id,f.MoveAge,fd.startup,fd.active,f.IaidoChargeTicks,h.Engine.HitStopTicks,
                            f.MoveHitsLanded,hpLoss,f.StunTicks,f.KnockdownTicks,f.IsGuarding?1:0,F(Roll(arm)),F(Roll(fore)),F(Roll(hand)),F(Flex(fore)),F(Flex(hand)),
                            F(Roll(la)),F(Flex(lf)),F(Flex(lw)),Pos(arm.position),Pos(fore.position),Pos(hand.position),Pos(tip),Pos(b),Pos(cut),Pos(edge),Pos(nodes["head"].position),Pos(f.transform.position),Rot(arm),Rot(fore),Rot(hand),f.Health,f.RiposteWindowTicks,F(bindError),F(edgeError),shot));
                    }
                    Debug.Log($"[WuMotion] {tag}/{side} {string.Join(" ",seen)} HP {f.Health}/{g.Health} shots {pics}");
                }
            }
            finally
            {
                File.WriteAllText(Path.Combine(dir,"samples.csv"),csv.ToString());
                stageAsset?.Dispose(); UnityEngine.Object.DestroyImmediate(baked);
                rt.Release(); UnityEngine.Object.DestroyImmediate(rt);UnityEngine.Object.DestroyImmediate(img);
            }
        }
    }
}
#endif
