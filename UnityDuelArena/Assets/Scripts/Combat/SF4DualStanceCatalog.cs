using System;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum Warrior20Archetype : byte
    {
        WuYong_Iaido = 0,
        XuXiao_Warlord = 1,
        SunDeng_Staff = 2,
        LiuQuanwei_Venom = 3,
        MoYuan_Puppeteer = 4,
        PeiLie_IronShield = 5,
        ShenQingni_Umbrella = 6,
        XiaoDuanhun_TwinHook = 7
    }

    public struct DualStanceModifiers
    {
        public Warrior20Archetype archetype;
        public int activeStance;
        public string stanceNameZh;
        public float moveSpeedMult;
        public float damageMult;
        public float postureShredMult;
        public bool hasHeavyGuardPoint;
        public bool hasPuppetCrossfireZone;
        public bool hasAirUmbrellaFloat;
      public bool hasAirUmbrellaGlide;
        public bool hasHookReturnPull;
    }

    public sealed class SF4DualStanceDirector
    {
        public const int StanceMorphPostureCost = 200;
        public const int StanceMorphPlusFrames = 3;

        private readonly Warrior20Archetype[] archetypes = new Warrior20Archetype[2];
        private readonly int[] stanceIdx = new int[2];
        private readonly int[] morphCooldownTicks = new int[2];
        private readonly float[] puppetAnchorX = new float[2];
        private readonly bool[] puppetDeployed = new bool[2];
public bool HasPuppetAnchor(int idx) => puppetDeployed[Mathf.Clamp(idx, 0, 1)];
        public float GetPuppetAnchorX(int idx) => puppetAnchorX[Mathf.Clamp(idx, 0, 1)];
public Warrior20Archetype GetArchetype(int idx) => archetypes[Mathf.Clamp(idx, 0, 1)];
public int GetActiveStance(int idx) => stanceIdx[Mathf.Clamp(idx, 0, 1)];
public int GetActiveOptionId(int idx, HeroId baseHero)
{
    int i = Mathf.Clamp(idx, 0, 1);
    int slot = Mathf.Clamp((int)baseHero, 0, 3);
    int chall = (int)archetypes[i] >= 4 ? 2 : 0;
    return slot * 4 + chall + (stanceIdx[i] & 1);
}
        
        public void ConfigureFighter(int idx, HeroId baseHero, int variantCode)
        {
            int i = Mathf.Clamp(idx, 0, 1);
            bool isChallenger = variantCode >= 2;
            archetypes[i] = ResolveArchetype(baseHero, isChallenger);
            stanceIdx[i] = (variantCode & 1);
            morphCooldownTicks[i] = 0;
            puppetDeployed[i] = false;
        }

        public static Warrior20Archetype ResolveArchetype(HeroId baseHero, bool challenger20)
        {
            if (!challenger20) return (Warrior20Archetype)((int)baseHero);
            switch (baseHero)
            {
                case HeroId.WuYong: return Warrior20Archetype.MoYuan_Puppeteer;
                case HeroId.XuXiao: return Warrior20Archetype.PeiLie_IronShield;
                case HeroId.SunDeng: return Warrior20Archetype.ShenQingni_Umbrella;
                default: return Warrior20Archetype.XiaoDuanhun_TwinHook;
            }
        }

        public void StepTick(int idx)
        {
            int i = Mathf.Clamp(idx, 0, 1);
            if (morphCooldownTicks[i] > 0) morphCooldownTicks[i]--;
        }

        public bool TryTriggerStanceMorph(int idx, ref int posture, float fighterPosX, int facing, out string calloutZh)
        {
            int i = Mathf.Clamp(idx, 0, 1);
            calloutZh = string.Empty;
            if (morphCooldownTicks[i] > 0 || posture < StanceMorphPostureCost) return false;

            posture -= StanceMorphPostureCost;
            stanceIdx[i] = 1 - stanceIdx[i];
            morphCooldownTicks[i] = 36;

            if (archetypes[i] == Warrior20Archetype.MoYuan_Puppeteer)
            {
                puppetDeployed[i] = stanceIdx[i] == 1;
                puppetAnchorX[i] = Mathf.Clamp(fighterPosX + facing * 1.65f, -4.2f, 4.2f);
            }

            var mods = GetCurrentModifiers(i, 1000, 1000);
            calloutZh = $"流派切换·{mods.stanceNameZh}！";
            return true;
        }

        public DualStanceModifiers GetCurrentModifiers(int idx, int currentHp, int maxHp)
        {
            int i = Mathf.Clamp(idx, 0, 1);
            int s = stanceIdx[i];
            var arch = archetypes[i];
            var m = new DualStanceModifiers
            {
                archetype = arch,
                activeStance = s,
                moveSpeedMult = 1f,
                damageMult = 1f,
                postureShredMult = 1f
            };

            switch (arch)
            {
                case Warrior20Archetype.WuYong_Iaido:
                    m.stanceNameZh = s == 0 ? "居合天律态" : "霸道雷狱态";
                    m.moveSpeedMult = s == 0 ? 1.04f : 0.96f;
                    m.damageMult = s == 0 ? 1.00f : 1.09f;
                    break;
                case Warrior20Archetype.XuXiao_Warlord:
                    m.stanceNameZh = s == 0 ? "重骑破阵态" : "轻刃游击态";
                    m.moveSpeedMult = s == 0 ? 0.98f : 1.10f;
                    m.postureShredMult = s == 0 ? 1.15f : 0.95f;
                    break;
                case Warrior20Archetype.SunDeng_Staff:
                    m.stanceNameZh = s == 0 ? "栖棍凌空态" : "疯魔扫堂态";
                    m.damageMult = s == 0 ? 1.00f : 1.08f;
                    m.moveSpeedMult = s == 0 ? 1.05f : 1.02f;
                    break;
                case Warrior20Archetype.LiuQuanwei_Venom:
                    m.stanceNameZh = s == 0 ? "诡毒暗刃态" : "狂兽血爪态";
                    m.damageMult = s == 0 ? 0.98f : 1.10f;
                    break;
                case Warrior20Archetype.MoYuan_Puppeteer:
                    m.stanceNameZh = s == 0 ? "墨鸢·悬丝银针" : "墨鸢·木甲夹击";
                    m.hasPuppetCrossfireZone = (s == 1);
                    m.moveSpeedMult = s == 0 ? 1.06f : 0.97f;
                    m.damageMult = s == 1 ? 1.12f : 1.00f;
                    break;
                case Warrior20Archetype.PeiLie_IronShield:
                    bool unshieldedBerserk = (s == 1) || (maxHp > 0 && currentHp * 100 <= maxHp * 40);
                    m.stanceNameZh = unshieldedBerserk ? "裴烈·弃盾巨锤" : "裴烈·玄铁盾卫";
                    m.hasHeavyGuardPoint = !unshieldedBerserk;
                    m.postureShredMult = unshieldedBerserk ? 1.38f : 1.12f;
                    m.damageMult = unshieldedBerserk ? 1.16f : 0.96f;
                    m.moveSpeedMult = unshieldedBerserk ? 1.08f : 0.90f;
                    break;
                case Warrior20Archetype.ShenQingni_Umbrella:
                    m.stanceNameZh = s == 0 ? "沈青霓·张伞御风" : "沈青霓·合伞刺剑";
                    m.hasAirUmbrellaFloat = (s == 0);
                    m.hasAirUmbrellaGlide = (s == 0);
                    m.moveSpeedMult = s == 0 ? 1.05f : 1.14f;
                    m.damageMult = s == 0 ? 0.97f : 1.11f;
                    break;
                case Warrior20Archetype.XiaoDuanhun_TwinHook:
                    m.stanceNameZh = s == 0 ? "萧断魂·离合双钩" : "萧断魂·锁链绞杀";
                    m.hasHookReturnPull = true;
                    m.postureShredMult = s == 1 ? 1.24f : 1.08f;
                    m.damageMult = s == 1 ? 1.10f : 1.02f;
                    break;
            }
            return m;
        }

        public bool CheckPuppetPincerBonus(int attackerIdx, float opponentPosX)
        {
            int i = Mathf.Clamp(attackerIdx, 0, 1);
            if (archetypes[i] != Warrior20Archetype.MoYuan_Puppeteer || !puppetDeployed[i]) return false;
            return Mathf.Abs(opponentPosX - puppetAnchorX[i]) <= 0.95f;
        }
    }
}
