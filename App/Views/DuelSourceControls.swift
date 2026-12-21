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
        /// Live 0...1 charge/cooldown fill ratio rendered as a sleek circular arc around skill buttons.
        var progress: CGFloat = 1.0
        /// Optional crisp 2–3 character label tucked inside the bottom rim of original vector buttons.
        var badgeText: String? = nil
        /// True when a hero's Phase-2 Ultimate is charged and ready — transforms the `.shadow` medallion in-place with a pulsing aura.
        var ultimateReady: Bool = false
        /// Hero-themed blazing accent color for the Phase-2 Ultimate aura & outer ring.
        var ultimateAccent: UIColor? = nil
    }

    struct Layout {
        let scale: CGFloat
        let joystick: CGRect
        let joystickTouch: CGRect
        let actions: [Action: CGRect]
        let actionTouch: [Action: CGRect]
        let deflect: CGRect
        let deflectTouch: CGRect
        let impact: CGRect
        let impactTouch: CGRect
        let stance: CGRect
        let stanceTouch: CGRect

        static let empty = Layout(scale: 0, joystick: .zero, joystickTouch: .zero,
                                  actions: [:], actionTouch: [:],
                                  deflect: .zero, deflectTouch: .zero,
                                  impact: .zero, impactTouch: .zero,
                                  stance: .zero, stanceTouch: .zero)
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
    var onImpact: (() -> Void)?
    var onStanceMorph: (() -> Void)?
    /// Cancellation precedes a matching release so a pending tap is discarded.
    var onActionCancelled: ((Action) -> Void)?
    /// Clears chord grace periods as well as buttons on pause/orientation/window loss.
    var onInputCancelled: (() -> Void)?
    /// Terminal renderer ownership release, distinct from temporary touch loss.
    var onShutdown: (() -> Void)?
    let peripheralInput = DuelPeripheralInput()
    private(set) var isShutdown = false
    // Match-local. Only unclaimed space outside the regular input zones is eligible.
    var courtShadowAssist = false {
        didSet {
            if oldValue != courtShadowAssist { refreshTsushimaTacticalButtons() }
        }
    }
    var inputEnabled = true {
        didSet {
            if isShutdown { inputEnabled = false }
            guard inputEnabled != oldValue else { return }
            if !inputEnabled { cancelAll() }
            for action in Action.allCases { refresh(action) }
            refreshTsushimaTacticalButtons()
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
            refreshTsushimaTacticalButtons()
        }
    }
    /// Softly dims on-screen touch artwork when a physical gamepad is paired,
    /// keeping the arena uncluttered while touch hit-testing stays 100% live.
    var gamepadConnected = false {
        didSet {
            guard gamepadConnected != oldValue else { return }
            if !gamepadConnected { lastInputWasTouch = true }
            for action in Action.allCases { refresh(action) }
            refreshTsushimaTacticalButtons()
            refreshStickDirection()
        }
    }

    /// Marks physical controller/keyboard activity so the optional "hide touch controls on gamepad"
    /// preference fades virtual controls out until the player touches the screen again.
    func notePeripheralInputUsed() {
        guard lastInputWasTouch else { return }
        lastInputWasTouch = false
        for action in Action.allCases { refresh(action) }
        refreshTsushimaTacticalButtons()
        refreshStickDirection()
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
    let showsTsushimaSeals: Bool
    private(set) var loadedSpriteNames: Set<String> = []

    private enum Contact: Equatable { case joystick, action(Action, shortcut: Bool = false), deflect, impact, stance }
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
    private var buttonBackdrops: [Action: UIImageView] = [:]
    private var progressTrackLayers: [Action: CAShapeLayer] = [:]
    private var progressFillLayers: [Action: CAShapeLayer] = [:]
    private var ultimateAuraLayers: [Action: CAShapeLayer] = [:]
    private var ultimateOuterRings: [Action: CAShapeLayer] = [:]
    private var badgeLabels: [Action: UILabel] = [:]
    // Ghost of Tsushima right-thumb Deflect/Guard medallion + ergonomic Impact & Stance Morph seals
    private let deflectButton = DuelSourceTouchControl(type: .custom)
    private let deflectBackdrop = UIImageView()
    private let deflectTitleLabel = UILabel()
    private let deflectSubLabel = UILabel()
    private let impactButton = DuelSourceTouchControl(type: .custom)
    private let impactBackdrop = UIImageView()
    private let impactTitleLabel = UILabel()
    private let stanceButton = DuelSourceTouchControl(type: .custom)
    private let stanceBackdrop = UIImageView()
    private let stanceTitleLabel = UILabel()
    private var accessibilityGuardHeld = false
    private let stick = DuelSourceTouchControl(type: .custom)
    private let stickBackground = UIImageView()
    private let stickSectorLayer = CAShapeLayer()
    private let stickKnob = UIImageView()
    private var arrows: [UIImageView] = []
    private var lastInputWasTouch = true
    private var lastLayoutBounds = CGRect.zero
    private var lastSafeArea = UIEdgeInsets.zero
    private let sprites: [String: UIImage]
    private let prefObserver = DuelControlPrefObserver()

    /// `assetDirectory` can point at the already-verified private resource folder.
    /// Xcode's flattened resources and preserved directory layouts are both supported.
    init(assetDirectory: URL? = nil, bundle: Bundle = .main, showsTsushimaSeals: Bool = false) {
        self.showsTsushimaSeals = showsTsushimaSeals
        sprites = Self.loadSprites(assetDirectory: assetDirectory, bundle: bundle)
        super.init(frame: .zero)
        loadedSpriteNames = Set(sprites.keys)
        sourceArtAvailable = Self.spriteHashes.keys.allSatisfy { sprites[$0] != nil }
        configure()
    }

    /// Image injection is useful for rendering checks; it never claims source verification.
    init(images: [String: UIImage], showsTsushimaSeals: Bool = false) {
        self.showsTsushimaSeals = showsTsushimaSeals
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
        stickBackground.contentMode = .scaleToFill
        if sprites["stick_circle"] != nil {
            stickBackground.backgroundColor = UIColor.white.withAlphaComponent(0.1019607857)
        } else {
            stickBackground.backgroundColor = .clear
            stickBackground.image = Self.makeOriginalJoystickBaseImage()
        }
        stickSectorLayer.fillColor = UIColor(red: 0.96, green: 0.80, blue: 0.40, alpha: 0.28).cgColor
        stickSectorLayer.strokeColor = UIColor(red: 1.0, green: 0.88, blue: 0.56, alpha: 0.55).cgColor
        stickSectorLayer.lineWidth = 1.2
        stickSectorLayer.isHidden = true
        stickBackground.layer.addSublayer(stickSectorLayer)
        stick.addSubview(stickBackground)
        let origLargeArrow = sprites["stick_arrow"] == nil ? Self.makeOriginalArrowImage(large: true) : nil
        let origSmallArrow = sprites["stick_arrow_small"] == nil ? Self.makeOriginalArrowImage(large: false) : nil
        for index in 0..<8 {
            let cardinal = index.isMultiple(of: 2)
            let img = sprites[cardinal ? "stick_arrow" : "stick_arrow_small"] ?? (cardinal ? origLargeArrow : origSmallArrow)
            let arrow = UIImageView(image: img)
            arrow.isUserInteractionEnabled = false
            arrow.contentMode = .scaleToFill
            arrow.alpha = sprites["stick_arrow"] != nil ? (cardinal ? 0.65 : 0.44) : (cardinal ? 0.48 : 0.28)
            stick.addSubview(arrow)
            arrows.append(arrow)
        }
        stickKnob.image = sprites["stick_circle"] ?? Self.makeOriginalKnobImage()
        stickKnob.contentMode = .scaleToFill
        stickKnob.alpha = sprites["stick_circle"] != nil ? 0.572 : 0.86
        stick.addSubview(stickKnob)
        let sharedMedallionBackdrop = Self.makeOriginalMedallionBackdropImage()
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
                // Forged-obsidian & brushed-gold martial medallion inset inside button bounds so
                // adjacent diamond medallions stay cleanly separated even at 1.25x user scale!
                let backdrop = UIImageView(image: sharedMedallionBackdrop)
                backdrop.isUserInteractionEnabled = false
                backdrop.contentMode = .scaleToFill
                backdrop.layer.borderWidth = 1.45
                backdrop.layer.borderColor = UIColor(red: 0.82, green: 0.68, blue: 0.42, alpha: 0.62).cgColor
                button.insertSubview(backdrop, at: 0)
                buttonBackdrops[action] = backdrop

                let icon = Self.makeOriginalActionImage(action)
                button.setImage(icon.withRenderingMode(.alwaysTemplate), for: .normal)
                button.tintColor = UIColor(red: 0.96, green: 0.91, blue: 0.80, alpha: 0.96)
                button.imageView?.contentMode = .scaleAspectFit
                button.backgroundColor = .clear
                button.layer.borderWidth = 0
                button.layer.shadowColor = UIColor.black.cgColor
                button.layer.shadowOpacity = 0.58
                button.layer.shadowRadius = 6
                button.layer.shadowOffset = CGSize(width: 0, height: 2.5)

                let track = CAShapeLayer()
                track.fillColor = UIColor.clear.cgColor
                track.strokeColor = UIColor.white.withAlphaComponent(0.14).cgColor
                track.lineWidth = 2.6
                track.isHidden = (action == .weapon || action == .kick)
                button.layer.addSublayer(track)
                progressTrackLayers[action] = track

                let fill = CAShapeLayer()
                fill.fillColor = UIColor.clear.cgColor
                fill.strokeColor = UIColor(red: 0.36, green: 0.88, blue: 1.0, alpha: 0.95).cgColor
                fill.lineWidth = 2.8
                fill.lineCap = .round
                fill.strokeStart = 0
                fill.strokeEnd = 1
                fill.isHidden = (action == .weapon || action == .kick)
                button.layer.addSublayer(fill)
                progressFillLayers[action] = fill

                if action == .shadow {
                    let aura = CAShapeLayer()
                    aura.fillColor = UIColor.clear.cgColor
                    aura.strokeColor = UIColor(red: 0.30, green: 0.90, blue: 1.0, alpha: 0.48).cgColor
                    aura.lineWidth = 6.5
                    aura.isHidden = true
                    button.layer.insertSublayer(aura, at: 0)
                    ultimateAuraLayers[action] = aura

                    let outerRing = CAShapeLayer()
                    outerRing.fillColor = UIColor.clear.cgColor
                    outerRing.strokeColor = UIColor(red: 0.98, green: 0.94, blue: 0.80, alpha: 0.96).cgColor
                    outerRing.lineWidth = 2.2
                    outerRing.isHidden = true
                    button.layer.addSublayer(outerRing)
                    ultimateOuterRings[action] = outerRing
                }

                let badge = UILabel()
                badge.font = .systemFont(ofSize: 8.5, weight: .heavy)
                badge.textColor = UIColor(red: 0.96, green: 0.90, blue: 0.76, alpha: 0.94)
                badge.textAlignment = .center
                badge.adjustsFontSizeToFitWidth = true
                badge.minimumScaleFactor = 0.68
                badge.shadowColor = UIColor.black.withAlphaComponent(0.95)
                badge.shadowOffset = CGSize(width: 0, height: 1)
                badge.isUserInteractionEnabled = false
                badge.isAccessibilityElement = false
                badge.isHidden = true
                button.addSubview(badge)
                badgeLabels[action] = badge
            }
            button.activate = { [weak self] in
                self?.activateAction(action) ?? false
            }
            buttons[action] = button
            actionStates[action] = ActionState()
            addSubview(button)
            refresh(action)
        }
        // Ghost of Tsushima Right-Thumb Tactical Seals (shown only on our original vector HUD, never in legacy sprite tests)
        if showsTsushimaSeals {
            configureTsushimaSeal(
                button: deflectButton,
                backdrop: deflectBackdrop,
                sharedBackdrop: sharedMedallionBackdrop,
                titleLabel: deflectTitleLabel,
                title: "御",
                subLabel: deflectSubLabel,
                subTitle: "识破",
                identifier: "duel.control.deflect",
                a11yLabel: "招架与防御（轻点完美招架，长按防御，前推加御迎刃识破）",
                borderColor: UIColor(red: 0.94, green: 0.78, blue: 0.40, alpha: 0.85)
            )
            deflectButton.activate = { [weak self] in
                guard let self, self.inputEnabled, !self.isShutdown else { return false }
                self.onGuard?(true)
                self.onGuard?(false)
                return true
            }
            configureTsushimaSeal(
                button: impactButton,
                backdrop: impactBackdrop,
                sharedBackdrop: sharedMedallionBackdrop,
                titleLabel: impactTitleLabel,
                title: "破势",
                subLabel: nil,
                subTitle: nil,
                identifier: "duel.control.impact",
                a11yLabel: "破势刚体打击",
                borderColor: UIColor(red: 0.96, green: 0.44, blue: 0.22, alpha: 0.82)
            )
            impactButton.activate = { [weak self] in
                guard let self, self.inputEnabled, !self.isShutdown else { return false }
                self.onImpact?()
                return true
            }
            configureTsushimaSeal(
                button: stanceButton,
                backdrop: stanceBackdrop,
                sharedBackdrop: sharedMedallionBackdrop,
                titleLabel: stanceTitleLabel,
                title: "变式",
                subLabel: nil,
                subTitle: nil,
                identifier: "duel.control.stance",
                a11yLabel: "切换流派变式",
                borderColor: UIColor(red: 0.88, green: 0.74, blue: 0.44, alpha: 0.78)
            )
            stanceButton.activate = { [weak self] in
                guard let self, self.inputEnabled, !self.isShutdown else { return false }
                if self.courtShadowAssist { return self.activateAction(.shadow) }
                self.onStanceMorph?()
                return true
            }
            refreshTsushimaTacticalButtons()
        } else {
            deflectButton.isHidden = true
            impactButton.isHidden = true
            stanceButton.isHidden = true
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
        if showsTsushimaSeals {
            elements.append(contentsOf: [deflectButton, impactButton, stanceButton])
        }
        accessibilityElements = elements
        prefObserver.token = NotificationCenter.default.addObserver(
            forName: DuelControlPreferences.didChangeNotification,
            object: nil,
            queue: .main
        ) { [weak self] _ in
            Task { @MainActor [weak self] in
                self?.applyPreferencesLive()
            }
        }
    }

    private func configureTsushimaSeal(
        button: DuelSourceTouchControl,
        backdrop: UIImageView,
        sharedBackdrop: UIImage,
        titleLabel: UILabel,
        title: String,
        subLabel: UILabel?,
        subTitle: String?,
        identifier: String,
        a11yLabel: String,
        borderColor: UIColor
    ) {
        button.isMultipleTouchEnabled = true
        button.isAccessibilityElement = true
        button.accessibilityIdentifier = identifier
        button.accessibilityLabel = a11yLabel
        button.backgroundColor = .clear
        button.layer.shadowColor = UIColor.black.cgColor
        button.layer.shadowOpacity = 0.62
        button.layer.shadowRadius = 6
        button.layer.shadowOffset = CGSize(width: 0, height: 2.5)

        backdrop.image = sharedBackdrop
        backdrop.isUserInteractionEnabled = false
        backdrop.contentMode = .scaleToFill
        backdrop.layer.borderWidth = 1.6
        backdrop.layer.borderColor = borderColor.cgColor
        button.addSubview(backdrop)

        titleLabel.text = title
        titleLabel.textAlignment = .center
        titleLabel.textColor = UIColor(red: 0.98, green: 0.93, blue: 0.80, alpha: 0.98)
        titleLabel.shadowColor = UIColor.black.withAlphaComponent(0.95)
        titleLabel.shadowOffset = CGSize(width: 0, height: 1)
        titleLabel.isUserInteractionEnabled = false
        titleLabel.isAccessibilityElement = false
        button.addSubview(titleLabel)

        if let subLabel, let subTitle {
            subLabel.text = subTitle
            subLabel.textAlignment = .center
            subLabel.textColor = UIColor(red: 0.96, green: 0.80, blue: 0.44, alpha: 0.92)
            subLabel.shadowColor = UIColor.black.withAlphaComponent(0.95)
            subLabel.shadowOffset = CGSize(width: 0, height: 1)
            subLabel.isUserInteractionEnabled = false
            subLabel.isAccessibilityElement = false
            button.addSubview(subLabel)
        }
        addSubview(button)
    }

    /// Equipment or unimplemented actions are disabled explicitly. Readiness is a visual
    /// state; gameplay decides whether an enabled button can currently start its move.
    /// Changing readiness while a finger is down must not synthesize a release.
    func setState(_ value: ActionState, for action: Action) {
        var quantized = value
        quantized.progress = (max(0, min(1, value.progress)) * 50.0).rounded() / 50.0
        guard state(for: action) != quantized else { return }
        actionStates[action] = quantized
        if !quantized.enabled { releaseAction(action) }
        refresh(action)
    }

    func state(for action: Action) -> ActionState { actionStates[action] ?? ActionState() }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastLayoutBounds.size || safeAreaInsets != lastSafeArea {
            // Orientation and safe-area changes cannot leave a finger attached to an old zone.
            cancelAll()
            setCharacterOcclusion([]) // Old coordinates are invalid after rotation.
            lastLayoutBounds = bounds
            lastSafeArea = safeAreaInsets
        }
        let touchScale = CGFloat(max(0.85, min(1.25, DuelControlPreferences.shared.buttonScale)))
        layoutSnapshot = Self.makeLayout(in: bounds, safeArea: safeAreaInsets, actionTouchScale: touchScale)
        let s = layoutSnapshot.scale
        // Preserve active floating joystick anchor across layout passes so thumb drag never snaps away!
        stick.bounds = CGRect(origin: .zero, size: layoutSnapshot.joystick.size)
        if let activeAnchor = floatingJoystickOrigin {
            let clamped = clampedFloatingAnchor(for: activeAnchor)
            floatingJoystickOrigin = clamped
            stick.center = clamped
        } else {
            stick.center = CGPoint(x: layoutSnapshot.joystick.midX, y: layoutSnapshot.joystick.midY)
        }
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
            let savedTransform = button.transform
            button.transform = .identity
            button.frame = frame
            if action == .shadow {
                // Keep status beside the cluster, clear of the kick below shadow, scaled cleanly across phone/iPad.
                let statusScale = max(0.75, min(1.35, s / 0.30))
                shadowStatus.frame = CGRect(
                    x: frame.minX - 126 * statusScale,
                    y: frame.midY - 9 * statusScale,
                    width: 120 * statusScale,
                    height: 18 * statusScale
                )
            }
            button.layer.cornerRadius = frame.width / 2
            if sprites[action.sprite] != nil {
                if action == .ranged {
                    // The source missile's 210-square button contains a 134 x 140 glyph.
                    button.imageEdgeInsets = UIEdgeInsets(top: 35 * s, left: 38 * s,
                                                          bottom: 35 * s, right: 38 * s)
                }
            } else {
                // Inset visual medallion disc by 4pt inside touch bounds so adjacent buttons never visually overlap!
                let visualInset: CGFloat = min(4.5, frame.width * 0.075)
                let visualRect = button.bounds.insetBy(dx: visualInset, dy: visualInset)
                if visualRect.width > 1 {
                    button.layer.shadowPath = UIBezierPath(ovalIn: visualRect).cgPath
                }
                if let backdrop = buttonBackdrops[action] {
                    backdrop.frame = visualRect
                    backdrop.layer.cornerRadius = visualRect.width / 2
                    backdrop.clipsToBounds = true
                    button.sendSubviewToBack(backdrop)
                }
                let insetH = frame.width * 0.25
                let insetTop = frame.height * 0.19
                let insetBot = frame.height * 0.32
                button.imageEdgeInsets = UIEdgeInsets(top: insetTop, left: insetH, bottom: insetBot, right: insetH)
                let ringRadius = max(2, visualRect.width * 0.5 - 2.0)
                let ringPath = UIBezierPath(
                    arcCenter: CGPoint(x: frame.width * 0.5, y: frame.height * 0.5),
                    radius: ringRadius,
                    startAngle: -.pi / 2,
                    endAngle: .pi * 1.5,
                    clockwise: true
                ).cgPath
                progressTrackLayers[action]?.path = ringPath
                progressFillLayers[action]?.path = ringPath
                if let aura = ultimateAuraLayers[action] {
                    aura.frame = button.bounds
                    aura.path = UIBezierPath(
                        arcCenter: CGPoint(x: frame.width * 0.5, y: frame.height * 0.5),
                        radius: ringRadius + 3.5,
                        startAngle: 0,
                        endAngle: .pi * 2,
                        clockwise: true
                    ).cgPath
                }
                if let outerRing = ultimateOuterRings[action] {
                    outerRing.frame = button.bounds
                    outerRing.path = UIBezierPath(
                        arcCenter: CGPoint(x: frame.width * 0.5, y: frame.height * 0.5),
                        radius: ringRadius + 2.2,
                        startAngle: 0,
                        endAngle: .pi * 2,
                        clockwise: true
                    ).cgPath
                }
                let badgeH: CGFloat = max(11, visualRect.height * 0.22)
                if let badge = badgeLabels[action] {
                    badge.frame = CGRect(
                        x: visualRect.minX + visualRect.width * 0.10,
                        y: visualRect.maxY - badgeH - max(2.5, visualRect.height * 0.06),
                        width: visualRect.width * 0.80,
                        height: badgeH
                    )
                    button.bringSubviewToFront(badge)
                }
            }
            button.transform = savedTransform
        }
        if showsTsushimaSeals {
            layoutTsushimaSeal(
                button: deflectButton,
                backdrop: deflectBackdrop,
                titleLabel: deflectTitleLabel,
                subLabel: deflectSubLabel,
                frame: layoutSnapshot.deflect,
                titleScale: 0.42
            )
            layoutTsushimaSeal(
                button: impactButton,
                backdrop: impactBackdrop,
                titleLabel: impactTitleLabel,
                subLabel: nil,
                frame: layoutSnapshot.impact,
                titleScale: 0.30
            )
            layoutTsushimaSeal(
                button: stanceButton,
                backdrop: stanceBackdrop,
                titleLabel: stanceTitleLabel,
                subLabel: nil,
                frame: layoutSnapshot.stance,
                titleScale: 0.30
            )
        }
    }

    private func layoutTsushimaSeal(
        button: DuelSourceTouchControl,
        backdrop: UIImageView,
        titleLabel: UILabel,
        subLabel: UILabel?,
        frame: CGRect,
        titleScale: CGFloat
    ) {
        let savedTransform = button.transform
        button.transform = .identity
        button.frame = frame
        button.layer.cornerRadius = frame.width * 0.5
        let inset = min(3.5, frame.width * 0.07)
        let visual = button.bounds.insetBy(dx: inset, dy: inset)
        if visual.width > 1 {
            button.layer.shadowPath = UIBezierPath(ovalIn: visual).cgPath
        }
        backdrop.frame = visual
        backdrop.layer.cornerRadius = visual.width * 0.5
        backdrop.clipsToBounds = true
        let serifBase = UIFont.systemFont(ofSize: max(10, visual.width * titleScale), weight: .black)
        if let desc = serifBase.fontDescriptor.withDesign(.serif) {
            titleLabel.font = UIFont(descriptor: desc, size: serifBase.pointSize)
        } else {
            titleLabel.font = serifBase
        }
        if let subLabel {
            let subSize = max(8, visual.width * 0.20)
            subLabel.font = .systemFont(ofSize: subSize, weight: .heavy)
            titleLabel.frame = CGRect(x: visual.minX, y: visual.minY + visual.height * 0.14, width: visual.width, height: visual.height * 0.48)
            subLabel.frame = CGRect(x: visual.minX, y: visual.minY + visual.height * 0.60, width: visual.width, height: visual.height * 0.28)
        } else {
            titleLabel.frame = visual
        }
        button.transform = savedTransform
    }

    /// Source reference canvas is 2732 x 1536. Preserve its control sizes, offsets,
    /// and bottom/edge margins inside the current device's safe drawing area.
    /// This is an explicit UIKit adaptation, not a claim to reproduce Unity's scaler.
    static func makeLayout(in bounds: CGRect, safeArea: UIEdgeInsets, actionTouchScale: CGFloat = 1.0) -> Layout {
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
        let clampedTouchScale = max(0.85, min(1.25, actionTouchScale))
        func clampedRect(_ candidate: CGRect, inside container: CGRect) -> CGRect {
            let clamped = candidate.intersection(container)
            return clamped.isNull ? candidate : clamped
        }
        func scaledZone(center: CGPoint, width: CGFloat, height: CGFloat) -> CGRect {
            clampedRect(
                rect(center: center, width: width * clampedTouchScale, height: height * clampedTouchScale),
                inside: bounds
            )
        }
        let zones: [Action: CGRect] = [
            .weapon: scaledZone(center: offset(154.5, 50.75), width: 314, height: 296),
            .kick: scaledZone(center: offset(-1.1249542, -246), width: 462, height: 288),
            .ranged: scaledZone(center: offset(2, 249.7), width: 460, height: 277),
            .shadow: scaledZone(center: offset(-152.75, 48.75), width: 315.5, height: 297.5)
        ]
        // Ghost of Tsushima right-thumb Deflect (御/识破) medallion + ergonomic Impact (破势) & Stance (变式) arc seals
        // Enforce Apple HIG >=44pt visual & hit diameter across all iPhone/iPad safe areas and keep inside safe bounds.
        func higSealRect(center: CGPoint, designDiameter: CGFloat, minPoints: CGFloat) -> CGRect {
            let d = max(minPoints, designDiameter * s)
            let half = d * 0.5
            let cx = min(max(center.x, safe.minX + half), safe.maxX - half)
            let cy = min(max(center.y, safe.minY + half), safe.maxY - half)
            return CGRect(x: cx - half, y: cy - half, width: d, height: d)
        }
        let deflectFrame = higSealRect(center: offset(-232, -186), designDiameter: 186, minPoints: 48)
        let deflectTouch = clampedRect(
            deflectFrame.insetBy(dx: -8 * clampedTouchScale, dy: -8 * clampedTouchScale),
            inside: bounds
        )
        let impactFrame = higSealRect(center: offset(-234, 212), designDiameter: 146, minPoints: 44)
        let impactTouch = clampedRect(
            impactFrame.insetBy(dx: -7 * clampedTouchScale, dy: -7 * clampedTouchScale),
            inside: bounds
        )
        let stanceFrame = higSealRect(center: offset(214, 212), designDiameter: 146, minPoints: 44)
        let stanceTouch = clampedRect(
            stanceFrame.insetBy(dx: -7 * clampedTouchScale, dy: -7 * clampedTouchScale),
            inside: bounds
        )
        return Layout(scale: s, joystick: rect(center: left, width: 500, height: 500),
                      joystickTouch: clampedRect(rect(center: left, width: 700, height: 700), inside: bounds),
                      actions: frames, actionTouch: zones,
                      deflect: deflectFrame, deflectTouch: deflectTouch,
                      impact: impactFrame, impactTouch: impactTouch,
                      stance: stanceFrame, stanceTouch: stanceTouch)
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

    /// Live-drag quantization with radial (65 -> 52) and angular (±3.5°) hysteresis
    /// so thumbs resting near deadzone or diagonal boundaries never chatter between sectors.
    static func quantizedDirection(offset: CGPoint, scale: CGFloat, previous: (x: Int, y: Int)) -> (x: Int, y: Int) {
        guard scale > 0, offset.x.isFinite, offset.y.isFinite else { return (0, 0) }
        let dist = hypot(offset.x, offset.y)
        let wasActive = previous.x != 0 || previous.y != 0
        let deadzone = (wasActive ? 52.0 : 65.0) * scale
        guard dist > deadzone else { return (0, 0) }
        let raw = quantizedDirection(offset: offset, scale: scale)
        guard wasActive, raw.x != previous.x || raw.y != previous.y else { return raw }
        let angle = atan2(offset.y, offset.x)
        let prevAngle = atan2(CGFloat(previous.y), CGFloat(previous.x))
        var diff = abs(angle - prevAngle)
        if diff > .pi { diff = 2 * .pi - diff }
        let isPrevCardinal = (previous.x == 0 || previous.y == 0)
        // Cardinal sectors span ±30° (pi/6), diagonal sectors span ±15° (pi/12); hold ±3.5° hysteresis past edge.
        let stickyHalfSpan: CGFloat = (isPrevCardinal ? (.pi / 6.0) : (.pi / 12.0)) + (3.5 * .pi / 180.0)
        if diff <= stickyHalfSpan {
            return previous
        }
        return raw
    }

    private func isFloatingJoystickCandidate(_ point: CGPoint) -> Bool {
        guard DuelControlPreferences.shared.floatingJoystick else { return false }
        guard bounds.width > 0, bounds.height > 0, layoutSnapshot.joystick.width > 0 else { return false }
        // Start from x = 0 so Dynamic Island left bezel edge never forms a dead strip.
        let inLeftHalf = point.x >= 0 && point.x <= bounds.width * 0.43 &&
            point.y >= bounds.height * 0.36 && point.y <= bounds.height
        guard inLeftHalf else { return false }
        if showsTsushimaSeals && (layoutSnapshot.deflectTouch.contains(point) || layoutSnapshot.impactTouch.contains(point)) {
            return false
        }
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
        let inTsushimaSeals = showsTsushimaSeals && (
            layoutSnapshot.deflectTouch.contains(point) ||
            layoutSnapshot.impactTouch.contains(point) ||
            layoutSnapshot.stanceTouch.contains(point)
        )
        return inTsushimaSeals ||
            layoutSnapshot.joystickTouch.contains(point) ||
            layoutSnapshot.actionTouch.values.contains { $0.contains(point) } ||
            isFloatingJoystickCandidate(point) || isCourtShadowMargin(point)
    }

    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        if !lastInputWasTouch {
            lastInputWasTouch = true
            for action in Action.allCases { refresh(action) }
            refreshTsushimaTacticalButtons()
            refreshStickDirection()
        }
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
            // Snap stick ring immediately under thumb (no 80ms visual chase jump!).
            stick.layer.removeAllAnimations()
            stick.center = anchor
            moveJoystick(to: pointer.location)
        }
        for pointer in pointers {
            guard inputEnabled, !cancellingInput, inputEpoch == epoch else { break }
            guard contacts[pointer.id] == nil else { continue }
            // Check dedicated Tsushima Deflect (御) / Impact (破势) / Stance (变式) seals first when touch lands directly inside them!
            if showsTsushimaSeals {
                if layoutSnapshot.deflect.contains(pointer.location)
                    || (layoutSnapshot.deflectTouch.contains(pointer.location) && action(at: pointer.location) == nil) {
                    let wasGuard = isDeflectHeld
                    contacts[pointer.id] = .deflect
                    refreshTsushimaTacticalButtons()
                    if window != nil { DuelHapticsEngine.shared.play(.uiTick, intensity: 0.72) }
                    if !wasGuard { onGuard?(true) }
                    continue
                }
                if layoutSnapshot.impact.contains(pointer.location)
                    || (layoutSnapshot.impactTouch.contains(pointer.location) && action(at: pointer.location) == nil) {
                    contacts[pointer.id] = .impact
                    refreshTsushimaTacticalButtons()
                    if window != nil { DuelHapticsEngine.shared.play(.uiTick, intensity: 0.78) }
                    onImpact?()
                    continue
                }
                if layoutSnapshot.stance.contains(pointer.location)
                    || (layoutSnapshot.stanceTouch.contains(pointer.location) && action(at: pointer.location) == nil) {
                    // A second thumb position for the SAME physical action, not
                    // a second cooldown. Both contacts release as one button.
                    if courtShadowAssist {
                        guard state(for: .shadow).enabled else { continue }
                        let alreadyDown = isHeld(.shadow)
                        contacts[pointer.id] = .action(.shadow, shortcut: true)
                        refresh(.shadow)
                        if !alreadyDown {
                            if window != nil { DuelHapticsEngine.shared.play(.uiTick, intensity: 0.52) }
                            onAction?(.shadow, true)
                        }
                        continue
                    }
                    contacts[pointer.id] = .stance
                    refreshTsushimaTacticalButtons()
                    if window != nil { DuelHapticsEngine.shared.play(.chargeLock, intensity: 0.72) }
                    onStanceMorph?()
                    continue
                }
            }
            guard contacts[pointer.id] == nil, let action = action(at: pointer.location),
                  state(for: action).enabled else { continue }
            let wasHeld = isHeld(action)
            contacts[pointer.id] = .action(action)
            refresh(action)
            if window != nil && !wasHeld { DuelHapticsEngine.shared.play(.uiTick, intensity: 0.52) }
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
            let action: Action
            let zone: CGRect
            switch contact {
            case .joystick: continue
            case .deflect:
                if !layoutSnapshot.deflectTouch.insetBy(dx: -24, dy: -24).contains(pointer.location) {
                    release(pointer.id, cancelled: false)
                }
                continue
            case .impact:
                if !layoutSnapshot.impactTouch.insetBy(dx: -16, dy: -16).contains(pointer.location) {
                    release(pointer.id, cancelled: true)
                }
                continue
            case .stance:
                if !layoutSnapshot.stanceTouch.insetBy(dx: -16, dy: -16).contains(pointer.location) {
                    release(pointer.id, cancelled: true)
                }
                continue
            case .action(let owned, let shortcut):
                if shortcut {
                    if !layoutSnapshot.stanceTouch.insetBy(dx: -18, dy: -18).contains(pointer.location) {
                        release(pointer.id, cancelled: true)
                    }
                    continue
                }
                guard let frame = layoutSnapshot.actionTouch[owned] else { continue }
                action = owned
                zone = frame
            }
            // Forgive thumb wobble during Hold-Heavy on .weapon while still cancelling immediately
            // if the finger slides directly onto a different button's visual disc.
            let draggedOntoOtherButton = Action.allCases.contains { other in
                other != action && (layoutSnapshot.actions[other]?.contains(pointer.location) == true)
            }
            let pad: CGFloat = action == .weapon ? -36 : -18
            if draggedOntoOtherButton || !zone.insetBy(dx: pad, dy: pad).contains(pointer.location) {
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
        let guardWasHeld = accessibilityGuardHeld || isDeflectHeld
        contacts.removeAll()
        accessibilityGuardHeld = false
        joystickOwner = nil
        let changed = direction.x != 0 || direction.y != 0
        direction = (0, 0)
        resetStickVisuals()
        for action in Action.allCases { refresh(action) }
        refreshTsushimaTacticalButtons()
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
        prefObserver.invalidate()
        peripheralInput.stop()
        let released = onShutdown; onShutdown = nil
        onDirection = nil; onAction = nil; onGuard = nil; onImpact = nil; onStanceMorph = nil
        onActionCancelled = nil; onInputCancelled = nil
        cancelAll(notify: false)
        inputEnabled = false
        released?()
    }

    private func applyPreferencesLive() {
        guard !isShutdown else { return }
        if !DuelControlPreferences.shared.floatingJoystick && floatingJoystickOrigin != nil && joystickOwner == nil {
            resetStickVisuals()
        }
        setNeedsLayout()
        for action in Action.allCases { refresh(action) }
        refreshTsushimaTacticalButtons()
        refreshStickDirection()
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

    private func isCourtShadowMargin(_ point: CGPoint) -> Bool {
        guard courtShadowAssist, state(for: .shadow).enabled,
              let zone = layoutSnapshot.actionTouch[.shadow],
              zone.insetBy(dx: -6, dy: -6).contains(point),
              !layoutSnapshot.deflectTouch.contains(point),
              !layoutSnapshot.impactTouch.contains(point),
              !layoutSnapshot.stanceTouch.contains(point),
              !layoutSnapshot.joystickTouch.contains(point),
              !layoutSnapshot.actions.contains(where: { $0.key != .shadow && $0.value.contains(point) }) else { return false }
        return true
    }

    private func action(at point: CGPoint) -> Action? {
        // Source touch rectangles overlap. Resolve overlap by the nearest icon,
        // making a single touch own exactly one action for its entire lifetime.
        let direct = Action.allCases.filter { layoutSnapshot.actionTouch[$0]?.contains(point) == true }
            .min { first, second in
                guard let a = layoutSnapshot.actions[first], let b = layoutSnapshot.actions[second] else { return false }
                return hypot(point.x - a.midX, point.y - a.midY) < hypot(point.x - b.midX, point.y - b.midY)
            }
        return direct ?? (isCourtShadowMargin(point) ? .shadow : nil)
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
        let next = Self.quantizedDirection(offset: delta, scale: layoutSnapshot.scale, previous: direction)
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
        case .deflect:
            if !isDeflectHeld && !accessibilityGuardHeld {
                onGuard?(false)
            }
            refreshTsushimaTacticalButtons()
        case .impact, .stance:
            refreshTsushimaTacticalButtons()
        case .action(let action, _):
            if !isHeld(action) {
                if cancelled { onActionCancelled?(action) }
                onAction?(action, false)
            }
            refresh(action)
        }
    }

    private var isDeflectHeld: Bool { contacts.values.contains(.deflect) }
    private var isImpactHeld: Bool { contacts.values.contains(.impact) }
    private var isStanceHeld: Bool { contacts.values.contains(.stance) }

    private func isHeld(_ action: Action) -> Bool {
        contacts.values.contains { if case .action(let value, _) = $0 { return value == action }; return false }
    }

    private func releaseAction(_ action: Action) {
        let ids = contacts.compactMap { id, value -> AnyHashable? in
            if case .action(let held, _) = value, held == action { return id }; return nil
        }
        for id in ids { contacts.removeValue(forKey: id) }
        if !ids.isEmpty {
            onActionCancelled?(action)
            onAction?(action, false)
        }
    }

    private func refreshTsushimaTacticalButtons() {
        guard showsTsushimaSeals else { return }
        let prefs = DuelControlPreferences.shared
        let opacityScalar = CGFloat(max(0.45, min(1.0, prefs.hudOpacity)))
        let scalePref = CGFloat(max(0.85, min(1.25, prefs.buttonScale)))
        let hideForPad = prefs.oneFingerMode || (prefs.hideTouchControlsOnGamepad && (gamepadConnected || UIScreen.screens.count > 1) && !lastInputWasTouch)
        let gamepadFade: CGFloat = hideForPad ? 0.04 : ((gamepadConnected && !lastInputWasTouch) ? 0.78 : 1.0)
        let baseFade: CGFloat = (opponentProne ? 0.42 : 1.0) * gamepadFade * opacityScalar

        let goldAccent = UIColor(red: 0.96, green: 0.80, blue: 0.38, alpha: 1.0)
        let crimsonAccent = UIColor(red: 0.96, green: 0.42, blue: 0.22, alpha: 1.0)
        let jadeAccent = UIColor(red: 0.86, green: 0.74, blue: 0.46, alpha: 1.0)

        applySealState(deflectButton, backdrop: deflectBackdrop, held: isDeflectHeld, accent: goldAccent, baseFade: baseFade, scalePref: scalePref)
        applySealState(impactButton, backdrop: impactBackdrop, held: isImpactHeld, accent: crimsonAccent, baseFade: baseFade * 0.92, scalePref: scalePref)
        let catchKey = state(for: .shadow)
        let caption = courtShadowAssist ? (catchKey.ultimateReady ? "强接" : "接刃") : "变式"
        if stanceTitleLabel.text != caption { stanceTitleLabel.text = caption }
        stanceButton.accessibilityLabel = courtShadowAssist ? catchKey.description : "切换流派变式"
        let available = !courtShadowAssist || catchKey.ready
        applySealState(stanceButton, backdrop: stanceBackdrop,
                       held: courtShadowAssist ? isHeld(.shadow) : isStanceHeld,
                       accent: courtShadowAssist && catchKey.ultimateReady ? goldAccent : jadeAccent,
                       baseFade: baseFade * (available ? 0.90 : 0.43), scalePref: scalePref)
    }

    private func applySealState(
        _ button: DuelSourceTouchControl,
        backdrop: UIImageView,
        held: Bool,
        accent: UIColor,
        baseFade: CGFloat,
        scalePref: CGFloat
    ) {
        button.isEnabled = inputEnabled
        backdrop.layer.borderColor = (held ? UIColor.white : accent.withAlphaComponent(0.86)).cgColor
        backdrop.layer.borderWidth = held ? 2.5 : 1.65
        backdrop.backgroundColor = held ? accent.withAlphaComponent(0.36) : accent.withAlphaComponent(0.10)
        button.layer.shadowColor = (held ? accent : UIColor.black).cgColor
        button.layer.shadowOpacity = held ? 0.90 : 0.62
        button.layer.shadowRadius = held ? 10 : 6
        button.alpha = (inputEnabled ? (held ? 0.98 : 0.90) : 0.30) * baseFade
        let targetScale: CGFloat = ((inputEnabled && held) ? 0.90 : 1.0) * scalePref
        let targetTransform = CGAffineTransform(scaleX: targetScale, y: targetScale)
        if button.transform != targetTransform {
            if window != nil {
                UIView.animate(withDuration: held ? 0.055 : 0.11, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                    button.transform = targetTransform
                }
            } else {
                button.transform = targetTransform
            }
        }
    }

    private func refresh(_ action: Action) {
        if courtShadowAssist && action == .shadow { refreshTsushimaTacticalButtons() }
        guard let button = buttons[action] else { return }
        let state = state(for: action)
        let enabled = inputEnabled && state.enabled
        button.isEnabled = enabled
        // Keep the existing prone treatment, but never multiply two fades.
        // Never dim touch medallions falsely when playing by touch or on Simulator!
        let overlapFade: CGFloat = obscuredActions.contains(action) ? (isHeld(action) ? 0.75 : 0.45) : 1
        let hideForPad = DuelControlPreferences.shared.oneFingerMode || (DuelControlPreferences.shared.hideTouchControlsOnGamepad && (gamepadConnected || UIScreen.screens.count > 1) && !lastInputWasTouch)
        let gamepadFade: CGFloat = hideForPad ? 0.04 : ((gamepadConnected && !lastInputWasTouch) ? 0.78 : 1.0)
        let artworkFade: CGFloat = (opponentProne ? 0.35 : overlapFade) * gamepadFade
        button.alpha = (enabled ? (state.ready ? 2.0 / 3.0 : 0.38) * (isHeld(action) ? 0.7843137 : 1) : 0.22) * artworkFade
        if sprites[action.sprite] == nil {
            let prefs = DuelControlPreferences.shared
            let isClassic = prefs.controlStyle == .classic
            let brushedGold = UIColor(red: 0.92, green: 0.78, blue: 0.46, alpha: 0.92)
            let warmIvory = UIColor(red: 0.98, green: 0.94, blue: 0.86, alpha: 0.98)
            let accent = state.ultimateReady ? (state.ultimateAccent ?? state.accentColor ?? brushedGold) : (state.accentColor ?? brushedGold)
            let held = isHeld(action)
            let isSkillSlot = (action == .ranged || action == .shadow)
            let highlighted = (!isClassic && state.ready && state.accentColor != nil) || (action == .shadow && state.ultimateReady)
            let ultBlazing = (action == .shadow) && state.ultimateReady && enabled
            let clampedProgress = max(0, min(1, state.progress))
            let showWeaponCharge = (action == .weapon) && (clampedProgress > 0.01 && clampedProgress < 0.999 || highlighted)

            if let backdrop = buttonBackdrops[action] {
                backdrop.layer.borderColor = (held
                    ? warmIvory
                    : (ultBlazing ? UIColor.white : (highlighted ? accent : (isSkillSlot ? (state.ready ? brushedGold : UIColor(red: 0.76, green: 0.68, blue: 0.52, alpha: 0.48)) : brushedGold.withAlphaComponent(0.84))))).cgColor
                backdrop.layer.borderWidth = held ? 2.6 : (ultBlazing ? 2.5 : (highlighted ? 2.0 : 1.50))
                backdrop.backgroundColor = held
                    ? accent.withAlphaComponent(ultBlazing ? 0.42 : 0.28)
                    : (ultBlazing ? accent.withAlphaComponent(0.28) : (highlighted ? accent.withAlphaComponent(0.16) : .clear))
            }
            button.layer.shadowColor = (highlighted ? accent : UIColor.black).cgColor
            button.layer.shadowOpacity = ultBlazing ? 0.96 : (highlighted ? 0.78 : 0.58)
            button.layer.shadowRadius = ultBlazing ? 12 : (highlighted ? 8 : 6)

            button.tintColor = held
                ? UIColor.white
                : (ultBlazing ? UIColor.white : (highlighted ? accent : (isSkillSlot ? (state.ready ? warmIvory : UIColor(white: 0.82, alpha: 0.76)) : warmIvory)))
            button.backgroundColor = .clear

            if let aura = ultimateAuraLayers[action], let outerRing = ultimateOuterRings[action] {
                aura.isHidden = !ultBlazing
                outerRing.isHidden = !ultBlazing
                if ultBlazing {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    aura.strokeColor = accent.withAlphaComponent(0.55).cgColor
                    outerRing.strokeColor = UIColor.white.withAlphaComponent(0.92).cgColor
                    CATransaction.commit()
                    if aura.animation(forKey: "ultPulse") == nil {
                        let pulse = CABasicAnimation(keyPath: "opacity")
                        pulse.fromValue = 0.42
                        pulse.toValue = 1.0
                        pulse.duration = 0.62
                        pulse.autoreverses = true
                        pulse.repeatCount = .infinity
                        pulse.timingFunction = CAMediaTimingFunction(name: .easeInEaseOut)
                        aura.add(pulse, forKey: "ultPulse")
                    }
                } else {
                    aura.removeAnimation(forKey: "ultPulse")
                }
            }

            if let track = progressTrackLayers[action], let fill = progressFillLayers[action] {
                let showRing = (isSkillSlot && (clampedProgress < 0.999 || highlighted)) || showWeaponCharge
                track.isHidden = !showRing
                fill.isHidden = !showRing
                if showRing {
                    CATransaction.begin()
                    CATransaction.setDisableActions(true)
                    fill.strokeEnd = ultBlazing ? 1.0 : clampedProgress
                    fill.strokeColor = (ultBlazing ? accent : (state.accentColor ?? UIColor(red: 0.44, green: 0.88, blue: 1.0, alpha: 0.88))).cgColor
                    fill.lineWidth = ultBlazing ? 3.8 : (highlighted ? 3.4 : 2.8)
                    CATransaction.commit()
                }
            }

            if let badge = badgeLabels[action] {
                let labelText = state.badgeText
                badge.text = labelText
                badge.isHidden = (labelText?.isEmpty != false)
                badge.textColor = (highlighted || ultBlazing)
                    ? UIColor.white
                    : (isSkillSlot ? (state.ready ? warmIvory : UIColor(red: 0.90, green: 0.86, blue: 0.76, alpha: 0.88)) : UIColor(red: 0.96, green: 0.88, blue: 0.68, alpha: 0.96))
            }

            let opacityScalar = CGFloat(max(0.45, min(1.0, prefs.hudOpacity)))
            let scalePref = CGFloat(max(0.85, min(1.25, prefs.buttonScale)))
            let readinessAlpha: CGFloat = ultBlazing
                ? 0.98
                : (highlighted
                    ? 0.96
                    : (isSkillSlot ? (state.ready ? 0.92 : 0.76) : (state.ready ? 0.94 : 0.84)))
            // Keep exact 0.7843137 held multiplier so DuelSourceControlsTests occlusion invariants stay 100% consistent!
            button.alpha = (enabled ? readinessAlpha * (held ? 0.7843137 : 1.0) : 0.34) * artworkFade * opacityScalar
            let targetScale: CGFloat = ((enabled && held) ? 0.91 : 1.0) * scalePref
            let targetTransform = CGAffineTransform(scaleX: targetScale, y: targetScale)
            if button.transform != targetTransform {
                if window != nil {
                    UIView.animate(withDuration: held ? 0.055 : 0.11, delay: 0, options: [.beginFromCurrentState, .allowUserInteraction]) {
                        button.transform = targetTransform
                    }
                } else {
                    button.transform = targetTransform
                }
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
        let prefs = DuelControlPreferences.shared
        let opacityScalar: CGFloat = usesOriginalArrows ? CGFloat(max(0.45, min(1.0, prefs.hudOpacity))) : 1.0
        let hideForPad = prefs.oneFingerMode || (prefs.hideTouchControlsOnGamepad && (gamepadConnected || UIScreen.screens.count > 1) && !lastInputWasTouch)
        let gamepadFade: CGFloat = hideForPad ? 0.04 : ((gamepadConnected && !lastInputWasTouch) ? 0.78 : 1.0)
        let activeTilt = (direction.x != 0 || direction.y != 0)
        stick.alpha = opacityScalar * (hideForPad ? 0.04 : 1.0)
        stickKnob.alpha = (sprites["stick_circle"] != nil ? 0.572 : (activeTilt ? 0.98 : 0.90)) * gamepadFade

        // Glowing brushed-gold sector wedge highlights exact 60° cardinal / 30° diagonal SF4 gate (hidden in Classic style)!
        let showAssistWedge = usesOriginalArrows && prefs.controlStyle == .modern
        if showAssistWedge && activeTilt && stickBackground.bounds.width > 8 {
            let center = CGPoint(x: stickBackground.bounds.midX, y: stickBackground.bounds.midY)
            let outerR = stickBackground.bounds.width * 0.48
            let deadzoneR = layoutSnapshot.scale > 0 ? (65.0 * layoutSnapshot.scale) : (stickBackground.bounds.width * 0.26)
            let innerR = min(outerR * 0.65, max(stickBackground.bounds.width * 0.16, deadzoneR))
            // UIKit Y increases downward while direction.y > 0 means Up!
            let angle = atan2(CGFloat(-direction.y), CGFloat(direction.x))
            let isCardinal = (direction.x == 0 || direction.y == 0)
            let halfSpan: CGFloat = isCardinal ? (.pi / 6.0) : (.pi / 12.0)
            let wedge = UIBezierPath()
            wedge.addArc(withCenter: center, radius: outerR, startAngle: angle - halfSpan, endAngle: angle + halfSpan, clockwise: true)
            wedge.addArc(withCenter: center, radius: innerR, startAngle: angle + halfSpan, endAngle: angle - halfSpan, clockwise: false)
            wedge.close()
            CATransaction.begin()
            CATransaction.setDisableActions(true)
            stickSectorLayer.frame = stickBackground.bounds
            stickSectorLayer.path = wedge.cgPath
            stickSectorLayer.isHidden = false
            CATransaction.commit()
        } else {
            stickSectorLayer.isHidden = true
        }

        for (index, arrow) in arrows.enumerated() {
            let point = Self.arrowCenters[index]
            let x = point.x == 0 ? 0 : point.x > 0 ? 1 : -1
            let y = point.y == 0 ? 0 : point.y > 0 ? 1 : -1
            let baseAlpha: CGFloat
            if direction.x == x && direction.y == y {
                baseAlpha = usesOriginalArrows ? 0.98 : 1.0
            } else if usesOriginalArrows {
                baseAlpha = index.isMultiple(of: 2) ? 0.46 : 0.24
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

    /// Forged-obsidian & brushed-gold circular medallion backdrop for the 4 combat buttons.
    private static func makeOriginalMedallionBackdropImage() -> UIImage {
        let size = CGSize(width: 144, height: 144)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radius = size.width * 0.5 - 1

            cg.saveGState()
            UIBezierPath(ovalIn: rect.insetBy(dx: 1, dy: 1)).addClip()

            // Deep translucent obsidian radial gradient (rich contrast over bright & dark arenas alike)
            let cs = CGColorSpaceCreateDeviceRGB()
            let gradColors = [
                UIColor(red: 0.17, green: 0.18, blue: 0.22, alpha: 0.80).cgColor,
                UIColor(red: 0.08, green: 0.09, blue: 0.12, alpha: 0.88).cgColor,
                UIColor(red: 0.03, green: 0.04, blue: 0.06, alpha: 0.94).cgColor
            ] as CFArray
            if let radial = CGGradient(colorsSpace: cs, colors: gradColors, locations: [0.0, 0.56, 1.0]) {
                cg.drawRadialGradient(
                    radial,
                    startCenter: CGPoint(x: center.x, y: center.y - radius * 0.32),
                    startRadius: 2,
                    endCenter: center,
                    endRadius: radius,
                    options: [.drawsAfterEndLocation]
                )
            }

            // Subtle upper-rim brushed-metal specular crescent
            let sheen = UIBezierPath(ovalIn: CGRect(x: 14, y: 6, width: size.width - 28, height: size.height * 0.44))
            UIColor(red: 0.98, green: 0.92, blue: 0.78, alpha: 0.12).setFill()
            sheen.fill()

            // Fine inner engraved bronze hairline ring
            let innerRing = UIBezierPath(ovalIn: rect.insetBy(dx: 8.5, dy: 8.5))
            innerRing.lineWidth = 1.4
            UIColor(red: 0.90, green: 0.76, blue: 0.44, alpha: 0.48).setStroke()
            innerRing.stroke()

            cg.restoreGState()
        }
    }

    /// Smoked-obsidian martial compass baseplate for the 8-way joystick.
    private static func makeOriginalJoystickBaseImage() -> UIImage {
        let size = CGSize(width: 240, height: 240)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size)
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radius = size.width * 0.5 - 2

            cg.saveGState()
            UIBezierPath(ovalIn: rect.insetBy(dx: 2, dy: 2)).addClip()
            let cs = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(red: 0.04, green: 0.05, blue: 0.07, alpha: 0.24).cgColor,
                UIColor(red: 0.05, green: 0.06, blue: 0.08, alpha: 0.46).cgColor,
                UIColor(red: 0.12, green: 0.10, blue: 0.08, alpha: 0.56).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.72, 1.0]) {
                cg.drawRadialGradient(grad, startCenter: center, startRadius: 8,
                                      endCenter: center, endRadius: radius, options: [])
            }
            cg.restoreGState()

            let outerRim = UIBezierPath(ovalIn: rect.insetBy(dx: 3, dy: 3))
            outerRim.lineWidth = 2.0
            UIColor(red: 0.84, green: 0.70, blue: 0.42, alpha: 0.46).setStroke()
            outerRim.stroke()

            let innerRim = UIBezierPath(ovalIn: rect.insetBy(dx: 16, dy: 16))
            innerRim.lineWidth = 1.0
            UIColor(white: 1.0, alpha: 0.14).setStroke()
            innerRim.stroke()

            // Subtle crosshairs etched inside the compass plate
            let cross = UIBezierPath()
            cross.move(to: CGPoint(x: center.x, y: 30))
            cross.addLine(to: CGPoint(x: center.x, y: size.height - 30))
            cross.move(to: CGPoint(x: 30, y: center.y))
            cross.addLine(to: CGPoint(x: size.width - 30, y: center.y))
            cross.lineWidth = 1.0
            UIColor(red: 0.86, green: 0.74, blue: 0.48, alpha: 0.12).setStroke()
            cross.stroke()
        }
    }

    /// Forged brushed-gold cardinal / diagonal chevron for the 8-way joystick.
    private static func makeOriginalArrowImage(large: Bool) -> UIImage {
        let size = CGSize(width: large ? 56 : 32, height: large ? 34 : 20)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { _ in
            let w = size.width, h = size.height
            let path = UIBezierPath()
            path.move(to: CGPoint(x: w * 0.5, y: h * 0.10))
            path.addLine(to: CGPoint(x: w * 0.88, y: h * 0.86))
            path.addLine(to: CGPoint(x: w * 0.5, y: h * 0.58))
            path.addLine(to: CGPoint(x: w * 0.12, y: h * 0.86))
            path.close()
            UIColor(red: 0.94, green: 0.82, blue: 0.54, alpha: 0.94).setFill()
            path.fill()
        }
    }

    /// Sculpted beveled metallic-obsidian joystick thumb puck with brushed-gold center ring.
    private static func makeOriginalKnobImage() -> UIImage {
        let size = CGSize(width: 120, height: 120)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            let rect = CGRect(origin: .zero, size: size).insetBy(dx: 8, dy: 8)
            let center = CGPoint(x: size.width * 0.5, y: size.height * 0.5)
            let radius = rect.width * 0.5

            cg.saveGState()
            UIBezierPath(ovalIn: rect).addClip()
            let cs = CGColorSpaceCreateDeviceRGB()
            let colors = [
                UIColor(red: 0.34, green: 0.32, blue: 0.28, alpha: 0.84).cgColor,
                UIColor(red: 0.14, green: 0.14, blue: 0.16, alpha: 0.88).cgColor,
                UIColor(red: 0.06, green: 0.06, blue: 0.08, alpha: 0.92).cgColor
            ] as CFArray
            if let grad = CGGradient(colorsSpace: cs, colors: colors, locations: [0.0, 0.55, 1.0]) {
                cg.drawRadialGradient(
                    grad,
                    startCenter: CGPoint(x: center.x, y: center.y - radius * 0.30),
                    startRadius: 3,
                    endCenter: center,
                    endRadius: radius,
                    options: [.drawsAfterEndLocation]
                )
            }
            cg.restoreGState()

            let ring = UIBezierPath(ovalIn: rect)
            ring.lineWidth = 2.6
            UIColor(red: 0.90, green: 0.76, blue: 0.46, alpha: 0.82).setStroke()
            ring.stroke()

            let inner = UIBezierPath(ovalIn: rect.insetBy(dx: 18, dy: 18))
            inner.lineWidth = 1.4
            UIColor(red: 0.96, green: 0.88, blue: 0.66, alpha: 0.44).setStroke()
            inner.stroke()

            // Center brushed-gold compass diamond pip
            let pip = UIBezierPath()
            pip.move(to: CGPoint(x: center.x, y: center.y - 7))
            pip.addLine(to: CGPoint(x: center.x + 7, y: center.y))
            pip.addLine(to: CGPoint(x: center.x, y: center.y + 7))
            pip.addLine(to: CGPoint(x: center.x - 7, y: center.y))
            pip.close()
            UIColor(red: 0.96, green: 0.84, blue: 0.52, alpha: 0.75).setFill()
            pip.fill()
        }
    }

    /// Crisp Retina 144×144 martial-arts vector silhouettes for the 4 forged-obsidian action medallions.
    private static func makeOriginalActionImage(_ action: Action) -> UIImage {
        let size = CGSize(width: 144, height: 144)
        let renderer = UIGraphicsImageRenderer(size: size)
        return renderer.image { ctx in
            let cg = ctx.cgContext
            cg.setLineCap(.round)
            cg.setLineJoin(.round)
            UIColor.white.setFill()
            UIColor.white.setStroke()
            switch action {
            case .weapon:
                // Sculpted curved Odachi / Katana blade with kissaki tip, fuller line, oval tsuba, and wrapped tsuka
                let blade = UIBezierPath()
                blade.move(to: CGPoint(x: 46, y: 90))
                blade.addQuadCurve(to: CGPoint(x: 118, y: 18), controlPoint: CGPoint(x: 78, y: 48))
                blade.addLine(to: CGPoint(x: 122, y: 31))
                blade.addQuadCurve(to: CGPoint(x: 56, y: 100), controlPoint: CGPoint(x: 92, y: 66))
                blade.close()
                blade.fill()

                // Engraved fuller groove along blade spine
                cg.setBlendMode(.clear)
                let fuller = UIBezierPath()
                fuller.move(to: CGPoint(x: 57, y: 86))
                fuller.addQuadCurve(to: CGPoint(x: 106, y: 36), controlPoint: CGPoint(x: 80, y: 58))
                fuller.lineWidth = 3.2
                fuller.stroke()
                cg.setBlendMode(.normal)

                // Ornate tilted tsuba guard
                let tsuba = UIBezierPath()
                tsuba.move(to: CGPoint(x: 35, y: 79))
                tsuba.addLine(to: CGPoint(x: 66, y: 110))
                tsuba.lineWidth = 8.5
                tsuba.stroke()

                // Wrapped tsuka hilt + kashira pommel cap
                let hilt = UIBezierPath()
                hilt.move(to: CGPoint(x: 47, y: 98))
                hilt.addLine(to: CGPoint(x: 24, y: 121))
                hilt.lineWidth = 10.5
                hilt.stroke()

                let pommel = UIBezierPath(ovalIn: CGRect(x: 18, y: 115, width: 12, height: 12))
                pommel.fill()

            case .kick:
                // Sculpted tapered martial-arts sweeping shin & boot + razor wind-crescent (NO stick figure!)
                let sweepArc = UIBezierPath()
                sweepArc.move(to: CGPoint(x: 24, y: 48))
                sweepArc.addQuadCurve(to: CGPoint(x: 112, y: 26), controlPoint: CGPoint(x: 64, y: 12))
                sweepArc.addQuadCurve(to: CGPoint(x: 34, y: 56), controlPoint: CGPoint(x: 68, y: 24))
                sweepArc.close()
                sweepArc.fill()

                // Sculpted muscular shin, ankle, heel, instep, and toe striking forward-high
                let leg = UIBezierPath()
                leg.move(to: CGPoint(x: 22, y: 114))  // upper knee/thigh entry
                leg.addQuadCurve(to: CGPoint(x: 68, y: 66), controlPoint: CGPoint(x: 40, y: 82))   // front shin line
                leg.addLine(to: CGPoint(x: 96, y: 56))  // ankle top
                leg.addQuadCurve(to: CGPoint(x: 124, y: 64), controlPoint: CGPoint(x: 116, y: 52)) // instep to striking toe
                leg.addQuadCurve(to: CGPoint(x: 116, y: 78), controlPoint: CGPoint(x: 125, y: 74)) // ball of foot
                leg.addLine(to: CGPoint(x: 96, y: 76))  // arch
                leg.addQuadCurve(to: CGPoint(x: 84, y: 82), controlPoint: CGPoint(x: 88, y: 84))   // heel spur
                leg.addQuadCurve(to: CGPoint(x: 38, y: 126), controlPoint: CGPoint(x: 64, y: 108)) // tapered calf muscle back
                leg.close()
                leg.fill()

                // Secondary crisp speed slash under the heel
                let dash = UIBezierPath()
                dash.move(to: CGPoint(x: 82, y: 98))
                dash.addQuadCurve(to: CGPoint(x: 122, y: 86), controlPoint: CGPoint(x: 104, y: 96))
                dash.lineWidth = 4.5
                dash.stroke()

            case .ranged:
                // Ornate 4-petal Eastern retinue shuriken / tactical crest with bevel cutouts
                let c = CGPoint(x: 72, y: 72)
                let star = UIBezierPath()
                for i in 0..<4 {
                    let a = CGFloat(i) * .pi / 2 - .pi / 4
                    let tip = CGPoint(x: c.x + cos(a) * 52, y: c.y + sin(a) * 52)
                    let shoulderL = CGPoint(x: c.x + cos(a - 0.34) * 24, y: c.y + sin(a - 0.34) * 24)
                    let valley = CGPoint(x: c.x + cos(a + .pi / 4) * 18, y: c.y + sin(a + .pi / 4) * 18)
                    if i == 0 { star.move(to: shoulderL) } else { star.addLine(to: shoulderL) }
                    star.addLine(to: tip)
                    star.addLine(to: valley)
                }
                star.close()
                star.fill()

                // Clean concentric central ring cutout + inner jewel dot
                cg.setBlendMode(.clear)
                UIBezierPath(ovalIn: CGRect(x: 56, y: 56, width: 32, height: 32)).fill()
                cg.setBlendMode(.normal)
                let ring = UIBezierPath(ovalIn: CGRect(x: 61, y: 61, width: 22, height: 22))
                ring.lineWidth = 4.5
                ring.stroke()
                UIBezierPath(ovalIn: CGRect(x: 68, y: 68, width: 8, height: 8)).fill()

            case .shadow:
                // Iconic twin-crescent Void / Shadow Eclipse emblem (razor-sharp dark-fantasy martial crest)
                let outer = UIBezierPath()
                outer.move(to: CGPoint(x: 72, y: 16))
                outer.addCurve(to: CGPoint(x: 118, y: 80), controlPoint1: CGPoint(x: 102, y: 34), controlPoint2: CGPoint(x: 126, y: 56))
                outer.addCurve(to: CGPoint(x: 72, y: 126), controlPoint1: CGPoint(x: 112, y: 108), controlPoint2: CGPoint(x: 94, y: 126))
                outer.addCurve(to: CGPoint(x: 26, y: 80), controlPoint1: CGPoint(x: 50, y: 126), controlPoint2: CGPoint(x: 32, y: 108))
                outer.addCurve(to: CGPoint(x: 72, y: 16), controlPoint1: CGPoint(x: 18, y: 56), controlPoint2: CGPoint(x: 42, y: 34))
                outer.close()
                outer.fill()

                // Inner eclipse cutout leaving sweeping crescent horns
                cg.setBlendMode(.clear)
                let cutout = UIBezierPath()
                cutout.move(to: CGPoint(x: 72, y: 40))
                cutout.addCurve(to: CGPoint(x: 100, y: 80), controlPoint1: CGPoint(x: 92, y: 52), controlPoint2: CGPoint(x: 104, y: 66))
                cutout.addCurve(to: CGPoint(x: 72, y: 108), controlPoint1: CGPoint(x: 96, y: 98), controlPoint2: CGPoint(x: 86, y: 108))
                cutout.addCurve(to: CGPoint(x: 44, y: 80), controlPoint1: CGPoint(x: 58, y: 108), controlPoint2: CGPoint(x: 48, y: 98))
                cutout.addCurve(to: CGPoint(x: 72, y: 40), controlPoint1: CGPoint(x: 40, y: 66), controlPoint2: CGPoint(x: 52, y: 52))
                cutout.close()
                cutout.fill()
                cg.setBlendMode(.normal)

                // Razor-sharp inner Shadow Diamond core floating inside the eclipse
                let core = UIBezierPath()
                core.move(to: CGPoint(x: 72, y: 52))
                core.addLine(to: CGPoint(x: 88, y: 78))
                core.addLine(to: CGPoint(x: 72, y: 100))
                core.addLine(to: CGPoint(x: 56, y: 78))
                core.close()
                core.fill()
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

private final class DuelControlPrefObserver {
    var token: NSObjectProtocol?
    func invalidate() {
        if let token {
            NotificationCenter.default.removeObserver(token)
            self.token = nil
        }
    }
    deinit {
        if let token {
            NotificationCenter.default.removeObserver(token)
        }
    }
}
