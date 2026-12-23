using System;
using BladeRift.SF4;

internal static class CourtTempoTests
{
    static int count;
    static void Check(bool ok, string name)
    {
        if (!ok) throw new InvalidOperationException(name);
        ++count;
    }

    static void CheckAnswers()
    {
        foreach (int facing in new[] { -1, 1 })
        for (int x = -1; x <= 1; ++x)
        for (int y = -1; y <= 1; ++y)
        {
            // Down wins on both diagonals. Walking back and up-forward
            // retain the short rising cut, even on the mirrored side.
            MoveId wu = y < 0 ? MoveId.WeaponDown :
                y == 0 && x == facing ? MoveId.WeaponForward : MoveId.WeaponUp;
            string at = $" facing={facing} input=({x},{y})";
            Check(SF4CourtTempo.Answer(HeroId.WuYong,false,x,y,facing)==wu, "wrong Wu reply" + at);
            Check(SF4CourtTempo.Answer(HeroId.XuXiao,false,x,y,facing)==MoveId.Heavy, "Xu reply changed" + at);
            Check(SF4CourtTempo.Answer(HeroId.SunDeng,false,x,y,facing)==MoveId.WeaponForward, "Sun reply changed" + at);
            Check(SF4CourtTempo.Answer(HeroId.LiuQuanwei,false,x,y,facing)==MoveId.Cross, "Liu reply changed" + at);
            foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
                Check(SF4CourtTempo.Answer(hero,true,x,y,facing)==MoveId.Finisher,
                    "posture break lost priority for " + hero + at);
        }
    }

    static void Main()
    {
        CheckAnswers();
        foreach (var light in new[]{MoveId.Jab,MoveId.Cross,MoveId.Heavy,MoveId.Finisher})
        foreach (bool ground in new[]{false,true})
        foreach (int posture in new[]{85,120,121,1000})
        for (int a=-1;a<=1;a++)
        for (int b=-1;b<=1;b++)
        {
            var result = SF4CourtTempo.ReadCrossing(a,b,MoveId.Heavy,light,posture,1000,ground,out int winner);
            var reverse = SF4CourtTempo.ReadCrossing(b,a,light,MoveId.Heavy,1000,posture,ground,out int other);
            Check(reverse==result && (winner<0 ? other<0 : other==1-winner), "both slots");
            bool commit = ground && a==1 && b==1 && posture>120 && (light==MoveId.Jab || light==MoveId.Cross);
            Check(commit==(result==CourtCrossing.HeavyPress),"heavy gate");
            SF4CourtTempo.ResolveSide(a,b,result,winner==0,out int cost,out int wait,out float kick);
            SF4CourtTempo.ResolveSide(b,a,result,winner==1,out int rivalCost,out int rivalWait,out float rivalKick);
            Check(winner==(wait==rivalWait ? -1 : wait<rivalWait ? 0 : 1),"initiative");
            if (commit)
            {
                Check(cost==120 && rivalCost==72 && wait==4 && rivalWait==10 &&
                    kick==.55f && rivalKick==2.35f && cost<posture,"pay for heavy pressure");
            }
            else
            {
                SF4CourtTempo.Crossing(a,b,out int oldCost,out int oldWait,out float oldKick);
                Check(cost==oldCost && wait==oldWait && kick==oldKick,"base rules");
                if (a==1 && b==-1) Check(result==CourtCrossing.Yield && winner==1,"yield beats heavy");
            }
        }
        SF4CourtTempo rhythm = default;
        Check(rhythm.GuardPress()==7, "fresh tap");
        Check(rhythm.GuardPress()==5 && rhythm.GuardPress()==3 && rhythm.GuardPress()==3, "mash penalty");
        for(int i=0;i<24;++i) rhythm.Tick();
        Check(rhythm.GuardPress()==7, "reset");
        rhythm.Pressure();
        for (int i=0;i<42;++i)
        {
            Check(rhythm.Restore(1000,1000,true,false)==0, "pressure");
            rhythm.Tick();
        }
        for(int hp=1;hp<=1000;++hp)
        {
            int braced=rhythm.Restore(hp,1000,true,false);
            Check(braced==2*rhythm.Restore(hp,1000,false,false), "block recovers faster");
            Check(rhythm.Restore(hp,1000,false,true)==0, "advance");
            Check(braced== (hp>=700 ? 6 : hp>=350 ? 4 : 2), "vitality");
        }
        foreach(HeroId hero in new[]{HeroId.WuYong,HeroId.XuXiao,HeroId.SunDeng,HeroId.LiuQuanwei})
        foreach(bool heavy in new[]{true,false})
        foreach(bool assisted in new[]{true,false})
        foreach(bool strong in new[]{true,false})
        for(int you=0;you<=1000;you+=25)
        for(int them=0;them<=1000;them+=25)
        {
            rhythm.GuardPress();
            if (strong && !assisted) continue;
            rhythm.Deflected(hero,heavy,assisted,strong,you,them,out int gain,out int drain,out int stun,out float speed,out string label);
            int cost=(heavy?270:220)-(assisted?55:0)+(strong?100:0);
            Check(gain>=0 && gain+you<=1000 && drain==Math.Min(them,cost), "posture bounded");
            Check(stun==(hero==HeroId.WuYong?19:hero==HeroId.LiuQuanwei?14:16)
                && speed>0 && label.Length==2, "hero reaction");
            int taken=SF4CourtTempo.TakePosture(you,them);
            Check(taken>=0 && you+taken<=1000 && taken<=130 && taken<=Math.Max(0,them-1),"posture transfer");
            if (hero==HeroId.SunDeng) Check(SF4CourtTempo.ReplyPower(hero,1.7f)>SF4CourtTempo.ReplyPower(hero,.75f),"staff tip");
            Check(rhythm.GuardPress()==7, "perfect chain");
        }
        Console.WriteLine("PASS {0} checks",count);
    }
}
