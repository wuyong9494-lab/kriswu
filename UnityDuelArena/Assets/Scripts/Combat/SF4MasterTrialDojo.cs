using System;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum MasterTrialEventType
    {
        FixedParrySuccess,
        BladeTipSweetspotHit,
        WhiffPunishCounter,
        RiftRushCancelLink,
        RiftImpactWallSplat,
        ModernAssistToImpact,
        SunDengPerchShatter,
        LiuVenomAggressiveCure,
        WuYongThreeMarkThunder,
        XuXiaoFullWarSpiritBreak,
        BurnoutSurvivalBlock,
        ThreeHitMasterCombo
    }

    [Serializable]
    public struct MasterTrialStage
    {
        public int stageIndex;
        public string titleZh;
        public string inputPromptZh;
        public MasterTrialEventType targetEvent;
        public int requiredCount;
    }

    public sealed class SF4MasterTrialDojo
    {
        public static readonly MasterTrialStage[] Stages = new MasterTrialStage[]
        {
            new MasterTrialStage { stageIndex = 1, titleZh = "第一试·迎刃识破", inputPromptZh = "落刃瞬间【→前 + 防】", targetEvent = MasterTrialEventType.FixedParrySuccess, requiredCount = 3 },
            new MasterTrialStage { stageIndex = 2, titleZh = "第二试·刃尖甜蜜点", inputPromptZh = "兵刃前端 25% 命中 (1.14x)", targetEvent = MasterTrialEventType.BladeTipSweetspotHit, requiredCount = 3 },
            new MasterTrialStage { stageIndex = 3, titleZh = "第三试·差合确反", inputPromptZh = "诱空后 20f 内反击 (+6F)", targetEvent = MasterTrialEventType.WhiffPunishCounter, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 4, titleZh = "第四试·踏影突进取消", inputPromptZh = "命中瞬间双击【→→】续连", targetEvent = MasterTrialEventType.RiftRushCancelLink, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 5, titleZh = "第五试·版边破势震墙", inputPromptZh = "版边发动【重击+防 / LB】", targetEvent = MasterTrialEventType.RiftImpactWallSplat, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 6, titleZh = "第六试·现代辅助转破势", inputPromptZh = "现代模式【LT】确认接破势斩", targetEvent = MasterTrialEventType.ModernAssistToImpact, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 7, titleZh = "第七试·栖棍断棍博弈", inputPromptZh = "重击打断孙登栖棍态", targetEvent = MasterTrialEventType.SunDengPerchShatter, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 8, titleZh = "第八试·以攻代守解毒", inputPromptZh = "中蛇毒灰血时主动命中回血", targetEvent = MasterTrialEventType.LiuVenomAggressiveCure, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 9, titleZh = "第九试·天律目押雷罚", inputPromptZh = "吴庸收刃目押叠满 3 层印记", targetEvent = MasterTrialEventType.WuYongThreeMarkThunder, requiredCount = 1 },
            new MasterTrialStage { stageIndex = 10, titleZh = "第十试·满战意破防斩", inputPromptZh = "徐骁前压满 3 层战意破防", targetEvent = MasterTrialEventType.XuXiaoFullWarSpiritBreak, requiredCount = 1 },
            new MasterTrialStage { stageIndex = 11, titleZh = "第十一试·气绝绝境识破", inputPromptZh = "Burnout 气绝期成功迎刃识破", targetEvent = MasterTrialEventType.BurnoutSurvivalBlock, requiredCount = 2 },
            new MasterTrialStage { stageIndex = 12, titleZh = "第十二试·刀道宗师终极连", inputPromptZh = "识破 -> 刃尖重斩 -> 突进取消 -> 终结", targetEvent = MasterTrialEventType.ThreeHitMasterCombo, requiredCount = 1 }
        };

        private int activeIndex = -1;
        private int progress;
        private readonly bool[] cleared = new bool[12];

        public bool IsActive => activeIndex >= 0 && activeIndex < Stages.Length;
        public int ActiveProgress => progress;
        public int ActiveStageNumber => IsActive ? Stages[activeIndex].stageIndex : 0;
        public int ActiveTargetCount => IsActive ? Stages[activeIndex].requiredCount : 0;
        public MasterTrialStage ActiveStage => IsActive ? Stages[activeIndex] : default;

        public int ClearedBitmask
        {
            get
            {
                int mask = 0;
                for (int i = 0; i < cleared.Length; i++)
                {
                    if (cleared[i]) mask |= (1 << i);
                }
                return mask;
            }
        }

        public void StartStage(int stageNumber)
        {
            activeIndex = Mathf.Clamp(stageNumber - 1, 0, Stages.Length - 1);
            progress = 0;
        }

        public void StopTrial()
        {
            activeIndex = -1;
            progress = 0;
        }

        public bool ReportEvent(MasterTrialEventType evt)
        {
            if (!IsActive || Stages[activeIndex].targetEvent != evt) return false;
            progress++;
            if (progress >= Stages[activeIndex].requiredCount)
            {
                cleared[activeIndex] = true;
                return true;
            }
            return false;
        }
    }
}
