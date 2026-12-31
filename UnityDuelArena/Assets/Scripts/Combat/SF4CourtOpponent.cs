using System;

namespace BladeRift.SF4
{
    // A single-player opponent makes decisions from the public pose and distance.
    // No look at the other action buffer, damage roll or future hit probe.
    // Pure C# deterministic LCG so mirror symmetry and rollback snapshots hold 100%.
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

        // Sekiro rhythmic 3-to-5-hit combo state (deterministic, stored in struct for rollback)
        private int chainStep, chainLength, chainPattern, chainCooldown;
        private bool deflectCounterPending;

        // Four resolved rival lines, newest in the low two bits.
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
            int last = (bladeHistory & 3) - 1;
            int prior = ((bladeHistory >> 2) & 3) - 1;
            if (bladeSamples >= 2 && last == prior &&
                (level >= 2 || bladeSamples >= 3 && last == ((bladeHistory >> 4) & 3) - 1))
                return Answer(last);
            if (level >= 2 && bladeSamples == 4 && last != prior &&
                (bladeHistory & 15) == (bladeHistory >> 4))
                return Answer(prior);

            if (bladeSamples == 0) return ((int)hero + level) % 3 - 1;
            if (hero == HeroId.SunDeng) return -1;
            return hero == HeroId.WuYong ? 0 : 1;
        }

        private int Roll(int span)
        {
            state = unchecked(state * 1664525u + 1013904223u);
            return (int)((state >> 8) % (uint)span);
        }

        public void Reset(uint seed)
        {
            this = default;
            state = seed;
            wait = 6 + Roll(6);
        }

        private void Breathe(int ticks, int direction = 0)
        {
            wait = ticks;
            step = direction;
            brace = 0;
            crouch = false;
        }

        private void ClearChain()
        {
            chainStep = 0;
            chainLength = 0;
            chainCooldown = 0;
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

        private FighterInputState EmitChainMove(HeroId hero, int pattern, int stepIdx, int toward)
        {
            // Wu Yong flagship Sekiro combo patterns:
            //   0: Ashina 4-beat flurry (Jab -> Cross -> WeaponForward -> Heavy)
            //   1: 3-beat + Perilous Thrust (Jab -> WeaponForward -> ShogunFierce via shadowPressed)
            //   2: 3-beat + Perilous Sweep (Jab -> Cross -> WeaponDown + vertical -1)
            //   3: 5-beat Genichiro flurry (Jab -> Cross -> WeaponForward -> WeaponUp -> Heavy)
            if (hero == HeroId.WuYong)
            {
                if (pattern == 0)
                    return stepIdx switch
                    {
                        0 => new FighterInputState { weaponPressed = true },
                        1 => new FighterInputState { weaponPressed = true },
                        2 => new FighterInputState { weaponPressed = true, moveX = toward },
                        _ => new FighterInputState { weaponHeldHeavy = true }
                    };
                if (pattern == 1)
                    return stepIdx switch
                    {
                        0 => new FighterInputState { weaponPressed = true },
                        1 => new FighterInputState { weaponPressed = true, moveX = toward },
                        _ => new FighterInputState { shadowPressed = true, moveX = toward } // Perilous Thrust / Mortal Draw
                    };
                if (pattern == 2)
                    return stepIdx switch
                    {
                        0 => new FighterInputState { weaponPressed = true },
                        1 => new FighterInputState { weaponPressed = true },
                        _ => new FighterInputState { weaponPressed = true, vertical = -1 } // Low Sweep
                    };
                return stepIdx switch
                {
                    0 => new FighterInputState { weaponPressed = true },
                    1 => new FighterInputState { weaponPressed = true },
                    2 => new FighterInputState { weaponPressed = true, moveX = toward },
                    3 => new FighterInputState { weaponPressed = true, vertical = 1 },
                    _ => new FighterInputState { weaponHeldHeavy = true }
                };
            }

            if (hero == HeroId.XuXiao)
            {
                if (pattern == 1)
                    return stepIdx switch
                    {
                        0 => new FighterInputState { weaponPressed = true },
                        1 => new FighterInputState { weaponPressed = true, moveX = toward },
                        _ => new FighterInputState { shadowPressed = true, moveX = toward } // Perilous thrust/cleave
                    };
                return stepIdx switch
                {
                    0 => new FighterInputState { weaponPressed = true },
                    1 => new FighterInputState { weaponPressed = true, moveX = toward },
                    _ => new FighterInputState { weaponHeldHeavy = true }
                };
            }

            if (hero == HeroId.SunDeng)
            {
                if (pattern == 2)
                    return stepIdx switch
                    {
                        0 => new FighterInputState { weaponPressed = true },
                        1 => new FighterInputState { weaponPressed = true, moveX = toward },
                        2 => new FighterInputState { weaponPressed = true },
                        _ => new FighterInputState { weaponPressed = true, vertical = -1 } // Low Sweep
                    };
                return stepIdx switch
                {
                    0 => new FighterInputState { weaponPressed = true },
                    1 => new FighterInputState { weaponPressed = true, moveX = toward },
                    2 => new FighterInputState { weaponPressed = true, vertical = 1 },
                    _ => new FighterInputState { weaponHeldHeavy = true }
                };
            }

            // Liu Quanwei
            if (pattern == 2)
                return stepIdx switch
                {
                    0 => new FighterInputState { weaponPressed = true },
                    1 => new FighterInputState { kickPressed = true },
                    2 => new FighterInputState { weaponPressed = true },
                    _ => new FighterInputState { kickPressed = true, vertical = -1 } // Low Sweep
                };
            return stepIdx switch
            {
                0 => new FighterInputState { weaponPressed = true },
                1 => new FighterInputState { weaponPressed = true, moveX = toward },
                2 => new FighterInputState { kickPressed = true },
                _ => new FighterInputState { quickThrowPressed = true, moveX = toward } // Perilous Grab
            };
        }

        private void StartChain(HeroId hero, int level, int roll)
        {
            if (hero == HeroId.WuYong)
            {
                if (level >= 2 && roll < 22) { chainPattern = 3; chainLength = 5; }
                else if (roll < 52) { chainPattern = 0; chainLength = 4; }
                else if (roll < 78) { chainPattern = 1; chainLength = 3; }
                else { chainPattern = 2; chainLength = 3; }
            }
            else if (hero == HeroId.XuXiao)
            {
                chainPattern = roll < 45 ? 1 : 0;
                chainLength = 3;
            }
            else if (hero == HeroId.SunDeng)
            {
                chainPattern = roll < 45 ? 2 : 0;
                chainLength = 4;
            }
            else
            {
                chainPattern = roll < 50 ? 2 : 0;
                chainLength = 4;
            }
            chainStep = 0;
            chainCooldown = 0;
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
                    notice = 14 - 4 * level + Roll(5);
            }
            lastAge = v.enemyAge;

            // 1. Deflect Tennis: after deflecting a player strike, counter immediately with a 2-3 hit string!
            if (v.reply > lastReply) replyAt = 24 - (level == 0 ? 10 : level == 1 ? 6 : 3) - Roll(3);
            lastReply = v.reply;
            if ((v.reply > 0 && v.reply <= replyAt && v.gap < range + .54f) || (v.enemyOpen && v.gap < 1.88f))
            {
                replyAt = 0;
                Breathe(8 - 2 * level);
                if (!v.enemyOpen && level >= 1 && v.hero == HeroId.WuYong)
                {
                    StartChain(v.hero, level, 15); // queue rhythmic follow-up!
                    chainLength = level >= 2 ? 3 : 2;
                    chainStep = 1;
                    chainCooldown = 2;
                    deflectCounterPending = true;
                }
                if (v.hero == HeroId.WuYong && level > 0 && !v.enemyOpen)
                {
                    if (v.gap > 1.6f) return new FighterInputState { weaponPressed = true, moveX = toward };
                    if (v.enemyGuard && !v.enemyLowGuard)
                        return new FighterInputState { weaponPressed = true, vertical = -1 };
                }
                return new FighterInputState { weaponPressed = true };
            }

            // 2. Continue an active Sekiro 3-to-5-hit combo string smoothly across mid-chain links.
            if (chainStep > 0 && chainStep < chainLength && !v.threat && v.gap <= range + 0.85f)
            {
                if (chainCooldown > 0)
                {
                    chainCooldown--;
                    return new FighterInputState { moveX = v.gap > range ? toward : 0 };
                }
                FighterInputState link = EmitChainMove(v.hero, chainPattern, chainStep, toward);
                chainStep++;
                chainCooldown = 3;
                if (chainStep >= chainLength)
                {
                    ClearChain();
                    Breathe(14 - level * 4 + Roll(7));
                }
                return link;
            }
            if (chainStep > 0 && (v.gap > range + 1.0f || v.threat))
            {
                ClearChain();
            }

            if (brace > 0)
            {
                --brace;
                return new FighterInputState { guardHeld = true, vertical = crouch ? -1 : 0 };
            }

            // 3. One defensive read per enemy wind-up (never re-roll every frame).
            if (v.threat && !considered && v.enemyAge >= notice)
            {
                considered = true;
                deflectCounterPending = false;
                int chance = Roll(100);
                if (v.gap < 2.22f && chance < 46 + level * 19)
                {
                    if (v.heavy && !v.corner && v.gap > 1.48f && chance < 18)
                    {
                        Breathe(5);
                        return new FighterInputState { rangedPressed = true, moveX = -toward };
                    }
                    // On higher levels, cleanly deflect by tapping neutral guard (triggers reply -> tennis counter).
                    if (level >= 1 && !v.low && v.catchReady && chance < 34)
                    {
                        Breathe(2);
                        return new FighterInputState { guardHeld = true };
                    }
                    return Hold(v.low, 8 + Roll(9));
                }
            }

            if (v.missed && !punished && v.enemyAge >= notice)
            {
                punished = true;
                if (level > 0 && v.gap < range + .33f && Roll(100) < 42 + level * 20)
                {
                    Breathe(7);
                    StartChain(v.hero, level, Roll(100));
                    chainStep = 1;
                    chainCooldown = 2;
                    return new FighterInputState { weaponPressed = true, moveX = v.gap > range ? toward : 0 };
                }
            }

            if (wait > 0)
            {
                --wait;
                return new FighterInputState { moveX = step < 0 && v.corner ? 0 : step * toward };
            }

            int choice = Roll(100);
            int rest = 12 - level * 4 + Roll(7);
            if (v.posture < 220 && v.gap > 1.45f && choice < 52)
                return Hold(false, 16 + Roll(10));
            if (v.gap > range + .20f)
            {
                if (v.gap > range + .82f && v.gap < 3.9f && choice < (close ? 49 : 22))
                {
                    Breathe(3);
                    return new FighterInputState { rangedPressed = true, moveX = toward };
                }
                return Advance(1, toward, 5 + Roll(4));
            }
            if (staff && v.gap < 1.29f && !v.corner && choice < 55)
                return Advance(-1, toward, 6 + Roll(5));

            if (pressCount == 0 && !v.enemyGuard && choice < (close ? 10 : 20))
            {
                pressCount = 1;
                if (v.hero == HeroId.WuYong && !v.corner) return Advance(-1, toward, 5 + Roll(4));
                return Hold(false, 6 + Roll(8));
            }
            pressCount = 0;

            if (v.enemyAir && v.gap < 1.74f && level > 0)
            {
                Breathe(rest);
                return new FighterInputState { weaponPressed = true, vertical = 1 };
            }
            if (v.enemyGuard && v.gap < 1.23f && level > 0 && choice < (close ? 44 : 18))
            {
                Breathe(rest);
                return new FighterInputState { quickThrowPressed = true, moveX = toward };
            }

            // 4. Launch a committed Sekiro 3-to-5-hit combo string (~70% chance at blade range)!
            if (choice < 72 || deflectCounterPending)
            {
                deflectCounterPending = false;
                StartChain(v.hero, level, Roll(100));
                FighterInputState opener = EmitChainMove(v.hero, chainPattern, 0, toward);
                chainStep = 1;
                chainCooldown = 3;
                lastAttack = MoveId.Jab;
                return opener;
            }

            Breathe(rest);
            MoveId attack;
            if (v.enemyGuard && !v.enemyLowGuard && choice < 88)
                attack = close ? MoveId.KickDown : MoveId.WeaponDown;
            else if (v.enemyGuard || v.enemyPosture < 260)
                attack = MoveId.Heavy;
            else if (staff)
                attack = v.gap < 1.29f ? MoveId.Kick : MoveId.WeaponForward;
            else if (greatsword)
                attack = MoveId.Heavy;
            else if (close)
                attack = MoveId.Kick;
            else
                attack = MoveId.WeaponForward;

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
