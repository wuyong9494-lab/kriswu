using System.Collections.Generic;
using UnityEngine;
using UnityEngine.Rendering;

namespace BladeRift.SF4
{
    internal enum CourtTouch { Cut, Blunt, Guard, Deflect, StrongCatch, Crossing, Break, Reply }

    // Store a one-shot light on the specific burst. Separate contacts in a
    // single simulation step must not pick up one another's point or colour.
    internal readonly struct CourtFlash
    {
        readonly SF4StageAtmosphere stage;
        readonly Color tint;
        readonly float peak, duration;
        internal CourtFlash(SF4StageAtmosphere stage, Color tint, float peak, float duration)
        {
            this.stage = stage;
            this.tint = tint;
            this.peak = peak;
            this.duration = duration;
        }
        internal void Present(Vector3 point)
        {
            if (stage != null) stage.PresentCourtLight(point, tint, peak, duration);
        }
    }

    // One renderer per arena. Geometry and colour are driven by the resolved
    // contact; particle motion never consumes combat random numbers.
    internal sealed class SF4CourtSparks
    {
        private struct Burst
        {
            public CourtTouch kind;
            public MoveId reply;
            public Vector3 point;
            public float age, speed, heading, side, edge;
            public Color tint;
            public int count;
            public bool active, steelCut, finishingCut;
            public float sweep;
            public SF4FighterController source, incoming;
            public SF4Collision.Capsule cutZone;
            public CourtCrossing crossing;
            public CourtFlash flash;
        }

        private readonly Burst[] slots = new Burst[4];
        private int next;
        private readonly MeshRenderer renderer;
        internal readonly Material Material;
        internal readonly Mesh Mesh;
        private readonly List<Vector3> vertices = new(640);
        private readonly List<Color> colors = new(640);
        private readonly List<int> indices = new(1536);
#if UNITY_EDITOR
        private bool control;
        internal MoveId LastReply => slots[(next+slots.Length-1)%slots.Length].reply;
        internal float LastSweep => slots[(next+slots.Length-1)%slots.Length].sweep;
        internal bool LastSteelCut => slots[(next+slots.Length-1)%slots.Length].steelCut;
        internal void CompareCut(Camera cam, int mode)
        {
            // 0 live, 1 original, 2 no sparks. Redraw at the same particle age.
            if (mode==2) { renderer.enabled=false; return; }
            control=mode==1;
            Step(0f,cam,false);
        }
        public int Serial { get; private set; }
        public CourtTouch LastKind { get; private set; }
        public Vector3 LastPoint { get; private set; }
        internal CourtCrossing LastCrossing => slots[(next+slots.Length-1)%slots.Length].crossing;
        public SF4Collision.Capsule LastZone => slots[(next+slots.Length-1)%slots.Length].cutZone;
        public int VertexCount => vertices.Count;
        public float LastAge => slots[(next+slots.Length-1)%slots.Length].age;
#endif
        public SF4CourtSparks(Transform parent, Material mat)
        {
            var root = new GameObject("Court_SteelContact");
            root.transform.SetParent(parent, false);
            Mesh = new Mesh { name = "Court_SteelChips" };
            Mesh.MarkDynamic();
            root.AddComponent<MeshFilter>().sharedMesh = Mesh;
            renderer = root.AddComponent<MeshRenderer>();
            renderer.sharedMaterial = Material = mat;
            renderer.shadowCastingMode = ShadowCastingMode.Off;
            renderer.receiveShadows = false;
            renderer.lightProbeUsage = LightProbeUsage.Off;
            renderer.reflectionProbeUsage = ReflectionProbeUsage.Off;
            renderer.enabled = false;
        }

        // The collision sweep may be inside the armour even though the rendered
        // blades meet in front of it. Find their closest projected points and
        // reconstruct the point on the defending weapon at its actual depth.
        internal static Vector3 GuardPoint(Vector3 a, Vector3 b, Vector3 c, Vector3 d, Camera cam)
        {
            Vector3 Project(Vector3 p)
            {
                if (cam == null) return new Vector3(p.x, p.y, 1f);
                Vector3 v = cam.WorldToViewportPoint(p);
                return new Vector3(v.x * cam.aspect, v.y, cam.orthographic ? 1f : v.z);
            }

            Vector3 start = Project(a), end = Project(b);
            Vector3 other = Project(c);
            Vector2 u = end - start, v = Project(d) - other, w = start - other;
            float uu = Vector2.Dot(u, u), vv = Vector2.Dot(v, v);
            if (uu < 1e-8f || start.z <= 0f || end.z <= 0f) return a;
            float uv = Vector2.Dot(u, v), uw = Vector2.Dot(u, w), vw = Vector2.Dot(v, w);
            float det = uu * vv - uv * uv;
            // A boot has no shaft, and nearly parallel edges have no stable
            // intersection. Clamping and reprojecting also covers both cases.
            float s = det > 1e-6f * uu * vv ? Mathf.Clamp01((uv * vw - vv * uw) / det) : 0f;
            float t = vv > 1e-8f ? Mathf.Clamp01((uv * s + vw) / vv) : 0f;
            s = Mathf.Clamp((uv * t - uw) / uu, .045f, .96f);
            float fraction = s * start.z / ((1f - s) * end.z + s * start.z);
            return Vector3.Lerp(a, b, fraction);
        }

        // A sweep can register before the render pose is sampled. Place the
        // glint where the visible blade meets the same struck volume. Never
        // promote a low hit to a torso/head hit or change the collision point.
        internal static Vector3 CutPoint(SF4FighterController attacker, Vector3 hit,
            SF4Collision.Capsule zone, Camera view)
        {
            attacker.SampleDisplayBlade(out var heel, out var tip);
            Vector3 edge = GuardPoint(heel, tip, zone.a, zone.b, view);
            if (view != null && !view.orthographic)
            {
                Vector3 eye = view.transform.position, look = view.transform.forward;
                float depth = Vector3.Dot(edge-eye, look);
                if (depth > .01f)
                    edge = eye + (edge-eye) * (Vector3.Dot(zone.a-eye, look) / depth);
            }
            Vector3 axis = zone.b-zone.a;
            float along = Vector3.Dot(edge-zone.a, axis) / Mathf.Max(.00001f, axis.sqrMagnitude);
            Vector3 center = zone.a + Mathf.Clamp01(along)*axis;
            Vector3 offset = edge-center;
            if (offset.sqrMagnitude > (zone.radius+.32f)*(zone.radius+.32f)) return hit;
            return center + Vector3.ClampMagnitude(offset, zone.radius);
        }

        internal void Emit(CourtTouch kind, Vector3 point, SF4FighterController actor, Vector3 blade,
            bool heavy, bool armored, SF4FighterController incoming, SF4Collision.Capsule cutZone,
            CourtCrossing crossing, MoveId reply, CourtFlash flash = default)
        {
            float side = actor.Facing < 0f ? -1f : 1f;
            // Express the blade in the striker's frame so reversal also reverses
            // the fan and leaves gravity pointing down.
            float edge = blade.x*blade.x + blade.y*blade.y > .0025f
                ? Mathf.Atan2(blade.y, blade.x * side) : .18f;
            float heading = .25f;
            float speed = heavy ? 6.8f : 5.1f;
            int count = heavy ? 14 : 9;
            Color tint;
            switch (kind)
            {
                case CourtTouch.Guard:
                    tint = new Color(.55f, 1.26f, 2.25f);
                    heading = .72f;
                    count = heavy ? 10 : 7;
                    break;
                case CourtTouch.Crossing:
                    tint = new Color(1.14f, 1.78f, 2.25f);
                    heading = 1.5f;
                    count = 14;
                    switch (crossing)
                    {
                        case CourtCrossing.HeavyPress:
                            tint = new Color(3.4f, 1.79f, .45f);
                            speed = 8.4f; heading = -.23f; count = 20;
                            break;
                        case CourtCrossing.Yield:
                            tint = new Color(.48f, 2.04f, 2.2f);
                            speed = 6.6f; heading = 1.04f;
                            break;
                        case CourtCrossing.Press:
                            speed = 6.3f; heading = .32f;
                            break;
                        case CourtCrossing.Hold:
                            speed = 4.5f; heading = .04f; count = 10;
                            break;
                    }
                    break;
                case CourtTouch.Deflect:
                case CourtTouch.StrongCatch:
                    tint = new Color(3.7f, 1.53f, .12f);
                    heading = .78f;
                    speed = 7.6f;
                    count = kind == CourtTouch.StrongCatch ? 22 : 16;
                    break;
                case CourtTouch.Break:
                    tint = new Color(3.5f, .56f, .09f);
                    heading = -.6f;
                    count = 24;
                    speed = 8.1f;
                    break;
                case CourtTouch.Reply:
                    tint = new Color(.44f, 2.26f, 1.56f);
                    heading = .28f;
                    count = 17;
                    break;
                case CourtTouch.Blunt:
                    tint = new Color(1.48f, 1.00f, .53f);
                    count = heavy ? 8 : 5;
                    speed *= .62f;
                    break;
                default:
                    tint = armored ? new Color(2.62f, 1.17f, .36f) : new Color(1.36f, .68f, .29f);
                    if (!armored) count = heavy ? 8 : 5;
                    break;
            }

            slots[next] = new Burst { flash=flash, kind=kind, crossing=crossing, point=point, edge=edge, side=side, active=true,
                speed=speed, heading=heading, tint=tint, count=count,
                reply=reply, sweep=reply==MoveId.None ? 0f : edge-Mathf.PI*.5f,
                // A guard breaking and the subsequent cut are separate
                // contacts. Only the landed sword stroke carries a cut zone.
                finishingCut = kind==CourtTouch.Break && actor.Hero==HeroId.WuYong &&
                    incoming==null && cutZone.radius>0f && actor.CurrentMove==MoveId.Finisher,
                steelCut = kind==CourtTouch.Cut && actor.Hero==HeroId.WuYong && cutZone.radius>0f,
                source = incoming != null || cutZone.radius > 0f ? actor : null, incoming = incoming, cutZone = cutZone };
            next=(next+1)%slots.Length;
#if UNITY_EDITOR
            Serial++;
            LastKind=kind;
            LastPoint=point;
#endif
        }

        internal void Clear()
        {
            System.Array.Clear(slots, 0, slots.Length);
            next=0;
            vertices.Clear();
            renderer.enabled=false;
#if UNITY_EDITOR
            Serial=0;
#endif
        }

        internal void Step(float dt, Camera cam, bool stop)
        {
            vertices.Clear();
            colors.Clear();
            indices.Clear();
            for (int i=0;i<slots.Length;i++)
            {
                ref Burst b=ref slots[i];
                if (!b.active) continue;
                // Track the small spring motion while both blades are locked.
                // Detach before sampling the first free frame of the rebound.
                if ((b.kind==CourtTouch.Crossing || b.kind==CourtTouch.Guard) && b.age>0f && !stop)
                    b.source = b.incoming = null;
                if (b.source != null)
                {
                    bool braced = false;
                    b.source.SampleCrossing(out var a, out var tip);
                    if (b.incoming != null)
                    {
                        b.incoming.SampleCrossing(out var c, out var d);
                        if (b.kind==CourtTouch.Guard && b.incoming.TryGuardPoint(out var bind))
                        {
                            braced = true;
                            b.point = bind;
                        }
                        else b.point = GuardPoint(a, tip, c, d, cam);
                    }
                    else
                        b.point = CutPoint(b.source, b.point, b.cutZone, cam);
                    Vector3 axis = tip-a;
                    b.edge = Mathf.Atan2(axis.y, axis.x*b.side);
                    if (b.steelCut || b.finishingCut || b.reply!=MoveId.None)
                    {
                        var trail=b.source.ActiveBladeTrail;
                        Vector3 motion=trail!=null ? trail.CutTravel(b.point) : Vector3.zero;
                        // Lock once at impact. Very short or edge-on histories
                        // use the downward normal in the striker's own frame.
                        b.sweep=motion.x*motion.x+motion.y*motion.y > .0001f
                            ? Mathf.Atan2(motion.y, motion.x*b.side)
                            : b.edge-Mathf.PI*.5f;
                    }
                    if (!stop || (b.kind!=CourtTouch.Crossing && !braced))
                        b.source = b.incoming = null;
#if UNITY_EDITOR
                    if (i == (next+slots.Length-1)%slots.Length) LastPoint = b.point;
#endif
                }
                b.flash.Present(b.point);
                b.flash = default;
                // Two ticks of expansion, then hold the same pose through hit-stop.
                b.age = stop ? Mathf.Max(b.age, Mathf.Min(2f/60f,b.age+dt)) : b.age+dt;
                if (b.age >= .245f) { b.active=false; continue; }
                Draw(b, cam);
            }
            if (vertices.Count==0)
            {
                if (renderer.enabled) renderer.enabled=false;
                return;
            }
            renderer.enabled=true;
            Mesh.Clear(false);
            Mesh.SetVertices(vertices);
            Mesh.SetColors(colors);
            Mesh.SetTriangles(indices,0,true);
        }

        private void Draw(Burst b, Camera cam)
        {
            // Bring the spark out of the plate along the view ray. A fixed -Z
            // offset would visibly slide it sideways on wide phone screens.
            Vector3 towards = cam != null ? (cam.transform.position-b.point).normalized : Vector3.back;
            Vector3 p = b.point + towards * .58f;
            bool reply=b.reply!=MoveId.None;
#if UNITY_EDITOR
            if (control) reply=false;
#endif
            if (b.finishingCut) { DrawLastCut(b,p); return; }
            if (reply) { DrawReply(b,p); return; }
            float t=b.age;
            float glow=Mathf.Clamp01(1f-t/.116f);
            bool parry=b.kind==CourtTouch.Deflect || b.kind==CourtTouch.StrongCatch;
            bool directed=b.kind==CourtTouch.Crossing && b.crossing!=CourtCrossing.Even;
            bool crossed=parry || b.kind==CourtTouch.Crossing || b.kind==CourtTouch.Break;
            bool blunt=b.kind==CourtTouch.Blunt;
            bool steelCut=b.steelCut;
#if UNITY_EDITOR
            if (control) steelCut=false;
#endif
            Vector3 along=new Vector3(b.side*Mathf.Cos(b.edge),Mathf.Sin(b.edge),0);
            Color white=Color.Lerp(b.tint,new Color(3.5f,3.3f,2.7f),.39f);
            if (glow>0f)
            {
                float reach=blunt ? .085f : (crossed ? .23f : .15f);
                float width=(blunt ? .065f : .031f)*glow;
                Beam(p,along*reach, width,white,glow);
                if (crossed)
                    Beam(p,new Vector3(-along.y,along.x,0)*.165f,.019f*glow,b.tint,glow);
                // Keep the blade centre readable over light armour. Most of
                // the light now travels away from the wrist with the filings.
                Beam(p,Vector3.right*(.15f*glow),.14f*glow,b.tint,(steelCut ? .22f : .39f)*glow);
            }

            if (b.kind==CourtTouch.Deflect && glow>0f)
            {
                // A pair of thin, opposed glints opens across the catch.
                // Holding guard keeps only the short blue contact.
                Vector3 across=new Vector3(-along.y*b.side,along.x*b.side,0f);
                float spread=Mathf.Clamp01(t*24f);
                Stroke(p,across,.13f+.18f*spread,.17f+.27f*spread,.066f*b.side,
                    .014f*glow,white,glow);
            }

            if (steelCut)
            {
                DrawFilings(b,p,t);
                return;
            }
            const float drag=4.8f;
            float loss=Mathf.Exp(-drag*t);
            for (int i=0;i<b.count;i++)
            {
                float u=Mathf.Repeat(.618034f*i+.31f,1f);
                float variation=Mathf.Repeat(.414214f*i+.22f,1f);
                float life=.105f+.132f*variation;
                if (t>=life) continue;
                float alpha=1f-t/life;
                // A draw sheds equal sprays. A winning blade drives the fan
                // along its line with only a few chips ricocheting back.
                float a=b.heading+(u-.5f)*(directed ? 1.36f : crossed ? 2.57f : 1.90f);
                if (i%(crossed && !directed ? 2 : 4)==0) a+=Mathf.PI;
                float v=b.speed*(.48f+.77f*variation);
                Vector3 launch=new Vector3(b.side*Mathf.Cos(a)*v,Mathf.Sin(a)*v,
                    (Mathf.Repeat(i*.293f,1f)-.62f)*2.1f);
                Vector3 chip=p+launch*((1f-loss)/drag)+Vector3.down*(4.905f*t*t);
                if (chip.y<.01f) continue;
                Vector3 velocity=launch*loss+Vector3.down*(9.81f*t);
                Vector3 half=velocity*(blunt ? .004f : .009f);
                Color tint=Color.Lerp(b.tint,white,alpha*.22f);
                Beam(chip, half, (.009f+.006f*variation)*(.5f+.5f*alpha),tint,alpha);
            }
        }

        // The moving glint always passes through the real contact. Bevel the
        // stroke with a bright spine and transparent shoulders. Its bend is
        // mirrored once with the blade, independent of the particle gravity.
        void Stroke(Vector3 p, Vector3 axis, float back, float reach, float bend,
                    float width, Color color, float alpha)
        {
            const int steps=8;
            Vector3 normal=new Vector3(-axis.y,axis.x,0f);
            for (int i=0;i<=steps;i++)
            {
                float u=2f*i/steps-1f;
                float falloff=1f-u*u;
                float distance=u*(u<0f ? back : reach);
                Vector3 mid=p+axis*distance+normal*(bend*u*u);
                Vector3 lip=normal*(falloff*width);
                int n=vertices.Count;
                vertices.Add(mid-lip); vertices.Add(mid); vertices.Add(mid+lip);
                color.a=0f; colors.Add(color);
                color.a=alpha*falloff; colors.Add(color);
                color.a=0f; colors.Add(color);
                if (i==0) continue;
                for(int j=n-3;j<n-1;j++)
                {
                    indices.Add(j); indices.Add(j+1); indices.Add(j+3);
                    indices.Add(j+3); indices.Add(j+1); indices.Add(j+4);
                }
            }
        }

        // Carry one tapered line through the actual strike, then let the
        // fragments fall. The direction is sampled only once at contact.
        void DrawLastCut(Burst b,Vector3 p)
        {
            float t=b.age;
            Vector3 travel=new Vector3(b.side*Mathf.Cos(b.sweep),Mathf.Sin(b.sweep),0f);
            float fade=Mathf.Clamp01(1f-t/.148f);
            if (fade>0f)
            {
                float sweep=Mathf.SmoothStep(0f,1f,t/.108f);
                float tail=Mathf.Lerp(.53f,.08f,sweep);
                float reach=Mathf.Lerp(.15f,.74f,sweep);
                float bend=.056f*b.side;
                Stroke(p,travel,tail,reach,bend,.056f*fade,b.tint,.54f*fade);
                Stroke(p,travel,tail,reach,bend,.018f*fade,new Color(4.6f,3.1f,1.5f),fade);
                Beam(p,new Vector3(b.side*Mathf.Cos(b.edge),Mathf.Sin(b.edge),0f)*.26f,
                    .032f*fade,b.tint,fade);
            }
            DrawFilings(b,p,t);
        }

        // One additive mesh shared with ordinary contacts. A return cut leaves
        // a short bowed slice, the advancing thrust parts into two fine lines,
        // and a low draw scatters filings with one inelastic floor impact.
        void DrawReply(Burst b,Vector3 p)
        {
            bool thrust=b.reply==MoveId.WeaponForward;
            bool low=b.reply==MoveId.WeaponDown;
            float t=b.age;
            float speed=thrust ? 11.8f : low ? 8.2f : 9.6f;
            // Filings follow the measured cut as it meets the plate. A thrust
            // also carries momentum along the advance. On a low draw the arc
            // is tangent to the floor and fragments shed below it.
            float a=thrust ? Mathf.Clamp(b.sweep*.36f,-.33f,.33f) : b.sweep;
            Vector3 axis=new Vector3(b.side*Mathf.Cos(a),Mathf.Sin(a),0f);
            var jade=new Color(.17f,2.36f,1.54f);
            var hot=new Color(3.5f,3.65f,2.62f);
            float fade=1f-Mathf.SmoothStep(0f,1f,t/.121f);
            if(fade>0f)
            {
                float grow=.50f+.50f*Mathf.SmoothStep(0f,1f,t/.055f);
                float width=(thrust ? .026f : .036f)*(.46f+.54f*fade);
                Vector3 origin=p+axis*(.11f*(1f-fade));
                float bend=thrust ? 0f : (low ? -.125f : .215f)*b.side*grow;
                Stroke(origin,axis,.34f*grow,(thrust ? .88f : .61f)*grow,bend,width,jade,fade);
                if(thrust)
                {
                    // Short companion behind the point. Do not draw a second
                    // sword or attach any geometry to the character rig.
                    var offset=new Vector3(-axis.y*b.side,axis.x*b.side,0f);
                    Beam(p-offset*(.055f*grow)+axis*.18f,axis*(.38f*grow),width*.52f,jade,.84f*fade);
                }
                Beam(p,axis*(.24f*grow),width*.68f,hot,fade);
                Beam(p,Vector3.right*(.13f*fade),.094f*fade,jade,.32f*fade);
            }
            int count=thrust ? 10 : low ? 14 : 12;
            const float drag=5.6f;
            float loss=Mathf.Exp(-drag*t), flight=(1f-loss)/drag;
            for (int i=0;i<count;i++)
            {
                float u=Mathf.Repeat(.618034f*i+.31f,1f);
                float variation=Mathf.Repeat(.414214f*i+.22f,1f);
                float life=.115f+.108f*variation;
                if (t>=life) continue;
                bool ricochet=i%4==0;
                float angle=a+(u-.5f)*(thrust ? .65f : low ? 1.22f : 1.66f);
                if(ricochet) angle+=Mathf.PI;
                float v=speed*(.57f+.75f*variation)*(ricochet ? .71f : 1f);
                var launch=new Vector3(b.side*Mathf.Cos(angle)*v,Mathf.Sin(angle)*v,
                    (Mathf.Repeat(i*.293f,1f)-.59f)*1.45f);
                Vector3 chip=p+launch*flight;
                Vector3 velocity=launch*loss;
                // For the low burst integrate the vertical axis as free fall.
                // Solve the exact first floor contact, even at a low frame rate.
                const float gravity=9.81f, floor=.018f;
                if (low)
                {
                    float height=Mathf.Max(0f,p.y-floor), vy=launch.y;
                    float bounce=(vy+Mathf.Sqrt(vy*vy+2f*gravity*height))/gravity;
                    float elapsed=t;
                    if(t>=bounce)
                    {
                        elapsed-=bounce;
                        vy=.32f*(gravity*bounce-vy);
                        height=0f;
                        float since=(Mathf.Exp(-drag*bounce)-loss)/drag;
                        chip-=new Vector3(launch.x,0f,launch.z)*(.37f*since);
                        velocity*=.63f;
                    }
                    chip.y=floor+height+elapsed*(vy-.5f*gravity*elapsed);
                    velocity.y=vy-gravity*elapsed;
                }
                else
                {
                    chip.y-=gravity*(t-flight)/drag;
                    velocity.y-=gravity*flight;
                }
                if(chip.y<floor) continue;
                float f=1f-t/life;
                Color tint=ricochet ? new Color(3.1f,1.36f,.38f) : Color.Lerp(jade,hot,.42f*f*f);
                float tail=Mathf.Min(t,.009f+.008f*variation);
                if(low && velocity.y>0f) tail=Mathf.Min(tail,(chip.y-floor)/velocity.y);
                Beam(chip,velocity*tail,(.007f+.006f*variation)*(.48f+.52f*f),tint,f,.14f);
            }
        }

        // A few chips exit against the cut. The leading point is hot and
        // the tail stretches along the instantaneous velocity, not the blade.
        // Gravity and linear drag use the same analytic solution at any FPS.
        private void DrawFilings(Burst b,Vector3 p,float t)
        {
            const float drag=7.2f;
            float loss=Mathf.Exp(-drag*t);
            float flight=(1f-loss)/drag;
            float drop=9.81f*(t-flight)/drag;
            Color amber=new Color(3.25f,.82f,.12f);
            Color hot=new Color(4.85f,2.38f,.76f);
            for (int i=0;i<b.count;i++)
            {
                float u=Mathf.Repeat(.618034f*i+.31f,1f);
                float variation=Mathf.Repeat(.414214f*i+.22f,1f);
                float life=.088f+.111f*variation;
                if (t>=life) continue;
                bool ricochet=i%3==0;
                float angle=b.sweep+(u-.5f)*1.83f+(ricochet ? Mathf.PI : 0f);
                float speed=b.speed*(1.09f+1.33f*variation)*(ricochet ? .91f : 1f);
                Vector3 v=new Vector3(b.side*Mathf.Cos(angle)*speed,Mathf.Sin(angle)*speed,
                    (Mathf.Repeat(i*.293f,1f)-.62f)*1.7f);
                Vector3 head=p+v*flight+Vector3.down*drop;
                if (head.y<.01f) continue;
                Vector3 velocity=v*loss+Vector3.down*(9.81f*flight);
                float fade=1f-t/life;
                float tail=Mathf.Min(t,.008f+.005f*variation);
                Color tint=Color.Lerp(amber,hot,fade*fade);
                Beam(head,velocity*tail,(.0065f+.0038f*variation)*(.55f+.45f*fade),
                    tint,fade,.19f);
            }
        }

        // Vertex alpha feathers each diamond into a taper at both ends. No
        // procedural texture uploads, per-hit renderers or material instances.
        private void Beam(Vector3 p, Vector3 half, float width, Color color, float alpha, float nose=1f)
        {
            int first=vertices.Count;
            Vector3 cross=new Vector3(-half.y,half.x,0f).normalized*width;
            vertices.Add(p);
            vertices.Add(p-half);
            vertices.Add(p+cross);
            vertices.Add(p+half*nose);
            vertices.Add(p-cross);
            color.a=alpha;
            colors.Add(color);
            color.a=0f;
            for(int i=0;i<4;i++)
            {
                colors.Add(color);
                indices.Add(first);
                indices.Add(first+1+i);
                indices.Add(first+1+(i+1)%4);
            }
        }
    }
}
