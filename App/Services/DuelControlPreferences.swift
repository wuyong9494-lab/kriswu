import Foundation
import SwiftUI

/// Persisted ergonomic touch-control, haptics, and graphics tier preferences
/// shared across Lobby, Combat HUD, and iCloud Key-Value Sync (`DuelCloudSyncStore`).
@MainActor
final class DuelControlPreferences: ObservableObject {
    enum ControlStyle: String, CaseIterable, Identifiable, Sendable {
        case modern = "modern"
        case classic = "classic"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .modern: return "灵动模式"
            case .classic: return "宗师手操"
            }
        }
        var subtitle: String {
            switch self {
            case .modern: return "悬浮自适应摇杆 + 弹反/连招视觉提示"
            case .classic: return "纯正八向精确搓招，无辅助提示"
            }
        }
    }

    enum GraphicsTierPreference: String, CaseIterable, Identifiable, Sendable {
        case auto = "auto"
        case ultra = "ultra"
        case high = "high"
        case balanced = "balanced"
        case thermalSafe = "thermalSafe"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .auto: return "自动适配"
            case .ultra: return "极致 120Hz"
            case .high: return "高清 60Hz"
            case .balanced: return "均衡省电"
            case .thermalSafe: return "温控稳帧"
            }
        }
    }

    static let shared = DuelControlPreferences()
    static let didChangeNotification = Notification.Name("com.kriswu.bladerift.controlPreferencesDidChange")

    private enum Keys {
        static let floatingJoystick = "com.kriswu.bladerift.pref.floatingJoystick"
        static let controlStyle = "com.kriswu.bladerift.pref.controlStyle"
        static let buttonScale = "com.kriswu.bladerift.pref.buttonScale"
        static let hudOpacity = "com.kriswu.bladerift.pref.hudOpacity"
        static let hapticsEnabled = "com.kriswu.bladerift.pref.hapticsEnabled"
        static let graphicsTier = "com.kriswu.bladerift.pref.graphicsTier"
        static let bgmMuted = "com.kriswu.bladerift.pref.bgmMuted"
        static let sfxMuted = "com.kriswu.bladerift.pref.sfxMuted"
    }

    @Published var floatingJoystick: Bool {
        didSet { persist() }
    }
    @Published var controlStyle: ControlStyle {
        didSet { persist() }
    }
    @Published var buttonScale: Double {
        didSet { persist() }
    }
    @Published var hudOpacity: Double {
        didSet { persist() }
    }
    @Published var hapticsEnabled: Bool {
        didSet { persist() }
    }
    @Published var graphicsTier: GraphicsTierPreference {
        didSet { persist() }
    }
    @Published var bgmMuted: Bool {
        didSet {
            persist()
            DuelAdaptiveBGM.shared.refreshMuteState()
        }
    }
    @Published var sfxMuted: Bool {
        didSet { persist() }
    }

    private let defaults: UserDefaults
    private var suppressPersist = false

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let hasFloating = defaults.object(forKey: Keys.floatingJoystick) != nil
        self.floatingJoystick = hasFloating ? defaults.bool(forKey: Keys.floatingJoystick) : true
        self.controlStyle = ControlStyle(rawValue: defaults.string(forKey: Keys.controlStyle) ?? "") ?? .modern
        let savedScale = defaults.double(forKey: Keys.buttonScale)
        self.buttonScale = savedScale > 0.1 ? min(1.25, max(0.85, savedScale)) : 1.0
        let savedOpacity = defaults.double(forKey: Keys.hudOpacity)
        self.hudOpacity = savedOpacity > 0.1 ? min(1.0, max(0.45, savedOpacity)) : 1.0
        let hasHaptics = defaults.object(forKey: Keys.hapticsEnabled) != nil
        self.hapticsEnabled = hasHaptics ? defaults.bool(forKey: Keys.hapticsEnabled) : true
        self.graphicsTier = GraphicsTierPreference(rawValue: defaults.string(forKey: Keys.graphicsTier) ?? "") ?? .auto
        self.bgmMuted = defaults.bool(forKey: Keys.bgmMuted)
        self.sfxMuted = defaults.bool(forKey: Keys.sfxMuted)
    }

    func resetDefaults() {
        suppressPersist = true
        floatingJoystick = true
        controlStyle = .modern
        buttonScale = 1.0
        hudOpacity = 1.0
        hapticsEnabled = true
        graphicsTier = .auto
        bgmMuted = false
        sfxMuted = false
        suppressPersist = false
        persist()
        DuelAdaptiveBGM.shared.refreshMuteState()
    }

    private func persist() {
        guard !suppressPersist else { return }
        defaults.set(floatingJoystick, forKey: Keys.floatingJoystick)
        defaults.set(controlStyle.rawValue, forKey: Keys.controlStyle)
        defaults.set(buttonScale, forKey: Keys.buttonScale)
        defaults.set(hudOpacity, forKey: Keys.hudOpacity)
        defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        defaults.set(graphicsTier.rawValue, forKey: Keys.graphicsTier)
        defaults.set(bgmMuted, forKey: Keys.bgmMuted)
        defaults.set(sfxMuted, forKey: Keys.sfxMuted)
        DuelCloudSyncStore.shared.pushControlPreferences(
            floatingJoystick: floatingJoystick,
            controlStyleRaw: controlStyle.rawValue,
            buttonScale: buttonScale,
            hudOpacity: hudOpacity,
            hapticsEnabled: hapticsEnabled
        )
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }

    func applyCloudSnapshot(
        floatingJoystick: Bool?,
        controlStyleRaw: String?,
        buttonScale: Double?,
        hudOpacity: Double?,
        hapticsEnabled: Bool?
    ) {
        suppressPersist = true
        if let f = floatingJoystick { self.floatingJoystick = f }
        if let raw = controlStyleRaw, let style = ControlStyle(rawValue: raw) { self.controlStyle = style }
        if let s = buttonScale, s >= 0.85, s <= 1.25 { self.buttonScale = s }
        if let o = hudOpacity, o >= 0.45, o <= 1.0 { self.hudOpacity = o }
        if let h = hapticsEnabled { self.hapticsEnabled = h }
        suppressPersist = false
        NotificationCenter.default.post(name: Self.didChangeNotification, object: self)
    }
}
