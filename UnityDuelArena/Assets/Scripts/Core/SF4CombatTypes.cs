using System;
using UnityEngine;

namespace BladeRift.SF4
{
    public enum HeroId
    {
        WuYong = 0,     // Shogun / Odachi + Animated Oni-Kabuto Shadow Retainer
        XuXiao = 1,     // King of the Legion / 2H Greatsword + Sculpted Warhorse + 18-Link Shadow Chain
        SunDeng = 2,    // Monkey King / Extendable Jingu Bang + Somersault Cloud + Ascension Pillar
        LiuQuanwei = 3  // Shadow Emperor / Gauntlets -> Dark-Fantasy Shadow Beast + Claw Lifesteal
    }

    public enum StageThemeId
    {
        Sanctuary = 0,
        BambooShrine = 1,
        CrimsonCliff = 2,
        FrostBridge = 3
    }

    public enum HitZone
    {
        High = 0,
        Mid = 1,
        Low = 2
    }

    public enum PerilousKind
    {
        None = 0,
        Thrust = 1,
        Sweep = 2,
        Grab = 3
    }

    public enum MoveId
    {
        None = 0,
        // 3-hit combo & heavy
        Jab,
        Cross,
        Finisher,
        Heavy,
        // Directional weapon arts
        WeaponForward,
        WeaponUp,
        WeaponDown,
        WeaponBack,
        // 5-way kicks + wakeup
        Kick,
        KickForward,
        KickUp,
        KickDown,
        KickBack,
        WakeupKick,
        // Throws & evasive footwork
        ThrowForward,
        ThrowBack,
        RollForward,
        RollBack,
        DashForward,
        DashBack,
        // Hero ranged & Ascension plunge
        Ranged,
        MonkeyAscensionPlunge,
        // Hero directional Shadow Arts
        ShadowArt,
        ShogunFierce,
        ShogunDespotism,
        LegionShadowForward,
        LegionShadowDown,
        MonkeyHeavenlyPillar,
        EmperorTransform,
        EmperorBeastLunge,
        EmperorBeastJump,
        // Phase-2 Cinematically Directed Ultimates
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

        // ── Plan C P2: Talent / Rift Tower / Practice Dojo pass-through (JsonUtility zero-defaults = OFF / 100%) ──
        public int p1TalentPacked;     // DuelHeroTalentLoadout.packedByte: tier1 | tier2<<2 | tier3<<4 (0=none,1=left,2=right)
        public int p2TalentPacked;
        public int riftFloor;          // 0 = not a Rift Tower run
        public bool riftBoss;
        public int enemyHealthBps;     // 0 => 10000 (100%)
        public int enemyDamageBps;     // 0 => 10000 (100%)
        public int riftModifierMask;   // bit0 = enemy hyper-armor heavies, bit1 = enemy +energy gain, bit2 = player chip immunity
        public bool practiceMode;      // Practice Dojo active
        public bool tutorialMode;      // Interactive Unity Tutorial Prologue active (操作教学)
        public int practiceDummyMode;  // 0 = stand, 1 = autoGuard, 2 = counterAttack, 3 = antiAirJump (Swift DuelPracticeDummyMode)
        public bool showFrameAdvantage;
        public int comboTrialId;       // 0 = none (1..4 = Hero Combo Trials)
        public int roundsToWin;        // 0 => 2 (Best of 3); Rift Tower non-boss floors pass 1
        public int initialPlayerHealthRatioBps; // 0 => 10000 (100%); Rift Tower carries remaining HP ratio across floors
        public int playerRelicMask;    // 12-bit mask matching DuelRiftRelic order (bit0=thunderParry .. bit11=phoenixAsh)
        public bool p1ModernControls;
        public bool p2ModernControls;
        public int p2ControlMode; // 0 = Tactical AI, 1 = Local 2P Couch Gamepad, 2 = Remote Online PvP
        public int localPlayerSeat; // 0 = Local P1, 1 = Local P2 (Remote Guest)
              public int p1Variant20;         // 0=Core A, 1=Core B, 2=2.0 Challenger A, 3=2.0 Challenger B
              public int p2Variant20;
        public bool ghostAiEnabled;     // Enable 30-bit cloned player Ghost Soul AI for P2
              public int ghostProfilePacked;  // 30-bit packed GhostSoulProfile
        public bool courtTrial; // Manual single-round trial. Do not accept autopilot takeovers.
        public bool courtRules; // Solo and the explicit free practice session only
        public bool enable20ClashBind;  // Three-beat bind on swept weapon contact
        // GOTY 753 additions (JsonUtility zero-defaults -> 100% backward compatible)
        public int forgeSteelIdx;       // 0=百炼乌钢, 1=青霜寒铁, 2=赤霄陨铁, 3=玄金古铜
        public int forgeTrailIdx;       // 0=水墨残影, 1=苍雷电弧, 2=赤焰流火, 3=霜月寒芒
        public int forgeChimeIdx;       // 0=古琴泛音, 1=龙泉剑鸣, 2=玄铁洪钟
        public int masterTrialStage;    // 0 = off, 1..12 = SF4MasterTrialDojo stage
        public bool proMotion120;       // true = unlock 120Hz ProMotion on >=90Hz screens
        public bool standoffEnabled;    // GOTY Sprint 3: Opening Standoff Duel ("对峙一闪") prologue
        // ABD Flagship additions (JsonUtility zero-defaults -> 100% backward compatible)
        public bool p1AutoPilot;        // Pillar D: AI Sword-Soul Auto-Invasion (tap any button or HUD to live takeover!)
        public int p1GhostProfilePacked;// Pillar D: Player's own trained 30-bit Sword-Soul DNA for Auto-Invasion
        public int p1MetaDamageBps;     // Pillar A: Permanent Dojo Forge Blade Temper bonus bps (0 => 10000)
        public int p1MetaGuardBps;      // Pillar A: Permanent Dojo Posture Mastery bonus bps (0 => 10000)
        // Toggleable Eastern Headgear (default false => worn; true => removed to inspect bare likeness head)
        public bool p1HideHeadgear;
        public bool p2HideHeadgear;
        public int EffectiveEnemyHealthBps => enemyHealthBps <= 0 ? 10000 : Mathf.Clamp(enemyHealthBps, 2000, 40000);
        public int EffectiveEnemyDamageBps => enemyDamageBps <= 0 ? 10000 : Mathf.Clamp(enemyDamageBps, 2000, 40000);
        public int EffectivePlayerMetaDamageBps => p1MetaDamageBps <= 0 ? 10000 : Mathf.Clamp(p1MetaDamageBps, 10000, 15000);
        public int EffectivePlayerMetaGuardBps => p1MetaGuardBps <= 0 ? 10000 : Mathf.Clamp(p1MetaGuardBps, 10000, 16000);
        public int EffectiveRoundsToWin => roundsToWin <= 0 ? 2 : Mathf.Clamp(roundsToWin, 1, 3);
        public int EffectivePlayerStartHpBps => initialPlayerHealthRatioBps <= 0 ? 10000 : Mathf.Clamp(initialPlayerHealthRatioBps, 1000, 10000);

        /// <summary>Decode a packed talent byte into its 3 tier branches (0 = none, 1 = left, 2 = right).</summary>
        public static int TalentBranch(int packed, int tier) => (packed >> (Mathf.Clamp(tier, 0, 2) * 2)) & 0x3;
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
        public int armorStart;       // -1 if no hyper-armor
        public int armorEnd;
        public int invulnEnd;        // >0 if invulnerable during early frames
        public float lungeSpeed;     // m/s continuous forward step during [lungeStart..lungeEnd]
        public int lungeStartTick;
        public int lungeEndTick;
        public bool launches;
        public bool knocksDown;
        public bool breaksBlock;
        public bool isPhase2Ultimate;
        public bool isShadowSkill;
        public bool hitsDowned;      // OTG capable
        public bool isHigh;
        public bool isLow;
        public bool isOverhead;

        public int TotalDuration => startup + active + recovery;
        public bool IsKick => SF4HeroCatalog.IsKickMove(move);
        public bool IsRoll => move == MoveId.RollForward || move == MoveId.RollBack;
        public bool IsDash => move == MoveId.DashForward || move == MoveId.DashBack;
        public bool IsThrow => move == MoveId.ThrowForward || move == MoveId.ThrowBack;
    }

    public struct FighterInputState
    {
        public int moveX;            // -1, 0, +1
        public int vertical;         // -1 crouch, 0 neutral, +1 up/jump
        public bool weaponPressed;
        public bool weaponHeld;      // continuous hold for Wu Yong Iaido charge & Hold-Heavy
        public bool weaponHeldHeavy;
        public bool kickPressed;
        public bool rangedPressed;
        public bool shadowPressed;
        public bool guardHeld;
        public bool quickThrowPressed;
        public bool ultimatePressed; // dedicated Phase-2 Ultimate trigger (avoids hijacking Up/Jump!)
        public bool assistHeld;
        public bool impactPressed;
        public bool modernSpecialPressed;
        public bool clashDeflectPressed; // one-shot on the in-bind HUD only
    }

    /// <summary>Shared timing for the counterplay-first Wu Yong 瞬狱杀 (frame data, engine choreography and animation stay in sync).</summary>
    public static class UltimateCatalog
    {
        public const int WuYongDashStartTick = 16;   // iaido draw stance 0..15 (readable telegraph)
        public const int WuYongCatchTick = 34;       // flash-step dash ends -> catch check (jump / roll / interrupt to escape)
        public const int WuYongFirstSlashTick = 36;  // first scripted slash
        public const int WuYongSlashSpacing = 6;     // one slash every 6 ticks
        public const int WuYongSlashCount = 5;       // 4 flash-step cuts + 1 finishing iaido
        public const float WuYongCatchRange = 1.45f;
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
            HeroId.XuXiao => "奥义 · 破军裁决！",
            HeroId.SunDeng => "奥义 · 擎天镇岳！",
            HeroId.LiuQuanwei => "奥义 · 幽冥噬灭！",
            _ => "终极奥义！"
        };

        public static string ShadowArtBanner(HeroId hero, MoveId move) => move switch
        {
            MoveId.ShogunFierce => "影技 · 恶鬼突刺！",
            MoveId.ShogunDespotism => "影技 · 霸道镇压！",
            MoveId.LegionShadowForward => "影技 · 破军重斩！",
            MoveId.LegionShadowDown => "影技 · 裂地裁决！",
            MoveId.MonkeyHeavenlyPillar => "影技 · 天柱镇压！",
            MoveId.EmperorTransform => "暗影兽化 · 觉醒！",
            MoveId.EmperorBeastLunge => "影技 · 裂空爪袭！",
            MoveId.EmperorBeastJump => "影技 · 暗影震爆！",
            _ => hero == HeroId.WuYong ? "影技 · 居合断魂！" : "暗影战技！"
        };

        public static Color SignatureHdrColor(HeroId hero) => hero switch
        {
            HeroId.WuYong => new Color(0.28f, 1.85f, 2.40f, 1f),
            HeroId.XuXiao => new Color(2.35f, 0.42f, 0.12f, 1f),
            HeroId.SunDeng => new Color(2.55f, 1.75f, 0.35f, 1f),
            HeroId.LiuQuanwei => new Color(0.58f, 0.56f, 2.55f, 1f),
            _ => new Color(0.4f, 1.8f, 2.4f, 1f)
        };

        public static float WalkSpeed(HeroId hero, bool isBeastForm) => hero switch
        {
            HeroId.XuXiao => 2.35f,
            HeroId.WuYong => 2.55f,
            HeroId.SunDeng => 2.75f,
            HeroId.LiuQuanwei => isBeastForm ? 2.65f : 2.88f,
            _ => 2.55f
        };

        public static float HeroMassScale(HeroId hero) => hero switch
        {
            HeroId.XuXiao => 1.05f,
            HeroId.WuYong => 1.03f,
            HeroId.SunDeng => 1.02f,
            HeroId.LiuQuanwei => 1.02f,
            _ => 1.0f
        };

        public static bool CanWallJump(HeroId hero) => hero != HeroId.XuXiao;

        public static bool IsKickMove(MoveId move)
        {
            return move == MoveId.Kick
                || move == MoveId.KickForward
                || move == MoveId.KickUp
                || move == MoveId.KickDown
                || move == MoveId.KickBack
                || move == MoveId.WakeupKick;
        }

        public static bool IsShadowMove(MoveId move)
        {
            return move == MoveId.ShadowArt
                || move == MoveId.ShogunFierce
                || move == MoveId.ShogunDespotism
                || move == MoveId.LegionShadowForward
                || move == MoveId.LegionShadowDown
                || move == MoveId.MonkeyHeavenlyPillar
                || move == MoveId.EmperorTransform
                || move == MoveId.EmperorBeastLunge
                || move == MoveId.EmperorBeastJump
                || move == MoveId.Phase2Ultimate;
        }

        /// <summary>
        /// Authentic 60Hz competitive weapon-duel frame data differentiated across all 4 Eastern martial archetypes:
        /// - Mofeng (WuYong): swift iaido precision (10f Jab / 12f Cross / high blade-tip punish).
        /// - Chixiao (XuXiao): heavy armored greatsword (14f Jab / 16f Cross / heavy armor + guard shred).
        /// - Xuanyuan (SunDeng): long-range agile staff (12f Jab / 14f Cross / vertical spacing & anti-air).
        /// - Youming (LiuQuanwei): rushdown dual-form (9f human / 11f beast / multi-hit pressure).
        /// </summary>
        public static MoveFrameData FrameData(HeroId hero, MoveId move, bool isBeastForm = false, int chargeTicks = 0)
        {
            bool fullIaido = hero == HeroId.WuYong && chargeTicks >= 30;
            switch (move)
            {
                case MoveId.Jab:
                {
                    int st = hero switch
                    {
                        HeroId.LiuQuanwei => isBeastForm ? 11 : 9,
                        HeroId.WuYong => 10,
                        HeroId.SunDeng => 12,
                        HeroId.XuXiao => 14,
                        _ => 12
                    };
                    int act = hero == HeroId.XuXiao ? 8 : 6;
                    int rec = hero == HeroId.XuXiao ? 22 : (hero == HeroId.LiuQuanwei ? 18 : 20);
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hero == HeroId.XuXiao ? 275 : (isBeastForm ? 260 : 235), hitStop = 6,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 2, hitCount = 1,
                        knockback = hero == HeroId.XuXiao ? 0.58f : 0.46f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = hero == HeroId.WuYong ? 1.85f : (hero == HeroId.XuXiao ? 1.25f : 1.45f), lungeStartTick = 4, lungeEndTick = st + 3
                    };
                }
                case MoveId.Cross:
                {
                    int st = hero switch
                    {
                        HeroId.LiuQuanwei => isBeastForm ? 13 : 11,
                        HeroId.WuYong => 12,
                        HeroId.SunDeng => 14,
                        HeroId.XuXiao => 16,
                        _ => 14
                    };
                    int act = hero == HeroId.XuXiao ? 9 : 7;
                    int rec = hero == HeroId.XuXiao ? 24 : 21;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hero == HeroId.XuXiao ? 335 : (isBeastForm ? 320 : 290), hitStop = 7,
                        stunTicks = (act - 1) + rec + 7, blockStunTicks = (act - 1) + rec - 3, hitCount = 1,
                        knockback = hero == HeroId.XuXiao ? 0.78f : 0.62f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 1.90f, lungeStartTick = 4, lungeEndTick = st + 4
                    };
                }
                case MoveId.Finisher:
                {
                    int st = hero switch
                    {
                        HeroId.LiuQuanwei => 16,
                        HeroId.WuYong => 16,
                        HeroId.SunDeng => 18,
                        HeroId.XuXiao => 20,
                        _ => 18
                    };
                    int act = 9, rec = hero == HeroId.XuXiao ? 31 : 28;
                    int hits = (hero == HeroId.LiuQuanwei && isBeastForm) ? 2 : 1;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hits > 1 ? 255 : (hero == HeroId.XuXiao ? 485 : 440), hitStop = 9,
                        stunTicks = (act - 1) + rec + 8, blockStunTicks = (act - 1) + rec - 10, hitCount = hits,
                        knockback = 1.48f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 2.30f, lungeStartTick = 5, lungeEndTick = st + 5,
                        knocksDown = true
                    };
                }
                case MoveId.Heavy:
                {
                    int st = fullIaido ? 17 : (hero == HeroId.XuXiao ? 24 : (hero == HeroId.LiuQuanwei && isBeastForm ? 20 : 22));
                    int act = 10;
                    int rec = 34;
                    bool hasArmor = hero == HeroId.XuXiao || hero == HeroId.LiuQuanwei || fullIaido;
                    float lunge = hero == HeroId.SunDeng ? 4.20f : (hero == HeroId.LiuQuanwei ? 3.15f : 2.55f);
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = fullIaido ? 690 : (hero == HeroId.XuXiao ? 555 : 510),
                        hitStop = 11, stunTicks = (act - 1) + rec + 10, blockStunTicks = 18, hitCount = 1,
                        knockback = 1.72f,
                        armorStart = hasArmor ? 7 : -1, armorEnd = hasArmor ? st + 4 : -1,
                        lungeSpeed = lunge, lungeStartTick = 5, lungeEndTick = st + 6,
                        knocksDown = true, breaksBlock = fullIaido,
                        isHigh = false, isOverhead = true
                    };
                }
                case MoveId.WeaponForward:
                {
                    int st = hero switch
                    {
                        HeroId.LiuQuanwei => isBeastForm ? 15 : 13,
                        HeroId.WuYong => 14,
                        HeroId.SunDeng => 15,
                        HeroId.XuXiao => 17,
                        _ => 16
                    };
                    int hits = hero == HeroId.WuYong ? 1 : (hero == HeroId.LiuQuanwei && isBeastForm ? 3 : 2);
                    int act = hits == 1 ? 10 : (hits == 2 ? 14 : 18);
                    int rec = 28;
                    bool armored = hero == HeroId.XuXiao || hero == HeroId.LiuQuanwei;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hero == HeroId.WuYong ? 245 : (hits == 2 ? 235 : 175),
                        hitStop = 8, stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 9, hitCount = hits,
                        knockback = hero == HeroId.WuYong ? 0.25f : 1.05f,
                        armorStart = armored ? 6 : -1, armorEnd = armored ? st + 6 : -1,
                        lungeSpeed = hero == HeroId.WuYong ? 3.75f : 3.15f, lungeStartTick = 4, lungeEndTick = st + act - 2,
                        knocksDown = false
                    };
                }
                case MoveId.WeaponUp:
                {
                    int st = 15, act = 9, rec = 27;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = 370, hitStop = 8, stunTicks = (act - 1) + rec + 10, blockStunTicks = (act - 1) + rec - 8, hitCount = 1,
                        knockback = 0.65f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 1.75f, lungeStartTick = 5, lungeEndTick = st + 4,
                        launches = true, isHigh = true
                    };
                }
                case MoveId.WeaponDown:
                {
                    int st = 16, act = 10, rec = 27;
                    int hits = hero == HeroId.LiuQuanwei ? 2 : 1;
                    // Remaining = 36t -> stun 42t (+6f true on-hit link!), block 27t (-9f punishable on block!)
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hits > 1 ? 195 : 340, hitStop = 8,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 9, hitCount = hits,
                        knockback = 0.85f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 1.95f, lungeStartTick = 5, lungeEndTick = st + 4,
                        // Matches original Swift DuelGame: WeaponDown low-cuts without knocking down so Stage-1 Shadow Arts ALWAYS link cleanly!
                        knocksDown = false, isLow = true
                    };
                }
                case MoveId.WeaponBack:
                {
                    int st = 16, act = 9, rec = 26;
                    bool armored = hero == HeroId.XuXiao;
                    int hits = hero == HeroId.LiuQuanwei ? 2 : 1;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hits > 1 ? 205 : 365, hitStop = 8,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 7, hitCount = hits,
                        knockback = 1.15f,
                        armorStart = armored ? 6 : -1, armorEnd = armored ? st + 4 : -1,
                        lungeSpeed = 1.10f, lungeStartTick = 5, lungeEndTick = st + 2
                    };
                }
                case MoveId.Kick:
                {
                    int st = (hero == HeroId.LiuQuanwei && !isBeastForm) ? 10 : 11;
                    int hits = hero == HeroId.LiuQuanwei ? 2 : 1;
                    int act = hits > 1 ? 10 : 6;
                    int rec = 19;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hits > 1 ? 130 : 210, hitStop = 6,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 2, hitCount = hits,
                        knockback = 0.52f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 1.45f, lungeStartTick = 3, lungeEndTick = st + 3
                    };
                }
                case MoveId.KickForward:
                {
                    int st = hero == HeroId.WuYong ? 16 : 13;
                    int hits = (hero == HeroId.WuYong || hero == HeroId.SunDeng) ? 2 : 1;
                    int act = hits > 1 ? 12 : 8;
                    int rec = 25;
                    bool armored = hero == HeroId.XuXiao || hero == HeroId.WuYong;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hits > 1 ? 175 : 295, hitStop = 7,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 8, hitCount = hits,
                        knockback = hero == HeroId.XuXiao ? 1.25f : 0.95f,
                        armorStart = armored ? 6 : -1, armorEnd = armored ? st + 6 : -1,
                        lungeSpeed = 3.85f, lungeStartTick = 4, lungeEndTick = st + 8
                    };
                }
                case MoveId.KickUp:
                {
                    int st = 13, act = 7, rec = 23;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = 265, hitStop = 7, stunTicks = (act - 1) + rec + 7, blockStunTicks = (act - 1) + rec - 6, hitCount = 1,
                        knockback = 0.65f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 1.55f, lungeStartTick = 4, lungeEndTick = st + 3,
                        isHigh = true
                    };
                }
                case MoveId.KickDown:
                {
                    int st = 13, act = 8, rec = 25;
                    int hits = hero == HeroId.LiuQuanwei ? 2 : 1;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hits > 1 ? 145 : 250, hitStop = 7,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 10, hitCount = hits,
                        knockback = 0.68f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 1.50f, lungeStartTick = 4, lungeEndTick = st + 3,
                        knocksDown = true, isLow = true
                    };
                }
                case MoveId.KickBack:
                {
                    int st = 12, act = 7, rec = 23;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = hero == HeroId.XuXiao ? 285 : 250, hitStop = 7,
                        stunTicks = (act - 1) + rec + 6, blockStunTicks = (act - 1) + rec - 6, hitCount = 1,
                        knockback = hero == HeroId.XuXiao ? 1.65f : 1.35f,
                        armorStart = -1, armorEnd = -1,
                        lungeSpeed = 0.85f, lungeStartTick = 3, lungeEndTick = st + 2
                    };
                }
                case MoveId.WakeupKick:
                {
                    int st = 10, act = 7, rec = 20;
                    return new MoveFrameData
                    {
                        move = move, startup = st, active = act, recovery = rec,
                        damage = 235, hitStop = 7, stunTicks = 32, blockStunTicks = 14, hitCount = 1,
                        knockback = 1.15f, armorStart = -1, armorEnd = -1, invulnEnd = 13,
                        lungeSpeed = 1.25f, lungeStartTick = 2, lungeEndTick = st + 3,
                        knocksDown = true, isLow = true
                    };
                }
                case MoveId.ThrowForward:
                case MoveId.ThrowBack:
                {
                    // 3-Stage SF4 Grapple: Clinch (0..7) -> Overhead Hoist/Suplex (8..16) -> Ground Slam (17) + recovery (45t total)
                    return new MoveFrameData
                    {
                        move = move, startup = 7, active = 6, recovery = 32,
                        damage = 490, hitStop = 10, stunTicks = 50, blockStunTicks = 0, hitCount = 1,
                        knockback = 1.95f, armorStart = -1, armorEnd = -1,
                        lungeSpeed = 2.40f, lungeStartTick = 0, lungeEndTick = 4,
                        knocksDown = true, breaksBlock = true
                    };
                }
                case MoveId.RollForward:
                case MoveId.RollBack:
                {
                    float dirSpeed = move == MoveId.RollForward ? 4.85f : -4.45f;
                    return new MoveFrameData
                    {
                        move = move, startup = 2, active = 0, recovery = 28,
                        damage = 0, hitStop = 0, stunTicks = 0, blockStunTicks = 0, hitCount = 0,
                        knockback = 0f, armorStart = -1, armorEnd = -1, invulnEnd = 16,
                        lungeSpeed = dirSpeed, lungeStartTick = 1, lungeEndTick = 22
                    };
                }
                case MoveId.DashForward:
                case MoveId.DashBack:
                {
                    float dirSpeed = move == MoveId.DashForward ? 5.60f : -5.10f;
                    return new MoveFrameData
                    {
                        move = move, startup = 2, active = 0, recovery = 18,
                        damage = 0, hitStop = 0, stunTicks = 0, blockStunTicks = 0, hitCount = 0,
                        knockback = 0f, armorStart = -1, armorEnd = -1, invulnEnd = move == MoveId.DashBack ? 10 : 12,
                        lungeSpeed = dirSpeed, lungeStartTick = 1, lungeEndTick = 13
                    };
                }
                case MoveId.Ranged:
                {
                    if (hero == HeroId.XuXiao)
                    {
                        // 26-Link 3D Shadow Chain Snare -> 4-Phase Overhead Whip-Yank & Slam (4.35m reach, duckable!)
                        return new MoveFrameData
                        {
                            move = move, startup = 17, active = 14, recovery = 28,
                            damage = 240, hitStop = 8, stunTicks = 40, blockStunTicks = 18, hitCount = 1,
                            knockback = -1.65f, armorStart = -1, armorEnd = -1,
                            launches = true, isHigh = true
                        };
                    }
                    // Liu Quanwei Shadow Dart / Wu Yong fast call gesture
                    return new MoveFrameData
                    {
                        move = move, startup = 14, active = 8, recovery = 24,
                        damage = 285, hitStop = 7, stunTicks = 30, blockStunTicks = 16, hitCount = 1,
                        knockback = 0.95f, armorStart = -1, armorEnd = -1, isHigh = true
                    };
                }
                case MoveId.MonkeyAscensionPlunge:
                {
                    // chargeTicks == 1: Sun Deng Back-Ascension Evasive Vault Strike (extends long Jingu staff forward while vaulting!)
                    // chargeTicks == 0: Forward Ascension Plunge (+2.7m unblockable overhead dive!)
                    bool backVault = chargeTicks == 1;
                    return new MoveFrameData
                    {
                        move = move, startup = backVault ? 11 : 15, active = 14, recovery = 24,
                        damage = backVault ? 395 : 445, hitStop = 10, stunTicks = 42, blockStunTicks = 20, hitCount = 1,
                        knockback = backVault ? 1.75f : 1.55f, armorStart = 4, armorEnd = 22,
                        // Back-vault hops back smoothly on ticks 2..10 to evade, then dives forward on ticks 11..24 so staff sweep connects cleanly!
                        lungeSpeed = backVault ? -1.45f : 5.40f, lungeStartTick = 2, lungeEndTick = 24,
                        knocksDown = true, breaksBlock = true, isHigh = true
                    };
                }
                case MoveId.ShogunFierce:
                {
                    // Wu Yong Stage-1 Shadow Art: Unblockable Impale Dash -> Lift -> Opposite-Side Slam + 25% Heal!
                    return new MoveFrameData
                    {
                        move = move, startup = 16, active = 15, recovery = 28,
                        damage = 310, hitStop = 10, stunTicks = 44, blockStunTicks = 16, hitCount = 1,
                        knockback = 0.35f, armorStart = 4, armorEnd = 28,
                        lungeSpeed = 5.40f, lungeStartTick = 4, lungeEndTick = 26,
                        knocksDown = false, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.ShogunDespotism:
                {
                    // Wu Yong Stage-1 Shadow Art: Frontal Damage Absorption + Telekinetic Pull + Uppercut Juggle!
                    return new MoveFrameData
                    {
                        move = move, startup = 18, active = 14, recovery = 28,
                        damage = 560, hitStop = 11, stunTicks = 46, blockStunTicks = 16, hitCount = 1,
                        knockback = 0.75f, armorStart = 0, armorEnd = 26,
                        lungeSpeed = 2.60f, lungeStartTick = 6, lungeEndTick = 24,
                        launches = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.LegionShadowForward:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 18, active = 14, recovery = 28,
                        damage = 590, hitStop = 11, stunTicks = 42, blockStunTicks = 16, hitCount = 1,
                        knockback = 1.75f, armorStart = 4, armorEnd = 28,
                        lungeSpeed = 4.65f, lungeStartTick = 5, lungeEndTick = 26,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.LegionShadowDown:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 20, active = 14, recovery = 30,
                        damage = 620, hitStop = 12, stunTicks = 44, blockStunTicks = 16, hitCount = 1,
                        knockback = 1.45f, armorStart = 4, armorEnd = 28,
                        lungeSpeed = 2.40f, lungeStartTick = 6, lungeEndTick = 22,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true, isLow = true
                    };
                }
                case MoveId.MonkeyHeavenlyPillar:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 20, active = 14, recovery = 30,
                        damage = 600, hitStop = 12, stunTicks = 44, blockStunTicks = 16, hitCount = 1,
                        knockback = 1.70f, armorStart = 6, armorEnd = 28,
                        lungeSpeed = 3.85f, lungeStartTick = 5, lungeEndTick = 24,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true, isHigh = true
                    };
                }
                case MoveId.EmperorTransform:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 22, active = 12, recovery = 26,
                        damage = 480, hitStop = 11, stunTicks = 44, blockStunTicks = 18, hitCount = 1,
                        knockback = 2.05f, armorStart = 0, armorEnd = 30, invulnEnd = 24,
                        lungeSpeed = 2.60f, lungeStartTick = 4, lungeEndTick = 22,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.EmperorBeastLunge:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 16, active = 14, recovery = 26,
                        damage = 320, hitStop = 9, stunTicks = 40, blockStunTicks = 16, hitCount = 2,
                        knockback = 1.50f, armorStart = 4, armorEnd = 26,
                        lungeSpeed = 5.45f, lungeStartTick = 4, lungeEndTick = 24,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.EmperorBeastJump:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 18, active = 12, recovery = 28,
                        damage = 590, hitStop = 11, stunTicks = 44, blockStunTicks = 16, hitCount = 1,
                        knockback = 1.75f, armorStart = 4, armorEnd = 26,
                        lungeSpeed = 4.95f, lungeStartTick = 5, lungeEndTick = 24,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.ShadowArt:
                {
                    return new MoveFrameData
                    {
                        move = move, startup = 18, active = 14, recovery = 28,
                        damage = 340, hitStop = 10, stunTicks = 40, blockStunTicks = 16, hitCount = 2,
                        knockback = 1.60f, armorStart = 4, armorEnd = 26,
                        lungeSpeed = 4.20f, lungeStartTick = 5, lungeEndTick = 24,
                        knocksDown = true, breaksBlock = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                case MoveId.Phase2Ultimate:
                {
                    // Counterplay-first ultimates: only the 8f super-flash is invulnerable and there is NO hyper-armor, so the
                    // defender can react during the readable startup (interrupt with a fast strike, jump, roll / back-dash, block or parry).
                    if (hero == HeroId.WuYong)
                    {
                        // 奥义 · 瞬狱杀: 0..15 iaido draw stance -> 16..34 flash-step dash -> tick 34 catch check (unblockable, but
                        // jumpable / rollable / interruptible) -> 5 scripted slashes every 6t from tick 36. Whiff = 36t punishable recovery.
                        return new MoveFrameData
                        {
                            move = move, startup = UltimateCatalog.WuYongFirstSlashTick, active = UltimateCatalog.WuYongSlashSpacing * UltimateCatalog.WuYongSlashCount, recovery = 36,
                            damage = 300, hitStop = 7, stunTicks = 50, blockStunTicks = 0, hitCount = UltimateCatalog.WuYongSlashCount,
                            knockback = 2.35f, armorStart = -1, armorEnd = -1, invulnEnd = 8,
                            lungeSpeed = 6.60f, lungeStartTick = 16, lungeEndTick = UltimateCatalog.WuYongCatchTick,
                            knocksDown = true, breaksBlock = true, isPhase2Ultimate = true, isShadowSkill = true, hitsDowned = false
                        };
                    }
                    int hits = hero == HeroId.LiuQuanwei ? 4 : 3;
                    int perHitDmg = hero == HeroId.LiuQuanwei ? 370 : 480;
                    return new MoveFrameData
                    {
                        move = move, startup = 34, active = 30, recovery = 34,
                        damage = perHitDmg, hitStop = 11, stunTicks = 50, blockStunTicks = 24, hitCount = hits,
                        knockback = 2.35f, armorStart = -1, armorEnd = -1, invulnEnd = 8,
                        lungeSpeed = 4.90f, lungeStartTick = 14, lungeEndTick = 42,
                        // Blockable (heavy chip + guard drain) and perfect-parryable -> no more "press first and win" ultimates!
                        knocksDown = true, breaksBlock = false, isPhase2Ultimate = true, isShadowSkill = true, hitsDowned = true
                    };
                }
                default:
                    return default;
            }
        }
    }
}
