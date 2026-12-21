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
        for(int you=0;you<=1000;you+=25)
        for(int them=0;them<=1000;them+=25)
        {
            rhythm.GuardPress();
            rhythm.Deflected(hero,heavy,assisted,you,them,out int gain,out int drain,out int stun,out float speed,out string label);
            int cost=(heavy?260:205)-(assisted?45:0);
            Check(gain>=0 && gain+you<=1000 && drain<=them && drain>=Math.Min(them,cost), "posture bounded");
            Check(stun==(hero==HeroId.WuYong?25:15) && speed>0 && label.Length==2, "hero reaction");
            if (hero==HeroId.LiuQuanwei) Check(drain-Math.Min(cost,them)==gain && gain<=125, "conservation");
            if (hero==HeroId.XuXiao) Check(drain==Math.Min(them,cost+95), "breaker");
            if (hero==HeroId.SunDeng) Check(gain==Math.Min(1000-you,185), "replenish");
            Check(rhythm.GuardPress()==7, "perfect chain");
        }
        Console.WriteLine("PASS {0} checks",count);
    }
}
