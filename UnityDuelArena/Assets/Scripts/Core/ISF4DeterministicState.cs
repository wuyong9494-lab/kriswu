using System;

namespace BladeRift.SF4
{
    /// <summary>
    /// Value-type deterministic combat state snapshot for v1.1 GGPO rollback netcode and deterministic replay verification.
    /// Zero UnityEngine.Object references and zero managed heap allocations per tick.
    /// </summary>
    [Serializable]
    public struct SF4FighterSimSnapshot
    {
        public float posX;
        public float posY;
        public float velX;
        public float velY;
        public float facing;
        public int health;
        public int maxHealth;
        public int energy;
        public int guardMeter;
        public MoveId currentMove;
        public int moveAge;
        public int moveChargeTicks;
        public int moveHitsLanded;
        public int stunTicks;
        public int knockdownTicks;
        public int dizzyTicks;
        public int invulnTicks;
        public int parryWindowTicks;
        public int parryCooldownTicks;
        public int guardLockoutTicks;
        public bool isGuarding;
        public bool isCrouching;
        public bool isBeastForm;
        public bool isMonkeyPerched;
        public bool moveConnected;
        public int catchTicks, catchCooldown, replyWindow;
        public bool manualGuard, strongCatch, courtReply, replyLanded;
        public bool courtBladeRecoil;
        public PerilousKind activePerilous;
        public bool isCombatArtActive;
        public bool isDeathblowActive;
        public int chainPressureRemaining;
    }

    [Serializable]
    public struct SF4SimSnapshot
    {
        public int frame;
        public SF4CourtTempo tempoP1, tempoP2;
        public SF4CourtOpponent planP1, planP2;
        public bool armedP1, armedP2;
        public int deflections, blocks, breaks, crossings, precise, replyHits;
        public int deflectStreakP1, deflectStreakP2, p2PerilousSeq;
        public int roundNumber;
        public int roundTimerTicks;
        public int hitStopTicks;
        public uint rngState;
        public int p1Wins;
        public int p2Wins;
        public SF4FighterSimSnapshot p1;
        public SF4FighterSimSnapshot p2;

        public uint ComputeFnv1aChecksum()
        {
            unchecked
            {
                uint h = 2166136261u;
                void Mix(int v) { h ^= (uint)v; h *= 16777619u; }
                Mix(frame);
                Mix(roundNumber);
                Mix(roundTimerTicks);
                Mix(hitStopTicks);
                Mix((int)rngState);
                Mix(p1Wins);
                Mix(p2Wins);
                Mix(deflectStreakP1);
                Mix(deflectStreakP2);
                Mix(p2PerilousSeq);
                Mix(Math.Sign(p1.facing));
                Mix((int)(p1.posX * 1000f));
                Mix((int)(p1.posY * 1000f));
                Mix(p1.health);
                Mix(p1.energy);
                Mix(p1.guardMeter);
                Mix((int)p1.currentMove);
                Mix(p1.moveAge);
                Mix(p1.stunTicks);
                Mix((int)p1.activePerilous);
                Mix(p1.chainPressureRemaining);
                Mix(Math.Sign(p2.facing));
                Mix((int)(p2.posX * 1000f));
                Mix((int)(p2.posY * 1000f));
                Mix(p2.health);
                Mix(p2.energy);
                Mix(p2.guardMeter);
                Mix((int)p2.currentMove);
                Mix(p2.moveAge);
                Mix(p2.stunTicks);
                Mix((int)p2.activePerilous);
                Mix(p2.chainPressureRemaining);
                return h;
            }
        }
    }

    public interface ISF4DeterministicSim
    {
        SF4SimSnapshot CaptureDeterministicSnapshot();
        void RestoreDeterministicSnapshot(in SF4SimSnapshot snapshot);
    }
}
