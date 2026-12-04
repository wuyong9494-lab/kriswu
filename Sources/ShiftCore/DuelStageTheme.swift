import Foundation

/// Selectable 3D Shadow Arena dynamic stages (100% original PBR GLBs + Radiance RGBE HDR IBLs).
public enum DuelStageTheme: String, CaseIterable, Codable, Identifiable, Sendable {
    case sanctuary
    case bambooShrine
    case crimsonCliff
    case frostBridge

    public var id: String { rawValue }

    public var title: String {
        switch self {
        case .sanctuary: return "日光古寺"
        case .bambooShrine: return "月夜竹林"
        case .crimsonCliff: return "赤焰断壁"
        case .frostBridge: return "霜雪悬桥"
        }
    }

    public var subtitle: String {
        switch self {
        case .sanctuary: return "古寺庭院 · 红枫晨雾"
        case .bambooShrine: return "月夜神社 · 翠竹流萤"
        case .crimsonCliff: return "残阳古栈 · 炽烬风烟"
        case .frostBridge: return "雪岭悬桥 · 寒霜飞雪"
        }
    }

    public var glbResourceName: String {
        switch self {
        case .sanctuary: return "DuelStage_Sanctuary"
        case .bambooShrine: return "DuelStage_BambooShrine"
        case .crimsonCliff: return "DuelStage_CrimsonCliff"
        case .frostBridge: return "DuelStage_FrostBridge"
        }
    }

    public var hdrResourceName: String {
        switch self {
        case .sanctuary: return "DuelEnv_Sunlit"
        case .bambooShrine: return "DuelEnv_MoonBamboo"
        case .crimsonCliff: return "DuelEnv_CrimsonDusk"
        case .frostBridge: return "DuelEnv_FrostMist"
        }
    }
}

/// Lobby selector supporting explicit stage or deterministic random pick at match start.
public enum DuelStageSelection: Equatable, Hashable, Codable, Sendable {
    case fixed(DuelStageTheme)
    case random

    public var title: String {
        switch self {
        case .fixed(let theme): return theme.title
        case .random: return "随机舞台"
        }
    }

    public var shortTitle: String {
        switch self {
        case .fixed(.sanctuary): return "古寺"
        case .fixed(.bambooShrine): return "竹林"
        case .fixed(.crimsonCliff): return "赤壁"
        case .fixed(.frostBridge): return "雪桥"
        case .random: return "随机"
        }
    }

    public func resolve(seed: UInt64 = UInt64.random(in: 1...UInt64.max)) -> DuelStageTheme {
        switch self {
        case .fixed(let theme): return theme
        case .random:
            let all = DuelStageTheme.allCases
            return all[Int(seed % UInt64(all.count))]
        }
    }
}
