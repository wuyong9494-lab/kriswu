using System;
using BladeRift.SF4;
using UnityEngine;

static class BladeClashRouteTests
{
    static int checks;
    static void Check(bool condition, string why)
    {
        checks++;
        if (!condition) throw new InvalidOperationException(why);
    }

    static SF4BladeClashDirector Bind(HeroId a, HeroId b)
    {
        var d = new SF4BladeClashDirector();
        d.ConfigureHeroes(a,b);
        bool hit = d.TryDetectWeaponClashSegments(new Vector3(0,1,-1), new Vector3(0,1,1), true,
            new Vector3(-1,1,0), new Vector3(1,1,0), true, out _);
        Check(hit, "crossing steel did not enter");
        return d;
    }

    static FighterInputState Press(int code) => new FighterInputState {
        weaponPressed = code==1, clashDeflectPressed = code==2, kickPressed = code==3 };
    static int Code(FighterInputState i) => i.weaponPressed ? 1 : i.guardHeld || i.clashDeflectPressed ? 2 : i.kickPressed ? 3 : 0;
    static ClashResolutionResult Beat(SF4BladeClashDirector d, int a, int b, int ag=500, int bg=500, bool spam=false)
    {
        ClashResolutionResult r = default;
        for(int i=0; i<SF4BladeClashDirector.BeatTicks;i++)
        {
            var p1 = i==7 ? Press(a) : spam && i>7 ? Press(1 + (a+i)%3) : default;
            var p2 = i==7 ? Press(b) : default;
            r=d.StepClashBind(p1,p2,ag,bg);
            if (i<11) Check(!r.resolved, "early resolution");
        }
        return r;
    }

    static void Routes()
    {
        int[] first={2,1,3,2}, last={1,3,2,3};
        for(int hero=0;hero<4;hero++)
        for(int foe=0;foe<4;foe++)
        for(int reverse=0;reverse<=1;reverse++)
        for(int extra=0;extra<3;extra++)
        {
            var d=Bind((HeroId)(reverse==0?hero:foe),(HeroId)(reverse==0?foe:hero));
            int a=first[hero],b=last[hero];
            Check(!Beat(d,reverse==0?a:a%3+1,reverse==1?a:a%3+1,500,500,true).resolved,"one beat ended game");
            Check((int)(reverse==0?d.P1FirstWin:d.P2FirstWin)==a,"opening lost");
            Check((int)(reverse==0?d.LastP1Choice:d.LastP2Choice)==a,"late press overwritten");
            d.ConfigureHeroes((HeroId)((hero+1)%4),(HeroId)((hero+1)%4));
            if (extra==1) Beat(d,0,0);
            if (extra==2) Beat(d,reverse==0?0:1,reverse==1?0:1);
            var r=Beat(d,reverse==0?b:0,reverse==1?b:0);
            Check(r.signature && r.resolved && r.winnerIdx==reverse,"missing or stolen skill");
            Check(r.knockbackSpeed>0 && !string.IsNullOrEmpty(r.calloutZh),"missing impact");
            if(hero==0) Check(r.knockbackSpeed==.85f && r.bonusStunTicks==33 && r.postureCostWinner==220,"Wu");
            if(hero==1) Check(r.postureDamageLoser==270 && r.bonusStunTicks==26 && r.postureCostWinner==120,"Xu");
            if(hero==2) Check(r.postureRefundWinner==190 && r.knockbackSpeed==6.6f,"Sun");
            if(hero==3) Check(r.postureDamageLoser==150 && r.postureRefundWinner==150 && r.postureCostWinner==0 && r.knockbackSpeed==.8f,"Liu");
        }
        for(int hero=0;hero<4;hero++)
        for(int a=1;a<=3;a++) for(int b=1;b<=3;b++)
        {
            var d=Bind((HeroId)hero,HeroId.WuYong);
            Beat(d,a,0);
            var r=Beat(d,b,0);
            Check((first[hero]==a && last[hero]==b)==r.signature,"wrong route");
        }
        foreach(int mine in new[]{0,50,500,970,1000})
        foreach(int theirs in new[]{0,50,150,500,1000})
        {
            var d=Bind(HeroId.LiuQuanwei,HeroId.XuXiao);
            Beat(d,2,0,mine,theirs);
            var r=Beat(d,3,0,mine,theirs);
            Check(r.signature && r.postureDamageLoser==Math.Min(150,Math.Min(theirs,1000-mine))
                && r.postureDamageLoser==r.postureRefundWinner,"Liu guard conservation");
        }
        var empty=new SF4BladeClashDirector();
        Check(!empty.TryDetectWeaponClashSegments(Vector3.zero,Vector3.zero,true,Vector3.zero,new Vector3(0,1,0),true,out _),"missing hand accepted");
    }

    static ClashResolutionResult AI(int difficulty,uint seed, int heroA,int heroB,bool swap,bool backwards)
    {
        var d=Bind((HeroId)heroA,(HeroId)heroB);
        int left=0,right=0;
        ClashResolutionResult r=default;
        for(int i=0;i<36;i++) {
            FighterInputState a,b;
            int sign=swap?-1:1;
            if (backwards) {
                b=d.BuildAIClashInput(difficulty,-sign,500,(seed+99991u)^(uint)i,1);
                a=d.BuildAIClashInput(difficulty,sign,500,seed^(uint)i,0);
            } else {
                a=d.BuildAIClashInput(difficulty,sign,500,seed^(uint)i,0);
                b=d.BuildAIClashInput(difficulty,-sign,500,(seed+99991u)^(uint)i,1);
            }
            if(Code(a)!=0) left++;
            if(Code(b)!=0) right++;
            r=d.StepClashBind(a,b,500,500);
            if (d.Phase==0)
            {
                Check(left<=1 && right<=1,"AI duplicated input");
                Check(difficulty==0||left==1 && right==1,"AI missed deadline");
                left=right=0;
            }
            if(r.resolved) break;
        }
        Check(r.resolved,"bind stuck");
        return r;
    }

    static void ContactAndTiming()
    {
        var d=new SF4BladeClashDirector();
        Vector3 horizontalA=new Vector3(-1f,0f,0f), horizontalB=new Vector3(1f,0f,0f);
        Func<bool,float,bool> contact=(swing,y)=>d.TryDetectWeaponClashSegments(horizontalA,horizontalB,true,
            new Vector3(0f,y-.5f,0f),new Vector3(0f,y+.5f,0f),swing,out _);
        Check(d.ReadyForBind && !contact(false,0), "inactive blade");
        Check(!contact(false,2) && !contact(true,-2), "swept idle into new strike");
        Check(contact(true,2) && !d.ReadyForBind, "missed sub-frame contact");
        for (int t=0;t<36;t++) d.StepClashBind(Press(1),default,500,500);
        Check(d.P1Wins==1 && !d.IsClashBindActive, "held input scored twice");
        Check(d.CooldownTicks==90, "cooldown started incorrectly");
        for(int i=1;i<=90;i++)
        {
            Check(!contact(false,0) && d.CooldownTicks==90-i,"cooldown did not tick");
            Check(d.ReadyForBind==(i==90),"intercept readiness disagrees with cooldown");
        }
        Check(contact(true,0),"cooldown did not release");
        for(int t=0;t<12;t++) d.StepClashBind(t==7?Press(3):default,t==0?Press(2):default,500,500);
        Check(d.P1Wins==1,"perfect timing must beat an early counter");
        d.ResetForRound();
        Check(d.ReadyForBind && d.P1FirstWin==ClashChoice.None && d.LastP2Choice==ClashChoice.None,"round retained an old mark");
        Check(contact(true,0),"reset failed");
        Beat(d,1,0,219,500);
        Check(d.P1Wins==0,"exhausted pressure attack");
        for(int a=0;a<4;a++) for(int b=0;b<4;b++)
        {
            d.ResetForRound();
            Check(contact(true,0),"contact failed");
            Beat(d,a,b);
            int winner=a==b?-1:a==0?1:b==0?0:a%3+1==b?0:1;
            Check(d.LastBeatWinner==winner,"incorrect counter or no-input result");
        }
    }

    static void FairAI()
    {
        // Lock the human's command before the AI is ever asked to choose.
        // The two hidden commands cannot influence which command the AI taps.
        for(uint seed=0;seed<120;seed++)
        {
            var x=Bind(HeroId.WuYong,HeroId.XuXiao);
            var y=Bind(HeroId.WuYong,HeroId.XuXiao);
            x.StepClashBind(Press(2),default,500,500);
            y.StepClashBind(Press(3),default,500,500);
            for(int i=1;i<12;i++)
            {
                var ax=x.BuildAIClashInput(2,-1,500,seed);
                var ay=y.BuildAIClashInput(2,-1,500,seed);
                Check(Code(ax)==Code(ay),"AI read a hidden command");
                x.StepClashBind(default,ax,500,500);
                y.StepClashBind(default,ay,500,500);
            }
        }
    }

    public static void Main()
    {
        Routes();
        ContactAndTiming();
        FairAI();
        int total=0, draws=0, skills=0;
        int[] wins=new int[4], specialty=new int[4];
        for(int heroA=0;heroA<4;heroA++)
        for(int heroB=0;heroB<4;heroB++)
        for(int i=0;i<150;i++)
        {
            uint seed=unchecked((uint)((i+123)*17077));
            var a=AI(i%3,seed,heroA,heroB,false,false);
            var b=AI(i%3,seed,heroA,heroB,true,true);
            Check(a.winnerIdx==b.winnerIdx && a.signature==b.signature && a.p1Choice==b.p1Choice && a.p2Choice==b.p2Choice,"orientation/order bias");
            total++;
            if(a.winnerIdx<0) draws++;
            else {
                var hero=a.winnerIdx==0?heroA:heroB;
                wins[hero]++;
                if(a.signature) {skills++;specialty[hero]++;}
            }
        }
        for(int i=0;i<4;i++)
            Check(specialty[i]>0 && wins[i]>0,"unreachable hero");
        Console.WriteLine("PASS {0} checks, {1} mirrored AI pairs, draws {2}, skills {3}, wins [{4}], skills [{5}]",
            checks,total,draws,skills,string.Join(",",wins),string.Join(",",specialty));
    }
}

// Minimal vector shim used only by this headless test executable.
namespace UnityEngine {
 public struct Vector3 {
  public float x,y,z;
  public Vector3(float a,float b,float c){x=a;y=b;z=c;}
  public static Vector3 zero=new Vector3();
  public static Vector3 operator +(Vector3 a,Vector3 b)=>new Vector3(a.x+b.x,a.y+b.y,a.z+b.z);
  public static Vector3 operator -(Vector3 a,Vector3 b)=>new Vector3(a.x-b.x,a.y-b.y,a.z-b.z);
  public static Vector3 operator *(Vector3 a,float f)=>new Vector3(a.x*f,a.y*f,a.z*f);
  public static float Dot(Vector3 a,Vector3 b)=>a.x*b.x+a.y*b.y+a.z*b.z;
  public static float Distance(Vector3 a,Vector3 b)=>(float)Math.Sqrt(Dot(a-b,a-b));
  public static Vector3 Lerp(Vector3 a,Vector3 b,float t)=>a+(b-a)*t;
  public static Vector3 MoveTowards(Vector3 a,Vector3 b,float d)=>Distance(a,b)<=d?b:Lerp(a,b,d/Distance(a,b));
 }
 public static class Mathf {
  public static int Min(int a,int b)=>Math.Min(a,b);
  public static float Clamp01(float v)=>Math.Min(1,Math.Max(0,v));
  public static int Clamp(int x,int a,int b)=>Math.Max(a,Math.Min(x,b));
 }
}
