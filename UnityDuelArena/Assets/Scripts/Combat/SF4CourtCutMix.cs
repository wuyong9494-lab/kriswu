namespace BladeRift.SF4
{
    // One edge transient and one body on the collision tick. Pitched steel
    // identifies the target material without replaying a blocked-hit cue.
    internal readonly struct SF4CourtCutMix
    {
        internal readonly string Body;
        internal readonly float BodyLevel, BodyRate, EdgeLevel, EdgeRate;
        internal readonly bool Hurt;

        internal SF4CourtCutMix(bool armored, bool heavy, bool finish, bool critical,
            bool high, int combo, float pitch)
        {
            Body = finish ? "hitHeavy" : critical ? "criticalHit" :
                high ? "headHit" : heavy ? "hitHeavy" : "hitLight";
            BodyLevel = finish ? .89f : critical ? .81f : heavy ? .77f : .68f;
            BodyRate = finish ? .82f : heavy ? .91f * pitch : pitch;
            EdgeLevel = (finish ? .74f : heavy ? .65f : .57f) * (armored ? 1f : .76f);
            EdgeRate = (finish ? .86f : heavy ? .93f : pitch) * (armored ? 1.06f : .94f);
            Hurt = !armored && (combo >= 2 || heavy || finish || critical);
        }

        internal void Play(SF4NativeBridge bridge, float pan, float hurtPitch)
        {
            if (bridge == null) return;
            bridge.EmitSound("odachiSlice", EdgeLevel, pan, EdgeRate);
            bridge.EmitSound(Body, BodyLevel, pan, BodyRate);
            if (Hurt) bridge.ScheduleSound("vocalHurt", .64f, pan, hurtPitch, .075f);
        }
    }
}
