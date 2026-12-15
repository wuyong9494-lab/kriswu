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
            case .modern: return "现代模式"
            case .classic: return "经典模式"
            }
        }
        var subtitle: String {
            switch self {
            case .modern: return "现代模式 · 一键必杀/智能辅助连段"
            case .classic: return "经典模式 · 全指令搓招/100%满额伤害"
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

    enum GamepadButtonSlot: String, CaseIterable, Identifiable, Sendable {
        case buttonX = "X"
        case buttonY = "Y"
        case buttonA = "A"
        case buttonB = "B"
        case leftShoulder = "LB"
        case rightShoulder = "RB"
        case leftTrigger = "LT"
        case rightTrigger = "RT"

        var id: String { rawValue }
        var label: String {
            switch self {
            case .buttonX: return "X / □"
            case .buttonY: return "Y / △"
            case .buttonA: return "A / ✕"
            case .buttonB: return "B / ○"
            case .leftShoulder: return "LB / L1"
            case .rightShoulder: return "RB / R1"
            case .leftTrigger: return "LT / L2"
            case .rightTrigger: return "RT / R2"
            }
        }
    }

    enum GamepadPreset: String, CaseIterable, Identifiable, Sendable {
        case standard = "standard"
        case shoulderCombo = "shoulderCombo"
        case arcadeClassic = "arcadeClassic"

        var id: String { rawValue }
        var title: String {
            switch self {
            case .standard: return "标准格斗"
            case .shoulderCombo: return "肩键连招"
            case .arcadeClassic: return "街机经典"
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
        static let gamepadWeapon = "com.kriswu.bladerift.pref.gp.weapon"
        static let gamepadKick = "com.kriswu.bladerift.pref.gp.kick"
        static let gamepadRanged = "com.kriswu.bladerift.pref.gp.ranged"
        static let gamepadShadow = "com.kriswu.bladerift.pref.gp.shadow"
        static let gamepadGuard = "com.kriswu.bladerift.pref.gp.guard"
        static let gamepadThrow = "com.kriswu.bladerift.pref.gp.throw"
        static let tvProjectionBoost = "com.kriswu.bladerift.pref.tvProjectionBoost"
        static let hideTouchOnGamepad = "com.kriswu.bladerift.pref.hideTouchOnGamepad"
        static let oneFingerMode = "com.kriswu.bladerift.pref.oneFingerMode"
        static let headgearHiddenMask = "com.kriswu.bladerift.pref.headgearHiddenMask"
    }

    @Published var floatingJoystick: Bool {
        didSet { persist() }
    }
    @Published var controlStyle: ControlStyle {
        didSet { persist() }
    }
    @Published var p2ControlStyle: ControlStyle { didSet { persist() } }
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
    @Published var gamepadWeaponButton: GamepadButtonSlot {
        didSet { persist() }
    }
    @Published var gamepadKickButton: GamepadButtonSlot {
        didSet { persist() }
    }
    @Published var gamepadRangedButton: GamepadButtonSlot {
        didSet { persist() }
    }
    @Published var gamepadShadowButton: GamepadButtonSlot {
        didSet { persist() }
    }
    @Published var gamepadGuardButton: GamepadButtonSlot {
        didSet { persist() }
    }
    @Published var gamepadThrowButton: GamepadButtonSlot {
        didSet { persist() }
    }
    /// 投屏低延迟稳帧模式（投屏 / 外接电视自动锁定 1080p60 零超采样、关闭 MSAA、降阴影贴图与粒子）
    @Published var tvProjectionBoost: Bool {
        didSet {
            persist()
            DuelPerformanceGovernor.shared.refresh()
        }
    }
    /// 连接手柄或投屏时隐藏虚拟按键（触控区仍可随时轻触唤醒）
    @Published var hideTouchControlsOnGamepad: Bool {
        didSet { persist() }
    }
    /// Apple Design Awards 包容性无障碍：「一指武道」单指智能手势连招模式
    @Published var oneFingerMode: Bool {
        didSet { persist() }
    }
    /// 四将头饰（斗笠/面具/重盔/战带）手动摘戴位掩码：0 = 默认全员佩戴，对应位为 1 表示摘下显露完整头部
    @Published var headgearHiddenMask: Int {
        didSet { persist() }
    }

    func isHeadgearWorn(for hero: DuelGame.Hero) -> Bool {
        DuelHeroHeadgear.isWorn(for: hero, hiddenMask: headgearHiddenMask)
    }

    func setHeadgearWorn(_ worn: Bool, for hero: DuelGame.Hero) {
        headgearHiddenMask = DuelHeroHeadgear.setting(worn: worn, for: hero, in: headgearHiddenMask)
    }

    @discardableResult
    func toggleHeadgear(for hero: DuelGame.Hero) -> Bool {
        headgearHiddenMask = DuelHeroHeadgear.toggling(for: hero, in: headgearHiddenMask)
        return isHeadgearWorn(for: hero)
    }

    private let defaults: UserDefaults
    private var suppressPersist = false

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let hasFloating = defaults.object(forKey: Keys.floatingJoystick) != nil
        self.floatingJoystick = hasFloating ? defaults.bool(forKey: Keys.floatingJoystick) : true
        self.controlStyle = ControlStyle(rawValue: defaults.string(forKey: Keys.controlStyle) ?? "") ?? .modern
        let p2Raw = defaults.string(forKey: "com.kriswu.bladerift.pref.p2ControlStyle") ?? ControlStyle.modern.rawValue
        self.p2ControlStyle = ControlStyle(rawValue: p2Raw) ?? .modern
        let savedScale = defaults.double(forKey: Keys.buttonScale)
        self.buttonScale = savedScale > 0.1 ? min(1.25, max(0.85, savedScale)) : 1.0
        let savedOpacity = defaults.double(forKey: Keys.hudOpacity)
        self.hudOpacity = savedOpacity > 0.1 ? min(1.0, max(0.45, savedOpacity)) : 1.0
        let hasHaptics = defaults.object(forKey: Keys.hapticsEnabled) != nil
        self.hapticsEnabled = hasHaptics ? defaults.bool(forKey: Keys.hapticsEnabled) : true
        self.graphicsTier = GraphicsTierPreference(rawValue: defaults.string(forKey: Keys.graphicsTier) ?? "") ?? .auto
        self.bgmMuted = defaults.bool(forKey: Keys.bgmMuted)
        self.sfxMuted = defaults.bool(forKey: Keys.sfxMuted)
        self.gamepadWeaponButton = GamepadButtonSlot(rawValue: defaults.string(forKey: Keys.gamepadWeapon) ?? "") ?? .buttonX
        self.gamepadKickButton = GamepadButtonSlot(rawValue: defaults.string(forKey: Keys.gamepadKick) ?? "") ?? .buttonA
        self.gamepadRangedButton = GamepadButtonSlot(rawValue: defaults.string(forKey: Keys.gamepadRanged) ?? "") ?? .buttonB
        self.gamepadShadowButton = GamepadButtonSlot(rawValue: defaults.string(forKey: Keys.gamepadShadow) ?? "") ?? .buttonY
        self.gamepadGuardButton = GamepadButtonSlot(rawValue: defaults.string(forKey: Keys.gamepadGuard) ?? "") ?? .leftShoulder
        self.gamepadThrowButton = GamepadButtonSlot(rawValue: defaults.string(forKey: Keys.gamepadThrow) ?? "") ?? .rightShoulder
        let hasTVBoost = defaults.object(forKey: Keys.tvProjectionBoost) != nil
        self.tvProjectionBoost = hasTVBoost ? defaults.bool(forKey: Keys.tvProjectionBoost) : true
        self.hideTouchControlsOnGamepad = defaults.bool(forKey: Keys.hideTouchOnGamepad)
        self.oneFingerMode = defaults.bool(forKey: Keys.oneFingerMode)
        self.headgearHiddenMask = defaults.integer(forKey: Keys.headgearHiddenMask)
    }

    func applyGamepadPreset(_ preset: GamepadPreset) {
        suppressPersist = true
        switch preset {
        case .standard:
            gamepadWeaponButton = .buttonX
            gamepadKickButton = .buttonA
            gamepadRangedButton = .buttonB
            gamepadShadowButton = .buttonY
            gamepadGuardButton = .leftShoulder
            gamepadThrowButton = .rightShoulder
        case .shoulderCombo:
            gamepadWeaponButton = .rightShoulder
            gamepadKickButton = .buttonA
            gamepadRangedButton = .buttonB
            gamepadShadowButton = .rightTrigger
            gamepadGuardButton = .leftShoulder
            gamepadThrowButton = .buttonY
        case .arcadeClassic:
            gamepadWeaponButton = .buttonY
            gamepadKickButton = .buttonB
            gamepadRangedButton = .buttonX
            gamepadShadowButton = .rightTrigger
            gamepadGuardButton = .leftTrigger
            gamepadThrowButton = .buttonA
        }
        suppressPersist = false
        persist()
    }

    func resetDefaults() {
        suppressPersist = true
        floatingJoystick = true
        controlStyle = .modern
        p2ControlStyle = .modern
        buttonScale = 1.0
        hudOpacity = 1.0
        hapticsEnabled = true
        graphicsTier = .auto
        bgmMuted = false
        sfxMuted = false
        gamepadWeaponButton = .buttonX
        gamepadKickButton = .buttonA
        gamepadRangedButton = .buttonB
        gamepadShadowButton = .buttonY
        gamepadGuardButton = .leftShoulder
        gamepadThrowButton = .rightShoulder
        tvProjectionBoost = true
        hideTouchControlsOnGamepad = false
        oneFingerMode = false
        headgearHiddenMask = 0
        suppressPersist = false
        persist()
        DuelPerformanceGovernor.shared.refresh()
        DuelAdaptiveBGM.shared.refreshMuteState()
    }

    func toggleControlStyle(forSeat seat: Int = 0) {
        if seat == 0 {
            controlStyle = (controlStyle == .modern ? .classic : .modern)
        } else {
            p2ControlStyle = (p2ControlStyle == .modern ? .classic : .modern)
        }
        persist()
    }

    private func persist() {
        guard !suppressPersist else { return }
        defaults.set(floatingJoystick, forKey: Keys.floatingJoystick)
        defaults.set(controlStyle.rawValue, forKey: Keys.controlStyle)
        defaults.set(p2ControlStyle.rawValue, forKey: "com.kriswu.bladerift.pref.p2ControlStyle")
        defaults.set(buttonScale, forKey: Keys.buttonScale)
        defaults.set(hudOpacity, forKey: Keys.hudOpacity)
        defaults.set(hapticsEnabled, forKey: Keys.hapticsEnabled)
        defaults.set(graphicsTier.rawValue, forKey: Keys.graphicsTier)
        defaults.set(bgmMuted, forKey: Keys.bgmMuted)
        defaults.set(sfxMuted, forKey: Keys.sfxMuted)
        defaults.set(gamepadWeaponButton.rawValue, forKey: Keys.gamepadWeapon)
        defaults.set(gamepadKickButton.rawValue, forKey: Keys.gamepadKick)
        defaults.set(gamepadRangedButton.rawValue, forKey: Keys.gamepadRanged)
        defaults.set(gamepadShadowButton.rawValue, forKey: Keys.gamepadShadow)
        defaults.set(gamepadGuardButton.rawValue, forKey: Keys.gamepadGuard)
        defaults.set(gamepadThrowButton.rawValue, forKey: Keys.gamepadThrow)
        defaults.set(tvProjectionBoost, forKey: Keys.tvProjectionBoost)
        defaults.set(hideTouchControlsOnGamepad, forKey: Keys.hideTouchOnGamepad)
        defaults.set(oneFingerMode, forKey: Keys.oneFingerMode)
        defaults.set(headgearHiddenMask, forKey: Keys.headgearHiddenMask)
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
