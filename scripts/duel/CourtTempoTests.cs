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
            MoveId wu = y < 0 ? MoveId.WeaponDown :
                y == 0 && x == facing ? MoveId.WeaponForward : MoveId.WeaponUp;
            string at = $" facing={facing} input=({x},{y})";
            Check(SF4CourtTempo.Answer(HeroId.WuYong, false, x, y, facing) == wu, "wrong Wu reply" + at);
            Check(SF4CourtTempo.Answer(HeroId.XuXiao, false, x, y, facing) == MoveId.Heavy, "Xu reply changed" + at);
            Check(SF4CourtTempo.Answer(HeroId.SunDeng, false, x, y, facing) == MoveId.WeaponForward, "Sun reply changed" + at);
            Check(SF4CourtTempo.Answer(HeroId.LiuQuanwei, false, x, y, facing) == MoveId.Cross, "Liu reply changed" + at);
            foreach (HeroId hero in Enum.GetValues(typeof(HeroId)))
                Check(SF4CourtTempo.Answer(hero, true, x, y, facing) == MoveId.Finisher,
                    "posture break lost priority for " + hero + at);
        }
    }

    static void CheckSekiroRules()
    {
        // Attack-to-Deflect cancel rules
        foreach (var cancelable in new[] {
            MoveId.Jab, MoveId.Cross, MoveId.Finisher, MoveId.Heavy,
            MoveId.WeaponForward, MoveId.WeaponUp, MoveId.WeaponDown, MoveId.WeaponBack,
            MoveId.Kick, MoveId.KickForward, MoveId.KickUp, MoveId.KickDown, MoveId.KickBack
        })
        {
            Check(SF4CourtTempo.CanCancelStartupToDeflect(cancelable, 0, 12), "should cancel tick 0 " + cancelable);
            Check(SF4CourtTempo.CanCancelStartupToDeflect(cancelable, 10, 14), "should cancel tick 10 " + cancelable);
            Check(!SF4CourtTempo.CanCancelStartupToDeflect(cancelable, 11, 14), "cannot cancel past 10 " + cancelable);
            Check(!SF4CourtTempo.CanCancelStartupToDeflect(cancelable, 7, 8), "cannot cancel last startup tick " + cancelable);
            Check(!SF4CourtTempo.CanCancelStartupToDeflect(cancelable, -1, 10), "negative age " + cancelable);
        }
        foreach (var nonCancelable in new[] {
            MoveId.None, MoveId.ThrowForward, MoveId.ThrowBack,
            MoveId.RollForward, MoveId.RollBack, MoveId.DashForward, MoveId.DashBack,
            MoveId.ShogunFierce, MoveId.ShogunDespotism, MoveId.Phase2Ultimate
        })
        {
            Check(!SF4CourtTempo.CanCancelStartupToDeflect(nonCancelable, 0, 16), "must not cancel " + nonCancelable);
        }

        // Deathblow damage & threshold math
        Check(SF4CourtTempo.ComputeDeathblowDamage(0, 8100) == 0, "0 hp deathblow");
        Check(SF4CourtTempo.ComputeDeathblowDamage(3402, 8100) == 3402, "exact 42% kill");
        Check(SF4CourtTempo.ComputeDeathblowDamage(2500, 8100) == 2500, "below 42% kill");
        Check(SF4CourtTempo.ComputeDeathblowDamage(8100, 8100) == 3078, "38% of 8100 = 3078");
        Check(SF4CourtTempo.ComputeDeathblowDamage(5000, 5000) == 2600, "min floor 2600");

        // Constants sanity
        Check(SF4CourtTempo.BreakTicks == 90, "1.5s deathblow window");
        Check(SF4CourtTempo.MikiriPostureDamage == 380, "Mikiri posture dmg");
        Check(SF4CourtTempo.JumpStompPostureDamage == 340, "Jump stomp posture dmg");
        Check(SF4CourtTempo.IchimonjiPostureDamage == 320 && SF4CourtTempo.IchimonjiSelfPostureGain == 220, "Ichimonji tuning");
        Check(SF4CourtTempo.MortalDrawPostureDamage == 290 && SF4CourtTempo.MortalDrawEnergyCost == 50, "Mortal Draw tuning");
    }

    static void Main()
    {
        CheckAnswers();
        CheckSekiroRules();
        foreach (var light in new[] { MoveId.Jab, MoveId.Cross, MoveId.Heavy, MoveId.Finisher })
        foreach (bool ground in new[] { false, true })
        foreach (int posture in new[] { 85, 120, 121, 1000 })
        for (int a = -1; a <= 1; a++)
        for (int b = -1; b <= 1; b++)
        {
            var result = SF4CourtTempo.ReadCrossing(a, b, MoveId.Heavy, light, posture, 1000, ground, out int winner);
            var reverse = SF4CourtTempo.ReadCrossing(b, a, light, MoveId.Heavy, 1000, posture, ground, out int other);
            Check(reverse == result && (winner < 0 ? other < 0 : other == 1 - winner), "both slots");
            bool commit = ground && a == 1 && b == 1 && posture > 120 && (light == MoveId.Jab || light == MoveId.Cross);
            Check(commit == (result == CourtCrossing.HeavyPress), "heavy gate");
            SF4CourtTempo.ResolveSide(a, b, result, winner == 0, out int cost, out int wait, out float kick);
            SF4CourtTempo.ResolveSide(b, a, result, winner == 1, out int rivalCost, out int rivalWait, out float rivalKick);
            Check(winner == (wait == rivalWait ? -1 : wait < rivalWait ? 0 : 1), "initiative");
            if (commit)
            {
                Check(cost == 120 && rivalCost == 72 && wait == 4 && rivalWait == 10 &&
                    kick == .55f && rivalKick == 2.35f && cost < posture, "pay for heavy pressure");
            }
            else
            {
                SF4CourtTempo.Crossing(a, b, out int oldCost, out int oldWait, out float oldKick);
                Check(cost == oldCost && wait == oldWait && kick == oldKick, "base rules");
                if (a == 1 && b == -1) Check(result == CourtCrossing.Yield && winner == 1, "yield beats heavy");
            }
        }

        // Authentic Sekiro 12 -> 8 -> 5 -> 4 deflect window & spam reset
        SF4CourtTempo rhythm = default;
        Check(rhythm.GuardPress() == 12, "fresh Sekiro 12f deflect tap");
        Check(rhythm.GuardPress() == 8, "2nd spam tap = 8f");
        Check(rhythm.GuardPress() == 5, "3rd spam tap = 5f");
        Check(rhythm.GuardPress() == 4, "4th spam tap = 4f");
        Check(rhythm.GuardPress() == 4, "min floor = 4f");
        for (int i = 0; i < SF4CourtTempo.SpamWindowTicks; ++i) rhythm.Tick();
        Check(rhythm.GuardPress() == 12, "window resets to 12f after 24 ticks");

        rhythm.Pressure();
        for (int i = 0; i < 42; ++i)
        {
            Check(rhythm.Restore(1000, 1000, true, false) == 0, "pressure blocks regen");
            rhythm.Tick();
        }
        for (int hp = 1; hp <= 1000; ++hp)
        {
            int braced = rhythm.Restore(hp, 1000, true, false);
            Check(braced == 2 * rhythm.Restore(hp, 1000, false, false), "block recovers faster");
            Check(rhythm.Restore(hp, 1000, false, true) == 0, "advance stops regen");
            Check(braced == (hp >= 700 ? 6 : hp >= 350 ? 4 : 2), "vitality scaling");
        }

        // Mid-chain vs finisher deflect checks + streak bonus + clean reset
        foreach (HeroId hero in new[] { HeroId.WuYong, HeroId.XuXiao, HeroId.SunDeng, HeroId.LiuQuanwei })
        foreach (bool heavy in new[] { true, false })
        foreach (bool assisted in new[] { true, false })
        foreach (bool strong in new[] { true, false })
        for (int streak = 0; streak <= 6; streak += 2)
        for (int you = 0; you <= 1000; you += 250)
        for (int them = 0; them <= 1000; them += 250)
        {
            if (strong && !assisted) continue;
            rhythm.GuardPress();
            rhythm.Deflected(hero, heavy, assisted, strong, you, them, midChain: true, streak: streak,
                out int mGain, out int mDrain, out int mStun, out float mPush, out string mLabel);
            int expectedBonus = Math.Min(4, streak) * 15;
            Check(mStun == 0 && Math.Abs(mPush - 0.22f) < 1e-4f, "mid-chain must keep combo flowing");
            Check(mDrain == Math.Min(them, 180 + expectedBonus), "mid-chain posture dmg");
            Check(mGain == Math.Min(Math.Max(0, 1000 - you), 55), "mid-chain self posture gain");
            Check(mLabel == "招架", "mid-chain label");
            Check(rhythm.GuardPress() == 12, "clean mid-chain deflect resets window to 12f");

            rhythm.Deflected(hero, heavy, assisted, strong, you, them, midChain: false, streak: streak,
                out int fGain, out int fDrain, out int fStun, out float fPush, out string fLabel);
            int fBase = (heavy ? 310 : 250) + expectedBonus - (assisted ? 45 : 0) + (strong ? 90 : 0);
            Check(fDrain == Math.Min(them, Math.Max(0, fBase)), "finisher posture dmg");
            Check(fGain == Math.Min(Math.Max(0, 1000 - you), assisted ? 40 : 80), "finisher self gain");
            Check(fStun == (hero == HeroId.WuYong ? 24 : 20) && fPush > 0f && fLabel.Length == 2, "finisher reaction");
            Check(rhythm.GuardPress() == 12, "clean finisher deflect resets window to 12f");

            int taken = SF4CourtTempo.TakePosture(you, them);
            Check(taken >= 0 && you + taken <= 1000 && taken <= 130 && taken <= Math.Max(0, them - 1), "posture transfer");
            if (hero == HeroId.SunDeng) Check(SF4CourtTempo.ReplyPower(hero, 1.7f) > SF4CourtTempo.ReplyPower(hero, .75f), "staff tip");
        }
        Console.WriteLine("PASS {0} checks", count);
    }
}
