import SwiftUI
import UIKit
import QuartzCore
import AVFoundation
import Combine

// One local round per attempt. Records never carry over to a different
// fighter, difficulty, or objective. Each seal belongs to the same attempt.
enum DuelCourtTrial: String, CaseIterable, Identifiable, Sendable {
    case precision, riposte, fracture
    var id: String { rawValue }
    var title: String {
        switch self {
        case .precision: return "听锋"
        case .riposte: return "回刃"
        case .fracture: return "摧势"
        }
    }
    var task: String {
        switch self {
        case .precision: return "点御弹刀 2 次，接刃不计"
        case .riposte: return "弹刀后追击命中 1 次"
        case .fracture: return "打崩对方架势 1 次"
        }
    }
    var symbol: String {
        switch self {
        case .precision: return "shield.lefthalf.filled"
        case .riposte: return "arrow.uturn.backward.circle"
        case .fracture: return "bolt.fill"
        }
    }
    var target: Int { self == .precision ? 2 : 1 }

    func progress(_ snap: DuelUnityHudSnapshot) -> Int {
        guard snap.courtRules, !snap.p1AutoPilotActive else { return 0 }
        let count: Int
        switch self {
        case .precision: count = snap.precisionP1
        case .riposte: count = snap.replyHitsP1
        case .fracture: count = snap.breakP1
        }
        return max(0, min(target, count))
    }

    func seals(_ snap: DuelUnityHudSnapshot) -> Int {
        guard snap.matchOver, snap.roundNumber == 1, snap.p1MaxHp > 0,
              progress(snap) == target else { return 0 }
        if snap.winnerIndex == 1 && snap.p2Wins == 1 { return 1 }
        guard snap.winnerIndex == 0, snap.p1Wins == 1 else { return 0 }
        return Double(snap.p1Hp) >= Double(snap.p1MaxHp) * 0.60 ? 3 : 2
    }

    private func key(_ hero: DuelGame.Hero, _ difficulty: DuelGame.Difficulty) -> String {
        "com.kriswu.bladerift.court.seals.v1.\(hero.rawValue).\(difficulty.rawValue).\(rawValue)"
    }
    func best(hero: DuelGame.Hero, difficulty: DuelGame.Difficulty,
              store: UserDefaults = .standard) -> Int {
        min(3, max(0, store.integer(forKey: key(hero, difficulty))))
    }
    @discardableResult
    func record(_ snap: DuelUnityHudSnapshot, hero: DuelGame.Hero, difficulty: DuelGame.Difficulty,
                store: UserDefaults = .standard) -> Int {
        let old = best(hero: hero, difficulty: difficulty, store: store)
        let score = seals(snap)
        if score > old { store.set(score, forKey: key(hero, difficulty)) }
        return max(old, score)
    }
}

struct DuelSetup: Identifiable {
    let id = UUID()
    let hero: DuelGame.Hero
    let difficulty: DuelGame.Difficulty
    let mode: DuelGame.Mode
    let originalWeapons: Bool
    let opponentHero: DuelGame.Hero
    let matchFormat: DuelMatchFormat
    let talents: [DuelHeroTalentLoadout]
    let squadRosters: [[DuelGame.Hero]]
    let stageTheme: DuelStageTheme
    let towerFloor: DuelRiftFloor?
    let playerRelics: [DuelRiftRelic]
    let enemyHealthBps: Int
    let enemyDamageBps: Int
    let initialPlayerHealthRatioBps: Int
    let roundsToWin: Int
    let p2ControlMode: Int
    let localPlayerSeat: Int
    let courtTrial: DuelCourtTrial?
    init(hero: DuelGame.Hero, difficulty: DuelGame.Difficulty, mode: DuelGame.Mode,
         originalWeapons: Bool = false, opponentHero: DuelGame.Hero? = nil,
         matchFormat: DuelMatchFormat = .solo1v1,
         talents: [DuelHeroTalentLoadout] = [.standard, .standard],
         squadRosters: [[DuelGame.Hero]] = [[], []],
         stageTheme: DuelStageTheme = .sanctuary,
         towerFloor: DuelRiftFloor? = nil,
         playerRelics: [DuelRiftRelic] = [],
         enemyHealthBps: Int = 10000,
         enemyDamageBps: Int = 10000,
         initialPlayerHealthRatioBps: Int = 10000,
         roundsToWin: Int = 2, p2ControlMode: Int = 0, localPlayerSeat: Int = 0,
         courtTrial: DuelCourtTrial? = nil) {
        self.opponentHero = opponentHero ?? (hero == .liu ? .ember : .liu)
        self.hero = hero; self.difficulty = difficulty; self.mode = mode; self.originalWeapons = originalWeapons
        self.matchFormat = originalWeapons ? .solo1v1 : matchFormat
        self.talents = [
            talents.indices.contains(0) ? talents[0] : .standard,
            talents.indices.contains(1) ? talents[1] : .standard
        ]
        self.squadRosters = squadRosters
        self.stageTheme = stageTheme
        self.towerFloor = towerFloor
        self.playerRelics = playerRelics
        self.enemyHealthBps = enemyHealthBps
        self.enemyDamageBps = enemyDamageBps
        self.initialPlayerHealthRatioBps = initialPlayerHealthRatioBps
        let trialAllowed = mode == .versus && matchFormat == .solo1v1 && !originalWeapons &&
            towerFloor == nil && playerRelics.isEmpty && p2ControlMode == 0 && localPlayerSeat == 0 &&
            enemyHealthBps == 10000 && enemyDamageBps == 10000 && initialPlayerHealthRatioBps == 10000
        self.courtTrial = trialAllowed ? courtTrial : nil
        self.roundsToWin = self.courtTrial == nil ? max(1, roundsToWin) : 1
        self.p2ControlMode = p2ControlMode
        self.localPlayerSeat = localPlayerSeat
    }

    static func riftTower(run: DuelRiftRunState, talents: [DuelHeroTalentLoadout]) -> DuelSetup {
        let floor = run.activeFloorSpec
        return DuelSetup(
            hero: run.hero,
            difficulty: floor.difficulty,
            mode: .versus,
            originalWeapons: false,
            opponentHero: floor.opponentHero,
            matchFormat: .solo1v1,
            talents: talents,
            squadRosters: [[], []],
            stageTheme: floor.stageTheme,
            towerFloor: floor,
            playerRelics: run.relics,
            enemyHealthBps: floor.enemyHealthBps,
            enemyDamageBps: floor.enemyDamageBps,
            initialPlayerHealthRatioBps: run.carriedHealthRatioBps,
            roundsToWin: floor.isBoss ? 2 : 1
        )
    }

    var allInvolvedHeroes: [DuelGame.Hero] {
        var set: [DuelGame.Hero] = []
        func appendUnique(_ h: DuelGame.Hero) { if !set.contains(h) { set.append(h) } }
        appendUnique(hero)
        appendUnique(opponentHero)
        if matchFormat == .squad3v3 {
            let p0 = squadRosters.indices.contains(0) && !squadRosters[0].isEmpty
                ? squadRosters[0] : DuelGame.defaultSquad(leadingWith: hero)
            let p1 = squadRosters.indices.contains(1) && !squadRosters[1].isEmpty
                ? squadRosters[1] : DuelGame.defaultSquad(leadingWith: opponentHero)
            p0.forEach(appendUnique)
            p1.forEach(appendUnique)
        }
        return set
    }

    /// True for offline 1v1 Versus, Rift Tower, Practice Dojo, and Tutorial when UnityFramework is bundled & enabled.
    /// Multiplayer, 3v3 Squad, and Legacy Original Weapons stay cleanly on the native engine.
    @MainActor
    var supportsUnityArenaRenderer: Bool {
        !originalWeapons && (mode == .versus || mode == .practice || mode == .tutorial) && matchFormat == .solo1v1
            && DuelUnityRuntime.shared.shouldUseUnityRenderer
    }
}

struct DuelDamagePopup: Equatable, Sendable {
    enum Kind: Equatable, Sendable { case normal, critical, headshot, shadow, chip }
    let id: Int
    let amount: Int
    let kind: Kind
}

struct DuelMatchStats: Equatable, Sendable {
    var maxCombo: [Int] = [0, 0]
    var criticalHits: [Int] = [0, 0]
    var guardBreaks: [Int] = [0, 0]
    var perfectParries: [Int] = [0, 0]
    var perfectEvades: [Int] = [0, 0]
    var bladeClashes: Int = 0
    var shadowDamage: [Int] = [0, 0]
    var activeComboDamage: Int = 0
    var lastComboDamage: Int = 0
}

/// Shared input mailbox and low-frequency HUD. SceneKit owns its own view lifetime.
@MainActor
final class DuelSession: ObservableObject {
    enum Driver { case offline, externalAuthoritative }
    enum PresentationFailure: Error, Equatable {
        case invalidLocalFighterIndex, invalidRoster, invalidAssets, configurationMismatch
        case notExternal, notAwaitingStart, notRunning, outOfOrderStep, reentrantPublication, closed
    }
    private enum ExternalState { case awaitingStart, starting, running, stopped }

    let setup: DuelSetup
    let driver: Driver
    /// Latched once at init so mid-match Settings changes never split-brain Viewport / HUD / Input.
    let usesUnityRenderer: Bool
    /// Host remains 0 and guest remains 1 on both devices. Never reorder game arrays.
    let localFighterIndex: Int
    let committedConfiguration: DuelNetworkStartBarrier.Configuration?
    private var externalState = ExternalState.awaitingStart
    private(set) var nextPresentationTick: UInt64 = 0
    private var authoritativeCancellationPublished = false
    private var resettingPhysicalInput = false
    private var offlinePauseEpoch: UInt64 = 0
    private var audioInterrupted = false
    private var requiresUserAudioResume = false
    private var performingUserAudioResume = false
    private var pausingOffline = false
    private var resumingOffline = false
    private var restartingOffline = false
    private var stoppingOfflineRenderer = false
    private var publishingAuthoritativeStep = false
    private var networkMountOwner: UUID?
    private var pendingNetworkPreparation: (owner: UUID, invalidated: () -> Void)?
    private(set) var game: DuelGame
    private(set) var held = Set<String>()
    private var taps: DuelGame.Buttons = []
    private var weaponInput = DuelWeaponInput()
    private var physicalInput = DuelPhysicalInput()
    var combinedStickDirection: (x: Int, y: Int) {
        let c = physicalInput.combined
        return (c.x, c.y)
    }
    private(set) var weaponAssets: DuelWeaponAssets?
    private(set) var preparedResources: DuelNetworkPreparedResources?
    private var preparedLocalPalace: DuelStageAsset.PreparedPalace?
    private var preparedSessionClaim: UUID?
    /// Remains true after release so a closed full-path session cannot fall back
    /// to a Bundle.main load when UIKit delivers a late view construction.
    private(set) var usesVerifiedPreparedResources = false
    @Published private(set) var loadError: String?
    @Published private(set) var paused = false
    @Published var showBoxes = false
    private(set) var feedback = "保持距离，观察出手"
    private(set) var shortCallout = ""
    private(set) var activeMoveCallout = ""
    struct SideBlockBadge: Equatable {
        let id: Int
        let text: String
        let isPerfect: Bool
        let isZeroChip: Bool
    }
    private(set) var sideDamagePopups: [DuelDamagePopup?] = [nil, nil]
    private(set) var sideDamagePopupHistory: [[DuelDamagePopup]] = [[], []]
    private(set) var sideBlockBadges: [SideBlockBadge?] = [nil, nil]
    private var blockBadgeUntil: [Int] = [0, 0]
    private(set) var blockPulseSerial: [Int] = [0, 0]
    private var pendingContextualThrowCommand: DuelWeaponCommand? = nil
    private var pendingPhase2Ultimate: Bool = false
    var lastShadowControlsSig: UInt64 = .max
    private(set) var displayedCombo: [Int] = [0, 0]
    private(set) var displayedComboDamage: [Int] = [0, 0]
    @Published private(set) var tutorialStep = 0
    @Published private(set) var prologueState = DuelPrologueState()
    private(set) var report = ""
    @Published var cinematicBanner = ""
    @Published var ultimateFlashColor: Color? = nil
    @Published var koResultReady = true
    private(set) var matchStats = DuelMatchStats()
    @Published private(set) var practiceDummyMode: DuelPracticeDummyMode = .stand
    @Published private(set) var practiceAutoShadow = false
    @Published private(set) var practiceInputHistory: [String] = []
    @Published private(set) var activeComboTrial: DuelComboTrialTracker? = nil
    @Published private(set) var lastFrameAdvantage: Int? = nil
    @Published private(set) var lastMoveFrameProfile: (startup: Int, active: Int, recovery: Int)? = nil
    @Published private(set) var isReplaying = false
    @Published var networkPingMilliseconds: Int? = nil
    @Published var networkReconnectCountdown: Int? = nil
    private struct HUDSnapshot: Equatable {
        let phaseTag: Int
        let timerSec: Int
        let wins0: Int
        let wins1: Int
        let hp0: Int
        let hp1: Int
        let guard0: Int
        let guard1: Int
        let energy0: Int
        let energy1: Int
        let formBits0: Int
        let formBits1: Int
        let hero0: DuelGame.Hero
        let hero1: DuelGame.Hero
        let popup0: Int
        let popup1: Int
        let blockBadge0: Int
        let blockBadge1: Int
        let blockPulse0: Int
        let blockPulse1: Int
        let combo0: Int
        let combo1: Int
        let comboDmg0: Int
        let comboDmg1: Int
        let feedback: String
        let shortCallout: String
        let activeMoveCallout: String
    }
    private var lastHUDSnapshot: HUDSnapshot?
    private let needsAccessibilityPositionRefresh: Bool = UIAccessibility.isVoiceOverRunning
        || ProcessInfo.processInfo.arguments.contains("-demo")
        || ProcessInfo.processInfo.environment["XCTestConfigurationFilePath"] != nil
    private var localMatchSeed: UInt64 = 20261107
    private var recordedInputs: [DuelGame.Input] = []
    private var replayCursor = 0
    private var frameAdvantageUntil = 0
    private var comboLingerUntil: [Int] = [0, 0]
    private var activeMoveCalloutUntil = 0
    private var lastTrackedMoveKeys: [String?] = [nil, nil]
    var hasReplayData: Bool { driver == .offline && !setup.originalWeapons && !recordedInputs.isEmpty }
    var replayProgress: Double {
        guard !recordedInputs.isEmpty else { return 0 }
        return min(1.0, Double(replayCursor) / Double(recordedInputs.count))
    }
    var hasLocalPhysicalInput: Bool {
        let c = physicalInput.combined
        return c.x != 0 || c.y != 0 || !c.actions.isEmpty || c.guardHeld || !held.isEmpty || !taps.isEmpty
    }
    var currentDirectionalInput: (x: Int, y: Int) {
        let c = physicalInput.combined
        return (c.x, c.y)
    }
    var renderPause: ((Bool) -> Void)?
    var inputReset: (() -> Void)?
    var refreshControlsReadiness: (() -> Void)?
    var didSimulateStep: ((DuelGame, Int) -> Void)?
    var didReset: (() -> Void)?
    private weak var offlineWorld: DuelWorldView?
    private weak var musicWorld: DuelWorldView?
    private var publishedSourceMusicReadiness = false

    /// A paused flag is not proof that the intended stage actually loaded.
    /// Read the current renderer every time; stale Published callbacks cannot
    /// preserve readiness after replacement, load failure or session closure.
    var sourceMusicReady: Bool {
        !ended && loadError == nil && musicWorld?.hasPreparedSourceMusicScene == true
    }
    func refreshSourceMusicReadiness(from world: DuelWorldView) {
        guard musicWorld === world else { return }
        publishSourceMusicReadinessIfChanged()
    }
    private func publishSourceMusicReadinessIfChanged() {
        let ready = sourceMusicReady
        guard publishedSourceMusicReadiness != ready else { return }
        publishedSourceMusicReadiness = ready
        objectWillChange.send()
    }
    func releaseSourceMusicWorld(_ world: DuelWorldView) {
        guard musicWorld === world else { return }
        artworkControls?.setCharacterOcclusion([])
        musicWorld = nil
        publishSourceMusicReadinessIfChanged()
    }
    private weak var offlineControls: DuelSourceControlsView?
    private weak var artworkControls: DuelSourceControlsView?

    func bindArtworkControls(_ controls: DuelSourceControlsView) {
        guard acceptsWeaponControls(controls) else { return }
        artworkControls?.setCharacterOcclusion([])
        artworkControls = controls
    }

    func updateCharacterOcclusion(_ rectangles: [CGRect], from world: DuelWorldView) {
        guard !ended, musicWorld === world, let controls = artworkControls,
              acceptsWeaponControls(controls) else { return }
        guard let window = world.window, controls.window === window else {
            controls.setCharacterOcclusion([])
            return
        }
        // With only translations between the views, overlap fractions are
        // identical in either coordinate space. Convert at most four buttons
        // instead of every projected bone envelope on each display callback.
        if !rectangles.isEmpty,
           Self.hasTranslationOnlyPath(from: world.layer, to: window.layer),
           Self.hasTranslationOnlyPath(from: controls.layer, to: window.layer) {
            controls.setCharacterOcclusion(rectangles) { controls.convert($0, to: world) }
        } else {
            controls.setCharacterOcclusion(rectangles.map { world.convert($0, to: controls) })
        }
    }

    private static func hasTranslationOnlyPath(from layer: CALayer, to window: CALayer) -> Bool {
        var current = layer
        while current !== window {
            guard let parent = current.superlayer, !current.isGeometryFlipped, !parent.isGeometryFlipped,
                  CATransform3DIsIdentity(current.transform),
                  CATransform3DIsIdentity(parent.sublayerTransform) else { return false }
            current = parent
        }
        return true
    }


    /// UIKit may mount the replacement controls before dismantling the old
    /// ones. Only the live owner may write or clear the shared input mailbox.
    func claimOfflineControls(_ controls: DuelSourceControlsView) -> Bool {
        guard driver == .offline, !ended, !controls.isShutdown else { return false }
        if offlineControls === controls { return true }
        let previous = offlineControls
        offlineControls = controls
        previous?.shutdown()
        guard acceptsWeaponControls(controls) else { return false }
        clearInput()
        // Reset callbacks can synchronously close the session or claim a newer
        // view. A superseded bind must not overwrite that owner's callbacks.
        return acceptsWeaponControls(controls)
    }

    func acceptsWeaponControls(_ controls: DuelSourceControlsView) -> Bool {
        !ended && !controls.isShutdown && (driver != .offline || offlineControls === controls)
    }

    private var unityWeaponHolds: [Task<Void, Never>?] = [nil, nil]

    func releaseOfflineControls(_ controls: DuelSourceControlsView) {
        guard offlineControls === controls else { return }
        offlineControls = nil
        inputReset = nil
        refreshControlsReadiness = nil
        if usesUnityRenderer {
            DuelUnityRuntime.shared.onHudSnapshotUpdated = nil
        }
        clearInput()
    }

    /// SwiftUI may construct the replacement before dismantling the old view.
    /// Retire its clock and callbacks before installing the new renderer's hooks.
    /// Verified network renderers have their own preparation ownership contract.
    func claimOfflineWorld(_ world: DuelWorldView) -> Bool {
        guard driver == .offline, !ended else { return false }
        if offlineWorld === world { return true }
        let previous = offlineWorld
        offlineWorld = world
        musicWorld = world
        previous?.shutdown()
        // Clearing physical input during shutdown can synchronously close this
        // session or construct another renderer. Do not overwrite that owner.
        if !ended && offlineWorld === world { refreshSourceMusicReadiness(from: world) }
        return !ended && offlineWorld === world
    }

    func releaseOfflineWorld(_ world: DuelWorldView) {
        if offlineWorld === world { offlineWorld = nil }
    }

    /// Consume the immutable preparation once, only for the claimed offline world.
    func takePreparedLocalPalace(for world: DuelWorldView) -> DuelStageAsset.PreparedPalace? {
        guard driver == .offline, !ended, offlineWorld === world else { return nil }
        defer { preparedLocalPalace = nil }
        return preparedLocalPalace
    }
    /// A local interruption requests coordinator teardown. It is not permission
    /// to modify authoritative buffers or to resume this protocol-1 match.
    var didRequestAuthoritativeStop: (() -> Void)?
    private var feedbackUntil = 75
    private var shortCalloutUntil = 0
    private var popupUntil = [0, 0]
    private var popupSerial = 0
    private var serial = 0
    private var ended = false
    private(set) var animationTick = 0
    private(set) var characterStatus = ""
    private var practicedJump = false
    private var practicedSkills = Set<DuelGame.Move>()
    private let interruptions = DuelInterruptionObserver()
    private var p2PhysicalInput = DuelPhysicalInput()
    private var prevExtrasBySeat: [DuelPeripheralInput.ExtendedGamepadExtras] = [.init(), .init()]

    init(_ setup: DuelSetup, installedAssets: DuelWeaponAssets? = nil,
         verifiedIndex: DuelWeaponAssetIndex? = nil,
         preparedLocalPalace: DuelStageAsset.PreparedPalace? = nil) {
        self.setup = setup
        driver = .offline
        usesUnityRenderer = setup.supportsUnityArenaRenderer
        if usesUnityRenderer {
            DuelUnityRuntime.shared.pendingP2ControlMode = setup.p2ControlMode
            DuelUnityRuntime.shared.pendingLocalSeat = setup.localPlayerSeat
            if setup.p2ControlMode == 2 {
                let remoteSeat = setup.localPlayerSeat == 0 ? 1 : 0
                DuelRemoteOnlineService.shared.onRemoteInputWire = { wire in
                    DuelUnityRuntime.shared.pushRawWire(wire, seat: remoteSeat)
                }
                DuelRemoteOnlineService.shared.onRemoteSyncAnchor = { anchor in
                    DuelUnityRuntime.shared.pushRemoteSyncAnchor(anchor)
                }
            }
        }
        localFighterIndex = 0; committedConfiguration = nil
        self.preparedLocalPalace = preparedLocalPalace
        var assets: DuelWeaponAssets?
        var failure: String?
        if setup.originalWeapons {
            do {
                // An explicit installed-directory store enables native
                // acceptance without mutating the signed app bundle. It must
                // retain the same full combat gates and cannot borrow a live
                // network preparation or a showroom-only manager.
                if let installedAssets {
                    guard installedAssets.purpose == .combat,
                          !installedAssets.belongsToVerifiedPreparation else {
                        throw PresentationFailure.invalidAssets
                    }
                    assets = installedAssets
                } else {
                    let index = try verifiedIndex ?? DuelWeaponAssetIndex()
                    assets = try DuelWeaponAssets(verifiedIndex: index, purpose: .localMatch(setup.hero, setup.opponentHero))
                }
            }
            catch { failure = "人物资源无法载入，请返回后重试。" }
        }
        weaponAssets = assets
        let initialSeed: UInt64 = 20261107
        localMatchSeed = initialSeed
        let initialTrial: DuelComboTrial? = (!setup.originalWeapons && setup.mode == .practice)
            ? (DuelComboTrial.trials(for: setup.hero).first { !DuelRiftTowerStore.shared.isTrialCompleted($0.id) }
               ?? DuelComboTrial.trials(for: setup.hero).first)
            : nil
        let initialDummy = initialTrial?.dummyMode ?? .stand
        practiceDummyMode = initialDummy
        activeComboTrial = initialTrial.map { DuelComboTrialTracker(trial: $0) }
        game = Self.localGame(for: setup, assets: assets, seed: initialSeed, practiceDummyMode: initialDummy)
        if setup.originalWeapons && game.weaponFight == nil { failure = "人物资源无法载入，请返回后重试。" }
        loadError = failure; paused = failure != nil
        observeInterruptions()
    }

    func advanceComboTrial() {
        guard !setup.originalWeapons, setup.mode == .practice else { return }
        let heroTrials = DuelComboTrial.trials(for: setup.hero)
        guard !heroTrials.isEmpty else { return }
        let nextIndex: Int
        if let current = activeComboTrial?.trial,
           let idx = heroTrials.firstIndex(where: { $0.id == current.id }) {
            nextIndex = (idx + 1) % heroTrials.count
        } else {
            nextIndex = 0
        }
        let nextTrial = heroTrials[nextIndex]
        activeComboTrial = DuelComboTrialTracker(trial: nextTrial)
        practiceDummyMode = nextTrial.dummyMode
        game.practiceDummyMode = nextTrial.dummyMode
        DuelHapticsEngine.shared.play(.uiTick)
    }

    func skipPrologue() {
        prologueState.skip()
        DuelHapticsEngine.shared.play(.uiTick)
    }

    private static func localGame(for setup: DuelSetup, assets: DuelWeaponAssets?,
                                  seed: UInt64 = 20261107,
                                  practiceDummyMode: DuelPracticeDummyMode = .stand) -> DuelGame {
        if let assets, let game = try? assets.localGame(for: setup) { return game }
        return DuelGame(hero: setup.hero, difficulty: setup.difficulty, mode: setup.mode, seed: seed,
                        opponentHero: setup.opponentHero, ruleset: .shadowArena,
                        matchFormat: setup.matchFormat, talents: setup.talents,
                        squadRosters: setup.squadRosters, practiceDummyMode: practiceDummyMode,
                        playerRelics: setup.playerRelics,
                        enemyHealthBps: setup.enemyHealthBps,
                        enemyDamageBps: setup.enemyDamageBps,
                        initialPlayerHealthRatioBps: setup.initialPlayerHealthRatioBps,
                        roundsToWin: setup.roundsToWin)
    }

    private init(presentation game: DuelGame, localFighterIndex: Int,
                 assets: DuelWeaponAssets?, configuration: DuelNetworkStartBarrier.Configuration?,
                 prepared: DuelNetworkPreparedResources? = nil, claim: UUID? = nil) throws {
        guard (0...1).contains(localFighterIndex) else { throw PresentationFailure.invalidLocalFighterIndex }
        guard game.fighters.count == 2 else { throw PresentationFailure.invalidRoster }
        setup = .init(hero: game.fighters[localFighterIndex].hero, difficulty: game.difficulty,
                      mode: game.mode, originalWeapons: game.weaponFight != nil,
                      opponentHero: game.fighters[1 - localFighterIndex].hero)
        driver = .externalAuthoritative
        usesUnityRenderer = false
        self.localFighterIndex = localFighterIndex
        committedConfiguration = configuration; self.game = game; weaponAssets = assets
        preparedResources = prepared; preparedSessionClaim = claim
        usesVerifiedPreparedResources = prepared != nil
        paused = true
        observeInterruptions()
    }

    /// Production construction is deliberately separate from asset-free test
    /// presentation. A decoded configuration or a matching hero name is not enough.
    /// The coordinator must own this locally committed barrier and keep its
    /// cancellation/transport lifecycle live after construction.
    static func networkPresentation(committed barrier: DuelNetworkStartBarrier,
                                    verified identity: DuelNetworkCompatibilityIdentity,
                                    assets: DuelWeaponAssets) throws -> DuelSession {
        let networkCatalog = try assets.requireNetworkCatalog()
        // The old seam may not adopt the manager of a retained verifier owner.
        // Otherwise its independent teardown could erase a live full-path match.
        guard !assets.belongsToVerifiedPreparation,
              DuelMultiplayerSelection.Choice.availableIntended(in: networkCatalog).count == 2 else {
            throw PresentationFailure.invalidAssets
        }
        let configuration = try DuelNetworkCombatProtocol.configuration(
            from: barrier, host: barrier.localPlayerID == barrier.hostID,
            loadedCompatibility: identity.compatibility, catalog: networkCatalog)
        guard identity.catalog == networkCatalog else { throw PresentationFailure.invalidAssets }
        for hero in [configuration.host.choice.hero, configuration.guest.choice.hero] {
            _ = try assets.character(for: hero)
        }
        let game = DuelGame(hero: configuration.host.choice.hero, difficulty: configuration.difficulty,
                            mode: configuration.mode, seed: configuration.seed,
                            opponentHero: configuration.guest.choice.hero, weaponCatalog: networkCatalog)
        guard game.weaponFight != nil else { throw PresentationFailure.invalidAssets }
        return try DuelSession(presentation: game, localFighterIndex: barrier.localPlayerID == barrier.hostID ? 0 : 1,
                               assets: assets, configuration: configuration)
    }

    /// Full production path: consume a single reservation of the verifier's
    /// live objects. There are no file loads or cache-miss reloads in this factory.
    static func networkPresentation(committed barrier: DuelNetworkStartBarrier,
                                    prepared: DuelNetworkPreparedResources) throws -> DuelSession {
        // A duplicate call throws here, before constructing a session whose
        // failure/teardown could otherwise release the first session's assets.
        let claim = try prepared.reserveSession()
        do {
            guard let assets = prepared.assets else { throw PresentationFailure.invalidAssets }
            let networkCatalog = try assets.requireNetworkCatalog()
            let configuration = try DuelNetworkCombatProtocol.configuration(
                from: barrier, host: barrier.localPlayerID == barrier.hostID,
                loadedCompatibility: prepared.identity.compatibility, catalog: networkCatalog)
            guard prepared.hasExactResources, prepared.identity.catalog == networkCatalog,
                  DuelMultiplayerSelection.Choice.availableIntended(in: networkCatalog).count == 2 else {
                throw PresentationFailure.invalidAssets
            }
            for choice in [configuration.host.choice, configuration.guest.choice] {
                guard let character = prepared.loadedCharacter(for: choice.hero),
                      character.profile == networkCatalog.profile(for: choice.hero),
                      character.profile.id == choice.weapon.rawValue else { throw PresentationFailure.invalidAssets }
            }
            let game = DuelGame(hero: configuration.host.choice.hero, difficulty: configuration.difficulty,
                mode: configuration.mode, seed: configuration.seed,
                opponentHero: configuration.guest.choice.hero, weaponCatalog: networkCatalog)
            guard game.weaponFight != nil else { throw PresentationFailure.invalidAssets }
            let session = try DuelSession(presentation: game,
                localFighterIndex: barrier.localPlayerID == barrier.hostID ? 0 : 1,
                assets: assets, configuration: configuration, prepared: prepared, claim: claim)
            guard prepared.bindSession(claim, invalidated: { [weak session] in session?.shutdown() }),
                  session.hasLiveVerifiedResources else {
                session.shutdown()
                throw PresentationFailure.invalidAssets
            }
            return session
        } catch {
            prepared.release()
            throw error
        }
    }

    var hasLiveVerifiedResources: Bool {
        guard !ended, let preparedResources, let preparedSessionClaim,
              preparedResources.isLiveSession(preparedSessionClaim), preparedResources.hasExactResources,
              let assets = weaponAssets, preparedResources.assets === assets,
              let configuration = committedConfiguration,
              configuration.compatibility == preparedResources.identity.compatibility,
              assets.networkCatalog == preparedResources.identity.catalog,
              let fight = game.weaponFight, fight.profiles.count == 2,
              fight.profiles.allSatisfy(\.isIntendedCharacter) else { return false }
        let choices = [configuration.host.choice, configuration.guest.choice]
        return choices.enumerated().allSatisfy { index, choice in
            guard let character = preparedResources.loadedCharacter(for: choice.hero) else { return false }
            return game.fighters[index].hero == choice.hero && character.profile == fight.profiles[index] &&
                character.profile.id == choice.weapon.rawValue
        }
    }
    func claimPreparedWorld(_ world: DuelWorldView) -> Bool {
        guard hasLiveVerifiedResources, let preparedResources, let preparedSessionClaim,
              let networkMountOwner else { return false }
        guard preparedResources.claimWorld(world, session: preparedSessionClaim, owner: networkMountOwner) else { return false }
        musicWorld = world
        return true
    }
    func claimPreparedControls(_ controls: DuelNetworkControlsView, owner: UUID) -> Bool {
        guard hasLiveVerifiedResources, let preparedResources, let preparedSessionClaim,
              networkMountOwner == owner else { return false }
        return preparedResources.claimControls(controls, session: preparedSessionClaim, owner: owner)
    }
    func ownsVerifiedMount(world: DuelWorldView, controls: DuelNetworkControlsView, owner: UUID) -> Bool {
        guard hasLiveVerifiedResources, let preparedResources, let preparedSessionClaim,
              networkMountOwner == owner else { return false }
        return preparedResources.owns(world: world, controls: controls, session: preparedSessionClaim, owner: owner)
    }

    /// Shadow Arena 4-hero multiplayer presentation (does not require legacy 707 private catalog).
    static func shadowArenaNetworkPresentation(game: DuelGame, localFighterIndex: Int) throws -> DuelSession {
        guard game.ruleset == .shadowArena, game.weaponFight == nil else {
            throw PresentationFailure.configurationMismatch
        }
        return try DuelSession(presentation: game, localFighterIndex: localFighterIndex,
                               assets: nil, configuration: nil)
    }

    #if DEBUG
    private(set) var isPresentationFixture = false
    /// Synthetic native-test seam only. Not a network factory, asset-loader
    /// fallback, or authorization to display a playable multiplayer match.
    convenience init(presentationFixture game: DuelGame, localFighterIndex: Int) throws {
        try self.init(presentation: game, localFighterIndex: localFighterIndex, assets: nil, configuration: nil)
        isPresentationFixture = true
    }
    #endif

    private enum AudioEvent: Sendable { case began, ended, routeRemoved, servicesReset }
    private func receiveAudioEvent(_ event: AudioEvent) {
        guard !ended else { return }
        if usesUnityRenderer {
            switch event {
            case .ended, .servicesReset:
                audioInterrupted = false
            case .began, .routeRemoved:
                if case .began = event { audioInterrupted = true }
                clearInput()
                DuelUnityRuntime.shared.handleSystemInterruption()
            }
            return
        }
        switch event {
        case .ended, .servicesReset:
            audioInterrupted = false
        case .began, .routeRemoved:
            if case .began = event { audioInterrupted = true }
            requiresUserAudioResume = true
            musicWorld?.sourceEffects?.suspendAudioForUserResume()
            // Includes retained, verified effects before a world has mounted.
            preparedResources?.sourceEffects?.suspendAudioForUserResume()
            pause() // Authoritative sessions retain their terminal stop semantics.
        }
    }
    private func observeInterruptions() {
        let center = NotificationCenter.default
        interruptions.tokens.append(center.addObserver(forName: AVAudioSession.interruptionNotification,
            object: nil, queue: nil) { [weak self] notification in
                guard let raw = notification.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt,
                      let type = AVAudioSession.InterruptionType(rawValue: raw) else { return }
                let event: AudioEvent = type == .began ? .began : .ended
                DispatchQueue.main.async { [weak self] in self?.receiveAudioEvent(event) }
            })
        interruptions.tokens.append(center.addObserver(forName: AVAudioSession.routeChangeNotification,
            object: nil, queue: nil) { [weak self] notification in
                guard let raw = notification.userInfo?[AVAudioSessionRouteChangeReasonKey] as? UInt,
                      AVAudioSession.RouteChangeReason(rawValue: raw) == .oldDeviceUnavailable else { return }
                DispatchQueue.main.async { [weak self] in self?.receiveAudioEvent(.routeRemoved) }
            })
        interruptions.tokens.append(center.addObserver(forName: AVAudioSession.mediaServicesWereResetNotification,
            object: nil, queue: nil) { [weak self] _ in
                DispatchQueue.main.async { [weak self] in self?.receiveAudioEvent(.servicesReset) }
            })
    }
    var tutorial: String {
        return ["推动左侧八方向摇杆靠近对手（不动或后拉自动防守）",
                "点击武器/踢击键，配合方向施放上撩爆头、下扫或贴身投技",
                "向上推动摇杆跳跃，长按武器键蓄力重击",
                "点击远程键释放英雄战术技，蓄满能量按暗影键爆发形态技",
                "已完成：继续练习，或返回挑战电脑"][min(4, tutorialStep)]
    }
    var grappleStatus: String {
        guard let hold = game.grapple else { return "" }
        switch hold.stage {
        case .takedown: return "擒拿 · 抓肩摔倒"
        case .hold: return String(format: "锁臂压制 · %.1f 秒", Double(hold.holdRemaining) / 60)
        case .release: return "震地击退"
        }
    }
    var awaitingNetworkPreparation: Bool {
        driver == .externalAuthoritative && !ended && externalState == .awaitingStart &&
            paused && loadError == nil && nextPresentationTick == 0
    }
    func claimNetworkMount(_ owner: UUID, invalidated: @escaping () -> Void) -> Bool {
        guard awaitingNetworkPreparation, networkMountOwner == nil else { return false }
        if usesVerifiedPreparedResources {
            guard hasLiveVerifiedResources, let preparedResources, let preparedSessionClaim,
                  preparedResources.claimMount(session: preparedSessionClaim, owner: owner,
                                                invalidated: invalidated) else { return false }
        }
        networkMountOwner = owner
        pendingNetworkPreparation = (owner, invalidated)
        return true
    }
    func releaseNetworkPreparation(_ owner: UUID) {
        guard pendingNetworkPreparation?.owner == owner else { return }
        pendingNetworkPreparation = nil
    }
    private func takePendingNetworkPreparationInvalidation() -> (() -> Void)? {
        // Separate from the coordinator's stop callback, which is not installed
        // until loading finishes. Consume before calling out: failure teardown
        // can synchronously pause/shut down this session again.
        let callback = pendingNetworkPreparation?.invalidated
        pendingNetworkPreparation = nil
        return callback
    }

    var localFighter: DuelGame.Fighter { game.fighters[localFighterIndex] }
    var opponentFighterIndex: Int { 1 - localFighterIndex }
    var localLandedHits: Int { game.landedHits[localFighterIndex] }
    var localDamageDealt: Int { game.damageDealt[localFighterIndex] }
    var allowsLocalRestart: Bool { driver == .offline }
    var ultimateReady: Bool {
        guard game.grapple == nil else { return false }
        if let shogun = game.shogunState(localFighterIndex) {
            return shogun.canUseShadowAbility
        }
        if let emp = game.emperorState(localFighterIndex) {
            return emp.canTransformToBeast || (emp.isBeastForm && emp.shadowEnergy >= 100)
        }
        if let lk = game.legionKingState(localFighterIndex) {
            return lk.shadowEnergy >= 100
        }
        if let mk = game.monkeyKingState(localFighterIndex) {
            return mk.isPerchedOnPillar || localFighter.energy == 100
        }
        if let inq = game.inquisitorState(localFighterIndex) {
            return inq.canEnterFormOfLight
        }
        if let nonna = game.nonnaState(localFighterIndex) {
            return localFighter.energy == 100 || nonna.canEnterFlameForm
        }
        if let mid = game.midnightState(localFighterIndex) {
            return mid.canUseRemoval
        }
        return localFighter.energy == 100
    }
    private var acceptsPhysicalInput: Bool {
        !ended && !paused && (driver != .offline || (!pausingOffline && !resumingOffline && !restartingOffline))
    }
    func input(_ name: String, down: Bool) {
        guard acceptsPhysicalInput else { return }
        if down {
            guard held.insert(name).inserted else { return }
            switch name {
            case "jump": taps.insert(.jump)
            case "light": taps.insert(.light)
            case "heavy": taps.insert(.heavy)
            case "skill1": taps.insert(.skill1)
            case "skill2": taps.insert(.skill2)
            case "ultimate": taps.insert(.ultimate)
            default: break
            }
        } else { held.remove(name) }
    }
    func weaponDirection(x: Int, y: Int) {
        var state = physicalInput["touch"]; state.x = x; state.y = y
        updatePhysicalInput(state, source: "touch")
        refreshControlsReadiness?()
    }
    func weaponAction(_ action: DuelWeaponInput.Action, down: Bool) {
        var state = physicalInput["touch"]
        if down { state.actions.insert(action) } else { state.actions.remove(action) }
        updatePhysicalInput(state, source: "touch")
    }
    func weaponGuard(_ held: Bool) {
        guard !held || acceptsPhysicalInput else { return }
        var state = physicalInput["touch"]; state.guardHeld = held
        updatePhysicalInput(state, source: "touch", cancelled: !held && !acceptsPhysicalInput)
    }
    func cancelWeaponAction(_ action: DuelWeaponInput.Action) {
        var state = physicalInput["touch"]; state.actions.remove(action)
        updatePhysicalInput(state, source: "touch", cancelled: true)
    }
    func updatePhysicalInput(_ state: DuelPhysicalInput.State, source: String, cancelled: Bool = false, extras: DuelPeripheralInput.ExtendedGamepadExtras = .init()) {
        guard acceptsPhysicalInput || cancelled else { return }
        if usesUnityRenderer && setup.p2ControlMode == 1 && extras.seatIndex == 1 {
            let prevP2 = p2PhysicalInput.combined
            p2PhysicalInput.set(state, source: source)
            let nextP2 = p2PhysicalInput.combined
            let impactEdge = !prevExtrasBySeat[1].impactHeld && extras.impactHeld && !cancelled
            let spEdge = !prevExtrasBySeat[1].modernSpecialHeld && extras.modernSpecialHeld && !cancelled
            prevExtrasBySeat[1] = cancelled ? .init() : extras
            let pressed = !prevP2.actions.contains(.weapon) && nextP2.actions.contains(.weapon)
            DuelUnityRuntime.shared.pushP2Input(DuelUnityInputPayload(
                moveX: nextP2.x,
                vertical: nextP2.y,
                weapon: pressed,
                weaponHeld: nextP2.actions.contains(.weapon) && !cancelled,
                heavy: false,
                kick: !prevP2.actions.contains(.kick) && nextP2.actions.contains(.kick),
                ranged: !prevP2.actions.contains(.ranged) && nextP2.actions.contains(.ranged),
                shadow: !prevP2.actions.contains(.shadow) && nextP2.actions.contains(.shadow),
                guardHeld: nextP2.guardHeld,
                assistHeld: !cancelled && extras.assistHeld,
                impact: impactEdge,
                modernSpecial: spEdge
            ))
            updateUnityHold(seat: 1, pressed: pressed, next: nextP2, cancelled: cancelled)
            return
        }
        let previousSource = physicalInput[source]
        guard previousSource != state else { return }
        let previous = physicalInput.combined
        physicalInput.set(state, source: source)
        let next = physicalInput.combined
        // Guard is owned by the union of touch and connected peripherals.
        weaponInput.setGuardHeld(next.guardHeld)
        // Cancellation must not become an attack-on-release.
        for action in DuelWeaponInput.Action.allCases where previous.actions.contains(action) && !next.actions.contains(action) {
            if cancelled { weaponInput.cancel(action: action) }
            else { weaponInput.action(action, down: false) }
        }
        let losesIntent = previous.x != next.x || previous.y != next.y ||
            !previous.actions.subtracting(next.actions).isEmpty
        if cancelled && losesIntent {
            weaponInput.cancelPendingMotion(x: next.x, y: next.y)
        } else if previous.x != next.x || previous.y != next.y {
            weaponInput.direction(x: next.x, y: next.y)
        }
        for action in DuelWeaponInput.Action.allCases where !previous.actions.contains(action) && next.actions.contains(action) {
            weaponInput.action(action, down: true)
        }
        if usesUnityRenderer {
            let weaponJustPressed = !previous.actions.contains(.weapon) && next.actions.contains(.weapon)
            let weaponHeld = next.actions.contains(.weapon)
            let impactEdge0 = !prevExtrasBySeat[0].impactHeld && extras.impactHeld && !cancelled
            let spEdge0 = !prevExtrasBySeat[0].modernSpecialHeld && extras.modernSpecialHeld && !cancelled
            prevExtrasBySeat[0] = cancelled ? .init() : extras
            let payload = DuelUnityInputPayload(
                moveX: next.x,
                vertical: next.y,
                weapon: weaponJustPressed,
                weaponHeld: weaponHeld && !cancelled,
                heavy: false,
                kick: !previous.actions.contains(.kick) && next.actions.contains(.kick),
                ranged: !previous.actions.contains(.ranged) && next.actions.contains(.ranged),
                shadow: !previous.actions.contains(.shadow) && next.actions.contains(.shadow),
                guardHeld: next.guardHeld,
                assistHeld: !cancelled && extras.assistHeld,
                impact: impactEdge0,
                modernSpecial: spEdge0
            )
            if setup.p2ControlMode == 2 {
                DuelRemoteOnlineService.shared.sendInputWire(payload.compactWireString)
                if setup.localPlayerSeat == 0 {
                    DuelUnityRuntime.shared.pushInput(payload)
                } else {
                    DuelUnityRuntime.shared.pushP2Input(payload)
                }
            } else {
                DuelUnityRuntime.shared.pushInput(payload)
            }
            updateUnityHold(seat: 0, pressed: weaponJustPressed, next: next, cancelled: cancelled)
        }
    }

    // Local pads need independent holds. The online player's physical input
    // always belongs to local slot zero, regardless of their network seat.
    private func updateUnityHold(seat: Int, pressed: Bool, next: DuelPhysicalInput.State, cancelled: Bool) {
        guard !cancelled, next.actions.contains(.weapon), next.x == 0, next.y == 0 else {
            unityWeaponHolds[seat]?.cancel()
            unityWeaponHolds[seat] = nil
            return
        }
        guard pressed else { return }
        unityWeaponHolds[seat]?.cancel()
        unityWeaponHolds[seat] = Task { @MainActor [weak self] in
            try? await Task.sleep(nanoseconds: 145_000_000)
            guard let self, !Task.isCancelled, self.usesUnityRenderer, self.acceptsPhysicalInput else { return }
            guard seat == 0 || self.setup.p2ControlMode == 1 else { return }
            let live = seat == 1 ? self.p2PhysicalInput.combined : self.physicalInput.combined
            guard live.actions.contains(.weapon), live.x == 0, live.y == 0 else { return }
            let payload = DuelUnityInputPayload(
                moveX: 0, vertical: 0, weapon: false, weaponHeld: true, heavy: true,
                kick: false, ranged: false, shadow: false, guardHeld: live.guardHeld
            )
            if self.setup.p2ControlMode == 2 {
                DuelRemoteOnlineService.shared.sendInputWire(payload.compactWireString)
                if self.setup.localPlayerSeat == 0 {
                    DuelUnityRuntime.shared.pushInput(payload)
                } else {
                    DuelUnityRuntime.shared.pushP2Input(payload)
                }
            } else if seat == 1 {
                DuelUnityRuntime.shared.pushP2Input(payload)
            } else {
                DuelUnityRuntime.shared.pushInput(payload)
            }
        }
    }
    func cancelWeaponInput() {
        unityWeaponHolds[0]?.cancel()
        unityWeaponHolds[0] = nil
        physicalInput.reset()
        weaponInput.cancelAll()
        if driver == .offline {
            game.cancelBufferedInputs()
            if usesUnityRenderer {
                DuelUnityRuntime.shared.pushInput(DuelUnityInputPayload(
                    moveX: 0, vertical: 0, weapon: false, weaponHeld: false,
                    heavy: false, kick: false, ranged: false, shadow: false, guardHeld: false
                ))
            }
        }
    }
    func clearInput() {
        for task in unityWeaponHolds { task?.cancel() }
        unityWeaponHolds = [nil, nil]
        p2PhysicalInput.reset()
        prevExtrasBySeat = [.init(), .init()]
        held.removeAll(); taps = []; physicalInput.reset(); weaponInput.cancelAll()
        pendingContextualThrowCommand = nil
        pendingPhase2Ultimate = false
        // Guest touch cancellation, view teardown and local interruptions may
        // never erase the host's already accepted combo/hit-stop buffers.
        if driver == .offline {
            game.cancelBufferedInputs()
            if usesUnityRenderer {
                let neutral = DuelUnityInputPayload(
                    moveX: 0, vertical: 0, weapon: false, weaponHeld: false,
                    heavy: false, kick: false, ranged: false, shadow: false, guardHeld: false
                )
                DuelUnityRuntime.shared.pushInput(neutral)
                if setup.p2ControlMode == 1 { DuelUnityRuntime.shared.pushP2Input(neutral) }
            }
        }
        // Reset hooks can synchronously pause/shut down and clear input again.
        guard !resettingPhysicalInput else { return }
        resettingPhysicalInput = true
        defer { resettingPhysicalInput = false }
        inputReset?()
    }
    func pause() {
        guard driver == .externalAuthoritative else {
            // Reserve before callbacks, including when paused's willSet still
            // exposes its old value. Any stop invalidates an outer resume.
            offlinePauseEpoch &+= 1
            guard !pausingOffline else { stopOfflineRenderer(); return }
            pausingOffline = true
            defer { pausingOffline = false }
            clearInput()
            if !paused { paused = true }
            stopOfflineRenderer()
            return
        }
        // Reserve the terminal transition before invoking ANY callback. Capture
        // the single stop notification so nested shutdown cannot erase it.
        let shouldNotify = externalState != .stopped
        let pauseRender = shouldNotify ? renderPause : nil
        let requestStop = shouldNotify ? didRequestAuthoritativeStop : nil
        externalState = .stopped
        // A nested pause may run inside Published's willSet while its old
        // value is still false. Only the owner of the transition writes it.
        if shouldNotify && !paused { paused = true }
        takePendingNetworkPreparationInvalidation()?()
        clearInput()
        pauseRender?(true)
        requestStop?()
    }
    private func stopOfflineRenderer() {
        // Nested shutdown must still stop the renderer before clearing its
        // callback, but a stop callback that pauses again must not recurse.
        guard !stoppingOfflineRenderer else { return }
        stoppingOfflineRenderer = true
        defer { stoppingOfflineRenderer = false }
        renderPause?(true)
    }
    func resume() {
        guard !restartingOffline else { return }
        resumeOffline()
    }
    /// Audio consent must follow a successful explicit UI action, not an
    /// automatic readiness change or an interrupted/reentrant resume attempt.
    func performUserResume(restarting: Bool = false) -> Bool {
        guard driver == .offline, !ended, loadError == nil,
              !pausingOffline, !resumingOffline, !restartingOffline, !audioInterrupted,
              (!requiresUserAudioResume || UIApplication.shared.applicationState == .active) else { return false }
        performingUserAudioResume = true
        defer { performingUserAudioResume = false }
        let epoch = offlinePauseEpoch
        if restarting { restart() } else { resume() }
        guard canCompleteOfflineTransition(epoch), !paused,
              !pausingOffline, !resumingOffline, !restartingOffline else { return false }
        requiresUserAudioResume = false
        musicWorld?.sourceEffects?.resumeAudioAfterUserAction(sessionInterruptionEnded: !audioInterrupted)
        return true
    }
    private func resumeOffline() {
        guard driver == .offline, !ended, loadError == nil, !pausingOffline, !resumingOffline else { return }
        resumingOffline = true
        defer { resumingOffline = false }
        let epoch = offlinePauseEpoch
        clearInput()
        guard canCompleteOfflineTransition(epoch) else { return }
        if paused { paused = false }
        // Published notifies synchronously before assigning false. A nested
        // pause/shutdown can otherwise be overwritten by that stale assignment.
        guard canCompleteOfflineTransition(epoch) else { pause(); return }
        renderPause?(false)
    }
    private func canCompleteOfflineTransition(_ epoch: UInt64) -> Bool {
        !ended && loadError == nil && offlinePauseEpoch == epoch && !audioInterrupted &&
            (!requiresUserAudioResume || performingUserAudioResume)
    }
    func setPracticeDummyMode(_ mode: DuelPracticeDummyMode) {
        guard driver == .offline, setup.mode == .practice, !ended else { return }
        practiceDummyMode = mode
        game.practiceDummyMode = mode
        objectWillChange.send()
    }
    func practiceFillShadow() {
        guard driver == .offline, setup.mode == .practice, !ended else { return }
        game.grantPracticeShadowEnergy(side: localFighterIndex, resetCooldowns: true)
        feedback = "道场补给 · 满暗影能量 & 冷却清零"
        DuelHapticsEngine.shared.play(.uiTick)
        objectWillChange.send()
    }
    func practiceToggleAutoShadow() {
        guard driver == .offline, setup.mode == .practice, !ended else { return }
        practiceAutoShadow.toggle()
        if practiceAutoShadow {
            game.grantPracticeShadowEnergy(side: localFighterIndex, resetCooldowns: true)
        }
        DuelHapticsEngine.shared.play(.uiTick)
        objectWillChange.send()
    }
    func practiceResetPositions() {
        guard driver == .offline, setup.mode == .practice, !ended else { return }
        game.resetPracticePositions()
        displayedCombo = [0, 0]
        displayedComboDamage = [0, 0]
        comboLingerUntil = [0, 0]
        sideDamagePopups = [nil, nil]
        sideDamagePopupHistory = [[], []]
        sideBlockBadges = [nil, nil]
        blockBadgeUntil = [0, 0]
        lastShadowControlsSig = .max
        lastFrameAdvantage = nil
        lastMoveFrameProfile = nil
        practiceInputHistory.removeAll(keepingCapacity: true)
        feedback = "已重置双方站位与生命"
        DuelHapticsEngine.shared.play(.uiTick)
        objectWillChange.send()
    }
    func practiceTriggerBeast() {
        guard driver == .offline, setup.mode == .practice, !ended, localFighter.hero == .liu else { return }
        game.grantPracticeShadowEnergy(side: localFighterIndex, resetCooldowns: true)
        input("ultimate", down: true)
        input("ultimate", down: false)
        DuelHapticsEngine.shared.play(.shadowSurge, intensity: 0.9)
        objectWillChange.send()
    }
    func startReplay() {
        guard hasReplayData, !ended, !isReplaying, !pausingOffline, !resumingOffline, !restartingOffline else { return }
        let epoch = offlinePauseEpoch
        clearInput()
        guard canCompleteOfflineTransition(epoch) else { return }
        let replayGame = Self.localGame(for: setup, assets: weaponAssets, seed: localMatchSeed, practiceDummyMode: practiceDummyMode)
        isReplaying = true
        replayCursor = 0
        koResultReady = false
        feedback = "正在回放本局对决"
        shortCallout = ""
        activeMoveCallout = ""
        sideDamagePopups = [nil, nil]
        sideDamagePopupHistory = [[], []]
        sideBlockBadges = [nil, nil]
        blockBadgeUntil = [0, 0]
        lastShadowControlsSig = .max
        displayedCombo = [0, 0]
        displayedComboDamage = [0, 0]
        comboLingerUntil = [0, 0]
        activeMoveCalloutUntil = 0
        lastTrackedMoveKeys = [nil, nil]
        matchStats = DuelMatchStats()
        lastFrameAdvantage = nil
        lastMoveFrameProfile = nil
        game = replayGame
        serial = 0; animationTick = 0; feedbackUntil = 75; shortCalloutUntil = 0; popupUntil = [0, 0]
        didReset?()
        resumeOffline()
        objectWillChange.send()
    }
    func stopReplay() {
        guard isReplaying else { return }
        isReplaying = false
        while replayCursor < recordedInputs.count {
            if case .matchOver = game.phase { break }
            game.step(recordedInputs[replayCursor])
            replayCursor += 1
        }
        koResultReady = true
        cinematicBanner = ""
        objectWillChange.send()
    }
    func restart() {
        guard allowsLocalRestart, !ended, !pausingOffline, !resumingOffline, !restartingOffline else { return }
        restartingOffline = true
        defer { restartingOffline = false }
        let epoch = offlinePauseEpoch
        clearInput()
        guard canCompleteOfflineTransition(epoch) else { return }
        localMatchSeed = localMatchSeed &+ 0x9E37_79B9_7F4A_7C15
        let restartedGame = Self.localGame(for: setup, assets: weaponAssets, seed: localMatchSeed, practiceDummyMode: practiceDummyMode)
        guard !setup.originalWeapons || restartedGame.weaponFight != nil else {
            // A character can be quarantined after the initial catalog was
            // accepted. Preserve the previous fight and stop; a nil catalog
            // must never turn Restart into a legacy/procedural match.
            characterFailed()
            return
        }
        isReplaying = false
        replayCursor = 0
        recordedInputs.removeAll(keepingCapacity: true)
        matchStats = DuelMatchStats()
        lastFrameAdvantage = nil
        lastMoveFrameProfile = nil
        frameAdvantageUntil = 0
        feedback = "保持距离，观察出手"
        shortCallout = ""
        activeMoveCallout = ""
        sideDamagePopups = [nil, nil]
        sideDamagePopupHistory = [[], []]
        sideBlockBadges = [nil, nil]
        blockBadgeUntil = [0, 0]
        lastShadowControlsSig = .max
        displayedCombo = [0, 0]
        displayedComboDamage = [0, 0]
        comboLingerUntil = [0, 0]
        activeMoveCalloutUntil = 0
        lastTrackedMoveKeys = [nil, nil]
        practiceInputHistory.removeAll(keepingCapacity: true)
        guard canCompleteOfflineTransition(epoch) else { return }
        tutorialStep = 0
        prologueState = DuelPrologueState()
        guard canCompleteOfflineTransition(epoch) else { return }
        // Install game and animation bookkeeping together, after the HUD's
        // reentrant publications. An interrupted HUD update must not leave a
        // fresh game paired with the previous round's animation/effect state.
        game = restartedGame
        serial = 0; animationTick = 0; feedbackUntil = 75; shortCalloutUntil = 0; popupUntil = [0, 0]
        practicedJump = false; practicedSkills.removeAll(); didReset?()
        guard canCompleteOfflineTransition(epoch) else { return }
        resumeOffline()
        guard canCompleteOfflineTransition(epoch), !paused else { return }
        didSimulateStep?(game, 0)
        guard canCompleteOfflineTransition(epoch), !paused else { return }
        objectWillChange.send()
    }

    /// Contextual 1-tap Throw / Throw-Tech state for Shadow Arena close-quarters grappling.
    /// Returns: 0 = hidden, 1 = forward shoulder throw, 2 = back suplex throw, 3 = reactive throw tech!
    var contextualThrowMode: Int {
        guard !setup.originalWeapons, !isReplaying, !paused, game.phase == .fighting else { return 0 }
        if let activeThrow = game.activeShadowArenaThrow(),
           activeThrow.victim == localFighterIndex, activeThrow.elapsed <= 7 {
            return 3
        }
        guard game.canExecuteCloseThrow(side: localFighterIndex) else { return 0 }
        let relDir = currentDirectionalInput.x * localFighter.facing
        return relDir < 0 ? 2 : 1
    }

    func triggerCloseThrow() {
        guard acceptsPhysicalInput, !setup.originalWeapons else { return }
        if usesUnityRenderer {
            let live = physicalInput.combined
            DuelUnityRuntime.shared.pushInput(DuelUnityInputPayload(
                moveX: live.x,
                vertical: live.y,
                weapon: false,
                weaponHeld: live.actions.contains(.weapon),
                heavy: false,
                kick: false,
                ranged: false,
                shadow: false,
                guardHeld: live.guardHeld,
                quickThrow: true
            ))
            DuelHapticsEngine.shared.play(.uiTick, intensity: 0.72)
            return
        }
        let relDir = currentDirectionalInput.x * localFighter.facing
        pendingContextualThrowCommand = relDir < 0 ? .weaponBack : .weaponForward
        DuelHapticsEngine.shared.play(.uiTick, intensity: 0.72)
    }

    func triggerPhase2Ultimate() {
        guard acceptsPhysicalInput, !setup.originalWeapons else { return }
        if usesUnityRenderer {
            let live = physicalInput.combined
            DuelUnityRuntime.shared.pushInput(DuelUnityInputPayload(
                moveX: live.x,
                vertical: live.y,
                weapon: false,
                weaponHeld: live.actions.contains(.weapon),
                heavy: false,
                kick: false,
                ranged: false,
                shadow: true,
                guardHeld: live.guardHeld,
                ultimate: true
            ))
            DuelHapticsEngine.shared.play(.heavyImpact, intensity: 0.90)
            return
        }
        guard game.canCastPhase2Ultimate(side: localFighterIndex) else { return }
        pendingPhase2Ultimate = true
        DuelHapticsEngine.shared.play(.heavyImpact, intensity: 0.90)
    }

    /// One physical-input sample, in world coordinates, resolved against the
    /// local seat's current authoritative facing and airborne state. Consumes
    /// edges exactly once but never advances the simulation or clears its buffers.
    func weaponControlPreview(_ command: DuelWeaponCommand) -> DuelGame.Input {
        .init(move: weaponInput.x, vertical: weaponInput.y, weaponCommand: command)
    }
    func consumeLocalInput() -> DuelGame.Input {
        guard acceptsPhysicalInput else { return .neutral }
        let useWeaponInput = setup.originalWeapons || game.ruleset == .shadowArena
        var input: DuelGame.Input
        if useWeaponInput {
            let airborne = game.weaponFight?.isAirborne(localFighterIndex) ?? (localFighter.y > 0 || localFighter.velocityY > 0)
            input = weaponInput.consume(facing: localFighter.facing, airborne: airborne)
            input.heavyHeld = weaponInput.isPressed(.weapon)
            if !taps.isEmpty { input.taps.formUnion(taps) }
            if pendingPhase2Ultimate {
                pendingPhase2Ultimate = false
                input.vertical = 1
                input.weaponCommand = .shadow
            } else if let contextualThrow = pendingContextualThrowCommand {
                pendingContextualThrowCommand = nil
                input.weaponCommand = contextualThrow
                input.move = contextualThrow == .weaponBack ? -localFighter.facing : localFighter.facing
            }
        } else {
            input = DuelGame.Input(move: (held.contains("right") ? 1 : 0) - (held.contains("left") ? 1 : 0),
                                   guardHeld: held.contains("guard"), taps: taps,
                                   heavyHeld: held.contains("heavy"))
        }
        if setup.originalWeapons, localFighter.hero == .wuYong { input.taps.formUnion(taps.intersection(.skill1)) }
        taps = []
        return input
    }

    private func prologueOpponentInput() -> DuelGame.Input? {
        guard !setup.originalWeapons, setup.mode == .tutorial, prologueState.isActive,
              game.fighters.count == 2 else { return nil }
        let player = game.fighters[0]
        let opp = game.fighters[1]
        let dist = abs(opp.x - player.x)
        let towardPlayer = player.x >= opp.x ? 1 : -1
        guard opp.stun == 0 && opp.knockdown == 0 && opp.attack == nil && opp.y == 0 else {
            return .neutral
        }
        switch prologueState.beat {
        case .threeHitPressure:
            // Step smoothly into clean melee spacing and stay open so the player's 3-hit pressure lands crisply.
            if dist > 1550 {
                return DuelGame.Input(move: towardPlayer, guardHeld: false)
            }
            return .neutral
        case .slowMoParry:
            // Close in and swing a clear, telegraphed weapon strike every ~88 ticks so slow-mo Parry prompt activates!
            if dist > 1580 {
                return DuelGame.Input(move: towardPlayer, guardHeld: false)
            }
            if game.frame % 88 == 44 {
                return DuelGame.Input(move: 0, guardHeld: false, weaponCommand: .weapon)
            }
            return .neutral
        case .shadowAwakening:
            // Close to comfortable Shadow strike range and hold steady for the awakening finisher!
            if dist > 1750 {
                return DuelGame.Input(move: towardPlayer, guardHeld: false)
            }
            return .neutral
        case .completed:
            return nil
        }
    }

    /// Existing display-link entry point. External presentation has no local
    /// clock authority, AI fallback or input drain while waiting for host frames.
    func advance() {
        guard driver == .offline, acceptsPhysicalInput else { return }
        if case .matchOver = game.phase {
            if isReplaying {
                isReplaying = false
                koResultReady = true
                objectWillChange.send()
            }
            return
        }
        let input: DuelGame.Input
        if isReplaying {
            if replayCursor < recordedInputs.count {
                input = recordedInputs[replayCursor]
                replayCursor += 1
            } else {
                isReplaying = false
                koResultReady = true
                objectWillChange.send()
                return
            }
        } else {
            input = consumeLocalInput()
            if !setup.originalWeapons && setup.mode == .versus && recordedInputs.count < 36_000 {
                recordedInputs.append(input)
            }
        }
        let frozen = game.hitStop > 0 && game.grapple == nil
        // The engine drops entrance inputs and unlocks at this step's entry.
        // Inspect its resulting state only to suppress premature tutorial credit.
        if !isReplaying, let choreographed = prologueOpponentInput() {
            game.step(input, opponent: choreographed)
        } else {
            game.step(input)
        }
        let tutorialInput = game.weaponFight?.sourceIntroActive == true ? DuelGame.Input.neutral : input
        presentStep(input: tutorialInput, frozen: frozen)
    }

    /// Only the coordinator can enable initial input/rendering after its load
    /// and commit checks. An interruption is terminal; this cannot resume it.
    func startAuthoritativePresentation() throws {
        guard driver == .externalAuthoritative else { throw PresentationFailure.notExternal }
        guard !ended, loadError == nil else { throw PresentationFailure.closed }
        guard externalState == .awaitingStart else { throw PresentationFailure.notAwaitingStart }
        // Input-reset callbacks may stop, shut down, or try to start again.
        // Reserving start rejects nesting without reopening a terminal state.
        externalState = .starting
        clearInput()
        guard !ended, loadError == nil, externalState == .starting else { throw PresentationFailure.closed }
        externalState = .running
        paused = false
        // Published-property observers and the renderer callback are reentrant
        // too. A stop always wins, even if it happened inside paused's setter.
        guard canPresentStep else {
            if !paused { paused = true }
            throw PresentationFailure.closed
        }
        renderPause?(false)
        guard canPresentStep else { throw PresentationFailure.closed }
    }

    /// Publish ONE already validated host/replay step, in fixed host-first order.
    /// The caller owns wire validation and must supply every consumed tick, not
    /// just the last state of a multi-frame batch. This is not a wire-state API.
    func publishAuthoritativeStep(trustedGame: DuelGame, tick: UInt64) throws {
        guard driver == .externalAuthoritative else { throw PresentationFailure.notExternal }
        guard !ended else { throw PresentationFailure.closed }
        guard !publishingAuthoritativeStep else { throw PresentationFailure.reentrantPublication }
        guard externalState == .running else { throw PresentationFailure.notRunning }
        // Core wrappers may still consume inbox ticks after a finished game,
        // whose final event list is retained. Never re-emit that final hit/result.
        if case .matchOver = game.phase { throw PresentationFailure.notRunning }
        guard tick == nextPresentationTick, tick < UInt64.max else { throw PresentationFailure.outOfOrderStep }
        try validatePresentation(trustedGame)
        publishingAuthoritativeStep = true
        defer { publishingAuthoritativeStep = false }
        let frozen = game.hitStop > 0 && game.grapple == nil
        game = trustedGame; nextPresentationTick += 1
        presentStep(input: .neutral, frozen: frozen)
    }

    /// Presents a locally predicted Shadow Arena frame (1–4 frames ahead) on Guest devices
    /// without advancing `nextPresentationTick` or emitting authoritative match-over transitions.
    func publishPredictedState(_ predictedGame: DuelGame) {
        guard driver == .externalAuthoritative, !ended, externalState == .running,
              !publishingAuthoritativeStep, !setup.originalWeapons else { return }
        if case .matchOver = game.phase { return }
        if case .matchOver = predictedGame.phase { return }
        guard predictedGame.fighters.map(\.hero) == game.fighters.map(\.hero) else { return }
        game = predictedGame
        if predictedGame.hitStop == 0 { animationTick += 1 }
        objectWillChange.send()
    }

    /// Synchronizes a freshly mounted authoritative presentation session with early host ticks
    /// that already arrived while 3D assets were warming up, preventing permanent tick-mismatch freeze.
    func syncAuthoritativeCatchUp(trustedGame: DuelGame, nextTick: UInt64) {
        guard driver == .externalAuthoritative, !ended, externalState == .running,
              !publishingAuthoritativeStep, nextTick > nextPresentationTick else { return }
        guard trustedGame.fighters.map(\.hero) == game.fighters.map(\.hero) else { return }
        game = trustedGame
        nextPresentationTick = nextTick
        animationTick = max(0, trustedGame.frame)
        objectWillChange.send()
    }

    /// Canonical cancellation is supplied by the coordinator AFTER it cancels
    /// its host/replay wrapper. Local physical clear/pause never fabricates it.
    /// May arrive after a local stop request, but never after session teardown.
    func publishAuthoritativeCancellation(trustedGame: DuelGame) throws {
        guard driver == .externalAuthoritative else { throw PresentationFailure.notExternal }
        guard !ended, !authoritativeCancellationPublished else { throw PresentationFailure.closed }
        try validatePresentation(trustedGame)
        game = trustedGame; authoritativeCancellationPublished = true
        externalState = .stopped
        if !paused { paused = true }
        takePendingNetworkPreparationInvalidation()?()
        clearInput()
        guard !ended else { return }
        renderPause?(true)
        // Cancellation is not a simulation step: do not replay the last hit's
        // effects/haptics or increment the presentation/animation counters.
        objectWillChange.send()
    }

    private func validatePresentation(_ value: DuelGame) throws {
        guard value.fighters.map(\.hero) == game.fighters.map(\.hero),
              value.mode == game.mode, value.difficulty == game.difficulty,
              value.weaponFight?.profiles == game.weaponFight?.profiles else {
            throw PresentationFailure.configurationMismatch
        }
    }

    private var canPresentStep: Bool {
        !ended && (driver == .offline || (externalState == .running && !paused))
    }

    private func presentStep(input: DuelGame.Input, frozen: Bool) {
        // A renderer callback must never make this step read a newer or
        // cancelled game's event list. External nested publication is rejected;
        // explicit cancellation remains permitted and ends feedback immediately.
        let presentedGame = game
        serial += 1
        if !frozen { animationTick += 1 }
        didSimulateStep?(presentedGame, animationTick)
        guard canPresentStep else { return }
        if setup.mode == .tutorial {
            if tutorialStep == 0 && input.move != 0 { tutorialStep = 1 }
            if tutorialStep == 1 && presentedGame.landedHits[localFighterIndex] > 0 { tutorialStep = 2 }
            if tutorialStep == 2 {
                if presentedGame.events.contains(.jumped(player: localFighterIndex)) { practicedJump = true }
                if practicedJump && presentedGame.fighters[localFighterIndex].guarding { tutorialStep = 3 }
            }
            if tutorialStep == 3 && setup.originalWeapons, input.weaponCommand == .kick || input.weaponCommand == .shadow { tutorialStep = 4 }
            if tutorialStep == 3, let attack = presentedGame.fighters[localFighterIndex].attack,
               attack.move == .skill1 || attack.move == .skill2 {
                practicedSkills.insert(attack.move)
                if practicedSkills.count == 2 { tutorialStep = 4 }
            }
            if !setup.originalWeapons && prologueState.isActive {
                let oppIdx = 1 - localFighterIndex
                let enemyWindup: Bool = {
                    guard let enemyAtk = presentedGame.fighters[oppIdx].attack else { return false }
                    let enemyData = presentedGame.moveData(forFighter: oppIdx, move: enemyAtk.move, chargeTicks: enemyAtk.chargeTicks)
                    return enemyAtk.age >= max(0, enemyData.startup - 6) && enemyAtk.age < enemyData.startup
                }()
                let playerCastShadowMove: Bool = {
                    guard let move = presentedGame.fighters[localFighterIndex].attack?.move else { return false }
                    return move.isShadowSkill || move == .emperorTransform || move == .monkeyHeavenlyPillar
                }()
                let advanced = prologueState.observe(
                    events: presentedGame.events,
                    enemyAttackingWindup: enemyWindup,
                    playerShadowActive: playerCastShadowMove
                )
                if advanced {
                    DuelHapticsEngine.shared.play(.uiTick)
                    if prologueState.beat == .shadowAwakening {
                        game.grantPrologueShadowEnergy(side: localFighterIndex)
                    } else if prologueState.beat == .completed {
                        DuelRiftTowerStore.shared.recordStandardMatch(hero: setup.hero, won: true, parries: 1)
                        DuelGameCenterService.shared.unlockAchievement(.dojoTrialClear)
                    }
                }
            }
        }
        if presentedGame.weaponFight?.missedMeleeSeats.contains(localFighterIndex) == true {
            feedback = "未命中 · 留意距离与时机"
            feedbackUntil = presentedGame.frame + 75
        }
        func recordDamage(defender: Int, amount: Int, kind: DuelDamagePopup.Kind) {
            guard amount > 0, (0..<2).contains(defender) else { return }
            let attacker = 1 - defender
            // Always surface blocked chip popups (even <45) in muted steel-blue so players immediately read blocked vs whiffed strikes!
            popupSerial &+= 1
            let popup = DuelDamagePopup(id: popupSerial, amount: amount, kind: kind)
            sideDamagePopups[defender] = popup
            var hist = sideDamagePopupHistory[defender]
            hist.insert(popup, at: 0)
            if hist.count > 2 { hist.removeLast(hist.count - 2) }
            sideDamagePopupHistory[defender] = hist
            popupUntil[defender] = presentedGame.frame + (kind == .chip ? 42 : 54)
            if kind == .shadow {
                matchStats.shadowDamage[attacker] += amount
            }
            if kind != .chip {
                let liveCombo = presentedGame.comboCount.indices.contains(attacker) ? presentedGame.comboCount[attacker] : 0
                if liveCombo <= 1 {
                    displayedComboDamage[attacker] = amount
                    if attacker == localFighterIndex { matchStats.activeComboDamage = amount }
                } else {
                    displayedComboDamage[attacker] += amount
                    if attacker == localFighterIndex { matchStats.activeComboDamage += amount }
                }
                if liveCombo >= 2 {
                    displayedCombo[attacker] = liveCombo
                    comboLingerUntil[attacker] = presentedGame.frame + 90 // 1.5s SF4 combo linger!
                }
                if attacker == localFighterIndex {
                    matchStats.lastComboDamage = matchStats.activeComboDamage
                }
            }
        }
        func setMajorCallout(_ text: String) {
            shortCallout = text
            shortCalloutUntil = presentedGame.frame + 48
        }
        // Detect newly launched signature Shadow/Special moves for authentic SF4 stylized Chinese move callouts + Practice Lab telemetry!
        for side in 0..<2 where presentedGame.fighters.indices.contains(side) {
            let f = presentedGame.fighters[side]
            if let atk = f.attack {
                let moveKey = "\(atk.move.rawValue):\(presentedGame.frame - atk.age)"
                if lastTrackedMoveKeys[side] != moveKey {
                    lastTrackedMoveKeys[side] = moveKey
                    let isBeast = presentedGame.emperorState(side)?.isBeastForm == true
                    if !setup.originalWeapons {
                        let sigName: String? = {
                            switch atk.move {
                            case .shogunFierceReprisal: return "狂澜报复"
                            case .shogunDespotism: return "霸王暴政"
                            case .legionShadowForward: return "哀恸祈祷"
                            case .legionShadowDown: return "裂地暗影斩"
                            case .legionShadowChain: return "暗影锁链"
                            case .emperorTransform: return "暗影化兽"
                            case .emperorBeastShadowJump: return "暗影跃爆"
                            case .skill2 where f.hero == .liu && isBeast: return "暗影裂爪"
                            case .monkeyHeavenlyPillar: return "天柱破防砸"
                            case .monkeyAscensionPlunge: return "腾云破空"
                            case .shogunShunGokuSatsu: return "瞬狱杀 · 极影穿身"
                            case .legionAbyssJudgement: return "军团裁决 · 暗狱锁斩"
                            case .monkeySkyShatter: return "齐天镇狱 · 擎天金箍"
                            case .emperorVoidCataclysm: return "暗影君威 · 虚空噬灭"
                            default: return nil
                            }
                        }()
                        if let sigName, canPresentStep {
                            activeMoveCallout = sigName
                            activeMoveCalloutUntil = presentedGame.frame + 56
                        }
                    }
                    if setup.mode == .practice && side == localFighterIndex {
                        let data = DuelGame.data(atk.move, hero: f.hero, chargeTicks: atk.chargeTicks,
                                                 ruleset: presentedGame.ruleset, isBeastForm: isBeast)
                        lastMoveFrameProfile = (data.startup, data.active, data.recovery)
                        let shortTag: String = {
                            switch atk.move {
                            case .jab, .cross, .finisher: return "武"
                            case .weaponForward: return "前+武"
                            case .weaponUp: return "上+武"
                            case .weaponDown: return "下+武"
                            case .weaponBack: return "后+武"
                            case .heavy: return "重击"
                            case .kick: return "踢"
                            case .kickForward: return "前+踢"
                            case .kickUp: return "上+踢"
                            case .kickDown: return "下+踢"
                            case .kickBack: return "后+踢"
                            case .wakeupKick: return "起身踢"
                            case .throwForward, .throwBack: return "摔投"
                            case .rollForward: return "前滚"
                            case .rollBack: return "后滚"
                            case .dashForward: return "前冲"
                            case .dashBack: return "后撤"
                            case .skill1, .legionShadowChain: return "远程"
                            default: return "暗影"
                            }
                        }()
                        practiceInputHistory.append(shortTag)
                        if practiceInputHistory.count > 6 {
                            practiceInputHistory.removeFirst(practiceInputHistory.count - 6)
                        }
                    }
                }
            } else {
                lastTrackedMoveKeys[side] = nil
            }
        }
        for side in 0..<2 where presentedGame.comboCount.indices.contains(side) {
            if presentedGame.comboCount[side] >= 2 {
                displayedCombo[side] = max(displayedCombo[side], presentedGame.comboCount[side])
                comboLingerUntil[side] = presentedGame.frame + 90
            }
            if presentedGame.comboCount[side] > matchStats.maxCombo[side] {
                matchStats.maxCombo[side] = presentedGame.comboCount[side]
                if side == localFighterIndex && matchStats.maxCombo[side] >= 5 {
                    DuelGameCenterService.shared.unlockAchievement(.comboFiveHit)
                }
            }
        }
        if setup.mode == .practice && !setup.originalWeapons {
            if practiceAutoShadow && presentedGame.frame % 18 == 0 && driver == .offline {
                game.grantPracticeShadowEnergy(side: localFighterIndex, resetCooldowns: true)
            }
            if let adv = presentedGame.frameAdvantage(attacker: localFighterIndex) {
                lastFrameAdvantage = adv
                frameAdvantageUntil = presentedGame.frame + 90
            } else if presentedGame.frame > frameAdvantageUntil && lastFrameAdvantage != nil {
                lastFrameAdvantage = nil
            }
            let localCombo = presentedGame.comboCount.indices.contains(localFighterIndex) ? presentedGame.comboCount[localFighterIndex] : 0
            if localCombo == 0 {
                matchStats.activeComboDamage = 0
            }
            if var tracker = activeComboTrial {
                let justFinished = tracker.observe(game: presentedGame, playerSide: localFighterIndex)
                if activeComboTrial != tracker {
                    activeComboTrial = tracker
                }
                if justFinished {
                    DuelRiftTowerStore.shared.completeComboTrial(tracker.trial)
                    setMajorCallout("试炼达成!")
                    feedback = "宗师道场 · \(tracker.trial.title) 达成 (+\(tracker.trial.rewardXP) XP)"
                    if canPresentStep { DuelHapticsEngine.shared.play(.perfectParry, intensity: 1.0) }
                }
            }
        }
        func damageKindRank(_ kind: DuelDamagePopup.Kind) -> Int {
            switch kind {
            case .chip: return 0
            case .normal: return 1
            case .shadow: return 2
            case .headshot: return 3
            case .critical: return 4
            }
        }
        var pendingDamage: [(amount: Int, kind: DuelDamagePopup.Kind)?] = [nil, nil]
        func queueDamage(defender: Int, amount: Int, kind: DuelDamagePopup.Kind) {
            guard amount > 0, (0..<2).contains(defender) else { return }
            if let existing = pendingDamage[defender] {
                let bestKind = damageKindRank(kind) >= damageKindRank(existing.kind) ? kind : existing.kind
                pendingDamage[defender] = (max(existing.amount, amount), bestKind)
            } else {
                pendingDamage[defender] = (amount, kind)
            }
        }
        var pendingHaptic: (pattern: DuelHapticsEngine.Pattern, intensity: Float, priority: Int)?
        func queueHaptic(_ pattern: DuelHapticsEngine.Pattern, intensity: Float, priority: Int) {
            if let existing = pendingHaptic, existing.priority > priority { return }
            pendingHaptic = (pattern, intensity, priority)
        }
        let haptics = DuelHapticsEngine.shared
        var countedCritThisTick = [false, false]
        for event in presentedGame.events {
            guard canPresentStep else { return }
            switch event {
            case .hit(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "命中 −\(damage)" : "受到攻击 −\(damage)"
                let shadowHit = presentedGame.shogunState(attacker)?.isInShadow == true ||
                    presentedGame.emperorState(attacker)?.isBeastForm == true ||
                    presentedGame.legionKingState(attacker)?.isShadowEmpowered == true ||
                    presentedGame.fighters[attacker].attack?.move.isShadowSkill == true ||
                    presentedGame.midnightState(attacker)?.isInShadowForm == true
                queueDamage(defender: 1 - attacker, amount: damage, kind: shadowHit ? .shadow : .normal)
                // Weight from the hit's freeze length (move weight), not combo-scaled damage.
                let weight = presentedGame.hitStop
                if weight >= 10 { queueHaptic(.heavyImpact, intensity: 1.0, priority: 3) }
                else if weight >= 7 { queueHaptic(.heavyImpact, intensity: 0.82, priority: 3) }
                else if weight >= 5 { queueHaptic(.lightTap, intensity: 0.78, priority: 2) }
                else { queueHaptic(.lightTap, intensity: 0.52, priority: 1) }
            case .blocked(let defender):
                let isLocalDefender = defender == localFighterIndex
                let isCrouchBlock = presentedGame.fighters.indices.contains(defender) && presentedGame.fighters[defender].isCrouching
                feedback = isLocalDefender ? (isCrouchBlock ? "蹲防无伤" : "防御成功") : (isCrouchBlock ? "对手蹲防格挡" : "对手防御成功")
                if (0..<2).contains(defender) {
                    blockPulseSerial[defender] &+= 1
                    sideBlockBadges[defender] = SideBlockBadge(
                        id: blockPulseSerial[defender],
                        text: isCrouchBlock ? "蹲防 · 无伤" : "格挡",
                        isPerfect: false,
                        isZeroChip: isCrouchBlock
                    )
                    blockBadgeUntil[defender] = presentedGame.frame + 46
                }
                queueHaptic(isLocalDefender ? .blockParry : .enemyBlocked, intensity: isLocalDefender ? 0.74 : 0.68, priority: 2)
            case .guardBreak(let defender):
                matchStats.guardBreaks[1 - defender] += 1
                feedback = defender == localFighterIndex ? "防御被击破" : "击破对手防御"
                setMajorCallout("破防!")
                if defender != localFighterIndex {
                    DuelGameCenterService.shared.unlockAchievement(.firstGuardBreak)
                }
                queueHaptic(.guardBreakShatter, intensity: 1.0, priority: 6)
            case .perfectParry(let defender, _):
                matchStats.perfectParries[defender] += 1
                feedback = defender == localFighterIndex ? "完美弹反 · 敌阵破绽！" : "遭对手完美弹反！"
                setMajorCallout("完美弹反!")
                if (0..<2).contains(defender) {
                    blockPulseSerial[defender] &+= 1
                    sideBlockBadges[defender] = SideBlockBadge(
                        id: blockPulseSerial[defender],
                        text: "完美弹反!",
                        isPerfect: true,
                        isZeroChip: true
                    )
                    blockBadgeUntil[defender] = presentedGame.frame + 54
                }
                if defender == localFighterIndex {
                    DuelGameCenterService.shared.unlockAchievement(.firstPerfectParry)
                }
                queueHaptic(.perfectParry, intensity: 1.0, priority: 7)
            case .perfectEvade(let defender, _):
                matchStats.perfectEvades[defender] += 1
                feedback = defender == localFighterIndex ? "极限闪避 · 瞬时反击窗口！" : "对手极限闪避！"
                setMajorCallout("极限闪避!")
                if defender == localFighterIndex {
                    DuelGameCenterService.shared.unlockAchievement(.firstPerfectEvade)
                }
                queueHaptic(.perfectEvade, intensity: 1.0, priority: 6)
            case .counterHit(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "破招反击 −\(damage)!" : "遭到破招反击 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("破招!")
                queueHaptic(.critClashDoublePulse, intensity: 0.95, priority: 5)
            case .bladeClash(_, let y):
                let isThrowTech = y == 1120 && presentedGame.fighters.count == 2 &&
                    presentedGame.fighters[0].attack == nil && presentedGame.fighters[1].attack == nil &&
                    presentedGame.fighters[0].stun == 8 && presentedGame.fighters[1].stun == 8
                if isThrowTech {
                    feedback = "成功拆投 · 双方弹开！"
                    setMajorCallout("拆投!")
                } else {
                    matchStats.bladeClashes += 1
                    feedback = "双刃相交 · 拼刀弹开！"
                    setMajorCallout("拼刀!")
                }
                queueHaptic(.critClashDoublePulse, intensity: 1.0, priority: 6)
            case .wallSplat(let defender):
                feedback = defender == localFighterIndex ? "撞墙硬直 · 露出破绽！" : "对手撞墙硬直！"
                setMajorCallout("撞墙!")
                queueHaptic(.groundBounce, intensity: 0.92, priority: 5)
            case .whiff(let attacker): if attacker == localFighterIndex { feedback = "未命中 · 留意距离与前摇" }
            case .jumped: break
            case .grappleStarted(let attacker):
                feedback = attacker == localFighterIndex ? "擒拿成功 · 抓肩摔倒" : "被对手擒拿 · 抓肩摔倒"
                setMajorCallout("擒拿!")
            case .grappleSlam(let attacker): feedback = attacker == localFighterIndex ? "锁臂压制 · 3 秒" : "被锁臂压制 · 3 秒"; queueHaptic(.heavyImpact, intensity: 0.65, priority: 3)
            case .grappleReleased(let attacker): feedback = attacker == localFighterIndex ? "震地击退" : "被震地击退"; queueHaptic(.groundBounce, intensity: 0.90, priority: 5)
            case .grappleClash: feedback = "双方抓取相抵 · 拉开距离"
            case .shogunShadowForm(let fighter):
                feedback = fighter == localFighterIndex ? "暗影入体 · 暗影技就绪" : "对手进入暗影形态"
                setMajorCallout("暗影形态")
                queueHaptic(.shadowSurge, intensity: 0.85, priority: 5)
            case .shogunCataclysm(let fighter):
                feedback = fighter == localFighterIndex ? "暗影灾变爆发 · 决杀一击！" : "对手爆发暗影灾变！"
                setMajorCallout("暗影灾变")
                queueHaptic(.shadowSurge, intensity: 1.0, priority: 7)
            case .shogunCataclysmStrike(let attacker, let damage):
                matchStats.shadowDamage[attacker] += damage
                feedback = attacker == localFighterIndex ? "暗影决杀 −\(damage)!" : "遭到暗影决杀 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("暗影决杀!")
                queueHaptic(.critClashDoublePulse, intensity: 1.0, priority: 7)
            case .shogunCompanionHit(let owner, let damage):
                feedback = owner == localFighterIndex ? "死士破防重斩 −\(damage)!" : "遭死士破防重斩 −\(damage)!"
                queueDamage(defender: 1 - owner, amount: damage, kind: .shadow)
                setMajorCallout("死士斩!")
                queueHaptic(.heavyImpact, intensity: 0.90, priority: 5)
            case .shogunArmorAbsorbed(let defender):
                feedback = defender == localFighterIndex ? "霸体硬抗攻击！" : "对手霸体硬抗！"
                setMajorCallout("霸体!")
                queueHaptic(.blockParry, intensity: 0.86, priority: 4)
            case .shogunRevived(let fighter):
                feedback = fighter == localFighterIndex ? "压迫领主 · 死士代死重生！" : "对手死士代死重生！"
                setMajorCallout("死士代死")
                queueHaptic(.shadowSurge, intensity: 1.0, priority: 7)
            case .shogunCritical(let attacker, let damage):
                if !countedCritThisTick[attacker] {
                    countedCritThisTick[attacker] = true
                    matchStats.criticalHits[attacker] += 1
                }
                feedback = attacker == localFighterIndex ? "暴击重创 −\(damage)!" : "遭受暴击重创 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("暴击!")
                queueHaptic(.critClashDoublePulse, intensity: 0.96, priority: 6)
            case .inquisitorStigmataApplied(let defender):
                feedback = defender == localFighterIndex ? "身中圣痕 · 击中对方可驱散" : "圣痕烙印 · 圣光吸血燃能"
                queueHaptic(.lightTap, intensity: 0.65, priority: 2)
            case .inquisitorStigmataFlash(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "圣痕引爆浮空 −\(damage)!" : "圣痕爆发浮空 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("圣痕引爆!")
                queueHaptic(.critClashDoublePulse, intensity: 0.95, priority: 5)
            case .inquisitorFormOfLight(let fighter):
                feedback = fighter == localFighterIndex ? "圣光形态降临 · 腾空破防！" : "对手开启圣光形态！"
                setMajorCallout("圣光形态")
                queueHaptic(.shadowSurge, intensity: 0.92, priority: 6)
            case .inquisitorLightFormBroken(let defender):
                feedback = defender == localFighterIndex ? "圣光被击落 · 损失50%圣光！" : "击落对手圣光形态！"
                setMajorCallout("圣光击落!")
                queueHaptic(.guardBreakShatter, intensity: 0.92, priority: 6)
            case .inquisitorSalvationStrike(let attacker, _, let damage):
                if damage > 0 {
                    feedback = attacker == localFighterIndex ? "救赎光柱天降 −\(damage)!" : "遭到救赎光柱 −\(damage)!"
                    queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                    setMajorCallout("救赎光柱!")
                    queueHaptic(.heavyImpact, intensity: 0.90, priority: 5)
                }
            case .nonnaFlameForm(let fighter):
                feedback = fighter == localFighterIndex ? "烈焰形态爆发 · 真身破防！" : "对手爆发烈焰形态！"
                setMajorCallout("烈焰形态")
                queueHaptic(.shadowSurge, intensity: 0.94, priority: 6)
            case .nonnaWolfHit(let owner, let damage):
                feedback = owner == localFighterIndex ? "花焰灵狼扑杀 −\(damage)" : "被花焰灵狼扑击 −\(damage)"
                queueDamage(defender: 1 - owner, amount: damage, kind: .normal)
                queueHaptic(.heavyImpact, intensity: 0.72, priority: 3)
            case .nonnaOwlHit(let owner, let damage, let returned):
                queueDamage(defender: 1 - owner, amount: damage, kind: returned ? .critical : .normal)
                if returned {
                    feedback = owner == localFighterIndex ? "灵枭召回定身 −\(damage)!" : "被灵枭回飞定身 −\(damage)!"
                    setMajorCallout("灵枭定身!")
                    queueHaptic(.heavyImpact, intensity: 0.86, priority: 4)
                } else {
                    feedback = owner == localFighterIndex ? "灵枭扑击 −\(damage) · 再按召回" : "被灵枭锁定 −\(damage)"
                    queueHaptic(.lightTap, intensity: 0.60, priority: 2)
                }
            case .nonnaTrueShapeStrike(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "烈焰真身重击 −\(damage)!" : "遭到烈焰真身重击 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("真身爆发!")
                queueHaptic(.critClashDoublePulse, intensity: 0.95, priority: 5)
            case .nonnaTrueShapeExecute(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "弱肉强食 · 烈焰真身斩杀 −\(damage)!" : "遭到烈焰真身斩杀 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("真身斩杀!")
                queueHaptic(.critClashDoublePulse, intensity: 1.0, priority: 7)
            case .midnightShadowShift(let fighter):
                feedback = fighter == localFighterIndex ? "影移虚化 · 精准瞬移！" : "对手影移虚化！"
                setMajorCallout("影移虚化")
                queueHaptic(.lightTap, intensity: 0.58, priority: 2)
            case .midnightNocturneBurst(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "四层夜曲破防暴击 −\(damage)!" : "遭到夜曲破防暴击 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .shadow)
                setMajorCallout("夜曲破防!")
                queueHaptic(.guardBreakShatter, intensity: 1.0, priority: 6)
            case .midnightBlinkCounter(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "瞬闪冻结反击 −\(damage) · 回血！" : "被瞬闪冻结反击 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .shadow)
                setMajorCallout("瞬闪冻结!")
                queueHaptic(.critClashDoublePulse, intensity: 0.95, priority: 6)
            case .midnightRemovalStrike(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "暗影抹除 −\(damage) · 清空对手能量！" : "遭到暗影抹除 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .shadow)
                setMajorCallout("暗影抹除!")
                queueHaptic(.shadowSurge, intensity: 1.0, priority: 6)
            case .headHit(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "爆头命中 −\(damage)!" : "遭到爆头重击 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .headshot)
                setMajorCallout("爆头!")
                queueHaptic(.critClashDoublePulse, intensity: 0.90, priority: 5)
            case .criticalHit(let attacker, let damage):
                if !countedCritThisTick[attacker] {
                    countedCritThisTick[attacker] = true
                    matchStats.criticalHits[attacker] += 1
                }
                feedback = attacker == localFighterIndex ? "暴击击倒 −\(damage)!" : "遭受暴击击倒 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("暴击!")
                queueHaptic(.critClashDoublePulse, intensity: 0.96, priority: 6)
            case .chipDamage(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "对手自动格挡 · 穿透 −\(damage)" : "自动格挡 · 穿透 −\(damage)"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .chip)
                queueHaptic(.blockParry, intensity: 0.50, priority: 1)
            case .throwHit(let attacker, let damage, let backThrow):
                let atkMove = presentedGame.fighters.indices.contains(attacker)
                    ? presentedGame.fighters[attacker].attack?.move : nil
                let isWuYongImpaleFling = presentedGame.fighters.indices.contains(attacker)
                    && presentedGame.fighters[attacker].hero == .wuYong
                    && backThrow
                    && atkMove != .throwBack && atkMove != .throwForward
                if isWuYongImpaleFling {
                    feedback = attacker == localFighterIndex ? "太刀贯刺甩飞 −\(damage)!" : "遭太刀贯刺甩飞 −\(damage)!"
                    queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                    setMajorCallout("贯刺甩飞!")
                    queueHaptic(.groundBounce, intensity: 1.0, priority: 6)
                } else {
                    let kind = backThrow ? "背投换边" : "过肩摔"
                    feedback = attacker == localFighterIndex ? "\(kind)破防 −\(damage)!" : "遭到\(kind) −\(damage)!"
                    queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                    setMajorCallout(backThrow ? "背投换边!" : "过肩摔!")
                    queueHaptic(.groundBounce, intensity: 0.94, priority: 5)
                }
            case .inquisitorSalvationEcho(let attacker, _, let damage):
                if damage > 0 {
                    feedback = attacker == localFighterIndex ? "圣光意志二段天罚 −\(damage)!" : "遭到圣光二段天罚 −\(damage)!"
                    queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                    setMajorCallout("圣光天罚!")
                    queueHaptic(.heavyImpact, intensity: 0.90, priority: 5)
                }
            case .emperorTransformed(let fighter, let damage):
                if damage > 0 { matchStats.shadowDamage[fighter] += damage }
                feedback = fighter == localFighterIndex ? "暗影兽形态降临 · 爪击吸血！" : "对手化身为暗影兽！"
                setMajorCallout("暗影兽!")
                queueHaptic(.shadowSurge, intensity: 1.0, priority: 6)
            case .emperorLifesteal(let fighter, let healed):
                if fighter == localFighterIndex && healed > 0 {
                    feedback = "暗影噬血 +\(healed)"
                }
            case .legionChainSnag(let attacker, let damage):
                feedback = attacker == localFighterIndex ? "暗影锁链摔地重创 −\(damage)!" : "被暗影锁链摔砸在地 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .shadow)
                setMajorCallout("锁链摔地!")
                queueHaptic(.groundBounce, intensity: 0.98, priority: 6)
            case .legionDarkIncarnation(let fighter):
                feedback = fighter == localFighterIndex ? "暗影化身 · 死境重生！" : "对手触发暗影化身重生！"
                setMajorCallout("暗影化身!")
                queueHaptic(.shadowSurge, intensity: 1.0, priority: 7)
            case .monkeyAscensionPerch(let fighter):
                feedback = fighter == localFighterIndex ? "腾云攀棍 · 凌空规避低中招！" : "对手腾云攀棍！"
                setMajorCallout("腾云攀棍")
                queueHaptic(.lightTap, intensity: 0.72, priority: 3)
            case .monkeyPerchEvade(let fighter):
                feedback = fighter == localFighterIndex ? "凌空闪避 · 暗影蓄能！" : "对手攀棍闪避！"
                setMajorCallout("凌空闪避!")
                queueHaptic(.lightTap, intensity: 0.62, priority: 3)
            case .monkeyPillarSlam(let attacker, let damage):
                matchStats.shadowDamage[attacker] += damage
                feedback = attacker == localFighterIndex ? "定海神柱破防重砸 −\(damage)!" : "遭到定海神柱重砸 −\(damage)!"
                queueDamage(defender: 1 - attacker, amount: damage, kind: .critical)
                setMajorCallout("定海神柱!")
                queueHaptic(.groundBounce, intensity: 1.0, priority: 6)
            case .squadTagIn(let side, let taggedHero):
                feedback = side == localFighterIndex ? "接力登场 · \(taggedHero.name) 出阵！" : "对手换人 · \(taggedHero.name) 出阵！"
                setMajorCallout("\(taggedHero.name) 登场!")
                queueHaptic(.shadowSurge, intensity: 0.88, priority: 5)
            case .roundEnded(let winner):
                feedback = winner == nil ? "平局 · 重赛" : winner == localFighterIndex ? "拿下一局" : "对手拿下一局"
                shortCallout = ""
                activeMoveCallout = ""
                sideDamagePopups = [nil, nil]
                sideDamagePopupHistory = [[], []]
                sideBlockBadges = [nil, nil]
                blockBadgeUntil = [0, 0]
                displayedCombo = [0, 0]
                displayedComboDamage = [0, 0]
            }
            guard canPresentStep else { return }
            feedbackUntil = presentedGame.frame + 75
        }
        guard canPresentStep else { return }
        for side in 0..<2 {
            if let coalesced = pendingDamage[side] {
                recordDamage(defender: side, amount: coalesced.amount, kind: coalesced.kind)
            }
        }
        if let h = pendingHaptic {
            haptics.play(h.pattern, intensity: h.intensity)
        }
        if presentedGame.frame > feedbackUntil && !feedback.isEmpty { feedback = "" }
        if presentedGame.frame > shortCalloutUntil && !shortCallout.isEmpty { shortCallout = "" }
        if presentedGame.frame > activeMoveCalloutUntil && !activeMoveCallout.isEmpty { activeMoveCallout = "" }
        for side in 0..<2 {
            if presentedGame.frame > popupUntil[side] && (sideDamagePopups[side] != nil || !sideDamagePopupHistory[side].isEmpty) {
                sideDamagePopups[side] = nil
                sideDamagePopupHistory[side].removeAll(keepingCapacity: true)
            }
            if presentedGame.frame > blockBadgeUntil[side] && sideBlockBadges[side] != nil {
                sideBlockBadges[side] = nil
            }
            let liveCombo = presentedGame.comboCount.indices.contains(side) ? presentedGame.comboCount[side] : 0
            if liveCombo < 2 && presentedGame.frame > comboLingerUntil[side] && displayedCombo[side] > 0 {
                displayedCombo[side] = 0
                displayedComboDamage[side] = 0
            }
        }
        // Drive 30Hz direct UIKit touch-button readiness & radial charge arcs without triggering SwiftUI HUD rebuilds!
        if serial % 2 == 0 || !presentedGame.events.isEmpty {
            refreshControlsReadiness?()
        }
        let snapshot = makeHUDSnapshot(for: presentedGame)
        let shouldPublish: Bool
        if setup.originalWeapons {
            shouldPublish = serial % 6 == 0 || !presentedGame.events.isEmpty || snapshot != lastHUDSnapshot
        } else if needsAccessibilityPositionRefresh {
            shouldPublish = serial % 12 == 0 || snapshot != lastHUDSnapshot
        } else {
            shouldPublish = snapshot != lastHUDSnapshot
        }
        if shouldPublish {
            lastHUDSnapshot = snapshot
            objectWillChange.send()
        }
    }
    private func makeHUDSnapshot(for g: DuelGame) -> HUDSnapshot {
        let phaseTag: Int
        switch g.phase {
        case .fighting: phaseTag = 0
        case .roundBreak: phaseTag = 1
        case .matchOver: phaseTag = 2
        }
        func fighterEnergyAndFlags(_ i: Int) -> (Int, Int) {
            let f = g.fighters[i]
            var energy = f.energy
            // Omit `f.guarding` so idle/walk guard transitions never trigger full SwiftUI HUD rebuilds;
            // actual block events drive `blockPulseSerial` and `sideBlockBadges` deterministically!
            var bits = (f.parryEmpowerTicks > 0 ? 1 : 0)
            if let s = g.shogunState(i) {
                energy = s.shadowEnergy
                if s.isInShadow { bits |= 4 }
                if s.isCataclysm { bits |= 8 }
                if s.canUseShadowAbility { bits |= 16 }
                if s.isCompanionAvailable { bits |= 32 }
                if s.agonyRemainingTicks > 0 { bits |= 64 }
            } else if let e = g.emperorState(i) {
                energy = e.shadowEnergy
                if e.isBeastForm { bits |= 4 }
                if e.canTransformToBeast { bits |= 8 }
                if e.canCastBeastShadow { bits |= 16 }
            } else if let l = g.legionKingState(i) {
                energy = l.shadowEnergy
                if l.isShadowEmpowered { bits |= 4 }
                if l.canCastShadowAbility { bits |= 8 }
                if l.canCastChain { bits |= 16 }
            } else if let m = g.monkeyKingState(i) {
                energy = m.shadowEnergy
                if m.hasHeavenlyAura { bits |= 4 }
                if m.isPerchedOnPillar { bits |= 8 }
                if m.canCastHeavenlyPillar { bits |= 16 }
            } else if let q = g.inquisitorState(i) {
                energy = q.lightPower
                if q.isInFormOfLight { bits |= 4 }
                if q.canEnterFormOfLight { bits |= 8 }
            } else if let n = g.nonnaState(i) {
                energy = n.flamePower
                if n.isInFlameForm { bits |= 4 }
                if n.canEnterFlameForm { bits |= 8 }
            } else if let d = g.midnightState(i) {
                energy = d.shadowEnergy
                if d.isInShadowForm { bits |= 4 }
                if d.canUseRemoval { bits |= 8 }
                if d.canUseBlink { bits |= 16 }
            }
            return (energy, bits)
        }
        let f0 = g.fighters[0]
        let f1 = g.fighters[1]
        let ef0 = fighterEnergyAndFlags(0)
        let ef1 = fighterEnergyAndFlags(1)
        return HUDSnapshot(
            phaseTag: phaseTag,
            timerSec: g.remainingTicks / 60,
            wins0: g.wins[0],
            wins1: g.wins[1],
            hp0: f0.health,
            hp1: f1.health,
            guard0: f0.guardMeter / 50,
            guard1: f1.guardMeter / 50,
            energy0: ef0.0 / 4,
            energy1: ef1.0 / 4,
            formBits0: ef0.1,
            formBits1: ef1.1,
            hero0: f0.hero,
            hero1: f1.hero,
            popup0: sideDamagePopups[0]?.id ?? 0,
            popup1: sideDamagePopups[1]?.id ?? 0,
            blockBadge0: sideBlockBadges[0]?.id ?? 0,
            blockBadge1: sideBlockBadges[1]?.id ?? 0,
            blockPulse0: blockPulseSerial[0],
            blockPulse1: blockPulseSerial[1],
            combo0: displayedCombo[0],
            combo1: displayedCombo[1],
            comboDmg0: displayedComboDamage[0],
            comboDmg1: displayedComboDamage[1],
            feedback: feedback,
            shortCallout: shortCallout,
            activeMoveCallout: activeMoveCallout
        )
    }
    func metrics(_ value: String) {
        report = value
        if showBoxes { objectWillChange.send() }
    }
    func characterLoaded(_ status: String) { characterStatus = status }
    func characterFailed() { loadError = "人物资源无法载入，请返回后重试。"; pause() }
    func shutdown() {
        guard !ended else { return }
        ended = true
        preparedLocalPalace = nil
        musicWorld = nil
        let controls = offlineControls; offlineControls = nil
        controls?.shutdown()
        // Delay this pending-only notification until shutdown releases assets.
        // Its failure callback may immediately start loading a fresh match.
        let preparationInvalidated = takePendingNetworkPreparationInvalidation()
        pause(); renderPause = nil; inputReset = nil; refreshControlsReadiness = nil; didSimulateStep = nil; didReset = nil
        didRequestAuthoritativeStop = nil
        if usesUnityRenderer {
            DuelUnityRuntime.shared.onHudSnapshotUpdated = nil
        }
        if usesVerifiedPreparedResources {
            let prepared = preparedResources
            preparedResources = nil; preparedSessionClaim = nil
            prepared?.release()
        } else {
            weaponAssets?.releaseCharacters()
        }
        // UIKit can retain the closed SceneKit view and its session until a
        // later event. Release the resource owner at teardown, not at deinit.
        weaponAssets = nil
        preparationInvalidated?()
    }
}

// Own the non-Sendable observer in a nonisolated object, so its destruction does
// not read actor-isolated session state under Swift's complete concurrency checks.
private final class DuelInterruptionObserver {
    var tokens: [NSObjectProtocol] = []
    deinit { for token in tokens { NotificationCenter.default.removeObserver(token) } }
}

/// Retained before mounting, independently of coordinator.presentation. A
/// successful milestone is renderer/control preparation, not verified loading
/// or permission to start. The loader must retain this owner until teardown.
// The explicit publisher is actor-confined too. Xcode 26's Swift 6.2+
// isolated conformance keeps its ObservableObject witness on MainActor rather
// than exporting a non-Sendable publisher through a nonisolated requirement.
@MainActor
final class DuelNetworkMatchPreparation: @MainActor ObservableObject, Identifiable {
    enum Failure: Error, Equatable {
        case invalidSession, alreadyOwned, rendererFailed, controlsUnavailable, detached, replaced
    }
    struct Receipt: Equatable {
        let owner: UUID
        let initialScenePrepared: Bool
        let runtimeEffectVariantsPrepared: Bool
        let controlsPrepared: Bool
        /// True only for a live single-session verifier owner, exact retained
        /// objects and attached roots after actual scene/control preparation.
        let verifiedResourceOwnershipComplete: Bool
    }
    enum State: Equatable { case waitingForMount, preparing, prepared(Receipt), failed(Failure), cancelled }
    typealias Completion = @MainActor (Result<Receipt, Failure>) -> Void
    let objectWillChange = ObservableObjectPublisher()
    let id = UUID()
    let session: DuelSession
    private(set) var state = State.waitingForMount
    private var completion: Completion?
    private var invalidated: (@MainActor (Failure) -> Void)?
    private var exitRequested = false
    private weak var world: DuelWorldView?
    private weak var controls: DuelNetworkControlsView?
    private var sceneReceipt: DuelWorldView.PreparationReceipt?
    private var controlsPrepared = false
    private var completing = false
    private(set) var permitsFixture = false
    private var closed = false
    private let requiresVerifiedOwnership: Bool

    init(session: DuelSession, prepared: DuelNetworkPreparedResources,
         invalidated: (@MainActor (Failure) -> Void)? = nil,
         completion: @escaping Completion) throws {
        guard session.awaitingNetworkPreparation, session.preparedResources === prepared,
              session.hasLiveVerifiedResources else { throw Failure.invalidSession }
        self.session = session; self.completion = completion; self.invalidated = invalidated
        requiresVerifiedOwnership = true
        guard session.claimNetworkMount(id, invalidated: { [weak self] in self?.fail(.invalidSession) }) else {
            throw Failure.alreadyOwned
        }
    }

    /// Retained legacy seam. It can prepare a scene but never issue a full
    /// verified-resource receipt. Full-path sessions require the owner overload.
    init(session: DuelSession, invalidated: (@MainActor (Failure) -> Void)? = nil,
         completion: @escaping Completion) throws {
        guard session.awaitingNetworkPreparation, !session.usesVerifiedPreparedResources,
              session.committedConfiguration != nil, session.weaponAssets != nil,
              session.game.weaponFight != nil else { throw Failure.invalidSession }
        self.session = session; self.completion = completion; self.invalidated = invalidated
        requiresVerifiedOwnership = false
        guard session.claimNetworkMount(id, invalidated: { [weak self] in self?.fail(.invalidSession) }) else {
            throw Failure.alreadyOwned
        }
    }
    #if DEBUG
    init(testing session: DuelSession, invalidated: (@MainActor (Failure) -> Void)? = nil,
         completion: @escaping Completion) throws {
        guard session.isPresentationFixture, session.awaitingNetworkPreparation,
              !session.usesVerifiedPreparedResources else { throw Failure.invalidSession }
        self.session = session; self.completion = completion; self.invalidated = invalidated; permitsFixture = true
        requiresVerifiedOwnership = false
        guard session.claimNetworkMount(id, invalidated: { [weak self] in self?.fail(.invalidSession) }) else {
            throw Failure.alreadyOwned
        }
    }
    #endif

    #if DEBUG
    var preparationPhaseDescription: String {
        "state=\(state), closed=\(closed), sceneReceipt=\(sceneReceipt != nil), controlsPrepared=\(controlsPrepared), " +
        "world=[\(world?.preparationPhaseDescription ?? "not attached")], " +
        "controls=[\(controls?.preparationPhaseDescription ?? "not attached")]"
    }
    #endif
    var loadingText: String {
        switch state {
        case .waitingForMount: return "正在安装联机画面与操作界面"
        case .preparing: return "正在准备联机画面"
        case .prepared: return "画面已准备，等待资源确认与联机开始"
        case .failed: return "联机画面准备失败，请退出重试"
        case .cancelled: return "联机准备已结束"
        }
    }
    func attach(_ view: DuelWorldView) {
        guard view.represents(session) else { fail(.replaced); return }
        guard !closed, world == nil else { view.shutdown(); fail(.replaced); return }
        world = view
        state = .preparing; objectWillChange.send()
        guard !closed else { view.shutdown(); return }
        do {
            try view.prepareNetworkScene(owner: id, invalidated: { [weak self] failure in
                self?.fail(failure == .detached ? .detached : failure == .rendererFailed ? .rendererFailed : .replaced)
            }, changed: { [weak self] in self?.finishIfPrepared() }) { [weak self, weak view] result in
                guard let self, let view, !self.closed, self.world === view else { return }
                switch result {
                case .failure(let error): self.fail(error == .detached ? .detached : .rendererFailed)
                case .success(let receipt):
                    guard receipt.owner == self.id else { self.fail(.replaced); return }
                    self.sceneReceipt = receipt
                    self.finishIfPrepared()
                }
            }
        } catch { fail(.rendererFailed) }
    }
    func attach(_ view: DuelNetworkControlsView) -> Bool {
        guard !closed, controls == nil, view.ownerID == id else { fail(.replaced); return false }
        if requiresVerifiedOwnership, !session.claimPreparedControls(view, owner: id) {
            fail(.replaced); return false
        }
        controls = view
        return true
    }
    func controlsDidPrepare(_ view: DuelNetworkControlsView) {
        guard !closed, controls === view else { return }
        controlsPrepared = true
        finishIfPrepared()
    }
    func controlsDidFail(_ view: DuelNetworkControlsView, detached: Bool = false) {
        guard !closed, controls === view else { return }
        fail(detached ? .detached : .controlsUnavailable)
    }
    private func finishIfPrepared() {
        guard !closed, !completing, completion != nil else { return }
        guard session.awaitingNetworkPreparation else { fail(.invalidSession); return }
        guard controlsPrepared, let sceneReceipt, let world, let controls else { return }
        guard world.hasPreparedSceneIdentity(owner: id) else { fail(.replaced); return }
        guard world.hasUsableMountedBounds, controls.currentPreparationReady else { return }
        let verified = verifiedOwnership(world: world, controls: controls, sceneReceipt: sceneReceipt)
        guard !requiresVerifiedOwnership || verified else { fail(.replaced); return }
        // Reserve this completion before publishing. Observers may synchronously
        // mutate layout/scene/session or cancel; revalidate after they return.
        guard let callback = completion else { return }
        completing = true
        defer { completing = false }
        let receipt = Receipt(owner: id, initialScenePrepared: sceneReceipt.initialScenePrepared,
            runtimeEffectVariantsPrepared: sceneReceipt.runtimeEffectVariantsPrepared,
            controlsPrepared: true, verifiedResourceOwnershipComplete: verified)
        state = .prepared(receipt); objectWillChange.send()
        guard !closed else { return }
        guard session.awaitingNetworkPreparation else { fail(.invalidSession); return }
        guard world.hasPreparedSceneIdentity(owner: id), world.hasUsableMountedBounds,
              controls.currentPreparationReady,
              !requiresVerifiedOwnership || verifiedOwnership(world: world, controls: controls,
                                                               sceneReceipt: sceneReceipt) else {
            fail(.replaced); return
        }
        completion = nil
        // The completion may synchronously install the coordinator stop hook
        // and start the match. This pending-only hook must no longer own it.
        session.releaseNetworkPreparation(id)
        callback(.success(receipt))
    }
    private func verifiedOwnership(world: DuelWorldView, controls: DuelNetworkControlsView,
                                   sceneReceipt: DuelWorldView.PreparationReceipt) -> Bool {
        requiresVerifiedOwnership && !permitsFixture && sceneReceipt.initialScenePrepared &&
            sceneReceipt.runtimeEffectVariantsPrepared && world.usedActualScenePreparation &&
            session.ownsVerifiedMount(world: world, controls: controls, owner: id) &&
            world.hasVerifiedResourceIdentity && controls.hasVerifiedResourceIdentity
    }
    func fail(_ failure: Failure) {
        guard !closed else { return }
        closed = true
        let callback = completion, onInvalidated = invalidated
        completion = nil; invalidated = nil
        state = .failed(failure)
        dispose()
        objectWillChange.send()
        if let callback { callback(.failure(failure)) }
        else { onInvalidated?(failure) }
    }
    func requestExit(_ action: () -> Void) {
        guard !exitRequested else { return }
        exitRequested = true
        cancel(); action()
    }
    func cancel() {
        guard !closed else { return }
        closed = true; completion = nil; invalidated = nil; state = .cancelled
        dispose(); objectWillChange.send()
    }
    private func dispose() {
        // Invalidate before any UIKit/session callbacks. These objects belong
        // only to this mount; a new match must use a fresh session and owner.
        let oldWorld = world, oldControls = controls
        world = nil; controls = nil; sceneReceipt = nil
        session.releaseNetworkPreparation(id)
        oldControls?.shutdown(); oldWorld?.shutdown(); session.shutdown()
    }
}

struct DuelMatchView: View {
    private let setup: DuelSetup?
    private let preparation: DuelNetworkMatchPreparation?
    private let shadowArenaNetworkSession: DuelSession?
    private let networkRematchVoted: Bool
    private let onNetworkRematch: (() -> Void)?
    private let onNetworkReturnToLobby: (() -> Void)?
    private let onExit: (() -> Void)?
    private let verifiedIndex: DuelWeaponAssetIndex?
    private let onTowerAdvance: ((DuelRiftRelic) -> Void)?
    private let onTowerRestart: (() -> Void)?
    init(setup: DuelSetup, verifiedIndex: DuelWeaponAssetIndex? = nil,
         onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil,
         onTowerRestart: (() -> Void)? = nil) {
        self.setup = setup; self.verifiedIndex = verifiedIndex; preparation = nil
        shadowArenaNetworkSession = nil; networkRematchVoted = false
        onNetworkRematch = nil; onNetworkReturnToLobby = nil; onExit = nil
        self.onTowerAdvance = onTowerAdvance; self.onTowerRestart = onTowerRestart
    }
    init(external preparation: DuelNetworkMatchPreparation, onExit: @escaping () -> Void) {
        setup = nil; verifiedIndex = nil; self.preparation = preparation
        shadowArenaNetworkSession = nil; networkRematchVoted = false
        onNetworkRematch = nil; onNetworkReturnToLobby = nil; self.onExit = onExit
        onTowerAdvance = nil; onTowerRestart = nil
    }
    init(shadowArenaNetwork session: DuelSession,
         rematchVoted: Bool = false,
         onRematch: (() -> Void)? = nil,
         onReturnToLobby: (() -> Void)? = nil,
         onExit: @escaping () -> Void) {
        setup = nil; verifiedIndex = nil; preparation = nil
        shadowArenaNetworkSession = session; networkRematchVoted = rematchVoted
        onNetworkRematch = onRematch; onNetworkReturnToLobby = onReturnToLobby; self.onExit = onExit
        onTowerAdvance = nil; onTowerRestart = nil
    }
    @ViewBuilder var body: some View {
        if let preparation, let onExit {
            DuelNetworkMatchContent(preparation: preparation, onExit: onExit).id(preparation.id)
        } else if let shadowArenaNetworkSession, let onExit {
            DuelMatchContent(
                session: shadowArenaNetworkSession,
                onExit: onExit,
                networkRematchVoted: networkRematchVoted,
                onNetworkRematch: onNetworkRematch,
                onNetworkReturnToLobby: onNetworkReturnToLobby
            )
            .id(ObjectIdentifier(shadowArenaNetworkSession))
        } else if let setup {
            if setup.originalWeapons && (setup.hero == .ember || setup.opponentHero == .ember) {
                DuelPreparingLocalMatch(setup: setup, verifiedIndex: verifiedIndex).id(setup.id)
                    .modifier(ArenaLandscape())
            } else if !setup.originalWeapons {
                DuelPreparingOriginalMatch(
                    setup: setup,
                    verifiedIndex: verifiedIndex,
                    onTowerAdvance: onTowerAdvance,
                    onTowerRestart: onTowerRestart
                ).id(setup.id)
                    .modifier(ArenaLandscape())
            } else {
                DuelOfflineMatchContent(
                    setup: setup,
                    verifiedIndex: verifiedIndex,
                    onTowerAdvance: onTowerAdvance,
                    onTowerRestart: onTowerRestart
                )
            }
        }
    }
}

/// Ensures both Shadow Arena fighters, procedural VFX textures, and PCM SFX buffers are
/// warmed off the main thread before mounting `DuelWorld`. When the lobby already prewarmed
/// both fighters into memory, `ready` starts `true` so match entry is instant (0 extra frames).
@MainActor
private struct DuelPreparingOriginalMatch: View {
    let setup: DuelSetup
    let verifiedIndex: DuelWeaponAssetIndex?
    var onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil
    var onTowerRestart: (() -> Void)? = nil
    @State private var ready: Bool

    init(setup: DuelSetup, verifiedIndex: DuelWeaponAssetIndex?,
         onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil,
         onTowerRestart: (() -> Void)? = nil) {
        self.setup = setup
        self.verifiedIndex = verifiedIndex
        self.onTowerAdvance = onTowerAdvance
        self.onTowerRestart = onTowerRestart
        let canFastEnter: Bool
        if setup.supportsUnityArenaRenderer {
            canFastEnter = DuelOriginalSound.shared.isPrewarmed
                && DuelAdaptiveBGM.shared.hasPrewarmed(theme: setup.stageTheme)
            if canFastEnter {
                DuelOriginalSound.shared.setStageTheme(setup.stageTheme)
                DuelAdaptiveBGM.shared.setStageTheme(setup.stageTheme)
            }
        } else {
            let heroes = setup.allInvolvedHeroes
            let allHeroesCached = heroes.allSatisfy {
                DuelCascadeurCharacterAsset.bundledURL(for: $0) == nil ||
                DuelCascadeurCharacterAsset.cached(for: $0) != nil
            }
            let stageName = setup.stageTheme.glbResourceName
            let stageCached = DuelEnvironmentAssetCache.bundledResourceURL(name: stageName, ext: "glb") == nil ||
                DuelEnvironmentAssetCache.preloadedStage(theme: setup.stageTheme) != nil
            let allPortraitsCached = heroes.allSatisfy { hero in
                DuelHeroPortraitRenderer.shared.portrait(for: hero) != nil &&
                    (hero != .liu || DuelHeroPortraitRenderer.shared.portrait(for: hero, alternateForm: true) != nil)
            }
            canFastEnter = allHeroesCached && stageCached && DuelProceduralVFXAssets.isPrepared && allPortraitsCached
            if canFastEnter {
                DuelGroundDecalPool.prewarmTextures()
                DuelAdaptiveBGM.shared.setStageTheme(setup.stageTheme)
            }
        }
        _ready = State(initialValue: canFastEnter)
    }

    var body: some View {
        if ready {
            DuelOfflineMatchContent(
                setup: setup,
                verifiedIndex: verifiedIndex,
                onTowerAdvance: onTowerAdvance,
                onTowerRestart: onTowerRestart
            )
        } else {
            VStack(spacing: 16) {
                ProgressView("正在准备武者…")
                    .tint(.white)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .background(Color(red: 0.045, green: 0.055, blue: 0.10).ignoresSafeArea())
            .accessibilityIdentifier("duel.match.preparation")
            .task {
                let theme = setup.stageTheme
                if setup.supportsUnityArenaRenderer {
                    // Unity URP loads its own GLBs & shaders directly; await BOTH SFX & BGM synthesis
                    // before entering so Round-1 intro foley cues NEVER drop on first launch!
                    async let sfxReady: Void = DuelOriginalSound.shared.prewarmAndWait()
                    async let bgmReady: Void = DuelAdaptiveBGM.shared.prewarmAndWait(theme: theme)
                    _ = await (sfxReady, bgmReady)
                    if !Task.isCancelled {
                        ready = true
                    }
                    return
                }
                DuelOriginalSound.shared.prewarmAsync()
                let heroes = setup.allInvolvedHeroes
                async let bgmReady: Void = DuelAdaptiveBGM.shared.prewarmAndWait(theme: theme)
                async let vfxReady: Void = DuelProceduralVFXAssets.prepareAsync()
                async let stageReady: Void = DuelEnvironmentAssetCache.prewarmStageAsync(theme: theme)
                async let heroesReady: Void = {
                    await withTaskGroup(of: Void.self) { group in
                        for hero in heroes {
                            group.addTask {
                                await DuelCascadeurCharacterAsset.prewarmBundledAsync(for: hero)
                            }
                        }
                    }
                }()
                let needsRetainer = heroes.contains(.wuYong)
                let needsChain = heroes.contains(.gale)
                let needsPillar = heroes.contains(.ember)
                async let propsReady: Void = {
                    if needsRetainer { _ = await DuelEnvironmentAssetCache.loadRetainerAsync() }
                    if needsChain { _ = await DuelEnvironmentAssetCache.loadLegionChainAsync() }
                    if needsPillar { _ = await DuelEnvironmentAssetCache.loadMonkeyPillarAsync() }
                }()
                _ = await (bgmReady, vfxReady, stageReady, heroesReady, propsReady)
                if !Task.isCancelled {
                    // Pre-cache 3D HUD portraits (including Liu Quanwei Shadow Beast) & ground decals BEFORE Frame 0!
                    DuelHeroPortraitRenderer.shared.prewarm(heroes: Array(heroes))
                    DuelGroundDecalPool.prewarmTextures()
                    ready = true
                }
            }
        }
    }
}

@MainActor
final class DuelLocalMatchPreparationGate {
    private var request: UUID?
    private var left = false

    func begin(active: Bool) -> UUID? {
        guard active, !left, !Task.isCancelled else { return nil }
        let id = UUID()
        request = id
        return id
    }

    func suspend() { request = nil }

    func leave() {
        left = true
        suspend()
    }

    func finish(_ id: UUID, active: Bool, _ publish: () -> Void) {
        guard active, !left, !Task.isCancelled, request == id else { return }
        request = nil
        publish()
    }
}

@MainActor
private struct DuelPreparingLocalMatch: View {
    let setup: DuelSetup
    let verifiedIndex: DuelWeaponAssetIndex?
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @State private var session: DuelSession?
    @State private var failed = false
    @State private var gate = DuelLocalMatchPreparationGate()

    var body: some View {
        if let session {
            DuelMatchContent(session: session)
        } else {
            VStack(spacing: 18) {
                if failed {
                    Text("人物资源无法载入，请返回后重试。")
                } else {
                    ProgressView("正在加载对局资源")
                }
                Button("返回大厅") {
                    gate.leave()
                    dismiss()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .foregroundStyle(.white)
            .tint(.white)
            .background(Color.black.ignoresSafeArea())
            .accessibilityIdentifier("duel.match.preparation")
            .onDisappear { gate.suspend() }
            .onChange(of: scenePhase) { phase in
                if phase != .active { gate.suspend() }
            }
            .task(id: scenePhase) {
                guard !failed, let id = gate.begin(active: scenePhase == .active) else { return }
                do {
                    let palaceURL = DuelStageAsset.bundledURL
                    async let palace = DuelStageAsset.prepareOptionalPalace(url: palaceURL)
                    let index: DuelWeaponAssetIndex
                    if let verifiedIndex { index = verifiedIndex }
                    else { index = try await DuelWeaponAssetIndex.loadBundled() }
                    let prepared = try await index.preparingLocalEffects(player: setup.hero, opponent: setup.opponentHero)
                    let preparedPalace = await palace
                    try Task.checkCancellation()
                    gate.finish(id, active: scenePhase == .active) {
                        session = DuelSession(setup, verifiedIndex: prepared, preparedLocalPalace: preparedPalace)
                    }
                } catch {
                    gate.finish(id, active: scenePhase == .active) { failed = true }
                }
            }
        }
    }
}

private struct DuelOfflineMatchContent: View {
    @StateObject private var session: DuelSession
    var onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil
    var onTowerRestart: (() -> Void)? = nil
    init(setup: DuelSetup, verifiedIndex: DuelWeaponAssetIndex?,
         onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil,
         onTowerRestart: (() -> Void)? = nil) {
        _session = StateObject(wrappedValue: DuelSession(setup, verifiedIndex: verifiedIndex))
        self.onTowerAdvance = onTowerAdvance
        self.onTowerRestart = onTowerRestart
    }
    var body: some View {
        DuelMatchContent(
            session: session,
            onTowerAdvance: onTowerAdvance,
            onTowerRestart: onTowerRestart
        )
    }
}

private struct DuelNetworkMatchContent: View {
    @ObservedObject var preparation: DuelNetworkMatchPreparation
    let onExit: () -> Void
    var body: some View {
        DuelMatchContent(session: preparation.session, preparation: preparation,
                         loadingText: preparation.loadingText, onExit: onExit)
    }
}

private struct DuelMatchContent: View {
    let session: DuelSession
    var preparation: DuelNetworkMatchPreparation? = nil
    var loadingText: String? = nil
    var onExit: (() -> Void)? = nil
    var networkRematchVoted: Bool = false
    var onNetworkRematch: (() -> Void)? = nil
    var onNetworkReturnToLobby: (() -> Void)? = nil
    var onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil
    var onTowerRestart: (() -> Void)? = nil
    @State private var networkMenuOpen = false

    var body: some View {
        let useUnity = preparation == nil && session.usesUnityRenderer
        ZStack {
            // Decoupled from @ObservedObject DuelSession: HUD snapshots never trigger SwiftUI
            // relayouts or updateUIView churn on the 3D viewport or UIKit touch layer.
            if useUnity {
                DuelUnityArenaHostView(
                    setup: session.setup,
                    tvCast60Mode: DuelControlPreferences.shared.tvProjectionBoost && UIScreen.screens.count > 1
                ).ignoresSafeArea()
            } else {
                DuelWorld(session: session, preparation: preparation).ignoresSafeArea()
            }
            DuelMatchStageControlsLayer(
                session: session,
                preparation: preparation,
                onPauseOverride: onNetworkReturnToLobby != nil ? { networkMenuOpen.toggle() } : nil
            )
            if useUnity {
                DuelUnityHudOverlay(
                    session: session,
                    setup: session.setup,
                    onExit: onExit,
                    onTowerAdvance: onTowerAdvance,
                    onTowerRestart: onTowerRestart
                )
            } else {
                DuelMatchHUDOverlay(
                    networkMenuOpen: $networkMenuOpen,
                    session: session,
                    preparation: preparation,
                    loadingText: loadingText,
                    onExit: onExit,
                    networkRematchVoted: networkRematchVoted,
                    onNetworkRematch: onNetworkRematch,
                    onNetworkReturnToLobby: onNetworkReturnToLobby,
                    onTowerAdvance: onTowerAdvance,
                    onTowerRestart: onTowerRestart
                )
            }
        }
        .foregroundStyle(.white).preferredColorScheme(.dark)
        .statusBarHidden(true)
        .persistentSystemOverlays(.hidden)
        .defersSystemGestures(on: .all)
        .modifier(ArenaLandscape())
    }
}

private struct DuelMatchStageControlsLayer: View {
    let session: DuelSession
    var preparation: DuelNetworkMatchPreparation? = nil
    var onPauseOverride: (() -> Void)? = nil

    var body: some View {
        if let preparation {
            DuelNetworkControls(preparation: preparation)
        } else if session.setup.originalWeapons {
            DuelWeaponControls(session: session)
        } else {
            DuelWeaponControls(
                session: session,
                requiresSourceArt: false,
                onPauseOverride: onPauseOverride
            )
        }
    }
}

private struct DuelMatchHUDOverlay: View {
    @StateObject private var music = DuelMusicLease(scene: .battle)
    @StateObject private var gamepad = DuelGamepadMenuMonitor()
    @ObservedObject private var towerStore = DuelRiftTowerStore.shared
    @State private var musicVisible = false
    @Binding var networkMenuOpen: Bool
    @State private var showingMoveList = false
    @State private var showingPracticeDrawer = false
    @State private var showingSettingsSheet = false
    @State private var settingsInitialTab: DuelSettingsAndStoreSheet.Tab = .controls
    @State private var recordedOutcome = false
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.horizontalSizeClass) private var horizontalSizeClass
    @ObservedObject var session: DuelSession
    var preparation: DuelNetworkMatchPreparation? = nil
    var loadingText: String? = nil
    var onExit: (() -> Void)? = nil
    var networkRematchVoted: Bool = false
    var onNetworkRematch: (() -> Void)? = nil
    var onNetworkReturnToLobby: (() -> Void)? = nil
    var onTowerAdvance: ((DuelRiftRelic) -> Void)? = nil
    var onTowerRestart: (() -> Void)? = nil
    var body: some View {
        ZStack {
            if let flashColor = session.ultimateFlashColor, !session.setup.originalWeapons {
                RadialGradient(
                    colors: [Color.clear, Color.clear, flashColor.opacity(0.06), flashColor.opacity(0.16)],
                    center: .center,
                    startRadius: 120,
                    endRadius: 560
                )
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .transition(.opacity)
            }
            VStack(spacing: 4) {
                hud
                if session.setup.mode == .tutorial {
                    if !session.setup.originalWeapons && !session.prologueState.skipped {
                        HStack(spacing: 10) {
                            Image(systemName: session.prologueState.slowMoParryPromptActive ? "shield.lefthalf.filled" : (session.prologueState.beat == .completed ? "checkmark.seal.fill" : "sparkles"))
                                .font(.system(size: 13, weight: .bold))
                                .foregroundStyle(session.prologueState.slowMoParryPromptActive
                                                 ? Color(red: 0.42, green: 0.88, blue: 1.0)
                                                 : Color(red: 0.96, green: 0.82, blue: 0.42))
                            VStack(alignment: .leading, spacing: 2) {
                                HStack(spacing: 6) {
                                    Text(session.prologueState.beat.title)
                                        .font(.system(size: 11.5, weight: .heavy))
                                        .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.50))
                                    if session.prologueState.beat == .threeHitPressure {
                                        Text("\(session.prologueState.hitCounter)/3")
                                            .font(.system(size: 10.5, weight: .heavy, design: .rounded).monospacedDigit())
                                            .foregroundStyle(.white)
                                    } else if session.prologueState.slowMoParryPromptActive {
                                        Text("慢镜弹反！")
                                            .font(.system(size: 10, weight: .black))
                                            .foregroundStyle(.black)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Color(red: 0.45, green: 0.92, blue: 1.0), in: Capsule())
                                    }
                                }
                                Text(session.prologueState.beat.instruction)
                                    .font(.system(size: 10.5, weight: .medium))
                                    .foregroundStyle(.white.opacity(0.90))
                                    .lineLimit(1)
                                    .minimumScaleFactor(0.82)
                            }
                            if session.prologueState.isActive {
                                Button("跳过序章") {
                                    session.skipPrologue()
                                }
                                .font(.system(size: 10.5, weight: .bold))
                                .foregroundStyle(.white.opacity(0.85))
                                .padding(.horizontal, 8).padding(.vertical, 4)
                                .background(Color.white.opacity(0.14), in: Capsule())
                                .buttonStyle(.plain)
                                .accessibilityLabel("跳过序章教学")
                                .accessibilityIdentifier("duel.prologue.skip")
                            }
                        }
                        .padding(.horizontal, 12).padding(.vertical, 6)
                        .background(.black.opacity(0.70), in: Capsule())
                        .overlay(Capsule().stroke(Color(red: 0.86, green: 0.68, blue: 0.36).opacity(0.55), lineWidth: 1))
                        .accessibilityIdentifier("duel.prologue.banner")
                    } else {
                        Text(session.tutorial).font(.caption.bold()).padding(8).background(.black.opacity(0.65), in: Capsule())
                    }
                }
                if !session.setup.originalWeapons {
                    shadowArenaOverlayCallouts
                } else {
                    Group {
                        if let ticks = session.game.weaponFight?.sourceIntroRemainingTicks, ticks > 0 {
                            let intro = Text("孙登入场 · \((ticks + 59) / 60) 秒后可出招")
                                .font(.headline.bold()).foregroundStyle(.yellow)
                                .accessibilityIdentifier("duel.intro")
                            #if targetEnvironment(simulator)
                            // Read-only fixture observation; no input, clock or timing override.
                            if ProcessInfo.processInfo.arguments.contains("-rift-live-readiness-diagnostics") {
                                intro.accessibilityValue(Text(verbatim: String(ticks)))
                            } else {
                                intro
                            }
                            #else
                            intro
                            #endif
                        } else {
                            Text(session.feedback)
                        }
                    }.font(.headline.bold()).foregroundStyle(.yellow).frame(height: 24)
                }
                if !session.grappleStatus.isEmpty || session.setup.originalWeapons {
                    Text(session.grappleStatus).font(.caption.monospacedDigit().bold()).frame(height: 20)
                        .accessibilityIdentifier("duel.grapple")
                }
                if session.setup.mode != .versus {
                    HStack(spacing: 8) {
                        Text("累计命中 \(session.localLandedHits) 次 · 伤害 \(session.localDamageDealt)")
                            .font(.caption.monospacedDigit()).accessibilityIdentifier("duel.hits")
                        if !session.setup.originalWeapons && session.setup.mode == .practice {
                            practiceFrameDataBadge
                        }
                    }
                }
                Spacer()
            }.padding(.horizontal, (UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .compact) ? 6 : 18).padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 18 : 8).allowsHitTesting(false)
            VStack {
                HStack(spacing: 6) {
                    Button {
                        if preparation != nil { exitMatch() }
                        else if onNetworkReturnToLobby != nil { networkMenuOpen.toggle() }
                        else { session.pause() }
                    } label: {
                        Image(systemName: "pause.fill")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white.opacity(session.setup.originalWeapons ? 1.0 : 0.72))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.black.opacity(session.setup.originalWeapons ? 0.0 : 0.24)))
                            .overlay(Circle().stroke(Color.white.opacity(session.setup.originalWeapons ? 0.0 : 0.28), lineWidth: 0.9))
                            .padding(6)
                    }
                    .accessibilityLabel("暂停").accessibilityIdentifier("duel.pause")
                    if let floor = session.setup.towerFloor {
                        HStack(spacing: 5) {
                            Image(systemName: floor.isBoss ? "crown.fill" : "flame.fill")
                                .font(.system(size: 10, weight: .bold))
                                .foregroundStyle(Color(red: 0.98, green: 0.80, blue: 0.36))
                            Text("九重天 · 第\(floor.floor)重")
                                .font(.system(size: 11, weight: .heavy, design: .rounded))
                                .foregroundStyle(.white)
                            if !session.setup.playerRelics.isEmpty {
                                Text("秘卷×\(session.setup.playerRelics.count)")
                                    .font(.system(size: 10, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.52))
                            }
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.56)))
                        .overlay(Capsule().stroke(Color(red: 0.92, green: 0.74, blue: 0.38).opacity(0.60), lineWidth: 0.9))
                        .accessibilityIdentifier("duel.tower.floorBadge")
                    }
                    if session.isReplaying {
                        HStack(spacing: 8) {
                            Label("回放中 · \(Int(session.replayProgress * 100))%", systemImage: "play.circle.fill")
                                .font(.system(size: 11.5, weight: .heavy, design: .rounded).monospacedDigit())
                                .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.44))
                            Button("退出回放") { session.stopReplay() }
                                .font(.system(size: 11, weight: .bold))
                                .padding(.horizontal, 9).padding(.vertical, 4)
                                .background(Color(red: 0.88, green: 0.30, blue: 0.24), in: Capsule())
                                .foregroundStyle(.white)
                                .accessibilityIdentifier("duel.replay.exit")
                        }
                        .padding(.horizontal, 10).padding(.vertical, 4)
                        .background(Capsule().fill(Color.black.opacity(0.68)))
                        .overlay(Capsule().stroke(Color(red: 0.96, green: 0.82, blue: 0.40).opacity(0.65), lineWidth: 0.9))
                    }
                    Spacer()
                    #if DEBUG
                    Button { session.showBoxes.toggle() } label: {
                        Image(systemName: "viewfinder")
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color.white.opacity(session.setup.originalWeapons ? 1.0 : (session.showBoxes ? 0.95 : 0.56)))
                            .frame(width: 34, height: 34)
                            .background(Circle().fill(Color.black.opacity(session.setup.originalWeapons ? 0.0 : 0.20)))
                            .overlay(Circle().stroke(Color.white.opacity(session.setup.originalWeapons ? 0.0 : 0.24), lineWidth: 0.9))
                            .padding(6)
                    }
                    .accessibilityLabel("显示判定框").accessibilityIdentifier("duel.boxes")
                    #endif
                }.padding(.horizontal, 10).padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 10 : 0)

                if !session.isReplaying && !session.setup.originalWeapons && session.setup.mode == .practice {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack(spacing: 6) {
                            Button { showingMoveList = true } label: {
                                Label("出招表", systemImage: "list.bullet.rectangle")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.62))
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(Capsule().fill(Color(red: 0.07, green: 0.08, blue: 0.11, opacity: 0.80)))
                                    .overlay(Capsule().stroke(Color(red: 0.88, green: 0.72, blue: 0.40).opacity(0.62), lineWidth: 0.9))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("查看出招表")
                            .accessibilityIdentifier("duel.practice.moveList")

                            Button {
                                withAnimation(.easeOut(duration: 0.18)) { showingPracticeDrawer.toggle() }
                            } label: {
                                Label(showingPracticeDrawer ? "收起道场" : "道场设置", systemImage: showingPracticeDrawer ? "chevron.up" : "slider.horizontal.3")
                                    .font(.system(size: 11, weight: .bold, design: .rounded))
                                    .foregroundStyle(showingPracticeDrawer ? Color.black : Color(red: 0.94, green: 0.86, blue: 0.68))
                                    .padding(.horizontal, 9).padding(.vertical, 5)
                                    .background(Capsule().fill(showingPracticeDrawer ? Color(red: 0.94, green: 0.80, blue: 0.44) : Color(red: 0.07, green: 0.08, blue: 0.11, opacity: 0.80)))
                                    .overlay(Capsule().stroke(Color(red: 0.88, green: 0.72, blue: 0.40).opacity(0.55), lineWidth: 0.9))
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("展开或收起练习道场设置")
                            .accessibilityIdentifier("duel.practice.drawerToggle")

                            if let tracker = session.activeComboTrial {
                                Button {
                                    session.advanceComboTrial()
                                } label: {
                                    HStack(spacing: 5) {
                                        Image(systemName: tracker.completed ? "checkmark.seal.fill" : "scroll.fill")
                                            .font(.system(size: 10, weight: .bold))
                                            .foregroundStyle(tracker.completed ? Color(red: 0.50, green: 0.96, blue: 0.66) : Color(red: 0.98, green: 0.84, blue: 0.42))
                                        Text("\(tracker.trial.title) · \(tracker.progressText)")
                                            .font(.system(size: 10.5, weight: .bold, design: .rounded))
                                            .foregroundStyle(.white)
                                            .lineLimit(1)
                                        Text("下一试")
                                            .font(.system(size: 9.5, weight: .heavy))
                                            .foregroundStyle(Color.black)
                                            .padding(.horizontal, 5).padding(.vertical, 2)
                                            .background(Color(red: 0.96, green: 0.82, blue: 0.44), in: Capsule())
                                    }
                                    .padding(.horizontal, 8).padding(.vertical, 4)
                                    .background(Capsule().fill(Color(red: 0.07, green: 0.08, blue: 0.11, opacity: 0.80)))
                                    .overlay(Capsule().stroke(Color(red: 0.94, green: 0.78, blue: 0.42).opacity(0.56), lineWidth: 0.9))
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel("宗师道场：\(tracker.trial.title)，\(tracker.trial.instruction)，当前进度 \(tracker.progressText)")
                                .accessibilityIdentifier("duel.practice.comboTrial")
                            }
                            Spacer(minLength: 0)
                        }

                        if showingPracticeDrawer {
                            VStack(alignment: .leading, spacing: 6) {
                                HStack(spacing: 4) {
                                    Text("假人")
                                        .font(.system(size: 10, weight: .heavy, design: .rounded))
                                        .foregroundStyle(Color(red: 0.92, green: 0.80, blue: 0.54))
                                    ForEach(DuelPracticeDummyMode.allCases, id: \.self) { dummy in
                                        let active = session.practiceDummyMode == dummy
                                        Button {
                                            session.setPracticeDummyMode(dummy)
                                        } label: {
                                            Text(dummy.title)
                                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                                .foregroundStyle(active ? Color.black : Color.white.opacity(0.86))
                                                .padding(.horizontal, 7).padding(.vertical, 4)
                                                .background(Capsule().fill(active ? Color(red: 0.94, green: 0.80, blue: 0.44) : Color.white.opacity(0.08)))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("假人模式：\(dummy.title)")
                                        .accessibilityIdentifier("duel.practice.dummy.\(dummy.rawValue)")
                                    }
                                }
                                HStack(spacing: 5) {
                                    Button { session.practiceFillShadow() } label: {
                                        Label("满暗影", systemImage: "bolt.fill")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .foregroundStyle(Color(red: 0.46, green: 0.92, blue: 1.0))
                                            .padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(Capsule().fill(Color.white.opacity(0.08)))
                                            .overlay(Capsule().stroke(Color(red: 0.36, green: 0.84, blue: 1.0).opacity(0.45), lineWidth: 0.8))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("补满暗影能量并重置冷却")
                                    .accessibilityIdentifier("duel.practice.fillShadow")

                                    Button { session.practiceToggleAutoShadow() } label: {
                                        Label("自动回能", systemImage: session.practiceAutoShadow ? "infinity.circle.fill" : "infinity.circle")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .foregroundStyle(session.practiceAutoShadow ? Color.black : Color.white.opacity(0.86))
                                            .padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(Capsule().fill(session.practiceAutoShadow ? Color(red: 0.44, green: 0.90, blue: 1.0) : Color.white.opacity(0.08)))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("切换自动恢复暗影能量")
                                    .accessibilityIdentifier("duel.practice.autoShadow")

                                    Button { session.practiceResetPositions() } label: {
                                        Label("重置站位", systemImage: "arrow.counterclockwise")
                                            .font(.system(size: 10, weight: .bold, design: .rounded))
                                            .foregroundStyle(Color(red: 0.98, green: 0.88, blue: 0.62))
                                            .padding(.horizontal, 8).padding(.vertical, 4)
                                            .background(Capsule().fill(Color.white.opacity(0.08)))
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel("重置双方站位与生命")
                                    .accessibilityIdentifier("duel.practice.resetPos")

                                    if session.localFighter.hero == .liu {
                                        Button { session.practiceTriggerBeast() } label: {
                                            Label("一键化兽", systemImage: "pawprint.fill")
                                                .font(.system(size: 10, weight: .bold, design: .rounded))
                                                .foregroundStyle(Color(red: 0.86, green: 0.64, blue: 1.0))
                                                .padding(.horizontal, 8).padding(.vertical, 4)
                                                .background(Capsule().fill(Color.white.opacity(0.08)))
                                                .overlay(Capsule().stroke(Color(red: 0.72, green: 0.42, blue: 1.0).opacity(0.48), lineWidth: 0.8))
                                        }
                                        .buttonStyle(.plain)
                                        .accessibilityLabel("一键切换暗影兽形态")
                                        .accessibilityIdentifier("duel.practice.beastForm")
                                    }
                                }
                            }
                            .padding(.horizontal, 10).padding(.vertical, 8)
                            .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.06, green: 0.07, blue: 0.10, opacity: 0.88)))
                            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(Color(red: 0.86, green: 0.72, blue: 0.42).opacity(0.42), lineWidth: 0.9))
                            .transition(.opacity.combined(with: .move(edge: .top)))
                        }

                        if !session.practiceInputHistory.isEmpty {
                            VStack(alignment: .leading, spacing: 2) {
                                ForEach(Array(session.practiceInputHistory.suffix(6).enumerated()), id: \.offset) { _, token in
                                    Text(token)
                                        .font(.system(size: 10, weight: .heavy, design: .monospaced))
                                        .foregroundStyle(Color(red: 0.96, green: 0.90, blue: 0.72))
                                        .padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(RoundedRectangle(cornerRadius: 5, style: .continuous).fill(Color.black.opacity(0.48)))
                                }
                            }
                            .allowsHitTesting(false)
                            .accessibilityIdentifier("duel.practice.inputHistory")
                        }
                    }
                    .padding(.leading, 14)
                    .padding(.top, UIDevice.current.userInterfaceIdiom == .pad ? 30 : 20)
                }
                Spacer()
            }
            if !session.cinematicBanner.isEmpty && !session.setup.originalWeapons {
                cinematicSlashBanner(session.cinematicBanner)
                    .allowsHitTesting(false)
            }
            if preparation == nil, session.localFighter.hero == .wuYong,
               let fight = session.game.weaponFight, let state = fight.erlangState(session.localFighterIndex) {
                let ability: DuelErlangFightState.Ability = state.form == .avatar ? .judgement : .hound
                VStack {
                    Spacer()
                    Button {
                        session.input("skill1", down: true)
                        session.input("skill1", down: false)
                    } label: {
                        Text(ability.title).font(.callout.bold()).padding(.horizontal, 18).padding(.vertical, 12)
                    }
                    .buttonStyle(.borderedProminent).tint(.brown)
                    .disabled(session.paused || !fight.canUseErlang(ability, index: session.localFighterIndex))
                    .accessibilityIdentifier("duel.erlang.additional")
                    .padding(.bottom, 14)
                }
            }
            if session.paused || networkMenuOpen {
                if preparation != nil { loadingPanel } else { pausePanel }
            }
            if case .matchOver(let winner) = session.game.phase {
                if session.koResultReady {
                    resultPanel(winner)
                } else {
                    Color.clear
                        .contentShape(Rectangle())
                        .ignoresSafeArea()
                        .onTapGesture { session.koResultReady = true }
                }
            }
            if case .roundBreak(let winner, _) = session.game.phase {
                cinematicRoundBreakBanner(winner: winner)
                    .allowsHitTesting(false)
                    .transition(.opacity.combined(with: .scale(scale: 1.08)))
            }
            if showingMoveList {
                moveListOverlay(for: session.localFighter.hero)
            }
            if showingSettingsSheet {
                DuelSettingsAndStoreSheet(initialTab: settingsInitialTab, onDismiss: { showingSettingsSheet = false })
            }
        }
        .onAppear {
            if !session.setup.originalWeapons {
                DuelHeroPortraitRenderer.shared.prewarm(heroes: session.setup.allInvolvedHeroes)
                DuelGroundDecalPool.prewarmTextures()
            }
            musicVisible = true
            updateMusic()
            gamepad.onAction = { action in handleMatchOverlayGamepad(action) }
            gamepad.start()
            syncOverlayGamepadActive()
        }
        .onChange(of: session.paused) { _ in
            session.refreshControlsReadiness?()
            updateMusic()
            syncOverlayGamepadActive()
        }
        .onChange(of: session.isReplaying) { _ in
            session.refreshControlsReadiness?()
        }
        .onChange(of: session.loadError) { _ in
            session.refreshControlsReadiness?()
        }
        .onChange(of: networkMenuOpen) { _ in
            syncOverlayGamepadActive()
        }
        .onChange(of: session.game.phase) { _ in
            if case .matchOver = session.game.phase { networkMenuOpen = false }
            syncOverlayGamepadActive()
        }
        .onChange(of: session.sourceMusicReady) { _ in updateMusic() }
        .onChange(of: scenePhase) {
            if $0 != .active {
                if preparation != nil { exitMatch() } else { session.pause() }
            }
        }
        .onDisappear {
            musicVisible = false; music.close()
            gamepad.stop()
            if preparation != nil { exitMatch() } else { session.shutdown() }
        }
    }
    private func syncOverlayGamepadActive() {
        let isMatchOver: Bool
        if case .matchOver = session.game.phase { isMatchOver = true } else { isMatchOver = false }
        gamepad.setMenuActive(session.paused || networkMenuOpen || isMatchOver)
    }
    private func handleMatchOverlayGamepad(_ action: DuelGamepadMenuAction) {
        if case .matchOver = session.game.phase {
            switch action {
            case .confirm:
                if session.allowsLocalRestart {
                    recordedOutcome = false
                    resumeMatch(restarting: true)
                } else if let onNetworkRematch, !networkRematchVoted {
                    onNetworkRematch()
                }
            case .tertiary:
                onNetworkReturnToLobby?()
            case .cancel:
                exitMatch()
            default:
                break
            }
            return
        }
        guard session.paused || networkMenuOpen else { return }
        switch action {
        case .confirm, .menu:
            if networkMenuOpen && !session.paused { networkMenuOpen = false }
            else if session.allowsLocalRestart { resumeMatch() }
        case .secondary:
            if session.allowsLocalRestart {
                recordedOutcome = false
                resumeMatch(restarting: true)
            }
        case .tertiary:
            onNetworkReturnToLobby?()
        case .cancel:
            if networkMenuOpen && !session.paused { networkMenuOpen = false }
            else { exitMatch() }
        default:
            break
        }
    }
    private var hud: some View {
        let isSF4 = !session.setup.originalWeapons
        return HStack(alignment: .top, spacing: isSF4 ? 10 : 18) {
            fighterHUD(0)
            if isSF4 {
                VStack(spacing: 4) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 10, style: .continuous)
                            .fill(
                                LinearGradient(
                                    colors: [Color(red: 0.14, green: 0.15, blue: 0.19, opacity: 0.92),
                                             Color(red: 0.06, green: 0.07, blue: 0.10, opacity: 0.95)],
                                    startPoint: .top, endPoint: .bottom
                                )
                            )
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(
                                        LinearGradient(
                                            colors: [Color(red: 0.94, green: 0.84, blue: 0.56),
                                                     Color(red: 0.46, green: 0.38, blue: 0.22)],
                                            startPoint: .top, endPoint: .bottom
                                        ),
                                        lineWidth: 1.25
                                    )
                            )
                            .shadow(color: Color.black.opacity(0.75), radius: 4, y: 2)
                        Text(session.setup.mode == .versus ? "\((session.game.remainingTicks + 59) / 60)" : "练习")
                            .font(.system(size: 22, weight: .black, design: .rounded).monospacedDigit())
                            .foregroundStyle(
                                session.game.remainingTicks <= 600
                                    ? Color(red: 1.0, green: 0.36, blue: 0.30)
                                    : Color(white: 0.98)
                            )
                            .shadow(color: Color.black.opacity(0.85), radius: 2, x: 0, y: 1.5)
                    }
                    .frame(width: 56, height: 34)

                    let totalWins = session.game.matchFormat == .squad3v3 ? 3 : max(1, session.setup.roundsToWin)
                    HStack(spacing: totalWins == 3 ? 6 : 12) {
                        roundDiamonds(wins: session.game.wins[0], total: totalWins, mirrored: false)
                        roundDiamonds(wins: session.game.wins[1], total: totalWins, mirrored: true)
                    }
                    if let countdown = session.networkReconnectCountdown {
                        Text("重连 \(countdown)s")
                            .font(.system(size: 9.5, weight: .heavy).monospacedDigit())
                            .foregroundStyle(Color(red: 1.0, green: 0.42, blue: 0.32))
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(.black.opacity(0.68), in: Capsule())
                            .accessibilityIdentifier("duel.hud.reconnect")
                    } else if let ping = session.networkPingMilliseconds {
                        let pingColor: Color = ping < 60 ? Color(red: 0.36, green: 0.94, blue: 0.56) : ping < 130 ? Color(red: 1.0, green: 0.82, blue: 0.32) : Color(red: 1.0, green: 0.40, blue: 0.34)
                        Text("\(ping)ms")
                            .font(.system(size: 9.5, weight: .bold).monospacedDigit())
                            .foregroundStyle(pingColor)
                            .padding(.horizontal, 6).padding(.vertical, 1.5)
                            .background(.black.opacity(0.55), in: Capsule())
                            .accessibilityIdentifier("duel.hud.ping")
                    }
                }.frame(width: 74)
            } else {
                VStack(spacing: 3) {
                    Text(session.setup.mode == .versus ? "\((session.game.remainingTicks + 59) / 60)" : "练习")
                        .font(.title2.monospacedDigit().bold())
                    Text("\(session.game.wins[0])  :  \(session.game.wins[1])").font(.caption.bold())
                }.frame(width: 65)
            }
            fighterHUD(1)
        }.padding(.horizontal, (UIDevice.current.userInterfaceIdiom == .pad && horizontalSizeClass == .compact) ? 38 : (isSF4 ? 46 : 50))
    }
    private func heroPortraitBadge(for i: Int) -> some View {
        let f = session.game.fighters[i]
        let isBeast = session.game.emperorState(i)?.isBeastForm == true
        let isShadowActive = session.game.shogunState(i)?.isInShadow == true
            || session.game.shogunState(i)?.isCataclysm == true
            || isBeast
            || session.game.legionKingState(i)?.isShadowEmpowered == true
            || session.game.monkeyKingState(i)?.isPerchedOnPillar == true
        let isHurt = f.flash > 0 && (f.stun > 0 || f.knockdown > 0)
        let accent: Color
        let icon: String
        switch f.hero {
        case .wuYong:
            icon = "flame.fill"
            accent = session.game.shogunState(i)?.isCataclysm == true
                ? Color(red: 1.0, green: 0.22, blue: 0.22)
                : Color(red: 0.94, green: 0.34, blue: 0.24)
        case .liu:
            icon = "pawprint.fill"
            accent = isBeast ? Color(red: 0.78, green: 0.42, blue: 1.0) : Color(red: 0.66, green: 0.38, blue: 1.0)
        case .gale:
            icon = "crown.fill"
            accent = Color(red: 0.28, green: 0.86, blue: 1.0)
        case .ember:
            icon = "sparkles"
            accent = Color(red: 1.0, green: 0.82, blue: 0.26)
        }
        let borderColor: Color = isHurt
            ? Color(red: 1.0, green: 0.20, blue: 0.16)
            : (isShadowActive ? accent : accent.opacity(0.80))
        let recoilX: CGFloat = isHurt ? (i == 0 ? -3.0 : 3.0) : 0
        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(
                    LinearGradient(
                        colors: [Color(red: 0.16, green: 0.18, blue: 0.24), Color(red: 0.05, green: 0.06, blue: 0.09)],
                        startPoint: .topLeading, endPoint: .bottomTrailing
                    )
                )
            if let portrait = DuelHeroPortraitRenderer.shared.portrait(for: f.hero, alternateForm: isBeast) {
                Image(uiImage: portrait)
                    .resizable()
                    .scaledToFill()
                    .scaleEffect(x: i == 1 ? -1.08 : 1.08, y: 1.08)
                    .clipShape(RoundedRectangle(cornerRadius: 7, style: .continuous))
            } else {
                Image(systemName: icon)
                    .font(.system(size: 14, weight: .bold))
                    .foregroundStyle(accent)
            }
            if isHurt {
                RoundedRectangle(cornerRadius: 8, style: .continuous)
                    .fill(Color.red.opacity(0.32))
            }
        }
        .frame(width: 34, height: 34)
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .stroke(borderColor, lineWidth: isHurt || isShadowActive ? 1.8 : 1.15)
        )
        .shadow(color: (isShadowActive ? accent : Color.black).opacity(0.70), radius: isShadowActive ? 5 : 2, y: 1)
        .offset(x: recoilX)
    }
    private func roundDiamonds(wins: Int, total: Int = 2, mirrored: Bool) -> some View {
        HStack(spacing: total > 2 ? 3 : 4) {
            ForEach(0..<total, id: \.self) { idx in
                let filled = mirrored ? (idx < wins) : ((total - 1 - idx) < wins)
                Rectangle()
                    .fill(filled ? Color(red: 0.96, green: 0.82, blue: 0.34) : Color.black.opacity(0.45))
                    .frame(width: total > 2 ? 6 : 7, height: total > 2 ? 6 : 7)
                    .overlay(
                        Rectangle()
                            .stroke(filled ? Color(red: 1.0, green: 0.94, blue: 0.66) : Color.white.opacity(0.55), lineWidth: 0.9)
                    )
                    .rotationEffect(.degrees(45))
                    .shadow(color: Color.black.opacity(0.6), radius: 1, x: 0, y: 0.5)
            }
        }
    }
    @ViewBuilder
    private func squadPipsStrip(for i: Int) -> some View {
        if session.game.matchFormat == .squad3v3,
           session.game.squadRosters.indices.contains(i),
           session.game.squadIndices.indices.contains(i) {
            let roster = session.game.squadRosters[i]
            let activeIdx = session.game.squadIndices[i]
            HStack(spacing: 4) {
                if i == 1 { Spacer(minLength: 0) }
                ForEach(Array(roster.enumerated()), id: \.offset) { idx, member in
                    squadPipBadge(member: member, defeated: idx < activeIdx, current: idx == activeIdx)
                }
                if i == 0 { Spacer(minLength: 0) }
            }
            .accessibilityIdentifier("duel.squad.\(i)")
        }
    }
    private func squadPipBadge(member: DuelGame.Hero, defeated: Bool, current: Bool) -> some View {
        let badge = String(member.name.prefix(1))
        let textColor: Color = defeated ? Color.white.opacity(0.32) : (current ? Color.black : Color.white.opacity(0.86))
        let fillColor: Color = current
            ? Color(red: 0.96, green: 0.82, blue: 0.38)
            : (defeated ? Color.black.opacity(0.28) : Color.white.opacity(0.16))
        let strokeColor: Color = current
            ? Color.white.opacity(0.85)
            : Color.white.opacity(defeated ? 0.14 : 0.35)
        return Text(badge)
            .font(.system(size: 8.5, weight: .heavy, design: .rounded))
            .foregroundStyle(textColor)
            .padding(.horizontal, 4.5)
            .padding(.vertical, 1)
            .background(Capsule().fill(fillColor))
            .overlay(Capsule().stroke(strokeColor, lineWidth: 0.7))
    }
    private func statsSummaryString(for i: Int) -> String {
        let f = session.game.fighters[i]
        let maxHP = session.game.maximumHealth(i)
        if let triad = session.game.weaponFight?.triadState(i) {
            return "生命 \(f.health) · 雾气 \(triad.mist)/\(triad.rules.mist.maximum)"
        }
        if let pangu = session.game.weaponFight?.panguState(i) {
            return "生命 \(f.health) · 光能 \(pangu.light)/\(pangu.rules.light.maximum) · 连击 \(pangu.combo)"
        }
        if let s = session.game.shogunState(i) {
            let phaseText = s.isCataclysm ? "灾变决杀" : s.isInShadow ? "暗影形态" : "蓄影"
            let allyText = s.companionPhase == .unconscious ? "死士昏迷" : s.agonyRemainingTicks > 0 ? "死士狂暴" : s.isCompanionAvailable ? "死士就绪" : "死士冷却"
            return "生命 \(f.health)/\(maxHP) · 暗影 \(s.shadowEnergy)/200 · \(phaseText) · \(allyText)"
        }
        if let emp = session.game.emperorState(i) {
            let formText = emp.isBeastForm ? "暗影兽形态" : emp.canTransformToBeast ? "变身就绪" : "人形态"
            let passiveText = emp.isBeastForm ? "爪击吸血" : emp.canCastRanged ? "飞镖就绪" : "飞镖冷却"
            return "生命 \(f.health)/\(maxHP) · 暗影 \(emp.shadowEnergy)/100 · \(formText) · \(passiveText)"
        }
        if let lk = session.game.legionKingState(i) {
            let formText = lk.isShadowEmpowered ? "暗影化身" : lk.hasRevivedThisRound ? "化身已用" : "化身待命"
            let chainText = lk.canCastChain ? "锁链就绪" : "锁链冷却"
            return "生命 \(f.health)/\(maxHP) · 暗影 \(lk.shadowEnergy)/100 · \(formText) · \(chainText)"
        }
        if let mk = session.game.monkeyKingState(i) {
            let formText = mk.isPerchedOnPillar ? "腾云攀棍" : mk.hasHeavenlyAura ? "齐天金光" : mk.canCastHeavenlyPillar ? "神柱就绪" : "金箍棒势"
            let perchText = mk.isPerchedOnPillar ? "凌空规避" : mk.canEnterAscension ? "攀棍就绪" : "攀棍冷却"
            return "生命 \(f.health)/\(maxHP) · 暗影 \(mk.shadowEnergy)/100 · \(formText) · \(perchText)"
        }
        if let inq = session.game.inquisitorState(i) {
            let formText = inq.isInFormOfLight ? "圣光形态" : inq.canEnterFormOfLight ? "圣光就绪" : "蓄光"
            let markText = inq.hasStigmataOnOpponent ? "圣痕 \((inq.stigmataTicks + 59) / 60)s" : "祝福 \(inq.blessings)"
            return "生命 \(f.health)/\(maxHP) · 圣光 \(inq.lightPower)/100 · \(formText) · \(markText)"
        }
        if let nonna = session.game.nonnaState(i) {
            let formText = nonna.isInFlameForm ? "烈焰形态" : nonna.empoweredStrikeReady ? "余烬破防" : nonna.canEnterFlameForm ? "烈焰就绪" : "蓄怒"
            let spiritText = nonna.wolfActive ? "灵狼出击" : nonna.owlPhase == .latched ? "灵枭待召" : nonna.owlPhase == .outbound || nonna.owlPhase == .returning ? "灵枭飞行" : "灵兽就绪"
            return "生命 \(f.health)/\(maxHP) · 怒火 \(nonna.flamePower)/100 · \(formText) · \(spiritText)"
        }
        if let mid = session.game.midnightState(i) {
            let phaseText = mid.isPhasedOut ? "影移虚化" : mid.isInBlinkStance ? "瞬闪防反" : mid.isInShadowForm ? "暗影暴击" : mid.canUseRemoval ? "抹除就绪" : "潜影"
            let corneredText = f.health <= (maxHP * DuelMidnightState.corneredBeastThresholdPermille) / 1000 ? " · 困兽+25%" : ""
            return "生命 \(f.health)/\(maxHP) · 影能 \(mid.shadowEnergy)/100 · \(phaseText)\(corneredText)"
        }
        return "生命 \(f.health)/\(maxHP) · 防御 \(f.guardMeter / 10) · 能量 \(f.energy)"
    }
    private func activeFormPill(for i: Int) -> (text: String, tint: Color)? {
        if let s = session.game.shogunState(i) {
            if s.isCataclysm { return ("灾变", Color(red: 1.0, green: 0.28, blue: 0.28)) }
            if s.isInShadow { return ("暗影", Color(red: 0.38, green: 0.88, blue: 1.0)) }
            if s.agonyRemainingTicks > 0 { return ("死士狂暴", Color(red: 1.0, green: 0.42, blue: 0.26)) }
        } else if let emp = session.game.emperorState(i) {
            if emp.isBeastForm { return ("暗影兽", Color(red: 0.78, green: 0.48, blue: 1.0)) }
            if emp.canTransformToBeast { return ("变身就绪", Color(red: 0.68, green: 0.46, blue: 1.0)) }
        } else if let lk = session.game.legionKingState(i) {
            if lk.isShadowEmpowered { return ("暗影化身", Color(red: 0.38, green: 0.90, blue: 1.0)) }
            if lk.hasRevivedThisRound { return ("不灭亡魂", Color(red: 0.56, green: 0.84, blue: 0.96)) }
        } else if let mk = session.game.monkeyKingState(i) {
            if mk.isPerchedOnPillar { return ("腾云", Color(red: 1.0, green: 0.88, blue: 0.36)) }
            if mk.hasHeavenlyAura { return ("大圣金光", Color(red: 1.0, green: 0.84, blue: 0.30)) }
        } else if let inq = session.game.inquisitorState(i) {
            if inq.isInFormOfLight { return ("圣光", Color(red: 1.0, green: 0.88, blue: 0.36)) }
            if inq.canEnterFormOfLight { return ("圣光就绪", Color(red: 1.0, green: 0.82, blue: 0.34)) }
        } else if let nonna = session.game.nonnaState(i) {
            if nonna.isInFlameForm { return ("烈焰", Color(red: 1.0, green: 0.46, blue: 0.16)) }
            if nonna.empoweredStrikeReady { return ("余烬", Color(red: 1.0, green: 0.68, blue: 0.24)) }
        } else if let mid = session.game.midnightState(i) {
            if mid.isPhasedOut { return ("影移", Color(red: 0.56, green: 0.90, blue: 1.0)) }
            if mid.isInShadowForm { return ("暗影", Color(red: 0.38, green: 0.88, blue: 1.0)) }
            if mid.isInBlinkStance { return ("瞬闪", Color(red: 0.46, green: 0.92, blue: 1.0)) }
        }
        return nil
    }
    @ViewBuilder
    private func fighterHUD(_ i: Int) -> some View {
        let f = session.game.fighters[i]
        let maxHP = session.game.maximumHealth(i)
        let statsSummary = statsSummaryString(for: i)
        let statsValue = "生命 \(f.health)，位置 \(f.x)，高度 \(f.y)，防御 \(f.guarding ? 1 : 0)"
        if !session.setup.originalWeapons {
            HStack(alignment: .top, spacing: 6) {
                    if i == 0 {
                        heroPortraitBadge(for: i)
                            .padding(.top, 1)
                    }
                    VStack(alignment: i == 0 ? .leading : .trailing, spacing: 2.5) {
                        HStack(spacing: 6) {
                            if i == 0 {
                                Text(f.hero.name)
                                    .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                                    .shadow(color: Color.black.opacity(0.88), radius: 1.5, x: 0, y: 1)
                                    .accessibilityIdentifier("duel.name.\(i)")
                                if let pill = activeFormPill(for: i) {
                                    Text(pill.text)
                                        .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                                        .foregroundStyle(pill.tint)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Capsule().fill(Color.black.opacity(0.58)))
                                        .overlay(Capsule().stroke(pill.tint.opacity(0.78), lineWidth: 0.7))
                                }
                                Spacer(minLength: 4)
                                Text(verbatim: "\(f.health)")
                                    .font(.system(size: 12, weight: .heavy, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Color(white: 0.98))
                                    .shadow(color: Color.black.opacity(0.88), radius: 1.5, x: 0, y: 1)
                            } else {
                                Text(verbatim: "\(f.health)")
                                    .font(.system(size: 12, weight: .heavy, design: .rounded).monospacedDigit())
                                    .foregroundStyle(Color(white: 0.98))
                                    .shadow(color: Color.black.opacity(0.88), radius: 1.5, x: 0, y: 1)
                                Spacer(minLength: 4)
                                if let pill = activeFormPill(for: i) {
                                    Text(pill.text)
                                        .font(.system(size: 9.5, weight: .heavy, design: .rounded))
                                        .foregroundStyle(pill.tint)
                                        .padding(.horizontal, 5).padding(.vertical, 1)
                                        .background(Capsule().fill(Color.black.opacity(0.58)))
                                        .overlay(Capsule().stroke(pill.tint.opacity(0.78), lineWidth: 0.7))
                                }
                                Text(f.hero.name)
                                    .font(.system(size: 13.5, weight: .heavy, design: .rounded))
                                    .foregroundStyle(.white)
                                    .shadow(color: Color.black.opacity(0.88), radius: 1.5, x: 0, y: 1)
                                    .accessibilityIdentifier("duel.name.\(i)")
                            }
                        }
                        DuelDrainHealthBar(health: f.health, maximum: maxHP, mirrored: i == 1,
                                           tint: Color(red: 0.18, green: 0.78, blue: 0.36), slanted: true)
                            .frame(height: 14.5)
                        DuelGuardIntegrityBar(
                            value: f.guardMeter,
                            maximum: 1000,
                            mirrored: i == 1,
                            blockPulseSerial: session.blockPulseSerial.indices.contains(i) ? session.blockPulseSerial[i] : 0
                        )
                            .frame(height: 5.5)
                        if let shogun = session.game.shogunState(i) {
                            DuelSlantedMeterBar(
                                value: shogun.shadowEnergy, maximum: DuelShogunState.maxShadowEnergy, mirrored: i == 1,
                                fillColor: shogun.isCataclysm ? Color(red: 1.0, green: 0.26, blue: 0.22) : Color(red: 0.14, green: 0.76, blue: 1.0),
                                readyGlow: shogun.isInShadow || shogun.isCataclysm || shogun.canUseShadowAbility
                            ).frame(height: 8)
                            .overlay {
                                Rectangle()
                                    .fill(Color.white.opacity(0.75))
                                    .frame(width: 1.4, height: 8)
                            }
                        } else if let emp = session.game.emperorState(i) {
                            DuelSlantedMeterBar(
                                value: emp.shadowEnergy, maximum: DuelEmperorState.maxShadowEnergy, mirrored: i == 1,
                                fillColor: emp.isBeastForm ? Color(red: 0.72, green: 0.36, blue: 1.0) : Color(red: 0.16, green: 0.78, blue: 1.0),
                                readyGlow: emp.canTransformToBeast || emp.canCastBeastShadow
                            ).frame(height: 8)
                        } else if let lk = session.game.legionKingState(i) {
                            DuelSlantedMeterBar(
                                value: lk.shadowEnergy, maximum: DuelLegionKingState.maxShadowEnergy, mirrored: i == 1,
                                fillColor: lk.isShadowEmpowered ? Color(red: 0.22, green: 0.94, blue: 1.0) : Color(red: 0.14, green: 0.76, blue: 1.0),
                                readyGlow: lk.canCastShadowAbility || lk.isShadowEmpowered
                            ).frame(height: 8)
                        } else if let mk = session.game.monkeyKingState(i) {
                            DuelSlantedMeterBar(
                                value: mk.shadowEnergy, maximum: DuelMonkeyKingState.maxShadowEnergy, mirrored: i == 1,
                                fillColor: Color(red: 1.0, green: 0.82, blue: 0.22),
                                readyGlow: mk.canCastHeavenlyPillar || mk.isPerchedOnPillar || mk.hasHeavenlyAura
                            ).frame(height: 8)
                        } else if let inq = session.game.inquisitorState(i) {
                            DuelSlantedMeterBar(
                                value: inq.lightPower, maximum: DuelInquisitorState.maxLightPower, mirrored: i == 1,
                                fillColor: Color(red: 1.0, green: 0.86, blue: 0.34),
                                readyGlow: inq.isInFormOfLight || inq.canEnterFormOfLight
                            ).frame(height: 8)
                        } else if let nonna = session.game.nonnaState(i) {
                            DuelSlantedMeterBar(
                                value: nonna.flamePower, maximum: DuelNonnaState.maxFlamePower, mirrored: i == 1,
                                fillColor: nonna.isInFlameForm ? Color(red: 1.0, green: 0.32, blue: 0.14) : Color(red: 1.0, green: 0.56, blue: 0.16),
                                readyGlow: nonna.isInFlameForm || nonna.canEnterFlameForm
                            ).frame(height: 8)
                        } else if let mid = session.game.midnightState(i) {
                            DuelSlantedMeterBar(
                                value: mid.shadowEnergy, maximum: DuelMidnightState.maxShadowEnergy, mirrored: i == 1,
                                fillColor: Color(red: 0.16, green: 0.80, blue: 1.0),
                                readyGlow: mid.isInShadowForm || mid.canUseRemoval || mid.canUseBlink
                            ).frame(height: 8)
                        }
                        heroMechanicMicroStrip(for: i)
                        squadPipsStrip(for: i)
                    }
                    if i == 1 {
                        heroPortraitBadge(for: i)
                            .padding(.top, 1)
                    }
                }
                .overlay(alignment: .topLeading) {
                    // Invisible non-zero-opacity accessibility proxy preserving full XCUITest/VoiceOver stats telemetry with zero visual clutter.
                    Text(statsSummary)
                        .font(.system(size: 1))
                        .lineLimit(1)
                        .foregroundStyle(Color.white.opacity(0.015))
                        .frame(width: 2, height: 2)
                        .clipped()
                        .accessibilityIdentifier("duel.stats.\(i)")
                        .accessibilityLabel(statsSummary)
                        .accessibilityValue(statsValue)
                }
                .frame(maxWidth: .infinity)
        } else {
            let combo = session.game.comboCount.indices.contains(i) ? session.game.comboCount[i] : 0
            VStack(alignment: i == 0 ? .leading : .trailing, spacing: 3) {
                HStack(spacing: 6) {
                    if i == 1 && combo >= 2 {
                        comboBadge(combo)
                    }
                    Text(f.hero.name).font(.caption.bold())
                        .accessibilityIdentifier("duel.name.\(i)")
                    if i == 0 && combo >= 2 {
                        comboBadge(combo)
                    }
                }
                DuelDrainHealthBar(health: f.health, maximum: maxHP, mirrored: i == 1,
                                   tint: i == 0 ? .orange : .cyan)
                    .frame(height: 9)
                Text(statsSummary)
                    .font(.system(size: 10, design: .monospaced))
                    .accessibilityIdentifier("duel.stats.\(i)")
                    .accessibilityValue(statsValue)
                if let state = session.game.weaponFight?.panguState(i) {
                    DuelPanguHUD(state: state,
                        isEscapingOrdinaryThrow: session.game.weaponFight?.ordinaryThrow(i)?.stage == .immune)
                }
                if let state = session.game.weaponFight?.triadState(i) { DuelTriadHUD(state: state) }
                if let fight = session.game.weaponFight {
                    DuelPanguControlHUD(controls: fight.panguPresentation.controls.filter { $0.target == i })
                    DuelTriadControlHUD(controls: fight.triadPresentation.controls.filter { $0.target == i })
                }
            }.frame(maxWidth: .infinity)
        }
    }
    /// Compact 11pt SF4 Hero Mechanic Micro-Indicator row directly beneath the slanted energy meter.
    @ViewBuilder
    private func heroMechanicMicroStrip(for i: Int) -> some View {
        let alignTrailing = (i == 1)
        HStack(spacing: 5) {
            if alignTrailing { Spacer(minLength: 0) }
            if let shogun = session.game.shogunState(i) {
                let allyReady = shogun.isCompanionAvailable
                let allyColor: Color = shogun.companionPhase == .unconscious
                    ? Color.gray.opacity(0.65)
                    : shogun.agonyRemainingTicks > 0
                        ? Color(red: 1.0, green: 0.40, blue: 0.22)
                        : allyReady ? Color(red: 0.42, green: 0.90, blue: 1.0) : Color.white.opacity(0.45)
                HStack(spacing: 3) {
                    Image(systemName: allyReady ? "figure.martial.arts" : "clock.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(allyColor)
                    Text(shogun.companionPhase == .unconscious ? "死士倒地" : shogun.agonyRemainingTicks > 0 ? "死士狂暴" : allyReady ? "死士就绪" : "死士冷却")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(allyColor)
                }
                if shogun.heavyChargeTicks > 0 {
                    let pct = min(100, (shogun.heavyChargeTicks * 100) / max(1, DuelShogunState.heavyFullChargeTicks))
                    Text("蓄力 \(pct)%")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color(red: 1.0, green: 0.86, blue: 0.34))
                }
            } else if let emp = session.game.emperorState(i) {
                let col: Color = emp.isBeastForm ? Color(red: 0.80, green: 0.56, blue: 1.0) : (emp.canTransformToBeast ? Color(red: 0.44, green: 0.90, blue: 1.0) : Color.white.opacity(0.65))
                HStack(spacing: 3) {
                    Image(systemName: emp.isBeastForm ? "pawprint.fill" : "sparkles")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(col)
                    Text(emp.isBeastForm ? "暗影兽 · 爪击吸血" : emp.canTransformToBeast ? "暗影满槽 · 点击变身" : "人形态 · 飞镖蓄影")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(col)
                }
            } else if let lk = session.game.legionKingState(i) {
                let chainColor: Color = lk.canCastChain ? Color(red: 0.40, green: 0.92, blue: 1.0) : Color.white.opacity(0.45)
                HStack(spacing: 3) {
                    Image(systemName: "link")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(chainColor)
                    Text(lk.canCastChain ? "锁链就绪" : "锁链冷却")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(chainColor)
                }
                HStack(spacing: 2.5) {
                    Image(systemName: lk.hasRevivedThisRound ? "shield.slash" : "shield.fill")
                        .font(.system(size: 8, weight: .bold))
                    Text(lk.hasRevivedThisRound ? "不灭已触发" : "不灭化身")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                }
                .foregroundStyle(lk.hasRevivedThisRound ? Color.white.opacity(0.45) : Color(red: 0.46, green: 0.90, blue: 1.0))
            } else if let mk = session.game.monkeyKingState(i) {
                let col: Color = mk.isPerchedOnPillar ? Color(red: 1.0, green: 0.88, blue: 0.36) : (mk.canEnterAscension ? Color(red: 1.0, green: 0.78, blue: 0.32) : Color.white.opacity(0.55))
                HStack(spacing: 3) {
                    Image(systemName: mk.isPerchedOnPillar ? "arrow.up.circle.fill" : "bolt.fill")
                        .font(.system(size: 8.5, weight: .bold))
                        .foregroundStyle(col)
                    Text(mk.isPerchedOnPillar ? "攀棍中 · 攻俯冲 / 技神柱" : mk.canEnterAscension ? "腾云攀棍就绪" : "攀棍冷却")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(col)
                }
            } else if let inq = session.game.inquisitorState(i) {
                if inq.blessings > 0 {
                    Text("祝福×\(inq.blessings)")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color(red: 1.0, green: 0.88, blue: 0.42))
                }
                if inq.hasStigmataOnOpponent {
                    HStack(spacing: 2.5) {
                        Circle().fill(Color(red: 1.0, green: 0.84, blue: 0.30)).frame(width: 5, height: 5)
                        Text("圣痕")
                            .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 1.0, green: 0.88, blue: 0.40))
                    }
                }
                if inq.isInFormOfLight {
                    Text("腾空破防")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 1.0, green: 0.95, blue: 0.62))
                }
            } else if let nonna = session.game.nonnaState(i) {
                // 3-hit Blazing Hunt wolf-summon pips
                HStack(spacing: 2.5) {
                    ForEach(0..<3, id: \.self) { idx in
                        let lit = idx < nonna.attackSeriesCount || nonna.wolfActive
                        Circle()
                            .fill(lit ? Color(red: 1.0, green: 0.54, blue: 0.14) : Color.white.opacity(0.24))
                            .frame(width: 5, height: 5)
                    }
                }
                if nonna.runesOfAsh > 0 {
                    Text("灰烬×\(nonna.runesOfAsh)")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded).monospacedDigit())
                        .foregroundStyle(Color(red: 1.0, green: 0.64, blue: 0.24))
                }
                if nonna.isAncientFuryActive {
                    Text("古怒必暴")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 1.0, green: 0.36, blue: 0.18))
                }
                if nonna.owlPhase == .latched {
                    Text("召回灵枭")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 1.0, green: 0.84, blue: 0.32))
                }
            } else if let mid = session.game.midnightState(i) {
                // 4-stack Nocturne pips -> glows electric violet when Unblockable Crit is armed!
                let armed = mid.isNocturneReady
                HStack(spacing: 2.5) {
                    ForEach(0..<DuelMidnightState.maxNocturneCharges, id: \.self) { idx in
                        let lit = idx < mid.nocturneCharges
                        Circle()
                            .fill(lit ? (armed ? Color(red: 0.82, green: 0.56, blue: 1.0) : Color(red: 0.44, green: 0.90, blue: 1.0)) : Color.white.opacity(0.22))
                            .frame(width: 5, height: 5)
                    }
                }
                if armed {
                    Text("夜曲破防")
                        .font(.system(size: 8.5, weight: .heavy, design: .rounded))
                        .foregroundStyle(Color(red: 0.86, green: 0.66, blue: 1.0))
                } else if mid.canUseBlink {
                    Text("瞬闪就绪")
                        .font(.system(size: 8.5, weight: .bold, design: .rounded))
                        .foregroundStyle(Color(red: 0.52, green: 0.92, blue: 1.0))
                }
            }
            if !alignTrailing { Spacer(minLength: 0) }
        }
        .frame(height: 11)
        .shadow(color: Color.black.opacity(0.85), radius: 1, x: 0, y: 0.8)
    }
    /// SF4-style side-floating large slanted damage popups (`495`, `764`) + lingering combo counter with style tier + concise center major/move callout.
    private var shadowArenaOverlayCallouts: some View {
        let leftLiveCombo = session.game.comboCount.indices.contains(0) ? session.game.comboCount[0] : 0
        let rightLiveCombo = session.game.comboCount.indices.contains(1) ? session.game.comboCount[1] : 0
        let leftDisplayed = max(leftLiveCombo, session.displayedCombo.indices.contains(0) ? session.displayedCombo[0] : 0)
        let rightDisplayed = max(rightLiveCombo, session.displayedCombo.indices.contains(1) ? session.displayedCombo[1] : 0)
        let leftComboDmg = session.displayedComboDamage.indices.contains(0) ? session.displayedComboDamage[0] : 0
        let rightComboDmg = session.displayedComboDamage.indices.contains(1) ? session.displayedComboDamage[1] : 0
        return ZStack(alignment: .top) {
            HStack(alignment: .top) {
                // Left side: cascading damage received by left fighter (0) + block badge + combo landed by right fighter (1)
                VStack(alignment: .leading, spacing: 2) {
                    if let badge = session.sideBlockBadges[0] {
                        sf4BlockBadgeView(badge)
                    }
                    if !session.sideDamagePopupHistory[0].isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            sf4DamageNumberView(session.sideDamagePopupHistory[0][0])
                            if session.sideDamagePopupHistory[0].count > 1 {
                                sf4DamageNumberView(session.sideDamagePopupHistory[0][1], compact: true)
                                    .opacity(0.56)
                            }
                        }
                    } else if let popup = session.sideDamagePopups[0] {
                        sf4DamageNumberView(popup)
                    }
                    if rightDisplayed >= 2 {
                        sf4ComboBadge(count: rightDisplayed, damage: rightComboDmg, trailing: false)
                    }
                }
                .padding(.leading, 48)
                Spacer()
                // Right side: cascading damage received by right fighter (1) + block badge + combo landed by left fighter (0)
                VStack(alignment: .trailing, spacing: 2) {
                    if let badge = session.sideBlockBadges[1] {
                        sf4BlockBadgeView(badge)
                    }
                    if !session.sideDamagePopupHistory[1].isEmpty {
                        HStack(alignment: .firstTextBaseline, spacing: 5) {
                            if session.sideDamagePopupHistory[1].count > 1 {
                                sf4DamageNumberView(session.sideDamagePopupHistory[1][1], compact: true)
                                    .opacity(0.56)
                            }
                            sf4DamageNumberView(session.sideDamagePopupHistory[1][0])
                        }
                    } else if let popup = session.sideDamagePopups[1] {
                        sf4DamageNumberView(popup)
                    }
                    if leftDisplayed >= 2 {
                        sf4ComboBadge(count: leftDisplayed, damage: leftComboDmg, trailing: true)
                    }
                }
                .padding(.trailing, 48)
            }
            .padding(.top, 4)

            if !session.shortCallout.isEmpty {
                combatCalloutBadge(session.shortCallout)
                    .padding(.top, 2)
            } else if !session.activeMoveCallout.isEmpty && session.cinematicBanner.isEmpty {
                sf4MoveCalloutRibbon(session.activeMoveCallout)
                    .padding(.top, 4)
            }
        }
        .frame(minHeight: 54, alignment: .top)
    }
    private func sf4BlockBadgeView(_ badge: DuelSession.SideBlockBadge) -> some View {
        let fg: Color = badge.isPerfect
            ? Color(red: 1.0, green: 0.92, blue: 0.44)
            : Color(red: 0.64, green: 0.92, blue: 1.0)
        let stroke: Color = badge.isPerfect
            ? Color(red: 1.0, green: 0.80, blue: 0.24)
            : Color(red: 0.44, green: 0.84, blue: 1.0)
        return HStack(spacing: 4) {
            Image(systemName: badge.isPerfect ? "sparkles" : "shield.lefthalf.filled")
                .font(.system(size: 10.5, weight: .black))
                .foregroundStyle(fg)
            Text(badge.text)
                .font(.system(size: 11.5, weight: .black, design: .rounded))
                .tracking(0.6)
                .foregroundStyle(fg)
        }
        .padding(.horizontal, 8)
        .padding(.vertical, 3)
        .background(Color(red: 0.05, green: 0.09, blue: 0.14, opacity: 0.84), in: Capsule())
        .overlay(Capsule().stroke(stroke.opacity(0.86), lineWidth: 1.0))
        .transition(.scale(scale: 1.24).combined(with: .opacity))
        .id(badge.id)
    }
    private func sf4MoveCalloutRibbon(_ moveName: String) -> some View {
        let isShadow = moveName.contains("暗影") || moveName.contains("裂") || moveName.contains("暴政") || moveName.contains("报复") || moveName.contains("祈祷") || moveName.contains("化兽")
        let topColor = isShadow ? Color(red: 0.88, green: 0.98, blue: 1.0) : Color(red: 1.0, green: 0.95, blue: 0.74)
        let botColor = isShadow ? Color(red: 0.36, green: 0.82, blue: 1.0) : Color(red: 0.96, green: 0.70, blue: 0.24)
        return ZStack {
            LinearGradient(
                colors: [Color.clear, Color.black.opacity(0.56), Color.clear],
                startPoint: .leading, endPoint: .trailing
            )
            .frame(height: 22)
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [Color.clear, botColor.opacity(0.70), Color.clear],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(height: 1.0)
            }
            Text(moveName)
                .font(.system(size: 13.5, weight: .black, design: .serif).italic())
                .tracking(1.8)
                .foregroundStyle(LinearGradient(colors: [topColor, botColor], startPoint: .top, endPoint: .bottom))
                .shadow(color: Color.black.opacity(0.92), radius: 2, x: 0, y: 1.4)
                .padding(.horizontal, 22)
                .padding(.vertical, 2)
        }
        .fixedSize(horizontal: true, vertical: false)
        .transition(.opacity.combined(with: .scale(scale: 1.08)))
    }
    private func sf4DamageNumberView(_ popup: DuelDamagePopup, compact: Bool = false) -> some View {
        let gradient: LinearGradient
        let glowColor: Color
        let baseSize: CGFloat
        switch popup.kind {
        case .critical, .headshot:
            gradient = LinearGradient(
                colors: [Color(red: 1.0, green: 0.96, blue: 0.72), Color(red: 1.0, green: 0.78, blue: 0.22), Color(red: 0.88, green: 0.44, blue: 0.08)],
                startPoint: .top, endPoint: .bottom
            )
            glowColor = Color(red: 1.0, green: 0.56, blue: 0.12).opacity(0.65)
            baseSize = 36
        case .shadow:
            gradient = LinearGradient(
                colors: [Color(red: 0.86, green: 0.98, blue: 1.0), Color(red: 0.42, green: 0.88, blue: 1.0), Color(red: 0.36, green: 0.46, blue: 0.96)],
                startPoint: .top, endPoint: .bottom
            )
            glowColor = Color(red: 0.36, green: 0.78, blue: 1.0).opacity(0.60)
            baseSize = 33
        case .chip:
            gradient = LinearGradient(
                colors: [Color(red: 0.78, green: 0.92, blue: 1.0), Color(red: 0.46, green: 0.72, blue: 0.92)],
                startPoint: .top, endPoint: .bottom
            )
            glowColor = Color.clear
            baseSize = 20
        case .normal:
            gradient = LinearGradient(
                colors: [Color.white, Color(red: 0.95, green: 0.90, blue: 0.78)],
                startPoint: .top, endPoint: .bottom
            )
            glowColor = Color.black.opacity(0.35)
            baseSize = 30
        }
        let size = compact ? (baseSize * 0.66) : baseSize
        let displayText = popup.kind == .chip ? "-\(popup.amount) 格挡" : "\(popup.amount)"
        return Text(displayText)
            .font(.system(size: size, weight: .black, design: popup.kind == .chip ? .rounded : .serif).italic().monospacedDigit())
            .foregroundStyle(gradient)
            .shadow(color: Color.black.opacity(0.95), radius: compact ? 0.9 : 1.2, x: 0, y: compact ? 1.4 : 2.2)
            .shadow(color: glowColor, radius: compact ? 3 : 6, x: 0, y: 0)
            .transition(.scale(scale: 1.42).combined(with: .opacity))
            .id(popup.id)
    }
    private func sf4ComboBadge(count: Int, damage: Int, trailing: Bool) -> some View {
        let tier: String = count >= 5 ? "宗师" : (count >= 4 ? "压制" : (count >= 3 ? "猛攻" : "精准"))
        let colors: [Color] = count >= 5
            ? [Color(red: 1.0, green: 0.95, blue: 0.72), Color(red: 1.0, green: 0.36, blue: 0.16)]
            : count >= 4
                ? [Color(red: 1.0, green: 0.94, blue: 0.66), Color(red: 1.0, green: 0.56, blue: 0.16)]
                : [Color(red: 1.0, green: 0.95, blue: 0.76), Color(red: 0.92, green: 0.76, blue: 0.38)]
        return VStack(alignment: trailing ? .trailing : .leading, spacing: 1) {
            HStack(spacing: 4) {
                Text("x\(count) 连击")
                    .font(.system(size: count >= 4 ? 16 : 14, weight: .black, design: .serif).italic().monospacedDigit())
                    .foregroundStyle(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom))
                Text(tier)
                    .font(.system(size: 10, weight: .black, design: .rounded))
                    .foregroundStyle(Color.black)
                    .padding(.horizontal, 5).padding(.vertical, 1)
                    .background(Capsule().fill(LinearGradient(colors: colors, startPoint: .top, endPoint: .bottom)))
            }
            if damage > 0 {
                Text("累计 \(damage)")
                    .font(.system(size: 10, weight: .heavy, design: .rounded).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.84))
            }
        }
        .shadow(color: Color.black.opacity(0.92), radius: 1.6, x: 0, y: 1.2)
    }
    private func comboBadge(_ count: Int) -> some View {
        let hot = count >= 4
        return Text("\(count) 连击!")
            .font(.system(size: 11, weight: .heavy, design: .rounded))
            .foregroundStyle(hot ? Color(red: 1.0, green: 0.92, blue: 0.72) : Color(red: 1.0, green: 0.88, blue: 0.34))
            .padding(.horizontal, 6)
            .padding(.vertical, 1.5)
            .background(
                Capsule()
                    .fill(hot ? Color(red: 0.62, green: 0.10, blue: 0.08, opacity: 0.88)
                              : Color(red: 0.24, green: 0.14, blue: 0.04, opacity: 0.84))
            )
            .overlay(
                Capsule()
                    .stroke(hot ? Color(red: 1.0, green: 0.42, blue: 0.22) : Color(red: 0.98, green: 0.76, blue: 0.28),
                            lineWidth: 0.9)
            )
    }
    @ViewBuilder
    private func combatCalloutBadge(_ text: String) -> some View {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmed.isEmpty {
            Color.clear.frame(height: 22)
        } else {
            let isHeavyCallout = trimmed.contains("爆头") || trimmed.contains("暴击")
                || trimmed.contains("破防") || trimmed.contains("背投")
                || trimmed.contains("过肩摔") || trimmed.contains("摔地")
                || trimmed.contains("抹除") || trimmed.contains("灾变")
                || trimmed.contains("决杀") || trimmed.contains("斩杀")
                || trimmed.contains("天罚") || trimmed.contains("引爆")
                || trimmed.contains("破招") || trimmed.contains("撞墙")
                || trimmed.contains("真身") || trimmed.contains("救赎")
                || trimmed.contains("击落") || trimmed.contains("神柱")
                || trimmed.contains("代死") || trimmed.contains("弹反")
                || trimmed.contains("霸体")
            let isShadowCallout = !isHeavyCallout && (trimmed.contains("暗影")
                || trimmed.contains("虚化") || trimmed.contains("瞬闪")
                || trimmed.contains("死士") || trimmed.contains("拼刀")
                || trimmed.contains("拆投") || trimmed.contains("夜曲")
                || trimmed.contains("锁链") || trimmed.contains("化身")
                || trimmed.contains("腾云") || trimmed.contains("凌空")
                || trimmed.contains("闪避"))
            let textGrad = LinearGradient(
                colors: isHeavyCallout
                    ? [Color(red: 1.0, green: 0.96, blue: 0.76), Color(red: 1.0, green: 0.76, blue: 0.24)]
                    : isShadowCallout
                        ? [Color(red: 0.86, green: 0.98, blue: 1.0), Color(red: 0.44, green: 0.86, blue: 1.0)]
                        : [Color.white, Color(red: 0.92, green: 0.86, blue: 0.70)],
                startPoint: .top, endPoint: .bottom
            )
            let slashAccent = isHeavyCallout
                ? Color(red: 0.96, green: 0.68, blue: 0.22)
                : isShadowCallout
                    ? Color(red: 0.34, green: 0.80, blue: 1.0)
                    : Color(red: 0.82, green: 0.72, blue: 0.50)
            ZStack {
                // Frameless tapered ink-brush backing ribbon (zero system rectangle pill!)
                LinearGradient(
                    colors: [Color.clear, Color.black.opacity(isHeavyCallout ? 0.64 : 0.46), Color.clear],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(height: isHeavyCallout ? 28 : 22)
                .overlay(alignment: .bottom) {
                    LinearGradient(
                        colors: [Color.clear, slashAccent.opacity(0.75), Color.clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                    .frame(height: 1.2)
                }
                Text(trimmed)
                    .font(.system(size: isHeavyCallout ? 18 : 15, weight: .black, design: .serif).italic())
                    .tracking(1.6)
                    .foregroundStyle(textGrad)
                    .shadow(color: Color.black.opacity(0.95), radius: 2.2, x: 0, y: 1.6)
                    .padding(.horizontal, 24)
                    .padding(.vertical, 3)
            }
            .fixedSize(horizontal: true, vertical: false)
        }
    }

    /// Frameless full-width ink-brush calligraphy & forged-gold katana slash banner replacing the old grey Toast box.
    private func cinematicRoundBreakBanner(winner: Int?) -> some View {
        let localWon = winner == session.localFighterIndex
        let isDraw = winner == nil
        let isPerfect = localWon && session.localFighter.health >= session.game.maximumHealth(session.localFighterIndex)
        let headline: String = isDraw ? "平 局" : (isPerfect ? "完 胜" : (localWon ? "回合胜" : "回合败"))
        let subtitle: String = isDraw
            ? "双方力竭 · 重整再战"
            : (isPerfect ? "毫发无伤 · 宗师压制" : (localWon ? "一剑定音 · 再下一城" : "暂退半步 · 蓄势反击"))
        let accentTop = isDraw
            ? Color(red: 0.84, green: 0.88, blue: 0.94)
            : (localWon ? Color(red: 1.0, green: 0.95, blue: 0.72) : Color(red: 0.98, green: 0.54, blue: 0.44))
        let accentBot = isDraw
            ? Color(red: 0.56, green: 0.62, blue: 0.70)
            : (localWon ? Color(red: 0.94, green: 0.64, blue: 0.16) : Color(red: 0.74, green: 0.16, blue: 0.14))
        let bladeTint = localWon ? Color(red: 1.0, green: 0.80, blue: 0.30) : Color(red: 0.94, green: 0.28, blue: 0.22)

        return ZStack {
            // Wide horizontal tapered ink-wash brushstroke band (NO rounded grey system box!)
            LinearGradient(
                colors: [
                    Color.clear,
                    Color.black.opacity(0.76),
                    Color(red: 0.05, green: 0.04, blue: 0.05, opacity: 0.86),
                    Color.black.opacity(0.76),
                    Color.clear
                ],
                startPoint: .leading,
                endPoint: .trailing
            )
            .frame(maxWidth: .infinity, maxHeight: 112)
            .overlay(alignment: .top) {
                LinearGradient(
                    colors: [Color.clear, bladeTint.opacity(0.85), Color.white.opacity(0.95), bladeTint.opacity(0.85), Color.clear],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(height: 1.6)
            }
            .overlay(alignment: .bottom) {
                LinearGradient(
                    colors: [Color.clear, bladeTint.opacity(0.65), bladeTint.opacity(0.90), bladeTint.opacity(0.65), Color.clear],
                    startPoint: .leading, endPoint: .trailing
                )
                .frame(height: 1.2)
            }

            VStack(spacing: 5) {
                Text(headline)
                    .font(.system(size: 46, weight: .black, design: .serif).italic())
                    .tracking(6)
                    .foregroundStyle(LinearGradient(colors: [accentTop, accentBot], startPoint: .top, endPoint: .bottom))
                    .shadow(color: Color.black.opacity(0.96), radius: 4, x: 0, y: 3)
                    .shadow(color: bladeTint.opacity(0.55), radius: 14, x: 0, y: 0)
                Text(subtitle)
                    .font(.system(size: 13, weight: .bold, design: .serif))
                    .tracking(3.2)
                    .foregroundStyle(Color(red: 0.96, green: 0.92, blue: 0.82).opacity(0.90))
                    .shadow(color: Color.black.opacity(0.92), radius: 2, x: 0, y: 1)
            }
            .padding(.vertical, 10)
        }
        .frame(maxWidth: .infinity)
    }
    private func updateMusic() {
        if !session.setup.originalWeapons {
            DuelAdaptiveBGM.shared.setMode(musicVisible ? .battle : .stopped, paused: session.paused)
            return
        }
        // Keep the visible battle's claim even while loading, so an underlying
        // lobby cannot take over. Do not construct/play audio before readiness.
        music.update(visible: musicVisible, paused: session.paused || !session.sourceMusicReady) { [weak session] in
            guard let session else { return false }
            return !session.paused && session.sourceMusicReady
        }
    }
    private func resumeMatch(restarting: Bool = false) {
        showingMoveList = false
        showingSettingsSheet = false
        let resumed = session.performUserResume(restarting: restarting)
        updateMusic()
        // A callback may have closed/paused/failed the session during the
        // attempt. Only the still-ready successful user action clears safety.
        guard resumed, !session.paused, session.sourceMusicReady else { return }
        music.resumeAfterUserAction(sessionInterruptionEnded: true)
    }
    private func exitMatch() {
        showingMoveList = false
        showingSettingsSheet = false
        musicVisible = false; music.close()
        if !session.setup.originalWeapons {
            DuelAdaptiveBGM.shared.setMode(.stopped)
        }
        if let preparation { preparation.requestExit { onExit?() } }
        else if let onExit { session.shutdown(); onExit() }
        else { session.shutdown(); dismiss() }
    }
    private var loadingPanel: some View {
        panel {
            Text(loadingText ?? "正在准备联机画面")
                .font(.headline.weight(.bold))
                .foregroundStyle(Color(red: 0.98, green: 0.92, blue: 0.78))
                .accessibilityIdentifier("duel.network.preparing")
            if let error = session.loadError {
                Text(error)
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.40))
                    .accessibilityIdentifier("duel.resourceError")
            }
            martialModalButton("退出联机", primary: false) { exitMatch() }
                .accessibilityIdentifier("duel.network.exit")
        }
    }
    private var pausePanel: some View {
        panel {
            Text(networkMenuOpen && !session.paused ? "联机菜单" : "暂 停")
                .font(.system(size: 24, weight: .black, design: .serif))
                .tracking(3)
                .foregroundStyle(Color(red: 0.98, green: 0.92, blue: 0.78))
            if let error = session.loadError {
                Text(error)
                    .foregroundStyle(Color(red: 1.0, green: 0.45, blue: 0.40))
                    .accessibilityIdentifier("duel.resourceError")
            } else if networkMenuOpen && !session.paused {
                martialModalButton("继续对决", primary: true) { networkMenuOpen = false }
                    .accessibilityIdentifier("duel.resume")
                if let onNetworkReturnToLobby {
                    martialModalButton("返回房间选角", primary: false) { networkMenuOpen = false; onNetworkReturnToLobby() }
                        .accessibilityIdentifier("duel.network.returnLobby")
                }
            } else if session.allowsLocalRestart {
                HStack(spacing: 10) {
                    martialModalButton("继续对决", primary: true) { resumeMatch() }
                        .accessibilityIdentifier("duel.resume")
                    martialModalButton("重新挑战", primary: false) { resumeMatch(restarting: true) }
                        .accessibilityIdentifier("duel.restart")
                }
            } else if let onNetworkReturnToLobby {
                martialModalButton("返回房间选角", primary: false) { onNetworkReturnToLobby() }
                    .accessibilityIdentifier("duel.network.returnLobby")
            }
            if !session.setup.originalWeapons {
                HStack(spacing: 10) {
                    martialModalButton("查看出招表", primary: false) { showingMoveList = true }
                        .accessibilityIdentifier("duel.pause.moveList")
                    martialModalButton("操控与画质", primary: false) {
                        settingsInitialTab = .controls
                        showingSettingsSheet = true
                    }
                    .accessibilityIdentifier("duel.pause.settings")
                }
                martialModalButton("手柄键位 · 电视投屏设置", primary: false) {
                    settingsInitialTab = .gamepadTV
                    showingSettingsSheet = true
                }
                .accessibilityIdentifier("duel.pause.gamepadTV")
            }
            martialModalButton(onExit != nil ? "退出联机房间" : "返回角色选择", primary: false) { exitMatch() }
                .accessibilityIdentifier("duel.exit")
            if gamepad.hasController {
                Text(networkMenuOpen && !session.paused
                     ? "手柄：A / B / Menu 继续 · Y 返回选角"
                     : "手柄：A / Menu 继续 · X 重新挑战 · B 返回")
                    .font(.caption2).foregroundStyle(Color.white.opacity(0.62))
            }
            Text(session.characterStatus)
                .font(.caption)
                .foregroundStyle(Color(red: 0.90, green: 0.84, blue: 0.72).opacity(0.84))
                .accessibilityIdentifier("duel.characterStatus")
            Text(session.report)
                .font(.caption2.monospaced())
                .foregroundStyle(Color.white.opacity(0.54))
                .multilineTextAlignment(.center)
        }
    }
    private func resultPanel(_ winner: Int) -> some View {
        let local = session.localFighterIndex
        let stats = session.matchStats
        let towerFloor = session.setup.towerFloor
        let won = winner == local
        let activeTowerRun = towerStore.activeRun
        let draftRelics: [DuelRiftRelic] = (towerFloor != nil && won) ? (activeTowerRun?.pendingDraftChoices ?? []) : []
        let towerCleared = towerFloor != nil && won && (activeTowerRun?.isCompleted == true)
        return panel {
            if let floor = towerFloor {
                Text(towerCleared ? "九重天登顶 · 刀道宗师" : (won ? "第\(floor.floor)重告捷 · \(floor.title)" : "止步第\(floor.floor)重"))
                    .font(.title.bold())
                    .foregroundStyle(won ? Color(red: 0.98, green: 0.86, blue: 0.48) : .white)
            } else {
                Text(won ? "对决胜利" : "这次惜败").font(.largeTitle.bold())
            }
            Text("\(session.game.wins[0]) : \(session.game.wins[1]) · 命中 \(session.localLandedHits) 次 · 弹反 \(stats.perfectParries[local]) 次")
                .font(.subheadline)
            if !session.setup.originalWeapons {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    statCard(title: "最高连击", value: "\(stats.maxCombo[local])")
                    statCard(title: "完美弹反", value: "\(stats.perfectParries[local])")
                    statCard(title: "暴击", value: "\(stats.criticalHits[local])")
                    statCard(title: "破防", value: "\(stats.guardBreaks[local])")
                    statCard(title: "拼刀", value: "\(stats.bladeClashes)")
                    statCard(title: "累计伤害", value: "\(session.localDamageDealt)")
                }
                .accessibilityIdentifier("duel.result.stats")
            }
            if !draftRelics.isEmpty, let onTowerAdvance {
                VStack(spacing: 8) {
                    Text("择一武学秘卷 · 直赴第\((towerFloor?.floor ?? 1) + 1)重")
                        .font(.subheadline.weight(.heavy))
                        .foregroundStyle(Color(red: 0.98, green: 0.84, blue: 0.42))
                    HStack(spacing: 8) {
                        ForEach(draftRelics) { relic in
                            Button {
                                onTowerAdvance(relic)
                            } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    HStack(spacing: 4) {
                                        Image(systemName: relic.sfSymbol)
                                            .font(.system(size: 12, weight: .bold))
                                            .foregroundStyle(Color(red: 0.98, green: 0.80, blue: 0.36))
                                        Text(relic.title)
                                            .font(.system(size: 12.5, weight: .heavy, design: .rounded))
                                            .foregroundStyle(.white)
                                        Spacer(minLength: 0)
                                        Text(relic.rarityTag)
                                            .font(.system(size: 9, weight: .bold))
                                            .foregroundStyle(Color.black)
                                            .padding(.horizontal, 5).padding(.vertical, 1)
                                            .background(Color(red: 0.96, green: 0.82, blue: 0.44), in: Capsule())
                                    }
                                    Text(relic.summary)
                                        .font(.system(size: 10, weight: .medium))
                                        .foregroundStyle(.white.opacity(0.84))
                                        .multilineTextAlignment(.leading)
                                        .fixedSize(horizontal: false, vertical: true)
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .padding(9)
                                .background(Color.white.opacity(0.10), in: RoundedRectangle(cornerRadius: 10))
                                .overlay(RoundedRectangle(cornerRadius: 10).stroke(Color(red: 0.94, green: 0.78, blue: 0.42).opacity(0.65), lineWidth: 1))
                            }
                            .buttonStyle(.plain)
                            .accessibilityIdentifier("duel.tower.relic.\(relic.rawValue)")
                        }
                    }
                }
                .padding(.vertical, 4)
            } else if towerFloor != nil {
                HStack(spacing: 10) {
                    if let onTowerRestart {
                        martialModalButton(towerCleared ? "再登九重天" : "重登九重天", primary: true) { onTowerRestart() }
                            .accessibilityIdentifier("duel.rematch")
                    }
                    if session.hasReplayData {
                        martialModalButton("观看回放", primary: false) { session.startReplay() }
                            .accessibilityIdentifier("duel.replay.watch")
                    }
                }
            } else if session.allowsLocalRestart {
                HStack(spacing: 10) {
                    martialModalButton("重新挑战", primary: true) {
                        recordedOutcome = false
                        resumeMatch(restarting: true)
                    }
                    .accessibilityIdentifier("duel.rematch")
                    if session.hasReplayData {
                        martialModalButton("观看回放", primary: false) { session.startReplay() }
                            .accessibilityIdentifier("duel.replay.watch")
                    }
                }
            } else if let onNetworkRematch {
                martialModalButton(networkRematchVoted ? "已发起再来一局，等待对方…" : "再来一局", primary: true) {
                    onNetworkRematch()
                }
                .disabled(networkRematchVoted)
                .accessibilityIdentifier("duel.rematch")
                if let onNetworkReturnToLobby {
                    martialModalButton("返回房间选角", primary: false) { onNetworkReturnToLobby() }
                        .accessibilityIdentifier("duel.network.returnLobby")
                }
            }
            martialModalButton(onExit != nil ? "离开房间" : "返回角色选择", primary: false) { exitMatch() }
                .accessibilityIdentifier("duel.resultExit")
            if gamepad.hasController {
                Text(onNetworkRematch != nil ? "手柄：A 再来一局 · Y 返回选角 · B 离开房间" : "手柄：A 重新挑战 · B 返回角色选择")
                    .font(.caption2).foregroundStyle(Color.white.opacity(0.62))
            }
        }
        .onAppear {
            guard !recordedOutcome else { return }
            recordedOutcome = true
            let localFighter = session.game.fighters[local]
            let maxHP = session.game.maximumHealth(local)
            if towerFloor != nil {
                towerStore.recordFloorOutcome(
                    won: won,
                    remainingHealth: localFighter.health,
                    maxHealth: maxHP,
                    parries: stats.perfectParries[local],
                    guardBreaks: stats.guardBreaks[local],
                    damage: session.localDamageDealt
                )
            } else if !session.setup.originalWeapons && session.setup.mode == .versus {
                towerStore.recordStandardMatch(
                    hero: localFighter.hero,
                    won: won,
                    parries: stats.perfectParries[local]
                )
            }
        }
    }
    private func statCard(title: String, value: String) -> some View {
        VStack(spacing: 2) {
            Text(value)
                .font(.system(size: 16, weight: .black, design: .rounded).monospacedDigit())
                .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.52))
            Text(title)
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(.white.opacity(0.75))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 6)
        .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 10))
    }
    private func cinematicSlashBanner(_ text: String) -> some View {
        let isKO = text.contains("K.O")
        let accent = isKO ? Color(red: 1.0, green: 0.30, blue: 0.22) : Color(red: 0.98, green: 0.84, blue: 0.42)
        return ZStack {
            Rectangle()
                .fill(
                    LinearGradient(
                        colors: [.clear, Color.black.opacity(0.76), Color.black.opacity(0.84), .clear],
                        startPoint: .leading, endPoint: .trailing
                    )
                )
                .frame(height: isKO ? 72 : 58)
                .overlay(alignment: .top) { Rectangle().fill(accent.opacity(0.85)).frame(height: 1.5) }
                .overlay(alignment: .bottom) { Rectangle().fill(accent.opacity(0.85)).frame(height: 1.5) }
                .rotationEffect(.degrees(-2.5))
            Text(text)
                .font(.system(size: isKO ? 38 : 30, weight: .black, design: .rounded).italic())
                .tracking(3)
                .foregroundStyle(
                    LinearGradient(
                        colors: [.white, accent],
                        startPoint: .top, endPoint: .bottom
                    )
                )
                .shadow(color: .black.opacity(0.95), radius: 6, x: 0, y: 3)
        }
        .accessibilityIdentifier("duel.cinematicBanner")
    }
    private struct MoveEntry: Identifiable {
        let id: String
        let input: String
        let name: String
        let detail: String
        let tags: [String]
    }
    private func moveEntries(for hero: DuelGame.Hero) -> [MoveEntry] {
        var rows: [MoveEntry] = [
            .init(id: "combo", input: "点按武器 ×3", name: "基础三连斩", detail: "快速起手并压制对手防御", tags: ["连段"]),
            .init(id: "fwd", input: "前 + 武器", name: hero == .liu ? "突进撕裂连爪" : "突进连击", detail: "拉近身位的多段压制招式", tags: ["多段"]),
            .init(id: "up", input: "上 + 武器", name: "挑空斩 / 爆头", detail: "高判定命中触发爆头浮空，可接空中追击", tags: ["爆头", "浮空"]),
            .init(id: "down", input: "下 + 武器", name: "下段扫击", detail: "低位牵制，压制近身站防", tags: ["低段"]),
            .init(id: "back", input: "后 + 武器", name: "撤步反斩", detail: "后撤拉开身位同时挥刃反击", tags: ["拉扯"]),
            .init(id: "heavy", input: "长按武器", name: hero == .wuYong ? "居合蓄力重斩" : "重击破势", detail: hero == .wuYong ? "蓄满必暴击并破防" : "高伤害压制，部分霸体", tags: hero == .wuYong ? ["蓄力", "必暴", "破防"] : ["重击"]),
            .init(id: "kick", input: "方向 + 腿", name: "近身格斗腿法", detail: "近距高速反击与低扫破下段，倒地起身可点按腿反击", tags: ["快速"]),
            .init(id: "throw", input: "贴身 前/后+武器 或 摔投键", name: "近身摔投 / 拆投", detail: "贴身抓领过肩摔或背投换边（无视格挡并重创架势）；遭抓取瞬间按武器/摔投可拆投挣脱", tags: ["破防", "投技"]),
        ]
        switch hero {
        case .wuYong:
            rows.append(.init(id: "ranged", input: "远程键", name: "死士突袭", detail: "随时召唤暗影死士切入眩晕对手，并可代死重生一次", tags: ["异步", "眩晕"]))
            rows.append(.init(id: "kickf", input: "前 + 腿", name: "无情突进踢", detail: "霸体突进踢击（冷却期间转为普通腿击）", tags: ["霸体"]))
            rows.append(.init(id: "shadow", input: "暗影键 / 后+暗影", name: "暗影灾变 · 霸权斩", detail: "满暗影触发暗影形态与决杀斩击，破防并巨额伤害", tags: ["暗影", "破防"]))
            rows.append(.init(id: "phase2", input: "上 + 暗影键 / 二段大招键", name: "二段大招 · 瞬狱杀", detail: "慢动作极影直接穿过敌人身体现身背后，触发五段交叉斩与收刀引爆（无视防御）", tags: ["二段大招", "穿身", "慢动作"]))
        case .liu:
            rows.append(.init(id: "ranged", input: "远程键", name: "暗影飞镖 / 兽态暗影刺", detail: "中远距飞镖蓄影；化身为暗影兽后发射暗影尖刺", tags: ["远程", "蓄影"]))
            rows.append(.init(id: "shadow", input: "暗影键", name: "暗影兽化降临", detail: "满影引爆震波永久变身暗影兽，爪击命中与格挡均吸血", tags: ["暗影", "变身", "吸血"]))
            rows.append(.init(id: "beastjump", input: "兽态 · 暗影键", name: "兽影裂空扑杀", detail: "高速暗影飞扑破防重创对手", tags: ["暗影", "破防"]))
            rows.append(.init(id: "phase2", input: "兽态满影 · 上 + 暗影键", name: "二段大招 · 虚空噬灭", detail: "慢动作暗影君威爆发，高速暗影兽撕裂连斩与紫雷虚空震爆（无视防御）", tags: ["二段大招", "破防", "慢动作"]))
        case .gale:
            rows.append(.init(id: "ranged", input: "远程键", name: "暗影锁链摔地", detail: "甩出铁链缠绕对手，凌空拽起并重重摔砸在地（下蹲可闪避）", tags: ["远程", "抓取", "摔砸"]))
            rows.append(.init(id: "passive", input: "被动触发", name: "暗影化身不灭", detail: "濒死自动无敌复苏 780 HP 并震退对手（每回合一次）", tags: ["复苏", "霸体"]))
            rows.append(.init(id: "shadow", input: "前/下 + 暗影键", name: "军团斩 / 暗影震地", detail: "强霸体巨剑破防斩与天降暗影震地", tags: ["暗影", "破防", "霸体"]))
            rows.append(.init(id: "phase2", input: "满影 · 上 + 暗影键", name: "二段大招 · 军团裁决", detail: "慢动作幽蓝锁链束缚敌人，腾空巨剑暗雷裂地三段裁决（无视防御）", tags: ["二段大招", "破防", "慢动作"]))
        case .ember:
            rows.append(.init(id: "ranged", input: "远程键", name: "腾云攀棍", detail: "跃上金箍神柱凌空规避低中段攻击并积攒暗影", tags: ["凌空", "闪避"]))
            rows.append(.init(id: "plunge", input: "攀棍中 · 武器键", name: "凌空俯冲劈棍", detail: "从神柱俯冲突袭打断对手", tags: ["凌空", "突袭"]))
            rows.append(.init(id: "shadow", input: "暗影键 / 攀棍中暗影", name: "定海神柱天降", detail: "高空破防巨力砸击，无视自动防御", tags: ["破防", "霸体"]))
            rows.append(.init(id: "phase2", input: "满影 · 上 + 暗影键", name: "二段大招 · 擎天金箍", detail: "慢动作腾云翻腾跃空，擎天金箍棒流星陨落三段金波镇狱（无视防御）", tags: ["二段大招", "破防", "慢动作"]))
        }
        return rows
    }
    private func moveListOverlay(for hero: DuelGame.Hero) -> some View {
        ZStack {
            Color.black.opacity(0.76).ignoresSafeArea()
                .onTapGesture { showingMoveList = false }
            VStack(alignment: .leading, spacing: 12) {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("\(hero.name) · 出招表")
                            .font(.system(size: 19, weight: .black, design: .serif))
                            .tracking(1.2)
                            .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.56))
                        Text("站立或后退自动格挡 · 红光招式破防需跳跃/翻滚规避")
                            .font(.caption2)
                            .foregroundStyle(.white.opacity(0.74))
                    }
                    Spacer()
                    Button {
                        DuelHapticsEngine.shared.play(.uiTick)
                        showingMoveList = false
                    } label: {
                        Text("关闭")
                            .font(.system(size: 13, weight: .heavy, design: .rounded))
                            .foregroundStyle(Color(red: 0.10, green: 0.07, blue: 0.03))
                            .padding(.horizontal, 14)
                            .padding(.vertical, 6)
                            .background(
                                LinearGradient(
                                    colors: [Color(red: 0.98, green: 0.86, blue: 0.50), Color(red: 0.84, green: 0.63, blue: 0.24)],
                                    startPoint: .top, endPoint: .bottom
                                ),
                                in: RoundedRectangle(cornerRadius: 9, style: .continuous)
                            )
                    }
                    .buttonStyle(.plain)
                    .accessibilityIdentifier("duel.moveList.close")
                }
                ScrollView {
                    VStack(spacing: 8) {
                        ForEach(moveEntries(for: hero)) { entry in
                            HStack(alignment: .top, spacing: 10) {
                                Text(entry.input)
                                    .font(.caption.weight(.heavy).monospaced())
                                    .foregroundStyle(Color(red: 0.98, green: 0.86, blue: 0.52))
                                    .frame(width: 112, alignment: .leading)
                                VStack(alignment: .leading, spacing: 3) {
                                    HStack(spacing: 6) {
                                        Text(entry.name).font(.subheadline.bold()).foregroundStyle(.white)
                                        ForEach(entry.tags, id: \.self) { tag in
                                            moveListTagBadge(tag)
                                        }
                                    }
                                    Text(entry.detail)
                                        .font(.caption)
                                        .foregroundStyle(.white.opacity(0.78))
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(10)
                            .background(Color.white.opacity(0.05), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 10, style: .continuous)
                                    .stroke(Color(red: 0.84, green: 0.69, blue: 0.40).opacity(0.20), lineWidth: 0.7)
                            )
                        }
                    }
                }
                .frame(maxHeight: 280)
            }
            .padding(20)
            .frame(maxWidth: 540)
            .background(
                LinearGradient(
                    colors: [Color(red: 0.11, green: 0.12, blue: 0.15, opacity: 0.97),
                             Color(red: 0.05, green: 0.06, blue: 0.08, opacity: 0.99)],
                    startPoint: .top, endPoint: .bottom
                ),
                in: RoundedRectangle(cornerRadius: 22, style: .continuous)
            )
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .stroke(
                        LinearGradient(
                            colors: [Color(red: 0.94, green: 0.78, blue: 0.44).opacity(0.72),
                                     Color(red: 0.52, green: 0.42, blue: 0.24).opacity(0.32)],
                            startPoint: .topLeading, endPoint: .bottomTrailing
                        ),
                        lineWidth: 1.2
                    )
            )
            .shadow(color: Color.black.opacity(0.80), radius: 22, y: 10)
            .accessibilityIdentifier("duel.moveList.panel")
        }
    }
    private var practiceFrameDataBadge: some View {
        let adv = session.lastFrameAdvantage
        let advText: String
        let advColor: Color
        if let adv {
            if adv > 0 {
                advText = "+\(adv)f 有利"
                advColor = Color(red: 0.34, green: 0.94, blue: 0.56)
            } else if adv < 0 {
                advText = "\(adv)f 不利"
                advColor = Color(red: 1.0, green: 0.44, blue: 0.36)
            } else {
                advText = "0f 均势"
                advColor = Color(red: 0.96, green: 0.86, blue: 0.52)
            }
        } else {
            advText = "帧差 --"
            advColor = .white.opacity(0.75)
        }
        let sarText: String
        if let prof = session.lastMoveFrameProfile {
            sarText = " · \(prof.startup)f/\(prof.active)f/\(prof.recovery)f"
        } else {
            sarText = ""
        }
        return VStack(alignment: .trailing, spacing: 4) {
            Text("连段 \(session.matchStats.lastComboDamage)\(sarText) · \(advText)")
            .font(.system(size: 11, weight: .heavy, design: .rounded).monospacedDigit())
            .foregroundStyle(advColor)
            .padding(.horizontal, 8)
            .padding(.vertical, 2)
            .background(Capsule().fill(Color.black.opacity(0.58)))
            .overlay(Capsule().stroke(advColor.opacity(0.32), lineWidth: 0.8))
            .accessibilityIdentifier("duel.practice.frameData")
            if let prof = session.lastMoveFrameProfile {
                DuelFrameMeterOverlay.fromMoveProfile(
                    startup: prof.startup,
                    active: prof.active,
                    recovery: prof.recovery,
                    advantage: adv ?? 0,
                    palette: DuelFeaturedCoordinator.shared.colorblindPalette
                )
            }
        }
    }
    private func moveListTagBadge(_ tag: String) -> some View {
        let color: Color
        if tag == "破防" {
            color = Color(red: 1.0, green: 0.44, blue: 0.36)
        } else if tag == "暗影" {
            color = Color(red: 0.50, green: 0.92, blue: 1.0)
        } else {
            color = Color(red: 0.98, green: 0.84, blue: 0.42)
        }
        return Text(tag)
            .font(.system(size: 9.5, weight: .heavy))
            .foregroundStyle(color)
            .padding(.horizontal, 5)
            .padding(.vertical, 1)
            .background(Capsule().fill(Color.white.opacity(0.10)))
    }
    private func martialModalButton(_ title: String, primary: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14.5, weight: .heavy, design: .rounded))
                .tracking(0.8)
                .foregroundStyle(primary ? Color(red: 0.10, green: 0.07, blue: 0.03) : Color(red: 0.96, green: 0.91, blue: 0.80))
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .background(
                    LinearGradient(
                        colors: primary
                            ? [Color(red: 0.98, green: 0.86, blue: 0.50), Color(red: 0.84, green: 0.63, blue: 0.24)]
                            : [Color(red: 0.18, green: 0.19, blue: 0.23, opacity: 0.92), Color(red: 0.09, green: 0.10, blue: 0.13, opacity: 0.95)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 11, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 11, style: .continuous)
                        .stroke(
                            primary ? Color(red: 1.0, green: 0.94, blue: 0.72).opacity(0.85) : Color(red: 0.84, green: 0.69, blue: 0.40).opacity(0.45),
                            lineWidth: 1.1
                        )
                )
        }
        .buttonStyle(.plain)
    }
    private func panel<Content: View>(@ViewBuilder content: () -> Content) -> some View {
        ZStack {
            Color.black.opacity(0.68).ignoresSafeArea()
            VStack(spacing: 12, content: content)
                .padding(22)
                .frame(maxWidth: 430)
                .background(
                    LinearGradient(
                        colors: [Color(red: 0.11, green: 0.12, blue: 0.15, opacity: 0.96), Color(red: 0.05, green: 0.06, blue: 0.08, opacity: 0.98)],
                        startPoint: .top, endPoint: .bottom
                    ),
                    in: RoundedRectangle(cornerRadius: 20, style: .continuous)
                )
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .stroke(
                            LinearGradient(
                                colors: [Color(red: 0.94, green: 0.78, blue: 0.44).opacity(0.72), Color(red: 0.52, green: 0.42, blue: 0.24).opacity(0.32)],
                                startPoint: .topLeading, endPoint: .bottomTrailing
                            ),
                            lineWidth: 1.25
                        )
                )
                .shadow(color: Color.black.opacity(0.75), radius: 22, y: 10)
        }
    }
}

struct DuelWeaponControls: UIViewRepresentable {
    // Observe the session here as well as in the enclosing HUD. Its identity
    // stays unchanged across ticks, so a plain reference can leave UIKit's
    // readiness/accessibility state stale when SwiftUI skips this child.
    @ObservedObject var session: DuelSession
    var requiresSourceArt: Bool = true
    var onPauseOverride: (() -> Void)? = nil

    @MainActor
    final class Coordinator {
        var cancellables = Set<AnyCancellable>()
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> DuelSourceControlsView {
        let view = DuelSourceControlsView(
            assetDirectory: session.weaponAssets?.directory,
            showsTsushimaSeals: session.usesUnityRenderer
        )
        guard bind(view) else { return view }
        if session.usesUnityRenderer {
            let runtime = DuelUnityRuntime.shared
            runtime.$isMatchPaused
                .removeDuplicates()
                .dropFirst()
                .sink { [weak session] _ in
                    // @Published emits in willSet; defer to next MainActor turn so committed state is visible.
                    Task { @MainActor [weak session] in
                        session?.refreshControlsReadiness?()
                    }
                }
                .store(in: &context.coordinator.cancellables)
            runtime.$lastMatchWinnerIndex
                .removeDuplicates()
                .dropFirst()
                .sink { [weak session] _ in
                    Task { @MainActor [weak session] in
                        session?.refreshControlsReadiness?()
                    }
                }
                .store(in: &context.coordinator.cancellables)
        }
        if requiresSourceArt && !view.sourceArtAvailable { session.characterFailed() }
        updateUIView(view, context: context)
        return view
    }
    static func dismantleUIView(_ uiView: DuelSourceControlsView, coordinator: Coordinator) {
        coordinator.cancellables.removeAll()
        uiView.shutdown()
    }
    @discardableResult
    func bind(_ view: DuelSourceControlsView) -> Bool {
        if session.driver == .offline, !session.claimOfflineControls(view) {
            view.shutdown()
            return false
        }
        guard session.acceptsWeaponControls(view) else { view.shutdown(); return false }
        session.bindArtworkControls(view)
        view.peripheralInput.twoPlayerCouchMode = (session.setup.p2ControlMode == 1)
        view.peripheralInput.canAccept = { [weak session, weak view] in
            guard let session, let view else { return false }
            let unityPaused = session.usesUnityRenderer && DuelUnityRuntime.shared.isMatchPaused
            return session.acceptsWeaponControls(view) && !session.paused && !unityPaused &&
                view.inputEnabled && view.window != nil && !view.isShutdown
        }
        let pauseOverride = onPauseOverride
        view.peripheralInput.onPausePressed = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            if session.usesUnityRenderer {
                let u = DuelUnityRuntime.shared
                let matchOver = (u.latestHud?.matchOver ?? false) || (u.lastMatchWinnerIndex != nil)
                guard !matchOver else { return }
                let willPause = !u.isMatchPaused
                session.clearInput()
                if !willPause { session.resume() }
                u.setMatchPaused(willPause)
                return
            }
            if let pauseOverride {
                if case .fighting = session.game.phase { pauseOverride() }
            } else if !session.paused, case .fighting = session.game.phase {
                session.pause()
            }
        }
        view.peripheralInput.onQuickThrow = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view), !session.paused else { return }
            session.triggerCloseThrow()
        }
        view.peripheralInput.onControllersChanged = { [weak view] names in
            view?.gamepadConnected = !names.isEmpty
        }
        view.gamepadConnected = !view.peripheralInput.connectedControllerNames.isEmpty
        view.peripheralInput.onState = { [weak session, weak view] source, state, cancelled in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            if !cancelled && (state.x != 0 || state.y != 0 || !state.actions.isEmpty || state.guardHeld) {
                view.notePeripheralInputUsed()
            }
            var filtered = state
            filtered.actions = Set(state.actions.filter {
                guard let action = DuelSourceControlsView.Action(rawValue: $0.rawValue) else { return false }
                return view.state(for: action).enabled
            })
            let ext = view.peripheralInput.extras(for: source)
            session.updatePhysicalInput(filtered, source: source, cancelled: cancelled, extras: ext)
        }
        view.onDirection = { [weak session, weak view] x, y in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            session.weaponDirection(x: x, y: y)
        }
        view.onAction = { [weak session, weak view] action, down in
            guard let session, let view, session.acceptsWeaponControls(view),
                  let command = DuelWeaponInput.Action(rawValue: action.rawValue) else { return }
            session.weaponAction(command, down: down)
        }
        view.onActionCancelled = { [weak session, weak view] action in
            guard let session, let view, session.acceptsWeaponControls(view),
                  let command = DuelWeaponInput.Action(rawValue: action.rawValue) else { return }
            session.cancelWeaponAction(command)
        }
        view.onGuard = { [weak session, weak view] held in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            session.weaponGuard(held)
        }
        view.onImpact = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view), session.usesUnityRenderer else { return }
            DuelUnityRuntime.shared.pushInput(
                DuelUnityInputPayload(
                    moveX: 0, vertical: 0, weapon: false, heavy: false,
                    kick: false, ranged: false, shadow: false, guardHeld: false, impact: true
                )
            )
        }
        view.onStanceMorph = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view), session.usesUnityRenderer else { return }
            DuelUnityRuntime.shared.sendNextGen20Command("STANCE_MORPH_P1")
        }
        view.onInputCancelled = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            session.cancelWeaponInput()
        }
        if session.driver == .offline {
            view.onShutdown = { [weak session, weak view] in
                guard let view else { return }
                session?.releaseOfflineControls(view)
            }
        }
        session.inputReset = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            view.cancelAll(notify: false)
        }
        let reqSource = requiresSourceArt
        session.refreshControlsReadiness = { [weak session, weak view] in
            guard let session, let view, session.acceptsWeaponControls(view) else { return }
            DuelWeaponControls(session: session, requiresSourceArt: reqSource, onPauseOverride: pauseOverride).updateReadiness(view)
        }
        if session.usesUnityRenderer {
            DuelUnityRuntime.shared.onHudSnapshotUpdated = { [weak session] _ in
                session?.refreshControlsReadiness?()
            }
        }
        session.lastShadowControlsSig = .max
        return true
    }
    func updateUIView(_ view: DuelSourceControlsView, context: Context) { updateReadiness(view) }
    private func enabledReadinessMask(_ view: DuelSourceControlsView) -> UInt8 {
        var mask: UInt8 = view.inputEnabled ? 1 : 0
        if view.state(for: .weapon).enabled { mask |= 1 << 1 }
        if view.state(for: .kick).enabled { mask |= 1 << 2 }
        if view.state(for: .ranged).enabled { mask |= 1 << 3 }
        if view.state(for: .shadow).enabled { mask |= 1 << 4 }
        return mask
    }
    func updateReadiness(_ view: DuelSourceControlsView) {
        let prevMask = enabledReadinessMask(view)
        guard session.acceptsWeaponControls(view) else {
            view.inputEnabled = false
            if enabledReadinessMask(view) != prevMask { view.peripheralInput.refreshReadiness() }
            return
        }
        view.isHidden = session.isReplaying
        if session.usesUnityRenderer {
            let u = DuelUnityRuntime.shared
            let matchOver = (u.latestHud?.matchOver ?? false) || (u.lastMatchWinnerIndex != nil)
            view.inputEnabled = !u.isMatchPaused && !matchOver && session.loadError == nil
            view.opponentProne = false
            updateUnityArenaReadiness(view, hero: session.setup.hero, snap: u.latestHud)
            if enabledReadinessMask(view) != prevMask {
                view.peripheralInput.refreshReadiness()
            }
            return
        }
        view.inputEnabled = !session.paused && !session.isReplaying && session.loadError == nil
        view.opponentProne = session.setup.originalWeapons && session.game.fighters[session.opponentFighterIndex].knockdown > 0
        let index = session.localFighterIndex
        let fighter = session.localFighter
        guard let fight = session.game.weaponFight else {
            guard !requiresSourceArt else {
                view.inputEnabled = false
                if enabledReadinessMask(view) != prevMask { view.peripheralInput.refreshReadiness() }
                return
            }
            updateShadowArenaReadiness(view, index: index, fighter: fighter)
            if enabledReadinessMask(view) != prevMask {
                view.peripheralInput.refreshReadiness()
            }
            return
        }
        let profile = fight.profiles[index]
        for action in DuelSourceControlsView.Action.allCases {
            guard let command = DuelWeaponCommand(rawValue: action.rawValue) else { continue }
            if let state = fight.erlangState(index), command == .shadow || command == .ranged {
                if let ability = fight.erlangAbility(for: session.weaponControlPreview(command), index: index) {
                    let ready = fight.canUseErlang(ability, index: index)
                    let cooldown = state.cooldown(ability)
                    let description = ready ? (ability == .meditate ? "按住冥想，松开结束" : "可施放") :
                        cooldown > 0 ? "冷却中 \((cooldown + 59) / 60) 秒" :
                        state.cast != nil ? "施放中" : ability == .ascend ? "需要充满光能" : "暂不可施放"
                    view.setState(.init(enabled: true, ready: ready, description: description,
                                        accessibilityLabel: ability.title), for: action)
                } else {
                    view.setState(.init(enabled: true, ready: false, description: "配合方向施放金身技能",
                                        accessibilityLabel: "金身技能"), for: action)
                }
                continue
            }
            if let state = fight.triadState(index), command == .shadow || command == .ranged,
               let ability = fight.triadAbility(for: session.weaponControlPreview(command), index: index),
               let rule = state.rules.ability(ability) {
                let unlocked = state.rules.level >= ability.minimumLevel
                let cooldown = max(state.cooldownRemaining(ability),
                    ability.soul == nil ? 0 : state.sharedSoulCooldownRemainingTicks)
                let continuing = ability == .mistOnslaught && state.canContinueOnslaught
                let ready = continuing || fight.canUseTriad(ability, index: index)
                let description = continuing ? "按住远程键续接雾潮" : !unlocked ? "套装等级不足" : cooldown > 0 ? "冷却中 \((cooldown + 59) / 60) 秒" :
                    state.mist < rule.mistCost ? "雾气不足" : ability == .mistOnslaught && state.onslaughtCharges == 0 ? "需要暴击补充雾潮" :
                    ability == .mistBlade && !state.mistBladeUnlocked ? "暴击后解锁雾刃" :
                    ability == .cryingDance && state.notches < state.rules.souls.notchCost ? "刻痕不足" :
                    ready ? "可施放" : state.activeCast != nil ? "施放中" : "暂不可施放"
                view.setState(.init(enabled: unlocked, ready: ready, description: description,
                    accessibilityLabel: ability.title), for: action)
                continue
            }
            if let state = fight.panguState(index), command == .shadow || command == .ranged,
               let ability = fight.panguAbility(for: session.weaponControlPreview(command), index: index),
               let rule = state.rules.ability(ability) {
                let unlocked = state.rules.level >= ability.minimumLevel
                let cooldown = state.cooldownRemaining(ability)
                let ready = fight.canUsePangu(ability, index: index)
                let description = !unlocked ? "套装等级不足" : cooldown > 0 ? "冷却中 \((cooldown + 59) / 60) 秒" :
                    state.light < rule.lightCost ? "光能不足" : ability == .spear && state.rangedCharges == 0 ? "长矛充能中" :
                    state.activeCast != nil ? "施放中" : ready ? "可施放" : "暂不可施放"
                view.setState(.init(enabled: unlocked, ready: ready, description: description,
                                    accessibilityLabel: ability.title), for: action)
                continue
            }
            let equipped = fight.supports(command, index: index)
            let enough = command != .shadow || fighter.energy >= 100
            let cooldown = command == .shadow ? fight.shadowCooldownRemaining(index) : 0
            let label = action == .weapon ? profile.weaponTitle + "攻击" : nil
            // The last displayed reaction frame still owns the input even after the stun counter reaches zero.
            let recoveringFromHit = fighter.stun > 0 || fighter.weaponPose?.reaction == true
            let ready = fight.canUse(command, index: index) && fighter.attack == nil && !recoveringFromHit
            let readiness = !equipped ? (profile.clip(command: command) == nil ? "未装备" : "暂不可用") : cooldown > 0 ? "冷却中 \((cooldown + 59) / 60) 秒" : !enough ? "需要 100 能量（当前 \(fighter.energy)）" : recoveringFromHit ? "受击中" : fighter.attack != nil ? "收招中" : ready ? "可施放" : "暂不可施放"
            view.setState(.init(enabled: equipped, ready: ready,
                                description: readiness,
                                accessibilityLabel: label), for: action)
        }
        if enabledReadinessMask(view) != prevMask {
            view.peripheralInput.refreshReadiness()
        }
    }

    private func updateShadowArenaReadiness(_ view: DuelSourceControlsView, index: Int, fighter: DuelGame.Fighter) {
        let canAct = fighter.stun == 0 && fighter.knockdown == 0
        let free = canAct && fighter.attack == nil
        let canChainAttack = fighter.attack == nil || fighter.attack?.move == .jab || fighter.attack?.move == .cross
        let inWakeupWindow = fighter.knockdown > 0 && fighter.knockdown <= 24
        let dir = session.currentDirectionalInput
        let relDir = dir.x * fighter.facing
        let vert = dir.y
        let throwMode = session.contextualThrowMode

        // Dirty-gate UIKit button badge/progress/layer mutations so steady ticks skip
        // 4x CoreAnimation updates, while quantized cooldowns & exact second ticks still stay crisp.
        var sig: UInt64 = 14695981039346656037
        @inline(__always) func mix(_ v: Int) {
            sig ^= UInt64(bitPattern: Int64(v))
            sig &*= 1099511628211
        }
        @inline(__always) func mixBool(_ b: Bool) { mix(b ? 1 : 0) }
        switch fighter.hero {
        case .wuYong: mix(1)
        case .gale: mix(2)
        case .liu: mix(3)
        case .ember: mix(4)
        }
        mixBool(canAct)
        mixBool(free)
        mixBool(canChainAttack)
        mixBool(fighter.attack != nil)
        mixBool(inWakeupWindow)
        mix(relDir)
        mix(vert)
        mix(throwMode)
        mixBool(session.game.isPhase2UltimateCharged(side: index))
        if let shogun = session.game.shogunState(index) {
            mix(101)
            mix(shogun.heavyChargeTicks / 2)
            mixBool(shogun.isHeavyFullyCharged)
            mixBool(shogun.isCompanionAvailable && fighter.health > 0 && fighter.knockdown == 0)
            mixBool(shogun.companionPhase == .unconscious)
            mix((shogun.companionCooldown + 5) / 6)
            mix((shogun.companionCooldown + 59) / 60)
            mixBool(shogun.agonyRemainingTicks > 0)
            mixBool(shogun.isCataclysm)
            mixBool(shogun.isInShadow)
            mixBool(shogun.canUseShadowAbility)
            mix((shogun.shadowAbilityCooldown + 5) / 6)
            mix((shogun.shadowAbilityCooldown + 59) / 60)
            mix(shogun.shadowEnergy)
        } else if let emp = session.game.emperorState(index) {
            mix(102)
            mixBool(emp.isBeastForm)
            mixBool(emp.canCastRanged)
            mix((emp.rangedCooldown + 5) / 6)
            mix((emp.rangedCooldown + 59) / 60)
            mixBool(emp.canTransformToBeast)
            mixBool(emp.canCastBeastShadow)
            mix(emp.shadowEnergy)
        } else if let lk = session.game.legionKingState(index) {
            mix(103)
            mixBool(lk.canCastChain)
            mixBool(lk.chainActiveTicks > 0)
            mix((lk.chainCooldown + 5) / 6)
            mix((lk.chainCooldown + 59) / 60)
            mixBool(lk.canCastShadowAbility)
            mixBool(lk.isInDarkIncarnation)
            mix(lk.shadowEnergy)
        } else if let mk = session.game.monkeyKingState(index) {
            mix(104)
            mixBool(mk.isPerchedOnPillar)
            mixBool(mk.canEnterAscension)
            mix((mk.ascensionCooldown + 5) / 6)
            mix((mk.ascensionCooldown + 59) / 60)
            mixBool(mk.canCastHeavenlyPillar)
            mixBool(mk.hasHeavenlyAura)
            mix(mk.shadowEnergy)
        } else if let nonna = session.game.nonnaState(index) {
            mix(105)
            mixBool(nonna.owlPhase == .latched || nonna.owlPhase == .outbound)
            mixBool(nonna.canLaunchOwl)
            mix((nonna.owlCooldown + 5) / 6)
            mix((nonna.owlCooldown + 59) / 60)
            mixBool(nonna.isInFlameForm)
            mixBool(nonna.wolfActive)
            mixBool(nonna.canEnterFlameForm)
            mix(nonna.flamePower)
        } else if let inq = session.game.inquisitorState(index) {
            mix(106)
            mixBool(inq.canCastSalvation)
            mix((inq.rangedCooldown + 5) / 6)
            mix((inq.rangedCooldown + 59) / 60)
            mixBool(inq.isInFormOfLight)
            mixBool(inq.canEnterFormOfLight)
            mixBool(inq.canCastDeliverance)
            mix((inq.deliveranceCooldown + 59) / 60)
            mix(inq.lightPower)
        } else if let mid = session.game.midnightState(index) {
            mix(107)
            mixBool(mid.canCastKunai)
            mix((mid.rangedCooldown + 5) / 6)
            mix((mid.rangedCooldown + 59) / 60)
            mixBool(mid.canUseRemoval)
            mixBool(mid.canUseBlink)
            mix((mid.blinkCooldown + 59) / 60)
            mix(mid.shadowEnergy)
        } else {
            mix(108)
            mix(fighter.energy)
        }
        if sig == session.lastShadowControlsSig { return }
        session.lastShadowControlsSig = sig

        let weaponTitle: String
        let weaponBadge: String
        switch fighter.hero {
        case .wuYong: weaponTitle = "野太刀"; weaponBadge = "太刀"
        case .gale:
            let isLegion = session.game.legionKingState(index) != nil
            weaponTitle = isLegion ? "军团巨剑" : "十字大剑"
            weaponBadge = "巨剑"
        case .liu:
            if let emp = session.game.emperorState(index) {
                weaponTitle = emp.isBeastForm ? "暗影利爪" : "王朝刀锋"
                weaponBadge = emp.isBeastForm ? "利爪" : "拳刃"
            } else {
                weaponTitle = "双手巨斧"
                weaponBadge = "巨斧"
            }
        case .ember:
            let isMonkey = session.game.monkeyKingState(index) != nil
            weaponTitle = isMonkey ? "如意金箍棒" : "双短忍刀"
            weaponBadge = isMonkey ? "金箍" : "双刀"
        }
        let shadowIceCyan = UIColor(red: 0.34, green: 0.88, blue: 1.0, alpha: 1)
        let emperorViolet = UIColor(red: 0.72, green: 0.42, blue: 1.0, alpha: 1)
        let monkeyGold = UIColor(red: 1.0, green: 0.78, blue: 0.22, alpha: 1)
        let throwAmber = UIColor(red: 1.0, green: 0.56, blue: 0.16, alpha: 1)

        var weaponProgress: CGFloat = 1.0
        var weaponAccent: UIColor? = nil
        var weaponDynamicBadge = weaponBadge
        var weaponDesc = free ? "可出招" : fighter.attack != nil ? "连招中" : "受击中"
        if let shogun = session.game.shogunState(index), shogun.heavyChargeTicks > 0 {
            weaponProgress = min(1.0, CGFloat(shogun.heavyChargeTicks) / CGFloat(DuelShogunState.heavyFullChargeTicks))
            weaponAccent = shogun.isHeavyFullyCharged ? UIColor(red: 1.0, green: 0.36, blue: 0.24, alpha: 1) : monkeyGold
            weaponDynamicBadge = shogun.isHeavyFullyCharged ? "居合" : "蓄力"
            weaponDesc = shogun.isHeavyFullyCharged ? "满蓄力居合斩！" : "居合蓄力中..."
        } else if throwMode == 3 {
            weaponAccent = shadowIceCyan
            weaponDynamicBadge = "拆投"
            weaponDesc = "点击拆投挣脱！"
        } else if throwMode == 2 && relDir < 0 {
            weaponAccent = throwAmber
            weaponDynamicBadge = "背投"
            weaponDesc = "近身背投换边！"
        } else if throwMode == 1 && relDir > 0 {
            weaponAccent = throwAmber
            weaponDynamicBadge = "前投"
            weaponDesc = "近身过肩摔投！"
        }
        view.setState(.init(
            enabled: true,
            ready: throwMode == 3 || (canAct && canChainAttack),
            description: weaponDesc,
            accessibilityLabel: weaponTitle + "攻击",
            accentColor: weaponAccent,
            progress: weaponProgress,
            badgeText: weaponDynamicBadge
        ), for: .weapon)

        let kickLabel = inWakeupWindow ? "起身低扫反击" : (fighter.hero == .wuYong ? "踢击 / 前+踢无情突踢" : "八方向踢击")
        view.setState(.init(
            enabled: true,
            ready: free || inWakeupWindow,
            description: inWakeupWindow ? "倒地起身踢！" : (free ? "可出招" : fighter.attack != nil ? "收招中" : "受击中"),
            accessibilityLabel: kickLabel,
            accentColor: inWakeupWindow ? monkeyGold : nil,
            progress: 1.0,
            badgeText: inWakeupWindow ? "起身踢" : "踢技"
        ), for: .kick)

        // Ranged button: hero signature tactical ability on dedicated SF4 Arena cooldowns
        if let shogun = session.game.shogunState(index) {
            let ready = shogun.isCompanionAvailable && fighter.health > 0 && fighter.knockdown == 0
            let maxCd: CGFloat = session.game.ruleset == .shadowArena
                ? (shogun.agonyRemainingTicks > 0 ? 90.0 : 165.0)
                : CGFloat(shogun.agonyRemainingTicks > 0 ? DuelShogunState.companionAgonyCooldownTicks : DuelShogunState.companionCooldownTicks)
            let progress: CGFloat = shogun.companionPhase == .unconscious ? 0
                : (shogun.companionCooldown > 0 ? max(0, 1 - CGFloat(shogun.companionCooldown) / maxCd) : 1)
            let desc = shogun.companionPhase == .unconscious ? "死士昏迷" :
                shogun.companionCooldown > 0 ? "死士冷却 \((shogun.companionCooldown + 59) / 60)s" :
                ready ? "死士突袭就绪" : "死士行动中"
            let badge = shogun.companionPhase == .unconscious ? "昏迷" :
                shogun.companionCooldown > 0 ? "\((shogun.companionCooldown + 59) / 60)s" :
                ready ? "死士" : "突袭"
            view.setState(.init(enabled: true, ready: ready, description: desc,
                                accessibilityLabel: "死士突袭",
                                accentColor: ready ? shadowIceCyan : nil,
                                progress: progress,
                                badgeText: badge), for: .ranged)
        } else if let emp = session.game.emperorState(index) {
            let skillReady = emp.canCastRanged
            let maxCd = CGFloat(emp.isBeastForm ? 95 : DuelEmperorState.rangedCooldownTicks)
            let progress: CGFloat = emp.rangedCooldown > 0 ? max(0, 1 - CGFloat(emp.rangedCooldown) / maxCd) : 1
            let desc = emp.rangedCooldown > 0 ? "飞镖冷却 \((emp.rangedCooldown + 59) / 60)s" :
                skillReady ? (emp.isBeastForm ? "暗影毒刺就绪" : "暗影飞镖就绪") : "收招中"
            let badge = emp.rangedCooldown > 0 ? "\((emp.rangedCooldown + 59) / 60)s" : (emp.isBeastForm ? "毒刺" : "飞镖")
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: emp.isBeastForm ? "暗影毒刺" : "暗影飞镖",
                                accentColor: skillReady ? emperorViolet : nil,
                                progress: progress,
                                badgeText: badge), for: .ranged)
        } else if let lk = session.game.legionKingState(index) {
            let skillReady = lk.canCastChain
            let progress: CGFloat = lk.chainCooldown > 0 ? max(0, 1 - CGFloat(lk.chainCooldown) / CGFloat(DuelLegionKingState.chainCooldownTicks)) : 1
            let desc = lk.chainActiveTicks > 0 ? "锁链拉扯中！" :
                lk.chainCooldown > 0 ? "锁链冷却 \((lk.chainCooldown + 59) / 60)s" :
                skillReady ? "暗影锁链就绪" : "收招中"
            let badge = lk.chainCooldown > 0 ? "\((lk.chainCooldown + 59) / 60)s" : "锁链"
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: "暗影锁链",
                                accentColor: skillReady ? shadowIceCyan : nil,
                                progress: progress,
                                badgeText: badge), for: .ranged)
        } else if let mk = session.game.monkeyKingState(index) {
            let skillReady = mk.isPerchedOnPillar || mk.canEnterAscension
            let progress: CGFloat = mk.ascensionCooldown > 0 ? max(0, 1 - CGFloat(mk.ascensionCooldown) / CGFloat(DuelMonkeyKingState.ascensionCooldownTicks)) : 1
            let desc = mk.isPerchedOnPillar ? "攀棍高位！按武器/暗影下砸" :
                mk.ascensionCooldown > 0 ? "攀棍冷却 \((mk.ascensionCooldown + 59) / 60)s" :
                skillReady ? "腾云攀棍就绪" : "收招中"
            let badge = mk.isPerchedOnPillar ? "凌空" : (mk.ascensionCooldown > 0 ? "\((mk.ascensionCooldown + 59) / 60)s" : "攀棍")
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: mk.isPerchedOnPillar ? "腾云前冲" : "腾云攀棍",
                                accentColor: skillReady ? monkeyGold : nil,
                                progress: progress,
                                badgeText: badge), for: .ranged)
        } else if let nonna = session.game.nonnaState(index) {
            let recalling = nonna.owlPhase == .latched || nonna.owlPhase == .outbound
            let skillReady = recalling || nonna.canLaunchOwl
            let progress: CGFloat = nonna.owlCooldown > 0 ? max(0, 1 - CGFloat(nonna.owlCooldown) / CGFloat(DuelNonnaState.owlCooldownTicks)) : 1
            let desc = recalling ? "再次点击召回定身！" :
                nonna.owlCooldown > 0 ? "灵枭冷却 \((nonna.owlCooldown + 59) / 60)s" :
                skillReady ? "灵枭扑击就绪" : "灵枭飞行中"
            let badge = recalling ? "召回" : (nonna.owlCooldown > 0 ? "\((nonna.owlCooldown + 59) / 60)s" : "灵枭")
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: recalling ? "召回灵枭" : "灵枭扑击",
                                accentColor: skillReady ? UIColor.systemOrange : nil,
                                progress: progress,
                                badgeText: badge), for: .ranged)
        } else if let inq = session.game.inquisitorState(index) {
            let skillReady = inq.canCastSalvation
            let progress: CGFloat = inq.rangedCooldown > 0 ? max(0, 1 - CGFloat(inq.rangedCooldown) / CGFloat(DuelInquisitorState.rangedCooldownTicks)) : 1
            let desc = inq.rangedCooldown > 0 ? "圣光冷却 \((inq.rangedCooldown + 59) / 60)s" :
                skillReady ? "救赎圣光就绪" : "收招中"
            view.setState(.init(enabled: true, ready: skillReady,
                                description: desc,
                                accessibilityLabel: "救赎圣光柱",
                                accentColor: skillReady ? UIColor.systemYellow : nil,
                                progress: progress,
                                badgeText: inq.rangedCooldown > 0 ? "\((inq.rangedCooldown + 59) / 60)s" : "圣光"), for: .ranged)
        } else if let mid = session.game.midnightState(index) {
            let skillReady = mid.canCastKunai
            let progress: CGFloat = mid.rangedCooldown > 0 ? max(0, 1 - CGFloat(mid.rangedCooldown) / CGFloat(DuelMidnightState.rangedCooldownTicks)) : 1
            let desc = mid.rangedCooldown > 0 ? "苦无冷却 \((mid.rangedCooldown + 59) / 60)s" :
                skillReady ? "暗影苦无就绪" : "收招中"
            view.setState(.init(enabled: true, ready: skillReady,
                                description: desc,
                                accessibilityLabel: "暗影苦无",
                                accentColor: skillReady ? shadowIceCyan : nil,
                                progress: progress,
                                badgeText: mid.rangedCooldown > 0 ? "\((mid.rangedCooldown + 59) / 60)s" : "苦无"), for: .ranged)
        }

        let ultCharged = session.game.isPhase2UltimateCharged(side: index)
        let neutralShadowIntent = (relDir == 0 && vert >= 0)

        // Shadow button: pure primary resource + in-place Phase-2 Ultimate transformation right under the right thumb!
        if let shogun = session.game.shogunState(index) {
            let skillReady = shogun.canUseShadowAbility
            let progress: CGFloat = shogun.isCataclysm ? 1.0
                : (shogun.shadowAbilityCooldown > 0
                    ? max(0, 1 - CGFloat(shogun.shadowAbilityCooldown) / CGFloat(DuelShogunState.shadowAbilityCooldownTicks))
                    : min(1.0, CGFloat(shogun.shadowEnergy) / CGFloat(DuelShogunState.shadowFormThreshold)))
            let desc = ultCharged ? "二段奥义 · 瞬狱杀就绪！点击直放" :
                shogun.shadowAbilityCooldown > 0 ? "暗影冷却 \((shogun.shadowAbilityCooldown + 59) / 60)s" :
                shogun.isInShadow ? "前报复 / 后暴政" : "暗影 \(shogun.shadowEnergy)/100"
            let dirBadge = relDir < 0 ? "暴政" : (relDir > 0 ? "报复" : (ultCharged ? "瞬狱杀" : "暗影技"))
            let badge = (ultCharged && neutralShadowIntent) ? "瞬狱杀" :
                shogun.shadowAbilityCooldown > 0 ? "\((shogun.shadowAbilityCooldown + 59) / 60)s" :
                shogun.isInShadow ? dirBadge : "\(min(99, shogun.shadowEnergy))%"
            let ultColor = UIColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 1.0)
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: ultCharged ? "瞬狱杀二段奥义" : "幕府暗影技",
                                accentColor: ultCharged ? ultColor : (shogun.isCataclysm ? UIColor.systemRed : (skillReady ? shadowIceCyan : nil)),
                                progress: progress,
                                badgeText: badge,
                                ultimateReady: ultCharged,
                                ultimateAccent: ultCharged ? ultColor : nil), for: .shadow)
        } else if let emp = session.game.emperorState(index) {
            let skillReady = emp.canTransformToBeast || emp.canCastBeastShadow
            let progress = min(1.0, CGFloat(emp.shadowEnergy) / CGFloat(DuelEmperorState.maxShadowEnergy))
            let desc = ultCharged
                ? "二段奥义 · 虚空噬灭就绪！点击直放"
                : (emp.isBeastForm
                    ? (emp.canCastBeastShadow ? "前裂爪 / 中虚空噬灭！" : "暗影兽 · 能量 \(emp.shadowEnergy)/100")
                    : (emp.canTransformToBeast ? "满能化形暗影兽！" : "暗影 \(emp.shadowEnergy)/100"))
            let beastDirBadge = (ultCharged && neutralShadowIntent) ? "虚空灭" : (relDir > 0 ? "裂爪" : "跃爆")
            let badge = skillReady ? (emp.isBeastForm ? beastDirBadge : "化兽") : "\(emp.shadowEnergy)%"
            let ultColor = UIColor(red: 0.82, green: 0.34, blue: 1.0, alpha: 1.0)
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: ultCharged ? "虚空噬灭二段奥义" : (emp.isBeastForm ? (relDir > 0 ? "暗影裂爪" : "暗影跃爆") : "化形暗影兽"),
                                accentColor: ultCharged ? ultColor : (skillReady ? emperorViolet : (emp.isBeastForm ? shadowIceCyan : nil)),
                                progress: progress,
                                badgeText: badge,
                                ultimateReady: ultCharged,
                                ultimateAccent: ultCharged ? ultColor : nil), for: .shadow)
        } else if let lk = session.game.legionKingState(index) {
            let skillReady = lk.canCastShadowAbility
            let progress = min(1.0, CGFloat(lk.shadowEnergy) / CGFloat(DuelLegionKingState.maxShadowEnergy))
            let desc = ultCharged ? "二段奥义 · 军团裁决就绪！点击直放" :
                lk.isInDarkIncarnation ? "暗黑化身 · 暗影 \(lk.shadowEnergy)/100" :
                "暗影 \(lk.shadowEnergy)/100"
            let legionDirBadge = (ultCharged && neutralShadowIntent) ? "裁决斩" : (vert < 0 ? "裂地" : "祈祷")
            let badge = skillReady ? legionDirBadge : "\(lk.shadowEnergy)%"
            let ultColor = UIColor(red: 0.24, green: 0.92, blue: 1.0, alpha: 1.0)
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: ultCharged ? "军团裁决二段奥义" : "军团暗影技",
                                accentColor: ultCharged ? ultColor : (skillReady ? shadowIceCyan : (lk.isInDarkIncarnation ? emperorViolet : nil)),
                                progress: progress,
                                badgeText: badge,
                                ultimateReady: ultCharged,
                                ultimateAccent: ultCharged ? ultColor : nil), for: .shadow)
        } else if let mk = session.game.monkeyKingState(index) {
            let skillReady = mk.canCastHeavenlyPillar
            let progress: CGFloat = mk.isPerchedOnPillar ? 1.0 : min(1.0, CGFloat(mk.shadowEnergy) / CGFloat(DuelMonkeyKingState.maxShadowEnergy))
            let desc = mk.isPerchedOnPillar ? "棍顶天柱破防砸！" :
                ultCharged ? "二段奥义 · 擎天金箍就绪！点击直放" :
                mk.hasHeavenlyAura ? "斗战神威 · 暗影 \(mk.shadowEnergy)/100" :
                "暗影 \(mk.shadowEnergy)/100"
            let badge = mk.isPerchedOnPillar ? "神柱" : (ultCharged ? "擎天棍" : (skillReady ? "神柱" : "\(mk.shadowEnergy)%"))
            let ultColor = UIColor(red: 1.0, green: 0.84, blue: 0.22, alpha: 1.0)
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: ultCharged ? "擎天金箍二段奥义" : "天柱破防砸",
                                accentColor: ultCharged ? ultColor : (skillReady ? monkeyGold : nil),
                                progress: progress,
                                badgeText: badge,
                                ultimateReady: ultCharged,
                                ultimateAccent: ultCharged ? ultColor : nil), for: .shadow)
        } else if let inq = session.game.inquisitorState(index) {
            let skillReady = inq.isInFormOfLight || inq.canEnterFormOfLight || inq.canCastDeliverance
            let progress = min(1.0, CGFloat(inq.lightPower) / CGFloat(DuelInquisitorState.maxLightPower))
            let desc = inq.isInFormOfLight ? "高塔教条旋斩！" :
                inq.canEnterFormOfLight ? "开启圣光形态！" :
                inq.canCastDeliverance ? "圣裁破防 · 圣光 \(inq.lightPower)/100" :
                "圣裁冷却 \((inq.deliveranceCooldown + 59) / 60)s · 圣光 \(inq.lightPower)/100"
            let badge = inq.isInFormOfLight ? "旋斩" : (inq.canEnterFormOfLight ? "圣光" : (inq.canCastDeliverance ? "圣裁" : "\(inq.lightPower)%"))
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: inq.isInFormOfLight ? "高塔教条" : inq.canEnterFormOfLight ? "圣光形态" : "圣裁破防斩",
                                accentColor: (inq.isInFormOfLight || inq.canEnterFormOfLight) ? UIColor.systemYellow : (skillReady ? UIColor.systemOrange : nil),
                                progress: progress,
                                badgeText: badge), for: .shadow)
        } else if let nonna = session.game.nonnaState(index) {
            let canSummonWolf = nonna.isInFlameForm && !nonna.wolfActive
            let skillReady = nonna.canEnterFlameForm || canSummonWolf
            let progress = min(1.0, CGFloat(nonna.flamePower) / 30.0)
            let desc = canSummonWolf ? "烈焰召狼！" :
                nonna.isInFlameForm ? "烈焰破防真身！" :
                nonna.canEnterFlameForm ? "烈焰形态就绪 (\(nonna.flamePower))!" :
                "怒火 \(nonna.flamePower)/30"
            let badge = canSummonWolf ? "召狼" : (nonna.isInFlameForm ? "炎形态" : (nonna.canEnterFlameForm ? "燃炎" : "\(nonna.flamePower)"))
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: canSummonWolf ? "召唤花焰灵狼" : "烈焰形态",
                                accentColor: (nonna.isInFlameForm || nonna.canEnterFlameForm) ? UIColor.systemOrange : nil,
                                progress: progress,
                                badgeText: badge), for: .shadow)
        } else if let mid = session.game.midnightState(index) {
            let skillReady = mid.canUseRemoval || mid.canUseBlink
            let progress = min(1.0, CGFloat(mid.shadowEnergy) / CGFloat(DuelMidnightState.maxShadowEnergy))
            let desc = mid.canUseRemoval ? "前抹除 / 后瞬闪" :
                mid.canUseBlink ? "后+暗影 瞬闪防反" :
                mid.blinkCooldown > 0 ? "瞬闪冷却 \((mid.blinkCooldown + 59) / 60)s · 影能 \(mid.shadowEnergy)/100" :
                "影能 \(mid.shadowEnergy)/50"
            let badge = mid.canUseRemoval ? "抹除" : (mid.canUseBlink ? "瞬闪" : "\(mid.shadowEnergy)%")
            view.setState(.init(enabled: true, ready: skillReady, description: desc,
                                accessibilityLabel: mid.canUseRemoval ? "暗影抹除 / 瞬闪" : "瞬闪防反",
                                accentColor: skillReady ? shadowIceCyan : nil,
                                progress: progress,
                                badgeText: badge), for: .shadow)
        } else {
            let progress = min(1.0, CGFloat(fighter.energy) / 100.0)
            view.setState(.init(enabled: true, ready: fighter.energy == 100,
                                description: "能量 \(fighter.energy)/100",
                                accessibilityLabel: "暗影能力", accentColor: fighter.energy == 100 ? shadowIceCyan : nil,
                                progress: progress,
                                badgeText: fighter.energy == 100 ? "大招" : "\(fighter.energy)%"), for: .shadow)
        }
    }

    private func updateUnityArenaReadiness(_ view: DuelSourceControlsView, hero: DuelGame.Hero, snap: DuelUnityHudSnapshot?) {
        let courtRules = snap?.courtRules ?? session.setup.usesCourtRules
        view.courtShadowAssist = courtRules
        let catchState = DuelCourtCatchState(snap)
        let replyTicks = courtRules ? min(24, max(0, snap?.replyP1 ?? 0)) : 0
        let finisher = courtRules && (snap?.p2PostureBroken ?? false)
        let energy = snap?.p1Energy ?? 0
        let ultReady = snap?.p1UltReady ?? false
        let rangedCdPct = snap?.p1RangedCd ?? 0
        let rangedCdTenths = snap?.p1RangedCdSecTenths ?? 0
        let shadowActive = snap?.p1ShadowActive ?? false
        let beastForm = snap?.p1BeastForm ?? false
        let iaidoPct = snap?.p1IaidoPct ?? 0
        let perchPct = snap?.p1PerchPct ?? 0
        let wakeupReady = snap?.p1WakeupReady ?? false
        let matchOver = (snap?.matchOver ?? false) || (DuelUnityRuntime.shared.lastMatchWinnerIndex != nil)
        let throwMode = snap?.p1ThrowMode ?? 0
        let stick = session.combinedStickDirection
        let shadowReady = energy >= 50 && !matchOver
        let stickDirHint = (shadowReady && !ultReady) ? (stick.y < 0 ? 1 : (stick.x != 0 ? 2 : 0)) : 0

        var sig: UInt64 = 14695981039346656037
        @inline(__always) func mix(_ v: Int) {
            sig ^= UInt64(bitPattern: Int64(v))
            sig &*= 1099511628211
        }
        mix(courtRules ? 1 : 0)
        mix(catchState.active ? 1 : 0)
        mix(catchState.recovering ? 1 : 0)
        mix(replyTicks)
        mix(finisher ? 1 : 0)
        mix(snap?.p2PerilousKind ?? 0)
        mix(snap?.p2PerilousSeq ?? 0)
        mix(catchState.tenths)
        mix(1001) // Distinguish Unity mode from SceneKit mode
        switch hero {
        case .wuYong: mix(1)
        case .gale: mix(2)
        case .ember: mix(3)
        case .liu: mix(4)
        }
        mix(energy)
        mix(ultReady ? 1 : 0)
        let quantTenths: Int = rangedCdTenths >= 10 ? ((rangedCdTenths + 9) / 10) * 10 : rangedCdTenths
        mix(rangedCdPct / 10) // Quantize cooldown ring smoothly (~10 steps)
        mix(rangedCdPct == 0 ? 1 : 0)
        mix(quantTenths)
        mix(shadowActive ? 1 : 0)
        mix(beastForm ? 1 : 0)
        mix(iaidoPct / 5)
        mix(iaidoPct > 0 ? 1 : 0)
        mix(iaidoPct >= 100 ? 1 : 0)
        mix(perchPct / 8)
        mix(perchPct > 0 ? 1 : 0)
        mix(wakeupReady ? 1 : 0)
        mix(matchOver ? 1 : 0)
        mix(throwMode)
        mix(stickDirHint)
        if sig == session.lastShadowControlsSig { return }
        session.lastShadowControlsSig = sig

        let shadowIceCyan = UIColor(red: 0.34, green: 0.88, blue: 1.0, alpha: 1)
        let legionCrimsonGold = UIColor(red: 0.96, green: 0.36, blue: 0.22, alpha: 1)
        let emperorViolet = UIColor(red: 0.78, green: 0.38, blue: 1.0, alpha: 1)
        let monkeyGold = UIColor(red: 1.0, green: 0.80, blue: 0.22, alpha: 1)
        let throwAmber = UIColor(red: 1.0, green: 0.56, blue: 0.16, alpha: 1)
        let iaidoGold = UIColor(red: 1.0, green: 0.84, blue: 0.24, alpha: 1)

        let weaponTitle: String
        let weaponBadge: String
        let rangedTitle: String
        let rangedBadge: String
        let rangedAccent: UIColor
        let ultTitle: String
        let ultBadge: String
        let ultColor: UIColor

        switch hero {
        case .wuYong:
            weaponTitle = "野太刀"; weaponBadge = "太刀"
            rangedTitle = "死士突袭"; rangedBadge = "死士"; rangedAccent = shadowIceCyan
            ultTitle = "瞬狱杀二段奥义"; ultBadge = "瞬狱杀"; ultColor = UIColor(red: 0.24, green: 0.90, blue: 1.0, alpha: 1.0)
        case .gale:
            weaponTitle = "军团巨剑"; weaponBadge = "巨剑"
            rangedTitle = "熔金锁链"; rangedBadge = "锁链"; rangedAccent = legionCrimsonGold
            ultTitle = "军团裁决二段奥义"; ultBadge = "裁决斩"; ultColor = UIColor(red: 1.0, green: 0.42, blue: 0.20, alpha: 1.0)
        case .ember:
            weaponTitle = "如意金箍棒"; weaponBadge = "金箍"
            rangedTitle = "腾云攀棍"; rangedBadge = "攀棍"; rangedAccent = monkeyGold
            ultTitle = "擎天金箍二段奥义"; ultBadge = "擎天棍"; ultColor = monkeyGold
        case .liu:
            weaponTitle = beastForm ? "暗影利爪" : "王朝拳刃"
            weaponBadge = beastForm ? "利爪" : "拳刃"
            rangedTitle = beastForm ? "暗影毒刺" : "暗影飞镖"
            rangedBadge = beastForm ? "毒刺" : "飞镖"
            rangedAccent = emperorViolet
            ultTitle = "虚空噬灭二段奥义"; ultBadge = "虚空灭"; ultColor = emperorViolet
        }

        var dynamicWeaponBadge = weaponBadge
        var dynamicWeaponDesc = "轻点连斩 / 中立长按重斩"
        var dynamicWeaponAccent: UIColor? = (shadowActive || beastForm) ? ultColor : nil
        var dynamicWeaponProgress: CGFloat = 1.0
        if !matchOver {
            if finisher {
                dynamicWeaponBadge = "忍杀"
                dynamicWeaponDesc = "敌方崩架！靠近按武器发动「忍杀」处决"
                dynamicWeaponAccent = legionCrimsonGold
            } else if replyTicks > 0 {
                let art = DuelCourtArt.route(hero)
                dynamicWeaponBadge = "反斩"
                dynamicWeaponDesc = "弹刀成功，按武器追击。\(art.name) · \(art.effect)"
                dynamicWeaponAccent = shadowIceCyan
                dynamicWeaponProgress = CGFloat(replyTicks) / 24
            } else if iaidoPct > 0 {
                dynamicWeaponBadge = iaidoPct >= 100 ? "居合满" : "居合"
                dynamicWeaponDesc = iaidoPct >= 100 ? "松手释放居合破防暴击斩！" : "居合蓄力 \(iaidoPct)%"
                dynamicWeaponAccent = iaidoPct >= 100 ? iaidoGold : throwAmber
                dynamicWeaponProgress = max(0.08, min(1.0, CGFloat(iaidoPct) / 100.0))
            } else if hero == .ember && perchPct > 0 {
                dynamicWeaponBadge = "凌空砸"
                dynamicWeaponDesc = "点击凌空下砸 / 后+攻回马金箍！"
                dynamicWeaponAccent = monkeyGold
            } else if throwMode == 3 {
                dynamicWeaponBadge = "拆投"
                dynamicWeaponDesc = "点击拆投挣脱！"
                dynamicWeaponAccent = shadowIceCyan
            } else if throwMode == 2 {
                dynamicWeaponBadge = "背投"
                dynamicWeaponDesc = "后+攻击 过肩背投换边！"
                dynamicWeaponAccent = throwAmber
            } else if throwMode == 1 {
                dynamicWeaponBadge = "前投"
                dynamicWeaponDesc = "前+攻击 近身过肩摔投！"
                dynamicWeaponAccent = throwAmber
            }
        }

        view.setState(.init(
            enabled: !matchOver,
            ready: !matchOver,
            description: dynamicWeaponDesc,
            accessibilityLabel: weaponTitle + "攻击",
            accentColor: dynamicWeaponAccent,
            progress: dynamicWeaponProgress,
            badgeText: dynamicWeaponBadge
        ), for: .weapon)

        let p2Perilous = courtRules ? (snap?.p2PerilousKind ?? 0) : 0
        let stompCue = !matchOver && p2Perilous == 2
        let kickWakeupActive = wakeupReady && !matchOver
        view.setState(.init(
            enabled: !matchOver,
            ready: !matchOver,
            description: stompCue ? "危·下扫！起跳按踢踏首破势" : (kickWakeupActive ? "倒地受身反击踢就绪！" : "八方向踢击 / 破防突踢"),
            accessibilityLabel: stompCue ? "踏首破势" : (kickWakeupActive ? "起身反击踢" : "八方向踢击"),
            accentColor: stompCue ? iaidoGold : (kickWakeupActive ? monkeyGold : nil),
            progress: 1.0,
            badgeText: stompCue ? "踩头!" : (kickWakeupActive ? "起身踢" : "踢技")
        ), for: .kick)

        if courtRules {
            let mikiriCue = !matchOver && p2Perilous == 1
            // Step / Mikiri Counter slot (zero cooldown).
            view.setState(.init(
                enabled: !matchOver,
                ready: !matchOver,
                description: mikiriCue ? "危·突刺！前+垫步发动看破踩刀" : "轻按前冲垫步 / 迎击突刺看破",
                accessibilityLabel: mikiriCue ? "看破踩刀" : "垫步看破",
                accentColor: matchOver ? nil : iaidoGold,
                progress: 1,
                badgeText: mikiriCue ? "看破!" : "垫步"
            ), for: .ranged)

            let mortalReady = !matchOver && energy >= 50
            let artCd = catchState.cooldown
            let artReady = !matchOver && (mortalReady || artCd == 0)
            let artProgress: CGFloat = mortalReady ? 1.0 : (1.0 - CGFloat(min(28, artCd)) / 28.0)
            view.setState(.init(
                enabled: !matchOver,
                ready: artReady,
                description: mortalReady ? "中性:一文字 / 前或下+影:不死斩" : "流派战技 · 一文字（回势重劈）",
                accessibilityLabel: mortalReady ? "不死斩" : "一文字",
                accentColor: mortalReady ? legionCrimsonGold : (artReady ? shadowIceCyan : nil),
                progress: artProgress,
                badgeText: mortalReady ? "不死斩" : "一文字",
                ultimateReady: mortalReady,
                ultimateAccent: mortalReady ? legionCrimsonGold : nil
            ), for: .shadow)
            return
        }

        let monkeyPerched = (hero == .ember && perchPct > 0 && !matchOver)
        let rangedReady = (rangedCdPct == 0 && !matchOver) || monkeyPerched
        let rangedProgress: CGFloat = monkeyPerched
            ? max(0.06, min(1.0, CGFloat(perchPct) / 100.0))
            : max(0.0, min(1.0, 1.0 - CGFloat(rangedCdPct) / 100.0))
        let rangedCdLabel: String
        if rangedCdTenths > 0 {
            if rangedCdTenths < 10 {
                rangedCdLabel = String(format: "%.1fs", Double(rangedCdTenths) / 10.0)
            } else {
                rangedCdLabel = "\((rangedCdTenths + 9) / 10)s"
            }
        } else {
            let fallbackSec = max(1, Int(ceil(Double(rangedCdPct) * 3.0 / 100.0)))
            rangedCdLabel = "\(fallbackSec)s"
        }
        view.setState(.init(
            enabled: !matchOver,
            ready: rangedReady,
            description: monkeyPerched
                ? "腾云攀棍中 · 攻击下砸或向下落回"
                : (rangedReady ? "\(rangedTitle)就绪" : "\(rangedTitle)冷却 \(rangedCdLabel)"),
            accessibilityLabel: monkeyPerched ? "凌空攀棍" : rangedTitle,
            accentColor: rangedReady ? rangedAccent : nil,
            progress: rangedProgress,
            badgeText: monkeyPerched ? "凌空" : (rangedReady ? rangedBadge : rangedCdLabel)
        ), for: .ranged)

        let shadowProgress = max(0.0, min(1.0, CGFloat(energy) / 100.0))
        let shadowBadge: String
        let shadowDesc: String
        let shadowA11y: String
        if ultReady {
            shadowBadge = ultBadge
            shadowDesc = "二段奥义 · \(ultBadge)就绪！点击直放"
            shadowA11y = ultTitle
        } else if shadowReady {
            switch hero {
            case .wuYong:
                if stick.y < 0 {
                    shadowBadge = "霸道"; shadowDesc = "幕府霸道 · 暗影拉扯震慑 (\(energy)%)"; shadowA11y = "幕府霸道"
                } else {
                    shadowBadge = "恶鬼"; shadowDesc = "恶鬼贯穿 · 扎穿抛摔吸血 (\(energy)%)"; shadowA11y = "恶鬼贯穿"
                }
            case .gale:
                if stick.y < 0 {
                    shadowBadge = "裂地"; shadowDesc = "军团裂地 · 倒地追击震爆 (\(energy)%)"; shadowA11y = "军团裂地"
                } else {
                    shadowBadge = "哀歌"; shadowDesc = "圣骑冲锋 · 破防重剑斩 (\(energy)%)"; shadowA11y = "圣骑冲锋"
                }
            case .ember:
                shadowBadge = "天柱"; shadowDesc = "天柱降临 · 斗战金箍强化 (\(energy)%)"; shadowA11y = "天柱降临"
            case .liu:
                if !beastForm {
                    shadowBadge = "化兽"; shadowDesc = "化形暗影兽觉醒就绪！"; shadowA11y = "化形暗影兽"
                } else if stick.y < 0 {
                    shadowBadge = "震爆"; shadowDesc = "虚空扑杀 · 裂地震爆 (\(energy)%)"; shadowA11y = "虚空扑杀"
                } else {
                    shadowBadge = "裂爪"; shadowDesc = "裂空魔爪 · 突进利爪吸血 (\(energy)%)"; shadowA11y = "裂空魔爪"
                }
            }
        } else {
            shadowBadge = "\(energy)%"
            shadowDesc = "暗影能量 \(energy)/100"
            shadowA11y = "暗影能量"
        }

        view.setState(.init(
            enabled: !matchOver,
            ready: shadowReady || ultReady,
            description: shadowDesc,
            accessibilityLabel: shadowA11y,
            accentColor: ultReady ? ultColor : (shadowReady ? rangedAccent : ((shadowActive || beastForm) ? ultColor : nil)),
            progress: shadowProgress,
            badgeText: shadowBadge,
            ultimateReady: ultReady && !matchOver,
            ultimateAccent: ultReady ? ultColor : nil
        ), for: .shadow)
    }
}

struct DuelNetworkControls: UIViewRepresentable {
    let preparation: DuelNetworkMatchPreparation
    func makeUIView(context: Context) -> DuelNetworkControlsView {
        #if DEBUG
        if preparation.permitsFixture {
            return DuelNetworkControlsView(testing: preparation, controls: DuelSourceControlsView(images: [:]),
                                           acceptsFixtureArt: true, deferReadinessUpdates: true)
        }
        #endif
        return DuelNetworkControlsView(preparation: preparation, deferReadinessUpdates: true)
    }
    func updateUIView(_ view: DuelNetworkControlsView, context: Context) { view.scheduleReadinessRefresh() }
    static func dismantleUIView(_ view: DuelNetworkControlsView, coordinator: ()) { view.detach() }
}

/// Layout/mount observation belongs to this native container, not a timer or a
/// SwiftUI onAppear. Source controls remain physically disabled until start.
@MainActor
final class DuelNetworkControlsView: UIView {
    let ownerID: UUID
    let controls: DuelSourceControlsView
    private let session: DuelSession
    private weak var preparation: DuelNetworkMatchPreparation?
    private var wasMounted = false
    private var ended = false
    private var acceptsFixtureArt = false
    private let deferReadinessUpdates: Bool

    init(preparation: DuelNetworkMatchPreparation, deferReadinessUpdates: Bool = false) {
        self.deferReadinessUpdates = deferReadinessUpdates
        let state = preparation.session
        ownerID = preparation.id; session = state; self.preparation = preparation
        if state.usesVerifiedPreparedResources {
            // Never load again on a missing/claimed/released full-path owner.
            // Empty art is a fail-closed placeholder, not a production fallback.
            if let prepared = state.preparedResources, prepared.canClaimControls,
               let verifiedControls = prepared.controls {
                controls = verifiedControls
            } else { controls = DuelSourceControlsView(images: [:]) }
        } else {
            controls = DuelSourceControlsView(assetDirectory: state.weaponAssets?.directory)
        }
        super.init(frame: .zero)
        configure(preparation)
    }
    #if DEBUG
    init(testing preparation: DuelNetworkMatchPreparation, controls: DuelSourceControlsView,
         acceptsFixtureArt: Bool = false, deferReadinessUpdates: Bool = false) {
        self.deferReadinessUpdates = deferReadinessUpdates
        ownerID = preparation.id; session = preparation.session; self.preparation = preparation
        self.controls = controls
        self.acceptsFixtureArt = acceptsFixtureArt && preparation.permitsFixture
        super.init(frame: .zero)
        configure(preparation)
    }
    #endif
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    private func configure(_ owner: DuelNetworkMatchPreparation) {
        guard owner.attach(self) else { shutdown(); return }
        isOpaque = false; backgroundColor = .clear
        addSubview(controls)
        DuelWeaponControls(session: session).bind(controls)
        updateReadinessAtViewBoundary()
    }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard !ended else { return }
        if window == nil, wasMounted { detach(); return }
        if window != nil { wasMounted = true }
        updateReadinessAtViewBoundary()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        guard !ended else { return }
        controls.frame = bounds
        controls.setNeedsLayout(); controls.layoutIfNeeded()
        updateReadinessAtViewBoundary()
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        !ended && controls.point(inside: convert(point, to: controls), with: event)
    }
    private func updateReadinessAtViewBoundary() {
        if deferReadinessUpdates { scheduleReadinessRefresh() }
        else { refreshReadiness() }
    }
    private var readinessQueued = false
    func scheduleReadinessRefresh() {
        guard !ended, !readinessQueued else { return }
        readinessQueued = true
        let expectedOwner = ownerID
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.readinessQueued = false
            guard !self.ended, self.ownerID == expectedOwner,
                  self.preparation?.id == expectedOwner else { return }
            self.refreshReadiness()
        }
    }
    #if DEBUG
    var preparationPhaseDescription: String {
        "window=\(window != nil), childWindow=\(controls.window != nil), layout=\(usableLayout), " +
        "ready=\(currentPreparationReady), art=\(controls.sourceArtAvailable), queued=\(readinessQueued)"
    }
    #endif
    func refreshReadiness() {
        guard !ended else { return }
        DuelWeaponControls(session: session).updateReadiness(controls)
        guard let preparation else { return }
        guard controls.sourceArtAvailable || acceptsFixtureArt else {
            preparation.controlsDidFail(self); return
        }
        guard currentPreparationReady else { return }
        preparation.controlsDidPrepare(self)
    }
    var hasVerifiedResourceIdentity: Bool {
        !ended && !acceptsFixtureArt && session.hasLiveVerifiedResources &&
            controls === session.preparedResources?.controls && controls.superview === self
    }
    var currentPreparationReady: Bool {
        !ended && window != nil && controls.window != nil && controls.superview === self && usableLayout &&
            (controls.sourceArtAvailable || acceptsFixtureArt) &&
            controls.onDirection != nil && controls.onAction != nil && controls.onGuard != nil &&
            controls.onActionCancelled != nil && controls.onInputCancelled != nil &&
            session.inputReset != nil && session.awaitingNetworkPreparation
    }
    private var usableLayout: Bool {
        let layout = controls.layoutSnapshot
        guard bounds.width.isFinite, bounds.height.isFinite, layout.scale.isFinite,
              layout.scale > 0, layout.joystick.width >= 44, layout.joystick.height >= 44,
              bounds.insetBy(dx: -0.5, dy: -0.5).contains(layout.joystick) else { return false }
        return DuelSourceControlsView.Action.allCases.allSatisfy { action in
            guard let frame = layout.actions[action], let touch = layout.actionTouch[action] else { return false }
            return frame.width >= 44 && frame.height >= 44 &&
                bounds.insetBy(dx: -0.5, dy: -0.5).contains(frame) &&
                touch.width >= 44 && touch.height >= 44
        }
    }
    func detach() {
        guard !ended else { return }
        preparation?.controlsDidFail(self, detached: true)
        shutdown()
    }
    func shutdown() {
        guard !ended else { return }
        ended = true; preparation = nil
        controls.cancelAll(notify: false); controls.inputEnabled = false
        controls.onDirection = nil; controls.onAction = nil; controls.onGuard = nil
        controls.onActionCancelled = nil; controls.onInputCancelled = nil
        controls.removeFromSuperview()
    }
}

struct DuelControls: UIViewRepresentable {
    @ObservedObject var session: DuelSession
    let ultimateReady: Bool
    func makeUIView(context: Context) -> DuelInputView { DuelInputView(session: session) }
    func updateUIView(_ uiView: DuelInputView, context: Context) { uiView.updateReadiness(ready: ultimateReady) }
    static func dismantleUIView(_ uiView: DuelInputView, coordinator: ()) { uiView.cancelAll() }
}

/// Each touch owns its original button; dragging away or cancellation releases it.
/// Independent fingers can hold a direction while another presses attack or guard.
@MainActor
final class DuelInputView: UIView {
    private weak var session: DuelSession?
    private var active: [ObjectIdentifier: String] = [:]
    private var buttons: [(String, UIButton)] = []
    init(session: DuelSession) {
        self.session = session; super.init(frame: .zero); isMultipleTouchEnabled = true
        var controls = [("left", "◀"), ("right", "▶"), ("guard", "防御"), ("jump", "跳跃"),
                        ("light", "普攻"), ("heavy", "重击"), ("skill1", session.localFighter.hero.skill1Name),
                        ("skill2", session.localFighter.hero.skill2Name)]
        let idx = session.localFighterIndex
        switch session.localFighter.hero {
        case .liu: controls.append(("ultimate", session.game.emperorState(idx) != nil ? "化形兽" : "大招"))
        case .wuYong: controls.append(("ultimate", "暗影技"))
        case .gale: controls.append(("ultimate", session.game.legionKingState(idx) != nil ? "军团影技" : "圣光形态"))
        case .ember: controls.append(("ultimate", session.game.monkeyKingState(idx) != nil ? "天柱砸" : "抹除必杀"))
        }
        for (name, title) in controls {
            let button = UIButton(type: .custom)
            button.setTitle(title, for: .normal); button.titleLabel?.font = .systemFont(ofSize: 14, weight: .bold)
            button.titleLabel?.adjustsFontSizeToFitWidth = true; button.titleLabel?.minimumScaleFactor = 0.7
            button.backgroundColor = UIColor(white: 0.12, alpha: 0.72)
            button.layer.borderColor = UIColor.white.withAlphaComponent(0.3).cgColor; button.layer.borderWidth = 1
            button.layer.cornerRadius = 24; button.isUserInteractionEnabled = false
            button.accessibilityIdentifier = "duel.control.\(name)"; button.accessibilityLabel = title
            button.isAccessibilityElement = true; addSubview(button); buttons.append((name, button))
        }
        session.inputReset = { [weak self] in self?.cancelAll(notify: false) }
        updateReadiness(ready: session.ultimateReady)
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func layoutSubviews() {
        super.layoutSubviews()
        let side: CGFloat = bounds.width < 740 ? 48 : 58
        let inset = max(18, safeAreaInsets.left), floor = bounds.height - max(16, safeAreaInsets.bottom) - side
        let right = bounds.width - max(18, safeAreaInsets.right) - side
        let points: [CGPoint] = [CGPoint(x: inset, y: floor), CGPoint(x: inset + side + 10, y: floor),
            CGPoint(x: right - 2 * (side + 10), y: floor), CGPoint(x: inset + (side + 10) / 2, y: floor - side - 10),
            CGPoint(x: right - side - 10, y: floor), CGPoint(x: right, y: floor),
            CGPoint(x: right - side - 10, y: floor - side - 10), CGPoint(x: right, y: floor - side - 10),
            CGPoint(x: right - 2 * (side + 10), y: floor - side - 10)]
        for (index, pair) in buttons.enumerated() { pair.1.frame = CGRect(origin: points[index], size: CGSize(width: side, height: side)) }
    }
    func updateReadiness(ready: Bool) {
        guard let session, let button = buttons.first(where: { $0.0 == "ultimate" })?.1 else { return }
        let idx = session.localFighterIndex
        let skill1Button = buttons.first(where: { $0.0 == "skill1" })?.1
        let skill2Button = buttons.first(where: { $0.0 == "skill2" })?.1
        switch session.localFighter.hero {
        case .wuYong:
            let shogun = session.game.shogunState(idx)
            let cataclysm = shogun?.isCataclysm == true
            button.setTitle(cataclysm ? "灾变技" : "暗影技", for: .normal)
            button.backgroundColor = ready
                ? (cataclysm ? UIColor.systemRed.withAlphaComponent(0.9) : UIColor.systemPurple.withAlphaComponent(0.88))
                : UIColor(white: 0.16, alpha: 0.78)
            button.accessibilityLabel = cataclysm ? "暗影灾变绝技" : "暗影技"
            button.accessibilityValue = ready ? "可施放（前/中：猛烈报复；后拉：暴政牵引）" : "需要暗影形态（100 暗影能量）"
            if let shogun {
                skill2Button?.backgroundColor = shogun.isCompanionAvailable
                    ? UIColor.systemIndigo.withAlphaComponent(0.82)
                    : UIColor(white: 0.12, alpha: 0.55)
            }
        case .gale:
            if let lk = session.game.legionKingState(idx) {
                button.setTitle(lk.isInDarkIncarnation ? "化身影技" : "军团影技", for: .normal)
                button.backgroundColor = ready
                    ? UIColor.systemCyan.withAlphaComponent(0.88)
                    : lk.isInDarkIncarnation ? UIColor.systemPurple.withAlphaComponent(0.75) : UIColor(white: 0.16, alpha: 0.78)
                button.accessibilityLabel = "军团暗影技"
                button.accessibilityValue = ready ? "可施放（前哀恸祈祷 / 下裂地斩）" : "需要 100 暗影能量"
                skill1Button?.backgroundColor = lk.canCastChain
                    ? UIColor.systemTeal.withAlphaComponent(0.82)
                    : UIColor(white: 0.12, alpha: 0.55)
            } else {
                let inq = session.game.inquisitorState(idx)
                let inLight = inq?.isInFormOfLight == true
                button.setTitle(inLight ? "圣光中" : "圣光形态", for: .normal)
                button.backgroundColor = inLight
                    ? UIColor.systemYellow.withAlphaComponent(0.9)
                    : ready ? UIColor.systemOrange.withAlphaComponent(0.9) : UIColor(white: 0.16, alpha: 0.78)
                button.accessibilityLabel = "圣光形态"
                button.accessibilityValue = inLight ? "圣光形态持续中（全攻击破防）" : ready ? "可开启圣光形态" : "需要 100 圣光"
                skill2Button?.setTitle(inLight ? "高塔回旋" : session.localFighter.hero.skill2Name, for: .normal)
                skill2Button?.backgroundColor = inLight
                    ? UIColor.systemYellow.withAlphaComponent(0.84)
                    : UIColor(white: 0.12, alpha: 0.72)
            }
        case .liu:
            if let emp = session.game.emperorState(idx) {
                button.setTitle(emp.isBeastForm ? "暗影跃爆" : "化形兽", for: .normal)
                button.backgroundColor = ready
                    ? UIColor.systemPurple.withAlphaComponent(0.9)
                    : emp.isBeastForm ? UIColor.systemIndigo.withAlphaComponent(0.75) : UIColor(white: 0.16, alpha: 0.78)
                button.accessibilityLabel = emp.isBeastForm ? "暗影跃爆" : "化形暗影兽"
                button.accessibilityValue = ready ? (emp.isBeastForm ? "可施放暗影跃爆" : "可化形为暗影兽") : "需要 100 暗影能量"
                skill1Button?.backgroundColor = emp.canCastRanged
                    ? UIColor.systemPurple.withAlphaComponent(0.78)
                    : UIColor(white: 0.12, alpha: 0.55)
            } else {
                let nonna = session.game.nonnaState(idx)
                let owlOut = nonna?.owlPhase == .latched || nonna?.owlPhase == .outbound
                skill1Button?.setTitle(owlOut ? "召回灵枭" : session.localFighter.hero.skill1Name, for: .normal)
                skill1Button?.backgroundColor = owlOut
                    ? UIColor.systemOrange.withAlphaComponent(0.88)
                    : UIColor(white: 0.12, alpha: 0.72)
                let flameReady = nonna?.canEnterFlameForm == true
                let inFlame = nonna?.isInFlameForm == true
                skill2Button?.setTitle(inFlame ? "烈焰中" : "烈焰形态", for: .normal)
                skill2Button?.backgroundColor = inFlame
                    ? UIColor.systemRed.withAlphaComponent(0.9)
                    : flameReady ? UIColor.systemOrange.withAlphaComponent(0.88) : UIColor(white: 0.12, alpha: 0.72)
                button.backgroundColor = ready ? UIColor.systemOrange.withAlphaComponent(0.85) : UIColor(white: 0.16, alpha: 0.78)
                button.accessibilityLabel = "擒拿震地大招"
                button.accessibilityValue = ready ? "可施放（满能擒拿 / 怒火≥30 烈焰形态）" : "需要 100 能量或 30 怒火"
            }
        case .ember:
            if let mk = session.game.monkeyKingState(idx) {
                button.setTitle(mk.isPerchedOnPillar ? "棍顶天柱" : "天柱砸", for: .normal)
                button.backgroundColor = (ready || mk.isPerchedOnPillar)
                    ? UIColor.systemYellow.withAlphaComponent(0.9)
                    : UIColor(white: 0.16, alpha: 0.78)
                button.accessibilityLabel = "天柱破防砸"
                button.accessibilityValue = mk.isPerchedOnPillar ? "棍顶可直接施放天柱破防砸" : ready ? "可施放天柱破防砸" : "需要攀棍或 100 暗影能量"
                skill1Button?.setTitle(mk.isPerchedOnPillar ? "腾云突刺" : session.localFighter.hero.skill1Name, for: .normal)
                skill1Button?.backgroundColor = (mk.isPerchedOnPillar || mk.canEnterAscension)
                    ? UIColor.systemOrange.withAlphaComponent(0.84)
                    : UIColor(white: 0.12, alpha: 0.55)
            } else {
                let mid = session.game.midnightState(idx)
                let inShadow = mid?.isInShadowForm == true
                button.setTitle(inShadow ? "暗影态" : "抹除必杀", for: .normal)
                button.backgroundColor = ready
                    ? UIColor.systemPurple.withAlphaComponent(0.9)
                    : inShadow ? UIColor.systemPink.withAlphaComponent(0.75) : UIColor(white: 0.16, alpha: 0.78)
                button.accessibilityLabel = "抹除必杀"
                button.accessibilityValue = ready ? "可施放抹除（瞬移斩杀并清空对手能量）" : "需要 100 影能"
                let blinkReady = (mid?.blinkCooldown ?? 1) == 0 && session.localFighter.energy >= 45
                skill2Button?.backgroundColor = mid?.isInBlinkStance == true
                    ? UIColor.systemCyan.withAlphaComponent(0.88)
                    : blinkReady ? UIColor.systemIndigo.withAlphaComponent(0.82) : UIColor(white: 0.12, alpha: 0.55)
            }
        }
    }
    override func point(inside point: CGPoint, with event: UIEvent?) -> Bool {
        buttons.contains { $0.1.frame.contains(point) }
    }
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent?) {
        guard session?.paused == false else { return }
        for touch in touches {
            guard let button = buttons.first(where: { $0.1.frame.contains(touch.location(in: self)) }) else { continue }
            let wasHeld = active.values.contains(button.0)
            active[ObjectIdentifier(touch)] = button.0
            if !wasHeld { session?.input(button.0, down: true) }
            button.1.alpha = 0.6
        }
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent?) {
        for touch in touches {
            if let name = active[ObjectIdentifier(touch)], let button = buttons.first(where: { $0.0 == name }),
               !button.1.frame.insetBy(dx: -12, dy: -12).contains(touch.location(in: self)) { release(touch) }
        }
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent?) { touches.forEach(release) }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent?) { touches.forEach(release) }
    override func didMoveToWindow() { super.didMoveToWindow(); if window == nil { cancelAll() } }
    private func release(_ touch: UITouch) {
        guard let name = active.removeValue(forKey: ObjectIdentifier(touch)) else { return }
        if !active.values.contains(name) { session?.input(name, down: false); buttons.first(where: { $0.0 == name })?.1.alpha = 1 }
    }
    func cancelAll(notify: Bool = true) {
        let names = Set(active.values); active.removeAll()
        for pair in buttons { pair.1.alpha = 1 }
        if notify { for name in names { session?.input(name, down: false) } }
    }
}


