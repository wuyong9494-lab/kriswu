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
        static void Main()
        {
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
