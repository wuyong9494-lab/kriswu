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
        a.weaponPressed || a.weaponHeldHeavy || a.kickPressed || a.quickThrowPressed || a.shadowPressed;

    static void MirrorAndReplay(HeroId hero, int level, uint seed)
    {
        SF4CourtOpponent a = default, b = default, rewind = default;
        a.Reset(seed);
        b.Reset(seed);
        var v = new View { hero = hero, level = level, posture = 1000, enemyPosture = 800, catchReady = true };
        for (int i = 0; i < 170; ++i)
        {
            int phase = i % 47;
            v.toward = i < 80 ? 1 : -1;
            v.enemyMove = phase < 31 ? MoveId.Heavy : MoveId.None;
            v.enemyAge = phase;
            v.threat = phase < 24;
            v.missed = phase >= 24 && phase < 31;
            v.heavy = phase < 31;
            v.enemyGuard = phase >= 31;
            v.corner = i >= 65 && i < 75;
            v.gap = i < 15 ? 3.2f : i < 67 ? 1.65f : i < 100 ? .9f : 1.4f;
            if (i == 68) rewind = a;
            var forward = a.Choose(v);
            if (i >= 68) Check(forward.Equals(rewind.Choose(v)), "snapshot replay mismatch");
            v.toward *= -1;
            var reverse = b.Choose(v);
            reverse.moveX *= -1;
            Check(forward.Equals(reverse), "left/right decision bias");
            Check(!forward.ultimatePressed && !forward.modernSpecialPressed &&
                  !forward.impactPressed && !forward.assistHeld, "legacy input");
            Check(!(Attack(forward) && forward.guardHeld), "conflicting attack+guard input");
        }
    }

    static void CheckComboStrings()
    {
        foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
        {
            int maxBurst = 0;
            for (uint seed = 1; seed <= 64; ++seed)
            {
                SF4CourtOpponent plan = default;
                plan.Reset(seed);
                var v = new View
                {
                    hero = hero, level = 2, gap = 1.12f, toward = 1,
                    posture = 1000, enemyPosture = 1000
                };
                int burst = 0;
                for (int t = 0; t < 48; ++t)
                {
                    FighterInputState inp = plan.Choose(v);
                    if (Attack(inp)) burst++;
                }
                if (burst > maxBurst) maxBurst = burst;
            }
            Console.WriteLine("combo {0} maxAttacksIn48t={1}", hero, maxBurst);
            Check(maxBurst >= 3, hero + " did not emit a 3+ hit Sekiro combo string");
        }
    }

    static void CheckBladeReads()
    {
        foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
        for (int line = -1; line <= 1; line++)
        {
            SF4CourtOpponent p = default;
            p.Reset(41);
            int first = p.PlanBlade(hero, 2, 1000);
            int win = line == 1 ? -1 : line + 1;
            p.ObserveCrossing(line);
            int fallback = p.PlanBlade(hero, 1, 1000);
            var rewind = p;
            p.ObserveCrossing(line);
            for (int tick = 0; tick < 22; tick++)
            {
                Check(p.PlanBlade(hero, 2, 1000) == win, "no repeat read or direction drift");
                Check(p.PlanBlade(hero, 1, 1000) == fallback, "normal learned too early");
                Check(p.PlanBlade(hero, 0, 1000) == 0, "learning mode countered");
                Check(p.PlanBlade(hero, 2, 209) == -1, "spent last posture");
            }
            rewind.ObserveCrossing(line);
            Check(rewind.PlanBlade(hero, 2, 1000) == win, "rollback lost line");
            p.ObserveCrossing(line);
            Check(p.PlanBlade(hero, 1, 1000) == win, "normal missed third repeat");
            for (int b = -1; b <= 1; b++)
            {
                if (b == line) continue;
                p.Reset(41);
                Check(p.PlanBlade(hero, 2, 1000) == first, "rematch leaked history");
                foreach (int mark in new[] { line, b, line, b }) p.ObserveCrossing(mark);
                Check(p.PlanBlade(hero, 2, 1000) == win, "missed alternating pattern");
                p.ObserveCrossing(b);
                Check(p.PlanBlade(hero, 2, 1000) == (b == 1 ? -1 : b + 1), "old pattern survived a change");
            }
        }
    }

    static void CheckReplySteering()
    {
        foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
        foreach (int toward in new[] { -1, 1 })
        for (int level = 0; level <= 2; ++level)
        foreach (bool open in new[] { false, true })
        foreach (float gap in new[] { 1.2f, 1.6f, 1.601f, 1.68f })
        for (int guard = 0; guard <= 2; ++guard)
        {
            SF4CourtOpponent plan = default;
            plan.Reset(41);
            var v = new View
            {
                hero = hero, level = level, toward = toward, gap = gap,
                posture = 1000, enemyPosture = 1000, reply = 1, enemyOpen = open,
                enemyGuard = guard != 0, enemyLowGuard = guard == 2
            };
            var expected = new FighterInputState { weaponPressed = true };
            if (hero == HeroId.WuYong && level > 0 && !open)
            {
                if (gap > 1.6f) expected.moveX = toward;
                else if (guard == 1) expected.vertical = -1;
            }
            Check(plan.Choose(v).Equals(expected),
                $"wrong reply {hero} level={level} toward={toward} gap={gap} guard={guard} open={open}");
        }
    }

    static void Main()
    {
        CheckReplySteering();
        CheckBladeReads();
        CheckComboStrings();
        for (int level = 0; level < 3; ++level)
        {
            int guardReads = 0;
            for (uint seed = 1; seed <= 128; ++seed)
            {
                foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
                {
                    if (seed <= 16) MirrorAndReplay(hero, level, seed);
                    SF4CourtOpponent plan = default;
                    plan.Reset(seed);
                    var v = new View
                    {
                        hero = hero, level = level, gap = 1.23f, toward = 1,
                        posture = 1000, enemyPosture = 1000
                    };
                    bool replied = false;
                    for (int age = 0; age < 24; ++age)
                    {
                        v.reply = 24 - age;
                        if (!plan.Choose(v).weaponPressed) continue;
                        Check(age > 0 && age < 24, "instant or late riposte");
                        replied = true;
                        break;
                    }
                    Check(replied, "missed an uncontested riposte");
                }
                SF4CourtOpponent defPlan = default;
                defPlan.Reset(seed);
                var tv = new View
                {
                    hero = HeroId.WuYong, level = level, gap = 1.45f, toward = 1,
                    posture = 900, enemyPosture = 1000, enemyMove = MoveId.Heavy,
                    threat = true, full = true, catchReady = true
                };
                for (int age = 0; age < 32; ++age)
                {
                    tv.enemyAge = age;
                    if (defPlan.Choose(tv).guardHeld) { guardReads++; break; }
                }
            }
            Console.WriteLine("level {0}: {1}/128 guard/deflect reads", level, guardReads);
            Check(guardReads > 0 && guardReads < 128, "guard read degenerate at level " + level);
        }
        Console.WriteLine("PASS {0} opponent checks", checks);
    }
}
