using System;
using System.Text;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum FrameCellKind : byte
    {
        Idle = 0,
        Startup = 1,
        Active = 2,
        Recovery = 3,
        HitOrBlockStun = 4,
        ParryWindow = 5,
        ArmorOrImpact = 6
    }

    public sealed class SF4FrameMeter
    {
        public const int WindowLength = 40;
        private readonly FrameCellKind[] p1Ring = new FrameCellKind[WindowLength];
        private readonly FrameCellKind[] p2Ring = new FrameCellKind[WindowLength];
        private int writeHead;
        private int idleStreakTicks;
        private int lastAdvantageP1;
        private readonly StringBuilder sb = new StringBuilder(WindowLength);

        public bool Enabled { get; set; }
        public int AdvantageP1 => lastAdvantageP1;

        public void Reset()
        {
            Array.Clear(p1Ring, 0, WindowLength);
            Array.Clear(p2Ring, 0, WindowLength);
            writeHead = 0;
            idleStreakTicks = 0;
            lastAdvantageP1 = 0;
        }

        public void RecordTick(FrameCellKind p1Kind, FrameCellKind p2Kind, int p1Busy, int p2Busy)
        {
            if (!Enabled) return;
            if (p1Kind == FrameCellKind.Idle && p2Kind == FrameCellKind.Idle)
            {
                idleStreakTicks++;
                if (idleStreakTicks == 45)
                {
                    Array.Clear(p1Ring, 0, WindowLength);
                    Array.Clear(p2Ring, 0, WindowLength);
                    writeHead = 0;
                }
            }
            else
            {
                if (idleStreakTicks >= 45)
                {
                    Array.Clear(p1Ring, 0, WindowLength);
                    Array.Clear(p2Ring, 0, WindowLength);
                    writeHead = 0;
                }
                idleStreakTicks = 0;
                p1Ring[writeHead] = p1Kind;
                p2Ring[writeHead] = p2Kind;
                writeHead = (writeHead + 1) % WindowLength;
            }
            if (p1Busy > 0 || p2Busy > 0) lastAdvantageP1 = p2Busy - p1Busy;
        }

        public string ExportCells(bool forP1)
        {
            sb.Clear();
            var src = forP1 ? p1Ring : p2Ring;
            for (int i = 0; i < WindowLength; i++)
            {
                sb.Append((char)('0' + (int)src[(writeHead + i) % WindowLength]));
            }
            return sb.ToString();
        }
    }
}
