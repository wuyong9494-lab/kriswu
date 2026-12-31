import Foundation
import SwiftUI
import UIKit
import GameController

#if canImport(UnityFramework)
import UnityFramework
#endif

extension DuelSetup {
    // All current Unity bouts share one command table. Legacy native sessions use their own renderer.
    var usesCourtRules: Bool {
        (mode == .versus || mode == .practice) && matchFormat == .solo1v1 && !originalWeapons
    }
}

/// Launch payload serialized to Unity `SF4NativeBridge.LaunchMatchJson`.
struct DuelUnityLaunchPayload: Encodable, Sendable {
    let playerHero: Int
    let opponentHero: Int
    let stageTheme: Int
    let aiDifficulty: Int
    let tvCast60Mode: Bool
    let glbRootPath: String
    // Plan C P2 pass-through fields (1:1 with Unity `MatchLaunchConfig`)
    let p1TalentPacked: Int
    let p2TalentPacked: Int
    let riftFloor: Int
    let riftBoss: Bool
    let enemyHealthBps: Int
    let enemyDamageBps: Int
    let riftModifierMask: Int
    let practiceMode: Bool
    let tutorialMode: Bool
    let practiceDummyMode: Int
    let showFrameAdvantage: Bool
    let comboTrialId: Int
    let roundsToWin: Int
    let initialPlayerHealthRatioBps: Int
    let playerRelicMask: Int
    var p1ModernControls: Bool = false
var p2ModernControls: Bool = true
var p2ControlMode: Int = 0
var localPlayerSeat: Int = 0
    var p1Variant20: Int = 0
    var p2Variant20: Int = 0
    var ghostAiEnabled: Bool = false
    var ghostProfilePacked: Int = 0
    var enable20ClashBind: Bool = true
    let courtRules: Bool
    let courtTrial: Bool
    var forgeSteelIdx: Int = 0
    var forgeTrailIdx: Int = 0
    var forgeChimeIdx: Int = 0
    var masterTrialStage: Int = 0
    var proMotion120: Bool = true
    var standoffEnabled: Bool = false
    var p1AutoPilot: Bool = false
    var p1GhostProfilePacked: Int = 0
    var p1MetaDamageBps: Int = 10000
    var p1MetaGuardBps: Int = 10000
    var p1HideHeadgear: Bool = false
    var p2HideHeadgear: Bool = false
    
    init(
        setup: DuelSetup,
        tvCast60Mode: Bool,
        practiceDummyMode: DuelPracticeDummyMode = .stand,
        showFrameAdvantage: Bool = false,
        comboTrialId: Int = 0,
        p1ModernControls: Bool = false,
        p2ModernControls: Bool = true,
        p2ControlMode: Int = 0,
        localPlayerSeat: Int = 0,
        p1Variant20: Int = 0,
        p2Variant20: Int = 0,
        ghostAiEnabled: Bool = false,
        ghostProfilePacked: Int = 0,
        enable20ClashBind: Bool = true,
        forgeSteelIdx: Int = 0,
        forgeTrailIdx: Int = 0,
        forgeChimeIdx: Int = 0,
        masterTrialStage: Int = 0,
        proMotion120: Bool = true,
        standoffEnabled: Bool? = nil,
        p1AutoPilot: Bool = false,
        p1GhostProfilePacked: Int = 0,
        p1MetaDamageBps: Int = 10000,
        p1MetaGuardBps: Int = 10000,
        extraRiftModifierMask: Int = 0,
        p1HideHeadgear: Bool = false,
        p2HideHeadgear: Bool = false
    ) {
        let trial = setup.courtTrial != nil
        self.courtTrial = trial
        self.playerHero = Self.unityHeroIndex(setup.hero)
        self.opponentHero = Self.unityHeroIndex(setup.opponentHero)
        self.stageTheme = Self.unityStageIndex(setup.stageTheme)
        self.aiDifficulty = Self.unityDifficultyIndex(setup.difficulty)
        self.tvCast60Mode = tvCast60Mode
        self.glbRootPath = Bundle.main.resourceURL?.path ?? ""
        self.p1TalentPacked = trial ? 0 : (Int(setup.talents.indices.contains(0) ? setup.talents[0].packedByte : 0))
        self.p2TalentPacked = trial ? 0 : (Int(setup.talents.indices.contains(1) ? setup.talents[1].packedByte : 0))
        self.riftFloor = trial ? 0 : (setup.towerFloor?.floor ?? 0)
        self.riftBoss = trial ? false : (setup.towerFloor?.isBoss ?? false)
        self.enemyHealthBps = trial ? 10000 : setup.enemyHealthBps
        self.enemyDamageBps = trial ? 10000 : setup.enemyDamageBps
        self.riftModifierMask = trial ? 0 : (Self.computeRiftModifierMask(setup: setup) | extraRiftModifierMask)
        self.practiceMode = setup.mode == .practice
        self.tutorialMode = setup.mode == .tutorial
        self.practiceDummyMode = Int((setup.mode == .practice && setup.usesCourtRules ? DuelPracticeDummyMode.counterAttack : practiceDummyMode).rawValue)
        self.showFrameAdvantage = showFrameAdvantage || setup.mode == .practice
        self.comboTrialId = setup.mode == .practice && !setup.usesCourtRules ? max(1, comboTrialId) : 0
        self.roundsToWin = setup.roundsToWin
        self.initialPlayerHealthRatioBps = trial ? 10000 : setup.initialPlayerHealthRatioBps
        self.playerRelicMask = trial ? 0 : (Self.computePlayerRelicMask(setup.playerRelics))
        self.p1ModernControls = p1ModernControls
        self.p2ModernControls = p2ModernControls
        self.p2ControlMode = trial ? 0 : p2ControlMode
        self.localPlayerSeat = trial ? 0 : localPlayerSeat
        self.p1Variant20 = trial ? 0 : p1Variant20
        self.p2Variant20 = trial ? 0 : p2Variant20
        self.ghostAiEnabled = !trial && ghostAiEnabled
        self.ghostProfilePacked = trial ? 0 : ghostProfilePacked
        self.enable20ClashBind = trial || enable20ClashBind
        self.courtRules = setup.usesCourtRules && (trial || enable20ClashBind)
        self.forgeSteelIdx = forgeSteelIdx
        self.forgeTrailIdx = forgeTrailIdx
        self.forgeChimeIdx = forgeChimeIdx
        self.masterTrialStage = setup.usesCourtRules ? 0 : masterTrialStage
        self.proMotion120 = proMotion120
        self.standoffEnabled = trial ? false : (standoffEnabled ?? (setup.towerFloor?.isBoss ?? false))
        self.p1AutoPilot = !trial && p1AutoPilot
        self.p1GhostProfilePacked = trial ? 0 : p1GhostProfilePacked
        self.p1MetaDamageBps = trial ? 10000 : p1MetaDamageBps
        self.p1MetaGuardBps = trial ? 10000 : p1MetaGuardBps
        self.p1HideHeadgear = p1HideHeadgear
        self.p2HideHeadgear = p2HideHeadgear
    }

    private static func computeRiftModifierMask(setup: DuelSetup) -> Int {
        var mask = 0
        if let floor = setup.towerFloor {
            if floor.isBoss { mask |= 1 }        // bit0: enemy heavy/finisher hyper-armor
            if floor.floor >= 6 { mask |= 2 }    // bit1: enemy +35% shadow energy gain
        }
        if setup.playerRelics.contains(.steelBastion) || setup.playerRelics.contains(.vampiricGuard) {
            mask |= 4                            // bit2: player block chip immunity
        }
        return mask
    }

    private static func computePlayerRelicMask(_ relics: [DuelRiftRelic]) -> Int {
        var mask = 0
        for relic in relics {
            switch relic {
            case .thunderParry:   mask |= (1 << 0)
            case .crimsonEdge:    mask |= (1 << 1)
            case .bloodMoon:      mask |= (1 << 2)
            case .shadowSurge:    mask |= (1 << 3)
            case .ironWill:       mask |= (1 << 4)
            case .windStep:       mask |= (1 << 5)
            case .executionBlade: mask |= (1 << 6)
            case .steelBastion:   mask |= (1 << 7)
            case .lightningCombo: mask |= (1 << 8)
            case .vampiricGuard:  mask |= (1 << 9)
            case .titanImpact:    mask |= (1 << 10)
            case .phoenixAsh:     mask |= (1 << 11)
            }
        }
        return mask
    }

    private static func unityHeroIndex(_ hero: DuelGame.Hero) -> Int {
        switch hero {
        case .wuYong: return 0
        case .gale: return 1
        case .ember: return 2
        case .liu: return 3
        }
    }

    private static func unityStageIndex(_ theme: DuelStageTheme) -> Int {
        switch theme {
        case .sanctuary: return 0
        case .bambooShrine: return 1
        case .crimsonCliff: return 2
        case .frostBridge: return 3
        }
    }

    private static func unityDifficultyIndex(_ difficulty: DuelGame.Difficulty) -> Int {
        switch difficulty {
        case .learning: return 0
        case .challenging: return 1
        case .master: return 2
        }
    }
}

/// 60Hz input snapshot pushed from SwiftUI touch/gamepad controls into Unity `SF4NativeBridge.PushInputJson`.
struct DuelUnityInputPayload: Encodable, Equatable, Sendable {
    let moveX: Int
    let vertical: Int
    let weapon: Bool
    let weaponHeld: Bool
    let heavy: Bool
    let kick: Bool
    let ranged: Bool
    let shadow: Bool
    let guardHeld: Bool
    let quickThrow: Bool
    let ultimate: Bool
    var assistHeld: Bool = false
    var impact: Bool = false
    var modernSpecial: Bool = false

    init(
        moveX: Int,
        vertical: Int,
        weapon: Bool,
        weaponHeld: Bool = false,
        heavy: Bool,
        kick: Bool,
        ranged: Bool,
        shadow: Bool,
        guardHeld: Bool,
        quickThrow: Bool = false,
        ultimate: Bool = false,
        assistHeld: Bool = false,
        impact: Bool = false,
        modernSpecial: Bool = false
    ) {
        self.moveX = moveX
        self.vertical = vertical
        self.weapon = weapon
        self.weaponHeld = weaponHeld
        self.heavy = heavy
        self.kick = kick
        self.ranged = ranged
        self.shadow = shadow
        self.guardHeld = guardHeld
        self.quickThrow = quickThrow
        self.ultimate = ultimate
        self.assistHeld = assistHeld
        self.impact = impact
        self.modernSpecial = modernSpecial
    }

    var hasOneShotButtons: Bool {
        weapon || heavy || kick || ranged || shadow || quickThrow || ultimate || impact || modernSpecial
    }

    /// Zero-JSON compact wire format `"mX,v,bits"` decoded directly by `SF4NativeBridge.TryParseCompactInput`.
    var compactWireString: String {
        var bits = 0
        if weapon { bits |= (1 << 0) }
        if weaponHeld { bits |= (1 << 1) }
        if heavy { bits |= (1 << 2) }
        if kick { bits |= (1 << 3) }
        if ranged { bits |= (1 << 4) }
        if shadow { bits |= (1 << 5) }
        if guardHeld { bits |= (1 << 6) }
        if quickThrow { bits |= (1 << 7) }
        if ultimate { bits |= (1 << 8) }
        if assistHeld { bits |= (1 << 9) }
        if impact { bits |= (1 << 10) }
        if modernSpecial { bits |= (1 << 11) }
        return "\(moveX),\(vertical),\(bits)"
    }

    private enum CodingKeys: String, CodingKey {
        case moveX, vertical, weapon, weaponHeld, heavy, kick, ranged, shadow, quickThrow, ultimate
        case guardHeld = "guard"
        case assistHeld, impact, modernSpecial
    }
}

/// Live HUD state posted back from Unity URP combat engine via C extern callback.
struct DuelUnityHudSnapshot: Decodable, Equatable, Sendable {
    let p1Hp: Int
    let p1MaxHp: Int
    let p1Energy: Int
    let p1Guard: Int
    let p1UltReady: Bool
    let p1RangedCd: Int
    let p1RangedCdSecTenths: Int
    let p1ShadowActive: Bool
    let p1BeastForm: Bool
    let p1IaidoPct: Int
    let p1PerchPct: Int
    let p1WakeupReady: Bool
    let p1ReviveReady: Bool
    let p2Hp: Int
    let p2MaxHp: Int
    let p2Energy: Int
    let p2Guard: Int
    let p2UltReady: Bool
    let p2ShadowActive: Bool
    let p2BeastForm: Bool
    let p2ReviveReady: Bool
    let p1Wins: Int
    let p2Wins: Int
    let roundNumber: Int
    let roundTimeSeconds: Int
    let isIntroActive: Bool
    let comboHits: Int
    let comboDamage: Int
    let p2ComboHits: Int
    let p2ComboDamage: Int
    let maxCombo: Int
    let counterHits: Int
    let parryCount: Int
    let banner: String
    let matchOver: Bool
    let winnerIndex: Int
    let hitSeq: Int
    let hitDmg: Int
    let hitTarget: Int
    let hitKind: Int
    let hitScreenX: Double
    let hitScreenY: Double
    let healSeq: Int
    let healAmt: Int
    let healTarget: Int
    let p1ThrowMode: Int
    // Plan C HUD telemetry (backward-compatible decodeIfPresent defaults)
    let p1FrameAdv: Int
    let frameAdvSeq: Int
    let p1HeroStacks: Int
    let p2HeroStacks: Int
    let p1IaidoTier: Int
    let comboTrialStep: Int
    let p1TotalHits: Int
    let p1TotalDamage: Int
    var p1Burnout: Bool = false
    var p2Burnout: Bool = false
    var p1VenomGreyHp: Int = 0
    var p2VenomGreyHp: Int = 0
    var p1Modern: Bool = false
    var p2Modern: Bool = true
    var p2ControlMode: Int = 0
    var p1PosX: Float = 0
    var p2PosX: Float = 0
    var clashBindTicks: Int = 0
    var clashWinsP1 = 0
    var clashWinsP2 = 0
    var clashLocked = false
    var precisionP1 = 0
    var replyHitsP1 = 0
    var deflectP1 = 0
    var blockP1 = 0
    var breakP1 = 0
    var replyP1 = 0
    var catchP1 = 0
    var catchCooldownP1 = 0
    var courtRules = false
    var p1StyleGrade: Int = 0
    var p1StylePoints: Int = 0
    var p1GhostPacked: Int = 0
    var p1WarriorOptId: Int = 0
    var p2WarriorOptId: Int = 0
    var p1FrameRibbon: String = ""
    var p2FrameRibbon: String = ""
    var masterTrialStage: Int = 0
    var masterTrialProgress: Int = 0
    var masterTrialTarget: Int = 0
    var masterTrialClearedMask: Int = 0
    var weatherAct: Int = 1
    var riftExecutions: Int = 0
    var whiffPunishes: Int = 0
    var sweetspotHits: Int = 0
    var tutorialBeat: Int = 0
    var cinematicLetterbox: Bool = false
    var p1PostureBroken: Bool = false
    var p2PostureBroken: Bool = false
    var standoffActive: Bool = false
    var standoffPhase: Int = 0
    var p1AutoPilotActive: Bool = false
    var p1SynergyMask: Int = 0
    var p2PerilousKind: Int = 0
    var p2PerilousSeq: Int = 0
    var deflectStreakP1: Int = 0
    var p1CombatArtReady: Bool = false
    var deathblowScreenX: Double = 0.5
    var deathblowScreenY: Double = 0.45
    init(
        p1Hp: Int,
        p1MaxHp: Int,
        p1Energy: Int,
        p1Guard: Int,
        p1UltReady: Bool,
        p1RangedCd: Int = 0,
        p1RangedCdSecTenths: Int = 0,
        p1ShadowActive: Bool = false,
        p1BeastForm: Bool = false,
        p1IaidoPct: Int = 0,
        p1PerchPct: Int = 0,
        p1WakeupReady: Bool = false,
        p1ReviveReady: Bool = false,
        p2Hp: Int,
        p2MaxHp: Int,
        p2Energy: Int,
        p2Guard: Int,
        p2UltReady: Bool = false,
        p2ShadowActive: Bool = false,
        p2BeastForm: Bool = false,
        p2ReviveReady: Bool = false,
        p1Wins: Int,
        p2Wins: Int,
        roundNumber: Int = 1,
        roundTimeSeconds: Int = 99,
        isIntroActive: Bool = false,
        comboHits: Int,
        comboDamage: Int = 0,
        p2ComboHits: Int = 0,
        p2ComboDamage: Int = 0,
        maxCombo: Int = 0,
        counterHits: Int = 0,
        parryCount: Int = 0,
        banner: String,
        matchOver: Bool,
        winnerIndex: Int,
        hitSeq: Int = 0,
        hitDmg: Int = 0,
        hitTarget: Int = 1,
        hitKind: Int = 0,
        hitScreenX: Double = 0.5,
        hitScreenY: Double = 0.44,
        healSeq: Int = 0,
        healAmt: Int = 0,
        healTarget: Int = 0,
        p1ThrowMode: Int = 0,
        p1FrameAdv: Int = 0,
        frameAdvSeq: Int = 0,
        p1HeroStacks: Int = 0,
        p2HeroStacks: Int = 0,
        p1IaidoTier: Int = 0,
        comboTrialStep: Int = -1,
        p1TotalHits: Int = 0,
        p1TotalDamage: Int = 0
    ) {
        self.p1Hp = p1Hp
        self.p1MaxHp = p1MaxHp
        self.p1Energy = p1Energy
        self.p1Guard = p1Guard
        self.p1UltReady = p1UltReady
        self.p1RangedCd = p1RangedCd
        self.p1RangedCdSecTenths = p1RangedCdSecTenths
        self.p1ShadowActive = p1ShadowActive
        self.p1BeastForm = p1BeastForm
        self.p1IaidoPct = p1IaidoPct
        self.p1PerchPct = p1PerchPct
        self.p1WakeupReady = p1WakeupReady
        self.p1ReviveReady = p1ReviveReady
        self.p2Hp = p2Hp
        self.p2MaxHp = p2MaxHp
        self.p2Energy = p2Energy
        self.p2Guard = p2Guard
        self.p2UltReady = p2UltReady
        self.p2ShadowActive = p2ShadowActive
        self.p2BeastForm = p2BeastForm
        self.p2ReviveReady = p2ReviveReady
        self.p1Wins = p1Wins
        self.p2Wins = p2Wins
        self.roundNumber = roundNumber
        self.roundTimeSeconds = roundTimeSeconds
        self.isIntroActive = isIntroActive
        self.comboHits = comboHits
        self.comboDamage = comboDamage
        self.p2ComboHits = p2ComboHits
        self.p2ComboDamage = p2ComboDamage
        self.maxCombo = maxCombo
        self.counterHits = counterHits
        self.parryCount = parryCount
        self.banner = banner
        self.matchOver = matchOver
        self.winnerIndex = winnerIndex
        self.hitSeq = hitSeq
        self.hitDmg = hitDmg
        self.hitTarget = hitTarget
        self.hitKind = hitKind
        self.hitScreenX = hitScreenX
        self.hitScreenY = hitScreenY
        self.healSeq = healSeq
        self.healAmt = healAmt
        self.healTarget = healTarget
        self.p1ThrowMode = p1ThrowMode
        self.p1FrameAdv = p1FrameAdv
        self.frameAdvSeq = frameAdvSeq
        self.p1HeroStacks = p1HeroStacks
        self.p2HeroStacks = p2HeroStacks
        self.p1IaidoTier = p1IaidoTier
        self.comboTrialStep = comboTrialStep
        self.p1TotalHits = p1TotalHits
        self.p1TotalDamage = p1TotalDamage
    }

    private enum CodingKeys: String, CodingKey {
        case p1Hp, p1MaxHp, p1Energy, p1Guard, p1UltReady, p1RangedCd, p1RangedCdSecTenths
        case p1ShadowActive, p1BeastForm, p1IaidoPct, p1PerchPct, p1WakeupReady, p1ReviveReady
        case p2Hp, p2MaxHp, p2Energy, p2Guard, p2UltReady, p2ShadowActive, p2BeastForm, p2ReviveReady
        case p1Wins, p2Wins, roundNumber, roundTimeSeconds, isIntroActive
        case comboHits, comboDamage, p2ComboHits, p2ComboDamage, maxCombo, counterHits, parryCount
        case banner, matchOver, winnerIndex
        case hitSeq, hitDmg, hitTarget, hitKind, hitScreenX, hitScreenY
        case healSeq, healAmt, healTarget, p1ThrowMode
        case p1FrameAdv, frameAdvSeq, p1HeroStacks, p2HeroStacks, p1IaidoTier, comboTrialStep
        case p1TotalHits, p1TotalDamage
        case p1Burnout, p2Burnout, p1VenomGreyHp, p2VenomGreyHp, p1Modern, p2Modern, p2ControlMode, p1PosX, p2PosX
        case clashBindTicks, clashWinsP1, clashWinsP2, clashLocked, p1StyleGrade, p1StylePoints, p1GhostPacked, p1WarriorOptId, p2WarriorOptId
        case precisionP1, replyHitsP1, deflectP1, blockP1, breakP1, replyP1, catchP1, catchCooldownP1, courtRules
        case p1FrameRibbon, p2FrameRibbon
        case masterTrialStage, masterTrialProgress, masterTrialTarget, masterTrialClearedMask
        case weatherAct, riftExecutions, whiffPunishes, sweetspotHits, tutorialBeat
        case cinematicLetterbox, p1PostureBroken, p2PostureBroken, standoffActive, standoffPhase
        case p1AutoPilotActive, p1SynergyMask
        case p2PerilousKind, p2PerilousSeq, deflectStreakP1, p1CombatArtReady, deathblowScreenX, deathblowScreenY
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        p1Hp = try c.decode(Int.self, forKey: .p1Hp)
        p1MaxHp = try c.decode(Int.self, forKey: .p1MaxHp)
        p1Energy = try c.decode(Int.self, forKey: .p1Energy)
        p1Guard = try c.decode(Int.self, forKey: .p1Guard)
        p1UltReady = try c.decode(Bool.self, forKey: .p1UltReady)
        p1RangedCd = try c.decodeIfPresent(Int.self, forKey: .p1RangedCd) ?? 0
        p1RangedCdSecTenths = try c.decodeIfPresent(Int.self, forKey: .p1RangedCdSecTenths) ?? 0
        p1ShadowActive = try c.decodeIfPresent(Bool.self, forKey: .p1ShadowActive) ?? false
        p1BeastForm = try c.decodeIfPresent(Bool.self, forKey: .p1BeastForm) ?? false
        p1IaidoPct = try c.decodeIfPresent(Int.self, forKey: .p1IaidoPct) ?? 0
        p1PerchPct = try c.decodeIfPresent(Int.self, forKey: .p1PerchPct) ?? 0
        p1WakeupReady = try c.decodeIfPresent(Bool.self, forKey: .p1WakeupReady) ?? false
        p1ReviveReady = try c.decodeIfPresent(Bool.self, forKey: .p1ReviveReady) ?? false
        p2Hp = try c.decode(Int.self, forKey: .p2Hp)
        p2MaxHp = try c.decode(Int.self, forKey: .p2MaxHp)
        p2Energy = try c.decode(Int.self, forKey: .p2Energy)
        p2Guard = try c.decode(Int.self, forKey: .p2Guard)
        p2UltReady = try c.decodeIfPresent(Bool.self, forKey: .p2UltReady) ?? (p2Energy >= 100)
        p2ShadowActive = try c.decodeIfPresent(Bool.self, forKey: .p2ShadowActive) ?? false
        p2BeastForm = try c.decodeIfPresent(Bool.self, forKey: .p2BeastForm) ?? false
        p2ReviveReady = try c.decodeIfPresent(Bool.self, forKey: .p2ReviveReady) ?? false
        p1Wins = try c.decode(Int.self, forKey: .p1Wins)
        p2Wins = try c.decode(Int.self, forKey: .p2Wins)
        roundNumber = try c.decodeIfPresent(Int.self, forKey: .roundNumber) ?? 1
        roundTimeSeconds = try c.decodeIfPresent(Int.self, forKey: .roundTimeSeconds) ?? 99
        isIntroActive = try c.decodeIfPresent(Bool.self, forKey: .isIntroActive) ?? false
        comboHits = try c.decode(Int.self, forKey: .comboHits)
        comboDamage = try c.decodeIfPresent(Int.self, forKey: .comboDamage) ?? 0
        p2ComboHits = try c.decodeIfPresent(Int.self, forKey: .p2ComboHits) ?? 0
        p2ComboDamage = try c.decodeIfPresent(Int.self, forKey: .p2ComboDamage) ?? 0
        maxCombo = try c.decodeIfPresent(Int.self, forKey: .maxCombo) ?? 0
        counterHits = try c.decodeIfPresent(Int.self, forKey: .counterHits) ?? 0
        parryCount = try c.decodeIfPresent(Int.self, forKey: .parryCount) ?? 0
        banner = try c.decodeIfPresent(String.self, forKey: .banner) ?? ""
        matchOver = try c.decode(Bool.self, forKey: .matchOver)
        winnerIndex = try c.decode(Int.self, forKey: .winnerIndex)
        hitSeq = try c.decodeIfPresent(Int.self, forKey: .hitSeq) ?? 0
        hitDmg = try c.decodeIfPresent(Int.self, forKey: .hitDmg) ?? 0
        hitTarget = try c.decodeIfPresent(Int.self, forKey: .hitTarget) ?? 1
        hitKind = try c.decodeIfPresent(Int.self, forKey: .hitKind) ?? 0
        hitScreenX = try c.decodeIfPresent(Double.self, forKey: .hitScreenX) ?? 0.5
        hitScreenY = try c.decodeIfPresent(Double.self, forKey: .hitScreenY) ?? 0.44
        healSeq = try c.decodeIfPresent(Int.self, forKey: .healSeq) ?? 0
        healAmt = try c.decodeIfPresent(Int.self, forKey: .healAmt) ?? 0
        healTarget = try c.decodeIfPresent(Int.self, forKey: .healTarget) ?? 0
        p1ThrowMode = try c.decodeIfPresent(Int.self, forKey: .p1ThrowMode) ?? 0
        p1FrameAdv = try c.decodeIfPresent(Int.self, forKey: .p1FrameAdv) ?? 0
        frameAdvSeq = try c.decodeIfPresent(Int.self, forKey: .frameAdvSeq) ?? 0
        p1HeroStacks = try c.decodeIfPresent(Int.self, forKey: .p1HeroStacks) ?? 0
        p2HeroStacks = try c.decodeIfPresent(Int.self, forKey: .p2HeroStacks) ?? 0
        p1IaidoTier = try c.decodeIfPresent(Int.self, forKey: .p1IaidoTier) ?? 0
        comboTrialStep = try c.decodeIfPresent(Int.self, forKey: .comboTrialStep) ?? -1
        p1TotalHits = try c.decodeIfPresent(Int.self, forKey: .p1TotalHits) ?? 0
        p1TotalDamage = try c.decodeIfPresent(Int.self, forKey: .p1TotalDamage) ?? 0
        p1Burnout = try c.decodeIfPresent(Bool.self, forKey: .p1Burnout) ?? false
        p2Burnout = try c.decodeIfPresent(Bool.self, forKey: .p2Burnout) ?? false
        p1VenomGreyHp = try c.decodeIfPresent(Int.self, forKey: .p1VenomGreyHp) ?? 0
        p2VenomGreyHp = try c.decodeIfPresent(Int.self, forKey: .p2VenomGreyHp) ?? 0
        p1Modern = try c.decodeIfPresent(Bool.self, forKey: .p1Modern) ?? false
        p2Modern = try c.decodeIfPresent(Bool.self, forKey: .p2Modern) ?? true
        p2ControlMode = try c.decodeIfPresent(Int.self, forKey: .p2ControlMode) ?? 0
        p1PosX = try c.decodeIfPresent(Float.self, forKey: .p1PosX) ?? 0
        p2PosX = try c.decodeIfPresent(Float.self, forKey: .p2PosX) ?? 0
        clashBindTicks = try c.decodeIfPresent(Int.self, forKey: .clashBindTicks) ?? 0
        clashWinsP1 = try c.decodeIfPresent(Int.self, forKey: .clashWinsP1) ?? 0
        clashWinsP2 = try c.decodeIfPresent(Int.self, forKey: .clashWinsP2) ?? 0
        clashLocked = try c.decodeIfPresent(Bool.self, forKey: .clashLocked) ?? false
        precisionP1 = try c.decodeIfPresent(Int.self, forKey: .precisionP1) ?? 0
        replyHitsP1 = try c.decodeIfPresent(Int.self, forKey: .replyHitsP1) ?? 0
        deflectP1 = try c.decodeIfPresent(Int.self, forKey: .deflectP1) ?? 0
        blockP1 = try c.decodeIfPresent(Int.self, forKey: .blockP1) ?? 0
        breakP1 = try c.decodeIfPresent(Int.self, forKey: .breakP1) ?? 0
        replyP1 = try c.decodeIfPresent(Int.self, forKey: .replyP1) ?? 0
        catchP1 = try c.decodeIfPresent(Int.self, forKey: .catchP1) ?? 0
        catchCooldownP1 = try c.decodeIfPresent(Int.self, forKey: .catchCooldownP1) ?? 0
        courtRules = try c.decodeIfPresent(Bool.self, forKey: .courtRules) ?? false
        p1StyleGrade = try c.decodeIfPresent(Int.self, forKey: .p1StyleGrade) ?? 0
        p1StylePoints = try c.decodeIfPresent(Int.self, forKey: .p1StylePoints) ?? 0
        p1GhostPacked = try c.decodeIfPresent(Int.self, forKey: .p1GhostPacked) ?? 0
        p1WarriorOptId = try c.decodeIfPresent(Int.self, forKey: .p1WarriorOptId) ?? 0
        p2WarriorOptId = try c.decodeIfPresent(Int.self, forKey: .p2WarriorOptId) ?? 0
        p1FrameRibbon = try c.decodeIfPresent(String.self, forKey: .p1FrameRibbon) ?? ""
        p2FrameRibbon = try c.decodeIfPresent(String.self, forKey: .p2FrameRibbon) ?? ""
        masterTrialStage = try c.decodeIfPresent(Int.self, forKey: .masterTrialStage) ?? 0
        masterTrialProgress = try c.decodeIfPresent(Int.self, forKey: .masterTrialProgress) ?? 0
        masterTrialTarget = try c.decodeIfPresent(Int.self, forKey: .masterTrialTarget) ?? 0
        masterTrialClearedMask = try c.decodeIfPresent(Int.self, forKey: .masterTrialClearedMask) ?? 0
        weatherAct = try c.decodeIfPresent(Int.self, forKey: .weatherAct) ?? 1
        riftExecutions = try c.decodeIfPresent(Int.self, forKey: .riftExecutions) ?? 0
        whiffPunishes = try c.decodeIfPresent(Int.self, forKey: .whiffPunishes) ?? 0
        sweetspotHits = try c.decodeIfPresent(Int.self, forKey: .sweetspotHits) ?? 0
        tutorialBeat = try c.decodeIfPresent(Int.self, forKey: .tutorialBeat) ?? 0
        cinematicLetterbox = try c.decodeIfPresent(Bool.self, forKey: .cinematicLetterbox) ?? false
        p1PostureBroken = try c.decodeIfPresent(Bool.self, forKey: .p1PostureBroken) ?? false
        p2PostureBroken = try c.decodeIfPresent(Bool.self, forKey: .p2PostureBroken) ?? false
        standoffActive = try c.decodeIfPresent(Bool.self, forKey: .standoffActive) ?? false
        standoffPhase = try c.decodeIfPresent(Int.self, forKey: .standoffPhase) ?? 0
        p1AutoPilotActive = try c.decodeIfPresent(Bool.self, forKey: .p1AutoPilotActive) ?? false
        p1SynergyMask = try c.decodeIfPresent(Int.self, forKey: .p1SynergyMask) ?? 0
        p2PerilousKind = try c.decodeIfPresent(Int.self, forKey: .p2PerilousKind) ?? 0
        p2PerilousSeq = try c.decodeIfPresent(Int.self, forKey: .p2PerilousSeq) ?? 0
        deflectStreakP1 = try c.decodeIfPresent(Int.self, forKey: .deflectStreakP1) ?? 0
        p1CombatArtReady = try c.decodeIfPresent(Bool.self, forKey: .p1CombatArtReady) ?? false
        deathblowScreenX = try c.decodeIfPresent(Double.self, forKey: .deathblowScreenX) ?? 0.5
        deathblowScreenY = try c.decodeIfPresent(Double.self, forKey: .deathblowScreenY) ?? 0.45
    }
}

// The shared banner can belong to either fighter and disappears before
// some reply windows close. Only compare the local player's event counters.
private struct CourtExchangeFeedback {
    private var previous = 0
    private var manual = 0
    private var clock = 0
    private(set) var assisted = false
    private(set) var lowestEnemyGuard = 1000

    mutating func observe(_ hud: DuelUnityHudSnapshot) {
        if !hud.courtRules || hud.isIntroActive || hud.roundTimeSeconds > clock ||
           hud.deflectP1 < previous || hud.precisionP1 < manual {
            self = Self()
        }
        clock = hud.roundTimeSeconds
        guard hud.courtRules, !hud.isIntroActive else { return }
        if hud.deflectP1 > previous {
            assisted = hud.precisionP1 == manual && !hud.p1AutoPilotActive
        }
        previous = hud.deflectP1
        manual = hud.precisionP1
        lowestEnemyGuard = min(lowestEnemyGuard, max(0, hud.p2Guard))
    }

    func cue(_ hud: DuelUnityHudSnapshot) -> String {
        if hud.p1AutoPilotActive { return "守住了" }
        if assisted { return hud.banner.hasPrefix("强接 · ") ? "强接成功" : "接刃成功" }
        return "弹刀成功"
    }

    func retry(_ trial: DuelCourtTrial, _ hud: DuelUnityHudSnapshot, hero: DuelGame.Hero) -> String {
        switch trial {
        case .precision:
            if hud.precisionP1 == 1 { return "还差一次。松开御，下一击落下前再点" }
            if hud.deflectP1 > hud.precisionP1 { return "接刃挡住了攻击。下一局试着在落刃前点御" }
            if hud.blockP1 > 0 { return "已格挡 \(hud.blockP1) 次。晚一点按御，别一直按住" }
            return "看对手挥臂，快碰到你时点一次御"
        case .riposte:
            if hud.deflectP1 == 0 { return "先在落刃前点御，再按武器追击" }
            switch hero {
            case .wuYong: return "弹开后按武器回锋，敌退就加前追击"
            case .gale: return "沉山起手慢，弹开的一刻就按武器"
            case .ember: return "弹开后用棍梢追击，别再向前挤"
            case .liu: return "贴身再弹刀，立即按武器打短拳"
            }
        case .fracture:
            if lowestEnemyGuard >= 1000 { return "敌人防守时用重击，敌人出手时点御" }
            let percent = max(1, (lowestEnemyGuard + 9) / 10)
            let tip = lowestEnemyGuard <= 220 ? "再弹开一击就有机会破势" : "对方格挡时接重击，别等架势回满"
            return "敌方架势最低剩 \(percent)%。\(tip)"
        }
    }
}

// Unity can deliver its winner callback before the last HUD packet. Only a
// fresh match with a complete final score can award a trial result.
private struct CourtTrialAttempt {
    private var started = false
    private var invalid = false

    mutating func accept(_ hud: DuelUnityHudSnapshot) -> Bool {
        if !started {
            // Reject trailing victory packets when the player immediately retries.
            guard !hud.matchOver, hud.roundNumber == 1, hud.p1Wins == 0, hud.p2Wins == 0,
                  hud.precisionP1 == 0, hud.replyHitsP1 == 0, hud.breakP1 == 0 else { return false }
            started = true
        }
        if hud.p1AutoPilotActive || hud.p2ControlMode != 0 || !hud.courtRules ||
            hud.standoffActive || hud.masterTrialStage != 0 {
            invalid = true
        }
        return true
    }

    func canScore(_ hud: DuelUnityHudSnapshot, setup: DuelSetup) -> Bool {
        guard started, !invalid, setup.courtTrial != nil, setup.mode == .versus,
              setup.usesCourtRules, setup.p2ControlMode == 0, setup.localPlayerSeat == 0,
              setup.towerFloor == nil, hud.courtRules, !hud.p1AutoPilotActive, hud.p2ControlMode == 0,
              hud.matchOver, hud.roundNumber == 1, hud.p1MaxHp > 0, hud.p2MaxHp > 0,
              hud.winnerIndex == 0 || hud.winnerIndex == 1 else { return false }
        let wins = hud.winnerIndex == 0 ? hud.p1Wins : hud.p2Wins
        return wins > 0 && wins == setup.roundsToWin
    }
}

/// Manages optional Unity-as-a-Library (`UnityFramework.xcframework`) runtime lifecycle.
/// When `UnityFramework` is not embedded (e.g. standard SceneKit CI builds), `isFrameworkAvailable`
/// returns `false` and the app seamlessly runs the native SceneKit engine with zero overhead.
@MainActor
final class DuelUnityRuntime: ObservableObject {
    static let shared = DuelUnityRuntime()

    private static weak var sharedInstanceRef: DuelUnityRuntime?
    private static weak var sharedUnityWindowRef: UIWindow?
    private static var isBootingUnity: Bool = false

    @Published private(set) var latestHud: DuelUnityHudSnapshot?
    @Published private(set) var lastMatchWinnerIndex: Int?
    @Published private(set) var isMatchPaused: Bool = false
    @Published var preferUnityRendererWhenBundled: Bool = true

    /// Lightweight callback for UIKit controls (`DuelWeaponControls`) so 20Hz HUD updates refresh
    /// Shadow/Ultimate/Ranged button gauges without triggering SwiftUI hierarchy relayouts.
    var onHudSnapshotUpdated: ((DuelUnityHudSnapshot) -> Void)?

    private let encoder = JSONEncoder()
    private let decoder = JSONDecoder()
    private var isSceneReady = false
    private(set) var isArenaMounted = false
    private var activeMountEpoch: Int = 0
    private var matchEpoch: Int = 0
    private var recordedOutcomeEpoch: Int = -1
    private var activeSetup: DuelSetup?
    private var trialAttempt = CourtTrialAttempt()
    fileprivate private(set) var exchangeFeedback = CourtExchangeFeedback()
    fileprivate var trialScored: Bool {
        guard let setup = activeSetup, let hud = latestHud else { return false }
        return trialAttempt.canScore(hud, setup: setup)
    }
    private var pendingLaunchPayload: DuelUnityLaunchPayload?
    private var coldBootRetryTask: Task<Void, Never>?
    private var lastSentInputWire: String?
    private var lastCombatMoodShadow: Bool?
    private var lastCombatMoodIntense: Bool?

#if canImport(UnityFramework)
    private var ufw: UnityFramework?
    private var isBooted = false
#endif
    private weak var unityWindowRef: UIWindow?

    /// Non-eager static window check for `AppDelegate.supportedInterfaceOrientationsFor` so cold launch
    /// NEVER constructs `DuelUnityRuntime.shared` before the user actually enters a duel.
    static func isUnityWindowStatic(_ window: UIWindow?) -> Bool {
        if isBootingUnity { return true }
        guard let window else { return false }
        if let ref = sharedUnityWindowRef, window === ref { return true }
        if window.windowLevel == .normal - 1 { return true }
        if let rootVC = window.rootViewController {
            let className = NSStringFromClass(type(of: rootVC))
            if className.contains("Unity") || className.contains("SplashScreen") { return true }
        }
        return false
    }

    static func handleMemoryWarningIfBooted() {
        sharedInstanceRef?.handleMemoryWarning()
    }

    /// Returns true if `window` is UnityFramework's internal hidden takeover window.
    func isUnityWindow(_ window: UIWindow?) -> Bool {
        guard let window else { return false }
        if let unityWindowRef, window === unityWindowRef { return true }
        return Self.isUnityWindowStatic(window)
    }

    private var observers: [NSObjectProtocol] = []

    private init() {
        Self.sharedInstanceRef = self
        let nc = NotificationCenter.default
        // Synchronous MainActor.assumeIsolated on queue: .main preserves strict FIFO event order
        // with zero per-snapshot Task allocations!
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnBridgeReady"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleBridgeReady()
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnLaunchAck"),
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.handleLaunchAck()
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnHudSnapshot"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let json = note.userInfo?["json"] as? String
            MainActor.assumeIsolated {
                if let json {
                    self?.handleHudSnapshotJSON(json)
                }
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnHapticEvent"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let style = (note.userInfo?["style"] as? NSNumber)?.intValue ?? 0
            let intensity = (note.userInfo?["intensity"] as? NSNumber)?.floatValue ?? 0.7
            MainActor.assumeIsolated {
                self?.handleHapticEvent(style: style, intensity: intensity)
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnSoundEvent"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let cueRaw = note.userInfo?["cue"] as? String
            let volume = (note.userInfo?["volume"] as? NSNumber)?.floatValue ?? 0.80
            let pan = (note.userInfo?["pan"] as? NSNumber)?.floatValue ?? 0.0
            let pitchScale = (note.userInfo?["pitchScale"] as? NSNumber)?.floatValue ?? 1.0
            MainActor.assumeIsolated {
                if let cueRaw {
                    self?.handleSoundEvent(cueRaw: cueRaw, volume: volume, pan: pan, pitchScale: pitchScale)
                }
            }
        })
        observers.append(nc.addObserver(
            forName: Notification.Name("BladeRiftUnity.OnMatchFinished"),
            object: nil,
            queue: .main
        ) { [weak self] note in
            let winner = (note.userInfo?["winnerIndex"] as? NSNumber)?.intValue ?? 0
            MainActor.assumeIsolated {
                self?.handleMatchFinished(winnerIndex: winner)
            }
        })
        observers.append(nc.addObserver(
            forName: ProcessInfo.thermalStateDidChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncThermalTargetFps()
            }
        })
        observers.append(nc.addObserver(
            forName: DuelControlPreferences.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            MainActor.assumeIsolated {
                self?.syncThermalTargetFps()
            }
        })
        // Run strictly AFTER UnityAppController's synchronous `applicationDidBecomeActive:` so Unity
        // NEVER secretly resumes its 60fps Metal loop or unhides its takeover window outside Duel!
        observers.append(nc.addObserver(
            forName: UIApplication.didBecomeActiveNotification,
            object: nil,
            queue: .main
        ) { _ in
            Task { @MainActor in
                let runtime = DuelUnityRuntime.shared
                if let unityWindow = runtime.unityWindowRef {
                    unityWindow.isHidden = true
                    unityWindow.isUserInteractionEnabled = false
                    unityWindow.windowLevel = .normal - 1
                }
                if !runtime.isArenaMounted {
                    runtime.pauseUnity(true)
                }
            }
        })
    }

    /// True only when `UnityFramework.xcframework` was linked and embedded into this app bundle.
    var isFrameworkAvailable: Bool {
#if canImport(UnityFramework)
        return Self.unityFrameworkBundleURL != nil
#else
        return false
#endif
    }

    var shouldUseUnityRenderer: Bool {
        isFrameworkAvailable && preferUnityRendererWhenBundled
    }

    private static var unityFrameworkBundleURL: URL? {
        guard let frameworksURL = Bundle.main.privateFrameworksURL else { return nil }
        let candidate = frameworksURL.appendingPathComponent("UnityFramework.framework", isDirectory: true)
        return FileManager.default.fileExists(atPath: candidate.path) ? candidate : nil
    }

    /// Boots UnityFramework lazily, hides Unity's own takeover UIWindow so SwiftUI touch controls
    /// and HUD remain interactive on top, and returns Unity's live Metal rootView for embedding.
    func ensureRootView() -> UIView? {
#if canImport(UnityFramework)
        guard let frameworkURL = Self.unityFrameworkBundleURL,
              let bundle = Bundle(url: frameworkURL) else {
            return nil
        }
        let hostWindow = UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role != .windowExternalDisplayNonInteractive }
            .flatMap(\.windows)
            .first { $0.isKeyWindow && !isUnityWindow($0) }
            ?? UIApplication.shared.connectedScenes
            .compactMap { $0 as? UIWindowScene }
            .filter { $0.session.role != .windowExternalDisplayNonInteractive }
            .flatMap(\.windows)
            .first { !isUnityWindow($0) }

        if !bundle.isLoaded {
            bundle.load()
        }
        if ufw == nil,
           let principal = bundle.principalClass as? UnityFramework.Type {
            ufw = principal.getInstance()
        }
        guard let ufw else { return nil }
        if !isBooted {
            Self.isBootingUnity = true
            defer { Self.isBootingUnity = false }
            ufw.setDataBundleId("com.unity3d.framework")
            ufw.runEmbedded(withArgc: CommandLine.argc, argv: CommandLine.unsafeArgv, appLaunchOpts: nil)
            isBooted = true
        }
        if let unityWindow = ufw.appController()?.window {
            unityWindowRef = unityWindow
            Self.sharedUnityWindowRef = unityWindow
            unityWindow.isHidden = true
            unityWindow.isUserInteractionEnabled = false
            unityWindow.windowLevel = .normal - 1
        }
        hostWindow?.makeKeyAndVisible()
        return ufw.appController()?.rootView
#else
        return nil
#endif
    }

    func mountArena(into container: UIView, setup: DuelSetup, tvCast60Mode: Bool) -> Int {
        activeMountEpoch &+= 1
        let epoch = activeMountEpoch
        isArenaMounted = true
        updateIdleTimer()
        if let unityView = ensureRootView() {
            unityView.removeFromSuperview()
            unityView.frame = container.bounds
            unityView.autoresizingMask = [.flexibleWidth, .flexibleHeight]
            unityView.isUserInteractionEnabled = false
            container.addSubview(unityView)
            pauseUnity(false)
            launchMatch(setup: setup, tvCast60Mode: tvCast60Mode)
        }
        return epoch
    }

    func unmountArena(mountEpoch: Int, container: UIView) {
        // Ignore stale dismantle callbacks if a replacement arena has already mounted!
        guard mountEpoch == activeMountEpoch else { return }
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        pendingLaunchPayload = nil
        lastSentInputWire = nil
        lastCombatMoodShadow = nil
        lastCombatMoodIntense = nil
        isArenaMounted = false
        isMatchPaused = false
        updateIdleTimer()

        // Ensure Unity is briefly unpaused so its PlayerLoop drains UnloadMatch and frees 150-300 MB of GLB/GPU memory!
        pauseUnity(false)
        sendMessage(object: "SF4NativeBridge", method: "UnloadMatch", message: "")

#if canImport(UnityFramework)
        // Re-home Unity's rootView cleanly back onto its hidden window so Unity's rootViewController
        // NEVER holds a detached view during portrait orientation transitions!
        if let unityView = ufw?.appController()?.rootView, unityView.superview === container {
            unityView.removeFromSuperview()
            if let unityWindow = unityWindowRef {
                unityView.frame = unityWindow.bounds
                if let rootVC = unityWindow.rootViewController, rootVC.view !== unityView {
                    rootVC.view.addSubview(unityView)
                } else {
                    unityWindow.addSubview(unityView)
                }
            }
        }
#endif
        stopMatchAudio()
        Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 120_000_000)
            guard let self, !self.isArenaMounted, self.activeMountEpoch == mountEpoch else { return }
            self.pauseUnity(true)
        }
    }

    private func updateIdleTimer() {
        let over = (latestHud?.matchOver ?? false) || (lastMatchWinnerIndex != nil)
        UIApplication.shared.isIdleTimerDisabled = isArenaMounted && !isMatchPaused && !over
    }

    func launchMatch(
        setup: DuelSetup,
        tvCast60Mode: Bool,
        practiceDummyMode: DuelPracticeDummyMode = .stand,
        showFrameAdvantage: Bool = false,
        comboTrialId: Int = 0
    ) {
        let eco = DuelEsportsEcosystemStore.shared
        let tower = DuelRiftTowerStore.shared
        let forge = eco.forgeLoadout
        let activeDojoRival = eco.activeDojoRivalId.flatMap { id in
            DuelEsportsEcosystemStore.asyncDojoLadder.first(where: { $0.id == id })
        }
        let enemyGhostPacked = activeDojoRival?.ghostPackedCode ?? eco.playerGhostPackedCode
        let isTowerRun = setup.towerFloor != nil
        let meta = tower.progress.metaUpgrades
        let dailyModMask = (isTowerRun && tower.activeRun?.isDailyChallenge == true)
            ? DuelRiftTower.dailyChallenge().modifierMask
            : 0
        if setup.courtTrial != nil {
            pendingP2ControlMode = 0
            pendingLocalSeat = 0
        }
        let payload = DuelUnityLaunchPayload(
            setup: setup,
            tvCast60Mode: tvCast60Mode,
            practiceDummyMode: practiceDummyMode,
            showFrameAdvantage: showFrameAdvantage,
            comboTrialId: comboTrialId,
            p1ModernControls: DuelControlPreferences.shared.controlStyle == .modern,
            p2ModernControls: DuelControlPreferences.shared.p2ControlStyle == .modern,
            p2ControlMode: pendingP2ControlMode,
            localPlayerSeat: pendingLocalSeat,
            p1Variant20: eco.selectedP1VariantCode,
            p2Variant20: eco.selectedP2VariantCode,
            ghostAiEnabled: eco.ghostChallengeEnabled || activeDojoRival != nil,
            ghostProfilePacked: enemyGhostPacked,
            enable20ClashBind: true,
            forgeSteelIdx: forge.steelPatternIdx,
            forgeTrailIdx: forge.bladeTrailIdx,
            forgeChimeIdx: forge.parryChimeIdx,
            masterTrialStage: 0,
            proMotion120: !tvCast60Mode && DuelControlPreferences.shared.graphicsTier == .ultra,
            p1AutoPilot: eco.p1AutoPilotLaunch && pendingP2ControlMode == 0,
            p1GhostProfilePacked: eco.playerGhostPackedCode,
            p1MetaDamageBps: isTowerRun ? meta.playerMetaDamageBps : 10000,
            p1MetaGuardBps: isTowerRun ? meta.playerMetaGuardBps : 10000,
            extraRiftModifierMask: dailyModMask,
            p1HideHeadgear: !DuelControlPreferences.shared.isHeadgearWorn(for: setup.hero),
            p2HideHeadgear: !DuelControlPreferences.shared.isHeadgearWorn(for: setup.opponentHero)
        )
        matchEpoch &+= 1
        let epoch = matchEpoch
        recordedOutcomeEpoch = -1
        trialAttempt = CourtTrialAttempt()
        exchangeFeedback = CourtExchangeFeedback()
        activeSetup = setup
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        pendingLaunchPayload = payload
        latestHud = nil
        lastMatchWinnerIndex = nil
        isMatchPaused = false
        lastSentInputWire = nil
        lastCombatMoodShadow = nil
        lastCombatMoodIntense = nil
        updateIdleTimer()

        // Activate native 37-cue Foley synthesizer + stage-themed adaptive Eastern martial BGM.
        DuelOriginalSound.shared.setStageTheme(setup.stageTheme)
        DuelOriginalSound.shared.setActive(true)
        DuelAdaptiveBGM.shared.setStageTheme(setup.stageTheme)
        DuelAdaptiveBGM.shared.setMode(.battle, paused: false)
        DuelAdaptiveBGM.shared.updateCombatMood(shadowBlend: 0, intense: 0)
        DuelHapticsEngine.shared.prepare()

        if isSceneReady {
            syncThermalTargetFps()
            sendLaunchPayload(payload)
        } else {
            // Bounded 5-second cold-boot retry loop; cancelled immediately on OnBridgeReady / OnLaunchAck / first HUD snapshot!
            coldBootRetryTask = Task { @MainActor [weak self] in
                for delayMs in [600, 900, 1200, 1200, 1100] {
                    try? await Task.sleep(nanoseconds: UInt64(delayMs) * 1_000_000)
                    guard let self, !Task.isCancelled, self.isArenaMounted, self.matchEpoch == epoch else { return }
                    if let pending = self.pendingLaunchPayload {
                        self.syncThermalTargetFps()
                        self.sendLaunchPayload(pending)
                    } else {
                        return
                    }
                }
            }
        }
    }

    func syncThermalTargetFps() {
        guard isArenaMounted else { return }
        let thermal = ProcessInfo.processInfo.thermalState
        let pref = DuelControlPreferences.shared.graphicsTier
        let tierCode: Int
        let capFps: Int
        switch pref {
        case .ultra:
            tierCode = (thermal == .serious || thermal == .critical) ? 2 : 3
            capFps = (thermal == .serious || thermal == .critical) ? 60 : 120
        case .auto:
            switch thermal {
            case .nominal:
                tierCode = 2
                capFps = 60
            case .fair:
                tierCode = 1
                capFps = 60
            case .serious:
                tierCode = 1
                capFps = 60
            case .critical:
                tierCode = 0
                capFps = 60
            @unknown default:
                tierCode = 2
                capFps = 60
            }
        case .high:
            tierCode = (thermal == .critical) ? 1 : 2
            capFps = 60
        case .balanced:
            tierCode = (thermal == .critical) ? 0 : 1
            capFps = 60
        case .thermalSafe:
            tierCode = 0
            capFps = 60
        }
        sendMessage(object: "SF4NativeBridge", method: "SetThermalTargetFps", message: String(capFps))
        sendMessage(object: "SF4NativeBridge", method: "SetGraphicsTier", message: String(tierCode))
    }

    private func sendLaunchPayload(_ payload: DuelUnityLaunchPayload) {
        guard let json = encodeJSON(payload) else { return }
        sendMessage(object: "SF4NativeBridge", method: "LaunchMatchJson", message: json)
    }

    private struct PracticeOptionsPayload: Encodable, Sendable {
        let dummyMode: Int
        let fillShadow: Bool
        let autoShadow: Bool
        let comboTrialId: Int
        let resetPositions: Bool
        let toggleBeastForm: Bool
    }

    func sendPracticeOptions(
        dummyMode: DuelPracticeDummyMode,
        fillShadow: Bool = false,
        autoShadow: Bool = false,
        comboTrialId: Int = 1,
        resetPositions: Bool = false,
        toggleBeastForm: Bool = false
    ) {
        guard activeSetup?.courtTrial == nil, isArenaMounted else { return }
        let payload = PracticeOptionsPayload(
            dummyMode: Int(dummyMode.rawValue),
            fillShadow: fillShadow,
            autoShadow: autoShadow,
            comboTrialId: comboTrialId,
            resetPositions: resetPositions,
            toggleBeastForm: toggleBeastForm
        )
        guard let json = encodeJSON(payload) else { return }
        sendMessage(object: "SF4NativeBridge", method: "SetPracticeOptionsJson", message: json)
    }

    // A tap on the bind banner must not latch the directional guard wire.
    // Ordinary touch and controller input keep their existing 12 bits.
    func tapClashDeflect() {
        guard isArenaMounted, !isMatchPaused, let hud = latestHud,
              !hud.courtRules, hud.clashBindTicks > 0 else { return }
        sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: "0,0,4096")
    }

    func pushInput(_ input: DuelUnityInputPayload) {
        guard isArenaMounted, !isMatchPaused else { return }
        let wire = input.compactWireString
        // Dedupe identical steady-state frames (always forward one-shot attack/skill triggers!)
        if !input.hasOneShotButtons && wire == lastSentInputWire { return }
        lastSentInputWire = wire
        sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: wire)
    }

    private var lastSentP2InputWire: String = ""
    var pendingP2ControlMode: Int = 0
    var pendingLocalSeat: Int = 0
    private var remoteSyncTickCounter: Int = 0

    func pushP2Input(_ input: DuelUnityInputPayload) {
        guard activeSetup?.courtTrial == nil, isArenaMounted, !isMatchPaused else { return }
        let wire = input.compactWireString
        if !input.hasOneShotButtons && wire == lastSentP2InputWire { return }
        lastSentP2InputWire = wire
        sendMessage(object: "SF4NativeBridge", method: "PushP2InputJson", message: wire)
    }

    func pushRawWire(_ wire: String, seat: Int) {
        guard activeSetup?.courtTrial == nil, isArenaMounted, !isMatchPaused else { return }
        sendMessage(object: "SF4NativeBridge", method: seat == 0 ? "PushInputJson" : "PushP2InputJson", message: wire)
    }

    func syncControlModeToUnity(p2Mode: Int? = nil) {
        let p1Mod = DuelControlPreferences.shared.controlStyle == .modern ? 1 : 0
        let p2Mod = DuelControlPreferences.shared.p2ControlStyle == .modern ? 1 : 0
        let mode = activeSetup?.courtTrial == nil ? (p2Mode ?? pendingP2ControlMode) : 0
        sendMessage(object: "SF4NativeBridge", method: "SetControlModeJson", message: "\(p1Mod),\(p2Mod),\(mode)")
    }

    func sendNextGen20Command(_ cmd: String) {
        guard activeSetup?.courtTrial == nil else { return }
        sendMessage(object: "SF4NativeBridge", method: "SetControlModeJson", message: cmd)
    }

    func setP1AutoPilot(_ enabled: Bool) {
        guard isArenaMounted, !enabled || activeSetup?.courtTrial == nil else { return }
        sendMessage(object: "SF4NativeBridge", method: "SetP1AutoPilot", message: enabled ? "1" : "0")
    }

    func setHeadgearWorn(_ worn: Bool, side: Int = 0) {
        guard isArenaMounted else { return }
        sendMessage(object: "SF4NativeBridge", method: "SetHeadgearJson", message: "\(side),\(worn ? 1 : 0)")
    }

    func pushRemoteSyncAnchor(_ anchor: String) {
        guard activeSetup?.courtTrial == nil, isArenaMounted else { return }
        sendMessage(object: "SF4NativeBridge", method: "PushRemoteSyncAnchor", message: anchor)
    }

    func setMatchPaused(_ paused: Bool) {
        guard isArenaMounted else { return }
        if paused {
            // Flush a neutral input packet BEFORE pausing so lifted thumbs never stick on resume!
            lastSentInputWire = "0,0,0"
            sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: "0,0,0")
        } else {
            lastSentInputWire = nil
        }
        isMatchPaused = paused
        updateIdleTimer()
        DuelOriginalSound.shared.setActive(!paused)
        DuelAdaptiveBGM.shared.setMode(.battle, paused: paused)
        sendMessage(object: "SF4NativeBridge", method: "SetPaused", message: paused ? "1" : "0")
    }

    func togglePause() {
        setMatchPaused(!isMatchPaused)
    }

    func handleSystemInterruption() {
        guard isArenaMounted, !isMatchPaused else { return }
        let over = (latestHud?.matchOver ?? false) || (lastMatchWinnerIndex != nil)
        guard !over else { return }
        setMatchPaused(true)
    }

    func requestRematch() {
        guard isArenaMounted else { return }
        matchEpoch &+= 1
        recordedOutcomeEpoch = -1
        trialAttempt = CourtTrialAttempt()
        exchangeFeedback = CourtExchangeFeedback()
        latestHud = nil
        lastMatchWinnerIndex = nil
        isMatchPaused = false
        lastSentInputWire = nil
        lastCombatMoodShadow = nil
        lastCombatMoodIntense = nil
        updateIdleTimer()
        DuelOriginalSound.shared.setActive(true)
        DuelAdaptiveBGM.shared.setMode(.battle, paused: false)
        DuelAdaptiveBGM.shared.updateCombatMood(shadowBlend: 0, intense: 0)
        // Always flush neutral input and explicit unpause before triggering Unity rematch!
        sendMessage(object: "SF4NativeBridge", method: "PushInputJson", message: "0,0,0")
        sendMessage(object: "SF4NativeBridge", method: "SetPaused", message: "0")
        sendMessage(object: "SF4NativeBridge", method: "RequestRematch", message: "")
    }

    func stopMatchAudio() {
        isMatchPaused = false
        DuelOriginalSound.shared.setActive(false)
        // Never kill Lobby BGM if the Lobby already took over audio before dismantleUIView ran!
        if DuelAdaptiveBGM.shared.currentMode != .lobby {
            DuelAdaptiveBGM.shared.setMode(.stopped)
        }
    }

    func handleMemoryWarning() {
#if canImport(UnityFramework)
        guard isBooted else { return }
        sendMessage(object: "SF4NativeBridge", method: "HandleMemoryWarning", message: "")
#endif
    }

    func pauseUnity(_ paused: Bool) {
#if canImport(UnityFramework)
        if isBooted {
            ufw?.pause(paused)
        }
#else
        _ = paused
#endif
    }

    private func sendMessage(object: String, method: String, message: String) {
#if canImport(UnityFramework)
        guard isBooted, let ufw else { return }
        ufw.sendMessageToGO(withName: object, functionName: method, message: message)
#else
        _ = (object, method, message)
#endif
    }

    private func encodeJSON<T: Encodable>(_ value: T) -> String? {
        guard let data = try? encoder.encode(value) else { return nil }
        return String(data: data, encoding: .utf8)
    }

    // MARK: - Callbacks from Unity C# `[DllImport("__Internal")]`

    fileprivate func handleBridgeReady() {
        isSceneReady = true
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        if let payload = pendingLaunchPayload {
            pendingLaunchPayload = nil
            sendLaunchPayload(payload)
        }
    }

    fileprivate func handleLaunchAck() {
        isSceneReady = true
        pendingLaunchPayload = nil
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
    }

    fileprivate func handleHudSnapshotJSON(_ json: String) {
        guard isArenaMounted else { return }
        guard let data = json.data(using: .utf8) else { return }
        let snapshot: DuelUnityHudSnapshot
        do {
            snapshot = try decoder.decode(DuelUnityHudSnapshot.self, from: data)
        } catch {
            NSLog("[DuelUnityBridge] Failed to decode HudSnapshot JSON: %@", String(describing: error))
            return
        }
        isSceneReady = true
        pendingLaunchPayload = nil
        coldBootRetryTask?.cancel()
        coldBootRetryTask = nil
        if activeSetup?.courtTrial != nil {
            guard recordedOutcomeEpoch != matchEpoch, trialAttempt.accept(snapshot) else { return }
        }
        exchangeFeedback.observe(snapshot)
        if latestHud != snapshot {
            latestHud = snapshot
        }
        if activeSetup?.courtTrial == nil && pendingP2ControlMode == 2 && pendingLocalSeat == 0 {
            remoteSyncTickCounter += 1
            if remoteSyncTickCounter >= 4 {
                remoteSyncTickCounter = 0
                let anchor = String(format: "%.3f,%d,%d,%d,%.3f,%d,%d,%d,%d,%d,%d", snapshot.p1PosX, snapshot.p1Hp, snapshot.p1Energy, snapshot.p1Guard, snapshot.p2PosX, snapshot.p2Hp, snapshot.p2Energy, snapshot.p2Guard, snapshot.p1Wins, snapshot.p2Wins, snapshot.roundNumber)
                DuelRemoteOnlineService.shared.sendSyncAnchor(anchor)
            }
        }

        let shadowActive = snapshot.p1ShadowActive || snapshot.p2ShadowActive
        let p1Low = Double(snapshot.p1Hp) / Double(max(1, snapshot.p1MaxHp)) < 0.30
        let p2Low = Double(snapshot.p2Hp) / Double(max(1, snapshot.p2MaxHp)) < 0.30
        let intense = snapshot.p1Wins >= 1 || snapshot.p2Wins >= 1 || p1Low || p2Low
        if lastCombatMoodShadow != shadowActive || lastCombatMoodIntense != intense {
            lastCombatMoodShadow = shadowActive
            lastCombatMoodIntense = intense
            DuelAdaptiveBGM.shared.updateCombatMood(
                shadowBlend: shadowActive ? 1.0 : 0.0,
                intense: intense ? 1.0 : 0.0
            )
        }
        if snapshot.matchOver {
            updateIdleTimer()
            recordMatchOutcomeIfNeeded(winnerIndex: snapshot.winnerIndex)
        }
        onHudSnapshotUpdated?(snapshot)
    }

    fileprivate func handleHapticEvent(style: Int, intensity: Float) {
        guard isArenaMounted else { return }
        let pattern: DuelHapticsEngine.Pattern
        switch style {
        case 0: pattern = .lightTap
        case 1: pattern = .heavyImpact
        case 2: pattern = .koFinishSlam
        case 3: pattern = .perfectParry
        case 4: pattern = .guardBreakShatter
        case 5: pattern = .shadowSurge
        case 6: pattern = .critClashDoublePulse
        case 7: pattern = .groundBounce
        case 8: pattern = .chargeLock
        case 9: pattern = .blockParry
        case 10: pattern = .enemyBlocked
        case 11: pattern = .perfectEvade
        case 12: pattern = .riftExecution
        case 13: pattern = .tipSweetspot
        case 14: pattern = .katanaSharp
        case 15: pattern = .greatswordDoubleThump
        case 16: pattern = .staffElasticBounce
        case 17: pattern = .beastTripleRake
        case 18: pattern = .deathblowCleave
        default: pattern = .heavyImpact
        }
        // Unified single off-main-thread CoreHaptics engine (no dual CHHapticEngine contention)
        DuelHapticsEngine.shared.play(pattern, intensity: intensity)
        // A clash, CPU parry or shattering guard can play the same pattern.
        // In Court, only a confirmed player event can grant an achievement.
        guard activeSetup?.courtTrial == nil, activeSetup?.usesCourtRules != true else { return }
        if style == 3 {
            DuelFeaturedCoordinator.shared.reportAchievement(.firstFixedParry)
        } else if style == 4 {
            DuelFeaturedCoordinator.shared.reportAchievement(.wallSplatFinisher)
        }
    }

    private func playForgedParryResonance(volume: Float, pan: Float, basePitch: Float) {
        let chimeIdx = DuelEsportsEcosystemStore.shared.forgeLoadout.parryChimeIdx
        switch chimeIdx {
        case 1: // 龙泉清越剑鸣
            DuelOriginalSound.shared.play(.perfectParryRing, volume: volume, pan: pan, pitchScale: basePitch * 1.14)
            DuelOriginalSound.shared.play(.greatswordChime, volume: volume * 0.72, pan: pan, pitchScale: 1.18)
        case 2: // 玄铁洪钟震音
            DuelOriginalSound.shared.play(.perfectParryRing, volume: volume * 0.92, pan: pan, pitchScale: basePitch * 0.84)
            DuelOriginalSound.shared.play(.roundGong, volume: volume * 0.56, pan: pan, pitchScale: 0.92)
        default: // 古琴泛音金石声
            DuelOriginalSound.shared.play(.perfectParryRing, volume: volume, pan: pan, pitchScale: basePitch)
        }
    }

    fileprivate func handleSoundEvent(cueRaw: String, volume: Float, pan: Float, pitchScale: Float = 1.0) {
        guard isArenaMounted else { return }
        if cueRaw == "riftExecution" {
            playForgedParryResonance(volume: min(1.0, volume), pan: pan, basePitch: 1.04)
            DuelOriginalSound.shared.play(.shunGokuSlash, volume: min(1.0, volume * 0.96), pan: pan, pitchScale: 1.06)
            DuelOriginalSound.shared.play(.phase2SlowMoBoom, volume: min(1.0, volume * 0.84), pan: pan, pitchScale: 0.94)
            DuelAdaptiveBGM.shared.triggerDucking(duration: 0.42)
            return
        }
        if cueRaw == "midnightPhase" {
            DuelOriginalSound.shared.play(.lightForm, volume: min(1.0, volume * 0.85), pan: pan, pitchScale: pitchScale)
            return
        }
        guard let cue = DuelOriginalAudioPCM.Cue(rawValue: cueRaw) else { return }
        if cue == .perfectParryRing {
            playForgedParryResonance(volume: volume, pan: pan, basePitch: pitchScale)
        } else {
            DuelOriginalSound.shared.play(cue, volume: volume, pan: pan, pitchScale: pitchScale)
        }
        switch cue {
        case .koFinishBoom:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 1.45)
        case .phase2SlowMoBoom:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 1.25)
        case .shunGokuSlash, .emperorVoidRoar, .beastRoar:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 0.90)
        case .guardBreak, .perfectParryRing, .bladeClashGrind, .shadowActivate:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 0.45)
        case .roundGong:
            DuelAdaptiveBGM.shared.triggerDucking(duration: 0.65)
        default:
            break
        }
    }

    fileprivate func handleMatchFinished(winnerIndex: Int) {
        guard isArenaMounted, activeSetup?.courtTrial == nil else { return }
        lastMatchWinnerIndex = winnerIndex
        if isMatchPaused {
            isMatchPaused = false
        }
        updateIdleTimer()
        recordMatchOutcomeIfNeeded(winnerIndex: winnerIndex)
    }

    private func recordMatchOutcomeIfNeeded(winnerIndex: Int) {
        guard recordedOutcomeEpoch != matchEpoch, let setup = activeSetup else { return }
        recordedOutcomeEpoch = matchEpoch
        if let trial = setup.courtTrial {
            if let final = latestHud, trialScored {
                trial.record(final, hero: setup.hero, difficulty: setup.difficulty)
            }
            return
        }
        let localSeat = (pendingP2ControlMode == 2) ? pendingLocalSeat : 0
        let won = (winnerIndex == localSeat)
        let hud = latestHud
        let parries = setup.usesCourtRules ? (hud?.precisionP1 ?? 0) : (hud?.parryCount ?? 0)
        let maxCombo = hud?.maxCombo ?? 0
        let localHp = (localSeat == 0) ? (hud?.p1Hp ?? 0) : (hud?.p2Hp ?? 0)
        let localMaxHp = max(1, (localSeat == 0) ? (hud?.p1MaxHp ?? 8100) : (hud?.p2MaxHp ?? 8100))
        let enemyDamage = (localSeat == 0)
            ? max(0, (hud?.p2MaxHp ?? 8100) - (hud?.p2Hp ?? 0))
            : max(0, (hud?.p1MaxHp ?? 8100) - (hud?.p1Hp ?? 0))
        if setup.towerFloor != nil {
            DuelRiftTowerStore.shared.recordFloorOutcome(
                won: won,
                remainingHealth: localHp,
                maxHealth: localMaxHp,
                parries: parries,
                guardBreaks: 0,
                damage: enemyDamage
            )
        } else {
            DuelRiftTowerStore.shared.recordStandardMatch(hero: setup.hero, won: won, parries: parries)
        }
        DuelEsportsEcosystemStore.shared.handleMatchCompleted(
            playerWon: won,
            peakStyleGrade: max(2, hud?.p1StyleGrade ?? 2),
            parryCount: parries,
            learnedGhostCode: hud?.p1GhostPacked ?? 0
        )
        if maxCombo >= 5 {
            DuelGameCenterService.shared.unlockAchievement(.comboFiveHit)
        }
        if parries >= 1 {
            DuelGameCenterService.shared.unlockAchievement(.firstPerfectParry)
            DuelFeaturedCoordinator.shared.reportAchievement(.firstFixedParry)
        }
        if (hud?.riftExecutions ?? 0) >= 1 {
            DuelGameCenterService.shared.unlockAchievement(.firstRiftExecution)
        }
        if (hud?.standoffPhase ?? 0) == 3 {
            DuelGameCenterService.shared.unlockAchievement(.standoffMaster)
        }
        if won && localHp >= localMaxHp {
            DuelGameCenterService.shared.unlockAchievement(.flawlessVictory)
        }
    }
}

/// UIView container that keeps Unity's embedded Metal surface sized cleanly across iPad SplitView/SlideOver/rotations.
private final class DuelUnityContainerView: UIView {
    override func layoutSubviews() {
        super.layoutSubviews()
        for sub in subviews where sub.frame != bounds {
            sub.frame = bounds
        }
    }
}

/// SwiftUI view embedding Unity's Metal `rootView` cleanly beneath SwiftUI controls and HUD.
struct DuelUnityArenaHostView: UIViewRepresentable {
    let setup: DuelSetup
    let tvCast60Mode: Bool

    final class Coordinator {
        var mountEpoch: Int = 0
        var launchedSetupId: UUID = UUID()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> UIView {
        let container = DuelUnityContainerView(frame: UIScreen.main.bounds)
        container.backgroundColor = .black
        container.isUserInteractionEnabled = false
        context.coordinator.launchedSetupId = setup.id
        context.coordinator.mountEpoch = DuelUnityRuntime.shared.mountArena(
            into: container,
            setup: setup,
            tvCast60Mode: tvCast60Mode
        )
        return container
    }

    func updateUIView(_ uiView: UIView, context: Context) {
        for sub in uiView.subviews where sub.frame != uiView.bounds {
            sub.frame = uiView.bounds
        }
        if context.coordinator.launchedSetupId != setup.id {
            context.coordinator.launchedSetupId = setup.id
            let nextSetup = setup
            let castMode = tvCast60Mode
            Task { @MainActor in
                DuelUnityRuntime.shared.launchMatch(setup: nextSetup, tvCast60Mode: castMode)
            }
        }
    }

    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator) {
        DuelUnityRuntime.shared.unmountArena(mountEpoch: coordinator.mountEpoch, container: uiView)
    }
}

private struct UnityFloatingDamageItem: Identifiable, Equatable {
    let id: Int
    let text: String
    let kind: Int
    let normX: Double
    let normY: Double
}

private struct UnityFloatingDamageView: View {
    let item: UnityFloatingDamageItem
    @State private var popped = false
    @State private var faded = false

    private var color: Color {
        switch item.kind {
        case 1: return Color(red: 1.0, green: 0.78, blue: 0.22)  // Crit / Counter blazing gold-orange
        case 2: return Color(red: 1.0, green: 0.54, blue: 0.20)  // Headshot molten amber-crimson
        case 3: return Color(red: 0.36, green: 0.94, blue: 1.0)  // Shadow / Ultimate ice-cyan
        case 4: return Color(red: 1.0, green: 0.24, blue: 0.20)  // Guard break crimson
        case 5: return Color(red: 0.34, green: 0.96, blue: 0.56) // Lifesteal emerald
        case 6: return Color(red: 0.66, green: 0.86, blue: 1.0)  // Blocked / chip steel-blue
        default: return Color(red: 0.98, green: 0.96, blue: 0.92) // Normal ivory
        }
    }

    private var fontSize: CGFloat {
        switch item.kind {
        case 4: return 30
        case 1: return 28
        case 3: return 27
        case 2: return 24
        case 5: return 21
        case 6: return 19
        default: return 20
        }
    }

    private var isImpactAccent: Bool {
        item.kind == 1 || item.kind == 3 || item.kind == 4
    }

    var body: some View {
        Text(item.text)
            .font(.system(size: fontSize, weight: .black, design: .rounded))
            .italic()
            .foregroundStyle(color)
            .shadow(color: .black.opacity(0.95), radius: 2.5, x: 0, y: 2)
            .scaleEffect(popped ? 1.0 : (isImpactAccent ? 1.62 : 1.38))
            .offset(y: faded ? -54 : (popped ? -15 : 0))
            .opacity(faded ? 0 : 1)
            .onAppear {
                withAnimation(.spring(response: 0.20, dampingFraction: 0.54)) {
                    popped = true
                }
                withAnimation(.easeOut(duration: 0.54).delay(0.20)) {
                    faded = true
                }
            }
            .allowsHitTesting(false)
    }
}

/// Custom Ghost of Tsushima angled katana-blade gauge silhouette (sharp inner bevel toward center clock, tapered outer blade tip).
private struct TsushimaBladeBarShape: Shape {
    let trailing: Bool

    func path(in rect: CGRect) -> Path {
        let bevel = min(rect.height * 0.85, rect.width * 0.08)
        let tip = min(rect.height * 0.45, rect.width * 0.04)
        var p = Path()
        if trailing {
            p.move(to: CGPoint(x: rect.minX + bevel, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - tip, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX, y: rect.maxY))
        } else {
            p.move(to: CGPoint(x: rect.minX, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX - bevel, y: rect.minY))
            p.addLine(to: CGPoint(x: rect.maxX, y: rect.maxY))
            p.addLine(to: CGPoint(x: rect.minX + tip, y: rect.maxY))
        }
        p.closeSubpath()
        return p
    }
}

// The guard warning starts at 260 / 1000. Mirror the mark with the fill,
// so both players can read the same threshold without relying on hue.
private struct UnityGuardThreshold: Shape {
    let trailing: Bool

    func path(in rect: CGRect) -> Path {
        let x = rect.minX + rect.width * (trailing ? 0.74 : 0.26)
        var path = Path()
        path.move(to: CGPoint(x: x, y: rect.minY))
        path.addLine(to: CGPoint(x: x, y: rect.maxY))
        return path
    }
}

/// Zero-GeometryReader Equatable Ghost of Tsushima blade-silhouette gauge bar using GPU-accelerated `scaleEffect`.
private struct UnityFighterGaugeView: View, Equatable {
    let name: String
    let hpRatio: Double
    let drainRatio: Double
    let hitFlash: Double
    let guardMeter: Int
    let energy: Int
    let wins: Int
    let roundsToWin: Int
    let ultReady: Bool
    let courtRules: Bool
    let shadowActive: Bool
    let beastForm: Bool
    let reviveReady: Bool
    let postureBroken: Bool
    let trailing: Bool

    private let brushedGold = Color(red: 0.92, green: 0.78, blue: 0.44)
    private let ivoryInk = Color(red: 0.97, green: 0.94, blue: 0.86)

    var body: some View {
        let energyRatio = min(1.0, max(0.0, Double(energy) / 100.0))
        let guardRatio = min(1.0, max(0.0, Double(guardMeter) / 1000.0))
        let guardDanger = postureBroken || guardMeter < 260
        let hpCritical = hpRatio < 0.28 && hpRatio > 0.0
        let shadowSkillReady = energy >= (courtRules ? 100 : 50)
        let anchor: UnitPoint = trailing ? .trailing : .leading
        VStack(alignment: trailing ? .trailing : .leading, spacing: 3) {
            HStack(spacing: 6) {
                if trailing {
                    statusChips
                    roundSeals
                    if !courtRules && reviveReady { reviveSigil }
                }
                Text(name)
                    .font(.system(size: 13, weight: .black, design: .serif))
                    .tracking(1.2)
                    .foregroundStyle(ivoryInk)
                    .shadow(color: .black.opacity(0.92), radius: 2, x: 0, y: 1)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
                if !trailing {
                    if !courtRules && reviveReady { reviveSigil }
                    roundSeals
                    statusChips
                }
            }

            hpBarView(anchor: anchor, hpCritical: hpCritical)
            guardBarView(anchor: anchor, guardRatio: guardRatio, guardDanger: guardDanger)
            energyBarView(anchor: anchor, energyRatio: energyRatio, shadowSkillReady: shadowSkillReady)
        }
        .allowsHitTesting(false)
    }

    private func hpBarView(anchor: UnitPoint, hpCritical: Bool) -> some View {
        let shape = TsushimaBladeBarShape(trailing: trailing)
        let startPt: UnitPoint = trailing ? .trailing : .leading
        let endPt: UnitPoint = trailing ? .leading : .trailing
        let fillColors: [Color] = hpCritical
            ? [Color(red: 0.96, green: 0.14, blue: 0.12), Color(red: 1.0, green: 0.42, blue: 0.16)]
            : [Color(red: 0.68, green: 0.12, blue: 0.12), Color(red: 0.88, green: 0.26, blue: 0.18)]
        let fillGradient = LinearGradient(colors: fillColors, startPoint: startPt, endPoint: endPt)
        let borderColor: Color = hpCritical
            ? Color(red: 1.0, green: 0.34, blue: 0.24).opacity(0.95)
            : (hitFlash > 0.1 ? Color.white.opacity(0.90) : brushedGold.opacity(0.68))
        let borderWidth: CGFloat = hpCritical ? 1.5 : 1.0
        return ZStack {
            shape.fill(Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.84))
            Rectangle()
                .fill(Color(red: 0.96, green: 0.80, blue: 0.36).opacity(0.92))
                .scaleEffect(x: max(0.0001, max(hpRatio, drainRatio)), y: 1, anchor: anchor)
            Rectangle()
                .fill(fillGradient)
                .scaleEffect(x: max(0.0001, hpRatio), y: 1, anchor: anchor)
            if hitFlash > 0.01 {
                Rectangle()
                    .fill(Color.white.opacity(hitFlash * 0.78))
                    .scaleEffect(x: max(0.0001, max(hpRatio, drainRatio)), y: 1, anchor: anchor)
            }
        }
        .clipShape(shape)
        .overlay(shape.stroke(borderColor, lineWidth: borderWidth))
        .shadow(color: .black.opacity(0.65), radius: 3, x: 0, y: 1.5)
        .frame(height: 13)
    }

    private func guardBarView(anchor: UnitPoint, guardRatio: Double, guardDanger: Bool) -> some View {
        let shape = TsushimaBladeBarShape(trailing: trailing)
        let fillColors: [Color] = postureBroken
            ? [Color(red: 1.0, green: 0.22, blue: 0.14), Color(red: 1.0, green: 0.72, blue: 0.24)]
            : (guardDanger
                ? [Color(red: 0.98, green: 0.36, blue: 0.16), Color(red: 1.0, green: 0.62, blue: 0.22)]
                : [Color(red: 0.82, green: 0.70, blue: 0.42), Color(red: 0.96, green: 0.88, blue: 0.64)])
        let strokeColor: Color = guardDanger
            ? Color(red: 1.0, green: 0.44, blue: 0.22).opacity(0.95)
            : brushedGold.opacity(0.50)
        return ZStack {
            shape.fill(Color.black.opacity(0.72))
            Rectangle()
                .fill(LinearGradient(colors: fillColors, startPoint: .leading, endPoint: .trailing))
                .scaleEffect(x: max(0.0001, guardRatio), y: 1, anchor: anchor)
        }
        .clipShape(shape)
        .overlay {
            if courtRules && !postureBroken {
                let threshold = UnityGuardThreshold(trailing: trailing)
                threshold.stroke(Color.black.opacity(0.84), lineWidth: 3)
                threshold.stroke(ivoryInk, lineWidth: 1)
            }
        }
        .overlay(shape.stroke(strokeColor, lineWidth: postureBroken ? 1.2 : 0.75))
        .shadow(color: postureBroken ? Color.red.opacity(0.75) : .clear, radius: 4)
        .frame(height: courtRules ? 7 : 5.5)
    }

    private func energyBarView(anchor: UnitPoint, energyRatio: Double, shadowSkillReady: Bool) -> some View {
        let shape = TsushimaBladeBarShape(trailing: trailing)
        let startPt: UnitPoint = trailing ? .trailing : .leading
        let endPt: UnitPoint = trailing ? .leading : .trailing
        let glowing = ultReady || shadowActive
        let fillColors: [Color] = glowing
            ? [Color(red: 0.98, green: 0.84, blue: 0.38), Color(red: 1.0, green: 0.97, blue: 0.82)]
            : (shadowSkillReady
                ? [Color(red: 0.22, green: 0.64, blue: 0.88), Color(red: 0.60, green: 0.92, blue: 0.98)]
                : [Color(red: 0.14, green: 0.36, blue: 0.58), Color(red: 0.28, green: 0.62, blue: 0.82)])
        let fillGradient = LinearGradient(colors: fillColors, startPoint: startPt, endPoint: endPt)
        let borderColor: Color = glowing
            ? brushedGold.opacity(0.96)
            : (shadowSkillReady ? Color(red: 0.44, green: 0.84, blue: 0.96).opacity(0.55) : Color.white.opacity(0.14))
        let borderWidth: CGFloat = glowing ? 1.15 : 0.65
        let dividerOpacity: Double = shadowSkillReady ? 0.72 : 0.34
        return ZStack {
            shape.fill(Color.black.opacity(0.68))
            Rectangle()
                .fill(fillGradient)
                .scaleEffect(x: max(0.0001, energyRatio), y: 1, anchor: anchor)
            Rectangle()
                .fill(Color.white.opacity(dividerOpacity))
                .frame(width: 1.2)
        }
        .clipShape(shape)
        .overlay(shape.stroke(borderColor, lineWidth: borderWidth))
        .frame(height: 6.0)
    }

    private var reviveSigil: some View {
        Image(systemName: "flame.fill")
            .font(.system(size: 9, weight: .black))
            .foregroundStyle(Color(red: 0.98, green: 0.78, blue: 0.36))
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private var statusChips: some View {
        if postureBroken {
            Text("⬢ 架势崩解")
                .font(.system(size: 9, weight: .black, design: .serif))
                .foregroundStyle(Color(red: 1.0, green: 0.94, blue: 0.84))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(red: 0.68, green: 0.10, blue: 0.08).opacity(0.95), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(red: 1.0, green: 0.78, blue: 0.34), lineWidth: 0.9))
        } else if courtRules {
            let percent = max(0, min(100, (guardMeter + 9) / 10))
            let status = guardMeter < 260 ? "势危" : "架势"
            let side = trailing ? "对手" : "我方"
            Text("\(status) \(percent)%" + (energy >= 100 ? "  ·  影满" : ""))
                .font(.system(size: 10, weight: .bold).monospacedDigit())
                .foregroundStyle(guardMeter < 260 ? Color(red: 1, green: 0.56, blue: 0.41) : brushedGold)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                .accessibilityLabel("\(side)\(name)\(guardMeter < 260 ? "架势告急" : "架势")")
                .accessibilityValue("剩余百分之\(percent)" + (energy >= 100 ? "，影能已满" : ""))
        } else if beastForm {
            Text("暗影兽")
                .font(.system(size: 9, weight: .black, design: .serif))
                .foregroundStyle(Color(red: 0.94, green: 0.72, blue: 1.0))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(red: 0.22, green: 0.06, blue: 0.30).opacity(0.90), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(red: 0.76, green: 0.44, blue: 0.96).opacity(0.65), lineWidth: 0.7))
        } else if shadowActive {
            Text("暗影态")
                .font(.system(size: 9, weight: .black, design: .serif))
                .foregroundStyle(Color(red: 0.64, green: 0.94, blue: 1.0))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(red: 0.06, green: 0.20, blue: 0.30).opacity(0.88), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(red: 0.44, green: 0.88, blue: 1.0).opacity(0.60), lineWidth: 0.7))
        } else if ultReady {
            Text("奥义满")
                .font(.system(size: 9, weight: .black, design: .serif))
                .foregroundStyle(Color(red: 1.0, green: 0.90, blue: 0.46))
                .padding(.horizontal, 5)
                .padding(.vertical, 1.5)
                .background(Color(red: 0.42, green: 0.14, blue: 0.08).opacity(0.92), in: RoundedRectangle(cornerRadius: 3))
                .overlay(RoundedRectangle(cornerRadius: 3).stroke(brushedGold.opacity(0.85), lineWidth: 0.8))
        }
    }

    private var roundSeals: some View {
        HStack(spacing: 5) {
            ForEach(0..<max(1, roundsToWin), id: \.self) { idx in
                let wonRound = idx < wins
                RoundedRectangle(cornerRadius: 1.5)
                    .fill(wonRound ? Color(red: 0.86, green: 0.22, blue: 0.16) : Color.black.opacity(0.55))
                    .overlay(
                        RoundedRectangle(cornerRadius: 1.5)
                            .stroke(wonRound ? brushedGold : Color.white.opacity(0.32), lineWidth: 0.9)
                    )
                    .frame(width: 7, height: 7)
                    .rotationEffect(.degrees(45))
            }
        }
    }
}

private extension DuelUnityHudSnapshot {
    // Six live simulation ticks per tenth. Round up so a valid input never
    // reads zero. Pauses and hit stop freeze this clock automatically.
    var courtReplyTenths: Int {
        guard courtRules, !p1PostureBroken, !p2PostureBroken, replyP1 > 0 else { return 0 }
        return (min(24, replyP1) + 5) / 6
    }
}

// All control surfaces consume the same snapshot. Unity decides which catch
// actually starts and spends energy only after the enhanced catch connects.
struct DuelCourtCatchState {
    let active: Bool
    let full: Bool
    let cooldown: Int
    let recovering: Bool

    init(_ snap: DuelUnityHudSnapshot?) {
        active = (snap?.catchP1 ?? 0) > 0
        full = (snap?.p1Energy ?? 0) >= 100
        cooldown = max(0, snap?.catchCooldownP1 ?? 0)
        recovering = snap?.p1Burnout == true || snap?.p1PostureBroken == true
    }

    var ready: Bool { !active && !recovering && cooldown == 0 }
    var enhanced: Bool { full && ready }
    var tenths: Int { (cooldown + 5) / 6 }
    var seconds: String { "\(tenths / 10).\(tenths % 10)" }
    var badge: String {
        if active { return full ? "强化中" : "接刃中" }
        if cooldown > 0 { return seconds + "s" }
        if recovering { return "回势" }
        return enhanced ? "强化" : "接刃"
    }
    var label: String {
        if active { return full ? "强化接刃中" : "接刃中" }
        if cooldown > 0 { return "影冷却 \(seconds) 秒" }
        if recovering { return "回势中" }
        return enhanced ? "强化接刃" : "接刃"
    }
    var hint: String {
        guard ready else { return label }
        return enhanced ? "轻点强化接刃，接住才耗满气，额外削去一百点架势" : "敌刃将至时轻点接刃，满气自动强化"
    }
}

private struct UnityMoveListQuickOverlay: View {
    let hero: DuelGame.Hero
    let courtRules: Bool
    let onClose: () -> Void

    private let brushedGold = Color(red: 0.92, green: 0.78, blue: 0.44)

    private var moves: [(String, String)] {
        if courtRules {
            let art = DuelCourtArt.route(hero)
            return [
                ("轻点御 · 弹刀", "落刃前点御，连点会缩短时机。长按御格挡"),
                hero == .wuYong
                    ? ("弹刀后 0.4 秒", "武器回锋，命中可转防。前＋武器逐浪追步，下＋武器掠沙扫腿")
                    : ("弹刀后按武器", "0.4 秒内追击「\(art.name)」。\(art.effect)"),
                ("崩架 · 处决", "敌方架势耗尽，靠近按武器处决"),
                ("影 / 接刃", "两键任选。满气自动强化，接刃延长至约 0.43 秒"),
                ("强化接刃", "接住才耗尽影能，额外削去 100 点架势"),
                ("远程 · 探步", "点按或前＋远程前冲，后＋远程后撤")
            ]
        }
        switch hero {
        case .wuYong:
            return [
                ("轻攻 ×3", "太刀三连斩（可接暗影取消）"),
                ("前 + 攻 / 暗影", "恶鬼贯穿抛摔（扎穿甩至身后）"),
                ("中立长按攻击", "居合蓄力重斩（蓄满破防暴击）"),
                ("暗器键", "召唤幕府鬼武士死士协同突袭"),
                ("满能奥义", "奥义 · 瞬狱杀（闪现背后五连斩）")
            ]
        case .gale:
            return [
                ("轻攻 ×3", "军团重剑霸体连斩"),
                ("暗器键", "26 节熔金锁链勾魂重摔"),
                ("中立长按攻击", "重剑破势裂地斩（暗影态破防）"),
                ("暗影键 / 下+暗影", "圣骑冲锋斩 / 裂地追击（倒地可追）"),
                ("满能奥义", "奥义 · 军团裁决（锁链牵引跃空重劈）")
            ]
        case .ember:
            return [
                ("暗器键", "腾云攀棍（躲避地面攻击，接攻击/下坠）"),
                ("攀棍 + 后 + 攻", "回马金箍反跃打击"),
                ("轻攻 ×3 / 上+攻", "如意金箍连击 / 对空挑棍"),
                ("暗影键", "天柱降临（击倒+金箍气场强化）"),
                ("满能奥义", "奥义 · 擎天金箍（凌空腾云砸落）")
            ]
        case .liu:
            return [
                ("暗器键", "暗影苦无远程突刺"),
                ("暗影键（人形态）", "暗影兽觉醒变身（永久爪击吸血）"),
                ("暗影键（兽形态）", "裂空爪突进 / 暗影扑击（倒地可追）"),
                ("近身 前/后 + 攻", "前投 / 背投（被抓时按攻可拆投）"),
                ("满能奥义（兽形态）", "奥义 · 虚空浩劫（暴虐多段利爪风暴）")
            ]
        }
    }

    var body: some View {
        ZStack {
            Color.black.opacity(0.80).ignoresSafeArea()
                .onTapGesture { onClose() }
            VStack(alignment: .leading, spacing: 10) {
                HStack {
                    Text("\(hero.name) · 武录招式")
                        .font(.system(size: 18, weight: .black, design: .serif))
                        .tracking(1.6)
                        .foregroundStyle(brushedGold)
                    Spacer()
                    Button(action: onClose) {
                        Text("收卷")
                            .font(.system(size: 12, weight: .heavy, design: .serif))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .padding(.vertical, 5)
                            .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 4))
                            .overlay(RoundedRectangle(cornerRadius: 4).stroke(brushedGold.opacity(0.55), lineWidth: 0.9))
                    }
                    .buttonStyle(.plain)
                }
                Rectangle().fill(brushedGold.opacity(0.35)).frame(height: 1)
                ForEach(moves, id: \.0) { row in
                    HStack(alignment: .top, spacing: 10) {
                        Text(row.0)
                            .font(.system(size: 12, weight: .black, design: .serif))
                            .foregroundStyle(Color(red: 0.96, green: 0.80, blue: 0.44))
                            .frame(width: 112, alignment: .leading)
                        Text(row.1)
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.90))
                        Spacer(minLength: 0)
                    }
                }
                Text(courtRules ? "接刃落空会露出破绽，冷却结束后可再用。脱离压制后长按御回势更快，血量越低恢复越慢。" : "剑道核心：落刃轻点【御】完美招架 / 【→前+御】迎刃识破反制奥义并开必暴一闪 · 长按【御】或【←后】稳守 · 右弧【破势/变式】一键瞬发")
                    .font(.system(size: 11, weight: .bold))
                    .foregroundStyle(Color(red: 0.92, green: 0.86, blue: 0.72).opacity(0.78))
                    .padding(.top, 4)
            }
            .padding(20)
            .frame(maxWidth: 490)
            .background(Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.94), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(brushedGold.opacity(0.60), lineWidth: 1.1))
        }
    }
}

private struct DuelPerilousKanjiOverlay: View {
    let kind: Int
    let seq: Int
    @State private var pulse = false

    private var cueText: String {
        switch kind {
        case 1: return "突刺 · 前+垫步看破"
        case 2: return "下扫 · 跳跃踩头"
        case 3: return "危投 · 后撤闪避"
        default: return ""
        }
    }

    var body: some View {
        VStack(spacing: 4) {
            Text("危")
                .font(.system(size: 72, weight: .black, design: .serif))
                .foregroundStyle(Color(red: 1.0, green: 0.16, blue: 0.12))
                .shadow(color: Color(red: 1.0, green: 0.08, blue: 0.06).opacity(0.95), radius: 18)
                .shadow(color: .black.opacity(0.85), radius: 6, y: 3)
                .scaleEffect(pulse ? 1.08 : 0.94)
            Text(cueText)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(Color(red: 1.0, green: 0.92, blue: 0.86))
                .padding(.horizontal, 12)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color(red: 0.52, green: 0.04, blue: 0.04).opacity(0.88)))
                .overlay(Capsule().stroke(Color(red: 1.0, green: 0.25, blue: 0.18).opacity(0.9), lineWidth: 1.2))
        }
        .id(seq)
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.18).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

private struct DuelDeathblowReticleOverlay: View {
    @State private var pulse = false

    var body: some View {
        ZStack {
            Circle()
                .stroke(Color(red: 1.0, green: 0.18, blue: 0.12).opacity(0.95), lineWidth: 3)
                .frame(width: 68, height: 68)
                .scaleEffect(pulse ? 1.16 : 0.92)
            Circle()
                .fill(Color(red: 0.96, green: 0.10, blue: 0.08))
                .frame(width: 24, height: 24)
                .shadow(color: Color(red: 1.0, green: 0.12, blue: 0.08), radius: 14)
            Text("忍殺")
                .font(.system(size: 12, weight: .black, design: .serif))
                .foregroundStyle(Color.white)
                .offset(y: 48)
                .shadow(color: .black.opacity(0.9), radius: 4)
        }
        .allowsHitTesting(false)
        .onAppear {
            withAnimation(.easeInOut(duration: 0.22).repeatForever(autoreverses: true)) {
                pulse = true
            }
        }
    }
}

/// Live SwiftUI HUD mirror driven by Unity `SF4CombatEngine` snapshots when Unity URP is active.
/// Features zero-GeometryReader GPU-scaled SF4 drain bars with white hit-flash, radial screen-edge impact
/// strobe, slanted katana-slash cinematic callout banners, 1.5s lingering tiered combo counters, guard
/// integrity gauges, independent heal popups, loading scrim, and Gamepad/Settings/MoveList pause menu.
struct DuelUnityHudOverlay: View {
    let session: DuelSession
    let setup: DuelSetup
    let onExit: (() -> Void)?
    var onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil
    var onTowerRestart: (() -> Void)? = nil
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @ObservedObject private var unity = DuelUnityRuntime.shared
    @ObservedObject private var towerStore = DuelRiftTowerStore.shared
    @ObservedObject private var prefs = DuelControlPreferences.shared
    @ObservedObject private var featured = DuelFeaturedCoordinator.shared
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @StateObject private var gamepad = DuelGamepadMenuMonitor()
    @State private var p1DrainRatio: Double = 1.0
    @State private var p2DrainRatio: Double = 1.0
    @State private var p1HitFlash: Double = 0.0
    @State private var p2HitFlash: Double = 0.0
    @State private var edgeFlashColor: Color = .clear
    @State private var edgeFlashOpacity: Double = 0.0
    @State private var edgeFlashToken: Int = 0
    @State private var p1DisplayComboHits: Int = 0
    @State private var p1DisplayComboDmg: Int = 0
    @State private var p1ComboLingerToken: Int = 0
    @State private var p1ComboPopScale: CGFloat = 1.0
    @State private var p2DisplayComboHits: Int = 0
    @State private var p2DisplayComboDmg: Int = 0
    @State private var p2ComboLingerToken: Int = 0
    @State private var p2ComboPopScale: CGFloat = 1.0
    @State private var damagePopups: [UnityFloatingDamageItem] = []
    @State private var lastSeenHitSeq: Int = 0
    @State private var lastSeenHealSeq: Int = 0
    @State private var popupGeneration: Int = 0
    @State private var lastCourtBlock: Int = 0
    @State private var showingSettingsSheet = false
    @State private var showingMoveList = false
    @State private var practiceDummyMode: DuelPracticeDummyMode = .counterAttack
    @State private var practiceAutoShadow = false
    @State private var showingPracticeDrawer: Bool
    @State private var practiceTrialIndex: Int = 0
    @State private var selectedMasterTrialStage: Int = 0
    @State private var tutorialBeat: DuelPrologueState.Beat = .threeHitPressure
    @State private var prologueExecutionCleared = false
    @State private var tutorialSkipped = false
    @State private var tutorialStartParryCount: Int = 0
    @State private var tutorialStartExecutions: Int = 0
    @State private var tutorialRewarded = false
    @State private var loadingTimedOut = false
    @State private var oneFingerHolding = false
    @State private var standoffTouchHolding = false
    @State private var inkSlashOpacity: Double = 0.0
    @State private var inkSlashLabel: String = ""
    @State private var inkSlashToken: Int = 0

    init(
        session: DuelSession,
        setup: DuelSetup,
        onExit: (() -> Void)?,
        onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil,
        onTowerRestart: (() -> Void)? = nil
    ) {
        self.session = session
        self.setup = setup
        self.onExit = onExit
        self.onTowerAdvance = onTowerAdvance
        self.onTowerRestart = onTowerRestart
        _showingPracticeDrawer = State(initialValue: setup.mode == .practice)
    }

    private var heroComboTrials: [DuelComboTrial] {
        DuelComboTrial.trials(for: setup.hero)
    }

    private var activePracticeTrial: DuelComboTrial? {
        guard setup.mode == .practice, !setup.usesCourtRules, !heroComboTrials.isEmpty else { return nil }
        return heroComboTrials[practiceTrialIndex % heroComboTrials.count]
    }

    private var snap: DuelUnityHudSnapshot {
        unity.latestHud ?? DuelUnityHudSnapshot(
            p1Hp: 8100, p1MaxHp: 8100, p1Energy: 0, p1Guard: 1000, p1UltReady: false,
            p2Hp: 8100, p2MaxHp: 8100, p2Energy: 0, p2Guard: 1000,
            p1Wins: 0, p2Wins: 0, roundNumber: 1, roundTimeSeconds: 99,
            comboHits: 0, banner: "", matchOver: false, winnerIndex: -1
        )
    }

    private var p1HpRatio: Double {
        min(1.0, max(0.0, Double(snap.p1Hp) / Double(max(1, snap.p1MaxHp))))
    }

    private var p2HpRatio: Double {
        min(1.0, max(0.0, Double(snap.p2Hp) / Double(max(1, snap.p2MaxHp))))
    }

    private var isMatchOver: Bool {
        snap.matchOver || unity.lastMatchWinnerIndex != nil
    }

    private var isPauseModalVisible: Bool {
        unity.isMatchPaused && !isMatchOver
    }

    private var resolvedWinnerIndex: Int {
        snap.matchOver ? snap.winnerIndex : (unity.lastMatchWinnerIndex ?? snap.winnerIndex)
    }

    var body: some View {
        hudLifecycleLayer
            .onChange(of: snap.blockP1) { count in
                guard snap.courtRules, count > 0 else {
                    lastCourtBlock = 0
                    return
                }
                lastCourtBlock = count
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) {
                    if lastCourtBlock == count { lastCourtBlock = 0 }
                }
            }
            .onChange(of: snap.healSeq) { newHealSeq in
                handleHealSeqChange(newHealSeq)
            }
            .onChange(of: snap.p1Hp) { _ in
                handleP1HpChange()
            }
            .onChange(of: snap.p2Hp) { _ in
                handleP2HpChange()
            }
            .onChange(of: snap.roundNumber) { _ in
                handleRoundNumberChange()
            }
    }

    private var hudLifecycleLayer: some View {
        hudCombatLayer
            .onAppear {
                gamepad.start()
                gamepad.onAction = { action in
                    handleGamepadMenuAction(action)
                }
                gamepad.setMenuActive(isPauseModalVisible || isMatchOver)
            }
            .onChange(of: isPauseModalVisible || isMatchOver) { active in
                gamepad.setMenuActive(active && !showingSettingsSheet && !showingMoveList)
            }
            .onChange(of: showingSettingsSheet || showingMoveList) { subModal in
                gamepad.setMenuActive((isPauseModalVisible || isMatchOver) && !subModal)
            }
            .onChange(of: scenePhase) { phase in
                if phase != .active && !isMatchOver {
                    session.clearInput()
                    unity.setMatchPaused(true)
                }
            }
            .onDisappear {
                gamepad.stop()
                session.shutdown()
            }
    }

    private var hudCombatLayer: some View {
        hudBaseZStack
            .onChange(of: unity.latestHud) { _ in
                evaluateTutorialProgress()
            }
            .onChange(of: snap.hitSeq) { newSeq in
                handleHitSeqChange(newSeq)
            }
            .onChange(of: snap.banner) { newBanner in
                handleBannerChange(newBanner)
            }
            .onChange(of: snap.comboHits) { hits in
                handleP1ComboChange(hits)
            }
            .onChange(of: snap.p2ComboHits) { hits in
                handleP2ComboChange(hits)
            }
    }

    // Standalone BladeRift: keep combat readable without changing hit events,
    // frame data, haptics, slash effects, or the embedded duty app's HUD.
    private var suppressDecorativeCombatText: Bool {
        Bundle.main.bundleIdentifier == "com.kriswu.bladerift"
    }

    private var courtReceipt: String? {
        guard snap.courtRules else { return nil }
        switch snap.banner {
        // Named techniques are broadcast for either fighter. A personal
        // counter cue must come from replyP1, not the shared callout.
        case "看肩起势 · 迎刃时接", "交锋": return snap.banner
        default: return nil
        }
    }

    private func gamepadHint(_ family: DuelPeripheralInput.GamepadGlyphFamily) -> String {
        guard snap.courtRules else { return family.quickHintLine }
        // Match the existing peripheral router, including custom classic bindings.
        let modern = prefs.controlStyle == .modern
        func glyph(_ slot: DuelControlPreferences.GamepadButtonSlot) -> String {
            switch (family, slot) {
            case (.playStation, .buttonX): return "□"
            case (.playStation, .buttonY): return "△"
            case (.playStation, .buttonA): return "✕"
            case (.playStation, .buttonB): return "○"
            case (.playStation, .leftShoulder), (.mfi, .leftShoulder): return "L1"
            case (.playStation, .rightShoulder), (.mfi, .rightShoulder): return "R1"
            case (.playStation, .leftTrigger), (.mfi, .leftTrigger): return "L2"
            case (.playStation, .rightTrigger), (.mfi, .rightTrigger): return "R2"
            default: return slot.rawValue
            }
        }
        let attackKey = glyph(modern ? .buttonX : prefs.gamepadWeaponButton)
        let shadowKey = glyph(modern ? .buttonY : prefs.gamepadShadowButton)
        let guardKey = glyph(modern ? .leftShoulder : prefs.gamepadGuardButton)
        let probeKey = glyph(modern ? .buttonB : prefs.gamepadRangedButton)
        let kickKey = glyph(modern ? .buttonA : prefs.gamepadKickButton)
        if snap.p2PostureBroken { return "敌已崩架   靠近按 \(attackKey) 处决" }
        if snap.courtReplyTenths > 0 { return "\(unity.exchangeFeedback.cue(snap))   按 \(attackKey) 追击「\(DuelCourtArt.route(setup.hero).name)」" }
        let catchState = DuelCourtCatchState(snap)
        return "\(guardKey)点按弹刀／长按格挡  \(attackKey)斩  \(shadowKey)\(catchState.label)  \(probeKey)探步  \(kickKey)踢"
    }

    private var hudBaseZStack: some View {
        ZStack {
            // Full-screen color-coded radial screen-edge impact strobe (zero Unity GPU pass cost!)
            if edgeFlashOpacity > 0.005 {
                RadialGradient(
                    stops: [
                        .init(color: .clear, location: 0.42),
                        .init(color: edgeFlashColor.opacity(edgeFlashOpacity * 0.45), location: 0.78),
                        .init(color: edgeFlashColor.opacity(edgeFlashOpacity), location: 1.0)
                    ],
                    center: .center,
                    startRadius: 90,
                    endRadius: 520
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }

            // GOTY Sprint 2: 2.35:1 Cinematic Letterbox Black Bars during Deathblow / Ultimate / Standoff (0.18s silky slide!)
            cinematicLetterboxBars

            // ABD Pillar B: Kurosawa Sumi-e vermilion calligraphic diagonal "一闪" slash flash (zero idle GPU cost!)
            if inkSlashOpacity > 0.01 {
                kurosawaInkSlashOverlay
            }

            // Full-screen normalized viewport coordinate space matching Unity's camera projection 1:1
            GeometryReader { geo in
                ForEach(damagePopups) { item in
                    UnityFloatingDamageView(item: item)
                        .position(
                            x: geo.size.width * item.normX,
                            y: geo.size.height * item.normY
                        )
                }
                if snap.courtRules && snap.p2PostureBroken && !snap.matchOver {
                    DuelDeathblowReticleOverlay()
                        .position(
                            x: geo.size.width * CGFloat(snap.deathblowScreenX),
                            y: geo.size.height * CGFloat(snap.deathblowScreenY)
                        )
                }
                if snap.courtRules && snap.p2PerilousKind > 0 && !snap.matchOver {
                    DuelPerilousKanjiOverlay(kind: snap.p2PerilousKind, seq: snap.p2PerilousSeq)
                        .position(
                            x: geo.size.width * 0.5,
                            y: geo.size.height * 0.30
                        )
                }
            }
            .ignoresSafeArea()
            .allowsHitTesting(false)

            // Top HUD bar + independent non-overlapping callout banner (auto-fades cleanly during 2.35:1 cinematics!)
            VStack(spacing: 4) {
                topHudBar
                p1TacticalPillsRow
                Spacer()
            }
            .opacity(snap.cinematicLetterbox ? 0.08 : 1.0)
            .animation(.easeInOut(duration: 0.18), value: snap.cinematicLetterbox)

            // Keep round/interaction prompts; suppress decorative attack callouts in BladeRift.
            // The underlying banner event still drives the original ink slash and edge flash.
            if !snap.banner.isEmpty && courtReceipt == nil && (!suppressDecorativeCombatText
                || snap.isIntroActive || snap.standoffActive
                || isRoundEndFinisherBanner(snap.banner)
                || snap.banner.contains("试炼通关") || snap.banner.contains("试炼达成")
                || snap.banner == "已重置站位") {
                VStack {
                    calloutBanner(snap.banner)
                        .id(snap.banner)
                        .padding(.top, snap.isIntroActive ? 44 : (isRoundEndFinisherBanner(snap.banner) ? 94 : 52))
                    Spacer()
                }
                .allowsHitTesting(false)
            }

            // GOTY Sprints 1-4: High-Contrast Geometric Combat Telegraphs (Posture Break Deathblow / Shadow Burst Escape / Standoff Duel)
            if !isMatchOver && !isPauseModalVisible {
                combatTelegraphAndStandoffOverlay
            }

            // ABD Pillar D: Live Sword-Soul Auto-Invasion takeover pill ("掌门亲临 · 立即接管")
            if snap.p1AutoPilotActive && !isMatchOver && !isPauseModalVisible && !snap.standoffActive {
                autoPilotTakeoverOverlay
            }

            // GOTY Sprint 4: Dynamic PlayStation / Xbox / MFi Controller Glyph Hint Strip (only when gamepad connected!)
            if !isMatchOver && !isPauseModalVisible && !snap.cinematicLetterbox {
                let family = DuelPeripheralInput.activeGamepadGlyphFamily
                if family != .none {
                    VStack {
                        Spacer()
                        Text(gamepadHint(family))
                            .font(.system(size: 10, weight: .bold, design: .rounded))
                            .foregroundStyle(Color(red: 0.96, green: 0.91, blue: 0.78).opacity(0.86))
                            .padding(.horizontal, 10)
                            .padding(.vertical, 3.5)
                            .background(Color.black.opacity(0.62), in: Capsule())
                            .overlay(Capsule().stroke(Color(red: 0.92, green: 0.78, blue: 0.44).opacity(0.42), lineWidth: 0.7))
                            .padding(.bottom, 6)
                    }
                    .allowsHitTesting(false)
                }
            }

            // GOTY Sprint 4: Apple Design Awards 「一指武道 (One-Finger Smart Combo)」 Accessibility Gesture Pad
            if prefs.oneFingerMode && !isMatchOver && !isPauseModalVisible && !snap.standoffActive {
                oneFingerMartialOverlay
            }

            // The legacy bind prompt must never intercept court combat touches.
            if !snap.courtRules && snap.clashBindTicks > 0 && !isPauseModalVisible && !isMatchOver {
                VStack {
                    Spacer()
                    DuelLiveClashBindPromptBanner(
                        snap: snap,
                        onHeavy: {
                            unity.pushInput(DuelUnityInputPayload(
                                moveX: 0, vertical: 0, weapon: true, heavy: true,
                                kick: false, ranged: false, shadow: false, guardHeld: false
                            ))
                        },
                        onDeflect: { unity.tapClashDeflect() },
                        onKick: {
                            unity.pushInput(DuelUnityInputPayload(
                                moveX: 0, vertical: 0, weapon: false, heavy: false,
                                kick: true, ranged: false, shadow: false, guardHeld: false
                            ))
                        }
                    )
                    .padding(.bottom, 106)
                }
            }

            // Left P1 & Right P2 combo counters anchored cleanly on opposite flanks (1.5s SF4 linger + rank tier)
            VStack {
                HStack(alignment: .top) {
                    if p1DisplayComboHits >= 2 {
                        comboCounter(hits: p1DisplayComboHits, damage: p1DisplayComboDmg, trailing: false, popScale: p1ComboPopScale)
                    }
                    Spacer()
                    VStack(alignment: .trailing, spacing: 6) {
                        if p2DisplayComboHits >= 2 {
                            comboCounter(hits: p2DisplayComboHits, damage: p2DisplayComboDmg, trailing: true, popScale: p2ComboPopScale)
                        }
                        if snap.p1StyleGrade >= 1 && !snap.isIntroActive {
                            DuelLiveMartialStyleSealOverlay(styleGrade: snap.p1StyleGrade, stylePoints: snap.p1StylePoints)
                        }
                    }
                }
                .padding(.horizontal, 18)
                .padding(.top, 92)
                Spacer()
            }
            .opacity(snap.cinematicLetterbox ? 0.08 : 1.0)
            .animation(.easeInOut(duration: 0.18), value: snap.cinematicLetterbox)
            .allowsHitTesting(false)

            // Clean loading scrim while Unity prewarms Metal PSOs & emits its first HUD snapshot
            if unity.latestHud == nil && !isPauseModalVisible && !isMatchOver {
                unityLoadingScrim
            }

            if isPauseModalVisible || isMatchOver {
                Color.black.opacity(0.68)
                    .ignoresSafeArea()
                    .contentShape(Rectangle())
                overlayModalCard
            }

            if showingSettingsSheet {
                DuelSettingsAndStoreSheet(initialTab: .controls) {
                    showingSettingsSheet = false
                }
            }

            if showingMoveList {
                UnityMoveListQuickOverlay(hero: setup.hero, courtRules: snap.courtRules) {
                    showingMoveList = false
                }
            }
        }
    }

    @ViewBuilder
    private var cinematicLetterboxBars: some View {
        VStack(spacing: 0) {
            Color.black
                .frame(height: snap.cinematicLetterbox ? 44 : 0)
            Spacer()
            Color.black
                .frame(height: snap.cinematicLetterbox ? 44 : 0)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.18), value: snap.cinematicLetterbox)
    }

    private var kurosawaInkSlashOverlay: some View {
        ZStack {
            // Razor diagonal vermilion-crimson brush slash slicing across the screen
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [
                            .clear,
                            Color(red: 0.96, green: 0.14, blue: 0.08).opacity(0.92),
                            Color(red: 1.0, green: 0.94, blue: 0.84).opacity(0.96),
                            Color(red: 0.88, green: 0.10, blue: 0.06).opacity(0.90),
                            .clear
                        ],
                        startPoint: .top,
                        endPoint: .bottom
                    )
                )
                .frame(height: 16)
                .scaleEffect(x: 1.45, y: 0.55 + inkSlashOpacity * 0.75)
                .rotationEffect(.degrees(-14))
                .shadow(color: Color(red: 0.94, green: 0.12, blue: 0.08).opacity(0.85), radius: 14)

            // Retain the brush slash itself, without large Chinese characters over the fighters.
            if !suppressDecorativeCombatText && !inkSlashLabel.isEmpty {
                Text(inkSlashLabel)
                    .font(.system(size: 36, weight: .black, design: .serif))
                    .tracking(6)
                    .foregroundStyle(Color(red: 0.99, green: 0.95, blue: 0.86))
                    .padding(.horizontal, 16)
                    .padding(.vertical, 4)
                    .background(Color(red: 0.78, green: 0.08, blue: 0.06).opacity(0.88), in: RoundedRectangle(cornerRadius: 4, style: .continuous))
                    .overlay(RoundedRectangle(cornerRadius: 4, style: .continuous).stroke(Color(red: 0.98, green: 0.86, blue: 0.54), lineWidth: 1.4))
                    .rotationEffect(.degrees(-6))
                    .scaleEffect(0.88 + inkSlashOpacity * 0.22)
                    .offset(y: -48)
                    .shadow(color: .black.opacity(0.85), radius: 10, y: 4)
            }
        }
        .opacity(inkSlashOpacity)
        .ignoresSafeArea()
        .allowsHitTesting(false)
    }

    private var autoPilotTakeoverOverlay: some View {
        VStack {
            Spacer()
            Button {
                DuelHapticsEngine.shared.play(.perfectParry, intensity: 0.95)
                unity.setP1AutoPilot(false)
                triggerKurosawaInkSlash(label: "掌门亲临")
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "flame.fill")
                        .font(.system(size: 13, weight: .black))
                        .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.42))
                    VStack(alignment: .leading, spacing: 1) {
                        Text("剑魂代战中 · 点击【掌门亲临】立即接管")
                            .font(.system(size: 12.5, weight: .black, design: .serif))
                            .tracking(1.2)
                            .foregroundStyle(Color(red: 0.99, green: 0.95, blue: 0.86))
                        Text("触碰任意操作键也可零延迟无缝接管战局")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(Color(red: 0.95, green: 0.84, blue: 0.58).opacity(0.88))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 9)
                .background(
                    LinearGradient(
                        colors: [
                            Color(red: 0.64, green: 0.11, blue: 0.09).opacity(0.94),
                            Color(red: 0.22, green: 0.06, blue: 0.06).opacity(0.95)
                        ],
                        startPoint: .leading,
                        endPoint: .trailing
                    ),
                    in: Capsule()
                )
                .overlay(Capsule().stroke(Color(red: 0.98, green: 0.82, blue: 0.44), lineWidth: 1.4))
                .shadow(color: Color(red: 0.86, green: 0.14, blue: 0.10).opacity(0.55), radius: 12, y: 3)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("剑魂代战中，点击掌门亲临立即接管角色")
            .accessibilityIdentifier("duel.unity.takeoverAutoPilot")
            .padding(.bottom, 56)
        }
    }

    @ViewBuilder
    private var combatTelegraphAndStandoffOverlay: some View {
        let palette = featured.colorblindPalette
        let dangerCol = palette.telegraphColor(kind: "danger")
        let counterCol = palette.telegraphColor(kind: "counter")

        if snap.standoffActive {
            VStack {
                Spacer()
                let isFlash = snap.standoffPhase == 2
                VStack(spacing: 8) {
                    HStack(spacing: 6) {
                        Text(isFlash ? "◆" : "▲")
                            .font(.system(size: 16, weight: .black))
                            .foregroundStyle(isFlash ? dangerCol : Color(red: 0.96, green: 0.82, blue: 0.44))
                        Text(isFlash ? "就是此刻 · 松手一闪！" : "对峙一闪 · 长按下方蓄刃，待敌真斩松手")
                            .font(.system(size: 14, weight: .black, design: .serif))
                            .tracking(1.6)
                            .foregroundStyle(Color(red: 0.98, green: 0.94, blue: 0.86))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(Color.black.opacity(0.78), in: Capsule())
                    .overlay(Capsule().stroke(isFlash ? dangerCol : Color(red: 0.92, green: 0.78, blue: 0.44).opacity(0.72), lineWidth: isFlash ? 2.0 : 1.0))

                    Text(standoffTouchHolding ? "蓄刃待发…（敌真斩闪光时松手）" : "按住此处蓄刃")
                        .font(.system(size: 13, weight: .heavy, design: .serif))
                        .foregroundStyle(standoffTouchHolding ? .black : Color(red: 0.98, green: 0.92, blue: 0.78))
                        .padding(.horizontal, 24)
                        .padding(.vertical, 12)
                        .background(
                            standoffTouchHolding
                                ? (isFlash ? dangerCol : Color(red: 0.95, green: 0.80, blue: 0.42))
                                : Color(red: 0.12, green: 0.11, blue: 0.10).opacity(0.88),
                            in: Capsule()
                        )
                        .overlay(Capsule().stroke(Color(red: 0.95, green: 0.80, blue: 0.42), lineWidth: 1.2))
                        .gesture(
                            DragGesture(minimumDistance: 0)
                                .onChanged { _ in
                                    if !standoffTouchHolding {
                                        standoffTouchHolding = true
                                        unity.pushInput(DuelUnityInputPayload(
                                            moveX: 0, vertical: 0, weapon: true, weaponHeld: true,
                                            heavy: false, kick: false, ranged: false, shadow: false, guardHeld: false
                                        ))
                                    }
                                }
                                .onEnded { _ in
                                    standoffTouchHolding = false
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: 0, vertical: 0, weapon: false, weaponHeld: false,
                                        heavy: false, kick: false, ranged: false, shadow: false, guardHeld: false
                                    ))
                                }
                        )
                        .accessibilityLabel("对峙蓄刃按钮，长按蓄刃，敌真斩时松手一闪")
                        .accessibilityIdentifier("duel.unity.standoffHold")
                }
                .padding(.bottom, 58)
            }
        } else if !snap.courtRules && snap.p2PostureBroken {
            VStack {
                Spacer()
                Button {
                    unity.pushInput(DuelUnityInputPayload(
                        moveX: 0, vertical: 0, weapon: true, weaponHeld: false,
                        heavy: true, kick: false, ranged: false, shadow: false, guardHeld: false
                    ))
                } label: {
                    HStack(spacing: 6) {
                        Text("⬢")
                            .font(.system(size: 14, weight: .black))
                        Text("敌架势崩解 · 重击一闪处决！")
                            .font(.system(size: 13.5, weight: .black, design: .serif))
                            .tracking(1.4)
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 8)
                    .background(dangerCol.opacity(0.92), in: Capsule())
                    .overlay(Capsule().stroke(Color(red: 1.0, green: 0.86, blue: 0.48), lineWidth: 1.4))
                    .shadow(color: dangerCol.opacity(0.65), radius: 10)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("敌架势崩解，点击触发重击一闪处决")
                .accessibilityIdentifier("duel.unity.deathblowPrompt")
                .padding(.bottom, 118)
            }
        } else if !snap.courtRules && snap.p1PostureBroken && snap.p1Energy >= 60 {
            VStack {
                Spacer()
                Button {
                    unity.pushInput(DuelUnityInputPayload(
                        moveX: 0, vertical: 0, weapon: false, weaponHeld: false,
                        heavy: false, kick: false, ranged: false, shadow: true, guardHeld: true
                    ))
                } label: {
                    HStack(spacing: 6) {
                        Text("◆")
                            .font(.system(size: 14, weight: .black))
                        Text("危 · 点击影爆解围（消耗60影能）")
                            .font(.system(size: 13, weight: .black, design: .serif))
                            .tracking(1.2)
                    }
                    .foregroundStyle(.black)
                    .padding(.horizontal, 15)
                    .padding(.vertical, 8)
                    .background(counterCol.opacity(0.94), in: Capsule())
                    .overlay(Capsule().stroke(Color.white.opacity(0.85), lineWidth: 1.2))
                }
                .buttonStyle(.plain)
                .accessibilityLabel("我方架势崩解，点击消耗60影能影爆解围")
                .accessibilityIdentifier("duel.unity.shadowBurstEscape")
                .padding(.bottom, 118)
            }
        }
    }

    private var oneFingerMartialOverlay: some View {
        VStack {
            Spacer()
            HStack {
                Spacer()
                VStack(spacing: 8) {
                    if snap.courtRules || snap.p1Energy >= 50 || snap.p1UltReady {
                        let catchState = DuelCourtCatchState(snap)
                        let label = snap.courtRules ? catchState.label : (snap.p1UltReady ? "◆ 奥义爆发" : "▲ 暗影武技")
                        let cooling = snap.courtRules && !catchState.ready
                        Button {
                            DuelHapticsEngine.shared.play(.uiTick)
                            unity.pushInput(DuelUnityInputPayload(
                                moveX: 0, vertical: 0, weapon: false, weaponHeld: false,
                                heavy: false, kick: false, ranged: false,
                                shadow: snap.courtRules || !snap.p1UltReady, guardHeld: false,
                                ultimate: !snap.courtRules && snap.p1UltReady
                            ))
                        } label: {
                            Text(label)
                                .font(.system(size: 12, weight: .black, design: .serif))
                                .foregroundStyle(.black)
                                .padding(.horizontal, 14)
                                .padding(.vertical, 7)
                                .background(Color(red: 0.96, green: 0.80, blue: 0.38), in: Capsule())
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("一指" + label)
                        .accessibilityIdentifier("duel.unity.oneFinger.shadow")
                        .disabled(cooling)
                        .opacity(cooling ? 0.65 : 1)
                    }

                    VStack(spacing: 2) {
                        Text("一指武道")
                            .font(.system(size: 12.5, weight: .black, design: .serif))
                            .foregroundStyle(Color(red: 0.98, green: 0.90, blue: 0.66))
                        Text("点斩 · 长按重斩 · 划步 · 下滑防反")
                            .font(.system(size: 9.5, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.76))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .background(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(oneFingerHolding ? Color(red: 0.92, green: 0.72, blue: 0.30).opacity(0.32) : Color.black.opacity(0.68))
                    )
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color(red: 0.94, green: 0.78, blue: 0.42).opacity(0.78), lineWidth: 1.2)
                    )
                    .gesture(
                        DragGesture(minimumDistance: 0)
                            .onChanged { value in
                                let dx = value.translation.width
                                let dy = value.translation.height
                                if !oneFingerHolding {
                                    oneFingerHolding = true
                                }
                                if dy > 28 {
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: dx > 16 ? 1 : (dx < -16 ? -1 : 0), vertical: 0,
                                        weapon: false, weaponHeld: false, heavy: false, kick: false,
                                        ranged: false, shadow: false, guardHeld: true
                                    ))
                                } else if abs(dx) > 26 {
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: dx > 0 ? 1 : -1, vertical: 0,
                                        weapon: false, weaponHeld: false, heavy: false, kick: false,
                                        ranged: false, shadow: false, guardHeld: false
                                    ))
                                } else if dy < -28 {
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: 0, vertical: 1,
                                        weapon: true, weaponHeld: false, heavy: false, kick: false,
                                        ranged: false, shadow: false, guardHeld: false
                                    ))
                                } else {
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: 0, vertical: 0,
                                        weapon: true, weaponHeld: true, heavy: false, kick: false,
                                        ranged: false, shadow: false, guardHeld: false,
                                        assistHeld: true
                                    ))
                                }
                            }
                            .onEnded { value in
                                oneFingerHolding = false
                                let dist = hypot(value.translation.width, value.translation.height)
                                if dist < 18 {
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: 0, vertical: 0,
                                        weapon: true, weaponHeld: false, heavy: false, kick: false,
                                        ranged: false, shadow: false, guardHeld: false,
                                        assistHeld: true
                                    ))
                                } else {
                                    unity.pushInput(DuelUnityInputPayload(
                                        moveX: 0, vertical: 0,
                                        weapon: false, weaponHeld: false, heavy: false, kick: false,
                                        ranged: false, shadow: false, guardHeld: false
                                    ))
                                }
                            }
                    )
                    .accessibilityLabel("一指武道智能连招触控板")
                    .accessibilityIdentifier("duel.unity.oneFinger.pad")
                }
                .padding(.trailing, 18)
                .padding(.bottom, 22)
            }
        }
    }

    private var unityLoadingScrim: some View {
        ZStack {
            Color.black.opacity(0.68).ignoresSafeArea()
            VStack(spacing: 10) {
                ProgressView()
                    .tint(Color(red: 0.94, green: 0.80, blue: 0.44))
                    .scaleEffect(1.15)
                Text(loadingTimedOut ? "战场载入耗时较长，可稍候或返回重试" : "剑意凝聚中…")
                    .font(.system(size: 14, weight: .bold, design: .serif))
                    .tracking(1.5)
                    .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.82))
                if loadingTimedOut {
                    Button {
                        triggerExit()
                    } label: {
                        Text("返回大厅")
                            .font(.system(size: 13, weight: .black, design: .serif))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 18)
                            .padding(.vertical, 8)
                            .background(Color(red: 0.92, green: 0.78, blue: 0.44), in: RoundedRectangle(cornerRadius: 4))
                    }
                    .buttonStyle(.plain)
                    .padding(.top, 4)
                }
            }
            .padding(.horizontal, 24)
            .padding(.vertical, 18)
            .background(Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.92), in: RoundedRectangle(cornerRadius: 6, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 6, style: .continuous).stroke(Color(red: 0.92, green: 0.78, blue: 0.44).opacity(0.45), lineWidth: 1))
        }
        .allowsHitTesting(loadingTimedOut)
        .task(id: unity.latestHud == nil) {
            loadingTimedOut = false
            try? await Task.sleep(nanoseconds: 10_000_000_000)
            if !Task.isCancelled && unity.latestHud == nil {
                loadingTimedOut = true
            }
        }
    }

    private func handleHitSeqChange(_ newSeq: Int) {
        if newSeq < lastSeenHitSeq {
            lastSeenHitSeq = newSeq
            return
        }
        guard newSeq > lastSeenHitSeq else { return }
        lastSeenHitSeq = newSeq
        let label: String
        switch snap.hitKind {
        case 1: label = "暴击 \(snap.hitDmg)!"
        case 2: label = "头部 \(snap.hitDmg)"
        case 3: label = "暗影 \(snap.hitDmg)"
        case 4: label = "破防!"
        case 5: label = "+\(snap.hitDmg)"
        case 6: label = snap.hitDmg > 0 ? "格挡 -\(snap.hitDmg)" : "格挡"
        default: label = "\(snap.hitDmg)"
        }
        let jitterX = Double((newSeq % 5) - 2) * 0.018
        let jitterY = Double((newSeq % 3) - 1) * 0.022
        // In BladeRift, damage remains numeric and color-coded. A zero-damage
        // block/break needs no popup; impact feedback and tutorial telemetry below still run.
        if !suppressDecorativeCombatText || snap.hitDmg > 0 {
            let displayLabel: String
            if suppressDecorativeCombatText {
                switch snap.hitKind {
                case 5: displayLabel = "+\(snap.hitDmg)"
                case 6: displayLabel = "-\(snap.hitDmg)"
                default: displayLabel = "\(snap.hitDmg)"
                }
            } else {
                displayLabel = label
            }
            appendPopup(
                id: newSeq * 2,
                text: displayLabel,
                kind: snap.hitKind,
                normX: min(0.88, max(0.12, snap.hitScreenX + jitterX)),
                normY: min(0.76, max(0.20, snap.hitScreenY + jitterY))
            )
        }
        triggerImpactEdgeFlash(kind: snap.hitKind, damage: snap.hitDmg)
        if snap.hitKind == 4 {
            triggerKurosawaInkSlash(label: "破 势")
        } else if snap.hitKind == 1 && snap.hitDmg >= 140 {
            triggerKurosawaInkSlash(label: "一 闪")
        } else if snap.hitKind == 3 && snap.hitDmg >= 120 {
            triggerKurosawaInkSlash(label: "影 斩")
        }
        evaluateTutorialProgress()
    }

    private func triggerKurosawaInkSlash(label: String) {
        inkSlashToken &+= 1
        let token = inkSlashToken
        inkSlashLabel = label
        inkSlashOpacity = 0.98
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.22) {
            guard inkSlashToken == token else { return }
            withAnimation(.easeOut(duration: 0.28)) {
                inkSlashOpacity = 0.0
            }
        }
    }

    private func handleBannerChange(_ newBanner: String) {
        guard !newBanner.isEmpty else { return }
        if newBanner.contains("一闪") || newBanner.contains("处决") || newBanner.contains("居合") {
            triggerKurosawaInkSlash(label: "一 闪")
        } else if newBanner.contains("识破") || newBanner.contains("弹反") || newBanner.contains("天雷") || newBanner.contains("拼刀") {
            triggerKurosawaInkSlash(label: "识 破")
        } else if newBanner.contains("破 防") || newBanner.contains("破防") || newBanner.contains("崩解") || newBanner.contains("地裂") {
            triggerKurosawaInkSlash(label: "破 势")
        } else if newBanner.contains("奥义") || newBanner.contains("瞬狱") || newBanner.contains("裁决") || newBanner.contains("擎天") || newBanner.contains("虚空") {
            triggerKurosawaInkSlash(label: "奥 义")
        } else if newBanner.contains("K.O") || newBanner.contains("击 倒") {
            triggerKurosawaInkSlash(label: "绝 杀")
        } else if newBanner.contains("掌门亲临") {
            triggerKurosawaInkSlash(label: "掌门亲临")
        } else if newBanner.contains("共鸣") {
            triggerKurosawaInkSlash(label: "共 鸣")
        }
        if newBanner.contains("弹反") || newBanner.contains("拼刀") {
            triggerEdgeFlash(color: Color(red: 0.42, green: 0.94, blue: 1.0), peak: 0.46, duration: 0.28)
        } else if newBanner.contains("破 防") || newBanner.contains("破防") || newBanner.contains("撞墙") {
            triggerEdgeFlash(color: Color(red: 1.0, green: 0.28, blue: 0.18), peak: 0.52, duration: 0.34)
        } else if newBanner.contains("奥义") || newBanner.contains("瞬狱") || newBanner.contains("裁决") || newBanner.contains("擎天") || newBanner.contains("虚空") {
            triggerEdgeFlash(color: Color(red: 0.34, green: 0.92, blue: 1.0), peak: 0.50, duration: 0.40)
        } else if newBanner.contains("K.O") || newBanner.contains("击 倒") || newBanner.contains("双杀") {
            triggerEdgeFlash(color: Color(red: 1.0, green: 0.72, blue: 0.24), peak: 0.55, duration: 0.44)
        } else if newBanner.contains("极限闪避") {
            triggerEdgeFlash(color: Color(red: 0.54, green: 0.96, blue: 1.0), peak: 0.34, duration: 0.24)
        }
    }

    private func handleP1ComboChange(_ hits: Int) {
        if hits >= 2 {
            p1ComboLingerToken &+= 1
            p1DisplayComboHits = hits
            p1DisplayComboDmg = snap.comboDamage
            p1ComboPopScale = 1.30
            withAnimation(.spring(response: 0.20, dampingFraction: 0.52)) {
                p1ComboPopScale = 1.0
            }
        } else if p1DisplayComboHits >= 2 {
            p1ComboLingerToken &+= 1
            let token = p1ComboLingerToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.50) {
                guard p1ComboLingerToken == token else { return }
                withAnimation(.easeOut(duration: 0.22)) {
                    p1DisplayComboHits = 0
                    p1DisplayComboDmg = 0
                }
            }
        }
    }

    private func handleP2ComboChange(_ hits: Int) {
        if hits >= 2 {
            p2ComboLingerToken &+= 1
            p2DisplayComboHits = hits
            p2DisplayComboDmg = snap.p2ComboDamage
            p2ComboPopScale = 1.30
            withAnimation(.spring(response: 0.20, dampingFraction: 0.52)) {
                p2ComboPopScale = 1.0
            }
        } else if p2DisplayComboHits >= 2 {
            p2ComboLingerToken &+= 1
            let token = p2ComboLingerToken
            DispatchQueue.main.asyncAfter(deadline: .now() + 1.50) {
                guard p2ComboLingerToken == token else { return }
                withAnimation(.easeOut(duration: 0.22)) {
                    p2DisplayComboHits = 0
                    p2DisplayComboDmg = 0
                }
            }
        }
    }

    private func handleHealSeqChange(_ newHealSeq: Int) {
        if newHealSeq < lastSeenHealSeq {
            lastSeenHealSeq = newHealSeq
            return
        }
        guard newHealSeq > lastSeenHealSeq, snap.healAmt > 0 else { return }
        lastSeenHealSeq = newHealSeq
        let normX = snap.healTarget == 0 ? 0.30 : 0.70
        appendPopup(
            id: newHealSeq * 2 + 1,
            text: "+\(snap.healAmt)",
            kind: 5,
            normX: normX,
            normY: 0.34
        )
    }

    private func handleP1HpChange() {
        let nextRatio = p1HpRatio
        if nextRatio > p1DrainRatio {
            p1DrainRatio = nextRatio
        } else {
            p1HitFlash = 1.0
            withAnimation(.easeOut(duration: 0.18)) {
                p1HitFlash = 0.0
            }
            withAnimation(.easeOut(duration: 0.55).delay(0.18)) {
                p1DrainRatio = nextRatio
            }
        }
    }

    private func handleP2HpChange() {
        let nextRatio = p2HpRatio
        if nextRatio > p2DrainRatio {
            p2DrainRatio = nextRatio
        } else {
            p2HitFlash = 1.0
            withAnimation(.easeOut(duration: 0.18)) {
                p2HitFlash = 0.0
            }
            withAnimation(.easeOut(duration: 0.55).delay(0.18)) {
                p2DrainRatio = nextRatio
            }
        }
    }

    private func handleRoundNumberChange() {
        p1DrainRatio = p1HpRatio
        p2DrainRatio = p2HpRatio
        p1HitFlash = 0.0
        p2HitFlash = 0.0
        p1ComboLingerToken &+= 1
        p2ComboLingerToken &+= 1
        p1DisplayComboHits = 0
        p1DisplayComboDmg = 0
        p2DisplayComboHits = 0
        p2DisplayComboDmg = 0
        popupGeneration &+= 1
        damagePopups.removeAll()
    }

    private func triggerImpactEdgeFlash(kind: Int, damage: Int) {
        switch kind {
        case 1:
            triggerEdgeFlash(color: Color(red: 1.0, green: 0.76, blue: 0.18), peak: 0.44, duration: 0.26)
        case 2:
            triggerEdgeFlash(color: Color(red: 1.0, green: 0.44, blue: 0.16), peak: 0.34, duration: 0.22)
        case 3:
            triggerEdgeFlash(color: Color(red: 0.32, green: 0.90, blue: 1.0), peak: 0.36, duration: 0.24)
        case 4:
            triggerEdgeFlash(color: Color(red: 1.0, green: 0.22, blue: 0.18), peak: 0.54, duration: 0.32)
        case 6:
            triggerEdgeFlash(color: Color(red: 0.52, green: 0.78, blue: 1.0), peak: 0.20, duration: 0.16)
        default:
            if damage >= 420 {
                triggerEdgeFlash(color: Color(red: 1.0, green: 0.88, blue: 0.62), peak: 0.20, duration: 0.18)
            }
        }
    }

    private func triggerEdgeFlash(color: Color, peak: Double, duration: Double) {
        // Disabled for performance: Unity's SF4HitFeelDirector already renders the edge/vignette flash in-engine.
        // A SwiftUI full-screen animated RadialGradient over the Metal view costs a composite pass + main-thread
        // animation commits on every heavy hit (UAAL shares the main thread with Unity).
        _ = (color, peak, duration)
    }

    private func appendPopup(id: Int, text: String, kind: Int, normX: Double, normY: Double) {
        let item = UnityFloatingDamageItem(id: id, text: text, kind: kind, normX: normX, normY: normY)
        damagePopups.append(item)
        if damagePopups.count > 6 {
            damagePopups.removeFirst(damagePopups.count - 6)
        }
        let gen = popupGeneration
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.78) {
            guard popupGeneration == gen else { return }
            damagePopups.removeAll { $0.id == id }
        }
    }

    private func handleGamepadMenuAction(_ action: DuelGamepadMenuAction) {
        guard !showingSettingsSheet && !showingMoveList else { return }
        switch action {
        case .confirm, .menu:
            if isPauseModalVisible {
                session.resume()
                unity.setMatchPaused(false)
            } else if isMatchOver {
                triggerRematch()
            }
        case .secondary:
            triggerRematch()
        case .cancel:
            if isPauseModalVisible {
                session.resume()
                unity.setMatchPaused(false)
            } else if isMatchOver {
                triggerExit()
            }
        default:
            break
        }
    }

    private func triggerRematch() {
        showingSettingsSheet = false
        showingMoveList = false
        p1DrainRatio = 1.0
        p2DrainRatio = 1.0
        p1HitFlash = 0.0
        p2HitFlash = 0.0
        p1ComboLingerToken &+= 1
        p2ComboLingerToken &+= 1
        p1DisplayComboHits = 0
        p1DisplayComboDmg = 0
        p2DisplayComboHits = 0
        p2DisplayComboDmg = 0
        edgeFlashToken &+= 1
        edgeFlashOpacity = 0.0
        popupGeneration &+= 1
        lastCourtBlock = 0
        lastSeenHitSeq = 0
        lastSeenHealSeq = 0
        tutorialBeat = .threeHitPressure
        prologueExecutionCleared = false
        tutorialSkipped = false
        tutorialStartParryCount = 0
        tutorialStartExecutions = 0
        damagePopups.removeAll()
        session.resume()
        unity.requestRematch()
    }

    private func triggerExit() {
        showingSettingsSheet = false
        showingMoveList = false
        session.clearInput()
        unity.stopMatchAudio()
        if let onExit { onExit() } else { dismiss() }
    }

    private var topHudBar: some View {
        HStack(alignment: .top, spacing: 12) {
            UnityFighterGaugeView(
                name: setup.hero.name,
                hpRatio: p1HpRatio,
                drainRatio: p1DrainRatio,
                hitFlash: p1HitFlash,
                guardMeter: snap.p1Guard,
                energy: snap.p1Energy,
                wins: snap.p1Wins,
                roundsToWin: max(1, setup.roundsToWin),
                ultReady: snap.courtRules ? snap.p1Energy >= 100 : snap.p1UltReady,
                courtRules: snap.courtRules,
                shadowActive: snap.p1ShadowActive,
                beastForm: snap.p1BeastForm,
                reviveReady: snap.p1ReviveReady,
                postureBroken: snap.p1PostureBroken,
                trailing: false
            )
            .equatable()

            VStack(spacing: 3) {
                Button {
                    guard !isMatchOver else { return }
                    let willPause = !unity.isMatchPaused
                    session.clearInput()
                    if !willPause {
                        session.resume()
                    }
                    unity.setMatchPaused(willPause)
                } label: {
                    Image(systemName: unity.isMatchPaused ? "play.fill" : "pause.fill")
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Color(red: 0.96, green: 0.91, blue: 0.78))
                        .frame(width: 34, height: 34)
                        .background(
                            Color(red: 0.06, green: 0.06, blue: 0.07).opacity(0.84),
                            in: Circle()
                        )
                        .overlay(
                            Circle()
                                .stroke(Color(red: 0.88, green: 0.74, blue: 0.42).opacity(0.58), lineWidth: 1.0)
                        )
                        .shadow(color: .black.opacity(0.55), radius: 4, y: 2)
                        .frame(width: 44, height: 44)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .disabled(isMatchOver)
                .opacity(isMatchOver ? 0.35 : 1.0)
                .accessibilityLabel("暂停或继续对决")
                .accessibilityIdentifier("duel.unity.pause")

                HStack(spacing: 5) {
                    Text("第\(max(1, snap.roundNumber))局")
                        .font(.system(size: 9.5, weight: .bold, design: .serif))
                        .foregroundStyle(Color(red: 0.92, green: 0.78, blue: 0.46))
                    Text("\(max(0, min(99, snap.roundTimeSeconds)))")
                        .font(.system(size: 12.5, weight: .black, design: .monospaced))
                        .foregroundStyle(
                            snap.roundTimeSeconds <= 15
                                ? Color(red: 0.98, green: 0.32, blue: 0.24)
                                : Color(red: 0.96, green: 0.93, blue: 0.86)
                        )
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 2.5)
                .background(
                    Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.84),
                    in: RoundedRectangle(cornerRadius: 4, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 4, style: .continuous)
                        .stroke(Color(red: 0.86, green: 0.72, blue: 0.40).opacity(0.45), lineWidth: 0.8)
                )
                .allowsHitTesting(false)
            }

            UnityFighterGaugeView(
                name: setup.opponentHero.name,
                hpRatio: p2HpRatio,
                drainRatio: p2DrainRatio,
                hitFlash: p2HitFlash,
                guardMeter: snap.p2Guard,
                energy: snap.p2Energy,
                wins: snap.p2Wins,
                roundsToWin: max(1, setup.roundsToWin),
                ultReady: snap.courtRules ? snap.p2Energy >= 100 : snap.p2UltReady,
                courtRules: snap.courtRules,
                shadowActive: snap.p2ShadowActive,
                beastForm: snap.p2BeastForm,
                reviveReady: snap.p2ReviveReady,
                postureBroken: snap.p2PostureBroken,
                trailing: true
            )
            .equatable()
        }
        .padding(.horizontal, 18)
        .padding(.top, 8)
    }

    @ViewBuilder
    private var p1TacticalPillsRow: some View {
        let isPractice = setup.mode == .practice
        let isTutorial = setup.mode == .tutorial
        let showFrameAdv = isPractice && snap.frameAdvSeq > 0
        let hasTactical = snap.courtRules || snap.p1IaidoPct > 0 || snap.p1PerchPct > 0 || snap.p1WakeupReady
            || snap.p1HeroStacks > 0 || showFrameAdv || setup.towerFloor != nil || isPractice || isTutorial
        if hasTactical {
            VStack(alignment: .leading, spacing: 5) {
                if isTutorial && !tutorialSkipped {
                    unityTutorialBanner
                }
                HStack(spacing: 6) {
                    if let floor = setup.towerFloor {
                        let relicSuffix = setup.playerRelics.isEmpty ? "" : " · 秘卷×\(setup.playerRelics.count)"
                        tacticalPill("第\(floor.floor)重 · \(floor.title)\(relicSuffix)", color: Color(red: 0.98, green: 0.84, blue: 0.42))
                    }
                    if isPractice {
                        practiceHeaderControls
                    }
                    tacticalTelemetryPills(isPractice: isPractice, isTutorial: isTutorial, showFrameAdv: showFrameAdv)
                    Spacer()
                }
                if isPractice && showingPracticeDrawer {
                    practiceDrawerBar
                }
            }
            .padding(.horizontal, 18)
            .allowsHitTesting(isPractice || isTutorial)
        }
        controlModeAndStatusRow
            .padding(.horizontal, 18)
    }

    @ViewBuilder
    private var controlModeAndStatusRow: some View {
        if !snap.isIntroActive && setup.courtTrial == nil {
            HStack(spacing: 6) {
                DuelLiveTouchStanceAnd2PPalette(
                    p1OptionId: snap.p1WarriorOptId,
                    p2OptionId: snap.p2WarriorOptId,
                    p2ControlMode: snap.p2ControlMode,
                    p1GuardMeter: snap.p1Guard,
                    onStanceMorphP1: { unity.sendNextGen20Command("STANCE_MORPH_P1") },
                    onStanceMorphP2: { unity.sendNextGen20Command("STANCE_MORPH_P2") },
                    onTakeover10s: { unity.sendNextGen20Command("TAKEOVER_10S") },
                    onSendP2Action: { mx, wp, hv, gd, sp in
                        unity.pushP2Input(
                            DuelUnityInputPayload(
                                moveX: mx,
                                vertical: 0,
                                weapon: wp,
                                heavy: hv,
                                kick: false,
                                ranged: false,
                                shadow: false,
                                guardHeld: gd,
                                modernSpecial: sp
                            )
                        )
                    }
                )
                if snap.p2ControlMode == 1 {
                    tacticalPill("双人同屏", color: Color.purple)
                } else if snap.p2ControlMode == 2 {
                    tacticalPill("远程联机", color: Color.green)
                }
                if snap.weatherAct == 2 {
                    tacticalPill("暴雨湿石", color: Color(red: 0.48, green: 0.78, blue: 1.0))
                } else if snap.weatherAct >= 3 {
                    tacticalPill("赤裂决战", color: Color(red: 1.0, green: 0.36, blue: 0.32))
                }
                if snap.p1Burnout {
                    tacticalPill("气绝崩解", color: Color.red)
                }
                if snap.p1VenomGreyHp > 40 {
                    tacticalPill("蛇毒 -\(snap.p1VenomGreyHp)", color: Color(red: 0.74, green: 0.42, blue: 1.0))
                }
                if let floorSpec = setup.towerFloor {
                    let isDaily = DuelRiftTowerStore.shared.activeRun?.isDailyChallenge == true
                    tacticalPill(isDaily ? "每日奇遇 · 第\(floorSpec.floor)重" : "无尽刀途 · 第\(floorSpec.floor)重", color: Color(red: 0.98, green: 0.82, blue: 0.42))
                }
                if !setup.playerRelics.isEmpty {
                    ForEach(setup.playerRelics.prefix(3)) { relic in
                        tacticalPill("\(relic.school.shortTag)·\(relic.title)", color: schoolAccentColor(relic.school))
                    }
                    if setup.playerRelics.count > 3 {
                        tacticalPill("+\(setup.playerRelics.count - 3)卷", color: Color(red: 0.96, green: 0.84, blue: 0.54))
                    }
                }
                if snap.p1SynergyMask != 0 {
                    ForEach(DuelRiftBuildSchool.allCases) { school in
                        if (snap.p1SynergyMask & school.bitFlag) != 0 {
                            tacticalPill("共鸣·\(school.title)", color: schoolAccentColor(school))
                        }
                    }
                }
                Spacer()
            }
        }
    }

    @ViewBuilder
    private var practiceHeaderControls: some View {
        let goldAccent = Color(red: 0.96, green: 0.84, blue: 0.48)
        let toggleFg: Color = showingPracticeDrawer ? .black : goldAccent
        let toggleBg: Color = showingPracticeDrawer ? Color(red: 0.94, green: 0.80, blue: 0.44) : Color.black.opacity(0.74)

        Button {
            showingMoveList = true
        } label: {
            Label("出招表", systemImage: "list.bullet.rectangle")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.62))
                .padding(.horizontal, 8)
                .padding(.vertical, 3.5)
                .background(Color.black.opacity(0.76), in: Capsule())
                .overlay(Capsule().stroke(Color(red: 0.88, green: 0.72, blue: 0.40).opacity(0.62), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("查看出招表")
        .accessibilityIdentifier("duel.unity.practice.moveList")

        Button {
            withAnimation(.easeInOut(duration: 0.16)) {
                showingPracticeDrawer.toggle()
            }
        } label: {
            HStack(spacing: 4) {
                Image(systemName: showingPracticeDrawer ? "chevron.up" : "slider.horizontal.3")
                    .font(.system(size: 9, weight: .bold))
                Text(showingPracticeDrawer ? "收起道场" : "道场 · \(practiceDummyTitle(practiceDummyMode))")
                    .font(.system(size: 10, weight: .black, design: .rounded))
            }
            .foregroundStyle(toggleFg)
            .padding(.horizontal, 8)
            .padding(.vertical, 3.5)
            .background(toggleBg, in: Capsule())
            .overlay(Capsule().stroke(goldAccent.opacity(0.65), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("宗师道场设置，当前假人模式：\(practiceDummyTitle(practiceDummyMode))")
        .accessibilityIdentifier("duel.unity.practice.toggle")

        if snap.courtRules {
            practiceCourtToggle
        } else if let trial = activePracticeTrial {
            practiceComboTrialButton(trial: trial)
        }
    }

    private func practiceComboTrialButton(trial: DuelComboTrial) -> some View {
        let completed = snap.comboTrialStep >= 3
        let iconColor: Color = completed ? Color(red: 0.46, green: 0.96, blue: 0.64) : Color(red: 0.98, green: 0.84, blue: 0.42)
        let progressLabel: String
        if completed {
            progressLabel = "试炼达成 ✓"
        } else if trial.stageIndex == 1 {
            progressLabel = "\(max(0, snap.comboTrialStep))/3"
        } else if trial.stageIndex == 4 && snap.comboTrialStep > 0 {
            progressLabel = "爆发 \(snap.comboTrialStep)/3"
        } else {
            progressLabel = trial.inputHint
        }
        return Button {
            advancePracticeTrial()
        } label: {
            HStack(spacing: 5) {
                Image(systemName: completed ? "checkmark.seal.fill" : "scroll.fill")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(iconColor)
                Text("\(trial.title) · \(progressLabel)")
                    .font(.system(size: 10, weight: .bold, design: .rounded))
                    .foregroundStyle(.white)
                    .lineLimit(1)
                Text("下一试")
                    .font(.system(size: 9, weight: .heavy))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 5)
                    .padding(.vertical, 1.5)
                    .background(Color(red: 0.96, green: 0.82, blue: 0.44), in: Capsule())
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(Color.black.opacity(0.76), in: Capsule())
            .overlay(Capsule().stroke(Color(red: 0.94, green: 0.78, blue: 0.42).opacity(0.56), lineWidth: 0.9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("宗师道场：\(trial.title)，\(trial.instruction)")
        .accessibilityIdentifier("duel.unity.practice.comboTrial")
    }

    // Both this cue and the weapon badge read the same authoritative reply clock.
    // Keep the prompt out of the combat area and never draw an extra action button.
    private var courtHint: String {
        if snap.p2PerilousKind == 1 { return "危 · 突刺！前+垫步或前+御发动看破" }
        if snap.p2PerilousKind == 2 { return "危 · 下扫！起跳按踢踏首破势" }
        if snap.p2PerilousKind == 3 { return "危 · 危投！后撤垫步闪避反打" }
        if snap.p2PostureBroken { return "敌已崩架 · 靠近按武器发动「忍杀」！" }
        if snap.p1PostureBroken { return "架势崩解" }
        if snap.courtReplyTenths > 0 {
            let result = unity.exchangeFeedback.cue(snap)
            return "\(result)  ·  按武器追击  0.\(snap.courtReplyTenths)秒"
        }
        if snap.deflectStreakP1 >= 2 { return "连弹 ×\(snap.deflectStreakP1) · 紧跟节奏打铁" }
        if let receipt = courtReceipt { return receipt }
        if lastCourtBlock > 0 && lastCourtBlock == snap.blockP1 {
            return snap.p1Guard < 260 ? "格挡  ·  势危，退守回势" : "格挡  ·  落刃前点御12帧弹刀"
        }
        if snap.p1Guard < 260 { return "架势告急  ·  脱离压制后长按御回势" }
        if snap.p2Guard < 260 { return "敌方架势将尽  ·  继续施压" }
        if let trial = setup.courtTrial, trial.progress(snap) < trial.target {
            switch trial {
            case .precision: return "落刃前点御  ·  每次松开再按"
            case .riposte: return "弹开后 0.4 秒内按武器"
            case .fracture: return "敌守用重击  ·  敌攻点御"
            }
        }
        if snap.p1CombatArtReady { return "气势已满 · 前+影施放「不死斩」 / 中性「一文字」" }
        return "点按「御」12帧弹刀 · 「影」流派一文字 · 危招看破/踩头"
    }

    private var courtHintColor: Color {
        if snap.p2PostureBroken || snap.courtReplyTenths > 0 {
            return featured.colorblindPalette.telegraphColor(kind: "counter")
        }
        if snap.p1PostureBroken || snap.p1Guard < 260 { return Color(red: 1, green: 0.61, blue: 0.45) }
        return Color(red: 0.97, green: 0.86, blue: 0.62)
    }

    @ViewBuilder
    private func tacticalTelemetryPills(isPractice: Bool, isTutorial: Bool, showFrameAdv: Bool) -> some View {
        if snap.courtRules && !snap.isIntroActive && !snap.matchOver {
            if let trial = setup.courtTrial {
                trialProgress(trial)
            }
            let tenths = snap.courtReplyTenths
            tacticalPill(courtHint, color: courtHintColor)
                .monospacedDigit()
                .lineLimit(1).minimumScaleFactor(0.8)
                .overlay(alignment: .bottom) {
                    if tenths > 0 && !reduceMotion {
                        Capsule().fill(courtHintColor)
                            .frame(height: 2)
                            .scaleEffect(x: CGFloat(tenths) / 4, y: 1, anchor: .leading)
                            .padding(.horizontal, 5)
                            .accessibilityHidden(true)
                    }
                }
                .accessibilityIdentifier("duel.court.prompt")
            if isPractice {
                tacticalPill("弹刀 \(snap.deflectP1) · 格挡 \(snap.blockP1)", color: Color.white.opacity(0.92))
                    .lineLimit(1).minimumScaleFactor(0.8)
            }
        }
        if (isPractice && !snap.courtRules) || isTutorial {
            tacticalPill("命中 \(snap.p1TotalHits) · 伤害 \(snap.p1TotalDamage)", color: Color.white.opacity(0.86))
        }
        if snap.p1IaidoPct > 0 {
            let tierLabel = snap.p1IaidoTier >= 3 ? "居合·极意" : (snap.p1IaidoTier == 2 ? "居合·二阶" : "居合蓄力")
            tacticalPill("\(tierLabel) \(snap.p1IaidoPct)%", color: Color(red: 1.0, green: 0.78, blue: 0.28))
        }
        if !snap.courtRules && snap.p1PerchPct > 0 {
            tacticalPill("腾云攀棍 \(snap.p1PerchPct)%", color: Color(red: 1.0, green: 0.86, blue: 0.38))
        }
        if snap.p1HeroStacks > 0 {
            tacticalPill(heroStackLabel, color: Color(red: 0.98, green: 0.62, blue: 0.32))
        }
        if snap.p1WakeupReady {
            tacticalPill("受身反击就绪", color: Color(red: 0.44, green: 0.96, blue: 1.0))
        }
        if showFrameAdv {
            let advStr = snap.p1FrameAdv >= 0 ? "+\(snap.p1FrameAdv)F" : "\(snap.p1FrameAdv)F"
            let advCol: Color = snap.p1FrameAdv >= 0
                ? Color(red: 0.42, green: 0.96, blue: 0.62)
                : Color(red: 1.0, green: 0.48, blue: 0.38)
            tacticalPill("帧数 \(advStr)", color: advCol)
        }
    }

    private var heroStackLabel: String {
        switch setup.hero {
        case .wuYong: return "鬼印 ×\(snap.p1HeroStacks)"
        case .gale: return "圣焰战意 ×\(snap.p1HeroStacks)"
        case .ember: return "猴影连击 \(snap.p1HeroStacks)/4"
        case .liu: return "噬魂 ×\(snap.p1HeroStacks)"
        }
    }

    private static let masterTrialMeta: [(title: String, hint: String)] = [
        ("迎刃识破", "落刃瞬间【→前+防】"),
        ("刃尖甜区", "兵刃前端25%命中"),
        ("差合确反", "诱空后反击(+6F)"),
        ("突进取消", "命中双击【→→】续连"),
        ("版边破势", "版边【重击+防】震墙"),
        ("现代转破势", "现代【LT】接破势斩"),
        ("栖棍断棍", "重击打断孙登栖棍"),
        ("以攻解毒", "中蛇毒时命中回血"),
        ("天律雷罚", "吴庸叠满3层印记"),
        ("满战意破防", "徐骁满3层战意破防"),
        ("气绝识破", "气绝期迎刃识破"),
        ("宗师终极连", "打出3连击宗师连段")
    ]

    private var practiceCourtToggle: some View {
        Button {
            let enter = practiceDummyMode != .counterAttack
            if enter && (snap.masterTrialStage != 0 || selectedMasterTrialStage != 0) {
                selectedMasterTrialStage = 0
                unity.sendNextGen20Command("TRIAL_STAGE:0")
            }
            practiceDummyMode = enter ? .counterAttack : .stand
            unity.sendPracticeOptions(
                dummyMode: practiceDummyMode, autoShadow: practiceAutoShadow,
                comboTrialId: 0, resetPositions: true
            )
            showingPracticeDrawer = false
            DuelHapticsEngine.shared.play(.uiTick)
        } label: {
            Text(practiceDummyMode == .counterAttack ? "停手练招" : "来刀练习")
                .font(.system(size: 11, weight: .bold, design: .serif))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 9)
                .padding(.vertical, 5)
                .background(Color(red: 0.94, green: 0.80, blue: 0.44), in: Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityIdentifier("duel.unity.practice.court")
    }

    private var practiceDrawerBar: some View {
        let currentTrialId = snap.courtRules ? 0 : (activePracticeTrial?.stageIndex ?? 1)
        return VStack(alignment: .leading, spacing: 5) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 5) {
                    if !snap.courtRules && setup.p2ControlMode == 0 && snap.p2ControlMode == 0 {
                        practiceCourtToggle
                    }
                    Text("打桩假人")
                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 0.92, green: 0.80, blue: 0.54))
                    ForEach(DuelPracticeDummyMode.allCases, id: \.self) { dummy in
                        practiceDummyButton(dummy: dummy, trialId: currentTrialId)
                    }
                    practiceFillShadowButton(trialId: currentTrialId)
                    practiceAutoShadowButton(trialId: currentTrialId)
                    practiceResetPosButton(trialId: currentTrialId)
                    practiceTakeover10sButton
                    if !snap.courtRules && setup.hero == .liu {
                        practiceBeastButton(trialId: currentTrialId)
                    }
                }
                .padding(.horizontal, 8)
                .padding(.vertical, 5)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.06, green: 0.07, blue: 0.10, opacity: 0.82)))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color(red: 0.86, green: 0.72, blue: 0.42).opacity(0.42), lineWidth: 0.9))
            }
            HStack(alignment: .center, spacing: 8) {
                if !snap.p1FrameRibbon.isEmpty {
                    DuelFrameMeterOverlay(
                        p1Cells: snap.p1FrameRibbon,
                        p2Cells: snap.p2FrameRibbon,
                        palette: DuelFeaturedCoordinator.shared.colorblindPalette
                    )
                }
                if !snap.courtRules { masterTrialDojoStrip }
            }
        }
    }

    private var practiceTakeover10sButton: some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            unity.sendNextGen20Command("TAKEOVER_10S")
        } label: {
            Label("10s复盘", systemImage: "gobackward.10")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.46, green: 0.92, blue: 1.0))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .overlay(Capsule().stroke(Color.cyan.opacity(0.45), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
    }

    private var masterTrialDojoStrip: some View {
        let clearedCount = snap.masterTrialClearedMask.nonzeroBitCount
        let activeStage = snap.masterTrialStage
        return VStack(alignment: .leading, spacing: 3) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 4) {
                    Text("十二试(\(clearedCount)/12)")
                        .font(.system(size: 9.5, weight: .black, design: .serif))
                        .foregroundStyle(Color(red: 0.96, green: 0.82, blue: 0.44))
                    ForEach(1...12, id: \.self) { idx in
                        masterTrialChip(stage: idx, active: activeStage == idx)
                    }
                }
            }
            if activeStage >= 1 && activeStage <= Self.masterTrialMeta.count {
                let info = Self.masterTrialMeta[activeStage - 1]
                Text("第\(activeStage)试·\(info.title)：\(info.hint) (\(snap.masterTrialProgress)/\(max(1, snap.masterTrialTarget)))")
                    .font(.system(size: 9.5, weight: .bold))
                    .foregroundStyle(Color(red: 0.98, green: 0.90, blue: 0.68))
                    .lineLimit(1)
            }
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 4)
        .background(RoundedRectangle(cornerRadius: 9, style: .continuous).fill(Color.black.opacity(0.72)))
        .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(Color(red: 0.88, green: 0.72, blue: 0.40).opacity(0.38), lineWidth: 0.8))
    }

    private func masterTrialChip(stage: Int, active: Bool) -> some View {
        let cleared = ((snap.masterTrialClearedMask >> (stage - 1)) & 1) != 0
        let bg: Color = active ? Color(red: 0.94, green: 0.80, blue: 0.44) : (cleared ? Color(red: 0.16, green: 0.46, blue: 0.30) : Color.white.opacity(0.10))
        let fg: Color = active ? .black : .white
        return Button {
            let next = active ? 0 : stage
            selectedMasterTrialStage = next
            DuelHapticsEngine.shared.play(.uiTick)
            unity.sendNextGen20Command("TRIAL_STAGE:\(next)")
        } label: {
            Text(cleared ? "\(stage)✓" : "\(stage)")
                .font(.system(size: 9.5, weight: .black, design: .monospaced))
                .foregroundStyle(fg)
                .padding(.horizontal, 6)
                .padding(.vertical, 2.5)
                .background(Capsule().fill(bg))
        }
        .buttonStyle(.plain)
    }

    private func practiceDummyTitle(_ dummy: DuelPracticeDummyMode) -> String {
        snap.courtRules && dummy == .counterAttack ? "定时出刀" : dummy.title
    }

    private func practiceDummyButton(dummy: DuelPracticeDummyMode, trialId: Int) -> some View {
        let title = practiceDummyTitle(dummy)
        let active = practiceDummyMode == dummy
        let fg: Color = active ? .black : Color.white.opacity(0.88)
        let bg: Color = active ? Color(red: 0.94, green: 0.80, blue: 0.44) : Color.black.opacity(0.72)
        let borderOpacity: Double = active ? 0 : 0.22
        return Button {
            practiceDummyMode = dummy
            DuelHapticsEngine.shared.play(.uiTick)
            unity.sendPracticeOptions(
                dummyMode: dummy,
                fillShadow: false,
                autoShadow: practiceAutoShadow,
                comboTrialId: trialId
            )
        } label: {
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(fg)
                .padding(.horizontal, 7)
                .padding(.vertical, 4)
                .background(Capsule().fill(bg))
                .overlay(Capsule().stroke(Color.white.opacity(borderOpacity), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("假人模式：\(title)")
        .accessibilityIdentifier("duel.unity.practice.dummy.\(dummy.rawValue)")
    }

    private func practiceFillShadowButton(trialId: Int) -> some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            unity.sendPracticeOptions(
                dummyMode: practiceDummyMode,
                fillShadow: true,
                autoShadow: practiceAutoShadow,
                comboTrialId: trialId
            )
        } label: {
            Label("补满气", systemImage: "bolt.fill")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.46, green: 0.92, blue: 1.0))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .overlay(Capsule().stroke(Color(red: 0.36, green: 0.84, blue: 1.0).opacity(0.45), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("补满暗影能量并重置冷却")
        .accessibilityIdentifier("duel.unity.practice.fillShadow")
    }

    private func practiceAutoShadowButton(trialId: Int) -> some View {
        let fg: Color = practiceAutoShadow ? .black : Color.white.opacity(0.88)
        let bg: Color = practiceAutoShadow ? Color(red: 0.44, green: 0.90, blue: 1.0) : Color.black.opacity(0.72)
        return Button {
            practiceAutoShadow.toggle()
            DuelHapticsEngine.shared.play(.uiTick)
            unity.sendPracticeOptions(
                dummyMode: practiceDummyMode,
                fillShadow: practiceAutoShadow,
                autoShadow: practiceAutoShadow,
                comboTrialId: trialId
            )
        } label: {
            Label("自动回能", systemImage: practiceAutoShadow ? "infinity.circle.fill" : "infinity.circle")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(fg)
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(bg))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("切换自动补满暗影能量")
        .accessibilityIdentifier("duel.unity.practice.autoShadow")
    }

    private func practiceResetPosButton(trialId: Int) -> some View {
        Button {
            DuelHapticsEngine.shared.play(.uiTick)
            unity.sendPracticeOptions(
                dummyMode: practiceDummyMode,
                fillShadow: false,
                autoShadow: practiceAutoShadow,
                comboTrialId: trialId,
                resetPositions: true
            )
        } label: {
            Label("重置站位", systemImage: "arrow.counterclockwise")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.62))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .overlay(Capsule().stroke(Color(red: 0.88, green: 0.72, blue: 0.40).opacity(0.45), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("重置双方站位与生命")
        .accessibilityIdentifier("duel.unity.practice.resetPos")
    }

    private func practiceBeastButton(trialId: Int) -> some View {
        Button {
            DuelHapticsEngine.shared.play(.shadowSurge, intensity: 0.9)
            unity.sendPracticeOptions(
                dummyMode: practiceDummyMode,
                fillShadow: true,
                autoShadow: practiceAutoShadow,
                comboTrialId: trialId,
                toggleBeastForm: true
            )
        } label: {
            Label(snap.p1BeastForm ? "切回人形态" : "一键化兽", systemImage: "pawprint.fill")
                .font(.system(size: 10, weight: .bold, design: .rounded))
                .foregroundStyle(Color(red: 0.86, green: 0.64, blue: 1.0))
                .padding(.horizontal, 8)
                .padding(.vertical, 4)
                .background(Capsule().fill(Color.black.opacity(0.72)))
                .overlay(Capsule().stroke(Color(red: 0.72, green: 0.42, blue: 1.0).opacity(0.55), lineWidth: 0.8))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("一键切换暗影兽形态")
        .accessibilityIdentifier("duel.unity.practice.beastForm")
    }

    private var prologueStepNumber: Int {
        switch tutorialBeat {
        case .threeHitPressure: return 1
        case .slowMoParry: return 2
        case .shadowAwakening: return prologueExecutionCleared ? 4 : 3
        case .completed: return 5
        }
    }

    private var unityTutorialBanner: some View {
        let step = prologueStepNumber
        let iconName: String
        let iconColor: Color
        if step == 2 {
            iconName = "shield.lefthalf.filled"
            iconColor = Color(red: 0.42, green: 0.88, blue: 1.0)
        } else if step == 3 {
            iconName = "bolt.slash.fill"
            iconColor = Color(red: 1.0, green: 0.40, blue: 0.28)
        } else if step >= 5 {
            iconName = "checkmark.seal.fill"
            iconColor = Color(red: 0.46, green: 0.96, blue: 0.64)
        } else {
            iconName = "sparkles"
            iconColor = Color(red: 0.96, green: 0.82, blue: 0.42)
        }

        return HStack(spacing: 10) {
            Image(systemName: iconName)
                .font(.system(size: 13, weight: .bold))
                .foregroundStyle(iconColor)
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 6) {
                    Text(tutorialStageTitleText)
                        .font(.system(size: 11.5, weight: .heavy))
                        .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.50))
                    unityTutorialProgressDots(step: step)
                    unityTutorialBadge
                }
                Text(tutorialStageInstructionText)
                    .font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.92))
                    .lineLimit(2)
                    .minimumScaleFactor(0.80)
            }
            Spacer(minLength: 4)
            Button("出招表") {
                showingMoveList = true
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.62))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.12), in: Capsule())
            .buttonStyle(.plain)

            unityTutorialActionButton
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(Color.black.opacity(0.76), in: Capsule())
        .overlay(Capsule().stroke(Color(red: 0.86, green: 0.68, blue: 0.36).opacity(0.60), lineWidth: 1))
        .accessibilityIdentifier("duel.unity.tutorial.banner")
    }

    private func unityTutorialProgressDots(step: Int) -> some View {
        HStack(spacing: 3) {
            ForEach(1...4, id: \.self) { idx in
                Circle()
                    .fill(idx < step ? Color(red: 0.46, green: 0.96, blue: 0.64) : (idx == step ? Color(red: 0.98, green: 0.84, blue: 0.42) : Color.white.opacity(0.24)))
                    .frame(width: 5.5, height: 5.5)
            }
        }
    }

    @ViewBuilder
    private var unityTutorialBadge: some View {
        switch prologueStepNumber {
        case 1:
            Text("\(min(3, snap.p1TotalHits))/3")
                .font(.system(size: 10.5, weight: .heavy, design: .rounded).monospacedDigit())
                .foregroundStyle(.white)
        case 2:
            Text("迎刃识破")
                .font(.system(size: 9.5, weight: .black))
                .foregroundStyle(.black)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color(red: 0.45, green: 0.92, blue: 1.0), in: Capsule())
        case 3:
            Text("破势处决")
                .font(.system(size: 9.5, weight: .black))
                .foregroundStyle(.white)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color(red: 0.88, green: 0.24, blue: 0.18), in: Capsule())
        case 4:
            Text("暗影终结")
                .font(.system(size: 9.5, weight: .black))
                .foregroundStyle(.black)
                .padding(.horizontal, 5)
                .padding(.vertical, 1)
                .background(Color(red: 0.45, green: 0.92, blue: 1.0), in: Capsule())
        default:
            EmptyView()
        }
    }

    @ViewBuilder
    private var unityTutorialActionButton: some View {
        if tutorialBeat != .completed {
            Button("跳过教学") {
                tutorialSkipped = true
                unity.sendPracticeOptions(dummyMode: .stand, fillShadow: true, autoShadow: true, comboTrialId: 0)
            }
            .font(.system(size: 10, weight: .bold))
            .foregroundStyle(.white.opacity(0.85))
            .padding(.horizontal, 8)
            .padding(.vertical, 4)
            .background(Color.white.opacity(0.14), in: Capsule())
            .buttonStyle(.plain)
            .accessibilityLabel("跳过操作教学")
            .accessibilityIdentifier("duel.unity.tutorial.skip")
        } else {
            Button("返回大厅") {
                triggerExit()
            }
            .font(.system(size: 10, weight: .heavy))
            .foregroundStyle(.black)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(Color(red: 0.96, green: 0.82, blue: 0.44), in: Capsule())
            .buttonStyle(.plain)
            .accessibilityLabel("完成教学并返回大厅")
            .accessibilityIdentifier("duel.unity.tutorial.finish")
        }
    }

    private func advancePracticeTrial() {
        guard !heroComboTrials.isEmpty else { return }
        practiceTrialIndex = (practiceTrialIndex + 1) % heroComboTrials.count
        let next = heroComboTrials[practiceTrialIndex]
        practiceDummyMode = next.dummyMode
        DuelHapticsEngine.shared.play(.uiTick)
        unity.sendPracticeOptions(
            dummyMode: next.dummyMode,
            fillShadow: next.stageIndex == 4,
            autoShadow: practiceAutoShadow,
            comboTrialId: next.stageIndex
        )
    }

    private var tutorialStageTitleText: String {
        switch prologueStepNumber {
        case 1:
            return "第一式 · 刃尖三连斩与控距压制"
        case 2:
            return "第二式 · 右手【御】弹反与【→前 + 御】识破"
        case 3:
            return "第三式 · 破势崩解 · 一闪处决"
        case 4:
            return "第四式 · 暗影觉醒 · 奥义终结"
        default:
            return "竹雨序章通关 · 刀道宗师就绪"
        }
    }

    private var tutorialStageInstructionText: String {
        switch prologueStepNumber {
        case 1:
            return "控好武器刃尖甜区距离命中对手 3 次，体验顿帧重创与差合立回"
        case 2:
            return "敌刃临身瞬间轻点右手【御】键精准弹反，或【→前推 + 御】迎刃识破并反击一闪！"
        case 3:
            return "对手架势已残！用【破势】或【长按重击】击破防御并在破绽瞬间补重斩触发「一闪处决」"
        case 4:
            return "暗影气已满！输入【方向 + 暗影键】释放破势奥义重创收尾"
        default:
            return "已完整掌握刃尖甜区、迎刃识破与破势处决！可继续练招或返回大厅对战"
        }
    }

    private func evaluateTutorialProgress() {
        guard setup.mode == .tutorial, !tutorialSkipped, tutorialBeat != .completed else { return }
        switch tutorialBeat {
        case .threeHitPressure:
            if snap.p1TotalHits >= 3 {
                tutorialBeat = .slowMoParry
                tutorialStartParryCount = snap.parryCount
                DuelHapticsEngine.shared.play(.uiTick)
                unity.sendNextGen20Command("TUTORIAL_BEAT:1")
            }
        case .slowMoParry:
            if snap.parryCount > tutorialStartParryCount {
                tutorialBeat = .shadowAwakening
                prologueExecutionCleared = false
                tutorialStartExecutions = snap.riftExecutions
                DuelHapticsEngine.shared.play(.perfectParry, intensity: 0.92)
                unity.sendNextGen20Command("TUTORIAL_BEAT:2")
            }
        case .shadowAwakening:
            if !prologueExecutionCleared {
                if snap.riftExecutions > tutorialStartExecutions || snap.p2Burnout || snap.hitKind == 4 {
                    prologueExecutionCleared = true
                    DuelHapticsEngine.shared.play(.riftExecution, intensity: 0.95)
                    unity.sendNextGen20Command("TUTORIAL_BEAT:3")
                    unity.sendPracticeOptions(dummyMode: .stand, fillShadow: true, autoShadow: true, comboTrialId: 0)
                }
            } else {
                let castShadow = snap.p1ShadowActive || snap.p1BeastForm || (snap.hitKind == 3 && snap.hitTarget == 1)
                if castShadow {
                    tutorialBeat = .completed
                    DuelHapticsEngine.shared.play(.shadowSurge, intensity: 1.0)
                    unity.sendPracticeOptions(dummyMode: .stand, fillShadow: false, autoShadow: true, comboTrialId: 0)
                    if !tutorialRewarded {
                        tutorialRewarded = true
                        DuelRiftTowerStore.shared.recordStandardMatch(hero: setup.hero, won: true, parries: 1)
                        DuelGameCenterService.shared.unlockAchievement(.dojoTrialClear)
                    }
                }
            }
        case .completed:
            break
        }
    }

    private func tacticalPill(_ text: String, color: Color) -> some View {
        Text(text)
            .font(.system(size: 10, weight: .bold, design: .serif))
            .foregroundStyle(color)
            .padding(.horizontal, 8)
            .padding(.vertical, 3)
            .background(
                Color(red: 0.05, green: 0.05, blue: 0.06).opacity(0.76),
                in: RoundedRectangle(cornerRadius: 4, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .stroke(color.opacity(0.52), lineWidth: 0.85)
            )
    }

    private func isCinematicBanner(_ text: String) -> Bool {
        text.contains("回合") || text.contains("开战") || text.contains("奥义") || text.contains("瞬狱")
            || text.contains("裁决") || text.contains("擎天") || text.contains("虚空")
            || text.contains("K.O") || text.contains("击 倒") || text.contains("双杀")
            || text.contains("破 防") || text.contains("精准弹反") || text.contains("时间到")
            || text.contains("暗影化身") || text.contains("暗影兽")
            || text.contains("一闪反击") || text.contains("影爆解围") || text.contains("拼 刀 胜")
            || text.contains("无 伤 完 胜") || text.contains("绝 境 翻 盘")
            || text.contains("一闪") || text.contains("绝 杀 决 胜") || text.contains("试炼通关")
    }

    private func isRoundEndFinisherBanner(_ text: String) -> Bool {
        text.contains("K.O") || text.contains("双杀") || text.contains("时间到")
            || text.contains("无 伤 完 胜") || text.contains("绝 境 翻 盘")
            || text.contains("绝 杀 决 胜")
    }

    @ViewBuilder
    private func calloutBanner(_ text: String) -> some View {
        let accent: Color = bannerAccentColor(for: text)
        let roundEnd: Bool = isRoundEndFinisherBanner(text)
        let textGradient = LinearGradient(
            colors: [Color(red: 0.99, green: 0.97, blue: 0.92), accent],
            startPoint: .top,
            endPoint: .bottom
        )
        if isCinematicBanner(text) {
            let inkBase = Color(red: 0.03, green: 0.03, blue: 0.04)
            let edgeAlpha: Double = roundEnd ? 0.72 : 0.34
            let midAlpha: Double = roundEnd ? 0.82 : 0.48
            let washGradient = LinearGradient(
                colors: [.clear, inkBase.opacity(edgeAlpha), inkBase.opacity(midAlpha), inkBase.opacity(edgeAlpha), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            let hairlineGradient = LinearGradient(
                colors: [.clear, accent.opacity(0.82), .clear],
                startPoint: .leading,
                endPoint: .trailing
            )
            let barHeight: CGFloat = roundEnd ? 52 : 34
            let fontSize: CGFloat = roundEnd ? 32 : (text.count >= 8 ? 20 : 24)
            let letterTracking: CGFloat = roundEnd ? 5.0 : 3.2
            ZStack {
                washGradient
                    .frame(height: barHeight)
                    .overlay(alignment: .top) { hairlineGradient.frame(height: 1.0) }
                    .overlay(alignment: .bottom) { hairlineGradient.frame(height: 1.0) }

                Text(text)
                    .font(.system(size: fontSize, weight: .black, design: .serif))
                    .tracking(letterTracking)
                    .foregroundStyle(textGradient)
                    .shadow(color: .black.opacity(0.95), radius: 5, x: 0, y: 2)
                    .lineLimit(1)
                    .minimumScaleFactor(0.72)
                    .padding(.horizontal, 26)
            }
            .allowsHitTesting(false)
        } else {
            Text(text)
                .font(.system(size: 18, weight: .black, design: .serif))
                .tracking(2.2)
                .foregroundStyle(textGradient)
                .shadow(color: .black.opacity(0.95), radius: 4, x: 0, y: 1.5)
                .shadow(color: accent.opacity(0.42), radius: 8, x: 0, y: 0)
                .padding(.horizontal, 10)
                .allowsHitTesting(false)
        }
    }

    private func bannerAccentColor(for text: String) -> Color {
        if text.contains("奥义") || text.contains("瞬狱") || text.contains("裁决") || text.contains("擎天") || text.contains("虚空") {
            return Color(red: 0.96, green: 0.80, blue: 0.44)
        }
        if text.contains("弹反") || text.contains("拼刀") || text.contains("拆投") || text.contains("极限闪避") || text.contains("识破") {
            return Color(red: 0.98, green: 0.88, blue: 0.56)
        }
        if text.contains("破招") || text.contains("破防") || text.contains("破 防") || text.contains("撞墙") || text.contains("处决") {
            return Color(red: 0.96, green: 0.34, blue: 0.24)
        }
        if text.contains("暗影化身") || text.contains("暗影兽") {
            return Color(red: 0.84, green: 0.54, blue: 0.98)
        }
        return Color(red: 0.95, green: 0.82, blue: 0.48)
    }

    private func comboTierLabel(for hits: Int) -> (String, Color) {
        switch hits {
        case 9...: return ("宗师", Color(red: 0.86, green: 0.22, blue: 0.16))
        case 6...8: return ("压制", Color(red: 0.92, green: 0.46, blue: 0.18))
        case 4...5: return ("猛攻", Color(red: 0.90, green: 0.72, blue: 0.30))
        default: return ("精准", Color(red: 0.78, green: 0.68, blue: 0.46))
        }
    }

    private func comboCounter(hits: Int, damage: Int, trailing: Bool, popScale: CGFloat) -> some View {
        let tier = comboTierLabel(for: hits)
        let numeralColors = trailing
            ? [Color(red: 0.99, green: 0.94, blue: 0.86), Color(red: 0.94, green: 0.42, blue: 0.26)]
            : [Color(red: 0.99, green: 0.96, blue: 0.88), Color(red: 0.94, green: 0.78, blue: 0.40)]
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                if !trailing {
                    comboHankoStamp(tier.0, color: tier.1)
                }
                Text("\(hits)")
                    .font(.system(size: 32, weight: .black, design: .serif))
                    .italic()
                    .foregroundStyle(LinearGradient(colors: numeralColors, startPoint: .top, endPoint: .bottom))
                    .shadow(color: .black.opacity(0.95), radius: 4, x: 0, y: 2)
                Text("连斩")
                    .font(.system(size: 13, weight: .bold, design: .serif))
                    .tracking(1.4)
                    .foregroundStyle(Color(red: 0.95, green: 0.90, blue: 0.78))
                    .shadow(color: .black.opacity(0.95), radius: 3, x: 0, y: 1)
                if trailing {
                    comboHankoStamp(tier.0, color: tier.1)
                }
            }
            if damage > 0 {
                Text("\(damage) 创伤")
                    .font(.system(size: 11, weight: .bold, design: .serif))
                    .tracking(1.0)
                    .foregroundStyle(Color(red: 0.92, green: 0.86, blue: 0.72).opacity(0.92))
                    .shadow(color: .black.opacity(0.95), radius: 3, x: 0, y: 1)
            }
        }
        .scaleEffect(popScale)
        .allowsHitTesting(false)
    }

    private func comboHankoStamp(_ label: String, color: Color) -> some View {
        Text(label)
            .font(.system(size: 9.5, weight: .black, design: .serif))
            .foregroundStyle(Color(red: 0.99, green: 0.96, blue: 0.90))
            .padding(.horizontal, 5)
            .padding(.vertical, 2)
            .background(color.opacity(0.90), in: RoundedRectangle(cornerRadius: 2.5, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 2.5, style: .continuous)
                    .stroke(Color(red: 0.98, green: 0.88, blue: 0.66).opacity(0.65), lineWidth: 0.7)
            )
            .shadow(color: .black.opacity(0.75), radius: 2, y: 1)
    }

    private var overlayModalCard: some View {
        let towerFloor = setup.towerFloor
        let localSeat = (unity.pendingP2ControlMode == 2) ? unity.pendingLocalSeat : 0
        let won = resolvedWinnerIndex == localSeat
        let activeTowerRun = towerStore.activeRun
        let draftRelics: [DuelRiftRelic] = (isMatchOver && towerFloor != nil && won)
            ? (activeTowerRun?.pendingDraftChoices ?? [])
            : []
        let towerCleared = isMatchOver && towerFloor != nil && won && (activeTowerRun?.isCompleted == true)
        let goldHairline = Color(red: 0.86, green: 0.72, blue: 0.40)

        return VStack(spacing: 14) {
            overlayModalTitle(won: won, towerFloor: towerFloor, towerCleared: towerCleared)

            HStack(spacing: 8) {
                Rectangle()
                    .fill(goldHairline.opacity(0.45))
                    .frame(width: 24, height: 0.8)
                Text("\(setup.stageTheme.title) · 局分 \(snap.p1Wins) : \(snap.p2Wins)")
                    .font(.system(size: 12, weight: .bold, design: .serif))
                    .tracking(1.6)
                    .foregroundStyle(Color(red: 0.88, green: 0.83, blue: 0.72))
                Rectangle()
                    .fill(goldHairline.opacity(0.45))
                    .frame(width: 24, height: 0.8)
            }

            if let trial = setup.courtTrial {
                trialSummary(trial)
            } else if isMatchOver {
                if snap.courtRules { courtRecap } else { matchOverSixAxisGrid }
            }

            if !draftRelics.isEmpty, let onTowerAdvance {
                towerRelicDraftSection(
                    nextFloor: (towerFloor?.floor ?? 1) + 1,
                    relics: draftRelics,
                    onAdvance: onTowerAdvance
                )
            }

            modalPrimaryButtonsRow(
                towerFloor: towerFloor,
                towerCleared: towerCleared,
                hasDraftRelics: !draftRelics.isEmpty
            )

            if !isMatchOver {
                pauseUtilityRow
            }
        }
        .padding(.horizontal, 26)
        .padding(.vertical, 22)
        .background(
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                Color(red: 0.08, green: 0.07, blue: 0.07).opacity(0.94),
                                Color(red: 0.04, green: 0.04, blue: 0.05).opacity(0.96)
                            ],
                            startPoint: .top,
                            endPoint: .bottom
                        )
                    )
                RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .stroke(goldHairline.opacity(0.22), lineWidth: 0.7)
                    .padding(5)
            }
        )
        .overlay(
            RoundedRectangle(cornerRadius: 12, style: .continuous)
                .stroke(goldHairline.opacity(0.62), lineWidth: 1.1)
        )
        .shadow(color: .black.opacity(0.72), radius: 24, y: 12)
    }

    @ViewBuilder
    private func overlayModalTitle(won: Bool, towerFloor: DuelRiftFloor?, towerCleared: Bool) -> some View {
        if isMatchOver, let floor = towerFloor {
            let titleText: String = towerCleared
                ? "九重天登顶 · 刀道宗师"
                : (won ? "第\(floor.floor)重告捷 · \(floor.title)" : "止步第\(floor.floor)重")
            let titleColor = won
                ? Color(red: 0.96, green: 0.84, blue: 0.48)
                : Color(red: 0.92, green: 0.34, blue: 0.26)
            Text(titleText)
                .font(.system(size: 24, weight: .black, design: .serif))
                .tracking(2.2)
                .foregroundStyle(titleColor)
                .shadow(color: .black.opacity(0.85), radius: 4, y: 2)
        } else {
            let titleText: String = isMatchOver ? (won ? "胜  利" : "战  败") : "对 决 暂 停"
            let titleColor = (isMatchOver && !won)
                ? Color(red: 0.92, green: 0.32, blue: 0.24)
                : Color(red: 0.96, green: 0.84, blue: 0.48)
            Text(titleText)
                .font(.system(size: 28, weight: .black, design: .serif))
                .tracking(4.5)
                .foregroundStyle(titleColor)
                .shadow(color: .black.opacity(0.85), radius: 4, y: 2)
        }
    }

    private func schoolAccentColor(_ school: DuelRiftBuildSchool) -> Color {
        switch school {
        case .thunder: return Color(red: 0.42, green: 0.88, blue: 1.0)
        case .flame: return Color(red: 1.0, green: 0.48, blue: 0.22)
        case .blood: return Color(red: 0.96, green: 0.24, blue: 0.34)
        case .shadow: return Color(red: 0.78, green: 0.56, blue: 1.0)
        }
    }

    private func towerRelicDraftSection(
        nextFloor: Int,
        relics: [DuelRiftRelic],
        onAdvance: @escaping (DuelRiftRelic) -> Void
    ) -> some View {
        let rerollsLeft = towerStore.activeRun?.rerollsRemaining ?? 0
        let ownedRelics = towerStore.activeRun?.relics ?? []
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text("择一武学秘卷 · 直赴第\(nextFloor)重")
                    .font(.system(size: 13, weight: .bold, design: .serif))
                    .tracking(1.4)
                    .foregroundStyle(Color(red: 0.96, green: 0.82, blue: 0.44))
                Spacer()
                Button {
                    DuelHapticsEngine.shared.play(.uiTick)
                    _ = towerStore.rerollDraft()
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.triangle.2.circlepath")
                            .font(.system(size: 10, weight: .bold))
                        Text("重掷秘卷 (\(rerollsLeft))")
                            .font(.system(size: 10.5, weight: .heavy, design: .serif))
                    }
                    .foregroundStyle(rerollsLeft > 0 ? Color(red: 0.99, green: 0.92, blue: 0.72) : Color.white.opacity(0.35))
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(Color.white.opacity(rerollsLeft > 0 ? 0.12 : 0.04), in: Capsule())
                    .overlay(Capsule().stroke(Color(red: 0.94, green: 0.78, blue: 0.42).opacity(rerollsLeft > 0 ? 0.72 : 0.22), lineWidth: 0.9))
                }
                .buttonStyle(.plain)
                .disabled(rerollsLeft <= 0)
                .accessibilityLabel("重掷当前秘卷三选一，剩余 \(rerollsLeft) 次")
                .accessibilityIdentifier("duel.unity.tower.reroll")
            }
            HStack(spacing: 8) {
                ForEach(relics) { relic in
                    let sameSchoolOwned = ownedRelics.filter { $0.school == relic.school }.count
                    let activatesSynergy = sameSchoolOwned == 1
                    towerRelicCard(
                        relic: relic,
                        activatesSynergy: activatesSynergy
                    ) {
                        onAdvance(relic)
                    }
                }
            }
        }
        .frame(maxWidth: 560)
        .padding(.vertical, 2)
    }

    private func towerRelicCard(
        relic: DuelRiftRelic,
        activatesSynergy: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        let schoolColor = schoolAccentColor(relic.school)
        let badgeGold = Color(red: 0.94, green: 0.80, blue: 0.44)
        let borderCol = activatesSynergy
            ? schoolColor.opacity(0.95)
            : Color(red: 0.88, green: 0.74, blue: 0.42).opacity(0.60)
        return Button(action: action) {
            VStack(alignment: .leading, spacing: 4) {
                HStack(spacing: 4) {
                    Image(systemName: relic.sfSymbol)
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(schoolColor)
                    Text(relic.title)
                        .font(.system(size: 12, weight: .heavy, design: .serif))
                        .foregroundStyle(Color(red: 0.97, green: 0.94, blue: 0.88))
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                    Spacer(minLength: 0)
                    Text(relic.rarityTag)
                        .font(.system(size: 9, weight: .bold, design: .serif))
                        .foregroundStyle(Color.black)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1)
                        .background(badgeGold, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                }
                HStack(spacing: 4) {
                    Text(relic.school.title)
                        .font(.system(size: 9.5, weight: .black, design: .serif))
                        .foregroundStyle(schoolColor)
                        .padding(.horizontal, 5)
                        .padding(.vertical, 1.5)
                        .background(schoolColor.opacity(0.16), in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    if activatesSynergy {
                        Text("✦ 激活2件共鸣")
                            .font(.system(size: 9, weight: .black, design: .serif))
                            .foregroundStyle(.black)
                            .padding(.horizontal, 5)
                            .padding(.vertical, 1.5)
                            .background(schoolColor, in: RoundedRectangle(cornerRadius: 3, style: .continuous))
                    }
                }
                Text(relic.summary)
                    .font(.system(size: 10, weight: .medium))
                    .foregroundStyle(Color(red: 0.88, green: 0.85, blue: 0.78).opacity(0.86))
                    .multilineTextAlignment(.leading)
                    .fixedSize(horizontal: false, vertical: true)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(8)
            .background(
                (activatesSynergy ? schoolColor.opacity(0.14) : Color.white.opacity(0.06)),
                in: RoundedRectangle(cornerRadius: 8, style: .continuous)
            )
            .overlay(RoundedRectangle(cornerRadius: 8, style: .continuous).stroke(borderCol, lineWidth: activatesSynergy ? 1.5 : 0.9))
        }
        .buttonStyle(.plain)
        .accessibilityLabel("选择\(relic.school.title)流派秘卷 \(relic.title)：\(relic.summary)")
        .accessibilityIdentifier("duel.unity.tower.relic.\(relic.rawValue)")
    }

    private enum TsushimaModalButtonStyle {
        case crimsonGold
        case steelAccent
        case darkLacquer
        case vermilionOutline
    }

    private func tsushimaModalButton(
        title: String,
        systemImage: String? = nil,
        style: TsushimaModalButtonStyle,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        let fg: Color
        let bgTop: Color
        let bgBottom: Color
        let stroke: Color

        switch style {
        case .crimsonGold:
            fg = Color(red: 0.99, green: 0.95, blue: 0.84)
            bgTop = Color(red: 0.64, green: 0.14, blue: 0.11)
            bgBottom = Color(red: 0.38, green: 0.08, blue: 0.07)
            stroke = Color(red: 0.94, green: 0.78, blue: 0.42).opacity(0.88)
        case .steelAccent:
            fg = Color(red: 0.96, green: 0.94, blue: 0.88)
            bgTop = Color(red: 0.22, green: 0.34, blue: 0.40)
            bgBottom = Color(red: 0.12, green: 0.20, blue: 0.25)
            stroke = Color(red: 0.74, green: 0.86, blue: 0.92).opacity(0.68)
        case .darkLacquer:
            fg = Color(red: 0.94, green: 0.89, blue: 0.78)
            bgTop = Color(red: 0.15, green: 0.14, blue: 0.13)
            bgBottom = Color(red: 0.08, green: 0.08, blue: 0.09)
            stroke = Color(red: 0.86, green: 0.72, blue: 0.40).opacity(0.55)
        case .vermilionOutline:
            fg = Color(red: 0.96, green: 0.56, blue: 0.46)
            bgTop = Color(red: 0.18, green: 0.08, blue: 0.08)
            bgBottom = Color(red: 0.09, green: 0.05, blue: 0.05)
            stroke = Color(red: 0.86, green: 0.32, blue: 0.24).opacity(0.68)
        }

        return Button(action: action) {
            HStack(spacing: 5) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 12, weight: .bold))
                }
                Text(title)
                    .font(.system(size: 13.5, weight: .bold, design: .serif))
                    .tracking(1.4)
                    .lineLimit(1)
                    .minimumScaleFactor(0.75)
            }
            .foregroundStyle(fg)
            .padding(.horizontal, 16)
            .padding(.vertical, 9)
            .background(
                LinearGradient(colors: [bgTop, bgBottom], startPoint: .top, endPoint: .bottom),
                in: RoundedRectangle(cornerRadius: 6, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 6, style: .continuous)
                    .stroke(stroke, lineWidth: 1.0)
            )
            .shadow(color: .black.opacity(0.45), radius: 4, y: 2)
        }
        .buttonStyle(.plain)
    }

    private func modalPrimaryButtonsRow(
        towerFloor: DuelRiftFloor?,
        towerCleared: Bool,
        hasDraftRelics: Bool
    ) -> some View {
        let towerButtonLabel = towerCleared ? "再登九重天" : "重登九重天"
        return HStack(spacing: 10) {
            if !isMatchOver {
                tsushimaModalButton(title: "继续战斗", style: .crimsonGold) {
                    session.resume()
                    unity.setMatchPaused(false)
                }
                .accessibilityLabel("继续战斗")
                .accessibilityIdentifier("duel.unity.resume")
            }

            if isMatchOver && towerFloor != nil {
                if !hasDraftRelics {
                    tsushimaModalButton(title: "3秒回放接管演练", systemImage: "gobackward.5", style: .steelAccent) {
                        session.resume()
                        unity.setMatchPaused(false)
                        unity.sendNextGen20Command("TAKEOVER_3S")
                    }
                    .accessibilityLabel("3秒回放接管演练")
                    .accessibilityIdentifier("duel.unity.takeover3s")
                }
                if !hasDraftRelics, let onTowerRestart {
                    tsushimaModalButton(title: towerButtonLabel, style: .crimsonGold) {
                        onTowerRestart()
                    }
                    .accessibilityLabel(towerButtonLabel)
                    .accessibilityIdentifier("duel.unity.tower.restart")
                }
            } else {
                if isMatchOver && setup.mode == .versus && setup.courtTrial == nil {
                    tsushimaModalButton(title: "3秒回放接管演练", systemImage: "gobackward.5", style: .steelAccent) {
                        session.resume()
                        unity.setMatchPaused(false)
                        unity.sendNextGen20Command("TAKEOVER_3S")
                    }
                    .accessibilityLabel("3秒回放接管演练")
                    .accessibilityIdentifier("duel.unity.takeover3s")
                }
                tsushimaModalButton(
                    title: setup.courtTrial == nil ? "再来一局" : "再试一次",
                    style: isMatchOver ? .crimsonGold : .darkLacquer,
                    action: triggerRematch
                )
                .accessibilityLabel(setup.courtTrial == nil ? "再来一局" : "再试一次")
                .accessibilityIdentifier("duel.unity.rematch")
            }

            tsushimaModalButton(title: "返回大厅", style: .vermilionOutline, action: triggerExit)
                .accessibilityLabel("返回大厅")
                .accessibilityIdentifier("duel.unity.exit")
        }
    }

    private func trialProgress(_ trial: DuelCourtTrial) -> some View {
        let count = trial.progress(snap)
        let done = count >= trial.target
        return Label("\(trial.task)  \(count)/\(trial.target)", systemImage: done ? "checkmark.seal.fill" : trial.symbol)
            .font(.system(size: 11, weight: .bold, design: .serif).monospacedDigit())
            .foregroundStyle(done ? Color(red: 0.60, green: 0.97, blue: 0.83) : Color(red: 0.99, green: 0.86, blue: 0.57))
            .lineLimit(1).minimumScaleFactor(0.76)
            .padding(.horizontal, 8).padding(.vertical, 3)
            .background(Color.black.opacity(0.75), in: RoundedRectangle(cornerRadius: 4))
            .accessibilityIdentifier("duel.trial.progress")
            .allowsHitTesting(false)
    }

    private func trialSummary(_ trial: DuelCourtTrial) -> some View {
        let scored = unity.trialScored
        let seals = scored ? trial.seals(snap) : 0
        let best = trial.best(hero: setup.hero, difficulty: setup.difficulty)
        let difficulty = setup.difficulty == .master ? "大师" : (setup.difficulty == .challenging ? "进阶" : "入门")
        let feedback = !isMatchOver ? "达标获一印，取胜再得一印，胜时保留六成血量得三印"
            : !scored ? "本次未计成绩，请手动完成整场试炼"
            : seals == 0 ? unity.exchangeFeedback.retry(trial, snap, hero: setup.hero)
            : seals == 1 ? "已达标，下次同时取胜可获二印"
            : seals == 2 ? "离三印还差 \(max(0, (snap.p1MaxHp * 3 + 4) / 5 - snap.p1Hp)) 点生命" : "三印俱全"
        return VStack(spacing: 5) {
            HStack(spacing: 8) {
                Text("\(trial.title) · \(setup.hero.name) · \(difficulty)")
                if isMatchOver && scored {
                    HStack(spacing: 4) {
                        ForEach(0..<3, id: \.self) { index in
                            Image(systemName: index < seals ? "seal.fill" : "seal")
                        }
                    }
                    .accessibilityElement(children: .ignore)
                    .accessibilityLabel("本局获得\(seals)印")
                }
                Text("最佳 \(best) 印")
            }
            .foregroundStyle(Color(red: 0.98, green: 0.83, blue: 0.53))
            Text("\(trial.task)  \(trial.progress(snap))/\(trial.target)   ·   \(feedback)")
                .foregroundStyle(Color.white.opacity(0.9))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.8)
        }
        .font(.system(size: 12, weight: .semibold, design: .serif))
        .accessibilityIdentifier("duel.trial.summary")
    }

    private var courtRecap: some View {
        let art = DuelCourtArt.route(setup.hero)
        return VStack(spacing: 8) {
            HStack(spacing: 8) {
                telemetryPill(title: "弹刀", value: "\(snap.deflectP1)")
                telemetryPill(title: "格挡", value: "\(snap.blockP1)")
                telemetryPill(title: "破敌架势", value: "\(snap.breakP1)")
            }
            Text(art.coaching(deflects: snap.deflectP1, blocks: snap.blockP1, breaks: snap.breakP1))
                .font(.system(size: 13, weight: .semibold, design: .serif))
                .foregroundStyle(Color(red: 0.96, green: 0.86, blue: 0.66))
                .multilineTextAlignment(.center)
                .lineLimit(2).minimumScaleFactor(0.85)
                .accessibilityIdentifier("duel.court.coach")
        }
    }

    private var matchOverSixAxisGrid: some View {
        let gradeText = DuelEsportsEcosystemStore.styleGradeLabel(for: max(1, snap.p1StyleGrade))
        let whiffDisplay = max(snap.whiffPunishes, snap.counterHits)
        return VStack(spacing: 6) {
            HStack(spacing: 8) {
                telemetryPill(title: "最大连击", value: "\(snap.maxCombo)")
                telemetryPill(title: "差合确反", value: "\(whiffDisplay)")
                telemetryPill(title: "迎刃识破", value: "\(snap.parryCount)")
            }
            HStack(spacing: 8) {
                telemetryPill(title: "刃尖甜区", value: "\(snap.sweetspotHits)")
                telemetryPill(title: "一闪处决", value: "\(snap.riftExecutions)")
                telemetryPill(title: "武技评定", value: gradeText)
            }
        }
        .padding(.vertical, 2)
    }

    private func tsushimaUtilityButton(
        title: String,
        systemImage: String,
        action: @escaping @MainActor () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: 4) {
                Image(systemName: systemImage)
                    .font(.system(size: 10.5, weight: .semibold))
                    .foregroundStyle(Color(red: 0.90, green: 0.76, blue: 0.44))
                Text(title)
                    .font(.system(size: 11, weight: .bold, design: .serif))
                    .foregroundStyle(Color(red: 0.92, green: 0.88, blue: 0.78))
            }
            .padding(.horizontal, 10)
            .padding(.vertical, 6)
            .background(
                Color.white.opacity(0.06),
                in: RoundedRectangle(cornerRadius: 5, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 5, style: .continuous)
                    .stroke(Color(red: 0.86, green: 0.72, blue: 0.40).opacity(0.38), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
    }

    private var pauseUtilityRow: some View {
        let isModern = prefs.controlStyle == .modern
        let headgearWorn = prefs.isHeadgearWorn(for: setup.hero)
        let headgearTitle = DuelHeroHeadgear.title(for: setup.hero)
        return VStack(spacing: 6) {
            HStack(spacing: 6) {
                tsushimaUtilityButton(
                    title: DuelHeroHeadgear.pauseButtonLabel(for: setup.hero, worn: headgearWorn),
                    systemImage: headgearWorn ? "theatermasks.fill" : "person.crop.circle"
                ) {
                    prefs.toggleHeadgear(for: setup.hero)
                    let nowWorn = prefs.isHeadgearWorn(for: setup.hero)
                    unity.setHeadgearWorn(nowWorn, side: 0)
                    DuelHapticsEngine.shared.play(.uiTick, intensity: 0.80)
                }
                .accessibilityIdentifier("duel.unity.headgearToggle")
                .accessibilityLabel("\(headgearWorn ? "摘下" : "戴上")\(setup.hero.name)的\(headgearTitle)")

                tsushimaUtilityButton(
                    title: isModern ? "现代一键" : "经典搓招",
                    systemImage: "gamecontroller.fill"
                ) {
                    prefs.controlStyle = isModern ? .classic : .modern
                    unity.syncControlModeToUnity()
                    DuelHapticsEngine.shared.play(.uiTick)
                }
                .accessibilityLabel("切换现代或经典操控模式")

                if setup.courtTrial == nil {
                    tsushimaUtilityButton(title: "对峙一闪", systemImage: "bolt.horizontal.fill") {
                        session.resume()
                        unity.setMatchPaused(false)
                        unity.sendNextGen20Command("START_STANDOFF")
                    }
                    .accessibilityLabel("开启对峙一闪开局")
                }
            }

            HStack(spacing: 6) {
                if setup.courtTrial == nil {
                    tsushimaUtilityButton(title: "3秒复盘", systemImage: "gobackward.5") {
                        session.resume()
                        unity.setMatchPaused(false)
                        unity.sendNextGen20Command("TAKEOVER_3S")
                    }
                    .accessibilityLabel("3秒回放接管演练")
                }

                tsushimaUtilityButton(title: "出招表", systemImage: "list.bullet.rectangle") {
                    showingMoveList = true
                }
                .accessibilityLabel("查看出招表")

                tsushimaUtilityButton(title: "操控与画质", systemImage: "slider.horizontal.3") {
                    showingSettingsSheet = true
                }
                .accessibilityLabel("操控与画质设置")
            }
        }
    }

    private func telemetryPill(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 18, weight: .black, design: .serif))
                .foregroundStyle(Color(red: 0.96, green: 0.84, blue: 0.48))
            Text(title)
                .font(.system(size: 10, weight: .bold, design: .serif))
                .foregroundStyle(Color(red: 0.86, green: 0.82, blue: 0.74).opacity(0.80))
        }
        .frame(minWidth: 70)
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
        .background(
            Color.white.opacity(0.05),
            in: RoundedRectangle(cornerRadius: 6, style: .continuous)
        )
        .overlay(
            RoundedRectangle(cornerRadius: 6, style: .continuous)
                .stroke(Color(red: 0.86, green: 0.72, blue: 0.40).opacity(0.28), lineWidth: 0.75)
        )
    }
}
