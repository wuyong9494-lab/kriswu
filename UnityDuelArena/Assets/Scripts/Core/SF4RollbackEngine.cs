using System;
using UnityEngine;

namespace BladeRift.SF4
{
    [Serializable]
    public struct SF4RollbackFighterSnap
    {
        public float posX, posY, velX, velY;
        public int facing, hp, posture, venomGreyHp, burnoutTicks;
        public int moveId, moveAge, stunTicks, kdTicks, warSpirit;
    }

    [Serializable]
    public struct SF4RollbackWorldSnap
    {
        public int frame;
        public int hitStopTicks;
        public SF4RollbackFighterSnap p1;
        public SF4RollbackFighterSnap p2;
        public uint checksum;

        public uint ComputeChecksum()
        {
            uint h = 2166136261u;
            h = (h ^ (uint)frame) * 16777619u;
            h = (h ^ (uint)p1.hp) * 16777619u;
            h = (h ^ (uint)p2.hp) * 16777619u;
            h = (h ^ (uint)Mathf.RoundToInt(p1.posX * 1000f)) * 16777619u;
            h = (h ^ (uint)Mathf.RoundToInt(p2.posX * 1000f)) * 16777619u;
            return h;
        }
    }

    public sealed class SF4RollbackEngine
    {
        public const int MaxRollbackFrames = 8;
        private readonly SF4RollbackWorldSnap[] ring = new SF4RollbackWorldSnap[MaxRollbackFrames];
        private readonly bool[] valid = new bool[MaxRollbackFrames];
        public int InputDelayFrames { get; set; } = 1;
        public int TotalRollbacks { get; private set; }

        public void Reset(int delayFrames = 1)
        {
            Array.Clear(valid, 0, MaxRollbackFrames);
            InputDelayFrames = Mathf.Clamp(delayFrames, 0, 3);
            TotalRollbacks = 0;
        }

        public uint StoreSnapshot(SF4RollbackWorldSnap snap)
        {
            int slot = ((snap.frame % MaxRollbackFrames) + MaxRollbackFrames) % MaxRollbackFrames;
            snap.checksum = snap.ComputeChecksum();
            ring[slot] = snap;
            valid[slot] = true;
            return snap.checksum;
        }

        public bool TryGetSnapshot(int frame, out SF4RollbackWorldSnap snap)
        {
            int slot = ((frame % MaxRollbackFrames) + MaxRollbackFrames) % MaxRollbackFrames;
            if (valid[slot] && ring[slot].frame == frame)
            {
                TotalRollbacks++;
                snap = ring[slot];
                return true;
            }
            snap = default;
            return false;
        }

        public static int RecommendDelayFramesForRttMs(int rttMs, int jitterMs) { if (rttMs <= 48 && jitterMs <= 12) return 0; if (rttMs <= 95) return 1; if (rttMs <= 140) return 2; return 3; }
    }
}
