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
            public ClashChoice held, pick, previous, lastWin;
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
                if (won) { wins++; lastWin = pick; }
                previous = pick;
                pick = ClashChoice.None;
                quality = 0;
            }
        }

        private Player left, right;
        private uint beatSeed;
        public int Phase => (ClashBindDurationTicks - activeBindTicks) % BeatTicks;
        public int P1Wins => left.wins;
        public int P2Wins => right.wins;
        public bool P1Locked => left.pick != ClashChoice.None;
        public int LastBeatWinner { get; private set; } = -1;
        private Vector3 bindMidpoint;

        private readonly Vector3[] torsoImpulseEuler = new Vector3[2];
        private readonly bool[] armorBattleWorn = new bool[2];

        public bool IsClashBindActive => activeBindTicks > 0;
        public int RemainingBindTicks => activeBindTicks;
        public Vector3 BindMidpoint => bindMidpoint;
        public bool IsArmorBattleWorn(int idx) => armorBattleWorn[Mathf.Clamp(idx, 0, 1)];
        public Vector3 GetTorsoHitImpulseEuler(int idx) => torsoImpulseEuler[Mathf.Clamp(idx, 0, 1)];
        public int ClashRemainingTicks => activeBindTicks;
        public float GetTorsoPitchDeg(int idx) => torsoImpulseEuler[Mathf.Clamp(idx, 0, 1)].x;
        public float GetTorsoYawTwistDeg(int idx) => torsoImpulseEuler[Mathf.Clamp(idx, 0, 1)].y;

        // Select an action and a single press time without inspecting human input.
        public FighterInputState BuildAIClashInput(int aiDifficulty, int aiFacing, int aiPosture, uint seed)
        {
            var inp = new FighterInputState();
            if (!IsClashBindActive) return inp;
            if (Phase == 0) beatSeed = seed;
            uint r = unchecked((beatSeed ^ (aiFacing > 0 ? 0xA3C5u : 0xB827u)) * 2654435761u);
            int spread = aiDifficulty <= 0 ? 4 : aiDifficulty == 1 ? 3 : 2;
            int press = Accent + (int)((r >> 5) % (uint)(2 * spread + 1)) - spread;
            if (Phase != press || (aiDifficulty <= 0 && r % 4u == 0)) return inp;
            int pick = (int)((r >> 18) % 3u);
            if (pick == 0 && aiPosture >= 220) inp.weaponPressed = true;
            else if (pick == 1) { inp.guardHeld = true; inp.moveX = aiFacing; }
            else inp.kickPressed = true;
            return inp;
        }

        private void ClearBeats()
        {
            left = right = default;
            LastBeatWinner = -1;
            beatSeed = 0;
        }

        public void ResetForRound()
        {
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
            if (!hasPrevSegments || !p1InActiveWeaponArc || !p2InActiveWeaponArc)
            {
                prevBase0 = curBase0; prevTip0 = curTip0;
                prevBase1 = curBase1; prevTip1 = curTip1;
                hasPrevSegments = true;
            }

            clashPoint = (curTip0 + curTip1) * 0.5f;
            if (cooldownTicks > 0) cooldownTicks--;

            bool triggered = false;
            if (activeBindTicks == 0 && cooldownTicks == 0 && p1InActiveWeaponArc && p2InActiveWeaponArc)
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
            ClashChoice winMove = res.winnerIdx == 0 ? left.lastWin : right.lastWin;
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
            return res;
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
