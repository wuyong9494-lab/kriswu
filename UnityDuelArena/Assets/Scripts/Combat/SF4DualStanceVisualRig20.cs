using UnityEngine;

namespace BladeRift.SF4
{
    /// <summary>
    /// Route-A Visual Dual-Stance Rig: zero GameObject.CreatePrimitive geometry and zero runtime Shader.Find.
    /// Expresses stance identity purely through precompiled SF4_HeroPBR weapon/rim shader energy and pooled
    /// VFX bursts so high-detail PBR heroes never suffer primitive-cube clipping or iOS shader-strip stalls.
    /// </summary>
    public sealed class SF4DualStanceVisualRig20
    {
        private readonly int sideIndex;
        private Warrior20Archetype lastArchetype = (Warrior20Archetype)255;
        private int lastStance = -1;
        private bool logicalPeiShield;
        private bool logicalPeiHammer;
        private bool logicalStagePuppet;

        public bool IsPeiShieldVisible => logicalPeiShield;
        public bool IsPeiHammerVisible => logicalPeiHammer;
        public bool IsStagePuppetVisible => logicalStagePuppet;
        public int PrimitivePartCount => 0;

        public SF4DualStanceVisualRig20(int sideIdx)
        {
            sideIndex = Mathf.Clamp(sideIdx, 0, 1);
        }

        public void UpdateTick(
            SF4FighterController fighter,
            Warrior20Archetype archetype,
            int activeStance,
            bool heavyGP,
            bool hasPuppet,
            float puppetX,
            float oppX,
            bool airborne,
            SF4VFXPool vfx = null)
        {
            _ = (heavyGP, puppetX, oppX, airborne);
            if (fighter == null) return;

            logicalPeiShield = archetype == Warrior20Archetype.PeiLie_IronShield && activeStance == 0;
            logicalPeiHammer = archetype == Warrior20Archetype.PeiLie_IronShield && activeStance == 1;
            logicalStagePuppet = archetype == Warrior20Archetype.MoYuan_Puppeteer && (activeStance == 1 || hasPuppet);

            bool changed = archetype != lastArchetype || activeStance != lastStance;
            if (!changed) return;

            bool isMorphTransition = archetype == lastArchetype && lastStance >= 0;
            lastArchetype = archetype;
            lastStance = activeStance;

            Color stanceHdr = ResolveStanceHdrColor(fighter.Hero, archetype, activeStance);
            fighter.SetDualStanceAura(stanceHdr, activeStance == 1);

            if (isMorphTransition)
            {
                Vector3 center = fighter.transform.position + Vector3.up * 1.02f;
                vfx?.SpawnStateRing(center, stanceHdr * 1.45f, 0.24f, 1.38f, 0.26f);
                vfx?.SpawnSparkImpact(center, stanceHdr * 1.35f, 0.95f, 0.24f, heavy: false);
                float pan = Mathf.Clamp(fighter.transform.position.x / 4.0f, -0.7f, 0.7f);
                SF4NativeBridge.Instance?.EmitSound("midnightPhase", 0.78f, pan, activeStance == 1 ? 1.14f : 0.94f);
            }
        }

        private static Color ResolveStanceHdrColor(HeroId hero, Warrior20Archetype archetype, int stance)
        {
            if (archetype == Warrior20Archetype.MoYuan_Puppeteer)
                return stance == 0 ? new Color(0.45f, 1.85f, 2.55f, 1f) : new Color(2.35f, 1.55f, 0.45f, 1f);
            if (archetype == Warrior20Archetype.XiaoDuanhun_TwinHook)
                return stance == 0 ? new Color(0.35f, 2.05f, 1.68f, 1f) : new Color(2.45f, 0.48f, 0.62f, 1f);
            if (archetype == Warrior20Archetype.PeiLie_IronShield)
                return stance == 0 ? new Color(2.15f, 1.72f, 0.62f, 1f) : new Color(2.85f, 0.62f, 0.28f, 1f);
            if (archetype == Warrior20Archetype.ShenQingni_Umbrella)
                return stance == 0 ? new Color(2.45f, 0.56f, 0.72f, 1f) : new Color(1.55f, 2.05f, 2.65f, 1f);

            Color sig = SF4HeroCatalog.SignatureHdrColor(hero);
            if (stance == 0) return sig;
            return hero switch
            {
                HeroId.WuYong => new Color(2.75f, 0.52f, 0.34f, 1f),      // 霸道雷狱态 · 赤雷锋芒
                HeroId.XuXiao => new Color(1.35f, 2.05f, 2.75f, 1f),      // 轻刃游击态 · 寒锋破阵
                HeroId.SunDeng => new Color(2.85f, 0.92f, 0.26f, 1f),     // 疯魔扫堂态 · 焚天金焰
                _ => new Color(2.40f, 0.42f, 1.85f, 1f)                   // 狂兽血爪态 · 猩红暗影
            };
        }

        public void Dispose()
        {
            lastArchetype = (Warrior20Archetype)255;
            lastStance = -1;
            logicalPeiShield = false;
            logicalPeiHammer = false;
            logicalStagePuppet = false;
        }
    }
}
