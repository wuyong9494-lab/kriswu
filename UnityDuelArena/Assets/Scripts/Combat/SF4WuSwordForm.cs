using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Timing constants and blade-wake profiles for Wu Yong's unified local-space rig.
    /// Hardcoded world-space quaternion override tables were retired after unifying
    /// canonical and WuView_* animation tracks in DuelChar_wuYong.glb.
    /// </summary>
    internal static class SF4WuSwordForm
    {
        internal const float BraceSeconds = 3f / 60f;
        internal const float ChestSeconds = 4f / 60f;
        internal const float LowerSeconds = 10f / 60f;

        // Lead and follow are ticks around the damaging window.
        // Width is the fraction of steel used for the wake, measured from the tip.
        internal static (int lead, int follow, float width, float life) Stroke(MoveId move, bool reply = false) => move switch
        {
            MoveId.Jab             => (4, 0, .39f, .115f),
            MoveId.Cross           => (5, 0, .48f, .125f),
            MoveId.Finisher        => (7, 1, .62f, .170f),
            MoveId.Heavy           => (6, 0, .65f, .180f),
            MoveId.WeaponForward   => (4, 0, .36f, .120f),
            MoveId.WeaponUp when reply => (6, 2, .61f, .175f),
            MoveId.WeaponUp        => (4, 3, .54f, .155f),
            MoveId.WeaponDown      => (6, 0, .56f, .145f),
            MoveId.WeaponBack      => (5, 1, .44f, .135f),
            MoveId.ShogunDespotism => (6, 2, .68f, .195f),
            MoveId.ShogunFierce    => (5, 2, .72f, .200f),
            _                      => (3, 5, .00f, .120f)
        };
    }
}
