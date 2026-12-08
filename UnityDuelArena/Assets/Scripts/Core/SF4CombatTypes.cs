using System;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum HeroId
    {
        WuYong = 0,     // Shogun / Odachi + Shadow Retainer
        XuXiao = 1,     // King of the Legion / 2H Greatsword + Warhorse + Shadow Chain
        SunDeng = 2,    // Monkey King / Extendable Jingu Bang + Somersault Cloud
        LiuQuanwei = 3  // Shadow Emperor / Gauntlets -> Dark-Fantasy Shadow Beast
    }

    public enum StageThemeId
    {
        Sanctuary = 0,
        BambooShrine = 1,
        CrimsonCliff = 2,
        FrostBridge = 3
    }

    public enum MoveId
    {
        None = 0,
        Jab,
        Cross,
        Finisher,
        Heavy,
        WeaponForward,
        WeaponUp,
        WeaponDown,
        WeaponBack,
        Kick,
        KickForward,
        KickUp,
        KickDown,
        ThrowForward,
        ThrowBack,
        Ranged,
        ShadowArt,
        Phase2Ultimate
    }

    [Serializable]
    public struct MatchLaunchConfig
    {
        public HeroId playerHero;
        public HeroId opponentHero;
        public StageThemeId stageTheme;
        public int aiDifficulty; // 0 = learning, 1 = normal, 2 = master
        public bool tvCast60Mode;
        public string glbRootPath;
    }

    [Serializable]
    public struct MoveFrameData
    {
        public MoveId move;
        public int startup;
        public int active;
        public int recovery;
        public int damage;
        public int hitStop;
        public int stunTicks;
        public int blockStunTicks;
        public int hitCount;
        public float knockback;
        public bool launches;
        public bool knocksDown;
        public bool breaksBlock;
        public bool isPhase2Ultimate;
        public bool isHigh;
        public bool isLow;
    }

    public struct FighterInputState
    {
        public int moveX;          // -1, 0, +1
        public int vertical;       // -1 crouch, 0 neutral, +1 up/jump
        public bool weaponPressed;
        public bool weaponHeldHeavy;
        public bool kickPressed;
        public bool rangedPressed;
        public bool shadowPressed;
        public bool guardHeld;
    }

    public static class SF4HeroCatalog
    {
        public static string GlbFileName(HeroId hero) => hero switch
        {
            HeroId.WuYong => "DuelChar_wuYong.glb",
            HeroId.XuXiao => "DuelChar_xuXiao.glb",
            HeroId.SunDeng => "DuelChar_sunDeng.glb",
            HeroId.LiuQuanwei => "DuelChar_liuQuanwei.glb",
            _ => "DuelChar_wuYong.glb"
        };

        public static string UltimateBanner(HeroId hero) => hero switch
        {
            HeroId.WuYong => "奥义 · 瞬狱杀！",
            HeroId.XuXiao => "奥义 · 军团裁决！",
            HeroId.SunDeng => "奥义 · 擎天金箍！",
            HeroId.LiuQuanwei => "奥义 · 虚空噬灭！",
            _ => "终极奥义！"
        };

        public static Color SignatureHdrColor(HeroId hero) => hero switch
        {
            HeroId.WuYong => new Color(0.28f, 1.85f, 2.40f, 1f),
            HeroId.XuXiao => new Color(0.24f, 1.95f, 2.55f, 1f),
            HeroId.SunDeng => new Color(2.55f, 1.75f, 0.35f, 1f),
            HeroId.LiuQuanwei => new Color(0.48f, 0.72f, 2.45f, 1f),
            _ => new Color(0.4f, 1.8f, 2.4f, 1f)
        };

        public static MoveFrameData FrameData(HeroId hero, MoveId move)
        {
            return move switch
            {
                MoveId.Jab => new MoveFrameData { move = move, startup = 10, active = 6, recovery = 15, damage = 260, hitStop = 6, stunTicks = 24, blockStunTicks = 15, hitCount = 1, knockback = 0.55f },
                MoveId.Cross => new MoveFrameData { move = move, startup = 12, active = 6, recovery = 17, damage = 320, hitStop = 7, stunTicks = 26, blockStunTicks = 16, hitCount = 1, knockback = 0.72f },
                MoveId.Finisher => new MoveFrameData { move = move, startup = 14, active = 7, recovery = 24, damage = 440, hitStop = 9, stunTicks = 34, blockStunTicks = 12, hitCount = 1, knockback = 1.45f, knocksDown = true },
                MoveId.Heavy => new MoveFrameData { move = move, startup = 18, active = 7, recovery = 26, damage = 520, hitStop = 10, stunTicks = 36, blockStunTicks = 11, hitCount = 1, knockback = 1.65f, knocksDown = true, breaksBlock = true },
                MoveId.WeaponForward => new MoveFrameData { move = move, startup = 14, active = 16, recovery = 20, damage = 190, hitStop = 7, stunTicks = 26, blockStunTicks = 14, hitCount = hero == HeroId.WuYong ? 1 : 3, knockback = 0.85f },
                MoveId.WeaponUp => new MoveFrameData { move = move, startup = 13, active = 6, recovery = 19, damage = 350, hitStop = 8, stunTicks = 30, blockStunTicks = 14, hitCount = 1, knockback = 0.65f, launches = true, isHigh = true },
                MoveId.WeaponDown => new MoveFrameData { move = move, startup = 14, active = 8, recovery = 20, damage = 310, hitStop = 7, stunTicks = 28, blockStunTicks = 13, hitCount = 1, knockback = 0.75f, knocksDown = true, isLow = true },
                MoveId.WeaponBack => new MoveFrameData { move = move, startup = 13, active = 7, recovery = 19, damage = 340, hitStop = 8, stunTicks = 28, blockStunTicks = 14, hitCount = 1, knockback = 1.05f },
                MoveId.Kick => new MoveFrameData { move = move, startup = 9, active = 5, recovery = 13, damage = 180, hitStop = 6, stunTicks = 20, blockStunTicks = 14, hitCount = 1, knockback = 0.50f },
                MoveId.KickForward => new MoveFrameData { move = move, startup = 11, active = 6, recovery = 16, damage = 240, hitStop = 7, stunTicks = 24, blockStunTicks = 13, hitCount = 1, knockback = 0.90f },
                MoveId.KickUp => new MoveFrameData { move = move, startup = 11, active = 6, recovery = 17, damage = 230, hitStop = 7, stunTicks = 24, blockStunTicks = 13, hitCount = 1, knockback = 0.60f, isHigh = true },
                MoveId.KickDown => new MoveFrameData { move = move, startup = 10, active = 6, recovery = 17, damage = 210, hitStop = 6, stunTicks = 24, blockStunTicks = 12, hitCount = 1, knockback = 0.60f, knocksDown = true, isLow = true },
                MoveId.ThrowForward or MoveId.ThrowBack => new MoveFrameData { move = move, startup = 7, active = 4, recovery = 22, damage = 480, hitStop = 9, stunTicks = 44, blockStunTicks = 0, hitCount = 1, knockback = 1.95f, knocksDown = true, breaksBlock = true },
                MoveId.Ranged => new MoveFrameData { move = move, startup = 14, active = 10, recovery = 20, damage = 310, hitStop = 8, stunTicks = 32, blockStunTicks = 15, hitCount = 1, knockback = hero == HeroId.XuXiao ? -1.45f : 1.05f, launches = hero == HeroId.SunDeng },
                MoveId.ShadowArt => new MoveFrameData { move = move, startup = 13, active = 14, recovery = 22, damage = 580, hitStop = 10, stunTicks = 38, blockStunTicks = 15, hitCount = 2, knockback = 1.60f, breaksBlock = true },
                MoveId.Phase2Ultimate => new MoveFrameData { move = move, startup = 12, active = 22, recovery = 22, damage = 280, hitStop = 11, stunTicks = 46, blockStunTicks = 0, hitCount = 5, knockback = 2.35f, knocksDown = true, breaksBlock = true, isPhase2Ultimate = true },
                _ => default
            };
        }
    }
}
