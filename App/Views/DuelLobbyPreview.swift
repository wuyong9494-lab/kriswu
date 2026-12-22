import SwiftUI
import SceneKit
import UIKit
import simd

/// Display-only values copied from an already verified catalog. This never owns
/// the catalog's motion tracks, character models or their resource manager.
struct DuelLobbyIdentitySnapshot: Equatable, Sendable {
    struct Identity: Equatable, Sendable {
        let profileID: String
        let bodyID: String
        let weaponID: String
        let title: String
        let weaponTitle: String
        let hasDirectionalAttacks: Bool
        let hasHeavy: Bool

        var skillHelp: String {
            if profileID == "wuyong_erlang" {
                return "天律长枪：方向攻击与长按重击；远程键冥想或飞剑，光能满时进入金身。金身技能：下踏击、前开山斧、后天眼、上裂地枪；附加键召犬或终末裁决。"
            }
            let attack = hasDirectionalAttacks ? "配合摇杆施放方向攻击" : "点击武器键攻击"
            return weaponTitle + "：" + attack + (hasHeavy ? "；长按武器键重击。" : "。")
        }
    }

    var displaysSerpentPersonalHead: Bool?
    let byHero: [DuelGame.Hero: Identity]
    let unavailableReasons: [DuelGame.Hero: String]

    /// A display projection only; this cannot load a character or authorize a
    /// combat catalog. Production projections come from the verified store.
    init(displayIdentities: [DuelGame.Hero: Identity],
         unavailableReasons: [DuelGame.Hero: String] = [:]) {
        byHero = displayIdentities
        self.unavailableReasons = unavailableReasons
    }

    func intendedIdentity(for hero: DuelGame.Hero) -> Identity? {
        guard unavailableReasons[hero] == nil, let identity = byHero[hero],
              hero.characterIdentity.matches(hero: hero, profileID: identity.profileID,
                  bodyID: identity.bodyID, weaponID: identity.weaponID) else { return nil }
        return identity
    }

    func unavailableMessage(for hero: DuelGame.Hero) -> String? {
        if let reason = unavailableReasons[hero] { return reason }
        return intendedIdentity(for: hero) == nil ? "专属角色资源尚未就绪" : nil
    }

    init(verifiedCatalog catalog: DuelWeaponCatalog) { self.init(verifiedProfiles: catalog.profiles) }
    init(verifiedProfiles profiles: [DuelWeaponProfile],
         unavailableReasons: [DuelGame.Hero: String] = [:]) {
        self.unavailableReasons = unavailableReasons
        let directions: [DuelWeaponCommand] = [.weaponForward, .weaponUp, .weaponDown, .weaponBack]
        byHero = profiles.reduce(into: [:]) { identities, profile in
            identities[profile.hero] = Identity(profileID: profile.id,
                bodyID: profile.bodyID, weaponID: profile.weaponID, title: profile.title,
                weaponTitle: profile.weaponTitle,
                hasDirectionalAttacks: directions.contains { profile.clip(command: $0) != nil },
                hasHeavy: profile.clip(command: .heavy) != nil)
        }
    }

    @MainActor
    init(verifiedAssets assets: DuelWeaponAssets) {
        // Raw loader diagnostics can contain private paths. Only this bounded
        // user-facing state is copied into the showroom's display projection.
        self.init(verifiedProfiles: assets.localProfiles,
                  unavailableReasons: assets.unavailableHeroes.mapValues { _ in "角色资源校验未通过" })
    }
}

/// Interactive 3D character showroom; its lightweight idle clock stops offscreen.
struct DuelLobbyPreview: UIViewRepresentable {
    let hero: DuelGame.Hero
    var stageTheme: DuelStageTheme = .sanctuary
    var headgearWorn: Bool = true
    var requiresIntendedCharacter = true
    var verifiedIndex: DuelWeaponAssetIndex? = nil
    var preparedAutumnLobby: DuelStageAsset.PreparedAutumnLobby? = nil
    var visibleRegion: CGRect? = nil
    var onCatalogIdentity: ((DuelLobbyIdentitySnapshot) -> Void)? = nil
    var onSelectedHero: ((DuelGame.Hero?) -> Void)? = nil

    func makeCoordinator() -> Coordinator { Coordinator() }
    func makeUIView(context: Context) -> DuelLobbySceneView {
        let view = DuelLobbySceneView(hero: hero, stageTheme: stageTheme, requiresIntendedCharacter: requiresIntendedCharacter,
                                     verifiedIndex: verifiedIndex, preparedAutumnLobby: preparedAutumnLobby)
        view.setHeadgearWorn(headgearWorn, animated: false)
        view.isHidden = requiresIntendedCharacter && view.selectedHero != hero
        context.coordinator.update(view.catalogIdentity, onChange: onCatalogIdentity)
        context.coordinator.updateSelection(view.selectedHero, onChange: onSelectedHero)
        return view
    }
    func updateUIView(_ view: DuelLobbySceneView, context: Context) {
        view.setVisibleRegion(visibleRegion)
        view.setStageTheme(stageTheme)
        view.select(hero)
        view.setHeadgearWorn(headgearWorn, animated: true)
        view.isHidden = requiresIntendedCharacter && view.selectedHero != hero
        context.coordinator.update(view.catalogIdentity, onChange: onCatalogIdentity)
        context.coordinator.updateSelection(view.selectedHero, onChange: onSelectedHero)
    }
    static func dismantleUIView(_ view: DuelLobbySceneView, coordinator: Coordinator) {
        coordinator.invalidate()
        view.shutdown()
    }

    @MainActor
    final class Coordinator {
        private var onChange: ((DuelLobbyIdentitySnapshot) -> Void)?
        private var published: DuelLobbyIdentitySnapshot?
        private var pending: DuelLobbyIdentitySnapshot?
        private var generation: UInt64 = 0
        private var invalidated = false
        private var selectionChange: ((DuelGame.Hero?) -> Void)?
        private var publishedSelection: DuelGame.Hero?
        private var pendingSelection: DuelGame.Hero?
        private var hasPublishedSelection = false
        private var selectionIsPending = false
        private var selectionGeneration: UInt64 = 0

        func updateSelection(_ hero: DuelGame.Hero?, onChange: ((DuelGame.Hero?) -> Void)?) {
            guard !invalidated else { return }
            selectionChange = onChange
            guard onChange != nil else {
                selectionGeneration &+= 1; selectionIsPending = false
                hasPublishedSelection = false
                return
            }
            guard !hasPublishedSelection || hero != publishedSelection else {
                selectionGeneration &+= 1; selectionIsPending = false
                return
            }
            guard !selectionIsPending || hero != pendingSelection else { return }
            selectionGeneration &+= 1
            let delivery = selectionGeneration
            pendingSelection = hero; selectionIsPending = true
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.invalidated, self.selectionGeneration == delivery,
                      self.selectionIsPending, let callback = self.selectionChange else { return }
                self.selectionIsPending = false
                self.publishedSelection = hero; self.hasPublishedSelection = true
                callback(hero)
            }
        }

        func update(_ snapshot: DuelLobbyIdentitySnapshot?,
                    onChange: ((DuelLobbyIdentitySnapshot) -> Void)?) {
            guard !invalidated else { return }
            self.onChange = onChange
            guard let snapshot, onChange != nil else {
                generation &+= 1; pending = nil; published = nil
                self.onChange = nil
                return
            }
            guard snapshot != published else {
                generation &+= 1; pending = nil
                return
            }
            guard snapshot != pending else { return }
            generation &+= 1
            let delivery = generation
            pending = snapshot
            // make/updateUIView run inside SwiftUI updates. Publish only after
            // that update, using the latest callback and this live coordinator.
            DispatchQueue.main.async { [weak self] in
                guard let self, !self.invalidated, self.generation == delivery,
                      self.pending == snapshot, let callback = self.onChange else { return }
                self.pending = nil; self.published = snapshot
                callback(snapshot)
            }
        }

        func invalidate() {
            invalidated = true; generation &+= 1
            pending = nil; published = nil; onChange = nil
            selectionGeneration &+= 1; selectionIsPending = false; selectionChange = nil
        }
    }
}

/// Baseline for the showroom and the native arena. Keep the showroom's light
/// levels and change only colors and rim strength with the selected scenery.
@MainActor
enum DuelFighterLook {
    static let environmentIntensity: CGFloat = 1.12
    static let exposure: CGFloat = 0.06
    static let contrast: CGFloat = 0.13
    static let saturation: CGFloat = 1.04
    static let headAmbient: CGFloat = 230
    static let headKey: CGFloat = 460
    static let headFill: CGFloat = 340
    static let headAmbientColor = UIColor(red: 0.96, green: 0.94, blue: 0.92, alpha: 1)
    static let headFillColor = UIColor(red: 0.95, green: 0.94, blue: 0.96, alpha: 1)
    static let headKeyAngles = SCNVector3(-0.24, -0.28, 0)
    static let headFillAngles = SCNVector3(-0.16, 0.30, 0)
    static let fillAngles = SCNVector3(-0.26, 0.52, 0)
    static let rimAngles = SCNVector3(-0.36, 2.55, 0)

    static func configure(_ camera: SCNCamera, for theme: DuelStageTheme) {
        camera.wantsHDR = true
        camera.wantsExposureAdaptation = false
        camera.exposureOffset = exposure
        camera.contrast = contrast
        camera.saturation = saturation
        camera.colorGrading.contents = DuelCinematicPostProcess.colorGradingLUT(for: theme)
        camera.colorGrading.intensity = 0.78
    }

    static func aimKey(_ key: SCNNode, at target: SCNVector3) {
        // Keep the showroom's light direction, while centering the arena's
        // orthographic shadow frustum on the fighting lane.
        let pitch: Float = -0.52, yaw: Float = -0.44, distance: Float = 8
        key.eulerAngles = SCNVector3(pitch, yaw, 0)
        key.position = SCNVector3(target.x + distance * sin(yaw) * cos(pitch),
                                  target.y - distance * sin(pitch),
                                  target.z + distance * cos(yaw) * cos(pitch))
    }

    struct StageLightPalette {
        let keyColor: UIColor
        let keyIntensity: CGFloat = 2150
        let fillColor: UIColor
        let fillIntensity: CGFloat = 380
        let rimColor: UIColor
        let rimIntensity: CGFloat
        let ambientColor: UIColor
        let ambientIntensity: CGFloat = 235
        let headKeyColor: UIColor
    }

    static func palette(for theme: DuelStageTheme) -> StageLightPalette {
        switch theme {
        case .sanctuary:
            // Goldilocks Ghost of Tsushima Golden-Hour Courtyard: sculpted shadows + clear face (neither overbright nor dark!)
            return StageLightPalette(
                keyColor: UIColor(red: 1.0, green: 0.87, blue: 0.64, alpha: 1),
                fillColor: UIColor(red: 0.50, green: 0.64, blue: 0.84, alpha: 1),
                rimColor: UIColor(red: 1.0, green: 0.80, blue: 0.52, alpha: 1),
                rimIntensity: 1320,
                ambientColor: UIColor(red: 0.60, green: 0.64, blue: 0.72, alpha: 1),
                headKeyColor: UIColor(red: 1.0, green: 0.91, blue: 0.78, alpha: 1)
            )
        case .bambooShrine:
            // Balanced Moonlit Emerald Bamboo Courtyard: crisp silver-moon key + misty jade fill
            return StageLightPalette(
                keyColor: UIColor(red: 0.82, green: 0.93, blue: 1.0, alpha: 1),
                fillColor: UIColor(red: 0.38, green: 0.60, blue: 0.70, alpha: 1),
                rimColor: UIColor(red: 0.62, green: 0.92, blue: 1.0, alpha: 1),
                rimIntensity: 1380,
                ambientColor: UIColor(red: 0.44, green: 0.58, blue: 0.68, alpha: 1),
                headKeyColor: UIColor(red: 0.93, green: 0.97, blue: 1.0, alpha: 1)
            )
        case .crimsonCliff:
            // Balanced Sunset Cliff: warm golden-vermilion key + twilight bounce with rich shadows
            return StageLightPalette(
                keyColor: UIColor(red: 1.0, green: 0.70, blue: 0.44, alpha: 1),
                fillColor: UIColor(red: 0.48, green: 0.44, blue: 0.66, alpha: 1),
                rimColor: UIColor(red: 1.0, green: 0.60, blue: 0.32, alpha: 1),
                rimIntensity: 1400,
                ambientColor: UIColor(red: 0.58, green: 0.46, blue: 0.46, alpha: 1),
                headKeyColor: UIColor(red: 1.0, green: 0.86, blue: 0.72, alpha: 1)
            )
        case .frostBridge:
            // Balanced Alpine Snow Bridge: clean winter light preserving white armor & snow plank grain
            return StageLightPalette(
                keyColor: UIColor(red: 0.94, green: 0.97, blue: 1.0, alpha: 1),
                fillColor: UIColor(red: 0.48, green: 0.68, blue: 0.92, alpha: 1),
                rimColor: UIColor(red: 0.80, green: 0.95, blue: 1.0, alpha: 1),
                rimIntensity: 1320,
                ambientColor: UIColor(red: 0.56, green: 0.68, blue: 0.82, alpha: 1),
                headKeyColor: UIColor(red: 0.96, green: 0.98, blue: 1.0, alpha: 1)
            )
        }
    }
}

@MainActor
final class DuelLobbySceneView: SCNView, UIGestureRecognizerDelegate {
    private let verifiedIndex: DuelWeaponAssetIndex?
    private let requiresIntendedCharacter: Bool
    private var lastRequestedHero: DuelGame.Hero?
    private(set) var selectedHero: DuelGame.Hero?
    private(set) var catalogIdentity: DuelLobbyIdentitySnapshot?
    private var stage: DuelStageAsset?
    private var character: DuelCharacterAsset?
    private var originalCharacter: DuelOriginalRigAsset?
    private var cascadeurCharacter: DuelCascadeurCharacterInstance?
    private var cascadeurLoadTask: Task<Void, Never>?
    private var sanctuaryStageTask: Task<Void, Never>?
    private var activeStageTheme: DuelStageTheme
    private var stageBackdropNode: SCNNode?
    private var characterRoot: SCNNode?
    private var weaponAssets: DuelWeaponAssets?
    private var equippedActor: DuelWeaponCharacterInstance?
    private var equippedIdle: DuelWeaponClip?
    private var desiredHeadgearWorn = true
    private var idleDriver: CADisplayLink?
    private var idleTick = 0
    private var flourishRemainingTicks = 0
    private static let flourishDurationTicks = 44
    private var lastIdleTime: CFTimeInterval?
    private var accumulatedIdleTime: CFTimeInterval = 0
    private(set) var yaw: Float = .pi
    static let defaultZoom: Float = 0.75
    private(set) var zoom: Float = DuelLobbySceneView.defaultZoom
    private var cameraNode: SCNNode?
    private var keyLightNode: SCNNode?
    private var ambientLightNode: SCNNode?
    private var fillLightNode: SCNNode?
    private var rimLightNode: SCNNode?
    private var headKeyLightNode: SCNNode?
    private let showroomCenter = SCNVector3(4.7, 0.85, -0.35)
    private(set) var visibleRegion: CGRect?
    private(set) var framing: DuelLobbyFraming?
    private(set) var showroomFrameCount = 0
    /// Host showroom placement only. The verified pedestal's highest point is
    /// -0.1182284; corrected equipped idle soles reach -0.0038394 relative to
    /// their root after the unchanged source lift. This baseline clears both.
    private static let equippedPedestalBaselineY: Float = -0.113

    private func showroomBaseline(for actor: DuelWeaponCharacterInstance) -> Float {
        // Do not apply an asset-specific support correction to a missing stage,
        // legacy character, or a future export with different geometry.
        guard let stage, case .autumnLobby = stage.kind else { return -0.14 }
        switch actor.asset.profile.sha256 {
        case "5a1a64c9986b0d5284a7986efc1589dbfc1f00f91ac9477cdae45930612ac553",
             "9ff998118a69b1d089694e97b2623cf6d6fb81e64451a8462dddaff756b6a09f":
            return Self.equippedPedestalBaselineY
        default: return -0.14
        }
    }

    private static func lobbySkyColor(for theme: DuelStageTheme) -> UIColor {
        switch theme {
        case .sanctuary: return UIColor(red: 0.68, green: 0.72, blue: 0.78, alpha: 1)
        case .bambooShrine: return UIColor(red: 0.22, green: 0.34, blue: 0.44, alpha: 1)
        case .crimsonCliff: return UIColor(red: 0.58, green: 0.32, blue: 0.24, alpha: 1)
        case .frostBridge: return UIColor(red: 0.64, green: 0.76, blue: 0.86, alpha: 1)
        }
    }

    // Direct renderer fixtures may exercise historical exports. The production
    // representable always supplies its explicit source-character requirement.
    init(hero: DuelGame.Hero, stageTheme: DuelStageTheme = .sanctuary, requiresIntendedCharacter: Bool = false,
         verifiedIndex: DuelWeaponAssetIndex? = nil, preparedAutumnLobby: DuelStageAsset.PreparedAutumnLobby? = nil) {
        self.activeStageTheme = stageTheme
        self.verifiedIndex = verifiedIndex
        self.requiresIntendedCharacter = requiresIntendedCharacter
        super.init(frame: .zero, options: nil)
        let sky = Self.lobbySkyColor(for: stageTheme)
        backgroundColor = UIColor(red: 0.14, green: 0.15, blue: 0.18, alpha: 1)
        antialiasingMode = .multisampling2X
        rendersContinuously = false; isPlaying = false; isUserInteractionEnabled = true
        isAccessibilityElement = false; accessibilityElementsHidden = true
        let world = SCNScene(); scene = world
        if let preparedAutumnLobby {
            stage = try? DuelStageAsset(preparedAutumnLobby: preparedAutumnLobby)
        } else if let url = DuelStageAsset.bundledURL(for: .autumnLobby) {
            stage = try? DuelStageAsset(url: url, kind: .autumnLobby)
        }
        if let stage {
            world.rootNode.addChildNode(stage.makeRoot())
        } else {
            backgroundColor = sky
            world.background.contents = sky
            world.fogColor = sky
            world.fogStartDistance = 24.0
            world.fogEndDistance = 78.0
            world.fogDensityExponent = 1.0
            loadStageBackdrop(theme: stageTheme, into: world)
        }
        let camera = SCNNode(); camera.camera = SCNCamera()
        camera.camera?.projectionDirection = .vertical; camera.camera?.fieldOfView = CGFloat(DuelLobbyFraming.verticalFieldOfView)
        camera.camera?.zNear = 0.05; camera.camera?.zFar = 100
        camera.position = SCNVector3(5, 1.6, 4.8)
        camera.look(at: SCNVector3(4.7, 0.85, -0.35))
        world.rootNode.addChildNode(camera); pointOfView = camera; cameraNode = camera
        let rotate = UIPanGestureRecognizer(target: self, action: #selector(rotateCharacter(_:)))
        rotate.maximumNumberOfTouches = 1
        rotate.delegate = self
        addGestureRecognizer(rotate)
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoomCharacter(_:)))
        pinch.delegate = self
        addGestureRecognizer(pinch)
        let tap = UITapGestureRecognizer(target: self, action: #selector(flourishCharacter(_:)))
        tap.numberOfTapsRequired = 1
        tap.require(toFail: rotate)
        addGestureRecognizer(tap)
        if let envURL = DuelEnvironmentAssetCache.bundledHDRURL(named: stageTheme.hdrResourceName)
            ?? DuelEnvironmentAssetCache.bundledHDRURL(named: "DuelEnv_Sunlit") {
            world.lightingEnvironment.contents = envURL
            world.lightingEnvironment.intensity = DuelFighterLook.environmentIntensity
        }
        if let cam = cameraNode?.camera {
            DuelFighterLook.configure(cam, for: stageTheme)
            cam.bloomIntensity = 0.15
            cam.bloomThreshold = 1.32
            cam.bloomBlurRadius = 4.6
            cam.vignettingPower = 1.18
            cam.vignettingIntensity = 0.24
            if stage == nil {
                cam.wantsDepthOfField = false
            }
        }
        let palette = DuelFighterLook.palette(for: stageTheme)
        let ambient = SCNNode(); ambient.light = SCNLight(); ambient.light?.type = .ambient
        ambient.light?.intensity = palette.ambientIntensity
        ambient.light?.color = palette.ambientColor
        ambient.light?.categoryBitMask = DuelLightingCategory.world
        world.rootNode.addChildNode(ambient); ambientLightNode = ambient
        let key = SCNNode(); key.light = SCNLight(); key.light?.type = .directional
        key.light?.intensity = palette.keyIntensity; key.light?.color = palette.keyColor
        key.light?.categoryBitMask = DuelLightingCategory.world
        if stage == nil {
            key.light?.castsShadow = true
            key.light?.shadowMode = .forward
            key.light?.shadowMapSize = CGSize(width: 1024, height: 1024)
            key.light?.shadowSampleCount = 2
            key.light?.shadowRadius = 2.6
            key.light?.shadowBias = 0.10
            key.light?.shadowColor = UIColor(red: 0.05, green: 0.07, blue: 0.13, alpha: 0.52)
            key.light?.automaticallyAdjustsShadowProjection = false
            key.light?.orthographicScale = 3.6
            key.light?.zNear = 1.0
            key.light?.zFar = 22.0
        }
        DuelFighterLook.aimKey(key, at: SCNVector3(4.7, 0.8, -0.35))
        world.rootNode.addChildNode(key); keyLightNode = key

        // Balanced portrait lights so all 4 real faces keep clear features AND natural cheekbone modeling!
        let headAmbient = SCNNode(); headAmbient.light = SCNLight(); headAmbient.light?.type = .ambient
        headAmbient.light?.intensity = DuelFighterLook.headAmbient
        headAmbient.light?.color = DuelFighterLook.headAmbientColor
        headAmbient.light?.categoryBitMask = DuelLightingCategory.characterHead
        world.rootNode.addChildNode(headAmbient)

        let headKey = SCNNode(); headKey.light = SCNLight(); headKey.light?.type = .directional
        headKey.light?.castsShadow = false
        headKey.light?.intensity = DuelFighterLook.headKey
        headKey.light?.color = palette.headKeyColor
        headKey.light?.categoryBitMask = DuelLightingCategory.characterHead
        headKey.eulerAngles = DuelFighterLook.headKeyAngles
        world.rootNode.addChildNode(headKey); headKeyLightNode = headKey

        let headFill = SCNNode(); headFill.light = SCNLight(); headFill.light?.type = .directional
        headFill.light?.castsShadow = false
        headFill.light?.intensity = DuelFighterLook.headFill
        headFill.light?.color = DuelFighterLook.headFillColor
        headFill.light?.categoryBitMask = DuelLightingCategory.characterHead
        headFill.eulerAngles = DuelFighterLook.headFillAngles
        world.rootNode.addChildNode(headFill)

        let rim = SCNNode(); rim.light = SCNLight(); rim.light?.type = .directional
        rim.light?.intensity = palette.rimIntensity; rim.light?.color = palette.rimColor
        rim.light?.categoryBitMask = DuelLightingCategory.world
        rim.eulerAngles = DuelFighterLook.rimAngles; world.rootNode.addChildNode(rim); rimLightNode = rim
        let fill = SCNNode(); fill.light = SCNLight(); fill.light?.type = .directional
        // Restrained cool sky-bounce fill preserves 3D armor depth without highlight blowout or shadow crush!
        fill.light?.intensity = palette.fillIntensity; fill.light?.color = palette.fillColor
        fill.light?.categoryBitMask = DuelLightingCategory.world
        fill.eulerAngles = DuelFighterLook.fillAngles; world.rootNode.addChildNode(fill); fillLightNode = fill
        for name in [UIScreen.didConnectNotification, UIScreen.didDisconnectNotification,
                     UIScreen.modeDidChangeNotification, UIScreen.capturedDidChangeNotification] {
            NotificationCenter.default.addObserver(self, selector: #selector(updateDisplayBudget), name: name, object: nil)
        }
        NotificationCenter.default.addObserver(self, selector: #selector(backgrounded),
            name: UIApplication.willResignActiveNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(foregrounded),
            name: UIApplication.didBecomeActiveNotification, object: nil)
        select(hero)
    }

    func setStageTheme(_ theme: DuelStageTheme) {
        guard theme != activeStageTheme, let liveScene = scene else { return }
        activeStageTheme = theme
        if stage == nil {
            let sky = Self.lobbySkyColor(for: theme)
            backgroundColor = sky
            liveScene.background.contents = sky
            liveScene.fogColor = sky
            loadStageBackdrop(theme: theme, into: liveScene)
        }
        let palette = DuelFighterLook.palette(for: theme)
        ambientLightNode?.light?.color = palette.ambientColor
        ambientLightNode?.light?.intensity = palette.ambientIntensity
        keyLightNode?.light?.color = palette.keyColor
        keyLightNode?.light?.intensity = palette.keyIntensity
        fillLightNode?.light?.color = palette.fillColor
        fillLightNode?.light?.intensity = palette.fillIntensity
        rimLightNode?.light?.color = palette.rimColor
        rimLightNode?.light?.intensity = palette.rimIntensity
        headKeyLightNode?.light?.color = palette.headKeyColor
        if let envURL = DuelEnvironmentAssetCache.bundledHDRURL(named: theme.hdrResourceName)
            ?? DuelEnvironmentAssetCache.bundledHDRURL(named: "DuelEnv_Sunlit") {
            liveScene.lightingEnvironment.contents = envURL
        }
        if let camera = cameraNode?.camera {
            DuelFighterLook.configure(camera, for: theme)
        }
        setNeedsDisplay()
    }

    private func loadStageBackdrop(theme: DuelStageTheme, into world: SCNScene) {
        sanctuaryStageTask?.cancel()
        sanctuaryStageTask = nil
        if let preloaded = DuelEnvironmentAssetCache.preloadedStage(theme: theme) {
            attachSanctuaryBackdrop(preloaded, to: world)
        } else {
            sanctuaryStageTask = Task { @MainActor [weak self] in
                guard let model = await DuelEnvironmentAssetCache.loadStageAsync(theme: theme),
                      let self, !Task.isCancelled, self.activeStageTheme == theme,
                      let liveScene = self.scene else { return }
                self.attachSanctuaryBackdrop(model, to: liveScene)
                self.setNeedsDisplay()
            }
        }
    }

    private func attachSanctuaryBackdrop(_ model: GLTFModel, to world: SCNScene) {
        stageBackdropNode?.removeFromParentNode()
        stageBackdropNode = nil
        let inst = model.instantiate()
        inst.root.name = "duel.lobby.sanctuary"
        DuelEnvironmentAssetCache.applyStagePBRCalibration(to: inst.root, theme: activeStageTheme)
        inst.root.enumerateHierarchy { node, _ in
            let nm = (node.name ?? "").lowercased()
            node.castsShadow = nm.contains("ruinsstone") || nm.contains("brazieriron") || nm.contains("toriigate")
            node.categoryBitMask = DuelLightingCategory.world
        }
        DuelCinematicPostProcess.attachBrazierFires(to: inst.root, theme: activeStageTheme)
        // Practical stage accent lights in the lobby matching combat braziers/lanterns!
        let practicalColor: UIColor
        let practicalIntensity: CGFloat
        let practicalPositions: [SCNVector3]
        switch activeStageTheme {
        case .sanctuary:
            practicalColor = UIColor(red: 1.0, green: 0.56, blue: 0.16, alpha: 1)
            practicalIntensity = 185
            practicalPositions = [SCNVector3(2.25, 1.48, -3.12), SCNVector3(7.75, 1.48, -3.12)]
        case .bambooShrine:
            practicalColor = UIColor(red: 1.0, green: 0.68, blue: 0.28, alpha: 1)
            practicalIntensity = 190
            practicalPositions = [SCNVector3(2.10, 1.45, -3.05), SCNVector3(7.90, 1.45, -3.05)]
        case .crimsonCliff:
            practicalColor = UIColor(red: 1.0, green: 0.38, blue: 0.10, alpha: 1)
            practicalIntensity = 250
            practicalPositions = [SCNVector3(2.15, 1.48, -3.45), SCNVector3(7.85, 1.48, -3.45)]
        case .frostBridge:
            practicalColor = UIColor(red: 0.56, green: 0.90, blue: 1.0, alpha: 1)
            practicalIntensity = 175
            practicalPositions = [SCNVector3(2.10, 2.42, -2.25), SCNVector3(7.90, 2.42, -2.25)]
        }
        for pos in practicalPositions {
            let lamp = SCNNode()
            let lt = SCNLight()
            lt.type = .omni
            lt.color = practicalColor
            lt.intensity = practicalIntensity
            lt.attenuationStartDistance = 0.35
            lt.attenuationEndDistance = 5.2
            lt.categoryBitMask = DuelLightingCategory.world
            lamp.light = lt
            lamp.position = pos
            inst.root.addChildNode(lamp)
        }
        let atmoNode = SCNNode()
        atmoNode.position = SCNVector3(5.0, 2.2, -1.4)
        atmoNode.addParticleSystem(DuelCinematicPostProcess.makeStageAtmosphereEmitter(theme: activeStageTheme))
        inst.root.addChildNode(atmoNode)
        world.rootNode.addChildNode(inst.root)
        stageBackdropNode = inst.root
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        updateDisplayBudget()
        updateCameraFraming()
    }

    func setVisibleRegion(_ region: CGRect?) {
        guard visibleRegion != region else { return }
        visibleRegion = region
        updateCameraFraming()
    }

    private func updateCameraFraming() {
        guard let cameraNode, let camera = cameraNode.camera else { return }
        let region = visibleRegion ?? CGRect(x: 0, y: 0, width: 1, height: 1)
        let rect = CGRect(x: region.minX * bounds.width, y: region.minY * bounds.height,
                          width: region.width * bounds.width, height: region.height * bounds.height)
        guard let fit = DuelLobbyFraming(size: bounds.size, visibleRect: rect, zoom: Double(zoom)) else { return }
        framing = fit
        cameraNode.position = SCNVector3(Float(fit.position.x), Float(fit.position.y), Float(fit.position.z))
        cameraNode.look(at: showroomCenter)
        equippedActor?.materialBinding?.update(viewTransform: simd_inverse(cameraNode.simdWorldTransform))
        camera.fieldOfView = CGFloat(fit.verticalFieldOfViewDegrees)
        // A perspective lens shift changes composition, not the physical eye.
        // Both landscape fitting and stacked-preview zoom must remain in front
        // of the verified lobby's opaque foreground rail.
        let near: Float = 0.05, far: Float = 100
        var projection = SCNMatrix4Identity
        projection.m11 = Float(1 / (fit.verticalTangent * Double(bounds.width / bounds.height)))
        projection.m22 = Float(1 / fit.verticalTangent)
        projection.m31 = -Float(fit.projectionOffset.x)
        projection.m32 = -Float(fit.projectionOffset.y)
        projection.m33 = -(far + near) / (far - near)
        projection.m34 = -1
        projection.m43 = -(2 * far * near) / (far - near)
        projection.m44 = 0
        camera.projectionTransform = projection
        setNeedsDisplay()
    }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        updateDisplayBudget()
        if window == nil { stopIdle() } else { startIdle() }
    }
    override var isHidden: Bool {
        didSet {
            guard isHidden != oldValue else { return }
            if isHidden { stopIdle() } else { startIdle() }
        }
    }
    @objc private func updateDisplayBudget() {
        guard scene != nil, let screen = window?.screen else { return }
        let external = window?.windowScene?.session.role == .windowExternalDisplayNonInteractive
        let mirrored = UIScreen.screens.contains { $0.mirrored === screen }
        let casting = DuelDisplayRenderBudget.isCasting(
            externalDisplay: external, mirrored: mirrored, screenCaptured: screen.isCaptured
        )
        guard let budget = DuelDisplayRenderBudget(size: bounds.size,
            screenScale: screen.scale, casting: casting) else { return }
        if contentScaleFactor != budget.scale { contentScaleFactor = budget.scale }
        let aa: SCNAntialiasingMode = budget.samples == 1 ? .none : .multisampling2X
        if antialiasingMode != aa { antialiasingMode = aa }
        if let cam = cameraNode?.camera {
            cam.wantsDepthOfField = false
            cam.bloomIntensity = budget.allowsBloom ? 0.22 : 0.0
        }
        if stage == nil, let keyLight = keyLightNode?.light {
            let dim = CGFloat(casting ? budget.shadowMapDimension : min(budget.shadowMapDimension, DuelPerformanceGovernor.shared.profile.shadowMapDimension))
            let target = CGSize(width: dim, height: dim)
            if keyLight.shadowMapSize != target { keyLight.shadowMapSize = target }
            let samples = min(budget.shadowSampleCount, 2)
            if keyLight.shadowSampleCount != samples {
                keyLight.shadowSampleCount = samples
            }
        }
    }
    @MainActor
    private final class IdleLinkProxy: NSObject {
        weak var owner: DuelLobbySceneView?
        init(_ owner: DuelLobbySceneView) { self.owner = owner }
        @objc func tick(_ link: CADisplayLink) {
            guard let owner else {
                link.invalidate()
                return
            }
            owner.advanceIdle(link)
        }
    }

    deinit {
        NotificationCenter.default.removeObserver(self)
    }

    @objc private func backgrounded() { stopIdle() }
    @objc private func foregrounded() { updateDisplayBudget(); startIdle() }
    private func startIdle() {
        guard !isHidden, window != nil, UIApplication.shared.applicationState == .active,
              (equippedActor != nil || cascadeurCharacter != nil), idleDriver == nil else { return }
        let driver = CADisplayLink(target: IdleLinkProxy(self), selector: #selector(IdleLinkProxy.tick(_:)))
        // Silky 60fps Ghost of Tsushima live title courtyard!
        driver.preferredFrameRateRange = CAFrameRateRange(minimum: 30, maximum: 60, preferred: 60)
        driver.add(to: .main, forMode: .common)
        idleDriver = driver
        lastIdleTime = nil
    }
    private func stopIdle() {
        idleDriver?.invalidate(); idleDriver = nil
        lastIdleTime = nil; accumulatedIdleTime = 0
    }
    private func advanceIdle(_ link: CADisplayLink) {
        guard !isHidden, (equippedActor != nil && equippedIdle != nil) || cascadeurCharacter != nil else { return }
        defer { lastIdleTime = link.timestamp }
        guard let lastIdleTime else { return }
        accumulatedIdleTime += min(0.1, max(0, link.timestamp - lastIdleTime))
        let steps = Int(accumulatedIdleTime * 60)
        guard steps > 0 else { return }
        accumulatedIdleTime -= Double(steps) / 60
        renderIdle(at: idleTick + steps)
    }
    /// One source sample per simulation tick; also updates sole clearance.
    /// Keeping this deterministic makes the showroom animation testable.
    func renderIdle(at tick: Int) {
        if let cascadeur = cascadeurCharacter {
            let period = max(60, cascadeur.idlePeriodTicks)
            if flourishRemainingTicks > 0 {
                let elapsed = Self.flourishDurationTicks - flourishRemainingTicks
                let progress = Float(elapsed) / Float(max(1, Self.flourishDurationTicks))
                cascadeur.applyShowroomFlourish(progress: progress, idleProgress: Float(idleTick) / Float(period))
                flourishRemainingTicks = max(0, flourishRemainingTicks - 1)
                idleTick = tick % period
            } else {
                idleTick = tick % period
                cascadeur.applyShowroomIdle(progress: Float(idleTick) / Float(period), lobbyLift: 0)
            }
            cascadeur.root.position = SCNVector3(4.7, 0.015, -0.35)
            // Subtle living warrior weight-shift & breathing poise (keeps hero grounded and alive in showroom!)
            let breathPhase = Float(showroomFrameCount) * 0.032
            let weightSwayZ = sin(breathPhase * 0.55) * 0.014
            let poiseYaw = sin(breathPhase * 0.35) * 0.022
            cascadeur.root.eulerAngles = SCNVector3(
                sin(breathPhase) * 0.008,
                yaw + poiseYaw,
                weightSwayZ
            )
            cascadeur.clampShowroomGround(targetY: 0)
            // Subtle living Ghost of Tsushima title-screen camera breathing drift
            if let fit = framing, let camNode = cameraNode {
                let phase = Float(showroomFrameCount) * 0.012
                camNode.position = SCNVector3(
                    Float(fit.position.x) + sin(phase) * 0.048,
                    Float(fit.position.y) + sin(phase * 0.65) * 0.022,
                    Float(fit.position.z) + cos(phase * 0.5) * 0.032
                )
                camNode.look(at: showroomCenter)
            }
            showroomFrameCount += 1
            setNeedsDisplay()
            return
        }
        guard let actor = equippedActor, let idle = equippedIdle else { return }
        idleTick = tick % max(1, idle.ticks)
        let phase = idle.phase(at: idleTick)
        let lift = idle.tracks.lift(phase: phase)
        actor.apply(.init(clip: idle.name, tick: idleTick, duration: idle.ticks,
                          groundLift: lift))
        actor.instance.root.position.y = showroomBaseline(for: actor) + Float(lift)
        showroomFrameCount += 1
        setNeedsDisplay()
    }
    /// A vertical gesture belongs to the enclosing SwiftUI ScrollView.
    /// Otherwise the SceneKit pan eats the swipe and hides the practice button.
    static func acceptsHorizontalPan(_ movement: CGPoint) -> Bool {
        abs(movement.x) > abs(movement.y) * 1.15 && abs(movement.x) > 1
    }
    override func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
        guard let pan = gestureRecognizer as? UIPanGestureRecognizer else { return true }
        return Self.acceptsHorizontalPan(pan.translation(in: self))
    }
    func gestureRecognizer(_ gestureRecognizer: UIGestureRecognizer,
                           shouldRecognizeSimultaneouslyWith otherGestureRecognizer: UIGestureRecognizer) -> Bool {
        gestureRecognizer is UIPinchGestureRecognizer &&
            otherGestureRecognizer is UIPanGestureRecognizer
    }
    func rotatePreview(by amount: Float) {
        guard amount.isFinite else { return }
        yaw += amount
        characterRoot?.eulerAngles.y = yaw
        setNeedsDisplay()
    }
    func scalePreview(by factor: Float) {
        guard cameraNode != nil, factor.isFinite, factor > 0 else { return }
        zoom = min(1.5, max(0.7, zoom / factor))
        updateCameraFraming()
    }
    @objc private func rotateCharacter(_ gesture: UIPanGestureRecognizer) {
        let translation = gesture.translation(in: self)
        gesture.setTranslation(.zero, in: self)
        rotatePreview(by: Float(translation.x) * 0.008)
    }
    @objc private func zoomCharacter(_ gesture: UIPinchGestureRecognizer) {
        scalePreview(by: Float(gesture.scale))
        gesture.scale = 1
    }
    @objc private func flourishCharacter(_ gesture: UITapGestureRecognizer) {
        guard cascadeurCharacter != nil, flourishRemainingTicks == 0 else { return }
        flourishRemainingTicks = Self.flourishDurationTicks
        DuelOriginalSound.shared.playOnDemand(.bladeWhooshLight)
        DuelHapticsEngine.shared.play(.uiTick)
        setNeedsDisplay()
    }

    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }

    func setHeadgearWorn(_ worn: Bool, animated: Bool = true) {
        if desiredHeadgearWorn == worn && animated { return }
        desiredHeadgearWorn = worn
        cascadeurCharacter?.setHeadgearVisible(worn, animated: animated)
        setNeedsDisplay()
    }

    func select(_ hero: DuelGame.Hero) {
        guard let scene, hero != lastRequestedHero else { return }
        lastRequestedHero = hero
        guard hero != selectedHero else { return }

        // Prepare the new, fully posed scene node before touching the visible
        // character, its camera state or its idle driver. A missing profile,
        // damaged model or failed decode must leave the current portrait intact.
        var nextRoot: SCNNode?
        var nextWeaponAssets: DuelWeaponAssets?
        var nextEquippedActor: DuelWeaponCharacterInstance?
        var nextEquippedIdle: DuelWeaponClip?
        var nextOriginal: DuelOriginalRigAsset?
        var nextCascadeur: DuelCascadeurCharacterInstance?
        var nextCharacter: DuelCharacterAsset?

        if requiresIntendedCharacter ||
            (!ProcessInfo.processInfo.arguments.contains("-duel-legacy-controls") &&
             DuelWeaponAssets.catalogURL() != nil) {
            do {
                let assets: DuelWeaponAssets
                if let weaponAssets { assets = weaponAssets }
                else if let verifiedIndex { assets = try DuelWeaponAssets(verifiedIndex: verifiedIndex, purpose: .showroom) }
                else { assets = try DuelWeaponAssets(purpose: .showroom) }
                // Publish the verified roster even when the initial selection
                // is absent, so another ready person can still be selected.
                weaponAssets = assets
                catalogIdentity = DuelLobbyIdentitySnapshot(verifiedAssets: assets)
                guard !requiresIntendedCharacter ||
                        assets.localProfiles.contains(where: { $0.hero == hero && $0.isIntendedCharacter }) else { return }
                let asset = try assets.character(for: hero)
                guard let idle = asset.profile.clip(role: "idle") else { return }
                let actor = DuelWeaponCharacterInstance(asset, environment: .autumn)
                let lift = idle.tracks.lift(phase: 0)
                actor.apply(.init(clip: idle.name, tick: 0,
                                  duration: idle.ticks, groundLift: lift))
                actor.instance.root.position = SCNVector3(4.7, showroomBaseline(for: actor) + Float(lift), -0.35)
                actor.instance.root.eulerAngles.y = .pi
                nextRoot = actor.instance.root
                nextWeaponAssets = assets
                nextEquippedActor = actor
                nextEquippedIdle = idle
            } catch {
                // character(for:) can discover a damaged GLB after the lighter
                // catalog stage. Publish that failure instead of leaving a
                // stale selectable identity and an endless preparation label.
                if let weaponAssets {
                    catalogIdentity = DuelLobbyIdentitySnapshot(verifiedAssets: weaponAssets)
                } else {
                    let reasons = Dictionary(uniqueKeysWithValues: DuelGame.Hero.allCases.map {
                        ($0, "大厅资源未能载入，请返回后重试")
                    })
                    catalogIdentity = DuelLobbyIdentitySnapshot(displayIdentities: [:], unavailableReasons: reasons)
                }
                return
            }
        } else if DuelCascadeurCharacterAsset.bundledURL(for: hero) != nil {
            let initialYaw: Float = {
                switch hero {
                case .wuYong: return 0.68
                case .gale: return 0.48
                case .ember: return 0.32
                case .liu: return 0.26
                }
            }()
            cascadeurLoadTask?.cancel()
            cascadeurLoadTask = nil
            if let cached = DuelCascadeurCharacterAsset.cached(for: hero) {
                DuelProceduralVFXAssets.startPrewarm()
                let actor = DuelCascadeurCharacterInstance(cached)
                actor.applyShowroomIdle(progress: 0, lobbyLift: 0)
                actor.setHeadgearVisible(desiredHeadgearWorn, animated: false)
                actor.root.position = SCNVector3(4.7, 0.015, -0.35)
                actor.root.eulerAngles.y = initialYaw
                actor.clampShowroomGround(targetY: 0)
                nextRoot = actor.root
                nextCascadeur = actor
            } else {
                DuelProceduralVFXAssets.startPrewarm()
                cascadeurLoadTask = Task { @MainActor [weak self] in
                    guard let asset = await DuelCascadeurCharacterAsset.loadBundledAsync(for: hero),
                          let self, !Task.isCancelled, self.lastRequestedHero == hero,
                          let liveScene = self.scene else { return }
                    let actor = DuelCascadeurCharacterInstance(asset)
                    actor.applyShowroomIdle(progress: 0, lobbyLift: 0)
                    actor.setHeadgearVisible(self.desiredHeadgearWorn, animated: false)
                    actor.root.position = SCNVector3(4.7, 0.015, -0.35)
                    actor.root.eulerAngles.y = initialYaw
                    actor.root.name = "duel.lobby.character.\(hero.rawValue)"
                    self.stopIdle()
                    self.characterRoot?.removeFromParentNode()
                    self.characterRoot = actor.root
                    self.character = nil
                    self.originalCharacter = nil
                    self.cascadeurCharacter = actor
                    self.equippedActor = nil
                    self.equippedIdle = nil
                    self.selectedHero = hero
                    self.idleTick = 0
                    self.yaw = initialYaw
                    self.zoom = Self.defaultZoom
                    self.updateCameraFraming()
                    liveScene.rootNode.addChildNode(actor.root)
                    actor.clampShowroomGround(targetY: 0)
                    self.startIdle()
                    self.setNeedsDisplay()
                }
                return
            }
        } else if let identity = DuelOriginalRigAsset.identity(for: hero),
                  let url = DuelOriginalRigAsset.bundledURL(for: identity) {
            guard let asset = try? DuelOriginalRigAsset(url: url, identity: identity) else { return }
            let actor = DuelOriginalRigInstance(asset)
            actor.apply(.init(clip: .idle, phase: 0))
            actor.instance.root.position = SCNVector3(4.7, -0.14, -0.35)
            actor.instance.root.eulerAngles.y = .pi
            nextRoot = actor.instance.root
            nextOriginal = asset
        } else {
            guard let url = DuelCharacterAsset.bundledURL(for: hero),
                  let asset = try? DuelCharacterAsset(url: url, hero: hero) else { return }
            let instance = asset.model.instantiate()
            var pose = asset.model.restPose
            if let clip = asset.model.clips["Idle"] {
                clip.sample(at: asset.starts["Idle"] ?? 0, into: &pose)
                for i in asset.model.animated { instance.nodes[i].simdTransform = pose.transform(i) }
            }
            instance.root.position = SCNVector3(4.7, -0.14, -0.35)
            nextRoot = instance.root
            nextCharacter = asset
        }
        guard let nextRoot else { return }
        nextRoot.name = "duel.lobby.character.\(hero.rawValue)"

        // Commit a successful switch on the main actor. Detach and release the
        // retired model only after the replacement has passed preparation.
        stopIdle()
        let previousHero = selectedHero
        let previousAssets = weaponAssets
        characterRoot?.removeFromParentNode()
        characterRoot = nextRoot
        character = nextCharacter
        originalCharacter = nextOriginal
        cascadeurCharacter = nextCascadeur
        equippedActor = nextEquippedActor
        equippedIdle = nextEquippedIdle
        weaponAssets = nextWeaponAssets
        if previousAssets !== nextWeaponAssets {
            catalogIdentity = nextWeaponAssets.map { DuelLobbyIdentitySnapshot(verifiedAssets: $0) }
        }
        if let actor = nextEquippedActor, actor.asset.profile.isSerpent {
            catalogIdentity?.displaysSerpentPersonalHead = actor.displaysSerpentPersonalHead
        }
        if let previousHero { previousAssets?.releaseCharacter(for: previousHero) }
        selectedHero = hero
        let settledLobbyYaw: Float = {
            switch hero {
            case .wuYong: return 0.68
            case .gale: return 0.48
            case .ember: return 0.32
            case .liu: return 0.26
            }
        }()
        idleTick = 0; flourishRemainingTicks = 0; yaw = nextCascadeur != nil ? settledLobbyYaw : .pi; zoom = Self.defaultZoom
        updateCameraFraming()
        scene.rootNode.addChildNode(nextRoot)
        startIdle()
        setNeedsDisplay()
    }
    func shutdown() {
        // Detach resource-owning nodes even if SceneKit keeps an autoreleased
        // scene or renderer alive until the current event finishes.
        cascadeurLoadTask?.cancel()
        cascadeurLoadTask = nil
        sanctuaryStageTask?.cancel()
        sanctuaryStageTask = nil
        flourishRemainingTicks = 0
        stopIdle()
        NotificationCenter.default.removeObserver(self)
        gestureRecognizers?.forEach { removeGestureRecognizer($0) }
        scene?.rootNode.childNodes.forEach { $0.removeFromParentNode() }
        scene = nil; pointOfView = nil; stage = nil; character = nil; originalCharacter = nil; cascadeurCharacter = nil; characterRoot = nil; weaponAssets = nil; equippedActor = nil; equippedIdle = nil; cameraNode = nil; keyLightNode = nil; ambientLightNode = nil; fillLightNode = nil; rimLightNode = nil; headKeyLightNode = nil
        catalogIdentity = nil
        visibleRegion = nil; framing = nil
        rendersContinuously = false; isPlaying = false
    }
}
