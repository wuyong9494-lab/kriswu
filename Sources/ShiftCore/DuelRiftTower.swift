import Foundation

/// 4 martial build schools ("武学流派") for 《裂隙轮回》 Roguelite synergy crafting (ABD Pillar A).
/// Collecting 2+ relics of the same school unlocks a live combat Resonance Awakening (`流派共鸣`).
public enum DuelRiftBuildSchool: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case thunder
    case flame
    case blood
    case shadow

    public var id: String { rawValue }

    public var bitFlag: Int {
        switch self {
        case .thunder: return 1 << 0
        case .flame: return 1 << 1
        case .blood: return 1 << 2
        case .shadow: return 1 << 3
        }
    }

    public var title: String {
        switch self {
        case .thunder: return "雷鸣一闪"
        case .flame: return "业火破阵"
        case .blood: return "血月噬魂"
        case .shadow: return "幻影居合"
        }
    }

    public var shortTag: String {
        switch self {
        case .thunder: return "雷"
        case .flame: return "火"
        case .blood: return "血"
        case .shadow: return "影"
        }
    }

    public var resonanceSummary: String {
        switch self {
        case .thunder: return "【2件共鸣】完美弹反额外 +18 能量并召落 160 点穿透天雷"
        case .flame: return "【2件共鸣】重击与破防削势额外 +35% 并震出熔岩冲击环"
        case .blood: return "【2件共鸣】暴击/破招回血翻倍至 16% 并触发血月脉冲"
        case .shadow: return "【2件共鸣】暗影回气再 ×1.25 且每次闪避/取消生成残影"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .thunder: return "bolt.fill"
        case .flame: return "flame.fill"
        case .blood: return "drop.fill"
        case .shadow: return "sparkles"
        }
    }
}

/// 12 mechanic-altering martial relics ("裂隙秘卷") drafted 1-of-3 between floors in
/// 《裂隙轮回》 Roguelite Tower. Every relic drives live deterministic simulation rules
/// inside `DuelGame` & Unity `SF4CombatEngine` (zero empty cosmetic placeholders).
public enum DuelRiftRelic: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case thunderParry
    case crimsonEdge
    case bloodMoon
    case shadowSurge
    case ironWill
    case windStep
    case executionBlade
    case steelBastion
    case lightningCombo
    case vampiricGuard
    case titanImpact
    case phoenixAsh

    public var id: String { rawValue }

    public var school: DuelRiftBuildSchool {
        switch self {
        case .thunderParry, .lightningCombo, .executionBlade: return .thunder
        case .crimsonEdge, .titanImpact, .steelBastion: return .flame
        case .bloodMoon, .vampiricGuard, .phoenixAsh: return .blood
        case .shadowSurge, .windStep, .ironWill: return .shadow
        }
    }

    public var title: String {
        switch self {
        case .thunderParry: return "雷鸣弹反"
        case .crimsonEdge: return "破甲重锋"
        case .bloodMoon: return "噬血狂潮"
        case .shadowSurge: return "暗影涌流"
        case .ironWill: return "不屈战意"
        case .windStep: return "疾风残影"
        case .executionBlade: return "绝命一闪"
        case .steelBastion: return "不动如山"
        case .lightningCombo: return "连环雷势"
        case .vampiricGuard: return "以守代攻"
        case .titanImpact: return "崩山重锤"
        case .phoenixAsh: return "涅槃余烬"
        }
    }

    public var rarityTag: String {
        switch self {
        case .thunderParry, .phoenixAsh, .executionBlade: return "绝世"
        case .bloodMoon, .titanImpact, .lightningCombo, .ironWill: return "秘传"
        case .crimsonEdge, .shadowSurge, .windStep, .steelBastion, .vampiricGuard: return "宗师"
        }
    }

    public var summary: String {
        switch self {
        case .thunderParry: return "完美弹反与立柱下砸召落追踪天雷，延长对手破绽 +10 帧"
        case .crimsonEdge: return "每次击中防御额外削减 50% 架势槽，极速触发崩解一闪"
        case .bloodMoon: return "破招或暴击回复 8% 最大生命；兽化重爪触发深渊三连残影穿刺"
        case .shadowSurge: return "能量获取 +35%；吴庸居合步取消原地留下 0.45s 延迟拔刀残影"
        case .ironWill: return "生命低于 35% 时伤害 +22%，且架势恢复翻倍"
        case .windStep: return "翻滚/疾退 +4 帧无敌；居合步取消自动生成斩击幻影夹击"
        case .executionBlade: return "对生命低于 25% 的敌人 +30% 斩杀伤害，崩解处决额外破甲"
        case .steelBastion: return "最大生命 +450，格挡免削血，每层过关额外回复 15% 生命"
        case .lightningCombo: return "3 连击与天柱下砸召唤苍雷追踪追击，附加 +14% 雷电伤害"
        case .vampiricGuard: return "成功格挡立刻回复 45 点生命并额外获得 +6 暗影能量"
        case .titanImpact: return "重击与蓄力斩释放 3 段烈焰熔岩地裂波，伤害 +18% 并强力震退"
        case .phoenixAsh: return "每层限一次：致命伤锁 1 血震退并自动开启 3 秒暗影领域回血 25%"
        }
    }

    public var sfSymbol: String {
        switch self {
        case .thunderParry: return "bolt.shield.fill"
        case .crimsonEdge: return "flame.fill"
        case .bloodMoon: return "drop.fill"
        case .shadowSurge: return "sparkles"
        case .ironWill: return "shield.lefthalf.filled"
        case .windStep: return "wind"
        case .executionBlade: return "burst.fill"
        case .steelBastion: return "mountain.2.fill"
        case .lightningCombo: return "bolt.fill"
        case .vampiricGuard: return "heart.circle.fill"
        case .titanImpact: return "hammer.fill"
        case .phoenixAsh: return "sun.max.fill"
        }
    }
}

/// Persistent Dojo Meta-Progression upgrades purchased with Honor Tokens earned across every run (ABD Pillar A).
public struct DuelDojoMetaUpgrades: Equatable, Codable, Sendable {
    public enum Kind: String, CaseIterable, Identifiable, Sendable {
        case bladeTemper
        case postureMastery
        case inkRecovery
        case relicReroll

        public var id: String { rawValue }

        public var title: String {
            switch self {
            case .bladeTemper: return "锻刃淬火"
            case .postureMastery: return "止水心法"
            case .inkRecovery: return "宣纸回气"
            case .relicReroll: return "秘卷推演"
            }
        }

        public var maxLevel: Int {
            switch self {
            case .relicReroll: return 3
            default: return 5
            }
        }

        public var effectPerLevel: String {
            switch self {
            case .bladeTemper: return "每级基础锋刃伤害 +4%"
            case .postureMastery: return "每级架势抗削韧性 +8%"
            case .inkRecovery: return "每级过关额外回血 +5%"
            case .relicReroll: return "每级每局秘卷重掷次数 +1"
            }
        }
    }

    public var bladeTemperLevel: Int = 0
    public var postureMasteryLevel: Int = 0
    public var inkRecoveryLevel: Int = 0
    public var relicRerollLevel: Int = 0

    public init(
        bladeTemperLevel: Int = 0,
        postureMasteryLevel: Int = 0,
        inkRecoveryLevel: Int = 0,
        relicRerollLevel: Int = 0
    ) {
        self.bladeTemperLevel = bladeTemperLevel
        self.postureMasteryLevel = postureMasteryLevel
        self.inkRecoveryLevel = inkRecoveryLevel
        self.relicRerollLevel = relicRerollLevel
    }

    public func level(for kind: Kind) -> Int {
        switch kind {
        case .bladeTemper: return bladeTemperLevel
        case .postureMastery: return postureMasteryLevel
        case .inkRecovery: return inkRecoveryLevel
        case .relicReroll: return relicRerollLevel
        }
    }

    public func nextCost(for kind: Kind) -> Int? {
        let cur = level(for: kind)
        guard cur < kind.maxLevel else { return nil }
        switch kind {
        case .bladeTemper: return 120 + cur * 90
        case .postureMastery: return 120 + cur * 90
        case .inkRecovery: return 100 + cur * 80
        case .relicReroll: return 150 + cur * 120
        }
    }

    public var playerMetaDamageBps: Int { 10000 + min(5, max(0, bladeTemperLevel)) * 400 }
    public var playerMetaGuardBps: Int { 10000 + min(5, max(0, postureMasteryLevel)) * 800 }
    public var clearHealBonusBps: Int { min(5, max(0, inkRecoveryLevel)) * 500 }
    public var initialRerollsPerRun: Int { 1 + min(3, max(0, relicRerollLevel)) }

    public mutating func increment(_ kind: Kind) {
        switch kind {
        case .bladeTemper: bladeTemperLevel = min(kind.maxLevel, bladeTemperLevel + 1)
        case .postureMastery: postureMasteryLevel = min(kind.maxLevel, postureMasteryLevel + 1)
        case .inkRecovery: inkRecoveryLevel = min(kind.maxLevel, inkRecoveryLevel + 1)
        case .relicReroll: relicRerollLevel = min(kind.maxLevel, relicRerollLevel + 1)
        }
    }
}

/// Global deterministic daily seeded challenge ("每日裂隙奇遇") — identical seed & relic pool for all players each day.
public struct DuelRiftDailyChallenge: Equatable, Codable, Sendable {
    public let dateKey: String      // "yyyy-MM-dd" in Asia/Shanghai
    public let seed: UInt64
    public let title: String
    public let ruleSummary: String
    public let modifierMask: Int
    public let bonusHonor: Int
}

/// Complete encounter specification for a single floor of 《裂隙轮回》 (9 floors = 3 Acts × 3 Floors).
public struct DuelRiftFloor: Equatable, Identifiable, Sendable {
    public let floor: Int        // 1...9
    public let act: Int          // 1...3
    public let title: String
    public let subtitle: String
    public let opponentHero: DuelGame.Hero
    public let difficulty: DuelGame.Difficulty
    public let stageTheme: DuelStageTheme
    public let isBoss: Bool
    /// Opponent HP multiplier in basis points (10000 = 1.00x).
    public let enemyHealthBps: Int
    /// Opponent damage multiplier in basis points (10000 = 1.00x).
    public let enemyDamageBps: Int
    public let honorReward: Int

    public var id: Int { floor }
}

/// Active deterministic run state inside 《裂隙轮回》.
public struct DuelRiftRunState: Equatable, Codable, Sendable {
    public let seed: UInt64
    public let hero: DuelGame.Hero
    public var currentFloor: Int
    public var carriedHealthRatioBps: Int // 10000 = 100% HP carried into next floor
    public var relics: [DuelRiftRelic]
    public var pendingDraftChoices: [DuelRiftRelic]
    public var totalParries: Int
    public var totalGuardBreaks: Int
    public var totalDamage: Int
    public var isCompleted: Bool
    public var isDefeated: Bool
    public var rerollsRemaining: Int
    public var draftRerollStep: Int
    public var isDailyChallenge: Bool
    public var dailyTitle: String?

    public init(
        hero: DuelGame.Hero,
        seed: UInt64 = 0x5249_4654_0001,
        rerollsRemaining: Int = 1,
        isDailyChallenge: Bool = false,
        dailyTitle: String? = nil
    ) {
        self.seed = seed
        self.hero = hero
        self.currentFloor = 1
        self.carriedHealthRatioBps = 10000
        self.relics = []
        self.pendingDraftChoices = []
        self.totalParries = 0
        self.totalGuardBreaks = 0
        self.totalDamage = 0
        self.isCompleted = false
        self.isDefeated = false
        self.rerollsRemaining = max(0, rerollsRemaining)
        self.draftRerollStep = 0
        self.isDailyChallenge = isDailyChallenge
        self.dailyTitle = dailyTitle
    }

    private enum CodingKeys: String, CodingKey {
        case seed, hero, currentFloor, carriedHealthRatioBps, relics, pendingDraftChoices
        case totalParries, totalGuardBreaks, totalDamage, isCompleted, isDefeated
        case rerollsRemaining, draftRerollStep, isDailyChallenge, dailyTitle
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        seed = try c.decode(UInt64.self, forKey: .seed)
        hero = try c.decode(DuelGame.Hero.self, forKey: .hero)
        currentFloor = try c.decode(Int.self, forKey: .currentFloor)
        carriedHealthRatioBps = try c.decode(Int.self, forKey: .carriedHealthRatioBps)
        relics = try c.decode([DuelRiftRelic].self, forKey: .relics)
        pendingDraftChoices = try c.decode([DuelRiftRelic].self, forKey: .pendingDraftChoices)
        totalParries = try c.decode(Int.self, forKey: .totalParries)
        totalGuardBreaks = try c.decode(Int.self, forKey: .totalGuardBreaks)
        totalDamage = try c.decode(Int.self, forKey: .totalDamage)
        isCompleted = try c.decode(Bool.self, forKey: .isCompleted)
        isDefeated = try c.decode(Bool.self, forKey: .isDefeated)
        rerollsRemaining = try c.decodeIfPresent(Int.self, forKey: .rerollsRemaining) ?? 1
        draftRerollStep = try c.decodeIfPresent(Int.self, forKey: .draftRerollStep) ?? 0
        isDailyChallenge = try c.decodeIfPresent(Bool.self, forKey: .isDailyChallenge) ?? false
        dailyTitle = try c.decodeIfPresent(String.self, forKey: .dailyTitle)
    }

    public var activeFloorSpec: DuelRiftFloor {
        DuelRiftTower.floor(currentFloor, playerHero: hero, seed: seed)
    }

    public var activeSynergies: [DuelRiftBuildSchool] {
        DuelRiftTower.activeSynergies(for: relics)
    }
}

/// Persistent progression record across 《裂隙轮回》 & standard matches.
public struct DuelRiftTowerProgress: Equatable, Codable, Sendable {
    public var highestFloorCleared: Int = 0
    public var totalTowerClears: Int = 0
    public var totalParries: Int = 0
    public var totalMatchesWon: Int = 0
    public var honorTokens: Int = 0
    public var heroMasteryXP: [String: Int] = [:]
    public var activeRun: DuelRiftRunState? = nil
    public var metaUpgrades: DuelDojoMetaUpgrades = DuelDojoMetaUpgrades()
    public var clearedDailyDateKeys: Set<String> = []

    public init() {}

    private enum CodingKeys: String, CodingKey {
        case highestFloorCleared, totalTowerClears, totalParries, totalMatchesWon
        case honorTokens, heroMasteryXP, activeRun, metaUpgrades, clearedDailyDateKeys
    }

    public init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        highestFloorCleared = try c.decodeIfPresent(Int.self, forKey: .highestFloorCleared) ?? 0
        totalTowerClears = try c.decodeIfPresent(Int.self, forKey: .totalTowerClears) ?? 0
        totalParries = try c.decodeIfPresent(Int.self, forKey: .totalParries) ?? 0
        totalMatchesWon = try c.decodeIfPresent(Int.self, forKey: .totalMatchesWon) ?? 0
        honorTokens = try c.decodeIfPresent(Int.self, forKey: .honorTokens) ?? 0
        heroMasteryXP = try c.decodeIfPresent([String: Int].self, forKey: .heroMasteryXP) ?? [:]
        activeRun = try c.decodeIfPresent(DuelRiftRunState.self, forKey: .activeRun)
        metaUpgrades = try c.decodeIfPresent(DuelDojoMetaUpgrades.self, forKey: .metaUpgrades) ?? DuelDojoMetaUpgrades()
        clearedDailyDateKeys = try c.decodeIfPresent(Set<String>.self, forKey: .clearedDailyDateKeys) ?? []
    }

    public func masteryLevel(for hero: DuelGame.Hero) -> Int {
        let xp = heroMasteryXP[hero.rawValue] ?? 0
        return max(1, min(50, 1 + xp / 250))
    }

    public mutating func awardMastery(hero: DuelGame.Hero, xp: Int, honor: Int) {
        heroMasteryXP[hero.rawValue, default: 0] += max(0, xp)
        honorTokens += max(0, honor)
    }

    @discardableResult
    public mutating func purchaseMetaUpgrade(_ kind: DuelDojoMetaUpgrades.Kind) -> Bool {
        guard let cost = metaUpgrades.nextCost(for: kind), honorTokens >= cost else { return false }
        honorTokens -= cost
        metaUpgrades.increment(kind)
        return true
    }
}

/// Deterministic generator and progression controller for 《裂隙轮回》 Roguelite Tower.
public enum DuelRiftTower {
    public static let totalFloors = 9

    /// Returns all build schools with 2+ collected relics (active Resonance Awakening).
    public static func activeSynergies(for relics: [DuelRiftRelic]) -> [DuelRiftBuildSchool] {
        var counts: [DuelRiftBuildSchool: Int] = [:]
        for r in relics { counts[r.school, default: 0] += 1 }
        return DuelRiftBuildSchool.allCases.filter { (counts[$0] ?? 0) >= 2 }
    }

    /// 4-bit school resonance mask matching Unity `SF4CombatEngine.ComputePlayerSynergyMask()`.
    public static func synergyBitmask(for relics: [DuelRiftRelic]) -> Int {
        activeSynergies(for: relics).reduce(0) { $0 | $1.bitFlag }
    }

    /// Deterministic global daily seeded challenge keyed by Beijing calendar date.
    public static func dailyChallenge(for date: Date = Date()) -> DuelRiftDailyChallenge {
        var cal = Calendar(identifier: .gregorian)
        cal.timeZone = TimeZone(identifier: "Asia/Shanghai") ?? .current
        let comps = cal.dateComponents([.year, .month, .day], from: date)
        let y = comps.year ?? 2026
        let m = comps.month ?? 1
        let d = comps.day ?? 1
        let key = String(format: "%04d-%02d-%02d", y, m, d)
        let dayNum = UInt64(y * 10000 + m * 100 + d)
        let seed = (dayNum &* 6364136223846793005 &+ 0x5249_4654_DA17)
        let presets: [(String, String, Int)] = [
            ("一闪死斗", "全层无削血格挡 · 完美弹反触发水墨天雷一闪", 4),
            ("疾风暗影", "敌我暗影回气加速 · 高频奥义博弈", 2),
            ("霸体镇岳", "首领重击附带霸体 · 破势处决立功", 1),
            ("无双修罗", "高攻高赏 · 通关额外获 300 荣誉令", 3)
        ]
        let pick = presets[Int(dayNum % UInt64(presets.count))]
        return DuelRiftDailyChallenge(
            dateKey: key,
            seed: seed,
            title: "每日奇遇 · \(pick.0)",
            ruleSummary: pick.1,
            modifierMask: pick.2,
            bonusHonor: 300
        )
    }

    public static func floor(_ index: Int, playerHero: DuelGame.Hero, seed: UInt64) -> DuelRiftFloor {
        let clamped = max(1, min(totalFloors, index))
        let act = ((clamped - 1) / 3) + 1
        let isBoss = clamped % 3 == 0
        let pool = DuelGame.Hero.allCases.filter { $0 != playerHero }
        let pickIdx = Int((seed &+ UInt64(clamped * 31)) % UInt64(max(1, pool.count)))
        let opp: DuelGame.Hero
        switch clamped {
        case 3: opp = playerHero == .wuYong ? .gale : .wuYong
        case 6: opp = playerHero == .liu ? .ember : .liu
        case 9: opp = playerHero == .gale ? .wuYong : .gale
        default: opp = pool.isEmpty ? playerHero : pool[pickIdx]
        }

        let stage: DuelStageTheme
        switch clamped {
        case 1, 2, 3: stage = .sanctuary
        case 4, 5: stage = .bambooShrine
        case 6, 7: stage = .crimsonCliff
        default: stage = .frostBridge
        }

        let difficulty: DuelGame.Difficulty
        switch clamped {
        case 1, 2: difficulty = .learning
        case 3, 4, 5, 6: difficulty = .challenging
        default: difficulty = .master
        }

        let titles: [(String, String)] = [
            ("第一重 · 古寺问剑", "残碑初试锋芒"),
            ("第二重 · 檐下影袭", "疾锋连斩试炼"),
            ("第三重 · 吴庸幻影", "一幕首领 · 居合断水"),
            ("第四重 · 幽竹听风", "月下身法破阵"),
            ("第五重 · 禁卫双刃", "强攻架势压制"),
            ("第六重 · 刘泉纬魔君", "二幕首领 · 暗影兽降临"),
            ("第七重 · 赤崖熔铁", "烈焰绝壁死斗"),
            ("第八重 · 霜桥铁骑", "寒霜绝境强敌"),
            ("第九重 · 镇岳问刀", "终幕首领 · 破军霸主")
        ]
        let (title, subtitle) = titles[clamped - 1]
        let hpBps = isBoss ? (10200 + act * 1100) : (8200 + clamped * 450)
        let dmgBps = isBoss ? (9600 + act * 550) : (8000 + clamped * 320)
        let reward = isBoss ? (140 + act * 60) : (45 + clamped * 12)

        return DuelRiftFloor(
            floor: clamped,
            act: act,
            title: title,
            subtitle: subtitle,
            opponentHero: opp,
            difficulty: difficulty,
            stageTheme: stage,
            isBoss: isBoss,
            enemyHealthBps: hpBps,
            enemyDamageBps: dmgBps,
            honorReward: reward
        )
    }

    /// Deterministically drafts 3 distinct unowned relics after clearing a floor (supports reroll offset).
    public static func draftRelics(for run: DuelRiftRunState) -> [DuelRiftRelic] {
        var remaining = DuelRiftRelic.allCases.filter { !run.relics.contains($0) }
        if remaining.isEmpty { return [] }
        var rng = run.seed
            ^ UInt64(run.currentFloor * 0x9E37_79B9)
            ^ UInt64((run.draftRerollStep + 1) * 0x517C_C1B7)
        var picked: [DuelRiftRelic] = []
        while picked.count < 3 && !remaining.isEmpty {
            rng = rng &* 6364136223846793005 &+ 1442695040888963407
            let idx = Int((rng >> 33) % UInt64(remaining.count))
            picked.append(remaining.remove(at: idx))
        }
        return picked
    }

    /// Consumes 1 reroll charge to deterministically generate a fresh 3-relic build draft.
    @discardableResult
    public static func rerollDraft(in run: inout DuelRiftRunState) -> Bool {
        guard !run.isCompleted, !run.isDefeated, run.rerollsRemaining > 0, !run.pendingDraftChoices.isEmpty else {
            return false
        }
        run.rerollsRemaining -= 1
        run.draftRerollStep += 1
        run.pendingDraftChoices = draftRelics(for: run)
        return true
    }

    /// Records a floor victory, heals carryover HP (25% baseline + 15% Steel Bastion + Dojo Meta bonus), and prepares 3 relic choices.
    public static func completeCurrentFloor(
        run: inout DuelRiftRunState,
        remainingHealth: Int,
        maxHealth: Int,
        parries: Int,
        guardBreaks: Int,
        damage: Int,
        metaHealBonusBps: Int = 0
    ) {
        run.totalParries += max(0, parries)
        run.totalGuardBreaks += max(0, guardBreaks)
        run.totalDamage += max(0, damage)
        let ratio = maxHealth > 0 ? (max(1, remainingHealth) * 10000) / maxHealth : 10000
        let healBonus = (run.relics.contains(.steelBastion) ? 4000 : 2500) + max(0, metaHealBonusBps)
        run.carriedHealthRatioBps = min(10000, max(3500, ratio + healBonus))
        if run.currentFloor >= totalFloors {
            run.isCompleted = true
            run.pendingDraftChoices = []
        } else {
            run.pendingDraftChoices = draftRelics(for: run)
        }
    }

    /// Prepares a deterministic 3-relic opening draft before Floor 1 begins (without advancing floor).
    public static func prepareOpeningDraft(in run: inout DuelRiftRunState) {
        guard !run.isCompleted, !run.isDefeated, run.relics.isEmpty else { return }
        if run.pendingDraftChoices.isEmpty {
            run.pendingDraftChoices = draftRelics(for: run)
        }
    }

    /// Equips an opening relic for Floor 1 without advancing `currentFloor`.
    public static func chooseOpeningRelic(_ relic: DuelRiftRelic, in run: inout DuelRiftRunState) {
        guard !run.isCompleted, !run.isDefeated else { return }
        if !run.relics.contains(relic) {
            run.relics.append(relic)
        }
        run.pendingDraftChoices = []
    }

    /// Applies chosen relic and advances the run cleanly onto the next floor.
    public static func chooseRelic(_ relic: DuelRiftRelic, in run: inout DuelRiftRunState) {
        guard !run.isCompleted, !run.isDefeated else { return }
        if !run.relics.contains(relic) {
            run.relics.append(relic)
        }
        run.pendingDraftChoices = []
        run.currentFloor = min(totalFloors, run.currentFloor + 1)
    }
}
