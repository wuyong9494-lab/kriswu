using System;

namespace BladeRift.SF4
{
    // A single-player opponent makes decisions from the public pose and distance.
    // No look at the other action buffer, damage roll or future hit probe.
    [Serializable]
    public struct SF4CourtOpponent
    {
        public struct View
        {
            public HeroId hero;
            public int level, toward, posture, enemyPosture, reply, enemyAge;
            public float gap;
            public MoveId enemyMove;
            public bool corner, full, catchReady, enemyGuard, enemyLowGuard, enemyOpen, enemyAir;
            public bool threat, low, kick, heavy, missed;
        }

        private uint state;
        private int wait, step, brace, notice, lastAge, replyAt, lastReply, pressCount;
        private MoveId lastMove, lastAttack;
        private bool crouch, considered, punished;

        // Four resolved rival lines, newest in the low two bits. A whiff,
        // block or a change of direction before impact never trains this read.
        // Stored with the rest of the round plan for rollback and rematches.
        private int bladeHistory, bladeSamples;

        public void ObserveCrossing(int rival)
        {
            bladeHistory = ((bladeHistory << 2) | (rival + 1)) & 255;
            bladeSamples = Math.Min(4, bladeSamples + 1);
        }

        private static int Answer(int line) => line > 0 ? -1 : line + 1;

        public int PlanBlade(HeroId hero, int level, int posture)
        {
            if (level <= 0) return 0;
            if (posture < 210) return -1;
            // No live stick, attack age or frame RNG. This answer stays put
            // through the swing, so the opponent can bait and change line.
            int last = (bladeHistory & 3) - 1;
            int prior = ((bladeHistory >> 2) & 3) - 1;
            if (bladeSamples >= 2 && last == prior &&
                (level >= 2 || bladeSamples >= 3 && last == ((bladeHistory >> 4) & 3) - 1))
                return Answer(last);
            if (level >= 2 && bladeSamples == 4 && last != prior &&
                (bladeHistory & 15) == (bladeHistory >> 4))
                return Answer(prior); // ABAB suggests A next.

            // Keep the familiar opening. After a broken pattern use the
            // fighter's preferred distance, not a global clash counter.
            if (bladeSamples == 0) return ((int)hero + level) % 3 - 1;
            if (hero == HeroId.SunDeng) return -1;
            return hero == HeroId.WuYong ? 0 : 1;
        }

        // Independent stream: thinking must never consume the damage/simulation RNG.
        private int Roll(int span)
        {
            state = unchecked(state * 1664525u + 1013904223u);
            return (int)((state >> 8) % (uint)span);
        }

        public void Reset(uint seed)
        {
            this = default;
            state = seed;
            wait = 8 + Roll(8);
        }

        private void Breathe(int ticks, int direction = 0)
        {
            wait = ticks;
            step = direction;
            brace = 0;
            crouch = false;
        }

        private FighterInputState Hold(bool low, int ticks)
        {
            Breathe(0);
            brace = ticks - 1;
            crouch = low;
            return new FighterInputState { guardHeld = true, vertical = low ? -1 : 0 };
        }

        private FighterInputState Advance(int sign, int toward, int ticks)
        {
            Breathe(ticks - 1, sign);
            return new FighterInputState { moveX = sign * toward };
        }

        // Called only on actionable ground ticks, once per simulation tick.
        public FighterInputState Choose(in View v)
        {
            int level = v.level;
            int toward = v.toward;
            bool staff = v.hero == HeroId.SunDeng;
            bool close = v.hero == HeroId.LiuQuanwei;
            bool greatsword = v.hero == HeroId.XuXiao;
            float range = staff ? 1.93f : close ? 1.15f : greatsword ? 1.65f : 1.52f;
            if (v.enemyMove != lastMove || v.enemyAge < lastAge)
            {
                considered = punished = false;
                lastMove = v.enemyMove;
                if (v.enemyMove != MoveId.None)
                    notice = 15 - 4 * level + Roll(5);
            }
            lastAge = v.enemyAge;

            // A deflection opens a manual weapon input, never a damage callback.
            // There is still time to escape a slow heavy or evade a distant follow-up.
            if (v.reply > lastReply) replyAt = 24 - (level == 0 ? 10 : level == 1 ? 6 : 3) - Roll(3);
            lastReply = v.reply;
            if ((v.reply > 0 && v.reply <= replyAt && v.gap < range + .54f) || (v.enemyOpen && v.gap < 1.88f))
            {
                replyAt = 0;
                Breathe(10 - 3 * level);
                if (v.hero == HeroId.WuYong && level > 0 && !v.enemyOpen)
                {
                    // Observe the opponent only when the reaction delay expires.
                    if (v.gap > 1.6f) return new FighterInputState { weaponPressed = true, moveX = toward };
                    if (v.enemyGuard && !v.enemyLowGuard)
                        return new FighterInputState { weaponPressed = true, vertical = -1 };
                }
                return new FighterInputState { weaponPressed = true };
            }
            if (brace > 0)
            {
                --brace;
                return new FighterInputState { guardHeld = true, vertical = crouch ? -1 : 0 };
            }

            // One commitment per wind-up. A miss cannot be re-rolled every frame.
            if (v.threat && !considered && v.enemyAge >= notice)
            {
                considered = true;
                int chance = Roll(100);
                if (v.gap < 2.22f && chance < 43 + level * 20)
                {
                    if (v.heavy && !v.corner && v.gap > 1.48f && chance < 18)
                    {
                        Breathe(5);
                        return new FighterInputState { rangedPressed = true, moveX = -toward };
                    }
                    if (v.catchReady && !v.kick && !v.low &&
                        (v.full || v.posture < 290 || v.hero == HeroId.WuYong && chance < 32))
                    {
                        Breathe(6);
                        return new FighterInputState { shadowPressed = true };
                    }
                    return Hold(v.low, 8 + Roll(9));
                }
            }

            if (v.missed && !punished && v.enemyAge >= notice)
            {
                punished = true;
                if (level > 0 && v.gap < range + .33f && Roll(100) < 35 + level * 22)
                {
                    Breathe(9);
                    return new FighterInputState { weaponPressed = true, moveX = v.gap > range ? toward : 0 };
                }
            }
            if (wait > 0)
            {
                --wait;
                return new FighterInputState { moveX = step < 0 && v.corner ? 0 : step * toward };
            }

            int choice = Roll(100);
            int rest = 16 - level * 6 + Roll(9);
            if (v.posture < 230 && v.gap > 1.45f && choice < 58)
                return Hold(false, 18 + Roll(12));
            if (v.gap > range + .20f)
            {
                if (v.gap > range + .82f && v.gap < 3.9f && choice < (close ? 49 : 18))
                {
                    Breathe(3);
                    return new FighterInputState { rangedPressed = true, moveX = toward };
                }
                return Advance(1, toward, 5 + Roll(5));
            }
            if (staff && v.gap < 1.29f && !v.corner && choice < 58)
                return Advance(-1, toward, 7 + Roll(6));

            // A pause is a commitment too. Bound consecutive feints so the
            // player can create openings without the opponent waiting forever.
            if (pressCount == 0 && !v.enemyGuard && choice < (close ? 11 : 25))
            {
                pressCount = 1;
                if (v.hero == HeroId.WuYong && !v.corner) return Advance(-1, toward, 5 + Roll(5));
                return Hold(false, 7 + Roll(9));
            }
            pressCount = 0;
            Breathe(rest);
            if (v.enemyAir && v.gap < 1.74f && level > 0)
                return new FighterInputState { weaponPressed = true, vertical = 1 };
            if (v.enemyGuard && v.gap < 1.23f && level > 0 && choice < (close ? 44 : 16))
                return new FighterInputState { quickThrowPressed = true, moveX = toward };

            MoveId attack;
            if (v.enemyGuard && !v.enemyLowGuard && choice < 51)
                attack = close ? MoveId.KickDown : MoveId.WeaponDown;
            else if ((v.enemyGuard || v.enemyPosture < 260) && choice < 83)
                attack = MoveId.Heavy;
            else if (staff)
                attack = v.gap < 1.29f ? MoveId.Kick : choice < 58 ? MoveId.WeaponForward :
                         choice < 80 ? MoveId.WeaponDown : MoveId.Jab;
            else if (greatsword)
                attack = choice < 47 ? MoveId.Heavy : choice < 70 ? MoveId.WeaponForward : MoveId.Jab;
            else if (close)
                attack = choice < 47 ? MoveId.Jab : choice < 74 ? MoveId.KickDown : MoveId.Kick;
            else
                attack = choice < 49 ? MoveId.Jab : choice < 71 ? MoveId.WeaponUp : MoveId.WeaponForward;

            if (lastAttack == attack)
                attack = attack == MoveId.Jab ? MoveId.WeaponForward : MoveId.Jab;
            lastAttack = attack;
            switch (attack)
            {
                case MoveId.Heavy: return new FighterInputState { weaponHeldHeavy = true };
                case MoveId.WeaponForward: return new FighterInputState { weaponPressed = true, moveX = toward };
                case MoveId.WeaponDown: return new FighterInputState { weaponPressed = true, vertical = -1 };
                case MoveId.WeaponUp: return new FighterInputState { weaponPressed = true, vertical = 1 };
                case MoveId.KickDown: return new FighterInputState { kickPressed = true, vertical = -1 };
                case MoveId.Kick: return new FighterInputState { kickPressed = true };
                default: return new FighterInputState { weaponPressed = true };
            }
        }
    }
}
