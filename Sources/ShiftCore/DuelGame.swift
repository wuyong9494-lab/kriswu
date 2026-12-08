import Foundation

/// Offline fighting laboratory. All gameplay uses integer units and 60 Hz ticks;
/// rendering time, SceneKit physics and animation callbacks never decide a hit.
public struct DuelGame: Equatable, Sendable {
    public enum Hero: String, CaseIterable, Codable, Sendable {
        case ember, gale, liu
        case wuYong = "wuyong_erlang"
        public var name: String {
            switch self { case .ember: return "孙登"; case .gale: return "徐骁"; case .liu: return "刘泉纬"; case .wuYong: return "吴庸" }
        }
        public var style: String {
            switch self {
            case .ember: return "齐天大圣 · 如意金箍棒与腾云飞升"
            case .gale: return "军团之王 · 巨剑锁链与暗影化身"
            case .liu: return "暗影君主 · 皇室体术与暗影兽"
            case .wuYong: return "幕府将军 · 野太刀与暗影死士"
            }
        }
        public var skill1Name: String {
            switch self { case .ember: return "腾云攀棍"; case .gale: return "暗影锁链"; case .liu: return "暗影飞刃"; case .wuYong: return "无情突踢" }
        }
        public var skill2Name: String {
            switch self { case .ember: return "定海神柱"; case .gale: return "悲悯重斩"; case .liu: return "暗影兽化"; case .wuYong: return "死士突袭" }
        }
        public var skillHelp: String {
            switch self {
            case .ember: return "孙悟空·如意金箍棒中远距压制与飞跃重砸；按「远程」跃上定海神柱（2.12m高台）免疫中低段地面攻击，可衔接「武器/重击」飞升俯冲突刺或「踢击/暗影」神柱震地破防；满能「暗影」直接发动破防定海神柱重砸。"
            case .gale: return "军团之王·1.64m双手巨剑霸体重斩压制；按「远程」甩出18节3D暗影铁链（4.35m射程），套锁对手后凌空甩起并狠狠摔砸至身前1.16m震地破架势；满能「暗影」施放破防悲悯冲斩/裂地审判；被动「暗影化身」每局致死时触发一次无敌暗影爆裂并复苏生命。"
            case .liu: return "暗影君主·双形态切换：人形态王朝体术快攻与「远程」暗影飞刃快速蓄能；满能按「暗影」爆发2.65m暗影冲击波并永久化身为「暗影兽」形态，解锁三连利爪撕裂与命中/格挡吸血（挥空不吸血），暗影兽满能可发动暗影跃爆破防。"
            case .wuYong: return "幕府将军·1.18m野太刀长距压制，前+武器3段斩、上+武器2段挑空；普通重击不破防高削血，长按蓄满居合必暴破防；前+踢3段霸体无情突踢；远程指挥「死士突袭」随时眩晕；暗影100入影（猛烈报复/暴政吸伤挑空），200爆发暗影灾变。"
            }
        }
    }
    public enum CombatRuleset: UInt8, Codable, Equatable, Sendable {
        /// Deterministic 1000-HP legacy ruleset preserved for existing laboratory tests.
        case laboratory = 0
        /// Authentic Shadow Fight 4 ruleset: hero-differentiated HP, neutral+back auto-block,
        /// velocity knockback, wall-splat, juggle, counter-hit, blade clash, dash & full 4-hero kits.
        case shadowArena = 1
    }
    public enum HitZone: UInt8, Codable, Equatable, Sendable {
        case high = 0, mid = 1, low = 2
    }
    public enum Difficulty: String, CaseIterable, Codable, Sendable { case learning, challenging, master }
    public enum Mode: String, Codable, Sendable { case versus, practice, tutorial }
    public struct Buttons: OptionSet, Codable, Sendable {
        public let rawValue: Int
        public init(rawValue: Int) { self.rawValue = rawValue }
        public static let jump = Self(rawValue: 1), light = Self(rawValue: 2), heavy = Self(rawValue: 4)
        public static let skill1 = Self(rawValue: 8), skill2 = Self(rawValue: 16)
        public static let ultimate = Self(rawValue: 32)
    }
    public struct Input: Equatable, Codable, Sendable {
        public var move: Int
        public var guardHeld: Bool
        public var taps: Buttons
        public var vertical: Int
        public var weaponCommand: DuelWeaponCommand?
        public var rangedHeld: Bool
        public var heavyHeld: Bool
        public var dashDirection: Int
        public init(move: Int = 0, guardHeld: Bool = false, taps: Buttons = [], vertical: Int = 0,
                    weaponCommand: DuelWeaponCommand? = nil, rangedHeld: Bool = false, heavyHeld: Bool = false,
                    dashDirection: Int = 0) {
            self.move = min(1, max(-1, move)); self.guardHeld = guardHeld; self.taps = taps
            self.vertical = min(1, max(-1, vertical)); self.weaponCommand = weaponCommand
            self.rangedHeld = rangedHeld; self.heavyHeld = heavyHeld
            self.dashDirection = min(1, max(-1, dashDirection))
        }
        private enum CodingKeys: String, CodingKey { case move, guardHeld, taps, vertical, weaponCommand, rangedHeld, heavyHeld, dashDirection }
        public init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            self.init(move: try c.decodeIfPresent(Int.self, forKey: .move) ?? 0,
                      guardHeld: try c.decodeIfPresent(Bool.self, forKey: .guardHeld) ?? false,
                      taps: try c.decodeIfPresent(Buttons.self, forKey: .taps) ?? [],
                      vertical: try c.decodeIfPresent(Int.self, forKey: .vertical) ?? 0,
                      weaponCommand: try c.decodeIfPresent(DuelWeaponCommand.self, forKey: .weaponCommand),
                      rangedHeld: try c.decodeIfPresent(Bool.self, forKey: .rangedHeld) ?? false,
                      heavyHeld: try c.decodeIfPresent(Bool.self, forKey: .heavyHeld) ?? false,
                      dashDirection: try c.decodeIfPresent(Int.self, forKey: .dashDirection) ?? 0)
        }
        public static let neutral = Input()
    }
    public enum Move: String, Codable, Sendable {
        case jab, cross, finisher, heavy, skill1, skill2, ultimate
        case shogunFierceReprisal, shogunDespotism
        case inquisitorLightSpin, midnightRemoval
        case weaponForward, weaponUp, weaponDown, weaponBack
        case kick, kickForward, kickUp, kickDown, kickBack
        case throwForward, throwBack
        case wakeupKick, rollForward, rollBack
        case dashForward, dashBack
        case inquisitorLightUp, inquisitorLightForward, inquisitorLightDown
        case emperorTransform, emperorBeastShadowJump
        case legionShadowChain, legionShadowForward, legionShadowDown
        case monkeyAscensionPlunge, monkeyHeavenlyPillar
        case shogunShunGokuSatsu, legionAbyssJudgement, monkeySkyShatter, emperorVoidCataclysm

        public var isRoll: Bool { self == .rollForward || self == .rollBack }
        public var isDash: Bool { self == .dashForward || self == .dashBack }
        public var isKick: Bool {
            self == .kick || self == .kickForward || self == .kickUp || self == .kickDown ||
                self == .kickBack || self == .wakeupKick
        }
        public var isInquisitorLightMove: Bool {
            self == .inquisitorLightUp || self == .inquisitorLightForward ||
                self == .inquisitorLightDown || self == .inquisitorLightSpin
        }
        public var isPhase2Ultimate: Bool {
            switch self {
            case .shogunShunGokuSatsu, .legionAbyssJudgement, .monkeySkyShatter, .emperorVoidCataclysm:
                return true
            default:
                return false
            }
        }
        public var isShadowSkill: Bool {
            switch self {
            case .shogunFierceReprisal, .shogunDespotism,
                 .emperorTransform, .emperorBeastShadowJump,
                 .legionShadowChain, .legionShadowForward, .legionShadowDown,
                 .monkeyHeavenlyPillar, .midnightRemoval,
                 .shogunShunGokuSatsu, .legionAbyssJudgement, .monkeySkyShatter, .emperorVoidCataclysm:
                return true
            default:
                return false
            }
        }
    }
    public struct Attack: Equatable, Sendable {
        public let move: Move
        public var age = 0
        public var connected = false
        public var spawned = false
        public var comboQueued = false
        public var chargeTicks = 0
        public var hitsLanded = 0
        public init(move: Move, age: Int = 0, connected: Bool = false, spawned: Bool = false,
                    comboQueued: Bool = false, chargeTicks: Int = 0, hitsLanded: Int = 0) {
            self.move = move; self.age = age; self.connected = connected
            self.spawned = spawned; self.comboQueued = comboQueued
            self.chargeTicks = chargeTicks; self.hitsLanded = hitsLanded
        }
    }
    public struct Fighter: Equatable, Sendable {
        public let hero: Hero
        public var x: Int
        public var y = 0
        public var velocityY = 0
        public var facing: Int
        public var health = 1000
        public var guardMeter = 1000
        public var energy = 100
        public var stun = 0
        public var knockdown = 0
        public var invulnerable = 0
        public var guarding = false
        public var attack: Attack?
        public var flash = 0
        public var walking = false
        public var movementDirection = 0
        public var weaponPose: DuelWeaponPose?
        public var lastHitZone: HitZone = .mid
        public var lastContactX = 0
        public var lastContactY = 1150
        public var velocityX = 0
        public var juggleHits = 0
        public var frozenTicks = 0
        public var parryWindowTicks = 0
        public var parryCooldownTicks = 0
        public var evadeWindowTicks = 0
        public var evadeCooldownTicks = 0
        public var parryEmpowerTicks = 0

        /// True when holding pure Down on the ground (encoded via `movementDirection == -2` with `walking == false`
        /// to keep the deterministic replay binary schema unchanged).
        public var isCrouching: Bool {
            !walking && movementDirection == -2 && y == 0 && attack == nil && knockdown == 0 && stun == 0 && frozenTicks == 0
        }

        /// True while skewered on Wu Yong's Odachi blade during his Impale-to-Fling execution
        /// (encoded via `movementDirection == -3` with `walking == false` and `frozenTicks > 0`
        /// to keep the deterministic replay binary schema unchanged).
        public var isImpaled: Bool {
            !walking && movementDirection == -3 && frozenTicks > 0
        }

        /// True while captured in a 3-stage close-range SF4 Throw clinch / overhead arc
        /// (encoded via `movementDirection == -4` with `walking == false` and `frozenTicks > 0`
        /// to keep the deterministic replay binary schema unchanged).
        public var isBeingThrown: Bool {
            !walking && movementDirection == -4 && frozenTicks > 0
        }

        /// True while snared and whipped overhead by Xu Xiao's Shadow Chain Grab-to-Slam
        /// (encoded via `movementDirection == -5` with `walking == false` and `frozenTicks > 0`
        /// to keep the deterministic replay binary schema unchanged).
        public var isChainCaptured: Bool {
            !walking && movementDirection == -5 && frozenTicks > 0
        }
    }
    public struct Projectile: Equatable, Sendable {
        public enum Kind: UInt8, Codable, Equatable, Sendable {
            case salvationPillar = 0
            case shadowKunai = 1
            case emperorShadowDart = 2
        }
        public let id: Int
        public var owner: Int
        public var x: Int
        public var direction: Int
        public var lifetime = 65
        public let kind: Kind
        public init(id: Int, owner: Int, x: Int, direction: Int, lifetime: Int = 65, kind: Kind = .salvationPillar) {
            self.id = id; self.owner = owner; self.x = x; self.direction = direction
            self.lifetime = lifetime; self.kind = kind
        }
    }
    public enum Phase: Equatable, Sendable {
        case fighting
        case roundBreak(winner: Int?, remaining: Int)
        case matchOver(winner: Int)
    }
    public enum Event: Equatable, Sendable {
        case hit(attacker: Int, damage: Int), blocked(defender: Int), guardBreak(defender: Int)
        case whiff(attacker: Int), jumped(player: Int), roundEnded(winner: Int?)
        case grappleStarted(attacker: Int), grappleSlam(attacker: Int), grappleReleased(attacker: Int), grappleClash
        case shogunShadowForm(fighter: Int), shogunCataclysm(fighter: Int)
        case shogunCataclysmStrike(attacker: Int, damage: Int)
        case shogunCompanionHit(owner: Int, damage: Int)
        case shogunArmorAbsorbed(defender: Int), shogunRevived(fighter: Int)
        case shogunCritical(attacker: Int, damage: Int)
        case inquisitorStigmataApplied(defender: Int)
        case inquisitorStigmataFlash(attacker: Int, damage: Int)
        case inquisitorFormOfLight(fighter: Int)
        case inquisitorSalvationEcho(attacker: Int, x: Int, damage: Int)
        case nonnaFlameForm(fighter: Int)
        case nonnaWolfHit(owner: Int, damage: Int)
        case nonnaOwlHit(owner: Int, damage: Int, returned: Bool)
        case nonnaTrueShapeExecute(attacker: Int, damage: Int)
        case midnightShadowShift(fighter: Int)
        case midnightBlinkCounter(attacker: Int, damage: Int)
        case midnightRemovalStrike(attacker: Int, damage: Int)
        case headHit(attacker: Int, damage: Int)
        case criticalHit(attacker: Int, damage: Int)
        case chipDamage(attacker: Int, damage: Int)
        case throwHit(attacker: Int, damage: Int, backThrow: Bool)
        case counterHit(attacker: Int, damage: Int)
        case bladeClash(x: Int, y: Int)
        case wallSplat(defender: Int)
        case inquisitorSalvationStrike(attacker: Int, x: Int, damage: Int)
        case inquisitorLightFormBroken(defender: Int)
        case nonnaTrueShapeStrike(attacker: Int, damage: Int)
        case midnightNocturneBurst(attacker: Int, damage: Int)
        case emperorTransformed(fighter: Int, damage: Int)
        case emperorLifesteal(fighter: Int, healed: Int)
        case legionChainSnag(attacker: Int, damage: Int)
        case legionDarkIncarnation(fighter: Int)
        case monkeyAscensionPerch(fighter: Int)
        case monkeyPerchEvade(fighter: Int)
        case monkeyPillarSlam(attacker: Int, damage: Int)
        case squadTagIn(side: Int, hero: Hero)
        case perfectParry(defender: Int, attacker: Int)
        case perfectEvade(defender: Int, attacker: Int)
    }
    /// Presentation reads this timeline; no animation callback can extend a hold.
    public struct Grapple: Equatable, Sendable {
        public enum Stage: Equatable, Sendable { case takedown, hold, release }
        public let attacker: Int
        public let direction: Int
        public var age = 0
        public static let takedownTicks = 24, holdTicks = 180, releaseTicks = 24
        public static var duration: Int { takedownTicks + holdTicks + releaseTicks }
        public var stage: Stage {
            age < Self.takedownTicks ? .takedown : age < Self.takedownTicks + Self.holdTicks ? .hold : .release
        }
        public var holdRemaining: Int { max(0, Self.takedownTicks + Self.holdTicks - max(age, Self.takedownTicks)) }
    }
    public struct MoveData: Equatable, Sendable {
        public let startup: Int, active: Int, recovery: Int, reach: Int, damage: Int, push: Int
        public let knockdown: Bool
        public let hitStop: Int
        public let armorStart: Int
        public let armorEnd: Int
        public let absorbsFrontDamage: Bool
        public let guardMultiplierBps: Int
        public let stunTicks: Int
        public let shadowGain: Int
        public let isShadow: Bool
        public let isCritical: Bool
        public let hitZone: HitZone
        public let breaksBlock: Bool
        public let isThrow: Bool
        public let launchVelocityY: Int
        public let chipBps: Int
        public let hitCount: Int
        public let blockStunTicks: Int
        public let cancelAfterActive: Bool
        public init(startup: Int, active: Int, recovery: Int, reach: Int, damage: Int, push: Int,
                    knockdown: Bool, hitStop: Int = 5, armorStart: Int = -1, armorEnd: Int = -1,
                    absorbsFrontDamage: Bool = false, guardMultiplierBps: Int = 20000, stunTicks: Int = 17,
                    shadowGain: Int = 0, isShadow: Bool = false, isCritical: Bool = false,
                    hitZone: HitZone = .mid, breaksBlock: Bool = false, isThrow: Bool = false,
                    launchVelocityY: Int = 0, chipBps: Int = 1600,
                    hitCount: Int = 1, blockStunTicks: Int = 10, cancelAfterActive: Bool = false) {
            self.startup = startup; self.active = active; self.recovery = recovery
            self.reach = reach; self.damage = damage; self.push = push; self.knockdown = knockdown
            self.hitStop = hitStop; self.armorStart = armorStart; self.armorEnd = armorEnd
            self.absorbsFrontDamage = absorbsFrontDamage; self.guardMultiplierBps = guardMultiplierBps
            self.stunTicks = stunTicks; self.shadowGain = shadowGain
            self.isShadow = isShadow; self.isCritical = isCritical
            self.hitZone = hitZone; self.breaksBlock = breaksBlock; self.isThrow = isThrow
            self.launchVelocityY = launchVelocityY; self.chipBps = chipBps
            self.hitCount = max(1, hitCount); self.blockStunTicks = blockStunTicks
            self.cancelAfterActive = cancelAfterActive
        }
        public var duration: Int { startup + active + recovery }
    }
    public struct Box: Equatable, Sendable {
        public let minX: Int, maxX: Int, minY: Int, maxY: Int
        public func overlaps(_ other: Box) -> Bool {
            minX <= other.maxX && maxX >= other.minX && minY < other.maxY && maxY > other.minY
        }
    }
    public func hurtBox(_ index: Int) -> Box {
        if let weaponFight { return weaponFight.hurtBox(index) }
        let f = fighters[index]
        return Box(minX: f.x - 310, maxX: f.x + 310, minY: f.y + 275, maxY: f.y + 1525)
    }
    public func attackBox(_ index: Int) -> Box? {
        if let weaponFight { return weaponFight.attackBox(index) }
        let f = fighters[index]
        guard grapple == nil, let attack = f.attack, !attack.move.isRoll, !attack.move.isDash,
              !(f.hero == .gale && attack.move == .skill1),
              !(ruleset == .shadowArena && f.hero == .liu && attack.move == .skill1 && emperorState(index)?.isBeastForm == false),
              !(ruleset == .shadowArena && f.hero == .ember && attack.move == .skill1) else { return nil }
        let data = moveData(attack.move, hero: f.hero, chargeTicks: attack.chargeTicks)
        guard attack.age >= data.startup && attack.age < data.startup + data.active else { return nil }
        return rangeBox(index, reach: data.reach)
    }
    private func rangeBox(_ index: Int, reach: Int) -> Box {
        let f = fighters[index], near = f.x + f.facing * 200, far = f.x + f.facing * (reach - 310)
        return Box(minX: min(near, far), maxX: max(near, far), minY: f.y + 275, maxY: f.y + 1525)
    }
    public static let ticksPerSecond = 60
    public static let jumpVelocity = 235, gravity = 18
    public static let leftWall = 550, rightWall = 9450, bodyWidth = 620
    public static let shadowArenaBodyWidth = 980
    public static let throwMaxDistance = 1320
    public static let autoBlockRecoveryTicks = 10
    public static let shadowArenaRoundSeconds = 99

    public static func maximumHealth(for hero: Hero, ruleset: CombatRuleset,
                                     talent: DuelHeroTalentLoadout = .standard) -> Int {
        guard ruleset == .shadowArena else { return 1000 }
        let bonus: Int = ((hero == .gale || hero == .ember) && talent.tier3 == .right) ? 300 : 0
        switch hero {
        case .gale: return 5800 + bonus   // King of the Legion
        case .wuYong: return 5400         // Shogun
        case .ember: return 5100 + bonus  // Monkey King
        case .liu: return 5000            // Emperor / Shadow Beast
        }
    }

    public static func critChancePercent(for hero: Hero) -> Int {
        // Keep random crits modest so matches are decided by SF4 spacing, parries, counter-hits & punishes.
        switch hero {
        case .ember: return 7       // Monkey King: agile Jingu Staff precision
        case .wuYong: return 6      // Shogun: Odachi precision
        case .gale: return 5        // King of the Legion: heavy greatsword (earned via armor/shadow!)
        case .liu: return 6         // Emperor / Shadow Beast
        }
    }

    public func talent(for index: Int) -> DuelHeroTalentLoadout {
        talents.indices.contains(index) ? talents[index] : .standard
    }

    public func maximumHealth(_ index: Int) -> Int {
        if let weaponFight { return weaponFight.maximumHealth(index) }
        guard fighters.indices.contains(index) else { return 1000 }
        var base = Self.maximumHealth(for: fighters[index].hero, ruleset: ruleset, talent: talent(for: index))
        if ruleset == .shadowArena {
            if index == 0 && playerRelics.contains(.steelBastion) {
                base += 450
            } else if index == 1 && enemyHealthBps != 10000 {
                base = max(600, (base * enemyHealthBps) / 10000)
            }
        }
        return base
    }

    public func hasRelic(_ relic: DuelRiftRelic, side: Int) -> Bool {
        side == 0 && playerRelics.contains(relic)
    }

    /// Live frame advantage for Pro Training Room HUD (`+N` attacker advantage, `-N` punishable).
    public func frameAdvantage(attacker index: Int) -> Int? {
        guard fighters.indices.contains(index), fighters.indices.contains(1 - index) else { return nil }
        let atk = fighters[index]
        let def = fighters[1 - index]
        guard let attack = atk.attack, def.stun > 0 else { return nil }
        let data = moveData(forFighter: index, move: attack.move, chargeTicks: attack.chargeTicks)
        let remRecovery = max(0, data.duration - attack.age)
        return def.stun - remRecovery
    }

    public static let inputBufferTicks = 14
    public static let perfectParryWindowTicks = 8
    public static let perfectParryCooldownTicks = 16
    public static let perfectEvadeWindowTicks = 9
    public static let perfectEvadeCooldownTicks = 24

    public func moveData(_ move: Move, hero: Hero, chargeTicks: Int = 0) -> MoveData {
        Self.data(move, hero: hero, chargeTicks: chargeTicks, ruleset: ruleset)
    }

    public func moveData(forFighter index: Int, move: Move, chargeTicks: Int = 0) -> MoveData {
        guard fighters.indices.contains(index) else { return moveData(move, hero: .ember, chargeTicks: chargeTicks) }
        let beast = emperorState(index)?.isBeastForm == true
        return Self.data(move, hero: fighters[index].hero, chargeTicks: chargeTicks, ruleset: ruleset, isBeastForm: beast)
    }

    private func scaledDamage(_ base: Int) -> Int {
        ruleset == .shadowArena ? (base * 19) / 10 : base
    }

    public let selectedHero: Hero
    public let difficulty: Difficulty
    public let mode: Mode
    public let ruleset: CombatRuleset
    public let matchFormat: DuelMatchFormat
    public let playerRelics: [DuelRiftRelic]
    public let enemyHealthBps: Int
    public let enemyDamageBps: Int
    public let initialPlayerHealthRatioBps: Int
    public let roundsToWin: Int
    public private(set) var talents: [DuelHeroTalentLoadout]
    public private(set) var squadRosters: [[Hero]]
    public private(set) var squadIndices: [Int]
    public var practiceDummyMode: DuelPracticeDummyMode
    public private(set) var fighters: [Fighter]
    public private(set) var projectiles: [Projectile] = []
    public private(set) var grapple: Grapple?
    public private(set) var phase: Phase = .fighting
    public private(set) var frame = 0
    public private(set) var remainingTicks = 60 * 60
    public private(set) var wins = [0, 0]
    public private(set) var hitStop = 0
    public private(set) var events: [Event] = []
    public private(set) var landedHits = [0, 0]
    public private(set) var damageDealt = [0, 0]
    public private(set) var weaponFight: DuelWeaponFight?
    public private(set) var shogunStates: [DuelShogunState?]
    public private(set) var arenaKitStates: [DuelArenaKitState?]
    public private(set) var guardRecoveryTicks = [0, 0]
    public private(set) var comboCount = [0, 0]
    private var previousDefendIntent = [false, false]
    private var phoenixAshUsed = false
    private var random: UInt64
    private var nextProjectile = 0
    private var botHeld = Input.neutral
    private var buffered: [Buttons] = [[], []]
    private var bufferedCommands: [DuelWeaponCommand?] = [nil, nil]
    private var bufferedTicks: [Int] = [0, 0]
    private var bufferedCommandTicks: [Int] = [0, 0]
    private var bufferedCommandVerticals: [Int] = [0, 0]
    private var playerMoveHistory: [Int] = [Int](repeating: -1, count: 6)
    private var squadCarryoverHealth: [Int] = [0, 0]
    private let opponentHero: Hero
    private let weaponModeRequested: Bool

    public init(hero: Hero = .ember, difficulty: Difficulty = .learning, mode: Mode = .versus, seed: UInt64 = 20261107,
                opponentHero: Hero? = nil, weaponCatalog: DuelWeaponCatalog? = nil,
                ruleset: CombatRuleset = .laboratory,
                matchFormat: DuelMatchFormat = .solo1v1,
                talents: [DuelHeroTalentLoadout] = [.standard, .standard],
                squadRosters: [[Hero]] = [[], []],
                practiceDummyMode: DuelPracticeDummyMode = .stand,
                playerRelics: [DuelRiftRelic] = [],
                enemyHealthBps: Int = 10000,
                enemyDamageBps: Int = 10000,
                initialPlayerHealthRatioBps: Int = 10000,
                roundsToWin: Int = 2) {
        self.difficulty = difficulty; self.mode = mode; self.ruleset = ruleset; random = seed
        self.matchFormat = weaponCatalog == nil ? matchFormat : .solo1v1
        self.playerRelics = playerRelics
        self.enemyHealthBps = max(3000, enemyHealthBps)
        self.enemyDamageBps = max(3000, enemyDamageBps)
        self.initialPlayerHealthRatioBps = min(10000, max(1000, initialPlayerHealthRatioBps))
        self.roundsToWin = max(1, roundsToWin)
        let normalizedTalents: [DuelHeroTalentLoadout] = [
            talents.indices.contains(0) ? talents[0] : .standard,
            talents.indices.contains(1) ? talents[1] : .standard
        ]
        self.talents = normalizedTalents
        self.practiceDummyMode = practiceDummyMode
        weaponModeRequested = weaponCatalog != nil
        self.remainingTicks = (ruleset == .shadowArena && weaponCatalog == nil) ? (Self.shadowArenaRoundSeconds * Self.ticksPerSecond) : (60 * Self.ticksPerSecond)
        let resolvedOpp = opponentHero ?? (weaponCatalog != nil ? (hero == .liu ? .ember : .liu) : (hero == .gale ? .ember : .gale))
        if self.matchFormat == .squad3v3 {
            let p0Squad = squadRosters.indices.contains(0) && !squadRosters[0].isEmpty
                ? Array(squadRosters[0].prefix(3))
                : Self.defaultSquad(leadingWith: hero)
            let p1Squad = squadRosters.indices.contains(1) && !squadRosters[1].isEmpty
                ? Array(squadRosters[1].prefix(3))
                : Self.defaultSquad(leadingWith: resolvedOpp)
            self.squadRosters = [p0Squad, p1Squad]
            self.selectedHero = p0Squad[0]
            self.opponentHero = p1Squad[0]
        } else {
            self.squadRosters = [[], []]
            self.selectedHero = hero
            self.opponentHero = resolvedOpp
        }
        self.squadIndices = [0, 0]
        var initialFighters = [Fighter(hero: self.selectedHero, x: 3500, facing: 1),
                               Fighter(hero: self.opponentHero, x: 6500, facing: -1)]
        if weaponCatalog == nil {
            for i in initialFighters.indices {
                var maxHP = Self.maximumHealth(for: initialFighters[i].hero, ruleset: ruleset, talent: normalizedTalents[i])
                if ruleset == .shadowArena {
                    if i == 0 && playerRelics.contains(.steelBastion) {
                        maxHP += 450
                    } else if i == 1 && self.enemyHealthBps != 10000 {
                        maxHP = max(600, (maxHP * self.enemyHealthBps) / 10000)
                    }
                }
                if i == 0 && ruleset == .shadowArena && self.initialPlayerHealthRatioBps < 10000 {
                    initialFighters[i].health = max(1, (maxHP * self.initialPlayerHealthRatioBps) / 10000)
                } else {
                    initialFighters[i].health = maxHP
                }
                if initialFighters[i].hero == .wuYong || ruleset == .shadowArena {
                    initialFighters[i].energy = 0
                }
            }
        }
        fighters = initialFighters
        shogunStates = initialFighters.map { fighter in
            guard fighter.hero == .wuYong && weaponCatalog == nil else { return nil }
            var state = DuelShogunState(ownerX: fighter.x, ownerFacing: fighter.facing)
            if ruleset == .shadowArena {
                state.companionX = min(Self.rightWall - 150, max(Self.leftWall + 150, fighter.x - fighter.facing * 1220))
            }
            return state
        }
        arenaKitStates = initialFighters.map { fighter in
            guard weaponCatalog == nil else { return nil }
            if ruleset == .shadowArena {
                switch fighter.hero {
                case .liu: return .emperor(DuelEmperorState())
                case .gale: return .legionKing(DuelLegionKingState())
                case .ember: return .monkeyKing(DuelMonkeyKingState())
                case .wuYong: return nil
                }
            }
            switch fighter.hero {
            case .gale: return .inquisitor(DuelInquisitorState())
            case .liu: return .nonna(DuelNonnaState())
            case .ember: return .midnight(DuelMidnightState())
            case .wuYong: return nil
            }
        }
        if let weaponCatalog {
            weaponFight = DuelWeaponFight(fighters: fighters, mode: mode, difficulty: difficulty,
                                           catalog: weaponCatalog, seed: seed)
            if let weaponFight { fighters = weaponFight.fighters }
        }
    }

    public static func defaultSquad(leadingWith hero: Hero) -> [Hero] {
        let all: [Hero] = [.wuYong, .liu, .gale, .ember]
        return [hero] + all.filter { $0 != hero }.prefix(2)
    }
    public func shogunState(_ index: Int) -> DuelShogunState? {
        guard weaponFight == nil, shogunStates.indices.contains(index) else { return nil }
        return shogunStates[index]
    }
    public func inquisitorState(_ index: Int) -> DuelInquisitorState? {
        guard weaponFight == nil, arenaKitStates.indices.contains(index),
              case .inquisitor(let state) = arenaKitStates[index] else { return nil }
        return state
    }
    public func nonnaState(_ index: Int) -> DuelNonnaState? {
        guard weaponFight == nil, arenaKitStates.indices.contains(index),
              case .nonna(let state) = arenaKitStates[index] else { return nil }
        return state
    }
    public func midnightState(_ index: Int) -> DuelMidnightState? {
        guard weaponFight == nil, arenaKitStates.indices.contains(index),
              case .midnight(let state) = arenaKitStates[index] else { return nil }
        return state
    }
    public func emperorState(_ index: Int) -> DuelEmperorState? {
        guard weaponFight == nil, arenaKitStates.indices.contains(index),
              case .emperor(let state) = arenaKitStates[index] else { return nil }
        return state
    }
    public func legionKingState(_ index: Int) -> DuelLegionKingState? {
        guard weaponFight == nil, arenaKitStates.indices.contains(index),
              case .legionKing(let state) = arenaKitStates[index] else { return nil }
        return state
    }
    public func monkeyKingState(_ index: Int) -> DuelMonkeyKingState? {
        guard weaponFight == nil, arenaKitStates.indices.contains(index),
              case .monkeyKing(let state) = arenaKitStates[index] else { return nil }
        return state
    }
    public var round: Int { wins.reduce(0, +) + 1 }
    private mutating func clearAllBufferedInputs() {
        buffered = [[], []]
        bufferedCommands = [nil, nil]
        bufferedTicks = [0, 0]
        bufferedCommandTicks = [0, 0]
        bufferedCommandVerticals = [0, 0]
    }
    /// Packs `(vertical, move, dash)` each in `-1...1` into a single `Int` in `-13...13`
    /// with `(0, 0, 0) == 0` so `bufferedCommandVerticals` preserves full directional & dash intent
    /// across hit-stop and recovery with zero replay-schema changes.
    private static func packBufferDirections(vertical: Int, move: Int, dash: Int) -> Int {
        let v = max(-1, min(1, vertical))
        let m = max(-1, min(1, move))
        let d = max(-1, min(1, dash))
        return v + 3 * m + 9 * d
    }
    private static func unpackBufferDirections(_ packed: Int) -> (vertical: Int, move: Int, dash: Int) {
        guard packed != 0 else { return (0, 0, 0) }
        let u = max(0, min(26, packed + 13))
        let v = (u % 3) - 1
        let m = ((u / 3) % 3) - 1
        let d = ((u / 9) % 3) - 1
        return (v, m, d)
    }
    /// Pause/interruption cancels future commands, without undoing a move that
    /// already started. Hit-stop buffers and queued combo links are input too.
    public mutating func cancelBufferedInputs() {
        weaponFight?.cancelBufferedInputs()
        clearAllBufferedInputs()
        for i in fighters.indices {
            fighters[i].attack?.comboQueued = false
            shogunStates[i]?.heavyChargeTicks = 0
        }
        botHeld = .neutral
    }
    /// Tutorial/Prologue helper that fills shadow energy for Beat 3 ("暗影觉醒终结") cleanly.
    public mutating func grantPrologueShadowEnergy(side: Int = 0) {
        guard mode == .tutorial, fighters.indices.contains(side) else { return }
        fighters[side].energy = 100
        if var shogun = shogunStates[side] {
            shogun.shadowEnergy = max(shogun.shadowEnergy, DuelShogunState.shadowFormThreshold)
            if shogun.shadowPhase == .normal { shogun.shadowPhase = .shadowForm }
            shogun.shadowAbilityCooldown = 0
            shogun.companionCooldown = 0
            shogunStates[side] = shogun
        }
        switch arenaKitStates[side] {
        case .emperor(var emp):
            emp.shadowEnergy = 100
            emp.rangedCooldown = 0
            arenaKitStates[side] = .emperor(emp)
        case .legionKing(var lk):
            lk.shadowEnergy = 100
            lk.chainCooldown = 0
            arenaKitStates[side] = .legionKing(lk)
        case .monkeyKing(var mk):
            mk.shadowEnergy = 100
            mk.ascensionCooldown = 0
            arenaKitStates[side] = .monkeyKing(mk)
        default:
            break
        }
    }
    /// Practice Training Lab helper: fills Shadow Energy (and optionally clears cooldowns) cleanly.
    public mutating func grantPracticeShadowEnergy(side: Int = 0, resetCooldowns: Bool = true) {
        guard mode == .practice, fighters.indices.contains(side) else { return }
        fighters[side].energy = 100
        if var shogun = shogunStates[side] {
            shogun.shadowEnergy = max(shogun.shadowEnergy, DuelShogunState.shadowFormThreshold)
            if shogun.shadowPhase == .normal { shogun.shadowPhase = .shadowForm }
            if resetCooldowns {
                shogun.shadowAbilityCooldown = 0
                shogun.companionCooldown = 0
            }
            shogunStates[side] = shogun
        }
        switch arenaKitStates[side] {
        case .emperor(var emp):
            emp.shadowEnergy = DuelEmperorState.maxShadowEnergy
            if resetCooldowns { emp.rangedCooldown = 0 }
            arenaKitStates[side] = .emperor(emp)
        case .legionKing(var lk):
            lk.shadowEnergy = DuelLegionKingState.maxShadowEnergy
            if resetCooldowns { lk.chainCooldown = 0 }
            arenaKitStates[side] = .legionKing(lk)
        case .monkeyKing(var mk):
            mk.shadowEnergy = DuelMonkeyKingState.maxShadowEnergy
            if resetCooldowns {
                mk.ascensionCooldown = 0
            }
            arenaKitStates[side] = .monkeyKing(mk)
        default:
            break
        }
    }
    /// Practice Training Lab helper: resets both fighters to neutral center spacing with full HP, guard posture & hero kit states.
    public mutating func resetPracticePositions() {
        guard mode == .practice, fighters.count == 2 else { return }
        let startXs = [3600, 6400]
        for idx in 0..<2 {
            fighters[idx].x = startXs[idx]
            fighters[idx].y = 0
            fighters[idx].velocityX = 0
            fighters[idx].velocityY = 0
            fighters[idx].facing = idx == 0 ? 1 : -1
            fighters[idx].attack = nil
            fighters[idx].stun = 0
            fighters[idx].knockdown = 0
            fighters[idx].invulnerable = 0
            fighters[idx].frozenTicks = 0
            fighters[idx].juggleHits = 0
            fighters[idx].guarding = false
            fighters[idx].guardMeter = 1000
            fighters[idx].parryWindowTicks = 0
            fighters[idx].parryCooldownTicks = 0
            fighters[idx].evadeWindowTicks = 0
            fighters[idx].evadeCooldownTicks = 0
            fighters[idx].parryEmpowerTicks = 0
            fighters[idx].health = maximumHealth(idx)
            fighters[idx].energy = 0
            comboCount[idx] = 0
            guardRecoveryTicks[idx] = 0
            previousDefendIntent[idx] = false
            if fighters[idx].hero == .wuYong {
                var state = DuelShogunState(ownerX: startXs[idx], ownerFacing: fighters[idx].facing)
                if ruleset == .shadowArena {
                    state.companionX = min(Self.rightWall - 150, max(Self.leftWall + 150, startXs[idx] - fighters[idx].facing * 1220))
                }
                shogunStates[idx] = state
            } else {
                switch fighters[idx].hero {
                case .gale:
                    arenaKitStates[idx] = ruleset == .shadowArena ? .legionKing(DuelLegionKingState()) : .inquisitor(DuelInquisitorState())
                case .liu:
                    arenaKitStates[idx] = ruleset == .shadowArena ? .emperor(DuelEmperorState()) : .nonna(DuelNonnaState())
                case .ember:
                    arenaKitStates[idx] = ruleset == .shadowArena ? .monkeyKing(DuelMonkeyKingState()) : .midnight(DuelMidnightState())
                case .wuYong:
                    break
                }
            }
        }
        clearAllBufferedInputs()
        projectiles.removeAll()
        hitStop = 0
    }
    public static func data(_ move: Move, hero: Hero, chargeTicks: Int = 0,
                            ruleset: CombatRuleset = .laboratory,
                            isBeastForm: Bool = false) -> MoveData {
        let base = rawMoveData(move, hero: hero, chargeTicks: chargeTicks, isBeastForm: isBeastForm)
        guard ruleset == .shadowArena else { return base }
        return calibratedForShadowArena(base, move: move, hero: hero, chargeTicks: chargeTicks, isBeastForm: isBeastForm)
    }

    private static func calibratedForShadowArena(_ raw: MoveData, move: Move, hero: Hero, chargeTicks: Int, isBeastForm: Bool) -> MoveData {
        if move.isRoll {
            return .init(startup: 2, active: 0, recovery: 28, reach: 0, damage: 0, push: 0,
                         knockdown: false, hitStop: 0, shadowGain: 0)
        }
        if move.isDash {
            return .init(startup: 2, active: 0, recovery: 18, reach: 0, damage: 0, push: 0,
                         knockdown: false, hitStop: 0, shadowGain: 0)
        }
        // Authentic 1.0x Shadow Fight 4: Arena martial-arts tempo:
        // - Throws 7f (snappy close punishes), standing kicks 10-11f, jabs 12-14f (Human Liu speed edge!),
        // - Cross 15f, directional strikes 14-18f, finishers 19f, full-charge Iai 17f, standard heavies 23-27f.
        let isHumanLiu = hero == .liu && !isBeastForm
        let isFullShogunHeavy = hero == .wuYong && move == .heavy && chargeTicks >= DuelShogunState.heavyFullChargeTicks
        let startup: Int = {
            if raw.isThrow { return 7 }
            if move == .legionShadowChain { return 17 }
            if move.isKick { return isHumanLiu && move == .kick ? 10 : max(11, (raw.startup * 180) / 100) }
            switch move {
            case .jab: return isHumanLiu ? 12 : max(14, (raw.startup * 210) / 100)
            case .cross: return max(15, (raw.startup * 200) / 100)
            case .weaponForward:
                return isHumanLiu ? 14 : min(18, max(16, (raw.startup * 205) / 100))
            case .weaponUp, .weaponDown, .weaponBack:
                return min(18, max(16, (raw.startup * 205) / 100))
            case .finisher: return max(19, (raw.startup * 185) / 100)
            case .heavy: return isFullShogunHeavy ? 17 : min(27, max(23, (raw.startup * 150) / 100))
            default: return max(18, (raw.startup * 160) / 100)
            }
        }()
        // Align multi-hit counts & damage with actual 3D swing choreography (zero phantom hits or 1-button 467dmg spikes!):
        // - Wu Yong weaponForward & shogunFierceReprisal deliver a single Odachi impale -> overhead opposite-side fling!
        // - Wu Yong Dead Samurai (.skill2) deals a commanding but fair guard-breaking spectral strike (125 raw -> 237 scaled).
        var effectiveHitCount = raw.hitCount
        var effectiveDamage = raw.damage
        var effectiveBreaksBlock = raw.breaksBlock
        var effectiveActive = raw.active > 0 ? max(5, (raw.active * 140) / 100) : 0
        if hero == .wuYong {
            switch move {
            case .weaponForward:
                effectiveHitCount = 1
                effectiveDamage = 88
                effectiveActive = 9
            case .shogunFierceReprisal:
                effectiveHitCount = 1
                effectiveDamage = 145
                effectiveActive = 12
                effectiveBreaksBlock = true
            case .skill2:
                effectiveHitCount = 1
                effectiveDamage = 125
                effectiveBreaksBlock = true
            case .kickForward, .skill1:
                // Matches the actual 2-beat advancing armor kick rather than 3 phantom air-hits.
                effectiveHitCount = 2
                effectiveDamage = 92
            default:
                break
            }
        } else if hero == .ember && move == .weaponForward {
            effectiveHitCount = 2
            effectiveDamage = 78
        }
        let active = effectiveActive
        let recovery = max(19, (raw.recovery * 150) / 100)
        let armorStart = raw.armorStart >= 0 ? (raw.armorStart * 155) / 100 : -1
        let armorEnd = raw.armorEnd >= 0 ? max(armorStart + 7, (raw.armorEnd * 155) / 100) : -1
        // Weighty SF4 steel-on-armor hit-stop tiers (6f lights, 7f cross, 8f dir, 9f finisher, 10-11f heavy/shadow).
        let hitStop: Int = {
            guard raw.hitStop > 0 else { return 0 }
            switch raw.hitStop {
            case ...4: return 6
            case 5: return 7
            case 6: return 8
            case 7: return 8
            case 8: return 9
            default: return min(11, max(10, raw.hitStop + 1))
            }
        }()
        // Authentic fighting-game frame advantage:
        // - Every clean hit leaves the attacker POSITIVE (+4 to +5) so landing a hit grants real turn momentum!
        // - Safe pokes (jab/cross/kick) are -3 on block; spacing pokes are -9; sweeps & advancing specials are -13;
        //   heavy & finisher commits are -22 (genuinely punishable on block!).
        let remActive = active > 0 ? max(1, active / max(1, effectiveHitCount)) : 0
        let remFrames = remActive + recovery
        let hitAdv: Int = {
            switch move {
            case .jab, .cross, .kick: return 4
            case .weaponForward, .weaponUp, .weaponDown, .weaponBack,
                 .kickForward, .kickUp, .kickDown, .kickBack: return 5
            default: return 4
            }
        }()
        let stunTicks = raw.stunTicks > 0 ? max(raw.stunTicks + 4, remFrames + hitAdv) : raw.stunTicks
        let blockDelta: Int = {
            switch move {
            case .jab, .cross, .kick: return -3
            case .weaponBack, .weaponUp, .kickUp, .kickBack: return -9
            case .weaponForward, .weaponDown, .kickForward, .kickDown, .wakeupKick: return -13
            case .finisher, .heavy: return -22
            default: return -11
            }
        }()
        let blockStunTicks = raw.blockStunTicks > 0
            ? max(9, remFrames + blockDelta)
            : raw.blockStunTicks
        let chipBps = raw.isShadow ? min(raw.chipBps, 2400) : min(raw.chipBps, 1200)
        return .init(
            startup: startup,
            active: active,
            recovery: recovery,
            reach: raw.reach,
            damage: effectiveDamage,
            push: raw.push,
            knockdown: raw.knockdown,
            hitStop: hitStop,
            armorStart: armorStart,
            armorEnd: armorEnd,
            absorbsFrontDamage: raw.absorbsFrontDamage,
            guardMultiplierBps: raw.guardMultiplierBps,
            stunTicks: stunTicks,
            shadowGain: raw.shadowGain,
            isShadow: raw.isShadow,
            isCritical: raw.isCritical,
            hitZone: raw.hitZone,
            breaksBlock: effectiveBreaksBlock,
            isThrow: raw.isThrow,
            launchVelocityY: raw.launchVelocityY > 0 ? raw.launchVelocityY + 20 : 0,
            chipBps: chipBps,
            hitCount: effectiveHitCount,
            blockStunTicks: blockStunTicks,
            cancelAfterActive: raw.cancelAfterActive
        )
    }

    private static func rawMoveData(_ move: Move, hero: Hero, chargeTicks: Int, isBeastForm: Bool = false) -> MoveData {
        if hero == .wuYong {
            switch move {
            case .jab:
                return .init(startup: 7, active: 4, recovery: 13, reach: 1320, damage: 80, push: 130,
                             knockdown: false, hitStop: 4, shadowGain: 16, blockStunTicks: 12, cancelAfterActive: true)
            case .cross:
                return .init(startup: 8, active: 4, recovery: 15, reach: 1460, damage: 95, push: 160,
                             knockdown: false, hitStop: 5, shadowGain: 20, blockStunTicks: 13, cancelAfterActive: true)
            case .finisher:
                return .init(startup: 11, active: 5, recovery: 24, reach: 1620, damage: 135, push: 460,
                             knockdown: true, hitStop: 8, shadowGain: 26, blockStunTicks: 10)
            case .weaponForward:
                // 3-hit advancing Odachi slash -> reverse rise -> piercing thrust
                return .init(startup: 8, active: 15, recovery: 19, reach: 1660, damage: 55, push: 240,
                             knockdown: false, hitStop: 5, shadowGain: 10, hitCount: 3, blockStunTicks: 13)
            case .weaponUp:
                // 2-hit rising anti-air launcher
                return .init(startup: 8, active: 10, recovery: 16, reach: 1480, damage: 68, push: 200,
                             knockdown: false, hitStop: 6, shadowGain: 12, hitZone: .high, launchVelocityY: 135,
                             hitCount: 2, blockStunTicks: 12)
            case .weaponDown:
                return .init(startup: 9, active: 5, recovery: 19, reach: 1560, damage: 105, push: 230,
                             knockdown: false, hitStop: 6, shadowGain: 18, hitZone: .low, blockStunTicks: 11)
            case .weaponBack:
                return .init(startup: 7, active: 4, recovery: 17, reach: 1460, damage: 105, push: 320,
                             knockdown: false, hitStop: 6, shadowGain: 18, blockStunTicks: 12)
            case .heavy:
                let clamped = min(DuelShogunState.heavyMaxChargeTicks, max(0, chargeTicks))
                let isFull = clamped >= DuelShogunState.heavyFullChargeTicks
                let extraReach = min(420, (clamped * 420) / DuelShogunState.heavyFullChargeTicks)
                let extraDamage = isFull ? 125 : (clamped * 85) / DuelShogunState.heavyFullChargeTicks
                let lateArmorStart = clamped >= 24 ? 5 : 0
                let lateArmorEnd = clamped >= 24 ? (isFull ? 20 : 22) : 0
                return .init(startup: isFull ? 14 : 18, active: 6, recovery: 28, reach: 1680 + extraReach,
                             damage: 175 + extraDamage, push: isFull ? 640 : 500, knockdown: true,
                             hitStop: isFull ? 12 : 9, armorStart: lateArmorStart, armorEnd: lateArmorEnd,
                             guardMultiplierBps: isFull ? 44000 : 24000,
                             stunTicks: isFull ? 26 : 20, shadowGain: isFull ? 36 : 24, isCritical: isFull,
                             hitZone: .high, breaksBlock: isFull, blockStunTicks: 10)
            case .kick:
                return .init(startup: 5, active: 3, recovery: 12, reach: 1040, damage: 65, push: 210,
                             knockdown: false, hitStop: 4, shadowGain: 10, blockStunTicks: 11)
            case .kickForward, .skill1:
                // Ruthless Advance: Legion-style 3-step unbreakable advancing kick.
                return .init(startup: 10, active: 12, recovery: 24, reach: 1280, damage: 58, push: 320,
                             knockdown: false, hitStop: 5, armorStart: 4, armorEnd: 22, shadowGain: 10,
                             hitCount: 3, blockStunTicks: 10)
            case .kickUp:
                return .init(startup: 7, active: 4, recovery: 16, reach: 1060, damage: 90, push: 240,
                             knockdown: false, hitStop: 6, shadowGain: 14, hitZone: .high, blockStunTicks: 11)
            case .kickDown:
                return .init(startup: 8, active: 4, recovery: 19, reach: 1100, damage: 85, push: 200,
                             knockdown: true, hitStop: 6, shadowGain: 14, hitZone: .low, blockStunTicks: 10)
            case .kickBack:
                return .init(startup: 8, active: 4, recovery: 18, reach: 1080, damage: 95, push: 520,
                             knockdown: false, hitStop: 7, shadowGain: 15, blockStunTicks: 11)
            case .throwForward, .throwBack:
                return .init(startup: 6, active: 4, recovery: 18, reach: 1400, damage: 135, push: 600,
                             knockdown: true, hitStop: 9, shadowGain: 20, breaksBlock: true, isThrow: true)
            case .wakeupKick:
                return .init(startup: 7, active: 4, recovery: 13, reach: 1120, damage: 78, push: 380,
                             knockdown: true, hitStop: 6, shadowGain: 12, hitZone: .low, blockStunTicks: 9)
            case .rollForward, .rollBack:
                return .init(startup: 1, active: 0, recovery: 17, reach: 0, damage: 0, push: 0,
                             knockdown: false, hitStop: 0, shadowGain: 0)
            case .dashForward, .dashBack:
                return .init(startup: 1, active: 0, recovery: 13, reach: 0, damage: 0, push: 0,
                             knockdown: false, hitStop: 0, shadowGain: 0)
            case .skill2:
                return .init(startup: 10, active: 8, recovery: 16, reach: 1080, damage: 75, push: 180,
                             knockdown: false, hitStop: 7, stunTicks: DuelShogunState.companionStunTicks)
            case .shogunFierceReprisal:
                // Forward Shadow Ability: 2-hit Cataclysm Odachi dash double-slash.
                return .init(startup: 11, active: 14, recovery: 23, reach: 1680, damage: 190, push: 540,
                             knockdown: true, hitStop: 9, armorStart: 5, armorEnd: 25,
                             guardMultiplierBps: 32000, stunTicks: 24, isShadow: true, breaksBlock: true,
                             hitCount: 2, blockStunTicks: 12)
            case .shogunDespotism:
                // Back Shadow Ability: Despotism (front damage absorption + telekinetic pull + juggle upper slash).
                return .init(startup: 9, active: 8, recovery: 25, reach: 2600, damage: 185, push: 420,
                             knockdown: false, hitStop: 10, armorStart: 0, armorEnd: 17,
                             absorbsFrontDamage: true, guardMultiplierBps: 30000, stunTicks: 34,
                             isShadow: true, hitZone: .high, breaksBlock: true, launchVelocityY: 160, blockStunTicks: 12)
            case .shogunShunGokuSatsu:
                // Wu Yong Phase-2 Ultimate ("瞬狱杀 · 极影穿身"): phantom pass-through behind foe + 5-hit criss-cross Odachi detonation!
                return .init(startup: 24, active: 15, recovery: 24, reach: 3400, damage: 78, push: 520,
                             knockdown: true, hitStop: 10, armorStart: 0, armorEnd: 38,
                             guardMultiplierBps: 45000, stunTicks: 30, isShadow: true, isCritical: true,
                             breaksBlock: true, hitCount: 5, blockStunTicks: 16)
            case .ultimate, .inquisitorLightSpin, .inquisitorLightUp, .inquisitorLightForward, .inquisitorLightDown, .midnightRemoval,
                 .emperorTransform, .emperorBeastShadowJump, .legionShadowChain, .legionShadowForward, .legionShadowDown,
                 .monkeyAscensionPlunge, .monkeyHeavenlyPillar,
                 .legionAbyssJudgement, .monkeySkyShatter, .emperorVoidCataclysm:
                return .init(startup: 12, active: 10, recovery: 26, reach: 1650, damage: 210, push: 520,
                             knockdown: true, hitStop: 10, isShadow: true, breaksBlock: true)
            }
        }
        let long = hero == .gale ? 260 : hero == .ember ? 160 : 0
        let fast = hero == .ember ? 1 : 0
        switch move {
        case .jab: return .init(startup: 6, active: 3, recovery: 13, reach: 1060 + long + (isBeastForm ? 80 : 0), damage: 75, push: 130, knockdown: false, blockStunTicks: 12, cancelAfterActive: true)
        case .cross: return .init(startup: 7, active: 3, recovery: 15, reach: 1180 + long + (isBeastForm ? 90 : 0), damage: isBeastForm ? 96 : 90, push: 160, knockdown: false, blockStunTicks: 13, cancelAfterActive: true)
        case .finisher:
            if hero == .liu && isBeastForm {
                // Shadow Beast feral 2-hit rending claw finisher
                return .init(startup: 9, active: 10, recovery: 22, reach: 1400, damage: 72, push: 460,
                             knockdown: true, hitStop: 8, hitCount: 2, blockStunTicks: 11)
            }
            return .init(startup: 10, active: 4, recovery: 23, reach: 1280 + long, damage: 125, push: 440, knockdown: true, hitStop: 8, blockStunTicks: 10)
        case .weaponForward:
            if hero == .liu {
                if isBeastForm {
                    // Shadow Beast ferocious 3-hit advancing claw flurry!
                    return .init(startup: 8, active: 15, recovery: 18, reach: 1480, damage: 56, push: 320,
                                 knockdown: false, hitStop: 5, armorStart: 4, armorEnd: 15, hitCount: 3, blockStunTicks: 13)
                }
                // Emperor Dynasty spinning double punch
                return .init(startup: 9, active: 12, recovery: 18, reach: 1380, damage: 78, push: 300,
                             knockdown: false, hitStop: 6, armorStart: 4, armorEnd: 16, hitCount: 2, blockStunTicks: 12)
            }
            if hero == .ember {
                // Monkey King 3-hit Jingu staff whirlwind forward combo!
                return .init(startup: 7, active: 15, recovery: 18, reach: 1540, damage: 52, push: 240,
                             knockdown: false, hitStop: 5, hitCount: 3, blockStunTicks: 12)
            }
            // King of the Legion 2-hit advancing greatsword cleave
            return .init(startup: 9, active: 12, recovery: 19, reach: 1460 + long, damage: 78, push: 320,
                         knockdown: false, hitStop: 7, armorStart: 5, armorEnd: 18, hitCount: 2, blockStunTicks: 12)
        case .weaponUp:
            if hero == .liu {
                return .init(startup: isBeastForm ? 7 : 8, active: isBeastForm ? 6 : 4, recovery: 18,
                             reach: isBeastForm ? 1380 : 1300, damage: isBeastForm ? 116 : 108, push: 240,
                             knockdown: false, hitStop: 7, hitZone: .high, launchVelocityY: isBeastForm ? 155 : 145, blockStunTicks: 12)
            }
            return .init(startup: max(6, 8 - fast), active: 4, recovery: 17, reach: 1260 + long, damage: 105, push: 220,
                         knockdown: false, hitStop: 7, hitZone: .high, launchVelocityY: 135, blockStunTicks: 12)
        case .weaponDown:
            if hero == .liu {
                return .init(startup: 8, active: 10, recovery: 17, reach: isBeastForm ? 1420 : 1340,
                             damage: isBeastForm ? 68 : 64, push: 230,
                             knockdown: false, hitStop: 5, hitZone: .low, hitCount: 2, blockStunTicks: 11)
            }
            return .init(startup: max(6, 9 - fast), active: 5, recovery: 19, reach: 1360 + long, damage: 100, push: 220,
                         knockdown: false, hitStop: 6, hitZone: .low, blockStunTicks: 11)
        case .weaponBack:
            if hero == .liu {
                return .init(startup: 7, active: 9, recovery: 16, reach: isBeastForm ? 1360 : 1280,
                             damage: isBeastForm ? 68 : 64, push: 280,
                             knockdown: false, hitStop: 6, hitCount: 2, blockStunTicks: 12)
            }
            if hero == .gale {
                // King of the Legion Spinning Overthrow: unbreakable armor counter-slash!
                return .init(startup: 7, active: 5, recovery: 18, reach: 1320 + long, damage: 112, push: 360,
                             knockdown: false, hitStop: 7, armorStart: 4, armorEnd: 13, blockStunTicks: 12)
            }
            return .init(startup: max(5, 7 - fast), active: 4, recovery: 17, reach: 1280 + long, damage: 100, push: 300,
                         knockdown: false, hitStop: 6, blockStunTicks: 12)
        case .heavy:
            if hero == .liu {
                // Emperor Heavy Lunge (`p_agl_heavy_punch`) / Shadow Beast Claw Slash (`claws_spinning_slash_1`)
                return .init(startup: isBeastForm ? 14 : 16, active: 6, recovery: 24,
                             reach: isBeastForm ? 1580 : 1480, damage: isBeastForm ? 176 : 165, push: 460,
                             knockdown: true, hitStop: 9, armorStart: 6, armorEnd: 19, hitZone: .mid, blockStunTicks: 10)
            }
            if hero == .ember {
                // Monkey King Leaping Extendable Jingu Staff Heavy (`staff_heavy_slash`, long reach lunge!)
                return .init(startup: 16, active: 6, recovery: 24, reach: 1780, damage: 165, push: 480,
                             knockdown: true, hitStop: 9, hitZone: .high, blockStunTicks: 10)
            }
            // King of the Legion Two-Handed Greatsword Heavy (`twohanded_sword_heavy_slash`, unbreakable hyper-armor!)
            return .init(startup: 18, active: 6, recovery: 28, reach: 1560 + long, damage: 165, push: 520,
                         knockdown: true, hitStop: 10, armorStart: 6, armorEnd: 22, hitZone: .high, blockStunTicks: 10)
        case .kick:
            if hero == .liu {
                // Dynasty Emperor snappy 2-hit close martial kick
                return .init(startup: 5, active: 7, recovery: 12, reach: 1050, damage: 40, push: 170,
                             knockdown: false, hitStop: 4, hitCount: 2, blockStunTicks: 11)
            }
            return .init(startup: 5, active: 3, recovery: 12, reach: 1040, damage: 64, push: 200,
                         knockdown: false, hitStop: 4, blockStunTicks: 11)
        case .kickForward:
            if hero == .gale {
                // Legion King Unbreakable armored advancing boot (pushes into Greatsword sweet spot!)
                return .init(startup: 8, active: 5, recovery: 18, reach: 1200, damage: 105, push: 420,
                             knockdown: false, hitStop: 7, armorStart: 4, armorEnd: 15, blockStunTicks: 11)
            }
            if hero == .ember {
                // Monkey King agile 2-hit Dynasty spinning jump kick
                return .init(startup: 7, active: 10, recovery: 17, reach: 1260, damage: 52, push: 320,
                             knockdown: false, hitStop: 5, hitCount: 2, blockStunTicks: 11)
            }
            return .init(startup: 8, active: 5, recovery: 17, reach: 1180, damage: 95, push: 340,
                         knockdown: false, hitStop: 6, blockStunTicks: 11)
        case .kickUp:
            return .init(startup: 7, active: 4, recovery: 16, reach: 1060, damage: 85, push: 240,
                         knockdown: false, hitStop: 6, hitZone: .high, blockStunTicks: 11)
        case .kickDown:
            if hero == .liu {
                // Dynasty 2-hit low ankle sweep
                return .init(startup: 7, active: 8, recovery: 18, reach: 1100, damage: 46, push: 190,
                             knockdown: true, hitStop: 5, hitZone: .low, hitCount: 2, blockStunTicks: 10)
            }
            return .init(startup: 8, active: 4, recovery: 19, reach: 1080, damage: 84, push: 200,
                         knockdown: true, hitStop: 6, hitZone: .low, blockStunTicks: 10)
        case .kickBack:
            // Legion Iron Back-Kick creates exact Greatsword tip spacing; agile heroes create swift disengage
            return .init(startup: 7, active: 4, recovery: 17, reach: 1100, damage: hero == .gale ? 98 : 88,
                         push: hero == .gale ? 580 : 480, knockdown: false, hitStop: 7, blockStunTicks: 11)
        case .throwForward, .throwBack:
            return .init(startup: 6, active: 4, recovery: 18, reach: 1380, damage: 135, push: 600,
                         knockdown: true, hitStop: 9, breaksBlock: true, isThrow: true)
        case .wakeupKick:
            return .init(startup: 7, active: 4, recovery: 13, reach: 1120, damage: 78, push: 380,
                         knockdown: true, hitStop: 6, hitZone: .low, blockStunTicks: 9)
        case .rollForward, .rollBack:
            return .init(startup: 1, active: 0, recovery: 17, reach: 0, damage: 0, push: 0, knockdown: false, hitStop: 0)
        case .dashForward, .dashBack:
            return .init(startup: 1, active: 0, recovery: 13, reach: 0, damage: 0, push: 0, knockdown: false, hitStop: 0)
        case .skill1: return .init(startup: hero == .gale ? 18 : 11, active: 5, recovery: 26, reach: 1200, damage: 135, push: 280, knockdown: false, hitStop: 6)
        case .skill2:
            if hero == .liu && isBeastForm {
                // Shadow Beast Forward+Shadow Rift-Claw Lunge (2-hit advancing shadow tear!)
                return .init(startup: 11, active: 8, recovery: 20, reach: 1920, damage: 108, push: 460,
                             knockdown: true, hitStop: 9, armorStart: 4, armorEnd: 17, isShadow: true,
                             breaksBlock: true, hitCount: 2, blockStunTicks: 14)
            }
            if hero == .gale {
                return .init(startup: 8, active: 5, recovery: 32, reach: 1550, damage: 155, push: 460,
                             knockdown: true, hitStop: 9, armorStart: 4, armorEnd: 13, hitZone: .high, breaksBlock: true, blockStunTicks: 10)
            }
            return .init(startup: 8, active: 5, recovery: 32, reach: 1550, damage: 155, push: 460, knockdown: true, hitStop: 8, blockStunTicks: 10)
        case .inquisitorLightSpin:
            return .init(startup: 6, active: 10, recovery: 16, reach: 1520, damage: 180, push: 480,
                         knockdown: true, hitStop: 9, armorStart: 0, armorEnd: 16, guardMultiplierBps: 50000,
                         breaksBlock: true, blockStunTicks: 12)
        case .inquisitorLightUp:
            return .init(startup: 7, active: 5, recovery: 16, reach: 1480, damage: 130, push: 260,
                         knockdown: false, hitStop: 7, hitZone: .high, breaksBlock: true, launchVelocityY: 145, blockStunTicks: 12)
        case .inquisitorLightForward:
            return .init(startup: 9, active: 7, recovery: 18, reach: 1780, damage: 155, push: 480,
                         knockdown: false, hitStop: 8, breaksBlock: true, blockStunTicks: 12)
        case .inquisitorLightDown:
            return .init(startup: 11, active: 6, recovery: 20, reach: 1620, damage: 165, push: 340,
                         knockdown: true, hitStop: 10, hitZone: .low, breaksBlock: true, blockStunTicks: 12)
        case .midnightRemoval:
            return .init(startup: 12, active: 6, recovery: 22, reach: 2800, damage: DuelMidnightState.removalDamage,
                         push: 560, knockdown: true, hitStop: 12, guardMultiplierBps: 45000,
                         isShadow: true, isCritical: true, breaksBlock: true)
        case .emperorTransform:
            // Emperor -> Shadow Beast transformation explosion (`emperor_transition`)
            return .init(startup: 18, active: 6, recovery: 20, reach: DuelEmperorState.transformBurstRadius,
                         damage: DuelEmperorState.transformBurstDamage, push: 580, knockdown: true, hitStop: 10,
                         armorStart: 0, armorEnd: 24, isShadow: true, breaksBlock: false, chipBps: 3000, blockStunTicks: 14)
        case .emperorBeastShadowJump:
            // Shadow Beast leaping obsidian shockwave (`emperor_shadow_jump_explosion`)
            return .init(startup: 14, active: 8, recovery: 22, reach: 1880,
                         damage: 210, push: 560, knockdown: true, hitStop: 11,
                         armorStart: 4, armorEnd: 20, isShadow: true, breaksBlock: true, blockStunTicks: 14)
        case .legionShadowChain:
            // King of the Legion 3D 28-Link Shadow Chain cast (`shadow_ranged_chain`, 4.35m reach, pulls -1.066m & lifts!)
            return .init(startup: 14, active: 10, recovery: 22, reach: DuelLegionKingState.chainMaxReach,
                         damage: DuelLegionKingState.chainHitDamage, push: 0, knockdown: false, hitStop: 7,
                         stunTicks: 34, isShadow: false, hitZone: .mid, breaksBlock: false,
                         launchVelocityY: DuelLegionKingState.chainLiftVelocityY, chipBps: 2400, blockStunTicks: 12)
        case .legionShadowForward:
            // King of the Legion Sorrowful Prayer advancing shadow greatsword cleave (`shadow_twohanded_sword_forward`)
            return .init(startup: 12, active: 10, recovery: 22, reach: 1920, damage: 215, push: 540,
                         knockdown: true, hitStop: 11, armorStart: 4, armorEnd: 22,
                         isShadow: true, breaksBlock: true, blockStunTicks: 14)
        case .legionShadowDown:
            // King of the Legion Earthsplitter seismic shadow slam (`shadow_twohanded_sword_down`, hits downed foes!)
            return .init(startup: 14, active: 8, recovery: 24, reach: 1960, damage: 230, push: 460,
                         knockdown: true, hitStop: 12, armorStart: 4, armorEnd: 22,
                         isShadow: true, hitZone: .low, breaksBlock: true, blockStunTicks: 14)
        case .monkeyAscensionPlunge:
            // Monkey King Ascension Forward Plunge (`monkey_king_climb_forward_attack`, +2.73m dive!)
            return .init(startup: 12, active: 8, recovery: 20, reach: 1980,
                         damage: DuelMonkeyKingState.plungeDamage, push: 520, knockdown: true, hitStop: 10,
                         hitZone: .high, breaksBlock: false, chipBps: 3000, blockStunTicks: 14)
        case .monkeyHeavenlyPillar:
            // Monkey King Heavenly Pillar Slam (`monkey_king_climb_pillar_attack`, guard-breaking Jingu smash!)
            return .init(startup: 16, active: 8, recovery: 24, reach: 2060,
                         damage: 215, push: 560, knockdown: true, hitStop: 12,
                         armorStart: 6, armorEnd: 22, isShadow: true, hitZone: .high, breaksBlock: true, blockStunTicks: 14)
        case .legionAbyssJudgement:
            // Xu Xiao Phase-2 Ultimate ("军团裁决 · 暗狱锁斩"): chain bind + airborne abyssal dark-lightning execution cleave!
            return .init(startup: 22, active: 12, recovery: 24, reach: 2850,
                         damage: 118, push: 580, knockdown: true, hitStop: 12,
                         armorStart: 0, armorEnd: 34, isShadow: true, isCritical: true,
                         hitZone: .high, breaksBlock: true, hitCount: 3, blockStunTicks: 16)
        case .monkeySkyShatter:
            // Sun Deng Phase-2 Ultimate ("齐天镇狱 · 擎天金箍"): golden-cloud sky vault + giant Jingu Bang meteor slam!
            return .init(startup: 22, active: 12, recovery: 24, reach: 2950,
                         damage: 120, push: 620, knockdown: true, hitStop: 12,
                         armorStart: 0, armorEnd: 34, isShadow: true, isCritical: true,
                         hitZone: .high, breaksBlock: true, hitCount: 3, blockStunTicks: 16)
        case .emperorVoidCataclysm:
            // Liu Quanwei Phase-2 Ultimate ("暗影君威 · 虚空噬灭" — compliant dark-fantasy Shadow Beast): 4-hit abyssal void barrage!
            return .init(startup: 20, active: 16, recovery: 24, reach: 3100,
                         damage: 94, push: 580, knockdown: true, hitStop: 11,
                         armorStart: 0, armorEnd: 34, isShadow: true, isCritical: true,
                         breaksBlock: true, hitCount: 4, blockStunTicks: 16)
        case .ultimate, .shogunFierceReprisal, .shogunDespotism, .shogunShunGokuSatsu:
            return .init(startup: 24, active: 5, recovery: 45, reach: 1050, damage: 0, push: 0, knockdown: false)
        }
    }

    /// True when fighter `side` has the resource & form ready for their Phase-2 Ultimate (stable during attacks so the in-place Shadow button never flickers).
    public func isPhase2UltimateCharged(side i: Int) -> Bool {
        guard ruleset == .shadowArena, case .fighting = phase,
              fighters.indices.contains(i), grapple == nil,
              fighters[i].health > 0 else { return false }
        if let shogun = shogunStates[i] {
            return shogun.canUseShadowAbility &&
                (shogun.shadowPhase == .cataclysm || (shogun.shadowPhase == .shadowForm && shogun.shadowEnergy >= 60))
        }
        switch arenaKitStates[i] {
        case .legionKing(let lk):
            return lk.canCastShadowAbility
        case .monkeyKing(let mk):
            return mk.canCastHeavenlyPillar && !mk.isPerchedOnPillar
        case .emperor(let emp):
            return emp.isBeastForm && emp.canCastBeastShadow
        default:
            return false
        }
    }

    /// True when fighter `side` can unleash their Shadow Fight 4-style Phase-2 Ultimate via Neutral Shadow or `Up + Shadow`.
    public func canCastPhase2Ultimate(side i: Int) -> Bool {
        guard isPhase2UltimateCharged(side: i) else { return false }
        let f = fighters[i]
        return f.y == 0 && f.velocityY == 0 &&
            f.stun == 0 && f.knockdown == 0 && f.frozenTicks == 0 && f.attack == nil
    }

    /// A replay needs only the original configuration, seed and this input stream.
    /// Passing opponent input is useful for deterministic local tests and future replay tools.
    public mutating func step(_ player: Input, opponent: Input? = nil) {
        if case .matchOver = phase { return }
        if var fight = weaponFight {
            fight.step(player, opponent: opponent); weaponFight = fight
            fighters = fight.fighters; phase = fight.phase; frame = fight.frame
            remainingTicks = fight.remainingTicks; wins = fight.wins; hitStop = fight.hitStop
            events = fight.events; landedHits = fight.landedHits; damageDealt = fight.damageDealt
            projectiles = []; grapple = nil
            return
        }
        // Invalid equipped resources cannot silently turn into the common
        // laboratory moveset. The native session presents its resource error.
        if weaponModeRequested { events.removeAll(keepingCapacity: true); return }
        events.removeAll(keepingCapacity: true)
        advance(player, opponent: opponent)
    }
    private mutating func advance(_ player: Input, opponent: Input?) {
        frame += 1
        if case .roundBreak(let winner, let remaining) = phase {
            if ruleset == .shadowArena {
                // Keep KO slow-mo cinematic physically alive: let airborne losers fall naturally,
                // slides decelerate smoothly, and winner's finishing swing complete its follow-through!
                for i in 0..<2 {
                    if fighters[i].y > 0 || fighters[i].velocityY != 0 {
                        fighters[i].y = max(0, fighters[i].y + fighters[i].velocityY)
                        fighters[i].velocityY -= Self.gravity
                        if fighters[i].y == 0 {
                            fighters[i].velocityY = 0
                            if fighters[i].health <= 0 { fighters[i].knockdown = max(fighters[i].knockdown, 54) }
                        }
                    }
                    if fighters[i].velocityX != 0 {
                        fighters[i].x = min(Self.rightWall, max(Self.leftWall, fighters[i].x + fighters[i].velocityX))
                        let friction = fighters[i].y > 0 ? 8 : 26
                        if abs(fighters[i].velocityX) <= friction { fighters[i].velocityX = 0 }
                        else { fighters[i].velocityX += (fighters[i].velocityX > 0 ? -friction : friction) }
                    }
                    if var atk = fighters[i].attack {
                        atk.age += 1
                        let d = moveData(forFighter: i, move: atk.move, chargeTicks: atk.chargeTicks)
                        fighters[i].attack = atk.age >= d.duration ? nil : atk
                    }
                    fighters[i].flash = max(0, fighters[i].flash - 1)
                }
            }
            if remaining <= 1 { resetRound() }
            else { phase = .roundBreak(winner: winner, remaining: remaining - 1) }
            return
        }
        if grapple != nil {
            // Both fighters are occupied. Discard taps instead of replaying them
            // after release; the round timer is held during this fixed cinematic.
            clearAllBufferedInputs(); botHeld = .neutral
            advanceGrapple(); resolveRound(); return
        }
        func bufferInput(_ inp: Input, for side: Int) {
            if !inp.taps.isEmpty {
                buffered[side].formUnion(inp.taps)
                bufferedTicks[side] = Self.inputBufferTicks
            }
            if let cmd = inp.weaponCommand {
                bufferedCommands[side] = cmd
                bufferedCommandTicks[side] = Self.inputBufferTicks
                bufferedCommandVerticals[side] = Self.packBufferDirections(
                    vertical: inp.vertical, move: inp.move, dash: 0
                )
            } else if ruleset == .shadowArena && (inp.dashDirection != 0 || (inp.vertical < 0 && inp.move != 0)) && bufferedCommands[side] == nil {
                bufferedCommandTicks[side] = Self.inputBufferTicks
                bufferedCommandVerticals[side] = Self.packBufferDirections(
                    vertical: inp.vertical, move: inp.move, dash: inp.dashDirection
                )
            }
        }
        bufferInput(player, for: 0)
        if let explicitOpponent = opponent {
            bufferInput(explicitOpponent, for: 1)
        }
        if hitStop > 0 { hitStop -= 1; return }
        let other: Input
        if let explicitOpponent = opponent {
            other = explicitOpponent
        } else {
            other = mode == .versus ? botInput() : (mode == .practice ? practiceDummyInput() : .neutral)
            bufferInput(other, for: 1)
        }
        let inputs = [player, other]
        if mode == .versus { remainingTicks -= 1 }
        for i in 0..<2 {
            var effectiveInput = inputs[i]
            if bufferedCommandTicks[i] > 0 && bufferedCommandVerticals[i] != 0 {
                let unpacked = Self.unpackBufferDirections(bufferedCommandVerticals[i])
                if effectiveInput.weaponCommand == nil, bufferedCommands[i] != nil {
                    if effectiveInput.vertical == 0 { effectiveInput.vertical = unpacked.vertical }
                    if effectiveInput.move == 0 { effectiveInput.move = unpacked.move }
                } else if effectiveInput.weaponCommand == nil && bufferedCommands[i] == nil {
                    if effectiveInput.dashDirection == 0 && unpacked.dash != 0 {
                        effectiveInput.dashDirection = unpacked.dash
                    } else if effectiveInput.vertical == 0 && effectiveInput.move == 0 &&
                                unpacked.vertical < 0 && unpacked.move != 0 {
                        effectiveInput.vertical = unpacked.vertical
                        effectiveInput.move = unpacked.move
                    }
                }
            }
            let attackBefore = fighters[i].attack
            let stunBefore = fighters[i].stun
            let knockdownBefore = fighters[i].knockdown
            let frozenBefore = fighters[i].frozenTicks
            let yBefore = fighters[i].y
            let velYBefore = fighters[i].velocityY
            let chargeBefore = shogunStates[i]?.heavyChargeTicks ?? 0
            let companionBefore = shogunStates[i]?.companionPhase
            let monkeyPerchBefore = monkeyKingState(i)?.isPerchedOnPillar ?? false
            let owlBefore = nonnaState(i)?.owlPhase
            let blinkBefore = midnightState(i)?.blinkStanceTicks ?? 0
            let legionReviveBefore = legionKingState(i)?.reviveAnimTicks ?? 0
            let wasBusy = attackBefore != nil || stunBefore > 0 || knockdownBefore > 0 ||
                frozenBefore > 0 || yBefore > 0 || legionReviveBefore > 0

            updateFighter(i, input: effectiveInput, taps: buffered[i], command: bufferedCommands[i])

            if ruleset == .shadowArena {
                let attackAfter = fighters[i].attack
                let startedNewAttack = (attackAfter != nil && attackBefore == nil) ||
                    (attackAfter?.move != attackBefore?.move) ||
                    (attackAfter != nil && attackBefore != nil && (attackAfter?.age ?? 1) < (attackBefore?.age ?? 0))
                if i == 0 && startedNewAttack, let committed = attackAfter?.move, !committed.isRoll && !committed.isDash {
                    recordPlayerMoveHabit(committed)
                }
                let queuedCombo = attackAfter?.comboQueued == true && attackBefore?.comboQueued != true
                let jumped = fighters[i].velocityY > 0 && velYBefore == 0
                let startedCharge = (shogunStates[i]?.heavyChargeTicks ?? 0) > 0 && chargeBefore == 0
                let triggeredCompanion = shogunStates[i]?.companionPhase != companionBefore
                let toggledPerch = (monkeyKingState(i)?.isPerchedOnPillar ?? false) != monkeyPerchBefore
                let triggeredOwl = nonnaState(i)?.owlPhase != owlBefore
                let triggeredBlink = (midnightState(i)?.blinkStanceTicks ?? 0) > blinkBefore
                let consumed = startedNewAttack || queuedCombo || jumped || startedCharge ||
                    triggeredCompanion || toggledPerch || triggeredOwl || triggeredBlink

                if consumed || !wasBusy {
                    buffered[i] = []
                    bufferedTicks[i] = 0
                    bufferedCommands[i] = nil
                    bufferedCommandTicks[i] = 0
                    bufferedCommandVerticals[i] = 0
                } else {
                    if bufferedTicks[i] > 0 {
                        bufferedTicks[i] -= 1
                        if bufferedTicks[i] == 0 { buffered[i] = [] }
                    } else {
                        buffered[i] = []
                    }
                    if bufferedCommandTicks[i] > 0 {
                        bufferedCommandTicks[i] -= 1
                        if bufferedCommandTicks[i] == 0 {
                            bufferedCommands[i] = nil
                            bufferedCommandVerticals[i] = 0
                        }
                    } else {
                        bufferedCommands[i] = nil
                        bufferedCommandVerticals[i] = 0
                    }
                }
            } else {
                buffered[i] = []
                bufferedTicks[i] = 0
                bufferedCommands[i] = nil
                bufferedCommandTicks[i] = 0
                bufferedCommandVerticals[i] = 0
            }
        }
        advanceWuYongImpale()
        advanceShadowArenaThrow(inputs: inputs)
        advanceLegionChainSlam()
        separateBodies()
        // Collect all contacts before applying any: simultaneous active attacks can trade or Blade Clash!
        var contacts: [(attacker: Int, move: Move, data: MoveData, direction: Int, isCompanion: Bool,
                        hitZone: HitZone, contactX: Int?, contactY: Int?)] = []
        var grabs: [Int] = []
        // Blade Clash ("拼刀!"): simultaneous active non-shadow melee weapon arcs colliding mid-air cancel both strikes with sparks & recoil!
        // Respect SF4 move hierarchy: Shadow Ultimates, Transforms, Unblockables, Active Hyper-Armor & Cataclysm CANNOT be cancelled by light jabs!
        if ruleset == .shadowArena,
           let atk0 = fighters[0].attack, let atk1 = fighters[1].attack,
           !atk0.move.isRoll, !atk0.move.isDash, !atk0.move.isKick,
           !atk1.move.isRoll, !atk1.move.isDash, !atk1.move.isKick {
            let d0 = moveData(forFighter: 0, move: atk0.move, chargeTicks: atk0.chargeTicks)
            let d1 = moveData(forFighter: 1, move: atk1.move, chargeTicks: atk1.chargeTicks)
            let arm0 = (d0.armorStart >= 0 && atk0.age >= d0.armorStart && atk0.age < d0.armorEnd) ||
                (fighters[0].hero == .gale && atk0.move == .heavy && talent(for: 0).tier1 == .right && atk0.age >= 5 && atk0.age < d0.startup + d0.active)
            let arm1 = (d1.armorStart >= 0 && atk1.age >= d1.armorStart && atk1.age < d1.armorEnd) ||
                (fighters[1].hero == .gale && atk1.move == .heavy && talent(for: 1).tier1 == .right && atk1.age >= 5 && atk1.age < d1.startup + d1.active)
            let clashable0 = !d0.isThrow && !d0.isShadow && !d0.breaksBlock && !arm0 &&
                shogunStates[0]?.isCataclysm != true &&
                atk0.move != .emperorTransform && atk0.move != .legionShadowChain && atk0.move != .monkeyHeavenlyPillar
            let clashable1 = !d1.isThrow && !d1.isShadow && !d1.breaksBlock && !arm1 &&
                shogunStates[1]?.isCataclysm != true &&
                atk1.move != .emperorTransform && atk1.move != .legionShadowChain && atk1.move != .monkeyHeavenlyPillar
            let act0 = clashable0 && atk0.age >= d0.startup && atk0.age < d0.startup + d0.active && atk0.hitsLanded < d0.hitCount
            let act1 = clashable1 && atk1.age >= d1.startup && atk1.age < d1.startup + d1.active && atk1.hitsLanded < d1.hitCount
            if act0 && act1,
               let clash = DuelShadowArenaCollision.evaluateBladeClash(
                first: fighters[0], firstMove: atk0.move, firstCharge: atk0.chargeTicks,
                firstAge: atk0.age - d0.startup, firstActive: d0.active,
                firstIsBeast: emperorState(0)?.isBeastForm == true,
                second: fighters[1], secondMove: atk1.move, secondCharge: atk1.chargeTicks,
                secondAge: atk1.age - d1.startup, secondActive: d1.active,
                secondIsBeast: emperorState(1)?.isBeastForm == true
               ) {
                for idx in 0..<2 {
                    fighters[idx].attack = nil
                    fighters[idx].stun = 10
                    fighters[idx].velocityX = -fighters[idx].facing * 95
                    fighters[idx].flash = 6
                }
                hitStop = max(hitStop, 10)
                events.append(.bladeClash(x: clash.pointX, y: clash.pointY))
            }
        }
        for i in 0..<2 {
            guard var attack = fighters[i].attack else { continue }
            let data = moveData(forFighter: i, move: attack.move, chargeTicks: attack.chargeTicks)
            // Despotism telekinetic pull draws a mid/close opponent toward the planted Odachi.
            if fighters[i].hero == .wuYong && attack.move == .shogunDespotism && attack.age == 5 {
                let defender = 1 - i
                let dist = (fighters[defender].x - fighters[i].x) * fighters[i].facing
                if dist > 760 && dist <= data.reach && fighters[defender].knockdown == 0 && fighters[defender].invulnerable == 0 {
                    let pull = min(dist - 760, 480)
                    fighters[defender].x = min(Self.rightWall, max(Self.leftWall, fighters[defender].x - fighters[i].facing * pull))
                    separateBodies()
                }
            }
            // Midnight Removal: turn transparent & teleport onto the opponent right before the execute slash!
            if fighters[i].hero == .ember && attack.move == .midnightRemoval && attack.age == 9 {
                let defender = 1 - i
                let desiredX = fighters[defender].x - fighters[i].facing * 680
                fighters[i].x = min(Self.rightWall, max(Self.leftWall, desiredX))
                fighters[i].invulnerable = max(fighters[i].invulnerable, 10)
                separateBodies()
            }
            // Emperor Transformation: trigger permanent Human -> Shadow Beast swap at burst onset!
            if attack.move == .emperorTransform && attack.age == data.startup {
                if case .emperor(var emp) = arenaKitStates[i], !emp.isBeastForm {
                    emp.completeTransformation()
                    arenaKitStates[i] = .emperor(emp)
                    fighters[i].energy = 0
                    fighters[i].invulnerable = max(fighters[i].invulnerable, 14)
                    events.append(.emperorTransformed(fighter: i, damage: scaledDamage(DuelEmperorState.transformBurstDamage)))
                }
            }
            // Legion King 18-Link Shadow Chain: sync live 3D chain lifetime directly to active hitbox duration!
            if attack.move == .legionShadowChain && attack.age == data.startup {
                if case .legionKing(var lk) = arenaKitStates[i] {
                    lk.chainActiveTicks = data.active + 4
                    lk.chainSnagged = false
                    lk.chainTargetX = min(Self.rightWall, max(Self.leftWall, fighters[i].x + fighters[i].facing * DuelLegionKingState.chainMaxReach))
                    arenaKitStates[i] = .legionKing(lk)
                }
            }
            // Phase-2 Ultimate 1 — Wu Yong "瞬狱杀 · 极影穿身": phantom dash straight THROUGH enemy body to emerge behind their back!
            if attack.move == .shogunShunGokuSatsu {
                let defender = 1 - i
                let dashDir = attack.chargeTicks != 0 ? (attack.chargeTicks > 0 ? 1 : -1) : fighters[i].facing
                if attack.age >= 10 && attack.age <= 21 {
                    let rawBehind = fighters[defender].x + dashDir * 1160
                    let clampedBehind = min(Self.rightWall - 220, max(Self.leftWall + 220, rawBehind))
                    // If opponent is pinned at wall, nudge them slightly inward so Wu Yong still passes cleanly behind their back!
                    if (clampedBehind - fighters[defender].x) * dashDir < 620 && attack.age == 17 && fighters[defender].invulnerable == 0 {
                        fighters[defender].x = min(Self.rightWall - 920, max(Self.leftWall + 920, fighters[defender].x - dashDir * 680))
                    }
                    let targetBehind = min(Self.rightWall - 200, max(Self.leftWall + 200, fighters[defender].x + dashDir * 1140))
                    let rem = max(1, 22 - attack.age)
                    let delta = targetBehind - fighters[i].x
                    let stepX = max(-520, min(520, delta / rem))
                    fighters[i].x = min(Self.rightWall - 180, max(Self.leftWall + 180, fighters[i].x + stepX))
                    fighters[i].velocityX = 0
                    if attack.age == 16 && abs(fighters[i].x - fighters[defender].x) <= 2200 && fighters[defender].invulnerable == 0 {
                        fighters[defender].frozenTicks = max(fighters[defender].frozenTicks, 24)
                        fighters[defender].velocityX = 0
                    }
                    if attack.age == 21 {
                        fighters[i].x = targetBehind
                        fighters[i].facing = fighters[defender].x >= fighters[i].x ? 1 : -1
                    }
                }
            }
            // Phase-2 Ultimate 2 — Xu Xiao "军团裁决 · 暗狱锁斩": spectral chain snare + leaping dark-lightning execution!
            if attack.move == .legionAbyssJudgement {
                let defender = 1 - i
                if attack.age == 4 {
                    let dist = abs(fighters[defender].x - fighters[i].x)
                    if case .legionKing(var lk) = arenaKitStates[i] {
                        lk.chainActiveTicks = 24
                        lk.chainSnagged = dist <= 3200
                        lk.chainTargetX = fighters[defender].x
                        arenaKitStates[i] = .legionKing(lk)
                    }
                    if dist <= 3200 && fighters[defender].invulnerable == 0 {
                        fighters[defender].frozenTicks = max(fighters[defender].frozenTicks, 18)
                        fighters[defender].velocityX = 0
                        let signed = (fighters[defender].x - fighters[i].x) * fighters[i].facing
                        if signed > 1050 {
                            let pull = min(signed - 950, 720)
                            fighters[defender].x = min(Self.rightWall, max(Self.leftWall, fighters[defender].x - fighters[i].facing * pull))
                        }
                    }
                } else if attack.age == 10 {
                    fighters[i].y = max(fighters[i].y, 160)
                    fighters[i].velocityY = 230
                } else if attack.age > 10 && attack.age < 21 {
                    let targetX = min(Self.rightWall - 200, max(Self.leftWall + 200, fighters[defender].x - fighters[i].facing * 920))
                    let delta = targetX - fighters[i].x
                    fighters[i].x = min(Self.rightWall, max(Self.leftWall, fighters[i].x + max(-150, min(150, delta / max(1, 21 - attack.age)))))
                } else if attack.age == 21 {
                    fighters[i].y = 0
                    fighters[i].velocityY = 0
                }
            }
            // Phase-2 Ultimate 3 — Sun Deng "齐天镇狱 · 擎天金箍": golden-cloud sky vault + colossal Jingu meteor slam!
            if attack.move == .monkeySkyShatter {
                let defender = 1 - i
                if attack.age == 3 {
                    fighters[i].y = max(fighters[i].y, 260)
                    fighters[i].velocityY = 265
                } else if attack.age > 3 && attack.age <= 18 {
                    let targetX = min(Self.rightWall - 220, max(Self.leftWall + 220, fighters[defender].x - fighters[i].facing * 860))
                    let delta = targetX - fighters[i].x
                    fighters[i].x = min(Self.rightWall, max(Self.leftWall, fighters[i].x + max(-165, min(165, delta / max(1, 19 - attack.age)))))
                    if attack.age >= 11 && attack.age <= 15 {
                        // Apex hover on golden cloud before colossal plunge
                        fighters[i].velocityY = max(fighters[i].velocityY, 12)
                    }
                } else if attack.age == 19 {
                    fighters[i].velocityY = -380
                } else if attack.age == 21 {
                    fighters[i].y = 0
                    fighters[i].velocityY = 0
                    if case .monkeyKing(var mk) = arenaKitStates[i] {
                        mk.pillarX = fighters[i].x + fighters[i].facing * 420
                        mk.pillarShowTicks = 44
                        arenaKitStates[i] = .monkeyKing(mk)
                    }
                }
            }
            // Phase-2 Ultimate 4 — Liu Quanwei "暗影君威 · 虚空噬灭" (compliant dark-fantasy Shadow Beast overdrive):
            if attack.move == .emperorVoidCataclysm {
                let defender = 1 - i
                if attack.age >= 10 && attack.age <= 19 {
                    let targetX = min(Self.rightWall - 220, max(Self.leftWall + 220, fighters[defender].x - fighters[i].facing * 660))
                    let delta = targetX - fighters[i].x
                    fighters[i].x = min(Self.rightWall, max(Self.leftWall, fighters[i].x + max(-220, min(220, delta / max(1, 20 - attack.age)))))
                }
            }
            let active = attack.age >= data.startup && attack.age < data.startup + data.active
            if attack.move == .ultimate {
                if active && !attack.connected && canGrapple(i) { grabs.append(i) }
            } else if fighters[i].hero == .gale && attack.move == .skill1 {
                if active && !attack.spawned {
                    if ruleset == .shadowArena, case .inquisitor(var inq) = arenaKitStates[i] {
                        // Authentic SF4 Grand Inquisitor Salvation: targeted fixed-range sky pillar (NOT slow fireball!)
                        let foeX = fighters[1 - i].x
                        let minX = fighters[i].x + fighters[i].facing * 900
                        let maxX = fighters[i].x + fighters[i].facing * 3600
                        let lo = min(minX, maxX), hi = max(minX, maxX)
                        let clampedTarget = min(Self.rightWall - 200, max(Self.leftWall + 200, min(hi, max(lo, foeX))))
                        inq.salvationCastTicks = DuelInquisitorState.salvationTelegraphTicks
                        inq.salvationCastX = clampedTarget
                        arenaKitStates[i] = .inquisitor(inq)
                    } else {
                        nextProjectile += 1
                        projectiles.append(.init(id: nextProjectile, owner: i, x: fighters[i].x + fighters[i].facing * 650,
                                                 direction: fighters[i].facing, lifetime: 65, kind: .salvationPillar))
                    }
                    attack.spawned = true
                }
            } else if ruleset == .shadowArena && fighters[i].hero == .liu && attack.move == .skill1,
                      case .emperor = arenaKitStates[i] {
                if active && !attack.spawned {
                    nextProjectile += 1
                    projectiles.append(.init(id: nextProjectile, owner: i, x: fighters[i].x + fighters[i].facing * 480,
                                             direction: fighters[i].facing, lifetime: 46, kind: .emperorShadowDart))
                    if talent(for: i).tier1 == .right {
                        // Mechanism Talent — 疾影双镖: Twin Rapid Shadow Dart Volley (staggered spacing)!
                        nextProjectile += 1
                        projectiles.append(.init(id: nextProjectile, owner: i, x: fighters[i].x + fighters[i].facing * 160,
                                                 direction: fighters[i].facing, lifetime: 48, kind: .emperorShadowDart))
                    }
                    attack.spawned = true
                }
            } else if ruleset == .shadowArena && fighters[i].hero == .ember && attack.move == .skill1,
                      case .midnight = arenaKitStates[i] {
                if active && !attack.spawned {
                    nextProjectile += 1
                    projectiles.append(.init(id: nextProjectile, owner: i, x: fighters[i].x + fighters[i].facing * 420,
                                             direction: fighters[i].facing, lifetime: 44, kind: .shadowKunai))
                    attack.spawned = true
                }
            } else if active {
                // True multi-hit active windows: distribute `hitCount` evenly across `data.active` frames!
                // Advance `hitsLanded = expectedHitIndex + 1` on contact so a whiffed Hit 1 never machine-guns Hits 1..3 on consecutive ticks!
                let hitCount = (ruleset == .shadowArena) ? data.hitCount : 1
                let hitSlice = max(1, data.active / max(1, hitCount))
                let activeAge = attack.age - data.startup
                let expectedHitIndex = min(hitCount - 1, activeAge / hitSlice)
                let canLandNextHit = attack.hitsLanded <= expectedHitIndex && attack.hitsLanded < hitCount
                if canLandNextHit {
                    if ruleset == .shadowArena {
                        let defender = fighters[1 - i]
                        let isJuggleable = defender.y > 0 && defender.juggleHits < 2 && defender.invulnerable == 0
                        let isGroundSlamOTGMove = attack.move == .inquisitorLightDown || attack.move == .legionShadowDown ||
                            attack.move == .monkeyHeavenlyPillar || attack.move == .emperorBeastShadowJump ||
                            attack.move.isPhase2Ultimate
                        let hitsDowned = isGroundSlamOTGMove &&
                            defender.knockdown > 0 && defender.y == 0 && defender.invulnerable == 0
                        let canStrike = (defender.knockdown == 0 && defender.invulnerable == 0) || isJuggleable || hitsDowned
                        let visualReachMM = Int((DuelShadowArenaCollision.weaponLengthMeters(
                            for: fighters[i].hero, isBeastForm: emperorState(i)?.isBeastForm == true
                        ) * 1000.0).rounded()) + 550
                        let effectiveLegacyReach = max(data.reach, visualReachMM)
                        if data.isThrow {
                            let dist = (defender.x - fighters[i].x) * fighters[i].facing
                            if defender.knockdown == 0 && defender.invulnerable == 0 && defender.y == 0 && dist >= -120 && dist <= data.reach {
                                // SF4 Throw Tech (拆投): generous 7-frame clash window cancels both throws symmetrically!
                                if let defAtk = defender.attack,
                                   (defAtk.move == .throwForward || defAtk.move == .throwBack),
                                   defAtk.age <= data.startup + 5 {
                                    fighters[i].attack = nil
                                    fighters[1 - i].attack = nil
                                    fighters[i].velocityX = -fighters[i].facing * 92
                                    fighters[1 - i].velocityX = -fighters[1 - i].facing * 92
                                    hitStop = max(hitStop, 8)
                                    events.append(.bladeClash(x: (fighters[i].x + defender.x) / 2, y: 1120))
                                    continue
                                }
                                contacts.append((i, attack.move, data, fighters[i].facing, false,
                                                 .mid, (fighters[i].x + defender.x) / 2, 1080))
                                attack.connected = true
                                attack.hitsLanded = expectedHitIndex + 1
                            }
                        } else if hitsDowned && abs(defender.x - fighters[i].x) <= effectiveLegacyReach {
                            contacts.append((i, attack.move, data, fighters[i].facing, false,
                                             .low, defender.x, 320))
                            attack.connected = true
                            attack.hitsLanded = expectedHitIndex + 1
                        } else if canStrike, monkeyKingState(1 - i)?.isPerchedOnPillar == true {
                            let signedDist = (defender.x - fighters[i].x) * fighters[i].facing
                            if signedDist >= -120 && signedDist <= effectiveLegacyReach {
                                let isAntiAir = data.hitZone == .high || fighters[i].y >= 400 || data.isShadow ||
                                    attack.move == .legionShadowChain || attack.move == .weaponUp || attack.move == .kickUp
                                contacts.append((i, attack.move, data, fighters[i].facing, false,
                                                 isAntiAir ? .high : .low,
                                                 defender.x, isAntiAir ? defender.y + 420 : 720))
                                attack.connected = true
                                // Grounded non-anti-air strikes award at most ONE perch evade per attack (no multi-hit farming!).
                                attack.hitsLanded = isAntiAir ? (expectedHitIndex + 1) : hitCount
                            }
                        } else if canStrike, let hit = DuelShadowArenaCollision.evaluateSweep(
                            attacker: fighters[i], defender: defender,
                            move: attack.move, chargeTicks: attack.chargeTicks,
                            activeAge: activeAge, activeDuration: data.active,
                            isBeastForm: emperorState(i)?.isBeastForm == true
                        ) {
                            let isAirOverhead = (fighters[i].y > 0 || attack.spawned) &&
                                (attack.move == .weaponDown || attack.move == .kickUp)
                            let resolvedZone: HitZone = isAirOverhead ? .high :
                                ((data.hitZone == .low) ? .low : hit.zone)
                            contacts.append((i, attack.move, data, fighters[i].facing, false,
                                             resolvedZone, hit.pointX, hit.pointY))
                            attack.connected = true
                            attack.hitsLanded = expectedHitIndex + 1
                        } else if !canStrike && defender.knockdown == 0 && defender.invulnerable > 0 && defender.evadeWindowTicks > 0,
                                  DuelShadowArenaCollision.evaluateSweep(
                                    attacker: fighters[i], defender: defender,
                                    move: attack.move, chargeTicks: attack.chargeTicks,
                                    activeAge: activeAge, activeDuration: data.active,
                                    isBeastForm: emperorState(i)?.isBeastForm == true
                                  ) != nil {
                            // Perfect Evade ("极限闪避!"): phased through enemy blade during opening evade window!
                            let defIdx = 1 - i
                            fighters[defIdx].evadeWindowTicks = 0
                            fighters[defIdx].guardMeter = min(1000, fighters[defIdx].guardMeter + 140)
                            fighters[defIdx].flash = 8
                            awardArenaEnergy(to: defIdx, amount: 14)
                            events.append(.perfectEvade(defender: defIdx, attacker: i))
                        }
                    } else if canHit(i, reach: data.reach) {
                        contacts.append((i, attack.move, data, fighters[i].facing, false, data.hitZone, nil, nil))
                        attack.connected = true
                        attack.hitsLanded = expectedHitIndex + 1
                    }
                }
            }
            fighters[i].attack = attack
        }
        // Check Shogun asynchronous companion active strikes (synced to actual forward Odachi sweep frames!).
        for i in 0..<2 {
            guard var shogun = shogunStates[i], shogun.companionPhase == .strike, !shogun.companionHitApplied else { continue }
            if ruleset == .shadowArena && (shogun.companionTimer < 3 || shogun.companionTimer > 10) { continue }
            let target = fighters[1 - i]
            let distance = (target.x - shogun.companionX) * shogun.companionFacing
            let strikeReach = ruleset == .shadowArena ? 2050 : DuelShogunState.companionStrikeReach
            if distance >= -220 && distance <= strikeReach &&
                target.y < 1100 && target.knockdown == 0 && target.invulnerable == 0 {
                shogun.companionHitApplied = true
                shogunStates[i] = shogun
                contacts.append((i, .skill2, moveData(.skill2, hero: .wuYong), shogun.companionFacing, true,
                                 .mid, target.x, target.y + 1120))
            }
        }
        // Advance Nonna autonomous Spirit Wolf & Fire Grip Spirit Owl, and Inquisitor Salvation Cast / Stigmata / Light's Will echo.
        advanceArenaEntities()
        for index in projectiles.indices.reversed() {
            let speed: Int = {
                switch projectiles[index].kind {
                case .shadowKunai: return 210
                case .emperorShadowDart: return 205
                case .salvationPillar: return 135
                }
            }()
            projectiles[index].x += projectiles[index].direction * speed
            projectiles[index].lifetime -= 1
            let p = projectiles[index], defIdx = 1 - p.owner, target = fighters[defIdx]
            let hitRadius = p.kind == .salvationPillar ? 440 : 380
            // Mechanism Talent — 孙登·如意反震 (Tier 1 Right): Back+Weapon Staff Spin reflects enemy projectiles!
            if ruleset == .shadowArena && target.hero == .ember && talent(for: defIdx).tier1 == .right,
               let defAtk = target.attack, defAtk.move == .weaponBack, defAtk.age >= 2 && defAtk.age <= 24,
               abs(p.x - target.x) < hitRadius + 240 && target.knockdown == 0 {
                projectiles[index].owner = defIdx
                projectiles[index].direction = -p.direction
                projectiles[index].x = target.x + (-p.direction) * (hitRadius + 120)
                projectiles[index].lifetime = max(42, p.lifetime)
                fighters[defIdx].flash = 8
                awardArenaEnergy(to: defIdx, amount: 12)
                hitStop = max(hitStop, 6)
                events.append(.bladeClash(x: p.x, y: target.y + 1180))
                continue
            }
            let duckingUnderProjectile = ruleset == .shadowArena &&
                (p.kind == .emperorShadowDart || p.kind == .shadowKunai) &&
                (target.isCrouching || target.attack?.move == .weaponDown || target.attack?.move == .kickDown)
            if duckingUnderProjectile && abs(p.x - target.x) < hitRadius && target.y < 1100 && target.knockdown == 0 {
                if fighters[defIdx].evadeCooldownTicks == 0 {
                    fighters[defIdx].evadeCooldownTicks = 24
                    fighters[defIdx].guardMeter = min(1000, fighters[defIdx].guardMeter + 120)
                    fighters[defIdx].flash = 6
                    awardArenaEnergy(to: defIdx, amount: 10)
                    events.append(.perfectEvade(defender: defIdx, attacker: p.owner))
                }
            } else if abs(p.x - target.x) < hitRadius && target.y < 1100 && target.knockdown == 0 && target.invulnerable == 0 {
                if p.kind == .shadowKunai {
                    let kunaiData = MoveData(startup: 0, active: 1, recovery: 0, reach: 360,
                                             damage: DuelMidnightState.kunaiDamage, push: 220, knockdown: false,
                                             hitStop: 5, stunTicks: 14)
                    contacts.append((p.owner, .skill1, kunaiData, p.direction, false, .mid, p.x, target.y + 1220))
                } else if p.kind == .emperorShadowDart {
                    let dartData = MoveData(startup: 0, active: 1, recovery: 0, reach: 380,
                                            damage: DuelEmperorState.rangedBurstDamage, push: 260, knockdown: false,
                                            hitStop: 5, stunTicks: 16)
                    contacts.append((p.owner, .skill1, dartData, p.direction, false, .mid, p.x, target.y + 1180))
                } else {
                    contacts.append((p.owner, .skill1, moveData(.skill1, hero: .gale), p.direction, false,
                                     .mid, p.x, target.y + 1150))
                    if ruleset == .shadowArena, case .inquisitor(var inq) = arenaKitStates[p.owner] {
                        inq.rangedCooldown = inq.rangedCooldown / 2
                        inq.salvationEchoTicks = DuelInquisitorState.salvationEchoDelayTicks
                        inq.salvationEchoX = p.x
                        arenaKitStates[p.owner] = .inquisitor(inq)
                    }
                }
                projectiles.remove(at: index)
            } else if ruleset == .shadowArena && abs(p.x - target.x) < hitRadius && target.y < 1100 &&
                      target.knockdown == 0 && target.invulnerable > 0 && target.evadeWindowTicks > 0 {
                fighters[defIdx].evadeWindowTicks = 0
                fighters[defIdx].guardMeter = min(1000, fighters[defIdx].guardMeter + 140)
                fighters[defIdx].flash = 8
                awardArenaEnergy(to: defIdx, amount: 14)
                events.append(.perfectEvade(defender: defIdx, attacker: p.owner))
            } else if p.lifetime <= 0 || p.x < 0 || p.x > 10000 {
                if ruleset == .shadowArena && p.kind == .salvationPillar && p.lifetime <= 0,
                   case .inquisitor(var inq) = arenaKitStates[p.owner] {
                    inq.salvationEchoTicks = DuelInquisitorState.salvationEchoDelayTicks
                    inq.salvationEchoX = min(Self.rightWall, max(Self.leftWall, p.x))
                    arenaKitStates[p.owner] = .inquisitor(inq)
                }
                projectiles.remove(at: index)
            }
        }
        for contact in contacts {
            applyHit(from: contact.attacker, move: contact.move, data: contact.data,
                     direction: contact.direction, isCompanion: contact.isCompanion,
                     hitZone: contact.hitZone, contactX: contact.contactX, contactY: contact.contactY)
        }
        // A strike on the same tick interrupts a grab. Mirrored simultaneous
        // grabs break apart symmetrically rather than favoring array index zero.
        grabs = grabs.filter { fighters[$0].attack?.move == .ultimate && canGrapple($0) }
        if grabs.count == 2 {
            for i in 0..<2 { fighters[i].attack = nil; fighters[i].stun = 18 }
            events.append(.grappleClash); hitStop = 4
        } else if let attacker = grabs.first {
            beginGrapple(attacker)
            resolveRound(); return
        }
        for i in 0..<2 {
            if var attack = fighters[i].attack {
                attack.age += 1
                let data = moveData(forFighter: i, move: attack.move, chargeTicks: attack.chargeTicks)
                // True SF4 combo chain: ONLY connected strikes chain into cross/finisher (no mindless air-whiff mashing!),
                // with crisp +3f cancel on clean unblocked hit and +8f follow-through on block so blockstrings stay fair!
                let canChainNext = attack.connected
                let cleanHitChain = attack.connected && !fighters[1 - i].guarding
                let chainFollowThrough = cleanHitChain ? 3 : 8
                let holdingImpale = ruleset == .shadowArena && fighters[i].hero == .wuYong &&
                    attack.spawned && fighters[1 - i].isImpaled &&
                    (attack.move == .weaponForward || attack.move == .shogunFierceReprisal)
                let holdingThrow = ruleset == .shadowArena && attack.spawned && fighters[1 - i].isBeingThrown &&
                    (attack.move == .throwForward || attack.move == .throwBack)
                let holdingChainSlam = ruleset == .shadowArena && fighters[i].hero == .gale &&
                    attack.spawned && fighters[1 - i].isChainCaptured &&
                    attack.move == .legionShadowChain
                let holdingCinematic = holdingImpale || holdingThrow || holdingChainSlam
                if ruleset == .shadowArena && attack.comboQueued && canChainNext &&
                    data.cancelAfterActive && attack.move != .finisher &&
                    attack.age >= data.startup + data.active + chainFollowThrough {
                    fighters[i].attack = Attack(move: attack.move == .jab ? .cross : .finisher)
                } else if !holdingCinematic && attack.age >= data.duration {
                    let isNonStrike = attack.move.isRoll || attack.move.isDash
                    let whiffed = !isNonStrike && !attack.connected && !attack.spawned
                    if whiffed {
                        events.append(.whiff(attacker: i))
                        // Midnight Shadow Shift: whiffing an attack phases Sun Deng out of this dimension & charges Nocturne!
                        if case .midnight(var mid) = arenaKitStates[i] {
                            mid.enterShadowShift()
                            arenaKitStates[i] = .midnight(mid)
                            events.append(.midnightShadowShift(fighter: i))
                        }
                        // Midnight Best Agent: opponent whiffing nearby grants bonus Shadow Energy!
                        let foe = 1 - i
                        if case .midnight(var foeMid) = arenaKitStates[foe], abs(fighters[0].x - fighters[1].x) < 2200 {
                            foeMid.gainShadow(DuelMidnightState.whiffShadowReward)
                            arenaKitStates[foe] = .midnight(foeMid)
                            fighters[foe].energy = min(100, fighters[foe].energy + 12)
                        }
                    } else if attack.move == .skill1, case .midnight(var mid) = arenaKitStates[i] {
                        // Midnight Distant Shift: Kunai / Phantom Bell skill always triggers Shadow Shift!
                        mid.enterShadowShift()
                        arenaKitStates[i] = .midnight(mid)
                        events.append(.midnightShadowShift(fighter: i))
                    }
                    if attack.comboQueued && canChainNext && attack.move != .finisher {
                        fighters[i].attack = Attack(move: attack.move == .jab ? .cross : .finisher)
                    } else {
                        fighters[i].attack = nil
                        if ruleset == .shadowArena {
                            // Real whiff-punish window: whiffing heavy/finisher leaves 20f guard lockout, normal whiffs 14f;
                            // safe blocked pokes stay protected (0f lockout) so spacing & hit-confirming reward skill!
                            let whiffLockout = (attack.move == .heavy || attack.move == .finisher) ? 20 : 14
                            guardRecoveryTicks[i] = isNonStrike ? 4 : (whiffed ? whiffLockout : 0)
                        }
                    }
                } else { fighters[i].attack = attack }
            }
            if let shogun = shogunStates[i] {
                fighters[i].energy = shogun.shadowEnergy
            } else if case .emperor(let emp) = arenaKitStates[i] {
                fighters[i].energy = emp.shadowEnergy
            } else if case .legionKing(let lk) = arenaKitStates[i] {
                fighters[i].energy = lk.shadowEnergy
            } else if case .monkeyKing(let mk) = arenaKitStates[i] {
                fighters[i].energy = mk.shadowEnergy
            }
        }
        resolveRound()
    }

    private mutating func resolveRound() {
        if mode != .versus {
            guard grapple == nil else { return }
            for i in 0..<2 where fighters[i].health == 0 || (fighters[i].knockdown == 0 && fighters[i].stun == 0 && fighters[i].frozenTicks == 0) {
                fighters[i].health = maximumHealth(i)
            }
        } else if fighters.contains(where: { $0.health <= 0 }) || remainingTicks <= 0 {
            let winner: Int? = fighters[0].health == fighters[1].health ? nil : (fighters[0].health > fighters[1].health ? 0 : 1)
            if let winner { wins[winner] += 1 }
            events.append(.roundEnded(winner: winner))
            projectiles.removeAll(); clearAllBufferedInputs(); grapple = nil; hitStop = 0
            for i in 0..<2 {
                if ruleset != .shadowArena || i != winner {
                    fighters[i].attack = nil
                }
                fighters[i].guarding = false
                if ruleset != .shadowArena {
                    fighters[i].velocityX = 0
                } else if i == winner {
                    fighters[i].velocityX = 0
                }
                fighters[i].frozenTicks = 0
                shogunStates[i]?.heavyChargeTicks = 0
            }
            if matchFormat == .squad3v3, let winner {
                let loser = 1 - winner
                let maxWinHP = maximumHealth(winner)
                let healedCarryover = min(maxWinHP, max(1, fighters[winner].health) + maxWinHP / 5)
                squadCarryoverHealth[winner] = healedCarryover
                squadCarryoverHealth[loser] = 0
                squadIndices[loser] += 1
                if squadIndices[loser] >= squadRosters[loser].count {
                    phase = .matchOver(winner: winner)
                } else {
                    phase = .roundBreak(winner: winner, remaining: 90)
                }
            } else if let winner, wins[winner] >= roundsToWin {
                phase = .matchOver(winner: winner)
            } else {
                phase = .roundBreak(winner: winner, remaining: 120)
            }
        }
    }

    private mutating func triggerInquisitorBanishingBlasphemy(against shadowUser: Int) {
        guard ruleset == .shadowArena else { return }
        let inquisitorIndex = 1 - shadowUser
        guard case .inquisitor(var inq) = arenaKitStates[inquisitorIndex] else { return }
        if inq.hasStigmataOnOpponent {
            // Banishing Blasphemy: if Stigmata is already applied, entering Shadow Form flashes it immediately!
            detonateInquisitorStigmata(attacker: inquisitorIndex)
        } else {
            inq.applyStigmata()
            arenaKitStates[inquisitorIndex] = .inquisitor(inq)
            events.append(.inquisitorStigmataApplied(defender: shadowUser))
        }
    }

    /// Nonna Ancient Fury: whenever the opponent activates Shadow Form, Cataclysm, or Form of Light,
    /// Nonna enters 4 seconds of guaranteed Critical Hits!
    private mutating func triggerNonnaAncientFury(against shadowUser: Int) {
        guard ruleset == .shadowArena else { return }
        let nonnaIndex = 1 - shadowUser
        guard case .nonna(var nonna) = arenaKitStates[nonnaIndex] else { return }
        nonna.ancientFuryTicks = DuelNonnaState.ancientFuryDurationTicks
        arenaKitStates[nonnaIndex] = .nonna(nonna)
    }

    private func energyWithRelicBonus(_ amount: Int, for side: Int) -> Int {
        guard amount > 0 else { return 0 }
        return hasRelic(.shadowSurge, side: side) ? max(amount + 1, (amount * 135) / 100) : amount
    }

    private mutating func awardArenaEnergy(to side: Int, amount: Int) {
        guard amount > 0 else { return }
        if shogunStates[side] != nil {
            awardShogunShadow(to: side, amount: amount)
            return
        }
        let boosted = energyWithRelicBonus(amount, for: side)
        switch arenaKitStates[side] {
        case .emperor(var emp):
            emp.gainShadow(boosted); arenaKitStates[side] = .emperor(emp)
            fighters[side].energy = emp.shadowEnergy
        case .legionKing(var lk):
            lk.gainShadow(boosted); arenaKitStates[side] = .legionKing(lk)
            fighters[side].energy = lk.shadowEnergy
        case .monkeyKing(var mk):
            mk.gainShadow(boosted); arenaKitStates[side] = .monkeyKing(mk)
            fighters[side].energy = mk.shadowEnergy
        case .inquisitor(var inq):
            inq.gainLight(boosted); arenaKitStates[side] = .inquisitor(inq)
        case .nonna(var nonna):
            nonna.gainFlame(boosted); arenaKitStates[side] = .nonna(nonna)
        case .midnight(var mid):
            mid.gainShadow(boosted); arenaKitStates[side] = .midnight(mid)
        case .none:
            fighters[side].energy = min(100, fighters[side].energy + boosted)
        }
    }

    private mutating func awardShogunShadow(to owner: Int, amount: Int) {
        guard var shogun = shogunStates[owner], amount > 0 else { return }
        let talentBoost = (talent(for: owner).tier2 == .left) ? (amount * 120) / 100 : amount
        let bonusAmount = energyWithRelicBonus(talentBoost, for: owner)
        let transitioned = shogun.gainShadowEnergy(bonusAmount)
        shogunStates[owner] = shogun
        fighters[owner].energy = shogun.shadowEnergy
        if let transitioned {
            handleShogunPhaseTransition(owner: owner, phase: transitioned)
        }
    }

    private mutating func handleShogunPhaseTransition(owner: Int, phase: DuelShogunState.ShadowPhase) {
        switch phase {
        case .normal: break
        case .shadowForm:
            events.append(.shogunShadowForm(fighter: owner))
            triggerInquisitorBanishingBlasphemy(against: owner)
            triggerNonnaAncientFury(against: owner)
        case .cataclysm:
            events.append(.shogunCataclysm(fighter: owner))
            let opponent = 1 - owner
            let delta = fighters[opponent].x - fighters[owner].x
            if abs(delta) <= DuelShogunState.cataclysmEruptionRange && fighters[opponent].knockdown == 0 {
                let sign = delta >= 0 ? 1 : -1
                if ruleset == .shadowArena {
                    fighters[opponent].velocityX = sign * 115
                } else {
                    fighters[opponent].x = min(Self.rightWall, max(Self.leftWall, fighters[opponent].x + sign * DuelShogunState.cataclysmEruptionPush))
                }
            }
            hitStop = max(hitStop, 6)
            triggerInquisitorBanishingBlasphemy(against: owner)
            triggerNonnaAncientFury(against: owner)
        }
    }

    private mutating func updateShogunCompanion(_ i: Int, taps: Buttons, command: DuelWeaponCommand?) {
        guard var shogun = shogunStates[i] else { return }
        shogun.shadowAbilityCooldown = max(0, shogun.shadowAbilityCooldown - 1)
        shogun.ruthlessKickCooldown = max(0, shogun.ruthlessKickCooldown - 1)
        shogun.cataclysmPulseTicks = max(0, shogun.cataclysmPulseTicks - 1)
        shogun.defenseBonusTicks = max(0, shogun.defenseBonusTicks - 1)
        shogun.opponentDefenseDebuffTicks = max(0, shogun.opponentDefenseDebuffTicks - 1)
        if shogun.shadowPhase == .cataclysm {
            shogun.cataclysmTicks += 1
            if shogun.cataclysmTicks >= DuelShogunState.cataclysmMaxTicks {
                shogun.shadowPhase = .normal
                shogun.shadowEnergy = 0
                shogun.cataclysmTicks = 0
            }
        } else if ruleset == .shadowArena && shogun.shadowPhase == .shadowForm &&
            fighters[i].attack == nil && frame % 30 == 0 {
            // Balanced SF4 Shadow Form decay: gentle passive tick only when idle in neutral (never drains mid-swing!).
            shogun.shadowEnergy = max(0, shogun.shadowEnergy - 1)
            if shogun.shadowEnergy == 0 {
                shogun.shadowPhase = .normal
            }
        } else if ruleset == .laboratory && frame % 24 == 0 && shogun.shadowEnergy < DuelShogunState.maxShadowEnergy {
            if let transitioned = shogun.gainShadowEnergy(1) {
                shogunStates[i] = shogun
                handleShogunPhaseTransition(owner: i, phase: transitioned)
                shogun = shogunStates[i]!
            }
        }
        if shogun.agonyRemainingTicks > 0 {
            shogun.agonyRemainingTicks -= 1
            if shogun.agonyRemainingTicks == 0 && ruleset != .shadowArena {
                // Keep Dead Samurai permanently fighting beside Wu Yong in Shadow Arena; preserve .unconscious in .laboratory tests.
                shogun.companionPhase = .unconscious
                shogun.companionTimer = 0
                shogun.companionCooldown = 0
            }
        }
        if shogun.companionPhase != .unconscious {
            shogun.companionCooldown = max(0, shogun.companionCooldown - 1)
            let owner = fighters[i]
            let foe = fighters[1 - i]
            let companionTriggered = taps.contains(.skill2) || command == .ranged
            // Absolute Power: Shogun can command his persistent Dead Samurai even while attacking or stunned
            // (blocked only when knocked down or skewered in Shadow Arena).
            if companionTriggered && shogun.isCompanionAvailable && owner.health > 0 && owner.knockdown == 0 && !owner.isImpaled {
                let ownerFacing = owner.facing
                let strikeStartX = foe.x - ownerFacing * 860
                shogun.companionX = min(Self.rightWall, max(Self.leftWall, strikeStartX))
                shogun.companionPhase = .windup
                shogun.companionTimer = 0
                shogun.companionHitApplied = false
                shogun.companionFacing = foe.x >= shogun.companionX ? 1 : -1
            } else {
                switch shogun.companionPhase {
                case .follow:
                    if ruleset == .shadowArena {
                        // Loyal persistent samurai bodyguard: stands cleanly 1.22m behind Wu Yong's rear flank
                        // so his horned Kabuto, obsidian armor, and Odachi read unobstructed on every frame!
                        shogun.companionFacing = owner.facing
                        let guardX = min(Self.rightWall - 150, max(Self.leftWall + 150, owner.x - owner.facing * 1220))
                        let delta = guardX - shogun.companionX
                        let tooCloseOrAhead = (owner.x - shogun.companionX) * owner.facing < 920
                        let speed = tooCloseOrAhead ? 110 : (shogun.agonyRemainingTicks > 0 ? 78 : 48)
                        if abs(delta) <= speed { shogun.companionX = guardX }
                        else { shogun.companionX += (delta > 0 ? 1 : -1) * speed }
                        shogun.companionX = min(Self.rightWall, max(Self.leftWall, shogun.companionX))
                        // Pack locomotion hint into companionTimer (0 = idle guard, +1 = step fwd, -1 = backstep).
                        shogun.companionTimer = abs(delta) > 16 ? (delta * owner.facing >= 0 ? 1 : -1) : 0
                    } else {
                        let toward = foe.x >= shogun.companionX ? 1 : -1
                        shogun.companionFacing = toward
                        let desiredX = foe.x - toward * DuelShogunState.companionTargetGap
                        let delta = desiredX - shogun.companionX
                        let speed = shogun.agonyRemainingTicks > 0
                            ? DuelShogunState.companionAgonyFollowSpeed
                            : DuelShogunState.companionFollowSpeed
                        if abs(delta) <= speed { shogun.companionX = desiredX }
                        else { shogun.companionX += (delta > 0 ? 1 : -1) * speed }
                        shogun.companionX = min(Self.rightWall, max(Self.leftWall, shogun.companionX))
                    }
                case .windup:
                    shogun.companionTimer += 1
                    shogun.companionFacing = foe.x >= shogun.companionX ? 1 : -1
                    if ruleset == .shadowArena && shogun.companionTimer <= 10 {
                        // Soft windup footwork tracking so a walking opponent doesn't casually slip past the Dead Samurai!
                        let desiredStrikeX = foe.x - shogun.companionFacing * 820
                        let delta = desiredStrikeX - shogun.companionX
                        if abs(delta) <= 42 { shogun.companionX = desiredStrikeX }
                        else { shogun.companionX += (delta > 0 ? 1 : -1) * 42 }
                        shogun.companionX = min(Self.rightWall, max(Self.leftWall, shogun.companionX))
                    }
                    if shogun.companionTimer >= DuelShogunState.companionWindupTicks {
                        shogun.companionPhase = .strike
                        shogun.companionTimer = 0
                        shogun.companionHitApplied = false
                    }
                case .strike:
                    shogun.companionTimer += 1
                    let strikeStep = ruleset == .shadowArena ? 36 : 48
                    let strikeDuration = ruleset == .shadowArena ? 12 : DuelShogunState.companionStrikeTicks
                    shogun.companionX = min(Self.rightWall, max(Self.leftWall, shogun.companionX + shogun.companionFacing * strikeStep))
                    if shogun.companionTimer >= strikeDuration {
                        shogun.companionPhase = .recover
                        shogun.companionTimer = 0
                    }
                case .recover:
                    shogun.companionTimer += 1
                    if shogun.companionTimer >= DuelShogunState.companionRecoverTicks {
                        shogun.companionPhase = .follow
                        shogun.companionTimer = 0
                        if ruleset == .shadowArena {
                            shogun.companionCooldown = shogun.agonyRemainingTicks > 0 ? 90 : 165
                        } else {
                            shogun.companionCooldown = shogun.agonyRemainingTicks > 0
                                ? DuelShogunState.companionAgonyCooldownTicks
                                : DuelShogunState.companionCooldownTicks
                        }
                    }
                case .unconscious:
                    break
                }
            }
        }
        shogunStates[i] = shogun
    }

    /// Single source of truth for close-range SF4 Throw eligibility shared by input handling, AI, and HUD Throw prompt!
    public func canExecuteCloseThrow(side i: Int) -> Bool {
        guard ruleset == .shadowArena, fighters.indices.contains(i) else { return false }
        let f = fighters[i]
        guard f.health > 0, f.y == 0, f.stun == 0, f.knockdown == 0, f.frozenTicks == 0,
              f.attack == nil, monkeyKingState(i)?.isPerchedOnPillar != true else { return false }
        return canExecuteCloseThrow(side: i, actor: f)
    }

    private func canExecuteCloseThrow(side i: Int, actor f: Fighter) -> Bool {
        guard ruleset == .shadowArena, fighters.indices.contains(i) else { return false }
        let foe = fighters[1 - i]
        let absDist = abs(foe.x - f.x)
        let foeInHitstun = foe.stun > 0 && !foe.guarding
        let foeBusy: Bool = {
            if foe.y > 0 { return true }
            guard let foeAtk = foe.attack else { return false }
            if foeAtk.move == .throwForward || foeAtk.move == .throwBack { return false }
            let foeData = moveData(forFighter: 1 - i, move: foeAtk.move, chargeTicks: foeAtk.chargeTicks)
            return foeAtk.age < foeData.startup + foeData.active
        }()
        return f.y == 0 && foe.y == 0 && !foeBusy &&
            foe.knockdown == 0 && foe.invulnerable == 0 && !foeInHitstun &&
            !foe.isImpaled && !foe.isBeingThrown && !foe.isChainCaptured &&
            absDist <= Self.throwMaxDistance
    }

    /// Returns active Wu Yong Odachi Impale-Skewer-Fling phase telemetry `(attacker, elapsed, total)`
    /// for 3D choreography and VFX synchronization (0-tick phase-locked with `advanceWuYongImpale`, zero extra stored properties).
    public func activeWuYongImpale() -> (attacker: Int, elapsed: Int, total: Int)? {
        guard ruleset == .shadowArena else { return nil }
        for i in 0..<2 {
            guard fighters[i].hero == .wuYong,
                  let atk = fighters[i].attack,
                  atk.spawned,
                  (atk.move == .weaponForward || atk.move == .shogunFierceReprisal),
                  fighters[1 - i].isImpaled else { continue }
            return (i, max(0, (atk.age - 1) - atk.chargeTicks), 24)
        }
        return nil
    }

    /// Deterministic 3-stage Wu Yong Odachi Impale -> Overhead Skewer Lift -> Opposite-Side Fling driver:
    /// 1. Ticks 0..9:  Deep chest-pierce skewer hold, hoisting the impaled foe upward on the Odachi tip.
    /// 2. Ticks 10..23: Dramatic 2-meter overhead arc sweep directly over Wu Yong to his opposite side (with corner clearance!).
    /// 3. Tick 24:     Violent opposite-side cross-screen fling, facing swap, secondary slam damage & wall-splat!
    private mutating func advanceWuYongImpale() {
        guard ruleset == .shadowArena else { return }
        for a in 0..<2 {
            let d = 1 - a
            guard fighters[d].isImpaled else { continue }
            guard fighters[a].hero == .wuYong,
                  var atk = fighters[a].attack,
                  atk.spawned,
                  (atk.move == .weaponForward || atk.move == .shogunFierceReprisal),
                  fighters[a].health > 0, fighters[a].stun == 0, fighters[a].knockdown == 0 else {
                // Attacker was interrupted mid-skewer: cleanly drop victim into knockdown.
                fighters[d].frozenTicks = 0
                fighters[d].movementDirection = 0
                fighters[d].knockdown = max(fighters[d].knockdown, 28)
                continue
            }
            let elapsed = max(0, atk.age - atk.chargeTicks)
            let dir = fighters[a].facing
            fighters[a].velocityX = 0
            fighters[a].walking = false
            fighters[d].guarding = false
            fighters[d].attack = nil
            fighters[d].walking = false
            fighters[d].movementDirection = -3

            if elapsed < 10 {
                // Stage 1: Pierced & hoisted upward on the extended Odachi blade tip!
                let offsetX = 1120 - elapsed * 14
                fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x + dir * offsetX))
                fighters[d].y = 220 + elapsed * 54
                fighters[d].velocityX = 0
                fighters[d].velocityY = 0
                fighters[d].stun = max(fighters[d].stun, 36)
            } else if elapsed < 24 {
                // Stage 2: Ensure >= 1.32m rear clearance from back wall so opposite-side fling NEVER collapses onto Wu Yong!
                let rearSpace = dir > 0 ? (fighters[a].x - Self.leftWall) : (Self.rightWall - fighters[a].x)
                if rearSpace < 1320 {
                    let shift = min(85, 1320 - rearSpace)
                    fighters[a].x = min(Self.rightWall - 200, max(Self.leftWall + 200, fighters[a].x + dir * shift))
                }
                // Swept overhead across Wu Yong's shoulders to the far opposite side!
                let u = elapsed - 10 // 0...13
                let offsetX = 980 - (u * 2020) / 13
                let arcY = 720 + ((13 - u) * u * 1260) / 42 + (u * 520) / 13
                fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x + dir * offsetX))
                fighters[d].y = arcY
                fighters[d].velocityX = 0
                fighters[d].velocityY = 0
                fighters[d].stun = max(fighters[d].stun, 36)
            } else {
                // Stage 3: Violent opposite-side cross-screen fling & facing swap!
                let moveInfo = moveData(forFighter: a, move: atk.move, chargeTicks: atk.chargeTicks)
                atk.spawned = false
                // Clamp remaining recovery to 8 clean post-fling settle ticks (chargeTicks stays > 0 to signal fling recovery pose!).
                atk.age = max(atk.age, moveInfo.duration - 8)
                fighters[a].attack = atk
                fighters[d].frozenTicks = 0
                fighters[d].movementDirection = 0
                fighters[a].facing = -dir
                fighters[d].facing = dir
                fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x - dir * 1060))
                fighters[d].y = max(620, fighters[d].y)
                fighters[d].velocityX = -dir * 168
                fighters[d].velocityY = 48
                fighters[d].knockdown = 52
                fighters[d].stun = 48
                fighters[d].flash = 10

                let baseFling = atk.move == .shogunFierceReprisal ? 120 : 88
                var flingDamage = scaledDamage(baseFling)
                let defMaxHP = maximumHealth(d)
                flingDamage = min(flingDamage, max(1, (defMaxHP * 12) / 100))
                let defHasRevive: Bool = {
                    if let defShogun = shogunStates[d], !defShogun.reviveUsed, defShogun.companionPhase != .unconscious {
                        return true
                    }
                    if case .legionKing(let lk) = arenaKitStates[d], !lk.hasRevivedThisRound {
                        return true
                    }
                    if d == 0 && !phoenixAshUsed && hasRelic(.phoenixAsh, side: 0) {
                        return true
                    }
                    return false
                }()
                if defHasRevive && fighters[d].health - flingDamage <= 0 {
                    flingDamage = max(0, fighters[d].health - 1)
                }
                fighters[d].health = max(0, fighters[d].health - flingDamage)
                landedHits[a] += 1
                damageDealt[a] += flingDamage
                if shogunStates[a]?.isCataclysm != true {
                    awardShogunShadow(to: a, amount: 12)
                }
                if atk.move == .shogunFierceReprisal && flingDamage > 0 {
                    let heal = (flingDamage * 25) / 100
                    fighters[a].health = min(maximumHealth(a), fighters[a].health + heal)
                }
                fighters[d].lastContactX = fighters[d].x
                fighters[d].lastContactY = fighters[d].y + 720
                hitStop = max(hitStop, 7)
                events.append(.throwHit(attacker: a, damage: flingDamage, backThrow: true))
            }
        }
    }

    /// Returns active 3-stage Shadow Arena Close Throw telemetry `(attacker, victim, backThrow, elapsed, total)`
    /// for 3D choreography, camera, and throw-tech window tracking (zero extra stored properties).
    public func activeShadowArenaThrow() -> (attacker: Int, victim: Int, backThrow: Bool, elapsed: Int, total: Int)? {
        guard ruleset == .shadowArena else { return nil }
        for i in 0..<2 {
            guard let atk = fighters[i].attack,
                  atk.spawned,
                  (atk.move == .throwForward || atk.move == .throwBack),
                  fighters[1 - i].isBeingThrown else { continue }
            return (i, 1 - i, atk.move == .throwBack, max(0, (atk.age - 1) - atk.chargeTicks), 18)
        }
        return nil
    }

    /// Deterministic 3-stage SF4 Close Throw driver:
    /// 1. Ticks 0..7:  Collar clinch lock with reactive Throw Tech ("拆投!") escape window.
    /// 2. Ticks 8..17: High-arc shoulder hoist (forward slam) or overhead suplex side-switch (back throw with wall clearance).
    /// 3. Tick 18:     Violent ground slam, -420 guard posture break, ground bounce & knockdown!
    private mutating func advanceShadowArenaThrow(inputs: [Input]) {
        guard ruleset == .shadowArena else { return }
        for a in 0..<2 {
            let d = 1 - a
            guard fighters[d].isBeingThrown else { continue }
            guard var atk = fighters[a].attack,
                  atk.spawned,
                  (atk.move == .throwForward || atk.move == .throwBack),
                  fighters[a].health > 0, fighters[a].stun == 0, fighters[a].knockdown == 0 else {
                fighters[d].frozenTicks = 0
                fighters[d].movementDirection = 0
                fighters[d].knockdown = max(fighters[d].knockdown, 24)
                continue
            }
            let elapsed = max(0, atk.age - atk.chargeTicks)
            let dir = fighters[a].facing
            let backThrow = atk.move == .throwBack
            fighters[a].velocityX = 0
            fighters[a].walking = false
            fighters[d].guarding = false
            fighters[d].attack = nil
            fighters[d].walking = false
            fighters[d].movementDirection = -4

            // Stage 1 (ticks 0...7): Reactive Throw Tech ("拆投!") if defender presses Weapon/Throw during clinch!
            if elapsed <= 7 {
                let defCmd = inputs[d].weaponCommand ?? bufferedCommands[d]
                let defTechPressed = defCmd == .weaponForward || defCmd == .weaponBack ||
                    defCmd == .weapon || defCmd == .heavy ||
                    inputs[d].taps.contains(.light) || buffered[d].contains(.light)
                if defTechPressed {
                    fighters[a].attack = nil
                    fighters[d].frozenTicks = 0
                    fighters[d].movementDirection = 0
                    fighters[d].stun = 8
                    fighters[a].stun = 8
                    fighters[a].velocityX = -dir * 96
                    fighters[d].velocityX = dir * 96
                    fighters[a].flash = 6
                    fighters[d].flash = 6
                    clearAllBufferedInputs()
                    hitStop = max(hitStop, 8)
                    events.append(.bladeClash(x: (fighters[a].x + fighters[d].x) / 2, y: 1120))
                    continue
                }
                let clinchX = 680 - elapsed * 14
                fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x + dir * clinchX))
                fighters[d].y = elapsed * 24
                fighters[d].velocityX = 0
                fighters[d].velocityY = 0
                fighters[d].stun = max(fighters[d].stun, 34)
            } else if elapsed < 18 {
                // Stage 2 (ticks 8...17): Overhead hoist & slam arc!
                let u = elapsed - 8 // 0...9
                if backThrow {
                    let rearSpace = dir > 0 ? (fighters[a].x - Self.leftWall) : (Self.rightWall - fighters[a].x)
                    if rearSpace < 1150 {
                        let shift = min(75, 1150 - rearSpace)
                        fighters[a].x = min(Self.rightWall - 200, max(Self.leftWall + 200, fighters[a].x + dir * shift))
                    }
                    let offsetX = 580 - (u * 1500) / 9
                    let arcY = 260 + ((9 - u) * (u + 1) * 1020) / 25
                    fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x + dir * offsetX))
                    fighters[d].y = arcY
                } else {
                    let offsetX = 580 + (u * 520) / 9
                    let arcY = 220 + ((9 - u) * (u + 1) * 860) / 25
                    fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x + dir * offsetX))
                    fighters[d].y = arcY
                }
                fighters[d].velocityX = 0
                fighters[d].velocityY = 0
                fighters[d].stun = max(fighters[d].stun, 34)
            } else {
                // Stage 3 (tick 18): Violent ground slam, posture break & bounce!
                let moveInfo = moveData(forFighter: a, move: atk.move, chargeTicks: atk.chargeTicks)
                atk.spawned = false
                atk.age = max(atk.age, moveInfo.duration - 7)
                fighters[a].attack = atk
                fighters[d].frozenTicks = 0
                fighters[d].movementDirection = 0
                if backThrow {
                    fighters[a].facing = -dir
                    fighters[d].facing = dir
                    fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x - dir * 960))
                    fighters[d].velocityX = -dir * 115
                } else {
                    fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[a].x + dir * 1120))
                    fighters[d].velocityX = dir * 115
                }
                fighters[d].y = 0
                fighters[d].velocityY = 72
                fighters[d].knockdown = 54
                fighters[d].stun = 48
                fighters[d].flash = 10
                fighters[d].guardMeter = max(0, fighters[d].guardMeter - 420)

                var slamDamage = scaledDamage(backThrow ? 140 : 135)
                if a == 1 && enemyDamageBps != 10000 {
                    slamDamage = max(1, (slamDamage * enemyDamageBps) / 10000)
                }
                let defMaxHP = maximumHealth(d)
                if !(a == 1 && enemyDamageBps > 15000) {
                    slamDamage = min(slamDamage, max(1, (defMaxHP * 16) / 100))
                }
                let defHasRevive: Bool = {
                    if let defShogun = shogunStates[d], !defShogun.reviveUsed, defShogun.companionPhase != .unconscious {
                        return true
                    }
                    if case .legionKing(let lk) = arenaKitStates[d], !lk.hasRevivedThisRound {
                        return true
                    }
                    if d == 0 && !phoenixAshUsed && hasRelic(.phoenixAsh, side: 0) {
                        return true
                    }
                    return false
                }()
                if defHasRevive && fighters[d].health - slamDamage <= 0 {
                    slamDamage = max(0, fighters[d].health - 1)
                }
                fighters[d].health = max(0, fighters[d].health - slamDamage)
                landedHits[a] += 1
                damageDealt[a] += slamDamage
                if shogunStates[a] != nil {
                    awardShogunShadow(to: a, amount: 18)
                } else {
                    awardArenaEnergy(to: a, amount: 18)
                }
                if fighters[d].health > 0 {
                    if shogunStates[d] != nil {
                        awardShogunShadow(to: d, amount: 12)
                    } else {
                        awardArenaEnergy(to: d, amount: 12)
                    }
                }
                fighters[d].lastContactX = fighters[d].x
                fighters[d].lastContactY = 220
                hitStop = max(hitStop, 8)
                events.append(.hit(attacker: a, damage: slamDamage))
                events.append(.throwHit(attacker: a, damage: slamDamage, backThrow: backThrow))
            }
        }
    }

    /// Returns active Xu Xiao 4-phase Shadow Chain Grab -> Airborne Whip-Yank -> Ground Slam telemetry
    /// `(attacker, victim, elapsed, total)` for 3D chain link animation, torso shackles, and camera/VFX sync.
    public func activeLegionChainSlam() -> (attacker: Int, victim: Int, elapsed: Int, total: Int)? {
        guard ruleset == .shadowArena else { return nil }
        for i in 0..<2 {
            guard fighters[i].hero == .gale,
                  let atk = fighters[i].attack,
                  atk.spawned,
                  atk.move == .legionShadowChain,
                  fighters[1 - i].isChainCaptured else { continue }
            return (i, 1 - i, max(0, (atk.age - 1) - atk.chargeTicks), 16)
        }
        return nil
    }

    /// Deterministic 4-phase Xu Xiao Shadow Chain Grab -> Airborne Overhead Whip-Yank -> Violent Ground Slam driver:
    /// 1. Ticks 0..3:  Iron chain snare locks & cinches victim torso in place.
    /// 2. Ticks 4..15: Parabolic overhead whip-yank launches victim up to 1.62m while pulling smoothly toward Xu Xiao.
    /// 3. Tick 16:     Bone-crushing ground slam at Greatsword sweet spot (1.16m), bounce, crater shockwave & secondary damage!
    /// 4. Post-slam:   Xu Xiao completes full whip-slam recovery without premature clip truncation.
    private mutating func advanceLegionChainSlam() {
        guard ruleset == .shadowArena else { return }
        for a in 0..<2 {
            let d = 1 - a
            guard fighters[d].isChainCaptured else { continue }
            guard fighters[a].hero == .gale,
                  var atk = fighters[a].attack,
                  atk.spawned,
                  atk.move == .legionShadowChain,
                  fighters[a].health > 0, fighters[a].stun == 0, fighters[a].knockdown == 0 else {
                fighters[d].frozenTicks = 0
                fighters[d].movementDirection = 0
                fighters[d].knockdown = max(fighters[d].knockdown, 28)
                continue
            }
            let elapsed = max(0, atk.age - atk.chargeTicks)
            let dir = fighters[a].facing
            let slamTargetX = min(Self.rightWall - 180, max(Self.leftWall + 180, fighters[a].x + dir * 1160))
            fighters[a].velocityX = 0
            fighters[a].walking = false
            fighters[d].guarding = false
            fighters[d].attack = nil
            fighters[d].walking = false
            fighters[d].movementDirection = -5

            if elapsed < 4 {
                // Phase 1: Iron snare cinch lock (jolt victim slightly toward caster while shackles tighten!).
                let towardCaster = fighters[a].x >= fighters[d].x ? 1 : -1
                if abs(fighters[d].x - slamTargetX) > 40 {
                    fighters[d].x = min(Self.rightWall, max(Self.leftWall, fighters[d].x + towardCaster * 35))
                }
                fighters[d].y = 140
                fighters[d].velocityX = 0
                fighters[d].velocityY = 0
                fighters[d].stun = max(fighters[d].stun, 42)
                if case .legionKing(var lk) = arenaKitStates[a] {
                    lk.chainSnagged = true
                    lk.chainTargetX = fighters[d].x
                    lk.chainActiveTicks = max(lk.chainActiveTicks, 20 - elapsed)
                    arenaKitStates[a] = .legionKing(lk)
                }
            } else if elapsed < 16 {
                // Phase 2: Parabolic overhead airborne whip-yank (soars to 1.62m then whips violently downward!).
                let u = elapsed - 4 // 0...11
                let rem = max(1, 12 - u)
                let nextX = fighters[d].x + (slamTargetX - fighters[d].x) / rem
                fighters[d].x = min(Self.rightWall, max(Self.leftWall, nextX))
                fighters[d].y = 180 + ((11 - u) * (u + 1) * 1440) / 36
                fighters[d].velocityX = 0
                fighters[d].velocityY = 0
                fighters[d].stun = max(fighters[d].stun, 42)
                if case .legionKing(var lk) = arenaKitStates[a] {
                    lk.chainSnagged = true
                    lk.chainTargetX = fighters[d].x
                    lk.chainActiveTicks = max(lk.chainActiveTicks, 18 - elapsed)
                    arenaKitStates[a] = .legionKing(lk)
                }
            } else {
                // Phase 3: Violent ground slam, crater impact, bounce & posture shatter!
                let moveInfo = moveData(forFighter: a, move: atk.move, chargeTicks: atk.chargeTicks)
                atk.spawned = false
                atk.age = max(atk.age, moveInfo.duration - 10)
                fighters[a].attack = atk
                fighters[d].frozenTicks = 0
                fighters[d].movementDirection = 0
                fighters[d].x = slamTargetX
                fighters[d].y = 0
                fighters[d].velocityX = dir * 56
                fighters[d].velocityY = 115
                fighters[d].knockdown = 52
                fighters[d].stun = 46
                fighters[d].flash = 10
                fighters[d].guardMeter = max(0, fighters[d].guardMeter - 240)

                var slamDamage = scaledDamage(74)
                if a == 1 && enemyDamageBps != 10000 {
                    slamDamage = max(1, (slamDamage * enemyDamageBps) / 10000)
                }
                let defMaxHP = maximumHealth(d)
                slamDamage = min(slamDamage, max(1, (defMaxHP * 10) / 100))
                let defHasRevive: Bool = {
                    if let defShogun = shogunStates[d], !defShogun.reviveUsed, defShogun.companionPhase != .unconscious {
                        return true
                    }
                    if case .legionKing(let lk) = arenaKitStates[d], !lk.hasRevivedThisRound {
                        return true
                    }
                    if d == 0 && !phoenixAshUsed && hasRelic(.phoenixAsh, side: 0) {
                        return true
                    }
                    return false
                }()
                if defHasRevive && fighters[d].health - slamDamage <= 0 {
                    slamDamage = max(0, fighters[d].health - 1)
                }
                fighters[d].health = max(0, fighters[d].health - slamDamage)
                landedHits[a] += 1
                damageDealt[a] += slamDamage
                if case .legionKing(var lk) = arenaKitStates[a] {
                    lk.chainSnagged = true
                    lk.chainTargetX = fighters[d].x
                    lk.chainActiveTicks = 10
                    lk.gainShadow(10)
                    arenaKitStates[a] = .legionKing(lk)
                    fighters[a].energy = lk.shadowEnergy
                }
                fighters[d].lastContactX = fighters[d].x
                fighters[d].lastContactY = 180
                hitStop = max(hitStop, 9)
                events.append(.hit(attacker: a, damage: slamDamage))
                events.append(.legionChainSnag(attacker: a, damage: slamDamage))
            }
        }
    }

    private mutating func advanceArenaEntities() {
        for i in 0..<2 {
            let defender = 1 - i
            switch arenaKitStates[i] {
            case .inquisitor(var inq):
                // Targeted SF4 Salvation Sky Pillar telegraph -> towering strike -> arms Light's Will 2nd smite!
                if inq.salvationCastTicks > 0 {
                    inq.salvationCastTicks -= 1
                    if inq.salvationCastTicks == 0 {
                        let strikeX = inq.salvationCastX
                        let target = fighters[defender]
                        let hitPillar = abs(strikeX - target.x) <= DuelInquisitorState.salvationPillarRadius &&
                            target.y < 1400 && target.knockdown == 0 && target.invulnerable == 0
                        var dealtDamage = 0
                        if hitPillar {
                            inq.rangedCooldown = inq.rangedCooldown / 2
                            arenaKitStates[i] = .inquisitor(inq)
                            let hpBefore = fighters[defender].health
                            let pillarData = MoveData(startup: 0, active: 1, recovery: 0, reach: DuelInquisitorState.salvationPillarRadius,
                                                      damage: 135, push: 280, knockdown: false, hitStop: 7, stunTicks: 20, hitZone: .high)
                            applyHit(from: i, move: .skill1, data: pillarData,
                                     direction: target.x >= strikeX ? 1 : -1, isCompanion: false,
                                     hitZone: .high, contactX: strikeX, contactY: target.y + 1500)
                            dealtDamage = max(0, hpBefore - fighters[defender].health)
                            if case .inquisitor(let updated) = arenaKitStates[i] { inq = updated }
                        }
                        // Arm Light's Will 2nd smite at pillar location whether 1st pillar hit or forced a dodge!
                        inq.salvationEchoTicks = DuelInquisitorState.salvationEchoDelayTicks
                        inq.salvationEchoX = strikeX
                        arenaKitStates[i] = .inquisitor(inq)
                        events.append(.inquisitorSalvationStrike(attacker: i, x: strikeX, damage: dealtDamage))
                    }
                }
                if inq.salvationEchoTicks > 0 {
                    inq.salvationEchoTicks -= 1
                    if inq.salvationEchoTicks == 0 {
                        let echoX = inq.salvationEchoX
                        let target = fighters[defender]
                        let echoDmg = scaledDamage(DuelInquisitorState.salvationEchoDamage)
                        var hitEcho = false
                        if abs(echoX - target.x) < 560 && target.y < 1200 && target.knockdown == 0 && target.invulnerable == 0 {
                            hitEcho = true
                            inq.gainLight(12)
                            if !inq.hasStigmataOnOpponent {
                                inq.applyStigmata()
                                events.append(.inquisitorStigmataApplied(defender: defender))
                            }
                            arenaKitStates[i] = .inquisitor(inq)
                            let echoData = MoveData(startup: 0, active: 1, recovery: 0, reach: 560,
                                                    damage: DuelInquisitorState.salvationEchoDamage, push: 220,
                                                    knockdown: false, hitStop: 6, stunTicks: 18)
                            applyHit(from: i, move: .skill1, data: echoData,
                                     direction: target.x >= echoX ? 1 : -1, isCompanion: true,
                                     hitZone: .high, contactX: echoX, contactY: target.y + 1450)
                            if case .inquisitor(let updated) = arenaKitStates[i] { inq = updated }
                            fighters[i].health = min(maximumHealth(i), fighters[i].health + (echoDmg * 25) / 100)
                        }
                        events.append(.inquisitorSalvationEcho(attacker: i, x: echoX, damage: hitEcho ? echoDmg : 0))
                    }
                }
                if inq.stigmataTicks > 0 {
                    inq.stigmataTicks -= 1
                    if inq.stigmataTicks == 0 {
                        arenaKitStates[i] = .inquisitor(inq)
                        detonateInquisitorStigmata(attacker: i)
                        continue
                    }
                }
                arenaKitStates[i] = .inquisitor(inq)

            case .nonna(var nonna):
                if nonna.wolfActive {
                    nonna.wolfTimer += 1
                    nonna.wolfX = min(Self.rightWall, max(Self.leftWall, nonna.wolfX + nonna.wolfFacing * DuelNonnaState.wolfSpeed))
                    let target = fighters[defender]
                    if !nonna.wolfHitApplied && abs(nonna.wolfX - target.x) < 440 &&
                        target.y < 1050 && target.knockdown == 0 && target.invulnerable == 0 {
                        nonna.wolfHitApplied = true
                        nonna.gainFlame(DuelNonnaState.wolfFlameGain)
                        arenaKitStates[i] = .nonna(nonna)
                        let wolfDmg = DuelNonnaState.wolfDamage
                        let wolfData = MoveData(startup: 0, active: 1, recovery: 0, reach: 500,
                                                damage: wolfDmg, push: 340, knockdown: false, hitStop: 6, stunTicks: 24)
                        applyHit(from: i, move: .skill1, data: wolfData, direction: nonna.wolfFacing, isCompanion: true,
                                 hitZone: .mid, contactX: nonna.wolfX, contactY: target.y + 820)
                        // Heart of the Pack: spirit companion hit restores 6% max HP!
                        if ruleset == .shadowArena {
                            let heal = (maximumHealth(i) * DuelNonnaState.spiritHealPermille) / 1000
                            fighters[i].health = min(maximumHealth(i), fighters[i].health + heal)
                        }
                        events.append(.nonnaWolfHit(owner: i, damage: scaledDamage(wolfDmg)))
                        if case .nonna(let updated) = arenaKitStates[i] { nonna = updated }
                    }
                    if nonna.wolfTimer >= DuelNonnaState.wolfMaxTicks ||
                        nonna.wolfX <= Self.leftWall || nonna.wolfX >= Self.rightWall {
                        nonna.wolfActive = false
                    }
                }
                if nonna.owlPhase != .idle {
                    nonna.owlTimer += 1
                    let target = fighters[defender]
                    let targetUnbreakable: Bool = {
                        guard let atk = target.attack else { return false }
                        let d = moveData(atk.move, hero: target.hero, chargeTicks: atk.chargeTicks)
                        return d.armorStart >= 0 && atk.age >= d.armorStart && atk.age < d.armorEnd
                    }()
                    switch nonna.owlPhase {
                    case .idle: break
                    case .outbound:
                        nonna.owlX = min(Self.rightWall, max(Self.leftWall, nonna.owlX + nonna.owlFacing * DuelNonnaState.owlSpeed))
                        if !nonna.owlHitOut && abs(nonna.owlX - target.x) < 420 &&
                            target.y < 1150 && target.knockdown == 0 && target.invulnerable == 0 {
                            nonna.owlHitOut = true
                            nonna.owlPhase = .latched
                            nonna.owlTimer = 0
                            nonna.owlX = min(Self.rightWall, max(Self.leftWall, target.x + nonna.owlFacing * 360))
                            nonna.gainFlame(16)
                            arenaKitStates[i] = .nonna(nonna)
                            let owlData = MoveData(startup: 0, active: 1, recovery: 0, reach: 420,
                                                   damage: DuelNonnaState.owlOutDamage, push: 140, knockdown: false,
                                                   hitStop: 2, stunTicks: targetUnbreakable ? 0 : 14)
                            applyHit(from: i, move: .skill1, data: owlData, direction: nonna.owlFacing, isCompanion: true,
                                     hitZone: .mid, contactX: nonna.owlX, contactY: target.y + 1250)
                            if ruleset == .shadowArena {
                                let heal = (maximumHealth(i) * DuelNonnaState.spiritHealPermille) / 1000
                                fighters[i].health = min(maximumHealth(i), fighters[i].health + heal)
                            }
                            events.append(.nonnaOwlHit(owner: i, damage: scaledDamage(DuelNonnaState.owlOutDamage), returned: false))
                            if case .nonna(let updated) = arenaKitStates[i] { nonna = updated }
                        } else if nonna.owlTimer >= 22 || nonna.owlX <= Self.leftWall || nonna.owlX >= Self.rightWall {
                            nonna.owlPhase = .latched
                            nonna.owlTimer = 0
                        }
                    case .latched:
                        if nonna.owlTimer >= DuelNonnaState.owlLatchMaxTicks {
                            nonna.recallOwl()
                        }
                    case .returning:
                        let ownerX = fighters[i].x
                        let towardOwner = ownerX >= nonna.owlX ? 1 : -1
                        nonna.owlX = min(Self.rightWall, max(Self.leftWall, nonna.owlX + towardOwner * 175))
                        if !nonna.owlHitBack && abs(nonna.owlX - target.x) < 440 &&
                            target.y < 1150 && target.knockdown == 0 && target.invulnerable == 0 {
                            nonna.owlHitBack = true
                            nonna.gainFlame(18)
                            arenaKitStates[i] = .nonna(nonna)
                            let retData = MoveData(startup: 0, active: 1, recovery: 0, reach: 440,
                                                   damage: DuelNonnaState.owlReturnDamage, push: 200, knockdown: false,
                                                   hitStop: 6, stunTicks: targetUnbreakable ? 0 : DuelNonnaState.owlReturnStunTicks)
                            applyHit(from: i, move: .skill1, data: retData, direction: towardOwner, isCompanion: true,
                                     hitZone: .high, contactX: nonna.owlX, contactY: target.y + 1380)
                            if ruleset == .shadowArena {
                                let heal = (maximumHealth(i) * DuelNonnaState.spiritHealPermille) / 1000
                                fighters[i].health = min(maximumHealth(i), fighters[i].health + heal)
                            }
                            events.append(.nonnaOwlHit(owner: i, damage: scaledDamage(DuelNonnaState.owlReturnDamage), returned: true))
                            if case .nonna(let updated) = arenaKitStates[i] { nonna = updated }
                        }
                        if abs(nonna.owlX - ownerX) <= 220 || nonna.owlTimer >= 40 {
                            nonna.owlCooldown = (nonna.owlHitOut && nonna.owlHitBack) ? 0 : DuelNonnaState.owlCooldownTicks
                            nonna.owlPhase = .idle
                            nonna.owlTimer = 0
                        }
                    }
                }
                arenaKitStates[i] = .nonna(nonna)

            case .midnight, .emperor, .legionKing, .monkeyKing, .none:
                break
            }
        }
    }

    private mutating func detonateInquisitorStigmata(attacker: Int) {
        let defender = 1 - attacker
        guard case .inquisitor(var inq) = arenaKitStates[attacker] else { return }
        let damage = scaledDamage(inq.stigmataFlashDamage)
        inq.dispelStigmata()
        inq.gainLight(18)
        arenaKitStates[attacker] = .inquisitor(inq)

        var target = fighters[defender]
        guard target.health > 0, target.invulnerable == 0 else { return }
        // Purging the Scourge + Sacred Euphoria: Stigmata flash burns ALL enemy resource gauges, heals Xu Xiao, and launches into JUGGLE!
        target.health = max(0, target.health - damage)
        target.energy = max(0, target.energy - DuelInquisitorState.stigmataEnergyBurn)
        if var defShogun = shogunStates[defender] {
            defShogun.shadowEnergy = max(0, defShogun.shadowEnergy - DuelInquisitorState.stigmataEnergyBurn)
            target.energy = defShogun.shadowEnergy
            shogunStates[defender] = defShogun
        }
        if case .midnight(var defMid) = arenaKitStates[defender] {
            defMid.shadowEnergy = max(0, defMid.shadowEnergy - DuelInquisitorState.stigmataEnergyBurn)
            arenaKitStates[defender] = .midnight(defMid)
        } else if case .nonna(var defNonna) = arenaKitStates[defender] {
            defNonna.flamePower = max(0, defNonna.flamePower - DuelInquisitorState.stigmataEnergyBurn)
            arenaKitStates[defender] = .nonna(defNonna)
        }
        if ruleset == .shadowArena && target.health > 0 {
            // True SF4 Juggle launch! (knockdown = 0 while airborne so Xu Xiao can juggle combo!)
            target.knockdown = 0
            target.stun = 38
            target.velocityY = 165
            target.juggleHits = 0
        } else {
            target.knockdown = 40
            target.stun = 24
        }
        target.lastHitZone = .high
        target.lastContactX = target.x
        target.lastContactY = target.y + 1500
        target.attack = nil
        target.guarding = false
        target.flash = 10
        fighters[defender] = target

        fighters[attacker].health = min(maximumHealth(attacker), fighters[attacker].health + (damage * 25) / 100)
        landedHits[attacker] += 1
        damageDealt[attacker] += damage
        hitStop = max(hitStop, 8)
        events.append(.inquisitorStigmataFlash(attacker: attacker, damage: damage))
        events.append(.hit(attacker: attacker, damage: damage))
    }

    private mutating func updateFighter(_ i: Int, input: Input, taps: Buttons, command: DuelWeaponCommand?) {
        if shogunStates[i] != nil {
            updateShogunCompanion(i, taps: taps, command: command)
        }
        let maxHP = maximumHealth(i)
        // Tick SF4 hero resource/state timers before action selection.
        var nonnaRecalledOwl = false
        switch arenaKitStates[i] {
        case .inquisitor(var inq):
            inq.rangedCooldown = max(0, inq.rangedCooldown - 1)
            inq.deliveranceCooldown = max(0, inq.deliveranceCooldown - 1)
            if inq.formOfLightTicks > 0 {
                inq.formOfLightTicks -= 1
                inq.lightPower = (inq.formOfLightTicks * DuelInquisitorState.maxLightPower) / DuelInquisitorState.formOfLightDurationTicks
            }
            let martyrdomThreshold = (maxHP * DuelInquisitorState.martyrdomThresholdHP) / 1000
            if fighters[i].health <= martyrdomThreshold && !inq.martyrdomUsed && fighters[i].health > 0 {
                inq.martyrdomUsed = true
                inq.martyrdomRestoreTicks = DuelInquisitorState.martyrdomRestoreDuration
            }
            if inq.martyrdomRestoreTicks > 0 {
                inq.martyrdomRestoreTicks -= 1
                inq.gainLight(1)
            }
            arenaKitStates[i] = .inquisitor(inq)
        case .nonna(var nonna):
            nonna.owlCooldown = max(0, nonna.owlCooldown - 1)
            nonna.ancientFuryTicks = max(0, nonna.ancientFuryTicks - 1)
            if nonna.flameFormTicks > 0 {
                nonna.flameFormTicks -= 1
                nonna.flamePower = (nonna.flameFormTicks * DuelNonnaState.maxFlamePower) / DuelNonnaState.flameFormMaxTicks
                if nonna.flameFormTicks == 0 {
                    // The Great Hearth: retain Flame block-break for one final strike!
                    nonna.empoweredStrikeReady = true
                }
            }
            // Manual Owl recall can be triggered at any moment while Owl is out or latched!
            if (taps.contains(.skill1) || command == .ranged) && (nonna.owlPhase == .latched || nonna.owlPhase == .outbound) {
                nonna.recallOwl()
                nonnaRecalledOwl = true
            }
            arenaKitStates[i] = .nonna(nonna)
        case .midnight(var mid):
            mid.shadowShiftTicks = max(0, mid.shadowShiftTicks - 1)
            mid.shadowFormTicks = max(0, mid.shadowFormTicks - 1)
            mid.blinkStanceTicks = max(0, mid.blinkStanceTicks - 1)
            mid.blinkCooldown = max(0, mid.blinkCooldown - 1)
            mid.rangedCooldown = max(0, mid.rangedCooldown - 1)
            arenaKitStates[i] = .midnight(mid)
        case .emperor(var emp):
            emp.rangedCooldown = max(0, emp.rangedCooldown - 1)
            emp.transformBurstTicks = max(0, emp.transformBurstTicks - 1)
            arenaKitStates[i] = .emperor(emp)
        case .legionKing(var lk):
            lk.chainCooldown = max(0, lk.chainCooldown - 1)
            lk.chainActiveTicks = max(0, lk.chainActiveTicks - 1)
            if lk.chainActiveTicks == 0 { lk.chainSnagged = false }
            lk.reviveAnimTicks = max(0, lk.reviveAnimTicks - 1)
            lk.shadowEmpoweredTicks = max(0, lk.shadowEmpoweredTicks - 1)
            arenaKitStates[i] = .legionKing(lk)
        case .monkeyKing(var mk):
            mk.ascensionCooldown = max(0, mk.ascensionCooldown - 1)
            mk.heavenlyAuraTicks = max(0, mk.heavenlyAuraTicks - 1)
            mk.pillarShowTicks = max(0, mk.pillarShowTicks - 1)
            if mk.ascensionTicks > 0 {
                mk.ascensionTicks -= 1
                mk.pillarShowTicks = max(mk.pillarShowTicks, 2)
                if mk.ascensionTicks == 0 {
                    mk.exitAscension()
                }
            }
            arenaKitStates[i] = .monkeyKing(mk)
        case .none:
            break
        }

        if guardRecoveryTicks[i] > 0 { guardRecoveryTicks[i] -= 1 }
        var f = fighters[i]
        let wasImpaled = f.isImpaled
        let wasBeingThrown = f.isBeingThrown
        let wasChainCaptured = f.isChainCaptured
        f.flash = max(0, f.flash - 1); f.invulnerable = max(0, f.invulnerable - 1)
        f.stun = max(0, f.stun - 1); f.walking = false; f.movementDirection = 0
        if f.frozenTicks > 0 {
            f.frozenTicks -= 1
            f.stun = max(f.stun, 1)
            f.guarding = false
            if f.frozenTicks > 0 {
                if wasImpaled {
                    f.movementDirection = -3
                } else if wasBeingThrown {
                    f.movementDirection = -4
                } else if wasChainCaptured {
                    f.movementDirection = -5
                }
            }
        }
        // Legion King Dark Incarnation opening rise lock: hold invulnerable rising stance for the
        // first 18 ticks so Xu Xiao doesn't slide around while visually rising from death!
        if case .legionKing(let lk) = arenaKitStates[i],
           lk.reviveAnimTicks > DuelLegionKingState.darkIncarnationInvulnerableTicks - 18 {
            f.facing = fighters[1 - i].x >= f.x ? 1 : -1
            f.velocityX = 0
            f.walking = false
            f.movementDirection = 0
            f.guarding = false
            f.attack = nil
            f.energy = lk.shadowEnergy
            fighters[i] = f
            return
        }
        // Monkey King Ascension Perch: hold Sun Deng atop the Jingu Pillar and dispatch Plunge / Back-Vault / Pillar Slam / Dismount!
        if case .monkeyKing(var mk) = arenaKitStates[i], mk.isPerchedOnPillar {
            if f.stun > 0 || f.knockdown > 0 || f.frozenTicks > 0 || f.health <= 0 {
                mk.exitAscension()
                arenaKitStates[i] = .monkeyKing(mk)
            } else {
                f.facing = fighters[1 - i].x >= f.x ? 1 : -1
                f.y = DuelMonkeyKingState.ascensionPerchHeightMM
                f.velocityY = 0
                f.velocityX = 0
                f.guarding = false
                f.energy = mk.shadowEnergy
                let wantsPlunge = taps.contains(.light) || taps.contains(.heavy) || taps.contains(.skill1) ||
                    command == .weapon || command == .weaponForward || command == .heavy ||
                    command == .weaponUp || command == .weaponDown || command == .kick ||
                    command == .kickForward || command == .kickUp || command == .kickDown
                let wantsBackVaultStrike = command == .weaponBack || command == .kickBack
                let wantsSlam = taps.contains(.ultimate) || taps.contains(.skill2) || command == .shadow
                let wantsDismount = input.move == -f.facing || input.vertical < 0
                if wantsSlam {
                    mk.exitAscension(keepPillarTicks: 30)
                    let fullShadowEmpower = mk.shadowEnergy >= DuelMonkeyKingState.maxShadowEnergy
                    if fullShadowEmpower {
                        mk.shadowEnergy = 0
                    } else {
                        // Honest SF4 cooldown penalty when firing Heavenly Pillar off Ascension without full Shadow Energy!
                        mk.ascensionCooldown = max(mk.ascensionCooldown, 330)
                    }
                    f.energy = mk.shadowEnergy
                    f.attack = Attack(move: .monkeyHeavenlyPillar, chargeTicks: fullShadowEmpower ? 1 : 0)
                    f.y = 1120
                    f.velocityY = -28
                    arenaKitStates[i] = .monkeyKing(mk)
                } else if wantsBackVaultStrike {
                    // Authentic SF4 Monkey King Back-Ascension Vault Strike: brief evasive back-hop then counter-plunge!
                    mk.exitAscension(keepPillarTicks: 20)
                    arenaKitStates[i] = .monkeyKing(mk)
                    f.attack = Attack(move: .monkeyAscensionPlunge, chargeTicks: 1)
                    f.y = 1480
                    f.velocityX = -f.facing * 45
                    f.velocityY = -12
                } else if wantsPlunge {
                    mk.exitAscension(keepPillarTicks: 20)
                    arenaKitStates[i] = .monkeyKing(mk)
                    f.attack = Attack(move: .monkeyAscensionPlunge)
                    f.y = 1480
                    f.velocityY = -12
                } else if wantsDismount {
                    mk.exitAscension()
                    arenaKitStates[i] = .monkeyKing(mk)
                    f.x = min(Self.rightWall, max(Self.leftWall, f.x - f.facing * 260))
                    f.y = 1540
                    f.velocityY = -36
                }
                fighters[i] = f
                return
            }
        }
        // Velocity-based sliding knockback + floor friction + Wall-Splat (runs cleanly AFTER hitStop releases!)
        if ruleset == .shadowArena && f.velocityX != 0 {
            let nextX = f.x + f.velocityX
            let hitLeftWall = nextX <= Self.leftWall && f.velocityX < 0
            let hitRightWall = nextX >= Self.rightWall && f.velocityX > 0
            f.x = min(Self.rightWall, max(Self.leftWall, nextX))
            if (hitLeftWall || hitRightWall) && abs(f.velocityX) >= 110 && (f.stun > 0 || f.knockdown > 20 || f.y > 0) && f.health > 0 {
                // Authentic SF4 Wall-Splat: slam into courtyard boundary -> bounce into juggle!
                let bounceSign = hitLeftWall ? 1 : -1
                f.velocityX = bounceSign * 42
                f.velocityY = max(f.velocityY, 125)
                f.stun = max(f.stun, 34)
                f.knockdown = 0
                f.juggleHits = 0
                f.attack = nil
                f.guarding = false
                hitStop = max(hitStop, 6)
                events.append(.wallSplat(defender: i))
            } else {
                let friction = f.y > 0 ? 10 : 34
                if abs(f.velocityX) <= friction { f.velocityX = 0 }
                else { f.velocityX += (f.velocityX > 0 ? -friction : friction) }
            }
        }
        if f.knockdown > 0 {
            if ruleset == .shadowArena && f.health > 0 && f.y == 0 && f.knockdown <= 24 && f.attack == nil {
                let wantsWakeupKick: Bool = {
                    guard let cmd = command else { return false }
                    switch cmd {
                    case .kick, .kickForward, .kickUp, .kickDown, .kickBack: return true
                    default: return false
                    }
                }()
                let rollDir = input.dashDirection != 0 ? input.dashDirection : (input.vertical < 0 ? input.move : 0)
                if wantsWakeupKick {
                    f.knockdown = 0; f.stun = 0; f.guarding = false
                    // Covers full 12f calibrated startup cleanly against meaties without post-hit god-mode!
                    f.invulnerable = max(f.invulnerable, 13)
                    f.facing = fighters[1 - i].x >= f.x ? 1 : -1
                    f.attack = Attack(move: .wakeupKick)
                } else if rollDir != 0 {
                    // Authentic SF4 Wake-up Roll: explicit Down+Forward/Back OR Double-Tap Forward/Back during knockdown!
                    f.knockdown = 0; f.stun = 0; f.guarding = false
                    f.invulnerable = max(f.invulnerable, 18)
                    f.facing = fighters[1 - i].x >= f.x ? 1 : -1
                    let rollMove: Move = (rollDir == f.facing) ? .rollForward : .rollBack
                    f.attack = Attack(move: rollMove)
                    let dir = rollMove == .rollForward ? f.facing : -f.facing
                    f.x = min(Self.rightWall, max(Self.leftWall, f.x + dir * 86))
                    f.movementDirection = dir
                } else {
                    f.knockdown -= 1; f.guarding = false
                    // Authentic SF4 okizeme: brief 2f standup transition + immediate guard readiness (NO 20f god-mode!)
                    if f.knockdown == 0 { f.invulnerable = max(f.invulnerable, 2) }
                }
            } else {
                f.knockdown -= 1; f.guarding = false
                if f.knockdown == 0 { f.invulnerable = ruleset == .shadowArena ? max(f.invulnerable, 2) : 20 }
            }
        }
        if f.stun == 0 && f.knockdown == 0 && f.y == 0 && f.frozenTicks == 0 {
            comboCount[1 - i] = 0
            f.juggleHits = 0
        }
        if !f.isImpaled && !f.isBeingThrown && !f.isChainCaptured && (f.y > 0 || f.velocityY > 0) {
            f.y = max(0, f.y + f.velocityY); f.velocityY -= Self.gravity
            if f.y == 0 {
                f.velocityY = 0
                if ruleset == .shadowArena {
                    let keepDiveAttack = f.attack?.move == .monkeyAscensionPlunge ||
                        f.attack?.move == .monkeyHeavenlyPillar ||
                        f.attack?.move == .legionAbyssJudgement ||
                        f.attack?.move == .monkeySkyShatter
                    if !keepDiveAttack, var airAtk = f.attack {
                        let airData = moveData(forFighter: i, move: airAtk.move, chargeTicks: airAtk.chargeTicks)
                        let midSwingAir = (airAtk.move == .weaponDown || airAtk.move == .kickUp) &&
                            !airAtk.connected && airAtk.age >= 1 && airAtk.age < airData.startup + airData.active
                        if midSwingAir {
                            // Carry diving jump-in strike cleanly into touchdown overhead impact frames instead of silently deleting it!
                            airAtk.spawned = true
                            airAtk.age = max(airAtk.age, airData.startup)
                            f.attack = airAtk
                        } else {
                            f.attack = nil
                        }
                    }
                    if f.juggleHits > 0 || f.stun > 0 {
                        // Hard knockdown upon hitting ground after an airborne juggle!
                        f.knockdown = max(f.knockdown, 28)
                        f.juggleHits = 0
                    }
                    guardRecoveryTicks[i] = max(guardRecoveryTicks[i], 4)
                }
            }
        }
        if f.parryWindowTicks > 0 { f.parryWindowTicks -= 1 }
        if f.parryCooldownTicks > 0 { f.parryCooldownTicks -= 1 }
        if f.evadeWindowTicks > 0 { f.evadeWindowTicks -= 1 }
        if f.evadeCooldownTicks > 0 { f.evadeCooldownTicks -= 1 }
        if f.parryEmpowerTicks > 0 { f.parryEmpowerTicks -= 1 }
        if f.attack == nil { f.facing = fighters[1 - i].x >= f.x ? 1 : -1 }
        let isChargingShogunHeavy = (shogunStates[i]?.heavyChargeTicks ?? 0) > 0
        let wantsManualCrouch = ruleset == .shadowArena && input.vertical < 0 && input.move == 0 &&
            command == nil && taps.isEmpty && input.dashDirection == 0 && !isChargingShogunHeavy &&
            f.y == 0 && f.attack == nil && f.stun == 0 && f.knockdown == 0 && f.frozenTicks == 0
        if ruleset == .shadowArena {
            let practiceStandDummy = mode == .practice && practiceDummyMode == .stand && i == 1
            let standingOrBack = input.move == 0 || input.move == -f.facing
            let noActionIntent = command == nil && taps.isEmpty && (input.vertical == 0 || wantsManualCrouch) &&
                input.dashDirection == 0 && !isChargingShogunHeavy
            let autoBlockReady = !practiceStandDummy && standingOrBack && noActionIntent && guardRecoveryTicks[i] == 0
            // Maintain active block-stun guard even when buffering a directional counter-attack (never drops mid-string!).
            let inBlockStun = f.guarding && f.stun > 0
            let maintainBlockStun = inBlockStun
            let canDefendOrParry = f.y == 0 && f.attack == nil &&
                (f.stun == 0 || f.guarding) && f.knockdown == 0 && f.frozenTicks == 0
            // Active Perfect Parry window opens on a crisp fresh Guard tap OR fresh Back-pull edge (8 ticks = 133ms),
            // including DURING blockstun (ignoring dashDirection so double-tapping Back still parries Hit 2!),
            // and resets cleanly while busy so early Back-pull arms Frame-1 parry on recovery!
            let defendBackIntent = input.move == -f.facing &&
                (inBlockStun ? (command == nil && taps.isEmpty && !isChargingShogunHeavy) : noActionIntent)
            let activeDefendIntent = canDefendOrParry && (input.guardHeld || defendBackIntent)
            let freshDefendEdge = activeDefendIntent && !previousDefendIntent[i]
            previousDefendIntent[i] = activeDefendIntent
            if freshDefendEdge && f.parryCooldownTicks == 0 {
                f.parryWindowTicks = Self.perfectParryWindowTicks
                f.parryCooldownTicks = Self.perfectParryCooldownTicks
            }
            f.guarding = (input.guardHeld || autoBlockReady || maintainBlockStun) && canDefendOrParry
            if wantsManualCrouch {
                f.walking = false
                f.movementDirection = -2
            }
            // Guard Integrity / Posture recovery (pauses while actively blocking, during blockstun, whiff recovery, and impact flash so sustained pressure breaks guard!).
            if !inBlockStun && guardRecoveryTicks[i] == 0 && f.flash == 0 {
                let ironWillBoost = hasRelic(.ironWill, side: i) && f.health * 100 <= maximumHealth(i) * 35
                let baseRegen = f.guarding ? 0 : 4
                f.guardMeter = min(1000, f.guardMeter + (ironWillBoost ? baseRegen * 2 : baseRegen))
            }
        } else {
            f.guarding = input.guardHeld && f.y == 0 && f.attack == nil &&
                (f.stun == 0 || f.guarding) && f.knockdown == 0
            if !f.guarding { f.guardMeter = min(1000, f.guardMeter + 3) }
        }
        if let shogun = shogunStates[i] {
            f.energy = shogun.shadowEnergy
        } else if case .emperor(let emp) = arenaKitStates[i] {
            f.energy = emp.shadowEnergy
        } else if case .legionKing(let lk) = arenaKitStates[i] {
            f.energy = lk.shadowEnergy
        } else if case .monkeyKing(let mk) = arenaKitStates[i] {
            f.energy = mk.shadowEnergy
        } else {
            if frame % 12 == 0 { f.energy = min(100, f.energy + 1) }
        }
        if f.stun > 0 || f.knockdown > 0 || f.guarding || f.y > 0 || f.frozenTicks > 0 {
            shogunStates[i]?.heavyChargeTicks = 0
        }
        if f.stun == 0 && f.knockdown == 0 && f.frozenTicks == 0 {
            if let rollAtk = f.attack, rollAtk.move.isRoll {
                let wantsShadowCancel = ruleset == .shadowArena && rollAtk.age >= 16 && f.y == 0 &&
                    (taps.contains(.ultimate) || command == .shadow)
                let canShadowCancelRoll: Bool = {
                    guard wantsShadowCancel else { return false }
                    if let s = shogunStates[i] { return s.canUseShadowAbility }
                    switch arenaKitStates[i] {
                    case .emperor(let e): return e.canTransformToBeast || e.canCastBeastShadow
                    case .legionKing(let lk): return lk.canCastShadowAbility
                    case .monkeyKing(let mk): return mk.canCastHeavenlyPillar
                    case .inquisitor(let inq): return inq.canEnterFormOfLight || inq.canCastDeliverance
                    case .nonna(let n): return n.canEnterFlameForm
                    case .midnight(let m): return m.canUseRemoval
                    case .none: return false
                    }
                }()
                if canShadowCancelRoll {
                    f.attack = nil
                    f.facing = fighters[1 - i].x >= f.x ? 1 : -1
                } else {
                    let rollActiveTicks = ruleset == .shadowArena ? 23 : 14
                    let rollStep = ruleset == .shadowArena ? 76 : 125
                    if rollAtk.age < rollActiveTicks {
                        let dir = rollAtk.move == .rollForward ? f.facing : -f.facing
                        f.x = min(Self.rightWall, max(Self.leftWall, f.x + dir * rollStep))
                        f.movementDirection = dir
                    }
                    fighters[i] = f
                    return
                }
            }
            // Active Dash Forward / Bypass Hop (cancelable into Dash-Grab or attack!) / Dash Back (nimble hop)
            if let dashAtk = f.attack, dashAtk.move.isDash {
                let cancelAge = 4
                let canCancelDash = dashAtk.move == .dashForward && dashAtk.age >= cancelAge && (command != nil || !taps.isEmpty)
                if canCancelDash {
                    f.attack = nil
                    f.facing = fighters[1 - i].x >= f.x ? 1 : -1
                } else {
                    let dashActiveTicks = ruleset == .shadowArena ? 14 : 10
                    if dashAtk.age < dashActiveTicks {
                        let dir = dashAtk.move == .dashForward ? f.facing : -f.facing
                        let bypassStep = (dashAtk.move == .dashForward && f.invulnerable > 0) ? 96 : 86
                        let step = ruleset == .shadowArena
                            ? (dashAtk.move == .dashForward ? bypassStep : 82)
                            : (dashAtk.move == .dashForward ? 150 : 145)
                        f.x = min(Self.rightWall, max(Self.leftWall, f.x + dir * step))
                        f.movementDirection = dir
                    }
                    fighters[i] = f
                    return
                }
            }
            // Double-tap Dash Forward (or close-range SF4 Bypass Hop behind turtling foe!) / Back-Hop trigger!
            // Also allows canceling Wu Yong's heavy charge stance with an evasive Back-Dash!
            let canDashCancelCharge = !isChargingShogunHeavy || input.dashDirection == -f.facing
            if ruleset == .shadowArena && f.y == 0 && f.attack == nil && canDashCancelCharge && input.dashDirection != 0 {
                if isChargingShogunHeavy { shogunStates[i]?.heavyChargeTicks = 0 }
                // Midnight Precise Shift: Back-Dash while phased blinks cleanly away!
                if case .midnight(var mid) = arenaKitStates[i], mid.isPhasedOut, input.dashDirection == -f.facing {
                    f.x = min(Self.rightWall, max(Self.leftWall, f.x - f.facing * 1450))
                    mid.shadowShiftTicks = 0
                    arenaKitStates[i] = .midnight(mid)
                }
                let dashMove: Move = (input.dashDirection == f.facing) ? .dashForward : .dashBack
                let closeBypass = dashMove == .dashForward && abs(fighters[1 - i].x - f.x) <= 1220 &&
                    fighters[1 - i].y == 0 && fighters[1 - i].knockdown == 0
                f.guarding = false
                if dashMove == .dashBack || closeBypass {
                    let bonus = hasRelic(.windStep, side: i) ? 4 : 0
                    f.invulnerable = max(f.invulnerable, (closeBypass ? 12 : 10) + bonus)
                    if f.evadeCooldownTicks == 0 {
                        f.evadeWindowTicks = Self.perfectEvadeWindowTicks + (bonus > 0 ? 3 : 0)
                        f.evadeCooldownTicks = Self.perfectEvadeCooldownTicks
                    }
                }
                f.attack = Attack(move: dashMove)
                let dir = dashMove == .dashForward ? f.facing : -f.facing
                f.x = min(Self.rightWall, max(Self.leftWall, f.x + dir * (closeBypass ? 125 : (dashMove == .dashForward ? 108 : 102))))
                f.movementDirection = dir
                fighters[i] = f
                return
            }
            if ruleset == .shadowArena && f.y == 0 && f.attack == nil && guardRecoveryTicks[i] == 0 &&
                input.vertical < 0 && input.move != 0 && command == nil && taps.isEmpty {
                if isChargingShogunHeavy { shogunStates[i]?.heavyChargeTicks = 0 }
                let rollMove: Move = (input.move == f.facing) ? .rollForward : .rollBack
                f.guarding = false
                let bonus = hasRelic(.windStep, side: i) ? 4 : 0
                f.invulnerable = max(f.invulnerable, 16 + bonus)
                if f.evadeCooldownTicks == 0 {
                    f.evadeWindowTicks = Self.perfectEvadeWindowTicks + (bonus > 0 ? 3 : 0)
                    f.evadeCooldownTicks = Self.perfectEvadeCooldownTicks
                }
                f.attack = Attack(move: rollMove)
                let dir = rollMove == .rollForward ? f.facing : -f.facing
                f.x = min(Self.rightWall, max(Self.leftWall, f.x + dir * 86))
                f.movementDirection = dir
                fighters[i] = f
                return
            }
            if taps.contains(.jump) && f.y == 0 && f.attack == nil {
                shogunStates[i]?.heavyChargeTicks = 0
                let backAtLeftWall = f.facing > 0 && f.x <= Self.leftWall + 460
                let backAtRightWall = f.facing < 0 && f.x >= Self.rightWall - 460
                // Authentic SF4 Wall-Jump: agile heroes (Wu Yong, Liu Quanwei, Sun Deng; NOT heavy-armored Legion Xu Xiao)
                // can kick off the arena wall when cornered to vault over pressure!
                if ruleset == .shadowArena && f.hero != .gale && input.move == -f.facing && (backAtLeftWall || backAtRightWall) {
                    f.velocityY = 265
                    f.velocityX = f.facing * 155
                    f.invulnerable = max(f.invulnerable, 10)
                    f.guarding = false
                    events.append(.jumped(player: i))
                } else {
                    f.velocityY = Self.jumpVelocity
                    if ruleset == .shadowArena && input.move == f.facing {
                        f.velocityX = f.facing * 68
                    }
                    f.guarding = false; events.append(.jumped(player: i))
                }
            }
            let defensiveBackWalk = ruleset == .shadowArena && f.guarding && f.attack == nil && input.move == -f.facing
            let canActOutOfManualGuard = ruleset == .shadowArena && f.guarding && f.stun == 0 && (command != nil || !taps.isEmpty)
            if defensiveBackWalk && !canActOutOfManualGuard {
                let isMidPhased = midnightState(i)?.isPhasedOut == true
                let isHumanLiu = f.hero == .liu && emperorState(i)?.isBeastForm != true
                let baseSpeed = isMidPhased ? DuelMidnightState.preciseShiftSpeed : (f.hero == .gale ? 38 : f.hero == .wuYong ? 40 : isHumanLiu ? 46 : f.hero == .ember ? 44 : 42)
                let backSpeed = (baseSpeed * 78) / 100
                f.x += input.move * backSpeed
                f.walking = true
                f.movementDirection = input.move
            } else if !f.guarding || canActOutOfManualGuard {
                if canActOutOfManualGuard { f.guarding = false }
                let isChargingHeavy = (shogunStates[i]?.heavyChargeTicks ?? 0) > 0
                let isMidPhased = midnightState(i)?.isPhasedOut == true
                let isHumanLiu = f.hero == .liu && emperorState(i)?.isBeastForm != true
                let heroWalkSpeed = ruleset == .shadowArena
                    ? (f.hero == .gale ? 38 : f.hero == .wuYong ? 40 : isHumanLiu ? 46 : f.hero == .ember ? 44 : 42)
                    : (f.hero == .gale ? 66 : f.hero == .wuYong ? 70 : f.hero == .ember ? 76 : 74)
                let baseSpeed = isMidPhased ? DuelMidnightState.preciseShiftSpeed : heroWalkSpeed
                // Plant boots solidly during grounded Shadow Arena swings (zero mid-swing ice-skating!),
                // while preserving horizontal air-control momentum during airborne jump-in attacks!
                let speed = (ruleset == .shadowArena && f.attack != nil && f.y == 0) ? 0 : (baseSpeed * (f.attack == nil ? 10 : 4) / 10)
                if f.attack?.move != .ultimate && !isChargingHeavy && speed > 0 {
                    f.x += min(1, max(-1, input.move)) * speed; f.walking = input.move != 0
                    f.movementDirection = min(1, max(-1, input.move))
                }
                let foe = fighters[1 - i]
                // Midnight Precise Shift: attacking/forward-striking while phased teleports right onto the opponent!
                if ruleset == .shadowArena && f.attack == nil && f.y == 0,
                   case .midnight(var mid) = arenaKitStates[i], mid.isPhasedOut,
                   (command != nil || !taps.isEmpty) && command != .ranged && !taps.contains(.skill1) && !taps.contains(.jump) {
                    let targetX = foe.x - f.facing * 740
                    f.x = min(Self.rightWall, max(Self.leftWall, targetX))
                    mid.shadowShiftTicks = 0
                    arenaKitStates[i] = .midnight(mid)
                }
                let absDist = abs(foe.x - f.x)
                var canCloseThrow = canExecuteCloseThrow(side: i, actor: f)
                // SF4 Cancel Tree:
                // 1) Shadow abilities cancel cleanly right after active frames (on hit, block, OR whiff) so ultimates always respond immediately!
                // 2) Clean hit-confirmed jab/cross -> directional weapon or kick cancel for expressive SF4 strings.
                // 3) SF4 Feint / Stagger Back-Hop cancel after jab/cross active frames to bait counter-pokes!
                if let attack = f.attack, ruleset == .shadowArena, f.y == 0 {
                    let data = moveData(forFighter: i, move: attack.move, chargeTicks: attack.chargeTicks)
                    let inRecovery = attack.age >= data.startup + data.active
                    let inLinkWindow = inRecovery && attack.age < data.startup + data.active + max(8, data.recovery / 2)
                    if inRecovery && !data.isShadow && !data.isThrow && !attack.move.isRoll && !attack.move.isDash {
                        let wantsShadow = (taps.contains(.ultimate) || command == .shadow) && f.velocityY == 0
                        let canCancelShadow: Bool = {
                            guard wantsShadow else { return false }
                            if let s = shogunStates[i] { return s.canUseShadowAbility }
                            switch arenaKitStates[i] {
                            case .emperor(let e): return e.canTransformToBeast || e.canCastBeastShadow
                            case .legionKing(let lk): return lk.canCastShadowAbility
                            case .monkeyKing(let mk): return mk.canCastHeavenlyPillar
                            case .inquisitor(let inq): return inq.canEnterFormOfLight || inq.canCastDeliverance
                            case .nonna(let n): return n.canEnterFlameForm
                            case .midnight(let m): return m.canUseRemoval
                            case .none: return false
                            }
                        }()
                        let isLightContact = attack.connected && inLinkWindow && (attack.move == .jab || attack.move == .cross)
                        let isDirWeaponHitConfirm = attack.connected && inLinkWindow && !foe.guarding &&
                            (attack.move == .weaponForward || attack.move == .weaponBack)
                        let isKickHitConfirm = attack.connected && inLinkWindow && attack.move == .kick && !foe.guarding
                        let wantsLinkFollowup: Bool = {
                            guard let cmd = command else { return false }
                            if isLightContact && !foe.guarding {
                                switch cmd {
                                case .weaponForward, .weaponUp, .weaponDown, .weaponBack, .kick, .kickForward, .kickDown, .heavy, .ranged:
                                    return true
                                default:
                                    return false
                                }
                            }
                            if isLightContact && foe.guarding {
                                // Authentic SF4 blockstring mixup: cancel blocked jab/cross into low sweep or spacing retreat!
                                switch cmd {
                                case .weaponDown, .weaponBack, .kickDown:
                                    return true
                                default:
                                    return false
                                }
                            }
                            if isDirWeaponHitConfirm && cmd == .ranged {
                                return true
                            }
                            if isKickHitConfirm {
                                switch cmd {
                                case .weapon, .weaponForward, .weaponDown, .weaponUp:
                                    return true
                                default:
                                    return false
                                }
                            }
                            return false
                        }()
                        let wantsBackHopCancel = inLinkWindow && (attack.move == .jab || attack.move == .cross) &&
                            input.dashDirection == -f.facing
                        if wantsBackHopCancel {
                            f.attack = Attack(move: .dashBack)
                            f.guarding = false
                            f.invulnerable = max(f.invulnerable, 10)
                            f.x = min(Self.rightWall, max(Self.leftWall, f.x - f.facing * 86))
                            f.movementDirection = -f.facing
                            fighters[i] = f
                            return
                        }
                        if canCancelShadow || wantsLinkFollowup {
                            f.attack = nil
                            canCloseThrow = false
                        }
                    }
                }
                if var attack = f.attack {
                    let data = moveData(forFighter: i, move: attack.move, chargeTicks: attack.chargeTicks)
                    let minQueueAge = ruleset == .shadowArena ? max(2, data.startup - 4) : data.startup
                    if (taps.contains(.light) || command == .weapon) && attack.age >= minQueueAge && attack.age < data.duration &&
                        (attack.move == .jab || attack.move == .cross) { attack.comboQueued = true }
                    f.attack = attack
                } else if ruleset == .shadowArena && f.y > 0 {
                    if let cmd = command {
                        switch cmd {
                        case .kick, .kickForward, .kickUp, .kickDown, .kickBack:
                            f.attack = Attack(move: .kickUp, spawned: true)
                        case .weapon, .weaponForward, .weaponUp, .weaponDown, .weaponBack, .heavy:
                            f.attack = Attack(move: .weaponDown, spawned: true)
                        case .ranged, .shadow:
                            break
                        }
                    }
                } else if var shogun = shogunStates[i] {
                    let t = talent(for: i)
                    let wantsShadowNow = (taps.contains(.ultimate) || command == .shadow) && shogun.canUseShadowAbility && f.y == 0 && f.velocityY == 0
                    if wantsShadowNow {
                        shogun.heavyChargeTicks = 0
                        let wantsPhase2Input = input.vertical > 0 || (input.move == 0 && input.vertical == 0)
                        let canShunGoku = ruleset == .shadowArena && wantsPhase2Input &&
                            (shogun.shadowPhase == .cataclysm || (shogun.shadowPhase == .shadowForm && shogun.shadowEnergy >= 60))
                        if canShunGoku {
                            f.attack = Attack(move: .shogunShunGokuSatsu, chargeTicks: f.facing)
                            f.invulnerable = max(f.invulnerable, 38)
                            shogun.shadowAbilityCooldown = 140
                            if shogun.shadowPhase == .shadowForm {
                                shogun.shadowEnergy = max(0, shogun.shadowEnergy - 60)
                                if shogun.shadowEnergy < 20 { shogun.shadowPhase = .normal }
                                f.energy = shogun.shadowEnergy
                            }
                        } else {
                            let shadowMove: Move = (input.move == -f.facing || input.vertical != 0) ? .shogunDespotism : .shogunFierceReprisal
                            f.attack = Attack(move: shadowMove)
                            shogun.shadowAbilityCooldown = ruleset == .shadowArena ? 110 : DuelShogunState.shadowAbilityCooldownTicks
                            if ruleset == .shadowArena && shogun.shadowPhase == .shadowForm {
                                shogun.shadowEnergy = max(0, shogun.shadowEnergy - 20)
                                if shogun.shadowEnergy < 20 {
                                    shogun.shadowPhase = .normal
                                }
                                f.energy = shogun.shadowEnergy
                            }
                        }
                        f.walking = false
                    } else if shogun.heavyChargeTicks > 0 {
                        if input.heavyHeld && shogun.heavyChargeTicks < DuelShogunState.heavyMaxChargeTicks {
                            shogun.heavyChargeTicks += 1
                            if t.tier1 == .left && shogun.heavyChargeTicks % 4 == 0 && shogun.heavyChargeTicks < DuelShogunState.heavyMaxChargeTicks {
                                shogun.heavyChargeTicks += 1
                            }
                            f.walking = false; f.movementDirection = 0
                        } else {
                            f.attack = Attack(move: .heavy, chargeTicks: shogun.heavyChargeTicks)
                            shogun.heavyChargeTicks = 0
                        }
                    } else if (taps.contains(.skill1) || command == .kickForward) && shogun.canUseRuthlessKick && f.y == 0 {
                        f.attack = Attack(move: command == .kickForward ? .kickForward : .skill1)
                        let baseCd = DuelShogunState.ruthlessKickCooldownTicks
                        shogun.ruthlessKickCooldown = t.tier2 == .right ? (baseCd * 70) / 100 : baseCd
                    } else if taps.contains(.heavy) || command == .heavy {
                        if input.heavyHeld && f.y == 0 {
                            shogun.heavyChargeTicks = command == .heavy ? DuelWeaponInput.longPressTicks : 1
                            f.walking = false; f.movementDirection = 0
                        } else {
                            f.attack = Attack(move: .heavy, chargeTicks: command == .heavy ? DuelWeaponInput.longPressTicks : 0)
                        }
                    } else if let cmd = command {
                        switch cmd {
                        case .weapon: f.attack = Attack(move: .jab)
                        case .weaponForward: f.attack = Attack(move: canCloseThrow ? .throwForward : .weaponForward)
                        case .weaponBack: f.attack = Attack(move: canCloseThrow ? .throwBack : .weaponBack)
                        case .weaponUp: f.attack = Attack(move: .weaponUp)
                        case .weaponDown: f.attack = Attack(move: .weaponDown)
                        case .kick: f.attack = Attack(move: .kick)
                        case .kickForward: f.attack = Attack(move: shogun.canUseRuthlessKick ? .kickForward : .kick)
                        case .kickUp: f.attack = Attack(move: .kickUp)
                        case .kickDown: f.attack = Attack(move: .kickDown)
                        case .kickBack: f.attack = Attack(move: .kickBack)
                        case .heavy, .shadow, .ranged: break
                        }
                    } else if taps.contains(.light) {
                        f.attack = Attack(move: .jab)
                    }
                    shogunStates[i] = shogun
                } else {
                    var move: Move?
                    let hotBloodThreshold = (maxHP * DuelNonnaState.hotBloodThresholdHP) / 1000
                    // 1. Hero-specific Ultimate / Form / Directional Shadow 搓招
                    // Phase-2 Ultimates fire cleanly on Neutral Shadow OR Up+Shadow right under the right thumb;
                    // directional Forward/Back/Down + Shadow still access every classic Shadow art!
                    if (taps.contains(.ultimate) || command == .shadow) && f.y == 0 && f.velocityY == 0 {
                        let wantsPhase2Input = input.vertical > 0 || (input.move == 0 && input.vertical == 0)
                        if case .emperor(var emp) = arenaKitStates[i] {
                            if emp.canTransformToBeast {
                                move = .emperorTransform
                                f.invulnerable = max(f.invulnerable, 16)
                                f.walking = false
                            } else if emp.canCastBeastShadow {
                                emp.shadowEnergy = 0
                                arenaKitStates[i] = .emperor(emp)
                                f.energy = 0
                                if ruleset == .shadowArena && wantsPhase2Input {
                                    move = .emperorVoidCataclysm
                                    f.invulnerable = max(f.invulnerable, 28)
                                } else if input.move * f.facing > 0 && input.vertical == 0 {
                                    // Directional Shadow Beast arts: Forward+Shadow = Rift-Claw Lunge (.skill2), Down/Back+Shadow = Shadow Leap!
                                    move = .skill2
                                    f.velocityX = f.facing * 128
                                } else {
                                    move = .emperorBeastShadowJump
                                }
                                f.walking = false
                            }
                        } else if case .legionKing(var lk) = arenaKitStates[i] {
                            if lk.canCastShadowAbility {
                                lk.shadowEnergy = 0
                                arenaKitStates[i] = .legionKing(lk)
                                f.energy = 0
                                if ruleset == .shadowArena && wantsPhase2Input {
                                    move = .legionAbyssJudgement
                                    f.invulnerable = max(f.invulnerable, 28)
                                } else {
                                    let explicitForward = input.move * f.facing > 0 && input.vertical >= 0
                                    let wantsDown = !explicitForward && (input.vertical < 0 || foe.knockdown > 0)
                                    move = wantsDown ? .legionShadowDown : .legionShadowForward
                                }
                                f.walking = false
                            }
                        } else if case .monkeyKing(var mk) = arenaKitStates[i] {
                            if mk.canCastHeavenlyPillar {
                                mk.shadowEnergy = 0
                                mk.pillarX = f.x
                                mk.pillarShowTicks = wantsPhase2Input ? 44 : 34
                                if wantsPhase2Input {
                                    mk.heavenlyAuraTicks = max(mk.heavenlyAuraTicks, 360)
                                }
                                arenaKitStates[i] = .monkeyKing(mk)
                                f.energy = 0
                                if ruleset == .shadowArena && wantsPhase2Input {
                                    move = .monkeySkyShatter
                                    f.invulnerable = max(f.invulnerable, 28)
                                } else {
                                    move = .monkeyHeavenlyPillar
                                }
                                f.walking = false
                            }
                        } else if taps.contains(.ultimate) && f.hero == .liu && f.energy == 100 {
                            move = .ultimate; f.energy = 0; f.walking = false
                        } else if case .inquisitor(var inq) = arenaKitStates[i] {
                            if inq.isInFormOfLight {
                                move = .inquisitorLightSpin
                                f.invulnerable = max(f.invulnerable, 16)
                            } else if inq.canEnterFormOfLight {
                                inq.enterFormOfLight()
                                arenaKitStates[i] = .inquisitor(inq)
                                f.invulnerable = max(f.invulnerable, DuelInquisitorState.entryInvulnerableTicks)
                                events.append(.inquisitorFormOfLight(fighter: i))
                                triggerNonnaAncientFury(against: i)
                            } else if command == .shadow {
                                if ruleset == .shadowArena && inq.canCastDeliverance {
                                    inq.deliveranceCooldown = DuelInquisitorState.deliveranceCooldownTicks
                                    arenaKitStates[i] = .inquisitor(inq)
                                    move = .skill2
                                } else if ruleset == .laboratory && f.energy >= 45 {
                                    move = .skill2; f.energy -= 45
                                }
                            }
                        } else if case .nonna(var nonna) = arenaKitStates[i] {
                            if nonna.canEnterFlameForm {
                                nonna.enterFlameForm()
                                arenaKitStates[i] = .nonna(nonna)
                                if f.health <= hotBloodThreshold {
                                    f.invulnerable = max(f.invulnerable, 22)
                                }
                                events.append(.nonnaFlameForm(fighter: i))
                            } else if ruleset == .shadowArena && nonna.isInFlameForm && !nonna.wolfActive {
                                nonna.summonWolf(from: f.x, facing: f.facing)
                                arenaKitStates[i] = .nonna(nonna)
                            } else if command == .shadow && ruleset == .laboratory && f.energy == 100 && absDist <= 1050 {
                                move = .ultimate; f.energy = 0; f.walking = false
                            }
                        } else if case .midnight(var mid) = arenaKitStates[i] {
                            let wantsBlink = input.move == -f.facing || input.vertical < 0
                            if ruleset == .shadowArena {
                                if wantsBlink && mid.canUseBlink {
                                    mid.shadowEnergy = max(0, mid.shadowEnergy - DuelMidnightState.blinkShadowCost)
                                    mid.blinkStanceTicks = DuelMidnightState.blinkStanceDurationTicks
                                    mid.blinkCooldown = DuelMidnightState.blinkCooldownTicks
                                    arenaKitStates[i] = .midnight(mid)
                                    f.walking = false
                                } else if mid.canUseRemoval {
                                    mid.shadowEnergy = 0
                                    arenaKitStates[i] = .midnight(mid)
                                    move = .midnightRemoval
                                    f.walking = false
                                } else if mid.canUseBlink {
                                    mid.shadowEnergy = max(0, mid.shadowEnergy - DuelMidnightState.blinkShadowCost)
                                    mid.blinkStanceTicks = DuelMidnightState.blinkStanceDurationTicks
                                    mid.blinkCooldown = DuelMidnightState.blinkCooldownTicks
                                    arenaKitStates[i] = .midnight(mid)
                                    f.walking = false
                                }
                            } else {
                                if mid.canUseRemoval && (input.move != -f.facing && input.vertical >= 0 || mid.blinkCooldown > 0) {
                                    mid.shadowEnergy = 0
                                    arenaKitStates[i] = .midnight(mid)
                                    move = .midnightRemoval
                                    f.walking = false
                                } else if command == .shadow && mid.blinkCooldown == 0 && f.energy >= 45 {
                                    f.energy -= 45
                                    mid.blinkStanceTicks = DuelMidnightState.blinkStanceDurationTicks
                                    mid.blinkCooldown = DuelMidnightState.blinkCooldownTicks
                                    arenaKitStates[i] = .midnight(mid)
                                    f.walking = false
                                }
                            }
                        }
                    }
                    // 2. Hero-specific Skill2
                    if move == nil && taps.contains(.skill2) {
                        if case .emperor(var emp) = arenaKitStates[i] {
                            if emp.canTransformToBeast {
                                move = .emperorTransform
                                f.invulnerable = max(f.invulnerable, 16)
                                f.walking = false
                            } else if emp.canCastBeastShadow {
                                emp.shadowEnergy = 0
                                arenaKitStates[i] = .emperor(emp)
                                f.energy = 0
                                move = .emperorBeastShadowJump
                                f.walking = false
                            }
                        } else if case .legionKing(var lk) = arenaKitStates[i], lk.canCastShadowAbility {
                            lk.shadowEnergy = 0
                            arenaKitStates[i] = .legionKing(lk)
                            f.energy = 0
                            let explicitForward = input.move * f.facing > 0 && input.vertical >= 0
                            let wantsDown = !explicitForward && (input.vertical < 0 || foe.knockdown > 0)
                            move = wantsDown ? .legionShadowDown : .legionShadowForward
                        } else if case .monkeyKing(var mk) = arenaKitStates[i], mk.canCastHeavenlyPillar {
                            mk.shadowEnergy = 0
                            mk.pillarX = f.x
                            mk.pillarShowTicks = 34
                            arenaKitStates[i] = .monkeyKing(mk)
                            f.energy = 0
                            move = .monkeyHeavenlyPillar
                        } else if case .inquisitor(let inq) = arenaKitStates[i], inq.isInFormOfLight {
                            move = .inquisitorLightSpin
                            f.invulnerable = max(f.invulnerable, 16)
                        } else if case .nonna(var nonna) = arenaKitStates[i], nonna.canEnterFlameForm {
                            nonna.enterFlameForm()
                            arenaKitStates[i] = .nonna(nonna)
                            if f.health <= hotBloodThreshold {
                                f.invulnerable = max(f.invulnerable, 22)
                            }
                            events.append(.nonnaFlameForm(fighter: i))
                        } else if case .midnight(var mid) = arenaKitStates[i], mid.blinkCooldown == 0, f.energy >= 45 {
                            f.energy -= 45
                            mid.blinkStanceTicks = DuelMidnightState.blinkStanceDurationTicks
                            mid.blinkCooldown = DuelMidnightState.blinkCooldownTicks
                            arenaKitStates[i] = .midnight(mid)
                            f.walking = false
                        } else if f.energy >= 45 {
                            move = .skill2; f.energy -= 45
                        }
                    }
                    // 3. Ranged / Soaring Form of Light 4-Move Mapping / Directional Weapon & Kick / Heavy / Light
                    let inquisitorSoaring = ruleset == .shadowArena && (inquisitorState(i)?.isInFormOfLight == true)
                    if move == nil {
                        if (taps.contains(.skill1) || command == .ranged) && !nonnaRecalledOwl {
                            if ruleset == .shadowArena {
                                switch arenaKitStates[i] {
                                case .emperor(var emp):
                                    if emp.canCastRanged {
                                        let baseCd = emp.isBeastForm ? 95 : DuelEmperorState.rangedCooldownTicks
                                        emp.rangedCooldown = talent(for: i).tier1 == .right ? (baseCd * 75) / 100 : baseCd
                                        arenaKitStates[i] = .emperor(emp)
                                        move = .skill1
                                    }
                                case .legionKing(var lk):
                                    if lk.canCastChain {
                                        let baseCd = DuelLegionKingState.chainCooldownTicks
                                        lk.chainCooldown = talent(for: i).tier1 == .left ? (baseCd * 75) / 100 : baseCd
                                        arenaKitStates[i] = .legionKing(lk)
                                        move = .legionShadowChain
                                    }
                                case .monkeyKing(var mk):
                                    if mk.canEnterAscension && f.y == 0 {
                                        mk.enterAscension(at: f.x)
                                        if talent(for: i).tier1 == .left {
                                            mk.ascensionCooldown = (mk.ascensionCooldown * 75) / 100
                                        }
                                        arenaKitStates[i] = .monkeyKing(mk)
                                        f.y = DuelMonkeyKingState.ascensionPerchHeightMM
                                        f.velocityY = 0
                                        f.guarding = false
                                        f.walking = false
                                        events.append(.monkeyAscensionPerch(fighter: i))
                                        fighters[i] = f
                                        return
                                    }
                                case .inquisitor(var inq):
                                    if inq.canCastSalvation {
                                        inq.rangedCooldown = DuelInquisitorState.rangedCooldownTicks
                                        arenaKitStates[i] = .inquisitor(inq)
                                        move = .skill1
                                    }
                                case .nonna(var nonna):
                                    if nonna.canLaunchOwl {
                                        nonna.launchOwl(from: f.x, facing: f.facing)
                                        arenaKitStates[i] = .nonna(nonna)
                                        move = .skill1
                                    }
                                case .midnight(var mid):
                                    if mid.canCastKunai {
                                        mid.rangedCooldown = DuelMidnightState.rangedCooldownTicks
                                        arenaKitStates[i] = .midnight(mid)
                                        move = .skill1
                                    }
                                case .none:
                                    if f.energy >= 30 { move = .skill1; f.energy -= 30 }
                                }
                            } else if f.energy >= 30 {
                                if case .nonna(var nonna) = arenaKitStates[i] {
                                    if nonna.owlPhase == .idle && nonna.owlCooldown == 0 {
                                        nonna.launchOwl(from: f.x, facing: f.facing)
                                        arenaKitStates[i] = .nonna(nonna)
                                    }
                                    move = .skill1; f.energy -= 30
                                } else {
                                    move = .skill1; f.energy -= 30
                                }
                            }
                        } else if taps.contains(.heavy) || command == .heavy {
                            if inquisitorSoaring {
                                move = .inquisitorLightSpin
                                f.invulnerable = max(f.invulnerable, 16)
                            } else {
                                move = .heavy
                            }
                        } else if let cmd = command {
                            if inquisitorSoaring {
                                // Authentic SF4 Grand Inquisitor Form of Light soaring 4-move aerial kit!
                                switch cmd {
                                case .weapon, .weaponUp: move = .inquisitorLightUp
                                case .weaponForward: move = .inquisitorLightForward
                                case .weaponDown, .weaponBack: move = .inquisitorLightDown
                                case .kick: move = .kick
                                case .kickForward: move = .kickForward
                                case .kickUp: move = .kickUp
                                case .kickDown: move = .kickDown
                                case .kickBack: move = .kickBack
                                case .heavy, .ranged, .shadow: break
                                }
                            } else {
                                switch cmd {
                                case .weapon: move = .jab
                                case .weaponForward: move = canCloseThrow ? .throwForward : .weaponForward
                                case .weaponBack: move = canCloseThrow ? .throwBack : .weaponBack
                                case .weaponUp: move = .weaponUp
                                case .weaponDown: move = .weaponDown
                                case .kick: move = .kick
                                case .kickForward: move = .kickForward
                                case .kickUp: move = .kickUp
                                case .kickDown: move = .kickDown
                                case .kickBack: move = .kickBack
                                case .heavy, .ranged, .shadow: break
                                }
                            }
                        } else if taps.contains(.light) {
                            move = inquisitorSoaring ? .inquisitorLightUp : .jab
                        }
                    }
                    if let move { f.attack = Attack(move: move) }
                }
                if let attack = f.attack {
                    let isImpaleHolding = f.hero == .wuYong && attack.spawned &&
                        (attack.move == .weaponForward || attack.move == .shogunFierceReprisal)
                    let isThrowHolding = ruleset == .shadowArena && attack.spawned &&
                        (attack.move == .throwForward || attack.move == .throwBack)
                    let isChainSlamHolding = ruleset == .shadowArena && f.hero == .gale &&
                        attack.spawned && attack.move == .legionShadowChain
                    if isImpaleHolding || isThrowHolding || isChainSlamHolding {
                        // Plant attacker's boots solidly during impale, throw clinch/slam, and chain-whip slam!
                    } else if ruleset == .shadowArena && (attack.move == .throwForward || attack.move == .throwBack) && attack.age < 5 {
                        // Snappy close grab lunge so back-walking doesn't trivially evade point-blank throws!
                        f.x += f.facing * 24
                    } else if f.hero == .wuYong {
                        if (attack.move == .jab || attack.move == .cross || attack.move == .finisher) &&
                            input.move == f.facing && attack.age < (ruleset == .shadowArena ? 12 : 10) {
                            f.x += f.facing * (ruleset == .shadowArena ? 32 : 42)
                        } else if ruleset == .shadowArena && attack.move == .weaponUp && attack.age < 12 {
                            f.x += f.facing * 28
                        } else if attack.move == .heavy && attack.age >= 8 && attack.age < (ruleset == .shadowArena ? 25 : 22) {
                            f.x += f.facing * (ruleset == .shadowArena ? 44 : 54)
                        } else if (attack.move == .skill1 || attack.move == .kickForward) && attack.age < (ruleset == .shadowArena ? 21 : 18) {
                            f.x += f.facing * (ruleset == .shadowArena ? 72 : 92)
                        } else if attack.move == .weaponForward && attack.age < (ruleset == .shadowArena ? 20 : 19) {
                            f.x += f.facing * (ruleset == .shadowArena ? 56 : 68)
                        } else if attack.move == .weaponBack && attack.age < 5 {
                            f.x -= f.facing * 24
                        } else if attack.move == .shogunFierceReprisal && attack.age >= 5 && attack.age < (ruleset == .shadowArena ? 24 : 22) {
                            f.x += f.facing * (ruleset == .shadowArena ? 110 : 138)
                        }
                    } else {
                        if attack.move == .skill1, f.hero != .gale, !(ruleset == .shadowArena && (f.hero == .ember || f.hero == .liu)), attack.age < 11 { f.x += f.facing * 115 }
                        if attack.move == .skill2, f.hero == .gale, attack.age < 7 { f.x -= f.facing * 85 }
                        if attack.move == .skill2, f.hero == .liu, emperorState(i)?.isBeastForm == true, attack.age >= 4 && attack.age < 20 { f.x += f.facing * 102 }
                        if attack.move == .inquisitorLightSpin, attack.age < 12 { f.x += f.facing * 110 }
                        if attack.move == .inquisitorLightForward, attack.age < 14 { f.x += f.facing * 125 }
                        if attack.move == .inquisitorLightDown, attack.age < 10 { f.x += f.facing * 80 }
                        if attack.move == .emperorBeastShadowJump, attack.age >= 5 && attack.age < 19 { f.x += f.facing * (ruleset == .shadowArena ? 105 : 130) }
                        if attack.move == .legionShadowForward, attack.age >= 6 && attack.age < 22 { f.x += f.facing * (ruleset == .shadowArena ? 96 : 118) }
                        if attack.move == .monkeyAscensionPlunge, attack.age < 20 {
                            if attack.chargeTicks == 1 {
                                // Authentic SF4 Back-Ascension Counter-Plunge: crisp evasive back-hop, then snap forward into Jingu strike!
                                if attack.age < 8 {
                                    f.x -= f.facing * 52
                                } else {
                                    let gapToFoe = (fighters[1 - i].x - f.x) * f.facing
                                    if gapToFoe > 620 {
                                        f.x += f.facing * min(68, gapToFoe - 580)
                                    }
                                }
                            } else {
                                let gapToFoe = (fighters[1 - i].x - f.x) * f.facing
                                let step = ruleset == .shadowArena ? 116 : 142
                                if gapToFoe > 560 {
                                    f.x += f.facing * min(step, gapToFoe - 520)
                                }
                            }
                        }
                        if attack.move == .monkeyHeavenlyPillar, attack.age >= 5 && attack.age < 18 { f.x += f.facing * (ruleset == .shadowArena ? 78 : 92) }
                        if ruleset == .shadowArena, attack.move == .heavy, f.hero == .ember, attack.age >= 6 && attack.age < 22 { f.x += f.facing * 88 }
                        if ruleset == .shadowArena, attack.move == .heavy, f.hero == .gale, attack.age >= 8 && attack.age < 25 { f.x += f.facing * 42 }
                        if ruleset == .shadowArena, attack.move == .heavy, f.hero == .liu, attack.age >= 6 && attack.age < 22 {
                            f.x += f.facing * (emperorState(i)?.isBeastForm == true ? 54 : 62)
                        }
                        if ruleset == .shadowArena, (attack.move == .cross || attack.move == .finisher), attack.age < 10 {
                            f.x += f.facing * (attack.move == .finisher ? 26 : 18)
                        }
                        if attack.move == .weaponForward && attack.age < (ruleset == .shadowArena ? 21 : 19) { f.x += f.facing * (ruleset == .shadowArena ? 54 : 68) }
                        if attack.move == .weaponBack && attack.age < 6 { f.x -= f.facing * 28 }
                        if attack.move == .kickForward && attack.age < (ruleset == .shadowArena ? 15 : 12) { f.x += f.facing * (ruleset == .shadowArena ? 68 : 88) }
                    }
                }
            }
        }
        f.x = min(Self.rightWall, max(Self.leftWall, f.x)); fighters[i] = f
    }
    private mutating func separateBodies() {
        let airPassClearance = ruleset == .shadowArena ? 1380 : 1250
        guard abs(fighters[0].y - fighters[1].y) < airPassClearance else { return }
        if fighters.contains(where: { $0.isImpaled || $0.isBeingThrown || $0.isChainCaptured }) { return }
        if fighters.contains(where: {
            guard let atk = $0.attack else { return false }
            if atk.move == .rollForward { return $0.invulnerable > 0 || atk.age < 18 }
            if atk.move == .dashForward { return $0.invulnerable > 0 }
            if atk.move == .shogunShunGokuSatsu { return atk.age < 26 }
            return false
        }) { return }
        let minWidth = ruleset == .shadowArena ? Self.shadowArenaBodyWidth : Self.bodyWidth
        let gap = fighters[1].x - fighters[0].x
        let overlap = minWidth - abs(gap)
        guard overlap > 0 else { return }
        let sign = gap >= 0 ? 1 : -1
        fighters[0].x = min(Self.rightWall, max(Self.leftWall, fighters[0].x - sign * (overlap + 1) / 2))
        fighters[1].x = min(Self.rightWall, max(Self.leftWall, fighters[1].x + sign * (overlap + 1) / 2))
        let residual = minWidth - abs(fighters[1].x - fighters[0].x)
        if residual > 0 {
            // Landing can put both centers on the same wall. Resolve the pair
            // inside the arena instead of pushing the second body outside it.
            let left = sign > 0 ? 0 : 1, right = 1 - left
            fighters[left].x = min(fighters[left].x, Self.rightWall - minWidth)
            fighters[right].x = fighters[left].x + minWidth
        }
    }
    private func canHit(_ attacker: Int, reach: Int) -> Bool {
        let a = fighters[attacker], b = fighters[1 - attacker]
        let distance = (b.x - a.x) * a.facing
        return distance >= 0 && rangeBox(attacker, reach: reach).overlaps(hurtBox(1 - attacker)) && b.knockdown == 0 && b.invulnerable == 0
    }
    private func canGrapple(_ attacker: Int) -> Bool {
        let a = fighters[attacker], b = fighters[1 - attacker]
        let distance = (b.x - a.x) * a.facing
        return a.hero == .liu && a.health > 0 && b.health > 0 && a.y == 0 && a.velocityY == 0 &&
            b.y == 0 && b.velocityY == 0 && b.stun == 0 && b.knockdown == 0 && b.invulnerable == 0 &&
            distance >= 0 && distance <= moveData(.ultimate, hero: .liu).reach
    }
    private mutating func beginGrapple(_ attacker: Int) {
        let defender = 1 - attacker, direction = fighters[attacker].facing
        // Leave room for the prone silhouette at both walls, and preserve order.
        let center = min(7700, max(2300, (fighters[0].x + fighters[1].x) / 2))
        fighters[attacker].x = center - direction * 475
        fighters[defender].x = center + direction * 475
        for i in 0..<2 {
            fighters[i].y = 0; fighters[i].velocityY = 0; fighters[i].stun = 0
            fighters[i].knockdown = 0; fighters[i].attack = nil; fighters[i].guarding = false
            fighters[i].walking = false; fighters[i].movementDirection = 0; fighters[i].flash = 0
            shogunStates[i]?.heavyChargeTicks = 0
        }
        fighters[attacker].facing = direction; fighters[defender].facing = -direction
        grapple = Grapple(attacker: attacker, direction: direction)
        projectiles.removeAll(); clearAllBufferedInputs(); botHeld = .neutral; hitStop = 0
        events.append(.grappleStarted(attacker: attacker))
    }
    private mutating func advanceGrapple() {
        guard var hold = grapple else { return }
        hold.age += 1; grapple = hold
        for i in 0..<2 { fighters[i].flash = max(0, fighters[i].flash - 1) }
        if hold.age == Grapple.takedownTicks {
            grappleDamage(100, attacker: hold.attacker)
            events.append(.grappleSlam(attacker: hold.attacker))
        }
        if hold.age == Grapple.takedownTicks + Grapple.holdTicks {
            grappleDamage(180, attacker: hold.attacker)
            events.append(.grappleReleased(attacker: hold.attacker))
        }
        if hold.age >= Grapple.duration {
            let attacker = hold.attacker, defender = 1 - attacker
            fighters[defender].x = min(Self.rightWall, max(Self.leftWall, fighters[defender].x + hold.direction * 700))
            fighters[defender].knockdown = 36; fighters[defender].stun = 0
            fighters[attacker].stun = 24
            grapple = nil; clearAllBufferedInputs(); botHeld = .neutral
            separateBodies()
        }
    }
    private mutating func grappleDamage(_ damage: Int, attacker: Int) {
        let defender = 1 - attacker
        let scaled = scaledDamage(damage)
        let actual = min(scaled, fighters[defender].health)
        fighters[defender].health -= actual; fighters[defender].flash = 8
        if fighters[defender].health == 0 { fighters[defender].knockdown = 36 }
        landedHits[attacker] += 1; damageDealt[attacker] += actual
        events.append(.hit(attacker: attacker, damage: actual))
    }
    private mutating func nextRandomPercent() -> Int {
        random = random &* 6364136223846793005 &+ 1442695040888963407
        return Int((random >> 32) % 100)
    }
    private mutating func applyHit(from attacker: Int, move: Move, data: MoveData, direction: Int, isCompanion: Bool,
                                   hitZone: HitZone = .mid, contactX: Int? = nil, contactY: Int? = nil) {
        let defender = 1 - attacker
        var target = fighters[defender]
        let front = target.facing == -direction
        let attackerMaxHP = maximumHealth(attacker)
        let defenderMaxHP = maximumHealth(defender)
        target.lastHitZone = hitZone
        target.lastContactX = contactX ?? target.x
        target.lastContactY = contactY ?? (target.y + (hitZone == .high ? 1620 : hitZone == .low ? 400 : 1150))

        // 1. Midnight Shadow Shift: phased-out Sun Deng is untouchable and earns Best Agent Shadow Energy!
        if case .midnight(var defMid) = arenaKitStates[defender], defMid.isPhasedOut {
            if !defMid.shiftDodgeRewarded {
                defMid.shiftDodgeRewarded = true
                defMid.gainShadow(DuelMidnightState.dodgeShadowReward)
                target.energy = min(100, target.energy + 15)
                arenaKitStates[defender] = .midnight(defMid)
                fighters[defender] = target
            }
            return
        }

        // 1b. Monkey King Ascension Perch: perched at Y=2.12m atop Jingu Pillar evades low/mid grounded strikes, knocked off by anti-air!
        if case .monkeyKing(var defMK) = arenaKitStates[defender], defMK.isPerchedOnPillar {
            let isAntiAir = hitZone == .high || data.hitZone == .high || fighters[attacker].y >= 400 ||
                data.isShadow || move == .legionShadowChain || move == .weaponUp || move == .kickUp
            if !isAntiAir && !isCompanion {
                let evadeShadow = talent(for: defender).tier1 == .right ? 22 : 14
                defMK.gainShadow(evadeShadow)
                arenaKitStates[defender] = .monkeyKing(defMK)
                target.energy = defMK.shadowEnergy
                fighters[defender] = target
                events.append(.monkeyPerchEvade(fighter: defender))
                return
            } else {
                defMK.exitAscension()
                arenaKitStates[defender] = .monkeyKing(defMK)
            }
        }

        // 2. Midnight Blink Counter-Stance: negate incoming melee/projectile, teleport behind attacker, FREEZE & heal 18%!
        if case .midnight(var defMid) = arenaKitStates[defender], defMid.isInBlinkStance, !isCompanion {
            defMid.blinkStanceTicks = 0
            defMid.gainShadow(DuelMidnightState.blinkCounterShadowReward)
            arenaKitStates[defender] = .midnight(defMid)
            let attackerFacing = fighters[attacker].facing
            let behindX = min(Self.rightWall, max(Self.leftWall, fighters[attacker].x - attackerFacing * 680))
            target.x = behindX
            target.facing = attackerFacing
            let blinkHeal = ruleset == .shadowArena
                ? (defenderMaxHP * DuelMidnightState.blinkCounterHealPermille) / 1000
                : scaledDamage(DuelMidnightState.blinkCounterHeal)
            target.health = min(defenderMaxHP, target.health + blinkHeal)
            target.invulnerable = max(target.invulnerable, 14)
            target.flash = 6
            fighters[defender] = target

            let counterDmg = scaledDamage(DuelMidnightState.blinkCounterDamage)
            fighters[attacker].health = max(0, fighters[attacker].health - counterDmg)
            if ruleset == .shadowArena && fighters[attacker].health > 0 {
                // Authentic SF4 Midnight Blink Freeze: freezes attacker upright for 28 ticks for a free combo!
                fighters[attacker].frozenTicks = DuelMidnightState.blinkCounterFreezeTicks
                fighters[attacker].stun = DuelMidnightState.blinkCounterFreezeTicks
                fighters[attacker].knockdown = 0
                fighters[attacker].velocityX = 0
            } else {
                fighters[attacker].stun = 24
                fighters[attacker].knockdown = 32
            }
            fighters[attacker].lastHitZone = .mid
            fighters[attacker].lastContactX = fighters[attacker].x
            fighters[attacker].lastContactY = fighters[attacker].y + 1180
            fighters[attacker].attack = nil
            fighters[attacker].guarding = false
            fighters[attacker].flash = 10
            landedHits[defender] += 1
            damageDealt[defender] += counterDmg
            hitStop = max(hitStop, 9)
            events.append(.midnightBlinkCounter(attacker: defender, damage: counterDmg))
            events.append(.hit(attacker: defender, damage: counterDmg))
            separateBodies()
            return
        }

        // 3. Overlord of Shadow: Despotism Odachi planted blade absorbs frontal damage.
        if !data.isThrow, let defAttack = target.attack {
            let defData = moveData(forFighter: defender, move: defAttack.move, chargeTicks: defAttack.chargeTicks)
            if defData.absorbsFrontDamage && front && defAttack.age >= defData.armorStart && defAttack.age < defData.armorEnd {
                events.append(.shogunArmorAbsorbed(defender: defender))
                awardShogunShadow(to: defender, amount: 14)
                hitStop = max(hitStop, 5)
                target.flash = 6; fighters[defender] = target
                return
            }
            // Mechanism Talent — 孙登·如意反震 (Tier 1 Right): Back+Weapon Staff Spin deflects incoming non-unblockable melee pokes too!
            if ruleset == .shadowArena && !isCompanion && target.hero == .ember &&
                talent(for: defender).tier1 == .right && defAttack.move == .weaponBack &&
                defAttack.age >= 3 && defAttack.age <= 10 && front &&
                !data.breaksBlock && !data.isShadow && !data.isCritical && data.startup > 0 {
                fighters[attacker].attack = nil
                fighters[attacker].stun = 16
                fighters[attacker].velocityX = -direction * 75
                fighters[attacker].flash = 6
                target.flash = 8
                fighters[defender] = target
                awardArenaEnergy(to: defender, amount: 12)
                hitStop = max(hitStop, 7)
                events.append(.bladeClash(x: (fighters[attacker].x + target.x) / 2, y: target.y + 1180))
                return
            }
        }

        // 4. Guard check — Throws, Form of Light, Flame Form, Shadow, Nocturne 4-stack & Block-Breakers shatter guard!
        let midnightNocturneArmed: Bool = {
            guard ruleset == .shadowArena && !isCompanion && !data.isThrow && !move.isKick,
                  case .midnight(let atkMid) = arenaKitStates[attacker] else { return false }
            return atkMid.isNocturneReady
        }()
        let wuYongParryEmpowered: Bool = ruleset == .shadowArena && !isCompanion && !data.isThrow && !move.isKick &&
            fighters[attacker].hero == .wuYong && fighters[attacker].parryEmpowerTicks > 0 && talent(for: attacker).tier1 == .left
        let monkeyPillarGuardBreak: Bool = ruleset == .shadowArena && !isCompanion &&
            fighters[attacker].hero == .ember && move == .monkeyHeavenlyPillar && talent(for: attacker).tier2 == .right
        let attackerBreaksBlock: Bool = {
            if isCompanion { return ruleset == .shadowArena && data.breaksBlock }
            if midnightNocturneArmed || wuYongParryEmpowered || monkeyPillarGuardBreak { return true }
            if ruleset == .shadowArena && (data.breaksBlock || data.isShadow || data.isCritical || shogunStates[attacker]?.isCataclysm == true) {
                return true
            }
            switch arenaKitStates[attacker] {
            case .inquisitor(let inq): return inq.isInFormOfLight
            case .nonna(let nonna): return nonna.breaksBlockNow
            case .legionKing(let lk): return lk.isShadowEmpowered && move == .heavy
            default: return false
            }
        }()

        let overheadBreaksCrouch = ruleset == .shadowArena && !isCompanion && target.isCrouching && (
            ((fighters[attacker].y > 0 || fighters[attacker].attack?.spawned == true) && hitZone == .high) ||
            move == .monkeyAscensionPlunge ||
            (move == .heavy && data.hitZone == .high)
        )

        if !data.isThrow && target.guarding && front && !overheadBreaksCrouch {
            if ruleset == .shadowArena && !attackerBreaksBlock && target.parryWindowTicks > 0 {
                // Perfect Parry ("完美弹反!"): zero chip, full posture recovery, staggered melee attacker!
                let isRemoteProjectile = data.startup == 0 && data.recovery == 0 && abs(fighters[attacker].x - target.x) > 1800
                target.parryWindowTicks = 0
                target.guardMeter = min(1000, target.guardMeter + 220)
                target.stun = 0
                target.flash = 10
                if target.hero == .wuYong && talent(for: defender).tier1 == .left {
                    // Mechanism Talent — 疾速破甲居合: Perfect Parry empowers next weapon strike into Unblockable Crimson Flash!
                    target.parryEmpowerTicks = 180
                }
                fighters[defender] = target
                awardArenaEnergy(to: defender, amount: isRemoteProjectile ? 28 : 18)
                target = fighters[defender]

                let thunderParry = hasRelic(.thunderParry, side: defender)
                if !isCompanion && !isRemoteProjectile {
                    fighters[attacker].attack = nil
                    fighters[attacker].guarding = false
                    fighters[attacker].stun = thunderParry ? 42 : 32
                    fighters[attacker].velocityX = -direction * 42
                    fighters[attacker].flash = 10
                    if thunderParry {
                        let counterDmg = 220
                        fighters[attacker].health = max(0, fighters[attacker].health - counterDmg)
                        if fighters[attacker].health == 0 { fighters[attacker].knockdown = 43 }
                        damageDealt[defender] += counterDmg
                        events.append(.hit(attacker: defender, damage: counterDmg))
                    }
                }
                hitStop = max(hitStop, 7)
                events.append(.perfectParry(defender: defender, attacker: attacker))
                fighters[defender] = target
                return
            }
            if attackerBreaksBlock {
                target.guardMeter = ruleset == .shadowArena ? 420 : 0
                target.guarding = false
                target.stun = max(target.stun, monkeyPillarGuardBreak ? 40 : 28)
                events.append(.guardBreak(defender: defender))
            } else if ruleset == .shadowArena {
                // High/Low guard pressure & manual crouch reward:
                // - Manual crouch cleanly blocks lows with 0 chip and 0 guard posture drain.
                // - Standing auto-guard absorbs lows awkwardly at 2.1x posture drain (creating real high/low pressure).
                let isLowStrike = hitZone == .low || data.hitZone == .low
                let cleanCrouchLowBlock = target.isCrouching && isLowStrike
                let isGuardCrusher = move == .heavy || move == .finisher
                let baseDrain = cleanCrouchLowBlock
                    ? 0
                    : (isGuardCrusher
                        ? max(340, min(440, (data.damage * 220) / 100))
                        : max(75, min(280, (data.damage * 145) / 100)))
                let lowAdjustedDrain = (!cleanCrouchLowBlock && isLowStrike) ? (baseDrain * 21) / 10 : baseDrain
                let guardDrain = hasRelic(.crimsonEdge, side: attacker) ? (lowAdjustedDrain * 150) / 100 : lowAdjustedDrain
                target.guardMeter = max(0, target.guardMeter - guardDrain)
                if target.guardMeter == 0 {
                    let remAtk: Int = {
                        guard !isCompanion, let atk = fighters[attacker].attack else { return 0 }
                        let atkData = moveData(forFighter: attacker, move: atk.move, chargeTicks: atk.chargeTicks)
                        return max(0, atkData.duration - atk.age)
                    }()
                    target.guarding = false
                    target.stun = max(56, remAtk + 24)
                    target.guardMeter = 420
                    target.flash = 10
                    target.velocityX = direction * 48
                    hitStop = max(hitStop, 7)
                    events.append(.guardBreak(defender: defender))
                    fighters[defender] = target
                    return
                }
                let baseScaled = scaledDamage(data.damage)
                let scaledEnemyChip = (attacker == 1 && enemyDamageBps != 10000) ? max(1, (baseScaled * enemyDamageBps) / 10000) : baseScaled
                let chip = cleanCrouchLowBlock ? 0 : max(12, (scaledEnemyChip * data.chipBps) / 10000)
                let actualChip = min(chip, target.health)
                if target.health - actualChip <= 0 {
                    if var defShogun = shogunStates[defender], !defShogun.reviveUsed, defShogun.companionPhase != .unconscious {
                        defShogun.reviveUsed = true
                        defShogun.agonyRemainingTicks = DuelShogunState.agonyDurationTicks
                        defShogun.companionPhase = .follow
                        defShogun.companionTimer = 0
                        defShogun.companionCooldown = 0
                        _ = defShogun.gainShadowEnergy(65)
                        target.energy = defShogun.shadowEnergy
                        shogunStates[defender] = defShogun
                        let baseRevive = (defenderMaxHP * DuelShogunState.reviveHealth) / 1000
                        target.health = min(defenderMaxHP, baseRevive + (talent(for: defender).tier3 == .right ? 240 : 0))
                        target.invulnerable = 30
                        target.stun = 0; target.knockdown = 0; target.guarding = false
                        target.velocityX = 0; target.flash = 10
                        if abs(fighters[attacker].x - target.x) <= 2400 {
                            fighters[attacker].velocityX = -direction * 115
                        }
                        fighters[defender] = target
                        events.append(.shogunRevived(fighter: defender))
                        return
                    } else if case .legionKing(var defLK) = arenaKitStates[defender], !defLK.hasRevivedThisRound {
                        defLK.triggerDarkIncarnation()
                        arenaKitStates[defender] = .legionKing(defLK)
                        let reviveHP = DuelLegionKingState.darkIncarnationReviveHP + (talent(for: defender).tier2 == .left ? 220 : 0)
                        target.health = min(defenderMaxHP, reviveHP)
                        target.energy = defLK.shadowEnergy
                        target.invulnerable = DuelLegionKingState.darkIncarnationInvulnerableTicks
                        target.stun = 0; target.knockdown = 0; target.guarding = false
                        target.velocityX = 0; target.flash = 10
                        if abs(fighters[attacker].x - target.x) <= 2400 {
                            fighters[attacker].velocityX = -direction * 195
                        }
                        fighters[defender] = target
                        events.append(.legionDarkIncarnation(fighter: defender))
                        return
                    } else if defender == 0 && !phoenixAshUsed && hasRelic(.phoenixAsh, side: 0) {
                        phoenixAshUsed = true
                        target.health = max(1, (defenderMaxHP * 25) / 100)
                        target.invulnerable = 24
                        target.stun = 0; target.knockdown = 0; target.guarding = false
                        target.velocityX = 0; target.flash = 10
                        if abs(fighters[attacker].x - target.x) <= 2600 {
                            fighters[attacker].velocityX = -direction * 115
                        }
                        fighters[defender] = target
                        events.append(.shogunRevived(fighter: defender))
                        return
                    }
                }
                target.health -= actualChip
                damageDealt[attacker] += actualChip
                // Differentiated blockstun (light safe -3, spacing -7, sweeps/specials -11, heavies -22!)
                target.stun = data.blockStunTicks
                target.guarding = target.health > 0
                if target.health == 0 { target.knockdown = 43 }
                events.append(.blocked(defender: defender))
                if actualChip > 0 { events.append(.chipDamage(attacker: attacker, damage: actualChip)) }
                hitStop = max(hitStop, ruleset == .shadowArena ? min(6, max(3, (data.hitStop * 55) / 100)) : 4)
                if shogunStates[attacker] != nil && !isCompanion {
                    awardShogunShadow(to: attacker, amount: max(6, data.shadowGain / 2))
                }
                if !isCompanion {
                    let atkTalent = talent(for: attacker)
                    switch arenaKitStates[attacker] {
                    case .inquisitor(var atkInq):
                        atkInq.gainLight(energyWithRelicBonus(8, for: attacker)); arenaKitStates[attacker] = .inquisitor(atkInq)
                    case .nonna(var atkNonna):
                        atkNonna.gainFlame(energyWithRelicBonus(8, for: attacker)); arenaKitStates[attacker] = .nonna(atkNonna)
                    case .midnight(var atkMid):
                        atkMid.gainShadow(energyWithRelicBonus(8, for: attacker)); arenaKitStates[attacker] = .midnight(atkMid)
                    case .emperor(var atkEmp):
                        let gain = energyWithRelicBonus((!atkEmp.isBeastForm && atkTalent.tier1 == .left) ? 10 : 8, for: attacker)
                        atkEmp.gainShadow(gain)
                        if atkEmp.isBeastForm && data.startup > 0 && !data.isThrow && !move.isKick {
                            let baseHeal = DuelEmperorState.beastGuardLifestealHP
                            let heal = atkTalent.tier2 == .left ? (baseHeal * 135) / 100 : baseHeal
                            fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + heal)
                            atkEmp.lifestealTotalHP += heal
                            events.append(.emperorLifesteal(fighter: attacker, healed: heal))
                        }
                        arenaKitStates[attacker] = .emperor(atkEmp)
                        fighters[attacker].energy = atkEmp.shadowEnergy
                    case .legionKing(var atkLK):
                        let gain = energyWithRelicBonus(atkTalent.tier2 == .right ? 10 : 8, for: attacker)
                        atkLK.gainShadow(gain); arenaKitStates[attacker] = .legionKing(atkLK)
                        fighters[attacker].energy = atkLK.shadowEnergy
                    case .monkeyKing(var atkMK):
                        atkMK.gainShadow(energyWithRelicBonus(8, for: attacker)); arenaKitStates[attacker] = .monkeyKing(atkMK)
                        fighters[attacker].energy = atkMK.shadowEnergy
                    case .none:
                        break
                    }
                }
                let defBlockEnergy = 5 + (hasRelic(.vampiricGuard, side: defender) ? 6 : 0)
                if hasRelic(.vampiricGuard, side: defender) && target.health > 0 {
                    target.health = min(defenderMaxHP, target.health + 45)
                }
                if shogunStates[defender] != nil { awardShogunShadow(to: defender, amount: defBlockEnergy) }
                else {
                    let boostedDef = energyWithRelicBonus(defBlockEnergy, for: defender)
                    switch arenaKitStates[defender] {
                    case .inquisitor(var defInq):
                        defInq.gainLight(boostedDef); arenaKitStates[defender] = .inquisitor(defInq)
                    case .nonna(var defNonna):
                        defNonna.gainFlame(boostedDef); arenaKitStates[defender] = .nonna(defNonna)
                    case .midnight(var defMid):
                        defMid.gainShadow(boostedDef); arenaKitStates[defender] = .midnight(defMid)
                    case .emperor(var defEmp):
                        defEmp.gainShadow(boostedDef); arenaKitStates[defender] = .emperor(defEmp)
                        target.energy = defEmp.shadowEnergy
                    case .legionKing(var defLK):
                        defLK.gainShadow(boostedDef); arenaKitStates[defender] = .legionKing(defLK)
                        target.energy = defLK.shadowEnergy
                    case .monkeyKing(var defMK):
                        defMK.gainShadow(boostedDef); arenaKitStates[defender] = .monkeyKing(defMK)
                        target.energy = defMK.shadowEnergy
                    case .none:
                        break
                    }
                }
                // Tighter block pushback on unsafe commits (heavy/finisher/sweeps) leaves the attacker genuinely punishable,
                // while safe pokes keep crisp blade-on-guard recoil!
                let isUnsafeCommit = move == .heavy || move == .finisher || move == .weaponForward || move == .weaponDown || move == .kickDown
                let blockVel = ruleset == .shadowArena
                    ? (isUnsafeCommit ? min(54, max(28, (data.push * 12) / 100)) : min(84, max(36, (data.push * 20) / 100)))
                    : min(92, max(40, (data.push * 22) / 100))
                target.velocityX = direction * blockVel
                if ruleset == .shadowArena && !isCompanion {
                    let pinnedAtWall = (direction > 0 && target.x >= Self.rightWall - 260)
                        || (direction < 0 && target.x <= Self.leftWall + 260)
                    if pinnedAtWall {
                        fighters[attacker].velocityX = -direction * max(36, (blockVel * 60) / 100)
                    } else if data.startup > 0 {
                        fighters[attacker].velocityX = -direction * 20
                    }
                }
                target.flash = 6; fighters[defender] = target
                return
            } else {
                let guardDamage = (data.damage * data.guardMultiplierBps) / 10000
                target.guardMeter = max(0, target.guardMeter - guardDamage)
                target.stun = target.guardMeter == 0 ? 42 : 10
                target.guarding = target.guardMeter > 0
                events.append(target.guardMeter == 0 ? .guardBreak(defender: defender) : .blocked(defender: defender))
                hitStop = max(hitStop, 3)
                if shogunStates[attacker] != nil && !isCompanion {
                    awardShogunShadow(to: attacker, amount: max(4, data.shadowGain / 3))
                }
                if case .inquisitor(var atkInq) = arenaKitStates[attacker], !isCompanion {
                    atkInq.gainLight(6); arenaKitStates[attacker] = .inquisitor(atkInq)
                }
                if case .nonna(var atkNonna) = arenaKitStates[attacker], !isCompanion {
                    atkNonna.gainFlame(6); arenaKitStates[attacker] = .nonna(atkNonna)
                }
                if case .midnight(var atkMid) = arenaKitStates[attacker], !isCompanion {
                    atkMid.gainShadow(6); arenaKitStates[attacker] = .midnight(atkMid)
                }
                target.x = min(Self.rightWall, max(Self.leftWall, target.x + direction * data.push))
                target.flash = 8; fighters[defender] = target
                return
            }
        }

        // Authentic 3-Stage SF4 Close Throw (Collar Clinch + Reactive Tech Window -> Overhead Lift/Arc -> Violent Ground Slam!).
        if ruleset == .shadowArena && !isCompanion && data.isThrow &&
           !target.isBeingThrown && target.health > 0 && fighters[attacker].attack != nil {
            let startAge = (fighters[attacker].attack?.age ?? 0) + 1
            fighters[attacker].attack?.spawned = true
            fighters[attacker].attack?.chargeTicks = startAge
            target.frozenTicks = 24
            target.movementDirection = -4
            target.walking = false
            target.guarding = false
            target.attack = nil
            target.stun = max(target.stun, 34)
            target.knockdown = 0
            target.velocityX = 0
            target.velocityY = 0
            target.x = min(Self.rightWall, max(Self.leftWall, fighters[attacker].x + direction * 680))
            target.y = 0
            target.flash = 6
            hitStop = max(hitStop, 3)
            fighters[defender] = target
            return
        }

        // Unblocked hit resolution.
        var damage = scaledDamage(data.damage)
        var effectiveHitStop = data.hitStop
        var effectiveStun = data.stunTicks
        var cataclysmConsumed = false
        var headHitTriggered = false
        var criticalTriggered = false
        var counterHitTriggered = false
        var nonnaTrueShapeHit = false
        var midnightNocturneFired = false

        // Counter-Hit & Whiff/Recovery Punish ("破招!"): interrupting startup OR punishing recovery!
        let atkTalent = talent(for: attacker)
        let defTalent = talent(for: defender)
        if ruleset == .shadowArena && !isCompanion && !data.isThrow, let defAttack = target.attack {
            let defData = moveData(forFighter: defender, move: defAttack.move, chargeTicks: defAttack.chargeTicks)
            let defEarlyArmor = target.hero == .gale && defAttack.move == .heavy && defTalent.tier1 == .right
            let armorStart = defEarlyArmor ? min(5, defData.armorStart >= 0 ? defData.armorStart : 5) : defData.armorStart
            let armorEnd = defEarlyArmor ? max(defData.armorEnd, defData.startup + defData.active) : defData.armorEnd
            let defArmored = armorStart >= 0 && defAttack.age >= armorStart && defAttack.age < armorEnd
            let isStartupInterrupt = defAttack.age < defData.startup
            let isRecoveryPunish = defAttack.age >= defData.startup + defData.active
            if (isStartupInterrupt || isRecoveryPunish) && !defArmored {
                damage = (damage * 128) / 100
                effectiveHitStop += 4
                effectiveStun += 12
                counterHitTriggered = true
            }
        }

        // Authentic Shadow Fight 4 progressive combo scaling (100% -> 84% -> 70% -> 58% -> 48% -> 40%) in shadowArena mode.
        if ruleset == .shadowArena && !isCompanion && !data.isThrow {
            let comboTable = [100, 84, 70, 58, 48, 40]
            let comboScale = comboTable[min(comboCount[attacker], comboTable.count - 1)]
            damage = max(1, (damage * comboScale) / 100)
            comboCount[attacker] += 1
        }

        // Rift Tower enemy damage scaling & player offensive Rift Relics.
        if ruleset == .shadowArena {
            if attacker == 1 && enemyDamageBps != 10000 {
                damage = max(1, (damage * enemyDamageBps) / 10000)
            }
            if hasRelic(.ironWill, side: attacker) && fighters[attacker].health * 100 <= attackerMaxHP * 35 {
                damage = (damage * 122) / 100
            }
            if hasRelic(.executionBlade, side: attacker) && target.health * 100 <= defenderMaxHP * 25 {
                damage = (damage * 130) / 100
            }
            if hasRelic(.lightningCombo, side: attacker) && comboCount[attacker] >= 3 {
                damage = (damage * 114) / 100
            }
            if hasRelic(.titanImpact, side: attacker) && move == .heavy {
                damage = (damage * 118) / 100
            }
        }

        // Authentic Shadow Fight Head Hit (+20% bonus strictly when the blade/kick physically intersects Head hurt capsule!).
        if ruleset == .shadowArena && !isCompanion && !data.isThrow && hitZone == .high {
            damage = (damage * 120) / 100
            effectiveHitStop += 1
            headHitTriggered = true
            target.lastHitZone = .high
        }

        // Emperor Beast (+10%), Legion King Dark Incarnation Empowered (+12%), Monkey King Heavenly Aura (+12%)!
        if ruleset == .shadowArena && !isCompanion && !data.isThrow {
            switch arenaKitStates[attacker] {
            case .emperor(let atkEmp) where atkEmp.isBeastForm && move != .emperorTransform:
                damage = (damage * 110) / 100
            case .legionKing(let atkLK) where atkLK.isShadowEmpowered:
                damage = (damage * 112) / 100
            case .monkeyKing(let atkMK) where atkMK.heavenlyAuraTicks > 0 && move != .monkeyHeavenlyPillar:
                damage = (damage * 112) / 100
            default:
                break
            }
        }

        let isCataclysmWorthyMove = ruleset != .shadowArena || (move != .jab && move != .kick && move != .kickBack)
        let attackerCataclysm = !isCompanion && isCataclysmWorthyMove && shogunStates[attacker]?.isCataclysm == true
        let defenderCataclysm = !isCompanion && shogunStates[defender]?.isCataclysm == true
        if attackerCataclysm {
            if ruleset == .shadowArena {
                if move == .shogunFierceReprisal {
                    damage = (damage * 190) / 100 + scaledDamage(70)
                    damage = min(damage, (defenderMaxHP * 30) / 100)
                } else {
                    damage = (damage * 185) / 100
                    damage = min(damage, (defenderMaxHP * 28) / 100)
                }
            } else {
                if move == .shogunFierceReprisal {
                    damage = (damage * 22) / 10 + scaledDamage(90)
                } else {
                    damage = (damage * 20) / 10
                }
            }
            shogunStates[attacker]?.consumeCataclysm(shogunLandedFirst: true)
            fighters[attacker].energy = 0
            cataclysmConsumed = true
            effectiveHitStop = max(effectiveHitStop, 12)
            events.append(.shogunCataclysmStrike(attacker: attacker, damage: damage))
        } else if defenderCataclysm {
            if ruleset == .shadowArena {
                damage = (damage * 120) / 100
                damage = min(damage, (defenderMaxHP * 20) / 100)
            } else {
                damage = (damage * 19) / 10
            }
            shogunStates[defender]?.consumeCataclysm(shogunLandedFirst: false)
            target.energy = 0
            cataclysmConsumed = true
            effectiveHitStop = max(effectiveHitStop, 12)
            events.append(.shogunCataclysmStrike(attacker: attacker, damage: damage))
        } else {
            if (shogunStates[attacker]?.opponentDefenseDebuffTicks ?? 0) > 0 {
                damage = (damage * 12) / 10
            }
            if (shogunStates[defender]?.defenseBonusTicks ?? 0) > 0 {
                damage = (damage * 8) / 10
            }
        }

        // Emperor Shadow Beast glass-cannon trade-off (+8% incoming damage for high offense + lifesteal)
        if !cataclysmConsumed && ruleset == .shadowArena, case .emperor(let defEmp) = arenaKitStates[defender], defEmp.isBeastForm {
            damage = max(1, (damage * 108) / 100)
        }
        // Ground-slam OTG scaling (60% damage on grounded knockdown + short post-OTG protection to prevent infinite loops)
        let isGroundedOTG = ruleset == .shadowArena && target.knockdown > 0 && target.y == 0
        if isGroundedOTG {
            damage = max(1, (damage * 60) / 100)
            target.invulnerable = max(target.invulnerable, 12)
        }

        // Grand Inquisitor Righteousness Blessings defense reduction (2% per blessing, max 24%).
        if !cataclysmConsumed, case .inquisitor(let defInq) = arenaKitStates[defender], defInq.blessings > 0 {
            let pct = max(76, 100 - defInq.blessings * 2)
            damage = max(1, (damage * pct) / 100)
        }

        // Nonna Runes of Ash defender damage reduction (-3% per rune, max -18%)!
        if !cataclysmConsumed && ruleset == .shadowArena, case .nonna(let defNonna) = arenaKitStates[defender], defNonna.runesOfAsh > 0 {
            let pct = max(82, 100 - defNonna.runesOfAsh * 3)
            damage = max(1, (damage * pct) / 100)
        }

        // Nonna Runes of Ash (+4% dmg/rune), Ancient Fury (guaranteed crit), True Shape & <25% HP execute!
        var nonnaExecuted = false
        var nonnaAncientCrit = false
        if !isCompanion, case .nonna(var atkNonna) = arenaKitStates[attacker] {
            if ruleset == .shadowArena && atkNonna.runesOfAsh > 0 {
                damage = (damage * (100 + atkNonna.runesOfAsh * 4)) / 100
            }
            if ruleset == .shadowArena && atkNonna.isAncientFuryActive && !move.isKick {
                damage = (damage * 145) / 100
                nonnaAncientCrit = true
                effectiveHitStop = max(effectiveHitStop, 10)
            }
            if atkNonna.isInFlameForm {
                let bonus = scaledDamage((atkNonna.flameEntryPower * 55) / 100)
                damage += bonus
                effectiveHitStop = max(effectiveHitStop, 9)
                nonnaTrueShapeHit = true
                let executeThreshold = (defenderMaxHP * DuelNonnaState.executeThresholdHP) / 1000
                if target.health > 0 && target.health < executeThreshold {
                    damage = target.health
                    nonnaExecuted = true
                    effectiveHitStop = max(effectiveHitStop, 14)
                }
            } else if atkNonna.empoweredStrikeReady {
                atkNonna.empoweredStrikeReady = false
                damage += scaledDamage(35)
                arenaKitStates[attacker] = .nonna(atkNonna)
            }
        }

        // Midnight Cornered Beast (<35% HP -> +25%), Nocturne 4-stack (+40% guaranteed crit!), Shadow Form (+35%)!
        var midnightCrit = false
        if !isCompanion, case .midnight(var atkMid) = arenaKitStates[attacker] {
            if ruleset == .shadowArena &&
                fighters[attacker].health <= (attackerMaxHP * DuelMidnightState.corneredBeastThresholdPermille) / 1000 {
                damage = (damage * 125) / 100
            }
            if midnightNocturneArmed {
                atkMid.nocturneCharges = 0
                arenaKitStates[attacker] = .midnight(atkMid)
                damage = (damage * 140) / 100
                midnightCrit = true
                midnightNocturneFired = true
                effectiveHitStop = max(effectiveHitStop, 11)
            } else if atkMid.isInShadowForm && move != .midnightRemoval {
                damage = (damage * 135) / 100
                midnightCrit = true
                effectiveHitStop = max(effectiveHitStop, 8)
            }
        }

        // Per-hero 3-tier binary talent modifiers (zero effect when talent == .standard).
        if isCompanion && shogunStates[attacker] != nil && atkTalent.tier1 == .right {
            effectiveStun += 12
        }
        var talentGuaranteedCrit = false
        var talentBonusCritPct = 0
        var emperorTransformJuggleLaunch = false
        let monkeyFullEnergyPillar = move == .monkeyHeavenlyPillar && (fighters[attacker].attack?.chargeTicks ?? 0) == 1
        if !isCompanion && ruleset == .shadowArena {
            switch fighters[attacker].hero {
            case .wuYong:
                if wuYongParryEmpowered {
                    // Mechanism Talent — 疾速破甲居合: consume Parry Empower for +22% Unblockable Crimson Flash!
                    fighters[attacker].parryEmpowerTicks = 0
                    damage = (damage * 122) / 100
                    effectiveHitStop += 3
                }
                if atkTalent.tier3 == .left && (data.isShadow || cataclysmConsumed) {
                    damage = (damage * 114) / 100
                }
            case .liu:
                let isBeastShadow = move == .emperorBeastShadowJump || (move == .skill2 && emperorState(attacker)?.isBeastForm == true)
                if move == .emperorTransform && atkTalent.tier3 == .left {
                    damage = (damage * 125) / 100
                    emperorTransformJuggleLaunch = true
                } else if isBeastShadow && atkTalent.tier2 == .right {
                    damage = (damage * 116) / 100
                }
                if emperorState(attacker)?.isBeastForm == true && atkTalent.tier3 == .right {
                    talentBonusCritPct = 8
                }
            case .gale:
                if move == .legionShadowChain && atkTalent.tier1 == .right {
                    damage = (damage * 120) / 100
                } else if atkTalent.tier3 == .left && (data.isShadow || (legionKingState(attacker)?.isShadowEmpowered == true && move == .heavy)) {
                    damage = (damage * 114) / 100
                }
                if atkTalent.tier3 == .left && !move.isKick && !data.isThrow {
                    let isLowHP = target.health * 100 <= defenderMaxHP * 22
                    let isGuardBroken = target.guardMeter == 0 || (!target.guarding && target.stun >= 36)
                    if isLowHP || isGuardBroken {
                        // Mechanism Talent — 军团处决: +45% Execution Strike on low-HP or guard-broken foes!
                        damage = (damage * 145) / 100
                        effectiveHitStop = max(effectiveHitStop, 12)
                    }
                }
            case .ember:
                if move == .monkeyAscensionPlunge && atkTalent.tier2 == .left {
                    talentGuaranteedCrit = true
                }
                if monkeyFullEnergyPillar {
                    damage = (damage * 125) / 100
                }
                if move == .monkeyHeavenlyPillar && atkTalent.tier2 == .right {
                    damage = (damage * 120) / 100
                }
                if atkTalent.tier3 == .left && !move.isKick && !data.isThrow {
                    damage = (damage * 108) / 100
                }
            }
        }

        // Authentic Shadow Fight deterministic Critical Hit roll in shadowArena mode (1.30x + knockdown!).
        if ruleset == .shadowArena && !isCompanion && !data.isThrow && !nonnaExecuted && !cataclysmConsumed {
            if data.isCritical {
                damage = (damage * 125) / 100
                criticalTriggered = true
                effectiveHitStop = max(effectiveHitStop, 10)
            } else if midnightCrit || nonnaAncientCrit {
                criticalTriggered = true
            } else if talentGuaranteedCrit {
                damage = (damage * 130) / 100
                criticalTriggered = true
                effectiveHitStop = max(effectiveHitStop, 9)
            } else if nextRandomPercent() < (Self.critChancePercent(for: fighters[attacker].hero) + talentBonusCritPct) {
                damage = (damage * 130) / 100
                criticalTriggered = true
                effectiveHitStop = max(effectiveHitStop, 9)
            }
        }

        // Check unbreakable hyper-armor (Shogun kick / Legion King Heavy / Beast Form / Nonna Great Axe / Inquisitor Deliverance).
        var armored = false
        if !cataclysmConsumed && !nonnaExecuted && !data.isThrow, let defAttack = target.attack {
            let defData = moveData(forFighter: defender, move: defAttack.move, chargeTicks: defAttack.chargeTicks)
            let legionEarlyArmor = ruleset == .shadowArena && target.hero == .gale && defAttack.move == .heavy && defTalent.tier1 == .right
            let armorStart = legionEarlyArmor ? min(5, defData.armorStart >= 0 ? defData.armorStart : 5) : defData.armorStart
            let armorEnd = legionEarlyArmor ? max(defData.armorEnd, defData.startup + defData.active) : defData.armorEnd
            if armorStart >= 0 && defAttack.age >= armorStart && defAttack.age < armorEnd {
                armored = true
                let isEarlyTalentWindow = legionEarlyArmor && (defData.armorStart < 0 || defAttack.age < defData.armorStart)
                // Early Heavy Super-Armor talent absorbs with 35% damage reduction (65% taken); native late hyper-armor reduces to 40%.
                damage = max(1, isEarlyTalentWindow ? (damage * 65) / 100 : (damage * 4) / 10)
                events.append(.shogunArmorAbsorbed(defender: defender))
                if case .nonna(var defNonna) = arenaKitStates[defender], !defNonna.wolfActive {
                    defNonna.gainFlame(16)
                    defNonna.summonWolf(from: target.x, facing: target.facing)
                    arenaKitStates[defender] = .nonna(defNonna)
                }
            }
        }

        let isMultiHitIntermediate = ruleset == .shadowArena && !isCompanion &&
            data.hitCount > 1 && (fighters[attacker].attack?.hitsLanded ?? 1) < data.hitCount
        var brokeInquisitorForm = false
        var legionRevived = false
        var shogunRevived = false

        // SF4-calibrated single-hit burst ceiling (16% normals, 22% Shadow Arts) preserves heavy Shadow payoff without 3-shotting!
        if ruleset == .shadowArena && !cataclysmConsumed && !nonnaExecuted && !(attacker == 1 && enemyDamageBps > 15000) {
            let ceilingPct = data.isShadow ? 22 : 16
            damage = min(damage, max(1, (defenderMaxHP * ceilingPct) / 100))
        }

        // Overlord of Oppression (Shogun) OR Dark Incarnation (Legion King): single-trigger lethal cheat-death!
        if target.health - damage <= 0, var defShogun = shogunStates[defender],
           !defShogun.reviveUsed, defShogun.companionPhase != .unconscious {
            defShogun.reviveUsed = true
            defShogun.agonyRemainingTicks = DuelShogunState.agonyDurationTicks
            defShogun.companionPhase = .follow
            defShogun.companionTimer = 0
            defShogun.companionCooldown = 0
            if ruleset == .shadowArena {
                _ = defShogun.gainShadowEnergy(65)
                target.energy = defShogun.shadowEnergy
                shogunRevived = true
                if abs(fighters[attacker].x - target.x) <= 2400 {
                    fighters[attacker].velocityX = -direction * 115
                }
            }
            shogunStates[defender] = defShogun
            let baseRevive = (defenderMaxHP * DuelShogunState.reviveHealth) / 1000
            target.health = min(defenderMaxHP, baseRevive + (defTalent.tier3 == .right ? 240 : 0))
            target.invulnerable = 30
            target.stun = 0
            target.knockdown = 0
            target.velocityX = 0
            target.frozenTicks = 0
            target.attack = nil
            target.guarding = false
            effectiveHitStop = ruleset == .shadowArena ? max(effectiveHitStop, 9) : min(effectiveHitStop, 4)
            events.append(.shogunRevived(fighter: defender))
        } else if target.health - damage <= 0,
                  case .legionKing(var defLK) = arenaKitStates[defender],
                  !defLK.hasRevivedThisRound {
            defLK.triggerDarkIncarnation()
            arenaKitStates[defender] = .legionKing(defLK)
            legionRevived = true
            let reviveHP = DuelLegionKingState.darkIncarnationReviveHP + (defTalent.tier2 == .left ? 220 : 0)
            target.health = min(defenderMaxHP, reviveHP)
            target.energy = defLK.shadowEnergy
            target.invulnerable = DuelLegionKingState.darkIncarnationInvulnerableTicks
            target.stun = 0
            target.knockdown = 0
            target.velocityX = 0
            target.frozenTicks = 0
            target.attack = nil
            target.guarding = false
            if abs(fighters[attacker].x - target.x) <= 2400 {
                fighters[attacker].velocityX = -direction * 195
            }
            effectiveHitStop = max(effectiveHitStop, 10)
            events.append(.legionDarkIncarnation(fighter: defender))
        } else if target.health - damage <= 0,
                  ruleset == .shadowArena,
                  defender == 0,
                  !phoenixAshUsed,
                  hasRelic(.phoenixAsh, side: 0) {
            phoenixAshUsed = true
            legionRevived = true
            target.health = max(1, (defenderMaxHP * 25) / 100)
            target.invulnerable = 24
            target.stun = 0
            target.knockdown = 0
            target.velocityX = 0
            target.frozenTicks = 0
            target.attack = nil
            target.guarding = false
            if abs(fighters[attacker].x - target.x) <= 2600 {
                fighters[attacker].velocityX = -direction * 115
            }
            effectiveHitStop = max(effectiveHitStop, 10)
            events.append(.shogunRevived(fighter: defender))
        } else {
            target.health = max(0, target.health - damage)
            if !armored {
                target.frozenTicks = 0
                if ruleset == .shadowArena && target.health > 0 {
                    let wasAirborne = target.y > 0
                    let counterHitLaunch = counterHitTriggered && (move == .heavy || move == .weaponUp || move == .weaponBack)
                    let launches = data.launchVelocityY > 0 || emperorTransformJuggleLaunch || counterHitLaunch
                    let effectiveLaunchV = emperorTransformJuggleLaunch
                        ? max(128, data.launchVelocityY)
                        : (counterHitLaunch ? max(150, data.launchVelocityY) : data.launchVelocityY)
                    if wasAirborne && target.juggleHits < 2 {
                        // Mid-air Juggle continuation!
                        target.juggleHits += 1
                        target.stun = max(effectiveStun, 26)
                        if target.juggleHits >= 2 || (!isMultiHitIntermediate && (data.knockdown || criticalTriggered)) {
                            target.knockdown = 36
                            target.velocityY = max(target.velocityY, 55)
                        } else {
                            target.knockdown = 0
                            target.velocityY = max(target.velocityY, 105)
                        }
                    } else if launches && (!data.knockdown || emperorTransformJuggleLaunch || counterHitLaunch) && !nonnaExecuted {
                        // Launch cleanly into Juggle state (knockdown = 0 while airborne!)
                        target.stun = max(effectiveStun, 34)
                        target.knockdown = 0
                        target.velocityY = effectiveLaunchV
                        target.juggleHits = 0
                    } else {
                        target.stun = effectiveStun
                        target.knockdown = (!isMultiHitIntermediate && (data.knockdown || nonnaExecuted || criticalTriggered)) ? 54 : 0
                        if data.launchVelocityY > 0 && target.y == 0 {
                            target.velocityY = data.launchVelocityY
                        }
                    }
                } else {
                    target.stun = effectiveStun
                    target.knockdown = (data.knockdown || nonnaExecuted || criticalTriggered) ? 43 : 0
                }
                target.attack = nil
                target.guarding = false
                shogunStates[defender]?.heavyChargeTicks = 0
            }
        }

        if ruleset == .shadowArena && (counterHitTriggered || criticalTriggered) && hasRelic(.bloodMoon, side: attacker) {
            let heal = max(40, (attackerMaxHP * 8) / 100)
            fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + heal)
        }
        if ruleset == .shadowArena && counterHitTriggered && !isCompanion {
            awardArenaEnergy(to: attacker, amount: 10)
        }

        landedHits[attacker] += 1; damageDealt[attacker] += damage
        events.append(.hit(attacker: attacker, damage: damage))
        if counterHitTriggered { events.append(.counterHit(attacker: attacker, damage: damage)) }
        if data.isThrow { events.append(.throwHit(attacker: attacker, damage: damage, backThrow: move == .throwBack)) }
        if headHitTriggered { events.append(.headHit(attacker: attacker, damage: damage)) }
        if criticalTriggered { events.append(.criticalHit(attacker: attacker, damage: damage)) }
        if data.isCritical || midnightCrit { events.append(.shogunCritical(attacker: attacker, damage: damage)) }
        if nonnaTrueShapeHit && !nonnaExecuted { events.append(.nonnaTrueShapeStrike(attacker: attacker, damage: damage)) }
        if nonnaExecuted { events.append(.nonnaTrueShapeExecute(attacker: attacker, damage: damage)) }
        if midnightNocturneFired { events.append(.midnightNocturneBurst(attacker: attacker, damage: damage)) }

        // Defender Inquisitor counterplay: taking an unblocked hit dispels Stigmata & knocks out of Form of Light (-50% Light)!
        if !armored, case .inquisitor(var defInq) = arenaKitStates[defender] {
            if defInq.hasStigmataOnOpponent { defInq.dispelStigmata() }
            if defInq.isInFormOfLight {
                defInq.knockOutOfFormOfLight()
                brokeInquisitorForm = true
                events.append(.inquisitorLightFormBroken(defender: defender))
            }
            arenaKitStates[defender] = .inquisitor(defInq)
        }

        var chainSnaggedPull = false
        if isCompanion {
            if shogunStates[attacker] != nil {
                events.append(.shogunCompanionHit(owner: attacker, damage: damage))
                target.energy = max(0, target.energy - DuelShogunState.companionEnergyDrain)
                if var defShogun = shogunStates[defender] {
                    defShogun.shadowEnergy = max(0, defShogun.shadowEnergy - DuelShogunState.companionEnergyDrain)
                    target.energy = defShogun.shadowEnergy
                    shogunStates[defender] = defShogun
                }
                if case .midnight(var defMid) = arenaKitStates[defender] {
                    defMid.shadowEnergy = max(0, defMid.shadowEnergy - DuelShogunState.companionEnergyDrain)
                    arenaKitStates[defender] = .midnight(defMid)
                } else if case .emperor(var defEmp) = arenaKitStates[defender] {
                    defEmp.shadowEnergy = max(0, defEmp.shadowEnergy - DuelShogunState.companionEnergyDrain)
                    target.energy = defEmp.shadowEnergy
                    arenaKitStates[defender] = .emperor(defEmp)
                } else if case .legionKing(var defLK) = arenaKitStates[defender] {
                    defLK.shadowEnergy = max(0, defLK.shadowEnergy - DuelShogunState.companionEnergyDrain)
                    target.energy = defLK.shadowEnergy
                    arenaKitStates[defender] = .legionKing(defLK)
                } else if case .monkeyKing(var defMK) = arenaKitStates[defender] {
                    defMK.shadowEnergy = max(0, defMK.shadowEnergy - DuelShogunState.companionEnergyDrain)
                    target.energy = defMK.shadowEnergy
                    arenaKitStates[defender] = .monkeyKing(defMK)
                }
                awardShogunShadow(to: attacker, amount: DuelShogunState.companionShadowGain)
            }
        } else if shogunStates[attacker] != nil {
            if data.isShadow {
                let heal = (damage * 30) / 100
                fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + heal)
                if !cataclysmConsumed, var atkShogun = shogunStates[attacker], atkShogun.shadowPhase == .shadowForm {
                    if ruleset == .shadowArena {
                        // Balanced Shadow Arena escalation: landing a Shadow Art builds +45 toward 200 Cataclysm instead of 1-hit instant nuke!
                        if let phase = atkShogun.gainShadowEnergy(45) {
                            shogunStates[attacker] = atkShogun
                            fighters[attacker].energy = atkShogun.shadowEnergy
                            handleShogunPhaseTransition(owner: attacker, phase: phase)
                        } else {
                            shogunStates[attacker] = atkShogun
                            fighters[attacker].energy = atkShogun.shadowEnergy
                        }
                    } else {
                        atkShogun.enterCataclysm()
                        shogunStates[attacker] = atkShogun
                        fighters[attacker].energy = atkShogun.shadowEnergy
                        handleShogunPhaseTransition(owner: attacker, phase: .cataclysm)
                    }
                }
            } else {
                // Mechanism Talent — 吴庸·影刃噬魂 (Tier 2 Left): Shadow Form weapon strikes heal 15% of damage dealt!
                if ruleset == .shadowArena && atkTalent.tier2 == .left && !move.isKick && !data.isThrow &&
                    shogunStates[attacker]?.isInShadow == true {
                    let shadowHeal = max(1, (damage * 15) / 100)
                    fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + shadowHeal)
                }
                if data.shadowGain > 0 && !cataclysmConsumed {
                    awardShogunShadow(to: attacker, amount: data.shadowGain)
                }
            }
        } else {
            switch arenaKitStates[attacker] {
            case .emperor(var atkEmp):
                if move != .emperorTransform && move != .emperorBeastShadowJump && !(atkEmp.isBeastForm && move == .skill2) {
                    let baseGain = move == .heavy ? 24 : move == .skill1 ? 14 : 18
                    let gain = energyWithRelicBonus((!atkEmp.isBeastForm && atkTalent.tier1 == .left) ? (baseGain * 125) / 100 : baseGain, for: attacker)
                    atkEmp.gainShadow(gain)
                }
                if atkEmp.isBeastForm && data.startup > 0 && move != .emperorTransform && !data.isThrow && !move.isKick {
                    let baseHeal = DuelEmperorState.beastHitLifestealHP
                    let heal = atkTalent.tier2 == .left ? (baseHeal * 135) / 100 : baseHeal
                    fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + heal)
                    atkEmp.lifestealTotalHP += heal
                    events.append(.emperorLifesteal(fighter: attacker, healed: heal))
                }
                arenaKitStates[attacker] = .emperor(atkEmp)
                fighters[attacker].energy = atkEmp.shadowEnergy

            case .legionKing(var atkLK):
                if !data.isShadow {
                    let baseGain = move == .heavy ? 22 : move == .legionShadowChain ? 16 : 14
                    let gain = energyWithRelicBonus(atkTalent.tier2 == .right ? (baseGain * 120) / 100 : baseGain, for: attacker)
                    atkLK.gainShadow(gain)
                }
                if move == .legionShadowChain && !legionRevived && !shogunRevived && target.health > 0 {
                    // 4-Phase Legion King Shadow Chain Grab -> Airborne Overhead Whip-Yank -> Violent Ground Slam!
                    // Snare locks victim in place (zero 1-tick warp!) and lets Xu Xiao complete the full whip-slam animation.
                    if ruleset == .shadowArena && !armored && fighters[attacker].attack != nil {
                        let startAge = (fighters[attacker].attack?.age ?? 0) + 1
                        fighters[attacker].attack?.spawned = true
                        fighters[attacker].attack?.chargeTicks = startAge
                        target.frozenTicks = 22
                        target.movementDirection = -5
                        target.walking = false
                        target.guarding = false
                        target.attack = nil
                        target.knockdown = 0
                        target.stun = max(target.stun, 42)
                        target.velocityX = 0
                        target.velocityY = 0
                        target.juggleHits = 0
                        effectiveHitStop = min(effectiveHitStop, 3)
                        atkLK.chainSnagged = true
                        atkLK.chainActiveTicks = 28
                        atkLK.chainTargetX = target.x
                        chainSnaggedPull = true
                    } else {
                        let sweetSpotX = fighters[attacker].x + direction * DuelLegionKingState.chainPullDistance
                        let pulledX: Int = direction > 0 ? min(target.x, sweetSpotX) : max(target.x, sweetSpotX)
                        target.x = min(Self.rightWall, max(Self.leftWall, pulledX))
                        target.knockdown = 0
                        target.stun = 42
                        target.velocityY = max(DuelLegionKingState.chainLiftVelocityY, 215)
                        target.velocityX = -direction * 32
                        target.juggleHits = 0
                        atkLK.chainSnagged = true
                        atkLK.chainActiveTicks = max(atkLK.chainActiveTicks, 18)
                        atkLK.chainTargetX = target.x
                        chainSnaggedPull = true
                        events.append(.legionChainSnag(attacker: attacker, damage: damage))
                    }
                }
                arenaKitStates[attacker] = .legionKing(atkLK)
                fighters[attacker].energy = atkLK.shadowEnergy

            case .monkeyKing(var atkMK):
                if move == .monkeyHeavenlyPillar {
                    atkMK.heavenlyAuraTicks = monkeyFullEnergyPillar ? 360 : DuelMonkeyKingState.heavenlyAuraDurationTicks
                    events.append(.monkeyPillarSlam(attacker: attacker, damage: damage))
                } else {
                    let gain = energyWithRelicBonus(move == .monkeyAscensionPlunge ? 24 : move == .heavy ? 20 : 15, for: attacker)
                    atkMK.gainShadow(gain)
                }
                arenaKitStates[attacker] = .monkeyKing(atkMK)
                fighters[attacker].energy = atkMK.shadowEnergy

            case .inquisitor(var atkInq):
                if move == .skill1 {
                    atkInq.applyStigmata()
                    atkInq.gainLight(18)
                    let burn = DuelInquisitorState.stigmataEnergyBurn
                    target.energy = max(0, target.energy - burn)
                    if var defShogun = shogunStates[defender] {
                        defShogun.shadowEnergy = max(0, defShogun.shadowEnergy - burn)
                        target.energy = defShogun.shadowEnergy
                        shogunStates[defender] = defShogun
                    }
                    if case .midnight(var defMid) = arenaKitStates[defender] {
                        defMid.shadowEnergy = max(0, defMid.shadowEnergy - burn)
                        arenaKitStates[defender] = .midnight(defMid)
                    } else if case .nonna(var defNonna) = arenaKitStates[defender] {
                        defNonna.flamePower = max(0, defNonna.flamePower - burn)
                        arenaKitStates[defender] = .nonna(defNonna)
                    }
                    fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + scaledDamage(DuelInquisitorState.salvationHeal))
                    events.append(.inquisitorStigmataApplied(defender: defender))
                    arenaKitStates[attacker] = .inquisitor(atkInq)
                } else {
                    let wasBranded = atkInq.hasStigmataOnOpponent
                    atkInq.gainLight(wasBranded ? 24 : 15)
                    if atkInq.isInFormOfLight {
                        fighters[attacker].health = min(attackerMaxHP, fighters[attacker].health + (damage * 25) / 100)
                        target.energy = max(0, target.energy - 15)
                        if var defShogun = shogunStates[defender] {
                            defShogun.shadowEnergy = max(0, defShogun.shadowEnergy - 15)
                            target.energy = defShogun.shadowEnergy
                            shogunStates[defender] = defShogun
                        }
                        if case .midnight(var defMid) = arenaKitStates[defender] {
                            defMid.shadowEnergy = max(0, defMid.shadowEnergy - 15)
                            arenaKitStates[defender] = .midnight(defMid)
                        } else if case .nonna(var defNonna) = arenaKitStates[defender] {
                            defNonna.flamePower = max(0, defNonna.flamePower - 15)
                            arenaKitStates[defender] = .nonna(defNonna)
                        }
                    }
                    if wasBranded {
                        atkInq.stigmataHits += 1
                    } else if move == .skill2 || move == .inquisitorLightSpin || move == .inquisitorLightDown ||
                                (ruleset == .shadowArena && atkInq.isInFormOfLight && move == .weaponDown) {
                        atkInq.applyStigmata()
                        events.append(.inquisitorStigmataApplied(defender: defender))
                    }
                    let shouldDetonateEarly = wasBranded && !atkInq.isInFormOfLight && move == .finisher
                    arenaKitStates[attacker] = .inquisitor(atkInq)
                    if shouldDetonateEarly {
                        fighters[defender] = target
                        detonateInquisitorStigmata(attacker: attacker)
                        target = fighters[defender]
                    }
                }

            case .nonna(var atkNonna):
                atkNonna.gainFlame(move == .heavy ? 22 : 14)
                if move == .jab {
                    atkNonna.attackSeriesCount = 1
                } else if move == .cross {
                    atkNonna.attackSeriesCount = 2
                } else if move == .finisher || (move == .heavy && atkNonna.isInFlameForm) {
                    atkNonna.attackSeriesCount = 3
                    if !atkNonna.wolfActive {
                        atkNonna.summonWolf(from: fighters[attacker].x, facing: fighters[attacker].facing)
                    }
                } else {
                    atkNonna.attackSeriesCount = 0
                }
                arenaKitStates[attacker] = .nonna(atkNonna)

            case .midnight(var atkMid):
                if move == .midnightRemoval {
                    target.energy = 0
                    if var defShogun = shogunStates[defender] {
                        defShogun.shadowEnergy = 0
                        shogunStates[defender] = defShogun
                    }
                    if case .inquisitor(var defInq) = arenaKitStates[defender] {
                        defInq.lightPower = 0
                        arenaKitStates[defender] = .inquisitor(defInq)
                    }
                    if case .nonna(var defNonna) = arenaKitStates[defender] {
                        defNonna.flamePower = 0
                        arenaKitStates[defender] = .nonna(defNonna)
                    }
                    if case .midnight(var defMid) = arenaKitStates[defender] {
                        defMid.shadowEnergy = 0
                        arenaKitStates[defender] = .midnight(defMid)
                    }
                    // Executioner Herald: entering Shadow Form immediately resets Blink cooldown!
                    atkMid.shadowFormTicks = DuelMidnightState.shadowFormDurationTicks
                    atkMid.blinkCooldown = 0
                    arenaKitStates[attacker] = .midnight(atkMid)
                    events.append(.midnightRemovalStrike(attacker: attacker, damage: damage))
                    fighters[defender] = target
                    triggerInquisitorBanishingBlasphemy(against: attacker)
                    triggerNonnaAncientFury(against: attacker)
                    target = fighters[defender]
                } else {
                    if ruleset == .shadowArena && atkMid.isInShadowForm {
                        atkMid.gainShadow(25)
                        atkMid.blinkCooldown /= 2
                    } else if move == .skill1 {
                        atkMid.gainShadow(16)
                    } else {
                        atkMid.gainShadow(move == .heavy ? 20 : 14)
                    }
                    arenaKitStates[attacker] = .midnight(atkMid)
                }
            case .none:
                break
            }
        }

        // Authentic SF4 damage-taken energy charging for all 4 heroes.
        if !cataclysmConsumed && move != .midnightRemoval && target.health > 0 && !legionRevived {
            if shogunStates[defender] != nil {
                awardShogunShadow(to: defender, amount: 14)
            } else if ruleset == .shadowArena {
                switch arenaKitStates[defender] {
                case .emperor(var defEmp):
                    defEmp.gainShadow(12); arenaKitStates[defender] = .emperor(defEmp)
                    target.energy = defEmp.shadowEnergy
                case .legionKing(var defLK):
                    defLK.gainShadow(12); arenaKitStates[defender] = .legionKing(defLK)
                    target.energy = defLK.shadowEnergy
                case .monkeyKing(var defMK):
                    defMK.gainShadow(12); arenaKitStates[defender] = .monkeyKing(defMK)
                    target.energy = defMK.shadowEnergy
                case .inquisitor(var defInq):
                    if !brokeInquisitorForm {
                        defInq.gainLight(10); arenaKitStates[defender] = .inquisitor(defInq)
                    }
                case .nonna(var defNonna):
                    defNonna.gainFlame(10); arenaKitStates[defender] = .nonna(defNonna)
                case .midnight(var defMid):
                    defMid.gainShadow(10); arenaKitStates[defender] = .midnight(defMid)
                case .none:
                    break
                }
            }
        }

        // Knockback application: in `.shadowArena` use VELOCITY-BASED SLIDING KNOCKBACK (applied AFTER hitStop!),
        // never teleporting victim in mid-air before hitStop finishes!
        let wuYongImpaleLatch = ruleset == .shadowArena && !isCompanion && !armored &&
            !cataclysmConsumed && !legionRevived && !shogunRevived && target.health > 0 &&
            fighters[attacker].hero == .wuYong &&
            (move == .weaponForward || move == .shogunFierceReprisal) &&
            target.y <= 450 && target.knockdown == 0 && !target.isImpaled &&
            fighters[attacker].attack != nil
        if chainSnaggedPull || legionRevived || shogunRevived {
            // Pull or Revive counter-knockback already applied cleanly!
        } else if wuYongImpaleLatch {
            // Wu Yong Odachi Impale -> Overhead Skewer Lift -> Violent Opposite-Side Fling!
            let startAge = (fighters[attacker].attack?.age ?? 0) + 1
            fighters[attacker].attack?.spawned = true
            fighters[attacker].attack?.chargeTicks = startAge
            target.frozenTicks = 28
            target.movementDirection = -3
            target.walking = false
            target.guarding = false
            target.attack = nil
            target.stun = max(target.stun, 42)
            target.knockdown = 0
            target.velocityX = 0
            target.velocityY = 0
            target.x = min(Self.rightWall, max(Self.leftWall, fighters[attacker].x + direction * 1120))
            target.y = 220
            effectiveHitStop = max(effectiveHitStop, 9)
        } else if move == .throwBack {
            let behindX = fighters[attacker].x - direction * 820
            target.x = min(Self.rightWall, max(Self.leftWall, behindX))
            target.velocityX = -direction * 95
            target.facing = direction
            fighters[attacker].facing = -direction
        } else if ruleset == .shadowArena && move == .weaponBack && nonnaState(attacker) != nil && !armored {
            let behindX = fighters[attacker].x - direction * 760
            target.x = min(Self.rightWall, max(Self.leftWall, behindX))
            target.velocityX = -direction * 65
            target.facing = direction
            fighters[attacker].facing = -direction
        } else if move == .shogunDespotism {
            let pulledX = fighters[attacker].x + direction * 760
            if ruleset == .shadowArena {
                target.x = min(Self.rightWall, max(Self.leftWall, pulledX))
                target.velocityX = direction * 68
                target.velocityY = 215
                target.stun = 42
                target.knockdown = 0
                target.juggleHits = 0
                if var casterAtk = fighters[attacker].attack {
                    let d = moveData(forFighter: attacker, move: casterAtk.move, chargeTicks: casterAtk.chargeTicks)
                    casterAtk.age = max(casterAtk.age, d.duration - 14)
                    fighters[attacker].attack = casterAtk
                }
            } else {
                target.x = min(Self.rightWall, max(Self.leftWall, pulledX + direction * data.push))
            }
        } else if ruleset == .shadowArena {
            var effectivePush = armored ? data.push / 4 : (criticalTriggered || counterHitTriggered ? (data.push * 125) / 100 : data.push)
            if hasRelic(.titanImpact, side: attacker) && move == .heavy && !armored {
                effectivePush = (effectivePush * 130) / 100
            }
            // Compute crisp initial slide velocity (floor 82 mm/tick slides ~18-22cm so every flat-A strike carries real weight!)
            // Intermediate hits of a multi-hit string keep tight hit-glue so follow-up hits land cleanly.
            let rawSlide = min(240, max(82, (effectivePush * 48) / 100))
            let slideVel = isMultiHitIntermediate ? min(48, max(28, rawSlide / 2)) : rawSlide
            target.velocityX = direction * slideVel
            if !isCompanion && !isMultiHitIntermediate {
                let pinnedAtWall = (direction > 0 && target.x >= Self.rightWall - 260)
                    || (direction < 0 && target.x <= Self.leftWall + 260)
                if pinnedAtWall {
                    fighters[attacker].velocityX = -direction * min(135, max(44, (slideVel * 60) / 100))
                }
            }
        } else {
            let push = armored ? data.push / 4 : data.push
            target.x = min(Self.rightWall, max(Self.leftWall, target.x + direction * push))
        }
        if ruleset == .shadowArena && !isCompanion {
            // Intermediate hits of a string get a crisp 3-tick impulse; final hit carries weighted crunch (capped at 11 ticks = 183ms).
            if isMultiHitIntermediate { effectiveHitStop = min(effectiveHitStop, 3) }
            effectiveHitStop = min(11, effectiveHitStop)
        }
        hitStop = max(hitStop, effectiveHitStop)
        target.flash = 8; fighters[defender] = target
    }
    private mutating func resetRound() {
        let prevHeroes = fighters.map(\.hero)
        let carryoverBefore = squadCarryoverHealth
        let activeHeroes: [Hero] = (0..<2).map { i in
            if matchFormat == .squad3v3,
               squadRosters.indices.contains(i),
               squadIndices.indices.contains(i),
               squadRosters[i].indices.contains(squadIndices[i]) {
                return squadRosters[i][squadIndices[i]]
            }
            return i == 0 ? selectedHero : opponentHero
        }
        let resetFighters = [Fighter(hero: activeHeroes[0], x: 3500, facing: 1),
                             Fighter(hero: activeHeroes[1], x: 6500, facing: -1)]
        fighters = resetFighters
        for i in fighters.indices {
            let maxHP = maximumHealth(i)
            if matchFormat == .squad3v3 && squadCarryoverHealth[i] > 0 {
                fighters[i].health = min(maxHP, squadCarryoverHealth[i])
                squadCarryoverHealth[i] = 0
            } else {
                fighters[i].health = maxHP
            }
            if fighters[i].hero == .wuYong || ruleset == .shadowArena {
                fighters[i].energy = 0
            }
        }
        shogunStates = resetFighters.map { fighter in
            guard fighter.hero == .wuYong else { return nil }
            var state = DuelShogunState(ownerX: fighter.x, ownerFacing: fighter.facing)
            if ruleset == .shadowArena {
                state.companionX = min(Self.rightWall - 150, max(Self.leftWall + 150, fighter.x - fighter.facing * 1220))
            }
            return state
        }
        arenaKitStates = resetFighters.map { fighter in
            switch fighter.hero {
            case .gale:
                return ruleset == .shadowArena ? .legionKing(DuelLegionKingState()) : .inquisitor(DuelInquisitorState())
            case .liu:
                return ruleset == .shadowArena ? .emperor(DuelEmperorState()) : .nonna(DuelNonnaState())
            case .ember:
                return ruleset == .shadowArena ? .monkeyKing(DuelMonkeyKingState()) : .midnight(DuelMidnightState())
            case .wuYong:
                return nil
            }
        }
        guardRecoveryTicks = [0, 0]; comboCount = [0, 0]
        remainingTicks = ruleset == .shadowArena ? (Self.shadowArenaRoundSeconds * Self.ticksPerSecond) : 3600
        hitStop = 0; clearAllBufferedInputs()
        botHeld = .neutral; grapple = nil; phase = .fighting
        if matchFormat == .squad3v3 {
            for i in 0..<2 {
                let swappedIn = activeHeroes[i] != prevHeroes[i] ||
                    (carryoverBefore[i] == 0 && carryoverBefore[1 - i] > 0 && squadIndices[i] > 0)
                if swappedIn {
                    events.append(.squadTagIn(side: i, hero: activeHeroes[i]))
                }
            }
        }
    }

    private static func habitTag(for move: Move) -> Int {
        switch move {
        case .jab: return 0
        case .cross: return 1
        case .finisher: return 2
        case .heavy: return 3
        case .skill1: return 4
        case .skill2: return 5
        case .ultimate: return 6
        case .shogunFierceReprisal: return 7
        case .shogunDespotism: return 8
        case .inquisitorLightSpin: return 9
        case .midnightRemoval: return 10
        case .weaponForward: return 11
        case .weaponUp: return 12
        case .weaponDown: return 13
        case .weaponBack: return 14
        case .kick: return 15
        case .kickForward: return 16
        case .kickUp: return 17
        case .kickDown: return 18
        case .kickBack: return 19
        case .throwForward: return 20
        case .throwBack: return 21
        case .wakeupKick: return 22
        case .rollForward: return 23
        case .rollBack: return 24
        case .dashForward: return 25
        case .dashBack: return 26
        case .inquisitorLightUp: return 27
        case .inquisitorLightForward: return 28
        case .inquisitorLightDown: return 29
        case .emperorTransform: return 30
        case .emperorBeastShadowJump: return 31
        case .legionShadowChain: return 32
        case .legionShadowForward: return 33
        case .legionShadowDown: return 34
        case .monkeyAscensionPlunge: return 35
        case .monkeyHeavenlyPillar: return 36
        case .shogunShunGokuSatsu: return 37
        case .legionAbyssJudgement: return 38
        case .monkeySkyShatter: return 39
        case .emperorVoidCataclysm: return 40
        }
    }

    private mutating func recordPlayerMoveHabit(_ move: Move) {
        guard !playerMoveHistory.isEmpty else { return }
        for idx in 0..<(playerMoveHistory.count - 1) {
            playerMoveHistory[idx] = playerMoveHistory[idx + 1]
        }
        playerMoveHistory[playerMoveHistory.count - 1] = Self.habitTag(for: move)
    }

    private func playerMostRepeatedHabit() -> (tag: Int, count: Int) {
        var bestTag = -1
        var bestCount = 0
        for tag in playerMoveHistory where tag >= 0 {
            var count = 0
            for candidate in playerMoveHistory where candidate == tag { count += 1 }
            if count > bestCount {
                bestCount = count
                bestTag = tag
            }
        }
        return (bestTag, bestCount)
    }

    private func practiceDummyInput() -> Input {
        let me = fighters[1], foe = fighters[0]
        let distance = abs(me.x - foe.x)
        let foeAttacking = foe.attack != nil && distance < 2200
        switch practiceDummyMode {
        case .stand:
            return .neutral
        case .autoGuard:
            return foeAttacking ? Input(move: 0, guardHeld: true) : .neutral
        case .counterAttack:
            let canAct = me.stun == 0 && me.knockdown == 0 && me.frozenTicks == 0 && me.attack == nil && me.y == 0
            let foeInRecovery: Bool = {
                guard let atk = foe.attack else { return false }
                let d = moveData(forFighter: 0, move: atk.move, chargeTicks: atk.chargeTicks)
                return atk.age >= d.startup + d.active
            }()
            if canAct && distance < 1500 && (me.flash > 0 || foeInRecovery) {
                if ruleset == .shadowArena {
                    return Input(move: 0, weaponCommand: distance < 1050 ? .kick : .weapon)
                }
                return Input(move: 0, taps: .light)
            }
            return foeAttacking ? Input(move: 0, guardHeld: true) : .neutral
        case .antiAirJump:
            let canAct = me.stun == 0 && me.knockdown == 0 && me.frozenTicks == 0 && me.attack == nil
            if canAct && me.y > 0 && distance < 1550 {
                return ruleset == .shadowArena
                    ? Input(move: 0, weaponCommand: .kick)
                    : Input(move: 0, taps: .light)
            }
            if canAct && me.y == 0 && foe.y > 0 && distance < 1650 {
                return ruleset == .shadowArena
                    ? Input(move: 0, weaponCommand: .weaponUp)
                    : Input(move: 0, taps: .heavy)
            }
            if canAct && me.y == 0 && foe.attack != nil && distance < 1700 {
                return Input(move: 0, taps: .jump)
            }
            return .neutral
        }
    }

    private mutating func botInput() -> Input {
        let interval = ruleset == .shadowArena
            ? (difficulty == .learning ? 36 : (difficulty == .master ? 16 : 22))
            : (difficulty == .learning ? 24 : (difficulty == .master ? 7 : 10))
        var input = botHeld; input.taps = []; input.weaponCommand = nil; input.vertical = 0; input.dashDirection = 0
        // Decouple urgent wake-up, unblockable defense, throw tech, and parry reads onto a 6-tick cadence (still enforcing >=9f human reaction floor).
        let urgentWakeup = fighters[1].knockdown > 0 && fighters[1].knockdown <= 24 && fighters[1].y == 0 && fighters[1].health > 0
        let urgentJuggle = fighters[0].y > 0 && fighters[0].juggleHits < 2 && fighters[1].attack == nil
        let urgentDefense = (fighters[0].attack?.age ?? 0) >= 9 && fighters[1].attack == nil
        let urgentThrowTech = activeShadowArenaThrow().map { $0.attacker == 0 && $0.elapsed >= 2 && $0.elapsed <= 7 } ?? false
        let urgentCheck = ruleset == .shadowArena && difficulty != .learning &&
            (urgentThrowTech || (frame % 6 == 0 && (urgentWakeup || urgentJuggle || urgentDefense)))
        guard frame % interval == 0 || urgentCheck else { return input }
        random = random &* 6364136223846793005 &+ 1442695040888963407
        let choice = Int((random >> 32) % 100), me = fighters[1], foe = fighters[0]
        let distance = abs(me.x - foe.x), toward = foe.x > me.x ? 1 : -1
        input = .neutral
        let preferred = ruleset == .shadowArena
            ? (me.hero == .gale ? 1560 : me.hero == .wuYong ? 1380 : me.hero == .liu ? (emperorState(1)?.isBeastForm == true ? 1280 : 1120) : 1340)
            : (me.hero == .gale ? 1700 : me.hero == .wuYong ? 1200 : 900)
        let maxMeleeRange: Int = {
            switch me.hero {
            case .gale: return 1780
            case .wuYong: return 1680
            case .ember: return 1720
            case .liu: return emperorState(1)?.isBeastForm == true ? 1520 : 1320
            }
        }()
        if ruleset == .shadowArena {
            // 0-tech. Reactive SF4 Throw Tech ("拆投!") during Stage 1 clinch window (elapsed 2...7).
            if let liveThrow = activeShadowArenaThrow(), liveThrow.attacker == 0,
               liveThrow.elapsed >= 2, liveThrow.elapsed <= 7, difficulty != .learning {
                let techChance = difficulty == .master ? 46 : 24
                if liveThrow.elapsed == 3 && choice < techChance {
                    input.move = toward
                    input.weaponCommand = .weaponForward
                    botHeld = Input(move: 0)
                    return input
                }
                return .neutral
            }
            // 0. True SF4 Wake-up (Okizeme) decisions when knocked down!
            if me.knockdown > 0 && me.knockdown <= 24 && me.y == 0 && me.health > 0 {
                if difficulty != .learning && choice < (difficulty == .master ? 74 : 44) {
                    if distance < 1180 && (foe.attack != nil || choice < 36) {
                        input.weaponCommand = .kick
                    } else {
                        let nearCorner = me.x <= Self.leftWall + 1150 || me.x >= Self.rightWall - 1150
                        input.move = (nearCorner || choice < 54) ? toward : -toward
                        input.vertical = -1
                    }
                    botHeld = Input(move: 0)
                    return input
                }
            }
            // If this was an urgent off-interval tick and not waking up, only run high-priority defense/juggle checks.
            let isMainDecisionTick = (frame % interval == 0)

            // 0a. Cancel forward dash straight into a crisp strike once inside hero weapon reach!
            if difficulty != .learning, me.attack?.move == .dashForward, distance <= maxMeleeRange,
               foe.knockdown == 0, choice < (difficulty == .master ? 84 : 60) {
                input.move = toward
                input.weaponCommand = distance < 1100 ? .weapon : .weaponForward
                botHeld = Input(move: 0)
                return input
            }

            // 0b. Juggle / Chain-Snag / Wall-Splat / Despotism combo follow-up!
            if difficulty != .learning && foe.y > 0 && foe.juggleHits < 2 && foe.invulnerable == 0 &&
                me.attack == nil && me.stun == 0 && me.knockdown == 0 && distance < preferred + 220 &&
                choice < (difficulty == .master ? 84 : 52) {
                input.move = toward
                input.weaponCommand = distance < 1250 ? .weaponUp : .weaponForward
                botHeld = Input(move: toward)
                return input
            }

            // 0c. Continue Wu Yong Iaido Heavy charge if already charging and foe isn't immediately stuffing us!
            if let shogun = shogunStates[1], shogun.heavyChargeTicks > 0 {
                let foeThreatClose = foe.attack != nil && distance < 1300
                if !foeThreatClose && shogun.heavyChargeTicks < DuelShogunState.heavyFullChargeTicks {
                    input.heavyHeld = true
                    botHeld = Input(heavyHeld: true)
                    return input
                } else {
                    input.heavyHeld = false
                    botHeld = .neutral
                    return input
                }
            }

            // Footsies spacing dance around preferred range (±220mm) with occasional bait pauses.
            if distance > preferred + 220 {
                input.move = toward
            } else if distance < preferred - 260 && foe.attack == nil && choice < 34 {
                input.move = -toward
            } else if me.hero == .gale && distance < 1120 && choice < 48 {
                input.move = -toward
            } else if distance >= preferred - 180 && distance <= preferred + 220 && foe.attack == nil {
                // Micro shimmy or pause in footsies sweet spot.
                if choice < 26 { input.move = toward }
                else if choice < 48 { input.move = -toward }
            }

            // Duck incoming high ranged projectiles with manual crouch (teaches crouch-duck visually!).
            let incomingDuckable = projectiles.contains { p in
                p.owner == 0 && (p.kind == .emperorShadowDart || p.kind == .shadowKunai) &&
                abs(p.x - me.x) <= 2100 && abs(p.x - me.x) >= 320 &&
                (p.x - me.x) * p.direction < 0
            }
            if incomingDuckable && difficulty != .learning && choice < (difficulty == .master ? 62 : 30) {
                input.move = 0
                input.vertical = -1
                botHeld = Input(move: 0, vertical: -1)
                return input
            }

            let rangedReady: Bool = {
                switch arenaKitStates[1] {
                case .emperor(let emp): return !emp.isBeastForm ? emp.canCastRanged : (emp.rangedCooldown == 0 && distance < 1800)
                case .legionKing(let lk): return lk.canCastChain
                case .monkeyKing(let mk): return mk.canEnterAscension && distance > 1100 && distance < 2600
                case .inquisitor(let inq): return inq.canCastSalvation
                case .nonna(let nonna): return nonna.canLaunchOwl
                case .midnight(let mid): return mid.canCastKunai
                case .none: return false
                }
            }()
            // Monkey King perched atop Ascension Pillar: dive forward, back-vault strike, or slam Heavenly Pillar!
            if case .monkeyKing(let mk) = arenaKitStates[1], mk.isPerchedOnPillar {
                let slamChance = difficulty == .master ? 58 : (difficulty == .learning ? 22 : 34)
                if mk.canCastHeavenlyPillar && distance < 2100 && choice < slamChance {
                    input.weaponCommand = .shadow
                } else if distance < 2400 && choice < (difficulty == .master ? 84 : 66) {
                    input.weaponCommand = choice < 64 ? .weaponForward : .weaponBack
                } else if choice >= 84 {
                    input.move = -toward
                }
                botHeld = Input(move: input.move)
                return input
            }

            // Tactical layer (Challenging & Master): human-reaction (>=9f) unblockable evasion, Perfect Parry reads,
            // whiff punishes, and 3x spam habit counters so mindless button mashing is genuinely punished!
            if difficulty != .learning {
                let isMaster = difficulty == .master
                if let foeAtk = foe.attack {
                    let foeData = moveData(forFighter: 0, move: foeAtk.move, chargeTicks: foeAtk.chargeTicks)
                    let isUnblockableThreat = foeData.breaksBlock || foeData.isShadow || (foeAtk.move == .heavy && distance < 1300)
                    // Human reaction floor (>=9 ticks / 150ms) so baits still beat AI.
                    if isUnblockableThreat && guardRecoveryTicks[1] == 0 && foeAtk.age >= 9 && foeAtk.age < foeData.startup + 2 &&
                       distance < foeData.reach + 360 && choice < (isMaster ? 78 : 42) {
                        if foeData.hitZone == .low || foeAtk.move == .legionShadowDown {
                            input.move = distance < 1500 ? toward : -toward
                            input.taps = .jump
                        } else {
                            let nearCorner = me.x <= Self.leftWall + 1150 || me.x >= Self.rightWall - 1150
                            input.move = (nearCorner || distance < 1250) ? toward : -toward
                            input.vertical = -1
                        }
                        botHeld = Input(move: input.move)
                        return input
                    }
                    // Fair Perfect Parry read on readable telegraphed strikes >= 9f startup (respecting cooldown!).
                    let ticksToHit = foeData.startup - foeAtk.age
                    if !isUnblockableThreat && foeAtk.age >= 9 && ticksToHit >= 1 && ticksToHit <= 5 &&
                       me.parryCooldownTicks == 0 && distance < foeData.reach + 240 && choice < (isMaster ? 26 : 12) {
                        input.move = 0
                        input.guardHeld = true
                        botHeld = Input(move: 0, guardHeld: false)
                        return input
                    }
                    // Fast whiff punish during opponent recovery (punishes mindless air swings!).
                    if foeAtk.age >= foeData.startup + foeData.active && !foeAtk.connected &&
                       distance < maxMeleeRange + 340 && choice < (isMaster ? 88 : 56) {
                        input.move = toward
                        if distance > maxMeleeRange - 80 {
                            input.dashDirection = toward
                        } else {
                            input.weaponCommand = distance < 1100 ? .weapon : .weaponForward
                        }
                        botHeld = Input(move: input.move)
                        return input
                    }
                }
                // Player habit counter: read repeated spam in the last 6 player commits!
                let habit = playerMostRepeatedHabit()
                if habit.count >= 3 && distance < 2200 && choice < (isMaster ? 72 : 48) {
                    if habit.tag == 13 || habit.tag == 18 {
                        // Spamming low sweep (.weaponDown / .kickDown) -> jump in or crouch-block!
                        if choice < (isMaster ? 44 : 28) {
                            input.move = toward
                            input.taps = .jump
                        } else {
                            input.move = 0
                            input.vertical = -1
                        }
                        botHeld = Input(move: input.move, vertical: input.vertical)
                        return input
                    } else if habit.tag == 4 || habit.tag == 32 {
                        // Spamming ranged / chain -> forward roll through!
                        input.move = toward
                        input.vertical = -1
                        botHeld = Input(move: input.move)
                        return input
                    } else if habit.tag == 3 || habit.tag == 36 {
                        // Spamming Heavy or Heavenly Pillar -> evasive roll or back-dash punish!
                        if guardRecoveryTicks[1] == 0 && distance < 1650 {
                            input.move = distance < 1150 ? toward : -toward
                            input.vertical = -1
                        } else {
                            input.dashDirection = -toward
                        }
                        botHeld = Input(move: input.move)
                        return input
                    } else if (habit.tag == 0 || habit.tag == 11) && distance < 1550 {
                        // Spamming jab or forward poke -> back-step whiff bait, parry, or weaponBack counter!
                        if choice < (isMaster ? 46 : 30) {
                            input.dashDirection = -toward
                        } else if me.parryCooldownTicks == 0 {
                            input.move = 0
                            input.guardHeld = true
                        } else {
                            input.weaponCommand = .weaponBack
                        }
                        botHeld = Input(move: 0)
                        return input
                    } else if (habit.tag == 20 || habit.tag == 21 || habit.tag == 15) && distance < 1150 {
                        // Spamming throw or kick -> back-hop or fast kick counter!
                        if choice < (isMaster ? 44 : 26) {
                            input.dashDirection = -toward
                        } else {
                            input.weaponCommand = .kickForward
                        }
                        botHeld = Input(move: input.move)
                        return input
                    }
                }
                // Corner escape: wall-jump (agile heroes) or roll/hop toward center when pressured at walls.
                let nearWall = me.x <= Self.leftWall + 1100 || me.x >= Self.rightWall - 1100
                if isMaster && nearWall && distance < 1350 && foe.attack == nil && choice < 46 {
                    if me.hero != .gale && choice < 24 {
                        input.move = -toward
                        input.taps = .jump
                    } else {
                        input.move = toward
                        input.vertical = -1
                    }
                    botHeld = Input(move: input.move)
                    return input
                }
            }

            // If this was an urgent off-interval defense tick, guard readable incoming pokes instead of walking face-first into them!
            if !isMainDecisionTick {
                if difficulty != .learning, let foeAtk = foe.attack, foeAtk.age >= 9,
                   distance < maxMeleeRange + 220, choice < (difficulty == .master ? 74 : 56) {
                    let foeData = moveData(forFighter: 0, move: foeAtk.move, chargeTicks: foeAtk.chargeTicks)
                    if foeData.hitZone == .low && choice < (difficulty == .master ? 50 : 28) {
                        botHeld = Input(move: 0, vertical: -1)
                    } else {
                        botHeld = Input(move: distance < 1100 ? -toward : 0)
                    }
                    return botHeld
                }
                return botHeld
            }

            // SF4-style fundamentals (normal & master): punish unsafe blocked moves and keep pressure on a
            // confirmed hit instead of passively backing off.
            if difficulty != .learning, let foeAtk = foe.attack, foe.knockdown == 0 {
                let foeData = moveData(forFighter: 0, move: foeAtk.move, chargeTicks: foeAtk.chargeTicks)
                let foeRemaining = max(0, foeData.duration - foeAtk.age)
                let inRecovery = foeAtk.age >= foeData.startup + foeData.active
                let punishable = foeAtk.connected && inRecovery && me.guarding && foeRemaining > me.stun + 6
                if punishable && distance < maxMeleeRange && choice < (difficulty == .master ? 86 : 68) {
                    input.move = toward
                    input.weaponCommand = distance < 1080 ? .weapon : .weaponForward
                    botHeld = Input(move: input.move)
                    return input
                }
            }
            if difficulty != .learning, let myAtk = me.attack, myAtk.connected,
               foe.stun > 0, !foe.guarding, foe.knockdown == 0, distance < maxMeleeRange,
               choice < (difficulty == .master ? 84 : 50) {
                // Confirmed hit: buffer the next string link (jab -> cross -> finisher via the combo queue).
                input.weaponCommand = .weapon
                botHeld = Input(move: input.move)
                return input
            }

            // AI Wu Yong occasional Iaido Heavy Charge at safe mid-range (authentic Shogun pressure!).
            if me.hero == .wuYong && difficulty != .learning && foe.attack == nil &&
               distance >= 1450 && distance <= 2150 && choice < (difficulty == .master ? 18 : 10) {
                input.weaponCommand = .heavy
                input.heavyHeld = true
                botHeld = Input(heavyHeld: true)
                return input
            }

            // In Shadow Arena, standing neutral or backing up automatically blocks!
            let underComboPressure = me.flash > 0 || comboCount[0] >= 2
            let guardChance = underComboPressure
                ? (difficulty == .learning ? 42 : (difficulty == .master ? 76 : 68))
                : (difficulty == .learning ? 36 : (difficulty == .master ? 74 : 58))
            let neutralSwingChance = difficulty == .master ? 78 : 66
            if foe.attack != nil && distance < 1500 && difficulty != .learning && choice < (difficulty == .master ? 48 : 34),
               case .midnight(let mid) = arenaKitStates[1], mid.canUseBlink {
                input.move = -toward
                input.weaponCommand = .shadow
            } else if foe.attack != nil && distance < 1750 && choice < guardChance {
                // Crouch-block incoming low sweeps when readable!
                let foeLow = foe.attack.map { moveData(forFighter: 0, move: $0.move, chargeTicks: $0.chargeTicks).hitZone == .low && $0.age >= 8 } ?? false
                if foeLow && difficulty != .learning && choice < (difficulty == .master ? 48 : 26) {
                    input.move = 0
                    input.vertical = -1
                } else {
                    input.move = distance < 1100 ? -toward : 0
                }
            } else if canExecuteCloseThrow(side: 1) && (foe.guarding || choice < 18) &&
                      choice < (difficulty == .learning ? 12 : (difficulty == .master ? 62 : 44)) {
                let nearOwnCorner = (me.facing > 0 && me.x <= Self.leftWall + 1500) ||
                    (me.facing < 0 && me.x >= Self.rightWall - 1500)
                input.move = nearOwnCorner ? -toward : toward
                input.weaponCommand = (nearOwnCorner || choice % 2 == 1) ? .weaponBack : .weaponForward
            } else if let shogun = shogunStates[1] {
                if shogun.canUseShadowAbility && distance < 2200 && foe.y == 0 && choice < (difficulty == .master ? 70 : 52) {
                    input.move = distance > 1500 ? -toward : toward
                    input.weaponCommand = .shadow
                } else if shogun.isCompanionAvailable && distance <= 2800 && foe.y == 0 && foe.knockdown == 0 && choice < (difficulty == .master ? 64 : 48) {
                    input.weaponCommand = .ranged
                } else if foe.attack != nil && distance < 1250 && shogun.canUseRuthlessKick && choice < (difficulty == .master ? 60 : 42) {
                    input.weaponCommand = .kickForward
                } else if distance < maxMeleeRange && choice < neutralSwingChance {
                    // Wu Yong iaido gameplan: disciplined pokes, anti-air weaponUp, whiff-punish weaponForward/heavy.
                    if foe.y > 0 {
                        input.weaponCommand = .weaponUp
                    } else if distance > 1180 {
                        let pokes: [DuelWeaponCommand] = [.weaponForward, .weapon, .weaponDown, .weaponForward, .heavy]
                        input.weaponCommand = pokes[choice % pokes.count]
                    } else if distance <= Self.throwMaxDistance && difficulty == .learning {
                        let close: [DuelWeaponCommand] = [.weapon, .weaponUp, .weaponDown, .kick, .kickDown]
                        input.weaponCommand = close[choice % close.count]
                    } else {
                        let mix: [DuelWeaponCommand] = [.weapon, .weapon, .kick, .weaponDown, .weaponForward, .weaponBack, .kickDown, .heavy]
                        input.weaponCommand = mix[choice % mix.count]
                    }
                } else if choice > 93 {
                    input.taps = .jump
                }
            } else if case .emperor(let emp) = arenaKitStates[1], emp.canTransformToBeast && distance < 2400 && choice < (difficulty == .master ? 82 : 65) {
                input.weaponCommand = .shadow
            } else if case .emperor(let emp) = arenaKitStates[1], emp.canCastBeastShadow && distance < 2100 && choice < (difficulty == .master ? 72 : 55) {
                input.weaponCommand = .shadow
            } else if case .legionKing(let lk) = arenaKitStates[1], lk.canCastShadowAbility && distance < 2100 && choice < (difficulty == .master ? 72 : 55) {
                input.vertical = (foe.knockdown > 0 || distance < 1150) ? -1 : 0
                input.weaponCommand = .shadow
            } else if case .legionKing(let lk) = arenaKitStates[1], lk.canCastChain && distance >= 1400 && distance <= 4150 && choice < (difficulty == .master ? 64 : 46) {
                input.weaponCommand = .ranged
            } else if case .monkeyKing(let mk) = arenaKitStates[1], mk.canCastHeavenlyPillar && distance < 1900 && choice < (difficulty == .master ? 64 : (difficulty == .learning ? 28 : 42)) {
                input.weaponCommand = .shadow
            } else if case .monkeyKing(let mk) = arenaKitStates[1], mk.canEnterAscension && distance >= 1200 && distance <= 2500 && choice < (difficulty == .master ? 48 : (difficulty == .learning ? 20 : 30)) {
                input.weaponCommand = .ranged
            } else if case .inquisitor(let inq) = arenaKitStates[1], inq.canEnterFormOfLight && foe.y == 0 && choice < 55 {
                input.weaponCommand = .shadow
            } else if case .inquisitor(let inq) = arenaKitStates[1], inq.isInFormOfLight && distance < 1750 && choice < 62 {
                let lightMoves: [DuelWeaponCommand] = [.weaponForward, .weaponUp, .weaponDown, .shadow]
                input.weaponCommand = lightMoves[choice % lightMoves.count]
            } else if case .inquisitor(let inq) = arenaKitStates[1], inq.canCastDeliverance && distance < 1550 && choice < 38 {
                input.weaponCommand = .shadow
            } else if case .nonna(let nonna) = arenaKitStates[1], nonna.owlPhase == .latched && choice < 65 {
                input.weaponCommand = .ranged
            } else if case .nonna(let nonna) = arenaKitStates[1], nonna.canEnterFlameForm && distance < 1600 && choice < 45 {
                input.weaponCommand = .shadow
            } else if case .midnight(let mid) = arenaKitStates[1], mid.canUseRemoval && distance < 2500 && foe.y == 0 && choice < 50 {
                input.move = toward
                input.weaponCommand = .shadow
            } else if difficulty != .learning && distance > preferred + 650 && choice < (difficulty == .master ? 42 : 24) {
                input.dashDirection = toward
            } else if difficulty != .learning && foe.attack != nil && distance < 1150 && choice >= 72 && choice < 86 {
                input.dashDirection = -toward
            } else if distance < maxMeleeRange && choice < neutralSwingChance {
                // Hero-authentic neutral & pressure move pools (breathes in neutral instead of spamming every beat).
                if foe.y > 0 {
                    input.weaponCommand = distance < 1100 ? .kickUp : .weaponUp
                } else if distance > 1180 {
                    let longPokes: [DuelWeaponCommand]
                    switch me.hero {
                    case .gale:
                        longPokes = [.weaponForward, .weaponDown, .weaponBack, .heavy, .weaponForward]
                    case .ember:
                        longPokes = [.weaponForward, .weaponDown, .kickForward, .weapon, .heavy]
                    case .liu:
                        longPokes = [.weaponForward, .kickForward, .weapon, .weaponDown]
                    default:
                        longPokes = [.weaponForward, .weapon, .weaponDown, .heavy]
                    }
                    input.weaponCommand = longPokes[choice % longPokes.count]
                    if choice % 5 == 0 { input.move = toward }
                } else if distance <= Self.throwMaxDistance && difficulty == .learning {
                    let closeSafe: [DuelWeaponCommand] = [.weapon, .weaponUp, .weaponDown, .kick, .kickDown]
                    input.weaponCommand = closeSafe[choice % closeSafe.count]
                } else {
                    let heroMix: [DuelWeaponCommand]
                    switch me.hero {
                    case .gale:
                        // Legion greatsword: armored weaponBack / kickForward trade + sweeping low & heavy!
                        heroMix = [.weapon, .weaponForward, .weaponBack, .kickForward, .weaponDown, .kickBack, .heavy]
                    case .liu:
                        // Dynasty Emperor: fast 2-hit kick & kickDown pressure + weapon strings!
                        heroMix = [.kick, .kick, .kickDown, .weapon, .weaponForward, .weaponDown, .weaponUp, .heavy]
                    case .ember:
                        // Monkey King: agile staff pokes, flying kickForward & tricky weaponBack!
                        heroMix = [.weapon, .weaponForward, .kickForward, .weaponDown, .weaponBack, .kick, .heavy]
                    default:
                        heroMix = [.weapon, .weaponForward, .weaponUp, .weaponDown, .weaponBack, .kick, .kickDown, .heavy]
                    }
                    input.weaponCommand = heroMix[choice % heroMix.count]
                }
            } else if distance < 4200 && rangedReady && choice < (difficulty == .master ? 64 : 46) {
                input.weaponCommand = .ranged
            } else if choice > 92 {
                input.taps = .jump
            }
            botHeld = Input(move: input.move, vertical: input.vertical)
            return input
        }
        if distance > preferred { input.move = toward }
        else if me.hero == .gale && distance < 900 { input.move = -toward }
        if foe.attack?.move == .ultimate && distance < 1600 && difficulty != .learning && choice < (difficulty == .master ? 85 : 65) {
            input.move = -toward; input.taps = .jump
        }
        else if let shogun = shogunStates[1] {
            if shogun.canUseShadowAbility && distance < 2200 && foe.y == 0 && choice < (difficulty == .master ? 70 : 55) {
                input.move = distance > 1500 ? -toward : toward
                input.taps = .ultimate
            } else if shogun.isCompanionAvailable && abs(foe.x - shogun.companionX) < 1050 && choice < 50 {
                input.taps = .skill2
            } else if foe.attack != nil && distance < 1250 && shogun.canUseRuthlessKick && choice < 45 {
                input.taps = .skill1
            } else if foe.attack != nil && distance < 1700 && choice < (difficulty == .learning ? 30 : (difficulty == .master ? 75 : 60)) {
                input.guardHeld = true
            } else if distance < 1600 {
                input.taps = choice < 60 ? .light : .heavy
            } else if choice > 92 {
                input.taps = .jump
            }
        }
        else if case .inquisitor(let inq) = arenaKitStates[1], inq.canEnterFormOfLight && foe.y == 0 && choice < 55 {
            input.taps = .ultimate
        }
        else if case .nonna(let nonna) = arenaKitStates[1], nonna.owlPhase == .latched && choice < 65 {
            input.taps = .skill1
        }
        else if case .nonna(let nonna) = arenaKitStates[1], nonna.canEnterFlameForm && distance < 1600 && choice < 45 {
            input.taps = .skill2
        }
        else if case .midnight(let mid) = arenaKitStates[1], mid.canUseRemoval && distance < 2500 && foe.y == 0 && choice < 50 {
            input.taps = .ultimate
        }
        else if me.hero == .liu && me.energy == 100 && distance <= 1000 && foe.y == 0 && choice < 45 { input.taps = .ultimate }
        else if foe.attack != nil && distance < 1700 && choice < (difficulty == .learning ? 30 : (difficulty == .master ? 78 : 65)) { input.guardHeld = true }
        else if distance < 1300 { input.taps = choice < 65 ? .light : choice < 85 ? .heavy : .skill2 }
        else if distance < 4300 && me.energy >= 30 && choice < 55 { input.taps = .skill1 }
        else if choice > 90 { input.taps = .jump }
        botHeld = Input(move: input.move, guardHeld: input.guardHeld)
        return input
    }
}

/// Bound catch-up after a hitch; suspend resets the accumulator so background time
/// cannot advance a fight. Dropped time is reported rather than disguised as 60 FPS.
public struct DuelClock: Sendable {
    public private(set) var accumulator = 0.0
    public private(set) var droppedSeconds = 0.0
    public init() {}
    public mutating func reset() { accumulator = 0 }
    public mutating func consume(seconds: Double) -> Int {
        guard seconds.isFinite, seconds > 0 else { return 0 }
        let accepted = min(0.1, seconds)
        droppedSeconds += seconds - accepted; accumulator += accepted
        let ticks = min(6, Int((accumulator + 0.000000001) * 60))
        accumulator = max(0, accumulator - Double(ticks) / 60)
        return ticks
    }
}

// Kept in this file to inspect private state without widening gameplay access.
// Stored-property audit and exact field order: fighter-replay-state-encoding.md.
extension DuelGame {
    func appendReplayState(to writer: inout DuelReplayStateWriter) throws {
        try writer.hero(selectedHero); try writer.difficulty(difficulty); try writer.mode(mode)
        try writer.u8(ruleset.rawValue)
        try writer.array(fighters, limit: 2) { try $0.fighter($1) }
        try writer.array(projectiles) { try $0.projectile($1) }
        try writer.optional(grapple) { try $0.grapple($1) }
        try writer.phase(phase); try writer.int(frame); try writer.int(remainingTicks)
        try writer.array(wins, limit: 2) { try $0.int($1) }; try writer.int(hitStop)
        try writer.array(events) { try $0.event($1) }
        try writer.array(landedHits, limit: 2) { try $0.int($1) }
        try writer.array(damageDealt, limit: 2) { try $0.int($1) }
        try writer.optional(weaponFight) { writer, fight in try fight.appendReplayState(to: &writer) }
        try writer.array(shogunStates, limit: 2) { writer, state in
            try writer.optional(state) { try $1.appendReplayState(to: &$0) }
        }
        try writer.array(arenaKitStates, limit: 2) { writer, state in
            try writer.optional(state) { try $1.appendReplayState(to: &$0) }
        }
        try writer.array(guardRecoveryTicks, limit: 2) { try $0.int($1) }
        try writer.array(comboCount, limit: 2) { try $0.int($1) }
        try writer.u64(random); try writer.int(nextProjectile); try writer.input(botHeld)
        try writer.array(buffered, limit: 2) { try $0.int($1.rawValue) }
        try writer.array(bufferedCommands, limit: 2) { writer, cmd in
            try writer.optional(cmd) { try $0.command($1) }
        }
        try writer.array(bufferedTicks, limit: 2) { try $0.int($1) }
        try writer.array(bufferedCommandTicks, limit: 2) { try $0.int($1) }
        try writer.array(bufferedCommandVerticals, limit: 2) { try $0.int($1) }
        try writer.hero(opponentHero); try writer.bool(weaponModeRequested)
        try writer.u8(matchFormat.rawValue)
        try writer.array(talents, limit: 2) { try $0.u8($1.packedByte) }
        try writer.array(squadRosters, limit: 2) { writer, roster in
            try writer.array(roster, limit: 4) { try $0.hero($1) }
        }
        try writer.array(squadIndices, limit: 2) { try $0.int($1) }
        try writer.u8(practiceDummyMode.rawValue)
        try writer.array(playerMoveHistory, limit: 6) { try $0.int($1) }
        try writer.array(squadCarryoverHealth, limit: 2) { try $0.int($1) }
    }
}
