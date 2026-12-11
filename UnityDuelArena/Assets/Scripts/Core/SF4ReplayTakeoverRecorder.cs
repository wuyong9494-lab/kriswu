using System;
using UnityEngine;

namespace BladeRift.SF4
{
    public sealed class SF4ReplayTakeoverRecorder
    {
        public const int MaxMatchFrames = 60 * 105;
        public const int KeyframeIntervalTicks = 30;
        public const int KeyframeRingSize = 24;
        public const int TakeoverDurationTicks = 600;

        private readonly uint[] packedInputs = new uint[MaxMatchFrames];
        private readonly SF4RollbackWorldSnap[] keyframeRing = new SF4RollbackWorldSnap[KeyframeRingSize];
        private readonly bool[] keyframeValid = new bool[KeyframeRingSize];

        private int recordedFrames;
        private int takeoverCursorFrame;
        private int takeoverRemainingTicks;

        public bool IsTakeoverActive => takeoverRemainingTicks > 0;
        public int TakeoverRemainingTicks => takeoverRemainingTicks;
        public int RecordedFrames => recordedFrames;

        public void Reset()
        {
            recordedFrames = 0;
            takeoverCursorFrame = 0;
            takeoverRemainingTicks = 0;
            Array.Clear(keyframeValid, 0, KeyframeRingSize);
        }

        public static ushort PackSingleInput(in FighterInputState inp)
        {
            int mx = inp.moveX < 0 ? 1 : (inp.moveX > 0 ? 2 : 0);
            int vy = inp.vertical < 0 ? 1 : (inp.vertical > 0 ? 2 : 0);
            uint bits = (uint)(mx | (vy << 2));
            if (inp.weaponPressed) bits |= 1u << 4;
            if (inp.weaponHeldHeavy) bits |= 1u << 5;
            if (inp.kickPressed) bits |= 1u << 6;
            if (inp.rangedPressed) bits |= 1u << 7;
            if (inp.shadowPressed) bits |= 1u << 8;
            if (inp.guardHeld) bits |= 1u << 9;
            if (inp.assistHeld) bits |= 1u << 10;
            if (inp.impactPressed) bits |= 1u << 11;
            if (inp.modernSpecialPressed) bits |= 1u << 12;
            return (ushort)bits;
        }

        public static FighterInputState UnpackSingleInput(ushort bits)
        {
            int mxCode = bits & 0x3;
            int vyCode = (bits >> 2) & 0x3;
            return new FighterInputState
            {
                moveX = mxCode == 1 ? -1 : (mxCode == 2 ? 1 : 0),
                vertical = vyCode == 1 ? -1 : (vyCode == 2 ? 1 : 0),
                weaponPressed = (bits & (1 << 4)) != 0,
                weaponHeldHeavy = (bits & (1 << 5)) != 0,
                kickPressed = (bits & (1 << 6)) != 0,
                rangedPressed = (bits & (1 << 7)) != 0,
                shadowPressed = (bits & (1 << 8)) != 0,
                guardHeld = (bits & (1 << 9)) != 0,
                assistHeld = (bits & (1 << 10)) != 0,
                impactPressed = (bits & (1 << 11)) != 0,
                modernSpecialPressed = (bits & (1 << 12)) != 0
            };
        }

        public void RecordTick(in FighterInputState p1, in FighterInputState p2, in SF4RollbackWorldSnap currentSnap, bool captureKeyframe)
        {
            if (IsTakeoverActive || recordedFrames >= MaxMatchFrames) return;

            uint packedPair = (uint)PackSingleInput(in p1) | ((uint)PackSingleInput(in p2) << 16);
            packedInputs[recordedFrames] = packedPair;

            if (captureKeyframe || (recordedFrames % KeyframeIntervalTicks == 0))
            {
                int slot = (recordedFrames / KeyframeIntervalTicks) % KeyframeRingSize;
                var snapCopy = currentSnap;
                snapCopy.frame = recordedFrames;
                snapCopy.checksum = snapCopy.ComputeChecksum();
                keyframeRing[slot] = snapCopy;
                keyframeValid[slot] = true;
            }
            recordedFrames++;
        }

        public bool TryBegin10sTakeover(int rewindTicks, out SF4RollbackWorldSnap anchorSnap)
        {
            anchorSnap = default;
            if (recordedFrames < 15) return false;

            int desiredFrame = Mathf.Max(0, recordedFrames - Mathf.Clamp(rewindTicks, 30, 300));
            int bestSlot = -1;
            int bestDist = int.MaxValue;
            for (int i = 0; i < KeyframeRingSize; i++)
            {
                if (!keyframeValid[i]) continue;
                int f = keyframeRing[i].frame;
                if (f <= recordedFrames)
                {
                    int d = Mathf.Abs(f - desiredFrame);
                    if (d < bestDist)
                    {
                        bestDist = d;
                        bestSlot = i;
                    }
                }
            }
            if (bestSlot < 0) return false;

            anchorSnap = keyframeRing[bestSlot];
            takeoverCursorFrame = anchorSnap.frame;
            takeoverRemainingTicks = TakeoverDurationTicks;
            return true;
        }

        public FighterInputState StepTakeoverOpponentInput()
        {
            if (takeoverRemainingTicks <= 0) return default;
            takeoverRemainingTicks--;
            if (takeoverCursorFrame < recordedFrames)
            {
                ushort p2Bits = (ushort)((packedInputs[takeoverCursorFrame] >> 16) & 0xFFFFu);
                takeoverCursorFrame++;
                return UnpackSingleInput(p2Bits);
            }
            return default;
        }
    }
}
