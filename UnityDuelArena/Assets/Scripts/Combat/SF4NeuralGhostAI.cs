using System;
using UnityEngine;

namespace BladeRift.SF4
{
    [Serializable]
    public struct GhostSoulProfile
    {
        public float closeRangeRatio;
        public float forwardParryRate;
        public float aggressionRate;
        public float lowMixupRatio;
        public float cornerImpactRate;

        public static GhostSoulProfile DefaultBalanced => new GhostSoulProfile
        {
            closeRangeRatio = 0.48f,
            forwardParryRate = 0.35f,
            aggressionRate = 0.52f,
            lowMixupRatio = 0.30f,
            cornerImpactRate = 0.42f
        };

        public int Pack30Bit()
        {
            int c0 = Mathf.Clamp(Mathf.RoundToInt(closeRangeRatio * 63f), 0, 63);
            int c1 = Mathf.Clamp(Mathf.RoundToInt(forwardParryRate * 63f), 0, 63);
            int c2 = Mathf.Clamp(Mathf.RoundToInt(aggressionRate * 63f), 0, 63);
            int c3 = Mathf.Clamp(Mathf.RoundToInt(lowMixupRatio * 63f), 0, 63);
            int c4 = Mathf.Clamp(Mathf.RoundToInt(cornerImpactRate * 63f), 0, 63);
            return c0 | (c1 << 6) | (c2 << 12) | (c3 << 18) | (c4 << 24);
        }

        public static GhostSoulProfile Unpack30Bit(int code)
        {
            if (code <= 0) return DefaultBalanced;
            return new GhostSoulProfile
            {
                closeRangeRatio = ((code) & 63) / 63f,
                forwardParryRate = ((code >> 6) & 63) / 63f,
                aggressionRate = ((code >> 12) & 63) / 63f,
                lowMixupRatio = ((code >> 18) & 63) / 63f,
                cornerImpactRate = ((code >> 24) & 63) / 63f
            };
        }
    }

    public sealed class SF4NeuralGhostAI
    {
        private int totalObservedTicks;
        private int closeTicks;
        private int attackPresses;
        private int lowAttacks;
        private int parryAttempts;
        private int incomingThreatOpportunities;
        private int cornerImpacts;

        private GhostSoulProfile activeGhost = GhostSoulProfile.DefaultBalanced;
        private uint deterministicRng = 0x9E3779B9u;
        private int actionHoldTicks;
        private FighterInputState latchedInput;
        private int threatObservedTicks;

        public GhostSoulProfile ActiveGhost => activeGhost;

        public void LoadGhostCode(int packed30Bit)
        {
            activeGhost = GhostSoulProfile.Unpack30Bit(packed30Bit);
        }

        public void ObserveHumanTick(in FighterInputState p1In, int p1Facing, float dist, bool opponentAttacking, bool nearCorner)
        {
            totalObservedTicks++;
            if (dist < 1.25f) closeTicks++;
            if (p1In.weaponPressed || p1In.kickPressed || p1In.weaponHeldHeavy)
            {
                attackPresses++;
                if (p1In.vertical < 0) lowAttacks++;
                if (nearCorner && (p1In.impactPressed || p1In.weaponHeldHeavy)) cornerImpacts++;
            }
            if (opponentAttacking)
            {
                incomingThreatOpportunities++;
                if (p1In.guardHeld && p1In.moveX == p1Facing) parryAttempts++;
            }
        }

        public GhostSoulProfile ExportLearnedHumanProfile()
        {
            if (totalObservedTicks < 60) return GhostSoulProfile.DefaultBalanced;
            return new GhostSoulProfile
            {
                closeRangeRatio = Mathf.Clamp01((float)closeTicks / totalObservedTicks),
                forwardParryRate = incomingThreatOpportunities > 0
                    ? Mathf.Clamp01((float)parryAttempts / Mathf.Max(1, incomingThreatOpportunities) * 2.2f)
                    : 0.30f,
                aggressionRate = Mathf.Clamp01((float)attackPresses / (totalObservedTicks / 24f)),
                lowMixupRatio = attackPresses > 0 ? Mathf.Clamp01((float)lowAttacks / attackPresses) : 0.25f,
                cornerImpactRate = attackPresses > 0 ? Mathf.Clamp01((float)cornerImpacts / Mathf.Max(1, attackPresses) * 2.5f) : 0.35f
            };
        }

        public FighterInputState EvaluateGhostInput(
            int ghostFacing,
            float dist,
            bool opponentAttacking,
            bool opponentNearCorner,
            int ghostEnergy,
            bool opponentAttackIsLow = false)
        {
            if (opponentAttacking) threatObservedTicks++;
            else threatObservedTicks = 0;

            if (actionHoldTicks > 0)
            {
                actionHoldTicks--;
                return latchedInput;
            }

            float r1 = NextFloat01();
            float r2 = NextFloat01();
            var inp = new FighterInputState();

            // Fair human-like 14-frame (~233ms) visual reaction gate: zero Frame-1 input reading!
            if (opponentAttacking && threatObservedTicks >= 14 && dist <= 1.75f)
            {
                if (r1 < activeGhost.forwardParryRate * 0.55f)
                {
                    inp.moveX = ghostFacing;
                    inp.guardHeld = true;
                    latchedInput = inp;
                    actionHoldTicks = 4;
                    return inp;
                }
                if (r1 < 0.78f)
                {
                    inp.moveX = -ghostFacing;
                    inp.vertical = opponentAttackIsLow ? -1 : 0;
                    inp.guardHeld = true;
                    latchedInput = inp;
                    actionHoldTicks = 8;
                    return inp;
                }
            }

            float desiredDist = Mathf.Lerp(1.85f, 1.10f, activeGhost.closeRangeRatio);
            if (dist > desiredDist + 0.18f) inp.moveX = ghostFacing;
            else if (dist < desiredDist - 0.22f) inp.moveX = -ghostFacing;

            if (dist <= 1.65f && r2 < (0.12f + activeGhost.aggressionRate * 0.30f))
            {
                if (opponentNearCorner && NextFloat01() < activeGhost.cornerImpactRate * 0.55f)
                {
                    inp.impactPressed = true;
                    inp.weaponHeldHeavy = true;
                    inp.guardHeld = true;
                }
                else if (ghostEnergy >= 100 && NextFloat01() < 0.22f)
                {
                    inp.ultimatePressed = true;
                }
                else if (NextFloat01() < activeGhost.lowMixupRatio)
                {
                    inp.vertical = -1;
                    inp.kickPressed = true;
                }
                else
                {
                    inp.weaponPressed = true;
                }
                latchedInput = inp;
                actionHoldTicks = 6;
            }
            return inp;
        }

        private float NextFloat01()
        {
            deterministicRng ^= deterministicRng << 13;
            deterministicRng ^= deterministicRng >> 17;
            deterministicRng ^= deterministicRng << 5;
            return (deterministicRng & 0x00FFFFFFu) / 16777216f;
        }
    }
}
