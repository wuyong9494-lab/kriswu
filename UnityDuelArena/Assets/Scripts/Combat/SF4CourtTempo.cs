using System;

namespace BladeRift.SF4
{
    internal enum CourtCrossing { Even, Press, Yield, Hold, HeavyPress }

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

        // Use the direction of the weapon press, relative to the fighter
        // who actually gets the reply. A low diagonal is a deliberate low.
        // Holding back for guard must still give Wu his short rising cut.
        internal static MoveId Answer(HeroId hero, bool broken, int x, int vertical, float facing)
        {
            if (broken) return MoveId.Finisher;
            switch (hero)
            {
                case HeroId.WuYong:
                    if (vertical < 0) return MoveId.WeaponDown;
                    if (vertical == 0 && x * facing > 0f) return MoveId.WeaponForward;
                    return MoveId.WeaponUp;
                case HeroId.XuXiao: return MoveId.Heavy;
                case HeroId.SunDeng: return MoveId.WeaponForward;
                default: return MoveId.Cross;
            }
        }

        public int GuardPress()
        {
            repeat = recentPress > 0 ? Math.Min(2, repeat + 1) : 0;
            recentPress = 24;
            return 7 - 2 * repeat;
        }

        public void Pressure() => recoveryDelay = 42;

        // Read the direction held during the swing, before the shared freeze.
        // Press spends posture to drive a stationary blade. Yield turns that
        // force aside, but gives up the line to an opponent who stays put.
        public static int SwordLine(int direction, float facing, int posture)
        {
            int line = Math.Sign(direction * facing);
            return line > 0 && posture <= 84 ? 0 : line;
        }

        // Resolve both lines while both moves are still live. A grounded heavy
        // can commit more posture against a light press, never against a yield.
        internal const int HeavyPressCost = 120;
        private static bool IsLight(MoveId id) => id == MoveId.Jab || id == MoveId.Cross;

        internal static CourtCrossing ReadCrossing(int a, int b, MoveId first, MoveId second,
            int postureA, int postureB, bool grounded, out int winner)
        {
            if (a == b)
            {
                winner = -1;
                if (a == 1 && grounded)
                {
                    if (first == MoveId.Heavy && IsLight(second) && postureA > HeavyPressCost) winner = 0;
                    if (second == MoveId.Heavy && IsLight(first) && postureB > HeavyPressCost) winner = 1;
                }
                return winner < 0 ? CourtCrossing.Even : CourtCrossing.HeavyPress;
            }
            if (a + b == 0)
            {
                winner = a < 0 ? 0 : 1;
                return CourtCrossing.Yield;
            }
            if (a + b > 0)
            {
                winner = a > 0 ? 0 : 1;
                return CourtCrossing.Press;
            }
            winner = a == 0 ? 0 : 1;
            return CourtCrossing.Hold;
        }

        internal static void ResolveSide(int line, int rival, CourtCrossing result, bool won,
            out int cost, out int recovery, out float recoil)
        {
            if (result != CourtCrossing.HeavyPress)
            {
                Crossing(line, rival, out cost, out recovery, out recoil);
                return;
            }
            cost = won ? HeavyPressCost : 72;
            recovery = won ? 4 : 10;
            recoil = won ? .55f : 2.35f;
        }

        public static void Crossing(int line, int rival, out int cost, out int recovery, out float recoil)
        {
            if (line == rival)
            {
                cost = line > 0 ? 72 : line < 0 ? 24 : 48;
                recovery = line > 0 ? 8 : 6;
                recoil = line > 0 ? 1.65f : line < 0 ? 2.15f : 1.15f;
            }
            else if (line > 0)
            {
                bool slipped = rival < 0;
                cost = slipped ? 84 : 64;
                recovery = slipped ? 11 : 4;
                recoil = slipped ? 1.4f : .35f;
            }
            else if (line < 0)
            {
                bool turned = rival > 0;
                cost = turned ? 16 : 32;
                recovery = turned ? 4 : 8;
                recoil = turned ? 1.6f : 2.35f;
            }
            else
            {
                bool driven = rival > 0;
                cost = driven ? 68 : 36;
                recovery = driven ? 9 : 4;
                recoil = driven ? 2.15f : .5f;
            }
        }

        public int Restore(int hp, int maximum, bool braced, bool advancing)
        {
            if (recoveryDelay != 0 || hp <= 0 || advancing) return 0;
            int vitality = hp * 100 / Math.Max(1, maximum);
            int rate = vitality >= 70 ? 6 : vitality >= 35 ? 4 : 2;
            return braced ? rate : rate / 2;
        }

        // Posture is taken on steel contact. The attacks are earned separately:
        // no teleport, bonus hit or unconditional health damage on a successful guard.
        public void Deflected(HeroId hero, bool heavy, bool assisted, bool strong, int own, int other,
                              out int gain, out int damage, out int stun, out float push, out string label)
        {
            recentPress = repeat = 0;
            damage = Math.Min(other, (heavy ? 270 : 220) - (assisted ? 55 : 0) + (strong ? 100 : 0));
            gain = Math.Min(Math.Max(0, 1000-own), assisted ? 25 : 60);
            switch (hero)
            {
                case HeroId.WuYong:
                    label = "断潮"; stun = 19; push = .85f; break;
                case HeroId.XuXiao:
                    label = "沉山"; stun = 16; push = 1.6f; break;
                case HeroId.SunDeng:
                    label = "回澜"; stun = 16; push = 3.6f; break;
                default:
                    label = "贴身"; stun = 14; push = .35f; break;
            }
        }

        // Contact distance is in stage metres. Hitting with the haft buys room
        // but cannot inflict the damage of the staff tip.
        public static float ReplyPower(HeroId hero, float gap)
        {
            switch (hero)
            {
                case HeroId.WuYong: return .86f;
                case HeroId.XuXiao: return 1.10f;
                case HeroId.SunDeng: return .70f + .57f*Math.Min(1f,Math.Max(0f,(gap-.95f)/.75f));
                default: return .84f;
            }
        }

        public static int TakePosture(int own, int other) =>
            Math.Max(0, Math.Min(130, Math.Min(1000-own,other-1)));
    }
}
