using System;
using System.Collections.Generic;

namespace BladeRift.SF4
{
    // Same voice API as the native bridge, without the iOS player.
    internal sealed class SF4NativeBridge
    {
        public readonly List<string> Cues = new List<string>();
        public int Delayed;
        public void EmitSound(string name, float gain, float pan, float rate)
        {
            if (!(gain > 0 && gain <= 1 && pan == -.43f && rate >= .55f && rate <= 1.85f))
                throw new Exception("Invalid voice settings for " + name);
            Cues.Add(name);
        }

        public void ScheduleSound(string name, float gain, float pan, float rate, float delay)
        {
            if (name != "vocalHurt" || delay != .075f)
                throw new Exception("Unexpected delayed contact sound " + name);
            EmitSound(name, gain, pan, rate);
            Delayed++;
        }
    }

    internal class CourtCutSoundTests
    {
        public static void Main()
        {
            int trials = 0;
            for (int bits = 0; bits < 32; ++bits)
            for (int combo = 1; combo <= 9; ++combo)
            {
                bool armor = (bits & 1) != 0, heavy = (bits & 2) != 0;
                bool finish = (bits & 4) != 0, critical = (bits & 8) != 0, high = (bits & 16) != 0;
                float pitch = 1f + Math.Min(.14f, (combo - 1) * .025f);
                var mix = new SF4CourtCutMix(armor, heavy, finish, critical, high, combo, pitch);
                var bridge = new SF4NativeBridge();
                mix.Play(null, -.43f, 1.02f);
                mix.Play(bridge, -.43f, 1.02f);
                if (bridge.Cues.Count - bridge.Delayed != 2 ||
                    bridge.Cues[0] != "odachiSlice" || bridge.Cues[1] != mix.Body ||
                    bridge.Cues.Contains("blockClang") || bridge.Cues.Contains("perfectParryRing"))
                    throw new Exception("Landed blade played a guard signal or extra transient");
                bool voice = !armor && (heavy || finish || critical || combo > 1);
                if (bridge.Delayed != (voice ? 1 : 0))
                    throw new Exception("Wrong vocal tail for target");
                if (finish && (mix.Body != "hitHeavy" || mix.BodyRate >= 1f || mix.EdgeRate >= 1f))
                    throw new Exception("Posture finish lost its weight");
                if (!finish && critical && mix.Body != "criticalHit")
                    throw new Exception("Missing critical cue");
                trials++;
            }
            Console.WriteLine("PASS " + trials + " court cut mixes");
        }
    }
}
