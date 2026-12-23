using System;
using BladeRift.SF4;
using View = BladeRift.SF4.SF4CourtOpponent.View;

// Compile against the actual decision code, without Unity assets or a second AI implementation.
internal static class CourtOpponentTests
{
    static int checks;
    static void Check(bool ok, string message)
    {
        if (!ok) throw new InvalidOperationException(message);
        ++checks;
    }

    static bool Attack(FighterInputState a) =>
        a.weaponPressed || a.weaponHeldHeavy || a.kickPressed || a.quickThrowPressed;

    static void MirrorAndReplay(HeroId hero, int level, uint seed)
    {
        SF4CourtOpponent a=default, b=default, rewind=default;
        a.Reset(seed);
        b.Reset(seed);
        var v = new View { hero=hero, level=level, posture=1000, enemyPosture=800, catchReady=true };
        for (int i=0; i<170; ++i)
        {
            int phase=i%47;
            v.toward = i<80 ? 1 : -1;
            v.enemyMove = phase<31 ? MoveId.Heavy : MoveId.None;
            v.enemyAge = phase;
            v.threat = phase<24;
            v.missed = phase>=24 && phase<31;
            v.heavy = phase<31;
            v.enemyGuard = phase>=31;
            v.corner = i>=65 && i<75;
            v.gap = i<15 ? 3.2f : i<67 ? 1.65f : i<100 ? .9f : 1.4f;
            if (i==68) rewind=a;
            var forward=a.Choose(v);
            if (i>=68) Check(forward.Equals(rewind.Choose(v)), "snapshot replay mismatch");
            v.toward *= -1;
            var reverse=b.Choose(v);
            reverse.moveX *= -1;
            Check(forward.Equals(reverse), "left/right decision bias");
            Check(!forward.ultimatePressed && !forward.modernSpecialPressed &&
                  !forward.impactPressed && !forward.assistHeld, "legacy input");
            Check(!(Attack(forward) && (forward.guardHeld || forward.shadowPressed)), "conflicting input");
        }
    }

    static int ReadTell(int level, uint seed, bool kick, bool low, bool available)
    {
        SF4CourtOpponent plan=default;
        plan.Reset(seed);
        var v = new View {
            hero=HeroId.WuYong, level=level, gap=1.45f, toward=1,
            posture=900, enemyPosture=1000, enemyMove=kick ? MoveId.Kick : MoveId.Heavy,
            threat=true, full=true, catchReady=available, kick=kick, low=low
        };
        int count=0;
        for (int age=0; age<32; ++age)
        {
            v.enemyAge=age;
            if (!plan.Choose(v).shadowPressed) continue;
            ++count;
            Check(available && !kick && !low, "attempted illegal catch");
            Check(age>=15-4*level, "reacted before visible tell");
        }
        Check(count<=1, "retried a failed read in the same swing");
        return count;
    }

    // Compare the first deliberate choice against a passive rival. The count
    // is a style regression check, not a claim about win rates.
    static void CheckSpacing()
    {
        foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
        {
            int back=0, low=0, heavy=0, cut=0, reach=0, close=0;
            for (uint seed=1; seed<=256; ++seed)
            foreach (float gap in new [] { 1.08f, 2.02f })
            {
                SF4CourtOpponent plan=default;
                plan.Reset(seed);
                var v = new View { hero=hero, level=1, gap=gap, toward=1,
                    enemyPosture=1000, posture=1000 };
                FighterInputState a=default;
                for (int t=0;t<=18;++t)
                {
                    a=plan.Choose(v);
                    if (Attack(a) || a.guardHeld || a.moveX!=0) break;
                }
                if (gap>2)
                {
                    if (Attack(a)) ++reach;
                    if (a.moveX>0 && !Attack(a)) ++close;
                }
                else
                {
                    if (a.moveX<0) ++back;
                    if (a.kickPressed && a.vertical<0) ++low;
                    if (a.weaponHeldHeavy) ++heavy;
                    if (a.weaponPressed && a.vertical>0) ++cut;
                }
            }
            Console.WriteLine("{0} back={1} low={2} heavy={3} rising={4} long={5} advance={6}",
                hero, back, low, heavy, cut, reach, close);
            if (hero==HeroId.SunDeng) Check(back>92 && reach>128, "staff stopped playing at range");
            else Check(close==256 && reach==0, "short weapon swung out of reach");
            if (hero==HeroId.LiuQuanwei) Check(low>35 && back==0, "lost close pressure");
            if (hero==HeroId.XuXiao) Check(heavy>32, "lost heavy commitment");
            if (hero==HeroId.WuYong) Check(back>30 && cut>30, "lost bait or rising cut");
        }
    }

    static void CheckBladeReads()
    {
        foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
        for (int line=-1;line<=1;line++)
        {
            SF4CourtOpponent p=default;
            p.Reset(41);
            int first=p.PlanBlade(hero,2,1000);
            int win=line==1 ? -1 : line+1;
            p.ObserveCrossing(line);
            int fallback=p.PlanBlade(hero,1,1000);
            var rewind=p;
            p.ObserveCrossing(line);
            for(int tick=0;tick<22;tick++)
            {
                Check(p.PlanBlade(hero,2,1000)==win,"no repeat read or direction drift");
                Check(p.PlanBlade(hero,1,1000)==fallback,"normal learned too early");
                Check(p.PlanBlade(hero,0,1000)==0,"learning mode countered");
                Check(p.PlanBlade(hero,2,209)==-1,"spent last posture");
            }
            rewind.ObserveCrossing(line);
            Check(rewind.PlanBlade(hero,2,1000)==win,"rollback lost line");
            p.ObserveCrossing(line);
            Check(p.PlanBlade(hero,1,1000)==win,"normal missed third repeat");
            // The second half of a deliberate bait can beat the committed answer.
            int change=win==1?-1:win+1;
            Check(change!=line && change!=win,"no opening for change");
            for(int b=-1;b<=1;b++)
            {
                if(b==line) continue;
                p.Reset(41);
                Check(p.PlanBlade(hero,2,1000)==first,"rematch leaked history");
                foreach(int mark in new[]{line,b,line,b}) p.ObserveCrossing(mark);
                Check(p.PlanBlade(hero,2,1000)==win,"missed alternating pattern");
                p.ObserveCrossing(b);
                Check(p.PlanBlade(hero,2,1000)==(b==1?-1:b+1),"old pattern survived a change");
            }
        }
    }

    static void CheckReplySteering()
    {
        // Use the last eligible tick to isolate the choice from reaction
        // timing. The full countdown below still checks the delay.
        foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
        foreach (int toward in new[] { -1, 1 })
        for (int level=0; level<=2; ++level)
        foreach (bool open in new[] { false, true })
        foreach (float gap in new[] { 1.2f, 1.6f, 1.601f, 1.68f })
        for (int guard=0; guard<=2; ++guard)
        {
            SF4CourtOpponent plan=default;
            plan.Reset(41);
            var v = new View { hero=hero, level=level, toward=toward, gap=gap,
                posture=1000, enemyPosture=1000, reply=1, enemyOpen=open,
                enemyGuard=guard!=0, enemyLowGuard=guard==2 };
            var expected = new FighterInputState { weaponPressed=true };
            if (hero==HeroId.WuYong && level>0 && !open)
            {
                if (gap>1.6f) expected.moveX=toward;
                else if (guard==1) expected.vertical=-1;
            }
            Check(plan.Choose(v).Equals(expected),
                $"wrong reply {hero} level={level} toward={toward} gap={gap} guard={guard} open={open}");
        }
    }

    static void Main()
    {
        CheckReplySteering();
        CheckBladeReads();
        CheckSpacing();
        int prev=-1;
        for (int level=0;level<3;++level)
        {
            int catches=0;
            for (uint seed=1;seed<=256;++seed)
            {
                catches+=ReadTell(level,seed,false,false,true);
                ReadTell(level,seed,true,false,true);
                ReadTell(level,seed,false,true,true);
                ReadTell(level,seed,false,false,false);
                foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
                {
                    if (seed<=16) MirrorAndReplay(hero,level,seed);
                    SF4CourtOpponent plan=default;
                    plan.Reset(seed);
                    var v=new View { hero=hero, level=level, gap=1.23f, toward=1,
                        posture=1000, enemyPosture=1000 };
                    bool replied=false;
                    for (int age=0; age<24; ++age)
                    {
                        v.reply=24-age;
                        if (!plan.Choose(v).weaponPressed) continue;
                        Check(age>0 && age<24,"instant or late riposte");
                        replied=true;
                        break;
                    }
                    Check(replied,"missed an uncontested riposte");
                }
            }
            Console.WriteLine("level {0}: {1}/256 eligible assisted catches",level,catches);
            Check(catches>prev && catches<256,"difficulty or perfect-read bias");
            prev=catches;
        }
        Console.WriteLine("PASS {0} opponent checks",checks);
    }
}
