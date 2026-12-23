// The shell runner nests the unmodified production buffer inside this test class.
using System;
namespace BladeRift.SF4
{
    internal static class Mathf { public static int Min(int a, int b) => Math.Min(a,b); }
    internal class GuardInputTests
    {
        // PRODUCTION_BUFFER
        static int count;
        static void Check(bool ok, string label)
        {
            count++;
            if (!ok) throw new Exception(label);
        }
        static void TestCrossingChoice()
        {
            int before = count;
            foreach (int side in new[] { 1, -1 })
            foreach (bool trackGuard in new[] { false, true })
            foreach (int recovery in new[] { 4, 6, 8, 9, 11 })
            {
                var blade = new FighterInputState { weaponPressed=true, moveX=side };
                var kick = new FighterInputState { kickPressed=true, moveX=-side };
                var heavy = new FighterInputState { weaponHeldHeavy=true };
                var guard = new FighterInputState { guardHeld=true };
                foreach (var second in new[] { blade, kick, heavy, guard })
                foreach (var first in new[] { blade, kick, heavy })
                {
                    var b = new FighterActionBuffer();
                    b.PushInput(first, 12, trackGuard);
                    b.ClearOneShots();
                    b.choosingAfterCrossing=true;
                    Check(!b.BuildEffectiveInput().weaponPressed, "old blade carried through contact");
                    b.PushInput(first,12,trackGuard);
                    b.PushInput(second,12,trackGuard);
                    for(int i=0;i<recovery;i++)
                    {
                        b.PushInput(default,12,trackGuard);
                        b.TickDecay();
                    }
                    var result=b.BuildEffectiveInput();
                    Check(result.weaponPressed == second.weaponPressed, "stale blade");
                    Check(result.kickPressed == second.kickPressed, "stale kick");
                    Check(result.weaponHeldHeavy == second.weaponHeldHeavy, "stale heavy");
                    Check(!result.weaponPressed || b.weaponX==side, "lost blade direction");
                    Check(!result.kickPressed || b.kickX==-side, "lost kick direction");
                    b.ClearAll();
                    Check(!b.choosingAfterCrossing, "survived reset");
                    b.PushInput(blade,12,trackGuard);
                    b.PushInput(kick,12,trackGuard);
                    Check(b.BuildEffectiveInput().weaponPressed && b.BuildEffectiveInput().kickPressed, "changed normal buffering");
                }
                var a = new FighterActionBuffer { choosingAfterCrossing=true };
                a.PushInput(new FighterInputState { weaponPressed=true,kickPressed=true },12);
                Check(a.weaponTTL==12 && a.kickTTL==0,"simultaneous attack order");
                a.PushInput(new FighterInputState { kickPressed=true,impactPressed=true },12);
                Check(a.impactTTL==12 && a.kickTTL==0 && a.weaponTTL==0,"impact priority");
                a.PushInput(guard,12,trackGuard);
                Check(a.impactTTL==0 && a.guardHeld,"defence failed to withdraw heavy");
                a.PushInput(new FighterInputState { kickPressed=true, guardHeld=true },12,trackGuard);
                a.PushInput(guard,12,trackGuard);
                Check(a.kickTTL==12, "held guard cancelled a subsequent deliberate press");
                a.ClearOneShots();
                Check(!a.choosingAfterCrossing && a.kickTTL==0, "survived pause");
            }
            Console.WriteLine("PASS " + (count-before) + " crossing input checks");
            count=before;
        }
        static void TestHeldChange()
        {
            int before = count;
            foreach (int side in new[] { 1, -1 })
            foreach (bool trackGuard in new[] { false, true })
            foreach (int recovery in new[] { 4, 6, 8, 9, 10, 11 })
            foreach (int edit in new[] { 2, 5, 4 + recovery })
            foreach (int plan in new[] { 0, 1, 2, 3, 4 })
            {
                var b = new FighterActionBuffer { choosingAfterCrossing=true };
                int ready = 4 + recovery;
                // A neutral hold posts a second packet at 145 ms. For a short
                // recoil the timer can fire after the first free tick.
                for (int t=1; t<=Math.Max(ready,10); ++t)
                {
                    var p = new FighterInputState {
                        weaponPressed=t==1, weaponHeld=true, weaponHeldHeavy=t==10,
                        guardHeld=plan==0 && t>=edit,
                        kickPressed=plan==1 && t==edit,
                        rangedPressed=plan==2 && t==edit,
                        moveX=plan==2 && t==edit ? -side : 0,
                        shadowPressed=plan==3 && t==edit
                    };
                    b.PushInput(p,12,trackGuard);
                    if (t==ready)
                    {
                        var input=b.BuildEffectiveInput();
                        Check(input.kickPressed==(plan==1), "lost replacement kick");
                        Check(input.rangedPressed==(plan==2), "lost replacement step");
                        Check(!input.rangedPressed || b.rangedX==-side, "step direction overwritten");
                        Check(input.shadowPressed==(plan==3), "lost replacement catch");
                        Check(input.guardHeld==(plan==0), "lost guard");
                        Check(plan==4 || !(input.weaponPressed || input.weaponHeldHeavy), "attack survived withdrawal");
                        b.choosingAfterCrossing=false;
                    }
                    if (t>=4) b.TickDecay();
                }
                Check(b.BuildEffectiveInput().weaponHeldHeavy==(plan==4),
                    "old hold became a heavy after change, plan=" + plan + " edit=" + edit + " ready=" + ready);
                b.PushInput(default,12,trackGuard);
                b.PushInput(new FighterInputState { weaponPressed=true, weaponHeld=true },12,trackGuard);
                b.PushInput(new FighterInputState { weaponHeldHeavy=true, weaponHeld=true },12,trackGuard);
                Check(b.BuildEffectiveInput().weaponHeldHeavy, "fresh hold was suppressed");
            }
            Console.WriteLine("PASS " + (count-before) + " held change checks");
            count=before;
        }
        static void Main()
        {
            TestCrossingChoice();
            TestHeldChange();
            var down = new FighterInputState { guardHeld = true };
            var b = new FighterActionBuffer();
            int last = 0;
            b.PushInput(down, 12);
            b.PushInput(default, 12);
            Check(!b.ConsumeLiveInput(ref last).guardHeld, "changed legacy/AI input");
            b.PushInput(down, 12, true);
            b.PushInput(default, 12, true);
            for (int t=0;t<6;t++)
                Check(!b.BuildEffectiveInput().guardHeld, "hit stop invented held guard");
            Check(b.ConsumeLiveInput(ref last).guardHeld, "lost a fast tap");
            Check(!b.ConsumeLiveInput(ref last).guardHeld, "tap lasted two ticks");
            b.PushInput(down, 12, true);
            b.PushInput(default, 12, true);
            b.ClearAll();
            Check(!b.ConsumeLiveInput(ref last).guardHeld, "tap survived pause");
            b.PushInput(down, 12, true);
            b.PushInput(default, 12, true);
            b.ClearOneShots();
            Check(!b.ConsumeLiveInput(ref last).guardHeld, "tap survived round intro");
            // All transitions for eight sub-frame samples, divided across ticks
            // in every uniform grouping. An uninterrupted hold never re-arms.
            for(int span=1;span<=8;span++)
            for(int mask=0;mask<256;mask++)
            {
                b.ClearAll();
                bool level=false;
                last=0;
                for(int i=0;i<8;i+=span)
                {
                    bool pressed=false;
                    for(int j=i;j<Math.Min(i+span,8);j++)
                    {
                        bool on=(mask&(1<<j))!=0;
                        pressed |= on && !level;
                        level=on;
                        b.PushInput(new FighterInputState { guardHeld=level, moveX=1, kickPressed=true },12,true);
                    }
                    var live=b.ConsumeLiveInput(ref last);
                    Check(live.guardHeld == (pressed || level), "guard level");
                    Check((live.guardHeld && last==0) == pressed, "guard edge");
                    Check(live.kickPressed && live.moveX==1, "lost movement/attack");
                    last=live.guardHeld?1:0;
                    b.TickDecay();
                }
            }
            Console.WriteLine("PASS " + count + " guard input checks");
        }
    }
}
