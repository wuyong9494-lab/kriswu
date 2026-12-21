using System;

namespace BladeRift.SF4
{
    // One clock per fighter. Called once per live combat tick, never on hit stop.
    public struct SF4CourtTempo
    {
        public const int ReplyTicks = 24;
        public const int BreakTicks = 66;
        private int recentPress, repeat, recoveryDelay;

        public void Tick()
        {
            if (recentPress > 0 && --recentPress == 0) repeat = 0;
            if (recoveryDelay > 0) recoveryDelay--;
        }

        public int GuardPress()
        {
            repeat = recentPress > 0 ? Math.Min(2, repeat + 1) : 0;
            recentPress = 24;
            return 7 - 2 * repeat;
        }

        public void Pressure() => recoveryDelay = 42;

        public int Restore(int hp, int maximum, bool braced, bool advancing)
        {
            if (recoveryDelay != 0 || hp <= 0 || advancing) return 0;
            int vitality = hp * 100 / Math.Max(1, maximum);
            int rate = vitality >= 70 ? 6 : vitality >= 35 ? 4 : 2;
            return braced ? rate : rate / 2;
        }

        public void Deflected(HeroId hero, bool heavy, bool assisted, int own, int other,
                              out int gain, out int damage, out int stun, out float push, out string label)
        {
            recentPress = repeat = 0;
            int baseLoss = (heavy ? 260 : 205) - (assisted ? 45 : 0);
            int missing = Math.Max(0, 1000 - own);
            int transfer = Math.Min(125, Math.Min(missing, Math.Max(0, other - baseLoss)));
            gain = Math.Min(missing, 55);
            damage = baseLoss;
            stun = 15;
            push = 1.15f;
            switch (hero)
            {
                case HeroId.WuYong:
                    label = "回锋"; stun = 25; push = .60f; break;
                case HeroId.XuXiao:
                    label = "摧城"; damage += 95; break;
                case HeroId.SunDeng:
                    label = "游龙"; gain = Math.Min(missing, 185); push = 3.9f; break;
                default:
                    label = "擒刃"; gain = transfer; damage += transfer; push = .35f; break;
            }
            damage = Math.Min(other, damage);
        }
    }
}
