import UIKit
import CryptoKit

/// Touch controls reconstructed from the source FightButtons/Joystick prefabs.
/// The renderer and touch mailbox are native UIKit; this is not recovered Unity code.
@MainActor
final class DuelSourceControlsView: UIView {
    enum Action: String, CaseIterable {
        case weapon, kick, ranged, shadow

        fileprivate var sprite: String {
            switch self {
            case .weapon: return "fist"
            case .kick: return "foot"
            case .ranged: return "shuriken_button"
            case .shadow: return "shadow"
            }
        }
        fileprivate var label: String {
            switch self {
            case .weapon: return "拳击或武器攻击"
            case .kick: return "踢击"
            case .ranged: return "远程武器"
            case .shadow: return "暗影能力"
            }
        }
        fileprivate var fallback: String {
            switch self {
            case .weapon: return "拳"
            case .kick: return "踢"
            case .ranged: return "远"
            case .shadow: return "影"
            }
        }
    }

    struct ActionState: Equatable {
        var enabled: Bool = true
        var ready: Bool = true
        var description: String = ""
        /// Each fighter can announce its own equipped weapon without changing
        /// the source glyph or coupling this control to a particular moveset.
        var accessibilityLabel: String? = nil
        /// Optional hero-themed ring tint for original vector controls (unused when source sprites exist).
        var accentColor: UIColor? = nil
    }

    struct Layout {
        let scale: CGFloat
        let joystick: CGRect
        let joystickTouch: CGRect
        let actions: [Action: CGRect]
        let actionTouch: [Action: CGRect]

        static let empty = Layout(scale: 0, joystick: .zero, joystickTouch: .zero,
                                  actions: [:], actionTouch: [:])
    }

    /// Shared input representation for UIKit touch callbacks and native router tests.
    struct Pointer {
        let id: AnyHashable
        let location: CGPoint
    }

    /// Direction uses screen-independent axes: x right is +1, y up is +1.
    var onDirection: ((Int, Int) -> Void)?
    var onAction: ((Action, Bool) -> Void)?
    var onGuard: ((Bool) -> Void)?
    /// Cancellation precedes a matching release so a pending tap is discarded.
    var onActionCancelled: ((Action) -> Void)?
    /// Clears chord grace periods as well as buttons on pause/orientation/window loss.
    var onInputCancelled: (() -> Void)?
    /// Terminal renderer ownership release, distinct from temporary touch loss.
    var onShutdown: (() -> Void)?
    let peripheralInput = DuelPeripheralInput()
    private(set) var isShutdown = false
    var inputEnabled = true {
        didSet {
            if isShutdown { inputEnabled = false }
            guard inputEnabled != oldValue else { return }
            if !inputEnabled { cancelAll() }
            for action in Action.allCases { refresh(action) }
            refreshStickDirection()
        }
    }
    /// A prone opponent can extend underneath the right-hand painted buttons.
    /// Keep the original touch rectangles and accessibility active while fading
    /// only their artwork; no gameplay or hit-testing geometry is changed.
    var opponentProne = false {
        didSet {
            guard opponentProne != oldValue else { return }
            for action in Action.allCases { refresh(action) }
        }
    }
    /// Softly dims on-screen touch artwork when a physical gamepad is paired,
    /// keeping the arena uncluttered while touch hit-testing stays 100% live.
    var gamepadConnected = false {
        didSet {
            guard gamepadConnected != oldValue else { return }
            for action in Action.allCases { refresh(action) }
            refreshStickDirection()
        }
    }
    private(set) var obscuredActions: Set<Action> = []

    /// Renderer-projected conservative character bounds in this view's coordinates.
    /// Change artwork only: no touch rectangle, ownership, readiness or a11y changes.
    /// A small hysteresis band prevents flicker along a moving silhouette edge.
    func setCharacterOcclusion(_ rectangles: [CGRect], buttonFrame: (CGRect) -> CGRect = { $0 }) {
        guard !isShutdown else { return }
        var next: Set<Action> = []
        for action in Action.allCases {
            guard let localFrame = layoutSnapshot.actions[action] else { continue }
            let frame = buttonFrame(localFrame)
            guard frame.width > 0, frame.height > 0 else { continue }
            let area = frame.width * frame.height
            let threshold: CGFloat = obscuredActions.contains(action) ? 0.04 : 0.08
            for rect in rectangles {
                guard !rect.isNull, !rect.isInfinite, rect.minX.isFinite, rect.minY.isFinite,
                      rect.width.isFinite, rect.height.isFinite, rect.width > 0, rect.height > 0 else { continue }
                let overlap = frame.intersection(rect)
                if !overlap.isNull, overlap.width * overlap.height / area >= threshold {
                    next.insert(action)
                    break
                }
            }
        }
        let changed = obscuredActions.symmetricDifference(next)
        obscuredActions = next
        for action in changed { refresh(action) }
    }

    private(set) var layoutSnapshot = Layout.empty
    private(set) var sourceArtAvailable = false
    private(set) var loadedSpriteNames: Set<String> = []

    private enum Contact { case joystick, action(Action) }
    private var contacts: [AnyHashable: Contact] = [:]
    private var joystickOwner: AnyHashable?
    private var floatingJoystickOrigin: CGPoint?
    private var direction = (x: 0, y: 0)
    private var knobOffset = CGPoint.zero
    private let shadowStatus = UILabel()
    private var actionStates: [Action: ActionState] = [:]
    private var cancellingInput = false
    private var inputEpoch: UInt64 = 0
    private var buttons: [Action: DuelSourceTouchControl] = [:]
    private var accessibilityGuardHeld = false
    private let stick = DuelSourceTouchControl(type: .custom)
    private let stickBackground = UIView()
    private let stickKnob = UIImageView()
    private var arrows: [UIImageView] = []
    private var lastLayoutBounds = CGRect.zero
    private var lastSafeArea = UIEdgeInsets.zero
    private let sprites: [String: UIImage]

    /// `assetDirectory` can point at the already-verified private resource folder.
    /// Xcode's flattened resources and preserved directory layouts are both supported.
    init(assetDirectory: URL? = nil, bundle: Bundle = .main) {
        sprites = Self.loadSprites(assetDirectory: assetDirectory, bundle: bundle)
        super.init(frame: .zero)
        loadedSpriteNames = Set(sprites.keys)
        sourceArtAvailable = Self.spriteHashes.keys.allSatisfy { sprites[$0] != nil }
        configure()
    }

    /// Image injection is useful for rendering checks; it never claims source verification.
    init(images: [String: UIImage]) {
        sprites = images
        super.init(frame: .zero)
        loadedSpriteNames = Set(images.keys)
        configure()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    private func configure() {
        isMultipleTouchEnabled = true
        isOpaque = false
        backgroundColor = .clear
        stick.isMultipleTouchEnabled = true
        stick.isAccessibilityElement = true
        stick.accessibilityIdentifier = "duel.control.joystick"
        stick.accessibilityLabel = "八方向摇杆"
        stick.accessibilityHint = "站立不动或向后拉自动防御；向前移动。方向可配合武器、踢击、远程或暗影按钮出招。"
        stick.accessibilityTraits = [.allowsDirectInteraction]
        stick.accessibilityValue = "居中"
        addSubview(stick)
        stickBackground.isUserInteractionEnabled = false
        if sprites["stick_circle"] != nil {
            stickBackground.backgroundColor = UIColor.white.withAlphaComponent(0.1019607857)
        } else {
            stickBackground.backgroundColor = UIColor(white: 0.04, alpha: 0.16)
            stickBackground.layer.borderWidth = 1.1
            stickBackground.layer.borderColor = UIColor(white: 1.0, alpha: 0.34).cgColor
        }
        stick.addSubview(stickBackground)
        let origLargeArrow = sprites["stick_arrow"] == nil ? Self.makeOriginalArrowImage(large: true) : nil
        let origSmallArrow = sprites["stick_arrow_small"] == nil ? Self.makeOriginalArrowImage(large: false) : nil
        for index in 0..<8 {
            let cardinal = index.isMultiple(of: 2)
            let img = sprites[cardinal ? "stick_arrow" : "stick_arrow_small"] ?? (cardinal ? origLargeArrow : origSmallArrow)
            let arrow = UIImageView(image: img)
            arrow.isUserInteractionEnabled = false
            arrow.contentMode = .scaleToFill
            arrow.alpha = sprites["stick_arrow"] != nil ? (cardinal ? 0.65 : 0.44) : (cardinal ? 0.38 : 0.22)
            stick.addSubview(arrow)
            arrows.append(arrow)
        }
        stickKnob.image = sprites["stick_circle"] ?? Self.makeOriginalKnobImage()
        stickKnob.contentMode = .scaleToFill
        stickKnob.alpha = sprites["stick_circle"] != nil ? 0.572 : 0.54
        stick.addSubview(stickKnob)
        for action in Action.allCases {
            let button = DuelSourceTouchControl(type: .custom)
            button.isMultipleTouchEnabled = true
            button.isAccessibilityElement = true
            button.adjustsImageWhenDisabled = false
            button.accessibilityIdentifier = "duel.control.\(action.rawValue)"
            button.accessibilityLabel = action.label
            button.accessibilityHint = action == .weapon || action == .kick ? "可配合摇杆方向出招" : nil
            if let sprite = sprites[action.sprite] {
                button.setImage(sprite.withRenderingMode(.alwaysOriginal), for: .normal)
                button.imageView?.contentMode = .scaleToFill
            } else {
                // Original vector martial iconography styled with SF4 whisper-thin translucency.
                let icon = Self.makeOriginalActionImage(action)
                button.setImage(icon.withRenderingMode(.alwaysTemplate), for: .normal)
                button.tintColor = UIColor(white: 0.96, alpha: 0.90)
                button.imageView?.contentMode = .scaleAspectFit
                button.backgroundColor = UIColor(white: 0.04, alpha: 0.24)
                button.layer.borderWidth = 1.4
                button.layer.borderColor = UIColor(white: 1.0, alpha: 0.44).cgColor
                button.layer.shadowColor = UIColor.black.cgColor
                button.layer.shadowOpacity = 0.32
                button.layer.shadowRadius = 4
                button.layer.shadowOffset = CGSize(width: 0, height: 1.5)
            }
            button.activate = { [weak self] in
                self?.activateAction(action) ?? false
            }
            buttons[action] = button
            actionStates[action] = ActionState()
            addSubview(button)
            refresh(action)
        }
        shadowStatus.font = .systemFont(ofSize: 11, weight: .semibold)
        shadowStatus.textColor = .white
        shadowStatus.textAlignment = .center
        shadowStatus.adjustsFontSizeToFitWidth = true
        shadowStatus.minimumScaleFactor = 0.7
        shadowStatus.backgroundColor = UIColor.black.withAlphaComponent(0.7)
        shadowStatus.isUserInteractionEnabled = false
        shadowStatus.isAccessibilityElement = false
        shadowStatus.isHidden = true
        addSubview(shadowStatus)
        // VoiceOver retains deliberate defense without a separate on-screen
        // control. Ordinary touch uses the facing-relative Back direction.
        stick.accessibilityCustomActions = [UIAccessibilityCustomAction(
            name: "切换防御", target: self, selector: #selector(toggleAccessibilityGuard))]
        var elements: [Any] = [stick]
        elements.append(contentsOf: Action.allCases.compactMap { buttons[$0] })
        accessibilityElements = elements
    }

    /// Equipment or unimplemented actions are disabled explicitly. Readiness is a visual
    /// state; gameplay decides whether an enabled button can currently start its move.
    /// Changing readiness while a finger is down must not synthesize a release.
    func setState(_ value: ActionState, for action: Action) {
        guard state(for: action) != value else { return }
        actionStates[action] = value
        if !value.enabled { releaseAction(action) }
        refresh(action)
    }

    func state(for action: Action) -> ActionState { actionStates[action] ?? ActionState() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds != lastLayoutBounds || safeAreaInsets != lastSafeArea {
            // Orientation and safe-area changes cannot leave a finger attached to an old zone.
            cancelAll()
            setCharacterOcclusion([]) // Old coordinates are invalid after rotation.
            lastLayoutBounds = bounds
            lastSafeArea = safeAreaInsets
        }
        layoutSnapshot = Self.makeLayout(in: bounds, safeArea: safeAreaInsets)
        let s = layoutSnapshot.scale
        stick.frame = layoutSnapshot.joystick
        stickBackground.frame = stick.bounds
        stickBackground.layer.cornerRadius = stick.bounds.width / 2
        for (index, arrow) in arrows.enumerated() {
            let cardinal = index.isMultiple(of: 2)
            let point = Self.arrowCenters[index]
            arrow.transform = .identity
            arrow.bounds = CGRect(x: 0, y: 0, width: (cardinal ? 80 : 40) * s,
                                  height: (cardinal ? 50 : 20) * s)
            arrow.center = CGPoint(x: stick.bounds.midX + point.x * s,
                                   y: stick.bounds.midY - point.y * s)
            arrow.transform = CGAffineTransform(rotationAngle: CGFloat(index) * .pi / 4)
        }
        stickKnob.bounds = CGRect(x: 0, y: 0, width: 190 * s, height: 190 * s)
        stickKnob.center = CGPoint(x: stick.bounds.midX + knobOffset.x, y: stick.bounds.midY + knobOffset.y)
        for action in Action.allCases {
            guard let button = buttons[action], let frame = layoutSnapshot.actions[action] else { continue }
            button.frame = frame
            if action == .shadow {
                // Keep status beside the cluster, clear of the kick below shadow.
                shadowStatus.frame = CGRect(x: frame.minX - 126, y: frame.midY - 9, width: 120, height: 18)
            }
            button.layer.cornerRadius = frame.width / 2
            if sprites[action.sprite] != nil {
                if action == .ranged {
                    // The source missile's 210-square button contains a 134 x 140 glyph.
                    button.imageEdgeInsets = UIEdgeInsets(top: 35 * s, left: 38 * s,
                                                          bottom: 35 * s, right: 38 * s)
                }
            } else {
                let inset = frame.width * 0.22
                button.imageEdgeInsets = UIEdgeInsets(top: inset, left: inset, bottom: inset, right: inset)
            }
        }
    }

    /// Source reference canvas is 2732 x 1536. Preserve its control sizes, offsets,
    /// and bottom/edge margins inside the current device's safe drawing area.
    /// This is an explicit UIKit adaptation, not a claim to reproduce Unity's scaler.
    static func makeLayout(in bounds: CGRect, safeArea: UIEdgeInsets) -> Layout {
        let safe = bounds.inset(by: safeArea)
        guard safe.width > 0, safe.height > 0 else { return .empty }
        let s = min(safe.width / 2732, safe.height / 1536)
        let left = CGPoint(x: safe.minX + 304 * s, y: safe.maxY - 304 * s)
        let right = CGPoint(x: safe.maxX - 321 * s, y: safe.maxY - 390 * s)
        func rect(center: CGPoint, width: CGFloat, height: CGFloat) -> CGRect {
            CGRect(x: center.x - width * s / 2, y: center.y - height * s / 2,
                   width: width * s, height: height * s)
        }
        func offset(_ x: CGFloat, _ y: CGFloat) -> CGPoint {
            CGPoint(x: right.x + x * s, y: right.y - y * s)
        }
        let frames: [Action: CGRect] = [
            .weapon: rect(center: offset(100, 5), width: 205, height: 205),
            .kick: rect(center: offset(-0.1249542, -190), width: 205, height: 205),
            .ranged: rect(center: offset(0, 214.7), width: 210, height: 210),
            .shadow: rect(center: offset(-100, 5), width: 210, height: 210)
        ]
        // The original touch zones are deliberately larger than the painted glyphs.
        let zones: [Action: CGRect] = [
            .weapon: rect(center: offset(154.5, 50.75), width: 314, height: 296),
            .kick: rect(center: offset(-1.1249542, -246), width: 462, height: 288),
            .ranged: rect(center: offset(2, 249.7), width: 460, height: 277),
            .shadow: rect(center: offset(-152.75, 48.75), width: 315.5, height: 297.5)
        ]
        return Layout(scale: s, joystick: rect(center: left, width: 500, height: 500),
                      joystickTouch: rect(center: left, width: 700, height: 700),
                      actions: frames, actionTouch: zones)
    }

    /// Uses the prefab's 65-unit neutral radius and 60/30-degree cardinal/diagonal
    /// sectors. Equality at a sector boundary is assigned deterministically.
    static func quantizedDirection(offset: CGPoint, scale: CGFloat) -> (x: Int, y: Int) {
        guard scale > 0, offset.x.isFinite, offset.y.isFinite,
              hypot(offset.x, offset.y) > 65 * scale else { return (0, 0) }
        let x = offset.x, y = offset.y
        let diagonalEdge = CGFloat(0.5773502691896257) // tan(30 degrees)
        if abs(y) <= abs(x) * diagonalEdge { return (x > 0 ? 1 : -1, 0) }
        if abs(x) <= abs(y) * diagonalEdge { return (0, y > 0 ? 1 : -1) }
        return (x > 0 ? 1 : -1, y > 0 ? 1 : -1)
    }

    private func isFloatingJoystickCandidate(_ point: CGPoint) -> Bool {
        guard DuelControlPreferences.shared.floatingJoystick else { return false }
        guard bounds.width > 0, bounds.height > 0, layoutSnapshot.joystick.width > 0 else { return false }
        let inLeftHalf = point.x >= safeAreaInsets.left && point.x <= bounds.width * 0.43 &&
            point.y >= bounds.height * 0.36 && point.y <= bounds.height
        guard inLeftHalf else { return false }
        return !layoutSnapshot.actionTouch.values.contains { $0.contains(point) }
    }

    private func clampedFloatingAnchor(for point: CGPoint) -> CGPoint {
        let halfW = layoutSnapshot.joystick.width * 0.5
        let halfH = layoutSnapshot.joystick.height * 0.5
        let minX = max(safeAreaInsets.left + halfW * 0.65, halfW * 0.65)
        let maxX = max(minX, bounds.width * 0.40)
        let minY = max(bounds.height * 0.42, halfH * 0.65)
        let maxY = max(minY, bounds.height - safeAreaInsets.bottom - halfH * 0.65)
        return CGPoint(
            x: min(maxX, max(minX, point.x)),
            y: min(maxY, max(minY, point.y))
        )
    }

    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        guard inputEnabled, !isShutdown else { return false }
        return layoutSnapshot.joystickTouch.contains(point) ||
            layoutSnapshot.actionTouch.values.contains { $0.contains(point) } ||
            isFloatingJoystickCandidate(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        var initial = touches
        // UIKit can dispatch the two fingers of a chord to different children.
        // Apply the simultaneous stick direction before the first weapon press.
        if joystickOwner == nil, let stickTouch = event?.allTouches?.first(where: {
            let loc = $0.location(in: self)
            return $0.phase == .began && ($0.view === self || $0.view === stick) &&
                (layoutSnapshot.joystickTouch.contains(loc) || isFloatingJoystickCandidate(loc))
        }) {
            initial.insert(stickTouch)
        }
        beginPointers(initial.map { Pointer(id: ObjectIdentifier($0), location: $0.location(in: self)) })
    }

    func beginPointers(_ pointers: [Pointer]) {
        guard inputEnabled, !cancellingInput, !isShutdown else { return }
        let epoch = inputEpoch
        // Resolve the direction first when an action and joystick arrive in one event.
        if joystickOwner == nil,
           let pointer = pointers.first(where: {
               contacts[$0.id] == nil && layoutSnapshot.joystickTouch.contains($0.location)
           }) {
            floatingJoystickOrigin = nil
            joystickOwner = pointer.id
            contacts[pointer.id] = .joystick
            moveJoystick(to: pointer.location)
        } else if joystickOwner == nil,
                  let pointer = pointers.first(where: {
                      contacts[$0.id] == nil && isFloatingJoystickCandidate($0.location)
                  }) {
            let anchor = clampedFloatingAnchor(for: pointer.location)
            floatingJoystickOrigin = anchor
            joystickOwner = pointer.id
            contacts[pointer.id] = .joystick
            UIView.animate(withDuration: 0.08, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.stick.center = anchor
            }
            moveJoystick(to: pointer.location)
        }
        for pointer in pointers {
            guard inputEnabled, !cancellingInput, inputEpoch == epoch else { break }
            guard contacts[pointer.id] == nil else { continue }
            guard contacts[pointer.id] == nil, let action = action(at: pointer.location),
                  state(for: action).enabled else { continue }
            let wasHeld = isHeld(action)
            contacts[pointer.id] = .action(action)
            refresh(action)
            if !wasHeld { onAction?(action, true) }
        }
    }

    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        movePointers(touches.map { Pointer(id: ObjectIdentifier($0), location: $0.location(in: self)) })
    }

    func movePointers(_ pointers: [Pointer]) {
        guard inputEnabled, !cancellingInput, !isShutdown else { return }
        for pointer in pointers where pointer.id == joystickOwner {
            moveJoystick(to: pointer.location)
        }
        for pointer in pointers {
            guard let contact = contacts[pointer.id] else { continue }
            let zone: CGRect
            switch contact {
            case .joystick: continue
            case .action(let action):
                guard let frame = layoutSnapshot.actionTouch[action] else { continue }
                zone = frame
            }
            if !zone.insetBy(dx: -12, dy: -12).contains(pointer.location) {
                release(pointer.id, cancelled: true)
            }
        }
    }

    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        endPointers(touches.map { AnyHashable(ObjectIdentifier($0)) })
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        cancelPointers(touches.map { AnyHashable(ObjectIdentifier($0)) })
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        if window == nil { peripheralInput.stop(); cancelAll(); setCharacterOcclusion([]) }
        else if !isShutdown { peripheralInput.start() }
    }

    func endPointers(_ ids: [AnyHashable]) { ids.forEach { release($0, cancelled: false) } }

    func cancelPointers(_ ids: [AnyHashable]) {
        // A cancelled direction touch invalidates a pending two-finger chord.
        // Clear both sides atomically; a normal joystick release is not cancellation.
        if let owner = joystickOwner, ids.contains(owner) { cancelAll(); return }
        ids.forEach { release($0, cancelled: true) }
    }

    func cancelAll(notify: Bool = true) {
        // The consumer may clear its mailbox and call cancelAll(notify: false)
        // from the cancellation hook. Clear ownership first and avoid recursion.
        guard !cancellingInput else { return }
        cancellingInput = true
        peripheralInput.reset()
        inputEpoch &+= 1
        defer { cancellingInput = false }
        let held = Action.allCases.filter(isHeld)
        let guardWasHeld = accessibilityGuardHeld
        contacts.removeAll()
        accessibilityGuardHeld = false
        joystickOwner = nil
        let changed = direction.x != 0 || direction.y != 0
        direction = (0, 0)
        resetStickVisuals()
        for action in Action.allCases { refresh(action) }
        if notify {
            onInputCancelled?()
            held.forEach { onActionCancelled?($0) }
            if changed { onDirection?(0, 0) }
            for action in held { onAction?(action, false) }
            if guardWasHeld { onGuard?(false) }
        }
    }

    /// A replaced/dismantled control must never cancel the current view's
    /// mailbox. Disconnect consumers before dropping its physical contacts.
    func shutdown() {
        guard !isShutdown else { return }
        isShutdown = true
        peripheralInput.stop()
        let released = onShutdown; onShutdown = nil
        onDirection = nil; onAction = nil; onGuard = nil
        onActionCancelled = nil; onInputCancelled = nil
        cancelAll(notify: false)
        inputEnabled = false
        released?()
    }

    private func activateAction(_ action: Action) -> Bool {
        guard inputEnabled, !cancellingInput, !isShutdown, state(for: action).enabled, !isHeld(action),
              let frame = layoutSnapshot.actions[action], frame.width > 0, frame.height > 0 else { return false }
        let id = UUID()
        // Accessibility activation uses the same ownership and cancellation path.
        // A consumer disabling the action during Down cannot turn this into a tap.
        beginPointers([Pointer(id: id, location: CGPoint(x: frame.midX, y: frame.midY))])
        let accepted = contacts[id] != nil
        endPointers([id])
        return accepted
    }

    private func action(at point: CGPoint) -> Action? {
        // Source touch rectangles overlap. Resolve overlap by the nearest icon,
        // making a single touch own exactly one action for its entire lifetime.
        Action.allCases.filter { layoutSnapshot.actionTouch[$0]?.contains(point) == true }
            .min { first, second in
                guard let a = layoutSnapshot.actions[first], let b = layoutSnapshot.actions[second] else { return false }
                return hypot(point.x - a.midX, point.y - a.midY) < hypot(point.x - b.midX, point.y - b.midY)
            }
    }

    @objc func toggleAccessibilityGuard() -> Bool {
        guard inputEnabled, !cancellingInput, !isShutdown else { return false }
        let epoch = inputEpoch
        let next = !accessibilityGuardHeld
        accessibilityGuardHeld = next
        onGuard?(next)
        return inputEnabled && !isShutdown && inputEpoch == epoch && accessibilityGuardHeld == next
    }

    private func moveJoystick(to point: CGPoint) {
        let frame = layoutSnapshot.joystick
        let origin = floatingJoystickOrigin ?? CGPoint(x: frame.midX, y: frame.midY)
        let delta = CGPoint(x: point.x - origin.x, y: origin.y - point.y)
        let next = Self.quantizedDirection(offset: delta, scale: layoutSnapshot.scale)
        let distance = hypot(delta.x, delta.y)
        let limit = 95 * layoutSnapshot.scale
        let ratio = distance > limit && distance > 0 ? limit / distance : 1
        knobOffset = CGPoint(x: delta.x * ratio, y: -delta.y * ratio)
        stickKnob.center = CGPoint(x: stick.bounds.midX + knobOffset.x,
                                   y: stick.bounds.midY + knobOffset.y)
        if next.x != direction.x || next.y != direction.y {
            direction = next
            refreshStickDirection()
            onDirection?(next.x, next.y)
        }
    }

    private func release(_ id: AnyHashable, cancelled: Bool) {
        guard let contact = contacts.removeValue(forKey: id) else { return }
        switch contact {
        case .joystick:
            joystickOwner = nil
            let changed = direction.x != 0 || direction.y != 0
            direction = (0, 0)
            resetStickVisuals()
            if changed { onDirection?(0, 0) }
        case .action(let action):
            if !isHeld(action) {
                if cancelled { onActionCancelled?(action) }
                onAction?(action, false)
            }
            refresh(action)
        }
    }

    private func isHeld(_ action: Action) -> Bool {
        contacts.values.contains { if case .action(let value) = $0 { return value == action }; return false }
    }

    private func releaseAction(_ action: Action) {
        let ids = contacts.compactMap { id, value -> AnyHashable? in
            if case .action(let held) = value, held == action { return id }; return nil
        }
        for id in ids { contacts.removeValue(forKey: id) }
        if !ids.isEmpty {
            onActionCancelled?(action)
            onAction?(action, false)
        }
    }

    private func refresh(_ action: Action) {
        guard let button = buttons[action] else { return }
        let state = state(for: action)
        let enabled = inputEnabled && state.enabled
        button.isEnabled = enabled
        // Keep the existing prone treatment, but never multiply two fades.
        // A held overlapping button remains legible as immediate touch feedback.
        let overlapFade: CGFloat = obscuredActions.contains(action) ? (isHeld(action) ? 0.75 : 0.45) : 1
        let gamepadFade: CGFloat = gamepadConnected ? 0.38 : 1
        let artworkFade: CGFloat = (opponentProne ? 0.35 : overlapFade) * gamepadFade
        button.alpha = (enabled ? (state.ready ? 2.0 / 3.0 : 0.38) * (isHeld(action) ? 0.7843137 : 1) : 0.22) * artworkFade
        if sprites[action.sprite] == nil {
            let defaultTint = UIColor(white: 0.96, alpha: 0.56)
            let accent = state.accentColor ?? defaultTint
            let held = isHeld(action)
            let highlighted = state.ready && state.accentColor != nil
            button.layer.borderColor = (state.ready ? accent : UIColor(white: 0.85, alpha: 0.28)).cgColor
            button.layer.borderWidth = held ? 2.2 : (highlighted ? 1.8 : 1.3)
            button.tintColor = state.ready
                ? (state.accentColor ?? UIColor(white: 0.98, alpha: 0.92))
                : UIColor(white: 0.80, alpha: 0.62)
            button.backgroundColor = held
                ? accent.withAlphaComponent(0.30)
                : (highlighted ? accent.withAlphaComponent(0.18) : UIColor(white: 0.04, alpha: 0.24))
            let prefs = DuelControlPreferences.shared
            let opacityScalar = CGFloat(max(0.45, min(1.0, prefs.hudOpacity)))
            let scalePref = CGFloat(max(0.85, min(1.25, prefs.buttonScale)))
            button.alpha = (enabled ? (held ? 0.88 : (highlighted ? 0.78 : (state.ready ? 0.58 : 0.34))) : 0.22) * artworkFade * opacityScalar
            let targetScale: CGFloat = ((enabled && held) ? 0.92 : 1.0) * scalePref
            let targetTransform = CGAffineTransform(scaleX: targetScale, y: targetScale)
            if button.transform != targetTransform {
                button.transform = targetTransform
            }
        }
        if action == .shadow {
            shadowStatus.text = !inputEnabled ? "操作已暂停" : state.description
            // In SF4 vector-control mode, avoid floating a dark text box over the arena;
            // accessibilityValue below still exposes the exact readiness string to VoiceOver/XCUITest.
            shadowStatus.isHidden = !sourceArtAvailable || shadowStatus.text?.isEmpty != false
        }
        button.accessibilityTraits = enabled ? [.button] : [.button, .notEnabled]
        button.accessibilityLabel = state.accessibilityLabel ?? action.label
        button.accessibilityValue = !inputEnabled ? "操作已暂停" :
            state.description.isEmpty ? (state.enabled ? (state.ready ? "可用" : "恢复中") : "未装备") : state.description
    }

    private func resetStickVisuals() {
        let wasFloating = floatingJoystickOrigin != nil
        floatingJoystickOrigin = nil
        knobOffset = .zero
        stickKnob.center = CGPoint(x: stick.bounds.midX, y: stick.bounds.midY)
        if wasFloating && layoutSnapshot.joystick.width > 0 {
            let restingCenter = CGPoint(x: layoutSnapshot.joystick.midX, y: layoutSnapshot.joystick.midY)
            UIView.animate(withDuration: 0.14, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                self.stick.center = restingCenter
            }
        }
        refreshStickDirection()
    }

    private func refreshStickDirection() {
        let usesOriginalArrows = sprites["stick_arrow"] == nil
        let gamepadFade: CGFloat = gamepadConnected ? 0.38 : 1
        stickKnob.alpha = (sprites["stick_circle"] != nil ? 0.572 : 0.54) * gamepadFade
        for (index, arrow) in arrows.enumerated() {
            let point = Self.arrowCenters[index]
            let x = point.x == 0 ? 0 : point.x > 0 ? 1 : -1
            let y = point.y == 0 ? 0 : point.y > 0 ? 1 : -1
            let baseAlpha: CGFloat
            if direction.x == x && direction.y == y {
                baseAlpha = usesOriginalArrows ? 0.90 : 1.0
            } else if usesOriginalArrows {
                baseAlpha = index.isMultiple(of: 2) ? 0.38 : 0.22
            } else {
                baseAlpha = index.isMultiple(of: 2) ? 0.572 : 0.403
            }
            arrow.alpha = baseAlpha * gamepadFade
        }
        let horizontal = direction.x < 0 ? "左" : direction.x > 0 ? "右" : ""
        let vertical = direction.y < 0 ? "下" : direction.y > 0 ? "上" : ""
        stick.isEnabled = inputEnabled
        stick.accessibilityTraits = inputEnabled ? [.allowsDirectInteraction] : [.allowsDirectInteraction, .notEnabled]
        stick.accessibilityValue = !inputEnabled ? "操作已暂停" :
            horizontal.isEmpty && vertical.isEmpty ? "居中" : horizontal + vertical
    }

    private static let arrowCenters: [CGPoint] = [
        CGPoint(x: 0, y: 180), CGPoint(x: 120, y: 120), CGPoint(x: 180, y: 0), CGPoint(x: 120, y: -120),
        CGPoint(x: 0, y: -180), CGPoint(x: -120, y: -120), CGPoint(x: -180, y: 0), CGPoint(x: -120, y: 120)
    ]

    /// Original CoreGraphics vector chevron for the 8-way joystick (zero third-party sprites).
    private static func makeOriginalArrowImage(large: Bool) -> UIImage {
        let size = CGSize(width: large ? 48 : 28, height: large ? 30 : 18)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let w = size.width, h = size.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.5, y: h * 0.14))
            path.addLine(to: CGPoint(x: w * 0.88, y: h * 0.84))
            path.addLine(to: CGPoint(x: w * 0.5, y: h * 0.62))
            path.addLine(to: CGPoint(x: w * 0.12, y: h * 0.84))
            path.close()
            UIColor(white: 0.96, alpha: 0.92).setFill()
            path.fill()
        }
    }

    /// Original CoreGraphics translucent frosted-glass joystick thumb knob.
    private static func makeOriginalKnobImage() -> UIImage {
        let size = CGSize(width: 96, height: 96)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 6, dy: 6)
            UIColor(white: 0.96, alpha: 0.18).setFill()
            UIBezierPath(ovalIn: rect).fill()
            let ring = UIBezierPath(ovalIn: rect)
            ring.lineWidth = 2.6
            UIColor(white: 1.0, alpha: 0.72).setStroke()
            ring.stroke()
            let inner = UIBezierPath(ovalIn: rect.insetBy(dx: 18, dy: 18))
            inner.lineWidth = 1.4
            UIColor(white: 1.0, alpha: 0.36).setStroke()
            inner.stroke()
        }
    }

    /// Original CoreGraphics martial vector icons for the 4 diamond combat buttons.
    private static func makeOriginalActionImage(_ action: Action) -> UIImage {
        let size = CGSize(width: 96, height: 96)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            UIColor.white.setFill()
            UIColor.white.setStroke()
            switch action {
            case .weapon:
                // Slanted katana / broadblade silhouette
                let blade = UIBezierPath()
                blade.move(to: CGPoint(x: 24, y: 74))
                blade.addLine(to: CGPoint(x: 34, y: 64))
                blade.addLine(to: CGPoint(x: 78, y: 14))
                blade.addLine(to: CGPoint(x: 82, y: 24))
                blade.addLine(to: CGPoint(x: 42, y: 70))
                blade.close()
                blade.fill()
                // Crossguard
                let guardBar = UIBezierPath()
                guardBar.move(to: CGPoint(x: 24, y: 54))
                guardBar.addLine(to: CGPoint(x: 46, y: 76))
                guardBar.lineWidth = 6
                guardBar.stroke()
                // Hilt
                let hilt = UIBezierPath()
                hilt.move(to: CGPoint(x: 31, y: 67))
                hilt.addLine(to: CGPoint(x: 16, y: 82))
                hilt.lineWidth = 7
                hilt.stroke()
            case .kick:
                // Dynamic martial high-kick silhouette + motion arc
                let arc = UIBezierPath(arcCenter: CGPoint(x: 46, y: 52), radius: 34,
                                       startAngle: -.pi * 0.85, endAngle: -.pi * 0.10, clockwise: true)
                arc.lineWidth = 4
                arc.stroke()
                let leg = UIBezierPath()
                leg.move(to: CGPoint(x: 22, y: 76))
                leg.addLine(to: CGPoint(x: 44, y: 50))
                leg.addLine(to: CGPoint(x: 76, y: 34))
                leg.lineWidth = 10
                leg.stroke()
                let foot = UIBezierPath()
                foot.move(to: CGPoint(x: 72, y: 36))
                foot.addLine(to: CGPoint(x: 84, y: 46))
                foot.lineWidth = 9
                foot.stroke()
            case .ranged:
                // Four-point martial throwing crest / tactical star
                let star = UIBezierPath()
                let c = CGPoint(x: 48, y: 48)
                for i in 0..<4 {
                    let a = CGFloat(i) * .pi / 2
                    let tip = CGPoint(x: c.x + cos(a) * 34, y: c.y + sin(a) * 34)
                    let mid = CGPoint(x: c.x + cos(a + .pi / 4) * 12, y: c.y + sin(a + .pi / 4) * 12)
                    if i == 0 { star.move(to: tip) } else { star.addLine(to: tip) }
                    star.addLine(to: mid)
                }
                star.close()
                star.fill()
                let hole = UIBezierPath(ovalIn: CGRect(x: 41, y: 41, width: 14, height: 14))
                cg.setBlendMode(.clear)
                hole.fill()
                cg.setBlendMode(.normal)
            case .shadow:
                // Radiant twin-flame / shadow energy crest
                let flame = UIBezierPath()
                flame.move(to: CGPoint(x: 48, y: 12))
                flame.addCurve(to: CGPoint(x: 74, y: 58), controlPoint1: CGPoint(x: 68, y: 28), controlPoint2: CGPoint(x: 78, y: 44))
                flame.addCurve(to: CGPoint(x: 48, y: 84), controlPoint1: CGPoint(x: 70, y: 74), controlPoint2: CGPoint(x: 60, y: 84))
                flame.addCurve(to: CGPoint(x: 22, y: 58), controlPoint1: CGPoint(x: 36, y: 84), controlPoint2: CGPoint(x: 26, y: 74))
                flame.addCurve(to: CGPoint(x: 48, y: 12), controlPoint1: CGPoint(x: 18, y: 44), controlPoint2: CGPoint(x: 28, y: 28))
                flame.close()
                flame.fill()
                let core = UIBezierPath()
                core.move(to: CGPoint(x: 48, y: 38))
                core.addCurve(to: CGPoint(x: 59, y: 60), controlPoint1: CGPoint(x: 58, y: 46), controlPoint2: CGPoint(x: 62, y: 54))
                core.addCurve(to: CGPoint(x: 48, y: 73), controlPoint1: CGPoint(x: 56, y: 68), controlPoint2: CGPoint(x: 52, y: 73))
                core.addCurve(to: CGPoint(x: 37, y: 60), controlPoint1: CGPoint(x: 44, y: 73), controlPoint2: CGPoint(x: 40, y: 68))
                core.addCurve(to: CGPoint(x: 48, y: 38), controlPoint1: CGPoint(x: 34, y: 54), controlPoint2: CGPoint(x: 38, y: 46))
                core.close()
                cg.setBlendMode(.clear)
                core.fill()
                cg.setBlendMode(.normal)
            }
        }
    }

    /// PNG hashes are for the exact exported source sprites, not screenshots or redraws.
    private static let spriteHashes: [String: String] = [
        "fist": "be9260fe6a6568d574a52cea91b9566157d4bdb4e2910ce56b7f6aed77df08cf",
        "foot": "1629dedbbec4232ff5c1fe9d0a9274a2833620b98b5a299d3df8b1cf3ca06fba",
        "shadow": "288bccb032861cf27f368cbbe4acccc5d37c47de318c95cb067f983d67ff3895",
        "shuriken_button": "da3341281cebced8f61046f16f16901fd919341d281cdb888408488044b44750",
        "stick_arrow": "3e051a2543f650372768738aef21264fac0e1dd4567293c948d696a6c0d7888b",
        "stick_arrow_small": "b2ee0fdc016545f81f40c016774fa4923a9e0aabb16203c572f385b6b0fcb5a0",
        "stick_circle": "afdeff42db49b8526a67f4264cce7e19380aff839e15317c62e9ccaed936e8d8"
    ]

    private static func loadSprites(assetDirectory: URL?, bundle: Bundle) -> [String: UIImage] {
        var images: [String: UIImage] = [:]
        for (name, expected) in spriteHashes {
            let prefixed = "SF3UI_\(name)"
            var candidates: [URL] = []
            if let directory = assetDirectory {
                // An explicit resource directory is authoritative. A corrupt file must
                // not pass by falling back to a second bundle copy of the same sprite.
                candidates.append(directory.appendingPathComponent("\(prefixed).png"))
                candidates.append(directory.appendingPathComponent("\(name).png"))
            } else {
                if let url = bundle.url(forResource: prefixed, withExtension: "png") { candidates.append(url) }
                if let resource = bundle.resourceURL {
                    candidates.append(resource.appendingPathComponent("FighterPrivate/\(prefixed).png"))
                    candidates.append(resource.appendingPathComponent("FighterPrivate/Controls/\(prefixed).png"))
                    candidates.append(resource.appendingPathComponent("FighterPrivate/Controls/\(name).png"))
                }
            }
            for url in candidates {
                guard FileManager.default.fileExists(atPath: url.path) else { continue }
                guard let values = try? url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey]),
                      values.isRegularFile == true, let size = values.fileSize, size > 0, size <= 131_072,
                      let data = try? Data(contentsOf: url), data.count == size,
                      SHA256.hash(data: data).map({ String(format: "%02x", $0) }).joined() == expected,
                      let image = UIImage(data: data) else { break }
                images[name] = image
                break
            }
        }
        return images
    }
}

@MainActor
private final class DuelSourceTouchControl: UIButton {
    var activate: (() -> Bool)?
    override func accessibilityActivate() -> Bool { activate?() ?? false }

    // Hit testing and accessibility both identify the painted control. Its
    // parent handles the physical fingers, including holds, drags and chords.
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        superview?.touchesBegan(touches, with: event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        superview?.touchesMoved(touches, with: event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) {
        superview?.touchesEnded(touches, with: event)
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) {
        superview?.touchesCancelled(touches, with: event)
    }
}

