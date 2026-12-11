using System;
using System.Collections.Generic;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum RiftTowerRelicId
    {
        RazorTipEdge = 1,
        IronParryGrace = 2,
        RiftFlowRegen = 3,
        WallBreakerSeal = 4,
        VenomLeechFang = 5,
        ThunderCadence = 6,
        VanguardBanner = 7,
        BurnoutPhoenix = 8,
        CounterSurge = 9,
        ShadowStepBoots = 10,
        GlassBladeOath = 11,
        SecondWindCore = 12
    }

    public sealed class SF4RiftTowerDirector
    {
        private readonly List<RiftTowerRelicId> activeRelics = new List<RiftTowerRelicId>(12);
        public int CurrentFloor { get; private set; } = 1;
        public int RunScore { get; private set; }
        private int runSeed;
        private bool secondWindUsed;

        public void StartNewRun(int seed)
        {
            runSeed = seed == 0 ? Environment.TickCount : seed;
            CurrentFloor = 1;
            RunScore = 0;
            secondWindUsed = false;
            activeRelics.Clear();
        }

        public RiftTowerRelicId[] RollThreeChoices()
        {
            var pool = new List<RiftTowerRelicId>((RiftTowerRelicId[])Enum.GetValues(typeof(RiftTowerRelicId)));
            for (int i = 0; i < activeRelics.Count; i++) pool.Remove(activeRelics[i]);
            var rng = new System.Random(runSeed ^ (CurrentFloor * 7919));
            var picks = new List<RiftTowerRelicId>(3);
            while (picks.Count < 3 && pool.Count > 0)
            {
                int idx = rng.Next(pool.Count);
                picks.Add(pool[idx]);
                pool.RemoveAt(idx);
            }
            return picks.ToArray();
        }

        public void SelectRelic(RiftTowerRelicId relic)
        {
            if (!activeRelics.Contains(relic)) activeRelics.Add(relic);
        }

        public void CompleteFloor(float hpRatio, int parries, int secondsLeft)
        {
            RunScore += 1000 * CurrentFloor + Mathf.RoundToInt(hpRatio * 600f) + parries * 250 + Mathf.Max(0, secondsLeft) * 15;
            CurrentFloor++;
            secondWindUsed = false;
        }

        public bool TryConsumeSecondWind()
        {
            if (secondWindUsed || !activeRelics.Contains(RiftTowerRelicId.SecondWindCore)) return false;
            secondWindUsed = true;
            return true;
        }
    }
}
