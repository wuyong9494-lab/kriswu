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

    static void Main()
    {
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
