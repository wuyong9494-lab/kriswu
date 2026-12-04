import Foundation

/// Per-hero 3-tier binary talent loadout (0 = unselected / classic balance, 1 = left branch, 2 = right branch).
/// Compact, deterministic, Codable, and serialized canonically in `DuelReplayState`.
public struct DuelHeroTalentLoadout: Equatable, Hashable, Codable, Sendable {
    public enum Branch: UInt8, CaseIterable, Codable, Sendable {
        case none = 0
        case left = 1
        case right = 2
    }

    public var tier1: Branch
    public var tier2: Branch
    public var tier3: Branch

    public static let standard = DuelHeroTalentLoadout(tier1: .none, tier2: .none, tier3: .none)

    public init(tier1: Branch = .none, tier2: Branch = .none, tier3: Branch = .none) {
        self.tier1 = tier1
        self.tier2 = tier2
        self.tier3 = tier3
    }

    public var packedByte: UInt8 {
        (tier1.rawValue & 0x3) | ((tier2.rawValue & 0x3) << 2) | ((tier3.rawValue & 0x3) << 4)
    }

    public init(packedByte: UInt8) {
        self.tier1 = Branch(rawValue: packedByte & 0x3) ?? .none
        self.tier2 = Branch(rawValue: (packedByte >> 2) & 0x3) ?? .none
        self.tier3 = Branch(rawValue: (packedByte >> 4) & 0x3) ?? .none
    }

    public subscript(tier index: Int) -> Branch {
        get {
            switch index {
            case 0: return tier1
            case 1: return tier2
            case 2: return tier3
            default: return .none
            }
        }
        set {
            switch index {
            case 0: tier1 = newValue
            case 1: tier2 = newValue
            case 2: tier3 = newValue
            default: break
            }
        }
    }
}

/// Complete 4-hero × 3-tier binary talent catalog (24 authentic martial talents).
public enum DuelHeroTalent {
    public struct Option: Equatable, Sendable {
        public let branch: DuelHeroTalentLoadout.Branch
        public let title: String
        public let summary: String
    }

    public struct Tier: Equatable, Identifiable, Sendable {
        public let id: Int
        public let label: String
        public let left: Option
        public let right: Option
    }

    public static func tiers(for hero: DuelGame.Hero) -> [Tier] {
        switch hero {
        case .wuYong:
            return [
                Tier(id: 0, label: "第一重 · 刀意",
                     left: Option(branch: .left, title: "疾速破甲居合", summary: "重击蓄力 +25%；完美弹反后下一次武器斩化为破防红闪 (+22% 伤害)"),
                     right: Option(branch: .right, title: "死士余震", summary: "死士突袭眩晕延长 +12 帧")),
                Tier(id: 1, label: "第二重 · 威压",
                     left: Option(branch: .left, title: "影刃噬魂", summary: "暗影能量获取 +20%；暗影形态武器斩附带 15% 吸血"),
                     right: Option(branch: .right, title: "铁甲霸权", summary: "无情突进踢冷却缩短 30%")),
                Tier(id: 2, label: "第三重 · 霸主",
                     left: Option(branch: .left, title: "灾变狂斩", summary: "暗影技与灾变斩伤害 +14%"),
                     right: Option(branch: .right, title: "压迫不屈", summary: "死士代死重生额外 +240 生命"))
            ]
        case .liu:
            return [
                Tier(id: 0, label: "第一重 · 影仪",
                     left: Option(branch: .left, title: "影镖聚能", summary: "人形态蓄影速度 +25%"),
                     right: Option(branch: .right, title: "疾影双镖", summary: "远程冷却 -25%，人形态一次连发两枚暗影飞镖")),
                Tier(id: 1, label: "第二重 · 兽性",
                     left: Option(branch: .left, title: "噬血狂爪", summary: "暗影兽爪击命中与格挡吸血 +35%"),
                     right: Option(branch: .right, title: "兽影裂空", summary: "兽态暗影扑杀伤害 +16%")),
                Tier(id: 2, label: "第三重 · 降临",
                     left: Option(branch: .left, title: "震波浮空", summary: "变身震波伤害 +25%，并击飞浮空对手衔接空连"),
                     right: Option(branch: .right, title: "暗影狂怒", summary: "暗影兽形态暴击率 +8%"))
            ]
        case .gale:
            return [
                Tier(id: 0, label: "第一重 · 铁链",
                     left: Option(branch: .left, title: "鬼链疾驰", summary: "暗影锁链冷却缩短 25%"),
                     right: Option(branch: .right, title: "铁壁霸体", summary: "暗影锁链伤害 +20%；重剑第 5 帧即获霸体且减伤 35%")),
                Tier(id: 1, label: "第二重 · 亡灵",
                     left: Option(branch: .left, title: "不灭庇护", summary: "暗影化身复苏额外 +220 生命"),
                     right: Option(branch: .right, title: "暗影增幅", summary: "暗影能量获取 +20%")),
                Tier(id: 2, label: "第三重 · 军团",
                     left: Option(branch: .left, title: "军团处决", summary: "暗影技伤害 +14%；对 22% 血下或破防目标斩杀 +45% 伤害"),
                     right: Option(branch: .right, title: "钢铁统御", summary: "最大生命值提升 +300"))
            ]
        case .ember:
            return [
                Tier(id: 0, label: "第一重 · 腾云",
                     left: Option(branch: .left, title: "筋斗凌空", summary: "腾云攀棍冷却缩短 25%"),
                     right: Option(branch: .right, title: "如意反震", summary: "凌空闪避 +8 暗影；后+武器旋棍可直接反弹敌方飞行物")),
                Tier(id: 1, label: "第二重 · 神柱",
                     left: Option(branch: .left, title: "俯冲必暴", summary: "攀棍俯冲劈棍必定触发暴击"),
                     right: Option(branch: .right, title: "定海破防", summary: "定海神柱伤害 +15%，并附带强力破防震荡波")),
                Tier(id: 2, label: "第三重 · 齐天",
                     left: Option(branch: .left, title: "齐天战意", summary: "全武器招式伤害 +8%"),
                     right: Option(branch: .right, title: "金刚之躯", summary: "最大生命值提升 +300"))
            ]
        }
    }
}

/// Match format: classic 1v1 Best-of-3 or 3v3 Squad Gauntlet with carry-over HP + 20% recovery.
public enum DuelMatchFormat: UInt8, CaseIterable, Codable, Sendable {
    case solo1v1 = 0
    case squad3v3 = 1

    public var title: String {
        switch self {
        case .solo1v1: return "1v1 决斗"
        case .squad3v3: return "3v3 车轮战"
        }
    }
}

/// Pro Training Room dummy AI posture & reaction mode.
public enum DuelPracticeDummyMode: UInt8, CaseIterable, Codable, Sendable {
    case stand = 0
    case autoGuard = 1
    case counterAttack = 2
    case antiAirJump = 3

    public var title: String {
        switch self {
        case .stand: return "站立"
        case .autoGuard: return "自动格挡"
        case .counterAttack: return "防反反击"
        case .antiAirJump: return "防空跳"
        }
    }
}
