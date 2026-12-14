import Foundation
#if canImport(SwiftUI)
import SwiftUI
#endif
#if canImport(GameKit)
import GameKit
#endif

enum DuelColorblindPalette: String, CaseIterable, Sendable, Codable {
    case standard
    case protanopia
    case deuteranopia
    case tritanopia

    var displayNameZh: String {
        switch self {
        case .standard: return "标准配色"
        case .protanopia: return "红色盲高对比"
        case .deuteranopia: return "绿色盲高对比"
        case .tritanopia: return "蓝黄色盲高对比"
        }
    }

    #if canImport(SwiftUI)
    func color(forFrameDigit ch: Character) -> Color {
        switch (self, ch) {
        case (_, "0"): return Color.white.opacity(0.12)
        case (.standard, "1"), (.tritanopia, "1"): return Color(red: 0.22, green: 0.86, blue: 0.50)
        case (.protanopia, "1"), (.deuteranopia, "1"): return Color(red: 0.20, green: 0.72, blue: 0.98)
        case (.standard, "2"): return Color(red: 0.95, green: 0.28, blue: 0.30)
        case (.protanopia, "2"), (.deuteranopia, "2"): return Color(red: 0.96, green: 0.62, blue: 0.14)
        case (.tritanopia, "2"): return Color(red: 0.94, green: 0.24, blue: 0.48)
        case (_, "3"): return Color(red: 0.26, green: 0.56, blue: 0.96)
        case (_, "4"): return Color(red: 0.96, green: 0.82, blue: 0.22)
        case (_, "5"): return Color(red: 0.24, green: 0.92, blue: 0.96)
        default: return Color(red: 0.86, green: 0.54, blue: 0.98)
        }
    }

    func telegraphColor(kind: String) -> Color {
        switch (self, kind) {
        case (.protanopia, "danger"), (.deuteranopia, "danger"):
            return Color(red: 0.98, green: 0.68, blue: 0.14)
        case (.tritanopia, "danger"):
            return Color(red: 0.96, green: 0.24, blue: 0.54)
        case (_, "danger"):
            return Color(red: 0.98, green: 0.28, blue: 0.22)
        case (.protanopia, "counter"), (.deuteranopia, "counter"):
            return Color(red: 0.22, green: 0.78, blue: 1.0)
        case (_, "counter"):
            return Color(red: 0.36, green: 0.94, blue: 0.78)
        default:
            return Color(red: 0.98, green: 0.84, blue: 0.36)
        }
    }
    #endif
}

enum DuelAchievementId: String, CaseIterable, Sendable {
    case firstFixedParry = "bladerift.ach.first_fixed_parry"
    case tipSweetspotMaster = "bladerift.ach.tip_sweetspot_50"
    case masterDojo12Clear = "bladerift.ach.master_dojo_12"
    case wallSplatFinisher = "bladerift.ach.wall_splat_ko"
    case burnoutComeback = "bladerift.ach.burnout_comeback"
    case couchGamepadDuel = "bladerift.ach.couch_2p_duel"
    case remotePvpFirstWin = "bladerift.ach.remote_pvp_win"
    case wuYongThreeMarkThunder = "bladerift.ach.wu_three_mark"
    case riftTowerFloor10 = "bladerift.ach.rift_tower_10"
    case modernAndClassicDual = "bladerift.ach.dual_style_win"
}

@MainActor
final class DuelFeaturedCoordinator: ObservableObject {
    static let shared = DuelFeaturedCoordinator()

    @Published var colorblindPalette: DuelColorblindPalette {
        didSet {
            UserDefaults.standard.set(colorblindPalette.rawValue, forKey: "bladerift.colorblindPalette")
        }
    }

    private var hasWarmedUp = false

    private init() {
        let saved = UserDefaults.standard.string(forKey: "bladerift.colorblindPalette")
        self.colorblindPalette = DuelColorblindPalette(rawValue: saved ?? "") ?? .standard
    }

    func warmUpForSub2SecondLaunch() {
        guard !hasWarmedUp else { return }
        hasWarmedUp = true
        DuelBladeHapticsEngine.shared.prepareEngineIfNeeded()
    }

    func reportAchievement(_ id: DuelAchievementId, percentComplete: Double = 100.0) {
        #if canImport(GameKit)
        guard GKLocalPlayer.local.isAuthenticated else { return }
        let ach = GKAchievement(identifier: id.rawValue)
        ach.percentComplete = min(100.0, max(0.0, percentComplete))
        ach.showsCompletionBanner = true
        GKAchievement.report([ach]) { _ in }
        #endif
    }
}
