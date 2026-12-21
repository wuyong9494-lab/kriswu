using System;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum ClashChoice : byte
    {
        None = 0,
        OverpowerSlash = 1,
        SidestepDeflect = 2,
        PommelBreak = 3
    }

    public struct ClashResolutionResult
    {
        public bool resolved;
        public int winnerIdx;
        public ClashChoice p1Choice;
        public ClashChoice p2Choice;
        public int bonusStunTicks;
        public int postureCostWinner;
        public int postureRefundWinner;
        public int postureDamageLoser;
        public float knockbackSpeed;
        public bool signature;
        public string calloutZh;
    }

    public sealed class SF4BladeClashDirector
    {
        // Half-speed, 60 Hz simulation. A beat is 400 ms on screen.
        public const int BeatTicks = 12;
        public const int BeatCount = 3;
        public const int Accent = 7;
        public const int ClashBindDurationTicks = BeatTicks * BeatCount;
        public const int ClashCooldownTicksMax = 90;

        private Vector3 prevTip0, prevBase0;
        private Vector3 prevTip1, prevBase1;
        private bool hasPrevSegments;

        private int activeBindTicks;
        private int cooldownTicks;
        private struct Player
        {
            public ClashChoice held, pick, previous, firstWin, lastWin;
            public bool planned;
            public int pressTick;
            public ClashChoice plannedChoice;
            public int quality, wins;
            public void Read(in FighterInputState input, int posture, int phase)
            {
                ClashChoice command = DecodeChoice(in input, posture);
                bool fresh = command != ClashChoice.None && command != held;
                held = command;
                if (!fresh || pick != ClashChoice.None) return;
                pick = command;
                int miss = Math.Abs(phase - Accent);
                quality = (miss <= 1 ? 4 : miss <= 3 ? 3 : 2) - (command == previous ? 1 : 0);
            }

            public void EndBeat(bool won)
            {
                // A tied or lost beat reveals information without erasing the first mark.
                if (won)
                {
                    if (wins == 0) firstWin = pick;
                    lastWin = pick;
                    wins++;
                }
                planned = false;
                previous = pick;
                pick = ClashChoice.None;
                quality = 0;
            }
        }

        private Player left, right;
        private HeroId leftHero, rightHero;
        private bool hasHeroes;
        public ClashChoice LastP1Choice => left.previous;
        public ClashChoice LastP2Choice => right.previous;
        public ClashChoice P1FirstWin => left.firstWin;
        public ClashChoice P2FirstWin => right.firstWin;

        // A change of form during the freeze cannot rewrite the opponent's counter.
        public void ConfigureHeroes(HeroId p1, HeroId p2)
        {
            if (IsClashBindActive) return;
            leftHero = p1;
            rightHero = p2;
            hasHeroes = true;
        }

        public static void SignatureRoute(HeroId hero, out ClashChoice open, out ClashChoice finish)
        {
            switch (hero)
            {
                case HeroId.WuYong:
                    open = ClashChoice.SidestepDeflect;
                    finish = ClashChoice.OverpowerSlash;
                    break;
                case HeroId.XuXiao:
                    open = ClashChoice.OverpowerSlash;
                    finish = ClashChoice.PommelBreak;
                    break;
                case HeroId.SunDeng:
                    open = ClashChoice.PommelBreak;
                    finish = ClashChoice.SidestepDeflect;
                    break;
                case HeroId.LiuQuanwei:
                    open = ClashChoice.SidestepDeflect;
                    finish = ClashChoice.PommelBreak;
                    break;
                default:
                    open = finish = ClashChoice.None;
                    break;
            }
        }

        public int Phase => (ClashBindDurationTicks - activeBindTicks) % BeatTicks;
        public int P1Wins => left.wins;
        public int P2Wins => right.wins;
        public bool P1Locked => left.pick != ClashChoice.None;
        public int LastBeatWinner { get; private set; } = -1;
        private Vector3 bindMidpoint;

        private readonly Vector3[] torsoImpulseEuler = new Vector3[2];
        private readonly bool[] armorBattleWorn = new bool[2];

        public bool IsClashBindActive => activeBindTicks > 0;
        public bool ReadyForBind => cooldownTicks == 0 && activeBindTicks == 0;
        public int CooldownTicks => cooldownTicks;
        public int RemainingBindTicks => activeBindTicks;
        public Vector3 BindMidpoint => bindMidpoint;
        public bool IsArmorBattleWorn(int idx) => armorBattleWorn[Mathf.Clamp(idx, 0, 1)];
        public Vector3 GetTorsoHitImpulseEuler(int idx) => torsoImpulseEuler[Mathf.Clamp(idx, 0, 1)];
        public int ClashRemainingTicks => activeBindTicks;
        public float GetTorsoPitchDeg(int idx) => torsoImpulseEuler[Mathf.Clamp(idx, 0, 1)].x;
        public float GetTorsoYawTwistDeg(int idx) => torsoImpulseEuler[Mathf.Clamp(idx, 0, 1)].y;

        private static ClashChoice CounterTo(ClashChoice choice)
        {
            if (choice == ClashChoice.OverpowerSlash) return ClashChoice.PommelBreak;
            if (choice == ClashChoice.PommelBreak) return ClashChoice.SidestepDeflect;
            return ClashChoice.OverpowerSlash;
        }

        // Plan once per side per beat. Neither a later human tap nor the order
        // of the two AI calls can alter the decision. Only revealed marks count.
        public FighterInputState BuildAIClashInput(int aiDifficulty, int aiFacing, int aiPosture, uint seed, int aiIndex = 1)
        {
            var input = new FighterInputState();
            if (!IsClashBindActive) return input;
            bool p1 = aiIndex == 0;
            ref Player cpu = ref (p1 ? ref left : ref right);
            if (!cpu.planned)
            {
                var foe = p1 ? right : left;
                int beat = (ClashBindDurationTicks - activeBindTicks) / BeatTicks;
                uint r = unchecked((seed ^ (p1 ? 0xA3C5u : 0xB827u) ^ ((uint)beat * 0x85EBCA6Bu)) * 2654435761u);
                r ^= r >> 16;
                int spread = aiDifficulty <= 0 ? 4 : aiDifficulty == 1 ? 3 : 2;
                cpu.pressTick = Accent + (int)((r >> 5) % (uint)(2 * spread + 1)) - spread;
                var choice = (ClashChoice)(1 + (int)((r >> 18) % 3u));
                if (hasHeroes)
                {
                    SignatureRoute(p1 ? leftHero : rightHero, out var opener, out var finisher);
                    SignatureRoute(p1 ? rightHero : leftHero, out var theirOpener, out var theirFinisher);
                    int roll = (int)((r >> 9) % 100u);
                    // The rival may threaten a finisher, then bait its counter.
                    // Always leave a chance to play outside the obvious line.
                    bool threat = foe.firstWin != ClashChoice.None && foe.firstWin == theirOpener;
                    if (aiDifficulty >= 1 && threat && roll < (aiDifficulty >= 2 ? 36 : 20))
                        choice = CounterTo(theirFinisher);
                    else if (cpu.firstWin == opener && roll >= 36 && roll < 80)
                        choice = finisher;
                    else if (cpu.wins == 0 && cpu.previous != opener && roll >= 45 && roll < 75)
                        choice = opener;
                    else if (aiDifficulty >= 2 && foe.previous != ClashChoice.None && roll >= 80)
                        choice = CounterTo(foe.previous);
                }
                if (choice == ClashChoice.OverpowerSlash && aiPosture < 220)
                    choice = (r & 1u) == 0 ? ClashChoice.SidestepDeflect : ClashChoice.PommelBreak;
                cpu.plannedChoice = aiDifficulty <= 0 && r % 4u == 0 ? ClashChoice.None : choice;
                cpu.planned = true;
            }
            if (Phase != cpu.pressTick) return input;
            switch (cpu.plannedChoice)
            {
                case ClashChoice.OverpowerSlash: input.weaponPressed = true; break;
                case ClashChoice.SidestepDeflect: input.guardHeld = true; input.moveX = aiFacing < 0 ? -1 : 1; break;
                case ClashChoice.PommelBreak: input.kickPressed = true; break;
            }
            return input;
        }

        private void ClearBeats()
        {
            left = right = default;
            LastBeatWinner = -1;
        }

        public void ResetForRound()
        {
            hasHeroes = false;
            hasPrevSegments = false;
            activeBindTicks = 0;
            cooldownTicks = 0;
            ClearBeats();
            torsoImpulseEuler[0] = Vector3.zero;
            torsoImpulseEuler[1] = Vector3.zero;
            armorBattleWorn[0] = false;
            armorBattleWorn[1] = false;
        }

        public static float SubFrameCapsuleSweepDistance(
            Vector3 aBase0, Vector3 aTip0, Vector3 aBase1, Vector3 aTip1,
            Vector3 bBase0, Vector3 bTip0, Vector3 bBase1, Vector3 bTip1,
            out Vector3 closestMidpoint)
        {
            float bestDist = float.MaxValue;
            closestMidpoint = (aTip1 + bTip1) * 0.5f;
            for (int s = 1; s <= 4; s++)
            {
                float alpha = s * 0.25f;
                Vector3 p0 = Vector3.Lerp(aBase0, aBase1, alpha);
                Vector3 p1 = Vector3.Lerp(aTip0, aTip1, alpha);
                Vector3 q0 = Vector3.Lerp(bBase0, bBase1, alpha);
                Vector3 q1 = Vector3.Lerp(bTip0, bTip1, alpha);
                float d = SegmentToSegmentDistance(p0, p1, q0, q1, out Vector3 mid);
                if (d < bestDist)
                {
                    bestDist = d;
                    closestMidpoint = mid;
                }
            }
            return bestDist;
        }

        public bool TryDetectWeaponClash(
            Vector3 p1Pos, int p1Facing, bool p1InActiveWeaponArc,
            Vector3 p2Pos, int p2Facing, bool p2InActiveWeaponArc,
            out Vector3 clashPoint)
        {
            Vector3 curBase0 = p1Pos + new Vector3(p1Facing * 0.28f, 1.05f, 0f);
            Vector3 curTip0 = p1Pos + new Vector3(p1Facing * 1.18f, 1.16f, 0f);
            Vector3 curBase1 = p2Pos + new Vector3(p2Facing * 0.28f, 1.05f, 0f);
            Vector3 curTip1 = p2Pos + new Vector3(p2Facing * 1.18f, 1.16f, 0f);
            return TryDetectWeaponClashSegments(curBase0, curTip0, p1InActiveWeaponArc, curBase1, curTip1, p2InActiveWeaponArc, out clashPoint);
        }

        public bool TryDetectWeaponClashSegments(
            Vector3 curBase0, Vector3 curTip0, bool p1InActiveWeaponArc,
            Vector3 curBase1, Vector3 curTip1, bool p2InActiveWeaponArc,
            out Vector3 clashPoint)
        {
            // An absent attachment often reports a zero-length line at the
            // character origin. Do not turn that fallback into a clash.
            if (p1InActiveWeaponArc && !(Vector3.Distance(curBase0, curTip0) > .01f)) p1InActiveWeaponArc = false;
            if (p2InActiveWeaponArc && !(Vector3.Distance(curBase1, curTip1) > .01f)) p2InActiveWeaponArc = false;
            if (!hasPrevSegments || !p1InActiveWeaponArc || !p2InActiveWeaponArc)
            {
                prevBase0 = curBase0; prevTip0 = curTip0;
                prevBase1 = curBase1; prevTip1 = curTip1;
                hasPrevSegments = true;
            }

            clashPoint = (curTip0 + curTip1) * 0.5f;
            if (cooldownTicks > 0) cooldownTicks--;

            bool triggered = false;
            if (ReadyForBind && p1InActiveWeaponArc && p2InActiveWeaponArc)
            {
                float dist = SubFrameCapsuleSweepDistance(
                    prevBase0, prevTip0, curBase0, curTip0,
                    prevBase1, prevTip1, curBase1, curTip1,
                    out Vector3 mid);
                if (dist <= 0.21f)
                {
                    activeBindTicks = ClashBindDurationTicks;
                    cooldownTicks = ClashCooldownTicksMax;
                    ClearBeats();
                    bindMidpoint = mid;
                    clashPoint = mid;
                    triggered = true;
                }
            }

            prevBase0 = curBase0; prevTip0 = curTip0;
            prevBase1 = curBase1; prevTip1 = curTip1;
            // Do not sweep from an earlier idle, roll or teleport into a fresh contact.
            hasPrevSegments = !triggered && p1InActiveWeaponArc && p2InActiveWeaponArc;
            return triggered;
        }

        private static int Counter(ClashChoice a, ClashChoice b)
        {
            if (a == ClashChoice.None || b == ClashChoice.None || a == b) return 0;
            return (int)a % 3 + 1 == (int)b ? 1 : -1;
        }

        public ClashResolutionResult StepClashBind(in FighterInputState p1In, in FighterInputState p2In, int p1Posture, int p2Posture)
        {
            var res = new ClashResolutionResult { winnerIdx = -1 };
            if (!IsClashBindActive) return res;
            left.Read(in p1In, p1Posture, Phase);
            right.Read(in p2In, p2Posture, Phase);
            activeBindTicks--;
            if (Phase != 0) return res;

            int advantage = left.quality - right.quality + Counter(left.pick, right.pick);
            LastBeatWinner = advantage == 0 ? -1 : advantage > 0 ? 0 : 1;
            res.p1Choice = left.pick;
            res.p2Choice = right.pick;
            left.EndBeat(advantage > 0);
            right.EndBeat(advantage < 0);
            if (left.wins < 2 && right.wins < 2 && activeBindTicks > 0) return res;

            activeBindTicks = 0;
            res.resolved = true;
            if (left.wins == right.wins)
            {
                res.calloutZh = "平锋 · 各退一步";
                return res;
            }
            res.winnerIdx = left.wins > right.wins ? 0 : 1;
            var winner = res.winnerIdx == 0 ? left : right;
            ClashChoice winMove = winner.lastWin;
            res.knockbackSpeed = 2.4f;
            switch (winMove)
            {
                case ClashChoice.OverpowerSlash:
                    res.bonusStunTicks = 24;
                    res.postureCostWinner = 220;
                    res.calloutZh = "压刀 · 破势";
                    break;
                case ClashChoice.SidestepDeflect:
                    res.bonusStunTicks = 22;
                    res.postureCostWinner = 0;
                    res.calloutZh = "卸力 · 借势";
                    break;
                default:
                    res.bonusStunTicks = 28;
                    res.postureCostWinner = 120;
                    res.calloutZh = "撞柄 · 崩架";
                    break;
            }
            if (hasHeroes && winner.wins == 2)
            {
                var hero = res.winnerIdx == 0 ? leftHero : rightHero;
                SignatureRoute(hero, out var opener, out var finisher);
                if (winner.firstWin == opener && winner.lastWin == finisher)
                {
                    int ownGuard = res.winnerIdx == 0 ? p1Posture : p2Posture;
                    int theirGuard = res.winnerIdx == 0 ? p2Posture : p1Posture;
                    RewardRoute(ref res, hero, ownGuard, theirGuard);
                }
            }
            return res;
        }

        // No automatic damage. Two winning commands buy a different opening
        // for the player's next real attack. The base command still pays its cost.
        private static void RewardRoute(ref ClashResolutionResult res, HeroId hero, int ownGuard, int theirGuard)
        {
            res.signature = true;
            switch (hero)
            {
                case HeroId.WuYong:
                    res.calloutZh = "回锋 · 追斩";
                    res.knockbackSpeed = .85f;
                    res.bonusStunTicks = 33;
                    break;
                case HeroId.XuXiao:
                    res.calloutZh = "摧城 · 破架";
                    res.knockbackSpeed = 3.35f;
                    res.postureDamageLoser = Mathf.Clamp(theirGuard, 0, 270);
                    res.bonusStunTicks = 26;
                    break;
                case HeroId.SunDeng:
                    res.calloutZh = "游龙 · 回势";
                    res.knockbackSpeed = 6.6f;
                    res.postureRefundWinner = Mathf.Clamp(1000 - ownGuard, 0, 190);
                    res.bonusStunTicks = 22;
                    break;
                case HeroId.LiuQuanwei:
                    res.calloutZh = "擒刃 · 夺势";
                    res.knockbackSpeed = .8f;
                    res.bonusStunTicks = 26;
                    res.postureCostWinner = 0;
                    res.postureDamageLoser = Mathf.Min(Mathf.Clamp(theirGuard, 0, 150), Mathf.Clamp(1000 - ownGuard, 0, 150));
                    res.postureRefundWinner = res.postureDamageLoser;
                    break;
            }
        }

        public void TriggerHitPoseImpulse(int defenderIdx, int attackerFacing, bool highHit, bool lowHit, bool heavyHit)
        {
            int idx = Mathf.Clamp(defenderIdx, 0, 1);
            float mag = heavyHit ? 16f : 9.5f;
            float pitch = highHit ? -mag : (lowHit ? mag * 0.65f : -mag * 0.45f);
            float yaw = attackerFacing * (heavyHit ? 14f : 8f);
            float roll = -attackerFacing * (lowHit ? 10f : 5f);
            torsoImpulseEuler[idx] = new Vector3(pitch, yaw, roll);
        }

        public bool StepTorsoImpulseAndBattleWear(int idx, int hp, int maxHp, float dt)
        {
            int i = Mathf.Clamp(idx, 0, 1);
            torsoImpulseEuler[i] = Vector3.MoveTowards(torsoImpulseEuler[i], Vector3.zero, 95f * dt);
            if (!armorBattleWorn[i] && maxHp > 0 && hp > 0 && hp * 100 <= maxHp * 35)
            {
                armorBattleWorn[i] = true;
                return true;
            }
            return false;
        }

        private static ClashChoice DecodeChoice(in FighterInputState inp, int posture)
        {
            if ((inp.weaponHeldHeavy || inp.weaponPressed) && posture >= 220)
                return ClashChoice.OverpowerSlash;
            if (inp.clashDeflectPressed || (inp.guardHeld && inp.moveX != 0))
                return ClashChoice.SidestepDeflect;
            if (inp.kickPressed || inp.impactPressed || inp.modernSpecialPressed)
                return ClashChoice.PommelBreak;
            return ClashChoice.None;
        }

        private static float SegmentToSegmentDistance(Vector3 p1, Vector3 q1, Vector3 p2, Vector3 q2, out Vector3 midpoint)
        {
            Vector3 d1 = q1 - p1;
            Vector3 d2 = q2 - p2;
            Vector3 r = p1 - p2;
            float a = Vector3.Dot(d1, d1);
            float e = Vector3.Dot(d2, d2);
            float f = Vector3.Dot(d2, r);
            float s, t;

            if (a <= 1e-6f && e <= 1e-6f)
            {
                midpoint = (p1 + p2) * 0.5f;
                return Vector3.Distance(p1, p2);
            }
            if (a <= 1e-6f)
            {
                s = 0f;
                t = Mathf.Clamp01(f / e);
            }
            else
            {
                float c = Vector3.Dot(d1, r);
                if (e <= 1e-6f)
                {
                    t = 0f;
                    s = Mathf.Clamp01(-c / a);
                }
                else
                {
                    float b = Vector3.Dot(d1, d2);
                    float denom = a * e - b * b;
                    s = denom != 0f ? Mathf.Clamp01((b * f - c * e) / denom) : 0f;
                    t = (b * s + f) / e;
                    if (t < 0f) { t = 0f; s = Mathf.Clamp01(-c / a); }
                    else if (t > 1f) { t = 1f; s = Mathf.Clamp01((b - c) / a); }
                }
            }
            Vector3 c1 = p1 + d1 * s;
            Vector3 c2 = p2 + d2 * t;
            midpoint = (c1 + c2) * 0.5f;
            return Vector3.Distance(c1, c2);
        }
    }
}
