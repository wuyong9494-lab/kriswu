import GameController
import UIKit

/// iOS performs pairing. No private Bluetooth protocol or speculative Hitbox
/// compatibility: this accepts only the profiles GameController actually exposes.
@MainActor
final class DuelPeripheralInput { 
    struct ExtendedGamepadExtras: Equatable, Sendable {
        var seatIndex: Int = 0
        var isGamepadDevice: Bool = false
        var assistHeld: Bool = false
        var impactHeld: Bool = false
        var modernSpecialHeld: Bool = false
    }

    private var extrasBySource: [String: ExtendedGamepadExtras] = [:]
    private var orderedGamepadKeys: [String] = []
    var twoPlayerCouchMode: Bool = false

    func extras(for source: String) -> ExtendedGamepadExtras {
        extrasBySource[source] ?? ExtendedGamepadExtras()
    }

    enum GamepadGlyphFamily: Equatable, Sendable {
        case none
        case playStation
        case xbox
        case mfi

        @MainActor
        var quickHintLine: String {
            let modern = DuelControlPreferences.shared.controlStyle == .modern
            switch self {
            case .none: return ""
            case .playStation:
                return modern
                    ? "手柄(现代) · □斩 △影 ○暗器 ✕踢 L1防/识破 R1一键必杀 L2连段辅助 R2破势"
                    : "手柄(经典) · □斩 △影 ○暗器 ✕踢 L1防/识破 R1投技 L2+R2破势"
            case .xbox:
                return modern
                    ? "手柄(现代) · X斩 Y影 B暗器 A踢 LB防/识破 RB一键必杀 LT连段辅助 RT破势"
                    : "手柄(经典) · X斩 Y影 B暗器 A踢 LB防/识破 RB投技 LT+RT破势"
            case .mfi:
                return modern
                    ? "MFi(现代) · X斩 Y影 B暗器 A踢 L1防/识破 R1必杀 L2辅助 R2破势"
                    : "MFi(经典) · X斩 Y影 B暗器 A踢 L1防/识破 R1投技"
            }
        }
    }

    static var activeGamepadGlyphFamily: GamepadGlyphFamily {
        guard let pad = GCController.controllers().first(where: { $0.extendedGamepad != nil }) else {
            return .none
        }
        let desc = ((pad.vendorName ?? "") + " " + pad.productCategory).lowercased()
        if desc.contains("dualshock") || desc.contains("dualsense") || desc.contains("playstation") || desc.contains("sony") {
            return .playStation
        }
        if desc.contains("xbox") || desc.contains("microsoft") || desc.contains("backbone") {
            return .xbox
        }
        return .mfi
    }

    var connectedGamepadCount: Int {
        GCController.controllers().filter { $0.extendedGamepad != nil }.count
    }

    func assignControllerPlayerIndices() {
        let pads = GCController.controllers().filter { $0.extendedGamepad != nil }
        var keys: [String] = []
        for (idx, pad) in pads.enumerated() {
            let k = id(pad)
            keys.append(k)
            if idx == 0 { pad.playerIndex = .index1 }
            else if idx == 1 { pad.playerIndex = .index2 }
            else if idx == 2 { pad.playerIndex = .index3 }
            else { pad.playerIndex = .index4 }
        }
        orderedGamepadKeys = keys
    }

    func resolvedSeat(for source: String) -> Int {
        guard twoPlayerCouchMode else { return 0 }
        if source == "touch" || source == "keyboard" { return 0 }
        let pads = orderedGamepadKeys
        if pads.count >= 2 {
            if let idx = pads.firstIndex(of: source) { return min(1, idx) }
            return 0
        } else if pads.count == 1 {
            // 单台手机连接 1 个手柄开同屏双人时：触屏归 P1，手柄归 P2！连 2 个手柄时：手柄1 归 P1，手柄2 归 P2！
            return pads.first == source ? 1 : 0
        }
        return 0
    }
    typealias State = DuelPhysicalInput.State
    var onState: ((String, State, Bool) -> Void)?
    var onPausePressed: (() -> Void)?
    var onQuickThrow: (() -> Void)?
    var onControllersChanged: (([String]) -> Void)?
    var canAccept: (() -> Bool)?
    var connectedControllerNames: [String] {
        pads.values
            .filter { $0.extendedGamepad != nil }
            .map { $0.vendorName ?? "游戏手柄" }
            .sorted()
    }
    private var observers: [NSObjectProtocol] = []
    private var pads: [ObjectIdentifier: GCController] = [:]
    private var keyboard: GCKeyboard?
    private var blocked = Set<String>()
    private var menuHeld = Set<String>()
    private var throwHeld = Set<String>()
    private static var owners: [ObjectIdentifier: UUID] = [:]
    private let ownerID = UUID()
    private var running = false
    private var active = true
    private let discoverControllers: () -> [GCController]
    private let discoverKeyboard: () -> GCKeyboard?
    private let applicationIsActive: () -> Bool
    private let center: NotificationCenter

    init(controllers: @escaping () -> [GCController] = { GCController.controllers() },
         keyboard: @escaping () -> GCKeyboard? = { GCKeyboard.coalesced },
         center: NotificationCenter = .default,
         applicationIsActive: @escaping () -> Bool = { UIApplication.shared.applicationState == .active }) {
        discoverControllers = controllers; discoverKeyboard = keyboard
        self.applicationIsActive = applicationIsActive; self.center = center
    }

    func start() {
        guard !running else { return }
        running = true
        active = applicationIsActive()
        for name in [Notification.Name.GCControllerDidConnect, .GCControllerDidDisconnect,
                     .GCKeyboardDidConnect, .GCKeyboardDidDisconnect] {
            observers.append(center.addObserver(forName: name, object: nil, queue: .main) { [weak self] _ in
                // NotificationCenter explicitly delivers on the main queue.
                // Keep cancellation synchronous; an unstructured Task could
                // arrive after a new press or a replacement control owner.
                MainActor.assumeIsolated {
                    guard let self, self.running else { return }
                    self.refreshDevices()
                }
            })
        }
        observers.append(center.addObserver(forName: UIApplication.willResignActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                self.active = false; self.reset()
            }
        })
        observers.append(center.addObserver(forName: UIApplication.didBecomeActiveNotification,
                                            object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated {
                guard let self, self.running else { return }
                self.active = true; self.refreshDevices()
            }
        })
        refreshDevices()
    }
    func stop() {
        guard running else { return }
        running = false
        reset()
        observers.forEach { center.removeObserver($0) }; observers.removeAll()
        for pad in pads.values { release(pad) }
        if let keyboard { release(keyboard) }
        pads.removeAll(); keyboard = nil; blocked.removeAll(); menuHeld.removeAll(); throwHeld.removeAll()
        onControllersChanged?([])
    }
    /// Re-arm only after all physical controls return to neutral. A held button
    /// across resume/reconnect must not fire or stick automatically.
    func reset() {
        for pad in pads.values where Self.owners[ObjectIdentifier(pad)] == ownerID {
            let key = id(pad); blocked.insert(key); onState?(key, .neutral, true)
        }
        if let keyboard, Self.owners[ObjectIdentifier(keyboard)] == ownerID {
            blocked.insert("keyboard"); onState?("keyboard", .neutral, true)
        }
        refreshReadiness()
        extrasBySource.removeAll()
    }
    private func release(_ device: GCDevice) {
        let key = ObjectIdentifier(device)
        guard Self.owners[key] == ownerID else { return }
        Self.owners.removeValue(forKey: key)
        if let pad = device as? GCController {
            pad.extendedGamepad?.valueChangedHandler = nil
            pad.microGamepad?.valueChangedHandler = nil
        }
        if let keyboard = device as? GCKeyboard { keyboard.keyboardInput?.keyChangedHandler = nil }
    }
    /// Called after UIKit readiness/layout transitions as well as foreground.
    /// Neutral samples re-arm; held samples remain blocked.
    func refreshReadiness() {
        guard running else { return }
        for pad in pads.values { sample(pad) }
        sampleKeyboard()
    }
    private func id(_ pad: GCController) -> String { "pad:\(ObjectIdentifier(pad))" }
    func refreshDevices() {
        guard running else { return }
        let connected = discoverControllers().filter { $0.extendedGamepad != nil || $0.microGamepad != nil }
        let live = Set(connected.map { ObjectIdentifier($0) })
        for (key, pad) in Array(pads) where !live.contains(key) {
            if Self.owners[key] == ownerID { onState?(id(pad), .neutral, true) }
            release(pad)
            blocked.remove(id(pad)); menuHeld.remove(id(pad)); throwHeld.remove(id(pad)); pads.removeValue(forKey: key)
        }
        for pad in connected where pads[ObjectIdentifier(pad)] == nil {
            pads[ObjectIdentifier(pad)] = pad
            Self.owners[ObjectIdentifier(pad)] = ownerID
            onState?(id(pad), .neutral, true)
            pad.handlerQueue = .main
            blocked.insert(id(pad))
            if let ext = pad.extendedGamepad {
                ext.valueChangedHandler = { [weak self, weak pad] _, _ in
                    guard let self, let pad, self.pads[ObjectIdentifier(pad)] === pad, Self.owners[ObjectIdentifier(pad)] == self.ownerID else { return }
                    self.sample(pad)
                }
            } else if let micro = pad.microGamepad {
                micro.allowsRotation = true
                micro.valueChangedHandler = { [weak self, weak pad] _, _ in
                    guard let self, let pad, self.pads[ObjectIdentifier(pad)] === pad, Self.owners[ObjectIdentifier(pad)] == self.ownerID else { return }
                    self.sample(pad)
                }
            }
            sample(pad)
        }
        let next = discoverKeyboard()
        if keyboard !== next {
            if let keyboard, Self.owners[ObjectIdentifier(keyboard)] == ownerID {
                onState?("keyboard", .neutral, true)
                release(keyboard)
            }
            keyboard = next; blocked.insert("keyboard"); menuHeld.remove("keyboard"); throwHeld.remove("keyboard")
            if let next {
                Self.owners[ObjectIdentifier(next)] = ownerID
                onState?("keyboard", .neutral, true)
            }
            next?.handlerQueue = .main
            next?.keyboardInput?.keyChangedHandler = { [weak self] _, _, _, _ in self?.sampleKeyboard() }
            sampleKeyboard()
        }
        assignControllerPlayerIndices()
        onControllersChanged?(connectedControllerNames)
        refreshReadiness()
    }
    private func emit(_ state: State, key: String) {
        guard running else { return }
        guard active, canAccept?() == true else {
            if state == .neutral { blocked.remove(key) } else { blocked.insert(key) }
            onState?(key, .neutral, true); return
        }
        if blocked.contains(key) {
            if state == .neutral { blocked.remove(key) }
            return
        }
        onState?(key, state, false)
    }
    private func handleMenuButton(pressed: Bool, key: String) {
        guard running, active else {
            if !pressed { menuHeld.remove(key) }
            return
        }
        if pressed {
            if menuHeld.insert(key).inserted {
                onPausePressed?()
            }
        } else {
            menuHeld.remove(key)
        }
    }
    private func isPressed(_ slot: DuelControlPreferences.GamepadButtonSlot, on p: GCExtendedGamepad) -> Bool {
        switch slot {
        case .buttonX: return p.buttonX.isPressed
        case .buttonY: return p.buttonY.isPressed
        case .buttonA: return p.buttonA.isPressed
        case .buttonB: return p.buttonB.isPressed
        case .leftShoulder: return p.leftShoulder.isPressed
        case .rightShoulder: return p.rightShoulder.isPressed
        case .leftTrigger: return p.leftTrigger.value > 0.22
        case .rightTrigger: return p.rightTrigger.value > 0.22
        }
    }
    private func sample(_ pad: GCController) {
        guard Self.owners[ObjectIdentifier(pad)] == ownerID else { return }
        let key = id(pad)
        if let p = pad.extendedGamepad {
            handleMenuButton(pressed: p.buttonMenu.isPressed, key: key)
            let prefs = DuelControlPreferences.shared
  let x: Int; let y: Int; if abs(p.dpad.xAxis.value) > 0.35 || abs(p.dpad.yAxis.value) > 0.35 {
                  x = p.dpad.xAxis.value > 0.35 ? 1 : (p.dpad.xAxis.value < -0.35 ? -1 : 0)
y = p.dpad.yAxis.value > 0.35 ? 1 : (p.dpad.yAxis.value < -0.35 ? -1 : 0)
} else {
let lx = Double(p.leftThumbstick.xAxis.value)
let ly = Double(p.leftThumbstick.yAxis.value)
let mag = hypot(lx, ly)
if mag >= 0.26 {
let nx = lx / mag
let ny = ly / mag
x = nx > 0.3827 ? 1 : (nx < -0.3827 ? -1 : 0)
y = ny > 0.3827 ? 1 : (ny < -0.3827 ? -1 : 0)
} else {
x = 0
y = 0
}
  }
            let seat = resolvedSeat(for: key)
            let style = seat == 0 ? prefs.controlStyle : prefs.p2ControlStyle
            var actions = Set<DuelWeaponInput.Action>()
            let guardPressed: Bool
            let assistHeld: Bool
            let impactHeld: Bool
            let modernSpecialHeld: Bool
            if style == .modern {
                if p.buttonX.isPressed { actions.insert(.weapon) }
                if p.buttonA.isPressed { actions.insert(.kick) }
                if p.buttonB.isPressed { actions.insert(.ranged) }
                if p.buttonY.isPressed { actions.insert(.shadow) }
                guardPressed = p.leftShoulder.isPressed
                assistHeld = p.leftTrigger.value > 0.22
                modernSpecialHeld = p.rightShoulder.isPressed
                impactHeld = p.rightTrigger.value > 0.22
            } else {
                if isPressed(prefs.gamepadWeaponButton, on: p) { actions.insert(.weapon) }
                if isPressed(prefs.gamepadKickButton, on: p) { actions.insert(.kick) }
                if isPressed(prefs.gamepadRangedButton, on: p) { actions.insert(.ranged) }
                if isPressed(prefs.gamepadShadowButton, on: p) { actions.insert(.shadow) }
                guardPressed = isPressed(prefs.gamepadGuardButton, on: p) ||
                    (prefs.gamepadGuardButton == .leftShoulder && p.leftTrigger.value > 0.22)
                assistHeld = false
                impactHeld = (p.leftTrigger.value > 0.22 && p.rightTrigger.value > 0.22)
                modernSpecialHeld = false
            }
            let throwPressed: Bool = (style == .modern)
                ? (p.buttonX.isPressed && p.buttonA.isPressed)
                : isPressed(prefs.gamepadThrowButton, on: p)
            if throwPressed {
                if running, active, canAccept?() == true, !blocked.contains(key), throwHeld.insert(key).inserted {
                    onQuickThrow?()
                }
            } else {
                throwHeld.remove(key)
            }
      extrasBySource[key] = ExtendedGamepadExtras(seatIndex: seat, isGamepadDevice: true, assistHeld: assistHeld, impactHeld: impactHeld, modernSpecialHeld: modernSpecialHeld)
            emit(State(x: x, y: y, actions: actions, guardHeld: guardPressed), key: key)
        } else if let m = pad.microGamepad {
            handleMenuButton(pressed: m.buttonMenu.isPressed, key: key)
            let dx = DuelPhysicalInput.digitalAxis(m.dpad.xAxis.value)
            let dy = DuelPhysicalInput.digitalAxis(m.dpad.yAxis.value)
            var actions = Set<DuelWeaponInput.Action>()
            if m.buttonA.isPressed { actions.insert(.weapon) }
            if m.buttonX.isPressed { actions.insert(.kick) }
            emit(State(x: dx, y: dy, actions: actions, guardHeld: false), key: key)
        }
    }
    private func sampleKeyboard() {
        guard let keyboard, Self.owners[ObjectIdentifier(keyboard)] == ownerID, let input = keyboard.keyboardInput else { return }
        func pressed(_ codes: [GCKeyCode]) -> Bool {
            codes.contains { input.button(forKeyCode: $0)?.isPressed == true }
        }
        handleMenuButton(pressed: pressed([.escape, .keyP]), key: "keyboard")
        var actions = Set<DuelWeaponInput.Action>()
        if pressed([.keyJ]) { actions.insert(.weapon) }
        if pressed([.keyK]) { actions.insert(.kick) }
        if pressed([.keyL, .keyU]) { actions.insert(.ranged) }
        if pressed([.keyI, .keyO]) { actions.insert(.shadow) }
        emit(State(x: (pressed([.keyD, .rightArrow]) ? 1 : 0) - (pressed([.keyA, .leftArrow]) ? 1 : 0),
                   y: (pressed([.keyW, .upArrow, .spacebar]) ? 1 : 0) - (pressed([.keyS, .downArrow]) ? 1 : 0),
                   actions: actions, guardHeld: pressed([.leftShift, .rightShift])), key: "keyboard")
    }
}
