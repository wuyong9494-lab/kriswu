using UnityEngine;

namespace BladeRift.SF4
{
    public enum ArenaWeatherAct : byte
    {
        Act1_TwilightMist = 1,
        Act2_MonsoonThunderRain = 2,
        Act3_CrimsonRiftFracture = 3
    }

    public sealed class SF4DynamicStageDirector
    {
        public ArenaWeatherAct CurrentAct { get; private set; } = ArenaWeatherAct.Act1_TwilightMist;
        public float WetFloorSpecular { get; private set; } = 0.18f;
        public Color AmbientSkyTint { get; private set; } = new Color(0.56f, 0.62f, 0.78f, 1f);
        public float ThunderFlashIntensity { get; private set; }
        private int thunderCooldownTicks = 240;

        public ArenaWeatherAct EvaluateAct(int roundNumber, int roundsToWin, int p1Wins, int p2Wins, float minFighterHpRatio)
        {
            bool isMatchPoint = (p1Wins >= roundsToWin - 1 && p2Wins >= roundsToWin - 1) || minFighterHpRatio <= 0.25f;
            if (isMatchPoint && roundNumber >= 2)
            {
                CurrentAct = ArenaWeatherAct.Act3_CrimsonRiftFracture;
                WetFloorSpecular = 0.86f;
                AmbientSkyTint = new Color(0.92f, 0.30f, 0.36f, 1f);
            }
            else if (roundNumber >= 2)
            {
                CurrentAct = ArenaWeatherAct.Act2_MonsoonThunderRain;
                WetFloorSpecular = 0.74f;
                AmbientSkyTint = new Color(0.36f, 0.58f, 0.88f, 1f);
            }
            else
            {
                CurrentAct = ArenaWeatherAct.Act1_TwilightMist;
                WetFloorSpecular = 0.22f;
                AmbientSkyTint = new Color(0.62f, 0.66f, 0.80f, 1f);
            }
            return CurrentAct;
        }

        public bool StepWeatherTick(float dt)
        {
            if (ThunderFlashIntensity > 0f)
                ThunderFlashIntensity = Mathf.MoveTowards(ThunderFlashIntensity, 0f, 3.8f * dt);
            if (CurrentAct == ArenaWeatherAct.Act1_TwilightMist) return false;
            if (thunderCooldownTicks > 0)
            {
                thunderCooldownTicks--;
                return false;
            }
            thunderCooldownTicks = CurrentAct == ArenaWeatherAct.Act3_CrimsonRiftFracture ? 210 : 340;
            ThunderFlashIntensity = 1.0f;
            return true;
        }
    }
}
